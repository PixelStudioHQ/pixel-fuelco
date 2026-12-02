-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- One place where FuelCo says what happened. Every station log line, admin command and refused exploit passes
-- through Events.emit: listeners added with the On export hear it, and the Discord log writes it down.

Events = {}

-- listeners run in their own thread, after FuelCo has let go of any lock it held
Hooks = PxHooks.new(function(message) print('[pixel-fuelco] ' .. message) end, function(fn) CreateThread(fn) end)

-- which Discord switch each event falls under
local CATEGORY = {
    purchase = 'purchases', sold = 'purchases', transfer = 'purchases', sell_state = 'purchases', listing = 'purchases', unlisted = 'purchases',
    deposit = 'safe', withdraw = 'safe', tablet = 'safe',
    upgrade = 'upgrades',
    order = 'orders', auto_order = 'orders', auto_order_short = 'orders', delivery = 'orders', driver_pay = 'orders',
    order_cancel = 'orders', order_refund = 'orders', order_failed = 'orders', tanker = 'orders',
    promo = 'promotions', promo_stop = 'promotions', price = 'promotions',
    staff = 'staff',
    admin = 'admin', admin_reset = 'admin', admin_stock = 'admin', admin_upgrade = 'admin',
    exploit = 'exploits', robbery_suspect = 'exploits',
    robbery_start = 'robbery', robbery_done = 'robbery', robbery_failed = 'robbery',
    sale = 'fills',
}

local TITLE = {
    purchase = 'Station bought', sold = 'Station sold', transfer = 'Station transferred', sell_state = 'Station sold to the state',
    listing = 'Station listed for sale', unlisted = 'Listing removed', deposit = 'Safe deposit', withdraw = 'Safe withdrawal',
    tablet = 'Tablet bought', upgrade = 'Upgrade bought', order = 'Fuel ordered', auto_order = 'Fuel ordered (automatic)',
    auto_order_short = 'Automatic order skipped', delivery = 'Fuel delivered', driver_pay = 'Tanker driver paid',
    promo = 'Promotion started', promo_stop = 'Promotion stopped', price = 'Price changed', staff = 'Staff change',
    admin = 'Admin command', admin_reset = 'Station reset by an admin', admin_stock = 'Stock set by an admin',
    admin_upgrade = 'Upgrades set by an admin', exploit = 'Refused as suspicious', robbery_suspect = 'Robbery: suspicious request',
    robbery_start = 'Safe robbery started', robbery_done = 'Safe robbed', robbery_failed = 'Safe robbery failed', sale = 'Fuel sold',
}

local function webhook()
    local fromConvar = GetConvar('pixelfuelco_webhook', '')
    if fromConvar ~= '' then return fromConvar end
    return ConfigServer and ConfigServer.Discord and ConfigServer.Discord.webhook or ''
end

local dcfg = (ConfigServer and ConfigServer.Discord) or {}
local discord = DiscordLog.new({
    now = GetGameTimer,
    encode = json.encode,
    warn = function(message) print('[pixel-fuelco] Discord log: ' .. message) end,
    post = function(url, body, done)
        PerformHttpRequest(url, function(status, _, headers)
            local retry = headers and (headers['retry-after'] or headers['Retry-After'])
            done(status, retry and (tonumber(retry) or 5) * 1000 or nil)
        end, 'POST', body, { ['Content-Type'] = 'application/json' })
    end,
}, {
    url = webhook(),
    username = dcfg.username, avatar = dcfg.avatar,
    perMinute = dcfg.perMinute, maxQueue = dcfg.maxQueue, perCategory = dcfg.perCategory, throttleSeconds = dcfg.throttleSeconds,
    events = dcfg.events or {}, colors = dcfg.colors or {},
})
Events.discord = discord

local function who(data)
    local parts = {}
    if data.actorName then parts[#parts + 1] = data.actorName end
    if data.actor then parts[#parts + 1] = data.actor end
    if data.src then parts[#parts + 1] = 'id ' .. tostring(data.src) end
    return #parts > 0 and table.concat(parts, ' · ') or nil
end

-- the line Discord gets: what, where, who, how much. Never an identifier beyond the character id.
local function line(kind, data)
    local fields = {}
    if data.stationLabel or data.stationId then fields[#fields + 1] = { 'Station', data.stationLabel or data.stationId } end
    local person = who(data)
    if person then fields[#fields + 1] = { 'Player', person } end
    if data.amount and data.amount ~= 0 then fields[#fields + 1] = { 'Amount', Fmt.money(data.amount) } end
    if data.liters and data.liters ~= 0 then fields[#fields + 1] = { 'Litres', Fmt.number(data.liters, 2) } end
    if data.note then fields[#fields + 1] = { 'Note', data.note, inline = false } end
    if data.reason then fields[#fields + 1] = { 'Reason', data.reason, inline = false } end
    return { title = TITLE[kind] or kind, category = CATEGORY[kind] or 'admin', fields = fields }
end

-- kind: a station log type ('deposit', 'purchase') or 'admin' / 'exploit'. data: plain values only.
function Events.emit(kind, data)
    data = data or {}
    Hooks:emit(kind, data)
    Hooks:emit('*', { kind = kind, data = data })
    local entry = line(kind, data)
    entry.throttle = data.throttle
    discord:log(CATEGORY[kind] or 'admin', entry)
end

-- a station's own log line, as Db.log writes it
function Events.station(kind, stationId, owner, data)
    local st = Stations and Stations.get(stationId)
    Events.emit(kind, {
        stationId = stationId, stationLabel = st and st.cfg and st.cfg.label or nil, owner = owner,
        amount = data.amount, liters = data.liters, actor = data.actor, actorName = data.actorName, note = data.note,
        src = data.src, reason = data.reason,
    })
end

-- something a client asked that the server refused as cheating rather than as a mistake
function Events.exploit(src, what, detail)
    Events.emit('exploit', {
        src = src, actor = src and Bridge.citizenid(src) or nil, actorName = src and Bridge.name(src) or nil,
        note = what, reason = detail, throttle = src and ('exploit:' .. tostring(src)) or nil,
    })
end

CreateThread(function()
    while true do
        Wait(2000)
        discord:flush()
    end
end)

-- the extension point
exports('On', function(event, fn) return Hooks:on(event, fn, GetInvokingResource()) end)
exports('OnAsk', function(event, fn) return Hooks:onAsk(event, fn, GetInvokingResource()) end)
exports('Off', function(id) return Hooks:off(id, GetInvokingResource()) end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then Hooks:dropOwner(name) end
end)
