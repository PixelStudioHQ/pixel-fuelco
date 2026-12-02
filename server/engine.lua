-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- The fill engine. Every bit of money and stock a fill moves goes through here.
-- It reaches the game and the database only through the io table.
--
-- io = {
--   now()                               ms clock
--   time()                              unix seconds
--   wait(ms)
--   takeStock(station, liters, cost)    atomic, false if the stock isn't there any more
--   returnStock(station, liters, cost)
--   charge(src, account, amount)        false if the player can't pay
--   refund(src, account, amount, session)
--   recordSale(session, settlement)
--   promoUsed(promoId)
--   saveSession(session, phase, settlement)    may throw; a start that can't be saved is undone
--   log(level, message)
-- }
--
-- Request ids come from the client. They only ever stand for the same player doing the same thing to the
-- same vehicle: an id reused for another action or another car is a new request, never the old answer.
-- Session ids are made here, so a client id can't collide with an old row after a restart.

FillEngine = {}
FillEngine.__index = FillEngine

local REQUEST_TTL = 10 * 60 * 1000
local KEEP_FINISHED = 300

local function fail(err, data)
    return { ok = false, err = err, data = data }
end

function FillEngine.new(io, opts)
    return setmetatable({
        io = io,
        opts = opts,
        sessions = {},
        byPlayer = {},
        byVehicle = {},
        requests = {},      -- kind|src|vehicle|requestId -> { at, result }, a replay gets the first answer back
        bootId = opts.bootId or tostring(io.time()),
        seq = 0,
        finished = {},
        finishedOrder = {},
        promoPending = {},  -- promoId -> fills running on it, so a usage limit can't be overshot
        lock = PxLogic.newLock(io.wait),
    }, FillEngine)
end

local function requestKey(kind, src, id, vehicleKey)
    return table.concat({ kind, tostring(src), tostring(vehicleKey or '-'), id }, '|')
end

local function validId(id)
    return type(id) == 'string' and #id >= 8 and #id <= 64
end

-- the stored answer for this player, action, vehicle and id, if there is one
function FillEngine:replay(kind, src, id, vehicleKey)
    if not validId(id) then return nil end
    return self.requests[requestKey(kind, src, id, vehicleKey)]
end

-- True only when this answer is a fill running right now on this vehicle. Anything else (an error,
-- a replay of a fill that has ended) must not leave the vehicle locked.
function FillEngine:holds(result, vehicleKey)
    if type(result) ~= 'table' or not result.ok or type(result.session) ~= 'table' then return false end
    local live = self.sessions[result.session.id]
    return live ~= nil and live.status == 'active' and live.vehicleKey == vehicleKey
end

function FillEngine:_newSessionId()
    self.seq = self.seq + 1
    return ('%s-%d'):format(self.bootId, self.seq)
end

-- A fill left open by a restart, settled from the litres it had delivered at its last checkpoint:
-- the customer pays for those, gets the rest back, and only the undelivered litres return to stock.
-- row: { charged, reserved, reservedCost, unitPrice, delivered }
function FillEngine.recoverSettlement(row)
    local session = {
        charged = tonumber(row.charged) or 0,
        reserved = tonumber(row.reserved) or 0,
        reservedCost = tonumber(row.reservedCost) or 0,
        unitPrice = tonumber(row.unitPrice) or 0,
    }
    return PxLogic.settle(session, tonumber(row.delivered) or 0)
end

-- litres in the tank so far: none before the nozzle is in, then the flow rate times the time since
function FillEngine:deliveredNow(session, now)
    if not session.startedAt then return 0 end
    return PxLogic.delivered((now or self.io.now()) - session.startedAt, session.flowRate or self.opts.flowRate, session.reserved)
end

-- The nozzle is in the car: the fuel starts to run now. Only the filler, only once, only while the session waits
-- for it, and only if the server agrees the player, the car's filler cap and the pump are where they should be.
-- facts = { player, cap, car, pump } (coords), cfg = { hoseLength, capReach, carToCap }
function FillEngine:insert(id, src, facts, cfg)
    local session = self.sessions[id]
    if not session or session.src ~= src then return fail('no_session') end
    if session.status ~= 'active' then return fail('finalizing') end
    if session.phase ~= 'held' then return fail('nozzle_inserted') end
    local ok, err = PxLogic.insertCheck(facts, cfg)
    if not ok then return fail(err) end
    session.phase = 'flowing'
    session.startedAt = self.io.now()
    session.carAt = facts.car
    return { ok = true, reserved = session.reserved, flowRate = session.flowRate }
end

-- Why a nozzle fill should end now, or nil. Pure, for the watchdog.
-- facts = { now, playerToPump, carToPump, carMoved }; cfg = { insertMs, hoseLength }
function FillEngine.nozzleCheck(session, facts, cfg)
    if session.phase == 'held' then
        if facts.now - session.heldAt > cfg.insertMs then return 'insert_timeout' end
        -- walked off with the nozzle in hand: the hose comes off the pump
        if facts.playerToPump and facts.playerToPump > cfg.hoseLength + 1.0 then return 'hose' end
    elseif session.phase == 'flowing' then
        -- the car left with the nozzle in it
        if (facts.carMoved and facts.carMoved > 1.5) or (facts.carToPump and facts.carToPump > cfg.hoseLength + 2.0) then
            return 'driveoff'
        end
    end
    return nil
end

function FillEngine:sessionOf(src)
    local id = self.byPlayer[src]
    return id and self.sessions[id] or nil
end

function FillEngine:active()
    return self.sessions
end

function FillEngine:_releasePromo(promoId)
    local count = (self.promoPending[promoId] or 1) - 1
    self.promoPending[promoId] = count > 0 and count or nil
end

function FillEngine:_prune()
    local now = self.io.now()
    for id, entry in pairs(self.requests) do
        if entry.result and now - entry.at > REQUEST_TTL then self.requests[id] = nil end
    end
end

-- req: { requestId, mode = 'full'|'amount', amount, account }
-- ctx: { station, base, promos, tankSpace, vehicleKey, citizenid, stationLabel }
function FillEngine:start(src, req, ctx)
    local id = req.requestId
    if not validId(id) then return fail('bad_request') end

    local key = requestKey('fill', src, id, ctx.vehicleKey)
    local prior = self.requests[key]
    if prior then return prior.result or fail('duplicate') end
    if self.byPlayer[src] then return fail('busy') end
    if ctx.vehicleKey and self.byVehicle[ctx.vehicleKey] then return fail('vehicle_busy') end

    -- claim the player and the vehicle before the first yield, so a second start can't slip in
    local entry = { at = self.io.now() }
    self.requests[key] = entry
    self.byPlayer[src] = key
    if ctx.vehicleKey then self.byVehicle[ctx.vehicleKey] = key end

    local ok, result = pcall(self._start, self, src, req, ctx)
    if not ok then
        self.io.log('error', 'fill start failed: ' .. tostring(result))
        result = fail('internal')
    end

    if result.ok then
        self.byPlayer[src] = result.session.id
        if ctx.vehicleKey then self.byVehicle[ctx.vehicleKey] = result.session.id end
    else
        self.byPlayer[src] = nil
        if ctx.vehicleKey then self.byVehicle[ctx.vehicleKey] = nil end
    end

    entry.result = result
    self:_prune()
    return result
end

function FillEngine:_start(src, req, ctx)
    local stationId = ctx.station.id
    if not self.lock.acquire(stationId, 5000, self.io.now) then return fail('station_busy') end

    local ok, result = pcall(self._reserve, self, src, req, ctx)
    self.lock.release(stationId)
    if not ok then error(result, 0) end
    if not result.ok then return result end

    local session = result.session
    local saved, err = pcall(self.io.saveSession, session, 'start')
    if not saved then
        -- no record of it means nobody would ever settle it: undo the charge, the stock and the promo
        self.io.log('error', 'fill session could not be saved, undone: ' .. tostring(err))
        self:_undo(session)
        return fail('internal')
    end
    self.sessions[session.id] = session
    return { ok = true, session = session }
end

function FillEngine:_undo(session)
    local io = self.io
    if not session.unlimited then
        self.lock.acquire(session.stationId)
        pcall(io.returnStock, session.station, session.reserved, session.reservedCost)
        self.lock.release(session.stationId)
    end
    if session.promoId then self:_releasePromo(session.promoId) end
    if session.charged > 0 then
        session.endReason = 'undo'
        io.refund(session.src, session.account, session.charged, session)
    end
end

function FillEngine:_reserve(src, req, ctx)
    local io, opts, station = self.io, self.opts, ctx.station

    local promo, price = PxLogic.pickPromo(ctx.promos, ctx.base, io.time(), opts.promoRule, self.promoPending, opts.promoMinPrice)
    local loyaltyPct = 0
    if ctx.loyaltyPct and ctx.loyaltyPct > 0 then
        -- regulars get their discount on top of whatever price applies, never below the floor
        local loyal = math.max(PxLogic.cents(price * (1 - ctx.loyaltyPct / 100)), opts.promoMinPrice or 0)
        if loyal < price then
            price = loyal
            loyaltyPct = ctx.loyaltyPct
        end
    end

    if ctx.tankSpace < opts.minLiters then return fail('tank_full') end

    local requested
    if req.mode == 'amount' then
        local amount = PxLogic.money(PxLogic.number(req.amount) or 0)
        if amount <= 0 then return fail('bad_amount') end
        requested = PxLogic.litersForAmount(amount, price)
    elseif req.mode == 'full' then
        requested = ctx.tankSpace
    else
        return fail('bad_request')
    end

    local available = nil
    if not station.unlimited then available = station.stock end

    local liters = PxLogic.reservation(requested, available, ctx.tankSpace, opts.minLiters)
    if liters <= 0 then
        if available and available < opts.minLiters then return fail('no_stock') end
        return fail('too_small')
    end

    local reservedCost = 0
    if not station.unlimited then
        reservedCost = PxLogic.takeStock(station.stock, station.costTotal, liters)
        if not io.takeStock(station, liters, reservedCost) then return fail('no_stock') end
    end

    if promo then self.promoPending[promo.id] = (self.promoPending[promo.id] or 0) + 1 end

    -- the whole reservation is paid up front, the unused part comes back at the end
    local charged = PxLogic.money(liters * price)
    local paid = charged > 0 and io.charge(src, req.account, charged)
    if not paid then
        if not station.unlimited then io.returnStock(station, liters, reservedCost) end
        if promo then self:_releasePromo(promo.id) end
        return fail('no_money', { amount = charged })
    end

    return {
        ok = true,
        session = {
            id = self:_newSessionId(),
            requestId = req.requestId,
            src = src,
            citizenid = ctx.citizenid,
            station = station,
            stationId = station.id,
            stationLabel = ctx.stationLabel,
            owner = station.owner,
            unlimited = station.unlimited == true,
            vehicleKey = ctx.vehicleKey,
            vehicle = ctx.vehicle,
            baseLevel = ctx.baseLevel,
            account = req.account,
            mode = req.mode,
            reserved = liters,
            reservedCost = reservedCost,
            basePrice = ctx.base,
            unitPrice = price,
            promoId = promo and promo.id or nil,
            promoName = promo and promo.name or nil,
            loyaltyPct = loyaltyPct,
            flowRate = ctx.flowRate or opts.flowRate,
            charged = charged,
            status = 'active',
            -- with the nozzle flow, fuel only runs once the nozzle is in the car: until then nothing is delivered
            phase = ctx.nozzle and 'held' or 'flowing',
            heldAt = io.now(),
            startedAt = (not ctx.nozzle) and io.now() or nil,
            startedUnix = io.time(),
        },
    }
end

-- A sale with no time involved: a jerry can bought or topped up at the pump.
-- req: { requestId, kind, liters, fee, account, deliver }   ctx: as for start
-- deliver(), when given, hands the goods over right after the money is taken and before anything else waits
-- (the jerry can is checked and filled in one step). false means they changed under us, and the sale is undone.
function FillEngine:instant(src, req, ctx)
    local id = req.requestId
    if not validId(id) then return fail('bad_request') end
    local key = requestKey(req.kind or 'instant', src, id, nil)
    local prior = self.requests[key]
    if prior then
        if not prior.result then return fail('duplicate') end
        -- same answer, flagged, so the caller doesn't hand out the goods twice
        local copy = {}
        for k, v in pairs(prior.result) do copy[k] = v end
        copy.repeated = true
        return copy
    end
    local entry = { at = self.io.now() }
    self.requests[key] = entry

    local station = ctx.station
    local io = self.io
    if not self.lock.acquire(station.id, 5000, io.now) then
        entry.result = fail('station_busy')
        return entry.result
    end

    local ok, result = pcall(function()
        local liters = PxLogic.liters(req.liters or 0)
        if liters <= 0 then return fail('bad_amount') end
        if not station.unlimited and station.stock < liters then return fail('no_stock') end

        local price = ctx.base
        local cost = 0
        if not station.unlimited then
            cost = PxLogic.takeStock(station.stock, station.costTotal, liters)
            if not io.takeStock(station, liters, cost) then return fail('no_stock') end
        end

        local fuelTotal = PxLogic.money(liters * price)
        local charged = fuelTotal + PxLogic.money(req.fee or 0)
        if charged > 0 and not io.charge(src, req.account, charged) then
            if not station.unlimited then io.returnStock(station, liters, cost) end
            return fail('no_money', { amount = charged })
        end

        if req.deliver and not req.deliver() then
            if charged > 0 then io.refund(src, req.account, charged, { citizenid = ctx.citizenid, endReason = 'undo' }) end
            if not station.unlimited then io.returnStock(station, liters, cost) end
            return fail('can_changed')
        end

        local sale = {
            id = id, src = src, citizenid = ctx.citizenid, station = station, stationId = station.id,
            owner = station.owner, unitPrice = price, account = req.account,
        }
        if fuelTotal > 0 then io.recordSale(sale, { delivered = liters, total = fuelTotal, cogs = cost }) end
        return { ok = true, liters = liters, unitPrice = price, fuelTotal = fuelTotal, fee = PxLogic.money(req.fee or 0), charged = charged }
    end)

    self.lock.release(station.id)
    if not ok then
        io.log('error', 'instant sale failed: ' .. tostring(result))
        result = fail('internal')
    end
    entry.result = result
    return result
end

-- Safe to call any number of times: only the first call moves money.
function FillEngine:finalize(id, reason, src)
    local done = self.finished[id]
    if done then
        if src and done.src ~= src then return fail('bad_request') end
        return { ok = true, receipt = done.receipt, repeated = true }
    end

    local session = self.sessions[id]
    if not session then return fail('no_session') end
    if src and session.src ~= src then return fail('bad_request') end
    if session.status ~= 'active' then return fail('finalizing') end
    session.status = 'finalizing'
    session.endReason = reason

    local io = self.io
    local delivered = self:deliveredNow(session)
    local settlement = PxLogic.settle(session, delivered)

    self.lock.acquire(session.stationId)
    local ok, err = pcall(function()
        if not session.unlimited and settlement.returnLiters > 0 then
            io.returnStock(session.station, settlement.returnLiters, settlement.returnCost)
        end
        if settlement.total > 0 then io.recordSale(session, settlement) end
    end)
    self.lock.release(session.stationId)
    if not ok then io.log('error', 'settling fill ' .. id .. ' failed: ' .. tostring(err)) end

    if settlement.refund > 0 then io.refund(session.src, session.account, settlement.refund, session) end

    if session.promoId then
        self:_releasePromo(session.promoId)
        if settlement.delivered > 0 then io.promoUsed(session.promoId) end
    end

    local receipt = {
        id = session.id,
        stationId = session.stationId,
        stationLabel = session.stationLabel,
        liters = settlement.delivered,
        reserved = session.reserved,
        unitPrice = session.unitPrice,
        basePrice = session.basePrice,
        promoName = session.promoName,
        loyaltyPct = session.loyaltyPct,
        discount = PxLogic.cents(session.basePrice - session.unitPrice),
        total = settlement.total,
        charged = session.charged,
        refund = settlement.refund,
        account = session.account,
        reason = reason,
        at = io.time(),
    }

    session.status = 'finalized'
    session.receipt = receipt
    -- the money and the stock have moved by now: a failed write is logged, and the fill still ends cleanly,
    -- so its player and vehicle are free again (the row is settled from its checkpoint on the next start)
    local saved, err = pcall(io.saveSession, session, 'finish', settlement)
    if not saved then io.log('error', 'saving finished fill ' .. tostring(id) .. ' failed: ' .. tostring(err)) end

    self.sessions[id] = nil
    if self.byPlayer[session.src] == id then self.byPlayer[session.src] = nil end
    if session.vehicleKey and self.byVehicle[session.vehicleKey] == id then self.byVehicle[session.vehicleKey] = nil end

    self.finished[id] = { src = session.src, receipt = receipt }
    self.finishedOrder[#self.finishedOrder + 1] = id
    if #self.finishedOrder > KEEP_FINISHED then
        self.finished[table.remove(self.finishedOrder, 1)] = nil
    end

    return { ok = true, receipt = receipt }
end
