-- luajit tests/metadata_ready_test.lua
-- Real lobby and authoritative action handlers, with only the socket stubbed.
local current, sent, action, online
local noop = function() end
love = { timer = { getTime = function() return 0 end } }
MPAPI = {
	_internal = {}, ActionTypes = {}, load_mpapi_file = noop,
	get_current_lobby = function() return current end,
	plain_letters = tostring, sendWarnMessage = error,
	networking = { nakama_lobby = {
		ClientOp = { SET_METADATA = 3 }, set_grace_seconds = noop,
		send = function(op, data)
			assert(op == 3)
			sent = data
			return online
		end,
	} },
}
MPAPI.ActionType = setmetatable({ obj_buffer = {} }, {
	__call = function(_, def) MPAPI.ActionTypes[def.key] = def end,
})
dofile('domain/lobby_event.lua')
dofile('api/lobby/state.lua')
dofile('api/lobby/events.lua')
dofile('api/lobby/ready.lua')
dofile('api/lobby/nakama.lua')
dofile('api/action/builtin.lua')
local L = MPAPI._internal.lobby
current = L.create_object({ player_id = 'host', nakama = true })
function current:action(def)
	return {
		callback = function(self) return self end,
		send = function(_, _, params) action = { key = def.key, params = params } end,
	}
end
local function snapshot(revision, ready)
	L.apply_snapshot(current, {
		hostId = 'host', players = { { id = 'host' }, { id = 'guest' } },
		serverFeatures = revision and { metadata_ready = 1 } or {},
		metadata = { mode = 'old' }, readyRevision = revision,
		game = { ready = { guest = ready } },
	}, true)
end
local function echo(id, data, revision)
	L.apply_event(current, { type = 'metadata_changed', data = data, writeId = id, readyRevision = revision })
end
local function ready(revision)
	MPAPI.ActionTypes.mpapi_ready.on_receive(nil, nil, { playerId = 'guest', ready = true, readyRevision = revision })
end
local reset = { reset_ready = true }
online = true
snapshot(nil, true)
assert(not current:can_reset_ready() and not current:set_metadata({ mode = 'new' }, reset) and not sent)
assert(current:set_metadata({ colour = 'red' }))
echo(nil, { colour = 'red' })
assert(current:is_player_ready('guest') and current:get_metadata(true) == current:get_metadata())

snapshot(0, true)
online = false
assert(not current:set_metadata({ mode = 'new' }, reset))
assert(current:is_player_ready('guest') and current:get_metadata(true).mode == 'old')
online = true
assert(current:set_metadata({ mode = 'new' }, reset) and sent.resetReady)
local first = sent.writeId
assert(current:get_metadata().mode == 'old' and current:get_metadata(true).mode == 'new')
assert(not current:is_player_ready('guest'), 'pending reset must not allow starting')
assert(current:set_metadata({ colour = 'green' }) and not sent.resetReady)
local second = sent.writeId
local resets = 0
current:on('player_ready_changed', function(id, value)
	if id == 'guest' and not value then
		resets = resets + 1
		if resets == 1 then assert(current:get_metadata().mode == 'new' and current.ready_revision == 1) end
		assert(not current:is_player_ready(id))
	end
end)
echo(first, { mode = 'new' }, 1)
assert(resets == 1 and not current._players.guest.ready)
ready(0)
assert(not current:is_player_ready('guest'))
ready(1)
echo(first, { mode = 'new' }, 1)
assert(resets == 1 and current:is_player_ready('guest'))
assert(current:get_metadata(true).colour == 'green', 'duplicate echo acknowledged another write')
echo(second, { mode = 'new', colour = 'green' }, 1)
assert(current:get_metadata(true) == current:get_metadata())
assert(current:is_player_ready('guest'), 'ordinary edit cleared readiness')

current:set_ready(true)
assert(action.key == 'mpapi_ready' and action.params.readyRevision == 1)
current:start_game()
assert(action.key == 'mpapi_start_game' and action.params.readyRevision == 1)
assert(current:set_metadata({ mode = 'lost' }, reset))
snapshot(3, false)
assert(resets == 2 and current:get_metadata(true).mode == 'old' and not current:is_player_ready('guest'))
echo(second, { mode = 'new' }, 1)
assert(current.ready_revision == 3 and current:get_metadata().mode == 'old')
snapshot(3, true)
assert(current:is_player_ready('guest'))
assert(current:set_metadata({ mode = 'refused' }, reset))
L.finish_metadata_write(current, sent.writeId)
assert(current:is_player_ready('guest') and current:get_metadata(true).mode == 'old')
current:set_ready(false)
assert(action.params.readyRevision == 3)
L.apply_event(current, { type = 'player_left', playerId = 'guest' })
assert(not current:is_player_ready('guest'))

local offline = L.create_object({ is_host = true, local_mode = true })
MPAPI.set_player_ready(offline, 'guest', true)
assert(offline:is_player_ready('guest'))
assert(offline:set_metadata({ mode = 'new' }, reset))
assert(offline.ready_revision == 1 and not offline:is_player_ready('guest'))
print('ok   metadata acknowledgements, atomic ready reset, action revisions and recovery')
