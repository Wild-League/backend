local Http = require("src.services.http")

local Access = {}

local REALM = 'Bearer realm="api"'

local function unauthorized(payload)
	return {
		status = 401,
		headers = {
			["WWW-Authenticate"] = REALM,
		},
		json = payload,
	}
end

local function invalid_token(message)
	return unauthorized({
		detail = "Given token not valid for any token type",
		code = "token_not_valid",
		messages = {
			{
				token_class = "AccessToken",
				token_type = "access",
				message = message,
			},
		},
	})
end

function Access.missing()
	return unauthorized({
		detail = "Authentication credentials were not provided.",
	})
end

-- simplejwt splits on whitespace and accepts only the "Bearer" scheme.
function Access.parse_authorization(header)
	if type(header) ~= "string" or header == "" then
		return nil, "absent"
	end
	local parts = {}
	for part in header:gmatch("%S+") do
		parts[#parts + 1] = part
	end
	if #parts == 0 then
		return nil, "absent"
	end
	if parts[1] ~= "Bearer" then
		return nil, "ignore"
	end
	if #parts ~= 2 then
		return nil, "bad"
	end
	return parts[2]
end

local function authorization_header()
	local headers = ngx.req.get_headers()
	local value = headers["authorization"]
	if value == nil then
		value = ngx.var.http_authorization
	end
	if type(value) == "table" then
		value = value[1]
	end
	if type(value) ~= "string" or value == "" then
		return nil
	end
	return value
end

-- nil, nil: anonymous. nil, response: 401 or 500. user, nil: authenticated.
function Access.authenticate()
	local token, kind = Access.parse_authorization(authorization_header())
	if kind == "absent" or kind == "ignore" then
		return nil, nil
	end
	if kind == "bad" then
		return nil, unauthorized({
			detail = "Authorization header must contain two space-delimited values",
			code = "bad_authorization_header",
		})
	end

	local JWTService = require("src.services.jwt_service")
	local config = require("lapis.config").get()
	local user_id, failure, message = JWTService.read_access(config.secret, token)
	if not user_id then
		if failure == "server" then
			return nil, Http.server_error("access token: " .. tostring(message))
		end
		if failure == "identity" then
			return nil, unauthorized({
				detail = "Token contained no recognizable user identification",
				code = "token_not_valid",
			})
		end
		return nil, invalid_token(message)
	end

	local UserService = require("src.services.user_service")
	local found, user = pcall(UserService.find_by_id, user_id)
	if not found then
		return nil, Http.server_error("access user: " .. tostring(user))
	end
	if not user then
		return nil, unauthorized({
			detail = "User not found",
			code = "user_not_found",
		})
	end
	user.id = tonumber(user.id)
	return user, nil
end

function Access.require_user()
	local user, err = Access.authenticate()
	if err then
		return nil, err
	end
	if not user then
		return nil, Access.missing()
	end
	return user
end

return Access
