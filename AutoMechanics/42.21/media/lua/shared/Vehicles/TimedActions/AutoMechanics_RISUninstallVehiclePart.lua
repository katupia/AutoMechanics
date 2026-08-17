AutoMechanics = AutoMechanics or {}

--hook timed actions
local vanilla_ISUninstallVehiclePart_stop = ISUninstallVehiclePart.stop
function ISUninstallVehiclePart:stop()
    vanilla_ISUninstallVehiclePart_stop(self)

    -- AutoMechanics.jobs only exists client-side (client/AutoMechanics.lua); this whole
    -- file also loads server-side, where the guard keeps this a no-op.
    if AutoMechanics.jobs then
        local state = AutoMechanics.peekState(self.character)

        if state and state.started and state.jobOrganisation and state.jobOrganisation.pendingPart == self.part then
            AutoMechanics.saveResumeJob(self.character, "uninstall_stopped")
            AutoMechanics.requestQueueWatchdog(self.character, "uninstall_stopped", 3)

            if AutoMechanics.getVerbose() then
                print("AutoMechanics uninstall action stopped, watchdog scheduled.")
            end
        end
    end
end

local vanilla_ISUninstallVehiclePart_start = ISUninstallVehiclePart.start
function ISUninstallVehiclePart:start()
    if AutoMechanics.getVerbose() then print ("AutoMechanics ISUninstallVehiclePart:start "..tostring(self.character).." "..tostring(self.part));end
    vanilla_ISUninstallVehiclePart_start(self)

    if AutoMechanics.jobs then
        local player = self.character
        local item = self.part and self.part:getInventoryItem()
        local itemId = item and item:getID()

        -- peekState (not getState): a manual, non-automated uninstall must not spin up
        -- per-player state for a player who never touched AutoMechanics.
        local state = AutoMechanics.peekState(player)

        if AutoMechanics.getVerbose() then print ("AutoMechanics ISUninstallVehiclePart:start "..tostring(itemId).." "..tostring(player).." "..tostring(self.part).." "..tostring(state and state.jobOrganisation and state.jobOrganisation.pendingPart));end

        if state and state.jobOrganisation and itemId ~= nil and itemId ~= -1 and self.part ~= nil then
            if state.started then
                if AutoMechanics.getVerbose() then print ("AutoMechanics continue from ISUninstallVehiclePart:start"); end
                state.jobOrganisation.pendingJob = "Uninstall";
                state.jobOrganisation.pendingPart = self.part
                state.jobOrganisation.pendingItemId = itemId
                AutoMechanics.captureJobTimeSpeed(player)
                AutoMechanics.saveResumeJob(player, "uninstall_started")
                if AutoMechanics.OPTIONS.VerboseTimeSpeed then print ("AutoMechanics.ISUninstallVehiclePart timespeed = "..getGameTime():getTrueMultiplier()) end
            elseif AutoMechanics.doUntilSuccess() then
                state.untilSuccess.timeSpeed = getGameTime():getTrueMultiplier();
                state.untilSuccess.part = self.part
                state.untilSuccess.item = nil
            end
        end
    end
end

local vanilla_ISUninstallVehiclePart_perform = ISUninstallVehiclePart.perform
function ISUninstallVehiclePart:perform()
    if AutoMechanics.jobs and AutoMechanics.getVerbose() then
        local state = AutoMechanics.peekState(self.character)
        print ("AutoMechanics ISUninstallVehiclePart:perform "..tostring(self.character).." "..tostring(self.part).." "..tostring(state and state.jobOrganisation and state.jobOrganisation.pendingPart));
    end
    vanilla_ISUninstallVehiclePart_perform(self)
end

--specific B42
local vanilla_ISUninstallVehiclePart_complete = ISUninstallVehiclePart.complete
function ISUninstallVehiclePart:complete()
    if AutoMechanics.getVerbose() then print ("AutoMechanics ISUninstallVehiclePart:complete");end

    local playerObj = self.character
    local item = self.part and self.part:getInventoryItem()
    local itemId = item and item:getID()

    local isServerPatchOn = false
    if not ISInventoryPage then--patch up for vanilla 42.13.1
        ISInventoryPage = {}
        isServerPatchOn = true
    end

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
    local ok, completed = pcall(vanilla_ISUninstallVehiclePart_complete, self)

    mt.sendObjectChange = old_sendObjectChange--release hook, even if vanilla complete() errored

    if isServerPatchOn then--remove patch for vanilla 42.13.1
        ISInventoryPage = nil
    end

    if not mechanicActionDoneCalled then
        --client will not get any answer (no OnMechanicActionDone) from vanilla when there is no success (aka uninstalled) and no failure (aka degrading part) but this never occurs anyway because failure is 100percent
        sendServerCommand(playerObj, AutoMechanics.ModKey, AutoMechanics.MechanicActionSilentFailKey, {})
    end
    return completed
end
