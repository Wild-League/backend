local lapis = require("lapis")
local auth = require("src.api.auth")
local user = require("src.api.user")
local card = require("src.api.card")
local deck = require("src.api.deck")
local waitlist = require("src.api.waitlist")
local inbox = require("src.api.inbox")
local nodeinfo = require("src.api.nodeinfo")
local admin_site = require("src.api.admin_site")

local api = lapis.Application:extend("api")

api:include(auth)
api:include(user)
api:include(card)
api:include(deck)
api:include(waitlist)
api:include(inbox)
api:include(nodeinfo)
api:include(admin_site)

return api
