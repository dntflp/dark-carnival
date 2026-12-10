-- appended after the header + assets of the bundle: locals like __require / __world are in scope
;(function()
local fails, passes = 0, 0
local function check(name, cond, extra)
	if cond then passes = passes + 1 else fails = fails + 1; print("FAIL: " .. name .. (extra and (" -- " .. tostring(extra)) or "")) end
end
local function near(a, b, eps) return math.abs(a - b) <= (eps or 1e-6) end

-- ---------- world mocks ----------
local ents, next_id = {}, 1
local function unit(o)
	o.id = next_id; next_id = next_id + 1
	o.team = o.team or 3; o.hp = o.hp or 1000; o.maxhp = o.maxhp or 1000
	o.name = o.name or "npc_creep"; o.speed = o.speed or 300; o.range = o.range or 100
	ents[#ents + 1] = o
	return o
end
local HERO = unit({name = "npc_dota_hero_venomancer", team = 2, x = 0, y = 0, hero = true, hp = 1000, maxhp = 1000})
Heroes.GetLocal = function() return HERO end
Heroes.GetAll = function() local r = {} for _, e in ipairs(ents) do if e.hero then r[#r + 1] = e end end return r end
Heroes.InRadius = function() return {} end
Players.GetLocal = function() return {} end
Entity.GetIndex = function(e) return e.id end
Entity.GetTeamNum = function(e) return e.team end
Entity.IsAlive = function() return true end
Entity.IsDormant = function() return false end
Entity.GetAbsOrigin = function(e) return Vector(e.x, e.y, 0) end
Entity.GetHealth = function(e) return e.hp end
Entity.GetMaxHealth = function(e) return e.maxhp end
NPC.GetUnitName = function(e) return e.name end
NPC.IsIllusion = function() return false end
NPC.IsAttacking = function(e) return e.attacking == true end
NPC.GetAttackRange = function(e) return e.range end
NPC.GetAttackRangeBonus = function() return 0 end
NPC.GetHullRadius = function() return 24 end
NPC.GetMoveSpeed = function(e) return e.speed end
NPC.GetMana = function() return 500 end
NPC.GetMaxMana = function() return 500 end
NPC.HasState = function() return false end
NPC.GetModifiers = function() return {} end
NPC.GetAbilityByIndex = function() return nil end
NPC.GetCastRangeBonus = function() return 0 end
NPC.GetMinDamage = function() return 0 end
NPC.GetBonusDamage = function() return 0 end
NPC.IsHero = function(e) return e.hero == true end
NPC.IsBoss = function(e) return e.boss == true end
NPC.IsAncient = function() return false end
NPC.IsVisible = function() return true end
NPC.IsWaitingToSpawn = function() return false end
NPCs.GetAll = function() return ents end
local shared = __require("assets.dc_shared")
local threat = __require("assets.dc_threat")
local fight = __require("assets.dc_fight")
check("fight.threat wired", fight.threat == threat)

-- ---------- stacks ----------
local function rec(x, y, extra)
	local u = {x = x, y = y, vx = 0, vy = 0, weight = 1, hull = 24, npc = unit({x = x, y = y})}
	for k, v in pairs(extra or {}) do u[k] = v end
	return u
end
local list = {}
for i = 1, 6 do list[#list + 1] = rec(math.cos(i) * 80, math.sin(i) * 80) end
for i = 1, 3 do list[#list + 1] = rec(1000 + i * 30, 0) end
local packs = threat.stacks(list, 200, 0, 3)
check("stacks: two packs", #packs == 2, #packs)
check("stacks: big pack first with 6", packs[1] and packs[1].hits == 6, packs[1] and packs[1].hits)
check("stacks: big pack centred near origin", packs[1] and math.abs(packs[1].x) < 60 and math.abs(packs[1].y) < 60)
check("stacks: second pack has 3", packs[2] and packs[2].hits == 3, packs[2] and packs[2].hits)
local epi = threat.epicenter(packs[1])
local best_d = math.huge
for _, u in ipairs(packs[1].members) do best_d = math.min(best_d, math.sqrt((u.x - packs[1].x) ^ 2 + (u.y - packs[1].y) ^ 2)) end
check("epicenter is the member nearest the centre", epi and near(math.sqrt((epi.x - packs[1].x) ^ 2 + (epi.y - packs[1].y) ^ 2), best_d))
check("stacks: empty list", #threat.stacks({}, 200, 0, 3) == 0)
-- prediction is used: units that will walk into the circle count `t` seconds ahead
local moving = {rec(-400, 0, {vx = 400}), rec(400, 0, {vx = -400}), rec(0, 0)}
check("stacks with t uses predicted positions", threat.stacks(moving, 100, 1.0, 1)[1].hits == 3)
local nh, lh = threat.convergence(moving, 0, 0, 100, 1.0)
check("convergence: 1 now, 3 later", nh == 1 and lh == 3, nh .. "/" .. lh)

-- ---------- pressure ----------
local src = {{x = 0, y = 0, vx = 0, vy = 0, reach = 150, threat = 2}}
check("pressure inside reach = threat", near(threat.pressure(src, 100, 0, 0), 2))
check("pressure fades halfway", near(threat.pressure(src, 300, 0, 0), 1), threat.pressure(src, 300, 0, 0))
check("pressure zero beyond falloff", threat.pressure(src, 500, 0, 0) == 0)
local mover = {{x = 0, y = 0, vx = 500, vy = 0, reach = 150, threat = 2}}
check("pressure follows prediction", near(threat.pressure(mover, 500, 0, 1.0), 2) and threat.pressure(mover, 500, 0, 0) == 0)
local cx, cy, cp = threat.calmest(src, 0, 0, 500, 0, 8)
check("calmest picks a zero-pressure spot", cp == 0)
check("calmest honours veto", threat.calmest(src, 0, 0, 400, 0, 8, function() return false end) == nil)

-- ---------- hazards / install ----------
shared.danger_at = nil
threat.install()
check("install fills shared.danger_at", shared.danger_at == threat.hazard_at)
local other = function() return 0 end
shared.danger_at = other
threat.install()
check("install keeps someone else's danger_at", shared.danger_at == other)
__world.gen = __world.gen + 1
check("no hazards -> 0", threat.hazard_at(0, 0) == 0)
local caster = unit({x = 300, y = 0})
local slam = {phase = true}
NPC.GetAbilityByIndex = function(e, i) if e == caster and i == 0 then return slam end return nil end
Ability.IsInAbilityPhase = function(a) return a.phase == true end
Ability.GetBehavior = function(a) return a.beh or 4 end
Ability.GetLevel = function(a) return a.level or 1 end
Ability.GetLevelSpecialValueFor = function(a, key) return (a.specials or {radius = 250})[key] or 0 end
__world.gen = __world.gen + 1
check("wind-up no-target AoE is a hazard", threat.hazard_at(350, 0) == 1)
check("outside the wind-up radius is safe", threat.hazard_at(900, 0) == 0)
slam.phase = false
__world.gen = __world.gen + 1
check("hazard gone once the cast ends", threat.hazard_at(350, 0) == 0)
caster.x = 5000
slam.phase = true
__world.gen = __world.gen + 1
check("far casters ignored", threat.hazard_at(5000, 0) == 0)
slam.phase = false
-- an aimed spell: a strip along the caster's facing, as long as its cast range
caster.x = 300
local wave = {phase = true, beh = 16, specials = {width = 300}}
NPC.GetAbilityByIndex = function(e, i) if e == caster and i == 0 then return wave end return nil end
Ability.GetCastRange = function(a) return a.range or 800 end
local facing = {x = -1, y = 0}
Entity.GetRotation = function() return {GetForward = function() return Vector(facing.x, facing.y, 0) end} end
__world.gen = __world.gen + 1
check("aimed spell: the strip in front of the caster", threat.hazard_at(-300, 0) == 1)
check("aimed spell: its far end", threat.hazard_at(-450, 100) == 1)
check("aimed spell: beside the strip is safe", threat.hazard_at(-300, 400) == 0)
check("aimed spell: behind the caster is safe", threat.hazard_at(800, 0) == 0)
wave.beh, wave.specials = 8, {}
__world.gen = __world.gen + 1
check("single-target spell: no zone", threat.hazard_at(-300, 0) == 0)
wave.specials = {radius = 200}
__world.gen = __world.gen + 1
check("unit-target AoE: a strip as wide as its radius", threat.hazard_at(-600, 150) == 1)
wave.phase = false
NPC.GetAbilityByIndex = function() return nil end

-- thinkers: the radius of the spell that made them, else the table's; map-wide ones skipped
local reports = {}
threat.on_unknown = function(mn, info) reports[mn] = info end
local function thinker(x, y, mods)
	local th = unit({name = "npc_dota_thinker", x = x, y = y})
	th.mods = mods
	return th
end
NPC.GetModifiers = function(e) return e.mods or {} end
Modifier.GetName = function(m) return m.name end
Modifier.GetAbility = function(m) return m.ab end
Modifier.GetDuration = function() return 1 end
Modifier.GetCaster = function() return nil end
Ability.GetName = function(a) return a.name end
local smash_giga = {name = "giga_clown_jump_smash", specials = {radius = 375}}
local t1 = thinker(1000, 0, {{name = "modifier_giant_clown_melee_smash_thinker", ab = smash_giga}})
local t2 = thinker(0, 1000, {{name = "modifier_ringmaster_whoopee_cushion_thinker", ab = {name = "dark_carnival_whoopie_blast", specials = {}}}})
local t3 = thinker(-1000, 0, {{name = "modifier_dark_carnival_cosmic_roshan_roar_thinker", ab = {name = "roar", specials = {radius = 5000}}}})
local t4 = thinker(0, -1000, {{name = "modifier_new_unknown_thing", ab = {name = "mystery", specials = {}}}})
__world.gen = __world.gen + 1
check("thinker: the spell's own radius (giga smash 375)", threat.hazard_at(1350, 0) == 1 and threat.hazard_at(1500, 0) == 0)
check("thinker: unreadable radius falls back to the table", threat.hazard_at(0, 1250) == 1 and threat.hazard_at(0, 1350) == 0)
check("thinker: map-wide roar is not a zone", threat.hazard_at(-1000, 0) == 0)
check("thinker: unknown with no radius is not a zone", threat.hazard_at(0, -1000) == 0)
check("thinker: every one reported once, with what was read",
	reports.modifier_new_unknown_thing ~= nil and reports.modifier_giant_clown_melee_smash_thinker.radius == 375
	and reports.modifier_ringmaster_whoopee_cushion_thinker.known_r == 250)

-- the way out: the nearest safe ring, avoiding pressure
local ex, ey = threat.escape({}, 1000, 0)
check("escape: a spot out of the zone", ex and threat.hazard_at(ex, ey) == 0, ex)
check("escape: the nearest ring that has one", ex and math.sqrt((ex - 1000) ^ 2 + ey ^ 2) <= 450)
check("escape: nothing when already safe", threat.escape({}, 3000, 3000) == nil)
check("escape: honours veto", threat.escape({}, 1000, 0, function() return false end) == nil)

-- Cogliacci's bouncing ball is a zone around itself
local ball = unit({name = "npc_dota_cogliacci_bounce_ball", x = -800, y = 900})
__world.gen = __world.gen + 1
check("bounce ball: a zone around it", threat.hazard_at(-650, 900) == 1 and threat.hazard_at(-500, 900) == 0)
ball.x = 90000
__world.gen = __world.gen + 1

-- a nameless projectile carrier (Cogliacci's wheel): its spot and the ground ahead of it
NPC.HasModifier = function(e, m) return e.mods ~= nil and e.mods[m] == true end
facing.x, facing.y = 0, 1
local shot = unit({name = "", x = 600, y = -900, mods = {modifier_projectile_vision = true}})
__world.gen = __world.gen + 1
check("projectile: a zone on it and ahead of it", threat.hazard_at(600, -900) == 1 and threat.hazard_at(600, -600) == 1
	and threat.hazard_at(600, -1200) == 0 and threat.hazard_at(900, -900) == 0)
shot.x = 90000
facing.x, facing.y = -1, 0
NPC.HasModifier = function() return false end
__world.gen = __world.gen + 1

-- what stood around a big hit: nearest first, thinkers with their modifiers
local around = threat.surroundings(1000, 100, 900)
check("surroundings: thinkers within reach, nearest first", #around >= 1 and around[1].d == 100
	and around[1].mods == "modifier_giant_clown_melee_smash_thinker" and around[1].name == "thinker", #around)
check("surroundings: nothing out of reach", #threat.surroundings(5000, 5000, 900) == 0)
for _, th in ipairs({t1, t2, t3, t4}) do th.x = 90000 end
NPC.GetModifiers = function() return {} end
__world.gen = __world.gen + 1

-- damage taken: burn rate and the health it leads to
GAME_TIME = 100
threat.took(300); threat.took(-5); threat.took("x")
GAME_TIME = 101
threat.took(500)
check("burn: damage per second over the window", near(threat.burn(), 400))
HERO.hp = 1000
check("health_ahead: health minus 1.5 s of burn", near(threat.health_ahead(HERO), 400))
GAME_TIME = 104
check("burn: old hits fall out of the window", threat.burn() == 0 and threat.health_ahead(HERO) == 1000)
threat.took(2000)
check("health_ahead: never below zero", threat.health_ahead(HERO) == 0)
GAME_TIME = 50
check("burn: a clock going back clears it", threat.burn() == 0)

-- ---------- prediction scoring ----------
threat.forget()
-- a creep chasing a kiting hero (hero a bit faster, turning every 1.5s): pursuit beats linear
local chaser = unit({name = "npc_chaser", x = 600, y = 0, speed = 300, range = 100})
local cvx, cvy, px, py = 0, 0, chaser.x, chaser.y
local model
HERO.x, HERO.y = 0, 0
local heading = 0
for step = 1, 600 do
	GAME_TIME = GAME_TIME + 0.05
	__world.gen = __world.gen + 1
	if step % 30 == 0 then heading = heading + 2.2 end
	HERO.x, HERO.y = HERO.x + math.cos(heading) * 330 * 0.05, HERO.y + math.sin(heading) * 330 * 0.05
	local dx, dy = HERO.x - chaser.x, HERO.y - chaser.y
	local d = math.sqrt(dx * dx + dy * dy)
	if d > 124 then chaser.x, chaser.y = chaser.x + dx / d * 300 * 0.05, chaser.y + dy / d * 300 * 0.05 end
	cvx, cvy = cvx * 0.4 + (chaser.x - px) / 0.05 * 0.6, cvy * 0.4 + (chaser.y - py) / 0.05 * 0.6
	px, py = chaser.x, chaser.y
	_, _, model = threat.observe(chaser, chaser.x, chaser.y, cvx, cvy)
end
check("chasing creep: pursue model wins", model == "pursue", model)
print("  " .. threat.report())
-- a creep walking a straight patrol: linear stays (pursue would turn it toward the hero)
threat.forget()
local walker = unit({name = "npc_walker", x = -2000, y = 1500, speed = 300})
HERO.x, HERO.y = 0, 0
for step = 1, 300 do
	GAME_TIME = GAME_TIME + 0.05
	__world.gen = __world.gen + 1
	walker.x = walker.x + 300 * 0.05
	_, _, model = threat.observe(walker, walker.x, walker.y, 300, 0)
end
check("straight walker: linear model wins", model == "linear", model)
-- time going backwards (new match) resets a unit's record without errors
GAME_TIME = 5
local ok = pcall(threat.observe, walker, 0, 0, 0, 0)
check("observe survives a clock reset", ok)
GAME_TIME = 1000

-- ---------- cast gate (Stack & Burst) ----------
local casts = {}
Ability.CastNoTarget = function(a) casts[#casts + 1] = {a = a} end
Ability.CastTarget = function(a, t) casts[#casts + 1] = {a = a, t = t} end
Ability.CastPosition = function(a, p) casts[#casts + 1] = {a = a, p = p} end
Ability.GetName = function(a) return a.name end
Ability.IsHidden = function() return false end
Ability.IsCastable = function() return true end
Ability.GetCastPoint = function() return 0 end
Ability.GetCastRange = function(a) return a.range or 0 end
Ability.GetTargetTeam = function(a) return a.team or 0 end
Ability.IsUltimate = function(a) return a.ult == true end
Ability.GetCooldownLength = function() return 60 end
Ability.GetManaCost = function() return 0 end
Ability.GetCooldown = function() return 0 end
local ult_n = 0
local function new_ult(beh, team, range)
	ult_n = ult_n + 1
	local a = unit({name = "ult" .. ult_n}) -- entindex
	a.ult, a.beh, a.team, a.range, a.level = true, beh, team, range, 1
	a.specials = {radius = 300}
	return a
end
HERO.x, HERO.y = 0, 0
local function heavy(x, y, extra)
	local u = rec(x, y, extra)
	u.hits_to_kill, u.hp, u.big, u.hero = 10, 1000, false, false
	return u
end
local function ctx_for(units, hp)
	local ctx = fight.context(HERO, units, nil, "t", false)
	ctx.hp = hp or 1
	return ctx
end
-- A: 3 in the circle of 6 around -> wait, then fire after hold_max
fight.STACK.enabled, fight.STACK.hold_max = true, 2.5
local A = new_ult(4, 0, 0)
local units = {heavy(50, 0), heavy(-50, 0), heavy(0, 60), heavy(900, 0), heavy(950, 50), heavy(1000, 0)}
casts = {}
local fired_at
for i = 0, 20 do
	GAME_TIME = 1000 + i * 0.2
	if fight.cast_spell(A, ctx_for(units)) then fired_at = GAME_TIME - 1000 break end
end
check("thin pack: ult waits instead of firing at once", fired_at ~= nil and fired_at >= 2.5, fired_at)
check("thin pack: fires after hold_max", fired_at ~= nil and fired_at <= 3.0, fired_at)
-- B: tight pack of 5 -> immediate
GAME_TIME = 2000
local B = new_ult(4, 0, 0)
local tight = {heavy(30, 0), heavy(-30, 0), heavy(0, 40), heavy(0, -40), heavy(60, 60)}
check("tight pack: ult fires immediately", fight.cast_spell(B, ctx_for(tight)) == true)
-- C: a boss in the fight -> immediate even when thin
GAME_TIME = 3000
local C = new_ult(4, 0, 0)
local with_boss = {heavy(50, 0), heavy(900, 0), heavy(950, 0), heavy(1000, 0), heavy(1100, 0)}
with_boss[1].big, with_boss[1].weight = true, 3
check("boss present: no waiting", fight.cast_spell(C, ctx_for(with_boss)) == true)
-- D: hurt hero -> immediate
GAME_TIME = 4000
local D = new_ult(4, 0, 0)
check("hurt hero: no waiting", fight.cast_spell(D, ctx_for(units, 0.3)) == true)
-- E: switch off -> old behaviour (immediate)
GAME_TIME = 5000
fight.STACK.enabled = false
local E = new_ult(4, 0, 0)
check("Stack & Burst off: old behaviour", fight.cast_spell(E, ctx_for(units)) == true)
fight.STACK.enabled = true
-- F: unit-target ult with radius (Noxious Plague) -> epicenter of the pack, not the focus
GAME_TIME = 6000
local F = new_ult(8, 2, 700)
local lone = heavy(300, 0)
local pack = {heavy(500, 400), heavy(560, 420), heavy(520, 460), heavy(480, 380), heavy(540, 400)}
local all = {lone}
for _, u in ipairs(pack) do all[#all + 1] = u end
casts = {}
local cctx = ctx_for(all)
cctx.focus = lone
local okF = fight.cast_spell(F, cctx)
local tgt = casts[1] and casts[1].t
local in_pack = false
for _, u in ipairs(pack) do if tgt == u.npc then in_pack = true end end
check("unit ult: fired", okF == true)
check("unit ult: target is inside the pack, not the focus", in_pack, tgt and tgt.name)
-- G: a non-precious spell is never held
GAME_TIME = 7000
Ability.GetCooldownLength = function() return 8 end
local G = new_ult(4, 0, 0)
G.ult = false
check("short-cooldown AoE: never held", fight.cast_spell(G, ctx_for(units)) == true)
-- H: stack_spell finds a ready precious AoE
Ability.GetCooldownLength = function() return 60 end
local H = new_ult(4, 0, 0)
local saved = fight.hero_spells
fight.hero_spells = function() return {H} end
local sab, srad, skind = fight.stack_spell(HERO)
check("stack_spell returns the ready ult", sab == H and srad == 300 and skind == "around", tostring(skind))
fight.hero_spells = saved

-- Arc Warden's Magnetic Field: under the hero once the fight is on, never on the creeps
GAME_TIME = 8000
local DOME = new_ult(16, 0, 900)
DOME.name, DOME.ult = "arc_warden_magnetic_field_dc", false
check("dome: its own kind", fight.spell_info(DOME).kind == "dome", fight.spell_info(DOME).kind)
casts = {}
local far_pack = {heavy(500, 0), heavy(540, 30), heavy(520, -40)}
check("dome: cast in a fight", fight.cast_spell(DOME, ctx_for(far_pack)) == true)
check("dome: under the hero, not on the pack", casts[1] and casts[1].p and casts[1].p.x == 0 and casts[1].p.y == 0,
	casts[1] and casts[1].p and casts[1].p.x)
GAME_TIME = 8100
local DOME2 = new_ult(16, 0, 900)
DOME2.name, DOME2.ult = "arc_warden_magnetic_field_dc", false
check("dome: not with nobody near", fight.cast_spell(DOME2, ctx_for({heavy(2500, 0), heavy(2600, 0)})) == false)

-- Arc Warden's Runic Infusion / Tempest Double: next to the hero once a fight is on
GAME_TIME = 8200
local RUNES = new_ult(16, 0, 900)
RUNES.name, RUNES.ult = "arc_warden_summon_runes_dc", false
check("summon: its own kind", fight.spell_info(RUNES).kind == "summon")
casts = {}
check("summon: cast with a pack near", fight.cast_spell(RUNES, ctx_for(far_pack)) == true)
check("summon: at the hero", casts[1] and casts[1].p and casts[1].p.x == 0 and casts[1].p.y == 0)
GAME_TIME = 8300
local RUNES2 = new_ult(16, 0, 900)
RUNES2.name, RUNES2.ult = "arc_warden_summon_runes_dc", false
check("summon: not for one creep at full health", fight.cast_spell(RUNES2, ctx_for({heavy(300, 0)})) == false)

-- the double: told apart from a teammate, sent at what is near the hero, called back when idle
do
	local saved_mods, saved_radius, saved_name = NPC.GetModifiers, NPCs.InRadius, HERO.name
	NPC.GetModifiers = function(e) return e.mods or {} end
	local double = unit({name = "npc_dota_hero_arc_warden", team = 2, x = 100, y = 0, hero = true,
		mods = {{name = "modifier_arc_warden_tempest_double"}}})
	local mate = unit({name = "npc_dota_hero_arc_warden", team = 2, x = 5000, y = 0, hero = true})
	check("double: a double", fight.is_double(double) == true)
	check("double: a teammate Arc is not", fight.is_double(mate) == false)
	HERO.name = "npc_dota_hero_arc_warden"
	local foe = unit({name = "npc_creep", team = 3, x = 400, y = 0})
	local around = {foe}
	NPCs.InRadius = function() return around end
	NPC.IsStunned = function() return false end
	NPC.GetItemByIndex = function() return nil end
	local orders = {}
	Player.PrepareUnitOrders = function(_, kind, target, pos, _, _, npc) orders[#orders + 1] = {kind = kind, target = target, pos = pos, npc = npc} end
	GAME_TIME = 9000
	fight.double_step(HERO, "t", false)
	check("double: attacks the enemy near the hero", orders[1] and orders[1].npc == double and orders[1].target == foe,
		orders[1] and orders[1].target and orders[1].target.name)
	around = {}
	double.x = 1500
	orders = {}
	GAME_TIME = 9001
	fight.double_step(HERO, "t", false)
	check("double: comes back when nothing is near", orders[1] and orders[1].npc == double and orders[1].pos and orders[1].pos.x == 0)
	double.x, mate.x, foe.x = 90000, 90000, 90000
	NPC.GetModifiers, NPCs.InRadius, HERO.name = saved_mods, saved_radius, saved_name
end

-- ---------- Venomancer's plague: 10 caught or the boss ----------
fight.hero_spells = saved
local casts_log, fails_log = {}, {}
fight.on_cast = function(name, kind, hits) casts_log[#casts_log + 1] = {name = name, hits = hits} end
fight.on_cast_fail = function(name, kind, target) fails_log[#fails_log + 1] = {name = name, target = target} end
local function plague()
	local a = new_ult(8, 2, 700)
	a.name = "venomancer_noxious_plague_dc"
	return a
end
local function pack_at(cx, cy, n)
	local out = {}
	for i = 1, n do out[#out + 1] = heavy(cx + math.cos(i) * 60, cy + math.sin(i) * 60) end
	return out
end
GAME_TIME = 8000
local P1 = plague()
casts = {}
check("plague: 9 in the pack -> held", fight.cast_spell(P1, ctx_for(pack_at(400, 0, 9))) == false and #casts == 0)
GAME_TIME = 8010
local ten = pack_at(400, 0, 10)
local ctx10 = ctx_for(ten)
check("plague: 10 in the pack -> cast", fight.cast_spell(P1, ctx10) == true)
local tgt10 = casts[#casts] and casts[#casts].t
local in10 = false
for _, u in ipairs(ten) do if u.npc == tgt10 then in10 = true end end
check("plague: aimed into the pack", in10)
-- the cast is checked: the cooldown started -> reported with what it caught
local cd_of = {}
Ability.GetCooldown = function(a) return cd_of[a] or 0 end
cd_of[P1] = 40
GAME_TIME = GAME_TIME + 0.2
fight.verify_casts()
check("verified cast reported", #casts_log == 1 and casts_log[1].hits >= 10, #casts_log)
-- a boss with only 3 adds: the rule allows the boss
GAME_TIME = 8100
local P2 = plague()
local boss_fight = pack_at(400, 0, 3)
local boss = heavy(450, 50)
boss.big, boss.weight = true, 3
boss_fight[#boss_fight + 1] = boss
casts = {}
check("plague: boss fight -> cast", fight.cast_spell(P2, ctx_for(boss_fight)) == true)
check("plague: on the boss", casts[#casts] and casts[#casts].t == boss.npc)
-- the order never went off (cooldown stays 0): reported, and the boss sits out for this spell
GAME_TIME = GAME_TIME + 1.5
fight.verify_casts()
local plague_fails = 0
for _, f in ipairs(fails_log) do if f.name == "venomancer_noxious_plague_dc" then plague_fails = plague_fails + 1 end end
check("failed cast reported", plague_fails == 1, plague_fails)
casts = {}
check("failed target skipped for a while", fight.cast_spell(P2, ctx_for(boss_fight)) == false and #casts == 0)
GAME_TIME = GAME_TIME + 6
check("failed target allowed again later", fight.cast_spell(P2, ctx_for(boss_fight)) == true)
-- nothing big, only 3: held
GAME_TIME = 8300
local P3 = plague()
check("plague: 3 and no boss -> held", fight.cast_spell(P3, ctx_for(pack_at(400, 0, 3))) == false)
-- the switch off: the old rules
fight.STACK.enabled = false
check("Stack & Burst off: plague as before", fight.cast_spell(P3, ctx_for(pack_at(400, 0, 3))) == true)
fight.STACK.enabled = true
-- spells on charges (Plague Ward) and spells that only show in the mana pool count as cast
local W = new_ult(16, 0, 600)
W.name, W.ult = "venomancer_plague_ward_dc", false
W.specials = {radius = 200}
local charges = {[W] = 3}
Ability.GetCurrentCharges = function(a) return charges[a] end
Ability.GetCooldownLength = function() return 8 end
local function fails_of(name) local n = 0 for _, f in ipairs(fails_log) do if f.name == name then n = n + 1 end end return n end
GAME_TIME = 8500
check("ward: cast", fight.cast_spell(W, ctx_for(pack_at(300, 0, 3))) == true)
charges[W] = 2
GAME_TIME = GAME_TIME + 1.5
fight.verify_casts()
check("ward: a used charge counts as cast", fails_of("venomancer_plague_ward_dc") == 0, fails_of("venomancer_plague_ward_dc"))
local M = new_ult(16, 0, 600)
M.name, M.ult = "some_nuke", false
Ability.GetManaCost = function(a) return a == M and 100 or 0 end
local mana = 500
NPC.GetMana = function() return mana end
GAME_TIME = 8600
check("nuke: cast", fight.cast_spell(M, ctx_for(pack_at(300, 0, 3))) == true)
mana = 400
GAME_TIME = GAME_TIME + 1.5
fight.verify_casts()
check("nuke: spent mana counts as cast", fails_of("some_nuke") == 0, fails_of("some_nuke"))
Ability.GetCurrentCharges = function() return nil end
Ability.GetManaCost = function() return 0 end
NPC.GetMana = function() return 500 end
Ability.GetCooldownLength = function() return 60 end
Ability.GetCooldown = function() return 0 end

-- difficulty: the lobby counts from 1 like the stats (1 = Clown, 2 = Joker)
local STATS = __require("assets.dc_stats")
STATS.difficulty = nil
GameRules.GetLobbyObjectJson = function() return '{"custom_difficulty": 2, "x": 1}' end
check("difficulty: lobby 2 is stats key 2", STATS.read_difficulty() == "2", STATS.read_difficulty())

print(string.format("THREAT TESTS: %d passed, %d failed", passes, fails))
FAILS = (FAILS or 0) + fails
end)()
