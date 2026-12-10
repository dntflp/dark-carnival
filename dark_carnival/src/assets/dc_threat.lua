-- Threat model shared by the fight module and self-play:
--   1. where each enemy will be: three motion models per unit, and the bot keeps score of how
--      far off each one was, per unit type, so aiming uses whichever is really closest;
--   2. how dangerous a spot is: a pressure field from every enemy's reach and threat, at a
--      moment in the future, plus hazard zones from enemy thinkers and spell wind-ups
--      (shared.danger_at when nobody else provides it) and the way out of them;
--   3. where enemies bunch up: packs ("stacks") and whether a pack is still tightening, so big
--      AoE spells wait for the pack instead of firing into the first three creeps;
--   4. how fast the hero is losing health, so the fight judges health by where it is heading.
local T = {}

local shared = __require("assets.dc_shared")

T.CFG = {
	horizon = 0.5,          -- seconds ahead each prediction is checked against reality
	sample_every = 0.25,    -- per unit, how often a prediction is filed for checking
	min_samples = 8,        -- a model needs this many checks for its score to count
	err_ema = 0.12,         -- smoothing of the running error
	forget_after = 5,       -- drop a unit's record when unseen this long
	field_falloff = 300,    -- pressure fades to zero this far beyond an enemy's reach
	hazard_margin = 40,     -- hazard circles count this much bigger than they are
	cast_hazard_min_r = 150, -- smaller no-target casts are not worth walking around
	hazard_scan = 1800,     -- only enemies this close to us are checked for wind-ups
	projectile_r = 170,     -- a carried projectile's zone, and how far ahead of it the zone runs
	projectile_ahead = 350,
	thinker_min_r = 100,    -- a thinker's spell radius outside these is not taken as its zone
	thinker_max_r = 700,
	strip_min_half = 110,   -- half-width of an aimed spell's strip when its width can't be read
	strip_max_half = 400,
	strip_min_len = 300,    -- length of the strip when the cast range can't be read
	strip_max_len = 1400,
	escape_reach = 720,     -- how far to look for ground out of the hazards
	burn_window = 2,        -- seconds of damage taken that set the burn rate
	burn_ahead = 1.5,       -- health is judged this many seconds ahead at that rate
}

local function now() return GameRules.GetGameTime() end

local function dist(ax, ay, bx, by)
	local dx, dy = ax - bx, ay - by
	return math.sqrt(dx * dx + dy * dy)
end

--#region Prediction
-- "linear": keeps going the way it went. "pursue": runs at its move speed to intercept the nearest
-- hero of ours, and once in attack range follows that hero step for step (what melee creeps
-- actually do). "hold": stays put.
local MODELS = {"linear", "pursue", "hold"}

local units = {} -- entindex -> {seen, next_sample, pending = {{due, x = {model->x}, y = {model->y}}}}
local scores = {} -- class -> model -> {err, n}
local heroes_gen, heroes_list = -1, {}
local hero_motion = {} -- entindex -> {x, y, t, vx, vy}, smoothed like dc_fight's motion()

-- our team's heroes with their velocity, once per callback (the chase targets for "pursue")
local function our_heroes()
	if heroes_gen ~= __world.gen then
		heroes_gen, heroes_list = __world.gen, {}
		local me = Heroes.GetLocal()
		if me then
			local team = Entity.GetTeamNum(me)
			local t = now()
			for _, h in ipairs(Heroes.GetAll() or {}) do
				if Entity.IsAlive(h) and Entity.GetTeamNum(h) == team and not NPC.IsIllusion(h) then
					local p = Entity.GetAbsOrigin(h)
					local key = Entity.GetIndex(h)
					local m = hero_motion[key]
					if not m or t < m.t or t - m.t >= 0.6 then
						m = {x = p.x, y = p.y, t = t, vx = 0, vy = 0}
						hero_motion[key] = m
					elseif t - m.t > 0.05 then
						local dt = t - m.t
						m.vx = m.vx * 0.4 + (p.x - m.x) / dt * 0.6
						m.vy = m.vy * 0.4 + (p.y - m.y) / dt * 0.6
						m.x, m.y, m.t = p.x, p.y, t
					end
					heroes_list[#heroes_list + 1] = {x = p.x, y = p.y, vx = m.vx, vy = m.vy}
				end
			end
		end
	end
	return heroes_list
end

-- velocity each model predicts for this unit
local function model_velocity(model, npc, x, y, vx, vy)
	if model == "linear" then return vx, vy end
	if model == "hold" then return 0, 0 end
	local best, target = math.huge, nil
	for _, h in ipairs(our_heroes()) do
		local d = dist(x, y, h.x, h.y)
		if d < best then best, target = d, h end
	end
	if not target then return vx, vy end
	local speed = NPC.GetMoveSpeed(npc) or 0
	local reach = (NPC.GetAttackRange(npc) or 100) + (NPC.GetHullRadius(npc) or 24)
	if best <= reach + 20 then
		-- in reach: it keeps up with its target (standing still when the target does)
		local hs = math.sqrt(target.vx * target.vx + target.vy * target.vy)
		if hs <= speed or hs <= 0 then return target.vx, target.vy end
		return target.vx / hs * speed, target.vy / hs * speed
	end
	-- out of reach: run for where the target will be when we get there
	local lead_t = math.min(best / math.max(speed, 1), 1.0)
	local ax, ay = target.x + target.vx * lead_t, target.y + target.vy * lead_t
	local d = dist(x, y, ax, ay)
	if d <= 1 then return 0, 0 end
	return (ax - x) / d * speed, (ay - y) / d * speed
end

local function class_of(npc)
	return NPC.GetUnitName(npc) or "?"
end

local function score_of(class, model)
	local c = scores[class]
	if not c then
		c = {}
		scores[class] = c
	end
	local s = c[model]
	if not s then
		s = {err = 0, n = 0}
		c[model] = s
	end
	return s
end

-- the model with the lowest checked error for this class; linear until there is evidence
local function best_model(class)
	local pick, pick_err = "linear", math.huge
	local c = scores[class]
	if not c then return pick end
	for _, m in ipairs(MODELS) do
		local s = c[m]
		if s and s.n >= T.CFG.min_samples and s.err < pick_err then pick, pick_err = m, s.err end
	end
	return pick
end

-- Called for every enemy the fight module looks at, with its smoothed observed velocity.
-- Files predictions for later checking, checks the ones that came due, and returns the velocity
-- of the most accurate model for this unit type (what lead() extrapolates with).
---@return number vx, number vy, string model
function T.observe(npc, x, y, vx, vy)
	local t = now()
	local key = Entity.GetIndex(npc)
	local rec = units[key]
	if not rec or t < rec.seen then -- game time went backwards: a new match
		rec = {seen = t, next_sample = t, pending = {}}
		units[key] = rec
	end
	rec.seen = t
	local class = class_of(npc)
	-- check what came due
	local keep = {}
	for _, p in ipairs(rec.pending) do
		if t >= p.due then
			if t - p.due < 0.2 then -- only score checks taken close to their due time
				for _, m in ipairs(MODELS) do
					local s = score_of(class, m)
					local e = dist(p.x[m], p.y[m], x, y)
					s.err = s.n == 0 and e or (s.err + (e - s.err) * T.CFG.err_ema)
					s.n = s.n + 1
				end
			end
		else
			keep[#keep + 1] = p
		end
	end
	rec.pending = keep
	if t >= rec.next_sample and #keep < 4 then
		rec.next_sample = t + T.CFG.sample_every
		local h = T.CFG.horizon
		local p = {due = t + h, x = {}, y = {}}
		for _, m in ipairs(MODELS) do
			local mvx, mvy = model_velocity(m, npc, x, y, vx, vy)
			p.x[m], p.y[m] = x + mvx * h, y + mvy * h
		end
		rec.pending[#rec.pending + 1] = p
	end
	local m = best_model(class)
	local bvx, bvy = model_velocity(m, npc, x, y, vx, vy)
	return bvx, bvy, m
end

-- drop records of units not seen for a while (call now and then)
function T.forget_stale()
	local t = now()
	for key, rec in pairs(units) do
		if t - rec.seen > T.CFG.forget_after or t < rec.seen then units[key] = nil end
	end
end

function T.forget()
	units, scores, hero_motion = {}, {}, {}
end

-- per model: average error over the unit types with enough checks, and for how many it is the best
function T.report_data()
	local out = {}
	for _, m in ipairs(MODELS) do
		local sum, n, picked = 0, 0, 0
		for class, c in pairs(scores) do
			local s = c[m]
			if s and s.n >= T.CFG.min_samples then
				sum, n = sum + s.err, n + 1
				if best_model(class) == m then picked = picked + 1 end
			end
		end
		out[m] = {err = n > 0 and math.floor(sum / n + 0.5) or nil, types = n, best = picked}
	end
	return out
end

-- one line per model: average error over every unit type that has enough checks
---@return string
function T.report()
	local parts = {}
	for _, m in ipairs(MODELS) do
		local sum, n, picked = 0, 0, 0
		for class, c in pairs(scores) do
			local s = c[m]
			if s and s.n >= T.CFG.min_samples then
				sum, n = sum + s.err, n + 1
				if best_model(class) == m then picked = picked + 1 end
			end
		end
		parts[#parts + 1] = n > 0 and string.format("%s %.0fu (best for %d/%d types)", m, sum / n, picked, n)
			or (m .. " -")
	end
	return "prediction error @" .. T.CFG.horizon .. "s: " .. table.concat(parts, ", ")
end
--#endregion

--#region Pressure field
-- Sources are the fight module's unit records: x, y, vx, vy (already the best model's velocity),
-- plus reach/threat when self-play sized them up (otherwise attack range and weight).
local function reach_of(u)
	return u.reach or ((NPC.GetAttackRange(u.npc) or 100) + (u.hull or 24) + 60)
end

-- Enemy pressure on a spot `t` seconds from now, in the same units as self-play's crowd limit
-- (engage_limit): every enemy that can hit the spot then adds its threat, fading to zero
-- field_falloff beyond its reach.
---@param list table[] fight.enemies() records
---@return number
function T.pressure(list, x, y, t)
	t = t or 0
	local total, fall = 0, T.CFG.field_falloff
	for _, u in ipairs(list) do
		local px, py = u.x + (u.vx or 0) * t, u.y + (u.vy or 0) * t
		local d = dist(x, y, px, py)
		local r = reach_of(u)
		if d <= r + fall then
			local w = u.threat or u.weight or 1
			total = total + (d <= r and w or w * (1 - (d - r) / fall))
		end
	end
	return total
end

-- The least pressured spot `step` away from (x, y), tried in `n` directions, `t` seconds ahead.
-- `ok(px, py)` can veto spots (walls, hazards). Returns nil when every direction was vetoed.
---@return number|nil x, number y, number pressure
function T.calmest(list, x, y, step, t, n, ok)
	local bx, by, bp
	n = n or 12
	for i = 0, n - 1 do
		local a = i / n * math.pi * 2
		local px, py = x + math.cos(a) * step, y + math.sin(a) * step
		if not ok or ok(px, py) then
			local p = T.pressure(list, px, py, t)
			if not bp or p < bp then bx, by, bp = px, py, p end
		end
	end
	return bx, by, bp
end
--#endregion

--#region Hazards
-- Ground to stay off, rebuilt once per callback from what the enemies are doing:
--   * enemy thinkers (telegraphs and pools): the radius of the spell that made them, else the one
--     in THINKERS. Every enemy thinker is reported once (T.on_unknown) with what could be read, so
--     the estimated radii can be replaced with real ones;
--   * an enemy winding up a spell: a no-target AoE is a circle around it, an aimed spell a strip
--     from it along its facing, as long as the cast range and as wide as the spell.
-- A hazard is a circle {x, y, r} or a strip {x, y, x2, y2, r} (r: half its width).

-- modifier name -> radius, for when the spell's own radius can't be read (it reads 0 for several
-- of them). "estimate": not measured yet.
local THINKERS = {
	modifier_giant_clown_melee_smash_thinker = 225, -- the giga clowns' jump smash makes it too, at 375
	modifier_pie_target_thinker = 275,
	modifier_monkey_king_spring_thinker = 415,
	modifier_dark_carnival_monkey_king_spring_telegraph = 415,
	modifier_dark_carnival_cosmic_jelly_acid_pool = 330,
	modifier_dark_carnival_undying_clown_decay_thinker = 345,
	modifier_ringmaster_whoopee_cushion_thinker = 250, -- estimate
	modifier_dark_carnival_cogliacci_whoopee_cloud = 250, -- estimate
	modifier_dark_carnival_cogliacci_wheel_of_wonder_thinker = 300, -- estimate
	modifier_dark_carnival_elite_meteoric_thinker = 275, -- estimate
	modifier_dark_carnival_elite_shock_bolt_thinker = 200, -- estimate
	modifier_dark_carnival_elite_shock_thinker = 200, -- estimate
	modifier_dark_carnival_elite_explosive_thinker = 250, -- estimate
	modifier_dark_carnival_gaoler_melee_smash_thinker = 250,
	modifier_dark_carnival_naga_siren_ensnare_thinker = 250,
}
-- enemy thinkers that aren't ground to keep off: map-wide effects and markers
local NOT_HAZARD = {
	modifier_dark_carnival_cosmic_roshan_roar_thinker = true, -- radius 5000: the whole map
	modifier_jack_in_the_box_dummy_thinker = true,
	modifier_item_dark_carnival_relic_deploy_turrets_drop = true,
	modifier_dark_carnival_broodmother_web = true, -- her web: radius 0, slows, no damage
}
-- enemy units that are themselves the danger, by a piece of the unit name -> radius around them:
-- Cogliacci's bouncing balls hit for 1000-1200 within 130-200 of the hero (beta 12 log)
local HAZARD_UNITS = {
	bounce_ball = 200,
}
local hazards, hazards_gen = {}, -1
local reported = {}
local radius_cache = {} -- ability name -> radius read from it

-- set by self-play to its debug log
T.on_unknown = nil

local function special(ability, keys)
	local level = math.max(1, Ability.GetLevel(ability))
	for _, key in ipairs(keys) do
		local v = Ability.GetLevelSpecialValueFor(ability, key, level)
		if v and v > 0 then return v end
	end
	return 0
end

local RADIUS_KEYS = {"radius", "aoe_radius", "area_of_effect", "impact_radius", "damage_radius", "slam_radius",
	"smash_radius", "jump_radius", "explosion_radius", "splash_radius"}
local WIDTH_KEYS = {"width", "line_width", "end_width", "wave_width", "start_width", "start_radius", "end_radius"}
local LENGTH_KEYS = {"distance", "length", "range", "travel_distance", "max_distance"}

local function special_radius(ability)
	return special(ability, RADIUS_KEYS)
end

local NO_TARGET, UNIT_TARGET, POINT = 4, 8, 16
local function has(flags, bit) return flags % (bit * 2) >= bit end

-- a thinker's radius: its spell's (cached by name), else the THINKERS entry; nil when unknown
local function thinker_radius(m, mn)
	local r = 0
	pcall(function()
		local ab = Modifier.GetAbility(m)
		if not ab then return end
		local name = Ability.GetName(ab) or ""
		r = radius_cache[name]
		if not r then
			r = special_radius(ab)
			radius_cache[name] = r
		end
	end)
	if r >= T.CFG.thinker_min_r and r <= T.CFG.thinker_max_r then return r end
	return THINKERS[mn]
end

local function report(m, mn)
	reported[mn] = true
	-- everything that helps register it: its spell's radius, how long it lasts, who made it
	local info = {}
	pcall(function()
		local ab = Modifier.GetAbility(m)
		if ab then info.ability, info.radius = Ability.GetName(ab), special_radius(ab) end
	end)
	pcall(function() info.duration = Modifier.GetDuration(m) end)
	pcall(function()
		local c = Modifier.GetCaster(m)
		info.caster = c and NPC.GetUnitName(c) or nil
	end)
	info.known_r = THINKERS[mn]
	if T.on_unknown then T.on_unknown(mn, info) end
end

-- the zone a spell being wound up will hit, or nil (single-target spells can't be stepped out of)
local function windup_hazard(npc, p, ab)
	local flags = Ability.GetBehavior(ab, false) or 0
	local r = special_radius(ab)
	if not has(flags, UNIT_TARGET) and not has(flags, POINT) then
		if has(flags, NO_TARGET) and r >= T.CFG.cast_hazard_min_r then return {x = p.x, y = p.y, r = r} end
		return nil
	end
	local w = special(ab, WIDTH_KEYS)
	if r <= 0 and w <= 0 and not has(flags, POINT) then return nil end
	local ok_f, fwd = pcall(function() return Entity.GetRotation(npc):GetForward() end)
	if not ok_f or not fwd then return nil end
	local range = Ability.GetCastRange(ab) or 0
	if range <= 0 then range = special(ab, LENGTH_KEYS) end
	local C = T.CFG
	local half = math.min(C.strip_max_half, math.max(w / 2, r, C.strip_min_half))
	local len = math.max(C.strip_min_len, math.min(C.strip_max_len, range + r))
	return {x = p.x, y = p.y, x2 = p.x + fwd.x * len, y2 = p.y + fwd.y * len, r = half}
end

local function rebuild_hazards()
	hazards_gen, hazards = __world.gen, {}
	local me = Heroes.GetLocal()
	if not me then return end
	local team = Entity.GetTeamNum(me)
	local mp = Entity.GetAbsOrigin(me)
	for _, npc in ipairs(__world.npcs()) do
		if Entity.IsAlive(npc) and not Entity.IsDormant(npc) and Entity.GetTeamNum(npc) ~= team then
			local p = Entity.GetAbsOrigin(npc)
			if dist(p.x, p.y, mp.x, mp.y) > T.CFG.hazard_scan then
				-- far away: can't reach us this tick
			elseif NPC.GetUnitName(npc) == "npc_dota_thinker" then
				for _, m in ipairs(NPC.GetModifiers(npc) or {}) do
					local mn = Modifier.GetName(m) or ""
					if mn ~= "" and not NOT_HAZARD[mn] then
						local r = thinker_radius(m, mn)
						if r then hazards[#hazards + 1] = {x = p.x, y = p.y, r = r} end
						if not reported[mn] then report(m, mn) end
					end
				end
			else
				local un = NPC.GetUnitName(npc) or ""
				for piece, r in pairs(HAZARD_UNITS) do
					if un:find(piece, 1, true) then hazards[#hazards + 1] = {x = p.x, y = p.y, r = r} end
				end
				-- a nameless unit carrying a projectile: Cogliacci's wheel throws these, 2000 a hit
				-- within 140-170 of the hero (beta 13 log). The ground just ahead of it too.
				if un == "" and NPC.HasModifier(npc, "modifier_projectile_vision") then
					local C = T.CFG
					local ok_f, fwd = pcall(function() return Entity.GetRotation(npc):GetForward() end)
					if ok_f and fwd then
						hazards[#hazards + 1] = {x = p.x, y = p.y, x2 = p.x + fwd.x * C.projectile_ahead,
							y2 = p.y + fwd.y * C.projectile_ahead, r = C.projectile_r}
					else
						hazards[#hazards + 1] = {x = p.x, y = p.y, r = C.projectile_r}
					end
				end
				for i = 0, 8 do
					local ab = NPC.GetAbilityByIndex(npc, i)
					if ab and Ability.IsInAbilityPhase(ab) then
						local h = windup_hazard(npc, p, ab)
						if h then hazards[#hazards + 1] = h end
						break
					end
				end
			end
		end
	end
end

local function hazard_dist(x, y, h)
	if not h.x2 then return dist(x, y, h.x, h.y) end
	local dx, dy = h.x2 - h.x, h.y2 - h.y
	local l2 = dx * dx + dy * dy
	local s = l2 > 0 and math.max(0, math.min(1, ((x - h.x) * dx + (y - h.y) * dy) / l2)) or 0
	return dist(x, y, h.x + dx * s, h.y + dy * s)
end

-- 1 inside a known hazard zone, 0 outside (the scale shared.danger_at callers expect)
function T.hazard_at(x, y)
	if hazards_gen ~= __world.gen then rebuild_hazards() end
	for _, h in ipairs(hazards) do
		if hazard_dist(x, y, h) <= h.r + T.CFG.hazard_margin then return 1 end
	end
	return 0
end

-- The nearest ground out of every hazard from (x, y): rings of 12 directions, 90 units apart, out
-- to escape_reach; on the first ring that has one, the spot with the least enemy pressure from
-- `list`. `ok(px, py)` vetoes spots (walls). nil when (x, y) is safe or nothing near is.
---@return number|nil x, number y
function T.escape(list, x, y, ok)
	if T.hazard_at(x, y) <= 0 then return nil end
	for step = 90, T.CFG.escape_reach, 90 do
		local bx, by, bp
		for i = 0, 11 do
			local a = i / 12 * math.pi * 2
			local px, py = x + math.cos(a) * step, y + math.sin(a) * step
			if T.hazard_at(px, py) <= 0 and (not ok or ok(px, py)) then
				local p = T.pressure(list or {}, px, py, 0.3)
				if not bp or p < bp then bx, by, bp = px, py, p end
			end
		end
		if bx then return bx, by end
	end
	return nil
end

-- What stood around (x, y) when a big hit landed, for the run log: enemy units with the spell they
-- were winding up, thinkers with their modifiers. Finds what a zone we don't know looks like.
function T.surroundings(x, y, r)
	local me = Heroes.GetLocal()
	if not me then return {} end
	local team, out = Entity.GetTeamNum(me), {}
	for _, npc in ipairs(__world.npcs()) do
		if Entity.IsAlive(npc) and Entity.GetTeamNum(npc) ~= team then
			local p = Entity.GetAbsOrigin(npc)
			local d = dist(p.x, p.y, x, y)
			if d <= r then
				local e = {name = (NPC.GetUnitName(npc) or "?"):gsub("^npc_dota_", ""), d = math.floor(d)}
				if e.name == "" then
					-- nameless: what Cogliacci's wheel hits with is one of these; its class and modifiers tell it
					e.class = Entity.GetClassName(npc)
					local mods = {}
					for _, m in ipairs(NPC.GetModifiers(npc) or {}) do mods[#mods + 1] = Modifier.GetName(m) end
					e.mods = table.concat(mods, ",")
				elseif e.name == "thinker" then
					local mods = {}
					for _, m in ipairs(NPC.GetModifiers(npc) or {}) do mods[#mods + 1] = Modifier.GetName(m) end
					e.mods = table.concat(mods, ",")
				else
					for i = 0, 8 do
						local ab = NPC.GetAbilityByIndex(npc, i)
						if ab and Ability.IsInAbilityPhase(ab) then e.windup = Ability.GetName(ab); break end
					end
				end
				out[#out + 1] = e
				if #out >= 12 then break end
			end
		end
	end
	table.sort(out, function(a, b) return a.d < b.d end)
	return out
end

-- register a thinker modifier as a hazard of radius r
function T.add_thinker(modifier_name, r)
	THINKERS[modifier_name] = r
end

-- Self-play reads shared.danger_at in a dozen places, but nothing in this script ever set it
-- (it was meant to come from a separate dodger script). Fill it unless something else does.
function T.install()
	if shared.danger_at == nil then
		shared.danger_at = T.hazard_at
		shared.danger_from_threat = true
	end
end
--#endregion

--#region Damage taken
-- What the local hero took lately, so health is judged by where it is heading, not only where
-- it is: at difficulty 5 a pack takes 60% in two seconds, faster than a 40% retreat line reacts.
local took = {} -- {t, amount}, oldest first

function T.took(amount)
	if type(amount) ~= "number" or amount <= 0 then return end
	took[#took + 1] = {t = now(), amount = amount}
	if #took > 200 then table.remove(took, 1) end
end

-- damage per second over the last `window` seconds
function T.burn(window)
	window = window or T.CFG.burn_window
	local t, sum = now(), 0
	for i = #took, 1, -1 do
		local e = took[i]
		if e.t > t + 0.5 then
			took = {} -- the clock went back: a new match
			return 0
		end
		if t - e.t > window then break end
		sum = sum + e.amount
	end
	return sum / window
end

-- health in `ahead` seconds if the damage keeps coming as it has (never below 0)
function T.health_ahead(hero, ahead)
	local hp = Entity.GetHealth(hero) or 0
	return math.max(0, hp - T.burn() * (ahead or T.CFG.burn_ahead))
end
--#endregion

--#region Stacks
-- Where `list` will be bunched `t` seconds from now: greedy packs of `radius`, best first.
-- Each pack: {x, y, hits, weight, members}. Candidate centres are every unit and the middle of
-- everything around it, so a pack is found even when no unit stands in its middle.
---@return table[]
function T.stacks(list, radius, t, max_packs)
	t = t or 0
	local pts = {}
	for i, u in ipairs(list) do
		pts[i] = {u = u, x = u.x + (u.vx or 0) * t, y = u.y + (u.vy or 0) * t, w = u.weight or 1, used = false}
	end
	local packs = {}
	for _ = 1, max_packs or 3 do
		local best
		for _, c in ipairs(pts) do
			if not c.used then
				-- the unit itself, then the centroid of what surrounds it
				local sx, sy, n = 0, 0, 0
				for _, o in ipairs(pts) do
					if not o.used and dist(c.x, c.y, o.x, o.y) <= radius then sx, sy, n = sx + o.x, sy + o.y, n + 1 end
				end
				for _, cand in ipairs({{c.x, c.y}, {sx / n, sy / n}}) do
					local hits, weight, spread, members = 0, 0, 0, {}
					for _, o in ipairs(pts) do
						local d = dist(cand[1], cand[2], o.x, o.y)
						if not o.used and d <= radius + (o.u.hull or 24) * 0.5 then
							hits, weight, spread = hits + 1, weight + o.w, spread + d * d
							members[#members + 1] = o
						end
					end
					-- equal cover: the centre that sits tighter in the pack (more margin for the aim)
					if not best or weight > best.weight or (weight == best.weight and spread < best.spread) then
						best = {x = cand[1], y = cand[2], hits = hits, weight = weight, spread = spread, members = members}
					end
				end
			end
		end
		if not best or best.hits == 0 then break end
		local us = {}
		for _, o in ipairs(best.members) do
			o.used = true
			us[#us + 1] = o.u
		end
		best.members = us
		packs[#packs + 1] = best
	end
	return packs
end

-- The unit closest to a pack's centre: where a unit-target AoE (Noxious Plague) should land.
function T.epicenter(pack)
	local pick, best = nil, math.huge
	for _, u in ipairs(pack.members) do
		local d = dist(u.x, u.y, pack.x, pack.y)
		if d < best then pick, best = u, d end
	end
	return pick
end

-- Is the pack around (x, y) still tightening? Compares how much of `list` a circle there
-- covers now with `ahead` seconds from now (on predicted positions).
---@return number now_hits, number later_hits
function T.convergence(list, x, y, radius, ahead)
	local now_h, later_h = 0, 0
	for _, u in ipairs(list) do
		local r = radius + (u.hull or 24) * 0.5
		if dist(x, y, u.x, u.y) <= r then now_h = now_h + 1 end
		if dist(x, y, u.x + (u.vx or 0) * ahead, u.y + (u.vy or 0) * ahead) <= r then later_h = later_h + 1 end
	end
	return now_h, later_h
end
--#endregion

return T
