AutoMechanics = AutoMechanics or {}

--AutoMechanics.ModKey, 
function AutoMechanics.OnServerCommand(mod, command, args)
    if AutoMechanics.getVerbose() then print("AutoMechanics.OnServerCommand("..mod.." , "..command.." , args?)") end
    if mod ~= AutoMechanics.ModKey then return end
    
    if command == AutoMechanics.MechanicActionSilentFailKey then
        local player = getSpecificPlayer(0)
        local state = player and AutoMechanics.peekState(player)

        if state and state.started and state.jobOrganisation then
            if AutoMechanics.getVerbose() then print("AutoMechanics.OnServerCommand("..mod.." , "..command..") Forward silent failure.") end
            AutoMechanics.OnMechanicActionDone(player,false)--all other params to nil
        else
            if AutoMechanics.getVerbose() then print("AutoMechanics.OnServerCommand("..mod.." , "..command.." ) DISCARD silent failure. Started="..tostring(state and state.started and 'true' or 'false')) end
        end
    elseif command == "xpCooldownResult" then
        AutoMechanics.onXpCooldownResult(args)
    end
end

Events.OnServerCommand.Add(AutoMechanics.OnServerCommand);