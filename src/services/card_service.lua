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

local function sql_value(value)
	local Drf = require("src.services.drf_fields")
	if value == Drf.NULL then
		return require("lapis.db").NULL
	end
	return value
end

local function column_map(fields)
	local columns = {}
	for name, value in pairs(fields or {}) do
		columns[name] = sql_value(value)
	end
	return columns
end

function CardService.find(id)
	local db = require("lapis.db")
	local rows = db.query(COLUMNS .. " WHERE id = ? LIMIT 1", id)
	return rows and rows[1] or nil
end

function CardService.create(fields)
	local db = require("lapis.db")
	local columns = column_map(fields)
	columns.created_at = os.date("!%Y-%m-%d")
	local rows = db.insert("card", columns, "id")
	local row = type(rows) == "table" and rows[1] or nil
	if not row or row.id == nil then
		return nil, "insert returned no id"
	end
	return CardService.find(row.id)
end

function CardService.apply(id, fields)
	local db = require("lapis.db")
	local columns = column_map(fields)
	if next(columns) then
		db.update("card", columns, { id = id })
	end
	return CardService.find(id)
end

function CardService.delete(id)
	local db = require("lapis.db")
	local ok, err = pcall(function()
		return db.query("DELETE FROM card WHERE id = ? RETURNING id", id)
	end)
	if not ok then
		return nil, tostring(err)
	end
	return err and err[1] ~= nil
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
