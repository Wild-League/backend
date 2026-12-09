local cjson = require("cjson")

local Nakama = {}

local NOTIFICATION_FRIEND_REQUEST = -1
local NOTIFICATION_FRIEND_ACCEPTED = -2
local NOTIFICATION_FRIEND_REJECTED = -3
local NOTIFICATION_FRIEND_REMOVED = -4

local function nakama_id(value)
	if type(value) ~= "string" or value == "" then
		return nil
	end
	return value
end

local function url_encode(value)
	return (tostring(value):gsub("[^%w%-_%.~]", function(char)
		return string.format("%%%02X", string.byte(char))
	end))
end

local function parse_url(url)
	if type(url) ~= "string" or url == "" then
		return nil
	end
	local scheme, rest = url:match("^(https?)://(.+)$")
	if not scheme or not rest then
		return nil
	end
	local hostport, path = rest:match("^([^/]+)(.*)$")
	if not hostport then
		return nil
	end
	if path == "" or path == "/" then
		path = ""
	else
		path = path:gsub("/+$", "")
	end
	local host, port = hostport:match("^([^:]+):(%d+)$")
	if host then
		port = tonumber(port)
	else
		host = hostport
		port = scheme == "https" and 443 or 80
	end
	local host_header = host
	local default_port = (scheme == "https" and port == 443) or (scheme == "http" and port == 80)
	if not default_port then
		host_header = host .. ":" .. tostring(port)
	end
	return {
		scheme = scheme,
		host = host,
		port = port,
		path = path,
		host_header = host_header,
	}
end

function Nakama.can_sync(actor, target)
	if not actor or not target then
		return false
	end
	local actor_id = nakama_id(actor.nakama_user_id)
	local target_id = nakama_id(target.nakama_user_id)
	return actor_id ~= nil and target_id ~= nil and actor_id ~= target_id
end

local function friends_payload(actor, target)
	return {
		user_id = nakama_id(actor.nakama_user_id),
		username = actor.username,
		friend_user_id = nakama_id(target.nakama_user_id),
	}
end

local function notification_payload(user, code, content)
	return {
		user_id = nakama_id(user.nakama_user_id),
		subject = content.event or "social",
		content = content,
		code = code,
	}
end

local function add_friends(calls, actor, target)
	if not Nakama.can_sync(actor, target) then
		return
	end
	calls[#calls + 1] = {
		rpc = "friends_add",
		payload = friends_payload(actor, target),
	}
end

local function delete_friends(calls, actor, target)
	if not Nakama.can_sync(actor, target) then
		return
	end
	calls[#calls + 1] = {
		rpc = "friends_delete",
		payload = friends_payload(actor, target),
	}
end

local function notify(calls, user, code, content)
	if not user or not nakama_id(user.nakama_user_id) then
		return
	end
	calls[#calls + 1] = {
		rpc = "send_notification",
		payload = notification_payload(user, code, content),
	}
end

function Nakama.plan_invite(requester, target, relationship_id)
	local calls = {}
	add_friends(calls, requester, target)
	notify(calls, target, NOTIFICATION_FRIEND_REQUEST, {
		event = "friend_request",
		other_username = requester.username,
		relationship_id = relationship_id,
	})
	return calls
end

function Nakama.plan_accept(accepter, requester, relationship_id)
	local calls = {}
	add_friends(calls, requester, accepter)
	add_friends(calls, accepter, requester)
	notify(calls, requester, NOTIFICATION_FRIEND_ACCEPTED, {
		event = "friend_accepted",
		other_username = accepter.username,
		relationship_id = relationship_id,
	})
	return calls
end

function Nakama.plan_reject(rejector, requester, relationship_id)
	local calls = {}
	delete_friends(calls, rejector, requester)
	delete_friends(calls, requester, rejector)
	notify(calls, requester, NOTIFICATION_FRIEND_REJECTED, {
		event = "friend_rejected",
		other_username = rejector.username,
		relationship_id = relationship_id,
	})
	return calls
end

function Nakama.plan_remove(user, other, relationship_id)
	local calls = {}
	delete_friends(calls, user, other)
	delete_friends(calls, other, user)
	notify(calls, other, NOTIFICATION_FRIEND_REMOVED, {
		event = "friend_removed",
		other_username = user.username,
		relationship_id = relationship_id,
	})
	return calls
end

function Nakama.http_request(base, http_key, rpc_id, body)
	local parsed = parse_url(base)
	if not parsed or type(http_key) ~= "string" or http_key == "" then
		return nil
	end
	return {
		scheme = parsed.scheme,
		host = parsed.host,
		port = parsed.port,
		host_header = parsed.host_header,
		path = parsed.path
			.. "/v2/rpc/"
			.. rpc_id
			.. "?http_key="
			.. url_encode(http_key)
			.. "&unwrap=true",
		body = body,
	}
end

local function post(base, http_key, rpc_id, body)
	local request = Nakama.http_request(base, http_key, rpc_id, body)
	if not request then
		return
	end
	local sock = ngx.socket.tcp()
	sock:settimeout(5000)
	local connected, connect_err = sock:connect(request.host, request.port)
	if not connected then
		return nil, connect_err
	end
	if request.scheme == "https" then
		local session, handshake_err = sock:sslhandshake(nil, request.host, false)
		if not session then
			sock:close()
			return nil, handshake_err
		end
	end
	local payload = {
		"POST ", request.path, " HTTP/1.1\r\n",
		"Host: ", request.host_header, "\r\n",
		"Content-Type: application/json\r\n",
		"Content-Length: ", tostring(#body), "\r\n",
		"Connection: close\r\n",
		"\r\n",
		body,
	}
	local sent, send_err = sock:send(payload)
	if not sent then
		sock:close()
		return nil, send_err
	end
	sock:receive("*a")
	sock:close()
	return true
end

-- Timer plus cosocket: the request returns first, and a Nakama failure stays off the HTTP status.
function Nakama.schedule(base, http_key, rpc_id, payload)
	if Nakama.http_request(base, http_key, rpc_id, "") == nil then
		return
	end
	local body = cjson.encode(payload)
	local scheduled, schedule_err = ngx.timer.at(0, function(premature)
		if premature then
			return
		end
		pcall(post, base, http_key, rpc_id, body)
	end)
	if not scheduled then
		ngx.log(ngx.ERR, "nakama timer: ", tostring(schedule_err))
	end
end

function Nakama.post_async(rpc_id, payload)
	local config = require("lapis.config").get()
	Nakama.schedule(config.nakama_url, config.nakama_http_key, rpc_id, payload)
end

function Nakama.dispatch(calls)
	for index = 1, #calls do
		local call = calls[index]
		pcall(Nakama.post_async, call.rpc, call.payload)
	end
end

return Nakama
