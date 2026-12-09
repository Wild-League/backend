local digest = require("openssl.digest")
local pkey = require("openssl.pkey")
local base64 = require("lib.base64")

local HttpSignatureService = {}

local function build_signing_string(method, path_with_query, host, date_header, digest_header)
	local normalized_method = string.lower(method)
	return table.concat({
		"(request-target): " .. normalized_method .. " " .. path_with_query,
		"host: " .. host,
		"date: " .. date_header,
		"digest: " .. digest_header
	}, "\n")
end

-- This luaossl raises on a PEM it cannot decode. Callers still get nil, err.
local function load_private_key(private_key_pem)
	local ok, key, key_err = pcall(pkey.new, private_key_pem)
	if not ok then
		return nil, key or "unable to load private key"
	end
	if key then
		return key
	end

	return nil, key_err or "unable to load private key"
end

local function sign_rsa_sha256(private_key_pem, signing_string)
	local key, key_err = load_private_key(private_key_pem)
	if not key then
		return nil, key_err
	end

	local sha256 = assert(digest.new("sha256"))
	sha256:update(signing_string)
	local signed, signature = pcall(key.sign, key, sha256)
	if signed and signature then
		return signature
	end

	return nil, "unable to sign request"
end

function HttpSignatureService.rfc1123_date(now_epoch)
	local epoch = now_epoch or os.time()
	return os.date("!%a, %d %b %Y %H:%M:%S GMT", epoch)
end

function HttpSignatureService.digest_header(body)
	local sha256 = assert(digest.new("sha256"))
	sha256:update(body)
	local raw_hash = assert(sha256:final())
	return "SHA-256=" .. base64.encode(raw_hash)
end

function HttpSignatureService.signature_headers(params)
	local signing_string = build_signing_string(
		params.method,
		params.path_with_query,
		params.host,
		params.date,
		params.digest
	)

	local signature, sign_err = sign_rsa_sha256(params.private_key_pem, signing_string)
	if not signature then
		return nil, sign_err
	end

	local signature_header = string.format(
		'keyId="%s",algorithm="rsa-sha256",headers="(request-target) host date digest",signature="%s"',
		params.key_id,
		base64.encode(signature)
	)

	return {
		Date = params.date,
		Digest = params.digest,
		Signature = signature_header
	}, signing_string
end

return HttpSignatureService
