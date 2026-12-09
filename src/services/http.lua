local Http = {}

function Http.json(status, payload)
	return { status = status, json = payload }
end

function Http.empty(status)
	return {
		status = status,
		layout = false,
		content_type = "application/json",
		"",
	}
end

function Http.server_error(message)
	ngx.log(ngx.ERR, message)
	return { status = 500, json = { detail = "Internal server error" } }
end

return Http
