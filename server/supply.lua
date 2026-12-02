-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- Fuel orders and tanker runs. The order rules live in server/orders.lua (pure and tested); this file is the
-- database behind them, the tanker rig, and the checks that keep a run honest.

Supply = { missions = {}, byDriver = {} }

local tanker = Config.Supply.tanker

local function now() return os.time() end

-- the station row is updated in the same statement as the order, so money and stock move exactly once
local function inList(n)
    local marks = {}
    for i = 1, n do marks[i] = '?' end
    return table.concat(marks, ', ')
end

local COLUMNS = { driver = 'driver', driverName = 'driver_name', dueAt = 'due_at', mode = 'mode' }

local function stationOf(order) return Stations.get(order.stationId) end

local orders = Orders.new({
    now = now,

    insertUnpaid = function(o)
        return MySQL.insert.await([[INSERT INTO pixel_fuelco_orders
            (station_id, owner, liters, unit_cost, total_cost, mode, status, created_by, created_at, due_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)]], {
            o.stationId, o.owner, o.liters, o.unitCost, o.totalCost, o.mode, 'unpaid', o.createdBy, o.createdAt, o.dueAt, now(),
        })
    end,

    pay = function(id, owner, total, order)
        local st = stationOf(order)
        if not st then return false end
        local _, changed = Stations.withLock(st, function() return MySQL.update.await([[UPDATE pixel_fuelco_orders o JOIN pixel_fuelco_stations s ON s.id = o.station_id
            SET s.balance = s.balance - o.total_cost, o.status = ?, o.updated_at = ?
            WHERE o.id = ? AND o.status = ? AND s.owner = ? AND s.balance >= o.total_cost]], {
            order.status, now(), id, 'unpaid', owner,
        }) end)
        if (changed or 0) < 1 then return false end
        st.balance = PxLogic.cents(st.balance - total)
        return true
    end,

    dropUnpaid = function(id)
        MySQL.update.await('DELETE FROM pixel_fuelco_orders WHERE id = ? AND status = ?', { id, 'unpaid' })
    end,

    transition = function(id, from, to, fields)
        local sets, params = { 'status = ?', 'updated_at = ?' }, { to, now() }
        for key, value in pairs(fields) do
            local column = COLUMNS[key]
            if column then
                if value == false then
                    sets[#sets + 1] = column .. ' = NULL'
                else
                    sets[#sets + 1] = column .. ' = ?'
                    params[#params + 1] = value
                end
            end
        end
        params[#params + 1] = id
        for _, f in ipairs(from) do params[#params + 1] = f end
        local changed = MySQL.update.await(('UPDATE pixel_fuelco_orders SET %s WHERE id = ? AND status IN (%s)'):format(
            table.concat(sets, ', '), inList(#from)), params)
        return changed == 1
    end,

    deliver = function(id, from, order)
        local params = { 'delivered', now(), id }
        for _, f in ipairs(from) do params[#params + 1] = f end
        local changed = MySQL.update.await(([[UPDATE pixel_fuelco_orders o JOIN pixel_fuelco_stations s ON s.id = o.station_id
            SET o.status = ?, o.updated_at = ?, s.stock_liters = s.stock_liters + o.liters, s.stock_cost_total = s.stock_cost_total + o.total_cost
            WHERE o.id = ? AND o.status IN (%s) AND s.owner = o.owner]]):format(inList(#from)), params)
        if (changed or 0) < 1 then return false end
        local st = stationOf(order)
        if st then
            st.stock = PxLogic.liters(st.stock + order.liters + 1e-7)
            st.costTotal = PxLogic.cents(st.costTotal + order.totalCost)
        end
        return true
    end,

    -- part of the load into the tank: guarded by the litres the order holds right now
    deliverPart = function(id, current, liters, cost, order)
        local changed = MySQL.update.await([[UPDATE pixel_fuelco_orders o JOIN pixel_fuelco_stations s ON s.id = o.station_id
            SET s.stock_liters = s.stock_liters + ?, s.stock_cost_total = s.stock_cost_total + ?, o.liters = o.liters - ?,
                o.total_cost = o.total_cost - ?, o.updated_at = ?
            WHERE o.id = ? AND o.status = ? AND o.liters = ? AND s.owner = o.owner]], {
            liters, cost, liters, cost, now(), id, 'in_transit', current,
        })
        if (changed or 0) < 1 then return false end
        local st = stationOf(order)
        if st then
            st.stock = PxLogic.liters(st.stock + liters + 1e-7)
            st.costTotal = PxLogic.cents(st.costTotal + cost)
        end
        return true
    end,

    refund = function(id, from, to, amount, order)
        local params = { to, now(), amount, amount, id }
        for _, f in ipairs(from) do params[#params + 1] = f end
        local st = stationOf(order)
        local changed = 0
        if st then
            _, changed = Stations.withLock(st, function()
                return MySQL.update.await(([[UPDATE pixel_fuelco_orders o JOIN pixel_fuelco_stations s ON s.id = o.station_id
                    SET o.status = ?, o.updated_at = ?, o.refunded = ?, s.balance = s.balance + ?
                    WHERE o.id = ? AND o.status IN (%s) AND s.owner = o.owner]]):format(inList(#from)), params)
            end)
        end
        if (changed or 0) >= 1 then
            st.balance = PxLogic.cents(st.balance + amount)
            return true
        end
        -- the station changed hands without the order following: close it and pay its owner directly
        params = { to, now(), amount, id }
        for _, f in ipairs(from) do params[#params + 1] = f end
        changed = MySQL.update.await(('UPDATE pixel_fuelco_orders SET status = ?, updated_at = ?, refunded = ? WHERE id = ? AND status IN (%s)'):format(
            inList(#from)), params)
        if changed ~= 1 then return false end
        if amount > 0 then Db.payout(order.owner, Config.Ownership.purchaseAccount or 'bank', amount, 'order_refund') end
        return true
    end,

    charge = function(order, amount)
        local st = stationOf(order)
        return st ~= nil and Stations.takeBalance(st, amount, order.owner)
    end,

    credit = function(order, amount)
        local st = stationOf(order)
        if st then Stations.addBalance(st, amount, order.owner) end
    end,

    log = function(order, kind, data)
        Db.log(order.stationId, order.owner, kind, data)
    end,

    changed = function(order)
        local st = stationOf(order)
        if st then Stations.changed(st) end
    end,
})

Supply.orders = orders

local function rowToOrder(row)
    return {
        id = row.id, stationId = row.station_id, owner = row.owner, liters = tonumber(row.liters) or 0,
        unitCost = tonumber(row.unit_cost) or 0, totalCost = tonumber(row.total_cost) or 0, mode = row.mode, status = row.status,
        driver = row.driver, driverName = row.driver_name, createdAt = tonumber(row.created_at) or 0, dueAt = tonumber(row.due_at),
    }
end

-- what a station's orders take a little longer with, or faster with the logistics upgrade
local function deliveryMult(st)
    return st and Upgrades.effects(st).deliveryMult or 1
end

function Supply.load()
    local rows = MySQL.query.await('SELECT * FROM pixel_fuelco_orders WHERE status IN (?, ?, ?, ?)', { 'unpaid', 'pending', 'awaiting', 'in_transit' }) or {}
    local list = {}
    for _, row in ipairs(rows) do
        local order = rowToOrder(row)
        order.deliveryMult = deliveryMult(Stations.get(order.stationId))
        list[#list + 1] = order
    end
    orders:load(list)
end

function Supply.pendingLiters(stationId)
    return orders:pendingLiters(stationId)
end

function Supply.unloadSpot(st)
    local u = st.cfg.unload or st.cfg.center
    return vector3(u.x, u.y, u.z)
end

-- What the tablet lists, with what comes next for each order.
function Supply.forStation(stationId)
    local rows = MySQL.query.await([[SELECT id, liters, total_cost, mode, status, driver, driver_name, created_at, due_at, refunded
        FROM pixel_fuelco_orders WHERE station_id = ? AND status <> ? ORDER BY id DESC LIMIT 15]], { stationId, 'unpaid' })
    local out = {}
    for _, row in ipairs(rows or {}) do
        local mission = Supply.missions[row.id]
        out[#out + 1] = {
            id = row.id,
            liters = tonumber(row.liters),
            total = tonumber(row.total_cost),
            mode = row.mode,
            status = row.status,
            driver = row.driver_name,
            driverId = row.driver,
            createdAt = tonumber(row.created_at),
            dueAt = tonumber(row.due_at),
            refunded = tonumber(row.refunded) or 0,
            phase = mission and mission.phase or nil,
            directFee = row.status == 'awaiting' and PxLogic.money((tonumber(row.liters) or 0) * (Config.Supply.direct.surchargePerLiter or 0)) or nil,
        }
    end
    return out
end

-- one order at a time per station, so two quick orders can't both pass the free space check
local orderLock = PxLogic.newLock(Wait)

function Supply.create(src, st, citizenid, liters, mode, auto)
    if not orderLock.acquire(st.id, 5000, GetGameTimer) then return Rpc.fail('station_busy') end
    local ok, result = pcall(function()
        return orders:create({
            stationId = st.id, owner = st.owner, actor = citizenid, auto = auto,
            wholesale = PxUpgrades.wholesale(Config.Supply.wholesalePrice, st.upgrades),
            deliveryMult = deliveryMult(st),
            stock = st.stock, capacity = Stations.capacity(st), pending = orders:pendingLiters(st.id),
        }, liters, mode)
    end)
    orderLock.release(st.id)
    if not ok then error(result, 0) end
    return result
end

-- The rig. Spawned at the depot when the driver gets there, removed a little after the run ends.
local function deleteRig(truck, trailer)
    if truck and DoesEntityExist(truck) then DeleteEntity(truck) end
    if trailer and DoesEntityExist(trailer) then DeleteEntity(trailer) end
end

local function despawn(mission, delayMs)
    local truck, trailer = mission.truck, mission.trailer
    mission.truck, mission.trailer = nil, nil
    -- now when there is no delay: timers don't run once the resource is stopping
    if not delayMs or delayMs <= 0 then return deleteRig(truck, trailer) end
    SetTimeout(delayMs, function() deleteRig(truck, trailer) end)
end

local function endMission(orderId, reason, policy, delayMs)
    local mission = Supply.missions[orderId]
    if not mission then return end
    Supply.missions[orderId] = nil
    if Supply.byDriver[mission.src] == orderId then Supply.byDriver[mission.src] = nil end
    despawn(mission, delayMs)
    if reason and Bridge.online(mission.src) then
        Rpc.push(mission.src, 'tanker:end', { orderId = orderId, reason = reason, policy = policy })
    end
end

function Supply.cancel(src, st, citizenid, orderId)
    local id = tonumber(orderId)
    local result = orders:cancel(id, st.id, citizenid)
    if not result.ok then return result end
    endMission(id, 'cancelled', 'refund')
    return { ok = true, refund = result.refund }
end

function Supply.closeStation(st)
    for _, order in ipairs(orders:closeStation(st.id)) do endMission(order.id, 'cancelled', 'refund') end
end

function Supply.switchToDirect(st, orderId)
    return orders:switchToDirect(tonumber(orderId), st.id)
end

local function missionPayload(order, st, resumed)
    local d = tanker.depot
    return {
        orderId = order.id,
        liters = order.liters,
        plate = (tanker.plate .. tostring(order.id)):sub(1, 8),
        depot = { x = d.x, y = d.y, z = d.z, w = d.w },
        spawnRadius = tanker.spawnRadius,
        station = { id = st.id, label = st.cfg.label },
        unload = Supply.unloadSpot(st),
        unloadRadius = tanker.unloadRadius,
        fill = PxLogic.fillPoint(st.cfg, tanker),
        hoseLength = tanker.hoseLength or 10.0,
        unloadRate = tanker.unloadRate or 27,
        deadline = order.dueAt,
        serverTime = now(),
        resumed = resumed == true,
    }
end

local function startMission(src, order, st, citizenid, resumed)
    Supply.missions[order.id] = { src = src, citizenid = citizenid, phase = 'depot', orderId = order.id, stationId = st.id }
    Supply.byDriver[src] = order.id
    Rpc.push(src, 'tanker:start', missionPayload(order, st, resumed))
end

function Supply.accept(src, st, citizenid, orderId)
    if not orders:modes().tanker then return Rpc.fail('order_mode_off') end
    if Supply.byDriver[src] then return Rpc.fail('tanker_busy') end
    local result = orders:accept(tonumber(orderId), st.id, { citizenid = citizenid, name = Bridge.name(src) })
    if not result.ok then return result end
    startMission(src, result.order, st, citizenid, false)
    return { ok = true }
end

-- a driver who comes back (or the server came back) picks their run up where it was: at the depot
local function resumeFor(src)
    local citizenid = Bridge.citizenid(src)
    if not citizenid or Supply.byDriver[src] then return end
    for _, order in ipairs(orders:claimedBy(citizenid)) do
        local st = Stations.get(order.stationId)
        if st then
            local result = orders:accept(order.id, st.id, { citizenid = citizenid, name = Bridge.name(src) })
            if result.ok then
                startMission(src, result.order, st, citizenid, true)
                return
            end
        end
    end
end

local function missionOf(src, orderId)
    local id = Supply.byDriver[src]
    if not id or id ~= tonumber(orderId) then return nil end
    local order = orders:get(id)
    local mission = Supply.missions[id]
    local st = order and Stations.get(order.stationId)
    if not order or order.status ~= 'in_transit' or not mission or not st then return nil end
    return order, mission, st
end

local function spawnVehicle(model, kind, x, y, z, heading)
    -- a little above the ground: spawned at ground height the trailer's wheels start inside it and it drops
    local entity = CreateVehicleServerSetter(joaat(model), kind, x, y, z + 0.5, heading)
    local tries = 0
    while (not entity or entity == 0 or not DoesEntityExist(entity)) and tries < 100 do
        Wait(25)
        tries = tries + 1
    end
    if not entity or entity == 0 or not DoesEntityExist(entity) then return nil end
    return entity
end

-- the plate as key scripts compare it: trimmed, the way QBCore.Functions.GetPlate reads it
local function trimPlate(plate)
    return (tostring(plate or ''):gsub('^%s+', ''):gsub('%s+$', ''))
end

local function giveKeys(src, truck, plate)
    local keys = tanker.keys or {}
    local res = keys.serverResource
    plate = trimPlate(plate)
    if keys.mode == 'qb' then
        res = res or 'qb-vehiclekeys'
        if GetResourceState(res) == 'started' then
            -- export proxies take the export table as self: a dot call would shift src into it and lose the plate
            pcall(function() exports[res][keys.serverExport or 'GiveKeys'](exports[res], src, plate) end)
        end
    elseif keys.mode == 'qbx' and res and GetResourceState(res) == 'started' then
        pcall(function() exports[res][keys.serverExport or 'GiveKeys'](exports[res], src, truck) end)
    end
    -- the driver's game adds them too, with the plate it reads off the truck
    return { mode = keys.mode, clientEvent = keys.clientEvent, plate = plate }
end

-- everything near a spot the server can see: other vehicles (players' cars, parked traffic)
local function spotClear(truckPos, trailerPos)
    local a = vector3(truckPos.x, truckPos.y, truckPos.z)
    local b = vector3(trailerPos.x, trailerPos.y, trailerPos.z)
    for _, v in ipairs(GetAllVehicles()) do
        local c = GetEntityCoords(v)
        if #(c - a) < 6.0 or #(c - b) < 8.0 then return false end
    end
    return true
end

-- The driver is at the depot: bring the rig out. Asking twice gives the same rig.
Rpc.register('tanker:spawn', function(src, payload)
    local order, mission, st = missionOf(src, payload.orderId)
    if not order then return Rpc.fail('tanker_none') end

    if mission.truck and DoesEntityExist(mission.truck) and mission.trailer and DoesEntityExist(mission.trailer) then
        return { ok = true, truck = NetworkGetNetworkIdFromEntity(mission.truck), trailer = NetworkGetNetworkIdFromEntity(mission.trailer), keys = mission.keys }
    end
    -- one spawn at a time: a burst of requests would each make a rig while the first was still appearing
    if mission.spawning then return Rpc.fail('tanker_busy') end

    local depot = tanker.depot
    local coords = Stations.playerCoords(src)
    if not coords or #(coords - vector3(depot.x, depot.y, depot.z)) > tanker.spawnRadius + 25.0 then return Rpc.fail('tanker_far') end

    -- the first clear spot: the one the driver's game checked for objects and level ground, if it is still free of
    -- vehicles, else the next free one
    local spots = tanker.spawnSpots or { depot }
    local spot = PxLogic.pickSpawn(spots, tanker.trailerOffset, spotClear, tonumber(payload.spot))
    if not spot then return Rpc.fail('tanker_blocked') end

    mission.spawning = true
    -- half a rig (one part destroyed) is replaced whole
    deleteRig(mission.truck, mission.trailer)
    mission.truck, mission.trailer = nil, nil

    local t, tr = PxLogic.rigAt(spot, tanker.trailerOffset)
    local truck = spawnVehicle(tanker.truck, 'automobile', t.x, t.y, t.z, t.w)
    local trailer = truck and spawnVehicle(tanker.trailer, 'trailer', tr.x, tr.y, tr.z, tr.w)
    mission.spawning = nil
    -- the run may have ended while the rig appeared
    if not truck or not trailer or Supply.missions[order.id] ~= mission then
        deleteRig(truck, trailer)
        return Rpc.fail(truck and trailer and 'tanker_none' or 'tanker_spawn')
    end

    local plate = (tanker.plate .. tostring(order.id)):sub(1, 8)
    SetVehicleNumberPlateText(truck, plate)
    SetVehicleDoorsLocked(truck, 1)
    Fuel.set(truck, Config.Fuel.tankSize)
    mission.truck, mission.trailer, mission.phase = truck, trailer, 'pickup'
    mission.keys = giveKeys(src, truck, plate)
    Stations.changed(st)
    return { ok = true, truck = NetworkGetNetworkIdFromEntity(truck), trailer = NetworkGetNetworkIdFromEntity(trailer), keys = mission.keys }
end)

local function hitched(mission, clientSays)
    local truck, trailer = mission.truck, mission.trailer
    if not truck or not trailer or not DoesEntityExist(truck) or not DoesEntityExist(trailer) then return false end
    if GetEntityAttachedTo(trailer) == truck then return true end
    -- builds that don't report trailer hitches as attachments: the hitch distance plus what the client saw
    return clientSays == true and #(GetEntityCoords(trailer) - GetEntityCoords(truck)) < 14.0
end

-- Unloading, step by step (server/unload.lua): the hose from the trailer's valve to the station's fill point,
-- the valve open while the fuel runs. Litres reach the stock in small guarded steps, so a snapped hose, a
-- disconnect or a restart counts exactly what went in, once.
local function unloadCfg()
    return { reach = 2.5, hoseLength = tanker.hoseLength or 10.0, rate = tanker.unloadRate or 27, trailerToValve = 9.0 }
end

local function fillPointOf(st)
    local f = PxLogic.fillPoint(st.cfg, tanker)
    return vector3(f.x, f.y, f.z)
end

-- the mission of a driver, also after its order was fully delivered (the hose still has to be put away)
local function unloadMission(src, orderId)
    local id = Supply.byDriver[src]
    if not id or id ~= tonumber(orderId) then return nil end
    local mission = Supply.missions[id]
    if not mission then return nil end
    return mission, orders:get(id), Stations.get(mission.stationId)
end

-- commit what has run since the last commit; returns the litres committed
local function commitUnload(mission, order, now)
    local u = mission.unload
    if not u or not order or order.status ~= 'in_transit' then return 0 end
    local liters = Unload.pending(u, now, unloadCfg().rate, order.liters)
    if liters <= 0 then return 0 end
    local result = orders:deliverPart(order.id, liters)
    if not result.ok then return 0 end
    Unload.committed(u, now)
    mission.delivered = (mission.delivered or 0) + result.liters
    if result.done then mission.unloadDone = true end
    return result.liters
end

-- the run is done and paid: the rig stays with the driver until a company driver collects it
local leftovers = {}   -- [src] = { truck, trailer, untilMs }

local function handOver(mission, st, src)
    local pay = 0
    if not mission.paid then
        mission.paid = true
        pay = PxLogic.money(tanker.driverPay * Upgrades.effects(st).driverPayMult)
        if pay > 0 and st.owner and Stations.takeBalance(st, pay, st.owner) then
            Bridge.addMoney(src, 'bank', pay, 'pixel-fuelco-tanker')
            Stations.log(st, 'driver_pay', { amount = -pay, actor = mission.citizenid, actorName = Bridge.name(src), note = '#' .. mission.orderId })
        else
            pay = 0
        end
    end
    local truck, trailer = mission.truck, mission.trailer
    leftovers[src] = { truck = truck, trailer = trailer, untilMs = GetGameTimer() + ((tanker.collectAfterSeconds or 120) + 600) * 1000 }
    -- the mission ends without the rig going: the order is closed, so this rig can never deliver again
    mission.truck, mission.trailer = nil, nil
    Supply.missions[mission.orderId] = nil
    if Supply.byDriver[src] == mission.orderId then Supply.byDriver[src] = nil end
    Stations.changed(st)
    return pay
end

local function removeLeftover(src)
    local l = leftovers[src]
    if not l then return end
    leftovers[src] = nil
    deleteRig(l.truck, l.trailer)
    if l.ped and DoesEntityExist(l.ped) then DeleteEntity(l.ped) end
end

Rpc.register('tanker:hose', function(src, payload)
    local mission, order, st = unloadMission(src, payload.orderId)
    if not mission or not st then return Rpc.fail('tanker_none') end
    if not mission.truck or not DoesEntityExist(mission.truck) or not mission.trailer or not DoesEntityExist(mission.trailer) then return Rpc.fail('tanker_lost') end
    mission.unload = mission.unload or Unload.new()
    local u = mission.unload
    local action = payload.action
    local now = GetGameTimer()
    local trailerPos = GetEntityCoords(mission.trailer)
    local valve = type(payload.valve) == 'table' and tonumber(payload.valve.x) and vector3(tonumber(payload.valve.x), tonumber(payload.valve.y), tonumber(payload.valve.z)) or nil

    if action == 'take' then
        if not hitched(mission, payload.attached) then return Rpc.fail('tanker_no_trailer') end
        if mission.unloadDone then return Rpc.fail('unload_order') end
    end
    -- the valve closes with what ran: committed first, then the phase changes
    if action == 'close' then commitUnload(mission, order, now) end

    local result = Unload.step(u, action, {
        trailerAtSpot = #(trailerPos - Supply.unloadSpot(st)) <= tanker.unloadRadius,
        trailerPos = trailerPos, valve = valve or u.valveAt, player = Stations.playerCoords(src), fill = fillPointOf(st),
    }, unloadCfg(), now)
    if not result.ok then return result end
    mission.phase = 'unloading'

    local reply = { ok = true, phase = u.phase, remaining = order and order.status == 'in_transit' and order.liters or 0,
        delivered = mission.delivered or 0, rate = unloadCfg().rate, done = mission.unloadDone == true }
    -- the hose is put away and every litre is in: the run is complete and paid
    if action == 'stow' and mission.unloadDone then
        reply.pay = handOver(mission, st, src)
        reply.complete = true
        reply.collectAfter = tanker.collectAfterSeconds or 120
    end
    Stations.changed(st)
    return reply
end)

-- The company driver the driver's game made for the pickup: known here so a disconnect or a restart removes him.
Rpc.register('tanker:collector', function(src, payload)
    local l = leftovers[src]
    if not l or l.ped then return Rpc.fail('tanker_none') end
    local net = tonumber(payload.ped)
    local ped = net and NetworkGetEntityFromNetworkId(net) or 0
    if not ped or ped == 0 or not DoesEntityExist(ped) or GetEntityType(ped) ~= 1 or IsPedAPlayer(ped)
        or GetEntityModel(ped) ~= joaat(tanker.collectModel or 's_m_y_dockwork_01') then
        return Rpc.fail('bad_request')
    end
    l.ped = ped
    return { ok = true }
end)

-- The company driver drove the rig away (or the driver's game gave up on it): the server removes it.
Rpc.register('tanker:collected', function(src)
    removeLeftover(src)
    return { ok = true }
end)

-- the driver gives up: the run goes back to the depot for someone else, nothing is lost
Rpc.register('tanker:abort', function(src)
    local id = Supply.byDriver[src]
    local order = id and orders:get(id)
    if not order or order.status ~= 'in_transit' then return Rpc.fail('tanker_none') end
    orders:release(order, false)
    endMission(id, 'aborted', 'requeue')
    return { ok = true }
end)

-- the client asks on load, in case a run is waiting for them
Rpc.register('tanker:resume', function(src)
    resumeFor(src)
    return { ok = true }
end)

local function failRun(orderId, reason)
    local result = orders:fail(orderId, reason)
    endMission(orderId, reason, result.policy or 'requeue', 5000)
end

AddEventHandler('playerDropped', function()
    local src = source
    removeLeftover(src)
    local id = Supply.byDriver[src]
    if not id then return end
    local order = orders:get(id)
    -- what ran into the tank before they left counts, once
    local mission = Supply.missions[id]
    if mission and mission.unload then commitUnload(mission, order, GetGameTimer()) end
    -- the run waits for them at the depot, held in their name for a while
    if order and order.status == 'in_transit' then orders:release(order, true) end
    endMission(id, nil)
end)

AddEventHandler(Config.Names.playerLoaded, function(player)
    local src = player and player.PlayerData and player.PlayerData.source or source
    if src and Rpc.ready then SetTimeout(5000, function() resumeFor(src) end) end
end)

-- Automation upgrade: reorder when the tank runs low, if the account can pay what the order really costs.
-- It takes the direct delivery when that is on, otherwise it leaves a run at the depot. A station that can't
-- pay is told once, not retried every minute.
local reorderShort = {}     -- [stationId] = true once the owner was told

CreateThread(function()
    while true do
        Wait(Config.AutoReorder.checkSeconds * 1000)
        if Rpc.ready then
            local mode = orders:modes().direct and 'direct' or 'tanker'
            for _, st in ipairs(Stations.list) do
                if st.owner and Upgrades.effects(st).autoReorder then
                    local liters = PxUpgrades.reorderAmount(st.stock, orders:pendingLiters(st.id), Stations.capacity(st))
                    if mode == 'tanker' then liters = math.floor(math.min(liters, tanker.maxLoad) / 100) * 100 end
                    local q = liters >= Config.Supply.minOrder and orders:quote(liters, mode, {
                        wholesale = PxUpgrades.wholesale(Config.Supply.wholesalePrice, st.upgrades), deliveryMult = deliveryMult(st),
                        stock = st.stock, capacity = Stations.capacity(st), pending = orders:pendingLiters(st.id),
                    }) or nil
                    if q and q.ok then
                        if st.balance >= q.total then
                            reorderShort[st.id] = nil
                            Supply.create(nil, st, nil, liters, mode, true)
                        elseif not reorderShort[st.id] then
                            reorderShort[st.id] = true
                            Db.log(st.id, st.owner, 'auto_order_short', { amount = q.total, liters = liters })
                            local ownerSrc = Bridge.sourceOf(st.owner)
                            if ownerSrc then Bridge.notify(ownerSrc, PxLang('auto_order_short', { station = st.cfg.label, amount = Fmt.money(q.total) }), 'error') end
                        end
                    end
                end
            end
        end
    end
end)

-- The clock: direct orders arrive, runs out of time fail by policy, and the rig is watched.
CreateThread(function()
    while true do
        Wait(2000)
        if Rpc.ready then
            for _, event in ipairs(orders:tick()) do
                if event.kind == 'failed' then endMission(event.order.id, event.reason, event.policy, 5000) end
            end

            local clock = GetGameTimer()
            local list = {}
            for id, mission in pairs(Supply.missions) do list[#list + 1] = { id, mission } end
            for _, entry in ipairs(list) do
                local id, mission = entry[1], entry[2]
                local order = orders:get(id)
                -- unloading: commit what ran every few seconds, and watch the hose
                local u = mission.unload
                if u and mission.trailer and DoesEntityExist(mission.trailer) then
                    if u.phase == 'flowing' and clock - (u.committedAt or clock) >= 4000 then commitUnload(mission, order, clock) end
                    local driver = GetPlayerPed(mission.src)
                    local why = Unload.check(u, { trailerPos = GetEntityCoords(mission.trailer), player = Stations.playerCoords(mission.src),
                        dead = driver ~= nil and driver ~= 0 and GetEntityHealth(driver) <= 0 }, unloadCfg())
                    if why then
                        if u.phase == 'flowing' then commitUnload(mission, order, clock) end
                        u.phase = 'parked'
                        local push = { reason = why, delivered = mission.delivered or 0 }
                        -- every litre was already in: the hose is gone, so the run is complete right here
                        local st = mission.unloadDone and Stations.get(mission.stationId)
                        if st then
                            push.pay, push.complete, push.collectAfter = handOver(mission, st, mission.src), true, tanker.collectAfterSeconds or 120
                        end
                        if Bridge.online(mission.src) then Rpc.push(mission.src, 'tanker:hose', push) end
                    end
                end
                if mission.unloadDone then
                    -- delivered: only the hose is left to put away, nothing to fail any more
                elseif not order or order.status ~= 'in_transit' then
                    endMission(id, nil)
                elseif mission.truck then
                    local ped = GetPlayerPed(mission.src)
                    local truck, trailer = mission.truck, mission.trailer
                    if not DoesEntityExist(truck) or GetEntityHealth(truck) <= 0 then
                        failRun(id, 'truck')
                    elseif not DoesEntityExist(trailer) then
                        failRun(id, 'trailer')
                    elseif ped and ped ~= 0 and GetEntityHealth(ped) <= 0 then
                        failRun(id, 'died')
                    else
                        -- out of the truck too long (unloading happens on foot, so it doesn't count then)
                        local inTruck = GetVehiclePedIsIn(ped, false) == truck
                        if inTruck or mission.phase == 'unloading' or mission.phase == 'pickup' then
                            mission.leftAt = nil
                        else
                            mission.leftAt = mission.leftAt or clock
                            if clock - mission.leftAt > tanker.leaveTruckSeconds * 1000 then failRun(id, 'left') end
                        end
                        -- the trailer off the hitch too long, once it was picked up
                        if Supply.missions[id] and mission.phase == 'hauling' then
                            if #(GetEntityCoords(trailer) - GetEntityCoords(truck)) > 20.0 then
                                mission.detachedAt = mission.detachedAt or clock
                                if clock - mission.detachedAt > tanker.detachSeconds * 1000 then failRun(id, 'trailer') end
                            else
                                mission.detachedAt = nil
                            end
                        end
                    end
                end
            end
        end
    end
end)

-- the driver's game sees the truck (or gets in without keys): the keys again, for the plate actually on the truck
Rpc.register('tanker:keys', function(src, payload)
    local order, mission = missionOf(src, payload.orderId)
    if not order or not mission.truck or not DoesEntityExist(mission.truck) then return Rpc.fail('tanker_none') end
    local plate = trimPlate(GetVehicleNumberPlateText(mission.truck))
    giveKeys(src, mission.truck, plate)
    return { ok = true, plate = plate }
end)

-- the client reports the hitch; the server only uses it to start watching the trailer
Rpc.register('tanker:hitched', function(src, payload)
    local order, mission = missionOf(src, payload.orderId)
    if not order or not mission.truck then return Rpc.fail('tanker_none') end
    if mission.phase == 'pickup' and hitched(mission, true) then mission.phase = 'hauling' end
    return { ok = true, phase = mission.phase }
end)

AddEventHandler('onResourceStop', function(name)
    if name ~= GetCurrentResourceName() then return end
    for _, mission in pairs(Supply.missions) do despawn(mission, 0) end
    for src in pairs(leftovers) do removeLeftover(src) end
end)

-- a rig nobody collected (the driver's game crashed mid-pickup): removed after its time
CreateThread(function()
    while true do
        Wait(30000)
        local now = GetGameTimer()
        for src, l in pairs(leftovers) do
            if now > l.untilMs then removeLeftover(src) end
        end
    end
end)

-- after a restart, players already online get their held runs back
CreateThread(function()
    while not Rpc.ready do Wait(500) end
    Wait(3000)
    for _, id in ipairs(GetPlayers()) do resumeFor(tonumber(id)) end
end)
