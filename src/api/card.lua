local lapis = require("lapis")
local prefix_route = require("src.prefix_routes")
local Access = require("src.services.access")
local CardService = require("src.services.card_service")
local CardSerializer = require("src.serializers.card_serializer")
local Http = require("src.services.http")

local card = lapis.Application:extend("card")

local function list(self)
	local _, err = Access.authenticate()
	if err then
		return err
	end
	local limit, name, query_err = CardService.parse_list_query(self.params)
	if query_err then
		return Http.server_error("cards query: " .. query_err)
	end
	local ok, rows = pcall(CardService.list, limit, name)
	if not ok then
		return Http.server_error("cards list: " .. tostring(rows))
	end
	return { status = 200, json = CardSerializer.list(rows) }
end

card:get(prefix_route:add("api", "/cards/", list))

return card
