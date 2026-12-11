MPAPI.matchmaking = MPAPI.matchmaking or {}

-- Queues are Nakama matchmaker tickets (the server makes the lobby, see
-- BalatroMultiplayerServer nakama/src/matchmaking).

-- How far apart two ranked ratings may be to be matched: the window starts at
-- RANKED_SPREAD_INITIAL and grows by RANKED_SPREAD_EXPAND_RATE for every
-- RANKED_SPREAD_EXPAND_SECS spent queueing, up to RANKED_SPREAD_CAP. These are
-- the pre-Nakama server's numbers and rule (apps/server features/matchmaking
-- elo.service.ts + queue.ts runRankedQueue on the mqtt branch).
MPAPI.matchmaking.RANKED_SPREAD_INITIAL = 150
MPAPI.matchmaking.RANKED_SPREAD_EXPAND_RATE = 50
MPAPI.matchmaking.RANKED_SPREAD_EXPAND_SECS = 30
MPAPI.matchmaking.RANKED_SPREAD_CAP = 600
local DEFAULT_RATING = 600

-- The ranked window after `wait_secs` in the queue. Pure.
MPAPI.matchmaking.ranked_spread = function(wait_secs)
	local M = MPAPI.matchmaking
	local steps = math.floor(math.max(0, wait_secs or 0) / M.RANKED_SPREAD_EXPAND_SECS)
	return math.min(M.RANKED_SPREAD_INITIAL + steps * M.RANKED_SPREAD_EXPAND_RATE, M.RANKED_SPREAD_CAP)
end

-- Seconds in the queue at which the ranked ticket is next swapped for a
-- fresh one: every RANKED_SPREAD_EXPAND_SECS, also once the window is at the
-- cap, and at `open_at` (the second an instant range opens up, see
-- instant_open_at) when that falls before the next step. A Nakama ticket
-- searches only on its first matchmaker pass (later it is only found by
-- others' searches), so the fresh ticket is what lets a long wait's wide
-- window take in players who queued after it, as the old server's
-- oldest-entry anchor did. Pure.
MPAPI.matchmaking.next_requeue_at = function(wait_secs, open_at)
	local M = MPAPI.matchmaking
	local wait = math.max(0, wait_secs or 0)
	local steps = math.floor(wait / M.RANKED_SPREAD_EXPAND_SECS)
	local step_at = (steps + 1) * M.RANKED_SPREAD_EXPAND_SECS
	if open_at and open_at > wait and open_at < step_at then
		return open_at
	end
	return step_at
end

-- Instant queue ranges (set on the website, served by the queue_ranges RPC):
-- a ranked player rated at or above `floor` (or at or below `ceiling`) queues
-- among everyone in that range at once, instead of in the growing window
-- around their own rating. Once they have waited the time the normal window
-- needs to reach the range's edge, times the range's multiplier, the normal
-- window applies as well and the range itself grows past its edge at the
-- window's rate (INSTANT_EXTRA_CAP at most). `ranges` is the RPC's answer
-- ({floor, ceiling, floorMultiplier, ceilingMultiplier}, an edge that is not a
-- number is not set).
MPAPI.matchmaking.INSTANT_EXTRA_CAP = MPAPI.matchmaking.RANKED_SPREAD_CAP - MPAPI.matchmaking.RANKED_SPREAD_INITIAL

-- Seconds the normal window takes to span `gap` rating points; a gap past the
-- cap takes as long as the cap does. Pure.
MPAPI.matchmaking.secs_to_span = function(gap)
	local M = MPAPI.matchmaking
	local reach = math.min(math.max(gap or 0, 0), M.RANKED_SPREAD_CAP)
	local steps = math.max(0, math.ceil((reach - M.RANKED_SPREAD_INITIAL) / M.RANKED_SPREAD_EXPAND_RATE))
	return steps * M.RANKED_SPREAD_EXPAND_SECS
end

local function number_or(value, default)
	if type(value) == 'number' then
		return value
	end
	return default
end

-- Which range a rating is in: 'upper' or 'lower' with the range's edge, the
-- rating's distance from it and its wait multiplier; nil for neither. Pure.
MPAPI.matchmaking.instant_side = function(rating, ranges)
	if type(ranges) ~= 'table' or type(rating) ~= 'number' then
		return nil
	end
	local floor, ceiling = ranges.floor, ranges.ceiling
	if type(floor) == 'number' and rating >= floor then
		return 'upper', floor, rating - floor, math.max(0.1, number_or(ranges.floorMultiplier, 1))
	end
	if type(ceiling) == 'number' and rating <= ceiling then
		return 'lower', ceiling, ceiling - rating, math.max(0.1, number_or(ranges.ceilingMultiplier, 1))
	end
	return nil
end

-- The second an instant range opens up for this rating, nil when it is in no
-- range. Pure.
MPAPI.matchmaking.instant_open_at = function(rating, ranges)
	local M = MPAPI.matchmaking
	local side, _, gap, multiplier = M.instant_side(rating, ranges)
	if not side then
		return nil
	end
	return M.secs_to_span(gap) * multiplier
end

-- The rating bounds of a ranked ticket after `wait_secs` in the queue: lo and
-- hi, either nil for no bound. Pure.
MPAPI.matchmaking.ranked_window = function(rating, wait_secs, ranges)
	local M = MPAPI.matchmaking
	local wait = math.max(0, wait_secs or 0)
	local spread = M.ranked_spread(wait)
	local lo, hi = rating - spread, rating + spread
	local side, edge = M.instant_side(rating, ranges)
	if not side then
		return lo, hi
	end
	local open_at = M.instant_open_at(rating, ranges)
	local extra = 0
	if wait >= open_at then
		local steps = math.floor((wait - open_at) / M.RANKED_SPREAD_EXPAND_SECS)
		extra = math.min(steps * M.RANKED_SPREAD_EXPAND_RATE, M.INSTANT_EXTRA_CAP)
	end
	if side == 'upper' then
		-- Before the range opens up it is the only window.
		if wait < open_at then
			return edge, nil
		end
		return math.min(lo, edge - extra), nil
	end
	if wait < open_at then
		return nil, edge
	end
	return nil, math.max(hi, edge + extra)
end

-- The matchmaker ticket for a queue attempt. Pure. A ticket only matches
-- others asking for the same mod, mode and kind; a ranked one also only
-- ones rated within `spread` (default RANKED_SPREAD_INITIAL) of `rating`, or,
-- given the queue's instant `ranges` and the `wait_secs` already queued, the
-- window ranked_window makes. The mode is the bare board name (a 'ranked:' key
-- prefix dropped), like the rating RPCs.
MPAPI.matchmaking._nakama_ticket = function(opts, ranked, rating, spread, ranges, wait_secs)
	local mode = tostring(opts.game_mode):gsub('^ranked:', '')
	local kind = ranked and 'ranked' or 'casual'
	local query = string.format('+properties.modId:%s +properties.mode:%s +properties.kind:%s', opts.mod_id, mode, kind)
	local numbers
	if ranked then
		rating = rating or DEFAULT_RATING
		local lo, hi
		if ranges then
			lo, hi = MPAPI.matchmaking.ranked_window(rating, wait_secs, ranges)
		else
			spread = spread or MPAPI.matchmaking.RANKED_SPREAD_INITIAL
			lo, hi = rating - spread, rating + spread
		end
		if lo then
			query = query .. string.format(' +properties.rating:>=%d', math.floor(lo))
		end
		if hi then
			query = query .. string.format(' +properties.rating:<=%d', math.ceil(hi))
		end
		numbers = { rating = rating }
	end
	local min_count = opts.min_players or 2
	local max_count = opts.max_players or opts.min_players or 2
	local count_multiple
	if opts.teams then
		-- A Teams game: every ticket says so (the server refuses a match whose
		-- tickets disagree, nakama/src/matchmaking/matched.ts planMatch) and
		-- only matches tickets that do, in even numbers.
		query = query .. ' +properties.teams:>=1'
		numbers = numbers or {}
		numbers.teams = 1
		count_multiple = 2
		min_count = min_count + (min_count % 2)
		max_count = math.max(min_count, max_count - (max_count % 2))
	end
	return {
		min_count = min_count,
		max_count = max_count,
		count_multiple = count_multiple,
		query = query,
		strings = { modId = opts.mod_id, mode = mode, kind = kind },
		numbers = numbers,
	}
end

-- The server keeps no ticket across a dropped socket (a network blip, or a
-- server restart): queue again, once a socket is open, for every handle whose
-- ticket went with it.
MPAPI.matchmaking._on_nakama_tickets_lost = function(lost)
	local mm = MPAPI._internal.mm
	if not mm then
		return
	end
	local gone = {}
	for _, id in ipairs(lost) do
		gone[id] = true
	end
	for _, handle in ipairs(mm.handles) do
		if handle._nakama_ticket and gone[handle._nakama_ticket] and not handle._left and handle._nakama_requeue then
			handle._nakama_ticket = nil
			MPAPI.match_log('debug', '[matchmaking] ticket lost with the socket; queueing again')
			handle._nakama_requeue()
		end
	end
end

-- Seconds since the handle first queued (love.timer is real time, unlike the
-- game's event timers).
local function queue_wait(handle)
	return love.timer.getTime() - (handle._queued_at or love.timer.getTime())
end

-- The answer to a refused ticket. The socket error is English text only, so
-- the standing is asked again: when it now refuses, the mods overlay names
-- the mods or the missing launcher verification (api/connection/standing.lua);
-- otherwise the server's wording is shown as it is. `ranked` says which queue
-- the ticket was for: Ranked is the one that needs the launcher, so a refused
-- ranked ticket of an unverified account (e.g. the one a dropped socket
-- re-queues) says to restart the game, not just the server's bare English.
-- Only when the server's own refusal IS the missing verification, though: a
-- queue ban or Ranked switched off shows its own wording, not a restart hint.
-- (The text is a wire contract with the server's integrity refusal.)
local function is_integrity_refusal(err)
	return tostring(err):lower():find('integrity verification required', 1, true) ~= nil
end
MPAPI.matchmaking._is_integrity_refusal = is_integrity_refusal

local function show_ticket_refusal(err, ranked)
	local function show_text()
		if MPAPI.show_notice then
			MPAPI.show_notice('k_queue_failed_title', tostring(err))
		end
	end
	if not MPAPI.refresh_account_standing then
		show_text()
		return
	end
	MPAPI.refresh_account_standing(function(_, view)
		local kind = ranked and is_integrity_refusal(err) and MPAPI.QueueKind.RANKED or MPAPI.QueueKind.CASUAL
		local official = MPAPI._internal.conn and MPAPI._internal.conn.is_official_server and MPAPI._internal.conn.is_official_server()
		local refusal = view and MPAPI.standing.queue_refusal(view, kind, MPAPI.is_launcher_verified(), official)
		if refusal then
			MPAPI.show_standing_refusal(refusal)
		else
			show_text()
		end
	end)
end

MPAPI.matchmaking._show_ticket_refusal = show_ticket_refusal

local function nakama_queue(opts, handle, ranked)
	local NL = MPAPI.networking.nakama_lobby
	local function on_matched(match_id)
		MPAPI._internal.mm.on_nakama_matched(handle, match_id)
	end
	local schedule_requeue
	-- The answer to a ticket add: `first` for a fresh queue attempt (QUEUED
	-- fires), false for a fresh ticket replacing one.
	local function on_ticket(first)
		return function(err, ticket)
			if err then
				MPAPI._internal.mm.remove_handle(handle)
				handle:_fire(MPAPI.MatchmakingEvent.ERROR, MPAPI.make_error(MPAPI.ErrorKind.SERVER, tostring(err)))
				-- The server's refusal (queue ban, queue switched off, the
				-- account's standing) is the player's only answer to pressing
				-- QUEUE; say it on screen.
				show_ticket_refusal(err, ranked)
				return
			end
			if handle._left or handle.match_id then
				NL.unqueue(ticket)
				return
			end
			handle._nakama_ticket = ticket
			if first then
				local mm = MPAPI._internal.mm
				if mm.queue_timer then mm.queue_timer.start() end
				handle:_fire(MPAPI.MatchmakingEvent.QUEUED, nil)
			end
			if ranked then
				schedule_requeue(ticket)
			end
		end
	end
	local function open(rating, ranges)
		if handle._left then
			return
		end
		handle._nakama_rating = rating
		handle._nakama_ranges = ranges
		handle._nakama_spread = ranked and MPAPI.matchmaking.ranked_spread(queue_wait(handle)) or nil
		NL.queue(
			MPAPI.matchmaking._nakama_ticket(opts, ranked, rating, handle._nakama_spread, ranges, queue_wait(handle)),
			on_matched,
			on_ticket(true)
		)
	end
	-- Nakama can't change a ticket's query, and a ticket searches only on its
	-- first pass, so each RANKED_SPREAD_EXPAND_SECS the ticket is swapped for a
	-- fresh one at the window reached by then (the old one is withdrawn
	-- first: one that already matched carries on to its lobby).
	-- (_requeue_floor: the step last fired, so float rounding in the clock
	-- can't count it twice.)
	schedule_requeue = function(ticket)
		local open_at = MPAPI.matchmaking.instant_open_at(handle._nakama_rating or DEFAULT_RATING, handle._nakama_ranges)
		local at = MPAPI.matchmaking.next_requeue_at(math.max(queue_wait(handle), handle._requeue_floor or 0), open_at)
		NL.after(math.max(0, at - queue_wait(handle)), function()
			if handle._left or handle.match_id or handle._nakama_ticket ~= ticket then
				return
			end
			handle._requeue_floor = at
			local spread = MPAPI.matchmaking.ranked_spread(math.max(queue_wait(handle), at))
			if spread > (handle._nakama_spread or 0) then
				MPAPI.match_log('debug', '[matchmaking] widening the ranked window to +-' .. spread)
			end
			local fresh = MPAPI.matchmaking._nakama_ticket(
				opts,
				ranked,
				handle._nakama_rating,
				spread,
				handle._nakama_ranges,
				math.max(queue_wait(handle), at)
			)
			NL.requeue(ticket, fresh, on_matched, function(err, new_ticket)
				if err == nil and new_ticket == nil then
					-- The old ticket was already spent (matched, or lost with
					-- the socket): its own path carries on.
					return
				end
				if not err then
					handle._nakama_spread = spread
				end
				on_ticket(false)(err, new_ticket)
			end)
		end)
	end
	local function start()
		if not ranked then
			open(nil)
			return
		end
		-- Ranked tickets carry the player's rating; an unreadable one queues at the default.
		MPAPI.matchmaking.get_rating(opts.mod_id, opts.game_mode, nil, nil, function(err, data)
			local rating = not err and data and tonumber(data.rating) or nil
			-- The queue's instant ranges; without an answer the normal window applies.
			local body = { modId = opts.mod_id, mode = (tostring(opts.game_mode):gsub('^ranked:', '')) }
			NL.rpc('queue_ranges', body, function(range_err, ranges)
				open(rating, not range_err and type(ranges) == 'table' and ranges or nil)
			end)
		end)
	end
	-- A refused match spends the ticket (api/connection/moderation.lua), as
	-- does a dropped socket (on_tickets_lost below). Queueing again keeps the
	-- time already waited, so the window doesn't shrink back.
	handle._nakama_requeue = start
	handle._nakama_ranked = ranked
	handle._queued_at = love.timer.getTime()
	start()
end

-- Queue for a single mode. Returns a handle, or nil if not connected.
--
-- opts.ranked (or opts.lobby_type == MPAPI.LobbyType.RANKED) is an explicit
-- signal the caller sets - there's no way to infer ranked-ness from
-- game_mode/modId alone (see domain/lobby_type.lua and
-- gamemode/definition.lua's has_ranked_mode, which only says a mode *can*
-- have a ranked variant, not that this particular call is for it). When
-- set, this refuses to queue at all unless the launcher's anti-cheat
-- supervision channel is active and currently healthy
-- (anticheat/launcher_channel.lua) - the mod-side half of "the game
-- confirms ranked mode when connecting to a lobby". A Casual launch (or the
-- game started outside BET entirely) never sets MPAPI.anticheat.active, so
-- this only ever blocks a genuine ranked queue attempt made without a
-- supervising launcher; every non-ranked queue() call is unaffected.
--
-- Unlike the plain "not connected" guard below (bare nil - nothing was ever
-- attempted), a refused ranked attempt still returns a real handle that
-- fires MPAPI.MatchmakingEvent.ERROR (kind = ANTICHEAT_REQUIRED) on the next
-- tick - same contract a server-side queue_matchmaking failure already gets
-- further down this function - so a caller that always does
-- `local h = queue(opts); h:on('error', fn)` gets one consistent, listenable
-- signal instead of having to separately guard against a silent nil. The
-- fire is deferred a tick (not inline here) so that :on('error', fn) call
-- has a chance to run first - same deferred-event convention
-- create_local_lobby (api/lobby/public.lua) uses for its own synchronous
-- CONNECTED. Never added to mm.handles: no server-side queue entry exists
-- for it, so there's nothing for leave()/dispatch to ever reach.
MPAPI.matchmaking.queue = function(opts)
	local mm = MPAPI._internal.mm
	local conn = MPAPI.get_connection()
	if not conn or conn:get_state() ~= MPAPI.ConnectionState.CONNECTED then
		MPAPI.sendWarnMessage('[mmdbg] matchmaking.queue: not connected (conn=' .. tostring(conn ~= nil) .. ' state=' .. tostring(conn and conn:get_state()) .. ')')
		if MPAPI.show_notice then
			MPAPI.show_notice('k_status_offline', localize('k_lobby_not_connected'))
		end
		return nil
	end

	local wants_ranked = opts.ranked or opts.lobby_type == MPAPI.LobbyType.RANKED

	-- Heuristic-only integration check: MPAPI cannot trust an arbitrary
	-- game_mode string's contents (see this function's own doc comment on
	-- why ranked-ness can't be inferred), so this never blocks anything -
	-- only a real opts.ranked/opts.lobby_type gets the gate below. But a
	-- game_mode that LOOKS like it encodes "ranked" (e.g. a "ranked:" key
	-- prefix, a convention some consuming mods use for their own
	-- leaderboard/pool separation) while wants_ranked is false is a strong
	-- smell that a mod author meant to set the flag and forgot - exactly
	-- the failure mode that let a ranked-looking queue attempt skip the
	-- anti-cheat gate entirely in practice. Surfaced here, in the same
	-- debug log a mod author is already watching during their own testing,
	-- rather than staying silent until someone notices anti-cheat wasn't
	-- actually enforced.
	if not wants_ranked and type(opts.game_mode) == 'string' and opts.game_mode:lower():find('ranked', 1, true) then
		MPAPI.sendWarnMessage('[mmdbg] matchmaking.queue: game_mode "' .. opts.game_mode .. '" (mod='
			.. tostring(opts.mod_id) .. ') looks ranked but opts.ranked/opts.lobby_type was not set - the '
			.. 'launcher anti-cheat gate was NOT applied to this queue attempt. If this is really a ranked '
			.. 'queue, pass ranked=true or lobby_type=MPAPI.LobbyType.RANKED explicitly.')
	end

	-- A handle for a queue refused before any ticket is sent: it fires
	-- ERROR a tick later (see this function's doc comment) and is never
	-- added to mm.handles.
	local function refused_handle(err)
		local handle = MPAPI.matchmaking._make_handle(opts.mod_id, opts.game_mode)
		G.E_MANAGER:add_event(Event({
			func = function()
				handle:_fire(MPAPI.MatchmakingEvent.ERROR, err)
				return true
			end,
		}))
		return handle
	end

	-- Only the Official server needs the launcher for Ranked; on any other
	-- server its own integrity setting decides.
	if wants_ranked and MPAPI._internal.conn.is_official_server() then
		local A = MPAPI.anticheat
		local anticheat_ok = A ~= nil and A.active and A.launcher_connected and not A.launcher_supervision_lost
		if not anticheat_ok then
			local reason = 'no active/healthy launcher anti-cheat supervision (active=' .. tostring(A and A.active)
				.. ' launcher_connected=' .. tostring(A and A.launcher_connected)
				.. ' supervision_lost=' .. tostring(A and A.launcher_supervision_lost) .. ')'
			MPAPI.sendWarnMessage('matchmaking.queue: refusing a ranked queue attempt - ' .. reason)
			return refused_handle(MPAPI.make_error(MPAPI.ErrorKind.ANTICHEAT_REQUIRED, reason))
		end
	end

	-- The account's standing (api/connection/standing.lua): a game that
	-- reported mods outside the allowlist, or none, may not queue either
	-- kind. This is the mod check only; ranked's verification is the
	-- anticheat gate above. An unknown standing passes and the server decides.
	local standing_refusal = MPAPI.standing.queue_refusal(MPAPI.account_standing(), MPAPI.QueueKind.CASUAL, MPAPI.is_launcher_verified())
	if standing_refusal then
		MPAPI.match_log('debug', '[mmdbg] matchmaking.queue: refused by standing (' .. standing_refusal.code .. ')')
		MPAPI.show_standing_refusal(standing_refusal)
		return refused_handle(MPAPI.standing_refusal_error(standing_refusal))
	end

	MPAPI.match_log('debug', '[mmdbg] matchmaking.queue mod=' .. tostring(opts.mod_id) .. ' gameMode=' .. tostring(opts.game_mode) .. ' min=' .. tostring(opts.min_players) .. ' max=' .. tostring(opts.max_players))

	local handle = MPAPI.matchmaking._make_handle(opts.mod_id, opts.game_mode)
	mm.handles[#mm.handles + 1] = handle

	nakama_queue(opts, handle, wants_ranked and true or false)
	return handle
end

-- Queue for multiple modes simultaneously. Returns array of handles.
MPAPI.matchmaking.queue_all = function(modes)
	local handles = {}
	for _, mode in ipairs(modes) do
		local h = MPAPI.matchmaking.queue(mode)
		if h then
			handles[#handles + 1] = h
		end
	end
	return handles
end

-- Leave all active queues.
MPAPI.matchmaking.leave_all = function()
	local mm = MPAPI._internal.mm
	local conn = MPAPI.get_connection()
	if not conn then
		return
	end

	-- Clear local handles first
	local old = mm.handles
	mm.handles = {}

	-- Mark all as left, and tell each handle's subscribers, as handle:leave()
	-- does: a consumer mod's queue UI (SPDRN's Queue/Cancel pillar) otherwise
	-- still shows the search as running.
	for _, h in ipairs(old) do
		h._left = true
	end
	for _, h in ipairs(old) do
		h:_fire('left')
	end

	MPAPI.networking.nakama_lobby.unqueue_all()

	-- A group queue (forming or queued) ends for the whole group.
	local Group = MPAPI.matchmaking.group
	if Group and Group.is_active and Group.is_active() then
		Group.cancel()
	end
end

-- MPAPI.matchmaking.queue_group (queue the whole private lobby as one group,
-- host only) lives in api/matchmaking/group/queue.lua.

-- Ratings live on the Nakama server (BalatroMultiplayerServer nakama/src/rating)
-- and are read through its RPCs. Its boards are keyed by the bare mode, so a
-- queue's 'ranked:' prefix is dropped.
local function nakama_mode(game_mode)
	return (tostring(game_mode):gsub('^ranked:', ''))
end

local function nakama_rating_rpc(id, mod_id, game_mode, callback, player_id)
	local body = { modId = mod_id, mode = nakama_mode(game_mode), playerId = player_id }
	MPAPI.networking.nakama_lobby.rpc(id, body, function(err, data)
		if err then
			callback(MPAPI.make_error(MPAPI.ErrorKind.SERVER, tostring(err)), nil)
			return
		end
		callback(nil, data)
	end)
end

-- Fetch a rating for a given mode. season may be nil to use the active
-- season. player_id may be nil to fetch the local player's own rating
-- (ratings are already fully public via get_leaderboard's entries array, so
-- fetching an arbitrary other player's -- e.g. a current lobby opponent's --
-- is just as unrestricted server-side).
MPAPI.matchmaking.get_rating = function(mod_id, game_mode, season, player_id, callback)
	-- player_id is a lobby roster id, which is the Nakama user id.
	nakama_rating_rpc('rating_get', mod_id, game_mode, callback, player_id)
end

-- Fetch leaderboard for a given mode. season may be nil to use the active season.
-- An entry's seasonBest is score text on a score board (show it with
-- MPAPI.BigScore.display) and a number of milliseconds on a time board.
MPAPI.matchmaking.get_leaderboard = function(mod_id, game_mode, season, opts, callback)
	-- Entries sorted by rank, plus the caller's own entry.
	nakama_rating_rpc('leaderboard_get', mod_id, game_mode, function(err, data)
		if err then
			callback(err, nil)
			return
		end
		local own = MPAPI.get_replay_player_id()
		local entries, player_entry = {}, nil
		for _, e in ipairs(data.entries or {}) do
			local entry = {
				rank = e.rank,
				playerId = e.playerId,
				displayName = MPAPI.plain_letters(e.name),
				rating = e.rating,
				wins = e.wins,
				losses = e.losses,
				gamesPlayed = e.gamesPlayed,
				seasonBest = e.seasonBest,
			}
			entries[#entries + 1] = entry
			if e.playerId == own then
				player_entry = entry
			end
		end
		callback(nil, { entries = entries, playerEntry = player_entry })
	end)
end

-- Live "N queued / M in game" counts per gameMode for mod_id. callback(err, data)
-- where data = { modId, gameModes = { [game_mode] = { queued, inMatch }, ... } }
-- (a gameMode absent from gameModes means 0/0). Most callers want
-- MPAPI.matchmaking.create_queue_counts_poller (queue_counts_poller.lua)
-- instead of calling this directly on a timer themselves.
MPAPI.matchmaking.get_queue_counts = function(mod_id, callback)
	-- Nakama queues are matchmaker tickets: the module counts them.
	MPAPI.networking.nakama_lobby.rpc('queue_counts', { modId = mod_id }, function(err, data)
		if err then
			callback(MPAPI.make_error(MPAPI.ErrorKind.SERVER, tostring(err)), nil)
			return
		end
		callback(nil, data)
	end)
end
