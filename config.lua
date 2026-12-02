-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe

Config = {}

Config.Locale = 'en'        -- 'en' or 'ar', add your own in locales/
Config.Debug = false
Config.Currency = '$'

-- 0 = whole dollars (the qb-core default). Every amount a player pays or gets is rounded to this.
Config.MoneyDecimals = 0

-- How players reach the office and the pumps.
--   'auto'    qb-target when the UseTarget convar is true, otherwise a key prompt
--   'target'  always qb-target
--   'prompt'  always a key prompt with a marker
Config.Interaction = {
    mode = 'auto',
    targetResource = 'qb-target',
    key = 38,                   -- E
    keyLabel = 'E',
    officeDistance = 1.8,
    pumpDistance = 2.2,
    marker = { type = 2, scale = 0.25, color = { 255, 176, 32, 160 } },
}

Config.Office = {
    ped = 's_m_m_autoshop_02',  -- false to use a marker instead of a clerk
    scenario = 'WORLD_HUMAN_CLIPBOARD',
    spawnDistance = 45.0,
    serverDistance = 6.0,       -- how far from the office the server still accepts a purchase
}

Config.Blips = {
    enabled = true,
    sprite = 361,
    scale = 0.7,
    colors = { state = 0, owned = 5, forSale = 2 },
    shortRange = true,
}

-- pixel-fuelco is the fuel system. Remove the old one (qb-fuel, LegacyFuel, cdn-fuel, ...).
-- The level lives in the vehicle state bag `fuel` (0 to tankSize), like ox_fuel, and is mirrored
-- to the `_FUEL_LEVEL` decor and the game's own fuel level so HUDs and other scripts keep working.
Config.Fuel = {
    tankSize = 100.0,           -- one unit is one litre, the same scale every common fuel script uses
    stateKey = 'fuel',
    decor = '_FUEL_LEVEL',
    syncStep = 0.5,             -- litres burnt before the driver reports to the server
    syncMs = 5000,              -- or this long, whichever comes first
    -- A vehicle's first level may come from its driver (or network owner) once, this soon after the server first
    -- sees it: a garage restoring its saved fuel. Garages that spawn on the server should call
    -- exports['pixel-fuelco']:SetFuel(vehicle, level) there instead (see README, Garages).
    newVehicleGraceMs = 15000,
    clientSetGapMs = 1000,      -- one client SetFuel per player this often at most
    -- Resources whose SERVER side may let a client raise a level once, with exports['pixel-fuelco']:AllowFuelRaise.
    -- Checked with GetInvokingResource on the server; a name sent by a client counts for nothing.
    trustedSetters = { 'qb-mechanicjob' },
    trustedPerHour = 6,         -- per character, kept across reconnects
}

-- How fast fuel burns. Per second, at full revs and full throttle, before multipliers.
Config.Consumption = {
    rate = 0.12,
    global = 1.0,
    maxReport = 20.0,           -- the most a single report may burn, anything bigger is dropped
    -- vehicle class multipliers (GetVehicleClass). 13 (cycles) never uses fuel.
    classes = {
        [0] = 0.9, [1] = 1.0, [2] = 1.3, [3] = 1.0, [4] = 1.2, [5] = 1.1, [6] = 1.2, [7] = 1.4,
        [8] = 0.6, [9] = 1.2, [10] = 1.5, [11] = 1.1, [12] = 1.2, [13] = 0.0, [14] = 0.0,
        [15] = 0.0, [16] = 0.0, [17] = 1.0, [18] = 1.1, [19] = 1.5, [20] = 1.5, [21] = 0.0, [22] = 1.4,
        -- 15 helicopters and 16 planes don't burn by default: no pump reaches them. 21 is trains, 22 open-wheel.
    },
    -- per model, on top of the class
    models = {
        -- phantom = 1.4,
    },
}

-- Electric models. 'nofuel': they never burn fuel and the pumps refuse them. 'fuel': treated like the rest.
Config.Electric = {
    mode = 'nofuel',
    models = { 'airtug', 'caddy', 'caddy2', 'caddy3', 'cyclone', 'dilettante', 'imorgon', 'iwagen', 'khamelion',
        'neon', 'omnisegt', 'raiden', 'surge', 'tezeract', 'virtue', 'voltic', 'voltic2', 'buffalo5', 'powersurge' },
}

-- Other scripts call the old fuel resource by name, e.g. exports['LegacyFuel']:GetFuel(vehicle).
-- Every name here answers GetFuel / SetFuel on both sides. Keep the matching `provide` lines in fxmanifest.lua.
Config.Compat = {
    names = { 'LegacyFuel', 'cdn-fuel', 'ps-fuel', 'lj-fuel', 'qb-fuel' },
    oxFuelEvent = true,         -- also answer TriggerServerEvent('ox_fuel:setFuel', fuel) the way ox_fuel does (lower only)
    -- when pixel-fuelco restarts, tell callers the old names stopped so they look the exports up again
    clearCachesOnStop = true,
}

Config.Pump = {
    -- Pumps outside every configured station. Off by default: the 27 stations below cover the map. Turn it on
    -- and list each loose pump in loosePumps (stand at it and use /fuelco_pos, which prints the pump's position
    -- too); the server only sells at a listed pump, at the state price.
    anywhere = false,
    loosePumps = {
        -- vector3(1702.4, 3285.7, 41.1),
    },
    reach = 4.5,                -- player to pump, checked on the server
    ui = 'compact',             -- 'compact' a third of the screen in the corner, the car stays in view; 'full' the whole dispenser
    nozzle = true,              -- nozzle prop in hand while filling
    hose = true,                -- rope from the pump to the nozzle
    hoseLength = 6.0,           -- walking further than this with the nozzle stops the fill
    -- The real thing: pay, take the nozzle, walk to the car's filler cap, put it in (fuel runs only then), take it
    -- out and hang it back up. false = fuel runs the moment Start is pressed.
    nozzleFlow = true,
    insertSeconds = 60,         -- the nozzle must be in the car within this, or the sale is cancelled and refunded
    hangUpSeconds = 30,         -- after the fill, the nozzle goes back to the pump by itself after this
    capReach = 1.2,             -- how close to the filler cap the player stands to put the nozzle in
    -- the hose: a thin dark rope from the pump's nozzle holster to the nozzle's inlet, only as long as it spans
    ropeType = 1,               -- GTA rope type: 1 is the thin dark cable; others look like climbing rope
    hoseSlack = 0.35,           -- metres of slack over the straight distance; more sags into the ground
    holster = vector3(0.33, 0.0, 1.2),  -- where the hose leaves the pump: metres right/forward/up of the pump (either side)
    capSide = 'left',           -- the side for cars whose model has no filler cap or tank bone
    capHeight = 0.55,           -- cap height as a share of the car's height, when only a tank bone is known
    engineOffOnUse = true,      -- using the pump switches off a parked car's running engine (nobody at the wheel)
}

-- Aviation fuel at airfields and helipads. Off by default: the pad positions below were placed from the map and
-- haven't been checked in game. Turn it on and helicopters and planes burn fuel again (burn below) and refuel
-- here, by the aircraft, at the state's aviation price. The pads sell to aircraft only.
Config.Aviation = {
    enabled = false,
    price = 6.80,               -- per litre, state run, never runs dry
    reach = 18.0,               -- player to aircraft
    burn = { [15] = 1.6, [16] = 1.8 },  -- class multipliers while aviation is on: 15 helicopters, 16 planes
    pads = {
        { id = 'lsia', label = 'LSIA Hangars', center = vector3(-1271.4, -3381.6, 13.94), radius = 45.0 },
        { id = 'sandy_airfield', label = 'Sandy Shores Airfield', center = vector3(1731.6, 3307.1, 41.22), radius = 40.0 },
        { id = 'grapeseed_airfield', label = 'McKenzie Field', center = vector3(2121.6, 4796.3, 41.13), radius = 35.0 },
        { id = 'pillbox_helipad', label = 'Pillbox Medical Helipad', center = vector3(351.9, -588.1, 74.17), radius = 14.0 },
        { id = 'missionrow_helipad', label = 'Mission Row Helipad', center = vector3(449.2, -981.2, 43.69), radius = 12.0 },
    },
}

Config.JerryCan = {
    enabled = true,
    stateStations = true,       -- state-run stations and loose pumps always sell cans; owned ones need the shop upgrade
    item = 'weapon_petrolcan',
    weapon = 'WEAPON_PETROLCAN',
    capacity = 20,              -- litres
    fee = 150,                  -- the can itself, on top of the fuel in it. Goes to the state, not the station.
    pourMsPerLiter = 2000,      -- pouring from a can is slow: 20 L takes about 40 s
    pourDistance = 3.0,
}

-- Same pump props the GTA stations use.
Config.PumpModels = {
    -2007231801,    -- prop_gas_pump_1d
    1339433404,     -- prop_gas_pump_1a
    1694452750,     -- prop_gas_pump_1b
    1933174915,     -- prop_gas_pump_1c
    -462817101,     -- prop_vintage_pump
    -469694731,     -- prop_gas_pump_old2
    -164877493,     -- prop_gas_pump_old3
}

Config.Pricing = {
    minPrice = 2.50,            -- lowest price per litre an owner may set
    maxPrice = 14.00,           -- highest
    statePrice = 5.00,          -- price at stations nobody owns
    stateStock = -1,            -- litres a state-run station has. -1 = never runs dry
    stateRestockMinutes = 60,   -- only used when stateStock is not -1
}

Config.Payment = {
    methods = { 'cash', 'bank' },
    default = 'cash',
}

Config.Filling = {
    flowRate = 1.15,            -- litres per second: an empty 100 L tank fills in about 1.5 minutes
    minLiters = 1.0,
    vehicleDistance = 7.0,      -- player to vehicle, checked on the server
    stationMargin = 6.0,        -- extra metres around a station's radius before a fill is cut off
    maxSessionSeconds = 240,
    watchdogMs = 1000,
}

-- Fuel orders. Both ways can be on at once; the tablet lets whoever orders pick one.
--   direct  the supplier brings it after a delay, for a surcharge per litre
--   tanker  a staff member drives a tanker from the depot to the station, at the plain wholesale price
Config.Supply = {
    wholesalePrice = 2.20,      -- per litre, paid from the station balance
    minOrder = 500,
    maxOrder = 20000,

    direct = {
        enabled = true,
        delayMinutes = 8,
        surchargePerLiter = 0.45,   -- on top of the wholesale price, for having it brought
    },

    tanker = {
        enabled = true,
        truck = 'phantom',
        trailer = 'tanker',
        -- Elysian Island, the open lot by the container terminal at the Port of Los Santos, facing west. depot is
        -- where the GPS leads; the rig comes out at the first of spawnSpots that is clear (no vehicle, no object,
        -- level ground), trying them in order. Stand on a spot facing the way the truck should, /fuelco_pos.
        depot = vector4(1190.5, -3204.4, 5.9, 90.0),
        spawnSpots = {
            vector4(1190.5, -3204.4, 5.9, 90.0),    -- 23 m forward of the first spot: open lot, well clear of the stairs
            vector4(1184.5, -3212.4, 5.9, 90.0),
            vector4(1184.5, -3196.4, 5.9, 90.0),
        },
        trailerOffset = -12.0,      -- metres behind the truck
        spawnRadius = 150.0,        -- the rig is brought out when the driver gets this close to the depot
        maxLoad = 12000,            -- litres per trip, bigger orders can't be picked up
        timeoutMinutes = 30,        -- from pickup to unloading
        claimHoldMinutes = 20,      -- a driver who disconnects or is caught by a restart keeps the run this long
        unloadRadius = 14.0,        -- the trailer must be this close to the station's unload spot
        -- Unloading: take the hose from the trailer's valve, connect it to the station's underground fill point,
        -- open the valve. The fill point is a station's `fillPoint = vector3(...)` in Config.Stations, or the unload
        -- spot moved by fillOffset. Stand on the fill cap and use /fuelco_pos to set one.
        unloadRate = 27,            -- litres a second while the valve is open (2,000 L in about 75 s)
        hoseLength = 10.0,          -- the unloading hose
        fillOffset = vector3(4.0, 0.0, 0.0),
        fillProps = { 'prop_fire_hydrant_2', 'prop_fire_hydrant_1' },  -- the first that exists marks the fill point
        collectAfterSeconds = 120,  -- after the run, a company driver collects the rig this long after you get out
        collectModel = 's_m_y_dockwork_01',
        leaveTruckSeconds = 120,    -- the driver may be out of the truck this long (not while unloading)
        detachSeconds = 60,         -- and the trailer off the hitch this long, before the run fails
        driverPay = 350,            -- paid from the station balance to the driver on delivery, 0 = off
        refundOnCancel = 0.85,      -- part of the order cost back to the station when a run on the road is cancelled
        refundOnFail = 0.50,        -- same, for a failed run whose policy below is 'refund'
        -- what happens when a run goes wrong:
        --   'requeue' back to waiting at the depot, nothing lost   'direct' turned into direct delivery (surcharge paid)
        --   'refund'  the order ends, refundOnFail of the cost comes back
        onFail = {
            trailer = 'requeue',    -- the trailer was lost or left off the hitch
            truck = 'direct',       -- the truck was destroyed
            left = 'requeue',       -- the driver left the truck for too long
            died = 'requeue',       -- the driver died
            timeout = 'direct',     -- out of time
        },
        plate = 'FUELCO',           -- prefix, the order number is added
        -- Keys for the truck.
        --   'qb'    qb-vehiclekeys: the server gives them (exports['qb-vehiclekeys']:GiveKeys(src, plate)), and the
        --           driver's game adds them too ('qb-vehiclekeys:client:AddKeys'), with the plate read off the truck.
        --           Not 'vehiclekeys:client:SetOwner': on many servers that asks for a lockpick.
        --   'qbx'   qbx_vehiclekeys and other ox-style scripts: exports[serverResource][serverExport](src, vehicle)
        --   'event' your own client event, called with the plate;  'none'
        -- The truck's doors are unlocked for the driver whatever the mode.
        keys = {
            mode = 'qb',
            clientEvent = 'qb-vehiclekeys:client:AddKeys',  -- 'qb' and 'event': called with the plate
            serverResource = 'qb-vehiclekeys',              -- 'qb': GiveKeys(src, plate); 'qbx': GiveKeys(src, vehicle)
            serverExport = 'GiveKeys',
        },
    },
}

Config.Ownership = {
    handoverDistance = 5.0,     -- hiring and handing a station over: the other player stands this close and accepts
    maxPerPlayer = 2,
    purchaseAccount = 'bank',
    stateRefund = 0.60,         -- part of the purchase price paid back when selling to the state, 0 = can't sell to the state
    allowListing = true,        -- owners can list their station for other players
    listingMin = 10000,
    listingMax = 5000000,
    allowTransfer = true,
    startStockAtCost = true,    -- the starting stock is valued at the wholesale price for cost reports
}

-- What each role may do. The owner can always do everything.
Config.Roles = {
    order = { 'owner', 'manager', 'employee' },
    manager = {
        setPrice = true, orderStock = true, deliver = true, managePromos = true, upgrade = false,
        withdraw = false, deposit = true, manageStaff = true, viewReports = true, transfer = false, sell = false,
    },
    employee = {
        setPrice = false, orderStock = false, deliver = true, managePromos = false, upgrade = false,
        withdraw = false, deposit = false, manageStaff = false, viewReports = false, transfer = false, sell = false,
    },
}

-- Robbing a station's safe (off by default). Use the item (a drill) at the safe behind an owned station's
-- clerk. The server checks everything: police on duty, the owner or staff online, the cooldowns (kept across
-- restarts), the item, and that the robber stays at the safe for the whole drill.
Config.Robbery = {
    enabled = false,            -- off on a fresh install: an owner's money shouldn't vanish by surprise. Turn it on deliberately.
    item = 'drill',
    useItem = true,             -- using the item at an office starts it; false if another script already uses this item
    consumeItem = false,        -- true: the drill is used up when the robbery starts
    itemLabel = 'drill',        -- what the "you need a ..." message calls it
    minPolice = 3,
    requireOnline = true,       -- the owner or a staff member must be on the server; nobody's safe is robbed while they sleep
    policeJobs = { 'police' },  -- job names that count, on duty only
    seconds = 90,               -- how long the drilling takes
    maxDistance = 2.5,          -- from the safe, checked by the server the whole time the drill runs
    graceSeconds = 15,          -- after the drill time, the robbery must be finished within this or it lapses
    -- the safe: a prop in each office, this far from the clerk (metres right and forward, in the clerk's facing).
    -- Give a station its own spot with `safe = vector4(x, y, z, heading)` in Config.Stations.
    safeModel = 'p_v_43_safe_s',
    safeOffset = vector3(0.0, -1.4, 0.0),
    safeHeading = 180.0,
    percent = 35,               -- of what the safe holds
    cap = 25000,                -- at most this much per robbery
    minTake = 500,              -- a safe that would give less isn't worth breaking into
    cooldownMinutes = 60,       -- per station, from the moment a robbery starts
    playerCooldownMinutes = 20, -- per character, after it ends
    reward = { kind = 'cash' }, -- 'cash', or { kind = 'item', item = 'markedbills', meta = 'worth' } for marked bills
    -- who hears about it. 'qb': every on-duty police officer gets a notice and a blip (from the server);
    -- 'ps-dispatch' or 'cd_dispatch': their alert, raised from the robber's game; 'none'.
    dispatch = 'qb',
    blip = { sprite = 161, color = 1, scale = 1.2, seconds = 90 },
    -- a skill check before the drill finishes: a resource and export that return true or false. nil = none.
    minigame = { resource = nil, export = nil },
}

-- The station safe (the station account). Who may use it comes from the withdraw and deposit permissions
-- above; the owner always may. Money moves between the player's own accounts and the station's.
Config.Safe = {
    officeOnly = true,          -- deposits and withdrawals only at the station's office; the tablet shows the balance
    accounts = { 'cash', 'bank' },  -- where deposits come from and withdrawals go
    maxPerTransaction = 250000,     -- the most one deposit or withdrawal can move
}
Config.MaxStaff = 12

Config.Promos = {
    minPrice = 2.00,            -- no promotion can sell below this per litre
    blockBelowCost = false,     -- true = a promotion can't go under the average cost of the stock
    maxPercent = 60,
    overlap = 'block',          -- 'block' no two promos can overlap, 'best' the lowest price wins, 'latest' the newest wins
    maxPerStation = 6,          -- scheduled + active
    maxDurationHours = 24 * 14,
    maxStartDays = 30,          -- a scheduled promotion starts at most this many days ahead
    nameMaxLength = 28,
}

-- The management tablet is an inventory item. Owners get one with the station; a lost one is bought again at the office.
Config.Tablet = {
    item = 'fuelco_tablet',
    registerItem = true,        -- add the item to qb-core at start if it isn't in shared/items.lua yet
    requireItem = true,         -- the server only opens management for players who carry the item
    replacementPrice = 5000,
    replacementAccount = 'bank',
    replacementRoles = { 'owner', 'manager' },
    replacementPayTo = 'none',  -- 'none' takes the money out of the economy, 'station' puts it in the station account
    command = '',               -- e.g. 'stationtablet'; empty turns it off
    commandAdminOnly = true,
    remote = true,              -- false = management only works at the office
    activityRows = 40,
    lowAlarm = 0.20,            -- the tablet raises a stock-low alarm under this share of the tank
}

-- How each brand looks on the office terminal, the tablet and the pumps. A station uses the entry that
-- matches its brand in Config.Stations; add your own brand here. accent is the one colour on every screen,
-- deep is its shade for pressed keys and the crown, ink is the text colour on top of the accent.
Config.Brands = {
    RON = { accent = '#ff6a14', deep = '#c94a05', ink = '#140a04' },
    LTD = { accent = '#35c25a', deep = '#1f8a3a', ink = '#06140a' },
    XERO = { accent = '#2f8cff', deep = '#175fc0', ink = '#050d1a' },
    ['GLOBE OIL'] = { accent = '#ffc21a', deep = '#c48f00', ink = '#121212' },
    FUEL = { accent = '#f5a524', deep = '#b8740a', ink = '#121212' },   -- pumps outside every station
}

-- Station upgrades. Paid from the station account, one level at a time. Each track lists its levels
-- in order: cost and the value at that level. `requires` names other tracks and the level they need.
Config.Upgrades = {
    tank = {        -- extra tank capacity, % of the base
        icon = 'stock',
        levels = { { cost = 15000, value = 10 }, { cost = 30000, value = 25 }, { cost = 60000, value = 40 }, { cost = 100000, value = 60 }, { cost = 160000, value = 80 } },
    },
    supplier = {    -- discount on the wholesale price, %
        icon = 'truck',
        levels = { { cost = 20000, value = 3 }, { cost = 40000, value = 6 }, { cost = 70000, value = 9 }, { cost = 110000, value = 12 }, { cost = 160000, value = 15 } },
    },
    logistics = {   -- direct orders arrive faster and tanker drivers earn more, %
        icon = 'truck',
        levels = { { cost = 12000, value = 15 }, { cost = 25000, value = 30 }, { cost = 45000, value = 45 }, { cost = 70000, value = 60 } },
    },
    pumps = {       -- faster flow at the pumps, %
        icon = 'pump',
        levels = { { cost = 18000, value = 15 }, { cost = 36000, value = 30 }, { cost = 60000, value = 50 }, { cost = 90000, value = 75 } },
    },
    marketing = {   -- extra promotion slots; level 1 also unlocks promotions that start later
        icon = 'promos',
        levels = { { cost = 10000, value = 1 }, { cost = 25000, value = 2 }, { cost = 45000, value = 4 } },
    },
    team = {        -- extra staff slots
        icon = 'staff',
        levels = { { cost = 8000, value = 3 }, { cost = 20000, value = 6 }, { cost = 40000, value = 10 } },
    },
    loyalty = {     -- discount for regulars, %
        icon = 'promos',
        requires = { marketing = 1 },
        levels = { { cost = 25000, value = 2 }, { cost = 50000, value = 4 }, { cost = 90000, value = 6 } },
    },
    automation = {  -- reorders on its own when the tank runs low
        icon = 'operations',
        requires = { logistics = 2 },
        levels = { { cost = 60000, value = 1 } },
    },
    shop = {        -- jerry cans sold at this station
        icon = 'can',
        levels = { { cost = 15000, value = 1 } },
    },
    analytics = {   -- 30 day and all time reports, full activity log
        icon = 'overview',
        levels = { { cost = 20000, value = 1 } },
    },
}

Config.UpgradeOrder = { 'tank', 'supplier', 'logistics', 'pumps', 'marketing', 'team', 'loyalty', 'automation', 'shop', 'analytics' }

Config.Loyalty = {
    fills = 5,                  -- fills at this station in the last `days` days make a customer a regular
    days = 7,
}

Config.AutoReorder = {
    below = 0.20,               -- reorder when stock plus fuel on order is under this share of the tank
    upTo = 0.80,                -- and order enough to reach this share
    checkSeconds = 60,
}

Config.Logs = {
    keepDays = 60,              -- older transactions and finished sessions are deleted on start, 0 = keep forever
}

-- Calls per window, per player. Anything above is dropped.
Config.RateLimit = {
    default = { count = 8, windowMs = 4000 },
    ['fill:start'] = { count = 2, windowMs = 3000 },
    ['fill:stop'] = { count = 4, windowMs = 2000 },
    ['office:buy'] = { count = 2, windowMs = 5000 },
    ['promo:preview'] = { count = 12, windowMs = 4000 },
    ['office:tablet'] = { count = 1, windowMs = 5000 },
    ['upgrade:buy'] = { count = 2, windowMs = 3000 },
    ['safe:deposit'] = { count = 2, windowMs = 3000 },
    ['balance:withdraw'] = { count = 2, windowMs = 3000 },
    ['can:buy'] = { count = 2, windowMs = 3000 },
    ['can:refill'] = { count = 2, windowMs = 3000 },
    ['can:pour'] = { count = 2, windowMs = 2000 },
    ['robbery:start'] = { count = 1, windowMs = 3000 },
    ['robbery:finish'] = { count = 2, windowMs = 3000 },
}

Config.Admin = {
    ace = 'pixelfuelco.admin',
    commands = {
        list = 'fuelco_list',
        info = 'fuelco_info',
        reset = 'fuelco_reset',
        setStock = 'fuelco_setstock',
        position = 'fuelco_pos',
        pumps = 'fuelco_pumps',         -- in a station: prints its pump positions, for a pumps = { ... } list
        setFuel = 'setfuel',
        upgrades = 'fuelco_upgrades',   -- /fuelco_upgrades [station] [track level] to inspect or set, 'reset' to clear
    },
}

-- Event and state names, in case they clash with something.
Config.Names = {
    rpc = 'pixel-fuelco:rpc',
    reply = 'pixel-fuelco:reply',
    push = 'pixel-fuelco:push',
    stateKey = 'pixel-fuelco:stations',
    saleEvent = 'pixel-fuelco:sale',            -- server event: stationId, liters, total, src
    ownerEvent = 'pixel-fuelco:ownerChanged',   -- server event: stationId, newCitizenId or nil
    playerLoaded = 'QBCore:Server:PlayerLoaded',
    clientLoaded = 'QBCore:Client:OnPlayerLoaded',
    fuelUsed = 'pixel-fuelco:fuel:used',        -- client to server: litres burnt
    fuelSet = 'pixel-fuelco:fuel:set',          -- client to server: SetFuel from another script
}

-- Every GTA gas station. id must be unique and never change, it is the database key.
--   center/radius  the pump area. Fills only work inside it.
--   office         where the clerk stands (x, y, z, heading)
--   price          purchase price
--   capacity       litres the underground tank holds
--   startStock     litres the buyer gets with the station
Config.Stations = {
    { id = 'davis_ron', label = 'Davis Avenue', brand = 'RON', center = vector3(176.63, -1562.03, 29.26), radius = 22.0,
      office = vector4(167.06, -1553.56, 29.26, 220.44), price = 210000, capacity = 18000, startStock = 2500 },
    -- Any station may list its pumps (`pumps = { vector3(...), ... }`, printed by /fuelco_pumps): then only those
    -- spots sell. Without a list the server accepts a pump point inside the station's area next to the player.
    { id = 'grove_ltd', label = 'Grove Street', brand = 'LTD', center = vector3(-70.21, -1761.79, 29.53), radius = 24.0,
      office = vector4(-40.94, -1751.70, 29.42, 140.72), price = 240000, capacity = 20000, startStock = 3000 },
    { id = 'dutchlondon_xero', label = 'Dutch London', brand = 'XERO', center = vector3(-526.02, -1211.00, 18.18), radius = 24.0,
      office = vector4(-531.20, -1220.83, 18.45, 335.73), price = 230000, capacity = 20000, startStock = 3000 },
    { id = 'littleseoul_ltd', label = 'Little Seoul', brand = 'LTD', center = vector3(-724.62, -935.16, 19.21), radius = 26.0,
      office = vector4(-705.66, -905.04, 19.22, 179.46), price = 280000, capacity = 24000, startStock = 3500 },
    { id = 'strawberry_xero', label = 'Strawberry Avenue', brand = 'XERO', center = vector3(265.65, -1261.31, 29.29), radius = 26.0,
      office = vector4(288.83, -1267.01, 29.44, 93.81), price = 260000, capacity = 22000, startStock = 3000 },
    { id = 'popular_ron', label = 'Popular Street', brand = 'RON', center = vector3(819.65, -1028.85, 26.40), radius = 22.0,
      office = vector4(816.42, -1040.51, 26.75, 2.07), price = 200000, capacity = 16000, startStock = 2500 },
    { id = 'capital_ron', label = 'Capital Boulevard', brand = 'RON', center = vector3(1208.95, -1402.57, 35.22), radius = 20.0,
      office = vector4(1211.13, -1389.18, 35.38, 177.39), price = 180000, capacity = 14000, startStock = 2000 },
    { id = 'mirrorpark_ltd', label = 'Mirror Park', brand = 'LTD', center = vector3(1181.38, -330.85, 69.32), radius = 24.0,
      office = vector4(1163.64, -314.21, 69.21, 190.92), price = 250000, capacity = 20000, startStock = 3000 },
    { id = 'clinton_globe', label = 'Clinton Avenue', brand = 'GLOBE OIL', center = vector3(620.84, 269.10, 103.09), radius = 24.0,
      office = vector4(642.08, 260.59, 103.30, 61.39), price = 240000, capacity = 20000, startStock = 3000 },
    { id = 'rockford_ron', label = 'North Rockford', brand = 'RON', center = vector3(-1437.62, -276.75, 46.21), radius = 24.0,
      office = vector4(-1428.40, -268.69, 46.21, 132.94), price = 270000, capacity = 22000, startStock = 3000 },
    { id = 'greatocean_xero', label = 'Great Ocean Highway', brand = 'XERO', center = vector3(-2096.24, -320.29, 13.17), radius = 28.0,
      office = vector4(-2074.28, -327.22, 13.32, 132.94), price = 260000, capacity = 24000, startStock = 3000 },
    { id = 'altastreet_globe', label = 'Alta Street', brand = 'GLOBE OIL', center = vector3(-319.29, -1471.72, 30.55), radius = 26.0,
      office = vector4(-342.37, -1482.97, 30.71, 273.47), price = 230000, capacity = 20000, startStock = 3000 },
    { id = 'richman_ltd', label = 'Richman Glen', brand = 'LTD', center = vector3(-1800.38, 803.66, 138.65), radius = 24.0,
      office = vector4(-1825.33, 800.96, 138.10, 220.96), price = 220000, capacity = 18000, startStock = 2500 },
    { id = 'palomino_ron', label = 'Palomino Freeway', brand = 'RON', center = vector3(2581.32, 362.04, 108.47), radius = 24.0,
      office = vector4(2559.36, 373.68, 108.62, 272.20), price = 190000, capacity = 20000, startStock = 2500 },
    { id = 'route68_ron', label = 'Route 68 West', brand = 'RON', center = vector3(-2555.00, 2334.40, 33.08), radius = 24.0,
      office = vector4(-2544.04, 2316.15, 33.22, 2.50), price = 160000, capacity = 16000, startStock = 2000 },
    { id = 'route68_xero', label = 'Route 68', brand = 'XERO', center = vector3(49.42, 2778.79, 58.04), radius = 20.0,
      office = vector4(46.53, 2789.05, 57.88, 143.93), price = 140000, capacity = 12000, startStock = 2000 },
    { id = 'route68_workshop', label = 'Route 68 Workshop', brand = 'GLOBE OIL', center = vector3(263.89, 2606.46, 44.98), radius = 18.0,
      office = vector4(265.89, 2598.30, 44.84, 9.88), price = 120000, capacity = 10000, startStock = 1500 },
    { id = 'route68_globe', label = 'Route 68 East', brand = 'GLOBE OIL', center = vector3(1039.96, 2671.13, 39.55), radius = 24.0,
      office = vector4(1039.44, 2664.37, 39.55, 10.07), price = 150000, capacity = 14000, startStock = 2000 },
    { id = 'harmony_globe', label = 'Harmony', brand = 'GLOBE OIL', center = vector3(1207.26, 2660.18, 37.90), radius = 18.0,
      office = vector4(1201.68, 2655.24, 37.85, 322.97), price = 130000, capacity = 12000, startStock = 1500 },
    { id = 'rexsdiner_globe', label = 'Rex\'s Diner', brand = 'GLOBE OIL', center = vector3(2539.69, 2594.19, 37.94), radius = 18.0,
      office = vector4(2545.02, 2591.72, 37.96, 113.52), price = 120000, capacity = 10000, startStock = 1500 },
    { id = 'senora_xero', label = 'Senora Freeway', brand = 'XERO', center = vector3(2679.86, 3263.95, 55.24), radius = 22.0,
      office = vector4(2673.98, 3266.87, 55.24, 240.90), price = 170000, capacity = 18000, startStock = 2500 },
    { id = 'sandy_xero', label = 'Sandy Shores', brand = 'XERO', center = vector3(2005.06, 3773.89, 32.40), radius = 22.0,
      office = vector4(2001.33, 3779.87, 32.18, 211.44), price = 150000, capacity = 14000, startStock = 2000 },
    { id = 'sandy_globe', label = 'Sandy Shores Airfield', brand = 'GLOBE OIL', center = vector3(1784.32, 3330.55, 41.25), radius = 20.0,
      office = vector4(1776.57, 3327.36, 41.43, 297.57), price = 140000, capacity = 12000, startStock = 2000 },
    { id = 'grapeseed_ltd', label = 'Grapeseed', brand = 'LTD', center = vector3(1687.16, 4929.39, 42.08), radius = 22.0,
      office = vector4(1704.59, 4917.50, 42.06, 52.16), price = 140000, capacity = 12000, startStock = 2000 },
    { id = 'paleto_globe', label = 'Paleto Highway', brand = 'GLOBE OIL', center = vector3(1701.31, 6416.03, 32.76), radius = 20.0,
      office = vector4(1698.62, 6425.84, 32.76, 156.61), price = 150000, capacity = 14000, startStock = 2000 },
    { id = 'paleto_ron', label = 'Paleto Bay', brand = 'RON', center = vector3(179.86, 6602.84, 31.87), radius = 26.0,
      office = vector4(170.44, 6633.74, 31.59, 221.95), price = 170000, capacity = 16000, startStock = 2500 },
    { id = 'paleto_xero', label = 'Paleto Boulevard', brand = 'XERO', center = vector3(-94.46, 6419.59, 31.49), radius = 22.0,
      office = vector4(-93.02, 6410.11, 31.64, 49.19), price = 160000, capacity = 14000, startStock = 2000 },
}
