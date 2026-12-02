-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- Fuel rules: how fast it burns, and which changes the server lets through. No natives.

PxFuel = {}

local EPS = 0.05

function PxFuel.clamp(level, max)
    level = tonumber(level)
    if not level or level ~= level then return nil end
    max = max or Config.Fuel.tankSize
    if level < 0 then return 0.0 end
    if level > max then return max + 0.0 end
    return level + 0.0
end

-- the multiplier for one vehicle: class, then model, then the global knob
function PxFuel.multiplier(class, modelKey, electric)
    if electric and Config.Electric.mode == 'nofuel' then return 0 end
    local cons = Config.Consumption
    local byClass = cons.classes[class]
    -- aircraft burn only where they can refuel: with the airfield pads on
    local avi = Config.Aviation
    if avi and avi.enabled and avi.burn and avi.burn[class] then byClass = avi.burn[class] end
    if byClass == nil then byClass = 1.0 end
    return byClass * (cons.modelHashes and cons.modelHashes[modelKey] or 1.0) * (cons.global or 1.0)
end

-- Litres burnt over dt seconds. GTA idles at about 0.2 rpm, so that is the floor.
-- Load grows with the square of the revs and a little with the throttle.
function PxFuel.consumption(dt, rpm, throttle, mult)
    if not dt or dt <= 0 or not mult or mult <= 0 then return 0 end
    rpm = math.min(math.max(rpm or 0, 0.2), 1.0)
    throttle = math.min(math.abs(throttle or 0), 1.0)
    local load = rpm * rpm * (0.55 + 0.45 * throttle)
    return dt * Config.Consumption.rate * load * mult
end

-- A reported burn. Anything odd is dropped rather than trusted.
function PxFuel.validBurn(amount)
    amount = tonumber(amount)
    if not amount or amount ~= amount or amount <= 0 then return nil end
    if amount > Config.Consumption.maxReport then return nil end
    return amount
end

-- The fastest any vehicle can burn, in litres a second: full revs, full throttle, the thirstiest class and model.
function PxFuel.maxBurnPerSecond()
    local cons = Config.Consumption
    local class = 0
    for _, mult in pairs(cons.classes or {}) do class = math.max(class, mult) end
    if Config.Aviation and Config.Aviation.enabled then
        for _, mult in pairs(Config.Aviation.burn or {}) do class = math.max(class, mult) end
    end
    local model = 1.0
    for _, mult in pairs(cons.models or {}) do model = math.max(model, mult) end
    return cons.rate * math.max(class, 1.0) * model * (cons.global or 1.0)
end

-- Where the nozzle goes on a vehicle, in the vehicle's own coordinates (x right, y forward, z up).
--   bone       'petrolcap' (the cap itself), 'petroltank*' (the tank, inside the body and low), or nil
--   boneLocal  that bone's local position, or nil
--   min, max   the model's dimensions; bike = a motorbike
-- A cap bone is used as it is. A tank bone gives the length along the car and the side, then the point is moved
-- out to the body's surface and up to cap height, so the nozzle sits in the bodywork, not by the wheel. With no bone
-- at all: the rear quarter on cfg.capSide. Returns { x, y, z, side = -1 left | 1 right | 0 top }.
function PxFuel.capPlacement(bone, boneLocal, min, max, bike, cfg)
    cfg = cfg or {}
    if bike then
        local y = boneLocal and boneLocal.y or max.y * 0.15
        local z = boneLocal and boneLocal.z or max.z * 0.5
        return { x = 0.0, y = y, z = math.max(z, min.z + 0.6) + 0.12, side = 0 }
    end
    if bone == 'petrolcap' and boneLocal then
        return { x = boneLocal.x, y = boneLocal.y, z = boneLocal.z, side = boneLocal.x < 0 and -1 or 1 }
    end
    local side
    if boneLocal and math.abs(boneLocal.x) > 0.05 then side = boneLocal.x < 0 and -1 or 1
    else side = cfg.capSide == 'right' and 1 or -1 end
    local x = side < 0 and min.x + 0.03 or max.x - 0.03
    local y = boneLocal and boneLocal.y or min.y * 0.6
    -- the cap is a little under the window line: well above the tank, well below the roof
    local height = max.z - min.z
    local z = min.z + height * (cfg.capHeight or 0.55)
    if boneLocal then z = math.max(z, boneLocal.z + 0.45) end
    z = math.min(z, max.z - 0.35)
    return { x = x, y = y, z = z, side = side }
end

-- The hose is only as long as the distance it spans plus a little slack, never the whole hose: spare rope sags
-- through the ground. Between half a metre and the hose's length.
function PxFuel.hoseSpan(distance, cfg)
    local slack = (cfg and cfg.hoseSlack) or 0.35
    local maxLen = (cfg and cfg.hoseLength) or 6.0
    return math.max(0.5, math.min(maxLen, (distance or 0) + slack))
end

-- the level after a server-approved fill, can pour or admin change
function PxFuel.add(current, liters)
    return PxFuel.clamp((current or 0) + (liters or 0))
end

function PxFuel.space(current)
    return math.max(0, Config.Fuel.tankSize - (current or 0))
end
