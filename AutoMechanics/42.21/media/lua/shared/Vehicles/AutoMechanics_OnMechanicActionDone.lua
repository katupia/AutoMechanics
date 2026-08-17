AutoMechanics = AutoMechanics or {}

-- Train Mechanics un/installs parts back-to-back without the player walking around
-- the vehicle between actions like vanilla does. For a door part, that skips the
-- per-tick engine correction that normally re-syncs the door's visual pose (open/closed
-- model) to its logical VehicleDoor:isOpen() state, leaving the door looking open even
-- though it got reinstalled closed. Force that resync ourselves right after the action.
local function resyncPartDoorVisual(vehicle, part)
    if not vehicle or not part then return end

    local ok, door = pcall(function() return part:getDoor() end)
    if not ok or not door then return end

    vehicle:playPartAnim(part, door:isOpen() and "Opened" or "Closed")
end

-- On a dedicated server, Vehicles.InstallComplete.Door/UninstallComplete.Door (server/Vehicles/Vehicles.lua)
-- runs server-side only and calls vehicle:transmitPartDoor(part) to push the (unchanged) door state back
-- to the client. That packet arrives *after* our immediate resync above, and the engine's own packet
-- handler (VehiclePartDoor.parse) never re-triggers the visual pose, so nothing re-corrects it - the
-- server round trip effectively steps on our fix. Re-apply the resync once more a bit later to cover
-- that case. Originally this was only scheduled for isClient() (true MP), on the assumption the
-- immediate resync alone was already enough in solo - but it isn't: doors have been observed
-- permanently stuck open-looking/closed-model in solo too (self.part's door state likely isn't fully
-- settled yet at the instant OnMechanicActionDone fires), so this now always runs.
AutoMechanics.pendingDoorResyncs = AutoMechanics.pendingDoorResyncs or {}

AutoMechanics.OnDoorResyncTick = function()
    local pending = AutoMechanics.pendingDoorResyncs
    local i = 1
    while i <= #pending do
        local entry = pending[i]
        entry.ticksLeft = entry.ticksLeft - 1
        if entry.ticksLeft <= 0 then
            resyncPartDoorVisual(entry.vehicle, entry.part)
            table.remove(pending, i)
        else
            i = i + 1
        end
    end

    if #pending == 0 then
        Events.OnTick.Remove(AutoMechanics.OnDoorResyncTick)
    end
end

local function scheduleDoorResync(vehicle, part, delayTicks)
    if not vehicle or not part then return end

    table.insert(AutoMechanics.pendingDoorResyncs, { vehicle = vehicle, part = part, ticksLeft = delayTicks or 60 })

    Events.OnTick.Remove(AutoMechanics.OnDoorResyncTick)
    Events.OnTick.Add(AutoMechanics.OnDoorResyncTick)
end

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

    local state = AutoMechanics.peekState(player)

    if state and state.started then
        local jobOrganisation = state.jobOrganisation
        if not jobOrganisation then
            return
        end

        local vehicle = jobOrganisation.vehicle

        if jobOrganisation.pendingJob and jobOrganisation.pendingPart then
            local pendingJob = jobOrganisation.pendingJob
            local part = jobOrganisation.pendingPart
            local pendingItemId = jobOrganisation.pendingItemId
            local wasSuccess = success == true and itemId ~= -1

            jobOrganisation.pendingJob = nil
            jobOrganisation.pendingPart = nil
            jobOrganisation.pendingItemId = nil

            if pendingJob == "Install" then
                if wasSuccess then
                    AutoMechanics.setPartInstalled(player, part, vehicle)
                    resyncPartDoorVisual(vehicle, part)
                    scheduleDoorResync(vehicle, part)
                end
            elseif pendingJob == "Uninstall" then
                if wasSuccess then
                    AutoMechanics.setPartUninstalled(player, part, vehicle)
                    resyncPartDoorVisual(vehicle, part)
                    scheduleDoorResync(vehicle, part)

                    local invItem = AutoMechanics.getInventoryItem(player, pendingItemId)

                    if AutoMechanics.getVerbose() and invItem then
                        -- diagnostic: does this client's local mechanicsItem reflect the uninstall
                        -- it just performed? Helps confirm whether the XP-cooldown filter can see
                        -- accurate cooldown state in true MP (separate client/server processes).
                        local diagKey = invItem:getID() .. vehicle:getMechanicalID() .. "0"
                        print("AutoMechanics post-uninstall cooldown check key=" .. tostring(diagKey)
                            .. " stored=" .. tostring(player:getMechanicsItem(diagKey))
                            .. " isClient=" .. tostring(isClient()) .. " isServer=" .. tostring(isServer()))
                    end

                    if invItem and (state.uninstallOnly or invItem:isBroken()) then
                        AutoMechanics.dropItem(player, invItem)
                    elseif AutoMechanics.getVerbose() and not invItem then
                        print("AutoMechanics cannot drop because there is no invItem in inventory at OnMechanicActionDone time.")
                    end
                end
            else
                print("ERROR AutoMechanics.OnMechanicActionDone called with invalid pendingJob " .. tostring(pendingJob))
                AutoMechanics.StopMechanicsTrain(player, nil, nil, "invalid_pending_job")
                return
            end

            AutoMechanics.saveResumeJob(player, wasSuccess and "action_done" or "action_failed")

            -- This makes the Re-try Un/Install option meaningful for Train Mechanics.
            -- Enabled  = retry failed train actions.
            -- Disabled = stop on failure and allow Continue later.
            if not wasSuccess and not AutoMechanics.doUntilSuccess() then
                if AutoMechanics.getVerbose() then
                    print("AutoMechanics stopping after failed action because Re-try Un/Install is disabled.")
                end

                AutoMechanics.StopMechanicsTrain(player, nil, false, "action_failed_no_retry")
                return
            end
        else
            print("ERROR AutoMechanics.OnMechanicActionDone called while no pendingJob.")
            AutoMechanics.StopMechanicsTrain(player, nil, nil, "no_pending_job")
            return
        end

        if AutoMechanics.OPTIONS.VerboseTimeSpeed then
            print("AutoMechanics.OnMechanicActionDone timespeed = " .. getGameTime():getTrueMultiplier())
        end

        AutoMechanics.captureJobTimeSpeed(player)
        AutoMechanics.restoreJobTimeSpeed(player)
        AutoMechanics.scheduleNextJob(player, AutoMechanics.getWaitCycle())

    elseif AutoMechanics.doUntilSuccess() and not success and (not state or not state.started) then
        -- state may still be nil here (this player never touched the bulk job feature);
        -- untilSuccess is only armed (part set) from ISInstallVehiclePart/ISUninstallVehiclePart:start()
        -- for this same player, so no extra player-matching check is needed.
        local untilSuccess = state and state.untilSuccess
        local part = untilSuccess and untilSuccess.part

        if AutoMechanics.getVerbose() then
            print("AutoMechanics.OnMechanicActionDone, starting repeat "
                .. tostring(installing and "install" or "uninstall")
                .. " for part=" .. tostring(part or "nil")
                .. " timespeed=" .. tostring(untilSuccess and untilSuccess.timeSpeed or "nil"))
        end

        if part then
            untilSuccess.delayTimer = AutoMechanics.getWaitCycle()
            untilSuccess.isInstall = installing

            if itemId then
                untilSuccess.item = AutoMechanics.getInventoryItem(player, itemId)
            end

            if not AutoMechanics.untilSuccessRunning then
                AutoMechanics.untilSuccessRunning = true
                Events.OnTick.Add(AutoMechanics.OnTickUntilSuccess)
            end

            if untilSuccess.timeSpeed and untilSuccess.timeSpeed > getGameTime():getTrueMultiplier() then
                setGameSpeed(AutoMechanics.gameSpeedMultiplierToGameSpeed(untilSuccess.timeSpeed))
                getGameTime():setMultiplier(untilSuccess.timeSpeed)
            end
        end
    end
end


