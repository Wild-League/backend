package.path = "/app/?.lua;/app/?/init.lua;./?.lua;./?/init.lua;" .. package.path

local cjson = require("cjson")
cjson.encode_escape_forward_slash(false)
local jwt = require("resty.jwt")
local JWTService = require("src.services.jwt_service")
local Access = require("src.services.access")
local CardService = require("src.services.card_service")
local CardSerializer = require("src.serializers.card_serializer")
local DeckSerializer = require("src.serializers.deck_serializer")
local UserSerializer = require("src.serializers.user_serializer")

local failures = 0

local function check(condition, message)
	if not condition then
		failures = failures + 1
		io.stderr:write("FAIL ", message, "\n")
	end
end

local stone = {
	id = 1,
	name = "Stone Axe",
	type = "char",
	cooldown = "1.50",
	attack_speed = 0.25,
	damage = "10.00",
	attack_range = nil,
	speed = "1.10",
	life = 100,
	img_card = "http://localhost:8333/cards/stone.png",
	img_preview = "http://localhost:8333/cards/stone-preview.png",
	img_attack = nil,
	img_death = nil,
	img_walk = nil,
	frame_width = 64,
	frame_height = ngx.null,
}

local encoded = cjson.encode(CardSerializer.one(stone))
check(encoded:find('"cooldown":"1.50"', 1, true) ~= nil, "cooldown stays a two-decimal string")
check(encoded:find('"attack_speed":"0.25"', 1, true) ~= nil, "numeric attack_speed becomes a string")
check(encoded:find('"damage":"10.00"', 1, true) ~= nil, "damage keeps two decimal places")
check(encoded:find('"speed":"1.10"', 1, true) ~= nil, "speed keeps two decimal places")
check(encoded:find('"attack_range":null', 1, true) ~= nil, "null decimal is present")
check(encoded:find('"life":100', 1, true) ~= nil, "life is a json number")
check(encoded:find('"frame_height":null', 1, true) ~= nil, "null frame height is present")
check(encoded:find('"img_card":"http://localhost:8333/cards/stone.png"', 1, true) ~= nil, "image url is absolute and unescaped")
check(encoded:find('"id":1', 1, true) ~= nil, "card id is a json number")
check(cjson.encode(CardSerializer.list({})) == "[]", "empty card list is an array")
check(cjson.encode(CardSerializer.list({ stone })):sub(1, 1) == "[", "card list is an array")

local summary = cjson.encode(DeckSerializer.summary({
	id = 10,
	name = "Main",
	created_at = "2024-05-01",
	updated_at = nil,
}))
check(summary:find('"created_at":"2024-05-01"', 1, true) ~= nil, "deck date is YYYY-MM-DD")
check(summary:find('"updated_at":null', 1, true) ~= nil, "null updated_at is present")
check(cjson.encode(DeckSerializer.summaries({})) == "[]", "empty deck list is an array")

local detail = cjson.encode(DeckSerializer.detail({ id = 10, name = "Main" }, {}))
check(detail:find('"cards":[]', 1, true) ~= nil, "deck with no cards encodes an array")
check(detail:find('"name":"Main"', 1, true) ~= nil, "deck detail name")

local me = cjson.encode(UserSerializer.me({
	id = 4,
	username = "ada",
	email = "ada@example.com",
	level = 3,
}))
check(me:find('"id":4', 1, true) ~= nil, "me id")
check(me:find('"username":"ada"', 1, true) ~= nil, "me username")
check(me:find('"email":"ada@example.com"', 1, true) ~= nil, "me email")
check(me:find('"level":3', 1, true) ~= nil, "me level is a number")

check(CardService.like_pattern("Rex") == "%Rex%", "plain name pattern")
check(CardService.like_pattern("100%") == "%100\\%%", "percent is escaped")
check(CardService.like_pattern("a_b") == "%a\\_b%", "underscore is escaped")
check(CardService.like_pattern("a\\b") == "%a\\\\b%", "backslash is escaped")

local limit, name, err = CardService.parse_list_query({})
check(limit == nil and name == nil and err == nil, "missing query has no limit")

limit, name, err = CardService.parse_list_query({ limit = "0", name = "" })
check(limit == 0 and name == nil and err == nil, "limit 0 is empty page, blank name is no filter")

limit, name, err = CardService.parse_list_query({ limit = " 5 ", name = "Rex" })
check(limit == 5 and name == "Rex" and err == nil, "limit trims and name is kept")

limit, name, err = CardService.parse_list_query({ limit = "+3" })
check(limit == 3 and err == nil, "leading plus is a limit")

limit, name, err = CardService.parse_list_query({ limit = "-1" })
check(err == "limit", "negative limit is rejected")

limit, name, err = CardService.parse_list_query({ limit = "1.5" })
check(err == "limit", "fractional limit is rejected")

limit, name, err = CardService.parse_list_query({ limit = "abc" })
check(err == "limit", "text limit is rejected")

limit, name = CardService.parse_list_query({ limit = { "1", "2" }, name = "0" })
check(limit == 2 and name == "0", "last repeated limit wins and name 0 is a filter")

local token, kind = Access.parse_authorization(nil)
check(token == nil and kind == "absent", "missing header is anonymous")
token, kind = Access.parse_authorization("")
check(kind == "absent", "empty header is anonymous")
token, kind = Access.parse_authorization("Basic abc")
check(token == nil and kind == "ignore", "non-Bearer scheme is ignored")
token, kind = Access.parse_authorization("bearer abc")
check(kind == "ignore", "Bearer scheme is case sensitive")
token, kind = Access.parse_authorization("Bearer")
check(kind == "bad", "Bearer alone is a bad header")
token, kind = Access.parse_authorization("Bearer one two")
check(kind == "bad", "Bearer with two tokens is a bad header")
token, kind = Access.parse_authorization("Bearer   secret-token")
check(token == "secret-token" and kind == nil, "Bearer collapses whitespace")

local secret = "django-insecure-test-secret"
local now = ngx.time()
local pair = JWTService.pair(secret, 7, {
	now = now,
	access_lifetime = 86400,
	refresh_lifetime = 86400,
})
local user_id = JWTService.read_access(secret, pair.access)
check(user_id == 7, "access token reads user_id")

local refresh_id, refresh_kind, refresh_message = JWTService.read_access(secret, pair.refresh)
check(refresh_id == nil, "refresh token has no user id")
check(refresh_kind == "invalid" and refresh_message == "Token has wrong type", "refresh token is rejected")

local wrong_id, wrong_kind = JWTService.read_access(secret .. "x", pair.access)
check(wrong_id == nil, "wrong secret has no user id")
check(wrong_kind == "invalid", "wrong secret is rejected")

local expired = JWTService.pair(secret, 7, {
	now = now - 30,
	access_lifetime = 1,
	refresh_lifetime = 1,
})
local expired_id, expired_kind, expired_message = JWTService.read_access(secret, expired.access)
check(expired_id == nil, "expired token has no user id")
check(expired_kind == "invalid" and expired_message == "Token 'exp' claim has expired", "expired access token: " .. tostring(expired_message))

local no_user = jwt:sign(secret, {
	header = { typ = "JWT", alg = "HS256" },
	payload = {
		token_type = "access",
		exp = now + 60,
		iat = now,
	},
})
local identity_id, identity_kind = JWTService.read_access(secret, no_user)
check(identity_id == nil, "missing user_id has no user id")
check(identity_kind == "identity", "token without user_id")

local string_id = jwt:sign(secret, {
	header = { typ = "JWT", alg = "HS256" },
	payload = {
		token_type = "access",
		exp = now + 60,
		iat = now,
		user_id = "42",
	},
})
check(JWTService.read_access(secret, string_id) == 42, "string user_id is accepted")

if failures > 0 then
	io.stderr:write(failures, " failed\n")
	os.exit(1)
end
print("ok")
