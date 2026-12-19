-- Contract test: the main-menu panel is not redrawn during a run, whoever asks. Callers such as
-- the launcher channel update it directly when contact drops, and a redraw then put the panel
-- on top of the game. Run from the MPAPI repository root: luajit tests/account_button_in_run_test.lua
local checks = 0
local function check(condition, message)
	checks = checks + 1
	assert(condition, message)
end

-- ui/main_menu.lua needs the whole game to load, so load just the panel element from it.
local file = assert(io.open('ui/main_menu.lua', 'r'))
local text = file:read('*a')
file:close()
local start = assert(text:find('MPAPI.account_button = MPAPI.ui_element', 1, true), 'panel element not found')
local finish = assert(text:find('\n%-%-%-%-%-', start), 'end of the panel element not found')

local redraws = 0
MPAPI = {
	ui_element = function()
		return {
			update = function()
				redraws = redraws + 1
			end,
		}
	end,
}
G = { STAGES = { MAIN_MENU = 1, RUN = 2 } }
assert((loadstring or load)('local create_UIBox_account_button\n' .. text:sub(start, finish)))()

G.STAGE = G.STAGES.RUN
MPAPI.account_button:update()
check(redraws == 0, 'no redraw during a run, got ' .. redraws)

G.STAGE = G.STAGES.MAIN_MENU
MPAPI.account_button:update()
check(redraws == 1, 'the main menu still redraws the panel, got ' .. redraws)

print(('account_button_in_run_test: %d checks passed'):format(checks))
