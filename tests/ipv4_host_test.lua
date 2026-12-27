-- Contract test: a host that is a dotted IPv4 address is used as it is, with
-- no DNS lookup; anything else (an out-of-range address, a short address, a
-- hostname) goes to DNS. When one resolved address fails, the next is tried.
-- Run from the MPAPI repository root:
-- luajit tests/ipv4_host_test.lua
local checks = 0
local function check(condition, message)
	checks = checks + 1
	assert(condition, message)
end

local lookups, connected_to
local resolved_ips, dead, attempts = { '9.9.9.9' }, {}, {}
package.loaded['socket'] = {
	dns = {
		toip = function(host)
			lookups[#lookups + 1] = host
			return resolved_ips[1], { ip = { unpack(resolved_ips) } }
		end,
	},
	tcp = function()
		return {
			settimeout = function(self, seconds)
				self.seconds = seconds
			end,
			connect = function(self, ip)
				attempts[#attempts + 1] = ip .. '/' .. self.seconds
				if dead[ip] then
					return nil, 'timeout'
				end
				connected_to = ip
				return true
			end,
			setoption = function() end,
			close = function() end,
		}
	end,
}

local net = dofile('networking/nakama_net.lua')

local function open(host)
	lookups, connected_to = {}, nil
	local stream, err = net.open(host, 7350, false, 1)
	check(stream, 'open failed for ' .. host .. ': ' .. tostring(err))
end

open('1.2.3.4')
check(#lookups == 0, 'an IPv4 address must not go to DNS')
check(connected_to == '1.2.3.4', 'an IPv4 address is connected to as it is')

for _, host in ipairs({ '256.1.1.1', '1.2.3', 'example.com' }) do
	open(host)
	check(#lookups == 1 and lookups[1] == host, host .. ' must go to DNS')
	check(connected_to == '9.9.9.9', host .. ' connects to the resolved address')
end

resolved_ips = { '1.1.1.1', '2.2.2.2' }
dead = { ['1.1.1.1'] = true }
net.open('two.example', 443, false, 10)
check(table.concat(attempts, ' ', #attempts - 1) == '1.1.1.1/3 2.2.2.2/10', 'a dead address falls back to the next one quickly')

attempts = {}
net.open('two.example', 443, false, 10)
check(table.concat(attempts, ' ') == '2.2.2.2/3', 'the address that worked is tried first')

package.loaded['openssl_ffi'] = {
	available = function()
		return false
	end,
}
dead, attempts = {}, {}
check(not net.open('tls.example', 443, true, 10), 'fails once every address has failed')
check(#attempts == 2, 'a failed TLS handshake moves on to the next address')

print('ipv4_host_test: ' .. checks .. ' checks passed')
