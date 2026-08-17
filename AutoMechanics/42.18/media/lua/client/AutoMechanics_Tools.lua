require "TimedActions/ISInventoryTransferUtil"
require "ISUI/ISInventoryPage"

AutoMechanics = AutoMechanics or {}

-- Build 42.20 MP may briefly expose the same InventoryItem through more than
-- one visible container while an inventory transaction is reconciling. Vanilla
-- VehicleUtils.getItems() then adds the same ID twice, which produces duplicate
-- install entries in the vehicle context menu. De-duplicate only identical IDs;
-- genuinely separate parts keep their separate entries.
local function installVehicleItemsDedup()
    if AutoMechanics._vehicleItemsDedupInstalled then return end
    if not VehicleUtils or not VehicleUtils.getItems then return end

    AutoMechanics._vehicleItemsDedupInstalled = true
    AutoMechanics._vehicleItemsGetItemsVanilla = VehicleUtils.getItems

    local function dedupeItemMap(itemMap)
        if not itemMap then return itemMap end

        for _, items in pairs(itemMap) do
            if items and #items > 1 then
                local seen = {}
                local writeIndex = 1

                for readIndex = 1, #items do
                    local item = items[readIndex]
                    local itemId = item and item:getID() or nil
                    -- Real InventoryItems normally have a positive unique ID. If a
                    -- modded/transient item does not, fall back to its object identity
                    -- so unrelated unknown-ID items are never collapsed together.
                    local key = (itemId and itemId > 0)
                        and ("id:" .. tostring(itemId))
                        or ("ref:" .. tostring(item))

                    if not seen[key] then
                        seen[key] = true
                        items[writeIndex] = item
                        writeIndex = writeIndex + 1
                    end
                end

                for index = #items, writeIndex, -1 do
                    items[index] = nil
                end
            end
        end

        return itemMap
    end

    function VehicleUtils.getItems(playerNum)
        local typeToItem, tagToItem = AutoMechanics._vehicleItemsGetItemsVanilla(playerNum)
        return dedupeItemMap(typeToItem), dedupeItemMap(tagToItem)
    end
end

installVehicleItemsDedup()
-- Normally VehicleUtils is already available when this file loads. Keep the
-- GameStart retry for unusual mod/load orders without replacing anything twice.
if Events and Events.OnGameStart then
    Events.OnGameStart.Add(installVehicleItemsDedup)
end


function AutoMechanics.gameSpeedMultiplierToGameSpeed(multiplier)
    if multiplier == 40 then return 4 end
    if multiplier == 20 then return 3 end
    if multiplier == 5 then return 2 end
    if multiplier ~= 1 then print ("AutoMechanics.gameSpeedMultiplierToGameSpeed set speed 1 for multiplier "..tostring(multiplier or "nil")) end
    return 1
end

function AutoMechanics.getConditionLossPercentage(player, part)--returns 0 when part condition cannot decrease on install/uninstall action.
    -- Vanilla 42.20 calculates mechanics install/uninstall success from the
    -- install table's skill requirements. Fall back only for unusual modded parts.
    local installTable = part:getTable('install')
    if not installTable then
        installTable = part:getTable('uninstall')
    end
    if AutoMechanics.getVerbose() then print ("AutoMechanics.getConditionLossPercentage "..tostring(installTable or 'nil')); end
    local success, failure = false, true
    if installTable then
        local perks = installTable.skills;--notice we use only the install table (like VehicleCommands). this may break over time.
        local perksTable = VehicleUtils.getPerksTableForChr(perks, player)
        success, failure = VehicleUtils.calculateInstallationSuccess(perks, player, perksTable);
    end
    if AutoMechanics.getVerbose() then print ("AutoMechanics.getConditionLossPercentage"..tostring(player)..tostring(failure)..tostring(part:getItemType())); end
    return failure
end

function AutoMechanics.getPartValidForTrainingState(player, part)
    if not part then return 0 end
    if AutoMechanics.getVerbose() then
        local itemType = part:getItemType();
        local isEmpty = "true"
        if not itemType then
            itemType = "nil"
        else
            isEmpty = (not part:getItemType():isEmpty()) and "false" or "true"
        end
        local partInventoryItem = part:getInventoryItem() or "nil"
        print ("AutoMechanics.isPartValidForTraining "..tostring(part)
        .." itemType="..tostring(itemType)
        .." isEmpty="..tostring(isEmpty)
        .." invItem="..tostring(partInventoryItem)
        .." hasTable="..(part:getTable('uninstall')~=nil and "true" or "false")
        .." category="..tostring(part:getCategory())
        .." canUninstall="..(part:getVehicle():canUninstallPart(player, part) and "true" or "false")
        );
    end
    
    local isUninstallable = part:getItemType() and not part:getItemType():isEmpty() and part:getInventoryItem() and part:getTable('uninstall') and part:getCategory() ~= "nodisplay";--notice we use only the uninstall table. this may break over time.
    isUninstallable = isUninstallable and AutoMechanics.getConditionLossPercentage(player, part) <= AutoMechanics.getConditionLossPercentageThreshold();--so we filter on perk level at start. we won't do it if we get the required level during that session.
    local isUninstallableNow = isUninstallable and part:getVehicle():canUninstallPart(player, part)

    if isUninstallableNow then return 2; end--ok for main job list
    if isUninstallable then return 1; end--look for job dependency ? or maybe just reparse that table after each uninstall.
    return 0;--do not train on that part
end

function AutoMechanics.getInventoryItem(player, itemId)--returns the item only if it is in player main inventory
    if not player or itemId == nil or itemId == -1 then return nil end

    local playerInv = player:getInventory()
    if not playerInv then return nil end

    -- Build 42.20 uses item IDs for MP-safe inventory reconciliation.
    if playerInv.getItemById then
        return playerInv:getItemById(itemId)
    end

    local it = playerInv:getItems()
    for i = 0, it:size() - 1 do
        local item = it:get(i)
        if item and item:getID() == itemId then
            return item
        end
    end
    return nil
end

function AutoMechanics.getAnyItemOnPlayerThatMatchesThatPart(player, part)
    local typeToItem = VehicleUtils.getItems(player:getPlayerNum())
    -- among all possible items that can be installed on that part
    for i=0,part:getItemType():size() - 1 do
        local name = part:getItemType():get(i);
        local item = instanceItem(name);
        if item then name = item:getName(); end
        --if any type is owned by the player
        if typeToItem[part:getItemType():get(i)] then
            for j,v in ipairs(typeToItem[part:getItemType():get(i)]) do
                -- A broken part may still be waiting for its server-authoritative
                -- floor transfer in MP. Never select it for re-installation.
                if v and not v:isBroken() then
                    return v;--return first valid item met
                end
            end
        end
    end
    return nil
end

local function transferActionContainsItemDrop(action, itemId)
    if not action or itemId == nil then return false end
    if not action.destContainer or action.destContainer:getType() ~= "floor" then return false end

    if action.item and action.item:getID() == itemId then
        return true
    end

    if action.queueList then
        for _, queued in ipairs(action.queueList) do
            if queued.items then
                for _, queuedItem in ipairs(queued.items) do
                    if queuedItem and queuedItem:getID() == itemId then
                        return true
                    end
                end
            end
        end
    end

    return false
end

function AutoMechanics.findInventoryDropAction(player, itemId)
    if not player or itemId == nil or not ISTimedActionQueue then return nil end

    local queue = ISTimedActionQueue.getTimedActionQueue and ISTimedActionQueue.getTimedActionQueue(player) or nil
    if not queue then return nil end

    if transferActionContainsItemDrop(queue.current, itemId) then
        return queue.current
    end

    if queue.queue then
        for _, action in ipairs(queue.queue) do
            if transferActionContainsItemDrop(action, itemId) then
                return action
            end
        end
    end

    return nil
end

function AutoMechanics.isInventoryDropQueued(player, itemId)
    return AutoMechanics.findInventoryDropAction(player, itemId) ~= nil
end

function AutoMechanics.findNearbyWorldItemById(player, itemId)
    if not player or itemId == nil then return nil end

    local px = math.floor(player:getX())
    local py = math.floor(player:getY())
    local pz = math.floor(player:getZ())

    for dy = -1, 1 do
        for dx = -1, 1 do
            local square = getCell():getGridSquare(px + dx, py + dy, pz)
            if square then
                local worldObjects = square:getWorldObjects()
                for i = 0, worldObjects:size() - 1 do
                    local worldObject = worldObjects:get(i)
                    local item = worldObject and worldObject:getItem() or nil
                    if item and item:getID() == itemId then
                        return item
                    end
                end
            end
        end
    end

    return nil
end

AutoMechanics.pendingInventoryDrops = AutoMechanics.pendingInventoryDrops or {}

local function makePendingDropKey(player, itemId)
    if not player or itemId == nil then return nil end
    return tostring(player:getPlayerNum()) .. ":" .. tostring(itemId)
end

local function ensurePendingDropTick()
    Events.OnTick.Remove(AutoMechanics.OnPendingInventoryDropsTick)
    Events.OnTick.Add(AutoMechanics.OnPendingInventoryDropsTick)
end

function AutoMechanics.finishPendingInventoryDrop(player, itemId, reason)
    local key = makePendingDropKey(player, itemId)
    if not key then return end

    local pending = AutoMechanics.pendingInventoryDrops[key]
    AutoMechanics.pendingInventoryDrops[key] = nil

    if ISInventoryPage then
        ISInventoryPage.renderDirty = true
    end

    if pending and pending.continueTraining
            and AutoMechanics.onAutoMechanicsTrain_started
            and AutoMechanics.jobOrganisation
            and AutoMechanics.jobOrganisation.player == player
            and AutoMechanics.jobOrganisation.waitingForInventoryDropId == itemId then
        AutoMechanics.jobOrganisation.waitingForInventoryDropId = nil

        if AutoMechanics.getVerbose() then
            print("AutoMechanics floor transfer confirmed for item " .. tostring(itemId)
                .. " reason=" .. tostring(reason) .. ". Scheduling next job.")
        end

        -- The inventory transaction itself is complete now.  The adaptive wait is
        -- only a post-transaction reconciliation buffer for vehicle/UI state.
        AutoMechanics.scheduleNextJob(AutoMechanics.getAdaptiveWaitMs())
    end

    if next(AutoMechanics.pendingInventoryDrops) == nil then
        Events.OnTick.Remove(AutoMechanics.OnPendingInventoryDropsTick)
    end
end

function AutoMechanics.onInventoryDropTransferComplete(player, itemId)
    AutoMechanics.finishPendingInventoryDrop(player, itemId, "transaction_complete")
end

function AutoMechanics.dropItem(player, invItem, onComplete, itemIdForCallback)
    if not player or not invItem then return false end
    if not ISInventoryPage or not ISInventoryPage.GetFloorContainer then return false end
    if not ISInventoryTransferUtil or not ISInventoryTransferUtil.newInventoryTransferAction then return false end

    local sourceContainer = invItem:getContainer()
    if not sourceContainer then return false end

    -- Build 42.20 MP must use the vanilla inventory transaction path. Directly
    -- removing the client item and spawning a world item can leave a ghost item
    -- on the server and stale carried weight on the client.
    if not sourceContainer:isInCharacterInventory(player) then
        return false
    end

    local floorContainer = ISInventoryPage.GetFloorContainer(player:getPlayerNum())
    if not floorContainer then return false end

    local existingAction = AutoMechanics.findInventoryDropAction(player, invItem:getID())
    if existingAction then
        -- Do not start a second transfer for the same item.  The pending-drop
        -- watcher will confirm the world item once the existing action finishes.
        return true
    end

    invItem:setJobDelta(0.0)

    local action = ISInventoryTransferUtil.newInventoryTransferAction(
        player,
        invItem,
        sourceContainer,
        floorContainer,
        10
    )
    if not action then return false end

    if onComplete and action.setOnComplete then
        action:setOnComplete(onComplete, player, itemIdForCallback or invItem:getID())
    end

    ISTimedActionQueue.add(action)
    return true
end

local function tryQueuePendingDrop(key, pending)
    local player = pending.player
    local itemId = pending.itemId

    -- If the server/vanilla already put the part on the floor (for example due
    -- to capacity handling), there is nothing left to transfer.
    local worldItem = AutoMechanics.findNearbyWorldItemById(player, itemId)
    local inventoryItem = AutoMechanics.getInventoryItem(player, itemId)

    if worldItem and not inventoryItem and not AutoMechanics.isInventoryDropQueued(player, itemId) then
        AutoMechanics.finishPendingInventoryDrop(player, itemId, "already_on_floor")
        return true
    end

    if inventoryItem then
        if AutoMechanics.dropItem(player, inventoryItem, AutoMechanics.onInventoryDropTransferComplete, itemId) then
            pending.phase = "queued"
            return true
        end
    end

    return false
end

function AutoMechanics.OnPendingInventoryDropsTick()
    -- Copy keys because callbacks may remove entries while a transfer finishes.
    local keys = {}
    for key, _ in pairs(AutoMechanics.pendingInventoryDrops) do
        table.insert(keys, key)
    end

    for _, key in ipairs(keys) do
        local pending = AutoMechanics.pendingInventoryDrops[key]
        if pending then
            local player = pending.player
            local itemId = pending.itemId

            if pending.phase == "queued" then
                -- The normal path is the transfer action's onComplete callback.
                -- This fallback also handles an already-existing/manual drop action
                -- to which Auto Mechanics could not attach its callback.
                local queued = AutoMechanics.isInventoryDropQueued(player, itemId)
                local inventoryItem = AutoMechanics.getInventoryItem(player, itemId)
                local worldItem = AutoMechanics.findNearbyWorldItemById(player, itemId)

                if not queued and not inventoryItem and worldItem then
                    AutoMechanics.finishPendingInventoryDrop(player, itemId, "floor_reconciled")
                    pending = nil
                end
            else
                tryQueuePendingDrop(key, pending)
                pending = AutoMechanics.pendingInventoryDrops[key]
            end

            if pending then
                if getTimestampMs() >= (pending.deadlineMs or 0) then
                    AutoMechanics.pendingInventoryDrops[key] = nil

                    if AutoMechanics.getVerbose() then
                        print("AutoMechanics could not confirm floor transfer for item " .. tostring(itemId))
                    end

                    -- Continuing after an unconfirmed MP inventory transaction is
                    -- exactly what can create ghost items.  Stop safely and expose
                    -- the Continue option instead of risking another mechanics job.
                    if pending.continueTraining
                            and AutoMechanics.onAutoMechanicsTrain_started
                            and AutoMechanics.jobOrganisation
                            and AutoMechanics.jobOrganisation.waitingForInventoryDropId == itemId then
                        AutoMechanics.jobOrganisation.waitingForInventoryDropId = nil
                        AutoMechanics.saveResumeJob("inventory_drop_timeout")
                        AutoMechanics.StopMechanicsTrain(nil, false)
                    end
                end
            end
        end
    end

    if next(AutoMechanics.pendingInventoryDrops) == nil then
        Events.OnTick.Remove(AutoMechanics.OnPendingInventoryDropsTick)
    end
end

function AutoMechanics.queueInventoryDropById(player, itemId, continueTraining)
    if not player or itemId == nil or itemId == -1 then return false end

    local key = makePendingDropKey(player, itemId)
    if not key then return false end

    local pending = AutoMechanics.pendingInventoryDrops[key]
    if not pending then
        pending = {
            player = player,
            itemId = itemId,
            deadlineMs = getTimestampMs() + AutoMechanics.getInventoryDropTimeoutMs(),
            phase = "waiting_item",
            continueTraining = continueTraining == true,
        }
        AutoMechanics.pendingInventoryDrops[key] = pending
    elseif continueTraining == true then
        pending.continueTraining = true
        pending.deadlineMs = math.max(pending.deadlineMs or 0, getTimestampMs() + AutoMechanics.getInventoryDropTimeoutMs())
    end

    if continueTraining == true
            and AutoMechanics.onAutoMechanicsTrain_started
            and AutoMechanics.jobOrganisation
            and AutoMechanics.jobOrganisation.player == player then
        AutoMechanics.jobOrganisation.waitingForInventoryDropId = itemId
    end

    tryQueuePendingDrop(key, pending)
    ensurePendingDropTick()
    return true
end

