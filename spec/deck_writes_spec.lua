package.path = "/app/?.lua;/app/?/init.lua;./?.lua;./?/init.lua;" .. package.path

local cjson = require("cjson")
local DeckRequest = require("src.services.deck_request")
local DeckService = require("src.services.deck_service")

local failures = 0

local function check(condition, message)
	if not condition then
		failures = failures + 1
		io.stderr:write("FAIL ", message, "\n")
	end
end

local function encode(value)
	return cjson.encode(value)
end

check(encode({ detail = DeckService.limit_detail() }) == '{"detail":"Maximum 10 decks per user."}', "ten deck cap detail")
check(DeckRequest.unknown_detail({ 4 }) == "Unknown card id(s): [4]", "one unknown card")
check(DeckRequest.unknown_detail({ 9, 4 }) == "Unknown card id(s): [9, 4]", "unknown cards keep request order")
check(DeckRequest.unknown_detail({ "3000000000" }) == "Unknown card id(s): [3000000000]", "unknown card text is not scientific notation")

local function json_errors(body)
	local value, parse_err = DeckRequest.json_value(body)
	if parse_err then
		return parse_err.json
	end
	local object, object_errors = DeckRequest.as_object(value)
	if object_errors then
		return object_errors
	end
	return object
end

check(encode(json_errors("[]")) == '{"errors":["Invalid data. Expected a dictionary, but got list."]}', "list body is a non-field error")
check(encode(json_errors("null")) == '{"errors":["Invalid data. Expected a dictionary, but got NoneType."]}', "null body is a non-field error")
check(encode(json_errors("1.5")) == '{"errors":["Invalid data. Expected a dictionary, but got float."]}', "float body names the python type")

local _, name_required = DeckRequest.name({}, false)
check(encode(name_required) == '{"name":["This field is required."]}', "create requires a name")

local _, name_blank = DeckRequest.name({ name = "   " }, false)
check(encode(name_blank) == '{"name":["This field may not be blank."]}', "blank name")

local _, name_null = DeckRequest.name({ name = cjson.null }, false)
check(encode(name_null) == '{"name":["This field may not be null."]}', "null name")

local _, name_type = DeckRequest.name({ name = true }, false)
check(encode(name_type) == '{"name":["Not a valid string."]}', "boolean name")

local trimmed = DeckRequest.name({ name = "  Main  " }, false)
check(trimmed == "Main", "name is trimmed")

local numeric = DeckRequest.name({ name = 12 }, false)
check(numeric == "12", "numeric name is coerced")

local twenty_five = string.rep("é", 25)
local twenty_six = string.rep("é", 26)
check(DeckRequest.name({ name = twenty_five }, false) == twenty_five, "25 characters is a name")
local _, too_long = DeckRequest.name({ name = twenty_six }, false)
check(encode(too_long) == '{"name":["Ensure this field has no more than 25 characters."]}', "26 characters is rejected")

local omitted, omit_errors = DeckRequest.name({}, true)
check(omitted == nil and omit_errors == nil, "patch may omit the name")

local _, select_required = DeckRequest.select_id({})
check(encode(select_required) == '{"id":["This field is required."]}', "select requires an id")

local _, select_zero = DeckRequest.select_id({ id = 0 })
check(encode(select_zero) == '{"id":["Ensure this value is greater than or equal to 1."]}', "select id must be at least 1")

local _, select_bad = DeckRequest.select_id({ id = "nope" })
check(encode(select_bad) == '{"id":["A valid integer is required."]}', "select id must be an integer")

local _, select_null = DeckRequest.select_id({ id = cjson.null })
check(encode(select_null) == '{"id":["This field may not be null."]}', "select id may not be null")

local select_text = DeckRequest.select_id({ id = " 12 " })
check(select_text == 12, "select id accepts a numeric string")

local select_decimal = DeckRequest.select_id({ id = "7.0" })
check(select_decimal == 7, "select id accepts a trailing .0")

cjson.decode_array_with_array_mt(true)

local _, cards_required = DeckRequest.card_ids({})
check(encode(cards_required) == '{"card_ids":["This field is required."]}', "card_ids is required")

local _, cards_type = DeckRequest.card_ids({ card_ids = "1" })
check(encode(cards_type) == '{"card_ids":["Expected a list of items but got type \\"str\\"."]}', "card_ids must be a list")

local empty_ids = DeckRequest.card_ids({ card_ids = cjson.decode("[]") })
check(type(empty_ids) == "table" and #empty_ids == 0, "card_ids may be empty")

local dupes = DeckRequest.card_ids({ card_ids = cjson.decode("[1, 1, 2, 1]") })
check(#dupes == 2 and dupes[1] == 1 and dupes[2] == 2, "duplicate card ids keep the first")

local mixed = DeckRequest.card_ids({ card_ids = cjson.decode('["3", 3, "4.0"]') })
check(#mixed == 2 and mixed[1] == 3 and mixed[2] == 4, "card ids coerce and dedupe")

local _, child = DeckRequest.card_ids({ card_ids = cjson.decode("[1, 0, \"x\"]") })
local child_json = encode(child)
check(child_json:find('"card_ids":{', 1, true) ~= nil, "child errors sit on card_ids")
check(child_json:find('"1":["Ensure this value is greater than or equal to 1."]', 1, true) ~= nil, "zero card id")
check(child_json:find('"2":["A valid integer is required."]', 1, true) ~= nil, "text card id")

local _, null_child = DeckRequest.card_ids({ card_ids = cjson.decode("[null]") })
check(encode(null_child):find('"0":["This field may not be null."]', 1, true) ~= nil, "null card id")

if failures > 0 then
	io.stderr:write(failures, " failed\n")
	os.exit(1)
end
print("ok")
