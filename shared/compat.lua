-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- Answers exports['LegacyFuel']:GetFuel(...) and friends.
--
-- FiveM's Lua `exports` table finds an export by firing the local event
-- `__cfx_export_<resource>_<name>` and keeping whatever function comes back. `provide` in
-- fxmanifest only satisfies `dependency` lines and start order; it does not route exports.
-- So we listen for those events under each old name ourselves (qb-fuel did the same for LegacyFuel).

PxCompat = {}

function PxCompat.eventName(resource, export)
    return ('__cfx_export_%s_%s'):format(resource, export)
end

-- add is AddEventHandler, passed in so this file stays free of natives
function PxCompat.register(add, names, functions)
    local count = 0
    for _, resource in ipairs(names) do
        for export, fn in pairs(functions) do
            add(PxCompat.eventName(resource, export), function(setCB) setCB(fn) end)
            count = count + 1
        end
    end
    return count
end

-- Callers cache what they found until they see that resource stop. When we stop, we say the
-- old names stopped too, so they look again after we come back instead of calling a dead function.
function PxCompat.announceStop(trigger, names, side)
    local event = side == 'server' and 'onServerResourceStop' or 'onClientResourceStop'
    for _, resource in ipairs(names) do trigger(event, resource) end
end
