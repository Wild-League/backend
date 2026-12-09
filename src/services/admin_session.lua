local bit = require("bit")

local AdminSession = {}

local SESSION_TTL = 1209600

local function b64url(value)
	return (ngx.encode_base64(value):gsub("+", "-"):gsub("/", "_"):gsub("=", ""))
end

local function sign(secret, payload)
	local hmac = require("resty.openssl.hmac")
	local digest, err = hmac.new(secret, "sha256")
	if not digest then
		return nil, err
	end
	local mac, mac_err = digest:final(payload)
	if not mac then
		return nil, mac_err
	end
	return b64url(mac)
end

function AdminSession.equal(left, right)
	if type(left) ~= "string" or type(right) ~= "string" or #left ~= #right or #left == 0 then
		return false
	end
	local diff = 0
	for i = 1, #left do
		diff = bit.bor(diff, bit.bxor(left:byte(i), right:byte(i)))
	end
	return diff == 0
end

function AdminSession.csrf_token()
	local bytes, err = require("resty.random").bytes(32, true)
	if not bytes then
		return nil, err
	end
	return b64url(bytes)
end

function AdminSession.issue(secret, user_id, now)
	if type(secret) ~= "string" or secret == "" then
		return nil, "secret"
	end
	user_id = tonumber(user_id)
	if not user_id or user_id < 1 or user_id % 1 ~= 0 then
		return nil, "user"
	end
	now = now or ngx.time()
	local exp = now + SESSION_TTL
	local payload = "1." .. string.format("%.0f", user_id) .. "." .. string.format("%.0f", exp)
	local sig, err = sign(secret, payload)
	if not sig then
		return nil, err
	end
	return payload .. "." .. sig
end

function AdminSession.open(secret, token, now)
	if type(secret) ~= "string" or secret == "" or type(token) ~= "string" or #token > 400 then
		return nil
	end
	local user_text, exp_text, sig = token:match("^1%.(%d+)%.(%d+)%.(.+)$")
	if not user_text or not sig or sig == "" then
		return nil
	end
	local payload = "1." .. user_text .. "." .. exp_text
	local expected = sign(secret, payload)
	if not expected or not AdminSession.equal(expected, sig) then
		return nil
	end
	local exp = tonumber(exp_text)
	now = now or ngx.time()
	if not exp or exp <= now then
		return nil
	end
	return tonumber(user_text)
end

return AdminSession
