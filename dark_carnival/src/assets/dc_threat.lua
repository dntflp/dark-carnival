-- Threat model shared by the fight module and self-play:
--   1. where each enemy will be: three motion models per unit, and the bot keeps score of how
--      far off each one was, per unit type, so aiming uses whichever is really closest;
--   2. how dangerous a spot is: a pressure field from every enemy's reach and threat, at a
--      moment in the future, plus telegraphed hazard zones (shared.danger_at when nobody else
--      provides it);
--   3. where enemies bunch up: packs ("stacks") and whether a pack is still tightening, so big
--      AoE spells wait for the pack instead of firing into the first three creeps.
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
-- Telegraphed zones to stay out of: enemies winding up a no-target AoE around themselves, plus
-- hazard thinkers registered by name. Unknown enemy thinkers are reported once (T.on_unknown)
-- so their names can be added to THINKERS instead of guessing which ones hurt.
local THINKERS = {} -- modifier name -> radius
local hazards, hazards_gen = {}, -1
local reported = {}

-- set by self-play to its debug log
T.on_unknown = nil

local function special_radius(ability)
	local level = math.max(1, Ability.GetLevel(ability))
	for _, key in ipairs({"radius", "aoe_radius", "area_of_effect", "impact_radius", "damage_radius", "slam_radius"}) do
		local v = Ability.GetLevelSpecialValueFor(ability, key, level)
		if v and v > 0 then return v end
	end
	return 0
end

local NO_TARGET = 4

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
					local r = THINKERS[mn]
					if r then
						hazards[#hazards + 1] = {x = p.x, y = p.y, r = r}
					elseif not reported[mn] and mn ~= "" then
						reported[mn] = true
						-- everything that helps register it later: its spell's radius, how long it lasts, who made it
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
						info.x, info.y = math.floor(p.x), math.floor(p.y)
						if T.on_unknown then T.on_unknown(mn, info) end
					end
				end
			else
				-- winding up a no-target spell: its radius around the caster is about to get hit
				for i = 0, 8 do
					local ab = NPC.GetAbilityByIndex(npc, i)
					if ab and Ability.IsInAbilityPhase(ab) then
						local flags = Ability.GetBehavior(ab, false) or 0
						if flags % (NO_TARGET * 2) >= NO_TARGET then
							local r = special_radius(ab)
							if r >= T.CFG.cast_hazard_min_r then hazards[#hazards + 1] = {x = p.x, y = p.y, r = r} end
						end
						break
					end
				end
			end
		end
	end
end

-- 1 inside a known hazard zone, 0 outside (the scale shared.danger_at callers expect)
function T.hazard_at(x, y)
	if hazards_gen ~= __world.gen then rebuild_hazards() end
	for _, h in ipairs(hazards) do
		if dist(x, y, h.x, h.y) <= h.r + T.CFG.hazard_margin then return 1 end
	end
	return 0
end

-- register a thinker modifier as a hazard of radius r (from the names T.on_unknown reported)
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
