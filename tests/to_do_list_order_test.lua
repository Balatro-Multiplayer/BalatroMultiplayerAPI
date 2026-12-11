-- MPAPI.to_do_hand: the same round gives the same hand on any hand-table order, and asking
-- never advances a seed queue. Run from the MPAPI root: luajit tests/to_do_list_order_test.lua
MPAPI = {}
local advanced = false
function pseudoseed(key, predict_seed)
	advanced = advanced or not predict_seed
	local n = 0
	for c in (key .. predict_seed):gmatch('.') do n = (n * 31 + c:byte()) % 1000003 end
	return n / 1000003
end
function pseudorandom_element(list, seed) return list[math.floor(seed * #list) + 1] end
dofile('api/the_order/poker_hands.lua')

local NAMES = { 'Straight Flush', 'Four of a Kind', 'Full House', 'Flush', 'Straight', 'Pair' }
local function game(order)
	G = { GAME = { hands = {}, round_resets = { ante = 2 }, blind_on_deck = 'Big', pseudorandom = { seed = 'ABC' } } }
	for _, i in ipairs(order) do G.GAME.hands[NAMES[i]] = { order = i, visible = true } end
end

game({ 1, 2, 3, 4, 5, 6 })
local hand = MPAPI.to_do_hand()
assert(MPAPI.to_do_hand() == hand, 'asking twice gives the same hand')
game({ 6, 5, 4, 3, 2, 1 })
assert(MPAPI.to_do_hand() == hand, 'another hand-table order gives the same hand')
assert(MPAPI.to_do_hand(hand) ~= hand, 'a reset skips the current hand')
assert(not advanced, 'no seed queue advanced')
print('to_do_list_order_test: passed')
