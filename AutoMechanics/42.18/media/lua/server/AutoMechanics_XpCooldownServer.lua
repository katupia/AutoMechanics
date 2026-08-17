AutoMechanics = AutoMechanics or {}

--Server-side half of the XP-cooldown sync (see AutoMechanics_XpCooldownSync.lua on the
--client, AutoMechanics_XpCooldownFilter.lua for what the cooldown lookup means). The client
--can't read its own IsoPlayer.mechanicsItem reliably in true MP - only the server's copy is
--authoritative - so it asks here instead.
--
--The client sends raw item ids + vehicle:getId() rather than a pre-built cooldown key: the key
--needs vehicle:getMechanicalID(), which the client's local vehicle object can't be trusted for
--(it's assigned randomly on spawn and never synced over the network - see BaseVehicle.java).
--So we resolve OUR OWN authoritative vehicle reference from vehicle:getId() (getVehicleById,
--the same identifier the game itself uses for vehicles across client/server) and build the key
--from its mechanicalId, which is guaranteed to match what addMechanicsItem actually stored.
local function onClientCommand(module, command, player, args)
    if module ~= AutoMechanics.ModKey then return end
    if command ~= "queryXpCooldown" then return end
    if not player or not args or not args.itemIds or not args.vehicleShortId then return end

    local vehicle = getVehicleById(args.vehicleShortId)
    if not vehicle then return end

    local mechanicalId = vehicle:getMechanicalID()
    local results = {}

    for _, itemId in ipairs(args.itemIds) do
        local key = itemId .. mechanicalId .. "0"
        results[tostring(itemId)] = player:getMechanicsItem(key) or false --false: confirmed not on cooldown
    end

    sendServerCommand(player, AutoMechanics.ModKey, "xpCooldownResult", { vehicleShortId = args.vehicleShortId, results = results })
end

Events.OnClientCommand.Add(onClientCommand)
