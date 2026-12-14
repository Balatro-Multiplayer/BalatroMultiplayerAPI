-- Visible poker hands in hand order, without current_hand. Unlike pairs() over G.GAME.hands,
-- G.handlist has the same order on every platform, so both players get the same hand.
function MPAPI.sorted_hand_list(current_hand)
	local hands = {}
	for _, hand in ipairs(G.handlist) do
		if hand ~= current_hand and SMODS.is_poker_hand_visible(hand) then
			hands[#hands + 1] = hand
		end
	end
	return hands
end

-- To Do List in a synced run (MPAPI.in_synced_run). A new card takes one pick from the sorted
-- list (so Steamodded's placeholder hand can't cause a reroll), and only real cards
-- (card_creation.lua) draw from 'to_do': vanilla's 'title' check means to skip cards that are
-- only shown, but set_ability runs before the card has an area, so it never fires. Outside a
-- synced run these return nil and vanilla picks.
function MPAPI.to_do_new_hand()
	if MPAPI.in_synced_run() then
		return pseudorandom_element(MPAPI.sorted_hand_list(), pseudoseed(MPAPI.making_real_card and 'to_do' or 'false_to_do'))
	end
end

function MPAPI.to_do_reset_hand(current_hand)
	if MPAPI.in_synced_run() then
		return pseudorandom_element(MPAPI.sorted_hand_list(current_hand), pseudoseed('to_do'))
	end
end
