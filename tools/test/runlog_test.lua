-- appended after the header + assets of the bundle
;(function()
local fails, passes = 0, 0
local function check(name, cond, extra)
	if cond then passes = passes + 1 else fails = fails + 1; print("FAIL: " .. name .. (extra ~= nil and (" -- " .. tostring(extra)) or "")) end
end
local CLOCK = 1000
os.clock = function() return CLOCK end
local RL = __require("assets.dc_runlog")
local E = RL.encode

-- ---------- JSON encoder ----------
check("encode string escapes", E('a"b\\c\nd\te\1') == '"a\\"b\\\\c\\nd\\te\\u0001"', E('a"b\\c\nd\te\1'))
check("encode utf-8 passes through", E("Стак") == '"Стак"')
check("encode integer", E(42) == "42" and E(-7) == "-7" and E(3.0) == "3")
check("encode float", E(0.25) == "0.25" and E(-1.5) == "-1.5", E(0.25))
check("encode tiny float stays valid JSON", E(0.00001) == "0.0", E(0.00001))
check("encode nan/inf -> null", E(0 / 0) == "null" and E(math.huge) == "null" and E(-math.huge) == "null")
check("encode booleans and nil", E(true) == "true" and E(false) == "false" and E(nil) == "null")
check("encode array", E({1, "a", false}) == '[1,"a",false]')
check("encode object with sorted keys", E({t = "x", gt = 1.5, a = {b = 2}}) == '{"a":{"b":2},"gt":1.5,"t":"x"}', E({t = "x", gt = 1.5, a = {b = 2}}))
check("encode empty table", E({}) == "{}")
check("encode functions -> null", E({f = print}) == '{"f":null}')

check("clip keeps short text", RL.clip("abc", 10) == "abc")
check("clip never cuts a Cyrillic letter", RL.clip("МАКСИМУМ", 5) == "МА", RL.clip("МАКСИМУМ", 5))
check("clip at a character boundary", RL.clip("МАКСИМУМ", 4) == "МА")
check("clip a 3-byte character", RL.clip("a€b", 3) == "a", RL.clip("a€b", 3))

-- ---------- recording ----------
local dir = RL.dir
check("files go next to the stats cache", dir == "C:/umbrella\\assets\\data\\", dir)
RL.enabled = function() return false end
RL.begin({hero = "npc_dota_hero_venomancer"})
check("switched off: nothing recorded", not RL.active())
RL.enabled = function() return true end
GAME_TIME = 100
RL.begin({hero = "npc_dota_hero_venomancer", version = "0.1.0-beta.3"})
check("match started", RL.active())
local files = {}
for line in (CONFIG_STORE["dc_runlog/files"] or ""):gmatch("[^\n]+") do files[#files + 1] = line end
local name = files[#files]
check("file name", name and name:match("^dc_run_.+_%x%x%x%x%.jsonl$") ~= nil, name)
check("buffered, not written yet", FS[dir .. name] == nil)
RL.event("stage", {enc = "boss_x", round = 3})
for i = 1, 30 do
	GAME_TIME = GAME_TIME + 0.25
	RL.snapshot({hp = 1 - i / 40, task = "fight"})
end
RL.death({enc = "boss_x", round = 3})
local text = FS[dir .. name] or ""
local lines = {}
for l in text:gmatch("[^\n]+") do lines[#lines + 1] = l end
check("death flushes the file", #lines == 3, #lines)
check("match_start first, with install id", lines[1] and lines[1]:find('"t":"match_start"', 1, true) and lines[1]:find('"install":"%x+"') ~= nil, lines[1])
check("events carry game time", lines[2] and lines[2]:find('"gt":100', 1, true) ~= nil, lines[2])
local box_n = select(2, (lines[3] or ""):gsub('"task":"fight"', ""))
check("black box holds the last 10 s (20 snapshots at 0.5 s)", box_n == 15 or box_n == 20, box_n)
local gts = {}
for g in (lines[3] or ""):gmatch('"gt":([%d%.]+),"hp"') do gts[#gts + 1] = tonumber(g) end
local spaced = #gts > 1
for i = 2, #gts do if math.abs(gts[i] - gts[i - 1] - 0.5) > 0.051 then spaced = false end end
check("black box snapshots are 0.5 s apart", spaced, table.concat(gts, ","))
RL.event("buy", {item = "item_wind_waker"})
CLOCK = CLOCK + 11
RL.tick()
check("periodic flush after 10 s", (FS[dir .. name] or ""):find("item_wind_waker", 1, true) ~= nil)
RL.finish({round = 7, won = true})
check("finished", not RL.active())
check("match_end written", (FS[dir .. name] or ""):find('"t":"match_end"', 1, true) ~= nil)
check("queued for upload", (CONFIG_STORE["dc_runlog/queue"] or ""):find(name, 1, true) ~= nil)
-- every line parses as one flat JSON object start..end
local ok_lines = true
for l in (FS[dir .. name] or ""):gmatch("[^\n]+") do if not (l:sub(1, 1) == "{" and l:sub(-1) == "}") then ok_lines = false end end
check("one JSON object per line", ok_lines)

-- ---------- upload ----------
local sent = {}
local answer = 201
HTTP.Request = function(method, url, opts, cb) sent[#sent + 1] = {method = method, url = url, opts = opts} cb({code = answer, response = "{}"}) return true end
RL.tick()
check("no endpoint file: nothing sent", #sent == 0)
FS[dir .. "dc_runs_endpoint.txt"] = "  http://192.168.2.51:8797/ \n"
check("endpoint read and trimmed", RL.endpoint() == "http://192.168.2.51:8797", RL.endpoint())
answer = 503
RL.tick()
check("POST to /runs", sent[1] and sent[1].method == "POST" and sent[1].url == "http://192.168.2.51:8797/runs", sent[1] and sent[1].url)
check("body is the file, in both fields", sent[1] and sent[1].opts.data == FS[dir .. name] and sent[1].opts.body == sent[1].opts.data)
check("install id header", sent[1] and tostring(sent[1].opts.headers["X-Install-Id"]):match("^%x+$") ~= nil and #sent[1].opts.headers["X-Install-Id"] == 16)
check("server error: stays queued", (CONFIG_STORE["dc_runlog/queue"] or ""):find(name, 1, true) ~= nil)
RL.tick()
check("server error: waits before retrying", #sent == 1, #sent)
CLOCK = CLOCK + 301
answer = 201
RL.tick()
check("retried after 5 min", #sent == 2, #sent)
check("sent: removed from the queue", (CONFIG_STORE["dc_runlog/queue"] or "") == "", CONFIG_STORE["dc_runlog/queue"])
check("sent: status shown", RL.status and RL.status:find("sent", 1, true) ~= nil, RL.status)
-- a log the server refuses as broken is dropped, not retried forever
RL.begin({hero = "h"})
RL.finish({})
answer = 400
RL.tick()
check("400: dropped from the queue", (CONFIG_STORE["dc_runlog/queue"] or "") == "")
-- test button
answer = 201
RL.probe()
check("probe: posts a probe event", sent[#sent].opts.data:find('"t":"probe"', 1, true) ~= nil)
check("probe: shows the answer", RL.status and RL.status:find("HTTP 201", 1, true) ~= nil, RL.status)
FS[dir .. "dc_runs_endpoint.txt"] = nil
local n_sent = #sent
RL.probe()
check("probe without the file creates it (full path in the status)", FS[dir .. "dc_runs_endpoint.txt"] ~= nil
	and RL.status and RL.status:find(dir .. "dc_runs_endpoint.txt", 1, true) ~= nil, RL.status)
check("probe without the file sends nothing", #sent == n_sent)
local tpl = FS[dir .. "dc_runs_endpoint.txt"] or ""
check("template explains itself, every line a comment", tpl:find("http://192.168.2.51:8797", 1, true) and not tpl:find("\n[^#]"), tpl)
check("the example in the template is not taken as the address", RL.endpoint() == nil and select(2, RL.endpoint()) == "no_url")
RL.probe()
check("second press: says the address is missing, keeps the file", RL.status and RL.status:find("http://192.168.2.51:8797", 1, true) ~= nil and FS[dir .. "dc_runs_endpoint.txt"] == tpl, RL.status)
FS[dir .. "dc_runs_endpoint.txt"] = tpl .. "http://10.0.0.5:8797\n"
check("address under the comments is read", RL.endpoint() == "http://10.0.0.5:8797", RL.endpoint())
FS[dir .. "dc_runs_endpoint.txt"] = nil
-- files the way Windows makes them
FS[dir .. "dc_runs_endpoint.txt"] = "\239\187\191http://192.168.2.51:8797\r\n"
check("endpoint: UTF-8 BOM (Notepad)", RL.endpoint() == "http://192.168.2.51:8797", RL.endpoint())
FS[dir .. "dc_runs_endpoint.txt"] = "\255\254h\0t\0t\0p\0:\0/\0/\0001\0.\0002\0:\0008\0\r\0\n\0"
check("endpoint: UTF-16 LE (Notepad 'Unicode')", RL.endpoint() == "http://1.2:8", RL.endpoint())
FS[dir .. "dc_runs_endpoint.txt"] = nil
FS[dir .. "dc_runs_endpoint.txt.txt"] = "http://192.168.2.51:8797"
check("endpoint: hidden-extension .txt.txt", RL.endpoint() == "http://192.168.2.51:8797", RL.endpoint())
FS[dir .. "dc_runs_endpoint.txt.txt"] = nil
FS[dir .. "dc_runs_endpoint.txt"] = "192.168.2.51:8797"
local u, why, path = RL.endpoint()
check("endpoint: no http:// -> says the file has no address", u == nil and why == "no_url" and path == dir .. "dc_runs_endpoint.txt", why)
RL.probe()
check("probe: no-address message", RL.status and RL.status:find("http://192.168.2.51:8797", 1, true) ~= nil, RL.status)
FS[dir .. "dc_runs_endpoint.txt"] = nil

-- ---------- rotation: the last 30 files ----------
for i = 1, 35 do RL.begin({n = i}) RL.finish({}) end
local listed = 0
for _ in (CONFIG_STORE["dc_runlog/files"] or ""):gmatch("[^\n]+") do listed = listed + 1 end
local on_disk = 0
for k in pairs(FS) do if k:find("dc_run_", 1, true) then on_disk = on_disk + 1 end end
check("rotation keeps 30 listed", listed == 30, listed)
check("rotation deletes older files", on_disk <= 30, on_disk)

-- ---------- damage taken ----------
RL.begin({hero = "hurt_test"})
GAME_TIME = 5000
RL.hurt("primal_beast/onslaught", 600)
RL.hurt("creep_melee", 100)
GAME_TIME = 5015
RL.hurt("primal_beast/trample", 300)
RL.hurt("creep_melee", 50)
RL.hurt("creep_melee", 0)
RL.death({enc = "x"})
local hname
for l in (CONFIG_STORE["dc_runlog/files"] or ""):gmatch("[^\n]+") do hname = l end
local htext = FS[dir .. hname] or ""
check("death: damage of the last 10 s only", htext:find('"src":"primal_beast/trample"', 1, true) and not htext:find("onslaught", 1, true), htext:sub(-300))
local stage = RL.take_hurt(8)
check("stage damage: totals, biggest first", stage[1] and stage[1].src == "primal_beast/onslaught" and stage[1].dmg == 600 and #stage == 3, stage[1] and stage[1].src)
check("stage damage: reset after taking", #RL.take_hurt(8) == 0)
RL.finish({})

-- ---------- a match that never ended (crash, Dota closed, scripts reloaded) ----------
CONFIG_STORE["dc_runlog/queue"] = ""
RL.begin({hero = "crash_test"})
local cname = CONFIG_STORE["dc_runlog/open"]
check("open match remembered", cname and cname:find("dc_run_", 1, true) == 1, cname)
RL.event("stage", {enc = "x"})
CLOCK = CLOCK + 11
RL.tick() -- flushed, then the process dies: no finish
local RL2 = __loaders["assets.dc_runlog"]() -- what loading the script again does
check("recovered: queued for upload", (CONFIG_STORE["dc_runlog/queue"] or ""):find(cname, 1, true) ~= nil, CONFIG_STORE["dc_runlog/queue"])
check("recovered: closed as interrupted", (FS[dir .. cname] or ""):find('"reason":"interrupted"', 1, true) ~= nil)
check("recovered: events before the crash kept", (FS[dir .. cname] or ""):find('"t":"stage"', 1, true) ~= nil)
check("recovered: not open any more", CONFIG_STORE["dc_runlog/open"] == "")
__loaders["assets.dc_runlog"]()
local count = select(2, (CONFIG_STORE["dc_runlog/queue"] or ""):gsub(cname, ""))
check("a second load doesn't queue it twice", count == 1, count)
RL2.begin({hero = "next"})
RL2.finish({})
check("a normal finish clears the open mark", CONFIG_STORE["dc_runlog/open"] == "")

print(string.format("RUNLOG TESTS: %d passed, %d failed", passes, fails))
FAILS = (FAILS or 0) + fails
end)()
