local __modules = {}

-- Each module loads on its own: one that fails (a missing dependency, a renamed API) is
-- logged and left out, instead of taking the whole script down with it.
local function __add_module(name, build)
	local ok, m = pcall(build)
	if ok and type(m) == "table" then
		__modules[#__modules + 1] = {name, m}
	else
		local why = ok and ("returned " .. type(m)) or tostring(m)
		if Log and Log.Write then Log.Write("[DarkCarnival] Module '" .. name .. "' failed to load and is disabled: " .. why) end
	end
end
