local Drf = require("src.services.drf_fields")

local CardRequest = {}

local TEXT = {
	{ name = "name", max = 60, required = true },
	{ name = "type", max = 60, required = true },
	{ name = "img_card", max = 255, allow_blank = true, allow_null = true },
	{ name = "img_preview", max = 255, allow_blank = true, allow_null = true },
	{ name = "img_attack", max = 255, allow_blank = true, allow_null = true },
	{ name = "img_death", max = 255, allow_blank = true, allow_null = true },
	{ name = "img_walk", max = 255, allow_blank = true, allow_null = true },
}

local DECIMALS = {
	"cooldown",
	"attack_speed",
	"damage",
	"attack_range",
	"speed",
}

local INTEGERS = {
	"life",
	"frame_width",
	"frame_height",
}

local function store(fields, errors, name, status, value)
	if status == "error" then
		errors[name] = { value }
		return
	end
	if status == "skip" then
		return
	end
	if status == "null" then
		fields[name] = Drf.NULL
		return
	end
	fields[name] = value
end

function CardRequest.fields(data, partial)
	local fields = {}
	local errors = {}
	for _, spec in ipairs(TEXT) do
		local status, value = Drf.char(data[spec.name], {
			partial = partial,
			required = spec.required == true,
			max = spec.max,
			allow_blank = spec.allow_blank,
			allow_null = spec.allow_null,
		})
		store(fields, errors, spec.name, status, value)
	end
	for _, name in ipairs(DECIMALS) do
		local status, value = Drf.decimal(data[name], {
			partial = partial,
			required = false,
			allow_null = true,
			max_digits = 10,
			decimal_places = 2,
		})
		store(fields, errors, name, status, value)
	end
	for _, name in ipairs(INTEGERS) do
		local status, value = Drf.integer(data[name], {
			partial = partial,
			required = false,
			allow_null = true,
		})
		store(fields, errors, name, status, value)
	end
	if next(errors) then
		return nil, errors
	end
	return fields
end

return CardRequest
