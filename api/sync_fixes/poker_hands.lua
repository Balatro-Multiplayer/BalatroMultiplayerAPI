-- The same roll can land on different hands if each computer walks the hand
-- table with pairs(). Use the order players see in the hand list instead.
function MPAPI.sorted_hand_list(current_hand)
	local hands = {}
	for _, hand in ipairs(G.handlist) do
		if hand ~= current_hand and SMODS.is_poker_hand_visible(hand) then
			hands[#hands + 1] = hand
		end
	end
	return hands
end

-- A nil result tells the caller to use the game's original pick.
local function pick_hand(key, current_hand)
	if not MPAPI.should_apply_sync_fixes() then return nil end
	return pseudorandom_element(MPAPI.sorted_hand_list(current_hand), pseudoseed(key))
end

-- Viewing a To Do List in the collection or as an avatar must not spend
-- the next hand a player would get in the shop.
function MPAPI.to_do_new_hand()
	return pick_hand(MPAPI.making_real_card and 'to_do' or 'false_to_do')
end

-- At the end of the round, To Do List must change hands.
function MPAPI.to_do_reset_hand(current_hand)
	return pick_hand('to_do', current_hand)
end

-- Vanilla, Steamodded and PvP can each create an Orbital tag.
function MPAPI.orbital_hand()
	return pick_hand('orbital')
end
