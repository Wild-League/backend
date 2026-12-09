local lapis = require("lapis")
local prefix_route = require("src.prefix_routes")
local Access = require("src.services.access")
local DeckRequest = require("src.services.deck_request")
local DeckService = require("src.services.deck_service")
local DeckSerializer = require("src.serializers.deck_serializer")
local Http = require("src.services.http")

local deck = lapis.Application:extend("deck")

local INT4_MAX = 2147483647

local function deck_id(value)
	if type(value) ~= "string" or not value:match("^%d+$") or #value > 15 then
		return nil
	end
	local id = tonumber(value)
	if not id or id < 1 or id > INT4_MAX or id % 1 ~= 0 then
		return nil
	end
	return id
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

local function parse_body()
	return DeckRequest.json_value(read_body())
end

local function with_cards(row)
	local ok, cards = pcall(DeckService.cards_for, row.id)
	if not ok then
		return Http.server_error("deck cards: " .. tostring(cards))
	end
	return { status = 200, json = DeckSerializer.detail(row, cards) }
end

local function load_deck(self)
	local id = deck_id(self.params.id)
	if not id then
		return nil, Http.empty(404)
	end
	local ok, found = pcall(DeckService.find, id)
	if not ok then
		return nil, Http.server_error("deck: " .. tostring(found))
	end
	if not found then
		return nil, Http.empty(404)
	end
	return found
end

local function owner_error(account, found)
	if tonumber(found.user_id) ~= tonumber(account.id) then
		return Http.empty(403)
	end
	return nil
end

local function list()
	local account, err = Access.require_user()
	if err then
		return err
	end
	local ok, rows = pcall(DeckService.list_for_user, account.id)
	if not ok then
		return Http.server_error("deck list: " .. tostring(rows))
	end
	return { status = 200, json = DeckSerializer.summaries(rows) }
end

local function current()
	local account, err = Access.require_user()
	if err then
		return err
	end
	local ok, found = pcall(DeckService.find_selected, account.id)
	if not ok then
		return Http.server_error("deck current: " .. tostring(found))
	end
	if not found then
		return Http.empty(404)
	end
	return with_cards(found)
end

local function retrieve(self)
	local account, err = Access.authenticate()
	if err then
		return err
	end
	local found, load_err = load_deck(self)
	if load_err then
		return load_err
	end
	if account and tonumber(found.user_id) ~= tonumber(account.id) then
		return Http.empty(403)
	end
	return with_cards(found)
end

local function create()
	local account, err = Access.require_user()
	if err then
		return err
	end
	local counted, count = pcall(DeckService.count_for_user, account.id)
	if not counted then
		return Http.server_error("deck count: " .. tostring(count))
	end
	if DeckService.reached_limit(count) then
		return Http.json(400, { detail = DeckService.limit_detail() })
	end
	local data, parse_err = parse_body()
	if parse_err then
		return parse_err
	end
	local object, object_errors = DeckRequest.as_object(data)
	if object_errors then
		return Http.json(400, object_errors)
	end
	local name, field_errors = DeckRequest.name(object, false)
	if field_errors then
		return Http.json(400, field_errors)
	end
	local ok, row = pcall(DeckService.create, account.id, name)
	if not ok then
		return Http.server_error("deck create: " .. tostring(row))
	end
	return { status = 201, json = DeckSerializer.summary(row) }
end

local function update(self, partial)
	local account, err = Access.require_user()
	if err then
		return err
	end
	local found, load_err = load_deck(self)
	if load_err then
		return load_err
	end
	local forbidden = owner_error(account, found)
	if forbidden then
		return forbidden
	end
	local data, parse_err = parse_body()
	if parse_err then
		return parse_err
	end
	local object, object_errors = DeckRequest.as_object(data)
	if object_errors then
		return Http.json(400, object_errors)
	end
	local name, field_errors = DeckRequest.name(object, partial)
	if field_errors then
		return Http.json(400, field_errors)
	end
	local ok, row = pcall(DeckService.rename, found.id, name)
	if not ok then
		return Http.server_error("deck rename: " .. tostring(row))
	end
	if not row then
		return Http.empty(404)
	end
	return { status = 200, json = DeckSerializer.summary(row) }
end

local function rename(self)
	return update(self, true)
end

local function replace(self)
	return update(self, false)
end

local function destroy(self)
	local account, err = Access.require_user()
	if err then
		return err
	end
	local found, load_err = load_deck(self)
	if load_err then
		return load_err
	end
	local forbidden = owner_error(account, found)
	if forbidden then
		return forbidden
	end
	local ok, delete_err = pcall(DeckService.delete, found.id)
	if not ok then
		return Http.server_error("deck delete: " .. tostring(delete_err))
	end
	return Http.empty(204)
end

local function select(self)
	local account, err = Access.require_user()
	if err then
		return err
	end
	local data, parse_err = parse_body()
	if parse_err then
		return parse_err
	end
	local object, object_errors = DeckRequest.as_object(data)
	if object_errors then
		return Http.json(400, object_errors)
	end
	local id, field_errors = DeckRequest.select_id(object)
	if field_errors then
		return Http.json(400, field_errors)
	end
	local ok, row = pcall(DeckService.select, account.id, id)
	if not ok then
		return Http.server_error("deck select: " .. tostring(row))
	end
	if not row then
		return Http.empty(404)
	end
	return with_cards(row)
end

local function set_cards(self)
	local account, err = Access.require_user()
	if err then
		return err
	end
	local found, load_err = load_deck(self)
	if load_err then
		return load_err
	end
	local forbidden = owner_error(account, found)
	if forbidden then
		return forbidden
	end
	local data, parse_err = parse_body()
	if parse_err then
		return parse_err
	end
	local object, object_errors = DeckRequest.as_object(data)
	if object_errors then
		return Http.json(400, object_errors)
	end
	local card_ids, field_errors = DeckRequest.card_ids(object)
	if field_errors then
		return Http.json(400, field_errors)
	end
	local looked, missing = pcall(DeckService.missing_card_ids, card_ids)
	if not looked then
		return Http.server_error("deck cards lookup: " .. tostring(missing))
	end
	if #missing > 0 then
		return Http.json(400, { detail = DeckRequest.unknown_detail(missing) })
	end
	local ok, saved = pcall(DeckService.set_cards, found.id, card_ids)
	if not ok then
		return Http.server_error("deck set cards: " .. tostring(saved))
	end
	return with_cards(found)
end

local function add_verb(method, path, handler)
	local target = deck
	if deck == deck.__class then
		target = deck.__base
	end
	local add_route_verb = require("lapis.application.route_group").add_route_verb
	local respond_to = require("lapis.application").respond_to
	add_route_verb(target, respond_to, method, nil, path, handler)
	target.router = nil
end

local detail_path = prefix_route:add("api", "/decks/:id/")

-- Fixed paths before /:id, or "current" and "select" are captured as ids.
deck:post(prefix_route:add("api", "/decks/select/", select))
deck:post(prefix_route:add("api", "/decks/:id/set_cards/", set_cards))
deck:get(prefix_route:add("api", "/decks/current/", current))
deck:get(detail_path, retrieve)
add_verb("PATCH", detail_path, rename)
deck:put(detail_path, replace)
deck:delete(detail_path, destroy)
deck:post(prefix_route:add("api", "/decks/", create))
deck:get(prefix_route:add("api", "/decks/", list))

return deck
