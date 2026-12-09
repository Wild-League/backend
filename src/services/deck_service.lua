local DeckService = {}

local MAX_DECKS = 10
local INT4_MAX = 2147483647

local CARD_COLUMNS = [[
SELECT c.id, c.name, c.type,
	c.cooldown::text AS cooldown,
	c.attack_speed::text AS attack_speed,
	c.damage::text AS damage,
	c.attack_range::text AS attack_range,
	c.speed::text AS speed,
	c.life, c.img_card, c.img_preview, c.img_attack, c.img_death, c.img_walk,
	c.frame_width, c.frame_height
FROM deck_card dc
INNER JOIN card c ON c.id = dc.card_id
WHERE dc.deck_id = ?
ORDER BY dc.id
]]

function DeckService.list_for_user(user_id)
	local db = require("lapis.db")
	return db.query([[
		SELECT id, name, created_at, updated_at
		FROM deck
		WHERE user_id = ?
		ORDER BY id
	]], user_id)
end

function DeckService.find(id)
	local db = require("lapis.db")
	local rows = db.query([[
		SELECT id, name, user_id
		FROM deck
		WHERE id = ?
		LIMIT 1
	]], id)
	return rows and rows[1] or nil
end

function DeckService.find_selected(user_id)
	local db = require("lapis.db")
	local rows = db.query([[
		SELECT id, name, user_id
		FROM deck
		WHERE user_id = ? AND is_selected = TRUE
		ORDER BY id
		LIMIT 1
	]], user_id)
	return rows and rows[1] or nil
end

function DeckService.cards_for(deck_id)
	local db = require("lapis.db")
	return db.query(CARD_COLUMNS, deck_id)
end

function DeckService.limit_detail()
	return "Maximum " .. MAX_DECKS .. " decks per user."
end

function DeckService.reached_limit(count)
	return count >= MAX_DECKS
end

function DeckService.count_for_user(user_id)
	local db = require("lapis.db")
	local rows = db.query(
		"SELECT COUNT(*)::int AS n FROM deck WHERE user_id = ?",
		user_id
	)
	return tonumber(rows[1].n) or 0
end

local function today()
	return os.date("!%Y-%m-%d", ngx.time())
end

local function transaction(fn)
	local db = require("lapis.db")
	db.query("BEGIN")
	local ok, value, extra = pcall(fn, db)
	if not ok then
		pcall(function()
			db.query("ROLLBACK")
		end)
		error(value)
	end
	if value == false then
		db.query("ROLLBACK")
		return nil, extra
	end
	db.query("COMMIT")
	return value
end

local function stored_id(id)
	if type(id) ~= "number" or id < 1 or id > INT4_MAX or id % 1 ~= 0 then
		return nil
	end
	return id
end

function DeckService.create(user_id, name)
	local db = require("lapis.db")
	local rows = db.insert("deck", {
		name = name,
		user_id = user_id,
		created_at = today(),
		is_selected = false,
	}, {
		returning = { "id", "name", "created_at", "updated_at" },
	})
	local row = rows and rows[1]
	if not row then
		error("deck insert returned no row")
	end
	return row
end

function DeckService.rename(id, name)
	local db = require("lapis.db")
	local rows
	if name == nil then
		rows = db.query([[
			UPDATE deck
			SET updated_at = ?
			WHERE id = ?
			RETURNING id, name, created_at, updated_at
		]], today(), id)
	else
		rows = db.query([[
			UPDATE deck
			SET name = ?, updated_at = ?
			WHERE id = ?
			RETURNING id, name, created_at, updated_at
		]], name, today(), id)
	end
	return rows and rows[1] or nil
end

function DeckService.delete(id)
	return transaction(function(db)
		-- deck_card references deck, so the join rows go with the deck.
		db.query("DELETE FROM deck_card WHERE deck_id = ?", id)
		db.query("DELETE FROM deck WHERE id = ?", id)
		return true
	end)
end

function DeckService.find_owned(id, user_id)
	local stored = stored_id(id)
	if not stored then
		return nil
	end
	local db = require("lapis.db")
	local rows = db.query([[
		SELECT id, name, user_id
		FROM deck
		WHERE id = ? AND user_id = ?
		LIMIT 1
	]], stored, user_id)
	return rows and rows[1] or nil
end

function DeckService.select(user_id, id)
	local stored = stored_id(id)
	if not stored then
		return nil
	end
	return transaction(function(db)
		db.query("UPDATE deck SET is_selected = FALSE WHERE user_id = ?", user_id)
		local rows = db.query([[
			UPDATE deck
			SET is_selected = TRUE
			WHERE id = ? AND user_id = ?
			RETURNING id, name, user_id
		]], stored, user_id)
		local row = rows and rows[1]
		if not row then
			return false, "missing"
		end
		return row
	end)
end

function DeckService.missing_card_ids(card_ids)
	local missing = {}
	local query_ids = {}
	for _, id in ipairs(card_ids) do
		if stored_id(id) then
			query_ids[#query_ids + 1] = id
		end
	end
	local found = {}
	if #query_ids > 0 then
		local db = require("lapis.db")
		local rows = db.query("SELECT id FROM card WHERE id IN ?", db.list(query_ids))
		for _, row in ipairs(rows or {}) do
			found[tonumber(row.id)] = true
		end
	end
	for _, id in ipairs(card_ids) do
		if not stored_id(id) or not found[id] then
			missing[#missing + 1] = id
		end
	end
	return missing
end

-- Keeps deck_card rows that stay, and appends cards that are new.
-- That is Django's many-to-many set(): order follows the surviving row ids.
function DeckService.set_cards(deck_id, card_ids)
	return transaction(function(db)
		if #card_ids == 0 then
			db.query("DELETE FROM deck_card WHERE deck_id = ?", deck_id)
		else
			db.query(
				"DELETE FROM deck_card WHERE deck_id = ? AND card_id NOT IN ?",
				deck_id,
				db.list(card_ids)
			)
			local existing = db.query(
				"SELECT card_id FROM deck_card WHERE deck_id = ?",
				deck_id
			)
			local have = {}
			for _, row in ipairs(existing or {}) do
				have[tonumber(row.card_id)] = true
			end
			for _, id in ipairs(card_ids) do
				if not have[id] then
					db.insert("deck_card", {
						deck_id = deck_id,
						card_id = id,
					})
					have[id] = true
				end
			end
		end
		db.query("UPDATE deck SET updated_at = ? WHERE id = ?", today(), deck_id)
		return true
	end)
end

return DeckService
