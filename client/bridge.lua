-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- Client calls into other scripts. This file stays readable: change it if your server uses a different
-- notification or dispatch script.

ClientBridge = {}

-- kind: 'primary', 'success' or 'error'
function ClientBridge.notify(message, kind)
    TriggerEvent('QBCore:Notify', message, kind or 'primary')
end

-- A robbery alert sent from the robber's game, for dispatch scripts that work that way.
-- mode is Config.Robbery.dispatch; text is the alert line; coords a vector3; blip = { sprite, color, scale }
function ClientBridge.dispatch(mode, text, coords, blip, jobs, station)
    blip = blip or {}
    if mode == 'ps-dispatch' and GetResourceState('ps-dispatch') == 'started' then
        pcall(function()
            exports['ps-dispatch']:CustomAlert({
                coords = coords, message = text, dispatchCode = '10-90', code = '10-90', icon = 'fas fa-gas-pump',
                priority = 2, jobs = jobs, sprite = blip.sprite, color = blip.color, scale = blip.scale, length = 3,
            })
        end)
    elseif mode == 'cd_dispatch' and GetResourceState('cd_dispatch') == 'started' then
        pcall(function()
            local info = exports['cd_dispatch']:GetPlayerInfo()
            TriggerServerEvent('cd_dispatch:AddNotification', {
                job_table = jobs, coords = info.coords, title = '10-90 · ' .. station, message = text, flash = 0,
                unique_id = info.unique_id, sound = 1,
                blip = { sprite = blip.sprite or 161, scale = blip.scale or 1.2, colour = blip.color or 1, flashes = true, text = text, time = 5, radius = 0 },
            })
        end)
    end
end
