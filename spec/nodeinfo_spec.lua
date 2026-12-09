package.path = "/app/?.lua;/app/?/init.lua;./?.lua;./?/init.lua;" .. package.path

local cjson = require("cjson")
cjson.encode_escape_forward_slash(false)

local to_json = require("lapis.util").to_json
local mock_request = require("lapis.spec.request").mock_request
local NodeInfoSerializer = require("src.serializers.nodeinfo_serializer")
local NodeInfoService = require("src.services.nodeinfo_service")
local app = require("app")

local failures = 0

local function check(condition, message)
	if not condition then
		failures = failures + 1
		io.stderr:write("FAIL ", message, "\n")
	end
end

local MONTH = 30 * 86400
local HALF_YEAR = 180 * 86400

local function encoded_document(counts)
	return to_json(NodeInfoSerializer.document(counts))
end

local static_json = encoded_document({
	total = 4,
	active_month = 1,
	active_halfyear = 2,
})
local static_body = cjson.decode(static_json)
check(static_body.version == "2.1", "version is 2.1")
check(static_body.software.name == "wildleague", "software name is wildleague")
check(static_body.software.version == "0.0.1", "software version")
check(static_body.software.homepage == "https://wildleague.org", "software homepage")
check(static_body.software.repository == "https://github.com/wild-league/game", "software repository")
check(static_json:find('"protocols":["activitypub"]', 1, true) ~= nil, "protocols is an activitypub array")
check(static_json:find('"outbound":[]', 1, true) ~= nil, "outbound services is an empty array")
check(static_json:find('"inbound":[]', 1, true) ~= nil, "inbound services is an empty array")
check(static_body.usage.users.total == 4, "total is a json number")
check(static_body.usage.users.activeMonth == 1, "activeMonth")
check(static_body.usage.users.activeHalfyear == 2, "activeHalfyear spelling")
check(static_body.usage.localPosts == 0, "local posts stay 0")
check(static_body.usage.localComments == 0, "local comments stay 0")
check(static_body.openRegistrations == true, "registrations stay open")
check(static_body.metadata.name == "WildLeague", "metadata name")
check(static_body.metadata.nodeDescription == "Gaming on fediverse", "metadata description")
check(static_json:find("/v1", 1, true) == nil, "document has no /v1 path")

local discovery = cjson.decode(to_json(NodeInfoSerializer.discovery("http://localhost/nodeinfo/2.1")))
check(#discovery.links == 1, "one discovery link")
check(discovery.links[1].rel == NodeInfoSerializer.REL_2_1, "discovery rel is nodeinfo 2.1")
check(discovery.links[1].href == "http://localhost/nodeinfo/2.1", "discovery href path")
check(
	to_json(NodeInfoSerializer.discovery("http://localhost/nodeinfo/2.1")):find('"links":[', 1, true) ~= nil,
	"discovery links is an array"
)

local function request(path, opts)
	opts = opts or {}
	local status, body, headers = mock_request(app, path, opts)
	return status, body, headers
end

local status, body, headers = request("/.well-known/nodeinfo")
check(status == 200, "discovery status " .. tostring(status))
local discovered = cjson.decode(body)
check(discovered.links[1].rel == "http://nodeinfo.diaspora.software/ns/schema/2.1", "live discovery rel")
check(discovered.links[1].href == "http://localhost/nodeinfo/2.1", "default host href is /nodeinfo/2.1")
check(headers.content_type == NodeInfoSerializer.CONTENT_TYPE_DISCOVERY, "discovery content type " .. tostring(headers.content_type))

status, body = request("/.well-known/nodeinfo", {
	scheme = "https",
	host = "game.example",
	port = 443,
})
check(status == 200, "https discovery status")
check(
	cjson.decode(body).links[1].href == "https://game.example/nodeinfo/2.1",
	"https default port href " .. tostring(body)
)

status, body = request("/.well-known/nodeinfo", {
	scheme = "http",
	host = "game.example",
	port = 9090,
})
check(
	cjson.decode(body).links[1].href == "http://game.example:9090/nodeinfo/2.1",
	"href uses the request host " .. tostring(body)
)
check(cjson.decode(body).links[1].href:find("/v1/", 1, true) == nil, "href stays off /v1")

status, body = request("/.well-known/nodeinfo", {
	method = "POST",
	headers = { Authorization = "Bearer nope" },
})
check(status == 405, "discovery POST is 405, got " .. tostring(status))
check(cjson.decode(body).detail == 'Method "POST" not allowed.', "discovery POST detail " .. tostring(body))

status = request("/.well-known/nodeinfo", { method = "HEAD" })
check(status == 405, "discovery HEAD is 405, got " .. tostring(status))

status = request("/v1/.well-known/nodeinfo")
check(status == 404, "discovery is not under /v1, got " .. tostring(status))
status = request("/v1/nodeinfo/2.1")
check(status == 404, "nodeinfo 2.1 is not under /v1, got " .. tostring(status))
status = request("/nodeinfo")
check(status == 404, "bare /nodeinfo is not mounted, got " .. tostring(status))
status = request("/nodeinfo/2.0")
check(status == 404, "nodeinfo 2.0 is not mounted, got " .. tostring(status))

status, body = request("/nodeinfo/2.1", { method = "POST" })
check(status == 405, "nodeinfo POST is 405, got " .. tostring(status))
check(cjson.decode(body).detail == 'Method "POST" not allowed.', "nodeinfo POST detail " .. tostring(body))
status = request("/nodeinfo/2.1", { method = "HEAD" })
check(status == 405, "nodeinfo HEAD is 405, got " .. tostring(status))

local function relation()
	local db = require("lapis.db")
	local rows = db.query("SELECT to_regclass('public.users') AS rel")
	local value = rows and rows[1] and rows[1].rel
	if value == nil or value == ngx.null then
		return nil
	end
	return tostring(value)
end

local function exercise_database()
	local db = require("lapis.db")
	local suffix = string.format("%08x%04x", math.floor(ngx.now()) % 0xffffffff, math.random(0, 0xffff))
	local function name(label)
		return "ni" .. suffix .. label
	end
	local pattern = "ni" .. suffix .. "%"
	local existed = relation() ~= nil
	db.query("BEGIN")
	if not existed then
		db.query([[
			CREATE TABLE users (
				id serial PRIMARY KEY,
				username varchar(25) UNIQUE NOT NULL,
				display_name varchar(85) NOT NULL,
				domain varchar(60) NOT NULL,
				url varchar(255) NOT NULL,
				type text NOT NULL,
				inbox_url varchar(255) NOT NULL,
				outbox_url varchar(255) NOT NULL,
				icon varchar(255) NOT NULL,
				level integer NOT NULL,
				email varchar(100) NOT NULL,
				password varchar(100) NOT NULL,
				last_login timestamp with time zone
			)
		]])
	end

	local function cleanup()
		pcall(function()
			db.query("ROLLBACK")
		end)
	end

	local ok, err = xpcall(function()
		local now = 1700000000
		local before = NodeInfoService.user_counts(now)

		local function insert_user(label, last_login)
			local username = name(label)
			if last_login == nil then
				db.query(
					[[
						INSERT INTO users (
							username, display_name, domain, url, type,
							inbox_url, outbox_url, icon, level, email, password, last_login
						) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL)
					]],
					username,
					"@" .. username,
					"@wildleague.org",
					"http://localhost/" .. username,
					"Person",
					"http://localhost/" .. username .. "/inbox/",
					"http://localhost/" .. username .. "/outbox/",
					"",
					1,
					username .. "@example.com",
					"x"
				)
				return
			end
			db.query(
				[[
					INSERT INTO users (
						username, display_name, domain, url, type,
						inbox_url, outbox_url, icon, level, email, password, last_login
					) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, to_timestamp(?))
				]],
				username,
				"@" .. username,
				"@wildleague.org",
				"http://localhost/" .. username,
				"Person",
				"http://localhost/" .. username .. "/inbox/",
				"http://localhost/" .. username .. "/outbox/",
				"",
				1,
				username .. "@example.com",
				"x",
				last_login
			)
		end

		insert_user("eqm", now - MONTH)
		insert_user("ltm", now - MONTH - 1)
		insert_user("eqh", now - HALF_YEAR)
		insert_user("lth", now - HALF_YEAR - 1)
		insert_user("new", now)
		insert_user("nil", nil)
		local after = NodeInfoService.user_counts(now)
		check(after.total == before.total + 6, "total counts every user, delta " .. tostring(after.total - before.total))
		check(
			after.active_month == before.active_month + 2,
			"active month includes the 30 day boundary, delta " .. tostring(after.active_month - before.active_month)
		)
		check(
			after.active_halfyear == before.active_halfyear + 4,
			"active halfyear includes the 180 day boundary, delta " .. tostring(after.active_halfyear - before.active_halfyear)
		)
		db.query("ROLLBACK")
	end, debug.traceback)

	local cleanup_ok, cleanup_err = pcall(cleanup)
	check(cleanup_ok, cleanup_err or "nodeinfo cleanup")
	if not existed then
		check(relation() == nil, "temporary users table was dropped")
	else
		local left = db.query("SELECT COUNT(*)::bigint AS n FROM users WHERE username LIKE ?", pattern)
		check(tonumber(left[1].n) == 0, "nodeinfo test users were removed")
	end
	check(ok, err or "nodeinfo database behavior")
end

local db_ok, db_err = pcall(exercise_database)
check(db_ok, db_err or "database setup")

if failures > 0 then
	io.stderr:write(failures, " failed\n")
	os.exit(1)
end
print("ok")
