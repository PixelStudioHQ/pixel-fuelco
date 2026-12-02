-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- Someone next to you offers a job at their station, or hands it over: you see who and what, and choose.

local current = nil

Rpc.on('offer', function(data)
    CreateThread(function()
        -- another screen is open: the offer waits for it, as long as the offer itself lasts
        local until_ = GetGameTimer() + 25000
        while Nui.screen and GetGameTimer() < until_ do Wait(250) end
        if Nui.screen then return end
        current = data
        Nui.open('offer', data)
    end)
end)

Nui.on('offer:answer', function(input)
    if Nui.screen ~= 'offer' or not current then return { ok = false } end
    local id = current.id
    current = nil
    local result = Rpc.call('offer:answer', { id = id, accept = input.accept == true })
    Nui.close()
    if not result.ok then Rpc.notify(Rpc.errorText(result), 'error') end
    return { ok = true }
end)

Nui.onClose('offer', function()
    -- closed without an answer: that's a no
    if current then
        local id = current.id
        current = nil
        Rpc.call('offer:answer', { id = id, accept = false })
    end
end)
