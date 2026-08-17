require "AutoMechanics"

-- Handle only Auto Mechanics' own VehicleArea path action. Vanilla also calls
-- stop() for player movement/cancel input, so those cases must stop the job
-- instead of being misread as a failed path and immediately retried.
local vanilla_ISPathFindAction_stop = ISPathFindAction.stop
function ISPathFindAction:stop()
    local isOurVehiclePath = false
    local activeVehicle = AutoMechanics.getVehicle and AutoMechanics.getVehicle() or nil

    if AutoMechanics.isAutoMechanicsTrain_started()
            and self.goal
            and self.goal[1] == "VehicleArea"
            and activeVehicle
            and self.goal[2] == activeVehicle
            and AutoMechanics.jobOrganisation
            and AutoMechanics.jobOrganisation.player == self.character then
        isOurVehiclePath = true
    end

    local playerCancelled = isOurVehiclePath
        and (self.character:pressedMovement(false) or self.character:pressedCancelAction())
    local wasHit = isOurVehiclePath and self.character:hasHitReaction()

    vanilla_ISPathFindAction_stop(self)

    if not isOurVehiclePath then return end

    if wasHit then
        AutoMechanics.StopMechanicsTrain(true)
        return
    end

    if playerCancelled then
        AutoMechanics.StopMechanicsTrain(nil, false)
        return
    end

    local vehicle = AutoMechanics.getVehicle()
    if not vehicle then
        AutoMechanics.StopMechanicsTrain(nil, false)
        return
    end

    -- Pathfinding itself stopped unexpectedly. Move one tile away from the car
    -- centre, then retry the pending mechanics job. The recovery LocationF path
    -- is intentionally ignored by this hook on its own stop().
    local playerPosX = self.character:getX()
    local playerPosY = self.character:getY()
    local playerPosZ = self.character:getZ() or 0
    local vehiclePosX = vehicle:getX()
    local vehiclePosY = vehicle:getY()
    local deltaX = playerPosX - vehiclePosX
    local deltaY = playerPosY - vehiclePosY
    local normH = math.sqrt(deltaX * deltaX + deltaY * deltaY)
    local ratio = 0
    if normH > 0 then ratio = 1 / normH end
    local targetX = playerPosX + deltaX * ratio
    local targetY = playerPosY + deltaY * ratio
    local targetZ = playerPosZ

    if AutoMechanics.getVerbose() then
        print("AutoMechanics VehicleArea path stopped unexpectedly. Recovery target="
            .. tostring(targetX) .. "," .. tostring(targetY) .. "," .. tostring(targetZ))
    end

    ISTimedActionQueue.add(ISPathFindAction:pathToLocationF(self.character, targetX, targetY, targetZ))
    if AutoMechanics.jobOrganisation then
        AutoMechanics.jobOrganisation.currentArea = nil
    end
    AutoMechanics.doPendingJob()
end

local vanilla_ISPathFindAction_pathToVehicleArea = ISPathFindAction.pathToVehicleArea
function ISPathFindAction:pathToVehicleArea_inactive(character, vehicle, areaId)
    local o = vanilla_ISPathFindAction_pathToVehicleArea(self, character, vehicle, areaId)
    o.ignoreAction = true--inhibits the action when adding to queue
    return o
end
