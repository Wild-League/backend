-- Django AuthSerializer: RSA-2048, public SPKI PEM, private TraditionalOpenSSL PEM.
local pkey = require("resty.openssl.pkey")

local Keys = {}

local function pem_der(pem)
	local lines = {}
	for line in pem:gmatch("[^\r\n]+") do
		if not line:find("-----", 1, true) then
			lines[#lines + 1] = line
		end
	end
	if #lines == 0 then
		return nil
	end
	return ngx.decode_base64(table.concat(lines))
end

local function pem_wrap(label, der)
	local encoded = ngx.encode_base64(der)
	local lines = { "-----BEGIN " .. label .. "-----" }
	for i = 1, #encoded, 64 do
		lines[#lines + 1] = encoded:sub(i, i + 63)
	end
	lines[#lines + 1] = "-----END " .. label .. "-----"
	return table.concat(lines, "\n") .. "\n"
end

local function der_length(der, index)
	local first = der:byte(index)
	if not first then
		return nil
	end
	if first < 0x80 then
		return first, index + 1
	end
	local nbytes = first - 0x80
	if nbytes < 1 or nbytes > 3 then
		return nil
	end
	local length = 0
	for i = 1, nbytes do
		local byte = der:byte(index + i)
		if not byte then
			return nil
		end
		length = length * 256 + byte
	end
	return length, index + 1 + nbytes
end

local function der_field(der, index)
	local tag = der:byte(index)
	if not tag then
		return nil
	end
	local length, value_at = der_length(der, index + 1)
	if not length or value_at + length - 1 > #der then
		return nil
	end
	return tag, der:sub(value_at, value_at + length - 1), value_at + length
end

-- OpenSSL 3's lua binding will not write PKCS#1. PKCS#8 wraps that key in an octet string.
local function pkcs1_from_pkcs8(pkcs8_pem)
	local der = pem_der(pkcs8_pem)
	if not der then
		return nil, "private key pem"
	end
	local tag, body = der_field(der, 1)
	if tag ~= 0x30 then
		return nil, "private key sequence"
	end
	local version_tag, _, index = der_field(body, 1)
	if version_tag ~= 0x02 then
		return nil, "private key version"
	end
	local alg_tag, _, next_index = der_field(body, index)
	if alg_tag ~= 0x30 then
		return nil, "private key algorithm"
	end
	local key_tag, key_der = der_field(body, next_index)
	if key_tag ~= 0x04 or not key_der or #key_der < 100 then
		return nil, "private key octet"
	end
	return pem_wrap("RSA PRIVATE KEY", key_der)
end

function Keys.generate_rsa_2048()
	local key, err = pkey.new({
		type = "RSA",
		bits = 2048,
		exp = 65537,
	})
	if not key then
		return nil, nil, err
	end
	local public_pem, public_err = key:to_PEM("public")
	if not public_pem then
		return nil, nil, public_err
	end
	local private_pkcs8, private_err = key:to_PEM("private")
	if not private_pkcs8 then
		return nil, nil, private_err
	end
	local private_pem, convert_err = pkcs1_from_pkcs8(private_pkcs8)
	if not private_pem then
		return nil, nil, convert_err
	end
	if not public_pem:find("-----BEGIN PUBLIC KEY-----", 1, true) then
		return nil, nil, "public key format"
	end
	if not private_pem:find("-----BEGIN RSA PRIVATE KEY-----", 1, true) then
		return nil, nil, "private key format"
	end
	return public_pem, private_pem
end

return Keys
