local lapis = require("lapis")
local respond_to = require("lapis.application").respond_to
local Http = require("src.services.http")
local InboxService = require("src.services.inbox_service")

local inbox = lapis.Application:extend("inbox")

local function read_body()
	ngx.req.read_body()
	local body = ngx.req.get_body_data()
	if body then
		return body
	end
	local path = ngx.req.get_body_file()
	if not path then
		return ""
	end
	local file = io.open(path, "rb")
	if not file then
		return ""
	end
	body = file:read("*a")
	file:close()
	return body or ""
end

local function receive(self)
	local ok, response = pcall(InboxService.receive, self.params.username, read_body())
	if not ok then
		return Http.server_error("inbox: " .. tostring(response))
	end
	return response
end

local function method_not_allowed()
	return {
		status = 405,
		headers = { Allow = "POST" },
		layout = false,
		content_type = "text/html; charset=utf-8",
		"",
	}
end

-- Off the /v1 prefix, matching src/urls.py. Django's view implements POST only.
inbox:match("/users/:username/inbox/", respond_to({
	POST = receive,
	HEAD = method_not_allowed,
	on_invalid_method = method_not_allowed,
}))

return inbox
