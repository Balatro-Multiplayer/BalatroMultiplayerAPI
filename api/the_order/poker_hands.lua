-- Visible poker hands in hand order, without current_hand. A pick from this list does not
-- depend on pairs() order, so both players get the same hand.
function MPAPI.sorted_hand_list(current_hand)
	if not current_hand then current_hand = 'NULL' end
	local _poker_hands = {}
	local done = false
	local order = 1
	while not done do
		done = true
		for k, v in pairs(G.GAME.hands) do
			if v.order == order then
				order = order + 1
				done = false
				if v.visible and k ~= current_hand then _poker_hands[#_poker_hands + 1] = k end
			end
		end
	end
	return _poker_hands
end

-- To Do List's hand under The Order, like Ancient Joker's suit: from a seed fixed by the
-- round, read without advancing any queue, so a card that is only shown can't move it.
function MPAPI.to_do_hand(current_hand)
	local resets = G.GAME.round_resets
	local round = (resets.mp_real_ante or resets.ante) .. (G.GAME.blind_on_deck or '')
	return pseudorandom_element(MPAPI.sorted_hand_list(current_hand), pseudoseed('to_do' .. round, G.GAME.pseudorandom.seed))
end
