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

-- To Do List. In a lobby, both players must pick from the same list in the same order, and a
-- new card must take exactly one pick. Outside a lobby nothing changes.
local function to_do_synced()
	return MPAPI.should_use_the_order() or MPAPI.get_current_lobby() ~= nil
end

-- The queue a new To Do List draws from. Without The Order it is vanilla's. Under The Order only
-- real cards draw from 'to_do': create_card and copy_card set MPAPI.making_real_card
-- (card_creation.lua). Cards made only to be shown (collection, avatars, Lobby Info) are built
-- with Card() and use 'false_to_do', which is what vanilla's 'title' check means to do; that
-- check never works, as set_ability runs before the card has an area.
function MPAPI.to_do_seed_key(card)
	if MPAPI.should_use_the_order() then return MPAPI.making_real_card and 'to_do' or 'false_to_do' end
	return (card.area and card.area.config.type == 'title') and 'false_to_do' or 'to_do'
end

-- A new To Do List's hand in a lobby, or nil outside one (vanilla's loop then picks). One pick
-- from the sorted list. Steamodded's placeholder hand is ignored: vanilla's loop rerolls when it
-- picks the placeholder, which differs between operating systems, and real vanilla has no
-- placeholder to reroll against.
function MPAPI.to_do_new_hand(card)
	if not to_do_synced() then return nil end
	return pseudorandom_element(MPAPI.sorted_hand_list(), pseudoseed(MPAPI.to_do_seed_key(card)))
end

-- The list a To Do List reset picks from: sorted in a lobby, vanilla's otherwise.
function MPAPI.to_do_reset_hands(vanilla_hands, current_hand)
	if not to_do_synced() then return vanilla_hands end
	return MPAPI.sorted_hand_list(current_hand)
end
