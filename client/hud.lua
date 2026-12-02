-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- Text the player sees outside the screens: the "E · Fuel the Sultan" prompt, the objective line of a tanker
-- run and the progress bars. GTA's own fonts have no Arabic, so all of it is drawn by the NUI page instead,
-- in the player's language. Nothing here takes focus; the page only shows it.

Hud = {}

local sent = {}

local function push(kind, value)
    local encoded = value and json.encode(value) or ''
    if sent[kind] == encoded then return end
    sent[kind] = encoded
    SendNUIMessage({ action = 'hud', kind = kind, data = value or false })
end

-- The key shown is the one Config.Interaction uses (E by default), unless another is given. owner keeps two
-- loops (the station prompt and a tanker run) from clearing each other's prompt.
local promptOwner = nil
function Hud.prompt(text, key, owner)
    if not text then
        if owner and promptOwner and owner ~= promptOwner then return end
        promptOwner = nil
        return push('prompt', nil)
    end
    promptOwner = owner
    push('prompt', { text = text, key = key or Config.Interaction.keyLabel or 'E' })
end

-- share 0..1; whole percents only, so the page isn't messaged every frame
function Hud.progress(label, share)
    if not label then return push('progress', nil) end
    push('progress', { label = label, pct = math.floor(math.max(0, math.min(1, share or 0)) * 100) })
end

function Hud.objective(title, text, extra)
    push('objective', text and { title = title, text = text, extra = extra } or nil)
end

function Hud.clear()
    Hud.prompt(nil)
    Hud.progress(nil)
    Hud.objective(nil)
end
