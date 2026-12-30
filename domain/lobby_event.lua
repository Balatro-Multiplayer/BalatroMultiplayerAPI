-- Event names a lobby object fires to its listeners. The PLAYER_*, METADATA_CHANGED,
-- HOST_CHANGED and LOBBY_CLOSED values double as the server event-message `type`
-- field (see api/lobby/events.lua); CONNECTED/DISCONNECTED/ERROR/PLAYER_INFO are
-- client-side only. Values are the wire strings, so external listeners that pass
-- string literals to lobby:on(...) keep working.
MPAPI.LobbyEvent = {
	CONNECTED = 'connected',
	DISCONNECTED = 'disconnected',
	ERROR = 'error',
	-- Client-side only, never a server LobbyEvent.type: set by MPAPI.set_player_ready
	-- (api/lobby/ready.lua), called by any gamemode's own ready-broadcast handler.
	PLAYER_READY_CHANGED = 'player_ready_changed',
	-- Client-side only: the server started (or restarted) the game
	-- (mpapi_start_game / mpapi_restart_game, Nakama lobbies). Args: { run_id,
	-- seed, stake, options, players, restarted? }. See api/action/builtin.lua.
	GAME_STARTED = 'game_started',
	-- The server ended the game: every result is in, the result clock ran
	-- out, the players cancelled it, or the host abandoned it (Nakama lobbies). Also a server event
	-- type. Args: { run_id, status, placements }.
	GAME_ENDED = 'game_ended',
	-- Client-side only: a player contested the started game (mpapi_contest,
	-- Nakama lobbies). Fires on every client in the game, the contester
	-- included. Args: { by, against } (player ids).
	CONTESTED = 'contested',
	-- Client-side only: a player voted to cancel the started game
	-- (mpapi_cancel_vote, Nakama lobbies). Args: { player_id, count, total,
	-- window } (window: seconds until the vote lapses).
	CANCEL_VOTE = 'cancel_vote',
	-- Cancelling the running game uses one of each player's late cancels from
	-- now on (a ranked game after its first PvP blind). Also a server event
	-- type. Args: how many this client's player has left this week.
	CANCEL_LATE = 'cancel_late',
	-- Client-side only: the server is restarting (Nakama lobbies). The
	-- connection drops next and the lobby is rejoined, under the same code,
	-- once the server is back. Args: { grace_seconds }.
	SERVER_RESTARTING = 'server_restarting',
	-- Client-side only: this client's own socket dropped and the lobby is being rejoined
	-- (Nakama lobbies), then the rejoin is done. No args.
	CONNECTION_DROPPED = 'connection_dropped',
	CONNECTION_RESTORED = 'connection_restored',
	-- Client-side only: this client rejoined a running game it had dropped out
	-- of, and the server sent what the others logged meanwhile (Nakama
	-- lobbies). Args: { { playerId, events = { {t, opcode, args}, ... } }, ... }.
	REPLAY_TAIL = 'replay_tail',
	-- Client-side only: the game's Setup changed (a step opened, a ban,
	-- pick or vote landed, a step closed). Args: { open, results } (see
	-- api/setup.lua).
	SETUP_CHANGED = 'setup_changed',
	PLAYER_JOINED = 'player_joined',
	PLAYER_LEFT = 'player_left',
	PLAYER_KICKED = 'player_kicked',
	PLAYER_DISCONNECTED = 'player_disconnected',
	PLAYER_RECONNECTED = 'player_reconnected',
	PLAYER_INFO = 'player_info',
	-- A player started, or finished, replaying its own run after a crash (it
	-- has joined, so its seat is safe). Also a server event type. Args:
	-- player_id, catching_up (boolean). The roster entry's `catching_up` is
	-- already updated when this fires.
	PLAYER_CATCHING_UP = 'player_catching_up',
	-- Client-side only: a player already in the lobby got a different
	-- standing (domain/standing.lua) through PLAYER_INFO. Args: player_id,
	-- standing, the standing before (nil when the server hadn't said yet).
	-- Not fired for a player's first info, nor when only their mods or name
	-- came again.
	PLAYER_STANDING_CHANGED = 'player_standing_changed',
	-- Client-side only: a server snapshot replaced the roster and the metadata (a join, or a
	-- rejoin after a socket drop). Fires just before METADATA_CHANGED. Args: the snapshot.
	SNAPSHOT_APPLIED = 'snapshot_applied',
	METADATA_CHANGED = 'metadata_changed',
	HOST_CHANGED = 'host_changed',
	LOBBY_CLOSED = 'lobby_closed',
	-- Client-side only: the lobby's group casual queue changed (op 112, or a
	-- snapshot). Args: lobby.group_queue (nil once over), and for op 112 the
	-- server's payload (its reason / requeue).
	GROUP_QUEUE = 'group_queue',
}
