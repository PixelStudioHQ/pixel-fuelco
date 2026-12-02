-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- The robber's side of a safe robbery: the drill, the progress bar, the optional minigame, and the alerts.
-- The server decides whether it starts, how long it takes and what it pays.

Heist = { active = nil }

local cfg = Config.Robbery
local DICT, ANIM = 'anim@heists@fleeca_bank@drilling', 'drill_straight_idle'
local drill = nil

-- the safe the drill works on, the same spot the server measures from
local function safeCoords(st)
    local s = PxLogic.safeSpot(st, cfg)
    return vector3(s.x, s.y, s.z), s
end

local function cleanup()
    Hud.progress(nil)
    local ped = PlayerPedId()
    StopAnimTask(ped, DICT, ANIM, 2.0)
    if drill and DoesEntityExist(drill) then DeleteEntity(drill) end
    drill = nil
    Heist.active = nil
end

local function startDrill()
    local ped = PlayerPedId()
    RequestAnimDict(DICT)
    local model = joaat('hei_prop_heist_drill')
    RequestModel(model)
    local timeout = GetGameTimer() + 2000
    while (not HasAnimDictLoaded(DICT) or not HasModelLoaded(model)) and GetGameTimer() < timeout do Wait(10) end
    if not Heist.active then return end
    if HasModelLoaded(model) then
        drill = CreateObject(model, 0.0, 0.0, 0.0, true, true, false)
        AttachEntityToEntity(drill, ped, GetPedBoneIndex(ped, 57005), 0.14, 0.0, -0.01, 90.0, -90.0, 180.0, true, true, false, true, 1, true)
        SetModelAsNoLongerNeeded(model)
    end
    if HasAnimDictLoaded(DICT) then TaskPlayAnim(ped, DICT, ANIM, 4.0, 4.0, -1, 49, 0, false, false, false) end
end

-- drawn by the NUI page (client/hud.lua): the game's own text has no Arabic
local function bar(progress, seconds)
    Hud.progress(PxLang('robbery_drilling', { seconds = seconds }), progress)
end

local function minigame()
    local game = cfg.minigame or {}
    if not game.resource or not game.export then return true end
    if GetResourceState(game.resource) ~= 'started' then return true end
    local ok, passed = pcall(function() return exports[game.resource][game.export]() end)
    return ok and passed == true
end

function Heist.try()
    if not cfg.enabled or Heist.active or Nui.screen then return end
    local ped = PlayerPedId()
    if IsPedInAnyVehicle(ped, false) or IsEntityDead(ped) then return end
    local st = Zones.current
    if not st or #(GetEntityCoords(ped) - safeCoords(st)) > cfg.maxDistance then
        return Rpc.notify(PxLang('robbery_where'), 'error')
    end

    local result = Rpc.call('robbery:start', { stationId = st.id })
    if not result.ok then return Rpc.notify(Rpc.errorText(result), 'error') end

    Heist.active = { station = st, token = result.token }
    local safe = safeCoords(st)
    TaskTurnPedToFaceCoord(ped, safe.x, safe.y, safe.z, 600)
    CreateThread(startDrill)

    -- the drill runs; walking off, dying or pressing X stops it with nothing
    local total = result.seconds * 1000
    local began = GetGameTimer()
    local stopped = false
    while GetGameTimer() - began < total do
        Wait(0)
        local left = math.ceil((total - (GetGameTimer() - began)) / 1000)
        bar((GetGameTimer() - began) / total, left)
        DisableControlAction(0, 24, true)
        if not Heist.active or IsEntityDead(ped) or #(GetEntityCoords(ped) - safe) > cfg.maxDistance or IsControlJustReleased(0, 73) then
            stopped = true
            break
        end
    end
    -- a second for the server clock to agree
    if not stopped then Wait(1200) end
    Hud.progress(nil)
    if not Heist.active then return end

    StopAnimTask(ped, DICT, ANIM, 2.0)
    if stopped then
        Rpc.call('robbery:cancel', {})
        cleanup()
        return Rpc.notify(PxLang('robbery_stopped'), 'error')
    end

    local passed = minigame()
    local done = Rpc.call('robbery:finish', { stationId = st.id, token = Heist.active.token, passed = passed })
    cleanup()
    if done.ok then
        Rpc.notify(PxLang('robbery_done', { amount = Fmt.money(done.amount) }), 'success')
    else
        Rpc.notify(Rpc.errorText(done), 'error')
    end
end

Rpc.on('robbery:use', function()
    CreateThread(Heist.try)
end)

-- ox_inventory calls this for the drill: items = { drill = { client = { export = 'pixel-fuelco.useDrill' } } }
exports('useDrill', function()
    CreateThread(Heist.try)
end)

-- the server ended it: the robber walked away, died or ran out of time
Rpc.on('robbery:ended', function(data)
    if not Heist.active then return end
    cleanup()
    Rpc.notify(PxLang(data.reason == 'expired' and 'err_robbery_expired' or 'err_robbery_left'), 'error')
end)

-- the police: a notice came from the server, this is the blip
Rpc.on('robbery:alert', function(data)
    local b = data.blip or {}
    local blip = AddBlipForCoord(data.coords.x, data.coords.y, data.coords.z)
    SetBlipSprite(blip, b.sprite or 161)
    SetBlipColour(blip, b.color or 1)
    SetBlipScale(blip, b.scale or 1.2)
    SetBlipFlashes(blip, true)
    BeginTextCommandSetBlipName('STRING')
    AddTextComponentSubstringPlayerName(PxLangNative('robbery_blip', { station = data.station }))
    EndTextCommandSetBlipName(blip)
    SetTimeout((b.seconds or 90) * 1000, function() RemoveBlip(blip) end)
end)

-- dispatch scripts that alert from the robber's game (client/bridge.lua)
Rpc.on('robbery:dispatch', function(data)
    local text = PxLang('robbery_alert', { station = data.station })
    ClientBridge.dispatch(data.mode, text, vector3(data.coords.x, data.coords.y, data.coords.z), data.blip, data.jobs, data.station)
end)

AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() and Heist.active then cleanup() end
end)
