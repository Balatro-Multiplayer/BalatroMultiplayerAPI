-- To Do List. In a synced run (The Order or a lobby), a new card takes one pick from G.handlist
-- order, and only cards from create_card, copy_card and add_joker draw from 'to_do'. Otherwise
-- vanilla picks.
-- Run from the MPAPI root: luajit tests/to_do_list_order_test.lua
local order, lobby = true, true
MPAPI = {
	_internal = {},
	is_layer_active = function(layer)
		return layer == 'the_order' and order
	end,
	get_current_lobby = function()
		return lobby and {} or nil
	end,
}
SMODS = {
	is_poker_hand_visible = function(hand)
		return G.GAME.hands[hand].visible
	end,
}
local calls = {}
function pseudoseed(key)
	calls[key] = (calls[key] or 0) + 1
	return (calls[key] * 0.37) % 1
end
function pseudorandom_element(list, seed)
	return list[math.floor(seed * #list) + 1]
end
function create_card()
	return MPAPI.to_do_new_hand()
end
function copy_card()
	return MPAPI.to_do_new_hand()
end
function add_joker()
	return MPAPI.to_do_new_hand()
end
dofile('api/the_order/gates.lua')
dofile('api/the_order/poker_hands.lua')
dofile('api/the_order/card_creation.lua')

local function game()
	calls = {}
	G = {
		handlist = { 'Straight Flush', 'Four of a Kind', 'Full House', 'Flush', 'Straight', 'Pair' },
		GAME = { hands = {}, round_resets = { ante = 2 } },
	}
	for _, hand in ipairs(G.handlist) do
		G.GAME.hands[hand] = { visible = hand ~= 'Flush' }
	end
end

game()
assert(#MPAPI.sorted_hand_list('Pair') == 4, 'the list skips hidden hands and the current hand')
local first, second = create_card('Joker'), create_card('Joker')
assert(calls.to_do == 2, 'each real card takes exactly one pick')
assert(first ~= second, 'two real cards take different picks')
assert(not MPAPI.making_real_card, 'create_card clears the flag')

game()
copy_card()
assert(calls.to_do == 1 and not MPAPI.making_real_card, 'a copy spends a to_do pick, as in vanilla')
add_joker()
assert(calls.to_do == 2 and not MPAPI.making_real_card, "a challenge's starting joker spends a to_do pick")

game()
MPAPI.to_do_new_hand()
assert(calls.to_do == nil and calls.false_to_do == 1, 'a card made only to be shown uses false_to_do')
assert(create_card('Joker') == first, 'a shown card does not move the real queue')

order = false
game()
assert(create_card('Joker') == first, 'without The Order, a lobby picks from the same list')
assert(calls.to_do == 1, 'without The Order, a real card takes one pick')
MPAPI.to_do_new_hand()
assert(calls.to_do == 1 and calls.false_to_do == 1, 'without The Order, a shown card uses false_to_do')
assert(MPAPI.to_do_reset_hand('Pair') ~= 'Pair', 'a reset in a lobby skips the current hand')

lobby = false
assert(MPAPI.to_do_new_hand() == nil, 'outside a lobby, vanilla picks a new hand')
assert(MPAPI.to_do_reset_hand('Pair') == nil, 'outside a lobby, vanilla picks a reset')
print('to_do_list_order_test: passed')
