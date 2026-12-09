local lapis = require("lapis")
local respond_to = require("lapis.application").respond_to
local Http = require("src.services.http")
local NodeInfoService = require("src.services.nodeinfo_service")
local NodeInfoSerializer = require("src.serializers.nodeinfo_serializer")

local nodeinfo = lapis.Application:extend("nodeinfo")

local function method_not_allowed(self)
	local method = self.req.method or "GET"
	return {
		status = 405,
		json = { detail = 'Method "' .. method .. '" not allowed.' },
	}
end

local function document()
	local ok, counts = pcall(NodeInfoService.user_counts)
	if not ok then
		return Http.server_error("nodeinfo: " .. tostring(counts))
	end
	return {
		status = 200,
		content_type = NodeInfoSerializer.CONTENT_TYPE_2_1,
		json = NodeInfoSerializer.document(counts),
	}
end

-- Off the /v1 prefix, matching src/urls.py. GET only, like the APIView.
nodeinfo:match("/nodeinfo/2.1", respond_to({
	GET = document,
	HEAD = method_not_allowed,
	on_invalid_method = method_not_allowed,
}))

return nodeinfo
