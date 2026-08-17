local keyEscape = Keyboard.KEY_ESCAPE
function AutoMechanics.OnKeyStartPressed(key)
    -- OnKeyStartPressed doesn't tell us which local player pressed the key, and in
    -- split-screen only one player uses the keyboard: that's always player index 0.
    local player = getSpecificPlayer(0)
    if not player then return end

    local state = AutoMechanics.peekState(player)
    if not state or not state.started then return end

    if key == keyEscape then
        AutoMechanics.StopMechanicsTrain(player, nil, nil, "esc_key")
        return
    end

    if getCore():isKey("Normal Speed", key) then
        AutoMechanics.setJobTimeSpeed(player, 1)
    elseif getCore():isKey("Fast Forward x1", key) then
        AutoMechanics.setJobTimeSpeed(player, 5)
    elseif getCore():isKey("Fast Forward x2", key) then
        AutoMechanics.setJobTimeSpeed(player, 20)
    elseif getCore():isKey("Fast Forward x3", key) then
        AutoMechanics.setJobTimeSpeed(player, 40)
    end
end

Events.OnKeyStartPressed.Add(AutoMechanics.OnKeyStartPressed)
Events.OnMechanicActionDone.Add(AutoMechanics.OnMechanicActionDone);
