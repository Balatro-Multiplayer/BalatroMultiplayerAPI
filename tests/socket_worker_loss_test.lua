-- Contract tests for worker isolation and loss. Run from the MPAPI
-- repository root: luajit tests/socket_worker_loss_test.lua
local checks = 0
local function check(condition, message)
	checks = checks + 1
	assert(condition, message)
end

package.path = 'lib/?.lua;' .. package.path

local function channel()
	local queue = {}
	return {
		push = function(_, v)
			queue[#queue + 1] = v
		end,
		pop = function()
			return table.remove(queue, 1)
		end,
	}
end

local last_thread
love = {
	thread = {
		newThread = function()
			last_thread = {
				start = function(self, tx, rx)
					self.tx, self.rx = tx, rx
				end,
				getError = function(self)
					return self.error
				end,
			}
			return last_thread
		end,
		newChannel = channel,
	},
	filesystem = { newFileData = function() end },
	timer = {
		getTime = function()
			return 0
		end,
	},
}
NFS = {
	read = function()
		return ''
	end,
}
MPAPI = {
	path = '',
	load_mpapi_file = function()
		return {
			read_single_module = function()
				return {}
			end,
		}
	end,
}

local engine = dofile('lib/nakama/engine/love.lua')

-- Leave an unrelated RPC stalled. Verification must finish without waiting
-- for it and a failed worker must only fail its own callbacks.
local client = require('nakama.nakama').create_client({ host = 'h', port = 1, engine = engine })
local ordinary, answer, start
client.rpc_func('leaderboard', '{}', nil, function(r)
	ordinary = r
end)
local slow = last_thread
client.rpc_func('launcher_challenge_answer', '{}', nil, function(r)
	answer = r
end)
local fast = last_thread
check(slow ~= fast, 'a challenge answer has its own worker')
fast.tx:pop() -- setup
fast.tx:pop() -- module sources
local request = fast.tx:pop()
fast.rx:push({ id = request.id, status = 200, body = '{"payload":"{}"}' })
engine.update()
check(answer and answer.payload == '{}' and not ordinary, 'the answer completes first')

client.rpc_func('launcher_session_start', '{}', nil, function(r)
	start = r
end)
check(last_thread == fast, 'session start uses the verification worker')
slow.error = 'boom'
engine.update()
check(ordinary and ordinary.error and not start, 'ordinary worker loss leaves verification pending')
fast.rx:push({ id = fast.tx:pop().id, status = 200, body = '{"payload":"{}"}' })
engine.update()
check(start and not start.error, 'verification still completes')
client.session_refresh('token', nil, function()
	error('shutdown must drop pending callbacks')
end)
check(last_thread == fast, 'a required token refresh cannot queue behind ordinary RPCs')
fast.tx:pop()
engine.shutdown()
check(fast.tx:pop() == 'shutdown', 'shutdown stops the verification worker')

local function new_socket()
	local s = engine.socket_create({ host = 'h', port = 1, bearer_token = 't' }, function() end)
	s.requests = {}
	engine.socket_connect(s, function(ok, message)
		s.connect_result = { ok = ok, message = message }
	end)
	return s, s.connection, last_thread
end

-- A thread that dies before it connects is a failed connect.
local s, worker, thread = new_socket()
thread.error = 'boom'
engine.update()
check(s.connect_result and s.connect_result.ok == false, 'a thread error before connect fails the connect')
check(tostring(s.connect_result.message):find('boom'), 'the failed connect carries the thread error')
check(s.connection == nil, 'the dead worker is let go')

-- A thread that dies after it connects is a lost socket.
s, worker, thread = new_socket()
local lost_reason
s.on_disconnect = function(reason)
	lost_reason = reason
end
local reply
s.requests['1'] = function(result)
	reply = result
end
worker.rx:push({ type = 'connected' })
engine.update()
check(s.connect_result.ok == true, 'the connect succeeds')
thread.error = 'bad frame'
engine.update()
check(lost_reason and lost_reason:find('bad frame'), 'on_disconnect gets the thread error')
check(reply and reply.socket_closed == true and reply.error, 'a waiting request gets a socket_closed error')
check(next(s.requests) == nil, 'no request is left waiting')

-- A plain disconnect passes its reason on too.
s, worker, thread = new_socket()
lost_reason = nil
s.on_disconnect = function(reason)
	lost_reason = reason
end
worker.rx:push({ type = 'connected' })
worker.rx:push({ type = 'disconnected', message = '1006 gone' })
engine.update()
check(lost_reason == '1006 gone', 'on_disconnect gets the disconnect reason')

-- A worker the client already let go of reports nothing.
s, worker, thread = new_socket()
local told = false
s.on_disconnect = function()
	told = true
end
worker.rx:push({ type = 'connected' })
engine.update()
engine.socket_disconnect(s)
worker.rx:push({ type = 'disconnected', message = 'closed by client' })
engine.update()
check(not told, 'a socket closed on purpose does not report a loss')

print('ok ' .. checks .. ' checks')
