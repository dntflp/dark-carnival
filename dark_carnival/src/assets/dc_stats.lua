-- Act 2 pick and win rates per hero, item, augment, souvenir and NPC option, per difficulty.
-- the last download is cached next to the scripts, so it works offline
local JSON = __require("assets.JSON")

-- Our copy first (the `stats` branch, refreshed hourly by .github/workflows/sync-stats.yml), the
-- original dc-build-brain data as the fallback. Both have the same layout: version.txt, game/...
local SOURCES = {
	{repo = "dntflp/dark-carnival", branch = "stats"},
	{repo = "madonchik123/dc-build-brain", branch = "dc-brain-data"},
}
local MIRRORS, ROOT_MIRRORS = {}, {}
for _, src in ipairs(SOURCES) do
	for _, tpl in ipairs({"https://raw.githubusercontent.com/%s/%s/", "https://fastly.jsdelivr.net/gh/%s@%s/",
		"https://cdn.jsdelivr.net/gh/%s@%s/"}) do
		local base = string.format(tpl, src.repo, src.branch)
		MIRRORS[#MIRRORS + 1] = base .. "game/%s"
		ROOT_MIRRORS[#ROOT_MIRRORS + 1] = base .. "%s"
	end
end
-- below this many games at the player's difficulty, the all-difficulty numbers are shown instead
local MIN_GAMES = 12
local DIFFICULTY = {"Clown", "Joker", "Jester", "Harlequin", "Puppet King", "Insanity"}
local DIFFICULTY_RU = {"Клоун", "Джокер", "Шут", "Арлекин", "Король марионеток", "Безумие"}

local M = {
	index = nil, ---@type table?
	heroes = {}, ---@type table<string, table|false>
	files = {}, ---@type table<string, table> per file: busy, ok_at, failed_at (os.clock)
	views = {}, ---@type table<string, table>
	difficulty = nil, ---@type string?
	-- spell icon names on the local hero's ability bar (no _dc), filled by the Build Stats module
	bar = {}, ---@type table<string, boolean>
	status = "idle",
	-- a shop card's numbers show once this many players bought it, or were offered it
	MIN_BUYS = 5,
	MIN_OFFERS = 10,
}

-- io.open can't make folders, so the cache goes into one Umbrella always ships; an Umbrella
-- update may clear it, which only costs a download
local CACHE_DIR = Engine.GetCheatDirectory():gsub("[\\/]$", "") .. "\\assets\\data\\"

local function cache_path(file)
	return CACHE_DIR .. "dc_stats_" .. file:gsub("[/\\]", "_")
end

local function read_file(path)
	local f = io.open(path, "rb")
	if not f then return nil end
	local text = f:read("a")
	f:close()
	return text
end

local function write_file(path, text)
	local f = io.open(path, "wb")
	if not f then return end
	f:write(text)
	f:close()
end

-- a download can stop halfway, and then JSON.decode throws
local function decode(text)
	if not text or text == "" then return nil end
	local ok, data = pcall(JSON.decode, JSON, text)
	return ok and type(data) == "table" and data or nil
end

---@param file string path under game/
---@param done fun(data: table?)
local function fetch(file, done)
	local i = 0
	local function try()
		i = i + 1
		if i > #MIRRORS then return done(nil) end
		local sent = HTTP.Request("GET", string.format(MIRRORS[i], file), {timeout = 15}, function(res)
			local body = tonumber(res and res.code) == 200 and res.response or nil
			local data = decode(body)
			if not data then return try() end
			write_file(cache_path(file), body)
			done(data)
		end, "dc_stats")
		if sent == false then try() end
	end
	try()
end

local REFRESH = 6 * 3600 -- rebuilt twice daily; version.txt catches updates within 30 min
local VERSION_POLL = 1800 -- lightweight 21-byte version.txt check every 30 min
local RETRY = 60 -- after every mirror failed
local GIVE_UP = 60 -- a request that never answers, e.g. over a map change, counts as failed

local ver_state = {local_ver = nil, checked_at = 0, busy = nil, loaded = false}

local function fetch_text(mirrors, file, done)
	local i = 0
	local function try()
		i = i + 1
		if i > #mirrors then return done(nil) end
		local sent = HTTP.Request("GET", string.format(mirrors[i], file), {timeout = 10}, function(res)
			local body = tonumber(res and res.code) == 200 and res.response or nil
			local clean = type(body) == "string" and body:match("^%s*(.-)%s*$") or nil
			if not clean or clean == "" or #clean > 64 then return try() end
			done(clean)
		end, "dc_stats_ver")
		if sent == false then try() end
	end
	try()
end

local function invalidate_all_cache()
	for _, st in pairs(M.files) do
		st.ok_at = nil
		st.failed_at = nil
	end
	M.views = {}
end

---Polls the tiny 21-byte version.txt from dc-brain-data and triggers a seamless background refresh
---whenever GitHub Actions publishes a fresh replay batch (twice daily).
function M.check_version(force)
	local now = os.clock()
	if not ver_state.loaded then
		ver_state.loaded = true
		local raw = read_file(cache_path("version.txt"))
		ver_state.local_ver = type(raw) == "string" and raw:match("^%s*(.-)%s*$") or nil
		M.version = ver_state.local_ver
	end
	if ver_state.busy then
		if now - ver_state.busy < GIVE_UP then return end
		ver_state.busy = nil
	end
	if (not force) and ver_state.checked_at > 0 and (now - ver_state.checked_at) < VERSION_POLL then return end
	ver_state.busy = now
	fetch_text(ROOT_MIRRORS, "version.txt", function(remote)
		ver_state.busy = nil
		ver_state.checked_at = os.clock()
		if not remote then return end
		local prev = ver_state.local_ver
		if prev ~= remote then
			ver_state.local_ver = remote
			M.version = remote
			write_file(cache_path("version.txt"), remote)
			if prev ~= nil then
				invalidate_all_cache()
				if Log and Log.Write then
					Log.Write(string.format("[DC-Stats] Обновление базы dc-build-brain: %s -> %s", tostring(prev), tostring(remote)))
				end
				M.load_index()
				for npc in pairs(M.heroes) do M.load_hero(npc) end
			elseif Log and Log.Write then
				Log.Write("[DC-Stats] Актуальная база dc-build-brain: " .. tostring(remote))
			end
		end
	end)
end

---Immediately invalidates in-memory freshness timers and re-downloads index + current hero stats.
function M.force_refresh()
	invalidate_all_cache()
	ver_state.checked_at = 0
	M.status = "updating"
	M.check_version(true)
	M.load_index()
	for npc in pairs(M.heroes) do M.load_hero(npc) end
	local hero = Heroes and Heroes.GetLocal and Heroes.GetLocal() or nil
	if hero then M.load_hero(NPC.GetUnitName(hero)) end
	if Log and Log.Write then
		Log.Write("[DC-Stats] Запущено принудительное обновление базы dc-build-brain...")
	end
end

-- Cached copy first, then a fresh one: at the first use, after REFRESH, or right after version.txt changes.
-- Cheap enough to call every frame.
local function load(file, store)
	local now = os.clock()
	local st = M.files[file]
	if not st then
		st = {}
		M.files[file] = st
		local cached = decode(read_file(cache_path(file)))
		if cached then store(cached) end
		st.cached = cached ~= nil
	end
	if st.busy then
		if now - st.busy < GIVE_UP then return end
		st.busy, st.failed_at = nil, now
	end
	if st.ok_at and now - st.ok_at < REFRESH then return end
	if st.failed_at and now - st.failed_at < RETRY then return end
	st.busy = now
	fetch(file, function(data)
		if M.files[file] ~= st then return end
		st.busy = nil
		if data then
			store(data)
			st.ok_at = os.clock()
		else
			st.failed_at = os.clock()
		end
		M.status = data and "ok" or (st.cached and "cached" or "offline")
	end)
end

function M.load_index()
	M.check_version(false)
	load("index.json", function(data)
		M.index = data
		M.views = {}
	end)
end

local hero_files = {}

---@param npc string npc_dota_hero_*
function M.load_hero(npc)
	M.check_version(false)
	local file = hero_files[npc]
	if not file then
		if not npc:find("^npc_dota_hero_") then return end
		file = "heroes/" .. npc:gsub("^npc_dota_hero_", "") .. ".json"
		hero_files[npc] = file
	end
	if M.heroes[npc] == nil then M.heroes[npc] = false end
	load(file, function(data)
		M.heroes[npc] = data
		M.views = {}
	end)
end

-- The lobby carries the difficulty the party picked, counted from 1 (Clown) like the replay stats.
-- (It used to be shifted by one: run logs showed lobby 1 on Clown and 2 on Joker.)
function M.read_difficulty()
	if M.difficulty then return M.difficulty end
	local ok, raw = pcall(GameRules.GetLobbyObjectJson)
	local level = ok and type(raw) == "string" and tonumber(raw:match('"custom_difficulty"%s*:%s*(%d+)'))
	if level then M.difficulty = tostring(level) end
	return M.difficulty
end

---@param key string? difficulty key from the data, "all" or a number as text
---@param ru boolean?
function M.difficulty_name(key, ru)
	if not key or key == "all" then return ru and "Все" or "All" end
	local n = tonumber(key) or 0
	local names = ru and DIFFICULTY_RU or DIFFICULTY
	return (names[math.min(n, 6)] or "?") .. (n > 6 and (" +" .. (n - 6)) or "")
end

-- by-name lookups for one hero and difficulty, built once per data load
local function make_view(d, key)
	local v = {data = d, key = key, shop = {}, items = {}, augments = {}, by_ability = {}, souvenirs = {}, dialogs = {}, path = {},
		smart_core = {}, smart_list = {}, scrolls = {}, lto = {}}
	for _, s in ipairs(d.shop or {}) do v.shop[s.item] = s end
	for _, s in ipairs(d.scrolls or {}) do v.scrolls[s.augment] = s end
	for _, s in ipairs(d.lto or {}) do v.lto[s.item] = s end
	for _, s in ipairs(d.items or {}) do v.items[s.item] = s end
	-- under 30% of winners isn't core
	for _, s in ipairs(d.build_path or {}) do
		if (s.share or 0) >= 0.3 then v.path[s.item] = s end
	end
	-- Usability-first WR x PickRate ranking from full endgame items:
	-- Empirical Bayes shrinkage (K=80) + lower confidence bound (0.55*SE) prevents tiny-sample outliers
	-- (e.g. 1 game Wind Lace 100% WR) or niche win-more items (12% pick Trident) from outranking proven core items.
	local games = d.games or 0
	local base_wr = d.wr or 0.5
	if games >= 20 and type(d.items) == "table" then
		local min_n = games < 200 and math.max(15, math.floor(games * 0.08)) or math.max(25, math.floor(games * 0.06))
		local prior_k = 80.0
		local ranked = {}
		local function eval_items(min_rate, min_safe_d, allow_zero_post)
			for _, it in ipairs(d.items) do
				local n = it.n or 0
				local wr = it.wr
				local rate = it.rate or 0
				local skip_dodge_item = (it.item == "item_cyclone" or it.item == "item_wind_waker")
				if it.item and not skip_dodge_item and wr and n >= min_n and rate >= min_rate then
					local already = false
					for _, ex in ipairs(ranked) do
						if ex.item == it.item then already = true; break end
					end
					if not already then
						local post_wr = (wr * n + base_wr * prior_k) / (n + prior_k)
						local post_delta = post_wr - base_wr
						local se = math.sqrt(math.max(1e-6, wr * (1.0 - wr)) / n)
						local safe_delta = post_delta - 0.55 * se
						if safe_delta >= min_safe_d or (allow_zero_post and post_delta >= 0.0 and rate >= 0.14) then
							local r_cap = math.min(rate, 0.70)
							local eff_d = math.max(0, safe_delta)
							local score = r_cap * 0.36 + eff_d * (0.14 + 0.86 * (r_cap ^ 0.72))
							ranked[#ranked + 1] = {
								item = it.item, score = score, delta = post_delta,
								safe_delta = safe_delta, rate = rate, wr = wr, n = n,
							}
						end
					end
				end
			end
		end
		eval_items(0.08, 0.010, false)
		-- Fallback for very high base-WR / sparse heroes where <4 items clear +1% LCB above hero average
		if #ranked < 4 then
			eval_items(0.14, -0.015, true)
		end
		table.sort(ranked, function(a, b) return a.score > b.score end)
		for rank = 1, math.min(12, #ranked) do
			local e = ranked[rank]
			e.rank = rank
			e.proven_core = (rank <= 7 and (e.rate or 0) >= 0.14)
			v.smart_core[e.item] = e
			v.smart_list[rank] = e
		end
	end
	for _, s in ipairs(d.souvenirs or {}) do v.souvenirs[s.souvenir] = s end
	for npc, options in pairs(d.dialogs or {}) do
		local t = {}
		for _, o in ipairs(options) do t[o.option] = o end
		v.dialogs[npc] = t
	end
	for _, a in ipairs(d.augments or {}) do
		v.augments[a.augment] = a
		v.by_ability[#v.by_ability + 1] = a
	end
	return v
end

---Stats for a hero at the current difficulty, falling back to all difficulties when that sample is thin.
---@param npc string
---@return table?
function M.view(npc)
	M.load_hero(npc)
	local hero = M.heroes[npc]
	if not hero then return nil end
	local diff = M.read_difficulty()
	local cache_key = npc .. ":" .. (diff or "all")
	local v = M.views[cache_key]
	if v then return v end
	local by = hero.by_difficulty or {}
	local key = diff and by[diff] and by[diff].games >= MIN_GAMES and diff or "all"
	if not by[key] then return nil end
	v = make_view(by[key], key)
	M.views[cache_key] = v
	return v
end

---Augments for one ability, best win rate first. Augment names start with the ability name.
---@param v table
---@param ability string
function M.augments_for(v, ability)
	local base = ability:gsub("_dc$", "")
	local list = {}
	for _, a in ipairs(v.by_ability) do
		if a.augment:sub(1, #ability + 1) == ability .. "_" or a.augment:sub(1, #base + 1) == base .. "_" then list[#list + 1] = a end
	end
	table.sort(list, function(a, b) return a.wr > b.wr end)
	return list
end

-- words of a stat line or a data name, lower case, without plural s: "MOVEMENT SLOW: 10%" -> movement, slow
local function words(text, into)
	for w in text:lower():gmatch("%a+") do
		into[(w:gsub("s$", ""))] = true
	end
	return into
end

---Which augment a scroll card sells. The card shows the ability and the stat lines; the data
---names augments by ability plus the stats they change (crystal_maiden_freezing_field_radius_slows),
---so the best word overlap wins.
---@param v table
---@param ability string? the card's socket id: an ability name, or a souvenir's item name
---@param lines string[]
---@return string? name as the data has it
function M.match_augment(v, ability, lines)
	if not ability then return nil end
	local base = ability:gsub("^item_dark_carnival_", ""):gsub("_dc$", "")
	local want = {}
	for _, line in ipairs(lines) do words(line:match("^[^:]+") or line, want) end
	local best, best_score
	local function consider(name)
		if name:sub(1, #base + 1) ~= base .. "_" then return end
		local score = 0
		for w in pairs(words(name:sub(#base + 2):gsub("_", " "), {})) do
			if want[w] then score = score + 1 end
		end
		if not best or score > best_score then best, best_score = name, score end
	end
	for name in pairs(v.scrolls) do consider(name) end
	for name in pairs(v.augments) do consider(name) end
	return best
end

-- The dialog data names NPCs by their entity class (Tubby, OgreMagi, ...); the HUD event uses
-- the unit name. Crumpy's unit is the souvenir dealer.
---@param unit string npc_dota_dark_carnival_funhouse_event_npc_*
function M.npc_kind(unit)
	local short = unit:gsub("^npc_dota_dark_carnival_funhouse_event_npc_", "")
	if short:find("crumpy", 1, true) then return "SouvenirDealer" end
	return (short:gsub("_(%a)", string.upper):gsub("^%a", string.upper)), short
end

---Tier list rows for the current difficulty (or all).
function M.tiers()
	local index = M.index
	if not index then return nil end
	local diff = M.read_difficulty()
	local key = diff and index.tiers[diff] and #index.tiers[diff] > 0 and diff or "all"
	return index.tiers[key], key, index.difficulties[key]
end

--#region Badges
-- small stacked tags over the game's panels: a coloured letter, then the number
local font = Render.LoadFont("Inter", Enum.FontCreate.FONTFLAG_ANTIALIAS, 700)
M.font = font
M.GOOD = Color(120, 225, 120, 255)
M.BAD = Color(235, 105, 100, 255)
M.GOLD = Color(242, 193, 78, 255)
M.PLAIN = Color(225, 225, 230, 255)

---@param rate number?
function M.pct(rate)
	return rate and string.format("%.1f%%", rate * 100) or "–"
end

-- green above the reference win rate, red below, plain when it's about the same
---@param wr number?
---@param base number?
function M.tone(wr, base)
	if not wr or not base then return M.PLAIN end
	if wr > base + 0.02 then return M.GOOD end
	if wr < base - 0.02 then return M.BAD end
	return M.PLAIN
end

---@param x number
---@param y number
---@param rows {[1]: string, [2]: string, [3]: Color}[] letter, text, letter colour
---@param size number? text size, 12 by default
---@param right boolean? x is the right edge
---@return number height
function M.badges(x, y, rows, size, right)
	size = size or 12
	local row_h = size + 6
	for i, row in ipairs(rows) do
		local value = Render.TextSize(font, size, row[2])
		local w = row_h + value.x + 8
		local bx = right and (x - w) or x
		local by = y + (i - 1) * (row_h + 2)
		Render.FilledRect(Vec2(bx, by), Vec2(bx + w, by + row_h), Color(12, 10, 16, 215), 4, Enum.DrawFlags.RoundCornersAll)
		Render.FilledRect(Vec2(bx, by), Vec2(bx + row_h, by + row_h), Color(row[3].r, row[3].g, row[3].b, 60), 4, Enum.DrawFlags.RoundCornersLeft)
		local letter = Render.TextSize(font, size, row[1])
		Render.Text(font, size, row[1], Vec2(bx + (row_h - letter.x) / 2, by + (row_h - letter.y) / 2), row[3])
		Render.Text(font, size, row[2], Vec2(bx + row_h + 4, by + (row_h - value.y) / 2), row[3] == M.PLAIN and M.PLAIN or Color(235, 235, 240, 255))
	end
	return #rows * (row_h + 2)
end
--#endregion

function M.reset()
	M.difficulty = nil
	M.views = {}
end

return M
