local CardService = {}

local COLUMNS = [[
SELECT id, name, type,
	cooldown::text AS cooldown,
	attack_speed::text AS attack_speed,
	damage::text AS damage,
	attack_range::text AS attack_range,
	speed::text AS speed,
	life, img_card, img_preview, img_attack, img_death, img_walk,
	frame_width, frame_height
FROM card
]]

local function single(value)
	if type(value) == "table" then
		return value[#value]
	end
	return value
end

function CardService.like_pattern(name)
	local escaped = name:gsub("([\\%%_])", "\\%1")
	return "%" .. escaped .. "%"
end

-- limit is nil when the query does not ask for one. "0" is a real limit.
function CardService.parse_list_query(params)
	params = params or {}
	local name = single(params.name)
	if type(name) ~= "string" or name == "" then
		name = nil
	end

	local limit_raw = single(params.limit)
	if limit_raw == nil or limit_raw == "" then
		return nil, name
	end
	if type(limit_raw) ~= "string" and type(limit_raw) ~= "number" then
		return nil, nil, "limit"
	end
	local text = tostring(limit_raw):match("^%s*([+-]?%d+)%s*$")
	if not text or #text > 9 then
		return nil, nil, "limit"
	end
	local limit = tonumber(text)
	if not limit or limit < 0 or limit % 1 ~= 0 then
		return nil, nil, "limit"
	end
	return limit, name
end

function CardService.list(limit, name)
	local db = require("lapis.db")
	local sql = COLUMNS
	local params = {}
	if name then
		sql = sql .. " WHERE name ILIKE ? ESCAPE '\\'"
		params[#params + 1] = CardService.like_pattern(name)
	end
	sql = sql .. " ORDER BY id"
	if limit ~= nil then
		sql = sql .. " LIMIT ?"
		params[#params + 1] = limit
	end
	return db.query(sql, unpack(params))
end

return CardService
