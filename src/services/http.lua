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

function Http.not_found()
	return Http.json(404, { detail = "Not found." })
end

function Http.method_not_allowed(self)
	local method = self and self.req and self.req.method or "GET"
	if type(method) ~= "string" or not method:match("^[A-Z]+$") then
		method = "UNKNOWN"
	end
	return Http.json(405, { detail = 'Method "' .. method .. '" not allowed.' })
end

return Http
