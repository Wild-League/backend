local cjson = require("cjson")
local Nakama = require("src.services.nakama")

local InboxService = {}

local FRIEND = "Friend"
local FRIEND_REQUEST = "FriendRequest"
local REJECTED = "Rejected"

local function empty_ok()
	return { status = 200, json = {} }
end

local function error_json(status, message)
	return { status = status, json = { error = message } }
end

local function is_array(value)
	return type(value) == "table" and getmetatable(value) == cjson.array_mt
end

local function is_object(value)
	return type(value) == "table" and not is_array(value)
end

local function present_string(value)
	if type(value) == "string" and value ~= "" then
		return value
	end
	return nil
end

function InboxService.follow_object_id(activity)
	local object = activity.object
	if is_object(object) then
		return present_string(object.id)
	end
	return present_string(object)
end

function InboxService.parse(body)
	if type(body) ~= "string" then
		return nil, error_json(400, "invalid json")
	end
	cjson.decode_array_with_array_mt(true)
	local ok, data = pcall(cjson.decode, body)
	if not ok then
		return nil, error_json(400, "invalid json")
	end
	if not is_object(data) then
		return nil, error_json(400, "invalid activity")
	end
	return data
end

local function today()
	return os.date("!%Y-%m-%d", ngx.time())
end

local function find_user_by_username(username)
	local db = require("lapis.db")
	local rows = db.query(
		"SELECT id, username, nakama_user_id FROM users WHERE username = ? LIMIT 1",
		username
	)
	return rows and rows[1] or nil
end

local function find_user_by_actor(actor_url)
	local db = require("lapis.db")
	local rows = db.query(
		[[
			SELECT id, username, nakama_user_id
			FROM users
			WHERE long_url = ? OR url = ?
			LIMIT 1
		]],
		actor_url,
		actor_url
	)
	return rows and rows[1] or nil
end

local function find_user_by_id(id)
	local db = require("lapis.db")
	local rows = db.query(
		"SELECT id, username, nakama_user_id FROM users WHERE id = ? LIMIT 1",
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

local function find_by_activity(activity_id)
	local db = require("lapis.db")
	local rows = db.query(
		[[
			SELECT id, user_id_requester, user_id_related, relationship_type, activity_id
			FROM users_relationship
			WHERE activity_id = ?
			LIMIT 2
		]],
		activity_id
	)
	if not rows or not rows[1] then
		return nil
	end
	if rows[2] then
		error("more than one relationship for activity")
	end
	return rows[1]
end

local function side_effects(calls)
	pcall(Nakama.dispatch, calls)
end

local function notify_pair(row, plan)
	local requester = find_user_by_id(row.user_id_requester)
	local related = find_user_by_id(row.user_id_related)
	if not requester or not related then
		return
	end
	side_effects(plan(related, requester, tonumber(row.id)))
end

local function handle_follow(username, activity)
	local target = find_user_by_username(username)
	if not target then
		return error_json(404, "user not found")
	end
	local actor_url = present_string(activity.actor)
	local requester = actor_url and find_user_by_actor(actor_url) or nil
	if not requester then
		return error_json(400, "actor not found")
	end
	if tonumber(requester.id) == tonumber(target.id) then
		return error_json(400, "cannot follow yourself")
	end
	local activity_id = present_string(activity.id)
	if not activity_id then
		return error_json(400, "activity id required")
	end
	if active_between(requester.id, target.id) then
		return empty_ok()
	end
	local db = require("lapis.db")
	local rows = db.insert("users_relationship", {
		user_id_requester = tonumber(requester.id),
		user_id_related = tonumber(target.id),
		relationship_type = FRIEND_REQUEST,
		activity_id = activity_id,
		created_at = today(),
	}, {
		returning = { "id" },
	})
	local inserted = rows and rows[1]
	if not inserted or inserted.id == nil then
		error("inbox insert returned no id")
	end
	side_effects(Nakama.plan_invite(requester, target, tonumber(inserted.id)))
	return empty_ok()
end

local function handle_decision(activity, already, next_type, plan)
	local follow_id = InboxService.follow_object_id(activity)
	if not follow_id then
		return error_json(400, "follow activity id required")
	end
	local row = find_by_activity(follow_id)
	if not row then
		return error_json(404, "relationship not found")
	end
	if row.relationship_type == already then
		return empty_ok()
	end
	if row.relationship_type ~= FRIEND_REQUEST then
		return error_json(400, "not a pending friend request")
	end
	local db = require("lapis.db")
	db.query(
		"UPDATE users_relationship SET relationship_type = ? WHERE id = ?",
		next_type,
		row.id
	)
	notify_pair(row, plan)
	return empty_ok()
end

function InboxService.receive(username, body)
	local activity, err = InboxService.parse(body)
	if err then
		return err
	end
	local kind = activity.type
	if kind == "Follow" then
		return handle_follow(username, activity)
	end
	if kind == "Accept" then
		return handle_decision(activity, FRIEND, FRIEND, Nakama.plan_accept)
	end
	if kind == "Reject" then
		return handle_decision(activity, REJECTED, REJECTED, Nakama.plan_reject)
	end
	return empty_ok()
end

return InboxService
