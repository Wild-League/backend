local lapis = require("lapis")
local respond_to = require("lapis.application").respond_to
local NodeInfoSerializer = require("src.serializers.nodeinfo_serializer")

local well_known = lapis.Application:extend("well_known")

local function method_not_allowed(self)
	local method = self.req.method or "GET"
	return {
		status = 405,
		json = { detail = 'Method "' .. method .. '" not allowed.' },
	}
end

-- Django's build_absolute_uri(reverse('nodeinfo-2-1')): the connection
-- scheme and the Host header, path /nodeinfo/2.1.
local function discovery(self)
	return {
		status = 200,
		content_type = NodeInfoSerializer.CONTENT_TYPE_DISCOVERY,
		json = NodeInfoSerializer.discovery(self:build_url("/nodeinfo/2.1")),
	}
end

-- Off the /v1 prefix, matching src/urls.py.
well_known:match("/.well-known/nodeinfo", respond_to({
	GET = discovery,
	HEAD = method_not_allowed,
	on_invalid_method = method_not_allowed,
}))

return well_known
