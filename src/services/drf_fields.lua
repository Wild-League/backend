local cjson = require("cjson")

local Drf = {}

Drf.NULL = {}

local INT4_MAX = 2147483647
local INT4_MIN_DIGITS = "2147483648"
local INT4_MAX_DIGITS = "2147483647"

local function trim(value)
	return (value:gsub("^%s+", ""):gsub("%s+$", ""))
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

local function number_string(value)
	if value % 1 == 0 and value == value and math.abs(value) < 1e15 then
		return string.format("%.0f", value)
	end
	return tostring(value)
end

function Drf.path_id(value)
	if type(value) ~= "string" or not value:match("^%d+$") or #value > 15 then
		return nil
	end
	local id = tonumber(value)
	if not id or id < 1 or id > INT4_MAX or id % 1 ~= 0 then
		return nil
	end
	return id
end

-- status is "skip", "null", "value", or "error".
function Drf.char(value, opts)
	opts = opts or {}
	if value == nil then
		if opts.partial or opts.required == false then
			return "skip"
		end
		return "error", "This field is required."
	end
	if value == cjson.null then
		if opts.allow_null then
			return "null"
		end
		return "error", "This field may not be null."
	end
	local kind = type(value)
	if kind == "number" then
		value = number_string(value)
		kind = "string"
	end
	if kind ~= "string" then
		return "error", "Not a valid string."
	end
	value = trim(value)
	if value == "" and not opts.allow_blank then
		return "error", "This field may not be blank."
	end
	if opts.max then
		local length = char_length(value)
		if not length then
			return "error", "Not a valid string."
		end
		if length > opts.max then
			return "error", "Ensure this field has no more than " .. tostring(opts.max) .. " characters."
		end
	end
	return "value", value
end

local function compare_digits(digits, limit)
	digits = digits:gsub("^0+", "")
	if digits == "" then
		digits = "0"
	end
	if #digits ~= #limit then
		return #digits < #limit
	end
	return digits <= limit
end

local function parse_integer_text(text)
	if #text > 1000 then
		return nil, "long"
	end
	local body = text:match("^%s*([+-]?%d+)%.0*%s*$") or text:match("^%s*([+-]?%d+)%s*$")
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
	if digits == "" then
		return nil, "invalid"
	end
	local limit = sign == "-" and INT4_MIN_DIGITS or INT4_MAX_DIGITS
	if not compare_digits(digits, limit) then
		if sign == "-" then
			return nil, "min"
		end
		return nil, "max"
	end
	return tonumber(sign == "-" and ("-" .. digits) or digits)
end

function Drf.integer(value, opts)
	opts = opts or {}
	if value == nil then
		if opts.partial or opts.required == false then
			return "skip"
		end
		return "error", "This field is required."
	end
	if value == cjson.null then
		if opts.allow_null then
			return "null"
		end
		return "error", "This field may not be null."
	end
	if type(value) == "boolean" or type(value) == "table" then
		return "error", "A valid integer is required."
	end
	local text
	if type(value) == "number" then
		if value ~= value or value == math.huge or value == -math.huge then
			return "error", "A valid integer is required."
		end
		text = number_string(value)
	elseif type(value) == "string" then
		text = value
	else
		return "error", "A valid integer is required."
	end
	local parsed, kind = parse_integer_text(text)
	if kind == "long" then
		return "error", "String value too large."
	end
	if kind == "min" then
		return "error", "Ensure this value is greater than or equal to -2147483648."
	end
	if kind == "max" then
		return "error", "Ensure this value is less than or equal to 2147483647."
	end
	if kind == "invalid" or parsed == nil then
		return "error", "A valid integer is required."
	end
	return "value", parsed
end

local function strip_leading_zeros(digits)
	local stripped = digits:gsub("^0+", "")
	if stripped == "" then
		return "0", true
	end
	return stripped, false
end

local function decimal_parts(text)
	if #text > 1000 then
		return nil, "long"
	end
	text = trim(text)
	if text == "" then
		return nil, "invalid"
	end
	local sign = ""
	local rest = text
	local head = rest:sub(1, 1)
	if head == "+" or head == "-" then
		sign = head
		rest = rest:sub(2)
	end
	if rest == "" then
		return nil, "invalid"
	end
	local coef, exp_text = rest:match("^([%d%.]+)[eE]([+-]?%d+)$")
	if coef then
		rest = coef
	elseif not rest:match("^[%d%.]+$") then
		return nil, "invalid"
	end
	local dot = rest:find(".", 1, true)
	if dot and rest:find(".", dot + 1, true) then
		return nil, "invalid"
	end
	local int_part, frac_part
	if rest:find(".", 1, true) then
		int_part, frac_part = rest:match("^(%d*)%.(%d*)$")
	else
		int_part = rest
		frac_part = ""
	end
	if not int_part or (int_part == "" and frac_part == "") then
		return nil, "invalid"
	end
	local exp = 0
	if exp_text then
		if #exp_text > 6 then
			return nil, "invalid"
		end
		exp = tonumber(exp_text)
		if not exp then
			return nil, "invalid"
		end
	end
	exp = exp - #frac_part
	local combined = int_part .. frac_part
	local digits, zeros = strip_leading_zeros(combined)
	if zeros then
		digits = "0"
	end
	if sign == "-" and digits == "0" then
		sign = ""
	end
	return {
		sign = sign,
		digits = digits,
		exponent = exp,
	}
end

local function precision(parts)
	local digits = parts.digits
	local exponent = parts.exponent
	if exponent >= 0 then
		return #digits + exponent, #digits + exponent, 0
	end
	if #digits > -exponent then
		return #digits, #digits + exponent, -exponent
	end
	return -exponent, 0, -exponent
end

local function plain_decimal(parts)
	if parts.digits == "0" then
		return "0.00"
	end
	local digits = parts.digits
	local exponent = parts.exponent
	local body
	if exponent >= 0 then
		body = digits .. string.rep("0", exponent) .. ".00"
	else
		local places = -exponent
		local int_digits
		local frac
		if #digits > places then
			int_digits = digits:sub(1, #digits - places)
			frac = digits:sub(#digits - places + 1)
		else
			int_digits = "0"
			frac = string.rep("0", places - #digits) .. digits
		end
		if #frac < 2 then
			frac = frac .. string.rep("0", 2 - #frac)
		end
		body = int_digits .. "." .. frac
	end
	if parts.sign == "-" then
		return "-" .. body
	end
	return body
end

function Drf.decimal(value, opts)
	opts = opts or {}
	local max_digits = opts.max_digits or 10
	local decimal_places = opts.decimal_places or 2
	local whole_limit = max_digits - decimal_places
	if value == nil then
		if opts.partial or opts.required == false then
			return "skip"
		end
		return "error", "This field is required."
	end
	if value == cjson.null then
		if opts.allow_null then
			return "null"
		end
		return "error", "This field may not be null."
	end
	if type(value) == "boolean" or type(value) == "table" then
		return "error", "A valid number is required."
	end
	local text
	if type(value) == "number" then
		if value ~= value or value == math.huge or value == -math.huge then
			return "error", "A valid number is required."
		end
		text = number_string(value)
	elseif type(value) == "string" then
		text = value
	else
		return "error", "A valid number is required."
	end
	local parts, kind = decimal_parts(text)
	if kind == "long" then
		return "error", "String value too large."
	end
	if not parts then
		return "error", "A valid number is required."
	end
	local total, whole, places = precision(parts)
	if total > max_digits then
		return "error", "Ensure that there are no more than " .. tostring(max_digits) .. " digits in total."
	end
	if places > decimal_places then
		return "error", "Ensure that there are no more than " .. tostring(decimal_places) .. " decimal places."
	end
	if whole > whole_limit then
		return "error", "Ensure that there are no more than " .. tostring(whole_limit) .. " digits before the decimal point."
	end
	return "value", plain_decimal(parts)
end

return Drf
