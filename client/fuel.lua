-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- The fuel system on the client: burning fuel while driving, mirroring the server's level onto the
-- vehicle, and the GetFuel / SetFuel exports other scripts call (also under the old resource names).

Fuel = { driving = nil }

local key = Config.Fuel.stateKey
local decor = Config.Fuel.decor
local electric = {}
local cut = {}              -- vehicles we switched off at empty
local pending = {}          -- SetFuel calls waiting for the next tick, one write per vehicle per tick
local flushing = false

for _, name in ipairs(Config.Electric.models or {}) do electric[joaat(name)] = true end
Config.Consumption.modelHashes = {}
for name, mult in pairs(Config.Consumption.models or {}) do Config.Consumption.modelHashes[joaat(name)] = mult end

DecorRegister(decor, 1)
-- the game's own burn would run next to ours
SetFuelConsumptionState(false)

local function apply(vehicle, level)
    SetVehicleFuelLevel(vehicle, level + 0.0)
    DecorSetFloat(vehicle, decor, level + 0.0)
    if level > 0 and cut[vehicle] then
        SetVehicleUndriveable(vehicle, false)
        cut[vehicle] = nil
    end
end

function Fuel.isElectric(vehicle)
    return electric[GetEntityModel(vehicle)] == true
end

function Fuel.get(vehicle)
    if not vehicle or vehicle == 0 or not DoesEntityExist(vehicle) then return 0.0 end
    local driving = Fuel.driving
    if driving and driving.vehicle == vehicle then return driving.level end

    local level = PxFuel.clamp(Entity(vehicle).state[key])
    if level then return level end
    if DecorExistOn(vehicle, decor) then return DecorGetFloat(vehicle, decor) end
    return GetVehicleFuelLevel(vehicle)
end

local function flush()
    if flushing then return end
    flushing = true
    CreateThread(function()
        Wait(0)
        for vehicle, request in pairs(pending) do
            if DoesEntityExist(vehicle) and NetworkGetEntityIsNetworked(vehicle) then
                TriggerServerEvent(Config.Names.fuelSet, VehToNet(vehicle), request.level)
            end
        end
        pending = {}
        flushing = false
    end)
end

-- Shows the new level at once and asks the server. If the server says no, it sends the real level back.
-- The server only takes a first level (once, right after spawning) or a lower one from the driver.
function Fuel.set(vehicle, level)
    level = PxFuel.clamp(level)
    if not level or not vehicle or not DoesEntityExist(vehicle) then return end

    apply(vehicle, level)
    local driving = Fuel.driving
    if driving and driving.vehicle == vehicle then
        driving.level = level
        driving.unsent = 0
    end

    -- a vehicle only this client knows about has nothing to protect
    if not NetworkGetEntityIsNetworked(vehicle) then return end
    pending[vehicle] = { level = level }
    flush()
end

local function report(driving)
    if driving.unsent <= 0 or not driving.netId then return end
    TriggerServerEvent(Config.Names.fuelUsed, driving.netId, driving.unsent)
    driving.unsent = 0
    driving.lastSend = GetGameTimer()
end

local function startLevel(vehicle)
    local level = PxFuel.clamp(Entity(vehicle).state[key])
    if level then return level end

    -- first time anyone looks at this vehicle: take what the game or an old decor says and register it
    level = DecorExistOn(vehicle, decor) and DecorGetFloat(vehicle, decor) or GetVehicleFuelLevel(vehicle)
    level = PxFuel.clamp(level) or Config.Fuel.tankSize
    Fuel.set(vehicle, level)
    return level
end

-- The only loop: it runs while this player drives, and checks once a second.
local function drive(vehicle)
    if Fuel.driving then return end

    local mult = PxFuel.multiplier(GetVehicleClass(vehicle), GetEntityModel(vehicle), Fuel.isElectric(vehicle))
    local driving = {
        vehicle = vehicle,
        level = startLevel(vehicle),
        unsent = 0,
        lastSend = GetGameTimer(),
        netId = NetworkGetEntityIsNetworked(vehicle) and VehToNet(vehicle) or nil,
    }
    Fuel.driving = driving
    apply(vehicle, driving.level)

    local ped = PlayerPedId()
    local last = GetGameTimer()

    while DoesEntityExist(vehicle) and GetPedInVehicleSeat(vehicle, -1) == ped do
        Wait(1000)
        local now = GetGameTimer()
        local dt = (now - last) / 1000
        last = now

        if mult > 0 and GetIsVehicleEngineRunning(vehicle) then
            local burn = math.min(PxFuel.consumption(dt, GetVehicleCurrentRpm(vehicle), GetControlNormal(0, 71), mult), driving.level)
            if burn > 0 then
                driving.level = driving.level - burn
                driving.unsent = driving.unsent + burn
                apply(vehicle, driving.level)
            end
        end

        if mult > 0 and driving.level <= 0 then
            if GetIsVehicleEngineRunning(vehicle) then SetVehicleEngineOn(vehicle, false, true, true) end
            if not cut[vehicle] then
                SetVehicleUndriveable(vehicle, true)
                cut[vehicle] = true
            end
        end

        if driving.unsent >= Config.Fuel.syncStep or (driving.unsent > 0 and now - driving.lastSend >= Config.Fuel.syncMs) then
            report(driving)
        end
    end

    report(driving)
    Fuel.driving = nil
end

-- Passengers get the level mirrored, and become the driver if they slide over.
local function riding(vehicle)
    local ped = PlayerPedId()
    while DoesEntityExist(vehicle) and GetVehiclePedIsIn(ped, false) == vehicle do
        if GetPedInVehicleSeat(vehicle, -1) == ped then return drive(vehicle) end
        local level = PxFuel.clamp(Entity(vehicle).state[key])
        if level then apply(vehicle, level) end
        Wait(1500)
    end
end

local function entered(vehicle)
    if not vehicle or vehicle == 0 then return end
    if GetPedInVehicleSeat(vehicle, -1) == PlayerPedId() then drive(vehicle) else riding(vehicle) end
end

AddEventHandler('gameEventTriggered', function(name, args)
    if name ~= 'CEventNetworkPlayerEnteredVehicle' or args[1] ~= PlayerId() then return end
    CreateThread(function()
        Wait(200)
        entered(args[2])
    end)
end)

CreateThread(function()
    Wait(1000)
    entered(GetVehiclePedIsIn(PlayerPedId(), false))
end)

-- the server changed the level (fill, jerry can, admin, another player's report)
AddStateBagChangeHandler(key, nil, function(bagName, _, value)
    local vehicle = GetEntityFromStateBagName(bagName)
    if not vehicle or vehicle == 0 then return end
    value = PxFuel.clamp(value)
    if not value then return end

    local driving = Fuel.driving
    if driving and driving.vehicle == vehicle then
        -- keep what we burnt since our last report
        driving.level = math.max(0, value - driving.unsent)
        value = driving.level
    end
    apply(vehicle, value)
end)

Rpc.on('fuel:correct', function(data)
    local vehicle = NetToVeh(data.netId)
    if vehicle == 0 or not DoesEntityExist(vehicle) then return end
    local driving = Fuel.driving
    if driving and driving.vehicle == vehicle then driving.level = math.max(0, data.level - driving.unsent) end
    apply(vehicle, data.level)
end)

-- The exports. A raise asked for here is refused by the server unless it is the vehicle's first level;
-- scripts that add fuel do it on the server (exports['pixel-fuelco']:SetFuel there).
local function exportGet(vehicle)
    return Fuel.get(vehicle)
end

local function exportSet(vehicle, level)
    Fuel.set(vehicle, level)
end

exports('GetFuel', exportGet)
exports('SetFuel', exportSet)
PxCompat.register(AddEventHandler, Config.Compat.names, { GetFuel = exportGet, SetFuel = exportSet })

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    if Fuel.driving then report(Fuel.driving) end
    if Config.Compat.clearCachesOnStop then PxCompat.announceStop(TriggerEvent, Config.Compat.names, 'client') end
end)
