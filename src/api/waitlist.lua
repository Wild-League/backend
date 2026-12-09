local lapis = require("lapis")
local respond_to = require("lapis.application").respond_to
local prefix_route = require("src.prefix_routes")
local Access = require("src.services.access")
local DeckRequest = require("src.services.deck_request")
local Drf = require("src.services.drf_fields")
local Http = require("src.services.http")
local WaitlistRequest = require("src.services.waitlist_request")
local WaitlistService = require("src.services.waitlist_service")
local WaitlistSerializer = require("src.serializers.waitlist_serializer")

local waitlist = lapis.Application:extend("waitlist")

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

local function parse_body()
	return DeckRequest.json_value(read_body())
end

-- permission_classes is empty, so every method is anonymous.
-- JWT still runs, and a bad Bearer token is 401, same as Django.
local function open()
	local _, err = Access.authenticate()
	if err then
		return nil, err
	end
	return true
end

local function object_body()
	local data, parse_err = parse_body()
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
	local ok, row = pcall(WaitlistService.find, id)
	if not ok then
		return nil, Http.server_error("waitlist: " .. tostring(row))
	end
	if not row then
		return nil, Http.not_found()
	end
	return row
end

local function list()
	local allowed, err = open()
	if not allowed then
		return err
	end
	local ok, rows = pcall(WaitlistService.list)
	if not ok then
		return Http.server_error("waitlist list: " .. tostring(rows))
	end
	return { status = 200, json = WaitlistSerializer.list(rows) }
end

local function create()
	local allowed, err = open()
	if not allowed then
		return err
	end
	local object, body_err = object_body()
	if body_err then
		return body_err
	end
	local email, errors, _, email_err = WaitlistRequest.email(object, false)
	if email_err then
		return Http.server_error("waitlist email: " .. tostring(email_err))
	end
	if errors then
		return Http.json(400, errors)
	end
	local ok, id, create_err = pcall(WaitlistService.create, email)
	if not ok then
		return Http.server_error("waitlist create: " .. tostring(id))
	end
	if not id then
		return Http.server_error("waitlist create: " .. tostring(create_err))
	end
	return Http.empty(201)
end

local function retrieve(self)
	local allowed, err = open()
	if not allowed then
		return err
	end
	local row, load_err = load(self)
	if load_err then
		return load_err
	end
	return { status = 200, json = WaitlistSerializer.one(row) }
end

local function save(self, partial)
	local allowed, err = open()
	if not allowed then
		return err
	end
	local row, load_err = load(self)
	if load_err then
		return load_err
	end
	local object, body_err = object_body()
	if body_err then
		return body_err
	end
	local email, errors, skipped, email_err = WaitlistRequest.email(object, partial)
	if email_err then
		return Http.server_error("waitlist email: " .. tostring(email_err))
	end
	if errors then
		return Http.json(400, errors)
	end
	if not skipped then
		local ok, updated, update_err = pcall(WaitlistService.update, tonumber(row.id), email)
		if not ok then
			return Http.server_error("waitlist update: " .. tostring(updated))
		end
		if update_err then
			return Http.server_error("waitlist update: " .. tostring(update_err))
		end
		if not updated then
			return Http.not_found()
		end
	end
	return { status = 200, json = WaitlistSerializer.one(row) }
end

local function replace(self)
	return save(self, false)
end

local function patch(self)
	return save(self, true)
end

local function destroy(self)
	local allowed, err = open()
	if not allowed then
		return err
	end
	local row, load_err = load(self)
	if load_err then
		return load_err
	end
	local ok, removed = pcall(WaitlistService.delete, tonumber(row.id))
	if not ok then
		return Http.server_error("waitlist delete: " .. tostring(removed))
	end
	if not removed then
		return Http.not_found()
	end
	return Http.empty(204)
end

local function method_not_allowed(self)
	return Http.method_not_allowed(self)
end

waitlist:match(prefix_route:add("api", "/waitlist/", respond_to({
	GET = list,
	POST = create,
	HEAD = list,
	on_invalid_method = method_not_allowed,
})))
waitlist:match(prefix_route:add("api", "/waitlist/:id/", respond_to({
	GET = retrieve,
	PUT = replace,
	PATCH = patch,
	DELETE = destroy,
	HEAD = retrieve,
	on_invalid_method = method_not_allowed,
})))

return waitlist
