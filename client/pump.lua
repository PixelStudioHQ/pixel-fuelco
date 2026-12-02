-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- The pump terminal. The counters here are only for show: the server works out what went in
-- and puts it in the tank itself.

Pump = {}

local fill = {}         -- the open terminal: station, vehicle, pump, requestId, session, ...
local nozzle, hose = nil, nil
local ANIM_DICT = 'timetable@gardener@filling_can'

function Pump.busy()
    return fill.open == true
end

function Pump.isFilling()
    return fill.session ~= nil and not fill.done
end

-- the nozzle is out of the pump (the terminal is closed while it is)
function Pump.nozzleOut()
    return fill.nozzle ~= nil
end

local function closestVehicle(coords)
    local best, bestDist = nil, Config.Filling.vehicleDistance - 1.0
    for _, vehicle in ipairs(GetGamePool('CVehicle')) do
        local dist = #(coords - GetEntityCoords(vehicle))
        if dist < bestDist then best, bestDist = vehicle, dist end
    end
    return best
end

-- the aircraft on a pad: helicopters (15) and planes (16) within reach
local function closestAircraft(coords)
    local best, bestDist = nil, Config.Aviation.reach - 1.0
    for _, vehicle in ipairs(GetGamePool('CVehicle')) do
        local class = GetVehicleClass(vehicle)
        if class == 15 or class == 16 then
            local dist = #(coords - GetEntityCoords(vehicle))
            if dist < bestDist then best, bestDist = vehicle, dist end
        end
    end
    return best
end
Pump.nearbyAircraft = closestAircraft

-- the vehicle the pump would fill, for the prompt as well as for opening the terminal
function Pump.nearbyVehicle(coords)
    return closestVehicle(coords)
end

function Pump.vehicleName(vehicle)
    local label = GetLabelText(GetDisplayNameFromVehicleModel(GetEntityModel(vehicle)))
    if not label or label == 'NULL' then label = GetDisplayNameFromVehicleModel(GetEntityModel(vehicle)) end
    return label
end

-- a parked car with its engine running is switched off for the fill, the way an attendant would ask;
-- someone sitting at the wheel has to do it themselves
local function engineOff(vehicle)
    if not GetIsVehicleEngineRunning(vehicle) then return true end
    if not Config.Pump.engineOffOnUse or not IsVehicleSeatFree(vehicle, -1) then return false end
    NetworkRequestControlOfEntity(vehicle)
    local timeout = GetGameTimer() + 1500
    while not NetworkHasControlOfEntity(vehicle) and GetGameTimer() < timeout do
        Wait(50)
        NetworkRequestControlOfEntity(vehicle)
    end
    if not NetworkHasControlOfEntity(vehicle) then return false end
    SetVehicleEngineOn(vehicle, false, true, true)
    timeout = GetGameTimer() + 1500
    while GetIsVehicleEngineRunning(vehicle) and GetGameTimer() < timeout do Wait(50) end
    if GetIsVehicleEngineRunning(vehicle) then return false end
    Rpc.notify(PxLang('engine_switched_off'), 'primary')
    return true
end

-- paying at the pump: cash handed over, or a card at the reader
local PAY_ANIMS = {
    cash = { 'mp_common', 'givetake1_a', 1400 },
    bank = { 'amb@prop_human_atm@male@idle_a', 'idle_b', 1800 },
}

local function payAnim(account)
    local anim = PAY_ANIMS[account] or PAY_ANIMS.bank
    local ped = PlayerPedId()
    RequestAnimDict(anim[1])
    local timeout = GetGameTimer() + 1000
    while not HasAnimDictLoaded(anim[1]) and GetGameTimer() < timeout do Wait(10) end
    if not HasAnimDictLoaded(anim[1]) then return end
    if fill.pump and DoesEntityExist(fill.pump) then TaskTurnPedToFaceEntity(ped, fill.pump, 500) Wait(500) end
    TaskPlayAnim(ped, anim[1], anim[2], 4.0, 4.0, anim[3], 48, 0, false, false, false)
    Wait(anim[3])
    StopAnimTask(ped, anim[1], anim[2], 2.0)
    RemoveAnimDict(anim[1])
end

local function closestPump(coords)
    local best, bestDist = nil, 4.0
    for _, model in ipairs(Config.PumpModels) do
        local obj = GetClosestObjectOfType(coords.x, coords.y, coords.z, 4.0, model, false, false, false)
        if obj ~= 0 then
            local dist = #(coords - GetEntityCoords(obj))
            if dist < bestDist then best, bestDist = obj, dist end
        end
    end
    return best
end

-- where the pump stands; the server checks the player is at it and which station it belongs to
local function pumpPosition(pump)
    local p = GetEntityCoords(pump)
    return { x = p.x, y = p.y, z = p.z }
end

-- The hose: a thin dark rope from the pump's nozzle holster to the nozzle's inlet. Its textures are loaded before
-- it is made (without them the game draws it bright blue), and its length follows the distance it spans every
-- tenth of a second, so there's never spare rope to sag through the forecourt.
local hoseEnds = nil
local texturesLoaded = false

local function holsterOf(pump, near)
    local h = Config.Pump.holster or vector3(0.33, 0.0, 1.2)
    local a = GetOffsetFromEntityInWorldCoords(pump, h.x, h.y, h.z)
    local b = GetOffsetFromEntityInWorldCoords(pump, -h.x, h.y, h.z)
    -- the holster on the side facing the player
    if near and #(near - b) < #(near - a) then return b end
    return a
end

local function inletOf(target)
    return GetOffsetFromEntityInWorldCoords(target, 0.0, -0.033, -0.195)
end

local function dropHose()
    if hose and DoesRopeExist(hose) then DeleteRope(hose) end
    hose, hoseEnds = nil, nil
    if texturesLoaded then
        Hose.releaseTextures()
        texturesLoaded = false
    end
end

local function hoseTo(target)
    if hose and DoesRopeExist(hose) then DeleteRope(hose) end
    hose, hoseEnds = nil, nil
    if not Config.Pump.hose or not fill.pump or not DoesEntityExist(fill.pump) or not target or not DoesEntityExist(target) then
        return dropHose()
    end
    if not texturesLoaded then
        -- no textures, no hose: better none than a blue one
        if not Hose.acquireTextures() then return end
        texturesLoaded = true
    end
    local a = holsterOf(fill.pump, GetEntityCoords(target))
    local n = inletOf(target)
    local span = PxFuel.hoseSpan(#(a - n), Config.Pump)
    -- length, type, max length, min length, winding speed, ?, collision, rigid, ?, break when shot
    hose = AddRope(a.x, a.y, a.z, 0.0, 0.0, 0.0, span, Config.Pump.ropeType or 1, Config.Pump.hoseLength, 0.5, 1.0,
        false, true, false, 1.0, false)
    if not hose then return end
    ActivatePhysics(hose)
    AttachEntitiesToRope(hose, fill.pump, target, a.x, a.y, a.z, n.x, n.y, n.z, span, false, false, '', '')
    local ends = { target = target, anchor = a }
    hoseEnds = ends
    CreateThread(function()
        while hoseEnds == ends and hose and DoesRopeExist(hose) and DoesEntityExist(target) do
            RopeForceLength(hose, PxFuel.hoseSpan(#(ends.anchor - inletOf(target)), Config.Pump))
            Wait(100)
        end
    end)
end

local function stopAnim()
    dropHose()
    if nozzle and DoesEntityExist(nozzle) then DeleteEntity(nozzle) end
    nozzle = nil
    StopAnimTask(PlayerPedId(), ANIM_DICT, 'gar_ig_5_filling_can', 2.0)
end

local function startAnim()
    local ped = PlayerPedId()
    TaskTurnPedToFaceEntity(ped, fill.vehicle, 800)

    RequestAnimDict(ANIM_DICT)
    local model = joaat('prop_cs_fuel_nozle')
    if Config.Pump.nozzle then RequestModel(model) end
    local timeout = GetGameTimer() + 2000
    while (not HasAnimDictLoaded(ANIM_DICT) or (Config.Pump.nozzle and not HasModelLoaded(model))) and GetGameTimer() < timeout do Wait(10) end
    -- the fill may have ended while the model streamed in: then nothing is put in the player's hand
    if not Pump.isFilling() then return end

    if Config.Pump.nozzle and HasModelLoaded(model) then
        nozzle = CreateObject(model, 0.0, 0.0, 0.0, true, true, false)
        AttachEntityToEntity(nozzle, ped, GetPedBoneIndex(ped, 0x49D9), 0.11, 0.02, 0.02, -80.0, -90.0, 15.0, true, true, false, true, 1, true)
        SetModelAsNoLongerNeeded(model)

        hoseTo(nozzle)
        if not Pump.isFilling() then return stopAnim() end
    end
    if HasAnimDictLoaded(ANIM_DICT) and Pump.isFilling() then
        TaskPlayAnim(ped, ANIM_DICT, 'gar_ig_5_filling_can', 2.0, 8.0, -1, 49, 0, false, false, false)
    end
end



-- The nozzle flow (Config.Pump.nozzleFlow): pay at the terminal, take the nozzle, walk to the filler cap, put it in
-- (the fuel runs only then), take it out and hang it back up. The server decides when fuel flows and what it costs;
-- this is the hands, the prop and the hose.

local CAP_BONES = { 'petrolcap', 'petroltank', 'petroltank_l', 'petroltank_r' }
local PICK_DICT, PICK_ANIM = 'mp_common', 'givetake1_a'
local INSERT_DICT, INSERT_ANIM = 'timetable@gardener@filling_can', 'gar_ig_5_filling_can'

local function loadDict(dict)
    RequestAnimDict(dict)
    local t = GetGameTimer() + 1500
    while not HasAnimDictLoaded(dict) and GetGameTimer() < t do Wait(10) end
    return HasAnimDictLoaded(dict)
end

local function playOnce(dict, name, ms)
    if not loadDict(dict) then return end
    TaskPlayAnim(PlayerPedId(), dict, name, 4.0, 4.0, ms, 48, 0, false, false, false)
    Wait(ms)
    StopAnimTask(PlayerPedId(), dict, name, 2.0)
end

-- Where the car takes fuel, worked out once per vehicle (PxFuel.capPlacement): the cap bone as it is, a tank bone
-- moved out to the bodywork at cap height, or the rear quarter when the model has neither.
local capCache = {}

local function capPlace(vehicle)
    local hit = capCache[vehicle]
    if hit then return hit end
    local min, max = GetModelDimensions(GetEntityModel(vehicle))
    local bone, boneLocal = nil, nil
    for _, name in ipairs(CAP_BONES) do
        local idx = GetEntityBoneIndexByName(vehicle, name)
        if idx and idx ~= -1 then
            local w = GetWorldPositionOfEntityBone(vehicle, idx)
            bone, boneLocal = name, GetOffsetFromEntityGivenWorldCoords(vehicle, w.x, w.y, w.z)
            break
        end
    end
    hit = PxFuel.capPlacement(bone, boneLocal, min, max, GetVehicleClass(vehicle) == 8, Config.Pump)
    hit.bone = bone
    capCache[vehicle] = hit
    if Config.Debug then
        print(('[pixel-fuelco] filler cap on %s: bone %s, local %.2f %.2f %.2f, side %d'):format(
            Pump.vehicleName(vehicle), tostring(bone), hit.x, hit.y, hit.z, hit.side))
    end
    return hit
end

local function capOf(vehicle)
    local c = capPlace(vehicle)
    return GetOffsetFromEntityInWorldCoords(vehicle, c.x, c.y, c.z)
end

local function nozzleInHand()
    local ped = PlayerPedId()
    if not nozzle or not DoesEntityExist(nozzle) then
        local model = joaat('prop_cs_fuel_nozle')
        RequestModel(model)
        local t = GetGameTimer() + 2000
        while not HasModelLoaded(model) and GetGameTimer() < t do Wait(10) end
        if not HasModelLoaded(model) then return end
        nozzle = CreateObject(model, 0.0, 0.0, 0.0, true, true, false)
        SetModelAsNoLongerNeeded(model)
    end
    DetachEntity(nozzle, true, true)
    AttachEntityToEntity(nozzle, ped, GetPedBoneIndex(ped, 0x49D9), 0.11, 0.02, 0.02, -80.0, -90.0, 15.0, true, true, false, true, 1, true)
    hoseTo(nozzle)
end

-- The nozzle sits in the cap, spout into the car and handle out. On the left the handle points left, on the right
-- it points right; on a bike it goes in from the top.
local NOZZLE_ROT = {
    [-1] = vector3(-125.0, -90.0, -90.0),
    [1] = vector3(-125.0, -90.0, 90.0),
    [0] = vector3(-180.0, 0.0, 0.0),
}

local function nozzleInCar(vehicle)
    if not nozzle or not DoesEntityExist(nozzle) then return end
    local c = capPlace(vehicle)
    local rot = NOZZLE_ROT[c.side] or NOZZLE_ROT[-1]
    -- a hand's width out from the body, so the handle isn't buried in the panel
    local out = c.side == 0 and 0.0 or c.side * 0.06
    DetachEntity(nozzle, true, true)
    AttachEntityToEntity(nozzle, vehicle, 0, c.x + out, c.y, c.z + (c.side == 0 and 0.05 or 0.0), rot.x, rot.y, rot.z,
        true, true, false, false, 1, true)
    hoseTo(nozzle)
end

-- the hose came off: the nozzle drops, a little petrol on the ground, and it's gone a moment later
local function snapHose(spill)
    dropHose()
    local dropped = nozzle
    nozzle = nil
    if dropped and DoesEntityExist(dropped) then
        DetachEntity(dropped, true, true)
        local c = GetEntityCoords(dropped)
        if spill then AddPetrolDecal(c.x, c.y, c.z - 0.5, 2.0, 2.0, 0.6) end
        SetTimeout(4000, function() if DoesEntityExist(dropped) then DeleteEntity(dropped) end end)
    end
    PlaySoundFrontend(-1, 'Hack_Failed', 'DLC_HEIST_BIOLAB_PREP_HACKING_SOUNDS', true)
end

local function showReceipt(receipt)
    Hud.clear()
    stopAnim()
    if not receipt then fill = {} return end
    local quote = fill.quote
    fill.nozzle = nil
    if quote and not Nui.screen then
        fill.open, fill.done = true, true
        Nui.open('pump', quote)
        Nui.send('pump:receipt', receipt)
    else
        Rpc.notify(PxLang('receipt_short', { liters = Fmt.number(receipt.liters, 2), total = Fmt.money(receipt.total) }), 'success')
        fill = {}
    end
end

local function insertNozzle(cap)
    local n = fill.nozzle
    n.busy = true
    TaskTurnPedToFaceCoord(PlayerPedId(), cap.x, cap.y, cap.z, 500)
    Wait(500)
    if loadDict(INSERT_DICT) then TaskPlayAnim(PlayerPedId(), INSERT_DICT, INSERT_ANIM, 4.0, 4.0, 900, 48, 0, false, false, false) end
    Wait(600)
    local result = Rpc.call('fill:insert', { sessionId = fill.session.id, cap = { x = cap.x, y = cap.y, z = cap.z } })
    if result.ok then
        nozzleInCar(fill.vehicle)
        n.phase, n.insertedAt = 'flowing', GetGameTimer()
    else
        Rpc.notify(Rpc.errorText(result), 'error')
    end
    n.busy = false
end

-- the loop that runs from the moment the nozzle is taken until it is hung back up
local function nozzleLoop()
    local session = fill.session
    local n = fill.nozzle
    local reach = Config.Pump.capReach or 1.2
    while fill.nozzle == n do
        local ped = PlayerPedId()
        local coords = GetEntityCoords(ped)
        local text, objective, extra = nil, nil, nil

        -- dying or getting in a car ends it: the server settles what went in, the props go
        if IsEntityDead(ped) or IsPedInAnyVehicle(ped, false) then
            if Pump.isFilling() then CreateThread(Pump.stop) end
            if n.phase ~= 'held' and n.phase ~= 'flowing' then showReceipt(n.receipt) break end
        end

        local vehicle = fill.vehicle
        local cap = vehicle and DoesEntityExist(vehicle) and capOf(vehicle) or nil
        local toPump = fill.pump and DoesEntityExist(fill.pump) and #(coords - GetEntityCoords(fill.pump)) or 0
        local atCap = cap and #(coords - cap) <= reach

        if n.phase == 'held' then
            objective = PxLang('nozzle_obj_insert', { vehicle = fill.vehicleName or '' })
            extra = PxLang('unit_s', { value = math.max(0, math.ceil((n.deadline - GetGameTimer()) / 1000)) })
            if atCap and not n.busy then
                text = PxLang('prompt_nozzle_insert')
                if IsControlJustReleased(0, Config.Interaction.key) then CreateThread(function() insertNozzle(cap) end) end
            end
            -- too far with the nozzle in hand: the hose comes off and the nozzle goes back; the server refunds
            if toPump > Config.Pump.hoseLength + 1.0 and not n.snapped then
                n.snapped = true
                snapHose(false)
                Rpc.notify(PxLang('nozzle_overstretched'), 'error')
                if Pump.isFilling() then CreateThread(Pump.stop) end
            end
        elseif n.phase == 'flowing' then
            local s = fill.session
            local litres = math.min(s.reserved, (GetGameTimer() - n.insertedAt) / 1000 * s.flowRate)
            Hud.progress(PxLang('nozzle_progress', { liters = Fmt.number(litres, 2), amount = Fmt.money(litres * s.unitPrice) }), litres / s.reserved)
            objective = PxLang('nozzle_obj_flowing')
            if atCap then
                text = PxLang('prompt_nozzle_stop')
                if IsControlJustReleased(0, Config.Interaction.key) then CreateThread(Pump.stop) end
            end
        elseif n.phase == 'done' then
            Hud.progress(nil)
            objective = PxLang('nozzle_obj_out')
            if atCap and not n.busy then
                text = PxLang('prompt_nozzle_out')
                if IsControlJustReleased(0, Config.Interaction.key) then
                    n.busy = true
                    CreateThread(function()
                        if loadDict(INSERT_DICT) then TaskPlayAnim(PlayerPedId(), INSERT_DICT, INSERT_ANIM, 4.0, 4.0, 700, 48, 0, false, false, false) end
                        Wait(700)
                        nozzleInHand()
                        n.phase, n.busy = 'out', false
                    end)
                end
            end
        elseif n.phase == 'out' then
            objective = PxLang('nozzle_obj_hang')
            if toPump <= 1.8 and not n.busy then
                text = PxLang('prompt_nozzle_hang')
                if IsControlJustReleased(0, Config.Interaction.key) then
                    n.busy = true
                    CreateThread(function()
                        if fill.pump and DoesEntityExist(fill.pump) then TaskTurnPedToFaceEntity(PlayerPedId(), fill.pump, 500) Wait(500) end
                        playOnce(PICK_DICT, PICK_ANIM, 800)
                        showReceipt(n.receipt)
                    end)
                end
            elseif toPump > Config.Pump.hoseLength + 1.0 then
                snapHose(false)
                showReceipt(n.receipt)
                break
            end
        end

        -- after the fill, the nozzle goes back by itself if nobody hangs it up
        if (n.phase == 'done' or n.phase == 'out') and GetGameTimer() > n.doneAt + (Config.Pump.hangUpSeconds or 30) * 1000 then
            Rpc.notify(PxLang('nozzle_returned'), 'primary')
            showReceipt(n.receipt)
            break
        end

        Hud.prompt(text, nil, 'nozzle')
        Hud.objective(objective and PxLang('nozzle_title') or nil, objective, extra)
        Wait(0)
    end
    Hud.prompt(nil, nil, 'nozzle')
    Hud.objective(nil)
    Hud.progress(nil)
    capCache = {}
    if session and fill.session == session and not fill.nozzle and not fill.open then fill = {} end
end

-- the terminal authorised the sale: it closes, and the nozzle is the player's
local function takeNozzle(input)
    fill.nozzle = { phase = 'held', deadline = GetGameTimer() + (fill.session.insertSeconds or 60) * 1000 }
    fill.handOff = true
    Nui.close()
    CreateThread(function()
        payAnim(input.account)
        if fill.pump and DoesEntityExist(fill.pump) then TaskTurnPedToFaceEntity(PlayerPedId(), fill.pump, 400) Wait(400) end
        playOnce(PICK_DICT, PICK_ANIM, 800)
        if fill.nozzle and fill.nozzle.phase == 'held' then nozzleInHand() end
    end)
    CreateThread(nozzleLoop)
end

-- the fill ended on the server (full, stopped, cancelled, driven off): what happens to the nozzle depends on why
local function nozzleFinished(receipt)
    local n = fill.nozzle
    n.receipt = receipt
    n.doneAt = GetGameTimer()
    Hud.progress(nil)
    if receipt.reason == 'driveoff' then
        snapHose(true)
        Rpc.notify(PxLang('nozzle_snapped'), 'error')
        showReceipt(receipt)
    elseif n.phase == 'held' then
        -- never went in (too far, too slow, stopped): the nozzle goes back on the pump, everything is refunded
        snapHose(false)
        showReceipt(receipt)
    else
        n.phase = 'done'
    end
end

local function finish(receipt)
    if not receipt or not fill.session or fill.done or receipt.id ~= fill.session.id then return end
    fill.done = true
    if fill.nozzle then return nozzleFinished(receipt) end
    stopAnim()

    if Nui.screen == 'pump' then
        Nui.send('pump:receipt', receipt)
    else
        Rpc.notify(PxLang('receipt_short', { liters = Fmt.number(receipt.liters, 2), total = Fmt.money(receipt.total) }), 'success')
        fill = {}
    end
end

function Pump.stop()
    if not Pump.isFilling() or fill.stopping then return end
    fill.stopping = true
    local session = fill.session

    for _ = 1, 3 do
        local result = Rpc.call('fill:stop', { sessionId = session.id }, 6000)
        if result.ok then return finish(result.receipt) end
        -- 'finalizing' means the server is already closing it and will push the receipt
        if result.err ~= 'timeout' and result.err ~= 'rate_limited' then break end
        Wait(800)
    end
    fill.stopping = false
end

local function watchFill()
    CreateThread(function()
        local session = fill.session
        local doneAt = fill.startedAt + session.reserved / session.flowRate * 1000

        while Pump.isFilling() and fill.session == session do
            local ped = PlayerPedId()
            local coords = GetEntityCoords(ped)

            local gone = IsEntityDead(ped) or not DoesEntityExist(fill.vehicle)
                or #(coords - GetEntityCoords(fill.vehicle)) > Config.Filling.vehicleDistance - 0.5
                or GetIsVehicleEngineRunning(fill.vehicle)
            -- walking off with the nozzle
            if not gone and fill.pump and DoesEntityExist(fill.pump) then
                gone = #(coords - GetEntityCoords(fill.pump)) > Config.Pump.hoseLength + 1.0
            end

            -- the server ends a full fill on its own; this only covers a lost push
            if gone or GetGameTimer() > doneAt + 4000 then
                Pump.stop()
                break
            end
            Wait(250)
        end
    end)
end

-- cfg is nil at a pump outside every configured station
-- cfg is nil at a pump outside every configured station; pad is an airfield pad (Config.Aviation)
function Pump.open(cfg, pad)
    if Pump.busy() or Nui.screen then return end

    local ped = PlayerPedId()
    if IsPedInAnyVehicle(ped, false) then return Rpc.notify(PxLang('err_in_vehicle'), 'error') end
    if IsEntityDead(ped) then return end

    local coords = GetEntityCoords(ped)
    local vehicle = pad and closestAircraft(coords) or closestVehicle(coords)
    if pad and not vehicle then return Rpc.notify(PxLang('err_no_aircraft'), 'error') end
    if vehicle and not NetworkGetEntityIsNetworked(vehicle) then return Rpc.notify(PxLang('err_vehicle_local'), 'error') end
    if vehicle and Fuel.isElectric(vehicle) and Config.Electric.mode == 'nofuel' then return Rpc.notify(PxLang('err_electric'), 'error') end
    if vehicle and not engineOff(vehicle) then return Rpc.notify(PxLang('err_engine_on'), 'error') end

    local pump = not pad and closestPump(coords) or nil
    if not pad and not pump then return Rpc.notify(PxLang('err_no_pump'), 'error') end
    fill = { open = true, station = cfg, pump = pump, pumpAt = pump and pumpPosition(pump) or nil, pad = pad and pad.id or nil }
    local netId = vehicle and VehToNet(vehicle) or nil
    local quote = Rpc.call('fill:quote', {
        pump = fill.pumpAt, pad = fill.pad, netId = netId, level = vehicle and Fuel.get(vehicle) or nil, canOnly = vehicle == nil,
    })
    if not quote.ok then
        fill = {}
        return Rpc.notify(Rpc.errorText(quote), 'error')
    end
    -- no vehicle and no jerry cans for sale: nothing this pump can do, say why
    if not vehicle and not quote.jerry then
        fill = {}
        return Rpc.notify(PxLang('err_no_vehicle'), 'error')
    end

    fill.vehicle, fill.netId = vehicle, netId
    fill.vehicleName = vehicle and Pump.vehicleName(vehicle) or nil
    fill.requestId = Rpc.newRequestId()

    quote.vehicle = vehicle and Pump.vehicleName(vehicle) or nil
    fill.quote = quote
    Nui.open('pump', quote)
    Office.watch('pump')
end

Nui.on('pump:start', function(input)
    if Nui.screen ~= 'pump' or not fill.open or fill.session or not fill.vehicle then return { ok = false } end
    local requestId = fill.requestId

    local result = Rpc.call('fill:start', {
        requestId = requestId,
        pump = fill.pumpAt,
        pad = fill.pad,
        netId = fill.netId,
        level = Fuel.get(fill.vehicle),
        mode = input.mode == 'amount' and 'amount' or 'full',
        amount = tonumber(input.amount),
        account = input.account,
    })

    if not result.ok then
        -- a lost reply keeps the same id, so asking again can't buy twice
        if result.err ~= 'timeout' and result.err ~= 'rate_limited' then fill.requestId = Rpc.newRequestId() end
        result.message = Rpc.errorText(result)
        return result
    end

    -- the terminal was closed while the server was still answering: end it before any fuel flows
    if fill.requestId ~= requestId then
        local stopped = Rpc.call('fill:stop', { sessionId = result.session.id })
        if stopped.ok then
            Rpc.notify(PxLang('receipt_short', { liters = Fmt.number(stopped.receipt.liters, 2), total = Fmt.money(stopped.receipt.total) }), 'primary')
        end
        return { ok = false }
    end

    fill.session = result.session
    fill.startedAt = GetGameTimer()
    -- the nozzle flow: the terminal closes and the player takes the nozzle to the car
    if result.session.phase == 'held' then
        takeNozzle(input)
        return result
    end
    CreateThread(function()
        payAnim(input.account)
        if Pump.isFilling() then startAnim() end
    end)
    watchFill()
    return result
end)

Nui.on('pump:stop', function()
    if Nui.screen ~= 'pump' then return { ok = false } end
    CreateThread(Pump.stop)
    return { ok = true }
end)

-- buy a full jerry can, or top up the one you carry
Nui.on('pump:can', function(input)
    if Nui.screen ~= 'pump' or not fill.open or fill.session then return { ok = false } end
    local action = input.action == 'refill' and 'can:refill' or 'can:buy'
    local result = Rpc.call(action, {
        requestId = Rpc.newRequestId(),
        pump = fill.pumpAt,
        account = input.account,
    })
    if not result.ok then result.message = Rpc.errorText(result) end
    return result
end)

Nui.onClose('pump', function()
    -- handing the nozzle over closes the terminal; the sale goes on
    if fill.handOff then
        fill.handOff = false
        return
    end
    if Pump.isFilling() then Pump.stop() end
    stopAnim()
    fill = {}
end)

Rpc.on('fill:done', finish)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    if nozzle and DoesEntityExist(nozzle) then DetachEntity(nozzle, true, true) end
    stopAnim()
end)
