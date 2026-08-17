require "AutoMechanics"
require "Vehicles/TimedActions/ISPathFindAction"

--hook the menu to install our button
local genuine_ISVehicleMechanics_onListRightMouseUp = ISVehicleMechanics.onListRightMouseUp
function ISVehicleMechanics:onListRightMouseUp(x,y)
    genuine_ISVehicleMechanics_onListRightMouseUp(self,x,y);

    local trueself = self.parent;--PZ mixes ISVehicleMechanics uses between parent and children, onListRightMouseUp is called on children. but children are not initialized.
    if AutoMechanics.getVerbose() then print ("AutoMechanics ISVehicleMechanics:onListRightMouseUp. playernum= "..trueself.playerNum); end
    if trueself and not trueself.context then--in cases doPart never created the menu, we do it
        trueself.context = ISContextMenu.get(trueself.playerNum, x + self:getX() + trueself:getAbsoluteX(), y + self:getY() + trueself:getAbsoluteY())
        trueself:addAutoMechanicsButtons()
    end
end

local genuine_ISVehicleMechanics_doPartContextMenu = ISVehicleMechanics.doPartContextMenu
function ISVehicleMechanics:doPartContextMenu(part, x, y)
    genuine_ISVehicleMechanics_doPartContextMenu(self, part, x, y)

    if self.context and not self.inhibitAutoMechanics_doPartContextMenu then
        self:addAutoMechanicsInflateAllTiresButton(part)
        self:addAutoMechanicsButtons()
    end
end

local genuine_ISVehicleMechanics_onRightMouseUp = ISVehicleMechanics.onRightMouseUp
function ISVehicleMechanics:onRightMouseUp(x, y)
    local part = self:getMouseOverPart(x, y)

    self.inhibitAutoMechanics_doPartContextMenu = true
    genuine_ISVehicleMechanics_onRightMouseUp(self, x, y)
    self.inhibitAutoMechanics_doPartContextMenu = false

    if not self.context then
        self.context = ISContextMenu.get(self.playerNum, x + self:getAbsoluteX(), y + self:getAbsoluteY())
    end

    self:addAutoMechanicsInflateAllTiresButton(part)
    self:addAutoMechanicsButtons()
end

--AutoMechanics training
function ISVehicleMechanics:onAutoMechanicsTrain(player, vehicle)
    if AutoMechanics.getVerbose() then print("ISVehicleMechanics:onAutoMechanicsTrain " .. tostring(vehicle)); end

    AutoMechanics.clearResumeJob(vehicle)

    AutoMechanics.getState(player).uninstallOnly = false
    startAutoMechanicsTraining(player, vehicle)
    AutoMechanics.doPendingJob(player, vehicle)
end

--AutoMechanics uninstall all
function ISVehicleMechanics:onAutoMechanicsUninstallAll(player, vehicle)
    if AutoMechanics.getVerbose() then print("ISVehicleMechanics:onAutoMechanicsUninstallAll " .. tostring(vehicle)); end

    AutoMechanics.clearResumeJob(vehicle)

    AutoMechanics.getState(player).uninstallOnly = true
    startAutoMechanicsTraining(player, vehicle)
    AutoMechanics.doPendingJob(player, vehicle)
end

function ISVehicleMechanics:onAutoMechanicsResume(player, vehicle)
    if AutoMechanics.getVerbose() then print("ISVehicleMechanics:onAutoMechanicsResume " .. tostring(vehicle)); end

    if AutoMechanics.resumeMechanicsTraining(player, vehicle) then
        AutoMechanics.doPendingJob(player, vehicle)
        return
    end

    AutoMechanics.getState(player).uninstallOnly = false
    startAutoMechanicsTraining(player, vehicle)
    AutoMechanics.doPendingJob(player, vehicle)
end

function ISVehicleMechanics:addAutoMechanicsButtons()
    local resumeOption = nil
    local resumeJob = nil

    if not AutoMechanics.isAutoMechanicsTrain_started(self.chr) then
        resumeJob = AutoMechanics.getResumeJob(self.vehicle)
    end

    if resumeJob then
        local resumeText

        if resumeJob.uninstallOnly then
            resumeText = AutoMechanics.getTextOrFallback("ContextMenu_AutoMechanics_ContinueUninstallAll", "Continue Uninstall All")
        else
            resumeText = AutoMechanics.getTextOrFallback("ContextMenu_AutoMechanics_Continue", "Continue Train Mechanics")
        end

        resumeOption = self.context:addOption(resumeText, self, ISVehicleMechanics.onAutoMechanicsResume, self.chr, self.vehicle)
    end

    local trainOption = self.context:addOption(getText("ContextMenu_AutoMechanics"), self, ISVehicleMechanics.onAutoMechanicsTrain, self.chr, self.vehicle)
    local unallOption = self.context:addOption(getText("ContextMenu_AutoMechanics_UninstallAll"), self, ISVehicleMechanics.onAutoMechanicsUninstallAll, self.chr, self.vehicle)

    -- Grey out Train Mechanics when clicking it would do nothing right now: either every
    -- uninstallable part is on XP cooldown, every remaining part is blocked behind another
    -- one, or the character is missing tools/recipes/skill for all of them. Uninstall All is
    -- never gated this way - it always has something to do as long as any part is
    -- uninstallable, regardless of XP. Computed once and reused for the tooltip below so the
    -- two can never disagree about why.
    local availability = AutoMechanics.analyzeTrainMechanicsAvailability(self.chr, self.vehicle)

    -- Ask the server to confirm the real XP-cooldown state for these candidate parts (see
    -- AutoMechanics_XpCooldownSync.lua) - IsoPlayer.mechanicsItem isn't synced to the client in
    -- true MP, so the analysis above may be using stale/no cooldown data until this answers.
    -- Fire-and-forget: this menu (and its notAvailable/tooltip below) is NOT rebuilt when the
    -- response arrives, only the cache is refreshed for the next time the menu opens.
    AutoMechanics.requestXpCooldownInfo(self.chr, self.vehicle, availability.jobListAvailable, availability.jobListMaybe)

    trainOption.notAvailable = not availability.wouldDoAnything

    -- The extra "why is it greyed out" line only makes sense for the XP-farming flow, not
    -- Uninstall All (which strips the vehicle regardless of XP eligibility/reachability).
    local baseDescription = AutoMechanics.getTrainMechanicsTooltipDescription(self.chr, self.vehicle)
    local trainDescription = baseDescription .. AutoMechanics.getTrainAvailabilityTooltipLine(availability)

    local trainTooltip = AutoMechanics.buildToolTip(trainDescription, true)
    local uninstallAllTooltip = AutoMechanics.buildToolTip(baseDescription, true)

    trainOption.toolTip = trainTooltip
    unallOption.toolTip = uninstallAllTooltip

    if resumeOption then
        resumeOption.toolTip = (resumeJob.uninstallOnly and uninstallAllTooltip or trainTooltip)
    end

    if AutoMechanics.getVerbose() then
        print("AutoMechanics " .. tostring(trainOption.tooltip and trainOption.tooltip.description or "nil"))
    end

    if JoypadState.players[self.playerNum + 1] and self.context:getIsVisible() then
        self.context.mouseOver = 1
        self.context.origin = self
        JoypadState.players[self.playerNum + 1].focus = self.context
        updateJoypadFocus(JoypadState.players[self.playerNum + 1])
    end
end
