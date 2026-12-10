--#region Menu
local main = PAGES.group(PAGES.autoplay, "Self-Play")
main:ForceLocalization(S.group)
local tasks = PAGES.group(PAGES.autoplay, "What It Does")
tasks:ForceLocalization(S.tasks)

local ui = {}
local function switch(group, id, default, icon, title, tip)
	local w = group:Find(id) or group:Switch(id, default, icon)
	w:ForceLocalization(title)
	w:ToolTip(tip)
	return w
end
do
	ui.enable = switch(main, "Enable", false, "\u{f544}", S.enable, S.enable_tip)
	ui.key = main:Find("Pause Key") or main:Bind("Pause Key", Enum.ButtonCode.KEY_F7, "\u{f04c}")
	ui.key:ForceLocalization(S.key)
	ui.key:ToolTip(S.key_tip)
	ui.lock_camera = switch(main, "Lock Camera on Hero", true, "\u{f030}", S.lock_camera, S.lock_camera_tip)
	ui.status = switch(main, "Show Status", true, "\u{f108}", S.status, S.status_tip)

	ui.fight = switch(tasks, "Fight", true, "\u{f71d}", S.fight, S.fight_tip)
	-- 0 = Careful (old, pre-2.5), 1 = Aggressive (current). Read everywhere combat decides how bold to be.
	ui.fight_style = tasks:Find("Combat Style") or tasks:Combo("Combat Style", S.fight_style_modes, 0)
	ui.fight_style:Icon("\u{f6e3}")
	ui.fight_style:ForceLocalization(S.fight_style)
	ui.fight_style:ToolTip(S.fight_style_tip)
	ui.items = switch(tasks, "Use Items", true, "\u{f290}", S.items, S.items_tip)
	ui.level = switch(tasks, "Level Spells", true, "\u{f062}", S.level, S.level_tip)
	ui.objectives = switch(tasks, "Objectives", true, "\u{f0ae}", S.objectives, S.objectives_tip)
	ui.optional = switch(tasks, "Optional Objectives", true, "\u{f005}", S.optional, S.optional_tip)
	ui.party_roles = switch(tasks, "Party Roles", true, "\u{f0c0}", S.party_roles, S.party_roles_tip)
	ui.sideshows = switch(tasks, "Sideshows", true, "\u{f630}", S.sideshows, S.sideshows_tip)
	ui.spotlight = switch(tasks, "Boss Spotlight", true, "\u{f185}", S.spotlight, S.spotlight_tip)
	ui.boss_coins = switch(tasks, "Loot Boss Coins", true, "\u{f51e}", S.boss_coins, S.boss_coins_tip)
	ui.stack = switch(tasks, "Stack & Burst", true, "\u{f1e0}", S.stack, S.stack_tip)
	ui.harvest = switch(tasks, "Clear Before Exit", true, "\u{f1b8}", S.harvest, S.harvest_tip)
	ui.harvest_time = tasks:Find("Clear Time Limit") or tasks:Slider("Clear Time Limit", 0, 45, 18, "%ds")
	ui.harvest_time:Icon("\u{f017}")
	ui.harvest_time:ForceLocalization(S.harvest_time)
	ui.harvest_time:ToolTip(S.harvest_time_tip)
	-- dynamic reader for code that runs before the menu is (precious_ok lives earlier in the file)
	DC_COMBAT.careful = function() return ui.fight_style == nil or ui.fight_style:Get() == 0 end

	local leave_g = PAGES.group(PAGES.autoplay, "Auto-Leave")
	leave_g:ForceLocalization(S.leave_grp)
	ui.auto_dc_end = switch(leave_g, "Auto Disconnect End", true, "\u{f011}", S.auto_dc_end, S.auto_dc_end_tip)
	ui.auto_dc_delay = leave_g:Find("End Disconnect Delay") or leave_g:Slider("End Disconnect Delay", 1, 20, 3, "%ds")
	ui.auto_dc_delay:Icon("\u{f252}")
	ui.auto_dc_delay:ForceLocalization(S.auto_dc_delay)
	ui.auto_dc_delay:ToolTip(S.auto_dc_delay_tip)
	ui.safe_leave = switch(leave_g, "Safe Leave", true, "\u{f2f5}", S.safe_leave, S.safe_leave_tip)
	ui.auto_reconnect = switch(leave_g, "Auto Reconnect", true, "\u{f021}", S.auto_reconnect, S.auto_reconnect_tip)
	ui.auto_leave = leave_g:Find("Auto Leave") or leave_g:Combo("Auto Leave", S.auto_leave_modes, 1)
	ui.auto_leave:Icon("\u{f2f5}")
	ui.auto_leave:ForceLocalization(S.auto_leave)
	ui.auto_leave:ToolTip(S.auto_leave_tip)
	ui.leave_dc_wait = leave_g:Find("Disconnect Wait") or leave_g:Slider("Disconnect Wait", 60, 600, 240, "%ds")
	ui.leave_dc_wait:Icon("\u{f017}")
	ui.leave_dc_wait:ForceLocalization(S.leave_dc_wait)
	ui.leave_dc_wait:ToolTip(S.leave_dc_wait_tip)
	ui.leave_abandon = switch(leave_g, "Leave Lobby", true, "\u{f08b}", S.leave_abandon, S.leave_abandon_tip)
	ui.leave_status = leave_g:Find("Session Status") or leave_g:Label(S.session_lbl .. S.sess.idle)
	pcall(function() ui.leave_status:ForceLocalization(S.session_lbl .. S.sess.idle) end)

	local compat_g = PAGES.group(PAGES.autoplay, "Compatibility")
	compat_g:ForceLocalization(S.compat_grp)
	ui.yield_manual = switch(compat_g, "Yield to Manual Clicks", true, "\u{f245}", S.yield_manual, S.yield_manual_tip)
	ui.dodge_yield = compat_g:Find("Dodge Yield") or compat_g:Slider("Dodge Yield", 200, 1500, 550, "%dms")
	ui.dodge_yield:Icon("\u{f252}")
	ui.dodge_yield:ForceLocalization(S.dodge_yield)
	ui.dodge_yield:ToolTip(S.dodge_yield_tip)
	ui.debug = switch(compat_g, "Debug Log", false, "\u{f188}", S.debug, S.debug_tip)
end

local font = Render.LoadFont("Inter", Enum.FontCreate.FONTFLAG_ANTIALIAS, 600)
--#endregion

