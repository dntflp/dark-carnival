--#region Hero
local function title_case(text)
	return (text:lower():gsub("(%a)([%w']*)", function(a, b) return a:upper() .. b end))
end

local function hero_key()
	local hero = Heroes.GetLocal()
	return hero and NPC.GetUnitName(hero):gsub("^npc_dota_hero_", "") or ""
end

local function plan()
	return HERO_PLAN[hero_key()] or {items = {}, abilities = {}}
end

local function is_caster()
	return not plan().attacker
end

local ATTRIBUTE = {[0] = "str", [1] = "agi", [2] = "int"}

-- per-stat multiplier on gold value for this hero; primary attribute counts extra since it adds damage
local function hero_profile(v)
	local hero = Heroes.GetLocal()
	local is_att = plan().attacker
	-- if replay data clearly builds right-click core (e.g. Act 2 Lina), adapt weights automatically
	if v and v.path then
		local att_c, spl_c = 0, 0
		for name in pairs(v.path) do
			local d = ITEM_DATA[name]
			if d and d.e == "a" then att_c = att_c + 1
			elseif d and d.e == "s" then spl_c = spl_c + 1 end
		end
		if att_c >= 3 and att_c > spl_c then is_att = true
		elseif spl_c >= 3 and spl_c > att_c then is_att = false end
	end
	local attack = is_att and 0.78 or 0.25
	local spell = 1 - attack
	local ranged = hero and NPC.IsRanged(hero)
	local surv = ui.survivability ~= nil and ui.survivability:Get() == true
	local w = {
		damage = 0.35 + 1.15 * attack, attack_speed = 0.35 + 1.15 * attack,
		lifesteal = (surv and 0.45 or 0.30) + attack * 0.95,
		attack_range = ranged and 0.35 + 1.1 * attack or 0,
		spell_amp = 0.35 + 1.18 * spell, cdr = 0.45 + 1.05 * spell, cast_range = 0.28 + 0.78 * spell,
		spell_lifesteal = (surv and 0.45 or 0.30) + spell * 0.95,
		mana = 0.40 + 0.50 * spell, mana_regen = 0.40 + 0.50 * spell,
		hp = surv and 1.08 or 0.80, armor = surv and 0.98 or 0.80, magic_res = surv and 0.98 or 0.78,
		hp_regen = surv and 0.85 or 0.60, evasion = 0.85, status_res = 0.82, ms = 0.65,
		str = surv and 0.88 or 0.72, agi = 0.78, int = 0.76,
	}
	local primary = hero and ATTRIBUTE[Hero.GetPrimaryAttribute(hero)]
	if primary then w[primary] = math.max(w[primary], 1.2) else w.str, w.agi, w.int = 1, 1, 1 end
	w.all = (w.str + w.agi + w.int) / 3
	return {w = w, effect = {a = 0.4 + attack, s = 0.4 + spell, n = 1}, surv = surv, attacker = is_att}
end

local function strip_dc(name)
	return (name:gsub("_dc$", ""))
end

-- weight of an augment on this ability; nil when it isn't one of ours
local function ability_factor(ability)
	local hero = Heroes.GetLocal()
	if not hero then return nil end
	local key = hero_key()
	local short = strip_dc(ability)
	if short:sub(1, #key + 1) ~= key .. "_" then return nil end
	for i, stem in ipairs(plan().abilities) do
		if short:find(stem, 1, true) then return i == 1 and 1.6 or 1.2, i == 1 end
	end
	for i = 0, 23 do
		local a = NPC.GetAbilityByIndex(hero, i)
		if a and strip_dc(Ability.GetName(a)) == short then
			if Ability.IsUltimate(a) then return 1.1, false end
			-- the game rolls innate augments at half weight
			if Ability.IsInnate(a) then return 0.5, false end
			return Ability.GetLevel(a) > 0 and 0.9 or 0.6, false
		end
	end
	return 0.6, false
end
--#endregion

