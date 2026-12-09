local cjson = require("cjson")
local HttpSignatureService = require("src.services.http_signature_service")

local FederationDeliveryService = {}

local function parse_inbox_url(inbox_url)
	local protocol, host, path = inbox_url:match("^(https?)://([^/]+)(/.*)$")
	if not protocol or not host or not path then
		return nil, "invalid inbox url"
	end

	if protocol ~= "https" then
		return nil, "only https inbox endpoints are supported"
	end

	return {
		protocol = protocol,
		host = host,
		path = path
	}
end

local function post_json_https(host, path, headers, body)
	local ltn12 = require("ltn12")
	local https = require("ssl.https")
	local response_body = {}

	local ok, status_code, response_headers, status_line = https.request({
		url = "https://" .. host .. path,
		method = "POST",
		headers = headers,
		source = ltn12.source.string(body),
		sink = ltn12.sink.table(response_body),
		protocol = "tlsv1_2"
	})

	return ok, status_code, response_headers, status_line, table.concat(response_body)
end

function FederationDeliveryService.deliver_activity(params)
	local parsed, parse_err = parse_inbox_url(params.inbox_url)
	if not parsed then
		return nil, parse_err
	end

	-- Django json.dumps leaves "/" intact. The digest covers those bytes.
	cjson.encode_escape_forward_slash(false)
	local body = cjson.encode(params.activity)
	local digest_header = HttpSignatureService.digest_header(body)
	local date_header = HttpSignatureService.rfc1123_date()

	local signature_headers, sign_err = HttpSignatureService.signature_headers({
		method = "POST",
		path_with_query = parsed.path,
		host = parsed.host,
		date = date_header,
		digest = digest_header,
		key_id = params.key_id,
		private_key_pem = params.private_key_pem
	})
	if not signature_headers then
		return nil, sign_err
	end

	local headers = {
		["Host"] = parsed.host,
		["Date"] = signature_headers.Date,
		["Digest"] = signature_headers.Digest,
		["Signature"] = signature_headers.Signature,
		["Content-Type"] = "application/activity+json",
		["Accept"] = "application/activity+json",
		["Content-Length"] = tostring(#body)
	}

	local ok, status_code, response_headers, status_line, response_body = post_json_https(
		parsed.host,
		parsed.path,
		headers,
		body
	)

	local numeric_status = tonumber(status_code)
	local success = ok and numeric_status and numeric_status >= 200 and numeric_status < 300

	return {
		ok = success and true or false,
		status = numeric_status,
		status_line = status_line,
		response_headers = response_headers,
		response_body = response_body,
		request_headers = headers,
		request_body = body
	}
end

-- The friend action has already chosen its HTTP status. A dead inbox stays off that response.
function FederationDeliveryService.schedule(params)
	local ok, err = ngx.timer.at(0, function(premature)
		if premature then
			return
		end
		pcall(FederationDeliveryService.deliver_activity, params)
	end)
	if not ok then
		ngx.log(ngx.ERR, "activity delivery: ", tostring(err))
	end
end

return FederationDeliveryService
