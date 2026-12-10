-- Wires the updater into the menu and the module lifecycle: dc_updater ticks from OnUpdate and
-- OnUpdateEx (it throttles itself to once an hour plus retries); a swap finishes with
-- Engine.ReloadScriptSystem. The "What's new" row carries the release notes in its tooltip.
local updater = {}
local UPD = __require("assets.dc_updater")
local PAGES = __require("assets.dc_menu")

local TEXT = {
	en = {group = "Updates", auto = "Auto-Install Updates", auto_tip = "Checks GitHub every hour and, when a newer build is out, downloads it and replaces this script file.\nOff by default: an installed update overwrites the whole file, including your own edits (a .backup copy is kept).\nWith this off, Check still shows new versions and a second press installs one.",
		check = "Check", status = "Status", notes = "What's new (hover)", rollback = "Roll back",
		rollback_tip = "Puts back the version that was replaced by the last update (the .backup next to the script).\nPress again to return to the newer one."},
	ru = {group = "Обновления", auto = "Автоустановка обновлений", auto_tip = "Раз в час проверяет GitHub и, если вышла новая сборка, скачивает её и заменяет файл скрипта.\nПо умолчанию выключено: обновление перезаписывает весь файл, вместе с твоими правками (копия .backup сохраняется).\nБез неё кнопка «Проверить» покажет новую версию, а повторное нажатие установит её.",
		check = "Проверить", status = "Статус", notes = "Что нового (наведи)", rollback = "Откатить",
		rollback_tip = "Возвращает версию, которую заменило последнее обновление (файл .backup рядом со скриптом).\nПовторное нажатие вернёт новую."},
}

local language_setting = Menu.Find("SettingsHidden", "", "", "", "Main", "Language")
local language_name = language_setting and language_setting:List()[language_setting:Get() + 1]
local language_code = language_name and language_name:match("%a+")
local S = TEXT[language_code] or TEXT.en

local function group(name, title)
	local g = PAGES.group(PAGES.service, name)
	g:ForceLocalization(title)
	return g
end

local upd_group = group("Updates", S.group)
local ui = {}
-- new id on purpose: the old "Auto-Update" switch is saved as ON in existing configs
ui.auto = upd_group:Find("Auto-Install Updates") or upd_group:Switch("Auto-Install Updates", false, "\u{f033}")
ui.auto:ForceLocalization(S.auto)
ui.auto:ToolTip(S.auto_tip)
ui.status = upd_group:Find("Status") or upd_group:Label(S.status)
pcall(function() ui.status:ForceLocalization(S.status) end)
ui.button = upd_group:Find("Check") or upd_group:Button("Check", function() end)
ui.button:SetCallback(function() UPD.act(UPD.action()) end)
ui.button:Icon("\u{e064}")
ui.button:ForceLocalization(S.check)
ui.notes = upd_group:Find("Whats New") or upd_group:Label("Whats New")
pcall(function() ui.notes:ForceLocalization(S.notes) end)
ui.rollback = upd_group:Find("Roll Back") or upd_group:Button("Roll Back", function() end)
ui.rollback:SetCallback(function() UPD.rollback() end)
ui.rollback:Icon("\u{f2ea}")
ui.rollback:ForceLocalization(S.rollback)
ui.rollback:ToolTip(S.rollback_tip)
UPD.ui = ui
UPD.render()

function updater.OnUpdate()
	UPD.tick()
end

-- OnUpdate stops on the main menu / while paused, but the updater must also work there:
function updater.OnUpdateEx()
	UPD.tick()
end

return updater
