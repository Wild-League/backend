local nk = require("nakama")

local M = {}

local MatchEvents = {
	spawn_intent = 20,
	command_intent = 21,
	state_snapshot = 30,
	entity_spawned = 31,
	entity_updated = 32,
	entity_removed = 33,
	damage_event = 34,
	tower_event = 35,
	match_end = 36,
	reject_intent = 37
}

-- Must match tickrate returned from match_init.
local TICKRATE = 10
local RENDER_SCALE = 1.2
-- Must match game tower draw scale (Tower:load uses scale_x/scale_y = 2).
local TOWER_IMG_W = 64
local TOWER_IMG_H = 64
local TOWER_SCALE = 2

-- Must match game: conf.lua window height, src/config/match_ui.lua deck strip, tower.lua layout.
local LAYOUT_REF_WIDTH = 1344
local LAYOUT_REF_HEIGHT = 768
local DECK_UI_HEIGHT = 163
local DEFAULT_WINDOW_HEIGHT = 756
local PLAY_AREA_HEIGHT = DEFAULT_WINDOW_HEIGHT - DECK_UI_HEIGHT

-- Cached rows from public.card (see ensure_nakama_card_fdw management command).
local card_def_cache = {}

local function cooldown_ticks_from_seconds(seconds)
	local s = tonumber(seconds)
	if not s or s <= 0 then
		return TICKRATE
	end
	return math.max(1, math.floor(s * TICKRATE + 0.5))
end

local function attack_cooldown_ticks_from_attack_speed(aps)
	local r = tonumber(aps)
	if not r or r <= 0 then
		return nil
	end
	local seconds_per_attack = 1.0 / r
	return math.max(1, math.floor(seconds_per_attack * TICKRATE + 0.5))
end

local function load_card_def(card_name)
	if card_def_cache[card_name] then
		return card_def_cache[card_name]
	end

	local query = [[
		SELECT life, speed, damage, attack_range, cooldown, attack_speed, frame_width, frame_height, type
		FROM card
		WHERE name = $1
		LIMIT 1
	]]

	local ok, rows = pcall(nk.sql_query, query, { card_name })
	if not ok then
		nk.logger_error("card sql_query failed: " .. tostring(rows))
		return nil
	end
	if not rows or #rows == 0 then
		return nil
	end

	local row = rows[1]
	local card_type = row.type or "char"

	if card_type == "spell" then
		local cast_ticks = math.max(1, math.floor(0.35 * TICKRATE + 0.5))
		local aps = tonumber(row.attack_speed)
		if aps and aps > 0 then
			cast_ticks = math.max(1, math.floor((1.0 / aps) * TICKRATE + 0.5))
		end

		local def = {
			card_type = "spell",
			damage = tonumber(row.damage) or 0,
			attack_range = tonumber(row.attack_range) or 0,
			cooldown_ticks = cooldown_ticks_from_seconds(row.cooldown),
			cast_ticks = cast_ticks,
			frame_w = tonumber(row.frame_width) or 60,
			frame_h = tonumber(row.frame_height) or 60
		}

		card_def_cache[card_name] = def
		return def
	end

	local life = tonumber(row.life)
	if not life or life <= 0 then
		return nil
	end

	local attack_ticks = attack_cooldown_ticks_from_attack_speed(row.attack_speed)
	if not attack_ticks then
		attack_ticks = attack_cooldown_ticks_from_attack_speed(1.0)
	end

	local def = {
		card_type = "char",
		life = life,
		speed = tonumber(row.speed) or 1.0,
		damage = tonumber(row.damage) or 0,
		attack_range = tonumber(row.attack_range) or 0,
		attack_cooldown_ticks = attack_ticks,
		cooldown_ticks = cooldown_ticks_from_seconds(row.cooldown),
		frame_w = tonumber(row.frame_width) or 60,
		frame_h = tonumber(row.frame_height) or 60
	}

	card_def_cache[card_name] = def
	return def
end

local WORLD = {
	min_x = 0,
	max_x = LAYOUT_REF_WIDTH,
	min_y = 0,
	max_y = PLAY_AREA_HEIGHT
}

local function tower_layout_slot(side, position)
	local play_w = LAYOUT_REF_WIDTH
	local play_h = PLAY_AREA_HEIGHT
	local scale_x = play_w / LAYOUT_REF_WIDTH
	local scale_y = play_h / LAYOUT_REF_HEIGHT
	local center_x = play_w / 2
	local center_y = play_h / 2

	local slots = {
		left = {
			top = {
				x = center_x - 470 * scale_x,
				y = center_y - 180 * scale_y
			},
			bottom = {
				x = center_x - 470 * scale_x,
				y = center_y + 200 * scale_y
			}
		},
		right = {
			top = {
				x = center_x + 470 * scale_x,
				y = center_y - 180 * scale_y
			},
			bottom = {
				x = center_x + 470 * scale_x,
				y = center_y + 200 * scale_y
			}
		}
	}

	return slots[side][position]
end

local function sorted_keys(t)
	local keys = {}
	for k, _ in pairs(t) do
		keys[#keys + 1] = k
	end
	table.sort(keys)
	return keys
end

local function clamp(n, lo, hi)
	if n < lo then return lo end
	if n > hi then return hi end
	return n
end

local function dist(x1, y1, x2, y2)
	local dx = x2 - x1
	local dy = y2 - y1
	return math.sqrt(dx * dx + dy * dy), dx, dy
end

local function circle_rect_collision(cx, cy, cr, rx, ry, rw, rh)
	rw = rw or 2
	rh = rh or 2

	local circle_distance_x = math.abs(cx - rx - rw / 2)
	local circle_distance_y = math.abs(cy - ry - rh / 2)

	if circle_distance_x > (rw / 2 + cr) then return false end
	if circle_distance_y > (rh / 2 + cr) then return false end

	if circle_distance_x <= (rw / 2) then return true end
	if circle_distance_y <= (rh / 2) then return true end

	local corner_distance_sq = math.pow(circle_distance_x - rw / 2, 2)
		+ math.pow(circle_distance_y - rh / 2, 2)

	return corner_distance_sq <= math.pow(cr, 2)
end

local function char_hitbox_dimensions(card)
	return (card.frame_w or 60) * RENDER_SCALE, (card.frame_h or 60) * RENDER_SCALE
end

local function char_hitbox_origin(card)
	local sw, _ = char_hitbox_dimensions(card)
	if (card.direction or 1) < 0 then
		return card.x - sw, card.y
	end
	return card.x, card.y
end

local function char_range_center(card)
	local sw, sh = char_hitbox_dimensions(card)
	if (card.direction or 1) < 0 then
		return card.x - sw / 2, card.y + sh / 2
	end
	return card.x + sw / 2, card.y + sh / 2
end

local function enemy_in_attack_range(attacker, target)
	local self_cx, self_cy = char_range_center(attacker)
	local rx, ry = char_hitbox_origin(target)
	local rw, rh = char_hitbox_dimensions(target)
	return circle_rect_collision(
		self_cx, self_cy, (attacker.attack_range or 0) / 2,
		rx, ry, rw, rh
	)
end

local function tower_hitbox_dimensions()
	return TOWER_IMG_W * TOWER_SCALE, TOWER_IMG_H * TOWER_SCALE
end

local function tower_hitbox_origin(tower)
	local rw, rh = tower_hitbox_dimensions()
	return tower.x - rw / 2, tower.y - rh / 2
end

local function tower_in_attack_range(attacker, tower)
	local self_cx, self_cy = char_range_center(attacker)
	local rx, ry = tower_hitbox_origin(tower)
	local rw, rh = tower_hitbox_dimensions()
	return circle_rect_collision(
		self_cx, self_cy, (attacker.attack_range or 0) / 2,
		rx, ry, rw, rh
	)
end

local function enemy_in_perception_range(attacker, target)
	local self_cx, self_cy = char_range_center(attacker)
	local rx, ry = char_hitbox_origin(target)
	local rw, rh = char_hitbox_dimensions(target)
	return circle_rect_collision(
		self_cx, self_cy, (attacker.perception_range or 0) / 2,
		rx, ry, rw, rh
	)
end

local function enemy_in_spell_aoe(spell_x, spell_y, attack_range, target)
	local rx, ry = char_hitbox_origin(target)
	local rw, rh = char_hitbox_dimensions(target)
	return circle_rect_collision(
		spell_x, spell_y, (attack_range or 0) / 2,
		rx, ry, rw, rh
	)
end

local function is_char_entity(card)
	return card and (card.card_type or "char") ~= "spell"
end

-- World X is authoritative (left base west, right base east). Clients always use
-- "viewer" X (local player's side drawn on the right). Left-side players see mirrored X.
local function viewer_to_world_x(x, side)
	if side == "left" then
		return WORLD.max_x - x
	end
	return x
end

local function world_to_viewer_x(x, side)
	if side == "left" then
		return WORLD.max_x - x
	end
	return x
end

local function presences_by_side(state)
	local left, right = {}, {}
	for _, presence in pairs(state.presences) do
		local player = state.players[presence.user_id]
		if player and player.side == "left" then
			left[#left + 1] = presence
		elseif player and player.side == "right" then
			right[#right + 1] = presence
		end
	end
	return left, right
end

local function card_payload(card, viewer_side)
	return {
		entity_id = card.entity_id,
		entity_version = card.entity_version,
		owner_id = card.owner_id,
		card_name = card.card_name,
		x = world_to_viewer_x(card.x, viewer_side),
		y = card.y,
		action = card.action,
		current_life = card.current_life,
		max_life = card.max_life
	}
end

local function tower_payload(tower, viewer_side)
	return {
		tower_id = tower.tower_id,
		owner_id = tower.owner_id,
		x = world_to_viewer_x(tower.x, viewer_side),
		y = tower.y,
		current_life = tower.current_life,
		max_life = tower.max_life,
		destroyed = tower.destroyed
	}
end

local function setup_players_and_towers(state, setupstate)
	local player_order = {}
	for _, user_id in ipairs(setupstate.presences or {}) do
		player_order[#player_order + 1] = user_id
	end

	for index, user_id in ipairs(player_order) do
		local side = index == 1 and "left" or "right"
		state.players[user_id] = {
			user_id = user_id,
			side = side,
			session_count = 0,
			cooldowns = {}
		}

		local top_slot = tower_layout_slot(side, "top")
		local bottom_slot = tower_layout_slot(side, "bottom")
		local t1 = user_id .. "_tower_top"
		local t2 = user_id .. "_tower_bottom"
		state.towers[t1] = {
			tower_id = t1,
			owner_id = user_id,
			x = top_slot.x,
			y = top_slot.y,
			max_life = 100,
			current_life = 100,
			destroyed = false
		}
		state.towers[t2] = {
			tower_id = t2,
			owner_id = user_id,
			x = bottom_slot.x,
			y = bottom_slot.y,
			max_life = 100,
			current_life = 100,
			destroyed = false
		}
	end
end

local function broadcast_snapshot(dispatcher, state)
	local left_presences, right_presences = presences_by_side(state)

	local function send_snapshot(viewer_side, presences)
		if #presences == 0 then
			return
		end
		local cards = {}
		for _, entity_id in ipairs(sorted_keys(state.cards)) do
			cards[#cards + 1] = card_payload(state.cards[entity_id], viewer_side)
		end

		local towers = {}
		for _, tower_id in ipairs(sorted_keys(state.towers)) do
			towers[#towers + 1] = tower_payload(state.towers[tower_id], viewer_side)
		end

		dispatcher.broadcast_message(MatchEvents.state_snapshot, nk.json_encode({
			match_tick = state.tick,
			cards = cards,
			towers = towers,
			winner_id = state.winner_id
		}), presences)
	end

	send_snapshot("left", left_presences)
	send_snapshot("right", right_presences)
end

local function reject_intent(dispatcher, message, reason, data)
	dispatcher.broadcast_message(MatchEvents.reject_intent, nk.json_encode({
		reason = reason,
		client_intent_id = data and data.client_intent_id,
		card_id = data and data.card_id
	}), { message.sender })
end

local function remove_card_entity(dispatcher, state, tick, entity_id)
	local card = state.cards[entity_id]
	if not card then
		return
	end

	state.cards[entity_id] = nil
	dispatcher.broadcast_message(MatchEvents.entity_removed, nk.json_encode({
		match_tick = tick,
		entity_id = entity_id,
		owner_id = card.owner_id
	}))
end

local function emit_entity_updated(dispatcher, state, tick, card)
	local left_presences, right_presences = presences_by_side(state)
	local function send_update(viewer_side, presences)
		if #presences == 0 then
			return
		end
		dispatcher.broadcast_message(MatchEvents.entity_updated, nk.json_encode({
			match_tick = tick,
			entity_id = card.entity_id,
			entity_version = card.entity_version,
			owner_id = card.owner_id,
			card_name = card.card_name,
			x = world_to_viewer_x(card.x, viewer_side),
			y = card.y,
			action = card.action,
			current_life = card.current_life,
			max_life = card.max_life
		}), presences)
	end
	send_update("left", left_presences)
	send_update("right", right_presences)
end

local function apply_spell_aoe_damage(dispatcher, state, tick, spell)
	local hits = {}

	for _, entity_id in ipairs(sorted_keys(state.cards)) do
		local other = state.cards[entity_id]
		if is_char_entity(other) and other.owner_id ~= spell.owner_id then
			if enemy_in_spell_aoe(spell.x, spell.y, spell.attack_range, other) then
				other.current_life = other.current_life - spell.damage
				other.entity_version = other.entity_version + 1
				emit_entity_updated(dispatcher, state, tick, other)

				hits[#hits + 1] = {
					entity_id = other.entity_id,
					owner_id = other.owner_id,
					damage = spell.damage,
					target_current_life = other.current_life
				}

				if other.current_life <= 0 then
					remove_card_entity(dispatcher, state, tick, other.entity_id)
				end
			end
		end
	end

	if #hits > 0 then
		dispatcher.broadcast_message(MatchEvents.damage_event, nk.json_encode({
			match_tick = tick,
			source_entity_id = spell.entity_id,
			source_owner_id = spell.owner_id,
			hits = hits
		}))
	end
end

local function tower_is_alive(tower)
	return tower
			and not tower.destroyed
			and (tower.current_life or 0) > 0
end

local function maybe_end_match(dispatcher, state)
	if state.winner_id then
		return
	end

	local alive_by_owner = {}
	for user_id, _ in pairs(state.players) do
		alive_by_owner[user_id] = 0
	end

	for _, tower in pairs(state.towers) do
		if tower_is_alive(tower) then
			alive_by_owner[tower.owner_id] = (alive_by_owner[tower.owner_id] or 0) + 1
		end
	end

	local alive_players = {}
	for user_id, alive_count in pairs(alive_by_owner) do
		if alive_count > 0 then
			alive_players[#alive_players + 1] = user_id
		end
	end

	if #alive_players == 1 then
		state.winner_id = alive_players[1]
		nk.logger_info("match ended: winner=" .. tostring(state.winner_id) .. " tick=" .. tostring(state.tick))
		dispatcher.broadcast_message(MatchEvents.match_end, nk.json_encode({
			match_tick = state.tick,
			winner_id = state.winner_id
		}))
	end
end

local function process_spawn_intent(dispatcher, state, tick, message, data)
	local owner_id = message.sender.user_id
	local owner = state.players[owner_id]
	if not owner then
		reject_intent(dispatcher, message, "unknown_player", data)
		return
	end

	local card_name = data and data.card_name
	local def = card_name and load_card_def(card_name)
	if not def then
		reject_intent(dispatcher, message, "invalid_card_name", data)
		return
	end

	local card_id = data.card_id
	if type(card_id) ~= "string" or card_id == "" then
		reject_intent(dispatcher, message, "invalid_card_id", data)
		return
	end

	if state.cards[card_id] then
		reject_intent(dispatcher, message, "duplicate_card_id", data)
		return
	end

	local cooldown_until = owner.cooldowns[card_name] or 0
	if tick < cooldown_until then
		reject_intent(dispatcher, message, "card_on_cooldown", data)
		return
	end

	local vx = tonumber(data.x) or WORLD.min_x
	local vy = tonumber(data.y) or WORLD.min_y
	local x = clamp(viewer_to_world_x(vx, owner.side), WORLD.min_x, WORLD.max_x)
	local y = clamp(vy, WORLD.min_y, WORLD.max_y)

	owner.cooldowns[card_name] = tick + def.cooldown_ticks

	local card
	if def.card_type == "spell" then
		card = {
			entity_id = card_id,
			entity_version = 1,
			owner_id = owner_id,
			card_name = card_name,
			card_type = "spell",
			x = x,
			y = y,
			action = "attack",
			current_life = 1,
			max_life = 1,
			damage = def.damage,
			attack_range = def.attack_range,
			frame_w = def.frame_w,
			frame_h = def.frame_h,
			remove_at_tick = tick + (def.cast_ticks or 1)
		}
		state.cards[card_id] = card
		apply_spell_aoe_damage(dispatcher, state, tick, card)
	else
		local direction = owner.side == "left" and 1 or -1
		card = {
			entity_id = card_id,
			entity_version = 1,
			owner_id = owner_id,
			card_name = card_name,
			card_type = "char",
			x = x,
			y = y,
			action = "walk",
			current_life = def.life,
			max_life = def.life,
			speed = def.speed,
			damage = def.damage,
			attack_range = def.attack_range,
			perception_range = (def.attack_range or 0) * 2,
			attack_cooldown_ticks = def.attack_cooldown_ticks,
			next_attack_tick = tick + def.attack_cooldown_ticks,
			direction = direction,
			frame_w = def.frame_w,
			frame_h = def.frame_h
		}
		state.cards[card_id] = card
	end

	local left_presences, right_presences = presences_by_side(state)
	local function send_spawn(viewer_side, presences)
		if #presences == 0 then
			return
		end
		dispatcher.broadcast_message(MatchEvents.entity_spawned, nk.json_encode({
			match_tick = tick,
			client_intent_id = data.client_intent_id,
			entity = card_payload(card, viewer_side)
		}), presences)
	end
	send_spawn("left", left_presences)
	send_spawn("right", right_presences)
end

local function process_messages(dispatcher, state, tick, messages)
	if state.winner_id then
		return
	end

	for _, message in pairs(messages) do
		local opcode = tonumber(message.op_code)
		local payload = message.data or "{}"
		if type(payload) ~= "string" then
			payload = nk.json_encode(payload)
		end
		local ok, data = pcall(nk.json_decode, payload)
		if not ok then
			data = {}
		end

		if opcode == MatchEvents.spawn_intent then
			process_spawn_intent(dispatcher, state, tick, message, data)
		end
	end
end

local function get_nearest_enemy_card(state, card)
	local best = nil
	local best_d = math.huge
	local self_cx, self_cy = char_range_center(card)

	for _, entity_id in ipairs(sorted_keys(state.cards)) do
		local other = state.cards[entity_id]
		if is_char_entity(other)
				and other.owner_id ~= card.owner_id
				and (other.current_life or 0) > 0
				and enemy_in_perception_range(card, other) then
			local other_cx, other_cy = char_range_center(other)
			local d = dist(self_cx, self_cy, other_cx, other_cy)
			if d < best_d then
				best_d = d
				best = other
			end
		end
	end

	return best, best_d
end

local function get_nearest_enemy_tower(state, card)
	local best = nil
	local best_d = math.huge
	for _, tower_id in ipairs(sorted_keys(state.towers)) do
		local tower = state.towers[tower_id]
		if tower.owner_id ~= card.owner_id and not tower.destroyed then
			local d = dist(card.x, card.y, tower.x, tower.y)
			if d < best_d then
				best_d = d
				best = tower
			end
		end
	end
	return best, best_d
end

local function move_towards(card, tx, ty)
	local d, dx, dy = dist(card.x, card.y, tx, ty)
	if d <= 0.0001 then
		return false
	end

	local nx = dx / d
	local ny = dy / d
	local old_x, old_y = card.x, card.y
	if dx > 0 then
		card.direction = -1
	elseif dx < 0 then
		card.direction = 1
	end
	card.x = clamp(card.x + nx * card.speed, WORLD.min_x, WORLD.max_x)
	card.y = clamp(card.y + ny * card.speed, WORLD.min_y, WORLD.max_y)
	return old_x ~= card.x or old_y ~= card.y
end

local function simulate(dispatcher, state, tick)
	if state.winner_id then
		return
	end

	local removed = {}

	for _, entity_id in ipairs(sorted_keys(state.cards)) do
		local card = state.cards[entity_id]

		if card.card_type == "spell" then
			if tick >= (card.remove_at_tick or tick) then
				removed[#removed + 1] = entity_id
			end
		else
		local changed = false

		local enemy_card = get_nearest_enemy_card(state, card)
		if enemy_card then
			if enemy_in_attack_range(card, enemy_card) then
				local just_entered_attack = false
				if card.action ~= "attack" then
					card.action = "attack"
					card.next_attack_tick = tick + card.attack_cooldown_ticks
					just_entered_attack = true
					changed = true
				end

				if not just_entered_attack and tick >= card.next_attack_tick then
					card.next_attack_tick = tick + card.attack_cooldown_ticks
					enemy_card.current_life = enemy_card.current_life - card.damage
					enemy_card.entity_version = enemy_card.entity_version + 1
					emit_entity_updated(dispatcher, state, tick, enemy_card)

					dispatcher.broadcast_message(MatchEvents.damage_event, nk.json_encode({
						match_tick = tick,
						source_entity_id = card.entity_id,
						source_owner_id = card.owner_id,
						target_entity_id = enemy_card.entity_id,
						target_owner_id = enemy_card.owner_id,
						damage = card.damage,
						target_current_life = enemy_card.current_life
					}))
				end
			else
				if card.action ~= "walk" then
					card.action = "walk"
					changed = true
				end
				if move_towards(card, enemy_card.x, enemy_card.y) then
					changed = true
				end
			end
		else
			local enemy_tower = get_nearest_enemy_tower(state, card)
			if enemy_tower then
				if tower_in_attack_range(card, enemy_tower) then
					local just_entered_attack = false
					if card.action ~= "attack" then
						card.action = "attack"
						card.next_attack_tick = tick + card.attack_cooldown_ticks
						just_entered_attack = true
						changed = true
					end

					if not just_entered_attack and tick >= card.next_attack_tick then
						card.next_attack_tick = tick + card.attack_cooldown_ticks
						enemy_tower.current_life = enemy_tower.current_life - card.damage
						if enemy_tower.current_life <= 0 and not enemy_tower.destroyed then
							enemy_tower.current_life = 0
							enemy_tower.destroyed = true
						end

						dispatcher.broadcast_message(MatchEvents.tower_event, nk.json_encode({
							match_tick = tick,
							tower_id = enemy_tower.tower_id,
							current_life = enemy_tower.current_life,
							destroyed = enemy_tower.destroyed
						}))
					end
				else
					if card.action ~= "walk" then
						card.action = "walk"
						changed = true
					end
					if move_towards(card, enemy_tower.x, enemy_tower.y) then
						changed = true
					end
				end
			end
		end

		if card.current_life <= 0 then
			removed[#removed + 1] = card.entity_id
		elseif changed then
			card.entity_version = card.entity_version + 1
			emit_entity_updated(dispatcher, state, tick, card)
		end
		end
	end

	for _, entity_id in ipairs(removed) do
		remove_card_entity(dispatcher, state, tick, entity_id)
	end

	maybe_end_match(dispatcher, state)
end

function M.match_init(context, setupstate)
	local gamestate = {
		presences = {},
		players = {},
		cards = {},
		towers = {},
		tick = 0,
		winner_id = nil
	}

	setup_players_and_towers(gamestate, setupstate or {})

	local tickrate = 10
	local label = "wildleague_authoritative"
	return gamestate, tickrate, label
end

function M.match_join_attempt(context, dispatcher, tick, state, presence, metadata)
	return state, true
end

function M.match_join(context, dispatcher, tick, state, presences)
	for _, presence in ipairs(presences) do
		state.presences[presence.session_id] = presence
		local player = state.players[presence.user_id]
		if player then
			player.session_count = (player.session_count or 0) + 1
		end
	end

	broadcast_snapshot(dispatcher, state)
	return state
end

function M.match_leave(context, dispatcher, tick, state, presences)
	for _, presence in ipairs(presences) do
		state.presences[presence.session_id] = nil
		local player = state.players[presence.user_id]
		if player then
			player.session_count = math.max(0, (player.session_count or 1) - 1)
		end
	end

	local connected = {}
	for user_id, player in pairs(state.players) do
		if (player.session_count or 0) > 0 then
			connected[#connected + 1] = user_id
		end
	end

	if #connected == 1 and not state.winner_id then
		state.winner_id = connected[1]
		nk.logger_info("match ended (forfeit): winner=" .. tostring(state.winner_id))
		dispatcher.broadcast_message(MatchEvents.match_end, nk.json_encode({
			match_tick = state.tick,
			winner_id = state.winner_id
		}))
		broadcast_snapshot(dispatcher, state)
		return nil
	end

	return state
end

function M.match_loop(context, dispatcher, tick, state, messages)
	state.tick = tick

	if not state.winner_id then
		process_messages(dispatcher, state, tick, messages)
		simulate(dispatcher, state, tick)
	end

	broadcast_snapshot(dispatcher, state)

	if state.winner_id then
		return nil
	end

	return state
end

function M.match_terminate(context, dispatcher, tick, state, grace_seconds)
	dispatcher.broadcast_message(MatchEvents.match_end, nk.json_encode({
		match_tick = state.tick,
		winner_id = state.winner_id
	}))
	return nil
end

function M.match_signal(context, dispatcher, tick, state, data)
	return state, "signal received: " .. data
end

return M
