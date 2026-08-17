AutoMechanics = AutoMechanics or {}

local vanilla_ISInstallVehiclePart_stop = ISInstallVehiclePart.stop
function ISInstallVehiclePart:stop()
    vanilla_ISInstallVehiclePart_stop(self)

    if AutoMechanics.onAutoMechanicsTrain_started
            and AutoMechanics.jobOrganisation
            and AutoMechanics.jobOrganisation.pendingPart == self.part then
        AutoMechanics.saveResumeJob("install_stopped")
        AutoMechanics.requestQueueWatchdog("install_stopped", 50)

        if AutoMechanics.getVerbose() then
            print("AutoMechanics install action stopped, watchdog scheduled.")
        end
    elseif AutoMechanics.untilSuccess.active
            and AutoMechanics.untilSuccess.player == self.character
            and AutoMechanics.untilSuccess.part == self.part then
        -- Manual cancellation must not leave a stale retry state behind.
        AutoMechanics.clearUntilSuccess(false)
    end
end

local vanilla_ISInstallVehiclePart_start = ISInstallVehiclePart.start
function ISInstallVehiclePart:start()
    if AutoMechanics.getVerbose() then print ("AutoMechanics ISInstallVehiclePart:start "..tostring(self.character).." "..tostring(self.part).." "..tostring(AutoMechanics.jobOrganisation and AutoMechanics.jobOrganisation.pendingPart));end
    vanilla_ISInstallVehiclePart_start(self)

    if AutoMechanics.onAutoMechanicsTrain_started and AutoMechanics.jobOrganisation then
        if AutoMechanics.getVerbose() then print ("AutoMechanics continue from ISInstallVehiclePart:start"); end
        AutoMechanics.jobOrganisation.pendingJob = "Install"
        AutoMechanics.jobOrganisation.pendingPart = self.part
        AutoMechanics.jobOrganisation.pendingItemId = self.item and self.item:getID() or nil
        AutoMechanics.jobOrganisation.pendingIsInstall = true
        AutoMechanics.captureJobTimeSpeed()
        AutoMechanics.saveResumeJob("install_started")
    elseif not isServer() and AutoMechanics.doUntilSuccess and AutoMechanics.doUntilSuccess() then
        AutoMechanics.beginUntilSuccess(self.character, self.part, self.item, true)
    end
end

local vanilla_ISInstallVehiclePart_perform = ISInstallVehiclePart.perform
function ISInstallVehiclePart:perform()
    if AutoMechanics.getVerbose() then print ("AutoMechanics ISInstallVehiclePart:perform "..tostring(self.character).." "..tostring(self.part).." "..tostring(AutoMechanics.jobOrganisation and AutoMechanics.jobOrganisation.pendingPart));end
    vanilla_ISInstallVehiclePart_perform(self)
end

local vanilla_ISInstallVehiclePart_complete = ISInstallVehiclePart.complete
function ISInstallVehiclePart:complete()
    if AutoMechanics.getVerbose() then print ("AutoMechanics ISInstallVehiclePart:complete");end

    local completed = vanilla_ISInstallVehiclePart_complete(self)

    -- No Java/metatable hook: wait briefly for vanilla's MECHANIC_ACTION_DONE.
    -- If it never arrives, the queue watchdog preserves a resumable job.
    if AutoMechanics.onAutoMechanicsTrain_started
            and AutoMechanics.jobOrganisation
            and AutoMechanics.jobOrganisation.pendingJob == "Install"
            and AutoMechanics.jobOrganisation.pendingPart == self.part then
        AutoMechanics.requestQueueWatchdog("install_complete_waiting_result", AutoMechanics.getMechanicsResultWatchdogMs())
    end

    return completed
end
