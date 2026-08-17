require "AutoMechanics"

--this handles the case pathfinding returns failed by error to the cost moving to the infinity of time when it should fail
-- Handle only Auto Mechanics' own VehicleArea path action. Vanilla also calls
-- stop() for player movement/cancel input, so those cases must stop the job
-- instead of being misread as a failed path and immediately retried.
local vanilla_ISPathFindAction_stop = ISPathFindAction.stop
function ISPathFindAction:stop()
    local state = AutoMechanics.peekState(self.character)
    local jobOrganisation = state and state.jobOrganisation
    local activeVehicle = jobOrganisation and jobOrganisation.vehicle

    local isOurVehiclePath = state ~= nil and state.started
        and self.goal
        and self.goal[1] == "VehicleArea"
        and activeVehicle ~= nil
        and self.goal[2] == activeVehicle

    local playerCancelled = isOurVehiclePath
        and (self.character:pressedMovement(false) or self.character:pressedCancelAction())
    local wasHit = isOurVehiclePath and self.character:hasHitReaction()

    vanilla_ISPathFindAction_stop(self);

    if not isOurVehiclePath then return end

    if wasHit then-- attacked by Z
        AutoMechanics.StopMechanicsTrain(self.character, true, nil, "pathfind_hit_reaction");--stop and freeze
        return
    end

    if playerCancelled then
        -- The player pressed a movement/cancel key while the mechanics path was
        -- walking them to the part: honour it instead of forcing a retry that would
        -- fight the player's own input.
        AutoMechanics.StopMechanicsTrain(self.character, nil, nil, "pathfind_player_cancelled")
        return
    end

    -- failed pathfinding
    --try going away from car center with 1 distance
    local playerPosX = self.character:getX();
    local playerPosY = self.character:getY();
    local playerPosZ = self.character:getZ() or 0;
    local vehiclePosX = activeVehicle:getX();
    local vehiclePosY = activeVehicle:getY();
    local deltaX = playerPosX - vehiclePosX;
    local deltaY = playerPosY - vehiclePosY;
    local normH = math.sqrt(deltaX*deltaX+deltaY*deltaY);
    local ratio = 0;
    if normH > 0 then  ratio = 1./normH; end
    local targetX = playerPosX + deltaX * ratio;
    local targetY = playerPosY + deltaY * ratio;
    local targetZ = playerPosZ;

    if AutoMechanics.getVerbose() then print ("ISPathFindAction:stop."
        .." "..targetX
        .." "..targetY
        .." "..targetZ
        .." "..self.character:getPathFindBehavior2():getTargetX()
        .." "..self.character:getPathFindBehavior2():getTargetY()
        .." "..self.character:getPathFindBehavior2():getTargetZ()
    ); end

    ISTimedActionQueue.add(ISPathFindAction:pathToLocationF(self.character, targetX, targetY, targetZ))

    jobOrganisation.currentArea = nil
    AutoMechanics.doPendingJob(self.character);--and retry
end

local vanilla_ISPathFindAction_pathToVehicleArea = ISPathFindAction.pathToVehicleArea
function ISPathFindAction:pathToVehicleArea_inactive(character, vehicle, areaId)
    local o = vanilla_ISPathFindAction_pathToVehicleArea(self, character, vehicle, areaId)
    o.ignoreAction = true--inhibits the action when adding to queue
    return o
end

