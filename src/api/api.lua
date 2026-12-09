local lapis = require("lapis")
local auth = require("src.api.auth")
local user = require("src.api.user")
local card = require("src.api.card")
local deck = require("src.api.deck")
local inbox = require("src.api.inbox")
local nodeinfo = require("src.api.nodeinfo")

local api = lapis.Application:extend("api")

api:include(auth)
api:include(user)
api:include(card)
api:include(deck)
api:include(inbox)
api:include(nodeinfo)

return api
