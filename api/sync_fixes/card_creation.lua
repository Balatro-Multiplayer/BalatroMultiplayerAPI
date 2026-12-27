-- To Do List picks a hand before the card has an area, so it can't tell a shop
-- card from a Lobby Info avatar. Mark the paths that create cards for play.
local function as_real_card(make)
	return function(...)
		-- A card can create another card before it finishes setting up.
		local previous = MPAPI.making_real_card
		MPAPI.making_real_card = true
		local card = make(...)
		MPAPI.making_real_card = previous
		return card
	end
end

create_card = as_real_card(create_card)
copy_card = as_real_card(copy_card) -- Vanilla rolls once before copying the original hand.
add_joker = as_real_card(add_joker) -- Includes a challenge's starting jokers.
