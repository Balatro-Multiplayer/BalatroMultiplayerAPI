-- Draws from every boss the ante allows and skips those this player may not get. A reroll then
-- only changes a later boss when that draw is the rerolled one, instead of shrinking the pool
-- and moving about half of all later picks.
function MPAPI.order_boss(all, allowed)
	local boss
	repeat
		boss = pseudorandom_element(all, pseudoseed('boss' .. G.GAME.round_resets.ante))
	until allowed[boss]
	return boss
end
