local cjson = require("cjson")

local values = {}

local function missing(value)
	return value == nil or value == ngx.null
end

-- DRF DecimalField writes a string quantized to the column scale.
function values.decimal(value)
	if missing(value) then
		return cjson.null
	end
	if type(value) == "string" and value:match("^-?%d+%.%d%d$") then
		return value
	end
	local number = tonumber(value)
	if not number then
		return tostring(value)
	end
	return string.format("%.2f", number)
end

function values.int(value)
	if missing(value) then
		return cjson.null
	end
	return tonumber(value)
end

function values.text(value)
	if missing(value) then
		return cjson.null
	end
	return tostring(value)
end

function values.date(value)
	if missing(value) then
		return cjson.null
	end
	local text = tostring(value)
	return text:match("^%d%d%d%d%-%d%d%-%d%d") or text
end

function values.array(list)
	if #list == 0 then
		return cjson.empty_array
	end
	return setmetatable(list, cjson.array_mt)
end

return values
