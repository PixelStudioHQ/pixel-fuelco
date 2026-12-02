-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe

Tablet = { stationId = nil }

-- the only server calls the tablet page may ask for; the station id is always ours, never the page's
local allowed = {
    ['price:set'] = true, ['balance:withdraw'] = true, ['safe:deposit'] = true,
    ['order:create'] = true, ['order:cancel'] = true, ['order:accept'] = true, ['order:direct'] = true, ['tanker:abort'] = true,
    ['promo:preview'] = true, ['promo:create'] = true, ['promo:stop'] = true,
    ['staff:hire'] = true, ['staff:role'] = true, ['staff:fire'] = true, ['players:nearby'] = true,
    ['owner:transfer'] = true, ['owner:sellState'] = true, ['owner:list'] = true, ['owner:unlist'] = true,
    ['upgrade:buy'] = true,
}

local prop = nil
local refreshing = false
local refreshAgain = false

local function startAnim()
    local ped = PlayerPedId()
    if IsPedInAnyVehicle(ped, false) then return end

    local dict = 'amb@code_human_in_bus_passenger_idles@female@tablet@base'
    RequestAnimDict(dict)
    local model = joaat('prop_cs_tablet')
    RequestModel(model)
    local timeout = GetGameTimer() + 2000
    while (not HasAnimDictLoaded(dict) or not HasModelLoaded(model)) and GetGameTimer() < timeout do Wait(10) end
    if not HasAnimDictLoaded(dict) or not HasModelLoaded(model) then return end

    prop = CreateObject(model, 0.0, 0.0, 0.0, true, true, false)
    AttachEntityToEntity(prop, ped, GetPedBoneIndex(ped, 60309), 0.03, 0.002, -0.0, 10.0, 160.0, 0.0, true, false, false, false, 2, true)
    SetModelAsNoLongerNeeded(model)
    TaskPlayAnim(ped, dict, 'base', 3.0, 3.0, -1, 49, 0, false, false, false)
end

local function stopAnim()
    if prop and DoesEntityExist(prop) then DeleteEntity(prop) end
    prop = nil
    StopAnimTask(PlayerPedId(), 'amb@code_human_in_bus_passenger_idles@female@tablet@base', 'base', 1.0)
end

-- The tablet is put away on death (and the screen closed), and in a car (the prop and the pose go,
-- the screen stays).
function Tablet.watch()
    CreateThread(function()
        while Nui.screen == 'tablet' do
            local ped = PlayerPedId()
            if IsEntityDead(ped) then
                Nui.close()
                break
            end
            if prop and IsPedInAnyVehicle(ped, false) then stopAnim() end
            Wait(500)
        end
    end)
end

-- Opens on one station, or on a picker when the player works at several. page (from the office keys)
-- opens it on the price dialog, the fuel order or the ownership controls.
function Tablet.open(stationId, page)
    if Nui.screen or Pump.busy() then return end

    if not stationId then
        local list = Rpc.call('tablet:list')
        if not list.ok then return Rpc.notify(Rpc.errorText(list), 'error') end
        if not list.stations or #list.stations == 0 then
            return Rpc.notify(PxLang('err_no_access'), 'error')
        end
        if #list.stations > 1 then
            startAnim()
            Nui.open('tablet', { picker = list.stations })
            Tablet.watch()
            return
        end
        stationId = list.stations[1].id
    end

    local data = Rpc.call('tablet:get', { stationId = stationId })
    if not data.ok then return Rpc.notify(Rpc.errorText(data), 'error') end

    Tablet.stationId = stationId
    data.page = page
    startAnim()
    Nui.open('tablet', data)
    Tablet.watch()
end

local function refresh()
    if Nui.screen ~= 'tablet' then return end
    if refreshing then
        refreshAgain = true
        return
    end

    refreshing = true
    local data = Rpc.call('tablet:get', { stationId = Tablet.stationId })
    refreshing = false
    if refreshAgain then
        refreshAgain = false
        return refresh()
    end

    if Nui.screen ~= 'tablet' then return end
    if data.ok then
        Nui.send('tablet:data', data)
    elseif data.err ~= 'rate_limited' and data.err ~= 'timeout' then
        -- sold, fired or transferred while looking at it
        Nui.close()
        Rpc.notify(Rpc.errorText(data), 'error')
    end
end

Nui.on('tablet:action', function(input)
    if Nui.screen ~= 'tablet' or not allowed[input.action] then return { ok = false, err = 'bad_request' } end

    local payload = type(input.payload) == 'table' and input.payload or {}
    payload.stationId = Tablet.stationId

    local result = Rpc.call(input.action, payload)
    if not result.ok then
        result.message = Rpc.errorText(result)
    elseif input.action ~= 'promo:preview' then
        CreateThread(refresh)
    end
    return result
end)

Nui.on('tablet:switch', function(input)
    if Nui.screen ~= 'tablet' or type(input.stationId) ~= 'string' then return { ok = false } end
    local data = Rpc.call('tablet:get', { stationId = input.stationId })
    if not data.ok then return { ok = false, err = data.err, message = Rpc.errorText(data) } end
    Tablet.stationId = input.stationId
    return { ok = true, data = data }
end)

Nui.onClose('tablet', function()
    stopAnim()
    Tablet.stationId = nil
    Rpc.call('tablet:close')
end)

Rpc.on('tablet:dirty', function(data)
    if Tablet.stationId and data and data.stationId == Tablet.stationId then refresh() end
end)

-- using the item (qb-inventory, or the server's admin command)
Rpc.on('tablet:use', function()
    Tablet.open()
end)

-- ox_inventory: client = { export = 'pixel-fuelco.useTablet' }
exports('useTablet', function()
    Tablet.open()
end)

AddEventHandler('onResourceStop', function(name)
    if name == GetCurrentResourceName() then stopAnim() end
end)
