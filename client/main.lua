-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- Where the player is, the office clerks, the blips, and how the office and pumps are reached.

Zones = { current = nil }

local ia = Config.Interaction
local useTarget = false
local peds = {}         -- [stationId] = ped
local safes = {}        -- [stationId] = the safe prop (robberies on)
local scared = {}       -- [stationId] = true while its safe is being drilled
local officeZones = {}  -- target zones when there is no clerk
local blips = {}
local prompt = nil      -- { kind = 'office'|'pump', station, coords }
local promptLoop = false

function Zones.stationAt(coords, margin)
    for _, cfg in ipairs(Config.Stations) do
        if #(coords - cfg.center) <= cfg.radius + (margin or 0) then return cfg end
    end
    return nil
end

-- The station a pump belongs to, with the same margin the server uses, or 'loose' for a listed pump outside
-- every station (when Config.Pump.anywhere is on), or nil when the server would refuse it.
function Zones.pumpStation(pumpCoords)
    local cfg = PxLogic.stationAt(pumpCoords, Config.Stations, Config.Filling.stationMargin)
    if cfg then return cfg end
    if Config.Pump.anywhere and PxLogic.pumpNear(pumpCoords, Config.Pump.loosePumps, 3.0) then return 'loose' end
    return nil
end

function Zones.byId(id)
    for _, cfg in ipairs(Config.Stations) do
        if cfg.id == id then return cfg end
    end
    return nil
end

function Zones.public(id)
    local state = GlobalState[Config.Names.stateKey]
    return state and state[id] or nil
end

local function officeCoords(cfg)
    return vector3(cfg.office.x, cfg.office.y, cfg.office.z)
end

local function decideMode()
    local targetUp = GetResourceState(ia.targetResource) == 'started'
    if ia.mode == 'target' then return targetUp end
    if ia.mode == 'prompt' then return false end
    return targetUp and GetConvar('UseTarget', 'false') == 'true'
end

local function loadModel(model)
    local hash = type(model) == 'string' and joaat(model) or model
    if not IsModelInCdimage(hash) then return nil end
    RequestModel(hash)
    local timeout = GetGameTimer() + 5000
    while not HasModelLoaded(hash) and GetGameTimer() < timeout do Wait(25) end
    return HasModelLoaded(hash) and hash or nil
end

local function officeTargetOptions(cfg)
    local options = {
        {
            icon = 'fas fa-gas-pump',
            label = PxLang('target_office', { station = cfg.label }),
            action = function() Office.open(cfg) end,
        },
    }
    return { options = options, distance = ia.officeDistance + 0.5 }
end

local function spawnClerk(cfg)
    if peds[cfg.id] or not Config.Office.ped then return end
    local hash = loadModel(Config.Office.ped)
    if not hash then return end

    local o = cfg.office
    local ped = CreatePed(4, hash, o.x, o.y, o.z - 1.0, o.w, false, true)
    SetModelAsNoLongerNeeded(hash)
    SetEntityInvincible(ped, true)
    FreezeEntityPosition(ped, true)
    SetBlockingOfNonTemporaryEvents(ped, true)
    SetPedCanRagdoll(ped, false)
    if Config.Office.scenario then TaskStartScenarioInPlace(ped, Config.Office.scenario, 0, true) end
    peds[cfg.id] = ped

    if useTarget then exports[ia.targetResource]:AddTargetEntity(ped, officeTargetOptions(cfg)) end
    if scared[cfg.id] then Zones.clerkReact(cfg.id, true) end
end

-- the safe stands behind the clerk; the drill is used on it, not on the clerk
local function spawnSafe(cfg)
    if safes[cfg.id] or not Config.Robbery.enabled then return end
    local hash = loadModel(Config.Robbery.safeModel)
    if not hash then return end
    local spot = PxLogic.safeSpot(cfg, Config.Robbery)
    local safe = CreateObject(hash, spot.x, spot.y, spot.z - 1.0, false, false, false)
    SetEntityHeading(safe, spot.w)
    PlaceObjectOnGroundProperly(safe)
    FreezeEntityPosition(safe, true)
    SetModelAsNoLongerNeeded(hash)
    safes[cfg.id] = safe
    if useTarget and Config.Robbery.item then
        exports[ia.targetResource]:AddTargetEntity(safe, {
            options = { { icon = 'fas fa-screwdriver-wrench', label = PxLang('target_rob'), item = Config.Robbery.item,
                action = function() CreateThread(Heist.try) end } },
            distance = Config.Robbery.maxDistance,
        })
    end
end

local function removeSafe(id)
    local safe = safes[id]
    if not safe then return end
    if useTarget then pcall(function() exports[ia.targetResource]:RemoveTargetEntity(safe) end) end
    if DoesEntityExist(safe) then DeleteEntity(safe) end
    safes[id] = nil
end

-- The clerk puts their hands up while the safe is drilled, and goes back to work after.
function Zones.clerkReact(stationId, isScared)
    scared[stationId] = isScared or nil
    local ped = peds[stationId]
    if not ped or not DoesEntityExist(ped) then return end
    ClearPedTasksImmediately(ped)
    if isScared then
        RequestAnimDict('missminuteman_1ig_2')
        local timeout = GetGameTimer() + 1500
        while not HasAnimDictLoaded('missminuteman_1ig_2') and GetGameTimer() < timeout do Wait(10) end
        TaskPlayAnim(ped, 'missminuteman_1ig_2', 'handsup_base', 4.0, 4.0, -1, 49, 0, false, false, false)
    elseif Config.Office.scenario then
        TaskStartScenarioInPlace(ped, Config.Office.scenario, 0, true)
    end
end

Rpc.on('robbery:clerk', function(data)
    CreateThread(function() Zones.clerkReact(data.stationId, data.scared) end)
end)

local function removeClerk(id)
    local ped = peds[id]
    if not ped then return end
    if useTarget then pcall(function() exports[ia.targetResource]:RemoveTargetEntity(ped) end) end
    if DoesEntityExist(ped) then DeletePed(ped) end
    peds[id] = nil
end

local function nearestPump(coords)
    local best, bestDist = nil, ia.pumpDistance
    for _, model in ipairs(Config.PumpModels) do
        local obj = GetClosestObjectOfType(coords.x, coords.y, coords.z, ia.pumpDistance, model, false, false, false)
        if obj ~= 0 then
            local dist = #(coords - GetEntityCoords(obj))
            if dist <= bestDist then best, bestDist = obj, dist end
        end
    end
    return best
end



-- the per-frame part only runs while something can be used
local function runPromptLoop()
    if promptLoop then return end
    promptLoop = true

    CreateThread(function()
        while prompt do
            if not Nui.screen then
                local m = ia.marker
                if prompt.kind == 'office' and not Config.Office.ped then
                    local c = prompt.coords
                    DrawMarker(m.type, c.x, c.y, c.z, 0.0, 0.0, 0.0, 0.0, 180.0, 0.0, m.scale, m.scale, m.scale,
                        m.color[1], m.color[2], m.color[3], m.color[4], true, true, 2, false, nil, nil, false)
                end

                Hud.prompt(prompt.kind == 'office' and PxLang('prompt_office', { station = prompt.station.label }) or prompt.text, nil, 'station')

                if IsControlJustReleased(0, ia.key) then
                    local current = prompt
                    CreateThread(function()
                        if current.kind == 'office' then
                            Office.open(current.station)
                        elseif current.kind == 'pad' then
                            Pump.open(nil, current.pad)
                        else
                            Pump.open(current.station)
                        end
                    end)
                end
            else
                Hud.prompt(nil, nil, 'station')
            end
            Wait(0)
        end
        Hud.prompt(nil, nil, 'station')
        promptLoop = false
    end)
end

local function updatePrompt(coords, cfg, padOnly)
    local nextPrompt = nil
    local ped = PlayerPedId()

    if not IsPedInAnyVehicle(ped, false) and not Pump.busy() then
        -- an airfield pad with an aircraft next to the player
        local pad = Config.Aviation.enabled and PxLogic.padAt(coords, Config.Aviation.pads) or nil
        local aircraft = pad and Pump.nearbyAircraft(coords) or nil
        if aircraft then
            prompt = { kind = 'pad', pad = pad, text = PxLang('prompt_pad_fuel', { vehicle = Pump.vehicleName(aircraft) }) }
            runPromptLoop()
            return
        end
        if padOnly then
            prompt = nil
            return
        end
        if cfg and #(coords - officeCoords(cfg)) <= ia.officeDistance then
            nextPrompt = { kind = 'office', station = cfg, coords = officeCoords(cfg) }
        else
            -- a station's pump, or a listed loose pump; the server checks the same thing
            local pump = nearestPump(coords)
            local here = pump and Zones.pumpStation(GetEntityCoords(pump)) or nil
            if here then
                -- the prompt says what E will do: fuel this car, switch its engine off first, or that there is no car
                local vehicle = Pump.nearbyVehicle(coords)
                local text
                if not vehicle then
                    text = PxLang('prompt_pump_none')
                elseif GetIsVehicleEngineRunning(vehicle) then
                    text = PxLang('prompt_pump_engine', { vehicle = Pump.vehicleName(vehicle) })
                else
                    text = PxLang('prompt_pump_fuel', { vehicle = Pump.vehicleName(vehicle) })
                end
                nextPrompt = { kind = 'pump', station = here ~= 'loose' and here or nil, text = text }
            end
        end
    end

    prompt = nextPrompt
    if prompt then runPromptLoop() end
end

local function blipColor(state)
    if not state or not state.owned then return Config.Blips.colors.state end
    if state.listed then return Config.Blips.colors.forSale end
    return Config.Blips.colors.owned
end

local function refreshBlips()
    if not Config.Blips.enabled then return end
    for _, cfg in ipairs(Config.Stations) do
        local state = Zones.public(cfg.id)
        local blip = blips[cfg.id]
        if not blip then
            blip = AddBlipForCoord(cfg.center.x, cfg.center.y, cfg.center.z)
            SetBlipSprite(blip, Config.Blips.sprite)
            SetBlipScale(blip, Config.Blips.scale)
            SetBlipAsShortRange(blip, Config.Blips.shortRange)
            blips[cfg.id] = blip
        end
        SetBlipColour(blip, blipColor(state))

        local price = state and state.price or Config.Pricing.statePrice
        -- map blips are drawn with the game's font, which has no Arabic: they use the native-safe text
        local label = PxLangNative('blip_name', { station = cfg.label, price = ('%s%.2f'):format(Config.Currency, price) })
        if state and state.listed then label = label .. ' · ' .. PxLangNative('blip_for_sale') end
        BeginTextCommandSetBlipName('STRING')
        AddTextComponentSubstringPlayerName(label)
        EndTextCommandSetBlipName(blip)
    end
end

local function setupTarget()
    local target = exports[ia.targetResource]

    target:AddTargetModel(Config.PumpModels, {
        options = {
            {
                icon = 'fas fa-gas-pump',
                label = PxLang('target_pump'),
                action = function(entity)
                    local here = Zones.pumpStation(GetEntityCoords(entity))
                    if here then Pump.open(here ~= 'loose' and here or nil) end
                end,
                canInteract = function(entity)
                    return not Pump.busy() and Zones.pumpStation(GetEntityCoords(entity)) ~= nil
                end,
            },
        },
        distance = ia.pumpDistance,
    })

    if Config.Office.ped then return end
    for _, cfg in ipairs(Config.Stations) do
        local name = 'pixel-fuelco-office-' .. cfg.id
        target:AddCircleZone(name, officeCoords(cfg), 0.9, { name = name, debugPoly = Config.Debug, useZ = true }, officeTargetOptions(cfg))
        officeZones[#officeZones + 1] = name
    end
end

CreateThread(function()
    math.randomseed(GetGameTimer() + GetPlayerServerId(PlayerId()))
    useTarget = decideMode()
    if useTarget then setupTarget() end
    refreshBlips()

    while true do
        local ped = PlayerPedId()
        local coords = GetEntityCoords(ped)

        local nearest, nearestDist = nil, math.huge
        for _, cfg in ipairs(Config.Stations) do
            local dist = #(coords - cfg.center)
            if dist < nearestDist then nearest, nearestDist = cfg, dist end

            local officeDist = #(coords - officeCoords(cfg))
            if officeDist < Config.Office.spawnDistance then
                spawnClerk(cfg)
                spawnSafe(cfg)
            else
                if peds[cfg.id] then removeClerk(cfg.id) end
                if safes[cfg.id] then removeSafe(cfg.id) end
            end
        end

        Zones.current = nearest and nearestDist < nearest.radius + 40.0 and nearest or nil
        local onPad = Config.Aviation.enabled and PxLogic.padAt(coords, Config.Aviation.pads) ~= nil

        -- pads use the prompt in both modes: aircraft aren't pump props a target script can find
        if not useTarget or onPad then updatePrompt(coords, Zones.current, useTarget) end
        Wait((Zones.current or onPad) and 350 or 1500)
    end
end)

AddStateBagChangeHandler(Config.Names.stateKey, 'global', function()
    -- the handler runs before the value lands in GlobalState
    SetTimeout(0, refreshBlips)
end)

Rpc.on('admin:pumps', function()
    local coords = GetEntityCoords(PlayerPedId())
    local cfg = PxLogic.stationAt(coords, Config.Stations, Config.Filling.stationMargin)
    if not cfg then return Rpc.notify(PxLang('admin_pumps_none'), 'error') end
    local models = {}
    for _, model in ipairs(Config.PumpModels) do models[type(model) == 'string' and joaat(model) or model] = true end
    local lines = {}
    for _, obj in ipairs(GetGamePool('CObject')) do
        local p = GetEntityCoords(obj)
        if models[GetEntityModel(obj)] and #(p - cfg.center) <= cfg.radius + Config.Filling.stationMargin then
            lines[#lines + 1] = ('vector3(%.2f, %.2f, %.2f)'):format(p.x, p.y, p.z)
        end
    end
    if #lines == 0 then return Rpc.notify(PxLang('admin_pumps_none'), 'error') end
    print(('[pixel-fuelco] %s: pumps = { %s },'):format(cfg.id, table.concat(lines, ', ')))
    Rpc.notify(PxLang('admin_pumps_done', { count = #lines, station = cfg.label }), 'success')
end)

Rpc.on('admin:position', function()
    local ped = PlayerPedId()
    local c = GetEntityCoords(ped)
    local line = ('vector4(%.2f, %.2f, %.2f, %.2f)'):format(c.x, c.y, c.z, GetEntityHeading(ped))
    print('[pixel-fuelco] ' .. line)
    TriggerEvent('chat:addMessage', { color = { 255, 176, 32 }, args = { 'fuelco', line } })
    -- next to a pump: its own position too, for Config.Pump.loosePumps or a station's pumps list
    local pump = nearestPump(c)
    if pump then
        local p = GetEntityCoords(pump)
        local pumpLine = ('pump: vector3(%.2f, %.2f, %.2f)'):format(p.x, p.y, p.z)
        print('[pixel-fuelco] ' .. pumpLine)
        TriggerEvent('chat:addMessage', { color = { 255, 176, 32 }, args = { 'fuelco', pumpLine } })
    end
end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    for id in pairs(peds) do removeClerk(id) end
    for id in pairs(safes) do removeSafe(id) end
    for _, blip in pairs(blips) do RemoveBlip(blip) end
    if useTarget then
        pcall(function() exports[ia.targetResource]:RemoveTargetModel(Config.PumpModels, PxLang('target_pump')) end)
        for _, name in ipairs(officeZones) do pcall(function() exports[ia.targetResource]:RemoveZone(name) end) end
    end
end)
