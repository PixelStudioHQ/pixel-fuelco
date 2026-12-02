-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- The safe robbery in the game: police count, the drill item, the alert, the money. The rules are in
-- server/robbery.lua (pure and tested).

local cfg = Config.Robbery

-- the safe stands behind the clerk (or where the station config puts it); everything is measured from it
local function safeOf(st)
    local s = PxLogic.safeSpot(st.cfg, cfg)
    return vector3(s.x, s.y, s.z)
end

-- players near a station, who see its clerk react
local function near(st, radius)
    local out = {}
    local c = st.cfg.center or safeOf(st)
    for _, id in ipairs(GetPlayers()) do
        local src = tonumber(id)
        local coords = Stations.playerCoords(src)
        if coords and #(coords - c) <= radius then out[#out + 1] = src end
    end
    return out
end

local function clerk(st, scared)
    for _, src in ipairs(near(st, 120.0)) do Rpc.push(src, 'robbery:clerk', { stationId = st.id, scared = scared }) end
end

local function alert(src, st)
    local coords = safeOf(st)
    clerk(st, true)
    local payload = { coords = { x = coords.x, y = coords.y, z = coords.z }, station = st.cfg.label, blip = cfg.blip, jobs = cfg.policeJobs }
    if cfg.dispatch == 'qb' then
        -- from the server, so a robber's game can't swallow it
        for _, officer in ipairs(Bridge.police(cfg.policeJobs)) do
            Bridge.notify(officer, PxLang('robbery_alert', { station = st.cfg.label }), 'error')
            Rpc.push(officer, 'robbery:alert', payload)
        end
    elseif cfg.dispatch == 'ps-dispatch' or cfg.dispatch == 'cd_dispatch' then
        -- these dispatch scripts raise their alert from the robber's game, with its street name and blip
        payload.mode = cfg.dispatch
        Rpc.push(src, 'robbery:dispatch', payload)
    end
end

local function pay(src, amount)
    local reward = cfg.reward or {}
    if reward.kind == 'item' and reward.item then
        local meta = {}
        meta[reward.meta or 'worth'] = amount
        if Bridge.canAddItem(src, reward.item, 1) and Bridge.addItem(src, reward.item, 1, meta) then return end
    end
    if not Bridge.addMoney(src, 'cash', amount, 'pixel-fuelco-robbery') then
        Db.payout(Bridge.citizenid(src), 'cash', amount, 'robbery')
    end
end

local heist = Robbery.new({
    now = GetGameTimer,
    time = os.time,
    wait = Wait,
    citizenid = function(src) return Bridge.citizenid(src) end,
    police = function() return #Bridge.police(cfg.policeJobs) end,
    staffOnline = function(st)
        if Bridge.sourceOf(st.owner) then return true end
        for citizenid in pairs(st.staff or {}) do
            if Bridge.sourceOf(citizenid) then return true end
        end
        return false
    end,
    hasItem = function(src, item) return Bridge.hasItem(src, item) end,
    takeItem = function(src, item)
        local it = Bridge.getItem(src, item)
        return it ~= nil and Bridge.removeItem(src, item, 1, it.slot) ~= false
    end,
    distance = function(src, st)
        local coords = Stations.playerCoords(src)
        return coords and #(coords - safeOf(st)) or nil
    end,
    saveCooldown = function(kind, key, untilAt)
        MySQL.update('REPLACE INTO pixel_fuelco_cooldowns (kind, ckey, until_at) VALUES (?, ?, ?)', { kind, key, untilAt })
    end,
    dead = function(src)
        local ped = GetPlayerPed(src)
        return not ped or ped == 0 or GetEntityHealth(ped) <= 0
    end,
    -- read under the station's money lock, so it never lands between another write's update and its cache
    balance = function(st)
        local _, value = Stations.withLock(st, function() return Stations.readBalance(st) end)
        return value or 0
    end,
    -- one guarded statement under the station's money lock: only while it's still that owner's and the money is there
    steal = function(st, amount, owner) return Stations.takeBalance(st, amount, owner) end,
    pay = pay,
    alert = alert,
    notifyOwner = function(st, amount)
        local ownerSrc = Bridge.sourceOf(st.owner)
        if ownerSrc then Bridge.notify(ownerSrc, PxLang('robbery_owner', { station = st.cfg.label, amount = Fmt.money(amount) }), 'error') end
        Stations.changed(st)
    end,
    log = function(kind, data)
        local st = data.station or Stations.get(data.stationId)
        if not st then return end
        Db.log(st.id, st.owner, kind, {
            amount = data.amount and -data.amount or 0, actor = data.citizenid,
            actorName = data.src and Bridge.name(data.src) or nil, note = data.reason,
        })
    end,
    ask = function(st, src) return Hooks:ask('robbery:start', { stationId = st.id, src = src, owner = st.owner }) end,
}, cfg)

Heist = {}

-- the server's own watch while any drill runs: walking off the safe, dying or running out of time ends it
local watching = false
local function watch()
    if watching then return end
    watching = true
    CreateThread(function()
        while heist:hasActive() do
            Wait(1500)
            local ok, ended = pcall(heist.watch, heist)
            for _, e in ipairs(ok and ended or {}) do
                local st = Stations.get(e.stationId)
                if st then clerk(st, false) end
                if Bridge.online(e.src) then Rpc.push(e.src, 'robbery:ended', { reason = e.reason }) end
            end
        end
        watching = false
    end)
end

function Heist.load()
    local rows = MySQL.query.await('SELECT kind, ckey, until_at FROM pixel_fuelco_cooldowns WHERE until_at > ?', { os.time() }) or {}
    local list = {}
    for _, row in ipairs(rows) do list[#list + 1] = { kind = row.kind, key = row.ckey, untilAt = tonumber(row.until_at) } end
    heist:loadCooldowns(list)
    MySQL.update('DELETE FROM pixel_fuelco_cooldowns WHERE until_at <= ?', { os.time() })
end

Rpc.register('robbery:start', function(src, payload)
    local result = heist:start(src, Stations.get(payload.stationId))
    if result.ok then watch() end
    return result
end)

Rpc.register('robbery:finish', function(src, payload)
    local st = Stations.get(payload.stationId)
    local result = heist:finish(src, st, payload.token, payload.passed == true)
    if st then clerk(st, false) end
    return result
end)

Rpc.register('robbery:cancel', function(src)
    local stationId = heist.byPlayer[src]
    heist:abandon(src, 'cancelled')
    local st = stationId and Stations.get(stationId)
    if st then clerk(st, false) end
    return { ok = true }
end)

AddEventHandler('playerDropped', function()
    local stationId = heist.byPlayer[source]
    heist:abandon(source, 'disconnect')
    local st = stationId and Stations.get(stationId)
    if st then clerk(st, false) end
end)

-- the drill is used from the inventory at an owned station's office
if cfg.enabled and cfg.item and cfg.useItem ~= false then
    CreateThread(function()
        local QBCore = exports['qb-core']:GetCoreObject()
        pcall(function()
            QBCore.Functions.CreateUseableItem(cfg.item, function(source)
                Rpc.push(source, 'robbery:use', {})
            end)
        end)
    end)
end
