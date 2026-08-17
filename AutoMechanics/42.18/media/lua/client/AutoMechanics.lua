AutoMechanics = AutoMechanics or {}
AutoMechanics.OPTIONS = AutoMechanics.OPTIONS or {}

--This file only decides *which vehicle part to work on next* and drives the vanilla
--install/uninstall menu actions for it. Per-player state storage, pause/resume, game-speed
--handling and the OnTick/watchdog/until-success loops live in AutoMechanics_JobState.lua.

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

--Walks to the part's area if needed (skipping the walk when we're already there from the
--previous step) then runs the vanilla install/uninstall menu action. A pcall guards the
--vanilla call so an error there can't leave ISPathFindAction.pathToVehicleArea permanently
--patched to a no-op for every mod and vanilla caller.
local function walkToAreaThenRunVanilla(jobOrganisation, part, label, partIdToDo, vanillaFn, ...)
    local targetArea = part:getArea()
    local sameArea = targetArea == jobOrganisation.currentArea
    jobOrganisation.currentArea = targetArea

    if AutoMechanics.getVerbose() then
        print("AutoMechanics.doPendingJob " .. label .. " part it " .. partIdToDo .. " " .. tostring(part:getId() or nil)
            .. " on area " .. tostring(targetArea) .. (sameArea and " unchanged" or " changed"))
    end

    local vanilla_pathToVehicleArea = ISPathFindAction.pathToVehicleArea
    if sameArea then ISPathFindAction.pathToVehicleArea = ISPathFindAction.pathToVehicleArea_inactive end --hook to inhibit useless movement

    local ok, err = pcall(vanillaFn, ...)--asynchronous job start vanilla way

    if sameArea then ISPathFindAction.pathToVehicleArea = vanilla_pathToVehicleArea end --unhook, even if the vanilla call errored

    if not ok then error(err) end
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

    local state = AutoMechanics.getState(player)
    state.jobOrganisation = {}
    state.jobOrganisation.jobListAvailable = jobListAvailable--ok for main job list
    state.jobOrganisation.jobListMaybe = jobListMaybe--look for job dependency ? or maybe just reparse that table after each uninstall.
    state.jobOrganisation.jobListDone = {}--I prefer [keeping track of jobs done and wasting time parsing] to [managing lua table removing]
    state.jobOrganisation.jobListUninstalled = {}--I prefer [keeping track of jobs done and wasting time parsing] to [managing lua table removing]
    state.jobOrganisation.player = player
    state.jobOrganisation.vehicle = vehicle
    state.jobOrganisation.pendingJob = nil
    state.jobOrganisation.pendingPart = nil
    state.jobOrganisation.pendingTimeSpeed = getGameTime():getTrueMultiplier() or 1
    state.jobOrganisation.jobPriorityUninstall = nil
    state.jobOrganisation.jobPriorityInstall = nil
    state.jobOrganisation.currentArea = nil

    state.started = true;
end
function AutoMechanics.isAutoMechanicsTrain_started(player)
    local state = AutoMechanics.peekState(player)
    return state ~= nil and state.started == true
end
function AutoMechanics.getVehicle(player)
    local state = AutoMechanics.peekState(player)
    return state and state.jobOrganisation and state.jobOrganisation.vehicle or nil
end

function AutoMechanics.setPartUninstalled(player, uninstalledpart,vehicle)
    local state = AutoMechanics.peekState(player)
    local jobOrganisation = state and state.jobOrganisation
    if not jobOrganisation then return end

    local partFound = false;
    for i=0,vehicle:getPartCount()-1 do
        local part = vehicle:getPartByIndex(i)
        if part == uninstalledpart then
            partFound = true;
            local wasJob = false
            if jobOrganisation.jobPriorityUninstall ~= nil and jobOrganisation.jobPriorityUninstall == i then
                jobOrganisation.jobPriorityUninstall = nil;
                jobOrganisation.jobPriorityInstall = i;
                wasJob = true;
            else
                for luaIt,partIt in ipairs(jobOrganisation.jobListAvailable) do
                    if partIt == i then
                        wasJob = true;
                        if AutoMechanics.getVerbose() then print("AutoMechanics.setPartUninstalled job "..luaIt.." done, part "..i.." uninstalled."); end
                        table.insert(jobOrganisation.jobListUninstalled,i);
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

function AutoMechanics.setPartInstalled(player, installedpart,vehicle)
    local state = AutoMechanics.peekState(player)
    local jobOrganisation = state and state.jobOrganisation
    if not jobOrganisation then return end

    local partFound = false;
    for i=0,vehicle:getPartCount()-1 do
        local part = vehicle:getPartByIndex(i)
        if part == installedpart then
            partFound = true;
            local wasJob = false
            if jobOrganisation.jobPriorityInstall ~= nil and jobOrganisation.jobPriorityInstall == i then
                jobOrganisation.jobPriorityInstall = nil;
                wasJob = true;
            else
                for luaIt,partIt in ipairs(jobOrganisation.jobListUninstalled) do
                    if partIt == i then
                        wasJob = true;
                        if AutoMechanics.getVerbose() then print("AutoMechanics.setPartInstalled job "..luaIt.." done, part "..i.." installed."); end
                        table.insert(jobOrganisation.jobListDone,i);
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

function AutoMechanics.doPendingJob(player,vehicle)
    if not player then
        print ("ERROR AutoMechanics.doPendingJob called without a player.");
        return
    end

    local state = AutoMechanics.peekState(player)
    local jobOrganisation = state and state.jobOrganisation
    if not jobOrganisation then
        print ("ERROR AutoMechanics.doPendingJob with job organisation.");
        return
    end

    if not vehicle then vehicle = jobOrganisation.vehicle end

    --uninstall first job available
    local invalidPartId = vehicle:getPartCount();
    local partIdToDo = invalidPartId;
    local doInstall = false;

    if jobOrganisation.jobPriorityUninstall ~= nil then
        partIdToDo = jobOrganisation.jobPriorityUninstall;
        if AutoMechanics.getVerbose() then print ("AutoMechanics.doPendingJob Uninstall Priority part "..partIdToDo);end
    elseif jobOrganisation.jobPriorityInstall ~= nil then
        partIdToDo = jobOrganisation.jobPriorityInstall;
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
        AutoMechanics.StopMechanicsTrain(player, nil, true, "job_done")
        return
    end

    local part = vehicle:getPartByIndex(partIdToDo);
    if not part then --Bug
        print ("ERROR AutoMechanics.doPendingJob job's bugged invalid part id "..partIdToDo);
        AutoMechanics.StopMechanicsTrain(player, nil, nil, "bugged_invalid_part_id")
        return
    end

    if doInstall then
        local item = AutoMechanics.getAnyItemOnPlayerThatMatchesThatPart(player, part);
        local isInstallStillPossible = part:getVehicle():canInstallPart(player, part);--it was possible at start but it can have changed. e.g. for a wheel if we broke suspension
        if not state.uninstallOnly and item and isInstallStillPossible then
            walkToAreaThenRunVanilla(jobOrganisation, part, "Install", partIdToDo, ISVehiclePartMenu.onInstallPart, player, part, item)
        else
            if AutoMechanics.getVerbose() and not isInstallStillPossible then print ("AutoMechanics.doPendingJob job Install not possible, missing access to the part for it "..partIdToDo.." "..tostring(part and part:getId() or nil)); end
            if AutoMechanics.getVerbose() and isInstallStillPossible and not state.uninstallOnly then print ("AutoMechanics.doPendingJob job Install not possible, missing valid item for part it "..partIdToDo.." "..tostring(part and part:getId() or nil)); end
            if AutoMechanics.getVerbose() and state.uninstallOnly then print ("AutoMechanics.doPendingJob job not reinstalling as requested by Deadly_Shadow "..partIdToDo.." "..tostring(part and part:getId() or nil)); end

            --auto drop
            if not isInstallStillPossible then
                AutoMechanics.dropItem(player, item);
            end

            AutoMechanics.setPartInstalled(player, part,vehicle);--only uninstall or we probably just removed a broken item set jobs done for this part

            AutoMechanics.doPendingJob(player,vehicle)--go to next part
        end
    else
        walkToAreaThenRunVanilla(jobOrganisation, part, "Uninstall", partIdToDo, ISVehiclePartMenu.onUninstallPart, player, part)
    end

    if AutoMechanics.OPTIONS.VerboseTimeSpeed then print ("AutoMechanics.doPendingJob timespeed = "..getGameTime():getTrueMultiplier()) end
end
