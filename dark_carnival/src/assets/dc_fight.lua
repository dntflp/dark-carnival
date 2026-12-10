-- shared Act 2 fight logic: who to hit, where to aim, which item to press
local fight = {}
local threat = __require("assets.dc_threat")
fight.threat = threat

--#region Items
-- usable items and what each is for; anything missing is passive, a stat switch or a dodger escape
--   role: blink    jump into the fight
--         buff     no-target self buff
--         self     cast on ourselves
--         toggle   switch on while fighting
--         aoe      no-target blast around us (radius from `key`)
--         ground   point AoE (radius from `key`)
--         disable  single-target lockdown
--         nuke     single-target damage
--         pull     drag a target that is out of reach
--         refresh  Refresher, once the big cooldowns are spent
--         heal     sustain between and during fights (self-play only)
--   when: big    only with a hero, boss or 4+ creeps around
--         hurt   only under 55% health
--         mana   only under 45% mana
--         chase  only while the target is out of attack range
--         hero   only on heroes
--   dodge: the dodger saves it for dodging, so nothing else presses it unless the user says so
---@type table<string, {role: string, when?: string, key?: string, dodge?: boolean}>
fight.ITEMS = {
	item_blink = {role = "blink"},
	item_arcane_blink = {role = "blink"},
	item_swift_blink = {role = "blink"},
	item_overwhelming_blink = {role = "blink", key = "radius"},

	item_black_king_bar = {role = "buff", when = "big", dodge = true},
	item_manta = {role = "buff", when = "big", dodge = true},
	item_ghost = {role = "buff", when = "hurt", dodge = true},
	item_book_of_shadows = {role = "self", when = "hurt", dodge = true},
	item_dc_force_boots = {role = "buff", when = "chase", dodge = true},
	item_force_boots = {role = "buff", when = "chase", dodge = true},

	item_crimson_guard = {role = "buff", when = "danger"},
	item_pipe = {role = "buff", when = "danger"},
	item_blade_mail = {role = "buff", when = "close_danger"},
	item_glimmerdark_shield = {role = "buff", when = "danger"},
	item_eternal_shroud = {role = "buff", when = "danger"},
	item_oblivions_locket = {role = "buff", when = "hurt"},
	item_disperser = {role = "self", when = "danger"},
	item_lotus_orb = {role = "self", when = "danger"},
	item_pavise = {role = "self", when = "danger"},
	item_medallion_of_courage = {role = "self", when = "danger"},
	item_glimmer_cape = {role = "self", when = "hurt"},
	item_dc_trickster_cloak = {role = "buff", when = "hurt"},
	item_trickster_cloak = {role = "buff", when = "hurt"},
	item_flicker = {role = "buff", when = "hurt"},
	item_mask_of_madness = {role = "buff"},
	item_satanic = {role = "buff", when = "hurt"},
	item_necronomicon = {role = "buff", when = "big"},
	item_necronomicon_2 = {role = "buff", when = "big"},
	item_necronomicon_3 = {role = "buff", when = "big"},
	item_necronomicon_4 = {role = "buff", when = "big"},
	item_pocket_roshan = {role = "buff", when = "big"},
	item_ancient_janggo = {role = "buff", when = "danger"},
	item_boots_of_bearing = {role = "buff", when = "danger"},
	item_dc_boots_of_bearing = {role = "buff", when = "danger"},
	item_phase_boots = {role = "buff", when = "chase"},
	item_spider_legs = {role = "buff", when = "chase"},
	item_dc_mistwoods_striders = {role = "buff", when = "chase"},
	item_slippers_of_the_abyss = {role = "buff", when = "danger"},
	item_silver_edge = {role = "buff", when = "big"},
	item_invis_sword = {role = "buff", when = "big"},
	item_bloodstone = {role = "buff", when = "danger"},
	item_minotaur_horn = {role = "buff", when = "danger"},
	item_conjurers_catalyst = {role = "buff", when = "big"},
	item_dc_conjurers_catalyst = {role = "buff", when = "big"},
	item_dc_bronze_legion_gauntlets = {role = "buff", when = "danger"},
	item_dc_crusaders_sabatons = {role = "buff", when = "danger"},
	item_dc_demolitionists_boots = {role = "buff", when = "danger"},
	item_dc_tesla_coil = {role = "buff", when = "danger"},
	item_dc_explosive_spring = {role = "buff", when = "danger"},
	item_dc_ofrenda = {role = "buff", when = "big"},
	item_caduceus = {role = "buff", when = "team_hurt"},
	item_bloodslinger = {role = "buff", when = "danger"},
	item_treads_of_ermacor = {role = "buff", when = "danger", min_cd = 3},
	item_wraith_pact = {role = "self", when = "danger"},
	item_mjollnir = {role = "self", when = "danger"},
	item_solar_crest = {role = "self", when = "danger"},

	item_armlet = {role = "toggle"},
	item_berserkers_sabatons = {role = "toggle"},
	item_revenants_brooch = {role = "toggle"},

	item_shivas_guard = {role = "aoe", key = "blast_radius"},
	item_crellas_crozier = {role = "aoe", key = "active_radius"},
	item_veil_of_discord = {role = "aoe", key = "debuff_radius"},
	item_dc_havoc_hammer = {role = "aoe", key = "range"},
	item_havoc_hammer = {role = "aoe", key = "range"},
	item_dc_ogre_seal_totem = {role = "aoe", key = "radius"},
	item_ogre_seal_totem = {role = "aoe", key = "radius"},
	item_dc_pyrebrand = {role = "aoe", key = "radius"},
	item_watchers_gaze = {role = "aoe", key = "radius"},
	item_gungir = {role = "ground", key = "radius"},
	item_dc_cluster_bomb = {role = "ground", key = "radius"},
	item_blood_grenade = {role = "ground", key = "radius"},
	item_fallen_sky = {role = "ground", key = "impact_radius"},
	item_starforge = {role = "ground", key = "area_of_effect"},

	item_rod_of_atos = {role = "disable", when = "big"},
	item_orchid = {role = "disable", when = "big"},
	item_bloodthorn = {role = "disable", when = "big"},
	item_sheepstick = {role = "disable", when = "big"},
	item_abyssal_blade = {role = "disable", when = "big"},
	item_heavens_halberd = {role = "disable", when = "big"},
	item_skypiercer = {role = "disable", when = "big"},
	item_nullifier = {role = "disable", when = "big"},
	item_diffusal_blade = {role = "disable", when = "big"},
	item_dc_minotaur_horn = {role = "disable", when = "danger"},
	item_cyclone = {role = "disable", when = "hero", dodge = true},
	item_wind_waker = {role = "disable", when = "hero", dodge = true},
	item_harpoon = {role = "pull", when = "big"},

	item_dagon = {role = "nuke"},
	item_dagon_2 = {role = "nuke"},
	item_dagon_3 = {role = "nuke"},
	item_dagon_4 = {role = "nuke"},
	item_dagon_5 = {role = "nuke"},
	item_dc_devils_will = {role = "nuke"},
	item_dc_bandits_arbalest = {role = "nuke"},
	item_ethereal_blade = {role = "nuke", when = "big"},
	item_hand_of_midas = {role = "midas"},

	item_refresher = {role = "refresh"},
	item_refresher_shard = {role = "refresh"},
	item_ex_machina = {role = "refresh"},

	-- sustain: self-play only, the combo leaves these to the player
	item_mekansm = {role = "heal", when = "team_hurt"},
	item_guardian_greaves = {role = "heal", when = "team_hurt"},
	item_dc_tranquil_boots = {role = "heal", when = "sustain_hp"},
	item_tranquil_boots = {role = "heal", when = "sustain_hp"},
	item_dark_carnival_health_potion = {role = "heal", when = "hurt"},
	item_magic_wand = {role = "heal", when = "wand", charges = 6},
	item_magic_stick = {role = "heal", when = "wand", charges = 4},
	item_holy_locket = {role = "heal", when = "wand", charges = 5},
	item_faerie_fire = {role = "heal", when = "low_hp"},
	item_greater_faerie_fire = {role = "heal", when = "low_hp"},
	item_cheese = {role = "heal", when = "low_hp"},
	item_royale_with_cheese = {role = "heal", when = "low_hp"},
	item_bottle = {role = "heal", when = "hurt", charges = 1, skip_mod = "modifier_bottle_regeneration"},
	item_flask = {role = "heal", when = "ooc_hurt", skip_mod = "modifier_flask_healing"},
	item_clarity = {role = "heal", when = "ooc_mana", skip_mod = "modifier_clarity_potion"},
	item_enchanted_mango = {role = "heal", when = "mana"},
	item_dark_carnival_goblins_greed_bag_of_gold = {role = "heal", when = "always"},
	item_wand_of_the_brine = {role = "self", when = "hurt"},
	item_urn_of_shadows = {role = "heal", when = "hurt", charges = 1, skip_mod = "modifier_item_urn_heal"},
	item_spirit_vessel = {role = "heal", when = "hurt", charges = 1, skip_mod = "modifier_item_spirit_vessel_heal"},
	item_essence_distiller = {role = "heal", when = "hurt", charges = 1},
	item_soul_ring = {role = "heal", when = "soul_mana"},
	item_arcane_boots = {role = "heal", when = "team_mana"},
	item_dark_carnival_mana_potion = {role = "heal", when = "mana"},
}

-- The combo's item list, in menu order: openers, lockdown, damage, then buffs. Off by default:
-- what the dodger keeps for dodging.
fight.COMBO_ITEMS = {
	"item_blink", "item_overwhelming_blink", "item_swift_blink", "item_arcane_blink",
	"item_sheepstick", "item_abyssal_blade", "item_rod_of_atos", "item_orchid", "item_bloodthorn",
	"item_heavens_halberd", "item_skypiercer", "item_nullifier", "item_diffusal_blade", "item_dc_minotaur_horn", "item_harpoon",
	"item_dagon_5", "item_dagon_4", "item_dagon_3", "item_dagon_2", "item_dagon",
	"item_dc_devils_will", "item_ethereal_blade", "item_gungir", "item_starforge", "item_shivas_guard",
	"item_crellas_crozier", "item_veil_of_discord", "item_dc_havoc_hammer", "item_dc_ogre_seal_totem", "item_watchers_gaze",
	"item_refresher", "item_refresher_shard", "item_hand_of_midas",
	"item_crimson_guard", "item_pipe", "item_blade_mail", "item_lotus_orb", "item_pavise", "item_glimmer_cape",
	"item_dc_trickster_cloak", "item_disperser", "item_wraith_pact", "item_caduceus", "item_bloodslinger", "item_dc_ofrenda",
	"item_mask_of_madness", "item_armlet", "item_berserkers_sabatons", "item_revenants_brooch", "item_satanic", "item_mjollnir", "item_solar_crest",
	"item_bloodstone", "item_silver_edge", "item_invis_sword", "item_necronomicon", "item_necronomicon_2", "item_necronomicon_3", "item_necronomicon_4",
	"item_ancient_janggo", "item_boots_of_bearing", "item_dc_boots_of_bearing", "item_phase_boots", "item_slippers_of_the_abyss",
	"item_black_king_bar", "item_manta", "item_ghost", "item_dc_force_boots", "item_cyclone", "item_wind_waker",
}

-- the order items are tried in during a fight: get there, lock them down, then everything else
local ROLE_RANK = {heal = 0, blink = 1, toggle = 2, buff = 3, self = 3, disable = 4, pull = 4, ground = 5, aoe = 5, nuke = 6, midas = 7, refresh = 9}

-- items whose picture isn't named after the item
local ITEM_TEXTURE = {
	item_dc_boots_of_bearing = "boots_of_bearing", item_dc_tranquil_boots = "tranquil_boots", item_dc_force_boots = "force_boots",
	item_dc_minotaur_horn = "minotaur_horn", item_dc_havoc_hammer = "havoc_hammer", item_necronomicon_4 = "demonicon",
	item_dc_trickster_cloak = "trickster_cloak", item_dc_ogre_seal_totem = "ogre_seal_totem", item_dc_ofrenda = "ofrenda",
	item_dc_devils_will = "dark_carnival_game_mode/devils_will",
	item_dark_carnival_health_potion = "dark_carnival_game_mode/dark_carnival_health_potion",
	item_dark_carnival_mana_potion = "dark_carnival_game_mode/dark_carnival_mana_potion",
}

---@param name string
---@return string
function fight.item_icon_path(name)
	return "panorama/images/items/" .. (ITEM_TEXTURE[name] or name:sub(6)) .. "_png.vtex_c"
end

---@param name string
---@return string
function fight.spell_icon_path(name)
	return "panorama/images/spellicons/" .. name:gsub("_dc$", "") .. "_png.vtex_c"
end
--#endregion

--#region Units
local INVULNERABLE = Enum.ModifierState.MODIFIER_STATE_INVULNERABLE
local UNTARGETABLE = Enum.ModifierState.MODIFIER_STATE_UNTARGETABLE
local OUT_OF_GAME = Enum.ModifierState.MODIFIER_STATE_OUT_OF_GAME
local MAGIC_IMMUNE = Enum.ModifierState.MODIFIER_STATE_MAGIC_IMMUNE
local SILENCED = Enum.ModifierState.MODIFIER_STATE_SILENCED
local MUTED = Enum.ModifierState.MODIFIER_STATE_MUTED
local HEXED = Enum.ModifierState.MODIFIER_STATE_HEXED

local function disabled(npc)
	return NPC.IsStunned(npc) or NPC.HasState(npc, HEXED)
end

-- last two sightings of each unit, to lead moving targets
local seen = {}

---@param npc userdata
---@return number x, number y, number vx, number vy
local function motion(npc)
	local pos = Entity.GetAbsOrigin(npc)
	local now = GameRules.GetGameTime()
	local key = Entity.GetIndex(npc)
	local s = seen[key]
	if not s then
		seen[key] = {x = pos.x, y = pos.y, t = now, vx = 0, vy = 0}
		return pos.x, pos.y, 0, 0
	end
	local dt = now - s.t
	if dt > 0.05 then
		if dt < 0.6 then
			-- smoothed, so one stutter step doesn't throw the aim
			s.vx = s.vx * 0.4 + (pos.x - s.x) / dt * 0.6
			s.vy = s.vy * 0.4 + (pos.y - s.y) / dt * 0.6
		else
			s.vx, s.vy = 0, 0
		end
		s.x, s.y, s.t = pos.x, pos.y, now
	end
	return pos.x, pos.y, s.vx, s.vy
end

function fight.forget()
	seen = {}
	threat.forget()
end

---@param npc userdata
---@return boolean
local function hittable(npc)
	return Entity.IsAlive(npc) and not Entity.IsDormant(npc) and not NPC.IsWaitingToSpawn(npc)
		and not NPC.HasState(npc, INVULNERABLE) and not NPC.HasState(npc, UNTARGETABLE) and not NPC.HasState(npc, OUT_OF_GAME)
end

-- Every enemy worth hitting near `center`, with how much each one matters. Heroes count most so
-- that in the FFA arena a hero standing in a creep pack still decides the aim.
---@param hero userdata
---@param center Vector
---@param radius number
---@return table[]
-- Big Top Brawl: the other players stay on our team but are the ones to fight
fight.brawl = false

function fight.enemies(hero, center, radius)
	local out = {}
	local list = NPCs.InRadius(center, radius, Entity.GetTeamNum(hero), Enum.TeamType.TEAM_ENEMY, true, true) or {}
	if fight.brawl then
		for _, npc in ipairs(NPCs.InRadius(center, radius, Entity.GetTeamNum(hero), Enum.TeamType.TEAM_FRIEND, true, true) or {}) do
			if npc ~= hero and NPC.IsHero(npc) and not NPC.IsIllusion(npc) and not fight.is_double(npc) then list[#list + 1] = npc end
		end
	end
	for _, npc in ipairs(list) do
		local name = NPC.GetUnitName(npc)
		-- crates/vases are loot; Cogliacci daggers and bounce balls are hazard movers, not attack targets
		if hittable(npc) and name ~= "npc_dota_thinker" and name ~= "npc_dota_crate" and name ~= "npc_dota_vase"
			and name ~= "npc_dota_cogliacci_impalement_dagger" and name ~= "npc_dota_cogliacci_bounce_ball" then
			local x, y, vx, vy = motion(npc)
			local model
			vx, vy, model = threat.observe(npc, x, y, vx, vy)
			local oz = Entity.GetAbsOrigin(npc).z
			local is_hero = NPC.IsHero(npc)
			-- finale bosses (the automatons, Cogliacci) by name too, in case the flags don't say so
			local big = is_hero or NPC.IsBoss(npc) or NPC.IsAncient(npc) or name:find("_automaton$") ~= nil
				or name:find("cogliacci", 1, true) ~= nil
			local hp, max = Entity.GetHealth(npc), math.max(1, Entity.GetMaxHealth(npc))
			local weight = is_hero and 4 or big and 3 or 1
			-- finish off what is already low
			weight = weight + (1 - hp / max) * 0.5
			-- a local server shows units in the dark too, but only visible ones can be targeted
			out[#out + 1] = {npc = npc, name = name, x = x, y = y, z = oz, vx = vx, vy = vy, hero = is_hero, big = big, hp = hp,
				weight = weight, hull = NPC.GetHullRadius(npc) or 24, immune = NPC.HasState(npc, MAGIC_IMMUNE),
				visible = NPC.IsVisible(npc), model = model}
		end
	end
	return out
end

---@param hero userdata
---@return number, number
local function origin(hero)
	local p = Entity.GetAbsOrigin(hero)
	return p.x, p.y
end

local function dist(ax, ay, bx, by)
	local dx, dy = ax - bx, ay - by
	return math.sqrt(dx * dx + dy * dy)
end
--#endregion

--#region Aiming
local RADIUS_KEYS = {"radius", "aoe_radius", "area_of_effect", "impact_radius", "blast_radius", "explosion_radius",
	"damage_radius", "active_radius", "debuff_radius", "light_strike_array_aoe", "hit_radius", "trap_radius",
	"whirling_radius", "starfall_radius", "shock_radius", "torrent_radius", "slow_radius", "burn_radius", "aoe", "radius_tooltip",
	"leap_radius"}
local WIDTH_KEYS = {"width", "end_radius", "collision_radius", "start_radius", "arrow_width", "wave_width", "dragon_slave_width_end",
	"spear_width", "blast_width_end", "ghostship_width", "radius_end", "width_end", "hook_width"}
local LENGTH_KEYS = {"distance", "length", "range", "dash_range", "arrow_range", "dragon_slave_distance", "spear_range",
	"travel_distance", "ghostship_distance", "blast_range", "max_distance"}
local SPEED_KEYS = {"speed", "projectile_speed", "arrow_speed", "wave_speed", "dragon_slave_speed", "spear_speed", "travel_speed"}

-- never pressed on their own: second halves of two-part spells, Invoker orbs, invis, swaps,
-- tree and clone spells, the revive-spot picker. Largo abilities: the Rhapsody/ult + song
-- inputs are Rhapsody inputs; his Frogstomp/Lick/Croak go through largo_step's util block
local SKIP = {"_stop$", "_release$", "_end$", "_cancel$", "^kunkka_return", "return_chakram", "^invoker_quas", "^invoker_wex",
	"^invoker_exort", "^invoker_invoke", "ghost_walk", "^mirana_invis", "switch_weapons", "timber_chain", "minefield_sign",
	"companion_run", "crystal_clone", "^hoodwink_sharpshooter", "switch_stance", "^mirana_leap", "^dark_carnival_respawn$",
	"largo_song", "amphibian_rhapsody", "bullbelly", "hotfeet", "island_elixir", "good_vibrations"}
-- spells that save a life: only on ourselves, only when it is about to end
local SAVES = {shallow_grave = true, false_promise = true}

---@param name string
---@return boolean
function fight.skipped(name)
	local base = name:gsub("_dc$", "")
	for _, pattern in ipairs(SKIP) do
		if base:find(pattern) then return true end
	end
	return false
end

local function is_save(name)
	local base = name:gsub("_dc$", "")
	for key in pairs(SAVES) do
		if base:find(key, 1, true) then return true end
	end
	return false
end

local B_HIDDEN, B_PASSIVE, B_NO_TARGET, B_UNIT, B_POINT, B_AOE = 1, 2, 4, 8, 16, 32
-- only the low bits; the high ones moved between patches and don't match the docs
local B_TOGGLE, B_DIRECTIONAL, B_ATTACK = 512, 1024, 131072
local TEAM_ENEMY_BIT = 2

local function has(flags, bit)
	return flags % (bit * 2) >= bit
end

---@param ability userdata
---@param keys string[]
---@return number
local function special(ability, keys)
	local level = math.max(1, Ability.GetLevel(ability))
	for _, key in ipairs(keys) do
		local v = Ability.GetLevelSpecialValueFor(ability, key, level)
		if v and v > 0 then return v end
	end
	return 0
end

-- How to aim a spell, read from its own flags and values so any hero works.
---@param ability userdata
---@return {kind: string, radius: number, width: number, length: number, speed: number, delay: number, range: number}|nil
function fight.spell_info(ability)
	local flags = Ability.GetBehavior(ability, false) or Ability.GetBehavior(ability) or 0
	local ability_name = (Ability.GetName(ability) or ""):lower()
	local has_active = has(flags, B_NO_TARGET) or has(flags, B_POINT) or has(flags, B_UNIT) or has(flags, B_TOGGLE)
	if (has(flags, B_PASSIVE) or has(flags, B_ATTACK)) and not has_active then return nil end
	local info = {
		radius = special(ability, RADIUS_KEYS),
		width = 0, length = 0,
		speed = special(ability, SPEED_KEYS),
		delay = Ability.GetCastPoint(ability, false) or Ability.GetCastPoint(ability, true) or 0,
		range = Ability.GetCastRange(ability) or 0,
	}
	if ability_name:find("counter_helix", 1, true) and info.radius <= 0 then
		info.radius = 275
	end
	local enemy_unit = has(flags, B_UNIT) and has(Ability.GetTargetTeam(ability) or 0, TEAM_ENEMY_BIT)
	if ability_name:find("ion_shell", 1, true) or ability_name:find("bristling_shield", 1, true) then
		-- Dark Seer's shell («щиток»): a carrier buff; it wants a DURABLE FRIENDLY BODY, never a creep.
		info.kind = "shell"
		return info
	end
	if ability_name:find("arc_warden_tempest_double", 1, true) or ability_name:find("arc_warden_summon_runes", 1, true) then
		-- Arc Warden's double and Runic Infusion's runes come out next to us: we fight beside the
		-- double and walk over the runes, so neither goes into the middle of the pack
		info.kind = "summon"
		info.flags = flags
		return info
	end
	if ability_name:find("magnetic_field", 1, true) then
		-- Arc Warden's Magnetic Field: a dome to stand in, not a circle to drop on the creeps
		info.kind = "dome"
		return info
	end
	if is_save(Ability.GetName(ability)) then
		info.kind = "save"
	elseif has(flags, B_TOGGLE) then
		info.kind = "toggle"
	elseif enemy_unit and has(flags, B_POINT) then
		-- unit-or-point spells (Dragon Slave, Venomous Gale...) hit more when aimed at the ground
		info.width = special(ability, WIDTH_KEYS)
		if info.width > 0 or (info.speed > 0 and info.radius > 0 and info.radius <= 200) then
			info.kind = "line"
			info.width = math.max(info.width, info.radius * 2)
			info.length = math.max(special(ability, LENGTH_KEYS), info.range)
		elseif info.radius > 0 then
			info.kind = "ground"
		else
			info.kind = "unit"
		end
	elseif enemy_unit then
		info.kind = "unit"
	elseif has(flags, B_UNIT) and not has(flags, B_POINT) then
		info.kind = "self"
	elseif has(flags, B_POINT) then
		info.width = special(ability, WIDTH_KEYS)
		-- a projectile with a small radius is a skillshot line, not a circle on the ground
		local projectile = info.speed > 0 and info.radius > 0 and info.radius <= 200
		if projectile then info.width = math.max(info.width, info.radius * 2) end
		if has(flags, B_DIRECTIONAL) or projectile or (info.width > 0 and not has(flags, B_AOE)) then
			info.kind = "line"
			info.length = math.max(special(ability, LENGTH_KEYS), info.range)
			if info.width <= 0 then info.width = 150 end
		else
			info.kind = "ground"
		end
	elseif has(flags, B_NO_TARGET) then
		info.kind = info.radius > 0 and "around" or "buff"
	else
		return nil
	end
	return info
end

-- where a unit will be after `delay` seconds plus the flight time from (fx, fy)
local function lead(u, fx, fy, delay, speed)
	local t = delay
	if speed and speed > 0 then t = t + dist(fx, fy, u.x, u.y) / speed end
	t = math.min(t, 1.2)
	return u.x + u.vx * t, u.y + u.vy * t
end

local function circle_score(units, cx, cy, radius, delay)
	local score, hits = 0, 0
	for _, u in ipairs(units) do
		local px, py = lead(u, cx, cy, delay)
		if dist(px, py, cx, cy) <= radius + u.hull * 0.5 then
			score, hits = score + u.weight, hits + 1
		end
	end
	return score, hits
end

-- Best centre for a circle: try every unit, the middle of every close pair and the middle of
-- everything around each unit, keep the spot that covers the most weight in range.
---@return number|nil x, number y, number score, number hits
function fight.best_circle(hx, hy, units, radius, range, delay, focus)
	local cands = {}
	for i, a in ipairs(units) do
		local ax, ay = lead(a, hx, hy, delay)
		cands[#cands + 1] = {ax, ay}
		local sx, sy, n = 0, 0, 0
		for j, b in ipairs(units) do
			local bx, by = lead(b, hx, hy, delay)
			local d = dist(ax, ay, bx, by)
			if d <= radius * 2 then
				sx, sy, n = sx + bx, sy + by, n + 1
				if j > i then cands[#cands + 1] = {(ax + bx) / 2, (ay + by) / 2} end
			end
		end
		if n > 1 then cands[#cands + 1] = {sx / n, sy / n} end
	end
	local best, bx, by, bhits = -1, nil, nil, 0
	for _, c in ipairs(cands) do
		local cx, cy = c[1], c[2]
		local d = dist(hx, hy, cx, cy)
		if d > range and d > 0 then
			-- pull it back into range along the same line; the far edge still reaches
			cx, cy = hx + (cx - hx) / d * range, hy + (cy - hy) / d * range
		end
		local score, hits = circle_score(units, cx, cy, radius, delay)
		if focus and dist(focus.x, focus.y, cx, cy) > radius then
			local fmul = focus.hero and 0.55 or (focus.big and 0.78 or 0.94)
			score = score * fmul
		end
		-- a tie goes to the closer spot
		score = score - d * 0.0001
		if score > best then best, bx, by, bhits = score, cx, cy, hits end
	end
	return bx, by, best, bhits
end

-- Best direction for a line from the hero: aim at each unit and count who else is in the lane.
function fight.best_line(hx, hy, units, width, length, speed, delay, focus)
	local best, tx, ty, bhits = -1, nil, nil, 0
	for _, aim in ipairs(units) do
		local ax, ay = lead(aim, hx, hy, delay, speed)
		local d = dist(hx, hy, ax, ay)
		if d > 1 and d <= length + 100 then
			local dx, dy = (ax - hx) / d, (ay - hy) / d
			local score, hits, hit_focus = 0, 0, false
			for _, u in ipairs(units) do
				local px, py = lead(u, hx, hy, delay, speed)
				local along = (px - hx) * dx + (py - hy) * dy
				local side = math.abs((px - hx) * dy - (py - hy) * dx)
				if along >= 0 and along <= length and side <= width / 2 + u.hull * 0.5 then
					score, hits = score + u.weight, hits + 1
					if focus and u.npc == focus.npc then hit_focus = true end
				end
			end
			if focus and not hit_focus then
				local fmul = focus.hero and 0.78 or (focus.big and 0.88 or 0.95)
				score = score * fmul
			end
			if score > best then best, tx, ty, bhits = score, ax, ay, hits end
		end
	end
	return tx, ty, best, bhits
end

---@return table|nil
function fight.nearest(x, y, units)
	local best, pick = math.huge, nil
	for _, u in ipairs(units) do
		local d = dist(x, y, u.x, u.y)
		if d < best then best, pick = d, u end
	end
	return pick
end

-- Who a single-target spell should go on: the focus if it's in reach, otherwise whoever has
-- the most company (for bounces and splashes) or matters most.
function fight.best_unit(hx, hy, units, range, radius, focus, magic)
	if focus and focus.visible ~= false and dist(hx, hy, focus.x, focus.y) <= range + 150 and not (magic and focus.immune) then return focus end
	local best, pick = -1, nil
	for _, u in ipairs(units) do
		if not (magic and u.immune) and u.visible ~= false then
			local d = dist(hx, hy, u.x, u.y)
			local score = u.weight
			if radius > 0 then score = circle_score(units, u.x, u.y, radius, 0) end
			if d > range + 150 then score = score * 0.3 end
			if disabled(u.npc) then score = score * 0.7 end
			score = score - d * 0.0002
			if score > best then best, pick = score, u end
		end
	end
	return pick
end
--#endregion

--#region Casting
-- One fight snapshot, built once per tick by the caller.
---@class FightCtx
---@field hero userdata
---@field player userdata
---@field units table[]
---@field focus table|nil
---@field big boolean        a hero, a boss or a crowd is in the fight
---@field hp number          our health share, 0..1
---@field mana number        our mana share, 0..1
---@field tag string         order identifier, so the dodger and the other scripts can tell us apart
---@field push boolean|nil   when true, pushes orders to OnPrepareUnitOrders so external dodgers see them
---@field min_hits number    how many creeps an AoE has to catch when there is no hero in it

---@param hero userdata
---@param units table[]
---@param focus table|nil
---@param tag string
---@param push boolean|nil
---@return FightCtx
function fight.context(hero, units, focus, tag, push)
	local big, heroes = false, 0
	for _, u in ipairs(units) do
		if u.big then big = true end
		if u.hero then heroes = heroes + 1 end
	end
	if #units >= 4 then big = true end
	return {
		hero = hero, player = Players.GetLocal(), units = units, focus = focus, big = big, heroes = heroes,
		hp = Entity.GetHealth(hero) / math.max(1, Entity.GetMaxHealth(hero)),
		mana = NPC.GetMana(hero) / math.max(1, NPC.GetMaxMana(hero)),
		tag = tag, push = push == true, min_hits = 2,
	}
end

-- an order just sent hasn't started the cooldown yet; don't send it twice
local sent = {}

local function mark(ability)
	sent[Entity.GetIndex(ability)] = GameRules.GetGameTime()
end

-- Spells that provide high value even on a single chasing target (wards, mines, persistent AoE zones, active Counter Helix)
local SINGLE_OK = {"plague_ward", "land_mines", "sticky_bomb", "the_calling", "frogstomp", "shrapnel", "ion_shell", "counter_helix"}

local function single_ok_spell(ability)
	local name = Ability.GetName(ability) or ""
	for _, kw in ipairs(SINGLE_OK) do
		if name:find(kw, 1, true) then return true end
	end
	return false
end

local function ready(hero, ability)
	if not ability or Ability.GetLevel(ability) <= 0 or Ability.IsHidden(ability) then return false end
	local last = sent[Entity.GetIndex(ability)]
	if last and GameRules.GetGameTime() - last < 0.32 + (Ability.GetCastPoint(ability, true) or 0) then return false end
	return Ability.IsCastable(ability, NPC.GetMana(hero))
end

-- a chakram keeps burning mana until called back; where ours landed
local CHAKRAMS = {{"shredder_chakram", "shredder_return_chakram"}, {"shredder_chakram_2", "shredder_return_chakram_2"}}
local chakram_spot = {}

local function cast_point(ability, x, y, ctx)
	Ability.CastPosition(ability, Vector(x, y, Entity.GetAbsOrigin(ctx.hero).z), false, ctx.push == true, true, ctx.tag)
	mark(ability)
	local name = Ability.GetName(ability)
	if name:find("^shredder_chakram") then chakram_spot[name] = Vector(x, y, Entity.GetAbsOrigin(ctx.hero).z) end
	return true
end

local function attack_damage(hero)
	return (NPC.GetMinDamage(hero) or 0) + (NPC.GetBonusDamage(hero) or 0)
end

-- Hit points the spell would land on, minus one swing: when a single attack finishes everything
-- it hits, the spell is wasted.
local function hp_in(units, hits_of, hero)
	local total = 0
	for _, u in ipairs(units) do
		if hits_of(u) then total = total + (u.big and math.huge or u.hp) end
	end
	return total - attack_damage(hero) * 1.2
end


-- Real stakes for a precious spell: a boss or an enemy hero in the fight, or a crowd of
-- creeps that will NOT keel over to the next swing or two. Five creeps at a sliver of
-- their health are already dead to right-clicks; the ult there is wasted mana and a wasted
-- cooldown (user report: ults fired into a nearly-cleared 100 HP pack).
-- Ultimates and long cooldowns wait for a hero, a boss or a real pack.
local function precious(ability)
	if Ability.IsUltimate(ability) then return true end
	return (Ability.GetCooldownLength(ability) or 0) >= 30
end

local function precious_ok(ctx)
	local careful = DC_COMBAT.careful() == true
	local heavy = 0
	for _, u in ipairs(ctx.units or {}) do
		if u.big or u.hero then return true end
		if (u.hits_to_kill or 99) > (careful and 2.6 or 2.0) then heavy = heavy + 1 end
	end
	-- A genuine crowd (5+ bodies) is a valid ult window even if every mob dies to one hit;
	-- the ult wipes the room and the DPS payoff is real. Careful mode keeps the strict bar.
	return heavy >= (careful and 6 or 3) or (not careful and #(ctx.units or {}) >= 5)
end

-- An AoE is worth it when it catches a hero or boss, enough creeps, or 1 meaningful target while kiting / as a caster.
local function worth(score, hits, ctx, ability)
	if hits <= 0 then return false end
	-- An ultimate/long-cooldown does not fire on a pack that is already dying; bosses, heroes
	-- and healthy crowds only.
	if ability and precious(ability) and not precious_ok(ctx) then return false end
	if score >= 3 then return true end
	if hits >= ctx.min_hits or (#ctx.units < ctx.min_hits and hits >= #ctx.units) then return true end
	if ability and not Ability.IsUltimate(ability) then
		local cd = Ability.GetCooldownLength(ability) or 0
		if single_ok_spell(ability) and (ctx.mana >= 0.18 or (Ability.GetManaCost(ability) or 0) <= 0) then return true end
		if cd <= 16 and ((ctx.kiting and ctx.mana >= 0.25) or (ctx.caster and ctx.mana >= 0.36)) and score >= 1 then
			return true
		end
	end
	return false
end


-- In a big fight, don't spend the mana a ready ultimate needs on something smaller.
local function leaves_ult_mana(hero, ability, ctx)
	if not ctx.big then return true end
	for i = 0, 5 do
		local ult = NPC.GetAbilityByIndex(hero, i)
		if ult and ult ~= ability and Ability.IsUltimate(ult) and Ability.GetLevel(ult) > 0 and Ability.GetCooldown(ult) < 3 then
			if NPC.GetMana(hero) - (Ability.GetManaCost(ability) or 0) < (Ability.GetManaCost(ult) or 0) then return false end
		end
	end
	return true
end

local function fighting_range(ctx)
	return NPC.GetAttackRange(ctx.hero) + NPC.GetAttackRangeBonus(ctx.hero) + 250
end

-- Stack & Burst: an ultimate or long-cooldown AoE against plain creeps waits for the pack.
-- It fires once the area holds enough of the fight (STACK.min_hits, or STACK.share of the enemies
-- around), and never waits longer than STACK.hold_max - after that the old rules decide.
-- Bosses, enemy heroes and a hurt hero skip the wait, as before.
fight.STACK = {
	enabled = true,   -- self-play's "Stack & Burst" switch
	min_hits = 4,
	share = 0.45,     -- of the enemies within `near` of us
	near = 1200,
	hold_max = 2.5,   -- seconds a ready spell may wait for the pack
	hurt_hp = 0.40,   -- below this, fire at whatever is there
	-- Spells with their own rule (matched by a part of the ability name): they fire only on `hits`
	-- enemies caught, or at a boss when `boss`; no time-out, no low-HP shortcut.
	SPELLS = {
		noxious_plague = {hits = 10, boss = true}, -- Venomancer: a real pack or the boss
	},
}
local stack_hold = {} -- ability entindex -> {since, last}

local function spell_rule(ability)
	local name = Ability.GetName(ability) or ""
	for key, rule in pairs(fight.STACK.SPELLS) do
		if name:find(key, 1, true) then return rule end
	end
	return nil
end

-- the hits a gather has to bring for this spell (nil: the general rule)
function fight.stack_need(ability)
	local rule = fight.STACK.enabled and spell_rule(ability)
	return rule and rule.hits or nil
end

local function big_within(units, x, y, r)
	for _, u in ipairs(units) do
		if u.big and dist(x, y, u.x, u.y) <= r + (u.hull or 24) * 0.5 then return true end
	end
	return false
end

-- set by self-play's run log: called for every ultimate / long-cooldown AoE that really went out
fight.on_cast = nil
local function report_cast(ability, kind, hits)
	if fight.on_cast and precious(ability) then pcall(fight.on_cast, Ability.GetName(ability), kind, hits) end
end

-- Casts are checked: an order that hasn't started the cooldown by cast point + VERIFY_GRACE didn't
-- happen (target out of reach or untargetable, cast interrupted). That target is left alone by the
-- spell for FAIL_BACKOFF seconds (a spell without a target backs off itself), and the try is
-- reported through fight.on_cast_fail. Spells without a cooldown can't be checked and aren't.
local VERIFY_GRACE, FAIL_BACKOFF = 0.7, 5
local pending = {}   -- ability entindex -> {ability, at, wait, kind, hits, target}
local failed_on = {} -- "ability entindex:target entindex" -> game time until it may try again
fight.on_cast_fail = nil

local function charges_of(ability)
	local ok, c = pcall(Ability.GetCurrentCharges, ability)
	return ok and type(c) == "number" and c or nil
end

local function issued(ability, kind, hits, target)
	if (Ability.GetCooldownLength(ability) or 0) <= 0 and not charges_of(ability) then
		report_cast(ability, kind, hits)
		return
	end
	-- the double's spells are checked against the double's mana
	local ok_o, owner = pcall(Ability.GetOwner, ability)
	local caster = ok_o and owner or Heroes.GetLocal()
	pending[Entity.GetIndex(ability)] = {ability = ability, at = GameRules.GetGameTime(), kind = kind, hits = hits,
		target = target, wait = (Ability.GetCastPoint(ability, true) or 0) + VERIFY_GRACE,
		charges = charges_of(ability), caster = caster, mana = caster and NPC.GetMana(caster) or nil,
		cost = Ability.GetManaCost(ability) or 0}
end

-- the order went out: cooldown started, a charge was used, or the mana for it was spent
local function went_off(p)
	local ok, cd = pcall(Ability.GetCooldown, p.ability)
	if not ok then return nil end
	if (cd or 0) > 0 then return true end
	local c = charges_of(p.ability)
	if p.charges and c and c < p.charges then return true end
	if p.caster and p.mana and p.cost > 0 then
		local ok_m, m = pcall(NPC.GetMana, p.caster)
		if ok_m and m and m <= p.mana - p.cost * 0.9 then return true end
	end
	return false
end

local function target_failed(ability, npc)
	local until_t = failed_on[Entity.GetIndex(ability) .. ":" .. Entity.GetIndex(npc)]
	return until_t ~= nil and GameRules.GetGameTime() < until_t
end

function fight.verify_casts()
	local t = GameRules.GetGameTime()
	for key, p in pairs(pending) do
		local off = went_off(p)
		if off then
			pending[key] = nil
			report_cast(p.ability, p.kind, p.hits)
		elseif off == nil or t < p.at then
			pending[key] = nil -- ability gone, or a new match
		elseif t - p.at > p.wait then
			pending[key] = nil
			local tname
			if p.target then
				local ok_i, ti = pcall(Entity.GetIndex, p.target)
				if ok_i then failed_on[key .. ":" .. ti] = t + FAIL_BACKOFF end
				local ok_n, n = pcall(NPC.GetUnitName, p.target)
				tname = ok_n and n or nil
			else
				sent[key] = t + FAIL_BACKOFF -- ready() waits until this is in the past
			end
			if fight.on_cast_fail then pcall(fight.on_cast_fail, Ability.GetName(p.ability), p.kind, tname) end
		end
	end
	for k, until_t in pairs(failed_on) do
		if t >= until_t or t < until_t - FAIL_BACKOFF - 1 then failed_on[k] = nil end
	end
end

-- true: fire now; false: keep it for a tighter pack. boss_in: a boss would be caught.
local function stack_ripe(ability, ctx, hits, boss_in)
	local S = fight.STACK
	if not S.enabled then return true end
	local rule = spell_rule(ability)
	if rule then return hits >= rule.hits or (rule.boss and boss_in == true) end
	if not precious(ability) or ctx.hp < S.hurt_hp then return true end
	for _, u in ipairs(ctx.units) do
		if u.big or u.hero then return true end
	end
	local hx, hy = origin(ctx.hero)
	local near = 0
	for _, u in ipairs(ctx.units) do
		if dist(hx, hy, u.x, u.y) <= S.near then near = near + 1 end
	end
	local key = Entity.GetIndex(ability)
	local t = GameRules.GetGameTime()
	local h = stack_hold[key]
	if hits >= math.max(S.min_hits, math.ceil(near * S.share)) then
		stack_hold[key] = nil
		return true
	end
	-- a hold only counts while the fight is continuous; a fresh fight starts a fresh wait
	if not h or t - h.last > 1.0 or t < h.since then
		h = {since = t, last = t}
		stack_hold[key] = h
	end
	h.last = t
	if t - h.since >= S.hold_max then
		stack_hold[key] = nil
		return true
	end
	ctx.stack_waiting = true
	return false
end

-- Is this worth a spell at all, given who it lands on?
local function spell_worth(ability, ctx, score, burn)
	if precious(ability) and not precious_ok(ctx) then return false end
	if burn <= 0 then return false end
	return leaves_ult_mana(ctx.hero, ability, ctx)
end

-- Cast one hero spell the best way it can be used right now. True when an order went out.
---@param ability userdata
---@param ctx FightCtx
---@return boolean
local function ally_stats(ctx)
	if ctx._ally_done then return ctx._ally_hp, ctx._ally_mana, ctx._ally_unit end
	ctx._ally_done = true
	local hero = ctx.hero
	local hx, hy = origin(hero)
	local min_hp, min_mp, hurt_u = 1, 1, nil
	local team = Entity.GetTeamNum(hero)
	local near = Heroes.InRadius(Vector(hx, hy, 0), 1150, team, Enum.TeamType.TEAM_FRIEND, true, true)
	for _, u in ipairs(near or {}) do
		if u ~= hero and Entity.IsAlive(u) and not NPC.IsIllusion(u) then
			local uhp = Entity.GetHealth(u) / math.max(1, Entity.GetMaxHealth(u))
			if uhp < min_hp then min_hp, hurt_u = uhp, u end
			local mxm = NPC.GetMaxMana(u)
			if mxm and mxm > 0 then
				local ump = NPC.GetMana(u) / mxm
				if ump < min_mp then min_mp = ump end
			end
		end
	end
	ctx._ally_hp, ctx._ally_mana, ctx._ally_unit = min_hp, min_mp, hurt_u
	return min_hp, min_mp, hurt_u
end

-- Ion Shell («щиток») bookkeeping: never dump the carrier buff on creeps, and never
-- re-shell a friendly we covered in the last ~18s. Game time resets between matches, so the
-- table re-arms itself whenever the clock jumps backwards.
local shell_mem = {self_at = -99, ally = {}, last_seen = 0}

function fight.cast_spell(ability, ctx)
	fight.verify_casts()
	local hero = ctx.hero
	if not ready(hero, ability) or NPC.HasState(hero, SILENCED) or #ctx.units == 0 then return false end
	local info = fight.spell_info(ability)
	if not info and Ability.IsUltimate(ability) then
		-- A unit/no-target ult whose behavior we cannot classify (e.g. Legion Commander's Duel,
		-- Venomancer's noxious_plague when the AoE radius special is unreadable) must still be
		-- castable — silently never firing is the reported bug. Rebuild a sane shape instead.
		local b = (Ability.GetBehavior and (Ability.GetBehavior(ability, true) or Ability.GetBehavior(ability, false))) or 0
		local team = (Ability.GetTargetTeam and Ability.GetTargetTeam(ability)) or 0
		local base = {radius = 300, width = 0, length = 0, speed = 0,
			delay = (Ability.GetCastPoint and Ability.GetCastPoint(ability, false)) or 0,
			range = (Ability.GetCastRange and Ability.GetCastRange(ability)) or 0}
		if has(b, B_UNIT) then
			base.kind = has(team, TEAM_ENEMY_BIT) and "unit" or "self"
		elseif has(b, B_NO_TARGET) then
			base.kind = "around"
		elseif has(b, B_POINT) then
			base.kind = "ground"
		end
		if base.kind then
			if Log and Log.Write then Log.Write("[DC-Fight] ult fallback: " .. tostring(Ability.GetName(ability)) .. " => " .. base.kind) end
			info = base
		end
	end
	if not info then return false end
	if ctx.max_cast_point and (info.delay or 0) > ctx.max_cast_point then return false end
	local hx, hy = origin(hero)
	local range = info.range + NPC.GetCastRangeBonus(hero)
	local units = ctx.units

	if info.kind == "save" then
		local near = fight.nearest(hx, hy, units)
		if ctx.hp > 0.3 or not near or dist(hx, hy, near.x, near.y) > 900 then return false end
		Ability.CastTarget(ability, hero, false, ctx.push == true, true, ctx.tag)
		mark(ability)
		return true
	elseif info.kind == "shell" then
		-- Ion Shell never goes on creeps: it rides a DURABLE FRIENDLY BODY. Pick the friendly
		-- hero (self included) with the most enemies standing around them right now, skipping
		-- anyone we shelled in the last ~18 seconds.
		local t = GameRules.GetGameTime()
		if (shell_mem.last_seen or 0) > t + 30 then shell_mem.self_at, shell_mem.ally = -99, {} end
		shell_mem.last_seen = t
		local function enemies_around(px, py)
			local n = 0
			for _, u in ipairs(units) do
				if dist(px, py, u.x, u.y) <= 280 then n = n + 1 end
			end
			return n
		end
		local best, best_n = nil, -1
		if (t - (shell_mem.self_at or -99)) >= 18 then
			best, best_n = hero, enemies_around(hx, hy)
		end
		local team = Entity.GetTeamNum(hero)
		local ok_r, allies = pcall(Heroes.InRadius, Vector(hx, hy, 0), 820, team, Enum.TeamType.TEAM_FRIEND, true, true)
		if ok_r and type(allies) == "table" then
			for _, a in ipairs(allies) do
				if a ~= hero and Entity.IsAlive(a) and not NPC.IsIllusion(a) then
					local ai = Entity.GetIndex(a)
					if (t - (shell_mem.ally[ai] or -99)) >= 18 then
						local ap = Entity.GetAbsOrigin(a)
						local n = enemies_around(ap.x, ap.y)
						if n > best_n then best, best_n = a, n end
					end
				end
			end
		end
		if not best then return false end
		Ability.CastTarget(ability, best, false, ctx.push == true, true, ctx.tag)
		mark(ability)
		if best == hero then
			shell_mem.self_at = t
		else
			shell_mem.ally[Entity.GetIndex(best)] = t
			for k, v in pairs(shell_mem.ally) do if t - v > 30 then shell_mem.ally[k] = nil end end
		end
		return true
	elseif info.kind == "summon" then
		-- once a fight worth it is on: a boss, a pack, or us getting hurt
		local near = fight.nearest(hx, hy, units)
		if not near or dist(hx, hy, near.x, near.y) > math.max(fighting_range(ctx), 800) then return false end
		if not (ctx.big or #units >= 3 or ctx.hp < 0.6) then return false end
		if has(info.flags, B_UNIT) then
			Ability.CastTarget(ability, hero, false, ctx.push == true, true, ctx.tag)
			mark(ability)
		elseif has(info.flags, B_POINT) then
			cast_point(ability, hx, hy, ctx)
		else
			Ability.CastNoTarget(ability, false, ctx.push == true, true, ctx.tag)
			mark(ability)
		end
		issued(ability, "summon", #units)
		return true
	elseif info.kind == "dome" then
		-- under our own feet once the fight is on, so we fight from inside it
		local near = fight.nearest(hx, hy, units)
		local reach = math.max(fighting_range(ctx), 700)
		if not near or dist(hx, hy, near.x, near.y) > reach then return false end
		if not (ctx.big or #units >= 2 or ctx.hp < 0.65) then return false end
		cast_point(ability, hx, hy, ctx)
		return true
	elseif info.kind == "toggle" then
		if Ability.GetToggleState(ability) then return false end
		Ability.Toggle(ability, false, ctx.push == true, true, ctx.tag)
		mark(ability)
		return true
	elseif info.kind == "buff" or info.kind == "self" then
		-- self buffs (Croak, Ion Shell, Surge, Press the Attack, Scurry...) fire while kiting/casting too, not only in melee range
		local near = fight.nearest(hx, hy, units)
		local reach = math.max(fighting_range(ctx), range, (ctx.kiting or ctx.caster) and 920 or 650)
		if not near or dist(hx, hy, near.x, near.y) > reach then return false end
		local burn = hp_in(units, function(u) return dist(hx, hy, u.x, u.y) <= math.max(920, reach) end, hero)
		local need_n = (ctx.kiting or ctx.hp < 0.65 or (ctx.caster and ctx.mana >= 0.4)) and 1 or 2
		if not (ctx.big or #units >= need_n) or not spell_worth(ability, ctx, near.weight, burn) then return false end
		if info.kind == "self" then
			-- unit-friendly spells go to the teammate in real trouble when we are clearly healthier
			-- (Surge on the fleeing ally, Press the Attack on the burning carry), else on us
			local tgt = hero
			local ahp, _, au = ally_stats(ctx)
			if au then
				local ap = Entity.GetAbsOrigin(au)
				local d = dist(hx, hy, ap.x, ap.y)
				if ahp < 0.60 and ctx.hp > ahp + 0.25 and (range <= 0 or d <= range + 80) then tgt = au end
			end
			Ability.CastTarget(ability, tgt, false, ctx.push == true, true, ctx.tag)
			mark(ability)
		else
			Ability.CastNoTarget(ability, false, ctx.push == true, true, ctx.tag)
			mark(ability)
		end
		return true
	elseif info.kind == "around" then
		local score, hits = circle_score(units, hx, hy, info.radius, info.delay)
		local burn = hp_in(units, function(u) return dist(hx, hy, u.x, u.y) <= info.radius end, hero)
		if not worth(score, hits, ctx, ability) or not spell_worth(ability, ctx, score, burn) then return false end
		if not stack_ripe(ability, ctx, hits, big_within(units, hx, hy, info.radius)) then return false end
		Ability.CastNoTarget(ability, false, ctx.push == true, true, ctx.tag)
		mark(ability)
		issued(ability, "around", hits)
		return true
	elseif info.kind == "unit" then
		-- targets this spell just failed on (out of reach, untargetable) sit out for a few seconds
		local cand = units
		for _, o in ipairs(units) do
			if target_failed(ability, o.npc) then
				cand = {}
				for _, c in ipairs(units) do
					if not target_failed(ability, c.npc) then cand[#cand + 1] = c end
				end
				break
			end
		end
		local focus = ctx.focus and not target_failed(ability, ctx.focus.npc) and ctx.focus or nil
		local u = fight.best_unit(hx, hy, cand, math.max(range, 150), info.radius, focus, true)
		local rule = fight.STACK.enabled and spell_rule(ability)
		-- a spreading/splash ult (Noxious Plague...) goes to the middle of the biggest pack in
		-- reach, not to whatever we happen to be hitting
		if info.radius > 0 and precious(ability) and (rule or not (u and (u.big or u.hero))) then
			local reach_units = {}
			for _, o in ipairs(cand) do
				if not o.immune and o.visible ~= false and dist(hx, hy, o.x, o.y) <= math.max(range, 150) + 150 then
					reach_units[#reach_units + 1] = o
				end
			end
			local pack = threat.stacks(reach_units, info.radius, info.delay, 1)[1]
			local epi = pack and threat.epicenter(pack)
			if rule then
				-- the pack when it is big enough, else the boss when the rule allows it, else nothing
				u = nil
				if pack and pack.hits >= rule.hits then
					u = epi
				elseif rule.boss then
					local best_d
					for _, o in ipairs(reach_units) do
						local d = dist(hx, hy, o.x, o.y)
						if o.big and (not best_d or d < best_d) then u, best_d = o, d end
					end
				end
			elseif epi then
				u = epi
			end
		end
		if not u then return false end
		local score, burn = u.weight, hp_in({u}, function() return true end, hero)
		local hits = 1
		if info.radius > 0 then
			score, hits = circle_score(units, u.x, u.y, info.radius, 0)
			burn = hp_in(units, function(o) return dist(u.x, u.y, o.x, o.y) <= info.radius end, hero)
		end
		if not spell_worth(ability, ctx, score, burn) then return false end
		if (info.radius > 0 or rule) and not stack_ripe(ability, ctx, hits, u.big or big_within(units, u.x, u.y, info.radius)) then return false end
		Ability.CastTarget(ability, u.npc, false, ctx.push == true, true, ctx.tag)
		mark(ability)
		issued(ability, "unit", hits, u.npc)
		return true
	elseif info.kind == "ground" then
		local radius = math.max(info.radius, 150)
		local x, y, score, hits = fight.best_circle(hx, hy, units, radius, math.max(range, 200), info.delay, ctx.focus)
		if not x or not worth(score, hits, ctx, ability) then return false end
		local burn = hp_in(units, function(u) return dist(x, y, u.x, u.y) <= radius end, hero)
		if not single_ok_spell(ability) and not spell_worth(ability, ctx, score, burn) then return false end
		if single_ok_spell(ability) and not leaves_ult_mana(hero, ability, ctx) then return false end
		if precious(ability) and not single_ok_spell(ability) and not stack_ripe(ability, ctx, hits, big_within(units, x, y, radius)) then return false end
		cast_point(ability, x, y, ctx)
		issued(ability, "ground", hits)
		return true
	elseif info.kind == "line" then
		local x, y, score, hits = fight.best_line(hx, hy, units, info.width, info.length, info.speed, info.delay, ctx.focus)
		if not x or not worth(score, hits, ctx, ability) then return false end
		if not spell_worth(ability, ctx, score, math.huge) then return false end
		return cast_point(ability, x, y, ctx)
	end
	return false
end

-- The ready ultimate / long-cooldown AoE that Stack & Burst gathers a pack for, if any:
-- returns ability, radius, kind ("around": the pack must form on us; "ground"/"unit": in range).
function fight.stack_spell(hero)
	for _, ab in ipairs(fight.hero_spells(hero)) do
		if precious(ab) and not single_ok_spell(ab) and ready(hero, ab) then
			local info = fight.spell_info(ab)
			if info and info.radius > 0 and (info.kind == "around" or info.kind == "ground" or info.kind == "unit") then
				return ab, info.radius, info.kind, info.range + NPC.GetCastRangeBonus(hero)
			end
		end
	end
	return nil
end

-- Never auto-infer these utility/stat-switch/consumable/mobility items when absent from fight.ITEMS
local AUTO_ITEM_SKIP = {
	item_tpscroll = true, item_travel_boots = true, item_travel_boots_2 = true,
	item_power_treads = true, item_vambrace = true, item_dc_vambrace = true,
	item_quelling_blade = true, item_bfury = true, item_branches = true, item_ironwood_tree = true, item_dc_ironwood_tree = true,
	item_ward_observer = true, item_ward_sentry = true, item_ward_dispenser = true,
	item_smoke_of_deceit = true, item_dust = true, item_gem = true, item_rapier = true, item_aegis = true,
	item_tango = true, item_tango_single = true, item_shadow_amulet = true, item_radiance = true,
	item_force_staff = true, item_hurricane_pike = true, item_sphere = true,
	item_moon_shard = true, item_ultimate_scepter = true, item_ultimate_scepter_roshan = true, item_aghanims_shard_roshan = true,
	item_courier = true, item_flying_courier = true, item_tome_of_knowledge = true,
	item_helm_of_the_dominator = true, item_helm_of_the_overlord = true, item_meteor_hammer = true,
	item_ofrenda_shovel = true, item_ofrenda_pledge = true, item_dc_unknown_antique = true,
}

local function item_charges(item)
	local ok, v = pcall(Entity.GetField, item, "m_iCurrentCharges")
	if ok and type(v) == "number" then return v end
	return 0
end

local function item_cd_len(item)
	if Ability.GetCooldownLength then
		local ok, v = pcall(Ability.GetCooldownLength, item)
		if ok and type(v) == "number" and v > 0 then return v end
	end
	return Ability.GetLevelSpecialValueFor(item, "AbilityCooldown", 1) or 0
end

local function item_is_active(item)
	if not item then return false end
	if Ability.IsPassive and Ability.IsPassive(item) then return false end
	if Ability.IsHidden and Ability.IsHidden(item) then return false end
	if Ability.IsActivated and not Ability.IsActivated(item) then return false end
	local beh = Ability.GetBehavior(item, true) or 0
	if has(beh, B_PASSIVE) or has(beh, B_HIDDEN) then return false end
	return true, beh
end

-- Returns explicit spec from fight.ITEMS, or safely infers a buff/ground spec for unknown active mode items.
function fight.item_spec(item)
	if not item then return nil end
	local name = Ability.GetName(item)
	if not name or name == "" then return nil end
	local spec = fight.ITEMS[name]
	if spec then return spec, name end
	if AUTO_ITEM_SKIP[name] or name:find("^item_recipe_") or name:find("^item_dark_carnival_affix_")
		or name:find("^item_dark_carnival_relic_") or name:find("_tome$") then
		return nil, name
	end
	local active, beh = item_is_active(item)
	if not active or has(beh, B_TOGGLE) then return nil, name end
	-- Require a real cooldown (>= 3s) so stat-switches or zero-cd toys are never spammed
	if item_cd_len(item) < 3 then return nil, name end
	if has(beh, B_NO_TARGET) then
		return {role = "buff", when = "danger", auto = true}, name
	elseif has(beh, B_POINT) and has(beh, B_AOE) then
		return {role = "ground", when = "big", auto = true}, name
	end
	return nil, name
end

-- Lazily compute lowest living ally HP/mana within 1150u once per FightCtx (shared by heals/auras)
local function gate(spec, ctx, target, item)
	if spec.skip_mod and NPC.HasModifier(ctx.hero, spec.skip_mod) then return false end
	if spec.min_cd and item and item_cd_len(item) < spec.min_cd then return false end
	local ch = spec.charges and item and item_charges(item) or nil
	local when = spec.when
	if when == "always" then return true end
	if when == "wand" then
		if not ch or ch <= 0 then return false end
		if ctx.hp < 0.38 and ch >= 2 then return true end
		return ch >= spec.charges and (ctx.hp < 0.70 or ctx.mana < 0.38)
	end
	if ch ~= nil and ch < spec.charges then return false end
	if when == "big" then return ctx.big end
	if when == "danger" then
		if ctx.big or ctx.hp < 0.78 then return true end
		local ahp = ally_stats(ctx)
		if ahp < 0.74 then return true end
		local hx, hy = origin(ctx.hero)
		local cnt = 0
		for _, u in ipairs(ctx.units) do
			if dist(hx, hy, u.x, u.y) <= 880 then
				cnt = cnt + 1
				if cnt >= 2 then return true end
			end
		end
		return false
	end
	if when == "close_danger" then
		local hx, hy = origin(ctx.hero)
		local cnt = 0
		for _, u in ipairs(ctx.units) do
			local ud = dist(hx, hy, u.x, u.y)
			if ud <= 560 then
				if u.big or u.hero or ctx.hp < 0.78 then return true end
				cnt = cnt + 1
				if cnt >= 2 then return true end
			end
		end
		return false
	end
	if when == "sustain_hp" then
		if ctx.hp < ((#ctx.units > 0) and 0.85 or 0.80) then return true end
		local ahp = ally_stats(ctx)
		return ahp < 0.72
	end
	if when == "team_hurt" then
		if ctx.hp < 0.72 then return true end
		local ahp = ally_stats(ctx)
		return ahp < 0.68
	end
	if when == "team_mana" then
		if ctx.mana < 0.62 then return true end
		local _, amp = ally_stats(ctx)
		return amp < 0.50
	end
	if when == "soul_mana" then
		return ctx.mana < 0.52 and ctx.hp > 0.38
	end
	if when == "hurt" then return ctx.hp < 0.62 end
	if when == "low_hp" then return ctx.hp < 0.36 end
	if when == "ooc_hurt" then return ctx.hp < 0.60 and #ctx.units == 0 end
	if when == "ooc_mana" then return ctx.mana < 0.48 and #ctx.units == 0 end
	if when == "mana" then return ctx.mana < 0.48 end
	if when == "hero" then return target ~= nil and target.hero end
	if when == "chase" then
		local hx, hy = origin(ctx.hero)
		return target ~= nil and dist(hx, hy, target.x, target.y) > fighting_range(ctx)
	end
	return true
end

-- Cast a friendly/self item matching its actual engine behavior (NO_TARGET vs UNIT_TARGET vs POINT),
-- so mode-reworked items like item_dc_tranquil_boots / item_dc_ofrenda / item_wraith_pact always trigger.
local function cast_friendly_item(item, beh, ctx, prefer_ally)
	local hero = ctx.hero
	if has(beh, B_NO_TARGET) then
		Ability.CastNoTarget(item, false, ctx.push == true, true, ctx.tag)
		mark(item)
		return true
	elseif has(beh, B_UNIT) then
		local tgt = hero
		if prefer_ally then
			local ahp, _, au = ally_stats(ctx)
			if au and ahp < ctx.hp - 0.15 and ahp < 0.68 then
				local hx, hy = origin(hero)
				local ax, ay = origin(au)
				local rng = Ability.GetCastRange(item) + NPC.GetCastRangeBonus(hero)
				if rng <= 0 or dist(hx, hy, ax, ay) <= rng + 60 then tgt = au end
			end
		end
		Ability.CastTarget(item, tgt, false, ctx.push == true, true, ctx.tag)
		mark(item)
		return true
	elseif has(beh, B_POINT) then
		local hx, hy = origin(hero)
		return cast_point(item, hx, hy, ctx)
	end
	return false
end


--#region Largo: Amphibian Rhapsody brain
-- Largo's ultimate swaps his bar for three songs, and a song only WORKS when strummed on the
-- 1-second beat (0.4 s grace). The generic caster skips these abilities entirely; this brain
-- owns them. It keeps a simple 1 s metronome and picks the note by the moment:
--   1) Island Elixir (heal)   when our or an ally's HP is low
--   2) Hotfeet Hustle (speed) while we are kiting / fleeing
--   3) Bullbelly Blitz (dmg)  otherwise - it stacks Groovin' (armour + cheaper songs) and
--      turns on everyone's spell amplification
-- Entering the Rhapsody is gated like any ultimate: a boss or an enemy hero is in the fight,
-- or a crowd that is not already dying stands around us. Songs themselves are kept rolling on
-- the beat all fight long, creeps included - so the ability bar never sits idle - and Largo
-- steps out of song mode once there is nothing worth singing to, so he can attack again.
local largo_mem = {
	next_beat = 0, on = false, leave_at = nil, last_seen = 0,
	toggled_on_at = 0, last_toggle = 0, song_since = nil,
	ult_mode = nil, pending_toggle = nil,
	beat_t0 = nil, last_beat_idx = 0, last_prev_tick = 0, last_strum_at = 0, last_hit_fx_t = 0, using_pt = false,
	phase_off = -0.05, phase_locked = false, phase_seq_idx = 1,
	phase_seq = {-0.05, 0.00, -0.10, 0.05, -0.15, 0.11, -0.20, 0.18, 0.30, 0.44, 0.58, 0.72},
	last_groovin_stacks = 0, last_groovin_die = 0, check_hit_at = 0, miss_streak = 0,
}

local function largo_kit(hero)
	local ult, blitz, hustle, elixir, frog, lick, croak
	for i = 0, 25 do
		local ab = NPC.GetAbilityByIndex(hero, i)
		if ab then
			local n = (Ability.GetName(ab) or ""):lower()
			if n ~= "" and not n:find("^special_bonus") then
				if not ult and (n:find("amphibian", 1, true) or n:find("rhapsody", 1, true)) then
					ult = ab
				elseif not blitz and (n:find("bullbelly", 1, true) or n:find("blitz", 1, true) or n:find("fight_song", 1, true) or (n:find("largo", 1, true) and n:find("song_1", 1, true))) then
					blitz = ab
				elseif not hustle and (n:find("hotfeet", 1, true) or n:find("hustle", 1, true) or n:find("speed_song", 1, true) or n:find("double_time", 1, true) or (n:find("largo", 1, true) and n:find("song_2", 1, true))) then
					hustle = ab
				elseif not elixir and (n:find("island", 1, true) or n:find("elixir", 1, true) or n:find("good_vibrations", 1, true) or n:find("vibrat", 1, true) or n:find("healing_song", 1, true) or n:find("heal_song", 1, true) or (n:find("largo", 1, true) and n:find("song_3", 1, true))) then
					elixir = ab
				elseif not frog and n:find("frogstomp", 1, true) then
					frog = ab
				elseif not lick and (n:find("catchy_lick", 1, true) or (n:find("largo", 1, true) and n:find("lick", 1, true))) then
					lick = ab
				elseif not croak and (n:find("croak_of_genius", 1, true) or (n:find("largo", 1, true) and n:find("croak", 1, true))) then
					croak = ab
				end
			end
		end
	end
	-- Slot fallback while singing: Amphibian Rhapsody always swaps slots 0/1/2 (Q/W/E) to the 3 song buttons!
	if not blitz or not hustle or not elixir then
		local q, w, e = NPC.GetAbilityByIndex(hero, 0), NPC.GetAbilityByIndex(hero, 1), NPC.GetAbilityByIndex(hero, 2)
		local function is_song_slot(ab)
			if not ab or Ability.IsHidden(ab) then return false end
			local n = (Ability.GetName(ab) or ""):lower()
			return n:find("song", 1, true) ~= nil or (n:find("largo", 1, true) ~= nil
				and not n:find("frogstomp", 1, true) and not n:find("lick", 1, true)
				and not n:find("croak", 1, true) and not n:find("amphibian", 1, true) and not n:find("rhapsody", 1, true))
		end
		if not blitz and is_song_slot(q) then blitz = q end
		if not hustle and is_song_slot(w) then hustle = w end
		if not elixir and is_song_slot(e) then elixir = e end
	end
	if ult and not blitz and not hustle and not elixir and not largo_mem.diag and Log and Log.Write then
		largo_mem.diag = true
		for i = 0, 25 do
			local ab = NPC.GetAbilityByIndex(hero, i)
			if ab then
				local n = Ability.GetName(ab) or "?"
				if n:lower():find("largo", 1, true) then Log.Write("[DC-Largo] способность: " .. n) end
			end
		end
	end
	return ult, blitz, hustle, elixir, frog, lick, croak
end

local function largo_log(fmt, ...)
	if Log and Log.Write then Log.Write("[DC-Largo] " .. string.format(fmt, ...)) end
end

local function largo_rhapsody_mod(hero, since_t)
	local best, best_ct = nil, -1
	for _, m in ipairs(NPC.GetModifiers(hero) or {}) do
		local mn = (Modifier.GetName(m) or ""):lower()
		if (mn:find("amphibian_rhapsody", 1, true) or mn:find("largo_rhapsody", 1, true))
			and not mn:find("cooldown", 1, true) and not mn:find("groovin", 1, true)
			and not mn:find("passive", 1, true)
			and not mn:find("intrinsic", 1, true) and not mn:find("aura", 1, true) then
			local ct = Modifier.GetCreationTime(m) or 0
			if (not since_t or since_t <= 0 or ct >= since_t - 2.0) and ct > best_ct then
				best, best_ct = m, ct
			end
		end
	end
	return best
end

local function largo_groovin_state(hero)
	local stacks, die, applied = 0, 0, 0
	for _, m in ipairs(NPC.GetModifiers(hero) or {}) do
		local mn = (Modifier.GetName(m) or ""):lower()
		if mn:find("groovin", 1, true) or mn:find("fight_song", 1, true) or mn:find("bullbelly", 1, true)
			or mn:find("healing_song", 1, true) or mn:find("island_elixir", 1, true)
			or mn:find("good_vibrations", 1, true) or mn:find("vibrat", 1, true)
			or mn:find("double_time", 1, true) or mn:find("hotfeet", 1, true) then
			local sc = Modifier.GetStackCount(m) or 0
			local dt = Modifier.GetDieTime(m) or 0
			local ap = (Modifier.GetLastAppliedTime and Modifier.GetLastAppliedTime(m)) or 0
			if sc > stacks then stacks = sc end
			if dt > die then die = dt end
			if ap > applied then applied = ap end
		end
	end
	return stacks, die, applied
end

local function largo_is_singing(hero, ult, blitz, hustle, elixir, t, frog, lick, croak)
	-- 1) Authoritative check: when Amphibian Rhapsody is ON, song slots (Q/W/E) become unhidden!
	for _, s in ipairs({blitz, hustle, elixir}) do
		if s and not Ability.IsHidden(s) then
			return true
		end
	end
	-- 2) Authoritative check: if the ult toggle state itself is ON
	if ult then
		local ok_ts, tv = pcall(Ability.GetToggleState, ult)
		if ok_ts and tv == true then return true end
	end
	-- 3) Authoritative check: if any basic ability (Frogstomp/Lick/Croak) is visible, we are 100% NOT singing!
	--    (Never trust a passive/tracker modifier containing "amphibian_rhapsody" while basic spells are showing!)
	for _, b in ipairs({frog, lick, croak}) do
		if b and not Ability.IsHidden(b) then
			return false
		end
	end
	if largo_mem.toggled_on_at and (t - largo_mem.toggled_on_at) < 0.35 then
		return true
	end
	return false
end

local function largo_beat_interval(hero, ult, rmod)
	-- 1) If the active Rhapsody modifier has an explicit server ThinkInterval in [0.45..2.0], trust it!
	if rmod and Modifier.GetThinkInterval then
		local ok_ti, ti = pcall(Modifier.GetThinkInterval, rmod)
		if ok_ti and type(ti) == "number" and ti >= 0.45 and ti <= 2.0 then
			return ti
		end
	end
	if ult then
		local lvl = Ability.GetLevel(ult)
		if lvl and lvl > 0 then
			for _, k in ipairs({"rhythm_interval", "beat_interval", "song_interval", "beat_period", "rhythm_period", "interval", "tempo"}) do
				local ok, v = pcall(Ability.GetLevelSpecialValueFor, ult, k)
				if ok and type(v) == "number" and v >= 0.45 and v <= 2.0 then
					return v
				end
			end
		end
	end
	-- Standard Amphibian Rhapsody tempo is 1.00s (60 BPM); note that largo_song_double_time is the W move-speed song, NOT 2x tempo!
	return 1.00
end

-- Auto-adapt Toggle vs CastNoTarget for Amphibian Rhapsody; use push=false so external dodger scripts never block instant songs/toggle!
local function largo_switch_ult(hero, ult, push, tag, want_on, t)
	local target_ab = ult
	-- When turning OFF, check if a dedicated visible end/stop/cancel sub-ability appeared
	if not want_on then
		for i = 0, 25 do
			local ab = NPC.GetAbilityByIndex(hero, i)
			if ab and ab ~= ult and not Ability.IsHidden(ab) and Ability.IsActivated(ab) then
				local n = (Ability.GetName(ab) or ""):lower()
				if (n:find("rhapsody", 1, true) or n:find("amphibian", 1, true))
					and (n:find("end", 1, true) or n:find("stop", 1, true) or n:find("cancel", 1, true) or n:find("off", 1, true)) then
					target_ab = ab
					break
				end
			end
		end
	end
	local uflags = Ability.GetBehavior(target_ab, false) or Ability.GetBehavior(target_ab, true) or 0
	if not largo_mem.ult_mode then
		largo_mem.ult_mode = has(uflags, B_TOGGLE) and "toggle" or "cast"
	end
	local mode = (target_ab ~= ult) and "cast" or largo_mem.ult_mode
	local ok_c, err_c
	if mode == "toggle" then
		ok_c, err_c = pcall(Ability.Toggle, target_ab, false, false, true, tag)
	else
		ok_c, err_c = pcall(Ability.CastNoTarget, target_ab, false, false, true, tag)
	end
	if not ok_c then
		largo_log("ошибка переключения ульта (%s): %s", mode, tostring(err_c))
	end
	mark(target_ab)
	largo_mem.last_toggle = t
	largo_mem.pending_toggle = {want = want_on, at = t, mode = mode, uflags = uflags, name = Ability.GetName(target_ab) or "?"}
end

local function largo_note_ready(hero, s)
	if not s or Ability.IsHidden(s) then return false end
	local last = sent[Entity.GetIndex(s)]
	if last and GameRules.GetGameTime() - last < 0.22 then return false end
	local mana = NPC.GetMana(hero) or 0
	if Ability.IsCastable(s, mana) then return true end
	-- Fallback for swapped Rhapsody sub-abilities whose static level may report 0 while activated!
	if Ability.IsActivated(s) and (Ability.GetCooldown(s) or 0) <= 0.05 and mana >= (Ability.GetManaCost(s) or 0) then
		return true
	end
	return false
end

local function largo_dump_song_diag(hero, ult, blitz, hustle, elixir, t, rmod)
	if largo_mem.diag_song or not (Log and Log.Write) then return end
	largo_mem.diag_song = true
	local sn = {}
	local mana = NPC.GetMana(hero) or 0
	for _, s in ipairs({blitz, hustle, elixir}) do
		if s then
			sn[#sn + 1] = string.format("%s(h=%s,a=%s,l=%d,cd=%.2f,mc=%.0f,c=%s)",
				tostring(Ability.GetName(s)),
				tostring(Ability.IsHidden(s)), tostring(Ability.IsActivated(s)),
				Ability.GetLevel(s) or 0, Ability.GetCooldown(s) or 0,
				Ability.GetManaCost(s) or 0, tostring(Ability.IsCastable(s, mana)))
		end
	end
	local rm_name = rmod and (Modifier.GetName(rmod) or "?") or "nil"
	local rm_ti = (rmod and Modifier.GetThinkInterval and select(2, pcall(Modifier.GetThinkInterval, rmod))) or 0
	local rm_pt = (rmod and Modifier.GetPreviousTick and select(2, pcall(Modifier.GetPreviousTick, rmod))) or 0
	local rm_ct = (rmod and Modifier.GetCreationTime(rmod)) or 0
	local mods_s = {}
	for _, m in ipairs(NPC.GetModifiers(hero) or {}) do
		local mn = Modifier.GetName(m) or ""
		if mn:lower():find("largo", 1, true) or mn:lower():find("rhapsody", 1, true) or mn:lower():find("groov", 1, true) or mn:lower():find("song", 1, true) then
			mods_s[#mods_s + 1] = string.format("%s(ct=%.2f,st=%d)", mn, Modifier.GetCreationTime(m) or 0, Modifier.GetStackCount(m) or 0)
		end
	end
	largo_log("вход в ноты: beat=%.2f rmod=%s(ct=%.2f,ti=%.2f,pt=%.2f) songs=[%s] mods=[%s]",
		largo_beat_interval(hero, ult, rmod), rm_name, rm_ct, tonumber(rm_ti) or 0, tonumber(rm_pt) or 0,
		table.concat(sn, ", "), table.concat(mods_s, ", "))
end

local function largo_has_buff(hero, pats)
	for _, m in ipairs(NPC.GetModifiers(hero) or {}) do
		local mn = (Modifier.GetName(m) or ""):lower()
		for _, p in ipairs(pats) do
			if mn:find(p, 1, true) then return true end
		end
	end
	return false
end

-- Capture rhythm beat particles on Largo if Dota 2 spawns one per beat
function fight.largo_on_particle(data)
	if not data or not data.name then return end
	local nm = data.name:lower()
	if not (nm:find("largo", 1, true) or nm:find("rhapsody", 1, true)) then return end
	local hero = Heroes.GetLocal()
	if not hero or not Entity.IsAlive(hero) then return end
	if data.entity and data.entity ~= hero and data.entityForModifiers and data.entityForModifiers ~= hero then return end
	if largo_mem.on then
		local t = GameRules.GetGameTime()
		-- Every successful on-beat note spawns song AoE/buff particles on Largo (authoritative HIT signal even at max stacks!)
		if nm:find("aoe", 1, true) or nm:find("buff_caster", 1, true) or nm:find("fightsong", 1, true)
			or nm:find("double_time", 1, true) or nm:find("good_vibrations", 1, true)
			or nm:find("vibrat", 1, true) or nm:find("heal", 1, true) or nm:find("speed", 1, true) then
			largo_mem.last_hit_fx_t = t
		end
		if nm:find("beat", 1, true) or nm:find("rhythm", 1, true) or nm:find("pulse", 1, true) or nm:find("tempo", 1, true) or nm:find("ring", 1, true) then
			if largo_mem.last_beat_fx and (t - largo_mem.last_beat_fx) >= 0.45 and (t - largo_mem.last_beat_fx) <= 2.0 then
				largo_mem.fx_beat_interval = t - largo_mem.last_beat_fx
			end
			largo_mem.last_beat_fx = t
		end
		largo_mem.fx_seen = largo_mem.fx_seen or {}
		if not largo_mem.fx_seen[nm] and (largo_mem.fx_seen_n or 0) < 4 then
			largo_mem.fx_seen[nm] = true
			largo_mem.fx_seen_n = (largo_mem.fx_seen_n or 0) + 1
			largo_log("fx: %s (dt=%.2f)", nm, t - (largo_mem.beat_t0 or t))
		end
	end
end

-- Phase-locked beat strummer (called at full OnUpdate frame rate AND inside fight.largo_step!)
local function largo_strum_on_beat(hero, ult, blitz, hustle, elixir, ctx, t)
	if NPC.IsStunned(hero) or NPC.HasState(hero, SILENCED) or NPC.HasState(hero, HEXED) then return false end
	local rmod = largo_rhapsody_mod(hero, largo_mem.song_since or t)
	local beat = largo_mem.fx_beat_interval or largo_beat_interval(hero, ult, rmod)

	-- Auto-calibrate phase offset after EVERY strum (recognizes Groovin' stack gain, buff refresh, AND LastAppliedTime!)
	if largo_mem.check_hit_at and largo_mem.check_hit_at > 0 and t >= largo_mem.check_hit_at then
		largo_mem.check_hit_at = 0
		local st_now, die_now, app_now = largo_groovin_state(hero)
		local prev_st = largo_mem.last_groovin_stacks or 0
		local prev_die = largo_mem.last_groovin_die or 0
		local prev_app = largo_mem.last_groovin_app or 0
		local lost_stack = prev_st > 0 and st_now < prev_st
		local fx_hit = (largo_mem.last_hit_fx_t or 0) >= (largo_mem.last_strum_at or 0) - 0.02
		-- Max Groovin' stacks can cap at 3/4/5 depending on ult level/talents: holding >=3 stacks without dropping a stack IS a HIT!
		local hit = (st_now > prev_st)
			or fx_hit
			or (die_now > prev_die + 0.10)
			or (app_now > prev_app + 0.10)
			or (not lost_stack and prev_st >= 3 and st_now >= prev_st)
		if (largo_mem.strum_logs or 0) < 8 then
			largo_mem.strum_logs = (largo_mem.strum_logs or 0) + 1
			largo_log("нота %s #%d -> %s (st=%d->%d die=%.2f->%.2f fx=%s off=%.2f)",
				tostring(largo_mem.last_note_name or "?"), largo_mem.last_beat_idx or 0,
				hit and "HIT" or "MISS", prev_st, st_now, prev_die, die_now, tostring(fx_hit), largo_mem.phase_off or 0)
		end
		if hit then
			largo_mem.phase_locked = true
			largo_mem.miss_streak = 0
		else
			largo_mem.miss_streak = (largo_mem.miss_streak or 0) + 1
			-- Once phase is locked, ONLY recalibrate when we truly lost Groovin' stacks or stayed at 0 stacks twice in a row!
			local real_miss = lost_stack or (st_now == 0)
			if (not largo_mem.phase_locked and largo_mem.miss_streak >= 1)
				or (real_miss and largo_mem.miss_streak >= 2) then
				largo_mem.miss_streak = 0
				largo_mem.phase_locked = false
				local seq = largo_mem.phase_seq
				largo_mem.phase_seq_idx = ((largo_mem.phase_seq_idx or 1) % #seq) + 1
				largo_mem.phase_off = seq[largo_mem.phase_seq_idx]
				largo_mem.last_beat_idx = math.max(0, math.floor(((t - (largo_mem.beat_t0 or t) - largo_mem.phase_off) - 0.12) / beat))
			end
		end
	end

	-- Prefer the server modifier's live interval-think clock (GetPreviousTick) ONLY when rmod actually ticks at beat cadence;
	-- once aligned to server_pt (`using_pt`), keep beat_t0 stable between ticks (never oscillate back to CreationTime!).
	local server_pt = 0
	if rmod and Modifier.GetPreviousTick and Modifier.GetThinkInterval then
		local ok_ti, ti = pcall(Modifier.GetThinkInterval, rmod)
		if ok_ti and type(ti) == "number" and ti >= 0.45 and ti <= 2.0 then
			local ok_pt, pt = pcall(Modifier.GetPreviousTick, rmod)
			if ok_pt and type(pt) == "number" and pt > 0 and (t - pt) >= -0.05 and (t - pt) <= beat * 1.5 then
				server_pt = pt
			end
		end
	end
	local fallback_t0 = (rmod and Modifier.GetCreationTime(rmod))
		or largo_mem.beat_t0
		or ((largo_mem.song_since and largo_mem.song_since > 0) and largo_mem.song_since or nil)
		or t
	local t0 = largo_mem.using_pt and (largo_mem.beat_t0 or fallback_t0) or fallback_t0
	if server_pt > 0 and math.abs(server_pt - (largo_mem.last_prev_tick or 0)) > 0.25 then
		-- Align beat_t0 phase directly to the server's live beat tick (zero drift across pauses/lag!)
		local cur_t0 = largo_mem.beat_t0 or fallback_t0
		local k = math.max(0, math.floor((server_pt - cur_t0) / beat + 0.5))
		t0 = server_pt - k * beat
		largo_mem.last_prev_tick = server_pt
		largo_mem.using_pt = true
	end
	local off = largo_mem.phase_off or -0.05
	if not largo_mem.beat_t0 or math.abs(t0 - largo_mem.beat_t0) > 0.02 then
		largo_mem.beat_t0 = t0
		largo_mem.last_beat_idx = math.max(0, math.floor((t - t0 - off - 0.14) / beat))
	end
	local elapsed = t - largo_mem.beat_t0 - off
	if elapsed < beat * 0.72 then return false end
	local beat_idx = math.floor((elapsed + 0.05) / beat)
	if beat_idx < 1 or beat_idx <= (largo_mem.last_beat_idx or 0) then return false end
	local beat_t = largo_mem.beat_t0 + off + beat_idx * beat
	-- Fire centered on the server beat (with ping lead in `phase_off`), never way late (+0.22s+) where it misses!
	if t < beat_t - 0.015 then return false end
	if t > beat_t + 0.22 then
		-- Missed this window while stunned/silenced: skip cleanly to the next beat without strumming off-beat!
		largo_mem.last_beat_idx = beat_idx
		return false
	end

	local ahp = ally_stats(ctx)
	local hurt_team = ctx.hp < 0.72 or ahp < 0.72
	local hx, hy = origin(hero)
	local close_press = largo_mem.last_close_press == true
	if ctx.units and #ctx.units > 0 then
		close_press = false
		for _, u in ipairs(ctx.units) do
			if dist(hx, hy, u.x, u.y) <= 360 then close_press = true; break end
		end
	end
	local want_kite = ctx.kiting == true or largo_mem.last_kiting == true
	local need_speed_buff = hustle ~= nil and not largo_has_buff(hero, {"hotfeet", "hustle", "speed_song", "double_time"})
	local pref
	if hurt_team then
		pref = {elixir, hustle, blitz}
	elseif want_kite or (ctx.hp < 0.66 and close_press) or (need_speed_buff and (beat_idx % 3 == 2)) then
		pref = {hustle, blitz, elixir}
	else
		pref = {blitz, hustle, elixir}
	end
	local note = nil
	for _, s in ipairs(pref) do
		if largo_note_ready(hero, s) then note = s; break end
	end
	if not note then
		if (largo_mem.noready_logs or 0) < 3 then
			largo_mem.noready_logs = (largo_mem.noready_logs or 0) + 1
			largo_dump_song_diag(hero, ult, blitz, hustle, elixir, t, rmod)
			largo_log("нет готовой ноты на бите #%d (mana=%.0f)", beat_idx, NPC.GetMana(hero) or 0)
		end
		return false
	end

	largo_mem.last_groovin_stacks, largo_mem.last_groovin_die, largo_mem.last_groovin_app = largo_groovin_state(hero)
	largo_mem.last_note_name = Ability.GetName(note) or "?"
	local function cast_song_ab(ab)
		local flags = Ability.GetBehavior(ab, false) or Ability.GetBehavior(ab, true) or 0
		-- Pass push=false for instant no-target songs so external dodger/OnPrepareUnitOrders hooks never drop beat inputs!
		-- Check B_NO_TARGET FIRST so AoE no-target songs like largo_song_good_vibrations always fire via CastNoTarget!
		if has(flags, B_NO_TARGET) then
			Ability.CastNoTarget(ab, false, false, true, ctx.tag)
		elseif has(flags, B_POINT) then
			Ability.CastPosition(ab, Vector(hx, hy, Entity.GetAbsOrigin(hero).z), false, false, true, ctx.tag)
		elseif has(flags, B_UNIT) then
			Ability.CastTarget(ab, hero, false, false, true, ctx.tag)
		else
			Ability.CastNoTarget(ab, false, false, true, ctx.tag)
		end
		mark(ab)
	end
	cast_song_ab(note)
	-- Aghanim's Scepter lets Largo strum TWO different songs on the exact same beat!
	local has_scepter = (NPC.HasScepter and NPC.HasScepter(hero))
		or NPC.HasModifier(hero, "modifier_item_ultimate_scepter_consumed")
	if has_scepter then
		for _, s2 in ipairs(pref) do
			if s2 and s2 ~= note and largo_note_ready(hero, s2) then
				cast_song_ab(s2)
				break
			end
		end
	end
	largo_mem.last_beat_idx = beat_idx
	largo_mem.last_strum_at = t
	largo_mem.check_hit_at = t + math.min(0.38, beat * 0.45)
	return true
end

---@return string|nil "song" when a song/ult/basic cast went out, "songmode" while inside the Rhapsody, nil for a normal kit
function fight.largo_step(hero, ctx)
	local ult, blitz, hustle, elixir, frog, lick, croak = largo_kit(hero)
	if not ult and not frog and not lick and not croak then return nil end
	local t = GameRules.GetGameTime()
	if (largo_mem.last_seen or 0) > t + 30 then
		largo_mem.next_beat, largo_mem.on, largo_mem.leave_at, largo_mem.diag = 0, false, nil, false
		largo_mem.toggled_on_at, largo_mem.last_toggle, largo_mem.song_since = 0, 0, nil
		largo_mem.ult_mode, largo_mem.pending_toggle = nil, nil
		largo_mem.beat_t0, largo_mem.last_beat_idx, largo_mem.last_prev_tick, largo_mem.last_strum_at, largo_mem.using_pt = nil, 0, 0, 0, false
		largo_mem.phase_off, largo_mem.phase_locked, largo_mem.phase_seq_idx = -0.05, false, 1
		largo_mem.check_hit_at, largo_mem.miss_streak = 0, 0
	end
	largo_mem.last_seen = t

	local in_song = largo_is_singing(hero, ult, blitz, hustle, elixir, t, frog, lick, croak)
	-- Verify whether our last ult toggle/cast actually switched Rhapsody; if not, flip mode (toggle <-> cast)!
	if largo_mem.pending_toggle and (t - largo_mem.pending_toggle.at) >= 0.45 then
		if in_song ~= largo_mem.pending_toggle.want then
			largo_mem.ult_mode = (largo_mem.pending_toggle.mode == "toggle") and "cast" or "toggle"
			local ok_ts, tv = pcall(Ability.GetToggleState, ult)
			largo_log("переключили режим ульта -> %s (ab=%s fl=%s ts=%s want=%s in=%s)",
				largo_mem.ult_mode, tostring(largo_mem.pending_toggle.name),
				tostring(largo_mem.pending_toggle.uflags), tostring(ok_ts and tv or "?"),
				tostring(largo_mem.pending_toggle.want), tostring(in_song))
		end
		largo_mem.pending_toggle = nil
	end
	local server_singing = false
	for _, s in ipairs({blitz, hustle, elixir}) do
		if s and not Ability.IsHidden(s) then server_singing = true; break end
	end
	if not server_singing and ult then
		local ok_ts, tv = pcall(Ability.GetToggleState, ult)
		if ok_ts and tv == true then server_singing = true end
	end
	if server_singing and not largo_mem.on then
		largo_mem.song_since = t
		local rmod = largo_rhapsody_mod(hero, t)
		largo_mem.beat_t0 = (rmod and Modifier.GetCreationTime(rmod)) or t
		largo_mem.last_beat_idx = 0
		largo_mem.last_prev_tick = 0
		largo_mem.using_pt = false
		largo_mem.check_hit_at = 0
		largo_mem.miss_streak = 0
		largo_dump_song_diag(hero, ult, blitz, hustle, elixir, t, rmod)
	elseif not in_song then
		largo_mem.song_since = nil
		largo_mem.leave_at = nil
		largo_mem.beat_t0 = nil
		largo_mem.last_beat_idx = 0
		largo_mem.last_prev_tick = 0
		largo_mem.using_pt = false
		largo_mem.check_hit_at = 0
		largo_mem.miss_streak = 0
	end
	largo_mem.on = server_singing

	local bossish, heavy = false, 0
	local hx, hy = origin(hero)
	local close_p = false
	for _, u in ipairs(ctx.units) do
		if u.big or u.hero then
			bossish = true
		elseif (u.hits_to_kill or 99) > 1.4 then
			heavy = heavy + 1
		end
		if dist(hx, hy, u.x, u.y) <= 360 then close_p = true end
	end
	largo_mem.last_kiting = ctx.kiting == true
	largo_mem.last_close_press = close_p
	largo_mem.in_fight_until = (#ctx.units > 0) and (t + 2.0) or largo_mem.in_fight_until
	local ahp, _, low_ally = ally_stats(ctx)
	local hurt_team = ctx.hp < 0.72 or ahp < 0.72
	local urgent_heal = ctx.hp < 0.48 or ahp < 0.48
	local has_songs = (blitz or hustle or elixir) ~= nil
	local silenced = NPC.HasState(hero, SILENCED)
	local cr_bonus = NPC.GetCastRangeBonus(hero) or 0
	local TEAM_FRIEND = Enum.TargetTeam.DOTA_UNIT_TARGET_TEAM_FRIENDLY
	local TEAM_ENEMY = Enum.TargetTeam.DOTA_UNIT_TARGET_TEAM_ENEMY
	local TEAM_BOTH = Enum.TargetTeam.DOTA_UNIT_TARGET_TEAM_BOTH

	local function spell_range(ab, fallback)
		local r = (Ability.GetCastRange(ab) or 0)
		if r <= 0 then return fallback or 900 end
		return r + cr_bonus
	end

	local function best_enemy_for(ab, fallback_r)
		local rng = spell_range(ab, fallback_r)
		local best_u, best_w = nil, -1
		for _, u in ipairs(ctx.units) do
			if not u.immune and u.visible ~= false then
				local d = dist(hx, hy, u.x, u.y)
				if d <= rng + (u.hull or 24) + 25 then
					local w = (u.weight or 1) + (u.hero and 20 or u.big and 10 or 0) - d * 0.001
					if ctx.focus and u.npc == ctx.focus.npc then w = w + 1.5 end
					if w > best_w then best_u, best_w = u, w end
				end
			end
		end
		return best_u
	end

	local function has_croak_buff(unit)
		for _, m in ipairs(NPC.GetModifiers(unit) or {}) do
			local mn = (Modifier.GetName(m) or ""):lower()
			if mn:find("croak", 1, true) then return true end
		end
		return false
	end

	if not in_song then
		-- 1) ALWAYS unload basic skills (Croak of Genius -> Frogstomp -> Catchy Lick) BEFORE entering Rhapsody!
		--    Return "basic" + cast_point so fight_step holds long enough for the cast animation to finish!
		if not ctx.dodge_only and not silenced and #ctx.units > 0 and not (urgent_heal and has_songs and ult and ready(hero, ult)) then
			-- 1a) Croak of Genius: friendly buff (mana cost reduction + bonus spell echo damage) or enemy cast if reworked
			if croak and ready(hero, croak) then
				local cflags = Ability.GetBehavior(croak, false) or Ability.GetBehavior(croak, true) or 0
				local cteam = Ability.GetTargetTeam(croak, false) or Ability.GetTargetTeam(croak, true) or 0
				local cp = Ability.GetCastPoint(croak, false) or Ability.GetCastPoint(croak, true) or 0.2
				local c_enemy_only = has(cteam, TEAM_ENEMY_BIT) and not has(cteam, TEAM_FRIEND)
				if has(cflags, B_NO_TARGET) then
					Ability.CastNoTarget(croak, false, ctx.push == true, true, ctx.tag)
					mark(croak)
					return "basic", cp
				elseif has(cflags, B_UNIT) and not c_enemy_only then
					local rng = spell_range(croak, 800)
					local ally_tgt = nil
					if not has_croak_buff(hero) then
						ally_tgt = hero
					else
						local team = Entity.GetTeamNum(hero)
						local best_ad = math.huge
						for _, a in ipairs(Heroes.InRadius(Entity.GetAbsOrigin(hero), rng + 40, team, Enum.TeamType.TEAM_FRIEND, true, true) or {}) do
							if a ~= hero and Entity.IsAlive(a) and not NPC.IsIllusion(a) and not has_croak_buff(a) then
								local ax, ay = origin(a)
								local ad = dist(hx, hy, ax, ay)
								if ad < best_ad then ally_tgt, best_ad = a, ad end
							end
						end
					end
					if ally_tgt then
						Ability.CastTarget(croak, ally_tgt, false, ctx.push == true, true, ctx.tag)
						mark(croak)
						return "basic", cp
					end
				elseif has(cflags, B_UNIT) and c_enemy_only then
					local et = best_enemy_for(croak, 900)
					if et then
						Ability.CastTarget(croak, et.npc, false, ctx.push == true, true, ctx.tag)
						mark(croak)
						return "basic", cp
					end
				elseif has(cflags, B_POINT) then
					local et = best_enemy_for(croak, 900)
					if et then
						cast_point(croak, et.x, et.y, ctx)
						return "basic", cp
					end
				end
			end

			-- 1b) Frogstomp: primary AoE clear + mini-stun zone
			if frog and ready(hero, frog) then
				local fflags = Ability.GetBehavior(frog, false) or Ability.GetBehavior(frog, true) or 0
				local cp = Ability.GetCastPoint(frog, false) or Ability.GetCastPoint(frog, true) or 0.25
				local radius = special(frog, RADIUS_KEYS) or 0
				if radius <= 0 then radius = 260 end
				if has(fflags, B_POINT) then
					local range = spell_range(frog, 950)
					local bx, by, score, hits = fight.best_circle(hx, hy, ctx.units, radius, range, cp, ctx.focus)
					if bx and hits >= 1 then
						cast_point(frog, bx, by, ctx)
						return "basic", cp
					end
					local ft = best_enemy_for(frog, 950)
					if ft then
						cast_point(frog, ft.x, ft.y, ctx)
						return "basic", cp
					end
				elseif has(fflags, B_NO_TARGET) then
					local near_f = 0
					for _, u in ipairs(ctx.units) do
						if not u.immune and dist(hx, hy, u.x, u.y) <= radius + (u.hull or 24) + 80 then
							near_f = near_f + 1
						end
					end
					if near_f >= 1 then
						Ability.CastNoTarget(frog, false, ctx.push == true, true, ctx.tag)
						mark(frog)
						return "basic", cp
					end
				elseif has(fflags, B_UNIT) then
					local ft = best_enemy_for(frog, 950)
					if ft then
						Ability.CastTarget(frog, ft.npc, false, ctx.push == true, true, ctx.tag)
						mark(frog)
						return "basic", cp
					end
				end
			end

			-- 1c) Catchy Lick: pull + damage + dispel/heal on best in-range enemy
			if lick and ready(hero, lick) then
				local lflags = Ability.GetBehavior(lick, false) or Ability.GetBehavior(lick, true) or 0
				local cp = Ability.GetCastPoint(lick, false) or Ability.GetCastPoint(lick, true) or 0.25
				local lt = best_enemy_for(lick, 750)
				if lt then
					if has(lflags, B_UNIT) then
						Ability.CastTarget(lick, lt.npc, false, ctx.push == true, true, ctx.tag)
					elseif has(lflags, B_POINT) then
						cast_point(lick, lt.x, lt.y, ctx)
					else
						Ability.CastNoTarget(lick, false, ctx.push == true, true, ctx.tag)
					end
					mark(lick)
					return "basic", cp
				end
			end
		end

		-- 2) Enter Amphibian Rhapsody after basic skills are on cooldown (or immediately for urgent team healing!)
		local want_song = ((not ctx.dodge_only and (bossish or hurt_team or (#ctx.units >= 3 and heavy >= 2)))
			or (ctx.dodge_only and urgent_heal)) and ctx.mana >= 0.15
		if want_song and has_songs and ult and Ability.GetLevel(ult) > 0 and ready(hero, ult)
			and (t - (largo_mem.last_toggle or 0)) >= 1.8 then
			largo_switch_ult(hero, ult, ctx.push, ctx.tag, true, t)
			-- Do NOT prematurely lock largo_mem.on / beat_t0 before the server actually enters Rhapsody:
			-- let frame-accurate largo_beat_tick capture the exact server activation tick & modifier CreationTime!
			largo_mem.toggled_on_at = t
			largo_mem.leave_at = nil
			largo_log("врубили ноты [r5] (boss=%s hp=%.2f ahp=%.2f)", tostring(bossish), ctx.hp, ahp)
			return "song"
		end
		return nil
	end

	-- Inside Amphibian Rhapsody: check if we should exit song mode (turning a toggle OFF costs 0 mana!)
	local can_toggle_off = ult and Ability.GetLevel(ult) > 0 and not Ability.IsHidden(ult)
		and (Ability.GetCooldown(ult) or 0) <= 0 and (t - (largo_mem.last_toggle or 0)) >= 1.8
	if #ctx.units == 0 and ctx.hp > 0.78 and ahp > 0.78 then
		largo_mem.leave_at = largo_mem.leave_at or t
		if t - largo_mem.leave_at >= 1.2 and can_toggle_off then
			largo_switch_ult(hero, ult, ctx.push, ctx.tag, false, t)
			largo_mem.toggled_on_at = 0
			largo_mem.leave_at = nil
			largo_mem.check_hit_at = 0
			largo_mem.miss_streak = 0
			largo_log("ноты выключены (бой закончен)")
			return "song"
		end
		return "songmode"
	end
	largo_mem.leave_at = nil

	-- Wait for server confirmation if we just sent toggle-ON this tick (never strum while song slots are still hidden!)
	if not server_singing then
		return "songmode"
	end

	-- Strum on the exact phase-locked server beat FIRST so we never cut a beat short when cycling out!
	if largo_strum_on_beat(hero, ult, blitz, hustle, elixir, ctx, t) then
		return "song"
	end

	-- Exit Rhapsody if out of mana, or after >= 12.0s when team is healthy AND Frogstomp/Croak are back off cooldown
	-- AND we just played a beat (clean window > 0.25s before next beat, never right before a note!)
	local basic_back = ((frog and Ability.GetLevel(frog) > 0 and (Ability.GetCooldown(frog) or 99) <= 0.1)
		or (croak and Ability.GetLevel(croak) > 0 and (Ability.GetCooldown(croak) or 99) <= 0.1 and frog and (Ability.GetCooldown(frog) or 99) <= 1.5))
	local since_strum = t - (largo_mem.last_strum_at or 0)
	local clean_exit_win = (since_strum >= 0.08 and since_strum <= 0.45) or since_strum > 2.5
	local cycle_out = basic_back and #ctx.units > 0 and not hurt_team and clean_exit_win
		and (t - (largo_mem.song_since or t)) >= 12.0 and ctx.mana >= 0.22
	if can_toggle_off and (ctx.mana < 0.08 or cycle_out) then
		largo_switch_ult(hero, ult, ctx.push, ctx.tag, false, t)
		largo_mem.toggled_on_at = 0
		largo_mem.check_hit_at = 0
		largo_mem.miss_streak = 0
		largo_log(ctx.mana < 0.08 and "ноты выключены (мало маны)" or "выход из нот под Frogstomp/Croak")
		return "song"
	end
	return "songmode"
end

-- Frame-accurate rhythm beat strummer (called directly from OnUpdate before the 0.1s think throttle!)
function fight.largo_beat_tick(hero, tag, push)
	if not hero or not Entity.IsAlive(hero) then return false end
	local ult, blitz, hustle, elixir, frog, lick, croak = largo_kit(hero)
	if not ult or not (blitz or hustle or elixir) then return false end
	local t = GameRules.GetGameTime()
	if (largo_mem.last_seen or 0) > t + 30 then
		largo_mem.on, largo_mem.song_since, largo_mem.beat_t0, largo_mem.last_beat_idx = false, nil, nil, 0
		largo_mem.last_prev_tick, largo_mem.last_strum_at, largo_mem.check_hit_at, largo_mem.miss_streak, largo_mem.using_pt = 0, 0, 0, 0, false
		largo_mem.phase_off, largo_mem.phase_locked, largo_mem.phase_seq_idx, largo_mem.diag_song = -0.05, false, 1, false
	end
	-- Wait for REAL server Rhapsody activation (song slots unhidden or ult toggle ON) — never lock beat_t0 on optimistic toggled_on_at!
	local in_song = false
	for _, s in ipairs({blitz, hustle, elixir}) do
		if s and not Ability.IsHidden(s) then in_song = true; break end
	end
	if not in_song and ult then
		local ok_ts, tv = pcall(Ability.GetToggleState, ult)
		if ok_ts and tv == true then in_song = true end
	end
	if in_song and not largo_mem.on then
		-- Frame-accurate capture (±16ms) of the exact moment Amphibian Rhapsody activates (manual or auto!)
		largo_mem.on = true
		largo_mem.song_since = t
		local rmod = largo_rhapsody_mod(hero, t)
		largo_mem.beat_t0 = (rmod and Modifier.GetCreationTime(rmod)) or t
		largo_mem.last_beat_idx = 0
		largo_mem.last_prev_tick = 0
		largo_mem.using_pt = false
		largo_mem.check_hit_at = 0
		largo_mem.miss_streak = 0
		largo_dump_song_diag(hero, ult, blitz, hustle, elixir, t, rmod)
	elseif not in_song then
		if largo_mem.on then
			largo_mem.on, largo_mem.song_since, largo_mem.beat_t0, largo_mem.last_beat_idx = false, nil, nil, 0
			largo_mem.last_prev_tick, largo_mem.check_hit_at, largo_mem.miss_streak, largo_mem.using_pt = 0, 0, 0, false
		end
		return false
	end
	local in_fight = largo_mem.in_fight_until and t <= largo_mem.in_fight_until
	local units = {}
	if not in_fight then
		units = fight.enemies(hero, Entity.GetAbsOrigin(hero), 1100)
		if #units > 0 then
			largo_mem.in_fight_until = t + 2.0
			in_fight = true
		end
	end
	local ctx = fight.context(hero, units, nil, tag, push)
	local ahp = ally_stats(ctx)
	if not in_fight and ctx.hp >= 0.78 and ahp >= 0.78 then return false end
	return largo_strum_on_beat(hero, ult, blitz, hustle, elixir, ctx, t)
end

-- Out-of-combat maintenance for Largo: heal injured team if already singing, or cleanly exit Rhapsody between waves
function fight.largo_idle(hero, tag, push)
	local ult, blitz, hustle, elixir, frog, lick, croak = largo_kit(hero)
	if not ult then return false end
	local t = GameRules.GetGameTime()
	if not largo_is_singing(hero, ult, blitz, hustle, elixir, t, frog, lick, croak) then
		largo_mem.on = false
		return false
	end
	-- NEVER treat Largo as idle/out-of-combat when called from sustain() inside combat_step or while enemies are nearby!
	if largo_mem.in_fight_until and t <= largo_mem.in_fight_until then
		return false
	end
	if #fight.enemies(hero, Entity.GetAbsOrigin(hero), 1200) > 0 then
		largo_mem.in_fight_until = t + 2.0
		return false
	end
	local ctx = fight.context(hero, {}, nil, tag, push)
	return fight.largo_step(hero, ctx) == "song"
end
--#endregion

-- the ultimate (or any long cooldown) is down, so Refresher gets it back
local function refresh_worth(hero)
	for i = 0, 5 do
		local ab = NPC.GetAbilityByIndex(hero, i)
		if ab and Ability.IsUltimate(ab) and Ability.GetLevel(ab) > 0 and Ability.GetCooldown(ab) > 10 then return true end
	end
	return false
end

-- Use one item from the shared table (or an auto-inferred active mode item). True when an order went out.
---@param item userdata
---@param ctx FightCtx
---@return boolean
function fight.use_item(item, ctx)
	local hero = ctx.hero
	local spec = fight.item_spec(item)
	if not spec or NPC.HasState(hero, MUTED) or not Ability.IsCastable(item, NPC.GetMana(hero)) then return false end
	local active, beh = item_is_active(item)
	if not active then return false end
	local last = sent[Entity.GetIndex(item)]
	if last and GameRules.GetGameTime() - last < 0.5 then return false end
	if spec.role == "heal" then
		if not gate(spec, ctx, nil, item) then return false end
		return cast_friendly_item(item, beh, ctx, spec.when == "sustain_hp" or spec.when == "team_hurt")
	end
	if #ctx.units == 0 then return false end
	local hx, hy = origin(hero)
	local target = ctx.focus or fight.best_unit(hx, hy, ctx.units, 99999, 0, nil, false)
	if not gate(spec, ctx, target, item) then return false end
	local role = spec.role
	local range = Ability.GetCastRange(item) + NPC.GetCastRangeBonus(hero)

	if role == "blink" then
		if not target then return false end
		local d = dist(hx, hy, target.x, target.y)
		local reach = fighting_range(ctx)
		if d <= reach + 100 then return false end
		local blink_range = math.max(Ability.GetLevelSpecialValueFor(item, "blink_range", 1), 1200)
		local radius = spec.key and Ability.GetLevelSpecialValueFor(item, spec.key, 1) or 0
		local x, y
		if radius > 0 then
			-- Overwhelming Blink: land where the blast catches the most
			x, y = fight.best_circle(hx, hy, ctx.units, radius, blink_range, 0, ctx.focus)
		end
		if not x then
			-- stop just inside attack range of the target, on our side of it
			local stop = math.max(d - (reach - 250) * 0.8, 0)
			stop = math.min(stop, blink_range)
			x, y = hx + (target.x - hx) / d * stop, hy + (target.y - hy) / d * stop
		end
		return cast_point(item, x, y, ctx)
	elseif role == "toggle" then
		if Ability.GetToggleState(item) then return false end
		Ability.Toggle(item, false, ctx.push == true, true, ctx.tag)
		mark(item)
		return true
	elseif role == "buff" or role == "self" then
		local max_d = (spec.when == "hurt" or ctx.hp < 0.65) and 1200 or math.max(fighting_range(ctx), 950)
		if not target or dist(hx, hy, target.x, target.y) > max_d then return false end
		return cast_friendly_item(item, beh, ctx, role == "self" and (spec.when == "hurt" or spec.when == "danger"))
	elseif role == "aoe" then
		local radius = spec.key and Ability.GetLevelSpecialValueFor(item, spec.key, 1) or 0
		if radius <= 0 then radius = 500 end
		local score, hits = circle_score(ctx.units, hx, hy, radius, 0)
		if not worth(score, hits, ctx) then return false end
		if has(beh, B_POINT) and not has(beh, B_NO_TARGET) then
			local x, y = fight.best_circle(hx, hy, ctx.units, math.max(radius, 180), math.max(range, 250), 0, ctx.focus)
			return x ~= nil and cast_point(item, x, y, ctx)
		end
		Ability.CastNoTarget(item, false, ctx.push == true, true, ctx.tag)
		mark(item)
		return true
	elseif role == "ground" then
		local radius = math.max((spec.key and Ability.GetLevelSpecialValueFor(item, spec.key, 1)) or special(item, {"radius", "area_of_effect", "impact_radius"}), 180)
		local x, y, score, hits = fight.best_circle(hx, hy, ctx.units, radius, math.max(range, 250), 0, ctx.focus)
		if not x or not worth(score, hits, ctx) then return false end
		return cast_point(item, x, y, ctx)
	elseif role == "midas" then
		local best_u, best_hp = nil, -1
		local lim = math.max(range, 550) + 120
		for _, c in ipairs(ctx.units) do
			if not c.big and not c.hero and not c.immune and dist(hx, hy, c.x, c.y) <= lim and (c.hp or 0) > best_hp then
				best_u, best_hp = c, c.hp or 0
			end
		end
		if not best_u then return false end
		Ability.CastTarget(item, best_u.npc, false, ctx.push == true, true, ctx.tag)
		mark(item)
		return true
	elseif role == "disable" or role == "nuke" or role == "pull" then
		-- Mode-reworked items like item_dc_minotaur_horn may be NO_TARGET self-buffs instead of unit disables
		if has(beh, B_NO_TARGET) and not has(beh, B_UNIT) then
			if not target or dist(hx, hy, target.x, target.y) > math.max(fighting_range(ctx), 950) then return false end
			Ability.CastNoTarget(item, false, ctx.push == true, true, ctx.tag)
			mark(item)
			return true
		end
		local u = target
		if role ~= "nuke" and not (u and (u.big or u.hero)) then
			-- lockdown items are for the dangerous ones; find one in reach
			u = nil
			for _, c in ipairs(ctx.units) do
				if c.big and (not u or c.weight > u.weight) then u = c end
			end
		end
		if not u or u.immune or dist(hx, hy, u.x, u.y) > range + 150 then return false end
		-- don't stack a lockdown on one that is already locked down; chain it later instead
		if role == "disable" and disabled(u.npc) then return false end
		if role == "nuke" and not u.big and u.hp <= attack_damage(hero) * 1.2 then return false end
		if role == "pull" and dist(hx, hy, u.x, u.y) <= fighting_range(ctx) then return false end
		Ability.CastTarget(item, u.npc, false, ctx.push == true, true, ctx.tag)
		mark(item)
		return true
	elseif role == "refresh" then
		if not ctx.big or not refresh_worth(hero) then return false end
		Ability.CastNoTarget(item, false, ctx.push == true, true, ctx.tag)
		mark(item)
		return true
	end
	return false
end

-- The equipped items the caller allows, in the order a fight should use them.
---@param hero userdata
---@param allowed fun(name: string, spec?: table): boolean
---@return userdata[]
function fight.items_in_order(hero, allowed)
	local list = {}
	for slot = 0, 5 do
		local item = NPC.GetItemByIndex(hero, slot)
		if item then
			local spec, name = fight.item_spec(item)
			if spec and name and allowed(name, spec) then
				list[#list + 1] = {item = item, rank = ROLE_RANK[spec.role] or 5, slot = slot}
			end
		end
	end
	table.sort(list, function(a, b)
		if a.rank ~= b.rank then return a.rank < b.rank end
		return a.slot < b.slot
	end)
	local out = {}
	for i, e in ipairs(list) do out[i] = e.item end
	return out
end

-- Spells the hero can actually press, in slot order (talents, stat bonus and the event toys are skipped).
---@param hero userdata
---@return userdata[]
function fight.hero_spells(hero)
	local out = {}
	for i = 0, 23 do
		local ab = NPC.GetAbilityByIndex(hero, i)
		if ab then
			local name = Ability.GetName(ab)
			if not name:find("^special_bonus") and not name:find("^seasonal_") and not Ability.IsAttributes(ab) and not fight.skipped(name)
				and not (Ability.IsInnate(ab) and Ability.IsHidden(ab)) then
				-- Use dynamic runtime behavior (`from_static_data = false`) so souvenirs/affixes that turn a static
				-- passive (e.g. Axe's Counter Helix 3rd skill!) into an active pressable spell are detected & cast!
				local dflags = Ability.GetBehavior(ab, false) or Ability.GetBehavior(ab) or 0
				local has_active = has(dflags, B_NO_TARGET) or has(dflags, B_POINT) or has(dflags, B_UNIT) or has(dflags, B_TOGGLE)
				local is_pass = Ability.IsPassive(ab, false) and not has_active
				if not is_pass and (not has(dflags, B_HIDDEN) or not Ability.IsHidden(ab)) then
					out[#out + 1] = ab
				end
			end
		end
	end
	return out
end


-- Arc Warden's Tempest Double: our clone, a hero of our own we have to give orders to, or it
-- stands where it appeared. It hits what is nearest the hero, casts its own spells, and keeps up.
local double_mem = {next = 0}

-- a Tempest Double (ours or a teammate's): a hero to give orders to, not a teammate to wait for
---@param npc userdata
---@return boolean
function fight.is_double(npc)
	if not (NPC.GetUnitName(npc) or ""):find("arc_warden", 1, true) then return false end
	for _, m in ipairs(NPC.GetModifiers(npc) or {}) do
		if (Modifier.GetName(m) or ""):find("tempest", 1, true) then return true end
	end
	return false
end

local function find_double(hero)
	local name, team = NPC.GetUnitName(hero), Entity.GetTeamNum(hero)
	for _, h in ipairs(Heroes.GetAll() or {}) do
		if h ~= hero and Entity.IsAlive(h) and Entity.GetTeamNum(h) == team and NPC.GetUnitName(h) == name
			and fight.is_double(h) then
			return h
		end
	end
	return nil
end

---@param hero userdata
---@param tag string
---@param push boolean|nil
function fight.double_step(hero, tag, push)
	local t = GameRules.GetGameTime()
	if t < double_mem.next and t > double_mem.next - 5 then return end
	double_mem.next = t + 0.35
	if not NPC.GetUnitName(hero):find("arc_warden", 1, true) then return end
	local double = find_double(hero)
	if not double then return end
	local player = Players.GetLocal()
	local issuer = Enum.PlayerOrderIssuer.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY
	local hp, dp = Entity.GetAbsOrigin(hero), Entity.GetAbsOrigin(double)
	local units = fight.enemies(double, hp, 900)
	if #units > 0 and not NPC.IsStunned(double) then
		local ctx = fight.context(double, units, nil, tag, push)
		ctx.caster = true
		for _, ab in ipairs(fight.hero_spells(double)) do
			-- not its own ult: a double can't make another
			if not (Ability.GetName(ab) or ""):find("tempest_double", 1, true) and fight.cast_spell(ab, ctx) then return end
		end
		-- its copies of our items too (Mjollnir, Hurricane, ...), nothing that spends charges we own
		for _, it in ipairs(fight.items_in_order(double, function(_, spec) return spec.role ~= "heal" and spec.role ~= "midas" end)) do
			if fight.use_item(it, ctx) then return end
		end
		local near = fight.nearest(dp.x, dp.y, units)
		if near and double_mem.target ~= near.npc or t - (double_mem.attack_at or 0) > 2 then
			double_mem.target, double_mem.attack_at = near and near.npc, t
			if near then
				Player.PrepareUnitOrders(player, Enum.UnitOrder.DOTA_UNIT_ORDER_ATTACK_TARGET, near.npc, Vector(0, 0, 0), nil,
					issuer, double, false, false, push == true, true, tag)
			end
		end
	elseif dist(hp.x, hp.y, dp.x, dp.y) > 450 then
		double_mem.target = nil
		Player.PrepareUnitOrders(player, Enum.UnitOrder.DOTA_UNIT_ORDER_MOVE_TO_POSITION, nil, hp, nil,
			issuer, double, false, false, push == true, true, tag)
	end
end

-- Calls a chakram we threw back once nothing is left under it, once we have walked off from it,
-- or when mana is running out. One the player threw by hand is left alone.
---@param hero userdata
---@param tag string
---@param push boolean|nil
---@return boolean
function fight.recall_chakram(hero, tag, push)
	for _, pair in ipairs(CHAKRAMS) do
		local spot = chakram_spot[pair[1]]
		local back = spot and NPC.GetAbility(hero, pair[2])
		if back and not Ability.IsHidden(back) and ready(hero, back) then
			local hx, hy = origin(hero)
			local empty = #fight.enemies(hero, spot, 300) == 0
			local far = dist(hx, hy, spot.x, spot.y) > 1100
			local dry = NPC.GetMana(hero) < NPC.GetMaxMana(hero) * 0.15
			if empty or far or dry then
				Ability.CastNoTarget(back, false, push == true, true, tag)
				mark(back)
				chakram_spot[pair[1]] = nil
				return true
			end
		elseif back and Ability.IsHidden(back) then
			-- not out (any more): it came back by itself, out of mana or range
			local throw = NPC.GetAbility(hero, pair[1])
			local thrown = throw and sent[Entity.GetIndex(throw)]
			if not thrown or GameRules.GetGameTime() - thrown > 3 then chakram_spot[pair[1]] = nil end
		end
	end
	return false
end

---@param hero userdata
---@return boolean
function fight.busy(hero)
	if __hero_channel_like(hero) then return true end
	for i = 0, 5 do
		local ab = NPC.GetAbilityByIndex(hero, i)
		if ab and Ability.IsInAbilityPhase(ab) then return true end
	end
	return false
end

fight.dist = dist
fight.origin = origin
fight.motion = motion
--#endregion

return fight
