-- One handler per callback name, calling each module's in turn.
local suite = {}
local __names = {}
for _, m in ipairs(__modules) do
	for key, value in pairs(m[2]) do
		if type(value) == "function" and key:sub(1, 2) == "On" then __names[key] = true end
	end
end
local __err_at = {}
for name in pairs(__names) do
	local handlers = {}
	for _, m in ipairs(__modules) do
		if type(m[2][name]) == "function" then handlers[#handlers + 1] = {m[1], m[2][name]} end
	end
	suite[name] = function(...)
		__world.gen = __world.gen + 1
		local result
		for _, pair in ipairs(handlers) do
			local ok, r = pcall(pair[2], ...)
			if not ok then
				local key = pair[1] .. "." .. name
				local t = os.clock()
				if t >= (__err_at[key] or 0) then
					__err_at[key] = t + 5
					Log.Write("[DarkCarnival] Error in " .. key .. ": " .. tostring(r))
				end
			elseif r == false then
				result = false
			end
		end
		return result
	end
end

return suite
