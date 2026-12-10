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
}

---@param page string one of the tab names above
---@param name string group id
---@return CMenuGroup
function M.group(page, name)
	return Menu.Create("Miscellaneous", "Other", "Dark Carnival", page, name)
end

---@param page string
---@param group string
---@param widget string
function M.find(page, group, widget)
	return Menu.Find("Miscellaneous", "Other", "Dark Carnival", page, group, widget)
end

return M
