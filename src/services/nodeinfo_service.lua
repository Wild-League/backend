local NodeInfoService = {}

-- Django's timedelta(days=30) and timedelta(days=180), compared with >=.
local MONTH_SECONDS = 30 * 86400
local HALF_YEAR_SECONDS = 180 * 86400

local function count_value(value, name)
	if value == nil or value == ngx.null then
		error("nodeinfo " .. name .. " count is missing")
	end
	local number = tonumber(value)
	if number == nil then
		error("nodeinfo " .. name .. " count is not a number")
	end
	return number
end

function NodeInfoService.user_counts(now)
	if now == nil then
		now = ngx.now()
	end
	local db = require("lapis.db")
	local rows = db.query(
		[[
			SELECT
				COUNT(*)::bigint AS total,
				COUNT(*) FILTER (WHERE last_login >= to_timestamp(?))::bigint AS active_month,
				COUNT(*) FILTER (WHERE last_login >= to_timestamp(?))::bigint AS active_halfyear
			FROM users
		]],
		now - MONTH_SECONDS,
		now - HALF_YEAR_SECONDS
	)
	local row = rows and rows[1]
	if not row then
		error("nodeinfo user count returned no row")
	end
	return {
		total = count_value(row.total, "total"),
		active_month = count_value(row.active_month, "active month"),
		active_halfyear = count_value(row.active_halfyear, "active halfyear"),
	}
end

return NodeInfoService
