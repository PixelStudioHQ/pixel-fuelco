-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- The server owns every vehicle's fuel. The rules are in server/fuelguard.lua; this file tells it what the
-- server can see (who drives, who owns the entity on the network) and writes the state bag.
--
-- What a client can do:
--   - set the first level of a vehicle it drives or owns, once, in the first seconds (garages);
--   - lower the level of the vehicle it drives, no faster than the engine burns;
--   - nothing else. Raises come from the server: fills, jerry cans, admins, and other resources through
--     exports['pixel-fuelco']:SetFuel on the server. A name a client sends with its request means nothing.

Fuel = {}

local stateKey = Config.Fuel.stateKey
local lastBurn = {}         -- [src] = ms
local electric = {}
local trusted = {}

for _, name in ipairs(Config.Fuel.trustedSetters or {}) do trusted[name] = true end
for _, name in ipairs(Config.Electric.models or {}) do electric[joaat(name)] = true end

local guard = FuelGuard.new({
    now = GetGameTimer,
    citizenid = function(src) return Bridge.citizenid(src) end,
}, {
    graceMs = Config.Fuel.newVehicleGraceMs,
    trusted = trusted,
    trustedPerHour = Config.Fuel.trustedPerHour,
    -- half again the fastest burn any class can reach, for lag between reports
    maxBurnPerSecond = PxFuel.maxBurnPerSecond() * 1.5,
    minSetGapMs = Config.Fuel.clientSetGapMs or 1000,
    claimMs = 15000,
    grantMs = 30000,
})
Fuel.guard = guard

local function isVehicle(entity)
    return entity and entity ~= 0 and DoesEntityExist(entity) and GetEntityType(entity) == 2
end

local function bag(vehicle)
    return Entity(vehicle).state[stateKey]
end

local function write(vehicle, level)
    Entity(vehicle).state:set(stateKey, level, true)
end

function Fuel.vehicleFromNet(netId)
    netId = tonumber(netId)
    if not netId then return nil end
    local vehicle = NetworkGetEntityFromNetworkId(netId)
    return isVehicle(vehicle) and vehicle or nil
end

function Fuel.isElectric(vehicle)
    return Config.Electric.mode == 'nofuel' and electric[GetEntityModel(vehicle)] == true
end

function Fuel.level(vehicle)
    if not isVehicle(vehicle) then return nil end
    return guard:level(vehicle, bag(vehicle))
end

-- server authority: fills, jerry cans, admins and server-side SetFuel
function Fuel.set(vehicle, level)
    if not isVehicle(vehicle) then return nil end
    level = guard:serverSet(vehicle, level, bag(vehicle))
    if not level then return nil end
    write(vehicle, level)
    return level
end

-- the pump's hold on a tank: a claim while a start is in flight, a lock while fuel flows
function Fuel.claim(vehicle) guard:claim(vehicle) end
function Fuel.lock(vehicle) guard:lock(vehicle) end
function Fuel.unlock(vehicle) guard:unlock(vehicle) end
function Fuel.isLocked(vehicle) return guard:isLocked(vehicle) end

-- driver: in the driver's seat. owner: nobody drives it and this player owns it on the network or stands
-- within 3 m of it (a garage handing out a car). Only a driver may lower fuel; an owner may only set a first level.
local function who(src, vehicle, withBag)
    local ped = GetPlayerPed(src)
    local seated = GetPedInVehicleSeat(vehicle, -1)
    local driver = ped ~= nil and ped ~= 0 and seated == ped
    local owner = false
    if not driver and (not seated or seated == 0) then
        owner = NetworkGetEntityOwner(vehicle) == src
            or (ped ~= nil and ped ~= 0 and #(GetEntityCoords(ped) - GetEntityCoords(vehicle)) <= 3.0)
    end
    return { driver = driver, owner = owner, bag = withBag and bag(vehicle) or nil }
end

local function correct(src, vehicle, level)
    if level then Rpc.push(src, 'fuel:correct', { netId = NetworkGetNetworkIdFromEntity(vehicle), level = level }) end
end

-- A client wants a level.
function Fuel.propose(src, vehicle, level)
    local ok, keep, reason = guard:clientSet(src, vehicle, level, who(src, vehicle, true))
    if ok then write(vehicle, keep) end
    -- a raise, or a drain of someone else's car, is cheating rather than a mistake: it goes in the log
    if reason == 'rejected' or reason == 'not_driver' then
        Events.exploit(src, reason == 'rejected' and 'fuel raise refused' or 'fuel change on a car they do not drive',
            ('%s -> %s'):format(tostring(guard:level(vehicle)), tostring(level)))
    end
    if keep and keep ~= PxFuel.clamp(level) then correct(src, vehicle, keep) end
    if Config.Debug then print(('[pixel-fuelco] fuel set from %s: %s -> %s (%s)'):format(src, tostring(level), tostring(keep), reason)) end
    return ok, reason
end

-- The level a pump or a jerry can works from. A vehicle nobody has set yet takes the user's number under the
-- same first-set rule; if that isn't theirs to give, it counts as full, which sells nothing.
function Fuel.firstLevel(src, vehicle, clientLevel)
    local level = Fuel.level(vehicle)
    if level then return level end
    local ok, keep = guard:clientSet(src, vehicle, clientLevel, who(src, vehicle, false))
    if ok and keep then
        write(vehicle, keep)
        return keep
    end
    return Fuel.set(vehicle, Config.Fuel.tankSize)
end

-- Every vehicle already out when the resource (re)starts keeps the level in its state bag, and the first
-- client write after a restart is judged against it instead of being taken as a brand new vehicle.
function Fuel.seedWorld()
    local count = 0
    for _, vehicle in ipairs(GetAllVehicles()) do
        if guard:seed(vehicle, bag(vehicle)) then count = count + 1 end
    end
    return count
end

RegisterNetEvent(Config.Names.fuelUsed, function(netId, amount)
    local src = source
    local now = GetGameTimer()
    if lastBurn[src] and now - lastBurn[src] < 400 then return end
    lastBurn[src] = now

    local vehicle = Fuel.vehicleFromNet(netId)
    if not vehicle then return end
    local level = guard:burn(src, vehicle, amount, who(src, vehicle, true))
    if level then write(vehicle, level) end
end)

-- the third argument older clients send (a resource name) is ignored on purpose
RegisterNetEvent(Config.Names.fuelSet, function(netId, level)
    local src = source
    local vehicle = Fuel.vehicleFromNet(netId)
    if not vehicle then return end

    local w = who(src, vehicle, false)
    if w.driver or w.owner then return Fuel.propose(src, vehicle, level) end

    -- A garage often sets the fuel a moment before the player is put in the seat. For a vehicle still in its
    -- spawn window, wait a few seconds for this player to become its driver or owner; anyone else is ignored.
    local k = guard.known[vehicle]
    local fresh = not k and bag(vehicle) == nil
        or (k and not k.clientFirstUsed and GetGameTimer() - k.firstAt <= Config.Fuel.newVehicleGraceMs)
    if not fresh then return end
    CreateThread(function()
        for _ = 1, 12 do
            Wait(250)
            if not isVehicle(vehicle) then return end
            w = who(src, vehicle, false)
            if w.driver or w.owner then return Fuel.propose(src, vehicle, level) end
        end
    end)
end)

-- Scripts written for ox_fuel may write the state bag. A write from another server resource is the server's
-- own and stands; a write from a client (only the entity's network owner can make one) follows the client rules.
AddStateBagChangeHandler(stateKey, nil, function(bagName, _, value, _, replicated)
    local vehicle = GetEntityFromStateBagName(bagName)
    if not isVehicle(vehicle) then return end

    local ownerSrc = nil
    if replicated then
        ownerSrc = NetworkGetEntityOwner(vehicle)
        if not ownerSrc or ownerSrc <= 0 then ownerSrc = nil end
    end
    local keep, writeBack = guard:bagChanged(vehicle, value, replicated == true, ownerSrc, ownerSrc and who(ownerSrc, vehicle, false) or nil)
    if writeBack and keep then
        SetTimeout(0, function()
            if isVehicle(vehicle) then write(vehicle, keep) end
        end)
    end
end)

if Config.Compat.oxFuelEvent then
    -- ox_fuel's own event: the driver reporting a lower level
    RegisterNetEvent('ox_fuel:setFuel', function(level)
        local src = source
        local vehicle = GetVehiclePedIsIn(GetPlayerPed(src), false)
        if not isVehicle(vehicle) or GetPedInVehicleSeat(vehicle, -1) ~= GetPlayerPed(src) then return end
        local current = Fuel.level(vehicle)
        level = PxFuel.clamp(level)
        if level and current and level <= current then Fuel.propose(src, vehicle, level) end
    end)
end

AddEventHandler('entityRemoved', function(entity)
    guard:forget(entity)
end)

AddEventHandler('playerDropped', function()
    guard:dropPlayer(source)
    lastBurn[source] = nil
end)

local function serverGet(vehicle)
    return Fuel.level(vehicle) or 0.0
end

local function serverSet(vehicle, level)
    return Fuel.set(vehicle, level)
end

exports('GetFuel', serverGet)
-- The way for other server scripts to set fuel: the server's level is updated first, then the state bag,
-- so the change handler sees its own value and leaves it be.
exports('SetFuel', serverSet)
-- For a server script that must write Entity(vehicle).state.fuel itself: call this with the same level first.
exports('MarkServerWrite', function(vehicle, level)
    if not isVehicle(vehicle) then return false end
    return guard:expect(vehicle, level)
end)
PxCompat.register(AddEventHandler, Config.Compat.names, { GetFuel = serverGet, SetFuel = serverSet })

-- For a resource whose client side needs to raise a level once (a mechanic's refuel animation, say). Call it on
-- the server; the resource must be in Config.Fuel.trustedSetters, and each character gets trustedPerHour of them.
exports('AllowFuelRaise', function(src, netId)
    local vehicle = Fuel.vehicleFromNet(netId)
    if not vehicle then return false, 'no_vehicle' end
    return guard:grant(GetInvokingResource(), tonumber(src), vehicle)
end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() or not Config.Compat.clearCachesOnStop then return end
    PxCompat.announceStop(TriggerEvent, Config.Compat.names, 'server')
end)
