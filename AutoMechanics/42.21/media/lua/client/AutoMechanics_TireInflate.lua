require "AutoMechanics"
require "Vehicles/TimedActions/ISInflateTire"
require "Vehicles/TimedActions/ISPathFindAction"

--"Inflate All Tires" context menu option: finds every underinflated tire on the vehicle
--and queues a walk + ISInflateTire action for each, ordered to minimise walking.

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

    local text = AutoMechanics.getTextOrFallback("ContextMenu_AutoMechanics_InflateAllTires", "Inflate All Tires")
    local option = self.context:addOption(text, self, ISVehicleMechanics.onAutoMechanicsInflateAllTires, self.chr, self.vehicle, clickedPart)

    option.notAvailable = #tires == 0 or not pump
    option.toolTip = AutoMechanics.buildToolTip(AutoMechanics.getInflateAllTiresTooltipDescription(tires, pump), false)
end
