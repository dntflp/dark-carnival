-- Act 2 hero select, Ready Up, Strange Exchange upgrades, and fast post-game disconnect.
-- (Match search itself is handled by Umbrella's built-in Auto-Search.)
local autoplay = {}

local ok_pb, protobuf = pcall(__require, "protobuf")
if not ok_pb then protobuf = nil end
local ok_js, JSON_MOD = pcall(__require, "assets.JSON")
if not ok_js then JSON_MOD = JSON end
local PAGES = __require("assets.dc_menu")
local STATS = __require("assets.dc_stats")

--#region Text
local TEXT = {
	en = {
		pick = "Hero Select", auto_pick = "Auto Pick", ready = "Auto Ready",
		pick_tip = "Picks the first available unlocked hero from the list below.",
		ready_tip = "Clicks Ready once your hero is locked and upgrades are applied.",
		heroes = "Hero Priority", heroes_tip = "Checked heroes are picked strictly from top to bottom.",
		upgrades = "Upgrades", apply = "Auto-Spend Points",
		apply_tip = "Applies the best upgrade path for the picked hero.",
		buy_points = "Buy Points (Cogs)", buy_tip = "Spends Cogs on extra points. Cannot be refunded.",
		unlock = "Unlock Heroes (Cogs)", unlock_tip = "Unlocks the next locked hero in your list (100 Cogs).",
		build = "Preset", build_modes = {"Auto", "Caster", "Right-Click"},
		apply_now = "Apply Now",
		status_points = "points: %d · cogs: %d",
	},
	ru = {
		pick = "Выбор героя", auto_pick = "Авто-пик", ready = "Авто-готовность",
		pick_tip = "Берёт первого свободного открытого героя из списка ниже.",
		ready_tip = "Нажимает «Готов» после выбора героя и прокачки дерева.",
		heroes = "Список героев", heroes_tip = "Выбирает отмеченных героев строго сверху вниз.",
		upgrades = "Дерево улучшений", apply = "Тратить очки",
		apply_tip = "Автоматически распределяет очки улучшений под выбранного героя.",
		buy_points = "Покупать очки", buy_tip = "Тратит шестерёнки на очки улучшений. Не возвращаются.",
		unlock = "Открывать героев", unlock_tip = "Открывает следующего закрытого героя из списка (100 шестерёнок).",
		build = "Стиль", build_modes = {"Авто", "Маг", "Физ. урон"},
		apply_now = "Применить сейчас",
		status_points = "очки: %d · шестерёнки: %d",
	},
}

local language_setting = Menu.Find("SettingsHidden", "", "", "", "Main", "Language")
local language_name = language_setting and language_setting:List()[language_setting:Get() + 1]
local language_code = language_name and language_name:match("%a+")
local S = TEXT[language_code] or TEXT.en
--#endregion

--#region Menu
local function group(name, title)
	local g = PAGES.group(PAGES.pick, name)
	g:ForceLocalization(title)
	return g
end

local ui = {}
local pick_group = group("Hero Select", S.pick)
ui.auto_pick = pick_group:Find("Auto Pick") or pick_group:Switch("Auto Pick", true, "\u{f007}")
ui.auto_pick:ForceLocalization(S.auto_pick)
ui.auto_pick:ToolTip(S.pick_tip)
do
	-- Hide legacy Hero Order combo if reloading over v17 without restarting Dota
	local old_ord = pick_group:Find("Hero Order")
	if old_ord and old_ord.Visible then pcall(old_ord.Visible, old_ord, false) end
end
ui.ready = pick_group:Find("Ready Up") or pick_group:Switch("Ready Up", true, "\u{f00c}")
ui.ready:ForceLocalization(S.ready)
ui.ready:ToolTip(S.ready_tip)

local upgrade_group = group("Upgrades", S.upgrades)
ui.apply = upgrade_group:Find("Spend Upgrade Points") or upgrade_group:Switch("Spend Upgrade Points", true, "\u{f062}")
ui.apply:ForceLocalization(S.apply)
ui.apply:ToolTip(S.apply_tip)
ui.build = upgrade_group:Find("Build") or upgrade_group:Combo("Build", S.build_modes, 0)
ui.build:Icon("\u{f0ad}")
ui.build:ForceLocalization(S.build)
ui.buy_points = upgrade_group:Find("Buy Points With Cogs") or upgrade_group:Switch("Buy Points With Cogs", false, "\u{f013}")
ui.buy_points:ForceLocalization(S.buy_points)
ui.buy_points:ToolTip(S.buy_tip)
ui.unlock = upgrade_group:Find("Unlock Heroes With Cogs") or upgrade_group:Switch("Unlock Heroes With Cogs", false, "\u{f09c}")
ui.unlock:ForceLocalization(S.unlock)
ui.unlock:ToolTip(S.unlock_tip)
ui.apply_now = upgrade_group:Find("Apply Now") or upgrade_group:Button("Apply Now", function() end)
ui.apply_now:ForceLocalization(S.apply_now)

--#endregion

--#region Data
local EVENT_ID = 54
local ACTION_LEVEL, ACTION_COGS_IN, ACTION_COGS_OUT = 12000, 9000, 9001
local LEVEL_MAX, LEVEL_BASE, LEVEL_STEP, UNLOCK_COST = 80, 20, 2, 100

local MSG = {
	points = 7387, points_reply = 7388,
	buy_level = 9131, buy_level_reply = 9132,
	save = 9133, save_reply = 9134,
	unlock = 9139, unlock_reply = 9140,
}

local BLESSINGS = {
	primary_stat_1 = {id = 48, cost = 1}, primary_stat_2 = {id = 49, cost = 1}, all_stat_1 = {id = 112, cost = 1},
	starting_augment_1 = {id = 19, cost = 3}, primary_stat_3 = {id = 93, cost = 2}, starting_augment_2 = {id = 20, cost = 2},
	all_stat_2 = {id = 129, cost = 2}, starting_augment_3 = {id = 21, cost = 6},
	health_per_level_1 = {id = 29, cost = 1}, mana_per_level_1 = {id = 32, cost = 1}, potion_recovery_1 = {id = 34, cost = 1},
	starting_life_1 = {id = 41, cost = 3}, potion_recovery_2 = {id = 35, cost = 2}, mana_per_level_2 = {id = 33, cost = 2},
	health_per_level_2 = {id = 30, cost = 2}, max_life_1 = {id = 46, cost = 6},
	attack_damage_1 = {id = 121, cost = 1}, attack_speed_1 = {id = 51, cost = 1}, attack_damage_2 = {id = 122, cost = 1},
	attack_range_1 = {id = 54, cost = 3}, attack_speed_2 = {id = 52, cost = 2}, attack_damage_3 = {id = 123, cost = 2},
	attack_speed_pct_1 = {id = 96, cost = 2}, lifesteal_1 = {id = 62, cost = 6},
	cast_range_1 = {id = 58, cost = 1}, spell_amp_1 = {id = 60, cost = 1}, cast_range_2 = {id = 59, cost = 1},
	cooldown_1 = {id = 108, cost = 3}, spell_amp_2 = {id = 61, cost = 2}, aoe_bonus_1 = {id = 56, cost = 4},
	spell_amp_3 = {id = 100, cost = 2}, spell_lifesteal_1 = {id = 64, cost = 6},
	magic_resistance_1 = {id = 125, cost = 1}, movement_speed_1 = {id = 42, cost = 1}, armor_1 = {id = 124, cost = 1},
	evasion_1 = {id = 126, cost = 3}, movement_speed_2 = {id = 43, cost = 2}, magic_resistance_2 = {id = 127, cost = 2},
	movement_speed_3 = {id = 92, cost = 2}, movement_speed_pct_1 = {id = 44, cost = 6},
	starting_gold_1 = {id = 7, cost = 1}, shop_reroll_cost_1 = {id = 11, cost = 1}, starting_gold_2 = {id = 8, cost = 1},
	lto_slot_1 = {id = 23, cost = 3}, free_reroll_2 = {id = 12, cost = 2}, starting_gold_3 = {id = 9, cost = 2},
	free_reroll_3 = {id = 111, cost = 2}, shop_slot_1 = {id = 22, cost = 6},
}

local PLANS = {
	caster = {
		"health_per_level_1", "mana_per_level_1", "potion_recovery_1", "starting_life_1",
		"primary_stat_1", "primary_stat_2", "all_stat_1", "starting_augment_1",
		"cast_range_1", "spell_amp_1", "cast_range_2", "cooldown_1",
		"starting_gold_1", "shop_reroll_cost_1", "starting_gold_2", "lto_slot_1",
		"potion_recovery_2", "mana_per_level_2", "health_per_level_2", "max_life_1",
		"primary_stat_3", "starting_augment_2", "all_stat_2", "starting_augment_3",
		"spell_amp_2", "aoe_bonus_1", "spell_amp_3", "spell_lifesteal_1",
		"free_reroll_2", "starting_gold_3", "free_reroll_3", "shop_slot_1",
		"magic_resistance_1", "movement_speed_1", "armor_1", "evasion_1",
	},
	attacker = {
		"health_per_level_1", "mana_per_level_1", "potion_recovery_1", "starting_life_1",
		"primary_stat_1", "primary_stat_2", "all_stat_1", "starting_augment_1",
		"attack_damage_1", "attack_speed_1", "attack_damage_2", "attack_range_1",
		"starting_gold_1", "shop_reroll_cost_1", "starting_gold_2", "lto_slot_1",
		"potion_recovery_2", "mana_per_level_2", "health_per_level_2", "max_life_1",
		"primary_stat_3", "starting_augment_2", "all_stat_2", "starting_augment_3",
		"attack_speed_2", "attack_damage_3", "attack_speed_pct_1", "lifesteal_1",
		"free_reroll_2", "starting_gold_3", "free_reroll_3", "shop_slot_1",
		"magic_resistance_1", "movement_speed_1", "armor_1", "evasion_1", "movement_speed_2",
	},
}

-- Exact 1-to-1 row layout matching dc-build-brain/tools/aggregate.py UPGRADE_TREE (left-to-right prerequisite chains).
-- Only rows with verified GC node IDs in BLESSINGS are listed (never invent unverified IDs).
local BLESSING_ROWS = {
	power = {"primary_stat_1", "primary_stat_2", "all_stat_1", "starting_augment_1", "primary_stat_3", "starting_augment_2", "all_stat_2", "starting_augment_3"},
	resources = {"health_per_level_1", "mana_per_level_1", "potion_recovery_1", "starting_life_1", "potion_recovery_2", "mana_per_level_2", "health_per_level_2", "max_life_1"},
	attack = {"attack_damage_1", "attack_speed_1", "attack_damage_2", "attack_range_1", "attack_speed_2", "attack_damage_3", "attack_speed_pct_1", "lifesteal_1"},
	spells = {"cast_range_1", "spell_amp_1", "cast_range_2", "cooldown_1", "spell_amp_2", "aoe_bonus_1", "spell_amp_3", "spell_lifesteal_1"},
	survival = {"magic_resistance_1", "movement_speed_1", "armor_1", "evasion_1", "movement_speed_2", "magic_resistance_2", "movement_speed_3", "movement_speed_pct_1"},
	shop = {"starting_gold_1", "shop_reroll_cost_1", "starting_gold_2", "lto_slot_1", "free_reroll_2", "starting_gold_3", "free_reroll_3", "shop_slot_1"},
}

local HEROES = {
	gyrocopter = {id = 72, attacker = true},
	crystal_maiden = {id = 5},
	shredder = {id = 98},
	legion_commander = {id = 104, attacker = true},
	lina = {id = 25, attacker = true},
	axe = {id = 2, unlock = 12012, attacker = true},
	sniper = {id = 35, unlock = 12010, attacker = true},
	mirana = {id = 9, unlock = 12003, attacker = true},
	kunkka = {id = 23, attacker = true},
	dark_seer = {id = 55},
	hoodwink = {id = 123, attacker = true},
	troll_warlord = {id = 95, unlock = 12004, attacker = true},
	venomancer = {id = 40, unlock = 12007},
	snapfire = {id = 128, unlock = 12005, attacker = true},
	void_spirit = {id = 126, unlock = 12011},
	muerta = {id = 138, unlock = 12002, attacker = true},
	ursa = {id = 70, unlock = 12014, attacker = true},
	mars = {id = 129, unlock = 12022, attacker = true},
	windrunner = {id = 21, unlock = 12020, attacker = true},
	keeper_of_the_light = {id = 90, unlock = 12019},
	spirit_breaker = {id = 71, unlock = 12016, attacker = true},
	techies = {id = 105, unlock = 12006},
	marci = {id = 136, unlock = 12009, attacker = true},
	kez = {id = 145, unlock = 12001, attacker = true},
	dazzle = {id = 50, unlock = 12015},
	oracle = {id = 111, unlock = 12018},
	arc_warden = {id = 113, unlock = 12017, attacker = true},
	invoker = {id = 74, unlock = 12008},
	largo = {id = 155, unlock = 12013},
}

local ORDER = {
	"axe", "largo", "shredder", "sniper", "gyrocopter", "crystal_maiden", "legion_commander", "lina", "troll_warlord",
	"mirana", "kunkka", "ursa", "mars", "windrunner", "dark_seer", "hoodwink", "venomancer", "snapfire",
	"void_spirit", "muerta", "keeper_of_the_light", "spirit_breaker", "techies", "marci", "kez",
	"dazzle", "oracle", "arc_warden", "invoker",
}
--#endregion

local GS = (Enum and Enum.GameState) or {}
local STATE_HERO_SELECTION = GS.DOTA_GAMERULES_STATE_HERO_SELECTION or 2
local STATE_STRATEGY = GS.DOTA_GAMERULES_STATE_STRATEGY_TIME or 3
local STATE_GAME_IN_PROGRESS = GS.DOTA_GAMERULES_STATE_GAME_IN_PROGRESS or 5
local STATE_POST_GAME = GS.DOTA_GAMERULES_STATE_POST_GAME or 6
local STATE_DISCONNECT = GS.DOTA_GAMERULES_STATE_DISCONNECT or 7

do
	local list = {}
	for _, name in ipairs(ORDER) do
		list[#list + 1] = {name, "panorama/images/heroes/icons/npc_dota_hero_" .. name .. "_png.vtex_c", true}
	end
	ui.heroes = pick_group:Find("Heroes") or pick_group:MultiSelect("Heroes", list, false)
	ui.heroes:Icon("\u{f0c0}")
	ui.heroes:ForceLocalization(S.heroes)
	ui.heroes:ToolTip(S.heroes_tip)
end

local gc = {
	account = nil,
	known = false,
	level = 0, cogs = 0,
	unlocked = {},
	pending = nil,
	pending_since = 0,
	saved = false,
	asked_at = -100,
}

local pick = {tried = {}, current = nil, since = 0, done = false, ready_sent = false, ready_at = 0}
local post = {in_match_since = nil, saw_in_progress = false, end_seen_at = nil, next_dc = 0, tries = 0, next_ui_scan = 0}

local function now() return os.clock() end

local function json_encode(tbl)
	if not JSON_MOD then return nil end
	if type(JSON_MOD.encode) == "function" then
		local ok, res = pcall(JSON_MOD.encode, JSON_MOD, tbl)
		if ok and type(res) == "string" then return res end
		local ok2, res2 = pcall(JSON_MOD.encode, tbl)
		if ok2 and type(res2) == "string" then return res2 end
	end
	return nil
end

local function json_decode(str)
	if not (JSON_MOD and type(str) == "string" and str ~= "") then return nil end
	if type(JSON_MOD.decode) == "function" then
		local ok, res = pcall(JSON_MOD.decode, JSON_MOD, str)
		if ok and type(res) == "table" then return res end
		local ok2, res2 = pcall(JSON_MOD.decode, str)
		if ok2 and type(res2) == "table" then return res2 end
	end
	return nil
end

local function account_id()
	if gc.account then return gc.account end
	if not (GC and GC.GetSteamID) then return nil end
	local ok, raw = pcall(GC.GetSteamID)
	local steam = ok and math.tointeger(tonumber(raw or "")) or nil
	if steam and steam > 76561197960265728 then
		gc.account = steam - 76561197960265728
	end
	return gc.account
end

local function send_gc(name, body, msg_type, reply)
	if not (protobuf and protobuf.encodeFromJSON and GC and GC.SendMessage) then return false end
	local payload = json_encode(body)
	if not payload then return false end
	local ok, request = pcall(protobuf.encodeFromJSON, name, payload)
	if not (ok and request and request.binary) then return false end
	local ok_s = pcall(GC.SendMessage, request.binary, msg_type, request.size)
	if not ok_s then return false end
	gc.pending, gc.pending_since = reply, now()
	return true
end

local function ask_event_points()
	local account = account_id()
	if not account then return end
	gc.asked_at = now()
	send_gc("CMsgDOTAGetEventPoints", {event_id = EVENT_ID, account_id = account}, MSG.points, MSG.points_reply)
end

local function is_unlocked(name)
	local hero = HEROES[name]
	if not hero then return false end
	if not hero.unlock then return true end
	if not gc.known then return true end -- if GC hasn't replied yet, allow try_pick fallback
	return gc.unlocked[hero.unlock] == true
end

local function hero_order()
	-- Respect exact order of enabled heroes in the MultiSelect widget (incl. drag-reordering if supported)
	local out = {}
	if ui.heroes and ui.heroes.ListEnabled then
		local ok, enabled = pcall(ui.heroes.ListEnabled, ui.heroes)
		if ok and type(enabled) == "table" and #enabled > 0 then
			for _, name in ipairs(enabled) do
				if HEROES[name] then out[#out + 1] = name end
			end
			if #out > 0 then return out end
		end
	end
	for _, name in ipairs(ORDER) do
		if ui.heroes:Get(name) then
			out[#out + 1] = name
		end
	end
	return out
end

local function level_cost(level)
	return LEVEL_BASE + LEVEL_STEP * level
end

local function affordable_levels(level, cogs)
	local n, spent = 0, 0
	while level + n < LEVEL_MAX and spent + level_cost(level + n) <= cogs do
		spent = spent + level_cost(level + n)
		n = n + 1
	end
	return n
end

local function chosen_hero()
	if pick.current then return pick.current end
	local o = hero_order()
	for _, name in ipairs(o) do
		if is_unlocked(name) then return name end
	end
	-- GC data may be stale or partial; the user's ticked list wins over our reconstruction
	if o[1] then return o[1] end
	return "gyrocopter"
end

local function brain_upgrade_stats(hero_name)
	if not (STATS and STATS.view and hero_name) then return nil, nil end
	local npc = "npc_dota_hero_" .. hero_name
	local view = STATS.view(npc)
	local up = view and view.data and view.data.upgrades
	local base = view and view.data and view.data.wr
	if type(up) ~= "table" or (up.players or 0) < 20 then
		local h = STATS.heroes and STATS.heroes[npc]
		local all = type(h) == "table" and h.by_difficulty and h.by_difficulty.all
		if all and type(all.upgrades) == "table" and (all.upgrades.players or 0) > (type(up) == "table" and up.players or 0) then
			up, base = all.upgrades, all.wr
		end
	end
	if type(up) ~= "table" or type(up.rows) ~= "table" or (up.players or 0) < 20 then return nil, nil end
	return up.rows, base or 0.5
end

local function plan_for(hero_name, points)
	local mode = ui.build:Get()
	local attacker = mode == 2 or (mode == 0 and HEROES[hero_name] and HEROES[hero_name].attacker)
	local fallback = PLANS[attacker and "attacker" or "caster"]

	-- In Auto mode (mode == 0), build the tree directly from live dc-build-brain winning upgrade stats
	-- across the 6 verified prerequisite chains (strictly left-to-right per row so GC always accepts it).
	if mode == 0 and points > 0 then
		local rows_data, base_wr = brain_upgrade_stats(hero_name)
		if rows_data then
			local row_names = {"power", "resources", "attack", "spells", "survival", "shop"}
			local node_score = {}
			for _, rname in ipairs(row_names) do
				local rlist = BLESSING_ROWS[rname]
				local cells = type(rows_data[rname]) == "table" and rows_data[rname] or {}
				-- A dump cell that zero players bought used to HARD-BLOCK the rest of the row, which made
				-- the imbalanced 4- (3 cost) and 8-position (6 cost) capstones — the exact picks the author
				-- demands on every line, "8 не качает вообще" — unreachable. Rows stay traversable now:
				-- nodes with dump data dominate normally; data-dead nodes carry a modest default score,
				-- so the chain keeps advancing toward the end-cap nodes the author wants.
				for idx = 1, #rlist do
					local c = cells[idx]
					local rate = nil
					local wr = base_wr
					if type(c) == "table" and type(c.rate) == "number" then
						rate = c.rate
						wr = (type(c.n) == "number" and c.n >= 10 and type(c.wr) == "number") and c.wr or base_wr
					end
					local off_role = (attacker and rname == "spells") or ((not attacker) and rname == "attack")
					local role_mult = (off_role and (rate or 0) < 0.35) and 0.32 or 1.0
					local delta = wr - base_wr
					if delta < -0.14 then delta = -0.14 elseif delta > 0.25 then delta = 0.25 end
					local nkey = rlist[idx]
					local cid = BLESSINGS[nkey] and BLESSINGS[nkey].cost or 1
					-- Imbalance picks the author insists are mandatory: the 3-cost (position 4) and
					-- 6-cost (position 8) end nodes of every chain. Reward them on top of raw data.
					local imbalance = (cid >= 6 and 1.6) or (cid >= 3 and 1.3) or 1.0
					if rate then
						node_score[nkey] = math.max(0.001, math.sqrt(rate) * (1.0 + delta * 2.0) * role_mult * imbalance)
					else
						-- data-dead cell (nobody bought it / dump hole): still purchasable, modest score
						node_score[nkey] = math.max(0.001, 0.38 * role_mult * imbalance)
					end
				end
			end

			local depth = {power = 0, resources = 0, attack = 0, spells = 0, survival = 0, shop = 0}
			local taken_id, ids, used = {}, {}, 0
			-- Greedy lookahead over prefix bundles of 1..4 nodes per row; value = branch data only (rate x winrate delta), no cost boosts
			while used < points do
				local rem = points - used
				local best_row, best_len, best_val, best_cost = nil, 0, 0, 0
				for _, rname in ipairs(row_names) do
					local rlist = BLESSING_ROWS[rname]
					local d0 = depth[rname]
					local row_end = #rlist
					local b_cost, b_sum = 0, 0
					for step = 1, math.min(4, row_end - d0) do
						local nkey = rlist[d0 + step]
						local row = BLESSINGS[nkey]
						if not row then break end
						b_cost = b_cost + row.cost
						if b_cost > rem then break end
						b_sum = b_sum + (node_score[nkey] or 0)
						-- Tiny cost damping (0.12, was 0.35) so 3- and 6-cost imbalance nodes are no longer
						-- priced out of the value-per-point race. Winrate-first value, sqrt popularity.
						local vpp = b_sum / math.pow(b_cost, 0.12)
						if vpp > best_val then
							best_row, best_len, best_val, best_cost = rname, step, vpp, b_cost
						end
					end
				end
				if not best_row or best_val <= 0.001 then break end
				local rlist = BLESSING_ROWS[best_row]
				for step = 1, best_len do
					local nkey = rlist[depth[best_row] + step]
					local row = BLESSINGS[nkey]
					ids[#ids + 1] = row.id
					taken_id[row.id] = true
				end
				depth[best_row] = depth[best_row] + best_len
				used = used + best_cost
			end
			-- Spend any leftover points via fallback plan while preserving strict left-to-right row order
			if used < points then
				local node_pos = {}
				for _, rname in ipairs(row_names) do
					for idx, nkey in ipairs(BLESSING_ROWS[rname]) do
						node_pos[nkey] = {r = rname, i = idx}
					end
				end
				for _, nkey in ipairs(fallback) do
					local row = BLESSINGS[nkey]
					local np = node_pos[nkey]
					if row and np and not taken_id[row.id] and depth[np.r] == np.i - 1 and used + row.cost <= points then
						ids[#ids + 1] = row.id
						taken_id[row.id] = true
						depth[np.r] = np.i
						used = used + row.cost
					end
				end
			end
			if #ids > 0 then
				return ids, used
			end
		end
	end

	local ids, used = {}, 0
	for _, node in ipairs(fallback) do
		local row = BLESSINGS[node]
		if used + row.cost > points then break end
		used = used + row.cost
		ids[#ids + 1] = row.id
	end
	return ids, used
end

local function next_unlock()
	for _, name in ipairs(hero_order()) do
		local hero = HEROES[name]
		if hero and hero.unlock and gc.unlocked[hero.unlock] ~= true then return name end
	end
end

local function upgrade_step()
	if not protobuf then return end
	if gc.pending then
		if now() - gc.pending_since > 6 then gc.pending = nil end
		return
	end
	if not gc.known then
		if now() - gc.asked_at > 8 then ask_event_points() end
		return
	end
	if ui.unlock:Get() and gc.cogs >= UNLOCK_COST then
		local name = next_unlock()
		if name then
			send_gc("CMsgClientToGCDarkCarnivalPurchaseHeroUnlock", {hero_id = HEROES[name].id}, MSG.unlock, MSG.unlock_reply)
			return
		end
	end
	if ui.buy_points:Get() then
		local n = affordable_levels(gc.level, gc.cogs)
		if n > 0 then
			send_gc("CMsgClientToGCDarkCarnivalPurchaseBlessingLevel", {current_level = gc.level, num_levels = n},
				MSG.buy_level, MSG.buy_level_reply)
			return
		end
	end
	if ui.apply:Get() and not gc.saved and gc.level > 0 then
		local ids = plan_for(chosen_hero(), gc.level)
		if #ids > 0 then
			send_gc("CMsgClientToGCDarkCarnivalSaveActivatedBlessings", {blessings = {blessing_ids = ids}}, MSG.save, MSG.save_reply)
		else
			gc.saved = true
		end
	end
end

local function read_points(response)
	if response.event_id ~= EVENT_ID then return end
	local granted, spent = 0, 0
	gc.level, gc.unlocked = 0, {}
	for _, action in ipairs(response.completed_actions or {}) do
		local id, times = action.action_id, action.times_completed or 1
		if id == ACTION_LEVEL then gc.level = times
		elseif id == ACTION_COGS_IN then granted = times
		elseif id == ACTION_COGS_OUT then spent = times
		elseif id and id > ACTION_LEVEL and id < ACTION_LEVEL + 100 then gc.unlocked[id] = true end
	end
	gc.cogs = granted - spent
	gc.known = true
	Log.Write(string.format("[DCAutoplay] " .. S.status_points, math.floor(gc.level), math.floor(gc.cogs)))
end

local function decode(name, msg)
	if not (protobuf and protobuf.decodeToJSON) then return nil end
	local ok, js = pcall(protobuf.decodeToJSON, name, msg.binary_buffer_recv, msg.size)
	if not (ok and js) then return nil end
	return json_decode(js)
end

function autoplay.OnGCMessage(msg)
	if not (msg and msg.binary_buffer_recv) then return true end
	local t = msg.msg_type
	if t == MSG.points_reply then
		local r = decode("CMsgDOTAGetEventPointsResponse", msg)
		if r and r.event_id == EVENT_ID then
			read_points(r)
			if gc.pending == MSG.points_reply then gc.pending = nil end
		end
	elseif t == MSG.buy_level_reply then
		local r = decode("CMsgClientToGCDarkCarnivalPurchaseBlessingLevelResponse", msg)
		gc.pending, gc.known = nil, false
		if r then Log.Write("[DCAutoplay] buy points: " .. tostring(r.result) .. " level " .. tostring(r.blessing_level)) end
	elseif t == MSG.unlock_reply then
		local r = decode("CMsgClientToGCDarkCarnivalPurchaseHeroUnlockResponse", msg)
		gc.pending, gc.known = nil, false
		if r then Log.Write("[DCAutoplay] unlock: " .. tostring(r.result)) end
	elseif t == MSG.save_reply then
		local r = decode("CMsgClientToGCDarkCarnivalSaveActivatedBlessingsResponse", msg)
		gc.pending, gc.saved = nil, true
		if r then Log.Write("[DCAutoplay] save upgrades: " .. tostring(r.result)) end
	end
	return true
end

local function selected_hero_id()
	local player = Players.GetLocal()
	if not player then return 0 end
	local ok, td = pcall(Player.GetTeamData, player)
	return (ok and td and td.selected_hero_id) or 0
end

local function try_pick()
	if pick.done then return end
	if selected_hero_id() > 0 then
		pick.done = true
		return
	end
	-- wait for the engine to register the previous selection instead of re-firing after 2s:
	-- a laggy confirmation used to arrive AFTER the next hero's command landed, booting the
	-- player onto a hero they never ticked ("выбрал одного, пикнулся второй")
	if pick.current and now() - pick.since < 4.5 then return end
	if pick.current then
		pick.tried[pick.current] = true
		-- re-check once before advancing to a different hero
		if selected_hero_id() > 0 then
			pick.done = true
			pick.current = nil
			return
		end
	end
	pick.current = nil
	local order = hero_order()
	local sig = table.concat(order, ",")
	if pick.last_order ~= sig then
		pick.last_order = sig
		Log.Write("[DCAutoplay] Порядок пика: " .. (sig ~= "" and sig or "(пусто)"))
	end
	for pass = 1, 2 do
		for _, name in ipairs(order) do
			if not pick.tried[name] and (pass == 2 or is_unlocked(name)) then
				pick.current, pick.since = name, now()
				gc.saved = false
				Log.Write("[DCAutoplay] Авто-пик героя: " .. name .. (pass == 2 and " (GC-данные неполные — берём по списку галочек)" or ""))
				pcall(Engine.ExecuteCommand, "dota_select_hero npc_dota_hero_" .. name)
				return
			end
		end
	end
end

local READY_BTN_JS = [[
(function(){
	try {
		var root = $.GetContextPanel();
		if (!root) return;
		var isReadyBlocked = function(p) {
			if (!p || !p.IsValid || !p.IsValid()) return true;
			if (p.visible === false || p.enabled === false) return true;
			if ((p.actuallayoutwidth || 0) <= 20 || (p.actuallayoutheight || 0) <= 14) return true;
			if (p.actualopacity !== undefined && p.actualopacity <= 0.1) return true;
			if (p.BHasClass && (p.BHasClass("Disabled") || p.BHasClass("AlreadyReady") || p.BHasClass("IsReady") || p.BHasClass("Ready") || p.BHasClass("Checked") || p.BHasClass("Hidden"))) return true;
			return false;
		};
		var ids = [
			"ReadyUpButton", "ReadyButton", "LockInButton", "LockInHeroButton",
			"SkipIntoGameButton", "ConfirmPickButton", "HeroPickReadyButton",
			"DarkCarnivalReadyButton", "StrategyReadyButton", "ReadyCheckButton",
			"EnterGameButton", "StartGameButton", "PlayButton"
		];
		for (var i = 0; i < ids.length; i++) {
			var p = root.FindChildTraverse ? root.FindChildTraverse(ids[i]) : null;
			if (p && !isReadyBlocked(p)) {
				$.DispatchEvent("Activated", p, "mouse");
				return;
			}
		}
		// Localized EN/RU fallback inside PreGame / CustomUIRoot (after Russian localization patch)
		var badRe = /(cancel|decline|disconnect|leave|abandon|random|repick|suggest|ban|unlock|upgrade|buy|shop|settings|close|back|exit|chat|отмен|отклон|отключ|выйт|покин|случайн|репик|предлож|бан|открыт|разблок|улучш|куп|лавк|настрой|закры|назад|чат|ожидан|не\s+готов)/i;
		var okExact = /^(ready|ready\s*up|i'?m\s*ready|lock\s*in|confirm|confirm\s*pick|skip|enter\s*game|start\s*game|continue|готов[аы]?|к\s*игре\s*готов[аы]?|подтвердить|подтверди|зафиксировать|пропустить|в\s*игру|начать\s*игру|продолжить)!?$/i;
		var skipSub = {'hudchat':1,'scoreboard':1,'minimap_container':1,'combat_events':1,'HeroGrid':1};
		var found = null;
		var walk = function(p, d) {
			if (!p || found || d > 11 || p.visible === false) return;
			var pid = p.id || '';
			if (skipSub[pid] || skipSub[pid.toLowerCase()]) return;
			if (p.actualopacity !== undefined && p.actualopacity <= 0.1) return;
			var pt = p.paneltype || '';
			if (pt === 'Button' || pt === 'TextButton' || pt === 'ToggleButton') {
				if (!isReadyBlocked(p) && !badRe.test(pid)) {
					var lblText = '';
					var collect = function(q, qd) {
						if (!q || qd > 4 || q.visible === false) return;
						if (q.paneltype === 'Label' && q.text) {
							var tx = String(q.text).trim();
							if (tx) lblText = lblText ? (lblText + ' ' + tx) : tx;
						}
						var cn = q.GetChildCount ? q.GetChildCount() : 0;
						for (var j = 0; j < cn; j++) collect(q.GetChild(j), qd + 1);
					};
					collect(p, 0);
					if (lblText && lblText.length <= 28 && !badRe.test(lblText) && okExact.test(lblText)) {
						var lid = pid.toLowerCase();
						if (lid.indexOf('ready') !== -1 || lid.indexOf('lock') !== -1 || lid.indexOf('confirm') !== -1
							|| lid.indexOf('skip') !== -1 || lid.indexOf('start') !== -1 || lid.indexOf('play') !== -1
							|| (p.actuallayoutwidth || 0) >= 90) {
							found = p;
							return;
						}
					}
				}
			}
			var n = p.GetChildCount ? p.GetChildCount() : 0;
			for (var k = 0; k < n; k++) walk(p.GetChild(k), d + 1);
		};
		walk(root, 0);
		if (found) $.DispatchEvent("Activated", found, "mouse");
	} catch (e) {}
})();
]]

local function send_ready()
	pcall(Engine.ExecuteCommand, "skip_into_game")
	if not (Panorama and Panorama.GetPanelByName and Engine and Engine.RunScript) then return end
	local ok_h, hud = pcall(Panorama.GetPanelByName, "DotaHud", false)
	if ok_h and hud then
		pcall(Engine.RunScript, READY_BTN_JS, hud)
	end
	local ok_c, cur = pcall(Panorama.GetPanelByName, "CustomUIRoot", false)
	if ok_c and cur and cur ~= hud then
		pcall(Engine.RunScript, READY_BTN_JS, cur)
	end
end

local function reset_post()
	post.in_progress_since = nil
	post.saw_in_progress = false
	post.saw_zero_end_time = false
	post.end_seen_at = nil
	post.next_dc = 0
	post.tries = 0
end

local function in_mode()
	return Engine.GetLevelNameShort() == "camp"
end

local was_selecting = false
local manual = false

function autoplay.OnFrame()
	local t = now()
	if STATS and STATS.load_hero and t >= (gc.stats_next or 0) then
		gc.stats_next = t + 5.0
		STATS.load_index()
		local ch = chosen_hero()
		if ch then STATS.load_hero("npc_dota_hero_" .. ch) end
	end
	if manual then
		upgrade_step()
		if gc.saved and not gc.pending then manual = false end
	end
	if not in_mode() then
		was_selecting = false
		reset_post()
		post.match_id = nil
		return
	end
	local ok_ig, in_game = pcall(Engine.IsInGame)
	in_game = (ok_ig and in_game == true)
	local ok_st, state = pcall(GameRules.GetGameState)
	state = ok_st and state or 0

	if in_game then
		local ok_mid, mid = pcall(function() return GameRules.GetMatchID and GameRules.GetMatchID() or 0 end)
		if ok_mid and mid and mid ~= 0 and post.match_id ~= mid then
			post.match_id = mid
			reset_post()
		end
		local ok_et, end_t = pcall(function() return GameRules.GetGameEndTime and GameRules.GetGameEndTime() or 0 end)
		end_t = (ok_et and type(end_t) == "number") and end_t or 0

		if state == STATE_GAME_IN_PROGRESS then
			if not post.saw_in_progress then
				post.saw_in_progress = true
				post.in_progress_since = t
			end
			if end_t <= 0 then
				post.saw_zero_end_time = true
			end
		end

		-- Fast post-game disconnect (ONLY after real GAME_IN_PROGRESS >= 15s and true POST_GAME transition!
		-- Never checks GetServerGameState() [can be SIGNONSTATE_FULL=6] or hidden opacity:0 HUD containers.)
		if not post.dc_w then post.dc_w = PAGES.find(PAGES.autoplay, "Auto-Leave", "Auto Disconnect End") end
		if not post.sp_w then post.sp_w = PAGES.find(PAGES.autoplay, "Self-Play", "Enable") end
		local want_dc = post.dc_w and post.dc_w:Get() and (not post.sp_w or post.sp_w:Get())
		if want_dc and post.saw_in_progress and post.in_progress_since and (t - post.in_progress_since >= 15) then
			local by_state = (state == STATE_POST_GAME)
			local by_end_t = (post.saw_zero_end_time and end_t > 1
				and state ~= STATE_GAME_IN_PROGRESS
				and state ~= STATE_HERO_SELECTION
				and state ~= STATE_STRATEGY)
			if by_state or by_end_t then
				post.end_seen_at = post.end_seen_at or t
				if not post.del_w then post.del_w = PAGES.find(PAGES.autoplay, "Auto-Leave", "End Disconnect Delay") end
				local delay = (post.del_w and post.del_w:Get()) or 3
				if t - post.end_seen_at >= delay and t >= (post.next_dc or 0) and post.tries < 3 then
					post.next_dc = t + 4.5
					post.tries = post.tries + 1
					Log.Write(string.format("[DCAutoplay] Матч завершён (state=%s, end_t=%.1f, why=%s) — быстрый disconnect (попытка %d/3).",
						tostring(state), end_t, by_state and "POST_GAME" or "end_time", math.floor(post.tries)))
					pcall(Engine.ExecuteCommand, "disconnect")
				end
				return
			else
				post.end_seen_at = nil
			end
		else
			post.end_seen_at = nil
		end
	else
		reset_post()
	end

	-- Hero select, upgrades & Ready Up
	local selecting = state == STATE_HERO_SELECTION or state == STATE_STRATEGY
	if selecting and not was_selecting then
		gc.known, gc.saved, gc.pending = false, false, nil
		pick.tried, pick.current, pick.done, pick.ready_sent, pick.ready_at, pick.ready_tries = {}, nil, false, false, 0, 0
		pick.last_state = state
	elseif selecting and pick.last_state ~= state then
		-- Transition HERO_SELECTION -> STRATEGY: allow immediate Ready Up click again on the Strategy screen!
		pick.last_state = state
		pick.ready_sent, pick.ready_at, pick.ready_tries = false, 0, 0
	end
	was_selecting = selecting
	if not selecting then return end

	if ui.apply:Get() or ui.buy_points:Get() or ui.unlock:Get() then
		upgrade_step()
	end
	if state == STATE_HERO_SELECTION and ui.auto_pick:Get() and (gc.known or t - gc.asked_at > 4) then
		try_pick()
	end
	if ui.ready:Get() and selected_hero_id() > 0 then
		local upgrades_busy = protobuf ~= nil and ((ui.apply:Get() and not gc.saved and gc.level > 0 and t - gc.asked_at < 12) or gc.pending ~= nil)
		if not upgrades_busy then
			if not pick.ready_sent then
				pick.ready_sent = true
				pick.ready_at = t
				pick.ready_tries = 1
				Log.Write("[DCAutoplay] Герой выбран — жмём Ready Up (skip_into_game + UI).")
				send_ready()
			elseif (pick.ready_tries or 0) < 8 and t - (pick.ready_at or 0) >= 3.0 then
				pick.ready_at = t
				pick.ready_tries = (pick.ready_tries or 0) + 1
				send_ready()
			end
		end
	end
end

function autoplay.OnGameEnd()
	reset_post()
	post.match_id = nil
	was_selecting = false
end

ui.apply_now:SetCallback(function()
	gc.known, gc.saved, gc.pending = false, false, nil
	manual = true
	ask_event_points()
end)

return autoplay
