-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe

Locales = Locales or {}

function PxLang(key, vars)
    local pack = Locales[Config.Locale] or Locales.en or {}
    local text = pack[key] or (Locales.en and Locales.en[key]) or key

    if vars then
        text = text:gsub('{(%w+)}', function(name)
            if vars[name] == nil then return '{' .. name .. '}' end
            return tostring(vars[name])
        end)
    end

    return text
end

function PxLangRtl()
    local pack = Locales[Config.Locale]
    return pack ~= nil and pack._rtl == true
end

Fmt = {}

function Fmt.number(value, decimals)
    local text = string.format('%.' .. (decimals or 0) .. 'f', tonumber(value) or 0)
    local int, frac = text:match('^(-?%d+)(%.?%d*)$')
    if not int then return text end
    int = int:reverse():gsub('(%d%d%d)', '%1,'):reverse():gsub('^(-?),', '%1')
    return int .. frac
end

-- Text the game draws with its own fonts (map blips). They have no Arabic glyphs, so for a language they can't
-- show, the English line is used. Everything else is drawn by the NUI page in the player's language.
local NATIVE_UNSUPPORTED = { ar = true }

function PxLangNative(key, vars)
    if NATIVE_UNSUPPORTED[Config.Locale] then
        local saved = Config.Locale
        Config.Locale = 'en'
        local text = PxLang(key, vars)
        Config.Locale = saved
        return text
    end
    return PxLang(key, vars)
end

function Fmt.money(value)
    return Config.Currency .. Fmt.number(value, Config.MoneyDecimals)
end

function Fmt.liters(value)
    return Fmt.number(value, 2) .. ' ' .. PxLang('unit_l')
end

-- The NUI gets English first and the active language on top, so a missing key never shows blank.
function PxLangPack()
    local out = {}
    for key, value in pairs(Locales.en or {}) do out[key] = value end
    for key, value in pairs(Locales[Config.Locale] or {}) do out[key] = value end
    return out
end
