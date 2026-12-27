-- Run the Steamodded replacement itself: testing order_boss alone would miss
-- changes to normal blind selection made before the Order check.
-- luajit tests/order_boss_test.lua
local file = assert(io.open('lovely/TheOrder.toml'))
local source = file:read('*a')
file:close()
local payload = assert(source:match([[src/game_objects/blind%.lua.-payload = '''(.-)''']]))
local pick = assert(loadstring('local blind_type = ...; local ret_boss\n' .. payload .. '\nreturn ret_boss'))

local order, rolls, key
local choices = { Boss = 'bl_a' }
G = { GAME = { round_resets = { ante = 3, blind_choices = choices } } }
MPAPI = { should_use_the_order = function() return order end }
dofile('api/the_order/boss.lua')
SMODS = {
	create_blind_pool = function(kind, full)
		if full then
			assert(order and kind == 'boss' and not choices.Boss)
			return { 'bl_z', 'bl_a', 'bl_m' }
		end
		return { 'bl_z', 'bl_m' } -- Deliberately unsorted, as on older Steamodded.
	end,
}
function pseudoseed(seed)
	key = seed
	rolls = rolls + 1
	return rolls
end
function pseudorandom_element(pool, index)
	return assert(pool[index])
end

for _, enabled in ipairs({ false, true }) do
	order = enabled
	for _, kind in ipairs({ 'small', 'big', 'boss' }) do
		rolls = 0
		local blind = pick(kind)
		if order and kind == 'boss' then
			-- The sorted full list starts with the displayed boss. Skip it.
			assert(blind == 'bl_m' and key == 'boss3' and rolls == 2)
			assert(choices.Boss == 'bl_a')
		else
			assert(blind == 'bl_z' and key == kind and rolls == 1, kind .. ' changed its normal pick')
		end
	end
end
print('ok   Steamodded blind selection with The Order on and off')
