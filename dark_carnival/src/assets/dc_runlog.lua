-- Run log: one JSONL file per match next to the stats cache (assets\data\dc_run_*.jsonl), every line
-- {"t": type, "gt": game time, ...}. Self-play and the build helper report what happens; the file is
-- appended every FLUSH_EVERY seconds and closed at game end. The last KEEP_FILES files are kept.
--
-- Upload (optional): when assets\data\dc_runs_endpoint.txt holds a URL (e.g. http://192.168.2.51:8797)
-- finished files are POSTed to <url>/runs (server/receiver.py), one at a time, retried later on
-- network errors. No file, no upload; the menu's test button creates the file (lines starting with
-- # are ignored) for the address to be written in. Logs carry the local hero and the run's events only: no Steam
-- id, no player names; X-Install-Id is a random id made once per install.
--
-- Event types: match_start (with settings), stage, stage_end (duration, deaths, level, items, time
-- per task, damage taken by source, slowest tick), gate, harvest, stack, cast (confirmed), cast_fail,
-- death (with the black box: the last BOX_SECONDS of snapshots and the damage taken in them), stuck,
-- flap, error, thinker, buy, npc_pick, npc_offer, probe_hud, prediction, match_end.
--
-- A match that never reached its end (Dota crashed or was closed, scripts reloaded mid-match) is
-- recovered the next time the script loads: its file gets match_end {reason = "interrupted"} and
-- joins the upload queue. Only the last unflushed seconds are lost.
local RL = {}

local FLUSH_EVERY = 10
local KEEP_FILES = 30
local BOX_EVERY, BOX_SECONDS = 0.5, 10
local RETRY_AFTER = 300
local UPLOAD_TIMEOUT = 30
local CONFIG = "dc_runlog"

local dir = ((Engine and Engine.GetCheatDirectory and Engine.GetCheatDirectory()) or ""):gsub("[\\/]$", "") .. "\\assets\\data\\"
RL.dir = dir
local ENDPOINT_FILE = "dc_runs_endpoint.txt"

local ru = false
do
	local ls = Menu.Find("SettingsHidden", "", "", "", "Main", "Language")
	local nm = ls and ls:List() and ls:List()[ls:Get() + 1]
	ru = nm and nm:match("%a+") == "ru"
end
local LT = ru and {
	sent = "отправлен %s (в очереди %d)", dropped = "сервер отклонил %s: HTTP %d",
	failed = "не отправилось (HTTP %s), повтор через %d мин", sending = "отправляю тест на %s ...",
	test = "тест: HTTP %d %s", no_file = "нет файла %s", no_url = "в %s нет адреса вида http://192.168.2.51:8797",
	created = "создал %s — впиши в него адрес и нажми ещё раз",
	template = "# Dark Carnival: куда отправлять журналы забегов (сервер из server/receiver.py).\n"
		.. "# Впиши адрес строкой ниже, например http://192.168.2.51:8797 . Строки с # не читаются.\n",
} or {
	sent = "sent %s (%d left)", dropped = "server refused %s: HTTP %d",
	failed = "send failed (HTTP %s), retry in %d min", sending = "sending a test to %s ...",
	test = "test: HTTP %d %s", no_file = "no file %s", no_url = "%s holds no address like http://192.168.2.51:8797",
	created = "created %s: put the address in it and press again",
	template = "# Dark Carnival: where to send run logs (the server in server/receiver.py).\n"
		.. "# Write the address on a line below, e.g. http://192.168.2.51:8797 . Lines starting with # are ignored.\n",
}

--#region JSON
-- small encoder: logs are written while playing, so no dependency on whichever JSON module is loaded
local function escape(s)
	return (s:gsub('[%c"\\]', function(c)
		if c == '"' then return '\\"' end
		if c == "\\" then return "\\\\" end
		if c == "\n" then return "\\n" end
		if c == "\r" then return "\\r" end
		if c == "\t" then return "\\t" end
		return string.format("\\u%04x", c:byte())
	end))
end

local function encode(v, depth)
	depth = depth or 0
	local tv = type(v)
	if tv == "string" then return '"' .. escape(v) .. '"' end
	if tv == "number" then
		if v ~= v or v == math.huge or v == -math.huge then return "null" end
		if v == math.floor(v) and math.abs(v) < 1e15 then return string.format("%d", v) end
		local s = string.format("%.4f", v):gsub("0+$", ""):gsub("%.$", ".0")
		return s
	end
	if tv == "boolean" then return tostring(v) end
	if tv ~= "table" or depth > 6 then return "null" end
	local n = #v
	if n > 0 then
		local parts = {}
		for i = 1, n do parts[i] = encode(v[i], depth + 1) end
		return "[" .. table.concat(parts, ",") .. "]"
	end
	local keys = {}
	for k in pairs(v) do keys[#keys + 1] = tostring(k) end
	table.sort(keys)
	local parts = {}
	for _, k in ipairs(keys) do
		local x = v[k]
		if x == nil then x = v[tonumber(k)] end
		parts[#parts + 1] = '"' .. escape(k) .. '":' .. encode(x, depth + 1)
	end
	return "{" .. table.concat(parts, ",") .. "}"
end
RL.encode = encode

-- at most n bytes without cutting a UTF-8 character in half (a cut Cyrillic letter made the whole
-- log invalid and the receiver refused it)
function RL.clip(s, n)
	s = tostring(s or "")
	if #s <= n then return s end
	s = s:sub(1, n)
	return (s:gsub("[\192-\255][\128-\191]*$", function(tail)
		local lead = tail:byte(1)
		local need = lead >= 240 and 4 or lead >= 224 and 3 or 2
		return #tail >= need and tail or ""
	end))
end
--#endregion

--#region Files
local function list_get(key)
	local out = {}
	for name in (Config.ReadString(CONFIG, key, "") or ""):gmatch("[^\n]+") do out[#out + 1] = name end
	return out
end

local function list_set(key, list)
	Config.WriteString(CONFIG, key, table.concat(list, "\n"))
end

local function append(name, text)
	local ok, f = pcall(io.open, dir .. name, "ab")
	if not ok or not f then return false end
	f:write(text)
	f:close()
	return true
end

local function read_all(name)
	local ok, f = pcall(io.open, dir .. name, "rb")
	if not ok or not f then return nil end
	local t = f:read("a")
	f:close()
	return t
end

local function install_id()
	local id = Config.ReadString(CONFIG, "install_id", "")
	if not (id or ""):match("^[0-9a-f]+$") or #id ~= 16 then
		math.randomseed(os.time() + math.floor((os.clock() % 1) * 1e6))
		local h = {}
		for i = 1, 16 do h[i] = string.format("%x", math.random(0, 15)) end
		id = table.concat(h)
		Config.WriteString(CONFIG, "install_id", id)
	end
	return id
end
--#endregion

--#region Recording
RL.enabled = function() return true end -- self-play points this at its menu switch
local cur = nil -- {name, buf, flushed_at}
local box, box_at = {}, -math.huge
local hurt_recent, hurt_stage = {}, {} -- damage taken: recent hits, totals for the stage

local function gt()
	local ok, t = pcall(GameRules.GetGameTime)
	return ok and type(t) == "number" and math.floor(t * 10 + 0.5) / 10 or 0
end

local function flush()
	if cur and #cur.buf > 0 then
		append(cur.name, table.concat(cur.buf))
		cur.buf = {}
	end
	if cur then cur.flushed_at = os.clock() end
end

function RL.active()
	return cur ~= nil
end

function RL.event(t, fields)
	if not cur then return end
	local ev = {t = t, gt = gt()}
	for k, v in pairs(fields or {}) do ev[k] = v end
	cur.buf[#cur.buf + 1] = encode(ev) .. "\n"
	if t == "death" or t == "match_end" then flush() end
end

-- the file of a match that didn't end: close it as interrupted and queue it (runs at load)
local function recover()
	local open = Config.ReadString(CONFIG, "open", "") or ""
	if open == "" then return end
	Config.WriteString(CONFIG, "open", "")
	if not read_all(open) then return end
	append(open, encode({t = "match_end", reason = "interrupted"}) .. "\n")
	local q = list_get("queue")
	for _, name in ipairs(q) do if name == open then return end end
	q[#q + 1] = open
	list_set("queue", q)
	if Log and Log.Write then Log.Write("[DarkCarnival runlog] recovered an interrupted match: " .. open) end
end
recover()

-- start a new match file (a running one is finished first)
function RL.begin(meta)
	if not RL.enabled() then return end
	if cur then RL.finish({reason = "restarted"}) end
	local ok_d, stamp = pcall(os.date, "%Y%m%d_%H%M%S")
	stamp = ok_d and stamp or tostring(os.time())
	local name = string.format("dc_run_%s_%04x.jsonl", stamp, math.random(0, 0xffff))
	cur = {name = name, buf = {}, flushed_at = os.clock()}
	Config.WriteString(CONFIG, "open", name)
	box, box_at = {}, -math.huge
	hurt_recent, hurt_stage = {}, {}
	local files = list_get("files")
	files[#files + 1] = name
	while #files > KEEP_FILES do
		local old = table.remove(files, 1)
		pcall(os.remove, dir .. old)
		local q = list_get("queue")
		for i = #q, 1, -1 do if q[i] == old then table.remove(q, i) end end
		list_set("queue", q)
	end
	list_set("files", files)
	local m = {install = install_id()}
	for k, v in pairs(meta or {}) do m[k] = v end
	RL.event("match_start", m)
end

-- close the match file and queue it for upload
function RL.finish(fields)
	if not cur then return end
	RL.event("match_end", fields)
	flush()
	local q = list_get("queue")
	q[#q + 1] = cur.name
	list_set("queue", q)
	Config.WriteString(CONFIG, "open", "")
	cur = nil
end

-- black box: a snapshot every BOX_EVERY seconds, the last BOX_SECONDS go into a death event
function RL.snapshot(snap)
	if not cur then return end
	local t = gt()
	if t - box_at < BOX_EVERY and t >= box_at then return end
	box_at = t
	snap.gt = t
	box[#box + 1] = snap
	while #box > BOX_SECONDS / BOX_EVERY do table.remove(box, 1) end
end

-- damage taken, by "attacker/spell": the last BOX_SECONDS for deaths, and totals for the stage
function RL.hurt(key, amount)
	if not cur or type(amount) ~= "number" or amount <= 0 then return end
	local t = gt()
	hurt_recent[#hurt_recent + 1] = {t = t, key = key, dmg = amount}
	while hurt_recent[1] and (t - hurt_recent[1].t > BOX_SECONDS or t < hurt_recent[1].t) do table.remove(hurt_recent, 1) end
	hurt_stage[key] = (hurt_stage[key] or 0) + amount
end

-- {key = damage} as a list of {src, dmg}, biggest first, at most n
local function top(sums, n)
	local list = {}
	for k, v in pairs(sums) do list[#list + 1] = {src = k, dmg = math.floor(v + 0.5)} end
	table.sort(list, function(a, b) return a.dmg > b.dmg end)
	for i = #list, n + 1, -1 do list[i] = nil end
	return list
end

-- the stage's damage taken, biggest sources first; starts a new count
function RL.take_hurt(n)
	local out = top(hurt_stage, n or 8)
	hurt_stage = {}
	return out
end

function RL.death(fields)
	fields = fields or {}
	fields.box = box
	local sums = {}
	for _, h in ipairs(hurt_recent) do sums[h.key] = (sums[h.key] or 0) + h.dmg end
	fields.hurt = top(sums, 6)
	RL.event("death", fields)
	box, hurt_recent = {}, {}
end
--#endregion

--#region Upload
RL.ui = nil -- {status = label widget}, set by self-play
RL.status = nil
local up = {busy_until = 0, next_try = 0}

local function show(text)
	RL.status = text
	if RL.ui and RL.ui.status then pcall(RL.ui.status.ForceLocalization, RL.ui.status, text) end
end

-- The address file as people actually make it on Windows: Notepad may add a UTF-8 BOM or save
-- UTF-16, and Explorer's hidden extensions turn the name into dc_runs_endpoint.txt.txt.
-- Returns url, or nil plus why ("no_file" / "no_url") and the path looked at.
function RL.endpoint()
	local name = ENDPOINT_FILE
	local text = read_all(name)
	if not text then
		name = ENDPOINT_FILE .. ".txt"
		text = read_all(name)
	end
	if not text then return nil, "no_file", dir .. ENDPOINT_FILE end
	text = text:gsub("^\239\187\191", ""):gsub("^\255\254", ""):gsub("^\254\255", ""):gsub("\0", "")
	for line in text:gmatch("[^\r\n]+") do
		if not line:match("^%s*#") then
			local url = line:match("(https?://[%w%.%-:%[%]]+)")
			if url then return url end
		end
	end
	return nil, "no_url", dir .. name
end

-- POST one body; done(code) with the HTTP status (0 when nothing came back)
local function post(url, body, done)
	local headers = {["Content-Type"] = "application/x-ndjson", ["X-Install-Id"] = install_id()}
	-- the body goes in both fields Umbrella builds have used for it
	local opts = {timeout = 15, data = body, body = body, headers = headers}
	local ok, sent = pcall(HTTP.Request, "POST", url .. "/runs", opts, function(res)
		done(tonumber(res and res.code) or 0, res and res.response)
	end, "dc_runlog")
	if not ok or sent == false then done(0, ok and "not sent" or tostring(sent)) end
end

-- one queued file at a time: 201 -> done, 400/413 -> dropped (it will never pass), else retry later
function RL.tick()
	if cur and os.clock() - cur.flushed_at >= FLUSH_EVERY then flush() end
	local now = os.clock()
	if now < up.busy_until or now < up.next_try then return end
	local q = list_get("queue")
	if #q == 0 then return end
	local url = RL.endpoint()
	if not url then return end
	local name = q[1]
	local body = read_all(name)
	if not body or body == "" then
		table.remove(q, 1)
		list_set("queue", q)
		return
	end
	up.busy_until = now + UPLOAD_TIMEOUT
	post(url, body, function(code)
		up.busy_until = 0
		local q2 = list_get("queue")
		if code == 201 or code == 400 or code == 413 then
			for i = #q2, 1, -1 do if q2[i] == name then table.remove(q2, i) end end
			list_set("queue", q2)
			show(code == 201 and string.format(LT.sent, name, #q2) or string.format(LT.dropped, name, code))
		else
			up.next_try = os.clock() + RETRY_AFTER
			show(string.format(LT.failed, tostring(code), RETRY_AFTER // 60))
		end
	end)
end

-- the menu's test button: a tiny log straight to the endpoint, the answer goes to the status line
function RL.probe()
	local url, why, path = RL.endpoint()
	if not url and why == "no_file" then
		-- pressing the test button is asking for it: make the file, in the right place and encoding
		local ok, f = pcall(io.open, path, "wb")
		if ok and f then
			f:write(LT.template)
			f:close()
			show(string.format(LT.created, path))
			if Log and Log.Write then Log.Write("[DarkCarnival runlog] " .. RL.status) end
			return
		end
	end
	if not url then
		show(string.format(LT[why], path))
		if Log and Log.Write then Log.Write("[DarkCarnival runlog] " .. RL.status) end
		return
	end
	show(string.format(LT.sending, url))
	local body = encode({t = "probe", gt = gt(), install = install_id(), field = "data+body"}) .. "\n"
	post(url, body, function(code, response)
		show(string.format(LT.test, code, tostring(response or ""):sub(1, 60)))
		if Log and Log.Write then Log.Write("[DarkCarnival runlog] " .. RL.status) end
	end)
end
--#endregion

return RL
