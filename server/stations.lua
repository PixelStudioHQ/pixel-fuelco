-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- Station cache. The database is the record, this is what the server reads between writes.
-- Every write goes to SQL first, with a guard in the WHERE, and only then to the cache.

Stations = { byId = {}, list = {}, viewers = {} }

-- One lock per station for its money and its owner. Every balance write takes it, and so do sales, transfers,
-- the safe and admin resets, so a sale never pays out a balance another payment is still changing.
-- The same thread may take it again (a sale that refunds orders into the balance before paying out).
Stations.lock = PxLogic.newReentrantLock(Wait)

-- run fn holding the station's lock; false, 'station_busy' if it can't be had in time
function Stations.withLock(st, fn)
    return Stations.lock.run(st.id, 8000, GetGameTimer, fn)
end

-- pumps outside every configured station sell at the state price and never run dry
Stations.wild = {
    id = '__state', unlimited = true, staff = {}, promos = {}, upgrades = {}, stock = 0, costTotal = 0, balance = 0,
    cfg = { label = 'Fuel', brand = 'FUEL' },
}

-- the airfield pads: state run, aviation price, never run dry (Config.Aviation)
Stations.aviation = {}
for _, pad in ipairs((Config.Aviation and Config.Aviation.pads) or {}) do
    Stations.aviation[pad.id] = {
        id = '__air_' .. pad.id, aviation = true, unlimited = true, staff = {}, promos = {}, upgrades = {}, stock = 0, costTotal = 0, balance = 0,
        cfg = { label = pad.label, brand = 'FUEL' }, pad = pad,
    }
end

local publishQueued = false
local lastPublished = nil
local dirtyQueued = {}

local function now() return os.time() end

local function applyRow(st, row)
    st.owner = row.owner
    st.ownerName = row.owner_name
    st.balance = tonumber(row.balance) or 0
    st.stock = tonumber(row.stock_liters) or 0
    st.costTotal = tonumber(row.stock_cost_total) or 0
    st.price = tonumber(row.price) or Config.Pricing.statePrice
    st.forSale = row.for_sale == 1 or row.for_sale == true
    st.salePrice = tonumber(row.sale_price)
    st.paidPrice = tonumber(row.paid_price) or 0
end

function Stations.refreshFlags(st)
    st.unlimited = st.owner == nil and Config.Pricing.stateStock < 0
end

function Stations.promoFromRow(row)
    return {
        id = row.id,
        name = row.name,
        kind = row.kind,
        value = tonumber(row.value) or 0,
        startsAt = tonumber(row.starts_at) or 0,
        endsAt = tonumber(row.ends_at) or 0,
        maxUses = tonumber(row.max_uses),
        uses = tonumber(row.uses) or 0,
        status = row.status,
        createdAt = tonumber(row.created_at) or 0,
    }
end

function Stations.load()
    local startStock = math.max(Config.Pricing.stateStock, 0)
    local known = {}

    for _, cfg in ipairs(Config.Stations) do
        if known[cfg.id] then error(('station id %s is used twice in config.lua'):format(cfg.id)) end
        known[cfg.id] = true

        MySQL.insert.await('INSERT IGNORE INTO pixel_fuelco_stations (id, stock_liters, price) VALUES (?, ?, ?)', {
            cfg.id, startStock, Config.Pricing.statePrice,
        })

        local st = { id = cfg.id, cfg = cfg, staff = {}, promos = {}, upgrades = {} }
        Stations.byId[cfg.id] = st
        Stations.list[#Stations.list + 1] = st
    end

    for _, row in ipairs(MySQL.query.await('SELECT * FROM pixel_fuelco_stations') or {}) do
        local st = Stations.byId[row.id]
        if st then applyRow(st, row) end
    end

    for _, row in ipairs(MySQL.query.await('SELECT station_id, citizenid, name, role FROM pixel_fuelco_staff') or {}) do
        local st = Stations.byId[row.station_id]
        if st then st.staff[row.citizenid] = { role = row.role, name = row.name } end
    end

    local promoRows = MySQL.query.await('SELECT * FROM pixel_fuelco_promos WHERE status = ? AND ends_at > ?', { 'active', now() })
    for _, row in ipairs(promoRows or {}) do
        local st = Stations.byId[row.station_id]
        if st and st.owner and row.owner == st.owner then st.promos[#st.promos + 1] = Stations.promoFromRow(row) end
    end

    for _, st in ipairs(Stations.list) do Stations.refreshFlags(st) end
end

function Stations.get(id)
    if type(id) ~= 'string' then return nil end
    return Stations.byId[id]
end

-- the tank grows with the tank upgrade
function Stations.capacity(st)
    return PxUpgrades.capacity(st.cfg.capacity or 0, st.upgrades)
end

function Stations.basePrice(st)
    if st.aviation then return Config.Aviation.price end
    if st.owner then return st.price end
    return Config.Pricing.statePrice
end

function Stations.livePromos(st)
    if not st.owner then return {} end
    return st.promos
end

function Stations.role(st, citizenid)
    if not citizenid then return nil end
    if st.owner == citizenid then return 'owner' end
    local member = st.staff[citizenid]
    return member and member.role or nil
end

function Stations.playerCoords(src)
    local ped = GetPlayerPed(src)
    if not ped or ped == 0 then return nil end
    return GetEntityCoords(ped)
end

function Stations.nearOffice(src, st)
    local coords = Stations.playerCoords(src)
    if not coords then return false end
    local office = st.cfg.office
    return #(coords - vector3(office.x, office.y, office.z)) <= Config.Office.serverDistance
end

function Stations.inZone(src, st, margin)
    local coords = Stations.playerCoords(src)
    if not coords then return false end
    return #(coords - st.cfg.center) <= st.cfg.radius + (margin or 0)
end

-- the role check every management action starts with
function Stations.access(src, stationId, perm)
    local st = Stations.get(stationId)
    if not st then return nil, 'bad_station' end
    if not st.owner then return nil, 'no_access' end

    local citizenid = Bridge.citizenid(src)
    if not citizenid then return nil, 'no_player' end

    local role = Stations.role(st, citizenid)
    if not role then return nil, 'no_access' end
    if perm and not PxLogic.hasPerm(role, perm) then return nil, 'no_permission' end

    -- management needs the tablet in your inventory, or standing at the office computer
    local atOffice = Stations.nearOffice(src, st)
    if not Config.Tablet.remote and not atOffice then return nil, 'too_far' end
    if not atOffice and not Items.mayManage(src) then return nil, 'no_tablet' end

    return st, role, citizenid
end

function Stations.ownedBy(citizenid)
    local out = {}
    for _, st in ipairs(Stations.list) do
        if st.owner == citizenid then out[#out + 1] = st end
    end
    return out
end

function Stations.takeStock(st, liters, cost)
    local changed = MySQL.update.await(
        'UPDATE pixel_fuelco_stations SET stock_liters = stock_liters - ?, stock_cost_total = GREATEST(stock_cost_total - ?, 0) WHERE id = ? AND stock_liters >= ?',
        { liters, cost, st.id, liters })
    if changed ~= 1 then return false end

    st.stock = PxLogic.liters(st.stock - liters + 1e-7)
    st.costTotal = math.max(PxLogic.cents(st.costTotal - cost), 0)
    return true
end

function Stations.addStock(st, liters, cost)
    MySQL.update.await('UPDATE pixel_fuelco_stations SET stock_liters = stock_liters + ?, stock_cost_total = stock_cost_total + ? WHERE id = ?', {
        liters, cost, st.id,
    })
    st.stock = PxLogic.liters(st.stock + liters + 1e-7)
    st.costTotal = PxLogic.cents(st.costTotal + cost)
end

-- The owner the money is for (or from) is required: a write only counts while the station still belongs to them.
function Stations.addBalance(st, amount, owner)
    if amount <= 0 or not owner then return false end
    local done, changed = Stations.withLock(st, function()
        local n = MySQL.update.await('UPDATE pixel_fuelco_stations SET balance = balance + ? WHERE id = ? AND owner = ?', { amount, st.id, owner })
        if n == 1 then st.balance = PxLogic.cents(st.balance + amount) end
        return n
    end)
    return done and changed == 1
end

function Stations.takeBalance(st, amount, owner)
    if amount <= 0 or not owner then return false end
    local done, changed = Stations.withLock(st, function()
        local n = MySQL.update.await('UPDATE pixel_fuelco_stations SET balance = balance - ? WHERE id = ? AND owner = ? AND balance >= ?', {
            amount, st.id, owner, amount,
        })
        if n == 1 then st.balance = PxLogic.cents(st.balance - amount) end
        return n
    end)
    return done and changed == 1
end

-- The balance as the database holds it. Call it holding the station's lock, so it can't move until you're done.
function Stations.readBalance(st)
    local value = tonumber(MySQL.scalar.await('SELECT balance FROM pixel_fuelco_stations WHERE id = ?', { st.id })) or 0
    st.balance = value
    return value
end

function Stations.log(st, kind, data)
    Db.log(st.id, st.owner, kind, data)
end

-- What every client may know about a station: shown on blips, at the office and on the pump.
local function publicState(st, at)
    local base = Stations.basePrice(st)
    local promo, final = PxLogic.pickPromo(Stations.livePromos(st), base, at, Config.Promos.overlap, nil, Config.Promos.minPrice)
    return {
        owned = st.owner ~= nil,
        ownerName = st.ownerName,
        base = base,
        price = final,
        promo = promo and { name = promo.name, kind = promo.kind, value = promo.value, endsAt = promo.endsAt } or nil,
        listed = st.owner ~= nil and st.forSale or false,
        listPrice = st.forSale and st.salePrice or nil,
        lowStock = not st.unlimited and st.stock < 50,
    }
end

function Stations.publishNow()
    local at = now()
    local state = {}
    for _, st in ipairs(Stations.list) do
        -- drop ended promotions from the cache, the database keeps them for history
        local live = {}
        for _, promo in ipairs(st.promos) do
            if promo.status == 'active' and promo.endsAt > at then live[#live + 1] = promo end
        end
        st.promos = live
        state[st.id] = publicState(st, at)
    end

    local encoded = json.encode(state)
    if encoded == lastPublished then return end
    lastPublished = encoded
    GlobalState[Config.Names.stateKey] = state
end

function Stations.publish()
    if publishQueued then return end
    publishQueued = true
    SetTimeout(250, function()
        publishQueued = false
        Stations.publishNow()
    end)
end

-- Tell open tablets to fetch again. Grouped so a busy station doesn't flood them.
function Stations.changed(st)
    Stations.publish()
    if dirtyQueued[st.id] then return end
    dirtyQueued[st.id] = true
    SetTimeout(1200, function()
        dirtyQueued[st.id] = nil
        for src in pairs(Stations.viewers[st.id] or {}) do
            Rpc.push(src, 'tablet:dirty', { stationId = st.id })
        end
    end)
end

function Stations.watch(src, stationId)
    for _, set in pairs(Stations.viewers) do set[src] = nil end
    if stationId then
        Stations.viewers[stationId] = Stations.viewers[stationId] or {}
        Stations.viewers[stationId][src] = true
    end
end

AddEventHandler('playerDropped', function()
    Stations.watch(source, nil)
end)

-- promotions start and end on the clock, so the public prices are checked now and then
CreateThread(function()
    while true do
        Wait(30000)
        if Rpc.ready then Stations.publishNow() end
    end
end)

CreateThread(function()
    if Config.Pricing.stateStock < 0 then return end
    while true do
        Wait(math.max(Config.Pricing.stateRestockMinutes, 1) * 60000)
        if Rpc.ready then
            MySQL.update.await('UPDATE pixel_fuelco_stations SET stock_liters = ?, stock_cost_total = 0 WHERE owner IS NULL', { Config.Pricing.stateStock })
            for _, st in ipairs(Stations.list) do
                if not st.owner then st.stock, st.costTotal = Config.Pricing.stateStock, 0 end
            end
            Stations.publish()
        end
    end
end)
