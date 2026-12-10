-- Act 2 combo: hold the key and the hero spends the chosen spells and items on whatever is under
-- the cursor. Creep packs get the AoE aimed at their thickest spot; in the FFA arena heroes come first.
local combo = {}

local fight = __require("assets.dc_fight")
local PAGES = __require("assets.dc_menu")
local shared = __require("assets.dc_shared")

--#region Text
local TEXT = {
	en = {
		group = "Combo", enable = "Enable", key = "Hold Key", abilities = "Spells", items = "Items",
		enable_tip = "Hold in fight to cast spells and items near cursor.\nTemporarily pauses Autoplay while held.",
		key_tip = "Active while held.",
		abilities_tip = "Updates automatically for your current hero.",
		items_tip = "BKB and Manta stay off so Dodger can use them.",
		no_hero = "Pick a hero first",
	},
	ru = {
		group = "Комбо", enable = "Включить", key = "Клавиша", abilities = "Скиллы", items = "Предметы",
		enable_tip = "Зажмите в бою — кастует скиллы и предметы у курсора.\nПока держите, бот на паузе.",
		key_tip = "Работает при удержании.",
		abilities_tip = "Список обновляется под текущего героя.",
		items_tip = "BKB и Manta выключены — их использует доджер.",
		no_hero = "Сначала выберите героя",
	},
}

local language_setting = Menu.Find("SettingsHidden", "", "", "", "Main", "Language")
local language_name = language_setting and language_setting:List()[language_setting:Get() + 1]
local language_code = language_name and language_name:match("%a+")
local S = TEXT[language_code] or TEXT.en
--#endregion

--#region Menu
local CONFIG = "dc_combo"
local menu = PAGES.group(PAGES.fight, "Combo")
menu:ForceLocalization(S.group)

local ui = {}
ui.enable = menu:Find("Enable") or menu:Switch("Enable", true, "\u{f0e7}")
ui.enable:ForceLocalization(S.enable)
ui.enable:ToolTip(S.enable_tip)
ui.key = menu:Find("Combo Key") or menu:Bind("Combo Key", Enum.ButtonCode.KEY_SPACE, "\u{f11c}")
ui.key:ForceLocalization(S.key)
ui.key:ToolTip(S.key_tip)

-- the hero's spells; filled in once we know the hero
ui.abilities = menu:Find("Combo Abilities") or menu:MultiSelect("Combo Abilities", {}, true)
ui.abilities:ForceLocalization(S.abilities)
ui.abilities:ToolTip(S.abilities_tip)

-- BKB, Manta and the cyclones start off: the dodger keeps them for dodging
local item_list = {}
for _, name in ipairs(fight.COMBO_ITEMS) do
	item_list[#item_list + 1] = {name, fight.item_icon_path(name), not fight.ITEMS[name].dodge}
end
ui.items = menu:Find("Combo Items") or menu:MultiSelect("Combo Items", item_list, false)
ui.items:ForceLocalization(S.items)
ui.items:ToolTip(S.items_tip)
--#endregion

--#region Abilities list
-- Each hero keeps its own picks, saved per spell name, so switching heroes doesn't lose them.
local shown = ""

---@param name string
---@return boolean
local function spell_allowed(name)
	return Config.ReadInt(CONFIG, "spell:" .. name, 1) == 1
end

local function refresh_abilities(hero)
	local names = {}
	for _, ab in ipairs(fight.hero_spells(hero)) do names[#names + 1] = Ability.GetName(ab) end
	local key = table.concat(names, ",")
	if key == shown then return end
	shown = key
	local list = {}
	for _, name in ipairs(names) do list[#list + 1] = {name, fight.spell_icon_path(name), spell_allowed(name)} end
	ui.abilities:Update(list, true)
end

ui.abilities:SetCallback(function(this)
	for _, name in ipairs(this:List()) do
		Config.WriteInt(CONFIG, "spell:" .. name, this:Get(name) and 1 or 0)
	end
end)
--#endregion

--#region Combo
local TAG = "dc_combo"
local SEARCH = 1600
local EARLY = {blink = true, toggle = true, buff = true, self = true, disable = true, pull = true}

local state = {next_action = 0, next_attack = 0, attack_target = nil, next_list = 0}

local function in_mode()
	return Engine.GetLevelNameShort() == "camp"
end

-- Heroes near the cursor first (the FFA arena), then whatever is closest to the cursor.
local function pick_focus(units, cx, cy, hx, hy)
	local best, pick = math.huge, nil
	for _, u in ipairs(units) do
		local d = fight.dist(cx, cy, u.x, u.y)
		if u.hero and d < 900 and d < best then best, pick = d, u end
	end
	if pick then return pick end
	for _, u in ipairs(units) do
		local d = fight.dist(cx, cy, u.x, u.y)
		if d < 600 and d < best then best, pick = d, u end
	end
	return pick or fight.nearest(hx, hy, units)
end

local function try_items(ctx, early)
	local items = fight.items_in_order(ctx.hero, function(name) return fight.ITEMS[name] ~= nil and ui.items:Get(name) end)
	for _, item in ipairs(items) do
		local spec = fight.item_spec(item)
		if spec and (EARLY[spec.role] == true) == early and fight.use_item(item, ctx) then return true end
	end
	return false
end

local function try_spells(ctx)
	for _, ab in ipairs(fight.hero_spells(ctx.hero)) do
		if ui.abilities:Get(Ability.GetName(ab)) and fight.cast_spell(ab, ctx) then
			return Ability.GetCastPoint(ab, true) or 0
		end
	end
	return nil
end

-- with nothing to press, keep hitting the focus, or walk to the cursor if there is nothing to hit
local function keep_attacking(ctx, now, cursor)
	if now < state.next_attack then return end
	local hero, player = ctx.hero, ctx.player
	local target = ctx.focus
	if target then
		if state.attack_target ~= target.npc or not NPC.IsAttacking(hero) then
			Player.AttackTarget(player, hero, target.npc, false, ctx.push == true, true, TAG)
			state.attack_target = target.npc
		end
		state.next_attack = now + 0.3
	else
		if ctx.push then
			Player.PrepareUnitOrders(player, Enum.UnitOrder.DOTA_UNIT_ORDER_MOVE_TO_POSITION, nil, cursor, nil,
				Enum.PlayerOrderIssuer.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY, hero, false, false, true, true, TAG)
		else
			NPC.MoveTo(hero, cursor, false, false, nil, true, TAG)
		end
		state.attack_target = nil
		state.next_attack = now + 0.15
	end
end

function combo.OnUpdate()
	if not ui.enable:Get() or not in_mode() then return end
	local hero = Heroes.GetLocal()
	if not hero then return end
	local now = GameRules.GetGameTime()
	if now >= state.next_list then
		state.next_list = now + 1
		refresh_abilities(hero)
	end
	if not ui.key:IsDown() then
		state.attack_target = nil
		return
	end
	if not Entity.IsAlive(hero) or now < state.next_action or now < (shared.dodge_until or 0) or fight.busy(hero) then return end
	local push = true
	if fight.recall_chakram(hero, TAG, push) then
		state.next_action = now + 0.1
		return
	end

	local hx, hy = fight.origin(hero)
	local cursor = Input.GetWorldCursorPos()
	local units = fight.enemies(hero, Entity.GetAbsOrigin(hero), SEARCH)
	local focus = #units > 0 and pick_focus(units, cursor.x, cursor.y, hx, hy) or nil
	local ctx = fight.context(hero, units, focus, TAG, push)

	if #units > 0 then
		if try_items(ctx, true) then
			state.next_action = now + 0.1
			return
		end
		local cast_point = try_spells(ctx)
		if cast_point then
			state.next_action = now + cast_point + 0.12
			state.attack_target = nil
			return
		end
		if try_items(ctx, false) then
			state.next_action = now + 0.1
			return
		end
	end
	keep_attacking(ctx, now, cursor)
end

function combo.OnGameEnd()
	shown = ""
	fight.forget()
end
--#endregion

return combo
