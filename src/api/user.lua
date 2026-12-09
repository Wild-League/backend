local lapis = require("lapis")
local prefix_route = require("src.prefix_routes")
local Access = require("src.services.access")
local UserSerializer = require("src.serializers.user_serializer")

local user = lapis.Application:extend("user")

local function me()
	local account, err = Access.require_user()
	if err then
		return err
	end
	return { status = 200, json = UserSerializer.me(account) }
end

-- Fixed path. A later /:username route must be registered after this one.
user:get(prefix_route:add("api", "/users/me/", me))

return user
