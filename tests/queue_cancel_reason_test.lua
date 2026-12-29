-- Contract test for a server QUEUE_CANCELLED reason: each reason the server can
-- send maps to its own error kind, removes the ranked handle and shows the
-- notice. Run from the MPAPI repository root:
-- luajit tests/queue_cancel_reason_test.lua
local checks = 0
local function check(c, m) checks = checks + 1; assert(c, m) end

local handlers = {}
MPAPI = { _internal = {}, matchmaking = {}, networking = { nakama_notify = {
	Code = { BANNED = 1, QUEUE_CANCELLED = 103, STANDING_CHANGED = 108 },
	on = function(code, fn) handlers[code] = fn end,
}, nakama_lobby = { unqueue = function() end } },
	sendDebugMessage = function() end }
dofile('domain/error_kind.lua')
dofile('domain/matchmaking_event.lua')
dofile('domain/standing.lua')
dofile('domain/result.lua')
dofile('api/matchmaking/state.lua')
dofile('api/matchmaking/dispatch.lua')
dofile('api/connection/standing.lua')
dofile('api/connection/moderation.lua')
local mm = MPAPI._internal.mm
local K = MPAPI.ErrorKind

local shown = {}
MPAPI.show_ranked_queue_cancelled_notice = function(r) shown[#shown + 1] = r end

local function new_handle()
	local h = { mod_id = 'MultiplayerPvP', game_mode = 'ranked:pvp_ranked_balanced', _nakama_ranked = true, fired = {} }
	function h:_fire(ev, err) self.fired[#self.fired + 1] = { ev = ev, err = err } end
	return h
end
mm.remove_handle = function(h)
	for i, x in ipairs(mm.handles) do if x == h then table.remove(mm.handles, i) break end end
end

local function cancel(reason, extra)
	local h = new_handle()
	mm.handles = { h }
	shown = {}
	local msg = { reason = reason, requeue = false }
	for k, v in pairs(extra or {}) do msg[k] = v end
	handlers[103](msg)
	return h
end

-- reason -> error kind, every reason the server can send
local cases = {
	{ 'launcher_outdated', K.RANKED_LAUNCHER_OUTDATED },
	{ 'mods_outdated', K.RANKED_MODS_OUTDATED },
	{ 'verification_timeout', K.RANKED_VERIFICATION_TIMEOUT },
	{ 'something_unknown', K.RANKED_MODS_OUTDATED }, -- falls back as before
}
for _, c in ipairs(cases) do
	local h = cancel(c[1])
	check(#h.fired == 1 and h.fired[1].ev == 'error', c[1] .. ' fires one error')
	check(h.fired[1].err.kind == c[2], c[1] .. ' maps to ' .. c[2] .. ' got ' .. tostring(h.fired[1].err.kind))
	check(#mm.handles == 0, c[1] .. ' removes the handle')
	check(#shown == 1 and shown[1] == c[1], c[1] .. ' shows the notice with the same reason')
end
check(K.RANKED_VERIFICATION_TIMEOUT == 'ranked_verification_timeout', 'wire string of the new kind')
check(K.RANKED_VERIFICATION_TIMEOUT ~= K.RANKED_MODS_OUTDATED and K.RANKED_VERIFICATION_TIMEOUT ~= K.RANKED_LAUNCHER_OUTDATED, 'kinds are distinct')

-- late cancel: no handle left (already matched or left) -> no error, no notice, no crash
mm.handles = {}
shown = {}
handlers[103]({ reason = 'verification_timeout', requeue = false })
check(#shown == 0, 'a late timeout cancel with no ranked handle shows nothing')

-- casual handle is never ended by a readiness cancel (it names no modId)
local casual = { mod_id = 'MultiplayerPvP', game_mode = 'pvp_casual', fired = {}, _fire = function() error('casual fired') end }
mm.handles = { casual }
handlers[103]({ reason = 'verification_timeout', requeue = false })
check(#mm.handles == 1, 'casual handle untouched')

local text = dofile('localization/en-us.lua').misc.dictionary
function localize(key) return text[key] end
check(text.k_ranked_verification_timeout_body:find('Restart your game', 1, true), 'timeout says to restart')
check(text.k_queue_refused_hint_integrity_required:find('Restart your game', 1, true), 'integrity refusal says to restart')

local refusals = {}
MPAPI.show_standing_refusal = function(refusal) refusals[#refusals + 1] = refusal end
local queued, matched = new_handle(), new_handle()
matched.match_id = 'playing'
casual.game_mode = 'pvp_ranked_balanced'
mm.handles = { casual, matched, queued }
handlers[103]({ modId = queued.mod_id, mode = casual.game_mode, code = 'integrity_required', requeue = false })
check(#queued.fired == 1 and queued.fired[1].err.kind == K.INTEGRITY_REQUIRED, 'ranked handle gets the server refusal')
check(#mm.handles == 2 and #matched.fired == 0, 'casual and matched handles are untouched')
check(#refusals == 1 and refusals[1].code == 'integrity_required' and #shown == 0, 'only the integrity notice is shown')

print(('ok   %d checks'):format(checks))
