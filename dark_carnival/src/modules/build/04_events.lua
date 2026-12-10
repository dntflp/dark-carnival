--#region Events
-- shop and dialog open/close arrive as CUserMsg_CustomGameEvent (148): event name + base64 KV blob
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local b64_index = {}
for i = 1, #B64 do b64_index[B64:sub(i, i)] = i - 1 end

local function from_base64(text)
	local out, bits, count = {}, 0, 0
	for ch in text:gmatch("[%w%+/]") do
		bits = bits * 64 + b64_index[ch]
		count = count + 6
		if count >= 8 then
			count = count - 8
			local byte = math.floor(bits / 2 ^ count) % 256
			out[#out + 1] = string.char(byte)
			-- keep only the bits not used yet, or the number grows past float precision
			bits = bits % 2 ^ count
		end
	end
	return table.concat(out)
end

-- "VBKV" | crc32 | body; body = 0x00 name 0x00 | (type, key, value)... | 0x0B
local function read_kv(blob)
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
			local fmt = kind == 2 and "<i4" or "<f"
			out[key] = string.unpack(fmt, blob, pos)
			pos = pos + 4
		else
			break
		end
	end
	return out
end

local B = {} -- forward declaration so net handlers, read_craftable_specials & refresh_shop can access B at runtime
local dialog = nil -- {npc = unit name, entindex, opened}

local function on_custom_event(name, data)
	local hero = Heroes.GetLocal()
	local lp = Players and Players.GetLocal and Players.GetLocal() or nil
	local my_pid = lp and Player and Player.GetPlayerID and Player.GetPlayerID(lp) or nil
	if my_pid ~= nil and data.player_id ~= nil and data.player_id ~= my_pid then return end
	if hero and data.entindex_hero ~= nil and data.entindex_hero ~= Entity.GetIndex(hero) then return end
	if name == "interact_event_npc" then
		local npc_nm = data.event_npc_name or ""
		if npc_nm == SHOPKEEPER and dialog and dialog.npc == SHOPKEEPER and B and B.shop_panel_visible and B.shop_panel_visible() then
			-- Teammate opened shop while OUR shop is already open: keep our visit timestamp so buyer state doesn't reset!
			return
		end
		dialog = {npc = npc_nm, entindex = data.entindex_event_npc, opened = os.clock()}
	elseif name == "interact_event_npc_response" then
		local dismissed = (data.dismiss or 0) == 1 or (data.event_npc_response or 0) == 0
		local non_shop_pick = dialog and dialog.npc ~= SHOPKEEPER and (data.event_npc_response or 0) > 0
		if dismissed or non_shop_pick then
			-- Ignore teammate shop close broadcast while OUR ShopIsOpen panel is still actively visible!
			if dialog and dialog.npc == SHOPKEEPER and B and B.shop_panel_visible and B.shop_panel_visible() then
				return
			end
			-- Clear immediately so souvenir/NPC hints vanish right after clicking an option;
			-- multi-step NPCs re-attach automatically via recover_dialog() if EventDialogActive stays set.
			dialog = nil
			Config.WriteString("dc_shared", "npc_pick", "")
		end
	end
end

function build.OnPostReceivedNetMessage(msg)
	if msg.message_id ~= 148 then return end
	local js = protobuf.decodeToJSONfromObject(msg.msg_object)
	local name = js:match('"event_name":%s*"([^"]*)"')
	if name == "on_affix_socket_changed" then
		if B then
			local now = os.clock()
			B.socket_changed_at = now
			B.sockets_full_sig = nil
			if B.pending_loose_move then
				B.pending_loose_move.acked = true
				B.loose_next = math.min(B.loose_next or (now + 0.18), now + 0.18)
			end
		end
		return
	end
	if name ~= "interact_event_npc" and name ~= "interact_event_npc_response" then return end
	local data64 = js:match('"data":%s*"([^"]*)"')
	local kv = data64 and read_kv(from_base64(data64)) or {}
	on_custom_event(name, kv)
end
--#endregion

