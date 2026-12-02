-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- The tanker run, step by step: drive to the depot, get in the truck, hitch the trailer, drive to the station,
-- park at the unload spot, connect the hose and unload. The server spawns the rig and checks every step; this
-- side shows the way (GPS, blips, a marker and one objective line) and plays the unloading.

local mission = nil
local cfgTanker = Config.Supply.tanker
local HOSE_DICT, HOSE_ANIM = 'timetable@gardener@filling_can', 'gar_ig_5_filling_can'

local function removeBlip(name)
    if mission and mission[name] and DoesBlipExist(mission[name]) then RemoveBlip(mission[name]) end
    if mission then mission[name] = nil end
end

local function dropUnloadProps()
    if not mission then return end
    if mission.hoseRope then Hose.remove(mission.hoseRope) end
    mission.hoseRope = nil
    if mission.coupling and DoesEntityExist(mission.coupling) then DeleteEntity(mission.coupling) end
    mission.coupling = nil
    if mission.fillProp and DoesEntityExist(mission.fillProp) then DeleteEntity(mission.fillProp) end
    mission.fillProp, mission.fillPropTried = nil, nil
    StopAnimTask(PlayerPedId(), HOSE_DICT, HOSE_ANIM, 2.0)
end

local function cleanup()
    if not mission then return end
    Hud.clear()
    for _, name in ipairs({ 'routeBlip', 'truckBlip', 'trailerBlip' }) do removeBlip(name) end
    dropUnloadProps()
    mission = nil
end

-- blips use the game's font, which has no Arabic; callers pass native-safe text (PxLangNative)
local function blipName(blip, label)
    BeginTextCommandSetBlipName('STRING')
    AddTextComponentSubstringPlayerName(label)
    EndTextCommandSetBlipName(blip)
end

-- the one route on the map: a blip with a GPS line, plus the game's own waypoint
local function routeTo(coords, label, sprite)
    removeBlip('routeBlip')
    local blip = AddBlipForCoord(coords.x, coords.y, coords.z)
    SetBlipSprite(blip, sprite or 361)
    SetBlipColour(blip, 46)
    SetBlipScale(blip, 0.9)
    SetBlipRoute(blip, true)
    SetBlipRouteColour(blip, 46)
    blipName(blip, label)
    mission.routeBlip = blip
    SetNewWaypoint(coords.x, coords.y)
end

local function entityBlip(name, entity, sprite, label)
    removeBlip(name)
    if not entity or entity == 0 or not DoesEntityExist(entity) then return end
    local blip = AddBlipForEntity(entity)
    SetBlipSprite(blip, sprite)
    SetBlipColour(blip, 46)
    blipName(blip, label)
    mission[name] = blip
end

local function km(a, b)
    local d = #(a - b)
    if d >= 1000 then return PxLang('unit_km', { value = ('%.1f'):format(d / 1000) }) end
    return PxLang('unit_m', { value = math.floor(d) })
end

-- the objective line at the top of the screen, with the time left
local function objective(text)
    local left = ''
    if mission.deadline then
        local s = math.max(0, mission.deadline - (mission.serverTime + (GetGameTimer() - mission.startedAt) / 1000))
        left = ('  ·  %d:%02d'):format(math.floor(s / 60), math.floor(s % 60))
    end
    Hud.objective(PxLang('tanker_objective'), text, left ~= '' and left:gsub('^%s*·%s*', '') or nil)
end

-- what this frame showed; anything not shown again is taken off the screen
local shown = { help = false, bar = false }

local function helpText(text)
    shown.help = true
    Hud.prompt(text, nil, 'tanker')
end

local function takeControl(entity)
    local timeout = GetGameTimer() + 2000
    NetworkRequestControlOfEntity(entity)
    while not NetworkHasControlOfEntity(entity) and GetGameTimer() < timeout do
        Wait(50)
        NetworkRequestControlOfEntity(entity)
    end
end

-- the plate as key scripts read it off the truck: trimmed, like QBCore.Functions.GetPlate
local function plateOf(vehicle)
    return ((GetVehicleNumberPlateText(vehicle) or ''):gsub('^%s+', ''):gsub('%s+$', ''))
end

-- Keys for the truck the driver's game can now see: the plate read off the entity, the client event, the doors
-- unlocked, and the server asked to give them again with that plate.
local function giveKeys(keys, truck)
    if not keys or not truck or truck == 0 or not DoesEntityExist(truck) then return end
    -- the server sets the plate right after spawning; the truck can stream in with its old one, so use the server's
    local plate = keys.plate ~= nil and keys.plate ~= '' and keys.plate or plateOf(truck)
    if (keys.mode == 'qb' or keys.mode == 'event') and keys.clientEvent then TriggerEvent(keys.clientEvent, plate) end
    SetVehicleDoorsLocked(truck, 1)
    SetVehicleDoorsLockedForAllPlayers(truck, false)
    CreateThread(function() Rpc.call('tanker:keys', { orderId = mission and mission.orderId }) end)
end

local function hasKeys(truck)
    local keys = mission and mission.keys
    if not keys or keys.mode ~= 'qb' or GetResourceState('qb-vehiclekeys') ~= 'started' then return true end
    local ok, has = pcall(function() return exports['qb-vehiclekeys']:HasKeys(plateOf(truck)) end)
    return not ok or has == true
end

-- the first clear spawn spot by the driver's own look: no object or wall in the rig's box, level ground.
-- The server checks vehicles too and falls back to the next spot.
local function rigSpotClear(spot)
    local cfg = Config.Supply.tanker
    local rad = math.rad(spot.w)
    local fx, fy = -math.sin(rad), math.cos(rad)
    local half = math.abs(cfg.trailerOffset) / 2
    local cx, cy = spot.x + fx * -half, spot.y + fy * -half
    local _, ground = GetGroundZFor_3dCoord(cx, cy, spot.z + 5.0, false)
    local base = ground ~= 0.0 and ground or spot.z
    -- a box the size of the rig, from knee height up: stairs, walls, containers and props show up in it
    local handle = StartShapeTestBox(cx, cy, base + 1.6, 3.2, math.abs(cfg.trailerOffset) + 9.0, 2.2, 0.0, 0.0, spot.w, 2, 1 + 16, PlayerPedId(), 4)
    local status, hit = 1, false
    local timeout = GetGameTimer() + 500
    while status == 1 and GetGameTimer() < timeout do
        status, hit = GetShapeTestResult(handle)
        Wait(0)
    end
    if hit == 1 or hit == true then return false end
    -- level enough for a rig: the ground under the cab, the middle and the trailer's tail within a metre
    local zs = {}
    for _, d in ipairs({ 4.0, -half, cfg.trailerOffset - 6.0 }) do
        local ok, z = GetGroundZFor_3dCoord(spot.x + fx * d, spot.y + fy * d, spot.z + 5.0, false)
        if ok then zs[#zs + 1] = z end
    end
    if #zs >= 2 then
        local lo, hi = math.huge, -math.huge
        for _, z in ipairs(zs) do lo, hi = math.min(lo, z), math.max(hi, z) end
        if hi - lo > 1.0 then return false end
    end
    for _, v in ipairs(GetGamePool('CVehicle')) do
        if #(GetEntityCoords(v) - vector3(cx, cy, spot.z)) < half + 4.0 then return false end
    end
    return true
end

-- at the depot: ask the server to bring the rig out, once
local function spawnRig()
    if mission.spawning or (mission.nextSpawnTry and GetGameTimer() < mission.nextSpawnTry) then return end
    mission.spawning = true
    CreateThread(function()
        local spots = Config.Supply.tanker.spawnSpots or { Config.Supply.tanker.depot }
        local chosen = nil
        for i, spot in ipairs(spots) do
            if rigSpotClear(spot) then chosen = i break end
        end
        local result = Rpc.call('tanker:spawn', { orderId = mission and mission.orderId, spot = chosen })
        if not mission then return end
        mission.spawning = false
        if not result.ok then
            mission.nextSpawnTry = GetGameTimer() + 5000
            if result.err ~= 'tanker_far' then Rpc.notify(Rpc.errorText(result), 'error') end
            return
        end
        mission.truckNet, mission.trailerNet, mission.keys = result.truck, result.trailer, result.keys
        mission.phase = 'board'
        Rpc.notify(PxLang('tanker_rig_ready'), 'primary')
    end)
end

-- After the run the rig stays with the driver: park it aside, and a company driver comes for it a little later,
-- walks up, gets in and drives it off down the road with the trailer. Once it is far or out of sight it goes.
-- One thread, only while a pickup is on.
local collector = nil   -- { npc, truck } while a pickup runs

local function fadeAway(entity)
    if entity and DoesEntityExist(entity) then
        NetworkFadeOutEntity(entity, false, true)
    end
end

local function collectRig(truck, trailer, after)
    if not truck or truck == 0 or not DoesEntityExist(truck) then
        return CreateThread(function() Rpc.call('tanker:collected', {}) end)
    end
    local c = { truck = truck }
    collector = c
    CreateThread(function()
        local due = GetGameTimer() + (after or 120) * 1000
        local giveUp = due + 300000
        local phase, lastPos, lastMove = 'wait', nil, GetGameTimer()
        local function finish(fade)
            Hud.objective(nil)
            if fade then
                local ped = PlayerPedId()
                if GetVehiclePedIsIn(ped, false) == truck then TaskLeaveVehicle(ped, truck, 16) end
                fadeAway(truck)
                fadeAway(trailer)
                fadeAway(c.npc)
                Wait(1200)
            end
            if c.npc and DoesEntityExist(c.npc) then DeleteEntity(c.npc) end
            if collector == c then collector = nil end
            Rpc.call('tanker:collected', {})
        end
        while collector == c do
            Wait(phase == 'wait' and 500 or 1000)
            if collector ~= c then return end
            local ped = PlayerPedId()
            local coords = GetEntityCoords(ped)
            -- wrecked: nothing to collect
            if not DoesEntityExist(truck) or IsEntityDead(truck) then return finish(false) end
            local tpos = GetEntityCoords(truck)
            local far = #(coords - tpos)
            local now = GetGameTimer()
            if phase == 'wait' then
                if now < due then
                    Hud.objective(PxLang('tanker_objective'), PxLang('tanker_obj_park_aside'),
                        ('%d:%02d'):format(math.floor((due - now) / 60000), math.floor((due - now) / 1000) % 60))
                elseif GetVehiclePedIsIn(ped, false) == truck then
                    -- still in the cab: a reminder, and after five more minutes it goes anyway
                    Hud.objective(PxLang('tanker_objective'), PxLang('tanker_obj_get_out'))
                    if now > giveUp then return finish(true) end
                else
                    Hud.objective(nil)
                    local model = joaat(cfgTanker.collectModel or 's_m_y_dockwork_01')
                    RequestModel(model)
                    local t = GetGameTimer() + 3000
                    while not HasModelLoaded(model) and GetGameTimer() < t do Wait(10) end
                    if not HasModelLoaded(model) then return finish(far > 50.0 or not IsEntityOnScreen(truck)) end
                    -- he walks over from a little way off, on the pavement if there is one
                    local spot = GetOffsetFromEntityInWorldCoords(truck, -6.0, 18.0, 0.0)
                    local ok, safe = GetSafeCoordForPed(spot.x, spot.y, spot.z, false, 16)
                    local at = ok and safe or spot
                    local npc = CreatePed(4, model, at.x, at.y, at.z, GetEntityHeading(truck), true, true)
                    SetModelAsNoLongerNeeded(model)
                    c.npc = npc
                    SetEntityAsMissionEntity(npc, true, true)
                    SetBlockingOfNonTemporaryEvents(npc, true)
                    SetPedKeepTask(npc, true)
                    SetPedCanBeDraggedOut(npc, false)
                    -- the server knows him too, so a disconnect or a restart removes him with the rig
                    CreateThread(function()
                        -- a moment for the server to see the new ped before it's named
                        Wait(1000)
                        if DoesEntityExist(npc) then Rpc.call('tanker:collector', { ped = NetworkGetNetworkIdFromEntity(npc) }) end
                    end)
                    SetVehicleDoorsLocked(truck, 1)
                    TaskEnterVehicle(npc, truck, 30000, -1, 1.0, 1, 0)
                    phase, due = 'boarding', now + 45000
                end
            elseif phase == 'boarding' then
                if not c.npc or not DoesEntityExist(c.npc) or IsEntityDead(c.npc) then
                    if far > 50.0 or not IsEntityOnScreen(truck) then return finish(true) end
                elseif GetPedInVehicleSeat(truck, -1) == c.npc then
                    SetVehicleEngineOn(truck, true, true, false)
                    SetDriverAbility(c.npc, 1.0)
                    SetDriverAggressiveness(c.npc, 0.0)
                    -- off down the road the normal way, trailer and all: no stopping at lights, around people
                    TaskVehicleDriveWander(c.npc, truck, 15.0, 786477)
                    phase, due, lastPos, lastMove = 'driving', now + 180000, tpos, now
                elseif now > due then
                    -- he can't reach the cab: it goes quietly once you're away or looking elsewhere
                    if far > 50.0 or not IsEntityOnScreen(truck) then return finish(true) end
                end
            elseif phase == 'driving' then
                if #(tpos - lastPos) > 3.0 then lastPos, lastMove = tpos, now end
                if far > 200.0 or (far > 80.0 and not IsEntityOnScreen(truck)) then return finish(false) end
                -- stuck in traffic or on something for half a minute, or simply too long on the road
                if (now - lastMove > 30000 or now > due) and (far > 50.0 or not IsEntityOnScreen(truck)) then return finish(true) end
                if now > due + 60000 then return finish(true) end
            end
        end
    end)
end

-- Unloading, the real way. The valve is at the trailer's rear on the left; the fill point is the station's
-- underground tank cap. The server checks each step and counts the litres; this side is the hands and the hose.
local COUPLING = 'prop_cs_fuel_nozle'
local KNEEL_DICT, KNEEL_ANIM = 'amb@medic@standing@kneel@base', 'base'
local VALVE_DICT, VALVE_ANIM = 'mini@repair', 'fixing_a_ped'

local function loadDict(dict)
    RequestAnimDict(dict)
    local t = GetGameTimer() + 1500
    while not HasAnimDictLoaded(dict) and GetGameTimer() < t do Wait(10) end
    return HasAnimDictLoaded(dict)
end

local function playFor(dict, name, ms)
    if not loadDict(dict) then Wait(ms) return end
    TaskPlayAnim(PlayerPedId(), dict, name, 4.0, 4.0, ms, 1, 0, false, false, false)
    Wait(ms)
    StopAnimTask(PlayerPedId(), dict, name, 2.0)
end

local function valveOf(trailer)
    local min = GetModelDimensions(GetEntityModel(trailer))
    return GetOffsetFromEntityInWorldCoords(trailer, min.x + 0.2, min.y + 1.2, min.z + 1.0)
end

local function couplingInlet(prop)
    return GetOffsetFromEntityInWorldCoords(prop, 0.0, -0.033, -0.195)
end

-- the tank's fill cap, marked by a small prop on the ground
local function ensureFillProp()
    if mission.fillPropTried then return end
    mission.fillPropTried = true
    for _, model in ipairs(cfgTanker.fillProps or {}) do
        local hash = joaat(model)
        if IsModelInCdimage(hash) then
            RequestModel(hash)
            local t = GetGameTimer() + 2000
            while not HasModelLoaded(hash) and GetGameTimer() < t do Wait(10) end
            if HasModelLoaded(hash) then
                local f = mission.fill
                local prop = CreateObject(hash, f.x, f.y, f.z - 1.0, false, false, false)
                PlaceObjectOnGroundProperly(prop)
                FreezeEntityPosition(prop, true)
                SetModelAsNoLongerNeeded(hash)
                mission.fillProp = prop
                return
            end
        end
    end
end

local function couplingInHand()
    local ped = PlayerPedId()
    if not mission.coupling or not DoesEntityExist(mission.coupling) then
        local hash = joaat(COUPLING)
        RequestModel(hash)
        local t = GetGameTimer() + 2000
        while not HasModelLoaded(hash) and GetGameTimer() < t do Wait(10) end
        if not HasModelLoaded(hash) then return end
        mission.coupling = CreateObject(hash, 0.0, 0.0, 0.0, true, true, false)
        SetModelAsNoLongerNeeded(hash)
    end
    FreezeEntityPosition(mission.coupling, false)
    DetachEntity(mission.coupling, true, true)
    AttachEntityToEntity(mission.coupling, ped, GetPedBoneIndex(ped, 0x49D9), 0.11, 0.02, 0.02, -80.0, -90.0, 15.0, true, true, false, true, 1, true)
end

local function couplingOnFill()
    if not mission.coupling or not DoesEntityExist(mission.coupling) then return end
    DetachEntity(mission.coupling, true, true)
    local f = mission.fill
    SetEntityCoords(mission.coupling, f.x, f.y, f.z - 0.75, false, false, false, false)
    SetEntityRotation(mission.coupling, -90.0, 0.0, 0.0, 2, true)
    FreezeEntityPosition(mission.coupling, true)
end

local function hoseUp()
    if mission.hoseRope then Hose.remove(mission.hoseRope) end
    mission.hoseRope = nil
    if mission.trailer and DoesEntityExist(mission.trailer) and mission.coupling and DoesEntityExist(mission.coupling) then
        mission.hoseRope = Hose.create(mission.trailer, valveOf(mission.trailer), mission.coupling, couplingInlet, mission.hoseLength)
    end
end

-- one step: the animation, then the server's word
local function hoseStep(action)
    if mission.busy then return end
    mission.busy = true
    CreateThread(function()
        local trailer = mission.trailer
        if action == 'take' or action == 'stow' or action == 'open' or action == 'close' then
            local v = valveOf(trailer)
            TaskTurnPedToFaceCoord(PlayerPedId(), v.x, v.y, v.z, 500)
            Wait(500)
            playFor(action == 'take' and 'mp_common' or VALVE_DICT, action == 'take' and 'givetake1_a' or VALVE_ANIM, action == 'take' and 800 or 1500)
        else
            local f = mission.fill
            TaskTurnPedToFaceCoord(PlayerPedId(), f.x, f.y, f.z, 500)
            Wait(500)
            playFor(KNEEL_DICT, KNEEL_ANIM, 1600)
        end
        if not mission then return end
        local v = valveOf(trailer)
        local result = Rpc.call('tanker:hose', { orderId = mission.orderId, action = action, valve = { x = v.x, y = v.y, z = v.z },
            attached = IsVehicleAttachedToTrailer(mission.truck) })
        if not mission then return end
        mission.busy = false
        if not result.ok then return Rpc.notify(Rpc.errorText(result), 'error') end
        mission.hose = result.phase
        mission.remaining, mission.done, mission.rate = result.remaining, result.done, result.rate or mission.unloadRate
        if action == 'take' then
            couplingInHand()
            hoseUp()
        elseif action == 'connect' then
            couplingOnFill()
            hoseUp()
        elseif action == 'open' then
            mission.flowFrom, mission.flowLeft = GetGameTimer(), result.remaining
        elseif action == 'close' then
            mission.flowFrom = nil
            Rpc.notify(PxLang('tanker_valve_closed', { liters = Fmt.number(result.delivered or 0, 0) }), 'primary')
        elseif action == 'disconnect' then
            couplingInHand()
            hoseUp()
        elseif action == 'stow' then
            dropUnloadProps()
            if result.complete then
                Rpc.notify(PxLang('tanker_delivered', { liters = Fmt.number(result.delivered or 0, 0), pay = Fmt.money(result.pay or 0) }), 'success')
                local truck, trailerEnt, after = mission.truck, mission.trailer, result.collectAfter
                cleanup()
                collectRig(truck, trailerEnt, after)
            end
        end
    end)
end

-- the server saw the hose snap (the trailer moved) or drop (carried too far): only what ran counts
Rpc.on('tanker:hose', function(data)
    if not mission then return end
    if mission.hoseRope then Hose.remove(mission.hoseRope) end
    mission.hoseRope = nil
    if mission.coupling and DoesEntityExist(mission.coupling) then DeleteEntity(mission.coupling) end
    mission.coupling, mission.hose, mission.flowFrom = nil, 'parked', nil
    if data.reason == 'snapped' then PlaySoundFrontend(-1, 'Hack_Failed', 'DLC_HEIST_BIOLAB_PREP_HACKING_SOUNDS', true) end
    local vars = { liters = Fmt.number(data.delivered or 0, 0) }
    Rpc.notify(data.reason == 'snapped' and PxLang('tanker_hose_snapped', vars) or PxLang('tanker_hose_dropped', vars), 'error')
    if data.complete then
        Rpc.notify(PxLang('tanker_delivered', { liters = Fmt.number(data.delivered or 0, 0), pay = Fmt.money(data.pay or 0) }), 'success')
        local truck, trailer = mission.truck, mission.trailer
        cleanup()
        collectRig(truck, trailer, data.collectAfter)
    end
end)

-- what the unloading shows and lets you do, once parked at the spot and on foot
local function unloadStep(coords)
    local trailer = mission.trailer
    ensureFillProp()
    local f = mission.fill
    DrawMarker(25, f.x, f.y, f.z - 0.95, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.2, 1.2, 1.0, 255, 176, 32, 140, false, false, 2, false, nil, nil, false)
    local valve = valveOf(trailer)
    local atValve = #(coords - valve) <= 1.6
    local atFill = #(coords - f) <= 1.6
    local key = IsControlJustReleased(0, Config.Interaction.key) and not mission.busy
    local phase = mission.hose or 'parked'

    if phase == 'parked' then
        objective(PxLang('tanker_obj_take_hose'))
        if atValve then
            helpText(PxLang('tanker_take_hose'))
            if key then hoseStep('take') end
        end
    elseif phase == 'hose' then
        objective(mission.done and PxLang('tanker_obj_stow') or PxLang('tanker_obj_connect'))
        if mission.done or (mission.remaining or 1) <= 0 then
            if atValve then helpText(PxLang('tanker_stow_hose')) if key then hoseStep('stow') end end
        elseif atFill then
            helpText(PxLang('tanker_connect_hose'))
            if key then hoseStep('connect') end
        elseif atValve then
            helpText(PxLang('tanker_stow_hose'))
            if key then hoseStep('stow') end
        end
    elseif phase == 'connected' then
        if mission.done then
            objective(PxLang('tanker_obj_disconnect'))
            if atFill then helpText(PxLang('tanker_disconnect_hose')) if key then hoseStep('disconnect') end end
        else
            objective(PxLang('tanker_obj_open'))
            if atValve then helpText(PxLang('tanker_open_valve')) if key then hoseStep('open') end
            elseif atFill then helpText(PxLang('tanker_disconnect_hose')) if key then hoseStep('disconnect') end end
        end
    elseif phase == 'flowing' then
        local left = mission.flowLeft or 0
        local ran = math.min(left, (GetGameTimer() - (mission.flowFrom or GetGameTimer())) / 1000 * (mission.rate or 27))
        shown.bar = true
        Hud.progress(PxLang('tanker_unloading_l', { liters = Fmt.number(ran, 0), total = Fmt.number(left, 0) }), left > 0 and ran / left or 1)
        objective(ran >= left and PxLang('tanker_obj_close') or PxLang('tanker_obj_unloading'))
        if atValve then
            helpText(PxLang('tanker_close_valve'))
            if key then hoseStep('close') end
        end
    end
end

local function run()
    while mission do
        local ped = PlayerPedId()
        local coords = GetEntityCoords(ped)
        local phase = mission.phase

        if phase == 'depot' then
            objective(PxLang('tanker_obj_depot', { distance = km(coords, mission.depot) }))
            if #(coords - mission.depot) <= mission.spawnRadius then spawnRig() end
        else
            local truck = mission.truckNet and NetworkDoesEntityExistWithNetworkId(mission.truckNet) and NetToVeh(mission.truckNet) or 0
            local trailer = mission.trailerNet and NetworkDoesEntityExistWithNetworkId(mission.trailerNet) and NetToVeh(mission.trailerNet) or 0
            mission.truck, mission.trailer = truck, trailer

            -- hand the keys over by plate before the truck is even in range: qb-vehiclekeys locks a car you try to
            -- enter without keys, which shows as the ped starting to get in and stopping
            if not mission.keysEarly and mission.keys and mission.keys.plate and mission.keys.clientEvent
                and (mission.keys.mode == 'qb' or mission.keys.mode == 'event') then
                mission.keysEarly = true
                TriggerEvent(mission.keys.clientEvent, mission.keys.plate)
            end

            if truck == 0 or trailer == 0 then
                -- the rig streams in when you get close to it
                objective(PxLang('tanker_obj_depot', { distance = km(coords, mission.depot) }))
            elseif phase == 'board' then
                if not mission.truckBlip then
                    entityBlip('truckBlip', truck, 477, PxLangNative('tanker_blip_truck'))
                    entityBlip('trailerBlip', trailer, 479, PxLangNative('tanker_blip_trailer'))
                    removeBlip('routeBlip')
                    takeControl(truck)
                    takeControl(trailer)
                    -- the server can't see the ground; seat both on it once they stream in, so the trailer doesn't drop
                    SetVehicleOnGroundProperly(truck)
                    SetVehicleOnGroundProperly(trailer)
                    giveKeys(mission.keys, truck)
                end
                if GetPedInVehicleSeat(truck, -1) == ped then
                    -- in the seat without keys (the first try raced the truck appearing): once more
                    if not mission.keysRechecked then
                        mission.keysRechecked = true
                        if not hasKeys(truck) then giveKeys(mission.keys, truck) end
                    end
                    mission.phase = 'hitch'
                else
                    objective(PxLang('tanker_obj_board'))
                end
            elseif phase == 'hitch' then
                objective(PxLang('tanker_obj_hitch'))
                if IsVehicleAttachedToTrailer(truck) then
                    mission.phase = 'drive'
                    removeBlip('trailerBlip')
                    removeBlip('truckBlip')
                    routeTo(mission.unload, PxLangNative('tanker_blip', { station = mission.station.label }), 361)
                    CreateThread(function() Rpc.call('tanker:hitched', { orderId = mission and mission.orderId }) end)
                    Rpc.notify(PxLang('tanker_go', { station = mission.station.label }), 'primary')
                end
            elseif phase == 'drive' then
                local atSpot = #(GetEntityCoords(trailer) - mission.unload) <= mission.unloadRadius
                if #(coords - mission.unload) < 120.0 then
                    DrawMarker(1, mission.unload.x, mission.unload.y, mission.unload.z - 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
                        mission.unloadRadius * 2, mission.unloadRadius * 2, 0.8, 255, 176, 32, 70, false, false, 2, false, nil, nil, false)
                end
                if mission.hose and mission.hose ~= 'parked' then
                    unloadStep(coords)
                elseif not IsVehicleAttachedToTrailer(truck) and not atSpot then
                    objective(PxLang('tanker_obj_rehitch'))
                elseif not atSpot then
                    objective(PxLang('tanker_obj_drive', { station = mission.station.label, distance = km(coords, mission.unload) }))
                elseif IsPedInAnyVehicle(ped, false) then
                    objective(PxLang('tanker_obj_park'))
                elseif #(coords - GetEntityCoords(trailer)) <= (mission.hoseLength or 10.0) + 6.0 then
                    unloadStep(coords)
                else
                    objective(PxLang('tanker_obj_walk'))
                end
            end
        end
        if not shown.help then Hud.prompt(nil, nil, 'tanker') end
        if not shown.bar then Hud.progress(nil) end
        shown.help, shown.bar = false, false
        Wait(0)
    end
end

Rpc.on('tanker:start', function(data)
    cleanup()
    local d = data.depot
    mission = {
        orderId = data.orderId,
        plate = data.plate,
        station = data.station,
        depot = vector3(d.x, d.y, d.z),
        spawnRadius = data.spawnRadius,
        unload = vector3(data.unload.x, data.unload.y, data.unload.z),
        unloadRadius = data.unloadRadius,
        fill = vector3(data.fill.x, data.fill.y, data.fill.z),
        hoseLength = data.hoseLength,
        unloadRate = data.unloadRate,
        deadline = data.deadline,
        serverTime = data.serverTime,
        startedAt = GetGameTimer(),
        phase = 'depot',
    }
    routeTo(mission.depot, PxLang('tanker_depot_blip'), 477)
    local vars = { station = data.station.label, liters = Fmt.number(data.liters, 0) }
    Rpc.notify(data.resumed and PxLang('tanker_resumed', vars) or PxLang('tanker_started', vars), 'primary')
    CreateThread(run)
end)

Rpc.on('tanker:end', function(data)
    if not mission or mission.orderId ~= data.orderId then return end
    cleanup()
    local reason = PxLang('tanker_end_' .. tostring(data.reason))
    local policy = data.policy and PxLang('tanker_policy_' .. tostring(data.policy)) or ''
    Rpc.notify(('%s %s'):format(reason, policy), 'error')
end)

-- the tablet's "Set GPS" button
Nui.on('tablet:gps', function(input)
    local target
    if input.target == 'depot' then
        local d = cfgTanker.depot
        target = vector3(d.x, d.y, d.z)
    elseif type(input.x) == 'number' and type(input.y) == 'number' then
        target = vector3(input.x, input.y, 0.0)
    end
    if not target then return { ok = false } end
    SetNewWaypoint(target.x, target.y)
    return { ok = true }
end)

-- a run held for us (after a disconnect or a restart) comes back on load
AddEventHandler(Config.Names.clientLoaded, function()
    SetTimeout(8000, function() if not mission then Rpc.call('tanker:resume') end end)
end)

CreateThread(function()
    Wait(10000)
    if not mission and LocalPlayer.state.isLoggedIn ~= false then Rpc.call('tanker:resume') end
end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    cleanup()
    if collector and collector.npc and DoesEntityExist(collector.npc) then DeleteEntity(collector.npc) end
    collector = nil
end)

-- Vehicle access diagnostics, only with Config.Debug on.
if Config.Debug then
    -- /fuelco_vehcheck: why can't I get in? Prints the state of the closest vehicle to F8 and chat.
    RegisterCommand('fuelco_vehcheck', function()
        local ped = PlayerPedId()
        local coords = GetEntityCoords(ped)
        local veh = GetClosestVehicle(coords.x, coords.y, coords.z, 8.0, 0, 70)
        if veh == 0 then veh = GetVehiclePedIsTryingToEnter(ped) end
        if veh == 0 then return print('[fuelco_vehcheck] no vehicle within 8 m') end
    
        local plate = plateOf(veh)
        local hasQbKeys = 'n/a'
        if GetResourceState('qb-vehiclekeys') == 'started' then
            local ok, has = pcall(function() return exports['qb-vehiclekeys']:HasKeys(plate) end)
            hasQbKeys = ok and tostring(has) or 'error'
        end
        local driver = GetPedInVehicleSeat(veh, -1)
        local lines = {
            ('model %s  plate "%s"  netId %s'):format(GetDisplayNameFromVehicleModel(GetEntityModel(veh)), plate,
                NetworkGetEntityIsNetworked(veh) and VehToNet(veh) or 'local'),
            ('lock status %d  frozen %s  owner %s (me %s)'):format(GetVehicleDoorLockStatus(veh),
                tostring(IsEntityPositionFrozen(veh)), GetPlayerServerId(NetworkGetEntityOwner(veh)), GetPlayerServerId(PlayerId())),
            ('driver seat free %s  driver ped %s (player %s)  health %d  engine %.0f'):format(tostring(IsVehicleSeatFree(veh, -1)),
                driver, tostring(driver ~= 0 and IsPedAPlayer(driver)), GetEntityHealth(veh), GetVehicleEngineHealth(veh)),
            ('qb keys %s  attached to %s  collision %s  visible %s'):format(hasQbKeys, GetEntityAttachedTo(veh),
                tostring(not GetEntityCollisionDisabled(veh)), tostring(IsEntityVisible(veh))),
        }
        for _, line in ipairs(lines) do
            print('[fuelco_vehcheck] ' .. line)
            TriggerEvent('chat:addMessage', { args = { 'vehcheck', line } })
        end
    end, false)
    
    -- /fuelco_entertest: tries to get into the closest vehicle's driver seat and reports what stops it.
    RegisterCommand('fuelco_entertest', function()
        local ped = PlayerPedId()
        local c = GetEntityCoords(ped)
        local veh = GetClosestVehicle(c.x, c.y, c.z, 8.0, 0, 70)
        if veh == 0 then return print('[fuelco_entertest] no vehicle within 8 m') end
        local function say(line)
            print('[fuelco_entertest] ' .. line)
            TriggerEvent('chat:addMessage', { args = { 'entertest', line } })
        end
        say(('start: plate %s lock %d frozen %s'):format(plateOf(veh), GetVehicleDoorLockStatus(veh), tostring(IsEntityPositionFrozen(veh))))
        TaskEnterVehicle(ped, veh, 10000, -1, 1.0, 1, 0)
        CreateThread(function()
            local started = GetGameTimer()
            local wasTrying = false
            while GetGameTimer() - started < 10000 do
                Wait(100)
                if IsPedInVehicle(ped, veh, false) then return say(('IN THE SEAT after %d ms'):format(GetGameTimer() - started)) end
                local trying = GetVehiclePedIsTryingToEnter(ped) == veh or GetIsTaskActive(ped, 160)
                if wasTrying and not trying then
                    return say(('STOPPED after %d ms: lock %d ragdoll %s frozen %s inVeh %s'):format(GetGameTimer() - started,
                        GetVehicleDoorLockStatus(veh), tostring(IsPedRagdoll(ped)), tostring(IsEntityPositionFrozen(veh)),
                        tostring(IsPedInAnyVehicle(ped, false))))
                end
                wasTrying = wasTrying or trying
            end
            say('timed out without getting in')
        end)
    end, false)
    
    -- /fuelco_warpin: puts you straight into the closest vehicle's driver seat (to carry on when a key script blocks the door).
    RegisterCommand('fuelco_warpin', function()
        local ped = PlayerPedId()
        local c = GetEntityCoords(ped)
        local veh = GetClosestVehicle(c.x, c.y, c.z, 8.0, 0, 70)
        if veh ~= 0 then SetPedIntoVehicle(ped, veh, -1) end
    end, false)
end
