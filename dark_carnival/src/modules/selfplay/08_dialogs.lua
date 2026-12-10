--#region Dialogs
-- dc_build writes "entindex:option" for the dialog it is showing advice on
local function published_pick(entindex)
	local text = Config.ReadString("dc_shared", "npc_pick", "")
	local idx, option = text:match("^(%-?%d+):(%-?%d+)$")
	if tonumber(idx) == entindex then return tonumber(option) end
	return nil
end

-- True while a dialog holds us.
local function handle_dialog(hero)
	local d = run.dialog
	if not d then return false end
	local t = now()
	if d.npc == SHOPKEEPER then
		set_task("shop")
		-- If the shop HUD already closed (e.g. missed interact_event_npc_response or manual Esc), release immediately
		local ui_root = hud_panel("CustomUIRoot")
		local ok_so, shop_vis = false, true
		if ui_root then ok_so, shop_vis = pcall(ui_root.HasClass, ui_root, "ShopIsOpen") end
		if ok_so and not shop_vis and t - d.opened > 2.2 then
			shared.shop_entindex = nil
			run.dialog = nil
			run.shop_closed = t
			return false
		end
		-- buying is the Build Helper's job: close once it says it is done (accept "-1" fallback from recover_dialog).
		-- Allow up to 54s while Build Helper is actively buying/rerolling/socketing (late-game 10k+ pre-boss shopping!).
		local sd = Config.ReadString("dc_shared", "shop_done", "")
		local done = sd ~= "" and (sd == tostring(d.entindex) or sd == "-1")
		local shop_busy = shared.shop_active_at and (os.clock() - shared.shop_active_at < 9.0)
		local shop_limit = shop_busy and 54 or 26
		if (done and t - d.opened > 1.2) or t - d.opened > shop_limit then
			net.pick_option(0, d.entindex)
			run.shop_finishes = run.shop_finishes or {}
			run.shop_finishes[d.entindex] = (run.shop_finishes[d.entindex] or 0) + 1
			Config.WriteString("dc_shared", "shop_done", "")
			shared.shop_entindex = nil
			run.dialog = nil
			run.shop_closed = t
			-- Close lingering shop overlay via gentle step ONLY when our shop panel is actually still open
			-- and we are NOT already standing on a ready pressure plate (never step off a plate on a teammate's shop event!)
			if ok_so and shop_vis and not NPC.HasModifier(hero, PLATE) and not (run.objectives and run.objectives.StandOnPressurePlate == true) then
				local hpos = Entity.GetAbsOrigin(hero)
				move_to(hpos + Vector(140, 0, 0), false)
			end
		end
		return true
	end
	set_task("talk", d.npc:gsub("^" .. NPC_PREFIX, ""))
	if d.picked then
		if t - d.picked > 0.72 then
			run.dialog = nil
			run.last_dialog_end = t
		end
		return true
	end
	local safe_only = d.npc:find("scrappy", 1, true) ~= nil or d.npc:find("life_broker", 1, true) ~= nil
	local is_tuner = d.npc:find("augment_tuner", 1, true) ~= nil
	local pick = published_pick(d.entindex)
	-- Special signal -1 from Build Helper: option 0 looked destructive (e.g. Scrappy item card) and
	-- no safe Leave button was found — step away without picking so we never destroy gear/lives.
	if pick == -1 and t - d.opened > 0.55 then
		log("pick safe walk-away", d.npc)
		run.talked[d.entindex] = "walked"
		run.last_dialog_end = t
		local pos = Entity.GetAbsOrigin(hero)
		move_to(pos + Vector(260, 0, 0), false)
		run.dialog = nil
		return true
	end
	-- For Scrappy / Life Broker, dismiss swiftly if Build Helper didn't publish within ~1.0s (option 0 is Leave/Exit).
	if not pick and safe_only and t - d.opened > (d.visit > 1 and 0.85 or 1.15) then
		pick = 0
	end
	-- No recognized title in Build Helper (e.g. localized RU augment_tuner card): do NOT stall 3s + walk away + revisit!
	-- Build Helper scans every 0.25s, so by 1.10s take option 0 right away when a quest/revisit or tuner dialog is open.
	local need_talk = wants("TalkToEventNPC") or wants("ClaimDoorPrize")
	if not pick and not safe_only and (need_talk or is_tuner or d.visit > 1) and t - d.opened > 1.10 then
		pick = 0
	end
	-- Free-choice funhouse NPCs (Zappy/Tonko/Bashy/Splashy/Tubby/OgreMagi/Ditto/Doozy/ScrollDealer/Crumpy/
	-- Egg Keeper): when Build Helper publishes no pick, take option 0 anyway — every option is a free gain,
	-- walking away grants nothing. Rubick spends gold, Scrappy/LifeBroker are destructive (handled above).
	if not pick and not safe_only then
		local ln = d.npc:lower()
		local free = ln:find("zappy", 1, true) or ln:find("tonko", 1, true) or ln:find("bashy", 1, true)
			or ln:find("splashy", 1, true) or ln:find("tubby", 1, true) or ln:find("ogre_magi", 1, true)
			or ln:find("ditto", 1, true) or ln:find("doozy", 1, true) or ln:find("scroll_dealer", 1, true)
			or ln:find("crumpy", 1, true) or ln:find("souvenir_dealer", 1, true) or ln:find("egg_keeper", 1, true)
		if free and t - d.opened > (d.visit > 1 and 1.0 or 1.35) then
			pick = 0
		end
	end
	if pick and pick >= 0 and t - d.opened > 0.45 then
		log("pick", pick, d.npc)
		RUNLOG.event("npc_pick", {npc = d.npc, pick = pick})
		net.pick_option(pick, d.entindex)
		d.picked = t
		run.talked[d.entindex] = ((safe_only or is_tuner) and pick == 0) and "dismiss" or true
		run.last_dialog_end = t
	elseif t - d.opened > 1.45 then
		if not need_talk then
			run.talked[d.entindex] = "walked"
		end
		run.last_dialog_end = t
		-- nothing worth taking: walk away, which dismisses the dialog
		local pos = Entity.GetAbsOrigin(hero)
		move_to(pos + Vector(250, 0, 0), false)
		run.dialog = nil
	end
	return true
end
--#endregion

