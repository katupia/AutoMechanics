require "AutoMechanics"

--Project Zomboid only grants Mechanics XP for installing/uninstalling a given item on a
--given vehicle once per rolling 24 in-game-hour window (IsoPlayer.mechanicsItem, see
--IsoPlayer.addMechanicsItem/getMechanicsItem in the decompiled Java). Training a part again
--inside that window still "succeeds" but yields no Mechanics XP.
--
--This file skips such parts from the "Train Mechanics" job list (controlled by the
--AutoMechanics.OPTIONS.SkipXpCooldownParts mod option, default on), UNLESS removing one is
--a necessary step to reach another part that IS still XP-eligible (e.g. a cooled-down tire
--blocking access to a fresh brake). "Uninstall All" is never filtered: it wants everything
--off the vehicle regardless of XP.

--The mounted item's own ID is the stable, network-safe half of the cooldown lookup key
--IsoPlayer:addMechanicsItem/getMechanicsItem use (item id + vehicle mechanical id + "0" for
--uninstall direction, "1" for install - see ISInstallVehiclePart.lua/ISUninstallVehiclePart.lua).
--Exposed (not local) so AutoMechanics_XpCooldownSync.lua can send the same ids in its server
--query without duplicating this.
function AutoMechanics.getUninstallCooldownItemId(part)
    local item = part and part:getInventoryItem()
    return item and item:getID()
end

--Builds the FULL lookup key using vehicle:getMechanicalID(). Only safe to call with a vehicle
--reference you know is authoritative for that value (the server's own, or solo where client
--and server share the same object) - see readCooldownTimestamp below for why a client-side
--vehicle reference in real MP is NOT safe to use for this.
local function buildCooldownKey(vehicle, itemId)
    if not itemId or not vehicle then return nil end
    return itemId .. vehicle:getMechanicalID() .. "0"
end

--Reads an item's stored cooldown timestamp (or nil). Prefers the server-confirmed cache
--(AutoMechanics_XpCooldownSync.lua, keyed by vehicle:getId() + item id) when it has an answer,
--falling back to a direct client-side read otherwise.
--
--The direct fallback is only reliable in solo: BaseVehicle.mechanicalId is assigned via
--Rand.Next(100000) when a vehicle is spawned (BaseVehicle.java) and is never sent over the
--network (no packet references it, unlike vehicle:getId() which the game itself uses to
--identify vehicles across client/server, e.g. the vanilla "vehicle crash" client command).
--So in real MP a client's local vehicle object can have a completely different mechanicalId
--than the server's, and a key built from it will never match what the server actually stored
--- this is why the sync cache exists and is looked up by item id, not by the full key.
local function readCooldownTimestamp(player, vehicle, itemId)
    local cache = AutoMechanics.xpCooldownCache and vehicle and AutoMechanics.xpCooldownCache[tostring(vehicle:getId())]
    local cached = cache and cache[tostring(itemId)]

    if cached ~= nil then
        if cached == false then return nil end
        return cached
    end

    local key = buildCooldownKey(vehicle, itemId)
    if not key then return nil end
    return player:getMechanicsItem(key)
end

function AutoMechanics.isPartOnXpCooldown(player, vehicle, part)
    local itemId = AutoMechanics.getUninstallCooldownItemId(part)
    if not itemId then return false end

    local stored = readCooldownTimestamp(player, vehicle, itemId)

    if AutoMechanics.getVerbose() then
        print("AutoMechanics isPartOnXpCooldown itemId=" .. tostring(itemId) .. " stored=" .. tostring(stored)
            .. " isClient=" .. tostring(isClient()) .. " isServer=" .. tostring(isServer()))
    end

    return stored ~= nil
end

--in-game clock timestamp (ms) when this part's cooldown lifts, or nil if it isn't on cooldown
function AutoMechanics.getXpCooldownExpiry(player, vehicle, part)
    local itemId = AutoMechanics.getUninstallCooldownItemId(part)
    if not itemId then return nil end

    local stored = readCooldownTimestamp(player, vehicle, itemId)
    if not stored then return nil end

    return stored + 86400000 --24 in-game hours, matches IsoPlayer.updateMechanicsItems()
end

--True if uninstalling blockerPart would (directly, or transitively through further
--cooled-down parts) make some other still-eligible part in jobListMaybe reachable.
local function unlocksXpEligiblePart(player, vehicle, blockerPart, jobListMaybe, visited)
    local blockerId = blockerPart and blockerPart:getId()
    if not blockerId then return false end

    visited = visited or {}
    if visited[blockerId] then return false end --cycle guard
    visited[blockerId] = true

    for _, partIndex in ipairs(jobListMaybe) do
        local candidate = vehicle:getPartByIndex(partIndex)
        local keyvalues = candidate and candidate:getTable("uninstall")
        local requireUninstalled = keyvalues and keyvalues.requireUninstalled

        if requireUninstalled == blockerId then
            if not AutoMechanics.isPartOnXpCooldown(player, vehicle, candidate) then
                return true
            end
            if unlocksXpEligiblePart(player, vehicle, candidate, jobListMaybe, visited) then
                return true
            end
        end
    end

    return false
end

--Shared entry point: given a freshly-built jobListAvailable/jobListMaybe (part indexes),
--returns a NEW jobListAvailable with XP-dead parts dropped (unless they unlock something).
--Used both by the real startAutoMechanicsTraining hook below and by
--AutoMechanics.wouldTrainMechanicsDoAnything (dry run, for the menu tooltip/button state).
function AutoMechanics.filterXpDeadParts(player, vehicle, jobListAvailable, jobListMaybe)
    if not AutoMechanics.getSkipXpCooldownParts() then return jobListAvailable end

    local filtered = {}
    for _, partIndex in ipairs(jobListAvailable) do
        local part = vehicle:getPartByIndex(partIndex)
        local onCooldown = part and AutoMechanics.isPartOnXpCooldown(player, vehicle, part)

        if not onCooldown or unlocksXpEligiblePart(player, vehicle, part, jobListMaybe) then
            table.insert(filtered, partIndex)
        elseif AutoMechanics.getVerbose() then
            print("AutoMechanics skipping part " .. partIndex .. " " .. tostring(part and part:getId())
                .. ": on XP cooldown and unlocks nothing else.")
        end
    end

    return filtered
end

--hook: after the vanilla job-list build, drop XP-cooldown parts that don't unlock anything
local vanilla_startAutoMechanicsTraining = startAutoMechanicsTraining
function startAutoMechanicsTraining(player, vehicle)
    vanilla_startAutoMechanicsTraining(player, vehicle)

    local state = AutoMechanics.getState(player)
    local jobOrganisation = state and state.jobOrganisation
    if not jobOrganisation then return end
    if state.uninstallOnly then return end --Uninstall All wants everything gone regardless of XP

    jobOrganisation.jobListAvailable = AutoMechanics.filterXpDeadParts(
        player, vehicle, jobOrganisation.jobListAvailable, jobOrganisation.jobListMaybe)
end

--Dry-run: scans the vehicle exactly like startAutoMechanicsTraining would, without touching
--any per-player state. Single source of truth for both the Train Mechanics button's
--notAvailable state and its tooltip, so the two can never disagree about why. Returns:
--  player, vehicle       - echoed back for convenience
--  jobListAvailable      - part indexes immediately uninstallable now (state 2)
--  jobListMaybe          - part indexes uninstallable in principle but blocked (state 1)
--  afterXpFilter         - jobListAvailable after dropping XP-dead parts (see filterXpDeadParts)
--  anyAvailable/anyMaybe - #jobListAvailable > 0 / #jobListMaybe > 0
--  wouldDoAnything       - #afterXpFilter > 0: would clicking Train Mechanics do something?
--Not meaningful for Uninstall All, which is never filtered by XP cooldown.
function AutoMechanics.analyzeTrainMechanicsAvailability(player, vehicle)
    local jobListAvailable = {}
    local jobListMaybe = {}

    if vehicle then
        for i = 0, vehicle:getPartCount() - 1 do
            local part = vehicle:getPartByIndex(i)
            local jobAvailability = AutoMechanics.getPartValidForTrainingState(player, part)
            if jobAvailability == 2 then
                table.insert(jobListAvailable, i)
            elseif jobAvailability == 1 then
                table.insert(jobListMaybe, i)
            end
        end
    end

    local afterXpFilter = AutoMechanics.filterXpDeadParts(player, vehicle, jobListAvailable, jobListMaybe)

    if AutoMechanics.getVerbose() then
        print("AutoMechanics analyzeTrainMechanicsAvailability: available=" .. #jobListAvailable
            .. " maybe=" .. #jobListMaybe .. " afterXpFilter=" .. #afterXpFilter)
    end

    return {
        player = player,
        vehicle = vehicle,
        jobListAvailable = jobListAvailable,
        jobListMaybe = jobListMaybe,
        afterXpFilter = afterXpFilter,
        anyAvailable = #jobListAvailable > 0,
        anyMaybe = #jobListMaybe > 0,
        wouldDoAnything = #afterXpFilter > 0,
    }
end

function AutoMechanics.wouldTrainMechanicsDoAnything(player, vehicle)
    return AutoMechanics.analyzeTrainMechanicsAvailability(player, vehicle).wouldDoAnything
end
