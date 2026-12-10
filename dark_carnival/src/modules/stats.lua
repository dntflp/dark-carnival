-- Build Stats: win and pick rates from Act 2 replays, drawn onto the game's own panels.
-- hero cards get W/P at pick; with a skill point unspent, the ability winners level next gets a marker
local stats_mod = {}
local DATA = __require("assets.dc_stats")
local PAGES = __require("assets.dc_menu")

--#region Menu
-- one switch for everything, owned by the Build Helper group
local ui = {}
ui.enable = PAGES.find(PAGES.shop, "Build Helper", "Enable")
--#endregion

-- Dota Plus marks its own pick on the button, which clashes with ours
local PLUS_PANELS = {"RecommendedUpgradeOverlay", "RecommendedUpgradePct"}

local hud = {next = 0, cards = {}, allies = {}, abilities = {}, nodes = {}}

-- the upgrade tree's rows top to bottom, named as the data names them
local TREE_ROWS = {"power", "resources", "attack", "spells", "survival", "shop", "discounts", "fortune"}

local function find_hud()
	return Panorama.GetPanelByName("DotaHud", false)
end

-- FindChildTraverse walks the whole HUD, so found panels are kept. A new match builds a new pick
-- screen while the old panels can still pass IsValid (and the old one still says HasPicked),
-- so a kept panel that's off screen gets looked up again.
local found = {}
local function find(id)
	local panel = found[id]
	if panel and panel:IsValid() and panel:IsVisible() then return panel end
	local root = find_hud()
	panel = root and root:FindChildTraverse(id)
	found[id] = panel
	return panel
end

local function _stats_bounds(p)
	if not (p:IsValid() and p:IsVisible()) then return nil end
	local b = p:GetBounds()
	return (b and b.w > 0) and b or nil
end

local function bounds(panel)
	if type(panel) ~= "userdata" and type(panel) ~= "table" then return nil end
	local ok_b, b = pcall(_stats_bounds, panel)
	return ok_b and b or nil
end

local function _stats_img_src(img)
	return img:IsValid() and img:GetImageSrc() or nil
end

local function hero_of(image)
	if type(image) ~= "userdata" and type(image) ~= "table" then return nil end
	local ok_s, src = pcall(_stats_img_src, image)
	return (ok_s and type(src) == "string") and src:match("(npc_dota_hero_[%w_]+)") or nil
end

-- Act 2's own pick screen: a card per hero under HeroPicker (class HeroCard, Locked when the
-- account doesn't have it), and the party along the top in TeamPlayers.
local function read_pick(root)
	hud.cards, hud.allies = {}, {}
	local picker = find("HeroPicker")
	if not picker or not picker:IsVisible() then return end
	local function walk(panel, depth)
		if depth > 8 then return end
		for i = 0, panel:GetChildCount() - 1 do
			local child = panel:GetChild(i)
			if child and child:IsVisible() then
				if child:HasClass("HeroCard") then
					local image = child:FindChildTraverse("HeroImage")
					local npc = image and hero_of(image)
					local r = npc and bounds(image)
					if r then hud.cards[#hud.cards + 1] = {npc = npc, rect = r, locked = child:HasClass("Locked")} end
				else
					walk(child, depth + 1)
				end
			end
		end
	end
	walk(picker, 0)
	hud.me = nil
	local team = find("TeamPlayers")
	for i = 0, team and team:GetChildCount() - 1 or -1 do
		local slot = team:GetChild(i)
		if slot and not slot:HasClass("HeroPickNone") then
			local image = slot:FindChildTraverse("HeroImage")
			local npc = image and hero_of(image)
			if npc and slot:HasClass("IsLocalPlayerPawn") then
				hud.me = npc
			elseif npc then
				hud.allies[#hud.allies + 1] = npc
			end
		end
	end
end

-- the upgrade tree dialog: Rows holds one UpgradeRow per row, nodes and connectors alternate in it
local function read_tree()
	hud.nodes = {}
	local blessings = find("Blessings")
	local rows = blessings and blessings:FindChildTraverse("Rows")
	if not rows or not rows:IsVisible() then return end
	for r = 0, math.min(rows:GetChildCount(), #TREE_ROWS) - 1 do
		local row, list = rows:GetChild(r), {}
		for i = 0, row and row:GetChildCount() - 1 or -1 do
			local node = row:GetChild(i)
			if node and node:HasClass("Node") then list[#list + 1] = bounds(node) or false end
		end
		hud.nodes[TREE_ROWS[r + 1]] = list
	end
end

-- after the pick the hero cards stay on screen; the tree opens over them
local function pick_state()
	local select = find("DarkCarnivalHeroSelect")
	if not select then return false, false end
	return select:HasClass("HasPicked"), select:HasClass("BlessingsVisible")
end

local function read_hud(hero)
	local root = find_hud()
	if not root then return end
	if not hero then
		read_pick(root)
		local _, tree = pick_state()
		if tree then read_tree() else hud.nodes = {} end
		return
	end
	hud.cards = {}
	hud.abilities = {}
	DATA.bar = {}
	local bar = find("abilities")
	for i = 0, bar and bar:GetChildCount() - 1 or -1 do
		local slot = bar:GetChild(i)
		local img = slot and slot:IsVisible() and slot:FindChildTraverse("AbilityImage")
		local ok_src, src = false, nil
		if img then ok_src, src = pcall(img.GetImageSrc, img) end
		if not ok_src then src = nil end
		local r = src and bounds(img)
		if r then
			local plus = {}
			for _, id in ipairs(PLUS_PANELS) do plus[#plus + 1] = slot:FindChildTraverse(id) end
			hud.abilities[#hud.abilities + 1] = {src = src, rect = r, panel = slot, plus = plus}
			local file = src:match("([%w_]+)%.png$")
			if file then DATA.bar[file] = true end
		end
	end
end

-- one line of a hero card: a coloured letter and a number, the width of the card
local function card_row(x, y, w, letter, text, color)
	local h = 13
	Render.FilledRect(Vec2(x, y), Vec2(x + w, y + h), Color(10, 10, 14, 215), 3, Enum.DrawFlags.RoundCornersAll)
	Render.FilledRect(Vec2(x, y), Vec2(x + 12, y + h), Color(color.r, color.g, color.b, 90), 3, Enum.DrawFlags.RoundCornersLeft)
	local ls = Render.TextSize(DATA.font, 10, letter)
	Render.Text(DATA.font, 10, letter, Vec2(x + 6 - ls.x / 2, y + h / 2 - ls.y / 2), color)
	local vs = Render.TextSize(DATA.font, 10, text)
	Render.Text(DATA.font, 10, text, Vec2(x + 15, y + h / 2 - vs.y / 2), Color(235, 235, 240, 255))
end

-- the score line on top: a triangle up or down and how far from an average pick
local function score_row(x, y, w, score)
	local h = 13
	local color = score >= 0.5 and DATA.GOOD or score <= -0.5 and DATA.BAD or DATA.GOLD
	Render.FilledRect(Vec2(x, y), Vec2(x + w, y + h), Color(10, 10, 14, 215), 3, Enum.DrawFlags.RoundCornersAll)
	local cx, cy = x + 7, y + h / 2
	if score >= 0 then
		Render.FilledTriangle({Vec2(cx - 4, cy + 3), Vec2(cx + 4, cy + 3), Vec2(cx, cy - 3)}, color)
	else
		Render.FilledTriangle({Vec2(cx - 4, cy - 3), Vec2(cx + 4, cy - 3), Vec2(cx, cy + 3)}, color)
	end
	local text = string.format("%.2f", math.abs(score))
	local vs = Render.TextSize(DATA.font, 10, text)
	Render.Text(DATA.font, 10, text, Vec2(x + w - 3 - vs.x, y + h / 2 - vs.y / 2), color)
end

-- win-rate points over an average pick, nudged by how it did next to the allies already picked;
-- a pair seen only a few times barely counts
local function pick_score(row, base, allies)
	local score = (row.wr - base) * 100
	local pairs_of = DATA.index and DATA.index.synergy and DATA.index.synergy[row.hero]
	for _, ally in ipairs(allies) do
		local pair = pairs_of and pairs_of[ally]
		if pair then score = score + (pair[2] - row.wr) * 100 * pair[1] / (pair[1] + 10) end
	end
	return score
end

local function draw_cards()
	local rows = DATA.tiers()
	if not rows then return end
	local _, _, overall = DATA.tiers()
	local base = overall and overall.wr or 0.5
	local by = {}
	for _, row in ipairs(rows) do by[row.hero] = row end
	local best, best_score
	for _, card in ipairs(hud.cards) do
		local row = by[card.npc]
		card.score = row and pick_score(row, base, hud.allies or {}) or nil
		if card.score and not card.locked and (not best or card.score > best_score) then best, best_score = card, card.score end
	end
	for _, card in ipairs(hud.cards) do
		local row = by[card.npc]
		if row and not card.locked then
			local r = card.rect
			local w = r.w - 4
			score_row(r.x + 2, r.y + 2, w, card.score)
			card_row(r.x + 2, r.y + r.h - 30, w, "W", string.format("%.1f%%", row.wr * 100), DATA.tone(row.wr, base))
			card_row(r.x + 2, r.y + r.h - 15, w, "P", string.format("%.1f%%", row.pick * 100), DATA.GOLD)
			if card == best then
				Render.Rect(Vec2(r.x - 2, r.y - 2), Vec2(r.x + r.w + 2, r.y + r.h + 2), DATA.GOLD, 4, Enum.DrawFlags.RoundCornersAll, 2)
			end
		end
	end
end

-- Upgrade stats for the picked hero. A difficulty with few players who had upgrades in
-- their replays falls back to all difficulties.
local function tree_stats(npc)
	local view = DATA.view(npc)
	local up = view and view.data.upgrades
	if type(up) ~= "table" or (up.players or 0) < 20 then
		local hero = DATA.heroes[npc]
		local all = hero and hero.by_difficulty and hero.by_difficulty.all
		if all and type(all.upgrades) == "table" and (all.upgrades.players or 0) > (type(up) == "table" and up.players or 0) then
			return all.upgrades, all.wr
		end
	end
	return type(up) == "table" and up or nil, view and view.data.wr
end

-- one pill above a node, P and W side by side; the gap between rows has room for one line only
local function tree_pill(cx, y, pick, won, color)
	local h, dim = 12, Color(150, 150, 160, 255)
	local parts = {{"P", dim}, {pick, DATA.GOLD}, {"W", dim}, {won, color}}
	local w = 6
	for i, part in ipairs(parts) do part[3] = Render.TextSize(DATA.font, 10, part[1]).x + (i == 2 and 5 or 1); w = w + part[3] end
	local x = cx - w / 2
	Render.FilledRect(Vec2(x, y), Vec2(x + w, y + h), Color(10, 10, 14, 225), 3, Enum.DrawFlags.RoundCornersAll)
	x = x + 3
	for _, part in ipairs(parts) do
		local size = Render.TextSize(DATA.font, 10, part[1])
		Render.Text(DATA.font, 10, part[1], Vec2(x, y + h / 2 - size.y / 2), part[2])
		x = x + part[3]
	end
end

-- P over each node: share of the hero's players who took it; W under it: how they did
local function draw_tree()
	if not hud.me then return end
	local stats, base = tree_stats(hud.me)
	if not stats or not stats.rows or (stats.players or 0) == 0 then return end
	base = base or 0.5
	for row, rects in pairs(hud.nodes) do
		local cells = stats.rows[row]
		for i, r in ipairs(rects) do
			local cell = type(cells) == "table" and cells[i]
			if r and type(cell) == "table" then
				-- percent signs left out: with them two neighbouring pills run into each other
				local won = (cell.n or 0) > 0 and string.format("%.0f", cell.wr * 100) or "-"
				tree_pill(r.x + r.w / 2, r.y - 9, string.format("%.0f", cell.rate * 100), won, DATA.tone(cell.wr, base))
			end
		end
	end
end

local function hide_plus()
	for _, a in ipairs(hud.abilities) do
		for _, p in ipairs(a.plus) do
			if p:IsValid() and p:IsVisible() then p:SetVisible(false) end
		end
	end
end

-- winners' order up to the points had so far; of what's missing, ult first, then the earliest.
-- innate and sub-abilities aren't on the bar and get skipped
---@param hero userdata
---@param view table
local function draw_next_skill(hero, view)
	local free = Hero.GetAbilityPoints(hero)
	if free <= 0 then return end
	local on_bar = {}
	for _, a in ipairs(hud.abilities) do
		local file = a.src:match("([%w_]+)%.png$")
		if file then on_bar[file] = a end
	end
	local steps, spent = {}, 0
	local seen = {}
	for _, name in ipairs(view.data.skill_order or {}) do
		local slot = on_bar[(name:gsub("_dc$", ""))]
		local ability = slot and NPC.GetAbility(hero, name)
		if ability then
			steps[#steps + 1] = {name = name, ability = ability, slot = slot}
			if not seen[name] then
				seen[name] = true
				spent = spent + Ability.GetLevel(ability)
			end
		end
	end
	local taken, pick = {}, nil
	for i = 1, math.min(#steps, spent + free) do
		local step = steps[i]
		taken[step.name] = (taken[step.name] or 0) + 1
		local level = Ability.GetLevel(step.ability)
		local ok_cl, can_lvl = false, false
		if step.slot and step.slot.panel then ok_cl, can_lvl = pcall(step.slot.panel.HasClass, step.slot.panel, "could_level_up") end
		if taken[step.name] > level and ok_cl and can_lvl then
			local ult = Ability.IsUltimate(step.ability)
			if not pick or (ult and not pick.ult) then pick = {slot = step.slot, ult = ult} end
		end
	end
	if not pick then return end
	local r = pick.slot.rect
	Render.Rect(Vec2(r.x - 2, r.y - 2), Vec2(r.x + r.w + 2, r.y + r.h + 2), DATA.GOLD, 6, Enum.DrawFlags.RoundCornersAll, 2)
end

local function in_camp()
	return Engine.GetLevelNameShort() == "camp"
end

-- runs from every callback: OnUpdate stops while the game is paused
local function tick()
	DATA.load_index()
	local hero = Heroes.GetLocal()
	if hero then DATA.load_hero(NPC.GetUnitName(hero)) end
	local now = os.clock()
	if now < hud.next then return end
	-- the pick screen walk covers the whole HUD, hence the slower rate
	hud.next = now + (hero and 0.25 or 0.75)
	read_hud(hero)
end

function stats_mod.OnUpdate()
	if not ui.enable:Get() or not in_camp() then return end
	tick()
end

-- the pick screen has no OnDraw or OnUpdate, only OnFrame
function stats_mod.OnFrame()
	if not ui.enable:Get() or not in_camp() or Heroes.GetLocal() then return end
	tick()
	local picked, tree = pick_state()
	if tree then
		draw_tree()
	elseif not picked then
		draw_cards()
	end
end

function stats_mod.OnDraw()
	if not ui.enable:Get() or not in_camp() then return end
	tick()
	local hero = Heroes.GetLocal()
	if not hero then return end
	hide_plus()
	local view = DATA.view(NPC.GetUnitName(hero))
	if not view then return end
	draw_next_skill(hero, view)
end

function stats_mod.OnGameEnd()
	DATA.reset()
	hud.cards, hud.allies, hud.abilities, hud.nodes, hud.me = {}, {}, {}, {}, nil
	found = {}
end

return stats_mod
