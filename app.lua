local lapis = require("lapis")

local api = require("src.api.api")
local well_known = require("src.well_known.well_known")

local app = lapis.Application()

app:include(api, { name = "api" })
app:include(well_known, { name = "well_known" })

function app:handle_404()
	return { status = 404, layout = false }
end

return app
