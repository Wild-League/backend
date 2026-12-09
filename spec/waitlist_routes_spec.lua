package.path = "/app/?.lua;/app/?/init.lua;./?.lua;./?/init.lua;" .. package.path

local cjson = require("cjson")
cjson.encode_escape_forward_slash(false)

local AdminSession = require("src.services.admin_session")
local AdminUsers = require("src.services.admin_users")
local CardRequest = require("src.services.card_request")
local Drf = require("src.services.drf_fields")
local UserRequest = require("src.services.user_request")
local WaitlistRequest = require("src.services.waitlist_request")
local WaitlistSerializer = require("src.serializers.waitlist_serializer")
local app = require("app")
local mock_request = require("lapis.spec.request").mock_request

local failures = 0

local function check(condition, message)
	if not condition then
		failures = failures + 1
		io.stderr:write("FAIL ", message, "\n")
	end
end

local function encode(value)
	return cjson.encode(value)
end

local function request(path, opts)
	opts = opts or {}
	local status, body, headers = mock_request(app, path, opts)
	return status, body, headers
end

local function json_body(body)
	return cjson.decode(body)
end

local hidden = encode(WaitlistSerializer.one({ id = 4, email = "secret@example.com" }))
check(hidden == '{"id":4}', "waitlist response is only the id, got " .. hidden)
check(encode(WaitlistSerializer.list({})) == "[]", "empty waitlist is an array")
check(not encode(WaitlistSerializer.list({ { id = 1, email = "a@b.co" } })):find("email", 1, true), "waitlist list omits email")

local email_cases = {
	{ partial = false, data = {}, message = "This field is required." },
	{ partial = false, data = { email = "   " }, message = "This field may not be blank." },
	{ partial = false, data = { email = cjson.null }, message = "This field may not be null." },
	{ partial = false, data = { email = "ada" }, message = "Enter a valid email address." },
	{ partial = false, data = { email = true }, message = "Not a valid string." },
	{ partial = true, data = { email = "ada@example" }, message = "Enter a valid email address." },
}
for _, case in ipairs(email_cases) do
	local _, errors = WaitlistRequest.email(case.data, case.partial)
	check(errors and errors.email and errors.email[1] == case.message, "waitlist email: " .. case.message)
end

local kept, _, skipped = WaitlistRequest.email({}, true)
check(kept == nil and skipped == true, "partial waitlist update can omit email")
local accepted = WaitlistRequest.email({ email = "  Ada@Example.com " }, false)
check(accepted == "Ada@Example.com", "waitlist email is trimmed, got " .. tostring(accepted))

local user_cases = {
	{ partial = false, data = {}, field = "username", message = "This field is required." },
	{ partial = false, data = { username = "ada", email = "x", level = 1 }, username = "ada", email = "x", level = 1 },
	{ partial = false, data = { username = "  ada  ", email = "ada@example.com", level = "2" }, username = "ada", email = "ada@example.com", level = 2 },
	{ partial = false, data = { username = "ada", email = "not-an-email", level = 1 }, username = "ada", email = "not-an-email", level = 1 },
	{ partial = true, data = { level = "1.0" }, level = 1 },
	{ partial = false, data = { username = "ada", email = "a", level = "1.5" }, field = "level", message = "A valid integer is required." },
	{ partial = false, data = { username = "ada", email = "a", level = "2147483648" }, field = "level", message = "Ensure this value is less than or equal to 2147483647." },
	{ partial = false, data = { username = "ada", email = "a", level = "-2147483649" }, field = "level", message = "Ensure this value is greater than or equal to -2147483648." },
	{ partial = false, data = { username = string.rep("a", 26), email = "a", level = 1 }, field = "username", message = "Ensure this field has no more than 25 characters." },
}
for _, case in ipairs(user_cases) do
	local fields, errors = UserRequest.account(case.data, case.partial)
	if case.message then
		check(errors and errors[case.field] and errors[case.field][1] == case.message, "user field " .. case.message)
	elseif case.username then
		check(
			fields and fields.username == case.username and fields.email == case.email and fields.level == case.level,
			"user fields for " .. case.email
		)
	elseif case.level then
		check(fields and fields.level == case.level and fields.username == nil, "partial user update keeps omitted fields")
	end
end

local card_cases = {
	{ partial = false, data = {}, field = "name", message = "This field is required." },
	{ partial = false, data = { name = "Rex", type = "char", damage = "1.5" }, damage = "1.50" },
	{ partial = false, data = { name = "Rex", type = "char", damage = "1.200" }, field = "damage", message = "Ensure that there are no more than 2 decimal places." },
	{ partial = false, data = { name = "Rex", type = "char", damage = "100000000" }, field = "damage", message = "Ensure that there are no more than 8 digits before the decimal point." },
	{ partial = false, data = { name = "Rex", type = "char", damage = "100000000.00" }, field = "damage", message = "Ensure that there are no more than 10 digits in total." },
	{ partial = false, data = { name = "Rex", type = "char", damage = "1e2" }, damage = "100.00" },
	{ partial = true, data = { life = cjson.null }, life = Drf.NULL },
	{ partial = true, data = { img_card = "  " }, img_card = "" },
	{ partial = false, data = { name = "Rex", type = "char", life = "3.0" }, life = 3 },
}
for _, case in ipairs(card_cases) do
	local fields, errors = CardRequest.fields(case.data, case.partial)
	if case.message then
		check(errors and errors[case.field] and errors[case.field][1] == case.message, "card field " .. case.message)
	elseif case.damage then
		check(fields and fields.damage == case.damage and fields.name == "Rex", "card damage " .. case.damage .. " got " .. tostring(fields and fields.damage))
	elseif case.life == Drf.NULL then
		check(fields and fields.life == Drf.NULL and fields.name == nil, "partial card update can clear life")
	elseif case.img_card then
		check(fields and fields.img_card == "", "blank card image is stored blank")
	elseif case.life then
		check(fields and fields.life == case.life, "card life accepts a trailing .0")
	end
end

local term_cases = {
	{ q = "  ada   bob ", expect = { "ada", "bob" } },
	{ q = '"stone axe" dino', expect = { "stone axe", "dino" } },
	{ q = "", expect = {} },
	{ q = "   ", expect = {} },
}
for _, case in ipairs(term_cases) do
	local terms = AdminUsers.terms(case.q)
	check(#terms == #case.expect, "search term count for " .. case.q)
	for i, term in ipairs(case.expect) do
		check(terms[i] == term, "search term " .. term)
	end
end

local issued = AdminSession.issue("secret", 12, 1000)
local opened = AdminSession.open("secret", issued, 1000)
check(opened == 12, "admin session round trip")
check(AdminSession.open("secret", issued, 1000 + 1209600) == nil, "expired admin session is closed")
check(AdminSession.open("other", issued, 1000) == nil, "admin session is tied to the secret")
check(AdminSession.open("secret", issued .. "x", 1000) == nil, "tampered admin session is closed")

local status, body, headers

status, body = request("/v1/waitlist/", {
	method = "POST",
	headers = { ["Content-Type"] = "application/json" },
	body = "{}",
})
check(status == 400, "anonymous waitlist create validates instead of refusing, got " .. tostring(status))
check(json_body(body).email[1] == "This field is required.", "missing waitlist email")

status = request("/v1/waitlist/", {
	method = "POST",
	headers = {
		["Content-Type"] = "application/json",
		Authorization = "Bearer nope",
	},
	body = '{"email":"ada@example.com"}',
})
check(status == 401, "bad bearer on the open waitlist is still 401, got " .. tostring(status))

status = request("/v1/waitlist/", { method = "DELETE" })
check(status == 405, "waitlist collection has no delete, got " .. tostring(status))
status = request("/v1/waitlist/1/", { method = "POST" })
check(status == 405, "waitlist detail has no create, got " .. tostring(status))
status, body = request("/v1/waitlist/nope/")
check(status == 404 and json_body(body).detail == "Not found.", "waitlist 404 detail")

status = request("/v1/users/", {
	method = "POST",
	headers = { ["Content-Type"] = "application/json" },
	body = '{"username":"ada","email":"ada","level":1}',
})
check(status == 401, "user create stays authenticated, got " .. tostring(status))

status = request("/v1/cards/", {
	method = "POST",
	headers = { ["Content-Type"] = "application/json" },
	body = '{"name":"Rex","type":"char"}',
})
check(status == 401, "card create stays authenticated, got " .. tostring(status))

status, body = request("/v1/cards/nope/")
check(status == 404 and json_body(body).detail == "Not found.", "card detail 404")
status = request("/v1/cards/", { method = "DELETE" })
check(status == 405, "card collection has no delete, got " .. tostring(status))

status, body, headers = request("/admin/api/users/")
check(status == 302, "admin list without a session redirects, got " .. tostring(status))
check(headers.location and headers.location:find("/admin/login/", 1, true), "admin redirect goes to login, got " .. tostring(headers.location))

status, body, headers = request("/admin/login/")
check(status == 200, "admin login form, got " .. tostring(status))
check(body:find('name="username"', 1, true) ~= nil, "login form asks for username")
check(body:find('name="password"', 1, true) ~= nil, "login form asks for password")
check(body:find('name="csrfmiddlewaretoken"', 1, true) ~= nil, "login form has a csrf field")
local csrf = body:match('name="csrfmiddlewaretoken" value="([^"]+)"')
check(csrf ~= nil, "csrf token is present")

status = request("/admin/logout/")
check(status == 405, "admin logout is POST, got " .. tostring(status))
status = request("/.well-known/webfinger")
check(status == 404, "webfinger stays unmounted, got " .. tostring(status))
status = request("/users/ada/outbox")
check(status == 404, "outbox stays unmounted, got " .. tostring(status))
status = request("/json")
check(status == 404, "json actor alias stays unmounted, got " .. tostring(status))

local function exercise_database()
	local db = require("lapis.db")
	local config = require("lapis.config").get()
	local UserService = require("src.services.user_service")
	local WaitlistService = require("src.services.waitlist_service")
	local CardService = require("src.services.card_service")
	local suffix = string.format("%08x", math.random(0, 0x7fffffff))
	local prefix = "w" .. suffix

	local function relation(name)
		local rows = db.query("SELECT to_regclass(?) AS rel", "public." .. name)
		local value = rows and rows[1] and rows[1].rel
		if value == nil or value == ngx.null then
			return nil
		end
		return tostring(value)
	end

	local existed = {
		users = relation("users") ~= nil,
		waitlist = relation("waitlist") ~= nil,
		card = relation("card") ~= nil,
	}
	db.query("BEGIN")
	local ok, err = xpcall(function()
		if not existed.users then
			db.query([[
				CREATE TABLE users (
					id serial PRIMARY KEY,
					username varchar(25) UNIQUE NOT NULL,
					display_name varchar(85) NOT NULL,
					domain varchar(60) NOT NULL,
					url varchar(255) NOT NULL,
					long_url varchar(255),
					type text NOT NULL,
					inbox_url varchar(255) NOT NULL,
					outbox_url varchar(255) NOT NULL,
					icon varchar(255) NOT NULL,
					level integer NOT NULL,
					email varchar(100) NOT NULL,
					password varchar(100) NOT NULL,
					created_at date,
					public_key text,
					private_key text,
					is_staff boolean
				)
			]])
		end
		if not existed.waitlist then
			db.query([[
				CREATE TABLE waitlist (
					id serial PRIMARY KEY,
					email varchar(100) NOT NULL
				)
			]])
		end
		if not existed.card then
			db.query([[
				CREATE TABLE card (
					id serial PRIMARY KEY,
					name varchar(60) NOT NULL,
					type varchar(60) NOT NULL,
					life integer,
					speed numeric(10,2),
					attack_range numeric(10,2),
					cooldown numeric(10,2),
					attack_speed numeric(10,2),
					damage numeric(10,2),
					frame_width integer,
					frame_height integer,
					created_at date NOT NULL,
					updated_at date,
					img_card varchar(255),
					img_preview varchar(255),
					img_attack varchar(255),
					img_death varchar(255),
					img_walk varchar(255)
				)
			]])
		end

		local email = prefix .. "@example.com"
		local first = WaitlistService.create(email)
		local second = WaitlistService.create(email)
		check(first ~= nil and second ~= nil and tonumber(first) ~= tonumber(second), "duplicate waitlist emails are stored")
		local listed = WaitlistService.list()
		local saw = false
		for _, row in ipairs(listed) do
			if tonumber(row.id) == tonumber(first) then
				saw = row.email == nil
			end
		end
		check(saw, "waitlist list selects id and not email")
		local stored = db.query("SELECT email FROM waitlist WHERE id = ?", first)
		check(stored[1].email == email, "waitlist email is stored")
		check(WaitlistService.update(first, prefix .. ".next@example.com"), "waitlist email updates")
		local renamed = db.query("SELECT email FROM waitlist WHERE id = ?", first)
		check(renamed[1].email == prefix .. ".next@example.com", "updated email is the new one")
		check(WaitlistService.delete(first) == true, "waitlist delete removes the row")
		check(WaitlistService.find(first) == nil, "deleted waitlist id is gone")
		check(WaitlistService.delete(second) == true, "second waitlist row deletes")

		local function name(label)
			return prefix .. label
		end

		local staff_name = name("staff")
		local plain_name = name("plain")
		local staff_hash = "pbkdf2_sha256$1000$abcdefghij1234567890AB$Vm+bD7prD3XYFgO5lG+k5eVSR0jkDHt1IdBEpGiQbfE="
		local staff_id = UserService.create({
			username = staff_name,
			email = staff_name .. "@example.com",
			password = staff_hash,
			display_name = "@" .. staff_name,
			domain = "@wildleague.org",
			type = "Person",
			level = 1,
			url = "http://api:8000/users/" .. staff_name,
			long_url = "http://api:8000/users/" .. staff_name .. "/json",
			inbox_url = "http://api:8000/users/" .. staff_name .. "/inbox/",
			outbox_url = "http://api:8000/users/" .. staff_name .. "/outbox/",
			created_at = "2024-05-01",
			icon = "",
			is_staff = true,
		})
		local plain_id = UserService.create({
			username = plain_name,
			email = plain_name .. "@example.com",
			password = staff_hash,
			display_name = "@" .. plain_name,
			domain = "@wildleague.org",
			type = "Person",
			level = 1,
			url = "http://api:8000/users/" .. plain_name,
			long_url = "http://api:8000/users/" .. plain_name .. "/json",
			inbox_url = "http://api:8000/users/" .. plain_name .. "/inbox/",
			outbox_url = "http://api:8000/users/" .. plain_name .. "/outbox/",
			created_at = "2024-05-01",
			icon = "",
			is_staff = false,
		})
		check(staff_id ~= nil and plain_id ~= nil, "fixture users insert")
		check(UserService.is_staff(UserService.find_session(staff_id)), "staff flag is true")
		check(not UserService.is_staff(UserService.find_session(plain_id)), "plain flag is false")

		local accounts = UserService.list_accounts()
		local saw_staff = false
		for _, row in ipairs(accounts) do
			if row.username == staff_name then
				saw_staff = row.email == staff_name .. "@example.com" and tonumber(row.level) == 1
			end
		end
		check(saw_staff, "user list includes email and level")

		local made_name = name("made")
		local made, made_err = UserService.create_account({
			username = made_name,
			email = "not-an-email",
			level = 4,
		})
		check(made ~= nil, made_err or "create account")
		local made_row = db.query("SELECT password, url, level, email FROM users WHERE id = ?", made)
		check(made_row[1].password == "!", "created account password is unusable")
		check(made_row[1].url == config.api_url .. "/users/" .. made_name, "created account actor url")
		check(tonumber(made_row[1].level) == 4, "created account level")
		check(made_row[1].email == "not-an-email", "user email is not validated as an email address")

		local updated = UserService.apply_account(made, { level = 9 })
		check(updated and tonumber(updated.level) == 9 and updated.username == made_name, "account patch keeps the username")
		check(UserService.stored_url(made) == made_row[1].url, "account update leaves the actor url")

		-- A unique violation aborts the transaction unless it is rolled back to a savepoint.
		db.query("SAVEPOINT username_taken")
		local again, again_err = UserService.create_account({
			username = made_name,
			email = "other",
			level = 1,
		})
		db.query("ROLLBACK TO SAVEPOINT username_taken")
		check(again == nil and again_err == "username_taken", "duplicate username is rejected")

		db.query("SAVEPOINT username_clash")
		local clash, clash_err = UserService.apply_account(made, { username = plain_name })
		db.query("ROLLBACK TO SAVEPOINT username_clash")
		check(clash == nil and clash_err == "username_taken", "account update rejects a taken username")
		check(UserService.delete(made) == true, "account delete")
		check(UserService.find_by_id(made) == nil, "deleted account is gone")

		local card = CardService.create({
			name = name("rex"),
			type = "char",
			damage = "1.50",
			life = 3,
		})
		check(card and card.name == name("rex") and card.damage == "1.50" and tonumber(card.life) == 3, "card create stores decimals as text")
		check(card.attack_speed == nil or card.attack_speed == ngx.null, "omitted card decimal is null")
		local patched = CardService.apply(card.id, { damage = "2.00" })
		check(patched and patched.damage == "2.00" and patched.name == name("rex"), "card patch leaves the name")
		local cleared = CardService.apply(card.id, { life = db.NULL })
		check(cleared and (cleared.life == nil or cleared.life == ngx.null), "card life can be cleared")
		check(CardService.delete(card.id) == true, "card delete")
		check(CardService.find(card.id) == nil, "deleted card is gone")

		local function has_name(rows, username)
			for _, row in ipairs(rows or {}) do
				if row.username == username then
					return true
				end
			end
			return false
		end

		local found, total = AdminUsers.page(staff_name, 0)
		check(has_name(found, staff_name) and not has_name(found, plain_name), "admin search matches one username")
		check(found[1] and tostring(found[1].created_at):find("2024-05-01", 1, true), "admin search returns created_at")
		local folded = AdminUsers.page(staff_name:upper(), 0)
		check(has_name(folded, staff_name), "admin username search is case insensitive")
		local wildcard = AdminUsers.page("%", 0)
		check(not has_name(wildcard, staff_name), "admin search treats percent as a literal")
		local both = AdminUsers.page(staff_name .. " " .. plain_name, 0)
		check(not has_name(both, staff_name) and not has_name(both, plain_name), "admin search words are combined")
		check(type(total) == "number" and total >= 1, "admin search count")

		db.query("ROLLBACK")
	end, debug.traceback)
	pcall(function()
		db.query("ROLLBACK")
	end)
	if not existed.users then
		check(relation("users") == nil, "temporary users table was dropped")
	end
	if not existed.waitlist then
		check(relation("waitlist") == nil, "temporary waitlist table was dropped")
	end
	if not existed.card then
		check(relation("card") == nil, "temporary card table was dropped")
	end
	check(ok, err or "database behavior")
end

local db_ok, db_err = pcall(exercise_database)
check(db_ok, db_err or "database setup")

if failures > 0 then
	io.stderr:write(failures, " failed\n")
	os.exit(1)
end
print("ok")
