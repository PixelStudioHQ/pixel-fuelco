-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- Unloading a tanker into a station's underground tank, step by step: take the hose from the trailer's valve,
-- connect it to the tank's fill point, open the valve, close it, disconnect, stow the hose. Pure: server/supply.lua
-- feeds it positions it measured itself.
--
-- Fuel only counts while the valve is open, at cfg.rate litres a second, never more than the trailer holds. The
-- caller commits what Unload.pending says in small steps (every few seconds, and when the valve closes or the
-- hose snaps), each step one guarded database write, so a restart or a crash loses at most the last few seconds
-- and nothing is ever delivered twice.
--
-- u = { phase = 'parked'|'hose'|'connected'|'flowing', trailerAt, valveAt, committedAt }
-- facts = { trailerAtSpot, trailerPos, valve, player, fill }   (positions)
-- cfg = { reach, hoseLength, rate, trailerToValve }

Unload = {}

local function fail(err) return { ok = false, err = err } end

function Unload.new()
    return { phase = 'parked' }
end

local function d(a, b)
    if not a or not b then return math.huge end
    return PxLogic.dist(a, b)
end

-- one step of the unload; the order of the steps is the whole point
function Unload.step(u, action, facts, cfg, now)
    local reach = cfg.reach or 2.0
    if action == 'take' then
        if u.phase ~= 'parked' then return fail('unload_order') end
        if not facts.trailerAtSpot then return fail('tanker_not_there') end
        -- the valve point comes from the client; it only counts if it is on the trailer the server sees
        if d(facts.valve, facts.trailerPos) > (cfg.trailerToValve or 9.0) then return fail('unload_valve') end
        if d(facts.player, facts.valve) > reach then return fail('unload_valve') end
        u.phase, u.valveAt, u.trailerAt = 'hose', facts.valve, facts.trailerPos
    elseif action == 'connect' then
        if u.phase ~= 'hose' then return fail('unload_order') end
        if d(facts.player, facts.fill) > reach then return fail('unload_fill') end
        if d(u.valveAt, facts.fill) > cfg.hoseLength then return fail('unload_hose') end
        u.phase = 'connected'
    elseif action == 'open' then
        if u.phase ~= 'connected' then return fail('unload_order') end
        if d(facts.player, u.valveAt) > reach then return fail('unload_valve') end
        u.phase, u.committedAt = 'flowing', now
    elseif action == 'close' then
        if u.phase ~= 'flowing' then return fail('unload_order') end
        u.phase = 'connected'
    elseif action == 'disconnect' then
        if u.phase ~= 'connected' then return fail('unload_order') end
        if d(facts.player, facts.fill) > reach then return fail('unload_fill') end
        u.phase = 'hose'
    elseif action == 'stow' then
        if u.phase ~= 'hose' then return fail('unload_order') end
        if d(facts.player, u.valveAt) > reach then return fail('unload_valve') end
        u.phase = 'parked'
    else
        return fail('bad_request')
    end
    return { ok = true, phase = u.phase }
end

-- litres run into the tank since the last commit, never more than the trailer still holds
function Unload.pending(u, now, rate, remaining)
    if u.phase ~= 'flowing' or not u.committedAt then return 0 end
    local liters = math.max(0, (now - u.committedAt) / 1000 * rate)
    return PxLogic.liters(math.min(liters, remaining or 0))
end

function Unload.committed(u, now)
    if u.phase == 'flowing' then u.committedAt = now end
end

-- What went wrong, if anything: the trailer moved with the hose on it (the hose snaps), or the hose was carried
-- too far from the valve (it drops back), or the driver died with it. facts = { trailerPos, player, dead }
function Unload.check(u, facts, cfg)
    if facts.dead and u.phase ~= 'parked' then return 'dropped' end
    if (u.phase == 'connected' or u.phase == 'flowing') and d(facts.trailerPos, u.trailerAt) > 1.5 then return 'snapped' end
    if u.phase == 'hose' and d(facts.player, u.valveAt) > cfg.hoseLength + 1.0 then return 'dropped' end
    return nil
end
