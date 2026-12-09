local PrefixRoute = {
	api = "/v1",
}

function PrefixRoute:add(prefix, path, fn)
	local base = self[prefix]
	if not base then
		error(string.format('the prefix: "%s" is not set in PrefixRoute', tostring(prefix)))
	end
	return base .. path, fn
end

return PrefixRoute
