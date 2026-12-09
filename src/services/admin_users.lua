local AdminUsers = {}

AdminUsers.page_size = 100

local function like_pattern(word)
	local escaped = word:gsub("([\\%%_])", "\\%1")
	return "%" .. escaped .. "%"
end

local function single(value)
	if type(value) == "table" then
		return value[#value]
	end
	return value
end

-- Django admin smart_split: quoted phrases stay one term, then each term is icontains.
function AdminUsers.terms(q)
	if type(q) ~= "string" then
		return {}
	end
	local terms = {}
	local index = 1
	local size = #q
	while index <= size do
		while index <= size and q:sub(index, index):match("%s") do
			index = index + 1
		end
		if index > size then
			break
		end
		local quote = q:sub(index, index)
		if quote == '"' or quote == "'" then
			local cursor = index + 1
			local buf = {}
			while cursor <= size do
				local char = q:sub(cursor, cursor)
				if char == "\\" and cursor < size then
					buf[#buf + 1] = q:sub(cursor + 1, cursor + 1)
					cursor = cursor + 2
				elseif char == quote then
					cursor = cursor + 1
					break
				else
					buf[#buf + 1] = char
					cursor = cursor + 1
				end
			end
			terms[#terms + 1] = table.concat(buf)
			index = cursor
		else
			local cursor = index
			while cursor <= size and not q:sub(cursor, cursor):match("%s") do
				cursor = cursor + 1
			end
			terms[#terms + 1] = q:sub(index, cursor - 1)
			index = cursor
		end
	end
	return terms
end

function AdminUsers.query(params)
	params = params or {}
	local q = single(params.q)
	if type(q) ~= "string" then
		q = ""
	end
	local page = 0
	local raw = single(params.p)
	if type(raw) == "number" or type(raw) == "string" then
		local text = tostring(raw):match("^(%d+)$")
		local number = text and tonumber(text)
		if number and number <= 1000000 then
			page = number
		end
	end
	return q, page
end

function AdminUsers.page(q, page)
	local db = require("lapis.db")
	local terms = AdminUsers.terms(q)
	local params = {}
	local clauses = {}
	for i, term in ipairs(terms) do
		clauses[i] = "username ILIKE ? ESCAPE '\\'"
		params[i] = like_pattern(term)
	end
	local where = ""
	if #clauses > 0 then
		where = " WHERE " .. table.concat(clauses, " AND ")
	end
	local count_rows = db.query(
		"SELECT COUNT(*)::bigint AS n FROM users" .. where,
		unpack(params)
	)
	local total = tonumber(count_rows[1].n) or 0
	local listed = {}
	for i, value in ipairs(params) do
		listed[i] = value
	end
	listed[#listed + 1] = AdminUsers.page_size
	listed[#listed + 1] = page * AdminUsers.page_size
	local rows = db.query(
		"SELECT username, created_at FROM users" .. where .. " ORDER BY id DESC LIMIT ? OFFSET ?",
		unpack(listed)
	)
	return rows, total
end

return AdminUsers
