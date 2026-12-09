local lapis = require("lapis")
local respond_to = require("lapis.application").respond_to
local prefix_route = require("src.prefix_routes")
local Access = require("src.services.access")
local CardRequest = require("src.services.card_request")
local CardService = require("src.services.card_service")
local CardSerializer = require("src.serializers.card_serializer")
local DeckRequest = require("src.services.deck_request")
local Drf = require("src.services.drf_fields")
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

local function object_body()
	local data, parse_err = DeckRequest.json_value(read_body())
	if parse_err then
		return nil, parse_err
	end
	local object, object_errors = DeckRequest.as_object(data)
	if object_errors then
		return nil, Http.json(400, object_errors)
	end
	return object
end

local function load(self)
	local id = Drf.path_id(self.params.id)
	if not id then
		return nil, Http.not_found()
	end
	local ok, row = pcall(CardService.find, id)
	if not ok then
		return nil, Http.server_error("card: " .. tostring(row))
	end
	if not row then
		return nil, Http.not_found()
	end
	return row
end

local function retrieve(self)
	local _, err = Access.authenticate()
	if err then
		return err
	end
	local row, load_err = load(self)
	if load_err then
		return load_err
	end
	return { status = 200, json = CardSerializer.one(row) }
end

local function create()
	local _, err = Access.require_user()
	if err then
		return err
	end
	local object, body_err = object_body()
	if body_err then
		return body_err
	end
	local fields, field_errors = CardRequest.fields(object, false)
	if field_errors then
		return Http.json(400, field_errors)
	end
	local ok, row, create_err = pcall(CardService.create, fields)
	if not ok then
		return Http.server_error("card create: " .. tostring(row))
	end
	if not row then
		return Http.server_error("card create: " .. tostring(create_err))
	end
	return { status = 201, json = CardSerializer.one(row) }
end

local function save(self, partial)
	local _, err = Access.require_user()
	if err then
		return err
	end
	local current, load_err = load(self)
	if load_err then
		return load_err
	end
	local object, body_err = object_body()
	if body_err then
		return body_err
	end
	local fields, field_errors = CardRequest.fields(object, partial)
	if field_errors then
		return Http.json(400, field_errors)
	end
	local ok, row = pcall(CardService.apply, tonumber(current.id), fields)
	if not ok then
		return Http.server_error("card update: " .. tostring(row))
	end
	if not row then
		return Http.not_found()
	end
	return { status = 200, json = CardSerializer.one(row) }
end

local function replace(self)
	return save(self, false)
end

local function patch(self)
	return save(self, true)
end

local function destroy(self)
	local _, err = Access.require_user()
	if err then
		return err
	end
	local current, load_err = load(self)
	if load_err then
		return load_err
	end
	local removed, delete_err = CardService.delete(tonumber(current.id))
	if delete_err then
		return Http.server_error("card delete: " .. delete_err)
	end
	if not removed then
		return Http.not_found()
	end
	return Http.empty(204)
end

local function method_not_allowed(self)
	return Http.method_not_allowed(self)
end

-- CardSerializer omits created_at. The column is NOT NULL, so create sets it.
card:match(prefix_route:add("api", "/cards/", respond_to({
	GET = list,
	POST = create,
	HEAD = list,
	on_invalid_method = method_not_allowed,
})))
card:match(prefix_route:add("api", "/cards/:id/", respond_to({
	GET = retrieve,
	PUT = replace,
	PATCH = patch,
	DELETE = destroy,
	HEAD = retrieve,
	on_invalid_method = method_not_allowed,
})))

return card
