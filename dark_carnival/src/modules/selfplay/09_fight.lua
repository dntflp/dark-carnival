--#region Fight
local function allowed_item(name, spec)
	spec = spec or fight.ITEMS[name]
	return spec ~= nil and not spec.dodge
end

local fight_step, sustain

-- the threat model fills shared.danger_at (nothing else in this script does) and reports enemy
-- thinkers it doesn't know yet, so they can be registered as hazards
threat.install()
threat.on_unknown = function(modifier_name, info)
	log("threat: unknown enemy thinker", modifier_name)
	local ev = {modifier = modifier_name, enc = run.encounter}
	for k, v in pairs(info or {}) do ev[k] = v end
	RUNLOG.event("thinker", ev)
end
-- a cast order that never went off (cooldown didn't start): the target or the spell sits out a while
fight.on_cast_fail = function(name, kind, target)
	RUNLOG.event("cast_fail", {spell = name, kind = kind, target = target, enc = run.encounter})
end
-- every ultimate / long-cooldown AoE that goes out, with how many it caught
fight.on_cast = function(name, kind, hits)
	RUNLOG.event("cast", {spell = name, kind = kind, hits = hits, enc = run.encounter})
end
fight.STACK.hold_max = TUNE.stack.cast_hold_max

-- How much the hero can stand in at once (in enemy weight: creep 1, boss 3, hero 4). Grows with
-- level, shrinks as health drops: ~3 creeps for a fresh level 1 hero, 15+ for a geared one.
local function engage_limit(hero, hp)
	local level = NPC.GetCurrentLevel(hero)
	local limit = 2.5 + level * 0.5 + Entity.GetMaxHealth(hero) / 800
	if fight.brawl then limit = limit * 1.95 end
	if DC_COMBAT.careful() then limit = limit * 0.78 end
	return limit * (0.4 + 0.6 * hp)
end

local function crowd_weight(hero, units, radius)
	local pos = Entity.GetAbsOrigin(hero)
	local total = 0
	for _, u in ipairs(units) do
		if fight.dist(pos.x, pos.y, u.x, u.y) < radius then total = total + u.weight end
	end
	return total
end

--#region Combat movement
-- One loop for every fight. Spells and items first, right-clicks on the hero's own attack clock,
-- and between shots a step to the best spot nearby. No separate retreat or kite mode; low health
-- only widens the berth (the mode has no fountain).

local RING = {}
for i = 0, 11 do RING[#RING + 1] = math.rad(i * 30) end

local function hp_frac(npc)
	return Entity.GetHealth(npc) / math.max(1, Entity.GetMaxHealth(npc))
end

-- Mobs whose spell outreaches their attack and hits far harder: the reach to keep out of.
local CASTER_REACH = {
	npc_dota_dark_carnival_stun_frog = 650, -- Tendrils of the Deep: 600 line, 333% damage, root
}

-- casters with no attack of their own, counted as ranged so they get killed first
local SHOOTERS = {
	npc_dota_dark_carnival_bubble_frog = true,
}

-- reach and threat per enemy; threat follows attack damage, ~30 damage is 1
local function size_up(units, hero)
	local hmax = (hero and Entity.GetMaxHealth(hero)) or 700
	local hlvl = (hero and NPC.GetCurrentLevel(hero)) or 1
	-- Scale enemy damage relative to hero EHP (Lv1 600 HP -> 30, Lv10 1400 HP -> ~82, Lv25 3845 HP -> ~320)
	-- so normal late-game mobs no longer read as threat=12..37 against a 3.8k HP tanky hero.
	local dmg_div = math.max(30, (hmax / 24) * (1 + math.min(hlvl, 30) * 0.04))
	local hero_hit = 55
	if hero then
		hero_hit = math.max(45, ((NPC.GetMinDamage(hero) or 0) + (NPC.GetBonusDamage(hero) or 0)))
	end
	for _, u in ipairs(units) do
		local dmg = (NPC.GetMinDamage(u.npc) or 0) + (NPC.GetBonusDamage(u.npc) or 0)
		local base_w = u.hero and 4 or u.big and 2.8 or 1
		-- Hurt hero: heavy melee bodies land much harder relative to what we can take — count them extra so
		-- the allowance/evade logic disengages instead of standing and trading (user report).
		local hfrac_big = hero and Entity.GetMaxHealth(hero) and (Entity.GetHealth(hero) / math.max(1, Entity.GetMaxHealth(hero))) or 1
		local big_push = (u.big and hmax < 1500) and 1.8 or ((u.big and hfrac_big < 0.35) and 1.5 or 1.0)
		local w = math.max(base_w, math.min(u.big and 9.0 or 5.5, dmg / dmg_div)) * big_push
		local uhp = Entity.GetHealth(u.npc) or 0
		local htk = (uhp > 0) and (uhp / hero_hit) or 1
		u.hits_to_kill = htk
		if not u.hero and not u.big then
			if htk <= 2.2 then w = w * 0.55
			elseif htk <= 4.2 then w = w * 0.76 end
		end
		-- Buffy AND hitting hard (e.g. DC elite/siege mobs): real pressure, so the allowance/evade
		-- math disengages instead of trading into a wall (user report: strong creeps not detected).
		if not u.hero and htk >= 8 and dmg >= dmg_div * 1.1 then w = w * 1.6 end
		local name = NPC.GetUnitName(u.npc)
		local ranged = NPC.IsRanged(u.npc) or SHOOTERS[name] == true
		-- a ranged mob can't be outrun, only kept at a distance; its reach counts a bit less
		if ranged then w = w * 0.6 end
		u.reach = (NPC.GetAttackRange(u.npc) or 100) + (u.hull or 24) + (ranged and 0 or 60)
		local cast = CASTER_REACH[name]
		if cast then
			u.reach = math.max(u.reach, cast)
			w = math.max(w, 2.5)
		end
		u.threat, u.ranged, u.caster = w, ranged, cast ~= nil
	end
end

-- Mini-dodger for Puppet King (Cogliacci) moving safe circle (spotlight) + spotlight hooks,
-- plus enemy reachability / stuck-target filtering (stops chasing unreachable grandstand units).
local spot = {
	boss = nil, boss_next = 0, radius = 230,
	lights = {}, tracks = {}, particles = {}, hooks = {},
	active = false, aim = nil, best = nil, logged_far = 0, last_phase = 0,
}

function spot.reset()
	spot.boss, spot.boss_next, spot.radius = nil, 0, 230
	spot.lights, spot.tracks, spot.particles, spot.hooks = {}, {}, {}, {}
	spot.active, spot.aim, spot.best, spot.logged_far, spot.last_phase = false, nil, nil, 0, 0
end

function spot.is_boss_unit(name, npc)
	if name and name ~= "" then
		local ln = name:lower()
		if ln:find("dagger", 1, true) or ln:find("bounce_ball", 1, true) or ln:find("thinker", 1, true)
			or ln:find("crate", 1, true) or ln:find("vase", 1, true) or ln:find("chest", 1, true)
			or ln:find("crowd", 1, true) or ln:find("minion", 1, true) then
			return false
		end
		if ln == "npc_dota_boss_cogliacci" or ln == "npc_dota_practice_cogliacci"
			or ln:find("cogliacci", 1, true)
			or ln:find("_automaton$")
			or ln:find("^npc_dota_boss_")
			or ln:find("dark_carnival_boss", 1, true)
			or ln:find("puppet_king", 1, true)
			or ln:find("showstopper", 1, true) then
			return true
		end
	end
	if npc and Entity.IsEntity(npc) and not NPC.IsHero(npc) then
		if NPC.IsBoss and NPC.IsBoss(npc) then return true end
	end
	return false
end

-- Map-wide boss finder (no small radius cap; also tracks temporarily invulnerable bosses on the same stage plane
-- so the bot never stands AFK in "reposition" when a boss jumps or spawns across a wide arena!)
function spot.find_any_boss(hero, pos)
	if not hero then return nil, nil, false end
	local my_team = Entity.GetTeamNum(hero)
	local inv_s = Enum.ModifierState and Enum.ModifierState.MODIFIER_STATE_INVULNERABLE or 8
	local best, best_pos, best_inv, best_d = nil, nil, false, math.huge
	for _, npc in ipairs(__world.npcs()) do
		if npc ~= hero and Entity.IsAlive(npc) and not Entity.IsDormant(npc)
			and not NPC.IsHero(npc) and Entity.GetTeamNum(npc) ~= my_team then
			local un = NPC.GetUnitName(npc) or ""
			local is_b = spot.is_boss_unit(un, npc)
			if not is_b and (wants("DefeatBoss") or run.had_boss_obj) then
				local mh = Entity.GetMaxHealth(npc) or 0
				if mh >= 18000 and un ~= "npc_dota_thinker" and not un:find("rescue_prison", 1, true) then
					is_b = true
				end
			end
			if is_b then
				local o = Entity.GetAbsOrigin(npc)
				if o and math.abs((o.z or pos.z) - pos.z) <= 520 then
					local d = (o - pos):Length2D()
					if d <= 16000 and d < best_d then
						best, best_pos, best_d = npc, o, d
						best_inv = NPC.HasState(npc, inv_s) or (NPC.IsVisible and not NPC.IsVisible(npc))
					end
				end
			end
		end
	end
	if best_pos then
		run.last_boss_pos = Vector(best_pos.x, best_pos.y, best_pos.z)
		run.last_boss_seen = now()
	end
	return best, best_pos, best_inv
end

function spot.on_particle_create(data)
	if not data or not data.fullName then return end
	local fn = data.fullName:lower()
	if fn:find("cogliacci_spotlight_hook", 1, true) then
		spot.particles[data.index] = {kind = "hook", created = now()}
	elseif fn:find("cogliacci_spotlight_lightshaft", 1, true)
		or (fn:find("cogliacci_spotlight", 1, true)
			and not fn:find("hook", 1, true) and not fn:find("damage", 1, true)
			and not fn:find("hit", 1, true) and not fn:find("burn", 1, true)
			and not fn:find("impact", 1, true) and not fn:find("death", 1, true)
			and not fn:find("spark", 1, true) and not fn:find("dust", 1, true)
			and not fn:find("debuff", 1, true) and not fn:find("chain", 1, true)) then
		spot.particles[data.index] = {kind = "light", created = now(), seen = now()}
	end
end

function spot.on_particle_update(data)
	local p = data and spot.particles[data.index]
	if not p or not data.position then return end
	local cp, pos = data.controlPoint, data.position
	if p.kind == "light" then
		if cp == 0 then
			p.pos = Vector(pos.x, pos.y, pos.z)
			p.seen = now()
		elseif cp == 1 and pos.x and pos.x >= 90 and pos.x <= 650 then
			p.radius = pos.x
		end
	elseif p.kind == "hook" then
		if cp == 0 then
			p.from = Vector(pos.x, pos.y, pos.z)
		elseif cp == 1 then
			p.aim = Vector(pos.x, pos.y, pos.z)
		elseif cp == 2 then
			p.speed, p.range, p.radius = pos.x, pos.y, pos.z
		end
		if not p.added and p.from and p.aim and p.speed and p.speed > 0 then
			local dx, dy = p.aim.x - p.from.x, p.aim.y - p.from.y
			local d = math.sqrt(dx * dx + dy * dy)
			local reach = math.min(d, (p.range and p.range > 0) and p.range or d)
			if d > 1 and reach > 1 then
				p.added = true
				local ux, uy = dx / d, dy / d
				local t0 = p.created or now()
				spot.hooks[data.index] = {
					fx = p.from.x, fy = p.from.y,
					ux = ux, uy = uy, reach = reach,
					half = math.max(90, p.radius or 145),
					speed = p.speed, t0 = t0,
					ends = t0 + reach / p.speed + 0.35,
				}
			end
		end
	end
end

function spot.on_particle_destroy(data)
	if not data or data.index == nil then return end
	spot.particles[data.index] = nil
	spot.hooks[data.index] = nil
end

function spot.is_spotlight_thinker(npc)
	if NPC.HasModifier(npc, "modifier_dark_carnival_cogliacci_spotlight_thinker") then return true end
	for _, m in ipairs(NPC.GetModifiers(npc) or {}) do
		local mn = (Modifier.GetName(m) or ""):lower()
		if mn:find("spotlight_thinker", 1, true) or mn:find("safe_zone_thinker", 1, true) or mn:find("safe_circle_thinker", 1, true)
			or (mn:find("cogliacci", 1, true) and mn:find("spotlight", 1, true)
				and not mn:find("hook", 1, true) and not mn:find("damage", 1, true)
				and not mn:find("burn", 1, true) and not mn:find("debuff", 1, true)) then
			return true
		end
	end
	return false
end

function spot.hook_dist(h, x, y, t)
	local rx, ry = x - h.fx, y - h.fy
	local along = rx * h.ux + ry * h.uy
	local head = (t - h.t0) * h.speed
	if along < head - 180 or along > h.reach + 80 then return math.huge, 0 end
	local side = rx * -h.uy + ry * h.ux
	return math.abs(side), side
end

function spot.in_hook(pos, t, pad)
	local margin = pad or 32
	for _, h in pairs(spot.hooks) do
		if t <= h.ends then
			local ad, side = spot.hook_dist(h, pos.x, pos.y, t)
			if ad <= h.half + margin then return h, side end
		end
	end
	return nil, 0
end

function spot.update_track(key, pos, t)
	local tr = spot.tracks[key]
	if tr and t > tr.t and t - tr.t < 0.8 then
		local dt = t - tr.t
		local vx, vy = (pos.x - tr.x) / dt, (pos.y - tr.y) / dt
		local spd = math.sqrt(vx * vx + vy * vy)
		if spd <= 900 then
			tr.vx = tr.vx * 0.45 + vx * 0.55
			tr.vy = tr.vy * 0.45 + vy * 0.55
		else
			tr.vx, tr.vy = 0, 0
		end
		tr.x, tr.y, tr.z, tr.t = pos.x, pos.y, pos.z, t
	else
		tr = {x = pos.x, y = pos.y, z = pos.z, vx = 0, vy = 0, t = t}
		spot.tracks[key] = tr
	end
	return tr.vx, tr.vy
end

function spot.scan(hero, t)
	for k, h in pairs(spot.hooks) do
		if t > h.ends then spot.hooks[k] = nil end
	end
	for k, p in pairs(spot.particles) do
		if p.kind == "light" and t - (p.seen or p.created or t) > 6.0 then
			spot.particles[k] = nil
		elseif p.kind == "hook" and t - (p.created or t) > 4.0 then
			spot.particles[k] = nil
		end
	end

	if not (ui.spotlight and ui.spotlight:Get()) then
		spot.lights, spot.active, spot.best, spot.aim = {}, false, nil, nil
		return
	end

	-- Keep lightweight boss handle to read exact spotlight radius
	local boss = spot.boss
	if not (boss and Entity.IsEntity(boss) and Entity.IsAlive(boss)) then
		spot.boss = nil
		if t >= spot.boss_next then
			spot.boss_next = t + 0.8
			for _, npc in ipairs(__world.npcs()) do
				if Entity.IsAlive(npc) and not Entity.IsDormant(npc) and not Entity.IsSameTeam(hero, npc)
					and spot.is_boss_unit(NPC.GetUnitName(npc), npc) then
					spot.boss = npc
					local ab = NPC.GetAbility(npc, "dark_carnival_cogliacci_spotlight")
					local rv = ab and Ability.GetLevelSpecialValueFor(ab, "radius") or 0
					if rv and rv >= 100 and rv <= 700 then spot.radius = rv end
					break
				end
			end
		end
	end

	local lights, live_keys = {}, {}
	local want_scan = spot.boss ~= nil or wants("DefeatBoss") or next(spot.particles) ~= nil or spot.active
	if want_scan then
		local hpos_sp = Entity.GetAbsOrigin(hero)
		for _, npc in ipairs(__world.npcs()) do
			if not Entity.IsDormant(npc) and NPC.GetUnitName(npc) == "npc_dota_thinker" and spot.is_spotlight_thinker(npc) then
				local p = Entity.GetAbsOrigin(npc)
				if p and (p - hpos_sp):Length2D() < 4500 then
					local key = "e:" .. tostring(Entity.GetIndex(npc))
					local vx, vy = spot.update_track(key, p, t)
					live_keys[key] = true
					lights[#lights + 1] = {x = p.x, y = p.y, z = p.z, vx = vx, vy = vy, r = spot.radius}
				end
			end
		end
	end
	-- Particle fallback catches far spotlights even before/if the thinker is dormant across a huge arena
	if #lights == 0 then
		for idx, p in pairs(spot.particles) do
			if p.kind == "light" and p.pos then
				local key = "p:" .. tostring(idx)
				local vx, vy = spot.update_track(key, p.pos, t)
				live_keys[key] = true
				lights[#lights + 1] = {x = p.pos.x, y = p.pos.y, z = p.pos.z, vx = vx, vy = vy, r = p.radius or spot.radius}
			end
		end
	end
	for k in pairs(spot.tracks) do
		if not live_keys[k] then spot.tracks[k] = nil end
	end

	spot.lights = lights
	if #lights == 0 then
		spot.active, spot.best, spot.aim = false, nil, nil
		return
	end
	if not spot.active then spot.last_phase = t end
	spot.active = true

	local pos = Entity.GetAbsOrigin(hero)
	local best, best_score
	for _, l in ipairs(lights) do
		local d = fight.dist(pos.x, pos.y, l.x, l.y)
		local sc = d
		if spot.in_hook(l, t, 10) then sc = sc + 160 end
		if not best or sc < best_score then best, best_score = l, sc end
	end
	spot.best = best
end

function spot.safe_point_in(l, pref_x, pref_y, z, t)
	local max_r = math.max(25, l.r - 40)
	local dx, dy = pref_x - l.x, pref_y - l.y
	local dl = math.sqrt(dx * dx + dy * dy)
	if dl > max_r and dl > 1 then
		pref_x, pref_y = l.x + dx / dl * max_r, l.y + dy / dl * max_r
	end
	local cand = Vector(pref_x, pref_y, z)
	if GridNav.IsTraversable(cand) and not spot.in_hook(cand, t, 28) then return cand end
	-- Pick the best walkable point inside the circle clear of any active spotlight hook
	local best_p, best_s
	local rings = {0, max_r * 0.48, max_r * 0.85}
	for _, rr in ipairs(rings) do
		local cnt = rr == 0 and 1 or 8
		for i = 0, cnt - 1 do
			local a = i * (math.pi * 2 / cnt)
			local px, py = l.x + math.cos(a) * rr, l.y + math.sin(a) * rr
			local v = Vector(px, py, z)
			if GridNav.IsTraversable(v) then
				local h = spot.in_hook(v, t, 26)
				local sc = (h and 2000 or 0) + fight.dist(px, py, pref_x, pref_y)
				if not best_p or sc < best_s then best_p, best_s = v, sc end
			end
		end
	end
	return best_p or Vector(l.x, l.y, z)
end

function spot.outside_penalty(x, y)
	if not (spot.active and #spot.lights > 0) then return 0 end
	local best_over = math.huge
	for _, l in ipairs(spot.lights) do
		local safe_r = math.max(35, l.r - 42)
		local over = fight.dist(x, y, l.x, l.y) - safe_r
		if over <= 0 then return 0 end
		if over < best_over then best_over = over end
	end
	return 65 + best_over / 20
end

function spot.point_inside(x, y, pad)
	if not (spot.active and #spot.lights > 0) then return true end
	local p = pad or 42
	for _, l in ipairs(spot.lights) do
		if fight.dist(x, y, l.x, l.y) <= math.max(35, l.r - p) then return true end
	end
	return false
end

function spot.draw(hero)
	if not (spot.active and #spot.lights > 0 and hero and Entity.IsAlive(hero)) then return end
	local col = Color(90, 225, 255, 220)
	local steps = 36
	for _, l in ipairs(spot.lights) do
		local pts = {}
		local z = l.z or Entity.GetAbsOrigin(hero).z or 128
		for i = 0, steps do
			local a = i * (math.pi * 2 / steps)
			local s, vis = Render.WorldToScreen(Vector(l.x + math.cos(a) * l.r, l.y + math.sin(a) * l.r, z))
			if vis and s then
				pts[#pts + 1] = s
			elseif #pts > 1 then
				Render.PolyLine(pts, col, 2.5)
				pts = {}
			end
		end
		if #pts > 1 then Render.PolyLine(pts, col, 2.5) end
	end
	if spot.aim then
		local p = Entity.GetAbsOrigin(hero)
		if (spot.aim - p):Length2D() > 60 then
			local sa, va = Render.WorldToScreen(p)
			local sb, vb = Render.WorldToScreen(spot.aim)
			if va and vb and sa and sb then Render.Line(sa, sb, Color(90, 225, 255, 165), 2) end
		end
	end
end

function spot.is_bad_target(npc, t)
	local bt = run.bad_targets
	return bt ~= nil and bt[npc] ~= nil and t < bt[npc]
end

function spot.mark_bad_target(npc, t, dur)
	run.bad_targets = run.bad_targets or {}
	run.bad_targets[npc] = t + (dur or 8)
end

-- Rejects decorative / grandstand enemies behind arena fences (e.g. Puppet King crowd puppets).
-- Boss units (`u.big`) get wider Z and ring margins so raised-stage / edge-hugging bosses never freeze our AI.
function spot.is_reachable(pos, u)
	local uz = u.z or pos.z
	local max_dz = u.big and 290 or 155
	if math.abs(uz - pos.z) > max_dz then return false end
	if GridNav.IsTraversable(Vector(u.x, u.y, pos.z)) then return true end
	local rr = u.big and math.min(420, (u.hull or 24) + 210) or math.min(220, (u.hull or 24) + 115)
	local steps = u.big and 12 or 8
	for k = 0, steps - 1 do
		local a = k * (math.pi * 2 / steps)
		if GridNav.IsTraversable(Vector(u.x + math.cos(a) * rr, u.y + math.sin(a) * rr, pos.z)) then
			return true
		end
	end
	if u.big and rr > 180 then
		local r2 = rr * 0.55
		for k = 0, 7 do
			local a = k * math.pi / 4
			if GridNav.IsTraversable(Vector(u.x + math.cos(a) * r2, u.y + math.sin(a) * r2, pos.z)) then
				return true
			end
		end
	end
	return false
end

function spot.filter_reachable(pos, units, t)
	local good = {}
	for _, u in ipairs(units) do
		local is_real_boss = u.big and spot.is_boss_unit(u.name, u.npc)
		if not spot.is_bad_target(u.npc, t) and (is_real_boss or spot.is_reachable(pos, u)) then
			good[#good + 1] = u
		end
	end
	if #good > 0 then return good, true end
	-- Second pass: ignore temporary bad_targets, still prefer navigable ground or real boss
	for _, u in ipairs(units) do
		local is_real_boss = u.big and spot.is_boss_unit(u.name, u.npc)
		if is_real_boss or spot.is_reachable(pos, u) then good[#good + 1] = u end
	end
	return #good > 0 and good or units, #good > 0
end

-- Snap any target point to the nearest traversable tile within a short radial search
function spot.snap_walkable(pt, max_r)
	if not pt then return nil end
	if GridNav.IsTraversable(pt) then return pt end
	for r = 64, (max_r or 384), 64 do
		for k = 0, 11 do
			local a = k * (math.pi / 6)
			local c = Vector(pt.x + math.cos(a) * r, pt.y + math.sin(a) * r, pt.z)
			if GridNav.IsTraversable(c) then return c end
		end
	end
	return nil
end

-- Compute true interior center of a boss arena (used both right after entering a boss room to trigger
-- boss spawn early, AND during invulnerable jump/curtain phases). Never sticks AFK at the entrance door!
function spot.arena_center(hero, pos)
	local start_p = run.stage_start_pos
	-- 1) If we recently saw a live boss in this arena, prefer its arena location
	if run.last_boss_pos and (now() - (run.last_boss_seen or 0)) < 18
		and (run.last_boss_pos - pos):Length2D() < 5500 then
		local snapped = spot.snap_walkable(run.last_boss_pos, 320)
		if snapped then return snapped end
	end
	-- 2) If teammates already walked deep inside the arena (>320u from entrance), join their center
	local sx, sy, n = 0, 0, 0
	for _, u in ipairs(__world.npcs()) do
		if u ~= hero and Entity.IsAlive(u) and NPC.IsHero(u) and not NPC.IsIllusion(u) and Entity.IsSameTeam(hero, u) then
			local p = Entity.GetAbsOrigin(u)
			local deep = (not start_p) or (p - start_p):Length2D() > 320
			if deep and (p - pos):Length2D() < 4800 and GridNav.IsTraversable(p) then
				sx, sy, n = sx + p.x, sy + p.y, n + 1
			end
		end
	end
	if n > 0 then
		local v = spot.snap_walkable(Vector(sx / n, sy / n, pos.z), 256)
		if v then return v end
	end
	-- 3) Active server direction hint away from entrance
	if run.hints then
		for _, h in pairs(run.hints) do
			if h.pos and (math.abs(h.pos.x) > 1 or math.abs(h.pos.y) > 1) then
				local d_start = start_p and (h.pos - start_p):Length2D() or 999
				if d_start > 280 and (h.pos - pos):Length2D() < 5500 then
					local v = spot.snap_walkable(h.pos, 320)
					if v then return v end
				end
			end
		end
	end
	-- 4) Cached computed arena center for this room
	if run.boss_center_pt and (run.boss_center_pt - pos):Length2D() < 5000 then
		return run.boss_center_pt
	end
	-- 5) Midpoint between room entrance and room exit (in Dark Carnival boss rooms entrance & exit sit opposite!)
	local ex = exit_spot and exit_spot(hero) or nil
	if start_p and ex then
		local span = (ex - start_p):Length2D()
		if span >= 550 and span <= 6500 then
			local mid = Vector((start_p.x + ex.x) * 0.5, (start_p.y + ex.y) * 0.5, pos.z)
			local snapped = spot.snap_walkable(mid, 384)
			if snapped then
				run.boss_center_pt = snapped
				return snapped
			end
		end
	end
	-- 6) 16-ray open-interior projection away from previous backstage room to reach true arena center
	local origin_p = start_p or pos
	local prev_p = run.prev_room_pos
	local best_pt, best_sc = nil, 0
	for k = 0, 15 do
		local a = k * (math.pi / 8)
		local ux, uy = math.cos(a), math.sin(a)
		local clear_d = 0
		for dist_s = 120, 2200, 100 do
			local tp = Vector(origin_p.x + ux * dist_s, origin_p.y + uy * dist_s, pos.z)
			if GridNav.IsTraversable(tp) then
				clear_d = dist_s
			else
				break
			end
		end
		if clear_d >= 420 then
			local sc = clear_d
			if prev_p then
				local px, py = origin_p.x - prev_p.x, origin_p.y - prev_p.y
				local pl = math.sqrt(px * px + py * py)
				if pl > 50 then
					local dot = (ux * px + uy * py) / pl
					sc = sc + dot * 420
				end
			end
			if sc > best_sc then
				best_sc = sc
				local target_d = math.max(420, math.min(1050, clear_d * 0.55))
				best_pt = Vector(origin_p.x + ux * target_d, origin_p.y + uy * target_d, pos.z)
			end
		end
	end
	if best_pt then
		local snapped = spot.snap_walkable(best_pt, 256)
		if snapped then
			run.boss_center_pt = snapped
			return snapped
		end
	end
	if run.safe and (run.safe - pos):Length2D() < 3200 and GridNav.IsTraversable(run.safe) then
		return run.safe
	end
	return nil
end

local function spot_cost(x, y, units, margin, focus, range, want)
	-- telegraphed spells the Dodger is tracking: never pick a spot inside one
	local c = (shared.danger_at and shared.danger_at(x, y) * 6 or 0) + spot.outside_penalty(x, y)
	local stand = run and run.standoff
	local ahead = TUNE.kite_ahead
	for _, u in ipairs(units) do
		-- where the enemy will be by the time we get there (threat model's best guess of its motion)
		local d = fight.dist(x, y, u.x + (u.vx or 0) * ahead, u.y + (u.vy or 0) * ahead)
		local depth = u.reach + margin - d
		if depth > 0 then c = c + u.threat * depth / 100 end
		-- a mild push away from crowds in general, so the hero drifts toward open ground
		if d < 900 then c = c + u.threat * 0.08 * (900 - d) / 900 end
		-- ranged heroes: deep stand-off bonus vs melee while still able to hit from afar (bug #5)
		if stand and not u.ranged and d > u.reach + margin + 140 then
			local extra = math.min((d - u.reach - margin - 140) / 420, 1.6)
			c = c - u.threat * 0.05 * extra
		end
	end
	if focus then
		local gap = fight.dist(x, y, focus.x, focus.y) - range
		if gap > 0 then c = c + want * gap / 150 end
	end
	return c
end

-- Ground known to be open: every cell a mob or the hero has stood on. The nav grid doesn't see
-- arena walls, so ground nobody has walked yet may be one.
local CELL = 128
local function cell_key(x, y) return math.floor(x / CELL) * 65536 + math.floor(y / CELL) end
local function known_ground(x, y)
	local g = run.ground
	return g ~= nil and g[cell_key(x, y)] == true
end
local function mark_ground(hero)
	local g = run.ground
	if not g then g = {} run.ground = g end
	local p = Entity.GetAbsOrigin(hero)
	g[cell_key(p.x, p.y)] = true
	for _, u in ipairs(fight.enemies(hero, p, 2000)) do g[cell_key(u.x, u.y)] = true end
end

-- Walls learned by walking into them (fences and props the nav grid doesn't have), within 70.
local function learned_wall(x, y)
	local walls = run.walls
	if not walls then return false end
	local t = now()
	for _, w in ipairs(walls) do
		local dx, dy = w.x - x, w.y - y
		if dx * dx + dy * dy < 4900 and t < w.until_t then return true end
	end
	return false
end

local function blocked(x, y, z)
	return not GridNav.IsTraversable(Vector(x, y, z)) or learned_wall(x, y)
end

-- how bad it is to keep going one way: enemies further down that line and walls in it
local function lane_cost(hx, hy, z, angle, units, pushing)
	local dx, dy = math.cos(angle), math.sin(angle)
	local c = 0
	-- first wall down the lane: close ahead is a dead end, far off only a bit worse
	for d = 64, 900, 64 do
		if blocked(hx + dx * d, hy + dy * d, z) then
			c = c + (d < 300 and 8 or d < 550 and 4 or 2)
			break
		end
	end
	for i, d in ipairs({250, 500}) do
		if not known_ground(hx + dx * d, hy + dy * d) then
			c = c + (pushing and (i == 1 and 0.25 or 0.15) or (i == 1 and 2 or 1))
		end
	end
	local ax, ay = hx + dx * 500, hy + dy * 500
	local bx, by = hx + dx * 900, hy + dy * 900
	for _, u in ipairs(units) do
		if fight.dist(ax, ay, u.x, u.y) < 350 then c = c + u.threat end
		if fight.dist(bx, by, u.x, u.y) < 400 then c = c + u.threat * 0.5 end
	end
	return c
end

-- how cornered a spot is: walls around it at two distances
local OPEN_DIRS = {}
for i = 0, 7 do OPEN_DIRS[#OPEN_DIRS + 1] = {math.cos(i * math.pi / 4), math.sin(i * math.pi / 4)} end
local function closed_cost(x, y, z, pushing)
	local c = 0
	local u_near = pushing and 0.05 or 0.3
	local u_far = pushing and 0.02 or 0.1
	for _, d in ipairs(OPEN_DIRS) do
		local ax, ay, bx, by = x + d[1] * 350, y + d[2] * 350, x + d[1] * 700, y + d[2] * 700
		if blocked(ax, ay, z) then c = c + 0.6
		elseif not known_ground(ax, ay) then c = c + u_near
		elseif blocked(bx, by, z) then c = c + 0.25
		elseif not known_ground(bx, by) then c = c + u_far end
	end
	return c
end

-- spots a move ran into without getting anywhere: ledges and thin walls the grid check misses
local function near_wall(x, y, fx, fy)
	local walls = run.walls
	if not walls then return false end
	local t = now()
	local sx, sy = x - fx, y - fy
	local len2 = math.max(1, sx * sx + sy * sy)
	for _, w in ipairs(walls) do
		if t < w.until_t then
			-- distance from the wall point to the segment we'd walk (72u avoids sealing tight corridors)
			local k = math.max(0, math.min(1, ((w.x - fx) * sx + (w.y - fy) * sy) / len2))
			if fight.dist(fx + sx * k, fy + sy * k, w.x, w.y) < 72 then return true end
		end
	end
	return false
end

-- every 40 units along the way: a blocked strip can be a single 64 cell wide
local function walkable(x, y, z, fx, fy)
	local d = fight.dist(fx, fy, x, y)
	local steps = math.max(1, math.ceil(d / 40))
	for i = 1, steps do
		local k = i / steps
		if not GridNav.IsTraversable(Vector(fx + (x - fx) * k, fy + (y - fy) * k, z)) then return false end
	end
	return not near_wall(x, y, fx, fy)
end

-- buffs that turn each attack into area damage (Flak Cannon): worth taking hits to keep swinging
local AOE_ATTACK_BUFFS = {"flak"}
local function attack_buff_up(hero)
	local t = now()
	if run.buff_check and t < run.buff_check.until_t then return run.buff_check.up end
	local up = false
	for _, m in ipairs(NPC.GetModifiers(hero) or {}) do
		local name = Modifier.GetName(m) or ""
		for _, part in ipairs(AOE_ATTACK_BUFFS) do
			if name:find(part, 1, true) then up = true break end
		end
		if up then break end
	end
	run.buff_check = {up = up, until_t = t + 0.25}
	return up
end

-- seconds between attacks and the wind-up before the hit leaves; the engine gives 0 for a
-- moment after respawn, hence the fallbacks
local function attack_interval(hero)
	local v = NPC.GetSecondsPerAttack(hero, false)
	if v > 0.2 then return v end
	local aps = NPC.GetAttacksPerSecond(hero, false)
	if aps > 0 then return 1 / aps end
	return 1.6
end

local function attack_point(hero)
	local v = NPC.GetAttackAnimPoint(hero)
	if v > 0 and v < 1.5 then return v end
	return 0.35
end

local function face_time(hero, target)
	local v = NPC.GetTimeToFace(hero, target)
	if v >= 0 and v < 2 then return v end
	return 0.15
end

-- what to shoot in reach: heroes (FFA), then ranged, then same-lane enemies that die soonest
local function target_in_range(hero, units, hx, hy, range, z)
	local dmg = math.max(1, (NPC.GetMinDamage(hero) or 0) + (NPC.GetBonusDamage(hero) or 0))
	local ranged = NPC.IsRanged(hero)
	local origin = z and Vector(hx, hy, z) or nil
	local best, best_score
	for _, u in ipairs(units) do
		local d = fight.dist(hx, hy, u.x, u.y)
		if d <= range + (u.hull or 24) and u.visible ~= false then
			local los = (not origin) or d <= 185 or clear_line(origin, Vector(u.x, u.y, u.z or z))
			if ranged or los then
				local score = math.min(5, u.hp / dmg) + d / 300
				if u.ranged then score = score - 2 end
				if u.big and wants("DefeatBoss") then score = score - 1.6 end
				if u.hero then score = score - 8 end
				if not los then score = score + 1.8 end
				if run.focus == u.npc then score = score - 0.5 end
				if not best or score < best_score then best, best_score = u, score end
			end
		end
	end
	return best
end

-- directions a move just went nowhere in, avoided for two seconds
local function stuck_cost(hx, hy, x, y)
	local dirs = run.stuck_dirs
	if not dirs then return 0 end
	local a, t, c = math.atan(y - hy, x - hx), now(), 0
	for _, d in ipairs(dirs) do
		if t < d.until_t and math.abs(math.atan(math.sin(a - d.a), math.cos(a - d.a))) < math.rad(45) then c = c + 4 end
	end
	return c
end

-- Best spot to step to, scored on enemy reach, open lanes and distance to `goal`. Also returns
-- the costs of staying and going.
local function best_spot(hx, hy, z, units, margin, goal, pull)
	local pushing = goal ~= nil and (pull or 0) >= 0.8
	local unknown_pen = pushing and 0.08 or 0.6
	local function goal_cost(x, y)
		if not goal then return 0 end
		return pull * fight.dist(x, y, goal.x, goal.y) / 150
	end
	local lanes, lane_sum = {}, 0
	for i, a in ipairs(RING) do
		lanes[i] = lane_cost(hx, hy, z, a, units, pushing)
		lane_sum = lane_sum + lanes[i]
	end
	local LANE = 0.25
	local here = spot_cost(hx, hy, units, margin, nil, 0, 0) + LANE * lane_sum / #RING + goal_cost(hx, hy) + closed_cost(hx, hy, z, pushing)
	local best_x, best_y, best_c = hx, hy, here
	-- best place to go even when staying looks as good: evading can't stand still
	local move_x, move_y, move_c
	-- three rings: the far one finds the gap in a circle that is still closing
	for _, r in ipairs({170, 340, 520}) do
		for i, a in ipairs(RING) do
			local x, y = hx + math.cos(a) * r, hy + math.sin(a) * r
			if walkable(x, y, z, hx, hy) then
				local c = spot_cost(x, y, units, margin, nil, 0, 0) + r / 600 + LANE * lanes[i] + goal_cost(x, y) + stuck_cost(hx, hy, x, y)
					+ closed_cost(x, y, z, pushing) + (known_ground(x, y) and 0 or unknown_pen)
				if c < best_c then best_x, best_y, best_c = x, y, c end
				if not move_c or c < move_c then move_x, move_y, move_c = x, y, c end
			end
		end
	end
	-- the spot we're already heading to keeps a small edge, so the hero doesn't zigzag
	-- (skip hysteresis when strongly pushing a goal if the cached spot pulls backwards!)
	local spot = run.spot
	if spot and now() < spot.until_t and fight.dist(hx, hy, spot.x, spot.y) > 60 and walkable(spot.x, spot.y, z, hx, hy) then
		local pulls_back = goal and (pull or 0) >= 2.2
			and fight.dist(spot.x, spot.y, goal.x, goal.y) > fight.dist(hx, hy, goal.x, goal.y) + 40
		if not pulls_back then
			local a = math.atan(spot.y - hy, spot.x - hx)
			local c = spot_cost(spot.x, spot.y, units, margin, nil, 0, 0) + LANE * lane_cost(hx, hy, z, a, units, pushing) + goal_cost(spot.x, spot.y)
				+ stuck_cost(hx, hy, spot.x, spot.y) + closed_cost(spot.x, spot.y, z, pushing)
			if c <= best_c + 0.25 then best_x, best_y, best_c = spot.x, spot.y, c end
		end
	end
	return best_x, best_y, here, best_c, move_x, move_y
end

-- One-shot entity survey per boss encounter (to identify the saw-spawn hazards and the
-- revival-coffin by name in the debug log). Runs once per boss encounter automatically and
-- repeats every ~5s only while the Debug Log switch is on.
local function boss_dump(hero)
	local t = now()
	local kind = run.encounter or "boss"
	local key = tostring(kind)
	if run.bdump_enc == key and not (ui.debug and ui.debug:Get()) then return end
	if run.bdump_enc == key and t < (run.bdump_next or 0) then return end
	run.bdump_enc = key
	run.bdump_next = t + 5
	local pos = Entity.GetAbsOrigin(hero)
	Log.Write(string.format("[bdump] %s pos=(%.0f,%.0f,%.0f)", tostring(kind), pos.x, pos.y, pos.z or 0))
	local n_ent = 0
	for _, e in ipairs(__world.entities()) do
		if e ~= hero then
			local ok_o, o = pcall(Entity.GetAbsOrigin, e)
			if ok_o and o then
				local d = (o - pos):Length2D()
				if d <= 2600 then
					local cn = "?"
					local ok_cn, cnv = pcall(Entity.GetClassName, e)
					if ok_cn and cnv then cn = cnv end
					local un = ""
					local ok_n, unv = pcall(NPC.GetUnitName, e)
					if ok_n and unv then un = unv end
					local mods = {}
					local ok_ms, ms = pcall(NPC.GetModifiers, e)
					if ok_ms and ms then
						for _, m in ipairs(ms) do
							local ok_mn, mn = pcall(Modifier.GetName, m)
							if ok_mn and mn and mn ~= "" then mods[#mods + 1] = mn end
						end
					end
					Log.Write(string.format("[bdump] %s d=%.0f pos=(%.0f,%.0f) unit=%s mods=%s",
						tostring(cn), d, o.x, o.y, tostring(un), table.concat(mods, ",")))
					n_ent = n_ent + 1
					if n_ent >= 70 then break end
				end
			end
		end
	end
	Log.Write(string.format("[bdump] --- end of %s survey (%d entities) ---", tostring(kind), n_ent))
end

-- `goal`/`pull`: somewhere to work toward while fighting (next waypoint along a corridor or exit).
-- `anchor`: a softer pull (the exit during a survive stage) that keeps the hunt & kiting leaning toward the door.
-- `goal_final`: final destination used for A* `walk_to` fallback when local rings can't pass a tight turn.
-- `exit_rush`: true once backstage gate is OPEN — bias strongly toward entering instead of kiting away forever.
-- Stack & Burst, the moving half (the casting half is fight.STACK in dc_fight): with a big AoE
-- ready and melee creeps chasing us spread out, run a short way from the crowd's middle - toward
-- the calmest ground - so they pile up behind, then stop and let them close in. The cast gate fires
-- the spell into the pack as soon as it is tight enough. One gather at a time, then a cooldown.
local function stack_step(hero, units, hp, exit_rush)
	local G = TUNE.stack
	fight.STACK.enabled = ui.stack:Get()
	local t = now()
	-- the clock went back (new match, scripts reloaded): old timers mean nothing
	if run.gather_next and run.gather_next - t > G.cooldown then run.gather_next = nil end
	if run.gather and run.gather.started > t then run.gather = nil end
	local g = run.gather
	if exit_rush or not ui.stack:Get() or not ui.fight:Get() then
		run.gather = nil
		return false
	end
	-- no ready spell (or it just went out): nothing to gather for
	local ab, radius = fight.stack_spell(hero)
	if not ab then
		if g then
			log("stack: done", string.format("%.1fs", t - g.started))
			RUNLOG.event("stack", {phase = "done", s = t - g.started})
		end
		run.gather = nil
		return false
	end
	if g and t > g.until_t then
		log("stack: gave up, the pack did not form")
		RUNLOG.event("stack", {phase = "gave_up"})
		run.gather, run.gather_next = nil, t + G.cooldown
		return false
	end
	local pos = Entity.GetAbsOrigin(hero)
	local hx, hy = pos.x, pos.y
	-- taking a beating or standing in a telegraph mid-gather: drop it, normal fighting/dodging takes over
	if g and (hp < G.hp_abort or (shared.danger_at and shared.danger_at(hx, hy) > 0)) then
		log("stack: aborted", string.format("hp %.0f%%", hp * 100))
		RUNLOG.event("stack", {phase = "aborted", hp = hp})
		run.gather, run.gather_next = nil, t + G.cooldown
		return false
	end
	if not g then
		if t < (run.gather_next or 0) or hp < G.hp_min then return false end
		local total, melee, cx, cy = 0, 0, 0, 0
		local near = {}
		for _, u in ipairs(units) do
			if u.big or u.hero then return false end
			if fight.dist(hx, hy, u.x, u.y) <= G.scan then
				total, cx, cy = total + 1, cx + u.x, cy + u.y
				if not u.ranged then melee = melee + 1 end
				near[#near + 1] = u
			end
		end
		local need = fight.stack_need(ab)
		if total < math.max(G.min_units, need or 0) or melee < total * G.melee_share then return false end
		if shared.danger_at and shared.danger_at(hx, hy) > 0 then return false end
		-- already tight: the cast gate takes it from here
		local pack = threat.stacks(near, radius, 0, 1)[1]
		if pack and pack.hits >= (need or math.max(fight.STACK.min_hits, math.ceil(total * fight.STACK.share))) then return false end
		cx, cy = cx / total, cy / total
		local away = math.atan(hy - cy, hx - cx)
		local best_x, best_y, best_p
		for _, da in ipairs({0, 0.5, -0.5, 1.0, -1.0}) do
			local a = away + da
			local px, py = hx + math.cos(a) * G.pull_dist, hy + math.sin(a) * G.pull_dist
			if GridNav.IsTraversable(Vector(px, py, pos.z)) and not (shared.danger_at and shared.danger_at(px, py) > 0) then
				local p = threat.pressure(units, px, py, G.pull_time)
				if not best_p or p < best_p then best_x, best_y, best_p = px, py, p end
			end
		end
		if not best_x then return false end
		g = {phase = "pull", since = t, started = t, x = best_x, y = best_y, held = false,
			until_t = t + G.pull_time + G.collapse_time + 0.5}
		run.gather = g
		log("stack: pulling", total, "units for", Ability.GetName(ab))
		RUNLOG.event("stack", {phase = "pull", units = total, spell = Ability.GetName(ab)})
	end
	if g.phase == "pull" then
		if t - g.since < G.pull_time and fight.dist(hx, hy, g.x, g.y) > 60 then
			set_task("gather", S.gather_phase.pull)
			-- quick spells still go out on the run; the big one waits in the cast gate until the pack is ripe
			if fight_step(hero, units, true, true, {kiting = true}) then return true end
			move_to(Vector(g.x, g.y, pos.z), false)
			return true
		end
		g.phase, g.since = "collapse", t
	end
	if t - g.since >= G.collapse_time then
		RUNLOG.event("stack", {phase = "timeout", s = t - g.started})
		run.gather, run.gather_next = nil, t + G.cooldown
		return false
	end
	set_task("gather", S.gather_phase.collapse)
	if fight_step(hero, units, false, true, {}) then return true end
	if not g.held then
		g.held = true
		order(ORDER.DOTA_UNIT_ORDER_HOLD_POSITION)
	end
	return true
end

-- Our own step out of a hazard. Getting out used to be left to Umbrella's Dodger, which only
-- knows Dota's spells, so the hero stood in carnival telegraphs (pies, clown smashes, Cogliacci's
-- wheel) until they landed. Not in minigames that move the hero themselves, and inside Cogliacci's
-- spotlight only to ground that is still in it.
function spot.escape(hero)
	if not ui.fight:Get() or not ui.hazard_dodge:Get() or NPC.IsStunned(hero) then return false end
	local enc = run.encounter or ""
	if run.task == "sideshow" or enc == "bonus_tight_rope" or enc == "bonus_rolling_globe" then return false end
	local pos = Entity.GetAbsOrigin(hero)
	local x, y = threat.escape(fight.enemies(hero, pos, 1200), pos.x, pos.y, function(px, py)
		return walkable(px, py, pos.z, pos.x, pos.y) and (not spot.active or spot.point_inside(px, py, 40))
	end)
	if not x then return false end
	set_task("evade_zone")
	run.swing, run.spot, run.mv = nil, nil, nil
	local dest = Vector(x, y, pos.z)
	local last = run.last_move
	if not (last and last.pos and not last.attack and (last.pos - dest):Length2D() < 60 and NPC.IsRunning(hero)) then
		order(ORDER.DOTA_UNIT_ORDER_MOVE_TO_POSITION, nil, dest, nil, true)
		run.last_move = {pos = dest, attack = false, until_t = now() + 0.5}
	end
	return true
end

-- taking damage fast enough that loot isn't worth stopping for
function spot.under_fire(hero)
	return threat.health_ahead(hero) < Entity.GetHealth(hero) - Entity.GetMaxHealth(hero) * 0.2
end

local function combat_step(hero, units, goal, pull, anchor, goal_final, exit_rush)
	local t = now()
	local pos = Entity.GetAbsOrigin(hero)
	-- One-shot entity survey on boss-looking encounters (saw spawners / coffin detection)
	local enc_b = (run.encounter or ""):lower()
	if (ui.debug and ui.debug:Get()) then
		if enc_b:find("boss", 1, true) or enc_b:find("king", 1, true) or enc_b:find("ringmaster", 1, true)
			or enc_b:find("cogliacci", 1, true) or enc_b:find("puppet", 1, true)
			or wants("DefeatBoss") or (spot.boss ~= nil) then
			boss_dump(hero)
		end
	end
	local hx, hy = pos.x, pos.y
	-- King of Puppets safe circle: the dark outside it drains/kills, so step INTO it the moment it
	-- appears - before swinging, kiting or spells. The built-in Dodger only saves against telegraphs;
	-- crossing the open darkness is on us. (user: walk to the circle as soon as it appears)
	if not exit_rush and spot.active and spot.best and ui.spotlight and ui.spotlight:Get()
		and not spot.point_inside(hx, hy, 40) then
		local dest = spot.safe_point_in(spot.best, hx, hy, pos.z, t)
		if dest and (dest - pos):Length2D() > 55 then
			set_task("spotlight_in")
			run.swing = nil
			run.spot = nil
			local dv = Vector(dest.x, dest.y, pos.z)
			order(ORDER.DOTA_UNIT_ORDER_MOVE_TO_POSITION, nil, dv)
			run.last_move = {pos = dv, attack = false, until_t = t + 1}
			return true
		end
	end
	-- health where the damage coming in is taking it: a pack shredding us at 60% is fought like
	-- the 20% it is about to be (deaths at difficulty 5 went from 90% to 0 in two seconds)
	local hp = threat.health_ahead(hero) / math.max(1, Entity.GetMaxHealth(hero))
	local ranged = NPC.IsRanged(hero)
	local careful = DC_COMBAT.careful() == true
	run.standoff = ranged
	local range = (NPC.GetAttackRange(hero) or 150) + (NPC.GetAttackRangeBonus(hero) or 0) + (NPC.GetHullRadius(hero) or 24)
	size_up(units, hero)
	set_task(exit_rush and "backstage" or (goal and "to_exit" or "fight"))
	-- the Dodger leans its escapes this way, so a hazard on the way doesn't send us back and forth
	local steer_goal = goal or (anchor and (pull or 0) >= 0.75 and anchor) or nil
	if steer_goal then shared.goal = {x = steer_goal.x, y = steer_goal.y, until_t = t + 2} end
	if not goal then run.goal_stuck = nil end

	-- a move that has had time to get somewhere and didn't: remember that way as temporarily shut
	-- (skip while yielding to external/internal dodger so dodge pauses never paint fake walls!)
	if t < (shared.dodge_until or 0) + 0.8 then run.mv = nil end
	local mv = run.mv
	if mv and t - mv.t > 0.65 then
		if fight.dist(hx, hy, mv.x, mv.y) < 45 and not NPC.IsStunned(hero) then
			local cx, cy = hx + math.cos(mv.a) * 90, hy + math.sin(mv.a) * 90
			local bodies = false
			for _, u in ipairs(units) do
				if fight.dist(cx, cy, u.x, u.y) < 160 then bodies = true break end
			end
			local dirs = {}
			for _, d in ipairs(run.stuck_dirs or {}) do
				if t < d.until_t then dirs[#dirs + 1] = d end
			end
			dirs[#dirs + 1] = {a = mv.a, until_t = t + (bodies and 2.5 or 6)}
			run.stuck_dirs = dirs
			local walls = {}
			for _, w in ipairs(run.walls or {}) do
				if t < w.until_t and #walls < 80 then walls[#walls + 1] = w end
			end
			local keep = t + (bodies and 10 or 45)
			walls[#walls + 1] = {x = cx, y = cy, until_t = keep}
			if not bodies then
				-- mark a single 64u cell with 35s TTL so tight corridors don't get sealed across
				learn_wall_cell(cx, cy, 35)
			end
			run.walls = walls
			run.spot = nil
			log("stuck going", string.format("%.0f%s", math.deg(mv.a), bodies and " (bodies)" or " (wall)"))
		end
		run.mv = nil
	end

	local target = target_in_range(hero, units, hx, hy, range, pos.z)
	local nearest = fight.nearest(hx, hy, units)
	local focus = target or nearest
	run.focus = focus and focus.npc
	-- spells and items aim at the same target the right-click goes to
	if focus then run.last_move = run.last_move or {} run.last_move.attack_target = focus.npc end
	sustain(hero)
	-- Assess close pressure before casting so kiting casters fire quick spells on the run without stopping dead in melee
	local close_melee = 0
	for _, u in ipairs(units) do
		if not u.ranged and fight.dist(hx, hy, u.x, u.y) < u.reach + 95 then close_melee = close_melee + u.threat end
	end
	local kiting_now = exit_rush or hp < (careful and 0.66 or 0.55) or close_melee > engage_limit(hero, hp) * (careful and 0.75 or 0.9) or t < (shared.kiting_until or 0)
	local cast_max_cp = exit_rush and 0.22 or ((kiting_now and close_melee >= 2.5 and hp < 0.50) and 0.28 or nil)
	if stack_step(hero, units, hp, exit_rush) then return true end
	if fight_step(hero, units, kiting_now, true, {kiting = kiting_now, max_cp = cast_max_cp}) then return true end

	-- the swing, read from the hero's own attack animations (+ Umbrella's ZHelpers wind-up tracker when present)
	local spa, point = attack_interval(hero), attack_point(hero)
	local anim, swing = run.anim, run.swing
	local swinging = anim and t < anim.t + anim.point + 0.03
	if not swinging and type(ZHelpers) == "table" and type(ZHelpers.get_attack_phase_left_time) == "function" then
		local ok_zh, left = pcall(ZHelpers.get_attack_phase_left_time, hero)
		if ok_zh and type(left) == "number" and left > 0 and left < 1.5 then
			swinging = true
		end
	end
	local pending = swing and swing.in_range and (not anim or anim.t < swing.t) and t < swing.release
	if (swinging or pending) and hp > 0.2 then return true end
	local ready = not anim or t >= anim.t + spa - 0.05

	-- Gauge pack strength: weak 1-4 hit waves, early stages, and linear corridor rooms should be
	-- cleared boldly instead of panicking backwards with swings=0.
	local left = phase_left()
	local limit = engage_limit(hero, hp)
	local hlvl = NPC.GetCurrentLevel(hero) or 1
	local bold = careful and 0.98 or 1.24 -- auto balance
	local has_sustain = (NPC.GetItem(hero, "item_bloodstone", true) ~= nil)
		or (NPC.GetItem(hero, "item_satanic", true) ~= nil)
		or (NPC.GetItem(hero, "item_voodoo_mask", true) ~= nil)
		or (NPC.GetItem(hero, "item_morbid_mask", true) ~= nil)
		or (NPC.GetItem(hero, "item_vladmir", true) ~= nil)
		or (NPC.GetItem(hero, "item_eternal_shroud", true) ~= nil)
		or (NPC.GetItem(hero, "item_crimson_guard", true) ~= nil)
	-- Boss aggression is gated by HP now: below 50% the bot stops "pumping DPS down" and fights like a
	-- normal low-HP hero (kites out, shields, retreats) instead of trading itself into the boss/add pack.
	-- (User report: way too aggressive on bosses at low hp.)
	local boss_tgt = nil
	for _, u in ipairs(units) do if u.big and spot.is_boss_unit(u.name, u.npc) then boss_tgt = u; break end end
	-- Any real boss in the pack == boss fight, no matter what the objective tracker says (Tide/Morph/finale).
	-- HP no longer switches the mode off — below 50% we stop trading DPS ONLY via evade/pinch, never via a silent orbit.
	local boss_fight_mode = (wants("DefeatBoss") or spot.boss ~= nil or boss_tgt ~= nil) and not run.survive_boss and not exit_rush
	local corridor_push = (not boss_fight_mode) and (left == nil) and (goal ~= nil) and hp >= (careful and 0.62 or 0)
	local melee_near, htk_sum, htk_n, close_big, creep_n = 0, 0, 0, 0, 0
	for _, u in ipairs(units) do
		local ud = fight.dist(hx, hy, u.x, u.y)
		if ud < 720 then
			if not u.ranged and ud < 640 then
				melee_near = melee_near + u.threat * (ud > 360 and 0.45 or 1.0)
			end
			if (u.big or u.hero) and ud < 460 then close_big = close_big + 1 end
			if not u.big and not u.hero then
				if ud < 560 then creep_n = creep_n + 1 end
				if u.hits_to_kill then
					htk_sum = htk_sum + math.min(u.hits_to_kill, 20)
					htk_n = htk_n + 1
				end
			end
		end
	end
	local avg_htk = htk_n > 0 and (htk_sum / htk_n) or 9
	-- Creep pack analysis before we decide how bold to be: count bodies and compare their burst
	-- against our budget. A swarm of 1-hit mobs is just as dangerous as fewer beefy ones.
	local round_n = shared.round_num
	local early_stage = (round_n == nil) or (round_n <= 4)
	local pack_over = melee_near > limit * 2.05
		or (creep_n >= 9 and melee_near > limit * 1.35 and hp < 0.85)
	local easy_pack = (not boss_fight_mode) and close_big == 0 and hp >= (careful and 0.64 or 0.56) and not pack_over
		and (avg_htk <= (careful and 3.4 or 4.5) or (hlvl <= 10 and hp >= 0.62) or (corridor_push and hp >= 0.64 and avg_htk <= 6.5)
			-- first stages: walk through weak creep packs instead of orbiting them
			or (early_stage and avg_htk <= 6.0 and creep_n >= 2))

	-- who is about to hit us: melee in reach plus a berth that grows as health drops
	local buffer
	if ranged then
		if easy_pack then
			buffer = 22 + 95 * (1 - hp)
		elseif hp >= 0.72 then
			buffer = 38 + 160 * (1 - hp)
		else
			buffer = 60 + 220 * (1 - hp)
		end
	elseif hp < 0.3 then
		buffer = 140
	end
	if careful and buffer then buffer = buffer + 45 end
	-- melee that can hit us this instant, whatever the buffer
	local adjacent = 0
	for _, u in ipairs(units) do
		if not u.ranged and fight.dist(hx, hy, u.x, u.y) < u.reach + 30 then adjacent = adjacent + u.threat end
	end
	-- melee tanks (Axe, Largo, Timbersaw) stand in the pack once they have the health for it
	local tank = not ranged and Entity.GetMaxHealth(hero) >= 1400
	local runs = not tank or hp < 0.35
	-- a frail melee hero fights at the edge of a pack once hurt, not in the middle
	if not ranged and not tank and hp < 0.52 and not easy_pack and melee_near > limit * 1.8 * bold then
		buffer = math.max(buffer or 0, 85)
	end
	-- running is the last resort: never panic-EVADE at high HP when nothing is actually hugging us!
	local late_crowd = (not boss_fight_mode) and (not easy_pack) and left ~= nil and left < 16
		and hp < (careful and 0.78 or 0.68) and melee_near > limit * (careful and 2.0 or 2.4) * bold
	local overwhelm = melee_near > limit * ((boss_fight_mode and (careful and 5.2 or 6.8)) or (careful and 3.6 or 4.6)) * bold
		and (hp < (careful and 0.78 or 0.72) or adjacent >= limit * 0.85)
	-- low: break off and keep away from everything until healed a bit (or recover_max runs out),
	-- instead of trading hits at 20-30% until the next blow lands
	local D = TUNE.danger
	-- hurt in the last 3 s counts too: icicle bombs, cannons and shocks come from out of melee reach
	if hp < D.low_hp and (melee_near > 0 or adjacent > 0 or threat.burn(3) > 0) then
		run.recover_since = run.recover_since or t
	elseif run.recover_since and (hp_frac(hero) >= D.recover_hp or t - run.recover_since > D.recover_max
		or t < run.recover_since) then
		run.recover_since = nil
	end
	local evade = (runs and (overwhelm or late_crowd or run.recover_since ~= nil)) or run.survive_boss
	if evade then buffer = math.max(buffer or 0, 180 + 150 * (1 - hp)) end
	-- Pinched: several bodies already on top of us at mid/low HP — widen the berth and commit to
	-- breaking out instead of continuing to stand in the pack getting trampled.
	local pinched = (adjacent >= (careful and 1.4 or 1.6) and hp < (careful and 0.58 or 0.52)) or (adjacent >= (careful and 2.1 or 2.3) and hp < (careful and 0.78 or 0.72)) or (close_melee > limit * 1.05 and hp < 0.30)
	if pinched then
		buffer = math.max(buffer or 0, 235 + 165 * (1 - hp))
		shared.kiting_until = t + 0.5
	end
	-- Once the exit gate is OPEN (exit_rush) or almost open, shrink kite buffer so we push through small crowds
	if exit_rush and buffer then
		-- Never shrink the berth at low HP to "push through" the crowd (that got the hero killed at open gates)
		if hp < 0.30 then
			buffer = buffer * 1.15
		else
			buffer = buffer * (hp > 0.45 and 0.48 or 0.68)
		end
	elseif boss_fight_mode and buffer then
		-- Stay glued to the boss: the Dodger handles telegraphed spells; adds are not a reason to orbit.
		buffer = buffer * (careful and 0.78 or 0.55)
	elseif corridor_push and buffer and hp >= 0.58 then
		buffer = buffer * 0.65
	end
	local threatened = 0
	if buffer then
		for _, u in ipairs(units) do
			local d = fight.dist(hx, hy, u.x, u.y)
			local big_pad = (u.big and (boss_fight_mode and hp >= 0.40 and 20 or 80) or 0)
			if not u.ranged and d < u.reach + buffer + big_pad then
				threatened = threatened + u.threat
			elseif ranged and (u.caster or u.threat >= 2) and d < u.reach then
				-- hard hitters with long reach; ranged only, melee can't outrange a caster
				threatened = threatened + u.threat * 0.5
			end
		end
	end
	-- Big Top Brawl FFA + boss arena: hold the pocket and pump damage while healthy — no orbiting
	-- (user: duels "Legion doesn't stand and pump", bosses "Lich just runs around").
	local pump = (fight.brawl and hp >= 0.55)
		or (boss_fight_mode and hp >= (careful and 0.45 or 0.28))
	if pump and target and not evade and not pinched then
		set_task(fight.brawl and "arena" or "boss")
		order(ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET, target.npc)
		run.swing = {target = target.npc, t = t, in_range = true, release = t + 0.12 + face_time(hero, target.npc) + point + 0.05}
		run.last_shot = t
		run.spot, run.mv = nil, nil
		return true
	end
	run.dbg = string.format("n %d tgt %s near %.0f threat %.1f %s pack %d htk %.1f %s", #units,
		target and NPC.GetUnitName(target.npc):gsub("^npc_dota_", "") or "-",
		nearest and fight.dist(hx, hy, nearest.x, nearest.y) or 0, threatened, ready and "R" or "-",
		creep_n, avg_htk, pack_over and "OVER" or (early_stage and "early" or "late"))

	local function move(x, y, label)
		set_task(label)
		run.swing = nil
		-- progress is measured per heading: a new direction starts a new check
		local a = math.atan(y - hy, x - hx)
		local mv = run.mv
		if not (mv and math.abs(math.atan(math.sin(a - mv.a), math.cos(a - mv.a))) < math.rad(40)) then
			run.mv = {x = hx, y = hy, t = t, a = a}
		end
		run.spot = {x = x, y = y, until_t = t + 0.6}
		local dest = Vector(x, y, pos.z)
		local last = run.last_move
		if not (last and last.pos and not last.attack and (last.pos - dest):Length2D() < 60 and NPC.IsRunning(hero)) then
			order(ORDER.DOTA_UNIT_ORDER_MOVE_TO_POSITION, nil, dest)
			run.last_move = {pos = dest, attack = false, until_t = t + 1, attack_target = focus and focus.npc}
		end
		return true
	end

	-- how much in reach we put up with before stepping away
	local allow_mul = easy_pack and (careful and 1.25 or 1.55)
		or (boss_fight_mode and (careful and 2.0 or 3.0))
		or (hp >= (careful and 0.82 or 0.78) and (careful and 1.15 or 1.30))
		or (hp >= 0.45 and (careful and 0.92 or 1.04))
		or (careful and 0.78 or 0.92)
	if has_sustain and hp >= 0.42 then allow_mul = allow_mul + 0.22 end
	local allowance = limit * allow_mul * bold
	-- just revived: the mode brings us back where we fell, in the same crowd, so get out first
	if t - (run.revived or -99) < 3 or evade then allowance = 0 end
	-- boxed in: bodies or walls on most sides, open some space while there still is some
	local blocked = 0
	for _, a in ipairs(RING) do
		local px, py = hx + math.cos(a) * 150, hy + math.sin(a) * 150
		local shut = not GridNav.IsTraversable(Vector(px, py, pos.z))
		if not shut then
			for _, u in ipairs(units) do
				if fight.dist(px, py, u.x, u.y) < 90 + (u.hull or 24) then shut = true break end
			end
		end
		if shut then blocked = blocked + 1 end
	end
	run.dbg = (run.dbg or "") .. string.format(" allow %.1f shut %d%s", allowance, blocked, evade and " EVADE" or "")

	-- Emergency break-off: at low HP with bodies stacking on top of us, stop trading and leave the
	-- pack NOW — towards the objective anchor/exit when we have one, else hard-kite at max buffer.
	-- Reacts far earlier than the normal allowance/echo evade so we don't die like a lamppost.
	if hp < 0.35 and goal and (threatened > allowance * 0.62 or blocked >= 5 or adjacent >= 2.3) then
		local bd = fight.dist(hx, hy, goal.x, goal.y)
		if bd > 140 then
			run.mv = nil
			run.path = nil
			run.spot = nil
			run.nav_stick = nil
			set_task("to_exit")
			move_to(Vector(goal.x, goal.y, pos.z), false)
			shared.kiting_until = t + 0.6
			return true
		end
	end

	local function shoot()
		set_task(goal and "to_exit" or "fight")
		order(ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET, target.npc)
		run.swing = {target = target.npc, t = t, in_range = true, release = t + 0.12 + face_time(hero, target.npc) + point + 0.05}
		run.last_shot = t
		run.spot = nil
		run.mv = nil
		return true
	end

	-- a pack closing in around us: go through the widest gap while there still is one
	local angles, pack = {}, 0
	for _, u in ipairs(units) do
		if not u.ranged and fight.dist(hx, hy, u.x, u.y) < 650 then
			angles[#angles + 1] = math.atan(u.y - hy, u.x - hx)
			pack = pack + u.threat
		end
	end
	if runs and pack > math.max(4, allowance * 2) and #angles >= 3 then
		table.sort(angles)
		local gap, mid = 0, 0
		for i, a in ipairs(angles) do
			local g = (angles[i % #angles + 1] - a) % (2 * math.pi)
			if g > gap then gap, mid = g, a + g / 2 end
		end
		-- less than about 200 degrees free: they're wrapping around
		if gap < math.rad(200) then
			local steer = goal or (anchor and (pull or 0) >= 0.45 and anchor) or nil
			local want = steer and math.atan(steer.y - hy, steer.x - hx)
			local dest_ref = goal_final or goal or anchor
			local d_now = dest_ref and fight.dist(hx, hy, dest_ref.x, dest_ref.y) or 0
			if exit_rush and want and dest_ref then
				-- Gate is OPEN: never break out 180 deg backwards away from the door!
				-- Pick the cleanest forward/flanking angle that still gets us closer to the open exit.
				local best, best_c
				local offs = hp > 0.30 and {0, -0.26, 0.26, -0.54, 0.54, -0.84, 0.84}
					or {0, -0.28, 0.28, -0.58, 0.58, -0.90, 0.90, -1.18, 1.18}
				for _, off in ipairs(offs) do
					local a = want + off
					local x, y = hx + math.cos(a) * 420, hy + math.sin(a) * 420
					local d_new = fight.dist(x, y, dest_ref.x, dest_ref.y)
					if walkable(x, y, pos.z, hx, hy) and (d_new < d_now - 30 or (hp <= 0.30 and d_new <= d_now + 60)) then
						local c = lane_cost(hx, hy, pos.z, a, units, true) + math.abs(off) * 1.9
							+ stuck_cost(hx, hy, x, y) + closed_cost(x, y, pos.z, true)
						if not best_c or c < best_c then best, best_c = {x = x, y = y}, c end
					end
				end
				if best then
					shared.kiting_until = t + 0.35
					run.dbg = run.dbg .. " exit-break"
					return move(best.x, best.y, "backstage")
				end
			else
				local want_w = goal and 1.15 or math.min(2.0, (pull or 0.4) * 0.95)
				local pre_gate_hold = (left ~= nil and left <= 14 and anchor ~= nil and d_now <= 950)
				local best, best_c
				for _, off in ipairs({0, -0.25, 0.25, -0.5, 0.5}) do
					if math.abs(off) < gap / 2 - 0.15 or off == 0 then
						local a = mid + off
						local x, y = hx + math.cos(a) * 450, hy + math.sin(a) * 450
						if walkable(x, y, pos.z, hx, hy) then
							local c = lane_cost(hx, hy, pos.z, a, units) + math.abs(off) + stuck_cost(hx, hy, x, y) + closed_cost(x, y, pos.z)
							if want then c = c + want_w * math.abs(math.atan(math.sin(a - want), math.cos(a - want))) end
							-- Last 14s before gate opens: discourage fleeing far away from the door
							if pre_gate_hold then
								local d_new = fight.dist(x, y, dest_ref.x, dest_ref.y)
								if d_new > 820 then c = c + (d_new - 820) / 140 end
							end
							if not best_c or c < best_c then best, best_c = {x = x, y = y}, c end
						end
					end
				end
				if best then
					shared.kiting_until = t + 0.4
					run.dbg = run.dbg .. string.format(" gap %.0f", math.deg(gap))
					return move(best.x, best.y, "breakout")
				end
			end
		end
	end

	-- shoot every time the attack is up, kite between shots (orb-walk instead of fleeing with swings=0!)
	if not exit_rush then
		if evade then
			if ready and target and adjacent == 0 and threatened <= math.max(1.5, limit * 0.25) then return shoot() end
		elseif ready and target and blocked < 9 and (threatened <= allowance or adjacent <= 2.2
			or easy_pack
			or (hp >= 0.56 and adjacent < limit * 0.65)
			or (hp > 0.3 and attack_buff_up(hero))) then return shoot() end
	end

	-- between shots, step away from more than we can take; boxed in, fight where we stand
	if threatened > allowance then
		-- the dodger lets small spray through while we back off from a pack
		shared.kiting_until = t + 0.4
	end
	if threatened > allowance or (ranged and blocked >= 7 and threatened > 0) then
		local eff_pull = goal and pull or (anchor and pull or 0.04)
		local x, y, here_c, best_c, mx, my = best_spot(hx, hy, pos.z, units, buffer, goal or anchor, eff_pull)
		if here_c - best_c > (evade and 0.25 or (pinched and 0.24 or (easy_pack and 0.85 or 0.45))) then
			-- Never let kite/evade walk backwards AWAY from an open or about-to-open exit (fixes 1474u -> 3350u drift!)
			local retreat_from_exit = false
			-- ...unless low and recovering: then away from the crowd first, the door stays open (beta 11 stood
			-- 3-4 s at 20% among 12 mobs because every step that didn't close on the door was refused)
			local guard_exit = goal ~= nil and run.recover_since == nil
				and (exit_rush or (left ~= nil and left <= 18 and hp >= 0.20) or (corridor_push and easy_pack and hp >= 0.62))
			if guard_exit then
				local dest = goal_final or goal
				local d_now = fight.dist(hx, hy, dest.x, dest.y)
				local d_new = fight.dist(x, y, dest.x, dest.y)
				-- Gate is open: ANY retreat step that does not strictly close on the door is rejected (was +40 tolerance)
				local pad_d = exit_rush and -25 or 65
				if d_new > d_now + pad_d and (hp > 0.08 or d_now < 2200) then
					retreat_from_exit = true
				end
			end
			if not retreat_from_exit then
				return move(x, y, evade and "evade" or hp < 0.4 and "retreat" or "kite")
			end
		end
		-- pressed to a wall with the crowd on the other side: slide along it rather than wait there
		if evade and mx and (not exit_rush or run.recover_since) and not (goal and left ~= nil and left <= 18 and hp >= 0.20) then
			return move(mx, my, "evade")
		end
	end
	if not exit_rush and ready and target then return shoot() end

	-- Gate open — or we are standing by the barrier with the door inside arm's reach:
	-- walk INTO it. No dithering micro-moves at the threshold (user report: stood oscillating at the door).
	local dest_commit = goal_final or goal
	local d_commit = dest_commit and fight.dist(hx, hy, dest_commit.x, dest_commit.y) or math.huge
	if goal and hp >= 0.30 and not evade and (exit_rush or d_commit <= 950) then
		walk_to(goal_final or goal, false)
		return true
	end
	-- on the way out / pushing through a corridor with obstacles
	if goal then
		local dest_goal = goal_final or goal
		-- Finish any active wall/fence detour cleanly instead of letting best_spot pull us back into the wall!
		if not evade and run.walk_detour and t < run.walk_detour.until_t and (dest_goal - pos):Length2D() > 140 then
			set_task("to_exit")
			walk_to(dest_goal, false)
			return true
		end
		local gs = run.goal_stuck
		if not gs or fight.dist(hx, hy, gs.x, gs.y) > 85 or t < (shared.dodge_until or 0) + 0.5 then
			run.goal_stuck = {x = hx, y = hy, t = t, tries = 0}
			gs = run.goal_stuck
		elseif t - gs.t > 2.2 and not NPC.IsStunned(hero) and (dest_goal - pos):Length2D() > 260 then
			gs.x, gs.y, gs.t, gs.tries = hx, hy, t, (gs.tries or 0) + 1
			run.path, run.last_move, run.spot = nil, nil, nil
			-- body-blocked in a narrow lane: clear the closest visible enemy right in front of us
			local blocker, bd
			for _, u in ipairs(units) do
				local ud = fight.dist(hx, hy, u.x, u.y)
				if ud < 200 and u.visible ~= false and clear_line(pos, Vector(u.x, u.y, pos.z)) and (not bd or ud < bd) then
					blocker, bd = u, ud
				end
			end
			if blocker and ready then
				set_task("to_exit")
				order(ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET, blocker.npc)
				run.swing = {target = blocker.npc, t = t, in_range = true, release = t + 0.12 + face_time(hero, blocker.npc) + point + 0.05}
				return true
			end
			if gs.tries >= 2 then
				local base_a = math.atan(goal.y - hy, goal.x - hx)
				local sign = (gs.tries % 2 == 0) and 1 or -1
				local detour_pt = nil
				for _, off in ipairs({sign * 1.2, -sign * 1.2, sign * 1.8}) do
					local sx, sy = hx + math.cos(base_a + off) * 260, hy + math.sin(base_a + off) * 260
					if walkable(sx, sy, pos.z, hx, hy) then
						detour_pt = plates.nudge_center(Vector(sx, sy, pos.z))
						break
					end
				end
				detour_pt = detour_pt or pick_skirt_detour(pos, dest_goal, sign)
				if detour_pt then
					detour_pt = plates.nudge_center(detour_pt)
					run.walk_detour = {goal = dest_goal, pt = detour_pt, side = sign, until_t = t + 1.9, chk_x = pos.x, chk_y = pos.y, chk_t = t}
					log("corridor unstuck sidestep", gs.tries)
					return move(detour_pt.x, detour_pt.y, "to_exit")
				end
			end
			set_task("to_exit")
			walk_to(dest_goal, true)
			return true
		end
		local x, y, here_c, best_c, mx, my = best_spot(hx, hy, pos.z, units, buffer or 0, goal, pull)
	-- Never micro-kite away from the exit: only accept the sideways step when it does not push us
	-- further from the door (140u grace — exactly what stopped the x<->gate oscillation in the log)
	local dest_keep = goal_final or goal
	local d_keep_now = fight.dist(hx, hy, dest_keep.x, dest_keep.y)
	local d_keep_new = fight.dist(x, y, dest_keep.x, dest_keep.y)
		if here_c - best_c > 0.15 and d_keep_new <= d_keep_now + 140 then return move(x, y, "to_exit") end
		-- Never freeze in a tight corridor when local rings are hedged by walls/mobs: follow A* instead
		if not evade and (hp > 0.25 or (pull or 0) >= 1.5) and (dest_goal - pos):Length2D() > 140 then
			set_task("to_exit")
			walk_to(dest_goal, target == nil and #units > 0 and (pull or 0) < 1.8)
			return true
		end
		if evade and mx then return move(mx, my, "evade") end
		return true
	end

	-- close in to just inside range: skip unreachable grandstand/behind-fence units when arena targets exist,
	-- prefer enemies in our own lane (clear_line), prioritize the boss during DefeatBoss
	local is_boss_stage = wants("DefeatBoss") or spot.boss ~= nil
	local chase_pool = spot.filter_reachable(pos, units, t)
	local best_u, best_score
	for _, u in ipairs(chase_pool) do
		local ud = fight.dist(hx, hy, u.x, u.y)
		local same_lane = ud <= 160 or clear_line(pos, Vector(u.x, u.y, pos.z))
		local sc = ud + (same_lane and 0 or 900)
		-- Teammate-revival coffin / tombstone marker: beating it revives a fallen ally but it is NEVER
		-- worth more than the live fight — hit the boss first (user report). Deprioritize hard.
		local un = NPC.GetUnitName(u.npc) or ""
		if un:find("coffin", 1, true) or un:find("casket", 1, true) or un:find("tombstone", 1, true)
			or un:find("crypt", 1, true) or un:find("revive", 1, true) or un:find("respawn", 1, true) then
			sc = sc + 2600
		end
		if is_boss_stage and u.big and same_lane then sc = sc - 350 end
		if u.ranged and ud < 1000 and same_lane then sc = sc - 250 end
		if anchor and not u.ranged then
			sc = sc + 0.8 * math.max(0, fight.dist(anchor.x, anchor.y, u.x, u.y) - 900)
		end
		if not best_u or sc < best_score then best_u, best_score = u, sc end
	end
	nearest = best_u or nearest
	-- Stay aggressive on bosses (even at 18-30% HP when nothing melee is hugging us)
	local min_chase_hp = (threatened == 0 and (ranged or is_boss_stage)) and (ranged and 0.18 or 0.24)
		or (is_boss_stage and not run.survive_boss and 0.32 or 0.42)
	-- a boss or a caster one-shots from a third of our health: heal up before walking back into it
	if nearest and (nearest.big or nearest.caster) then
		min_chase_hp = math.max(min_chase_hp, TUNE.danger.low_hp + 0.1)
	end
	if not target and nearest and hp >= min_chase_hp and not evade then
		-- Never walk outside an active Puppet King spotlight safe circle — instead hug the nearest safe edge toward the boss!
		if spot.active and not spot.point_inside(nearest.x, nearest.y, 44) then
			if spot.best then
				local edge = spot.safe_point_in(spot.best, nearest.x, nearest.y, pos.z, t)
				if edge and (edge - pos):Length2D() > 52 then
					return move(edge.x, edge.y, "spotlight_in")
				end
			end
			set_task("spotlight_in")
			return true
		end
		local d = fight.dist(hx, hy, nearest.x, nearest.y)
		local stop = math.max(0, range + (nearest.hull or 24) - 85)
		local nvec = Vector(nearest.x, nearest.y, nearest.z or pos.z)
		if d > stop + 30 then
			local f = (d - stop) / d
			local tx, ty = hx + (nearest.x - hx) * f, hy + (nearest.y - hy) * f
			local dest = Vector(tx, ty, nearest.z or pos.z)
			if spot.active and not spot.point_inside(tx, ty, 44) then
				if spot.best then
					local edge = spot.safe_point_in(spot.best, nearest.x, nearest.y, pos.z, t)
					if edge and (edge - pos):Length2D() > 52 then
						return move(edge.x, edge.y, "spotlight_in")
					end
				end
				set_task("spotlight_in")
				return true
			end
			if stalled(pos, nvec, 3.0) then
				if #units > 1 then
					spot.mark_bad_target(nearest.npc, t, 8)
					return true
				end
				-- Single enemy across a narrow slanted bridge: let engine pathfinder route directly
				run.walk_direct = {goal = nvec, until_t = t + 4.0}
				run.progress = nil
				set_task("approach")
				move_to(nvec, true)
				return true
			end
			if not clear_line(pos, dest) then
				-- Enemy is around a corner / across a bridge: route around via A* instead of running into the edge
				set_task("approach")
				walk_to(nvec, false)
				return true
			end
			return move(tx, ty, "approach")
		elseif d <= range + (nearest.hull or 24) + 55 and nearest.visible ~= false and ready then
			-- Close on a narrow bridge where strict clear_line missed: attack directly instead of freezing
			set_task("fight")
			order(ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET, nearest.npc)
			run.swing = {target = nearest.npc, t = t, in_range = true, release = t + 0.12 + face_time(hero, nearest.npc) + point + 0.05}
			return true
		end
	elseif not target and nearest and threatened == 0 and hp < min_chase_hp and not evade then
		-- Low-HP safety fallback (fixes 15s AFK freeze on Cogliacci at 3..14% HP when boss is ~2000u away!):
		-- 1) First rush any safe nearby healing cube / HP orb / bonus life (respecting active spotlight!)
		local hdrop, hinfo = nearest_pickup(hero, 2600, {fast = true, safe_only = true, heal_priority = true, heal_only = true, hp_thresh = 0.62, include_physical = true})
		if hdrop and hinfo and ((not spot.active) or spot.point_inside(hinfo.pos.x, hinfo.pos.y, 44)) then
			if plates.approach_pickup(hero, hdrop, hinfo, 3.2) then
				return true
			end
		end
		-- 2) If boss/enemy is way out of reach (> range + 260), hover closer at safe spell-cast orbit distance
		--    so we keep casting wards/spells/lifesteal instead of idling near the arena wall.
		if is_boss_stage then
			local d = fight.dist(hx, hy, nearest.x, nearest.y)
			local orbit = ranged and math.min(920, range + 220) or 560
			if d > orbit + 140 then
				local f = (d - orbit) / d
				local tx, ty = hx + (nearest.x - hx) * f, hy + (nearest.y - hy) * f
				if spot.active and not spot.point_inside(tx, ty, 44) then
					if spot.best then
						local edge = spot.safe_point_in(spot.best, nearest.x, nearest.y, pos.z, t)
						if edge and (edge - pos):Length2D() > 52 then
							return move(edge.x, edge.y, "spotlight_in")
						end
					end
					set_task("spotlight_in")
					return true
				end
				if clear_line(pos, Vector(tx, ty, pos.z)) then
					return move(tx, ty, "reposition")
				end
				set_task("reposition")
				walk_to(Vector(tx, ty, nearest.z or pos.z), false)
				return true
			end
		end
	end
	return true
end
--#endregion

local IMMEDIATE, NO_TARGET = 2048, 4
local function has_flag(flags, bit) return math.floor(flags / bit) % 2 == 1 end

-- A spell switched off on the Combo page is off for autoplay as well (bug #8: Sniper's
-- Assassinate kept auto-firing with the combo toggle and kill-stealer turned off).
local function spell_user_enabled(ab)
	local name = Ability.GetName(ab)
	if not name then return true end
	local ok, v = pcall(Config.ReadInt, "dc_combo", "spell:" .. name, 1)
	if not ok then return true end
	return v ~= 0
end

function fight_step(hero, units, on_the_move, no_attack, opts)
	local hx, hy = fight.origin(hero)
	local plan_entry = HERO_PLAN[hero_key(hero)]
	local is_caster = not (plan_entry and plan_entry.attacker)
	opts = opts or {}
	-- focus: heroes first (FFA), then whatever is closest
	local focus
	for _, u in ipairs(units) do
		if u.hero and (not focus or fight.dist(hx, hy, u.x, u.y) < fight.dist(hx, hy, focus.x, focus.y)) then focus = u end
	end
	if not focus and run.last_move and run.last_move.attack_target then
		for _, u in ipairs(units) do
			if u.npc == run.last_move.attack_target then focus = u end
		end
	end
	focus = focus or fight.nearest(hx, hy, units)
	local ctx = fight.context(hero, units, focus, TAG, ext.enabled())
	ctx.caster = is_caster
	ctx.kiting = opts.kiting == true or on_the_move == true
	ctx.max_cast_point = opts.max_cp
	-- Largo swaps to songs while the Rhapsody is up; basic skills hold their full cast point so movement never cancels them!
	local largo_state, largo_cp
	if hero_key(hero):lower():find("largo", 1, true) ~= nil and fight.largo_step then
		largo_state, largo_cp = fight.largo_step(hero, ctx)
		if largo_state == "basic" then
			run.next_order = now() + math.max(0.28, (largo_cp or 0.25) + 0.14)
			run.last_move = nil
			return true
		elseif largo_state == "song" then
			run.next_order = now() + 0.06
			return true
		end
	end
	local largo_in_song = (largo_state == "songmode")
	if ui.items:Get() then
		for _, item in ipairs(fight.items_in_order(hero, allowed_item)) do
			local spec, iname = fight.item_spec(item)
			local role = spec and spec.role
			local early = role == "heal" or role == "blink" or role == "toggle" or role == "buff" or role == "self" or role == "disable"
			-- On the move: allow all instant heals, defensive/speed buffs, self-casts, and zero-cast-point auras
			local move_ok = role == "heal" or role == "buff" or role == "self"
				or iname == "item_shivas_guard" or iname == "item_phase_boots" or iname == "item_blade_mail"
				or iname == "item_crimson_guard" or iname == "item_pipe"
			if role and early and (not on_the_move or move_ok) and fight.use_item(item, ctx) then
				log("item", iname)
				if on_the_move and move_ok then
					-- Zero-cast-point item: keep moving without halting for 0.1s!
					break
				end
				run.next_order = now() + 0.08
				return true
			end
		end
	end
	if not largo_in_song then
	for _, ab in ipairs(fight.hero_spells(hero)) do
		if spell_user_enabled(ab) and fight.cast_spell(ab, ctx) then
			local cp = Ability.GetCastPoint(ab, false) or Ability.GetCastPoint(ab, true) or 0
			local flags = Ability.GetBehavior(ab, false) or Ability.GetBehavior(ab, true) or 0
			local instant_nt = cp <= 0.03 and has_flag(flags, NO_TARGET)
			log("cast", Ability.GetName(ab), "units", #units, opts.kiting and "(kite)" or "")
			if instant_nt and (on_the_move or opts.kiting) then
				-- Instant no-target spell (Whirling Death, Phase/buffs, etc.): don't pause our kite movement!
				return false
			end
			run.next_order = now() + (on_the_move and math.max(0.05, cp + 0.06) or (cp + 0.12))
			run.last_move = nil
			return true
		end
	end
	end -- not largo_in_song

	if ui.items:Get() then
		for _, item in ipairs(fight.items_in_order(hero, allowed_item)) do
			local spec, iname = fight.item_spec(item)
			local role = spec and spec.role
			local is_instant_aoe = role == "heal" or role == "buff" or role == "self"
				or iname == "item_shivas_guard" or iname == "item_blade_mail"
				or iname == "item_crimson_guard" or iname == "item_pipe" or iname == "item_guardian_greaves"
				or iname == "item_veil_of_discord" or iname == "item_crellas_crozier"
			if role and (not on_the_move or is_instant_aoe) and fight.use_item(item, ctx) then
				log("item", iname)
				if on_the_move and is_instant_aoe then return false end
				run.next_order = now() + 0.08
				return true
			end
		end
	end
	if not largo_in_song and focus and not on_the_move and not no_attack then
		-- an attack order restarts the swing, so it only goes out for a new target or a hero gone idle
		local last = run.last_move
		local idle = not NPC.IsAttacking(hero) and not NPC.IsRunning(hero)
		if not (last and last.attack_target == focus.npc and (now() < last.until_t or not idle)) then
			order(ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET, focus.npc)
			run.last_move = {attack_target = focus.npc, pos = Entity.GetAbsOrigin(focus.npc), until_t = now() + 3}
		end
		return true
	end
	return false
end

local function dodge_cast(hero)
	if not Entity.IsAlive(hero) or fight.busy(hero) then return end
	-- Never stop to cast spells while R'shan is closing in! Pure movement toward the exit saves our life.
	local _, rpos_dc, rdist_dc = plates.find_roshan(hero)
	if rpos_dc and rdist_dc < 1200 then return end
	local pos = Entity.GetAbsOrigin(hero)
	local units = fight.enemies(hero, pos, 1200)
	if #units == 0 then return end
	local t = now()
	local hx, hy = pos.x, pos.y
	local hp = hp_frac(hero)
	local plan_entry = HERO_PLAN[hero_key(hero)]
	local is_caster = not (plan_entry and plan_entry.attacker)
	local ctx = fight.context(hero, units, fight.nearest(hx, hy, units), TAG, ext.enabled())
	ctx.caster = is_caster
	ctx.kiting = true
	ctx.dodge_only = true

	-- Let Largo keep strumming instant Rhapsody songs (heal/speed/dmg) while dodging!
	if hero_key(hero):lower():find("largo", 1, true) ~= nil and fight.largo_step then
		local ls = fight.largo_step(hero, ctx)
		if ls == "song" then return end
	end

	-- 1) Always allow instant no-turn defensive, heal, buff, self, and AoE items while dodging
	if ui.items:Get() then
		for _, item in ipairs(fight.items_in_order(hero, allowed_item)) do
			local spec, iname = fight.item_spec(item)
			local role = spec and spec.role
			local dodge_ok = role == "heal" or role == "buff" or role == "self"
				or iname == "item_shivas_guard" or iname == "item_veil_of_discord" or iname == "item_crellas_crozier"
			if dodge_ok and fight.use_item(item, ctx) then
				log("item", iname, "while dodging")
				return
			end
		end
	end

	-- 2) Instant no-turn spells + saves / zero-delay self-buffs never break the dodge
	for _, ab in ipairs(fight.hero_spells(hero)) do
		if not spell_user_enabled(ab) then goto continue end
		local flags = Ability.GetBehavior(ab, false) or Ability.GetBehavior(ab, true) or 0
		local info = fight.spell_info(ab)
		local cp = Ability.GetCastPoint(ab, false) or Ability.GetCastPoint(ab, true) or 0
		local no_turn = has_flag(flags, NO_TARGET) and (has_flag(flags, IMMEDIATE) or cp <= 0.05)
		local self_quick = info and (info.kind == "save" or info.kind == "self") and cp <= 0.22
		if info and ((no_turn and (info.kind == "around" or info.kind == "buff" or info.kind == "toggle")) or self_quick) then
			if fight.cast_spell(ab, ctx) then
				log("cast", Ability.GetName(ab), "while dodging")
				return
			end
		end
		::continue::
	end

	-- 3) Quick kite-cast for casters (and fast spells <= 0.28s) under our internal dodger when NOT standing
	--    inside ground danger (avoid interrupting external Umbrella dodger mid-evasion where danger_at isn't populated).
	if not ext.enabled() and hp > 0.30 and t >= (run.next_fast_dodge_cast or 0) then
		local standing_danger = shared.danger_at and (shared.danger_at(hx, hy) or 0) or 0
		if standing_danger <= 0.1 then
			local adj = 0
			for _, u in ipairs(units) do
				if not u.ranged and fight.dist(hx, hy, u.x, u.y) < u.reach + 45 then adj = adj + u.threat end
			end
			if adj <= (is_caster and 3.0 or 1.8) then
				ctx.max_cast_point = is_caster and 0.30 or 0.20
				for _, ab in ipairs(fight.hero_spells(hero)) do
					if spell_user_enabled(ab) and fight.cast_spell(ab, ctx) then
						run.next_fast_dodge_cast = t + 0.55
						log("cast", Ability.GetName(ab), "on the run")
						return
					end
				end
			end
		end
	end
end

-- sustain between fights, so the next pack starts on full health
function sustain(hero)
	if hero_key(hero):lower():find("largo", 1, true) ~= nil and fight.largo_idle then
		if fight.largo_idle(hero, TAG, ext.enabled()) then
			run.next_order = now() + 0.08
			return true
		end
	end
	if not ui.items:Get() then return false end
	local ctx = fight.context(hero, {}, nil, TAG, ext.enabled())
	for _, item in ipairs(fight.items_in_order(hero, allowed_item)) do
		local spec, iname = fight.item_spec(item)
		if spec and spec.role == "heal" and fight.use_item(item, ctx) then
			log("sustain", iname)
			run.next_order = now() + 0.15
			return true
		end
	end
	return false
end
--#endregion

