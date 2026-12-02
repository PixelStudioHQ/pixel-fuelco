-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- Server-only settings. This file is loaded on the server alone (see fxmanifest.lua), so nothing in it ever
-- reaches a player. Keep secrets here, not in config.lua.

ConfigServer = {}

-- Discord logs. Paste a webhook URL, or leave it empty and set it in server.cfg instead:
--   set pixelfuelco_webhook "https://discord.com/api/webhooks/..."
-- The convar wins when both are set.
ConfigServer.Discord = {
    webhook = '',
    username = 'FuelCo',
    avatar = nil,
    perMinute = 20,             -- messages a minute at most (Discord allows 30 per webhook); each holds up to 10 lines
    maxQueue = 200,             -- lines waiting at most; more are dropped and counted in the next message
    perCategory = 60,           -- lines waiting per category at most, so a flood of one kind can't push the rest out
    throttleSeconds = 30,       -- one "refused as suspicious" line per player this often; the rest are counted
    -- what gets a line. Fills are off: a busy server sells hundreds an hour.
    events = {
        purchases = true,       -- stations bought, sold, transferred, sold to the state, listed
        safe = true,            -- deposits and withdrawals
        upgrades = true,
        orders = true,          -- fuel orders, deliveries, cancellations, driver pay
        promotions = true,
        staff = true,
        admin = true,           -- admin commands and resets
        exploits = true,        -- requests the server refused as suspicious
        robbery = true,
        fills = false,          -- every sale at a pump
    },
    colors = { purchases = 0x2ecc71, safe = 0xf1c40f, upgrades = 0x3498db, orders = 0x1abc9c, promotions = 0x9b59b6,
        staff = 0x95a5a6, admin = 0xe67e22, exploits = 0xe74c3c, robbery = 0xc0392b, fills = 0x7f8c8d },
}
