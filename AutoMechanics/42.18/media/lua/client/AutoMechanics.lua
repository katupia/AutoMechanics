AutoMechanics = AutoMechanics or {}
AutoMechanics.OPTIONS = AutoMechanics.OPTIONS or {}

AutoMechanics.DelayTimer = AutoMechanics.DelayTimer or 0
AutoMechanics.DelayUntilMs = AutoMechanics.DelayUntilMs or 0
--AutoMechanics "until success" management
AutoMechanics.untilSuccess = AutoMechanics.untilSuccess or {}
AutoMechanics.untilSuccess.active = false
AutoMechanics.untilSuccess.timeSpeed = 1
AutoMechanics.untilSuccess.part = nil
AutoMechanics.untilSuccess.player = nil
AutoMechanics.untilSuccess.item = nil
AutoMechanics.untilSuccess.itemId = nil
AutoMechanics.untilSuccess.isInstall = nil
AutoMechanics.untilSuccess.retryAtMs = AutoMechanics.untilSuccess.retryAtMs or 0
AutoMechanics.untilSuccess.retryTicks = AutoMechanics.untilSuccess.retryTicks or 0

function AutoMechanics.clearUntilSuccess(normalizeTimeSpeed)
    Events.OnTick.Remove(AutoMechanics.OnTickUntilSuccess)

    AutoMechanics.untilSuccess.active = false
    AutoMechanics.untilSuccess.timeSpeed = 1
    AutoMechanics.untilSuccess.part = nil
    AutoMechanics.untilSuccess.player = nil
    AutoMechanics.untilSuccess.item = nil
    AutoMechanics.untilSuccess.itemId = nil
    AutoMechanics.untilSuccess.isInstall = nil
    AutoMechanics.untilSuccess.retryAtMs = 0
    AutoMechanics.untilSuccess.retryTicks = 0

    -- Vanilla does not allow local time-speed control on MP clients.
    if normalizeTimeSpeed == true and not isClient() then
        setGameSpeed(1)
        getGameTime():setMultiplier(1)
    end
end

function AutoMechanics.beginUntilSuccess(playerObj, part, item, isInstall)
    AutoMechanics.untilSuccess.active = true
    AutoMechanics.untilSuccess.timeSpeed = isClient() and 1 or (getGameTime():getTrueMultiplier() or 1)
    AutoMechanics.untilSuccess.part = part
    AutoMechanics.untilSuccess.player = playerObj
    AutoMechanics.untilSuccess.item = item
    AutoMechanics.untilSuccess.itemId = item and item:getID() or nil
    AutoMechanics.untilSuccess.isInstall = isInstall == true
end

--AutoMechanics job management
AutoMechanics.uninstallOnly = false;
AutoMechanics.onAutoMechanicsTrain_started = false;
AutoMechanics.jobOrganisation = nil
AutoMechanics.pausedJobByVehicleKey = AutoMechanics.pausedJobByVehicleKey or {}

AutoMechanics.queueContinueScheduled = AutoMechanics.queueContinueScheduled or false
AutoMechanics.queueWatchdog = AutoMechanics.queueWatchdog or {
    deadlineMs = 0,
    reason = nil,
}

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

local function isMechanicsTimedAction(action)
    if not action then return false end

    local actionType = tostring(action.Type or action.type or "")

    if actionType == "ISInstallVehiclePart" then return true end
    if actionType == "ISUninstallVehiclePart" then return true end

    local jobOrganisation = AutoMechanics.jobOrganisation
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

    if isMechanicsTimedAction(queue.current) then
        return true
    end

    if queue.queue then
        for _, action in ipairs(queue.queue) do
            if isMechanicsTimedAction(action) then
                return true
            end
        end
    end

    return false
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

function AutoMechanics.saveResumeJob(reason)
    local jobOrganisation = AutoMechanics.jobOrganisation
    if not jobOrganisation then return end
    if not jobOrganisation.vehicle then return end
    if not jobOrganisation.player then return end
    if not hasResumeWorthyProgress(jobOrganisation) then return end

    local key = AutoMechanics.getVehicleResumeKey(jobOrganisation.vehicle)
    if not key then return end

    AutoMechanics.pausedJobByVehicleKey[key] = {
        uninstallOnly = AutoMechanics.uninstallOnly == true,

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
        waitingForInventoryDropId = jobOrganisation.waitingForInventoryDropId,

        reason = reason or "unknown",
    }

    if AutoMechanics.getVerbose() then
        print("AutoMechanics saved resume job for vehicle " .. tostring(key) .. " reason=" .. tostring(reason))
    end
end

function AutoMechanics.requestQueueWatchdog(reason, delayMs)
    if not AutoMechanics.onAutoMechanicsTrain_started then return end

    AutoMechanics.saveResumeJob(reason)

    AutoMechanics.queueWatchdog.reason = reason or "watchdog"
    AutoMechanics.queueWatchdog.deadlineMs = getTimestampMs() + (tonumber(delayMs) or 50)

    Events.OnTick.Remove(AutoMechanics.OnQueueWatchdog)
    Events.OnTick.Add(AutoMechanics.OnQueueWatchdog)
end

function AutoMechanics.scheduleNextJob(waitMs)
    if isClient() then
        -- MP reconciliation must use real time because network/server latency is
        -- independent of the local simulation speed and client frame rate.
        AutoMechanics.DelayTimer = 0
        AutoMechanics.DelayUntilMs = getTimestampMs() + (tonumber(waitMs) or AutoMechanics.getAdaptiveWaitMs())
    else
        -- SP has no network reconciliation dependency.  Use the original tick
        -- pacing so local fast-forward is not throttled by a real-time sleep.
        AutoMechanics.DelayUntilMs = 0
        AutoMechanics.DelayTimer = AutoMechanics.getSingleplayerWaitCycles()
    end

    AutoMechanics.queueContinueScheduled = true

    Events.OnTick.Remove(AutoMechanics.OnTick)
    Events.OnTick.Add(AutoMechanics.OnTick)
end

function AutoMechanics.resumeMechanicsTraining(player, vehicle)
    local savedJob = AutoMechanics.getResumeJob(vehicle)
    if not savedJob then return false end

    Events.OnTick.Remove(AutoMechanics.OnTick)
    Events.OnTick.Remove(AutoMechanics.OnTickUntilSuccess)
    Events.OnTick.Remove(AutoMechanics.OnQueueWatchdog)

    AutoMechanics.queueContinueScheduled = false

    AutoMechanics.jobOrganisation = {}
    AutoMechanics.jobOrganisation.jobListAvailable = copyArray(savedJob.jobListAvailable)
    AutoMechanics.jobOrganisation.jobListMaybe = copyArray(savedJob.jobListMaybe)
    AutoMechanics.jobOrganisation.jobListDone = copyArray(savedJob.jobListDone)
    AutoMechanics.jobOrganisation.jobListUninstalled = copyArray(savedJob.jobListUninstalled)

    AutoMechanics.jobOrganisation.player = player
    AutoMechanics.jobOrganisation.vehicle = vehicle
    AutoMechanics.jobOrganisation.pendingJob = nil
    AutoMechanics.jobOrganisation.pendingPart = nil
    AutoMechanics.jobOrganisation.pendingItemId = nil
    AutoMechanics.jobOrganisation.pendingIsInstall = nil
    AutoMechanics.jobOrganisation.pendingDropOnSuccess = nil
    AutoMechanics.jobOrganisation.waitingForInventoryDropId = savedJob.waitingForInventoryDropId
    AutoMechanics.jobOrganisation.pendingTimeSpeed = tonumber(savedJob.pendingTimeSpeed) or getGameTime():getTrueMultiplier() or 1
    AutoMechanics.jobOrganisation.jobPriorityUninstall = savedJob.jobPriorityUninstall
    AutoMechanics.jobOrganisation.jobPriorityInstall = savedJob.jobPriorityInstall
    AutoMechanics.jobOrganisation.currentArea = savedJob.currentArea

    AutoMechanics.uninstallOnly = savedJob.uninstallOnly == true
    AutoMechanics.onAutoMechanicsTrain_started = true

    AutoMechanics.clearResumeJob(vehicle)

    if AutoMechanics.getVerbose() then
        print("AutoMechanics resumed saved mechanics job. Last reason=" .. tostring(savedJob.reason))
    end

    return true
end

function AutoMechanics.setJobTimeSpeed(multiplier)
    if not AutoMechanics.jobOrganisation then return end

    multiplier = tonumber(multiplier) or 1
    AutoMechanics.jobOrganisation.pendingTimeSpeed = multiplier
end

function AutoMechanics.captureJobTimeSpeed()
    if isClient() then return end
    if not AutoMechanics.jobOrganisation then return end

    local multiplier = getGameTime():getTrueMultiplier()
    if multiplier and multiplier > 1 then
        AutoMechanics.setJobTimeSpeed(multiplier)
    end
end

function AutoMechanics.restoreJobTimeSpeed()
    if isClient() then return end
    if not AutoMechanics.jobOrganisation then return end
    if getGameSpeed() == 0 then return end

    local multiplier = tonumber(AutoMechanics.jobOrganisation.pendingTimeSpeed) or 1
    if multiplier <= 1 then return end

    if getGameTime():getTrueMultiplier() ~= multiplier then
        setGameSpeed(AutoMechanics.gameSpeedMultiplierToGameSpeed(multiplier))
        getGameTime():setMultiplier(multiplier)
    end
end

function AutoMechanics.StopMechanicsTrain(forcePause, discardResume)
    Events.OnTick.Remove(AutoMechanics.OnTick)
    Events.OnTick.Remove(AutoMechanics.OnTickUntilSuccess)
    Events.OnTick.Remove(AutoMechanics.OnQueueWatchdog)

    AutoMechanics.queueContinueScheduled = false

    if discardResume ~= true then
        AutoMechanics.saveResumeJob("stopped")
    end

    local freeze = forcePause == true or AutoMechanics.getEndPause()

    AutoMechanics.uninstallOnly = false
    AutoMechanics.onAutoMechanicsTrain_started = false
    AutoMechanics.jobOrganisation = nil
    AutoMechanics.DelayTimer = 0
    AutoMechanics.DelayUntilMs = 0

    -- Match vanilla 42.20: MP clients never change local game speed.
    if not isClient() then
        if freeze then
            setGameSpeed(0)
        else
            setGameSpeed(1)
        end
        getGameTime():setMultiplier(1)
    end

    if AutoMechanics.getVerbose() then
        print("AutoMechanics.StopMechanicsTrain")
    end
end

local function sortMechanicJobListByPosition(jobList, vehicle)
    if not jobList or not vehicle then return {} end

    local orderedJobList = {}
    local added = {}
    local areaOrder = {
        "Engine",
        "TireFrontLeft", "SeatFrontLeft", "SeatMiddleLeft", "SeatRearLeft", "TireRearLeft",
        "TruckBed", "GasTank",
        "TireRearRight", "SeatRearRight", "SeatMiddleRight", "SeatFrontRight", "TireFrontRight"
    }

    for _, area in ipairs(areaOrder) do
        for _, partIndex in ipairs(jobList) do
            if not added[partIndex] then
                local part = vehicle:getPartByIndex(partIndex)
                if part and part:getArea() == area then
                    table.insert(orderedJobList, partIndex)
                    added[partIndex] = true
                end
            end
        end
    end

    -- Keep modded or unexpected vehicle parts instead of losing them.
    for _, partIndex in ipairs(jobList) do
        if not added[partIndex] then
            table.insert(orderedJobList, partIndex)
            added[partIndex] = true

            if AutoMechanics.getVerbose() then
                local part = vehicle:getPartByIndex(partIndex)
                print("AutoMechanics unexpected vehicle area kept: " .. tostring(part and part:getArea() or "nil"))
            end
        end
    end

    return orderedJobList
end

function startAutoMechanicsTraining(player,vehicle)
    local jobListAvailable = {}
    local jobListMaybe = {}
    local iterJobAvailable = 0
    local iterJobMaybe = 0
    for i=0,vehicle:getPartCount()-1 do
        local part = vehicle:getPartByIndex(i)
        local jobAvailability = AutoMechanics.getPartValidForTrainingState(player, part)
        if jobAvailability == 2 then
            iterJobAvailable = iterJobAvailable + 1--remember iterJobs is lua index
            jobListAvailable[iterJobAvailable] = i--remember i is java index
            if AutoMechanics.getVerbose() then print ("startAutoMechanicsTraining Job available "..iterJobAvailable.." on partId "..i.." "..tostring(part)); end
        elseif jobAvailability == 1 then
            iterJobMaybe = iterJobMaybe + 1--remember iterJobs is lua index
            jobListMaybe[iterJobMaybe] = i--remember i is java index
            if AutoMechanics.getVerbose() then print ("startAutoMechanicsTraining Job maybe "..iterJobMaybe.." on partId "..i.." "..tostring(part)); end
        else
            if AutoMechanics.getVerbose() then print ("startAutoMechanicsTraining Job impossible on partId "..i.." "..tostring(part)); end
        end
    end
    
    jobListAvailable = sortMechanicJobListByPosition(jobListAvailable,vehicle)
    
    AutoMechanics.jobOrganisation = {}
    AutoMechanics.jobOrganisation.jobListAvailable = jobListAvailable--ok for main job list
    AutoMechanics.jobOrganisation.jobListMaybe = jobListMaybe--look for job dependency ? or maybe just reparse that table after each uninstall.
    AutoMechanics.jobOrganisation.jobListDone = {}--I prefer [keeping track of jobs done and wasting time parsing] to [managing lua table removing]
    AutoMechanics.jobOrganisation.jobListUninstalled = {}--I prefer [keeping track of jobs done and wasting time parsing] to [managing lua table removing]
    AutoMechanics.jobOrganisation.player = player
    AutoMechanics.jobOrganisation.vehicle = vehicle
    AutoMechanics.jobOrganisation.pendingJob = nil
    AutoMechanics.jobOrganisation.pendingPart = nil
    AutoMechanics.jobOrganisation.pendingItemId = nil
    AutoMechanics.jobOrganisation.pendingIsInstall = nil
    AutoMechanics.jobOrganisation.pendingDropOnSuccess = nil
    AutoMechanics.jobOrganisation.waitingForInventoryDropId = nil
    AutoMechanics.jobOrganisation.pendingTimeSpeed = isClient() and 1 or (getGameTime():getTrueMultiplier() or 1)
    AutoMechanics.jobOrganisation.jobPriorityUninstall = nil
    AutoMechanics.jobOrganisation.jobPriorityInstall = nil
    AutoMechanics.jobOrganisation.currentArea = nil
    
    AutoMechanics.onAutoMechanicsTrain_started = true;
end
function AutoMechanics.isAutoMechanicsTrain_started()
    return AutoMechanics.onAutoMechanicsTrain_started
end
function AutoMechanics.getVehicle()
    return AutoMechanics.jobOrganisation and AutoMechanics.jobOrganisation.vehicle or nil
end

function AutoMechanics.setPartUninstalled(uninstalledpart,vehicle)
    local partFound = false;
    for i=0,vehicle:getPartCount()-1 do
        local part = vehicle:getPartByIndex(i)
        if part == uninstalledpart then
            partFound = true;
            local wasJob = false
            if AutoMechanics.jobOrganisation.jobPriorityUninstall ~= nil and AutoMechanics.jobOrganisation.jobPriorityUninstall == i then
                AutoMechanics.jobOrganisation.jobPriorityUninstall = nil;
                AutoMechanics.jobOrganisation.jobPriorityInstall = i;
                wasJob = true;
            else
                for luaIt,partIt in ipairs(AutoMechanics.jobOrganisation.jobListAvailable) do
                    if partIt == i then
                        wasJob = true;
                        if AutoMechanics.getVerbose() then print("AutoMechanics.setPartUninstalled job "..luaIt.." done, part "..i.." uninstalled."); end
                        table.insert(AutoMechanics.jobOrganisation.jobListUninstalled,i);
                        break;
                    end
                end
            end
            if not wasJob then--handle the error
                print ("ERROR AutoMechanics.setPartUninstalled job not found for part "..i);
            end
            break;
        end
    end
    if not partFound then--handle the error
        print ("ERROR AutoMechanics.setPartUninstalled part not found for "..tostring(uninstalledpart or "nil"));
    end
end

function AutoMechanics.setPartInstalled(installedpart,vehicle)
    local partFound = false;
    for i=0,vehicle:getPartCount()-1 do
        local part = vehicle:getPartByIndex(i)
        if part == installedpart then
            partFound = true;
            local wasJob = false
            if AutoMechanics.jobOrganisation.jobPriorityInstall ~= nil and AutoMechanics.jobOrganisation.jobPriorityInstall == i then
                AutoMechanics.jobOrganisation.jobPriorityInstall = nil;
                wasJob = true;
            else
                for luaIt,partIt in ipairs(AutoMechanics.jobOrganisation.jobListUninstalled) do
                    if partIt == i then
                        wasJob = true;
                        if AutoMechanics.getVerbose() then print("AutoMechanics.setPartInstalled job "..luaIt.." done, part "..i.." installed."); end
                        table.insert(AutoMechanics.jobOrganisation.jobListDone,i);
                        break;
                    end
                end
            end
            if not wasJob then--handle the error
                print ("ERROR AutoMechanics.setPartInstalled job not found for part "..i);
            end
            break;
        end
    end
    if not partFound then--handle the error
        print ("ERROR AutoMechanics.setPartInstalled part not found for "..tostring(installedpart or "nil"));
    end
end

--AutoMechanics training
function ISVehicleMechanics:onAutoMechanicsTrain(player, vehicle)
    if AutoMechanics.getVerbose() then print("ISVehicleMechanics:onAutoMechanicsTrain " .. tostring(vehicle)); end

    AutoMechanics.clearResumeJob(vehicle)

    AutoMechanics.uninstallOnly = false
    startAutoMechanicsTraining(player, vehicle)
    AutoMechanics.doPendingJob(player, vehicle)
end

--AutoMechanics uninstall all
function ISVehicleMechanics:onAutoMechanicsUninstallAll(player, vehicle)
    if AutoMechanics.getVerbose() then print("ISVehicleMechanics:onAutoMechanicsUninstallAll " .. tostring(vehicle)); end

    AutoMechanics.clearResumeJob(vehicle)

    AutoMechanics.uninstallOnly = true
    startAutoMechanicsTraining(player, vehicle)
    AutoMechanics.doPendingJob(player, vehicle)
end

function ISVehicleMechanics:onAutoMechanicsResume(player, vehicle)
    if AutoMechanics.getVerbose() then print("ISVehicleMechanics:onAutoMechanicsResume " .. tostring(vehicle)); end

    if AutoMechanics.resumeMechanicsTraining(player, vehicle) then
        local waitingItemId = AutoMechanics.jobOrganisation and AutoMechanics.jobOrganisation.waitingForInventoryDropId
        if waitingItemId ~= nil then
            AutoMechanics.queueInventoryDropById(player, waitingItemId, true)
        else
            AutoMechanics.doPendingJob(player, vehicle)
        end
        return
    end

    AutoMechanics.uninstallOnly = false
    startAutoMechanicsTraining(player, vehicle)
    AutoMechanics.doPendingJob(player, vehicle)
end

local function callVehiclePartMenuWithPathSuppression(sameArea, callback, ...)
    local originalPathToVehicleArea = ISPathFindAction.pathToVehicleArea
    if sameArea then
        ISPathFindAction.pathToVehicleArea = ISPathFindAction.pathToVehicleArea_inactive
    end

    local ok, err = pcall(callback, ...)

    -- Always restore the vanilla/global function, including when another mod throws.
    if sameArea then
        ISPathFindAction.pathToVehicleArea = originalPathToVehicleArea
    end

    if not ok then
        error(err)
    end
end

function AutoMechanics.doPendingJob(player,vehicle)
    local jobOrganisation = AutoMechanics.jobOrganisation;
    if not jobOrganisation then
        print ("ERROR AutoMechanics.doPendingJob with job organisation.");
        return
    end
    
    if not player then player = AutoMechanics.jobOrganisation.player end
    if not vehicle then vehicle = AutoMechanics.jobOrganisation.vehicle end
    
    --uninstall first job available
    local invalidPartId = vehicle:getPartCount();
    local partIdToDo = invalidPartId;
    local doInstall = false;
    
    if AutoMechanics.jobOrganisation.jobPriorityUninstall ~= nil then
        partIdToDo = AutoMechanics.jobOrganisation.jobPriorityUninstall;
        if AutoMechanics.getVerbose() then print ("AutoMechanics.doPendingJob Uninstall Priority part "..partIdToDo);end
    elseif AutoMechanics.jobOrganisation.jobPriorityInstall ~= nil then
        partIdToDo = AutoMechanics.jobOrganisation.jobPriorityInstall;
        if AutoMechanics.getVerbose() then print ("AutoMechanics.doPendingJob Install Priority part "..partIdToDo);end
        doInstall = true;
    else
        for luaIt,partIt in ipairs(jobOrganisation.jobListAvailable) do
            local alreadyDone = false
            for luaItDone,partItDone in ipairs(jobOrganisation.jobListDone) do
                if partIt == partItDone then
                    alreadyDone = true;
                    break
                end
            end
            --decide if we need to install, uninstall or do a dependency search on jobListMaybe
            if alreadyDone == false then
                local alreadyUninstalled = false
                for luaItUn,partItUn in ipairs(jobOrganisation.jobListUninstalled) do
                    if partIt == partItUn then
                        alreadyUninstalled = true;
                        break
                    end
                end
                if alreadyUninstalled then--that's the time to do a dependency search
                    local maybeJobAvailable = false
                    for luaItMb,partItMb in ipairs(jobOrganisation.jobListMaybe) do
                        local part = vehicle:getPartByIndex(partItMb)
                        local jobAvailability = AutoMechanics.getPartValidForTrainingState(player, part)
                        if jobAvailability == 2 then
                            jobOrganisation.jobListMaybe[luaItMb] = invalidPartId;
                            jobOrganisation.jobPriorityUninstall = partItMb;
                            maybeJobAvailable = true
                            partIt = partItMb--start doing it now in priority
                            if AutoMechanics.getVerbose() then print ("AutoMechanics.doPendingJob Activate and Uninstall maybe part "..partIt.." "..tostring(part and part:getId() or nil));end
                            break
                        end
                    end
                    if not maybeJobAvailable then
                        if AutoMechanics.getVerbose() then
                            local part = vehicle:getPartByIndex(partIt)
                            print ("AutoMechanics.doPendingJob Install part "..partIt.." "..tostring(part and part:getId() or nil));
                        end
                        doInstall = true;--for now we just do install
                    end
                else
                    if AutoMechanics.getVerbose() then
                        local part = vehicle:getPartByIndex(partIt)
                        print ("AutoMechanics.doPendingJob Uninstall part "..partIt.." "..tostring(part and part:getId() or nil));
                    end
                end
                
                partIdToDo = partIt;
                break;
            end
        end
    end
    
    if partIdToDo == invalidPartId then --job is done
        if AutoMechanics.getVerbose() then print ("AutoMechanics.doPendingJob job's done"); end
        AutoMechanics.clearResumeJob(vehicle)
        AutoMechanics.StopMechanicsTrain(nil, true)
        return
    end
    
    local part = vehicle:getPartByIndex(partIdToDo);
    if not part then --Bug
        print ("ERROR AutoMechanics.doPendingJob job's bugged invalid part id "..partIdToDo);
        AutoMechanics.StopMechanicsTrain()
        return
    end
    
    if doInstall then
        local item = AutoMechanics.getAnyItemOnPlayerThatMatchesThatPart(player, part);
        local isInstallStillPossible = part:getVehicle():canInstallPart(player, part);--it was possible at start but it can have changed. e.g. for a wheel if we broke suspension
        if not AutoMechanics.uninstallOnly and item and isInstallStillPossible then
            
            --avoid useless movements when area has not changed
            local targetArea = part:getArea();
            local sameArea = targetArea == AutoMechanics.jobOrganisation.currentArea;--compare previous and target
            AutoMechanics.jobOrganisation.currentArea = targetArea;--save area for next action
            if AutoMechanics.getVerbose() then print ("AutoMechanics.doPendingJob Install part it "..partIdToDo.." "..tostring(part and part:getId() or nil).." on area "..tostring(targetArea)..tostring(sameArea and " unchanged" or " changed") );end

            callVehiclePartMenuWithPathSuppression(sameArea, ISVehiclePartMenu.onInstallPart, player, part, item)--asynchronous job start vanilla way
            
        else
            if AutoMechanics.getVerbose() and not isInstallStillPossible then print ("AutoMechanics.doPendingJob job Install not possible, missing access to the part for it "..partIdToDo.." "..tostring(part and part:getId() or nil)); end
            if AutoMechanics.getVerbose() and isInstallStillPossible and not AutoMechanics.uninstallOnly then print ("AutoMechanics.doPendingJob job Install not possible, missing valid item for part it "..partIdToDo.." "..tostring(part and part:getId() or nil)); end
            if AutoMechanics.getVerbose() and AutoMechanics.uninstallOnly then print ("AutoMechanics.doPendingJob job not reinstalling as requested by Deadly_Shadow "..partIdToDo.." "..tostring(part and part:getId() or nil)); end
            
            -- Do not drop an arbitrary matching spare here. Broken/uninstall-all
            -- parts are already handled by the ID-tracked post-uninstall transfer.
            AutoMechanics.setPartInstalled(part,vehicle);--only uninstall or we probably just removed a broken item set jobs done for this part
            
            AutoMechanics.doPendingJob(player,vehicle)--go to next part
        end
    else
        if AutoMechanics.getVerbose() then print ("AutoMechanics.doPendingJob Uninstall part it "..partIdToDo.." "..tostring(part and part:getId() or nil));end
        
        --avoid useless movements when area has not changed
        local targetArea = part:getArea();
        local sameArea = targetArea == AutoMechanics.jobOrganisation.currentArea;--compare previous and target
        AutoMechanics.jobOrganisation.currentArea = targetArea;--save area for next action
        callVehiclePartMenuWithPathSuppression(sameArea, ISVehiclePartMenu.onUninstallPart, player, part)--asynchronous job start vanilla way
    end
    
    if AutoMechanics.OPTIONS.VerboseTimeSpeed then print ("AutoMechanics.doPendingJob timespeed = "..getGameTime():getTrueMultiplier()) end
end

--this allows to continue until success (with a delay)
AutoMechanics.OnTickUntilSuccess = function()
    if not AutoMechanics.untilSuccess.active then
        Events.OnTick.Remove(AutoMechanics.OnTickUntilSuccess)
        return
    end

    if isClient() then
        if getTimestampMs() < (AutoMechanics.untilSuccess.retryAtMs or 0) then return end
    else
        AutoMechanics.untilSuccess.retryTicks = (AutoMechanics.untilSuccess.retryTicks or 0) - 1
        if AutoMechanics.untilSuccess.retryTicks > 0 then return end
    end

    Events.OnTick.Remove(AutoMechanics.OnTickUntilSuccess)

    local shouldStop = false
    local playerObj = AutoMechanics.untilSuccess.player
    local part = AutoMechanics.untilSuccess.part

    if not playerObj or not part then
        shouldStop = true
    elseif AutoMechanics.untilSuccess.isInstall then
        local item = AutoMechanics.untilSuccess.item
        local itemId = AutoMechanics.untilSuccess.itemId

        -- A failed install can be reconciled to a different client InventoryItem
        -- instance in MP. Reacquire the item by ID before retrying.
        if itemId ~= nil then
            item = AutoMechanics.getInventoryItem(playerObj, itemId) or item
            AutoMechanics.untilSuccess.item = item
        end

        if item and item:getContainer() and not item:isBroken() and part:getVehicle():canInstallPart(playerObj, part) then
            local keyvalues = part:getTable("install") or part:getTable("uninstall")
            local time = keyvalues and tonumber(keyvalues.time) or 50
            ISTimedActionQueue.add(ISInstallVehiclePart:new(playerObj, part, item, time))
        else
            shouldStop = true
        end
    else
        local keyvalues = part:getTable("uninstall")
        if keyvalues and part:getInventoryItem() and part:getVehicle():canUninstallPart(playerObj, part) then
            local time = tonumber(keyvalues.time) or 50
            ISTimedActionQueue.add(ISUninstallVehiclePart:new(playerObj, part, time))
        else
            shouldStop = true
        end
    end

    if shouldStop then
        AutoMechanics.clearUntilSuccess(true)
    elseif not isClient() and AutoMechanics.untilSuccess.timeSpeed and AutoMechanics.untilSuccess.timeSpeed > getGameTime():getTrueMultiplier() then
        setGameSpeed(AutoMechanics.gameSpeedMultiplierToGameSpeed(AutoMechanics.untilSuccess.timeSpeed))
        getGameTime():setMultiplier(AutoMechanics.untilSuccess.timeSpeed)
    end
end

AutoMechanics.OnQueueWatchdog = function()
    if not AutoMechanics.onAutoMechanicsTrain_started then
        Events.OnTick.Remove(AutoMechanics.OnQueueWatchdog)
        return
    end

    local jobOrganisation = AutoMechanics.jobOrganisation
    if not jobOrganisation or not jobOrganisation.player then
        Events.OnTick.Remove(AutoMechanics.OnQueueWatchdog)
        return
    end

    if getTimestampMs() < (AutoMechanics.queueWatchdog.deadlineMs or 0) then
        return
    end

    -- If vanilla already reported the action result, pendingJob is cleared.
    -- In that case the normal AutoMechanics.OnTick continuation will handle the next step.
    if not jobOrganisation.pendingJob or not jobOrganisation.pendingPart then
        Events.OnTick.Remove(AutoMechanics.OnQueueWatchdog)
        return
    end

    -- If a mechanics action is still in the timed-action queue, wait a little longer.
    if AutoMechanics.isMechanicsActionQueued(jobOrganisation.player) then
        AutoMechanics.queueWatchdog.deadlineMs = getTimestampMs() + 50
        return
    end

    -- The action disappeared without a normal mechanic result.
    -- Save the state and stop cleanly, so the Continue option becomes reliable.
    AutoMechanics.saveResumeJob(AutoMechanics.queueWatchdog.reason or "queue_lost")
    AutoMechanics.StopMechanicsTrain(nil, false)
end

--this allows to continue the training / uninstalling job (with a delay)
AutoMechanics.OnTick = function()
    AutoMechanics.captureJobTimeSpeed()
    AutoMechanics.restoreJobTimeSpeed()

    if isClient() then
        if getTimestampMs() < (AutoMechanics.DelayUntilMs or 0) then return end
    else
        AutoMechanics.DelayTimer = (AutoMechanics.DelayTimer or 0) - 1
        if AutoMechanics.DelayTimer > 0 then return end
    end

    Events.OnTick.Remove(AutoMechanics.OnTick)
    AutoMechanics.queueContinueScheduled = false

    if not AutoMechanics.jobOrganisation then
        AutoMechanics.StopMechanicsTrain()
        return
    end

    AutoMechanics.restoreJobTimeSpeed()
    AutoMechanics.doPendingJob(nil, nil)
end

local keyEscape = Keyboard.KEY_ESCAPE
function AutoMechanics.OnKeyStartPressed(key)
    if key == keyEscape and AutoMechanics.onAutoMechanicsTrain_started then
        AutoMechanics.StopMechanicsTrain()
        return
    end

    if not AutoMechanics.onAutoMechanicsTrain_started then return end
    if not AutoMechanics.jobOrganisation then return end
    if isClient() then return end

    if getCore():isKey("Normal Speed", key) then
        AutoMechanics.setJobTimeSpeed(1)
    elseif getCore():isKey("Fast Forward x1", key) then
        AutoMechanics.setJobTimeSpeed(5)
    elseif getCore():isKey("Fast Forward x2", key) then
        AutoMechanics.setJobTimeSpeed(20)
    elseif getCore():isKey("Fast Forward x3", key) then
        AutoMechanics.setJobTimeSpeed(40)
    end
end

