-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- Robbing a station's safe. Pure: server/heist.lua wires it to the game.
--
-- The server decides everything: whether a robbery may start (owned station, money in the safe, enough police,
-- no cooldown, the tool in hand, standing at the office), how long it takes, and what it pays. The client only
-- plays the drill animation, the progress bar and an optional minigame, and then asks to finish; the server
-- checks the time has really passed and the robber is still there.
--
-- io = {
--   now() ms, time() unix seconds, wait(ms), citizenid(src), police(), staffOnline(st),
--   hasItem(src, item), takeItem(src, item) -> bool,
--   distance(src, st) -> metres to the safe or nil, dead(src),
--   saveCooldown(kind, key, untilUnix)       kind 'station' or 'player'; kept in the database across restarts
--   balance(st) -> what the safe holds now, steal(st, amount, owner) -> bool (one guarded statement),
--   pay(src, amount), alert(src, st), notifyOwner(st, amount), log(kind, data), ask(st, src) -> ok, reason
-- }
-- cfg = Config.Robbery

Robbery = {}
Robbery.__index = Robbery

local function fail(err, data)
    return { ok = false, err = err, data = data }
end

function Robbery.new(io, cfg)
    return setmetatable({
        io = io, cfg = cfg,
        active = {},        -- [stationId] = job
        byPlayer = {},      -- [src] = stationId
        stationCooldown = {},   -- [stationId] = unix time it can be robbed again
        playerCooldown = {},    -- [citizenid] = unix time
        lock = PxLogic.newLock(io.wait),
        seq = 0,
    }, Robbery)
end

-- what a robbery of this balance would take: a share, whole money, never over the cap
-- cooldowns saved before a restart: { { kind, key, untilAt } }
function Robbery:loadCooldowns(rows)
    for _, row in ipairs(rows or {}) do
        local list = row.kind == 'station' and self.stationCooldown or row.kind == 'player' and self.playerCooldown or nil
        if list then list[row.key] = math.max(list[row.key] or 0, tonumber(row.untilAt) or 0) end
    end
end

local function cool(self, kind, key, minutes)
    local untilAt = self.io.time() + math.floor((minutes or 0) * 60)
    local list = kind == 'station' and self.stationCooldown or self.playerCooldown
    list[key] = untilAt
    self.io.saveCooldown(kind, key, untilAt)
end

-- how long a robbery may run before it counts as abandoned: the drill time plus a little for lag
local function deadline(self, job)
    return job.startedAt + (self.cfg.seconds + (self.cfg.graceSeconds or 15)) * 1000
end

function Robbery.take(balance, cfg)
    local share = math.floor((tonumber(balance) or 0) * (cfg.percent or 0) / 100)
    return math.max(0, math.min(share, cfg.cap or share))
end

function Robbery:start(src, st)
    local io, cfg = self.io, self.cfg
    if not cfg.enabled then return fail('robbery_off') end
    if not st or not st.owner then return fail('robbery_not_owned') end
    local citizenid = io.citizenid(src)
    if not citizenid then return fail('no_player') end
    if citizenid == st.owner or (st.staff and st.staff[citizenid]) then return fail('robbery_own_station') end

    if not self.lock.acquire(st.id, 3000, io.now) then return fail('station_busy') end
    local ok, result = pcall(function()
        local now, unix = io.now(), io.time()
        if self.active[st.id] then return fail('robbery_in_progress') end
        if self.byPlayer[src] then return fail('robbery_in_progress') end
        if (self.stationCooldown[st.id] or 0) > unix then
            return fail('robbery_cooldown', { minutes = math.ceil((self.stationCooldown[st.id] - unix) / 60) })
        end
        if (self.playerCooldown[citizenid] or 0) > unix then
            return fail('robbery_cooldown', { minutes = math.ceil((self.playerCooldown[citizenid] - unix) / 60) })
        end
        local d = io.distance(src, st)
        if not d or d > cfg.maxDistance then return fail('too_far') end
        if io.dead(src) then return fail('no_player') end
        if io.police() < (cfg.minPolice or 0) then return fail('robbery_police', { count = cfg.minPolice }) end
        -- nobody robs a station whose people are all asleep: the owner or a staff member must be on
        if cfg.requireOnline ~= false and not io.staffOnline(st) then return fail('robbery_nobody') end
        if cfg.item and not io.hasItem(src, cfg.item) then return fail('robbery_item', { item = cfg.itemLabel or cfg.item }) end
        if Robbery.take(io.balance(st), cfg) < (cfg.minTake or 1) then return fail('robbery_empty') end
        local allowed, reason = io.ask(st, src)
        if not allowed then return fail('robbery_blocked', { reason = reason }) end

        -- the drill is used up now, and must still be there to use up
        if cfg.item and cfg.consumeItem and not io.takeItem(src, cfg.item) then return fail('robbery_item', { item = cfg.itemLabel or cfg.item }) end
        self.seq = self.seq + 1
        local job = { token = ('%d-%d'):format(now, self.seq), src = src, citizenid = citizenid, stationId = st.id,
            owner = st.owner, startedAt = now, station = st }
        self.active[st.id] = job
        self.byPlayer[src] = st.id
        -- the station can't be tried again right away, whatever happens next, restarts included
        cool(self, 'station', st.id, cfg.cooldownMinutes)
        io.alert(src, st)
        io.log('robbery_start', { station = st, citizenid = citizenid, src = src })
        return { ok = true, token = job.token, seconds = cfg.seconds }
    end)
    self.lock.release(st.id)
    if not ok then error(result, 0) end
    return result
end

local function clear(self, job)
    self.active[job.stationId] = nil
    if self.byPlayer[job.src] == job.stationId then self.byPlayer[job.src] = nil end
end

-- The client says the drilling is done. passed = the minigame result (a failed one ends it with nothing).
function Robbery:finish(src, st, token, passed)
    local io, cfg = self.io, self.cfg
    local job = st and self.active[st.id]
    if not job or job.src ~= src or job.token ~= token then return fail('robbery_none') end

    local now = io.now()
    -- too late: the drill was left, or the robber went away and came back
    if now > deadline(self, job) then
        clear(self, job)
        cool(self, 'player', job.citizenid, cfg.playerCooldownMinutes)
        io.log('robbery_failed', { station = st, citizenid = job.citizenid, src = src, reason = 'expired' })
        return fail('robbery_expired')
    end
    -- the drill takes its time; a client that asks early is either lagging (a second of slack) or lying
    if now - job.startedAt < (cfg.seconds - 1) * 1000 then
        io.log('robbery_suspect', { station = st, citizenid = job.citizenid, src = src, reason = 'too_early' })
        return fail('robbery_not_done')
    end
    local d = io.distance(src, st)
    if not d or d > cfg.maxDistance or io.dead(src) then
        clear(self, job)
        io.log('robbery_suspect', { station = st, citizenid = job.citizenid, src = src, reason = 'left' })
        return fail('robbery_left')
    end
    clear(self, job)
    cool(self, 'player', job.citizenid, cfg.playerCooldownMinutes)
    if not passed then
        io.log('robbery_failed', { station = st, citizenid = job.citizenid, src = src })
        return fail('robbery_failed')
    end

    local amount = Robbery.take(io.balance(st), cfg)
    if amount <= 0 or not io.steal(st, amount, job.owner) then
        io.log('robbery_failed', { station = st, citizenid = job.citizenid, src = src, reason = 'empty' })
        return fail('robbery_empty')
    end
    io.pay(src, amount)
    io.notifyOwner(st, amount)
    io.log('robbery_done', { station = st, citizenid = job.citizenid, src = src, amount = amount })
    return { ok = true, amount = amount }
end

-- the robber gave up, died, or left the server: the job ends, the cooldown stays
function Robbery:abandon(src, reason)
    local stationId = self.byPlayer[src]
    local job = stationId and self.active[stationId]
    if not job then return false end
    clear(self, job)
    cool(self, 'player', job.citizenid, self.cfg.playerCooldownMinutes)
    self.io.log('robbery_failed', { stationId = stationId, citizenid = job.citizenid, src = src, reason = reason or 'abandoned' })
    return true
end

function Robbery:hasActive()
    return next(self.active) ~= nil
end

-- The server's own watch while drills run (every second or two): a robber who walks away from the safe, dies,
-- or lets the drill sit past its time loses the robbery. The client is never trusted to say it stayed.
function Robbery:watch()
    local ended = {}
    for stationId, job in pairs(self.active) do
        local d = self.io.distance(job.src, job.station)
        local reason = nil
        if self.io.now() > deadline(self, job) then reason = 'expired'
        elseif not d or d > self.cfg.maxDistance then reason = 'left'
        elseif self.io.dead(job.src) then reason = 'died' end
        if reason then ended[#ended + 1] = { src = job.src, stationId = stationId, reason = reason } end
    end
    for _, e in ipairs(ended) do self:abandon(e.src, e.reason) end
    return ended
end
