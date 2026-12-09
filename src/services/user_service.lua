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
