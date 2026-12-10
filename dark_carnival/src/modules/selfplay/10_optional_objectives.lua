--#region Optional objectives
-- They spawn 15 s into a Survive stage. Each kind is read from its own units; all give up when
-- the stage clock is nearly out.
local OPT = "npc_dota_dark_carnival_"

local function alive_named(name)
	local out = {}
	for _, npc in ipairs(__world.npcs()) do
		if Entity.IsAlive(npc) and not Entity.IsDormant(npc) and NPC.GetUnitName(npc) == name then out[#out + 1] = npc end
	end
	return out
end

local function closest(hero, list, skip)
	local pos = Entity.GetAbsOrigin(hero)
	local best, pick = math.huge, nil
	for _, npc in ipairs(list) do
		if not (skip and skip(npc)) then
			local d = (Entity.GetAbsOrigin(npc) - pos):Length2D()
			if d < best then best, pick = d, npc end
		end
	end
	return pick, best
end

-- another friendly hero (EXCLUDING our own hero!) is already standing on this objective
local function held(npc, radius, me)
	me = me or Heroes.GetLocal()
	if not me then return false end
	local allies = Heroes.InRadius(Entity.GetAbsOrigin(npc), radius, Entity.GetTeamNum(me), Enum.TeamType.TEAM_FRIEND, true, true) or {}
	for _, a in ipairs(allies) do
		if a ~= me and Entity.IsAlive(a) and not NPC.IsIllusion(a) then
			return true
		end
	end
	return false
end

local function attack(npc)
	local last = run.last_move
	if last and last.attack_target == npc and now() < last.until_t then return end
	order(ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET, npc)
	run.last_move = {attack_target = npc, pos = Entity.GetAbsOrigin(npc), until_t = now() + 3}
end

-- Walk to an objective spot. With mobs about, fight the way there without kiting AFK outside capture rings.
-- `opts.circle_hold`: capture point / defend ring / button pad mode — stays strictly inside `hold_r`
-- while actively casting spells AND stepping/attacking mobs inside/near the ring!
local function objective_walk(hero, obj_pt, close_enough, opts)
	local pos = Entity.GetAbsOrigin(hero)
	local d = (obj_pt - pos):Length2D()
	local hp = hp_frac(hero)
	if opts and opts.circle_hold then
		local hold_r = opts.hold_r or close_enough or 165
		local center_r = opts.center_r or math.min(85, hold_r * 0.55)
		local units = ui.fight:Get() and fight.enemies(hero, pos, 1100) or {}
		-- Outside ring: push straight IN while firing fast spells on the move (don't stall outside the circle!)
		if d > hold_r then
			if #units > 0 then
				if hp < 0.34 then
					combat_step(hero, units, waypoint(pos, obj_pt), 2.2, nil, obj_pt)
					return
				end
				if fight_step(hero, units, true, true, {kiting = true, max_cp = 0.22}) then return end
				if stalled(pos, obj_pt, 1.8) and not NPC.IsStunned(hero) then
					local blk = fight.nearest(pos.x, pos.y, units)
					if blk and fight.dist(pos.x, pos.y, blk.x, blk.y) < 240 then
						order(ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET, blk.npc)
						return
					end
				end
			end
			if d <= 165 then move_to(obj_pt, false) else walk_to(obj_pt, false) end
			return
		end
		-- Inside ring! If critically low HP, kite around the ring edge to survive
		if #units > 0 and hp < 0.25 then
			combat_step(hero, units, obj_pt, 1.6)
			return
		end
		-- If dangerously close to the outer rim of the capture ring, take one clean step back inward first
		if d > hold_r - 22 and not opts.exact_pad then
			if #units > 0 and fight_step(hero, units, true, true, {kiting = true, max_cp = 0.20}) then return end
			move_to(obj_pt, false)
			return
		end
		-- Actively fight inside the ring: cast spells + attack enemies without EVER leaving `hold_r`!
		if #units > 0 then
			if fight_step(hero, units, false, true, {kiting = false}) then return end
			local ar = math.max(150, NPC.GetAttackRange(hero) or 150)
			-- Pick nearest visible enemy we can reach from inside the ring (prefer enemies inside the ring)
			local best_u, best_sc = nil, math.huge
			for _, u in ipairs(units) do
				if u.visible ~= false then
					local ud = fight.dist(pos.x, pos.y, u.x, u.y)
					local cd = fight.dist(obj_pt.x, obj_pt.y, u.x, u.y)
					local reach = ar + (u.hull or 24)
					if ud <= reach + 35 then
						local sc = ud - (cd <= hold_r and 200 or 0)
						if sc < best_sc then best_u, best_sc = u, sc end
					elseif not opts.exact_pad and cd <= hold_r + reach - 20 then
						local sc = ud + 180
						if sc < best_sc then best_u, best_sc = u, sc end
					end
				end
			end
			if best_u then
				local ud = fight.dist(pos.x, pos.y, best_u.x, best_u.y)
				local reach = ar + (best_u.hull or 24)
				if ud <= reach + 35 then
					attack(best_u.npc)
					return
				end
				-- Step toward the enemy clamped strictly inside `hold_r - 28` around `obj_pt`!
				local rx, ry = best_u.x - obj_pt.x, best_u.y - obj_pt.y
				local rlen = math.max(1, math.sqrt(rx * rx + ry * ry))
				local max_off = math.max(24, hold_r - 28)
				local clamp_d = math.min(max_off, math.max(0, rlen - math.max(90, ar - 35)))
				local dest = Vector(obj_pt.x + rx / rlen * clamp_d, obj_pt.y + ry / rlen * clamp_d, pos.z)
				if GridNav.IsTraversable(dest) and (dest - pos):Length2D() > 35 then
					move_to(dest, false)
					return
				end
			end
		end
		-- No reachable enemy right now: settle cleanly near the exact center of the pad/circle
		if d > center_r then
			move_to(obj_pt, false)
		end
		return
	end

	-- Standard smooth transit / anchor walk (used for VIP escort, crystal carry, outpost approach)
	if ui.fight:Get() then
		local scan_r = (opts and opts.fight_r) or 900
		local units = fight.enemies(hero, pos, scan_r)
		if #units > 0 then
			local min_sm_hp = (opts and opts.min_smooth_hp) or 0.42
			if opts and opts.smooth_walk and d > close_enough and hp >= min_sm_hp then
				-- Keep walking smoothly while tossing instant/fast spells instead of stopping every 50u!
				if fight_step(hero, units, true, true, {kiting = true, max_cp = (opts and opts.max_cp) or 0.18}) then return end
				local blk = fight.nearest(pos.x, pos.y, units)
				if blk and fight.dist(pos.x, pos.y, blk.x, blk.y) < 175 and stalled(pos, obj_pt, 1.5) then
					order(ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET, blk.npc)
					return
				end
				walk_to(obj_pt, false)
				return
			end
			if d > close_enough then
				combat_step(hero, units, waypoint(pos, obj_pt), (opts and opts.pull) or 1.6, nil, obj_pt)
			else
				combat_step(hero, units, nil, 1.8, obj_pt)
			end
			return
		end
	end
	if d > close_enough then
		if d <= 145 then move_to(obj_pt, false) else walk_to(obj_pt, false) end
	end
end

-- An objective is worth the detour while we're not about to die and the clock leaves time to
-- reach the exit afterwards.
local function first_modifier(npc)
	local m = NPC.GetModifierByIndex(npc, 0)
	return m and Modifier.GetName(m) or ""
end

-- An outpost that is done for this run (ours or a teammate's). Widened on purpose: the exact
-- completion modifier differs between acts, so any complete/captured/finished-flavoured modifier
-- counts, and we also remember the entity (table-keyed, immune to index reuse) once seen complete
-- so a one-frame sighting disables the outpost for good.
local function outpost_done(npc)
	-- Ground truth, exactly like the elite chest: the HUD objective panel shows a green checkmark
	-- once the outpost side-objective row is Complete. ANY objectives key mentioning "outpost" that
	-- is Complete means every outpost is done - never approach/interact them again this run.
	if run.objectives then
		for k, v in pairs(run.objectives) do
			if v == true and type(k) == "string" and k:lower():find("outpost", 1, true) then
				run.obj_done = run.obj_done or {}
				run.obj_done[npc] = true
				return true
			end
		end
	end
	if NPC.HasModifier(npc, "modifier_dark_carnival_channel_outpost_complete")
		or NPC.HasModifier(npc, "modifier_dark_carnival_teleport_then_delete") then
		run.obj_done = run.obj_done or {}
		run.obj_done[npc] = true
		return true
	end
	if run.obj_done and run.obj_done[npc] then return true end
	local st_e = Enum.ModifierState
	if (st_e and st_e.MODIFIER_STATE_UNSELECTABLE and NPC.HasState(npc, st_e.MODIFIER_STATE_UNSELECTABLE))
		or (st_e and st_e.MODIFIER_STATE_OUT_OF_GAME and NPC.HasState(npc, st_e.MODIFIER_STATE_OUT_OF_GAME)) then
		run.obj_done = run.obj_done or {}
		run.obj_done[npc] = true
		return true
	end
	for _, m in ipairs(NPC.GetModifiers(npc) or {}) do
		local mn = (Modifier.GetName(m) or ""):lower()
		if mn:find("complete", 1, true) or mn:find("captured", 1, true) or mn:find("finished", 1, true)
			or mn:find("activated", 1, true) or mn:find("claimed", 1, true) or mn:find("disabled", 1, true) then
			run.obj_done = run.obj_done or {}
			run.obj_done[npc] = true
			return true
		end
	end
	return false
end

local function carrying_crystal(hero)
	return hero ~= nil and NPC.HasModifier(hero, "modifier_dark_carnival_retrieval_carrier")
end

local function crystal_vip(hero)
	local vip = closest(hero, alive_named(OPT .. "escort_vip"))
		or closest(hero, alive_named(OPT .. "retrieval_vip"))
		or closest(hero, alive_named(OPT .. "defend_vip"))
	if vip then return vip end
	local hpos = Entity.GetAbsOrigin(hero)
	local best, best_d = nil, math.huge
	for _, npc in ipairs(__world.npcs()) do
		if Entity.IsAlive(npc) and not Entity.IsDormant(npc) and not NPC.IsHero(npc) then
			local nm = (NPC.GetUnitName(npc) or ""):lower()
			if nm:find("dark_carnival", 1, true) and (nm:find("retrieval_vip", 1, true) or nm:find("escort_vip", 1, true) or nm:find("defend_vip", 1, true)) then
				local d = (Entity.GetAbsOrigin(npc) - hpos):Length2D()
				if d < best_d then best, best_d = npc, d end
			end
		end
	end
	return best
end

local function ally_crystal_carriers(hero)
	local out = {}
	local team = Entity.GetTeamNum(hero)
	for _, h in ipairs(Heroes.GetAll()) do
		if h and h ~= hero and Entity.IsEntity(h) and Entity.IsAlive(h) and not Entity.IsDormant(h)
			and Entity.GetTeamNum(h) == team and not NPC.IsIllusion(h) then
			local has_c = NPC.HasModifier(h, "modifier_dark_carnival_retrieval_carrier")
			if not has_c then
				for _, m in ipairs(NPC.GetModifiers(h) or {}) do
					local mn = (Modifier.GetName(m) or ""):lower()
					if mn:find("retrieval_carrier", 1, true) or mn:find("crystal_carrier", 1, true) then
						has_c = true
						break
					end
				end
			end
			if has_c then out[#out + 1] = h end
		end
	end
	return out
end

local function optional_safe(hero)
	local hp = hp_frac(hero)
	local pos = Entity.GetAbsOrigin(hero)
	-- Already carrying a crystal: prioritize delivering it to the VIP even late in the round
	-- (never run to a closed exit still holding the crystal when we have time to turn it in!)
	if carrying_crystal(hero) then
		if hp < 0.24 then return false end
		local near_c = fight.enemies(hero, pos, 520)
		if #near_c > 0 and crowd_weight(hero, near_c, 460) > engage_limit(hero, hp) * 2.45 then
			return false
		end
		local vip = crystal_vip(hero)
		if not vip then return false end
		local speed = math.max(200, NPC.GetMoveSpeed(hero) or 300)
		local to_vip = 1.25 * (Entity.GetAbsOrigin(vip) - pos):Length2D() / speed
		local left = phase_left()
		if backstage_open() then
			return to_vip <= 2.4 and hp >= 0.36
		end
		if not left then return true end
		return left > to_vip + 1.5
	end
	-- Check if we're near/inside an active capture circle or defend-VIP objective so we HOLD & FIGHT
	-- there instead of repeatedly running out every time a wave approaches!
	local near_hold = false
	for _, nm in ipairs({OPT .. "capture_point", OPT .. "defend_vip", OPT .. "channel_outpost"}) do
		local is_outpost = (nm == OPT .. "channel_outpost")
		local c = closest(hero, alive_named(nm), function(u)
			if is_outpost then return outpost_done(u) end
			return NPC.HasModifier(u, "modifier_dark_carnival_teleport_then_delete")
				or NPC.HasModifier(u, "modifier_dark_carnival_capture_point_complete")
			end)
		if c and (Entity.GetAbsOrigin(c) - pos):Length2D() <= 580 then near_hold = true; break end
	end
	if not near_hold then
		for _, npc in ipairs(__world.npcs()) do
			if Entity.IsAlive(npc) and not Entity.IsDormant(npc) and not NPC.IsHero(npc) then
				local o = Entity.GetAbsOrigin(npc)
				if (o - pos):Length2D() <= 580 then
					local nm = (NPC.GetUnitName(npc) or ""):lower()
					if nm:find("dark_carnival", 1, true) and (nm:find("capture", 1, true) or nm:find("control_point", 1, true) or nm:find("defend", 1, true)) then
						near_hold = true; break
					elseif nm == "npc_dota_thinker" then
						local fm = first_modifier(npc):lower()
						if (fm:find("capture_point", 1, true) or fm:find("defend_vip", 1, true)) and not fm:find("complete", 1, true) then
							near_hold = true; break
						end
					end
				end
			end
		end
	end
	if hp < (near_hold and 0.28 or 0.42) then return false end
	-- Only step away from an objective if truly swarmed; on capture/defend-VIP stay and cleave inside the ring!
	local near = fight.enemies(hero, pos, 520)
	local cw_mul = near_hold and 2.25 or 1.15
	if #near > 0 and crowd_weight(hero, near, 460) > engage_limit(hero, hp) * cw_mul then
		return false
	end
	local left = phase_left()
	if not left then return true end
	local exit = exit_spot(hero)
	local travel = exit and 1.3 * (exit - pos):Length2D() / math.max(200, NPC.GetMoveSpeed(hero)) or 0
	-- If already right inside an active capture circle / defend VIP / button, finish it up to 16s buffer
	local near_active = near_hold
	if not near_active then
		local cb = closest(hero, alive_named(OPT .. "press_button"))
		if cb and (Entity.GetAbsOrigin(cb) - pos):Length2D() <= 320 then near_active = true end
	end
	return left > travel + (near_active and 16 or 26)
end

-- Deterministic party role helpers for 4-bot stacks & mixed parties (zero networking/chat needed):
-- every bot evaluates the same alive allied heroes sorted by Entity.GetIndex / PlayerID so all 4 agree!
function spot.party_allies(hero, center, radius)
	local out = {}
	local team = Entity.GetTeamNum(hero)
	for _, h in ipairs(Heroes.GetAll()) do
		if h and Entity.IsEntity(h) and Entity.IsAlive(h) and not Entity.IsDormant(h)
			and Entity.GetTeamNum(h) == team and not NPC.IsIllusion(h) then
			local hp_pos = Entity.GetAbsOrigin(h)
			if not center or not radius or (hp_pos - center):Length2D() <= radius then
				local mx = math.max(1, Entity.GetMaxHealth(h) or 1)
				local cur = Entity.GetHealth(h) or 0
				out[#out + 1] = {
					hero = h,
					id = Entity.GetIndex(h),
					pos = hp_pos,
					hp = cur / mx,
					max_hp = mx,
					melee = (NPC.GetAttackRange(h) or 150) <= 260,
					is_me = (h == hero),
				}
			end
		end
	end
	table.sort(out, function(a, b) return a.id < b.id end)
	return out
end

-- Greedy deterministic 1-to-1 pairing of alive heroes to multi-point objectives (buttons / outposts).
-- Preserves any ally already standing right on a pad (<= lock_r and healthy) so players never swap needlessly.
-- Returns (my_target_npc_or_nil, assigned_map[npc]=hero_entry).
function spot.assign_pads(hero, pads, lock_r, max_team_r)
	if #pads == 0 then return nil, {} end
	local plist = {}
	local cx, cy = 0, 0
	for _, p in ipairs(pads) do
		local po = Entity.GetAbsOrigin(p)
		cx, cy = cx + po.x, cy + po.y
		plist[#plist + 1] = {npc = p, id = Entity.GetIndex(p), pos = po}
	end
	cx, cy = cx / #plist, cy / #plist
	table.sort(plist, function(a, b)
		if math.abs(a.pos.x - b.pos.x) > 8 then return a.pos.x < b.pos.x end
		if math.abs(a.pos.y - b.pos.y) > 8 then return a.pos.y < b.pos.y end
		return a.id < b.id
	end)
	local allies = spot.party_allies(hero, Vector(cx, cy, Entity.GetAbsOrigin(hero).z), max_team_r or 2800)
	local taken_pad, taken_hero = {}, {}
	local assigned = {}
	local lr = lock_r or 120
	-- Pass 1: lock allies already standing right on a pad (closest wins, deterministic tie-break by id).
	-- Hard team-play rule: NEVER walk onto a pad a teammate is standing on — even a nearly dead one —
	-- while another pad is open. Low HP is only a tie-break nudge (Pass 2), not a license to double-stack.
	for _, pe in ipairs(plist) do
		local best_a, best_d = nil, math.huge
		for _, ae in ipairs(allies) do
			if not taken_hero[ae.id] then
				local d = (ae.pos - pe.pos):Length2D()
				if d <= lr and (d < best_d - 4 or (math.abs(d - best_d) <= 4 and (not best_a or ae.id < best_a.id))) then
					best_a, best_d = ae, d
				end
			end
		end
		if best_a then
			taken_pad[pe.id] = true
			taken_hero[best_a.id] = true
			assigned[pe.npc] = best_a
		end
	end
	-- Pass 2: greedy minimum-distance pairing for remaining uncovered pads & free allies
	local pairs_cand = {}
	for _, pe in ipairs(plist) do
		if not taken_pad[pe.id] then
			for _, ae in ipairs(allies) do
				if not taken_hero[ae.id] then
					local d = (ae.pos - pe.pos):Length2D()
					-- Slight penalty for critically low-HP ally so healthy bot takes the pad first
					local sc = d + (ae.hp < 0.35 and 950 or 0)
					pairs_cand[#pairs_cand + 1] = {pe = pe, ae = ae, sc = sc}
				end
			end
		end
	end
	table.sort(pairs_cand, function(a, b)
		if math.abs(a.sc - b.sc) > 8 then return a.sc < b.sc end
		if a.pe.id ~= b.pe.id then return a.pe.id < b.pe.id end
		return a.ae.id < b.ae.id
	end)
	for _, pr in ipairs(pairs_cand) do
		if not taken_pad[pr.pe.id] and not taken_hero[pr.ae.id] then
			taken_pad[pr.pe.id] = true
			taken_hero[pr.ae.id] = true
			assigned[pr.pe.npc] = pr.ae
		end
	end
	local my_id = Entity.GetIndex(hero)
	for npc, ae in pairs(assigned) do
		if ae.id == my_id then return npc, assigned end
	end
	return nil, assigned
end

-- Determine whether hero is a "capture" (top 2 inside the ring) or "guard" (outer defender intercepting waves).
-- Dynamic peel: if a capturer is overwhelmed/low HP, returns "peel" and healthy guards rotate inside automatically!
function spot.ring_role(hero, center, hold_r)
	local pos = Entity.GetAbsOrigin(hero)
	local hp = hp_frac(hero)
	local t = now()
	local close_e = ui.fight:Get() and #fight.enemies(hero, pos, 275) or 0
	local ring_e = ui.fight:Get() and #fight.enemies(hero, pos, 430) or 0
	local overwhelmed = hp < 0.44
		or (close_e >= 4 and hp < 0.72)
		or (ring_e >= 7 and hp < 0.62)
		or (close_e >= 3 and hp < 0.56)
	if overwhelmed then
		run.cap_peel_until = t + 2.2
	end
	local party_on = not ui.party_roles or ui.party_roles:Get()
	if not party_on then
		if t < (run.cap_peel_until or 0) and (hp < 0.58 or close_e >= 4) then
			return "peel"
		end
		return "capture"
	end
	local allies = spot.party_allies(hero, center, 1900)
	if #allies <= 2 then
		if t < (run.cap_peel_until or 0) and (hp < 0.56 or close_e >= 4) then
			return "peel"
		end
		return "capture"
	end
	-- Count healthy allies already inside the ring; score all nearby allies deterministically
	local my_id = Entity.GetIndex(hero)
	local scored = {}
	local healthy_in_ring = 0
	for _, ae in ipairs(allies) do
		local da = (ae.pos - center):Length2D()
		local ae_close = #fight.enemies(hero, ae.pos, 275)
		local ae_bad = ae.hp < 0.44 or (ae_close >= 4 and ae.hp < 0.70)
		local in_ring = da <= hold_r + 45
		if in_ring and not ae_bad then healthy_in_ring = healthy_in_ring + 1 end
		-- Prefer already-inside healthy allies (stability!), then tankier/melee & closer heroes
		local sc = (in_ring and 1400 or 0)
			- (ae_bad and 2200 or 0)
			+ (ae.melee and 180 or 0)
			+ math.min(400, ae.max_hp * 0.08)
			+ ae.hp * 320
			- da * 0.55
		scored[#scored + 1] = {ae = ae, sc = sc, bad = ae_bad, in_ring = in_ring}
	end
	table.sort(scored, function(a, b)
		if math.abs(a.sc - b.sc) > 18 then return a.sc > b.sc end
		return a.ae.id < b.ae.id
	end)
	local want_cap = math.min(2, #scored)
	local my_is_cap = false
	for i = 1, want_cap do
		if scored[i].ae.id == my_id then my_is_cap = true; break end
	end
	-- Self-preservation peel: if I'm assigned to capture (or inside) and getting killed/swarmed, step out & defend!
	if t < (run.cap_peel_until or 0) and (hp < 0.58 or close_e >= 3) then
		return "peel"
	end
	if my_is_cap then return "capture" end
	-- Guard rotation: if fewer than 2 healthy teammates are inside right now and I'm healthy, cover if I'm the next best
	if healthy_in_ring < 2 and hp >= 0.52 and scored[want_cap + 1] and scored[want_cap + 1].ae.id == my_id
		and (scored[1].bad or (scored[2] and scored[2].bad)) then
		return "capture"
	end
	return "guard"
end

-- Guard outer perimeter of an objective point: intercept creep packs threatening the capturers/channelers/button-holders
function spot.guard_perimeter(hero, center, inner_r, outer_r, detail_tag)
	local pos = Entity.GetAbsOrigin(hero)
	local d_c = (center - pos):Length2D()
	local enemies = ui.fight:Get() and fight.enemies(hero, center, outer_r + 280) or {}
	if #enemies > 0 then
		-- Focus threats closest to the guarded objective ring!
		local best_u, best_d = nil, math.huge
		for _, u in ipairs(enemies) do
			if u.visible ~= false then
				local du = fight.dist(center.x, center.y, u.x, u.y)
				if du < best_d then best_u, best_d = u, du end
			end
		end
		if best_u then
			local local_e = fight.enemies(hero, pos, 950)
			if #local_e > 0 then
				local tgt_v = Vector(best_u.x, best_u.y, pos.z)
				local pull_pt = d_c > outer_r + 180 and center or tgt_v
				combat_step(hero, local_e, pull_pt, d_c > outer_r + 180 and 3.0 or 1.4)
				set_task("optional", detail_tag or "guard")
				return true
			end
			walk_to(Vector(best_u.x, best_u.y, pos.z), false)
			set_task("optional", detail_tag or "guard")
			return true
		end
	end
	-- No mobs near ring yet: spread guards smoothly on opposite sides of the outer perimeter
	local ring_d = (inner_r + outer_r) * 0.5
	local ang = ((Entity.GetIndex(hero) * 1.91) % (math.pi * 2))
	local guard_pt = spot.snap_walkable and spot.snap_walkable(
		Vector(center.x + math.cos(ang) * ring_d, center.y + math.sin(ang) * ring_d, pos.z), 180)
		or Vector(center.x + math.cos(ang) * ring_d, center.y + math.sin(ang) * ring_d, pos.z)
	if (guard_pt - pos):Length2D() > 110 then
		walk_to(guard_pt, false)
	end
	set_task("optional", detail_tag or "guard")
	return true
end

local function optional_step(hero)
	local pos = Entity.GetAbsOrigin(hero)
	local inv_state = Enum.ModifierState and Enum.ModifierState.MODIFIER_STATE_INVULNERABLE or 8
	-- Rescue: break the cage (skip invulnerable/completed cages; navigate via objective_walk & clear blockers when far!)
	local cage = closest(hero, alive_named(OPT .. "rescue_prison"), function(npc)
		return NPC.HasState(npc, inv_state) or NPC.HasModifier(npc, "modifier_dark_carnival_teleport_then_delete")
	end)
	if cage then
		set_task("optional", "rescue")
		local cpos = Entity.GetAbsOrigin(cage)
		local cd = (cpos - pos):Length2D()
		local ar = math.max(150, NPC.GetAttackRange(hero) or 150)
		if cd > ar + 140 then
			objective_walk(hero, cpos, math.max(120, ar - 40))
		else
			if ui.fight:Get() and fight_step then
				local near_m = fight.enemies(hero, pos, 560)
				if #near_m > 0 then
					-- Cast AoE spells only (`no_attack = true`) so we keep auto-attacking the 30k HP cage!
					pcall(fight_step, hero, near_m, true, true, {kiting = false, max_cp = 0.25})
				end
			end
			attack(cage)
		end
		return true
	end
	-- Channel: "right-click both outposts to channel them". Support standard & variant outpost names,
	-- never interrupt our own right-click / CastTarget approach with objective_walk, and alternate modes on retry!
	local outposts = alive_named(OPT .. "channel_outpost")
	if #outposts == 0 then
		for _, npc in ipairs(__world.npcs()) do
			if Entity.IsAlive(npc) and not Entity.IsDormant(npc) and not NPC.IsHero(npc) then
				local nm = (NPC.GetUnitName(npc) or ""):lower()
				-- Watch towers are NOT capturable outposts — never feed them to the interact order (user report).
				if nm:find("npc_dota_watch_tower", 1, true) or nm:find("watch_tower", 1, true) then
					-- not an outpost: skip
				elseif (nm:find("dark_carnival", 1, true) and nm:find("outpost", 1, true))
					or nm:find("outpost", 1, true) then
					outposts[#outposts + 1] = npc
				end
			end
		end
	end
	if #outposts > 0 then
		-- mid-channel: ANY order would break it! Track channeling so when it finishes we immediately resume acting (zero 5-10s AFK!)
		if __hero_channel_like(hero) then
			-- A washout crowd is closing in / we're already hurt: abandon the channel NOW instead of dying on it
			-- (user report: channeled under 17 enemies from 100% -> 15% hp and died on the spot twice).
			local hp_ch_now = hp_frac(hero)
			local foes_now = ui.fight:Get() and fight.enemies(hero, pos, 520) or {}
			if hp_ch_now <= 0.32 or #foes_now >= 10 or (#foes_now >= 6 and hp_ch_now <= 0.62) then
				__reset_pchan()
				run.channel_wait = nil
				run.outpost_abort_at = now()
				local cx, cy = 0, 0
				for _, f in ipairs(foes_now) do cx = cx + f.x; cy = cy + f.y end
				local away = pos
				if #foes_now > 0 then
					cx, cy = cx / #foes_now, cy / #foes_now
					local ang = math.atan(pos.y - cy, pos.x - cx)
					away = Vector(pos.x + math.cos(ang) * 750, pos.y + math.sin(ang) * 750, pos.z)
				end
				log("outpost: abort channel, retreat", string.format("hp=%.2f foes=%d", hp_ch_now, #foes_now))
				set_task("retreat")
				move_to(away, false)
				return true
			end
			if run.channel_wait then
				run.channel_wait.was_chan = true
				run.channel_wait.chan_start = run.channel_wait.chan_start or now()
			end
			set_task("optional", "channel")
			return true
		end
		if run.channel_wait and run.channel_wait.was_chan and run.channel_wait.npc then
			local cw_prev = run.channel_wait
			local chan_dur = now() - (cw_prev.chan_start or now())
			run.channel_wait = nil
			if __reset_pchan then __reset_pchan() end
			-- If we channeled cleanly for >= 2.2s and weren't stunned, mark this outpost done right away!
			if chan_dur >= 2.2 and not NPC.IsStunned(hero) then
				run.obj_done = run.obj_done or {}
				run.obj_done[cw_prev.npc] = true
			end
		end
		local spell = NPC.GetAbility(hero, "ability_dark_carnival_channel_outpost")
			or NPC.GetAbility(hero, "ability_capture")
		local op_done = outpost_done
		local party_on = not ui.party_roles or ui.party_roles:Get()
		local inc_ops = {}
		for _, op in ipairs(outposts) do
			if not op_done(op) then inc_ops[#inc_ops + 1] = op end
		end
		local free = nil
		-- If we're standing right next to an UNATTENDED incomplete outpost (<= 480u, no ally within 260u), grab it ourselves!
		local near_empty = closest(hero, inc_ops, function(npc) return held(npc, 260, hero) end)
		if near_empty and (Entity.GetAbsOrigin(near_empty) - pos):Length2D() <= 480 then
			free = near_empty
		elseif party_on and #inc_ops > 0 then
			local my_op = spot.assign_pads(hero, inc_ops, 200, 2600)
			if my_op then
				free = my_op
			else
				-- Only guard if teammates are actually near every outpost; otherwise grab the closest empty one!
				if near_empty then
					free = near_empty
				else
					local g_op = closest(hero, inc_ops)
					if g_op then
						return spot.guard_perimeter(hero, Entity.GetAbsOrigin(g_op), 210, 460, "guard")
					end
				end
			end
		else
			free = closest(hero, inc_ops, function(npc) return held(npc, 200, hero) end) or closest(hero, inc_ops)
		end
		if free then
			-- Fresh off an abort: keep kiting, don't path back into the same washout this instant
			if run.outpost_abort_at and now() - run.outpost_abort_at < 25 then return false end
			local fpos = Entity.GetAbsOrigin(free)
			local d = (fpos - pos):Length2D()
			local t_now = now()
			local hp_ch = hp_frac(hero)
			local cw = run.channel_wait
			-- Respect in-flight channel/right-click order so objective_walk NEVER cancels it mid-approach!
			if cw and cw.npc == free and t_now < cw.until_t and d <= 480 and hp_ch >= 0.28 then
				set_task("optional", "channel")
				return true
			end
			-- If far away (> 380u), run straight in while firing fast spells on the move
			if d > 380 then
				objective_walk(hero, fpos, 260, {smooth_walk = true})
				set_task("optional", "channel")
				return true
			end
			-- Close (<= 380u): thin out only if truly low HP or heavily mobbed right on top of us
			local near_mobs = ui.fight:Get() and fight.enemies(hero, pos, 240) or {}
			if #near_mobs >= 6 and hp_ch < 0.58 then
				if fight_step(hero, near_mobs, true, true, {kiting = false, max_cp = 0.25}) then
					set_task("optional", "channel")
					return true
				end
			end
			-- The capture is an ATTACK-order channel (like Dota's watch towers: the outpost holds ability_capture).
			-- Right-clicking sends DOTA_UNIT_ORDER_ATTACK_TARGET: never MOVE_TO_TARGET (walked up forever, d=121, try=19),
			-- and skip_clip so the hazard rewriter can't downgrade it into a plain move either.
			local tries = (cw and cw.npc == free and cw.tries or 0) + 1
			-- Fail-safe (user report: stood at the outpost for a whole minute, teammate had captured it,
			-- no completion modifier ever appeared, bot re-issued interact 35 times and never left):
			-- after 5 attempts with zero completion signal, treat the outpost as done for this run.
			if tries >= 5 then
				run.obj_done = run.obj_done or {}
				run.obj_done[free] = true
				run.channel_wait = nil
				Log.Write(string.format("[SelfPlay] outpost: %d попыток без сигнала завершения — считаем захваченным, идём дальше", tries))
				set_task("optional", "outpost")
				return true
			end
			local can_spell = spell ~= nil and Ability.IsCastable(spell, NPC.GetMana(hero))
			if can_spell and (tries % 3 == 0) then
				Ability.CastTarget(spell, free, false, ext.enabled(), true, TAG)
				log("cast", Ability.GetName(spell) or "channel_outpost", string.format("d=%.0f", d))
				run.channel_wait = {npc = free, until_t = t_now + 1.6, tries = tries}
			elseif d > 210 then
				-- Step right up next to the outpost first if we're out of right-click range
				move_to(fpos, false)
				run.channel_wait = {npc = free, until_t = t_now + 0.65, tries = tries}
			else
				run.last_move = nil
				if not order_interact(free) then
					-- fallback: pre-2.5 capture path (ATTACK_TARGET right-click)
					order(ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET, free, nil, nil, true)
				end
				if tries <= 3 or tries % 5 == 0 then
					log("channel: interact outpost", string.format("d=%.0f try=%d", d, math.floor(tries)))
				end
				-- Re-issue at most every 1.9s and NEVER while a channel is live (checked at the top of this block).
				-- Solo channel = 6s; two heroes = 3s — so only ever top-up the attack order, never spam it every frame.
				run.channel_wait = {npc = free, until_t = t_now + 1.9, tries = tries}
			end
			set_task("optional", "channel")
			return true
		end
	end
	-- Retrieval: carry a crystal to the VIP (sprint smoothly without stopping for mobs, and NEVER steal
	-- a crystal back from a teammate who is already carrying it!).
	if carrying_crystal(hero) then
		run.had_crystal_at = now()
		local vip = crystal_vip(hero)
		if vip then
			local vpos = Entity.GetAbsOrigin(vip)
			local vd = (vpos - pos):Length2D()
			if ui.items:Get() and vd > 260 then
				local mana_now = NPC.GetMana(hero)
				for _, spd_name in ipairs({"item_phase_boots", "item_dc_boots_of_bearing", "item_boots_of_bearing", "item_ancient_janggo", "item_dc_mistwoods_striders"}) do
					local sb = NPC.GetItem(hero, spd_name, true)
					if sb and not (Ability.IsPassive and Ability.IsPassive(sb)) and Ability.IsCastable(sb, mana_now) then
						Ability.CastNoTarget(sb, false, ext.enabled(), true, TAG)
						break
					end
				end
			end
			if vd > 190 then
				objective_walk(hero, vpos, 110, {smooth_walk = true, min_smooth_hp = 0.24, max_cp = 0.06, pull = 3.2})
			else
				move_to(vpos, false)
			end
			set_task("optional", "crystal")
			return true
		end
		return false
	end
	local all_crystals = {}
	for _, npc in ipairs(alive_named(OPT .. "retrieval_object")) do
		if not NPC.HasModifier(npc, "modifier_dark_carnival_teleport_then_delete") then
			all_crystals[#all_crystals + 1] = npc
		end
	end
	if #all_crystals > 0 then
		local t_cr = now()
		local carriers = ally_crystal_carriers(hero)
		if run.had_crystal_at and t_cr - run.had_crystal_at < 6.0 and #carriers > 0 then
			run.crystal_yield_until = t_cr + 6.5
		end
		local function crystal_taken_by_ally(npc)
			local cp = Entity.GetAbsOrigin(npc)
			for _, a in ipairs(carriers) do
				if (Entity.GetAbsOrigin(a) - cp):Length2D() <= 280 then return true end
			end
			for _, m in ipairs(NPC.GetModifiers(npc) or {}) do
				local mn = (Modifier.GetName(m) or ""):lower()
				if mn:find("carrier", 1, true) or mn:find("carried", 1, true)
					or mn:find("attached", 1, true) or mn:find("picked_up", 1, true) then
					return true
				end
			end
			return false
		end
		local free_crystals = {}
		if #carriers < #all_crystals then
			for _, npc in ipairs(all_crystals) do
				if not crystal_taken_by_ally(npc) then
					free_crystals[#free_crystals + 1] = npc
				end
			end
		end
		-- Never chase/steal a crystal while an ally already holds the only one or just took ours
		if #free_crystals > 0 and (not run.crystal_yield_until or t_cr >= run.crystal_yield_until or #carriers == 0) then
			local crystal = closest(hero, free_crystals, function(npc)
				-- If a teammate is already standing right on this crystal and we're far, let them pick it up if another exists
				if #free_crystals > 1 and held(npc, 145, hero) and (Entity.GetAbsOrigin(npc) - pos):Length2D() > 240 then
					return true
				end
				return false
			end) or closest(hero, free_crystals)
			if crystal then
				set_task("optional", "crystal")
				local crp = Entity.GetAbsOrigin(crystal)
				local crd = (crp - pos):Length2D()
				if crd > 210 then
					objective_walk(hero, crp, 155, {smooth_walk = true, min_smooth_hp = 0.30, max_cp = 0.08, pull = 2.4})
				elseif t_cr >= (run.crystal_click_t or 0) then
					run.crystal_click_t = t_cr + 0.75
					talk_to(crystal)
				end
				return true
			end
		end
	end
	-- Press: deterministic 1-hero-per-button party pairing (never double-stacks while another button is empty;
	-- extra bots guard the perimeter and instantly take over if a holder steps off or drops low HP!)
	local buttons = alive_named(OPT .. "press_button")
	if #buttons > 0 then
		local active_btns = {}
		for _, b in ipairs(buttons) do
			if not NPC.HasModifier(b, "modifier_dark_carnival_teleport_then_delete") then
				active_btns[#active_btns + 1] = b
			end
		end
		if #active_btns > 0 then
			local party_on = not ui.party_roles or ui.party_roles:Get()
			if party_on then
				local my_btn = spot.assign_pads(hero, active_btns, 118, 2800)
				-- Team-play hard rule: never walk onto a button a teammate is standing on, even if
				-- our (deterministic) pairing said it was ours. Re-check unoccupied right here and
				-- fall back to the guard role when every pad is taken.
				if my_btn and held(my_btn, 92, hero) then
					my_btn = closest(hero, active_btns, function(b) return not held(b, 92, hero) end)
				end
				if my_btn then
					objective_walk(hero, Entity.GetAbsOrigin(my_btn), 48, {circle_hold = true, hold_r = 52, center_r = 24, exact_pad = true})
					set_task("optional", "button")
					return true
				end
				-- All buttons are covered by healthy assigned teammates: guard the nearest button & intercept mobs
				local g_btn = closest(hero, active_btns)
				if g_btn then
					return spot.guard_perimeter(hero, Entity.GetAbsOrigin(g_btn), 210, 430, "guard")
				end
			else
				local staying_btn = closest(hero, active_btns, function(npc)
					return (Entity.GetAbsOrigin(npc) - pos):Length2D() > 110 or held(npc, 120, hero)
				end)
				local free_btn = staying_btn or closest(hero, active_btns, function(npc)
					return held(npc, 120, hero)
				end)
				if free_btn then
					objective_walk(hero, Entity.GetAbsOrigin(free_btn), 48, {circle_hold = true, hold_r = 52, center_r = 24, exact_pad = true})
					set_task("optional", "button")
					return true
				end
			end
		end
	end
	-- Capture point & Defend VIP: stay STRICTLY inside the circle while actively casting & melee/ranged fighting mobs!
	local function pt_done(npc)
		if NPC.HasModifier(npc, "modifier_dark_carnival_teleport_then_delete") then return true end
		if NPC.HasModifier(npc, "modifier_dark_carnival_capture_point_complete") then return true end
		for mi = 0, 10 do
			local m = NPC.GetModifierByIndex(npc, mi)
			if not m then break end
			local mn = (Modifier.GetName(m) or ""):lower()
			if mn:find("complete", 1, true) or mn:find("captured", 1, true) then return true end
		end
		return false
	end
	local cap_list = alive_named(OPT .. "capture_point")
	if #cap_list == 0 then
		-- Act 2 fallback: match variant capture / control point unit or thinker names
		for _, npc in ipairs(__world.npcs()) do
			if Entity.IsAlive(npc) and not Entity.IsDormant(npc) and not NPC.IsHero(npc) then
				local nm = (NPC.GetUnitName(npc) or ""):lower()
				if nm:find("dark_carnival", 1, true) and (nm:find("capture", 1, true) or nm:find("control_point", 1, true) or nm:find("defend_point", 1, true)) then
					cap_list[#cap_list + 1] = npc
				elseif nm == "npc_dota_thinker" then
					local fm = (first_modifier(npc) or ""):lower()
					if fm:find("capture_point", 1, true) and not fm:find("complete", 1, true) then
						cap_list[#cap_list + 1] = npc
					end
				end
			end
		end
	end
	local cap_pt = closest(hero, cap_list, pt_done)
	if cap_pt then
		local cp = Entity.GetAbsOrigin(cap_pt)
		local role = spot.ring_role(hero, cp, 155)
		if role == "peel" then
			local pe = ui.fight:Get() and fight.enemies(hero, pos, 950) or {}
			if #pe > 0 then
				combat_step(hero, pe, cp, 1.35)
			else
				objective_walk(hero, cp, 145, {circle_hold = true, hold_r = 155, center_r = 65})
			end
			set_task("optional", "peel")
			return true
		elseif role == "guard" then
			return spot.guard_perimeter(hero, cp, 240, 520, "guard")
		end
		objective_walk(hero, cp, 145, {circle_hold = true, hold_r = 155, center_r = 65})
		set_task("optional", "capture")
		return true
	end
	local def_pt = closest(hero, alive_named(OPT .. "defend_vip"), pt_done)
	if def_pt then
		local dp = Entity.GetAbsOrigin(def_pt)
		local role = spot.ring_role(hero, dp, 225)
		if role == "peel" then
			local pe = ui.fight:Get() and fight.enemies(hero, pos, 950) or {}
			if #pe > 0 then
				combat_step(hero, pe, dp, 1.4)
			else
				objective_walk(hero, dp, 210, {circle_hold = true, hold_r = 225, center_r = 95})
			end
			set_task("optional", "peel")
			return true
		elseif role == "guard" then
			return spot.guard_perimeter(hero, dp, 280, 560, "guard")
		end
		objective_walk(hero, dp, 210, {circle_hold = true, hold_r = 225, center_r = 95})
		set_task("optional", "defend")
		return true
	end
	-- Escort: walk right up and interact with the VIP to actually link them, then lead them along
	-- the walkable A* path to each crystal/gem (checking explicit unit names, Act 2 wildcard names,
	-- remembered positions of dormant crystals, direction hints, and arena exploration so we never go AFK!).
	local vip = closest(hero, alive_named(OPT .. "escort_vip"), function(npc) return NPC.HasModifier(npc, "modifier_dark_carnival_teleport_then_delete") end)
	if vip and not NPC.HasModifier(vip, "modifier_dark_carnival_retrieval_vip") then
		set_task("optional", "escort")
		local t_esc = now()
		local vpos = Entity.GetAbsOrigin(vip)
		local d = (vpos - pos):Length2D()
		run.escort_rocks = run.escort_rocks or {}

		-- 1) Record any visible/known escort crystal/gem units (including Act 2 variants)
		local rock_npc, rock_pos, rock_d = nil, nil, math.huge
		for _, npc in ipairs(__world.npcs()) do
			if npc ~= vip and Entity.IsAlive(npc) then
				local nm = (NPC.GetUnitName(npc) or ""):lower()
				if not NPC.HasModifier(npc, "modifier_dark_carnival_teleport_then_delete") then
					local is_rock = nm == (OPT .. "escort_crystal")
						or nm == (OPT .. "retrieval_object")
						or (nm:find("dark_carnival", 1, true) and (
							(nm:find("escort", 1, true) and not nm:find("vip", 1, true))
							or nm:find("crystal", 1, true)
							or nm:find("escort_gem", 1, true)
							or nm:find("gem_node", 1, true)
							or nm:find("shard", 1, true)
							or nm:find("mineral", 1, true)
							or nm:find("ore_node", 1, true)
						))
					if is_rock then
						local idx = Entity.GetIndex(npc)
						local ro = Entity.GetAbsOrigin(npc)
						if ro and (math.abs(ro.x) > 1 or math.abs(ro.y) > 1) then
							run.escort_rocks[idx] = {npc = npc, pos = ro, seen = t_esc}
						end
					end
				end
			end
		end
		-- Prune destroyed/completed crystal entries and pick nearest active crystal to the VIP
		for idx, rec in pairs(run.escort_rocks) do
			local ent = rec.npc
			local valid = ent and Entity.IsEntity(ent) and Entity.IsAlive(ent)
				and not NPC.HasModifier(ent, "modifier_dark_carnival_teleport_then_delete")
			if not valid then
				run.escort_rocks[idx] = nil
			else
				if not Entity.IsDormant(ent) then
					rec.pos = Entity.GetAbsOrigin(ent)
					rec.seen = t_esc
				elseif (rec.pos - pos):Length2D() < 420 and t_esc - (rec.seen or 0) > 2.5 then
					-- We walked right over a stale dormant spot and nothing is there anymore
					run.escort_rocks[idx] = nil
					valid = false
				end
				if valid then
					local rd = (rec.pos - vpos):Length2D()
					if rd < rock_d then rock_npc, rock_pos, rock_d = ent, rec.pos, rd end
				end
			end
		end
		-- Fallback: active server direction hint that points away from the VIP and exit door
		if not rock_pos and run.hints then
			local ex = exit_spot(hero)
			local hd_best = math.huge
			for _, h in pairs(run.hints) do
				local hp_pos = h.pos
				if h.entindex and h.entindex > 0 then
					local he = Entity.Get(h.entindex)
					if he and Entity.IsEntity(he) and Entity.IsAlive(he) then hp_pos = Entity.GetAbsOrigin(he) end
				end
				if hp_pos and (math.abs(hp_pos.x) > 1 or math.abs(hp_pos.y) > 1) then
					local dv = (hp_pos - vpos):Length2D()
					local de = ex and (hp_pos - ex):Length2D() or 9999
					if dv > 240 and de > 280 and dv < hd_best then
						rock_pos, rock_d, hd_best = hp_pos, dv, dv
					end
				end
			end
		end

		-- Check if VIP currently has a follow/linked/escort modifier or is actively moving
		local vip_has_follow = false
		local vip_moving = NPC.IsRunning(vip)
		local vip_attacking = NPC.IsAttacking(vip)
		for mi = 0, 12 do
			local m = NPC.GetModifierByIndex(vip, mi)
			if not m then break end
			local mn = (Modifier.GetName(m) or ""):lower()
			if mn:find("follow", 1, true) or mn:find("lead", 1, true) or mn:find("tether", 1, true) or mn:find("escort_active", 1, true) then
				vip_has_follow = true
				break
			end
		end
		-- Check if a teammate is already tightly leading the VIP away from us
		local ally_leading = false
		for _, u in ipairs(Heroes.InRadius(vpos, 240, Entity.GetTeamNum(hero), Enum.TeamType.TEAM_FRIEND, true, true) or {}) do
			if u ~= hero and Entity.IsAlive(u) and not NPC.IsIllusion(u) and (Entity.GetAbsOrigin(u) - vpos):Length2D() + 60 < d then
				ally_leading = true
				break
			end
		end

		-- Only mark VIP as linked after we actually reached interact range (<= 175u) or VIP started following
		local leading = run.escort_vip == vip and (t_esc - (run.escort_since or 0) < 90)
		if not leading and (vip_has_follow and d <= 360) then
			run.escort_vip, run.escort_since = vip, t_esc
			leading = true
		end
		-- Verify the VIP is actually moving with us; if stuck idle > 3.2s while we stand 180..360u ahead, re-click VIP
		local ew = run.escort_watch
		if not ew or ew.vip ~= vip then
			ew = {vip = vip, vx = vpos.x, vy = vpos.y, t = t_esc, reclicks = 0}
			run.escort_watch = ew
		elseif math.sqrt((vpos.x - ew.vx) ^ 2 + (vpos.y - ew.vy) ^ 2) > 45 or vip_moving or vip_attacking then
			ew.vx, ew.vy, ew.t, ew.reclicks = vpos.x, vpos.y, t_esc, 0
			if d <= 420 and not ally_leading then
				run.escort_vip, run.escort_since = vip, t_esc
				leading = true
			end
		elseif leading and not ally_leading and d > 195 and (not rock_pos or rock_d > 275) and t_esc - ew.t > 4.2 then
			ew.t = t_esc
			ew.reclicks = (ew.reclicks or 0) + 1
			if ew.reclicks <= 3 then
				run.escort_vip = nil
				run.escort_waiting = nil
				leading = false
				log("escort: VIP stayed idle, re-clicking to lead")
			elseif ew.reclicks >= 6 then
				-- After a ~12s breather, retry linking once again instead of giving up permanently
				ew.reclicks = 0
				run.escort_vip = nil
				run.escort_waiting = nil
				leading = false
				log("escort: cooldown elapsed, retrying VIP interact")
			end
		end

		-- Party role split on VIP escort: closest 2 healthy heroes lead/tether the VIP while the other 1-2 sweep mobs ahead/around!
		if (not ui.party_roles or ui.party_roles:Get()) and d > 220 then
			local esc_allies = spot.party_allies(hero, vpos, 1150)
			if #esc_allies >= 3 then
				table.sort(esc_allies, function(a, b)
					local da = (a.pos - vpos):Length2D() + (a.hp < 0.40 and 800 or 0)
					local db = (b.pos - vpos):Length2D() + (b.hp < 0.40 and 800 or 0)
					if math.abs(da - db) > 25 then return da < db end
					return a.id < b.id
				end)
				local my_id = Entity.GetIndex(hero)
				if esc_allies[1].id ~= my_id and esc_allies[2].id ~= my_id then
					local anchor = vpos
					if rock_pos and rock_d > 300 then
						local rx, ry = rock_pos.x - vpos.x, rock_pos.y - vpos.y
						local rl = math.max(1, math.sqrt(rx * rx + ry * ry))
						anchor = Vector(vpos.x + rx / rl * math.min(340, rl * 0.5), vpos.y + ry / rl * math.min(340, rl * 0.5), pos.z)
					end
					return spot.guard_perimeter(hero, anchor, 230, 520, "escort guard")
				end
			end
		end

		-- Link with VIP if unlinked
		if not leading then
			if d <= 185 then
				run.escort_vip, run.escort_since, run.escort_waiting = vip, t_esc, nil
				ew.vx, ew.vy, ew.t = vpos.x, vpos.y, t_esc
				talk_to(vip)
				return true
			end
			if d > 280 and ui.fight:Get() and #fight.enemies(hero, pos, 700) > 0 then
				objective_walk(hero, vpos, 165, {smooth_walk = true, pull = 2.0})
			else
				talk_to(vip)
			end
			return true
		end
		-- Smooth hysteresis tether (eliminates 100cm -> stop -> 30cm -> stop micro-jitter!):
		-- only pause to let VIP catch up once >500u ahead, and resume walking smoothly at <=340u!
		if d > 500 then
			run.escort_waiting = true
		elseif d <= 340 then
			run.escort_waiting = nil
		end
		if run.escort_waiting then
			if d > 580 or not vip_moving then
				-- Truly too far or VIP stopped: step back toward VIP smoothly
				objective_walk(hero, vpos, 260, {smooth_walk = true, pull = 2.0})
			else
				-- VIP is actively running toward us: hold position cleanly & fight nearby mobs instead of oscillating!
				local units = ui.fight:Get() and fight.enemies(hero, pos, 850) or {}
				if #units > 0 then
					objective_walk(hero, pos, 180, {circle_hold = true, hold_r = 180, center_r = 80})
				end
			end
			return true
		end

		-- 2) Lead the VIP to the nearest crystal with a LONG smooth lookahead (click far down the A* path,
		-- NEVER `vpos + 280u` right in front of the hero's feet, so the hero walks continuously without stops!)
		if rock_pos then
			run.escort_roam = nil
			if rock_d > 225 then
				local wp = waypoint(pos, rock_pos)
				local dx, dy = wp.x - pos.x, wp.y - pos.y
				local len = math.sqrt(dx * dx + dy * dy)
				local lead_pt = rock_pos
				if len > 120 and (wp - rock_pos):Length2D() > 140 then
					lead_pt = wp
				elseif len > 720 then
					local cand = Vector(pos.x + dx / len * 680, pos.y + dy / len * 680, pos.z)
					if GridNav.IsTraversable(cand) then lead_pt = cand end
				end
				objective_walk(hero, lead_pt, 120, {smooth_walk = true, pull = 2.1, fight_r = 750})
				return true
			end
			-- VIP is at the crystal mining/hitting it: help attack if hostile, otherwise defend VIP inside a ring!
			if rock_npc and not Entity.IsSameTeam(hero, rock_npc)
				and not NPC.HasState(rock_npc, Enum.ModifierState.MODIFIER_STATE_INVULNERABLE or 8)
				and ui.fight:Get() and #fight.enemies(hero, pos, 420) == 0 then
				attack(rock_npc)
			else
				objective_walk(hero, vpos, 220, {circle_hold = true, hold_r = 240, center_r = 110})
			end
			return true
		end

		-- 3) No crystal visible yet (hidden in fog of war): roam smoothly in big arcs while keeping VIP tethered
		local roam = run.escort_roam
		if roam and (t_esc >= roam.until_t or (roam.pos - pos):Length2D() < 180) then
			roam = nil
			run.escort_roam = nil
		end
		if not roam then
			local ang_idx = ((run.escort_roam_i or 0) % 8)
			run.escort_roam_i = ang_idx + 1
			local best_p = nil
			for step_i = 0, 7 do
				local a = ((ang_idx + step_i) % 8) * 0.78539816
				for _, rr in ipairs({920, 680, 480}) do
					local cand = Vector(vpos.x + math.cos(a) * rr, vpos.y + math.sin(a) * rr, vpos.z)
					if GridNav.IsTraversable(cand) then
						best_p = cand
						break
					end
				end
				if best_p then break end
			end
			if best_p then
				roam = {pos = best_p, until_t = t_esc + 7.5}
				run.escort_roam = roam
			end
		end
		if roam then
			objective_walk(hero, roam.pos, 140, {smooth_walk = true, pull = 2.0, fight_r = 750})
			return true
		end
		objective_walk(hero, vpos, 220, {circle_hold = true, hold_r = 220, center_r = 95})
		return true
	end
	return false
end
--#endregion

