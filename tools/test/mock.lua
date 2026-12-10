-- Stand-in for the Umbrella API so the bundle loads in plain Lua 5.3 (fengari): any field of an API
-- table is a callable stub; menu builders return widgets whose Get() returns the default they were
-- created with. Tests override the functions they actually exercise.
LOGS = {}
local stub_mt = {}
local function new_stub(name) return setmetatable({__name = name}, stub_mt) end
stub_mt.__index = function(t, k) local s = new_stub(rawget(t, "__name") .. "." .. tostring(k)); rawset(t, k, s); return s end
stub_mt.__call = function(self, ...) return nil end
STUB = new_stub
-- widgets returned by menu builders: chainable, Get() -> configurable default
local widget_mt = {}
widget_mt.__index = function(t, k)
	if k == "Get" then return function() return rawget(t, "value") end end
	if k == "List" then return function() return {"en"} end end
	if k == "Find" then return function() return nil end end
	return function(self, ...)
		local w = setmetatable({value = false}, widget_mt)
		if k == "Switch" then w.value = select(2, ...) end
		if k == "Slider" then w.value = select(4, ...) end
		if k == "Combo" then w.value = select(3, ...) or 0 end
		return w
	end
end
local function widget() return setmetatable({value = 0}, widget_mt) end
-- every Menu.Create(tab path..., page, group) is recorded as "page/group", in order
MENU_CREATES = {}
Menu = {Find = function() return nil end, Style = function() return {r = 0, g = 0, b = 0} end,
	Create = function(_, _, _, page, name) MENU_CREATES[#MENU_CREATES + 1] = tostring(page) .. "/" .. tostring(name) return widget() end}
setmetatable(Menu, {__index = function() return function() return widget() end end})
Log = {Write = function(s) LOGS[#LOGS + 1] = s; print("LOG: " .. s) end}
-- Config persists in memory, so code that reads back what it wrote can be tested
CONFIG_STORE = {}
local function cfg_get(c, k, d) local v = CONFIG_STORE[c .. "/" .. k] if v == nil then return d end return v end
local function cfg_set(c, k, v) CONFIG_STORE[c .. "/" .. k] = v end
Config = {ReadInt = cfg_get, ReadString = cfg_get, ReadFloat = cfg_get, WriteInt = cfg_set, WriteString = cfg_set, WriteFloat = cfg_set}
GAME_TIME = 100
GameRules = setmetatable({GetGameTime = function() return GAME_TIME end}, {__index = function() return function() return 0 end end})
Engine = setmetatable({GetCheatDirectory = function() return "C:/umbrella/" end, IsInGame = function() return false end,
	GetLevelNameShort = function() return "dota" end}, {__index = function() return function() end end})
Enum = setmetatable({}, {__index = function(t, k) local s = setmetatable({}, {__index = function(_, kk) return 1 end}); rawset(t, k, s); return s end})
local VMT = {}
VMT.__index = VMT
Vector = function(x, y, z) return setmetatable({x = x or 0, y = y or 0, z = z or 0}, VMT) end
VMT.__sub = function(a, b) return Vector(a.x - b.x, a.y - b.y, a.z - b.z) end
VMT.__add = function(a, b) return Vector(a.x + b.x, a.y + b.y, a.z + b.z) end
function VMT:Length2D() return math.sqrt(self.x * self.x + self.y * self.y) end
function VMT:Length() return math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z) end
for _, n in ipairs({"NPC", "Entity", "NPCs", "Ability", "Players", "Heroes", "Render", "Color", "Vec2", "Input", "GridNav",
	"Panorama", "Player", "Entities", "Hero", "FogOfWar", "PhysicalItems", "Runes", "GC", "Item", "Abilities", "GlobalVars",
	"Modifier", "HTTP", "NetChannel", "CallbacksManager"}) do
	_G[n] = rawget(_G, n) or new_stub(n)
end
Render.LoadFont = function() return 1 end
Color = function() return {} end
Vec2 = function(x, y) return {x = x, y = y} end
-- JSON: tests register the decoded value of each text they serve in MOCK_JSON
MOCK_JSON = {}
package.preload["assets.JSON"] = function() return {decode = function(_, text) return MOCK_JSON[text] or {} end, encode = function() return "{}" end} end
package.preload["protobuf"] = function() return {encodeFromJSON = function() return {binary = "", size = 0} end, decodeToJSON = function() return "{}" end} end

-- fengari has no io: an in-memory file system (FS[path] = contents) behind io.open / os.remove / os.rename
FS = {}
local function mem_file(path, mode)
	local buf = {}
	return {
		read = function(self, what)
			local data = FS[path] or ""
			if type(what) == "number" then return data:sub(1, what) end
			return data
		end,
		write = function(self, s) buf[#buf + 1] = s return self end,
		close = function()
			if mode:find("w", 1, true) then FS[path] = table.concat(buf)
			elseif mode:find("a", 1, true) then FS[path] = (FS[path] or "") .. table.concat(buf) end
		end,
	}
end
io = io or {}
io.open = function(path, mode)
	mode = mode or "r"
	if mode:find("r", 1, true) and FS[path] == nil then return nil, "no such file" end
	return mem_file(path, mode)
end
os.remove = function(path) FS[path] = nil return true end
os.rename = function(a, b) if FS[a] == nil then return nil end FS[b], FS[a] = FS[a], nil return true end
