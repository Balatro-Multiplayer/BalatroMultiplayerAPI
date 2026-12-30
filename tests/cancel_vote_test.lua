-- Contract test: the cancel vote's lobby state and events, from a snapshot and live.
-- Run from the MPAPI repository root: luajit tests/cancel_vote_test.lua
local checks = 0
local function check(condition, message)
	checks = checks + 1
	assert(condition, message)
end

love = { timer = { getTime = function() return 0 end } }
local action_types = {}
local current
MPAPI = {
	_internal = {},
	load_mpapi_file = function() end,
	ActionType = setmetatable({ obj_buffer = {} }, {
		__call = function(_, spec)
			action_types[spec.key] = spec
		end,
	}),
	ActionTypes = {},
	get_current_lobby = function()
		return current
	end,
	LobbyEvent = setmetatable({}, { __index = function(_, k) return k end }),
	networking = { nakama_lobby = { set_grace_seconds = function() end } },
	set_player_ready = function() end,
	sendWarnMessage = function() end,
	sendDebugMessage = function() end,
}
dofile('api/lobby/state.lua')
local L = MPAPI._internal.lobby
dofile('api/action/builtin.lua')
dofile('api/lobby/nakama.lua')
dofile('domain/lobby_event.lua')
dofile('api/lobby/events.lua')

local E = MPAPI.LobbyEvent
local fired = {}
current = L.create_object({})
current._fire = function(_, name, arg)
	fired[name] = arg or true
end
local function snapshot(features, game)
	L.apply_snapshot(current, { code = 'ABCD', hostId = 'a', players = {}, serverFeatures = features, game = game }, false)
end
local running = { started = { runId = 'r1' } }

check(not current:can_vote_cancel(), 'no vote before a game')
snapshot(nil, running)
check(not current:can_vote_cancel(), 'no vote on a server that does not offer it')
snapshot({ cancel_vote = 1 }, running)
check(current:can_vote_cancel() and current:get_late_cancels_left() == nil, 'a running game can be cancelled')

action_types.mpapi_cancel_vote.on_receive(nil, nil, { playerId = 'a', count = 1, total = 2, windowMs = 30000 })
local vote = fired[E.CANCEL_VOTE]
check(vote.player_id == 'a' and vote.count == 1 and vote.total == 2 and vote.window == 30, 'a vote reaches the mod')

L.apply_event(current, { type = 'cancel_late', data = { left = 1 } })
check(current:get_late_cancels_left() == 1 and fired[E.CANCEL_LATE] == 1, 'the server says what is left')
L.apply_game_started(current, { runId = 'r2', restarted = true })
check(current:get_late_cancels_left() == nil, 'a restarted game is early again')
snapshot({ cancel_vote = 1 }, { started = { runId = 'r2' }, lateCancelsLeft = 0 })
check(current:get_late_cancels_left() == 0, 'a rejoin restores it')
L.apply_event(current, { type = 'game_ended', data = { runId = 'r2', status = 'cancelled' } })
check(fired[E.GAME_ENDED].status == 'cancelled' and not current:can_vote_cancel(), 'a cancelled game is over')

print(('ok   %d checks'):format(checks))
