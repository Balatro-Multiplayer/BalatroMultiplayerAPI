-- Check which random queues To Do List and Orbital advance, with and without The Order.
-- luajit tests/to_do_list_sync_test.lua
local checks = 0
local function check(condition, message)
	checks = checks + 1
	assert(condition, message)
end

local order, lobby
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

-- Each key's queue gives the same numbers on every run, and counts its picks.
local calls
function pseudoseed(key)
	calls[key] = (calls[key] or 0) + 1
	return (calls[key] * 0.37) % 1
end
function pseudorandom_element(list, seed)
	return list[math.floor(seed * #list) + 1]
end

-- Stand-ins for the vanilla functions card_creation.lua wraps: each makes a To Do List.
function create_card(nested)
	if nested then copy_card() end
	return MPAPI.to_do_new_hand()
end
function copy_card()
	return MPAPI.to_do_new_hand()
end
function add_joker()
	return MPAPI.to_do_new_hand()
end
dofile('api/the_order/gates.lua')
dofile('api/sync_fixes/gates.lua')
dofile('api/sync_fixes/poker_hands.lua')
dofile('api/sync_fixes/card_creation.lua')
dofile('api/the_order/card_creation.lua')

-- A fresh run: Flush is hidden, every queue starts over.
local function new_run(with_order, in_lobby)
	order, lobby = with_order, in_lobby
	calls = {}
	G = {
		handlist = { 'Straight Flush', 'Four of a Kind', 'Full House', 'Flush', 'Straight', 'Pair' },
		GAME = { hands = {}, round_resets = { ante = 2 } },
	}
	for _, hand in ipairs(G.handlist) do
		G.GAME.hands[hand] = { visible = hand ~= 'Flush' }
	end
end

-- The list keeps hand order and leaves out hidden hands and the current one.
new_run(true, true)
local list = MPAPI.sorted_hand_list('Pair')
check(table.concat(list, ',') == 'Straight Flush,Four of a Kind,Full House,Straight', 'hand order, no hidden or current hand')

-- Each card made for a player takes exactly one 'to_do' pick.
new_run(true, true)
local first, second = create_card(), create_card()
check(calls.to_do == 2, 'one pick per new card')
check(first ~= second, 'the second card gets the next pick')
check(not MPAPI.making_real_card, 'create_card clears the flag')

-- Copies and a challenge's starting jokers spend a pick too, as in vanilla.
new_run(true, true)
copy_card()
check(calls.to_do == 1 and not MPAPI.making_real_card, 'a copy takes a pick')
add_joker()
check(calls.to_do == 2 and not MPAPI.making_real_card, "a challenge's starting joker takes a pick")

-- A card only shown (collection, Lobby Info) leaves the real queue alone.
new_run(true, true)
MPAPI.to_do_new_hand()
check(calls.to_do == nil and calls.false_to_do == 1, 'a shown card draws from false_to_do')
check(create_card() == first, 'the next real card gets the same hand as without the shown card')

-- Without The Order, a lobby gets the same picks.
new_run(false, true)
check(create_card() == first and calls.to_do == 1, 'same first pick without The Order')
MPAPI.to_do_new_hand()
check(calls.false_to_do == 1 and calls.to_do == 1, 'a shown card still draws from false_to_do')

-- A reset at the end of a round never picks the current hand.
new_run(false, true)
for _ = 1, 20 do
	check(MPAPI.to_do_reset_hand('Four of a Kind') ~= 'Four of a Kind', 'a reset skips the current hand')
end
check(calls.to_do == 20, 'one pick per reset')

-- A nested copy must not turn its parent into a display card.
new_run(false, true)
create_card(true)
check(calls.to_do == 2 and not calls.false_to_do, 'nested cards both take real picks')
check(not MPAPI.making_real_card, 'outer card restores the flag')

-- Local lobbies have no lobby code. Playback must still match live play.
for _, settings in ipairs({ { false, true }, { true, true }, { true, false } }) do
	new_run(settings[1], settings[2])
	check(MPAPI.orbital_hand() == 'Four of a Kind', 'Orbital uses visible hand order')
	check(calls.orbital == 1 and not calls.to_do, 'one Orbital roll, no To Do List roll')
end

-- Ordinary single-player leaves all three picks to the game.
new_run(false, false)
check(MPAPI.to_do_new_hand() == nil and MPAPI.to_do_reset_hand('Pair') == nil, 'vanilla To Do List fallback')
check(MPAPI.orbital_hand() == nil, 'vanilla Orbital fallback')
check(next(calls) == nil, 'no picks in ordinary single-player')

print(('ok   %d checks'):format(checks))
