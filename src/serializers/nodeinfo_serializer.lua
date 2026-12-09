local values = require("src.serializers.json_value")

local NodeInfoSerializer = {}

NodeInfoSerializer.REL_2_1 = "http://nodeinfo.diaspora.software/ns/schema/2.1"
NodeInfoSerializer.CONTENT_TYPE_2_1 = 'application/json; profile="http://nodeinfo.diaspora.software/ns/schema/2.1#"'
NodeInfoSerializer.CONTENT_TYPE_DISCOVERY = "application/json; charset=utf-8"

local SOFTWARE_HOMEPAGE = "https://wildleague.org"
local SOFTWARE_REPOSITORY = "https://github.com/wild-league/game"
local SOFTWARE_VERSION = "0.0.1"

function NodeInfoSerializer.discovery(href)
	return {
		links = values.array({
			{
				rel = NodeInfoSerializer.REL_2_1,
				href = href,
			},
		}),
	}
end

function NodeInfoSerializer.document(counts)
	return {
		version = "2.1",
		software = {
			homepage = SOFTWARE_HOMEPAGE,
			name = "wildleague",
			version = SOFTWARE_VERSION,
			repository = SOFTWARE_REPOSITORY,
		},
		protocols = values.array({ "activitypub" }),
		services = {
			outbound = values.array({}),
			inbound = values.array({}),
		},
		usage = {
			users = {
				total = counts.total,
				activeMonth = counts.active_month,
				activeHalfyear = counts.active_halfyear,
			},
			localPosts = 0,
			localComments = 0,
		},
		openRegistrations = true,
		metadata = {
			name = "WildLeague",
			nodeDescription = "Gaming on fediverse",
		},
	}
end

return NodeInfoSerializer
