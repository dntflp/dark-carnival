--#region Shop
local shop = {offers = {}, specials = {scrolls = {}, offers = {}}, next = 0, money = 0, lines = {}, profile_enabled = false,
	profile = {report_at = 0, read_total = 0, read_peak = 0, read_count = 0, draw_total = 0, draw_peak = 0, draw_count = 0}}

do
	local function profile_start()
		if not shop.profile_enabled then return nil end
		if shop.profile.report_at == 0 then shop.profile.report_at = os.clock() + 5 end
		return os.clock()
	end

	local function profile_finish(kind, started)
		if not started then return end
		local profile = shop.profile
		local elapsed = os.clock() - started
		local total_key, peak_key, count_key = kind .. "_total", kind .. "_peak", kind .. "_count"
		profile[total_key] = profile[total_key] + elapsed
		profile[peak_key] = math.max(profile[peak_key], elapsed)
		profile[count_key] = profile[count_key] + 1
		local now = os.clock()
		if now >= profile.report_at then
			local reads, draws = math.max(profile.read_count, 1), math.max(profile.draw_count, 1)
			print(string.format("[Build Helper Perf] read avg %.2f max %.2f ms (%d), draw avg %.2f max %.2f ms (%d)",
				profile.read_total / reads * 1000, profile.read_peak * 1000, profile.read_count,
				profile.draw_total / draws * 1000, profile.draw_peak * 1000, profile.draw_count))
			profile.report_at = now + 5
			profile.read_total, profile.read_peak, profile.read_count = 0, 0, 0
			profile.draw_total, profile.draw_peak, profile.draw_count = 0, 0, 0
		end
	end

	shop.profile_start, shop.profile_finish = profile_start, profile_finish
end

-- Live Panorama visibility guards so closed shop/souvenir overlays vanish immediately without lingering
function B.shop_panel_visible()
	local root = find("CustomUIRoot")
	if not root then return false end
	local ok_sh, shop_is_open = pcall(B._pclass, root, "ShopIsOpen")
	if not (ok_sh and shop_is_open) then return false end
	local frame = find("ShopFrame", true)
	if frame then
		local ok_v, fv = pcall(B._pvis, frame)
		if ok_v and not fv then return false end
	end
	return true
end

function B.npc_panel_visible(panel)
	panel = panel or find("EventNPCDialog")
	if type(panel) ~= "userdata" and type(panel) ~= "table" then return false end
	local ok_val, val = pcall(B._pvalid, panel)
	if not (ok_val and val) then return false end
	local ok_v, vis = pcall(B._pvis, panel)
	local ok_a, act = pcall(B._pclass, panel, "EventDialogActive")
	if not (ok_v and vis and ok_a and act) then return false end
	local pr = bounds(panel)
	if pr and (pr.w <= 4 or pr.h <= 4) then return false end
	return true
end

-- after a reload mid-visit the NPC event is gone; ShopIsOpen on the UI root, or EventDialogActive
-- plus the NPC's unit name as classes, still mark an open dialog
local function recover_dialog()
	local t_now = os.clock()
	local shop_vis = B.shop_panel_visible()
	-- Drop stale shop dialog promptly once Panorama confirms the shop is no longer open
	if dialog and dialog.npc == SHOPKEEPER then
		if not shop_vis and t_now - (dialog.opened or 0) > 0.35 then
			dialog = nil
			shop.offers, shop.specials, shop.picked = {}, {scrolls = {}, offers = {}}, {}
		end
		return
	end
	-- Also drop stale Event NPC / souvenir dialog immediately once EventDialogActive clears!
	local panel = find("EventNPCDialog")
	local npc_vis = B.npc_panel_visible(panel)
	if dialog then
		if not npc_vis and t_now - (dialog.opened or 0) > 0.35 then
			dialog = nil
			Config.WriteString("dc_shared", "npc_pick", "")
		end
		return
	end
	if shop_vis then
		-- Avoid re-triggering a second auto_buy pass during the closing animation after finish_shopping()
		if B.shop_done_at and t_now - B.shop_done_at < 3.8 then return end
		local sh = __require("assets.dc_shared")
		dialog = {npc = SHOPKEEPER, entindex = sh and sh.shop_entindex or nil, opened = t_now}
		return
	end
	if not npc_vis then return end
	local ok_c, classes = pcall(panel.GetClassList, panel)
	for _, class in ipairs(ok_c and classes or {}) do
		if class:find("^npc_dota_dark_carnival_") then dialog = {npc = class, opened = t_now} end
	end
end

local function shop_open()
	recover_dialog()
	return dialog ~= nil and dialog.npc == SHOPKEEPER and B.shop_panel_visible()
end

-- option: cost, worth(state) in gold, apply(state) after buying
local function card_option(offer, prof, v, init_state)
	local consumed, parts_sum, unowned_all_priced = {}, 0, true
	local rem_inv = {}
	if init_state and init_state.counts then
		for k, cnt in pairs(init_state.counts) do if cnt > 0 then rem_inv[k] = cnt end end
	end
	for _, part in ipairs(offer.parts) do
		if part.owned then
			if part.item then
				consumed[#consumed + 1] = part.item
				for ok, ocnt in pairs(rem_inv) do
					if ocnt > 0 and B.same_item(ok, part.item) then rem_inv[ok] = ocnt - 1; break end
				end
			end
		else
			-- Also detect owned components in backpack or with socketed affixes even if Panorama omitted OwnedItem class
			local inv_match = nil
			if part.item and not part.recipe then
				for ok, ocnt in pairs(rem_inv) do
					if ocnt > 0 and B.same_item(ok, part.item) then inv_match = ok; break end
				end
			end
			if inv_match then
				rem_inv[inv_match] = rem_inv[inv_match] - 1
				consumed[#consumed + 1] = part.item
				-- flag the row as owned so the buyer never re-buys a part we already carry (bug #14).
				part.owned = true
			end
			if part.price and part.price > 0 then
				parts_sum = parts_sum + part.price
			else
				unowned_all_priced = false
			end
		end
	end
	-- the card's TOTAL is what the shop charges; guard against under-read TOTAL vs sum of missing rows
	local cost = parts_sum
	if offer.price and offer.price > 0 then
		cost = offer.price
		if unowned_all_priced and parts_sum > cost then cost = parts_sum end
	end
	offer.parts_sum = unowned_all_priced and parts_sum or cost

	local aug_pos, aug_neg, has_great_aug, best_fit = 0, 0, false, nil
	local fit_rank = {curse = 4, great = 3, good = 2, weak = 1, bad = 0}
	for _, aug in ipairs(offer.augments) do
		local aw, _, is_great = augment_worth(aug, offer.item, prof, v, init_state)
		aug.worth = aw
		if aw >= 0 then
			aug_pos = aug_pos + aw
			if is_great or aug.fit == "great" then has_great_aug = true end
		else
			aug_neg = aug_neg + aw
		end
		if aug.fit and (not best_fit or (fit_rank[aug.fit] or 0) > (fit_rank[best_fit] or 0)) then
			best_fit = aug.fit
		end
	end
	offer.cost, offer.aug_total, offer.aug_fit = cost, aug_pos + aug_neg, best_fit
	offer.worth = function(state)
		local gain, _, replaced, _, _, _, mult, tag, is_core, used_n = slot_change(offer.item, consumed, state, prof, v, cost, offer.pinned)
		local pair_p_co, pair_auto_co = B.pair_upgrade_info(offer.item, state and state.counts, v)
		offer.tag, offer.mult, offer.is_core = tag, mult, is_core
		offer.pair_target = pair_p_co
		offer.is_upgrade = (used_n or 0) > 0 or pair_auto_co == true
		offer.is_boots_upgrade = offer.is_upgrade and ((ITEM_DATA[offer.item] and ITEM_DATA[offer.item].boots == true) or (pair_p_co ~= nil and ITEM_DATA[pair_p_co] and ITEM_DATA[pair_p_co].boots == true) or false)
		local min_m = offer.is_upgrade and 0.68 or (has_great_aug and 0.74 or 0.78)
		if mult < min_m then return gain + aug_neg * 1.65, replaced end
		-- Strongly reject cursed (Eldritch / Stage 3 negative) items unless the host is an essential core item
		if aug_neg < 0 and not is_core and mult < 1.15 then
			return gain + aug_pos * 0.45 + aug_neg * 1.95 - 450, replaced
		end
		-- Honor our own pinned / started-craft commitment (especially when filling the 6th slot at 5/6)
		-- so slot_tax never rejects a card we deliberately pinned and triggers endless rerolls!
		local commit_bonus = 0
		if gain > -5000 and (mult or 0) >= 0.82 then
			local _, owned_real_c = B.card_part_counts(offer)
			local is_started = (owned_real_c or 0) > 0 or (B.crafted_items and B.crafted_items[offer.item] == true)
			if is_started then commit_bonus = commit_bonus + 420 end
			if offer.pinned then
				commit_bonus = commit_bonus + 360
				if state and (state.free or 0) == 1 then commit_bonus = commit_bonus + 280 end
			end
		end
		-- Scale positive item-attached augments by how well the host item fits our build:
		-- full value (1.0-1.20x) on core/guided items, strong (0.82x) on solid items, blocked on junk (<0.74).
		local aug_scale
		if mult >= 1.05 then
			aug_scale = has_great_aug and 1.20 or 1.02
		elseif mult >= 0.85 then
			aug_scale = has_great_aug and 0.88 or 0.78
		elseif has_great_aug or offer.is_upgrade then
			aug_scale = 0.55
		else
			aug_scale = 0.15
		end
		return gain + commit_bonus + aug_pos * aug_scale + aug_neg * 1.45, replaced
	end
	offer.apply = function(state) apply_purchase(offer.item, consumed, state, prof, v, cost) end
	return offer
end

local function scroll_option(entry, prof, v, init_state)
	entry.cost = entry.price
	local is_curse = entry.aug and (entry.aug.rarity or 1) < 0
	local w, _, top_scroll = augment_worth(entry.aug, nil, prof, v, init_state)
	if is_curse then w = math.min(w or -1500, -1500); top_scroll = false end
	entry.aug.worth = w
	entry.top_scroll = top_scroll
	entry.is_curse = is_curse
	entry.tag = is_curse and "curse_scroll" or (top_scroll and "top_scroll" or "scroll")
	entry.worth = function(state)
		if is_curse then return -9999 end
		if state and #state.equipped == 0 then return 0 end
		local emp = state and (state.empty_sockets or 0) or 0
		local phase = B.build_phase(state, v)
		local rem_gold = (state and state.money) or 0
		local final_s = B.is_final_shop()
		-- Phase 3 ("affixes"): all 6 items are built AND nothing left to upgrade -> aggressively buy affixes/scrolls!
		if phase == "affixes" then
			local mult_s = emp >= 6 and 1.72 or (emp >= 2 and 1.58 or 1.42)
			return w * mult_s
		end
		-- Pre-Cogliacci final shop: if we're STILL in "upgrade" phase with enough gold & rerolls left,
		-- hunt item upgrades first instead of blowing 3000g on average scrolls before rerolling!
		-- Once gold is below 2600g or after 4+ rerolls (or in "affixes" phase), dump leftover gold into scrolls.
		local rerolls_done = B.shop_rerolls_done or 0
		if final_s and emp > 0 then
			if phase == "upgrade" and rem_gold >= 2600 and rerolls_done < 4 then
				if rem_gold >= 8500 then return w * (top_scroll and 1.24 or 0.92) end
				return w * (top_scroll and 0.88 or 0.48)
			end
			return w * (top_scroll and 1.48 or 1.26)
		end
		-- Phase 2 ("upgrade"): 6 items held with upgrades still pending -> save gold for item upgrades first!
		-- Only buy scrolls alongside upgrades when sitting on a huge gold surplus (>= 6000g) or it's an ultra-top scroll at >= 4200g.
		if phase == "upgrade" then
			if rem_gold >= 10000 then return w * 1.20 end
			if rem_gold >= 6000 then return w * (top_scroll and 1.08 or 0.86) end
			if top_scroll and rem_gold >= 4200 then return w * 0.88 end
			return w * 0.46
		end
		-- Phase 1 ("build", < 6 items): prioritize filling ALL 6 real slots BEFORE scrolls —
		-- user report: at 4/6 items the hero bought only augments and stopped itemizing. Throttle
		-- scrolls hard while any build slot is still empty (top scrolls survive, junk doesn't).
		local cap_n1 = B.owned_cap_count(state)
		if cap_n1 < B.max_items_cap() then
			local missing = B.max_items_cap() - cap_n1
			if missing >= 2 then return w * (top_scroll and 0.58 or 0.38) end
			return w * (top_scroll and 0.72 or 0.52)
		end
		return w * (top_scroll and 0.85 or 0.62)
	end
	-- augments only work in equipped items; pick the highest keep-score item
	entry.apply = function(state)
		if state and (state.empty_sockets or 0) > 0 then
			state.empty_sockets = state.empty_sockets - 1
		end
		local best, best_k
		for _, e in ipairs(state.equipped) do
			local k = B.keep_score(e.name, prof, v, entry.aug)
			if not best or k > best_k then best, best_k = e, k end
		end
		entry.host = best and best.name
	end
	return entry
end

local function lto_option(entry, prof, v, is_bot)
	entry.cost = entry.price
	local item = entry.item
	if item == "item_aghanims_shard" then
		local worth, note, ability = shard_worth()
		if B.plan_index(item) then worth = math.max(worth, 1750) end
		entry.note, entry.shard_ability, entry.tag = note, ability, "shard"
		entry.worth = function() return worth end
		entry.apply = function() end
	elseif item:find("^item_dark_carnival_relic_") then
		local relic = item:gsub("^item_dark_carnival_relic_", "")
		local tier = SOUVENIR_TIER[relic] or "C"
		local val = TIER_GOLD[tier] or 900
		if v and v.souvenirs and v.souvenirs[relic] and (v.souvenirs[relic].n or 0) >= 8 and v.souvenirs[relic].wr then
			local sv = v.souvenirs[relic]
			local delta = (sv.wr - (v.data.wr or 0.5)) * (sv.n / (sv.n + 25))
			val = val * B.clamp(1 + delta * 3.0, 0.55, 1.55)
		end
		entry.note, entry.tag = string.format(S.why_tier, tier), "relic_" .. tier
		entry.worth = function() return val end
		entry.apply = function() end
	elseif TOOL_GOLD[item] then
		-- Self-Play cannot apply socket tools automatically, so don't waste gold on them
		entry.tag = "tool"
		entry.worth = function() return is_bot and 0 or TOOL_GOLD[item] end
		entry.apply = function() end
	else
		local aug_pos, aug_neg, has_great_aug = 0, 0, false
		for _, aug in ipairs(entry.augments or {}) do
			local aw, _, is_great = augment_worth(aug, item, prof, v, nil)
			aug.worth = aw
			if aw >= 0 then
				aug_pos = aug_pos + aw
				if is_great or aug.fit == "great" then has_great_aug = true end
			else
				aug_neg = aug_neg + aw
			end
		end
		entry.worth = function(state)
			local gain, _, replaced, _, _, _, mult, tag, is_core = slot_change(item, {}, state, prof, v, entry.price)
			entry.tag, entry.mult, entry.is_core = "lto:" .. (tag or ""), mult, is_core
			if mult < 0.76 then return gain + aug_neg * 1.65, replaced end
			if aug_neg < 0 and not is_core and mult < 1.15 then
				return gain + aug_pos * 0.45 + aug_neg * 1.95 - 450, replaced
			end
			local aug_scale = mult >= 1.05 and (has_great_aug and 1.18 or 1.00) or (mult >= 0.85 and 0.74 or 0.35)
			return gain + aug_pos * aug_scale + aug_neg * 1.45, replaced
		end
		entry.apply = function(state) apply_purchase(item, {}, state, prof, v, entry.price) end
	end
	return entry
end

local function life_option(life)
	life.cost = life.price
	life.note = string.format(S.why_life, life.filled, life.total)
	life.tag = string.format("life %d/%d", life.filled or 0, life.total or 0)
	life.worth = function()
		local left = B.lives_left() or life.filled
		if ui.max_lives:Get() then
			-- first when needed (last life, final shop), else items come first
			return B.life_needed(life) and math.max(50000, (life.price or 0) * 10) or 0
		end
		if left <= 1 then return 4000 end
		return left == 2 and 1150 or 550
	end
	life.apply = function() end
	return life
end

-- Option builder for "CRAFTABLE FROM INVENTORY:" recipe buttons beneath the 3 shop cards
-- (e.g. Arcane Boots + Mekansm -> Guardian Greaves 1075g, Eul's + Mystic Staff -> Wind Waker 1400g).
-- Combining owned items frees 1-2 inventory/backpack slots immediately -> top priority!
function B.craft_option(entry, prof, v, init_state)
	entry.cost = entry.price
	entry.is_craft = true
	entry.is_upgrade = true
	local item = entry.item
	local consumed = entry.consumed or {}
	if entry.unknown_craft then
		entry.tag = "craft_recipe"
		entry.mult = 1.15
		entry.is_core = true
		entry.worth = function(state)
			local cap_n = B.owned_cap_count(state)
			local bonus = cap_n >= 6 and 2200 or 1400
			return (entry.price or 0) * 1.45 + bonus
		end
		entry.apply = function(state)
			if state and (state.cap_items or 0) > 1 then
				state.cap_items = state.cap_items - 1
			end
			if state and (state.bp_free or 0) < 3 then
				state.bp_free = state.bp_free + 1
			end
		end
		return entry
	end
	local is_banned = B.NEVER_BUY[item] == true or B.EARLY_JUNK[item] == true
	entry.worth = function(state)
		if is_banned then return -9999 end
		local gain, _, replaced, _, _, _, mult, tag, is_core, used_n = slot_change(item, consumed, state, prof, v, entry.price)
		entry.tag = "craft:" .. (tag or "upg")
		entry.mult = mult or 1.0
		local un = math.max(used_n or 0, #consumed)
		local cap_n = B.owned_cap_count(state)
		-- Huge bonus: we already own ALL components, buying just the recipe finishes a T3-T5 item AND frees slots!
		local slot_relief = (un >= 2 and (cap_n >= 6 and 2400 or 1650) or (cap_n >= 6 and 1100 or 750))
		entry.is_core = is_core or ((mult or 0) >= 0.80) or (un >= 2 and (mult or 0) >= 0.68)
		local floor_val = ((mult or 0) >= 0.72) and ((entry.price or 0) * 1.38 + slot_relief) or (gain + slot_relief)
		return math.max(gain + slot_relief, floor_val), replaced
	end
	entry.apply = function(state) apply_purchase(item, consumed, state, prof, v, entry.price) end
	return entry
end

-- Realistic gold valuation: save early for real items, relax when gold piles up on a full 6/6 inventory
-- so late-game slot upgrades actually happen instead of hoarding 9k+
local function plan_shop(options, money, state)
	local final_s = B.is_final_shop()
	local late_s = final_s or B.is_late_shop()
	local function eff_lambda(rem, st)
		if final_s then
			-- Final backstage shop before Cogliacci: gold left unspent is wasted!
			return rem >= 2200 and 0.44 or 0.56
		end
		local ph = B.build_phase(st, shop.view)
		if ph == "affixes" then
			-- All 6 items are fully upgraded: lower threshold so gold gets converted into affixes/scrolls & lives
			if rem >= 3000 then return 0.52 end
			return (st.empty_sockets or 0) > 0 and 0.68 or 0.78
		end
		if (st.free or 0) == 0 then
			if rem <= 3000 then return late_s and 0.78 or 0.88 end
			return math.max(0.46, 0.88 - (rem - 3000) / 10000)
		end
		if (st.free or 0) == 1 and rem >= 2600 then
			-- Filling the 6th slot (5/6): relax smoothly as gold grows so we buy the 6th item instead of hoarding/rerolling
			local base_l = late_s and 0.78 or 0.86
			return math.max(0.56, base_l - (rem - 2600) / 12500)
		end
		if (st.real_items or 0) <= 1 and rem >= 1500 then
			return 0.86
		elseif rem >= 3600 then
			return math.max(late_s and 0.60 or 0.68, 0.92 - (rem - 3600) / 14500)
		end
		return late_s and 0.84 or 0.92
	end

	state.money = money
	for _, o in ipairs(options) do
		o.order, o.gain, o.replaced = nil, o.worth(state)
	end
	local lambda = eff_lambda(money, state)

	-- Priority #1 save_target: any ready "CRAFTABLE FROM INVENTORY" recipe we can't quite afford yet!
	-- In the final shop before Cogliacci (round >= 13), never hold back gold for a future shop that won't happen.
	local save_target, save_net
	if not final_s then
		local best_craft_save, best_craft_cost
		for _, o in ipairs(options) do
			if o.kind == "craft" and o.cost and o.cost > money and (o.gain or 0) > lambda * o.cost then
				-- Prefer cheapest ready recipe first so we free a backpack slot fastest!
				if not best_craft_save or o.cost < best_craft_cost then
					best_craft_save, best_craft_cost = o, o.cost
				end
			end
		end
		if best_craft_save then
			save_target, save_net = best_craft_save, 1e9
		end
	end

	-- Otherwise, if a core/upgrade card in this shop is unaffordable, save/pin/partial-craft it instead of blowing gold on junk!
	-- At the fixed 6-item cap, NEVER set save_target to a brand-new 7th separate item (it would block buying affixes & rerolls!).
	-- Final lap exception: a PINNED (locked) core/upgrade card still sets the save target - the lock was put there
	-- on purpose (wanted for the final boss), so its gold reserve must not be eaten by affix scrolls either.
	if not save_target then
		local cur_cap_sv = B.owned_cap_count(state)
		local cap_sv = B.max_items_cap()
		for _, o in ipairs(options) do
			local high_prio = o.is_core or (o.is_upgrade and (o.mult or 0) >= 0.95) or ((o.mult or 0) >= 1.15 and o.parts)
			if final_s then high_prio = (o.pinned == true) end  -- in the final lap ONLY a locked card may hold the reserve
			local allowed_sv = ((cur_cap_sv < cap_sv) or o.is_upgrade or (not B.is_cap_item(o.item))) or (final_s and o.pinned)
			if allowed_sv and high_prio and o.kind ~= "craft" and o.item and o.cost and o.cost > money and o.gain and o.gain > lambda * o.cost and o.aug_fit ~= "curse" then
				local min_frac = o.parts and 0.30 or 0.58
				if money >= o.cost * min_frac or (o.cost - money) <= 2000 or o.pinned then
					local sn = (o.gain - lambda * o.cost) + (o.pinned and 300 or 0) + (o.is_core and 430 or 0) + (o.is_upgrade and 350 or 0)
					if not save_target or sn > save_net then save_target, save_net = o, sn end
				end
			end
		end
	end
	shop.save_target = save_target

	local picked = {}
	for _ = 1, 10 do
		state.money = money
		local lam = eff_lambda(money, state)
		local best, best_net
		for _, o in ipairs(options) do
			if not o.order and o.cost and (o.cost > 0 or (o.kind == "craft" and o.cost == 0)) and o.cost <= money then
				local blocked_by_save = false
				if save_target and o.kind ~= "life" and o.kind ~= "craft" then
					if save_target.kind == "craft" then
						-- Protect gold for pending inventory recipe combine (only allow cheap critical scrolls/shard if rich)
						local keep_need = save_target.cost * 0.85
						if (money - o.cost) < keep_need and not (o.item == "item_aghanims_shard" and money >= o.cost + save_target.cost * 0.5) then
							blocked_by_save = true
						end
					elseif not o.is_core
						and not o.is_boots_upgrade
						and not (o.is_upgrade and (o.mult or 0) >= 0.96)
						and not (o.item and B.is_part_of(o.item, save_target.item)) then
						if (money - o.cost) < save_target.cost * 0.62 then
							blocked_by_save = true
						end
					end
				end
				if not blocked_by_save then
					local gain, replaced = o.worth(state)
					-- Guard low late-game lambda: slot replacements still require strong items
					local quality_ok = (not replaced) or o.kind == "craft" or o.is_core or (o.mult or 0) >= 0.92
					local net = quality_ok and (gain - lam * o.cost) or -9999
					if net > 0 and (not best or net > best_net) then best, best_net = o, net end
					o.net, o.replaced_now = net, replaced
				end
			end
		end
		if not best then break end
		best.order, best.replaced_then = #picked + 1, best.replaced_now
		picked[#picked + 1] = best
		money = money - best.cost
		state.money = money
		best.apply(state)
	end
	return picked, money, lambda
end

local function read_shop()
	local container = find("BasicItemsContainer", true)
	if not container then return end
	local v = B.stats_view()
	local prof = hero_profile(v)
	shop.prof, shop.view = prof, v
	shop.money = gold()
	local state = inventory_state(prof, v)
	shop.state = state
	shop.counts = {}
	for name, n in pairs(state.counts) do shop.counts[name] = n end

	local autoplay = PAGES.find(PAGES.autoplay, "Self-Play", "Enable")
	local is_bot = autoplay ~= nil and autoplay:Get()

	local options = {}
	local offers = {}
	for i = 0, container:GetChildCount() - 1 do
		local card = container:GetChild(i)
		if card and card:IsVisible() then
			local offer = read_offer(card)
			offer.slot = i
			-- Sync with direct dark_carnival_lock_item toggle memory (never double-toggle a pinned card!)
			B.locked_slots = B.locked_slots or {}
			local tracked = B.locked_slots[i]
			if offer.item then
				if offer.pinned then
					B.locked_slots[i] = offer.item
				elseif tracked == offer.item then
					offer.pinned = true
				elseif tracked ~= nil and tracked ~= offer.item then
					B.locked_slots[i] = nil
				end
				offers[#offers + 1] = card_option(offer, prof, v, state)
				options[#options + 1] = offer
			elseif tracked ~= nil then
				B.locked_slots[i] = nil
			end
		end
	end
	local specials = read_specials(state.counts)
	for _, entry in ipairs(specials.crafts or {}) do options[#options + 1] = B.craft_option(entry, prof, v, state) end
	for _, entry in ipairs(specials.scrolls) do options[#options + 1] = scroll_option(entry, prof, v, state) end
	for _, entry in ipairs(specials.offers) do options[#options + 1] = lto_option(entry, prof, v, is_bot) end
	if specials.life and is_bot then options[#options + 1] = life_option(specials.life) end

	local picked, left, lam = plan_shop(options, shop.money, state)
	shop.offers, shop.specials, shop.picked, shop.left, shop.lambda = offers, specials, picked, left, lam
end
--#endregion

