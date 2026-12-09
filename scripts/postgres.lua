package.path = "./scripts/?.lua;/app/scripts/?.lua;" .. package.path

local pgmoon = require("pgmoon")
local Env = require("env")

local Postgres = {}

function Postgres.env(name, fallback)
	return Env.get(name, fallback)
end

function Postgres.connect(database)
	local pg = pgmoon.new({
		host = Env.get("POSTGRES_HOST", "localhost"),
		port = Env.get("POSTGRES_PORT", "5432"),
		database = database,
		user = Env.get("POSTGRES_USER", "postgres"),
		password = Env.get("POSTGRES_PASSWORD", ""),
	})
	local ok, err = pg:connect()
	if not ok then
		return nil, err
	end
	return pg
end

function Postgres.literal(pg, value)
	if value == nil then
		return "NULL"
	end
	return pg:escape_literal(value)
end

function Postgres.query(pg, sql)
	local result, err = pg:query(sql)
	if result == nil then
		return nil, err
	end
	return result
end

return Postgres
