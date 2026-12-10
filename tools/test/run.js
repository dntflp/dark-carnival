// Runs the bundle in a real Lua 5.3 VM (fengari) against mock.lua:
//   1. it compiles (Lua's own limits: 200 locals, 255 upvalues per function)
//   2. it loads: every module builds, no "failed to load" in the log
//   3. threat_test / updater_test: run after the header + assets, with their locals in scope
//   4. selfplay_test: injected into the self-play module, with all of its locals in scope
// usage: node run.js [path/to/dark_carnival.lua]     (npm install once)
const {lua, lauxlib, lualib, to_luastring} = require("fengari");
const fs = require("fs");
const path = require("path");
const here = (f) => fs.readFileSync(path.join(__dirname, f), "utf8");
const bundlePath = process.argv[2] || path.join(__dirname, "../../dark_carnival/dark_carnival.lua");
const bundle = fs.readFileSync(bundlePath, "utf8");
let failed = 0;

function vm() {
  const L = lauxlib.luaL_newstate();
  lualib.luaL_openlibs(L);
  exec(L, here("mock.lua"), "@mock.lua");
  return L;
}
function exec(L, src, name) {
  if (lauxlib.luaL_loadbuffer(L, Buffer.from(src), null, to_luastring(name)) !== 0) throw new Error(lua.lua_tojsstring(L, -1));
  if (lua.lua_pcall(L, 0, 1, 0) !== 0) throw new Error(lua.lua_tojsstring(L, -1));
}
function global_number(L, name) {
  lua.lua_getglobal(L, to_luastring(name));
  const n = lua.lua_tonumber(L, -1);
  lua.lua_pop(L, 1);
  return n || 0;
}
function step(title, fn) {
  try { fn(); } catch (e) { failed++; console.log("FAIL: " + title + ": " + e.message); }
}

step("compile", () => {
  const L = lauxlib.luaL_newstate();
  if (lauxlib.luaL_loadbuffer(L, Buffer.from(bundle), null, to_luastring("@dark_carnival.lua")) !== 0)
    throw new Error(lua.lua_tojsstring(L, -1));
  console.log("compile: ok");
});

step("load", () => {
  const L = vm();
  exec(L, bundle, "@dark_carnival.lua");
  exec(L, `local n = 0 for _, l in ipairs(LOGS) do if l:find("failed to load", 1, true) then print(l) n = n + 1 end end
    return n`, "@check");
  const bad = lua.lua_tonumber(L, -1);
  if (bad > 0) throw new Error(bad + " module(s) failed to load");
  console.log("load: all modules built");
});

const assets = bundle.slice(0, bundle.indexOf("\nlocal __modules = {}\n"));
for (const t of ["threat_test.lua", "updater_test.lua"]) {
  step(t, () => {
    const L = vm();
    exec(L, assets + "\n" + here(t), "@" + t);
    failed += global_number(L, "FAILS");
  });
}

step("selfplay_test.lua", () => {
  const marker = "\nreturn selfplay\nend)\n";
  if (bundle.indexOf(marker) < 0) throw new Error("self-play module end not found");
  const src = bundle.replace(marker, "\n" + here("selfplay_test.lua") + marker)
    .replace("local ok, m = pcall(build)", "local ok, m = pcall(build); if not ok then error(m) end");
  const L = vm();
  exec(L, src, "@dark_carnival.lua");
  failed += global_number(L, "FAILS");
});

console.log(failed ? "FAILED: " + failed : "ALL TESTS PASSED");
process.exit(failed ? 1 : 0);
