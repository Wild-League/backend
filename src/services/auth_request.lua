local cjson = require("cjson")

local AuthRequest = {}

local USER_PATTERN = [[(^[-!#$%&'*+/=?^_`{}|~0-9A-Z]+(\.[-!#$%&'*+/=?^_`{}|~0-9A-Z]+)*\Z|^"([\001-\010\013\014\016-\037!#-\[\]-\177]|\\[\001-\011\013\014\016-\177])*"\Z)]]
local DOMAIN_PATTERN = [[((?:[A-Z0-9](?:[A-Z0-9-]{0,61}[A-Z0-9])?\.)+)(?:[A-Z0-9-]{2,63}(?<!-))\Z]]
local LITERAL_PATTERN = [[\[([A-F0-9:.]+)\]\Z]]

local function trim(value)
	return (value:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function take_char(value, errors, name)
	if value == nil then
		errors[name] = { "This field is required." }
		return nil
	end
	if value == cjson.null then
		errors[name] = { "This field may not be null." }
		return nil
	end
	local kind = type(value)
	if kind == "number" then
		value = tostring(value)
		kind = "string"
	end
	if kind ~= "string" then
		errors[name] = { "Not a valid string." }
		return nil
	end
	value = trim(value)
	if value == "" then
		errors[name] = { "This field may not be blank." }
		return nil
	end
	return value
end

local function full_match(value, pattern)
	local match, err = ngx.re.match(value, pattern, "ijo")
	if err then
		return nil, err
	end
	if not match then
		return false
	end
	return match[0] == value
end

local function valid_ip_literal(body)
	local octets = { body:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$") }
	if octets[1] then
		for i = 1, 4 do
			local octet = octets[i]
			local number = tonumber(octet)
			if not number or number > 255 or (octet:sub(1, 1) == "0" and #octet > 1) then
				return false
			end
		end
		return true
	end
	if not body:find(":", 1, true) then
		return false
	end
	return body:match("^[%x:]+$") ~= nil and #body >= 2
end

local function valid_email(email)
	local user_part, domain_part = email:match("^(.+)@([^@]+)$")
	if not user_part or not domain_part then
		return false
	end
	local user_ok, user_err = full_match(user_part, USER_PATTERN)
	if user_err then
		return nil, user_err
	end
	if not user_ok then
		return false
	end
	if domain_part == "localhost" then
		return true
	end
	local domain_ok, domain_err = full_match(domain_part, DOMAIN_PATTERN)
	if domain_err then
		return nil, domain_err
	end
	if domain_ok then
		return true
	end
	local literal, literal_err = ngx.re.match(domain_part, LITERAL_PATTERN, "ijo")
	if literal_err then
		return nil, literal_err
	end
	if not literal then
		return false
	end
	return valid_ip_literal(literal[1])
end

function AuthRequest.parse_json_object(body)
	if type(body) ~= "string" or body == "" then
		return nil, "empty"
	end
	local ok, data = pcall(cjson.decode, body)
	if not ok or type(data) ~= "table" then
		return nil, "parse"
	end
	return data
end

function AuthRequest.signin_fields(data)
	local errors = {}
	local username = take_char(data.username, errors, "username")
	local password = take_char(data.password, errors, "password")
	if next(errors) then
		return nil, errors
	end
	return { username = username, password = password }
end

function AuthRequest.signup_fields(data)
	local errors = {}
	local username = take_char(data.username, errors, "username")
	local email = take_char(data.email, errors, "email")
	local password = take_char(data.password, errors, "password")
	if email then
		local email_ok, email_err = valid_email(email)
		if email_err then
			return nil, nil, email_err
		end
		if not email_ok then
			errors.email = { "Enter a valid email address." }
		end
	end
	if next(errors) then
		return nil, errors
	end
	return {
		username = username,
		email = email,
		password = password,
	}
end

function AuthRequest.valid_email(email)
	return valid_email(email)
end

return AuthRequest
