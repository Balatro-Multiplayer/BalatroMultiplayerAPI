-- Contract test for a server QUEUE_CANCELLED reason: each reason the server can
-- send maps to its own error kind, removes the ranked handle and shows the
-- notice. Run from the MPAPI repository root:
-- luajit tests/queue_cancel_reason_test.lua
local checks = 0
local function check(c, m) checks = checks + 1; assert(c, m) end

local handlers = {}
MPAPI = { _internal = {}, matchmaking = {}, networking = { nakama_notify = {
	Code = { BANNED = 1, QUEUE_CANCELLED = 103 },
	on = function(code, fn) handlers[code] = fn end,
}, nakama_lobby = { unqueue = function() end } },
	sendDebugMessage = function() end }
dofile('domain/error_kind.lua')
dofile('domain/matchmaking_event.lua')
dofile('domain/standing.lua')
dofile('domain/result.lua')
dofile('api/matchmaking/state.lua')
dofile('api/matchmaking/dispatch.lua')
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

-- localization key exists for the body the overlay picks
local loc = dofile('localization/en-us.lua')
local function text_of(key)
	local found
	local function walk(t) for k, v in pairs(t) do if k == key then found = v elseif type(v) == 'table' then walk(v) end end end
	walk(loc)
	return found
end
local found = text_of('k_ranked_verification_timeout_body')
check(type(found) == 'string' and #found > 0, 'timeout body text is localized')
check(found:lower():find('restart your game', 1, true), 'the timeout notice tells the player to restart their game')

-- A queued ranked ticket cancelled because the launcher verdict was lost (the server's
-- integrity_required refusal) ends the handle and shows the standing refusal, whose hint
-- says to restart the game.
MPAPI.standing_refusal_error = function(refusal) return MPAPI.make_error(K.INTEGRITY_REQUIRED, refusal.code) end
local refusals = {}
MPAPI.show_standing_refusal = function(refusal) refusals[#refusals + 1] = refusal end
local gone = new_handle()
mm.handles = { gone }
shown, refusals = {}, {}
handlers[103]({
	modId = 'MultiplayerPvP',
	mode = 'pvp_ranked_balanced',
	code = 'integrity_required',
	reason = 'Launcher integrity verification required for ranked matchmaking',
	requeue = false,
})
check(#gone.fired == 1 and gone.fired[1].ev == 'error', 'an integrity_required cancel ends the handle with one error')
check(#mm.handles == 0, 'an integrity_required cancel removes the handle')
check(#refusals == 1 and refusals[1].code == MPAPI.QueueRefusalCode.INTEGRITY_REQUIRED, 'the player is shown the integrity refusal')
check(#shown == 0, 'and not the timeout notice')
local hint = text_of('k_queue_refused_hint_integrity_required')
check(type(hint) == 'string' and hint:lower():find('restart your game', 1, true), 'the integrity refusal tells the player to restart their game')

print(('ok   %d checks'):format(checks))
