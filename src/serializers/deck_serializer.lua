local values = require("src.serializers.json_value")
local CardSerializer = require("src.serializers.card_serializer")

local DeckSerializer = {}

function DeckSerializer.summary(row)
	return {
		id = values.int(row.id),
		name = values.text(row.name),
		created_at = values.date(row.created_at),
		updated_at = values.date(row.updated_at),
	}
end

function DeckSerializer.summaries(rows)
	local list = {}
	for i, row in ipairs(rows or {}) do
		list[i] = DeckSerializer.summary(row)
	end
	return values.array(list)
end

function DeckSerializer.detail(row, cards)
	return {
		id = values.int(row.id),
		name = values.text(row.name),
		cards = CardSerializer.list(cards),
	}
end

return DeckSerializer
