-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe
-- Framework calls. qb-core forks expose players differently, so all of that lives here.

Bridge = {}

local QBCore = exports['qb-core']:GetCoreObject()
local hasExport = nil

function Bridge.player(src)
    if hasExport ~= false then
        local ok, player = pcall(function() return exports['qb-core']:GetPlayer(src) end)
        if ok then
            hasExport = true
            return player
        end
        hasExport = false
    end
    return QBCore.Functions.GetPlayer(src)
end

-- the OOP fork has both player.X and player.Functions.X, classic qb-core only the second
local function call(player, method, ...)
    local fns = player.Functions
    local fn = (fns and fns[method]) or player[method]
    if not fn then return nil end
    return fn(...)
end

function Bridge.citizenid(src)
    local player = Bridge.player(src)
    return player and player.PlayerData and player.PlayerData.citizenid or nil
end

function Bridge.name(src)
    local player = Bridge.player(src)
    local info = player and player.PlayerData and player.PlayerData.charinfo
    if not info then return GetPlayerName(src) or ('#' .. tostring(src)) end
    local name = ('%s %s'):format(info.firstname or '', info.lastname or '')
    return name:match('^%s*(.-)%s*$')
end

function Bridge.money(src, account)
    local player = Bridge.player(src)
    if not player then return 0 end
    local value = call(player, 'GetMoney', account)
    if value == nil and player.PlayerData and player.PlayerData.money then
        value = player.PlayerData.money[account]
    end
    return tonumber(value) or 0
end

function Bridge.removeMoney(src, account, amount, reason)
    if amount <= 0 then return true end
    local player = Bridge.player(src)
    if not player then return false end
    if Bridge.money(src, account) < amount then return false end
    return call(player, 'RemoveMoney', account, amount, reason) == true
end

function Bridge.addMoney(src, account, amount, reason)
    if amount <= 0 then return true end
    local player = Bridge.player(src)
    if not player then return false end
    return call(player, 'AddMoney', account, amount, reason) == true
end

function Bridge.sourceOf(citizenid)
    if not citizenid then return nil end
    local ok, player = pcall(function() return exports['qb-core']:GetPlayerByCitizenId(citizenid) end)
    if not ok or not player then player = QBCore.Functions.GetPlayerByCitizenId(citizenid) end
    return player and player.PlayerData and player.PlayerData.source or nil
end

-- ping can read 0 on a local server, the name is only there while the player is connected
-- on-duty players in any of these jobs, and their server ids
function Bridge.police(jobs)
    local want = {}
    for _, name in ipairs(jobs or {}) do want[name] = true end
    local out = {}
    for _, id in ipairs(GetPlayers()) do
        local src = tonumber(id)
        local player = Bridge.player(src)
        local job = player and player.PlayerData and player.PlayerData.job
        if job and want[job.name] and job.onduty ~= false then out[#out + 1] = src end
    end
    return out
end

function Bridge.online(src)
    return src and src > 0 and GetPlayerName(src) ~= nil
end

function Bridge.notify(src, message, kind)
    TriggerClientEvent('QBCore:Notify', src, message, kind or 'primary')
end

function Bridge.isAdmin(src)
    if src == 0 then return true end
    if IsPlayerAceAllowed(src, Config.Admin.ace) then return true end
    local ok, allowed = pcall(QBCore.Functions.HasPermission, src, 'admin')
    return ok and allowed == true
end

-- Items go through ox_inventory when it runs, otherwise qb-inventory's exports (current qb-core),
-- then the player object (older builds).
local function ox()
    return GetResourceState('ox_inventory') == 'started'
end

local function inventory(method, ...)
    local args = table.pack(...)
    local ok, result = pcall(function() return exports['qb-inventory'][method](exports['qb-inventory'], table.unpack(args, 1, args.n)) end)
    if ok then return true, result end
    return false
end

function Bridge.hasItem(src, name)
    if ox() then return (exports.ox_inventory:GetItemCount(src, name) or 0) > 0 end
    return Bridge.getItem(src, name) ~= nil
end

function Bridge.getItem(src, name)
    if ox() then
        local slot = exports.ox_inventory:GetSlotWithItem(src, name)
        if not slot then return nil end
        return { name = slot.name, slot = slot.slot, info = slot.metadata or {}, amount = slot.count }
    end
    local ok, item = inventory('GetItemByName', src, name)
    if ok then return item end
    local player = Bridge.player(src)
    return player and call(player, 'GetItemByName', name) or nil
end

-- the item in one slot, for checks that must not mistake one can for another
function Bridge.getItemInSlot(src, slot)
    if not slot then return nil end
    if ox() then
        local s = exports.ox_inventory:GetSlot(src, slot)
        if not s then return nil end
        return { name = s.name, slot = s.slot, info = s.metadata or {}, amount = s.count }
    end
    local ok, item = inventory('GetItemBySlot', src, slot)
    if ok then return item end
    local player = Bridge.player(src)
    return player and call(player, 'GetItemBySlot', slot) or nil
end

function Bridge.canAddItem(src, name, amount)
    if ox() then return exports.ox_inventory:CanCarryItem(src, name, amount) == true end
    local ok, result = inventory('CanAddItem', src, name, amount)
    if ok then return result == true end
    return true
end

function Bridge.addItem(src, name, amount, info)
    if ox() then return exports.ox_inventory:AddItem(src, name, amount, info) == true end
    local ok, result = inventory('AddItem', src, name, amount, nil, info, 'pixel-fuelco')
    if ok then return result == true end
    local player = Bridge.player(src)
    return player ~= nil and call(player, 'AddItem', name, amount, nil, info) == true
end

function Bridge.removeItem(src, name, amount, slot)
    if ox() then return exports.ox_inventory:RemoveItem(src, name, amount, nil, slot) == true end
    local ok, result = inventory('RemoveItem', src, name, amount, slot, 'pixel-fuelco')
    if ok then return result == true end
    local player = Bridge.player(src)
    return player ~= nil and call(player, 'RemoveItem', name, amount, slot) == true
end

-- the jerry can keeps its litres in info.fuel; ammo mirrors it for scripts that read the weapon
function Bridge.setCanFuel(src, item, liters)
    local info = type(item.info) == 'table' and item.info or {}
    info.fuel = liters
    info.ammo = math.floor(liters)
    if ox() then
        exports.ox_inventory:SetMetadata(src, item.slot, info)
        return true
    end
    local ok, result = inventory('SetItemData', src, item.name, 'info', info, item.slot)
    if ok and result == true then return true end
    if not Bridge.removeItem(src, item.name, 1, item.slot) then return false end
    return Bridge.addItem(src, item.name, 1, info)
end

function Bridge.validAccount(account)
    for _, name in ipairs(Config.Payment.methods) do
        if name == account then return true end
    end
    return false
end
