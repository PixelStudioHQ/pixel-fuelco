# Changelog

All notable changes to Pixel FuelCo. Made by Pixel Studio · https://discord.gg/H56VkFnpqe

## 2.5.3 (2026-12-02)

No database or config change.

- Free and open source on GitHub. Every file carries the Pixel Studio credit and the Discord link.
- New open files `client/bridge.lua` (notifications, dispatch alerts) and an open `server/bridge.lua` (framework, money, inventory), for servers that use other scripts.
- Credits: a one-line start-up message in the server console, and a small "Pixel Studio" plate on the tablet and the office terminal.
- New support link: https://discord.gg/H56VkFnpqe

## 2.5.2 (2026-12-02)

No database change. Merge `config.lua`: `Config.Supply.tanker` drops `unloadSeconds` and gains `unloadRate`, `hoseLength`, `fillOffset`, `fillProps`, `collectAfterSeconds` and `collectModel`. A station can have its own `fillPoint`.

- **Tanker unloading by hand.** Park at the unload spot, take the hose from the valve at the back of the trailer, connect it at the station's tank fill point, open the valve, close it when the fuel is in, disconnect, and put the hose back. Each step has its own animation and prompt, and the server checks every one.
- The fuel runs at `unloadRate` (27 L/s by default, so 2,000 L takes about 75 s) with a progress bar, and you can move around nearby while it runs.
- **Only the fuel that ran counts.** Stock rises every few seconds while the valve is open. If the trailer moves, the hose snaps; if you carry the hose too far, die or disconnect, it drops. Either way the litres so far count, once, and the rest stays on the order.
- **The rig stays after the run.** Once the hose is back you're paid and can park the tanker aside. About two minutes later a company driver walks up and drives it away with the trailer. Rigs that are wrecked, stuck or left behind are removed cleanly.
- Tanker keys and spawning are more reliable: keys are given by plate as soon as the run starts, and the rig is set on the ground when it appears.
- Diagnostic commands for vehicle access only work with `Config.Debug` on.

## 2.5.1 (2026-12-02)

No database change. Merge `config.lua`: `Config.Pump` gains `ropeType`, `hoseSlack`, `holster`, `capSide` and `capHeight`; `Config.Supply.tanker` gains `spawnSpots`, `trailerOffset` and a `keys` block, and its `depot` moved.

- The pump hose is a thin dark hose that stays above the ground. It hangs from the pump's holster and follows you at the right length.
- The nozzle sits in the car's filler cap instead of by the wheel. Bikes fill from the top.
- Tanker keys work with qb-vehiclekeys out of the box, through its `GiveKeys` export.
- The tanker spawns on clear, level ground from a list of spots, and says so if none is free.

## 2.5.0 (2026-12-02)

No database change. Merge `config.lua`: `Config.Pump` gains `nozzleFlow`, `insertSeconds`, `hangUpSeconds` and `capReach`.

- **Fuelling works like a real pump.** Pay, take the nozzle, walk to the car, put it in the filler cap, and only then does the fuel run. Litres and money count up on screen while you stay within the hose's reach. Take the nozzle out and hang it up to get your receipt.
- The server decides when the fuel flows and settles every ending once: a nozzle never put in is a full refund; a car driving off snaps the hose and you pay for what went in; dying or getting in a car stops and settles the fill.
- All prompts and the live counter show in Arabic too.
- `Config.Pump.nozzleFlow = false` keeps the old instant flow. Airfield pads always use it.

## 2.4.1 (2026-12-02)

A new table (`pixel_fuelco_cooldowns`) is created on start. Merge `config.lua` (`Config.Robbery`, `Config.Safe`, `Config.Ownership.handoverDistance`, `Config.Admin.commands.pumps`) and `config_server.lua` (two new Discord settings).

- **Safe robbery** is off by default and needs the owner or a staff member online. A safe prop stands behind each clerk, the clerk raises their hands, and leaving, dying or running out of time ends it with nothing paid. Cooldowns survive restarts. ox_inventory gets a `useDrill` export.
- Jerry can refills use the exact can in its slot and the price the pump shows, promotions included.
- A database error no longer stops other fills.
- Add-on listeners run after FuelCo has finished, so they can't slow down a sale.
- The safe is used at the office by default (`Config.Safe.officeOnly`); the tablet shows the balance.
- Discord logs: safer text, per-category queues, and only official Discord webhooks.
- New `MarkServerWrite` export for scripts that write the fuel state bag themselves.
- Hiring and handing over a station happen in person: pick a player next to you, and they accept on their own screen.
- Prompts, the tanker objective and progress bars are drawn in the NUI, so they show in Arabic.
- `/fuelco_setstock` respects the upgraded tank size, and the new `/fuelco_pumps` prints a station's pumps.
- Pump screen wording fixes in English and Arabic.

## 2.4.0 (2026-12-01)

No database change. New `config_server.lua`. Merge `config.lua`: `Config.Pump.ui`, `Config.Aviation` and `Config.Robbery` are new, and `Config.RateLimit` has two new entries.

- **Free to use.** Use and edit it on your own servers; keep the credits; don't resell or re-upload it.
- **Hooks for other resources:** `On`, `OnAsk` and `Off` server exports for every station event and admin command.
- **Compact pump** by default: a small panel in the corner with the sale, amount or full tank, cash or bank, and Start/Stop. `Config.Pump.ui = 'full'` brings back the full dispenser.
- **Discord logs** through a server-only webhook, batched and rate-limited, with each category on or off.
- **Aviation fuel** (off by default) at LSIA, Sandy Shores, McKenzie Field and the Pillbox and Mission Row helipads, for aircraft only.
- **Safe robbery** with a drill at an owned station's office: police and cooldown checks, a capped payout, and police alerts (built in, ps-dispatch or cd_dispatch).

## 2.3.1 (2026-12-01)

One new table and two indexes are created on start. Merge `config.lua`: `Config.Pump`, `Config.Fuel`, `Config.Consumption.classes` and `Config.Promos` changed.

- **Fuel can't be faked.** Only the server raises fuel; a client can only burn it, no faster than an engine does. Trusted raises are granted on the server (`AllowFuelRaise`).
- Fills and jerry cans need a real pump within reach; the station is worked out from where you stand.
- A restart in the middle of a fill charges only for what went in.
- Station money is protected against double payouts when sales, transfers, the safe and admin commands happen at once.
- One free tablet per character per station.
- Owner-only actions (transfer, listing) stay with the owner whatever the role config says.
- Tablet pages fit the screen and scroll inside their own cards.
- Plain wording instead of codes ("Low tank", "Order #16"), and units in the player's language.
- Faster tablet and pump.

## 2.3.0 (2026-12-01)

No database change. Merge `config.lua`: `Config.Safe` and `Config.Roles.*.deposit` are new, `Config.Ownership.withdrawAccount` is removed, and `Config.Supply` is split into `direct` and `tanker`.

- Clearer pump prompts: the prompt names the car, a full tank says so, and a how-to card shows on first use.
- **Station safe:** deposit and withdraw with cash or bank, on the tablet and at the office.
- **Supply per order:** direct delivery (faster, dearer) or a tanker run (wholesale).
- **Guided tanker runs** with GPS, blips, keys and an objective line, and a clear policy when a run fails.
- Orders survive restarts and disconnects and are never lost, doubled or delivered twice.
- Animations for paying, typing at the office and pouring, all cleaned up on death, vehicle entry or resource stop.
- Large figures are shortened ($1.2M) and long names fit.

## 2.2.0 (2026-12-01)

- Every office key has a job: F1 Management, F2 Buy tablet, F3 Set price, F4 Order fuel, F5 Sell or transfer, F6 Exit. Keys your role can't use are greyed out with a reason.
- Calmer screens: each fact shown once, quieter secondary text, and clear clickable links.

## 2.1.0 (2026-12-01)

No database or config change; `Config.Brands` and `Config.Tablet.lowAlarm` are new and have defaults.

- **New look:** a branded office terminal, a rugged tablet and a steel dispenser, in each station's brand colours.
- The tablet Overview shows the station as a diagram: supply, the tank and the fills running now, with a low-tank alarm.
- The pump shows a lamp for each start condition and explains why Start is blocked.
- New fonts (Big Shoulders Display and Alexandria) with full Arabic support.

## 2.0.0 (2026-12-01)

FuelCo is now a complete fuel system. Remove your old fuel script; nothing else needs editing.

- Fuel level in the `fuel` state bag, burned by revs and throttle, with class and model multipliers. Electric vehicles are handled separately.
- Only the server raises fuel.
- Drop-in `GetFuel` / `SetFuel` exports under `LegacyFuel`, `cdn-fuel`, `ps-fuel`, `lj-fuel` and `qb-fuel`, plus ox_fuel's state bag.
- Every pump sells fuel, at the owner's price or the state price.
- Jerry cans: buy, refill and pour.
- The tablet is an item; you get one with the station.
- Station upgrades: ten tracks with real effects on capacity, costs, delivery, flow, promotions, staff, loyalty, auto-reorder, jerry cans and reports.
- Admin commands `/setfuel` and `/fuelco_upgrades`.

## 1.0.0 (2026-12-01)

First release.

- Buy any of the 27 gas stations.
- Management tablet: price, stock orders, withdrawals, promotions and staff.
- Direct supply or tanker runs.
- Owner, manager and employee roles; transfer, sell to the state or list for players.
- Revenue, cost of fuel sold and gross profit.
- Pump terminal with live counters and a receipt.
- English and Arabic.
