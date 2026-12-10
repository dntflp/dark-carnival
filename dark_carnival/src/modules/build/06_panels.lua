--#region Panels
local cached = {}
local function find(id, prefer_custom)
	local panel = cached[id]
	if panel then
		local ok_v, valid = pcall(B._pvalid, panel)
		if ok_v and valid then
			local ok_vis, vis = pcall(B._pvis, panel)
			-- Panorama can keep stale hidden panels alive with IsValid()==true after reloads/respawns:
			-- re-resolve if a cached CustomUI/shop panel is hidden so we never stick to a dead "0" Currency panel.
			if (not prefer_custom) or (ok_vis and vis) then return panel end
		else
			cached[id] = nil
		end
	end
	local hud = Panorama.GetPanelByName("DotaHud", false)
	if not hud then return nil end
	local found
	if prefer_custom then
		local ok_cr, croot = pcall(B._pfind, hud, "CustomUIRoot")
		if ok_cr and croot then
			local ok_cf, cf = pcall(B._pfind, croot, id)
			if ok_cf and cf then found = cf end
		end
	end
	if not found then
		local ok_f, hf = pcall(B._pfind, hud, id)
		if ok_f and hf then found = hf end
	end
	cached[id] = found or panel
	return cached[id]
end

local function each_child(panel, fn, depth)
	if not panel then return end
	depth = depth or 0
	if depth > 14 then return end
	local ok_v, valid = pcall(B._pvalid, panel)
	if not (ok_v and valid) then return end
	local ok_n, count = pcall(B._pchild_cnt, panel)
	if not (ok_n and type(count) == "number") then return end
	for i = 0, count - 1 do
		local ok_c, child = pcall(B._pchild_at, panel, i)
		if ok_c and child then
			local ok_cv, cvalid = pcall(B._pvalid, child)
			if ok_cv and cvalid then
				local ok_f, res = pcall(fn, child)
				if ok_f and res ~= false then each_child(child, fn, depth + 1) end
			end
		end
	end
end

local function text_of(panel)
	if not panel then return nil end
	local ok_t, txt = pcall(B._ptext, panel)
	return ok_t and txt or nil
end

local function bounds(panel)
	if not panel then return nil end
	local ok_b, b = pcall(B._pbounds, panel)
	if not (ok_b and b) then return nil end
	return b
end

local function item_from_src(src)
	if not src then return nil end
	local name = src:match("items/dark_carnival_game_mode/([%w_]+)%.png") or src:match("items/([%w_]+)%.png")
	return name and ("item_" .. name) or nil
end

-- GetImageSrc logs an engine error on anything but plain Image panels (item pictures are DOTAItemImage)
local function image_src(panel)
	if not panel then return nil end
	local ok_t, pt = pcall(panel.GetPanelType, panel)
	if ok_t and pt == "Image" then
		local ok_s, src = pcall(panel.GetImageSrc, panel)
		return ok_s and src or nil
	end
end

-- string.upper leaves Cyrillic alone; the RU shop may print names in either case
local function upper(text)
	text = text:upper()
	text = text:gsub("\xD0([\xB0-\xBF])", function(c) return "\xD0" .. string.char(c:byte() - 0x20) end)
	text = text:gsub("\xD1([\x80-\x8F])", function(c) return "\xD0" .. string.char(c:byte() + 0x20) end)
	return (text:gsub("\xD1\x91", "\xD0\x81"))
end

local ITEM_IDS = __require("assets.dc_item_ids")

local function item_by_title(text)
	if not text or text == "" then return nil end
	return ITEM_BY_TITLE[text] or ITEM_BY_TITLE[upper(text)]
end

local function number_of(text)
	if not text then return nil end
	local digits = text:gsub("[^%d]", "")
	return tonumber(digits)
end

local function is_number(text)
	if not text then return false end
	-- Strip NBSP (U+00A0), narrow NBSP (U+202F), and Unicode spaces (U+2000..U+200B) used by RU/ICU locale
	local clean = text:gsub("\194\160", " "):gsub("\226\128\175", " "):gsub("\226\128[\128-\139]", " ")
	return clean:find("%d") ~= nil and clean:match("^%s*[%d%., ]+%s*$") ~= nil
end

local function gold()
	local best_pos, saw_zero, src_tag = nil, false, "none"
	local function scan_panel(panel, tag)
		if not panel then return end
		local ok_vis, pvis = pcall(B._pvis, panel)
		local is_vis = ok_vis and pvis and true or false
		local own_t = text_of(panel)
		if own_t and own_t:match("%d") then
			local n = number_of(own_t)
			if n then
				if n > 0 and (is_vis or best_pos == nil) and (best_pos == nil or n > best_pos) then
					best_pos, src_tag = n, tag
				elseif n == 0 and is_vis then
					saw_zero = true
				end
			end
		end
		each_child(panel, function(p)
			local t = text_of(p)
			if t and t:match("%d") then
				local n = number_of(t)
				if n then
					local ok_cv, cvis = pcall(B._pvis, p)
					local vis = is_vis and (not ok_cv or cvis)
					if n > 0 and (vis or best_pos == nil) and (best_pos == nil or n > best_pos) then
						best_pos, src_tag = n, tag
					elseif n == 0 and vis then
						saw_zero = true
					end
				end
			end
		end)
	end
	local ids = {"Currency", "ShopCurrency", "GoldLabel", "CurrencyLabel", "PlayerGold"}
	-- 1) Prefer ShopFrame & CustomUIRoot so a stale/hidden DotaHud "Currency" panel reading "0" never shadows real gold
	local frame = find("ShopFrame", true)
	if frame then
		for _, pid in ipairs(ids) do
			local ok_f, sp = pcall(B._pfind, frame, pid)
			if ok_f and sp then scan_panel(sp, "shop:" .. pid) end
		end
	end
	if not best_pos then
		for _, pid in ipairs(ids) do
			local cp = find(pid, true)
			if cp then scan_panel(cp, "ui:" .. pid) end
			if best_pos then break end
		end
	end
	-- 2) If still 0/nil, search visible ShopFrame header labels (skip item cards/prices) for currency/gold IDs
	if not best_pos and frame then
		local skip_sub = {
			BasicItemsContainer = true, EnchantmentScrollsContainer = true,
			LimitedTimeOffersContainer = true, LifeItem = true, RerollItem = true,
		}
		each_child(frame, function(p)
			local ok_id, pid = pcall(B._pid, p)
			if ok_id and pid then
				if skip_sub[pid] then return false end
				local lp = pid:lower()
				if lp:find("currency", 1, true) or lp == "gold" or lp:find("goldlabel", 1, true)
					or lp:find("goldamount", 1, true) or lp:find("playergold", 1, true) then
					local t = text_of(p)
					if t and t:match("%d") and is_number(t) then
						local n = number_of(t)
						if n and n > 0 and (best_pos == nil or n > best_pos) then
							best_pos, src_tag = n, "hdr:" .. pid
						end
					end
				end
			end
		end)
	end
	-- 3) Last-resort Dota engine Player API (guarded with pcall)
	if not best_pos and Players and Players.GetLocal and Player and Player.GetTotalGold then
		local ok_g, pg = pcall(function()
			local lp = Players.GetLocal()
			return lp and Player.GetTotalGold(lp) or nil
		end)
		if ok_g and type(pg) == "number" and pg > 0 then
			best_pos, src_tag = math.floor(pg), "player_api"
		end
	end
	-- Never keep a stale "0" Currency panel pinned in cache
	if not best_pos then
		cached["Currency"] = nil
		B.last_gold_src = saw_zero and "zero_vis" or src_tag
		return 0
	end
	B.last_gold_src = src_tag
	return best_pos
end

---@return table? augment {ability, title, rarity, lines}
local function read_augment(details)
	local aug = {lines = {}}
	local ok_cl, det_eld = pcall(function()
		return details:HasClass("Eldritch") or details:HasClass("IsEldritch") or details:HasClass("Cursed") or details:HasClass("IsCurse") or details:HasClass("Negative")
	end)
	if ok_cl and det_eld then aug.rarity = -3 end
	each_child(details, function(q)
		if not q:IsVisible() then return false end
		local id = q:GetID() or ""
		if id == "AugmentDetailsEldritch" or id:lower():find("eldritch", 1, true) or id:lower():find("curse", 1, true) then
			-- eldritch / negative stage-3 augments list their penalties in their own block
			aug.rarity = -3
			each_child(q, function(r)
				local t = text_of(r)
				if t and t ~= "" then aug.lines[#aug.lines + 1] = t end
			end)
			return false
		end
		if q:HasClass("Eldritch") or q:HasClass("IsEldritch") or q:HasClass("Cursed") or q:HasClass("AffixEldritch") then
			aug.rarity = -3
		end
		local parent = q:GetParent()
		if parent and parent:GetID() == "AugmentDetailsSocket" and id ~= "" then aug.ability = id end
		if id == "AugmentAbilityImage" and not aug.icon then aug.icon = image_src(q) end
		if id == "AugmentDetailsRarityLabel" then
			local word = q:GetText() or ""
			local trimmed = word:match("^%s*(.-)%s*$") or word
			local rval = RARITY[trimmed] or RARITY[upper(trimmed)]
			if not rval then
				local uw = upper(trimmed)
				if uw:find("ELDRITCH", 1, true) or uw:find("CURS", 1, true)
					or trimmed:find("Жутк", 1, true) or trimmed:find("ЖУТК", 1, true)
					or trimmed:find("Проклят", 1, true) or trimmed:find("ПРОКЛЯТ", 1, true)
					or trimmed:find("Потусторон", 1, true) or trimmed:find("ПОТУСТОРОН", 1, true) then
					rval = -3
				elseif uw:find("IMMORTAL", 1, true) or trimmed:find("Бессмерт", 1, true) or trimmed:find("БЕССМЕРТ", 1, true) then
					rval = 8
				elseif uw:find("DIVINE", 1, true) or trimmed:find("Божеств", 1, true) or trimmed:find("БОЖЕСТВ", 1, true) then
					rval = 7
				elseif uw:find("ANCIENT", 1, true) or trimmed:find("Древн", 1, true) or trimmed:find("ДРЕВН", 1, true) then
					rval = 6
				elseif uw:find("LEGEND", 1, true) or trimmed:find("Легенд", 1, true) or trimmed:find("ЛЕГЕНД", 1, true) then
					rval = 5
				elseif uw:find("EPIC", 1, true) or uw:find("MYTH", 1, true)
					or trimmed:find("Эпичес", 1, true) or trimmed:find("ЭПИЧЕС", 1, true)
					or trimmed:find("Мифичес", 1, true) or trimmed:find("МИФИЧЕС", 1, true) then
					rval = 4
				elseif uw:find("RARE", 1, true) or trimmed:find("Редк", 1, true) or trimmed:find("РЕДК", 1, true) then
					rval = 3
				elseif uw:find("UNCOMMON", 1, true) or trimmed:find("Необыч", 1, true) or trimmed:find("НЕОБЫЧ", 1, true) then
					rval = 2
				end
			end
			if rval and rval < 0 then
				aug.rarity = rval
			else
				aug.rarity = aug.rarity or rval or 1
			end
		elseif q:HasClass("AffixName") then
			aug.title = q:GetText()
		elseif q:HasClass("AffixBodyLine") then
			aug.lines[#aug.lines + 1] = q:GetText() or ""
		end
	end)
	-- Catch Stage 3+ negative curse augments whose rarity label didn't carry the Eldritch word
	if (aug.rarity or 1) > 0 and #aug.lines > 0 then
		local neg_lines, pos_lines = 0, 0
		for _, ln in ipairs(aug.lines) do
			local ul = upper(ln)
			local is_cd = ul:find("COOLDOWN", 1, true) or ul:find("ПЕРЕЗАР", 1, true)
				or ul:find("MANA COST", 1, true) or ul:find("РАСХОД МАН", 1, true)
				or ul:find("INTERVAL", 1, true) or ul:find("ИНТЕРВАЛ", 1, true)
				or ul:find("DELAY", 1, true) or ul:find("ЗАДЕРЖ", 1, true)
			local is_dmg_taken = ul:find("DAMAGE TAKEN", 1, true) or ul:find("INCOMING DAMAGE", 1, true)
				or ul:find("ПОЛУЧАЕМ", 1, true) or ul:find("SHOP COST", 1, true) or ul:find("GOLD COST", 1, true)
				or ul:find("СТОИМОСТ", 1, true)
			if ln:find("^%s*%-") or ln:find("%s%-%d") then
				if is_cd or is_dmg_taken then pos_lines = pos_lines + 1 else neg_lines = neg_lines + 1 end
			elseif ln:find("^%s*%+") or ln:find("%s%+%d") then
				if is_dmg_taken or ul:find("COOLDOWN", 1, true) or ul:find("ПЕРЕЗАР", 1, true) then
					neg_lines = neg_lines + 1
				else
					pos_lines = pos_lines + 1
				end
			end
		end
		if neg_lines > 0 and pos_lines == 0 then
			aug.rarity = -3
		end
	end
	if not aug.ability and aug.icon then
		local stem = aug.icon:match("([^/\\]+)_png")
		if stem and stem ~= "" then aug.ability = stem end
	end
	if not aug.ability and aug.title and aug.title ~= "" then
		local up_t = upper(aug.title)
		if up_t:find("BASE STATS", 1, true) or up_t:find("БАЗОВЫЕ ХАРАКТЕР", 1, true) or up_t:find("ХАРАКТЕРИСТИКИ ПРЕДМЕТА", 1, true) then
			aug.ability = "item_stat_bonus"
		elseif up_t:find("EXTRA CHARGE", 1, true) or up_t:find("ДОП. ЗАРЯД", 1, true) or up_t:find("ЗАРЯД", 1, true) then
			aug.ability = "item_extra_charge"
		elseif up_t:find("ACTIVE", 1, true) or up_t:find("АКТИВН", 1, true) then
			aug.ability = "item_active_bonus"
		else
			-- Match title words against current hero's ability stems (handles localized & iconless item augments)
			local key = hero_key()
			local norm = up_t:gsub("[^%w%s]", " "):gsub("%s+", "_")
			for _, ab in ipairs(plan().abilities or {}) do
				if norm:find(ab:upper(), 1, true) then
					aug.ability = key .. "_" .. ab
					break
				end
			end
			if not aug.ability then
				local hero = Heroes.GetLocal()
				if hero then
					for i = 0, 15 do
						local a = NPC.GetAbilityByIndex(hero, i)
						if a then
							local an = strip_dc(Ability.GetName(a) or "")
							if an:sub(1, #key + 1) == key .. "_" then
								local suffix = an:sub(#key + 2):upper()
								if #suffix >= 4 and norm:find(suffix, 1, true) then
									aug.ability = an
									break
								end
							end
						end
					end
				end
			end
		end
	end
	if aug.ability or (aug.rarity or 1) < 0 or (aug.title and aug.title ~= "") or #aug.lines > 0 then
		return aug
	end
end

-- Hidden copies of "OWNED", rarity and old prices sit in every card, so only visible panels count.
---@return table offer {item, price, discount, augments, parts = {{item, price, old, owned, recipe}}, rect}
local function read_offer(card)
	local offer = {augments = {}, parts = {}, discount = 0, pinned = false, rect = bounds(card)}
	local after_total = false
	local rows
	local card_ok, card_pin = pcall(function()
		return card:HasClass("Pinned") or card:HasClass("IsPinned") or card:HasClass("Locked") or card:HasClass("IsLocked")
			or card:HasClass("ItemLocked") or card:HasClass("CardLocked") or card:HasClass("ShopItemLocked")
			or card:HasClass("ShopItemPinned") or card:HasClass("PinActive") or card:HasClass("Frozen")
	end)
	if card_ok and card_pin then offer.pinned = true end

	-- header: item name, TOTAL: price, and round Pin/Lock toggle button above ItemComponentContainer
	local fallback_hdr_btn
	local card_r = offer.rect
	local function check_pin_active(p)
		if p:HasClass("Pinned") or p:HasClass("IsPinned") or p:HasClass("Locked") or p:HasClass("IsLocked")
			or p:HasClass("ItemLocked") or p:HasClass("CardLocked") or p:HasClass("ShopItemLocked")
			or p:HasClass("Selected") or p:HasClass("Active") or p:HasClass("Checked") or p:HasClass("Toggled")
			or p:HasClass("ShopItemPinned") or p:HasClass("PinActive") or p:HasClass("Frozen") then
			return true
		end
		if p.IsSelected then
			local ok_sel, sel = pcall(p.IsSelected, p)
			if ok_sel and sel == true then return true end
		end
		return false
	end
	each_child(card, function(p)
		if not p:IsVisible() then return false end
		local pid = p:GetID() or ""
		if pid == "ItemComponentContainer" then rows = p return false end
		local lpid = pid:lower()
		local pt = p:GetPanelType() or ""
		local is_pin_img = false
		if pt == "Image" then
			local src_i = image_src(p)
			if src_i and (src_i:lower():find("pin", 1, true) or src_i:lower():find("lock", 1, true)) then
				is_pin_img = true
			end
		end
		if lpid:find("pin", 1, true) or lpid:find("lock", 1, true)
			or lpid:find("freeze", 1, true) or lpid:find("keep", 1, true)
			or p:HasClass("PinButton") or p:HasClass("LockButton") or p:HasClass("PinIcon")
			or p:HasClass("PinToggle") or p:HasClass("FreezeButton") or is_pin_img then
			local tgt = p
			if is_pin_img or pt == "Image" then
				local par = p:GetParent()
				if par and par ~= card then
					local ppt = par:GetPanelType() or ""
					local plid = (par:GetID() or ""):lower()
					if ppt == "Button" or ppt == "ToggleButton" or plid:find("pin", 1, true) or plid:find("lock", 1, true) then
						tgt = par
					end
				end
			end
			offer.pin_panel = tgt
			if check_pin_active(tgt) or check_pin_active(p) then
				offer.pinned = true
			end
		elseif not offer.pin_panel and pt ~= "DOTAItemImage" and pt ~= "Label" then
			local pr = bounds(p)
			local near_top = (not card_r) or (pr and pr.y <= card_r.y + 165)
			local is_btn = (pt == "Button" or pt == "ToggleButton" or pt == "TextButton")
			local is_centered_round = card_r and pr and pr.w >= 18 and pr.w <= 48 and pr.h >= 18 and pr.h <= 48
				and math.abs(pr.w - pr.h) <= 10
				and math.abs((pr.x + pr.w * 0.5) - (card_r.x + card_r.w * 0.5)) <= card_r.w * 0.25
				and pr.y >= card_r.y + 18 and pr.y <= card_r.y + 115
			if pr and near_top and ((is_btn and pr.w >= 14 and pr.w <= 68 and pr.h >= 14 and pr.h <= 68) or is_centered_round) then
				local lbl = text_of(p)
				if not lbl or lbl == "" then
					if is_btn or not fallback_hdr_btn then
						fallback_hdr_btn = p
					end
					if check_pin_active(p) then offer.pinned = true end
				end
			end
		end
		if not offer.item and (p:GetPanelType() or "") == "Image" then
			local itn = item_from_src(image_src(p))
			if itn and not itn:find("pin", 1, true) and not itn:find("lock", 1, true) then
				offer.item = itn
			end
		end
		local t = text_of(p)
		if t and t ~= "" then
			if not offer.item and item_by_title(t) then
				offer.item = item_by_title(t)
			elseif t:find(":") then
				local tail = t:match(":%s*(.+)$")
				if tail and not offer.price and is_number(tail) then
					offer.price = number_of(tail)
				elseif not t:find("%d") then
					after_total = true
				end
			elseif after_total and not offer.price and is_number(t) then
				offer.price = number_of(t)
			end
		end
	end)
	if not offer.pin_panel and fallback_hdr_btn then
		offer.pin_panel = fallback_hdr_btn
	end

	-- one row per part; the row's classes say whether we own it and whether it is the recipe
	local vis_i = 0
	for i = 0, rows and rows:GetChildCount() - 1 or -1 do
		local row = rows:GetChild(i)
		if row and row:IsVisible() then
			-- recipe rows carry OwnedItem as styling even when not owned
			local recipe = row:HasClass("IsRecipe")
			local disabled = row:HasClass("Disabled") or row:HasClass("RecipeLocked") or row:HasClass("Locked")
			local part = {owned = row:HasClass("OwnedItem") and not recipe, recipe = recipe, disabled = disabled, augments = {}, index = i, vis_index = vis_i, panel = row, rect = bounds(row)}
			vis_i = vis_i + 1
			local numbers, saw_recipe_lbl = {}, false
			each_child(row, function(p)
				if not p:IsVisible() then return false end
				local pt = p:GetPanelType()
				if pt == "DOTADarkCarnivalAugmentDetails" then
					local aug = read_augment(p)
					if aug then part.augments[#part.augments + 1] = aug end
					return false
				end
				if not part.item and pt == "Image" then
					local itn = item_from_src(image_src(p))
					if itn then part.item = itn end
				end
				local t = pt == "Label" and p:GetText() or nil
				if not t or t == "" then return end
				if t:find("%%") and t:find("-") then
					offer.discount = math.max(offer.discount, number_of(t) or 0)
				elseif is_number(t) then
					numbers[#numbers + 1] = number_of(t)
				else
					local up_t = upper(t)
					if up_t:find("RECIPE", 1, true) or up_t:find("РЕЦЕПТ", 1, true) then
						saw_recipe_lbl = true
					elseif not part.recipe and (up_t == "OWNED" or up_t == "ЕСТЬ"
						or up_t:find("ЕСТЬ У ВАС", 1, true) or up_t:find("ИМЕЕТСЯ", 1, true)
						or up_t:find("В НАЛИЧИИ", 1, true) or up_t:find("КУПЛЕНО", 1, true)
						or up_t:find("ПРИОБРЕТЕНО", 1, true)) then
						part.owned = true
					end
					if not part.item then
						part.item = item_by_title(t)
					end
				end
			end)
			-- a changed price prints the old one first
			part.price = numbers[#numbers]
			part.old = numbers[1]
			if not part.recipe and not part.item and part.price and rows and i == rows:GetChildCount() - 1 then
				local od = offer.item and ITEM_DATA[offer.item]
				local expects_recipe = not (od and od.parts)
				if od and od.parts then
					for _, cp in ipairs(od.parts) do
						if cp:find("^item_recipe_") then expects_recipe = true break end
					end
				end
				if expects_recipe then saw_recipe_lbl = true end
			end
			if saw_recipe_lbl and not part.recipe then
				part.recipe = true
				part.owned = false
			end
			if part.recipe and not part.item and offer.item then
				local base = offer.item:gsub("^item_", "")
				local rname = "item_recipe_" .. base
				if not ITEM_IDS[rname] then
					local dcr = "item_recipe_dc_" .. base:gsub("^dc_", "")
					if ITEM_IDS[dcr] then rname = dcr end
				end
				part.item = rname
			end
			if not part.owned then
				local row_disc = (part.price and part.old and part.price < part.old) or (offer.discount or 0) > 0
				for _, aug in ipairs(part.augments) do
					-- what the augment added to this part's price (if any surcharge over base price)
					if #part.augments == 1 and part.price and part.old and part.price > part.old then
						aug.premium = part.price - part.old
					end
					if row_disc then aug.discounted = true end
					offer.augments[#offer.augments + 1] = aug
				end
			end
			offer.parts[#offer.parts + 1] = part
		end
	end

	-- Fallback component resolver: if a row's title wasn't in ITEM_BY_TITLE (e.g. new patch/RU string),
	-- match it against remaining non-recipe entries of ITEM_DATA[offer.item].parts by base price or position.
	local odata = offer.item and ITEM_DATA[offer.item]
	if odata and odata.parts then
		local unresolved = {}
		for _, p in ipairs(offer.parts) do
			if not p.item and not p.recipe then unresolved[#unresolved + 1] = p end
		end
		if #unresolved > 0 then
			local rem = {}
			for _, cname in ipairs(odata.parts) do
				if not cname:find("^item_recipe_") then rem[#rem + 1] = cname end
			end
			for _, p in ipairs(offer.parts) do
				if p.item and not p.recipe then
					local pbase = p.item:gsub("^item_dc_", "item_")
					for ri, cname in ipairs(rem) do
						if cname == p.item or cname:gsub("^item_dc_", "item_") == pbase then
							table.remove(rem, ri)
							break
						end
					end
				end
			end
			-- Pass 1: exact base-cost match
			local left = {}
			for _, p in ipairs(unresolved) do
				local ref = p.old or p.price
				local hit_i
				if ref and ref > 0 then
					for ri, cname in ipairs(rem) do
						local cd = ITEM_DATA[cname]
						if cd and cd.c == ref then
							if hit_i then hit_i = nil break end
							hit_i = ri
						end
					end
				end
				if hit_i then
					p.item = table.remove(rem, hit_i)
				else
					left[#left + 1] = p
				end
			end
			-- Pass 2: 1-to-1 remaining parts
			if #left > 0 and #left == #rem then
				for i, p in ipairs(left) do p.item = rem[i] end
			end
		end
	end

	offer.rect = bounds(card)
	offer.panel = card
	return offer
end

local function visible_labels(panel)
	local out = {}
	each_child(panel, function(p)
		if not p:IsVisible() then return false end
		local t = text_of(p)
		if t and t ~= "" then out[#out + 1] = t end
	end)
	return out
end

-- B is forward-declared above build.OnPostReceivedNetMessage so helpers can access it at runtime

-- Match a "CRAFTABLE FROM INVENTORY" recipe button (price only, DOTAItemImage can't expose GetImageSrc in Lua)
-- against ITEM_DATA recipes whose non-recipe components are ALL currently owned in slots 0..8.
local function match_craftable_from_inv(price, counts, used_names)
	if not (counts and price and price >= 0) then return nil, {} end
	local best_name, best_parts, best_err = nil, nil, math.huge
	for cname, d in pairs(ITEM_DATA) do
		if d and d.parts and #d.parts >= 1 and not (used_names and used_names[cname])
			and B.same_count(counts, cname) == 0 then
			local need = {}
			local non_rec = 0
			local parts_cost = 0
			local has_recipe = false
			for _, p in ipairs(d.parts) do
				if p:find("^item_recipe_") then
					has_recipe = true
				else
					non_rec = non_rec + 1
					need[p] = (need[p] or 0) + 1
					parts_cost = parts_cost + B.item_cost(p, 0)
				end
			end
			if non_rec >= 1 and (has_recipe or non_rec >= 2) then
				local ok_all = true
				local consumed = {}
				for pn, q in pairs(need) do
					if B.same_count(counts, pn) < q then ok_all = false break end
					for _ = 1, q do consumed[#consumed + 1] = pn end
				end
				if ok_all then
					local full_c = B.item_cost(cname, 0)
					local rec_c = math.max(0, full_c - parts_cost)
					if price == 0 then
						-- Free 0g recipe-less combines (e.g. Bloodstone = Veil + Soul Booster, Kaya & Sange, S&Y, Y&K, Octarine)
						if not has_recipe and non_rec >= 2 then
							local score_err = rec_c - non_rec * 100 - full_c * 0.001
							if score_err < best_err then
								best_name, best_parts, best_err = cname, consumed, score_err
							end
						end
					else
						-- Check both full recipe cost and -20% discounted / scaled DC recipe cost
						local err = math.min(
							math.abs(rec_c - price),
							math.abs(rec_c * 0.80 - price),
							math.abs(rec_c * 1.15 - price)
						)
						local tol = math.max(450, price * 0.45)
						if rec_c > 0 and err <= tol then
							-- Prefer exact cost match, breaking ties toward multi-slot combines
							local score_err = err - (non_rec >= 2 and 60 or 0)
							if score_err < best_err then
								best_name, best_parts, best_err = cname, consumed, score_err
							end
						elseif rec_c == 0 and non_rec >= 2 and price <= 2500 and best_err > 1200 then
							-- Custom Dark Carnival recipe cost (not listed in vanilla full_c - parts_cost)
							best_name, best_parts, best_err = cname, consumed, 1200 - non_rec * 80
						end
					end
				end
			end
		end
	end
	return best_name, best_parts or {}
end

-- Read "CRAFTABLE FROM INVENTORY:" recipe upgrade buttons beneath BasicItemsContainer (e.g. Wind Waker 1400g, Greaves 1075g)
local function read_craftable_specials(specials, counts)
	specials.crafts = {}
	local basic = find("BasicItemsContainer")
	if not basic then return end
	local shop_root = basic
	for _ = 1, 5 do
		local par = shop_root:GetParent()
		if not par then break end
		local pid = (par:GetID() or ""):lower()
		shop_root = par
		if pid:find("shop", 1, true) and not pid:find("container", 1, true) then break end
	end

	local skip_ids = {
		BasicItemsContainer = true,
		EnchantmentScrollsContainer = true,
		LimitedTimeOffersContainer = true,
		LifeItem = true,
		RerollItem = true,
	}
	local function is_non_craft_str(s)
		if not s or s == "" then return false end
		local us = upper(s)
		return us:find("LIFE", 1, true) ~= nil or us:find("REROLL", 1, true) ~= nil
			or us:find("REFRESH", 1, true) ~= nil or us:find("TOME", 1, true) ~= nil
			or us:find("SOCKET", 1, true) ~= nil or us:find("SCROLL", 1, true) ~= nil
			or us:find("ENCHANT", 1, true) ~= nil or us:find("LOCK", 1, true) ~= nil
			or us:find("PIN", 1, true) ~= nil or us:find("TOOL", 1, true) ~= nil
			or us:find("ЖИЗН", 1, true) ~= nil or us:find("ОБНОВ", 1, true) ~= nil
			or us:find("СВИТОК", 1, true) ~= nil or us:find("СВИТК", 1, true) ~= nil
			or us:find("СОКЕТ", 1, true) ~= nil or us:find("ЯЧЕЙК", 1, true) ~= nil
			or us:find("РЕРОЛЛ", 1, true) ~= nil or us:find("КНИГ", 1, true) ~= nil
			or us:find("ФОЛИАНТ", 1, true) ~= nil or us:find("ПРИМОЧК", 1, true) ~= nil
			or us:find("ЗАКРЕП", 1, true) ~= nil or us:find("ЗАМЕНИТ", 1, true) ~= nil
			or us:find("ПЕРЕБРОС", 1, true) ~= nil or us:find("СМЕНИТ", 1, true) ~= nil
			or us:find("REPLACE", 1, true) ~= nil
	end
	local cand_btns, seen_p = {}, {}
	local function extract_craft_btn(btn)
		if not btn or seen_p[btn] or not btn:IsVisible() then return end
		if btn == specials.reroll_panel or (specials.life and btn == specials.life.panel) then return end
		local bid = btn:GetID() or ""
		if skip_ids[bid] or is_non_craft_str(bid) then return end
		if btn:HasClass("Purchased") or btn:HasClass("Hidden") or btn:HasClass("Empty") then return end
		local has_icon, price, title_item, rejected = false, nil, nil, false
		local icon_item = nil
		each_child(btn, function(p)
			if rejected or not p:IsVisible() then return false end
			if p == specials.reroll_panel or (specials.life and p == specials.life.panel) then rejected = true return false end
			local pid = p:GetID() or ""
			if skip_ids[pid] or is_non_craft_str(pid) then rejected = true return false end
			local pt = p:GetPanelType() or ""
			if pt == "DOTAItemImage" then
				has_icon = true
			elseif pt == "Image" then
				local src = image_src(p)
				local itn = item_from_src(src)
				if itn then has_icon = true; icon_item = icon_item or itn end
			elseif pt == "Label" then
				local txt = p:GetText()
				if txt and txt ~= "" then
					if is_non_craft_str(txt) then rejected = true return false end
					if is_number(txt) then
						local n = number_of(txt)
						if n and ((n == 0 and txt:match("^%s*0%s*$")) or (n >= 50 and n <= 15000)) then price = n end
					elseif not title_item then
						title_item = item_by_title(txt)
					end
				end
			end
		end)
		if not rejected and has_icon and price then
			seen_p[btn] = true
			cand_btns[#cand_btns + 1] = {
				panel = btn,
				rect = bounds(btn),
				price = price,
				hint_item = title_item or icon_item,
			}
		end
	end

	-- Method 1: known / probable Panorama container IDs (note: exact ID can be verified via dc_action_dumper.lua)
	local craft_box = nil
	for _, cid in ipairs({
		"CraftableItemsContainer", "CraftableFromInventory", "CraftableContainer",
		"InventoryCraftContainer", "CraftableRecipesContainer", "CraftableItems",
		"RecipeUpgradesContainer", "UpgradeItemsContainer", "InventoryUpgradesContainer",
		"AvailableUpgradesContainer", "AvailableRecipesContainer", "CombineItemsContainer",
		"QuickCraftContainer", "QuickUpgradeContainer", "OwnedRecipesContainer",
		"ShopCraftableContainer", "BottomCraftContainer", "CraftableRow", "CraftableRecipes",
		"RecipeBar", "CraftableBar",
	}) do
		local c = find(cid) or (shop_root.FindChildTraverse and shop_root:FindChildTraverse(cid))
		if c and c:IsVisible() then craft_box = c break end
	end

	-- Method 2: locate "CRAFTABLE FROM INVENTORY" (EN/RU) label inside shop_root and inspect its row container
	local craft_lbl = nil
	if not craft_box then
		each_child(shop_root, function(p)
			if craft_lbl or not p:IsVisible() then return false end
			local pid = p:GetID() or ""
			if skip_ids[pid] then return false end
			if (p:GetPanelType() or "") == "Label" then
				local u = upper(p:GetText() or "")
				if u:find("CRAFTABLE", 1, true) or u:find("FROM INVENTORY", 1, true)
					or u:find("READY TO CRAFT", 1, true) or u:find("CAN BE CRAFTED", 1, true)
					or u:find("AVAILABLE RECIPE", 1, true) or u:find("AVAILABLE UPGRADE", 1, true)
					or u:find("МОЖНО СОБРАТ", 1, true) or u:find("МОЖНО СКРАФТ", 1, true)
					or u:find("МОЖНО СОЗДАТ", 1, true) or u:find("МОЖНО УЛУЧШ", 1, true)
					or u:find("ИЗ ИНВЕНТАР", 1, true) or u:find("ИЗ ПРЕДМЕТОВ", 1, true)
					or u:find("ДОСТУПНЫЕ РЕЦЕПТ", 1, true) or u:find("ДОСТУПНЫЕ УЛУЧШ", 1, true)
					or u:find("ДОСТУПНО ДЛЯ СБОРК", 1, true) or u:find("ГОТОВО К СБОРК", 1, true)
					or u:find("СОБРАТЬ ИЗ", 1, true) or u:find("СБОРКА ИЗ", 1, true)
					or u:find("КРАФТ ИЗ", 1, true) or u:find("РЕЦЕПТЫ ИЗ", 1, true) then
					craft_lbl = p
					return false
				end
			end
		end)
		if craft_lbl then
			craft_box = craft_lbl:GetParent()
		end
	end

	if craft_box then
		-- Scale max button dimensions with shop_root width so 1440p and 4K displays are never clipped!
		local sr = bounds(shop_root)
		local max_w = (sr and sr.w and sr.w > 400) and math.max(460, sr.w * 0.44) or 760
		local max_h = (sr and sr.h and sr.h > 300) and math.max(150, sr.h * 0.24) or 260
		local function scan_box(box, depth)
			if not box or depth > 4 or not box:IsVisible() then return end
			local bxid = box:GetID() or ""
			if skip_ids[bxid] then return end
			for i = 0, box:GetChildCount() - 1 do
				local ch = box:GetChild(i)
				if ch and ch:IsVisible() then
					local cid = ch:GetID() or ""
					if not skip_ids[cid] then
						local before = #cand_btns
						local pt = ch:GetPanelType() or ""
						local cr = bounds(ch)
						if cr and cr.w >= 55 and cr.w <= max_w and cr.h >= 22 and cr.h <= max_h then
							if pt == "Button" or pt == "TextButton" or pt == "ToggleButton" or ch:GetChildCount() >= 2 then
								extract_craft_btn(ch)
							end
						end
						if #cand_btns == before then
							scan_box(ch, depth + 1)
						end
					end
				end
			end
		end
		scan_box(craft_box, 0)
		-- If header label lives inside its own small wrapper panel, also check sibling row inside grandparent (still skipping main shop containers!)
		if #cand_btns == 0 and craft_lbl and craft_box ~= shop_root then
			local gp = craft_box:GetParent()
			if gp and gp ~= shop_root and not skip_ids[gp:GetID() or ""] then
				local gpr = bounds(gp)
				local ok_gp = not (sr and gpr and sr.h > 300 and gpr.h > sr.h * 0.55)
				if ok_gp then scan_box(gp, 0) end
			end
		end
	end

	-- Note: intentionally NO blind geometric fallback band (Method 3 removed in v24):
	-- without an explicit Craftable container or "CRAFTABLE FROM INVENTORY" header,
	-- a geometric band could match escalating buttons (Life/Tome/Socket/Reroll) and drain gold.

	-- Sort left-to-right for stable indexing and match item names against owned inventory components
	table.sort(cand_btns, function(a, b)
		local ax = a.rect and a.rect.x or 0
		local bx = b.rect and b.rect.x or 0
		return ax < bx
	end)
	local used_names = {}
	for idx, cb in ipairs(cand_btns) do
		local item_name, consumed = cb.hint_item, {}
		if item_name and ITEM_DATA[item_name] and ITEM_DATA[item_name].parts then
			for _, pp in ipairs(ITEM_DATA[item_name].parts) do
				if not pp:find("^item_recipe_") and B.same_count(counts or {}, pp) > 0 then
					consumed[#consumed + 1] = pp
				end
			end
		elseif not item_name then
			item_name, consumed = match_craftable_from_inv(cb.price, counts, used_names)
		end
		local unknown_craft = false
		if item_name then
			used_names[item_name] = true
		else
			item_name = "item_dc_craft_" .. tostring(idx - 1)
			unknown_craft = true
		end
		specials.crafts[#specials.crafts + 1] = {
			kind = "craft",
			index = idx - 1,
			item = item_name,
			consumed = consumed,
			unknown_craft = unknown_craft,
			price = cb.price,
			cost = cb.price,
			panel = cb.panel,
			rect = cb.rect,
		}
	end
	-- Synthesize net-only recipe crafts when hero ALREADY owns EVERY non-recipe component
	-- (e.g. Dragon Lance + Force Staff -> Hurricane Pike 350g, Arcane + Mekansm -> Greaves, etc.)
	-- so we never get stuck at 6/6 even if the bottom Panorama row didn't list or match the craft!
	if counts and next(counts) and type(ITEM_DATA) == "table" and type(ITEM_IDS) == "table" then
		local have_craft = {}
		for _, cr in ipairs(specials.crafts) do
			if cr.item then have_craft[cr.item] = true end
		end
		local boot_br = B.owned_boot_branch and B.owned_boot_branch(counts) or nil
		for cname, d in pairs(ITEM_DATA) do
			if d and d.parts and #d.parts >= 2 and not have_craft[cname]
				and not (B.NEVER_BUY and B.NEVER_BUY[cname])
				and not (B.EARLY_JUNK and B.EARLY_JUNK[cname])
				and not (B.same_count and B.same_count(counts, cname) > 0)
				and not (boot_br and B.is_wrong_boot_sibling and B.is_wrong_boot_sibling(cname, boot_br)) then
				local rec_p, need_ok, non_rec_n, parts_sum = nil, true, 0, 0
				local rem = {}
				for ok, oc in pairs(counts) do rem[ok] = oc end
				for _, p in ipairs(d.parts) do
					if p:find("^item_recipe_") then
						if rec_p then need_ok = false; break end
						rec_p = p
					else
						non_rec_n = non_rec_n + 1
						local fk = nil
						for ok, oc in pairs(rem) do
							if oc > 0 and (ok == p or (B.same_item and B.same_item(ok, p))) then
								fk = ok; break
							end
						end
						if fk then
							rem[fk] = rem[fk] - 1
							parts_sum = parts_sum + ((ITEM_DATA[p] and ITEM_DATA[p].c) or 0)
						else
							need_ok = false; break
						end
					end
				end
				if need_ok and non_rec_n >= 2 then
					local rid, rprice, no_rec = nil, nil, false
					if rec_p then
						rid = ITEM_IDS[rec_p]
						if not rid then
							local sh = cname:gsub("^item_", "")
							rid = ITEM_IDS["item_recipe_" .. sh]
								or (sh:find("^dc_") and ITEM_IDS["item_recipe_" .. sh:gsub("^dc_", "")])
								or ITEM_IDS["item_recipe_dc_" .. sh]
						end
						rprice = math.max(50, (d.c or 0) - parts_sum)
					else
						-- Free 0g recipe-less combines (e.g. Bloodstone = Veil + Soul Booster, Kaya & Sange, S&Y, Y&K, Octarine Core!)
						rid = ITEM_IDS[cname]
						rprice = 0
						no_rec = true
					end
					if rid then
						local cons = {}
						for _, p in ipairs(d.parts) do
							if not p:find("^item_recipe_") then cons[#cons + 1] = p end
						end
						have_craft[cname] = true
						specials.crafts[#specials.crafts + 1] = {
							kind = "craft",
							index = #specials.crafts,
							item = cname,
							consumed = cons,
							unknown_craft = false,
							synthetic = true,
							no_recipe = no_rec,
							price = rprice,
							cost = rprice,
						}
					end
				end
			end
		end
	end
end

-- The right column: augment scrolls, the limited-time offer, lives; the re-roll price; and craftable inventory recipes.
local function read_specials(counts)
	local specials = {scrolls = {}, offers = {}, crafts = {}}
	local scrolls = find("EnchantmentScrollsContainer")
	-- Detect the Pin button beside the AUGMENTS header (sibling/parent of EnchantmentScrollsContainer)
	if scrolls then
		local sp_parent = scrolls:GetParent()
		if sp_parent then
			each_child(sp_parent, function(p)
				if p == scrolls or not p:IsVisible() then return false end
				local lpid = (p:GetID() or ""):lower()
				local pt = p:GetPanelType() or ""
				if lpid:find("pin", 1, true) or lpid:find("lock", 1, true) or p:HasClass("PinButton") or p:HasClass("LockButton")
					or ((pt == "Button" or pt == "ToggleButton") and not specials.aug_pin_panel and (function()
						local pr = bounds(p)
						local lt = text_of(p)
						return pr and pr.w >= 14 and pr.w <= 60 and pr.h >= 14 and pr.h <= 60 and (not lt or lt == "")
					end)()) then
					specials.aug_pin_panel = p
					specials.aug_pinned = p:HasClass("Pinned") or p:HasClass("IsPinned") or p:HasClass("Locked")
						or p:HasClass("Selected") or p:HasClass("Active") or p:HasClass("Checked")
						or sp_parent:HasClass("Pinned") or sp_parent:HasClass("IsPinned") or sp_parent:HasClass("Locked")
				end
			end)
		end
	end
	for i = 0, scrolls and scrolls:GetChildCount() - 1 or -1 do
		local card = scrolls:GetChild(i)
		if card and card:IsVisible() then
			local entry = {rect = bounds(card), panel = card, kind = "scroll", index = i}
			each_child(card, function(p)
				if not p:IsVisible() then return false end
				local kind = p:GetPanelType()
				if kind == "DOTADarkCarnivalAugmentDetails" then entry.aug = read_augment(p) return false end
				local t = kind == "Label" and p:GetText()
				if t and is_number(t) then entry.price = number_of(t) end
			end)
			if entry.aug and entry.price then
				entry.aug.scroll_price = entry.price
				specials.scrolls[#specials.scrolls + 1] = entry
			end
		end
	end

	local offers = find("LimitedTimeOffersContainer")
	for i = 0, offers and offers:GetChildCount() - 1 or -1 do
		local card = offers:GetChild(i)
		if card and card:IsVisible() then
			local entry = {rect = bounds(card), panel = card, kind = "offer", index = i, augments = {}, discount = 0}
			local numbers = {}
			each_child(card, function(p)
				if not p:IsVisible() then return false end
				local kind = p:GetPanelType()
				if kind == "DOTADarkCarnivalAugmentDetails" then
					local aug = read_augment(p)
					if aug then
						aug.discounted = true
						entry.augments[#entry.augments + 1] = aug
					end
					return false
				end
				if kind == "Label" then
					local t = p:GetText()
					if t and t ~= "" then
						if t:find("%%") and t:find("-") then
							entry.discount = math.max(entry.discount, number_of(t) or 0)
						elseif is_number(t) then
							numbers[#numbers + 1] = number_of(t)
						elseif not entry.item then
							entry.item = item_by_title(t)
						end
					end
				end
			end)
			entry.price, entry.old = numbers[#numbers], numbers[1]
			if entry.item and entry.price then specials.offers[#specials.offers + 1] = entry end
		end
	end

	local life = find("LifeItem")
	if life and life:IsVisible() and not life:HasClass("AtMaxLives") and not life:HasClass("MaxLives") and not life:HasClass("Purchased") then
		local filled, total = 0, 0
		each_child(life, function(p)
			if p:HasClass("ShopLifeHeart") then
				total = total + 1
				local full
				for j = 0, p:GetChildCount() - 1 do
					local c = p:GetChild(j)
					if c and c:HasClass("ShopLifeHeartFilled") then full = c end
				end
				if full and full:IsVisible() then filled = filled + 1 end
				return false
			end
		end)
		local price, fallback_price, saw_max_lbl = nil, nil, false
		for _, t in ipairs(visible_labels(life)) do
			local up_l = upper(t)
			if up_l == "MAX" or up_l:find("MAX ", 1, true) or up_l:find("FULL", 1, true)
				or up_l:find("МАКС", 1, true) or up_l:find("ПОЛН", 1, true) then
				saw_max_lbl = true
			elseif is_number(t) then
				local n = number_of(t)
				if n and n >= 50 then price = n elseif n and n > 0 then fallback_price = n end
			end
		end
		price = price or fallback_price
		local at_max = saw_max_lbl or life:HasClass("FullLives")
		if total > 0 and filled >= total then
			-- Only assume 1 missing heart if the button still looks genuinely purchasable (not marked max/full/disabled without CannotAfford)
			local dis_only = life:HasClass("Disabled") and not life:HasClass("CannotAfford")
			if at_max or dis_only then
				at_max = true
			else
				filled = total - 1
			end
		end
		-- the portraits know what's left; this row read full at every purchase
		local left = B.lives_left and B.lives_left()
		if left then filled = math.min(left, total) end
		if price and not at_max then specials.life = {price = price, filled = filled, total = total, rect = bounds(life), panel = life, kind = "life"} end
	end

	local reroll = find("RerollItem")
	if reroll and reroll:IsVisible() then
		local blocked = reroll:HasClass("Disabled") or reroll:HasClass("OutOfRerolls")
			or reroll:HasClass("NoRerolls") or reroll:HasClass("MaxRerolls")
			or reroll:HasClass("Locked") or reroll:HasClass("CannotAfford")
			or reroll:HasClass("Purchased")
		local ok_en, is_en = pcall(function() return reroll.IsEnabled and reroll:IsEnabled() end)
		if ok_en and is_en == false then blocked = true end
		local is_free, cost_num = false, nil
		for _, t in ipairs(visible_labels(reroll)) do
			local up_t = upper(t)
			if up_t:find("FREE", 1, true) or up_t:find("БЕСПЛАТ", 1, true) then
				is_free = true
			elseif is_number(t) then
				local n = number_of(t)
				if n and n >= 0 then cost_num = n end
			end
		end
		if is_free then
			specials.reroll = 0
		elseif cost_num ~= nil then
			specials.reroll = cost_num
		end
		specials.reroll_panel = reroll
		specials.reroll_ready = (not blocked) and (specials.reroll ~= nil)
	end
	read_craftable_specials(specials, counts)
	return specials
end
--#endregion

