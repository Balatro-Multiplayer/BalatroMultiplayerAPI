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

-- Hand for a new To Do List in a synced run; nil means vanilla picks. One pick, so Steamodded's
-- placeholder hand can't cause a reroll. Cards only shown (collection, Lobby Info) draw from
-- 'false_to_do', as vanilla's 'title' check intends; that check never fires, because
-- set_ability runs before the card has an area.
function MPAPI.to_do_new_hand()
	if MPAPI.in_synced_run() then
		return pseudorandom_element(MPAPI.sorted_hand_list(), pseudoseed(MPAPI.making_real_card and 'to_do' or 'false_to_do'))
	end
end

-- End-of-round hand in a synced run, never the current one; nil means vanilla picks.
function MPAPI.to_do_reset_hand(current_hand)
	if MPAPI.in_synced_run() then
		return pseudorandom_element(MPAPI.sorted_hand_list(current_hand), pseudoseed('to_do'))
	end
end

-- Orbital tag's hand in a synced run; nil means vanilla picks. The same 'orbital' pick as
-- vanilla, from the sorted list. Mods with their own blind choice screen (PvP) call this too.
function MPAPI.orbital_hand()
	if MPAPI.in_synced_run() then
		return pseudorandom_element(MPAPI.sorted_hand_list(), pseudoseed('orbital'))
	end
end
