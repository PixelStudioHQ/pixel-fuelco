-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe

Rpc = { pending = {}, nextId = 0, handlers = {} }

function Rpc.call(name, payload, timeoutMs)
    Rpc.nextId = Rpc.nextId + 1
    local id = Rpc.nextId
    local p = promise.new()
    Rpc.pending[id] = p

    TriggerServerEvent(Config.Names.rpc, id, name, payload or {})
    SetTimeout(timeoutMs or 12000, function()
        if Rpc.pending[id] then
            Rpc.pending[id] = nil
            p:resolve({ ok = false, err = 'timeout' })
        end
    end)

    return Citizen.Await(p)
end

function Rpc.on(kind, handler)
    Rpc.handlers[kind] = handler
end

RegisterNetEvent(Config.Names.reply, function(id, result)
    local p = Rpc.pending[id]
    if not p then return end
    Rpc.pending[id] = nil
    p:resolve(type(result) == 'table' and result or { ok = false, err = 'internal' })
end)

RegisterNetEvent(Config.Names.push, function(kind, data)
    local handler = Rpc.handlers[kind]
    if handler then handler(data) end
end)

-- an id the server uses to spot a replayed request
function Rpc.newRequestId()
    return ('%d-%08x%08x%04x'):format(GetPlayerServerId(PlayerId()), math.random(0, 0x7fffffff), math.random(0, 0x7fffffff), GetGameTimer() % 0xffff)
end

function Rpc.notify(message, kind)
    ClientBridge.notify(message, kind)
end

-- turns a server error into a readable line
local moneyKeys = { amount = true, final = true, minPrice = true, avgCost = true }
local moneyRanges = { price_out_of_range = true, listing_out_of_range = true }

function Rpc.errorText(result)
    local err = tostring(result and result.err or 'internal')
    local vars = {}

    for key, value in pairs(result and result.data or {}) do
        if type(value) ~= 'number' then
            vars[key] = value
        elseif moneyKeys[key] or (moneyRanges[err] and (key == 'min' or key == 'max')) then
            vars[key] = Config.Currency .. Fmt.number(value, value % 1 == 0 and 0 or 2)
        else
            vars[key] = Fmt.number(value, 0)
        end
    end

    return PxLang('err_' .. err, vars)
end
