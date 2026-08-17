AutoMechanics = AutoMechanics or {}


function AutoMechanics.gameSpeedMultiplierToGameSpeed(multiplier)
    if multiplier == 40 then return 4 end
    if multiplier == 20 then return 3 end
    if multiplier == 5 then return 2 end
    if multiplier ~= 1 then print ("AutoMechanics.gameSpeedMultiplierToGameSpeed set speed 1 for multiplier "..tostring(multiplier or "nil")) end
    return 1
end

function AutoMechanics.getConditionLossPercentage(player, part)--returns 0 when part condition cannot decrease on install/uninstall action.
    local installTable = part:getTable('uninstall')
    if not installTable then
        installTable = part:getTable('install')--some mods break install table but not uninstall one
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

function AutoMechanics.getInventoryItem(player, itemId)--returns the item only if it is in player main inventory (not recursing into bags-in-bags)
    return player:getInventory():getItemWithID(itemId)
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
                return v;--return first valid item met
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

                    if not chr:isRecipeKnown(recipe) then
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
