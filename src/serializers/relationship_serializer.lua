local values = require("src.serializers.json_value")

local RelationshipSerializer = {}

function RelationshipSerializer.one(row)
	return {
		id = values.int(row.id),
		user_id_requester = values.int(row.user_id_requester),
		user_id_related = values.int(row.user_id_related),
		relationship_type = values.text(row.relationship_type),
		activity_id = values.text(row.activity_id),
		requester_username = values.text(row.requester_username),
		other_username = values.text(row.other_username),
	}
end

function RelationshipSerializer.list(rows)
	local list = {}
	for i, row in ipairs(rows or {}) do
		list[i] = RelationshipSerializer.one(row)
	end
	return values.array(list)
end

return RelationshipSerializer
