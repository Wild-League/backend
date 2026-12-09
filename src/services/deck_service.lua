local DeckService = {}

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

return DeckService
