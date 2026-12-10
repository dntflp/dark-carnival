-- Updates from GitHub. The repo publishes a manifest on its main branch and the script on a tag:
--   main:                      latest.json  {version, tag, file, size, adler32, date, notes = {ru, en}}
--   tag dark-carnival-v<ver>:  dark_carnival/dark_carnival.lua
-- tools/release.py writes both and pushes the tag before main, so a manifest never points at a
-- tag that isn't there yet. Checks run on start and every hour; installing needs a click unless
-- "Auto-Install Updates" is on. A download is installed only when its size, Adler-32 checksum and
-- DC_VERSION all match the manifest; the replaced file is kept as .backup for "Roll back".
local U = {}
local VERSION = DC_VERSION
local CONFIG = "dc_updater"
local SCRIPT_NAMES = {"dark_carnival.lua", "dark_carnivalv2.4.lua", "dark_carnivalv2.3.lua"}
local REPO = "dntflp/dark-carnival"
local MANIFEST = "latest.json"
-- The manifest sits on a branch, and CDNs cache a branch: jsDelivr resolves @main for up to 12 hours
-- (a purge doesn't reliably cut that). So it is read from sources that are fresh: raw with a
-- cache-busting query (raw keys its 5 min cache on the full URL) and the GitHub contents API
-- (60 s cache, 60 requests/hour per IP - plenty for hourly checks), with jsDelivr last. Every
-- source is asked and the highest version wins, so a stale one can only under-report.
local MANIFEST_TPL = {
	"https://raw.githubusercontent.com/%s/main/%s?t=%d",
	"https://api.github.com/repos/%s/contents/%s?ref=main",
	"https://gcore.jsdelivr.net/gh/%s@main/%s",
	"https://cdn.jsdelivr.net/gh/%s@main/%s",
}
-- The script itself is fetched by tag: a tag never changes, so every cache of it is good.
local MIRROR_TPL = {
	"https://raw.githubusercontent.com/%s/%s/%s",
	"https://gcore.jsdelivr.net/gh/%s@%s/%s",
	"https://fastly.jsdelivr.net/gh/%s@%s/%s",
	"https://cdn.jsdelivr.net/gh/%s@%s/%s",
}
local CHECK_ON_START_DELAY = 6
local CHECK_EVERY = 3600
local BUMP_BETWEEN = 30
local NET_TIMEOUT = 12
local ulog = function(fmt, ...) if Log and Log.Write then Log.Write("[DarkCarnival updater] " .. string.format(fmt, ...)) end end

local ok_json, JSON = pcall(__require, "assets.JSON")
if not ok_json then JSON = nil end

local ru = false
do
	local ls = Menu.Find("SettingsHidden", "", "", "", "Main", "Language")
	local nm = ls and ls:List() and ls:List()[ls:Get() + 1]
	ru = nm and nm:match("%a+") == "ru"
end

local LT = ru and {
	idle = "версия %s · проверяю GitHub раз в час",
	checking = "проверяю...",
	latest = "у тебя последняя версия · %s",
	available = "доступна версия %s (у тебя %s)",
	loading = "скачиваю %s...",
	done = "установлена %s, перезагрузи скрипты",
	rolled = "откат на %s, перезагрузи скрипты",
	err_net = "GitHub не ответил. Проверь сеть / включи VPN, либо положи файл в скрипты вручную",
	err_file = "файл пришёл битым (размер или контрольная сумма не совпали), попробуй позже",
	err_write = "не могу записать файл скрипта",
	err_path = "скрипт не найден, скачай вручную",
	err_manifest = "не могу прочитать latest.json",
	no_backup = "нет сохранённой прошлой версии",
	check = "Проверить", install = "Обновить", reload = "Перезагрузить",
	notes_title = "Что нового в %s",
	notes_none = "Список изменений появится, когда выйдет новая версия",
	installed = "обновление до %s установлено",
} or {
	idle = "version %s · checks GitHub every hour",
	checking = "checking...",
	latest = "you have the latest version · %s",
	available = "version %s is available (you have %s)",
	loading = "downloading %s...",
	done = "%s installed, reload scripts",
	rolled = "rolled back to %s, reload scripts",
	err_net = "GitHub did not answer. Check the network / use a VPN, or drop the file in scripts manually",
	err_file = "the file came broken (size or checksum mismatch), try later",
	err_write = "cannot write the script file",
	err_path = "script file not found, download it manually",
	err_manifest = "cannot read latest.json",
	no_backup = "no previous version saved",
	check = "Check", install = "Update", reload = "Reload scripts",
	notes_title = "What's new in %s",
	notes_none = "The change list shows up when a new version is out",
	installed = "update to %s installed",
}

--#region Versions
-- SemVer subset: MAJOR.MINOR[.PATCH][-(alpha|beta|rc)[.N]]. A pre-release sorts before its
-- release (0.1.0-beta < 0.1.0-beta.2 < 0.1.0-rc < 0.1.0). Anything unparsable sorts lowest.
local PRE_RANK = {alpha = 1, beta = 2, rc = 3}

local function vparse(v)
	local s = tostring(v or "")
	local a, b, rest = s:match("^(%d+)%.(%d+)(.*)$")
	if not a then return nil end
	local c = rest:match("^%.(%d+)")
	if c then rest = rest:sub(#c + 2) end
	local pre, n = rest:match("^%-(%a+)%.?(%d*)$")
	if rest ~= "" and not pre then return nil end
	if pre and not PRE_RANK[pre:lower()] then return nil end
	return {tonumber(a), tonumber(b), tonumber(c) or 0, pre and PRE_RANK[pre:lower()] or 9, tonumber(n) or 0}
end

-- -1, 0, 1
local function vcmp(x, y)
	local p, q = vparse(x), vparse(y)
	if not p or not q then return (p and 1 or 0) - (q and 1 or 0) end
	for i = 1, 5 do
		if p[i] ~= q[i] then return p[i] < q[i] and -1 or 1 end
	end
	return 0
end

-- "0.1.0-beta" -> "0.1 beta", "1.2.3" -> "1.2.3", "1.0.0-rc.2" -> "1.0 rc 2"
local function vlabel(v)
	local p = vparse(v)
	if not p then return tostring(v or "?") end
	local s = p[3] == 0 and string.format("%d.%d", p[1], p[2]) or string.format("%d.%d.%d", p[1], p[2], p[3])
	local pre = tostring(v):match("%-(%a+)")
	if pre then s = s .. " " .. pre:lower() .. (p[5] > 0 and (" " .. p[5]) or "") end
	return s
end

U.vparse, U.vcmp, U.vlabel = vparse, vcmp, vlabel
--#endregion

--#region Checksum
-- Adler-32 (zlib.adler32 in tools/release.py): only additions and modulo, so a 1.3 MB script is
-- summed in a blink. It guards against truncated or corrupted downloads, not against tampering.
-- 1 KB blocks keep the running sums under 2^31 and the result is built as a float, so it comes
-- out right whatever integer width the Lua build has.
local function adler32(s)
	local a, b = 1, 0
	local len = #s
	for i = 1, len, 1024 do
		local chunk = {s:byte(i, math.min(i + 1023, len))}
		for j = 1, #chunk do
			a = a + chunk[j]
			b = b + a
		end
		a, b = a % 65521, b % 65521
	end
	return b * 65536.0 + a
end
U.adler32 = adler32
--#endregion

--#region Files
local function mirrors()
	local list = {}
	if REPO == "" then return list end
	for _, tpl in ipairs(MIRROR_TPL) do list[#list + 1] = tpl:format(REPO, "%s", "%s") end
	return list
end

local function http_get(url, tag, done)
	local sent
	local ok = pcall(function()
		sent = HTTP.Request("GET", url, {timeout = NET_TIMEOUT}, function(res)
			local code = tonumber(res and res.code) or 0
			done(code, code == 200 and type(res.response) == "string" and res.response or nil)
		end, tag)
	end)
	if ok and sent ~= false then return true end
	-- the lowercase builder transport (the newer Umbrella HTTP API), when the old one can't dispatch
	if type(http) == "table" and type(http.request) == "function" then
		local dispatched = false
		local ok2 = pcall(function()
			local bld = http.request(url)
			if type(bld) == "table" and type(bld.send) == "function" then
				if bld.timeout then pcall(bld.timeout, bld, NET_TIMEOUT) end
				bld:send(function(status, body)
					local code = tonumber(status) or 0
					done(code, code == 200 and type(body) == "string" and body or nil)
				end)
				dispatched = true
			end
		end)
		if ok2 and dispatched then return true end
	end
	return false
end

-- one shot per mirror, starting from the last one that worked (persisted in Config)
local function mirror_get(ref, file, check, done)
	local list = mirrors()
	if #list == 0 then done(nil) return end
	local start = Config.ReadInt(CONFIG, "mirror", 1)
	if not list[start] then start = 1 end
	local function attempt(k)
		if k >= #list then done(nil) return end
		local idx = ((start - 1 + k) % #list) + 1
		local sent = http_get(string.format(list[idx], ref, file), "dc_updater", function(_, body)
			if not body or not check(body) then attempt(k + 1) return end
			Config.WriteInt(CONFIG, "mirror", idx)
			done(body)
		end)
		if not sent then attempt(k + 1) end
	end
	attempt(0)
end

local function own_pattern(v)
	return 'DC_VERSION%s*=%s*"' .. v:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0") .. '"'
end

-- the file this very build was loaded from: a candidate only counts when it carries this build's
-- DC_VERSION, so an older copy or another script that shares a name is never overwritten
local function file_path()
	if U.path ~= nil then return U.path or nil end
	local list = {}
	local ok_i, info = pcall(function()
		if type(debug) ~= "table" or not debug.getinfo then return nil end
		local ok, inf = pcall(debug.getinfo, 1, "S")
		if not ok or type(inf) ~= "table" then return nil end
		return inf.source
	end)
	if ok_i and type(info) == "string" then
		local s = info:match("^@%s*(.+%.lua)%s*$")
		if s then list[#list + 1] = s end
	end
	local ok_dir, raw_dir = pcall(function()
		return (Engine and Engine.GetCheatDirectory and Engine.GetCheatDirectory()) or ""
	end)
	local dir = ((ok_dir and type(raw_dir) == "string") and raw_dir or ""):gsub("[\\/]$", "")
	if dir ~= "" then
		for _, n in ipairs(SCRIPT_NAMES) do
			list[#list + 1] = dir .. "\\scripts\\" .. n
			list[#list + 1] = dir .. "/scripts/" .. n
		end
	end
	list[#list + 1] = "scripts/dark_carnival.lua"
	list[#list + 1] = "dark_carnival.lua"
	U.path = false
	local own = own_pattern(VERSION)
	for _, p in ipairs(list) do
		local ok_f, f = pcall(io.open, p, "rb")
		if ok_f and f then
			local head = f:read(4096) or ""
			f:close()
			if head:match(own) then
				U.path = p
				break
			end
		end
	end
	return U.path or nil
end

local function save(path, body)
	local ok, f = pcall(io.open, path, "wb")
	if not ok or not f then return false end
	local w = f:write(body)
	f:close()
	return w ~= nil
end

local function read_all(path)
	local ok, f = pcall(io.open, path, "rb")
	if not ok or not f then return nil end
	local t = f:read("a") or ""
	f:close()
	return t
end

-- write next to the target, then swap, so a failed write never leaves half a script behind
local function replace(path, body)
	local tmp = path .. ".tmp"
	if not save(tmp, body) then return false end
	pcall(os.remove, path)
	local okr, moved = pcall(os.rename, tmp, path)
	if okr and moved then return true end
	local ok = save(path, body)
	pcall(os.remove, tmp)
	return ok
end

local function body_version(body)
	return body:match('DC_VERSION%s*=%s*"([^"]+)"')
end

local function valid_body(body, m)
	if not body:match("return suite%s*$") then return false end
	if body_version(body) ~= m.version then return false end
	if m.size and #body ~= m.size then return false end
	if m.adler32 and adler32(body) ~= m.adler32 then return false end
	return true
end
--#endregion

--#region Manifest
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local b64_index = {}
for i = 1, #B64 do b64_index[B64:sub(i, i)] = i - 1 end

-- the contents API wraps files in base64 (with line breaks); plain arithmetic, no bit library
local function from_base64(text)
	local out, bits, count = {}, 0, 0
	for ch in text:gmatch("[%w%+/]") do
		bits = bits * 64 + b64_index[ch]
		count = count + 6
		if count >= 8 then
			count = count - 8
			out[#out + 1] = string.char(math.floor(bits / 2 ^ count) % 256)
			bits = bits % 2 ^ count
		end
	end
	return table.concat(out)
end
U.from_base64 = from_base64

local function decode(text)
	if not JSON or type(text) ~= "string" then return nil end
	local ok, data = pcall(JSON.decode, JSON, text)
	if ok and type(data) == "table" then return data end
	return nil
end

-- the manifest fields we rely on, checked; nil when it is not a usable manifest
local function read_manifest(data)
	if type(data) ~= "table" or not vparse(data.version) then return nil end
	local m = {
		version = data.version,
		tag = type(data.tag) == "string" and data.tag or ("dark-carnival-v" .. data.version),
		file = type(data.file) == "string" and data.file or "dark_carnival/dark_carnival.lua",
		size = tonumber(data.size),
		adler32 = tonumber(data.adler32),
		date = type(data.date) == "string" and data.date or nil,
		notes = {},
	}
	if not (m.size and m.adler32) then return nil end
	local notes = type(data.notes) == "table" and (data.notes[ru and "ru" or "en"] or data.notes.en or data.notes.ru)
	if type(notes) == "table" then
		for _, line in ipairs(notes) do
			if type(line) == "string" then m.notes[#m.notes + 1] = line end
		end
	end
	return m
end

-- the last manifest seen is kept, so "available" and its notes survive a restart offline
local function remember(m, raw)
	U.manifest = m
	pcall(Config.WriteString, CONFIG, "manifest", raw)
end

local function recall()
	local m = read_manifest(decode(Config.ReadString(CONFIG, "manifest", "")))
	if m then U.manifest = m end
end
--#endregion

U.state, U.err, U.manifest = "idle", nil, nil
U.path, U.next_check, U.loaded, U.first, U.reload_at = nil, 0, false, true, nil
U.ui = nil

local function newer()
	return U.manifest and vcmp(U.manifest.version, VERSION) > 0
end

function U.auto_on()
	if U.ui and U.ui.auto and U.ui.auto.Get then
		local ok, v = pcall(U.ui.auto.Get, U.ui.auto)
		if ok and v ~= nil then return v and true or false end
	end
	return false
end

-- Asks every mirror in turn (parallel requests on one HTTP tag lose their callbacks in Umbrella)
-- and keeps the highest version any of them reports.
function U.check(manual)
	if U.state == "checking" or U.state == "loading" or U.state == "done" then return end
	local list = REPO ~= "" and MANIFEST_TPL or {}
	if #list == 0 then U.state, U.err = "error", "err_net"; U.render() return end
	if not JSON then U.state, U.err = "error", "err_manifest"; U.render() return end
	U.state, U.err, U.err_codes = "checking", nil, nil
	U.render()
	local best, best_raw, fails, finished = nil, nil, {}, false
	local idx = 0
	local step

	local function finish()
		if finished then return end
		finished = true
		U.check_deadline, U.check_finish = nil, nil
		if #fails > 0 then ulog("mirrors: %s | best=%s", table.concat(fails, ","), best and best.version or "none") end
		if not best then
			-- nothing answered: back off 10/20/30 min on auto checks, keep what we knew before
			local n = (Config.ReadInt(CONFIG, "fail", 0) or 0) + 1
			pcall(Config.WriteInt, CONFIG, "fail", n)
			U.next_check = os.time() + math.min(600 * n, 1800)
			if manual then
				U.err_codes = table.concat(fails, ",")
				U.state, U.err = "error", "err_net"
			else
				U.state = newer() and "available" or "idle"
			end
			U.render()
			return
		end
		pcall(Config.WriteInt, CONFIG, "fail", 0)
		pcall(Config.WriteInt, CONFIG, "checked", os.time())
		remember(best, best_raw)
		U.state = newer() and "available" or "latest"
		U.render()
		if U.state == "available" and U.auto_on() then U.install() end
	end

	step = function()
		idx = idx + 1
		if idx > #list then finish() return end
		local cur, answered = idx, false
		local function got(code, body)
			if answered then return end
			answered = true
			-- the contents API answers {content = base64 of the file, encoding = "base64", ...}
			local wrapped = body and body:find('"encoding"', 1, true) and decode(body)
			if wrapped and wrapped.encoding == "base64" and type(wrapped.content) == "string" then
				body = from_base64(wrapped.content)
			end
			local m = body and read_manifest(decode(body))
			if m then
				if not best or vcmp(m.version, best.version) > 0 then best, best_raw = m, body end
			else
				fails[#fails + 1] = string.format("%d:%s", cur, body and "json" or tostring(code))
			end
			step()
		end
		if not http_get(string.format(list[cur], REPO, MANIFEST, os.time()), "dc_updater_check", got) then got("send", nil) end
	end

	step()
	-- a mirror that never calls back must not hang the check: finish on a deadline
	U.check_deadline = os.clock() + NET_TIMEOUT * #list + 10
	U.check_finish = finish
end

function U.install()
	local m = U.manifest
	if not newer() or U.state == "loading" or U.state == "done" then return end
	local path = file_path()
	if not path then
		U.state, U.err = "error", "err_path"
		U.render()
		return
	end
	U.state, U.err = "loading", nil
	U.render()
	mirror_get(m.tag, m.file, function(body) return valid_body(body, m) end, function(body)
		if not body then
			U.state, U.err = "error", "err_file"
			U.render()
			return
		end
		local old = read_all(path)
		if old then pcall(save, path .. ".backup", old) end
		if not replace(path, body) then
			U.state, U.err = "error", "err_write"
			U.render()
			return
		end
		U.state, U.done_version = "done", m.version
		ulog(LT.installed, m.version)
		U.render()
	end)
end

-- swap the script with its .backup (so a second roll back returns to where we were)
function U.rollback()
	if U.state == "loading" or U.state == "checking" then return end
	local path = file_path()
	local backup = path and read_all(path .. ".backup")
	local bv = backup and body_version(backup)
	if not path or not bv or not backup:match("return suite%s*$") then
		U.state, U.err = "error", "no_backup"
		U.render()
		return
	end
	local cur = read_all(path)
	if not replace(path, backup) then
		U.state, U.err = "error", "err_write"
		U.render()
		return
	end
	if cur then pcall(save, path .. ".backup", cur) end
	U.state, U.done_version, U.rolled = "done", bv, true
	ulog("rolled back to %s", bv)
	U.render()
end

function U.action()
	local st = U.state
	if st == "checking" or st == "loading" then return nil end
	if st == "done" then return "reload" end
	if newer() and U.err ~= "err_path" then return "install" end
	return "check"
end

function U.act(kind)
	if kind == "check" then U.check(true)
	elseif kind == "install" then U.install()
	elseif kind == "reload" then U.reload_at = os.time() + 1 end
end

local clock0 = os.time()

function U.tick()
	if U.reload_at and os.time() >= U.reload_at then
		U.reload_at = nil
		pcall(Engine.ReloadScriptSystem)
		return
	end
	if U.state == "checking" and U.check_deadline and os.clock() > U.check_deadline then
		if U.check_finish then U.check_finish() end
	end
	local t = os.time()
	if t < clock0 + CHECK_ON_START_DELAY or t < (U.next_check or 0) then return end
	U.next_check = t + BUMP_BETWEEN
	if not U.loaded then
		U.loaded = true
		recall()
		if newer() then
			U.state = "available"
			U.render()
			if U.auto_on() then U.install() end
		else
			U.render()
		end
	end
	if not U.first and os.time() - Config.ReadInt(CONFIG, "checked", 0) < CHECK_EVERY then return end
	U.first = false
	U.check(false)
end

-- the notes of the version on offer (or of this one, when up to date and the manifest matches)
local function notes_text()
	local m = U.manifest
	if not m or #m.notes == 0 or vcmp(m.version, VERSION) < 0 then return LT.notes_none end
	local lines = {string.format(LT.notes_title, vlabel(m.version)) .. (m.date and (" · " .. m.date) or "")}
	for _, l in ipairs(m.notes) do lines[#lines + 1] = "• " .. l end
	return table.concat(lines, "\n")
end

function U.render()
	if not U.ui then return end
	local st, err = U.state, U.err
	local have = vlabel(VERSION)
	local offer = U.manifest and vlabel(U.manifest.version) or "?"
	local text, btn
	if st == "error" then
		text = LT[err or "err_net"]
		if U.err_codes and U.err_codes ~= "" then text = text .. ((ru and " · коды: " or " · codes: ") .. U.err_codes) end
		if newer() then text = text .. ((ru and " · доступна " or " · available ") .. offer) end
		btn = newer() and LT.install or LT.check
	elseif st == "available" then
		text, btn = string.format(LT.available, offer, have), LT.install
	elseif st == "loading" then
		text, btn = string.format(LT.loading, offer), nil
	elseif st == "done" then
		text, btn = string.format(U.rolled and LT.rolled or LT.done, vlabel(U.done_version)), LT.reload
	elseif st == "latest" then
		text, btn = string.format(LT.latest, have), LT.check
	elseif st == "checking" then
		text, btn = LT.checking, nil
	else
		text, btn = string.format(LT.idle, have), LT.check
	end
	local ui = U.ui
	if ui.status and text ~= ui.shown_text then
		ui.shown_text = text
		pcall(ui.status.ForceLocalization, ui.status, text)
	end
	if ui.button and btn and btn ~= ui.shown_btn then
		ui.shown_btn = btn
		pcall(ui.button.ForceLocalization, ui.button, btn)
	end
	local notes = notes_text()
	if ui.notes and notes ~= ui.shown_notes then
		ui.shown_notes = notes
		pcall(ui.notes.ToolTip, ui.notes, notes)
	end
end

return U
