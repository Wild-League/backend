-- simplejwt HS256 pair: token_type, exp, iat, jti, and user_id.
local jwt = require("resty.jwt")
local rand = require("resty.random")
local bit = require("bit")

local JWTService = {}

local function uuid4_hex()
	local bytes, err = rand.bytes(16, true)
	if not bytes then
		return nil, err
	end
	local raw = { bytes:byte(1, 16) }
	raw[7] = bit.bor(bit.band(raw[7], 0x0f), 0x40)
	raw[9] = bit.bor(bit.band(raw[9], 0x3f), 0x80)
	local parts = {}
	for i = 1, 16 do
		parts[i] = string.format("%02x", raw[i])
	end
	return table.concat(parts)
end

local function sign(secret, payload)
	local token, err = jwt:sign(secret, {
		header = {
			typ = "JWT",
			alg = "HS256",
		},
		payload = payload,
	})
	if not token then
		return nil, err
	end
	return token
end

function JWTService.pair(secret, user_id, opts)
	if type(secret) ~= "string" or secret == "" then
		return nil, "missing secret"
	end
	user_id = tonumber(user_id)
	if not user_id or user_id % 1 ~= 0 then
		return nil, "missing user id"
	end
	opts = opts or {}
	local now = opts.now or ngx.time()
	local access_lifetime = opts.access_lifetime or 86400
	local refresh_lifetime = opts.refresh_lifetime or 86400
	local refresh_jti, refresh_err = uuid4_hex()
	if not refresh_jti then
		return nil, refresh_err
	end
	local access_jti, access_err = uuid4_hex()
	if not access_jti then
		return nil, access_err
	end
	local refresh, err = sign(secret, {
		token_type = "refresh",
		exp = now + refresh_lifetime,
		iat = now,
		jti = refresh_jti,
		user_id = user_id,
	})
	if not refresh then
		return nil, err
	end
	local access, access_sign_err = sign(secret, {
		token_type = "access",
		exp = now + access_lifetime,
		iat = now,
		jti = access_jti,
		user_id = user_id,
	})
	if not access then
		return nil, access_sign_err
	end
	return { access = access, refresh = refresh }
end

-- Returns the access token's user id.
-- On failure: nil, "invalid", message | nil, "identity" | nil, "server", message.
function JWTService.read_access(secret, token)
	if type(secret) ~= "string" or secret == "" then
		return nil, "server", "missing secret"
	end
	if type(token) ~= "string" or token == "" then
		return nil, "invalid", "Token is invalid or expired"
	end
	local ok, jwt_obj = pcall(function()
		return jwt:verify(secret, token)
	end)
	if not ok then
		return nil, "server", tostring(jwt_obj)
	end
	if not jwt_obj.verified then
		local reason = tostring(jwt_obj.reason or "")
		if reason:find("expired", 1, true) then
			return nil, "invalid", "Token 'exp' claim has expired"
		end
		return nil, "invalid", "Token is invalid or expired"
	end
	local header = jwt_obj.header or {}
	if header.alg ~= "HS256" then
		return nil, "invalid", "Token is invalid or expired"
	end
	local payload = jwt_obj.payload or {}
	if type(payload.exp) ~= "number" then
		return nil, "invalid", "Token has no 'exp' claim"
	end
	if payload.token_type ~= "access" then
		return nil, "invalid", "Token has wrong type"
	end
	local user_id = payload.user_id
	if type(user_id) == "string" and user_id:match("^%d+$") then
		user_id = tonumber(user_id)
	end
	if type(user_id) ~= "number" or user_id % 1 ~= 0 then
		return nil, "identity"
	end
	return user_id
end

return JWTService
