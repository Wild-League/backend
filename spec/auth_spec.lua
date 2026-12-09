package.path = "/app/?.lua;/app/?/init.lua;./?.lua;./?/init.lua;" .. package.path

local Password = require("src.services.password")
local Keys = require("src.services.keys")
local JWTService = require("src.services.jwt_service")
local AuthRequest = require("src.services.auth_request")
local cjson = require("cjson")
local jwt = require("resty.jwt")

local failures = 0

local function check(condition, message)
	if not condition then
		failures = failures + 1
		io.stderr:write("FAIL ", message, "\n")
	end
end

local hash_1000 = "pbkdf2_sha256$1000$abcdefghij1234567890AB$Vm+bD7prD3XYFgO5lG+k5eVSR0jkDHt1IdBEpGiQbfE="
local hash_720000 = "pbkdf2_sha256$720000$abcdefghij1234567890AB$uJgoFDc8uNfAMnqE6aT1xZipTn+PsGyWp+SQ4xQJWTU="

local encoded_1000 = Password.encode("password@123", "abcdefghij1234567890AB", 1000)
local encoded_720000 = Password.encode("password@123", "abcdefghij1234567890AB", 720000)
check(encoded_1000 == hash_1000, "pbkdf2 matches hashlib at 1000 iterations")
check(encoded_720000 == hash_720000, "pbkdf2 matches hashlib at 720000 iterations")
check(Password.verify("password@123", hash_1000), "verify accepts a 1000-iteration django hash")
check(Password.verify("password@123", hash_720000), "verify accepts a 720000-iteration django hash")
check(not Password.verify("other-pass", hash_720000), "verify rejects the wrong password")
check(not Password.verify("password@123", "!unused"), "verify rejects an unusable hash")
check(not Password.verify("password@123", "argon2$abc"), "verify rejects a different algorithm")

local fresh, fresh_err = Password.hash("password@123")
check(fresh ~= nil, fresh_err or "hash")
if fresh then
	check(fresh:sub(1, 21) == "pbkdf2_sha256$720000$", "new hashes use 720000 iterations")
	check(#fresh <= 100, "new hash fits varchar(100), length " .. tostring(#fresh))
	local _, iterations, salt, digest = fresh:match("^([^$]+)%$([^$]+)%$([^$]+)%$(.+)$")
	check(iterations == "720000", "iteration field")
	check(salt and #salt == 22, "salt is 22 characters")
	check(digest and #digest == 44, "digest is standard base64")
	check(Password.verify("password@123", fresh), "new hash verifies")
	check(not Password.verify("nope", fresh), "new hash rejects a different password")
end

local public_pem, private_pem, key_err = Keys.generate_rsa_2048()
check(public_pem ~= nil, key_err or "rsa key")
if public_pem then
	check(public_pem:find("-----BEGIN PUBLIC KEY-----", 1, true) == 1, "public pem is SubjectPublicKeyInfo")
	check(private_pem:find("-----BEGIN RSA PRIVATE KEY-----", 1, true) == 1, "private pem is TraditionalOpenSSL")
	check(not private_pem:find("-----BEGIN PRIVATE KEY-----", 1, true), "private pem is not PKCS#8")
	local loaded, load_err = require("resty.openssl.pkey").new(private_pem)
	check(loaded ~= nil, tostring(load_err))
	if loaded then
		local derived = loaded:to_PEM("public")
		check(derived == public_pem, "stored public pem matches the private key")
		check(loaded:get_size() == 256, "rsa key is 2048 bits")
	end
end

local secret = "django-insecure-test-secret"
local now = ngx.time()
local pair, pair_err = JWTService.pair(secret, 42, {
	now = now,
	access_lifetime = 86400,
	refresh_lifetime = 86400,
})
check(pair ~= nil, pair_err or "jwt pair")
if pair then
	local access = jwt:verify(secret, pair.access)
	local refresh = jwt:verify(secret, pair.refresh)
	check(access.verified, "access token verifies " .. tostring(access.reason))
	check(refresh.verified, "refresh token verifies " .. tostring(refresh.reason))
	check(access.payload.token_type == "access", "access token_type")
	check(refresh.payload.token_type == "refresh", "refresh token_type")
	check(access.payload.user_id == 42 and type(access.payload.user_id) == "number", "user_id is a number")
	check(refresh.payload.user_id == 42, "refresh user_id")
	check(access.payload.iat == now, "access iat")
	check(refresh.payload.iat == now, "refresh iat")
	check(access.payload.exp == now + 86400, "access exp is one day")
	check(refresh.payload.exp == now + 86400, "refresh exp is one day")
	check(type(access.payload.jti) == "string" and #access.payload.jti == 32, "access jti")
	check(access.payload.jti ~= refresh.payload.jti, "jti values differ")
	check(access.header.alg == "HS256" and access.header.typ == "JWT", "header")
	check(not jwt:verify(secret .. "x", pair.access).verified, "wrong secret is rejected")
end

local parsed = AuthRequest.parse_json_object('{"username":"ada","password":" secret "}')
local signin_fields = AuthRequest.signin_fields(parsed)
check(signin_fields.username == "ada" and signin_fields.password == "secret", "signin trims fields")

local _, missing = AuthRequest.signin_fields({})
check(missing.username[1] == "This field is required.", "missing username")
check(missing.password[1] == "This field is required.", "missing password")

local _, blank = AuthRequest.signin_fields({ username = "  ", password = "x" })
check(blank.username[1] == "This field may not be blank.", "blank username")

local signup_fields = AuthRequest.signup_fields({
	username = "ada",
	email = "Ada@Example.com",
	password = "secret",
})
check(signup_fields.email == "Ada@Example.com", "email keeps its case")

local _, bad_email = AuthRequest.signup_fields({
	username = "ada",
	email = "not-an-email",
	password = "secret",
})
check(bad_email.email[1] == "Enter a valid email address.", "invalid email")

local localhost = AuthRequest.signup_fields({
	username = "ada",
	email = "ada@localhost",
	password = "secret",
})
check(localhost and localhost.email == "ada@localhost", "localhost email")

local empty = cjson.encode({ errors = { "Email already exists" } })
check(empty == '{"errors":["Email already exists"]}', "errors key encodes as a list")

if failures > 0 then
	io.stderr:write(failures, " failed\n")
	os.exit(1)
end
print("ok")
