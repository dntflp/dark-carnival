--#region Self-play buying
-- one purchase per step; one that doesn't move the gold gets one retry another way, then is skipped
local net = __require("assets.dc_net")

local buyer = {next = 0, gold = nil, key = nil, misses = 0, way = 1, done = false, visit = nil, skip = {}, bought_at = {}}

local function selfplay_on()
	local w = PAGES.find(PAGES.autoplay, "Self-Play", "Enable")
	return w ~= nil and w:Get()
end

-- the augment riding on a part row, as the shop event wants it: id and level, or -1 for none
local function row_affix(part, way)
	local aug = part.augments and part.augments[1]
	if not aug or way > 1 then return -1, 0 end
	local name = aug.title and ITEM_BY_TITLE[upper(aug.title)]
	local id = name and ITEM_IDS[name]
	if not id then return -1, 0 end
	local lvl = (aug.rarity and aug.rarity > 0) and math.floor(aug.rarity) or 1
	return id, lvl
end

B.BUY_ROW_JS = [[
try {
  var root = $.GetContextPanel();
  if (root && root.IsValid && root.IsValid()) {
    var target = null;
    var walk = function(p, depth) {
      if (!p || depth > 5 || target) return;
      if (p.visible === false) return;
      var pt = p.paneltype || '';
      var pid = (p.id || '').toLowerCase();
      if (p !== root && (pt === 'Button' || pt === 'TextButton' || pid.indexOf('buy') !== -1 || pid.indexOf('purchase') !== -1 || pid.indexOf('button') !== -1)) {
        if (p.enabled !== false && (!p.BHasClass || !p.BHasClass('Disabled'))) {
          target = p;
          return;
        }
      }
      var n = p.GetChildCount ? p.GetChildCount() : 0;
      for (var i = 0; i < n; i++) walk(p.GetChild(i), depth + 1);
    };
    walk(root, 0);
    $.DispatchEvent('Activated', target || root, 'mouse');
  }
} catch (e) {}
]]

-- a bought scroll's augment is whichever index wasn't there before
local function affix_set()
	local set = {}
	for _, ab in ipairs(Abilities.GetAll()) do
		local name = Ability.GetName(ab) or ""
		if name:find("^item_dark_carnival_affix_") then set[Entity.GetIndex(ab)] = true end
	end
	return set
end

function B.inv_signature()
	local hero = Heroes.GetLocal()
	if not hero then return "" end
	local parts = {}
	for slot = 0, 8 do
		local it = NPC.GetItemByIndex(hero, slot)
		parts[#parts + 1] = it and (slot .. ":" .. Ability.GetName(it)) or ""
	end
	return table.concat(parts, "|")
end

function B.count_owned(item_name)
	local hero = Heroes.GetLocal()
	if not (hero and item_name) then return 0 end
	local n = 0
	for slot = 0, 8 do
		local it = NPC.GetItemByIndex(hero, slot)
		if it and Ability.GetName(it) == item_name then n = n + 1 end
	end
	return n
end

function B.part_panel_valid(part)
	if not (part and part.panel) then return false end
	local ok_v, val = pcall(part.panel.IsValid, part.panel)
	return ok_v and val == true
end

function B.all_parts_buyable(offer)
	if not (offer and offer.parts and #offer.parts > 0 and offer.slot ~= nil) then
		return false, "нет списка частей"
	end
	local missing = 0
	for _, part in ipairs(offer.parts) do
		if not part.owned then
			missing = missing + 1
			local has_id = part.item ~= nil and ITEM_IDS[part.item] ~= nil
			local has_panel = B.part_panel_valid(part)
			if not has_id and not has_panel then
				if not part.item then
					return false, "не распознана часть #" .. tostring(part.index)
				end
				return false, "нет ITEM_ID для " .. tostring(part.item)
			end
			if part.index == nil then
				return false, "нет индекса части " .. tostring(part.item or "?")
			end
		end
	end
	if missing == 0 then return false, "все части уже есть" end
	return true, nil
end

function B.slots_can_fit(offer)
	local hero = Heroes.GetLocal()
	if not hero then return false, 0 end
	local main_free, bp_free, counts_now = 0, 0, {}
	for slot = 0, 5 do
		local it = NPC.GetItemByIndex(hero, slot)
		if not it then main_free = main_free + 1
		else local nm = Ability.GetName(it); if nm then counts_now[nm] = (counts_now[nm] or 0) + 1 end end
	end
	for slot = 6, 8 do
		local it = NPC.GetItemByIndex(hero, slot)
		if not it then bp_free = bp_free + 1
		else local nm = Ability.GetName(it); if nm then counts_now[nm] = (counts_now[nm] or 0) + 1 end end
	end
	local total_free = main_free + bp_free
	local non_recipe_missing, owned_parts, has_recipe_missing = 0, 0, false
	for _, part in ipairs(offer.parts or {}) do
		if part.owned then
			owned_parts = owned_parts + 1
		elseif part.recipe then
			has_recipe_missing = true
		else
			non_recipe_missing = non_recipe_missing + 1
		end
	end
	if non_recipe_missing == 0 then return true, total_free end
	-- Single final piece of an owned upgrade combines directly into the existing slot
	if non_recipe_missing == 1 and owned_parts > 0 then return true, total_free end
	-- Single item that immediately auto-combines with an already-owned sibling (e.g. Veil + Soul Booster -> Bloodstone)
	if non_recipe_missing == 1 and offer.item then
		local _, auto_comb = B.pair_upgrade_info(offer.item, counts_now, nil)
		if auto_comb then return true, total_free end
	end
	-- Without a separate recipe, buying the last component auto-combines all parts immediately (needs 1 fewer free slot!)
	local need_free = (not has_recipe_missing and non_recipe_missing >= 2) and (non_recipe_missing - 1) or non_recipe_missing
	return total_free >= need_free, total_free
end

function B.part_priority(part)
	local sc = part.price or 0
	for _, aug in ipairs(part.augments or {}) do
		if aug.fit == "great" then sc = sc + 5000
		elseif aug.fit == "good" then sc = sc + 1800
		elseif (aug.rarity or 1) < 0 then sc = sc - 2500 end
	end
	if part.price and part.old and part.price < part.old then sc = sc + 900 end
	return sc
end

-- Non-recipe parts first (great augment -> discounted -> most expensive); recipe strictly last & never while disabled
function B.next_unowned_part(offer, skip_idx, max_price)
	local best, best_sc
	local any_non_recipe = false
	local bought_at = (buyer and buyer.bought_at) or nil
	for _, part in ipairs(offer.parts or {}) do
		local bought_recently = bought_at and part.item and bought_at[part.item] and (os.clock() - bought_at[part.item]) < 2.6
		if not bought_recently and not part.owned and part.index ~= nil then
			local can_buy = (part.item and ITEM_IDS[part.item]) or B.part_panel_valid(part)
			if not part.recipe then
				any_non_recipe = true
				local p = part.price or 0
				if can_buy and part.index ~= skip_idx and not part.disabled and (not max_price or (p > 0 and p <= max_price)) then
					local sc = B.part_priority(part)
					if not best or sc > best_sc then best, best_sc = part, sc end
				end
			end
		end
	end
	if best then return best end
	-- Only allow buying the recipe once ALL non-recipe components are owned
	if any_non_recipe then return nil end
	for _, part in ipairs(offer.parts or {}) do
		if not part.owned and part.index ~= nil and part.index ~= skip_idx and not part.disabled then
			local can_buy = (part.item and ITEM_IDS[part.item]) or B.part_panel_valid(part)
			local p = part.price or 0
			if can_buy and (not max_price or (p > 0 and p <= max_price)) then
				return part
			end
		end
	end
	return nil
end

function B.find_offer(slot, item_name)
	for _, o in ipairs(shop.offers or {}) do
		if o.slot == slot and o.item == item_name then return o end
	end
	for _, o in ipairs(shop.offers or {}) do
		if o.item == item_name then return o end
	end
	return nil
end

-- Safe non-destructive swap if a strong completed item landed in backpack (6..8) while junk sits in main (0..5)
function B.try_swap_backpack()
	if B.swap_disabled or not selfplay_on() or shop_open() then return end
	local t = os.clock()
	if t < (B.swap_next or 0) then return end
	B.swap_next = t + 2.0
	local hero = Heroes.GetLocal()
	if not hero then return end
	local v = B.stats_view()
	local prof = hero_profile(v)

	-- Verify previous attempt once before trying anything else
	if B.pending_swap then
		local ps = B.pending_swap
		B.pending_swap = nil
		local cur = NPC.GetItemByIndex(hero, ps.dst)
		if cur and Entity.GetIndex(cur) == ps.idx then
			B.swap_fails = 0
			Log.Write(string.format("[Build] Переложил %s из рюкзака в слот %d вместо %s", ps.bp_name, ps.dst, ps.old_name))
		else
			B.swap_fails = (B.swap_fails or 0) + 1
			if B.swap_fails >= 3 then B.swap_disabled = true end
			return
		end
	end

	local boots_main = 0
	for slot = 0, 5 do
		local it = NPC.GetItemByIndex(hero, slot)
		local d = it and ITEM_DATA[Ability.GetName(it)]
		if d and d.boots then boots_main = boots_main + 1 end
	end

	-- Bonus value for already-socketed augments so augmented items (e.g. Mekansm w/ 2 gems) move out of backpack into 0..5!
	local sock_bonus = {}
	local gv = read_grid(true)
	if gv and gv.cells then
		for _, cell in ipairs(gv.cells) do
			local filled = 0
			for _, sk in ipairs(cell.sockets or {}) do
				if not sk.empty then
					filled = filled + ((sk.rarity or 1) >= 3 and 2 or 1)
				end
			end
			if filled > 0 then sock_bonus[cell.slot] = filled * 340 end
		end
	end

	local best_bp
	for slot = 6, 8 do
		local it = NPC.GetItemByIndex(hero, slot)
		if it then
			local name = Ability.GetName(it)
			local ok_r, is_rec = pcall(Item.IsRecipe, it)
			if not (ok_r and is_rec) and not B.is_raw_component(name) and not B.EARLY_JUNK[name] then
				local k = B.keep_score(name, prof, v, nil) + (sock_bonus[slot] or 0)
				if not best_bp or k > best_bp.keep then
					best_bp = {slot = slot, item = it, name = name, keep = k, boots = ITEM_DATA[name] and ITEM_DATA[name].boots == true}
				end
			end
		end
	end
	if not best_bp then return end

	local worst_main
	for slot = 0, 5 do
		local it = NPC.GetItemByIndex(hero, slot)
		if not it then
			worst_main = {slot = slot, name = "<empty>", keep = 0}
			break
		end
		local name = Ability.GetName(it)
		local is_b = ITEM_DATA[name] and ITEM_DATA[name].boots == true
		local k = B.keep_score(name, prof, v, nil) + (sock_bonus[slot] or 0)
		if best_bp.boots then
			if is_b and (not worst_main or k < worst_main.keep) then
				worst_main = {slot = slot, name = name, keep = k}
			end
		elseif not (is_b and boots_main <= 1) then
			if not worst_main or k < worst_main.keep then
				worst_main = {slot = slot, name = name, keep = k}
			end
		end
	end
	if not worst_main then return end
	if worst_main.name ~= "<empty>" and best_bp.keep < worst_main.keep + 350 then return end

	local item_idx = Entity.GetIndex(best_bp.item)
	local hero_idx = Entity.GetIndex(hero)
	local s_key = tostring(item_idx) .. ":" .. tostring(worst_main.slot)
	if B.swap_tried[s_key] then return end
	B.swap_tried[s_key] = true

	local hud = Panorama.GetPanelByName("DotaHud", false)
	if not (hud and hud:IsValid()) then return end
	local js = string.format(
		"try{var ot=(typeof dotaunitorder_t!=='undefined'&&dotaunitorder_t.DOTA_UNIT_ORDER_MOVE_ITEM)||19;var oi=(typeof PlayerOrderIssuer_t!=='undefined'&&PlayerOrderIssuer_t.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY)||3;if(typeof Game!=='undefined'&&Game.PrepareUnitOrders){Game.PrepareUnitOrders({OrderType:ot,TargetIndex:%d,AbilityIndex:%d,UnitIndex:%d,OrderIssuer:oi,Queue:false,ShowEffects:false});}}catch(e){}",
		math.floor(worst_main.slot), math.floor(item_idx), math.floor(hero_idx)
	)
	local ok_js = pcall(Engine.RunScript, js, hud)
	if ok_js then
		B.pending_swap = {dst = worst_main.slot, idx = item_idx, bp_name = best_bp.name, old_name = worst_main.name}
	end
end

B.REROLL_JS_1 = [[
try {
  var root = $.GetContextPanel();
  if (root && root.id !== 'RerollItem' && root.FindChildTraverse) {
    var found = root.FindChildTraverse('RerollItem');
    if (found) root = found;
  }
  if (root && root.IsValid && root.IsValid()) {
    var target = null;
    var walk = function(p, depth) {
      if (!p || depth > 5 || target) return;
      if (p.visible === false) return;
      var pt = p.paneltype || '';
      var pid = (p.id || '').toLowerCase();
      if (p !== root && (pt === 'Button' || pt === 'TextButton' || pid.indexOf('button') !== -1 || pid.indexOf('btn') !== -1)) {
        if (p.enabled !== false && (!p.BHasClass || !p.BHasClass('Disabled'))) {
          target = p;
          return;
        }
      }
      var n = p.GetChildCount ? p.GetChildCount() : 0;
      for (var i = 0; i < n; i++) walk(p.GetChild(i), depth + 1);
    };
    walk(root, 0);
    $.DispatchEvent('Activated', target || root, 'mouse');
  }
} catch (e) {}
]]

B.REROLL_JS_2 = [[
try {
  var root = $.GetContextPanel();
  if (root && root.id !== 'RerollItem' && root.FindChildTraverse) {
    var found = root.FindChildTraverse('RerollItem');
    if (found) root = found;
  }
  if (root && root.IsValid && root.IsValid()) {
    $.DispatchEvent('Activated', root, 'mouse');
    var n = root.GetChildCount ? root.GetChildCount() : 0;
    for (var i = 0; i < n; i++) {
      var ch = root.GetChild(i);
      if (ch && ch.visible !== false && ch.enabled !== false) {
        var pt = ch.paneltype || '';
        if (pt === 'Button' || pt === 'TextButton') {
          $.DispatchEvent('Activated', ch, 'keyboard');
          break;
        }
      }
    }
  }
} catch (e) {}
]]

function B.shop_signature()
	local parts = {}
	for _, o in ipairs(shop.offers or {}) do
		parts[#parts + 1] = tostring(o.item or "?") .. ":" .. tostring(o.cost or o.price or 0)
	end
	for _, e in ipairs((shop.specials and shop.specials.scrolls) or {}) do
		parts[#parts + 1] = "s:" .. tostring(e.aug and e.aug.ability or "?") .. ":" .. tostring(e.price or 0)
	end
	for _, e in ipairs((shop.specials and shop.specials.offers) or {}) do
		parts[#parts + 1] = "o:" .. tostring(e.item or "?") .. ":" .. tostring(e.price or 0)
	end
	parts[#parts + 1] = "r:" .. tostring(shop.specials and shop.specials.reroll or -1)
	return table.concat(parts, "|")
end

function B.free_total_slots()
	local hero = Heroes.GetLocal()
	if not hero then return 0 end
	local free = 0
	for slot = 0, 8 do
		if not NPC.GetItemByIndex(hero, slot) then free = free + 1 end
	end
	return free
end

-- NOTE: dispatch Activated ONCE only (double-dispatching on child + parent toggles pin ON then OFF!).
B.TOGGLE_PIN_JS = [[
try {
  var p = $.GetContextPanel();
  if (p && p.IsValid && p.IsValid()) {
    var target = p;
    var pt = p.paneltype || '';
    if (pt !== 'Button' && pt !== 'ToggleButton' && p.GetChildCount) {
      var n = p.GetChildCount();
      for (var i = 0; i < n; i++) {
        var ch = p.GetChild(i);
        if (ch && ch.visible !== false) {
          var ct = ch.paneltype || '';
          if (ct === 'Button' || ct === 'ToggleButton') { target = ch; break; }
        }
      }
    }
    $.DispatchEvent('Activated', target, 'mouse');
  }
} catch (e) {}
]]

function B.toggle_pin_by_slot_js(slot_idx, mode)
	local hud = Panorama.GetPanelByName("DotaHud", false)
	if not (hud and hud:IsValid()) then return false end
	local js = string.format([[
try {
  var hud = $.GetContextPanel();
  var c = hud && hud.FindChildTraverse ? hud.FindChildTraverse('BasicItemsContainer') : null;
  var card = c && c.GetChild ? c.GetChild(%d) : null;
  var mode = %d;
  if (card && card.visible !== false) {
    var cr = card.GetPositionWithinWindow ? card.GetPositionWithinWindow() : {x: 0, y: 0};
    var cw = card.actuallayoutwidth || 280;
    var found = null, btnFallback = null, geomFallback = null;
    var walk = function(p, d) {
      if (!p || d > 6 || p.visible === false) return;
      var pid = (p.id || '').toLowerCase();
      if (pid === 'itemcomponentcontainer') return;
      var pt = p.paneltype || '';
      var hasCls = p.BHasClass && (p.BHasClass('PinButton') || p.BHasClass('LockButton') || p.BHasClass('Pin')
        || p.BHasClass('PinToggle') || p.BHasClass('PinIcon') || p.BHasClass('FreezeButton'));
      if (pid.indexOf('pin') !== -1 || pid.indexOf('lock') !== -1 || pid.indexOf('freeze') !== -1 || pid.indexOf('keep') !== -1 || hasCls) {
        if (pt === 'Button' || pt === 'ToggleButton' || pt === 'TextButton') { found = p; return; }
        if (!found) found = p;
      }
      var w = p.actuallayoutwidth || 0, h = p.actuallayoutheight || 0;
      if (!btnFallback && (pt === 'Button' || pt === 'ToggleButton' || pt === 'TextButton') && w >= 14 && w <= 72 && h >= 14 && h <= 72) {
        btnFallback = p;
      }
      if (!geomFallback && pt !== 'Label' && pt !== 'DOTAItemImage' && w >= 18 && w <= 52 && h >= 18 && h <= 52 && Math.abs(w - h) <= 10) {
        var pp = p.GetPositionWithinWindow ? p.GetPositionWithinWindow() : {x: 0, y: 0};
        var relY = pp.y - cr.y;
        var relCx = Math.abs((pp.x + w * 0.5) - (cr.x + cw * 0.5));
        if (relY >= 14 && relY <= 130 && relCx <= cw * 0.30) {
          geomFallback = p;
        }
      }
      var n = p.GetChildCount ? p.GetChildCount() : 0;
      for (var i = 0; i < n; i++) walk(p.GetChild(i), d + 1);
    };
    walk(card, 0);
    var tgt = found || btnFallback || geomFallback;
    if (tgt && mode === 2 && tgt.GetParent) {
      var par = tgt.GetParent();
      if (par && par !== card && (par.paneltype === 'Button' || par.paneltype === 'ToggleButton' || (par.actuallayoutwidth || 999) <= 90)) {
        tgt = par;
      }
    }
    if (tgt) {
      $.DispatchEvent('Activated', tgt, 'mouse');
    }
  }
} catch (e) {}
]], math.floor(slot_idx or 0), math.floor(mode or 1))
	local ok = pcall(Engine.RunScript, js, hud)
	return ok == true
end

-- Auto-click helper for "CRAFTABLE FROM INVENTORY:" recipe buttons (fallback when recipe ID is unknown)
B.BUY_CRAFT_JS = [[
try {
  var root = $.GetContextPanel();
  var badRe = /(life|reroll|refresh|replace|tome|socket|scroll|enchant|lock|pin|tool|жизн|обнов|переброс|заменит|сменит|свиток|свитк|сокет|ячейк|реролл|книг|фолиант|примочк|закреп)/i;
  var isBad = function(p) {
    if (!p) return false;
    var s = String(p.id || '') + ' ' + String(p.className || '');
    if (badRe.test(s)) return true;
    if (p.paneltype === 'Label' && p.text && badRe.test(String(p.text))) return true;
    return false;
  };
  var hasBadTree = function(p, d) {
    if (!p || d > 4) return false;
    if (isBad(p)) return true;
    var n = p.GetChildCount ? p.GetChildCount() : 0;
    for (var i = 0; i < n; i++) {
      if (hasBadTree(p.GetChild(i), d + 1)) return true;
    }
    return false;
  };
  if (root && root.IsValid && root.IsValid() && root.visible !== false) {
    var anc = root;
    for (var k = 0; k < 3 && anc; k++) {
      if (isBad(anc)) return;
      anc = anc.GetParent ? anc.GetParent() : null;
    }
    var tgt = root;
    var pt = root.paneltype || '';
    if (pt !== 'Button' && pt !== 'TextButton' && pt !== 'ToggleButton' && root.GetChildCount) {
      var walk = function(p, d) {
        if (!p || d > 3 || tgt !== root || p.visible === false || isBad(p)) return;
        var ct = p.paneltype || '';
        if ((ct === 'Button' || ct === 'TextButton' || ct === 'ToggleButton') && p.enabled !== false && !hasBadTree(p, 0)) {
          tgt = p; return;
        }
        var n = p.GetChildCount ? p.GetChildCount() : 0;
        for (var i = 0; i < n; i++) walk(p.GetChild(i), d + 1);
      };
      walk(root, 0);
    }
    if (hasBadTree(tgt, 0)) return;
    $.DispatchEvent('Activated', tgt, 'mouse');
  }
} catch (e) {}
]]

-- Auto-click helper for "CRAFTABLE FROM INVENTORY:" recipe buttons (Way 2: root search by itemname / price / index)
function B.buy_craft_by_root_js(craft_idx, item_name, price)
	local hud = Panorama.GetPanelByName("DotaHud", false)
	if not (hud and hud:IsValid()) then return false end
	local safe_name = tostring(item_name or ""):gsub("[^%w_]", "")
	local js = string.format([[
try {
  var hud = $.GetContextPanel();
  var basic = hud && hud.FindChildTraverse ? hud.FindChildTraverse('BasicItemsContainer') : null;
  if (!basic) return;
  var root = basic;
  for (var k = 0; k < 5; k++) {
    if (!root.GetParent || !root.GetParent()) break;
    root = root.GetParent();
    var rid = (root.id || '').toLowerCase();
    if (rid.indexOf('shop') !== -1 && rid.indexOf('container') === -1) break;
  }
  var skip = {'BasicItemsContainer':1,'EnchantmentScrollsContainer':1,'LimitedTimeOffersContainer':1,'LifeItem':1,'RerollItem':1};
  var badRe = /(life|reroll|refresh|replace|tome|socket|scroll|enchant|lock|pin|tool|жизн|обнов|переброс|заменит|сменит|свиток|свитк|сокет|ячейк|реролл|книг|фолиант|примочк|закреп)/i;
  var box = null, foundHdr = false;
  var cids = [
    'CraftableItemsContainer','CraftableFromInventory','CraftableContainer','InventoryCraftContainer',
    'CraftableRecipesContainer','CraftableItems','RecipeUpgradesContainer','UpgradeItemsContainer',
    'InventoryUpgradesContainer','AvailableUpgradesContainer','AvailableRecipesContainer',
    'CombineItemsContainer','QuickCraftContainer','QuickUpgradeContainer','OwnedRecipesContainer',
    'ShopCraftableContainer','BottomCraftContainer','CraftableRow','CraftableRecipes','RecipeBar','CraftableBar'
  ];
  for (var ci = 0; ci < cids.length; ci++) {
    var cp = root.FindChildTraverse ? root.FindChildTraverse(cids[ci]) : null;
    if (cp && cp.visible !== false) { box = cp; break; }
  }
  if (!box) {
    var hdrRe = /(CRAFTABLE|FROM INVENTORY|READY TO CRAFT|CAN BE CRAFTED|AVAILABLE RECIPE|AVAILABLE UPGRADE|МОЖНО СОБРАТ|МОЖНО СКРАФТ|МОЖНО СОЗДАТ|МОЖНО УЛУЧШ|ИЗ ИНВЕНТАР|ИЗ ПРЕДМЕТОВ|ДОСТУПНЫЕ РЕЦЕПТ|ДОСТУПНЫЕ УЛУЧШ|ДОСТУПНО ДЛЯ СБОРК|ГОТОВО К СБОРК|СОБРАТЬ ИЗ|СБОРКА ИЗ|КРАФТ ИЗ|РЕЦЕПТЫ ИЗ)/i;
    var findHdr = function(p, d) {
      if (!p || box || d > 8 || p.visible === false || skip[p.id || '']) return;
      if (p.paneltype === 'Label' && p.text) {
        if (hdrRe.test(String(p.text))) {
          box = p.GetParent ? p.GetParent() : null;
          foundHdr = true;
          return;
        }
      }
      var n = p.GetChildCount ? p.GetChildCount() : 0;
      for (var i = 0; i < n; i++) findHdr(p.GetChild(i), d + 1);
    };
    findHdr(root, 0);
  }
  if (!box) return;
  var scale = Math.max(1.0, (hud.actuallayoutwidth || 1920) / 1920);
  var maxW = Math.max(460, 420 * scale);
  var maxH = Math.max(150, 140 * scale);
  var wantName = '%s';
  var wantPrice = %d;
  var wantIdx = %d;
  var btns = [];
  var walk = function(p, d) {
    if (!p || d > 5 || p.visible === false) return;
    var pid = p.id || '';
    if (skip[pid] || badRe.test(pid)) return;
    var w = p.actuallayoutwidth || 0, h = p.actuallayoutheight || 0;
    var pp = p.GetPositionWithinWindow ? p.GetPositionWithinWindow() : {x:0,y:0};
    if (w >= 55 && w <= maxW && h >= 22 && h <= maxH) {
      var hasImg = false, bad = false, iname = '', pnum = -1;
      var scan = function(q, qd) {
        if (!q || bad || qd > 4 || q.visible === false) return;
        if (skip[q.id || ''] || badRe.test(q.id || '')) { bad = true; return; }
        if (q.paneltype === 'DOTAItemImage') { hasImg = true; if (q.itemname) iname = String(q.itemname); }
        else if (q.paneltype === 'Label' && q.text) {
          if (badRe.test(String(q.text))) { bad = true; return; }
          var dig = String(q.text).replace(/[^\d]/g, '');
          if (dig === '0' || (dig.length >= 2 && dig.length <= 5)) pnum = parseInt(dig, 10);
        }
        var cn = q.GetChildCount ? q.GetChildCount() : 0;
        for (var j = 0; j < cn; j++) scan(q.GetChild(j), qd + 1);
      };
      scan(p, 0);
      if (!bad && hasImg && pnum >= 0) {
        btns.push({p: p, x: pp.x, name: iname, price: pnum});
        return;
      }
    }
    var n = p.GetChildCount ? p.GetChildCount() : 0;
    for (var i = 0; i < n; i++) walk(p.GetChild(i), d + 1);
  };
  walk(box, 0);
  if (btns.length === 0 && foundHdr && box !== root && box.GetParent) {
    var gp = box.GetParent();
    if (gp && gp !== root && !skip[gp.id || '']) {
      var rh = root.actuallayoutheight || 1080;
      if ((gp.actuallayoutheight || 0) <= rh * 0.55) walk(gp, 0);
    }
  }
  btns.sort(function(a, b) { return a.x - b.x; });
  var pick = null;
  for (var i = 0; i < btns.length; i++) {
    if (wantName && btns[i].name && btns[i].name === wantName) { pick = btns[i].p; break; }
  }
  if (!pick && wantPrice >= 0) {
    for (var i = 0; i < btns.length; i++) {
      if (btns[i].price === wantPrice && (!wantName || !btns[i].name)) { pick = btns[i].p; break; }
    }
  }
  if (pick && wantIdx >= -1) $.DispatchEvent('Activated', pick, 'mouse');
} catch (e) {}
]], safe_name, math.floor(price or 0), math.floor(craft_idx or 0))
	local ok = pcall(Engine.RunScript, js, hud)
	return ok == true
end

B.BUY_PANEL_JS = [[
try {
  var root = $.GetContextPanel();
  if (root && root.IsValid && root.IsValid()) {
    var target = null;
    var walk = function(p, depth) {
      if (!p || depth > 5 || target) return;
      if (p.visible === false) return;
      var pid = (p.id || '').toLowerCase();
      if (pid.indexOf('pin') !== -1 || pid.indexOf('lock') !== -1) return;
      var pt = p.paneltype || '';
      if (pt === 'Button' || pt === 'TextButton' || pid.indexOf('buy') !== -1 || pid.indexOf('purchase') !== -1) {
        if (p.enabled !== false && (!p.BHasClass || !p.BHasClass('Disabled'))) {
          target = p;
          return;
        }
      }
      var n = p.GetChildCount ? p.GetChildCount() : 0;
      for (var i = 0; i < n; i++) walk(p.GetChild(i), depth + 1);
    };
    walk(root, 0);
    $.DispatchEvent('Activated', target || root, 'mouse');
  }
} catch (e) {}
]]

function B.buy_row_by_root_js(slot_idx, row_idx, vis_idx)
	local hud = Panorama.GetPanelByName("DotaHud", false)
	if not (hud and hud:IsValid()) then return false end
	local js = string.format(
		"try{var hud=$.GetContextPanel();var c=hud&&hud.FindChildTraverse?hud.FindChildTraverse('BasicItemsContainer'):null;if(c){var card=c.GetChild(%d);var rows=card&&card.FindChildTraverse?card.FindChildTraverse('ItemComponentContainer'):null;if(rows){var row=rows.GetChild(%d);if(!row||row.visible===false){var vi=0;var n=rows.GetChildCount();for(var i=0;i<n;i++){var r=rows.GetChild(i);if(r&&r.visible!==false){if(vi===%d){row=r;break;}vi++;}}}if(row&&row.visible!==false){var btn=null;var walk=function(p,d){if(!p||d>4||btn||p.visible===false)return;var pt=p.paneltype||'';if((pt==='Button'||pt==='TextButton')&&p.enabled!==false&&(!p.BHasClass||!p.BHasClass('Disabled'))){btn=p;return;}var m=p.GetChildCount?p.GetChildCount():0;for(var j=0;j<m;j++)walk(p.GetChild(j),d+1);};walk(row,0);$.DispatchEvent('Activated',btn||row,'mouse');}}}}catch(e){}",
		math.floor(slot_idx or 0), math.floor(row_idx or 0), math.floor(vis_idx or 0)
	)
	local ok = pcall(Engine.RunScript, js, hud)
	return ok == true
end

function B.toggle_pin_panel(panel)
	if not panel then return false end
	local ok_v, val = pcall(panel.IsValid, panel)
	if not (ok_v and val) then return false end
	local ok_js = pcall(Engine.RunScript, B.TOGGLE_PIN_JS, panel)
	return ok_js == true
end

-- Count owned parts on a card, separating real bought components from the free default starting item_boots.
function B.card_part_counts(offer)
	local owned_all, owned_real, missing_n, non_rec_miss = 0, 0, 0, 0
	for _, pt in ipairs(offer.parts or {}) do
		if pt.owned then
			owned_all = owned_all + 1
			if pt.item ~= "item_boots" then
				owned_real = owned_real + 1
			end
		else
			missing_n = missing_n + 1
			if not pt.recipe then non_rec_miss = non_rec_miss + 1 end
		end
	end
	return owned_all, owned_real, missing_n, non_rec_miss
end

-- Auto-pin/unpin needed build cards (partially crafted, core targets, direct upgrade steps) and strong augments
-- Direct Valve server net-event for toggling shop card pin/lock (verified via dc_action_dumper):
-- CClientMsg_CustomGameEvent (280) "dark_carnival_lock_item" { item_index = <0-based slot> }
function B.send_lock_item(slot_idx, item_name, want_lock)
	if slot_idx == nil then return false end
	local idx = math.floor(slot_idx)
	if idx < 0 then return false end
	B.locked_slots = B.locked_slots or {}
	local ok = pcall(net.send, "dark_carnival_lock_item", {{"item_index", idx}})
	if not ok then return false end
	if want_lock then
		B.locked_slots[idx] = item_name or true
	else
		B.locked_slots[idx] = nil
	end
	return true
end

-- Score every shop card to choose up to 2 best unaffordable wanted cards (plus any actively started crafts!)
-- Works at ANY gold level (even 249g!) while respecting the max-items cap (default 7) and capping to top 2 pins.
function B.manage_pins(money)
	if not (ui.auto_pin and ui.auto_pin:Get()) then return false end
	local t = os.clock()
	if t < (buyer.pin_next or 0) then return false end
	buyer.pin_tries = buyer.pin_tries or {}
	buyer.crafted_items = buyer.crafted_items or {}
	local save_it = shop.save_target and shop.save_target.kind ~= "craft" and shop.save_target.item or nil
	local counts = shop.counts or {}
	local v = shop.view
	local st = shop.state

	-- Score every shop card to choose up to 2 best unaffordable wanted cards (plus any actively started crafts!)
	local want_map, cands = {}, {}
	for _, o in ipairs(shop.offers or {}) do
		if o.item and o.slot ~= nil then
			local owned_all, owned_real, missing_n = B.card_part_counts(o)
			local eff_owned = math.max(owned_all, B.effective_owned_parts(o, counts))
			local already_have = B.count_owned(o.item) > 0
			local is_banned = B.NEVER_BUY[o.item] == true
			local is_curse_noncore = (o.aug_fit == "curse") and not o.is_core
			local c_parent, _, c_depth, c_boot_p = B.core_part_of(o.item, v, counts)
			local c_pair = B.owned_pair_upgrade(o.item, counts, v)
			local is_guided_boot = o.is_boots_upgrade and (o.is_core or c_boot_p or (o.mult or 0) >= 1.0)
			local started_craft = owned_real > 0 or buyer.crafted_items[o.item] == true
			local cap_ok = B.cap_allows(o.item, eff_owned, st, o.is_core, o.cost, c_pair ~= nil, o.pinned)
			-- Preserve an already-pinned wanted card even once affordable (don't unpin it right before buying it!)
			if (not already_have) and (not is_banned) and (not is_curse_noncore) and missing_n > 0
				and (started_craft or cap_ok) and ((o.cost or 0) > money or o.pinned) then
				local gain_ok = started_craft or (o.gain == nil) or (o.gain > 0)
				local is_good_part = c_parent ~= nil and c_depth == 1 and (o.mult or 0) >= 0.90 and not B.is_raw_component(o.item)
				local is_good_upg = (o.is_upgrade and owned_real > 0 and (o.mult or 0) >= 0.85) or is_guided_boot
				local is_wanted = started_craft
					or (gain_ok and (
						(save_it ~= nil and o.item == save_it)
						or (o.is_core and (o.mult or 0) >= 0.88)
						or (c_pair ~= nil and (o.mult or 0) >= 0.85)
						or is_good_part
						or is_good_upg
						or (o.pinned and (o.mult or 0) >= 0.84)
					))
				if is_wanted then
					local pri = (started_craft and 5000 or 0)
						+ (o.is_core and 2900 or 0)
						+ (c_pair and 1800 or 0)
						+ (is_good_upg and 1400 or 0)
						+ (is_guided_boot and 1200 or 0)
						+ (is_good_part and 950 or 0)
						+ ((save_it and o.item == save_it) and 1100 or 0)
						+ ((o.mult or 0) * 500)
					cands[#cands + 1] = {o = o, pri = pri, force = started_craft}
				end
			end
		end
	end
	-- Pin contest with INERTIA (user report: save target kept nudging the two good pins out by 1-2 points,
	-- churning sange -> veil -> yasha -> janggo inside ONE visit). A card we already pinned gets +1500 in the
	-- contest, and the active save target (the thing we're saving gold for) is auto-reserved a slot - it must
	-- be beaten by a REAL margin, not by evaluation noise. A pinned card loses its slot only to a much better
	-- card or to invalidation (owned/banned/curse/cap-blocked/missing nothing), never to a point or two.
	local cand_score = {}
	for _, c in ipairs(cands) do
		local sc = c.pri + (c.o.pinned and 1500 or 0)
		if save_it and c.o.item == save_it then sc = sc + 2600 end
		c.score = sc
		cand_score[c.o] = sc
	end
	table.sort(cands, function(a, b) return (a.score or 0) > (b.score or 0) end)
	-- Hard cap at 2 pinned shop cards (leave at least 1 of 3 slots rotating every backstage so Aghanim's/Octarine/T3 boots can roll!).
	local max_pins = 2
	local kept_pins = 0
	for _, c in ipairs(cands) do
		if kept_pins < max_pins then
			want_map[c.o] = true
			kept_pins = kept_pins + 1
		end
	end
	-- Deterministic excess eviction: if more than max_pins are currently pinned, the LOWEST-scored
	-- un-wanted pinned cards are evicted first (before any 'mult < 0.82' style heuristic can misfire).
	local pinned_list = {}
	for _, o in ipairs(shop.offers or {}) do
		if o.pinned then
			pinned_list[#pinned_list + 1] = {o = o, score = cand_score[o] or -math.huge}
		end
	end
	table.sort(pinned_list, function(a, b) return a.score < b.score end)
	local excess = #pinned_list - max_pins
	local forced_unpin = {}
	for _, pl in ipairs(pinned_list) do
		if excess <= 0 then break end
		if not want_map[pl.o] then
			forced_unpin[pl.o] = true
			excess = excess - 1
		end
	end

	for _, o in ipairs(shop.offers or {}) do
		if o.item and o.slot ~= nil then
			local owned_all, owned_real, missing_n = B.card_part_counts(o)
			local eff_owned = math.max(owned_all, B.effective_owned_parts(o, counts))
			local already_have = B.count_owned(o.item) > 0
			local is_banned = B.NEVER_BUY[o.item] == true
			local is_curse_noncore = (o.aug_fit == "curse") and not o.is_core
			local started_craft = owned_real > 0 or buyer.crafted_items[o.item] == true
			local c_pair = B.owned_pair_upgrade(o.item, counts, v)
			local cap_ok = B.cap_allows(o.item, eff_owned, st, o.is_core, o.cost, c_pair ~= nil, o.pinned)
			local want_pin = want_map[o] == true
			local want_unpin = o.pinned and (already_have or is_banned or missing_n == 0 or is_curse_noncore
				or (not cap_ok and not started_craft)
				or forced_unpin[o] == true
				or ((not want_pin) and (o.mult or 0) < 0.82 and not started_craft))
			local pk = string.format("slot:%d:%s:%s", math.floor(o.slot), o.item, want_pin and "1" or "0")
			if (want_pin and not o.pinned) or want_unpin then
				-- dark_carnival_lock_item is a SERVER TOGGLE: send strictly ONCE per (slot, item, state) so we never unpin ourselves!
				local tries = buyer.pin_tries[pk] or 0
				if tries < 1 then
					buyer.pin_tries[pk] = 1
					-- Clear opposite-state guard in case we later want to unpin this same card after buying it
					local opp = string.format("slot:%d:%s:%s", math.floor(o.slot), o.item, want_pin and "0" or "1")
					buyer.pin_tries[opp] = nil
					if B.send_lock_item(o.slot, o.item, want_pin) then
						o.pinned = want_pin
						shop.next = 0
						buyer.pin_next = t + 0.35
						Log.Write(string.format("[Build] %s %s (слот %d, dark_carnival_lock_item)",
							want_pin and "Закрепили" or "Открепили",
							(o.item or "?"):gsub("^item_", ""), math.floor(o.slot + 1)))
						return true
					end
				end
			end
		end
	end
	-- Pin AUGMENTS header if a strong (non-curse) scroll is offered and we have empty sockets & lack gold right now
	local sp = shop.specials
	if sp and sp.aug_pin_panel then
		local emp = st and (st.empty_sockets or 0) or 1
		local want_aug_pin, all_weak_or_curse = false, true
		for _, sc in ipairs(sp.scrolls or {}) do
			if not sc.is_curse and sc.price and sc.price > 0 then
				local strong = sc.top_scroll or (sc.aug and (sc.aug.worth or 0) >= sc.price * 1.05)
				if strong and emp > 0 and sc.price > money then
					want_aug_pin = true
					all_weak_or_curse = false
				elseif strong then
					all_weak_or_curse = false
				end
			end
		end
		local apk = "aug:" .. (want_aug_pin and "1" or "0")
		if (want_aug_pin and not sp.aug_pinned) or (sp.aug_pinned and all_weak_or_curse and not want_aug_pin) then
			local tries = buyer.pin_tries[apk] or 0
			if tries < 2 then
				buyer.pin_tries[apk] = tries + 1
				if B.toggle_pin_panel(sp.aug_pin_panel) then
					shop.next = 0
					buyer.pin_next = t + 0.45
					Log.Write(string.format("[Build] %s слот примочек", want_aug_pin and "Закреплён" or "Откреплён"))
					return true
				end
			end
		end
	end
	return false
end

-- Recursive / step-by-step partial crafting:
-- Respects the max-items cap (default 7) and saves gold when a "CRAFTABLE FROM INVENTORY" recipe is ready!
function B.pick_partial_craft(money)
	local free_tot = B.free_total_slots()
	if free_tot <= 0 then return nil, nil end
	local cap = B.max_items_cap()
	local cur_cap = B.owned_cap_count(shop.state)
	-- Never nibble on small parts like Fluffy Hat (250g) if a ready "CRAFTABLE FROM INVENTORY" recipe is waiting for gold!
	local crafts = shop.specials and shop.specials.crafts or {}
	if #crafts > 0 and not buyer.craft_disabled then
		for _, cr in ipairs(crafts) do
			local ck = (cr.item or cr.kind or "?") .. ":" .. tostring(cr.slot or cr.index or 0)
			if not buyer.skip[ck] and cr.cost and cr.cost >= 0 and (cur_cap >= cap - 1 or money < cr.cost + 1200) then
				return nil, nil
			end
		end
	end
	local lam = shop.lambda or 0.90
	local st_item = shop.save_target and shop.save_target.kind ~= "craft" and shop.save_target.item or nil
	local st_cost = shop.save_target and shop.save_target.cost or 0
	local protect_save = st_item ~= nil and st_cost > 0 and money >= st_cost * 0.50
		and (shop.save_target.is_core == true or B.plan_index(st_item) ~= nil)
	local best_offer, best_part, best_score
	for _, o in ipairs(shop.offers or {}) do
		local k = (o.item or "?") .. ":" .. tostring(o.slot or 0)
		if o.parts and #o.parts >= 2 and o.slot ~= nil and not buyer.skip[k] and B.count_owned(o.item) == 0 then
			local owned_n, owned_real, _, non_rec_miss = B.card_part_counts(o)
			local is_curse_noncore = (o.aug_fit == "curse") and not o.is_core
			local is_save_card = st_item ~= nil and o.item == st_item
			-- Don't blow saved gold on an unrelated non-core partial craft (e.g. Specialist's Array when saving 1868/3340 for Soul Booster!)
			if protect_save and not is_save_card and owned_real == 0 and not o.is_core then
				-- skip
			else
			local full_item_c = B.item_cost(o.item, o.cost or 0)
			-- Avoid accumulating orphaned raw components at 5/6: only start a fresh partial craft at 5/6
			-- for a real core/save T3+ item (>= 3200g) when not already holding an un-upgraded raw part.
			local raw_held = 0
			if cur_cap >= cap - 1 and owned_real == 0 and shop.counts then
				for on, cnt in pairs(shop.counts) do
					if cnt > 0 and B.is_cap_item(on) and B.is_raw_component(on) and not (ITEM_DATA[on] and ITEM_DATA[on].boots) then
						raw_held = raw_held + cnt
					end
				end
			end
			local fresh_5_ok = (cur_cap < cap - 1) or (owned_real > 0) or (raw_held == 0 and full_item_c >= 3200 and (o.is_core or is_save_card))
			-- Fixed 6-item cap: at 6+ items ONLY partial-craft cards that DIRECTLY upgrade an item we ALREADY own!
			local allowed_by_cap = ((cur_cap < cap) and fresh_5_ok)
				or (owned_real > 0)
				or (o.is_boots_upgrade and owned_n > 0)
			local worth_craft = allowed_by_cap and (not is_curse_noncore) and (
				(owned_real > 0 and (o.mult or 0) >= 0.82)
				or (cur_cap < cap and o.is_core)
				or (cur_cap < cap - 1 and (o.mult or 0) >= 1.15 and (o.gain or 0) > lam * (o.cost or 0) * 0.95)
				or (cur_cap < cap and is_save_card)
			)
			local need_all = math.max(o.cost or 0, o.parts_sum or 0)
			if worth_craft and non_rec_miss > 0 and need_all > money then
				-- Keep >= 2 free backpack craft buffer slots when starting a fresh card; >= 1 when finishing an upgrade
				local slot_ok = (non_rec_miss == 1 and owned_n > 0) or (free_tot >= 2)
				if slot_ok then
					local pt = B.next_unowned_part(o, nil, money)
					if pt and not pt.recipe and (pt.price or 0) > 0 and (pt.price or 0) <= money then
						local pk = k .. ":p" .. tostring(pt.index)
						if not buyer.skip[pk] then
							local sc = (is_save_card and 2600 or 0)
								+ (o.is_core and 2600 or 0)
								+ (o.pinned and 1200 or 0)
								+ owned_real * 1100 + owned_n * 400
								+ (o.mult or 0) * 800
								+ B.part_priority(pt) * 0.15
								- (need_all - money) * 0.10
							if not best_score or sc > best_score then
								best_offer, best_part, best_score = o, pt, sc
							end
						end
					end
				end
			end
			end
		end
	end
	return best_offer, best_part
end

-- Late-game 6/6 weak-slot swap: when sitting on large excess gold (e.g. 6.5k-27k+) with no direct upgrade available,
-- safely replace 1 dead orphaned raw component (e.g. Blade of Alacrity / Talisman of Evasion) or wrong-boot-branch
-- item (e.g. Drums alongside Arcane Boots) ONLY when a strong finished T3/T4 card (>= 3800g) is affordable right now.
function B.try_swap_weak_slot(money, final_s, t)
	local min_gold = final_s and 4500 or 6500
	if (money or 0) < min_gold then return false end
	if (buyer.swaps or 0) >= 2 or t < (buyer.next_swap_t or 0) then return false end
	local st = shop.state
	local cap = B.max_items_cap()
	if not st or B.owned_cap_count(st) < cap then return false end
	-- Never swap while a ready, unskipped craftable recipe exists
	for _, cr in ipairs((shop.specials and shop.specials.crafts) or {}) do
		local ck = (cr.item or cr.kind or "?") .. ":" .. tostring(cr.slot or cr.index or 0)
			if not buyer.skip[ck] and cr.cost and cr.cost >= 0 and money >= cr.cost and not buyer.craft_disabled then
			return false
		end
	end
	local hero = Heroes.GetLocal()
	local player = Players and Players.GetLocal and Players.GetLocal() or nil
	if not (hero and player and Entity.IsAlive(hero)) then return false end

	-- 1) Confirm a strong, affordable T3/T4 replacement card is actually on screen and buyable after freeing 1 slot
	local best_card, best_cs = nil, -math.huge
	local free_now = B.free_total_slots()
	for _, o in ipairs(shop.offers or {}) do
		local k = (o.item or "?") .. ":" .. tostring(o.slot or 0)
		if o.item and o.parts and o.slot ~= nil and not buyer.skip[k]
			and not B.NEVER_BUY[o.item] and not B.EARLY_JUNK[o.item]
			and not (B.REMOVED_742 and B.REMOVED_742[o.item])
			and B.count_owned(o.item) == 0 then
			local od = ITEM_DATA[o.item]
			local is_dup_boot = od and od.boots == true and B.owned_boot_branch(shop.counts) ~= nil
			local need_g = math.max(o.cost or 0, o.parts_sum or 0)
			local full_c = B.item_cost(o.item, need_g)
			local mult = o.mult or 0
			local curse_bad = (o.aug_fit == "curse") and not o.is_core
			if (not is_dup_boot) and (not curse_bad) and full_c >= 3800 and need_g > 0 and money >= need_g
				and mult >= 1.05 and B.all_parts_buyable(o) then
				local _, _, _, non_rec_miss = B.card_part_counts(o)
				local req_slots = math.max(1, non_rec_miss or 1)
				if (free_now + 1) >= req_slots then
					local sc = full_c * mult + (o.is_core and 1800 or 0)
					if sc > best_cs then best_card, best_cs = o, sc end
				end
			end
		end
	end
	if not best_card then return false end
	local new_c = B.item_cost(best_card.item, best_card.cost or 0)

	-- 2) Count filled sockets per slot from affix grid (never throw away heavily-socketed core items!)
	local filled_by_slot = {}
	local gview = B.read_grid and B.read_grid(true) or nil
	if gview and gview.cells then
		for _, cell in ipairs(gview.cells) do
			if cell.slot ~= nil then
				local f = 0
				for _, sock in ipairs(cell.sockets or {}) do
					if not sock.empty then f = f + 1 end
				end
				filled_by_slot[cell.slot] = f
			end
		end
	end

	-- 3) Pick the weakest replaceable victim slot (0..8)
	local boot_br = B.owned_boot_branch(shop.counts)
	local victim, victim_nm, victim_c, victim_pri = nil, nil, 0, -math.huge
	for slot = 0, 8 do
		local it = NPC.GetItemByIndex(hero, slot)
		if it then
			local nm = Ability.GetName(it)
			if nm and B.is_cap_item(nm, it) then
				local d = ITEM_DATA[nm]
				local is_boot = d and d.boots == true
				local ok_c, ic = pcall(Item.GetCost, it)
				local oc = B.item_cost(nm, (ok_c and tonumber(ic)) or 1500)
				local used_by_card = B.is_part_of and B.is_part_of(nm, best_card.item, 1)
				local filled = filled_by_slot[slot] or 0
				if (not is_boot) and (not used_by_card) and oc < 2400 and filled <= 1 then
					local wrong_boot = B.is_wrong_boot_sibling(nm, boot_br)
					local is_raw = B.is_raw_component(nm)
					local is_junk = B.EARLY_JUNK[nm] == true
					local pri = nil
					if wrong_boot and new_c >= 3800 then
						pri = 5000 - filled * 800 - oc
					elseif (is_raw or is_junk) and oc <= 1500 and filled == 0 then
						pri = 4200 - oc
					elseif (is_raw or is_junk) and oc <= 1400 and filled == 1 and money >= 9000 and new_c >= oc + 3000 then
						pri = 3000 - oc
					elseif filled == 0 and oc <= 1950 and (best_card.mult or 0) >= 1.15 and new_c >= 4400
						and ((final_s and money >= 7500) or money >= 11000) then
						pri = 2200 - oc
					end
					if pri and pri > victim_pri then
						victim, victim_nm, victim_c, victim_pri = it, nm, oc, pri
					end
				end
			end
		end
	end
	if not victim then return false end

	-- Pin the replacement card first so nothing can lose it across the brief sell beat
	if ui.auto_pin and ui.auto_pin:Get() and not best_card.pinned and best_card.slot ~= nil then
		pcall(B.send_lock_item, best_card.slot, best_card.item, true)
		best_card.pinned = true
	end
	local sell_ord = Enum.UnitOrder and Enum.UnitOrder.DOTA_UNIT_ORDER_SELL_ITEM or 17
	local issuer = Enum.PlayerOrderIssuer and Enum.PlayerOrderIssuer.DOTA_ORDER_ISSUER_PASSED_UNIT_ONLY or 3
	local ok_sell = pcall(Player.PrepareUnitOrders, player, sell_ord, nil, Vector(0, 0, 0), victim, issuer, hero, false, false, false, true, "dc_build")
	if ok_sell then
		buyer.swaps = (buyer.swaps or 0) + 1
		buyer.next_swap_t = t + 3.0
		buyer.skip[(best_card.item or "?") .. ":" .. tostring(best_card.slot or 0)] = nil
		buyer.plan_logged = false
		Log.Write(string.format("[Build] Замена слабого слота: продаём %s (%dg) ради %s (%dg, gold=%d)",
			victim_nm:gsub("^item_", ""), math.floor(victim_c),
			best_card.item:gsub("^item_", ""), math.floor(new_c), math.floor(money)))
		return true
	end
	return false
end

function B.can_reroll(money, life, want_max_life)
	if not (ui.auto_reroll and ui.auto_reroll:Get()) then return false, nil end
	if buyer.reroll_blocked then return false, nil end
	local final_s = B.is_final_shop()
	local counts = shop.counts or {}
	-- NEVER reroll past an affordable, buyable pinned card (prevents rolling around the 6th pinned item!)
	for _, o in ipairs(shop.offers or {}) do
		if o.pinned and o.item and o.parts and o.slot ~= nil and not B.NEVER_BUY[o.item] then
			local k = (o.item or "?") .. ":" .. tostring(o.slot or 0)
			if not buyer.skip[k] and B.count_owned(o.item) == 0 then
				local need_g = math.max(o.cost or 0, o.parts_sum or 0)
				local owned_all = math.max(B.card_part_counts(o), B.effective_owned_parts(o, counts))
				local has_pair = B.owned_pair_upgrade(o.item, counts, shop.view) ~= nil
				if need_g > 0 and money >= need_g and (o.mult or 0) >= 0.80
					and B.cap_allows(o.item, owned_all, shop.state, o.is_core, o.cost, has_pair, true)
					and B.all_parts_buyable(o) and B.slots_can_fit(o) then
					return false, nil
				end
			end
		end
	end
	-- Only block reroll for save_target when it is an unpinned card (and never in the final pre-boss shop)
	if not final_s and shop.save_target and shop.save_target.kind ~= "craft" and not shop.save_target.pinned then
		return false, nil
	end
	local sp = shop.specials
	if not (sp and sp.reroll_ready and sp.reroll ~= nil and sp.reroll_panel and sp.reroll_panel:IsValid()) then
		return false, nil
	end
	local cost = sp.reroll
	if cost < 0 or cost > money then return false, nil end
	local st = shop.state
	local cap_n = B.owned_cap_count(st)
	local phase = B.build_phase(st, shop.view)
	local paid = buyer.rerolls or 0
	local has_open_sockets = st and (st.empty_sockets or 0) > 0 and not (B.sockets_full_sig and B.sockets_full_sig == B.inv_signature())
	-- Count pinned vs unpinned item offers so we never waste gold rerolling only 0-1 card!
	local pinned_offers, unpinned_offers = 0, 0
	for _, o in ipairs(shop.offers or {}) do
		if o.item then
			if o.pinned then pinned_offers = pinned_offers + 1 else unpinned_offers = unpinned_offers + 1 end
		end
	end
	local aug_pinned = sp.aug_pinned == true
	if cost == 0 then
		if (buyer.free_rerolls or 0) >= 6 then return false, nil end
		-- Skip even a free reroll if literally every item slot AND augments are pinned (or no open sockets)
		if unpinned_offers == 0 and (aug_pinned or not has_open_sockets) then return false, nil end
		-- User report: 2 pins spent, ONE leftover slot - rolling it is pointless for us. Also refuse a
		-- free reroll when we cannot afford ANY unpinned offer right now: the refresh replaces cards
		-- we are saving up for, and a cheaper roll-in is not a plan. (a paid reroll never happens at this gold)
		local any_buyable_now = false
		for _, o in ipairs(shop.offers or {}) do
			if o.item and not o.pinned then
				local need = math.max(o.cost or 0, o.parts_sum or 0)
				if need > 0 and money >= need then any_buyable_now = true break end
			end
		end
		local aug_use = has_open_sockets and not aug_pinned
		if not any_buyable_now and not aug_use then return false, nil end
		if pinned_offers >= 2 and unpinned_offers <= 1 and not aug_use then return false, nil end
		return true, 0
	end
	-- Hard low-gold floor: NEVER blow last gold (e.g. 200-900g) on a paid reroll when we can't afford anything after!
	if (not final_s and (money < 1200 or (money - cost) < 750))
		or (final_s and (money < 1000 or (money - cost) < 600)) then
		return false, nil
	end
	-- If 2+ item cards are pinned (only 0-1 slot would actually refresh), refuse paid rerolls unless truly rich
	-- or specifically hunting affix scrolls with open sockets!
	if unpinned_offers == 0 then
		if not (has_open_sockets and not aug_pinned and money >= (final_s and 1800 or 3200)) then
			return false, nil
		end
	elseif pinned_offers >= 2 and unpinned_offers <= 1 then
		local hunting_scroll = phase == "affixes" and has_open_sockets and not aug_pinned and money >= 2600
		local rich_single = (final_s and money >= 2600) or (money >= 5500 and (money - cost) >= 3200)
		if not hunting_scroll and not rich_single then
			return false, nil
		end
	end
	-- NEVER waste paid reroll gold while a ready "CRAFTABLE FROM INVENTORY" recipe is waiting to be combined!
	if not final_s then
		for _, cr in ipairs(sp.crafts or {}) do
			if cr.cost and cr.cost > 0 and money < cr.cost + 900 then
				return false, nil
			end
		end
		-- If we have a pinned save_target, don't spend paid reroll gold when close to affording it
		if shop.save_target and shop.save_target.cost and (shop.save_target.cost - money) <= 850 then
			return false, nil
		end
		-- Only protect gold for a LAST missing life (filled <= 1) when actually close to affording it!
		local last_life = life and (life.filled or 0) <= 1
		if last_life and life.price and money < life.price
			and money >= life.price * 0.72 and (life.price - money) <= 1100 then
			return false, nil
		end
	end
	-- Phase-aware paid reroll thresholds (scales up cleanly when sitting on 11k-27k+ late-game gold!)
	if final_s then
		local max_f = money >= 6000 and 12 or 6
		local max_fc = money >= 6000 and 2000 or 1200
		if money >= 1200 and paid < max_f and cost <= math.min(max_fc, money * 0.24) and (money - cost) >= 700 then
			return true, cost
		end
		return false, nil
	end
	if phase == "affixes" and has_open_sockets then
		local max_ap = money >= 9000 and 8 or 4
		if money >= 1600 and paid < max_ap and cost <= math.min(900, money * 0.16) and (money - cost) >= 900 then
			return true, cost
		end
		if money < 2400 then return false, nil end
	elseif cap_n >= B.max_items_cap() and money < 2400 then
		return false, nil
	end
	if st and (st.free or 0) <= 0 and (st.bp_free or 0) <= 0 and phase ~= "affixes" and money < 4200 then
		return false, nil
	end
	-- Detect completely weak / off-build / cursed shop (worth an affordable early reroll!)
	local all_weak = unpinned_offers >= 2
	for _, o in ipairs(shop.offers or {}) do
		if not o.pinned and (o.is_core or (o.mult or 0) >= 0.96) and o.aug_fit ~= "curse" then
			all_weak = false
			break
		end
	end
	if money >= 18000 then
		if paid < 12 and cost <= math.min(2400, money * 0.12) and (money - cost) >= 6500 then return true, cost end
	elseif money >= 11000 then
		if paid < 8 and cost <= math.min(1600, money * 0.14) and (money - cost) >= 4800 then return true, cost end
	elseif money >= 7000 then
		if paid < 6 and cost <= math.min(1200, money * 0.16) and (money - cost) >= 3400 then return true, cost end
	elseif money >= 4500 then
		if paid < 4 and cost <= math.min(800, money * 0.14) and (money - cost) >= 2600 then return true, cost end
	elseif money >= 2800 then
		if paid < 3 and cost <= math.min(500, money * 0.13) and (money - cost) >= 1700 then return true, cost end
	elseif money >= 1400 and unpinned_offers >= 2 and (all_weak or (st and (st.real_items or 0) <= 2)) then
		local max_p = all_weak and 2 or 1
		if paid < max_p and cost <= math.min(220, money * 0.12) and (money - cost) >= 1000 then return true, cost end
	end
	return false, nil
end

function B.trigger_reroll(way)
	local panel = shop.specials and shop.specials.reroll_panel
	if not (panel and panel:IsValid()) then
		panel = Panorama.GetPanelByName("DotaHud", false)
	end
	if not (panel and panel:IsValid()) then return false end
	local js = (way == 2) and B.REROLL_JS_2 or B.REROLL_JS_1
	local ok = pcall(Engine.RunScript, js, panel)
	return ok == true
end

-- JS helpers for socket picker (InventoryAugmentGrid):
-- 1) Click the exact socket panel directly (works for starting augments even without affix diff!)
B.CLICK_SOCKET_JS = [[
try {
  var p = $.GetContextPanel();
  if (p && p.IsValid && p.IsValid() && p.visible !== false) {
    var target = p;
    var pt = p.paneltype || '';
    if (pt !== 'Button' && pt !== 'TextButton' && p.GetChildCount) {
      var n = p.GetChildCount();
      for (var i = 0; i < n; i++) {
        var ch = p.GetChild(i);
        if (ch && ch.visible !== false && (ch.paneltype === 'Button' || ch.paneltype === 'TextButton')) {
          target = ch; break;
        }
      }
    }
    $.DispatchEvent('Activated', target, 'mouse');
  }
} catch (e) {}
]]

-- 2) Close the InventoryAugmentGrid prompt ("Choose a socket to apply this augment to") after placing an augment
B.CLOSE_GRID_JS = [[
try {
  var grid = $.GetContextPanel();
  if (grid && grid.IsValid && grid.IsValid()) {
    var closed = false;
    var ids = ['CloseButton', 'CancelButton', 'ExitButton', 'DismissButton', 'Close'];
    for (var i = 0; i < ids.length; i++) {
      var b = grid.FindChildTraverse ? grid.FindChildTraverse(ids[i]) : null;
      if (b && b.IsValid && b.IsValid() && b.visible !== false && b.enabled !== false) {
        $.DispatchEvent('Activated', b, 'mouse');
        closed = true;
        break;
      }
    }
    if (!closed) {
      var gp = grid.GetParent ? grid.GetParent() : null;
      var searchRoot = gp || grid;
      var gr = grid.GetPositionWithinWindow ? grid.GetPositionWithinWindow() : {x: 0, y: 0};
      var gw = grid.actuallayoutwidth || 0;
      var bestBtn = null, bestScore = -1e9;
      var walk = function(p, d) {
        if (!p || d > 4 || p.visible === false) return;
        var pid = (p.id || '').toLowerCase();
        var pt = p.paneltype || '';
        if (pid === 'inventorygrid') return;
        if ((pt === 'Button' || pt === 'TextButton') || pid.indexOf('close') !== -1 || pid.indexOf('cancel') !== -1) {
          var pw = p.actuallayoutwidth || 0, ph = p.actuallayoutheight || 0;
          if (pw >= 16 && pw <= 88 && ph >= 16 && ph <= 88 && p.enabled !== false) {
            var pos = p.GetPositionWithinWindow ? p.GetPositionWithinWindow() : {x: 0, y: 0};
            var isClose = (pid.indexOf('close') !== -1 || pid.indexOf('cancel') !== -1) ? 5000 : 0;
            var sc = isClose + (pos.x - gr.x) - (pos.y - gr.y) * 2;
            if (isClose > 0 || (gw > 200 && pos.x >= gr.x + gw * 0.72 && pos.y <= gr.y + 120)) {
              if (sc > bestScore) { bestScore = sc; bestBtn = p; }
            }
          }
        }
        var n = p.GetChildCount ? p.GetChildCount() : 0;
        for (var i = 0; i < n; i++) walk(p.GetChild(i), d + 1);
      };
      walk(grid, 0);
      if (!bestBtn && searchRoot !== grid) walk(searchRoot, 0);
      if (bestBtn) {
        $.DispatchEvent('Activated', bestBtn, 'mouse');
        closed = true;
      }
    }
    if (!closed) {
      try { $.DispatchEvent('Cancel', grid); } catch (e2) {}
      try { $.DispatchEvent('UIPopupButtonClicked', grid); } catch (e3) {}
    }
  }
} catch (e) {}
]]

B.HIDE_GRID_JS = [[
try {
  var grid = $.GetContextPanel();
  if (grid && grid.IsValid && grid.IsValid() && grid.BHasClass && grid.BHasClass('ShowGrid')) {
    grid.RemoveClass('ShowGrid');
  }
} catch (e) {}
]]

-- 3) Open an unassigned/starting loose augment icon sitting directly to the RIGHT of the inventory bar
-- (IMPORTANT: scan ALL of DotaHud, NOT CustomUIRoot — official Valve Dark Carnival HUD sits under HUDElements/DarkCarnivalGameHUD!)
B.OPEN_LOOSE_AUG_JS = [[
try {
  var hud = $.GetContextPanel();
  if (!hud || !hud.IsValid || !hud.IsValid()) return;
  var sw = hud.actuallayoutwidth || 1920;
  var sh = hud.actuallayoutheight || 1080;
  var inv = hud.FindChildTraverse ? (hud.FindChildTraverse('inventory_items') || hud.FindChildTraverse('inventory') || hud.FindChildTraverse('inventory_list_container')) : null;
  var invRight = sw * 0.72, invTop = sh * 0.80, invBot = sh;
  if (inv && inv.GetPositionWithinWindow && (inv.actuallayoutwidth || 0) > 40) {
    var ip = inv.GetPositionWithinWindow();
    invRight = ip.x + inv.actuallayoutwidth;
    invTop = ip.y;
    invBot = ip.y + (inv.actuallayoutheight || 180);
  }
  var best = null, bestPri = -1, bestY = -1;
  var skipId = function(id) {
    return id === 'inventoryaugmentgrid' || id === 'darkcarnivalshop' || id === 'shoppanel'
      || id === 'basicitemscontainer' || id === 'enchantmentscrollscontainer'
      || id === 'limitedtimeofferscontainer' || id === 'npcdialogpanel'
      || id === 'minimap_container' || id === 'minimap_block'
      || id === 'inventory_list_container' || id === 'inventory_backpack_list'
      || id === 'inventory_tpscroll_container' || id === 'inventory_neutral_slot_container'
      || id === 'abilities' || id === 'ability_list' || id === 'scoreboard'
      || id === 'topbar' || id === 'killcam' || id === 'shop' || id === 'quickbuy'
      || id === 'combat_events' || id === 'hudchat' || id === 'shop_launcher_block';
  };
  var isBagBtn = function(id, p) {
    return id.indexOf('backpack') !== -1 || id.indexOf('stash') !== -1 || id.indexOf('pouch') !== -1
      || id.indexOf('bag') !== -1 || id.indexOf('drawer') !== -1
      || (p.BHasClass && (p.BHasClass('AugmentBackpack') || p.BHasClass('BackpackButton')));
  };
  var walk = function(p, d) {
    if (!p || d > 13 || p.visible === false) return;
    var pid = (p.id || '').toLowerCase();
    if (skipId(pid)) return;
    if (pid.indexOf('inventory_slot_') === 0) return;
    if (p.BHasClass && (p.BHasClass('Hidden') || p.BHasClass('Empty') || p.BHasClass('EmptySocket') || p.BHasClass('ShopPanel') || p.BHasClass('Collapsed'))) return;
    if (p.actualopacity !== undefined && p.actualopacity <= 0.05) return;
    var pw = p.actuallayoutwidth || 0, ph = p.actuallayoutheight || 0;
    if (pw >= 22 && pw <= 115 && ph >= 22 && ph <= 115) {
      var pos = p.GetPositionWithinWindow ? p.GetPositionWithinWindow() : {x: 0, y: 0};
      var rightOfInv = (pos.x >= invRight - 18 && pos.x <= invRight + 190 && pos.y >= invTop - 55 && pos.y <= invBot + 25);
      var inBottomRight = (pos.y >= sh * 0.72 && pos.x >= sw * 0.54 && pos.x <= sw * 0.90);
      var isLooseId = pid.indexOf('looseaugment') !== -1 || pid.indexOf('pendingaugment') !== -1
        || pid.indexOf('unassignedaugment') !== -1 || pid.indexOf('floatingaugment') !== -1
        || pid.indexOf('freeaugment') !== -1 || pid.indexOf('heldaugment') !== -1
        || pid.indexOf('affixslot') !== -1 || pid.indexOf('augmentpickup') !== -1
        || pid.indexOf('queuedaugment') !== -1 || pid.indexOf('quickaugment') !== -1
        || pid.indexOf('groundaugment') !== -1 || pid.indexOf('activeaugment') !== -1;
      var hasAugWord = pid.indexOf('augment') !== -1 || pid.indexOf('affix') !== -1 || pid.indexOf('gear') !== -1
        || (p.BHasClass && (p.BHasClass('AugmentGear') || p.BHasClass('LooseAugment') || p.BHasClass('PendingAugment') || p.BHasClass('UnassignedAugment') || p.BHasClass('HasAugment')));
      var bag = isBagBtn(pid, p);
      var pt = p.paneltype || '';
      var isBtn = (pt === 'Button' || pt === 'ToggleButton' || pt === 'TextButton');
      var clickable = p;
      if (!isBtn && p.GetParent) {
        var par = p.GetParent();
        if (par && (par.paneltype === 'Button' || par.paneltype === 'ToggleButton' || par.paneltype === 'TextButton') && (par.actuallayoutwidth || 999) <= 130) {
          clickable = par;
        }
      }
      var pri = -1;
      if (isLooseId && !bag && p.enabled !== false) {
        pri = 5;
      } else if (rightOfInv && hasAugWord && !bag && pw >= 26 && ph >= 26 && p.enabled !== false) {
        pri = isBtn || clickable !== p ? 4 : 3;
      } else if (rightOfInv && !bag && pw >= 26 && pw <= 78 && ph >= 26 && ph <= 78 && Math.abs(pw - ph) <= 14 && isBtn && p.enabled !== false) {
        // Standalone square/round icon button sitting strictly right of inventory_items (green gear widget!)
        pri = 2;
      } else if (inBottomRight && hasAugWord && !bag && pw >= 28 && ph >= 28 && p.enabled !== false) {
        pri = 1;
      }
      // On equal priority, prefer lower icon (the green gear sits directly BELOW the brown backpack button!)
      if (pri > bestPri || (pri === bestPri && pri >= 2 && pos.y > bestY)) {
        best = clickable;
        bestPri = pri;
        bestY = pos.y;
      }
    }
    var n = p.GetChildCount ? p.GetChildCount() : 0;
    for (var i = 0; i < n; i++) walk(p.GetChild(i), d + 1);
  };
  walk(hud, 0);
  if (best) {
    $.DispatchEvent('Activated', best, 'mouse');
  }
} catch (e) {}
]]

function B.schedule_close_grid(t, delay)
	B.close_grid_plan = {at = (t or os.clock()) + (delay or 0.35), tries = 0}
end

function B.close_socket_grid(force_hide)
	local grid = find("InventoryAugmentGrid")
	if not grid then return false end
	local ok_v, val = pcall(grid.IsValid, grid)
	if not (ok_v and val) then return false end
	if not grid_open() then return true end
	pcall(Engine.RunScript, B.CLOSE_GRID_JS, grid)
	if force_hide then
		pcall(Engine.RunScript, B.HIDE_GRID_JS, grid)
	end
	sockets.next = 0
	return true
end

function B.tick_close_grid()
	local plan = B.close_grid_plan
	if not plan then return end
	local t = os.clock()
	if not grid_open() then
		B.close_grid_plan = nil
		sockets.view = nil
		return
	end
	if t < plan.at then return end
	plan.tries = (plan.tries or 0) + 1
	B.close_socket_grid(plan.tries >= 3)
	if plan.tries >= 4 then
		B.close_grid_plan = nil
	else
		plan.at = t + 0.45
	end
end

-- a bought scroll waits on the socket prompt; dark_carnival_move_affix answers it (slot -1)
local function socket_step()
	local job = buyer.socket
	if not job then return end
	local t = os.clock()
	-- If loose auto-socketing already moved the just-bought affix into a socket, clear silently without a 2.8s timeout!
	if job.started and B.socket_changed_at and B.socket_changed_at > job.started + 0.05 and (t - job.started) >= 0.45 then
		local has_new = false
		for idx in pairs(affix_set()) do
			if not job.before[idx] then has_new = true break end
		end
		if not has_new then
			buyer.socket = nil
			return
		end
	end
	if t > job.until_t then
		local why = job.why or "it never showed up"
		Log.Write("[Build] Примочка не вставлена: " .. why)
		if why:find("no empty socket", 1, true) then
			B.sockets_full_sig = B.inv_signature()
		end
		if grid_open() then B.schedule_close_grid(t, 0.15) end
		buyer.socket = nil
		return
	end
	if t < (job.next or 0) then return end
	job.next = t + 0.3
	local new
	for idx in pairs(affix_set()) do
		if not job.before[idx] then new = idx break end
	end
	if not new then return end
	local view = read_grid(true)
	if not view then job.why = "no socket grid" return end
	local hero = Heroes.GetLocal()
	local v = B.stats_view()
	local prof = hero_profile(v)
	local aug_hint = job.aug or view.placing
	local best, best_keep
	local seen = {}
	for _, cell in ipairs(view.cells) do
		local item = hero and NPC.GetItemByIndex(hero, cell.slot)
		local free = 0
		for _, sock in ipairs(cell.sockets) do
			if sock.empty then
				free = free + 1
				if item and cell.slot <= 5 then
					local keep = B.keep_score(Ability.GetName(item), prof, v, aug_hint)
					if not best or keep > best_keep then best, best_keep = {item = item, sock = sock}, keep end
				end
			end
		end
		if item then seen[#seen + 1] = string.format("%d:%d/%d", math.floor(cell.slot or 0), math.floor(free), #cell.sockets) end
	end
	if not best then
		job.why = "no empty socket (" .. table.concat(seen, " ") .. ")"
		return
	end
	B.sockets_full_sig = nil
	net.send("dark_carnival_move_affix", {{"affix", new}, {"dest_item", Entity.GetIndex(best.item)},
		{"dest_slot", -1}, {"dest_socket", best.sock.index}})
	Log.Write(string.format("[Build] Вставил примочку %d в %s (сокет %d | %s)",
		math.floor(new), Ability.GetName(best.item), math.floor(best.sock.index), table.concat(seen, " ")))
	if B.seen_affixes then B.seen_affixes[new] = true end
	B.slotted_affixes = B.slotted_affixes or {}
	B.slotted_affixes[new] = true
	-- Close the InventoryAugmentGrid prompt right after sending move_affix so it doesn't stay stuck open
	B.schedule_close_grid(t, 0.35)
	buyer.socket = nil
end

-- Auto-socket loose augments obtained outside the shop:
--   * starting augments from the Strange Exchange upgrade tree (starting_augment_1/2/3 -> goes into starting item_boots!)
--   * augments dropped from NPC dialogs, chests, floor pickups
-- Closes InventoryAugmentGrid cleanly once applied or if nothing valid can be placed.
function B.try_auto_socket_loose(sync_only)
	local t = os.clock()
	if t < (B.loose_next or 0) then return end
	local gopen = grid_open()
	local active_ui = gopen or shop_open() or B.pending_loose_move ~= nil or (B.loose_queue and #B.loose_queue > 0)
	-- Only scan Abilities.GetAll() rapidly while the socket grid/shop is open or loose augments are queued;
	-- during big combat waves (hundreds of creeps/abilities), check every 2.0s to prevent FPS spikes.
	B.loose_next = t + (active_ui and 0.30 or 2.0)
	local cur = affix_set()
	local tick_new = {}
	if not B.seen_affixes then
		-- Do NOT silently swallow starting augments that already exist on match start!
		-- Keep seen_affixes populated AND queue any unslotted starting affixes belonging to our hero.
		-- (Note: Entity.GetOwner is always nil on item_dark_carnival_affix_* entities in Dark Carnival.)
		B.seen_affixes = {}
		B.loose_queue = {}
		B.shop_new_affixes = {}
		local hk0 = hero_key():lower()
		local hp0 = hk0 ~= "" and ("item_dark_carnival_affix_" .. hk0 .. "_") or nil
		for _, ab in ipairs(Abilities.GetAll()) do
			local nm = (Ability.GetName(ab) or ""):lower()
			if nm:find("^item_dark_carnival_affix_") then
				local idx = Entity.GetIndex(ab)
				B.seen_affixes[idx] = true
				local is_hero_aff = (not hp0) or (nm:sub(1, #hp0) == hp0)
				local is_gen_aff = nm:find("^item_dark_carnival_affix_item_") ~= nil
					or nm:find("^item_dark_carnival_affix_support_") ~= nil
					or nm:find("^item_dark_carnival_affix_event_npc_") ~= nil
					or nm:find("^item_dark_carnival_affix_relic_") ~= nil
				if (is_hero_aff or is_gen_aff)
					and not nm:find("eldritch", 1, true)
					and not nm:find("glass_cannon", 1, true)
					and not nm:find("tiny_shrink", 1, true) then
					B.loose_queue[#B.loose_queue + 1] = idx
				end
			end
		end
	else
		B.loose_queue = B.loose_queue or {}
		B.shop_new_affixes = B.shop_new_affixes or {}
		for idx in pairs(cur) do
			if not B.seen_affixes[idx] then
				B.seen_affixes[idx] = true
				tick_new[#tick_new + 1] = idx
				if sync_only then
					B.shop_new_affixes[#B.shop_new_affixes + 1] = idx
				else
					B.loose_queue[#B.loose_queue + 1] = idx
				end
			end
		end
	end
	if sync_only then return end

	-- Prune affixes that no longer exist
	local kept = {}
	for _, idx in ipairs(B.loose_queue) do
		if cur[idx] then kept[#kept + 1] = idx end
	end
	B.loose_queue = kept

	local open = grid_open()
	local view = open and (sockets.view or read_grid()) or nil
	if open then
		if not view then return end
		if not view.advice and view.placing then
			view.advice = socket_advice(view, hero_profile(B.stats_view()))
		end
		B.loose_grid_since = B.loose_grid_since or t
		local age = t - B.loose_grid_since
		-- If the socket menu is open with NO augment being placed (leftover after insertion), close it!
		if not view.placing then
			if age >= 0.80 then
				B.loose_grid_since = nil
				B.schedule_close_grid(t, 0.05)
			end
			return
		end
		-- Never auto-socket cursed Eldritch augments into our equipped items; close the menu instead
		if view.placing.eldritch or (view.placing.rarity and view.placing.rarity < 0) then
			if age >= 1.2 then
				Log.Write("[Build] Пропускаем проклятую (Eldritch) примочку — закрываем окно сокетов")
				B.loose_grid_since = nil
				B.loose_next = t + 2.5
				B.schedule_close_grid(t, 0.05)
			end
			return
		end
		if age < 0.45 then return end
		local adv = view.advice
		if not (adv and adv.kind == "place" and adv.target and adv.target.cell and adv.target.sock) then
			-- No empty socket available (full inventory): remember signature and close the lingering window
			if age >= 2.2 then
				B.sockets_full_sig = B.inv_signature()
				B.loose_grid_since = nil
				B.loose_next = t + 2.0
				B.schedule_close_grid(t, 0.05)
			end
			return
		end
		local hero = Heroes.GetLocal()
		local item = hero and NPC.GetItemByIndex(hero, adv.target.cell.slot)
		if not item then return end
		local sock = adv.target.sock
		local psig = string.format("%s:%d:%d", tostring(view.placing.ability or ""), math.floor(adv.target.cell.slot or 0), math.floor(sock.index or 0))

		-- Method 1: click the empty socket gear panel directly in Panorama!
		-- Works cleanly for starting augments AND lets Dota close the window natively.
		if B.loose_click_sig ~= psig and sock.panel then
			local ok_v, val = pcall(sock.panel.IsValid, sock.panel)
			if ok_v and val then
				B.loose_click_sig = psig
				B.loose_next = t + 0.75
				pcall(Engine.RunScript, B.CLICK_SOCKET_JS, sock.panel)
				Log.Write(string.format("[Build] Клик по сокету %d предмета %s для примочки (%s)",
					math.floor(sock.index), Ability.GetName(item), tostring(view.placing.ability or "?")))
				B.schedule_close_grid(t, 0.45)
				return
			end
		end

		-- Method 2: fallback via dark_carnival_move_affix net event
		local want_ab = view.placing.ability and view.placing.ability:lower() or nil
		local by_idx = {}
		for _, ab in ipairs(Abilities.GetAll()) do
			by_idx[Entity.GetIndex(ab)] = (Ability.GetName(ab) or ""):lower()
		end
		local pick_pos, aff_idx = nil, nil
		if want_ab and want_ab ~= "" then
			for i = #B.loose_queue, 1, -1 do
				if (by_idx[B.loose_queue[i]] or ""):find(want_ab, 1, true) then pick_pos = i break end
			end
		end
		pick_pos = pick_pos or (#B.loose_queue > 0 and #B.loose_queue or nil)
		if pick_pos then
			aff_idx = table.remove(B.loose_queue, pick_pos)
		elseif want_ab and want_ab ~= "" then
			-- Fallback for starting augment: find matching affix owned by our hero
			for _, ab in ipairs(Abilities.GetAll()) do
				local nm = (Ability.GetName(ab) or ""):lower()
				if nm:find("^item_dark_carnival_affix_") and nm:find(want_ab, 1, true) then
					local ok_ow, ow = pcall(Entity.GetOwner, ab)
					if (not ok_ow) or ow == nil or ow == hero then
						aff_idx = Entity.GetIndex(ab)
						break
					end
				end
			end
		end
		B.loose_click_sig = nil
		B.loose_grid_since = nil
		B.loose_next = t + 1.2
		if aff_idx then
			B.sockets_full_sig = nil
			net.send("dark_carnival_move_affix", {{"affix", aff_idx}, {"dest_item", Entity.GetIndex(item)},
				{"dest_socket", sock.index}, {"dest_slot", -1}})
			Log.Write(string.format("[Build] Авто-вставка свободной примочки %d (%s) в %s (сокет %d)",
				math.floor(aff_idx), tostring(view.placing.ability or "?"), Ability.GetName(item), math.floor(sock.index)))
			if buyer.socket and (not buyer.socket.before or not buyer.socket.before[aff_idx]) then
				buyer.socket = nil
			end
		end
		B.schedule_close_grid(t, 0.35)
		return
	end

	-- Grid is currently CLOSED: send direct Valve net-event "dark_carnival_move_affix"
	-- {affix=<idx>, dest_item=<item_idx>, dest_slot=-1, dest_socket=<sock_idx>} (verified via dc_action_dumper).
	-- IMPORTANT (verified in dump): Entity.GetOwner(affix) is ALWAYS nil in Dark Carnival!
	-- We identify our own hero's augments via prefix "item_dark_carnival_affix_<hero_key>_" (coop enforces unique heroes),
	-- exclude teammates' hero prefixes, track confirmed slotted affixes + filled socket counts, and verify each move
	-- via the server's incoming "on_affix_socket_changed" (msg 148) acknowledgement.
	B.loose_grid_since = nil
	B.loose_click_sig = nil
	B.slotted_affixes = B.slotted_affixes or {}
	B.bad_affixes = B.bad_affixes or {}

	local hero = Heroes.GetLocal()
	if not (hero and Entity.IsAlive(hero)) then return end
	local hk = hero_key():lower()
	local hero_pref = hk ~= "" and ("item_dark_carnival_affix_" .. hk .. "_") or nil

	-- Read current socket state from InventoryAugmentGrid (works even when closed)
	local gview = read_grid(true)
	local best_sock, best_keep, filled_total, filled_hero_total = nil, -1e9, 0, 0
	local filled_by_ab = {}
	if gview and gview.cells then
		local v_s = B.stats_view()
		local prof_s = hero_profile(v_s)
		for _, cell in ipairs(gview.cells) do
			local it_c = NPC.GetItemByIndex(hero, cell.slot)
			for _, sk in ipairs(cell.sockets or {}) do
				if sk.empty then
					if it_c and cell.slot <= 5 then
						local ks = B.keep_score(Ability.GetName(it_c), prof_s, v_s, nil)
						if ks > best_keep then
							best_keep = ks
							best_sock = {item = it_c, slot = cell.slot, sock = sk}
						end
					end
				else
					filled_total = filled_total + 1
					if sk.ability and sk.ability ~= "" then
						local la = sk.ability:lower():gsub("_dc$", "")
						filled_by_ab[la] = (filled_by_ab[la] or 0) + 1
						if hk ~= "" and la:find("^" .. hk .. "_") then
							filled_hero_total = filled_hero_total + 1
						end
					end
				end
			end
		end
	end

	-- Finalize any in-flight direct dark_carnival_move_affix using on_affix_socket_changed + filled_total delta
	local pm = B.pending_loose_move
	if pm then
		local elapsed = t - (pm.sent_at or t)
		if pm.acked and elapsed >= 0.16 then
			B.pending_loose_move = nil
			B.slotted_affixes[pm.affix] = true
			if gview and filled_total > (pm.filled_before or 0) then
				Log.Write(string.format("[Build] Подтверждена авто-вставка примочки #%d (%s) — занятых сокетов: %d -> %d",
					math.floor(pm.affix), tostring(pm.short or "?"), math.floor(pm.filled_before or 0), math.floor(filled_total)))
				B.no_grid_sock_try = nil
			elseif not gview then
				Log.Write(string.format("[Build] Подтверждена авто-вставка примочки #%d (%s) (on_affix_socket_changed)",
					math.floor(pm.affix), tostring(pm.short or "?")))
				B.no_grid_sock_try = nil
			else
				-- Already-socketed gem simply relocated to our best item socket; mark slotted so we never touch it again
				B.loose_open_next = t + 0.30
			end
		elseif elapsed >= 0.80 then
			B.pending_loose_move = nil
			B.bad_affix_fails = B.bad_affix_fails or {}
			B.perm_bad_affixes = B.perm_bad_affixes or {}
			local fc = (B.bad_affix_fails[pm.affix] or 0) + 1
			B.bad_affix_fails[pm.affix] = fc
			if fc >= 2 then
				B.perm_bad_affixes[pm.affix] = t
				B.bad_affixes[pm.affix] = t
				B.no_grid_sock_try = nil
				if B.deferred_loose then B.deferred_loose[pm.affix] = nil end
			elseif pm.guessed_sock then
				B.no_grid_sock_try = B.no_grid_sock_try or {}
				local nxt = (B.no_grid_sock_try[pm.affix] or 0) + 1
				if nxt <= 1 then
					B.no_grid_sock_try[pm.affix] = nxt
				else
					B.bad_affixes[pm.affix] = t
					B.no_grid_sock_try[pm.affix] = nil
				end
			else
				B.bad_affixes[pm.affix] = t
				B.deferred_loose = B.deferred_loose or {}
				if cur[pm.affix] and not B.slotted_affixes[pm.affix] then
					B.deferred_loose[pm.affix] = true
				end
			end
		else
			return
		end
	end

	-- Prune dead entries from B.slotted_affixes / B.bad_affixes / B.perm_bad_affixes
	for idx in pairs(B.slotted_affixes) do if not cur[idx] then B.slotted_affixes[idx] = nil end end
	for idx, ts in pairs(B.bad_affixes) do if (not cur[idx]) or (t - ts) > 120.0 then B.bad_affixes[idx] = nil end end
	if B.perm_bad_affixes then
		for idx, ts in pairs(B.perm_bad_affixes) do
			if (not cur[idx]) or (t - ts) > 360.0 then
				B.perm_bad_affixes[idx] = nil
				if B.bad_affix_fails then B.bad_affix_fails[idx] = nil end
			end
		end
	end

	-- When filled_total grows right after new affixes appeared (e.g. bought an item carrying an augment in the shop),
	-- mark ONLY those newly spawned affixes (never older starting augments already waiting in B.loose_queue!)
	local fresh_batch = {}
	for _, sidx in ipairs(B.shop_new_affixes or {}) do
		if cur[sidx] then fresh_batch[#fresh_batch + 1] = sidx end
	end
	for _, nidx in ipairs(tick_new) do
		if cur[nidx] then fresh_batch[#fresh_batch + 1] = nidx end
	end
	B.shop_new_affixes = {}
	if gview and B.last_filled_total ~= nil and filled_total > B.last_filled_total then
		local gained = filled_total - B.last_filled_total
		if #fresh_batch > 0 and #fresh_batch <= gained then
			local fset = {}
			for _, fidx in ipairs(fresh_batch) do
				B.slotted_affixes[fidx] = true
				fset[fidx] = true
			end
			local nq = {}
			for _, qidx in ipairs(B.loose_queue or {}) do
				if not fset[qidx] then nq[#nq + 1] = qidx end
			end
			B.loose_queue = nq
		end
	end
	if gview then B.last_filled_total = filled_total end

	if shop_open() or dialog ~= nil then return end
	local cur_sig = B.inv_signature()
	if cur_sig == "" then return end
	B.deferred_loose = B.deferred_loose or {}
	for didx in pairs(B.deferred_loose) do
		if not cur[didx] or B.slotted_affixes[didx] then B.deferred_loose[didx] = nil end
	end
	-- Whenever inventory changes (new item/upgrade bought -> new empty socket!), reset sockets_full & bad_affixes
	-- and re-queue any loose/NPC augments that were deferred earlier while sockets were full!
	if B.last_inv_sig == nil then
		B.inv_sig_changed_at = t
	elseif B.last_inv_sig ~= cur_sig then
		B.sockets_full_sig = nil
		B.bad_affixes = {}
		B.inv_sig_changed_at = t
		local qset = {}
		for _, qidx in ipairs(B.loose_queue or {}) do qset[qidx] = true end
		for didx in pairs(B.deferred_loose) do
			if cur[didx] and not B.slotted_affixes[didx] and not (B.perm_bad_affixes and B.perm_bad_affixes[didx]) and not qset[didx] then
				B.loose_queue[#B.loose_queue + 1] = didx
				qset[didx] = true
			end
		end
	end
	B.last_inv_sig = cur_sig
	if B.sockets_full_sig and B.sockets_full_sig == cur_sig then return end
	if gview and not best_sock then
		-- All sockets are currently full: remember queued augments in B.deferred_loose so we auto-socket them
		-- immediately as soon as a new item with an empty socket enters the inventory!
		for _, qidx in ipairs(B.loose_queue or {}) do
			if cur[qidx] and not B.slotted_affixes[qidx] then B.deferred_loose[qidx] = true end
		end
		B.sockets_full_sig = cur_sig
		return
	end
	if t < (B.loose_open_next or 0) then return end

	-- Fallback item target when InventoryAugmentGrid hasn't initialized yet (very start of match)
	local guessed_sock = false
	if not best_sock then
		local v_s = B.stats_view()
		local prof_s = hero_profile(v_s)
		for sl = 0, 5 do
			local it_c = NPC.GetItemByIndex(hero, sl)
			if it_c then
				local ks = B.keep_score(Ability.GetName(it_c), prof_s, v_s, nil)
				if ks > best_keep then
					best_keep = ks
					best_sock = {item = it_c, slot = sl, sock = {index = 0}}
				end
			end
		end
		if not best_sock then return end
		guessed_sock = true
	end

	-- Collect teammate hero prefixes so we NEVER try to move a teammate's augment in 4-player co-op
	local ally_prefs = {}
	local ok_hl, all_heroes = pcall(Heroes.GetAll)
	if ok_hl and type(all_heroes) == "table" then
		for _, h in ipairs(all_heroes) do
			if h and h ~= hero then
				local un = (NPC.GetUnitName(h) or ""):gsub("^npc_dota_hero_", ""):lower()
				if un ~= "" and un ~= hk then
					ally_prefs[#ally_prefs + 1] = "item_dark_carnival_affix_" .. un .. "_"
				end
			end
		end
	end

	-- Collect exact slotted entity indices from CDOTA_DarkCarnival_GameMode -> m_hAffixManager if readable
	local mgr_slotted = {}
	if Entity.GetField and Entities and Entities.GetAll then
		pcall(function()
			for _, ent in ipairs(__world.entities()) do
				if Entity.GetClassName(ent) == "CDOTA_DarkCarnival_GameMode" then
					local mgr = Entity.GetField(ent, "m_hAffixManager")
					if type(mgr) == "userdata" then
						local n_it = tonumber(Entity.GetField(mgr, "m_vecItemState")) or 0
						for ii = 0, math.min(n_it - 1, 64) do
							local base = string.format("m_vecItemState.%04d.m_vecSocketState", ii)
							local n_sk = tonumber(Entity.GetField(mgr, base)) or 0
							for jj = 0, math.min(n_sk - 1, 6) do
								local ah = Entity.GetField(mgr, string.format("%s.%04d.m_hAffix", base, jj))
								if type(ah) == "userdata" then
									local ai = Entity.GetIndex(ah)
									if ai and ai > 0 then mgr_slotted[ai] = true end
								elseif type(ah) == "number" and ah > 0 and ah ~= 16777215 then
									mgr_slotted[ah & 0x3fff] = true
								end
							end
						end
					end
					break
				end
			end
		end)
	end

	local in_queue = {}
	for _, qidx in ipairs(B.loose_queue or {}) do in_queue[qidx] = true end

	-- Scan Abilities.GetAll(): Entity.GetOwner is nil in Dark Carnival, so match by hero prefix and non-ally generics
	-- (Include item_*/support_*/event_npc_*/relic_* starting & hot-reloaded augments whenever no generic socket is filled yet or mgr_slotted is readable.)
	local mgr_has_data = next(mgr_slotted) ~= nil
	local filled_generic = math.max(0, filled_total - filled_hero_total)
	local recent_inv_chg = B.inv_sig_changed_at ~= nil and (t - B.inv_sig_changed_at) < 45.0
	local has_deferred = next(B.deferred_loose or {}) ~= nil
	-- Also check once whenever inventory changed and we have a verified empty socket (covers NPC augments
	-- received earlier when sockets were full, or augments sitting in the backpack badge after hot-reload!).
	local allow_unqueued_gen = mgr_has_data
		or (gview and filled_generic == 0)
		or (gview and best_sock ~= nil and (recent_inv_chg or has_deferred))
		or (not gview and (next(B.slotted_affixes) == nil or has_deferred))
	local hero_affs, generic_affs = {}, {}
	for _, ab in ipairs(Abilities.GetAll()) do
		local nm = (Ability.GetName(ab) or ""):lower()
		if nm:find("^item_dark_carnival_affix_") and not nm:find("eldritch", 1, true)
			and not nm:find("glass_cannon", 1, true) and not nm:find("tiny_shrink", 1, true)
			and not nm:find("^item_dark_carnival_affix_relic_") then
			local idx = Entity.GetIndex(ab)
			if idx and not mgr_slotted[idx] and not (B.perm_bad_affixes and B.perm_bad_affixes[idx]) then
				if hero_pref and nm:sub(1, #hero_pref) == hero_pref then
					hero_affs[#hero_affs + 1] = {idx = idx, name = nm, queued = in_queue[idx] == true}
				elseif (in_queue[idx] or (B.deferred_loose and B.deferred_loose[idx]) or allow_unqueued_gen)
					and (not B.slotted_affixes[idx]) and (not B.bad_affixes[idx]) then
					local is_ally = false
					for _, ap in ipairs(ally_prefs) do
						if nm:sub(1, #ap) == ap then is_ally = true break end
					end
					if not is_ally and type(HERO_PLAN) == "table" then
						for ohk in pairs(HERO_PLAN) do
							if ohk ~= hk and type(ohk) == "string" then
								local op = "item_dark_carnival_affix_" .. ohk:lower() .. "_"
								if nm:sub(1, #op) == op then is_ally = true break end
							end
						end
					end
					if not is_ally then
						generic_affs[#generic_affs + 1] = {idx = idx, name = nm, queued = in_queue[idx] == true or (B.deferred_loose and B.deferred_loose[idx] == true)}
					end
				end
			end
		end
	end
	if #generic_affs > 1 then
		table.sort(generic_affs, function(a, b)
			if a.queued ~= b.queued then return a.queued end
			return a.idx < b.idx
		end)
	end

	-- Pick a verified unslotted hero augment whenever total hero augments exceed hero sockets filled in grid
	local target_aff = nil
	local hero_excess = mgr_has_data or (not gview) or (#hero_affs > filled_hero_total)
	if #hero_affs > 0 and hero_excess then
		local ab_left = {}
		for k, cnt in pairs(filled_by_ab) do ab_left[k] = cnt end
		-- Pass 1: deduct already-confirmed slotted affixes first so same-ability loose augments stay unmatched!
		for _, af in ipairs(hero_affs) do
			if B.slotted_affixes[af.idx] then
				local norm = af.name:gsub("_dc_", "_")
				for ab_k, rem in pairs(ab_left) do
					if rem > 0 and norm:find(ab_k, 1, true) then
						ab_left[ab_k] = rem - 1
						break
					end
				end
			end
		end
		-- Pass 2: collect non-slotted candidates; prefer ones NOT covered by remaining filled_by_ab (and queued ones)
		local unmatched, fallback = {}, {}
		for _, af in ipairs(hero_affs) do
			if (not B.slotted_affixes[af.idx]) and (not B.bad_affixes[af.idx]) then
				local norm = af.name:gsub("_dc_", "_")
				local cov = nil
				if not mgr_has_data then
					for ab_k, rem in pairs(ab_left) do
						if rem > 0 and norm:find(ab_k, 1, true) then cov = ab_k break end
					end
				end
				if cov then
					ab_left[cov] = ab_left[cov] - 1
					fallback[#fallback + 1] = af
				else
					unmatched[#unmatched + 1] = af
				end
			end
		end
		table.sort(unmatched, function(a, b)
			if a.queued ~= b.queued then return a.queued end
			return a.idx < b.idx
		end)
		target_aff = unmatched[1]
		-- Hot-reload case: #hero_affs > filled_hero_total and same-ability gem matched wrong idx -> try remaining candidate
		if (not target_aff) and gview and (#hero_affs > filled_hero_total) then
			target_aff = fallback[1]
		end
	end
	if not target_aff and #generic_affs > 0 then
		target_aff = generic_affs[1]
	end

	if target_aff then
		local sock_idx = best_sock.sock.index
		if guessed_sock and B.no_grid_sock_try and B.no_grid_sock_try[target_aff.idx] then
			sock_idx = B.no_grid_sock_try[target_aff.idx]
		end
		local short_nm = target_aff.name:gsub("^item_dark_carnival_affix_", "")
		B.pending_loose_move = {
			affix = target_aff.idx,
			short = short_nm,
			filled_before = filled_total,
			sent_at = t,
			acked = false,
			guessed_sock = guessed_sock,
		}
		B.loose_open_next = t + 0.55
		B.loose_next = t + 0.25
		B.sockets_full_sig = nil
		-- Remove from loose_queue immediately
		local nq = {}
		for _, qidx in ipairs(B.loose_queue or {}) do
			if qidx ~= target_aff.idx then nq[#nq + 1] = qidx end
		end
		B.loose_queue = nq
		net.send("dark_carnival_move_affix", {
			{"affix", target_aff.idx},
			{"dest_item", Entity.GetIndex(best_sock.item)},
			{"dest_slot", -1},
			{"dest_socket", sock_idx},
		})
		Log.Write(string.format("[Build] Авто-вставка свободной примочки #%d (%s) -> %s (сокет %d%s)",
			math.floor(target_aff.idx), short_nm,
			Ability.GetName(best_sock.item):gsub("^item_", ""), math.floor(sock_idx),
			guessed_sock and ", без грида" or ""))
		if buyer.socket and (not buyer.socket.before or not buyer.socket.before[target_aff.idx]) then
			buyer.socket = nil
		end
		return
	end
	B.loose_open_next = t + 1.5
end

local function send_purchase(pick, way, forced_part)
	if pick.kind == "craft" then
		-- "CRAFTABLE FROM INVENTORY:" recipe upgrade
		-- Way 1 (exact client protocol from dc_action_dumper): dark_carnival_buy_item with recipe item_id, affix_id=-1, shop_item_index=-1, shop_component_index=-1.
		-- Never touches Panorama DOM so it can NEVER accidentally click RerollButton!
		local rid, rec_name, item_id = nil, nil, nil
		local is_free_craft = (pick.no_recipe == true) or ((pick.cost or pick.price or 0) == 0)
		if pick.item and not pick.unknown_craft then
			item_id = ITEM_IDS[pick.item]
			local short = pick.item:gsub("^item_", "")
			rec_name = "item_recipe_" .. short
			rid = ITEM_IDS[rec_name]
			if not rid and short:find("^dc_") then
				local alt = "item_recipe_" .. short:gsub("^dc_", "")
				if ITEM_IDS[alt] then rec_name, rid = alt, ITEM_IDS[alt] end
			elseif not rid then
				local alt = "item_recipe_dc_" .. short
				if ITEM_IDS[alt] then rec_name, rid = alt, ITEM_IDS[alt] end
			end
		end
		if is_free_craft then
			-- 0g recipe-less combines (e.g. Bloodstone = Veil + Soul Booster, Kaya & Sange, S&Y, Y&K):
			-- way 1: direct net packet with final item_id (safe, never touches Panorama);
			-- way 2: click the exact bottom "CRAFTABLE FROM INVENTORY" button panel;
			-- way 3: root JS lookup inside Craftable container (strictly excludes RerollButton);
			-- way 4: fallback net packet with item_recipe_* id (in case server expects 0g recipe id).
			if way == 1 and item_id then
				net.send("dark_carnival_buy_item", {
					{"item_id", item_id},
					{"affix_id", -1},
					{"affix_level", 0},
					{"shop_item_index", -1},
					{"shop_component_index", -1},
				})
				Log.Write(string.format("[Build] Бесплатный крафт 0g (net #%d): %s (way=1)",
					math.floor(item_id), tostring(pick.item):gsub("^item_", "")))
				return true, nil
			end
			if way <= 2 and pick.panel and pick.panel ~= (shop.specials and shop.specials.reroll_panel) then
				local ok_v, val = pcall(pick.panel.IsValid, pick.panel)
				if ok_v and val and pcall(Engine.RunScript, B.BUY_CRAFT_JS, pick.panel) then
					Log.Write(string.format("[Build] Бесплатный крафт 0g (кнопка): %s (way=2)",
						tostring(pick.item or "?"):gsub("^item_", "")))
					return true, nil
				end
			end
			if way <= 3 and B.buy_craft_by_root_js(pick.index or 0, pick.unknown_craft and "" or pick.item, 0) then
				Log.Write(string.format("[Build] Бесплатный крафт 0g (JS): %s (way=3)",
					tostring(pick.item or "?"):gsub("^item_", "")))
				return true, nil
			end
			if rid then
				net.send("dark_carnival_buy_item", {
					{"item_id", rid},
					{"affix_id", -1},
					{"affix_level", 0},
					{"shop_item_index", -1},
					{"shop_component_index", -1},
				})
				Log.Write(string.format("[Build] Бесплатный крафт 0g (net recipe #%d): %s (way=4)",
					math.floor(rid), rec_name:gsub("^item_recipe_", "")))
				return true, nil
			end
			return false, "free craft failed"
		end
		if way == 1 and rid then
			net.send("dark_carnival_buy_item", {
				{"item_id", rid},
				{"affix_id", -1},
				{"affix_level", 0},
				{"shop_item_index", -1},
				{"shop_component_index", -1},
			})
			Log.Write(string.format("[Build] Крафт рецепта (net #%d): %s (%dg, way=1)",
				math.floor(rid), rec_name:gsub("^item_recipe_", ""), math.floor(pick.cost or 0)))
			return true, nil
		end
		if pick.synthetic then return false, "synthetic net recipe failed" end
		if way <= 2 and pick.panel and pick.panel ~= (shop.specials and shop.specials.reroll_panel) then
			local ok_v, val = pcall(pick.panel.IsValid, pick.panel)
			if ok_v and val and pcall(Engine.RunScript, B.BUY_CRAFT_JS, pick.panel) then
				Log.Write(string.format("[Build] Крафт из инвентаря: %s (%dg, way=2)",
					tostring(pick.item or "?"):gsub("^item_", ""), math.floor(pick.cost or 0)))
				return true, nil
			end
		end
		if way <= 3 and B.buy_craft_by_root_js(pick.index or 0, pick.unknown_craft and "" or pick.item, pick.cost or 0) then
			Log.Write(string.format("[Build] Крафт из инвентаря: %s (%dg, way=3)",
				tostring(pick.item or "?"):gsub("^item_", ""), math.floor(pick.cost or 0)))
			return true, nil
		end
		if rid then
			net.send("dark_carnival_buy_item", {
				{"item_id", rid},
				{"affix_id", -1},
				{"affix_level", 0},
				{"shop_item_index", -1},
				{"shop_component_index", -1},
			})
			return true, nil
		end
		return false, nil
	elseif pick.kind == "life" then
		if way == 2 and pick.panel then
			local ok_v, val = pcall(pick.panel.IsValid, pick.panel)
			if ok_v and val and pcall(Engine.RunScript, B.BUY_PANEL_JS, pick.panel) then return true, nil end
		end
		net.send("dark_carnival_purchase_life", {})
		return true, nil
	elseif pick.kind == "scroll" and pick.index ~= nil then
		-- the scroll lands as a loose augment; socket_step puts it in the best long-term item
		buyer.socket = {before = affix_set(), started = os.clock(), until_t = os.clock() + 2.8, aug = pick.aug}
		if way == 2 and pick.panel then
			local ok_v, val = pcall(pick.panel.IsValid, pick.panel)
			if ok_v and val and pcall(Engine.RunScript, B.BUY_PANEL_JS, pick.panel) then return true, nil end
		end
		net.send("dark_carnival_purchase_enchantment_scroll", {{"purchase_index", pick.index}})
		return true, nil
	elseif pick.kind == "offer" and pick.index ~= nil then
		if way == 2 and pick.panel then
			local ok_v, val = pcall(pick.panel.IsValid, pick.panel)
			if ok_v and val and pcall(Engine.RunScript, B.BUY_PANEL_JS, pick.panel) then return true, nil end
		end
		net.send("dark_carnival_purchase_limited_time_offer", {{"purchase_index", pick.index}})
		return true, nil
	elseif pick.parts and pick.slot ~= nil then
		local part = forced_part or B.next_unowned_part(pick)
		local id = part and part.item and ITEM_IDS[part.item]
		if part and part.index ~= nil then
			-- Rotate through 4 distinct delivery methods starting from the cached working one (`B.preferred_buy_way`):
			-- 1 = net event + affix_id, 2 = native Panorama row button JS, 3 = net event without affix_id, 4 = DotaHud root JS by slot+vis_index
			local pref = B.preferred_buy_way or 1
			local mode = ((pref - 1 + (way - 1)) % 4) + 1
			-- If ITEM_IDS lacks this component name (e.g. brand-new patch item), jump straight to JS click
			if not id and (mode == 1 or mode == 3) then mode = (way % 2 == 1) and 2 or 4 end
			if mode == 2 and B.part_panel_valid(part) then
				if pcall(Engine.RunScript, B.BUY_ROW_JS, part.panel) then return true, part, mode end
			elseif mode == 4 then
				if B.buy_row_by_root_js(pick.slot, part.index, part.vis_index or part.index) then return true, part, mode end
			end
			if id then
				local affix, level = row_affix(part, mode == 3 and 2 or 1)
				net.send("dark_carnival_buy_item", {{"item_id", id}, {"affix_id", affix}, {"affix_level", level},
					{"shop_item_index", pick.slot}, {"shop_component_index", part.index}})
				buyer.bought_at[part.item or ("slot:" .. tostring(part.index))] = os.clock()
				return true, part, mode
			end
			if B.part_panel_valid(part) and pcall(Engine.RunScript, B.BUY_ROW_JS, part.panel) then
				return true, part, 2
			end
			if B.buy_row_by_root_js(pick.slot, part.index, part.vis_index or part.index) then
				return true, part, 4
			end
		end
	end
	return false, nil, nil
end

local function pick_key(pick)
	return (pick.item or (pick.aug and pick.aug.ability) or pick.kind or "?") .. ":" .. tostring(pick.slot or pick.index or 0)
end

local function finish_shopping(reason)
	buyer.done = true
	buyer.active = nil
	B.shop_done_at = os.clock()
	local sh = __require("assets.dc_shared")
	local eid = (dialog and dialog.entindex) or (sh and sh.shop_entindex) or -1
	Config.WriteString("dc_shared", "shop_done", tostring(eid))
	local extra = reason and (" (" .. reason .. ")") or ""
	Log.Write("[Build] Лавка завершена, золото: " .. tostring(gold()) .. extra)
end

local function force_read_shop(t)
	shop.next = t + 1.0
	local profile_started = shop.profile_start()
	read_shop()
	shop.profile_finish("read", profile_started)
end

local function log_shop_plan(money)
	if buyer.plan_logged then return end
	buyer.plan_logged = true
	local v = shop.view
	local src = (v and v.data and (v.data.games or 0) >= 12)
		and string.format("stats:%dg", math.floor(v.data.games)) or "offline_plan"
	local items = {}
	for i, p in ipairs(shop.picked or {}) do
		local nm = p.item or (p.aug and p.aug.ability) or p.kind or "?"
		items[#items + 1] = string.format("%d)%s[%s,c=%d,net=%+d]", i, nm:gsub("^item_", ""), tostring(p.tag or ""), math.floor(p.cost or 0), math.floor(p.net or 0))
	end
	local save_txt = ""
	if shop.save_target then
		local st_tag = shop.save_target.kind == "craft" and "рецепт " or ""
		save_txt = string.format(" | копим на %s%s (%d/%d)", st_tag, (shop.save_target.item or "?"):gsub("^item_", ""), math.floor(money), math.floor(shop.save_target.cost or 0))
	end
	local craft_txt = ""
	local crs = shop.specials and shop.specials.crafts or {}
	if #crs > 0 then
		local cn = {}
		for _, cr in ipairs(crs) do
			cn[#cn + 1] = string.format("%s(%dg)", (cr.item or "recipe"):gsub("^item_", ""), math.floor(cr.cost or 0))
		end
		craft_txt = " | craft: " .. table.concat(cn, ",")
	end
	local cap_n = B.owned_cap_count(shop.state)
	local off_n = #(shop.offers or {})
	local gnote = money == 0 and ("/" .. tostring(B.last_gold_src or "?")) or ""
	local ph = B.build_phase(shop.state, shop.view)
	local ph_ru = ph == "affixes" and "примочки" or (ph == "upgrade" and "апгрейд" or "сбор")
	Log.Write(string.format("[Build] План (%s, gold=%d%s, offers=%d, items=%d/%d [%s], lam=%.2f): %s%s%s",
		src, math.floor(money), gnote, math.floor(off_n), math.floor(cap_n), math.floor(B.max_items_cap()), ph_ru, shop.lambda or 0.95,
		#items > 0 and table.concat(items, " ") or "копить", save_txt, craft_txt))
end

local function auto_buy()
	local t = os.clock()
	-- a bought augment gets its socket before the next purchase
	if buyer.socket then
		local sh_s = __require("assets.dc_shared")
		if sh_s then sh_s.shop_active_at = t end
		socket_step()
		return
	end
	if buyer.done or t < buyer.next then return end

	local money = gold()

	-- Evaluate pending shop reroll click
	if buyer.reroll_wait then
		local rw = buyer.reroll_wait
		force_read_shop(t)
		local cur_sig_shop = B.shop_signature()
		if cur_sig_shop ~= rw.sig or money < rw.gold then
			local spent = math.max(0, rw.gold - money)
			if rw.cost == 0 and spent == 0 then
				buyer.free_rerolls = (buyer.free_rerolls or 0) + 1
				Log.Write(string.format("[Build] Бесплатный реролл лавки #%d (осталось %d)", buyer.free_rerolls, math.floor(money)))
			else
				buyer.rerolls = (buyer.rerolls or 0) + 1
			B.shop_rerolls_done = buyer.rerolls
				Log.Write(string.format("[Build] Реролл лавки #%d за %d (осталось %d)", buyer.rerolls, math.floor(spent), math.floor(money)))
			end
			buyer.reroll_wait = nil
			buyer.skip = {}
			buyer.pin_tries = {}
			buyer.misses = 0
			buyer.plan_logged = false
			buyer.next = t + 0.35
			return
		elseif t < rw.until_t then
			buyer.next = t + 0.30
			return
		elseif rw.way == 1 then
			rw.way = 2
			rw.until_t = t + 1.15
			B.trigger_reroll(2)
			buyer.next = t + 0.65
			return
		else
			buyer.reroll_wait = nil
			buyer.reroll_blocked = true
			Log.Write("[Build] Реролл лавки не обновил товары — завершаем визит")
		end
	end

	-- Evaluate outcome of previous purchase packet (including 0g free inventory combines where gold doesn't drop!)
	if buyer.gold ~= nil then
		local free_craft_ok = false
		if buyer.craft_expect and (buyer.craft_expect.price or 0) == 0 then
			local ce0 = buyer.craft_expect
			local got0 = (not ce0.unknown) and ce0.item and (B.count_owned(ce0.item) > (ce0.before or 0))
			local sig0 = ce0.unknown and (B.inv_signature() ~= ce0.sig)
			if got0 or sig0 then free_craft_ok = true end
		end
		if money < buyer.gold or free_craft_ok then
			local spent = math.max(0, buyer.gold - money)
			local bought_life = buyer.key == "life:0"
			local ce = buyer.craft_expect
			buyer.craft_expect = nil
			if ce then
				local got_item = (not ce.unknown) and ce.item and (B.count_owned(ce.item) > (ce.before or 0))
				local sig_changed = B.inv_signature() ~= ce.sig
				local price_ok = ((ce.price or 0) == 0 and spent == 0)
					or ((ce.price or 0) > 0 and math.abs(spent - ce.price) <= math.max(80, ce.price * 0.25))
				if (not ce.unknown and not got_item) or (ce.unknown and (not sig_changed or not price_ok)) then
					Log.Write(string.format("[Build] СТОП craft: списано %dg (ожидалось %dg), но %s не появился в инвентаре — отключаем craft в этой лавке!",
						math.floor(spent), math.floor(ce.price or 0), tostring(ce.item or "?")))
					buyer.skip[ce.key or buyer.key or "?"] = true
					buyer.craft_disabled = true
					buyer.misses, buyer.way, buyer.gold = 0, 1, nil
					force_read_shop(t)
					buyer.next = t + 0.50
					return
				end
			end
			local rr_c = shop.specials and shop.specials.reroll_cost
			local exp_c = buyer.active and (buyer.active.cost or buyer.active.price)
			if rr_c and rr_c > 0 and buyer.active and buyer.active.kind ~= "reroll"
				and math.abs(spent - rr_c) <= 2
				and (not exp_c or math.abs(spent - exp_c) >= 20) then
				Log.Write(string.format("[Build] Списано %dg (= цена реролла %dg вместо %s) — обновляем витрину лавки",
					math.floor(spent), math.floor(rr_c), tostring(buyer.last_part_name or buyer.key or "?")))
				if buyer.active.kind == "scroll" then buyer.socket = nil end
				buyer.misses, buyer.way, buyer.gold = 0, 1, nil
				force_read_shop(t)
				buyer.next = t + 0.45
				return
			end
			if buyer.last_mode then B.preferred_buy_way = buyer.last_mode end
			Log.Write(string.format("[Build] Куплено %s за %d (осталось %d%s)",
				buyer.last_part_name or buyer.key or "?", math.floor(spent), math.floor(money),
				buyer.active and buyer.active.partial and ", часть" or ""))
			RUNLOG.event("buy", {item = buyer.last_part_name or buyer.key, spent = math.floor(spent), gold = math.floor(money),
				partial = buyer.active and buyer.active.partial or nil})
			buyer.misses, buyer.way = 0, 1
			buyer.gold = nil
			if bought_life then
				buyer.skip["life:0"] = nil
				buyer.plan_logged = false
			end
			if buyer.active then
				buyer.active.wait_ui_until = t + 1.8
				buyer.active.last_spent_at = t
				buyer.active.sig_after = B.inv_signature()
				if buyer.active.partial then
					-- Single step of a partial craft succeeded: clear active so we re-evaluate, buy another affordable
					-- component if possible, and pin the card if we're out of gold!
					buyer.active = nil
				end
			end
			-- Immediately refresh Panorama state instead of waiting for the 1s timer;
			-- give LifeItem a tiny extra beat to flip AtMaxLives / update next life's price
			force_read_shop(t)
			buyer.next = t + (bought_life and 0.55 or 0.30)
			return
		else
			buyer.misses = buyer.misses + 1
			buyer.way = buyer.way + 1
			buyer.gold = nil
			buyer.craft_expect = nil
			local max_way = buyer.active and 4 or (buyer.last_kind == "craft" and 4 or 2)
			if buyer.way > max_way then
				local pinfo = buyer.last_part_name and string.format(" (id=%s, free=%d)", tostring(ITEM_IDS[buyer.last_part_name]), B.free_total_slots()) or ""
				Log.Write("[Build] Не удалось купить " .. tostring(buyer.last_part_name or buyer.key) .. pinfo .. ", пропуск")
				if buyer.active and buyer.active.partial and buyer.active.last_part_idx ~= nil then
					buyer.skip[(buyer.key or "?") .. ":p" .. tostring(buyer.active.last_part_idx)] = true
				else
					buyer.skip[buyer.key or "?"] = true
				end
				-- Don't let an already-maxed life rejection burn the item retry budget
				if buyer.key == "life:0" then buyer.misses = math.max(0, buyer.misses - 2) end
				buyer.way = 1
				buyer.active = nil
			elseif buyer.active then
				-- Retry the exact same component using the next delivery method (net+affix / row JS / net no-affix / root JS)
				buyer.active.last_part_idx = nil
				buyer.active.wait_ui_until = 0
			end
		end
	end

	buyer.next = t + 0.70
	if buyer.misses >= 11 then
		finish_shopping("слишком много отказов")
		return
	end

	-- Atomic completion of a started multi-part card (never leave orphaned Staff/Helm behind!)
	if buyer.active then
		local act = buyer.active
		force_read_shop(t)
		-- Done if owned count of finished item increased
		if B.count_owned(act.item) > act.before_count then
			Log.Write("[Build] Собрано полностью: " .. tostring(act.item))
			buyer.active = nil
			B.sockets_full_sig = nil
			buyer.next = t + 0.35
			return
		end
		local offer = B.find_offer(act.slot, act.item)
		if not offer then
			Log.Write("[Build] Карточка завершена/закрыта: " .. tostring(act.item))
			buyer.active = nil
			buyer.next = t + 0.35
			return
		end
		-- Wait briefly for UI to flip the just-bought row to OwnedItem so we never double-buy it
		if act.last_part_idx ~= nil and t < (act.wait_ui_until or 0) then
			for _, pt in ipairs(offer.parts or {}) do
				if pt.index == act.last_part_idx and not pt.owned then
					buyer.next = t + 0.25
					return
				end
			end
			act.last_part_idx = nil
		end
		local next_part = B.next_unowned_part(offer, act.last_part_idx, act.partial and money or nil)
		if not next_part then
			local still_missing = act.partial and B.next_unowned_part(offer, nil, nil) or nil
			if still_missing then
				-- Finished buying all affordable components of a partial craft (e.g. bought Ogre Axe for Sange):
				-- remember & pin the card immediately so it stays for the next backstage shop!
				buyer.crafted_items = buyer.crafted_items or {}
				buyer.crafted_items[act.item] = true
				if ui.auto_pin and ui.auto_pin:Get() and not offer.pinned and offer.slot ~= nil then
					if B.send_lock_item(offer.slot, offer.item, true) then
						offer.pinned = true
						buyer.pin_tries = buyer.pin_tries or {}
						buyer.pin_tries[string.format("slot:%d:%s:1", math.floor(offer.slot), offer.item)] = 1
						shop.next = 0
						buyer.pin_next = t + 0.45
						Log.Write(string.format("[Build] Куплена часть %s — закрепили карточку для докрафта (осталось %d)",
							(act.item or "?"):gsub("^item_", ""), math.floor(money)))
					end
				end
			elseif not act.partial then
				Log.Write("[Build] Все части куплены: " .. tostring(act.item))
			end
			buyer.active = nil
			buyer.next = t + 0.50
			return
		end
		if next_part.price and next_part.price > money then
			Log.Write(string.format("[Build] Не хватило золота дособрать %s (%s стоит %d, есть %d) — закрепляем",
				tostring(act.item), tostring(next_part.item), math.floor(next_part.price), math.floor(money)))
			buyer.crafted_items = buyer.crafted_items or {}
			buyer.crafted_items[act.item] = true
			if ui.auto_pin and ui.auto_pin:Get() and not offer.pinned and offer.slot ~= nil then
				if B.send_lock_item(offer.slot, offer.item, true) then
					offer.pinned = true
					buyer.pin_tries = buyer.pin_tries or {}
					buyer.pin_tries[string.format("slot:%d:%s:1", math.floor(offer.slot), offer.item)] = 1
					shop.next = 0
					buyer.pin_next = t + 0.45
				end
			end
			buyer.skip[pick_key(offer)] = true
			buyer.active = nil
			return
		end
		if t - act.started > 18 then
			Log.Write("[Build] Таймаут сборки карточки " .. tostring(act.item))
			buyer.skip[pick_key(offer)] = true
			buyer.active = nil
			return
		end
		buyer.key = pick_key(offer)
		buyer.last_part_name = next_part.item or ("part#" .. tostring(next_part.index))
		local ok_s, sent, mode = send_purchase(offer, buyer.way, next_part)
		if ok_s and sent then
			act.last_part_idx = sent.index
			buyer.last_mode = mode
			buyer.gold = money
		else
			buyer.skip[buyer.key] = true
			buyer.active = nil
		end
		return
	end

	-- Fresh visit / next item from plan: wait up to 2 short beats if Panorama hasn't populated gold or shop cards yet
	if not buyer.plan_logged then
		local tries = buyer.zero_gold_tries or 0
		if tries < 2 and (money == 0 or #(shop.offers or {}) == 0) then
			cached["Currency"], cached["ShopFrame"], cached["BasicItemsContainer"] = nil, nil, nil
			force_read_shop(t)
			money = gold()
			if money == 0 or #(shop.offers or {}) == 0 then
				buyer.zero_gold_tries = tries + 1
				buyer.next = t + 0.55
				return
			end
		end
	end
	force_read_shop(t)
	money = shop.money or gold()
	log_shop_plan(money)

	local cur_sig = B.inv_signature()
	local final_s = B.is_final_shop()
	local sh_act = __require("assets.dc_shared")
	local life = shop.specials and shop.specials.life
	local life_key = life and pick_key(life) or "life:0"
	local want_max_life = ui.max_lives:Get() and life and life.price and life.price > 0 and not buyer.skip[life_key]
		and B.life_needed(life, shop.state, shop.view)
	local pick
	-- Buy a needed life as soon as it's affordable (never freezes the shop when unaffordable!)
	if want_max_life and money >= life.price then
		pick = life
	end
	if not pick then
		for _, p in ipairs(shop.picked or {}) do
			local k = pick_key(p)
			if not buyer.skip[k] then
				if p.kind == "craft" and (p.cost or 0) <= money then
					if buyer.craft_disabled then
						buyer.skip[k] = true
					else
						-- Ready "CRAFTABLE FROM INVENTORY" recipe combines owned components and FREES slots (works even at 9/9!)
						pick = p
						break
					end
				elseif p.kind == "scroll" and B.sockets_full_sig and B.sockets_full_sig == cur_sig then
					buyer.skip[k] = true
					Log.Write("[Build] Пропуск свитка (нет пустых сокетов)")
				elseif p.parts and p.slot ~= nil then
					local need_gold = math.max(p.cost or 0, p.parts_sum or 0)
					local buyable, why_no = B.all_parts_buyable(p)
					local fits, free_tot = B.slots_can_fit(p)
					local owned_all = math.max(B.card_part_counts(p), B.effective_owned_parts(p, shop.counts))
					local has_pair = B.owned_pair_upgrade(p.item, shop.counts or {}, shop.view) ~= nil
					if not B.cap_allows(p.item, owned_all, shop.state, p.is_core, p.cost, has_pair, p.pinned, shop.view) then
						buyer.skip[k] = true
						Log.Write(string.format("[Build] Пропуск %s: лимит предметов (%d/%d, только апгрейды)",
							tostring(p.item):gsub("^item_", ""), math.floor(B.owned_cap_count(shop.state)), math.floor(B.max_items_cap())))
					elseif not buyable then
						buyer.skip[k] = true
						Log.Write("[Build] Пропуск " .. tostring(p.item) .. ": " .. tostring(why_no))
					elseif money < need_gold then
						buyer.skip[k] = true
					elseif not fits then
						buyer.skip[k] = true
						Log.Write(string.format("[Build] Пропуск %s: мало слотов (свободно %d)", tostring(p.item), math.floor(free_tot or 0)))
					else
						pick = p
						break
					end
				elseif (p.cost or 0) <= money then
					local is_equip_lto = p.kind == "offer" and p.item
						and p.item ~= "item_aghanims_shard"
						and not p.item:find("^item_dark_carnival_relic_")
						and not TOOL_GOLD[p.item]
					local lto_pair = is_equip_lto and B.owned_pair_upgrade(p.item, shop.counts or {}, shop.view) ~= nil
					if is_equip_lto and not B.cap_allows(p.item, 0, shop.state, p.is_core, p.cost, lto_pair, false, shop.view) then
						buyer.skip[k] = true
						Log.Write(string.format("[Build] Пропуск LTO %s: лимит предметов (%d/%d, только апгрейды)",
							tostring(p.item):gsub("^item_", ""), math.floor(B.owned_cap_count(shop.state)), math.floor(B.max_items_cap())))
					elseif is_equip_lto and B.free_total_slots() < 1 then
						buyer.skip[k] = true
						Log.Write("[Build] Пропуск LTO " .. tostring(p.item) .. ": нет свободных слотов (9/9)")
					else
						pick = p
						break
					end
				end
			end
		end
	end

	-- Fallback: if plan_shop skipped a card we explicitly pinned or already started crafting (e.g. tight 5/6 slot_tax),
	-- buy it directly once we have the gold instead of rerolling around our own pinned item!
	if not pick then
		local best_pin, best_pm
		for _, o in ipairs(shop.offers or {}) do
			local k = pick_key(o)
			if o.item and o.parts and o.slot ~= nil and not buyer.skip[k] and not B.NEVER_BUY[o.item] and B.count_owned(o.item) == 0 then
				local owned_all, owned_real = B.card_part_counts(o)
				local eff_owned = math.max(owned_all, B.effective_owned_parts(o, shop.counts))
				local started = owned_real > 0 or (buyer.crafted_items and buyer.crafted_items[o.item] == true)
				local curse_bad = (o.aug_fit == "curse") and not o.is_core
				if (o.pinned or started) and not curse_bad and (o.mult or 0) >= 0.80 then
					local need_gold = math.max(o.cost or 0, o.parts_sum or 0)
					local has_pair = B.owned_pair_upgrade(o.item, shop.counts or {}, shop.view) ~= nil
					if need_gold > 0 and money >= need_gold
						and B.cap_allows(o.item, eff_owned, shop.state, o.is_core, o.cost, has_pair, o.pinned)
						and B.all_parts_buyable(o) and B.slots_can_fit(o) then
						local pm = (started and 2.0 or 0) + (o.is_core and 1.0 or 0) + (o.mult or 0)
						if not best_pin or pm > best_pm then best_pin, best_pm = o, pm end
					end
				end
			end
		end
		if best_pin then
			pick = best_pin
			Log.Write(string.format("[Build] Покупаем закреплённый/начатый %s за %dg (items=%d/%d)",
				(pick.item or "?"):gsub("^item_", ""), math.floor(pick.cost or 0),
				math.floor(B.owned_cap_count(shop.state)), math.floor(B.max_items_cap())))
		end
	end

	-- Save for an unaffordable life ONLY when truly on our last life (0-1 hearts), NOT in the final pre-boss shop,
	-- and within <=1000g (>=75% already in hand) — never hoard gold when we already have 2+ lives or before Cogliacci!
	local last_life = life and (life.filled or 0) <= 1
	local saving_last_life = (not final_s) and last_life and life.price and money < life.price
		and money >= life.price * 0.75 and (life.price - money) <= 1000
	if pick and saving_last_life and pick.kind ~= "life" and pick.kind ~= "craft" then
		if B.manage_pins(money) then
			if sh_act then sh_act.shop_active_at = t end
			buyer.next = t + 0.45
			return
		end
		finish_shopping(string.format("копим %d/%d на последнюю жизнь", math.floor(money), math.floor(life.price)))
		return
	end

	if not pick then
		-- Late-game 6/6 weak-slot swap (e.g. 27k gold stuck with orphaned raw components like Blade of Alacrity / Talisman of Evasion)
		if not saving_last_life and B.try_swap_weak_slot and B.try_swap_weak_slot(money, final_s, t) then
			if sh_act then sh_act.shop_active_at = t end
			buyer.next = t + 0.65
			return
		end
		-- Try step-by-step partial crafting of an unaffordable core/build card BEFORE rerolling or leaving!
		if not saving_last_life then
			local p_offer, p_part = B.pick_partial_craft(money)
			if p_offer and p_part then
				local pk = pick_key(p_offer)
				if pk ~= buyer.key then buyer.way = 1 end
				buyer.key = pk
				buyer.active = {
					item = p_offer.item,
					slot = p_offer.slot,
					started = t,
					before_count = B.count_owned(p_offer.item),
					last_part_idx = nil,
					wait_ui_until = 0,
					partial = true,
				}
				buyer.last_part_name = p_part.item or ("part#" .. tostring(p_part.index))
				Log.Write(string.format("[Build] Пошаговый крафт %s: берём %s (%d/%d)",
					(p_offer.item or "?"):gsub("^item_", ""),
					(buyer.last_part_name):gsub("^item_", ""),
					math.floor(p_part.price or 0), math.floor(money)))
				local ok_s, sent, mode = send_purchase(p_offer, buyer.way, p_part)
				if ok_s and sent then
					if sh_act then sh_act.shop_active_at = t end
					buyer.active.last_part_idx = sent.index
					buyer.crafted_items = buyer.crafted_items or {}
					buyer.crafted_items[p_offer.item] = true
					B.crafted_items = buyer.crafted_items
					buyer.last_mode = mode
					buyer.gold = money
					return
				else
					buyer.skip[pk .. ":p" .. tostring(p_part.index)] = true
					buyer.active = nil
				end
			end
		end

		-- Manage Pin/Lock toggles BEFORE rerolling or exiting so partially crafted / save_target cards survive!
		if B.manage_pins(money) then
			if sh_act then sh_act.shop_active_at = t end
			buyer.next = t + 0.45
			return
		end

		local do_reroll, rcost = B.can_reroll(money, life, want_max_life)
		if do_reroll then
			local sig_before = B.shop_signature()
			if B.trigger_reroll(1) then
				if sh_act then sh_act.shop_active_at = t end
				buyer.reroll_wait = {
					sig = sig_before,
					gold = money,
					cost = rcost,
					way = 1,
					until_t = t + 1.15,
				}
				buyer.next = t + 0.70
				return
			else
				buyer.reroll_blocked = true
			end
		end
		local why = shop.save_target
			and string.format("копим на %s (%d%s)", (shop.save_target.item or "?"):gsub("^item_", ""),
				math.floor(shop.save_target.cost or 0), shop.save_target.pinned and ", закреплён" or "")
			or (final_s and "финальный закуп завершён" or "нет выгодных покупок")
		finish_shopping(why)
		return
	end

	if sh_act then sh_act.shop_active_at = t end

	local key = pick_key(pick)
	if key ~= buyer.key then buyer.way = 1 end
	buyer.key = key
	if pick.parts and pick.slot ~= nil then
		buyer.active = {
			item = pick.item,
			slot = pick.slot,
			started = t,
			before_count = B.count_owned(pick.item),
			last_part_idx = nil,
			wait_ui_until = 0,
		}
		local first_part = B.next_unowned_part(pick)
		buyer.last_part_name = first_part and (first_part.item or ("part#" .. tostring(first_part.index))) or pick.item
		local ok_s, sent, mode = send_purchase(pick, buyer.way, first_part)
		if ok_s and sent then
			buyer.active.last_part_idx = sent.index
			buyer.last_mode = mode
			buyer.gold = money
		else
			Log.Write("[Build] Невозможно купить " .. key)
			buyer.skip[key] = true
			buyer.active = nil
		end
	else
		buyer.last_kind = pick.kind
		buyer.last_part_name = (pick.kind == "life" and (pick.tag or "life")) or pick.item or (pick.aug and pick.aug.ability) or pick.kind
		if pick.kind == "craft" then
			buyer.craft_expect = {
				key = key,
				item = pick.item,
				unknown = pick.unknown_craft == true,
				before = pick.item and B.count_owned(pick.item) or 0,
				sig = B.inv_signature(),
				price = pick.cost or pick.price or 0,
			}
		else
			buyer.craft_expect = nil
		end
		local ok_s = send_purchase(pick, buyer.way)
		if ok_s then
			buyer.gold = money
		else
			Log.Write("[Build] Невозможно купить " .. key)
			buyer.skip[key] = true
			buyer.craft_expect = nil
		end
	end
end

local function in_mode()
	return Engine.IsInGame() and Engine.GetLevelNameShort() == "camp"
end

-- also called from OnDraw, since OnUpdate stops while paused
local function refresh_shop()
	local now = os.clock()
	if shop.visit ~= (dialog and dialog.opened) then
		shop.visit, shop.next = dialog and dialog.opened, 0
	end
	if now < shop.next then return end
	shop.next = now + 1.0
	local profile_started = shop.profile_start()
	read_shop()
	shop.profile_finish("read", profile_started)
end

function build.OnUpdate()
	if not ui.enable:Get() or not in_mode() then return end
	shop.profile_enabled = ui.profile:Get()
	recover_dialog()
	update_sockets()
	if not (dialog and shop_open()) then publish_npc_pick() end
	-- the socket prompt may replace the shop view, so this runs whether or not the shop reads open
	B.tick_close_grid()
	if buyer.socket then socket_step() end
	local buying = shop_open() and selfplay_on()
	if shop_open() then refresh_shop() end
	if buying then
		if buyer.visit ~= dialog.opened then
			buyer.visit, buyer.done, buyer.gold, buyer.key, buyer.misses, buyer.way, buyer.skip = dialog.opened, false, nil, nil, 0, 1, {}
			buyer.bought_at = {}
			buyer.active, buyer.last_part_name, buyer.plan_logged, buyer.zero_gold_tries = nil, nil, false, 0
			buyer.craft_expect, buyer.craft_disabled = nil, false
		buyer.swaps, buyer.next_swap_t = 0, 0
			buyer.rerolls, buyer.free_rerolls, buyer.reroll_wait, buyer.reroll_blocked = 0, 0, nil, false
			B.shop_rerolls_done = 0
			buyer.pin_tries, buyer.pin_next, buyer.last_mode = {}, 0, nil
			buyer.next = os.clock() + 0.65
			Config.WriteString("dc_shared", "shop_done", "")
		end
		auto_buy()
		-- If a loose augment grid happened to open while shop was visible, handle it; otherwise sync only
		B.try_auto_socket_loose(not grid_open())
	elseif selfplay_on() and not buyer.socket then
		B.try_auto_socket_loose(false)
		B.try_swap_backpack()
	end
end

function build.OnDraw()
	if not ui.enable:Get() or not in_mode() then return end
	draw_sockets()
	-- OnUpdate stops while the game is paused, so the draw side recovers the dialog too
	recover_dialog()
	if not dialog then return end
	if shop_open() then
		refresh_shop()
		draw_shop()
	else
		draw_npc()
	end
end

function build.OnGameEnd()
	dialog, shop.offers, shop.picked, shop.save_target, shop.state, shop.view = nil, {}, nil, nil, nil, nil
	buyer.active, buyer.socket, buyer.done, buyer.gold, buyer.plan_logged = nil, nil, false, nil, false
	buyer.rerolls, buyer.free_rerolls, buyer.reroll_wait, buyer.reroll_blocked = 0, 0, nil, false
	B.shop_rerolls_done = 0
	B.swap_tried, B.swap_disabled, B.swap_fails, B.pending_swap, B.sockets_full_sig = {}, false, 0, nil, nil
	B.deferred_loose, B.last_inv_sig, B.inv_sig_changed_at = {}, nil, nil
	B.bad_affix_fails, B.perm_bad_affixes = {}, {}
	B.shop_done_at = nil
	npc_view = {at = 0, cards = {}}
	B.seen_affixes, B.loose_queue, B.loose_grid_since, B.loose_next = nil, nil, nil, 0
	B.loose_click_sig, B.loose_open_tries, B.loose_open_next, B.close_grid_plan, B.match_seen_at = nil, {}, 0, nil, nil
	B.slotted_affixes, B.bad_affixes, B.shop_new_affixes, B.pending_loose_move, B.last_filled_total, B.socket_changed_at, B.no_grid_sock_try = {}, {}, {}, nil, nil, nil, nil
	B.locked_slots = {}
	buyer.crafted_items = {}
	B.crafted_items = {}
	B._gm = nil
	Config.WriteString("dc_shared", "shop_done", "")
end

return build
