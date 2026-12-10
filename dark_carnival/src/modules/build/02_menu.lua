--#region Menu
local menu = PAGES.group(PAGES.shop, "Build Helper")
menu:ForceLocalization(language_code == "ru" and "Подсказки" or "Overlay")
local ui = {}
do
	ui.enable = menu:Find("Enable") or menu:Switch("Enable", true, "\u{f0ad}")
	ui.enable:ForceLocalization(language_code == "ru" and "Включить" or "Enable")
	ui.enable:ToolTip(S.enable_tip)
	ui.refresh_stats = menu:Find("Refresh Stats") or menu:Button("Refresh Stats", function() end)
	ui.refresh_stats:SetCallback(function()
		if STATS and STATS.force_refresh then STATS.force_refresh() end
	end)
	ui.refresh_stats:ForceLocalization(language_code == "ru" and "Обновить статистику" or "Refresh Stats")
	ui.refresh_stats:ToolTip(language_code == "ru"
		and "Загрузить свежую статистику сборок и винрейтов."
		or "Re-download latest replay stats and item builds.")

	local ab_menu = PAGES.group(PAGES.shop, "Auto-Buy")
	ab_menu:ForceLocalization(language_code == "ru" and "Авто-закуп" or "Auto-Buy")
	ui.max_lives = ab_menu:Find("Max Lives First") or ab_menu:Switch("Max Lives First", true, "\u{f21e}")
	ui.max_lives:ForceLocalization(S.max_lives)
	ui.max_lives:ToolTip(S.max_lives_tip)
	ui.survivability = ab_menu:Find("Favor Survivability") or ab_menu:Switch("Favor Survivability", false, "\u{f004}")
	ui.survivability:ForceLocalization(S.survivability)
	ui.survivability:ToolTip(S.survivability_tip)
	ui.auto_pin = ab_menu:Find("Auto-Pin Build Items") or ab_menu:Switch("Auto-Pin Build Items", true, "\u{f08d}")
	ui.auto_pin:ForceLocalization(S.auto_pin)
	ui.auto_pin:ToolTip(S.auto_pin_tip)
	ui.auto_reroll = ab_menu:Find("Auto-Reroll Shop") or ab_menu:Switch("Auto-Reroll Shop", true, "\u{f021}")
	ui.auto_reroll:ForceLocalization(S.auto_reroll)
	ui.auto_reroll:ToolTip(S.auto_reroll_tip)
	ui.custom_guide = ab_menu:Find("Custom RU Guide Panel") or ab_menu:Switch("Custom RU Guide Panel", false, "\u{f2be}")
	ui.custom_guide:ForceLocalization(S.guide_custom)
	ui.custom_guide:ToolTip(S.guide_custom_tip)

	-- Service > Debug, next to self-play's log switch
	local dbg_menu = PAGES.group(PAGES.service, "Debug")
	dbg_menu:ForceLocalization(language_code == "ru" and "Отладка" or "Debug")
	ui.profile = dbg_menu:Find("Profile Shop Performance") or dbg_menu:Switch("Profile Shop Performance", false, "\u{f201}")
	ui.profile:ForceLocalization(S.profile)
	ui.profile:ToolTip(S.profile_tip)
end

local font = Render.LoadFont("Inter", Enum.FontCreate.FONTFLAG_ANTIALIAS, 600)

-- cached text widths
local sizes, sizes_n = {}, 0
---@param size number
---@param text string
---@return Vec2
local function measure(size, text)
	local key = size .. "\0" .. text
	local v = sizes[key]
	if v then return v end
	if sizes_n > 4000 then sizes, sizes_n = {}, 0 end
	v = Render.TextSize(font, size, text)
	sizes[key] = v
	sizes_n = sizes_n + 1
	return v
end
--#endregion

