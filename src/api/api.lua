local lapis = require("lapis")
local auth = require("src.api.auth")

local api = lapis.Application:extend("api")

api:include(auth)

return api
