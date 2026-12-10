--#region Value
-- the shop's default augment price per level, for augments that come without a visible premium
local LEVEL_GOLD = {[1] = 260, [2] = 500, [3] = 820, [4] = 1180, [5] = 1600, [6] = 2100, [7] = 2650, [8] = 3300}
local TIER_GOLD = {S = 3000, A = 2200, B = 1500, C = 900, D = 400}
local TOOL_GOLD = {
	item_dark_carnival_socket_tool_upgrade = 700, item_dark_carnival_socket_tool_duplicate = 900,
	item_dark_carnival_socket_tool_extract = 150,
}

-- what an augment line changes, as a multiplier: extra levels, damage and hits beat mana and range
local LINE_KINDS = {
	{0.45, {"PROJECTILE SPEED", "MISSILE SPEED", "СКОРОСТЬ СНАРЯД", "СКОРОСТИ СНАРЯД"}},
	{0.45, {"MOVESPEED", "MOVE SPEED", "MOVEMENT SPEED", "СКОРОСТЬ ПЕРЕДВ", "СКОРОСТИ ПЕРЕДВ"}},
	{1.5, {"LEVEL", "УРОВ"}},
	{1.35, {"WARD DAMAGE", "TOTEM DAMAGE", "УРОН ТОТЕМ", "УРОН ВАРД", "DPS", "DAMAGE PER SECOND", "УРОН В СЕК", "ПЕРИОДИЧЕСК"}},
	{1.3, {"DAMAGE", "УРОН", "CRIT", "КРИТ", "SPELL AMP", "УСИЛЕН"}},
	{1.25, {"COOLDOWN", "ПЕРЕЗАР", "TICK", "ИНТЕРВАЛ"}},
	{1.15, {"LIFESTEAL", "ВАМП", "HEAL", "ЛЕЧЕН", "HEALTH", "ЗДОРОВ", "ARMOR", "БРОН", "SHIELD", "БАРЬЕР", "ЩИТ"}},
	{1.1, {"ATTACK SPEED", "СКОРОСТЬ АТАК"}},
	{0.85, {"SLOW", "STUN", "ROOT", "ЗАМЕДЛ", "ОГЛУШ", "ОЦЕПЕН"}},
	-- more hits: plural words only, so "MISSILE SLOW" doesn't read as extra missiles
	{1.35, {"TARGETS", "STRIKES", "ROCKETS", "MISSILES", "PROJECTILES", "CHARGES", "COUNT", "ADDITIONAL", "EXTRA", "BOUNCES", "SPLITS",
		"ЦЕЛЕЙ", "УДАРОВ", "РАКЕТ", "СНАРЯДОВ", "ЗАРЯДОВ", "ДОПОЛНИТ", "ОТСКОК"}},
	{1.05, {"RADIUS", "AREA", "AOE", "РАДИУС", "ОБЛАСТ"}},
	{0.92, {"DURATION", "ДЛИТ"}},
	{0.65, {"CAST RANGE", "RANGE", "ДАЛЬН"}},
	{0.45, {"MANA", "МАН"}},
}

-- stat lines, for eldritch penalties: priced like the shop prices that stat
local LINE_STATS = {
	{"attack_speed", {"ATTACK SPEED", "СКОРОСТЬ АТАК"}},
	{"damage", {"DAMAGE", "УРОН"}},
	{"ms", {"MOVE", "ПЕРЕДВИЖ"}},
	{"hp", {"HEALTH", "ЗДОРОВ"}},
	{"mana", {"MANA", "МАН"}},
	{"spell_amp", {"SPELL AMP", "УСИЛЕН"}},
	{"str", {"STRENGTH", "СИЛ"}},
	{"agi", {"AGILITY", "ЛОВК"}},
	{"int", {"INTELL", "ИНТЕЛЛ"}},
	{"all", {"ALL", "ВСЕ"}},
	{"gold_cost", {"COST", "СТОИМ", "ЦЕН"}},
}

local function round(x)
	return math.floor(x + 0.5)
end

local function line_factor(line)
	local up = upper(line)
	for _, entry in ipairs(LINE_KINDS) do
		for _, word in ipairs(entry[2]) do
			if up:find(word, 1, true) then return entry[1] end
		end
	end
	return 0.9
end

local function line_gold(line, prof)
	local up = upper(line)
	local n = tonumber(up:match("(%d+%.?%d*)")) or 0
	for _, entry in ipairs(LINE_STATS) do
		for _, word in ipairs(entry[2]) do
			if up:find(word, 1, true) then
				-- a percent on shop prices, roughly what it costs over the rest of a run
				if entry[1] == "gold_cost" then return n * 60 end
				return n * (GOLD_PER[entry[1]] or 50) * (prof.w[entry[1]] or 0.8)
			end
		end
	end
	return n * 20
end

-- Smart build evaluation namespace (single local forward-declared above to stay well under Lua 5.4's 200-local cap)
B = {
	_pvalid = function(p) return p ~= nil and (p:IsValid() and true or false) end,
	_pbounds = function(p)
		if not p or not p:IsValid() then return nil end
		return p:GetBounds()
	end,
	_pfind = function(root, id) return root:FindChildTraverse(id) end,
	_ptext = function(p)
		if p:GetPanelType() == "Label" then return p:GetText() end
		return nil
	end,
	_pchild_cnt = function(p) return p:GetChildCount() end,
	_pchild_at = function(p, i) return p:GetChild(i) end,
	_pvis = function(p) return p:IsVisible() end,
	_pclass = function(p, cls) return p:HasClass(cls) end,
	_pid = function(p) return p:GetID() end,
	_pparent = function(p) return p:GetParent() end,
	NEVER_BUY = {
		item_flask = true, item_clarity = true, item_tango = true, item_tango_single = true,
		item_enchanted_mango = true, item_faerie_fire = true, item_blood_grenade = true,
		item_smoke_of_deceit = true, item_dust = true, item_ward_observer = true,
		item_ward_sentry = true, item_ward_dispenser = true, item_branches = true,
		item_tpscroll = true, item_famango = true, item_great_famango = true,
		item_greater_famango = true, item_bottle = true,
		item_rapier = true, item_caster_rapier = true,
		-- Eul's / Wind Waker are dodge-only items disabled in Self-Play/Combo (never pressed without an external dodger)
		item_cyclone = true, item_wind_waker = true,
		item_recipe_cyclone = true, item_recipe_wind_waker = true,
	},
	EARLY_JUNK = {
		item_null_talisman = true, item_wraith_band = true, item_bracer = true, item_soul_ring = true,
		item_orb_of_corrosion = true, item_magic_wand = true, item_magic_stick = true,
		item_urn_of_shadows = true, item_falcon_blade = true, item_blight_stone = true,
		item_buckler = true, item_headdress = true, item_ring_of_basilius = true,
		item_dc_fairy_trinket = true, item_dc_keen_optic = true, item_quelling_blade = true,
		item_wind_lace = true, item_infused_raindrop = true, item_fluffy_hat = true,
		item_crown = true, item_diadem = true, item_cloak = true, item_ring_of_protection = true,
		item_gauntlets = true, item_slippers = true, item_mantle = true, item_circlet = true,
		item_sobi_mask = true, item_ring_of_regen = true, item_orb_of_venom = true,
		item_orb_of_frost = true, item_pers = true,
	},
	STANDALONE_NO_PARTS = {
		item_blink = true, item_ghost = true, item_glimmerdark_shield = true,
		item_guardian_shell = true, item_stonework_pendant = true, item_stony_coat = true,
		item_gravel_foot = true, item_carapace_of_qaldin = true, item_preserved_skull = true,
		item_sign_of_the_arachnid = true, item_ice_dragon_maw = true, item_ambient_sorcery = true,
		item_bogduggs_cudgel = true, item_bogduggs_lucky_femur = true,
		item_dagon_2 = true, item_dagon_3 = true, item_dagon_4 = true, item_dagon_5 = true,
	},
	-- High-WR core sustain/tank items ONLY (pure support auras moved to SUPPORT_AURA so builder stops forcing support gear)
	SURVIVAL = {
		item_satanic = true, item_heart = true, item_skadi = true, item_black_king_bar = true,
		item_shivas_guard = true, item_octarine_core = true, item_bloodstone = true,
		item_assault = true, item_sange_and_yasha = true, item_kaya_and_sange = true,
		item_ristuls_devotion = true, item_consecrated_wraps = true, item_dc_giants_ring = true,
		item_eternal_shroud = true, item_berserkers_sabatons = true,
		item_slippers_of_the_abyss = true, item_treads_of_ermacor = true,
		item_dc_boots_of_bearing = true, item_dc_paladin_sword = true,
		item_vampire_fangs = true, item_lifesteal = true,
		item_sange = true, item_soul_booster = true,
	},
	-- Pure support / defensive aura items penalized unless explicitly in this hero's dc-build-brain core build_path (>=30% winners)
	SUPPORT_AURA = {
		item_mekansm = true, item_pavise = true, item_solar_crest = true, item_vladmir = true,
		item_glimmer_cape = true, item_pipe = true, item_crimson_guard = true,
		item_holy_locket = true, item_urn_of_shadows = true, item_spirit_vessel = true,
		item_medallion_of_courage = true, item_headdress = true, item_buckler = true,
		item_ring_of_basilius = true, item_force_staff = true, item_aeon_disk = true,
		item_lotus_orb = true, item_sphere = true, item_blade_mail = true,
		item_rod_of_atos = true, item_vanguard = true, item_dc_trickster_cloak = true,
		item_guardian_greaves = true, item_ancient_janggo = true, item_shadow_amulet = true,
	},
	swap_tried = {},
	swap_disabled = false,
	swap_next = 0,
	sockets_full_sig = nil,
}

function B.clamp(x, lo, hi)
	if x < lo then return lo end
	if x > hi then return hi end
	return x
end

function B.stats_view()
	local hero = Heroes.GetLocal()
	return hero and STATS.view(NPC.GetUnitName(hero)) or nil
end

function B.item_cost(name, fallback)
	local d = name and ITEM_DATA[name]
	if not d then return fallback or 0 end
	if d.c and d.c > 0 then return d.c end
	local sum = 0
	for _, p in ipairs(d.parts or {}) do
		local pd = ITEM_DATA[p]
		if pd and pd.c and pd.c > 0 then sum = sum + pd.c end
	end
	return sum > 0 and sum or (fallback or 0)
end

B.SEMI_COMPONENTS = {
	item_soul_booster = true, item_pers = true, item_oblivion_staff = true,
	item_cornucopia = true, item_headdress = true, item_buckler = true,
	item_ring_of_basilius = true, item_voodoo_mask = true, item_pavise = true,
}

B.KEY_RAW_COMPONENTS = {
	item_point_booster = true, item_vitality_booster = true, item_energy_booster = true,
	item_tiara_of_selemene = true, item_relic = true, item_mystic_staff = true,
	item_reaver = true, item_eagle = true, item_hyperstone = true,
	item_platemail = true, item_talisman_of_evasion = true, item_demon_edge = true,
	item_mithril_hammer = true, item_ultimate_orb = true, item_lifesteal = true,
	item_ogre_axe = true, item_blade_of_alacrity = true, item_staff_of_wizardry = true,
	item_diadem = true, item_claymore = true, item_broadsword = true,
	item_javelin = true, item_blitz_knuckles = true, item_helm_of_iron_will = true,
}

function B.is_raw_component(name)
	local d = name and ITEM_DATA[name]
	if not d then return false end
	return (not d.parts or #d.parts == 0) and not B.STANDALONE_NO_PARTS[name] and not d.boots
end

function B.is_semi_component(name)
	return B.is_raw_component(name) or (name ~= nil and B.SEMI_COMPONENTS[name] == true)
end

function B.same_item(a, b)
	if not a or not b then return false end
	if a == b then return true end
	return a:gsub("^item_dc_", "item_") == b:gsub("^item_dc_", "item_")
end

function B.same_count(counts, name)
	if not (counts and name) then return 0 end
	local n = counts[name] or 0
	if n > 0 then return n end
	for k, cnt in pairs(counts) do
		if cnt > 0 and B.same_item(k, name) then return cnt end
	end
	return 0
end

function B.is_part_of(part, parent, depth)
	depth = depth or 1
	if depth > 4 or not (part and parent) then return false, nil end
	local d = ITEM_DATA[parent]
	if not (d and d.parts) then return false, nil end
	for _, p in ipairs(d.parts) do
		if B.same_item(p, part) then return true, depth end
	end
	if depth < 4 then
		for _, p in ipairs(d.parts) do
			if not p:find("^item_recipe_") then
				local ok, found_d = B.is_part_of(part, p, depth + 1)
				if ok then return true, found_d end
			end
		end
	end
	return false, nil
end

function B.plan_index(name)
	local list = plan().items or {}
	for i, it in ipairs(list) do
		if B.same_item(it, name) then return i end
	end
	return nil
end

function B.path_step(v, name)
	if not (v and v.path and name) then return nil end
	if v.path[name] then return v.path[name] end
	for k, step in pairs(v.path) do
		if B.same_item(k, name) then return step end
	end
	return nil
end

function B.smart_step(v, name)
	if not (v and v.smart_core and name) then return nil end
	if v.smart_core[name] then return v.smart_core[name] end
	for k, st in pairs(v.smart_core) do
		if B.same_item(k, name) then return st end
	end
	return nil
end

function B.item_stat(v, name)
	if not (v and v.items and name) then return nil end
	if v.items[name] then return v.items[name] end
	for k, it in pairs(v.items) do
		if B.same_item(k, name) then return it end
	end
	return nil
end

function B.best_t3_boot_wr(v)
	if not (v and v.items) then return nil, nil end
	local games = (v.data and v.data.games) or 0
	local bwr = (v.data and v.data.wr) or 0.5
	local min_n = math.max(25, math.floor(games * 0.05))
	local best_sc, best_wr, best_nm = nil, nil, nil
	for nm, it in pairs(v.items) do
		local id = ITEM_DATA[nm]
		local n = it.n or 0
		local rate = it.rate or 0
		if id and id.boots and B.item_cost(nm, 0) >= 2400 and n >= min_n and rate >= 0.08 and it.wr then
			local post_wr = (it.wr * n + bwr * 80.0) / (n + 80.0)
			local sc = post_wr + math.min(rate, 0.50) * 0.08
			if (not best_sc) or sc > best_sc then
				best_sc, best_wr, best_nm = sc, post_wr, nm
			end
		end
	end
	return best_wr, best_nm
end

function B.core_part_of(name, v, counts)
	local best_parent, best_share, best_depth, best_boot = nil, 0, 99, false
	-- Track best owned T2/T3 boots so we NEVER chase a second competing boot branch!
	local owned_boot_name, owned_boot_c = nil, 0
	for on, cnt in pairs(counts or {}) do
		if cnt > 0 then
			local od = ITEM_DATA[on]
			if od and od.boots then
				local oc = B.item_cost(on, 0)
				if oc > owned_boot_c then owned_boot_name, owned_boot_c = on, oc end
			end
		end
	end
	local function consider(cname, sh)
		if B.same_count(counts, cname) > 0 then return end
		local ok, depth = B.is_part_of(name, cname, 1)
		if not ok then return end
		local cd = ITEM_DATA[cname]
		local is_boot = cd and cd.boots == true or false
		-- If we already own T2/T3 boots (>= 900g, e.g. Arcane Boots), ONLY treat a boot parent as a core upgrade
		-- if it actually upgrades OUR current boots (e.g. Arcane Boots -> Guardian Greaves), NOT Tranquils -> Bearing!
		if is_boot and owned_boot_c >= 900 and owned_boot_name and not B.is_part_of(owned_boot_name, cname, 1) then
			return
		end
		-- Prefer direct (depth 1) components over nested (depth 2-3), and T3 boot upgrades slightly on tie
		local eff = sh * (depth == 1 and 1.0 or (depth == 2 and 0.62 or 0.40)) + (is_boot and 0.08 or 0)
		local cur_eff = best_share * (best_depth == 1 and 1.0 or (best_depth == 2 and 0.62 or 0.40)) + (best_boot and 0.08 or 0)
		if not best_parent or eff > cur_eff then
			best_parent, best_share, best_depth, best_boot = cname, sh, depth, is_boot
		end
	end
	local has_brain = v and v.data and (v.data.games or 0) >= 20
	local bwr = (v and v.data and v.data.wr) or 0.5
	if v and v.path then
		for cname, step in pairs(v.path) do
			consider(cname, step.share or 0.35)
		end
	end
	if v and v.smart_core then
		for cname, sc in pairs(v.smart_core) do
			if (sc.rank or 99) <= 9 and (sc.rate or 0) >= 0.08 and B.item_cost(cname, 0) >= 2200 then
				local supp_skip = B.SUPPORT_AURA[cname]
					and not (v.path and B.path_step(v, cname))
					and not ((sc.rank or 99) <= 3 and (sc.rate or 0) >= 0.16 and (sc.delta or 0) >= 0.07)
				if not supp_skip then
					-- Weight heavily by real pickrate so high-usage core items dominate over niche win-more items
					local eff_sh = math.max(0.20, (sc.rate or 0) * 1.10 + B.clamp((sc.safe_delta or sc.delta or 0) * 1.10, 0.02, 0.22) - ((sc.rank or 1) - 1) * 0.018)
					consider(cname, eff_sh)
				end
			end
		end
	end
	if v and v.items then
		local games_v = (v.data and v.data.games) or 0
		local min_inum = math.max(22, math.floor(games_v * 0.05))
		for cname, it in pairs(v.items) do
			local irate = it.rate or 0
			local inum = it.n or 0
			local iwr = it.wr
			local delta = iwr and ((iwr - bwr) * (inum / (inum + 80.0))) or 0
			-- Ignore low-WR trap items & tiny-sample / low-pickrate outliers
			local supp_skip = B.SUPPORT_AURA[cname] and not (v.path and B.path_step(v, cname))
			if not supp_skip and B.item_cost(cname, 0) >= 2200 and inum >= min_inum
				and irate >= 0.10 and delta >= 0.015 then
				local eff_sh = irate + B.clamp(delta * 0.95, 0, 0.22)
				consider(cname, eff_sh)
			end
		end
	end
	-- When live dc-build-brain stats exist, HERO_PLAN acts as a light tie-breaker/fallback (never overriding real replay cores!).
	-- When offline / thin sample, HERO_PLAN carries full weight.
	for i, cname in ipairs(plan().items or {}) do
		local supp_skip = has_brain and B.SUPPORT_AURA[cname] and not (v and v.path and B.path_step(v, cname))
		if not supp_skip then
			local sh = has_brain
				and math.max(0.14, 0.28 - (i - 1) * 0.025)
				or math.max(0.28, 0.52 - (i - 1) * 0.04)
			consider(cname, sh)
		end
	end
	return best_parent, best_share, best_depth, best_boot
end

-- True when we already own a sibling component of `name` that builds into an unowned target item
-- (e.g. own Tranquil Boots + offered Drum of Endurance -> Boots of Bearing, or Arcane Boots + Mekansm -> Greaves).
-- Removed in Dota 2 Patch 7.42 (kept in ITEM_DATA only for safe reference, never suggested as upgrades)
B.REMOVED_742 = {
	item_javelin = true,
	item_helm_of_the_overlord = true,
}

-- Detailed sibling/pair upgrade analyzer for 2+ component recipes (including Patch 7.42 recipes such as
-- Veil of Discord + Soul Booster -> Bloodstone, Phylactery + Force Staff -> Caduceus,
-- Vladmir + Splintmail + Voodoo Mask -> Ristul's Devotion, Meteor Hammer + Ultimate Orb -> Starforge,
-- Kaya/Sange/Yasha combos, Soul Booster + Tiara -> Octarine Core, Arcane Boots + Mekansm -> Greaves, etc.).
-- Returns: parent_name, auto_completes (true = 0 recipe & all other parts owned -> instant combine, 0 extra slots!),
--          owned_sibling_name, missing_non_recipe_after_buy
-- Identify the hero's committed T2/T3 boot branch so pure boot-upgrade siblings never mix across branches
-- (e.g. Arcane Boots + Drums of Endurance, where Drums only upgrades with Tranquil Boots into Boots of Bearing).
B.BOOT_SIBLING_BRANCH = {
	item_ancient_janggo = "tranquil",
	item_mekansm = "arcane",
	item_dc_vambrace = "treads",
}
function B.owned_boot_branch(counts)
	if not counts then return nil, false end
	for on, cnt in pairs(counts) do
		if cnt > 0 then
			if on == "item_guardian_greaves" or on == "item_boots_of_bearing" or on == "item_dc_boots_of_bearing"
				or on == "item_berserkers_sabatons" or on == "item_slippers_of_the_abyss"
				or on == "item_treads_of_ermacor" or on == "item_dc_force_boots" or on == "item_travel_boots_2" then
				return "t3_done", true
			end
		end
	end
	for on, cnt in pairs(counts) do
		if cnt > 0 then
			if on == "item_arcane_boots" then return "arcane", false end
			if on == "item_tranquil_boots" or on == "item_dc_tranquil_boots" then return "tranquil", false end
			if on == "item_phase_boots" then return "phase", false end
			if on == "item_power_treads" then return "treads", false end
			if on == "item_travel_boots" then return "travel", false end
		end
	end
	return nil, false
end
function B.is_wrong_boot_sibling(name, branch)
	if not branch or not name then return false end
	local req = B.BOOT_SIBLING_BRANCH[name]
	if not req then return false end
	return branch == "t3_done" or branch ~= req
end

function B.pair_upgrade_info(name, counts, v)
	if not (name and counts) then return nil, false, nil, 0 end
	local is_raw = B.is_raw_component(name)
	-- Allow raw components ONLY when they are significant (>= 650g / KEY_RAW_COMPONENTS, e.g. Tiara, Mystic Staff,
	-- Demon Edge, Ultimate Orb, Splintmail, Voodoo Mask, Quarterstaff) pairing with a real non-raw owned item!
	local self_c = B.item_cost(name, 0)
	if is_raw and not (B.KEY_RAW_COMPONENTS and B.KEY_RAW_COMPONENTS[name]) and self_c < 650 then
		return nil, false, nil, 0
	end
	-- Track best owned T2/T3 boots so we never pair into a competing boot branch
	local owned_boot, owned_boot_c = nil, 0
	for on, cnt in pairs(counts) do
		if cnt > 0 then
			local od = ITEM_DATA[on]
			if od and od.boots then
				local oc = B.item_cost(on, 0)
				if oc > owned_boot_c then owned_boot, owned_boot_c = on, oc end
			end
		end
	end
	local function eval_parent(cname)
		if not cname or B.NEVER_BUY[cname] or B.EARLY_JUNK[cname] or B.REMOVED_742[cname] then return false end
		if cname == "item_trident" and ITEM_DATA.item_dc_trident then return false end
		if B.same_count(counts, cname) > 0 then return false end
		local d = ITEM_DATA[cname]
		if not (d and d.parts and #d.parts >= 2) then return false end
		if d.boots and owned_boot_c >= 900 and owned_boot and not B.is_part_of(owned_boot, cname, 1) then
			return false
		end
		-- Copy counts so duplicate parts (e.g. 2x Ultimate Orb in Skadi) are matched accurately
		local rem = {}
		for k, cnt in pairs(counts) do if cnt > 0 then rem[k] = cnt end end
		local matched_self = false
		local has_real_sib, best_sib, best_sib_c = false, nil, 0
		local missing_other, has_recipe = 0, false
		for _, p in ipairs(d.parts) do
			if p:find("^item_recipe_") then
				has_recipe = true
			elseif not matched_self and B.same_item(p, name) then
				matched_self = true
			else
				local found_k = nil
				for ok, ocnt in pairs(rem) do
					if ocnt > 0 and B.same_item(ok, p) then found_k = ok; break end
				end
				if found_k then
					rem[found_k] = rem[found_k] - 1
					local pc = B.item_cost(p, 0)
					if not B.is_raw_component(p) and pc >= 900 then
						has_real_sib = true
						if pc > best_sib_c then best_sib, best_sib_c = p, pc end
					end
				else
					missing_other = missing_other + 1
				end
			end
		end
		if not (matched_self and has_real_sib) then return false end
		-- For raw sibling components, require it to be the FINAL missing non-recipe piece (no hoarding raw parts!)
		if is_raw and missing_other > 0 then return false end
		local auto_comb = (missing_other == 0) and (not has_recipe)
		return true, auto_comb, best_sib, missing_other, (d.c or B.item_cost(cname, 0)), best_sib_c
	end
	local has_brain = v and v.data and (v.data.games or 0) >= 20
	local bwr = (v and v.data and v.data.wr) or 0.5
	local best_p, best_auto, best_sib, best_miss, best_rank = nil, false, nil, 99, -1
	local function consider(cname, tier_score)
		local ok, auto_comb, sib, miss, pc = eval_parent(cname)
		if not ok then return end
		-- Strongly prefer instant auto-combining upgrades (e.g. Veil + Soul Booster -> Bloodstone)
		local rk = tier_score + (auto_comb and 4000 or 0) - miss * 600 + (pc or 0) * 0.05
		if rk > best_rank then
			best_p, best_auto, best_sib, best_miss, best_rank = cname, auto_comb, sib, miss, rk
		end
	end
	if v and v.path then
		for cname in pairs(v.path) do consider(cname, 3000) end
	end
	if v and v.smart_core then
		for cname, sc in pairs(v.smart_core) do
			local supp_skip = B.SUPPORT_AURA[cname] and not (v.path and B.path_step(v, cname))
			if not supp_skip and (sc.rank or 99) <= 10 then
				consider(cname, 2600 - (sc.rank or 1) * 40)
			end
		end
	end
	if v and v.items then
		for cname, it in pairs(v.items) do
			local supp_skip = B.SUPPORT_AURA[cname] and not (v.path and B.path_step(v, cname))
			local delta = it.wr and (it.wr - bwr) * ((it.n or 0) / ((it.n or 0) + 30)) or 0
			if not supp_skip and (it.n or 0) >= 8 and (it.rate or 0) >= 0.05 and delta >= -0.04 then
				consider(cname, 2000 + (it.rate or 0) * 400)
			end
		end
	end
	for _, cname in ipairs(plan().items or {}) do
		local supp_skip = has_brain and B.SUPPORT_AURA[cname] and not (v and v.path and B.path_step(v, cname))
		if not supp_skip then consider(cname, 1800) end
	end
	-- Universal Patch 7.42 recipe fallback: if we ALREADY bought a mid-tier item (e.g. Veil of Discord 1700g),
	-- ALWAYS recognize its real endgame upgrade (e.g. Bloodstone 4700g = Veil + Soul Booster, Caduceus, Ristul's,
	-- Starforge, Skypiercer, K&S/S&Y/Y&K) even when old replay stats predate the 7.42 recipe rework!
	if not best_p then
		for cname, pd in pairs(ITEM_DATA) do
			local pc = (pd and pd.c) or 0
			if pd and pd.parts and pc >= 3400 and not (B.SUPPORT_AURA[cname] and not (v and v.path and B.path_step(v, cname))) then
				local ok, auto_comb, sib, miss, _, sib_c = eval_parent(cname)
				if ok and (auto_comb or (miss == 0 and (sib_c or 0) >= 1200 and pc >= (sib_c or 0) + 1200)) then
					consider(cname, 1000)
				end
			end
		end
	end
	return best_p, best_auto, best_sib, best_miss
end

function B.owned_pair_upgrade(name, counts, v)
	local p, auto_comb, sib, miss = B.pair_upgrade_info(name, counts, v)
	return p, auto_comb, sib, miss
end

-- Replay-driven multiplier aligning auto-buy with dc-build-brain advice + HERO_PLAN + survivability
function B.build_mult(name, v, counts, free_slots, surv_owned, prof, fallback_cost, is_upgrade, consumed_max_c, base_worth)
	if not name or B.NEVER_BUY[name] then return 0, "banned", false end
	if B.same_count(counts, name) > 0 then return 0.25, "copy", false end
	local d = ITEM_DATA[name]
	local c = B.item_cost(name, fallback_cost)
	local raw_comp = B.is_raw_component(name)
	local parent, pshare, pdepth, is_boot_parent = B.core_part_of(name, v, counts)
	local pair_parent, pair_auto_bm = B.owned_pair_upgrade(name, counts, v)
	if pair_parent and not parent then
		parent, pshare, pdepth = pair_parent, pair_auto_bm and 0.55 or 0.45, 1
		is_boot_parent = ITEM_DATA[pair_parent] and ITEM_DATA[pair_parent].boots == true or false
	end
	if pair_auto_bm then is_upgrade = true end
	local pidx = B.plan_index(name)
	local is_core = false
	local best_boot_c = 0

	-- Track best owned boots; allow a boot that directly builds into a much stronger guided T3 boot
	if counts then
		for owned_name, cnt in pairs(counts) do
			if cnt > 0 then
				local od = ITEM_DATA[owned_name]
				if od and od.boots then
					best_boot_c = math.max(best_boot_c, B.item_cost(owned_name, 0))
				end
			end
		end
	end
	-- Hard-reject a second pair of T2/T3 boots when we already own T2/T3 boots (>= 900g) unless directly upgrading OUR boots!
	if d and d.boots and best_boot_c >= 900 and not is_upgrade then
		return 0.25, "dup_boots", false
	end
	if d and d.boots and best_boot_c >= 1300 and c <= best_boot_c + 800 then
		local builds_t3_boot = is_boot_parent and pdepth == 1 and parent and B.item_cost(parent, 0) >= best_boot_c + 1200
		if not builds_t3_boot then
			return 0.30, "sidegrade_boots", false
		end
	end
	-- Boot-branch coherence (Drums -> Boots of Bearing, Mekansm -> Guardian Greaves, Vambrace -> Treads of Ermacor):
	-- Reject dead-end boot-only siblings that belong to a DIFFERENT boot branch than the T2/T3 boots we already own,
	-- and avoid buying conflicting T2 boots when we already bought Drums/Mekansm/Vambrace first!
	local boot_branch = B.owned_boot_branch(counts)
	if B.is_wrong_boot_sibling(name, boot_branch) then
		return 0.34, "wrong_boot_part", false
	end
	if d and d.boots and best_boot_c <= 550 and c >= 900 and counts then
		local has_drums = B.same_count(counts, "item_ancient_janggo") > 0
		local has_mek = B.same_count(counts, "item_mekansm") > 0
		local has_vam = B.same_count(counts, "item_dc_vambrace") > 0
		if has_drums and name ~= "item_tranquil_boots" and name ~= "item_dc_tranquil_boots"
			and name ~= "item_boots_of_bearing" and name ~= "item_dc_boots_of_bearing" then
			return 0.45, "boot_vs_drums", false
		elseif has_mek and name ~= "item_arcane_boots" and name ~= "item_guardian_greaves" then
			return 0.48, "boot_vs_mek", false
		elseif has_vam and name ~= "item_power_treads" and name ~= "item_treads_of_ermacor" then
			return 0.48, "boot_vs_vam", false
		end
	end
	local no_boots_yet = d and d.boots == true and best_boot_c == 0
	local upgrades_brown_boots = d and d.boots == true and best_boot_c > 0 and best_boot_c <= 550 and c >= 900
	local no_new_slot = is_upgrade == true or upgrades_brown_boots

	local mult, tag = 0.85, "neutral"
	local games = v and v.data and v.data.games or 0
	if v and games >= 12 then
		local bwr = v.data.wr or 0.5
		local pstep = B.path_step(v, name)
		local sstep = B.smart_step(v, name)
		local sstep_ok = sstep ~= nil and c >= 2200 and (sstep.rank or 99) <= 12
			and (not B.SUPPORT_AURA[name] or ((sstep.rank or 99) <= 3 and (sstep.delta or 0) >= 0.08))
		if pstep then
			local sh = pstep.share or 0.3
			mult = 1.44 + 0.32 * math.min(sh, 0.85)
			tag = string.format("core %d%%", math.floor(sh * 100 + 0.5))
			is_core = true
		elseif sstep_ok then
			local wd = sstep.safe_delta or sstep.delta or 0
			local sr = sstep.rate or 0
			local rk = sstep.rank or 10
			local proven = (sstep.proven_core == true or (rk <= 7 and sr >= 0.14)) and (sstep.n or 0) >= 18
			mult = B.clamp((proven and 1.32 or 1.22) + math.min(sr, 0.60) * 0.34 + math.max(0, wd) * 1.15 - (rk - 1) * 0.016, 1.18, 1.62)
			tag = string.format("%s#%d %d%%p", proven and "core" or "meta", math.floor(rk), math.floor(sr * 100 + 0.5))
			is_core = proven
		elseif parent then
			if not raw_comp then
				local semi = B.SEMI_COMPONENTS[name] == true
				local attacker_sb = (name == "item_soul_booster") and prof and prof.attacker
					and not B.plan_index("item_octarine_core") and not B.plan_index("item_bloodstone")
					and not (v and v.path and (B.path_step(v, "item_octarine_core") or B.path_step(v, "item_bloodstone")))
				if attacker_sb then
					mult = (free_slots or 0) >= 3 and 0.90 or 0.72
					tag = "part_sb"
				elseif (is_boot_parent or pair_parent) and pdepth == 1 and (no_new_slot or (free_slots or 0) >= 1) then
					-- Direct component of guided T3 boots (e.g. Drums -> Boots of Bearing, Mek -> Greaves,
					-- Tranquils -> Boots of Bearing, Force Staff -> Force Boots) or sibling to an owned part!
					mult = 1.34 + 0.18 * math.min(pshare, 0.85)
					tag = (is_boot_parent and "boot_part->" or "pair->") .. parent:gsub("^item_", "")
					is_core = true
				elseif (not no_new_slot) and (free_slots or 0) <= 1 and c < 2800 then
					-- Only 1 slot left: still allow high-tier intermediate like Soul Booster (3000g) for Octarine/Bloodstone!
					mult = semi and 0.86 or 0.96
					tag = "late_part->" .. parent:gsub("^item_", "")
				elseif (not no_new_slot) and (free_slots or 0) == 2 and pdepth and pdepth >= 3 and c < 2200 then
					mult = 0.90
					tag = "deep_part->" .. parent:gsub("^item_", "")
				else
					local depth_scale = (pdepth == 1) and 1.0 or (pdepth == 2 and 0.95 or 0.88)
					local early_trident_sword = (parent == "item_dc_trident")
						and (name == "item_yasha" or name == "item_sange")
						and not (prof and prof.attacker)
						and B.count_owned("item_kaya") == 0
						and B.count_owned("item_kaya_and_sange") == 0
						and B.count_owned("item_yasha_and_kaya") == 0
						and (free_slots or 0) >= 4
					if early_trident_sword then
						-- Trident (89.9% WR on Venomancer) is a genuine late-game powerhouse, but don't rush bare Yasha/Sange
						-- on a caster before Aghanim's / Octarine / T3 boots / Kaya!
						mult = 0.92
						tag = "late_part->dc_trident"
						is_core = false
					else
						mult = ((semi and 1.16 or 1.24) + 0.22 * math.min(pshare, 0.85)) * depth_scale
						tag = "part->" .. parent:gsub("^item_", "")
						is_core = pdepth == 1 and (pshare >= 0.22 or c >= 2200)
					end
				end
			elseif (name == "item_lifesteal" and prof and prof.attacker and (free_slots or 0) >= 2)
				or (d and d.boots and no_boots_yet)
				or (B.KEY_RAW_COMPONENTS[name] and (pdepth or 99) <= 2 and (free_slots or 0) >= 2 and (c >= 800 or pshare >= 0.25))
				or (c >= 1600 and (free_slots or 0) >= 2) then
				-- Key raw components of core build items (Point/Vitality/Energy Booster -> Soul Booster -> Octarine,
				-- Tiara of Selemene, Sacred Relic, Mystic Staff, Reaver, Eaglesong, Hyperstone, etc.)
				if d and d.boots and no_boots_yet then
					mult, tag = 1.26, "first_boots"
				else
					mult = (c >= 1600 and 1.14 or 1.06) + 0.08 * math.min(pshare, 0.6)
					tag = "raw->" .. parent:gsub("^item_", "")
				end
			else
				mult = (free_slots or 0) >= 4 and (pdepth == 1) and 0.88 or 0.56
				tag = "small_raw"
			end
		else
			local s = v.shop and v.shop[name]
			local it = B.item_stat(v, name)
			local has_data = false
			if s and (s.offered or 0) >= 40 and (s.bought or 0) >= 15 then
				has_data = true
				local tr = s.take_rate or 0
				if tr >= 0.28 then
					mult = 1.14 + math.min(0.16, (tr - 0.28) * 0.60)
				elseif tr >= 0.15 then
					mult = 0.95 + (tr - 0.15) * 1.40
				elseif tr >= 0.08 then
					mult = 0.78 + (tr - 0.08) * 2.4
				else
					mult = 0.52
				end
				if s.wr then
					local delta = (s.wr - bwr) * (s.bought / (s.bought + 80.0))
					mult = mult + B.clamp(delta * 1.9, -0.22, 0.20)
				end
				tag = string.format("shop %d%%", math.floor(tr * 100 + 0.5))
			end
			local min_end_n = math.max(18, math.floor(games * 0.03))
			if it and (it.n or 0) >= min_end_n and c >= 2200 then
				local irate = it.rate or 0
				local delta = it.wr and ((it.wr - bwr) * (it.n / (it.n + 80.0))) or 0
				if delta < 0.008 and (it.n or 0) >= 25 then
					-- High-sample low-WR endgame trap (e.g. Radiance on Venomancer): never let shop take_rate boost it!
					mult = math.min(mult, B.clamp(0.70 + delta * 1.8, 0.44, 0.70))
					tag = string.format("trap %+d%%", math.floor(delta * 100 + 0.5))
					is_core = false
				elseif irate >= 0.06 then
					local end_m = 0.94 + math.min(0.32, irate * 0.85) + B.clamp(delta * 1.85, -0.24, 0.28)
					if not has_data or end_m > mult or delta < 0.020 then
						mult = end_m
						tag = string.format("end %d%%", math.floor(irate * 100 + 0.5))
						if delta >= 0.035 and irate >= 0.16 then
							is_core = true
						end
					end
				end
				has_data = true
			elseif (not it) and c >= 2400 and games >= 50 and not pidx and not (d and d.boots) then
				-- Completed expensive item completely absent from dc-build-brain endgame items (e.g. Gleipnir on Venomancer)
				mult = math.min(mult, 0.56)
				tag = "offmeta_end"
				is_core = false
				has_data = true
			end
			if not has_data and games >= 40 then
				if pidx then
					mult, tag = 1.12, "plan_nodata"
				else
					mult, tag = 0.42, "offmeta"
				end
			end
			-- Never let cheap off-build junk (<1500g, not a build part, not first boots) sneak in over build items
			if not pidx and not (d and d.boots and no_boots_yet) and c < 1500 and (B.EARLY_JUNK[name] or raw_comp) then
				mult = math.min(mult, 0.40)
				tag = "offbuild_junk"
			end
		end
	else
		if pidx then
			mult = math.max(1.34, 1.56 - (pidx - 1) * 0.04)
			tag = "plan#" .. tostring(pidx)
			is_core = true
		elseif parent then
			if not raw_comp then
				if (is_boot_parent or pair_parent) and pdepth == 1 and (no_new_slot or (free_slots or 0) >= 1) then
					mult, tag, is_core = 1.36, "boot_part->" .. parent:gsub("^item_", ""), true
				elseif (not no_new_slot) and (free_slots or 0) <= 1 and c < 2800 then
					mult, tag = B.SEMI_COMPONENTS[name] and 0.86 or 0.96, "plan_part_late"
				else
					mult, tag, is_core = (B.SEMI_COMPONENTS[name] and 1.18 or 1.28), "plan_part->" .. parent:gsub("^item_", ""), (pdepth == 1)
				end
			elseif (name == "item_lifesteal" and prof and prof.attacker and (free_slots or 0) >= 2)
				or (d and d.boots and no_boots_yet)
				or (B.KEY_RAW_COMPONENTS[name] and (pdepth or 99) <= 2 and (free_slots or 0) >= 2 and c >= 800) then
				mult = (d and d.boots and no_boots_yet) and 1.26 or (c >= 1600 and 1.14 or 1.06)
				tag = (d and d.boots and no_boots_yet) and "first_boots" or ("plan_raw->" .. parent:gsub("^item_", ""))
			else
				mult, tag = 0.56, "plan_raw"
			end
		elseif d and d.boots and (no_boots_yet or c >= 900) then
			mult, tag, is_core = c >= 900 and 1.32 or 1.24, no_boots_yet and "first_boots" or "boots", c >= 900
		elseif c < 1500 then
			mult, tag = 0.40, "offbuild_junk"
		elseif c < 2200 then
			mult, tag = 0.54, "cheap"
		end
	end

	-- Always ensure the hero buys boots when barefoot, and actively upgrades brown/T2 boots into T3 boots!
	-- Note: Guardian Greaves is ONLY favored for casters whose dc-build-brain path or HERO_PLAN explicitly runs it.
	local greaves_planned = (v and v.path and B.path_step(v, "item_guardian_greaves") ~= nil) or B.plan_index("item_guardian_greaves") ~= nil
	if no_boots_yet then
		local is_atk = prof and prof.attacker == true
		local fav = parent ~= nil
			or name == "item_travel_boots"
			or ((not is_atk) and (name == "item_dc_boots_of_bearing" or name == "item_boots_of_bearing"
				or name == "item_dc_tranquil_boots" or name == "item_tranquil_boots"
				or name == "item_dc_force_boots" or name == "item_arcane_boots"
				or (greaves_planned and name == "item_guardian_greaves")))
			or (is_atk and (name == "item_power_treads" or name == "item_phase_boots" or name == "item_berserkers_sabatons" or name == "item_treads_of_ermacor" or name == "item_slippers_of_the_abyss"))
		local floor_m = c >= 900 and (fav and 1.34 or 1.14) or 1.22
		if mult < floor_m then
			mult = floor_m
			tag = "first_boots"
		end
		if c >= 900 and fav then is_core = true end
	elseif upgrades_brown_boots then
		local is_atk = prof and prof.attacker == true
		local fav_caster = name == "item_dc_boots_of_bearing" or name == "item_boots_of_bearing"
			or name == "item_dc_tranquil_boots" or name == "item_tranquil_boots"
			or name == "item_dc_force_boots" or name == "item_arcane_boots"
			or (greaves_planned and name == "item_guardian_greaves")
		local fav_atk = name == "item_power_treads" or name == "item_phase_boots" or name == "item_berserkers_sabatons" or name == "item_treads_of_ermacor" or name == "item_slippers_of_the_abyss"
		if parent ~= nil or name == "item_travel_boots" or (is_atk and fav_atk) or ((not is_atk) and fav_caster) then
			if mult < 1.36 then
				mult = 1.36
				if tag == "neutral" or tag == "offmeta" or tag == "cheap" or tag:find("^shop") then tag = "boot_upg" end
			end
			is_core = true
		elseif not (B.SUPPORT_AURA[name] and not greaves_planned) then
			-- Dead-end wrong-archetype T2 boots (e.g. Phase Boots 67.5% WR on caster Venomancer instead of Tranquils -> Boots of Bearing 85.4% WR):
			-- penalize instead of forcing mult=1.12 so we keep brown Boots for our actual T3 boot line!
			local has_t3_boot_plan = (v and games >= 40 and B.best_t3_boot_wr(v) ~= nil)
				or B.plan_index("item_dc_boots_of_bearing") ~= nil
				or B.plan_index("item_treads_of_ermacor") ~= nil
				or B.plan_index("item_dc_force_boots") ~= nil
				or B.plan_index("item_berserkers_sabatons") ~= nil
				or B.plan_index("item_slippers_of_the_abyss") ~= nil
			if parent == nil and has_t3_boot_plan then
				mult = math.min(mult, 0.62)
				tag = "wrong_boot"
				is_core = false
			elseif mult < 1.12 then
				mult = 1.12
				if tag == "offmeta" or tag == "cheap" or tag == "neutral" then tag = "boot_upg" end
			end
		end
	elseif d and d.boots and (is_upgrade or (is_boot_parent and pdepth == 1)) and best_boot_c >= 900 and c >= best_boot_c + 1000 then
		local ok_t3 = not (name == "item_guardian_greaves" and ((prof and prof.attacker) or not greaves_planned))
		if ok_t3 and mult < 1.32 then
			mult = 1.32
			tag = "boot_t3"
			is_core = true
		end
	elseif pair_parent and not raw_comp and (free_slots or 0) >= 1 and mult < 1.26 then
		mult = 1.26
		tag = "pair->" .. pair_parent:gsub("^item_", "")
		is_core = true
	end

	-- Compare T3 boot candidates by real replay WR (e.g. Boots of Bearing 85.4% vs Guardian Greaves 73.5% on Venomancer)
	if d and d.boots and c >= 2400 and v and games >= 40 then
		local top_bwr, top_bnm = B.best_t3_boot_wr(v)
		local my_bit = B.item_stat(v, name)
		if top_bwr and top_bnm and not B.same_item(name, top_bnm) and my_bit and (my_bit.n or 0) >= 20 and my_bit.wr then
			local gap = top_bwr - my_bit.wr
			if gap >= 0.05 then
				mult = mult * (gap >= 0.10 and 0.72 or 0.80)
				tag = tag .. "+weak_boot"
				is_core = false
			end
		end
	end

	-- Encourage completing already-owned substantial components (e.g. Soul Booster -> Octarine Core,
	-- Sange -> Kaya & Sange, Aether Lens -> Ethereal Blade / Force Boots) when stats fit the hero.
	-- Skip low-WR trap / absent offmeta endgame items so we never finish Gleipnir/Radiance traps!
	if is_upgrade and (consumed_max_c or 0) >= 1000 and not raw_comp and not B.EARLY_JUNK[name] and c >= 2200
		and not tag:find("^trap") and tag ~= "offmeta_end" then
		local fit = (not base_worth) or c <= 0 or (base_worth >= c * 0.68)
		if fit then
			local floor_m = (c >= 4000 and (consumed_max_c or 0) >= 2000) and 1.10 or 1.00
			if mult < floor_m then
				mult = floor_m
				if tag == "offmeta" or tag == "neutral" or tag:find("^shop") then
					tag = floor_m >= 1.10 and "upg_finish" or "upg_part"
				end
			end
		end
	end

	-- Hard cap dead-end early junk unless it directly builds into a core item
	if B.EARLY_JUNK[name] and not parent and not (v and v.path and v.path[name]) then
		mult = math.min(mult, 0.45)
		tag = tag .. "+junk"
		is_core = false
	end
	-- Never clog inventory with lone non-core raw components
	if raw_comp and not parent then
		mult = math.min(mult, 0.45)
		tag = tag .. "+raw"
		is_core = false
	end
	-- Keep BKB viable on heroes whose plan lists it
	if name == "item_black_king_bar" and pidx then
		mult = math.max(mult, 1.05)
	end
	-- Penalize pure support / aura items (Mekansm, Pavise, Solar Crest, Vladmir, Pipe, Glimmer,
	-- Crimson Guard, Vanguard, Force Staff, Buckler, Headdress, Atos, Guardian Greaves, etc.)
	-- unless explicitly core in this hero's dc-build-brain build_path (>=30% winners) or a direct
	-- component of a NON-support target item (e.g. Drum -> Boots of Bearing on casters).
	if B.SUPPORT_AURA[name] then
		local in_replay_core = v and v.path and B.path_step(v, name) ~= nil
		local is_part_of_core = parent ~= nil and pdepth == 1 and (
			(v and v.path and B.path_step(v, parent) ~= nil)
			or (not B.SUPPORT_AURA[parent] and not (prof and prof.attacker))
		)
		local greaves_upg_ok = (name == "item_guardian_greaves") and is_upgrade and greaves_planned and not (prof and prof.attacker)
		if not in_replay_core and not is_part_of_core and not greaves_upg_ok then
			local pen = (prof and prof.attacker) and 0.45 or 0.62
			mult = mult * pen
			is_core = false
			tag = tag .. "+supp"
		end
	end
	-- Survivability / HP preference (opt-in via menu; never pushes pure support auras)
	local favor_surv = ui.survivability ~= nil and ui.survivability:Get() == true
	if favor_surv and B.SURVIVAL[name] and mult >= 0.90 then
		local owned_n = 0
		for _, cnt in pairs(counts or {}) do owned_n = owned_n + cnt end
		if (surv_owned or 0) == 0 and owned_n >= 1 then
			mult = mult * 1.09
		elseif (surv_owned or 0) == 1 then
			mult = mult * 1.04
		end
	end
	return mult, tag, is_core
end

---@return number? worth, number? stats, number? effect  clamped base gold value this hero gets out of the item
local function item_worth(item, prof, copies, fallback_cost)
	if not item or B.NEVER_BUY[item] then return 0, 0, 0 end
	local data = ITEM_DATA[item]
	if not data then return nil end
	local c = B.item_cost(item, fallback_cost)
	if c <= 0 then return 0, 0, 0 end
	local stats, raw = 0, 0
	for kind, n in pairs(data.s or {}) do
		local g = (GOLD_PER[kind] or 0) * n
		raw = raw + g
		stats = stats + g * (prof.w[kind] or 0.8)
	end
	-- Clamp auto-parsed stat spikes (e.g. minotaur horn ms=925, quiver dmg=291, null=2.21x, tranquil=3.26x)
	local max_raw = c * 1.20
	if raw > max_raw and raw > 0 then
		stats = stats * (max_raw / raw)
		raw = max_raw
	end
	-- what the item charges beyond its stats pays for its active or passive
	local effect = math.max(0, c - raw) * (prof.effect[data.e or "n"] or 1)
	if data.mob then effect = effect * 1.15 end
	-- a second copy keeps its stats, but unique passives and actives don't stack
	if copies and copies > 0 then effect = effect * 0.15 end
	local total = B.clamp(stats + effect, c * 0.50, c * 1.15)
	return total, stats, effect
end

-- Long-term value of keeping an equipped item (for augment socketing & backpack swaps)
function B.keep_score(name, prof, v, aug)
	if not name or B.NEVER_BUY[name] then return 0 end
	local c = B.item_cost(name, 1500)
	local bw, st, ef = item_worth(name, prof, 0, c)
	local score = bw or c
	local parent = B.core_part_of(name, v, nil)
	if v and v.path and v.path[name] then
		score = score * (1.45 + 0.3 * math.min(v.path[name].share or 0.3, 0.85))
	elseif B.EARLY_JUNK[name] or B.is_raw_component(name) then
		score = score * 0.35
	elseif B.SEMI_COMPONENTS[name] then
		score = score * 0.55
	elseif parent then
		-- intermediate item that upgrades into core keeps its sockets
		score = score * 1.15
	elseif name == "item_boots" then
		-- every hero starts with brown boots, and upgrading them (Arcane/Tranquil/Phase/Treads/Bearing) preserves sockets
		score = score * 1.08
	elseif B.plan_index(name) then
		score = score * 1.38
	end
	if aug then
		local id = aug.ability or ""
		if id:find("stat_bonus", 1, true) then
			score = score + (st or 0) * 0.8
		elseif id:find("active_bonus", 1, true) or id:find("extra_charge", 1, true) then
			local d = ITEM_DATA[name]
			if d and d.act then score = score + (ef or 0) * 0.7 + 1200 else score = score * 0.25 end
		elseif v and v.augments then
			local matched = STATS.match_augment(v, aug.ability, aug.lines or {})
			local arow = matched and v.augments[matched]
			if arow and arow.hosts then
				for hi, hname in ipairs(arow.hosts) do
					if hname == name then score = score + (4 - math.min(hi, 3)) * 900 break end
				end
			end
		end
	end
	-- Win-rate aware valuation (user report: "норм оценивание предметов" — the bot kept drafting Kaya/Phase-class
	-- mid winners off raw component cost while the cards it sees say otherwise). Blend toward live card WR:
	-- a +9 winrate card beats an equal-cost 60% one, mirrored/penalised on the downside. Bounded, no hard bans.
	local wr_row = v and v.shop and v.shop[name]
	if wr_row and type(wr_row.wr) == "number" and (wr_row.bought or 0) >= 50 then
		local wr = wr_row.wr
		score = score * math.max(0.78, math.min(1.45, 1 + (wr - 0.5) * 1.6))
	end
	return score
end

---@return number worth, boolean? main, boolean? top_scroll
function B.is_other_hero_ability(id)
	if not id or id == "" then return false end
	local short = strip_dc(id)
	if short:find("^item_") or short:find("^relic_") or short:find("^support") or short:find("^dark_carnival_") or short:find("^special_") then
		return false
	end
	local key = hero_key()
	if key and key ~= "" and short:sub(1, #key + 1) == key .. "_" then return false end
	for hk in pairs(HERO_PLAN) do
		if short:sub(1, #hk + 1) == hk .. "_" then return true end
	end
	return false
end

local function augment_worth(aug, host, prof, v, state)
	local rarity = aug.rarity or 1
	if rarity < 0 then
		local loss = 0
		for _, line in ipairs(aug.lines) do loss = loss + line_gold(line, prof) end
		aug.fit = "curse"
		return -math.max(loss, 240), false, false
	end
	local is_scroll = (host == nil and aug.scroll_price ~= nil and aug.scroll_price > 0)
	local tier_g = LEVEL_GOLD[rarity] or (rarity >= 8 and 2500 or 280)
	-- Never use shop surcharge (aug.premium) as intrinsic worth for item-attached augments:
	-- otherwise overpriced junk looks "valuable"! Compare real tier worth against offer price instead.
	local base = is_scroll and math.max(aug.scroll_price * 0.72, tier_g) or tier_g
	local id = aug.ability or ""
	local pct = 0
	for _, line in ipairs(aug.lines) do pct = math.max(pct, tonumber(line:match("(%d+)%%")) or 0) end

	-- Replay stats boost/penalty when dc-build-brain knows this augment (for BOTH scrolls AND item-attached augments!)
	local stat_mult, has_stat, top_scroll = 1.0, false, false
	if v and (v.scrolls or v.augments) and (aug.ability or #(aug.lines or {}) > 0) then
		local matched = STATS.match_augment(v, aug.ability, aug.lines or {})
		if not matched and id ~= "" then
			if id:find("stat_bonus", 1, true) and v.scrolls and v.scrolls.item_stat_bonus then matched = "item_stat_bonus"
			elseif id:find("active_bonus", 1, true) and v.scrolls and v.scrolls.item_active_bonus then matched = "item_active_bonus"
			elseif id:find("extra_charge", 1, true) and v.scrolls and v.scrolls.item_extra_charge then matched = "item_extra_charge"
			elseif id:find("support", 1, true) and v.scrolls and v.scrolls.support_all then matched = "support_all" end
		end
		local row = matched and v.scrolls and v.scrolls[matched]
		if row and (row.offered or 0) >= 12 and (row.bought or 0) >= 3 then
			has_stat = true
			local tr = row.take_rate or 0
			stat_mult = 0.62 + B.clamp(tr * 2.25, 0, 0.92)
			if row.wr and v.data and v.data.wr then
				local delta = (row.wr - v.data.wr) * (row.bought / (row.bought + 25))
				stat_mult = stat_mult + B.clamp(delta * 1.8, -0.18, 0.25)
			end
			if tr >= 0.30 and (not row.wr or row.wr >= (v.data.wr or 0.5) - 0.01) then top_scroll = true end
		elseif matched and v.augments and v.augments[matched] then
			local arow = v.augments[matched]
			if (arow.n or 0) >= 10 and arow.wr and v.data and v.data.wr then
				has_stat = true
				local delta = (arow.wr - v.data.wr) * (arow.n / (arow.n + 30))
				local rate = arow.rate or 0.15
				stat_mult = B.clamp(0.82 + rate * 1.15 + delta * 2.4, 0.58, 1.55)
				if rate >= 0.22 and arow.wr >= v.data.wr then top_scroll = true end
			end
		end
	end

	-- Item augments: evaluate against host, or for scrolls against our best equipped target
	if id:find("stat_bonus", 1, true) then
		local best_st = 0
		if host then
			local _, stats = item_worth(host, prof)
			best_st = stats or 0
		elseif state and state.equipped then
			for _, e in ipairs(state.equipped) do
				local _, st = item_worth(e.name, prof, 0, e.cost)
				if (st or 0) > best_st then best_st = st end
			end
			best_st = math.max(best_st, 1200)
		end
		local w = best_st * math.max(pct, 10) / 100
		if has_stat then
			w = is_scroll and math.max(w, base * stat_mult * 0.95) or (w * B.clamp(0.75 + 0.25 * stat_mult, 0.65, 1.30))
		end
		aug.fit = (pct >= 20 and best_st >= 1800) and "great" or (w >= 260 and "good" or "weak")
		return w, false, top_scroll and best_st >= 2400
	elseif id:find("active_bonus", 1, true) or id:find("extra_charge", 1, true) then
		local host_data = host and ITEM_DATA[host]
		local best_ef, has_act = 0, false
		if host then
			if not (host_data and host_data.act) then aug.fit = "bad"; return 0, false, false end
			local _, _, effect = item_worth(host, prof)
			best_ef, has_act = effect or 0, true
		elseif state and state.equipped then
			for _, e in ipairs(state.equipped) do
				local ed = ITEM_DATA[e.name]
				if ed and ed.act and e.cost >= 1800 then
					local _, _, ef = item_worth(e.name, prof, 0, e.cost)
					if (ef or 0) > best_ef then best_ef, has_act = ef, true end
				end
			end
		end
		if not has_act then aug.fit = "bad"; return is_scroll and base * 0.30 or 0, false, false end
		local share = id:find("extra_charge", 1, true) and 0.4 or (math.max(pct, 10) / 100)
		local w = best_ef * share
		if has_stat then
			w = is_scroll and math.max(w, base * stat_mult * 0.90) or (w * B.clamp(0.75 + 0.25 * stat_mult, 0.65, 1.30))
		end
		aug.fit = w >= 420 and "great" or (w >= 220 and "good" or "weak")
		return w, false, false
	elseif id:find("support", 1, true) then
		aug.fit = (has_stat and stat_mult >= 1.1) and "good" or "weak"
		return base * (has_stat and stat_mult * 0.78 or 0.48), false, false
	end

	-- Reject augments belonging to a different hero's ability
	if B.is_other_hero_ability(id) then
		aug.fit = "bad"
		return 0, false, false
	end

	local factor, main = ability_factor(id)
	local kinds = 0
	for _, line in ipairs(aug.lines) do
		local lf = line_factor(line)
		local up = upper(line)
		if prof and prof.attacker then
			if up:find("SPELL AMP", 1, true) or up:find("УСИЛЕН", 1, true) then lf = lf * 0.78 end
		elseif prof then
			if up:find("ATTACK SPEED", 1, true) or up:find("СКОРОСТЬ АТАК", 1, true) or up:find("CRIT", 1, true) or up:find("КРИТ", 1, true) then
				lf = lf * 0.72
			end
		end
		kinds = kinds + lf
	end
	kinds = #aug.lines > 0 and kinds / #aug.lines or 1

	local f = factor or (id:find("relic_", 1, true) and 1.05 or 0.78)
	local is_great = top_scroll or (main and kinds >= 1.12) or (has_stat and stat_mult >= 1.24 and kinds >= 0.90)
		or (factor ~= nil and factor >= 1.2 and kinds >= 1.25) or (rarity >= 4 and f >= 1.0 and kinds >= 1.05)
	if is_great then
		aug.fit = "great"
	elseif f >= 0.85 and kinds >= 0.82 and (not has_stat or stat_mult >= 0.85) then
		aug.fit = "good"
	else
		aug.fit = "weak"
	end

	if has_stat and is_scroll then
		local heur = B.clamp((factor or 0.95) * kinds, 0.72, 1.38)
		return base * stat_mult * (0.76 + 0.24 * heur), main, top_scroll
	end
	if is_scroll then
		local sc_base = math.max(aug.scroll_price * 0.64, tier_g)
		return sc_base * f * kinds, main, (main and kinds >= 1.25)
	end
	-- Item-attached augment: apply both ability/line fit AND dc-build-brain stat_mult!
	local fit_val = base * f * kinds
	if has_stat then
		local heur = B.clamp(f * kinds, 0.65, 1.45)
		fit_val = base * stat_mult * (0.68 + 0.32 * heur)
	end
	-- Slight bonus when attached free/discounted (-20% OFF) and fits our build well
	if (not aug.premium or aug.discounted) and is_great then
		fit_val = fit_val * 1.12
	end
	return fit_val, main, is_great
end

local function shard_worth()
	local hero = Heroes.GetLocal()
	if hero and NPC.HasModifier(hero, "modifier_item_aghanims_shard") then return 0, S.why_have_shard end
	local targets = SHARD_OF[hero_key()]
	if not targets then return 1400, nil end
	local factor, best = 0.8, targets[1]
	for _, ability in ipairs(targets) do
		local f = ability_factor(hero_key() .. "_" .. ability)
		if f and f > factor then factor, best = f, ability end
	end
	return 1400 * factor, title_case((best:gsub("_", " "))), hero_key() .. "_" .. best
end

-- Equipped (0..5) and backpack (6..8) slots and their build-adjusted worth
-- Consumables / non-equipment items excluded from the max-items cap (default 7 across slots 0..8)
B.CAP_EXEMPT = {
	item_dark_carnival_health_potion = true,
	item_dark_carnival_mana_potion = true,
	item_dark_carnival_goblins_greed_bag_of_gold = true,
	item_dark_carnival_fragile_egg = true,
	item_dark_carnival_socket_tool_upgrade = true,
	item_dark_carnival_socket_tool_duplicate = true,
	item_dark_carnival_socket_tool_extract = true,
	item_dark_carnival_aghanims_tome = true,
	item_dark_carnival_tome_of_aghanim = true,
	item_aghanims_shard = true,
	item_tango = true,
	item_tango_single = true,
	item_flask = true,
	item_clarity = true,
	item_enchanted_mango = true,
	item_faerie_fire = true,
	item_greater_faerie_fire = true,
	item_cheese = true,
	item_block_of_cheese = true,
	item_royale_with_cheese = true,
	item_aegis = true,
	item_refresher_shard = true,
	item_tpscroll = true,
	item_bottle = true,
	item_blood_grenade = true,
	item_dust = true,
	item_smoke_of_deceit = true,
	item_ward_observer = true,
	item_ward_sentry = true,
	item_ward_dispenser = true,
	item_famango = true,
	item_great_famango = true,
	item_greater_famango = true,
	item_madstone_bundle = true,
	item_furion_gold_bag = true,
	item_halloween_candy_corn = true,
}

function B.current_round()
	local sh = __require("assets.dc_shared")
	if sh and type(sh.round_num) == "number" and sh.round_num > 0 then
		return sh.round_num
	end
	local t = os.clock()
	if not (B._gm and Entities.Contains(B._gm)) and t >= (B._gm_scan or 0) then
		B._gm_scan = t + 4
		B._gm = nil
		for _, e in pairs(__world.entities() or {}) do
			if Entity.GetClassName(e) == "CDOTA_DarkCarnival_GameMode" then B._gm = e break end
		end
	end
	local r = (B._gm and Entities.Contains(B._gm)) and Entity.GetField(B._gm, "m_nCurrentRoundNumber") or nil
	return type(r) == "number" and r or 0
end

-- Round 13+ backstage is the final shop before Cogliacci (rounds 14-15): NEVER hoard gold for a next shop!
function B.is_final_shop()
	return B.current_round() >= 13
end

-- Lives left, from the hearts under the hero portraits (a spent one is "LifeHeart Missing").
-- The shop's own hearts row reads full whatever is left, so it said "2/3" at every purchase.
-- nil when the row isn't there.
function B.lives_left()
	local ok, left = pcall(function()
		local root = Panorama.GetPanelByName("DotaHud", false)
		local portraits = root and root:FindChildTraverse("PlayerPortraits")
		local row = portraits and portraits:FindChildTraverse("LivesHearts")
		if not row then return nil end
		local hearts, n = 0, 0
		for i = 0, row:GetChildCount() - 1 do
			local h = row:GetChild(i)
			if h and h:HasClass("LifeHeart") then
				hearts = hearts + 1
				if not h:HasClass("Missing") then n = n + 1 end
			end
		end
		return hearts > 0 and n or nil
	end)
	return ok and left or nil
end

-- Buy a life only on the last one: at difficulty 5 topping up after every death took 7200 of
-- Sniper's ~12000 gold by round 9 and left him with no finished item, so he died again. Full up
-- in the final shop before Cogliacci and once the build is done.
function B.life_needed(life, state, v)
	if B.is_final_shop() then return true end
	local left = B.lives_left() or (life and life.filled)
	if not left or left <= 1 then return true end
	return state ~= nil and B.build_phase(state, v) == "affixes"
end

function B.is_late_shop()
	return B.current_round() >= 10
end

function B.max_items_cap()
	-- Fixed 6-item build cap: collect 6 active items -> upgrade all 6 -> buy affixes/scrolls when nothing left to upgrade.
	return 6
end

function B.is_cap_item(name, item_ent)
	if not name or name == "" then return false end
	if B.CAP_EXEMPT[name] then return false end
	if name:find("^item_dark_carnival_relic_")
		or name:find("^item_dark_carnival_affix_")
		or name:find("^item_dark_carnival_souvenir_")
		or name:find("^item_dark_carnival_enchantment")
		or name:find("^item_dark_carnival_.*scroll")
		or name:find("^item_dc_.*scroll")
		or name:find("^item_dark_carnival_.*potion")
		or name:find("^item_dark_carnival_.*socket_tool")
		or name:find("^item_dark_carnival_.*tome")
		or name:find("^item_dc_.*tome")
		or name:find("^item_tome_")
		or name:find("^item_tier%d+_token")
		or name:find("^item_recipe_") then
		return false
	end
	if item_ent then
		local ok_r, is_rec = pcall(Item.IsRecipe, item_ent)
		if ok_r and is_rec then return false end
	end
	return true
end

function B.owned_cap_count(state)
	if state and state.cap_items ~= nil then return state.cap_items end
	local hero = Heroes.GetLocal()
	if not hero then return 0 end
	local n = 0
	-- Build cap = the 6 ACTIVE (equipped) slots only; backpack/stash never counts toward it
	-- (user report: 5 main items + backpack clutter showed as 6/6 and the 6th slot never got bought).
	for slot = 0, 5 do
		local it = NPC.GetItemByIndex(hero, slot)
		if it and B.is_cap_item(Ability.GetName(it), it) then
			n = n + 1
		end
	end
	return n
end

-- Check whether any currently owned cap item still has a worthwhile direct upgrade in ITEM_DATA.
-- Returns (has_upgrade: boolean, count: integer).
function B.has_pending_upgrades(state, v)
	local counts = state and state.counts
	if not counts then return false, 0 end
	local bwr = (v and v.data and v.data.wr) or 0.5
	local upg_cnt = 0
	local owned_any_parent = false
	for owned, cnt in pairs(counts) do
		if cnt > 0 and B.is_cap_item(owned) then
			local oc = B.item_cost(owned, 0)
			local od = ITEM_DATA[owned]
			local is_boot = od and od.boots == true
			local is_raw_or_semi = B.is_raw_component(owned) or (B.SEMI_COMPONENTS and B.SEMI_COMPONENTS[owned] == true)
			local found_upg = false
			for parent, pd in pairs(ITEM_DATA) do
				if parent ~= owned and pd and pd.parts and #pd.parts > 0
					and not B.NEVER_BUY[parent] and not B.EARLY_JUNK[parent]
					and not (B.REMOVED_742 and B.REMOVED_742[parent])
					and not (parent == "item_trident" and ITEM_DATA.item_dc_trident) then
					local pc = B.item_cost(parent, 0)
					if pc > oc + 250 then
						local boot_br = B.owned_boot_branch(counts)
						local boot_conflict = pd.boots == true and boot_br ~= nil and B.is_wrong_boot_sibling(owned, boot_br)
						local uses_owned = false
						if not boot_conflict then
							for _, part in ipairs(pd.parts) do
								if B.same_item(part, owned) then uses_owned = true; break end
							end
						end
						if uses_owned then
							owned_any_parent = true
							local in_path = v and v.path and B.path_step(v, parent) ~= nil
							local in_smart = v and v.smart_core and B.smart_step(v, parent) ~= nil
							local in_plan = B.plan_index(parent) ~= nil
							local it = v and B.item_stat(v, parent)
							local solid_stat = it and (it.n or 0) >= 20 and (it.rate or 0) >= 0.08
								and (it.wr or 0) >= bwr - 0.025
							local boot_upg = is_boot and pd.boots == true and pc >= 2400
							-- Raw/semi parts or mid-tier items (<2600g) always count as upgradeable if a real parent exists
							if in_path or in_smart or in_plan or solid_stat or boot_upg or (is_raw_or_semi and pc >= 2000) or (oc < 2400 and pc >= 3400) then
								found_upg = true
								break
							end
						end
					end
				end
			end
			if found_upg then upg_cnt = upg_cnt + 1 end
		end
	end
	-- Fallback: replay stats miss many custom-mode items, which dumped a perfectly upgradeable
	-- loadout straight into "affixes" phase and the item line froze (user report: items never upgraded).
	-- Any owned item that feeds ANY sane parent recipe still counts as "upgrades pending".
	if upg_cnt == 0 and owned_any_parent then return true, 1 end
	return upg_cnt > 0, upg_cnt
end

-- 3-phase shopping progression with fixed 6-item limit:
--   "build"   : < 6 items  -> fill 6 strong core slots first
--   "upgrade" : >= 6 items and upgrades remain -> upgrade/combine the 6 owned items (hold back scrolls unless rich)
--   "affixes" : >= 6 items and all 6 are maxed -> spend gold freely on affixes/scrolls, lives, and rerolls for affixes
function B.build_phase(state, v)
	local cur = B.owned_cap_count(state)
	if cur < B.max_items_cap() then return "build", 0 end
	local has_upg, upg_cnt = B.has_pending_upgrades(state, v)
	if has_upg then return "upgrade", upg_cnt end
	return "affixes", 0
end

-- Match owned inventory/backpack components against an offer even if Panorama didn't style a backpack row as OwnedItem
function B.effective_owned_parts(offer, counts)
	local row_n = 0
	local inv_n = 0
	local rem = {}
	if counts then
		for k, v in pairs(counts) do if v > 0 then rem[k] = v end end
	end
	for _, pt in ipairs((offer and offer.parts) or {}) do
		if pt.owned then row_n = row_n + 1 end
		if pt.item and not pt.recipe and counts then
			for oname, cnt in pairs(rem) do
				if cnt > 0 and B.same_item(oname, pt.item) then
					rem[oname] = cnt - 1
					inv_n = inv_n + 1
					break
				end
			end
		end
	end
	return math.max(row_n, inv_n)
end

-- Enforce 6-item limit while NEVER blocking upgrades of already-owned items:
--   * Direct upgrades consuming >= 1 owned item are ALWAYS permitted (count stays <= 6 or shrinks).
--   * Instant auto-combining sibling components (0 recipe, e.g. Soul Booster when holding Veil of Discord -> Bloodstone,
--     or Sange when holding Kaya -> Kaya & Sange) are ALWAYS permitted even at 6/6 (item count does NOT grow!).
--   * Final sibling component of a recipe-gated upgrade (e.g. Mekansm when holding Arcane Boots -> Greaves,
--     Tiara when holding Soul Booster -> Octarine Core) may temporarily stage in 1 free backpack slot at 6/6 (`cur == cap`).
--   * All brand-new unrelated standalone items remain STRICTLY forbidden at >= 6 items!
--   * Filling the 6th slot (5 -> 6) allows any solid full item (core, pair component, boots, pinned card, or full cost >= 1800g).
function B.cap_allows(item, consumed_n, state, is_core, cost, has_pair, is_pinned, view)
	if not B.is_cap_item(item) then return true end
	local cap = B.max_items_cap()
	local cur = B.owned_cap_count(state)
	local cn = consumed_n or 0
	if cn >= 1 then return true end
	if cur >= cap then
		local pair_p, auto_comb, _, miss_other = B.pair_upgrade_info(item, state and state.counts, view)
		-- Instant auto-combine (0 extra slots after purchase, e.g. Yasha + Kaya -> Y&K, Veil + Soul Booster -> Bloodstone!)
		if auto_comb then return true end
		local bp_free = (state and state.bp_free) or 0
		-- At 6/6 (or transient 7/6 while staging a pair) with a free backpack slot, permit 1 final sibling component.
		-- A guided build component that is ONE piece away from combining (e.g. Dragon Lance -> Hydra's Breath with
		-- Specialists Array already owned) earns a backpack slot too: it progresses a guided recipe rather than hoarding.
		if cur <= cap and bp_free >= 1 and ((pair_p ~= nil and (miss_other or 0) <= 1) or has_pair) then
			return true
		end
		return false
	end
	if cur == cap - 1 then
		local d = ITEM_DATA[item]
		local full_c = B.item_cost(item, cost)
		if is_core or has_pair or is_pinned or (full_c or 0) >= 1800 or (cost or 0) >= 1800 or (d and d.boots) then
			return true
		end
		return false
	end
	return true
end

local function inventory_state(prof, v)
	local hero = Heroes.GetLocal()
	local state = {equipped = {}, backpack = {}, counts = {}, free = 6, bp_free = 3, surv_owned = 0, real_items = 0, cap_items = 0, empty_sockets = 0}
	if not hero then return state end
	-- Pass 1: count all owned items in 0..8 first
	local raw_slots = {}
	for slot = 0, 8 do
		local item = NPC.GetItemByIndex(hero, slot)
		if item then
			local name = Ability.GetName(item)
			local ok_c, ic = pcall(Item.GetCost, item)
			local c = B.item_cost(name, (ok_c and tonumber(ic)) or 1500)
			raw_slots[#raw_slots + 1] = {slot = slot, name = name, cost = c, item = item}
			state.counts[name] = (state.counts[name] or 0) + 1
			if B.is_cap_item(name, item) and slot <= 5 then
				state.cap_items = state.cap_items + 1
			end
			if slot <= 5 and B.SURVIVAL[name] and c >= 1400 then
				state.surv_owned = state.surv_owned + 1
			end
			if slot <= 5 and c >= 1200 and not B.EARLY_JUNK[name] and not B.is_raw_component(name) then
				state.real_items = state.real_items + 1
			end
		end
	end
	-- Count free augment sockets on active equipped items (slots 0..5) so late-game scrolls are scored properly
	local gview = B.read_grid and B.read_grid(true) or nil
	if gview and gview.cells then
		for _, cell in ipairs(gview.cells) do
			if (cell.slot or 9) <= 5 then
				for _, sock in ipairs(cell.sockets or {}) do
					if sock.empty then state.empty_sockets = state.empty_sockets + 1 end
				end
			end
		end
	end
	-- Pass 2: compute worth on the same scale as shop offers
	local seen = {}
	for _, r in ipairs(raw_slots) do
		local name = r.name
		local copies = seen[name] or 0
		seen[name] = copies + 1
		local bw = item_worth(name, prof, copies, r.cost) or math.max(r.cost, 1500)
		-- pass counts minus this slot so our own item isn't scored as a "copy"
		local tmp_cnt = state.counts[name]
		state.counts[name] = copies
		local mult = B.build_mult(name, v, state.counts, 6, state.surv_owned, prof, r.cost)
		state.counts[name] = tmp_cnt
		local d = ITEM_DATA[name]
		local entry = {
			slot = r.slot,
			name = name,
			cost = r.cost,
			base = bw,
			mult = mult,
			value = bw * math.max(mult, 0.35),
			boots = d and d.boots == true or false,
			survival = B.SURVIVAL[name] == true,
			raw = B.is_semi_component(name),
		}
		if r.slot <= 5 then
			state.equipped[#state.equipped + 1] = entry
		else
			state.backpack[#state.backpack + 1] = entry
		end
	end
	state.free = 6 - #state.equipped
	state.bp_free = 3 - #state.backpack
	return state
end

local function slot_tax(free_after)
	if free_after >= 4 then return 120 end
	if free_after == 3 then return 260 end
	if free_after == 2 then return 440 end
	return 620
end

-- Build-aware gain of `item` minus consumed parts, slot tax, and replaced weak slot
local function slot_change(item, consumed, state, prof, v, fallback_cost, is_pinned)
	local c = B.item_cost(item, fallback_cost)
	local bw = item_worth(item, prof, state.counts[item], c)
	if not bw then
		-- Unknown custom mode item: only consider if replay stats show players buy it
		if v and ((v.path and v.path[item]) or (v.items and v.items[item])) and c > 0 then
			bw = c * 0.95
		else
			return -9999, 0, nil, {}, {}, nil, 0, "unknown", false
		end
	end
	-- Match consumed inventory items FIRST so build_mult sees true post-combine free slots
	-- and we don't double-count the inflated part-> upgrade potential we are realizing right now.
	local used_eq, used_bp, lost, main_freed, bp_freed, used_n = {}, {}, 0, 0, 0, 0
	local consumed_max_c, consumed_boot_c = 0, 0
	local function consumed_loss(e)
		local cur_val = math.min(e.value, e.base or e.value)
		if e.boots and e.cost <= 550 then return cur_val * 0.85 end
		if e.raw then return cur_val * 0.78 end
		return cur_val * 0.90
	end
	for _, part in ipairs(consumed or {}) do
		local matched = false
		for i, e in ipairs(state.equipped) do
			if not used_eq[i] and B.same_item(e.name, part) then
				used_eq[i], lost, main_freed, used_n, matched = true, lost + consumed_loss(e), main_freed + 1, used_n + 1, true
				if e.cost > consumed_max_c then consumed_max_c = e.cost end
				if e.boots and e.cost > consumed_boot_c then consumed_boot_c = e.cost end
				break
			end
		end
		if not matched then
			for i, e in ipairs(state.backpack) do
				if not used_bp[i] and B.same_item(e.name, part) then
					used_bp[i], lost, bp_freed, used_n = true, lost + consumed_loss(e), bp_freed + 1, used_n + 1
					if e.cost > consumed_max_c then consumed_max_c = e.cost end
					if e.boots and e.cost > consumed_boot_c then consumed_boot_c = e.cost end
					break
				end
			end
		end
	end

	local eff_free = state.free + main_freed
	local mult, tag, is_core = B.build_mult(item, v, state.counts, eff_free, state.surv_owned, prof, c, main_freed > 0 or bp_freed > 0, consumed_max_c, bw)

	-- Enforce MAX ITEMS CAP (6 core slots): once capped, allow direct upgrades AND sibling components
	-- that auto-combine (e.g. Soul Booster + owned Veil -> Bloodstone) or stage in 1 free backpack slot!
	local c_parent, _, c_depth, c_boot_parent = B.core_part_of(item, v, state.counts)
	local c_pair, pair_auto, pair_sib, pair_miss = B.pair_upgrade_info(item, state.counts, v)
	local is_instant_combine = (used_n == 0 and pair_auto == true and c_pair ~= nil)
	local is_stage_sibling = (used_n == 0 and not is_instant_combine and c_pair ~= nil and (pair_miss or 0) <= 1)
	-- Guided step (tight): feeds a guided parent at depth 1, or pairs with owned parts into a guided
	-- parent with at most ONE missing piece (e.g. Dragon Lance -> Hydra's Breath: Specialists Array owned,
	-- only Orb of Venom + recipe missing). These are bought to PROGRESS the build, not for raw stats.
	local guided_tight = (c_parent ~= nil and c_depth == 1) or (c_pair ~= nil and (pair_miss or 99) <= 1)
	if not B.cap_allows(item, used_n, state, is_core, c, c_pair ~= nil, is_pinned) then
		return -9999, bw * mult, nil, used_eq, used_bp, nil, mult, tag .. "+cap", is_core, used_n
	end

	-- Allow direct upgrades & instant auto-combines down to mult 0.68 (unless banned/early junk)
	local min_mult = ((used_n > 0 or is_instant_combine) and not B.EARLY_JUNK[item] and not B.NEVER_BUY[item]) and 0.68
		or (is_stage_sibling and not B.EARLY_JUNK[item] and not B.NEVER_BUY[item] and 0.74 or 0.78)
	if mult < min_mult and (used_n or 0) >= 2 and consumed_max_c >= 1200 and not B.EARLY_JUNK[item] and not B.NEVER_BUY[item] then
		-- Combining 2+ owned parts always frees slots and is worth doing even when replay stats
		-- are silent on this custom-mode item (never hoard gold while ignoring a ready combine)
		mult = min_mult
	end
	if mult < min_mult then
		return -c - 500, bw * mult, nil, {}, {}, nil, mult, tag, false, used_n
	end
	-- Direct non-raw intermediate components of guided items & instant-combine siblings keep fair upgrade value
	local is_guided_step = (not B.is_raw_component(item)) and ((c_parent ~= nil and c_depth == 1) or c_pair ~= nil)
	local eff_bw = is_guided_step and math.max(bw, c * 0.92) or bw
	if is_instant_combine then
		local pc = B.item_cost(c_pair, 0)
		local pw = item_worth(c_pair, prof, 0, pc) or pc
		local sc_sib = pair_sib and B.item_cost(pair_sib, 0) or 0
		eff_bw = math.max(eff_bw, pw - sc_sib * 0.88, c * 0.96)
	elseif is_stage_sibling then
		eff_bw = math.max(eff_bw, c * 0.90)
	end
	local worth = eff_bw * mult

	local data = ITEM_DATA[item]
	local is_boots = data and data.boots == true
	local boots_left = 0
	for i, e in ipairs(state.equipped) do
		if not used_eq[i] and e.boots then boots_left = boots_left + 1 end
	end

	local out
	if is_boots then
		for i, e in ipairs(state.equipped) do
			if not used_eq[i] and e.boots and (not out or e.value < state.equipped[out].value) then out = i end
		end
	end
	-- Instant auto-combine (e.g. Soul Booster merging into Veil of Discord -> Bloodstone) keeps 6/6 slots;
	-- staging 1 final recipe sibling or a guided component (Dragon Lance -> Hydra's Breath) in a free
	-- backpack slot doesn't evict an equipped endgame item!
	local bypass_full = is_instant_combine
		or (is_stage_sibling and (state.bp_free + bp_freed) >= 1 and (state.cap_items or 0) <= B.max_items_cap())
		or (guided_tight and (state.bp_free + bp_freed) >= 1)
	if not out and state.free + main_freed <= 0 and not bypass_full then
		-- Find weakest replaceable equipped slot, protecting our only pair of boots
		for i, e in ipairs(state.equipped) do
			if not used_eq[i] and not (e.boots and boots_left <= 1) then
				if not out or e.value < state.equipped[out].value then out = i end
			end
		end
		local rep = out and state.equipped[out]
		if not rep then
			return -9999, worth, nil, used_eq, used_bp, nil, mult, tag .. "+full", is_core
		end
		-- At 6/6 slots with no consumed main slot: allow swapping mid-tier/semi items (e.g. Dragon Lance,
		-- Crystalys, Soul Booster) into backpack for true late-game items (Satanic, BKB, Butterfly, etc.),
		-- while protecting finished endgame slots (>= 4200g non-semi with good mult).
		local cur_money = state.money or gold() or 0
		local rich = cur_money >= 6000
		local rep_is_endgame = (not rep.raw) and rep.cost >= 4200 and (rep.mult or 1) >= 0.90
		local rep_too_high = rep_is_endgame
			or (not rich and (not rep.raw) and rep.cost >= 3200 and (rep.mult or 1) >= 0.78)
		local min_diff = rich and (((not rep.raw) and rep.cost >= 3200) and 1500 or 900) or 1350
		local strong_new = is_boots or is_core or guided_tight or (rich and mult >= 0.92 and c >= 2800) or (mult >= 0.95 and c >= 3200)
		local mid_core_ok = (not ((not rep.raw) and rep.cost >= 3200)) or is_core or is_boots or guided_tight
		-- Non-build junk in an active slot (potion/token/scroll/snack) is never worth protecting:
		-- always allow the swap for a real item (this is the "inventory looks full but isn't" case).
		local rep_junk = not B.is_cap_item(rep.name)
		if not rep_junk and ((state.bp_free + bp_freed <= 0) or (rep_too_high and not is_boots)
			or not strong_new or not mid_core_ok or (worth - rep.value < min_diff)) then
			return -9999, worth, rep, used_eq, used_bp, out, mult, tag .. "+full", is_core
		end
	end

	local replaced = out and state.equipped[out]
	local upg_bonus = 0
	local late_maxing = (state.cap_items or 0) >= 5 or (state.real_items or 0) >= 4
	if used_n > 0 then
		if is_boots then
			upg_bonus = consumed_boot_c >= 900 and 1200 or 900
		else
			if main_freed > 0 then
				upg_bonus = upg_bonus + (mult >= 0.95 and (late_maxing and 1250 or 950) or 700) * main_freed
			end
			if bp_freed > 0 then
				upg_bonus = upg_bonus + (mult >= 0.90 and (late_maxing and 900 or 550) or 350) * bp_freed
			end
			if consumed_max_c >= 1800 and c >= 3500 then
				upg_bonus = upg_bonus + (late_maxing and 600 or 400)
			end
			-- Combining 2+ owned items frees an inventory/backpack slot — massive value!
			if used_n >= 2 then
				upg_bonus = upg_bonus + 750 * (used_n - 1)
			end
		end
	end
	if c_pair and used_n == 0 then
		if is_instant_combine then
			-- Immediately merges with owned sibling into finished upgrade (e.g. Veil + Soul Booster -> Bloodstone!)
			upg_bonus = upg_bonus + (late_maxing and 1300 or 920)
		elseif is_stage_sibling then
			-- Final sibling component waiting only on the recipe bar (e.g. Arcane Boots + Mek -> Greaves)
			upg_bonus = upg_bonus + (late_maxing and 680 or 460)
		else
			upg_bonus = upg_bonus + (late_maxing and 460 or 340)
		end
	end
	local tax = (main_freed == 0 and not replaced and not bypass_full) and slot_tax(state.free) or 0
	if tax > 0 then
		if is_boots and boots_left == 0 then
			tax = tax * 0.20 -- never penalize buying our first pair of boots
		elseif is_guided_step then
			tax = tax * ((c_boot_parent or c_pair) and 0.12 or 0.35)
		end
	end
	-- Replaced item moves to backpack (still combinable if it's a core component)
	local rep_loss = 0
	if replaced then
		local keep_part = not is_boots and B.core_part_of(replaced.name, v, state.counts) ~= nil
		rep_loss = keep_part and (replaced.value * 0.78) or replaced.value
	end
	-- Slight bias toward true CORE picks (user request: auto-buy should prefer core items a bit harder)
	local core_bonus = is_core and 430 or 0
	local gain = worth - lost - rep_loss + upg_bonus - tax + core_bonus
	return gain, worth, replaced, used_eq, used_bp, out, mult, tag, is_core, used_n
end

local function apply_purchase(item, consumed, state, prof, v, fallback_cost)
	local _, worth, _, used_eq, used_bp, out, mult = slot_change(item, consumed, state, prof, v, fallback_cost)
	local kept_eq, kept_bp = {}, {}
	for i, e in ipairs(state.equipped) do
		if used_eq[i] then
			state.counts[e.name] = math.max(0, (state.counts[e.name] or 1) - 1)
		elseif out == i then
			-- displaced item moves to backpack in simulation (never sold blindly)
			kept_bp[#kept_bp + 1] = e
		else
			kept_eq[#kept_eq + 1] = e
		end
	end
	for i, e in ipairs(state.backpack) do
		if used_bp[i] then
			state.counts[e.name] = math.max(0, (state.counts[e.name] or 1) - 1)
		else
			kept_bp[#kept_bp + 1] = e
		end
	end
	local c = B.item_cost(item, fallback_cost)
	local d = ITEM_DATA[item]
	local entry = {
		slot = #kept_eq,
		name = item,
		cost = c,
		base = worth / math.max(mult or 1, 0.35),
		mult = mult or 1,
		value = worth,
		boots = d and d.boots == true or false,
		survival = B.SURVIVAL[item] == true,
		raw = B.is_semi_component(item),
	}
	kept_eq[#kept_eq + 1] = entry
	state.counts[item] = (state.counts[item] or 0) + 1
	state.equipped, state.backpack = kept_eq, kept_bp
	state.free = math.max(0, 6 - #kept_eq)
	state.bp_free = math.max(0, 3 - #kept_bp)
	local cap_n = 0
	for _, e in ipairs(kept_eq) do if B.is_cap_item(e.name) then cap_n = cap_n + 1 end end
	state.cap_items = cap_n
	if entry.survival and c >= 1400 then state.surv_owned = (state.surv_owned or 0) + 1 end
	if c >= 1200 and not B.EARLY_JUNK[item] and not B.is_raw_component(item) then
		state.real_items = (state.real_items or 0) + 1
	end
end

-- the English shop name, from the same table the cards are read with
local TITLE_OF_ITEM = {}
for title, item in pairs(ITEM_BY_TITLE) do
	if not title:find("[\128-\255]") then TITLE_OF_ITEM[item] = title_case(title) end
end

local function item_title(item)
	if not item then return "?" end
	if TITLE_OF_ITEM[item] then return TITLE_OF_ITEM[item] end
	local text = item:gsub("^item_", ""):gsub("^dc_", ""):gsub("^dark_carnival_relic_", ""):gsub("_", " ")
	return title_case(text)
end

--#endregion

