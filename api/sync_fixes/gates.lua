-- Opening Lobby Info can draw cards even before a run starts. Include local
-- lobbies too, so practice, replay and rejoin use the same picks as live play.
function MPAPI.should_apply_sync_fixes()
	return MPAPI.should_use_the_order() or MPAPI.get_current_lobby() ~= nil
end
