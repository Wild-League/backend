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

function UserSerializer.list(rows)
	local list = {}
	for i, row in ipairs(rows or {}) do
		list[i] = UserSerializer.me(row)
	end
	return values.array(list)
end

return UserSerializer
