--#region Hud and events
local hud_cache = {}
local function hud_panel(id)
	local p = hud_cache[id]
	if p and p:IsValid() then return p end
	local root = Panorama.GetPanelByName("DotaHud", false)
	p = root and root:FindChildTraverse(id)
	hud_cache[id] = p
	return p
end

-- Stage exit ("gate") state. Every write to these run.* fields goes through here, so each
-- transition is logged with its cause (debug log) - the "why did the bot leave" question:
--   run.backstage_open   the way backstage is open
--   run.backstage_event  opened by a server event (notification / airlock arrow), never second-guessed
--   run.boss_killed(_at) this stage's boss is down
--   run.had_boss_obj / run.had_survive_obj  the stage showed DefeatBoss / Survive at some point
--   run.timed_stage / run.ten_left          the stage runs on a clock / "10 seconds left" was shown
-- Readers keep reading run.* directly; backstage_open() below is the full "is it open" answer.
local gate = {}

function gate.open(why, from_event)
	if not run.backstage_open then
		log("gate open:", why)
		RUNLOG.event("gate", {why = why})
		run.probe_due = {why = "gate_open", at = now() + 1}
	end
	run.backstage_open = true
	if from_event then run.backstage_event = true end
end

function gate.boss_dead(why)
	if not run.boss_killed then
		run.boss_killed_at = now()
		log("boss dead:", why)
	end
	run.boss_killed = true
end

-- false-open guard: with_boss also forgets the kill and any exit rush in progress
function gate.close(why, with_boss)
	if run.backstage_open or (with_boss and run.boss_killed) then log("gate closed:", why) end
	run.backstage_open = false
	if with_boss then run.boss_killed, run.backstage_since = false, nil end
end

-- Per-stage summary for the run log: stage_end with duration, deaths, level, items, seconds per
-- task, damage taken by source and the slowest tick. A stage shorter than 2 s is the same stage
-- announced twice (airlock exit and the stage-start notification), not a new one.
function gate.stage_turn()
	local st, t = run.stage_stats, now()
	if st and t - st.at < 2 and t >= st.at then return end
	if st and RUNLOG.active() then
		local hero = Heroes.GetLocal()
		local items, tasks = {}, {}
		for i = 0, 5 do
			local it = hero and NPC.GetItemByIndex(hero, i)
			if it then items[#items + 1] = Ability.GetName(it) end
		end
		for k, v in pairs(st.tasks) do tasks[k] = math.floor(v * 10 + 0.5) / 10 end
		local prof = {}
		for k, v in pairs(st.prof) do prof[k] = math.floor(v * 10 + 0.5) / 10 end
		-- the three tasks with the slowest think, and how slow
		local slow = {}
		for k, v in pairs(st.slow) do slow[#slow + 1] = {task = k, ms = math.floor(v * 10 + 0.5) / 10} end
		table.sort(slow, function(a, b) return a.ms > b.ms end)
		for i = #slow, 4, -1 do slow[i] = nil end
		RUNLOG.event("stage_end", {enc = st.enc ~= "" and st.enc or run.encounter, s = t - st.at, deaths = st.deaths, items = items, tasks = tasks,
			level = hero and NPC.GetCurrentLevel(hero) or nil, think_ms = math.floor(st.think * 10 + 0.5) / 10,
			hurt = RUNLOG.take_hurt(8), tick_ms = prof, slow = slow, lives = gate.read_lives()})
	end
	-- enc is filled in as the stage goes (the new stage's name comes in after this turn)
	run.stage_stats = {enc = "", at = t, deaths = 0, tasks = {}, think = 0, prof = {}, slow = {}}
end

-- the stage's name, as the stage goes: the last one seen before it ends is the one it gets
function gate.seen_encounter()
	if run.stage_stats and run.encounter and run.encounter ~= "" then run.stage_stats.enc = run.encounter end
end

-- full = a new stage (or game end) begins; otherwise only the clock/open state (entering the airlock)
function gate.reset(why, full)
	run.backstage_open, run.ten_left, run.timed_stage = false, nil, nil
	if full then
		run.backstage_event, run.backstage_since = false, nil
		run.had_boss_obj, run.had_survive_obj, run.boss_killed, run.boss_killed_at = false, false, false, nil
	end
	log("gate reset:", why, full and "(full)" or "")
	if full then
		gate.stage_turn()
		RUNLOG.event("stage", {why = why, enc = run.encounter, round = shared.round_num})
		run.probe_due = {why = "stage_start", at = now() + 3}
	end
end

-- HUD probe (scouting for stars and lives): we don't yet know how the mode shows them, so record
-- every HUD panel whose id or class mentions one of PROBE_WORDS, the game-mode entity fields that
-- answer from PROBE_FIELDS, and the hero's matching modifiers. Goes to the run log as probe_hud;
-- a probe identical to the previous one is logged as {same = true}.
local PROBE_WORDS = {"star", "life", "lives", "heart", "medal", "score", "cog", "grade", "reward", "rank", "respawn",
	"victory", "defeat", "result"}
local PROBE_FIELDS = {"m_nStars", "m_nStageStars", "m_nCurrentStars", "m_iStars", "m_nStarCount", "m_nLives",
	"m_nLivesRemaining", "m_nBonusLives", "m_nTeamLives", "m_iLives", "m_nScore", "m_nStageScore", "m_nKills",
	"m_nStageKills", "m_nCurrentRoundNumber", "m_nPhaseTimeLeft", "m_nPhase", "m_nCurrentStage", "m_nDifficulty",
	"m_nCogs", "m_nStageCogs", "m_nRespawns"}
local PROBE_MAX_PANELS, PROBE_MAX_NODES = 60, 4000

function gate.probe(why)
	if not RUNLOG.active() then return end
	local function mentions(s)
		s = tostring(s or ""):lower()
		for _, w in ipairs(PROBE_WORDS) do
			if s:find(w, 1, true) then return true end
		end
		return false
	end
	local panels, visited = {}, 0
	local function walk(p, path, depth)
		if not p or visited >= PROBE_MAX_NODES or #panels >= PROBE_MAX_PANELS or depth > 30 then return end
		visited = visited + 1
		local ok_id, id = pcall(p.GetID, p)
		id = ok_id and type(id) == "string" and id or ""
		local ok_c, classes = pcall(p.GetClassList, p)
		classes = ok_c and type(classes) == "table" and classes or {}
		local hit = mentions(id)
		for _, c in ipairs(classes) do hit = hit or mentions(c) end
		if hit then
			local cls = {}
			for i = 1, math.min(#classes, 8) do cls[i] = tostring(classes[i]) end
			local ok_t, text = pcall(p.GetText, p)
			local ok_v, vis = pcall(p.IsVisible, p)
			panels[#panels + 1] = {id = id, cls = cls, text = ok_t and type(text) == "string" and RUNLOG.clip(text, 40) or nil,
				vis = ok_v and vis or nil, path = path:sub(-80)}
		end
		local ok_n, n = pcall(p.GetChildCount, p)
		local here = id ~= "" and (path .. "/" .. id) or path
		for i = 0, (ok_n and type(n) == "number" and n or 0) - 1 do
			local ok_ch, ch = pcall(p.GetChild, p, i)
			if ok_ch and ch then walk(ch, here, depth + 1) end
		end
	end
	walk(hud_panel("DarkCarnivalGameHUD"), "", 0)
	-- the game-mode entity (phase_left() finds it too, but lives further down the file)
	local gm = run.gamemode
	if not (gm and Entities.Contains(gm)) then
		gm = nil
		for _, e in ipairs(__world.entities()) do
			if Entity.GetClassName(e) == "CDOTA_DarkCarnival_GameMode" then gm = e break end
		end
	end
	local fields = {}
	if gm and Entities.Contains(gm) then
		for _, f in ipairs(PROBE_FIELDS) do
			local ok, v = pcall(Entity.GetField, gm, f)
			local tv = type(v)
			if ok and (tv == "number" or tv == "boolean" or tv == "string") then fields[f] = v end
		end
	end
	local mods = {}
	local hero = Heroes.GetLocal()
	for _, m in ipairs(hero and NPC.GetModifiers(hero) or {}) do
		local mn = Modifier.GetName(m) or ""
		if mentions(mn) and #mods < 20 then
			local ok_s, stacks = pcall(Modifier.GetStackCount, m)
			mods[#mods + 1] = {name = mn, stacks = ok_s and stacks or nil}
		end
	end
	local data = {panels = panels, fields = fields, mods = mods,
		deep = {lives = gate.dump(hud_panel("LivesHearts"), 40), topstars = gate.dump(hud_panel("TopBarLevelWonStars"), 40)}}
	local sig = RUNLOG.encode(data)
	if sig == run.probe_sig then
		RUNLOG.event("probe_hud", {why = why, same = true})
		return
	end
	run.probe_sig = sig
	data.why, data.visited = why, visited
	RUNLOG.event("probe_hud", data)
end

-- Every panel under `root` (depth first, at most `max`): depth, id, classes, text, visible.
-- The probe only keeps panels whose names match; this shows a widget's whole structure.
function gate.dump(root, max)
	local out = {}
	local function walk(p, depth)
		if not p or #out >= max or depth > 12 then return end
		local ok_id, id = pcall(p.GetID, p)
		local ok_c, cls = pcall(p.GetClassList, p)
		local ok_t, text = pcall(p.GetText, p)
		local ok_v, vis = pcall(p.IsVisible, p)
		out[#out + 1] = {d = depth, id = ok_id and id ~= "" and id or nil,
			cls = ok_c and type(cls) == "table" and RUNLOG.clip(table.concat(cls, " "), 80) or nil,
			text = ok_t and type(text) == "string" and text ~= "" and RUNLOG.clip(text, 40) or nil, vis = ok_v and vis or nil}
		local ok_n, n = pcall(p.GetChildCount, p)
		for i = 0, (ok_n and type(n) == "number" and n or 0) - 1 do
			local ok_ch, ch = pcall(p.GetChild, p, i)
			if ok_ch and ch then walk(ch, depth + 1) end
		end
	end
	walk(root, 0)
	return out
end

-- The lives row under the hero portraits (the shop has a LivesHearts row of its own, found first
-- by id, which is what beta 9 read): its hearts, how many are spent, and the classes seen on
-- them so the log shows what a spent heart looks like here. The shop marks one "Missing".
function gate.read_lives()
	local portraits = hud_panel("PlayerPortraits")
	local ok_r, row = pcall(function() return portraits and portraits:FindChildTraverse("LivesHearts") end)
	if not (ok_r and row) then return nil end
	local hearts, spent, kinds = 0, 0, {}
	for _, n in ipairs(gate.dump(row, 40)) do
		local cls = n.cls or ""
		local lc = cls:lower()
		if n.d == 1 and (lc:find("lifeheart", 1, true) or lc:find("livesicon", 1, true)) then
			hearts = hearts + 1
			kinds[cls] = (kinds[cls] or 0) + 1
			if lc:find("missing", 1, true) or lc:find("empty", 1, true) or lc:find("lost", 1, true)
				or lc:find("used", 1, true) or lc:find("dead", 1, true) then
				spent = spent + 1
			end
		end
	end
	return {hearts = hearts, spent = spent, kinds = kinds}
end

-- The round summary: once each time it shows, every row's texts and its stars (SummaryStar,
-- "Achieved" when earned), so the log tells what the stars are given for. The panel reports
-- itself visible all match long; what tells it is up is the RoundComplete class on the HUD root.
-- Read 2.5 s in, once the rows have animated in.
function gate.read_summary()
	local game_hud = hud_panel("DarkCarnivalGameHUD")
	local ok_c, up = pcall(function() return game_hud and game_hud:HasClass("RoundComplete") end)
	if not (ok_c and up) then
		run.summary_seen, run.summary_due = false, nil
		return
	end
	if run.summary_seen then return end
	run.summary_due = run.summary_due or now() + 2.5
	if now() < run.summary_due and run.summary_due - now() < 10 then return end
	local panel = hud_panel("RoundSummary")
	if not panel then return end
	local rows, cur = {}, nil
	for _, n in ipairs(gate.dump(panel, 300)) do
		if n.id and (n.id:match("^MainRow%d") or n.id:match("^BonusRow%d") or n.id:match("TotalRow")) then
			cur = {row = n.id, texts = {}, stars = 0, earned = 0}
			rows[#rows + 1] = cur
		elseif cur then
			local cls = n.cls or ""
			if cls:find("SummaryStar", 1, true) then
				cur.stars = cur.stars + 1
				if cls:find("Achieved", 1, true) then cur.earned = cur.earned + 1 end
			elseif n.text and #cur.texts < 4 then
				cur.texts[#cur.texts + 1] = n.text
			end
		end
	end
	if #rows == 0 then return end
	run.summary_seen = true
	RUNLOG.event("round_summary", {enc = run.encounter, round = shared.round_num, rows = rows, lives = gate.read_lives()})
end

-- objective type -> done, straight from the stage list classes
local function read_hud()
	local was_airlock = run.in_airlock
	local game_hud = hud_panel("DarkCarnivalGameHUD")
	run.in_airlock = game_hud ~= nil and game_hud:HasClass("Airlock")
	if run.in_airlock and not was_airlock then
		local hero = Heroes.GetLocal()
		ext.clear_dodge()
		run.talked, run.visits, run.talk_retries, run.shop_finishes = {}, {}, {}, {}
		run.talk_watch, run.airlock_at, run.backstage_since, run.plate_direct_until = nil, now(), nil, nil
		run.talk_direct_until, run.shop_closed, run.walk_direct = nil, nil, nil
		run.barrier_cache, run.barrier_locked, run.barrier_tgt, run.in_vestibule, run.exit_commit_until = nil, nil, nil, nil, nil
		run.plate_unmet_since, run.shop_click_at = nil, nil
		run.wall_cells, run.path, run.last_move = nil, nil, nil
		run.plate_try, run.plate_spot, run.plate_arrived = 0, nil, nil
		gate.reset("entered airlock")
		run.stage_teleported = false
		-- Drop stage exit markers, cached arch & temporary door walls so we never stick to the entrance curtain
		run.airlock, run.arrow, run.exit_cache, run.exit_last = nil, nil, nil, nil
		run.wall_cells, run.wall_version = nil, (run.wall_version or 0) + 1
		run.path, run.progress, run.spot, run.last_move = nil, nil, nil, nil
		run.bad_airlocks, run.entry_airlocks = {}, {}
		run.bad_airlock_npcs, run.cur_airlock_seen, run.approach_watch, run.explore_pt = {}, {npcs = {}, als = {}}, nil, nil
		run.explore_steps, run.plate_settled, run.plate_recheck, run.plate_ready_cnt = 0, nil, nil, 0
		run.plate_lock_until = nil
		run.opened_chests, run.chest_watch, run.chest_loot_until = {}, nil, nil
		run.pickup_watch, run.pickup_skip_temp, run.pickup_skip = nil, {}, {}
		run.airlock_entry = hero and Entity.GetAbsOrigin(hero) or nil
		run.last_al_pos = run.airlock_entry
		if run.airlock_entry and plates.mark_entry_airlock then
			plates.mark_entry_airlock(run.airlock_entry)
		end
		Config.WriteString("dc_shared", "shop_done", "")
	elseif run.in_airlock and was_airlock then
		local hero = Heroes.GetLocal()
		if hero then
			local hpos = Entity.GetAbsOrigin(hero)
			-- Detect direct jump between two backstages (>1400u teleport without Airlock class toggling off)
			if run.last_al_pos and (hpos - run.last_al_pos):Length2D() > 1400 then
				if plates.retire_airlock then plates.retire_airlock() end
				run.airlock_entry = hpos
				run.bad_airlocks, run.entry_airlocks, run.bad_airlock_npcs = {}, {}, {}
				run.cur_airlock_seen, run.approach_watch, run.explore_pt = {npcs = {}, als = {}}, nil, nil
		run.explore_steps, run.plate_settled, run.plate_recheck, run.plate_ready_cnt = 0, nil, nil, 0
				run.plate_spot, run.plate_arrived, run.path = nil, nil, nil
			run.nav_stick = nil
				run.nav_cache, run.nav_cache_n, run.path_ok_cache, run.ent_cache, run.walk_detour = nil, 0, nil, nil, nil
				if plates.mark_entry_airlock then plates.mark_entry_airlock(hpos) end
			end
			run.last_al_pos = hpos
			if plates.track_airlock_entities then plates.track_airlock_entities(hero) end
		end
	elseif was_airlock and not run.in_airlock then
		-- Leaving backstage for the next stage: retire its NPCs/arch and clear all stage-exit state
		run.barrier_cache, run.barrier_locked, run.barrier_tgt, run.in_vestibule, run.exit_commit_until = nil, nil, nil, nil, nil
		run.plate_unmet_since, run.shop_click_at = nil, nil
		run.wall_cells, run.path, run.last_move, run.channel_wait = nil, nil, nil, nil
		if plates.retire_airlock then plates.retire_airlock() end
		local lh = Heroes.GetLocal()
		run.stage_start_at = now()
		run.stage_start_pos = lh and Entity.GetAbsOrigin(lh) or run.last_al_pos
		run.stage_teleported = false
		gate.reset("left airlock", true)
		run.last_boss_pos, run.boss_center_pt = nil, nil
		run.opened_chests, run.chest_watch, run.chest_loot_until = {}, nil, nil
		run.pickup_watch, run.pickup_skip_temp = nil, {}
		run.airlock, run.arrow, run.exit_cache, run.exit_last = nil, nil, nil, nil
		run.hold, run.hold_override, run.safe = nil, nil, nil
		run.plate_try, run.plate_spot, run.plate_arrived, run.plate_direct_until, run.plate_lock_until = 0, nil, nil, nil, nil
		run.wall_cells, run.wall_version = nil, (run.wall_version or 0) + 1
		run.nav_cache, run.nav_cache_n, run.path_ok_cache, run.walk_detour, run.walk_direct = nil, 0, nil, nil, nil
		run.ent_cache = nil
		run.path, run.progress, run.spot, run.last_move = nil, nil, nil, nil
		run.airlock_entry, run.entry_airlocks, run.bad_airlocks = nil, {}, {}
		run.bad_airlock_npcs, run.cur_airlock_seen, run.approach_watch, run.explore_pt, run.last_al_pos = {}, {npcs = {}, als = {}}, nil, nil, nil
		run.explore_steps, run.plate_settled, run.plate_recheck, run.plate_ready_cnt = 0, nil, nil, 0
		run.plate_avoid, run.plate_entered_at, run.plate_overlap_since = nil, nil, nil
		run.escort_vip, run.escort_since, run.escort_rocks, run.escort_watch, run.escort_roam, run.escort_waiting = nil, nil, nil, nil, nil, nil
		if run.side_reset then run.side_reset() end
		if run.sready_reset then run.sready_reset(run.encounter or "") end
		if plates.get_scene_lists then plates.get_scene_lists(true) end
	end
	-- Also detect instant room-to-room teleports (>950u jump, e.g. entering a minigame or boss arena)
	-- so stale backstage pads/props/paths behind walls are purged immediately!
	do
		local lh_tp = Heroes.GetLocal()
		if lh_tp and Entity.IsAlive(lh_tp) then
			local hp_tp = Entity.GetAbsOrigin(lh_tp)
			if run.last_hero_pos and (hp_tp - run.last_hero_pos):Length2D() > 950 then
				if not run.in_airlock then
					run.prev_room_pos = Vector(run.last_hero_pos.x, run.last_hero_pos.y, run.last_hero_pos.z or 0)
					if plates.retire_airlock then plates.retire_airlock() end
					run.stage_start_pos = hp_tp
					run.stage_start_at = now()
					run.stage_teleported = true
					run.plate_spot, run.plate_arrived, run.plate_avoid, run.plate_lock_until = nil, nil, nil, nil
					run.airlock, run.path, run.progress, run.walk_detour, run.walk_direct = nil, nil, nil, nil, nil
					run.nav_cache, run.nav_cache_n, run.path_ok_cache, run.ent_cache = nil, 0, nil, nil
					run.boss_center_pt, run.pickup_watch = nil, nil
					if run.side_reset then run.side_reset() end
					if run.sready_reset then run.sready_reset(run.encounter or "") end
					if plates.get_scene_lists then plates.get_scene_lists(true) end
				end
			end
			run.last_hero_pos = hp_tp
		end
	end
	local prev_enc = run.encounter or ""
	run.encounter = ""
	for _, class in ipairs(game_hud and game_hud:GetClassList() or {}) do
		if class:find("^combat_") or class:find("^bonus_") or class:find("^sideshow_") or class:find("^minigame_") then
			run.encounter = class
		end
	end
	if run.encounter ~= prev_enc then
		run.plate_avoid, run.plate_entered_at, run.plate_overlap_since, run.plate_lock_until = nil, nil, nil, nil
		run.nav_cache, run.nav_cache_n, run.path_ok_cache, run.ent_cache = nil, 0, nil, nil
		run.boss_center_pt, run.last_boss_pos, run.pickup_watch, run.brawl_state, run.brawl_done, run.last_ping = nil, nil, nil, nil, false, nil
		local entering_bonus = run.encounter:find("^bonus_") or run.encounter:find("^sideshow_") or run.encounter:find("^minigame_")
		local leaving_bonus = prev_enc:find("^bonus_") or prev_enc:find("^sideshow_") or prev_enc:find("^minigame_")
		if (entering_bonus or leaving_bonus) and run.side_reset then
			run.side_reset()
		end
		if entering_bonus then
			if plates.retire_airlock then plates.retire_airlock() end
			if run.sready_reset then run.sready_reset(run.encounter) end
			if plates.clear_nav_cache then plates.clear_nav_cache() elseif plates.get_scene_lists then plates.get_scene_lists(true) end
			local lh_b = Heroes.GetLocal()
			if lh_b then run.stage_start_pos = Entity.GetAbsOrigin(lh_b) end
			run.stage_start_at = now()
			log("encounter bonus enter", run.encounter)
		end
	end
	-- Keep fight.brawl OFF during Big Top Brawl pre-start (while standing on the 4 corner start buttons!)
	-- and OFF once the round ends (run.brawl_done / run.backstage_open).
	fight.brawl = run.encounter == "bonus_player_battle" and not run.brawl_done
		and (run.brawl_state ~= nil and run.brawl_state.started == true and not run.brawl_state.done)
		and not run.backstage_open
	local list = hud_panel("StageObjectiveList")
	local out = {}
	if list then
		for i = 0, list:GetChildCount() - 1 do
			local entry = list:GetChild(i)
			if entry and entry:IsVisible() then
				for _, class in ipairs(entry:GetClassList() or {}) do
					local kind = class:match("^DarkCarnival_StageObjective_(%w+)$")
					if kind then
						-- Multiple rows of the same kind (e.g. 2 event NPCs in one airlock):
						-- only Complete when ALL visible entries of that kind are complete.
						-- NOTE: explicit if/else (never Lua `and done or ...`, which turns `false` into `nil`!).
						local done = entry:HasClass("Complete")
						if out[kind] == nil then
							out[kind] = done
						else
							out[kind] = out[kind] and done
						end
					end
				end
			end
		end
	end
	run.objectives = out
	if out.Survive ~= nil or out.DefeatBoss ~= nil then run.timed_stage = true end
	if out.DefeatBoss == false then run.had_boss_obj = true end
	if out.Survive == false then run.had_survive_obj = true end
	if out.DefeatBoss == true then
		gate.boss_dead("hud: DefeatBoss complete")
		gate.open("hud: DefeatBoss complete")
	elseif run.had_boss_obj and out.DefeatBoss == nil and out.Survive == nil and out.GetBackstage == false then
		-- Boss objective row was replaced by GetBackstage after boss kill: gate is OPEN!
		gate.boss_dead("hud: boss row replaced by GetBackstage")
		gate.open("hud: boss row replaced by GetBackstage")
	elseif run.had_survive_obj and out.Survive == nil and out.DefeatBoss == nil and out.GetBackstage == false then
		gate.open("hud: survive row replaced by GetBackstage")
	end
	-- Guard against a stale/false backstage_open carried into an active Survive or DefeatBoss round.
	-- NEVER clear it once ui_notification=2 / airlock arrow fired in THIS round or DefeatBoss turned true/nil.
	if out.Survive == false and out.DefeatBoss == nil and run.backstage_open and not run.backstage_event and not run.arrow then
		local gm = run.gamemode
		local tl = (gm and Entities.Contains(gm)) and Entity.GetField(gm, "m_nPhaseTimeLeft") or nil
		if type(tl) == "number" and tl > 3 then
			gate.close("survive clock still running")
		end
	end
	if out.DefeatBoss == false and (run.backstage_open or run.boss_killed) and not run.backstage_event and not run.arrow then
		gate.close("hud: DefeatBoss still pending", true)
	end
end

-- The way backstage is open: always on stages without a clock (once HUD objectives load),
-- on timed ones once the clock runs out (ui_notification=2 / Survive Complete), the boss drops
-- (DefeatBoss Complete / replaced by GetBackstage / run.boss_killed), or the server shows the airlock arrow.
-- Note: GetBackstage==false can be displayed from the very start of a timed round while the gate is SHUT!
local function backstage_open()
	if run.backstage_open or run.boss_killed or run.objectives.Survive == true or run.objectives.DefeatBoss == true then return true end
	if run.arrow and not (run.objectives.Survive == false) then return true end
	if run.objectives.StandOnPressurePlate == false then return false end
	local enc = (run.encounter or ""):lower()
	local is_bonus = enc:find("^bonus_") ~= nil or enc:find("^sideshow_") ~= nil or enc:find("^minigame_") ~= nil
	if is_bonus then
		if run.objectives.GetBackstage == false and (now() - (run.stage_start_at or 0)) >= 4.0 then
			return true
		end
		return false
	end
	if run.timed_stage then return false end
	if next(run.objectives) == nil then return false end
	return true
end

-- outstanding objective of this type (present and not complete)
local function wants(kind)
	return run.objectives[kind] == false
end

local function on_event(name, data)
	local hero = Heroes.GetLocal()
	local lp = Players and Players.GetLocal and Players.GetLocal() or nil
	local my_pid = lp and Player and Player.GetPlayerID and Player.GetPlayerID(lp) or nil
	local pid_ok = my_pid == nil or (data.player_id == nil or data.player_id == my_pid)
	local mine = hero and pid_ok and (data.entindex_hero == nil or data.entindex_hero == Entity.GetIndex(hero))
	log("event", name, data.notification_type or data.event_npc_name or "")
	if name == "dark_carnival_show_airlock_arrow" then
		local ax, ay, az = tonumber(data.x) or 0, tonumber(data.y) or 0, tonumber(data.z) or 0
		-- Ignore a junk/zero-coordinate arrow event (it poisoned nav goals with (0, ~50) move orders)
		if math.abs(ax) + math.abs(ay) <= 64 then
			log("show_airlock_arrow ignored: junk coordinates", string.format("%.0f,%.0f", ax, ay))
		else
			run.arrow = Vector(ax, ay, az)
			run.exit_last = run.arrow
			-- On boss stages (or once Survive isn't counting down), the airlock arrow only appears when the exit unlocks
			if run.had_boss_obj or run.objectives.DefeatBoss ~= nil or run.objectives.Survive ~= false then
				gate.open("event: airlock arrow", true)
				if run.had_boss_obj or run.objectives.DefeatBoss ~= nil then gate.boss_dead("event: airlock arrow") end
				if plates.clear_nav_cache then plates.clear_nav_cache() end
			end
		end
	elseif name == "dark_carnival_hide_airlock_arrow" then
		-- When the exit arrow hides while we are right at/past the open door, lock vestibule state so we never snap back to exit_goal
		if hero and run.backstage_open and run.arrow then
			local hp_a = Entity.GetAbsOrigin(hero)
			if (hp_a - run.arrow):Length2D() <= 460 then run.in_vestibule = true end
		end
		run.arrow = nil
	elseif name == "dark_carnival_ping" then
		local px, py, pz = tonumber(data.x or data.pos_x), tonumber(data.y or data.pos_y), tonumber(data.z or data.pos_z) or 0
		if px and py and (px ~= 0 or py ~= 0) then
			run.last_ping = {pos = Vector(px, py, pz), at = now()}
		end
	elseif name == "dark_carnival_show_direction_hint" then
		run.hints[data.hint_id or 0] = {pos = Vector(data.x or 0, data.y or 0, data.z or 0), entindex = data.entindex}
	elseif name == "dark_carnival_hide_direction_hint" then
		run.hints[data.hint_id or 0] = nil
	elseif name == "interact_event_npc" and mine then
		local idx = data.entindex_event_npc or -1
		local npc_name = data.event_npc_name or ""
		if npc_name == SHOPKEEPER then
			-- Teammates' shop events broadcast without entindex_hero/player_id:
			-- if ShopIsOpen isn't actually visible on OUR screen, ONLY accept when WE clicked the shopkeeper recently,
			-- haven't already finished shopping here, and aren't parked on a ready pressure plate!
			local ui_root = hud_panel("CustomUIRoot")
			local ok_so, shop_vis = false, false
			if ui_root then ok_so, shop_vis = pcall(ui_root.HasClass, ui_root, "ShopIsOpen") end
			if not (ok_so and shop_vis) then
				local on_plate_now = hero and NPC.HasModifier(hero, PLATE)
				local already_done = run.shop_finishes and (run.shop_finishes[idx] or 0) > 0
				local recent_click = (now() - (run.shop_click_at or -99)) <= 3.8
				local near_shop = false
				if hero and recent_click and not on_plate_now and not already_done then
					local hpos = Entity.GetAbsOrigin(hero)
					for _, u in ipairs(__world.npcs()) do
						if (idx > 0 and Entity.GetIndex(u) == idx) or NPC.GetUnitName(u) == SHOPKEEPER then
							if (Entity.GetAbsOrigin(u) - hpos):Length2D() <= 460 then near_shop = true break end
						end
					end
				end
				if not near_shop then return end
			end
			shared.shop_entindex = idx
			Config.WriteString("dc_shared", "shop_done", "")
		end
		run.talk_watch = nil
		run.dialog = {npc = npc_name, entindex = idx, opened = now(), visit = (run.visits[idx] or 0) + 1}
		run.visits[idx] = run.dialog.visit
	elseif name == "interact_event_npc_response" and mine then
		local is_dismiss = (data.dismiss or 0) == 1 or (data.event_npc_response or 0) == 0
		if is_dismiss then
			if run.dialog and run.dialog.npc == SHOPKEEPER then
				-- Never let a teammate's shop close event abort OUR open shop while ShopIsOpen is still visible!
				local ui_root = hud_panel("CustomUIRoot")
				local ok_so, shop_vis = false, false
				if ui_root then ok_so, shop_vis = pcall(ui_root.HasClass, ui_root, "ShopIsOpen") end
				if ok_so and shop_vis then return end
				shared.shop_entindex = nil
			end
			run.dialog = nil
			run.last_dialog_end = now()
		elseif run.dialog and run.dialog.npc ~= SHOPKEEPER and run.dialog.picked then
			-- Server acknowledged our non-shop option pick without dismiss=1: release after a brief 0.28s grace
			-- (multi-step dialogs send a fresh interact_event_npc if they stay open).
			run.dialog.picked = math.min(run.dialog.picked, now() - 0.45)
		end
	elseif name == "dark_carnival_respawn_used" then
		-- the server took our revive spot; only mark done when it matches our hero (teammates' revives fire it too!)
		local explicit_other = hero and data.entindex_hero ~= nil and data.entindex_hero ~= Entity.GetIndex(hero)
		if not explicit_other and run.revive_cast then
			run.revive_cast = "done"
			run.revive_done_at = now()
		end
	elseif name == "ui_notification" and data.notification_type == 1 then
		run.ten_left = now()
	elseif name == "ui_notification" and data.notification_type == 2 then
		gate.open("event: ui_notification 2", true)
		fight.brawl = false
		if run.encounter == "bonus_player_battle" or run.brawl_state then
			run.brawl_done = true
			if run.brawl_state then run.brawl_state.done = true end
		end
		run.barrier_cache, run.barrier_locked, run.barrier_tgt, run.in_vestibule = nil, nil, nil, nil
		if plates.clear_nav_cache then plates.clear_nav_cache() else run.wall_cells, run.path, run.last_move = nil, nil, nil end
		run.last_move = nil
		if run.had_boss_obj or run.objectives.DefeatBoss ~= nil then gate.boss_dead("event: ui_notification 2") end
	elseif name == "ui_notification" and data.notification_type == 0 then
		-- Retire previous backstage arch/NPCs before forgetting them so we never backtrack
		local prev_exit = run.exit_last or run.exit_cache or run.last_al_pos or (hero and Entity.GetAbsOrigin(hero) or nil)
		if prev_exit then run.prev_room_pos = Vector(prev_exit.x, prev_exit.y, prev_exit.z or 0) end
		if plates.retire_airlock then plates.retire_airlock() end
		gate.reset("event: ui_notification 0 (stage start)", true)
		run.exit_cache, run.walls, run.stuck_dirs, run.ground = nil, nil, nil, nil
		run.barrier_cache, run.barrier_locked, run.barrier_tgt, run.in_vestibule, run.exit_commit_until, run.wall_cells, run.path = nil, nil, nil, nil, nil, nil, nil
		run.chest_stick = nil
		run.nav_stick = nil
		run.plate_unmet_since = nil
		local in_brawl_n0 = (run.encounter == "bonus_player_battle")
		if in_brawl_n0 and run.brawl_state then
			if run.brawl_state.done or run.brawl_done then
				run.brawl_done = true
				run.brawl_state.done = true
				fight.brawl = false
			elseif run.brawl_state.started then
				fight.brawl = true
			elseif (run.brawl_state.max_ready or 0) >= 2
				or (run.brawl_state.saw_ready and (now() - (run.brawl_state.entered or now())) >= 4.0) then
				run.brawl_state.started = true
				run.brawl_state.started_at = now()
				fight.brawl = true
				log("brawl: FIGHT started (ui_notification 0)")
			else
				-- Stage-entry curtain open before heroes stepped onto start buttons: stay in pre-start!
				fight.brawl = false
			end
		elseif not in_brawl_n0 then
			run.brawl_state, run.brawl_done, run.last_ping = nil, false, nil
		end
		run.last_boss_pos, run.boss_center_pt = nil, nil
		run.opened_chests, run.chest_watch, run.chest_loot_until, run.channel_wait = {}, nil, nil, nil
		run.pickup_watch, run.pickup_skip_temp = nil, {}
		run.stage_start_at = now()
		run.stage_start_pos = hero and Entity.GetAbsOrigin(hero) or run.stage_start_pos
		if run.stage_start_pos and plates.is_old_point and plates.is_old_point(run.stage_start_pos, 650) then
			run.stage_teleported = false
		end
		run.mbox_picking = false
		shared.mbox_pick_phase = nil
		run.exit_last = nil
		run.wall_cells, run.wall_version, run.path, run.progress, run.hold_override = nil, (run.wall_version or 0) + 1, nil, nil, nil
		run.nav_cache, run.nav_cache_n, run.path_ok_cache, run.walk_detour, run.ent_cache = nil, 0, nil, nil, nil
		run.safe, run.hold, run.goal_stuck, run.wall_reset_at = nil, nil, nil, nil
		-- a stage started: forget the airlock
		run.talked, run.visits, run.talk_retries, run.talk_watch, run.shop_finishes = {}, {}, {}, nil, {}
		run.plate_try, run.plate_spot, run.airlock, run.plate_arrived, run.airlock_at, run.last_dialog_end, run.plate_lock_until = 0, nil, nil, nil, nil, nil, nil
		run.airlock_entry, run.entry_airlocks, run.bad_airlocks = nil, {}, {}
		run.backstage_since, run.plate_direct_until, run.talk_direct_until, run.shop_closed, run.walk_direct = nil, nil, nil, nil, nil
		Config.WriteString("dc_shared", "shop_done", "")
		run.hints = {}
		run.boss_samples, run.boss_hopeless, run.survive_boss, run.arrow = nil, nil, nil, nil
		run.rope_fresh = true
		run.escort_vip, run.escort_since, run.escort_rocks, run.escort_watch, run.escort_roam, run.escort_waiting, run.next_channel_click = nil, nil, nil, nil, nil, nil, nil
		if not (in_brawl_n0 and (run.brawl_done or (run.brawl_state and (run.brawl_state.started or run.brawl_state.done)))) then
			if run.side_reset then run.side_reset() end
			if run.sready_reset then run.sready_reset(run.encounter or "") end
		end
		if plates.clear_nav_cache then plates.clear_nav_cache() elseif plates.get_scene_lists then plates.get_scene_lists(true) end
	elseif name == "ui_notification" and data.notification_type == 18 then
		-- Mystery Box shuffle/preview round started: lock out premature pick clicks until notification 7
		run.mbox_picking = false
		shared.mbox_pick_phase = nil
		if run.mbox_on_notif then run.mbox_on_notif(18) end
	elseif name == "ui_notification" and data.notification_type == 7 then
		-- Mystery Box picking timer started (45s) — safe to walk up and open best closed boxes
		run.mbox_picking = true
		shared.mbox_pick_phase = now()
		if run.mbox_on_notif then run.mbox_on_notif(7) end
	elseif name == "ui_notification" and data.notification_type == 15 and hero then
		-- an optional objective started: log its units (some names are still guesses)
		run.survey_optional_at = now() + 2
	elseif name == "ui_notification" and (data.notification_type == 16 or data.notification_type == 21 or data.notification_type == 22) then
		-- 16 ~ elite NPC/gift toast (elite_name_index/elite_surname_index); 21/22 ~ round start/open.
		-- Never mapped to a panel — log the payload so the next log names it.
		local kv = {}
		for k, v in pairs(data) do kv[#kv + 1] = tostring(k) .. "=" .. tostring(v) end
		log("notif", data.notification_type, table.concat(kv, " "))
	end
end

-- the objective's own units, once, a moment after it starts
local function survey_optional(hero)
	if not (run.survey_optional_at and now() >= run.survey_optional_at) then return end
	run.survey_optional_at = nil
	if not ui.debug:Get() then return end
	local team = Entity.GetTeamNum(hero)
	local seen = {}
	for _, npc in ipairs(__world.npcs()) do
		local name = NPC.GetUnitName(npc) or ""
		local objective_like = name:find("vip") or name:find("prison") or name:find("outpost") or name:find("crystal")
			or name:find("button") or name:find("capture") or name:find("retrieval") or name:find("escort")
		if name:find("dark_carnival", 1, true) and not name:find("funhouse_event_npc", 1, true)
			and (Entity.GetTeamNum(npc) == team or Entity.GetTeamNum(npc) == 4 or objective_like) then
			local m = NPC.GetModifierByIndex(npc, 0)
			local key = name .. "/" .. (m and Modifier.GetName(m) or "")
			seen[key] = (seen[key] or 0) + 1
		end
	end
	local parts = {}
	for k, n in pairs(seen) do parts[#parts + 1] = n .. "x " .. k end
	table.sort(parts)
	log("optional units", table.concat(parts, ", "))
end

-- the hero's attack animations drive the fight loop's attack clock
function selfplay.OnUnitAnimation(data)
	if not data or not data.unit or not in_mode() then return end
	local hero = Heroes.GetLocal()
	if not hero or Entity.GetIndex(data.unit) ~= Entity.GetIndex(hero) then return end
	local seq = string.lower(data.sequenceName or "")
	if seq:find("attack", 1, true) then
		local rate = (data.playbackRate and data.playbackRate > 0) and data.playbackRate or 1
		run.anim = {t = now(), point = (data.castpoint or 0.3) / rate}
		run.attacks = (run.attacks or 0) + 1
	end
end

-- Debug ledger of what hurts us, by attacker and spell; printed with the beat and reset there.
-- Damage taken, by attacker and spell: into the run log (deaths, stage summary) and the debug ledger.
function selfplay.OnEntityHurt(data)
	if not data or not data.target or not data.damage then return end
	local hero = Heroes.GetLocal()
	if not hero or Entity.GetIndex(data.target) ~= Entity.GetIndex(hero) then return end
	-- the burn rate the fight judges health by
	threat.took(data.damage)
	local logging, debug = RUNLOG.active(), ui.debug:Get()
	if not (logging or debug) then return end
	local src = data.source and Entity.IsNPC(data.source) and NPC.GetUnitName(data.source) or "?"
	src = src:gsub("^npc_dota_", ""):gsub("^dark_carnival_", "")
	local key = data.ability and (src .. "/" .. Ability.GetName(data.ability):gsub("^dark_carnival_", "")) or src
	if logging then
		RUNLOG.hurt(key, data.damage)
		-- a fifth of our health in one hit: what was around, to learn the zones we don't know yet
		local t = now()
		if data.damage >= 0.2 * Entity.GetMaxHealth(hero) and t - (run.big_hit_t or -1) >= 1 then
			run.big_hit_t = t
			local pos = Entity.GetAbsOrigin(hero)
			local sp = data.source and Entity.GetAbsOrigin(data.source)
			RUNLOG.event("big_hit", {src = key, dmg = math.floor(data.damage), task = run.task,
				hp = Entity.GetHealth(hero) / math.max(1, Entity.GetMaxHealth(hero)),
				from = sp and math.floor((sp - pos):Length2D()) or nil,
				in_zone = threat.hazard_at(pos.x, pos.y) > 0, around = threat.surroundings(pos.x, pos.y, 900)})
		end
	end
	if debug then
		run.hurt = run.hurt or {}
		run.hurt[key] = (run.hurt[key] or 0) + data.damage
	end
end

function selfplay.OnPostReceivedNetMessage(msg)
	if not msg then return end
	if msg.message_id == 466 then
		local kind = net.parse_chat_event(msg)
		if kind ~= nil then ext.on_chat_event(kind) end
		return
	end
	if msg.message_id ~= 148 or not in_mode() then return end
	local name, data = net.parse(msg)
	if name then on_event(name, data or {}) end
end

function selfplay.OnChatEvent(data)
	if data and data.type ~= nil then ext.on_chat_event(data.type) end
end
--#endregion

