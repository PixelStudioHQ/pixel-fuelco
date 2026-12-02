-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- The office and the management tablet. Every action re-checks the role on the server.

-- the station's money and ownership lock, shared with every balance write (see Stations.lock)
local ownerLock = Stations.lock
local buyerLock = PxLogic.newLock(Wait)
-- staff and promotion changes, one at a time per station, so two at once can't both pass a limit
local staffLock = PxLogic.newLock(Wait)
-- the last time each player was told they were hired, so hiring can't be used to spam someone
local hireNotified = {}
local own = Config.Ownership

local PERMS = { 'setPrice', 'orderStock', 'deliver', 'managePromos', 'upgrade', 'withdraw', 'deposit', 'manageStaff', 'viewReports', 'transfer', 'sell' }

local function now() return os.time() end

local function permsOf(role)
    local out = {}
    for _, perm in ipairs(PERMS) do out[perm] = PxLogic.hasPerm(role, perm) end
    return out
end

local function startStockCost(cfg)
    if not own.startStockAtCost then return 0 end
    return PxLogic.cents(cfg.startStock * Config.Supply.wholesalePrice)
end

local function stopAllPromos(st)
    MySQL.update.await('UPDATE pixel_fuelco_promos SET status = ? WHERE station_id = ? AND status = ?', { 'stopped', st.id, 'active' })
    st.promos = {}
end

local function wipeStaff(st)
    MySQL.update.await('DELETE FROM pixel_fuelco_staff WHERE station_id = ?', { st.id })
    st.staff = {}
end

local function ownerChanged(st)
    Stations.refreshFlags(st)
    TriggerEvent(Config.Names.ownerEvent, st.id, st.owner)
    Stations.changed(st)
end

-- The station safe. It shares the ownership lock, so a sale or a transfer and a withdrawal never overlap.
local safe = Safe.new({
    now = GetGameTimer,
    lock = ownerLock,
    playerMoney = function(src, account) return Bridge.money(src, account) end,
    take = function(src, account, amount) return Bridge.removeMoney(src, account, amount, 'pixel-fuelco-safe-deposit') end,
    give = function(src, account, amount) return Bridge.addMoney(src, account, amount, 'pixel-fuelco-safe-withdraw') end,
    credit = function(st, amount, owner) return Stations.addBalance(st, amount, owner) end,
    debit = function(st, amount, owner) return Stations.takeBalance(st, amount, owner) end,
    log = function(st, kind, data)
        Stations.log(st, kind, data)
        Stations.changed(st)
    end,
})

-- what a player may see and do with the safe, for the office and the tablet
local function safeInfo(src, role, atOffice)
    if not role then return nil end
    local canWithdraw, canDeposit = PxLogic.hasPerm(role, 'withdraw'), PxLogic.hasPerm(role, 'deposit')
    if not canWithdraw and not canDeposit and not PxLogic.hasPerm(role, 'viewReports') then return nil end
    local wallet = {}
    for _, account in ipairs(Config.Safe.accounts) do wallet[account] = Bridge.money(src, account) end
    return {
        canWithdraw = canWithdraw,
        canDeposit = canDeposit,
        -- the tablet shows the money; moving it needs the office when officeOnly is on
        officeOnly = Config.Safe.officeOnly ~= false,
        atOffice = atOffice == true,
        max = Config.Safe.maxPerTransaction,
        accounts = Config.Safe.accounts,
        wallet = wallet,
    }
end

local function safeRequest(src, payload, kind)
    local st, role, citizenid = Stations.access(src, payload.stationId, kind == 'deposit' and 'deposit' or 'withdraw')
    if not st then return Rpc.fail(role) end
    local ctx = {
        station = st, role = role, citizenid = citizenid, name = Bridge.name(src),
        max = Config.Safe.maxPerTransaction, accounts = Config.Safe.accounts,
        officeOnly = Config.Safe.officeOnly ~= false, atOffice = Stations.nearOffice(src, st),
    }
    local data = { amount = payload.amount, account = payload.account }
    if kind == 'deposit' then return safe:deposit(src, ctx, data) end
    return safe:withdraw(src, ctx, data)
end

-- The office: buying a station from the state or from a listing.

local function mayReplace(role)
    for _, allowed in ipairs(Config.Tablet.replacementRoles) do
        if allowed == role then return true end
    end
    return false
end

Rpc.register('office:get', function(src, payload)
    local st = Stations.get(payload.stationId)
    if not st then return Rpc.fail('bad_station') end

    local citizenid = Bridge.citizenid(src)
    local role = Stations.role(st, citizenid)
    local cfg = st.cfg

    local status = 'state'
    if st.owner then status = st.forSale and 'listed' or 'owned' end

    return {
        ok = true,
        station = {
            id = st.id, label = cfg.label, brand = cfg.brand,
            capacity = Stations.capacity(st), startStock = cfg.startStock, statePrice = cfg.price,
            stock = role and st.stock or nil,
        },
        status = status,
        ownerName = st.ownerName,
        role = role,
        perms = role and permsOf(role) or nil,
        safe = safeInfo(src, role, Stations.nearOffice(src, st)),
        stationBalance = role and (PxLogic.hasPerm(role, 'withdraw') or PxLogic.hasPerm(role, 'deposit') or PxLogic.hasPerm(role, 'viewReports')) and st.balance or nil,
        allowSell = own.allowListing or own.allowTransfer or own.stateRefund > 0,
        price = Stations.basePrice(st),
        listPrice = st.forSale and st.salePrice or nil,
        ownedCount = citizenid and #Stations.ownedBy(citizenid) or 0,
        maxPerPlayer = own.maxPerPlayer,
        account = own.purchaseAccount,
        balance = Bridge.money(src, own.purchaseAccount),
        startValue = startStockCost(cfg),
        tablet = role and {
            price = Config.Tablet.replacementPrice,
            account = Config.Tablet.replacementAccount,
            has = Items.hasTablet(src),
            allowed = mayReplace(role),
        } or nil,
    }
end)

Rpc.register('office:buy', function(src, payload)
    local st = Stations.get(payload.stationId)
    if not st then return Rpc.fail('bad_station') end
    if not Stations.nearOffice(src, st) then return Rpc.fail('too_far') end

    local citizenid = Bridge.citizenid(src)
    if not citizenid then return Rpc.fail('no_player') end
    if st.owner == citizenid then return Rpc.fail('already_yours') end

    -- one purchase at a time per buyer, so two stations bought in the same moment can't beat maxPerPlayer
    local buyerKey = 'buyer:' .. citizenid
    if not buyerLock.acquire(buyerKey, 5000, GetGameTimer) then return Rpc.fail('station_busy') end
    if #Stations.ownedBy(citizenid) >= own.maxPerPlayer then
        buyerLock.release(buyerKey)
        return Rpc.fail('max_owned', { max = own.maxPerPlayer })
    end

    -- the in-memory lock stops two buyers on this server, the WHERE in each UPDATE stops everything else
    if not ownerLock.acquire(st.id, 5000, GetGameTimer) then
        buyerLock.release(buyerKey)
        return Rpc.fail('station_busy')
    end

    local ok, result = pcall(function()
        local name = Bridge.name(src)
        local expected = PxLogic.number(payload.expected)

        if not st.owner then
            local price = st.cfg.price
            if expected ~= price then return Rpc.fail('price_changed') end
            if not Bridge.removeMoney(src, own.purchaseAccount, price, 'pixel-fuelco-station') then
                return Rpc.fail('no_money', { amount = price })
            end

            local stockCost = startStockCost(st.cfg)
            local changed = MySQL.update.await([[UPDATE pixel_fuelco_stations SET owner = ?, owner_name = ?, balance = 0,
                stock_liters = ?, stock_cost_total = ?, price = ?, for_sale = 0, sale_price = NULL, paid_price = ?, purchased_at = NOW()
                WHERE id = ? AND owner IS NULL]], {
                citizenid, name, st.cfg.startStock, stockCost, Config.Pricing.statePrice, price, st.id,
            })

            if changed ~= 1 then
                Bridge.addMoney(src, own.purchaseAccount, price, 'pixel-fuelco-station-refund')
                return Rpc.fail('already_owned')
            end

            wipeStaff(st)
            stopAllPromos(st)
            st.owner, st.ownerName, st.balance = citizenid, name, 0
            st.stock, st.costTotal, st.price = st.cfg.startStock, stockCost, Config.Pricing.statePrice
            st.forSale, st.salePrice, st.paidPrice = false, nil, price

            Stations.log(st, 'purchase', { amount = price, liters = st.cfg.startStock, actor = citizenid, actorName = name, note = 'state' })
            ownerChanged(st)
            Items.giveTablet(src, st.id)
            return { ok = true }
        end

        if not st.forSale or not st.salePrice then return Rpc.fail('not_for_sale') end
        local price, seller = st.salePrice, st.owner
        if expected ~= price then return Rpc.fail('price_changed') end
        if not Bridge.removeMoney(src, own.purchaseAccount, price, 'pixel-fuelco-station') then
            return Rpc.fail('no_money', { amount = price })
        end

        -- every balance write waits on the lock we hold, so this is exactly what the seller is owed
        local sellerBalance = Stations.readBalance(st)
        local changed = MySQL.update.await([[UPDATE pixel_fuelco_stations SET owner = ?, owner_name = ?, balance = 0, for_sale = 0,
            sale_price = NULL, paid_price = ?, purchased_at = NOW() WHERE id = ? AND owner = ? AND for_sale = 1 AND sale_price = ? AND balance = ?]], {
            citizenid, name, price, st.id, seller, price, sellerBalance,
        })

        if changed ~= 1 then
            Bridge.addMoney(src, own.purchaseAccount, price, 'pixel-fuelco-station-refund')
            return Rpc.fail('already_owned')
        end

        -- the station goes as it is (stock and fuel on order), the seller gets the price and whatever was in the till
        Stations.log(st, 'sold', { amount = price, actor = citizenid, actorName = name, note = 'listing' })
        wipeStaff(st)
        stopAllPromos(st)
        MySQL.update.await('UPDATE pixel_fuelco_orders SET owner = ? WHERE station_id = ? AND status IN (?, ?, ?)', {
            citizenid, st.id, 'pending', 'awaiting', 'in_transit',
        })
        st.owner, st.ownerName, st.balance = citizenid, name, 0
        st.forSale, st.salePrice, st.paidPrice = false, nil, price

        Db.payout(seller, own.purchaseAccount, PxLogic.money(price + sellerBalance), 'station_sold')
        Stations.log(st, 'purchase', { amount = price, actor = citizenid, actorName = name, note = 'listing' })
        ownerChanged(st)
        Items.giveTablet(src, st.id)
        return { ok = true }
    end)

    ownerLock.release(st.id)
    buyerLock.release(buyerKey)
    if not ok then error(result, 0) end
    return result
end)

-- The tablet. Reads are filtered by role, writes check the permission they need.

-- The sales figures and the 7-day chart change slowly next to how often an open tablet refreshes (after
-- every sale), so each station's are kept for 20 seconds.
local statsCache = {}   -- [stationId|owner|kind] = { at, value }

local function cached(st, kind, fn)
    local key = st.id .. '|' .. tostring(st.owner) .. '|' .. kind
    local hit = statsCache[key]
    local clock = GetGameTimer()
    if hit and clock - hit.at < 20000 then return hit.value end
    local value = fn()
    statsCache[key] = { at = clock, value = value }
    return value
end

local function salesStatsNow(st, extended)
    local ranges = {
        { key = 'today', since = 'CURDATE()' },
        { key = 'week', since = 'CURDATE() - INTERVAL 6 DAY' },
        { key = 'month', since = 'CURDATE() - INTERVAL 29 DAY' },
    }

    local columns = {}
    for _, range in ipairs(ranges) do
        local cond = 'created_at >= ' .. range.since
        columns[#columns + 1] = ('COALESCE(SUM(CASE WHEN %s THEN amount ELSE 0 END), 0) AS %s_rev'):format(cond, range.key)
        columns[#columns + 1] = ('COALESCE(SUM(CASE WHEN %s THEN cogs ELSE 0 END), 0) AS %s_cogs'):format(cond, range.key)
        columns[#columns + 1] = ('COALESCE(SUM(CASE WHEN %s THEN liters ELSE 0 END), 0) AS %s_liters'):format(cond, range.key)
        columns[#columns + 1] = ('COALESCE(SUM(CASE WHEN %s THEN 1 ELSE 0 END), 0) AS %s_count'):format(cond, range.key)
    end
    columns[#columns + 1] = 'COALESCE(SUM(amount), 0) AS all_rev, COALESCE(SUM(cogs), 0) AS all_cogs'
    columns[#columns + 1] = 'COALESCE(SUM(liters), 0) AS all_liters, COUNT(*) AS all_count'

    local row = MySQL.single.await(('SELECT %s FROM pixel_fuelco_transactions WHERE station_id = ? AND owner = ? AND type = ?'):format(
        table.concat(columns, ', ')), { st.id, st.owner, 'sale' }) or {}

    local out = {}
    -- 30 day and all time figures come with the analytics upgrade
    local keys = extended and { 'today', 'week', 'month', 'all' } or { 'today', 'week' }
    for _, key in ipairs(keys) do
        local revenue = PxLogic.cents(tonumber(row[key .. '_rev']) or 0)
        local cogs = PxLogic.cents(tonumber(row[key .. '_cogs']) or 0)
        out[key] = {
            revenue = revenue,
            cogs = cogs,
            profit = PxLogic.cents(revenue - cogs),
            liters = PxLogic.liters(tonumber(row[key .. '_liters']) or 0),
            count = tonumber(row[key .. '_count']) or 0,
        }
    end
    return out
end

local function salesStats(st, extended)
    return cached(st, extended and 'stats+' or 'stats', function() return salesStatsNow(st, extended) end)
end

local function dailySeriesNow(st)
    local today = MySQL.scalar.await("SELECT DATE_FORMAT(CURDATE(), '%Y-%m-%d')")
    local rows = MySQL.query.await([[SELECT DATE_FORMAT(created_at, '%Y-%m-%d') AS d, SUM(amount) AS rev, SUM(cogs) AS cogs
        FROM pixel_fuelco_transactions WHERE station_id = ? AND owner = ? AND type = ? AND created_at >= CURDATE() - INTERVAL 6 DAY
        GROUP BY d]], { st.id, st.owner, 'sale' }) or {}

    local byDay = {}
    for _, row in ipairs(rows) do byDay[row.d] = row end

    local y, m, d = tostring(today or ''):match('^(%d+)-(%d+)-(%d+)$')
    if not y then return {} end
    local noon = os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 })

    local series = {}
    for back = 6, 0, -1 do
        local key = os.date('%Y-%m-%d', noon - back * 86400)
        local row = byDay[key]
        local revenue = row and PxLogic.cents(tonumber(row.rev) or 0) or 0
        local cogs = row and PxLogic.cents(tonumber(row.cogs) or 0) or 0
        series[#series + 1] = { day = key, revenue = revenue, profit = PxLogic.cents(revenue - cogs) }
    end
    return series
end

local function dailySeries(st)
    return cached(st, 'series', function() return dailySeriesNow(st) end)
end

local function activity(st, rows)
    local rows = MySQL.query.await([[SELECT type, amount, liters, cogs, actor_name, note, UNIX_TIMESTAMP(created_at) AS at
        FROM pixel_fuelco_transactions WHERE station_id = ? AND owner = ? ORDER BY id DESC LIMIT ?]], {
        st.id, st.owner, rows,
    }) or {}
    local out = {}
    for _, row in ipairs(rows) do
        out[#out + 1] = {
            type = row.type, amount = tonumber(row.amount) or 0, liters = tonumber(row.liters) or 0,
            cogs = tonumber(row.cogs) or 0, actor = row.actor_name, note = row.note, at = tonumber(row.at) or 0,
        }
    end
    return out
end

local function promoList(st)
    local rows = MySQL.query.await([[SELECT * FROM pixel_fuelco_promos WHERE station_id = ? AND owner = ?
        ORDER BY id DESC LIMIT 20]], { st.id, st.owner }) or {}
    local at = now()
    local out = {}
    for _, row in ipairs(rows) do
        local promo = Stations.promoFromRow(row)
        local state = promo.status
        if state == 'active' then
            if promo.maxUses and promo.uses >= promo.maxUses then state = 'used_up'
            elseif at >= promo.endsAt then state = 'ended'
            elseif at < promo.startsAt then state = 'scheduled'
            else state = 'live' end
        end
        promo.state = state
        promo.price = PxLogic.promoPrice(promo, st.price, Config.Promos.minPrice)
        out[#out + 1] = promo
    end
    return out
end

local function staffList(st)
    local out = { { citizenid = st.owner, name = st.ownerName, role = 'owner' } }
    for citizenid, member in pairs(st.staff) do
        out[#out + 1] = { citizenid = citizenid, name = member.name, role = member.role, online = Bridge.sourceOf(citizenid) ~= nil }
    end
    table.sort(out, function(a, b)
        local ra, rb = PxLogic.roleRank(a.role), PxLogic.roleRank(b.role)
        if ra ~= rb then return ra > rb end
        return (a.name or '') < (b.name or '')
    end)
    out[1].online = Bridge.sourceOf(st.owner) ~= nil
    return out
end

-- fills running right now at this station, for the tablet's process diagram
local function forecourt(stationId)
    local active, liters = 0, 0
    for _, session in pairs(Fill.engine:active()) do
        if session.stationId == stationId then
            active = active + 1
            liters = liters + (session.reserved or 0)
        end
    end
    return { active = active, reserved = PxLogic.liters(liters) }
end

local function myStations(citizenid)
    local out = {}
    for _, st in ipairs(Stations.list) do
        local role = Stations.role(st, citizenid)
        if role and st.owner then out[#out + 1] = { id = st.id, label = st.cfg.label, brand = st.cfg.brand, role = role } end
    end
    return out
end

Rpc.register('tablet:list', function(src)
    local citizenid = Bridge.citizenid(src)
    if not citizenid then return Rpc.fail('no_player') end

    local stations = myStations(citizenid)
    if not Items.mayManage(src) then
        -- without the tablet, only the office you stand in
        local here = {}
        for _, entry in ipairs(stations) do
            if Stations.nearOffice(src, Stations.get(entry.id)) then here[#here + 1] = entry end
        end
        if #here == 0 then return Rpc.fail('no_tablet') end
        stations = here
    end
    return { ok = true, stations = stations }
end)

Rpc.register('tablet:get', function(src, payload)
    local st, role, citizenid = Stations.access(src, payload.stationId)
    if not st then return Rpc.fail(role) end

    Stations.watch(src, st.id)
    local perms = permsOf(role)
    local effects = Upgrades.effects(st)
    local base = st.price
    local promo, final = PxLogic.pickPromo(st.promos, base, now(), Config.Promos.overlap, Fill.engine.promoPending, Config.Promos.minPrice)
    local seeMoney = perms.viewReports or perms.withdraw

    return {
        ok = true,
        serverTime = now(),
        role = role,
        perms = perms,
        me = citizenid,
        station = { id = st.id, label = st.cfg.label, brand = st.cfg.brand, capacity = Stations.capacity(st), ownerName = st.ownerName },
        stock = st.stock,
        pending = Supply.pendingLiters(st.id),
        avgCost = PxLogic.cents(PxLogic.avgCost(st.stock, st.costTotal)),
        price = base,
        livePrice = final,
        livePromo = promo and promo.name or nil,
        balance = (seeMoney or perms.deposit) and st.balance or nil,
        stats = perms.viewReports and salesStats(st, effects.extendedReports) or nil,
        series = perms.viewReports and dailySeries(st) or nil,
        activity = perms.viewReports and activity(st, effects.extendedReports and Config.Tablet.activityRows or 8) or nil,
        extendedReports = effects.extendedReports,
        forecourt = forecourt(st.id),
        safe = safeInfo(src, role, Stations.nearOffice(src, st)),
        lowAlarm = Config.Tablet.lowAlarm,
        upgrades = Upgrades.list(st),
        orders = Supply.forStation(st.id),
        promos = promoList(st),
        staff = staffList(st),
        listing = { forSale = st.forSale, price = st.salePrice },
        stateRefund = PxLogic.money(st.cfg.price * own.stateRefund),
        myStations = myStations(citizenid),
        limits = {
            minPrice = Config.Pricing.minPrice,
            maxPrice = Config.Pricing.maxPrice,
            promoMinPrice = Config.Promos.minPrice,
            promoMaxPercent = Config.Promos.maxPercent,
            promoMaxHours = Config.Promos.maxDurationHours,
            promoOverlap = Config.Promos.overlap,
            promoNameMax = Config.Promos.nameMaxLength,
            maxStaff = Config.MaxStaff + effects.staffSlots,
            promoSlots = Config.Promos.maxPerStation + effects.promoSlots,
            scheduledPromos = effects.scheduledPromos,
            listingMin = own.listingMin,
            listingMax = own.listingMax,
            allowListing = own.allowListing,
            allowTransfer = own.allowTransfer,
            allowStateSale = own.stateRefund > 0,
        },
        supply = (function()
            local modes = Supply.orders:modes()
            local wholesale = PxUpgrades.wholesale(Config.Supply.wholesalePrice, st.upgrades)
            local d = Config.Supply.tanker.depot
            return {
                direct = modes.direct and {
                    perLiter = PxLogic.cents(wholesale + (Config.Supply.direct.surchargePerLiter or 0)),
                    minutes = math.ceil(Config.Supply.direct.delayMinutes * effects.deliveryMult),
                } or nil,
                tanker = modes.tanker and {
                    perLiter = wholesale,
                    maxLoad = Config.Supply.tanker.maxLoad,
                    driverPay = PxLogic.money(Config.Supply.tanker.driverPay * effects.driverPayMult),
                    timeoutMinutes = Config.Supply.tanker.timeoutMinutes,
                    depot = { x = d.x, y = d.y, z = d.z },
                } or nil,
                minOrder = Config.Supply.minOrder,
                maxOrder = Config.Supply.maxOrder,
                refundOnCancel = Config.Supply.tanker.refundOnCancel,
                directSurcharge = Config.Supply.direct.surchargePerLiter or 0,
                onMission = Supply.byDriver[src],
                unload = Supply.unloadSpot(st),
            }
        end)(),
        roles = Config.Roles.order,
        roleMatrix = { manager = permsOf('manager'), employee = permsOf('employee') },
    }
end)

Rpc.register('tablet:close', function(src)
    Stations.watch(src, nil)
    return { ok = true }
end)

Rpc.register('price:set', function(src, payload)
    local st, role, citizenid = Stations.access(src, payload.stationId, 'setPrice')
    if not st then return Rpc.fail(role) end

    local price = PxLogic.validPrice(payload.price)
    if not price then return Rpc.fail('price_out_of_range', { min = Config.Pricing.minPrice, max = Config.Pricing.maxPrice }) end
    if price == st.price then return { ok = true } end

    local old = st.price
    MySQL.update.await('UPDATE pixel_fuelco_stations SET price = ? WHERE id = ? AND owner = ?', { price, st.id, st.owner })
    st.price = price
    Stations.log(st, 'price', { actor = citizenid, actorName = Bridge.name(src), note = ('%.2f → %.2f'):format(old, price) })
    Stations.changed(st)
    return { ok = true }
end)

Rpc.register('balance:withdraw', function(src, payload)
    return safeRequest(src, payload, 'withdraw')
end)

Rpc.register('safe:deposit', function(src, payload)
    return safeRequest(src, payload, 'deposit')
end)

Rpc.register('order:create', function(src, payload)
    local st, role, citizenid = Stations.access(src, payload.stationId, 'orderStock')
    if not st then return Rpc.fail(role) end
    local mode = payload.mode == 'tanker' and 'tanker' or 'direct'
    return Supply.create(src, st, citizenid, payload.liters, mode)
end)

Rpc.register('order:direct', function(src, payload)
    local st, role = Stations.access(src, payload.stationId, 'orderStock')
    if not st then return Rpc.fail(role) end
    return Supply.switchToDirect(st, payload.orderId)
end)

Rpc.register('order:cancel', function(src, payload)
    local st, role, citizenid = Stations.access(src, payload.stationId, 'orderStock')
    if not st then return Rpc.fail(role) end
    return Supply.cancel(src, st, citizenid, payload.orderId)
end)

Rpc.register('order:accept', function(src, payload)
    local st, role, citizenid = Stations.access(src, payload.stationId, 'deliver')
    if not st then return Rpc.fail(role) end
    return Supply.accept(src, st, citizenid, payload.orderId)
end)

local function promoContext(st)
    local effects = Upgrades.effects(st)
    local rules = {}
    for k, v in pairs(Config.Promos) do rules[k] = v end
    rules.maxPerStation = Config.Promos.maxPerStation + effects.promoSlots
    return {
        base = st.price,
        avgCost = PxLogic.avgCost(st.stock, st.costTotal),
        now = now(),
        existing = st.promos,
        rules = rules,
        allowScheduled = effects.scheduledPromos,
    }
end

Rpc.register('promo:preview', function(src, payload)
    local st, role = Stations.access(src, payload.stationId, 'managePromos')
    if not st then return Rpc.fail(role) end

    local ok, promoOrErr, preview = PxLogic.validatePromo(type(payload.promo) == 'table' and payload.promo or {}, promoContext(st))
    if not ok then return Rpc.fail(promoOrErr, preview) end
    return { ok = true, promo = promoOrErr, preview = preview }
end)

Rpc.register('promo:create', function(src, payload)
    local st, role, citizenid = Stations.access(src, payload.stationId, 'managePromos')
    if not st then return Rpc.fail(role) end

    if not staffLock.acquire('promo:' .. st.id, 5000, GetGameTimer) then return Rpc.fail('station_busy') end
    local done, result = pcall(function()
        local ok, promo = PxLogic.validatePromo(type(payload.promo) == 'table' and payload.promo or {}, promoContext(st))
        if not ok then return Rpc.fail(promo) end

        promo.createdAt = now()
        promo.id = MySQL.insert.await([[INSERT INTO pixel_fuelco_promos
            (station_id, owner, name, kind, value, starts_at, ends_at, max_uses, created_by, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)]], {
            st.id, st.owner, promo.name, promo.kind, promo.value, promo.startsAt, promo.endsAt, promo.maxUses, citizenid, promo.createdAt,
        })
        if not promo.id then return Rpc.fail('internal') end

        st.promos[#st.promos + 1] = promo
        Stations.log(st, 'promo', { actor = citizenid, actorName = Bridge.name(src), note = promo.name })
        Stations.changed(st)
        return { ok = true, id = promo.id }
    end)
    staffLock.release('promo:' .. st.id)
    if not done then error(result, 0) end
    return result
end)

Rpc.register('promo:stop', function(src, payload)
    local st, role, citizenid = Stations.access(src, payload.stationId, 'managePromos')
    if not st then return Rpc.fail(role) end

    local id = tonumber(payload.promoId)
    local changed = MySQL.update.await('UPDATE pixel_fuelco_promos SET status = ? WHERE id = ? AND station_id = ? AND status = ?', {
        'stopped', id, st.id, 'active',
    })
    if changed ~= 1 then return Rpc.fail('promo_not_found') end

    for index, promo in ipairs(st.promos) do
        if promo.id == id then
            table.remove(st.promos, index)
            Stations.log(st, 'promo_stop', { actor = citizenid, actorName = Bridge.name(src), note = promo.name })
            break
        end
    end
    Stations.changed(st)
    return { ok = true }
end)

local function onlineTarget(targetId)
    targetId = tonumber(targetId)
    if not targetId or not Bridge.online(targetId) then return nil end
    local citizenid = Bridge.citizenid(targetId)
    if not citizenid then return nil end
    return targetId, citizenid
end

-- Hiring and handing a station over: the other player stands next to you and accepts on their own screen.
local offers = Offers.new({ now = GetGameTimer })

local function closeTo(src, target)
    local a, b = Stations.playerCoords(src), Stations.playerCoords(target)
    return a ~= nil and b ~= nil and #(a - b) <= (own.handoverDistance or 5.0)
end

local function offer(kind, st, src, citizenid, target, targetCid, extra)
    if not closeTo(src, target) then return Rpc.fail('player_not_near') end
    local data = { stationId = st.id, actorCid = citizenid, actorName = Bridge.name(src), targetCid = targetCid }
    for k, v in pairs(extra or {}) do data[k] = v end
    local o, err = offers:create(kind, src, target, data)
    if not o then return Rpc.fail(err) end
    Rpc.push(target, 'offer', {
        id = o.id, kind = kind, station = st.cfg.label, from = data.actorName,
        role = extra and extra.role and PxLang('role_' .. extra.role) or nil,
    })
    return { ok = true, offered = true, name = Bridge.name(target) }
end

-- the players within reach of you, by character name, for the tablet's pickers
Rpc.register('players:nearby', function(src, payload)
    local st = Stations.access(src, payload.stationId)
    if not st then return Rpc.fail('no_access') end
    local mine = Stations.playerCoords(src)
    local out = {}
    for _, id in ipairs(GetPlayers()) do
        local other = tonumber(id)
        if other ~= src then
            local coords = Stations.playerCoords(other)
            if mine and coords and #(mine - coords) <= (own.handoverDistance or 5.0) and Bridge.citizenid(other) then
                out[#out + 1] = { id = other, name = Bridge.name(other) }
            end
        end
    end
    return { ok = true, players = out }
end)

local function hireNow(o, target)
    local d = o.data
    local st = Stations.get(d.stationId)
    if not st or not st.owner then return Rpc.fail('bad_station') end
    -- whoever made the offer must still be allowed to hire for this role
    local role = Stations.role(st, d.actorCid)
    if not PxLogic.canManageStaff(role, nil, d.role) then return Rpc.fail('no_permission') end

    if not staffLock.acquire('staff:' .. st.id, 5000, GetGameTimer) then return Rpc.fail('station_busy') end
    local done, result = pcall(function()
        if d.targetCid == st.owner or st.staff[d.targetCid] then return Rpc.fail('staff_exists') end
        local count = 0
        for _ in pairs(st.staff) do count = count + 1 end
        if count >= Config.MaxStaff + Upgrades.effects(st).staffSlots then return Rpc.fail('staff_full') end

        local name = Bridge.name(target)
        MySQL.insert.await('INSERT INTO pixel_fuelco_staff (station_id, citizenid, name, role, added_by) VALUES (?, ?, ?, ?, ?)', {
            st.id, d.targetCid, name, d.role, d.actorCid,
        })
        st.staff[d.targetCid] = { role = d.role, name = name }
        Bridge.notify(target, PxLang('staff_hired_you', { station = st.cfg.label, role = PxLang('role_' .. d.role) }), 'success')
        Stations.log(st, 'staff', { actor = d.actorCid, actorName = d.actorName, note = ('+ %s (%s)'):format(name, d.role) })
        Stations.changed(st)
        return { ok = true }
    end)
    staffLock.release('staff:' .. st.id)
    if not done then error(result, 0) end
    return result
end

Rpc.register('staff:hire', function(src, payload)
    local st, role, citizenid = Stations.access(src, payload.stationId, 'manageStaff')
    if not st then return Rpc.fail(role) end

    local newRole = payload.role
    if not PxLogic.canManageStaff(role, nil, newRole) then return Rpc.fail('no_permission') end

    local target, targetCid = onlineTarget(payload.targetId)
    if not target then return Rpc.fail('player_offline') end
    if targetCid == st.owner or st.staff[targetCid] then return Rpc.fail('staff_exists') end
    local count = 0
    for _ in pairs(st.staff) do count = count + 1 end
    if count >= Config.MaxStaff + Upgrades.effects(st).staffSlots then return Rpc.fail('staff_full') end

    -- asked at most once a minute, so offers can't be used to spam someone
    local at = GetGameTimer()
    if hireNotified[targetCid] and at - hireNotified[targetCid] < 60000 then return Rpc.fail('offer_pending') end
    local result = offer('hire', st, src, citizenid, target, targetCid, { role = newRole })
    if result.ok then hireNotified[targetCid] = at end
    return result
end)

Rpc.register('staff:role', function(src, payload)
    local st, role, citizenid = Stations.access(src, payload.stationId, 'manageStaff')
    if not st then return Rpc.fail(role) end

    local member = st.staff[payload.citizenid]
    if not member then return Rpc.fail('staff_not_found') end
    if not PxLogic.canManageStaff(role, member.role, payload.role) then return Rpc.fail('no_permission') end

    MySQL.update.await('UPDATE pixel_fuelco_staff SET role = ? WHERE station_id = ? AND citizenid = ?', { payload.role, st.id, payload.citizenid })
    member.role = payload.role
    Stations.log(st, 'staff', { actor = citizenid, actorName = Bridge.name(src), note = ('%s → %s'):format(member.name, payload.role) })
    Stations.changed(st)
    return { ok = true }
end)

Rpc.register('staff:fire', function(src, payload)
    local st, role, citizenid = Stations.access(src, payload.stationId)
    if not st then return Rpc.fail(role) end

    local member = st.staff[payload.citizenid]
    if not member then return Rpc.fail('staff_not_found') end

    -- anyone may quit, removing others needs the permission and a higher role
    local quitting = payload.citizenid == citizenid
    if not quitting and not PxLogic.canManageStaff(role, member.role) then return Rpc.fail('no_permission') end

    MySQL.update.await('DELETE FROM pixel_fuelco_staff WHERE station_id = ? AND citizenid = ?', { st.id, payload.citizenid })
    st.staff[payload.citizenid] = nil

    local target = Bridge.sourceOf(payload.citizenid)
    local at = GetGameTimer()
    if target and not quitting and (not hireNotified[payload.citizenid] or at - hireNotified[payload.citizenid] > 60000) then
        hireNotified[payload.citizenid] = at
        Bridge.notify(target, PxLang('staff_removed_you', { station = st.cfg.label }), 'error')
    end
    Stations.log(st, 'staff', { actor = citizenid, actorName = Bridge.name(src), note = ('- %s'):format(member.name) })
    Stations.changed(st)
    return { ok = true, left = quitting }
end)

local function transferNow(o, target)
    local d = o.data
    local st = Stations.get(d.stationId)
    if not st or st.owner ~= d.actorCid then return Rpc.fail('station_busy') end
    if #Stations.ownedBy(d.targetCid) >= own.maxPerPlayer then return Rpc.fail('target_max_owned') end

    if not ownerLock.acquire(st.id, 5000, GetGameTimer) then return Rpc.fail('station_busy') end
    local name = Bridge.name(target)
    local citizenid = d.actorCid

    local ok, changed = pcall(function()
        local changed = MySQL.update.await('UPDATE pixel_fuelco_stations SET owner = ?, owner_name = ?, for_sale = 0, sale_price = NULL WHERE id = ? AND owner = ?', {
            d.targetCid, name, st.id, citizenid,
        })
        if changed ~= 1 then return changed end

        -- logged once for each owner, so both see it in their history (announced once, with the second line)
        Stations.log(st, 'transfer', { actor = citizenid, actorName = d.actorName, note = name, quiet = true })
        MySQL.update.await('DELETE FROM pixel_fuelco_staff WHERE station_id = ? AND citizenid = ?', { st.id, d.targetCid })
        MySQL.update.await('UPDATE pixel_fuelco_promos SET owner = ? WHERE station_id = ? AND status = ?', { d.targetCid, st.id, 'active' })
        MySQL.update.await('UPDATE pixel_fuelco_orders SET owner = ? WHERE station_id = ? AND status IN (?, ?, ?)', {
            d.targetCid, st.id, 'pending', 'awaiting', 'in_transit',
        })
        st.staff[d.targetCid] = nil
        st.owner, st.ownerName, st.forSale, st.salePrice = d.targetCid, name, false, nil
        Stations.log(st, 'transfer', { actor = citizenid, actorName = d.actorName, note = name })
        return changed
    end)
    ownerLock.release(st.id)

    if not ok then error(changed, 0) end
    if changed ~= 1 then return Rpc.fail('station_busy') end
    Bridge.notify(target, PxLang('owner_received', { station = st.cfg.label }), 'success')
    local fromSrc = Bridge.sourceOf(citizenid)
    if fromSrc then Bridge.notify(fromSrc, PxLang('owner_transferred_to', { station = st.cfg.label, name = name }), 'success') end
    ownerChanged(st)
    Items.giveTablet(target, st.id)
    return { ok = true }
end

Rpc.register('owner:transfer', function(src, payload)
    if not own.allowTransfer then return Rpc.fail('no_permission') end
    local st, role, citizenid = Stations.access(src, payload.stationId, 'transfer')
    if not st then return Rpc.fail(role) end
    if role ~= 'owner' then return Rpc.fail('no_permission') end

    local target, targetCid = onlineTarget(payload.targetId)
    if not target or target == src then return Rpc.fail('player_offline') end
    if #Stations.ownedBy(targetCid) >= own.maxPerPlayer then return Rpc.fail('target_max_owned') end
    return offer('transfer', st, src, citizenid, target, targetCid)
end)

-- the person asked says yes or no
Rpc.register('offer:answer', function(src, payload)
    local o, err = offers:answer(payload.id, src)
    if not o then return Rpc.fail(err) end
    if payload.accept ~= true then
        if Bridge.online(o.from) then Bridge.notify(o.from, PxLang('offer_declined', { name = Bridge.name(src) }), 'error') end
        return { ok = true, declined = true }
    end
    if o.kind == 'hire' then return hireNow(o, src) end
    if o.kind == 'transfer' then return transferNow(o, src) end
    return Rpc.fail('offer_gone')
end)

AddEventHandler('playerDropped', function()
    offers:drop(source)
end)

Rpc.register('owner:sellState', function(src, payload)
    if own.stateRefund <= 0 then return Rpc.fail('no_permission') end
    local st, role, citizenid = Stations.access(src, payload.stationId, 'sell')
    if not st then return Rpc.fail(role) end
    if role ~= 'owner' then return Rpc.fail('no_permission') end

    if not ownerLock.acquire(st.id, 5000, GetGameTimer) then return Rpc.fail('station_busy') end

    local ok, result = pcall(function()
        Supply.closeStation(st)

        local refund = PxLogic.money(st.cfg.price * own.stateRefund)
        local balance = Stations.readBalance(st)
        local stateStock = math.max(Config.Pricing.stateStock, 0)

        local changed = MySQL.update.await([[UPDATE pixel_fuelco_stations SET owner = NULL, owner_name = NULL, balance = 0,
            stock_liters = ?, stock_cost_total = 0, price = ?, for_sale = 0, sale_price = NULL, paid_price = 0, purchased_at = NULL
            WHERE id = ? AND owner = ? AND balance = ?]], { stateStock, Config.Pricing.statePrice, st.id, citizenid, balance })
        if changed ~= 1 then return Rpc.fail('station_busy') end

        Stations.log(st, 'sell_state', { amount = refund, actor = citizenid, actorName = Bridge.name(src) })
        wipeStaff(st)
        stopAllPromos(st)
        Upgrades.reset(st)
        st.owner, st.ownerName, st.balance = nil, nil, 0
        st.stock, st.costTotal, st.price = stateStock, 0, Config.Pricing.statePrice
        st.forSale, st.salePrice, st.paidPrice = false, nil, 0

        local total = PxLogic.money(refund + balance)
        if not Bridge.addMoney(src, own.purchaseAccount, total, 'pixel-fuelco-sell') then
            Db.payout(citizenid, own.purchaseAccount, total, 'station_sold')
        end
        ownerChanged(st)
        return { ok = true, amount = total }
    end)

    ownerLock.release(st.id)
    if not ok then error(result, 0) end
    return result
end)

Rpc.register('owner:list', function(src, payload)
    if not own.allowListing then return Rpc.fail('no_permission') end
    local st, role, citizenid = Stations.access(src, payload.stationId, 'sell')
    if not st then return Rpc.fail(role) end
    if role ~= 'owner' then return Rpc.fail('no_permission') end

    local price = PxLogic.money(PxLogic.number(payload.price) or 0)
    if price < own.listingMin or price > own.listingMax then
        return Rpc.fail('listing_out_of_range', { min = own.listingMin, max = own.listingMax })
    end

    MySQL.update.await('UPDATE pixel_fuelco_stations SET for_sale = 1, sale_price = ? WHERE id = ? AND owner = ?', { price, st.id, st.owner })
    st.forSale, st.salePrice = true, price
    Stations.log(st, 'listing', { amount = price, actor = citizenid, actorName = Bridge.name(src) })
    Stations.changed(st)
    return { ok = true }
end)

Rpc.register('owner:unlist', function(src, payload)
    local st, role, citizenid = Stations.access(src, payload.stationId, 'sell')
    if not st then return Rpc.fail(role) end
    if role ~= 'owner' then return Rpc.fail('no_permission') end

    MySQL.update.await('UPDATE pixel_fuelco_stations SET for_sale = 0, sale_price = NULL WHERE id = ? AND owner = ?', { st.id, st.owner })
    st.forSale, st.salePrice = false, nil
    Stations.log(st, 'unlisted', { actor = citizenid, actorName = Bridge.name(src) })
    Stations.changed(st)
    return { ok = true }
end)
