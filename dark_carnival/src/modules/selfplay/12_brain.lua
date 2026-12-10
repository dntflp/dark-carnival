--#region Brain
local function airlock_step(hero)
	local function in_this_room(n)
		return n ~= nil and not Entity.IsDormant(n) and not plates.is_old_npc(n) and not plates.is_bad_npc(n)
	end
	local hpos_room = Entity.GetAbsOrigin(hero)
	-- Pick the best REACHABLE matching NPC inside this backstage room.
	-- Always runs wall-aware GridNav pathing (even for a single candidate) and penalizes fogged / heavily detoured
	-- targets so we never walk straight into a fence toward an adjacent or previous backstage.
	local function pick_room_npc(pred, max_r)
		local list = {}
		for _, n in ipairs(__world.npcs()) do
			if n ~= hero and Entity.IsAlive(n) and in_this_room(n) then
				local nm = NPC.GetUnitName(n) or ""
				if pred(nm, n) then
					local o = Entity.GetAbsOrigin(n)
					local d = (o - hpos_room):Length2D()
					if d <= (max_r or 4600) then
						local vis = plates.point_visible(o)
						list[#list + 1] = {n = n, o = o, d = d, vis = vis}
					end
				end
			end
		end
		if #list == 0 then return nil, math.huge end
		local best_it, best_sc = nil, math.huge
		for _, it in ipairs(list) do
			-- Use near_path_ok (checks 150u walkable ring) so shopkeepers behind counters / NPCs on unwalkable rugs always match!
			local ok, plen = plates.near_path_ok(hpos_room, it.o, 150)
			if ok then
				local sc = plen
				-- Adjacent/previous backstage behind a closed fence sits in fog of war: strongly prefer lit targets
				if it.vis == false then sc = sc + 2800 end
				-- Huge detour ratio usually means looping through another sector/wall gap
				if it.d > 260 and plen > it.d * 2.8 + 750 then sc = sc + 2200 end
				if sc < best_sc then best_sc, best_it = sc, it end
			end
		end
		if best_it then return best_it.n, best_it.d end
		return nil, math.huge
	end
	-- Note: post-round heal is granted automatically as a buff; the backstage shrine is decorative only.
	if not ui.objectives:Get() then return false end

	-- Backstage chests FIRST (right upon entering backstage / on the way to the shop!):
	-- open BOTH required elite chests AND proactive bonus/treasure/wooden chests + crates/vases,
	-- then immediately scoop up their dropped gold/loot BEFORE visiting the shopkeeper!
	local function hero_chest_channeling()
		if NPC.IsChannellingAbility(hero) then return true end
		for _, m in ipairs(NPC.GetModifiers(hero) or {}) do
			local mn = (Modifier.GetName(m) or ""):lower()
			if mn:find("open_chest", 1, true) or mn:find("channel_chest", 1, true)
				or mn:find("channel_outpost", 1, true) or mn:find("elite_chest", 1, true) then
				return true
			end
		end
		return false
	end
	local function find_chest_spell()
		local direct = NPC.GetAbility(hero, "ability_dark_carnival_open_chest")
			or NPC.GetAbility(hero, "ability_dark_carnival_channel_chest")
			or NPC.GetAbility(hero, "ability_dark_carnival_channel_outpost")
			or NPC.GetAbility(hero, "ability_capture")
		if direct then return direct end
		for ai = 0, 15 do
			local ab = NPC.GetAbilityByIndex(hero, ai)
			if ab then
				local an = (Ability.GetName(ab) or ""):lower()
				if an ~= "" and not an:find("^special_bonus") and not an:find("balloon", 1, true) and not an:find("pie", 1, true)
					and (an:find("open_chest", 1, true) or an:find("channel_chest", 1, true) or an:find("capture", 1, true)
						or (an:find("dark_carnival", 1, true) and (an:find("chest", 1, true) or an:find("interact", 1, true)))) then
					return ab
				end
			end
		end
		return nil
	end
	local function is_backstage_chest(name, n, for_quest)
		if not name or name == "" then return false end
		local ln = name:lower()
		if ln:find("ringmaster_box", 1, true) or ln:find("mystery_box", 1, true)
			or ln:find("thinker", 1, true) or ln:find("shopkeeper", 1, true) then
			return false
		end
		local is_elite = (ln == "npc_dota_dark_carnival_elite_chest")
		local is_ch = is_elite
			or ln:find("chest", 1, true) ~= nil
			or ln:find("treasure", 1, true) ~= nil
			or ln:find("coffer", 1, true) ~= nil
			or ln:find("strongbox", 1, true) ~= nil
			or ln == "npc_dota_crate" or ln == "npc_dota_vase"
		if not is_ch then return false end
		local idx = Entity.GetIndex(n)
		if run.opened_chests and run.opened_chests[idx] then return false end
		-- If the OpenEliteChest objective already shows a green checkmark (teammate opened it),
		-- NEVER walk back to the lingering npc_dota_dark_carnival_elite_chest entity!
		if is_elite and not for_quest and run.objectives and run.objectives.OpenEliteChest == true then
			run.opened_chests = run.opened_chests or {}
			run.opened_chests[idx] = true
			return false
		end
		local st_enum = Enum.ModifierState
		local st_oog = st_enum and st_enum.MODIFIER_STATE_OUT_OF_GAME
		local st_unsel = st_enum and st_enum.MODIFIER_STATE_UNSELECTABLE
		if (st_oog and NPC.HasState(n, st_oog))
			or (not for_quest and st_unsel and NPC.HasState(n, st_unsel)) then
			run.opened_chests = run.opened_chests or {}
			run.opened_chests[idx] = true
			return false
		end
		if NPC.HasModifier(n, "modifier_dark_carnival_teleport_then_delete") then return false end
		for _, m in ipairs(NPC.GetModifiers(n) or {}) do
			local mn = (Modifier.GetName(m) or ""):lower()
			if mn:find("opened", 1, true) or mn:find("looted", 1, true) or mn:find("empty", 1, true)
				or mn:find("chest_open", 1, true) or mn:find("claimed", 1, true)
				or mn:find("complete", 1, true) or mn:find("captured", 1, true)
				or mn:find("unlocked", 1, true) or mn:find("activated", 1, true)
				or mn:find("already_open", 1, true) or mn:find("reward_given", 1, true)
				or mn:find("disabled", 1, true) or mn:find("inactive", 1, true)
				or mn:find("_used", 1, true) or mn:find("chest_used", 1, true) then
				run.opened_chests = run.opened_chests or {}
				run.opened_chests[idx] = true
				return false
			end
		end
		return true
	end
	local function open_chest_npc(chest, is_quest)
		local idx = Entity.GetIndex(chest)
		local ok_cn, cn_tmp = pcall(NPC.GetUnitName, chest)
		local cname = ((ok_cn and cn_tmp) or "chest"):lower()
		local cpos = Entity.GetAbsOrigin(chest)
		local cd = (cpos - hpos_room):Length2D()
		local t = now()
		run.opened_chests = run.opened_chests or {}
		local cw = run.chest_watch
		if not cw or cw.idx ~= idx then
			cw = {idx = idx, started = t, arrived = nil, wait_until = 0, tries = 0, channeling = false, chan_end = nil}
			run.chest_watch = cw
		end
		-- Active channel on the chest: NEVER interrupt or time out prematurely!
		if hero_chest_channeling() then
			cw.channeling = true
			cw.chan_end = nil
			cw.arrived = cw.arrived or t
			cw.tries = 0
			set_task("chest")
			run.chest_loot_until = t + 2.6
			if t - cw.started < 11.5 then return true end
		elseif cw.channeling then
			-- Channel just finished: short 0.45s grace, then mark opened and immediately sweep dropped loot!
			cw.chan_end = cw.chan_end or t
			if t - cw.chan_end >= 0.45 then
				run.opened_chests[idx] = true
				run.chest_watch = nil
				run.chest_stick = nil
				run.chest_loot_until = t + 2.6
				run.next_pickup_scan = 0
				log("chest: channel finished", cname, idx)
				return false
			end
			set_task("chest")
			return true
		end
		-- Watchdog: several interact attempts with zero channel ever starting (wrong interaction,
		-- dead server object, chest already consumed by a teammate) — stop standing forever (user report:
		-- chest approached but never opened). Give up and let the run continue.
		if not cw.channeling and (cw.tries or 0) >= 6 then
			run.opened_chests = run.opened_chests or {}
			run.opened_chests[idx] = true
			run.chest_watch = nil
			run.chest_stick = nil
			log("chest: giving up (no channel after 6 tries)", cname, idx)
			return false
		end
		if cd <= 220 then cw.arrived = cw.arrived or t end
		local ally_ch = false
		if cd <= 420 then
			for _, u in ipairs(__world.npcs()) do
				if u ~= hero and Entity.IsAlive(u) and NPC.IsHero(u) and not NPC.IsIllusion(u) and Entity.IsSameTeam(hero, u) then
					if (Entity.GetAbsOrigin(u) - cpos):Length2D() <= 240 and NPC.IsChannellingAbility(u) then
						ally_ch = true
						break
					end
				end
			end
		end
		local arrive_lim = ally_ch and 6.0 or (is_quest and 3.8 or 2.6)
		if (cw.arrived and t - cw.arrived > arrive_lim) or (t - cw.started > 9.5) then
			run.opened_chests[idx] = true
			run.chest_watch = nil
			run.chest_stick = nil
			run.chest_loot_until = t + 2.0
			local mnames = {}
			for _, m in ipairs(NPC.GetModifiers(chest) or {}) do
				local mn = Modifier.GetName(m) or ""
				if mn ~= "" and #mnames < 4 then mnames[#mnames + 1] = mn end
			end
			log("chest: done/skip", cname, idx, #mnames > 0 and table.concat(mnames, ",") or "nomods")
			return false
		end
		if not plates.watch_approach(hero, chest, cname) then
			run.opened_chests[idx] = true
			run.chest_watch = nil
			run.chest_stick = nil
			return false
		end
		set_task("chest")
		run.chest_loot_until = t + 2.2
		local is_crate = (cname == "npc_dota_crate" or cname == "npc_dota_vase")
		local is_elite = (cname == "npc_dota_dark_carnival_elite_chest")
		local inv_s = Enum.ModifierState and Enum.ModifierState.MODIFIER_STATE_INVULNERABLE or 8
		local can_hit = (not Entity.IsSameTeam(hero, chest)) and not NPC.HasState(chest, inv_s)
		if is_crate and can_hit then
			if t >= (cw.wait_until or 0) then
				cw.wait_until = t + 0.75
				order(ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET, chest)
			end
			return true
		end
		-- Hold in-flight interact / channel click so we don't cancel our own approach/channel!
		if t < (cw.wait_until or 0) and cd <= 420 then
			return true
		end
		if cd > 360 then
			walk_to(cpos)
			return true
		end
		-- Chest open = right-click channel like outposts: alternate spell / ATTACK_TARGET / MOVE_TO_TARGET (skip_clip)
		cw.tries = (cw.tries or 0) + 1
		local cspell = find_chest_spell()
		local can_spell = cspell ~= nil and Ability.IsCastable(cspell, NPC.GetMana(hero))
		if can_spell and (cw.tries % 2 == 1) then
			Ability.CastTarget(cspell, chest, false, ext.enabled(), true, TAG)
			log("chest: cast interact", Ability.GetName(cspell) or "?", string.format("d=%.0f", cd))
			run.last_move = nil
			cw.wait_until = t + 1.15
		elseif order_interact(chest) then
			run.last_move = nil
			cw.wait_until = t + 0.95
		elseif not is_elite and can_hit and cw.tries >= 3 and (Entity.GetMaxHealth(chest) or 0) > 1 then
			order(ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET, chest, nil, nil, true)
			cw.wait_until = t + 0.65
		elseif cw.tries % 3 == 2 then
			run.last_move = nil
			order(ORDER.DOTA_UNIT_ORDER_MOVE_TO_TARGET, chest, nil, nil, true)
			cw.wait_until = t + 0.90
		else
			run.last_move = nil
			order(ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET, chest, nil, nil, true)
			cw.wait_until = t + 0.95
		end
		return true
	end

	-- 1) Open required elite chests AND proactive backstage chests IMMEDIATELY upon entering backstage (before shopping!)
	if wants("OpenEliteChest") then
		local chest = pick_room_npc(function(name, n)
			return is_backstage_chest(name, n, true)
		end, 4200)
		if chest and open_chest_npc(chest, true) then return true end
	end
	if run.in_airlock and (now() - (run.airlock_at or now())) < 70 then
		-- Detect a chest entity that just vanished after being opened so we sweep its burst loot right away
		if run.chest_watch then
			local ok_ce, ce = false, nil
			if Entity.Get then ok_ce, ce = pcall(Entity.Get, run.chest_watch.idx) end
			if not (ok_ce and ce and Entities.Contains(ce) and Entity.IsAlive(ce)) then
				run.opened_chests = run.opened_chests or {}
				run.opened_chests[run.chest_watch.idx] = true
				run.chest_watch = nil
				run.chest_stick = nil
				run.chest_loot_until = now() + 1.6
				run.next_pickup_scan = 0
			end
		end
		local _, r_al = plates.ally_info(hero)
		local bc_range = (#r_al >= 2) and 900 or 2600
		local t_bc = now()
		local bonus_chest = nil
		local stick_c = run.chest_stick
		if stick_c and t_bc < stick_c.until_t then
			local ok_e, e2 = pcall(Entity.Get, stick_c.idx)
			if ok_e and e2 and Entities.Contains(e2) and Entity.IsNPC(e2) and Entity.IsAlive(e2)
				and not (run.opened_chests and run.opened_chests[stick_c.idx])
				and is_backstage_chest(NPC.GetUnitName(e2), e2, false) then
				bonus_chest = e2
			else
				run.chest_stick = nil
			end
		end
		if not bonus_chest then
			bonus_chest = pick_room_npc(function(name, n)
				return is_backstage_chest(name, n, false)
			end, bc_range)
			if bonus_chest then run.chest_stick = {idx = Entity.GetIndex(bonus_chest), until_t = t_bc + 2.0} end
		end
		if bonus_chest and open_chest_npc(bonus_chest, false) then return true end
		-- Immediately grab loot dropped by the chest (or coins/lives right along our path) BEFORE shopping!
		local loot_r = (t_bc < (run.chest_loot_until or 0)) and 1600 or 750
		local early_drop, early_info = nearest_pickup(hero, loot_r, {fast = t_bc < (run.chest_loot_until or 0), check_path = true, include_physical = true})
		if early_drop and early_info and plates.approach_pickup(hero, early_drop, early_info, 3.6) then
			return true
		end
	end

	if wants("ClaimDoorPrize") then
		local npc = pick_room_npc(function(name)
			return name:find("door_prize", 1, true) ~= nil
		end, 4600)
		if npc and plates.watch_approach(hero, npc, "door_prize") then
			set_task("talk", "door prize"); talk_to(npc); return true
		end
	end
	local function is_event_npc(name)
		if not name or name == "" or name == SHOPKEEPER or name:find("door_prize", 1, true) then return false end
		if name:find(NPC_PREFIX, 1, true) == 1 then return true end
		if name:find("^npc_dota_dark_carnival_") then
			if name:find("shrine", 1, true) or name:find("chest", 1, true) or name:find("crate", 1, true)
				or name:find("vase", 1, true) or name:find("thinker", 1, true) or name:find("airlock", 1, true)
				or name:find("button", 1, true) or name:find("frog", 1, true) or name:find("broodmother", 1, true)
				or name:find("vip", 1, true) or name:find("prison", 1, true) or name:find("outpost", 1, true)
				or name:find("ringmaster_box", 1, true) or name:find("lamp", 1, true) or name:find("rope", 1, true)
				or name:find("tombstone", 1, true) then
				return false
			end
			for _, kw in ipairs({"event_npc", "scrappy", "crumpy", "souvenir", "scroll_dealer", "life_broker",
				"augment_smith", "augment_tuner", "egg_keeper", "ditto", "doozy", "tubby", "tonko",
				"zappy", "bashy", "splashy", "rubick", "ogre_magi"}) do
				if name:find(kw, 1, true) then return true end
			end
		end
		return false
	end
	local function approach_event_npc(npc)
		if not plates.watch_approach(hero, npc, NPC.GetUnitName(npc)) then return false end
		local idx = Entity.GetIndex(npc)
		local t = now()
		local w = run.talk_watch
		if not w or w.idx ~= idx then
			run.talk_watch = {idx = idx, since = t}
		elseif t - w.since > 11 then
			log("talk timeout", NPC.GetUnitName(npc), idx)
			run.talked[idx] = "timeout"
			run.talk_watch = nil
			return false
		end
		set_task("talk", NPC.GetUnitName(npc):gsub("^" .. NPC_PREFIX, ""):gsub("^npc_dota_dark_carnival_", ""))
		talk_to(npc)
		return true
	end
	if wants("TalkToEventNPC") then
		local npc = pick_room_npc(function(name, n)
			return is_event_npc(name) and not run.talked[Entity.GetIndex(n)]
		end, 4800)
		if not npc and now() - (run.last_dialog_end or -99) > 3.2 then
			-- Objective still incomplete after visiting all known NPCs: retry dismissed/walked/timed-out ones (up to 3x)
			run.talk_retries = run.talk_retries or {}
			local best, best_pri, best_d
			local hpos = Entity.GetAbsOrigin(hero)
			for _, n in ipairs(__world.npcs()) do
				if n ~= hero and Entity.IsAlive(n) and in_this_room(n) then
					local name = NPC.GetUnitName(n)
					local idx = Entity.GetIndex(n)
					local tries = run.talk_retries[idx] or 0
					if is_event_npc(name) and tries < 3 then
						local o = Entity.GetAbsOrigin(n)
						local d = (o - hpos):Length2D()
						if d <= 4400 and plates.path_ok(hpos, o) then
							local st = run.talked[idx]
							local pri = (st == "walked" and 1) or (st == "dismiss" and 2) or (st == "timeout" and 3) or 4
							if not best or pri < best_pri or (pri == best_pri and d < best_d) then
								best, best_pri, best_d = n, pri, d
							end
						end
					end
				end
			end
			if best then
				local bidx = Entity.GetIndex(best)
				run.talk_retries[bidx] = (run.talk_retries[bidx] or 0) + 1
				run.talked[bidx] = nil
				log("talk retry", NPC.GetUnitName(best), run.talk_retries[bidx])
				npc = best
			end
		end
		if npc and approach_event_npc(npc) then return true end
	end
	if wants("GoShopping") and now() - (run.shop_closed or -99) > 4 then
		run.shop_finishes = run.shop_finishes or {}
		local npc = pick_room_npc(function(name, n)
			local idx = Entity.GetIndex(n)
			return name == SHOPKEEPER and (run.shop_finishes[idx] or 0) == 0 and run.talked[idx] ~= "timeout"
		end, 4800)
		if npc and plates.watch_approach(hero, npc, "shopkeeper") then
			local idx = Entity.GetIndex(npc)
			local t = now()
			local w = run.talk_watch
			if not w or w.idx ~= idx then
				run.talk_watch = {idx = idx, since = t}
			elseif t - w.since > 14 then
				log("shop talk timeout", idx)
				run.talked[idx] = "timeout"
				run.talk_watch = nil
				npc = nil
			end
			if npc then run.shop_click_at = now(); set_task("shop"); talk_to(npc); return true end
		end
	end
	-- Multi-NPC / silent-HUD airlocks: visit any unvisited event NPC, shopkeeper,
	-- and sweep any remaining dropped coins / bonus lives / own affixes before parking on the pressure plate!
	if run.in_airlock and (now() - (run.airlock_at or now())) < 70 then
		local extra = pick_room_npc(function(name, n)
			local idx = Entity.GetIndex(n)
			return is_event_npc(name) and not run.talked[idx] and (run.visits[idx] or 0) == 0
		end, 4200)
		if extra and approach_event_npc(extra) then return true end
		if run.objectives.GoShopping == nil and now() - (run.shop_closed or -99) > 4 then
			run.shop_finishes = run.shop_finishes or {}
			local shop_npc = pick_room_npc(function(name, n)
				local idx = Entity.GetIndex(n)
				return name == SHOPKEEPER and not run.talked[idx] and (run.visits[idx] or 0) == 0 and (run.shop_finishes[idx] or 0) == 0
			end, 4200)
			if shop_npc and approach_event_npc(shop_npc) then
				run.shop_click_at = now()
				set_task("shop")
				return true
			end
		end
		-- Sweep any remaining coins, bonus lives, tomes, and own affixes dropped in backstage
		local bdrop, binfo = nearest_pickup(hero, 2400, {fast = now() < (run.chest_loot_until or 0), check_path = true, include_physical = true})
		if bdrop and binfo and plates.approach_pickup(hero, bdrop, binfo, 4.2) then
			return true
		end
	end
	run.chest_watch = nil
	run.talk_watch = nil
	run.approach_watch = nil
	if wants("StandOnPressurePlate") or run.in_airlock then
		if stand_on_plate(hero) then return true end
	end
	if run.in_airlock and plates.explore_corridor(hero) then return true end
	return false
end

-- Gate is open, but don't sprint out of a half-cleared arena: finish off the mobs around us and
-- sweep the loot first. Bounded by the "Clear Before Exit" time cap, HP, crowd size, a running
-- phase clock and the team already waiting at the exit. Once it decides to leave it stays decided
-- for this gate (no flapping between harvesting and rushing). R'shan is handled by the caller.
function sready.post_gate_harvest(hero, pos, exit_goal)
	local t = now()
	local h = run.harvest
	if not h or h.key ~= run.stage_start_at then
		h = {key = run.stage_start_at, since = t, over = false, team_wait = nil}
		run.harvest = h
	end
	if h.over then return false end
	local function done(why)
		h.over = true
		log("harvest over:", why, string.format("%.1fs", t - h.since))
		RUNLOG.event("harvest", {why = why, s = t - h.since, enc = run.encounter})
		return false
	end
	local cap = ui.harvest_time and ui.harvest_time:Get() or 0
	if not (ui.harvest and ui.harvest:Get()) or cap <= 0 then return done("off") end
	local enc = (run.encounter or ""):lower()
	if enc:find("^bonus_") or enc:find("^sideshow_") or enc:find("^minigame_") then return done("bonus stage") end
	if run.in_airlock or run.in_vestibule then return done("already at exit") end
	if t - h.since >= cap then return done("time cap") end
	local hp = hp_frac(hero)
	if hp < TUNE.harvest.hp_stop then return done("low hp") end
	-- a clock still ticking after the gate opened: keep enough of it to walk out
	local left = phase_left()
	if left and left > 0 then
		local speed = math.max(200, NPC.GetMoveSpeed(hero))
		if left < path_length(pos, exit_goal) * 1.3 / speed + TUNE.harvest.clock_margin then return done("clock") end
	end
	-- don't make the whole team wait: everyone else already on the exit plate for 6s -> go
	local peers, rpeers = plates.ally_info(hero)
	if #peers > 0 and #rpeers >= #peers then
		h.team_wait = h.team_wait or t
		if t - h.team_wait >= TUNE.harvest.team_wait then return done("team waiting") end
	else
		h.team_wait = nil
	end
	if ui.fight:Get() then
		local units = {}
		for _, u in ipairs(fight.enemies(hero, pos, TUNE.harvest.enemy_radius)) do
			if fight.dist(u.x, u.y, exit_goal.x, exit_goal.y) <= TUNE.harvest.enemy_exit_leash then units[#units + 1] = u end
		end
		if #units > 0 then
			local cw = 0
			for _, u in ipairs(units) do
				if fight.dist(pos.x, pos.y, u.x, u.y) <= 700 then cw = cw + (u.weight or 1) end
			end
			local lim = engage_limit(hero, hp)
			if cw > lim * TUNE.harvest.crowd_mult or (hp < 0.6 and cw > lim * TUNE.harvest.crowd_mult_hurt) then return done("too many mobs") end
			h.empty_at = nil
			combat_step(hero, units, nil, 0.6, exit_goal)
			set_task("fight", "clear before exit")
			return true
		end
	end
	local drop, info = nearest_pickup(hero, TUNE.harvest.loot_radius, {fast = true, safe_only = true, include_physical = true, check_path = true})
	if drop and info and plates.approach_pickup(hero, drop, info, 3.2) then
		h.empty_at = nil
		set_task("pickup")
		return true
	end
	local rewards = side.scan_pickups_and_hazards(hero, pos, 1600)
	local best_r = rewards and rewards[1]
	if best_r and best_r.pos and (best_r.val or 0) >= 35 and plates.near_path_ok(pos, best_r.pos, 110) then
		h.empty_at = nil
		set_task("pickup")
		walk_to(best_r.pos, false)
		return true
	end
	-- loot can still be raining down right after the last kill: give it a short beat before giving up
	h.empty_at = h.empty_at or t
	if t - h.empty_at < TUNE.harvest.loot_settle then
		set_task("pickup")
		return true
	end
	return done("arena clear")
end

local function stage_step(hero)
	local pos = Entity.GetAbsOrigin(hero)
	if not run.safe then run.safe = pos end
	-- Never interrupt an active outpost/objective channel (unless spotlight forces moving, the door is open,
	-- a washout crowd is closing in, or we're critically hurt — then the channel is over, run!)
	local ch_foes = ui.fight:Get() and fight.enemies(hero, pos, 520) or {}
	if __hero_channel_like(hero)
		and not spot.active and not backstage_open() and hp_frac(hero) >= 0.24 and #ch_foes < 6 then
		set_task("optional", "channel")
		return true
	end
	run.survive_boss = ui.fight:Get() and wants("DefeatBoss") and boss_out_of_reach(hero)
	if ui.sideshows:Get() then
		local skind = side.detect_kind(hero)
		if skind then
			local ok_ss, res_ss = pcall(sideshow_step, hero, skind)
			if not ok_ss then
				log("sideshow error", skind, tostring(res_ss))
			elseif res_ss then
				return true
			end
		end
	end
	-- Explicit pressure-plate objective outside airlock (e.g. stage 3-3 / penultimate fight 4-button start)
	-- NEVER hijack an open exit or a finished minigame (e.g. Rolling Globe / Brawl / Boxes exiting to backstage)!
	local bonus_done_early = run.brawl_done or side.brawl_done or side.mbox_done or side.cannon_done or side.globe_done or side.uni_done or side.rope_done
	if ui.objectives:Get() and wants("StandOnPressurePlate") and not backstage_open() and not bonus_done_early then
		local near_e = ui.fight:Get() and fight.enemies(hero, pos, 600) or {}
		if #near_e == 0 then
			if sready.holdout_plate_step(hero) then return true end
			if stand_on_plate(hero) then return true end
			local _, rp_st, tc_st = plates.ally_info(hero)
			local anc_st = (rp_st[1] and rp_st[1].pos) or tc_st
			if sready.step(hero, "plate", anc_st, {rect_ok = true, quad_ok = true}) then return true end
			-- Buttons still deeper ahead in fog: walk out into the room so they enter vision and lock on!
			local fwd = hint_spot(hero) or run.arrow or exit_spot(hero, true) or spot.arena_center(hero, pos)
			if fwd and (fwd - pos):Length2D() > 260 then
				set_task("plate_go")
				walk_to(fwd, false)
				return true
			end
		end
	end
	-- R'shan is coming / gate is ACTUALLY open (or boss is dead!): prioritize entering the exit immediately.
	-- Never fake `open = true` while a timed Survive/DefeatBoss clock is still running (GetBackstage can sit false early!).
	if wants("DefeatBoss") and not run.backstage_event and not run.arrow and (run.backstage_open or run.boss_killed) then
		gate.close("DefeatBoss still pending", true)
	end
	local open = backstage_open()
	-- Extra boss-stage safeguard: ONLY after DefeatBoss is no longer pending (DefeatBoss ~= false),
	-- at least 15s into the stage, with no live boss nearby, AND an ally on a ready plate >1200u away
	-- from the starting airlock (so lingering ready-plate modifiers right at stage transition NEVER false-trigger!).
	run.stage_start_at = run.stage_start_at or now()
	if not open and run.had_boss_obj and run.objectives.DefeatBoss ~= false
		and (now() - run.stage_start_at) >= 15 then
		local _, rpeers = plates.ally_info(hero)
		local far_ready = false
		for _, rp in ipairs(rpeers) do
			if not run.stage_start_pos or (rp.pos - run.stage_start_pos):Length2D() > 1200 then
				far_ready = true
				break
			end
		end
		if far_ready then
			local boss_alive = false
			for _, u in ipairs(fight.enemies(hero, pos, 4500)) do
				local un = NPC.GetUnitName(u.npc) or ""
				if un:find("_automaton$") or (spot.is_boss_unit and spot.is_boss_unit(un)) then
					boss_alive = true
					break
				end
			end
			if not boss_alive then
				gate.boss_dead("ally on ready plate, no boss in sight")
				gate.open("ally on ready plate after boss")
				open = true
			end
		end
	end
	local _, roshan_pos, roshan_dist = plates.find_roshan(hero)
	local roshan_live = roshan_pos ~= nil
	local want_exit = ui.objectives:Get() and (open or roshan_live)
		and (roshan_live or wants("GetBackstage") or run.backstage_open or run.boss_killed
			or run.objectives.Survive == true or run.objectives.DefeatBoss == true or run.arrow ~= nil)
	local exit_goal = want_exit and (run.arrow or exit_spot(hero, true) or hint_spot(hero)) or nil
	if want_exit and exit_goal then
		local t_now = now()
		-- Post-kill boss coin sweep (controlled by UI toggle "Loot Boss Coins"):
		-- grab dropped boss coins / bonus lives / affixes within 2200u right after boss death (up to 9.5s cap)
		-- before rushing into the backstage exit! NEVER stop for coins if R'shan is alive!
		local boss_just_died = (not roshan_live) and (run.boss_killed or run.objectives.DefeatBoss == true)
			and (ui.boss_coins and ui.boss_coins:Get())
		if boss_just_died and (t_now - (run.boss_killed_at or t_now)) < TUNE.boss_coins.window and hp_frac(hero) > TUNE.boss_coins.hp_min then
			local b_coin, b_info = nearest_pickup(hero, TUNE.boss_coins.radius, {fast = true, coins_only = true, safe_only = true, include_physical = true})
			-- A coin sitting safely inside the Puppet King's ring is fair game; nothing else is worth it while spotlighting
			local in_spot_ok = (not spot.active) or (b_info and spot.point_inside(b_info.pos.x, b_info.pos.y, 44))
			if b_coin and b_info and in_spot_ok then
				local near_threat = fight.enemies(hero, pos, 420)
				if #near_threat == 0 or hp_frac(hero) > 0.50 then
					if plates.approach_pickup(hero, b_coin, b_info, 3.2) then
						return true
					end
				end
			elseif (t_now - (run.boss_killed_at or t_now)) < 0.85 and run.last_boss_pos
				and (run.last_boss_pos - pos):Length2D() < 850 and #fight.enemies(hero, pos, 500) == 0 then
				-- Short moment for boss death coin fountain to finish landing
				run.next_pickup_scan = 0
				set_task("pickup")
				return true
			end
		end
		if not roshan_live and not run.backstage_since and sready.post_gate_harvest(hero, pos, exit_goal) then
			return true
		end
		if not run.backstage_since then
			-- Gate JUST opened: purge stale closed-curtain nav cache & drop any old kite heading immediately!
			run.backstage_since = t_now
			run.barrier_cache, run.barrier_locked, run.barrier_tgt, run.in_vestibule, run.wall_cells, run.channel_wait = nil, nil, nil, nil, nil, nil
			run.door_hyst = nil
			run.spot, run.path, run.mv, run.last_move, run.stuck_dirs = nil, nil, nil, nil, nil
			run.walk_detour, run.walk_direct = nil, nil
			run.rush_commit_until, run.rush_blk_at = nil, nil
			if plates.clear_nav_cache then plates.clear_nav_cache() end
			shared.kiting_until = 0
			log("gate OPEN -> rushing exit", string.format("%.0f,%.0f (d=%.0f)", exit_goal.x, exit_goal.y, (exit_goal - pos):Length2D()))
		end
		local rush_s = t_now - run.backstage_since
		local dist_exit = (exit_goal - pos):Length2D()
		local eff_exit = path_length(pos, exit_goal)
		local hp = hp_frac(hero)
		local exit_wp = waypoint(pos, exit_goal)
		shared.goal = {x = exit_wp.x, y = exit_wp.y, until_t = t_now + 2.5}
		-- Pop Phase Boots / Bearings / Drums / Striders while rushing the open door to slip past mobs & reach exit faster
		if ui.items:Get() and dist_exit > 140 then
			local mana_now = NPC.GetMana(hero)
			for _, spd_name in ipairs({"item_phase_boots", "item_dc_boots_of_bearing", "item_boots_of_bearing", "item_ancient_janggo", "item_dc_mistwoods_striders", "item_spider_legs"}) do
				local sb = NPC.GetItem(hero, spd_name, true)
				if sb and not (Ability.IsPassive and Ability.IsPassive(sb)) and Ability.IsCastable(sb, mana_now) then
					Ability.CastNoTarget(sb, false, ext.enabled(), true, TAG)
					break
				end
			end
		end
		-- Only treat ourselves as "at the doorway" when we are ACTUALLY close along the walkable path
		-- (prevents false doorway triggers when standing <240u across a black chasm or fence from the arch!).
		-- If R'shan is within 900u, NEVER stop at the outside threshold: sprint all the way past the arch (<= 145u)!
		local roshan_close = roshan_live and roshan_dist < 900
		local door_hyst = (not roshan_close) and run.door_hyst and t_now < run.door_hyst
		local at_door = (run.in_vestibule and dist_exit <= 1250 and #fight.enemies(hero, pos, 360) == 0)
			or (not roshan_close and dist_exit <= (door_hyst and 330 or 240) and (door_hyst or eff_exit <= 380 or clear_line(pos, exit_goal)))
			or (roshan_close and dist_exit <= 145)
		if not at_door and roshan_live and roshan_dist < 760 then
			-- Active R'shan evasion: curve around R'shan's 400u insta-kill grab zone while sprinting toward the exit!
			local esc_pt = plates.roshan_escape_pt(pos, exit_wp, roshan_pos)
			if esc_pt then
				sustain(hero)
				set_task("backstage")
				move_to(esc_pt, false)
				return true
			end
		end
		if not at_door and dist_exit <= 680 and stalled(pos, exit_goal, 1.1) and not NPC.IsStunned(hero) then
			-- Snapped waypoint is under our feet and A* can't see the open gate/curtain: order the arch directly,
			-- the engine's own pathfinder knows the open gate (our grid may not).
			set_task("backstage")
			log("exit: pushing through the open gate directly", string.format("dist=%.0f", dist_exit))
			move_to(exit_goal, false)
			return true
		end
		if at_door then
			run.door_hyst = t_now + 1.5 -- keep the doorway alive for 1.5s so orders don't flap at the boundary
			-- Mark vestibule ONLY once actually crossing the arch (<= 145u), never while still 220u outside in R'shan's reach!
			if dist_exit <= 145 then run.in_vestibule = true end
			if dist_exit > 1250 then run.in_vestibule = nil end
			if roshan_close and dist_exit > 145 and not run.in_vestibule then
				set_task("backstage")
				walk_to(exit_goal, false)
				return true
			end
			-- If we already crossed the open curtain before HUD toggles HasClass("Airlock"),
			-- step inward toward ready/grouped allies or a reachable room NPC (never stop at the decorative shrine).
			if #fight.enemies(hero, pos, 360) == 0 then
				local _, rpeers, team_c = plates.ally_info(hero)
				local inner_tgt = (rpeers[1] and rpeers[1].pos) or nil
				if not inner_tgt and team_c and (team_c - pos):Length2D() > 360
					and (not run.safe or (team_c - run.safe):Length2D() > (exit_goal - run.safe):Length2D() + 100)
					and plates.path_ok(pos, team_c) then
					inner_tgt = team_c
				end
				if not inner_tgt then
					local rn = nearest_npc(hero, function(name, n)
						if plates.is_old_npc(n) or plates.is_bad_npc(n) then return false end
						return name:find(NPC_PREFIX, 1, true) == 1 or name == SHOPKEEPER
							or name == "npc_dota_dark_carnival_elite_chest" or name:find("door_prize", 1, true) ~= nil
					end, 1600)
					if rn then
						local ro = Entity.GetAbsOrigin(rn)
						if (ro - pos):Length2D() > 180 and plates.point_visible(ro) ~= false and plates.path_ok(pos, ro) then
							inner_tgt = ro
						end
					end
				end
				if inner_tgt then
					set_task("backstage")
					walk_to(inner_tgt, false)
					return true
				end
			end
			local plate_done = run.objectives and (
				run.objectives.StandOnPressurePlate == true
				or (run.objectives.GetBackstage == true and run.objectives.StandOnPressurePlate == nil)
			)
			local al = find_airlock(hero)
			if not plate_done and al and (Entity.GetAbsOrigin(al) - exit_goal):Length2D() < 650 then
				if stand_on_plate(hero, exit_goal, 550) then return true end
			end
			-- Prevent plate_go <-> backstage oscillation: never chase a distant/completed plate (e.g. 884u back in arena)
			-- when already standing at the exit doorway! Only step onto active plates within 480u of exit_goal.
			if not plate_done and run.plate_spot and (run.plate_spot - exit_goal):Length2D() <= 480 and dist_exit <= 520 then
				if stand_on_plate(hero, exit_goal, 480) then return true end
			end
			-- Once we have stepped through the exit arch into the vestibule (dist_exit <= 145), remember it
			-- so advancing 400..800u left/forward up to the blue energy barrier isn't pulled back onto exit_goal!
			if dist_exit <= 145 then run.in_vestibule = true end
			if dist_exit > 1250 then run.in_vestibule = nil end
			if dist_exit > 110 and not run.in_vestibule then
				set_task("backstage")
				walk_to(exit_goal, false)
				return true
			end
			if not plate_done and stand_on_plate(hero, exit_goal, 480) then return true end
			-- Waiting inside the backstage transition vestibule for teammates: advance right up to the blue energy barrier
			-- instead of idling back next to the entry arch / shrine!
			if #fight.enemies(hero, pos, 380) == 0 then
				if roshan_close then run.barrier_locked = nil end
				if plates.step_to_barrier(hero, exit_goal) then
					run.in_vestibule = true
					return true
				end
				-- Barrier dropped / teammates already pushed through: head deeper inside instead of AFK-waiting at the arch!
				local any_deeper = false
				for _, pe in ipairs(plates.ally_info(hero)) do
					if pe.pos and (pe.pos - exit_goal):Length2D() > (pos - exit_goal):Length2D() + 120 then any_deeper = true break end
				end
				if any_deeper and plates.explore_corridor(hero) then
					run.in_vestibule = true
					return true
				end
			end
			-- If we drifted without a barrier spot, stay cleanly inside the vestibule doorway
			set_task("backstage", "wait")
			return true
		end
		local units = ui.fight:Get() and fight.enemies(hero, pos, 950) or {}
		-- Check lane threat along the actual A* waypoint direction (NOT straight across a chasm!)
		local lane_threat = 0
		local wp_dist = (exit_wp - pos):Length2D()
		if wp_dist > 1 and #units > 0 then
			local dx, dy = (exit_wp.x - pos.x) / wp_dist, (exit_wp.y - pos.y) / wp_dist
			local check_len = math.min(wp_dist, 720)
			for _, u in ipairs(units) do
				local ux, uy = u.x - pos.x, u.y - pos.y
				local proj = ux * dx + uy * dy
				if proj > -40 and proj < check_len then
					local perp = math.abs(ux * (-dy) + uy * dx)
					if perp < 195 + (u.hull or 24) then
						lane_threat = lane_threat + (u.threat or u.weight or 1)
					end
				end
			end
		end
		local lane_clear = lane_threat <= TUNE.rush.lane_clear
		-- Survival-first through an OPEN gate (user report: 30+ clowns zerged the bot at the crossing, hp 100->16%).
		-- Don't walk/burn straight into a clump camping the lane at low HP: kite toward the exit instead,
		-- the gate does NOT close on us. Only commit when the lane or HP actually allows it.
		local clump_threat = 0
		for _, u in ipairs(units) do
			if fight.dist(pos.x, pos.y, u.x, u.y) < TUNE.rush.camp_radius then
				clump_threat = clump_threat + (u.threat or u.weight or 1)
			end
		end
		-- low with a crowd around (not only at the door): get clear first through combat_step's recover
		local crowd_n = 0
		for _, u in ipairs(units) do
			if fight.dist(pos.x, pos.y, u.x, u.y) < 600 then crowd_n = crowd_n + 1 end
		end
		local door_camped = (clump_threat >= TUNE.rush.camp_threat and hp < TUNE.rush.camp_hp)
			or clump_threat >= TUNE.rush.camp_crowd
			or (hp < TUNE.danger.low_hp + 0.05 and crowd_n >= 4)
		-- Wide boss arenas can be 2500-4000u across: commit to the open exit when boss is dead or lane is clear,
		-- but never into a camped doorway with hp already falling.
		local boss_done = run.boss_killed or run.objectives.DefeatBoss == true
		local R = TUNE.rush
		local direct_commit = roshan_live or (not door_camped and (
			(boss_done and hp > R.boss_done_hp and (#units == 0 or lane_clear or rush_s > R.late_after))
			or (lane_clear and eff_exit <= R.far and hp > R.lane_hp)
			or (eff_exit <= R.near and hp > R.near_hp)
			or (eff_exit <= R.mid and hp > R.mid_hp)
			or (rush_s > R.late_after and eff_exit <= R.far and hp > R.late_hp)))
		-- Hysteresis: once committed (or mid-wall-detour), don't flap back to combat_step every 0.3s
		if direct_commit then
			run.rush_commit_until = t_now + 1.4
		elseif not door_camped and hp > R.lane_hp and (t_now < (run.rush_commit_until or 0) or (run.walk_detour and t_now < run.walk_detour.until_t)) then
			direct_commit = true
		end
		if direct_commit then
			sustain(hero)
			-- When R'shan is closing in (< 1400u), NEVER stop to cast spells or swing at creeps: pure sprint to backstage!
			if ui.fight:Get() and #units > 0 and not (roshan_live and roshan_dist < 1400) then
				-- Instant/fast spells, shields (Crimson/Pipe), heals on the move
				if fight_step(hero, units, true, true, {kiting = true, max_cp = eff_exit > 480 and 0.22 or 0.05}) then
					set_task("backstage")
					return true
				end
				-- Only take a single anti-bodyblock swing if a mob is ACTUALLY in front of our movement vector
				-- (never stop for 3.5s attacking side/rear mobs when we're actually routing around a wall!)
				if stalled(pos, exit_goal, 1.8) and t_now >= (run.rush_blk_at or 0) and not NPC.IsStunned(hero) then
					local fdx, fdy = exit_wp.x - pos.x, exit_wp.y - pos.y
					local flen = math.sqrt(fdx * fdx + fdy * fdy)
					if flen > 1 then fdx, fdy = fdx / flen, fdy / flen end
					local blk, bd
					for _, u in ipairs(units) do
						local ux, uy = u.x - pos.x, u.y - pos.y
						local ud = math.sqrt(ux * ux + uy * uy)
						if ud < 155 and ud > 1 and (flen <= 1 or (ux * fdx + uy * fdy) / ud > 0.35)
							and clear_line(pos, Vector(u.x, u.y, pos.z)) and (not bd or ud < bd) then
							blk, bd = u, ud
						end
					end
					if blk then
						run.rush_blk_at = t_now + 1.4
						set_task("backstage")
						order(ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET, blk.npc)
						return true
					end
				end
			end
			set_task("backstage")
			walk_to(exit_goal, false)
			return true
		end
		if ui.fight:Get() and #units > 0 then
			local rush_pull = math.min(10.0, 5.2 + (eff_exit < 1400 and 2.2 or 0) + math.min(2.6, rush_s * 0.30))
			combat_step(hero, units, exit_wp, rush_pull, nil, exit_goal, true)
			set_task("backstage")
			return true
		end
		set_task("backstage")
		walk_to(exit_goal, false)
		return true
	elseif roshan_live and roshan_dist < 760 then
		local esc_pt = plates.roshan_escape_pt(pos, nil, roshan_pos)
		if esc_pt then
			sustain(hero)
			set_task("backstage")
			move_to(esc_pt, false)
			return true
		end
	else
		run.backstage_since = nil
		run.rush_commit_until, run.rush_blk_at = nil, nil
		run.in_vestibule, run.barrier_locked, run.door_hyst = nil, nil, nil
	end
	-- Adaptive exit positioning on Survive stages (auto balance, no user setting):
	-- On easy/safe rooms (healthy HP, manageable crowd), fight actively across the ENTIRE arena for 3★ Cogs & gold
	-- instead of camping AFK next to a closed door 35s early! Pull back early only when low HP, overwhelmed,
	-- or near the end of the clock.
	local hold, hold_exit, hold_left, hunt_reach, corridor_goal, anchor_pull
	if ui.objectives:Get() and wants("Survive") and not wants("DefeatBoss") then
		local left = phase_left()
		local exit = left and exit_spot(hero)
		if exit then
			hold_exit, hold_left = exit, left
			hold = hold_spot(exit)
			if run.hold_override and now() >= run.hold_override.until_t then run.hold_override = nil end
			local d = (hold - pos):Length2D()
			local plen = path_length(pos, hold)
			local corridor = plen > d * 1.45 and plen > 1400
			local eff_d = math.max(d, plen)
			local speed = math.max(200, NPC.GetMoveSpeed(hero))
			local travel = math.max(1.25 * plen, 1.55 * d) / speed
			local hp_now = hp_frac(hero)
			local units = ui.fight:Get() and fight.enemies(hero, pos, 1050) or {}
			local cw = 0
			for _, u in ipairs(units) do
				if fight.dist(pos.x, pos.y, u.x, u.y) <= 650 then
					cw = cw + (u.weight or 1)
				end
			end
			local lim_s = engage_limit(hero, hp_now)
			local overwhelmed = (hp_now < 0.72 and cw > lim_s * 1.45) or (cw > lim_s * 2.25)
			local in_danger = hp_now < 0.44 or overwhelmed
			-- Buffer before gate opens: 8s standard (14s when hurt/overwhelmed, 11s in long corridors)
			local buf = (in_danger and 14 or (corridor and 11 or 8))
			local flood_raw = left < travel + buf
			local t_fl = now()
			-- 1.8s hysteresis stops fight <-> to_exit flip-flopping every 0.3s when crowd oscillates near the threshold
			if flood_raw then
				run.exit_commit_until = t_fl + 1.8
			elseif run.exit_commit_until and t_fl >= run.exit_commit_until then
				run.exit_commit_until = nil
			end
			local flood = flood_raw or (run.exit_commit_until ~= nil and left < travel + buf + 2.5)
			if ui.optional:Get() and carrying_crystal(hero) and optional_safe(hero) and optional_step(hero) then return true end
			if not flood and ui.optional:Get() and optional_safe(hero) and optional_step(hero) then return true end
			local leash = left <= 6 and 210 or (flood and (in_danger and 380 or 540) or 2600)
			-- Gentle kite bias toward exit early; tighten only during the final approach
			local pull_win = in_danger and 24 or 16
			if left <= math.max(10, buf + 3) then
				anchor_pull = 1.25 + (1 - left / math.max(10, buf + 3)) * 1.15
			elseif left <= pull_win then
				anchor_pull = 0.38 + (pull_win - left) / math.max(6, pull_win) * 0.55
			else
				anchor_pull = (in_danger and 0.24) or 0.08
			end
			-- low HP: stop dragging toward the exit, unless the clock is out and nothing is on us
			local hurt = hp_now < 0.42 and (not flood or cw > lim_s * 0.5)
			-- Never truncate room reach 36s early on easy rooms! Only shrink when clock approaches `travel + buf`.
			-- Once `flood` is active (or left <= 10), NEVER leave the exit path to chase creeps away from `hold`!
			local shrink_t = in_danger and 18 or 11
			local reach = math.max(leash, (left - shrink_t) * speed * 0.78)
			local fighting = (not flood or (left > 10 and d <= 380 and not in_danger)) and #units > 0 and eff_d <= reach
			hunt_reach = (left > 18 and not in_danger) and 5800
				or (left > 12 and math.max(2600, reach) or (left > 8 and 650 or 320))
			if fighting then run.progress = nil end
			if corridor and fighting and eff_d > leash then corridor_goal = hold end
			local stuck, closest, slow = false, nil, 0
			local far = eff_d > (flood and leash or reach)
			if far and not hurt and not fighting then stuck, closest, slow = stalled(pos, hold, 10) end
			if stuck and #units == 0 and not run.hold_override then
				run.hold_override = {pos = closest, until_t = now() + 12}
				run.progress = nil
				log("exit hold out of reach, waiting at", string.format("%.0f,%.0f", closest.x, closest.y))
				hold, d, eff_d = closest, (closest - pos):Length2D(), (closest - pos):Length2D()
				far = eff_d > (flood and leash or reach)
			end
			if far and not hurt and not fighting then
				local urgency = flood and math.min(3.5, math.max(1.5, (travel + buf - left) / 4.2)) or (corridor and 1.35 or 1.15)
				if flood then urgency = math.min(4.0, urgency + math.min(1.6, slow / 5.5)) end
				if ui.fight:Get() and #units > 0 then
					combat_step(hero, units, waypoint(pos, hold), urgency, hold, hold)
					set_task("to_exit")
					return true
				end
				-- Even when no enemies are inside 1050u, toss long-range spells/buffs if chasing mobs are in 1250u
				if ui.fight:Get() then
					local poke = fight.enemies(hero, pos, 1250)
					if #poke > 0 and fight_step(hero, poke, true, true, {kiting = true, max_cp = 0.25}) then
						set_task("to_exit")
						return true
					end
				end
				set_task("to_exit")
				walk_to(hold)
				return true
			end
		end
	elseif run.survive_boss then
		-- When surviving a truly unkillable Act 1/2 boss clock, only lean toward the exit in the final 14s
		local left = phase_left()
		local exit = left and left <= 14 and exit_spot(hero)
		if exit then
			hold, hold_exit, hold_left = hold_spot(exit), exit, left
			anchor_pull = left <= 7 and 1.75 or 0.75
		end
	end
	-- optional objective first, unless something is already on top of us
	if not hold and ui.optional:Get() and wants("Survive") and optional_safe(hero) and optional_step(hero) then return true end
	-- On non-timed gauntlet/corridor stages (no Survive / DefeatBoss), keep advancing toward exit/hint while fighting
	-- NEVER pull toward the closed exit during active Big Top Brawl (bonus_player_battle) — fight across the whole arena!
	local is_brawl = (run.encounter == "bonus_player_battle") and not open
		and not run.brawl_done and not side.brawl_done
		and (run.brawl_state ~= nil and run.brawl_state.started == true and not run.brawl_state.done)
	local push_goal = corridor_goal
	if not is_brawl and not push_goal and ui.objectives:Get() and not wants("Survive") and not wants("DefeatBoss") then
		push_goal = (open and run.arrow) or hint_spot(hero) or (not run.timed_stage and exit_spot(hero)) or nil
	end
	local enc_l = (run.encounter or ""):lower()
	-- ringmaster = King of Puppets room; "king" catches combat_king-style slugs for the same boss
	local is_boss_enc = enc_l:find("boss", 1, true) ~= nil or enc_l:find("cogliacci", 1, true) ~= nil
		or enc_l:find("automaton", 1, true) ~= nil or enc_l:find("puppet", 1, true) ~= nil
		or enc_l:find("finale", 1, true) ~= nil or enc_l:find("ringmaster", 1, true) ~= nil
		or enc_l:find("king", 1, true) ~= nil
	local live_boss, live_boss_pos, live_boss_inv = nil, nil, false
	if not open and not run.boss_killed then
		live_boss, live_boss_pos, live_boss_inv = spot.find_any_boss(hero, pos)
	end
	local is_boss_stage = (not open and not run.boss_killed)
		and (wants("DefeatBoss") or run.had_boss_obj or spot.boss ~= nil or live_boss ~= nil or is_boss_enc)
	-- Urgent low-HP healing cube / orb grab on boss stages (even when Loot Boss Coins is off!)
	if is_boss_stage then
		local hp_low = hp_frac(hero)
		if hp_low < 0.46 then
			local hdrop, hinfo = nearest_pickup(hero, 2400, {fast = true, safe_only = true, heal_priority = true, heal_only = true, hp_thresh = 0.62, include_physical = true})
			if hdrop and hinfo then
				local in_spot_ok = (not spot.active) or spot.point_inside(hinfo.pos.x, hinfo.pos.y, 44)
				local hugs = fight.enemies(hero, pos, 280)
				if in_spot_ok and #hugs == 0 then
					if ui.fight:Get() then
						local poke_h = fight.enemies(hero, pos, 1100)
						if #poke_h > 0 then fight_step(hero, poke_h, true, true, {kiting = true, max_cp = 0.16}) end
					end
					if plates.approach_pickup(hero, hdrop, hinfo, 3.2) then return true end
				end
			end
		end
	end
	-- Low on a boss stage with nothing else near: keep out of the boss's reach until healed a bit
	-- (recover_max at most, then back in for a while). The walk back at 36% got the hero one-shot
	-- from 1200 by the Morphling automaton at difficulty 5.
	if is_boss_stage and live_boss_pos and not spot.active then
		local t, D, hpl = now(), TUNE.danger, hp_frac(hero)
		if hpl < D.low_hp + 0.1 and t >= (run.boss_heal_next or 0) and #fight.enemies(hero, pos, 700) == 0 then
			if not run.boss_heal_since then log("low near the boss: keeping away to heal", string.format("%.0f%%", hpl * 100)) end
			run.boss_heal_since = run.boss_heal_since or t
		elseif run.boss_heal_since and (hpl >= D.recover_hp or t - run.boss_heal_since > D.recover_max
			or t < run.boss_heal_since or #fight.enemies(hero, pos, 700) > 0) then
			run.boss_heal_since, run.boss_heal_next = nil, t + 12
		end
		if run.boss_heal_since then
			set_task("retreat")
			local away = pos - live_boss_pos
			local d = away:Length2D()
			if d > 1 and d < 1500 then
				local dest = Vector(pos.x + away.x / d * 400, pos.y + away.y / d * 400, pos.z)
				if GridNav.IsTraversable(dest) then move_to(dest, false) end
			end
			return true
		end
	end
	-- Mid-fight boss coin pickup DISABLED (bug: robbed boss DPS, got the hero killed).
	-- Coins don't despawn — the post-kill sweep above collects them.
	if ui.fight:Get() then
		-- Boss & Brawl arenas are wide spaces: engage up to 3400u directly before dropping to map-wide hunt!
		local raw_units = fight.enemies(hero, pos, (is_boss_stage or is_brawl) and 3400 or 1400)
		local units, has_reach = spot.filter_reachable(pos, raw_units, now())
		if #units > 0 and (has_reach or not is_boss_stage) then
			run.combat_since = run.combat_since or now()
			if push_goal and (push_goal - pos):Length2D() > 280 then
				local p_pull = corridor_goal and 1.15 or 1.45
				if combat_step(hero, units, waypoint(pos, push_goal), p_pull, nil, push_goal) then return true end
			else
				-- On killable boss stages, NEVER drift toward the exit — keep full aggression on the boss!
				-- explicit if: `cond and nil or x` always yields x
				local eff_hold, eff_pull = hold, anchor_pull
				if is_boss_stage and not run.survive_boss then eff_hold, eff_pull = nil, nil end
				if combat_step(hero, units, nil, eff_pull, eff_hold) then return true end
			end
		else
			run.combat_since = nil
		end
	end
	-- Quiet room button/plate pickup: includes penultimate / pre-boss 4-button rooms when no enemies have spawned yet!
	-- NEVER run pre-round start-button fallback after any minigame has already finished or while Big Top Brawl is active!
	local quiet_no_enemies = #fight.enemies(hero, pos, 3200) == 0
	local enc_low = (run.encounter or ""):lower()
	local bonus_done = run.brawl_done or side.brawl_done or side.mbox_done or side.cannon_done or side.globe_done or side.uni_done or side.rope_done
	local may_have_start_pads = (not bonus_done) and (not is_brawl) and (is_boss_stage or wants("StandOnPressurePlate")
		or enc_low:find("^bonus_") ~= nil or enc_low:find("finale", 1, true) ~= nil
		or enc_low:find("stage_3", 1, true) ~= nil or enc_low:find("act2_3", 1, true) ~= nil)
	if (not is_boss_stage or open or quiet_no_enemies) and ui.objectives:Get() and (not wants("Survive") or (hold_left and hold_left <= 4)) then
		local _, rpeers, team_c = plates.ally_info(hero)
		if #rpeers > 0 and (open or (not bonus_done and not is_brawl)) then
			if open then
				local rp_d = (rpeers[1].pos - pos):Length2D()
				if rp_d > 520 then
					set_task("backstage")
					walk_to(rpeers[1].pos, false)
					return true
				end
				if stand_on_plate(hero, rpeers[1].pos, 520) then return true end
			else
				if stand_on_plate(hero) then return true end
				if sready.step(hero, "plate", rpeers[1].pos, {rect_ok = true, quad_ok = true}) then return true end
			end
		elseif quiet_no_enemies and not open and not bonus_done and not is_brawl then
			-- Search for a fresh 2x2 / 4-button cluster ahead (even when all 4 bots are still grouped at the entrance!)
			local team_ahead = team_c and (team_c - pos):Length2D() > 500
			if may_have_start_pads or team_ahead then
				local cl_anchor = team_ahead and team_c or (hint_spot(hero) or run.arrow or pos)
				local cl = plates.find_cluster(hero, cl_anchor, 4200, run.stage_start_pos, 680)
				if #cl >= 3 and (may_have_start_pads or (team_c and (cl[1] - team_c):Length2D() <= 750)) then
					if stand_on_plate(hero) then return true end
					if sready.step(hero, "plate", cl[1], {rect_ok = true, quad_ok = true}) then return true end
				end
			end
			-- Wide 4-corner or 2x2 start button room without ready modifiers yet (e.g. penultimate fight / Brawl)
			if sready.step(hero, "plate", team_c, {strict = true, rect_ok = true, quad_ok = may_have_start_pads}) then return true end
		end
	end
	if ui.objectives:Get() and open and (wants("GetBackstage") or (run.arrow and not wants("Survive") and not wants("DefeatBoss"))) then
		if run.arrow then
			if (run.arrow - pos):Length2D() > 250 then
				set_task("backstage")
				walk_to(run.arrow)
				return true
			end
			return stand_on_plate(hero)
		end
	end
	if ui.objectives:Get() and wants("OpenEliteChest") then
		local chest = nearest_npc(hero, function(name, n)
			return name == "npc_dota_dark_carnival_elite_chest"
				and not NPC.HasModifier(n, "modifier_dark_carnival_teleport_then_delete")
		end)
		if chest then
			set_task("chest")
			local cd = (Entity.GetAbsOrigin(chest) - pos):Length2D()
			local cs = NPC.GetAbility(hero, "ability_dark_carnival_open_chest")
				or NPC.GetAbility(hero, "ability_dark_carnival_channel_chest")
				or NPC.GetAbility(hero, "ability_dark_carnival_channel_outpost")
				or NPC.GetAbility(hero, "ability_capture")
			if cd <= 360 and cs and Ability.IsCastable(cs, NPC.GetMana(hero)) then
				Ability.CastTarget(cs, chest, false, ext.enabled(), true, TAG)
			else
				talk_to(chest)
			end
			return true
		end
	end
	if not hold and ui.optional:Get() and wants("Survive") and optional_step(hero) then return true end
	if sustain(hero) then return true end
	if ui.fight:Get() then
		if not spot.active and not spot.under_fire(hero) then
			local drop, dinfo = nearest_pickup(hero, 950, {safe_only = true, include_physical = true})
			if drop and plates.approach_pickup(hero, drop, dinfo, 3.6) then
				return true
			end
			local crate = nearest_npc(hero, function(name) return name == "npc_dota_crate" or name == "npc_dota_vase" end, 900)
			if crate then
				set_task("pickup")
				if not (run.last_move and run.last_move.attack_target == crate) then
					order(ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET, crate)
					run.last_move = {attack_target = crate, pos = Entity.GetAbsOrigin(crate), until_t = now() + 3}
				end
				return true
			end
		end
		-- nothing close: go after the enemy cheapest to reach and fight (map-wide 16000u on boss stages so
		-- distant bosses are ALWAYS detected instead of dropping into AFK "reposition"!).
		local t_now = now()
		local fresh_stage = (t_now - (run.stage_start_at or 0)) < 7.0
		local hunt_r = is_boss_stage and 16000 or (fresh_stage and 2400 or 9000)
		local raw_far = fight.enemies(hero, pos, hunt_r)
		local far, far_reach = spot.filter_reachable(pos, raw_far, t_now)
		local hp = Entity.GetHealth(hero) / math.max(1, Entity.GetMaxHealth(hero))
		local prev_rm = fresh_stage and run.prev_room_pos or nil
		local cur_exit = fresh_stage and exit_spot(hero) or nil
		local my_exit_d = cur_exit and fight.dist(pos.x, pos.y, cur_exit.x, cur_exit.y) or nil
		local my_prev_d = prev_rm and fight.dist(pos.x, pos.y, prev_rm.x, prev_rm.y) or nil
		local target, target_pack, best = nil, 0, math.huge
		if not spot.active and (far_reach or not is_boss_stage) then
			for _, u in ipairs(far) do
				-- On the first 7s after ui_notification 0, ignore straggler enemies lingering in the previous room behind us
				local du = fight.dist(pos.x, pos.y, u.x, u.y)
				local behind_prev = false
				if fresh_stage and du > 1050 then
					if cur_exit and my_exit_d and fight.dist(u.x, u.y, cur_exit.x, cur_exit.y) > my_exit_d + 950 then
						behind_prev = true
					elseif prev_rm and my_prev_d and fight.dist(u.x, u.y, prev_rm.x, prev_rm.y) + 600 < my_prev_d then
						behind_prev = true
					end
				end
				-- holding the exit: keep hunting widely early; tighten smoothly as the door is about to open
				if not behind_prev and (not hold or fight.dist(hold.x, hold.y, u.x, u.y) <= (hunt_reach or 1800)) then
					local pack = 0
					if not is_boss_stage then
						local ux, uy = u.x, u.y
						for _, o in ipairs(far) do
							local odx, ody = ux - o.x, uy - o.y
							if odx * odx + ody * ody < 490000 then pack = pack + o.weight end
						end
					end
					local score = du + 500 * pack - ((is_boss_stage and u.big) and 550 or 0)
					if score < best then target, target_pack, best = u, pack, score end
				end
			end
		end
		if target then
			local tvec = Vector(target.x, target.y, pos.z)
			if stalled(pos, tvec, 2.8) then
				spot.mark_bad_target(target.npc, t_now, 9)
				log("unreachable hunt target skipped", target.name or "?")
			else
				-- a plain walk: the fight loop picks the target and the spacing once they're in sight
				local label = (is_boss_stage and target.big) and "approach" or (target_pack > engage_limit(hero, hp) and "pull" or "hunt")
				set_task(label)
				walk_to(tvec)
				return true
			end
		end
		-- Boss arena with no immediately targetable enemy:
		--  1) If a live boss exists anywhere on the map (even far away or temporarily invulnerable),
		--     advance smoothly toward it so we engage the instant it is in range/vulnerable!
		--  2) If the boss hasn't spawned yet after entering the room, walk straight to the TRUE arena center
		--     (`spot.arena_center`) to trigger boss spawn immediately instead of standing AFK at the door!
		if is_boss_stage and not spot.active then
			if live_boss_pos then
				local db = (live_boss_pos - pos):Length2D()
				local stand_off = live_boss_inv and 420 or math.max(180, (NPC.GetAttackRange(hero) or 150) - 40)
				if db > stand_off + 70 then
					local dest_b = spot.snap_walkable(live_boss_pos, 320) or live_boss_pos
					set_task("approach")
					walk_to(dest_b)
					return true
				end
			end
			local mid = spot.arena_center(hero, pos)
			if mid and (mid - pos):Length2D() > 240 then
				set_task("approach")
				-- re-issue at most every 1.3s: NPC.IsRunning flickers and other systems overwrite last_move,
				-- which used to leave the hero silently standing at the door. (user report: AFK at boss entrance)
				if (now() or 0) >= (run.boss_walk_next or 0) then
					run.boss_walk_next = now() + 1.3
					walk_to(mid)
				end
				return true
			end
			-- Boss door is open but nothing targetable yet and arena_center found nothing:
			-- DO NOT stand AFK at the entrance — push INTO the room along the most open direction
			-- away from where we came from. Entering the arena is what actually triggers the spawn.
			local base_p = run.airlock_entry or run.prev_room_pos or run.stage_start_pos
			local base_a = nil
			if base_p then
				local ax, ay = pos.x - base_p.x, pos.y - base_p.y
				local al = math.sqrt(ax * ax + ay * ay)
				if al > 1 then base_a = math.atan(ay / al, ax / al) end
			end
			local angles = base_a
				and {base_a, base_a + 0.55, base_a - 0.55, base_a + 1.1, base_a - 1.1, base_a + 1.65, base_a - 1.65, base_a + 2.2, base_a - 2.2}
				or {0, 0.7, -0.7, 1.4, -1.4, 2.1, -2.1, 3.0, -3.0}
			for _, a in ipairs(angles) do
				local step_pt = Vector(pos.x + math.cos(a) * 750, pos.y + math.sin(a) * 750, pos.z)
				if GridNav.IsTraversable(step_pt) then
					set_task("approach")
					walk_to(step_pt)
					return true
				end
			end
			set_task("reposition")
			return true
		end
		if spot.active then
			-- The safe circle is out there: order the walk INTO it, never just flip the task and stand.
			-- (user report: stood AFK while the circle was on the ground)
			if spot.best and not spot.point_inside(pos.x, pos.y, 40) then
				local dest = spot.safe_point_in(spot.best, spot.best.x, spot.best.y, pos.z, now())
				if dest and (dest - pos):Length2D() > 60 then
					set_task("spotlight_in")
					walk_to(dest)
					return true
				end
			end
			set_task("spotlight_in")
			return true
		end
		if hold then
			local min_roam_t = 10
			-- Boss stages keep the door shut until the boss spawns; walking to the room center
			-- accelerates the spawn (user report) — never stand AFK at the gate on a boss stage.
			if (is_boss_enc or wants("DefeatBoss")) and #fight.enemies(hero, pos, 3400) == 0 then
				local bmid2 = spot.arena_center(hero, pos)
				if bmid2 and (bmid2 - pos):Length2D() > 300 then
					set_task("approach")
					walk_to(bmid2)
					return true
				end
			end
			-- Don't stand AFK at the closed door when healthy and plenty of time remains:
			-- do optional objectives, grab pickups/crates, or go help teammates fighting in the arena!
			if ui.optional:Get() and carrying_crystal(hero) and optional_safe(hero) and optional_step(hero) then
				return true
			end
			if hp >= 0.48 and hold_left and hold_left > min_roam_t then
				if hold_left > min_roam_t + 3 and ui.optional:Get() and optional_safe(hero) and optional_step(hero) then
					return true
				end
				if not spot.active then
					local far_drop, fdinfo = nearest_pickup(hero, 2000, {safe_only = true, include_physical = true})
					if far_drop and fdinfo and (fdinfo.pos - hold):Length2D() <= (hunt_reach or 2200) then
						if plates.approach_pickup(hero, far_drop, fdinfo, 4.0) then return true end
					end
					local far_crate = nearest_npc(hero, function(name) return name == "npc_dota_crate" or name == "npc_dota_vase" end, 1800)
					if far_crate and (Entity.GetAbsOrigin(far_crate) - hold):Length2D() <= (hunt_reach or 2200) then
						set_task("pickup")
						if not (run.last_move and run.last_move.attack_target == far_crate) then
							order(ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET, far_crate)
							run.last_move = {attack_target = far_crate, pos = Entity.GetAbsOrigin(far_crate), until_t = now() + 3}
						end
						return true
					end
					-- If no mobs came to the exit yet, roam toward the active teammate cluster (that's where waves spawn!)
					if hold_left > min_roam_t + 3 then
						local peers, _, team_c = plates.ally_info(hero)
						local roam = team_c or (peers[1] and peers[1].pos)
						local mspd = math.max(220, NPC.GetMoveSpeed(hero) or 320)
						local max_back = (hold_left - 9) * mspd * 0.62
						if roam and (roam - pos):Length2D() > 520 and (roam - hold):Length2D() <= max_back then
							set_task("hunt")
							walk_to(roam)
							return true
						end
					end
				end
			end
			local wait_pt = (hold_left and hold_left <= 6 and hold_exit) and hold_exit or hold
			local tol = (hold_left and hold_left <= 8) and 130 or 200
			set_task("hold")
			if (hp >= 0.45 or (hold_left and hold_left <= 12)) and (wait_pt - pos):Length2D() > tol then
				walk_to(wait_pt)
			end
			return true
		end
		-- Corridor / gauntlet / post-boss fallback: when no visible mobs remain, walk ahead to exit / spawn next wave
		-- (NEVER walk to the closed exit during active Big Top Brawl PvP!)
		-- If the gate is open but the exit indicator is fogged/missing, follow ready allies (they walk it).
		local ally_lead = nil
		if open then
			local _, rpeers_g = plates.ally_info(hero)
			ally_lead = rpeers_g and rpeers_g[1] and rpeers_g[1].pos or nil
		end
		local nav_goal = (open and (run.arrow or exit_spot(hero, true) or ally_lead))
			or ((not is_brawl) and ui.objectives:Get() and (open or not wants("DefeatBoss")) and (exit_spot(hero, true) or hint_spot(hero)))
			or (open and ally_lead)
			or ((not is_brawl) and hint_spot(hero))
			or nil
		if is_brawl and not nav_goal then
			local bmid = sready.find_room_origin(hero, "brawl") or spot.arena_center(hero, pos)
			if bmid and (bmid - pos):Length2D() > 260 then
				set_task("sideshow", "brawl roam")
				walk_to(bmid)
				return true
			end
		end
		if nav_goal and (nav_goal - pos):Length2D() > 260 then
			set_task("to_exit")
			walk_to(nav_goal, true)
			return true
		end
		-- Pre-round start button / plate fallback when room is quiet, exit is STILL closed, and a button/quad/ready peer is visible
		if ui.sideshows:Get() and not open and not is_brawl and not bonus_done
			and sready.step(hero, "start", nil, {strict = true, rect_ok = true, quad_ok = true}) then
			return true
		end
		-- If a boss/penultimate room hasn't started yet (0 enemies, gate closed) and buttons are still ahead in fog,
		-- step forward toward the arena center / hint instead of idling at the entrance!
		if not open and not is_brawl and #fight.enemies(hero, pos, 3200) == 0 and (wants("DefeatBoss") or wants("StandOnPressurePlate") or is_boss_enc) then
			local amid = hint_spot(hero) or spot.arena_center(hero, pos)
			if amid and (amid - pos):Length2D() > 280 then
				set_task("plate_go")
				walk_to(amid, false)
				return true
			end
		end
	end
	set_task("idle")
	return false
end

-- Dead with a life left, the mode lets us pick where to come back (dark_carnival_respawn).
-- Always prefers teleporting close to the stage EXIT (open door, exit hold, direction hint, or the
-- forward-most living ally), stepping back progressively if the server rejects a spot near a closed gate.
local REVIVE_RINGS = {0, 260, 560, 950, 1450, 2100, 2900, 3600}
local function revive_goal(hero)
	if run.arrow then return run.arrow, true end
	local exit = exit_spot(hero)
	if exit then
		if backstage_open() then return exit, true end
		return (run.hold and run.hold.pos) or hold_spot(exit) or exit, false
	end
	if run.hold and run.hold.pos then return run.hold.pos, false end
	local hint = hint_spot(hero)
	if hint then return hint, false end
	if spot.active and spot.best then return spot.best, false end
	return nil, false
end

local function revive_spot(hero, center, rings, goal, goal_w, units)
	units = units or fight.enemies(hero, center, 4500)
	local best, best_c
	local z = center.z or Entity.GetAbsOrigin(hero).z
	for _, r in ipairs(rings) do
		for _, a in ipairs(r == 0 and {0} or RING) do
			local x, y = center.x + math.cos(a) * r, center.y + math.sin(a) * r
			if GridNav.IsTraversable(Vector(x, y, z)) and not shared.blocked_at(x, y) then
				local c = closed_cost(x, y, z)
				if shared.danger_at then c = c + (shared.danger_at(x, y) or 0) * 5 end
				for _, u in ipairs(units) do
					local d = fight.dist(x, y, u.x, u.y)
					if d < 950 then c = c + (u.weight or 1) * (950 - d) / 340 end
				end
				if goal then c = c + fight.dist(x, y, goal.x, goal.y) / (goal_w or 120) end
				if not best_c or c < best_c then best, best_c = Vector(x, y, z), c end
			end
		end
	end
	return best, best_c
end

local function pick_revive(hero)
	local ab = NPC.GetAbility(hero, "dark_carnival_respawn")
	if not ab or Ability.IsHidden(ab) or Ability.GetCooldown(ab) > 0 then return end
	local t = now()
	-- If "done" came from a teammate's revive event and we're STILL dead after 4.5s with ability ready, retry!
	if run.revive_cast == "done" then
		if t - (run.revive_done_at or run.revive_at or t) < 4.5 then return end
		run.revive_cast = nil
		run.revive_step = 0
		log("revive: still dead after 4.5s, retrying toward exit")
	end
	-- Give each candidate 1.75s for the server to accept before stepping back one tier
	if run.revive_cast and t - (run.revive_at or t) < 1.75 then return end

	local fell = Entity.GetAbsOrigin(hero)
	local goal, gate_open = revive_goal(hero)
	local step = (run.revive_step or 0) + 1
	if step > 6 then step = 1 end
	run.revive_step = step

	-- Build ordered cascade anchored as close to the EXIT as the server accepts
	local team = Entity.GetTeamNum(hero)
	local fwd_ally, fwd_score = nil, math.huge
	for _, u in ipairs(__world.npcs()) do
		if u ~= hero and Entity.IsAlive(u) and Entity.GetTeamNum(u) == team and NPC.IsHero(u) and not NPC.IsIllusion(u) then
			local up = Entity.GetAbsOrigin(u)
			local sc = goal and (up - goal):Length2D() or -(up - fell):Length2D()
			if sc < fwd_score then fwd_ally, fwd_score = up, sc end
		end
	end

	local best, best_c, tag_name
	local function try_step(s)
		if s == 1 and goal then
			-- Tier 1: right in front of the exit gate (slightly inset toward hero if gate is still closed)
			local anchor = goal
			if not gate_open and (goal - fell):Length2D() > 350 then
				local d = (fell - goal):Length2D()
				anchor = Vector(goal.x + (fell.x - goal.x) / d * 240, goal.y + (fell.y - goal.y) / d * 240, goal.z)
			end
			local rings = gate_open and {0, 140, 280, 460, 680, 950} or {160, 340, 560, 820, 1150}
			local b, bc = revive_spot(hero, anchor, rings, goal, gate_open and 65 or 95)
			return b, bc, "exit"
		elseif s == 2 and goal and (goal - fell):Length2D() > 900 then
			-- Tier 2: inset 1100u ahead of the exit toward us (safe if exit arch itself is restricted)
			local d = (fell - goal):Length2D()
			local inset = math.min(1150, d * 0.35)
			local mid = Vector(goal.x + (fell.x - goal.x) / d * inset, goal.y + (fell.y - goal.y) / d * inset, goal.z)
			local b, bc = revive_spot(hero, mid, {0, 240, 520, 850, 1250}, goal, 95)
			return b, bc, "exit_near"
		elseif s == 3 and fwd_ally then
			-- Tier 3: beside the living teammate closest to the exit
			local b, bc = revive_spot(hero, fwd_ally, {180, 380, 650, 980}, goal or fwd_ally, 110)
			return b, bc, "ally_fwd"
		elseif s == 4 and goal and (goal - fell):Length2D() > 1200 then
			-- Tier 4: halfway from death spot to exit
			local half = Vector((fell.x + goal.x) * 0.5, (fell.y + goal.y) * 0.5, fell.z)
			local b, bc = revive_spot(hero, half, {0, 280, 600, 1000, 1450}, goal, 105)
			return b, bc, "half_exit"
		elseif s == 5 then
			-- Tier 5: wide rings from where we fell, heavily pulled toward the exit
			local b, bc = revive_spot(hero, fell, REVIVE_RINGS, goal, 100)
			return b, bc, "far_to_exit"
		else
			-- Tier 6: close fallback near body (always accepted when map forbids far revive)
			local b, bc = revive_spot(hero, fell, {0, 220, 460, 760}, goal, 140)
			return b, bc, "near"
		end
	end

	for off = 0, 5 do
		local s = ((step - 1 + off) % 6) + 1
		best, best_c, tag_name = try_step(s)
		if best then
			run.revive_step = s
			break
		end
	end
	if not best then return end
	order(ORDER.DOTA_UNIT_ORDER_CAST_POSITION, nil, best, ab)
	run.revive_cast, run.revive_at = tag_name, t
	local dex = goal and string.format(", %.0f from exit", (best - goal):Length2D()) or ""
	log("revive spot", string.format("[%s] %.0f,%.0f (%.0f from body%s, cost %.1f)",
		tag_name, best.x, best.y, (best - fell):Length2D(), dex, best_c))
end

local function think(hero)
	if not Entity.IsAlive(hero) then
		set_task("dead")
		run.was_dead = true
		if ui.fight:Get() or ui.objectives:Get() then pick_revive(hero) end
		return
	end
	if run.was_dead then
		run.was_dead, run.revived, run.revive_cast, run.revive_step, run.revive_done_at = false, now(), nil, 0, nil
	end
	if ui.level:Get() and level_up(hero) then return end
	-- Arc Warden's double fights next to us
	if ui.fight:Get() and not run.in_airlock then pcall(fight.double_step, hero, TAG, ext.enabled()) end
	if fight.busy(hero) then return end
	if ui.fight:Get() and fight.recall_chakram(hero, TAG, ext.enabled()) then
		log("recall chakram")
		return
	end
	if handle_dialog(hero) then return end
	if run.in_airlock then
		run.safe, run.hold = nil, nil
		if hero_key(hero):lower():find("largo", 1, true) ~= nil and fight.largo_idle then
			fight.largo_idle(hero, TAG, ext.enabled())
		end
		if not airlock_step(hero) then set_task("idle") end
	else
		-- NOTE: no "safe circle" mini-dodger override here anymore — it fought Umbrella's real dodger
		-- on Cogliacci sawblade waves (mod confirms sawblades work fine with Dodger only).
		if spot.escape(hero) then return end
		stage_step(hero)
	end
end

local function combo_held()
	local bind = PAGES.find(PAGES.fight, "Combo", "Combo Key")
	local enabled = PAGES.find(PAGES.fight, "Combo", "Enable")
	return bind ~= nil and enabled ~= nil and enabled:Get() and bind:IsDown()
end

-- Called both in-game AND on the main menu (unlike OnUpdate which only runs inside a match!)
function selfplay.OnUpdateEx()
	ext.tick_session()
	-- Out of the match for a while (main menu, the fast leave after the game): close its log here.
	-- OnGameEnd doesn't come when the game is left from the result screen, and the next match then
	-- went into the same, never-sent file. The grace keeps a quick reconnect in one log.
	if RUNLOG.active() and not in_mode() then
		run.left_at = run.left_at or os.clock()
		if os.clock() - run.left_at > 20 then
			pcall(gate.stage_turn)
			RUNLOG.finish({reason = "left", round = shared.round_num})
			run.left_at, run.stage_stats, run.was_alive, run.box_at, run.probe_due, run.probe_sig = nil, nil, nil, nil, nil, nil
		end
	else
		run.left_at = nil
	end
	-- uploads also run on the main menu, where OnUpdate doesn't
	RUNLOG.tick()
end

local function selfplay_on_update_body()
	if not ui.enable:Get() then
		run.on, run.armed = false, false
		ext.leave_countdown_at = nil
		set_task("off")
		return
	end
	-- switching it on starts it; the key pauses and resumes
	if not run.armed then run.on, run.armed = true, true end
	if ui.key:IsPressed() then
		run.on = not run.on
		if not run.on and (ext.leave_countdown_at or ext.sess_safe) then
			ext.leave_countdown_at = nil
			ext.sess_safe = false
			ext.sess_want_leave = false
			Log.Write("[SelfPlay] Авто-выход отменён пользователем (пауза).")
		end
	end
	if not run.on or not in_mode() then
		set_task("off")
		return
	end
	local hero = Heroes.GetLocal()
	if not hero then return end
	local t = now()
	-- run log: open the match file once, snapshot the black box, catch the moment we die.
	-- A different match id or the game clock going back means a new match: close the old log first.
	local ok_m, match_id = pcall(GameRules.GetMatchID)
	match_id = ok_m and match_id ~= 0 and match_id or nil
	if RUNLOG.active() and ((match_id and run.log_match and match_id ~= run.log_match) or t < (run.log_t or 0) - 30) then
		RUNLOG.finish({reason = "next match", round = shared.round_num})
		run.stage_stats = nil
	end
	run.log_t = t
	if ui.runlog:Get() and not RUNLOG.active() then
		run.log_match = match_id
		run.team = Entity.GetTeamNum(hero)
		local settings = {}
		for k, w in pairs(ui) do
			local ok, v = pcall(function() return w:Get() end)
			if ok and (type(v) == "boolean" or type(v) == "number") then settings[k] = v end
		end
		local ok_l, lobby = pcall(GameRules.GetLobbyObjectJson)
		RUNLOG.begin({hero = NPC.GetUnitName(hero), version = DC_VERSION, profile = ui.profile:Get(),
			difficulty = STATS.read_difficulty and STATS.read_difficulty() or nil, settings = settings,
			difficulty_raw = ok_l and type(lobby) == "string" and tonumber(lobby:match('"custom_difficulty"%s*:%s*(%d+)')) or nil})
		gate.stage_turn()
	end
	local alive = Entity.IsAlive(hero)
	if RUNLOG.active() then
		if alive and t >= (run.box_at or 0) then
			run.box_at = t + 0.5
			local hp_now = hp_frac(hero)
			local p = Entity.GetAbsOrigin(hero)
			RUNLOG.snapshot({hp = math.floor(hp_now * 100 + 0.5) / 100, mp = math.floor(plates.mana_frac(hero) * 100 + 0.5) / 100,
				task = run.task, det = run.detail, x = math.floor(p.x), y = math.floor(p.y),
				near = #fight.enemies(hero, p, 700), enc = run.encounter})
		end
		if run.was_alive and not alive then
			if run.stage_stats then run.stage_stats.deaths = run.stage_stats.deaths + 1 end
			RUNLOG.death({enc = run.encounter, round = shared.round_num, task = run.task})
			pcall(gate.probe, "death")
		end
	end
	run.was_alive = alive
	-- Frame-accurate rhythm beat strummer for Largo (runs before 0.1s think throttle so beats hit within ±16ms!)
	if Entity.IsAlive(hero) and not combo_held() and hero_key(hero):lower():find("largo", 1, true) ~= nil and fight.largo_beat_tick then
		fight.largo_beat_tick(hero, TAG, ext.enabled())
	end
	if t < run.next_think then return end
	run.next_think = t + 0.1
	if combo_held() then
		set_task("paused")
		return
	end
	if ext.check_auto_leave(hero, t) then return end
	local p0 = os.clock()
	read_hud()
	pcall(gate.read_summary)
	fight.verify_casts()
	if run.probe_due and (t >= run.probe_due.at or run.probe_due.at - t > 60) then
		local why = run.probe_due.why
		run.probe_due = nil
		pcall(gate.probe, why)
	end
	local p1 = os.clock()
	survey_optional(hero)
	local p2 = os.clock()
	if Entity.IsAlive(hero) then spot.scan(hero, t) else spot.active, spot.aim, spot.best = false, nil, nil end
	if ext.enabled() then ext.tick(hero, t) end
	local p3 = os.clock()
	if ui.debug:Get() and t >= (run.next_beat or 0) and Entity.IsAlive(hero) then
		run.next_beat = t + 1
		local hp = Entity.GetHealth(hero) / math.max(1, Entity.GetMaxHealth(hero))
		local near = fight.enemies(hero, Entity.GetAbsOrigin(hero), 650)
		local exit = exit_spot(hero)
		log("beat", string.format("hp %.0f%% (%d) crowd %.1f limit %.1f lvl %d left %s exit %s", hp * 100, math.floor(Entity.GetHealth(hero) or 0),
			crowd_weight(hero, near, 650), engage_limit(hero, hp), math.floor(NPC.GetCurrentLevel(hero) or 0), tostring(phase_left()),
			exit and string.format("%.0f at %.0f,%.0f me %.0f,%.0f", (exit - Entity.GetAbsOrigin(hero)):Length2D(), exit.x, exit.y,
				Entity.GetAbsOrigin(hero).x, Entity.GetAbsOrigin(hero).y) or "-"))
		log("combat", string.format("think %.1fms swings %d xp %.0f ", run.think_ms or 0, run.attacks or 0, Hero.GetCurrentXP(hero)) .. (run.dbg or ""))
		run.think_ms, run.dbg, run.attacks = 0, nil, 0
		if run.hurt then
			local rows = {}
			for k, v in pairs(run.hurt) do rows[#rows + 1] = {k, v} end
			table.sort(rows, function(a, b) return a[2] > b[2] end)
			local parts = {}
			for i = 1, math.min(4, #rows) do parts[i] = string.format("%s %.0f", rows[i][1], rows[i][2]) end
			log("hurt", table.concat(parts, ", "))
			run.hurt = nil
		end
	end
	local seen = {}
	for kind, done in pairs(run.objectives) do seen[#seen + 1] = kind .. (done and "+" or "-") end
	table.sort(seen)
	local key = table.concat(seen, " ") .. (run.in_airlock and " [airlock]" or "")
	if key ~= run.last_objectives then
		run.last_objectives = key
		log("objectives", key)
	end
	if t < run.next_order then return end
	-- the Dodger is stepping out of something: our orders would walk it back in.
	-- Exception: if Puppet King's spotlight is far away and Umbrella is NOT moving us toward it,
	-- our mini-dodger steps in so the hero doesn't get stranded in the dark.
	if (shared.dodge_until or 0) > t + 2.5 then shared.dodge_until = t + 2.5 end
	-- Never pause for Umbrella Dodger while backstage between waves or inside a shop/NPC dialog
	if t < (shared.dodge_until or 0) and ext.reason ~= "manual" and ext.safe_no_dodge(t) then
		ext.clear_dodge()
	end
	if t < (shared.dodge_until or 0) then
		-- Anti-freeze guard inside dodge_ext: if Umbrella holds us stationary (>4.0s without moving >45u), break yield
		local broke_stuck = false
		if Entity.IsAlive(hero) and ext.reason ~= "manual" and not hero_restricted(hero) then
			local hpos = Entity.GetAbsOrigin(hero)
			if not ext.stuck_pos or (hpos - ext.stuck_pos):Length2D() > 45 then
				ext.stuck_pos = hpos
				ext.stuck_since = t
			elseif t - (ext.stuck_since or t) >= 4.0 then
				Log.Write("[SelfPlay] Сброс зависшей уступки доджеру Umbrella (герой стоял >4с).")
				ext.clear_dodge()
				ext.ignore_until = t + 2.0
				broke_stuck = true
			end
		else
			ext.stuck_pos = nil
		end
		if not broke_stuck then
			-- Right on the doorstep of the OPEN exit gate: slip inside instead of dodging sideways forever
			local rush_door = false
			if Entity.IsAlive(hero) and not run.in_airlock and ext.reason ~= "manual"
				and ui.objectives:Get() and backstage_open() and run.backstage_since then
				local door = run.arrow or exit_spot(hero)
				if door then
					local hpos = Entity.GetAbsOrigin(hero)
					local d_door = (door - hpos):Length2D()
					local dang = shared.danger_at and (shared.danger_at(hpos.x, hpos.y) or 0) or 0
					if d_door <= 440 and hp_frac(hero) > 0.34 and dang <= 1.2 then
						rush_door = true
					end
				end
			end
			-- Cogliacci's spotlight: the dark outside the ring is what kills, and the Dodger doesn't know
			-- it is there. Out of the ring, or steered out of it, we walk in ourselves; a dodge that
			-- leaves the ring is cut short at its edge.
			if not rush_door and ext.reason ~= "manual" and Entity.IsAlive(hero) and spot.active and spot.best
				and ui.spotlight:Get() and not NPC.IsStunned(hero) then
				local hpos, tp = Entity.GetAbsOrigin(hero), ext.target_pos
				local out_now = not spot.point_inside(hpos.x, hpos.y, 40)
				if out_now or (tp and not spot.point_inside(tp.x, tp.y, 20)) then
					local aim = out_now and hpos or tp
					local dest = spot.safe_point_in(spot.best, aim.x, aim.y, hpos.z, t)
					if dest and (dest - hpos):Length2D() > 40 then
						ext.clear_dodge()
						ext.ignore_until = t + 0.6
						set_task("spotlight_in")
						order(ORDER.DOTA_UNIT_ORDER_MOVE_TO_POSITION, nil, dest, nil, true)
						run.last_move = {pos = dest, attack = false, until_t = t + 0.5}
						log("the Dodger takes us out of the spotlight: back in")
						if t - (run.override_logged or -9) > 2 then
							run.override_logged = t
							RUNLOG.event("dodger_override", {enc = run.encounter, hp = hp_frac(hero), why = "spotlight"})
						end
						return
					end
				end
			end
			-- the Dodger doesn't know the carnival's zones: standing in one with it steering us to ground
			-- that is still inside (Cogliacci's wheel at difficulty 5), we step out ourselves
			if not rush_door and ext.reason ~= "manual" and Entity.IsAlive(hero) then
				local hpos, tp = Entity.GetAbsOrigin(hero), ext.target_pos
				if threat.hazard_at(hpos.x, hpos.y) > 0 and (not tp or threat.hazard_at(tp.x, tp.y) > 0)
					and spot.escape(hero) then
					ext.clear_dodge()
					ext.ignore_until = t + 0.6
					log("hazard the Dodger keeps us in: stepping out")
					if t - (run.override_logged or -9) > 2 then
						run.override_logged = t
						RUNLOG.event("dodger_override", {enc = run.encounter, hp = hp_frac(hero)})
					end
					return
				end
			end
			if not rush_door then
				local dtask = ext.enabled() and (ext.reason == "manual" and "dodge_manual" or "dodge_ext") or "dodge"
				if run.task ~= dtask then log("yield to dodger", dtask) end
				run.last_move = nil
				set_task(dtask)
				-- instant spells/items + quick caster spells when not standing inside danger
				if ui.fight:Get() and t >= (run.next_dodge_cast or 0) then
					run.next_dodge_cast = t + 0.22
					dodge_cast(hero)
				end
				return
			end
		end
	else
		ext.stuck_pos = nil
	end
	local c0 = os.clock()
	if t >= (run.next_ground or 0) then
		run.next_ground = t + 0.3
		mark_ground(hero)
	end
	think(hero)
	local p5 = os.clock()
	-- Keep auto-leave countdown visible in the status bar while still ticking safely
	if ext.leave_countdown_at then
		set_task("leaving", math.max(1, math.ceil(ext.leave_countdown_at - t)))
	end
	-- Anti-freeze watchdog: if alive and unexpectedly idle/stationary for >6.5s outside valid waits
	-- (standing ready on a plate, shopping, mystery box, stunned, spotlight safe zone, holding exit),
	-- flush stuck caches and nudge toward the active room/teammate so Self-Play never silently stalls.
	if Entity.IsAlive(hero) and not hero_restricted(hero) and not run.dialog
		and not sready.has_ready_mod(hero)
		and not NPC.HasModifier(hero, "modifier_dark_carnival_mystery_box_in_box")
		and not __hero_channel_like(hero)
		and not (run.task == "sideshow" and (run.detail == "mystery shuffle" or run.detail == "mystery opening" or run.detail == "mystery done"))
		and run.task ~= "hold" and run.task ~= "spotlight_in" and run.task ~= "dodge_manual" then
		local hpos = Entity.GetAbsOrigin(hero)
		local moving = NPC.IsRunning(hero) or fight.busy(hero)
			or ((run.task == "fight" or run.task == "optional") and ((run.attacks or 0) > 0 or NPC.IsAttacking(hero)))
		local wd = run.wd
		if moving or not wd or (hpos - wd.pos):Length2D() > 55 then
			run.wd = {pos = hpos, since = t, nudged = 0}
		elseif t - wd.since > 6.5 and t - (wd.last_reset or 0) > 6.0 then
			wd.last_reset = t
			wd.nudged = (wd.nudged or 0) + 1
			ext.clear_dodge()
			run.last_move, run.path, run.mv, run.progress = nil, nil, nil, nil
			run.plate_spot, run.plate_arrived = nil, nil
			run.plate_direct_until = t + 4.5
			run.walk_direct = nil
			run.explore_pt, run.explore_next, run.explore_steps, run.plate_settled, run.plate_recheck, run.plate_ready_cnt = nil, nil, 0, nil, nil, 0
			sready.cur, sready.arrived = nil, nil
			run.next_order = 0
			if ui.debug:Get() or wd.nudged == 1 then
				-- the transitions that led here say more than the task we got stuck in
				local trail = {}
				local tl = run.task_log or {}
				for i = math.max(1, #tl - 4), #tl do
					trail[#trail + 1] = string.format("%s>%s(%.1fs)", tostring(tl[i].from), tostring(tl[i].to), tl[i].held)
				end
				RUNLOG.event("stuck", {task = run.task, s = task_age(), det = run.detail, enc = run.encounter, trail = trail})
				Log.Write(string.format("[SelfPlay] Watchdog: сброс застревания (task=%s %.1fs, detail=%s, airlock=%s, enc=%s) путь: %s",
					tostring(run.task), task_age(), tostring(run.detail), tostring(run.in_airlock), tostring(run.encounter),
					table.concat(trail, " ")))
			end
			-- If truly idle with no action taken, walk toward the nearest living teammate (>320u away)
			if run.task == "idle" or ((run.task == "plate" or run.task == "plate_go") and wd.nudged >= 2) then
				local _, rpeers, team_c = plates.ally_info(hero)
				local dest = (rpeers[1] and rpeers[1].pos) or team_c or run.arrow
				if dest and (dest - hpos):Length2D() > 260 then
					move_to(dest, false)
				end
			end
		end
	else
		run.wd = nil
	end
	-- once a minute: how well each motion model predicted enemies (debug log), and drop dead records
	if t >= (run.threat_report_at or 0) or run.threat_report_at - t > 60 then
		run.threat_report_at = t + 60
		threat.forget_stale()
		log(threat.report())
		RUNLOG.event("prediction", threat.report_data())
	end
	local spent = (os.clock() - c0) * 1000
	if spent > (run.think_ms or 0) then run.think_ms = spent end
	if run.stage_stats and spent > run.stage_stats.think then run.stage_stats.think = spent end
	-- the slowest of each part of the tick this stage, to find where a hitch comes from
	if run.stage_stats then
		local st = run.stage_stats
		local pr, p6 = st.prof, os.clock()
		for k, v in pairs({hud = p1 - p0, survey = p2 - p1, scan = p3 - p2, between = c0 - p3, think = p5 - c0,
			after = p6 - p5, total = p6 - p0}) do
			if v * 1000 > (pr[k] or 0) then pr[k] = v * 1000 end
		end
		-- which task a slow think was doing
		local tk = tostring(run.task)
		if (p5 - c0) * 1000 > (st.slow[tk] or 0) then st.slow[tk] = (p5 - c0) * 1000 end
		gate.seen_encounter()
	end
end

-- a short joke in the match chat on each new room, at most once a minute; the whole list goes by before one repeats
function selfplay.tell_joke(t)
	if not ui.jokes:Get() or not run.encounter or run.encounter == "" then return end
	if run.joke_at and t < run.joke_at then run.joke_at = nil end -- a new match: its clock starts over
	if run.encounter == run.joke_enc or t - (run.joke_at or -math.huge) < 60 then return end
	run.joke_enc, run.joke_at = run.encounter, t
	local list = S.jokes
	if not run.joke_deck or #run.joke_deck == 0 then
		run.joke_deck = {}
		for i = 1, #list do table.insert(run.joke_deck, math.random(#run.joke_deck + 1), i) end
	end
	local line = list[table.remove(run.joke_deck)]:gsub("[\";]", "")
	pcall(Engine.ExecuteCommand, 'say "' .. line .. '"')
end

function selfplay.OnUpdate()
	pcall(selfplay.tell_joke, GameRules.GetGameTime())
	local profile = ui.profile:Get()
	if profile ~= run.profile then apply_profile(profile) end
	RUNLOG.tick()
	local ok, err = pcall(selfplay_on_update_body)
	-- whatever the tick ended on is the state (the body has many early returns)
	task_commit()
	if not ok then
		-- every failure cuts the tick short, so keep reporting it: once, then a count every 10s
		local key = tostring(err)
		run.err_seen = run.err_seen or {}
		local e = run.err_seen[key]
		if not e then
			e = {n = 0, at = -math.huge}
			run.err_seen[key] = e
		end
		e.n = e.n + 1
		local t = os.clock()
		if t - e.at >= 10 then
			Log.Write(string.format("[SelfPlay] OnUpdate error (x%d): %s", e.n, key))
			RUNLOG.event("error", {msg = key, n = e.n})
			e.at, e.n = t, 0
		end
	end
end

function selfplay.OnPrepareUnitOrders(data)
	ext.on_order("prep", data)
	return true
end

function selfplay.OnUnitOrderAdded(data)
	ext.on_order("added", data)
end

function selfplay.OnParticleCreate(data)
	if not (ui.enable:Get() and in_mode()) then return end
	if fight.largo_on_particle then fight.largo_on_particle(data) end
	if ui.sideshows:Get() or ui.objectives:Get() then
		side.on_particle_create(data)
	end
	if run.on and ui.spotlight and ui.spotlight:Get() then
		spot.on_particle_create(data)
	end
end

function selfplay.OnParticleUpdate(data)
	if not (ui.enable:Get() and in_mode()) then return end
	if next(side.hazards) or next(side.rewards) or next(side.pads) then
		side.on_particle_update(data)
	end
	if ui.spotlight and ui.spotlight:Get() and next(spot.particles) then
		spot.on_particle_update(data)
	end
end

selfplay.OnParticleUpdateFallback = selfplay.OnParticleUpdate

function selfplay.OnParticleUpdateEntity(data)
	if not (ui.enable:Get() and in_mode()) then return end
	if next(side.rewards) or next(side.hazards) then
		side.on_particle_update_ent(data)
	end
end

function selfplay.OnEntityDestroy(entity)
	if next(side.rewards) or next(side.hazards) then
		side.on_entity_destroy(entity)
	end
end

function selfplay.OnParticleDestroy(data)
	side.on_particle_destroy(data)
	spot.on_particle_destroy(data)
end

function selfplay.OnDraw()
	local hero = in_mode() and Heroes.GetLocal() or nil
	ext.update_camera(hero)
	if not ui.enable:Get() or not in_mode() then return end
	-- Spotlight debug rings intentionally NOT drawn: the cyan safe-ring circle was added by us as a додж aid
	-- and the user asked to remove it. Umbrella dodgers the saws on their own.
	--[[ spot.draw(hero) ]]
	if not ui.status:Get() then return end
	local state = S.state[run.task] or run.task
	if run.detail then
		local ok_f, fmt = pcall(string.format, state, run.detail)
		if ok_f and fmt then state = fmt end
	end
	local warn = run.on and ext.umb_warn(now())
	local title = DC_VERSION_LABEL
	local text = title .. " · " .. (run.on and state or S.state.off) .. (warn and S.umb_off_warn or "")
	local size = Render.TextSize(font, 13, text)
	local screen = Render.ScreenSize()
	local dot_w = 13
	local pad_x, pad_y = 11, 5
	local box_w = size.x + dot_w + pad_x * 2
	local bx = math.floor(screen.x * 0.5 - box_w * 0.5)
	local by = 90
	local bg = Menu.Style("additional_background")
	local accent = Menu.Style("primary")
	local col = not run.on and Color(155, 160, 170, 235)
		or ((warn or run.task == "leaving") and Color(255, 185, 70, 255) or Color(235, 238, 245, 245))
	local dot_col = not run.on and Color(120, 125, 135, 220)
		or ((warn or run.task == "leaving") and Color(255, 185, 70, 255) or accent)
	Render.FilledRect(Vec2(bx, by), Vec2(bx + box_w, by + size.y + pad_y * 2), Color(bg.r, bg.g, bg.b, 210), 6, Enum.DrawFlags.RoundCornersAll)
	Render.Rect(Vec2(bx, by), Vec2(bx + box_w, by + size.y + pad_y * 2), Color(dot_col.r, dot_col.g, dot_col.b, 95), 6, Enum.DrawFlags.RoundCornersAll, 1.0)
	Render.FilledCircle(Vec2(bx + pad_x + 3.5, by + pad_y + size.y * 0.5), 3.2, dot_col)
	Render.Text(font, 13, text, Vec2(bx + pad_x + dot_w, by + pad_y - 0.5), col)
end

function selfplay.OnGameEnd()
	run.on, run.armed = false, false
	run.arrow, run.hints, run.dialog, run.talked, run.visits, run.talk_retries, run.talk_watch, run.airlock = nil, {}, nil, {}, {}, {}, nil, nil
	run.shop_finishes, run.shop_closed, run.talk_direct_until, run.walk_direct = {}, nil, nil, nil
	run.airlock_at, run.last_dialog_end, run.plate_direct_until = nil, nil, nil
	gate.reset("game end", true)
	run.stage_start_at, run.stage_start_pos = nil, nil
	run.airlock_entry, run.entry_airlocks, run.old_npcs, run.old_airlocks, run.bad_airlocks = nil, {}, {}, {}, {}
	run.old_npc_pts, run.old_al_pts, run.bad_airlock_npcs, run.cur_airlock_seen = {}, {}, {}, {npcs = {}, als = {}}
	run.nav_cache, run.nav_cache_n, run.path_ok_cache, run.ent_cache, run.walk_detour = nil, 0, nil, nil, nil
	run.escort_vip, run.escort_since, run.escort_rocks, run.escort_watch, run.escort_roam = nil, nil, nil, nil, nil
	run.approach_watch, run.explore_pt, run.explore_next, run.last_al_pos, run.next_al_track = nil, nil, nil, nil, nil
	run.barrier_cache, run.barrier_locked, run.barrier_tgt, run.in_vestibule, run.exit_commit_until, run.cap_peel_until = nil, nil, nil, nil, nil, nil
	run.plate_unmet_since, run.shop_click_at = nil, nil
	run.explore_steps, run.plate_settled, run.plate_recheck, run.plate_ready_cnt = 0, nil, nil, 0
	run.revive_cast, run.revive_step, run.revive_at, run.revive_done_at, run.next_fast_dodge_cast = nil, 0, nil, nil, nil
	Config.WriteString("dc_shared", "shop_done", "")
	run.wall_cells, run.walls, run.path, run.progress, run.hold_override, run.goal_stuck, run.safe, run.hold = nil, nil, nil, nil, nil, nil, nil, nil
	run.exit_cache, run.exit_last, run.wall_reset_at, run.bad_targets, run.wd = nil, nil, nil, nil, nil
	run.plate_avoid, run.plate_entered_at, run.plate_overlap_since, run.plate_peer_t = nil, nil, nil, nil
	ext.last_ds_all, ext.cb_dodger_next, ext.sess_reconn_tries = 0, 0, 0
	if STATS and STATS.check_version then STATS.check_version(false) end
	shared.shop_entindex = nil
	side.reset_fx()
	spot.reset()
	sready.reset("")
	ext.reset()
	ext.release_camera()
	fight.forget()
	if RUNLOG.active() then
		pcall(gate.probe, "match_end")
		gate.stage_turn()
		local ok_w, winner = pcall(GameRules.GetGameWinner)
		RUNLOG.finish({round = shared.round_num, won = (ok_w and type(winner) == "number" and run.team ~= nil) and winner == run.team or nil})
	end
	run.team, run.was_alive, run.box_at, run.probe_due, run.probe_sig, run.stage_stats = nil, nil, nil, nil, nil, nil
	-- game time restarts at 0 next match: forget every timer keyed on it
	run.gather, run.gather_next, run.harvest, run.threat_report_at = nil, nil, nil, nil
	run.task_log, run.task_since, run.task_committed, run.flap_logged_at = nil, nil, nil, nil
end

function selfplay.OnPreReload()
	ext.release_camera()
end
--#endregion

return selfplay
