require "AutoMechanics"
require "Vehicles/TimedActions/ISInflateTire"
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

local function getAutoMechanicsTextOrFallback(key, fallback)
    if getTextOrNull then
        local text = getTextOrNull(key)
        if text then return text end
    end

    return fallback
end

local function getAutoMechanicsTirePump(playerObj)
    if not playerObj or not playerObj:getInventory() then return nil end

    if ItemKey and ItemKey.Normal and ItemKey.Normal.TIRE_PUMP then
        return playerObj:getInventory():getFirstTypeRecurse(ItemKey.Normal.TIRE_PUMP)
    end

    return playerObj:getInventory():getFirstTypeRecurse("TirePump")
end

local function isInflatableTirePart(part)
    return part
        and part:isContainer()
        and part:getContainerContentType() == "Air"
        and part:getInventoryItem() ~= nil
        and part:getContainerCapacity() ~= nil
        and part:getContainerCapacity() > 0
end

local function isTirePressureTooLow(part)
    if not isInflatableTirePart(part) then return false end

    return round(part:getContainerContentAmount(), 2) < part:getContainerCapacity()
end

local TIRE_RING_ORDER = {
    "TireFrontLeft",
    "TireFrontRight",
    "TireRearRight",
    "TireRearLeft",
}

local TIRE_RING_INDEX = {}
for index, tireId in ipairs(TIRE_RING_ORDER) do
    TIRE_RING_INDEX[tireId] = index
end

local function getPartIdSafe(part)
    if not part then return nil end

    local ok, id = pcall(function()
        return part:getId()
    end)

    if ok and id then
        return tostring(id)
    end

    return nil
end

local function getPartAreaSafe(part)
    if not part then return nil end

    local ok, area = pcall(function()
        return part:getArea()
    end)

    if ok and area then
        return area
    end

    return nil
end

local function getPartDistanceFromPlayer(vehicle, playerObj, part)
    if not vehicle or not playerObj or not part then return 999999 end

    local area = getPartAreaSafe(part)
    if not area then return 999999 end

    local ok, dist = pcall(function()
        return vehicle:getAreaDist(area, playerObj)
    end)

    return ok and tonumber(dist) or 999999
end

local function getPartDistanceToPart(vehicle, partA, partB)
    if not vehicle or not partA or not partB then return 999999 end

    local areaA = getPartAreaSafe(partA)
    local areaB = getPartAreaSafe(partB)
    if not areaA or not areaB then return 999999 end

    local okA, centerA = pcall(function()
        return vehicle:getAreaCenter(areaA)
    end)

    local okB, centerB = pcall(function()
        return vehicle:getAreaCenter(areaB)
    end)

    if not okA or not okB or not centerA or not centerB then
        return 999999
    end

    local dx = centerA:getX() - centerB:getX()
    local dy = centerA:getY() - centerB:getY()

    return math.sqrt(dx * dx + dy * dy)
end

local function rotateTireRing(startId, step)
    local result = {}
    local startIndex = TIRE_RING_INDEX[startId]

    if not startIndex then return result end

    local count = #TIRE_RING_ORDER
    local index = startIndex

    for _ = 1, count do
        table.insert(result, TIRE_RING_ORDER[index])

        index = index + step
        if index > count then
            index = 1
        elseif index < 1 then
            index = count
        end
    end

    return result
end

local function makeTireRouteFromIds(tireById, orderedIds)
    local route = {}

    for _, tireId in ipairs(orderedIds) do
        local part = tireById[tireId]
        if part then
            table.insert(route, part)
        end
    end

    return route
end

local function scoreTireRoute(route, vehicle, playerObj)
    if not route or #route == 0 then return 999999 end

    local score = getPartDistanceFromPlayer(vehicle, playerObj, route[1])

    for index = 2, #route do
        score = score + getPartDistanceToPart(vehicle, route[index - 1], route[index])
    end

    return score
end

local function sortUnknownTiresByDistance(tires, vehicle, playerObj)
    table.sort(tires, function(a, b)
        return getPartDistanceFromPlayer(vehicle, playerObj, a) < getPartDistanceFromPlayer(vehicle, playerObj, b)
    end)
end

local function sortTiresAroundVehicle(tires, vehicle, playerObj, preferredStartPart)
    if not tires or #tires <= 1 then return tires end

    local tireById = {}
    local unknownTires = {}

    for _, part in ipairs(tires) do
        local partId = getPartIdSafe(part)

        if partId and TIRE_RING_INDEX[partId] then
            tireById[partId] = part
        else
            table.insert(unknownTires, part)
        end
    end

    local startId = nil
    local preferredStartId = getPartIdSafe(preferredStartPart)

    if preferredStartId and tireById[preferredStartId] then
        startId = preferredStartId
    end

    if not startId then
        local bestDistance = 999999

        for tireId, part in pairs(tireById) do
            local distance = getPartDistanceFromPlayer(vehicle, playerObj, part)

            if distance < bestDistance then
                bestDistance = distance
                startId = tireId
            end
        end
    end

    if not startId then
        sortUnknownTiresByDistance(unknownTires, vehicle, playerObj)
        return unknownTires
    end

    local clockwiseRoute = makeTireRouteFromIds(tireById, rotateTireRing(startId, 1))
    local counterClockwiseRoute = makeTireRouteFromIds(tireById, rotateTireRing(startId, -1))

    local clockwiseScore = scoreTireRoute(clockwiseRoute, vehicle, playerObj)
    local counterClockwiseScore = scoreTireRoute(counterClockwiseRoute, vehicle, playerObj)

    local result = clockwiseRoute
    if counterClockwiseScore < clockwiseScore then
        result = counterClockwiseRoute
    end

    if #unknownTires > 0 then
        sortUnknownTiresByDistance(unknownTires, vehicle, playerObj)

        for _, part in ipairs(unknownTires) do
            table.insert(result, part)
        end
    end

    return result
end

function AutoMechanics.getUnderinflatedTires(vehicle, playerObj, preferredStartPart)
    local tires = {}

    if not vehicle then return tires end

    for i = 0, vehicle:getPartCount() - 1 do
        local part = vehicle:getPartByIndex(i)

        if isTirePressureTooLow(part) then
            table.insert(tires, part)
        end
    end

    return sortTiresAroundVehicle(tires, vehicle, playerObj, preferredStartPart)
end

function ISVehicleMechanics:onAutoMechanicsInflateAllTires(playerObj, vehicle, preferredStartPart)
    if not playerObj or not vehicle then return end

    local tires = AutoMechanics.getUnderinflatedTires(vehicle, playerObj, preferredStartPart)
    if #tires == 0 then return end

    local pump = getAutoMechanicsTirePump(playerObj)
    if not pump then return end

    if playerObj:getVehicle() then
        ISVehicleMenu.onExit(playerObj)
    end

    pump = ISWorldObjectContextMenu.equip(playerObj, playerObj:getPrimaryHandItem(), pump, true, false)

    for _, part in ipairs(tires) do
        if part and part:getVehicle() == vehicle and isTirePressureTooLow(part) then
            ISTimedActionQueue.add(ISPathFindAction:pathToVehicleArea(playerObj, vehicle, part:getArea()))
            ISTimedActionQueue.add(ISInflateTire:new(playerObj, part, pump, part:getContainerCapacity()))
        end
    end
end

function ISVehicleMechanics:addAutoMechanicsInflateAllTiresButton(clickedPart)
    if not self.context or not self.vehicle or not self.chr then return end
    if not isInflatableTirePart(clickedPart) then return end

    local tires = AutoMechanics.getUnderinflatedTires(self.vehicle, self.chr, clickedPart)
    local pump = getAutoMechanicsTirePump(self.chr)

    local text = getAutoMechanicsTextOrFallback("ContextMenu_AutoMechanics_InflateAllTires", "Inflate All Tires")
    local option = self.context:addOption(text, self, ISVehicleMechanics.onAutoMechanicsInflateAllTires, self.chr, self.vehicle, clickedPart)

    local tooltip = ISToolTip:new()
    tooltip:initialise()
    tooltip:setVisible(false)

    if #tires == 0 then
        option.notAvailable = true
        tooltip.description = ISVehicleMechanics.ghs .. getAutoMechanicsTextOrFallback("ContextMenu_AutoMechanics_AllTiresEnoughPressure", "All tires already have enough pressure.")
    elseif not pump then
        option.notAvailable = true
        tooltip.description = ISVehicleMechanics.bhs .. getText("Tooltip_craft_Needs") .. ": <LINE> " .. getItemDisplayName("Base.TirePump") .. " 0/1"
    else
        tooltip.description = ISVehicleMechanics.ghs .. getItemDisplayName("Base.TirePump") .. " 1/1 <LINE>"
        tooltip.description = tooltip.description .. " <RGB:1,1,1>" .. getAutoMechanicsTextOrFallback("ContextMenu_AutoMechanics_TiresToInflate", "Tires to inflate:") .. " " .. tostring(#tires)
    end

    option.toolTip = tooltip
end

function ISVehicleMechanics:addAutoMechanicsButtons()
    local resumeOption = nil
    local resumeJob = nil

    if not AutoMechanics.isAutoMechanicsTrain_started() then
        resumeJob = AutoMechanics.getResumeJob(self.vehicle)
    end

    if resumeJob then
        local resumeText

        if resumeJob.uninstallOnly then
            resumeText = getAutoMechanicsTextOrFallback("ContextMenu_AutoMechanics_ContinueUninstallAll", "Continue Uninstall All")
        else
            resumeText = getAutoMechanicsTextOrFallback("ContextMenu_AutoMechanics_Continue", "Continue Train Mechanics")
        end

        resumeOption = self.context:addOption(resumeText, self, ISVehicleMechanics.onAutoMechanicsResume, self.chr, self.vehicle)
    end

    local trainOption = self.context:addOption(getText("ContextMenu_AutoMechanics"), self, ISVehicleMechanics.onAutoMechanicsTrain, self.chr, self.vehicle)
    local unallOption = self.context:addOption(getText("ContextMenu_AutoMechanics_UninstallAll"), self, ISVehicleMechanics.onAutoMechanicsUninstallAll, self.chr, self.vehicle)

    local description = getText("Tooltip_craft_Needs") .. " : <LINE>"
    local foundARecipe = false

    for i = 0, self.vehicle:getPartCount() - 1 do
        local part = self.vehicle:getPartByIndex(i)
        local keyvalues = part:getTable("uninstall")

        if keyvalues and keyvalues.recipes and keyvalues.recipes ~= "" then
            for _, recipe in ipairs(keyvalues.recipes:split(";")) do
                if not self.chr:isRecipeActuallyKnown(recipe) then
                    description = description .. " <RED> " .. getText("Tooltip_vehicle_requireRecipe", getRecipeDisplayName(recipe)) .. " <LINE>"
                else
                    description = description .. " <RGB:1,1,1> " .. getText("Tooltip_vehicle_requireRecipe", getRecipeDisplayName(recipe)) .. " <LINE>"
                end

                foundARecipe = true
            end
        end

        if foundARecipe then break end
    end

    description = description .. AutoMechanics.getTooltipLine(self.chr, "Screwdriver", ItemTag.SCREWDRIVER)
    description = description .. AutoMechanics.getTooltipLine(self.chr, "Wrench", ItemTag.WRENCH)
    description = description .. AutoMechanics.getTooltipLine(self.chr, "LugWrench", ItemTag.LUG_WRENCH)
    description = description .. AutoMechanics.getTooltipLine(self.chr, "Jack")
    description = description .. AutoMechanics.getTooltipLineThreshold()

    local tooltip = ISToolTip:new()
    tooltip:initialise()
    tooltip:setVisible(true)
    tooltip.description = description

    trainOption.toolTip = tooltip
    unallOption.toolTip = tooltip

    if resumeOption then
        resumeOption.toolTip = tooltip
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


--tool functions
function AutoMechanics.getTooltipLine(player, itemType, tag)
    local item = nil
    if tag then
        item = player:getInventory():getFirstTagRecurse(tag)
        if item and not itemType then itemType = "tag" end--for log consistency
    elseif itemType then
        item = player:getInventory():getFirstTypeRecurse(itemType)
    end
    if item then
        if AutoMechanics.getVerbose() then print ("AutoMechanics AutoMechanics.getTooltipLine with "..itemType); end
        return " <RGB:1,1,1>" .. item:getDisplayName() .. " 1/1 <LINE>";
    elseif itemType then
        item = instanceItem("Base."..itemType);--"Base."..itemType or just itemType ?
        if AutoMechanics.getVerbose() then print ("AutoMechanics AutoMechanics.getTooltipLine miss "..itemType); end
        return " <RED>" .. item:getDisplayName() .. " 0/1 <LINE>";
    end
end

function AutoMechanics.getTooltipLineThreshold()
    local clientThreshold = AutoMechanics.getConditionLossPercentageThresholdClient()
    local serverThreshold = AutoMechanics.getConditionLossPercentageThresholdServer()
    if serverThreshold < clientThreshold then
        return " <RGB:1,1,1>".. getText("Tooltip_chanceFailure") .. " " .. serverThreshold .. "% (server) <LINE>";
    else
        return " <RGB:1,1,1>".. getText("Tooltip_chanceFailure") .. " " .. clientThreshold .. "% (client) <LINE>";
    end

end

