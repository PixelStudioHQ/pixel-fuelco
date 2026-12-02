-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- Station upgrades: bought from the station account, read everywhere through Upgrades.effects.

Upgrades = {}


function Upgrades.load()
    for _, row in ipairs(MySQL.query.await('SELECT station_id, track, level FROM pixel_fuelco_upgrades') or {}) do
        local st = Stations.get(row.station_id)
        if st and Config.Upgrades[row.track] then st.upgrades[row.track] = tonumber(row.level) or 0 end
    end
end

function Upgrades.effects(st)
    return PxUpgrades.effects(st and st.upgrades or {})
end

-- a station that goes back to the state starts over
function Upgrades.reset(st)
    MySQL.update.await('DELETE FROM pixel_fuelco_upgrades WHERE station_id = ?', { st.id })
    st.upgrades = {}
end

function Upgrades.set(st, track, level)
    MySQL.insert.await('INSERT INTO pixel_fuelco_upgrades (station_id, track, level) VALUES (?, ?, ?) ON DUPLICATE KEY UPDATE level = VALUES(level)', {
        st.id, track, level,
    })
    st.upgrades[track] = level
end

-- The list the tablet shows: level, what the next one gives, what it costs and whether it can be bought.
function Upgrades.list(st)
    local out = {}
    for _, track in ipairs(Config.UpgradeOrder) do
        local def = Config.Upgrades[track]
        if def then
            local cost, err, info = PxUpgrades.next(st.upgrades, track)
            out[#out + 1] = {
                track = track,
                icon = def.icon,
                level = PxUpgrades.level(st.upgrades, track),
                max = #def.levels,
                value = PxUpgrades.value(st.upgrades, track),
                nextValue = info and info.value or nil,
                cost = cost,
                blocked = err,
                requires = err == 'upgrade_requires' and info or nil,
            }
        end
    end
    return out
end

Rpc.register('upgrade:buy', function(src, payload)
    local st, role, citizenid = Stations.access(src, payload.stationId, 'upgrade')
    if not st then return Rpc.fail(role) end

    local track = payload.track
    if type(track) ~= 'string' or not Config.Upgrades[track] then return Rpc.fail('upgrade_unknown') end
    -- the owner the role was checked against: the money only moves while they still own it
    local owner = st.owner

    -- the station's money lock, the same one sales and the safe use
    local got, result = Stations.withLock(st, function()
        local level = PxUpgrades.level(st.upgrades, track)
        -- the page sends the level it showed, so a stale click can't buy a level twice
        if tonumber(payload.from) ~= level then return Rpc.fail('upgrade_changed') end

        local cost, err, info = PxUpgrades.next(st.upgrades, track)
        if not cost then return Rpc.fail(err, info) end
        if not Stations.takeBalance(st, cost, owner) then return Rpc.fail('order_no_balance', { amount = cost }) end

        MySQL.insert.await('INSERT IGNORE INTO pixel_fuelco_upgrades (station_id, track, level) VALUES (?, ?, 0)', { st.id, track })
        local changed = MySQL.update.await('UPDATE pixel_fuelco_upgrades SET level = level + 1 WHERE station_id = ? AND track = ? AND level = ?', {
            st.id, track, level,
        })
        if changed ~= 1 then
            Stations.addBalance(st, cost, owner)
            return Rpc.fail('upgrade_changed')
        end

        st.upgrades[track] = level + 1
        Stations.log(st, 'upgrade', { amount = -cost, actor = citizenid, actorName = Bridge.name(src), note = ('%s %d'):format(track, level + 1) })
        Stations.changed(st)
        return { ok = true, level = level + 1 }
    end)

    if not got then return Rpc.fail('station_busy') end
    return result
end)
