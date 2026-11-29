-- tests for the order's deck shuffle line (api/the_order/shuffle.lua)
-- run from the repo root: luajit tests/test_order_deck_shuffle.lua
local checks = 0
local function check(condition, message)
	checks = checks + 1
	assert(condition, message)
end

-- fake seeded rng, one stream per key
G = { GAME = { pseudorandom = {} } }
local function hash(s)
	local h = 2166136261
	for i = 1, #s do h = (h * 16777619 + s:byte(i)) % 4294967296 end
	return h
end
function pseudoseed(key) return hash(key) / 4294967296 end
function pseudorandom(seed)
	if type(seed) == 'number' then return (seed * 9301 + 49297) % 233280 / 233280 end
	local state = G.GAME.pseudorandom[seed] or hash(seed)
	state = (state * 1103515245 + 12345) % 2147483648
	G.GAME.pseudorandom[seed] = state
	return state / 2147483648
end
function pseudoshuffle() error('vanilla shuffle ran') end
function pseudorandom_element() end

MPAPI = { should_use_the_order = function() return true end }
dofile('api/the_order/shuffle.lua')

local SUIT = { S = { 'Spades', 0.04 }, H = { 'Hearts', 0.03 }, C = { 'Clubs', 0.02 }, D = { 'Diamonds', 0.01 } }
local function card(rank, suit, up)
	up = up or {}
	local center = up.center or 'c_base'
	return {
		ability = { set = center == 'c_base' and 'Default' or 'Enhanced' },
		config = { center_key = center, center = { key = center } },
		base = { id = rank, suit = SUIT[suit][1], suit_nominal = SUIT[suit][2] },
		seal = up.seal,
		edition = up.edition and { type = up.edition } or nil,
	}
end
local function copies(n, ...)
	local out = {}
	for i = 1, n do out[i] = card(...) end
	return out
end
local function deck(...)
	local d = { card(14, 'S'), card(9, 'S'), card(12, 'D'), card(4, 'C') }
	for _, group in ipairs({ ... }) do
		for _, c in ipairs(group) do d[#d + 1] = c end
	end
	return d
end
local function shuffled(d)
	G.GAME.pseudorandom = {}
	pseudoshuffle(d, 'nr1')
	return d
end
local function tickets(cards)
	local t = {}
	for i, c in ipairs(cards) do t[i] = c.mp_shuffleval end
	table.sort(t)
	return table.concat(t, ',')
end

-- gold on different cards: both first in line
local goldK, gold7 = card(13, 'S', { center = 'm_gold' }), card(7, 'H', { center = 'm_gold' })
shuffled(deck({ goldK }))
shuffled(deck({ gold7 }))
check(goldK.mp_shuffleval == gold7.mp_shuffleval, 'Gold cards match')

-- plain one-off cards keep their own list
local plainA, plainB = card(9, 'H'), card(9, 'H')
shuffled(deck({ plainA }, { card(13, 'S', { center = 'm_gold' }) }))
shuffled(deck({ plainB }))
check(plainA.mp_shuffleval == plainB.mp_shuffleval, 'plain 9 of hearts unchanged')

-- death builds: 3 glass J vs 3 red seal Q, then gold vs steel
local glassJ = copies(3, 11, 'H', { center = 'm_glass' })
local redQ = copies(3, 12, 'D', { seal = 'Red' })
local gold, steel = card(13, 'S', { center = 'm_gold' }), card(7, 'H', { center = 'm_steel' })
shuffled(deck(glassJ, { gold }))
shuffled(deck(redQ, { steel }))
check(tickets(glassJ) == tickets(redQ), 'builds match')
check(gold.mp_shuffleval == steel.mp_shuffleval, 'next in line: Gold meets Steel')

-- plain groups go last, even when bigger
local plain2s = copies(2, 2, 'H')
local luckyJ, luckyQ = card(11, 'C', { center = 'm_lucky' }), card(12, 'C', { center = 'm_lucky' })
shuffled(deck(plain2s, { luckyJ }))
shuffled(deck({ luckyQ }))
check(luckyJ.mp_shuffleval == luckyQ.mp_shuffleval, 'upgraded single goes before plain pair')

-- same size groups go by upgrade_rank
local lucky5 = copies(2, 5, 'H', { center = 'm_lucky' })
local bonus10 = copies(2, 10, 'C', { center = 'm_bonus' })
local bonusB = copies(2, 10, 'C', { center = 'm_bonus' })
shuffled(deck(bonus10, lucky5))
shuffled(deck(bonusB))
check(tickets(lucky5) == tickets(bonusB), 'Lucky pair goes before Bonus pair')

-- same rank and upgrade: more hiker chips first, then suit
local goldS, goldD = card(5, 'S', { center = 'm_gold' }), card(5, 'D', { center = 'm_gold' })
goldD.ability.perma_bonus = 10
local gold9 = card(9, 'H', { center = 'm_gold' })
shuffled(deck({ goldS, goldD }))
shuffled(deck({ gold9 }))
check(goldD.mp_shuffleval == gold9.mp_shuffleval, 'Hiker chips beat suit')

-- upgrade_rank rules: `first` should come before `second` in line
local function goes_first(name, first, second)
	local a, b, other = card(7, 'D', first), card(13, 'S', second), card(7, 'D', first) -- 7 ranks last so only the upgrade can put it first
	shuffled(deck({ b }, { a }))
	shuffled(deck({ other }))
	check(a.mp_shuffleval == other.mp_shuffleval, name)
end
goes_first('poly beats glass', { edition = 'polychrome', center = 'm_steel' }, { center = 'm_glass', seal = 'Gold' })
goes_first('poly red seal beats glass red seal', { edition = 'polychrome', center = 'm_stone', seal = 'Red' }, { edition = 'holo', center = 'm_glass', seal = 'Red' })
goes_first('glass red seal beats poly gold seal', { center = 'm_glass', seal = 'Red' }, { edition = 'polychrome', center = 'm_glass', seal = 'Gold' })
goes_first('foil glass red seal beats poly no seal', { edition = 'foil', center = 'm_glass', seal = 'Red' }, { edition = 'polychrome', center = 'm_lucky' })
goes_first('other poly beats other red seal', { edition = 'polychrome', center = 'm_bonus', seal = 'Blue' }, { edition = 'holo', center = 'm_lucky', seal = 'Red' })
goes_first('red seal beats gold seal glass', { center = 'm_steel', seal = 'Red' }, { center = 'm_glass', seal = 'Gold' })
goes_first('glass beats holo', { center = 'm_glass' }, { edition = 'holo', center = 'm_steel', seal = 'Gold' })
goes_first('holo beats foil', { edition = 'holo' }, { edition = 'foil', center = 'm_lucky', seal = 'Gold' })
goes_first('gold seal beats purple', { center = 'm_steel', seal = 'Gold' }, { center = 'm_lucky', seal = 'Purple' })
goes_first('purple beats gold on glass', { center = 'm_glass', seal = 'Purple' }, { center = 'm_glass', seal = 'Gold' })
goes_first('purple beats blue', { seal = 'Purple', center = 'm_bonus' }, { seal = 'Blue', center = 'm_lucky' })
goes_first('glass first on ties', { center = 'm_glass', seal = 'Red' }, { center = 'm_lucky', seal = 'Red' })
goes_first('lucky beats steel', { center = 'm_lucky' }, { center = 'm_steel' })
goes_first('stone beats plain', { center = 'm_stone', seal = 'Blue' }, { seal = 'Blue' })
goes_first('holo beats foil on ties', { edition = 'holo', center = 'm_glass' }, { edition = 'foil', center = 'm_glass' })

-- black stake and up: foil beats holo
G.GAME.stake = 4
goes_first('black stake: foil beats holo', { edition = 'foil' }, { edition = 'holo', center = 'm_lucky', seal = 'Gold' })
goes_first('black stake: foil beats holo on ties', { edition = 'foil', center = 'm_glass' }, { edition = 'holo', center = 'm_glass' })
G.GAME.stake = 3
goes_first('green stake: holo still beats foil', { edition = 'holo' }, { edition = 'foil', center = 'm_lucky', seal = 'Gold' })

print(('ok - %d checks'):format(checks))
