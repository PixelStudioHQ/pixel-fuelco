-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe

Office = { station = nil }

local loading = false
local TYPE_DICT, TYPE_NAME = 'anim@heists@prison_heiststation@cop_reactions', 'cop_b_idle'

-- typing at the back office terminal while its screen is open
local function typing(on)
    local ped = PlayerPedId()
    if not on then
        StopAnimTask(ped, TYPE_DICT, TYPE_NAME, 2.0)
        return
    end
    RequestAnimDict(TYPE_DICT)
    local timeout = GetGameTimer() + 1000
    while not HasAnimDictLoaded(TYPE_DICT) and GetGameTimer() < timeout do Wait(10) end
    if HasAnimDictLoaded(TYPE_DICT) and Nui.screen == 'office' then
        TaskPlayAnim(ped, TYPE_DICT, TYPE_NAME, 4.0, 4.0, -1, 1, 0, false, false, false)
    end
end

-- a screen open on a dead player, or one that got into a car, is closed
local function watch(screen)
    CreateThread(function()
        while Nui.screen == screen do
            local ped = PlayerPedId()
            if IsEntityDead(ped) or IsPedInAnyVehicle(ped, false) then
                Nui.close()
                break
            end
            Wait(500)
        end
    end)
end
Office.watch = watch

function Office.open(cfg)
    if loading or Nui.screen then return end
    loading = true
    local data = Rpc.call('office:get', { stationId = cfg.id })
    loading = false

    if not data.ok then return Rpc.notify(Rpc.errorText(data), 'error') end
    Office.station = cfg
    Nui.open('office', data)
    CreateThread(function() typing(true) end)
    watch('office')
end

Nui.on('office:buy', function(input)
    local cfg = Office.station
    if Nui.screen ~= 'office' or not cfg then return { ok = false } end

    local result = Rpc.call('office:buy', { stationId = cfg.id, expected = tonumber(input.expected) })
    if not result.ok then
        return { ok = false, message = Rpc.errorText(result) }
    end

    Rpc.notify(PxLang('bought', { station = cfg.label }), 'success')
    local fresh = Rpc.call('office:get', { stationId = cfg.id })
    return { ok = true, data = fresh.ok and fresh or nil }
end)

Nui.on('office:tablet', function()
    local cfg = Office.station
    if Nui.screen ~= 'office' or not cfg then return { ok = false } end
    local result = Rpc.call('office:tablet', { stationId = cfg.id })
    if not result.ok then return { ok = false, message = Rpc.errorText(result) } end
    local fresh = Rpc.call('office:get', { stationId = cfg.id })
    return { ok = true, data = fresh.ok and fresh or nil }
end)

-- the office keys open management, optionally on the page that does the job (price, order, ownership)
local pages = { price = true, order = true, ownership = true }

Nui.on('office:manage', function(input)
    local cfg = Office.station
    if Nui.screen ~= 'office' or not cfg then return { ok = false } end
    local page = pages[input.page] and input.page or nil
    Nui.close()
    CreateThread(function() Tablet.open(cfg.id, page) end)
    return { ok = true }
end)

-- the safe, from the terminal: same server rules as the tablet, then the screen gets fresh numbers
Nui.on('office:safe', function(input)
    local cfg = Office.station
    if Nui.screen ~= 'office' or not cfg then return { ok = false } end
    local name = input.action == 'deposit' and 'safe:deposit' or 'balance:withdraw'
    local result = Rpc.call(name, { stationId = cfg.id, amount = tonumber(input.amount), account = input.account })
    if not result.ok then return { ok = false, message = Rpc.errorText(result) } end
    local fresh = Rpc.call('office:get', { stationId = cfg.id })
    return { ok = true, amount = result.amount, data = fresh.ok and fresh or nil }
end)

Nui.onClose('office', function()
    Office.station = nil
    typing(false)
end)

AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() and Office.station then typing(false) end
end)
