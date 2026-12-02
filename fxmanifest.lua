-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe

fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'pixel-fuelco'
author 'Pixel Studio'
description 'Fuel system with player-owned gas stations for QBCore. Free by Pixel Studio · discord.gg/H56VkFnpqe'
version '2.5.3'
repository 'https://github.com/PixelStudioHQ/pixel-fuelco'

shared_scripts {
    'config.lua',
    'shared/locale.lua',
    'locales/*.lua',
    'shared/logic.lua',
    'shared/fuel.lua',
    'shared/compat.lua',
    'shared/upgrades.lua',
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'config_server.lua',
    'server/hooks.lua',
    'server/discordlog.lua',
    'server/robbery.lua',
    'server/unload.lua',
    'server/offers.lua',
    'server/engine.lua',
    'server/fuelguard.lua',
    'server/tabletshop.lua',
    'server/safe.lua',
    'server/orders.lua',
    'server/bridge.lua',
    'server/db.lua',
    'server/rpc.lua',
    'server/events.lua',
    'server/fuel.lua',
    'server/stations.lua',
    'server/fill.lua',
    'server/supply.lua',
    'server/upgrades.lua',
    'server/items.lua',
    'server/manage.lua',
    'server/admin.lua',
    'server/heist.lua',
    'server/main.lua',
}

client_scripts {
    'client/bridge.lua',
    'client/rpc.lua',
    'client/hud.lua',
    'client/hose.lua',
    'client/fuel.lua',
    'client/nui.lua',
    'client/main.lua',
    'client/office.lua',
    'client/pump.lua',
    'client/tablet.lua',
    'client/tanker.lua',
    'client/jerrycan.lua',
    'client/heist.lua',
    'client/offer.lua',
}

ui_page 'html/index.html'

files {
    'html/index.html',
    'html/css/*.css',
    'html/js/*.js',
    'html/fonts/*.woff2',
}

-- Lets resources with `dependency 'LegacyFuel'` (and the others) start. It does not route exports;
-- shared/compat.lua answers exports['LegacyFuel']:GetFuel(...) and the rest.
provide 'LegacyFuel'
provide 'cdn-fuel'
provide 'ps-fuel'
provide 'lj-fuel'
provide 'qb-fuel'
provide 'ox_fuel'

dependencies {
    'qb-core',
    'oxmysql',
}

