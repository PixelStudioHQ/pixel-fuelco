-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- The station safe: staff with the right role put their own money in, or take the station's money out.
-- Pure, like the fill engine: money, the database and the clock come in through io. Double clicks, two
-- players at once and failures halfway move the money once or not at all.
--
-- io = {
--   now(), lock (a PxLogic lock shared with ownership changes),
--   playerMoney(src, account), take(src, account, amount), give(src, account, amount),
--   credit(station, amount, owner) -> bool, debit(station, amount, owner) -> bool, log(station, kind, data)
-- credit and debit only touch the row while it still belongs to owner (a WHERE on the owner in SQL).
-- }

Safe = {}
Safe.__index = Safe

local function fail(err, data)
    return { ok = false, err = err, data = data }
end

function Safe.new(io)
    return setmetatable({ io = io }, Safe)
end

local function validAccount(accounts, account)
    for _, name in ipairs(accounts or {}) do
        if name == account then return true end
    end
    return false
end

-- ctx: { station, role, citizenid, name, max, accounts, officeOnly, atOffice }
local function prepare(ctx, payload, perm)
    if not ctx.station or not ctx.station.owner then return nil, 'no_access' end
    if not PxLogic.hasPerm(ctx.role, perm) then return nil, 'no_permission' end
    -- money only moves at the station's office (Config.Safe.officeOnly): the tablet shows it, nothing more
    if ctx.officeOnly and not ctx.atOffice then return nil, 'safe_office_only' end
    if not validAccount(ctx.accounts, payload.account) then return nil, 'bad_account' end
    local amount, err = PxLogic.safeAmount(payload.amount, ctx.max)
    if not amount then return nil, err end
    return amount
end

-- The station lock is the one ownership changes take too, so a sale can't pay out a balance that is
-- being withdrawn at the same moment.
function Safe:run(ctx, fn)
    local key = ctx.station.id
    if not self.io.lock.acquire(key, 5000, self.io.now) then return fail('station_busy') end
    local ok, result = pcall(fn)
    self.io.lock.release(key)
    if not ok then return fail('internal') end
    return result
end

function Safe:deposit(src, ctx, payload)
    local amount, err = prepare(ctx, payload, 'deposit')
    if not amount then return fail(err, { max = ctx.max }) end
    local owner = ctx.station.owner

    return self:run(ctx, function()
        local io = self.io
        if ctx.station.owner ~= owner then return fail('no_access') end
        if io.playerMoney(src, payload.account) < amount then return fail('no_money', { amount = amount }) end
        if not io.take(src, payload.account, amount) then return fail('no_money', { amount = amount }) end
        if not io.credit(ctx.station, amount, owner) then
            io.give(src, payload.account, amount)
            return fail('internal')
        end
        io.log(ctx.station, 'deposit', { amount = amount, actor = ctx.citizenid, actorName = ctx.name, note = payload.account })
        return { ok = true, amount = amount, balance = ctx.station.balance }
    end)
end

function Safe:withdraw(src, ctx, payload)
    local amount, err = prepare(ctx, payload, 'withdraw')
    if not amount then return fail(err, { max = ctx.max }) end
    local owner = ctx.station.owner

    return self:run(ctx, function()
        local io = self.io
        if ctx.station.owner ~= owner then return fail('no_access') end
        -- the database decides: it only takes the money if it is there
        if not io.debit(ctx.station, amount, owner) then return fail('withdraw_no_balance') end
        if not io.give(src, payload.account, amount) then
            io.credit(ctx.station, amount, owner)
            return fail('internal')
        end
        io.log(ctx.station, 'withdraw', { amount = -amount, actor = ctx.citizenid, actorName = ctx.name, note = payload.account })
        return { ok = true, amount = amount, balance = ctx.station.balance }
    end)
end
