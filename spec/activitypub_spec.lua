package.path = "/app/?.lua;/app/?/init.lua;./?.lua;./?/init.lua;" .. package.path

local cjson = require("cjson")
cjson.encode_escape_forward_slash(false)

local base64 = require("lib.base64")
local digest = require("openssl.digest")
local pkey = require("openssl.pkey")
local Keys = require("src.services.keys")
local HttpSignatureService = require("src.services.http_signature_service")
local Delivery = require("src.services.federation_delivery_service")
local Follow = require("src.services.activitypub.follow")
local Accept = require("src.services.activitypub.accept")
local Reject = require("src.services.activitypub.reject")
local ActorSerializer = require("src.serializers.actor_serializer")
local InboxService = require("src.services.inbox_service")
local Nakama = require("src.services.nakama")

local failures = 0

local function check(condition, message)
	if not condition then
		failures = failures + 1
		io.stderr:write("FAIL ", message, "\n")
	end
end

local function encodes(value)
	return cjson.encode(value)
end

local EMPTY_DIGEST = "SHA-256=47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU="
check(HttpSignatureService.digest_header("") == EMPTY_DIGEST, "empty body digest is SHA-256=")
check(
	HttpSignatureService.digest_header('{"type":"Follow"}')
		== "SHA-256=GYwYnH3BiO6aICFt0ThC5bUIJ4byvqdpWtR8m5fNkww=",
	"follow body digest is SHA-256="
)
check(HttpSignatureService.digest_header("x"):sub(1, 8) == "SHA-256=", "digest prefix is uppercase SHA-256")
check(
	HttpSignatureService.rfc1123_date(0) == "Thu, 01 Jan 1970 00:00:00 GMT",
	"date is RFC 1123 GMT"
)

local public_pem, private_pem, key_err = Keys.generate_rsa_2048()
check(public_pem ~= nil, key_err or "rsa key")

local signed_body = '{"type":"Follow"}'
local date_header = HttpSignatureService.rfc1123_date(0)
local digest_header = HttpSignatureService.digest_header(signed_body)
local headers, signing_string
if private_pem then
	headers, signing_string = HttpSignatureService.signature_headers({
		method = "POST",
		path_with_query = "/users/bea/inbox/",
		host = "remote.example",
		date = date_header,
		digest = digest_header,
		key_id = "http://api:8000/users/ada/json#main-key",
		private_key_pem = private_pem,
	})
end
check(headers ~= nil, "signature headers")
if headers then
	check(headers.Date == date_header, "date header is the signed date")
	check(headers.Digest == digest_header, "digest header is the signed digest")
	check(
		signing_string
			== "(request-target): post /users/bea/inbox/\n"
				.. "host: remote.example\n"
				.. "date: "
				.. date_header
				.. "\n"
				.. "digest: "
				.. digest_header,
		"signing string is request-target, host, date, digest"
	)
	check(
		headers.Signature:find(
			'keyId="http://api:8000/users/ada/json#main-key",algorithm="rsa-sha256",headers="(request-target) host date digest",signature="',
			1,
			true
		) == 1,
		"signature header names rsa-sha256 and the four headers"
	)
	local signature_b64 = headers.Signature:match('signature="([^"]+)"')
	local key = pkey.new(private_pem)
	local sha = digest.new("sha256")
	sha:update(signing_string)
	local verified = key and signature_b64 and key:verify(base64.decode(signature_b64), sha)
	check(verified, "rsa-sha256 signature verifies")
	local tampered = digest.new("sha256")
	tampered:update(signing_string .. " ")
	check(not key:verify(base64.decode(signature_b64), tampered), "tampered signing string does not verify")
end

local ada = {
	username = "ada",
	url = "http://api:8000/users/ada",
	long_url = "http://api:8000/users/ada/json",
	inbox_url = "http://api:8000/users/ada/inbox/",
	outbox_url = "http://api:8000/users/ada/outbox/",
	public_key = "-----BEGIN PUBLIC KEY-----\nMIIB\n-----END PUBLIC KEY-----\n",
	private_key = private_pem,
}
local bea = {
	username = "bea",
	url = "http://api:8000/users/bea",
	long_url = "http://api:8000/users/bea/json",
	inbox_url = "http://api:8000/users/bea/inbox/",
	outbox_url = "http://api:8000/users/bea/outbox/",
	public_key = nil,
	private_key = private_pem,
}

local person = ActorSerializer.person(ada)
local person_json = encodes(person)
local person_decoded = cjson.decode(person_json)
check(person_decoded["@context"] == "https://www.w3.org/ns/activitystreams", "actor context")
check(person_decoded.id == "http://api:8000/users/ada/json", "actor id is the stored url plus /json")
check(person_decoded.type == "Person", "actor type is Person")
check(person_decoded.preferredUsername == "ada", "actor preferred username")
check(person_decoded.inbox == ada.inbox_url, "actor inbox")
check(person_decoded.outbox == ada.outbox_url, "actor outbox")
check(person_decoded.url == ada.url, "actor url stays off /json")
check(person_decoded.publicKey.id == "http://api:8000/users/ada/json#main-key", "public key id")
check(person_decoded.publicKey.owner == ada.url, "public key owner is the actor url")
check(person_decoded.publicKey.publicKeyPem == ada.public_key, "public key pem")
check(person_json:find("email", 1, true) == nil, "actor document has no email")
check(person_json:find("password", 1, true) == nil, "actor document has no password")
check(person_json:find("private_key", 1, true) == nil, "actor document has no private key field")
check(person_json:find("BEGIN RSA PRIVATE", 1, true) == nil, "actor document has no private pem")
check(person_json:find('"level"', 1, true) == nil, "actor document has no level")
local missing_key = ActorSerializer.person({
	username = "bea",
	url = bea.url,
	inbox_url = bea.inbox_url,
	outbox_url = bea.outbox_url,
	public_key = nil,
})
check(encodes(missing_key):find('"publicKeyPem":null', 1, true) ~= nil, "missing public key is null")
check(ActorSerializer.person({ username = "ada", url = "" }) == nil, "blank actor url is refused")

local follow_id = "http://localhost:8000/activities/11111111-1111-4111-8111-111111111111"
local follow_activity = Follow.activity(ada, bea, follow_id)
check(follow_activity["@context"] == "https://www.w3.org/ns/activitystreams", "follow context")
check(follow_activity.id == follow_id, "follow id is the public activity id")
check(follow_activity.type == "Follow", "follow type")
check(follow_activity.actor == ada.long_url, "follow actor is the requester long url")
check(follow_activity.object == bea.long_url, "follow object is the target long url")
local follow_delivery = Follow.delivery(ada, bea, follow_id)
check(follow_delivery.inbox_url == bea.inbox_url, "follow is delivered to the target inbox")
check(follow_delivery.key_id == ada.long_url .. "#main-key", "follow key id is the requester long url")
check(follow_delivery.private_key_pem == ada.private_key, "follow signs with the requester key")

local accept_activity = Accept.activity(bea, ada, 15, follow_id)
check(accept_activity.id == bea.long_url .. "#accepts/follows/15", "accept id")
check(accept_activity.type == "Accept", "accept type")
check(accept_activity.actor == bea.long_url, "accept actor is the accepter")
check(accept_activity.object.id == follow_id, "accept object is the follow id")
check(accept_activity.object.type == "Follow", "accept object type")
check(accept_activity.object.actor == bea.long_url, "accept follow actor matches Django")
check(accept_activity.object.object == ada.long_url, "accept follow object is the requester")
local accept_delivery = Accept.delivery(bea, ada, 15, follow_id)
check(accept_delivery.inbox_url == ada.inbox_url, "accept is delivered to the requester inbox")
check(accept_delivery.key_id == bea.long_url .. "#main-key", "accept key id is the accepter long url")
check(encodes(Accept.activity(bea, ada, 15, nil)):find('"id":null', 1, true) ~= nil, "missing follow id is null")

local reject_activity = Reject.activity(bea, ada, 15, follow_id)
check(reject_activity.id == bea.long_url .. "#rejects/follows/15", "reject id")
check(reject_activity.type == "Reject", "reject type")
check(reject_activity.actor == bea.long_url, "reject actor is the rejector")
check(reject_activity.object.actor == bea.long_url, "reject follow actor matches Django")
check(reject_activity.object.object == ada.long_url, "reject follow object is the requester")
check(Reject.delivery(bea, ada, 15, follow_id).key_id == bea.long_url .. "#main-key", "reject key id")

local original_schedule = Delivery.schedule
Delivery.schedule = function()
	error("inbox down")
end
local follow_fired, follow_err = pcall(Follow.fire, ada, bea, follow_id)
local accept_fired = pcall(Accept.fire, bea, ada, 15, follow_id)
local reject_fired = pcall(Reject.fire, bea, ada, 15, follow_id)
check(follow_fired, follow_err or "follow delivery failure stays off the friend response")
check(accept_fired, "accept delivery failure stays off the friend response")
check(reject_fired, "reject delivery failure stays off the friend response")
Delivery.schedule = original_schedule

local posted
local previous_https = package.loaded["ssl.https"]
package.loaded["ssl.https"] = {
	request = function(options)
		posted = options
		return true, 200, {}, "HTTP/1.1 200 OK"
	end,
}

local refused, refuse_err = Delivery.deliver_activity({
	inbox_url = "http://api:8000/users/bea/inbox/",
	activity = follow_activity,
	key_id = ada.long_url .. "#main-key",
	private_key_pem = private_pem,
})
check(refused == nil, "http inbox is not delivered")
check(refuse_err == "only https inbox endpoints are supported", "http inbox refusal")
check(posted == nil, "http inbox does not open a connection")

local invalid, invalid_err = Delivery.deliver_activity({
	inbox_url = "users/bea/inbox/",
	activity = follow_activity,
	key_id = "k",
	private_key_pem = private_pem,
})
check(invalid == nil and invalid_err == "invalid inbox url", "inbox url must be absolute")

local function signing_lines(host, path, date_value, digest_value)
	return "(request-target): post "
		.. path
		.. "\nhost: "
		.. host
		.. "\ndate: "
		.. date_value
		.. "\ndigest: "
		.. digest_value
end

if private_pem then
	local delivered = Delivery.deliver_activity({
		inbox_url = "https://remote.example:8443/users/bea/inbox/",
		activity = follow_activity,
		key_id = ada.long_url .. "#main-key",
		private_key_pem = private_pem,
	})
	check(delivered and delivered.ok, "https inbox delivery reports success")
	check(posted ~= nil, "https inbox is posted")
	if posted then
		check(posted.method == "POST", "delivery method is POST")
		check(posted.protocol == "tlsv1_2", "delivery uses tls 1.2")
		check(
			posted.url == "https://remote.example:8443/users/bea/inbox/",
			"delivery url keeps the port and trailing slash"
		)
		check(posted.headers["Host"] == "remote.example:8443", "host header keeps the port")
		check(posted.headers["Content-Type"] == "application/activity+json", "activity content type")
		check(posted.headers["Accept"] == "application/activity+json", "activity accept header")
		check(posted.headers["Digest"]:sub(1, 8) == "SHA-256=", "posted digest is SHA-256")
		check(posted.headers["Content-Length"] == tostring(#delivered.request_body), "content length matches the body")
		check(delivered.request_body:find(follow_id, 1, true) ~= nil, "posted body keeps the activity url")
		check(delivered.request_body:find("\\/", 1, true) == nil, "posted body does not escape slashes")
		local request_key = pkey.new(private_pem)
		local request_sha = digest.new("sha256")
		request_sha:update(signing_lines(
			posted.headers["Host"],
			"/users/bea/inbox/",
			posted.headers["Date"],
			posted.headers["Digest"]
		))
		local request_sig = posted.headers["Signature"]:match('signature="([^"]+)"')
		check(
			request_key:verify(base64.decode(request_sig), request_sha),
			"posted signature matches the body"
		)
	end

	posted = nil
	local failed = Delivery.deliver_activity({
		inbox_url = "https://remote.example/users/bea/inbox/",
		activity = { type = "Follow" },
		key_id = "not-a-key",
		private_key_pem = "not a key",
	})
	check(failed == nil, "a bad key does not look like a delivered activity")
	check(posted == nil, "a bad key does not post")
end

posted = nil
local schedule_calls = 0
package.loaded["ssl.https"] = {
	request = function()
		schedule_calls = schedule_calls + 1
		return true, 202, {}, "HTTP/1.1 202 Accepted"
	end,
}
local started = ngx.now()
Delivery.schedule({
	inbox_url = "https://remote.example/users/bea/inbox/",
	activity = follow_activity,
	key_id = ada.long_url .. "#main-key",
	private_key_pem = private_pem,
})
local elapsed = ngx.now() - started
check(elapsed < 0.5, "scheduling delivery does not wait, took " .. tostring(elapsed))
check(schedule_calls == 0, "delivery has not run before the response returns")
ngx.sleep(0.05)
check(schedule_calls == 1, "delivery runs after the response")
package.loaded["ssl.https"] = previous_https

local inbox_cases = {
	{ body = "", status = 400, error = "invalid json" },
	{ body = "   ", status = 400, error = "invalid json" },
	{ body = "{", status = 400, error = "invalid json" },
	{ body = "null", status = 400, error = "invalid activity" },
	{ body = "[]", status = 400, error = "invalid activity" },
	{ body = "0", status = 400, error = "invalid activity" },
	{ body = '"Follow"', status = 400, error = "invalid activity" },
	{ body = "{}", status = 200 },
	{ body = "{ }", status = 200 },
	{ body = '{"type":"Like"}', status = 200 },
	{ body = '{"type":null}', status = 200 },
	{ body = '{"type":"Accept"}', status = 400, error = "follow activity id required" },
	{ body = '{"type":"Reject","object":{"type":"Follow"}}', status = 400, error = "follow activity id required" },
	{ body = '{"type":"Accept","object":""}', status = 400, error = "follow activity id required" },
}
for _, case in ipairs(inbox_cases) do
	local response = InboxService.receive("ada", case.body)
	local label = case.body
	if #label > 40 then
		label = label:sub(1, 40)
	end
	check(response.status == case.status, "inbox " .. label .. " status " .. tostring(response.status))
	if case.error then
		check(encodes(response.json) == '{"error":"' .. case.error .. '"}', "inbox error " .. case.error)
	else
		check(encodes(response.json) == "{}", "ignored activity is an empty object")
	end
end

cjson.decode_array_with_array_mt(true)
local object_cases = {
	{ activity = {}, expect = nil },
	{ activity = { object = "" }, expect = nil },
	{ activity = { object = "http://localhost:8000/activities/9" }, expect = "http://localhost:8000/activities/9" },
	{ activity = { object = { id = follow_id, type = "Follow" } }, expect = follow_id },
	{ activity = { object = { id = "" } }, expect = nil },
	{ activity = { object = { type = "Follow" } }, expect = nil },
	{ activity = cjson.decode('{"object":[]}'), expect = nil },
	{ activity = { object = 5 }, expect = nil },
}
for _, case in ipairs(object_cases) do
	check(InboxService.follow_object_id(case.activity) == case.expect, "follow object id")
end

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
	local config = require("lapis.config").get()
	local FriendService = require("src.services.friend_service")
	local UserService = require("src.services.user_service")
	local suffix = string.format("%08x", math.random(0, 0x7fffffff))
	local function name(label)
		return "ap" .. suffix .. label
	end
	local pattern = "ap" .. suffix .. "%"
	local before = relation()
	local created = before == nil
	db.query("BEGIN")
	local ok, err = xpcall(function()
		if created then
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
					public_key text,
					private_key text,
					nakama_user_id varchar(64)
				)
			]])
			db.query([[
				CREATE TABLE users_relationship (
					id bigserial PRIMARY KEY,
					user_id_requester integer NOT NULL,
					user_id_related integer NOT NULL,
					relationship_type varchar(25) NOT NULL,
					created_at date NOT NULL,
					updated_at date,
					activity_id varchar(255)
				)
			]])
		end

		local function insert_user(label, nakama_id)
			local username = name(label)
			local base = "http://api:8000/users/" .. username
			local rows = db.insert("users", {
				username = username,
				display_name = "@" .. username,
				domain = "@wildleague.org",
				url = base,
				long_url = base .. "/json",
				type = "Person",
				inbox_url = base .. "/inbox/",
				outbox_url = base .. "/outbox/",
				icon = "",
				level = 1,
				email = username .. "@example.com",
				password = "x",
				public_key = "public-pem",
				private_key = "private-pem",
				nakama_user_id = nakama_id,
			}, { returning = { "id" } })
			return rows[1]
		end

		local function row_count(activity_id)
			local rows = db.query(
				"SELECT count(*) AS n FROM users_relationship WHERE activity_id = ?",
				activity_id
			)
			return tonumber(rows[1].n)
		end

		local function relationship(activity_id)
			local rows = db.query(
				"SELECT relationship_type, user_id_requester, user_id_related FROM users_relationship WHERE activity_id = ?",
				activity_id
			)
			return rows[1]
		end

		local ada_row = insert_user("ada", "nakama-ada")
		local bea_row = insert_user("bea", "nakama-bea")
		local eve_row = insert_user("eve", "nakama-eve")
		insert_user("cy", "nakama-cy")
		insert_user("dee", "nakama-dee")

		local loaded = UserService.find_public(name("ada"))
		check(loaded.url == "http://api:8000/users/" .. name("ada"), "stored actor url keeps API_URL")
		check(loaded.inbox_url == loaded.url .. "/inbox/", "stored inbox keeps API_URL")
		local loaded_person = ActorSerializer.person(loaded)
		check(loaded_person.id == loaded.url .. "/json", "public document id uses the stored url")
		check(UserService.find_public(name("missing")) == nil, "unknown actor is missing")

		local plans = {}
		local original_dispatch = Nakama.dispatch
		Nakama.dispatch = function(calls)
			plans[#plans + 1] = calls
		end

		local function post(username, activity)
			return InboxService.receive(username, encodes(activity))
		end

		local first_id = "http://localhost:8000/activities/inbox-follow-1"
		local created_follow = post(name("bea"), {
			["@context"] = "https://www.w3.org/ns/activitystreams",
			id = first_id,
			type = "Follow",
			actor = "http://api:8000/users/" .. name("ada") .. "/json",
			object = "http://api:8000/users/" .. name("bea") .. "/json",
		})
		check(created_follow.status == 200, "inbox follow is accepted")
		check(encodes(created_follow.json) == "{}", "inbox follow body is empty")
		local stored = relationship(first_id)
		check(stored.relationship_type == "FriendRequest", "inbox follow creates a friend request")
		check(tonumber(stored.user_id_requester) == tonumber(ada_row.id), "inbox requester is the actor")
		check(tonumber(stored.user_id_related) == tonumber(bea_row.id), "inbox target is the path user")
		check(#plans == 1, "inbox follow notifies once")
		check(plans[1][1].rpc == "friends_add", "inbox follow adds the nakama friend")
		check(plans[1][1].payload.user_id == "nakama-ada", "inbox follow actor is the requester")
		check(plans[1][1].payload.friend_user_id == "nakama-bea", "inbox follow target")
		check(plans[1][2].payload.code == -1, "inbox follow notification code")
		check(plans[1][2].payload.content.event == "friend_request", "inbox follow event")
		check(plans[1][2].payload.content.other_username == name("ada"), "inbox follow other username")

		plans = {}
		local duplicate = post(name("bea"), {
			id = "http://localhost:8000/activities/inbox-follow-2",
			type = "Follow",
			actor = "http://api:8000/users/" .. name("ada") .. "/json",
		})
		check(duplicate.status == 200, "duplicate follow stays ok")
		check(#plans == 0, "duplicate follow does not notify")
		check(row_count("http://localhost:8000/activities/inbox-follow-2") == 0, "duplicate follow adds no row")

		local reverse = post(name("ada"), {
			id = "http://localhost:8000/activities/inbox-follow-3",
			type = "Follow",
			actor = "http://api:8000/users/" .. name("bea"),
		})
		check(reverse.status == 200, "follow the other way stays ok while a request is open")
		check(row_count("http://localhost:8000/activities/inbox-follow-3") == 0, "reverse follow adds no row")

		local self_follow = post(name("ada"), {
			id = first_id,
			type = "Follow",
			actor = "http://api:8000/users/" .. name("ada") .. "/json",
		})
		check(self_follow.status == 400, "self follow is rejected")
		check(encodes(self_follow.json) == '{"error":"cannot follow yourself"}', "self follow error")

		local unknown_actor = post(name("bea"), {
			id = first_id,
			type = "Follow",
			actor = "http://api:8000/users/nobody/json",
		})
		check(unknown_actor.status == 400, "unknown actor is rejected")
		check(encodes(unknown_actor.json) == '{"error":"actor not found"}', "unknown actor error")

		local unknown_user = post(name("missing"), {
			id = first_id,
			type = "Follow",
			actor = "http://api:8000/users/" .. name("ada") .. "/json",
		})
		check(unknown_user.status == 404, "unknown inbox user")
		check(encodes(unknown_user.json) == '{"error":"user not found"}', "unknown user error")

		local missing_id = post(name("cy"), {
			type = "Follow",
			actor = "http://api:8000/users/" .. name("dee") .. "/json",
		})
		check(missing_id.status == 400, "follow without an id is rejected")
		check(encodes(missing_id.json) == '{"error":"activity id required"}', "activity id error")

		plans = {}
		local accepted = post(name("bea"), {
			type = "Accept",
			object = { id = first_id, type = "Follow" },
		})
		check(accepted.status == 200, "inbox accept is ok")
		check(relationship(first_id).relationship_type == "Friend", "inbox accept makes them friends")
		check(plans[1][3].payload.code == -2, "inbox accept notification code")
		check(plans[1][3].payload.content.event == "friend_accepted", "inbox accept event")
		check(plans[1][3].payload.user_id == "nakama-ada", "inbox accept notifies the requester")
		check(plans[1][3].payload.content.other_username == name("bea"), "inbox accept other username")

		plans = {}
		local accepted_again = post(name("bea"), {
			type = "Accept",
			object = first_id,
		})
		check(accepted_again.status == 200, "accepting a friend again is ok")
		check(#plans == 0, "accepting a friend again does not notify")
		check(relationship(first_id).relationship_type == "Friend", "second accept stays friends")

		local rejected_friend = post(name("bea"), {
			type = "Reject",
			object = { id = first_id },
		})
		check(rejected_friend.status == 400, "rejecting a friend is not a pending request")
		check(
			encodes(rejected_friend.json) == '{"error":"not a pending friend request"}',
			"reject friend error"
		)
		check(relationship(first_id).relationship_type == "Friend", "failed reject leaves the friendship")

		local missing_follow = post(name("bea"), {
			type = "Accept",
			object = "http://localhost:8000/activities/missing",
		})
		check(missing_follow.status == 404, "unknown follow id")
		check(encodes(missing_follow.json) == '{"error":"relationship not found"}', "missing relationship error")

		local reject_id = "http://localhost:8000/activities/inbox-reject-1"
		plans = {}
		local reject_follow = post(name("dee"), {
			id = reject_id,
			type = "Follow",
			actor = "http://api:8000/users/" .. name("cy") .. "/json",
		})
		check(reject_follow.status == 200, "second pair follow is accepted")
		local rejected = post(name("dee"), {
			type = "Reject",
			object = reject_id,
		})
		check(rejected.status == 200, "inbox reject is ok")
		check(relationship(reject_id).relationship_type == "Rejected", "inbox reject records rejected")
		check(plans[#plans][3].payload.code == -3, "inbox reject notification code")
		check(plans[#plans][3].payload.content.event == "friend_rejected", "inbox reject event")
		check(plans[#plans][3].payload.content.other_username == name("dee"), "inbox reject other username")

		plans = {}
		local rejected_again = post(name("dee"), {
			type = "Reject",
			object = { id = reject_id },
		})
		check(rejected_again.status == 200, "rejecting again is ok")
		check(#plans == 0, "rejecting again does not notify")
		local accept_rejected = post(name("dee"), {
			type = "Accept",
			object = reject_id,
		})
		check(accept_rejected.status == 400, "accepting a rejected request is not pending")
		check(relationship(reject_id).relationship_type == "Rejected", "failed accept stays rejected")

		plans = {}
		local again_id = "http://localhost:8000/activities/inbox-follow-again"
		local again = post(name("dee"), {
			id = again_id,
			type = "Follow",
			actor = "http://api:8000/users/" .. name("cy") .. "/json",
		})
		check(again.status == 200, "a new follow is allowed after a rejection")
		check(relationship(again_id).relationship_type == "FriendRequest", "the new follow is a request")
		check(#plans == 1, "the new follow notifies")

		Nakama.dispatch = function()
			error("nakama down")
		end
		local survived = post(name("eve"), {
			id = "http://localhost:8000/activities/inbox-nakama-down",
			type = "Follow",
			actor = "http://api:8000/users/" .. name("ada") .. "/json",
		})
		check(survived.status == 200, "a nakama failure does not change the inbox status")
		check(
			relationship("http://localhost:8000/activities/inbox-nakama-down").relationship_type == "FriendRequest",
			"the request is stored when nakama fails"
		)
		Nakama.dispatch = original_dispatch

		local outcome, extra = FriendService.add(ada_row.id, name("ada"), name("eve"))
		check(outcome == "exists", "api add sees the inbox request, got " .. tostring(outcome))
		local added, added_extra = FriendService.add(ada_row.id, name("ada"), name("cy"))
		check(added == "created", "api add creates a request, got " .. tostring(added))
		if added == "created" then
			check(
				added_extra.activity_id:sub(1, #config.public_url + 12) == config.public_url .. "/activities/",
				"new activity id uses PUBLIC_URL"
			)
			check(
				added_extra.requester.long_url == "http://api:8000/users/" .. name("ada") .. "/json",
				"delivery actor stays on the stored API_URL"
			)
			check(
				added_extra.target.inbox_url == "http://api:8000/users/" .. name("cy") .. "/inbox/",
				"delivery inbox stays on the stored API_URL"
			)
			check(added_extra.requester.private_key == "private-pem", "delivery keeps the stored private key")
			local api_follow = Follow.delivery(added_extra.requester, added_extra.target, added_extra.activity_id)
			check(api_follow.activity.id == added_extra.activity_id, "outbound follow uses the stored activity id")
			check(api_follow.activity.actor == added_extra.requester.long_url, "outbound follow actor")
			check(api_follow.key_id == added_extra.requester.long_url .. "#main-key", "outbound follow key id")
			local accepted_outcome, accepted_extra = FriendService.accept(tonumber(db.query(
				"SELECT id FROM users WHERE username = ? LIMIT 1",
				name("cy")
			)[1].id), added_extra.id)
			check(accepted_outcome == "accepted", "api accept, got " .. tostring(accepted_outcome))
			if accepted_outcome == "accepted" then
				local api_accept = Accept.activity(
					accepted_extra.related,
					accepted_extra.requester,
					accepted_extra.id,
					accepted_extra.activity_id
				)
				check(api_accept.object.id == added_extra.activity_id, "api accept points at the follow")
				check(api_accept.actor == accepted_extra.related.long_url, "api accept actor is the accepter")
				check(api_accept.object.actor == api_accept.actor, "api accept follow actor matches Django")
			end
		end
		check(eve_row ~= nil and bea_row ~= nil, "inserted the other users")
	end, debug.traceback)
	pcall(function()
		db.query("ROLLBACK")
	end)
	if created then
		if relation() ~= nil then
			pcall(function()
				db.query("DROP TABLE IF EXISTS users_relationship")
				db.query("DROP TABLE IF EXISTS users")
			end)
			check(false, "temporary users table survived rollback")
		end
	else
		local left = db.query("SELECT count(*) AS n FROM users WHERE username LIKE ?", pattern)
		if tonumber(left[1].n) > 0 then
			db.query(
				[[
					DELETE FROM users_relationship
					WHERE user_id_requester IN (SELECT id FROM users WHERE username LIKE ?)
						OR user_id_related IN (SELECT id FROM users WHERE username LIKE ?)
				]],
				pattern,
				pattern
			)
			db.query("DELETE FROM users WHERE username LIKE ?", pattern)
			check(false, "test users survived rollback")
		end
	end
	check(ok, err or "inbox database behavior")
end

local db_ok, db_err = pcall(exercise_database)
check(db_ok, db_err or "database setup")

if failures > 0 then
	io.stderr:write(failures, " failed\n")
	os.exit(1)
end
print("ok")
