--#region State
local TAG = "dc_selfplay"
local ORDER = Enum.UnitOrder
local ISSUER = Enum.PlayerOrderIssuer.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY
local NPC_PREFIX = "npc_dota_dark_carnival_funhouse_event_npc_"
local SHOPKEEPER = NPC_PREFIX .. "funhouse_shopkeeper"
local PLATE = "modifier_dark_carnival_pressure_plate_standing"

local run = {
	on = false,
	task = "off", detail = nil,
	next_think = 0, next_order = 0, last_move = nil,
	-- server events
	arrow = nil, hints = {}, dialog = nil,
	-- airlock bookkeeping, reset when a stage starts
	talked = {}, visits = {}, train_blocked = {}, plate_try = 0, plate_spot = nil, plate_since = 0, airlock = nil,
	old_npcs = {}, old_airlocks = {}, old_npc_pts = {}, old_al_pts = {},
	bad_airlocks = {}, entry_airlocks = {}, bad_airlock_npcs = {}, cur_airlock_seen = {npcs = {}, als = {}},
	-- read from the hud
	objectives = {}, in_airlock = false, encounter = "",
}

local function now()
	return GameRules.GetGameTime()
end

-- Tunables of the stage-exit logic in one place (seconds, Hammer units, HP as a 0..1 fraction).
-- Values are the ones the code used inline before; change them here, not at the call sites.
local TUNE = {
	-- post-gate clear & loot (sready.post_gate_harvest); its time cap is the "Clear Time Limit" slider
	harvest = {
		hp_stop = 0.40,         -- below this HP stop clearing and leave
		team_wait = 6,          -- everyone else on the exit plate this long -> leave
		clock_margin = 8,       -- a running clock must still cover the walk out plus this
		enemy_radius = 1300,    -- mobs fought around the hero...
		enemy_exit_leash = 3200, -- ...unless they are farther than this from the exit
		crowd_mult = 1.5,       -- crowd weight > engage_limit * this -> leave
		crowd_mult_hurt = 1.0,  -- the same under 60% HP
		loot_radius = 1800,
		loot_settle = 1.2,      -- after the last kill, wait this long for drops to land
	},
	-- boss coin sweep right after the kill (Loot Boss Coins)
	boss_coins = {window = 9.5, radius = 2200, hp_min = 0.25},
	-- coin pickup after a sideshow round
	post_round_loot = {window = 5.5, radius = 1500, hp_min = 0.35, enemy_radius = 550},
	-- Stack & Burst: pulling a pack together for a ready AoE ultimate (fight.STACK gates the cast)
	stack = {
		scan = 900,         -- enemies this close count toward the pack
		min_units = 5,      -- fewer than this is not worth running for
		melee_share = 0.6,  -- at least this share must be melee chasers (ranged mobs don't bunch)
		hp_min = 0.50,      -- below this HP the hero doesn't play games with a crowd
		hp_abort = 0.40,    -- a gather already running is dropped below this
		pull_dist = 320,    -- how far to run so the chasers pile up behind
		pull_time = 1.1,
		collapse_time = 0.9, -- standing still while they close in
		cooldown = 8,       -- before the next gather
		cast_hold_max = 3.0, -- how long a ready ult may wait for the pack (fight.STACK.hold_max)
	},
	-- health judged by where the damage coming in takes it (threat.health_ahead); at low_hp with
	-- enemies around the hero breaks off and keeps away until recover_hp or recover_max seconds
	danger = {low_hp = 0.30, recover_hp = 0.50, recover_max = 8},
	-- enemy positions are judged this far ahead when picking where to stand while kiting
	kite_ahead = 0.35,
	-- running for an open exit
	rush = {
		lane_clear = 3.5,       -- threat along the path at or under this counts as clear
		camp_radius = 330, camp_threat = 5.0, camp_hp = 0.55, -- a clump at the door with HP under camp_hp
		camp_crowd = 12.5,      -- ...or a clump this big whatever the HP (20 mobs killed a full-HP hero at a door)
		boss_done_hp = 0.34, lane_hp = 0.32, near_hp = 0.28, mid_hp = 0.36, late_hp = 0.32,
		near = 860, mid = 2200, far = 4200, -- path length to the exit
		late_after = 2.5,       -- seconds into the rush before committing anyway
	},
}

-- Profiles (menu: General > Profile) rewrite parts of TUNE; Balanced is TUNE as written above.
-- Careful and Balanced fight in the careful style (the old "Combat Style" default); Farm fights
-- aggressively (DC_COMBAT.careful, set in the menu).
local PROFILES = {
	[0] = { -- Careful
		harvest = {hp_stop = 0.55, crowd_mult = 1.1, crowd_mult_hurt = 0.8},
		stack = {min_units = 6, hp_min = 0.65, hp_abort = 0.50, cast_hold_max = 2.0},
		boss_coins = {hp_min = 0.40},
		post_round_loot = {hp_min = 0.50},
		danger = {low_hp = 0.38, recover_hp = 0.60},
	},
	[1] = {}, -- Balanced
	[2] = { -- Farm
		harvest = {hp_stop = 0.30, crowd_mult = 2.0, crowd_mult_hurt = 1.3, loot_radius = 2400, loot_settle = 1.8},
		stack = {min_units = 4, hp_min = 0.40, hp_abort = 0.30, cast_hold_max = 3.5},
		boss_coins = {window = 14, radius = 2800, hp_min = 0.20},
		post_round_loot = {window = 8, radius = 2000},
		danger = {low_hp = 0.26, recover_hp = 0.45},
	},
}
local TUNE_BASE = {}
for section, v in pairs(TUNE) do
	if type(v) == "table" then
		TUNE_BASE[section] = {}
		for k, x in pairs(v) do TUNE_BASE[section][k] = x end
	else
		TUNE_BASE[section] = v
	end
end

local function apply_profile(p)
	for section, v in pairs(TUNE_BASE) do
		if type(v) == "table" then
			for k, x in pairs(v) do TUNE[section][k] = x end
		else
			TUNE[section] = v
		end
	end
	for section, over in pairs(PROFILES[p] or {}) do
		for k, x in pairs(over) do TUNE[section][k] = x end
	end
	fight.STACK.hold_max = TUNE.stack.cast_hold_max
	run.profile = p
end

local function in_mode()
	return Engine.IsInGame() and Engine.GetLevelNameShort() == "camp"
end

local function log(...)
	if not ui.debug:Get() then return end
	local parts = {"[SelfPlay]", string.format("%.1f", GameRules.GetGameTime())}
	for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
	print(table.concat(parts, " "))
end

-- Task state machine. Code announces what it is doing with set_task, often several times within
-- one tick (combat_step says "fight", then a later branch says "gather"); only the task a tick
-- ends on is a state. task_commit() runs once at the end of every tick and records the change:
--   run.task_since   when the current state began (task_age() below)
--   run.task_log     the last TASK_LOG_N transitions {from, to, detail, at, held} for diagnosis
-- Fast back-and-forth between two states (the classic "bot jitters in place") is logged as flapping.
-- The states are the keys of S.state (the status-pill labels); anything else is reported once.
local TASK_LOG_N = 16
local FLAP_WINDOW, FLAP_COUNT = 3.0, 6
-- labels of the same fight: switching between them is not flapping
local COMBAT_TASKS = {fight = true, approach = true, evade = true, kite = true, boss = true, arena = true, hunt = true,
	pull = true, cornered = true, breakout = true, gather = true, evade_zone = true}

local function task_age()
	return math.max(0, now() - (run.task_since or now()))
end

local function set_task(task, detail)
	if task ~= run.task or detail ~= run.detail then
		if S.state[task] == nil then
			run.task_unknown = run.task_unknown or {}
			if not run.task_unknown[task] then
				run.task_unknown[task] = true
				log("task: no status label for", task)
			end
		end
		local t_now = now()
		local is_combat_flip = (task == "fight" or task == "approach" or task == "evade" or task == "kite")
			and (run.task == "fight" or run.task == "approach" or run.task == "evade" or run.task == "kite")
		if not is_combat_flip or (t_now - (run.last_cflip_log or 0)) >= 0.85 then
			log("task", task, detail or "")
			if is_combat_flip then run.last_cflip_log = t_now end
		end
	end
	run.task, run.detail = task, detail
end

local function task_commit()
	local task = run.task
	if task == run.task_committed then return end
	local t_now = now()
	local held = math.max(0, t_now - (run.task_since or t_now))
	if run.stage_stats and run.task_committed then
		local tt = run.stage_stats.tasks
		tt[run.task_committed] = (tt[run.task_committed] or 0) + held
	end
	local tl = run.task_log or {}
	run.task_log = tl
	tl[#tl + 1] = {from = run.task_committed, to = task, detail = run.detail, at = t_now, held = held}
	if #tl > TASK_LOG_N then table.remove(tl, 1) end
	run.task_committed, run.task_since = task, t_now
	-- flapping: the last FLAP_COUNT transitions all inside FLAP_WINDOW and bouncing between two states
	local first = tl[#tl - FLAP_COUNT + 1]
	if run.flap_logged_at and run.flap_logged_at - t_now > 5 then run.flap_logged_at = nil end
	if first and t_now - first.at <= FLAP_WINDOW and t_now >= (run.flap_logged_at or 0) then
		local a, b = tl[#tl].to, tl[#tl].from
		for i = #tl - FLAP_COUNT + 1, #tl do
			local e = tl[i]
			if not ((e.from == a and e.to == b) or (e.from == b and e.to == a)) then return end
		end
		if COMBAT_TASKS[a] and COMBAT_TASKS[b] then return end
		run.flap_logged_at = t_now + 5
		RUNLOG.event("flap", {a = a, b = b})
		log(string.format("task flapping: %s <-> %s (%d switches in %.1fs)", tostring(a), tostring(b), FLAP_COUNT, t_now - first.at))
	end
end

--#region External Dodger Coordination (Umbrella built-in dodger)
local ext = {
	own_tags = {dc_selfplay = true, dc_combo = true, dc_sniper = true, dc_dodger = true, dc_helper = true},
	yield_orders = {},
	move_orders = {},
	block_orders = {},
	cast_orders = {},
	ctrl_states = {},
	seen_logs = {},
	cb_hits = 0,
	own_added_seen = false,
	sent_pending = false,
	sent_confirmed = false,
	sent_at = 0,
	sent_kind = nil,
	block_cd = 0,
	reason = nil,
	target_pos = nil,
	target_started = 0,
	target_dist0 = 0,
	target_max_until = 0,
	prev_tpos_d = nil,
	stall_ticks = 0,
	last_trigger = -10,
	last_ext_cast = -10,
	last_manual_prep = -10,
	last_manual_order = nil,
	last_cmd = nil,
	prev_pos = nil,
	prev_t = -10,
	prev_dx = 0,
	prev_dy = 0,
	kin_streak = 0,
	kin_dir_x = 0,
	kin_dir_y = 0,
	kin_max_until = 0,
	umb_checked = false,
	umb_main = nil,
	umb_dodge = nil,
	umb_next_poll = 0,
	umb_warn_cached = false,
	umb_warn_logged = false,
	cb_dodger_next = 0,
	cb_dodger_state = nil, -- nil = CallbacksManager unavailable, true/false = "dodger" identifier present
	last_ds_all = 0,
	ds_mine_logged = false,
	ignore_until = 0,
	stuck_pos = nil,
	stuck_since = 0,
	-- Auto-leave & safe-to-leave session state (attached here to stay well below Lua's 200-local limit)
	leave_seen_allies = {},
	leave_dc_since = {},
	leave_start_t = nil,
	leave_countdown_at = nil,
	leave_next_poll = 0,
	leave_dc_cooldown = 0,
	leave_dash_until = 0,
	leave_dash_started = 0,
	leave_dash_next = 0,
	leave_dash_gc_sent = false,
	leave_dash_safe_gc = false,
	sess_safe = false,
	sess_safe_reason = nil,
	sess_want_leave = false,
	sess_was_dc = false,
	sess_next_tick = 0,
	sess_next_leave = 0,
	sess_next_press = 0,
	sess_next_reconn = 0,
	sess_reconn_tries = 0,
	sess_leave_since = nil,
	sess_idle_since = nil,
	sess_status = nil,
}

do
	local function add_orders(dst, names)
		for _, k in ipairs(names) do
			local v = ORDER[k]
			if v ~= nil then dst[v] = true end
		end
	end
	add_orders(ext.yield_orders, {
		"DOTA_UNIT_ORDER_MOVE_TO_POSITION", "DOTA_UNIT_ORDER_MOVE_TO_TARGET",
		"DOTA_UNIT_ORDER_MOVE_TO_DIRECTION", "DOTA_UNIT_ORDER_ATTACK_MOVE",
		"DOTA_UNIT_ORDER_HOLD_POSITION", "DOTA_UNIT_ORDER_STOP",
		"DOTA_UNIT_ORDER_CAST_POSITION", "DOTA_UNIT_ORDER_CAST_TARGET",
		"DOTA_UNIT_ORDER_CAST_NO_TARGET", "DOTA_UNIT_ORDER_CAST_TOGGLE",
	})
	add_orders(ext.move_orders, {
		"DOTA_UNIT_ORDER_MOVE_TO_POSITION", "DOTA_UNIT_ORDER_MOVE_TO_TARGET",
		"DOTA_UNIT_ORDER_MOVE_TO_DIRECTION", "DOTA_UNIT_ORDER_HOLD_POSITION",
		"DOTA_UNIT_ORDER_STOP",
	})
	-- Never include MOVE_TO_TARGET here: NPC/shop/chest right-clicks frequently lag slightly
	-- and must not trigger fake "dodging (Umbrella)" pauses.
	add_orders(ext.block_orders, {
		"DOTA_UNIT_ORDER_MOVE_TO_POSITION",
		"DOTA_UNIT_ORDER_ATTACK_MOVE", "DOTA_UNIT_ORDER_ATTACK_TARGET",
	})
	add_orders(ext.cast_orders, {
		"DOTA_UNIT_ORDER_CAST_POSITION", "DOTA_UNIT_ORDER_CAST_TARGET",
		"DOTA_UNIT_ORDER_CAST_NO_TARGET", "DOTA_UNIT_ORDER_CAST_TOGGLE",
	})
	local ms = Enum.ModifierState
	if ms then
		for _, k in ipairs({
			"MODIFIER_STATE_HEXED", "MODIFIER_STATE_ROOTED",
			"MODIFIER_STATE_COMMAND_RESTRICTED", "MODIFIER_STATE_FEARED",
			"MODIFIER_STATE_TAUNTED", "MODIFIER_STATE_OUT_OF_GAME",
			"MODIFIER_STATE_INVULNERABLE",
		}) do
			local v = ms[k]
			if v ~= nil then ext.ctrl_states[#ext.ctrl_states + 1] = v end
		end
	end
end

function ext.mode()
	return 0
end

function ext.enabled()
	return true
end

function ext.yield_s()
	local ms = tonumber(ui.dodge_yield:Get()) or 550
	if ms < 200 then ms = 200 elseif ms > 1500 then ms = 1500 end
	return ms / 1000
end

function ext.log_once(key, msg)
	if ext.seen_logs[key] then return end
	ext.seen_logs[key] = true
	if Log and Log.Write then Log.Write("[SelfPlay] " .. msg) else print("[SelfPlay] " .. msg) end
end

local function hero_restricted(hero)
	if NPC.IsStunned(hero) or __hero_channel_like(hero) then return true end
	for _, st in ipairs(ext.ctrl_states) do
		if NPC.HasState(hero, st) then return true end
	end
	return false
end

function ext.probe_umbrella()
	if ext.umb_checked then return end
	ext.umb_checked = true
	local function find_switch(paths)
		for _, p in ipairs(paths) do
			local ok, w = pcall(Menu.Find, p[1], p[2], p[3], p[4], p[5], p[6])
			if ok and w and w.Get then return w end
		end
		return nil
	end
	ext.umb_main = find_switch({
		{"Miscellaneous", "Other", "Dark Carnival", "", "Main", "Enable Dark Carnival"},
		{"Miscellaneous", "Other", "Dark Carnival", "Main", "Main", "Enable Dark Carnival"},
		{"Miscellaneous", "Dark Carnival", "", "", "Main", "Enable Dark Carnival"},
		{"Miscellaneous", "Dark Carnival", "Main", "", "Main", "Enable Dark Carnival"},
		{"Miscellaneous", "Other", "Dark Carnival", "", "General", "Enable Dark Carnival"},
		{"Miscellaneous", "Other", "Abuse Mini Games", "Dark Carnival", "Main", "Enable Dark Carnival"},
	})
	ext.umb_dodge = find_switch({
		{"Miscellaneous", "Other", "Dark Carnival", "", "Dodger", "Enable Dodger"},
		{"Miscellaneous", "Other", "Dark Carnival", "", "Main", "Enable Dodger"},
		{"Miscellaneous", "Other", "Dark Carnival", "Main", "Dodger", "Enable Dodger"},
		{"Miscellaneous", "Dark Carnival", "", "", "Dodger", "Enable Dodger"},
		{"Miscellaneous", "Dark Carnival", "", "", "Main", "Enable Dodger"},
		{"Miscellaneous", "Dark Carnival", "Main", "", "Dodger", "Enable Dodger"},
		{"Miscellaneous", "Other", "Abuse Mini Games", "Dark Carnival", "Dodger", "Enable Dodger"},
	})
end

-- Umbrella's Dark Carnival dodger is a diff on top of the built-in "dodger" feature.
-- Poll CallbacksManager.callbacks_identifiers at most every 2.5s (67 callback slots).
function ext.running_dodger(t)
	if t < (ext.cb_dodger_next or 0) then return ext.cb_dodger_state end
	ext.cb_dodger_next = t + 2.5
	local cm = CallbacksManager
	if type(cm) ~= "table" or type(cm.callbacks_identifiers) ~= "table" then
		ext.cb_dodger_state = nil
		return nil
	end
	local ok, active = pcall(function()
		for _, slot in pairs(cm.callbacks_identifiers) do
			if type(slot) == "table" then
				if slot.dodger ~= nil or slot.dark_carnival_dodger ~= nil then
					return true
				end
				for k in pairs(slot) do
					if type(k) == "string" then
						local lk = k:lower()
						if lk:find("dodger", 1, true) and not lk:find("dc_dodger", 1, true) then
							return true
						end
					end
				end
			end
		end
		return false
	end)
	ext.cb_dodger_state = ok and active or nil
	return ext.cb_dodger_state
end

function ext.umb_warn(t)
	if not ext.enabled() then return false end
	if t < ext.umb_next_poll then return ext.umb_warn_cached end
	ext.umb_next_poll = t + 3
	ext.probe_umbrella()
	local cb_on = ext.running_dodger(t)
	local warn = false
	if ext.umb_main then
		local ok, v = pcall(ext.umb_main.Get, ext.umb_main)
		if ok and v == false then warn = true end
	end
	if ext.umb_dodge then
		local ok, v = pcall(ext.umb_dodge.Get, ext.umb_dodge)
		if ok and v == false then warn = true end
	elseif cb_on == false then
		-- Menu.Find didn't match path, but CallbacksManager confirms built-in dodger is not registered
		warn = true
	end
	if cb_on == true and not ext.umb_dodge and not warn then
		ext.log_once("umb_cb_ok", "Detected Umbrella built-in dodger via CallbacksManager (DODGER_SLEEPS sync enabled).")
	end
	ext.umb_warn_cached = warn
	if warn and not ext.umb_warn_logged then
		ext.umb_warn_logged = true
		ext.log_once("umb_off", "External dodger mode is active, but Umbrella's Dark Carnival / Dodger toggle is OFF (enable it in Miscellaneous -> Dark Carnival).")
	end
	return warn
end

function ext.trigger(src, t, order_code, target_pos, dur, is_manual, id_str, hero)
	local until_t = t + dur
	if until_t > (shared.dodge_until or 0) then shared.dodge_until = until_t end
	ext.reason = is_manual and "manual" or "ext"
	ext.last_trigger = t
	run.last_move = nil
	ext.sent_pending = false
	ext.kin_streak = 0
	if target_pos then
		local copy = Vector(target_pos.x, target_pos.y, target_pos.z or 0)
		local d0 = hero and (copy - Entity.GetAbsOrigin(hero)):Length2D() or 0
		if d0 < 20000 then
			ext.target_pos = copy
			ext.target_started = t
			ext.target_dist0 = d0
			ext.target_max_until = t + math.max(1.5, dur * 2.6)
			ext.prev_tpos_d = d0
			ext.stall_ticks = 0
		end
	elseif order_code == ORDER.DOTA_UNIT_ORDER_HOLD_POSITION or order_code == ORDER.DOTA_UNIT_ORDER_STOP or ext.cast_orders[order_code] then
		ext.target_pos = nil
		ext.prev_tpos_d = nil
		if ext.cast_orders[order_code] then ext.last_ext_cast = t end
	end
	if not is_manual then
		local key = src .. ":" .. tostring(id_str or "")
		ext.log_once(key, string.format("External dodger detected (channel=%s, id=%q, order=%s) - yielding for %.0fms",
			tostring(src), tostring(id_str or ""), tostring(order_code), dur * 1000))
	end
	log("ext_yield", src, is_manual and "manual" or (id_str ~= "" and id_str or "ext"), tostring(order_code), string.format("%.2fs", dur))
end

-- Never yield to external dodging backstage between waves or while shopping/in a dialog.
function ext.safe_no_dodge(t)
	if run.in_airlock or run.dialog ~= nil then return true end
	if t and t < (ext.ignore_until or 0) then return true end
	return false
end

function ext.clear_dodge()
	shared.dodge_until = 0
	ext.target_pos = nil
	ext.prev_tpos_d = nil
	ext.stall_ticks = 0
	ext.kin_streak = 0
	ext.kin_max_until = 0
	ext.sent_pending = false
	ext.stuck_pos = nil
	ext.stuck_since = 0
	if ext.reason ~= "manual" then ext.reason = nil end
end

function ext.on_order(src, data)
	if not ext.enabled() or not data or not in_mode() then return end
	local id = type(data.identifier) == "string" and data.identifier or ""
	if id == TAG and src == "added" then
		ext.own_added_seen = true
		ext.sent_confirmed = true
		ext.sent_pending = false
		return
	end
	if ext.own_tags[id] then return end
	local hero = Heroes.GetLocal()
	if not hero or not Entity.IsAlive(hero) then return end
	if data.npc and data.npc ~= hero then return end
	local lp = Players.GetLocal()
	if data.player and lp and data.player ~= lp then return end

	local ord = data.order
	local t = now()
	local is_manual = false
	if id == "" then
		local clicking = Input.IsKeyDown(Enum.ButtonCode.KEY_MOUSE1) or Input.IsKeyDown(Enum.ButtonCode.KEY_MOUSE2)
		if clicking or (src == "added" and t - ext.last_manual_prep < 0.09 and ord == ext.last_manual_order) then
			if src == "prep" then
				ext.last_manual_prep = t
				ext.last_manual_order = ord
			end
			if not (ui.enable:Get() and run.on and ui.yield_manual:Get()) then return end
			if not ext.yield_orders[ord] and ord ~= ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET then return end
			is_manual = true
		else
			if not ext.yield_orders[ord] then return end
		end
	else
		if not ext.yield_orders[ord] then return end
	end

	-- Backstage between waves / inside shop dialog: ignore all non-manual external orders
	-- so auxiliary scripts or stale Umbrella Dodger orders can never freeze the bot AFK.
	if not is_manual and ext.safe_no_dodge(t) then return end

	local tpos
	if (ord == ORDER.DOTA_UNIT_ORDER_MOVE_TO_POSITION or ord == ORDER.DOTA_UNIT_ORDER_ATTACK_MOVE) and data.position then
		if data.position.x ~= 0 or data.position.y ~= 0 then tpos = data.position end
	elseif ord == ORDER.DOTA_UNIT_ORDER_MOVE_TO_TARGET and data.target and Entity.IsEntity(data.target) then
		tpos = Entity.GetAbsOrigin(data.target)
	end

	if not is_manual and (id ~= "" or ext.move_orders[ord]) then
		ext.cb_hits = ext.cb_hits + 1
	end
	local dur = ext.yield_s()
	if is_manual then dur = math.max(0.55, dur) end
	ext.trigger(src, t, ord, tpos, dur, is_manual, id, hero)
end

local function ext_clear_line(from, ux, uy, z)
	local px, py = -uy, ux
	for _, step_d in ipairs({60, 120, 180}) do
		local x, y = from.x + ux * step_d, from.y + uy * step_d
		if not GridNav.IsTraversable(Vector(x, y, z)) or (shared.blocked_at and shared.blocked_at(x, y)) then
			return false
		end
		if step_d <= 120 then
			for _, side in ipairs({-32, 32}) do
				local sx, sy = x + px * side, y + py * side
				if not GridNav.IsTraversable(Vector(sx, sy, z)) or (shared.blocked_at and shared.blocked_at(sx, sy)) then
					return false
				end
			end
		end
	end
	return true
end

function ext.tick(hero, t)
	if not ext.enabled() then return end
	if not Entity.IsAlive(hero) then
		ext.prev_pos = nil
		ext.target_pos = nil
		ext.sent_pending = false
		ext.kin_streak = 0
		ext.stuck_pos = nil
		ext.stuck_since = 0
		return
	end
	local pos = Entity.GetAbsOrigin(hero)

	-- Backstage between waves or open shop/NPC dialog: immediately drop any non-manual dodger yield.
	if ext.safe_no_dodge(t) and ext.reason ~= "manual" then
		ext.clear_dodge()
		ext.prev_pos = pos
		ext.prev_t = t
		return
	end

	-- 0) Direct sync with Umbrella's built-in Dodger via DODGER_SLEEPS (DC dodger is a diff on top of it).
	-- Reacts on the exact frame Dodger fires (0ms latency) and pauses while Dodger destroys a mine.
	-- NEVER truncates Umbrella's ALL sleep: sawblades & similar lethal telegraphs get the real dodger's full control.
	-- Only triggers on rising edge during active danger (bonus room / dodge window / danger cone / enemies near).
	local ds = DODGER_SLEEPS
	if type(ds) == "table" and ext.running_dodger(t) ~= false then
		local destroying_mine = false
		if type(ds.is_destroying_mine) == "function" then
			local ok_m, dm = pcall(ds.is_destroying_mine, hero)
			destroying_mine = (ok_m and dm == true)
		end
		if destroying_mine then
			ext.trigger("dodger_mine", t, nil, nil, 0.28, false, "dodger_mine", hero)
		else
			local all_t = tonumber(ds.ALL) or 0
			local ok_gt, gt = pcall(GameRules.GetGameTime)
			gt = (ok_gt and type(gt) == "number") and gt or 0
			if all_t <= gt or all_t < (ext.last_ds_all or 0) - 5 then
				ext.last_ds_all = all_t
			elseif all_t > (ext.last_ds_all or 0) + 0.01 then
				local rem = all_t - gt
				ext.last_ds_all = all_t
				if rem > 0 and not hero_restricted(hero) then
					local in_bonus = run.encounter ~= "" and run.encounter:find("^bonus_") ~= nil
					local near_threat = in_bonus or (t < (shared.dodge_until or 0))
						or (shared.danger_at and (shared.danger_at(pos.x, pos.y) or 0) > 0)
						or #fight.enemies(hero, pos, 1600) > 0
					if near_threat then
						-- NEVER truncate Umbrella's own ALL sleep on sawblades/lethal waves: give the real dodger full control
						ext.trigger("dodger_sleep", t, nil, nil, math.min(rem + 0.05, 2.5), false, "dodger_sleep", hero)
					end
				end
			end
		end
	end

	-- 1) Detect when an external OnPrepareUnitOrders filter blocked our move/attack order.
	-- Use a generous 0.18s threshold (so normal latency doesn't false-trigger) and only during active danger
	-- (enemies nearby, Puppet King spotlight, or bonus minigame).
	if ext.sent_pending and ext.own_added_seen and not ext.sent_confirmed and t - ext.sent_at >= 0.18 then
		local age = t - ext.sent_at
		local sk = ext.sent_kind
		ext.sent_pending = false
		if age < 0.45 and t >= ext.block_cd and ext.block_orders[sk] and not hero_restricted(hero) then
			local in_bonus = run.encounter ~= "" and run.encounter:find("^bonus_") ~= nil
			local near_threat = in_bonus or (shared.danger_at and (shared.danger_at(pos.x, pos.y) or 0) > 0)
				or #fight.enemies(hero, pos, 1500) > 0
			if near_threat then
				ext.block_cd = t + 0.30
				ext.trigger("blocked", t, sk, nil, math.min(ext.yield_s(), 0.45), false, "order_blocked", hero)
			end
		end
	elseif ext.sent_pending and t - ext.sent_at >= 0.5 then
		ext.sent_pending = false
	end

	-- 2) Track active external dodge destination (extends smoothly during long dodges / Follow Spotlight)
	local dodging = t < (shared.dodge_until or 0)
	if dodging and ext.target_pos then
		local d = (ext.target_pos - pos):Length2D()
		if d > 60 and NPC.IsRunning(hero) and t < ext.target_max_until then
			if not ext.prev_tpos_d or d < ext.prev_tpos_d - 6 then
				ext.stall_ticks = 0
				local next_u = math.min(ext.target_max_until, t + 0.25)
				if next_u > (shared.dodge_until or 0) then shared.dodge_until = next_u end
			else
				ext.stall_ticks = ext.stall_ticks + 1
			end
			ext.prev_tpos_d = d
		elseif not NPC.IsRunning(hero) and t - ext.target_started >= 0.45 then
			-- Hero stopped running (arrived, blocked, or false dodge trigger): release yield quickly
			shared.dodge_until = math.min(shared.dodge_until or t, t + 0.10)
			ext.target_pos = nil
			ext.prev_tpos_d = nil
		end
	elseif not dodging then
		ext.target_pos = nil
		ext.prev_tpos_d = nil
		ext.reason = nil
		ext.kin_max_until = 0
	end

	-- 3) Kinematic fallback (catches native C++ dodgers that bypass Lua order callbacks)
	local is_phys_bonus = run.encounter ~= "" and run.encounter:find("^bonus_") ~= nil and run.encounter ~= "bonus_player_battle"
	local skip_kin = run.task == "sideshow" or is_phys_bonus or run.in_airlock
		or run.dialog ~= nil or hero_restricted(hero) or (t - ext.last_ext_cast < 0.5)
	if ext.prev_pos and not skip_kin then
		local dt = t - ext.prev_t
		if dt >= 0.06 and dt <= 0.30 then
			local dx, dy = pos.x - ext.prev_pos.x, pos.y - ext.prev_pos.y
			local step = math.sqrt(dx * dx + dy * dy)
			if step > 220 then
				-- blink / knockback / teleport
				ext.kin_streak = 0
			elseif dodging and ext.kin_max_until > t and not ext.target_pos and NPC.IsRunning(hero) and step >= 26 then
				local ux, uy = dx / step, dy / step
				if ux * ext.kin_dir_x + uy * ext.kin_dir_y > 0.65 then
					local next_u = math.min(ext.kin_max_until, t + 0.22)
					if next_u > (shared.dodge_until or 0) then shared.dodge_until = next_u end
				end
			elseif not dodging and ext.last_cmd and NPC.IsRunning(hero) and step >= 26 then
				local cmd = ext.last_cmd
				local age = t - cmd.t
				if age >= 0.14 and age <= 1.2 then
					local ux, uy = dx / step, dy / step
					local pstep = math.sqrt(ext.prev_dx * ext.prev_dx + ext.prev_dy * ext.prev_dy)
					local aligned = pstep < 10 or ((ux * ext.prev_dx + uy * ext.prev_dy) / pstep > 0.5)
					local suspect = nil
					if cmd.kind == ORDER.DOTA_UNIT_ORDER_ATTACK_TARGET and cmd.target and Entity.IsEntity(cmd.target) and Entity.IsAlive(cmd.target) then
						local tp = Entity.GetAbsOrigin(cmd.target)
						local tx, ty = tp.x - ext.prev_pos.x, tp.y - ext.prev_pos.y
						local td = math.sqrt(tx * tx + ty * ty)
						local ar = (NPC.GetAttackRange(hero) or 150) + (NPC.GetHullRadius(hero) or 24) + (NPC.GetHullRadius(cmd.target) or 24)
						if td > 1 and td <= ar + 75 and (ux * tx + uy * ty) / td < 0.25 then
							suspect = "kin_atk"
						end
					elseif ext.cb_hits == 0 and step >= 34 and cmd.pos
						and (cmd.kind == ORDER.DOTA_UNIT_ORDER_MOVE_TO_POSITION or cmd.kind == ORDER.DOTA_UNIT_ORDER_ATTACK_MOVE) then
						local tx, ty = cmd.pos.x - ext.prev_pos.x, cmd.pos.y - ext.prev_pos.y
						local td = math.sqrt(tx * tx + ty * ty)
						if td > 140 then
							local cux, cuy = tx / td, ty / td
							-- > 95 deg deviation while wide straight corridor ahead is clear
							if (ux * cux + uy * cuy) < -0.087 and ext_clear_line(ext.prev_pos, cux, cuy, pos.z) then
								suspect = "kin_move"
							end
						end
					end
					if suspect and aligned then
						ext.kin_streak = ext.kin_streak + 1
						if ext.kin_streak >= 2 then
							local dur = ext.yield_s()
							ext.kin_dir_x, ext.kin_dir_y = ux, uy
							ext.kin_max_until = t + math.max(0.85, dur * 1.6)
							ext.trigger(suspect, t, "kinematic", nil, dur, false, suspect, hero)
						end
					else
						ext.kin_streak = 0
					end
				else
					ext.kin_streak = 0
				end
			else
				ext.kin_streak = 0
			end
			ext.prev_dx, ext.prev_dy = dx, dy
		else
			ext.kin_streak = 0
			ext.prev_dx, ext.prev_dy = 0, 0
		end
	else
		ext.kin_streak = 0
	end
	ext.prev_pos = Vector(pos.x, pos.y, pos.z)
	ext.prev_t = t
end

function ext.reset()
	ext.sent_pending = false
	ext.sent_confirmed = false
	ext.sent_kind = nil
	ext.reason = nil
	ext.target_pos = nil
	ext.prev_tpos_d = nil
	ext.stall_ticks = 0
	ext.last_cmd = nil
	ext.prev_pos = nil
	ext.prev_t = -10
	ext.prev_dx, ext.prev_dy = 0, 0
	ext.kin_streak = 0
	ext.kin_max_until = 0
	ext.cb_hits = 0
	ext.own_added_seen = false
	ext.seen_logs = {}
	ext.umb_warn_logged = false
	ext.ignore_until = 0
	ext.stuck_pos = nil
	ext.stuck_since = 0
	ext.leave_seen_allies = {}
	ext.leave_dc_since = {}
	ext.leave_start_t = nil
	ext.leave_countdown_at = nil
	ext.leave_next_poll = 0
	ext.leave_dc_cooldown = 0
	shared.dodge_until = 0
end

-- Safe-to-leave chat event handler (DOTA_UM_ChatEvent = 466 & optional OnChatEvent callback).
-- Matches both numeric enum values and protobuf3 JSON enum names.
ext.SAFE_CHAT_EVENTS = {
	[21] = true, CHAT_MESSAGE_SAFE_TO_LEAVE = true,
	[40] = true, CHAT_MESSAGE_SAFE_TO_LEAVE_ABANDONER = true,
	[48] = true, CHAT_MESSAGE_SAFE_TO_LEAVE_ABANDONER_EARLY = true,
	[82] = true, CHAT_MESSAGE_CAN_QUIT_WITHOUT_ABANDON = true,
}
ext.UNSAFE_CHAT_EVENTS = {
	[83] = true, CHAT_MESSAGE_RANKED_GAME_STILL_SCORED_LEAVERS_GET_LOSS = true,
}

function ext.on_chat_event(kind)
	if kind == nil then return end
	if not in_mode() then return end
	if ext.SAFE_CHAT_EVENTS[kind] then
		if not ext.sess_safe then
			Log.Write("[SelfPlay session] Матч Safe to Leave (chat event " .. tostring(kind) .. ")")
		end
		ext.sess_safe = true
		ext.sess_safe_reason = "chat:" .. tostring(kind)
	elseif ext.UNSAFE_CHAT_EVENTS[kind] then
		-- Note: event 83 is ranked-only ("still scored"); log and ignore only outside scored PvE wait
		if ext.sess_safe then
			Log.Write("[SelfPlay session] Получено chat event 83 (still scored); снимаем флаг safe до проверки DOTAPlay")
		end
		ext.sess_safe = false
	end
end

function ext.set_session_status(text)
	if ext.sess_status == text then return end
	ext.sess_status = text
	if ui.leave_status then
		pcall(function() ui.leave_status:ForceLocalization(S.session_lbl .. text) end)
	end
end

function ext.activate_play_btn(play, id)
	if not (play and Engine and Engine.RunScript) then return false end
	local js = "(function(){var b=$('#" .. id .. "');if(b&&b.IsValid&&b.IsValid()&&b.visible!==false&&b.enabled!==false){$.DispatchEvent('Activated',b,'mouse');return;}var c=$.GetContextPanel();if(c&&c.FindChildTraverse){var p=c.FindChildTraverse('" .. id .. "');if(p&&p.IsValid&&p.IsValid()&&p.visible!==false&&p.enabled!==false){$.DispatchEvent('Activated',p,'mouse');}}})();"
	local ok = pcall(Engine.RunScript, js, play)
	return ok == true
end

function ext.confirm_safe_leave_popup(allow_abandon_btn)
	if not (Panorama and Engine and Engine.RunScript) then return end
	local ok_p, dash = pcall(Panorama.GetPanelByName, "DotaDashboard", false)
	if not (ok_p and dash) then return end
	local btn_list = allow_abandon_btn
		and '["LeaveButton","OKButton","ConfirmButton","SubmitButton","AbandonButton"]'
		or '["LeaveButton","OKButton","ConfirmButton","SubmitButton"]'
	local js = "(function(){var r=$.GetContextPanel();if(!r||!r.FindChildTraverse)return;var pm=r.FindChildTraverse('PopupManager');if(!pm)return;var ids=" .. btn_list .. ";for(var i=0;i<ids.length;i++){var b=pm.FindChildTraverse(ids[i]);if(b&&b.IsValid&&b.IsValid()&&b.visible&&b.enabled!==false&&b.actuallayoutwidth>2&&b.actuallayoutheight>2){$.DispatchEvent('Activated',b,'mouse');return;}}})();"
	pcall(Engine.RunScript, js, dash)
end

-- Auto-leave when match is Safe to Leave OR when teammates abandon/disconnect (prevents standing AFK all night).
-- Modes: 0=Off, 1=Alone (all left), 2=2+ left, 3=Any (1+) left.
function ext.check_auto_leave(hero, t)
	if not ui.enable:Get() or not run.on then
		ext.leave_countdown_at = nil
		return false
	end
	if in_mode() then ext.sess_was_dc = true end

	-- 1) Official Safe-to-Leave chat event (fast 5s countdown, can be cancelled with Pause key)
	local safe_on = ui.safe_leave and ui.safe_leave:Get()
	if safe_on and ext.sess_safe then
		if not ext.leave_countdown_at then
			ext.leave_countdown_at = t + 5
			ext.leave_dash_safe_gc = false
			Log.Write("[SelfPlay session] Safe to Leave — выход через 5с (нажмите паузу для отмены).")
		end
	else
		-- 2) Teammate abandon / prolonged disconnect check
		local mode = ui.auto_leave and ui.auto_leave:Get() or 0
		if mode == 0 then
			ext.leave_countdown_at = nil
			return false
		end
		if not ext.leave_start_t then ext.leave_start_t = t end
		if t >= (ext.leave_next_poll or 0) then
			ext.leave_next_poll = t + 1.5
			local lp = Players.GetLocal()
			local my_team = hero and Entity.GetTeamNum(hero) or (lp and Entity.GetTeamNum(lp))
			if my_team and Players and Players.GetAll and Player and Player.GetPlayerData then
				local ok_all, plist = pcall(Players.GetAll)
				if ok_all and type(plist) == "table" then
					local seen = ext.leave_seen_allies
					local dc_since = ext.leave_dc_since
					local dc_wait = ui.leave_dc_wait and ui.leave_dc_wait:Get() or 240
					local total, left_cnt, abandoned_cnt = 0, 0, 0
					for _, p in ipairs(plist) do
						if p ~= lp then
							local ok_tm, pteam = pcall(Entity.GetTeamNum, p)
							if ok_tm and pteam == my_team then
								local ok_pd, pd = pcall(Player.GetPlayerData, p)
								if ok_pd and type(pd) == "table" and pd.valid ~= false and not pd.fakeClient then
									local ok_id, pid = pcall(Player.GetPlayerID, p)
									local key = (ok_id and pid ~= nil) and pid or Entity.GetIndex(p)
									-- DOTAConnectionState_t: 2=CONNECTED, 3=DISCONNECTED, 4=ABANDONED, 5=LOADING, 6=FAILED
									local cs = tonumber(pd.connectionState) or 0
									if cs == 2 or cs == 3 or cs == 4 or cs == 6 then
										seen[key] = true
									end
									if seen[key] then
										total = total + 1
										if cs == 4 or cs == 6 then
											left_cnt = left_cnt + 1
											abandoned_cnt = abandoned_cnt + 1
											dc_since[key] = nil
										elseif cs == 3 then
											if not dc_since[key] then dc_since[key] = t end
											if t - dc_since[key] >= dc_wait then
												left_cnt = left_cnt + 1
											end
										else
											dc_since[key] = nil
										end
									end
								end
							end
						end
					end
					-- Only arm after 45s in match and when we actually started with at least 1 human teammate
					local need = (mode == 1 and total) or (mode == 2 and 2) or 1
					local triggered = (t - ext.leave_start_t >= 45) and total >= 1 and left_cnt >= need
					if triggered then
						ext.leave_dash_safe_gc = (total >= 1 and abandoned_cnt >= total)
						if abandoned_cnt >= 1 and safe_on then
							-- Official teammate Abandon in Dark Carnival usually flips match Safe to Leave
							ext.sess_safe = true
							ext.sess_safe_reason = "ally_abandon"
						end
						if not ext.leave_countdown_at then
							ext.leave_countdown_at = t + 15
							Log.Write(string.format(
								"[SelfPlay] Авто-выход через 15с: вышли %d/%d союзников (abandon=%d). Нажмите паузу для отмены.",
								math.floor(left_cnt), math.floor(total), math.floor(abandoned_cnt)))
						end
					elseif ext.leave_countdown_at then
						Log.Write("[SelfPlay] Авто-выход отменён: союзник вернулся в игру.")
						ext.leave_countdown_at = nil
					end
				end
			end
		end
	end
	if ext.leave_countdown_at then
		local rem = math.ceil(ext.leave_countdown_at - t)
		if rem <= 0 then
			ext.leave_countdown_at = nil
			if t < (ext.leave_dc_cooldown or 0) then return true end
			ext.leave_dc_cooldown = t + 10
			local real_now = os.clock()
			ext.sess_want_leave = (ui.leave_abandon == nil or ui.leave_abandon:Get())
			ext.sess_leave_since = nil
			ext.sess_next_press = 0
			ext.sess_next_leave = real_now + 10
			ext.leave_dash_started = real_now
			ext.leave_dash_until = real_now + 35
			ext.leave_dash_gc_sent = false
			Log.Write(string.format("[SelfPlay session] Выполняем disconnect (safe=%s, reason=%s).",
				tostring(ext.sess_safe), tostring(ext.sess_safe_reason or "allies_left")))
			if Engine and Engine.ExecuteCommand then
				pcall(Engine.ExecuteCommand, "disconnect")
			end
			return true
		end
		set_task("leaving", math.max(1, rem))
	end
	return false
end

-- Runs BOTH in-game AND on the main menu (called from OnUpdateEx!).
-- Uses DOTAPlay Panorama classes (Connecting / CanReconnect / CanSafeLeaveGame / CanAbandonGame):
--   - Presses SafeLeaveButton ONLY when CanSafeLeaveGame is set and CanAbandonGame is NOT set!
--   - If Safe Leave is not offered within 20s while CanReconnect is visible -> auto-reconnects to avoid penalty/LP.
--   - Also auto-reconnects on unexpected disconnects from Dark Carnival with exponential backoff (5->60s).
function ext.tick_session()
	local rt = os.clock()
	if rt < (ext.sess_next_tick or 0) then return end
	ext.sess_next_tick = rt + 1.0

	local in_game = Engine and Engine.IsInGame and Engine.IsInGame()
	if in_game then
		if in_mode() then ext.sess_was_dc = true end
		ext.sess_reconn_tries, ext.sess_idle_since, ext.sess_leave_since = 0, nil, nil
		if in_mode() and ext.sess_safe and ui.enable and ui.enable:Get() and run.on
			and ui.safe_leave and ui.safe_leave:Get() and not ext.leave_countdown_at
			and rt >= (ext.sess_next_leave or 0) then
			-- Backup trigger in case OnUpdate didn't run the disconnect while paused/transitioning
			ext.sess_next_leave = rt + 10
			ext.sess_want_leave = (ui.leave_abandon == nil or ui.leave_abandon:Get())
			ext.leave_dash_started = rt
			ext.leave_dash_until = rt + 35
			Log.Write("[SelfPlay session] Safe to Leave (backup): выполняем disconnect.")
			pcall(Engine.ExecuteCommand, "disconnect")
			ext.set_session_status(S.sess.leaving)
			return
		end
		ext.set_session_status((in_mode() and ext.sess_safe) and S.sess.in_safe or S.sess.in_match)
		return
	end

	-- Only automate DOTAPlay SafeLeave/Reconnect for our own Dark Carnival sessions (never touch regular ranked!)
	local want_leave_flag = (ext.sess_want_leave or (ext.sess_safe and ui.safe_leave and ui.safe_leave:Get()))
		and (ui.leave_abandon == nil or ui.leave_abandon:Get())
	if not ext.sess_was_dc and not want_leave_flag then
		ext.set_session_status(S.sess.idle)
		return
	end

	local ok_pl, play = pcall(function() return Panorama and Panorama.GetPanelByName("DOTAPlay", true) end)
	if not (ok_pl and play) then
		ext.set_session_status(S.sess.waiting_play)
		return
	end
	local function has_cls(cls)
		local ok, v = pcall(function() return play:IsValid() and play:HasClass(cls) end)
		return ok and v == true
	end
	if has_cls("Connecting") then
		ext.sess_idle_since = nil
		ext.set_session_status(S.sess.reconnecting)
		return
	end

	local can_reconnect = has_cls("CanReconnect")
	local can_abandon = has_cls("CanAbandonGame")
	local can_safe_leave = has_cls("CanSafeLeaveGame") and not can_abandon
	if can_reconnect or can_safe_leave then ext.sess_idle_since = nil end

	-- 1) Strictly safe leave via DOTAPlay's SafeLeaveButton (never presses Abandon!)
	if want_leave_flag and can_safe_leave then
		if rt >= (ext.sess_next_press or 0) then
			ext.sess_next_press = rt + 4.0
			Log.Write("[SelfPlay session] Нажимаем SafeLeaveButton (CanSafeLeaveGame, без штрафа).")
			ext.confirm_safe_leave_popup(false)
			ext.activate_play_btn(play, "SafeLeaveButton")
		else
			-- Confirm popup quickly on the next 1s tick if SafeLeaveButton opened a confirmation dialog
			ext.confirm_safe_leave_popup(false)
		end
		ext.set_session_status(S.sess.leaving)
		return
	end

	-- 2) Custom-game fallback ONLY when every single teammate already had official Abandon (connectionState==4/6)
	-- and DOTAPlay didn't flag CanAbandonGame (or after waiting 14s on post-disconnect menu)
	if want_leave_flag and ext.leave_dash_safe_gc and not can_abandon and rt >= (ext.sess_next_press or 0) then
		ext.sess_next_press = rt + 4.0
		ext.confirm_safe_leave_popup(false)
		ext.activate_play_btn(play, "SafeLeaveButton")
		ext.activate_play_btn(play, "LeaveGameButton")
		ext.set_session_status(S.sess.leaving)
		return
	end

	-- 3) CanReconnect visible while Safe Leave is NOT offered: wait up to 20s, then auto-reconnect to prevent LP/penalty!
	if can_reconnect then
		if want_leave_flag then
			ext.sess_leave_since = ext.sess_leave_since or rt
			local waited = rt - ext.sess_leave_since
			if waited < 20 then
				-- Also confirm any already-open non-abandon leave modal just in case
				ext.confirm_safe_leave_popup(false)
				ext.set_session_status(string.format(S.sess.waiting_safe, math.max(1, math.ceil(20 - waited))))
				return
			end
			Log.Write("[SelfPlay session] Safe Leave не появился за 20с (can_abandon=" .. tostring(can_abandon) .. ") — возвращаемся в матч, чтобы избежать штрафа!")
			ext.sess_want_leave, ext.sess_safe, ext.sess_leave_since = false, false, nil
			ext.leave_dash_until, ext.leave_dash_safe_gc = 0, false
		end
		if not (ui.auto_reconnect and ui.auto_reconnect:Get()) then
			ext.set_session_status(S.sess.dc_off)
			return
		end
		if rt >= (ext.sess_next_reconn or 0) then
			ext.sess_reconn_tries = (ext.sess_reconn_tries or 0) + 1
			local delay = math.min(60, 5 * (2 ^ math.min(ext.sess_reconn_tries - 1, 4)))
			ext.sess_next_reconn = rt + delay
			Log.Write(string.format("[SelfPlay session] Попытка реконнекта #%d (след. через %ds).",
				math.floor(ext.sess_reconn_tries), math.floor(delay)))
			ext.activate_play_btn(play, "ReconnectButton")
		end
		ext.set_session_status(string.format(S.sess.reconnect_try, math.floor(math.max(1, ext.sess_reconn_tries or 1))))
		return
	end

	-- 4) Back on clean main menu (left match cleanly or game ended): reset session after 5s idle
	ext.sess_idle_since = ext.sess_idle_since or rt
	if rt >= ext.sess_idle_since + 5 then
		ext.sess_safe, ext.sess_safe_reason, ext.sess_want_leave = false, nil, false
		ext.sess_leave_since, ext.sess_reconn_tries, ext.sess_next_reconn, ext.sess_next_press = nil, 0, 0, 0
		ext.leave_dash_until, ext.leave_dash_safe_gc, ext.leave_dash_gc_sent = 0, false, false
		ext.sess_was_dc = false
	end
	ext.set_session_status(S.sess.idle)
end

-- Smooth native client-side camera hold (+dota_camera_center_on_hero / -dota_camera_center_on_hero)
-- without per-frame Engine.LookAt teleporting. Sends console commands strictly on state transitions.
ext.cam_held = false

function ext.update_camera(hero)
	local enabled = ui.enable and ui.enable:Get() and run.on and ui.lock_camera and ui.lock_camera:Get() and in_mode()
	local k_m3 = Enum and Enum.ButtonCode and Enum.ButtonCode.KEY_MOUSE3
	local holding_pan = k_m3 ~= nil and Input and Input.IsKeyDown and Input.IsKeyDown(k_m3)
	local target = enabled and not holding_pan and Engine and Engine.IsInGame() and (hero or Heroes.GetLocal()) or nil
	local hold = target ~= nil and target ~= false and Entity.IsEntity(target) and Entity.IsAlive(target)
	if ext.cam_held == hold then return end
	ext.cam_held = hold
	if Engine and Engine.ExecuteCommand then
		pcall(Engine.ExecuteCommand, hold and "+dota_camera_center_on_hero" or "-dota_camera_center_on_hero")
	end
end

function ext.release_camera()
	if not ext.cam_held then return end
	ext.cam_held = false
	if Engine and Engine.ExecuteCommand then
		pcall(Engine.ExecuteCommand, "-dota_camera_center_on_hero")
	end
end
--#endregion
--#endregion

