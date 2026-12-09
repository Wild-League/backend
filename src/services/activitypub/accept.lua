local cjson = require("cjson")
local Delivery = require("src.services.federation_delivery_service")

local Accept = {}

local function text_or_null(value)
	if type(value) == "string" then
		return value
	end
	return cjson.null
end

-- The nested Follow uses the accepter's long_url, matching the Django payload.
function Accept.activity(actor, target, friend_request_id, object_id)
	return {
		["@context"] = "https://www.w3.org/ns/activitystreams",
		id = actor.long_url .. "#accepts/follows/" .. tostring(friend_request_id),
		type = "Accept",
		actor = actor.long_url,
		object = {
			id = text_or_null(object_id),
			type = "Follow",
			actor = actor.long_url,
			object = target.long_url,
		},
	}
end

function Accept.delivery(actor, target, friend_request_id, object_id)
	return {
		inbox_url = target.inbox_url,
		activity = Accept.activity(actor, target, friend_request_id, object_id),
		key_id = actor.long_url .. "#main-key",
		private_key_pem = actor.private_key,
	}
end

function Accept.send(actor, target, friend_request_id, object_id)
	Delivery.schedule(Accept.delivery(actor, target, friend_request_id, object_id))
end

function Accept.fire(actor, target, friend_request_id, object_id)
	pcall(Accept.send, actor, target, friend_request_id, object_id)
end

return Accept
