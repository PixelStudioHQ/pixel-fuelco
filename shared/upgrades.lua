-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- Upgrade rules: what a level costs, what it unlocks, and what the station gets out of it.
-- No natives; the server applies these numbers.

PxUpgrades = {}

function PxUpgrades.level(levels, track)
    return math.max(0, math.floor(tonumber(levels and levels[track]) or 0))
end

function PxUpgrades.value(levels, track)
    local def = Config.Upgrades[track]
    local level = PxUpgrades.level(levels, track)
    if not def or level == 0 then return 0 end
    local step = def.levels[math.min(level, #def.levels)]
    return step and step.value or 0
end

-- Can the station buy the next level of this track? Returns the cost, or nil and why not.
function PxUpgrades.next(levels, track)
    local def = Config.Upgrades[track]
    if not def then return nil, 'upgrade_unknown' end

    local level = PxUpgrades.level(levels, track)
    if level >= #def.levels then return nil, 'upgrade_max' end

    for other, need in pairs(def.requires or {}) do
        if PxUpgrades.level(levels, other) < need then return nil, 'upgrade_requires', { track = other, level = need } end
    end

    return def.levels[level + 1].cost, nil, { level = level + 1, value = def.levels[level + 1].value }
end

-- Everything the upgrades change, in one table the server reads.
function PxUpgrades.effects(levels)
    local v = function(track) return PxUpgrades.value(levels, track) end
    return {
        capacityMult = 1 + v('tank') / 100,
        wholesaleMult = 1 - v('supplier') / 100,
        deliveryMult = 1 - v('logistics') / 100,
        driverPayMult = 1 + v('logistics') / 100,
        flowMult = 1 + v('pumps') / 100,
        promoSlots = v('marketing'),
        scheduledPromos = PxUpgrades.level(levels, 'marketing') >= 1,
        staffSlots = v('team'),
        loyaltyPct = v('loyalty'),
        autoReorder = PxUpgrades.level(levels, 'automation') >= 1,
        jerrySales = PxUpgrades.level(levels, 'shop') >= 1,
        extendedReports = PxUpgrades.level(levels, 'analytics') >= 1,
    }
end

function PxUpgrades.capacity(base, levels)
    return math.floor(base * PxUpgrades.effects(levels).capacityMult)
end

function PxUpgrades.wholesale(price, levels)
    return PxLogic.cents(price * PxUpgrades.effects(levels).wholesaleMult)
end

function PxUpgrades.flowRate(base, levels)
    return base * PxUpgrades.effects(levels).flowMult
end

-- the order the shop sees: total cost of a fuel order with the supplier discount
function PxUpgrades.orderCost(liters, levels)
    return PxLogic.money(liters * PxUpgrades.wholesale(Config.Supply.wholesalePrice, levels))
end

-- How much to reorder, or 0. pending is fuel already on its way.
function PxUpgrades.reorderAmount(stock, pending, capacity)
    local cfg = Config.AutoReorder
    if stock + pending >= capacity * cfg.below then return 0 end
    local want = math.floor(capacity * cfg.upTo - stock - pending)
    want = math.min(want, Config.Supply.maxOrder)
    if want < Config.Supply.minOrder then return 0 end
    return math.floor(want / 100) * 100
end
