-- Dark Carnival script tabs inside Miscellaneous > Other > Dark Carnival
-- (right next to Umbrella's built-in Dodger, Auto-Search and Minigames Helpers).
-- Third-level tab titles cannot be relabeled dynamically, so they follow the menu language.
local language_setting = Menu.Find("SettingsHidden", "", "", "", "Main", "Language")
local language_name = language_setting and language_setting:List()[language_setting:Get() + 1]
local ru = (language_name and language_name:match("%a+")) == "ru"

local M = {
	autoplay = ru and "Бот" or "Autoplay",
	pick = ru and "Лобби" or "Lobby",
	shop = ru and "Лавка" or "Shop",
	fight = ru and "Комбо" or "Combo",
	helpers = ru and "Визуал" or "Visuals",
	service = ru and "Сервис" or "Service",
}

-- one object per group for the whole script, so two modules can fill the same group
-- (self-play and the build helper both put their switches in Service > Debug)
local groups = {}

---@param page string one of the tab names above
---@param name string group id
---@return CMenuGroup
function M.group(page, name)
	local key = page .. "\0" .. name
	local g = groups[key]
	if not g then
		g = Menu.Create("Miscellaneous", "Other", "Dark Carnival", page, name)
		groups[key] = g
	end
	return g
end

---@param page string
---@param group string
---@param widget string
function M.find(page, group, widget)
	return Menu.Find("Miscellaneous", "Other", "Dark Carnival", page, group, widget)
end

-- Tabs and groups show up in the order they are first created, and the modules load in callback
-- order (self-play first, the updater near the end). Open each tab with its first group here, so the
-- tabs read Bot, Lobby, Shop, Combo, Visuals, Service whatever loads first.
for _, first in ipairs({
	{M.autoplay, "Self-Play"}, {M.pick, "Hero Select"}, {M.shop, "Build Helper"},
	{M.fight, "Combo"}, {M.helpers, "Visuals"}, {M.service, "Updates"},
}) do
	M.group(first[1], first[2])
end

return M
