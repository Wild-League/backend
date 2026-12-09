local UserService = {}

function UserService.find_by_id(id)
	local db = require("lapis.db")
	local rows = db.query(
		"SELECT id, username, email, level FROM users WHERE id = ? LIMIT 1",
		id
	)
	return rows and rows[1] or nil
end

function UserService.find_public(username)
	local db = require("lapis.db")
	local rows = db.query(
		[[
			SELECT username, url, inbox_url, outbox_url, public_key
			FROM users
			WHERE username = ?
			LIMIT 1
		]],
		username
	)
	return rows and rows[1] or nil
end

function UserService.find_by_username(username)
	local db = require("lapis.db")
	local rows = db.query(
		"SELECT id, password FROM users WHERE username = ? LIMIT 1",
		username
	)
	return rows and rows[1] or nil
end

function UserService.email_exists(email)
	local db = require("lapis.db")
	local rows = db.query("SELECT id FROM users WHERE email = ? LIMIT 1", email)
	return rows and rows[1] ~= nil
end

function UserService.username_exists(username)
	local db = require("lapis.db")
	local rows = db.query("SELECT id FROM users WHERE username = ? LIMIT 1", username)
	return rows and rows[1] ~= nil
end

function UserService.set_nakama_id(user_id, nakama_user_id)
	local db = require("lapis.db")
	db.query(
		"UPDATE users SET nakama_user_id = ? WHERE id = ?",
		nakama_user_id,
		user_id
	)
end

function UserService.list_accounts()
	local db = require("lapis.db")
	return db.query("SELECT id, username, email, level FROM users ORDER BY id")
end

function UserService.find_login(username)
	local db = require("lapis.db")
	local rows = db.query(
		"SELECT id, username, password, is_staff FROM users WHERE username = ? LIMIT 1",
		username
	)
	return rows and rows[1] or nil
end

function UserService.find_session(id)
	local db = require("lapis.db")
	local rows = db.query(
		"SELECT id, username, is_staff FROM users WHERE id = ? LIMIT 1",
		id
	)
	return rows and rows[1] or nil
end

function UserService.stored_url(id)
	local db = require("lapis.db")
	local rows = db.query("SELECT url FROM users WHERE id = ? LIMIT 1", id)
	return rows and rows[1] and rows[1].url or nil
end

local function staff_flag(value)
	return value == true or value == "t" or value == "true" or value == 1
end

function UserService.is_staff(row)
	return row ~= nil and staff_flag(row.is_staff)
end

function UserService.apply_account(id, columns)
	local db = require("lapis.db")
	if not columns or next(columns) == nil then
		return UserService.find_by_id(id)
	end
	local ok, err = pcall(function()
		db.update("users", columns, { id = id })
	end)
	if not ok then
		local message = tostring(err)
		if message:find("users_username_key", 1, true) then
			return nil, "username_taken"
		end
		return nil, message
	end
	return UserService.find_by_id(id)
end

function UserService.delete(id)
	local db = require("lapis.db")
	local ok, err = pcall(function()
		return db.query("DELETE FROM users WHERE id = ? RETURNING id", id)
	end)
	if not ok then
		return nil, tostring(err)
	end
	return err and err[1] ~= nil
end

-- UsersSerializer does not accept a password or the actor columns. Those
-- columns are NOT NULL, so this stores an unusable password and the same
-- actor URLs signup writes. The password cannot be used to sign in.
function UserService.create_account(fields)
	local config = require("lapis.config").get()
	local base = config.api_url .. "/users/" .. fields.username
	return UserService.create({
		username = fields.username,
		email = fields.email,
		password = "!",
		display_name = "@" .. fields.username .. config.domain,
		domain = config.domain,
		type = "Person",
		level = fields.level,
		url = base,
		long_url = base .. "/json",
		inbox_url = base .. "/inbox/",
		outbox_url = base .. "/outbox/",
		created_at = os.date("!%Y-%m-%d"),
		icon = "",
	})
end

function UserService.create(fields)
	local db = require("lapis.db")
	local ok, rows_or_err = pcall(function()
		return db.insert("users", fields, "id")
	end)
	if not ok then
		local message = tostring(rows_or_err)
		if message:find("users_username_key", 1, true) then
			return nil, "username_taken"
		end
		return nil, message
	end
	local row = type(rows_or_err) == "table" and rows_or_err[1] or nil
	if not row or row.id == nil then
		return nil, "insert returned no id"
	end
	return row.id
end

return UserService
