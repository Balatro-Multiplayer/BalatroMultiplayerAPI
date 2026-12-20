-- Draws from every boss the ante allows and skips those this player may not get, so a boss
-- reroll doesn't shrink the pool and move later bosses.
function MPAPI.order_boss(all, allowed)
	local boss
	repeat
		boss = pseudorandom_element(all, pseudoseed('boss' .. G.GAME.round_resets.ante))
	until allowed[boss]
	return boss
end
