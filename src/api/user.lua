local lapis = require("lapis")
local respond_to = require("lapis.application").respond_to
local prefix_route = require("src.prefix_routes")
local Access = require("src.services.access")
local DeckRequest = require("src.services.deck_request")
local Drf = require("src.services.drf_fields")
local FriendRequest = require("src.services.friend_request")
local FriendService = require("src.services.friend_service")
local Nakama = require("src.services.nakama")
local UserRequest = require("src.services.user_request")
local UserService = require("src.services.user_service")
local RelationshipSerializer = require("src.serializers.relationship_serializer")
local ActorSerializer = require("src.serializers.actor_serializer")
local UserSerializer = require("src.serializers.user_serializer")
local Http = require("src.services.http")
local Follow = require("src.services.activitypub.follow")
local Accept = require("src.services.activitypub.accept")
local Reject = require("src.services.activitypub.reject")

local user = lapis.Application:extend("user")

local function read_body()
	ngx.req.read_body()
	local body = ngx.req.get_body_data()
	if body then
		return body
	end
	local path = ngx.req.get_body_file()
	if not path then
		return ""
	end
	local file = io.open(path, "rb")
	if not file then
		return ""
	end
	body = file:read("*a")
	file:close()
	return body or ""
end

local function parse_body()
	return DeckRequest.json_value(read_body())
end

local function me()
	local account, err = Access.require_user()
	if err then
		return err
	end
	return { status = 200, json = UserSerializer.me(account) }
end

local function fire(calls)
	pcall(Nakama.dispatch, calls)
end

local function set_nakama_id()
	local account, err = Access.require_user()
	if err then
		return err
	end
	local data, parse_err = parse_body()
	if parse_err then
		return parse_err
	end
	local nakama_user_id, field_err = FriendRequest.nakama_user_id(data)
	if field_err then
		return Http.json(400, field_err)
	end
	local ok, update_err = pcall(UserService.set_nakama_id, account.id, nakama_user_id)
	if not ok then
		return Http.server_error("set nakama id: " .. tostring(update_err))
	end
	return Http.empty(200)
end

local function add_friend()
	local account, err = Access.require_user()
	if err then
		return err
	end
	local data, parse_err = parse_body()
	if parse_err then
		return parse_err
	end
	local username, field_err = FriendRequest.username(data)
	if field_err then
		return Http.json(400, field_err)
	end
	local ok, outcome, extra = pcall(FriendService.add, account.id, account.username, username)
	if not ok then
		return Http.server_error("add friend: " .. tostring(outcome))
	end
	if outcome == "self" then
		return Http.json(400, { error = "Cannot add yourself" })
	end
	if outcome == "not_found" then
		return Http.json(404, { error = "User not found" })
	end
	if outcome == "exists" then
		return Http.empty(200)
	end
	if outcome == "created" then
		Follow.fire(extra.requester, extra.target, extra.activity_id)
		fire(Nakama.plan_invite(extra.requester, extra.target, extra.id))
		return Http.empty(201)
	end
	return Http.server_error("add friend outcome: " .. tostring(outcome))
end

local function get_friends()
	local account, err = Access.authenticate()
	if err then
		return err
	end
	if not account then
		return { status = 200, json = RelationshipSerializer.list({}) }
	end
	local ok, rows = pcall(FriendService.list, account.id)
	if not ok then
		return Http.server_error("friends: " .. tostring(rows))
	end
	return { status = 200, json = RelationshipSerializer.list(rows) }
end

local function friend_request_id()
	local data, parse_err = parse_body()
	if parse_err then
		return nil, parse_err
	end
	local id, field_err = FriendRequest.friend_request_id(data)
	if field_err then
		return nil, Http.json(400, field_err)
	end
	return id
end

local function accept_friend_request()
	local account, err = Access.require_user()
	if err then
		return err
	end
	local id, field_err = friend_request_id()
	if field_err then
		return field_err
	end
	local ok, outcome, extra = pcall(FriendService.accept, account.id, id)
	if not ok then
		return Http.server_error("accept friend: " .. tostring(outcome))
	end
	if outcome == "missing" then
		return Http.empty(404)
	end
	if outcome == "forbidden" then
		return Http.empty(403)
	end
	if outcome == "not_pending" then
		return Http.json(400, { error = "Not a pending friend request" })
	end
	if outcome == "already" then
		return Http.empty(200)
	end
	if outcome == "accepted" then
		Accept.fire(extra.related, extra.requester, extra.id, extra.activity_id)
		fire(Nakama.plan_accept(extra.related, extra.requester, extra.id))
		return Http.empty(200)
	end
	return Http.server_error("accept friend outcome: " .. tostring(outcome))
end

local function reject_friend_request()
	local account, err = Access.require_user()
	if err then
		return err
	end
	local id, field_err = friend_request_id()
	if field_err then
		return field_err
	end
	local ok, outcome, extra = pcall(FriendService.reject, account.id, id)
	if not ok then
		return Http.server_error("reject friend: " .. tostring(outcome))
	end
	if outcome == "missing" then
		return Http.empty(404)
	end
	if outcome == "forbidden" then
		return Http.empty(403)
	end
	if outcome == "not_pending" then
		return Http.json(400, { error = "Not a pending friend request" })
	end
	if outcome == "already" then
		return Http.empty(200)
	end
	if outcome == "rejected" then
		Reject.fire(extra.related, extra.requester, extra.id, extra.activity_id)
		fire(Nakama.plan_reject(extra.related, extra.requester, extra.id))
		return Http.empty(200)
	end
	return Http.server_error("reject friend outcome: " .. tostring(outcome))
end

local function remove_friend()
	local account, err = Access.require_user()
	if err then
		return err
	end
	local data, parse_err = parse_body()
	if parse_err then
		return parse_err
	end
	local id, field_err = FriendRequest.relationship_id(data)
	if field_err == "invalid" then
		return Http.server_error("relationship_id is not an integer")
	end
	if field_err then
		return Http.json(400, field_err)
	end
	local ok, outcome, extra = pcall(FriendService.remove, account.id, id)
	if not ok then
		return Http.server_error("remove friend: " .. tostring(outcome))
	end
	if outcome == "missing" then
		return Http.empty(404)
	end
	if outcome == "forbidden" then
		return Http.empty(403)
	end
	if outcome == "not_friend" then
		return Http.json(400, { error = "Not an active friendship" })
	end
	if outcome == "removed" then
		fire(Nakama.plan_remove(extra.actor, extra.other, extra.id))
		return Http.empty(204)
	end
	return Http.server_error("remove friend outcome: " .. tostring(outcome))
end

local function actor(self)
	local _, auth_err = Access.authenticate()
	if auth_err then
		return auth_err
	end
	local ok, row = pcall(UserService.find_public, self.params.username)
	if not ok then
		return Http.server_error("actor: " .. tostring(row))
	end
	if not row then
		return Http.empty(404)
	end
	local document, doc_err = ActorSerializer.person(row)
	if not document then
		return Http.server_error("actor document: " .. tostring(doc_err))
	end
	return { status = 200, json = document }
end

local function list_users()
	local _, err = Access.authenticate()
	if err then
		return err
	end
	local ok, rows = pcall(UserService.list_accounts)
	if not ok then
		return Http.server_error("user list: " .. tostring(rows))
	end
	return { status = 200, json = UserSerializer.list(rows) }
end

local function unique_username()
	return Http.json(400, { username = { "This field must be unique." } })
end

local function create_user()
	local _, err = Access.require_user()
	if err then
		return err
	end
	local data, parse_err = parse_body()
	if parse_err then
		return parse_err
	end
	local object, object_errors = DeckRequest.as_object(data)
	if object_errors then
		return Http.json(400, object_errors)
	end
	local fields, field_errors = UserRequest.account(object, false)
	if field_errors then
		return Http.json(400, field_errors)
	end
	local taken_ok, taken = pcall(UserService.username_exists, fields.username)
	if not taken_ok then
		return Http.server_error("user create lookup: " .. tostring(taken))
	end
	if taken then
		return unique_username()
	end
	local created, create_err = UserService.create_account(fields)
	if not created then
		if create_err == "username_taken" then
			return unique_username()
		end
		return Http.server_error("user create: " .. tostring(create_err))
	end
	local ok, row = pcall(UserService.find_by_id, created)
	if not ok or not row then
		return Http.server_error("user create reload: " .. tostring(row))
	end
	return { status = 201, json = UserSerializer.me(row) }
end

local function save_user(self, partial)
	local _, err = Access.require_user()
	if err then
		return err
	end
	-- GET looks this segment up as a username. Writes use the primary key.
	local id = Drf.path_id(self.params.username)
	if not id then
		return Http.not_found()
	end
	local found_ok, current = pcall(UserService.find_by_id, id)
	if not found_ok then
		return Http.server_error("user update: " .. tostring(current))
	end
	if not current then
		return Http.not_found()
	end
	local data, parse_err = parse_body()
	if parse_err then
		return parse_err
	end
	local object, object_errors = DeckRequest.as_object(data)
	if object_errors then
		return Http.json(400, object_errors)
	end
	local fields, field_errors = UserRequest.account(object, partial)
	if field_errors then
		return Http.json(400, field_errors)
	end
	if fields.username and fields.username ~= current.username then
		local taken_ok, taken = pcall(UserService.username_exists, fields.username)
		if not taken_ok then
			return Http.server_error("user update lookup: " .. tostring(taken))
		end
		if taken then
			return unique_username()
		end
	end
	local ok, row, update_err = pcall(UserService.apply_account, id, fields)
	if not ok then
		return Http.server_error("user update: " .. tostring(row))
	end
	if update_err == "username_taken" then
		return unique_username()
	end
	if not row then
		if update_err then
			return Http.server_error("user update: " .. tostring(update_err))
		end
		return Http.not_found()
	end
	return { status = 200, json = UserSerializer.me(row) }
end

local function replace_user(self)
	return save_user(self, false)
end

local function patch_user(self)
	return save_user(self, true)
end

local function destroy_user(self)
	local _, err = Access.require_user()
	if err then
		return err
	end
	local id = Drf.path_id(self.params.username)
	if not id then
		return Http.not_found()
	end
	local found_ok, current = pcall(UserService.find_by_id, id)
	if not found_ok then
		return Http.server_error("user delete: " .. tostring(current))
	end
	if not current then
		return Http.not_found()
	end
	local removed, delete_err = UserService.delete(id)
	if delete_err then
		return Http.server_error("user delete: " .. delete_err)
	end
	if not removed then
		return Http.not_found()
	end
	return Http.empty(204)
end

local function method_not_allowed(self)
	return Http.method_not_allowed(self)
end

-- Fixed paths before /:username, or "me" and "add_friend" are captured as names.
user:post(prefix_route:add("api", "/users/set_nakama_id/", set_nakama_id))
user:post(prefix_route:add("api", "/users/add_friend/", add_friend))
user:get(prefix_route:add("api", "/users/get_friends/", get_friends))
user:post(prefix_route:add("api", "/users/accept_friend_request/", accept_friend_request))
user:post(prefix_route:add("api", "/users/reject_friend_request/", reject_friend_request))
user:post(prefix_route:add("api", "/users/remove_friend/", remove_friend))
user:get(prefix_route:add("api", "/users/me/", me))
user:match(prefix_route:add("api", "/users/", respond_to({
	GET = list_users,
	POST = create_user,
	HEAD = list_users,
	on_invalid_method = method_not_allowed,
})))
user:match(prefix_route:add("api", "/users/:username/", respond_to({
	GET = actor,
	PUT = replace_user,
	PATCH = patch_user,
	DELETE = destroy_user,
	HEAD = actor,
	on_invalid_method = method_not_allowed,
})))

return user
