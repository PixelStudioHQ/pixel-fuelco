-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- Selling a replacement tablet at the office. Pure, like the fill engine: the game and the
-- inventory are reached through io. It never charges twice.
--
-- io = { now(), wait(ms), hasItem(src), charge(src, amount), give(src), refund(src, amount), deposit(amount, ctx),
--        citizenid(src), recordGrant(citizenid, stationId) -> true the first time only }

TabletShop = {}
TabletShop.__index = TabletShop

local function fail(err, data)
    return { ok = false, err = err, data = data }
end

function TabletShop.new(io)
    return setmetatable({ io = io, lock = PxLogic.newLock(io.wait) }, TabletShop)
end

-- ctx: { role, roles = { 'owner', ... }, price, stationId }
function TabletShop:buy(src, ctx)
    local allowed = false
    for _, role in ipairs(ctx.roles or {}) do
        if role == ctx.role then allowed = true end
    end
    if not ctx.role or not allowed then return fail('no_permission') end

    -- one purchase per player at a time, so two quick clicks can't both pass the "has one" check
    local key = 'player:' .. tostring(src)
    if not self.lock.acquire(key, 3000, self.io.now) then return fail('busy') end

    local ok, result = pcall(function()
        local io = self.io
        if io.hasItem(src) then return fail('tablet_have') end
        if not io.charge(src, ctx.price) then return fail('no_money', { amount = ctx.price }) end
        if not io.give(src) then
            io.refund(src, ctx.price)
            return fail('inventory_full')
        end
        io.deposit(ctx.price, ctx)
        return { ok = true, price = ctx.price }
    end)

    self.lock.release(key)
    if not ok then return fail('internal') end
    return result
end

-- The free tablet that comes with a station: once per character per station, and not while carrying one.
-- Passing a station back and forth between two players can't mint tablets.
function TabletShop:grant(src, stationId)
    local io = self.io
    if not src or not stationId or io.hasItem(src) then return false end
    local citizenid = io.citizenid(src)
    if not citizenid then return false end
    if not io.recordGrant(citizenid, stationId) then return false end
    return io.give(src) == true
end
