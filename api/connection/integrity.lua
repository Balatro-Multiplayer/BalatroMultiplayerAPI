-- Launcher integrity pushed over the Nakama socket. The API still runs the challenges
-- (launcher-integrity.service.ts); Nakama passes them on as CHALLENGE
-- notifications and the API's verdicts as INTEGRITY ones
-- (BalatroMultiplayerServer nakama/src/integrity.ts). Answers go back
-- through connection:_publish_challenge_response.
MPAPI._internal.conn = MPAPI._internal.conn or {}
local C = MPAPI._internal.conn

local function on_challenge(msg)
	if msg.type ~= 'issued' or not msg.challengeId or not C.connection then
		-- Status only (never the nonce): why a server challenge was ignored.
		MPAPI.sendDebugMessage(
			'[integrity] challenge notification ignored: type='
				.. tostring(msg.type)
				.. ' hasId='
				.. tostring(msg.challengeId ~= nil)
				.. ' hasConnection='
				.. tostring(C.connection ~= nil)
		)
		return
	end
	MPAPI.sendDebugMessage(
		'[integrity] challenge ' .. tostring(msg.challengeId) .. ' received from server (kind=' .. tostring(msg.kind) .. ')'
	)
	C.connection:_answer_launcher_challenge(msg.challengeId, msg.kind, msg.nonce)
end

local COLOUR_SYSTEM = { 1, 1, 0 }

-- Failing is the normal outcome for any non-BET launch, so a definite failure
-- is only announced to a player in a game that needs a verified launcher.
local function warn_if_game_needs_launcher()
	local lobby = MPAPI.get_current_lobby and MPAPI.get_current_lobby()
	if lobby and MPAPI.standing.game_needs_verified_launcher(lobby.type, C.is_official_server()) then
		MPAPI.chat.addMessage(localize('k_launcher_check_failed_in_game'), COLOUR_SYSTEM)
	end
end

-- Whether a Ranked queue is open right now. The server follows a final
-- timeout verdict with a QUEUE_CANCELLED for that queue
-- (api/connection/moderation.lua), which shows its own notice.
local function has_ranked_queue()
	local mm = MPAPI._internal.mm
	for _, handle in ipairs(mm and mm.handles or {}) do
		if handle._nakama_ranked then
			return true
		end
	end
	return false
end

-- {verified, reason, message}. A failed verdict closes ranked.
local function on_integrity(msg)
	local A = MPAPI.anticheat
	MPAPI.sendDebugMessage(
		'[integrity] server verdict: verified=' .. tostring(msg.verified == true) .. ' reason=' .. tostring(msg.reason)
	)
	if not A or A.bypassed then
		-- After the player gave up on Ranked no verdict may re-enable it.
		return
	end
	A.challenge_received_at = nil
	if msg.verified then
		A.mark_server_verified()
	else
		A.server_verified = false
		-- The server only reports a timeout once two challenges in a row went
		-- unanswered. Without this the player would see nothing at all and
		-- could think they are still queueing; a queued player gets the
		-- cancelled-queue notice from the QUEUE_CANCELLED that follows.
		if
			msg.reason == MPAPI.IntegrityFailureReason.TIMEOUT
			and not has_ranked_queue()
			and MPAPI.show_ranked_queue_cancelled_notice
		then
			MPAPI.show_ranked_queue_cancelled_notice('verification_timeout')
		end
		if MPAPI.IntegrityFailureReason.DEFINITE_FAILURES[msg.reason] then
			warn_if_game_needs_launcher()
			-- Waiting out the window cannot help: ask the player now.
			if A.gate then A.gate:failed() end
		end
	end
	-- A verdict makes the account verified for queues and rejoins
	-- (api/connection/standing.lua).
	if C.on_launcher_verdict then
		C.on_launcher_verdict(msg.verified == true)
	end
end

do
	local notify = MPAPI.networking.nakama_notify
	if notify then
		notify.on(notify.Code.CHALLENGE, on_challenge)
		notify.on(notify.Code.INTEGRITY, on_integrity)
	end
end
