local cjson = require("cjson")

local FriendRequest = {}

local function field(data, name)
	if type(data) ~= "table" or getmetatable(data) == cjson.array_mt then
		return nil
	end
	return data[name]
end

-- Python treats None, False, "", and 0 as missing. Lua does not.
local function python_falsy(value)
	if value == nil or value == cjson.null or value == false or value == "" then
		return true
	end
	return type(value) == "number" and value == 0
end

-- Python int(): floats truncate toward zero, bool is an int, digit strings parse.
local function python_int(value)
	if value == true then
		return 1
	end
	if value == false then
		return 0
	end
	if type(value) == "number" then
		if value ~= value or value == math.huge or value == -math.huge then
			return nil
		end
		if value >= 0 then
			return math.floor(value)
		end
		return math.ceil(value)
	end
	if type(value) ~= "string" then
		return nil
	end
	local body = value:match("^([+-]?%d+)$")
	if not body then
		return nil
	end
	return tonumber(body)
end

local function number_string(value)
	if value % 1 == 0 and value == value and math.abs(value) < 1e15 then
		return string.format("%.0f", value)
	end
	return tostring(value)
end

function FriendRequest.username(data)
	local value = field(data, "username")
	if python_falsy(value) then
		return nil, { error = "Username is required" }
	end
	if type(value) == "number" then
		value = number_string(value)
	elseif value == true then
		value = "True"
	end
	if type(value) ~= "string" then
		return nil, { error = "Username is required" }
	end
	return value
end

function FriendRequest.friend_request_id(data)
	local value = field(data, "friend_request_id")
	if value == nil or value == cjson.null or value == "" then
		return nil, { error = "friend_request_id is required" }
	end
	local parsed = python_int(value)
	if parsed == nil then
		return nil, { error = "friend_request_id must be an integer" }
	end
	return parsed
end

-- nil, error table: 400. nil, "invalid": Django raises before it can answer.
function FriendRequest.relationship_id(data)
	local value = field(data, "relationship_id")
	if python_falsy(value) then
		return nil, { error = "relationship_id is required" }
	end
	local parsed = python_int(value)
	if parsed == nil then
		return nil, "invalid"
	end
	return parsed
end

function FriendRequest.nakama_user_id(data)
	local value = field(data, "nakama_user_id")
	if python_falsy(value) then
		return nil, { error = "nakama_user_id is required" }
	end
	if type(value) == "number" then
		value = number_string(value)
	elseif value == true then
		value = "True"
	end
	if type(value) ~= "string" then
		return nil, { error = "nakama_user_id is required" }
	end
	return value
end

return FriendRequest
