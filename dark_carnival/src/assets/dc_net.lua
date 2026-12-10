-- Dark Carnival custom game events, both ways.
-- The event HUD talks to the server with CClientMsg_CustomGameEvent (280) and the server answers
-- with CUserMsg_CustomGameEvent (148). Both carry an event name and a base64 binary KV blob:
--   "VBKV" | crc32(body) little-endian | body
--   body  = 0x00 event_name 0x00 | field... | 0x0B 0x0B
--   field = type (1 string, 2 int32, 3 float32) | name 0x00 | value
-- no bit library in the runtime, so the CRC is plain arithmetic
local net = {}

local protobuf = __require("protobuf")

--#region Base64
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local b64_index = {}
for i = 1, #B64 do b64_index[B64:sub(i, i)] = i - 1 end

---@param text string
---@return string
function net.from_base64(text)
	local out, bits, count = {}, 0, 0
	for ch in text:gmatch("[%w%+/]") do
		bits = bits * 64 + b64_index[ch]
		count = count + 6
		if count >= 8 then
			count = count - 8
			out[#out + 1] = string.char(math.floor(bits / 2 ^ count) % 256)
			-- drop the bits already used, or the number outgrows float precision
			bits = bits % 2 ^ count
		end
	end
	return table.concat(out)
end

---@param blob string
---@return string
function net.to_base64(blob)
	local out = {}
	for i = 1, #blob, 3 do
		local a, b, c = blob:byte(i, i + 2)
		local n = a * 65536 + (b or 0) * 256 + (c or 0)
		local q1, q2 = math.floor(n / 262144) % 64, math.floor(n / 4096) % 64
		local q3, q4 = math.floor(n / 64) % 64, n % 64
		out[#out + 1] = B64:sub(q1 + 1, q1 + 1) .. B64:sub(q2 + 1, q2 + 1)
			.. (b and B64:sub(q3 + 1, q3 + 1) or "=") .. (c and B64:sub(q4 + 1, q4 + 1) or "=")
	end
	return table.concat(out)
end
--#endregion

--#region CRC32
local function xor(a, b)
	local out, bit = 0, 1
	while a > 0 or b > 0 do
		if a % 2 ~= b % 2 then out = out + bit end
		a, b, bit = math.floor(a / 2), math.floor(b / 2), bit * 2
	end
	return out
end

local crc_table
local function build_table()
	crc_table = {}
	for i = 0, 255 do
		local c = i
		for _ = 1, 8 do
			if c % 2 == 1 then
				c = xor(math.floor(c / 2), 0xEDB88320)
			else
				c = math.floor(c / 2)
			end
		end
		crc_table[i] = c
	end
end

---@param data string
---@return integer
function net.crc32(data)
	if not crc_table then build_table() end
	local crc = 0xFFFFFFFF
	for i = 1, #data do
		local index = xor(crc % 256, data:byte(i))
		crc = xor(math.floor(crc / 256), crc_table[index])
	end
	return xor(crc, 0xFFFFFFFF)
end
--#endregion

--#region KV
-- fields: list of {name, value}; whole numbers go as int32, others as float32, strings as strings
---@param name string
---@param fields table[]
---@return string
function net.encode(name, fields)
	local parts = {"\0", name, "\0"}
	for _, f in ipairs(fields) do
		local key, value = f[1], f[2]
		if type(value) == "string" then
			parts[#parts + 1] = "\1" .. key .. "\0" .. value .. "\0"
		elseif math.type(value) == "integer" or value == math.floor(value) then
			parts[#parts + 1] = "\2" .. key .. "\0" .. string.pack("<i4", math.floor(value))
		else
			parts[#parts + 1] = "\3" .. key .. "\0" .. string.pack("<f", value)
		end
	end
	parts[#parts + 1] = "\11\11"
	local body = table.concat(parts)
	return "VBKV" .. string.pack("<I4", net.crc32(body)) .. body
end

---@param blob string
---@return table|nil
function net.read_kv(blob)
	if blob:sub(1, 4) ~= "VBKV" then return nil end
	local pos = 9
	local function cstring()
		local stop = blob:find("\0", pos, true)
		if not stop then return nil end
		local s = blob:sub(pos, stop - 1)
		pos = stop + 1
		return s
	end
	if blob:byte(pos) ~= 0 then return nil end
	pos = pos + 1
	cstring()
	local out = {}
	while pos <= #blob do
		local kind = blob:byte(pos)
		pos = pos + 1
		if kind == 8 or kind == 11 then break end
		local key = cstring()
		if not key then break end
		if kind == 1 then
			out[key] = cstring()
		elseif kind == 2 or kind == 3 then
			out[key] = string.unpack(kind == 2 and "<i4" or "<f", blob, pos)
			pos = pos + 4
		else
			break
		end
	end
	return out
end
--#endregion

--#region Send and receive
---@param name string
---@param fields table[]
function net.send(name, fields)
	local data = net.to_base64(net.encode(name, fields))
	NetChannel.SendNetMessage("CClientMsg_CustomGameEvent", '{"event_name":"' .. name .. '","data":"' .. data .. '"}')
end

-- Call from OnPostReceivedNetMessage; returns the event name and its fields for message 148.
---@return string|nil name, table|nil data
function net.parse(msg)
	if msg.message_id ~= 148 then return nil end
	local js = protobuf.decodeToJSONfromObject(msg.msg_object)
	local name = js:match('"event_name":%s*"([^"]*)"')
	if not name then return nil end
	local data64 = js:match('"data":%s*"([^"]*)"')
	return name, data64 and net.read_kv(net.from_base64(data64)) or {}
end

---@param option integer
---@param npc integer entity index
function net.pick_option(option, npc)
	net.send("dark_carnival_pick_event_option", {{"event_option_id", option}, {"event_npc_entindex", npc}})
end

-- Parse DOTA_UM_ChatEvent (466) from OnPostReceivedNetMessage; returns numeric or string DOTA_CHAT_MESSAGE type.
---@return integer|string|nil
function net.parse_chat_event(msg)
	if not msg or msg.message_id ~= 466 or not msg.msg_object then return nil end
	local ok, js = pcall(protobuf.decodeToJSONfromObject, msg.msg_object)
	if not (ok and type(js) == "string") then return nil end
	local tnum = tonumber(js:match('"type"%s*:%s*(%-?%d+)'))
	if tnum then return tnum end
	return js:match('"type"%s*:%s*"([^"]+)"')
end
--#endregion

return net
