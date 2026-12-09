local AuthRequest = require("src.services.auth_request")
local Drf = require("src.services.drf_fields")

local WaitlistRequest = {}

-- Email is write_only. Create and replace require it; a partial update can omit it.
function WaitlistRequest.email(data, partial)
	local status, value = Drf.char(data.email, {
		partial = partial,
		required = true,
		max = 100,
	})
	if status == "error" then
		return nil, { email = { value } }
	end
	if status == "skip" then
		return nil, nil, true
	end
	if status == "null" then
		return nil, { email = { "This field may not be null." } }
	end
	local ok, err = AuthRequest.valid_email(value)
	if err then
		return nil, nil, nil, err
	end
	if not ok then
		return nil, { email = { "Enter a valid email address." } }
	end
	return value
end

return WaitlistRequest
