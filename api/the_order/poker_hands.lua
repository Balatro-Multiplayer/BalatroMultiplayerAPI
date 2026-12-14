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

-- To Do List in a lobby: pick from the sorted list, once per new card (vanilla's loop would
-- reroll against Steamodded's placeholder hand). Outside a lobby these return nil and vanilla picks.
local function synced()
	return MPAPI.should_use_the_order() or MPAPI.get_current_lobby()
end

function MPAPI.to_do_new_hand(card)
	if not synced() then
		return
	end
	-- Under The Order only real cards (card_creation.lua) take a pick: vanilla's 'title' check for
	-- cards that are only shown never fires. Without The Order, vanilla's key is kept.
	local key
	if MPAPI.should_use_the_order() then
		key = MPAPI.making_real_card and 'to_do' or 'false_to_do'
	else
		key = (card.area and card.area.config.type == 'title') and 'false_to_do' or 'to_do'
	end
	return pseudorandom_element(MPAPI.sorted_hand_list(), pseudoseed(key))
end

function MPAPI.to_do_reset_hand(current_hand)
	if synced() then
		return pseudorandom_element(MPAPI.sorted_hand_list(current_hand), pseudoseed('to_do'))
	end
end
