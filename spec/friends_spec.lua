package.path = "/app/?.lua;/app/?/init.lua;./?.lua;./?/init.lua;" .. package.path

local cjson = require("cjson")
cjson.encode_escape_forward_slash(false)
local FriendRequest = require("src.services.friend_request")
local Nakama = require("src.services.nakama")
local RelationshipSerializer = require("src.serializers.relationship_serializer")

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

local row = {
	id = 8,
	user_id_requester = 4,
	user_id_related = 9,
	relationship_type = "FriendRequest",
	activity_id = "http://localhost:8000/activities/abc",
	requester_username = "ada",
	other_username = "bea",
}
local encoded = encode(RelationshipSerializer.one(row))
check(encoded:find('"id":8', 1, true) ~= nil, "relationship id is a json number")
check(encoded:find('"user_id_requester":4', 1, true) ~= nil, "requester id is a json number")
check(encoded:find('"user_id_related":9', 1, true) ~= nil, "related id is a json number")
check(encoded:find('"relationship_type":"FriendRequest"', 1, true) ~= nil, "relationship type")
check(encoded:find('"activity_id":"http://localhost:8000/activities/abc"', 1, true) ~= nil, "activity id")
check(encoded:find('"requester_username":"ada"', 1, true) ~= nil, "requester username")
check(encoded:find('"other_username":"bea"', 1, true) ~= nil, "other username")
check(encoded:find("created_at", 1, true) == nil, "list row omits created_at")

local null_activity = encode(RelationshipSerializer.one({
	id = 1,
	user_id_requester = 2,
	user_id_related = 3,
	relationship_type = "Friend",
	activity_id = nil,
	requester_username = "ada",
	other_username = "bea",
}))
check(null_activity:find('"activity_id":null', 1, true) ~= nil, "null activity id is present")
check(encode(RelationshipSerializer.list({})) == "[]", "empty friend list is an array")
check(encode(RelationshipSerializer.list({ row })):sub(1, 1) == "[", "friend list is an array")

local _, username_required = FriendRequest.username({})
check(encode(username_required) == '{"error":"Username is required"}', "username is required")
local _, username_blank = FriendRequest.username({ username = "" })
check(encode(username_blank) == '{"error":"Username is required"}', "blank username is required")
local _, username_null = FriendRequest.username({ username = cjson.null })
check(encode(username_null) == '{"error":"Username is required"}', "null username is required")
check(FriendRequest.username({ username = "bea" }) == "bea", "username is kept")
check(FriendRequest.username({ username = "  bea  " }) == "  bea  ", "username is not trimmed")

local _, request_required = FriendRequest.friend_request_id({})
check(encode(request_required) == '{"error":"friend_request_id is required"}', "friend request id is required")
local _, request_blank = FriendRequest.friend_request_id({ friend_request_id = "" })
check(encode(request_blank) == '{"error":"friend_request_id is required"}', "blank friend request id is required")
local _, request_bad = FriendRequest.friend_request_id({ friend_request_id = "12.5" })
check(encode(request_bad) == '{"error":"friend_request_id must be an integer"}', "string float is not a friend request id")
check(FriendRequest.friend_request_id({ friend_request_id = 12.5 }) == 12, "json float truncates like python int")
check(FriendRequest.friend_request_id({ friend_request_id = "12" }) == 12, "digit string is a friend request id")
check(FriendRequest.friend_request_id({ friend_request_id = 0 }) == 0, "zero is looked up, not required")
check(FriendRequest.friend_request_id({ friend_request_id = false }) == 0, "false is python int zero")

local _, relationship_required = FriendRequest.relationship_id({})
check(encode(relationship_required) == '{"error":"relationship_id is required"}', "relationship id is required")
local _, relationship_zero = FriendRequest.relationship_id({ relationship_id = 0 })
check(encode(relationship_zero) == '{"error":"relationship_id is required"}', "zero relationship id is required")
local _, relationship_false = FriendRequest.relationship_id({ relationship_id = false })
check(encode(relationship_false) == '{"error":"relationship_id is required"}', "false relationship id is required")
check(FriendRequest.relationship_id({ relationship_id = "0" }) == 0, "string zero is present and parses")
local _, relationship_bad = FriendRequest.relationship_id({ relationship_id = "abc" })
check(relationship_bad == "invalid", "non numeric relationship id is invalid")
check(FriendRequest.relationship_id({ relationship_id = 4.2 }) == 4, "relationship id truncates")

local _, nakama_required = FriendRequest.nakama_user_id({})
check(encode(nakama_required) == '{"error":"nakama_user_id is required"}', "nakama id is required")
local _, nakama_blank = FriendRequest.nakama_user_id({ nakama_user_id = "" })
check(encode(nakama_blank) == '{"error":"nakama_user_id is required"}', "blank nakama id is required")
check(FriendRequest.nakama_user_id({ nakama_user_id = "nakama-1" }) == "nakama-1", "nakama id is kept")
check(FriendRequest.nakama_user_id({ nakama_user_id = "0" }) == "0", "string zero nakama id is kept")

local ada = { username = "ada", nakama_user_id = "nakama-ada" }
local bea = { username = "bea", nakama_user_id = "nakama-bea" }
local cy = { username = "cy", nakama_user_id = nil }

local invite = Nakama.plan_invite(ada, bea, 15)
check(#invite == 2, "invite syncs friends and notifies")
check(invite[1].rpc == "friends_add", "invite adds the requester's nakama friend")
check(invite[1].payload.user_id == "nakama-ada", "invite actor is the requester")
check(invite[1].payload.username == "ada", "invite username")
check(invite[1].payload.friend_user_id == "nakama-bea", "invite target")
check(invite[2].rpc == "send_notification", "invite notifies the target")
check(invite[2].payload.code == -1, "request notification code")
check(invite[2].payload.subject == "friend_request", "request notification subject")
check(invite[2].payload.user_id == "nakama-bea", "request notification recipient")
check(invite[2].payload.content.event == "friend_request", "request event")
check(invite[2].payload.content.other_username == "ada", "request other username")
check(invite[2].payload.content.relationship_id == 15, "request relationship id")

local invite_without_target = Nakama.plan_invite(ada, cy, 16)
check(#invite_without_target == 0, "invite skips nakama when the target has no id")
local invite_without_actor = Nakama.plan_invite(cy, bea, 17)
check(#invite_without_actor == 1, "invite still notifies when only the target has an id")
check(invite_without_actor[1].rpc == "send_notification", "notify does not require the actor nakama id")

local same = { username = "ada", nakama_user_id = "nakama-ada" }
local invite_same = Nakama.plan_invite(ada, same, 18)
check(#invite_same == 1 and invite_same[1].rpc == "send_notification", "same nakama id skips friends_add")

local accepted = Nakama.plan_accept(bea, ada, 15)
check(#accepted == 3, "accept adds both directions and notifies")
check(accepted[1].rpc == "friends_add" and accepted[1].payload.user_id == "nakama-ada", "accept adds requester first")
check(accepted[1].payload.friend_user_id == "nakama-bea", "accept requester targets the accepter")
check(accepted[2].rpc == "friends_add" and accepted[2].payload.user_id == "nakama-bea", "accept adds accepter second")
check(accepted[2].payload.friend_user_id == "nakama-ada", "accept accepter targets the requester")
check(accepted[3].payload.code == -2, "accepted notification code")
check(accepted[3].payload.user_id == "nakama-ada", "accepted notification goes to the requester")
check(accepted[3].payload.content.other_username == "bea", "accepted other username is the accepter")
check(accepted[3].payload.content.event == "friend_accepted", "accepted event")

local rejected = Nakama.plan_reject(bea, ada, 15)
check(#rejected == 3, "reject deletes both directions and notifies")
check(rejected[1].rpc == "friends_delete" and rejected[1].payload.user_id == "nakama-bea", "reject deletes the rejector first")
check(rejected[2].rpc == "friends_delete" and rejected[2].payload.user_id == "nakama-ada", "reject deletes the requester second")
check(rejected[3].payload.code == -3, "rejected notification code")
check(rejected[3].payload.content.event == "friend_rejected", "rejected event")
check(rejected[3].payload.content.other_username == "bea", "rejected other username")
check(rejected[3].payload.user_id == "nakama-ada", "rejected notification goes to the requester")

local removed = Nakama.plan_remove(ada, bea, 15)
check(#removed == 3, "remove deletes both directions and notifies")
check(removed[1].rpc == "friends_delete" and removed[1].payload.user_id == "nakama-ada", "remove deletes the actor first")
check(removed[2].rpc == "friends_delete" and removed[2].payload.user_id == "nakama-bea", "remove deletes the other second")
check(removed[3].payload.code == -4, "removed notification code")
check(removed[3].payload.user_id == "nakama-bea", "removed notification goes to the other user")
check(removed[3].payload.content.event == "friend_removed", "removed event")
check(removed[3].payload.content.other_username == "ada", "removed other username is the actor")

local request = Nakama.http_request("http://nakama:7350", "defaulthttpkey", "friends_add", "{}")
check(request.scheme == "http", "nakama scheme")
check(request.host == "nakama", "nakama host")
check(request.port == 7350, "nakama port")
check(request.host_header == "nakama:7350", "nakama host header keeps the port")
check(
	request.path == "/v2/rpc/friends_add?http_key=defaulthttpkey&unwrap=true",
	"nakama rpc query"
)
check(Nakama.http_request("", "defaulthttpkey", "friends_add", "{}") == nil, "empty nakama url is skipped")
check(Nakama.http_request("http://nakama:7350", "", "friends_add", "{}") == nil, "empty http key is skipped")
local encoded_key = Nakama.http_request("https://nakama.example", "a b&c", "send_notification", "{}")
check(encoded_key.port == 443, "https default port")
check(encoded_key.path:find("http_key=a%20b%26c", 1, true) ~= nil, "http key is encoded")
check(encoded_key.path:find("unwrap=true", 1, true) ~= nil, "unwrap stays true")

local started = ngx.now()
local dispatched, dispatch_err = pcall(
	Nakama.schedule,
	"http://127.0.0.1:1",
	"defaulthttpkey",
	"friends_add",
	invite[1].payload
)
local elapsed = ngx.now() - started
check(dispatched, dispatch_err or "schedule")
check(elapsed < 0.5, "schedule does not wait on nakama, took " .. tostring(elapsed))
ngx.sleep(0.05)

if failures > 0 then
	io.stderr:write(failures, " failed\n")
	os.exit(1)
end
print("ok")
