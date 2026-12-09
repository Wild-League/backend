local FriendService = {}

local FRIEND = "Friend"
local FRIEND_REQUEST = "FriendRequest"
local REJECTED = "Rejected"

local function today()
	return os.date("!%Y-%m-%d", ngx.time())
end

local function uuid4()
	local random = require("resty.random")
	local bit = require("bit")
	local bytes, err = random.bytes(16, true)
	if not bytes then
		return nil, err
	end
	local raw = { bytes:byte(1, 16) }
	raw[7] = bit.bor(bit.band(raw[7], 0x0f), 0x40)
	raw[9] = bit.bor(bit.band(raw[9], 0x3f), 0x80)
	local parts = {}
	for index = 1, 16 do
		parts[index] = string.format("%02x", raw[index])
	end
	local hex = table.concat(parts)
	return hex:sub(1, 8)
		.. "-"
		.. hex:sub(9, 12)
		.. "-"
		.. hex:sub(13, 16)
		.. "-"
		.. hex:sub(17, 20)
		.. "-"
		.. hex:sub(21, 32)
end

local function activity_id()
	local config = require("lapis.config").get()
	local base = config.public_url or ""
	local id, err = uuid4()
	if not id then
		error(err or "activity id")
	end
	return base .. "/activities/" .. id
end

local USER_COLUMNS = "id, username, nakama_user_id, long_url, inbox_url, private_key"

local function find_user_by_id(id)
	local db = require("lapis.db")
	local rows = db.query(
		"SELECT " .. USER_COLUMNS .. " FROM users WHERE id = ? LIMIT 1",
		id
	)
	return rows and rows[1] or nil
end

local function find_user_by_username(username)
	local db = require("lapis.db")
	local rows = db.query(
		"SELECT " .. USER_COLUMNS .. " FROM users WHERE username = ? LIMIT 1",
		username
	)
	return rows and rows[1] or nil
end

local function find_relationship(id)
	local db = require("lapis.db")
	local rows = db.query(
		[[
			SELECT id, user_id_requester, user_id_related, relationship_type, activity_id
			FROM users_relationship
			WHERE id = ?
			LIMIT 1
		]],
		id
	)
	return rows and rows[1] or nil
end

local function active_between(left_id, right_id)
	local db = require("lapis.db")
	local rows = db.query(
		[[
			SELECT id
			FROM users_relationship
			WHERE relationship_type IN (?, ?)
				AND (
					(user_id_requester = ? AND user_id_related = ?)
					OR (user_id_requester = ? AND user_id_related = ?)
				)
			LIMIT 1
		]],
		FRIEND,
		FRIEND_REQUEST,
		left_id,
		right_id,
		right_id,
		left_id
	)
	return rows and rows[1] or nil
end

function FriendService.list(user_id)
	local db = require("lapis.db")
	return db.query(
		[[
			SELECT
				r.id,
				r.user_id_requester,
				r.user_id_related,
				r.relationship_type,
				r.activity_id,
				requester.username AS requester_username,
				CASE
					WHEN r.user_id_related = ? THEN requester.username
					ELSE related.username
				END AS other_username
			FROM users_relationship AS r
			INNER JOIN users AS requester ON requester.id = r.user_id_requester
			INNER JOIN users AS related ON related.id = r.user_id_related
			WHERE (r.user_id_requester = ? OR r.user_id_related = ?)
				AND r.relationship_type <> ?
			ORDER BY r.id
		]],
		user_id,
		user_id,
		user_id,
		REJECTED
	)
end

function FriendService.add(actor_id, actor_username, username)
	if username == actor_username then
		return "self"
	end
	local target = find_user_by_username(username)
	if not target then
		return "not_found"
	end
	if tonumber(target.id) == tonumber(actor_id) then
		return "self"
	end
	if active_between(actor_id, target.id) then
		return "exists"
	end
	local follow_activity_id = activity_id()
	local db = require("lapis.db")
	local rows = db.insert("users_relationship", {
		user_id_requester = tonumber(actor_id),
		user_id_related = tonumber(target.id),
		relationship_type = FRIEND_REQUEST,
		activity_id = follow_activity_id,
		created_at = today(),
	}, {
		returning = { "id" },
	})
	local inserted = rows and rows[1]
	if not inserted or inserted.id == nil then
		error("friend insert returned no id")
	end
	local requester = find_user_by_id(actor_id)
	if not requester then
		error("requester missing")
	end
	return "created", {
		id = tonumber(inserted.id),
		activity_id = follow_activity_id,
		requester = requester,
		target = target,
	}
end

local function require_user(id, label)
	local user = find_user_by_id(id)
	if not user then
		error(label .. " missing")
	end
	return user
end

local function incoming(actor_id, relationship_id)
	local row = find_relationship(relationship_id)
	if not row then
		return "missing"
	end
	if tonumber(row.user_id_related) ~= tonumber(actor_id) then
		return "forbidden"
	end
	return nil, row
end

function FriendService.accept(actor_id, relationship_id)
	local outcome, row = incoming(actor_id, relationship_id)
	if outcome then
		return outcome
	end
	if row.relationship_type == FRIEND then
		return "already"
	end
	if row.relationship_type ~= FRIEND_REQUEST then
		return "not_pending"
	end
	local db = require("lapis.db")
	db.query(
		"UPDATE users_relationship SET relationship_type = ? WHERE id = ?",
		FRIEND,
		relationship_id
	)
	return "accepted", {
		id = tonumber(row.id),
		activity_id = row.activity_id,
		requester = require_user(row.user_id_requester, "requester"),
		related = require_user(row.user_id_related, "related"),
	}
end

function FriendService.reject(actor_id, relationship_id)
	local outcome, row = incoming(actor_id, relationship_id)
	if outcome then
		return outcome
	end
	if row.relationship_type == REJECTED then
		return "already"
	end
	if row.relationship_type ~= FRIEND_REQUEST then
		return "not_pending"
	end
	local db = require("lapis.db")
	db.query(
		"UPDATE users_relationship SET relationship_type = ? WHERE id = ?",
		REJECTED,
		relationship_id
	)
	return "rejected", {
		id = tonumber(row.id),
		activity_id = row.activity_id,
		requester = require_user(row.user_id_requester, "requester"),
		related = require_user(row.user_id_related, "related"),
	}
end

function FriendService.remove(actor_id, relationship_id)
	local row = find_relationship(relationship_id)
	if not row then
		return "missing"
	end
	local requester_id = tonumber(row.user_id_requester)
	local related_id = tonumber(row.user_id_related)
	local actor = tonumber(actor_id)
	if requester_id ~= actor and related_id ~= actor then
		return "forbidden"
	end
	if row.relationship_type ~= FRIEND then
		return "not_friend"
	end
	local other_id = requester_id == actor and related_id or requester_id
	local actor_user = require_user(actor, "actor")
	local other = require_user(other_id, "other")
	local db = require("lapis.db")
	db.query("DELETE FROM users_relationship WHERE id = ?", relationship_id)
	return "removed", {
		id = tonumber(row.id),
		actor = actor_user,
		other = other,
	}
end

return FriendService
