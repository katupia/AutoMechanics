AutoMechanics = AutoMechanics or {}

local vanilla_ISInstallVehiclePart_stop = ISInstallVehiclePart.stop
function ISInstallVehiclePart:stop()
    vanilla_ISInstallVehiclePart_stop(self)

    -- AutoMechanics.jobs only exists client-side (client/AutoMechanics.lua); this whole
    -- file also loads server-side, where the guard keeps this a no-op.
    if AutoMechanics.jobs then
        local state = AutoMechanics.peekState(self.character)

        if state and state.started and state.jobOrganisation and state.jobOrganisation.pendingPart == self.part then
            AutoMechanics.saveResumeJob(self.character, "install_stopped")
            AutoMechanics.requestQueueWatchdog(self.character, "install_stopped", 3)

            if AutoMechanics.getVerbose() then
                print("AutoMechanics install action stopped, watchdog scheduled.")
            end
        end
    end
end

local vanilla_ISInstallVehiclePart_start = ISInstallVehiclePart.start
function ISInstallVehiclePart:start()
    if AutoMechanics.getVerbose() then print ("AutoMechanics ISInstallVehiclePart:start "..tostring(self.character).." "..tostring(self.part));end
    vanilla_ISInstallVehiclePart_start(self)

    if AutoMechanics.jobs then
        local player = self.character

        -- peekState (not getState): a manual, non-automated install must not spin up
        -- per-player state for a player who never touched AutoMechanics.
        local state = AutoMechanics.peekState(player)

        if state and state.jobOrganisation then
            if state.started then
                if AutoMechanics.getVerbose() then print ("AutoMechanics continue from ISInstallVehiclePart:perform"); end
                state.jobOrganisation.pendingJob = "Install";
                state.jobOrganisation.pendingPart = self.part
                AutoMechanics.captureJobTimeSpeed(player)
                AutoMechanics.saveResumeJob(player, "install_started")
                if AutoMechanics.OPTIONS.VerboseTimeSpeed then print ("AutoMechanics.ISInstallVehiclePart timespeed = "..getGameTime():getTrueMultiplier()) end
            elseif AutoMechanics.doUntilSuccess() then
                state.untilSuccess.timeSpeed = getGameTime():getTrueMultiplier();
                state.untilSuccess.part = self.part
                state.untilSuccess.item = self.item
            end
        end
    end
end

local vanilla_ISInstallVehiclePart_perform = ISInstallVehiclePart.perform
function ISInstallVehiclePart:perform()
    if AutoMechanics.jobs and AutoMechanics.getVerbose() then
        local state = AutoMechanics.peekState(self.character)
        print ("AutoMechanics ISInstallVehiclePart:perform "..tostring(self.character).." "..tostring(self.part).." "..tostring(state and state.jobOrganisation and state.jobOrganisation.pendingPart));
    end
    vanilla_ISInstallVehiclePart_perform(self)
end

local vanilla_ISInstallVehiclePart_complete = ISInstallVehiclePart.complete
function ISInstallVehiclePart:complete()
    if AutoMechanics.getVerbose() then print ("AutoMechanics ISInstallVehiclePart:complete");end
    -- hook the result vanilla function from local random
    -- Albion: needs to be the actual class of the object, not the class that declares the method like you may expect
    local mt = __classmetatables[IsoPlayer.class].__index
    local old_sendObjectChange = mt.sendObjectChange

    local mechanicActionDoneCalled = false
    local success = false
    mt.sendObjectChange = function(player, objectChangeEnum, luaTab, ...)
        local mechanicActionDoneCalledNow = objectChangeEnum == IsoObjectChange.MECHANIC_ACTION_DONE
        mechanicActionDoneCalled = mechanicActionDoneCalled or mechanicActionDoneCalledNow
        local successNow = mechanicActionDoneCalledNow and luaTab and luaTab.success
        success = success or successNow
        if AutoMechanics.getVerbose() then print ("AutoMechanics sendObjectChange "..tostring(mechanicActionDoneCalledNow).." "..tostring(successNow));end
        old_sendObjectChange(player, objectChangeEnum, luaTab, ...)
    end

    -- pcall so a vanilla error can't leave sendObjectChange permanently hooked for every player
    local ok, completed = pcall(vanilla_ISInstallVehiclePart_complete, self)

    mt.sendObjectChange = old_sendObjectChange--release hook, even if vanilla complete() errored

    if not ok then
        error(completed)
    end

    if not mechanicActionDoneCalled then
        --client will not get any answer (no OnMechanicActionDone) from vanilla when there is no success (aka uninstalled) and no failure (aka degrading part)
        sendServerCommand(self.character, AutoMechanics.ModKey, AutoMechanics.MechanicActionSilentFailKey, {})
    end

    return completed
end
