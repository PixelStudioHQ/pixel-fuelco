-- pixel-fuelco | Copyright (c) 2026 Pixel Studio | discord.gg/H56VkFnpqe

print(('^3pixel-fuelco v%s^7 by Pixel Studio · discord.gg/H56VkFnpqe'):format(GetResourceMetadata(GetCurrentResourceName(), 'version', 0) or '?'))

MySQL.ready(function()
    local ok, err = pcall(function()
        Db.migrate()
        Db.prune()
        Stations.load()
        Upgrades.load()
        -- before any client write is taken: vehicles already out keep the level the server gave them
        local seeded = Fuel.seedWorld()
        if seeded > 0 then print(('[pixel-fuelco] kept the fuel level of %d vehicle(s) already out'):format(seeded)) end
        Fill.recover()
        Heist.load()
        Supply.load()
        Stations.publishNow()
    end)

    if not ok then
        print('^1[pixel-fuelco] could not start: ' .. tostring(err) .. '^7')
        return
    end

    Rpc.ready = true
    local modes = Supply.orders:modes()
    print(('[pixel-fuelco] fuel system ready: %d stations, supply %s%s, answering exports for %s'):format(
        #Stations.list, modes.direct and 'direct' or '', modes.tanker and (modes.direct and ' + tanker' or 'tanker') or '',
        table.concat(Config.Compat.names, ', ')))

    -- an old fuel script still running would burn and set fuel next to ours.
    -- walk the real resource list: GetResourceState also says "started" for
    -- the names we provide ourselves, which would be a false alarm
    local oldFuel = { LegacyFuel = true, ['cdn-fuel'] = true, ['ps-fuel'] = true, ['lj-fuel'] = true,
        ['qb-fuel'] = true, ox_fuel = true, ['Renewed-Fuel'] = true, lc_fuel = true }
    for i = 0, GetNumResources() - 1 do
        local name = GetResourceByFindIndex(i)
        if name and oldFuel[name] and GetResourcePath(name) ~= GetResourcePath(GetCurrentResourceName()) then
            local state = GetResourceState(name)
            if state == 'started' or state == 'starting' then
                print(('^3[pixel-fuelco] %s is running. Stop it: pixel-fuelco replaces it.^7'):format(name))
            end
        end
    end

    -- money owed from while the resource was down
    for _, id in ipairs(GetPlayers()) do Db.payPending(tonumber(id)) end
end)

AddEventHandler(Config.Names.playerLoaded, function(player)
    local src = player and player.PlayerData and player.PlayerData.source or source
    if not src or not Rpc.ready then return end
    SetTimeout(3000, function() Db.payPending(src) end)
end)
