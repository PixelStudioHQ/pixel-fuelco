-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- Who may change a vehicle's fuel, and by how much. Pure: server/fuel.lua feeds it the facts it can see
-- (who drives, who owns the entity, what the state bag holds).
--
-- The rules:
--   - Only the server raises fuel: fills, jerry cans, admins, and other resources through the server export.
--   - A client may set a level only for a vehicle it drives, or owns on the network while nobody drives it.
--   - A vehicle's first level can come from a client once, within the spawn window (a garage restoring its
--     saved fuel). After a server-side spawn has set it, that one client set may only lower it.
--   - After that only the driver may lower fuel, by no more than the vehicle could burn since the last change
--     (a minute at most), and not too often.
--   - A trusted resource can let one client raise one vehicle once, through the server (grant), within a
--     per-character hourly budget that survives reconnecting.
--   - A tank the pump owns is locked; a pump's claim that is never confirmed runs out on its own.
--
-- io = { now() ms, citizenid(src) }
-- cfg = { graceMs, trusted = { [resource] = true }, trustedPerHour, maxBurnPerSecond, minSetGapMs, claimMs, grantMs }

FuelGuard = {}
FuelGuard.__index = FuelGuard

local EPS = 0.05
local HOUR = 3600000

function FuelGuard.new(io, cfg)
    return setmetatable({
        io = io,
        cfg = cfg,
        known = {},     -- [vehicle] = { level, firstAt, changedAt, burnAt, serverSet, clientFirstUsed }
        locked = {},    -- [vehicle] = true while a fill runs, or { claimAt } while a start is in flight
        grants = {},    -- [vehicle] = { src, untilMs }
        budgets = {},   -- [citizenid] = { count, since }
        lastSet = {},   -- [src] = ms
        expected = {},  -- [vehicle] = { level, untilMs }: a server write announced before it lands in the bag
    }, FuelGuard)
end

-- What the server knows. A vehicle it hasn't seen but that already carries a level (set before a restart,
-- or by another resource) is taken as known, with no spawn window.
function FuelGuard:entry(vehicle, bagValue)
    local k = self.known[vehicle]
    if k then return k end
    local level = PxFuel.clamp(bagValue)
    if not level then return nil end
    return self:seed(vehicle, level)
end

-- Every vehicle already in the world when the resource starts: its level stands, no window.
function FuelGuard:seed(vehicle, level)
    level = PxFuel.clamp(level)
    if not level then return nil end
    local k = { level = level, firstAt = -math.huge, changedAt = self.io.now(), clientFirstUsed = true }
    self.known[vehicle] = k
    return k
end

function FuelGuard:level(vehicle, bagValue)
    local k = self:entry(vehicle, bagValue)
    return k and k.level or nil
end

-- The server sets a level (fill, can, admin, the server export, a server-side state bag write).
function FuelGuard:serverSet(vehicle, level, bagValue)
    level = PxFuel.clamp(level)
    if not level then return nil end
    local now = self.io.now()
    local k = self:entry(vehicle, bagValue)
    if not k then
        k = { firstAt = now }
        self.known[vehicle] = k
    end
    k.level = level
    k.changedAt = now
    k.serverSet = true
    return level
end

-- Another server resource is about to write the state bag itself. FiveM can't tell us a server write from a
-- client's on the change handler, so it says so first; that one write is then the server's own.
function FuelGuard:expect(vehicle, level)
    level = PxFuel.clamp(level)
    if not level then return false end
    self.expected[vehicle] = { level = level, untilMs = self.io.now() + 2000 }
    return true
end

function FuelGuard:forget(vehicle)
    self.expected[vehicle] = nil
    self.known[vehicle] = nil
    self.locked[vehicle] = nil
    self.grants[vehicle] = nil
end

function FuelGuard:dropPlayer(src)
    self.lastSet[src] = nil
end

-- locks

function FuelGuard:claim(vehicle)
    self.locked[vehicle] = { claimAt = self.io.now() }
end

function FuelGuard:lock(vehicle)
    self.locked[vehicle] = true
end

function FuelGuard:unlock(vehicle)
    self.locked[vehicle] = nil
end

function FuelGuard:isLocked(vehicle)
    local l = self.locked[vehicle]
    if l == nil then return false end
    if l == true then return true end
    -- a claim nobody confirmed: the start that made it died, so the tank goes back to normal
    if self.io.now() - l.claimAt > (self.cfg.claimMs or 15000) then
        self.locked[vehicle] = nil
        return false
    end
    return true
end

-- trusted raises

local function spend(self, citizenid)
    local now = self.io.now()
    local b = self.budgets[citizenid]
    if not b or now - b.since > HOUR then
        b = { count = 0, since = now }
        self.budgets[citizenid] = b
    end
    if b.count >= (self.cfg.trustedPerHour or 0) then return false end
    b.count = b.count + 1
    return true
end

-- resource comes from GetInvokingResource() on the server, never from a client.
function FuelGuard:grant(resource, src, vehicle)
    if type(resource) ~= 'string' or not self.cfg.trusted[resource] then return false, 'not_trusted' end
    local citizenid = self.io.citizenid(src)
    if not citizenid then return false, 'no_player' end
    if not spend(self, citizenid) then return false, 'budget' end
    self.grants[vehicle] = { src = src, untilMs = self.io.now() + (self.cfg.grantMs or 30000) }
    return true
end

-- the most a vehicle can burn in this long, with room for a missed tick
function FuelGuard:maxDrop(sinceMs)
    local seconds = math.max(0, (self.io.now() - (sinceMs or self.io.now())) / 1000)
    return self.cfg.maxBurnPerSecond * seconds + 0.5
end

-- A client asks for a level. who = { driver = bool, owner = bool, bag = current state bag value }
-- Returns ok, the level to keep, and why.
function FuelGuard:clientSet(src, vehicle, level, who)
    who = who or {}
    level = PxFuel.clamp(level)
    if not level then return false, nil, 'invalid' end
    if self:isLocked(vehicle) then return false, self:level(vehicle, who.bag), 'locked' end
    if not who.driver and not who.owner then return false, self:level(vehicle, who.bag), 'not_driver' end

    local now = self.io.now()
    local last = self.lastSet[src]
    if last and now - last < (self.cfg.minSetGapMs or 0) then return false, self:level(vehicle, who.bag), 'rate' end
    self.lastSet[src] = now

    local k = self:entry(vehicle, who.bag)
    if not k then
        -- nobody has set it yet: this is its first level (a garage, a dealership, the first drive)
        self.known[vehicle] = { level = level, firstAt = now, changedAt = now, clientFirstUsed = true }
        return true, level, 'init'
    end

    -- the spawn window: one set, from the driver or the entity's owner
    if not k.clientFirstUsed and now - k.firstAt <= self.cfg.graceMs then
        k.clientFirstUsed = true
        -- after a server-side spawn set it, the client may only bring it down (a saved, lower level)
        if not (k.serverSet and level > k.level + EPS) then
            k.level, k.changedAt = level, now
            return true, level, 'grace'
        end
    end

    if level > k.level + EPS then
        local g = self.grants[vehicle]
        if g and g.src == src and now <= g.untilMs then
            self.grants[vehicle] = nil
            k.level, k.changedAt = level, now
            return true, level, 'trusted'
        end
        return false, k.level, 'rejected'
    end

    -- lowering is the driver's alone (an owner standing next to a parked car can't drain it), and never
    -- faster than the engine could have burnt it over the last minute at most
    if not who.driver then return false, k.level, 'not_driver' end
    local floor = math.max(0, k.level - self:maxDrop(math.max(k.changedAt or now, now - 60000)))
    local keep = math.max(level, floor)
    local capped = keep > level + EPS
    k.level, k.changedAt = keep, now
    return true, keep, capped and 'capped' or 'lower'
end

-- A driver reports what it burnt. Only the driver, and no more than the engine could burn since its last report.
function FuelGuard:burn(src, vehicle, amount, who)
    who = who or {}
    amount = PxFuel.validBurn(amount)
    if not amount or not who.driver or self:isLocked(vehicle) then return nil end
    local k = self:entry(vehicle, who.bag)
    if not k then return nil end
    local now = self.io.now()
    local since = math.max(k.burnAt or -math.huge, k.changedAt or -math.huge)
    if since == -math.huge then since = now end
    amount = math.min(amount, self:maxDrop(since))
    k.level = PxFuel.clamp(k.level - amount)
    k.changedAt, k.burnAt = now, now
    return k.level
end

-- The state bag changed. replicated = it came from a client (only the entity's network owner can write it);
-- otherwise another server resource wrote it, and the server is trusted.
-- Returns the level to keep, and whether the bag must be written back to that.
function FuelGuard:bagChanged(vehicle, value, replicated, ownerSrc, who)
    local k = self.known[vehicle]
    if k and value == k.level then return k.level, false end
    local e = self.expected[vehicle]
    if e then
        self.expected[vehicle] = nil
        local v = PxFuel.clamp(value)
        if v and math.abs(v - e.level) <= EPS and self.io.now() <= e.untilMs then
            local level = self:serverSet(vehicle, v)
            return level, level ~= value
        end
    end
    if not replicated then
        local level = self:serverSet(vehicle, value)
        return level, level ~= value
    end
    if not ownerSrc then
        local keep = k and k.level or nil
        return keep, keep ~= nil
    end
    local _, keep = self:clientSet(ownerSrc, vehicle, value, who)
    return keep, keep ~= nil and keep ~= value
end
