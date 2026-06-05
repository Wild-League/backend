local nk = require("nakama")

local function matchmaker_matched(context, matched_users)
	local matched_users_ids = {}

	for _, user in pairs(matched_users) do
		table.insert(matched_users_ids, user.presence.user_id)
	end

	nk.logger_info("matchmaker_matched: " .. #matched_users_ids .. " players")

	local ok, result = pcall(nk.match_create, "match", { presences = matched_users_ids })
	if not ok then
		nk.logger_error("nk.match_create error: " .. tostring(result))
		return nil
	end

	if not result then
		nk.logger_error("nk.match_create returned nil")
		return nil
	end

	nk.logger_info("authoritative match created: " .. tostring(result))
	return result
end

local function send_notification(context, payload)
	local data = nk.json_decode(payload)
	if not data or not data.user_id then
		return nk.json_encode({ ok = false, error = "user_id required" })
	end

	local subject = data.subject or "social"
	local content = data.content or ""
	local code = data.code or 0

	nk.notification_send(data.user_id, subject, content, code, nil, false)
	return nk.json_encode({ ok = true })
end

local function friends_add_rpc(context, payload)
	local data = nk.json_decode(payload)
	if not data or not data.user_id or not data.friend_user_id then
		return nk.json_encode({ ok = false, error = "user_id and friend_user_id required" })
	end

	local username = data.username or ""
	local friend_ids = { data.friend_user_id }

	nk.friends_add(data.user_id, username, friend_ids, nil)
	return nk.json_encode({ ok = true })
end

local function friends_delete_rpc(context, payload)
	local data = nk.json_decode(payload)
	if not data or not data.user_id or not data.friend_user_id then
		return nk.json_encode({ ok = false, error = "user_id and friend_user_id required" })
	end

	local username = data.username or ""
	local friend_ids = { data.friend_user_id }

	nk.friends_delete(data.user_id, username, friend_ids, nil)
	return nk.json_encode({ ok = true })
end

nk.register_rpc(send_notification, "send_notification")
nk.register_rpc(friends_add_rpc, "friends_add")
nk.register_rpc(friends_delete_rpc, "friends_delete")
nk.register_matchmaker_matched(matchmaker_matched)
