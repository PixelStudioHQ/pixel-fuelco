-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- One screen at a time. Focus is taken when a screen opens and always given back when it closes.

Nui = { screen = nil, closeHooks = {} }

local function sendInit()
    SendNUIMessage({
        action = 'init',
        locale = PxLangPack(),
        rtl = PxLangRtl(),
        lang = Config.Locale,
        currency = Config.Currency,
        decimals = Config.MoneyDecimals,
        brands = Config.Brands,
        credit = 'Pixel Studio',
    })
end

function Nui.open(screen, data)
    -- another screen that opened in the meantime (a slow server answer) is closed properly first, so its
    -- cleanup runs and nothing it held (the pump's open flag, a prop) stays behind
    if Nui.screen and Nui.screen ~= screen then Nui.close() end
    Nui.screen = screen
    SendNUIMessage({ action = 'open', screen = screen, data = data })
    SetNuiFocus(true, true)
    -- the screen takes the keyboard: F1 to F6 drive the office keys, and none of it reaches game keybinds
    SetNuiFocusKeepInput(false)
end

function Nui.send(action, data)
    SendNUIMessage({ action = action, data = data })
end

function Nui.close()
    local screen = Nui.screen
    if not screen then return end
    Nui.screen = nil
    SendNUIMessage({ action = 'close' })
    SetNuiFocus(false, false)

    local hook = Nui.closeHooks[screen]
    if hook then CreateThread(hook) end
end

-- cleanup that runs after a screen closes (props, animations, server notices)
function Nui.onClose(screen, hook)
    Nui.closeHooks[screen] = hook
end

function Nui.on(name, handler)
    RegisterNUICallback(name, function(data, cb)
        local ok, result = pcall(handler, type(data) == 'table' and data or {})
        if not ok then
            print('[pixel-fuelco] nui ' .. name .. ': ' .. tostring(result))
            result = { ok = false, err = 'internal' }
        end
        cb(result or { ok = true })
    end)
end

Nui.on('ready', function()
    sendInit()
    return { ok = true }
end)

Nui.on('close', function()
    if Nui.screen == 'pump' and Pump.isFilling() and not Pump.nozzleOut() then
        Pump.stop()
        return { ok = false }
    end
    Nui.close()
    return { ok = true }
end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    if Nui.screen then SetNuiFocus(false, false) end
end)
