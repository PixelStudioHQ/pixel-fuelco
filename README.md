<p align="center"><img src="media/cover.jpg" alt="Pixel FuelCo" width="100%"></p>

# Pixel FuelCo

A complete fuel system with player-owned gas stations. Free FiveM resource by **Pixel Studio** for QBCore and oxmysql.

- Download: [github.com/PixelStudioHQ/pixel-fuelco](https://github.com/PixelStudioHQ/pixel-fuelco/releases)
- Support and updates: [discord.gg/H56VkFnpqe](https://discord.gg/H56VkFnpqe)

It's free and open source, and it stays free: run it on your own servers, change anything you like, keep the Pixel Studio credits, and do not resell it ([LICENSE](LICENSE)). A paid add-on may come later; it would plug in through the public exports described in [Extending FuelCo](#extending-fuelco) and never be needed for anything in this resource.

FuelCo replaces your fuel script. Vehicles burn fuel while driving, every pump in the map has a payment terminal, and the 27 GTA gas stations can be bought and run by players: price, stock, deliveries, promotions, staff and upgrades, from a management tablet that lives in their inventory.

Scripts that call `exports['LegacyFuel']:GetFuel(vehicle)` (garages, HUDs, job scripts, mechanics) keep working without edits.

## At a glance

- Buy and run any of the 27 GTA gas stations, in four brands: RON, LTD, Xero and Globe Oil.
- Real refuelling: take the nozzle, put it in the car, watch the litres count, hang it back up.
- Restock by direct delivery, or drive the tanker yourself and unload it by hose.
- A management tablet: prices, promotions, 10 upgrades, staff roles and the station safe.
- A complete fuel system that replaces your old one; garages, HUDs and other scripts keep working.
- Server-side money and fuel, so cheaters can't give themselves fuel or cash.
- Safe robberies, aviation fuel and Discord logs, each one optional.
- English and Arabic, with right-to-left screens.

## Quick start

1. Download the latest release and put `pixel-fuelco` in your `resources`.
2. Stop your old fuel script (qb-fuel, LegacyFuel, cdn-fuel, ps-fuel, lj-fuel or ox_fuel).
3. Add `ensure pixel-fuelco` to `server.cfg` after qb-core, oxmysql and your inventory. The database tables are created on first start.
4. Add the tablet item to your inventory (see [Install](#install)), restart, and buy your first station.

Everything below is the full reference.

## Features

- **Fuel system.**
  - The level lives in the vehicle state bag `fuel` (0–100, like ox_fuel), mirrored to the `_FUEL_LEVEL` decor and the game's own fuel level, so HUDs that read any of them keep working.
  - Burn is worked out on the driver's client from revs and throttle, with class and model multipliers. The engine cuts out when the tank is empty.
  - One loop, only while you drive, checking once a second. The driver reports what was burnt every 5 seconds or every 0.5 L.
  - **The server owns the level.** See [What a client can do to fuel](#what-a-client-can-do-to-fuel). In short: only the server raises fuel, only the driver lowers it, and a client sets a vehicle's level once, at spawn.
  - Electric models never burn fuel and the pumps refuse them (configurable).
- **Drop-in compatibility.** `GetFuel` / `SetFuel` answer under the names `LegacyFuel`, `cdn-fuel`, `ps-fuel`, `lj-fuel` and `qb-fuel`, on the client and the server. ox_fuel's state bag and its `ox_fuel:setFuel` event work too.
- **Every station pump sells fuel.** Owned stations use the owner's price and stock; the rest sell at the state price. The server works out the station from where the player stands and checks there is a pump within reach, so a fill or a jerry can is never bought from anywhere else. Pumps outside the 27 stations are off by default (`Config.Pump.anywhere`); list them in `Config.Pump.loosePumps` to sell there.
- **Aviation fuel** (off by default, `Config.Aviation`). Pads at LSIA, the Sandy Shores airfield, McKenzie Field and two helipads sell fuel to helicopters and planes at the state's aviation price. With the pads on, aircraft burn fuel again; with them off, they don't, since nothing could refuel them. Boats never burn.
- **The nozzle, for real** (`Config.Pump.nozzleFlow`, on by default):
  1. You pay or set the amount at the terminal, and the terminal closes.
  2. You take the nozzle (the hose runs from the pump to your hand) and walk to the car's filler cap, found from the car's own cap bone.
  3. Press E to put it in. Fuel runs only from then on; the litres and money count up on screen, and you can walk around within the hose's reach.
  4. When it stops (the amount, full, or E at the car), take the nozzle out and hang it back on the pump. The receipt comes up there.

  What can go wrong is handled:
  - Walking off with the nozzle, or not putting it in within 60 s: the nozzle goes back and everything is refunded.
  - Driving off with it in: the hose snaps and you pay for what went in.
  - Not hanging it up within 30 s: it goes back on its own.
  - Dying or getting in a car: everything is cleaned up and settled once.

  The server decides when fuel flows: it checks the cap is on the paid-for car, the player is at it, and it's within the hose of the pump. `nozzleFlow = false` brings back fuel running the moment Start is pressed.
- **Pump terminal.** By default a compact pump in the bottom corner (bottom left in Arabic), about a third of the screen, so the car stays in view. It has the LCD sale and litres, amount or full tank, quick amounts, cash or bank, Start/Stop and why Start is off. `Config.Pump.ui = 'full'` brings the whole dispenser back: segment LCD with status flags, rubber keypad, condition lamps and a printed receipt. The engine must be off. Optional nozzle and hose; walking away stops the fill.
- **Safe robbery** (`Config.Robbery`, **off by default**). Every owned station's office gets a safe prop behind the clerk. A robber uses a drill on it.
  - **Before it starts:** enough police on duty, the owner or a staff member online, and the station's and the robber's cooldowns. Cooldowns are kept in the database, so a restart doesn't reset them.
  - **During the drill:** the clerk puts their hands up. The server checks every 1.5 seconds that the robber is still at the safe and alive. Walking away, dying, or letting the time plus 15 seconds pass ends it with nothing.
  - **The payout:** a capped share of the safe, taken once from the owner it started with.
  - **Alerts:** police get a notice and a blip from the server (or a ps-dispatch or cd_dispatch alert), and the owner is told.
- **Discord logs** (`config_server.lua`). Purchases and sales, safe moves, upgrades, orders and deliveries, promotions, staff, admin commands, robberies and refused cheating attempts. They go out as embeds in batches, within Discord's rate limit, and the webhook never leaves the server.
- **Jerry cans.** Buy one at a pump, refill it, and pour it into a vehicle. The litres in the can are tracked on the server.
- **Station ownership.** Buy a station at its office. The purchase is atomic: two players clicking at once can't both get it. Sell it back to the state, list it for other players, or transfer it.
- **Management tablet (inventory item).** A legendary item you get with the station. Lost it? Buy a new one at your office.
  - **Overview**: stock with the "Order fuel" button next to its gauge, price per litre, today's sales and gross profit, the last 7 days, recent activity.
  - **Stock**: order fuel by direct delivery or tanker pickup, and follow every order with its next step, a Set GPS button and a switch to direct.
  - **Promotions**: percent off or a fixed price, start and end, usage limit, live price and margin preview, manual stop.
  - **Upgrades**: ten upgrade tracks (below).
  - **Operations**: station account, the station safe (deposit and withdraw, cash or bank), revenue / cost of fuel sold / gross profit, ownership, activity log.
  - **Staff**: hire, change roles, remove; role permissions on demand.
- **Station upgrades.** Paid from the station account, one level at a time, all applied on the server.

  | Track | What it does |
  |---|---|
  | Tank | Bigger underground tank (up to +80%) |
  | Supplier deal | Wholesale discount (up to 15%) |
  | Logistics | Direct orders arrive faster, tanker drivers earn more |
  | Pumps | Faster flow at the pumps |
  | Marketing | More promotion slots; level 1 unlocks promotions that start later |
  | Team | More staff slots |
  | Loyalty | Regulars (5 fills in 7 days) get a discount on top of any price |
  | Automation | Reorders on its own when the tank runs low (needs Logistics 2) |
  | Shop | The station sells jerry cans |
  | Analytics | 30-day and all-time reports, full activity log |

- **Real accounting.** Cost of fuel sold uses the weighted average cost of the stock.
- **Supply, chosen per order.**
  - *Direct delivery* costs more per litre and arrives after a countdown.
  - *Tanker pickup* is at the wholesale price. A staff member takes the run: GPS and a blip to the depot, the rig spawns on arrival with keys, hitch the trailer, drive to the station and park at the marked unload spot. Then unload by hand: take the hose from the valve at the back of the trailer, connect it at the station's tank fill point, open the valve, close it when the fuel is in, disconnect, and put the hose back. The stock rises with the litres that actually ran. After the run the rig stays with the driver; park it aside and a company driver collects it about two minutes later.
  - Either way can be switched off. Each failure (trailer lost, truck destroyed, driver out too long or knocked out, timeout) follows its own policy: requeue, switch to direct, or refund.
  - Orders survive restarts and disconnects: direct orders keep their clock, a run on the road goes back to the depot and is held for its driver, who gets the objective back on rejoin.
- **Station safe.** Deposit into or withdraw from the station account with your own cash or bank. With `Config.Safe.officeOnly` (on by default), money only moves at the station's office; the tablet shows the balance. Owner plus the roles allowed in `Config.Roles`; whole amounts only, a per-transaction cap, rate-limited and logged.
- **Hiring and handing a station over** happen in person: pick a player standing next to you, and they accept on their own screen within 30 seconds.
- **Charged exactly once, for what went in.** See [How a fill is paid](#how-a-fill-is-paid).
- **Branded hardware.** Each station shows its lore brand (RON, LTD, Xero, Globe Oil) on a wall terminal at the office, a rugged tablet and a steel dispenser with a segment LCD. The colours come from `Config.Brands`. The office terminal's six keys (F1 Management, F2 Tablet, F3 Set price, F4 Order fuel, F5 Sell / transfer, F6 Exit) work with the mouse or the keyboard, and keys a role can't use are greyed out with the reason.
- **Screens that explain themselves.** The tablet's Overview is a live process diagram: supply, inlet, tank with its alarm levels, and the forecourt. A low tank raises an alarm. The pump lights a lamp for each start condition and says why Start is blocked.
- **Two bundled faces**, Big Shoulders Display for figures and Alexandria for words (Latin and Arabic), so it works offline. Full right-to-left layouts.

## Requirements

- [qb-core](https://github.com/qbcore-framework/qb-core) and [qb-inventory](https://github.com/qbcore-framework/qb-inventory), or ox_inventory
- [oxmysql](https://github.com/overextended/oxmysql)
- OneSync
- Optional: [qb-target](https://github.com/qbcore-framework/qb-target)

## Install

1. **Get the resource.** Download the latest release from [GitHub](https://github.com/PixelStudioHQ/pixel-fuelco/releases).
2. **Stop your old fuel script.** Remove `qb-fuel`, `LegacyFuel`, `cdn-fuel`, `ps-fuel`, `lj-fuel` or `ox_fuel` from your resources (or move it out of any `ensure [folder]`). Nothing else needs editing: scripts that call the old name are answered by FuelCo. If one is still running, the console says so at start.
3. Put `pixel-fuelco` in your `resources` and add it to `server.cfg` after qb-core, oxmysql and your inventory:
   ```cfg
   ensure pixel-fuelco
   add_ace group.admin pixelfuelco.admin allow
   ```
4. **The tablet item.**
   - **qb-inventory**: FuelCo registers `fuelco_tablet` with qb-core on start (`Config.Tablet.registerItem`). If your qb-core has no `AddItem` export, add it to `qb-core/shared/items.lua`:
     ```lua
     fuelco_tablet = { name = 'fuelco_tablet', label = 'FuelCo Command Tablet', weight = 800, type = 'item', image = 'fuelco_tablet.png', unique = true, useable = true, shouldClose = true, description = 'Legendary. Rugged field tablet issued to gas station owners. Runs stock, prices, promotions, staff and upgrades.' },
     ```
     Copy `images/fuelco_tablet.png` to `qb-inventory/html/images/`.
   - **ox_inventory**: add to `ox_inventory/data/items.lua` and copy the image to `ox_inventory/web/images/`:
     ```lua
     ['fuelco_tablet'] = {
         label = 'FuelCo Command Tablet', weight = 800, stack = false, close = true,
         description = 'Legendary. Rugged field tablet issued to gas station owners.',
         client = { export = 'pixel-fuelco.useTablet' },
     },
     ```
5. **The drill (only if you turn robberies on).** FuelCo makes `Config.Robbery.item` usable on qb-core. If another script already uses that item, set `Config.Robbery.useItem = false`; robbers then use the target option on the safe (qb-target only shows it to players carrying the item). On **ox_inventory**, add:
   ```lua
   ['drill'] = { label = 'Drill', weight = 3000, stack = false, close = true, client = { export = 'pixel-fuelco.useDrill' } },
   ```
6. Open `config.lua` and set `Config.Locale`, the prices and the supply options. Put a Discord webhook in `config_server.lua` if you want logs.

The tables are created on the first start. If your database user can't create tables, run `install.sql` once.

### Garages and saved fuel

Garages save `GetFuel(vehicle)` when you park and set the saved level again when you take the car out. Two ways work:

- **On the server (best).** Spawn the car on the server (`CreateVehicleServerSetter` or your framework's server spawn) and call `exports['pixel-fuelco']:SetFuel(vehicle, saved)` there. The server's word is final; the client can't change it afterwards except by driving.
- **On the client (most garages today).** `exports['LegacyFuel']:SetFuel(vehicle, saved)` (or any of the old names) right after the spawn. The server takes it once, in the first 15 seconds it knows the car (`Config.Fuel.newVehicleGraceMs`), from the driver or the player standing next to the empty car. If the server already set a level, the client may only bring it down (a saved half tank on a car that spawned full).

### What a client can do to fuel

| | Who | Limit |
|---|---|---|
| Set a vehicle's first level | Its driver, or the player who owns it on the network or stands within 3 m while nobody drives | Once, in the first 15 s the server knows it. Never up after the server set it |
| Lower the level | The driver only | No faster than the thirstiest class can burn, over at most the last minute; one change a second |
| Report fuel burnt | The driver only | Capped by the time since the last report |
| Raise the level | Nobody | The server raises it: a fill, a jerry can, an admin, or another resource through the server export |
| Write the `fuel` state bag | The entity's network owner (FiveM's rule) | Judged by the rules above; a raise is put back |

Scripts that add fuel (mechanics, admin menus, job refuels) call `exports['pixel-fuelco']:SetFuel(vehicle, level)` **on the server**. That's the supported way: FuelCo records the level first, then writes the state bag. A server script that must write `Entity(vehicle).state.fuel` itself calls `exports['pixel-fuelco']:MarkServerWrite(vehicle, level)` just before, with the same level. FiveM marks server writes as replicated too, so without that call FuelCo treats the write like a client's and puts a raise back. A resource whose client side must raise a level can ask once per vehicle from its server side with `exports['pixel-fuelco']:AllowFuelRaise(source, netId)`; it has to be listed in `Config.Fuel.trustedSetters`, and each character gets `trustedPerHour` of them. Anything a client sends to name a "trusted" script is ignored.

After a resource restart, every vehicle already out keeps the level in its state bag, so the first write from a client after the restart is judged against it instead of being taken as new.

## Compatibility names

| Name | Covered | Checked against |
|---|---|---|
| `LegacyFuel` | `GetFuel(vehicle)`, `SetFuel(vehicle, level)` | LegacyFuel source (exports and the `_FUEL_LEVEL` decor) |
| `cdn-fuel` | same | cdn-fuel source |
| `ps-fuel` | same | ps-fuel source |
| `qb-fuel` | same | qb-fuel source |
| `lj-fuel` | same | LegacyFuel fork with the same signature |
| `ox_fuel` | state bag `fuel`, `TriggerServerEvent('ox_fuel:setFuel', level)` (lower only, as in ox_fuel) | ox_fuel source |
| `pixel-fuelco` | `GetFuel`, `SetFuel` | — |

**How the old names work.** FiveM's Lua `exports` table finds an export by firing the local event `__cfx_export_<resource>_<name>`. `provide` in `fxmanifest.lua` only satisfies `dependency` lines; it does not route exports. FuelCo keeps the `provide` lines and also answers those events itself (qb-fuel used the same trick for `LegacyFuel`). Scripts that check `GetResourceState('LegacyFuel')` may see it as missing and skip their fuel code; that is harmless.

When FuelCo restarts, callers would keep a dead reference. FuelCo tells them the old names stopped (`Config.Compat.clearCachesOnStop`), so they look the exports up again.

## Config

| Option | What it does |
|---|---|
| `Config.Locale` | `'en'` or `'ar'` |
| `Config.Fuel` | Tank size, state bag and decor names, sync timing, spawn window, client set rate, resources allowed to grant a raise |
| `Config.Consumption` | Burn rate, class and model multipliers |
| `Config.Electric` | Electric models; `'nofuel'` or `'fuel'` |
| `Config.Compat` | Old names to answer, ox_fuel event, cache clearing |
| `Config.Pump` | `ui` (`'compact'` or `'full'`), loose pumps outside stations (off; list them in `loosePumps`), how close the player must be to a pump, nozzle, hose and its length |
| `Config.Aviation` | Airfield and helipad pads, the aviation price, how close to the aircraft, aircraft burn while it's on |
| `Config.Robbery` | On or off, the item, police needed and their jobs, time, distance, share and cap, cooldowns, reward (cash or marked bills), dispatch (`qb`, `ps-dispatch`, `cd_dispatch`, `none`), alert blip, minigame export |
| `config_server.lua` | Server only: the Discord webhook (or the `pixelfuelco_webhook` convar), which events are logged, the rate |
| `Config.JerryCan` | Item, capacity, can fee, state stations selling cans |
| `Config.Interaction` | `'auto'`, `'target'` or `'prompt'`, key and distances |
| `Config.Pricing` | Owner price limits, state price and stock |
| `Config.Filling` | Base flow rate, minimum fill, distance checks, time limit |
| `Config.Supply` | Wholesale price and order limits; `direct` (on/off, delay, surcharge per litre) and `tanker` (on/off, models, depot, spawn radius, load, timeouts, driver pay, refunds, `onFail` policy per failure, plate, `keys`) |
| `Config.Safe` | Accounts the safe takes and pays (`cash`, `bank`) and the most per transaction |
| `Config.Ownership` | Stations per player, accounts, state refund, listings, transfers |
| `Config.Roles` | Permissions for manager and employee: `setPrice`, `orderStock`, `deliver`, `managePromos`, `upgrade`, `deposit`, `withdraw`, `manageStaff`, `viewReports`, `transfer`, `sell`. The owner has all of them. |
| `Config.Promos` | Lowest promo price, below-cost rule, max percent, overlap rule, limits |
| `Config.Tablet` | Item name, registration, replacement price, account and roles, where the money goes, optional admin command, the stock level that raises the low-stock alarm |
| `Config.Brands` | Accent, shade and text colour for each brand on the terminal, tablet and pumps. Add an entry to use a new brand name in `Config.Stations` |
| `Config.Upgrades` | Every track: levels, cost and value, prerequisites |
| `Config.Loyalty` / `Config.AutoReorder` | Who counts as a regular; when automation reorders |
| `Config.Stations` | Every station: id, label, brand, pump area, office, price, capacity, starting stock, an optional `unload = vector4(...)` for tanker unloading (defaults to the station center), and an optional `fillPoint = vector3(...)` for the underground tank's fill cap (defaults to the unload spot moved by `tanker.fillOffset`) |

## How a fill is paid

1. The server reads the vehicle's level and works out the price (promotion, then the loyalty discount). It reserves the litres: the smallest of what was asked, the station's stock and the room in the tank. Stock is taken with `UPDATE ... WHERE stock_liters >= ?` under a per-station lock.
2. The full reservation is charged up front. If that fails, nothing is charged and the litres go back.
3. Fuel flows at the station's rate and the server writes the level as it goes. Nobody else can change that tank until the fill ends.
4. The fill ends when the tank is full, you press stop, walk away, start the engine, move the vehicle or disconnect. It is settled once: the unused part is refunded, the sale goes to the station, and the cost of fuel sold is booked at the average cost.

Fills and jerry cans carry a request id, so a replayed request gets the first answer instead of a second charge. The id only counts for the same player, the same action and the same vehicle: an id reused for something else is a new request. Orders, the safe, promotions and upgrades are guarded by locks and by the state the page showed (`from` level, expected price), not by ids. A fill caught by a resource restart is settled for the litres its last checkpoint saw (every 3 seconds): the customer pays for those and gets the rest back.

## For developers

```lua
-- client and server
exports['pixel-fuelco']:GetFuel(vehicle)
exports['pixel-fuelco']:SetFuel(vehicle, level)   -- on the client: a request the server checks

-- server
exports['pixel-fuelco']:GetStation(stationId)
exports['pixel-fuelco']:GetStations()
exports['pixel-fuelco']:GetPriceForStation(stationId)   -- finalPrice, basePrice, promoName
exports['pixel-fuelco']:GetPlayerRole(source, stationId)
exports['pixel-fuelco']:IsFilling(source)

-- client (ox_inventory item use)
exports['pixel-fuelco']:useTablet()
```

| Event | Side | Arguments |
|---|---|---|
| `pixel-fuelco:sale` | server | `stationId, liters, total, source` |
| `pixel-fuelco:ownerChanged` | server | `stationId, citizenid` |

## Extending FuelCo

FuelCo announces what happens and lets other resources listen, from their **server** side. This is how your own scripts, or a future Pro add-on, plug in without editing FuelCo:

```lua
-- hear about it afterwards
local id = exports['pixel-fuelco']:On('withdraw', function(data)
    print(data.stationId, data.actorName, data.amount)
end)

-- say no before it happens (false and a reason)
exports['pixel-fuelco']:OnAsk('robbery:start', function(data)
    if data.stationId == 'grove_ltd' then return false, 'protected tonight' end
end)

exports['pixel-fuelco']:Off(id)
```

Listeners get a copy of plain values: `stationId`, `stationLabel`, `owner`, `amount`, `liters`, `actor` (citizen id), `actorName`, `note`, and for some events `src` and `reason`. Listeners run in their own thread after FuelCo has finished, outside any station lock, so a slow add-on can't hold up a fill or a sale. A listener that errors is logged and skipped, and an asker that errors counts as yes. Only the resource that registered a hook can remove it (`Off`), and everything it registered goes away when it stops.

| Event | When |
|---|---|
| `purchase`, `sold`, `transfer`, `sell_state`, `listing`, `unlisted` | ownership |
| `deposit`, `withdraw`, `tablet` | the station safe, a replacement tablet |
| `sale` | fuel sold at a pump |
| `order`, `auto_order`, `delivery`, `driver_pay`, `order_cancel`, `order_refund`, `tanker` | supply |
| `upgrade`, `promo`, `promo_stop`, `price`, `staff` | management |
| `robbery_start`, `robbery_done`, `robbery_failed`, `robbery_suspect` | the safe robbery |
| `admin`, `admin_reset`, `admin_stock`, `admin_upgrade` | admin commands |
| `exploit` | a request refused as cheating |
| `*` | everything, as `{ kind, data }` |

| Ask | Data |
|---|---|
| `robbery:start` | `stationId`, `src`, `owner` |

## Commands

ACE `pixelfuelco.admin` or the QBCore `admin` permission.

| Command | |
|---|---|
| `/setfuel [level]` or `/setfuel [id] [level]` | Set a vehicle's fuel |
| `/fuelco_list` | All stations |
| `/fuelco_info [id]` | One station in detail |
| `/fuelco_upgrades [id]` | Show upgrade levels; `[id] [track] [level]` sets one, `[id] reset` clears them |
| `/fuelco_reset [id]` | Back to the state (upgrades, staff and promotions end; the account is paid to the owner) |
| `/fuelco_setstock [id] [litres]` | Set the stock, keeping the average cost |
| `/fuelco_pos` | Print your position for the config |

## Where to change things

| File | What it is |
|---|---|
| `config.lua` | every setting players and the server share |
| `config_server.lua` | server-only settings (Discord webhook) |
| `locales/*.lua` | all texts, English and Arabic; add your own language here |
| `install.sql` | the database tables, if you create them by hand |
| `server/bridge.lua` | the framework, money, inventory, police and admin calls |
| `client/bridge.lua` | notifications and dispatch alerts |
| `html/` | the NUI pages |

## Good to know

- One fuel unit is one litre; a full tank is 100.
- **Arabic and the game's own text.** GTA's fonts have no Arabic. Every prompt, objective line, progress bar and screen is drawn by FuelCo's NUI page, in the player's language. Map blip names are the one thing the game draws itself, so they stay in English when `Config.Locale = 'ar'`. Notifications go through QBCore's notify, which is HTML and shows Arabic; change `client/bridge.lua` for another notify script.
- **Pump lists.** Without a list, the server takes the pump point the game reports inside the station's area, next to the player. For an exact check, stand in a station and run `/fuelco_pumps`: it prints `pumps = { ... }` for that station to paste into `Config.Stations`.
- **Tanker depot.** The GPS leads to `Config.Supply.tanker.depot`, on the open lot by the Elysian Island container terminal (`vector4(1190.5, -3204.4, 5.9, 90.0)`, facing west). The rig comes out at the first clear entry of `spawnSpots`. The driver's game checks each spot for objects and level ground, and the server checks for vehicles, then falls back to the next spot. To add your own spot, stand where the truck should be, facing the way it should face, and use `/fuelco_pos`.
- **Tanker unloading.** The fuel runs at `tanker.unloadRate` litres a second (27: 2,000 L in about 75 s) while the valve is open, and the hose reaches `tanker.hoseLength` metres. The server counts the litres and adds them to the stock every few seconds and whenever the valve closes. If the trailer moves while the hose is connected, the hose snaps. If the driver carries the hose too far, dies or disconnects, it drops. In every case, only the litres that ran count, once. To place a station's fill point, stand on the fill cap, use `/fuelco_pos`, and add `fillPoint = vector3(x, y, z)` to that station. The cap is marked with the first model in `tanker.fillProps` that exists.
- **The rig after the run.** Once the hose is back, the run is paid and the rig is yours to move. After `tanker.collectAfterSeconds` (120), and once you're out of the cab, a company driver (`tanker.collectModel`) walks up and drives it off with the trailer. It's removed once it's about 200 m away or out of sight. If you stay in the cab, you're reminded, and after five more minutes the rig fades out. A rig that's wrecked, stuck, or that the driver can't reach is removed once you're away or not looking. A restart or a disconnect removes the rig and the driver. A collected rig can't deliver again.
- **Vehicle keys.** `Config.Supply.tanker.keys.mode`: `'qb'` (qb-vehiclekeys client event), `'qbx'` (server export, e.g. `qbx_vehiclekeys:GiveKeys`), `'event'` (your own client event) or `'none'`.
- ox_inventory support is written against its documented exports and hasn't been run on a server yet. qb-inventory is the tested path.
- Fonts: Big Shoulders Display and Alexandria (SIL Open Font License), see `html/fonts/OFL.txt`.

## Support

Questions or bugs: open a ticket on the [Pixel Studio Discord](https://discord.gg/H56VkFnpqe).

More from Pixel Studio: [pxdev.tebex.io](https://pxdev.tebex.io)

## Licence

Free. Run it on your own servers and edit the open files. Keep the Pixel Studio credits, and do not resell or re-upload it. See [LICENSE](LICENSE).

© 2026 Pixel Studio · [discord.gg/H56VkFnpqe](https://discord.gg/H56VkFnpqe) · [pxdev.tebex.io](https://pxdev.tebex.io)
