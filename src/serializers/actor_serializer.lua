local values = require("src.serializers.json_value")

local ActorSerializer = {}

function ActorSerializer.person(row)
	if type(row.url) ~= "string" or row.url == "" then
		return nil, "actor url"
	end
	local id = row.url .. "/json"
	return {
		["@context"] = "https://www.w3.org/ns/activitystreams",
		id = id,
		type = "Person",
		preferredUsername = values.text(row.username),
		inbox = values.text(row.inbox_url),
		outbox = values.text(row.outbox_url),
		url = row.url,
		publicKey = {
			id = id .. "#main-key",
			owner = row.url,
			publicKeyPem = values.text(row.public_key),
		},
	}
end

return ActorSerializer
