--#region Sideshows
-- Bonus rounds. Their props aren't in the mode's unit files, so with the debug log on every
-- sideshow logs what is on the field.
local side = {
	next_scan = 0,
	hazards = {},   -- [idx] = {pos=Vec, r=num, expires=t, name=str, entity=ent, ent_id=id}
	rewards = {},   -- [idx] = {pos=Vec, land_pos=Vec, val=num, expires=t, name=str, entity=ent, ent_id=id, is_globe_drop=bool, bad=bool}
	pads = {},      -- [idx] = {pos=Vec, expires=t, name=str}
	projs = {},     -- [handle] = {x,y,vx,vy,t,life}
	seen_fx = {},   -- one-shot debug log of unique bonus particle names
	pick_ents = {},
	prop_ents = {},
	globe = {enc = nil, center = nil, min_x = 0, max_x = 0, min_y = 0, max_y = 0, safe_r = 680, grid_ok = true, mounted_cal = false, prev_pos = nil, prev_t = 0, vel_x = 0, vel_y = 0, wind_x = 0, wind_y = 0, cmd_dx = 0, cmd_dy = 0, cmd_t = 0, logged = false, mount_flip = 0},
	cannon_ready_since = nil,
	rope_still_since = nil,
	rope_last_pos = nil,
	mbox_ready_since = nil,
	live_enc = nil, -- encounter whose first reward particle was seen; marks the round as live
}

function side.reset_fx()
	side.hazards, side.rewards, side.pads, side.projs, side.seen_fx = {}, {}, {}, {}, {}
	side.pick_ents, side.prop_ents, side.next_ent_scan = {}, {}, 0
	side.cannon_ready_since, side.rope_still_since, side.rope_last_pos, side.mbox_ready_since = nil, nil, nil, nil
	side.cannon_open, side.cannon_mounted, side.cannon_done, side.globe_done, side.uni_done, side.rope_done, side.brawl_done = false, false, false, false, false, false, false
	side.cannon_was_ready, side.cannon_ready_pos, side.cannon_ready_last_t, side.cannon_prev_pos = false, nil, nil, nil
	side.cannon_click_t, side.cannon_try, side.cannon_tgt, side.cannon_bad, side.cannon_mount_id, side.cannon_mount_since, side.cannon_diag_logged = 0, 0, nil, {}, nil, nil, false
	side.uni_open, side.uni_was_ready, side.uni_ready_pos, side.uni_ready_last_t, side.uni_prev_pos = false, false, nil, nil, nil
	side.uni_bad, side.uni_tgt, side.uni_mount_id, side.uni_mount_since, side.uni_mount_flip = {}, nil, nil, nil, 0
	side.post_loot_since, side.uni_exit_open_t, side.uni_exit_pos, side.uni_exit_still_t = nil, nil, nil, nil
	side.live_enc = nil
	side.mbox_tries, side.mbox_bad, side.mbox_pos, side.mbox_last_move, side.mbox_saw_move = nil, nil, nil, nil, nil
	side.mbox_started, side.mbox_saw_boxes, side.mbox_done, side.mbox_wait, side.mbox_mode, side.mbox_saw_spell, side.mbox_spell_has_charges = false, false, false, nil, nil, false, false
	run.rope_fresh = true
	run.had_crystal_at, run.crystal_yield_until = nil, nil
	run.mbox_picking = false
	shared.mbox_pick_phase = nil
	shared.selfplay_mystery_until = nil
	shared.in_mystery_round = nil
	side.globe = {enc = nil, center = nil, min_x = 0, max_x = 0, min_y = 0, max_y = 0, safe_r = 680, grid_ok = true, mounted_cal = false, prev_pos = nil, prev_t = 0, vel_x = 0, vel_y = 0, wind_x = 0, wind_y = 0, cmd_dx = 0, cmd_dy = 0, cmd_t = 0, logged = false, mount_flip = 0, open = false, mounted_ever = false, was_ready = false, ready_pos = nil, ready_last_t = nil, prev_scan_pos = nil, bad_mounts = {}, tgt = nil, mount_id = nil, mount_since = nil}
end
run.side_reset = side.reset_fx
run.mbox_on_notif = function(nt)
	side.mbox_started = true
	if nt == 18 then
		side.mbox_done = false
		side.mbox_wait, side.mbox_tries, side.mbox_bad = nil, nil, nil
	elseif nt == 7 then
		side.mbox_done = false
		side.mbox_wait = nil
	end
end

local function side_resolve_ent(ent, id)
	if ent and Entity.IsEntity and Entity.IsEntity(ent) and Entities.Contains(ent) then
		return ent
	end
	if id and math.tointeger(id) == id and id >= 0 and id < 32768 and Entity.Get then
		local ok, e = pcall(Entity.Get, id)
		if ok and e and Entity.IsEntity(e) and Entities.Contains(e) and Entity.GetIndex(e) == id then
			return e
		end
	end
	return nil
end

local function side_ent_pos(entry)
	if not entry then return nil end
	local e = side_resolve_ent(entry.entity, entry.ent_id)
	if e and not Entity.IsDormant(e) then
		entry.entity = e
		local ok, o = pcall(Entity.GetAbsOrigin, e)
		if ok and o and (o.x ~= 0 or o.y ~= 0) and o:Length() < math.huge then
			return o
		end
	end
	if entry.land_pos then return entry.land_pos end
	return entry.pos
end

local function side_is_globe_drop_fx(nm)
	return nm:find("rolling_globe_drop", 1, true) ~= nil
		or nm:find("globe_drop", 1, true) ~= nil
		or nm:find("globe_prize", 1, true) ~= nil
		or nm:find("globe_reward", 1, true) ~= nil
		or nm:find("globe_pickup", 1, true) ~= nil
end

local function side_is_reward_fx(nm)
	if side_is_globe_drop_fx(nm) then return true end
	return nm:find("coin", 1, true) ~= nil or nm:find("tome", 1, true) ~= nil
		or nm:find("life_pickup", 1, true) ~= nil or nm:find("gold_pickup", 1, true) ~= nil
		or nm:find("gold_bag", 1, true) ~= nil or nm:find("bag_of_gold", 1, true) ~= nil
		or nm:find("xp_pickup", 1, true) ~= nil or nm:find("attribute_tome", 1, true) ~= nil
		or nm:find("jackpot", 1, true) ~= nil or nm:find("prize", 1, true) ~= nil
		or nm:find("reward", 1, true) ~= nil or nm:find("treasure", 1, true) ~= nil
		or nm:find("loot_drop", 1, true) ~= nil or nm:find("bonus_drop", 1, true) ~= nil
		or nm:find("star_pickup", 1, true) ~= nil or nm:find("candy", 1, true) ~= nil
		or (nm:find("pickup", 1, true) ~= nil and not nm:find("bomb", 1, true) and not nm:find("hazard", 1, true))
end

local function side_decode_globe_cp2(v)
	-- Matches Valve's rolling_globe_drop.vpcf CP2 encoding (same particle used in Mystery Box):
	-- (0, 0.7)=150 gold, (0, 1.5)=500 gold, (1, *)=XP/small prize, (2, 1)=+3 stats tome, (3, 1)=extra life
	if not v then return 50, nil, false end
	local x, y = v.x, v.y
	if math.abs(x - 3) < 0.08 then return 180, "life", false end
	if math.abs(x - 2) < 0.08 then return 135, "tome+3", false end
	if math.abs(x) < 0.08 and y >= 1.2 then return 120, "gold500", false end
	if math.abs(x) < 0.08 and y >= 0.3 then return 72, "gold150", false end
	if math.abs(x - 1) < 0.08 then return 60, "drop_xp", false end
	if x < -0.1 or x > 3.5 then return 0, "unknown_cp2", true end
	return 52, "globe_drop", false
end

function side.on_particle_create(data)
	if not (data and data.index) then return end
	local nm = ((data.fullName or data.name) or ""):lower()
	if nm == "" then return end
	local t = now()
	local enc = run.encounter or ""
	-- Track glowing start pads / pressure plates in airlocks and bonus pre-start
	if run.in_airlock or enc:find("^bonus_") then
		if nm:find("pressure_plate", 1, true) or nm:find("start_pad", 1, true) or nm:find("ready_pad", 1, true)
			or nm:find("press_button", 1, true) or (nm:find("dark_carnival", 1, true) and (nm:find("button", 1, true) or nm:find("plate", 1, true) or nm:find("pad", 1, true))) then
			side.pads[data.index] = {pos = data.position or nil, expires = t + 30, name = nm}
			return
		end
	end
	local is_gdrop = side_is_globe_drop_fx(nm)
	if enc == "bonus_player_battle" or enc == "bonus_mystery_box" then return end
	if not enc:find("^bonus_") and not (is_gdrop and not run.in_airlock) then return end
	if ui.debug:Get() and not side.seen_fx[nm] then
		side.seen_fx[nm] = true
		log("bonus fx", enc, nm)
	end
	local ent = side_resolve_ent(data.entity, data.entity_id) or side_resolve_ent(data.entityForModifiers, data.entity_for_modifiers_id)
	local eid = data.entity_id or data.entity_for_modifiers_id
	local init_pos = (data.position and (data.position.x ~= 0 or data.position.y ~= 0)) and Vector(data.position.x, data.position.y, data.position.z) or nil
	-- Track minigame reward particles (including Valve's rolling_globe_drop.vpcf!)
	if side_is_reward_fx(nm) and not nm:find("bomb", 1, true) and not nm:find("hazard", 1, true) and not nm:find("trap", 1, true) then
		local val = nm:find("life", 1, true) and 170
			or (nm:find("tome", 1, true) and 125
			or ((nm:find("gold_bag", 1, true) or nm:find("bag_of_gold", 1, true) or nm:find("jackpot", 1, true)) and 95
			or (is_gdrop and 65 or (nm:find("gold", 1, true) and 60 or 40))))
		side.rewards[data.index] = {
			pos = init_pos, land_pos = nil, val = val,
			expires = t + (is_gdrop and 35 or 18),
			name = nm, entity = ent, ent_id = eid,
			is_globe_drop = is_gdrop, bad = false,
		}
		-- first reward particle of this encounter => the round is live (used to skip pre-open behavior)
		side.live_enc = enc
		return
	end
	-- Track bomb / meteor / ground-warning / AoE hazard particles in rolling globe / unicycle / bonus rooms
	if nm:find("bomb", 1, true) or nm:find("meteor", 1, true) or nm:find("warning", 1, true)
		or nm:find("telegraph", 1, true) or nm:find("target_ground", 1, true) or nm:find("ground_marker", 1, true)
		or nm:find("marker_red", 1, true) or nm:find("danger", 1, true) or nm:find("explosion", 1, true)
		or nm:find("anvil", 1, true) or nm:find("aoe_indicator", 1, true) or nm:find("hazard", 1, true)
		or nm:find("ring_red", 1, true) or nm:find("fire_patch", 1, true) or nm:find("lava", 1, true)
		or nm:find("spike", 1, true) or nm:find("mine", 1, true) or nm:find("saw", 1, true)
		or nm:find("pie_splat", 1, true) or nm:find("banana", 1, true) or nm:find("whoopee", 1, true) then
		if not nm:find("wind", 1, true) and not nm:find("dust", 1, true) and not nm:find("confetti", 1, true)
			and not nm:find("green", 1, true) and not nm:find("arrow", 1, true) and not nm:find("drop", 1, true) then
			side.hazards[data.index] = {pos = init_pos, r = 190, expires = t + 3.2, name = nm, entity = ent, ent_id = eid}
		end
	end
end

function side.on_particle_update(data)
	if not (data and data.index and data.position) then return end
	local cp = data.controlPoint
	if cp ~= nil and cp ~= 0 and cp ~= 1 and cp ~= 2 then return end
	local p = data.position
	local h = side.hazards[data.index]
	if h then
		if p.x == 0 and p.y == 0 and p.z == 0 then return end
		if cp == 1 and p.x > 60 and p.x < 520 and p.y == 0 and p.z == 0 then
			h.r = math.max(125, math.min(340, p.x))
		elseif cp == 0 or not h.pos then
			h.pos = Vector(p.x, p.y, p.z)
		end
		return
	end
	local rw = side.rewards[data.index]
	if rw then
		if cp == 2 and rw.is_globe_drop then
			local val, lbl, bad = side_decode_globe_cp2(p)
			rw.val, rw.bad = val, bad
			if lbl then rw.name = "globe_drop:" .. lbl end
			if ui.debug:Get() and bad then
				log("globe drop unknown cp2", string.format("x=%.2f y=%.2f z=%.2f", p.x, p.y, p.z))
			end
			return
		end
		if p.x == 0 and p.y == 0 and p.z == 0 then return end
		if cp == 0 then
			rw.pos = Vector(p.x, p.y, p.z)
			rw.expires = now() + (rw.is_globe_drop and 35 or 18)
		elseif cp == 1 and rw.is_globe_drop then
			-- In rolling_globe_drop.vpcf, CP1 can hold the world landing point (far from 0,0)
			if math.abs(p.x) > 120 or math.abs(p.y) > 120 then
				rw.land_pos = Vector(p.x, p.y, p.z)
			end
		elseif not rw.pos and cp ~= 2 then
			rw.pos = Vector(p.x, p.y, p.z)
		end
		return
	end
	if p.x == 0 and p.y == 0 and p.z == 0 then return end
	local pd = side.pads[data.index]
	if pd and (cp == 0 or not pd.pos) then pd.pos = Vector(p.x, p.y, p.z) end
end

function side.on_particle_update_ent(data)
	if not (data and data.index) then return end
	if data.controlPoint ~= nil and data.controlPoint ~= 0 then return end
	local entry = side.rewards[data.index] or side.hazards[data.index]
	if not entry then return end
	local e = side_resolve_ent(data.entity, data.entIdx or data.entity_id)
	if e then
		entry.entity = e
		entry.ent_id = Entity.GetIndex(e)
	elseif data.entIdx or data.entity_id then
		entry.ent_id = data.entIdx or data.entity_id
	end
end

function side.on_entity_destroy(ent)
	if not ent then return end
	for k, v in pairs(side.rewards) do
		if v.entity == ent then side.rewards[k] = nil end
	end
	for k, v in pairs(side.hazards) do
		if v.entity == ent then side.hazards[k] = nil end
	end
end

function side.on_particle_destroy(data)
	if not (data and data.index) then return end
	side.hazards[data.index] = nil
	side.rewards[data.index] = nil
	side.pads[data.index] = nil
end

function side.prune_fx(t)
	for k, v in pairs(side.hazards) do if t > v.expires then side.hazards[k] = nil end end
	for k, v in pairs(side.rewards) do if t > v.expires then side.rewards[k] = nil end end
	for k, v in pairs(side.pads) do if t > v.expires then side.pads[k] = nil end end
	for k, v in pairs(side.projs) do if t - v.t > v.life then side.projs[k] = nil end end
end

-- Cached 0.30s: building the lowered modifier-name string per NPC per frame was one of the biggest FPS sinks.
side.mods_cache = side.mods_cache or {n = 0}
function side.all_mods_str(npc)
	local t = now()
	local key = Entity.GetIndex and Entity.GetIndex(npc) or tostring(npc)
	local cache = side.mods_cache
	local hit = cache[key]
	if hit and hit.e == npc and t < hit.until_t then return hit.s end
	local ok, ms = pcall(NPC.GetModifiers, npc)
	local s = ""
	if ok and ms then
		local out = {}
		for _, m in ipairs(ms) do
			local mn = Modifier.GetName(m)
			if mn and mn ~= "" then out[#out + 1] = mn:lower() end
		end
		s = table.concat(out, " ")
	end
	cache[key] = {s = s, e = npc, until_t = t + 0.30}
	cache.n = (cache.n or 0) + 1
	if cache.n > 420 then side.mods_cache = {n = 0} end
	return s
end

function side.is_hazard_str(s)
	if not s or s == "" then return false end
	if s:find("rolling_globe_drop", 1, true) or s:find("globe_drop", 1, true)
		or s:find("coin", 1, true) or s:find("tome", 1, true) or s:find("life_pickup", 1, true)
		or s:find("gold_bag", 1, true) or s:find("bag_of_gold", 1, true) or s:find("xp_pickup", 1, true)
		or s:find("reward", 1, true) or s:find("prize", 1, true) or s:find("shield", 1, true)
		or s:find("boost", 1, true) or s:find("speed_pad", 1, true) or s:find("checkpoint", 1, true) then
		return false
	end
	return s:find("banana", 1, true) ~= nil or s:find("peel", 1, true) ~= nil
		or s:find("slip", 1, true) ~= nil or s:find("trip_", 1, true) ~= nil
		or s:find("bomb", 1, true) ~= nil
		or s:find("barrel", 1, true) ~= nil or s:find("cone", 1, true) ~= nil
		or s:find("spike", 1, true) ~= nil or s:find("mine", 1, true) ~= nil
		or s:find("trap", 1, true) ~= nil or s:find("hazard", 1, true) ~= nil
		or s:find("pie_splat", 1, true) ~= nil or s:find("pie_", 1, true) ~= nil
		or s:find("oil", 1, true) ~= nil or s:find("slime", 1, true) ~= nil
		or s:find("puddle", 1, true) ~= nil or s:find("saw", 1, true) ~= nil
		or s:find("wheel", 1, true) ~= nil or s:find("meteor", 1, true) ~= nil
		or s:find("anvil", 1, true) ~= nil or s:find("obstacle", 1, true) ~= nil
		or s:find("danger", 1, true) ~= nil or s:find("warning", 1, true) ~= nil
		or s:find("explod", 1, true) ~= nil or s:find("fire_", 1, true) ~= nil
		or s:find("lava", 1, true) ~= nil or s:find("poison", 1, true) ~= nil
		or s:find("laser", 1, true) ~= nil or s:find("stun", 1, true) ~= nil
		or s:find("boulder", 1, true) ~= nil or s:find("rock_", 1, true) ~= nil
		or s:find("dummy_block", 1, true) ~= nil or s:find("barricade", 1, true) ~= nil
		or s:find("bumper", 1, true) ~= nil or s:find("hay_bale", 1, true) ~= nil
		or s:find("mud", 1, true) ~= nil or s:find("red_ring", 1, true) ~= nil
		or s:find("whoopee", 1, true) ~= nil or s:find("skull", 1, true) ~= nil
		or s:find("curse", 1, true) ~= nil
end

function side.reward_value(s)
	if not s or s == "" then return 0 end
	if side.is_hazard_str(s) then return 0 end
	if s:find("life", 1, true) or s:find("aegis", 1, true) or s:find("heart", 1, true) then return 165 end
	if s:find("tome", 1, true) or s:find("attribute", 1, true) or s:find("book", 1, true) then return 125 end
	if s:find("jackpot", 1, true) or s:find("chest", 1, true) or s:find("big_coin", 1, true) or s:find("mega", 1, true) or s:find("treasure", 1, true) or s:find("cheese", 1, true) then return 105 end
	if s:find("gold_bag", 1, true) or s:find("bag_of_gold", 1, true) or s:find("big_gold", 1, true) then return 95 end
	if s:find("rolling_globe_drop", 1, true) or s:find("globe_drop", 1, true) then return 72 end
	if s:find("gold", 1, true) or s:find("star", 1, true) or s:find("gem", 1, true) or s:find("ticket", 1, true) or s:find("crown", 1, true) or s:find("trophy", 1, true) or s:find("cog", 1, true) then return 62 end
	if s:find("xp_pickup", 1, true) or s:find("_xp", 1, true) or s:find("xp_", 1, true) or s:find("wisdom", 1, true) or s:find("rune", 1, true) then return 55 end
	if s:find("boost", 1, true) or s:find("turbo", 1, true) or s:find("speed_pad", 1, true) or s:find("magnet", 1, true) or s:find("shield_pick", 1, true) then return 46 end
	if s:find("coin", 1, true) or s:find("ring", 1, true) or s:find("pickup", 1, true) or s:find("candy", 1, true) or s:find("prize", 1, true) or s:find("reward", 1, true) or s:find("loot", 1, true) or s:find("gift", 1, true) or s:find("present", 1, true) or s:find("bag", 1, true) or s:find("_drop", 1, true) or s:find("checkpoint", 1, true) then return 42 end
	return 0
end

local function side_add_reward(rewards, o, val, tag)
	if not o or val <= 0 then return end
	-- Deduplicate particle + entity for the same pickup within 65u, keeping highest value
	for _, r in ipairs(rewards) do
		local dx, dy = r.pos.x - o.x, r.pos.y - o.y
		if dx * dx + dy * dy <= 65 * 65 then
			if val > r.val then r.val, r.tag, r.pos = val, tag, o end
			return
		end
	end
	rewards[#rewards + 1] = {pos = o, val = val, tag = tag}
end

function side.scan_pickups_and_hazards(hero, pos, max_r)
	local t = now()
	-- Short-lived reuse of the previous scan (position-and-encounter bound): halves the per-frame NPC sweep cost.
	local sc = side.scan_cache
	if sc and (t - sc.t) < 0.12 and (pos.x - sc.px) ^ 2 + (pos.y - sc.py) ^ 2 < 70 * 70
		and sc.enc == (run.encounter or "") and sc.max_r == max_r then
		-- shallow copies so callers can append safely without polluting the cached tables
		local rw2, hz2 = {}, {}
		for i = 1, #sc.rewards do rw2[i] = sc.rewards[i] end
		for i = 1, #sc.hazards do hz2[i] = sc.hazards[i] end
		return rw2, hz2
	end
	side.prune_fx(t)
	local rewards, hazards = {}, {}
	local team = Entity.GetTeamNum(hero)
	local enc = (run.encounter or ""):lower()
	local is_globe_enc = enc:find("globe", 1, true) ~= nil or enc:find("ball", 1, true) ~= nil
	for _, npc in ipairs(__world.npcs()) do
		if npc ~= hero and not NPC.IsHero(npc) and not Entity.IsDormant(npc) then
			local o = Entity.GetAbsOrigin(npc)
			if o and (o - pos):Length2D() <= max_r and math.abs((o.z or pos.z) - pos.z) <= 450 then
				local un = (NPC.GetUnitName(npc) or ""):lower()
				local ms = side.all_mods_str(npc)
				local mdl = ""
				if Entity.GetModelName then
					local ok_m, m_res = pcall(Entity.GetModelName, npc)
					if ok_m and type(m_res) == "string" then mdl = m_res:lower() end
				end
				local both = un .. " " .. ms .. " " .. mdl
				local skip_npc = un:find("shopkeeper", 1, true) or un:find("event_npc", 1, true)
					or un:find("ringmaster_box", 1, true) or un:find("press_button", 1, true)
					or un:find("airlock", 1, true) or un:find("crowd", 1, true) or un:find("audience", 1, true)
				local is_mount_unit = un:find("unicycle", 1, true) or un:find("cannon", 1, true)
					or un:find("balloon", 1, true)
					or ((un:find("globe", 1, true) or un:find("sphere", 1, true) or un:find("ball", 1, true))
						and not un:find("drop", 1, true) and not un:find("pickup", 1, true) and not un:find("bomb", 1, true))
				local rv = (not skip_npc and not is_mount_unit) and side.reward_value(both) or 0
				if rv > 0 then
					side_add_reward(rewards, o, rv, un ~= "" and un or "npc_rw")
				elseif side.is_hazard_str(both) and not is_mount_unit then
					local vx, vy = 0, 0
					if Entity.IsAlive(npc) then
						local _, _, mvx, mvy = fight.motion(npc)
						vx, vy = mvx or 0, mvy or 0
					end
					hazards[#hazards + 1] = {pos = o, vx = vx, vy = vy, r = both:find("bomb", 1, true) and 205 or 150, tag = un}
				elseif not is_globe_enc and Entity.IsAlive(npc) and Entity.GetTeamNum(npc) ~= team
					and un ~= "npc_dota_thinker" and not skip_npc and not is_mount_unit
					and not un:find("drop", 1, true) and not un:find("pickup", 1, true) then
					-- Only treat unknown enemy NPCs as hazards if they aren't harmless passive pickup dummies
					local st_inv = Enum.ModifierState and Enum.ModifierState.MODIFIER_STATE_INVULNERABLE
					local st_uns = Enum.ModifierState and Enum.ModifierState.MODIFIER_STATE_UNSELECTABLE
					local invuln = st_inv ~= nil and NPC.HasState(npc, st_inv)
					local unsel = st_uns ~= nil and NPC.HasState(npc, st_uns)
					if not (invuln and unsel) then
						local _, _, mvx, mvy = fight.motion(npc)
						hazards[#hazards + 1] = {pos = o, vx = mvx or 0, vy = mvy or 0, r = 150, tag = un}
					end
				end
			end
		end
	end
	-- Physical dropped coins / gold bags / tomes / lives / runes / dynamic props (cached 0.25s)
	if t >= (side.next_ent_scan or 0) then
		side.next_ent_scan = t + 0.25
		local plist, props, hprops, mcounts, hmcounts = {}, {}, {}, {}, {}
		for _, e in ipairs(__world.entities()) do
			local cn = Entity.GetClassName(e) or ""
			local lcn = cn:lower()
			if cn == "CDOTA_DarkCarnival_Pickup" or cn == "C_DOTA_DarkCarnival_Pickup"
				or cn == "CDOTA_Item_Physical" or cn == "C_DOTA_Item_Physical"
				or cn == "CDOTA_Item_Rune" or cn == "C_DOTA_Item_Rune"
				or lcn:find("pickup", 1, true) or lcn:find("goldbag", 1, true)
				or lcn:find("globedrop", 1, true) or lcn:find("treasure", 1, true)
				or lcn:find("banana", 1, true) or lcn:find("hazard", 1, true) then
				plist[#plist + 1] = e
			elseif Entity.GetModelName and (cn == "CDynamicProp" or cn == "C_DynamicProp" or cn == "CBaseModelEntity" or cn == "C_BaseModelEntity") and not Entity.IsDormant(e) then
				local ok_m, mn = pcall(Entity.GetModelName, e)
				if ok_m and type(mn) == "string" and mn ~= "" then
					local lmn = mn:lower()
					local is_bg = lmn:find("tree", 1, true) or lmn:find("wall", 1, true)
						or lmn:find("banner", 1, true) or lmn:find("lamp", 1, true)
						or lmn:find("tent", 1, true) or lmn:find("fence", 1, true)
						or lmn:find("bridge", 1, true) or lmn:find("floor", 1, true)
						or lmn:find("gear", 1, true) or lmn:find("arrow", 1, true)
						or lmn:find("crowd", 1, true) or lmn:find("arch", 1, true)
					if not is_bg and (lmn:find("banana", 1, true) or lmn:find("peel", 1, true)
						or lmn:find("bomb", 1, true) or lmn:find("cone", 1, true)
						or lmn:find("whoopee", 1, true) or lmn:find("oil", 1, true)
						or lmn:find("puddle", 1, true) or lmn:find("spike", 1, true)
						or lmn:find("mine", 1, true) or lmn:find("hay_bale", 1, true)
						or lmn:find("pie_splat", 1, true) or lmn:find("barricade", 1, true)) then
						hmcounts[lmn] = (hmcounts[lmn] or 0) + 1
						hprops[#hprops + 1] = {e = e, m = lmn}
					elseif not is_bg and not lmn:find("wheel", 1, true) and side.reward_value(lmn) > 0 then
						mcounts[lmn] = (mcounts[lmn] or 0) + 1
						props[#props + 1] = {e = e, m = lmn}
					end
				end
			end
		end
		-- Reject repetitive background map decorations (>14 copies of same reward prop model, >60 for hazards)
		local filtered_props, filtered_hprops = {}, {}
		for _, pr in ipairs(props) do
			if (mcounts[pr.m] or 0) <= 14 then filtered_props[#filtered_props + 1] = pr end
		end
		for _, hp in ipairs(hprops) do
			if (hmcounts[hp.m] or 0) <= 60 then filtered_hprops[#filtered_hprops + 1] = hp end
		end
		side.pick_ents = plist
		side.prop_ents = filtered_props
		side.haz_props = filtered_hprops
	end
	for _, pe in ipairs(side.pick_ents or {}) do
		if Entities.Contains(pe) and not Entity.IsDormant(pe) then
			local o = Entity.GetAbsOrigin(pe)
			if o and (o - pos):Length2D() <= max_r and math.abs((o.z or pos.z) - pos.z) <= 420 then
				local val, tag = 58, "dc_pickup"
				local cn_l = (Entity.GetClassName(pe) or ""):lower()
				local ok_in, inm = pcall(function()
					if PhysicalItems and PhysicalItems.GetItem then
						local it = PhysicalItems.GetItem(pe)
						if it then return Ability.GetName(it) or "" end
					end
					if Entity.GetModelName then return Entity.GetModelName(pe) or "" end
					return ""
				end)
				local mdl_l = ""
				if Entity.GetModelName then
					local ok_mm, mm = pcall(Entity.GetModelName, pe)
					if ok_mm and type(mm) == "string" then mdl_l = mm:lower() end
				end
				local full_s = cn_l .. " " .. ((ok_in and type(inm) == "string") and inm:lower() or "") .. " " .. mdl_l
				-- CRITICAL: Never classify dropped bananas / peels / traps / bombs as rewards!
				if side.is_hazard_str(full_s) then
					local hr = full_s:find("bomb", 1, true) and 205 or 150
					hazards[#hazards + 1] = {pos = o, vx = 0, vy = 0, r = hr, tag = "haz_pick:" .. full_s:sub(1, 32)}
				else
					if ok_in and type(inm) == "string" and inm ~= "" then
						local rv = side.reward_value(inm:lower())
						if rv > val then val = rv end
						tag = inm:lower()
					end
					side_add_reward(rewards, o, val, tag)
				end
			end
		end
	end
	-- Direct PhysicalItems / Runes APIs (catches dropped bags/tomes/runes even if class name differs)
	if PhysicalItems and PhysicalItems.GetAll then
		local ok_pi, pilist = pcall(PhysicalItems.GetAll)
		if ok_pi and type(pilist) == "table" then
			for _, pi in ipairs(pilist) do
				if pi and not Entity.IsDormant(pi) then
					local o = Entity.GetAbsOrigin(pi)
					if o and (o - pos):Length2D() <= max_r and math.abs((o.z or pos.z) - pos.z) <= 420 then
						local rv, tag, is_hz = 65, "phys_item", false
						local ok_it, it = pcall(function() return PhysicalItems.GetItem and PhysicalItems.GetItem(pi) end)
						local nm = (ok_it and it and (Ability.GetName(it) or ""):lower()) or ""
						local mdl_l = ""
						if Entity.GetModelName then
							local ok_mm, mm = pcall(Entity.GetModelName, pi)
							if ok_mm and type(mm) == "string" then mdl_l = mm:lower() end
						end
						if side.is_hazard_str(nm .. " " .. mdl_l) then
							is_hz = true
						elseif nm ~= "" then
							tag = nm
							local v2 = side.reward_value(nm)
							if v2 > 0 then rv = v2 end
						end
						if is_hz then
							hazards[#hazards + 1] = {pos = o, vx = 0, vy = 0, r = 155, tag = nm ~= "" and nm or "phys_haz"}
						else
							side_add_reward(rewards, o, rv, tag)
						end
					end
				end
			end
		end
	end
	if Runes and Runes.GetAll then
		local ok_rn, rlist = pcall(Runes.GetAll)
		if ok_rn and type(rlist) == "table" then
			for _, rn in ipairs(rlist) do
				if rn and not Entity.IsDormant(rn) then
					local o = Entity.GetAbsOrigin(rn)
					if o and (o - pos):Length2D() <= max_r and math.abs((o.z or pos.z) - pos.z) <= 380 then
						side_add_reward(rewards, o, 68, "rune")
					end
				end
			end
		end
	end
	for _, pr in ipairs(side.prop_ents or {}) do
		if Entities.Contains(pr.e) and not Entity.IsDormant(pr.e) then
			local o = Entity.GetAbsOrigin(pr.e)
			if o and (o - pos):Length2D() <= max_r and math.abs((o.z or pos.z) - pos.z) <= 220 then
				side_add_reward(rewards, o, side.reward_value(pr.m), pr.m)
			end
		end
	end
	for _, hp in ipairs(side.haz_props or {}) do
		if Entities.Contains(hp.e) and not Entity.IsDormant(hp.e) then
			local o = Entity.GetAbsOrigin(hp.e)
			if o and (o - pos):Length2D() <= max_r and math.abs((o.z or pos.z) - pos.z) <= 240 then
				local hr = hp.m:find("bomb", 1, true) and 195 or ((hp.m:find("banana", 1, true) or hp.m:find("peel", 1, true)) and 145 or 130)
				hazards[#hazards + 1] = {pos = o, vx = 0, vy = 0, r = hr, tag = "prop_haz"}
			end
		end
	end
	-- Particle-tracked rewards (incl. rolling_globe_drop.vpcf with live entity position!) & bomb telegraphs
	-- Note: falling sky-drops can have high Z (>650u above planks) while their XY is already the landing spot!
	for _, rw in pairs(side.rewards) do
		if not rw.bad then
			local ro = side_ent_pos(rw)
			local max_dz = rw.is_globe_drop and 3200 or 700
			if ro and (ro - pos):Length2D() <= max_r and math.abs((ro.z or pos.z) - pos.z) <= max_dz then
				side_add_reward(rewards, ro, rw.val or 55, rw.name or "fx_rw")
			end
		end
	end
	for _, hz in pairs(side.hazards) do
		local ho = side_ent_pos(hz)
		if ho and (ho - pos):Length2D() <= max_r then
			hazards[#hazards + 1] = {pos = ho, vx = 0, vy = 0, r = hz.r or 185, tag = hz.name}
		end
	end
	-- Active linear projectiles predicted ahead
	for _, pr in pairs(side.projs) do
		local dt = t - pr.t
		local cx, cy = pr.x + pr.vx * dt, pr.y + pr.vy * dt
		if fight.dist(cx, cy, pos.x, pos.y) <= max_r then
			hazards[#hazards + 1] = {pos = Vector(cx, cy, pos.z), vx = pr.vx, vy = pr.vy, r = 135, tag = "proj"}
		end
	end
	side.scan_cache = {t = t, px = pos.x, py = pos.y, enc = (run.encounter or ""), max_r = max_r, rewards = rewards, hazards = hazards}
	return rewards, hazards
end

function side.find_ability_matching(hero, pats)
	for i = 0, 23 do
		local ab = NPC.GetAbilityByIndex(hero, i)
		if ab and not Ability.IsHidden(ab) and Ability.IsActivated(ab) then
			local an = (Ability.GetName(ab) or ""):lower()
			for _, pat in ipairs(pats) do
				if an:find(pat, 1, true) then return ab, an end
			end
		end
	end
	return nil, nil
end

function side.ray_clear_dist(pos, ux, uy, max_d, step)
	step = step or 60
	local d = step
	while d <= max_d do
		local pt = Vector(pos.x + ux * d, pos.y + uy * d, pos.z)
		if not GridNav.IsTraversable(pt) then return d - step end
		d = d + step
	end
	return max_d
end

local function scan_field(hero)
	local t = now()
	if not ui.debug:Get() or t < side.next_scan then return end
	side.next_scan = t + 6
	local pos = Entity.GetAbsOrigin(hero)
	local seen = {}
	for _, npc in ipairs(__world.npcs()) do
		if npc ~= hero and (Entity.GetAbsOrigin(npc) - pos):Length2D() < 2500 then
			local key = NPC.GetUnitName(npc) .. "/" .. first_modifier(npc)
			seen[key] = (seen[key] or 0) + 1
		end
	end
	local parts = {}
	for key, n in pairs(seen) do parts[#parts + 1] = n .. "x " .. key end
	table.sort(parts)
	log("field", run.encounter, table.concat(parts, ", "))
	local spells = {}
	for i = 0, 23 do
		local ab = NPC.GetAbilityByIndex(hero, i)
		if ab and not Ability.IsHidden(ab) then spells[#spells + 1] = Ability.GetName(ab) end
	end
	log("spells", table.concat(spells, ","))
end

-- Cannonball auto-aim/fire REMOVED: Umbrella's Cannonball Auto Fire owns the shooting.
-- The bot only walks to the cannons and mounts (see sideshow_step).

-- Unicycle Derby autoplay REMOVED: Umbrella now plays the race itself (its built-in autoplay).
-- The bot only WALKS to the minigame (see sideshow_step). Fixed track + coin loop code deleted.

-- Rolling Globe autoplay REMOVED: Umbrella's Rolling Globe Helper plays the globe run.
-- The bot only walks to the globe / start and waits out the round (see sideshow_step).

-- Balance Act: Umbrella's Tightrope Helper plays the rope walk. The bot ONLY walks to the green
-- start pad / into the room pre-start (rope_setup), then waits out the walk without ordering anything.
local rope = {logic = nil, surveyed = false, ready_logged = false, start_seen = nil, curtain_open = nil, on_since = nil, was_ready = nil, ready_pos = nil, ready_last_t = nil, enter_since = nil, prev_scan_pos = nil, open_logged = nil, exit_seen = nil, axis = nil, daggers = {}, last_pos = nil, still_since = nil, logged = {}}
local ROPE_WALKING = "modifier_dark_carnival_walking_tight_rope"
local ROPE_READY = "modifier_dark_carnival_tight_rope_ready"


-- start pad relative to the rope's logic unit, learned from the first walk
local rope_pad_offset

-- Generic sideshow / bonus start-button & pressure-plate helper so Self-Play never sits AFK
-- waiting out the 45-60s lobby timer when a minigame requires every player to step on a start pad.
local sready = {enc = "", started = 0, cur = nil, arrived = nil, clicked = false, tried = {}, still = {}, logged = false}
side.sready = sready

function sready.reset(enc)
	sready.enc = enc or ""
	sready.started = now()
	sready.cur = nil
	sready.arrived = nil
	sready.clicked = false
	sready.tried = {}
	sready.bad_wall = {}
	sready.cooldown = {}
	sready.still = {}
	sready.logged = false
	sready.ref_pos = nil
	sready.holdout_bad = {}
	sready.holdout_cur = nil
	sready.holdout_overlap_since = nil
	sready.holdout_entered_at = nil
end
run.sready_reset = sready.reset

function sready.has_ready_mod(unit, opts)
	if not (unit and Entity.IsAlive(unit)) then return false end
	if opts and opts.rope then
		-- Tight-rope start pads grant ROPE_READY (or PLATE on the launch pad before curtain opens);
		-- ALWAYS ignore stale backstage airlock PLATE and NEVER treat buttons as ready once curtain_open is true!
		if NPC.HasModifier(unit, ROPE_READY) or NPC.HasModifier(unit, ROPE_WALKING) then return true end
		if rope.curtain_open then return false end
		if NPC.HasModifier(unit, PLATE) then
			local upos = Entity.GetAbsOrigin(unit)
			if not upos then return false end
			if plates.is_old_point(upos, 240) then return false end
			if run.stage_start_pos and (upos - run.stage_start_pos):Length2D() < 180
				and (now() - (run.stage_start_at or 0)) < 2.0 then
				return false
			end
			return true
		end
		return false
	end
	if opts and opts.mystery then
		-- Note: modifier_dark_carnival_mystery_box_silence is applied to ALL heroes upon entering the room
		-- (even at the doorway!), so NEVER treat it as standing on a start button!
		-- Only active PLATE (pressure_plate_standing) outside the old backstage airlock buttons counts as ready.
		if NPC.HasModifier(unit, PLATE) then
			local upos = Entity.GetAbsOrigin(unit)
			if not upos then return false end
			if plates.is_old_point(upos, 240) then return false end
			if run.stage_start_pos and (upos - run.stage_start_pos):Length2D() < 180
				and (now() - (run.stage_start_at or 0)) < 2.0 then
				return false
			end
			return true
		end
		return false
	end
	if opts and opts.cannon then
		-- Ignore stale airlock pressure_plate_standing right after room teleport;
		-- once cannons are open (curtain opened / ejected), start buttons are NEVER valid "ready" states!
		local spell_c = NPC.GetAbility(unit, "dark_carnival_hero_cannonball_fire")
		if spell_c and not Ability.IsHidden(spell_c) and Ability.IsActivated(spell_c) then return true end
		for _, m in ipairs(NPC.GetModifiers(unit) or {}) do
			local mn = (Modifier.GetName(m) or ""):lower()
			if (mn:find("cannonball", 1, true) or mn:find("in_cannon", 1, true))
				and not mn:find("cooldown", 1, true) then
				return true
			end
		end
		if side.cannon_open then return false end
		local upos = Entity.GetAbsOrigin(unit)
		local stale_tp = run.stage_start_pos and upos and (upos - run.stage_start_pos):Length2D() < 260
			and (now() - (run.stage_start_at or 0)) < 2.5
		if stale_tp then return false end
	end
	if opts and opts.globe then
		-- Mounted on a globe = ready; once the globe curtain/round is open, start buttons are NEVER valid ready states!
		local dash_ab = NPC.GetAbility(unit, "dark_carnival_rolling_globe_mad_dash")
		if dash_ab and not Ability.IsHidden(dash_ab) and Ability.IsActivated(dash_ab) then
			return true
		end
		local gm = side.all_mods_str(unit)
		if gm:find("globe", 1, true) or gm:find("rolling", 1, true) or gm:find("mount", 1, true) or gm:find("vehicle", 1, true) then
			return true
		end
		if side.globe and (side.globe.open or side.globe.mounted_ever) then return false end
		if NPC.HasModifier(unit, PLATE) then
			local upos = Entity.GetAbsOrigin(unit)
			if not upos then return false end
			if plates.is_old_point(upos, 240) then return false end
			if run.stage_start_pos and (upos - run.stage_start_pos):Length2D() < 180
				and (now() - (run.stage_start_at or 0)) < 2.0 then
				return false
			end
			return true
		end
		return false
	end
	if opts and opts.brawl then
		-- Once Brawl fight has started or finished, start buttons are NEVER valid ready states!
		if run.brawl_done or side.brawl_done or (run.brawl_state and (run.brawl_state.started or run.brawl_state.done)) then
			return false
		end
		-- Same clean logic as Mystery Boxes: only active PLATE outside old backstage airlock buttons counts as ready!
		if NPC.HasModifier(unit, PLATE) then
			local upos = Entity.GetAbsOrigin(unit)
			if not upos then return false end
			if plates.is_old_point(upos, 240) then return false end
			if run.stage_start_pos and (upos - run.stage_start_pos):Length2D() < 180
				and (now() - (run.stage_start_at or 0)) < 2.0 then
				return false
			end
			return true
		end
		return false
	end
	if not run.in_airlock and not backstage_open() and not (opts and opts.rope) then
		local upos = Entity.GetAbsOrigin(unit)
		if upos then
			if plates.is_old_point(upos, 520) then return false end
			if plates.start_is_old() and run.stage_start_pos and (upos - run.stage_start_pos):Length2D() < 560 then
				return false
			end
			if run.stage_teleported and run.stage_start_pos and (upos - run.stage_start_pos):Length2D() < 260
				and (now() - (run.stage_start_at or 0)) < 2.5 then
				return false
			end
		end
	end
	if NPC.HasModifier(unit, PLATE) or NPC.HasModifier(unit, ROPE_READY) then return true end
	for _, m in ipairs(NPC.GetModifiers(unit) or {}) do
		local mn = (Modifier.GetName(m) or ""):lower()
		if mn ~= "" and not mn:find("unready", 1, true) and not mn:find("not_ready", 1, true)
			and not mn:find("already", 1, true) and not mn:find("cooldown", 1, true) then
			if mn:find("pressure_plate", 1, true) or mn:find("tight_rope_ready", 1, true)
				or mn:find("ready_pad", 1, true) or mn:find("start_pad", 1, true)
				or mn:find("on_button", 1, true) or mn:find("on_plate", 1, true)
				or mn:find("button_stand", 1, true) or mn:find("plate_stand", 1, true)
				or (mn:find("dark_carnival", 1, true) and (mn:find("ready", 1, true) or mn:find("stand", 1, true))) then
				return true
			end
		end
	end
	return false
end

function sready.was_tried(pt, radius)
	local r = radius or 95
	local t = now()
	for _, tp in ipairs(sready.tried) do
		if (tp - pt):Length2D() < r then return true end
	end
	-- Short-term ban list: a pad we just peeled off because a teammate took it stays banned this stage
	local keep = {}
	for _, cd in ipairs(sready.cooldown or {}) do
		if t < cd.until_t then
			keep[#keep + 1] = cd
			if (cd.pos - pt):Length2D() < r then sready.cooldown = keep return true end
		end
	end
	sready.cooldown = keep
	return false
end

function sready.mark_cooldown(pt, ttl)
	sready.cooldown = sready.cooldown or {}
	sready.cooldown[#sready.cooldown + 1] = {pos = Vector(pt.x, pt.y, pt.z), until_t = now() + (ttl or 6.0)}
end

function sready.occupied(others, pt, radius)
	local r = radius or 118
	for _, o in ipairs(others) do
		if (o.pos - pt):Length2D() < r then return true end
	end
	return false
end

function sready.is_button_unit(name)
	if not name or name == "" then return false end
	if name:find("shopkeeper", 1, true) or name:find("shrine", 1, true) or name:find("thinker", 1, true) then return false end
	return name == "npc_dota_dark_carnival_press_button"
		or name:find("press_button", 1, true) ~= nil
		or name:find("pressure_plate", 1, true) ~= nil
		or name:find("start_pad", 1, true) ~= nil
		or name:find("ready_pad", 1, true) ~= nil
		or name:find("start_button", 1, true) ~= nil
		or name:find("ready_button", 1, true) ~= nil
		or name:find("trigger_pad", 1, true) ~= nil
		or name:find("pedestal", 1, true) ~= nil
		or name:find("lever", 1, true) ~= nil
		or (name:find("dark_carnival", 1, true) ~= nil and (name:find("button", 1, true) ~= nil or name:find("plate", 1, true) ~= nil))
end

function sready.update_peers(hero, t, opts)
	local peers, ready_peers, still_peers = {}, {}, {}
	for _, u in ipairs(__world.npcs()) do
		if u ~= hero and Entity.IsAlive(u) and NPC.IsHero(u) and not NPC.IsIllusion(u) and not fight.is_double(u) then
			local idx = Entity.GetIndex(u)
			local p = Entity.GetAbsOrigin(u)
			local is_r = sready.has_ready_mod(u, opts)
			local st = sready.still[idx]
			if not st or (st.pos - p):Length2D() > 35 then
				sready.still[idx] = {pos = p, since = t}
				st = sready.still[idx]
			end
			local info = {unit = u, pos = p, ready = is_r, still_s = t - st.since}
			peers[#peers + 1] = info
			if is_r then ready_peers[#ready_peers + 1] = info end
			if info.still_s >= 2.2 then still_peers[#still_peers + 1] = info end
		end
	end
	return peers, ready_peers, still_peers
end

function sready.is_bad_wall(pt, t)
	if not (sready.bad_wall and pt) then return false end
	local now_t = t or now()
	for _, bw in ipairs(sready.bad_wall) do
		if now_t < bw.until_t and (bw.pos - pt):Length2D() < 115 then return true end
	end
	return false
end

function sready.push_pt(out, pt, prio, npc, click, min_sep)
	if not pt then return end
	if not GridNav.IsTraversable(pt) then return end
	local vis = plates.point_visible(pt) ~= false
	-- Reject retired backstage start plates behind walls / closed curtains AND entrance buttons near stage_start_pos!
	-- In Mystery Box the new 1x4 start buttons sit ~250..450u past the entrance curtain (visible & reachable via GridNav),
	-- while old airlock plates sit behind the closed curtain (fogged / unreachable / within 240u of old_al_pts).
	local near_room = sready.mystery_mode or sready.brawl_mode or sready.rope_mode or sready.globe_mode
	local old_r = near_room
		and (vis and 240 or 750)
		or (sready.exclude_start and (vis and 560 or 900) or (vis and 420 or 820))
	if plates.is_old_point(pt, old_r) then return end
	if sready.exclude_start and run.stage_start_pos then
		local start_ban = (near_room and vis) and 160 or 560
		if (pt - run.stage_start_pos):Length2D() < start_ban then return end
	end
	local rpos = sready.ref_pos
	if rpos then
		local max_dz = sready.max_dz or 520
		if math.abs((pt.z or rpos.z) - rpos.z) > max_dz then return end
		local d = (pt - rpos):Length2D()
		if d > 130 then
			local ok_p, plen = plates.near_path_ok(rpos, pt, 105)
			if not ok_p then return end
			-- Allow real U/Z corridor detours to visible room buttons while blocking loops into unrelated rooms
			local max_plen = vis and (d * 4.5 + 1600) or (d * 3.0 + 900)
			if plen > max_plen then return end
		end
		-- Strongly penalize fogged buttons (usually old/next backstage behind a closed curtain)
		if not vis then
			-- Also skip fogged points sitting right behind our room entry spawn (previous backstage airlock!)
			if run.stage_start_pos and (pt - run.stage_start_pos):Length2D() < 680 then return end
			prio = prio + 6.5
		end
	end
	if sready.is_bad_wall(pt) then return end
	if sready.was_tried(pt, min_sep or 90) then return end
	for _, c in ipairs(out) do
		if (c.pos - pt):Length2D() < (min_sep or 75) then return end
	end
	out[#out + 1] = {pos = pt, prio = prio, npc = npc, click = click == true, vis = vis}
end

function sready.prop_model(e)
	return plates.prop_model(e)
end

function sready.is_button_model(m)
	return plates.is_button_model(m)
end

-- Exact Valve map-lump trigger & button coordinates (extracted from dota_addons/dark_carnival/maps/*.vpk).
-- Rooms are placed by pure world translation (zero rotation), so room_origin + offset gives exact coordinates
-- even when server-side trigger_dota entities (cannon_trigger / player_ball_start / unicycle_start) aren't networked.
sready.MAP_OFFSETS = {
	cannon = {
		logic = "npc_dota_dark_carnival_hero_cannonball",
		pts = { {128, 128, 512}, {128, -128, 512}, {-128, -128, 512}, {-128, 128, 512} },
	},
	globe = {
		logic = "npc_dota_dark_carnival_rolling_globe",
		pts = { {-448, 384, 0}, {-448, -512, 0}, {448, -512, 0}, {448, 448, 0} },
	},
	unicycle = {
		logic = "npc_dota_dark_carnival_unicycle_race",
		pts = { {-1408, -192, 512}, {-1600, -448, 512}, {-1792, -768, 512}, {-1984, -1024, 512} },
	},
	rope = {
		logic = "npc_dota_dark_carnival_tight_rope",
		pts = { {-3520, -291, 0}, {-3520, -102, 0}, {-3520, 104, 0}, {-3520, 296, 0} },
		exit_pts = { {3372, -291, 0}, {3372, -102, 0}, {3372, 104, 0}, {3372, 296, 0} },
	},
	brawl = {
		logic = "npc_dota_dark_carnival_player_battle_arena",
		pts = { {640, -704, 384}, {-704, -640, 384}, {640, 704, 384}, {-640, 640, 384} },
	},
	holdout = {
		bridges_pts = { {128, 576, 128}, {-128, 576, 128}, {128, 832, 128}, {-128, 832, 128} },
		stadium_pts = { {128, -128, 391}, {-128, -128, 391}, {128, 128, 391}, {-128, 128, 391} },
	},
}

function sready.offset_pt(room_o, off, fallback_z)
	local rz = room_o.z or 0
	local oz = off[3] or 0
	local z
	if oz == 0 then
		z = (math.abs(rz) > 32) and rz or (fallback_z or rz)
	elseif math.abs(rz) <= 64 then
		z = rz + oz
	else
		z = oz
	end
	return Vector(room_o.x + off[1], room_o.y + off[2], z)
end

function sready.find_room_origin(hero, kind)
	local cfg = sready.MAP_OFFSETS[kind]
	local pos = Entity.GetAbsOrigin(hero)
	if cfg and cfg.logic then
		local best_o, best_d = nil, 7500
		for _, npc in ipairs(__world.npcs()) do
			if npc ~= hero and Entity.IsEntity(npc) then
				local un = NPC.GetUnitName(npc)
				if un == cfg.logic then
					local o = Entity.GetAbsOrigin(npc)
					local d = (o - pos):Length2D()
					if d < best_d then best_o, best_d = o, d end
				end
			end
		end
		if best_o then return best_o end
		for _, e in ipairs(__world.entities()) do
			if e ~= hero and Entity.IsEntity(e) and Entity.IsNPC(e) then
				local un = Entity.GetUnitName(e)
				if un == cfg.logic then
					local o = Entity.GetAbsOrigin(e)
					local d = (o - pos):Length2D()
					if d < best_d then best_o, best_d = o, d end
				end
			end
		end
		if best_o then return best_o end
	end
	if kind == "rope" then
		-- Only the true logic entity `npc_dota_dark_carnival_tight_rope` (chasm center) is valid for MAP_OFFSETS.rope (-3520x).
		-- NEVER average visible left-side `tight_rope` props here — subtracting 3520 from that throws targets into the back-left corner wall!
		if rope.logic and rope.logic ~= false and (rope.logic - pos):Length2D() < 7500 then
			return rope.logic
		end
		return nil
	elseif kind == "cannon" then
		local all_props = plates.get_scene_lists()
		local sx, sy, sz, cnt = 0, 0, 0, 0
		local by_m = {}
		for _, e in ipairs(all_props) do
			if Entities.Contains(e) then
				local o = Entity.GetAbsOrigin(e)
				if o and (o - pos):Length2D() < 5500 then
					local m = plates.prop_model(e)
					if m then
						if (m:find("canival_cannon", 1, true) or m:find("cannon", 1, true) or m:find("launcher", 1, true))
							and not m:find("target", 1, true) and not m:find("duck", 1, true)
							and not m:find("ring", 1, true) and not m:find("balloon", 1, true)
							and not m:find("dummy", 1, true) and not m:find("gold", 1, true)
							and not m:find("button", 1, true) and not m:find("plate", 1, true)
							and not m:find("debris", 1, true) and not m:find("projectile", 1, true) then
							sx, sy, sz, cnt = sx + o.x, sy + o.y, sz + o.z, cnt + 1
						else
							local g = by_m[m]
							if not g then g = {}; by_m[m] = g end
							g[#g + 1] = o
						end
					end
				end
			end
		end
		if cnt >= 2 then return Vector(sx / cnt, sy / cnt, sz / cnt) end
		-- Model-name-agnostic 2x2 elevated square detector (Valve's 4 cannons sit at {±128, ±128}, edge ~256u, r ~181u)
		for _, g in pairs(by_m) do
			if #g == 4 then
				local cx = (g[1].x + g[2].x + g[3].x + g[4].x) * 0.25
				local cy = (g[1].y + g[2].y + g[3].y + g[4].y) * 0.25
				local cz = (g[1].z + g[2].z + g[3].z + g[4].z) * 0.25
				local rmin, rmax, zmin, zmax = math.huge, 0, math.huge, -math.huge
				for _, p4 in ipairs(g) do
					local rd = math.sqrt((p4.x - cx) ^ 2 + (p4.y - cy) ^ 2)
					if rd < rmin then rmin = rd end
					if rd > rmax then rmax = rd end
					if p4.z < zmin then zmin = p4.z end
					if p4.z > zmax then zmax = p4.z end
				end
				if (zmax - zmin) <= 40 and rmin >= 140 and rmax <= 230 and rmax <= rmin * 1.20 then
					local min_edge = math.huge
					for a = 1, 4 do
						for b = a + 1, 4 do
							local ed = (g[a] - g[b]):Length2D()
							if ed < min_edge then min_edge = ed end
						end
					end
					if min_edge >= 200 and min_edge <= 320 then
						return Vector(cx, cy, cz)
					end
				end
			end
		end
		-- Verified Act 2 Cannonball hill center fallback (-6400, 2048, 512): only accept if within this room & reachable!
		local known_c = Vector(-6400, 2048, 512)
		if (known_c - pos):Length2D() < 4600 then
			for _, off in ipairs(sready.MAP_OFFSETS.cannon.pts) do
				local pt = Vector(known_c.x + off[1], known_c.y + off[2], off[3])
				local wp = GridNav.IsTraversable(pt) and pt or spot.snap_walkable(pt, 210)
				if wp and plates.near_path_ok(pos, wp, 160) then
					return known_c
				end
			end
		end
	end
	return nil
end

function sready.post_round_loot(hero, pos)
	local P = TUNE.post_round_loot
	if hp_frac(hero) <= P.hp_min then return false end
	if #fight.enemies(hero, pos, P.enemy_radius) > 0 then return false end
	local t = now()
	side.post_loot_since = side.post_loot_since or t
	if t - side.post_loot_since > P.window then return false end
	local drop, info = nearest_pickup(hero, P.radius, {fast = true, coins_only = true, safe_only = true, include_physical = true, check_path = true})
	if drop and info then
		if plates.approach_pickup(hero, drop, info, 2.8) then
			set_task("sideshow", "loot coins")
			return true
		end
	end
	local rewards = side.scan_pickups_and_hazards(hero, pos, 1400)
	if rewards and #rewards > 0 then
		local best_r = rewards[1]
		if best_r and best_r.pos and (best_r.val or 0) >= 35 and plates.near_path_ok(pos, best_r.pos, 110) then
			set_task("sideshow", "loot coins")
			walk_to(best_r.pos, false)
			return true
		end
	end
	return false
end

function sready.add_rect_extrapolation(out, group, peers, props, prio)
	if #group < 3 then return false end
	local added = false
	for i = 1, #group do
		for j = i + 1, #group do
			for k = j + 1, #group do
				local pts = {group[i].pos, group[j].pos, group[k].pos}
				for ci = 1, 3 do
					local c = pts[ci]
					local a = pts[ci == 1 and 2 or 1]
					local b = pts[ci == 3 and 2 or 3]
					if math.abs(a.z - c.z) <= 65 and math.abs(b.z - c.z) <= 65 then
						local dax, day = a.x - c.x, a.y - c.y
						local dbx, dby = b.x - c.x, b.y - c.y
						local la = math.sqrt(dax * dax + day * day)
						local lb = math.sqrt(dbx * dbx + dby * dby)
						if la >= 95 and la <= 1900 and lb >= 95 and lb <= 1900 then
							local cos_ang = (dax * dbx + day * dby) / (la * lb)
							-- ~66..114 degrees catches square & rectangular 4-corner button arenas
							if math.abs(cos_ang) <= 0.40 then
								local dpt = Vector(a.x + b.x - c.x, a.y + b.y - c.y, (a.z + b.z) * 0.5)
								-- Snap onto the exact C_DynamicProp button if one sits near the predicted corner
								local best_pd, snap = 280, nil
								for _, pr in ipairs(props) do
									if math.abs(pr.pos.z - dpt.z) <= 65 then
										local pd = (pr.pos - dpt):Length2D()
										if pd < best_pd then best_pd, snap = pd, pr.pos end
									end
								end
								local target = snap or dpt
								if not sready.occupied(peers, target, 95) then
									local score = prio + math.abs(cos_ang) * 0.5 - (snap and 0.15 or 0)
									sready.push_pt(out, target, score, nil, false, 85)
									added = true
								end
							end
						end
					end
				end
			end
		end
	end
	return added
end

function sready.add_line_extrapolation(out, group, peers, prio)
	if #group < 2 then return end
	-- Find closest pair spaced like start pads (90..480u) and project the rest of the row
	local best_d, a, b = math.huge, nil, nil
	for i = 1, #group do
		for j = i + 1, #group do
			local d = (group[j].pos - group[i].pos):Length2D()
			if d >= 90 and d <= 480 and d < best_d then
				best_d, a, b = d, group[i].pos, group[j].pos
			end
		end
	end
	if not a then return end
	local dx, dy = b.x - a.x, b.y - a.y
	local z = a.z
	-- Check midpoint if spacing looks like 1 skipped pad in a row of 4
	if best_d >= 250 then
		local mid = Vector((a.x + b.x) * 0.5, (a.y + b.y) * 0.5, z)
		if not sready.occupied(peers, mid, 80) then sready.push_pt(out, mid, prio, nil, false, 75) end
	end
	for _, k in ipairs({-1, 2, -2, 3}) do
		local p = Vector(a.x + dx * k, a.y + dy * k, z)
		if not sready.occupied(peers, p, 80) then sready.push_pt(out, p, prio + math.abs(k) * 0.1, nil, false, 75) end
	end
	-- Also project 2x2 square perpendicular corners (both adjacent & diagonal pairs when ready_peers == 2!)
	if best_d >= 95 and best_d <= 440 then
		local px, py = -dy, dx
		for _, pt in ipairs({
			Vector(a.x + px, a.y + py, z),
			Vector(a.x - px, a.y - py, z),
			Vector(b.x + px, b.y + py, z),
			Vector(b.x - px, b.y - py, z),
			Vector((a.x + b.x) * 0.5 + px * 0.5, (a.y + b.y) * 0.5 + py * 0.5, z),
			Vector((a.x + b.x) * 0.5 - px * 0.5, (a.y + b.y) * 0.5 - py * 0.5, z),
		}) do
			if not sready.occupied(peers, pt, 80) then
				sready.push_pt(out, pt, prio + 0.08, nil, false, 75)
			end
		end
	end
end

function sready.gather(hero, pos, anchor, opts)
	local t = now()
	local want_cannon = opts and opts.cannon
	sready.ref_pos = pos
	sready.mystery_mode = (opts and opts.mystery) == true
	sready.brawl_mode = (opts and opts.brawl) == true
	sready.rope_mode = (opts and opts.rope) == true
	sready.globe_mode = (opts and opts.globe) == true
	local rope_from_old = (opts and opts.rope) and run.stage_start_pos ~= nil and plates.is_old_point(run.stage_start_pos, 650)
	sready.exclude_start = (not run.in_airlock) and (not backstage_open()) and ((opts and opts.rope) and rope_from_old or plates.start_is_old())
	-- Allow multi-tier ramps/staircases out of backstage (GridNav near_path_ok already validates reachability!)
	sready.max_dz = 520
	local peers, ready_peers, still_peers = sready.update_peers(hero, t, opts)
	local strict = opts and opts.strict
	local out = {}
	local saw_signal = (#ready_peers > 0) or wants("StandOnPressurePlate")

	-- Check if >=2 ready peers stand far apart (proves individual buttons, never a single shared pad)
	local individual_pads = false
	for i = 1, #ready_peers do
		for j = i + 1, #ready_peers do
			if (ready_peers[j].pos - ready_peers[i].pos):Length2D() > 120 then
				individual_pads = true
				break
			end
		end
		if individual_pads then break end
	end

	-- 0) Particle-tracked glowing start pads / pressure plates
	side.prune_fx(t)
	for _, pd in pairs(side.pads) do
		if pd.pos and (pd.pos - pos):Length2D() < 3800 and not sready.occupied(peers, pd.pos, 118) then
			saw_signal = true
			sready.push_pt(out, pd.pos, 1.15, nil, false, 85)
		end
	end

	-- 1) Explicit button / plate / lever / cannon NPCs (skip dormant & retired previous-room NPCs!)
	for _, npc in ipairs(__world.npcs()) do
		if npc ~= hero and Entity.IsAlive(npc) and not Entity.IsDormant(npc) and not NPC.IsHero(npc) and not plates.is_old_npc(npc) then
			local name = (NPC.GetUnitName(npc) or ""):lower()
			local o = Entity.GetAbsOrigin(npc)
			local d = (o - pos):Length2D()
			if d < 4200 then
				if want_cannon and (name:find("cannon", 1, true) or name:find("launcher", 1, true))
					and name ~= "npc_dota_dark_carnival_hero_cannonball"
					and not name:find("target", 1, true) and not name:find("duck", 1, true)
					and not name:find("ring", 1, true) and not name:find("balloon", 1, true)
					and not name:find("dummy", 1, true) then
					saw_signal = true
					if not sready.occupied(peers, o, 115) then
						sready.push_pt(out, o, 0.75, npc, true, 85)
					end
				elseif sready.is_button_unit(name) then
					saw_signal = true
					if not sready.occupied(peers, o, 118) then
						sready.push_pt(out, o, 1, npc, true, 85)
					end
				elseif name == "npc_dota_thinker" then
					local mod = (first_modifier(npc) or ""):lower()
					if mod:find("plate", 1, true) or mod:find("button", 1, true)
						or mod:find("start_pad", 1, true) or mod:find("ready_pad", 1, true)
						or mod:find("start_zone", 1, true) or (mod:find("ready", 1, true) and mod:find("dark_carnival", 1, true)) then
						saw_signal = true
						if not sready.occupied(peers, o, 118) then
							sready.push_pt(out, o, 1.35, nil, false, 85)
						end
					end
				end
			end
		end
	end

	-- Reuse cached C_DynamicProp list instead of scanning every world entity every tick
	local props = {}
	local all_props = plates.get_scene_lists()
	for _, e in ipairs(all_props) do
		if Entities.Contains(e) then
			local o = Entity.GetAbsOrigin(e)
			if (o - pos):Length2D() < 4600 then
				local m = sready.prop_model(e)
				props[#props + 1] = {pos = o, model = m}
				local is_cannon_prop = want_cannon and m ~= nil
					and (m:find("canival_cannon", 1, true) or m:find("cannon", 1, true) or m:find("launcher", 1, true))
					and not m:find("target", 1, true) and not m:find("duck", 1, true)
					and not m:find("ring", 1, true) and not m:find("balloon", 1, true)
					and not m:find("debris", 1, true) and not m:find("projectile", 1, true)
				if is_cannon_prop then
					saw_signal = true
					if not sready.occupied(peers, o, 110) then
						local stand_p = GridNav.IsTraversable(o) and o or spot.snap_walkable(o, 180)
						if stand_p then sready.push_pt(out, stand_p, 0.95, nil, false, 80) end
					end
				elseif sready.is_button_model(m) and (not strict or saw_signal or #still_peers >= 2) then
					saw_signal = true
					local occ = sready.occupied(peers, o, sready.brawl_mode and 105 or 90)
					if not occ then
						local b_prio = 1.5
						if #ready_peers > 0 then
							for _, rp in ipairs(ready_peers) do
								if math.abs((o.z or rp.pos.z) - rp.pos.z) <= 65 and (o - rp.pos):Length2D() <= 950 then
									b_prio = 0.85
									break
								end
							end
						end
						sready.push_pt(out, o, b_prio, nil, false, 80)
					end
				end
			end
		end
	end

	-- Learn button prop model from props sitting directly under ready peers (or >=2 still peers on identical model)
	local learned_models = {}
	for _, rp in ipairs(ready_peers) do
		local best_d, best_m, best_z = 110, nil, rp.pos.z
		for _, pr in ipairs(props) do
			if pr.model and math.abs(pr.pos.z - rp.pos.z) <= 55 then
				local d = (pr.pos - rp.pos):Length2D()
				if d < best_d then best_d, best_m, best_z = d, pr.model, pr.pos.z end
			end
		end
		if best_m then learned_models[best_m] = best_z end
	end
	if not next(learned_models) and #still_peers >= 2 then
		local seen_m, seen_z = {}, {}
		for _, sp in ipairs(still_peers) do
			local best_d, best_m, best_z = 95, nil, sp.pos.z
			for _, pr in ipairs(props) do
				if pr.model and math.abs(pr.pos.z - sp.pos.z) <= 55 then
					local d = (pr.pos - sp.pos):Length2D()
					if d < best_d then best_d, best_m, best_z = d, pr.model, sp.pos.z end
				end
			end
			if best_m then
				seen_m[best_m] = (seen_m[best_m] or 0) + 1
				seen_z[best_m] = best_z
			end
		end
		for m, cnt in pairs(seen_m) do
			if cnt >= 2 then learned_models[m] = seen_z[m] end
		end
	end
	if next(learned_models) then
		-- Filter out common floor/wall/torch decoration models (>6 copies at this height): real buttons come in sets of 2..6
		local model_counts = {}
		for _, pr in ipairs(props) do
			local ref_z = pr.model and learned_models[pr.model]
			if ref_z and math.abs(pr.pos.z - ref_z) <= 60 then
				model_counts[pr.model] = (model_counts[pr.model] or 0) + 1
			end
		end
		for _, pr in ipairs(props) do
			local ref_z = pr.model and learned_models[pr.model]
			local cnt = pr.model and model_counts[pr.model] or 0
			if ref_z and cnt >= 2 and cnt <= 6 and math.abs(pr.pos.z - ref_z) <= 60 and not sready.occupied(peers, pr.pos, 90) then
				saw_signal = true
				sready.push_pt(out, pr.pos, 1.3, nil, false, 80)
			end
		end
	end

	-- Proactive 4-button identical-model walkable quad detector (finds 4-corner star buttons & 2x2 start pads on second 1!)
	-- Runs for brawl, explicit quad_ok, or StandOnPressurePlate — checks same-Z among the 4 pads (not hero's doorway Z!).
	if (opts and (opts.brawl or opts.quad_ok)) or wants("StandOnPressurePlate") then
		local by_m = {}
		local q_max_d = (opts and opts.brawl) and 3200 or 4400
		local q_near = sready.mystery_mode or sready.brawl_mode or sready.rope_mode or sready.globe_mode
		local q_old_r = q_near and 240 or (sready.exclude_start and 560 or 420)
		local q_start_ban = q_near and 160 or 560
		for _, pr in ipairs(props) do
			if pr.model and math.abs(pr.pos.z - pos.z) <= 520 and (pr.pos - pos):Length2D() <= q_max_d
				and GridNav.IsTraversable(pr.pos) and not plates.is_old_point(pr.pos, q_old_r)
				and not (sready.exclude_start and run.stage_start_pos and (pr.pos - run.stage_start_pos):Length2D() < q_start_ban) then
				local g = by_m[pr.model]
				if not g then g = {}; by_m[pr.model] = g end
				g[#g + 1] = pr.pos
			end
		end
		local min_r = (opts and opts.brawl) and 240 or 75
		local min_e = (opts and opts.brawl) and 280 or 95
		for _, g in pairs(by_m) do
			if #g == 4 then
				local cx = (g[1].x + g[2].x + g[3].x + g[4].x) * 0.25
				local cy = (g[1].y + g[2].y + g[3].y + g[4].y) * 0.25
				local rmin, rmax = math.huge, 0
				local zmin, zmax = math.huge, -math.huge
				for _, p4 in ipairs(g) do
					local rd = math.sqrt((p4.x - cx) ^ 2 + (p4.y - cy) ^ 2)
					if rd < rmin then rmin = rd end
					if rd > rmax then rmax = rd end
					if p4.z < zmin then zmin = p4.z end
					if p4.z > zmax then zmax = p4.z end
				end
				if (zmax - zmin) <= 65 and rmin >= min_r and rmax <= 1550 and rmax <= rmin * 1.24 then
					local min_edge = math.huge
					for a = 1, 4 do
						for b = a + 1, 4 do
							local ed = (g[a] - g[b]):Length2D()
							if ed < min_edge then min_edge = ed end
						end
					end
					if min_edge >= min_e then
						saw_signal = true
						for _, p4 in ipairs(g) do
							if not sready.occupied(peers, p4, 92) then
								sready.push_pt(out, p4, 1.42, nil, false, 80)
							end
						end
					end
				end
			end
		end
	end

	-- Strict mode (used in non-bonus rooms & mystery box): only act when a real button or ready peer exists
	-- (or when rect_only=true and 3 stationary peers form 3 corners of a wide 4-button rectangle)
	if strict and not saw_signal then
		if opts and opts.rect_ok and #still_peers >= 3 then
			if sready.add_rect_extrapolation(out, still_peers, peers, props, 2.0) then
				table.sort(out, function(a, b)
					if math.abs(a.prio - b.prio) > 0.05 then return a.prio < b.prio end
					return (a.pos - pos):Length2D() < (b.pos - pos):Length2D()
				end)
				return out, true, peers, ready_peers
			end
		end
		return out, false, peers, ready_peers
	end

	-- 2) 4-corner rectangle extrapolation (e.g. wide 2x2 minigame button arenas 200..1900u apart)
	if opts and opts.brawl then
		-- Mix in exact Valve map-lump corner button coordinates relative to player_battle_arena (covers fogged corners!)
		local brawl_o = sready.find_room_origin(hero, "brawl")
		if brawl_o then
			for _, off in ipairs(sready.MAP_OFFSETS.brawl.pts) do
				local pt = sready.offset_pt(brawl_o, off, pos.z)
				if math.abs((pt.z or pos.z) - pos.z) > 120 then pt = Vector(pt.x, pt.y, pos.z) end
				local best_pd, snap = 180, nil
				for _, pr in ipairs(props) do
					if sready.is_button_model(pr.model) and math.abs(pr.pos.z - pos.z) <= 260 then
						local pd = (pr.pos - pt):Length2D()
						if pd < best_pd then best_pd, snap = pd, pr.pos end
					end
				end
				local target = snap or pt
				local wp = GridNav.IsTraversable(target) and target or spot.snap_walkable(target, 160)
				if wp and not sready.occupied(peers, wp, 105) then
					saw_signal = true
					sready.push_pt(out, wp, snap and 1.38 or 1.75, nil, false, 80)
				end
			end
		end
		-- Also honor fresh teammate pings (e.g. "Someone stand on this button!")
		if run.last_ping and run.last_ping.pos and (t - (run.last_ping.at or 0)) < 18.0 then
			local lp = run.last_ping.pos
			if (lp - pos):Length2D() < 2800 and not sready.occupied(peers, lp, 95) then
				local best_pd, snap = 220, nil
				for _, pr in ipairs(props) do
					if math.abs(pr.pos.z - pos.z) <= 85 then
						local pd = (pr.pos - lp):Length2D()
						if pd < best_pd then best_pd, snap = pd, pr.pos end
					end
				end
				sready.push_pt(out, snap or Vector(lp.x, lp.y, pos.z), 1.60, nil, false, 80)
			end
		end
	end
	if opts and opts.rope then
		local rope_o = sready.find_room_origin(hero, "rope")
		if rope_o then
			for _, off in ipairs(sready.MAP_OFFSETS.rope.pts) do
				local pt = sready.offset_pt(rope_o, off, pos.z)
				local best_pd, snap = 160, nil
				for _, pr in ipairs(props) do
					if sready.is_button_model(pr.model) and math.abs(pr.pos.z - pt.z) <= 85 then
						local pd = (pr.pos - pt):Length2D()
						if pd < best_pd then best_pd, snap = pd, pr.pos end
					end
				end
				local target = snap or pt
				local wp = GridNav.IsTraversable(target) and target or spot.snap_walkable(target, 150)
				if wp and not sready.occupied(peers, wp, 86) then
					saw_signal = true
					sready.push_pt(out, wp, snap and 1.10 or 1.45, nil, false, 75)
				end
			end
		end
	end
	if #ready_peers >= 3 then
		sready.add_rect_extrapolation(out, ready_peers, peers, props, 1.65)
	end
	-- Combine ready + still peers in case some teammates' pads don't grant a known ready modifier
	if #still_peers >= 3 then
		sready.add_rect_extrapolation(out, still_peers, peers, props, #ready_peers > 0 and 1.9 or 2.8)
	elseif #ready_peers > 0 and #ready_peers + #still_peers >= 3 then
		local combo_peers, seen_u = {}, {}
		for _, rp in ipairs(ready_peers) do combo_peers[#combo_peers + 1] = rp; seen_u[rp.unit] = true end
		for _, sp in ipairs(still_peers) do if not seen_u[sp.unit] then combo_peers[#combo_peers + 1] = sp end end
		if #combo_peers >= 3 then
			sready.add_rect_extrapolation(out, combo_peers, peers, props, 1.85)
		end
	end

	-- 2a) Learned row extrapolation from ready peers (or stationary peers inside bonus setup).
	-- On tight-rope the 4 start pads always stand in a single straight line next to the chasm -> top priority!
	local ref_group = #ready_peers >= 2 and ready_peers or (#still_peers >= 2 and still_peers or {})
	if #ref_group >= 2 then
		local line_prio = (opts and opts.rope and #ready_peers >= 2) and 0.85 or (#ready_peers >= 2 and 2.2 or 4.2)
		sready.add_line_extrapolation(out, ref_group, peers, line_prio)
	end

	-- 2b) Standalone 2x2 / 4-pad C_DynamicProp button cluster near ready allies or grouped team (skipping old entrance!)
	local _, _, team_c = plates.ally_info(hero)
	local cl_avoid = sready.exclude_start and run.stage_start_pos or nil
	local cl_avoid_r = cl_avoid and ((sready.mystery_mode or sready.brawl_mode or sready.rope_mode or sready.globe_mode) and 200 or 680) or nil
	local cluster = plates.find_cluster(hero, (ready_peers[1] and ready_peers[1].pos) or anchor or team_c, 4600, cl_avoid, cl_avoid_r)
	if #cluster >= 3 then
		local base_p = (#ready_peers > 0) and 2.3 or (team_c and 3.1 or 3.8)
		for ci, pt in ipairs(cluster) do
			local occ = sready.occupied(peers, pt, 88)
			if not occ then
				sready.push_pt(out, pt, base_p + ci * 0.05, nil, false, 78)
			end
		end
	end

	-- 3) Dynamic props near ready peers or the mode's logic anchor (expanded to 1650u for wide arenas)
	-- Skip arbitrary decorative props on tight-rope so the bot never walks to a random corner prop/pole!
	local hubs = {}
	if not (opts and opts.rope) then
		for _, rp in ipairs(ready_peers) do hubs[#hubs + 1] = {pos = rp.pos, p = 2.9} end
		if anchor then hubs[#hubs + 1] = {pos = anchor, p = 3.6} end
		if #hubs == 0 then
			for _, sp in ipairs(still_peers) do hubs[#hubs + 1] = {pos = sp.pos, p = 4.8} end
			if #hubs == 0 and team_c and (team_c - pos):Length2D() > 450 then
				hubs[#hubs + 1] = {pos = team_c, p = 5.2}
			end
		end
	end
	if #hubs > 0 then
		for _, pr in ipairs(props) do
			local o = pr.pos
			for _, h in ipairs(hubs) do
				local d = (o - h.pos):Length2D()
				if d >= 80 and d <= 1650 and math.abs(o.z - h.pos.z) <= 65 then
					if not sready.occupied(peers, o, 88) then
						sready.push_pt(out, o, h.p + d / 2600, nil, false, 80)
					end
					break
				end
			end
		end
	end

	-- 4) Shared button fallback: ONLY when ready peers aren't spread across individual buttons,
	-- and ranked last so we never stack on top of a teammate while an empty button exists.
	if not (opts and opts.rope) then
		if not individual_pads and #ready_peers == 1 then
			sready.push_pt(out, ready_peers[1].pos, 8.8, nil, false, 70)
		end
		if anchor and not sready.occupied(peers, anchor, 88) then
			sready.push_pt(out, anchor, 5.6, nil, false, 70)
		end

		-- 5) Search ring around ready peer / anchor / stationary peer cluster
		local center = (ready_peers[1] and ready_peers[1].pos) or anchor or (still_peers[1] and still_peers[1].pos)
		if center then
			for _, r in ipairs({180, 300, 440}) do
				for k = 0, 7 do
					local ang = k * math.pi / 4
					local pt = Vector(center.x + math.cos(ang) * r, center.y + math.sin(ang) * r, center.z)
					if not sready.occupied(peers, pt, 88) then
						sready.push_pt(out, pt, 7.2 + r / 500, nil, false, 95)
					end
				end
			end
		end
	end

	-- On tight-rope, once at least one teammate has ROPE_READY, drop stale entrance-airlock pads
	-- and far-side chasm props (>900u away from every ready peer) so we never stall like 3885/-13311 or 8192/-13412.
	if opts and opts.rope and #ready_peers > 0 then
		local filtered = {}
		for _, c in ipairs(out) do
			local near_rp = false
			for _, rp in ipairs(ready_peers) do
				if (c.pos - rp.pos):Length2D() <= 900 then near_rp = true break end
			end
			local stale_entry = run.stage_start_pos and (c.pos - run.stage_start_pos):Length2D() < 360
				and (ready_peers[1].pos - run.stage_start_pos):Length2D() > 500
			if near_rp and not stale_entry then filtered[#filtered + 1] = c end
		end
		if #filtered > 0 then out = filtered end
	end

	table.sort(out, function(a, b)
		if (a.vis ~= false) ~= (b.vis ~= false) then return a.vis ~= false end
		if math.abs(a.prio - b.prio) > 0.05 then return a.prio < b.prio end
		return (a.pos - pos):Length2D() < (b.pos - pos):Length2D()
	end)
	return out, saw_signal or (#out > 0), peers, ready_peers
end

-- Fallback for cannonball sideshow: if no button/launcher entity was found yet (or while down at the entry arch),
-- climb up onto the visible raised central cannon hill (dz >= +64u) toward cannon props / peers.
function sready.cannon_hill_fallback(hero, pos)
	local best, best_sc = nil, math.huge
	for _, npc in ipairs(__world.npcs()) do
		if npc ~= hero and Entity.IsAlive(npc) and not Entity.IsDormant(npc) and not NPC.IsHero(npc) and not plates.is_old_npc(npc) then
			local nm = (NPC.GetUnitName(npc) or ""):lower()
			if nm ~= "npc_dota_dark_carnival_hero_cannonball"
				and (nm:find("cannon", 1, true) or nm:find("launcher", 1, true))
				and not nm:find("target", 1, true) and not nm:find("duck", 1, true)
				and not nm:find("ring", 1, true) and not nm:find("balloon", 1, true)
				and not nm:find("dummy", 1, true) and not nm:find("gold", 1, true)
				and not nm:find("button", 1, true) and not nm:find("plate", 1, true)
				and not nm:find("debris", 1, true) and not nm:find("projectile", 1, true) then
				local o = Entity.GetAbsOrigin(npc)
				local d = (o - pos):Length2D()
				if d > 110 and d < 3600 and plates.point_visible(o) ~= false and not plates.is_old_point(o, 500) then
					local wp = GridNav.IsTraversable(o) and o or spot.snap_walkable(o, 210)
					if wp then
						local sc = d - math.max(0, (wp.z or pos.z) - pos.z) * 2.5 - 300
						if sc < best_sc then best, best_sc = wp, sc end
					end
				end
			end
		end
	end
	local all_props = plates.get_scene_lists()
	for _, e in ipairs(all_props) do
		if Entities.Contains(e) then
			local m = sready.prop_model(e)
			if m and (m:find("canival_cannon", 1, true) or m:find("cannon", 1, true) or m:find("launcher", 1, true))
				and not m:find("target", 1, true) and not m:find("duck", 1, true)
				and not m:find("ring", 1, true) and not m:find("balloon", 1, true)
				and not m:find("dummy", 1, true) and not m:find("gold", 1, true)
				and not m:find("button", 1, true) and not m:find("plate", 1, true)
				and not m:find("debris", 1, true) and not m:find("projectile", 1, true) then
				local o = Entity.GetAbsOrigin(e)
				local d = (o - pos):Length2D()
				if d > 110 and d < 4600 and not plates.is_old_point(o, 240) then
					local wp = GridNav.IsTraversable(o) and o or spot.snap_walkable(o, 220)
					if wp then
						local sc = d - math.max(0, (wp.z or pos.z) - pos.z) * 2.5
						if sc < best_sc then best, best_sc = wp, sc end
					end
				end
			end
		end
	end
	if not best then
		local room_o = sready.find_room_origin(hero, "cannon")
		if room_o then
			for _, off in ipairs(sready.MAP_OFFSETS.cannon.pts) do
				local o = sready.offset_pt(room_o, off, pos.z)
				local d = (o - pos):Length2D()
				if d > 110 and d < 4800 and not plates.is_old_point(o, 240) then
					local wp = GridNav.IsTraversable(o) and o or spot.snap_walkable(o, 220)
					if wp then
						local sc = d - math.max(0, (wp.z or pos.z) - pos.z) * 2.5
						if sc < best_sc then best, best_sc = wp, sc end
					end
				end
			end
		end
	end
	-- High-ground climb fallback: even if cannon props aren't matched by name, climb up the nearest reachable elevated hill (dz >= +96u)!
	if not best then
		for _, e in ipairs(all_props) do
			if Entities.Contains(e) then
				local o = Entity.GetAbsOrigin(e)
				if o and (o.z or pos.z) >= pos.z + 96 then
					local d = (o - pos):Length2D()
					if d > 180 and d < 3800 and not plates.is_old_point(o, 240) then
						local wp = GridNav.IsTraversable(o) and o or spot.snap_walkable(o, 220)
						if wp and plates.near_path_ok(pos, wp, 160) then
							local sc = d - math.max(0, (o.z or pos.z) - pos.z) * 3.0
							if sc < best_sc then best, best_sc = wp, sc end
						end
					end
				end
			end
		end
	end
	if not best then
		local t_now = now()
		local peers = sready.update_peers(hero, t_now, {cannon = true})
		for _, pr in ipairs(peers) do
			if pr.pos and (pr.pos.z or pos.z) >= pos.z + 48 and (pr.pos - pos):Length2D() > 140 then
				local wp = spot.snap_walkable(pr.pos, 180)
				if wp then
					local d = (wp - pos):Length2D()
					if d < best_sc then best, best_sc = wp, d end
				end
			end
		end
	end
	if best and (best - pos):Length2D() > 110 then
		set_task("sideshow", "cannonball: to cannons")
		walk_to(best)
		return true
	end
	return false
end

-- Walk to the nearest FREE reachable launcher cannon and mount it (entry only, no aiming).
-- Keeps sticky target lock and skips unresponsive/stalled cannons. Umbrella's Cannonball Auto Fire
-- owns the shooting once the hero is inside.
function sready.cannon_mount(hero, only_reachable)
	local pos = Entity.GetAbsOrigin(hero)
	local t = now()
	side.cannon_bad = side.cannon_bad or {}
	local allies = sready.mount_allies(hero, {cannon = true})
	local function is_bad_id(id)
		return id ~= nil and side.cannon_bad[id] ~= nil and t < side.cannon_bad[id]
	end
	local function scan(npc)
		local nm = (NPC.GetUnitName(npc) or ""):lower()
		if nm ~= "npc_dota_dark_carnival_hero_cannonball"
			and (nm:find("cannon", 1, true) or nm:find("launcher", 1, true))
			and not nm:find("target", 1, true) and not nm:find("duck", 1, true)
			and not nm:find("ring", 1, true) and not nm:find("balloon", 1, true)
			and not nm:find("dummy", 1, true) and not nm:find("gold", 1, true)
			and not nm:find("button", 1, true) and not nm:find("plate", 1, true)
			and not nm:find("debris", 1, true) and not nm:find("projectile", 1, true) then
			return true
		end
		return false
	end
	local function build_list(ignore_bad)
		local out_l = {}
		local function add_cand(id, npc, o, prio)
			if (not ignore_bad and is_bad_id(id)) or not o then return end
			local d = (o - pos):Length2D()
			if d >= 4800 or plates.is_old_point(o, 240) then return end
			for _, c in ipairs(out_l) do
				if (c.pos - o):Length2D() < 95 then return end
			end
			local tk, ct = sready.spot_status(hero, pos, o, allies, 105, 135, 185)
			if tk then return end
			local wp = GridNav.IsTraversable(o) and o or spot.snap_walkable(o, 220)
			if not wp then return end
			local reach = plates.near_path_ok(pos, wp, 140)
			out_l[#out_l + 1] = {id = id, npc = npc, pos = o, wp = wp, d = d, reach = reach, taken = tk, contested = ct, prio = prio}
		end
		-- 1) Matching cannon props (NO point_visible gate — the hill top is in high-ground fog from below!)
		local all_props = plates.get_scene_lists()
		local by_m = {}
		for _, e in ipairs(all_props) do
			if Entities.Contains(e) then
				local eid = Entity.GetIndex(e)
				local m = (ignore_bad or not is_bad_id(eid)) and sready.prop_model(e) or nil
				local o = Entity.GetAbsOrigin(e)
				if m and o and (o - pos):Length2D() < 4800 then
					if (m:find("canival_cannon", 1, true) or m:find("cannon", 1, true) or m:find("launcher", 1, true))
						and not m:find("target", 1, true) and not m:find("duck", 1, true)
						and not m:find("ring", 1, true) and not m:find("balloon", 1, true)
						and not m:find("dummy", 1, true) and not m:find("gold", 1, true)
						and not m:find("button", 1, true) and not m:find("plate", 1, true)
						and not m:find("debris", 1, true) and not m:find("projectile", 1, true) then
						add_cand(eid, nil, o, 1.0)
					else
						local g = by_m[m]
						if not g then g = {}; by_m[m] = g end
						g[#g + 1] = {id = eid, pos = o}
					end
				end
			end
		end
		-- 2) Model-agnostic 2x2 elevated cannon pedestal detector (4 identical props spaced ~256u apart)
		for _, g in pairs(by_m) do
			if #g == 4 then
				local cx = (g[1].pos.x + g[2].pos.x + g[3].pos.x + g[4].pos.x) * 0.25
				local cy = (g[1].pos.y + g[2].pos.y + g[3].pos.y + g[4].pos.y) * 0.25
				local rmin, rmax, zmin, zmax = math.huge, 0, math.huge, -math.huge
				for _, p4 in ipairs(g) do
					local rd = math.sqrt((p4.pos.x - cx) ^ 2 + (p4.pos.y - cy) ^ 2)
					if rd < rmin then rmin = rd end
					if rd > rmax then rmax = rd end
					if p4.pos.z < zmin then zmin = p4.pos.z end
					if p4.pos.z > zmax then zmax = p4.pos.z end
				end
				if (zmax - zmin) <= 40 and rmin >= 140 and rmax <= 230 and rmax <= rmin * 1.20 then
					local min_edge = math.huge
					for a = 1, 4 do
						for b = a + 1, 4 do
							local ed = (g[a].pos - g[b].pos):Length2D()
							if ed < min_edge then min_edge = ed end
						end
					end
					if min_edge >= 200 and min_edge <= 320 then
						for _, p4 in ipairs(g) do
							add_cand("sq_cannon_" .. tostring(p4.id), nil, p4.pos, 1.3)
						end
					end
				end
			end
		end
		-- 3) Exact Valve MAP_OFFSETS from room origin (logic entity, cannon props, 2x2 square, or verified hill center)
		local room_o = sready.find_room_origin(hero, "cannon")
		if room_o then
			for i, off in ipairs(sready.MAP_OFFSETS.cannon.pts) do
				local o = sready.offset_pt(room_o, off, pos.z)
				add_cand("map_cannon_" .. i, nil, o, 1.8)
			end
		end
		-- 4) Cannon NPCs (if any are networked)
		for _, npc in ipairs(__world.npcs()) do
			if npc ~= hero and Entity.IsAlive(npc) and not Entity.IsDormant(npc) and not NPC.IsHero(npc) and not plates.is_old_npc(npc) then
				if scan(npc) and not sready.npc_is_occupied(hero, npc, allies, 135) then
					add_cand(Entity.GetIndex(npc), npc, Entity.GetAbsOrigin(npc), 2.5)
				end
			end
		end
		return out_l
	end
	local list = build_list(false)
	if #list == 0 and next(side.cannon_bad) ~= nil then
		side.cannon_bad = {}
		list = build_list(true)
	end
	if #list == 0 then
		side.cannon_tgt = nil
		if t - (sready.last_mount_nav_clear or 0) >= 1.2 then
			sready.last_mount_nav_clear = t
			plates.clear_nav_cache()
		end
		if ui.debug:Get() and not side.cannon_diag_logged then
			side.cannon_diag_logged = true
			local hi = {}
			for _, e in ipairs(plates.get_scene_lists()) do
				if Entities.Contains(e) and #hi < 8 then
					local o = Entity.GetAbsOrigin(e)
					local m = sready.prop_model(e)
					if o and m and (o - pos):Length2D() < 4500 and (o.z or 0) >= (pos.z or 0) + 64 then
						hi[#hi + 1] = string.format("%s@%.0f,%.0f,%.0f", m:match("([^/\\]+)$") or m, o.x, o.y, o.z)
					end
				end
			end
			log("cannonball diag: 0 candidates", string.format("me=%.0f,%.0f,%.0f hi=[%s]", pos.x, pos.y, pos.z, table.concat(hi, ",")))
		end
		return false
	end
	table.sort(list, function(a, b)
		if a.contested ~= b.contested then return not a.contested end
		if a.reach ~= b.reach then return a.reach end
		if a.prio ~= b.prio then return a.prio < b.prio end
		return a.d < b.d
	end)
	local best = nil
	local have_free_uncontested = list[1] and not list[1].contested
	if side.cannon_tgt then
		for _, c in ipairs(list) do
			if not c.taken and (not c.contested or not have_free_uncontested) and ((c.npc and side.cannon_tgt.npc and c.npc == side.cannon_tgt.npc)
				or (side.cannon_tgt.id ~= nil and c.id == side.cannon_tgt.id)
				or (not c.npc and side.cannon_tgt.pos and (c.pos - side.cannon_tgt.pos):Length2D() < 80)) then
				best = c
				break
			end
		end
	end
	if not best then
		best = list[1]
		side.cannon_tgt = best and {npc = best.npc, pos = best.pos, id = best.id} or nil
		side.cannon_try = 0
		side.cannon_mount_id, side.cannon_mount_since = nil, nil
	end
	if not best or (only_reachable and not best.reach) then
		if only_reachable and t - (sready.last_mount_nav_clear or 0) >= 1.2 then
			sready.last_mount_nav_clear = t
			plates.clear_nav_cache()
		end
		return false
	end
	local d_wp = (best.wp - pos):Length2D()
	if d_wp > 140 and stalled(pos, best.wp, 4.5) then
		side.cannon_bad[best.id] = t + 7.0
		side.cannon_tgt, side.cannon_mount_id, side.cannon_mount_since = nil, nil, nil
		return true
	end
	set_task("sideshow", "cannonball: enter cannon")
	if best.npc then
		if best.d <= 220 then
			if side.cannon_mount_id ~= best.id or not side.cannon_mount_since then
				side.cannon_mount_id, side.cannon_mount_since = best.id, t
			elseif t - side.cannon_mount_since > 4.8 then
				side.cannon_bad[best.id] = t + 8.0
				side.cannon_tgt, side.cannon_mount_id, side.cannon_mount_since = nil, nil, nil
				log("cannonball: skipping unresponsive cannon", best.id)
				return true
			end
			if t >= (side.cannon_click_t or 0) then
				side.cannon_click_t = t + 0.65
				side.cannon_try = (side.cannon_try or 0) + 1
				local mode = (side.cannon_try - 1) % 3
				run.last_move = nil
				if mode == 0 then
					order(ORDER.DOTA_UNIT_ORDER_MOVE_TO_TARGET, best.npc, nil, nil, true)
				elseif mode == 1 then
					order(ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET, best.npc, nil, nil, true)
				else
					move_to(best.wp, false)
				end
			end
			return true
		end
		side.cannon_mount_id, side.cannon_mount_since = best.id, nil
		walk_to(best.wp, false)
		return true
	end
	if d_wp > 105 then
		side.cannon_mount_id, side.cannon_mount_since = best.id, nil
		walk_to(best.wp, false)
	else
		if side.cannon_mount_id ~= best.id or not side.cannon_mount_since then
			side.cannon_mount_id, side.cannon_mount_since = best.id, t
		elseif t - side.cannon_mount_since > 3.8 then
			side.cannon_bad[best.id] = t + 8.0
			side.cannon_tgt, side.cannon_mount_id, side.cannon_mount_since = nil, nil, nil
			log("cannonball: skipping unresponsive trigger", best.id)
			return true
		end
		if d_wp > 35 then
			move_to(best.wp, false)
		elseif (best.pos - pos):Length2D() > 30 then
			move_to(best.pos, false)
		end
	end
	return true
end

-- Walk to the nearest FREE reachable unicycle/vehicle and mount it (entry only; Umbrella owns the race).
function sready.unicycle_mount(hero, only_reachable)
	local pos = Entity.GetAbsOrigin(hero)
	local t = now()
	local allies = sready.mount_allies(hero, {unicycle = true})
	side.uni_bad = side.uni_bad or {}
	local function is_bad_id(id)
		return id ~= nil and side.uni_bad[id] ~= nil and t < side.uni_bad[id]
	end
	local list = {}
	local function add_cand(id, npc, o, prio)
		if is_bad_id(id) or not o then return end
		local d = (o - pos):Length2D()
		if d >= 5500 or plates.is_old_point(o, 260) then return end
		for _, c in ipairs(list) do
			if (c.pos - o):Length2D() < 95 then return end
		end
		local tk, ct = sready.spot_status(hero, pos, o, allies, 140, 175, 260)
		if tk then return end
		local wp = GridNav.IsTraversable(o) and o or spot.snap_walkable(o, 180)
		if not wp then return end
		local reach = plates.near_path_ok(pos, wp, 140)
		list[#list + 1] = {id = id, npc = npc, pos = o, wp = wp, d = d, reach = reach, taken = tk, contested = ct, prio = prio}
	end
	local all_props = plates.get_scene_lists()
	for _, e in ipairs(all_props) do
		if Entities.Contains(e) then
			local eid = Entity.GetIndex(e)
			local m = not is_bad_id(eid) and sready.prop_model(e) or nil
			if m and (m:find("unicycle", 1, true) or m:find("motorcycle", 1, true) or m:find("motorbike", 1, true))
				and not m:find("target", 1, true) and not m:find("debris", 1, true)
				and not m:find("projectile", 1, true) and not m:find("dummy", 1, true)
				and not m:find("button", 1, true) and not m:find("plate", 1, true) then
				add_cand(eid, nil, Entity.GetAbsOrigin(e), 1)
			end
		end
	end
	local room_o = sready.find_room_origin(hero, "unicycle")
	if room_o then
		for i, off in ipairs(sready.MAP_OFFSETS.unicycle.pts) do
			local o = sready.offset_pt(room_o, off, pos.z)
			add_cand("map_uni_" .. i, nil, o, 2)
		end
	end
	for _, n in ipairs(__world.npcs()) do
		if n ~= hero and Entity.IsAlive(n) and not Entity.IsDormant(n) and not NPC.IsHero(n) and not plates.is_old_npc(n) then
			local ln = (NPC.GetUnitName(n) or ""):lower()
			local skip_n = ln == "npc_dota_dark_carnival_unicycle_race"
				or ln:find("thinker", 1, true) or ln:find("target", 1, true)
				or ln:find("banana", 1, true) or ln:find("coin", 1, true)
				or ln:find("pickup", 1, true) or ln:find("drop", 1, true)
				or ln:find("button", 1, true) or ln:find("plate", 1, true)
				or ln:find("dummy", 1, true)
			local is_veh = not skip_n and (ln == "npc_dota_ringmaster_unicycle"
				or ln:find("unicycle", 1, true) ~= nil
				or ln:find("motorcycle", 1, true) ~= nil
				or ln:find("motorbike", 1, true) ~= nil
				or (ln:find("bike", 1, true) ~= nil and not ln:find("spike", 1, true))
				or ln:find("vehicle", 1, true) ~= nil)
			if is_veh and not sready.npc_is_occupied(hero, n, allies, 175) then
				add_cand(Entity.GetIndex(n), n, Entity.GetAbsOrigin(n), 3)
			end
		end
	end
	if #list == 0 then
		side.uni_tgt = nil
		return false
	end
	table.sort(list, function(a, b)
		if a.contested ~= b.contested then return not a.contested end
		if a.reach ~= b.reach then return a.reach end
		if a.prio ~= b.prio then return a.prio < b.prio end
		return a.d < b.d
	end)
	local best = nil
	local have_free_uncontested = list[1] and not list[1].contested
	if side.uni_tgt then
		for _, c in ipairs(list) do
			if not c.taken and (not c.contested or not have_free_uncontested) and ((c.npc and side.uni_tgt.npc and c.npc == side.uni_tgt.npc)
				or (side.uni_tgt.id ~= nil and c.id == side.uni_tgt.id)
				or (not c.npc and side.uni_tgt.pos and (c.pos - side.uni_tgt.pos):Length2D() < 80)) then
				best = c
				break
			end
		end
	end
	if not best then
		best = list[1]
		side.uni_tgt = best and {npc = best.npc, pos = best.pos, id = best.id} or nil
		side.uni_mount_id, side.uni_mount_since = nil, nil
	end
	if not best or (only_reachable and not best.reach) then
		if only_reachable and t - (sready.last_mount_nav_clear or 0) >= 1.2 then
			sready.last_mount_nav_clear = t
			plates.clear_nav_cache()
		end
		return false
	end
	local d_wp = (best.wp - pos):Length2D()
	if d_wp > 140 and stalled(pos, best.wp, 3.0) then
		side.uni_bad[best.id] = t + 8.0
		side.uni_tgt, side.uni_mount_id, side.uni_mount_since = nil, nil, nil
		return true
	end
	set_task("sideshow", "unicycle: getting on")
	if best.npc then
		if best.d > 190 then
			side.uni_mount_id, side.uni_mount_since = best.id, nil
			walk_to(best.wp, false)
		else
			if side.uni_mount_id ~= best.id or not side.uni_mount_since then
				side.uni_mount_id, side.uni_mount_since = best.id, t
			elseif t - side.uni_mount_since > 4.5 then
				side.uni_bad[best.id] = t + 9.0
				side.uni_tgt, side.uni_mount_id, side.uni_mount_since = nil, nil, nil
				log("unicycle: skipping unresponsive ride", best.id)
				return true
			end
			if t >= (side.uni_mount_flip or 0) then
				side.uni_mount_flip = t + 0.70
				run.last_move = nil
				order(ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET, best.npc, nil, nil, true)
			else
				move_to(best.wp, false)
			end
		end
		return true
	end
	if d_wp > 105 then
		side.uni_mount_id, side.uni_mount_since = best.id, nil
		walk_to(best.wp, false)
	else
		if side.uni_mount_id ~= best.id or not side.uni_mount_since then
			side.uni_mount_id, side.uni_mount_since = best.id, t
		elseif t - side.uni_mount_since > 3.8 then
			side.uni_bad[best.id] = t + 9.0
			side.uni_tgt, side.uni_mount_id, side.uni_mount_since = nil, nil, nil
			log("unicycle: skipping unresponsive trigger", best.id)
			return true
		end
		if d_wp > 35 then
			move_to(best.wp, false)
		elseif (best.pos - pos):Length2D() > 30 then
			move_to(best.pos, false)
		end
	end
	return true
end

-- Collect all alive ally heroes from BOTH Heroes.GetAll() and NPCs.GetAll() (deduped),
-- tagging which allies are already mounted/ready so minigame mounts never target occupied spots.
function sready.mount_allies(hero, opts)
	local team = Entity.GetTeamNum(hero)
	local seen, out = {}, {}
	local function add_hero(u)
		if not u or u == hero or not Entity.IsAlive(u) or Entity.GetTeamNum(u) ~= team then return end
		if not NPC.IsHero(u) or NPC.IsIllusion(u) or fight.is_double(u) then return end
		local idx = Entity.GetIndex(u)
		if seen[idx] then return end
		seen[idx] = true
		local p = Entity.GetAbsOrigin(u)
		if not p then return end
		local mounted = sready.has_ready_mod(u, opts)
		if not mounted and opts and opts.unicycle then
			local um = side.all_mods_str(u)
			if um:find("unicycle", 1, true) or um:find("motorcycle", 1, true)
				or um:find("motorbike", 1, true) or um:find("vehicle", 1, true) then
				mounted = true
			end
		end
		out[#out + 1] = {unit = u, pos = p, idx = idx, mounted = mounted}
	end
	for _, u in ipairs(Heroes.GetAll()) do add_hero(u) end
	for _, u in ipairs(__world.npcs()) do add_hero(u) end
	return out
end

-- Check whether a mount spot `pt` is already occupied by an ally (wider radius for already-mounted allies)
-- or contested by an unmounted ally who is clearly closer to it than us.
function sready.spot_status(hero, pos, pt, allies, free_r, mounted_r, contest_r)
	local my_d = (pt - pos):Length2D()
	local my_idx = Entity.GetIndex(hero)
	local contested = false
	for _, a in ipairs(allies) do
		local ad = (a.pos - pt):Length2D()
		if a.mounted and ad < (mounted_r or free_r) then
			return true, true
		end
		if ad < free_r then
			return true, true
		end
		if contest_r and not a.mounted and ad < contest_r then
			if ad + 55 < my_d or (math.abs(ad - my_d) <= 55 and a.idx < my_idx) then
				contested = true
			end
		end
	end
	return false, contested
end

-- True when a vehicle/mount NPC already belongs to / is being ridden by a teammate
function sready.npc_is_occupied(hero, n, allies, rad)
	if not n then return false end
	if NPC.IsRunning(n) then return true end
	for _, m in ipairs(NPC.GetModifiers(n) or {}) do
		local mn = (Modifier.GetName(m) or ""):lower()
		if mn:find("rider", 1, true) or mn:find("mounted", 1, true)
			or mn:find("occupied", 1, true) or mn:find("in_use", 1, true)
			or mn:find("driver", 1, true) then
			return true
		end
	end
	local o = Entity.GetAbsOrigin(n)
	if o then
		for _, a in ipairs(allies) do
			if (a.pos - o):Length2D() < (rad or 180) then return true end
		end
	end
	return false
end

-- Walk to the nearest FREE reachable Rolling Globe unit and mount it (entry only; Umbrella owns the roll).
function sready.globe_mount(hero, only_reachable)
	local pos = Entity.GetAbsOrigin(hero)
	local t = now()
	local g = side.globe
	g.bad_mounts = g.bad_mounts or {}
	local allies = sready.mount_allies(hero, {globe = true})
	-- Also track ACTUALLY occupied ball NPCs (moving, rider modifier, or ally hero standing/mounted right on it!).
	-- NEVER mark a stationary, riderless globe NPC as occupied just because Entity.IsSameTeam(hero, n) is true!
	local occupied_balls = {}
	for _, n in ipairs(__world.npcs()) do
		if n ~= hero and Entity.IsAlive(n) and not Entity.IsDormant(n) and not NPC.IsHero(n) then
			local ln = (NPC.GetUnitName(n) or ""):lower()
			if ln ~= "npc_dota_dark_carnival_rolling_globe"
				and (ln:find("rolling_globe", 1, true) or ln:find("globe", 1, true)
					or ln:find("carnival_ball", 1, true) or ln:find("ball", 1, true))
				and not ln:find("cannon", 1, true) and not ln:find("fireball", 1, true)
				and not ln:find("snowball", 1, true) and not ln:find("drop", 1, true) then
				if sready.npc_is_occupied(hero, n, allies, 155) then
					local bo = Entity.GetAbsOrigin(n)
					if bo then occupied_balls[#occupied_balls + 1] = bo end
				end
			end
		end
	end
	local function is_bad_id(id)
		return id ~= nil and g.bad_mounts[id] ~= nil and t < g.bad_mounts[id]
	end
	local function eval_taken(pt)
		local tk, ct = sready.spot_status(hero, pos, pt, allies, 130, 175, 260)
		if tk then return true, true end
		for _, bo in ipairs(occupied_balls) do
			if (bo - pt):Length2D() < 165 then return true, true end
		end
		return false, ct
	end
	local function build_list(ignore_bad)
		local out_l = {}
		local function add_cand(id, npc, o, prio, check_dz)
			if (not ignore_bad and is_bad_id(id)) or not o then return end
			local d = (o - pos):Length2D()
			if d >= 4600 or plates.is_old_point(o, 240) then return end
			if check_dz and math.abs((o.z or pos.z) - pos.z) > 320 then return end
			for _, c in ipairs(out_l) do
				if (c.pos - o):Length2D() < 110 then return end
			end
			local wp = GridNav.IsTraversable(o) and o or spot.snap_walkable(o, 180)
			if not wp then return end
			local tk, ct = eval_taken(o)
			if tk then return end
			local reach = plates.near_path_ok(pos, wp, 140)
			out_l[#out_l + 1] = {id = id, npc = npc, pos = o, wp = wp, d = d, reach = reach, taken = tk, contested = ct, prio = prio}
		end
		-- 1) Untouched static carnival_ball props FIRST (free balls have green overhead arrows, NO ally selection ring!)
		local all_props = plates.get_scene_lists()
		for _, e in ipairs(all_props) do
			if Entities.Contains(e) then
				local eid = Entity.GetIndex(e)
				local m = (ignore_bad or not is_bad_id(eid)) and sready.prop_model(e) or nil
				if m and (m:find("carnival_ball", 1, true) or m:find("rolling_globe", 1, true) or m:find("globe", 1, true))
					and not m:find("target", 1, true) and not m:find("cannon", 1, true)
					and not m:find("debris", 1, true) and not m:find("projectile", 1, true)
					and not m:find("dummy", 1, true) and not m:find("button", 1, true) and not m:find("plate", 1, true) then
					add_cand(eid, nil, Entity.GetAbsOrigin(e), 1, true)
				end
			end
		end
		-- 2) Exact Valve MAP_OFFSETS start triggers (covers fogged free balls across the arena!)
		local room_o = sready.find_room_origin(hero, "globe")
		if room_o then
			for i, off in ipairs(sready.MAP_OFFSETS.globe.pts) do
				local o = sready.offset_pt(room_o, off, pos.z)
				add_cand("map_globe_" .. i, nil, o, 2, false)
			end
		end
		-- 3) Stationary, unoccupied globe NPC fallback (regardless of team — free mounts can spawn on TEAM_GOODGUYS!)
		for _, n in ipairs(__world.npcs()) do
			if n ~= hero and Entity.IsAlive(n) and not Entity.IsDormant(n) and not NPC.IsHero(n)
				and not plates.is_old_npc(n) then
				local ln = (NPC.GetUnitName(n) or ""):lower()
				local skip_n = ln == "npc_dota_dark_carnival_rolling_globe"
					or ln:find("thinker", 1, true) or ln:find("target", 1, true) or ln:find("cannon", 1, true)
					or ln:find("fireball", 1, true) or ln:find("snowball", 1, true) or ln:find("bone_ball", 1, true)
					or ln:find("bomb", 1, true) or ln:find("drop", 1, true) or ln:find("pickup", 1, true)
					or ln:find("button", 1, true) or ln:find("plate", 1, true) or ln:find("dummy", 1, true)
				local ok_m = not skip_n and (ln:find("rolling_globe", 1, true) ~= nil or ln:find("globe", 1, true) ~= nil
					or ln:find("carnival_ball", 1, true) ~= nil or ln:find("balloon", 1, true) ~= nil
					or ln:find("sphere", 1, true) ~= nil or ln:find("ball", 1, true) ~= nil)
				if ok_m and not sready.npc_is_occupied(hero, n, allies, 155) then
					add_cand(Entity.GetIndex(n), n, Entity.GetAbsOrigin(n), 3, true)
				end
			end
		end
		return out_l
	end
	local list = build_list(false)
	if #list == 0 and next(g.bad_mounts) ~= nil then
		g.bad_mounts = {}
		list = build_list(true)
	end
	if #list == 0 then
		g.tgt = nil
		if t - (g.last_nav_clear or 0) >= 1.2 then
			g.last_nav_clear = t
			plates.clear_nav_cache()
		end
		return false
	end
	table.sort(list, function(a, b)
		if a.contested ~= b.contested then return not a.contested end
		if a.reach ~= b.reach then return a.reach end
		if a.prio ~= b.prio then return a.prio < b.prio end
		return a.d < b.d
	end)
	local best = nil
	local have_free_uncontested = list[1] and not list[1].contested
	if g.tgt then
		for _, c in ipairs(list) do
			if not c.taken and (not c.contested or not have_free_uncontested) and ((c.npc and g.tgt.npc and c.npc == g.tgt.npc)
				or (g.tgt.id ~= nil and c.id == g.tgt.id)
				or (not c.npc and g.tgt.pos and (c.pos - g.tgt.pos):Length2D() < 90)) then
				best = c
				break
			end
		end
	end
	if not best then
		best = list[1]
		g.tgt = best and {npc = best.npc, pos = best.pos, id = best.id} or nil
		g.mount_id, g.mount_since = nil, nil
	end
	if not best or (only_reachable and not best.reach) then
		if only_reachable and t - (sready.last_mount_nav_clear or 0) >= 1.2 then
			sready.last_mount_nav_clear = t
			plates.clear_nav_cache()
		end
		return false
	end
	local d_wp = (best.wp - pos):Length2D()
	if d_wp > 140 and stalled(pos, best.wp, 3.0) then
		g.bad_mounts[best.id] = t + 8.0
		g.tgt, g.mount_id, g.mount_since = nil, nil, nil
		return true
	end
	set_task("sideshow", "globe: mount")
	if best.npc then
		if best.d > 190 then
			g.mount_id, g.mount_since = best.id, nil
			walk_to(best.wp, false)
		else
			if g.mount_id ~= best.id or not g.mount_since then
				g.mount_id, g.mount_since = best.id, t
			elseif t - g.mount_since > 4.5 then
				g.bad_mounts[best.id] = t + 9.0
				g.tgt, g.mount_id, g.mount_since = nil, nil, nil
				log("globe: skipping unresponsive mount", best.id)
				return true
			end
			if t >= (g.mount_flip or 0) then
				g.mount_flip = t + 0.70
				run.last_move = nil
				order(Entity.IsSameTeam(hero, best.npc) and ORDER.DOTA_UNIT_ORDER_MOVE_TO_TARGET or ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET, best.npc, nil, nil, true)
			else
				move_to(best.pos, false)
			end
		end
		return true
	end
	if d_wp > 105 then
		g.mount_id, g.mount_since = best.id, nil
		walk_to(best.wp, false)
	else
		if g.mount_id ~= best.id or not g.mount_since then
			g.mount_id, g.mount_since = best.id, t
		elseif t - g.mount_since > 3.8 then
			g.bad_mounts[best.id] = t + 9.0
			g.tgt, g.mount_id, g.mount_since = nil, nil, nil
			log("globe: skipping unresponsive trigger", best.id)
			return true
		end
		if d_wp > 35 then
			move_to(best.wp, false)
		elseif (best.pos - pos):Length2D() > 30 then
			move_to(best.pos, false)
		end
	end
	return true
end

-- Tightrope entry: walk onto the nearest FREE reachable tightrope launch pad (entry only; Umbrella owns the walk).
-- Checks verified MAP_OFFSETS, visible button props / glowing pads, rope NPCs, ally lane extrapolation, and near rope props.
function sready.rope_mount(hero)
	local pos = Entity.GetAbsOrigin(hero)
	local t = now()
	rope.bad_ents = rope.bad_ents or {}
	local allies = sready.mount_allies(hero, {rope = true})
	-- Track allies already walking across a tightrope lane (they move >110u east over the chasm,
	-- so proximity alone would stop seeing that lane as occupied!).
	local walking_allies, ready_allies = {}, {}
	for _, a in ipairs(allies) do
		if NPC.HasModifier(a.unit, ROPE_WALKING) then
			walking_allies[#walking_allies + 1] = a
		elseif NPC.HasModifier(a.unit, ROPE_READY) then
			ready_allies[#ready_allies + 1] = a
		end
	end
	local function lane_occupied(o)
		for _, wa in ipairs(walking_allies) do
			if math.abs(wa.pos.y - o.y) < 88 and wa.pos.x >= o.x - 160 then
				return true
			end
		end
		return false
	end
	local function is_bad_id(id)
		return id ~= nil and rope.bad_ents[id] ~= nil and t < rope.bad_ents[id]
	end
	local all_props = plates.get_scene_lists()
	local btn_props, rope_props = {}, {}
	for _, e in ipairs(all_props) do
		if Entities.Contains(e) then
			local m = plates.prop_model(e)
			if m then
				local o = Entity.GetAbsOrigin(e)
				if o and (o - pos):Length2D() < 2600 then
					if plates.is_button_model(m) then
						btn_props[#btn_props + 1] = o
					elseif m:find("tight_rope", 1, true) then
						rope_props[#rope_props + 1] = o
					end
				end
			end
		end
	end

	local function build_list(ignore_bad)
		local list = {}
		local function add_cand(id, npc, o, prio, check_dz)
			if (not ignore_bad and is_bad_id(id)) or not o then return end
			local d = (o - pos):Length2D()
			if d >= 3200 or plates.is_old_point(o, 240) then return end
			if run.stage_start_pos and (o - run.stage_start_pos):Length2D() < 160
				and (t - (run.stage_start_at or 0)) < 2.0 then
				return
			end
			if check_dz and math.abs((o.z or pos.z) - pos.z) > 220 then return end
			for _, c in ipairs(list) do
				if (c.pos - o):Length2D() < 95 then return end
			end
			if lane_occupied(o) then return end
			local tk, ct = sready.spot_status(hero, pos, o, allies, 90, 110, 155)
			if tk then return end
			local wp = GridNav.IsTraversable(o) and o or spot.snap_walkable(o, 180)
			if not wp then return end
			local reach = plates.near_path_ok(pos, wp, 120)
			if not reach then return end
			list[#list + 1] = {id = id, npc = npc, pos = o, wp = wp, d = d, reach = reach, taken = tk, contested = ct, prio = prio}
		end

		-- 1) Exact Valve MAP_OFFSETS from verified `npc_dota_dark_carnival_tight_rope` center entity
		local room_o = sready.find_room_origin(hero, "rope")
		if room_o then
			for i, off in ipairs(sready.MAP_OFFSETS.rope.pts) do
				local pt = sready.offset_pt(room_o, off, pos.z)
				local best_pd, snap = 160, nil
				for _, bo in ipairs(btn_props) do
					if math.abs((bo.z or pos.z) - pos.z) <= 180 then
						local pd = (bo - pt):Length2D()
						if pd < best_pd then best_pd, snap = pd, bo end
					end
				end
				add_cand("map_rope_" .. i, nil, snap or pt, 1.0, false)
			end
		end

		-- 2) Particle-tracked glowing start pads + visible C_DynamicProp start buttons
		-- (skip pre-curtain PLATE buttons if curtain already opened from them!)
		side.prune_fx(t)
		for idx_p, pd in pairs(side.pads) do
			if pd.pos and plates.point_visible(pd.pos) ~= false
				and (not rope.pre_curtain_pos or (pd.pos - rope.pre_curtain_pos):Length2D() > 420) then
				add_cand("pad_fx_" .. tostring(idx_p), nil, pd.pos, 1.3, true)
			end
		end
		for bi, bo in ipairs(btn_props) do
			if plates.point_visible(bo) ~= false
				and (not rope.pre_curtain_pos or (bo - rope.pre_curtain_pos):Length2D() > 420) then
				add_cand("btn_prop_" .. bi, nil, bo, 1.5, true)
			end
		end

		-- 3) Tightrope launch NPCs (if any are networked)
		for _, n in ipairs(__world.npcs()) do
			if n ~= hero and Entity.IsAlive(n) and not Entity.IsDormant(n) and not NPC.IsHero(n) and not plates.is_old_npc(n) then
				local ln = (NPC.GetUnitName(n) or ""):lower()
				if ln ~= "npc_dota_dark_carnival_tight_rope"
					and not ln:find("dagger", 1, true) and not ln:find("thinker", 1, true)
					and not ln:find("target", 1, true) and not ln:find("dummy", 1, true)
					and (ln:find("tight_rope", 1, true) or ln:find("rope", 1, true))
					and not sready.npc_is_occupied(hero, n, allies, 110) then
					add_cand(Entity.GetIndex(n), n, Entity.GetAbsOrigin(n), 1.8, true)
				end
			end
		end

		-- 4) Ally lane extrapolation (4 parallel tightropes spaced ~195u apart in Y along the chasm launch edge)
		local ref_allies = (#ready_allies > 0) and ready_allies or walking_allies
		if #ref_allies > 0 then
			local launch_x = nil
			if #ready_allies > 0 then
				launch_x = ready_allies[1].pos.x
			elseif rope.ready_pos then
				launch_x = rope.ready_pos.x
			else
				-- Scan east (+X) from hero to find the chasm launch edge
				local ay0 = ref_allies[1].pos.y
				for dx = 0, 1200, 48 do
					local probe = Vector(pos.x + dx, ay0, pos.z)
					if GridNav.IsTraversable(probe) then
						launch_x = probe.x
					elseif launch_x then
						break
					end
				end
			end
			if launch_x then
				for ai, ra in ipairs(ref_allies) do
					for _, k in ipairs({-3, -2, -1, 1, 2, 3}) do
						local cy = ra.pos.y + k * 195
						local cand = Vector(launch_x, cy, pos.z)
						-- Only accept real chasm-edge launch pads (walkable here, chasm 180u to the east)
						if GridNav.IsTraversable(cand) and not GridNav.IsTraversable(Vector(cand.x + 180, cy, pos.z)) then
							add_cand("lane_" .. ai .. "_" .. k, nil, cand, 2.1, false)
						end
					end
				end
			end
		end

		-- 5) Near-side tight_rope C_DynamicProp anchor positions (actual position snapped to ledge — NEVER minus 3520!)
		for ri, ro in ipairs(rope_props) do
			if (ro - pos):Length2D() < 2200 then
				add_cand("rope_prop_" .. ri, nil, ro, 2.5, true)
			end
		end

		-- 5c) Per-lane TightRope ability entities (`C_DOTA_Ability_DarkCarnival_TightRope_Jump` / `..._Shield`):
		-- the [bdump] entity survey showed these sitting on the launch ledges (x~5643, y~737/1122/1300).
		-- They are the actual per-lane buttons: the bot never stepped on the free one and stood
		-- ~2s "searching" at the mid curtain. Treat their positions as mount pads.
		for _, e in ipairs(__world.entities()) do
			if e ~= hero then
				local okc, cn = pcall(Entity.GetClassName, e)
				local cls = okc and cn and cn:lower() or ""
				if cls:find("tight_rope", 1, true) then
					local ok_o, o = pcall(Entity.GetAbsOrigin, e)
					if ok_o and o and (o - pos):Length2D() < 2400 then
						add_cand("rope_ab_" .. tostring(Entity.GetIndex(e)), nil, o, 1.45, true)
					end
				end
			end
		end
		return list
	end

	local list = build_list(false)
	if #list == 0 and next(rope.bad_ents) ~= nil then
		rope.bad_ents = {}
		list = build_list(true)
	end
	if #list == 0 then
		rope.tgt = nil
		if t - (rope.last_nav_clear or 0) >= 1.2 then
			rope.last_nav_clear = t
			plates.clear_nav_cache()
		end
		return false
	end
	table.sort(list, function(a, b)
		if a.contested ~= b.contested then return not a.contested end
		if math.abs(a.prio - b.prio) > 0.05 then return a.prio < b.prio end
		return a.d < b.d
	end)
	local best = nil
	local have_free_uncontested = list[1] and not list[1].contested
	if rope.tgt then
		for _, c in ipairs(list) do
			if not c.taken and (not c.contested or not have_free_uncontested) and ((c.npc and rope.tgt.npc and c.npc == rope.tgt.npc)
				or (rope.tgt.id ~= nil and c.id == rope.tgt.id)
				or (not c.npc and rope.tgt.pos and (c.pos - rope.tgt.pos):Length2D() < 80)) then
				best = c
				break
			end
		end
	end
	if not best then
		best = list[1]
		rope.tgt = best and {npc = best.npc, pos = best.pos, id = best.id} or nil
		rope.mount_id, rope.mount_since = nil, nil
	end
	if not best then return false end
	set_task("sideshow", "balance act: onto rope")
	local d_wp = (best.wp - pos):Length2D()
	if d_wp > 140 and stalled(pos, best.wp, 2.5) then
		rope.bad_ents[best.id] = t + 8.0
		rope.tgt, rope.mount_id, rope.mount_since = nil, nil, nil
		return true
	end
	if best.npc then
		if d_wp > 140 then
			rope.mount_id, rope.mount_since = best.id, nil
			walk_to(best.wp, false)
		else
			if rope.mount_id ~= best.id or not rope.mount_since then
				rope.mount_id, rope.mount_since = best.id, t
			elseif t - rope.mount_since > 3.5 then
				rope.bad_ents[best.id] = t + 8.0
				rope.tgt, rope.mount_id, rope.mount_since = nil, nil, nil
				return true
			end
			if t >= (rope.mount_flip or 0) then
				rope.mount_flip = t + 0.65
				run.last_move = nil
				order(ORDER.DOTA_UNIT_ORDER_MOVE_TO_TARGET, best.npc, nil, nil, true)
			else
				move_to(best.wp, false)
			end
		end
		return true
	end
	if d_wp > 105 then
		rope.mount_id, rope.mount_since = best.id, nil
		walk_to(best.wp, false)
	else
		if rope.mount_id ~= best.id or not rope.mount_since then
			rope.mount_id, rope.mount_since = best.id, t
		elseif t - rope.mount_since > 3.6 then
			rope.bad_ents[best.id] = t + 8.0
			rope.tgt, rope.mount_id, rope.mount_since = nil, nil, nil
			return true
		end
		if d_wp > 35 then
			move_to(best.wp, false)
		elseif (best.pos - pos):Length2D() > 30 then
			-- Nudge onto exact launch trigger center when snap_walkable stopped slightly short of the pad
			move_to(best.pos, false)
		end
	end
	return true
end

-- Stage 3-3 Holdout (bridges / stadium): locate the exact 2x2 square of 4 pressure_trigger props
-- (distinct from 1x4 airlock door rows), navigate out of fog toward holdout_logic if hidden,
-- claim the nearest free corner, yield on ally overlap, and hold calmly once PLATE is active.
function sready.holdout_plate_step(hero)
	local enc = run.encounter or ""
	if sready.enc ~= enc then sready.reset(enc) end
	local pos = Entity.GetAbsOrigin(hero)
	local t = now()
	local all_props = plates.get_scene_lists()
	local hlogic = run.ent_cache and run.ent_cache.holdout_logic
	if hlogic and not Entities.Contains(hlogic) then hlogic = nil end
	local is_holdout = (hlogic ~= nil) or (enc:lower():find("holdout", 1, true) ~= nil)
	local peers, ready_peers, team_c = plates.ally_info(hero)
	local start_old = plates.start_is_old()

	local strict_btns, any_btns = {}, {}
	for _, e in ipairs(all_props) do
		if Entities.Contains(e) then
			local m = plates.prop_model(e)
			if m and plates.is_button_model(m) then
				local o = Entity.GetAbsOrigin(e)
				if o and (o - pos):Length2D() <= 4600 and math.abs((o.z or pos.z) - pos.z) <= 560
					and not plates.is_old_point(o, 520)
					and not (start_old and run.stage_start_pos and (o - run.stage_start_pos):Length2D() < 560) then
					any_btns[#any_btns + 1] = o
					if m:find("pressure_trigger", 1, true) or m:find("ancient_trigger", 1, true) then
						strict_btns[#strict_btns + 1] = o
					end
				end
			end
		end
	end

	local function check_2x2(g)
		local cx = (g[1].x + g[2].x + g[3].x + g[4].x) * 0.25
		local cy = (g[1].y + g[2].y + g[3].y + g[4].y) * 0.25
		local rmin, rmax = math.huge, 0
		local zmin, zmax = math.huge, -math.huge
		for i = 1, 4 do
			local p = g[i]
			local rd = math.sqrt((p.x - cx) ^ 2 + (p.y - cy) ^ 2)
			if rd < rmin then rmin = rd end
			if rd > rmax then rmax = rd end
			if p.z < zmin then zmin = p.z end
			if p.z > zmax then zmax = p.z end
		end
		if (zmax - zmin) > 45 then return false end
		if rmin < 120 or rmax > 260 or rmax > rmin * 1.35 then return false end
		local min_edge = math.huge
		for a = 1, 4 do
			for b = a + 1, 4 do
				local ed = (g[a] - g[b]):Length2D()
				if ed < min_edge then min_edge = ed end
			end
		end
		if min_edge < 170 then return false end
		return true, Vector(cx, cy, (zmin + zmax) * 0.5)
	end

	local function find_square(pts)
		local n = #pts
		if n < 4 then return nil end
		local visited = {}
		local best_sq, best_sc = nil, math.huge
		local ref = (hlogic and Entity.GetAbsOrigin(hlogic)) or (ready_peers[1] and ready_peers[1].pos) or pos
		for i = 1, n do
			if not visited[i] then
				local comp = {i}
				visited[i] = true
				local head = 1
				while head <= #comp do
					local cp = pts[comp[head]]
					head = head + 1
					for j = 1, n do
						if not visited[j] then
							local jp = pts[j]
							if math.abs(jp.z - cp.z) <= 45 then
								local d = (jp - cp):Length2D()
								if d >= 165 and d <= 385 then
									visited[j] = true
									comp[#comp + 1] = j
								end
							end
						end
					end
				end
				if #comp == 4 then
					local g = {pts[comp[1]], pts[comp[2]], pts[comp[3]], pts[comp[4]]}
					local ok_sq, ctr = check_2x2(g)
					if ok_sq then
						local sc = (ctr - ref):Length2D()
						if sc < best_sc then best_sq, best_sc = g, sc end
					end
				elseif #comp > 4 and #comp <= 8 then
					for a = 1, #comp - 3 do
						for b = a + 1, #comp - 2 do
							for c = b + 1, #comp - 1 do
								for d_i = c + 1, #comp do
									local g = {pts[comp[a]], pts[comp[b]], pts[comp[c]], pts[comp[d_i]]}
									local ok_sq, ctr = check_2x2(g)
									if ok_sq then
										local sc = (ctr - ref):Length2D()
										if sc < best_sc then best_sq, best_sc = g, sc end
									end
								end
							end
						end
					end
				end
			end
		end
		return best_sq
	end

	local square = find_square(strict_btns)
	if not square and #any_btns >= 4 then
		square = find_square(any_btns)
	end
	-- Model-agnostic fallback (user report: "не детектит штуки куда встать", bot stood in the center of
	-- the 4-button square in stage 3-3 instead of stepping ONTO a button). Any flat traversable
	-- C_DynamicProps in a tight 2x2 grid around the room reference is a valid candidate set.
	if not square then
		local ref2 = hlogic and Entity.GetAbsOrigin(hlogic) or pos
		local raw = {}
		for _, e in ipairs(all_props) do
			if Entities.Contains(e) then
				local o = Entity.GetAbsOrigin(e)
				if o and (o - ref2):Length2D() <= 850 and math.abs((o.z or ref2.z) - ref2.z) <= 60 then
					local wp = GridNav.IsTraversable(o) and o or (spot.snap_walkable and spot.snap_walkable(o, 40))
					if wp then raw[#raw + 1] = o end
				end
			end
		end
		-- keep the tightest candidate set around the reference so find_square's 2x2 geometry test stays meaningful
		if #raw > 14 then
			table.sort(raw, function(a, b) return (a - ref2):Length2D() < (b - ref2):Length2D() end)
			local trimmed = {}
			for i = 1, 14 do trimmed[i] = raw[i] end
			raw = trimmed
		end
		if #raw >= 4 then
			local sq = find_square(raw)
			if sq then
				square = sq
				log("holdout: 2x2 button square found via model-agnostic fallback")
			end
		end
	end

	if not square then
		if not is_holdout then return false end
		sready.holdout_entered_at = sready.holdout_entered_at or t
		local goals = {}
		if hlogic then
			local ho = Entity.GetAbsOrigin(hlogic)
			if ho then
				if (ho - pos):Length2D() > 380 and (t - sready.holdout_entered_at) < 8.5 then
					goals[#goals + 1] = ho
					goals[#goals + 1] = Vector(ho.x, ho.y + 704, pos.z)
				else
					goals[#goals + 1] = Vector(ho.x, ho.y + 704, pos.z)
					goals[#goals + 1] = ho
				end
			end
		end
		local hs = hint_spot(hero)
		if hs then goals[#goals + 1] = hs end
		if ready_peers[1] and ready_peers[1].pos then goals[#goals + 1] = ready_peers[1].pos end
		if team_c then goals[#goals + 1] = team_c end
		local ac = spot.arena_center(hero, pos)
		if ac then goals[#goals + 1] = ac end
		for _, g in ipairs(goals) do
			local wp = GridNav.IsTraversable(g) and g or spot.snap_walkable(g, 240)
			if wp and (wp - pos):Length2D() > 160 and plates.near_path_ok(pos, wp, 160) then
				set_task("plate_go", "holdout")
				walk_to(wp, false)
				return true
			end
		end
		return false
	end

	-- Prune expired holdout bans
	local keep_bad = {}
	for _, b in ipairs(sready.holdout_bad or {}) do
		if t < b.until_t then keep_bad[#keep_bad + 1] = b end
	end
	sready.holdout_bad = keep_bad
	local function is_bad_pt(pt)
		for _, b in ipairs(sready.holdout_bad) do
			if (b.pos - pt):Length2D() < 75 then return true end
		end
		return false
	end
	local function ban_pt(pt, ttl)
		sready.holdout_bad[#sready.holdout_bad + 1] = {pos = Vector(pt.x, pt.y, pt.z), until_t = t + (ttl or 7.0)}
	end
	local function ally_on_pt(pt, rad)
		for _, pe in ipairs(peers) do
			if math.abs((pe.pos.z or pt.z) - pt.z) <= 55 and (pe.pos - pt):Length2D() < rad then
				return pe
			end
		end
		return nil
	end

	-- Already standing on one of the 4 holdout buttons with PLATE modifier: hold calmly unless overlapping an ally
	local my_pt, my_d = nil, math.huge
	for _, pt in ipairs(square) do
		local d = (pt - pos):Length2D()
		if d < my_d then my_pt, my_d = pt, d end
	end
	if NPC.HasModifier(hero, PLATE) and my_pt and my_d < 95 then
		local sharer = ally_on_pt(pos, 95)
		if sharer then
			sready.holdout_overlap_since = sready.holdout_overlap_since or t
			local ov = t - sready.holdout_overlap_since
			local my_id = Entity.GetIndex(hero)
			local s_id = Entity.GetIndex(sharer.unit)
			if (my_id > s_id and ov >= 0.7) or ov >= 2.0 then
				ban_pt(my_pt, 7.0)
				sready.holdout_cur = nil
				sready.holdout_overlap_since = nil
				log("holdout: yielding shared 2x2 plate to ally")
			else
				set_task("plate", "holdout")
				return true
			end
		else
			sready.holdout_overlap_since = nil
			sready.holdout_cur = my_pt
			set_task("plate", "holdout")
			return true
		end
	else
		sready.holdout_overlap_since = nil
	end

	-- Pick the nearest free reachable corner of the 2x2 square
	local cands = {}
	for _, pt in ipairs(square) do
		local wp = GridNav.IsTraversable(pt) and pt or spot.snap_walkable(pt, 95)
		if wp then
			local d = (wp - pos):Length2D()
			local reach = (d <= 120) or plates.near_path_ok(pos, wp, 105)
			cands[#cands + 1] = {
				pos = pt,
				wp = wp,
				d = d,
				reach = reach,
				occ = ally_on_pt(pt, 95) ~= nil,
				bad = is_bad_pt(pt),
			}
		end
	end
	if #cands == 0 then return false end
	table.sort(cands, function(a, b)
		if a.occ ~= b.occ then return not a.occ end
		if a.bad ~= b.bad then return not a.bad end
		if a.reach ~= b.reach then return a.reach end
		return a.d < b.d
	end)

	local best = nil
	if sready.holdout_cur then
		for _, c in ipairs(cands) do
			if not c.occ and not c.bad and c.reach and (c.pos - sready.holdout_cur):Length2D() < 65 then
				best = c
				break
			end
		end
	end
	best = best or cands[1]
	if not best or not best.reach then return false end
	sready.holdout_cur = best.pos

	local d_wp = (best.wp - pos):Length2D()
	if d_wp > 120 and stalled(pos, best.wp, 3.0) then
		ban_pt(best.pos, 7.0)
		sready.holdout_cur = nil
		return true
	end
	set_task("plate", "holdout")
	if d_wp > 105 then
		walk_to(best.wp, false)
	elseif d_wp > 32 then
		move_to(best.wp, false)
	end
	return true
end

function sready.log_once(hero, pos, ready_peers)
	if sready.logged then return end
	sready.logged = true
	local mods = {}
	for _, rp in ipairs(ready_peers) do
		for _, m in ipairs(NPC.GetModifiers(rp.unit) or {}) do
			local mn = Modifier.GetName(m) or ""
			if mn:find("dark_carnival", 1, true) then mods[#mods + 1] = mn end
		end
		if #mods >= 4 then break end
	end
	local units = {}
	for _, npc in ipairs(__world.npcs()) do
		if npc ~= hero and Entity.IsAlive(npc) and not NPC.IsHero(npc) then
			local d = (Entity.GetAbsOrigin(npc) - pos):Length2D()
			if d < 1800 then
				local n = NPC.GetUnitName(npc) or ""
				if n ~= "" and n ~= "npc_dota_thinker" and #units < 6 then
					units[#units + 1] = string.format("%s@%.0f", n:gsub("^npc_dota_dark_carnival_", "dc_"), d)
				end
			end
		end
	end
	Log.Write(string.format("[Self-Play] Поиск стартовой кнопки (%s): ready_peers=%d mods=[%s] near=[%s]",
		tostring(run.encounter), #ready_peers, table.concat(mods, ","), table.concat(units, ",")))
end

function sready.step(hero, label, anchor, opts)
	local enc = run.encounter or ""
	if sready.enc ~= enc then sready.reset(enc) end
	local pos = Entity.GetAbsOrigin(hero)
	local t = now()

	if sready.has_ready_mod(hero, opts) then
		-- Never sit AFK stacked on top of another teammate sharing the exact same individual start pad!
		local r_peers, r_ready = sready.update_peers(hero, t, opts)
		local sharer, individual = nil, false
		for _, pe in ipairs(r_peers) do
			if (pe.pos - pos):Length2D() < 116 and math.abs(pe.pos.z - pos.z) <= 65 then
				sharer = pe
				break
			end
		end
		if sharer then
			if opts and (opts.rope or opts.mystery or opts.brawl) then
				individual = true
			else
				for _, rp in ipairs(r_ready) do
					if (rp.pos - pos):Length2D() > 140 then individual = true break end
				end
			end
		end
		-- Only peel off when pads are actually individual (never step off a shared group ready pad every 0.7s!)
		if sharer and individual then
			sready.overlap_since = sready.overlap_since or t
			sready.ready_since = sready.ready_since or t
			local my_id = Entity.GetIndex(hero)
			local s_id = Entity.GetIndex(sharer.unit)
			local ov = t - sready.overlap_since
			if (my_id > s_id and ov >= 0.7) or ov >= 2.0 then
				sready.tried[#sready.tried + 1] = Vector(pos.x, pos.y, pos.z)
				sready.cur, sready.arrived, sready.clicked = nil, nil, false
				sready.overlap_since, sready.ready_since = nil, nil
				log("sready: yielding shared start button to ally", label)
			else
				set_task("sideshow", label .. ": ready")
				return true
			end
		else
			sready.overlap_since = nil
			sready.ready_since = sready.ready_since or t
			if opts and opts.rope and rope.logic and not rope_pad_offset then
				rope_pad_offset = pos - rope.logic
				log("rope pad learned on ready", string.format("%.0f,%.0f", rope_pad_offset.x, rope_pad_offset.y))
			end
			sready.cur, sready.arrived = nil, nil
			set_task("sideshow", label .. ": ready")
			return true
		end
	else
		sready.overlap_since, sready.ready_since = nil, nil
	end

	-- Fast path when a genuine destination airlock plate circle exists right here
	-- (skip the old entrance airlock behind us if teammates or ready peers are elsewhere!)
	if not (opts and opts.rope) and not (opts and opts.cannon) and not (opts and opts.brawl) and not (opts and opts.globe) and not (opts and opts.mystery) then
		local _, rpeers, team_c = plates.ally_info(hero)
		local airlock = find_airlock(hero)
		if airlock and (not (opts and opts.strict) or wants("StandOnPressurePlate") or #rpeers > 0) then
			local ao = Entity.GetAbsOrigin(airlock)
			local is_old_spawn = (not run.in_airlock) and (
				(run.safe and (ao - run.safe):Length2D() < 1100)
				or (run.stage_start_pos and (ao - run.stage_start_pos):Length2D() < 1100)
			)
			local peer_elsewhere = (rpeers[1] and (rpeers[1].pos - ao):Length2D() > 550)
				or (team_c and (team_c - ao):Length2D() > 750)
			if (ao - pos):Length2D() < 1600 and not is_old_spawn and not peer_elsewhere then
				return stand_on_plate(hero)
			end
		end
	end

	-- Re-evaluate active candidate (immediately peel off if a teammate occupies it or it hits a wall!)
	if sready.cur then
		local cur = sready.cur
		local d = (cur.pos - pos):Length2D()
		local cur_peers = sready.update_peers(hero, t, opts)
		local taken = (cur.prio < 8.5) and sready.occupied(cur_peers, cur.pos, (opts and opts.brawl) and 105 or 96)
		if d < 52 then
			sready.arrived = sready.arrived or t
			if cur.click and not sready.clicked and cur.npc and Entity.IsEntity(cur.npc) and Entity.IsAlive(cur.npc) and t - sready.arrived > 0.45 then
				sready.clicked = true
				talk_to(cur.npc)
			end
		end
		local hit_wall = d > 95 and stalled(pos, cur.pos, 2.2)
		local hold_lim = (opts and opts.brawl and cur.prio <= 2.85) and 3.6
			or ((opts and opts.mystery and cur.prio <= 2.5) and 2.4 or 0.95)
		local expired = (taken and (d > 85 or (sready.arrived and t - sready.arrived > 0.55)))
			or (sready.arrived and t - sready.arrived > hold_lim)
			or hit_wall
		if expired then
			if hit_wall then
				sready.bad_wall = sready.bad_wall or {}
				sready.bad_wall[#sready.bad_wall + 1] = {pos = Vector(cur.pos.x, cur.pos.y, cur.pos.z), until_t = t + 28.0}
				log("sready: skipping behind-wall/stalled start button", string.format("%.0f,%.0f", cur.pos.x, cur.pos.y))
			elseif taken then
				-- Teammate claimed this pad while we stood there: ban it briefly so gather doesn't ping-pong us back into it
				sready.mark_cooldown(cur.pos, 6.5)
				log("sready: yielding start pad (teammate claimed it)", string.format("%.0f,%.0f", cur.pos.x, cur.pos.y))
			end
			sready.tried[#sready.tried + 1] = cur.pos
			sready.cur, sready.arrived, sready.clicked = nil, nil, false
		end
	end

	if not sready.cur then
		local cands, found, _, ready_peers = sready.gather(hero, pos, anchor, opts)
		if #cands == 0 then
			if not (opts and opts.strict) and #sready.tried > 0 then
				-- Reset tried list (keeping `sready.bad_wall` blocked so we NEVER rub the same wall again!)
				sready.tried = {}
				cands, found, _, ready_peers = sready.gather(hero, pos, anchor, opts)
			end
			if #cands == 0 then
				if not (opts and opts.strict) and t - sready.started > 4 then
					sready.log_once(hero, pos, ready_peers)
				end
				return false
			end
		end
		if t - sready.started > 4 then sready.log_once(hero, pos, ready_peers) end
		sready.cur = cands[1]
		sready.arrived, sready.clicked = nil, false
	end

	set_task("sideshow", label .. ": start button")
	local cur = sready.cur
	local cur_d = (cur.pos - pos):Length2D()
	if cur.click and cur.npc and Entity.IsEntity(cur.npc) and Entity.IsAlive(cur.npc) and cur_d < 190 then
		talk_to(cur.npc)
	elseif cur_d <= 26 then
		-- Standing squarely on the exact center of the start pad
		return true
	elseif cur_d <= 135 then
		move_to(cur.pos, false)
	else
		walk_to(cur.pos)
	end
	return true
end

-- Universal room-entry fallback for minigames: when start buttons aren't visible/found yet (still at the backstage
-- doorway, buttons in fog, or teammates still running ahead), walk forward into the minigame room instead of idling!
function sready.advance_into_room(hero, label, opts)
	local pos = Entity.GetAbsOrigin(hero)
	local t = now()
	local peers, ready_peers, still_peers = sready.update_peers(hero, t, opts)
	local rope_from_old = (opts and opts.rope) and run.stage_start_pos ~= nil and plates.is_old_point(run.stage_start_pos, 650)
	local start_p = (not run.in_airlock and not backstage_open() and ((opts and opts.rope) and rope_from_old or plates.start_is_old())) and run.stage_start_pos or nil
	local my_from_start = start_p and (pos - start_p):Length2D() or 0
	local is_mys = opts and opts.mystery
	local is_brawl = opts and opts.brawl
	local is_rope = opts and opts.rope
	local is_globe = opts and opts.globe
	local is_cannon = opts and opts.cannon
	local is_near = is_mys or is_brawl or is_rope or is_globe or is_cannon
	local function is_old(pt)
		if not pt then return true end
		if start_p and (pt - start_p):Length2D() < (is_near and 180 or 560) then return true end
		if plates.is_old_point and plates.is_old_point(pt, is_near and 240 or (start_p and 520 or 320)) then return true end
		return false
	end
	local dest = nil
	-- 1) Ready teammates first (even if their exact neighbor pad is still hidden in fog)
	if #ready_peers > 0 then
		local sx, sy, sz, cnt = 0, 0, 0, 0
		for _, rp in ipairs(ready_peers) do
			if not is_old(rp.pos) then
				sx, sy, sz, cnt = sx + rp.pos.x, sy + rp.pos.y, sz + rp.pos.z, cnt + 1
			end
		end
		if cnt > 0 then
			local c = Vector(sx / cnt, sy / cnt, sz / cnt)
			if (c - pos):Length2D() > 220 then dest = c end
		end
	end
	-- 2) Furthest teammate who already ran ahead into the minigame room
	if not dest and #peers > 0 then
		local best_p, best_score = nil, -1
		for _, pe in ipairs(peers) do
			if not is_old(pe.pos) then
				local d_me = (pe.pos - pos):Length2D()
				local d_st = start_p and (pe.pos - start_p):Length2D() or d_me
				local ahead = (not start_p and d_me > 260) or (start_p and d_st > my_from_start + 200 and d_me > 220)
				if ahead and d_me < 4800 and plates.near_path_ok(pos, pe.pos, 160) then
					if d_st > best_score then best_p, best_score = pe.pos, d_st end
				end
			end
		end
		if best_p then dest = best_p end
	end
	-- 3) Mode landmark (e.g. rope.logic / mystery room center), map hint/arrow, or arena center ahead of entrance
	if not dest then
		local mys_ctr = nil
		if is_mys then
			local bx, by, bz, bn = 0, 0, 0, 0
			for _, n in ipairs(__world.npcs()) do
				if n ~= hero and Entity.IsEntity(n) then
					local un = NPC.GetUnitName(n) or ""
					if un == "npc_dota_dark_carnival_mystery_box" then
						local o = Entity.GetAbsOrigin(n)
						if o and (o - pos):Length2D() < 5000 then mys_ctr = o break end
					elseif un == "npc_dota_dark_carnival_ringmaster_box" then
						local o = Entity.GetAbsOrigin(n)
						if o and (o - pos):Length2D() < 4500 then
							bx, by, bz, bn = bx + o.x, by + o.y, bz + o.z, bn + 1
						end
					end
				end
			end
			if not mys_ctr and bn >= 2 then mys_ctr = Vector(bx / bn, by / bn, bz / bn) end
		end
		local brawl_ctr = is_brawl and sready.find_room_origin(hero, "brawl") or nil
		local globe_ctr = is_globe and sready.find_room_origin(hero, "globe") or nil
		local cannon_ctr = is_cannon and sready.find_room_origin(hero, "cannon") or nil
		local cands = {
			opts and opts.fallback_pos,
			mys_ctr,
			brawl_ctr,
			globe_ctr,
			cannon_ctr,
			hint_spot(hero),
			run.arrow,
			spot.arena_center and spot.arena_center(hero, pos),
		}
		for _, cand in ipairs(cands) do
			if cand and not is_old(cand) and (cand - pos):Length2D() > 260 and plates.near_path_ok(pos, cand, 160) then
				dest = cand
				break
			end
		end
	end
	if dest then
		set_task("sideshow", label .. ": into room")
		walk_to(dest, false)
		return true
	end
	-- 4) Last resort when standing right at the entrance doorway with fog ahead: step along the deepest open ray into the room
	-- NEVER run the 780u longest-ray probe on Balance Act (narrow vertical ledge: longest ray points straight into a corner wall!).
	if not is_rope and ((not start_p) or my_from_start < 650) then
		local best_ray, best_reach = nil, 240
		for k = 0, 11 do
			local ang = k * (math.pi / 6)
			local ca, sa = math.cos(ang), math.sin(ang)
			local reach, last_ok = 0, nil
			for dist_r = 96, 780, 64 do
				local cand = Vector(pos.x + ca * dist_r, pos.y + sa * dist_r, pos.z)
				if not GridNav.IsTraversable(cand) then break end
				if is_old(cand) and dist_r > 260 then break end
				reach, last_ok = dist_r, cand
			end
			if last_ok and not is_old(last_ok) and reach > best_reach then
				best_reach, best_ray = reach, last_ok
			end
		end
		if best_ray then
			set_task("sideshow", label .. ": into room")
			walk_to(best_ray, false)
			return true
		end
	end
	return false
end

-- Before the start: stand on a start pad until the mode says we're ready. Uses learned offset first,
-- then ready teammates / row extrapolation / nearby props so we never stall on the first run.
local function rope_setup(hero, pos, is_ready)
	if is_ready or NPC.HasModifier(hero, ROPE_READY) then
		if rope.logic and not rope_pad_offset then
			rope_pad_offset = pos - rope.logic
		end
		if not rope.ready_logged then
			rope.ready_logged = true
			log("rope ready at", string.format("%.0f,%.0f", pos.x, pos.y))
		end
		set_task("sideshow", "balance act: ready")
		return true
	end
	if not rope.surveyed and ui.debug:Get() then
		rope.surveyed = true
		local count, near = {}, {}
		for _, e in ipairs(__world.entities()) do
			local class = Entity.GetClassName(e) or "?"
			local o = Entity.GetAbsOrigin(e)
			local d = (o - pos):Length2D()
			if d < 3000 then
				count[class] = (count[class] or 0) + 1
				if not near[class] or d < near[class].d then near[class] = {d = d, p = o} end
			end
		end
		for class, n in pairs(count) do
			log("rope survey", class, n, string.format("nearest %.0f,%.0f", near[class].p.x, near[class].p.y))
		end
	end
	local room_o = sready.find_room_origin(hero, "rope")
	local entry_anchor = room_o and sready.offset_pt(room_o, {-3520, 0, 0}, pos.z) or nil
	local anchor = entry_anchor or (rope.logic and rope_pad_offset and (rope.logic + rope_pad_offset)) or nil
	-- Prefer direct free-tightrope mount (handles exact offsets, visible pads, ally lanes & chasm edge with zero corner wandering!)
	if sready.rope_mount(hero) then return true end
	if sready.step(hero, "balance act", anchor, {rope = true, strict = true, quad_ok = true}) then return true end
	if sready.advance_into_room(hero, "balance act", {rope = true, fallback_pos = anchor}) then return true end
	set_task("sideshow", "balance act")
	return true
end

function selfplay.OnLinearProjectileCreate(data)
	if not ui.enable:Get() or not in_mode() then return end
	local enc = run.encounter or ""
	if not enc:find("^bonus_") or enc == "bonus_player_battle" then return end
	local name = (data and (data.fullName or data.name) or ""):lower()
	-- Event pickups, wind gusts, consumables and rolling_globe_drop effects also travel as linear projectiles!
	if side_is_reward_fx(name) or name:find("wind", 1, true) or name:find("confetti", 1, true)
		or name:find("balloon", 1, true) or name:find("firework", 1, true) or name:find("gold", 1, true)
		or name:find("bag", 1, true) or name:find("xp", 1, true) or name:find("drop", 1, true)
		or name:find("unicycle", 1, true) then
		return
	end
	local o, v = data.origin, data.velocity
	if not o or not v then return end
	local speed = math.sqrt(v.x * v.x + v.y * v.y)
	if speed < 50 then return end
	local distance = (data.distance and data.distance > 0) and data.distance or 3000
	local entry = {x = o.x, y = o.y, vx = v.x, vy = v.y, t = now(), life = distance / speed}
	-- Only generic projectile tracking remains (used for hazard dodging in fights);
	-- Tightrope/Globe no longer self-play, their projectile consumers were removed.
	side.projs[data.handle or (#side.projs + 1)] = entry
end

function selfplay.OnLinearProjectileDestroy(data)
	if data and data.handle then
		side.projs[data.handle] = nil
	end
end

-- Active sideshow auto-detector: catches Act 2 minigames even if the HUD class name omits `bonus_`
-- (e.g. `sideshow_*`, `minigame_*`, or delayed HUD class update right after teleport).
function side.detect_kind(hero)
	local enc = (run.encounter or ""):lower()
	if enc:find("cannon", 1, true) then return "cannon" end
	if enc:find("unicycle", 1, true) or enc:find("motorcycle", 1, true) or enc:find("motorbike", 1, true)
		or enc:find("bike", 1, true) or enc:find("race", 1, true) or enc:find("derby", 1, true) then
		return "unicycle"
	end
	if enc:find("globe", 1, true) or enc:find("balloon", 1, true)
		or (enc:find("ball", 1, true) and not enc:find("cannon", 1, true)) then
		return "globe"
	end
	if enc:find("tight_rope", 1, true) or enc:find("rope", 1, true) then return "rope" end
	if enc:find("mystery", 1, true) or enc:find("shuffle", 1, true) then return "mystery" end
	if enc == "bonus_player_battle" or enc:find("brawl", 1, true) or enc:find("player_battle", 1, true) then
		return "brawl"
	end
	-- Ability / modifier fingerprint fallback (zero false positives on normal combat waves!)
	if NPC.GetAbility(hero, "dark_carnival_hero_cannonball_fire")
		or side.find_ability_matching(hero, {"cannonball_fire", "cannon_fire"}) then
		return "cannon"
	end
	if NPC.GetAbility(hero, "dark_carnival_mystery_box_open")
		or NPC.HasModifier(hero, "modifier_dark_carnival_mystery_box_in_box") then
		return "mystery"
	end
	if NPC.GetAbility(hero, "dark_carnival_rolling_globe_mad_dash") then
		return "globe"
	end
	if NPC.GetAbility(hero, "unicycle_race_speed_boost") or NPC.GetAbility(hero, "unicycle_race_slow_down")
		or NPC.GetAbility(hero, "unicycle_race_bananas") or NPC.GetAbility(hero, "unicycle_race_summon_unicycle")
		or side.find_ability_matching(hero, {"unicycle_race", "motorcycle_race", "bike_boost"}) then
		return "unicycle"
	end
	local hmods = side.all_mods_str(hero)
	if hmods:find("tight_rope", 1, true) then return "rope" end
	if hmods:find("rolling_globe", 1, true) or hmods:find("globetrot", 1, true) then return "globe" end
	if hmods:find("unicycle", 1, true) or hmods:find("motorcycle", 1, true) or hmods:find("motorbike", 1, true) then
		return "unicycle"
	end
	if enc:find("^bonus_") or enc:find("^sideshow_") or enc:find("^minigame_") then
		return "other"
	end
	return nil
end

-- Debug survey while inside a minigame (gated by the "Debug" UI toggle, ~5s throttle):
-- writes everything we know about the room to the log so it can be pasted back into chat.
-- One hero line + every entity within 3800u with class/unit/model/mods/pos. Entry-only, read-only.
local function sideshow_dump(hero, kind)
	local t = now()
	if side.dump_force then side.dump_force = false elseif t < (side.dump_next or 0) then return end
	side.dump_next = t + 5.0
	local pos = Entity.GetAbsOrigin(hero)
	local round_txt, phase_txt = "?", "?"
	if run.gamemode and Entities.Contains(run.gamemode) then
		local rn = Entity.GetField(run.gamemode, "m_nCurrentRoundNumber")
		if type(rn) == "number" then round_txt = tostring(rn) end
		local left = Entity.GetField(run.gamemode, "m_nPhaseTimeLeft")
		if type(left) == "number" then phase_txt = tostring(left) end
	end
	Log.Write(string.format("[dump] %s enc=%s round=%s phase=%s pos=(%.0f,%.0f,%.0f)", tostring(kind), tostring(run.encounter), round_txt, phase_txt, pos.x, pos.y, pos.z or 0))
	local hmods = {}
	for _, m in ipairs(NPC.GetModifiers(hero) or {}) do
		local ok_mn, mn = pcall(Modifier.GetName, m)
		mn = ok_mn and mn and tostring(mn) or ""
		if mn ~= "" then hmods[#hmods + 1] = mn end
	end
	Log.Write("[dump] hero mods=" .. (#hmods > 0 and table.concat(hmods, ",") or "(none)"))
	local entries = {}
	for _, e in ipairs(__world.entities()) do
		if e ~= hero then
			local ok_o, o = pcall(Entity.GetAbsOrigin, e)
			if ok_o and o then
				local d = (o - pos):Length2D()
				if d <= 3800 then
					local ok_cn, cn = pcall(Entity.GetClassName, e)
					cn = ok_cn and cn and tostring(cn) or "?"
					local ok_n, un = pcall(NPC.GetUnitName, e)
					un = (ok_n and un and tostring(un)) or ""
					local mdl = ""
					if Entity.GetModelName then
						local ok_m, mm = pcall(Entity.GetModelName, e)
						mdl = (ok_m and mm and tostring(mm)) or ""
					end
					local mods = ""
					local ok_ms, ms = pcall(NPC.GetModifiers, e)
					if ok_ms and ms then
						local mout = {}
						for _, m in ipairs(ms) do
							local ok_mn, mn = pcall(Modifier.GetName, m)
							mn = ok_mn and mn and tostring(mn) or ""
							if mn ~= "" then mout[#mout + 1] = mn end
						end
						mods = table.concat(mout, ",")
					end
					local line = string.format("%s d=%.0f pos=(%.0f,%.0f,%.0f) unit=%s model=%s mods=%s",
						cn, d, o.x, o.y, o.z or 0, un:sub(1, 64), mdl:sub(1, 90), mods:sub(1, 220))
					entries[#entries + 1] = {d = d, s = line}
				end
			end
		end
	end
	table.sort(entries, function(a, b) return a.d < b.d end)
	local maxn = 60
	for i = 1, math.min(#entries, maxn) do
		Log.Write(string.format("[dump] %d. %s", i, entries[i].s))
	end
	if #entries > maxn then Log.Write(string.format("[dump] ... and %d more entities (truncated)", #entries - maxn)) end
	Log.Write(string.format("[dump] --- end of %s survey ---", tostring(kind)))
end

local function sideshow_step(hero, forced_kind)
	scan_field(hero)
	local t = now()
	local name = run.encounter or ""
	local kind = forced_kind or side.detect_kind(hero)
	if not kind then return false end
	-- No dump unless the "Debug Log" switch is on (plain build: no console spam)
	if ui.debug and ui.debug:Get() then sideshow_dump(hero, kind) end

	if kind == "cannon" then
		local pos = Entity.GetAbsOrigin(hero)
		if side.cannon_done then
			if backstage_open() and sready.post_round_loot(hero, pos) then return true end
			return false
		end
		local spell = NPC.GetAbility(hero, "dark_carnival_hero_cannonball_fire")
			or side.find_ability_matching(hero, {"cannonball_fire", "cannon_fire"})
		local spell_active = spell ~= nil and not Ability.IsHidden(spell) and Ability.IsActivated(spell)
		local in_cannon_mod = false
		for _, m in ipairs(NPC.GetModifiers(hero) or {}) do
			local mn = (Modifier.GetName(m) or ""):lower()
			if (mn:find("cannonball", 1, true) or mn:find("in_cannon", 1, true))
				and not mn:find("cooldown", 1, true) then
				in_cannon_mod = true
				break
			end
		end

		-- 1) Round is OVER: grab nearby post-round coins/drops first, then hand straight back to stage_step!
		if backstage_open() and not spell_active and not in_cannon_mod then
			if sready.post_round_loot(hero, pos) then return true end
			side.cannon_done = true
			side.cannon_ready_since = nil
			return false
		end

		-- 2) Already mounted inside a cannon: Umbrella's Cannonball Auto Fire owns the shooting now.
		-- Do not order anything; just wait out the round (it will eject us when over).
		if spell_active or in_cannon_mod then
			if not side.cannon_open then
				side.cannon_open = true
				plates.clear_nav_cache()
			end
			side.cannon_mounted = true
			side.cannon_ready_since = nil
			set_task("sideshow", "cannonball")
			return true
		end
		side.cannon_ready_since = nil

		-- 3) No pressure_trigger buttons exist in Cannonball: go straight to a FREE cannon on the hill!
		if sready.cannon_mount(hero) then return true end
		if sready.cannon_hill_fallback(hero, pos) then return true end
		if sready.advance_into_room(hero, "cannonball", {cannon = true, fallback_pos = sready.find_room_origin(hero, "cannon")}) then return true end
		set_task("sideshow", "cannonball: to cannons")
		return true

	elseif kind == "unicycle" then
		-- Umbrella auto-plays the race itself: the bot handles ONLY entry (mounting a free vehicle directly),
		-- yields completely while riding, and exits once backstage opens (even if still mounted & stationary)!
		local pos = Entity.GetAbsOrigin(hero)
		local function active_uni_ab(ab_name)
			local ab = NPC.GetAbility(hero, ab_name)
			if ab and not Ability.IsHidden(ab) and Ability.IsActivated(ab) then return ab end
			return nil
		end
		local riding = (active_uni_ab("unicycle_race_speed_boost") ~= nil)
			or (active_uni_ab("unicycle_race_slow_down") ~= nil)
			or (active_uni_ab("unicycle_race_bananas") ~= nil)
			or (active_uni_ab("unicycle_race_summon_unicycle") ~= nil)
			or (side.find_ability_matching(hero, {"unicycle_race_speed", "unicycle_race_slow", "unicycle_jump", "motorcycle_boost", "race_boost", "race_jump"}) ~= nil)
		if not riding then
			for _, m in ipairs(NPC.GetModifiers(hero) or {}) do
				local mn = (Modifier.GetName(m) or ""):lower()
				if mn ~= "" and not mn:find("cooldown", 1, true) and not mn:find("ready", 1, true)
					and not mn:find("souvenir", 1, true) and not mn:find("affix", 1, true)
					and not mn:find("relic", 1, true) and not mn:find("ambient", 1, true)
					and not mn:find("watcher", 1, true) and not mn:find("reward", 1, true)
					and not mn:find("complete", 1, true) and not mn:find("finished", 1, true) then
					if mn:find("unicycle", 1, true) or mn:find("motorcycle", 1, true)
						or mn:find("motorbike", 1, true) or mn:find("chopper", 1, true)
						or mn:find("scooter", 1, true) or mn:find("trike", 1, true)
						or mn:find("kart", 1, true) or mn:find("vehicle", 1, true)
						or mn:find("derby", 1, true) then
						riding = true
						break
					end
				end
			end
		end
		-- 1) Round is OVER (not riding): sweep nearby coins/drops first, then hand straight back to stage_step!
		if backstage_open() and not riding then
			if sready.post_round_loot(hero, pos) then return true end
			side.uni_done = true
			return false
		end
		-- 2) Already riding: yield completely to Umbrella's Unicycle autoplay; if backstage is open ("RIDE BACKSTAGE!")
		-- and we sit stationary for > 3.5s, return false so stage_step drives us into backstage.
		if riding then
			if not side.uni_open then
				side.uni_open = true
				plates.clear_nav_cache()
			end
			if backstage_open() then
				side.uni_exit_open_t = side.uni_exit_open_t or t
				if not side.uni_exit_pos or (pos - side.uni_exit_pos):Length2D() > 45 then
					side.uni_exit_pos = pos
					side.uni_exit_still_t = t
				elseif (t - (side.uni_exit_still_t or t)) > 3.5 then
					side.uni_done = true
					return false
				end
			else
				side.uni_exit_open_t, side.uni_exit_pos, side.uni_exit_still_t = nil, nil, nil
			end
			set_task("sideshow", "unicycle")
			return true
		end
		-- 3) No pressure_trigger buttons exist in Unicycle Derby: go straight to a FREE unicycle trigger!
		if sready.unicycle_mount(hero) then return true end
		if sready.advance_into_room(hero, "unicycle", {}) then return true end
		set_task("sideshow", "unicycle")
		return true

	elseif kind == "globe" then
		-- Umbrella's Rolling Globe Helper plays the globe run: the bot handles ONLY entry (mounting a free
		-- globe directly), yields 100% while mounted, and exits once backstage opens (never re-mounting once done)!
		local pos = Entity.GetAbsOrigin(hero)
		local g = side.globe
		local open_g = backstage_open()
		if side.globe_done then
			if open_g and sready.post_round_loot(hero, pos) then return true end
			return false
		end
		local dash_ab = NPC.GetAbility(hero, "dark_carnival_rolling_globe_mad_dash")
		local dash_live = dash_ab ~= nil and not Ability.IsHidden(dash_ab) and Ability.IsActivated(dash_ab)
		local has_mount_mod = dash_live
		if not has_mount_mod then
			for _, m in ipairs(NPC.GetModifiers(hero) or {}) do
				local mn = (Modifier.GetName(m) or ""):lower()
				if mn ~= "" and not mn:find("cooldown", 1, true) and not mn:find("ready", 1, true)
					and not mn:find("souvenir", 1, true) and not mn:find("affix", 1, true)
					and not mn:find("relic", 1, true) and not mn:find("ambient", 1, true)
					and not mn:find("watcher", 1, true) and not mn:find("reward", 1, true)
					and not mn:find("complete", 1, true) and not mn:find("finished", 1, true) then
					if mn:find("globe", 1, true) or mn:find("rolling", 1, true) or mn:find("balloon", 1, true)
						or mn:find("balance", 1, true) or mn:find("mount", 1, true) or mn:find("vehicle", 1, true) then
						has_mount_mod = true
						break
					end
				end
			end
		end
		local cur_left = phase_left()
		if has_mount_mod and cur_left ~= nil and cur_left > 0 then
			g.min_left = g.min_left and math.min(g.min_left, cur_left) or cur_left
		end
		-- 1) Round is OVER (backstage open or dismounted at timer 0): grab nearby coins, lock globe_done, and exit!
		local dismounted_end = g.mounted_ever and not has_mount_mod
			and (open_g or (cur_left == 0 and g.min_left ~= nil and g.min_left <= 3))
		if (open_g and not has_mount_mod) or dismounted_end then
			if open_g and sready.post_round_loot(hero, pos) then return true end
			side.globe_done = true
			plates.clear_nav_cache()
			return false
		end
		-- 2) Mounted on globe: yield 100% to Umbrella (with exit escape if backstage is open & hero sits still / lingering mod)!
		if has_mount_mod then
			if not g.open then
				g.open = true
				plates.clear_nav_cache()
			end
			g.mounted_ever = true
			if open_g then
				if not g.exit_pos or (pos - g.exit_pos):Length2D() > 45 then
					g.exit_pos = pos
					g.exit_still_t = t
				elseif (t - (g.exit_still_t or t)) > (dash_live and 3.5 or 1.8) then
					side.globe_done = true
					plates.clear_nav_cache()
					return false
				end
			else
				g.exit_pos, g.exit_still_t = nil, nil
			end
			set_task("sideshow", "globe")
			return true
		end
		-- 3) Entry: if a FREE reachable globe is already open ahead, mount it immediately;
		--    otherwise check for pre-curtain start buttons (strict), detect curtain open, or advance into the room!
		if not g.open then
			local ally_mounted = false
			for _, pe in ipairs(plates.ally_info(hero)) do
				local pa = NPC.GetAbility(pe.unit, "dark_carnival_rolling_globe_mad_dash")
				if (pa and not Ability.IsHidden(pa) and Ability.IsActivated(pa)) then
					ally_mounted = true
					break
				end
			end
			local has_pad = NPC.HasModifier(hero, PLATE) and not plates.is_old_point(pos, 240)
				and not (run.stage_start_pos and (pos - run.stage_start_pos):Length2D() < 180 and (t - (run.stage_start_at or 0)) < 2.0)
			if has_pad then
				g.was_ready = true
				g.ready_pos = pos
				g.ready_last_t = t
			end
			local jumped_out = g.prev_scan_pos and (pos - g.prev_scan_pos):Length2D() > 160
			g.prev_scan_pos = pos
			local lost_ready = g.was_ready and not has_pad and g.ready_pos
				and (pos - g.ready_pos):Length2D() <= 110
				and g.ready_last_t and (t - g.ready_last_t) <= 2.5
			if ally_mounted or jumped_out or lost_ready then
				g.open = true
				plates.clear_nav_cache()
				log("globe: curtain open -> mounting free globe")
			end
		end
		if sready.globe_mount(hero, true) then return true end
		if not g.open and not g.mounted_ever then
			if sready.step(hero, "globe", nil, {globe = true, strict = true, rect_ok = true, quad_ok = true}) then return true end
		end
		if sready.globe_mount(hero, false) then return true end
		if sready.advance_into_room(hero, "globe", {globe = true, fallback_pos = sready.find_room_origin(hero, "globe")}) then return true end
		set_task("sideshow", "globe")
		return true

	elseif kind == "rope" then
		-- Umbrella's Tightrope Helper plays the rope walk: the bot handles ONLY entry (green start pad /
		-- room entry), yields completely while walking on the rope or waiting on the far side, and exits
		-- immediately once backstage opens!
		local pos = Entity.GetAbsOrigin(hero)
		if run.rope_fresh then
			run.rope_fresh = false
			rope.logic, rope.logic_scan_t, rope.surveyed, rope.ready_logged, rope.start_seen = nil, 0, false, false, nil
			rope.curtain_open, rope.was_ready, rope.was_plate_only, rope.ready_pos, rope.pre_curtain_pos, rope.ready_last_t = false, false, false, nil, nil, nil
			rope.prev_scan_pos, rope.finished, rope.bad_ents, rope.tgt = nil, false, {}, nil
			rope.mount_id, rope.mount_since, rope.mount_flip = nil, nil, 0
			rope.last_nav_clear, rope.ally_ready_cleared = 0, false
		end
		local jump_ab = NPC.GetAbility(hero, "dark_carnival_tight_rope_jump")
		local shield_ab = NPC.GetAbility(hero, "dark_carnival_tight_rope_shield")
		local on_rope = NPC.HasModifier(hero, ROPE_WALKING)
			or (jump_ab ~= nil and not Ability.IsHidden(jump_ab))
			or (shield_ab ~= nil and not Ability.IsHidden(shield_ab))
		local is_ready = NPC.HasModifier(hero, ROPE_READY)
		-- 1) Round is OVER: grab nearby post-round coins/drops first, then hand straight back to stage_step!
		if backstage_open() and not on_rope then
			if sready.post_round_loot(hero, pos) then return true end
			side.rope_done = true
			return false
		end
		-- 2) Currently walking on the rope: yield 100% to Umbrella's Tightrope Helper (NEVER call sready.step!)
		if on_rope then
			if not rope.curtain_open then
				rope.curtain_open = true
				plates.clear_nav_cache()
			end
			rope.start_seen = rope.start_seen or pos
			set_task("sideshow", "balance act")
			return true
		end
		-- 3) Already crossed to the far platform before backstage_open fires: hold calmly, NEVER walk back!
		if rope.finished or (rope.start_seen and (pos - rope.start_seen):Length2D() > 700) then
			rope.finished = true
			set_task("sideshow", "balance act: done")
			return true
		end
		if not rope.logic and t >= (rope.logic_scan_t or 0) then
			rope.logic_scan_t = t + 1.0
			local npc = nearest_npc(hero, function(name) return name == "npc_dota_dark_carnival_tight_rope" end)
			if npc then rope.logic = Entity.GetAbsOrigin(npc) end
		end
		-- 4) Detect curtain open (ally walking on rope, hero lost ROPE_READY/PLATE, or ejected >160u)
		if not rope.curtain_open then
			local ally_walking, ally_ready = false, false
			for _, pe in ipairs(plates.ally_info(hero)) do
				if NPC.HasModifier(pe.unit, ROPE_WALKING) then ally_walking = true break end
				if NPC.HasModifier(pe.unit, ROPE_READY) then ally_ready = true end
			end
			if ally_ready and not rope.ally_ready_cleared then
				rope.ally_ready_cleared = true
				plates.clear_nav_cache()
			end
			local has_pad = is_ready or (NPC.HasModifier(hero, PLATE) and not plates.is_old_point(pos, 240))
			if has_pad then
				local stale_tp = run.stage_start_pos and (pos - run.stage_start_pos):Length2D() < 180
					and (t - (run.stage_start_at or 0)) < 2.0
				if not stale_tp then
					rope.was_ready = true
					rope.was_plate_only = (not is_ready) and NPC.HasModifier(hero, PLATE)
					rope.ready_pos = pos
					rope.ready_last_t = t
				end
			end
			local jumped_out = rope.prev_scan_pos and (pos - rope.prev_scan_pos):Length2D() > 160
			rope.prev_scan_pos = pos
			local lost_ready = rope.was_ready and not has_pad and rope.ready_pos
				and (pos - rope.ready_pos):Length2D() <= 110
				and rope.ready_last_t and (t - rope.ready_last_t) <= 2.5
			if ally_walking or jumped_out or lost_ready then
				rope.curtain_open = true
				if rope.was_plate_only and rope.ready_pos then
					rope.pre_curtain_pos = rope.ready_pos
				end
				plates.clear_nav_cache()
				log("rope: curtain open -> stepping onto rope")
			end
		end
		if rope.curtain_open then
			-- If already standing alone on a ROPE_READY launch pad, hold calmly instead of stepping off!
			if is_ready then
				local shared_pad = false
				for _, pe in ipairs(plates.ally_info(hero)) do
					if (pe.pos - pos):Length2D() < 90 then shared_pad = true break end
				end
				if not shared_pad then
					set_task("sideshow", "balance act: ready")
					return true
				end
			end
			if sready.rope_mount(hero) then return true end
			if sready.step(hero, "balance act", nil, {rope = true, strict = true}) then return true end
			local ro_c = sready.find_room_origin(hero, "rope")
			local anc_c = ro_c and sready.offset_pt(ro_c, {-3520, 0, 0}, pos.z) or nil
			if anc_c and (anc_c - pos):Length2D() > 260 and plates.near_path_ok(pos, anc_c, 160) then
				set_task("sideshow", "balance act: into room")
				walk_to(anc_c, false)
				return true
			end
			set_task("sideshow", "balance act")
			return true
		end
		return rope_setup(hero, pos, is_ready)

	elseif kind == "mystery" then
		-- Umbrella auto-plays Mystery Shuffle (boxes included). The bot handles ONLY entry (stepping onto a
		-- free start button / entering the room pre-start), yields once shuffle begins, and exits once backstage opens!
		if backstage_open() then
			local pos = Entity.GetAbsOrigin(hero)
			if sready.post_round_loot(hero, pos) then return true end
			side.mbox_done = true
			return false
		end
		local has_open = NPC.GetAbility(hero, "dark_carnival_mystery_box_open")
			or side.find_ability_matching(hero, {"mystery_box_open", "open_box"})
		local in_box = NPC.HasModifier(hero, "modifier_dark_carnival_mystery_box_in_box")
		local open_ready = has_open and (not Ability.IsHidden or not Ability.IsHidden(has_open))
			and (not Ability.IsActivated or Ability.IsActivated(has_open))
		local round_live = side.mbox_started or in_box or open_ready or run.mbox_picking
		if not round_live then
			if sready.step(hero, "mystery", nil, {mystery = true, rect_ok = true, quad_ok = true}) then return true end
			if sready.advance_into_room(hero, "mystery", {mystery = true}) then return true end
		end
		set_task("sideshow", "mystery")
		return true

	elseif kind == "brawl" then
		-- Big Top Brawl (FFA PvP):
		-- Phase 1 (pre-start): 4 red star start buttons sit in the 4 corners of the wooden arena.
		-- Keep fight.brawl = false and claim a FREE corner button using the same clean logic as Mystery Boxes!
		-- Phase 2 (active fight): once pads deactivate together, real HP drops occur, timer resets, active mod /
		-- enemy team activates, or the 45s prep clock expires -> clear nav cache, turn fight.brawl = true and fight!
		-- Phase 3 (done / ejected / backstage open): mark brawl_done so we NEVER return to start buttons and exit cleanly.
		local pos = Entity.GetAbsOrigin(hero)
		local open_b = backstage_open()
		if run.brawl_done or side.brawl_done or (run.brawl_state and run.brawl_state.done) or open_b then
			fight.brawl = false
			run.brawl_done = true
			side.brawl_done = true
			if run.brawl_state then run.brawl_state.done = true end
			if open_b and sready.post_round_loot(hero, pos) then return true end
			return false
		end
		local bs = run.brawl_state
		if not bs or bs.enc ~= name then
			bs = {
				enc = name, entered = t, started = false, started_at = nil, done = false,
				saw_ready = false, max_ready = 0, my_ready_pos = nil, my_ready_t = nil,
				no_ready_since = nil, last_left = phase_left(), min_left = nil,
				logged_wait = false, hp_snap = {}, alive_snap = {}, last_nav_clear = t, brawl_o = nil,
			}
			run.brawl_state = bs
			plates.clear_nav_cache()
		end
		local t_in = t - bs.entered
		local cur_left = phase_left()
		local me_ready = sready.has_ready_mod(hero, {brawl = true})
		local peers, ready_peers, still_peers = sready.update_peers(hero, t, {brawl = true})
		local any_hurt, any_dead, any_real_enemy = false, false, false
		local dmg_n = 0
		local inv_st = Enum.ModifierState and Enum.ModifierState.MODIFIER_STATE_INVULNERABLE or 8
		local my_idx = Entity.GetIndex(hero)
		local my_hp = hp_frac(hero)
		if bs.hp_snap[my_idx] == nil or my_hp > bs.hp_snap[my_idx] then bs.hp_snap[my_idx] = my_hp end
		if t_in >= 2.5 and (bs.hp_snap[my_idx] - my_hp) >= 0.10 then dmg_n = dmg_n + 1 end
		for _, u in ipairs(__world.npcs()) do
			if u ~= hero and NPC.IsHero(u) and not NPC.IsIllusion(u) and not fight.is_double(u) and not Entity.IsDormant(u) then
				local uid = Entity.GetIndex(u)
				if not Entity.IsAlive(u) then
					if t_in >= 2.0 and bs.alive_snap[uid] then any_dead = true end
				else
					bs.alive_snap[uid] = true
					local ud = (Entity.GetAbsOrigin(u) - pos):Length2D()
					if ud <= 3600 then
						local uhp = hp_frac(u)
						if bs.hp_snap[uid] == nil or uhp > bs.hp_snap[uid] then bs.hp_snap[uid] = uhp end
						if t_in >= 2.5 and (bs.hp_snap[uid] - uhp) >= 0.10 then dmg_n = dmg_n + 1 end
						if not Entity.IsSameTeam(hero, u) and not NPC.HasState(u, inv_st) then
							any_real_enemy = true
						end
					end
				end
			end
		end
		local ready_n = (me_ready and 1 or 0) + #ready_peers
		if ready_n > (bs.max_ready or 0) then bs.max_ready = ready_n end
		if me_ready then
			bs.my_ready_pos = pos
			bs.my_ready_t = t
		end
		if ready_n >= 1 then
			bs.saw_ready = true
			bs.no_ready_since = nil
		elseif bs.saw_ready then
			bs.no_ready_since = bs.no_ready_since or t
		end
		local lost_my_ready = bs.my_ready_pos ~= nil and not me_ready and #ready_peers == 0
			and (pos - bs.my_ready_pos):Length2D() <= 115
			and bs.my_ready_t ~= nil and (t - bs.my_ready_t) <= 2.5
		if dmg_n >= 2 or (dmg_n >= 1 and ready_n == 0 and ((bs.max_ready or 0) >= 2 or t_in >= 8.0)) then
			any_hurt = true
		end
		local active_mod = false
		for _, m in ipairs(NPC.GetModifiers(hero) or {}) do
			local mn = (Modifier.GetName(m) or ""):lower()
			if (mn:find("player_battle", 1, true) or mn:find("brawl", 1, true))
				and (mn:find("active", 1, true) or mn:find("fight", 1, true) or mn:find("combat", 1, true) or mn:find("pvp", 1, true))
				and not mn:find("prep", 1, true) and not mn:find("wait", 1, true) and not mn:find("ready", 1, true) then
				active_mod = true
				break
			end
		end
		local timer_jumped = t_in >= 3.0 and cur_left ~= nil and bs.last_left ~= nil and (cur_left > bs.last_left + 8)
		if cur_left ~= nil then bs.last_left = cur_left end

		if not bs.started then
			local reason = nil
			if any_hurt then reason = "hero_damaged"
			elseif any_dead then reason = "hero_dead"
			elseif active_mod then reason = "active_mod"
			elseif timer_jumped then reason = "timer_reset"
			elseif any_real_enemy and #ready_peers == 0 and not me_ready and t_in >= 2.5 then reason = "enemy_team"
			elseif lost_my_ready and (bs.max_ready or 0) >= 2 then reason = "my_pad_cleared"
			elseif (bs.max_ready or 0) >= 3 and bs.no_ready_since and (t - bs.no_ready_since) >= 0.8 and t_in >= 3.5 then reason = "ready_cleared"
			elseif t_in >= 46.5 then reason = "prep_timeout"
			end
			if reason then
				bs.started = true
				bs.started_at = t
				fight.brawl = true
				plates.clear_nav_cache()
				log("brawl: FIGHT started", reason, string.format("t=%.1fs left=%s max_r=%d", t_in, tostring(cur_left), bs.max_ready or 0))
			else
				fight.brawl = false
				bs.brawl_o = bs.brawl_o or sready.find_room_origin(hero, "brawl")
				if not bs.logged_wait then
					bs.logged_wait = true
					log("brawl: pre-start -> stepping onto free corner button")
				end
				if sready.step(hero, "brawl", bs.brawl_o, {rect_ok = true, quad_ok = true, brawl = true}) then return true end
				if not me_ready then
					if t - (bs.last_nav_clear or 0) >= 1.5 then
						bs.last_nav_clear = t
						plates.clear_nav_cache()
					end
					if sready.advance_into_room(hero, "brawl", {brawl = true, fallback_pos = bs.brawl_o}) then return true end
				end
				-- While teammates are still running toward the 4 corner buttons,
				-- stay calmly in the arena instead of falling through to stage_step / running to the exit!
				if me_ready then
					set_task("sideshow", "brawl: ready")
				else
					set_task("sideshow", "brawl: find button")
				end
				return true
			end
		end

		if cur_left ~= nil and cur_left > 0 then
			bs.min_left = bs.min_left and math.min(bs.min_left, cur_left) or cur_left
		elseif bs.started_at and (t - bs.started_at) >= 12.0 and cur_left == 0 and bs.min_left and bs.min_left <= 4 then
			fight.brawl = false
			run.brawl_done = true
			side.brawl_done = true
			bs.done = true
			plates.clear_nav_cache()
			log("brawl: round ended (timer 0)")
			return false
		end

		fight.brawl = true
		-- Mid-brawl: prioritize nearby green heal cubes when injured, or close arena drops/crates when nobody is hugging us
		local near_foes = fight.enemies(hero, pos, 540)
		local hp_b = hp_frac(hero)
		if hp_b < 0.68 and #fight.enemies(hero, pos, 300) == 0 then
			local hdrop, hinfo = nearest_pickup(hero, 1100, {fast = true, safe_only = true, heal_priority = true, heal_only = true, hp_thresh = 0.78, check_path = true})
			if hdrop and hinfo and plates.approach_pickup(hero, hdrop, hinfo, 2.6) then
				set_task("sideshow", "brawl heal")
				return true
			end
		end
		if #near_foes == 0 then
			local bdrop, binfo = nearest_pickup(hero, 950, {fast = true, safe_only = true, check_path = true})
			if bdrop and binfo and (binfo.kind == "life" or binfo.kind == "coin" or binfo.kind == "tome" or binfo.kind == "affix" or hp_b < 0.76) then
				if plates.approach_pickup(hero, bdrop, binfo, 2.8) then
					set_task("sideshow", "brawl loot")
					return true
				end
			end
		end
		-- Hand off to aggressive stage_step combat (which suppresses exit push_goal while in brawl!)
		return false
	end

	-- Any other / future Act 2 bonus minigame:
	local pos = Entity.GetAbsOrigin(hero)
	-- Round over -> grab nearby coins/drops first, then hand straight back to stage_step (it walks out through the open exit)
	if backstage_open() then
		if sready.post_round_loot(hero, pos) then return true end
		return false
	end
	-- 0) Claim a FREE start button FIRST. Never loot / wander in before the mode has
	--    seen every player standing on the start pads (bot walked in early in chest rounds!).
	local short = (name ~= "" and name or "bonus"):gsub("^bonus_", ""):gsub("_", " ")
	if sready.step(hero, short, nil, {rect_ok = true, quad_ok = true}) then return true end
	if side.unknown_logged ~= name and name ~= "" then
		side.unknown_logged = name
		log("sideshow unknown encounter", name)
	end
	-- 1) Active enemies -> hand back to combat logic (hazard/reward self-play removed)
	if #fight.enemies(hero, pos, 3000) > 0 then return false end
	-- 2) Collect visible rewards on the way in (pure walk-to-pickup; no self-play)
	local rewards, hazards = side.scan_pickups_and_hazards(hero, pos, 2200)
	if #rewards > 0 then
		local best_r = rewards[1]
		if best_r and best_r.pos then
			walk_to(best_r.pos, false)
			set_task("sideshow", short)
			return true
	end
	end
	-- 3) Still at the doorway of an unknown bonus room: walk forward into the room to reveal start buttons!
	if sready.advance_into_room(hero, short, {}) then return true end
	-- 3) Ground pickups (coins / lives / tomes) in quiet bonus rooms
	local gdrop, ginfo = nearest_pickup(hero, 1800, {fast = true, safe_only = true, check_path = true})
	if gdrop and plates.approach_pickup(hero, gdrop, ginfo, 3.5) then
		set_task("sideshow", (name ~= "" and name or "bonus"):gsub("^bonus_", ""):gsub("_", " "))
		return true
	end
	return false
end
--#endregion

