-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- Pouring a jerry can into a vehicle. The server decides how much was in the can.

local jerry = Config.JerryCan
if not jerry.enabled then return end

local ia = Config.Interaction
local canHash = joaat(jerry.weapon)
local pouring = false

local function holdingCan()
    local ped = PlayerPedId()
    return not IsPedInAnyVehicle(ped, false) and GetSelectedPedWeapon(ped) == canHash
end

local function nearbyVehicle()
    local coords = GetEntityCoords(PlayerPedId())
    local best, bestDist = nil, jerry.pourDistance
    for _, vehicle in ipairs(GetGamePool('CVehicle')) do
        local dist = #(coords - GetEntityCoords(vehicle))
        if dist < bestDist then best, bestDist = vehicle, dist end
    end
    return best
end

local function pour(vehicle)
    if pouring or not vehicle or not NetworkGetEntityIsNetworked(vehicle) then return end
    if GetIsVehicleEngineRunning(vehicle) then return Rpc.notify(PxLang('err_engine_on'), 'error') end
    pouring = true

    local ped = PlayerPedId()
    local space = math.max(0, Config.Fuel.tankSize - Fuel.get(vehicle))
    local duration = math.max(1500, math.min(space, jerry.capacity) * jerry.pourMsPerLiter)

    RequestAnimDict('weapon@w_sp_jerrycan')
    local timeout = GetGameTimer() + 1000
    while not HasAnimDictLoaded('weapon@w_sp_jerrycan') and GetGameTimer() < timeout do Wait(10) end
    TaskTurnPedToFaceEntity(ped, vehicle, 600)
    Wait(600)
    TaskPlayAnim(ped, 'weapon@w_sp_jerrycan', 'fire', 2.0, 8.0, -1, 49, 0, false, false, false)
    -- walking off, dying or getting in a car cancels the pour before anything is sent
    local ends = GetGameTimer() + duration
    local cancelled = false
    while GetGameTimer() < ends do
        Wait(100)
        if IsEntityDead(ped) or IsPedInAnyVehicle(ped, false) or not DoesEntityExist(vehicle)
            or #(GetEntityCoords(ped) - GetEntityCoords(vehicle)) > jerry.pourDistance + 1.0 or not holdingCan() then
            cancelled = true
            break
        end
    end
    StopAnimTask(ped, 'weapon@w_sp_jerrycan', 'fire', 2.0)
    if cancelled then
        pouring = false
        return
    end

    local result = Rpc.call('can:pour', { netId = VehToNet(vehicle), level = Fuel.get(vehicle) })
    if result.ok then
        Rpc.notify(PxLang('can_poured', { liters = Fmt.number(result.liters, 1), left = Fmt.number(result.left, 1) }), 'success')
    else
        Rpc.notify(Rpc.errorText(result), 'error')
    end
    pouring = false
end

local function useTarget()
    local targetUp = GetResourceState(ia.targetResource) == 'started'
    if ia.mode == 'target' then return targetUp end
    if ia.mode == 'prompt' then return false end
    return targetUp and GetConvar('UseTarget', 'false') == 'true'
end

CreateThread(function()
    Wait(1500)

    if useTarget() then
        exports[ia.targetResource]:AddGlobalVehicle({
            options = {
                {
                    icon = 'fas fa-gas-pump',
                    label = PxLang('can_pour'),
                    action = function(entity) CreateThread(function() pour(entity) end) end,
                    canInteract = function() return not pouring and holdingCan() end,
                },
            },
            distance = jerry.pourDistance,
        })
        return
    end

    -- prompt mode: a slow check, and a frame loop only while the can is out next to a vehicle
    while true do
        if holdingCan() and not pouring and not Nui.screen then
            local vehicle = nearbyVehicle()
            local frames = 0
            while vehicle and holdingCan() and not pouring and not Nui.screen do
                Hud.prompt(PxLang('can_pour'), nil, 'can')
                if IsControlJustReleased(0, ia.key) then
                    local target = vehicle
                    CreateThread(function() pour(target) end)
                end
                Wait(0)
                frames = frames + 1
                if frames % 30 == 0 then vehicle = nearbyVehicle() end
            end
            Hud.prompt(nil, nil, 'can')
        end
        Wait(1000)
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    if pouring then StopAnimTask(PlayerPedId(), 'weapon@w_sp_jerrycan', 'fire', 2.0) end
    -- qb-target would otherwise keep an option whose check points at this stopped resource
    if useTarget() then pcall(function() exports[ia.targetResource]:RemoveGlobalVehicle(PxLang('can_pour')) end) end
end)
