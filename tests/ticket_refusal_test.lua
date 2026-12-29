-- luajit tests/ticket_refusal_test.lua
local reply, handlers = nil, {}
love = { timer = { getTime = function() return 0 end } }
local text = dofile('localization/en-us.lua').misc.dictionary
function localize(key) return text[key] end
MPAPI = {
	_internal = { conn = { is_official_server = function() return true end } },
	ConnectionState = { CONNECTED = 'connected' },
	get_connection = function() return { get_state = function() return 'connected' end } end,
	anticheat = { active = true, launcher_connected = true },
	is_launcher_verified = function() return true end, -- stale after the server verdict expires
	match_log = function() end,
	json_decode = dofile('lib/nakama/util/json.lua').decode,
	networking = {
		nakama_lobby = {
			rpc = function(_, _, cb) cb(nil, {}) end,
			queue = function(ticket, _, cb)
				assert(ticket.strings.queueRefusals == '1')
				reply = cb
			end,
		},
		nakama_notify = {
			Code = { BANNED = 1, QUEUE_CANCELLED = 103, STANDING_CHANGED = 108 },
			on = function(code, fn) handlers[code] = fn end,
		},
	},
}
dofile('domain/error_kind.lua')
dofile('domain/matchmaking_event.lua')
dofile('domain/standing.lua')
dofile('domain/result.lua')
dofile('api/connection/standing.lua')
dofile('api/connection/moderation.lua')
dofile('api/matchmaking/state.lua')
dofile('api/matchmaking/handle.lua')
dofile('api/matchmaking/dispatch.lua')
dofile('api/matchmaking/api.lua')
MPAPI.refresh_account_standing = function() error('a ticket refusal needs no standing lookup') end

local function refuse(message, cancel_first)
	local errors, notices = {}, {}
	MPAPI.show_standing_refusal = function(r) notices[#notices + 1] = r end
	MPAPI.show_notice = function(_, body) notices[#notices + 1] = body end
	local handle = MPAPI.matchmaking.queue({ mod_id = 'M', game_mode = 'ranked:standard', ranked = true })
	handle:on('error', function(err) errors[#errors + 1] = err end)
	if cancel_first then handlers[103]({ modId = 'M', mode = 'standard', code = 'integrity_required' }) end
	reply(message)
	assert(#MPAPI._internal.mm.handles == 0 and #errors == 1 and #notices == 1)
	return errors[1].kind, notices[1]
end

local kind, notice = refuse('queue_refused:{"code":"integrity_required","mods":[],"reason":"Expired"}')
assert(kind == MPAPI.ErrorKind.INTEGRITY_REQUIRED and notice.code == 'integrity_required')
kind, notice = refuse('queue_refused:{"code":"mods_not_allowed","mods":["Cryptid"]}')
assert(kind == MPAPI.ErrorKind.MODS_NOT_ALLOWED and notice.mods[1] == 'Cryptid')
kind, notice = refuse('queue_refused:{"code":"access_denied","reason":"Queue ban"}')
assert(kind == MPAPI.ErrorKind.SERVER and notice == 'Queue ban')
kind, notice = refuse('Ranked is disabled')
assert(kind == MPAPI.ErrorKind.SERVER and notice == 'Ranked is disabled')
refuse('late ticket error', true)
print('ok   ticket refusals')
