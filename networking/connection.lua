local connection = {}

-- Single source of truth for connection states lives in domain/connection_state.lua
-- (loaded before networking), referenced here so the state machine and the api/
-- layer agree on the values.
local STATES = MPAPI.ConnectionState

-- Placeholder custom id for Nakama's Steam login (see _try_steam_auth);
-- the server replaces it.
local NAKAMA_STEAM_LOGIN_ID = 'steam-ticket'

-- Device ids for dev impersonation (see _try_impersonate_auth).
local NAKAMA_DEV_DEVICE_PREFIX = 'bmp-dev-'

-- Seconds between resends of the Nakama login. A fresh Steam ticket is only
-- valid once Steam's backend has registered it; sent straight away (the
-- Nakama request goes out on the same frame), Steam can answer 101 "Invalid
-- ticket". Resending the same ticket a moment later succeeds.
local NAKAMA_LOGIN_RETRY_INTERVALS = { 0.5, 0.5, 1, 1 }

-- Refresh the Nakama session this long before it expires.
local SESSION_REFRESH_MARGIN = 60
-- Seconds before the timer tries again after a failed refresh.
local SESSION_REFRESH_RETRY = 5

-- Offsets (seconds after the answer is first sent) at which a launcher-integrity
-- answer is sent again until one send succeeds. The server gives a periodic
-- challenge 15s (CHALLENGE_TIMEOUT_MS), and one HTTP request can hold the
-- Nakama worker for its whole 10s timeout, so a single send that stalls or
-- fails would lose the challenge; these hedge it. The server ignores an answer
-- to a challenge it already resolved, so a duplicate is harmless.
local ANSWER_SEND_OFFSETS = { 0, 3, 6, 9 }
-- When to report that no send was ever accepted, still inside the 15s window.
local ANSWER_GIVE_UP_AFTER = 12

-- Runs fn after `seconds` of real time (a paused game still counts). Does
-- nothing without an event manager (headless tests), so a hedged resend never
-- fires there.
local function after_real_seconds(seconds, fn)
	if not (G and G.E_MANAGER and Event) then
		return
	end
	G.E_MANAGER:add_event(Event({
		trigger = 'after',
		delay = seconds,
		timer = 'REAL',
		blocking = false,
		blockable = false,
		no_delete = true,
		func = function()
			fn()
			return true
		end,
	}))
end

-- Always the most recently constructed instance (connection.new() can run
-- more than once per session - e.g. MPAPI.reconnect() - each call replacing
-- the previous instance). The launcher-integrity challenge-answered callback
-- below is only ever registered once (challenge_callback_registered), but
-- needs to keep publishing through whichever connection is actually live
-- right now, not whichever one happened to be live when it was registered.
local current_instance = nil
local challenge_callback_registered = false

function connection.new(opts)
	local self = {
		steam = opts.steam,
		nakama_client = opts.nakama_client,
		nakama_session = nil,
		-- Callbacks waiting on an in-flight session refresh, or nil.
		_session_waiters = nil,
		_session_retry_at = 0,
		config = opts.config or {},
		-- Official server: Steam login. Any other server: Device login.
		official = opts.official ~= false,
		-- A test account from the Dev mod (MPAPI.dev.set_identity): Device
		-- login as that account, on any server.
		impersonate = opts.impersonate,
		state = STATES.DISCONNECTED,

		-- The Nakama user id and session token.
		player_id = nil,
		session_token = nil,
		steam_name = nil,
		display_name = nil,
		use_discord_name = false,
		preferred_joker = 'j_joker',
		privileges = {},
		discord_linked = false,
		discord_name = nil,
		is_temp = false,
		chat_enabled = false,
		chat_blocked = false,
		-- {[player_id]=true} for O(1) chat-filter lookups. Fetched once per auth
		-- response (see _handle_auth_success below) and kept current locally by
		-- mute_player/unmute_player for the rest of the session (see profile.lua).
		mute_list = {},
		auth_ticket_handle = nil,

		on_state_change = nil,

		-- Stored when session_init answers tosRequired=true
		_pending_tos_token = nil,
	}

	setmetatable(self, { __index = connection })
	current_instance = self

	-- Deferred to here (runtime, first construction) rather than this file's
	-- own top level - core.lua loads networking/connection.lua before
	-- anticheat/launcher_channel.lua, so MPAPI.on_launcher_challenge_answered
	-- doesn't exist yet at this file's load time. By the time any
	-- connection.new() call happens, every mod file has already loaded.
	if not challenge_callback_registered and MPAPI.on_launcher_challenge_answered then
		challenge_callback_registered = true
		MPAPI.on_launcher_challenge_answered(function(result)
			if current_instance then
				current_instance:_publish_challenge_response(result)
			else
				MPAPI.sendWarnMessage(
					'[integrity] challenge ' .. tostring(result.challenge_id) .. ' answer dropped: no active connection'
				)
			end
		end)
	end

	return self
end

function connection:get_state()
	return self.state
end

local function fire(self, new_state, context)
	if self.on_state_change then
		local ok, err = pcall(self.on_state_change, new_state, context)
		if not ok then
			MPAPI.sendWarnMessage('on_state_change error: ' .. tostring(err))
		end
	end
end

local function set_state(self, new_state, context)
	local old = self.state
	self.state = new_state
	fire(self, new_state, context or { old_state = old })
end

-- A failed connection: DISCONNECTED with the raw error for the log, the
-- MPAPI.OfflineReason the menu shows and, when the server refused, its own
-- message (MPAPI.offline_reason_lines).
local function fail(self, offline_reason, message, server_message)
	set_state(self, STATES.DISCONNECTED, {
		error = message,
		offline_reason = offline_reason,
		server_message = server_message,
	})
end

-- The offline reason for a request the server never answered
-- (config.secure: the endpoint uses TLS).
function connection:_no_answer_reason()
	local ossl = MPAPI.networking.openssl_ffi
	return MPAPI.offline_reason_for_no_answer(self.config.secure, ossl ~= nil and ossl.available())
end

-- The server's player object (Nakama's playerView) onto the connection.
function connection:_apply_player(player)
	self.steam_name = player.steamName or self.steam_name
	self.discord_name = player.discordUsername or nil
	self.display_name = player.displayName or self.steam_name
	self.use_discord_name = player.useDiscordName or false
	self.username_banned = player.usernameBanned or false
	self.preferred_joker = player.preferredJoker or 'j_joker'
	self.discord_linked = player.discordLinked or false
	if player.privileges then
		self.privileges = player.privileges
	end
	self.chat_enabled = player.chatEnabled or false
	self.chat_blocked = player.chatBlocked or false
	self.mute_list = {}
	for _, id in ipairs(player.mutedPlayerIds or {}) do
		self.mute_list[id] = true
	end
end

-- A changed account from Nakama ({player}: an account RPC's answer or an
-- ACCOUNT_UPDATED push).
function connection:_on_account_updated(data)
	if type(data) ~= 'table' or type(data.player) ~= 'table' or self.state ~= STATES.CONNECTED then
		return
	end
	self:_apply_player(data.player)
	fire(self, self.state, { player_update = true })
end

-- Shared handler for a successful login (session_init or tos_accept).
function connection:_handle_auth_success(data)
	self.session_token = data.token
	self.player_id = data.player and data.player.id or nil
	self._check_nakama_lobby = true
	self.is_temp = data.player and data.player.isTemp or false

	if data.player then
		self:_apply_player(data.player)
	end

	if not self.player_id or not self.session_token then
		fail(self, MPAPI.OfflineReason.OTHER, 'Auth response missing player ID or token')
		return
	end

	self:_nakama_connect()
end

-- §4.2/§4.3: no persisted credentials -- every launch does a fresh, silent
-- Steam ticket handshake instead of preferring a cached refresh token.
function connection:_do_auth()
	set_state(self, STATES.AUTHENTICATING)
	if self.impersonate then
		MPAPI.sendDebugMessage('Login: Device as a Dev mod test account')
		self:_try_impersonate_auth(self.impersonate)
	elseif self.official then
		MPAPI.sendDebugMessage('Login: Steam (Official server)')
		self:_try_steam_auth()
	else
		MPAPI.sendDebugMessage('Login: Device (server is not Official)')
		self:_try_device_auth()
	end
end

function connection:_handle_login_response(data)
	if data.tosRequired then
		self._pending_tos_token = data.token
		set_state(self, STATES.TOS_REQUIRED, { steam_name = self.steam_name, tos_update = data.tosUpdate or false })
		return
	end
	-- A server kind without the Notice still asks the age once, for chat.
	if data.ageRequired then
		self._pending_tos_token = data.token
		set_state(self, STATES.TOS_REQUIRED, { steam_name = self.steam_name, age_only = true })
		return
	end

	self:_handle_auth_success(data)
end

function connection:_cancel_auth_ticket()
	if self.auth_ticket_handle then
		self.steam.cancel_auth_ticket(self.auth_ticket_handle)
		self.auth_ticket_handle = nil
	end
end

function connection:_session_near_expiry()
	local session = self.nakama_session
	return session ~= nil and session.refresh_token ~= nil and session.expires - os.time() < SESSION_REFRESH_MARGIN
end

function connection:_refresh_session(cb)
	if self._session_waiters then
		self._session_waiters[#self._session_waiters + 1] = cb
		return
	end
	self._session_waiters = { cb }
	local session = self.nakama_session
	local client = self.nakama_client
	local function finish(usable, err)
		local waiters = self._session_waiters
		self._session_waiters = nil
		for _, waiter in ipairs(waiters or {}) do
			waiter(usable, err)
		end
	end
	-- The refresh endpoint wants the server key, not the (expiring) bearer.
	client.set_bearer_token(nil)
	client.session_refresh(session.refresh_token, nil, function(refreshed)
		if not refreshed or refreshed.error then
			client.set_bearer_token(session.token)
			self._session_retry_at = os.time() + SESSION_REFRESH_RETRY
			if os.time() < session.expires then
				finish(session)
			else
				local result = refreshed or {}
				local detail = type(result.error) == 'table' and result.error.message or result.message
				finish(nil, 'Nakama session refresh failed: ' .. tostring(detail or 'no response'))
			end
			return
		end
		self.nakama_session = refreshed
		client.set_bearer_token(refreshed.token)
		finish(refreshed)
	end)
end

-- Calls cb(session) with a usable Nakama session, refreshed when it is near
-- expiry, or cb(nil, message). Every RPC goes through here.
function connection:with_session(cb)
	if not self.nakama_client then
		cb(nil, 'Not connected')
		return
	end
	if not self.nakama_session then
		cb(nil, 'No Nakama session')
		return
	end
	if self:_session_near_expiry() then
		self:_refresh_session(cb)
		return
	end
	cb(self.nakama_session)
end

-- Per-frame tick: keeps the session fresh even when no RPC runs (a long match
-- sends over the socket only).
function connection:update_session()
	if self._session_waiters or os.time() < self._session_retry_at or not self:_session_near_expiry() then
		return
	end
	self:_refresh_session(function(_, err)
		if err then
			MPAPI.sendWarnMessage(err)
		end
	end)
end

-- Calls a Nakama RPC on this connection's client. cb(err_message, data,
-- answered): on an error, answered is true when the message is the server's.
function connection:_nakama_rpc(id, body, cb)
	local encoded = (body and next(body)) and MPAPI.json_encode(body) or '{}'
	self:with_session(function(session, session_err)
		if not session then
			cb(session_err, nil, false)
			return
		end
		self.nakama_client.rpc_func(id, encoded, nil, function(result)
			if not result or result.error then
				local e = result and result.error
				if type(e) == 'table' and e.message then
					cb(e.message, nil, true)
				else
					cb((result and result.message) or ('RPC ' .. id .. ' failed'), nil, false)
				end
				return
			end
			local ok, data = pcall(MPAPI.json_decode, result.payload or '{}')
			if not ok or type(data) ~= 'table' then
				cb('RPC ' .. id .. ' returned bad JSON')
				return
			end
			cb(nil, data)
		end)
	end)
end

-- With a fresh Nakama session: fetch the account (session_init) and log in.
function connection:_nakama_session_init(session)
	self.nakama_session = session
	self.nakama_client.set_bearer_token(session.token)
	self:_nakama_rpc('session_init', { steamName = self.steam_name }, function(err, data, answered)
		if self.state ~= STATES.AUTHENTICATING then
			return
		end
		if err then
			self:_login_refused('Nakama login rejected: ', err, MPAPI.offline_reason_for_server_refusal(err), answered)
			return
		end
		data.token = session.token
		self:_handle_login_response(data)
	end)
end

-- A Nakama error answer carries a code; a request that never reached the
-- server (refused, timed out, not JSON) has none.
function connection:_nakama_auth_failed(session)
	local message = session and (session.message or session.error) or 'no response'
	if type(message) == 'table' then
		message = message.message or 'error'
	end
	local answered = session ~= nil and session.code ~= nil
	local reason = answered and MPAPI.offline_reason_for_server_refusal(message) or self:_no_answer_reason()
	self:_login_refused('Nakama auth failed: ', message, reason, answered)
end

-- A refused Nakama login. A ban refusal (a banned account or network, see
-- api/connection/moderation.lua login_ban) is shown to the player as a ban.
-- answered: the message is the server's, so the menu may show it.
function connection:_login_refused(prefix, message, offline_reason, answered)
	local moderation = MPAPI._internal.moderation
	local ban = moderation and moderation.login_ban(message)
	if ban and MPAPI.show_banned_notice then
		MPAPI.show_banned_notice(ban.title_key, ban.message)
	end
	set_state(self, STATES.DISCONNECTED, {
		error = prefix .. tostring(message),
		banned = ban and ban.message,
		offline_reason = offline_reason,
		server_message = answered and tostring(message) or nil,
	})
end

-- Fails the connect because Steam gives no login: the Steam client is not
-- running, or the Steam provider is not ready (with its own message).
function connection:_fail_steam_unavailable(message)
	if not self.steam then
		fail(self, MPAPI.OfflineReason.STEAM_NOT_RUNNING, message)
		return
	end
	local reason, provider_message = self.steam.unavailable_reason()
	fail(self, reason, message, provider_message)
end

-- The Steam ticket goes to Nakama as a custom login: Nakama's built-in Steam
-- check needs Balatro's publisher key, so the server's runtime hook checks
-- the ticket in vars.steam_ticket and replaces the placeholder id with
-- "steamhash:<64 hex>" (a hash of the SteamID, never the SteamID itself).
function connection:_try_steam_auth()
	if not self.steam or not self.steam.available() then
		self:_fail_steam_unavailable('Steam is not available')
		return
	end

	local ticket_data, ticket_err = self.steam.get_auth_ticket()
	if not ticket_data then
		fail(self, MPAPI.OfflineReason.STEAM_TICKET_FAILED, 'Steam ticket failed: ' .. tostring(ticket_err))
		return
	end

	self.auth_ticket_handle = ticket_data.handle
	self.steam_name = self.steam.get_persona_name() or 'Player'

	self.nakama_client.authenticate_custom(NAKAMA_STEAM_LOGIN_ID, { steam_ticket = ticket_data.ticket }, true, nil, function(session)
		self:_cancel_auth_ticket()
		if self.state ~= STATES.AUTHENTICATING then
			return
		end
		if not session or session.error then
			self:_nakama_auth_failed(session)
			return
		end
		self:_nakama_session_init(session)
	end, NAKAMA_LOGIN_RETRY_INTERVALS)
end

-- A Nakama session from a Device login.
function connection:_on_device_session(session)
	if self.state ~= STATES.AUTHENTICATING then
		return
	end
	if not session or session.error then
		self:_nakama_auth_failed(session)
		return
	end
	self:_nakama_session_init(session)
end

-- A server that is not Official takes a Device login keyed by the raw
-- SteamID64, with no username: the server gives the same Steam id the same
-- account and takes the Steam name from session_init. Nothing proves either,
-- so any player there can log in as anyone.
function connection:_try_device_auth()
	local steam_id, err = self.steam.get_steam_id()
	if not steam_id then
		self:_fail_steam_unavailable('Steam id unavailable: ' .. tostring(err))
		return
	end
	self.nakama_client.authenticate_device(steam_id, nil, true, nil, function(session)
		self:_on_device_session(session)
	end)
end

-- Dev mod only: log in as another player with a device login keyed by the
-- target (needs the server's ALLOW_DEVICE_AUTH). target is a table with one
-- of: playerId, steamId, discordId, steamName. Lets a second instance act as
-- a different account for multiplayer testing.
function connection:_try_impersonate_auth(target)
	set_state(self, STATES.AUTHENTICATING)
	local key = target.playerId or target.steamId or target.discordId or target.steamName or 'dev'
	self.steam_name = target.steamName or ('Dev-' .. tostring(key):sub(1, 8))
	self.nakama_client.authenticate_device(NAKAMA_DEV_DEVICE_PREFIX .. tostring(key), nil, true, nil, function(session)
		self:_on_device_session(session)
	end)
end

-- Logged in: open the socket (it carries the server's pushes) and go
-- CONNECTED.
function connection:_nakama_connect()
	set_state(self, STATES.CONNECTING)
	local NL = MPAPI.networking.nakama_lobby
	NL.keep_socket_open(true)
	NL.ensure_socket(function(ok, err)
		if self.state ~= STATES.CONNECTING then
			return
		end
		if not ok then
			NL.keep_socket_open(false)
			fail(self, self:_no_answer_reason(), 'Nakama socket failed: ' .. tostring(err))
			return
		end
		set_state(self, STATES.CONNECTED)
		-- The seat check waits for the mod report: a matchmade game only
		-- takes back a player whose report this session meets its standing
		-- (BalatroMultiplayerServer nakama/src/standing/rejoin.ts).
		local check_seat = self._check_nakama_lobby
		self._check_nakama_lobby = nil
		self:_report_mods(function()
			if check_seat then
				self:_check_nakama_lobby_seat()
			end
		end)
		-- The socket carries the launcher-integrity challenges
		-- (api/connection/integrity.lua), so they only start now.
		self:start_launcher_verification()
	end)
end

-- Asks the server to start Launcher verification (again). The RPC refreshes
-- the session first. A verdict that is still valid stays valid on the server.
-- cb(err_message) is optional.
function connection:start_launcher_verification(cb)
	self:_nakama_rpc('launcher_session_start', {}, function(err)
		if err then
			MPAPI.sendWarnMessage('launcher_session_start failed: ' .. tostring(err))
		end
		if cb then
			cb(err)
		end
	end)
end

-- Entry point called by the UI / game to initiate a connection.
function connection:connect()
	if self.state ~= STATES.DISCONNECTED then
		fire(self, self.state, { error = 'Already ' .. self.state })
		return
	end

	if not self.steam or not self.steam.available() then
		self:_fail_steam_unavailable('Steam is not available')
		return
	end

	self.steam_name = self.steam.get_persona_name() or 'Player'

	self:_do_auth()
end

-- Called by the UI after the user accepts the Notice, or (age_only) answers
-- the age question on a server without the Notice.
-- chat_eligible: boolean computed client-side from birthdate (never sent raw).
function connection:accept_tos(chat_eligible)
	if self.state ~= STATES.TOS_REQUIRED or not self._pending_tos_token then
		return
	end

	set_state(self, STATES.AUTHENTICATING)
	local token = self._pending_tos_token
	self._pending_tos_token = nil
	local body = {}
	if chat_eligible ~= nil then
		body.chatEligible = chat_eligible and true or false
	end
	self:_nakama_rpc('tos_accept', body, function(err, data, answered)
		if self.state ~= STATES.AUTHENTICATING then
			return
		end
		if err then
			fail(self, MPAPI.OfflineReason.OTHER, 'ToS acceptance failed: ' .. tostring(err), answered and err or nil)
			return
		end
		data.token = token
		self:_handle_auth_success(data)
	end)
end

-- Called by the UI when the user declines the ToS.
-- Disconnects fully; the prompt will appear again on the next connection attempt.
function connection:decline_tos()
	self._pending_tos_token = nil
	set_state(self, STATES.DISCONNECTED)
end

-- The session's mod report (api/connection/profile.lua); on_reported(), whatever the
-- answer, once the server has replied.
function connection:_report_mods(on_reported)
	local send = MPAPI._internal.send_installed_mods
	if not send then
		on_reported()
		return
	end
	send(function()
		on_reported()
	end)
end

-- A seat in a lobby survives a game restart; lobby_current finds it, and it
-- goes out as a second CONNECTED with reconnected_lobby. Once per login, and
-- not while already in a lobby.
function connection:_check_nakama_lobby_seat()
	local lobby = MPAPI._internal.lobby
	if not lobby or lobby.current then
		return
	end
	lobby.nakama_check_current(function(lobby_data)
		if lobby_data and self.state == STATES.CONNECTED and not lobby.current then
			fire(self, STATES.CONNECTED, { reconnected_lobby = lobby_data })
		end
	end)
end

-- Relays a launcher-integrity challenge to the launcher via
-- MPAPI.anticheat.answer_challenge() - see anticheat/launcher_channel.lua.
-- Always safely callable: for Casual or a non-BET launch, that function
-- self-refuses immediately (no mode check needed here). The eventual answer
-- arrives asynchronously via the connection.new()-registered
-- on_launcher_challenge_answered callback, not a return value from here.
function connection:_answer_launcher_challenge(challenge_id, kind, nonce)
	if not MPAPI.anticheat or not MPAPI.anticheat.answer_challenge then
		MPAPI.sendWarnMessage(
			'[integrity] challenge ' .. tostring(challenge_id) .. ' not relayed: anticheat module unavailable'
		)
		return
	end
	MPAPI.anticheat.answer_challenge(challenge_id, kind, nonce, self.player_id)
end

-- Sends a launcher-integrity challenge result through the
-- launcher_challenge_answer RPC. `result` is whatever anticheat/launcher_channel.lua's
-- run_challenge_answered_callbacks() produced: either
-- {challenge_id, refused = true}, {challenge_id, signature}, or
-- {challenge_id, signature, launcher_current, mods_current, stale_mod_ids}
-- (ranked_readiness only - see
-- RankedSupervisor::sendReadinessChallengeResponse()). launcher_current can
-- legitimately be `false`,
-- so its presence (not truthiness) is what selects that shape - see
-- RANKED_READINESS_SPEC.md in the server repo for the exact wire contract.
function connection:_publish_challenge_response(result)
	if not self.player_id then
		MPAPI.sendWarnMessage(
			'[integrity] challenge ' .. tostring(result.challenge_id) .. ' answer dropped: no player id on this connection'
		)
		return
	end

	local body = { challengeId = result.challenge_id }
	if result.refused then
		body.refused = true
	elseif result.launcher_current ~= nil then
		body.response = {
			signature = result.signature,
			launcherCurrent = result.launcher_current,
			modsCurrent = result.mods_current,
			staleModIds = result.stale_mod_ids,
		}
	else
		body.response = result.signature
	end

	local shape = result.refused and 'refused' or (result.launcher_current ~= nil and 'readiness' or 'signature')
	local challenge_id = tostring(result.challenge_id)
	local player_id = self.player_id
	local accepted = false
	local function send(attempt)
		-- A reconnect in between starts a new session, whose challenge this
		-- answer no longer belongs to.
		if accepted or self.player_id ~= player_id then
			return
		end
		MPAPI.sendDebugMessage(
			'[integrity] challenge ' .. challenge_id .. ' sending answer to server (' .. shape .. ', attempt ' .. attempt .. ')'
		)
		self:_nakama_rpc('launcher_challenge_answer', body, function(err)
			if err then
				MPAPI.sendWarnMessage(
					'[integrity] challenge ' .. challenge_id .. ' answer attempt ' .. attempt .. ' failed: ' .. tostring(err)
				)
			elseif not accepted then
				accepted = true
				MPAPI.sendDebugMessage(
					'[integrity] challenge ' .. challenge_id .. ' answer accepted by server RPC (attempt ' .. attempt .. ')'
				)
			end
		end)
	end
	for attempt, offset in ipairs(ANSWER_SEND_OFFSETS) do
		if offset == 0 then
			send(attempt)
		else
			after_real_seconds(offset, function()
				send(attempt)
			end)
		end
	end
	after_real_seconds(ANSWER_GIVE_UP_AFTER, function()
		if not accepted and self.player_id == player_id then
			MPAPI.sendWarnMessage('[integrity] challenge ' .. challenge_id .. ' answer was never accepted by the server')
		end
	end)
end

function connection:disconnect()
	if self.state == STATES.DISCONNECTED then
		return
	end

	if self.auth_ticket_handle and self.steam then
		self.steam.cancel_auth_ticket(self.auth_ticket_handle)
		self.auth_ticket_handle = nil
	end

	set_state(self, STATES.DISCONNECTED)
	if MPAPI.networking.nakama_lobby then
		MPAPI.networking.nakama_lobby.reset()
	end
	self.player_id = nil
	self.session_token = nil
	self.nakama_session = nil
	self._session_waiters = nil
end

MPAPI.networking.connection = connection
