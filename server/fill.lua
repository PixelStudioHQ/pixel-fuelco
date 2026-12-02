-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- Pump sales. The client only asks; price, litres, money and stock are all decided here.

Fill = {}

-- The server's own level. A vehicle nobody has set yet goes through the same first-set rule as any client.
local function currentLevel(src, vehicle, clientLevel)
    return Fuel.firstLevel(src, vehicle, clientLevel)
end

-- session ids start with this, so a restart never reuses one
math.randomseed(os.time())
local BOOT_ID = ('%x%04x'):format(os.time(), math.random(0, 0xffff))

local engine = FillEngine.new({
    now = GetGameTimer,
    time = os.time,
    wait = Wait,

    takeStock = function(station, liters, cost)
        return Stations.takeStock(station, liters, cost)
    end,

    returnStock = function(station, liters, cost)
        Stations.addStock(station, liters, cost)
    end,

    charge = function(src, account, amount)
        return Bridge.removeMoney(src, account, amount, 'pixel-fuelco-fuel')
    end,

    refund = function(src, account, amount, session)
        -- a player who is leaving may already be saved by qb-core, so their refund waits for the next login
        if session.endReason ~= 'disconnect' and Bridge.citizenid(src) == session.citizenid
            and Bridge.addMoney(src, account, amount, 'pixel-fuelco-refund') then
            return
        end
        Db.payout(session.citizenid, account, amount, 'fuel_refund')
    end,

    recordSale = function(session, settlement)
        local st = session.station
        if st.owner and st.owner == session.owner then
            Stations.addBalance(st, settlement.total, session.owner)
        end
        Db.log(st.id, session.owner, 'sale', {
            amount = settlement.total, liters = settlement.delivered, cogs = settlement.cogs,
            actor = session.citizenid, note = session.promoName,
        })
        TriggerEvent(Config.Names.saleEvent, st.id, settlement.delivered, settlement.total, session.src)
        Stations.changed(st)
    end,

    promoUsed = function(promoId)
        MySQL.update.await('UPDATE pixel_fuelco_promos SET uses = uses + 1 WHERE id = ?', { promoId })
        for _, st in ipairs(Stations.list) do
            for _, promo in ipairs(st.promos) do
                if promo.id == promoId then
                    promo.uses = promo.uses + 1
                    Stations.changed(st)
                    return
                end
            end
        end
    end,

    saveSession = function(session, phase, settlement)
        if phase == 'progress' then
            MySQL.update('UPDATE pixel_fuelco_sessions SET liters_delivered = ? WHERE id = ? AND status = ?', {
                settlement.delivered, session.id, 'active',
            })
        elseif phase == 'start' then
            MySQL.insert.await([[INSERT INTO pixel_fuelco_sessions
                (id, station_id, owner, citizenid, status, account, liters_reserved, reserved_cost, unit_price, base_price, promo_id, charged)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)]], {
                session.id, session.stationId, session.owner, session.citizenid, 'active', session.account,
                session.reserved, session.reservedCost, session.unitPrice, session.basePrice, session.promoId, session.charged,
            })
        else
            MySQL.update.await([[UPDATE pixel_fuelco_sessions SET status = ?, liters_delivered = ?, total = ?, refunded = ?, cogs = ?,
                reason = ?, finished_at = NOW() WHERE id = ?]], {
                'finalized', settlement.delivered, settlement.total, settlement.refund, settlement.cogs,
                session.receipt and session.receipt.reason or nil, session.id,
            })
        end
    end,

    log = function(_, message)
        print('[pixel-fuelco] ' .. message)
    end,
}, {
    flowRate = Config.Filling.flowRate,
    minLiters = Config.Filling.minLiters,
    promoRule = Config.Promos.overlap,
    promoMinPrice = Config.Promos.minPrice,
    bootId = BOOT_ID,
})

Fill.engine = engine

local watchdogRunning = false

-- Settles a fill and puts the litres in the tank. Only the first call does anything.
local function settle(id, reason, src)
    local session = engine.sessions[id]
    local result = engine:finalize(id, reason, src)
    if result.ok and not result.repeated and session and session.vehicle then
        Fuel.unlock(session.vehicle)
        Fuel.set(session.vehicle, PxFuel.add(session.baseLevel, result.receipt.liters))
    end
    return result
end

local function finish(id, reason)
    local result = settle(id, reason)
    if result.ok and not result.repeated then
        local src = engine.finished[id] and engine.finished[id].src
        if src and Bridge.online(src) then Rpc.push(src, 'fill:done', result.receipt) end
    end
    return result
end

local function vehicleType(vehicle)
    return GetVehicleType and GetVehicleType(vehicle) or nil
end

-- how close the player must stay to what they fill: a car, or an aircraft at a pad
local function reachFor(st)
    return st.aviation and Config.Aviation.reach or Config.Filling.vehicleDistance
end

local function engineRunning(vehicle)
    return GetIsVehicleEngineRunning ~= nil and GetIsVehicleEngineRunning(vehicle) == true
end

-- still at the station (or at the loose pump they started at)?
local function inPlace(session)
    local coords = Stations.playerCoords(session.src)
    if not coords then return false end
    if session.station.cfg.center then
        return #(coords - session.station.cfg.center) <= session.station.cfg.radius + Config.Filling.stationMargin
    end
    if session.station.aviation then
        return #(coords - session.station.pad.center) <= session.station.pad.radius + Config.Filling.stationMargin
    end
    local p = session.pump
    return p ~= nil and PxLogic.dist(coords, p) <= Config.Pump.hoseLength + 4.0
end

-- Runs only while someone is filling. Moves the fuel in, and ends fills that are done or broken.
local startWatchdog
startWatchdog = function()
    if watchdogRunning then return end
    watchdogRunning = true

    CreateThread(function()
        local ok, err = pcall(function()
        while next(engine.sessions) do
            Wait(Config.Filling.watchdogMs)
            local clock = GetGameTimer()

            -- finishing a fill waits on the database, so walk a copy while new fills come in
            local list = {}
            for id, session in pairs(engine.sessions) do list[#list + 1] = { id, session } end

            for _, entry in ipairs(list) do
                local id, session = entry[1], entry[2]
                if session.status == 'active' then
                    local flowing = session.startedAt ~= nil
                    local elapsed = flowing and clock - session.startedAt or 0
                    local vehicle = session.vehicle
                    local reason = nil

                    -- the nozzle flow: waiting for the nozzle, the hose stretched too far, the car driven off
                    if session.phase == 'held' or (session.phase == 'flowing' and session.carAt) then
                        local coords = Stations.playerCoords(session.src)
                        local carNow = vehicle and DoesEntityExist(vehicle) and GetEntityCoords(vehicle) or nil
                        reason = FillEngine.nozzleCheck(session, {
                            now = clock,
                            playerToPump = coords and session.pump and PxLogic.dist(coords, session.pump) or nil,
                            carToPump = carNow and session.pump and PxLogic.dist(carNow, session.pump) or nil,
                            carMoved = carNow and session.carAt and PxLogic.dist(carNow, session.carAt) or nil,
                        }, { insertMs = (Config.Pump.insertSeconds or 60) * 1000, hoseLength = Config.Pump.hoseLength })
                    end

                    if reason then
                        -- set above
                    elseif flowing and elapsed >= session.reserved / session.flowRate * 1000 + 250 then
                        reason = 'complete'
                    elseif clock - session.heldAt > Config.Filling.maxSessionSeconds * 1000 + (Config.Pump.insertSeconds or 60) * 1000 then
                        reason = 'timeout'
                    elseif not Bridge.online(session.src) then
                        reason = 'disconnect'
                    elseif not inPlace(session) then
                        reason = 'left'
                    elseif not vehicle or not DoesEntityExist(vehicle) then
                        reason = 'vehicle'
                    else
                        local coords = Stations.playerCoords(session.src)
                        -- with the nozzle in the car the player may walk the hose's length; without it they stay by the car
                        local reach = (session.phase == 'held' or session.carAt) and (Config.Pump.hoseLength + reachFor(session.station)) or reachFor(session.station)
                        if not coords or #(GetEntityCoords(vehicle) - coords) > reach then
                            reason = 'vehicle'
                        elseif engineRunning(vehicle) then
                            reason = 'engine'
                        end
                    end

                    if reason then
                        local ok, err = pcall(finish, id, reason)
                        if not ok then
                            print(('[pixel-fuelco] ending fill %s failed: %s'):format(tostring(id), tostring(err)))
                            -- free the vehicle and the player at least; the row is settled on the next start
                            Fuel.unlock(vehicle)
                            engine.sessions[id] = nil
                            if engine.byPlayer[session.src] == id then engine.byPlayer[session.src] = nil end
                            if session.vehicleKey and engine.byVehicle[session.vehicleKey] == id then engine.byVehicle[session.vehicleKey] = nil end
                        end
                    elseif flowing then
                        local delivered = PxLogic.delivered(elapsed, session.flowRate, session.reserved)
                        Fuel.set(vehicle, PxFuel.add(session.baseLevel, delivered))
                        -- a checkpoint, so a restart settles what went in instead of refunding it
                        if clock - (session.checkpointAt or session.startedAt) >= 3000 then
                            session.checkpointAt = clock
                            engine.io.saveSession(session, 'progress', { delivered = delivered })
                        end
                    end
                end
            end
        end
        end)
        if not ok then print('[pixel-fuelco] fill watchdog stopped: ' .. tostring(err)) end
        watchdogRunning = false
        -- fills still open get a fresh watchdog
        if next(engine.sessions) then SetTimeout(1000, startWatchdog) end
    end)
end

local function quoteFor(st)
    local base = Stations.basePrice(st)
    local promo, final = PxLogic.pickPromo(Stations.livePromos(st), base, os.time(), Config.Promos.overlap, engine.promoPending, Config.Promos.minPrice)
    return base, final, promo
end

-- The pump the player stands at, worked out from where the server sees them. The station id a client sends
-- is ignored: inside a station's area it is always that station, and a pump outside every station has to be
-- on the Config.Pump.loosePumps list.
local function stationFor(src, payload, vehicleType)
    -- an airfield pad: the server checks the player is on it, and that it's an aircraft being filled
    if payload.pad ~= nil then
        local pad, padErr = PxLogic.resolvePad(Stations.playerCoords(src), payload.pad, vehicleType, Config.Aviation)
        if not pad then return nil, padErr end
        return Stations.aviation[pad.id], pad.center
    end
    local cfg, err = PxLogic.resolvePump(Stations.playerCoords(src), payload.pump, {
        stations = Config.Stations,
        margin = Config.Filling.stationMargin,
        reach = Config.Pump.reach,
        loose = Config.Pump.loosePumps,
        anywhere = Config.Pump.anywhere,
    })
    if not cfg then return nil, err end
    local pump = { x = tonumber(payload.pump.x), y = tonumber(payload.pump.y), z = tonumber(payload.pump.z) }
    if cfg == 'loose' then return Stations.wild, pump end
    local st = Stations.get(cfg.id)
    if not st then return nil, 'bad_station' end
    return st, pump
end

-- checks shared by quote and start
local function validate(src, payload)
    local vehicle = Fuel.vehicleFromNet(payload.netId)
    local st, pumpOrErr = stationFor(src, payload, vehicle and vehicleType(vehicle) or nil)
    if not st then return nil, pumpOrErr end
    if not vehicle then return nil, 'no_vehicle' end

    local coords = Stations.playerCoords(src)
    if not coords or #(GetEntityCoords(vehicle) - coords) > reachFor(st) then return nil, 'no_vehicle' end
    if Fuel.isElectric(vehicle) then return nil, 'electric' end
    if engineRunning(vehicle) then return nil, 'engine_on' end

    return st, vehicle, pumpOrErr
end

-- owned stations sell cans with the shop upgrade; state stations and loose pumps by config
local function sellsCans(st)
    if not Config.JerryCan.enabled or st.aviation then return false end
    if st.owner then return Upgrades.effects(st).jerrySales end
    return Config.JerryCan.stateStations
end

-- Regulars (enough fills here lately) get the loyalty discount. The count is read through the
-- citizen_station index and kept for a minute, so a busy pump doesn't count the same fills again and again.
local loyaltyCache = {}     -- [citizenid|station|owner] = { count, at }

local function loyaltyFor(st, citizenid)
    local pct = st.owner and Upgrades.effects(st).loyaltyPct or 0
    if pct <= 0 or not citizenid then return 0 end
    local key = citizenid .. '|' .. st.id .. '|' .. st.owner
    local cached = loyaltyCache[key]
    local now = GetGameTimer()
    if not cached or now - cached.at > 60000 then
        local count = MySQL.scalar.await([[SELECT COUNT(*) FROM pixel_fuelco_sessions WHERE citizenid = ? AND station_id = ?
            AND created_at >= NOW() - INTERVAL ? DAY AND owner = ? AND status = ? AND liters_delivered > 0]], {
            citizenid, st.id, Config.Loyalty.days, st.owner, 'finalized',
        })
        cached = { count = tonumber(count) or 0, at = now }
        loyaltyCache[key] = cached
    end
    return cached.count >= Config.Loyalty.fills and pct or 0
end

AddEventHandler('playerDropped', function()
    local citizenid = Bridge.citizenid(source)
    if not citizenid then return end
    local prefix = citizenid .. '|'
    for key in pairs(loyaltyCache) do
        if key:sub(1, #prefix) == prefix then loyaltyCache[key] = nil end
    end
end)

-- the fuel in a jerry can costs what the pump shows: the live promotion included
local function canPrice(st)
    local _, final = quoteFor(st)
    return final
end

local function canInfo(src, st)
    local jerry = Config.JerryCan
    if not sellsCans(st) then return nil end
    local item = Bridge.getItem(src, jerry.item)
    local info = item and type(item.info) == 'table' and item.info or nil
    return {
        fee = jerry.fee,
        capacity = jerry.capacity,
        has = item ~= nil,
        fuel = item and (tonumber(info and info.fuel) or 0) or 0,
    }
end

Rpc.register('fill:quote', function(src, payload)
    -- with no vehicle at the pump the terminal still opens, to sell jerry cans
    local st, vehicle
    if payload.canOnly then
        local err
        st, err = stationFor(src, payload)
        if not st then return Rpc.fail(err) end
    else
        st, vehicle = validate(src, payload)
        if not st then return Rpc.fail(vehicle) end
    end

    local level = vehicle and currentLevel(src, vehicle, payload.level) or Config.Fuel.tankSize
    local base, final, promo = quoteFor(st)
    local loyaltyPct = loyaltyFor(st, Bridge.citizenid(src))
    if loyaltyPct > 0 then
        -- same rule as the engine, so the quote matches what start will charge
        local loyal = math.max(PxLogic.cents(final * (1 - loyaltyPct / 100)), Config.Promos.minPrice)
        if loyal < final then final = loyal else loyaltyPct = 0 end
    end
    local balances = {}
    for _, account in ipairs(Config.Payment.methods) do balances[account] = Bridge.money(src, account) end

    return {
        ok = true,
        station = { id = st.cfg.center and st.id or nil, label = st.cfg.label, brand = st.cfg.brand, owned = st.owner ~= nil },
        base = base,
        price = final,
        promo = promo and { name = promo.name, kind = promo.kind, value = promo.value, endsAt = promo.endsAt } or nil,
        loyaltyPct = loyaltyPct,
        stock = (not st.unlimited) and st.stock or nil,
        level = level,
        tankSpace = vehicle and PxLogic.liters(PxFuel.space(level)) or 0,
        tankSize = Config.Fuel.tankSize,
        canOnly = vehicle == nil,
        balances = balances,
        accounts = Config.Payment.methods,
        defaultAccount = Config.Payment.default,
        flowRate = PxUpgrades.flowRate(Config.Filling.flowRate, st.upgrades),
        minLiters = Config.Filling.minLiters,
        jerry = canInfo(src, st),
        ui = Config.Pump.ui == 'full' and 'full' or 'compact',
    }
end)

Rpc.register('fill:start', function(src, payload)
    local st, vehicle, pump = validate(src, payload)
    if not st then return Rpc.fail(vehicle) end
    if not Bridge.validAccount(payload.account) then return Rpc.fail('bad_account') end
    if Fuel.isLocked(vehicle) then return Rpc.fail('vehicle_busy') end

    local citizenid = Bridge.citizenid(src)
    if not citizenid then return Rpc.fail('no_player') end

    -- everything that can wait on the database or throw happens before the tank is claimed
    local loyaltyPct = loyaltyFor(st, citizenid)
    local level = currentLevel(src, vehicle, payload.level)
    if Fuel.isLocked(vehicle) then return Rpc.fail('vehicle_busy') end
    local vehicleKey = NetworkGetNetworkIdFromEntity(vehicle)

    -- claim the tank: two players starting on the same car at once can't both pay for the same space
    Fuel.claim(vehicle)
    local started, result = pcall(engine.start, engine, src, {
        requestId = payload.requestId,
        mode = payload.mode,
        amount = payload.amount,
        account = payload.account,
    }, {
        station = st,
        stationLabel = st.cfg.label,
        base = Stations.basePrice(st),
        promos = Stations.livePromos(st),
        tankSpace = PxLogic.liters(PxFuel.space(level)),
        vehicleKey = vehicleKey,
        vehicle = vehicle,
        baseLevel = level,
        citizenid = citizenid,
        flowRate = PxUpgrades.flowRate(Config.Filling.flowRate, st.upgrades),
        loyaltyPct = loyaltyPct,
        nozzle = Config.Pump.nozzleFlow ~= false and not st.aviation,
    })

    -- One place decides the tank's lock: only a fill running right now on this very vehicle keeps it.
    -- An error, a refusal or a replay of a fill that has ended all let it go.
    if started and engine:holds(result, vehicleKey) then
        Fuel.lock(vehicle)
    else
        Fuel.unlock(vehicle)
    end
    if not started then error(result, 0) end
    if not result.ok then return result end

    local session = result.session
    if not engine:holds(result, vehicleKey) then
        -- a replay of a fill that already ended: same answer, nothing more to watch
        return { ok = true, session = { id = session.id, reserved = session.reserved, unitPrice = session.unitPrice,
            basePrice = session.basePrice, promoName = session.promoName, charged = session.charged, account = session.account,
            loyaltyPct = session.loyaltyPct, flowRate = session.flowRate, phase = session.phase } }
    end
    session.pump = pump
    startWatchdog()
    if not session.unlimited then Stations.changed(st) end

    return {
        ok = true,
        session = {
            id = session.id,
            reserved = session.reserved,
            unitPrice = session.unitPrice,
            basePrice = session.basePrice,
            promoName = session.promoName,
            charged = session.charged,
            account = session.account,
            loyaltyPct = session.loyaltyPct,
            flowRate = session.flowRate,
            phase = session.phase,
            insertSeconds = Config.Pump.insertSeconds or 60,
        },
    }
end)

-- The nozzle is in the car: the server checks where everyone stands, then the fuel starts to run.
Rpc.register('fill:insert', function(src, payload)
    if type(payload.sessionId) ~= 'string' then return Rpc.fail('bad_request') end
    local session = engine.sessions[payload.sessionId]
    if not session or session.src ~= src then return Rpc.fail('no_session') end
    local vehicle = session.vehicle
    if not vehicle or not DoesEntityExist(vehicle) then return Rpc.fail('no_vehicle') end
    if engineRunning(vehicle) then return Rpc.fail('engine_on') end
    local result = engine:insert(payload.sessionId, src, {
        player = Stations.playerCoords(src), cap = payload.cap, car = GetEntityCoords(vehicle), pump = session.pump,
    }, { hoseLength = Config.Pump.hoseLength, capReach = Config.Pump.capReach or 1.2, carToCap = 3.5 })
    return result
end)

Rpc.register('fill:stop', function(src, payload)
    if type(payload.sessionId) ~= 'string' then return Rpc.fail('bad_request') end
    return settle(payload.sessionId, 'stopped', src)
end)

AddEventHandler('playerDropped', function()
    local session = engine:sessionOf(source)
    if session then finish(session.id, 'disconnect') end
end)

-- Jerry cans. One can action at a time per player, so two quick clicks can't pour the same litres twice
-- or buy two cans past the "already have one" check.
local canLock = PxLogic.newLock(Wait)

local function oneAtATime(name, handler)
    Rpc.register(name, function(src, payload)
        local key = 'can:' .. tostring(src)
        if not canLock.acquire(key, 3000, GetGameTimer) then return Rpc.fail('can_busy') end
        local ok, result = pcall(handler, src, payload)
        canLock.release(key)
        if not ok then error(result, 0) end
        return result
    end)
end

-- Buying puts an empty can in the inventory first, so a full inventory costs nothing.
oneAtATime('can:buy', function(src, payload)
    local jerry = Config.JerryCan
    if not jerry.enabled then return Rpc.fail('bad_request') end
    local st, err = stationFor(src, payload)
    if not st then return Rpc.fail(err) end
    if not sellsCans(st) then return Rpc.fail('shop_locked') end
    if not Bridge.validAccount(payload.account) then return Rpc.fail('bad_account') end
    if engine:replay('can:buy', src, payload.requestId) then return Rpc.fail('duplicate') end
    if Bridge.getItem(src, jerry.item) then return Rpc.fail('can_have') end
    if not Bridge.canAddItem(src, jerry.item, 1) or not Bridge.addItem(src, jerry.item, 1, { fuel = 0, ammo = 0 }) then
        return Rpc.fail('inventory_full')
    end

    local result = engine:instant(src, { requestId = payload.requestId, kind = 'can:buy', liters = jerry.capacity, fee = jerry.fee, account = payload.account }, {
        station = st, base = canPrice(st), citizenid = Bridge.citizenid(src),
    })

    local item = Bridge.getItem(src, jerry.item)
    if not result.ok then
        if item then Bridge.removeItem(src, jerry.item, 1, item.slot) end
        return result
    end
    if item then Bridge.setCanFuel(src, item, jerry.capacity) end
    return result
end)

oneAtATime('can:refill', function(src, payload)
    local jerry = Config.JerryCan
    if not jerry.enabled then return Rpc.fail('bad_request') end
    local st, err = stationFor(src, payload)
    if not st then return Rpc.fail(err) end
    if not sellsCans(st) then return Rpc.fail('shop_locked') end
    if not Bridge.validAccount(payload.account) then return Rpc.fail('bad_account') end

    local item = Bridge.getItem(src, jerry.item)
    if not item then return Rpc.fail('can_none') end
    local inCan = tonumber(type(item.info) == 'table' and item.info.fuel) or 0
    local liters = PxLogic.liters(jerry.capacity - inCan)
    if liters < 0.5 then return Rpc.fail('can_full') end

    -- Right after the payment, with nothing waiting in between: the can in that very slot must still be the
    -- one we priced (same litres), and it is filled there and then. Anything else undoes the sale.
    local function deliverToSlot()
        local now = Bridge.getItemInSlot(src, item.slot)
        local fuelNow = now and now.name == jerry.item and tonumber(type(now.info) == 'table' and now.info.fuel) or nil
        if not fuelNow or math.abs(fuelNow - inCan) >= 0.01 then return false end
        return Bridge.setCanFuel(src, now, PxLogic.liters(math.min(jerry.capacity, inCan + liters))) ~= false
    end

    return engine:instant(src, { requestId = payload.requestId, kind = 'can:refill', liters = liters, fee = 0,
        account = payload.account, deliver = deliverToSlot }, {
        station = st, base = canPrice(st), citizenid = Bridge.citizenid(src),
    })
end)

-- Pouring a can into a vehicle. The litres come from the item the server sees, not from the client.
oneAtATime('can:pour', function(src, payload)
    local jerry = Config.JerryCan
    if not jerry.enabled then return Rpc.fail('bad_request') end

    local vehicle = Fuel.vehicleFromNet(payload.netId)
    local coords = Stations.playerCoords(src)
    if not vehicle or not coords or #(GetEntityCoords(vehicle) - coords) > jerry.pourDistance + 2.0 then return Rpc.fail('no_vehicle') end
    if Fuel.isElectric(vehicle) then return Rpc.fail('electric') end
    if Fuel.isLocked(vehicle) then return Rpc.fail('vehicle_busy') end

    local ped = GetPlayerPed(src)
    if GetSelectedPedWeapon and GetSelectedPedWeapon(ped) ~= joaat(jerry.weapon) then return Rpc.fail('can_none') end

    local item = Bridge.getItem(src, jerry.item)
    if not item then return Rpc.fail('can_none') end
    local inCan = tonumber(type(item.info) == 'table' and item.info.fuel) or 0
    if inCan <= 0 then return Rpc.fail('can_empty') end

    local level = currentLevel(src, vehicle, payload.level)
    local liters = PxLogic.liters(math.min(inCan, PxFuel.space(level)))
    if liters < 0.1 then return Rpc.fail('tank_full') end

    if not Bridge.setCanFuel(src, item, PxLogic.liters(inCan - liters)) then return Rpc.fail('internal') end
    Fuel.set(vehicle, PxFuel.add(level, liters))
    return { ok = true, liters = liters, left = PxLogic.liters(inCan - liters) }
end)

-- Fills left open by a restart or a crash. The fuel that went in stays in the tank (state bags outlive the
-- resource), so the customer pays for what the last checkpoint saw, gets the rest back, and only the litres
-- that never left the station go back to its stock. A crash that lost the vehicles errs the same way: by at
-- most one checkpoint (3 seconds of flow).
function Fill.recover()
    local rows = MySQL.query.await('SELECT * FROM pixel_fuelco_sessions WHERE status = ?', { 'active' })
    for _, row in ipairs(rows or {}) do
        local settlement = FillEngine.recoverSettlement({
            charged = row.charged, reserved = row.liters_reserved, reservedCost = row.reserved_cost,
            unitPrice = row.unit_price, delivered = row.liters_delivered,
        })
        local claimed = MySQL.update.await([[UPDATE pixel_fuelco_sessions SET status = ?, reason = ?, total = ?, refunded = ?, cogs = ?,
            finished_at = NOW() WHERE id = ? AND status = ?]], {
            'recovered', 'restart', settlement.total, settlement.refund, settlement.cogs, row.id, 'active',
        })
        if claimed == 1 then
            local st = Stations.get(row.station_id)
            local sameOwner = st and st.owner and st.owner == row.owner
            if sameOwner and settlement.returnLiters > 0 then Stations.addStock(st, settlement.returnLiters, settlement.returnCost) end
            if sameOwner and settlement.total > 0 then
                Stations.addBalance(st, settlement.total, row.owner)
                Db.log(st.id, row.owner, 'sale', { amount = settlement.total, liters = settlement.delivered, cogs = settlement.cogs, actor = row.citizenid, note = 'restart' })
            end
            if settlement.refund > 0 then Db.payout(row.citizenid, row.account, settlement.refund, 'fuel_refund') end
        end
    end
    if rows and #rows > 0 then print(('[pixel-fuelco] settled %d fill(s) left open by the last shutdown'):format(#rows)) end
end

-- On a resource stop, write each running fill's litres one last time. The queries go to oxmysql, which is
-- still running, and Fill.recover settles them on the next start.
AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    local clock = GetGameTimer()
    for _, session in pairs(engine.sessions) do
        if session.status == 'active' then
            local delivered = engine:deliveredNow(session, clock)
            MySQL.update('UPDATE pixel_fuelco_sessions SET liters_delivered = ? WHERE id = ? AND status = ?', { delivered, session.id, 'active' })
        end
    end
end)
