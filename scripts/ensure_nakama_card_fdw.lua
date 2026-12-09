#!/usr/bin/env resty
-- Expose public.card to Nakama's database via postgres_fdw so match code can SELECT stats.
package.path = "./scripts/?.lua;/app/scripts/?.lua;" .. package.path

local Postgres = require("postgres")

local function die(message)
	io.stderr:write(message, "\n")
	os.exit(1)
end

local function main()
	if arg and arg[1] and arg[1] ~= "" then
		io.stderr:write("unrecognized arguments: " .. arg[1] .. "\n")
		os.exit(2)
	end

	local host = Postgres.env("POSTGRES_HOST", "localhost")
	local port = Postgres.env("POSTGRES_PORT", "5432")
	local user = Postgres.env("POSTGRES_USER", "postgres")
	local password = Postgres.env("POSTGRES_PASSWORD", "")
	local wildleague_db = Postgres.env("POSTGRES_DB", "wildleague")
	local nakama_db = Postgres.env("NAKAMA_POSTGRES_DB", "nakama")

	local pg, conn_err = Postgres.connect(nakama_db)
	if not pg then
		die(string.format('Could not connect to PostgreSQL database "%s": %s', nakama_db, conn_err))
	end

	local function must(sql)
		local result, err = Postgres.query(pg, sql)
		if not result then
			die(string.format(
				"FDW setup failed (ensure wildleague has migrated and public.card exists): %s",
				err
			))
		end
	end

	must("CREATE EXTENSION IF NOT EXISTS postgres_fdw;")
	must("DROP SERVER IF EXISTS wildleague_srv CASCADE;")
	must(string.format(
		"CREATE SERVER wildleague_srv FOREIGN DATA WRAPPER postgres_fdw OPTIONS (host %s, dbname %s, port %s);",
		Postgres.literal(pg, host),
		Postgres.literal(pg, wildleague_db),
		Postgres.literal(pg, port)
	))
	must(string.format(
		"CREATE USER MAPPING FOR CURRENT_USER SERVER wildleague_srv OPTIONS (user %s, password %s);",
		Postgres.literal(pg, user),
		Postgres.literal(pg, password)
	))
	must("DROP FOREIGN TABLE IF EXISTS public.card CASCADE;")
	must([[
		IMPORT FOREIGN SCHEMA public LIMIT TO (card)
		FROM SERVER wildleague_srv INTO public;
	]])

	io.stdout:write(string.format('Foreign table public.card is available in "%s".\n', nakama_db))
end

main()
