local Delivery = require("src.services.federation_delivery_service")

local Follow = {}

local function key_id(actor)
	return actor.long_url .. "#main-key"
end

function Follow.activity(actor, target, id)
	return {
		["@context"] = "https://www.w3.org/ns/activitystreams",
		id = id,
		type = "Follow",
		actor = actor.long_url,
		object = target.long_url,
	}
end

function Follow.delivery(actor, target, id)
	return {
		inbox_url = target.inbox_url,
		activity = Follow.activity(actor, target, id),
		key_id = key_id(actor),
		private_key_pem = actor.private_key,
	}
end

function Follow.send(actor, target, id)
	Delivery.schedule(Follow.delivery(actor, target, id))
end

function Follow.fire(actor, target, id)
	pcall(Follow.send, actor, target, id)
end

return Follow
