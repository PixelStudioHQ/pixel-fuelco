-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- Discord logs through a webhook. Server only: the URL comes from config_server.lua or a convar, never from
-- the shared config, so clients never see it. Lines are queued, sent as embeds in batches of up to ten, never
-- faster than the webhook allows, and dropped (and counted) rather than piled up when a server is flooded.
--
-- io  = { now() ms, post(url, body, done(status, retryAfterMs)), encode(table) -> string, warn(message) }
-- cfg = { url, events = { [name] = true|false }, perMinute, maxQueue, perCategory, throttleSeconds, username, avatar,
--         colors = { [category] = int } }
-- Pure: the clock and the webhook come in through io.

DiscordLog = {}
DiscordLog.__index = DiscordLog

local BATCH = 10            -- Discord takes up to ten embeds in one message
local FIELD = 1024          -- field value limit
local TITLE = 256

function DiscordLog.new(io, cfg)
    return setmetatable({
        io = io, cfg = cfg, queue = {}, sent = {}, dropped = 0, holdUntil = 0, busy = false,
        perCat = {}, throttled = {}, lastWarn = -math.huge,
    }, DiscordLog)
end

-- exactly discord.com or discordapp.com (or a subdomain such as ptb.discord.com), nothing that only ends like it
function DiscordLog.validUrl(url)
    if type(url) ~= 'string' then return false end
    local host = url:match('^https://([^/]+)/api/webhooks/%d+/[%w%-_]+$')
    if not host then return false end
    host = host:lower()
    for _, base in ipairs({ 'discord.com', 'discordapp.com' }) do
        if host == base then return true end
        if #host > #base + 1 and host:sub(-(#base + 1)) == '.' .. base and host:sub(1, -(#base + 2)):match('^[%w%-]+$') then return true end
    end
    return false
end

function DiscordLog:enabled(event)
    if not DiscordLog.validUrl(self.cfg.url) then return false end
    local events = self.cfg.events or {}
    return events[event] ~= false and (events[event] == true or events['*'] == true)
end

-- Player-made text (names, notes) can't format or link: Discord markdown is escaped, so a name like
-- [Verify](https://...) shows as plain text.
function DiscordLog.escape(text)
    text = tostring(text == nil and '' or text)
    return (text:gsub('([\\%*_~`|>#%[%]%(%)<@:])', '\\%1'))
end

-- Cut to a number of characters, never in the middle of one (Arabic is two bytes a letter): a broken
-- character would make Discord refuse the whole message.
function DiscordLog.cut(text, max)
    text = tostring(text == nil and '' or text)
    local len = utf8.len(text)
    if not len then
        -- not valid UTF-8 to begin with: keep the valid start only
        local good = {}
        for _, code in utf8.codes(text, true) do good[#good + 1] = utf8.char(code) end
        text = table.concat(good)
        len = utf8.len(text) or 0
    end
    if len <= max then return text end
    return text:sub(1, utf8.offset(text, max) - 1) .. '…'
end
local cut = DiscordLog.cut

-- event: a name from cfg.events; data: { title, category, fields = { { name, value } } }
function DiscordLog:log(event, data)
    if not self:enabled(event) then return false end
    local now = self.io.now()
    -- one line per key (a player sending refused requests) per throttleSeconds; the rest are counted
    if data.throttle then
        local t = self.throttled[data.throttle]
        if t and now - t.at < (self.cfg.throttleSeconds or 30) * 1000 then
            t.skipped = t.skipped + 1
            return false
        end
        local skipped = t and t.skipped or 0
        self.throttled[data.throttle] = { at = now, skipped = 0 }
        if skipped > 0 then
            data.fields = data.fields or {}
            data.fields[#data.fields + 1] = { 'Repeated', ('%d more like this since the last line'):format(skipped) }
        end
    end
    if #self.queue >= (self.cfg.maxQueue or 200) or (self.perCat[event] or 0) >= (self.cfg.perCategory or 60) then
        self.dropped = self.dropped + 1
        return false
    end
    self.perCat[event] = (self.perCat[event] or 0) + 1
    local fields = {}
    for i, f in ipairs(data.fields or {}) do
        if i > 20 then break end
        fields[#fields + 1] = { name = cut(f[1] or f.name, TITLE), value = cut(DiscordLog.escape(f[2] or f.value), FIELD), inline = f.inline ~= false }
    end
    self.queue[#self.queue + 1] = {
        title = cut(data.title or event, TITLE),
        color = (self.cfg.colors or {})[data.category or 'info'] or 0x8a919a,
        fields = fields,
        footer = { text = 'pixel-fuelco · ' .. event },
        timestamp = data.timestamp,
        category = event,
    }
    return true
end

-- Sends one batch if the webhook may take it now. Call it on a timer.
function DiscordLog:flush()
    local now = self.io.now()
    if self.busy or #self.queue == 0 or now < self.holdUntil then return false end

    -- the rate: perMinute messages in any rolling minute
    local recent = {}
    for _, at in ipairs(self.sent) do if now - at < 60000 then recent[#recent + 1] = at end end
    self.sent = recent
    if #recent >= (self.cfg.perMinute or 20) then return false end

    local embeds = {}
    for _ = 1, math.min(BATCH, #self.queue) do
        local e = table.remove(self.queue, 1)
        self.perCat[e.category] = math.max(0, (self.perCat[e.category] or 1) - 1)
        embeds[#embeds + 1] = e
    end
    if self.dropped > 0 then
        embeds[#embeds].fields[#embeds[#embeds].fields + 1] = { name = 'Dropped', value = ('%d line(s) were dropped: too many at once'):format(self.dropped), inline = false }
        self.dropped = 0
    end

    self.sent[#self.sent + 1] = now
    self.busy = true
    -- category is ours, not Discord's
    local out = {}
    for i, e in ipairs(embeds) do
        out[i] = { title = e.title, color = e.color, fields = e.fields, footer = e.footer, timestamp = e.timestamp }
    end
    -- embeds never ping anyone, whatever a name contains
    local body = self.io.encode({ username = self.cfg.username or 'FuelCo', avatar_url = self.cfg.avatar, embeds = out,
        allowed_mentions = { parse = {} } })
    self.io.post(self.cfg.url, body, function(status, retryAfterMs)
        self.busy = false
        if status == 429 then
            -- told to slow down: put the batch back in front and wait as long as Discord asks
            for i = #embeds, 1, -1 do
                table.insert(self.queue, 1, embeds[i])
                self.perCat[embeds[i].category] = (self.perCat[embeds[i].category] or 0) + 1
            end
            self.holdUntil = self.io.now() + (tonumber(retryAfterMs) or 5000)
        elseif not status or status < 200 or status >= 300 then
            -- refused for good (a wrong URL, a deleted webhook, a bad line): say so, at most once a minute
            local at = self.io.now()
            if self.io.warn and at - self.lastWarn >= 60000 then
                self.lastWarn = at
                self.io.warn(('Discord refused %d line(s) with status %s. Check the webhook URL.'):format(#embeds, tostring(status)))
            end
        end
    end)
    return true
end
