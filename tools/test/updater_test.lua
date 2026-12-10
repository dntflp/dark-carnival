-- appended after the header + assets of the bundle (the updater's locals are reached through U)
;(function()
local fails, passes = 0, 0
local function check(name, cond, extra)
	if cond then passes = passes + 1 else fails = fails + 1; print("FAIL: " .. name .. (extra ~= nil and (" -- " .. tostring(extra)) or "")) end
end
local U = __require("assets.dc_updater")

-- ---------- versions ----------
local order = {"0.0.9", "0.1.0-alpha", "0.1.0-beta", "0.1.0-beta.2", "0.1.0-rc", "0.1.0-rc.3", "0.1.0", "0.1.1", "0.2.0-beta", "1.0.0", "2.5.4"}
for i = 1, #order - 1 do
	check("vcmp " .. order[i] .. " < " .. order[i + 1], U.vcmp(order[i], order[i + 1]) == -1 and U.vcmp(order[i + 1], order[i]) == 1)
end
check("vcmp equal", U.vcmp("0.1.0-beta", "0.1.0-beta") == 0)
check("vcmp 0.1 == 0.1.0", U.vcmp("0.1", "0.1.0") == 0)
check("vcmp garbage sorts lowest", U.vcmp("garbage", "0.0.1") == -1 and U.vcmp("0.0.1", "garbage") == 1)
check("vparse rejects unknown pre-release", U.vparse("0.1.0-gamma") == nil and U.vparse("0.1.0x") == nil)
check("vlabel beta", U.vlabel("0.1.0-beta") == "0.1 beta", U.vlabel("0.1.0-beta"))
check("vlabel plain", U.vlabel("1.2.3") == "1.2.3")
check("vlabel rc.2", U.vlabel("1.0.0-rc.2") == "1.0 rc 2", U.vlabel("1.0.0-rc.2"))
check("status pill label matches the updater's", DC_VERSION_LABEL == U.vlabel(DC_VERSION), DC_VERSION_LABEL .. " vs " .. U.vlabel(DC_VERSION))

-- ---------- base64 (the GitHub contents API) ----------
check("base64 Man", U.from_base64("TWFu") == "Man")
check("base64 with padding and line breaks", U.from_base64("YW55IGNh\ncm5hbCBw\nbGVhcw==") == "any carnal pleas", U.from_base64("YW55IGNh\ncm5hbCBw\nbGVhcw=="))
check("base64 empty", U.from_base64("") == "")

-- ---------- checksum (reference values from zlib.adler32) ----------
check("adler32 empty", U.adler32("") == 1)
check("adler32 Wikipedia", U.adler32("Wikipedia") == 300286872, U.adler32("Wikipedia"))
check("adler32 500 KB", U.adler32(string.rep("abc\0\255", 100000)) == 3127567916, U.adler32(string.rep("abc\0\255", 100000)))
check("adler32 all 0xFF (worst case for the running sums)", U.adler32(string.rep("\255", 300000)) == 10653826, U.adler32(string.rep("\255", 300000)))

-- ---------- check -> install -> broken file -> roll back ----------
local PATH = "C:/umbrella/scripts/dark_carnival.lua"
local current = 'local DC_VERSION = "' .. DC_VERSION .. '"\n-- current build\nreturn suite\n'
FS[PATH] = current
local function build(v) return 'local DC_VERSION = "' .. v .. '"\n-- build ' .. v .. string.rep(" pad", 50) .. '\nreturn suite\n' end
local NEW = "9.9.9"
local new_body = build(NEW)
local manifests = {
	old = {version = DC_VERSION, tag = "dark-carnival-v" .. DC_VERSION, file = "dark_carnival/dark_carnival.lua", size = #current, adler32 = U.adler32(current), notes = {en = {"old"}}},
	new = {version = NEW, tag = "dark-carnival-v" .. NEW, file = "dark_carnival/dark_carnival.lua", size = #new_body, adler32 = U.adler32(new_body), date = "2026-12-10", notes = {en = {"Stack & Burst", "Clear before exit"}, ru = {"Стак"}}},
}
MOCK_JSON["MANIFEST_OLD"], MOCK_JSON["MANIFEST_NEW"] = manifests.old, manifests.new
-- raw is still on the old manifest, the GitHub API has the new one (base64-wrapped, with a line
-- break like the real API), one jsDelivr edge serves junk, the other is down
local API_WRAPPER = '{"encoding":"base64","content":"TUFOSUZF\nU1RfTkVX"}'
MOCK_JSON[API_WRAPPER] = {encoding = "base64", content = "TUFOSUZF\nU1RfTkVX"}
local serve_file = new_body
local requests = {}
HTTP.Request = function(method, url, opts, cb, tag)
	requests[#requests + 1] = url
	if url:find("latest.json", 1, true) then
		if url:find("raw.githubusercontent", 1, true) then cb({code = 200, response = "MANIFEST_OLD"})
		elseif url:find("api.github.com", 1, true) then cb({code = 200, response = API_WRAPPER})
		elseif url:find("gcore", 1, true) then cb({code = 200, response = "<html>junk</html>"})
		else cb({code = 503}) end
	else
		check("download comes from the manifest's tag", url:find("@dark-carnival-v" .. NEW, 1, true) or url:find("/dark-carnival-v" .. NEW .. "/", 1, true), url)
		cb({code = 200, response = serve_file})
	end
	return true
end
local shown = {}
U.ui = {
	status = {ForceLocalization = function(_, t) shown.status = t end},
	button = {ForceLocalization = function(_, t) shown.button = t end},
	notes = {ToolTip = function(_, t) shown.notes = t end},
	auto = {Get = function() return false end},
}
U.check(true)
check("check: highest version across sources wins (the API's)", U.manifest and U.manifest.version == NEW, U.manifest and U.manifest.version)
local raw_url, api_url
for _, u in ipairs(requests) do
	if u:find("raw.githubusercontent", 1, true) then raw_url = u end
	if u:find("api.github.com", 1, true) then api_url = u end
end
check("check: raw is asked with a cache-busting query", raw_url and raw_url:find("/main/latest%.json%?t=%d+$") ~= nil, raw_url)
check("check: the GitHub contents API is asked", api_url == "https://api.github.com/repos/dntflp/dark-carnival/contents/latest.json?ref=main", api_url)
check("check: raw is asked first", requests[1] == raw_url)
check("check: state available", U.state == "available", U.state)
check("check: menu shows the offer", shown.status and shown.status:find("9.9.9", 1, true) ~= nil, shown.status)
check("check: button says update", shown.button == "Update", shown.button)
check("check: notes in the tooltip", shown.notes and shown.notes:find("Stack & Burst", 1, true) and shown.notes:find("2026-12-10", 1, true), shown.notes)
check("check: auto-install off -> nothing downloaded", FS[PATH] == current)
check("check: manifest remembered (unwrapped)", CONFIG_STORE["dc_updater/manifest"] == "MANIFEST_NEW", CONFIG_STORE["dc_updater/manifest"])
check("action is install", U.action() == "install")
-- a broken download is refused on every mirror and the script is untouched
serve_file = new_body:sub(1, -10)
U.act("install")
check("broken file: refused", U.state == "error" and U.err == "err_file", U.state .. "/" .. tostring(U.err))
check("broken file: script untouched", FS[PATH] == current and FS[PATH .. ".backup"] == nil)
-- same size, different bytes: the checksum catches it
serve_file = new_body:gsub("pad", "pAd", 1)
U.state = "available"
U.install()
check("checksum mismatch: refused", U.state == "error" and FS[PATH] == current)
-- the real file installs, the old one is kept
serve_file = new_body
U.state = "available"
U.install()
check("install: done", U.state == "done", U.state)
check("install: new script in place", FS[PATH] == new_body)
check("install: old script kept as .backup", FS[PATH .. ".backup"] == current)
check("install: no temp file left", FS[PATH .. ".tmp"] == nil)
check("install: button says reload", shown.button == "Reload scripts", shown.button)
-- roll back swaps them, a second roll back returns
U.path = nil -- the file on disk is now the new build; the loaded one still is the old
FS[PATH] = new_body
U.path = PATH
U.rollback()
check("rollback: old script back", FS[PATH] == current and FS[PATH .. ".backup"] == new_body)
check("rollback: status", U.state == "done" and shown.status:find(U.vlabel(DC_VERSION), 1, true) ~= nil, shown.status)
U.state = "idle"
U.rollback()
check("rollback twice: forward again", FS[PATH] == new_body and FS[PATH .. ".backup"] == current)
-- no backup -> a clear error, nothing touched
FS[PATH .. ".backup"] = nil
U.state = "idle"
U.rollback()
check("rollback without backup: error", U.state == "error" and U.err == "no_backup" and FS[PATH] == new_body)
-- the updater never picks a file of another build
U.path = nil
FS[PATH] = build("2.5.4")
U.state = "available"
U.install()
check("install: refuses to overwrite a different build", U.state == "error" and U.err == "err_path" and FS[PATH] == build("2.5.4"))
-- a manifest without size/checksum is not trusted
MOCK_JSON["MANIFEST_BARE"] = {version = "10.0.0"}
U.manifest, U.state = nil, "idle"
HTTP.Request = function(method, url, opts, cb) cb({code = 200, response = "MANIFEST_BARE"}) return true end
U.check(true)
check("manifest without checksum ignored", U.manifest == nil and U.state == "error", U.state)

-- ---------- replay stats: our mirror first, the original as the fallback ----------
local urls = {}
HTTP.Request = function(method, url, opts, cb) urls[#urls + 1] = url cb({code = 404}) return true end
local STATS = __require("assets.dc_stats")
STATS.load_index()
local first_orig
for i, u in ipairs(urls) do if u:find("madonchik123", 1, true) and u:find("index.json", 1, true) then first_orig = first_orig or i end end
check("stats: our mirror is asked first", urls[1] and urls[1]:find("dntflp/dark-carnival", 1, true) ~= nil, urls[1])
check("stats: mirror path layout", urls[1] and (urls[1]:find("/stats/version.txt", 1, true) or urls[1]:find("@stats/version.txt", 1, true)) ~= nil, urls[1])
check("stats: falls back to the original when the mirror fails", first_orig ~= nil)
local idx_urls = {}
for _, u in ipairs(urls) do if u:find("index.json", 1, true) then idx_urls[#idx_urls + 1] = u end end
check("stats: 3 mirror URLs then 3 original URLs for a file", #idx_urls == 6 and idx_urls[1]:find("dntflp", 1, true) and idx_urls[4]:find("madonchik123", 1, true), #idx_urls)

print(string.format("UPDATER TESTS: %d passed, %d failed", passes, fails))
FAILS = (FAILS or 0) + fails
end)()
