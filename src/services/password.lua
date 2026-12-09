-- Django 5.0 PBKDF2PasswordHasher: pbkdf2_sha256$iterations$salt$hash
local bit = require("bit")
local rand = require("resty.random")
local kdf = require("resty.openssl.kdf")

local Password = {}

local ITERATIONS = 720000
local SALT_LENGTH = 22
local DIGEST_BYTES = 32
local ALPHABET = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"

local function constant_time_equal(left, right)
	if #left ~= #right then
		return false
	end
	local diff = 0
	for i = 1, #left do
		diff = bit.bor(diff, bit.bxor(left:byte(i), right:byte(i)))
	end
	return diff == 0
end

local function random_salt(length)
	local chars = {}
	while #chars < length do
		local bytes, err = rand.bytes(length, true)
		if not bytes then
			return nil, err
		end
		for i = 1, #bytes do
			local byte = bytes:byte(i)
			-- 62 * 4 = 248. Reject the rest so the salt stays uniform.
			if byte < 248 then
				local index = (byte % #ALPHABET) + 1
				chars[#chars + 1] = ALPHABET:sub(index, index)
				if #chars == length then
					break
				end
			end
		end
	end
	return table.concat(chars)
end

local function pbkdf2(password, salt, iterations)
	local raw, err = kdf.derive({
		type = kdf.PBKDF2,
		md = "sha256",
		pass = password,
		salt = salt,
		pbkdf2_iter = iterations,
		outlen = DIGEST_BYTES,
	})
	if not raw then
		return nil, err
	end
	return ngx.encode_base64(raw)
end

function Password.encode(password, salt, iterations)
	if type(password) ~= "string" or type(salt) ~= "string" or salt == "" or salt:find("$", 1, true) then
		return nil, "password and salt are required"
	end
	iterations = iterations or ITERATIONS
	if type(iterations) ~= "number" or iterations < 1 or iterations % 1 ~= 0 then
		return nil, "invalid iterations"
	end
	local hash, err = pbkdf2(password, salt, iterations)
	if not hash then
		return nil, err
	end
	return "pbkdf2_sha256$" .. tostring(iterations) .. "$" .. salt .. "$" .. hash
end

function Password.hash(password)
	local salt, err = random_salt(SALT_LENGTH)
	if not salt then
		return nil, err
	end
	return Password.encode(password, salt, ITERATIONS)
end

-- Check a stored hash. Does not rehash when the iteration count is old.
function Password.verify(password, encoded)
	if type(password) ~= "string" or type(encoded) ~= "string" then
		return false
	end
	if encoded == "" or encoded:sub(1, 1) == "!" then
		return false
	end
	local algorithm, iterations, salt = encoded:match("^([^$]+)%$([^$]+)%$([^$]+)%$.+$")
	if algorithm ~= "pbkdf2_sha256" then
		return false
	end
	iterations = tonumber(iterations)
	if not iterations or iterations < 1 or iterations % 1 ~= 0 or not salt or salt == "" then
		return false
	end
	local again = Password.encode(password, salt, iterations)
	if not again then
		return false
	end
	return constant_time_equal(encoded, again)
end

return Password
