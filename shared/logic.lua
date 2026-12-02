-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- Money, stock and promotion rules. No natives in here.

PxLogic = {}

local EPS = 1e-7

function PxLogic.round(value, decimals)
    local m = 10 ^ (decimals or 0)
    if value >= 0 then
        return math.floor(value * m + 0.5 + EPS) / m
    end
    return -math.floor(-value * m + 0.5 + EPS) / m
end

-- what a player pays or gets back
function PxLogic.money(value)
    return PxLogic.round(value, Config.MoneyDecimals or 0)
end

-- cost accounting keeps cents even when players pay whole dollars
function PxLogic.cents(value)
    return PxLogic.round(value, 2)
end

-- litres always round down, a customer never gets billed for a part they didn't receive
function PxLogic.liters(value)
    if value <= 0 then return 0 end
    return math.floor(value * 100 + EPS) / 100
end

function PxLogic.number(value)
    value = tonumber(value)
    if not value or value ~= value or value == math.huge or value == -math.huge then return nil end
    return value
end

-- An amount for the station safe. Whole money units only (MoneyDecimals), finite, positive and under the cap.
-- A string like "1e9", "0x10" or "  50 " is read the way tonumber reads it; fractions below a cent are refused
-- rather than rounded, so nobody can round their way to free money.
function PxLogic.safeAmount(value, max)
    value = PxLogic.number(value)
    if not value or value <= 0 then return nil, 'bad_amount' end
    local m = 10 ^ (Config.MoneyDecimals or 0)
    if math.abs(value * m - math.floor(value * m + 0.5)) > 1e-6 then return nil, 'bad_amount' end
    value = PxLogic.money(value)
    if value <= 0 then return nil, 'bad_amount' end
    if max and value > max then return nil, 'safe_over_max' end
    return value
end

function PxLogic.avgCost(stock, costTotal)
    if not stock or stock <= 0 then return 0 end
    return (costTotal or 0) / stock
end

-- weighted average: new litres are blended in at what they cost
function PxLogic.addStock(stock, costTotal, liters, unitCost)
    local newStock = PxLogic.liters(stock + liters + EPS)
    local newCost = PxLogic.cents(costTotal + liters * unitCost)
    return newStock, newCost
end

-- the cost that leaves the tank with these litres, at the current average
function PxLogic.takeStock(stock, costTotal, liters)
    if liters <= 0 or stock <= 0 then return 0, stock, costTotal end
    if liters >= stock then return PxLogic.cents(costTotal), 0, 0 end

    local cost = PxLogic.cents(costTotal * (liters / stock))
    return cost, PxLogic.liters(stock - liters + EPS), PxLogic.cents(costTotal - cost)
end

-- available = nil means the station never runs dry
function PxLogic.reservation(requested, available, tankSpace, minLiters)
    local liters = math.max(0, requested or 0)
    liters = math.min(liters, math.max(0, tankSpace or 0))
    if available then liters = math.min(liters, math.max(0, available)) end

    liters = PxLogic.liters(liters)
    if liters < (minLiters or 0) then return 0 end
    return liters
end

function PxLogic.litersForAmount(amount, price)
    if not price or price <= 0 or not amount or amount <= 0 then return 0 end
    return PxLogic.liters(amount / price)
end

function PxLogic.delivered(elapsedMs, flowRate, reserved)
    if elapsedMs <= 0 then return 0 end
    return PxLogic.liters(math.min(reserved, (elapsedMs / 1000) * flowRate))
end

-- How a finished fill is split up. charged and reservedCost were fixed when it started.
function PxLogic.settle(session, delivered)
    delivered = math.max(0, math.min(delivered, session.reserved))

    local total
    if delivered >= session.reserved then
        total = session.charged
    else
        total = math.min(session.charged, PxLogic.money(delivered * session.unitPrice))
        -- fuel went in, so it costs at least the smallest coin: a quick start and stop is never free
        if delivered > 0 and total <= 0 then total = math.min(session.charged, 10 ^ -(Config.MoneyDecimals or 0)) end
    end

    local cogs = 0
    if session.reserved > 0 and (session.reservedCost or 0) > 0 then
        cogs = PxLogic.cents(session.reservedCost * (delivered / session.reserved))
    end

    return {
        delivered = delivered,
        total = total,
        refund = PxLogic.money(session.charged - total),
        cogs = cogs,
        returnLiters = PxLogic.liters(session.reserved - delivered + EPS),
        returnCost = PxLogic.cents((session.reservedCost or 0) - cogs),
    }
end

function PxLogic.validPrice(value)
    value = PxLogic.number(value)
    if not value then return nil end
    value = PxLogic.cents(value)
    if value < Config.Pricing.minPrice or value > Config.Pricing.maxPrice then return nil end
    return value
end

-- Raw promotion price, before any floor. nil when it isn't cheaper than the base price.
function PxLogic.promoRawPrice(promo, base)
    local price
    if promo.kind == 'percent' then
        price = base * (1 - (promo.value or 0) / 100)
    elseif promo.kind == 'fixed' then
        price = promo.value or base
    else
        return nil
    end
    return PxLogic.cents(price)
end

function PxLogic.promoPrice(promo, base, minPrice)
    local price = PxLogic.promoRawPrice(promo, base)
    if not price then return nil end
    -- the base price may have moved since the promo was made, the floor still holds
    price = math.max(price, minPrice or 0)
    if price >= base then return nil end
    return price
end

function PxLogic.isPromoLive(promo, now, pending)
    if promo.status ~= 'active' then return false end
    if now < (promo.startsAt or 0) or now >= (promo.endsAt or 0) then return false end
    if promo.maxUses and promo.maxUses > 0 then
        if (promo.uses or 0) + (pending or 0) >= promo.maxUses then return false end
    end
    return true
end

-- Promotions never stack. 'latest' takes the newest live one, anything else the cheapest.
function PxLogic.pickPromo(promos, base, now, rule, pendingUses, minPrice)
    local best, bestPrice
    pendingUses = pendingUses or {}

    for _, promo in ipairs(promos or {}) do
        if PxLogic.isPromoLive(promo, now, pendingUses[promo.id]) then
            local price = PxLogic.promoPrice(promo, base, minPrice)
            if price then
                local better
                if not best then
                    better = true
                elseif rule == 'latest' then
                    better = (promo.createdAt or promo.id or 0) > (best.createdAt or best.id or 0)
                else
                    better = price < bestPrice
                        or (price == bestPrice and (promo.createdAt or promo.id or 0) > (best.createdAt or best.id or 0))
                end
                if better then best, bestPrice = promo, price end
            end
        end
    end

    return best, bestPrice or base
end

function PxLogic.windowsOverlap(aStart, aEnd, bStart, bEnd)
    return aStart < bEnd and bStart < aEnd
end

-- promos that still count: active and not over yet
function PxLogic.openPromos(promos, now)
    local out = {}
    for _, promo in ipairs(promos or {}) do
        if promo.status == 'active' and (promo.endsAt or 0) > now then out[#out + 1] = promo end
    end
    return out
end

-- Strips markup and control characters, keeps Arabic and other UTF-8 text.
function PxLogic.sanitize(text, maxLen)
    if type(text) ~= 'string' then return '' end
    if not utf8.len(text) then return '' end

    text = text:gsub('%c', ' '):gsub('[<>&"\'`{}\\]', ''):gsub('%s+', ' ')
    text = text:match('^%s*(.-)%s*$') or ''

    maxLen = maxLen or 32
    if (utf8.len(text) or 0) > maxLen then
        text = text:sub(1, utf8.offset(text, maxLen + 1) - 1)
        text = text:match('^(.-)%s*$') or text
    end
    return text
end

-- input: { name, kind, value, startsAt, endsAt, maxUses }
-- ctx:   { base, avgCost, now, existing = { promos }, rules = Config.Promos }
function PxLogic.validatePromo(input, ctx)
    local rules = ctx.rules
    local name = PxLogic.sanitize(input.name, rules.nameMaxLength)
    if (utf8.len(name) or 0) < 2 then return false, 'promo_bad_name' end

    local kind = input.kind
    if kind ~= 'percent' and kind ~= 'fixed' then return false, 'promo_bad_kind' end

    local value = PxLogic.number(input.value)
    if not value or value <= 0 then return false, 'promo_bad_value' end
    if kind == 'percent' then
        value = PxLogic.round(value, 1)
        if value > rules.maxPercent then return false, 'promo_too_much' end
    else
        value = PxLogic.cents(value)
    end

    local startsAt = math.floor(PxLogic.number(input.startsAt) or ctx.now)
    local endsAt = math.floor(PxLogic.number(input.endsAt) or 0)
    -- a start in the past (a slow click, a clock a little off) just means "now"
    if startsAt < ctx.now then startsAt = ctx.now end
    if endsAt <= startsAt then return false, 'promo_bad_time' end
    -- a promotion that starts later needs the marketing upgrade
    if ctx.allowScheduled == false and startsAt > ctx.now + 60 then return false, 'promo_scheduled_locked' end
    -- scheduled at most this far ahead, so a start can't run past what the database column holds
    if startsAt > ctx.now + (rules.maxStartDays or 30) * 86400 then return false, 'promo_too_far' end
    if endsAt - startsAt > rules.maxDurationHours * 3600 then return false, 'promo_too_long' end

    local maxUses = PxLogic.number(input.maxUses)
    if maxUses and maxUses > 0 then
        maxUses = math.floor(maxUses)
        if maxUses > 100000 then return false, 'promo_bad_uses' end
    else
        maxUses = nil
    end

    local promo = { name = name, kind = kind, value = value, startsAt = startsAt, endsAt = endsAt, maxUses = maxUses, status = 'active', uses = 0 }

    local final = PxLogic.promoRawPrice(promo, ctx.base)
    if not final or final >= ctx.base then return false, 'promo_not_lower' end
    if final < rules.minPrice then return false, 'promo_below_min', { final = final, minPrice = rules.minPrice } end

    local avg = ctx.avgCost or 0
    local belowCost = avg > 0 and final < avg
    if belowCost and rules.blockBelowCost then return false, 'promo_below_cost', { final = final, avgCost = avg } end

    local open = PxLogic.openPromos(ctx.existing, ctx.now)
    if #open >= rules.maxPerStation then return false, 'promo_limit' end

    if rules.overlap == 'block' then
        for _, other in ipairs(open) do
            if PxLogic.windowsOverlap(startsAt, endsAt, other.startsAt, other.endsAt) then
                return false, 'promo_overlap', { other = other.name }
            end
        end
    end

    local preview = {
        base = ctx.base,
        final = final,
        discount = PxLogic.cents(ctx.base - final),
        avgCost = PxLogic.cents(avg),
        margin = PxLogic.cents(final - avg),
        marginPct = final > 0 and PxLogic.round((final - avg) / final * 100, 1) or 0,
        baseMargin = PxLogic.cents(ctx.base - avg),
        baseMarginPct = ctx.base > 0 and PxLogic.round((ctx.base - avg) / ctx.base * 100, 1) or 0,
        belowCost = belowCost,
    }

    return true, promo, preview
end

local roleRank = { owner = 3, manager = 2, employee = 1 }

function PxLogic.roleRank(role)
    return roleRank[role] or 0
end

-- Selling, listing and transferring the station stay with the owner whatever the role config says.
local OWNER_ONLY = { transfer = true, sell = true }

function PxLogic.hasPerm(role, perm)
    if role == 'owner' then return true end
    if OWNER_ONLY[perm] then return false end
    local perms = Config.Roles[role]
    return type(perms) == 'table' and perms[perm] == true
end

-- staff can only touch roles below their own, and only hand out roles below their own
function PxLogic.canManageStaff(actorRole, targetRole, newRole)
    if not PxLogic.hasPerm(actorRole, 'manageStaff') then return false end
    local actor = PxLogic.roleRank(actorRole)
    if targetRole and PxLogic.roleRank(targetRole) >= actor then return false end
    if newRole and (PxLogic.roleRank(newRole) == 0 or newRole == 'owner' or PxLogic.roleRank(newRole) >= actor) then return false end
    return true
end

-- A lock per key. wait is Citizen.Wait, or any function that yields.
function PxLogic.newLock(wait)
    local held = {}
    local lock = {}

    function lock.acquire(key, timeoutMs, now)
        local started = now and now() or 0
        while held[key] do
            if now and timeoutMs and now() - started > timeoutMs then return false end
            wait(0)
        end
        held[key] = true
        return true
    end

    function lock.release(key)
        held[key] = nil
    end

    function lock.isHeld(key)
        return held[key] == true
    end

    return lock
end

function PxLogic.newRateLimiter(rules)
    local hits = {}
    local limiter = {}

    function limiter.allow(who, name, now)
        local rule = rules[name] or rules.default
        local key = tostring(who) .. ':' .. name
        local list = hits[key]
        if not list then list = {}; hits[key] = list end

        local fresh = {}
        for _, at in ipairs(list) do
            if now - at < rule.windowMs then fresh[#fresh + 1] = at end
        end
        if #fresh >= rule.count then
            hits[key] = fresh
            return false
        end
        fresh[#fresh + 1] = now
        hits[key] = fresh
        return true
    end

    function limiter.forget(who)
        local prefix = tostring(who) .. ':'
        for key in pairs(hits) do
            if key:sub(1, #prefix) == prefix then hits[key] = nil end
        end
    end

    return limiter
end

-- A lock the same thread may take again (a sale that pays out through addBalance, say). Other threads wait.
-- Ownership is tracked per coroutine, so it works in any FiveM handler or thread.
function PxLogic.newReentrantLock(wait)
    local inner = PxLogic.newLock(wait)
    local holders = {}   -- key -> { co, depth }
    local lock = {}

    function lock.acquire(key, timeoutMs, now)
        local co = coroutine.running()
        local h = holders[key]
        if h and h.co == co then
            h.depth = h.depth + 1
            return true
        end
        if not inner.acquire(key, timeoutMs, now) then return false end
        holders[key] = { co = co, depth = 1 }
        return true
    end

    function lock.release(key)
        local h = holders[key]
        if not h or h.co ~= coroutine.running() then return end
        h.depth = h.depth - 1
        if h.depth <= 0 then
            holders[key] = nil
            inner.release(key)
        end
    end

    function lock.isHeld(key)
        return holders[key] ~= nil
    end

    -- run fn holding the lock; false, 'station_busy' when it can't be had in time
    function lock.run(key, timeoutMs, now, fn)
        if not lock.acquire(key, timeoutMs, now) then return false, 'station_busy' end
        local ok, a, b, c = pcall(fn)
        lock.release(key)
        if not ok then error(a, 0) end
        return true, a, b, c
    end

    return lock
end

-- Distance between two points given as vectors or { x, y, z } tables.
function PxLogic.dist(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, (a.z or 0) - (b.z or 0)
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- The configured station whose area holds this point (the nearest if two overlap), or nil.
function PxLogic.stationAt(coords, stations, margin)
    local best, bestDist = nil, math.huge
    for _, cfg in ipairs(stations or {}) do
        local d = PxLogic.dist(coords, cfg.center)
        if d <= cfg.radius + (margin or 0) and d < bestDist then best, bestDist = cfg, d end
    end
    return best
end

-- Where a station's safe stands: its own `safe = vector4(...)` in Config.Stations, or the office spot moved by
-- Config.Robbery.safeOffset (metres right and forward of the clerk, in the clerk's facing). Returns x, y, z, heading.
function PxLogic.safeSpot(station, rob)
    if station.safe then return { x = station.safe.x, y = station.safe.y, z = station.safe.z, w = station.safe.w or 0 } end
    local o = station.office
    local off = (rob and rob.safeOffset) or { x = 0, y = -1.4, z = 0 }
    local h = math.rad(o.w or 0)
    local fx, fy = -math.sin(h), math.cos(h)
    local rx, ry = math.cos(h), math.sin(h)
    return {
        x = o.x + rx * off.x + fx * off.y,
        y = o.y + ry * off.x + fy * off.y,
        z = o.z + (off.z or 0),
        w = ((o.w or 0) + ((rob and rob.safeHeading) or 180)) % 360,
    }
end

-- Where the nozzle went in, checked from the server's own view: the player at the cap, the cap on the car, and
-- the car within the hose's reach of the pump. The cap point comes from the client (the server can't see vehicle
-- bones), so it only counts if it sits on the car the server sees.
-- facts = { player, cap, car, pump }; cfg = { hoseLength, capReach, carToCap }
function PxLogic.insertCheck(facts, cfg)
    local p, cap, car, pump = facts.player, facts.cap, facts.car, facts.pump
    if not p or not car or not pump then return false, 'no_vehicle' end
    if type(cap) ~= 'table' or not tonumber(cap.x) or not tonumber(cap.y) or not tonumber(cap.z) then return false, 'bad_request' end
    cap = { x = tonumber(cap.x), y = tonumber(cap.y), z = tonumber(cap.z) }
    if PxLogic.dist(cap, car) > (cfg.carToCap or 3.5) then return false, 'nozzle_cap' end
    if PxLogic.dist(p, cap) > (cfg.capReach or 1.2) + 1.0 then return false, 'nozzle_reach' end
    if PxLogic.dist(cap, pump) > cfg.hoseLength + 0.5 then return false, 'nozzle_hose' end
    return true
end

-- Where a rig stands on a spawn spot: the truck on the spot, the trailer behind it along its heading.
function PxLogic.rigAt(spot, trailerOffset)
    local rad = math.rad(spot.w or 0)
    local fx, fy = -math.sin(rad), math.cos(rad)
    return { x = spot.x, y = spot.y, z = spot.z, w = spot.w },
        { x = spot.x + fx * trailerOffset, y = spot.y + fy * trailerOffset, z = spot.z, w = spot.w }
end

-- The first spawn spot that is clear, trying them in order; preferred (a spot the driver's game checked) first.
-- clear(truckPos, trailerPos) -> bool. Returns the spot and its index, or nil.
function PxLogic.pickSpawn(spots, trailerOffset, clear, preferred)
    local order = {}
    if preferred and spots[preferred] then order[1] = preferred end
    for i = 1, #spots do if i ~= preferred then order[#order + 1] = i end end
    for _, i in ipairs(order) do
        local truck, trailer = PxLogic.rigAt(spots[i], trailerOffset)
        if clear(truck, trailer) then return spots[i], i end
    end
    return nil
end

-- The station's underground tank fill point: its own `fillPoint` in Config.Stations, or the unload spot (or the
-- station centre) moved by Config.Supply.tanker.fillOffset.
function PxLogic.fillPoint(station, tanker)
    if station.fillPoint then return { x = station.fillPoint.x, y = station.fillPoint.y, z = station.fillPoint.z } end
    local u = station.unload or station.center
    local o = (tanker and tanker.fillOffset) or { x = 4.0, y = 0.0, z = 0.0 }
    return { x = u.x + o.x, y = u.y + o.y, z = u.z + (o.z or 0) }
end

-- the aviation pad a point is on, if any
function PxLogic.padAt(coords, pads)
    if not coords then return nil end
    for _, pad in ipairs(pads or {}) do
        if PxLogic.dist(coords, pad.center) <= pad.radius then return pad end
    end
    return nil
end

-- A fill at a pad: aviation on, the player on that pad (the server's own view of where they are), an aircraft.
function PxLogic.resolvePad(player, padId, vehicleType, avi)
    if not avi or not avi.enabled then return nil, 'aviation_off' end
    local pad = PxLogic.padAt(player, avi.pads)
    if not pad or pad.id ~= padId then return nil, 'no_pump' end
    -- an unknown type is refused too: only what the server sees as an aircraft fills at a pad
    if vehicleType ~= 'heli' and vehicleType ~= 'plane' then return nil, 'aviation_only' end
    return pad
end

function PxLogic.pumpNear(coords, pumps, reach)
    for _, p in ipairs(pumps or {}) do
        if PxLogic.dist(coords, p) <= reach then return p end
    end
    return nil
end

-- Which pump a player is using, decided from where the server sees them, never from a station id they send.
--   player   the player's coords (OneSync)
--   pump     the pump the client says it uses, or nil
--   opts     { stations, margin, reach, loose = { coords }, anywhere }
-- Returns the station config, or 'loose' for a listed pump outside every station, or nil and an error.
-- Inside a station's area (plus the margin) it is always that station, so nobody pays the state price there.
function PxLogic.resolvePump(player, pump, opts)
    if not player then return nil, 'no_player' end
    if type(pump) ~= 'table' or not tonumber(pump.x) or not tonumber(pump.y) or not tonumber(pump.z) then return nil, 'no_pump' end
    pump = { x = tonumber(pump.x), y = tonumber(pump.y), z = tonumber(pump.z) }
    if PxLogic.dist(player, pump) > opts.reach then return nil, 'no_pump' end

    local cfg = PxLogic.stationAt(pump, opts.stations, opts.margin) or PxLogic.stationAt(player, opts.stations, opts.margin)
    if cfg then
        -- a station that lists its pumps has them checked too
        if cfg.pumps and #cfg.pumps > 0 and not PxLogic.pumpNear(pump, cfg.pumps, 3.0) then return nil, 'no_pump' end
        return cfg
    end
    if not opts.anywhere then return nil, 'no_pump' end
    if PxLogic.pumpNear(pump, opts.loose, 3.0) then return 'loose' end
    return nil, 'no_pump'
end
