--#region Drawing
local GOOD, BAD, GOLD = Color(110, 210, 110, 255), Color(230, 85, 80, 255), Color(255, 200, 90, 255)
local images = {}

local function image(path)
	local handle = images[path]
	if handle == nil then
		-- a missing file comes back as handle 0
		local h = Render.LoadImage(path)
		handle = h ~= 0 and h or false
		images[path] = handle
	end
	return handle or nil
end

local function item_icon(item)
	if not item then return nil end
	if item:find("^item_recipe_") then return image("panorama/images/items/recipe_png.vtex_c") end
	local relic = item:match("^item_dark_carnival_relic_(.+)$")
	if relic then
		-- hero souvenirs without a picture of their own get the generic relic icon
		return image("panorama/images/items/dark_carnival_game_mode/dark_carnival_relic_" .. relic .. "_png.vtex_c")
			or image("panorama/images/dota_plus/relic_icon_png.vtex_c")
	end
	local data = ITEM_DATA[item]
	local tex = data and data.tex or item:sub(6):gsub("^dc_", "")
	return image("panorama/images/items/" .. tex .. "_png.vtex_c")
end

local function draw_image(handle, x, y, w, h, alpha, gray)
	if not handle then return end
	-- the grayscale flag draws nothing for these textures, so "gray" only fades the icon
	Render.Image(handle, Vec2(x, y), Vec2(w, h), Color(255, 255, 255, alpha or (gray and 215) or 255), 4,
		Enum.DrawFlags.RoundCornersAll, Vec2(0, 0), Vec2(1, 1), false)
end

local function fmt(n)
	local s = tostring(round(n))
	local sign, digits = s:match("^(-?)(%d+)$")
	if not digits then return s end
	return sign .. digits:reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", "")
end

local function fill(x, y, w, h, color, r)
	Render.FilledRect(Vec2(x, y), Vec2(x + w, y + h), color, r or 6, Enum.DrawFlags.RoundCornersAll)
end

-- soft glow from fading outlines
local function glow(x, y, w, h, color, radius)
	for i = 1, 3 do
		local d = i * 2
		Render.Rect(Vec2(x - d, y - d), Vec2(x + w + d, y + h + d), Color(color.r, color.g, color.b, 70 - i * 20), radius + d,
			Enum.DrawFlags.RoundCornersAll, 2)
	end
end

local function frame_rect(x, y, w, h, color, r, thick)
	Render.Rect(Vec2(x, y), Vec2(x + w, y + h), color, r or 6, Enum.DrawFlags.RoundCornersAll, thick or 1)
end

-- {"63.0%", "win", color, note = "13 runs"} -> "63.0% win · 13 runs"
local TAG_H = 20

local function tag_tail(tag)
	if tag[2] and tag.note then return tag[2] .. " · " .. tag.note end
	return tag[2] or tag.note
end

local function tag_width(tag)
	local w = 16 + measure(12, tag[1]).x
	local tail = tag_tail(tag)
	if tail then w = w + 5 + measure(11, tail).x end
	return w
end

-- past max_w tags wrap upwards, since rows sit on a card's bottom edge
local function tag_row(x, y, tags, bg, right, max_w)
	local lines, line, used = {}, {}, 0
	for _, tag in ipairs(tags) do
		local w = tag_width(tag)
		if #line > 0 and max_w and used + w > max_w then
			lines[#lines + 1], line, used = line, {}, 0
		end
		line[#line + 1] = tag
		used = used + w + 4
	end
	if #line > 0 then lines[#lines + 1] = line end
	for i, row in ipairs(lines) do
		local ly = y - (#lines - i) * (TAG_H + 4)
		local total = 0
		for _, tag in ipairs(row) do total = total + tag_width(tag) + 4 end
		local lx = right and (x - total + 4) or x
		for _, tag in ipairs(row) do
			local w = tag_width(tag)
			local color = tag[3] or GOLD
			fill(lx, ly, w, TAG_H, Color(bg.r, bg.g, bg.b, 235), 5)
			frame_rect(lx, ly, w, TAG_H, Color(color.r, color.g, color.b, 60), 5, 1)
			local vs = measure(12, tag[1])
			Render.Text(font, 12, tag[1], Vec2(lx + 8, ly + TAG_H / 2 - vs.y / 2), color)
			local tail = tag_tail(tag)
			if tail then
				local ts = measure(11, tail)
				Render.Text(font, 11, tail, Vec2(lx + 13 + vs.x, ly + TAG_H / 2 - ts.y / 2), Color(165, 165, 175, 255))
			end
			lx = lx + w + 4
		end
	end
end

-- a gold label sitting on the card's top edge, clear of the title
local function ribbon(r, label)
	local s = measure(12, label)
	local w, h = s.x + 20, s.y + 8
	local x, y = r.x + r.w / 2 - w / 2, r.y - h + 3
	fill(x, y, w, h, GOLD, h / 2)
	Render.Text(font, 12, label, Vec2(x + 10, y + 4), Color(30, 22, 10, 255))
end

-- replay numbers for the local hero
local function stats_view()
	local hero = Heroes.GetLocal()
	return hero and STATS.view(NPC.GetUnitName(hero)) or nil
end

-- green is good, red is bad, white is about average
local SCALE = {
	Color(95, 215, 105, 255), Color(170, 225, 120, 255), Color(235, 235, 240, 255), Color(240, 170, 90, 255), Color(235, 95, 90, 255),
}

-- win rate against the hero's own average, in points
local function wr_color(wr, base)
	local d = (wr - (base or 0.5)) * 100
	if d >= 5 then return SCALE[1] end
	if d >= 2 then return SCALE[2] end
	if d > -2 then return SCALE[3] end
	if d > -5 then return SCALE[4] end
	return SCALE[5]
end

-- how often players take it when it's offered
local function pick_color(rate)
	if rate >= 0.4 then return SCALE[1] end
	if rate >= 0.2 then return SCALE[2] end
	if rate >= 0.1 then return SCALE[3] end
	if rate >= 0.05 then return SCALE[4] end
	return SCALE[5]
end

local function offer_tags(v, row, tags)
	if row and row.wr and row.bought >= 2 then
		tags[#tags + 1] = {STATS.pct(row.wr), S.win_word, wr_color(row.wr, v.data.wr), note = string.format(S.runs, row.bought)}
	end
	if row and row.take_rate and row.offered >= 5 then
		tags[#tags + 1] = {STATS.pct(row.take_rate), S.picked_word, pick_color(row.take_rate)}
	end
	return tags
end

-- the core item a card counts toward: itself, or a core item it's a part of
---@return table? step build path entry
---@return boolean? part true when the card is only a part
local function core_of(v, item)
	if not item then return nil end
	local direct = B.path_step(v, item)
	if direct then return direct, false end
	local parent, pshare, pdepth = B.core_part_of(item, v, shop.counts)
	if parent and (pdepth or 99) <= 2 then
		local step = B.path_step(v, parent) or {item = parent, share = pshare or 0.35}
		return step, true
	end
	return nil
end

local function item_tags(v, item, row)
	local tags = {}
	if not (v and item) then return tags end
	offer_tags(v, row or v.shop[item], tags)
	return tags
end

local function special_row(v, e)
	if not v then return nil end
	if e.aug then
		local name = STATS.match_augment(v, e.aug.ability, e.aug.lines or {})
		return name and v.scrolls[name]
	end
	return v.lto[e.item] or v.shop[e.item]
end

local function draw_card(offer, c, v)
	local r = offer.rect
	if not (r and r.w > 0) then return end
	local visual = offer.visual
	if not visual or visual.view ~= v or visual.aug_fit ~= offer.aug_fit then
		local core, part = core_of(v, offer.item)
		local label = core and (part and S.core_part .. " " .. upper(item_title(core.item))
			or string.format(S.core_share, math.floor(core.share * 100 + 0.5)))
		local tags = item_tags(v, offer.item)
		if offer.aug_fit == "great" then
			tags[#tags + 1] = {"+", S.aug_great, Color(120, 225, 120, 255)}
		elseif offer.aug_fit == "good" then
			tags[#tags + 1] = {"+", S.aug_good, GOLD}
		elseif offer.aug_fit == "curse" then
			tags[#tags + 1] = {"!", S.aug_curse, Color(235, 105, 100, 255)}
		elseif offer.aug_fit == "weak" and (offer.augments and #offer.augments > 0) then
			tags[#tags + 1] = {"·", S.aug_weak, Color(165, 165, 178, 255)}
		end
		visual = {view = v, aug_fit = offer.aug_fit, core = core, part = part, label = label, tags = tags}
		offer.visual = visual
	end
	-- owned items get no frame
	local core, part = visual.core, visual.part
	if core and B.same_count(shop.counts, offer.item) == 0 then
		if part then
			frame_rect(r.x + 1, r.y + 1, r.w - 2, r.h - 2, Color(GOLD.r, GOLD.g, GOLD.b, 130), 8, 1.5)
			ribbon(r, visual.label)
		else
			glow(r.x, r.y, r.w, r.h, GOLD, 8)
			frame_rect(r.x + 1, r.y + 1, r.w - 2, r.h - 2, GOLD, 8, 2.5)
			ribbon(r, visual.label)
		end
	end
	local tags = visual.tags
	if #tags > 0 then tag_row(r.x + 12, r.y + r.h - 32, tags, c.bg, false, r.w - 24) end
	if offer.pinned and S.pinned_badge then
		local ps = measure(10, S.pinned_badge)
		local pw, ph = ps.x + 12, ps.y + 4
		local px, py = r.x + r.w - pw - 8, r.y + 8
		local pin_col = Color(115, 210, 255, 255)
		fill(px, py, pw, ph, Color(c.bg.r, c.bg.g, c.bg.b, 230), 4)
		frame_rect(px, py, pw, ph, pin_col, 4, 1)
		Render.Text(font, 10, S.pinned_badge, Vec2(px + 6, py + 2), pin_col)
	end
end

-- scroll and offer cards keep their price mid bottom edge, so numbers go in the corners
local function corner_cell(x, y, big, small, color, right)
	local bs = measure(12, big)
	local ss = measure(10, small)
	local w = math.max(bs.x, ss.x) + 12
	local cx = right and (x - w) or x
	fill(cx, y, w, 30, Color(14, 12, 18, 215), 5)
	Render.Text(font, 12, big, Vec2(cx + 6, y + 2), color)
	Render.Text(font, 10, small, Vec2(cx + 6, y + 16), Color(160, 160, 170, 255))
end

local function draw_special(e, c, v)
	local r = e.rect
	if not (r and r.w > 0) then return end
	local visual = e.visual
	if not visual or visual.view ~= v then
		visual = {view = v, row = special_row(v, e)}
		e.visual = visual
	end
	local row = visual.row
	if not row then return end
	local y = r.y + r.h - 36
	if row.wr and row.bought >= 2 then
		corner_cell(r.x + 8, y, STATS.pct(row.wr), S.win_word .. " · " .. string.format(S.runs, row.bought), wr_color(row.wr, v.data.wr))
	end
	if row.take_rate and row.offered >= 5 then
		corner_cell(r.x + r.w - 8, y, STATS.pct(row.take_rate), S.picked_word, pick_color(row.take_rate), true)
	end
end

--#region Build guide
local GUIDE_W, GUIDE_PAD = 300, 12

local function spell_icon(ability)
	return image("panorama/images/spellicons/" .. ability:gsub("_dc$", "") .. "_png.vtex_c")
end

-- section title: small caps, centred, a line on each side
local function guide_title(x, y, w, text, caption)
	local s = measure(12, text)
	local cs = caption and measure(11, " · " .. caption) or Vec2(0, 0)
	local total = s.x + cs.x
	local left = x + w / 2 - total / 2
	Render.Text(font, 12, text, Vec2(left, y), Color(205, 205, 215, 255))
	if caption then Render.Text(font, 11, " · " .. caption, Vec2(left + s.x, y + 1), Color(140, 140, 150, 255)) end
	local ly = y + s.y / 2
	Render.Line(Vec2(x, ly), Vec2(left - 8, ly), Color(255, 255, 255, 30), 1)
	Render.Line(Vec2(left + total + 8, ly), Vec2(x + w, ly), Color(255, 255, 255, 30), 1)
	return 22
end

-- item pictures in rows, a small number under each; owned ones fade with a green edge
local function guide_items(x, y, w, list, draw, clip_bottom)
	local iw, ih, gap, row_h = 44, 32, 5, 50
	local per = math.max(1, math.floor((w + gap) / (iw + gap)))
	for i, e in ipairs(list) do
		local col, row = (i - 1) % per, math.floor((i - 1) / per)
		local ix, iy = x + col * (iw + gap), y + row * row_h
		if draw and (not clip_bottom or iy < clip_bottom) then
			local owned = (shop.counts[e.item] or 0) > 0
			-- souvenir pictures are square
			local dx, dw = e.square and (iw - ih) / 2 or 0, e.square and ih or iw
			draw_image(item_icon(e.item), ix + dx, iy, dw, ih, owned and 110 or 255)
			if owned then frame_rect(ix, iy, iw, ih, GOOD, 4, 1.5) end
			if e.note then
				local ns = measure(11, e.note)
				Render.Text(font, 11, e.note, Vec2(ix + iw / 2 - ns.x / 2, iy + ih + 2), e.color or Color(175, 175, 185, 255))
			end
		end
	end
	return math.ceil(#list / per) * row_h
end

local function guide_lists(v)
	local d = v.data
	local core = {}
	for _, step in pairs(v.path) do core[#core + 1] = step end
	table.sort(core, function(a, b) return a.round < b.round end)
	local core_items = {}
	for i = 1, math.min(#core, 12) do
		core_items[i] = {item = core[i].item, note = string.format("%d%%", math.floor(core[i].share * 100 + 0.5)), color = GOLD}
	end
	-- situational: other items held at the end, best win rate first, seen at least twice
	local extra = {}
	for _, it in ipairs(d.items or {}) do
		if not v.path[it.item] and it.n >= 2 and not it.item:find("^item_dark_carnival_") then extra[#extra + 1] = it end
	end
	table.sort(extra, function(a, b) return a.wr > b.wr end)
	local situational = {}
	for i = 1, math.min(#extra, 6) do
		local it = extra[i]
		situational[i] = {item = it.item, note = STATS.pct(it.wr), color = STATS.tone(it.wr, d.wr)}
	end
	local souvenirs = {}
	for _, sv in ipairs(d.souvenirs or {}) do
		if #souvenirs < 6 and sv.n >= 2 then
			souvenirs[#souvenirs + 1] = {item = "item_dark_carnival_relic_" .. sv.souvenir, note = STATS.pct(sv.wr), color = STATS.tone(sv.wr, d.wr),
				square = true}
		end
	end
	local augments = {}
	for _, a in ipairs(d.augments or {}) do
		if #augments < 4 and a.ability and a.n >= 2 then augments[#augments + 1] = a end
	end
	return core_items, situational, souvenirs, augments
end

-- the winners' first 20 points on abilities that are on the bar
local function guide_skills(hero, v)
	local steps, seen, spent = {}, {}, 0
	for _, name in ipairs(v.data.skill_order or {}) do
		local base = name:gsub("_dc$", "")
		local ability = STATS.bar[base] and NPC.GetAbility(hero, name)
		if ability and #steps < 20 then
			steps[#steps + 1] = name
			if not seen[name] then
				seen[name] = true
				spent = spent + Ability.GetLevel(ability)
			end
		end
	end
	return steps, spent
end

local guide_cache = {at = 0}

local function draw_guide(fr, c, v)
	local hero = Heroes.GetLocal()
	if not (v and hero) then return end
	local screen = Render.ScreenSize()
	local x = fr.x + fr.w + 14
	local w = math.min(GUIDE_W, screen.x - x - 10)
	if w < 220 then return end
	local inner = w - GUIDE_PAD * 2
	local now = os.clock()
	local g = guide_cache
	if now >= g.at or g.v ~= v or g.x ~= x then
		g = {at = now + 0.5, v = v, x = x}
		g.core, g.situational, g.souvenirs, g.augments = guide_lists(v)
		g.steps, g.spent = guide_skills(hero, v)
		guide_cache = g
	end
	local core, situational, souvenirs, augments, steps, spent = g.core, g.situational, g.souvenirs, g.augments, g.steps, g.spent

	local function layout(draw, clip_bottom)
		local y = fr.y + GUIDE_PAD
		local ix = x + GUIDE_PAD
		if draw and y < clip_bottom then
			Render.Text(font, 15, S.guide, Vec2(ix, y), GOLD)
			local diff = v.key == "all" and S.all_diff or STATS.difficulty_name(v.key, S == TEXT.ru)
			local sub = string.format("%s · %s %s · " .. S.games_n, diff, STATS.pct(v.data.wr), S.win_word, v.data.games)
			Render.Text(font, 11, sub, Vec2(ix, y + 20), Color(165, 165, 175, 255))
		end
		y = y + 42
		if #core > 0 then
			if draw and y < clip_bottom then guide_title(ix, y, inner, S.core_items, S.of_winners) end
			y = y + 22
			y = y + guide_items(ix, y, inner, core, draw, clip_bottom) + 4
		end
		if #situational > 0 then
			if draw and y < clip_bottom then guide_title(ix, y, inner, S.situational, S.wr_caption) end
			y = y + 22
			y = y + guide_items(ix, y, inner, situational, draw, clip_bottom) + 4
		end
		if #augments > 0 then
			if draw and y < clip_bottom then guide_title(ix, y, inner, S.augments_title) end
			y = y + 22
			for _, a in ipairs(augments) do
				if draw and y < clip_bottom then
					draw_image(spell_icon(a.ability), ix, y, 26, 26)
					local host = a.hosts and a.hosts[1]
					local text_w = inner - 34 - (host and 40 or 0)
					local label = a.label or a.augment
					while #label > 1 and measure(12, label).x > text_w do label = label:sub(1, -2) end
					Render.Text(font, 12, label, Vec2(ix + 34, y + 1), Color(225, 225, 230, 255))
					Render.Text(font, 11, STATS.pct(a.wr) .. " " .. S.win_word, Vec2(ix + 34, y + 15), STATS.tone(a.wr, v.data.wr))
					if host then draw_image(item_icon(host), ix + inner - 36, y + 1, 36, 26) end
				end
				y = y + 32
			end
			y = y + 4
		end
		if #souvenirs > 0 then
			if draw and y < clip_bottom then guide_title(ix, y, inner, S.souvenirs_title, S.wr_caption) end
			y = y + 22
			y = y + guide_items(ix, y, inner, souvenirs, draw, clip_bottom) + 4
		end
		if #steps > 0 then
			if draw and y < clip_bottom then guide_title(ix, y, inner, S.skills_title) end
			y = y + 22
			local size, gap = 24, 3
			local per = math.min(10, math.floor((inner + gap) / (size + gap)))
			for i, name in ipairs(steps) do
				local col, row = (i - 1) % per, math.floor((i - 1) / per)
				local sx, sy = ix + col * (size + gap), y + row * (size + 16)
				if draw and sy < clip_bottom then
					local done = i <= spent
					draw_image(spell_icon(name), sx, sy, size, size, done and 90 or 255)
					if i == spent + 1 then frame_rect(sx - 1, sy - 1, size + 2, size + 2, GOLD, 4, 2) end
					local n = tostring(i)
					local ns = measure(10, n)
					Render.Text(font, 10, n, Vec2(sx + size / 2 - ns.x / 2, sy + size + 1), Color(150, 150, 160, 255))
				end
			end
			y = y + math.ceil(#steps / per) * (size + 16)
		end
		return y + GUIDE_PAD - fr.y
	end

	-- stop above the stash, which sits under the shop's right edge
	if not g.h then g.h = math.min(layout(false), fr.h - 70) end
	local h = g.h
	if h <= 0 then return end
	fill(x, fr.y, w, h, Color(18, 16, 24, 242), 10)
	frame_rect(x, fr.y, w, h, Color(255, 255, 255, 22), 10, 1)
	Render.PushClip(Vec2(x, fr.y), Vec2(x + w, fr.y + h), true)
	layout(true, fr.y + h)
	Render.PopClip()
end
--#endregion

--#region Sockets
-- the socket grid only fills while it is open
local GEAR_RARITY = {Common = 1, Uncommon = 2, Rare = 3, Epic = 4, Mythical = 4, Legendary = 5, Ancient = 6, Divine = 7, Immortal = 8, Eldritch = -3}
local sockets = {next = 0, view = nil}

-- a closed grid only fades and keeps its cells, classes and bounds; ShowGrid + IsVisible are both checked
local function grid_open()
	local grid = find("InventoryAugmentGrid")
	if not grid then return false end
	local ok_val, val = pcall(grid.IsValid, grid)
	if not (ok_val and val) then return false end
	local ok_v, vis = pcall(grid.IsVisible, grid)
	local ok_s, shown = pcall(grid.HasClass, grid, "ShowGrid")
	return ok_v and vis and ok_s and shown
end

---@param force boolean? read it even though we can't tell it's open (right after a scroll buy, it is)
local function read_grid(force)
	local grid = find("InventoryAugmentGrid")
	if not grid or not (force or grid_open()) then return nil end
	local rows = grid:FindChildTraverse("InventoryGrid")
	if not rows or rows:GetChildCount() == 0 then return nil end
	local cells, slot = {}, 0
	for r = 0, rows:GetChildCount() - 1 do
		local row = rows:GetChild(r)
		for c = 0, row and row:GetChildCount() - 1 or -1 do
			local cell = row:GetChild(c)
			if cell then
				local entry = {slot = slot, rect = bounds(cell), sockets = {}}
				local holder = cell:FindChildTraverse("CellSockets")
				for s = 0, holder and holder:GetChildCount() - 1 or -1 do
					local gear = holder:GetChild(s)
					if gear and gear:IsVisible() then
						local sock = {index = s, rect = bounds(gear), empty = gear:HasClass("EmptySocket"), panel = gear}
						each_child(gear, function(p)
							if p:GetID() == "AugmentGear" then
								for name, level in pairs(GEAR_RARITY) do
									if p:HasClass(name) then sock.rarity = level end
								end
							elseif p:GetID() == "AugmentAbilityImage" and not sock.ability then
								local src = image_src(p)
								sock.ability = src and src:match("spellicons/([%w_]+)%.png")
							end
						end)
						entry.sockets[#entry.sockets + 1] = sock
					end
				end
				cells[#cells + 1] = entry
				slot = slot + 1
			end
		end
	end
	local title = grid:FindChildTraverse("TitleAugmentDetails")
	local placing = title and title:IsVisible() and read_augment(title) or nil
	return {cells = cells, placing = placing, rect = bounds(grid)}
end
B.read_grid = read_grid

-- empty socket on the best long-term equipped item, else swap out a weaker augment, else park in the backpack
local function socket_advice(view, prof)
	local hero = Heroes.GetLocal()
	local v = B.stats_view()
	local new = view.placing and augment_worth(view.placing, nil, prof, v, inventory_state(prof, v)) or nil
	local place, place_keep, park, park_keep, swap
	for _, cell in ipairs(view.cells) do
		local item = hero and NPC.GetItemByIndex(hero, cell.slot)
		local name = item and Ability.GetName(item)
		local keep = name and B.keep_score(name, prof, v, view.placing) or 0
		local equipped = cell.slot <= 5
		cell.inactive = false
		for _, sock in ipairs(cell.sockets) do
			if sock.empty then
				if equipped and (not place or keep > place_keep) then place, place_keep = {cell = cell, sock = sock}, keep end
				if not equipped and (not park or keep > park_keep) then park, park_keep = {cell = cell, sock = sock}, keep end
			else
				if not equipped then cell.inactive = true end
				if equipped and new then
					sock.worth = augment_worth({ability = sock.ability or "", rarity = sock.rarity or 1, lines = {}}, name, prof, v)
					if sock.worth < new and (not swap or sock.worth < swap.sock.worth) then swap = {cell = cell, sock = sock} end
				end
			end
		end
	end
	if not new then return nil end
	if place then return {kind = "place", target = place} end
	if swap then return {kind = "swap", target = swap} end
	if park then return {kind = "park", target = park} end
	return {kind = "keep"}
end

local function update_sockets()
	local now = os.clock()
	if now < sockets.next then return end
	sockets.next = now + 0.25
	local view = read_grid()
	if view then view.advice = socket_advice(view, hero_profile(B.stats_view())) end
	sockets.view = view
end

local function pill(x, y, text, color, bg)
	local s = measure(12, text)
	local w, h = s.x + 14, s.y + 6
	fill(x - w / 2, y, w, h, Color(bg.r, bg.g, bg.b, 245), h / 2)
	frame_rect(x - w / 2, y, w, h, color, h / 2, 1.5)
	Render.Text(font, 12, text, Vec2(x - s.x / 2, y + 3), color)
end

local function draw_sockets()
	if not grid_open() then sockets.view = nil; return end
	local view = sockets.view
	if not view then return end
	local c = {accent = Menu.Style("primary"), bg = Menu.Style("additional_background")}
	-- augments in backpack items do nothing until the item is equipped
	for _, cell in ipairs(view.cells) do
		local r = cell.rect
		if cell.inactive and r then pill(r.x + r.w / 2, r.y + r.h - 22, S.sock_inactive, BAD, c.bg) end
	end
	local stats = view.placing and stats_view()
	local usual = stats and STATS.augments_for(stats, view.placing.ability or "")[1]
	local host = usual and usual.hosts and usual.hosts[1]
	local hero = host and Heroes.GetLocal()
	for _, cell in ipairs(hero and view.cells or {}) do
		local item = cell.slot <= 5 and NPC.GetItemByIndex(hero, cell.slot)
		local r = cell.rect
		if r and item and Ability.GetName(item) == host then
			glow(r.x, r.y, r.w, r.h, GOLD, 8)
			Render.Rect(Vec2(r.x - 3, r.y - 3), Vec2(r.x + r.w + 3, r.y + r.h + 3), GOLD, 8, Enum.DrawFlags.RoundCornersAll, 2)
			for _, sock in ipairs(cell.sockets) do
				local sr = sock.empty and sock.rect
				if sr then
					Render.Circle(Vec2(sr.x + sr.w / 2, sr.y + sr.h / 2), sr.w / 2 + 3, GOOD, 2.5)
					break
				end
			end
			pill(r.x + r.w / 2, r.y - 26, S.usually_on .. " · W " .. STATS.pct(usual.wr), GOLD, c.bg)
			return
		end
	end
	local advice = view.advice
	if not advice then return end
	if advice.kind == "keep" then
		local r = view.rect
		if r then pill(r.x + r.w / 2, r.y + r.h + 8, S.sock_keep, GOLD, c.bg) end
		return
	end
	local sock = advice.target.sock
	local r = sock.rect
	if not r then return end
	local color = advice.kind == "place" and GOOD or advice.kind == "swap" and GOLD or c.accent
	local cx, cy = r.x + r.w / 2, r.y + r.h / 2
	Render.Shadow(Vec2(r.x, r.y), Vec2(r.x + r.w, r.y + r.h), Color(color.r, color.g, color.b, 220), 18, r.w / 2,
		Enum.DrawFlags.ShadowCutOutShapeBackground)
	Render.Circle(Vec2(cx, cy), r.w / 2 + 3, color, 2.5)
	local label = advice.kind == "place" and S.sock_place or advice.kind == "swap" and S.sock_swap or S.sock_park
	pill(cx, r.y - 26, label, color, c.bg)
end
--#endregion

local function draw_shop()
	if not B.shop_panel_visible() then return end
	local profile_started = shop.profile_start()
	local c = {accent = Menu.Style("primary"), bg = Menu.Style("additional_background"), shadow = Menu.Style("shadow")}
	local v = stats_view()
	for _, offer in ipairs(shop.offers) do draw_card(offer, c, v) end
	for _, e in ipairs(shop.specials.scrolls or {}) do draw_special(e, c, v) end
	for _, e in ipairs(shop.specials.offers or {}) do draw_special(e, c, v) end
	local frame = find("ShopFrame", true)
	local fr = frame and bounds(frame)
	if fr and ui.custom_guide and ui.custom_guide:Get() then draw_guide(fr, c, v) end
	shop.profile_finish("draw", profile_started)
end
--#endregion

