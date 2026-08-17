require "AutoMechanics"

--IsoPlayer.mechanicsItem (the XP-cooldown table, see AutoMechanics_XpCooldownFilter.lua) is
--never synced to a real MP client - each side has its own separate IsoPlayer object, and only
--the server's copy gets updated authoritatively. So the client has to explicitly ask the
--server what it knows and cache the answer.
--
--We deliberately send raw item ids + vehicle:getId() rather than a pre-built cooldown key:
--the key needs vehicle:getMechanicalID(), which is assigned randomly on vehicle spawn
--(BaseVehicle.java) and never synced over the network, so a client-built key would almost
--never match what the server actually stored. The server rebuilds the key itself from its own
--authoritative vehicle reference (see AutoMechanics_XpCooldownServer.lua) using vehicle:getId(),
--which the game itself already relies on to identify vehicles across client/server.
--
--cache layout: AutoMechanics.xpCooldownCache[tostring(vehicle:getId())][tostring(itemId)] =
--timestamp or false (false means "server confirmed this item is not on cooldown", distinct
--from "no answer yet"). Keys are stringified since the results table travels through the
--KahluaTable command-args bridge, which is only proven reliable here with string keys.
AutoMechanics.xpCooldownCache = AutoMechanics.xpCooldownCache or {}
AutoMechanics.xpCooldownLastRequestAt = AutoMechanics.xpCooldownLastRequestAt or {}

--don't re-query the same vehicle more than once every few seconds (menu rebuilds happen a lot
--while hovering parts/right-clicking)
local REQUERY_INTERVAL_MS = 2000

--Sends one batched request covering every candidate part (available or maybe-blocked) on
--vehicle, so the cache used by isPartOnXpCooldown/getXpCooldownExpiry gets populated for this
--vehicle. Fire-and-forget: the response (AutoMechanics.onXpCooldownResult below) only updates
--the cache for the *next* time it's read - by design, this does not re-open or refresh any
--currently-displayed menu/tooltip.
function AutoMechanics.requestXpCooldownInfo(player, vehicle, jobListAvailable, jobListMaybe)
    if not player or not vehicle then return end
    if not player:isLocalPlayer() then return end

    local vehicleShortId = vehicle:getId()
    local vehicleKey = tostring(vehicleShortId)
    local now = getTimestampMs()
    local lastRequest = AutoMechanics.xpCooldownLastRequestAt[vehicleKey]
    if lastRequest and (now - lastRequest) < REQUERY_INTERVAL_MS then return end

    local itemIds = {}
    local seen = {}

    for _, list in ipairs({ jobListAvailable, jobListMaybe }) do
        for _, partIndex in ipairs(list or {}) do
            local part = vehicle:getPartByIndex(partIndex)
            local itemId = part and AutoMechanics.getUninstallCooldownItemId(part)
            if itemId and not seen[itemId] then
                seen[itemId] = true
                table.insert(itemIds, itemId)
            end
        end
    end

    if #itemIds == 0 then return end

    AutoMechanics.xpCooldownLastRequestAt[vehicleKey] = now

    if AutoMechanics.getVerbose() then
        print("AutoMechanics requesting XP cooldown info for vehicle " .. vehicleKey .. ", " .. #itemIds .. " item(s)")
    end

    sendClientCommand(player, AutoMechanics.ModKey, "queryXpCooldown", { vehicleShortId = vehicleShortId, itemIds = itemIds })
end

--Handles the server's "xpCooldownResult" reply (dispatched from AutoMechanics.OnServerCommand
--in AutoMechanics_OnMechaniceActionSilentFail.lua). Merges the results into the cache.
function AutoMechanics.onXpCooldownResult(args)
    if not args or not args.vehicleShortId or not args.results then return end

    local vehicleKey = tostring(args.vehicleShortId)
    local cache = AutoMechanics.xpCooldownCache[vehicleKey]
    if not cache then
        cache = {}
        AutoMechanics.xpCooldownCache[vehicleKey] = cache
    end

    local count = 0
    for itemIdStr, value in pairs(args.results) do
        cache[itemIdStr] = value --false = confirmed not on cooldown, number = cooldown timestamp
        count = count + 1
    end

    if AutoMechanics.getVerbose() then
        print("AutoMechanics received XP cooldown info for vehicle " .. vehicleKey .. ", " .. count .. " item(s)")
    end
end
