-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- A job offer or a station handed over: the other player must be next to you and must say yes. Only the
-- person asked can answer, only once, and only in time.
--
-- io = { now() ms }

Offers = {}
Offers.__index = Offers

local TTL = 30000

function Offers.new(io)
    return setmetatable({ io = io, list = {}, byTarget = {}, seq = 0 }, Offers)
end

-- kind 'hire' or 'transfer'; data is what the answer needs to carry the offer out
function Offers:create(kind, from, target, data)
    if from == target then return nil, 'player_offline' end
    local now = self.io.now()
    local open = self.byTarget[target]
    if open and self.list[open] and now <= self.list[open].expires then return nil, 'offer_pending' end
    self.seq = self.seq + 1
    local offer = { id = self.seq, kind = kind, from = from, target = target, data = data, expires = now + TTL }
    self.list[offer.id] = offer
    self.byTarget[target] = offer.id
    return offer
end

-- The answer, from the player who was asked, once, before it runs out. Returns the offer, or nil and why.
function Offers:answer(id, src)
    local offer = self.list[tonumber(id) or -1]
    if not offer or offer.target ~= src then return nil, 'offer_gone' end
    self.list[offer.id] = nil
    if self.byTarget[src] == offer.id then self.byTarget[src] = nil end
    if self.io.now() > offer.expires then return nil, 'offer_gone' end
    return offer
end

function Offers:drop(src)
    local id = self.byTarget[src]
    if id then self.list[id] = nil end
    self.byTarget[src] = nil
    for oid, offer in pairs(self.list) do
        if offer.from == src then self.list[oid] = nil end
    end
end
