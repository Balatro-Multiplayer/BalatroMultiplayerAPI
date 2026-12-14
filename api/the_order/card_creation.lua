-- Credit to @MathIsFun_ for creating TheOrder, which this hook is a modified copy of.
-- Patches card creation to not be ante-based and use a single pool for every type/rarity.
local _cc = create_card
function create_card(_type, area, legendary, _rarity, skip_materialize, soulable, forced_key, key_append)
	if MPAPI.should_use_the_order() then
		local a = G.GAME.round_resets.ante
		G.GAME.round_resets.ante = 0
		G.GAME.round_resets.mp_real_ante = a
		if _type == 'Tarot' or _type == 'Planet' or _type == 'Spectral' then
			if area == G.pack_cards then
				key_append = _type .. '_pack'
			else
				key_append = _type
			end
		elseif not (_type == 'Base' or _type == 'Enhanced') then
			if key_append == 'jud' and G.GAME.modifiers.enable_eternals_in_shop then
				_rarity = pseudorandom('order_jud_rarity')
			end
			key_append = nil
		end
		MPAPI.making_real_card = true -- see MPAPI.to_do_new_hand
		local c = _cc(_type, area, legendary, _rarity, skip_materialize, soulable, forced_key, key_append)
		MPAPI.making_real_card = nil
		G.GAME.round_resets.ante = a
		G.GAME.round_resets.mp_real_ante = nil
		return c
	end
	return _cc(_type, area, legendary, _rarity, skip_materialize, soulable, forced_key, key_append)
end

-- Copies and a challenge's starting jokers are real cards too: vanilla spends a To Do List pick
-- on each, even though a copy then takes the original's hand.
local function as_real_card(make)
	return function(...)
		MPAPI.making_real_card = true
		local c = make(...)
		MPAPI.making_real_card = nil
		return c
	end
end
copy_card = as_real_card(copy_card)
add_joker = as_real_card(add_joker)
