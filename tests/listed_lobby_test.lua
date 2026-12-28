-- luajit tests/listed_lobby_test.lua. Exercise the lobby through the SDK boundary.
local function noop() end
local receive, sent, notice
local row = { matchId = 'm1', revision = 3, maxPlayers = 4 }
local socket = setmetatable({
	on_match_data = function(fn) receive = fn end,
	connect = function(cb) cb(true) end,
	match_join = function(id, _, meta, cb)
		assert(id == row.matchId and meta.modId == 'mod')
		sent = meta
		cb({})
	end,
}, { __index = function() return noop end })
local conn = {
	player_id = 'guest',
	get_state = function() return 'connected' end,
	with_session = function(_, cb) cb({}) end,
	nakama_client = {
		create_socket = function() return socket end,
		rpc_func = function(id, data, _, cb)
			if id == 'lobby_list' then
				if data.modId == 'old' then cb({ error = true, message = 'Unsupported' }) return end
				assert(data.modId == 'mod')
				cb({ payload = { lobbies = { row } } })
			else
				assert(id == 'lobby_find' and data.code == 'abc123')
				cb({ payload = { matchId = row.matchId, code = 'ABC123' } })
			end
		end,
	},
}
MPAPI = {
	ActionType = { obj_buffer = {} },
	_internal = { lobby = { apply_setup = noop, adopt_log_seq = noop }, is_seat_held_refusal = function() return false end },
	networking = {}, chat = { cleanup = noop, init = noop }, get_connection = function() return conn end,
	get_nakama_session = function() return { user_id = 'guest' } end,
	collect_installed_mods = noop, json_encode = function(v) return v end, json_decode = function(v) return v end,
	ConnectionState = { CONNECTED = 'connected' }, ErrorKind = { SERVER = 'server' },
	make_error = function(kind, message) return { kind = kind, message = message } end,
	show_notice = function(_, message) notice = message end, sendWarnMessage = error,
}
for _, path in ipairs({ 'domain/lobby_event', 'networking/nakama_lobby', 'api/lobby/state', 'api/lobby/events',
	'api/lobby/nakama', 'api/lobby/public' }) do dofile(path .. '.lua') end
local function message(op, data)
	receive({ match_data = { match_id = row.matchId, op_code = op, data = data } })
end
local rows
MPAPI.list_lobbies('old', function(err) assert(err.message == 'Unsupported') end)
MPAPI.list_lobbies('mod', function(err, result) assert(not err) rows = result end)
assert(not MPAPI.join_listed_lobby('mod', { matchId = 'm1' }))
local lobby = MPAPI.join_listed_lobby('mod', rows[1])
assert(sent.listingRevision == '3' and not sent.inviteCode and not lobby.code)
message(104, { message = 'Lobby is full' })
assert(not MPAPI.get_current_lobby() and notice == 'Lobby is full')
lobby = MPAPI.join_lobby('mod', 'abc123')
assert(sent.inviteCode == 'ABC123' and not sent.listingRevision)
message(100, {
	serverFeatures = { lobby_listing = 1 }, maxPlayers = 16, code = 'ABC123', type = 'private',
	metadata = { listed = true, player_limit = 4 },
})
assert(lobby:player_limit() == 4 and lobby.type == 'private')
message(101, { type = 'metadata_changed', data = { listed = false, player_limit = 4 } })
assert(lobby:player_limit() == 16)
print('ok   listing RPC, browser and invitation admission, seat race, player limits')
