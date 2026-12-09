local cjson = require("cjson")
local Delivery = require("src.services.federation_delivery_service")

local Reject = {}

local function text_or_null(value)
	if type(value) == "string" then
		return value
	end
	return cjson.null
end

-- The nested Follow uses the rejector's long_url, matching the Django payload.
function Reject.activity(actor, target, friend_request_id, object_id)
	return {
		["@context"] = "https://www.w3.org/ns/activitystreams",
		id = actor.long_url .. "#rejects/follows/" .. tostring(friend_request_id),
		type = "Reject",
		actor = actor.long_url,
		object = {
			id = text_or_null(object_id),
			type = "Follow",
			actor = actor.long_url,
			object = target.long_url,
		},
	}
end

function Reject.delivery(actor, target, friend_request_id, object_id)
	return {
		inbox_url = target.inbox_url,
		activity = Reject.activity(actor, target, friend_request_id, object_id),
		key_id = actor.long_url .. "#main-key",
		private_key_pem = actor.private_key,
	}
end

function Reject.send(actor, target, friend_request_id, object_id)
	Delivery.schedule(Reject.delivery(actor, target, friend_request_id, object_id))
end

function Reject.fire(actor, target, friend_request_id, object_id)
	pcall(Reject.send, actor, target, friend_request_id, object_id)
end

return Reject
