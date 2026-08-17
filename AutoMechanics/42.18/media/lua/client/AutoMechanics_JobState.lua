AutoMechanics = AutoMechanics or {}

--Per-player automation state, keyed by player object. This lets several local (split-screen)
--players each run their own AutoMechanics job on their own vehicle without stomping each
--other's progress. Created lazily via AutoMechanics.getState(player); an entry looks like:
-- {
--     started = true/false,           -- bulk "Train"/"Uninstall All" job running
--     uninstallOnly = true/false,
--     jobOrganisation = { ... } or nil,
--     DelayTimer = 0,
--     queueContinueScheduled = false,
--     queueWatchdog = { ticks = 0, reason = nil },
--     untilSuccess = { timeSpeed = 1, delayTimer = 0, part = nil, item = nil, isInstall = false },
-- }
AutoMechanics.jobs = AutoMechanics.jobs or {}
AutoMechanics.pausedJobByVehicleKey = AutoMechanics.pausedJobByVehicleKey or {}

--tracks whether the shared OnTick/watchdog/untilSuccess listeners are currently registered,
--so we never Events.OnTick.Add the same closure twice (the engine does not dedupe callbacks).
AutoMechanics.onTickRunning = AutoMechanics.onTickRunning or false
AutoMechanics.watchdogRunning = AutoMechanics.watchdogRunning or false
AutoMechanics.untilSuccessRunning = AutoMechanics.untilSuccessRunning or false

--TODO check if part has already given its xp. if so, skip it:
--if (this.mechanicsItem.get(Long.parseLong(itemid)) == null && !GameClient.client)
--this is vanilla condition for xp on success from IsoPlayer. maybe only server side.

local function copyArray(src)
    local copy = {}

    if not src then return copy end

    for i, value in ipairs(src) do
        copy[i] = value
    end

    return copy
end

local function getVehiclePartIndex(vehicle, targetPart)
    if not vehicle or not targetPart then return nil end

    for i = 0, vehicle:getPartCount() - 1 do
        if vehicle:getPartByIndex(i) == targetPart then
            return i
        end
    end

    return nil
end

local function hasResumeWorthyProgress(jobOrganisation)
    if not jobOrganisation then return false end

    if jobOrganisation.pendingJob ~= nil then return true end
    if jobOrganisation.jobPriorityUninstall ~= nil then return true end
    if jobOrganisation.jobPriorityInstall ~= nil then return true end
    if jobOrganisation.jobListDone and #jobOrganisation.jobListDone > 0 then return true end
    if jobOrganisation.jobListUninstalled and #jobOrganisation.jobListUninstalled > 0 then return true end

    return false
end

--returns this player's automation state, or nil if that player never started one. Use this
--in hooks that fire for every character (install/uninstall/pathfind) so we don't allocate
--a state table for players who never touch AutoMechanics.
function AutoMechanics.peekState(player)
    if not player then return nil end
    return AutoMechanics.jobs[player]
end

--returns this player's automation state, creating an empty one if needed.
function AutoMechanics.getState(player)
    if not player then return nil end

    local state = AutoMechanics.jobs[player]
    if not state then
        state = {
            started = false,
            uninstallOnly = false,
            jobOrganisation = nil,
            DelayTimer = 0,
            queueContinueScheduled = false,
            queueWatchdog = { ticks = 0, reason = nil },
            untilSuccess = { timeSpeed = 1, delayTimer = 0, part = nil, item = nil, isInstall = false },
        }
        AutoMechanics.jobs[player] = state
    end

    return state
end

--true if some other player currently has automation progress that a shared resource
--(game speed) shouldn't be reset out from under. Project Zomboid has a single game-wide
--time multiplier, so several split-screen players can't each get their own game speed;
--this only avoids one player's stop/start stepping on another player's in-progress job.
local function anyOtherJobActive(excludePlayer)
    for player, state in pairs(AutoMechanics.jobs) do
        if player ~= excludePlayer and (state.queueContinueScheduled or state.jobOrganisation ~= nil) then
            return true
        end
    end
    return false
end

local function isMechanicsTimedAction(action, jobOrganisation)
    if not action then return false end

    local actionType = tostring(action.Type or action.type or "")

    if actionType == "ISInstallVehiclePart" then return true end
    if actionType == "ISUninstallVehiclePart" then return true end

    if jobOrganisation and jobOrganisation.pendingPart and action.part == jobOrganisation.pendingPart then
        return true
    end

    return false
end

function AutoMechanics.isMechanicsActionQueued(playerObj)
    if not ISTimedActionQueue or not playerObj then return false end

    local queue = nil

    if ISTimedActionQueue.queues then
        queue = ISTimedActionQueue.queues[playerObj]
    end

    if not queue and ISTimedActionQueue.getTimedActionQueue then
        queue = ISTimedActionQueue.getTimedActionQueue(playerObj)
    end

    if not queue then return false end

    local state = AutoMechanics.peekState(playerObj)
    local jobOrganisation = state and state.jobOrganisation

    if isMechanicsTimedAction(queue.current, jobOrganisation) then
        return true
    end

    if queue.queue then
        for _, action in ipairs(queue.queue) do
            if isMechanicsTimedAction(action, jobOrganisation) then
                return true
            end
        end
    end

    return false
end

--diagnostic only: dumps the action types currently sitting in playerObj's timed action queue
function AutoMechanics.dumpQueueTypes(playerObj)
    if not ISTimedActionQueue or not playerObj then return "n/a" end

    local queue = nil
    if ISTimedActionQueue.queues then
        queue = ISTimedActionQueue.queues[playerObj]
    end
    if not queue and ISTimedActionQueue.getTimedActionQueue then
        queue = ISTimedActionQueue.getTimedActionQueue(playerObj)
    end
    if not queue then return "no-queue" end

    local parts = {}
    if queue.current then
        table.insert(parts, "current=" .. tostring(queue.current.Type or queue.current.type or "?"))
    end
    if queue.queue then
        for i = 1, #queue.queue do
            local action = queue.queue[i]
            table.insert(parts, "queued[" .. i .. "]=" .. tostring(action.Type or action.type or "?"))
        end
    end

    if #parts == 0 then return "empty" end
    return table.concat(parts, ", ")
end

function AutoMechanics.getVehicleResumeKey(vehicle)
    if not vehicle then return nil end

    local ok, value = pcall(function()
        return vehicle:getMechanicalID()
    end)

    if ok and value ~= nil then
        return "mechanical:" .. tostring(value)
    end

    ok, value = pcall(function()
        return vehicle:getId()
    end)

    if ok and value ~= nil then
        return "id:" .. tostring(value)
    end

    return tostring(vehicle)
end

function AutoMechanics.getResumeJob(vehicle)
    local key = AutoMechanics.getVehicleResumeKey(vehicle)
    if not key then return nil end

    return AutoMechanics.pausedJobByVehicleKey[key]
end

function AutoMechanics.clearResumeJob(vehicle)
    local key = AutoMechanics.getVehicleResumeKey(vehicle)
    if not key then return end

    AutoMechanics.pausedJobByVehicleKey[key] = nil
end

function AutoMechanics.saveResumeJob(player, reason)
    local state = AutoMechanics.peekState(player)
    local jobOrganisation = state and state.jobOrganisation
    if not jobOrganisation then return end
    if not jobOrganisation.vehicle then return end
    if not hasResumeWorthyProgress(jobOrganisation) then return end

    local key = AutoMechanics.getVehicleResumeKey(jobOrganisation.vehicle)
    if not key then return end

    AutoMechanics.pausedJobByVehicleKey[key] = {
        uninstallOnly = state.uninstallOnly == true,

        jobListAvailable = copyArray(jobOrganisation.jobListAvailable),
        jobListMaybe = copyArray(jobOrganisation.jobListMaybe),
        jobListDone = copyArray(jobOrganisation.jobListDone),
        jobListUninstalled = copyArray(jobOrganisation.jobListUninstalled),

        jobPriorityUninstall = jobOrganisation.jobPriorityUninstall,
        jobPriorityInstall = jobOrganisation.jobPriorityInstall,
        currentArea = jobOrganisation.currentArea,
        pendingTimeSpeed = jobOrganisation.pendingTimeSpeed,

        pendingJob = jobOrganisation.pendingJob,
        pendingPartIndex = getVehiclePartIndex(jobOrganisation.vehicle, jobOrganisation.pendingPart),

        reason = reason or "unknown",
    }

    if AutoMechanics.getVerbose() then
        print("AutoMechanics saved resume job for vehicle " .. tostring(key) .. " reason=" .. tostring(reason))
    end
end

function AutoMechanics.requestQueueWatchdog(player, reason, delayTicks)
    local state = AutoMechanics.peekState(player)
    if not state or not state.started then return end

    AutoMechanics.saveResumeJob(player, reason)

    state.queueWatchdog.reason = reason or "watchdog"
    state.queueWatchdog.ticks = tonumber(delayTicks) or 3

    if not AutoMechanics.watchdogRunning then
        AutoMechanics.watchdogRunning = true
        Events.OnTick.Add(AutoMechanics.OnQueueWatchdog)
    end
end

function AutoMechanics.scheduleNextJob(player, waitTicks)
    local state = AutoMechanics.getState(player)
    state.DelayTimer = waitTicks or AutoMechanics.getWaitCycle()
    state.queueContinueScheduled = true

    if not AutoMechanics.onTickRunning then
        AutoMechanics.onTickRunning = true
        Events.OnTick.Add(AutoMechanics.OnTick)
    end
end

function AutoMechanics.resumeMechanicsTraining(player, vehicle)
    local savedJob = AutoMechanics.getResumeJob(vehicle)
    if not savedJob then return false end

    local state = AutoMechanics.getState(player)
    state.queueContinueScheduled = false

    state.jobOrganisation = {}
    state.jobOrganisation.jobListAvailable = copyArray(savedJob.jobListAvailable)
    state.jobOrganisation.jobListMaybe = copyArray(savedJob.jobListMaybe)
    state.jobOrganisation.jobListDone = copyArray(savedJob.jobListDone)
    state.jobOrganisation.jobListUninstalled = copyArray(savedJob.jobListUninstalled)

    state.jobOrganisation.player = player
    state.jobOrganisation.vehicle = vehicle
    state.jobOrganisation.pendingJob = nil
    state.jobOrganisation.pendingPart = nil
    state.jobOrganisation.pendingTimeSpeed = tonumber(savedJob.pendingTimeSpeed) or getGameTime():getTrueMultiplier() or 1
    state.jobOrganisation.jobPriorityUninstall = savedJob.jobPriorityUninstall
    state.jobOrganisation.jobPriorityInstall = savedJob.jobPriorityInstall
    -- Deliberately not savedJob.currentArea: the player may have walked away from the
    -- vehicle since the job was paused, so the "same area, skip the walk" optimisation
    -- in doPendingJob must not assume they're still standing where they left off. Leaving
    -- this nil forces the next step to go through a real ISPathFindAction:pathToVehicleArea,
    -- which is a no-op if the player happens to already be there.
    state.jobOrganisation.currentArea = nil

    state.uninstallOnly = savedJob.uninstallOnly == true
    state.started = true

    AutoMechanics.clearResumeJob(vehicle)

    if AutoMechanics.getVerbose() then
        print("AutoMechanics resumed saved mechanics job. Last reason=" .. tostring(savedJob.reason))
    end

    return true
end

function AutoMechanics.setJobTimeSpeed(player, multiplier)
    local state = AutoMechanics.peekState(player)
    if not state or not state.jobOrganisation then return end

    multiplier = tonumber(multiplier) or 1
    state.jobOrganisation.pendingTimeSpeed = multiplier
end

function AutoMechanics.captureJobTimeSpeed(player)
    local state = AutoMechanics.peekState(player)
    if not state or not state.jobOrganisation then return end

    local multiplier = getGameTime():getTrueMultiplier()
    if multiplier and multiplier > 1 then
        AutoMechanics.setJobTimeSpeed(player, multiplier)
    end
end

function AutoMechanics.restoreJobTimeSpeed(player)
    if isClient() then return end -- Vanilla does not allow local time-speed control on MP clients.
    local state = AutoMechanics.peekState(player)
    if not state or not state.jobOrganisation then return end
    if getGameSpeed() == 0 then return end

    local multiplier = tonumber(state.jobOrganisation.pendingTimeSpeed) or 1
    if multiplier <= 1 then return end

    if getGameTime():getTrueMultiplier() ~= multiplier then
        setGameSpeed(AutoMechanics.gameSpeedMultiplierToGameSpeed(multiplier))
        getGameTime():setMultiplier(multiplier)
    end
end

function AutoMechanics.StopMechanicsTrain(player, forcePause, discardResume, sourceTag)
    local state = AutoMechanics.peekState(player)
    if state then
        state.queueContinueScheduled = false
    end

    if discardResume ~= true then
        AutoMechanics.saveResumeJob(player, sourceTag or "stopped")
    end

    -- A Train Mechanics/Uninstall All session that just ended may have earned fresh XP
    -- cooldowns server-side; re-request them now (same throttle as the menu-open request in
    -- AutoMechanics_XpCooldownSync.lua) so the cache is current for the next menu open,
    -- without the player having to open/close the menu an extra time to trigger it.
    local jobOrganisation = state and state.jobOrganisation
    if jobOrganisation and jobOrganisation.vehicle then
        AutoMechanics.requestXpCooldownInfo(player, jobOrganisation.vehicle,
            jobOrganisation.jobListAvailable, jobOrganisation.jobListMaybe)
    end

    -- Game speed is one shared, game-wide clock: don't reset/freeze it out from under
    -- another local player who still has a job running.
    local othersActive = anyOtherJobActive(player)

    AutoMechanics.jobs[player] = nil

    -- Match vanilla 42.20: MP clients never change local game speed.
    if not othersActive and not isClient() then
        local freeze = forcePause == true or AutoMechanics.getEndPause()
        if freeze then
            setGameSpeed(0)
        else
            setGameSpeed(1)
        end
        getGameTime():setMultiplier(1)
    end

    if AutoMechanics.getVerbose() then
        print("AutoMechanics.StopMechanicsTrain source=" .. tostring(sourceTag or "unknown")
            .. " queue=[" .. AutoMechanics.dumpQueueTypes(player) .. "]")
    end
end

--this allows to continue until success (with a delay). Iterates every player with an
--active "until success" retry so several local players can each have one in flight.
AutoMechanics.OnTickUntilSuccess = function()
    for player, state in pairs(AutoMechanics.jobs) do
        local untilSuccess = state.untilSuccess
        if untilSuccess and untilSuccess.part then
            untilSuccess.delayTimer = (untilSuccess.delayTimer or 0) - 1

            if untilSuccess.delayTimer <= 0 then
                local shouldStop = false
                local part = untilSuccess.part

                if untilSuccess.isInstall then
                    local item = untilSuccess.item
                    if item and not item:isBroken() then
                        local keyvalues = part:getTable("install") or part:getTable("uninstall")
                        local time = keyvalues and tonumber(keyvalues.time) or 50
                        ISTimedActionQueue.add(ISInstallVehiclePart:new(player, part, item, time))
                    else
                        shouldStop = true
                    end
                else
                    local keyvalues = part:getTable("uninstall")
                    if keyvalues then
                        local time = tonumber(keyvalues.time) or 50
                        ISTimedActionQueue.add(ISUninstallVehiclePart:new(player, part, time))
                    else
                        shouldStop = true
                    end
                end

                if shouldStop then
                    untilSuccess.timeSpeed = 1
                    untilSuccess.part = nil
                    untilSuccess.item = nil
                    -- Vanilla does not allow local time-speed control on MP clients.
                    if not isClient() and not anyOtherJobActive(player) then
                        setGameSpeed(1)
                        getGameTime():setMultiplier(1)
                    end
                elseif not isClient() and untilSuccess.timeSpeed and untilSuccess.timeSpeed > getGameTime():getTrueMultiplier() then
                    setGameSpeed(AutoMechanics.gameSpeedMultiplierToGameSpeed(untilSuccess.timeSpeed))
                    getGameTime():setMultiplier(untilSuccess.timeSpeed)
                end
            end
        end
    end

    local anyPending = false
    for _, state in pairs(AutoMechanics.jobs) do
        if state.untilSuccess and state.untilSuccess.part then
            anyPending = true
            break
        end
    end

    if not anyPending then
        Events.OnTick.Remove(AutoMechanics.OnTickUntilSuccess)
        AutoMechanics.untilSuccessRunning = false
    end
end

--Watches every player's timed-action queue while their bulk job has a pending mechanic
--action, in case the vanilla action disappears from the queue without ever reporting a
--normal success/failure result (see AutoMechanics_RIS*VehiclePart.lua stop() hooks).
AutoMechanics.OnQueueWatchdog = function()
    for player, state in pairs(AutoMechanics.jobs) do
        local jobOrganisation = state.jobOrganisation
        if state.started and jobOrganisation and jobOrganisation.pendingJob and jobOrganisation.pendingPart then
            state.queueWatchdog.ticks = (state.queueWatchdog.ticks or 0) - 1

            if state.queueWatchdog.ticks <= 0 then
                -- If a mechanics action is still in the timed-action queue, wait a little longer.
                if AutoMechanics.isMechanicsActionQueued(player) then
                    state.queueWatchdog.ticks = 3
                else
                    -- The action disappeared without a normal mechanic result.
                    -- Save the state and stop cleanly, so the Continue option becomes reliable.
                    AutoMechanics.StopMechanicsTrain(player, nil, false, "watchdog:" .. tostring(state.queueWatchdog.reason or "queue_lost"))
                end
            end
        end
    end

    local anyPending = false
    for _, state in pairs(AutoMechanics.jobs) do
        local jobOrganisation = state.jobOrganisation
        if state.started and jobOrganisation and jobOrganisation.pendingJob and jobOrganisation.pendingPart then
            anyPending = true
            break
        end
    end

    if not anyPending then
        Events.OnTick.Remove(AutoMechanics.OnQueueWatchdog)
        AutoMechanics.watchdogRunning = false
    end
end

--this allows to continue the training / uninstalling job (with a delay). Iterates every
--player with a scheduled next step so several local players can each be mid-job at once.
AutoMechanics.OnTick = function()
    for player, state in pairs(AutoMechanics.jobs) do
        if state.queueContinueScheduled then
            state.DelayTimer = (state.DelayTimer or 0) - 1

            AutoMechanics.captureJobTimeSpeed(player)
            AutoMechanics.restoreJobTimeSpeed(player)

            if state.DelayTimer <= 0 then
                state.queueContinueScheduled = false

                if not state.jobOrganisation then
                    AutoMechanics.StopMechanicsTrain(player, nil, nil, "tick_no_joborg")
                else
                    AutoMechanics.dropBrokenItems(player)
                    AutoMechanics.restoreJobTimeSpeed(player)
                    AutoMechanics.doPendingJob(player, nil)
                end
            end
        end
    end

    local anyPending = false
    for _, state in pairs(AutoMechanics.jobs) do
        if state.queueContinueScheduled then
            anyPending = true
            break
        end
    end

    if not anyPending then
        Events.OnTick.Remove(AutoMechanics.OnTick)
        AutoMechanics.onTickRunning = false
    end
end
