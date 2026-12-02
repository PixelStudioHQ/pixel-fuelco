-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- The management tablet as an inventory item: registered, usable, handed out, and sold again at the office.

Items = { grants = {} }

local QBCore = exports['qb-core']:GetCoreObject()
local cfg = Config.Tablet

local tabletItem = {
    name = cfg.item,
    label = 'FuelCo Command Tablet',
    weight = 800,
    type = 'item',
    image = cfg.item .. '.png',
    unique = true,
    useable = true,
    shouldClose = true,
    combinable = nil,
    description = 'Legendary. Rugged field tablet issued to gas station owners. Runs stock, prices, promotions, staff and upgrades.',
}

function Items.hasTablet(src)
    return Bridge.hasItem(src, cfg.item)
end

-- A new owner gets one, unless they carry one already, and only the first time they own this station:
-- passing a station back and forth can't mint tablets. Lost one? The office sells a replacement.
function Items.giveTablet(src, stationId)
    return Items.shop:grant(src, stationId)
end

-- Admins using the command get a short pass instead of needing the item.
function Items.mayManage(src)
    if not cfg.requireItem then return true end
    local grant = Items.grants[src]
    if grant and grant > os.time() then return true end
    return Items.hasTablet(src)
end

local shop = TabletShop.new({
    now = GetGameTimer,
    wait = Wait,
    hasItem = function(src) return Items.hasTablet(src) end,
    charge = function(src, amount) return Bridge.removeMoney(src, cfg.replacementAccount, amount, 'pixel-fuelco-tablet') end,
    give = function(src) return Bridge.addItem(src, cfg.item, 1, { legendary = true }) end,
    refund = function(src, amount) Bridge.addMoney(src, cfg.replacementAccount, amount, 'pixel-fuelco-tablet-refund') end,
    citizenid = function(src) return Bridge.citizenid(src) end,
    -- affected rows: 1 the first time, 0 when this character already had one for this station
    recordGrant = function(citizenid, stationId)
        local fresh = MySQL.update.await('INSERT IGNORE INTO pixel_fuelco_tablet_grants (citizenid, station_id) VALUES (?, ?)', { citizenid, stationId })
        return (tonumber(fresh) or 0) >= 1
    end,
    deposit = function(amount, ctx)
        local st = Stations.get(ctx.stationId)
        if cfg.replacementPayTo == 'station' and st and st.owner then Stations.addBalance(st, amount, st.owner) end
        if st then Stations.log(st, 'tablet', { amount = cfg.replacementPayTo == 'station' and amount or 0, actor = ctx.citizenid, actorName = ctx.name }) end
    end,
})

Items.shop = shop

Rpc.register('office:tablet', function(src, payload)
    local st = Stations.get(payload.stationId)
    if not st or not st.owner then return Rpc.fail('bad_station') end
    if not Stations.nearOffice(src, st) then return Rpc.fail('too_far') end

    local citizenid = Bridge.citizenid(src)
    local result = shop:buy(src, {
        role = Stations.role(st, citizenid),
        roles = cfg.replacementRoles,
        price = cfg.replacementPrice,
        stationId = st.id,
        citizenid = citizenid,
        name = Bridge.name(src),
    })
    if result.ok then Stations.changed(st) end
    return result
end)

CreateThread(function()
    if cfg.registerItem then
        local ok, added, reason = pcall(function() return exports['qb-core']:AddItem(cfg.item, tabletItem) end)
        if ok and not added and reason ~= 'item_exists' then
            print(('[pixel-fuelco] could not register %s: %s. Add it to qb-core/shared/items.lua (see README).'):format(cfg.item, tostring(reason)))
        end
    end

    pcall(function()
        QBCore.Functions.CreateUseableItem(cfg.item, function(source)
            Rpc.push(source, 'tablet:use', {})
        end)
    end)
end)

if cfg.command and cfg.command ~= '' then
    RegisterCommand(cfg.command, function(src)
        if src == 0 then return end
        if cfg.commandAdminOnly and not Bridge.isAdmin(src) then return Bridge.notify(src, PxLang('no_permission'), 'error') end
        if cfg.commandAdminOnly then Items.grants[src] = os.time() + 600 end
        Rpc.push(src, 'tablet:use', {})
    end, false)
end

AddEventHandler('playerDropped', function()
    Items.grants[source] = nil
end)
