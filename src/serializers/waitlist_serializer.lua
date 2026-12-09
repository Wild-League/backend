local values = require("src.serializers.json_value")

local WaitlistSerializer = {}

-- Email is write_only on WaitlistSerializer, so the wire form is only id.
function WaitlistSerializer.one(row)
	return {
		id = values.int(row.id),
	}
end

function WaitlistSerializer.list(rows)
	local list = {}
	for i, row in ipairs(rows or {}) do
		list[i] = WaitlistSerializer.one(row)
	end
	return values.array(list)
end

return WaitlistSerializer
