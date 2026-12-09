local lapis = require("lapis")
local prefix_route = require("src.prefix_routes")
local Access = require("src.services.access")
local DeckService = require("src.services.deck_service")
local DeckSerializer = require("src.serializers.deck_serializer")
local Http = require("src.services.http")

local deck = lapis.Application:extend("deck")

local function deck_id(value)
	if type(value) ~= "string" or not value:match("^%d+$") or #value > 15 then
		return nil
	end
	local id = tonumber(value)
	if not id or id < 1 or id % 1 ~= 0 then
		return nil
	end
	return id
end

local function with_cards(row)
	local ok, cards = pcall(DeckService.cards_for, row.id)
	if not ok then
		return Http.server_error("deck cards: " .. tostring(cards))
	end
	return { status = 200, json = DeckSerializer.detail(row, cards) }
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
	local id = deck_id(self.params.id)
	if not id then
		return Http.empty(404)
	end
	local ok, found = pcall(DeckService.find, id)
	if not ok then
		return Http.server_error("deck: " .. tostring(found))
	end
	if not found then
		return Http.empty(404)
	end
	if account and tonumber(found.user_id) ~= tonumber(account.id) then
		return Http.empty(403)
	end
	return with_cards(found)
end

-- Fixed path before /:id, or "current" is captured as an id.
deck:get(prefix_route:add("api", "/decks/current/", current))
deck:get(prefix_route:add("api", "/decks/:id/", retrieve))
deck:get(prefix_route:add("api", "/decks/", list))

return deck
