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

-- To Do List under The Order keeps vanilla's shared 'to_do' queue, but only real cards draw
-- from it: create_card and copy_card set MPAPI.making_real_card (card_creation.lua). Cards made
-- only to be shown (collection, avatars, Lobby Info) are built with Card() and use 'false_to_do',
-- which is what vanilla's 'title' check means to do; that check never works, as set_ability
-- runs before the card has an area.
function MPAPI.to_do_seed_key()
	return MPAPI.making_real_card and 'to_do' or 'false_to_do'
end

-- A new To Do List's hand: one pick from the sorted list. Steamodded's placeholder hand is
-- ignored; vanilla's loop rerolls when it picks the placeholder, and the placeholder differs
-- between operating systems, so that extra pick happened on one side only.
function MPAPI.to_do_new_hand()
	return pseudorandom_element(MPAPI.sorted_hand_list(), pseudoseed(MPAPI.to_do_seed_key()))
end
