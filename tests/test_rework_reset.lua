-- Run from the MPAPI root: luajit tests/test_rework_reset.lua
local function original() end
local function replacement() end
local center = { key = 'j_test', enabled = false, calculate = original, label = 'NULL' }
local pool = {}
G = { P_CENTERS = { j_test = center }, P_JOKER_RARITY_POOLS = { [2] = pool } }
Game = {}
SMODS = { injectItems = function() end, Center = { generate_ui = replacement } }
function SMODS.remove_pool(cards, key)
	assert(#cards == 1 and cards[1].key == key)
	table.remove(cards)
end
MPAPI = {
	get_active_ruleset = function()
		return 'test'
	end,
}
dofile('api/layers/chain.lua')
dofile('api/ruleset/reworks.lua')

MPAPI.ReworkCenter('j_test', {
	layers = 'patch',
	enabled = true,
	rarity = 2,
	label = 'patched',
	calculate = replacement,
	add_to_deck = replacement,
	remove_from_deck = replacement,
	loc_vars = replacement,
})
SMODS.injectItems()

-- Exercise both whole-run application and a single-center refresh.
for _, single in ipairs({ false, true }) do
	local key = single and 'j_test' or nil
	MPAPI.MODIFIERS = { 'patch' }
	MPAPI.LoadReworks('test', key)
	assert(center.enabled and center.calculate == replacement and center.label == 'patched')
	assert(center.rarity == 2 and pool[1] == center)
	assert(center.add_to_deck == replacement and center.remove_from_deck == replacement)
	assert(center.loc_vars == replacement and center.generate_ui == replacement)

	MPAPI.MODIFIERS = {}
	MPAPI.LoadReworks('test', key)
	assert(center.add_to_deck == nil and center.remove_from_deck == nil, 'missing callbacks must revert to nil')
	assert(center.loc_vars == nil and center.generate_ui == nil, 'generated UI hooks must revert to nil')
	assert(center.rarity == nil and #pool == 0, 'removing an added rarity must also undo pool membership')
	assert(center.enabled == false and center.calculate == original and center.label == 'NULL', 'restore original values exactly')
end
print('Rework reset passed')
