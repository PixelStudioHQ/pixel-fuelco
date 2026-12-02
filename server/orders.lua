-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- Fuel orders as a state machine. Pure, like the fill engine: the database and the clock come in through io.
-- A restart, a dropped driver or a double click never loses or doubles an order.
--
-- States: unpaid (a row that never got paid, removed on start), pending (direct delivery, counting down),
-- awaiting (waiting for pickup at the depot), in_transit (a driver has it), delivered, cancelled, failed.
--
-- io = {
--   now()                                   unix seconds
--   insertUnpaid(order) -> id
--   pay(id, owner, total) -> bool           takes the cost from the station and opens the order, one statement
--   dropUnpaid(id)
--   transition(id, from, to, fields) -> bool  status change guarded by the current status
--   deliver(id, from, order) -> bool        status delivered and stock added, one statement
--   refund(id, from, to, amount, order) -> bool  status change and money back to the station, one statement
--   charge(order, amount) -> bool, credit(order, amount)   station balance, guarded by the owner
--   log(order, kind, data), changed(order)
-- }

Orders = {}
Orders.__index = Orders

local OPEN = { pending = true, awaiting = true, in_transit = true }

local function fail(err, data)
    return { ok = false, err = err, data = data }
end

function Orders.new(io, cfg)
    return setmetatable({ io = io, cfg = cfg or Config.Supply, open = {} }, Orders)
end

function Orders.isOpen(status)
    return OPEN[status] == true
end

-- Which ways of getting fuel the server allows. Old configs only had mode = 'direct' or 'tanker'.
function Orders:modes()
    local cfg = self.cfg
    local direct = cfg.direct.enabled
    local tanker = cfg.tanker.enabled
    if direct == nil and tanker == nil then
        direct, tanker = cfg.mode ~= 'tanker', cfg.mode == 'tanker'
    end
    return { direct = direct ~= false and direct ~= nil, tanker = tanker ~= false and tanker ~= nil }
end

-- Price and time for an order. ctx = { wholesale, deliveryMult, stock, capacity, pending }
function Orders:quote(liters, mode, ctx)
    local cfg = self.cfg
    local modes = self:modes()
    if not modes[mode] then return fail('order_mode_off') end

    liters = math.floor(PxLogic.number(liters) or 0)
    if liters < cfg.minOrder or liters > cfg.maxOrder then return fail('order_bad_amount') end
    if mode == 'tanker' and liters > cfg.tanker.maxLoad then return fail('order_over_load', { max = cfg.tanker.maxLoad }) end

    local free = (ctx.capacity or 0) - (ctx.stock or 0) - (ctx.pending or 0)
    if liters > free then return fail('order_no_room', { free = math.max(0, math.floor(free)) }) end

    local perLiter = ctx.wholesale + (mode == 'direct' and (cfg.direct.surchargePerLiter or 0) or 0)
    local total = PxLogic.money(liters * perLiter)
    return {
        ok = true, liters = liters, mode = mode, total = total, unitCost = total / liters,
        etaSeconds = mode == 'direct' and math.floor(cfg.direct.delayMinutes * 60 * (ctx.deliveryMult or 1)) or nil,
    }
end

-- ctx = quote ctx plus { stationId, owner, actor, auto }
function Orders:create(ctx, liters, mode)
    local q = self:quote(liters, mode, ctx)
    if not q.ok then return q end
    local io = self.io
    local at = io.now()

    local order = {
        stationId = ctx.stationId, owner = ctx.owner, liters = q.liters, unitCost = q.unitCost, totalCost = q.total,
        mode = q.mode, status = q.mode == 'direct' and 'pending' or 'awaiting', createdAt = at, createdBy = ctx.actor,
        dueAt = q.etaSeconds and at + q.etaSeconds or nil, deliveryMult = ctx.deliveryMult or 1,
    }
    -- the row exists before the money moves, and the money only moves if the row is still unpaid
    order.id = io.insertUnpaid(order)
    if not order.id then return fail('internal') end
    if not io.pay(order.id, ctx.owner, q.total, order) then
        io.dropUnpaid(order.id)
        return fail('order_no_balance', { amount = q.total })
    end

    self.open[order.id] = order
    io.log(order, ctx.auto and 'auto_order' or 'order', { amount = -q.total, liters = q.liters, actor = ctx.actor, note = '#' .. order.id })
    io.changed(order)
    return { ok = true, id = order.id, total = q.total, mode = q.mode, dueAt = order.dueAt }
end

function Orders:get(id)
    return self.open[tonumber(id) or -1]
end

function Orders:pendingLiters(stationId)
    local total = 0
    for _, order in pairs(self.open) do
        if order.stationId == stationId then total = total + order.liters end
    end
    return total
end

local function apply(self, order, to, fields)
    order.status = to
    for k, v in pairs(fields or {}) do
        if v == false then order[k] = nil else order[k] = v end
    end
    if not OPEN[to] then self.open[order.id] = nil end
end

-- io fields: driver, driverName, dueAt, mode (false clears)
function Orders:move(order, from, to, fields)
    if not self.io.transition(order.id, from, to, fields or {}) then return false end
    apply(self, order, to, fields)
    self.io.changed(order)
    return true
end

-- A staff member takes the run. A driver who dropped or was caught by a restart keeps a claim on it for a while.
function Orders:accept(id, stationId, driver)
    local order = self:get(id)
    if not order or order.stationId ~= stationId or order.status ~= 'awaiting' then return fail('order_not_found') end
    local at = self.io.now()
    if order.driver and order.driver ~= driver.citizenid and order.dueAt and order.dueAt > at then
        return fail('order_claimed', { name = order.driverName })
    end
    local deadline = at + self.cfg.tanker.timeoutMinutes * 60
    if not self:move(order, { 'awaiting' }, 'in_transit', { driver = driver.citizenid, driverName = driver.name, dueAt = deadline }) then
        return fail('order_changed')
    end
    self.io.log(order, 'tanker', { liters = order.liters, actor = driver.citizenid, actorName = driver.name, note = '#' .. order.id })
    return { ok = true, order = order }
end

-- Delivered once: the status and the stock change in one statement, so a second call finds nothing to do.
function Orders:deliver(id)
    local order = self:get(id)
    if not order then return fail('order_not_found') end
    local from = order.status
    if from ~= 'pending' and from ~= 'in_transit' then return fail('order_changed') end
    if not self.io.deliver(order.id, { from }, order) then return fail('order_changed') end
    apply(self, order, 'delivered')
    self.io.log(order, 'delivery', { liters = order.liters, amount = 0, cogs = order.totalCost, note = '#' .. order.id })
    self.io.changed(order)
    return { ok = true, order = order }
end

-- Part of a run's load reaches the tank (a tanker unloading in steps). The station gets those litres at their
-- share of the cost and the order keeps the rest; the last part delivers it. Each step is one guarded write
-- (io.deliverPart, checked against the litres the order holds now), so no part counts twice.
function Orders:deliverPart(id, liters)
    local order = self:get(id)
    if not order or order.status ~= 'in_transit' then return fail('order_changed') end
    liters = PxLogic.liters(math.min(tonumber(liters) or 0, order.liters))
    if liters <= 0 then return { ok = true, liters = 0, remaining = order.liters } end
    if liters >= order.liters - 0.005 then
        local r = self:deliver(id)
        if not r.ok then return r end
        return { ok = true, liters = liters, remaining = 0, done = true }
    end
    local cost = PxLogic.cents(order.totalCost * liters / order.liters)
    if not self.io.deliverPart(order.id, order.liters, liters, cost, order) then return fail('order_changed') end
    order.liters = PxLogic.liters(order.liters - liters + 1e-7)
    order.totalCost = PxLogic.cents(order.totalCost - cost)
    self.io.log(order, 'delivery', { liters = liters, amount = 0, cogs = cost, note = '#' .. order.id })
    self.io.changed(order)
    return { ok = true, liters = liters, remaining = order.liters }
end

local function refundTo(self, order, to, share, kind, actor)
    local amount = PxLogic.money(order.totalCost * share)
    if not self.io.refund(order.id, { order.status }, to, amount, order) then return fail('order_changed') end
    apply(self, order, to)
    order.refunded = amount
    if amount > 0 then self.io.log(order, kind or 'order_refund', { amount = amount, liters = order.liters, actor = actor, note = '#' .. order.id }) end
    self.io.changed(order)
    return { ok = true, refund = amount, order = order }
end

-- From the tablet. A run already on the road only gives part of the cost back.
function Orders:cancel(id, stationId, actor)
    local order = self:get(id)
    if not order or (stationId and order.stationId ~= stationId) then return fail('order_not_found') end
    local share = order.status == 'in_transit' and self.cfg.tanker.refundOnCancel or 1
    return refundTo(self, order, 'cancelled', share, 'order_refund', actor)
end

-- Every open order of a station that leaves its owner, fully refunded.
function Orders:closeStation(stationId)
    local list = {}
    for _, order in pairs(self.open) do
        if order.stationId == stationId then list[#list + 1] = order end
    end
    local out = {}
    for _, order in ipairs(list) do
        local r = refundTo(self, order, 'cancelled', 1, 'order_refund')
        if r.ok then out[#out + 1] = order end
    end
    return out
end

-- Switching a waiting pickup to direct delivery costs the direct surcharge.
function Orders:toDirect(order, fee)
    if not self:modes().direct then return fail('order_mode_off') end
    local io = self.io
    if fee > 0 and not io.charge(order, fee) then return fail('order_no_balance', { amount = fee }) end
    local due = io.now() + math.floor(self.cfg.direct.delayMinutes * 60 * (order.deliveryMult or 1))
    if not self:move(order, { order.status }, 'pending', { mode = 'direct', dueAt = due, driver = false, driverName = false }) then
        if fee > 0 then io.credit(order, fee) end
        return fail('order_changed')
    end
    order.totalCost = order.totalCost + fee
    if fee > 0 then io.log(order, 'order', { amount = -fee, note = '#' .. order.id .. ' direct' }) end
    return { ok = true, order = order, fee = fee }
end

function Orders:directFee(order)
    return PxLogic.money(order.liters * (self.cfg.direct.surchargePerLiter or 0))
end

function Orders:switchToDirect(id, stationId)
    local order = self:get(id)
    if not order or order.stationId ~= stationId or order.status ~= 'awaiting' then return fail('order_not_found') end
    return self:toDirect(order, self:directFee(order))
end

-- Back on the board. keepClaim holds it for the same driver for a while (a disconnect or a restart).
function Orders:release(order, keepClaim)
    local fields = { driver = false, driverName = false, dueAt = false }
    if keepClaim then
        fields = { dueAt = self.io.now() + (self.cfg.tanker.claimHoldMinutes or 0) * 60 }
    end
    return self:move(order, { 'in_transit' }, 'awaiting', fields)
end

-- A run that went wrong, by the server owner's policy for that reason:
--   requeue   back to waiting for pickup (someone can try again)
--   direct    converted to direct delivery, the surcharge comes out of the station account
--   refund    the order ends and part of its cost comes back
function Orders:fail(id, reason)
    local order = self:get(id)
    if not order or order.status ~= 'in_transit' then return fail('order_changed') end
    local policy = (self.cfg.tanker.onFail or {})[reason] or 'requeue'

    if policy == 'direct' and self:modes().direct then
        local r = self:toDirect(order, self:directFee(order))
        if r.ok then return { ok = true, policy = 'direct', order = order } end
        policy = 'requeue'
    end
    if policy == 'refund' then
        local r = refundTo(self, order, 'failed', self.cfg.tanker.refundOnFail, 'order_refund')
        if r.ok then r.policy = 'refund' end
        return r
    end
    if not self:release(order, false) then return fail('order_changed') end
    return { ok = true, policy = 'requeue', order = order }
end

-- The orders a driver had claimed, to give back to them when they log in again.
function Orders:claimedBy(citizenid)
    local out = {}
    for _, order in pairs(self.open) do
        if order.status == 'awaiting' and order.driver == citizenid then out[#out + 1] = order end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

-- On start: unpaid rows were never charged and go, runs that were on the road go back to the depot
-- (still held for their driver), direct orders keep their clock and deliver on the next tick if overdue.
function Orders:load(rows)
    for _, row in ipairs(rows) do
        if row.status == 'unpaid' then
            self.io.dropUnpaid(row.id)
        elseif OPEN[row.status] then
            self.open[row.id] = row
            if row.status == 'in_transit' then self:release(row, true) end
        end
    end
end

-- Once in a while: deliver what is due, end runs out of time, and free claims that ran out.
function Orders:tick()
    local at = self.io.now()
    local list = {}
    for _, order in pairs(self.open) do list[#list + 1] = order end
    table.sort(list, function(a, b) return a.id < b.id end)

    local events = {}
    for _, order in ipairs(list) do
        if order.status == 'pending' and order.dueAt and order.dueAt <= at then
            if self:deliver(order.id).ok then events[#events + 1] = { kind = 'delivered', order = order } end
        elseif order.status == 'in_transit' and order.dueAt and order.dueAt <= at then
            local r = self:fail(order.id, 'timeout')
            if r.ok then events[#events + 1] = { kind = 'failed', reason = 'timeout', policy = r.policy, order = order } end
        elseif order.status == 'awaiting' and order.driver and order.dueAt and order.dueAt <= at then
            self:move(order, { 'awaiting' }, 'awaiting', { driver = false, driverName = false, dueAt = false })
        end
    end
    return events
end
