-- Contract test: a refused matchmaker ticket (queue_matchmaking's error, which
-- is English text only) is explained on screen from the account's standing. A
-- refused RANKED ticket of an unverified account -- e.g. the one a dropped
-- socket silently re-queues -- shows the Verification Required refusal (whose
-- hint says to restart the game), not the server's bare English in a generic
-- "Could Not Join Queue" notice. Run from the MPAPI repository root:
-- luajit tests/ticket_refusal_test.lua
local checks = 0
local function check(c, m) checks = checks + 1; assert(c, m) end

local official = true
local launcher_verified = false
MPAPI = {
	_internal = { conn = { is_official_server = function() return official end } },
	matchmaking = {},
	networking = {},
	sendDebugMessage = function() end,
	is_launcher_verified = function() return launcher_verified end,
}
dofile('domain/standing.lua')
local view
MPAPI.refresh_account_standing = function(cb) cb(nil, view) end
-- The pure standing logic under test, loaded the way the game loads it.
local C = { is_official_server = function() return official end }
MPAPI._internal.conn = C
local ok, err = pcall(dofile, 'api/connection/standing.lua')
check(ok, 'standing.lua loads in the test harness: ' .. tostring(err))
-- loading it replaces the stubs above, so put them back
MPAPI.refresh_account_standing = function(cb) cb(nil, view) end
MPAPI.is_launcher_verified = function() return launcher_verified end
dofile('api/matchmaking/api.lua')

local shown_refusals, shown_notices = {}, {}
MPAPI.show_standing_refusal = function(r) shown_refusals[#shown_refusals + 1] = r end
MPAPI.show_notice = function(title, body) shown_notices[#shown_notices + 1] = { title, body } end
local function refuse(err_text, ranked)
	shown_refusals, shown_notices = {}, {}
	MPAPI.matchmaking._show_ticket_refusal(err_text, ranked)
end
local SERVER_TEXT = 'Launcher integrity verification required for ranked matchmaking'

-- a valid-but-unverified account (server-side standing 'valid')
view = { standing = MPAPI.Standing.VALID, reason = nil, disallowed = {} }

refuse(SERVER_TEXT, true)
check(#shown_refusals == 1 and shown_refusals[1].code == MPAPI.QueueRefusalCode.INTEGRITY_REQUIRED,
	'a refused ranked ticket of an unverified account shows the integrity refusal')
check(#shown_notices == 0, 'and not the generic notice')

refuse('some other refusal', false)
check(#shown_refusals == 0 and #shown_notices == 1 and shown_notices[1][2] == 'some other refusal',
	'a refused casual ticket still shows the server wording (casual needs no launcher)')

-- a queue ban / Ranked switched off is not a verification problem: its own wording
refuse('You are banned from matchmaking', true)
check(#shown_refusals == 0 and #shown_notices == 1 and shown_notices[1][2] == 'You are banned from matchmaking',
	'a ranked ticket refused for a queue ban shows the ban wording, not the restart hint')
refuse('Ranked matchmaking is currently disabled', true)
check(#shown_refusals == 0 and #shown_notices == 1, 'Ranked switched off shows the server wording')

launcher_verified = true
refuse(SERVER_TEXT, true)
check(#shown_refusals == 0 and #shown_notices == 1,
	'when the client believes it is verified, the server wording is shown as it is')
launcher_verified = false

official = false
refuse(SERVER_TEXT, true)
check(#shown_refusals == 0 and #shown_notices == 1, 'off the Official server ranked needs no launcher: server wording')
official = true

-- a mods refusal still wins for either kind
view = { standing = MPAPI.Standing.NONE, reason = MPAPI.StandingReason.MODS_NOT_ALLOWED, disallowed = { 'Cryptid' } }
refuse('mods', true)
check(#shown_refusals == 1 and shown_refusals[1].code == MPAPI.QueueRefusalCode.MODS_NOT_ALLOWED, 'ranked: mods refusal')
refuse('mods', false)
check(#shown_refusals == 1 and shown_refusals[1].code == MPAPI.QueueRefusalCode.MODS_NOT_ALLOWED, 'casual: mods refusal')

-- the hint the integrity refusal screen shows tells the player to restart
local loc = dofile('localization/en-us.lua')
local hint
local function walk(t) for k, v in pairs(t) do if k == 'k_queue_refused_hint_integrity_required' then hint = v elseif type(v) == 'table' then walk(v) end end end
walk(loc)
check(type(hint) == 'string' and hint:lower():find('restart your game', 1, true), 'the hint says to restart the game')

print(('ok   %d checks'):format(checks))
