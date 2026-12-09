local values = require("src.serializers.json_value")

local CardSerializer = {}

local DECIMAL = {
	"cooldown",
	"attack_speed",
	"damage",
	"attack_range",
	"speed",
}

local TEXT = {
	"name",
	"type",
	"img_card",
	"img_preview",
	"img_attack",
	"img_death",
	"img_walk",
}

local INT = {
	"life",
	"frame_width",
	"frame_height",
}

function CardSerializer.one(row)
	local card = {
		id = values.int(row.id),
	}
	for _, name in ipairs(TEXT) do
		card[name] = values.text(row[name])
	end
	for _, name in ipairs(DECIMAL) do
		card[name] = values.decimal(row[name])
	end
	for _, name in ipairs(INT) do
		card[name] = values.int(row[name])
	end
	return card
end

function CardSerializer.list(rows)
	local list = {}
	for i, row in ipairs(rows or {}) do
		list[i] = CardSerializer.one(row)
	end
	return values.array(list)
end

return CardSerializer
