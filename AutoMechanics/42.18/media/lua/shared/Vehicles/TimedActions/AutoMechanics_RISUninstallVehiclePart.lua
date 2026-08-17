AutoMechanics = AutoMechanics or {}

local vanilla_ISUninstallVehiclePart_stop = ISUninstallVehiclePart.stop
function ISUninstallVehiclePart:stop()
    vanilla_ISUninstallVehiclePart_stop(self)

    if AutoMechanics.onAutoMechanicsTrain_started
            and AutoMechanics.jobOrganisation
            and AutoMechanics.jobOrganisation.pendingPart == self.part then
        AutoMechanics.saveResumeJob("uninstall_stopped")
        AutoMechanics.requestQueueWatchdog("uninstall_stopped", 50)

        if AutoMechanics.getVerbose() then
            print("AutoMechanics uninstall action stopped, watchdog scheduled.")
        end
    elseif AutoMechanics.untilSuccess.active
            and AutoMechanics.untilSuccess.player == self.character
            and AutoMechanics.untilSuccess.part == self.part then
        -- Manual cancellation must not leave a stale retry state behind.
        AutoMechanics.clearUntilSuccess(false)
    end
end

local vanilla_ISUninstallVehiclePart_start = ISUninstallVehiclePart.start
function ISUninstallVehiclePart:start()
    vanilla_ISUninstallVehiclePart_start(self)

    local player = self.character
    local item = self.part and self.part:getInventoryItem()
    local itemId = item and item:getID()

    if AutoMechanics.getVerbose() then print ("AutoMechanics ISUninstallVehiclePart:start "..tostring(itemId).." "..tostring(player).." "..tostring(self.part).." "..tostring(AutoMechanics.jobOrganisation and AutoMechanics.jobOrganisation.pendingPart));end
    if player and itemId ~= nil and itemId ~= -1 and self.part ~= nil then
        if AutoMechanics.onAutoMechanicsTrain_started and AutoMechanics.jobOrganisation then
            if AutoMechanics.getVerbose() then print ("AutoMechanics continue from ISUninstallVehiclePart:start"); end
            AutoMechanics.jobOrganisation.pendingJob = "Uninstall"
            AutoMechanics.jobOrganisation.pendingPart = self.part
            AutoMechanics.jobOrganisation.pendingItemId = itemId
            AutoMechanics.jobOrganisation.pendingIsInstall = false
            AutoMechanics.jobOrganisation.pendingDropOnSuccess = AutoMechanics.uninstallOnly == true or item:isBroken()
            AutoMechanics.captureJobTimeSpeed()
            AutoMechanics.saveResumeJob("uninstall_started")
        elseif not isServer() and AutoMechanics.doUntilSuccess and AutoMechanics.doUntilSuccess() then
            -- For uninstall retries the item remains on the vehicle until success.
            AutoMechanics.beginUntilSuccess(self.character, self.part, nil, false)
            AutoMechanics.untilSuccess.itemId = itemId
        end
    end
end

local vanilla_ISUninstallVehiclePart_perform = ISUninstallVehiclePart.perform
function ISUninstallVehiclePart:perform()
    if AutoMechanics.getVerbose() then print ("AutoMechanics ISUninstallVehiclePart:perform "..tostring(self.character).." "..tostring(self.part).." "..tostring(AutoMechanics.jobOrganisation and AutoMechanics.jobOrganisation.pendingPart));end
    vanilla_ISUninstallVehiclePart_perform(self)
end

local vanilla_ISUninstallVehiclePart_complete = ISUninstallVehiclePart.complete
function ISUninstallVehiclePart:complete()
    if AutoMechanics.getVerbose() then print ("AutoMechanics ISUninstallVehiclePart:complete");end

    local completed = vanilla_ISUninstallVehiclePart_complete(self)

    if AutoMechanics.onAutoMechanicsTrain_started
            and AutoMechanics.jobOrganisation
            and AutoMechanics.jobOrganisation.pendingJob == "Uninstall"
            and AutoMechanics.jobOrganisation.pendingPart == self.part then
        AutoMechanics.requestQueueWatchdog("uninstall_complete_waiting_result", AutoMechanics.getMechanicsResultWatchdogMs())
    end

    return completed
end
