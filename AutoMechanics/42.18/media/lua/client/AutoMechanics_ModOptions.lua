require "AutoMechanics"

-- Storage array for all of our options
AutoMechanics.OPTIONS = {
    Verbose        = nil,
    EndPause       = nil,
    UntilSuccess   = nil,
    FailThreshold  = nil,
}

-- Hello! In this example, I'll be showing you all of the new Native ModOptions that is available to us!
-- I've tried to document all of the available options, and I recommend enabling the mod to check it out in action.
-- Settings are saved at: Zomboid\Lua\modOptions.ini
-- For translations, you can use `getText()` for each of the below options as well.  For this example, I opted to not.
local function ModOptions() 
    -- Create the options object! This is required when adding the new Mod Options
    --- "UNIQUEID" should be replaced with your own unique ID. Possibly best to just use your mod's ID
    -- create(UID, name)
    local id = "AutoMechanics"
    local options = PZAPI.ModOptions:create(id, getText("Sandbox_AutoMechanics"))
    -- addTickBox(ID, name, value, _tooltip)
    -- addSlider(ID, name, min, max, step, value, _tooltip)
    AutoMechanics.OPTIONS.FailThreshold = options:addSlider("0",  getText("UI_AutoMechanics_FailThreshold"), 0, 100, 1, 100, getText("UI_AutoMechanics_Tooltip_FailThreshold"))
    AutoMechanics.OPTIONS.EndPause      = options:addTickBox("1", getText("UI_AutoMechanics_EndPause"), false, getText("UI_AutoMechanics_Tooltip_EndPause"))
    AutoMechanics.OPTIONS.UntilSuccess  = options:addTickBox("2", getText("UI_AutoMechanics_UntilSuccess"), true, getText("UI_AutoMechanics_Tooltip_UntilSuccess"))
    AutoMechanics.OPTIONS.Verbose       = options:addTickBox("3", getText("UI_Verbose"), false, getText("UI_Tooltip_Verbose"))

    -- NOTE:
    --- You DO NOT have to store the items like I have.
    --- You can retrieve your `options` object at anytime by doing: 
    ------ local options = PZAPI.ModOptions:getOptions(id)
    
    --- You can retrieve each individual option by doing:
    ------ local option = options:getOption(ID)
    ------- Where "ID" is the ID of the option you want to get.
    -------- In the above exemple, doing options:getOption("2") would return the FailThreshold
end

ModOptions()



-- Build 42.20 MP inventory/mechanics updates are asynchronous. A fixed number
-- of OnTick cycles is unsafe for MP because its real duration changes with
-- client FPS, so multiplayer uses wall-clock milliseconds + live ping.
-- Singleplayer is synchronous and supports local fast-forward, so keep the
-- original lightweight 10-tick pacing there instead of imposing real-time waits.
local AUTO_MECHANICS_SP_WAIT_CYCLES = 10
local AUTO_MECHANICS_MP_MIN_WAIT_MS = 500
local AUTO_MECHANICS_MP_MAX_WAIT_MS = 3000
local AUTO_MECHANICS_MP_RESULT_MIN_MS = 2000
local AUTO_MECHANICS_MP_RESULT_MAX_MS = 6000

function AutoMechanics.getServerPingMs()
    if not isClient() then return 0 end
    if not getMPStatus then return nil end

    local ok, status = pcall(getMPStatus)
    if not ok or not status then return nil end

    local ping = tonumber(status.lastPing)
    if not ping or ping < 0 then return nil end
    return ping
end

function AutoMechanics.getSingleplayerWaitCycles()
    return AUTO_MECHANICS_SP_WAIT_CYCLES
end

function AutoMechanics.getAdaptiveWaitMs()
    -- SP scheduling is tick-based (see scheduleNextJob / OnTick).  Returning 0
    -- here keeps compatibility callers from accidentally adding a wall-clock
    -- delay to singleplayer.
    if not isClient() then
        return 0
    end

    local pingMs = AutoMechanics.getServerPingMs() or 0

    -- 500 ms corresponds to the observed safe local-host range and, unlike the
    -- former 30 OnTick cycles, is independent of client FPS. Add two measured
    -- RTTs for remote-server packet/reconciliation variance.
    local waitMs = AUTO_MECHANICS_MP_MIN_WAIT_MS + (pingMs * 2)
    waitMs = math.max(AUTO_MECHANICS_MP_MIN_WAIT_MS, waitMs)
    waitMs = math.min(AUTO_MECHANICS_MP_MAX_WAIT_MS, waitMs)

    if AutoMechanics.getVerbose and AutoMechanics.getVerbose() then
        print("AutoMechanics adaptive MP wait: ping=" .. tostring(pingMs) .. "ms delay=" .. tostring(waitMs) .. "ms")
    end

    return math.floor(waitMs + 0.5)
end

-- Compatibility for older Auto Mechanics extensions. SP uses the original
-- tick-style pacing; MP exposes an approximate 60-Hz equivalent of the adaptive
-- wall-clock delay.
function AutoMechanics.getAdaptiveWaitCycle()
    if not isClient() then
        return AutoMechanics.getSingleplayerWaitCycles()
    end
    return math.max(1, math.ceil((AutoMechanics.getAdaptiveWaitMs() / 1000) * 60))
end

function AutoMechanics.getWaitCycle()
    return AutoMechanics.getAdaptiveWaitCycle()
end

function AutoMechanics.getMechanicsResultWatchdogMs()
    if not isClient() then return AUTO_MECHANICS_MP_RESULT_MIN_MS end

    local pingMs = AutoMechanics.getServerPingMs() or 0
    local timeoutMs = AUTO_MECHANICS_MP_RESULT_MIN_MS + (pingMs * 4)
    return math.min(AUTO_MECHANICS_MP_RESULT_MAX_MS, math.max(AUTO_MECHANICS_MP_RESULT_MIN_MS, timeoutMs))
end

-- Compatibility alias for older code expecting the former tick value.
function AutoMechanics.getMechanicsResultWatchdogTicks()
    return math.max(1, math.ceil((AutoMechanics.getMechanicsResultWatchdogMs() / 1000) * 60))
end

function AutoMechanics.getInventoryDropTimeoutMs()
    local pingMs = AutoMechanics.getServerPingMs() or 0
    return 10000 + (pingMs * 4)
end

function AutoMechanics.getConditionLossPercentageThresholdServer()
    local serverThreshold = 100--singleplayer uses only the local ModOptions threshold
    if isClient() then
        serverThreshold = 0--strict MP fallback if the server predates this sandbox variable
        if SandboxVars and SandboxVars.AutoMechanics and SandboxVars.AutoMechanics.ConditionLossPercentageThreshold then
            serverThreshold = SandboxVars.AutoMechanics.ConditionLossPercentageThreshold--if the parameter exists, apply it. usefull for private servers that allow anyone to do anything.
        end
    end
    return serverThreshold
end

function AutoMechanics.getConditionLossPercentageThreshold()
    local clientThreshold = AutoMechanics.getConditionLossPercentageThresholdClient()
    local serverThreshold = AutoMechanics.getConditionLossPercentageThresholdServer()
    if AutoMechanics.getVerbose() then print ("Engine threshold. client="..clientThreshold.." server="..serverThreshold) end
    if serverThreshold < clientThreshold then
        return serverThreshold
    else
        return clientThreshold
    end
end

function AutoMechanics.getEndPause()
    return AutoMechanics.OPTIONS.EndPause and AutoMechanics.OPTIONS.EndPause:getValue() or false
end

function AutoMechanics.doUntilSuccess()
    return AutoMechanics.OPTIONS.UntilSuccess and AutoMechanics.OPTIONS.UntilSuccess:getValue() or false
end

function AutoMechanics.getConditionLossPercentageThresholdClient()
    return AutoMechanics.OPTIONS.FailThreshold and AutoMechanics.OPTIONS.FailThreshold:getValue() or 100
end

function AutoMechanics.getVerboseClient()
    return AutoMechanics.OPTIONS.Verbose and AutoMechanics.OPTIONS.Verbose:getValue() or false
end

