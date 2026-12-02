-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- One net event for every client request, so rate limits and error handling live in one place.

Rpc = { handlers = {}, ready = false }

local limiter = PxLogic.newRateLimiter(Config.RateLimit)

function Rpc.register(name, handler)
    Rpc.handlers[name] = handler
end

function Rpc.push(src, kind, data)
    TriggerClientEvent(Config.Names.push, src, kind, data)
end

function Rpc.fail(err, data)
    return { ok = false, err = err, data = data }
end

RegisterNetEvent(Config.Names.rpc, function(callId, name, payload)
    local src = source
    if type(callId) ~= 'number' or type(name) ~= 'string' then return end

    local handler = Rpc.handlers[name]
    if not handler then return end

    local reply = Config.Names.reply
    if not limiter.allow(src, name, GetGameTimer()) then
        TriggerClientEvent(reply, src, callId, Rpc.fail('rate_limited'))
        return
    end
    if not Rpc.ready then
        TriggerClientEvent(reply, src, callId, Rpc.fail('not_ready'))
        return
    end

    if type(payload) ~= 'table' then payload = {} end

    local ok, result = pcall(handler, src, payload)
    if not ok then
        print(('[pixel-fuelco] %s from %s failed: %s'):format(name, src, tostring(result)))
        result = Rpc.fail('internal')
    end
    TriggerClientEvent(reply, src, callId, result or { ok = true })
end)

AddEventHandler('playerDropped', function()
    limiter.forget(source)
end)
