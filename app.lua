local cjson = require("cjson")
local lapis = require("lapis")

-- DRF leaves "/" unescaped, so stored image URLs stay absolute on the wire.
cjson.encode_escape_forward_slash(false)

local api = require("src.api.api")
local well_known = require("src.well_known.well_known")

local app = lapis.Application()

app:include(api, { name = "api" })
app:include(well_known, { name = "well_known" })

function app:handle_404()
	return { status = 404, layout = false }
end

return app
