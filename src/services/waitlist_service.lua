local WaitlistService = {}

function WaitlistService.list()
	local db = require("lapis.db")
	return db.query("SELECT id FROM waitlist ORDER BY id")
end

function WaitlistService.find(id)
	local db = require("lapis.db")
	local rows = db.query("SELECT id FROM waitlist WHERE id = ? LIMIT 1", id)
	return rows and rows[1] or nil
end

function WaitlistService.create(email)
	local db = require("lapis.db")
	local rows = db.insert("waitlist", { email = email }, "id")
	local row = type(rows) == "table" and rows[1] or nil
	if not row or row.id == nil then
		return nil, "insert returned no id"
	end
	return row.id
end

function WaitlistService.update(id, email)
	local db = require("lapis.db")
	local rows = db.query(
		"UPDATE waitlist SET email = ? WHERE id = ? RETURNING id",
		email,
		id
	)
	return rows and rows[1] ~= nil
end

function WaitlistService.delete(id)
	local db = require("lapis.db")
	local rows = db.query("DELETE FROM waitlist WHERE id = ? RETURNING id", id)
	return rows and rows[1] ~= nil
end

return WaitlistService
