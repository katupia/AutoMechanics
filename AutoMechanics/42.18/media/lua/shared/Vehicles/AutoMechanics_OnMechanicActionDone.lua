AutoMechanics = AutoMechanics or {}

function AutoMechanics.OnMechanicActionDone(player, success, vehicleId, partName, itemId, installing, param7)
    if AutoMechanics.getVerbose() then
        print("AutoMechanics.OnMechanicActionDone "
            .. tostring(player) .. " "
            .. tostring(success) .. " "
            .. tostring(vehicleId) .. " "
            .. tostring(partName) .. " "
            .. tostring(itemId) .. " "
            .. tostring(installing) .. " "
            .. tostring(param7))
    end

    if AutoMechanics.onAutoMechanicsTrain_started then
        local jobOrganisation = AutoMechanics.jobOrganisation

        if not jobOrganisation or jobOrganisation.player ~= player then
            return
        end

        Events.OnTick.Remove(AutoMechanics.OnQueueWatchdog)

        local vehicle = jobOrganisation.vehicle
        local waitForDropAfterAction = false

        if jobOrganisation.pendingJob and jobOrganisation.pendingPart then
            local pendingJob = jobOrganisation.pendingJob
            local part = jobOrganisation.pendingPart

            -- Build 42.20 vanilla consumes OnMechanicActionDone as
            -- (character, success). Keep legacy extra parameters optional and
            -- use the state captured when the timed action started.
            local resolvedItemId = itemId
            if resolvedItemId == nil then
                resolvedItemId = jobOrganisation.pendingItemId
            end

            local wasSuccess = success == true and (itemId == nil or itemId ~= -1)
            local shouldDropOnSuccess = jobOrganisation.pendingDropOnSuccess == true
            local waitingForInventoryDrop = false

            jobOrganisation.pendingJob = nil
            jobOrganisation.pendingPart = nil
            jobOrganisation.pendingItemId = nil
            jobOrganisation.pendingIsInstall = nil
            jobOrganisation.pendingDropOnSuccess = nil

            if pendingJob == "Install" then
                if wasSuccess then
                    AutoMechanics.setPartInstalled(part, vehicle)
                end
            elseif pendingJob == "Uninstall" then
                if wasSuccess then
                    AutoMechanics.setPartUninstalled(part, vehicle)

                    if shouldDropOnSuccess and resolvedItemId ~= nil then
                        waitingForInventoryDrop = AutoMechanics.queueInventoryDropById(player, resolvedItemId, true) == true
                    end
                end
            else
                print("ERROR AutoMechanics.OnMechanicActionDone called with invalid pendingJob " .. tostring(pendingJob))
                AutoMechanics.StopMechanicsTrain()
                return
            end

            waitForDropAfterAction = waitingForInventoryDrop
            AutoMechanics.saveResumeJob(wasSuccess and "action_done" or "action_failed")

            -- This makes the Re-try Un/Install option meaningful for Train Mechanics.
            -- Enabled  = retry failed train actions.
            -- Disabled = stop on failure and allow Continue later.
            if not wasSuccess and not AutoMechanics.doUntilSuccess() then
                if AutoMechanics.getVerbose() then
                    print("AutoMechanics stopping after failed action because Re-try Un/Install is disabled.")
                end

                AutoMechanics.StopMechanicsTrain(nil, false)
                return
            end
        else
            print("ERROR AutoMechanics.OnMechanicActionDone called while no pendingJob. " .. tostring(jobOrganisation.pendingJob or "nil"))
            AutoMechanics.StopMechanicsTrain()
            return
        end

        if AutoMechanics.OPTIONS.VerboseTimeSpeed then
            print("AutoMechanics.OnMechanicActionDone timespeed = " .. getGameTime():getTrueMultiplier())
        end

        AutoMechanics.captureJobTimeSpeed()
        AutoMechanics.restoreJobTimeSpeed()

        -- A floor transfer is a separate MP inventory transaction.  Never begin
        -- the next mechanics action until that transaction has actually completed.
        if not waitForDropAfterAction then
            AutoMechanics.scheduleNextJob(AutoMechanics.getAdaptiveWaitMs())
        end

    elseif AutoMechanics.untilSuccess.active and not AutoMechanics.onAutoMechanicsTrain_started then
        -- Ignore unrelated mechanics results. The retry state belongs to one
        -- specific player and part captured when that action started.
        if player ~= AutoMechanics.untilSuccess.player then
            return
        end

        if success == true then
            AutoMechanics.clearUntilSuccess(false)
            return
        end

        if not AutoMechanics.doUntilSuccess() then
            AutoMechanics.clearUntilSuccess(false)
            return
        end

        local part = AutoMechanics.untilSuccess.part
        if not part then
            AutoMechanics.clearUntilSuccess(true)
            return
        end

        if AutoMechanics.getVerbose() then
            print("AutoMechanics.OnMechanicActionDone, scheduling manual retry "
                .. tostring(AutoMechanics.untilSuccess.isInstall and "install" or "uninstall")
                .. " for part=" .. tostring(part))
        end

        if isClient() then
            AutoMechanics.untilSuccess.retryAtMs = getTimestampMs() + AutoMechanics.getAdaptiveWaitMs()
            AutoMechanics.untilSuccess.retryTicks = 0
        else
            AutoMechanics.untilSuccess.retryAtMs = 0
            AutoMechanics.untilSuccess.retryTicks = AutoMechanics.getSingleplayerWaitCycles()
        end

        -- Build 42.20 normally supplies only (character, success), but keep
        -- legacy extras harmless if another environment still provides them.
        if installing ~= nil then
            AutoMechanics.untilSuccess.isInstall = installing == true
        end

        local retryItemId = itemId
        if retryItemId == nil then
            retryItemId = AutoMechanics.untilSuccess.itemId
        end

        if retryItemId ~= nil and retryItemId ~= -1 then
            AutoMechanics.untilSuccess.itemId = retryItemId
            AutoMechanics.untilSuccess.item = AutoMechanics.getInventoryItem(player, retryItemId) or AutoMechanics.untilSuccess.item
        end

        Events.OnTick.Remove(AutoMechanics.OnTickUntilSuccess)
        Events.OnTick.Add(AutoMechanics.OnTickUntilSuccess)

        if not isClient()
                and AutoMechanics.untilSuccess.timeSpeed
                and AutoMechanics.untilSuccess.timeSpeed > getGameTime():getTrueMultiplier() then
            setGameSpeed(AutoMechanics.gameSpeedMultiplierToGameSpeed(AutoMechanics.untilSuccess.timeSpeed))
            getGameTime():setMultiplier(AutoMechanics.untilSuccess.timeSpeed)
        end
    end
end


