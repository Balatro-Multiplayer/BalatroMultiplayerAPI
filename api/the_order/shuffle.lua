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

-- deck shuffles: plain one-off cards keep their suit+rank list like before.
-- everything else (upgraded, or a plain card you have 2+ of) goes in one shared line so both players' best cards come up together.
-- line order: upgraded before plain, bigger groups first, then upgrade_rank, then rank, Hiker chips, suit.

-- upgrade_rank: add up the points below, lowest goes first in line
-- first step: 1000 poly + red seal, 2000 glass + red seal, 3000 other poly,
--             4000 other glass or red seal, 5000 holo, 6000 foil, 7000 everything else
-- then seal, then enhancement, then edition again as the last tiebreak
-- black stake and up: foil and holo swap
-- modded stuff gets the worst points in each step
local TIER = { polychrome = 3000, holo = 5000, foil = 6000, none = 7000 }
local TIER_BLACK = { polychrome = 3000, foil = 5000, holo = 6000, none = 7000 }
local SEAL = { Red = 100, Gold = 200, Purple = 300, Blue = 400, none = 500 }
local SEAL_GLASS = { Red = 100, Purple = 200, Gold = 300, Blue = 400, none = 500 }
local ENH = { m_glass = 10, m_lucky = 20, m_steel = 30, m_wild = 40, m_mult = 50, m_bonus = 60, m_stone = 70, c_base = 80 }
local ED = { polychrome = 1, holo = 2, foil = 3, none = 4 }
local ED_BLACK = { polychrome = 1, foil = 2, holo = 3, none = 4 }

local function upgrade_rank(card)
	local ed, enh, seal = card.edition and card.edition.type or 'none', card.config.center_key, card.seal or 'none'
	local black = (G.GAME.stake or 1) >= 4
	local glass, red = enh == 'm_glass', seal == 'Red'
	local tier = (black and TIER_BLACK or TIER)[ed] or 7000
	if red and ed == 'polychrome' then
		tier = 1000
	elseif red and glass then
		tier = 2000
	elseif tier > 4000 and (glass or red) then
		tier = 4000
	end
	return tier + ((glass and SEAL_GLASS or SEAL)[seal] or 600) + (ENH[enh] or 90) + ((black and ED_BLACK or ED)[ed] or 5)
end

local rank_pos = {}
for i, id in ipairs({ 13, 12, 11, 5, 3, 4, 2, 14, 10, 8, 6, 9, 7 }) do rank_pos[id] = i end -- K Q J 5 3 4 2 A 10 8 6 9 7

local function combo(card)
	return (card.edition and card.edition.type or 'none') .. '|' .. card.config.center_key .. '|' .. (card.seal or 'none')
end

local function identity(card)
	return card.base.suit .. card.base.id .. '|' .. combo(card)
end

local function line_order(copies)
	return function(a, b)
		local ua, ub = combo(a) ~= 'none|c_base|none', combo(b) ~= 'none|c_base|none'
		if ua ~= ub then return ua end
		local na, nb = copies[identity(a)], copies[identity(b)]
		if na ~= nb then return na > nb end
		local ca, cb = upgrade_rank(a), upgrade_rank(b)
		if ca ~= cb then return ca < cb end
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
		else
			give_stdval(v)
			if deck and (combo(v) ~= 'none|c_base|none' or copies[identity(v)] > 1) then
				key = 'Line'
			else
				key = v.config.center.key == 'm_stone' and 'Stone' or v.base.suit .. v.base.id
			end
		end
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
			table.sort(list, function(a, b) return a.mp_shuffleval > b.mp_shuffleval end)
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
