--#region Event NPCs
local function npc_choice(npc)
	local short = npc:gsub("^npc_dota_dark_carnival_funhouse_event_npc_", "")
	local hero = Heroes.GetLocal()
	local ranged = hero and NPC.IsRanged(hero)
	local hints = S.npc_hint
	if short == "tubby" then return ranged and hints.tubby_ranged or hints.tubby_melee, ranged and "tubby_gold" or "tubby_grow" end
	if short == "tonko" then
		return is_caster() and hints.tonko_caster or hints.tonko_other, is_caster() and "tonko_aoe_bonus" or "tonko_cooldown_reduction"
	end
	if short == "zappy" then
		return is_caster() and hints.zappy_caster or hints.zappy_other, is_caster() and "zappy_spell_amp" or "zappy_magic_resistance"
	end
	local keys = {
		scroll_dealer = "scroll_dealer_random_affix", ogre_magi = "ogre_magi_random_gold", bashy = "bashy_gold",
		splashy = "splashy_gold", augment_smith = "augment_smith_fill", augment_tuner = "augment_tuner_reroll",
		ditto = "ditto_duplicate", doozy = "doozy_universal_amplifier", egg_keeper = "egg_keeper_take_egg",
		rubick = "rubick_buy_item_dark_carnival_tome_of_aghanim",
	}
	return hints[short], keys[short]
end

-- souvenirs whose title is also a shop item's; the title table keeps the shop item
local SOUVENIR_BY_TITLE = {
	["BLOCK OF CHEESE"] = "block_of_cheese",
	["БЛОК СЫРА"] = "block_of_cheese",
	["СЫРНЫЙ БЛОК"] = "block_of_cheese",
	["FLIGHTLESS TACHI"] = "kazurai_katana",
	["PHOENIX ASH"] = "supernova",
	["ПЕПЕЛ ФЕНИКСА"] = "supernova",
	["PYREBRAND"] = "pyrebrand",
}

-- read from the title label; the picture is a DOTAItemImage and won't give up its item
local function card_souvenir(card)
	local has_picture, relic = false, nil
	each_child(card, function(p)
		if not p:IsVisible() then return false end
		if p:GetID() == "EventOptionSouvenirImage" then has_picture = true end
		if relic then return end
		local text = text_of(p)
		relic = text and SOUVENIR_BY_TITLE[upper(text)]
		local item = not relic and item_by_title(text)
		if item and item:find("^item_dark_carnival_relic_") then relic = item:gsub("^item_dark_carnival_relic_", "") end
	end)
	return has_picture and relic or nil
end

local function souvenir_stats(v, relic)
	if not v then return nil end
	local kind = dialog and STATS.npc_kind(dialog.npc)
	local o = (kind and v.dialogs[kind] or {})[relic] or (v.dialogs.DoorPrize or {})[relic]
	local held = v.souvenirs[relic]
	local st = {wr = held and held.wr, runs = held and held.n or 0, pick = o and o.offered >= 3 and o.pick_rate or nil}
	if st.runs < 2 and not st.pick then return nil end
	return st
end

-- replay data beats the tier list; the tier list only decides when no card has data
local function best_souvenir(dialog_panel)
	local best, best_points, best_panel
	local v = stats_view()
	each_child(dialog_panel, function(p)
		if not (p:GetID() or ""):match("^EventOption%d+$") then return end
		local relic = card_souvenir(p)
		local tier = relic and SOUVENIR_TIER[relic]
		local points = tier and TIER_POINTS[tier] or (relic and 1) or 0
		local st = relic and souvenir_stats(v, relic)
		if st then
			points = 10 + (st.pick or 0) * 5
			-- a handful of runs barely counts: 4 runs once beat 70 just by luck
			if st.wr and st.runs >= 2 then points = points + (st.wr - v.data.wr) * 100 * st.runs / (st.runs + 25) end
		end
		if relic and (not best_points or points > best_points) then best, best_points, best_panel = relic, points, p end
		return false
	end)
	return best, best_points, best_panel
end

local function option_panel(dialog_panel, key)
	local titles = key and OPTION_TITLES[key]
	if not titles then return nil end
	local exact, partial
	each_child(dialog_panel, function(p)
		local t = text_of(p)
		if not t or t == "" then return end
		local ut = upper(t)
		for _, want in ipairs(titles) do
			if want and want ~= "" then
				if t == want or ut == upper(want) then
					exact = p
					return false
				elseif not partial and #want >= 4 and ut:find(upper(want), 1, true) then
					partial = p
				end
			end
		end
	end)
	local found = exact or partial
	-- walk up to the option card so the frame goes around the whole thing
	for _ = 1, 16 do
		if not found then break end
		local ok_v, val = pcall(B._pvalid, found)
		if not (ok_v and val) then found = nil; break end
		local ok_id, fid = pcall(B._pid, found)
		if ok_id and type(fid) == "string" and fid:match("^EventOption%d+$") then break end
		local ok_p, par = pcall(B._pparent, found)
		found = ok_p and par or nil
	end
	if found then
		local ok_id, fid = pcall(B._pid, found)
		if not (ok_id and type(fid) == "string" and fid:match("^EventOption%d+$")) then found = nil end
	end
	return found
end

-- the option card advice points at; shared with draw_npc and self-play
local function npc_target(panel)
	local dnpc = (dialog and type(dialog.npc) == "string") and dialog.npc or ""
	if dnpc == "" then return nil, nil end
	local hint, key = npc_choice(dnpc)
	local relic, points, souvenir_panel
	-- souvenir pictures linger in the dialog panel; Crumpy's event calls him souvenir_dealer
	if dnpc:find("door_prize", 1, true) or dnpc:find("crumpy", 1, true) or dnpc:find("souvenir_dealer", 1, true) then
		relic, points, souvenir_panel = best_souvenir(panel)
	end
	if relic and points and points > 0 then
		local tier
		for letter, value in pairs(TIER_POINTS) do if value == points then tier = letter end end
		hint = string.format(S.npc_hint.souvenir, item_title(relic), tier or "?")
		local target = souvenir_panel
		for _ = 1, 16 do
			if not target then break end
			local ok_v, val = pcall(B._pvalid, target)
			if not (ok_v and val) then target = nil; break end
			local ok_id, tid = pcall(B._pid, target)
			if ok_id and type(tid) == "string" and tid:match("^EventOption%d+$") then break end
			local ok_p, par = pcall(B._pparent, target)
			target = ok_p and par or nil
		end
		if target then
			local ok_id, tid = pcall(B._pid, target)
			if not (ok_id and type(tid) == "string" and tid:match("^EventOption%d+$")) then target = nil end
		end
		return target, hint
	end
	return option_panel(panel, key), hint
end

-- self-play reads "entindex:option" from dc_shared/npc_pick
local published = nil
local publish_next = 0
-- Safe dismiss finder for destructive NPCs (Scrappy / Life Broker):
-- returns Leave/Decline option index, 0 when option 0 is clearly not an item/trade card,
-- or -1 when EventOption0 looks destructive so self-play walks away without breaking gear/lives.
function B.safe_dismiss_index(panel)
	local leave_words = {"LEAVE", "DECLINE", "WALK AWAY", "NO THANKS", "NEVERMIND", "NEVER MIND",
		"NOTHING", "CANCEL", "SKIP", "CLOSE", "PASS", "BACK", "GOODBYE", "KEEP",
		"УЙТИ", "ОТКАЗА", "НИЧЕГО", "НЕ НАДО", "ОТМЕНА", "ПРОПУСТ", "ЗАКРЫТЬ", "НАЗАД",
		"ПОКИНУТЬ", "НЕ ТРОГАТЬ", "ОСТАВИТЬ", "ДО СВИД"}
	local danger_words = {"SCRAP", "DISMANTLE", "DESTROY", "SALVAGE", "TRADE", "SACRIFICE", "SELL",
		"РАЗОБРА", "СЛОМА", "УНИЧТОЖ", "УТИЛИЗ", "ОБМЕН", "ПРОДА", "ОТДАТЬ ЖИЗН", "ПОЖЕРТВ"}
	local opt0_danger = false
	local leave_idx
	each_child(panel, function(p)
		if not p:IsVisible() then return false end
		local id = p:GetID() or ""
		local idx = tonumber(id:match("^EventOption(%d+)$"))
		if not idx then return end
		local has_leave, has_danger = false, false
		each_child(p, function(c)
			if not c:IsVisible() then return false end
			local t = text_of(c)
			if not t or t == "" then return end
			local ut = upper(t)
			if item_by_title(t) then has_danger = true end
			for _, w in ipairs(danger_words) do
				if ut:find(w, 1, true) then has_danger = true break end
			end
			for _, w in ipairs(leave_words) do
				if ut:find(w, 1, true) then has_leave = true break end
			end
		end)
		if idx == 0 and has_danger and not has_leave then opt0_danger = true end
		if has_leave and not has_danger and not leave_idx then leave_idx = idx end
		return false
	end)
	if leave_idx ~= nil then return leave_idx end
	return opt0_danger and -1 or 0
end

-- the visible text of each EventOption, for the run log
local function option_titles(panel)
	local out = {}
	each_child(panel, function(p)
		local idx = tonumber((p:GetID() or ""):match("^EventOption(%d+)$"))
		if not idx then return end
		local words = {}
		each_child(p, function(c)
			local t = text_of(c)
			if t and t ~= "" and #words < 3 then words[#words + 1] = t end
		end)
		out[#out + 1] = {i = idx, text = RUNLOG.clip(table.concat(words, " / "), 90)}
		return false
	end)
	return out
end

local function publish_npc_pick()
	local now = os.clock()
	if now < publish_next then return end
	publish_next = now + 0.25
	local panel = find("EventNPCDialog")
	local text = ""
	if dialog and B.npc_panel_visible(panel) then
		local npc_name = dialog.npc or ""
		if npc_name:find("scrappy", 1, true) or npc_name:find("life_broker", 1, true) then
			text = string.format("%d:%d", dialog.entindex or -1, B.safe_dismiss_index(panel))
		else
			local target = npc_target(panel)
			local index = target and tonumber((target:GetID() or ""):match("^EventOption(%d+)$"))
			if index then
				text = string.format("%d:%d", dialog.entindex or -1, index)
			elseif npc_name:find("augment_tuner", 1, true) and (now - (dialog.opened or now)) >= 0.65 then
				-- Avoid stalling AFK on unrecognized localized augment_tuner options: pick safe dismiss right away
				text = string.format("%d:%d", dialog.entindex or -1, B.safe_dismiss_index(panel))
			end
		end
	end
	if text ~= published then
		published = text
		Config.WriteString("dc_shared", "npc_pick", text)
		if text ~= "" and dialog then
			pcall(function()
				RUNLOG.event("npc_offer", {npc = dialog.npc, pick = tonumber(text:match(":(%-?%d+)$")), options = option_titles(panel)})
			end)
		end
	end
end

local function souvenir_npc()
	local npc = dialog.npc
	return npc:find("door_prize", 1, true) or npc:find("crumpy", 1, true) or npc:find("souvenir_dealer", 1, true)
end

-- per card id: win rate, runs, pick rate
local function option_stats(panel)
	local v = stats_view()
	local kind, short = STATS.npc_kind(dialog.npc)
	local options = v and v.dialogs[kind] or {}
	local out = {}
	for key in pairs(OPTION_TITLES) do
		if key:sub(1, #short + 1) == short .. "_" then
			local card = option_panel(panel, key)
			local o = card and options[key:sub(#short + 2)]
			if o then
				out[card:GetID()] = {wr = o.wr, runs = o.picked or 0, pick = o.offered >= 3 and o.pick_rate or nil}
			end
		end
	end
	if souvenir_npc() then
		each_child(panel, function(p)
			if not (p:GetID() or ""):match("^EventOption%d+$") then return end
			local relic = card_souvenir(p)
			if relic then out[p:GetID()] = souvenir_stats(v, relic) or {none = true} end
			return false
		end)
	end
	return out, v
end

-- a strip along the bottom of an option card: big numbers, small words under them
local function option_strip(r, st, v, bg)
	if st.none then
		local text = S.no_data
		local ts = measure(12, text)
		local x, y = r.x + r.w / 2 - ts.x / 2 - 10, r.y + r.h - ts.y - 26
		fill(x, y, ts.x + 20, ts.y + 10, Color(bg.r, bg.g, bg.b, 200), 6)
		Render.Text(font, 12, text, Vec2(x + 10, y + 5), Color(150, 150, 160, 255))
		return
	end
	local cells = {}
	if st.wr and st.runs >= 2 then
		local sure = st.runs >= STATS.MIN_BUYS
		cells[#cells + 1] = {big = STATS.pct(st.wr), small = string.format(S.win_runs, st.runs),
			color = sure and v and STATS.tone(st.wr, v.data.wr) or STATS.PLAIN}
	end
	if st.pick then cells[#cells + 1] = {big = STATS.pct(st.pick), small = S.picked_word, color = GOLD} end
	if #cells == 0 then return end
	local h = 44
	local x, y, w = r.x + 10, r.y + r.h - h - 14, r.w - 20
	fill(x, y, w, h, Color(bg.r, bg.g, bg.b, 235), 8)
	local cw = w / #cells
	for i, cell in ipairs(cells) do
		local cx = x + (i - 0.5) * cw
		local bs = measure(17, cell.big)
		Render.Text(font, 17, cell.big, Vec2(cx - bs.x / 2, y + 5), cell.color)
		local ss = measure(11, cell.small)
		Render.Text(font, 11, cell.small, Vec2(cx - ss.x / 2, y + 27), Color(165, 165, 175, 255))
		if i > 1 then Render.Line(Vec2(x + (i - 1) * cw, y + 9), Vec2(x + (i - 1) * cw, y + h - 9), Color(255, 255, 255, 25), 1) end
	end
end

-- the pick glows gold with a ribbon on top; the rest step back
local function mark_best(r)
	glow(r.x, r.y, r.w, r.h, GOLD, 10)
	frame_rect(r.x - 2, r.y - 2, r.w + 4, r.h + 4, GOLD, 10, 2.5)
	local s = measure(13, S.best_pick)
	local w, h = s.x + 26, s.y + 10
	local x, y = r.x + r.w / 2 - w / 2, r.y - h / 2
	fill(x, y, w, h, GOLD, h / 2)
	Render.Text(font, 13, S.best_pick, Vec2(x + 13, y + 5), Color(30, 22, 10, 255))
end

local npc_view = {at = 0, cards = {}}

local function read_npc_view(panel)
	local now = os.clock()
	if now < npc_view.at and npc_view.panel == panel then
		local all_ok = true
		for _, c in ipairs(npc_view.cards or {}) do
			local ok_v, valid = pcall(B._pvalid, c.panel)
			if not (ok_v and valid) then all_ok = false; break end
		end
		if all_ok and npc_view.target then
			local ok_t, tvalid = pcall(B._pvalid, npc_view.target)
			if not (ok_t and tvalid) then all_ok = false end
		end
		if all_ok then return npc_view end
	end
	local target, hint = npc_target(panel)
	local stats, v = option_stats(panel)
	local cards = {}
	each_child(panel, function(p)
		local id = p:GetID() or ""
		if not id:match("^EventOption%d+$") then return end
		if p:IsVisible() then cards[#cards + 1] = {id = id, panel = p} end
		return false
	end)
	local ok_tid, tid = false, nil
	if target then ok_tid, tid = pcall(B._pid, target) end
	npc_view = {at = now + 0.25, panel = panel, target = target, target_id = ok_tid and tid or nil, hint = hint, stats = stats, v = v, cards = cards}
	return npc_view
end

local function draw_npc()
	local panel = find("EventNPCDialog")
	if not B.npc_panel_visible(panel) then npc_view = {at = 0, cards = {}}; return end
	local bg = Menu.Style("additional_background")
	local view = read_npc_view(panel)
	local target_id, hint = view.target_id, view.hint
	for _, card in ipairs(view.cards) do
		local r = bounds(card.panel)
		if r and r.w > 0 then
			if target_id and card.id ~= target_id then fill(r.x, r.y, r.w, r.h, Color(0, 0, 0, 110), 8) end
			if view.stats[card.id] then option_strip(r, view.stats[card.id], view.v, bg) end
		end
	end
	local r = view.target and bounds(view.target)
	if r and r.w > 0 then mark_best(r) end
	-- souvenir cards say it all; other NPCs get the reason in a line under the dialog
	if hint and not souvenir_npc() then
		local pr = bounds(panel)
		if pr then
			local line = S.advice .. ": " .. hint
			local s = measure(14, line)
			local x, y = pr.x + pr.w / 2 - s.x / 2, pr.y + pr.h + 8
			fill(x - 10, y - 5, s.x + 20, s.y + 10, Color(bg.r, bg.g, bg.b, 235), 6)
			Render.Text(font, 14, line, Vec2(x, y), GOLD)
		end
	end
end
--#endregion

