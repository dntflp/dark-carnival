
local DC_VERSION = "0.1.0-beta.12"
-- how the version reads on screen, as the updater menu shows it: "0.1.0-beta.2" -> "0.1 beta 2"
local DC_VERSION_LABEL = DC_VERSION:gsub("^(%d+%.%d+)%.0([%-]?)", "%1%2")
	:gsub("%-(%a+)%.?(%d*)$", function(pre, n) return " " .. pre:lower() .. (n ~= "" and (" " .. n) or "") end)

local __loaders, __loaded = {}, {}
local function __require(name)
	local m = __loaded[name]
	if m == nil then
		local loader = __loaders[name]
		if not loader then return require(name) end
		m = loader()
		__loaded[name] = m
	end
	return m
end

-- Locals up here are visible to every asset and module below: they are all functions nested in
-- this one chunk. Use that for anything shared instead of globals in Umbrella's environment.

-- Per-callback snapshot of the entity lists. NPCs.GetAll / Entities.GetAll walk every entity in
-- the game, and one self-play tick used to call them dozens of times. The suite bumps `gen` before
-- each callback dispatch, so a snapshot never outlives the callback it was taken in.
-- The returned tables are shared: iterate them, never modify them.
local __world = {gen = 0, npcs_gen = -1, ents_gen = -1}
function __world.npcs()
	if __world.npcs_gen ~= __world.gen then
		__world.npcs_list, __world.npcs_gen = NPCs.GetAll() or {}, __world.gen
	end
	return __world.npcs_list
end
function __world.entities()
	if __world.ents_gen ~= __world.gen then
		__world.ents_list, __world.ents_gen = Entities.GetAll() or {}, __world.gen
	end
	return __world.ents_list
end

-- Combat Style reader, shared by dc_fight and self-play: the self-play menu swaps in the real
-- reader once its 'Combat Style' widget exists.
local DC_COMBAT = {careful = function() return false end}

-- Any hero-side modifier that means "the mode is channeling" — Dota's native IsChannellingAbility
-- misses Dark Carnival's pseudo-channels (outpost capture / chest / box), which is exactly the case
-- where re-issuing orders breaks the capture. Loose substring match on purpose.
local __pchan = {sig = nil, since = 0}

local function __reset_pchan()
	__pchan.sig, __pchan.since = nil, 0
end

local function __hero_channel_like(hero)
	if not hero then return false end
	-- Native channels are always trustworthy.
	if NPC.IsChannellingAbility(hero) then __pchan.sig, __pchan.since = nil, 0; return true end
	-- Strict pseudo-channel match for Dark Carnival channels (outpost / chest / box) —
	-- explicitly EXCLUDE post-capture buffs/cooldowns/auras (which used to freeze hero AFK for 5-10s after capture!).
	local PSEUDO_CAP = 6.5
	local names = {}
	for _, m in ipairs(NPC.GetModifiers(hero) or {}) do
		local mn = (Modifier.GetName(m) or ""):lower()
		local is_post_or_buff = mn:find("complete", 1, true) or mn:find("captured", 1, true)
			or mn:find("buff", 1, true) or mn:find("bonus", 1, true) or mn:find("cooldown", 1, true)
			or mn:find("reward", 1, true) or mn:find("aura", 1, true) or mn:find("done", 1, true)
			or mn:find("finished", 1, true) or mn:find("speed", 1, true) or mn:find("damage", 1, true)
			or mn:find("armor", 1, true) or mn:find("regen", 1, true) or mn:find("heal", 1, true)
			or mn:find("affix", 1, true) or mn:find("watcher", 1, true) or mn:find("souvenir", 1, true)
		if not is_post_or_buff then
			local dur = Modifier.GetDuration(m) or 0
			-- Real channel modifiers have short bounded duration (0..10.5s), never permanent (-1) or long 15..60s buffs!
			if dur >= 0 and dur <= 10.5 then
				if mn:find("channel_outpost", 1, true) or mn:find("channeling", 1, true)
					or mn:find("channelling", 1, true) or mn:find("capturing", 1, true)
					or mn:find("open_chest", 1, true) or mn:find("channel_chest", 1, true)
					or mn:find("teleport_then_delete", 1, true) then
					names[#names + 1] = mn
				end
			end
		end
	end
	if #names == 0 then __pchan.sig, __pchan.since = nil, 0; return false end
	table.sort(names)
	local sig = table.concat(names, "|")
	local t = os.clock()
	if __pchan.sig ~= sig then __pchan.sig, __pchan.since = sig, t; return true end
	return (t - (__pchan.since or t)) <= PSEUDO_CAP
end
