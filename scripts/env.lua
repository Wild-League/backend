-- Same precedence as Django's load_dotenv(): the process environment wins,
-- and an unset variable falls back to .env in the working directory.
local Env = {}

local function strip_quotes(value)
	if #value >= 2 then
		local first = value:sub(1, 1)
		local last = value:sub(-1)
		if (first == "'" or first == "\"") and first == last then
			return value:sub(2, -2)
		end
	end
	return value
end

local function load_file(path)
	local file = io.open(path, "r")
	if not file then
		return {}
	end
	local values = {}
	for line in file:lines() do
		local trimmed = line:match("^%s*(.-)%s*$")
		if trimmed ~= "" and trimmed:sub(1, 1) ~= "#" then
			trimmed = trimmed:match("^export%s+(.*)$") or trimmed
			local key, value = trimmed:match("^([A-Za-z_][A-Za-z0-9_]*)%s*=%s*(.*)$")
			if key then
				values[key] = strip_quotes(value)
			end
		end
	end
	file:close()
	return values
end

local file_values

function Env.get(name, fallback)
	local value = os.getenv(name)
	if value == nil then
		if file_values == nil then
			file_values = load_file(".env")
		end
		value = file_values[name]
	end
	if value == nil then
		return fallback
	end
	return value
end

return Env
