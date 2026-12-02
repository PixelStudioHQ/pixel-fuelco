-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- Admin commands and exports for other resources.

local cmds = Config.Admin.commands

local function reply(src, message)
    if src == 0 then
        print('[pixel-fuelco] ' .. message)
    else
        TriggerClientEvent('chat:addMessage', src, { color = { 255, 176, 32 }, args = { 'fuelco', message } })
    end
end

local function adminCommand(name, handler)
    if not name or name == '' then return end
    RegisterCommand(name, function(src, args)
        if not Bridge.isAdmin(src) then return reply(src, PxLang('no_permission')) end
        if not Rpc.ready then return reply(src, PxLang('err_not_ready')) end
        Events.emit('admin', {
            src = src ~= 0 and src or nil, actor = src ~= 0 and Bridge.citizenid(src) or nil,
            actorName = src == 0 and 'console' or Bridge.name(src), note = ('/%s %s'):format(name, table.concat(args or {}, ' ')),
        })
        handler(src, args)
    end, false)
end

local function describe(st)
    local stock = st.unlimited and '∞' or Fmt.liters(st.stock)
    return ('%s | %s | owner: %s | stock: %s | price: %.2f | balance: %s'):format(
        st.id, st.cfg.label, st.ownerName or 'state', stock, Stations.basePrice(st), Fmt.money(st.balance or 0))
end

adminCommand(cmds.list, function(src)
    for _, st in ipairs(Stations.list) do reply(src, describe(st)) end
end)

adminCommand(cmds.info, function(src, args)
    local st = Stations.get(args[1])
    if not st then return reply(src, PxLang('err_bad_station')) end

    local staff, fills = 0, 0
    for _ in pairs(st.staff) do staff = staff + 1 end
    for _, session in pairs(Fill.engine.sessions) do
        if session.stationId == st.id then fills = fills + 1 end
    end

    reply(src, describe(st))
    reply(src, ('avg cost: %.2f | capacity: %s | on order: %s | staff: %d | live promos: %d | fills running: %d | listed: %s'):format(
        PxLogic.avgCost(st.stock, st.costTotal), Fmt.liters(Stations.capacity(st)), Fmt.liters(Supply.pendingLiters(st.id)),
        staff, #st.promos, fills, st.forSale and Fmt.money(st.salePrice or 0) or 'no'))
end)

-- Back to the state. Open orders are refunded into the balance, and the balance goes to the owner.
-- The purchase price is not refunded, that's what selling to the state is for.
adminCommand(cmds.reset, function(src, args)
    local st = Stations.get(args[1])
    if not st then return reply(src, PxLang('err_bad_station')) end

    -- the station's money lock, so a withdrawal or a sale can't run through the middle of the reset
    local got = Stations.withLock(st, function()
        local owner = st.owner
        if owner then Supply.closeStation(st) end
        local balance = Stations.readBalance(st)
        local stateStock = math.max(Config.Pricing.stateStock, 0)

        MySQL.update.await([[UPDATE pixel_fuelco_stations SET owner = NULL, owner_name = NULL, balance = 0, stock_liters = ?,
            stock_cost_total = 0, price = ?, for_sale = 0, sale_price = NULL, paid_price = 0, purchased_at = NULL WHERE id = ?]], {
            stateStock, Config.Pricing.statePrice, st.id,
        })
        MySQL.update.await('DELETE FROM pixel_fuelco_staff WHERE station_id = ?', { st.id })
        MySQL.update.await('UPDATE pixel_fuelco_promos SET status = ? WHERE station_id = ? AND status = ?', { 'stopped', st.id, 'active' })
        Upgrades.reset(st)

        if owner then
            Stations.log(st, 'admin_reset', { amount = balance, note = src == 0 and 'console' or GetPlayerName(src) })
            Db.payout(owner, Config.Ownership.purchaseAccount, PxLogic.money(balance), 'admin_reset')
        end

        st.owner, st.ownerName, st.balance, st.stock, st.costTotal = nil, nil, 0, stateStock, 0
        st.price, st.forSale, st.salePrice, st.paidPrice, st.staff, st.promos = Config.Pricing.statePrice, false, nil, 0, {}, {}
    end)
    if not got then return reply(src, PxLang('err_station_busy')) end
    Stations.refreshFlags(st)
    TriggerEvent(Config.Names.ownerEvent, st.id, nil)
    Stations.changed(st)
    reply(src, PxLang('admin_reset_done', { station = st.id }))
end)

-- the pumps of the station you stand in, as a list to paste into Config.Stations
adminCommand(cmds.pumps, function(src)
    if src == 0 then return end
    Rpc.push(src, 'admin:pumps', {})
end)

adminCommand(cmds.setStock, function(src, args)
    local st = Stations.get(args[1])
    local liters = PxLogic.number(args[2])
    if not st or not liters or liters < 0 then return reply(src, PxLang('admin_setstock_usage', { cmd = cmds.setStock })) end

    liters = PxLogic.liters(math.min(liters, Stations.capacity(st)))
    -- keep the average cost, or use the wholesale price when the tank was empty
    local avg = PxLogic.avgCost(st.stock, st.costTotal)
    if avg <= 0 then avg = Config.Supply.wholesalePrice end
    local cost = st.owner and PxLogic.cents(liters * avg) or 0

    MySQL.update.await('UPDATE pixel_fuelco_stations SET stock_liters = ?, stock_cost_total = ? WHERE id = ?', { liters, cost, st.id })
    st.stock, st.costTotal = liters, cost
    if st.owner then Stations.log(st, 'admin_stock', { liters = liters, note = src == 0 and 'console' or GetPlayerName(src) }) end
    Stations.changed(st)
    reply(src, describe(st))
end)

-- /fuelco_upgrades [station]                 list levels
-- /fuelco_upgrades [station] [track] [level]  set one
-- /fuelco_upgrades [station] reset            clear all
adminCommand(cmds.upgrades, function(src, args)
    local st = Stations.get(args[1])
    if not st or not st.owner then return reply(src, PxLang('admin_upgrades_usage', { cmd = cmds.upgrades })) end

    if args[2] == 'reset' then
        Upgrades.reset(st)
        Stations.log(st, 'admin_upgrade', { note = 'reset' })
    elseif args[2] then
        local def, level = Config.Upgrades[args[2]], tonumber(args[3])
        if not def or not level or level < 0 or level > #def.levels then return reply(src, PxLang('admin_upgrades_usage', { cmd = cmds.upgrades })) end
        Upgrades.set(st, args[2], math.floor(level))
        Stations.log(st, 'admin_upgrade', { note = ('%s %d'):format(args[2], level) })
    end

    local parts = {}
    for _, track in ipairs(Config.UpgradeOrder) do
        parts[#parts + 1] = ('%s %d/%d'):format(track, PxUpgrades.level(st.upgrades, track), #Config.Upgrades[track].levels)
    end
    Stations.changed(st)
    reply(src, st.id .. ': ' .. table.concat(parts, ', '))
end)

-- /setfuel [level] for your own vehicle, or /setfuel [player id] [level]
adminCommand(cmds.setFuel, function(src, args)
    local target, level = src, tonumber(args[1])
    if args[2] then target, level = tonumber(args[1]), tonumber(args[2]) end
    if not target or target == 0 or not level or not Bridge.online(target) then
        return reply(src, PxLang('admin_setfuel_usage', { cmd = cmds.setFuel }))
    end

    local vehicle = GetVehiclePedIsIn(GetPlayerPed(target), false)
    if not vehicle or vehicle == 0 then return reply(src, PxLang('admin_setfuel_novehicle')) end

    local set = Fuel.set(vehicle, level)
    reply(src, PxLang('admin_setfuel_done', { level = ('%.1f'):format(set or 0), id = target }))
end)

adminCommand(cmds.position, function(src)
    if src == 0 then return end
    Rpc.push(src, 'admin:position', {})
end)

local function publicStation(st)
    return {
        id = st.id,
        label = st.cfg.label,
        brand = st.cfg.brand,
        owner = st.owner,
        ownerName = st.ownerName,
        stock = st.unlimited and -1 or st.stock,
        capacity = st.cfg.capacity,
        price = Stations.basePrice(st),
        balance = st.balance,
        forSale = st.forSale,
        salePrice = st.salePrice,
    }
end

exports('GetStation', function(id)
    local st = Stations.get(id)
    return st and publicStation(st) or nil
end)

exports('GetStations', function()
    local out = {}
    for _, st in ipairs(Stations.list) do out[#out + 1] = publicStation(st) end
    return out
end)

-- final price per litre with any live promotion, then the base price and the promotion name
exports('GetPriceForStation', function(id)
    local st = Stations.get(id)
    if not st then return nil end
    local base = Stations.basePrice(st)
    local promo, final = PxLogic.pickPromo(Stations.livePromos(st), base, os.time(), Config.Promos.overlap, Fill.engine.promoPending, Config.Promos.minPrice)
    return final, base, promo and promo.name or nil
end)

exports('GetPlayerRole', function(src, id)
    local st = Stations.get(id)
    if not st then return nil end
    return Stations.role(st, Bridge.citizenid(src))
end)

exports('IsFilling', function(src)
    return Fill.engine:sessionOf(src) ~= nil
end)
