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

function AutoMechanics.getConditionLossPercentage(player, part)--returns the failure percentage, or nil if the part cannot be safely evaluated.
    --Vanilla's own ISInstallVehiclePart:complete() and ISUninstallVehiclePart:complete() both
    --roll success against the "install" table's skills unconditionally, regardless of direction
    --("uninstall" is only ever read for its .complete() callback, never for the skill roll) and
    --without any nil-guard: a part with an "uninstall" table but no "install" table already
    --crashes vanilla's own uninstall action. So there is nothing safe to fall back to here; a
    --missing install table just means this part cannot be evaluated/trained.
    local installTable = part:getTable('install')
    if not installTable then
        if AutoMechanics.getVerbose() then print ("AutoMechanics.getConditionLossPercentage no install table, part not safely trainable"); end
        return nil
    end

    local perks = installTable.skills;
    local perksTable = VehicleUtils.getPerksTableForChr(perks, player)
    local success, failure = VehicleUtils.calculateInstallationSuccess(perks, player, perksTable);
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
    
    local isUninstallable = part:getItemType() and not part:getItemType():isEmpty() and part:getInventoryItem() and part:getTable('uninstall') and part:getCategory() ~= "nodisplay";
    local lossPercentage = isUninstallable and AutoMechanics.getConditionLossPercentage(player, part);--so we filter on perk level at start. we won't do it if we get the required level during that session.
    isUninstallable = isUninstallable and lossPercentage ~= nil and lossPercentage <= AutoMechanics.getConditionLossPercentageThreshold();--nil means vanilla itself cannot roll this part (no install table): never offer it for training
    local isUninstallableNow = isUninstallable and part:getVehicle():canUninstallPart(player, part)

    if isUninstallableNow then return 2; end--ok for main job list
    if isUninstallable then return 1; end--look for job dependency ? or maybe just reparse that table after each uninstall.
    return 0;--do not train on that part
end

function AutoMechanics.getInventoryItem(player, itemId)--returns the item only if it is in player main inventory (not recursing into bags-in-bags)
    if not player or itemId == nil or itemId == -1 then return nil end
    local playerInv = player:getInventory()
    if not playerInv then return nil end
    return playerInv:getItemWithID(itemId)
end

function AutoMechanics.dropBrokenItems(player)
    if not player then return end

    local playerInv = player:getInventory()
    if not playerInv then return end

    local items = playerInv:getItems()
    if not items then return end

    for i = items:size() - 1, 0, -1 do
        local item = items:get(i)
        if item and item:isBroken() then
            AutoMechanics.dropItem(player, item)
        end
    end
end

function AutoMechanics.dropItem(player, invItem)
    if not player or not invItem then return end

    local playerInv = player:getInventory()
    if not playerInv then return end
    if not playerInv:contains(invItem) then return end

    local floorContainer = ISInventoryPage.GetFloorContainer(player:getPlayerNum())
    if not floorContainer then return end

    ISTimedActionQueue.add(ISInventoryTransferAction:new(player, invItem, invItem:getContainer(), floorContainer, 10))
end

function AutoMechanics.getAnyItemOnPlayerThatMatchesThatPart(player, part)
    local typeToItem = VehicleUtils.getItems(player:getPlayerNum())
    -- among all possible items that can be installed on that part
    for i=0,part:getItemType():size() - 1 do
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

--tooltip helpers, shared by the menu-wiring and tire-inflate feature files
function AutoMechanics.getTextOrFallback(key, fallback)
    if getTextOrNull then
        local text = getTextOrNull(key)
        if text then return text end
    end

    return fallback
end

function AutoMechanics.buildToolTip(description, visible)
    local tooltip = ISToolTip:new()
    tooltip:initialise()
    tooltip:setVisible(visible ~= false)
    tooltip.description = description
    return tooltip
end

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
    return ""
end

function AutoMechanics.getTooltipLineThreshold()
    local clientThreshold = AutoMechanics.getConditionLossPercentageThresholdClient()
    local serverThreshold = AutoMechanics.getConditionLossPercentageThresholdServer()
    if serverThreshold < clientThreshold then
        return " <RGB:1,1,1>".. getText("Tooltip_chanceFailure") .. " " .. getText("UI_AutoMechanics_Tooltip_ThresholdServer", serverThreshold) .. " <LINE>";
    else
        return " <RGB:1,1,1>".. getText("Tooltip_chanceFailure") .. " " .. getText("UI_AutoMechanics_Tooltip_ThresholdClient", clientThreshold) .. " <LINE>";
    end
end

--tooltip text for the Train Mechanics / Uninstall All / Continue menu options: missing
--recipes/tools plus the current fail-chance threshold. Scans every part on the vehicle (not
--just the first one with a recipe requirement) so a recipe only needed by a later part isn't
--silently omitted; each distinct recipe is shown once.
function AutoMechanics.getTrainMechanicsTooltipDescription(chr, vehicle)
    local description = getText("Tooltip_craft_Needs") .. " : <LINE>"
    local shownRecipes = {}

    for i = 0, vehicle:getPartCount() - 1 do
        local part = vehicle:getPartByIndex(i)
        local keyvalues = part:getTable("uninstall")

        if keyvalues and keyvalues.recipes and keyvalues.recipes ~= "" then
            for _, recipe in ipairs(keyvalues.recipes:split(";")) do
                if not shownRecipes[recipe] then
                    shownRecipes[recipe] = true

                    -- isRecipeActuallyKnown ignores the "see unlearnt recipes" sandbox display
                    -- option, so this tooltip doesn't lie about a requirement being met.
                    if not chr:isRecipeActuallyKnown(recipe) then
                        description = description .. " <RED> " .. getText("Tooltip_vehicle_requireRecipe", getRecipeDisplayName(recipe)) .. " <LINE>"
                    else
                        description = description .. " <RGB:1,1,1> " .. getText("Tooltip_vehicle_requireRecipe", getRecipeDisplayName(recipe)) .. " <LINE>"
                    end
                end
            end
        end
    end

    description = description .. AutoMechanics.getTooltipLine(chr, "Screwdriver", ItemTag.SCREWDRIVER)
    description = description .. AutoMechanics.getTooltipLine(chr, "Wrench", ItemTag.WRENCH)
    description = description .. AutoMechanics.getTooltipLine(chr, "LugWrench", ItemTag.LUG_WRENCH)
    description = description .. AutoMechanics.getTooltipLine(chr, "Jack")
    description = description .. AutoMechanics.getTooltipLineThreshold()--inhibited B42.21

    return description
end

--Extra <RED> line(s) explaining why "Train Mechanics" is greyed out, for reasons NOT already
--covered by the recipe/tool/threshold lines above: every reachable part is on XP cooldown, or
--every remaining part is blocked behind another part that isn't reachable yet. Takes the
--result of AutoMechanics.analyzeTrainMechanicsAvailability (the exact same data the button's
--notAvailable flag is computed from) so this can never disagree with the button state.
function AutoMechanics.getTrainAvailabilityTooltipLine(availability)
    if not availability or availability.wouldDoAnything then return "" end

    if availability.anyAvailable then
        --jobListAvailable had entries, but the XP-cooldown filter emptied it: every reachable
        --part has already been trained recently. Find when the earliest one frees up.
        local earliestExpiry = nil
        for _, partIndex in ipairs(availability.jobListAvailable) do
            local part = availability.vehicle:getPartByIndex(partIndex)
            local expiry = AutoMechanics.getXpCooldownExpiry(availability.player, availability.vehicle, part)
            if expiry and (not earliestExpiry or expiry < earliestExpiry) then
                earliestExpiry = expiry
            end
        end

        if not earliestExpiry then return "" end

        local nowMs = getGameTime():getCalender():getTimeInMillis()
        local remainingMinutes = math.floor(math.max(0, earliestExpiry - nowMs) / 60000)
        local totalMinutes = getGameTime():getHour() * 60 + getGameTime():getMinutes() + remainingMinutes
        local hh = math.floor(totalMinutes / 60) % 24
        local mm = totalMinutes % 60

        return " <RED>" .. getText("UI_AutoMechanics_Tooltip_NoTrainingUntil", string.format("%02d:%02d", hh, mm)) .. " <LINE>"
    elseif availability.anyMaybe then
        --nothing is directly reachable, but some parts are blocked behind others (e.g. a tire
        --blocking a brake) - the recipe/tool lines above don't explain this case at all.
        return " <RED>" .. getText("UI_AutoMechanics_Tooltip_NoReachablePart") .. " <LINE>"
    end

    return "" --nothing uninstallable at all: already covered by the recipe/tool/threshold lines
end

--tooltip text for the "Inflate All Tires" context menu option.
function AutoMechanics.getInflateAllTiresTooltipDescription(tires, pump)
    if #tires == 0 then
        return ISVehicleMechanics.ghs .. getText("UI_AutoMechanics_Tooltip_AllTiresInflated")
    elseif not pump then
        return ISVehicleMechanics.bhs .. getText("Tooltip_craft_Needs") .. ": <LINE> " .. getItemDisplayName("Base.TirePump") .. " 0/1"
    else
        return ISVehicleMechanics.ghs .. getItemDisplayName("Base.TirePump") .. " 1/1 <LINE>"
            .. " <RGB:1,1,1>" .. getText("UI_AutoMechanics_Tooltip_TiresToInflate", tostring(#tires))
    end
end
