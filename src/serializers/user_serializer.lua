local values = require("src.serializers.json_value")

local UserSerializer = {}

function UserSerializer.me(row)
	return {
		id = values.int(row.id),
		username = values.text(row.username),
		email = values.text(row.email),
		level = values.int(row.level),
	}
end

return UserSerializer
