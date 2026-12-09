local lapis = require("lapis")
local config = require("lapis.config").get()
local prefix_route = require("src.prefix_routes")
local AuthRequest = require("src.services.auth_request")
local UserService = require("src.services.user_service")
local Password = require("src.services.password")
local Keys = require("src.services.keys")
local JWTService = require("src.services.jwt_service")

local auth = lapis.Application:extend("auth")

local INVALID_LOGIN = "No active account found with the given credentials"

local function read_body()
	ngx.req.read_body()
	local body = ngx.req.get_body_data()
	if body then
		return body
	end
	local path = ngx.req.get_body_file()
	if not path then
		return ""
	end
	local file = io.open(path, "rb")
	if not file then
		return ""
	end
	body = file:read("*a")
	file:close()
	return body or ""
end

local function bad_request(payload)
	return { status = 400, json = payload }
end

local function server_error(message)
	ngx.log(ngx.ERR, message)
	return { status = 500, json = { detail = "Internal server error" } }
end

local function empty_created()
	return {
		status = 201,
		layout = false,
		content_type = "application/json",
		"",
	}
end

local function signin()
	local data = AuthRequest.parse_json_object(read_body())
	if not data then
		return bad_request({ detail = "JSON parse error" })
	end
	local fields, field_errors = AuthRequest.signin_fields(data)
	if field_errors then
		return bad_request(field_errors)
	end

	local found, user = pcall(UserService.find_by_username, fields.username)
	if not found then
		return server_error("signin lookup: " .. tostring(user))
	end

	local matches
	if user and user.password then
		matches = Password.verify(fields.password, user.password)
	else
		local dummy, dummy_err = Password.hash(fields.password)
		if not dummy then
			return server_error("signin dummy hash: " .. tostring(dummy_err))
		end
		matches = false
	end
	if not matches then
		return { status = 401, json = { detail = INVALID_LOGIN } }
	end

	local tokens, token_err = JWTService.pair(config.secret, user.id, {
		now = ngx.time(),
		access_lifetime = config.access_token_lifetime,
		refresh_lifetime = config.refresh_token_lifetime,
	})
	if not tokens then
		return server_error("signin token: " .. tostring(token_err))
	end
	return {
		status = 200,
		json = {
			access = tokens.access,
			refresh = tokens.refresh,
		},
	}
end

local function signup()
	local data = AuthRequest.parse_json_object(read_body())
	if not data then
		return bad_request({ detail = "JSON parse error" })
	end
	local fields, field_errors, email_err = AuthRequest.signup_fields(data)
	if email_err then
		return server_error("signup email: " .. tostring(email_err))
	end
	if field_errors then
		return bad_request(field_errors)
	end

	local email_ok, email_taken = pcall(UserService.email_exists, fields.email)
	if not email_ok then
		return server_error("signup email lookup: " .. tostring(email_taken))
	end
	if email_taken then
		return bad_request({ errors = { "Email already exists" } })
	end

	local username_ok, username_taken = pcall(UserService.username_exists, fields.username)
	if not username_ok then
		return server_error("signup username lookup: " .. tostring(username_taken))
	end
	if username_taken then
		return bad_request({ errors = { "Username already exists" } })
	end

	local public_key, private_key, key_err = Keys.generate_rsa_2048()
	if not public_key then
		return server_error("signup key: " .. tostring(key_err))
	end
	local password_hash, hash_err = Password.hash(fields.password)
	if not password_hash then
		return server_error("signup hash: " .. tostring(hash_err))
	end
	if #password_hash > 100 then
		return server_error("signup hash does not fit the password column")
	end

	local base = config.api_url .. "/users/" .. fields.username
	local created, create_err = UserService.create({
		username = fields.username,
		email = fields.email,
		password = password_hash,
		display_name = "@" .. fields.username .. config.domain,
		domain = config.domain,
		type = "Person",
		level = 1,
		url = base,
		long_url = base .. "/json",
		inbox_url = base .. "/inbox/",
		outbox_url = base .. "/outbox/",
		created_at = os.date("%Y-%m-%d"),
		public_key = public_key,
		private_key = private_key,
		icon = "",
	})
	if not created then
		if create_err == "username_taken" then
			return bad_request({ errors = { "Username already exists" } })
		end
		return server_error("signup insert: " .. tostring(create_err))
	end
	return empty_created()
end

auth:post(prefix_route:add("api", "/auth/signin/", signin))
auth:post(prefix_route:add("api", "/auth/signup/", signup))

return auth
