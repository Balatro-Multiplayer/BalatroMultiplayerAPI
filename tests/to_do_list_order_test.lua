-- To Do List. Under The Order, real cards (create_card, copy_card) take one pick each from the
-- shared 'to_do' queue and cards made only to be shown never touch it. In any lobby the pick
-- doesn't depend on hand-table order; outside one, vanilla is untouched.
-- Run from the MPAPI root: luajit tests/to_do_list_order_test.lua
local order, lobby = true, true
MPAPI = {
	should_use_the_order = function()
		return order
	end,
	get_current_lobby = function()
		return lobby and {} or nil
	end,
}
local card = {}
local calls = {}
function pseudoseed(key)
	calls[key] = (calls[key] or 0) + 1
	return (calls[key] * 0.37) % 1
end
function pseudorandom_element(list, seed)
	return list[math.floor(seed * #list) + 1]
end
function create_card()
	return MPAPI.to_do_new_hand(card)
end
function copy_card()
	return MPAPI.to_do_new_hand(card)
end
dofile('api/the_order/poker_hands.lua')
dofile('api/the_order/card_creation.lua')

local NAMES = { 'Straight Flush', 'Four of a Kind', 'Full House', 'Flush', 'Straight', 'Pair' }
local function game(order)
	calls = {}
	G = { GAME = { hands = {}, round_resets = { ante = 2 } } }
	for _, i in ipairs(order) do
		G.GAME.hands[NAMES[i]] = { order = i, visible = true }
	end
end

game({ 1, 2, 3, 4, 5, 6 })
local first, second = create_card('Joker'), create_card('Joker')
assert(calls.to_do == 2, 'each real card takes exactly one pick')
assert(first ~= second, 'two real cards take different picks')
assert(not MPAPI.making_real_card, 'create_card resets the flag')

game({ 1, 2, 3, 4, 5, 6 })
MPAPI.to_do_new_hand(card)
assert(calls.to_do == nil and calls.false_to_do == 1, 'a card made only to be shown uses false_to_do')
assert(create_card('Joker') == first, 'a shown card does not move the real queue')

game({ 1, 2, 3, 4, 5, 6 })
copy_card()
assert(calls.to_do == 1 and not MPAPI.making_real_card, 'copy_card is a real card')

game({ 6, 5, 4, 3, 2, 1 })
assert(create_card('Joker') == first, 'another hand-table order gives the same hand')

order = false
game({ 6, 5, 4, 3, 2, 1 })
assert(MPAPI.to_do_new_hand(card) == first, 'without The Order, a lobby still gets the same hand on any order')
assert(calls.to_do == 1, "without The Order, a new card takes one pick from vanilla's to_do queue")
assert(MPAPI.to_do_reset_hands('vanilla', 'Pair')[1] == 'Straight Flush', 'a reset in a lobby picks from the sorted list')

lobby = false
assert(MPAPI.to_do_new_hand(card) == nil, 'outside a lobby, vanilla picks')
assert(MPAPI.to_do_reset_hands('vanilla', 'Pair') == 'vanilla', "outside a lobby, a reset uses vanilla's list")
print('to_do_list_order_test: passed')
