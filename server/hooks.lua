-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- The extension point. FuelCo announces what happens (a sale, a deposit, a robbery) and may ask before it
-- happens; other resources listen. The Discord log listens here too. No add-on code lives in this resource:
-- a future Pro add-on, or your own script, plugs in through these exports from its server side.
--
--   local id = exports['pixel-fuelco']:On('safe:withdraw', function(data) ... end)
--   exports['pixel-fuelco']:Off(id)
--   exports['pixel-fuelco']:OnAsk('robbery:start', function(data) return false, 'closed for an event' end)
--
-- Events (data is a plain table, read only): see README, "Extending FuelCo".
-- Pure: no natives.

PxHooks = {}
PxHooks.__index = PxHooks

-- defer(fn), when given, runs listeners later (a new thread), so FuelCo never waits on an add-on while it
-- holds a station's money lock. Askers always run at once: they decide before anything happens.
function PxHooks.new(log, defer)
    return setmetatable({ listeners = {}, askers = {}, nextId = 0, log = log or function() end, defer = defer }, PxHooks)
end

local function add(self, list, event, fn, owner)
    if type(event) ~= 'string' or (type(fn) ~= 'function' and type(fn) ~= 'table') then return nil end
    self.nextId = self.nextId + 1
    list[event] = list[event] or {}
    table.insert(list[event], { id = self.nextId, fn = fn, owner = owner })
    return self.nextId
end

-- after the fact: every listener hears it, and none of them can break FuelCo by failing
function PxHooks:on(event, fn, owner) return add(self, self.listeners, event, fn, owner) end

-- before the fact: any asker may say no (false, reason)
function PxHooks:onAsk(event, fn, owner) return add(self, self.askers, event, fn, owner) end

-- only the resource that registered a hook may remove it: one add-on can't lift another's veto
function PxHooks:off(id, owner)
    for _, list in pairs({ self.listeners, self.askers }) do
        for _, entries in pairs(list) do
            for i = #entries, 1, -1 do
                if entries[i].id == id then
                    if entries[i].owner ~= owner then return false end
                    table.remove(entries, i)
                    return true
                end
            end
        end
    end
    return false
end

-- everything a stopped resource had registered goes with it
function PxHooks:dropOwner(owner)
    local count = 0
    for _, list in pairs({ self.listeners, self.askers }) do
        for _, entries in pairs(list) do
            for i = #entries, 1, -1 do
                if entries[i].owner == owner then table.remove(entries, i) count = count + 1 end
            end
        end
    end
    return count
end

local function copy(data)
    local out = {}
    for k, v in pairs(data or {}) do out[k] = v end
    return out
end

function PxHooks:emit(event, data)
    local list = self.listeners[event]
    if not list or #list == 0 then return end
    local snapshot = copy(data)
    local function run()
        for _, entry in ipairs(list) do
            local ok, err = pcall(entry.fn, copy(snapshot), event)
            if not ok then self.log(('hook %s from %s failed: %s'):format(event, tostring(entry.owner), tostring(err))) end
        end
    end
    if self.defer then self.defer(run) else run() end
end

-- true, or false and the first reason given. A failing asker counts as yes: a broken add-on never blocks play.
function PxHooks:ask(event, data)
    for _, entry in ipairs(self.askers[event] or {}) do
        local ok, allowed, reason = pcall(entry.fn, copy(data), event)
        if not ok then
            self.log(('ask hook %s from %s failed: %s'):format(event, tostring(entry.owner), tostring(allowed)))
        elseif allowed == false then
            return false, type(reason) == 'string' and reason or 'blocked'
        end
    end
    return true
end
