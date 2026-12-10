--#region Menu
-- Bot tab: General (on/off, profile), Combat, Objectives, Loot & Exit, Leaving the Match.
-- Service tab: Compatibility and Debug (shared with the build helper).
local function group(page, id, title)
	local g = PAGES.group(page, id)
	g:ForceLocalization(title)
	return g
end
local main = group(PAGES.autoplay, "Self-Play", S.group)
local combat = group(PAGES.autoplay, "Combat", S.grp_combat)
local quests = group(PAGES.autoplay, "Objectives", S.grp_objectives)
local loot = group(PAGES.autoplay, "Loot & Exit", S.grp_loot)

local ui = {}
local function switch(group, id, default, icon, title, tip)
	local w = group:Find(id) or group:Switch(id, default, icon)
	w:ForceLocalization(title)
	w:ToolTip(tip)
	return w
end
local function slider(group, id, min, max, default, fmt, icon, title, tip)
	local w = group:Find(id) or group:Slider(id, min, max, default, fmt)
	w:Icon(icon)
	w:ForceLocalization(title)
	w:ToolTip(tip)
	return w
end
local function combo(group, id, items, default, icon, title, tip)
	local w = group:Find(id) or group:Combo(id, items, default)
	w:Icon(icon)
	w:ForceLocalization(title)
	w:ToolTip(tip)
	return w
end
do
	ui.enable = switch(main, "Enable", false, "\u{f544}", S.enable, S.enable_tip)
	ui.key = main:Find("Pause Key") or main:Bind("Pause Key", Enum.ButtonCode.KEY_F7, "\u{f04c}")
	ui.key:ForceLocalization(S.key)
	ui.key:ToolTip(S.key_tip)
	-- 0 = Careful, 1 = Balanced, 2 = Farm: TUNE thresholds (03_state) and how bold combat is
	-- (the old "Combat Style" defaulted to careful, so only Farm fights aggressively)
	ui.profile = combo(main, "Profile", S.profile_modes, 1, "\u{f1de}", S.profile, S.profile_tip)
	ui.lock_camera = switch(main, "Lock Camera on Hero", true, "\u{f030}", S.lock_camera, S.lock_camera_tip)
	ui.status = switch(main, "Show Status", true, "\u{f108}", S.status, S.status_tip)
	ui.jokes = switch(main, "Jokes in Chat", false, "\u{f4da}", S.jokes_on, S.jokes_on_tip)

	ui.fight = switch(combat, "Fight", true, "\u{f71d}", S.fight, S.fight_tip)
	ui.items = switch(combat, "Use Items", true, "\u{f290}", S.items, S.items_tip)
	ui.level = switch(combat, "Level Spells", true, "\u{f062}", S.level, S.level_tip)
	ui.stack = switch(combat, "Stack & Burst", true, "\u{f1e0}", S.stack, S.stack_tip)
	ui.spotlight = switch(combat, "Boss Spotlight", true, "\u{f185}", S.spotlight, S.spotlight_tip)
	ui.hazard_dodge = switch(combat, "Step Out of Hazards", true, "\u{f071}", S.hazard_dodge, S.hazard_dodge_tip)

	ui.objectives = switch(quests, "Objectives", true, "\u{f0ae}", S.objectives, S.objectives_tip)
	ui.optional = switch(quests, "Optional Objectives", true, "\u{f005}", S.optional, S.optional_tip)
	ui.party_roles = switch(quests, "Party Roles", true, "\u{f0c0}", S.party_roles, S.party_roles_tip)
	ui.sideshows = switch(quests, "Sideshows", true, "\u{f630}", S.sideshows, S.sideshows_tip)

	ui.boss_coins = switch(loot, "Loot Boss Coins", true, "\u{f51e}", S.boss_coins, S.boss_coins_tip)
	ui.harvest = switch(loot, "Clear Before Exit", true, "\u{f1b8}", S.harvest, S.harvest_tip)
	ui.harvest_time = slider(loot, "Clear Time Limit", 0, 45, 18, "%ds", "\u{f017}", S.harvest_time, S.harvest_time_tip)
	-- dynamic reader for code that runs before the menu is (precious_ok lives earlier in the file)
	DC_COMBAT.careful = function() return ui.profile == nil or ui.profile:Get() ~= 2 end

	local leave_g = group(PAGES.autoplay, "Auto-Leave", S.leave_grp)
	-- the session status sits on top: it is what you look for in this group
	ui.leave_status = leave_g:Find("Session Status") or leave_g:Label(S.session_lbl .. S.sess.idle)
	pcall(function() ui.leave_status:ForceLocalization(S.session_lbl .. S.sess.idle) end)
	ui.auto_dc_end = switch(leave_g, "Auto Disconnect End", true, "\u{f011}", S.auto_dc_end, S.auto_dc_end_tip)
	ui.auto_dc_delay = slider(leave_g, "End Disconnect Delay", 1, 20, 3, "%ds", "\u{f252}", S.auto_dc_delay, S.auto_dc_delay_tip)
	ui.safe_leave = switch(leave_g, "Safe Leave", true, "\u{f2f5}", S.safe_leave, S.safe_leave_tip)
	ui.auto_reconnect = switch(leave_g, "Auto Reconnect", true, "\u{f021}", S.auto_reconnect, S.auto_reconnect_tip)
	ui.auto_leave = combo(leave_g, "Auto Leave", S.auto_leave_modes, 1, "\u{f2f5}", S.auto_leave, S.auto_leave_tip)
	ui.leave_dc_wait = slider(leave_g, "Disconnect Wait", 60, 600, 240, "%ds", "\u{f017}", S.leave_dc_wait, S.leave_dc_wait_tip)
	ui.leave_abandon = switch(leave_g, "Leave Lobby", true, "\u{f08b}", S.leave_abandon, S.leave_abandon_tip)

	local compat_g = group(PAGES.service, "Compatibility", S.compat_grp)
	ui.yield_manual = switch(compat_g, "Yield to Manual Clicks", true, "\u{f245}", S.yield_manual, S.yield_manual_tip)
	ui.dodge_yield = slider(compat_g, "Dodge Yield", 200, 1500, 550, "%dms", "\u{f252}", S.dodge_yield, S.dodge_yield_tip)

	local debug_g = group(PAGES.service, "Debug", S.grp_debug)
	ui.debug = switch(debug_g, "Debug Log", false, "\u{f188}", S.debug, S.debug_tip)
	ui.runlog = switch(debug_g, "Record Runs", true, "\u{f0c7}", S.runlog, S.runlog_tip)
	ui.runlog_test = debug_g:Find("Test Sending") or debug_g:Button("Test Sending", function() end)
	ui.runlog_test:SetCallback(function() RUNLOG.probe() end)
	ui.runlog_test:Icon("\u{f1d8}")
	ui.runlog_test:ForceLocalization(S.runlog_test)
	ui.runlog_test:ToolTip(S.runlog_test_tip)
	ui.runlog_status = debug_g:Find("Run Log Status") or debug_g:Label("Run Log Status")
	pcall(function() ui.runlog_status:ForceLocalization(S.runlog_idle) end)
	RUNLOG.enabled = function() return ui.runlog:Get() end
	RUNLOG.ui = {status = ui.runlog_status}
end

local font = Render.LoadFont("Inter", Enum.FontCreate.FONTFLAG_ANTIALIAS, 600)
--#endregion
