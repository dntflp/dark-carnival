-- injected at the end of the self-play module (before `return selfplay`): every module local is in scope
;(function()
local fails, passes = 0, 0
local real_print0 = _G.print
local function check(name, cond, extra)
	if cond then passes = passes + 1 else fails = fails + 1; real_print0("FAIL: " .. name .. (extra ~= nil and (" -- " .. tostring(extra)) or "")) end
end
local real_print = _G.print
local printed = {}
_G.print = function(s) printed[#printed + 1] = tostring(s) end
local function saw(pat) for _, l in ipairs(printed) do if l:find(pat, 1, true) then return true end end return false end
ui.debug.value = true

local HERO = {id = 1, x = 0, y = 0, hp = 1000, maxhp = 1000, team = 2}
Heroes.GetLocal = function() return HERO end
Heroes.GetAll = function() return {HERO} end
Entity.GetIndex = function(e) return e.id end
Entity.GetTeamNum = function(e) return e.team or 3 end
Entity.IsAlive = function() return true end
Entity.GetAbsOrigin = function(e) return Vector(e.x, e.y, 0) end
Entity.GetHealth = function(e) return e.hp end
Entity.GetMaxHealth = function(e) return e.maxhp end
Entity.GetClassName = function() return "" end
NPC.GetCurrentLevel = function() return 10 end
NPC.IsIllusion = function() return false end
NPC.GetMoveSpeed = function() return 300 end
GridNav.IsTraversable = function() return true end
Ability.GetName = function(a) return a.name end
Entities.GetAll = function() return {} end
NPCs.GetAll = function() return {} end
local function tick(dt) GAME_TIME = GAME_TIME + dt; __world.gen = __world.gen + 1 end

-- ---------- gate ----------
GAME_TIME = 100
gate.reset("test", true)
check("gate: closed after full reset", run.backstage_open == false and run.boss_killed == false)
gate.open("t1")
check("gate.open", run.backstage_open == true and not run.backstage_event)
gate.open("t2", true)
check("gate.open from event marks event", run.backstage_event == true)
gate.boss_dead("b1")
local at1 = run.boss_killed_at
tick(5)
gate.boss_dead("b2")
check("gate.boss_dead keeps the first kill time", run.boss_killed == true and run.boss_killed_at == at1)
run.backstage_since = 99
gate.close("c", true)
check("gate.close with_boss clears kill and rush", run.backstage_open == false and run.boss_killed == false and run.backstage_since == nil)
gate.boss_dead("b3")
check("gate.boss_dead after close restamps", run.boss_killed_at == GAME_TIME)
gate.open("o")
run.ten_left, run.timed_stage = 1, true
gate.reset("airlock")
check("gate.reset partial: clock+open cleared, boss kept", run.backstage_open == false and run.ten_left == nil and run.timed_stage == nil and run.boss_killed == true)
gate.reset("stage", true)
check("gate.reset full clears boss", run.boss_killed == false and run.boss_killed_at == nil and run.backstage_event == false)
check("gate transitions logged with cause", saw("gate open: t1") and saw("gate closed: c") and saw("boss dead: b1"))
run.objectives = {}
gate.boss_dead("x")
check("backstage_open() true once boss dead", backstage_open() == true)
gate.reset("stage", true)

-- ---------- task state machine ----------
printed = {}
run.task, run.detail, run.task_since, run.task_log, run.task_committed = "off", nil, nil, nil, "off"
-- one tick = any number of set_task calls, then task_commit()
local function tick_task(...)
	for _, t in ipairs({...}) do set_task(t) end
	task_commit()
end
tick_task("fight"); tick(2)
tick_task("pickup"); tick(1)
tick_task("backstage")
check("task log records transitions", #run.task_log == 3 and run.task_log[2].from == "fight" and run.task_log[2].to == "pickup")
check("task log held time", math.abs(run.task_log[3].held - 1) < 1e-6, run.task_log[3].held)
check("task_age", math.abs(task_age()) < 1e-6)
tick(2.5)
check("task_age grows", math.abs(task_age() - 2.5) < 1e-6)
-- several set_task calls inside one tick are not transitions
local n0 = #run.task_log
for i = 1, 30 do tick_task("fight", "gather"); tick(0.05) end
check("intra-tick task changes are not transitions", #run.task_log == n0 + 1, #run.task_log - n0)
check("intra-tick changes do not reset the state's age", task_age() > 1.4, task_age())
printed = {}
check("intra-tick changes are not flapping", not saw("task flapping"))
for i = 1, 40 do tick_task(i % 2 == 0 and "plate" or "to_exit"); tick(0.1) end
check("task log capped", #run.task_log == 16, #run.task_log)
check("flapping detected", saw("task flapping: "))
local nflap = 0
for _, l in ipairs(printed) do if l:find("task flapping", 1, true) then nflap = nflap + 1 end end
check("flapping report rate-limited", nflap <= 2, nflap)
printed = {}
run.flap_logged_at = 0
for i = 1, 20 do tick_task(i % 2 == 0 and "fight" or "kite"); tick(0.1) end
check("combat flips are not flapping", not saw("task flapping"))
for i = 1, 6 do tick_task("plate"); tick(1) ; tick_task("to_exit"); tick(1) end
check("slow alternation is not flapping", not saw("task flapping"))
tick_task("nonsense_task"); tick_task("fight"); tick_task("nonsense_task")
local nun = 0
for _, l in ipairs(printed) do if l:find("no status label for nonsense_task", 1, true) then nun = nun + 1 end end
check("unknown task reported once", nun == 1, nun)
tick_task("fight")

-- ---------- post-gate harvest ----------
local peers, rpeers = {}, {}
plates.ally_info = function() return peers, rpeers end
local enemies = {}
fight.enemies = function() return enemies end
local combat_calls = 0
combat_step = function() combat_calls = combat_calls + 1 return true end
local pickup = nil
nearest_pickup = function() return pickup and pickup.e, pickup end
plates.approach_pickup = function() return true end
side.scan_pickups_and_hazards = function() return {} end
walk_to = function() end
path_length = function(a, b) return (a - b and math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)) end
local exit_goal = Vector(2000, 0, 0)
local function H() return sready.post_gate_harvest(HERO, Entity.GetAbsOrigin(HERO), exit_goal) end
local function new_stage() run.stage_start_at = GAME_TIME; run.harvest = nil; run.encounter = ""; run.in_airlock = false; run.in_vestibule = nil end
GAME_TIME = 1000
new_stage()
check("harvest: empty arena waits for drops", H() == true)
tick(1.3)
check("harvest: empty arena then leaves", H() == false and run.harvest.over == true)
check("harvest: stays decided", H() == false)
new_stage()
pickup = {e = {}, pos = Vector(100, 0, 0), idx = 5}
check("harvest: walks to loot", H() == true and run.task == "pickup")
pickup = nil
new_stage()
enemies = {{x = 300, y = 0, weight = 1}}
combat_calls = 0
check("harvest: fights a light crowd", H() == true and combat_calls == 1)
enemies = {}
for i = 1, 40 do enemies[#enemies + 1] = {x = 100, y = 0, weight = 3} end
check("harvest: leaves a crowd too big", H() == false and run.harvest.over)
enemies = {}
new_stage()
HERO.hp = 300
check("harvest: low HP leaves", H() == false)
HERO.hp = 1000
new_stage()
enemies = {{x = 300, y = 0, weight = 1}}
check("harvest: active", H() == true)
tick(18.5)
check("harvest: time cap", H() == false)
new_stage()
peers, rpeers = {{}, {}}, {{}, {}}
check("harvest: team on the plate, first 6s ok", H() == true)
tick(6.5)
check("harvest: team waited 6s -> leave", H() == false)
peers, rpeers = {}, {}
new_stage()
run.encounter = "bonus_rolling_globe"
check("harvest: skipped on bonus stages", H() == false)
new_stage()
ui.harvest.value = false
check("harvest: switch off", H() == false)
ui.harvest.value = true
new_stage()
run.harvest = {key = -1, since = 0, over = true}
check("harvest: a new stage re-arms it", H() == true)
-- enemies far from the exit are not chased
new_stage()
enemies = {{x = -5000, y = 0, weight = 1}}
combat_calls = 0
H()
check("harvest: ignores mobs far from the exit", combat_calls == 0)
enemies = {}

-- ---------- stack & burst: moving half ----------
local ult = {name = "generic_ultimate_dc"}
local have_ult = true
fight.stack_spell = function() if have_ult then return ult, 300, "unit", 600 end return nil end
local moves, orders, fsteps = {}, {}, 0
move_to = function(p) moves[#moves + 1] = p end
order = function(kind) orders[#orders + 1] = kind end
fight_step = function() fsteps = fsteps + 1 return false end
local function creep(x, y, extra)
	local u = {x = x, y = y, vx = 0, vy = 0, weight = 1, hull = 24, ranged = false, threat = 1, reach = 150}
	for k, v in pairs(extra or {}) do u[k] = v end
	return u
end
local ring = {}
for k = 0, 5 do ring[#ring + 1] = creep(450 + math.cos(k * math.pi / 3) * 400, math.sin(k * math.pi / 3) * 400) end
check("precondition: ring is not a ready pack", threat.stacks(ring, 300, 0, 1)[1].hits < 4)
HERO.x, HERO.y, HERO.hp = 0, 0, 1000
GAME_TIME = 5000
run.gather, run.gather_next = nil, nil
local r = stack_step(HERO, ring, 1.0, false)
check("stack: starts pulling", r == true and run.gather and run.gather.phase == "pull")
check("stack: runs away from the crowd", moves[1] and moves[1].x < -200, moves[1] and moves[1].x)
check("stack: status", run.task == "gather" and run.detail == S.gather_phase.pull)
check("stack: quick spells still tried on the run", fsteps >= 1)
tick(1.2)
r = stack_step(HERO, ring, 1.0, false)
check("stack: collapses after pull_time", r == true and run.gather.phase == "collapse")
check("stack: holds position once", #orders == 1 and orders[1] == ORDER.DOTA_UNIT_ORDER_HOLD_POSITION)
tick(0.2)
stack_step(HERO, ring, 1.0, false)
check("stack: hold not re-sent", #orders == 1)
tick(1.0)
r = stack_step(HERO, ring, 1.0, false)
check("stack: ends after collapse_time", r == false and run.gather == nil and run.gather_next ~= nil)
check("stack: cooldown", stack_step(HERO, ring, 1.0, false) == false and run.gather == nil)
tick(9)
check("stack: after cooldown can gather again", stack_step(HERO, ring, 1.0, false) == true)
have_ult = false
check("stack: ult cast ends the gather", stack_step(HERO, ring, 1.0, false) == false and run.gather == nil)
have_ult = true
run.gather_next = nil
local tight = {}
for k = 1, 6 do tight[#tight + 1] = creep(400 + k * 10, k * 10) end
check("stack: no run when already tight", stack_step(HERO, tight, 1.0, false) == false and run.gather == nil)
local boss = {creep(500, 0, {big = true})}
for _, u in ipairs(ring) do boss[#boss + 1] = u end
check("stack: no run with a boss", stack_step(HERO, boss, 1.0, false) == false)
local ranged = {}
for _, u in ipairs(ring) do ranged[#ranged + 1] = creep(u.x, u.y, {ranged = true}) end
check("stack: no run against ranged", stack_step(HERO, ranged, 1.0, false) == false)
check("stack: no run when hurt", stack_step(HERO, ring, 0.4, false) == false)
check("stack: never during exit rush", stack_step(HERO, ring, 1.0, true) == false)
ui.stack.value = false
check("stack: switch off", stack_step(HERO, ring, 1.0, false) == false and fight.STACK.enabled == false)
ui.stack.value = true
check("stack: switch syncs the cast gate", (stack_step(HERO, {}, 1.0, false) or true) and fight.STACK.enabled == true)
check("stack: hold_max from TUNE", fight.STACK.hold_max == TUNE.stack.cast_hold_max)
-- Venomancer's plague has its own rule: only a pack of 10 is worth gathering
fight.stack_need = function(a) return a.name:find("noxious_plague", 1, true) and 10 or nil end
local plague = {name = "venomancer_noxious_plague_dc"}
fight.stack_spell = function() return plague, 300, "unit", 600 end
run.gather, run.gather_next = nil, nil
check("plague: no gather for 6", stack_step(HERO, ring, 1.0, false) == false and run.gather == nil)
local big_ring = {}
for k = 0, 11 do big_ring[#big_ring + 1] = creep(450 + math.cos(k * math.pi / 6) * 420, math.sin(k * math.pi / 6) * 420) end
check("plague: gathers 12 spread out", stack_step(HERO, big_ring, 1.0, false) == true and run.gather ~= nil)
run.gather, run.gather_next = nil, nil
fight.stack_spell = function() if have_ult then return ult, 300, "unit", 600 end return nil end
fight.stack_need = function() return nil end

-- abort mid-gather when hurt
run.gather, run.gather_next = nil, nil
check("stack: starts again", stack_step(HERO, ring, 1.0, false) == true and run.gather ~= nil)
check("stack: aborts when HP drops", stack_step(HERO, ring, 0.35, false) == false and run.gather == nil)
-- abort when a hazard lands on us
run.gather_next = nil
stack_step(HERO, ring, 1.0, false)
local saved_d = shared.danger_at
shared.danger_at = function() return 1 end
check("stack: aborts in a hazard", stack_step(HERO, ring, 1.0, false) == false and run.gather == nil)
shared.danger_at = saved_d
-- the clock going back (new match) clears stale timers
run.gather_next = GAME_TIME + 5000
check("stack: stale cooldown from an old match ignored", stack_step(HERO, ring, 1.0, false) == true)
run.gather.started = GAME_TIME + 100
stack_step(HERO, ring, 1.0, false)
check("stack: stale gather from an old match dropped", run.gather == nil or run.gather.started <= GAME_TIME)
-- game end clears everything keyed on game time
run.gather_next, run.task_log, run.threat_report_at = 123, {1}, 456
selfplay.OnGameEnd()
check("OnGameEnd clears new timers", run.gather_next == nil and run.task_log == nil and run.threat_report_at == nil)
check("task_age never negative", (function() run.task_since = GAME_TIME + 50 local a = task_age() run.task_since = nil return a == 0 end)())

-- ---------- run log: game logic reports into the match file ----------
RUNLOG.enabled = function() return true end
RUNLOG.begin({hero = "test"})
gate.reset("rl", true)
gate.open("rl: test gate")
new_stage()
enemies, peers, rpeers, pickup = {}, {}, {}, nil
H(); tick(1.3); H()
run.gather, run.gather_next = nil, nil
ui.stack.value = true
have_ult = true
stack_step(HERO, ring, 1.0, false)
local rl_name
for l in (CONFIG_STORE["dc_runlog/files"] or ""):gmatch("[^\n]+") do rl_name = l end
RUNLOG.finish({})
local rl_text = FS[RUNLOG.dir .. rl_name] or ""
check("runlog: stage event", rl_text:find('"t":"stage"', 1, true) ~= nil)
check("runlog: gate event with its cause", rl_text:find('"why":"rl: test gate"', 1, true) ~= nil)
check("runlog: harvest event with its reason", rl_text:find('"t":"harvest"', 1, true) and rl_text:find('"why":"arena clear"', 1, true))
check("runlog: stack pull event", rl_text:find('"phase":"pull"', 1, true) ~= nil)
run.gather = nil

-- ---------- HUD probe (scouting stars and lives) ----------
local function panel(id, classes, kids, text)
	return {GetID = function() return id end, GetClassList = function() return classes or {} end,
		GetText = function() return text end, IsVisible = function() return true end,
		GetChildCount = function() return #(kids or {}) end, GetChild = function(_, i) return (kids or {})[i + 1] end}
end
local stars_panel = panel("StageStars", {"StarsEarned2"}, {panel("Star1", {"StarFilled"}), panel("Star2", {"StarFilled"}), panel("Star3", {"StarEmpty"})})
local hud_root = panel("DarkCarnivalGameHUD", {}, {panel("Top", {}, {stars_panel, panel("LivesLabel", {"Lives"}, {}, "x3")}), panel("Junk", {"Other"})})
hud_panel = function(id) if id == "DarkCarnivalGameHUD" then return hud_root end end
local GM = {id = 999}
Entities.GetAll = function() return {GM} end
Entities.Contains = function(e) return e == GM end
Entity.GetClassName = function(e) return e == GM and "CDOTA_DarkCarnival_GameMode" or "" end
Entity.GetField = function(e, f) if e ~= GM then return nil end if f == "m_nLives" then return 3 end if f == "m_nCurrentRoundNumber" then return 7 end return nil end
NPC.GetModifiers = function() return {"mod_life"} end
Modifier.GetName = function(m) return m == "mod_life" and "modifier_dark_carnival_extra_life" or "" end
Modifier.GetStackCount = function() return 2 end
run.gamemode, run.probe_sig = nil, nil
__world.gen = __world.gen + 1
RUNLOG.begin({hero = "probe"})
gate.probe("test")
gate.probe("test again")
local p_name
for l in (CONFIG_STORE["dc_runlog/files"] or ""):gmatch("[^\n]+") do p_name = l end
RUNLOG.finish({})
local ptext = FS[RUNLOG.dir .. p_name] or ""
check("probe: star panels found", ptext:find('"id":"Star3"', 1, true) and ptext:find('"StarEmpty"', 1, true), ptext:sub(1, 300))
check("probe: lives label text", ptext:find('"text":"x3"', 1, true) ~= nil)
check("probe: panel path", ptext:find('"/DarkCarnivalGameHUD/Top/StageStars"', 1, true) ~= nil)
check("probe: unrelated panels skipped", not ptext:find('"Junk"', 1, true))
check("probe: game mode fields", ptext:find('"m_nLives":3', 1, true) and ptext:find('"m_nCurrentRoundNumber":7', 1, true))
check("probe: hero modifiers", ptext:find('"modifier_dark_carnival_extra_life"', 1, true) and ptext:find('"stacks":2', 1, true))
check("probe: an unchanged probe is logged short", ptext:find('"same":true', 1, true) ~= nil)
RUNLOG.begin({hero = "probe2"})
gate.probe("no hud")
hud_panel = function() return nil end
run.probe_sig = nil
check("probe: no HUD, no game mode -> no error", pcall(gate.probe, "empty"))
RUNLOG.finish({})

-- ---------- lives row and round summary ----------
local function finder(p)
	p.FindChildTraverse = function(self, id)
		local function walk(q)
			if q.GetID() == id then return q end
			for i = 0, q.GetChildCount() - 1 do
				local r = walk(q.GetChild(q, i))
				if r then return r end
			end
		end
		for i = 0, self.GetChildCount() - 1 do
			local r = walk(self.GetChild(self, i))
			if r then return r end
		end
	end
	return p
end
local lives_row = panel("LivesHearts", {"PlayerLives"}, {panel("", {"LifeHeart"}, {panel("", {"LivesIcon"})}), panel("", {"LifeHeart"}), panel("", {"Missing", "LifeHeart"})})
local portraits = finder(panel("PlayerPortraits", {}, {lives_row}))
local shop_row = panel("LivesHearts", {"ShopLivesHeartsRow"}, {panel("", {"ShopLifeHeart"}), panel("", {"ShopLifeHeart"})})
local star_row = panel("MainRow0", {"SummaryRow"}, {panel("RowLabel", {}, {}, "Убито врагов"),
	panel("RowStars", {"SummaryRowStars"}, {panel("Star0", {"SummaryStar", "Achieved"}), panel("Star1", {"SummaryStar", "Achieved"}), panel("Star2", {"SummaryStar"})})})
local summary = panel("RoundSummary", {}, {panel("MainRowsContainer", {}, {star_row})})
local round_done = true
local game_root = panel("DarkCarnivalGameHUD", {}, {})
game_root.HasClass = function(_, c) return c == "RoundComplete" and round_done end
hud_panel = function(id)
	if id == "LivesHearts" then return shop_row elseif id == "PlayerPortraits" then return portraits
	elseif id == "RoundSummary" then return summary elseif id == "DarkCarnivalGameHUD" then return game_root end
end
local lv = gate.read_lives()
check("lives: the portrait row, not the shop's; the Missing one spotted", lv and lv.hearts == 3 and lv.spent == 1, lv and (lv.hearts .. "/" .. lv.spent))
check("lives: classes seen are kept", lv and lv.kinds and lv.kinds["Missing LifeHeart"] == 1)
check("dump: whole subtree with depth", #gate.dump(lives_row, 40) == 5 and gate.dump(lives_row, 40)[2].d == 1)
RUNLOG.begin({hero = "summary"})
run.summary_seen, run.summary_due = false, nil
GAME_TIME = 8000
gate.read_summary()
check("round summary: waits for the rows to animate in", run.summary_seen == false)
GAME_TIME = 8003
gate.read_summary()
gate.read_summary() -- still showing: logged once
local sum_name
for l in (CONFIG_STORE["dc_runlog/files"] or ""):gmatch("[^\n]+") do sum_name = l end
RUNLOG.finish({})
local sum_text = FS[RUNLOG.dir .. sum_name] or ""
check("round summary: logged once per showing", select(2, sum_text:gsub('"t":"round_summary"', "")) == 1)
check("round summary: stars per row with their label", sum_text:find('"earned":2', 1, true) and sum_text:find('"stars":3', 1, true)
	and sum_text:find("Убито врагов", 1, true), sum_text:sub(1, 300))
round_done = false
gate.read_summary()
check("round summary: re-armed when it hides", run.summary_seen == false)
hud_panel = function() return nil end
check("lives: no row, no reading", gate.read_lives() == nil)

-- ---------- stage summary ----------
NPC.GetItemByIndex = function(h, i) if i == 0 then return {name = "item_wind_waker"} end end
NPC.GetCurrentLevel = function() return 12 end
RUNLOG.begin({hero = "stages"})
GAME_TIME = 9000
run.stage_stats = nil
run.encounter = "combat_6_previous"
gate.stage_turn()
run.encounter = "combat_7_broodmother" -- the new stage's name comes in after its turn
gate.seen_encounter()
run.task_committed, run.task_since = "fight", GAME_TIME
GAME_TIME = 9030
set_task("to_exit") task_commit()
run.stage_stats.deaths = 2
RUNLOG.hurt("broodmother/spawn", 400)
GAME_TIME = 9080
run.encounter = "combat_8_jester_archers"
gate.stage_turn()
GAME_TIME = 9080.2
gate.stage_turn() -- the same stage announced again 0.2 s later
local sname
for l in (CONFIG_STORE["dc_runlog/files"] or ""):gmatch("[^\n]+") do sname = l end
RUNLOG.finish({})
local stext = FS[RUNLOG.dir .. sname] or ""
local n_end = select(2, stext:gsub('"t":"stage_end"', ""))
check("stage_end: one per stage, the repeat ignored", n_end == 1, n_end)
check("stage_end: duration, deaths, level, items", stext:find('"enc":"combat_7_broodmother"', 1, true) and stext:find('"deaths":2', 1, true)
	and stext:find('"level":12', 1, true) and stext:find('"item_wind_waker"', 1, true), stext:sub(1, 400))
check("stage_end: seconds per task", stext:find('"fight":30', 1, true) ~= nil)
check("stage_end: damage by source", stext:find('"src":"broodmother/spawn"', 1, true) ~= nil)
-- boss/fight label changes are one fight, not flapping
printed = {}
run.flap_logged_at = 0
for i = 1, 20 do tick_task(i % 2 == 0 and "boss" or "fight"); tick(0.2) end
check("boss <-> fight is not flapping", not saw("task flapping"))

-- ---------- leaving the match closes the log (no OnGameEnd after a fast leave) ----------
CONFIG_STORE["dc_runlog/queue"] = ""
RUNLOG.begin({hero = "left_test"})
local lname
for l in (CONFIG_STORE["dc_runlog/files"] or ""):gmatch("[^\n]+") do lname = l end
run.left_at = nil
selfplay.OnUpdateEx() -- not in a match (the mock Engine says so): the grace starts
check("leave: not closed at once (reconnect grace)", RUNLOG.active())
run.left_at = os.clock() - 25
selfplay.OnUpdateEx()
check("leave: closed after the grace", not RUNLOG.active())
check("leave: queued for upload", (CONFIG_STORE["dc_runlog/queue"] or ""):find(lname, 1, true) ~= nil)
check("leave: match_end says why", (FS[RUNLOG.dir .. lname] or ""):find('"reason":"left"', 1, true) ~= nil)

-- ---------- stepping out of a hazard ----------
local esc = {}
order = function(kind, _, pos, _, skip) esc[#esc + 1] = {kind = kind, pos = pos, skip = skip} end
local real_escape, real_enemies = threat.escape, fight.enemies
local zone_out
threat.escape = function(_, x, y, ok) if zone_out and ok(zone_out.x, zone_out.y) then return zone_out.x, zone_out.y end end
fight.enemies = function() return {} end
NPC.IsStunned = function() return false end
NPC.IsRunning = function() return false end
HERO.x, HERO.y = 0, 0
run.encounter, run.task, run.last_move = "combat_7_pie_catapults", "fight", nil
zone_out = nil
check("escape: nothing to do outside zones", spot.escape(HERO) == false and #esc == 0)
zone_out = {x = 300, y = 0}
check("escape: steps out", spot.escape(HERO) == true and run.task == "evade_zone")
check("escape: a plain move the hazard clip leaves alone", esc[1] and esc[1].kind == ORDER.DOTA_UNIT_ORDER_MOVE_TO_POSITION
	and esc[1].skip == true and esc[1].pos.x == 300)
NPC.IsRunning = function() return true end
spot.escape(HERO)
check("escape: the same move isn't re-sent while running", #esc == 1)
run.task = "sideshow"
check("escape: not in minigames", spot.escape(HERO) == false)
run.task, run.encounter = "fight", "bonus_tight_rope"
check("escape: not on the tight rope", spot.escape(HERO) == false)
run.encounter = "combat_15_cogliacci"
spot.active = true
spot.point_inside = function(x) return x < 200 end
check("escape: never out of the spotlight", spot.escape(HERO) == false)
spot.active = false
threat.escape, fight.enemies = real_escape, real_enemies

-- ---------- damage coming in ----------
HERO.hp, HERO.maxhp = 900, 1000
GAME_TIME = 7000
check("under fire: not when nothing hits", spot.under_fire(HERO) == false)
threat.took(300)
check("under fire: 300 in 2 s is 225 in the next 1.5 s, past 20% of max", spot.under_fire(HERO) == true)
tick(3)
check("under fire: over once the hits stop", spot.under_fire(HERO) == false)
HERO.hp = 1000

-- ---------- profiles ----------
check("profile: Balanced by default", ui.profile:Get() == 1)
check("profile: Balanced fights carefully (old default)", DC_COMBAT.careful() == true)
apply_profile(2)
check("profile Farm: thresholds", TUNE.harvest.hp_stop == 0.30 and TUNE.stack.min_units == 4 and TUNE.boss_coins.window == 14)
check("profile Farm: cast gate follows", fight.STACK.hold_max == 3.5)
ui.profile.value = 2
check("profile Farm: aggressive combat", DC_COMBAT.careful() == false)
apply_profile(0)
check("profile Careful: thresholds", TUNE.harvest.hp_stop == 0.55 and TUNE.stack.min_units == 6 and TUNE.harvest.loot_radius == 1800)
check("profile Careful: untouched fields back to base", TUNE.boss_coins.window == 9.5 and TUNE.boss_coins.radius == 2200)
apply_profile(1)
check("profile Balanced: everything back to base", TUNE.harvest.hp_stop == 0.40 and TUNE.stack.min_units == 5
	and TUNE.stack.cast_hold_max == 3.0 and fight.STACK.hold_max == 3.0 and TUNE.kite_ahead == 0.35)
ui.profile.value = 2
run.profile = 1
selfplay.OnUpdate()
check("profile: a menu change is picked up on the next tick", run.profile == 2 and TUNE.harvest.hp_stop == 0.30)
ui.profile.value = 1
selfplay.OnUpdate()
check("profile: and back", run.profile == 1 and TUNE.harvest.hp_stop == 0.40)

_G.print = real_print
real_print(string.format("SELFPLAY TESTS: %d passed, %d failed", passes, fails))
FAILS = (FAILS or 0) + fails
end)()
