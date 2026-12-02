-- Credit to @MathIsFun_ for creating TheOrder, which this hook is a modified copy of.
local stdval = {
	centers = {
		c_base     = 0,
		m_stone    = 106,
		m_bonus    = 107,
		m_mult     = 108,
		m_wild     = 109,
		m_gold     = 110,
		m_lucky    = 111,
		m_steel    = 112,
		m_glass    = 113,
	},
	seals = {
		Gold   = 122,
		Blue   = 131,
		Purple = 140,
		Red    = 149,
	},
	editions = {
		foil        = 157,
		holo        = 192,
		polychrome  = 227,
	},
}

local function give_stdval(card)
	card.mp_stdval = 0 + (stdval.centers[card.config.center_key] or 0)
	card.mp_stdval = card.mp_stdval + (stdval.seals[card.seal or 'nil'] or 0)
	card.mp_stdval = card.mp_stdval + (stdval.editions[card.edition and card.edition.type or 'nil'] or 0)
end

-- deck shuffles: plain one-off cards keep their suit+rank list. everything else (upgraded, or 2+ identical copies)
-- goes in one shared line so both players' best cards come up together.
-- line order: tier, bigger groups first, enhancement, seal, edition, rank, hiker chips, suit
-- line cards are then placed by fraction of the deck, tier by tier, not sorted in with everything else (see place_line)

local PLAIN = 'none|c_base|none'

local function combo(card)
	return (card.edition and card.edition.type or 'none') .. '|' .. card.config.center_key .. '|' .. (card.seal or 'none')
end

local function identity(card)
	return card.base.suit .. card.base.id .. '|' .. combo(card)
end

-- tiers, best first. a better tier always goes first, whatever the group size
-- 1 poly+red+glass  2 poly+red  3 poly+glass  4 red+glass  5 red  6 poly  7 glass  8 holo/foil  9 other upgrades  10 plain
local function tier(card)
	local poly = card.edition and card.edition.type == 'polychrome'
	local red, glass = card.seal == 'Red', card.config.center_key == 'm_glass'
	if poly and red and glass then return 1 end
	if poly and red then return 2 end
	if poly and glass then return 3 end
	if red and glass then return 4 end
	if red then return 5 end
	if poly then return 6 end
	if glass then return 7 end
	if card.edition and card.edition.type then return 8 end
	if combo(card) ~= PLAIN then return 9 end
	return 10
end

-- tiebreaks inside a tier, best first. modded stuff goes last
local ENHANCEMENT = { m_glass = 0, m_steel = 1, m_lucky = 2, m_gold = 3, m_wild = 4, m_mult = 5, m_bonus = 6, m_stone = 7 }
local SEAL = { Red = 1, Gold = 2, Purple = 3, Blue = 4 }
local SEAL_GLASS = { Red = 1, Purple = 2, Gold = 3, Blue = 4 } -- purple beats gold on glass
local EDITION = { polychrome = 1, holo = 2, foil = 3 }
local EDITION_BLACK = { polychrome = 1, foil = 2, holo = 3 } -- black stake and up

local function enhancement_pos(card)
	return ENHANCEMENT[card.config.center_key] or (card.config.center_key == 'c_base' and 9 or 8)
end

local function seal_pos(card)
	if not card.seal then return 6 end
	return (card.config.center_key == 'm_glass' and SEAL_GLASS or SEAL)[card.seal] or 5
end

local function edition_pos(card)
	if not (card.edition and card.edition.type) then return 5 end
	return ((G.GAME.stake or 1) >= 4 and EDITION_BLACK or EDITION)[card.edition.type] or 4
end

local rank_pos = {}
for i, id in ipairs({ 13, 12, 11, 5, 3, 4, 2, 14, 10, 8, 6, 9, 7 }) do rank_pos[id] = i end -- K Q J 5 3 4 2 A 10 8 6 9 7

local function line_order(copies)
	return function(a, b)
		local ta, tb = tier(a), tier(b)
		if ta ~= tb then return ta < tb end
		local na, nb = copies[identity(a)], copies[identity(b)]
		if na ~= nb then return na > nb end
		local ea, eb = enhancement_pos(a), enhancement_pos(b)
		if ea ~= eb then return ea < eb end
		local sa, sb = seal_pos(a), seal_pos(b)
		if sa ~= sb then return sa < sb end
		local da, db = edition_pos(a), edition_pos(b)
		if da ~= db then return da < db end
		local ra, rb = rank_pos[a.base.id] or 99, rank_pos[b.base.id] or 99
		if ra ~= rb then return ra < rb end
		local pa, pb = a.ability.perma_bonus or 0, b.ability.perma_bonus or 0 -- Hiker chips
		if pa ~= pb then return pa > pb end
		return (a.base.suit_nominal or 0) > (b.base.suit_nominal or 0) -- modded suits may not set one
	end
end

local function give_shufflevals(tbl, seed, joker, deck)
	local copies = {}
	if deck then
		for _, v in pairs(tbl) do copies[identity(v)] = (copies[identity(v)] or 0) + 1 end
	end
	local tables = {}
	for k, v in pairs(tbl) do
		local key
		if joker then
			key = v.config.center.key
		elseif deck and (combo(v) ~= PLAIN or copies[identity(v)] > 1) then
			key = 'Line'
		else
			give_stdval(v)
			key = v.config.center.key == 'm_stone' and 'Stone' or v.base.suit .. v.base.id
		end
		v.mp_tier = key == 'Line' and tier(v) or nil
		tables[key] = tables[key] or {}
		tables[key][#tables[key] + 1] = v
	end

	if seed and type(seed) == 'string' then seed = pseudoseed(seed) end
	local true_seed = pseudorandom(seed)

	for k, v in pairs(tables) do
		if joker then
			table.sort(v, function(a, b) return a.sort_id < b.sort_id end)
		elseif k == 'Line' then
			table.sort(v, line_order(copies))
		else
			table.sort(v, function(a, b) return a.mp_stdval > b.mp_stdval end)
		end
		local mega_seed = k .. true_seed
		for _, card in ipairs(v) do
			G._MP_UNSAVED_PRNG = true
			card.mp_shuffleval = pseudorandom(mega_seed)
			G._MP_UNSAVED_PRNG = false
		end
		G.GAME.pseudorandom[mega_seed] = nil
	end
end

-- line cards go to the same fraction of the deck for both players (their shared value x deck size), so plain cards
-- and deck size differences can't push them around. it's done one tier at a time, worst first: each tier is placed
-- into what's already there, so the best tier lands exactly and only worse cards get nudged when slots clash
local function place(placed, group)
	local n, out, prev = #placed + #group, {}, 0
	for k, card in ipairs(group) do
		local p = math.floor((1 - card.mp_shuffleval) * n) + 1
		p = math.min(math.max(p, prev + 1), n - #group + k) -- keep group order, leave room for the rest
		out[p], prev = card, p
	end
	local r = 1
	for i = 1, n do
		if not out[i] then out[i], r = placed[r], r + 1 end
	end
	return out
end

local function place_line(list)
	local desc = function(a, b) return a.mp_shuffleval > b.mp_shuffleval end
	local tiers, deck = {}, {}
	for _, v in ipairs(list) do
		if v.mp_tier then
			tiers[v.mp_tier] = tiers[v.mp_tier] or {}
			table.insert(tiers[v.mp_tier], v)
		else
			table.insert(deck, v)
		end
	end
	table.sort(deck, desc)
	for t = 10, 1, -1 do
		if tiers[t] then
			table.sort(tiers[t], desc)
			deck = place(deck, tiers[t])
		end
	end
	for i, v in ipairs(deck) do list[i] = v end
end

-- Rework shuffle RNG to be more consistent between players. Only takes over when
-- the CALLER passed an explicit seed: give_shufflevals' whole point is deriving
-- a shared, keyed seed (pseudoseed(seed)) so host and guest land on the same
-- shuffle order despite each having their own hand/joker list state -- with no
-- seed given, that guarantee doesn't apply anyway, and falling through to
-- _orig_pseudoshuffle here means it gets vanilla's OWN default RNG advance
-- (a deterministic continuation of the shared anonymous pseudorandom stream),
-- not a substitute we have to invent. Confirmed live: this used to fall back to
-- `seed or math.random()` -- genuinely non-deterministic, process-local entropy
-- with no relation to the match seed at all -- firing hundreds of times in the
-- first round alone. That silently made every ORDER-ruleset match's own joker/
-- card selection non-reproducible even in real gameplay (host and guest could
-- diverge on exactly the "more consistent between players" selections this
-- file exists to synchronize), and made replaying any such match from its
-- recorded seed impossible in principle, not just buggy -- confirmed by
-- replaying a real production match log, which desynced from its own
-- recording within the first round and eventually crashed deep in vanilla
-- scoring code once a replayed play/discard fed it a hand that no longer
-- matched what was actually dealt.
local _orig_pseudoshuffle = pseudoshuffle
function pseudoshuffle(list, seed)
	if seed and MPAPI.should_use_the_order() then
		local is_p_card = true
		for k, v in pairs(list) do
			if is_p_card and not (type(v) == 'table' and v.ability
				and (v.ability.set == 'Default' or v.ability.set == 'Enhanced'))
			then
				is_p_card = false
			end
		end
		if is_p_card then
			give_shufflevals(list, seed, false, true)
			place_line(list)
			return
		end
	end
	return _orig_pseudoshuffle(list, seed)
end

-- Make pseudorandom_element selecting a joker or playing card more consistent
-- between players -- see pseudoshuffle above for why this only takes over when
-- an explicit seed was actually given.
local _orig_pseudorandom_element = pseudorandom_element
function pseudorandom_element(_t, seed, args)
	-- CONFIRMED LIVE BUG, fixed by the `next(_t)` check: vanilla's own pseudorandom_element
	-- (functions/misc_functions.lua) explicitly guards `if #keys == 0 then return nil, nil end`
	-- -- this override dropped that guard. With an empty `_t`, the for loop below never runs, so
	-- is_joker/is_p_card stay at their initialized `true` default (nothing to disprove
	-- them), taking the joker/playing-card branch anyway with zero real entries: `keys` ends up
	-- {}, and `keys[1].k` crashes outright ("attempt to index a nil value") instead of the
	-- graceful `nil, nil` vanilla itself would return. Reproduced live via a real production
	-- match crash log: Hex's own deferred (0.4s-delayed) eligible-joker-selection callback
	-- (card.lua) calls this with `self.eligible_editionless_jokers` as `_t` -- non-empty at the
	-- moment Hex is played (Card:can_use_consumeable's own gate requires that), but the pool can
	-- legitimately empty out during that 0.4s window (e.g. another effect destroying/selling the
	-- only eligible joker before the delayed callback fires) -- a real race, not a hypothetical
	-- one. Falling through to the original implementation for an empty `_t` matches vanilla's own
	-- safe behavior exactly, and is a no-op change for every non-empty call (this override's
	-- normal case, untouched).
	if seed and MPAPI.should_use_the_order() and next(_t) ~= nil then
		local is_joker, is_p_card = true, true
		for k, v in pairs(_t) do
			if is_joker and not (type(v) == 'table' and v.ability and v.ability.set == 'Joker') then
				is_joker = false
			end
			if is_p_card and not (type(v) == 'table' and v.ability
				and (v.ability.set == 'Default' or v.ability.set == 'Enhanced'))
			then
				is_p_card = false
			end
		end
		if is_joker or is_p_card then
			local keys = {}
			for k, v in pairs(_t) do keys[#keys + 1] = { k = k, v = v } end
			give_shufflevals(_t, seed, is_joker)
			table.sort(keys, function(a, b) return a.v.mp_shuffleval > b.v.mp_shuffleval end)
			local key = keys[1].k
			return _t[key], key
		end
	end
	return _orig_pseudorandom_element(_t, seed, args)
end
