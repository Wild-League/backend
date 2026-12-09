#!/usr/bin/env resty
-- Upsert the built-in card catalog (cards 1–3) and, on an empty catalog,
-- mirror PNGs from GitHub into SeaweedFS.
package.path = "./scripts/?.lua;/app/scripts/?.lua;" .. package.path

local Postgres = require("postgres")

local UPSTREAM = "https://raw.githubusercontent.com/Wild-League/base-cards-assets/main"

local MIRROR_FILES = {
	{ "caveman", "card.png" },
	{ "caveman", "attack.png" },
	{ "caveman", "death.png" },
	{ "caveman", "walk.png" },
	{ "dino", "card.png" },
	{ "dino", "attack.png" },
	{ "dino", "death.png" },
	{ "dino", "walk.png" },
	{ "thunder", "card.png" },
	{ "thunder", "attack.png" },
}

local COLUMNS = {
	"name",
	"type",
	"life",
	"speed",
	"attack_range",
	"cooldown",
	"attack_speed",
	"damage",
	"frame_width",
	"frame_height",
	"created_at",
	"updated_at",
	"img_card",
	"img_preview",
	"img_attack",
	"img_death",
	"img_walk",
}

local EMPTY_SHA256 = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

local function out(message)
	io.stdout:write(message, "\n")
	io.stdout:flush()
end

local function die(message)
	io.stderr:write(message, "\n")
	os.exit(1)
end

local function strip(value)
	if value == nil then
		return ""
	end
	return (value:match("^%s*(.-)%s*$"))
end

local function rstrip_slash(value)
	return (value:gsub("/+$", ""))
end

local function py_repr(value)
	return "'" .. tostring(value):gsub("\\", "\\\\"):gsub("'", "\\'") .. "'"
end

local function usage()
	out("Create or update the default Card rows (ids 1-3). On an empty card table, mirrors assets from GitHub into SeaweedFS.")
	out("  --force")
	out("      Re-apply defaults even if cards already exist. Uses remote URLs only (no mirror).")
	out("  --base-url URL")
	out("      URL prefix for PNGs when not mirroring: <base>/<slug>/<file>. Default: CARD_ASSET_BASE_URL env or GitHub raw main.")
end

local function parse_args(argv)
	local force = false
	local base_url = nil
	local i = 1
	while argv[i] do
		local item = argv[i]
		if item == "--help" or item == "-h" then
			usage()
			os.exit(0)
		elseif item == "--force" then
			force = true
		elseif item == "--base-url" then
			i = i + 1
			if argv[i] == nil then
				io.stderr:write("argument --base-url: expected one argument\n")
				os.exit(2)
			end
			base_url = argv[i]
		elseif item:sub(1, 11) == "--base-url=" then
			base_url = item:sub(12)
		else
			io.stderr:write("unrecognized arguments: " .. item .. "\n")
			os.exit(2)
		end
		i = i + 1
	end
	return force, base_url
end

local function seaweed_settings()
	-- manage.py selects prod_settings when DJANGO_SETTINGS_MODULE is unset and
	-- ENV=production. An explicit DJANGO_SETTINGS_MODULE wins, same as Django.
	local settings_module = Postgres.env("DJANGO_SETTINGS_MODULE", "")
	local endpoint_default = "localhost:8333"
	local prod = settings_module == "src.config.prod_settings"
		or (settings_module == "" and Postgres.env("ENV", "") == "production")
	if prod then
		endpoint_default = "seaweedfs-s3:8333"
	end
	return {
		s3_endpoint = Postgres.env("SEAWEED_S3_ENDPOINT", endpoint_default),
		access_key = Postgres.env("SEAWEED_ACCESS_KEY", ""),
		secret_key = Postgres.env("SEAWEED_SECRET_KEY", ""),
		card_bucket = Postgres.env("SEAWEED_CARD_BUCKET", "cards"),
		public_base_url = Postgres.env("SEAWEED_PUBLIC_BASE_URL", ""),
	}
end

local function endpoint_url(endpoint)
	if endpoint:sub(1, 7) == "http://" or endpoint:sub(1, 8) == "https://" then
		return endpoint
	end
	return "http://" .. endpoint
end

local function candidate_endpoints(primary)
	local candidates = { primary }
	if primary == "http://localhost:8333" or primary == "http://127.0.0.1:8333" then
		candidates[#candidates + 1] = "http://seaweedfs-s3:8333"
	end
	return candidates
end

local function public_base_url(settings)
	local custom = strip(settings.public_base_url)
	if custom ~= "" then
		return rstrip_slash(custom)
	end
	return rstrip_slash(endpoint_url(settings.s3_endpoint))
end

local function join_url(base, slug, filename)
	return rstrip_slash(base) .. "/" .. slug .. "/" .. filename
end

local function hex_encode(raw)
	return (raw:gsub(".", function(char)
		return string.format("%02x", char:byte())
	end))
end

local function sha256_hex(data)
	local digest = require("resty.openssl.digest")
	local hasher, err = digest.new("sha256")
	if not hasher then
		return nil, err
	end
	local ok, update_err = hasher:update(data or "")
	if not ok then
		return nil, update_err
	end
	local raw, final_err = hasher:final()
	if not raw then
		return nil, final_err
	end
	if #raw == 64 and raw:match("^[0-9a-fA-F]+$") then
		return raw:lower()
	end
	return hex_encode(raw)
end

local function hmac_sha256(key, data)
	local hmac = require("resty.openssl.hmac")
	local hasher, err = hmac.new(key, "sha256")
	if not hasher then
		return nil, err
	end
	local raw, final_err = hasher:final(data)
	if not raw then
		return nil, final_err
	end
	if #raw == 64 and raw:match("^[0-9a-fA-F]+$") then
		return (raw:lower():gsub("%x%x", function(pair)
			return string.char(tonumber(pair, 16))
		end))
	end
	return raw
end

local function encode_segment(segment)
	return (segment:gsub("[^A-Za-z0-9%-%._~]", function(char)
		return string.format("%%%02X", char:byte())
	end))
end

local function canonical_uri(path)
	local encoded = {}
	for segment in path:gmatch("[^/]+") do
		encoded[#encoded + 1] = encode_segment(segment)
	end
	return "/" .. table.concat(encoded, "/")
end

local function sign_headers(secret, access, host, method, path, body, content_type)
	local amz_date = os.date("!%Y%m%dT%H%M%SZ")
	local date_stamp = amz_date:sub(1, 8)
	local payload_hash
	if body == nil or body == "" then
		payload_hash = EMPTY_SHA256
	else
		local hashed, hash_err = sha256_hex(body)
		if not hashed then
			return nil, hash_err
		end
		payload_hash = hashed
	end

	local names = { "host", "x-amz-content-sha256", "x-amz-date" }
	local values = {
		host = host,
		["x-amz-content-sha256"] = payload_hash,
		["x-amz-date"] = amz_date,
	}
	if content_type then
		table.insert(names, 1, "content-type")
		values["content-type"] = content_type
	end
	table.sort(names)

	local canonical_headers = {}
	for _, name in ipairs(names) do
		canonical_headers[#canonical_headers + 1] = name .. ":" .. values[name] .. "\n"
	end
	local signed_headers = table.concat(names, ";")
	-- Headers already end in newlines. One more newline is the blank line
	-- AWS SigV4 requires before the signed-header list.
	local canonical = table.concat({
		method,
		canonical_uri(path),
		"",
	}, "\n") .. "\n" .. table.concat(canonical_headers) .. "\n" .. signed_headers .. "\n" .. payload_hash
	local canonical_hash, canonical_err = sha256_hex(canonical)
	if not canonical_hash then
		return nil, canonical_err
	end
	local scope = date_stamp .. "/us-east-1/s3/aws4_request"
	local string_to_sign = table.concat({
		"AWS4-HMAC-SHA256",
		amz_date,
		scope,
		canonical_hash,
	}, "\n")
	local k_date, date_err = hmac_sha256("AWS4" .. secret, date_stamp)
	if not k_date then
		return nil, date_err
	end
	local k_region, region_err = hmac_sha256(k_date, "us-east-1")
	if not k_region then
		return nil, region_err
	end
	local k_service, service_err = hmac_sha256(k_region, "s3")
	if not k_service then
		return nil, service_err
	end
	local k_signing, signing_err = hmac_sha256(k_service, "aws4_request")
	if not k_signing then
		return nil, signing_err
	end
	local signature, signature_err = hmac_sha256(k_signing, string_to_sign)
	if not signature then
		return nil, signature_err
	end
	local headers = {
		["Host"] = host,
		["x-amz-date"] = amz_date,
		["x-amz-content-sha256"] = payload_hash,
		["Authorization"] = "AWS4-HMAC-SHA256 Credential=" .. access .. "/" .. scope
			.. ", SignedHeaders=" .. signed_headers
			.. ", Signature=" .. hex_encode(signature),
	}
	if content_type then
		headers["Content-Type"] = content_type
	end
	return headers
end

local S3 = {}
S3.__index = S3

function S3.new(endpoint, access_key, secret_key)
	local scheme, host = endpoint:match("^(https?)://([^/]+)$")
	return setmetatable({
		endpoint = endpoint,
		scheme = scheme,
		host = host,
		access_key = strip(access_key),
		secret_key = strip(secret_key),
	}, S3)
end

function S3:signed()
	return self.access_key ~= "" and self.secret_key ~= ""
end

local function error_code(status, body)
	local code = body and body:match("<Code>([^<]+)</Code>") or ""
	if code ~= "" then
		return code
	end
	if status == 404 then
		return "404"
	end
	if status == 403 then
		return "AccessDenied"
	end
	return tostring(status)
end

local function ca_file()
	local candidates = { "/etc/ssl/cert.pem", "/etc/ssl/certs/ca-certificates.crt" }
	for _, path in ipairs(candidates) do
		local file = io.open(path, "r")
		if file then
			file:close()
			return path
		end
	end
	return nil
end

local function http_request(url, method, body, headers)
	local http = require("socket.http")
	local https = require("ssl.https")
	local ltn12 = require("ltn12")
	headers = headers or {}
	if body ~= nil then
		headers["content-length"] = tostring(#body)
	end
	local chunks = {}
	local params = {
		url = url,
		method = method,
		headers = headers,
		sink = ltn12.sink.table(chunks),
		redirect = false,
	}
	if body ~= nil then
		params.source = ltn12.source.string(body)
	end
	local lib = http
	if url:sub(1, 8) == "https://" then
		local bundle = ca_file()
		if not bundle then
			return nil, "CA bundle not found. Install ca-certificates."
		end
		lib = https
		params.protocol = "any"
		params.options = "all"
		params.verify = "peer"
		params.cafile = bundle
	end
	lib.TIMEOUT = 120
	local ok, code, response_headers = lib.request(params)
	if not ok then
		return nil, tostring(code)
	end
	return {
		status = tonumber(code) or code,
		body = table.concat(chunks),
		headers = response_headers or {},
	}
end

local function resolve_redirect(current, location)
	if location:sub(1, 7) == "http://" or location:sub(1, 8) == "https://" then
		return location
	end
	local origin = current:match("^(https?://[^/]+)")
	if not origin then
		return nil
	end
	if location:sub(1, 1) == "/" then
		return origin .. location
	end
	local base = current:match("^(.*)/") or origin
	return base .. "/" .. location
end

-- requests.get follows redirects. A 302 body is not the PNG.
local function http_get(url)
	local current = url
	for _ = 1, 30 do
		local res, err = http_request(current, "GET", nil, nil)
		if not res then
			return nil, err
		end
		local status = res.status
		if status ~= 301 and status ~= 302 and status ~= 303 and status ~= 307 and status ~= 308 then
			return res
		end
		local headers = res.headers or {}
		local location = headers.location or headers.Location
		if type(location) ~= "string" or location == "" then
			return res
		end
		local next_url = resolve_redirect(current, location)
		if not next_url then
			return res
		end
		current = next_url
	end
	return nil, "Exceeded 30 redirects"
end

function S3:request(method, path, body, content_type)
	local headers = {}
	if self:signed() then
		local signed, sign_err = sign_headers(
			self.secret_key,
			self.access_key,
			self.host,
			method,
			path,
			body,
			content_type
		)
		if not signed then
			return nil, { kind = "client", code = "SignatureError", message = tostring(sign_err) }
		end
		headers = signed
	elseif content_type then
		headers["content-type"] = content_type
	end
	local res, err = http_request(self.endpoint .. path, method, body, headers)
	if not res then
		return nil, { kind = "connection", message = tostring(err) }
	end
	if res.status >= 200 and res.status < 300 then
		return true
	end
	local code = error_code(res.status, res.body)
	return nil, {
		kind = "client",
		code = code,
		status = res.status,
		message = "HTTP " .. tostring(res.status) .. " " .. code,
	}
end

function S3:ensure_bucket(bucket)
	local ok, err = self:request("HEAD", "/" .. bucket, nil, nil)
	if ok then
		return true
	end
	if err.kind ~= "client" then
		return nil, err
	end
	if err.code == "AccessDenied" then
		return true
	end
	local created, create_err = self:request("PUT", "/" .. bucket, "", nil)
	if created then
		return true
	end
	if create_err.kind ~= "client" then
		return nil, create_err
	end
	if create_err.code == "AccessDenied" then
		local message
		if err.code == "404" or err.code == "NoSuchBucket" or err.code == "NotFound" then
			message = 'Bucket "' .. bucket .. '" does not exist and current credentials are bucket-scoped. '
				.. "Grant temporary global Admin to bootstrap, run seed once, then scope down. "
				.. "Example: s3.configure -user=<user> -access_key=<key> -secret_key=<secret> "
				.. "-actions=Read,Write,List,Tagging,Admin -apply"
		else
			message = 'Access denied creating bucket "' .. bucket .. '". '
				.. "Use credentials with Admin permission, or pre-create the bucket "
				.. "and grant Write permission to the configured key."
		end
		return nil, { kind = "command", message = message }
	end
	if create_err.code == "BucketAlreadyExists" or create_err.code == "BucketAlreadyOwnedByYou" then
		return true
	end
	return nil, create_err
end

local function mirror_to_seaweed(settings)
	local bucket = settings.card_bucket
	local primary = rstrip_slash(endpoint_url(settings.s3_endpoint))
	local client = nil
	local last_err = nil
	for _, endpoint in ipairs(candidate_endpoints(primary)) do
		local candidate = S3.new(endpoint, settings.access_key, settings.secret_key)
		local ok, err = candidate:ensure_bucket(bucket)
		if ok then
			client = candidate
			if endpoint ~= primary then
				out("SeaweedFS fallback endpoint in use: " .. endpoint)
			end
			break
		end
		if err.kind == "command" then
			die(err.message)
		end
		if err.kind == "connection" then
			last_err = err.message
		else
			if err.code == "BucketAlreadyExists" or err.code == "BucketAlreadyOwnedByYou" then
				client = candidate
				break
			end
			last_err = err.message
			break
		end
	end
	if not client then
		die(
			"Could not connect to SeaweedFS S3 endpoint. "
			.. "Configured SEAWEED_S3_ENDPOINT=" .. py_repr(settings.s3_endpoint) .. ". "
			.. "When running inside docker-compose, set SEAWEED_S3_ENDPOINT=seaweedfs-s3:8333. "
			.. "Last error: " .. tostring(last_err)
		)
	end

	for _, item in ipairs(MIRROR_FILES) do
		local slug, filename = item[1], item[2]
		local src = join_url(UPSTREAM, slug, filename)
		local key = slug .. "/" .. filename
		out("Downloading " .. src .. " …")
		local res, err = http_get(src)
		if not res then
			die("Failed to download " .. src .. ": " .. tostring(err))
		end
		if type(res.status) ~= "number" or res.status < 200 or res.status >= 300 then
			die("Failed to download " .. src .. ": HTTP " .. tostring(res.status))
		end
		local uploaded, upload_err = client:request("PUT", "/" .. bucket .. "/" .. key, res.body, "image/png")
		if not uploaded then
			die("Failed to upload s3://" .. bucket .. "/" .. key .. ": " .. upload_err.message)
		end
		out(" OK → s3://" .. bucket .. "/" .. key)
	end

	return public_base_url(settings) .. "/" .. bucket
end

local function default_cards(base_url)
	local created = "2024-03-02"
	return {
		{
			id = 1,
			fields = {
				name = "Caveman",
				type = "char",
				life = 100,
				speed = "1.00",
				attack_range = "40.00",
				cooldown = "6.00",
				attack_speed = "1.00",
				damage = "100.00",
				frame_width = 60,
				frame_height = 60,
				created_at = created,
				updated_at = nil,
				img_card = join_url(base_url, "caveman", "card.png"),
				img_preview = nil,
				img_attack = join_url(base_url, "caveman", "attack.png"),
				img_death = join_url(base_url, "caveman", "death.png"),
				img_walk = join_url(base_url, "caveman", "walk.png"),
			},
		},
		{
			id = 2,
			fields = {
				name = "Dino",
				type = "char",
				life = 300,
				speed = "0.80",
				attack_range = "60.00",
				cooldown = "10.00",
				attack_speed = "0.83",
				damage = "200.00",
				frame_width = 90,
				frame_height = 90,
				created_at = created,
				updated_at = nil,
				img_card = join_url(base_url, "dino", "card.png"),
				img_preview = nil,
				img_attack = join_url(base_url, "dino", "attack.png"),
				img_death = join_url(base_url, "dino", "death.png"),
				img_walk = join_url(base_url, "dino", "walk.png"),
			},
		},
		{
			id = 3,
			fields = {
				name = "Thunder",
				type = "spell",
				life = nil,
				speed = "1.20",
				attack_range = "50.00",
				cooldown = "5.00",
				attack_speed = nil,
				damage = "70.00",
				frame_width = 64,
				frame_height = 64,
				created_at = created,
				updated_at = nil,
				img_card = join_url(base_url, "thunder", "card.png"),
				img_preview = nil,
				img_attack = join_url(base_url, "thunder", "attack.png"),
				img_death = nil,
				img_walk = nil,
			},
		},
	}
end

local function sql_list(pg, fields)
	local parts = {}
	for index, name in ipairs(COLUMNS) do
		parts[index] = Postgres.literal(pg, fields[name])
	end
	return table.concat(parts, ", ")
end

local function upsert_cards(pg, rows)
	local began, begin_err = Postgres.query(pg, "BEGIN")
	if not began then
		die("Could not begin card seed: " .. tostring(begin_err))
	end
	for _, row in ipairs(rows) do
		local found, find_err = Postgres.query(
			pg,
			"SELECT 1 AS ok FROM card WHERE id = " .. Postgres.literal(pg, row.id)
		)
		if not found then
			Postgres.query(pg, "ROLLBACK")
			die(tostring(find_err))
		end
		local statement
		if found[1] then
			local assigns = {}
			for index, name in ipairs(COLUMNS) do
				assigns[index] = '"' .. name .. '" = ' .. Postgres.literal(pg, row.fields[name])
			end
			statement = "UPDATE card SET " .. table.concat(assigns, ", ")
				.. " WHERE id = " .. Postgres.literal(pg, row.id)
		else
			local quoted = {}
			for index, name in ipairs(COLUMNS) do
				quoted[index] = '"' .. name .. '"'
			end
			statement = "INSERT INTO card (id, " .. table.concat(quoted, ", ") .. ") VALUES ("
				.. Postgres.literal(pg, row.id) .. ", " .. sql_list(pg, row.fields) .. ")"
		end
		local wrote, write_err = Postgres.query(pg, statement)
		if not wrote then
			Postgres.query(pg, "ROLLBACK")
			die(tostring(write_err))
		end
		local action = found[1] and "Updated" or "Created"
		out(action .. " card " .. tostring(row.id) .. " (" .. row.fields.name .. ")")
	end
	local committed, commit_err = Postgres.query(pg, "COMMIT")
	if not committed then
		die("Could not commit card seed: " .. tostring(commit_err))
	end
end

local function catalog_exists(pg)
	local rows, err = Postgres.query(pg, "SELECT 1 AS ok FROM card LIMIT 1")
	if not rows then
		die(tostring(err))
	end
	return rows[1] ~= nil
end

local function main()
	local force, base_url_opt = parse_args(arg or {})
	local database = Postgres.env("POSTGRES_DB", "wildleague")
	local pg, conn_err = Postgres.connect(database)
	if not pg then
		die(string.format('Could not connect to PostgreSQL database "%s": %s', database, conn_err))
	end

	if catalog_exists(pg) and not force then
		out(
			"Card catalog already exists; skipped (brand-new seed only). "
			.. "Use --force to re-apply defaults from remote URLs (no upload)."
		)
		return
	end

	local db_base
	if not catalog_exists(pg) then
		db_base = mirror_to_seaweed(seaweed_settings())
		out("Storing card URLs under: " .. db_base .. "/")
	else
		db_base = base_url_opt or Postgres.env("CARD_ASSET_BASE_URL", UPSTREAM)
	end

	upsert_cards(pg, default_cards(db_base))
	out("Done. Image URL prefix: " .. db_base)
end

main()
