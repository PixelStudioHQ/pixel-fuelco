-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- Schema and the few queries shared by several files.

Db = {}

-- install.sql is the one source of truth for the schema, we just run it
function Db.migrate()
    local sql = LoadResourceFile(GetCurrentResourceName(), 'install.sql')
    if not sql then error('install.sql is missing') end

    sql = sql:gsub('%-%-[^\n]*', '')
    for statement in sql:gmatch('[^;]+') do
        if statement:find('%S') then MySQL.query.await(statement) end
    end

    -- indexes added after a table first shipped: CREATE TABLE IF NOT EXISTS skips them on an existing install
    Db.ensureIndex('pixel_fuelco_sessions', 'citizen_station', '(`citizenid`, `station_id`, `created_at`)')
    Db.ensureIndex('pixel_fuelco_transactions', 'station_owner_id', '(`station_id`, `owner`, `id`)')
end

function Db.ensureIndex(tableName, name, columns)
    local found = MySQL.scalar.await([[SELECT COUNT(*) FROM information_schema.statistics
        WHERE table_schema = DATABASE() AND table_name = ? AND index_name = ?]], { tableName, name })
    if (tonumber(found) or 0) > 0 then return end
    MySQL.query.await(('ALTER TABLE `%s` ADD INDEX `%s` %s'):format(tableName, name, columns))
end

function Db.prune()
    local days = Config.Logs.keepDays or 0
    if days <= 0 then return end
    MySQL.update.await('DELETE FROM pixel_fuelco_transactions WHERE created_at < NOW() - INTERVAL ? DAY AND type <> ?', { days, 'purchase' })
    MySQL.update.await('DELETE FROM pixel_fuelco_sessions WHERE status = ? AND created_at < NOW() - INTERVAL ? DAY', { 'finalized', days })
    MySQL.update.await('DELETE FROM pixel_fuelco_payouts WHERE paid_at IS NOT NULL AND paid_at < NOW() - INTERVAL ? DAY', { days })
end

function Db.log(stationId, owner, kind, data)
    data = data or {}
    -- every station event is also announced: add-on listeners and the Discord log hear it from here.
    -- quiet = a second line for the same event (a transfer is written once for each owner, announced once).
    if Events and not data.quiet then pcall(Events.station, kind, stationId, owner, data) end
    MySQL.insert('INSERT INTO pixel_fuelco_transactions (station_id, owner, type, amount, liters, cogs, actor, actor_name, note) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)', {
        stationId, owner, kind, data.amount or 0, data.liters or 0, data.cogs or 0,
        data.actor, data.actorName, data.note and tostring(data.note):sub(1, 255) or nil,
    })
end

-- Money for someone who may be offline. Paid now if they are online, otherwise when they next load.
function Db.payout(citizenid, account, amount, reason)
    if not citizenid or amount <= 0 then return end

    local src = Bridge.sourceOf(citizenid)
    if src and Bridge.addMoney(src, account, amount, 'pixel-fuelco-' .. reason) then return true end

    MySQL.insert.await('INSERT INTO pixel_fuelco_payouts (citizenid, account, amount, reason) VALUES (?, ?, ?, ?)', {
        citizenid, account, amount, reason,
    })
    return false
end

function Db.payPending(src)
    local citizenid = Bridge.citizenid(src)
    if not citizenid then return end

    local rows = MySQL.query.await('SELECT id, account, amount, reason FROM pixel_fuelco_payouts WHERE citizenid = ? AND paid_at IS NULL', { citizenid })
    for _, row in ipairs(rows or {}) do
        -- mark first, so a second load at the same moment can't pay it twice
        local claimed = MySQL.update.await('UPDATE pixel_fuelco_payouts SET paid_at = NOW() WHERE id = ? AND paid_at IS NULL', { row.id })
        if claimed == 1 then
            local amount = tonumber(row.amount) or 0
            if Bridge.addMoney(src, row.account, amount, 'pixel-fuelco-' .. row.reason) then
                Bridge.notify(src, PxLang('payout_received', { amount = Fmt.money(amount), reason = PxLang('reason_' .. row.reason) }), 'success')
            else
                MySQL.update.await('UPDATE pixel_fuelco_payouts SET paid_at = NULL WHERE id = ?', { row.id })
            end
        end
    end
end
