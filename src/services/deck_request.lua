local cjson = require("cjson")

local DeckRequest = {}

local NAME_MAX = 25
local INTEGER_DIGITS = 15

local function trim(value)
	return (value:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function python_type(value)
	if value == cjson.null then
		return "NoneType"
	end
	local kind = type(value)
	if kind == "string" then
		return "str"
	end
	if kind == "boolean" then
		return "bool"
	end
	if kind == "number" then
		if value == value and value ~= math.huge and value ~= -math.huge and value % 1 == 0 then
			return "int"
		end
		return "float"
	end
	if kind == "table" and getmetatable(value) == cjson.array_mt then
		return "list"
	end
	if kind == "table" then
		return "dict"
	end
	return kind
end

local function char_length(value)
	local length = 0
	local index = 1
	local size = #value
	while index <= size do
		local byte = value:byte(index)
		local width = 1
		if byte >= 240 then
			width = 4
		elseif byte >= 224 then
			width = 3
		elseif byte >= 128 then
			width = 2
		end
		if index + width - 1 > size then
			return nil
		end
		index = index + width
		length = length + 1
	end
	return length
end

local function integer_text(value)
	if type(value) == "number" then
		return string.format("%.0f", value)
	end
	return tostring(value)
end

-- DRF IntegerField: strings may be "1", "1.0", or " 1 ". Values that do not
-- fit in a JSON number stay as their decimal text so the error can print them.
local function parse_integer(value)
	if type(value) == "number" then
		if value ~= value or value == math.huge or value == -math.huge or value % 1 ~= 0 then
			return nil, "invalid"
		end
		return value
	end
	if type(value) ~= "string" then
		return nil, "invalid"
	end
	if #value > 1000 then
		return nil, "long"
	end
	local body = value:match("^%s*([+-]?%d+)%.0*%s*$")
	if not body then
		body = value:match("^%s*([+-]?%d+)%s*$")
	end
	if not body then
		return nil, "invalid"
	end
	local sign = "+"
	local digits = body
	local head = body:sub(1, 1)
	if head == "+" or head == "-" then
		sign = head
		digits = body:sub(2)
	end
	digits = digits:gsub("^0+", "")
	if digits == "" then
		digits = "0"
	end
	if #digits > INTEGER_DIGITS then
		if sign == "-" then
			return -1
		end
		return digits
	end
	local text = sign == "-" and ("-" .. digits) or digits
	local number = tonumber(text)
	if not number then
		return nil, "invalid"
	end
	return number
end

local function integer_error(kind, value)
	if value == cjson.null then
		return "This field may not be null."
	end
	if kind == "long" then
		return "String value too large."
	end
	return "A valid integer is required."
end

local function field_errors(name, message)
	return { [name] = { message } }
end

function DeckRequest.json_value(body)
	if type(body) ~= "string" or body == "" then
		return nil, { status = 400, json = { detail = "JSON parse error" } }
	end
	cjson.decode_array_with_array_mt(true)
	local ok, data = pcall(cjson.decode, body)
	if not ok then
		return nil, { status = 400, json = { detail = "JSON parse error" } }
	end
	return data
end

function DeckRequest.as_object(value)
	if type(value) == "table" and getmetatable(value) ~= cjson.array_mt then
		return value
	end
	return nil, {
		errors = {
			"Invalid data. Expected a dictionary, but got " .. python_type(value) .. ".",
		},
	}
end

local function number_string(value)
	if value % 1 == 0 and value == value and math.abs(value) < 1e15 then
		return string.format("%.0f", value)
	end
	return tostring(value)
end

-- partial: a missing name is left unchanged. Returns name, errors.
function DeckRequest.name(data, partial)
	local value = data.name
	if value == nil then
		if partial then
			return nil
		end
		return nil, field_errors("name", "This field is required.")
	end
	if value == cjson.null then
		return nil, field_errors("name", "This field may not be null.")
	end
	if type(value) == "number" then
		value = number_string(value)
	end
	if type(value) ~= "string" then
		return nil, field_errors("name", "Not a valid string.")
	end
	value = trim(value)
	if value == "" then
		return nil, field_errors("name", "This field may not be blank.")
	end
	local length = char_length(value)
	if not length or length > NAME_MAX then
		return nil, field_errors("name", "Ensure this field has no more than 25 characters.")
	end
	return value
end

function DeckRequest.select_id(data)
	local value = data.id
	if value == nil then
		return nil, field_errors("id", "This field is required.")
	end
	local parsed, kind = parse_integer(value)
	if not parsed and kind then
		return nil, field_errors("id", integer_error(kind, value))
	end
	if type(parsed) == "number" and parsed < 1 then
		return nil, field_errors("id", "Ensure this value is greater than or equal to 1.")
	end
	return parsed
end

function DeckRequest.card_ids(data)
	local value = data.card_ids
	if value == nil then
		return nil, field_errors("card_ids", "This field is required.")
	end
	if value == cjson.null then
		return nil, field_errors("card_ids", "This field may not be null.")
	end
	if type(value) ~= "table" or getmetatable(value) ~= cjson.array_mt then
		local message = 'Expected a list of items but got type "' .. python_type(value) .. '".'
		return nil, field_errors("card_ids", message)
	end
	local ids = {}
	local seen = {}
	local child_errors = {}
	for index, item in ipairs(value) do
		local parsed, kind = parse_integer(item)
		if not parsed and kind then
			child_errors[tostring(index - 1)] = { integer_error(kind, item) }
		elseif type(parsed) == "number" and parsed < 1 then
			child_errors[tostring(index - 1)] = { "Ensure this value is greater than or equal to 1." }
		else
			local key = integer_text(parsed)
			if not seen[key] then
				seen[key] = true
				ids[#ids + 1] = parsed
			end
		end
	end
	if next(child_errors) then
		return nil, { card_ids = child_errors }
	end
	return ids
end

function DeckRequest.unknown_detail(ids)
	local parts = {}
	for index, id in ipairs(ids) do
		parts[index] = integer_text(id)
	end
	return "Unknown card id(s): [" .. table.concat(parts, ", ") .. "]"
end

return DeckRequest
