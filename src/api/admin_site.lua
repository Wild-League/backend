local cjson = require("cjson")
local lapis = require("lapis")
local respond_to = require("lapis.application").respond_to
local AdminSession = require("src.services.admin_session")
local AdminUsers = require("src.services.admin_users")
local Http = require("src.services.http")
local Password = require("src.services.password")
local UserService = require("src.services.user_service")
local values = require("src.serializers.json_value")

local admin_site = lapis.Application:extend("admin_site")

local STAFF_ERROR = "Please enter the correct username and password for a staff account. Note that both fields may be case-sensitive."

local function escape(value)
	return (tostring(value)
		:gsub("&", "&amp;")
		:gsub("<", "&lt;")
		:gsub(">", "&gt;")
		:gsub('"', "&quot;"))
end

local function html(status, body)
	return {
		status = status,
		layout = false,
		content_type = "text/html; charset=utf-8",
		body,
	}
end

local function page(title, body)
	return "<!DOCTYPE html>\n<html>\n<head><meta charset=\"utf-8\"><title>"
		.. escape(title)
		.. "</title></head>\n<body>\n"
		.. body
		.. "\n</body>\n</html>"
end

local function single(value)
	if type(value) == "table" then
		return value[#value]
	end
	return value
end

local function request_cookie(name)
	local headers = ngx.req.get_headers()
	local raw = headers.cookie or headers.Cookie
	if type(raw) == "table" then
		raw = raw[1]
	end
	if type(raw) ~= "string" then
		return nil
	end
	for part in raw:gmatch("[^;]+") do
		local key, value = part:match("^%s*([^=]+)=(.*)$")
		if key == name then
			return value
		end
	end
	return nil
end

local function set_cookies(list)
	if #list == 1 then
		ngx.header["Set-Cookie"] = list[1]
		return
	end
	if #list > 1 then
		ngx.header["Set-Cookie"] = list
	end
end

local function csrf_cookie(token)
	return "csrftoken=" .. token .. "; Path=/; SameSite=Lax; Max-Age=31449600"
end

local function session_cookie(token)
	return "sessionid=" .. token .. "; Path=/; HttpOnly; SameSite=Lax; Max-Age=1209600"
end

local function clear_session_cookie()
	return "sessionid=; Path=/; HttpOnly; SameSite=Lax; Max-Age=0"
end

local function safe_next(value)
	if type(value) ~= "string" or value == "" then
		return "/admin/"
	end
	if value:find("://", 1, true) or value:sub(1, 2) == "//" then
		return "/admin/"
	end
	if value:sub(1, 7) ~= "/admin/" and value ~= "/admin" then
		return "/admin/"
	end
	if value == "/admin/login/" or value:sub(1, 13) == "/admin/login/?" then
		return "/admin/"
	end
	return value
end

local function request_next()
	local uri = ngx.var.request_uri
	if type(uri) ~= "string" or uri == "" then
		return "/admin/"
	end
	return safe_next(uri)
end

local function secret()
	local config = require("lapis.config").get()
	if type(config.secret) ~= "string" or config.secret == "" then
		return nil, Http.server_error("admin session: secret")
	end
	return config.secret
end

local function current_staff()
	local key, err = secret()
	if err then
		return nil, err
	end
	local token = request_cookie("sessionid")
	if not token then
		return nil
	end
	local user_id = AdminSession.open(key, token)
	if not user_id then
		return nil
	end
	local ok, row = pcall(UserService.find_session, user_id)
	if not ok then
		return nil, Http.server_error("admin session: " .. tostring(row))
	end
	if not UserService.is_staff(row) then
		return nil
	end
	return row
end

local function login_redirect(next_path)
	return {
		redirect_to = "/admin/login/?next=" .. ngx.escape_uri(safe_next(next_path)),
	}
end

local function require_staff()
	local row, err = current_staff()
	if err then
		return nil, err
	end
	if not row then
		return nil, login_redirect(request_next())
	end
	return row
end

local function ensure_csrf()
	local token = request_cookie("csrftoken")
	if type(token) == "string" and token:match("^[%w_-]+$") and #token >= 20 and #token <= 200 then
		return token, false
	end
	local fresh, err = AdminSession.csrf_token()
	if not fresh then
		return nil, err
	end
	return fresh, true
end

local function form_args()
	ngx.req.read_body()
	local args = ngx.req.get_post_args()
	if type(args) ~= "table" then
		return {}
	end
	return args
end

local function csrf_ok(args)
	local token = request_cookie("csrftoken")
	local sent = single(args.csrfmiddlewaretoken)
	if type(token) ~= "string" or type(sent) ~= "string" then
		return false
	end
	return AdminSession.equal(token, sent)
end

local function logout_form(token)
	return '<form method="post" action="/admin/logout/"><input type="hidden" name="csrfmiddlewaretoken" value="'
		.. escape(token)
		.. '"><button type="submit">Log out</button></form>'
end

local function login_page(token, next_path, message)
	local notice = ""
	if message then
		notice = "<p>" .. escape(message) .. "</p>\n"
	end
	local body = "<h1>Log in</h1>\n"
		.. notice
		.. '<form method="post" action="/admin/login/">'
		.. '<input type="hidden" name="csrfmiddlewaretoken" value="' .. escape(token) .. '">'
		.. '<input type="hidden" name="next" value="' .. escape(next_path) .. '">'
		.. '<label>Username <input type="text" name="username" autofocus></label> '
		.. '<label>Password <input type="password" name="password"></label> '
		.. '<button type="submit">Log in</button></form>'
	return page("Log in", body)
end

local function created_at(value)
	local text = values.date(value)
	if text == cjson.null then
		return ""
	end
	return text
end

local function search_href(q, page_index)
	local query = {}
	if q ~= "" then
		query[#query + 1] = "q=" .. ngx.escape_uri(q)
	end
	if page_index > 0 then
		query[#query + 1] = "p=" .. tostring(page_index)
	end
	if #query == 0 then
		return "/admin/api/users/"
	end
	return "/admin/api/users/?" .. table.concat(query, "&")
end

local function changelist_page(token, q, page_index, rows, total)
	local lines = {}
	for i, row in ipairs(rows or {}) do
		lines[i] = "<tr><td>" .. escape(row.username) .. "</td><td>" .. escape(created_at(row.created_at)) .. "</td></tr>"
	end
	local pager = {}
	if page_index > 0 then
		pager[#pager + 1] = '<a href="' .. escape(search_href(q, page_index - 1)) .. '">Previous</a>'
	end
	if (page_index + 1) * AdminUsers.page_size < total then
		pager[#pager + 1] = '<a href="' .. escape(search_href(q, page_index + 1)) .. '">Next</a>'
	end
	local body = logout_form(token)
		.. "\n<h1>Select user to change</h1>\n"
		.. '<form method="get" action="/admin/api/users/"><input type="search" name="q" value="'
		.. escape(q)
		.. '"><button type="submit">Search</button></form>\n'
		.. "<p>" .. tostring(total) .. " users</p>\n"
		.. "<table><thead><tr><th>Username</th><th>Created at</th></tr></thead><tbody>"
		.. table.concat(lines)
		.. "</tbody></table>\n"
		.. table.concat(pager, " ")
	return page("Users", body)
end

local function login_form(self)
	local row, err = current_staff()
	if err then
		return err
	end
	local next_path = safe_next(single(self.params.next))
	if row then
		return { redirect_to = next_path }
	end
	local token, fresh, csrf_err = ensure_csrf()
	if not token then
		return Http.server_error("admin csrf: " .. tostring(csrf_err or fresh))
	end
	if fresh then
		set_cookies({ csrf_cookie(token) })
	end
	return html(200, login_page(token, next_path, nil))
end

local function login_submit(self)
	local args = form_args()
	if not csrf_ok(args) then
		return html(403, "CSRF verification failed. Request aborted.")
	end
	local next_path = safe_next(single(args.next) or single(self.params.next))
	local token = request_cookie("csrftoken")
	local username = single(args.username)
	local password = single(args.password)
	if type(username) ~= "string" or type(password) ~= "string" then
		return html(200, login_page(token, next_path, "This field is required."))
	end
	username = (username:gsub("^%s+", ""):gsub("%s+$", ""))
	password = (password:gsub("^%s+", ""):gsub("%s+$", ""))
	if username == "" or password == "" then
		return html(200, login_page(token, next_path, "This field is required."))
	end
	local found, user = pcall(UserService.find_login, username)
	if not found then
		return Http.server_error("admin login: " .. tostring(user))
	end
	local matches
	if user and user.password then
		matches = Password.verify(password, user.password)
	else
		local dummy, dummy_err = Password.hash(password)
		if not dummy then
			return Http.server_error("admin login dummy hash: " .. tostring(dummy_err))
		end
		matches = false
	end
	if not matches or not UserService.is_staff(user) then
		return html(200, login_page(token, next_path, STAFF_ERROR))
	end
	local key, key_err = secret()
	if key_err then
		return key_err
	end
	local session, session_err = AdminSession.issue(key, user.id)
	if not session then
		return Http.server_error("admin session issue: " .. tostring(session_err))
	end
	set_cookies({ session_cookie(session) })
	return { redirect_to = next_path }
end

local function logout()
	local args = form_args()
	if not csrf_ok(args) then
		return html(403, "CSRF verification failed. Request aborted.")
	end
	set_cookies({ clear_session_cookie() })
	return { redirect_to = "/admin/login/" }
end

local function with_csrf()
	local token, fresh, csrf_err = ensure_csrf()
	if not token then
		return nil, Http.server_error("admin csrf: " .. tostring(csrf_err or fresh))
	end
	if fresh then
		set_cookies({ csrf_cookie(token) })
	end
	return token
end

local function index()
	local _, err = require_staff()
	if err then
		return err
	end
	local token, csrf_err = with_csrf()
	if not token then
		return csrf_err
	end
	local body = logout_form(token)
		.. "\n<h1>Site administration</h1>\n<h2>Api</h2>\n<ul><li><a href=\"/admin/api/users/\">Users</a></li></ul>"
	return html(200, page("Site administration", body))
end

local function app_index()
	local _, err = require_staff()
	if err then
		return err
	end
	local token, csrf_err = with_csrf()
	if not token then
		return csrf_err
	end
	local body = logout_form(token)
		.. "\n<h1>Api</h1>\n<ul><li><a href=\"/admin/api/users/\">Users</a></li></ul>"
	return html(200, page("Api", body))
end

local function changelist(self)
	local _, err = require_staff()
	if err then
		return err
	end
	local token, csrf_err = with_csrf()
	if not token then
		return csrf_err
	end
	local q, page_index = AdminUsers.query(self.params)
	local ok, rows, total = pcall(AdminUsers.page, q, page_index)
	if not ok then
		return Http.server_error("admin users: " .. tostring(rows))
	end
	return html(200, changelist_page(token, q, page_index, rows, total))
end

local function method_not_allowed(self)
	return Http.method_not_allowed(self)
end

admin_site:match("/admin/login/", respond_to({
	GET = login_form,
	POST = login_submit,
	HEAD = method_not_allowed,
	on_invalid_method = method_not_allowed,
}))
admin_site:match("/admin/logout/", respond_to({
	POST = logout,
	HEAD = method_not_allowed,
	on_invalid_method = method_not_allowed,
}))
admin_site:match("/admin/api/users/", respond_to({
	GET = changelist,
	HEAD = changelist,
	on_invalid_method = method_not_allowed,
}))
admin_site:match("/admin/api/", respond_to({
	GET = app_index,
	HEAD = app_index,
	on_invalid_method = method_not_allowed,
}))
admin_site:match("/admin/", respond_to({
	GET = index,
	HEAD = index,
	on_invalid_method = method_not_allowed,
}))

return admin_site
