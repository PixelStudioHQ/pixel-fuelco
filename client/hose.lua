-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- A hose between two entities (the trailer's valve and the coupling in a hand or on the fill cap). The same rules
-- as the pump's: rope textures loaded first (without them the game draws a bright blue rope), the thin dark rope
-- type, and a length that follows the distance it spans so it never has spare rope to sag through the ground.

Hose = {}

local users = 0

-- the rope textures are shared: the pump's hose and the tanker's hose each hold them, the last one out unloads them
function Hose.acquireTextures()
    if users == 0 then
        RopeLoadTextures()
        local wait = GetGameTimer() + 3000
        while not RopeAreTexturesLoaded() and GetGameTimer() < wait do Wait(0) end
        if not RopeAreTexturesLoaded() then return false end
    end
    users = users + 1
    return true
end

function Hose.releaseTextures()
    users = math.max(0, users - 1)
    if users == 0 then RopeUnloadTextures() end
end

-- a: the entity at one end, pa: that end's point in the world; b: the other entity, inletOf(b): its point
function Hose.create(a, pa, b, inletOf, maxLength)
    if not a or not b or not DoesEntityExist(a) or not DoesEntityExist(b) then return nil end
    if not Hose.acquireTextures() then return nil end
    local cfg = { hoseSlack = Config.Pump.hoseSlack or 0.35, hoseLength = maxLength }
    local pb = inletOf(b)
    local span = PxFuel.hoseSpan(#(pa - pb), cfg)
    local rope = AddRope(pa.x, pa.y, pa.z, 0.0, 0.0, 0.0, span, Config.Pump.ropeType or 1, maxLength, 0.5, 1.0, false, true, false, 1.0, false)
    if not rope then
        Hose.releaseTextures()
        return nil
    end
    ActivatePhysics(rope)
    AttachEntitiesToRope(rope, a, b, pa.x, pa.y, pa.z, pb.x, pb.y, pb.z, span, false, false, '', '')
    local h = { rope = rope, a = a, b = b, localA = GetOffsetFromEntityGivenWorldCoords(a, pa.x, pa.y, pa.z), alive = true }
    CreateThread(function()
        while h.alive and DoesRopeExist(h.rope) and DoesEntityExist(a) and DoesEntityExist(b) do
            local la = h.localA
            local wa = GetOffsetFromEntityInWorldCoords(a, la.x, la.y, la.z)
            RopeForceLength(h.rope, PxFuel.hoseSpan(#(wa - inletOf(b)), cfg))
            Wait(100)
        end
    end)
    return h
end

function Hose.remove(h)
    if not h or not h.alive then return end
    h.alive = false
    if h.rope and DoesRopeExist(h.rope) then DeleteRope(h.rope) end
    Hose.releaseTextures()
end
