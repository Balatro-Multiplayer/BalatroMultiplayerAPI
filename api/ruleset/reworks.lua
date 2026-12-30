-- Center stat/behavior reworks: registration, baking vanilla + reworked variants
-- onto each center at SMODS injection time, and applying the active rework chain
-- onto the live centers (effects against G.* / SMODS pools).

-- Sentinel layer name for the unmodified vanilla variant of a center.
local VANILLA = 'vanilla'
-- A private marker distinguishes a missing property from false or any string.
local ABSENT = {}

local LOADED_REWORKS = {}

-- Register a center stat/behavior patch for specific layer(s). Multiple calls for
-- the same key accumulate, each targeting its own layer slot.
---@param key string  e.g. "j_glass"
---@param opts table  { layers, loc_key?, silent?, center_table?, ...center properties }
function MPAPI.ReworkCenter(key, opts)
	LOADED_REWORKS[key] = LOADED_REWORKS[key] or {}
	table.insert(LOADED_REWORKS[key], opts or {})
end

local function resolve_center_table(opts)
	return (type(opts.center_table) == 'table' and opts.center_table)
		or G[opts.center_table]
		or G.P_CENTERS
end

local function wrap_loc_vars_with_key(opts, loc_key)
	local user_loc_vars = opts.loc_vars or function() return {} end
	opts.loc_vars = function(self, info_queue, card)
		local result = user_loc_vars(self, info_queue, card)
		result.key = loc_key
		return result
	end
end

local function bake_property(center, prefix, key, value)
	local original = 'mp_vanilla_' .. key
	if center[original] == nil then
		local base = center[key]
		if base == nil then
			base = ABSENT
		end
		center[original] = base
	end
	center[prefix .. key] = value
end

local function bake_variant(center, opts, layer, reserved, needs_generate_ui, silent)
	local prefix = 'mp_' .. layer .. '_'
	for k, v in pairs(opts) do
		if not reserved[k] then
			bake_property(center, prefix, k, v)
		end
	end
	if needs_generate_ui then
		bake_property(center, prefix, 'generate_ui', SMODS.Center.generate_ui)
	end
	center.mp_reworks = center.mp_reworks or {}
	center.mp_reworks[layer] = true
	center.mp_reworks[VANILLA] = true
	center.mp_silent = center.mp_silent or {}
	center.mp_silent[layer] = silent
end

local function bake_rework(key, opts)
	local center = resolve_center_table(opts)[key]
	if not center then
		MPAPI.sendWarnMessage('[ruleset] ReworkCenter: unknown center key: ' .. tostring(key))
		return
	end

	local reserved = { layers = true, loc_key = true, silent = true, center_table = true }
	local layers = opts.layers
	if type(layers) == 'string' then layers = { layers } end

	if opts.loc_key then wrap_loc_vars_with_key(opts, opts.loc_key) end

	local needs_generate_ui = opts.loc_vars
		and not opts.generate_ui
		and not (center.generate_ui and type(center.generate_ui) == 'function')

	if center.config then
		opts.config = opts.config or copy_table(center.config)
		opts.config.mp_balanced = true
	end

	for _, layer in ipairs(layers) do
		bake_variant(center, opts, layer, reserved, needs_generate_ui, opts.silent)
	end
end

local _inject_ref = SMODS.injectItems
function SMODS.injectItems()
	local ret = _inject_ref()
	for key, opts_list in pairs(LOADED_REWORKS) do
		for _, opts in ipairs(opts_list) do
			bake_rework(key, opts)
		end
	end
	return ret
end

-- Copy a single baked variant's properties back onto the live center, restoring
-- the rarity pool when the rarity property changes.
local function apply_variant(center, prefix)
	-- A rework can introduce new keys. Don't insert them while traversing
	-- the same table with pairs: a resize can skip other hooks.
	local properties = {}
	for k, value in pairs(center) do
		if string.sub(k, 1, #prefix) == prefix then
			properties[string.sub(k, #prefix + 1)] = value
		end
	end
	for key, value in pairs(properties) do
		if value == ABSENT then
			value = nil
		end
		if key == 'rarity' and value ~= center.rarity then
			if center.rarity then
				SMODS.remove_pool(G.P_JOKER_RARITY_POOLS[center.rarity], center.key)
			end
			if value then
				local pool = G.P_JOKER_RARITY_POOLS[value]
				table.insert(pool, center)
				table.sort(pool, function(a, b)
					return a.order < b.order
				end)
			end
		end
		center[key] = value
	end
end

local function apply_chain_to_center(center, resolution)
	apply_variant(center, 'mp_vanilla_')
	for _, layer in ipairs(resolution) do apply_variant(center, 'mp_' .. layer .. '_') end
end

-- Apply the rework chain for the given ruleset key (VANILLA to reset). Resolves
-- via active_layer_chain: vanilla pass first, then layers in order. Optionally
-- restrict to a single center key.
function MPAPI.LoadReworks(ruleset_key, key)
	ruleset_key = ruleset_key or VANILLA
	local resolution = MPAPI.active_layer_chain(ruleset_key)
	local tables = { G.P_CENTERS, G.P_TAGS, G.P_SEALS, SMODS.PokerHands, G.P_STAKES, G.P_BLINDS }

	if key then
		for _, tbl in ipairs(tables) do
			if tbl[key] then
				apply_chain_to_center(tbl[key], resolution)
				break
			end
		end
		return
	end

	for _, tbl in ipairs(tables) do
		for k, v in pairs(tbl) do
			if v.mp_reworks then
				if v.mp_reworks[VANILLA] then apply_variant(v, 'mp_vanilla_') end
				for _, layer in ipairs(resolution) do
					if v.mp_reworks[layer] then apply_variant(v, 'mp_' .. layer .. '_') end
				end
			end
		end
	end
end

-- §9.6/§9.7: MPAPI owns applying both bans and reworks itself (rather than
-- relying on a consumer mod like PvP to inject a lovely patch, or SPDRN never
-- calling either at all) -- every mod gets both for free just by loading
-- MPAPI. Both run AFTER the real vanilla start_run body, once the base game
-- has actually finished creating cards/centers, matching the doc's "the right
-- point during startup" for each -- previously this ran BEFORE, at the very
-- front of the whole start_run call stack, before G.GAME was even reset.
-- (The declared ban keys alone are also applied earlier, inside start_run
-- before the ante-1 rolls: see MPAPI.ApplyBanKeys in bans.lua.)
--
-- Returns (drives, ruleset_key). Only drive the API's rework/ban engines when
-- the active ruleset is one the API actually owns (an MPAPI.Ruleset), or when
-- there is no ruleset at all (vanilla reset for base-game / non-lobby play).
-- Consumer mods that keep their own rework system (e.g. MultiplayerPvP, whose
-- centers are baked into the SAME mp_reworks/mp_vanilla_* namespace) select
-- non-API ruleset keys; running LoadReworks for those would reset their
-- reworked centers back to vanilla and clobber their content. In that case we
-- leave the centers alone and let the consumer mod's own LoadReworks own them.
function MPAPI._api_drives_ruleset()
	local lobby = MPAPI.get_current_lobby and MPAPI.get_current_lobby()
	local ruleset_key = lobby and lobby:get_metadata().ruleset or nil
	return ruleset_key == nil or (MPAPI.Rulesets and MPAPI.Rulesets[ruleset_key]) ~= nil, ruleset_key
end

local _start_run_ref = Game.start_run
function Game:start_run(args)
	local ret = _start_run_ref(self, args)

	local drives, ruleset_key = MPAPI._api_drives_ruleset()
	if drives then
		MPAPI.LoadReworks(ruleset_key)
		MPAPI.ApplyBans()
	end

	return ret
end
