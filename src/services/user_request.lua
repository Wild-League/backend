local Drf = require("src.services.drf_fields")

local UserRequest = {}

local function take(fields, errors, name, status, value)
	if status == "error" then
		errors[name] = { value }
		return
	end
	if status == "skip" or status == "null" then
		return
	end
	fields[name] = value
end

-- UsersSerializer fields: id (read only), username, email, level.
-- email is a CharField here, not the signup EmailField.
function UserRequest.account(data, partial)
	local fields = {}
	local errors = {}
	local username, username_value = Drf.char(data.username, {
		partial = partial,
		required = true,
		max = 25,
	})
	take(fields, errors, "username", username, username_value)
	local email, email_value = Drf.char(data.email, {
		partial = partial,
		required = true,
		max = 100,
	})
	take(fields, errors, "email", email, email_value)
	local level, level_value = Drf.integer(data.level, {
		partial = partial,
		required = true,
	})
	take(fields, errors, "level", level, level_value)
	if level == "null" then
		errors.level = { "This field may not be null." }
	end
	if next(errors) then
		return nil, errors
	end
	return fields
end

return UserRequest
