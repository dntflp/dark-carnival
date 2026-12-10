#!/usr/bin/env python3
"""Assemble dark_carnival/dark_carnival.lua from dark_carnival/src/.

Umbrella loads a single file, so the sources are glued back together:
  src/header.lua          version, the __require loader, shared globals
  src/assets/<name>.lua   bodies of __loaders["assets.<name>"] (reached with __require)
  src/modules_init.lua    __modules / __add_module
  src/modules/<name>.lua  bodies of the callback modules, in load order
                          (or src/modules/<name>/NN_*.lua: one body split by #region)
  src/suite.lua           merges every module's On* callbacks

    python3 tools/build.py          write the bundle
    python3 tools/build.py --check  fail if the bundle is out of date with src/
"""
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent / "dark_carnival"
SRC = ROOT / "src"
OUT = ROOT / "dark_carnival.lua"

# load order matters: assets before the modules that __require them, modules in callback order
ASSETS = ["dc_menu", "dc_shared", "dc_net", "dc_item_ids", "dc_hero_plan", "dc_threat", "dc_fight", "dc_updater", "dc_stats", "dc_runlog"]
MODULES = ["selfplay", "autoplay", "combo", "sniper", "build", "stats", "updater", "helper"]


def read(path):
    # a directory is one source split into parts (00_*.lua, 01_*.lua, ...): they share a single
    # function scope once glued, so a part can use any local declared in an earlier one
    if path.suffix == ".lua" and not path.exists() and path.with_suffix("").is_dir():
        return "".join(read(p) for p in sorted(path.with_suffix("").glob("*.lua")))
    text = path.read_text(encoding="utf-8")
    if not text.endswith("\n"):
        text += "\n"
    return text


def bundle():
    blocks = [read(SRC / "header.lua")]
    for name in ASSETS:
        blocks.append('__loaders["assets.%s"] = function()\n%send\n' % (name, read(SRC / "assets" / (name + ".lua"))))
    blocks.append(read(SRC / "modules_init.lua"))
    for name in MODULES:
        blocks.append('__add_module("%s", function()\n%send)\n' % (name, read(SRC / "modules" / (name + ".lua"))))
    blocks.append(read(SRC / "suite.lua"))
    return "\n".join(blocks)


def main():
    text = bundle()
    if "--check" in sys.argv:
        if not OUT.exists() or OUT.read_text(encoding="utf-8") != text:
            print("%s is out of date: run python3 tools/build.py" % OUT.relative_to(ROOT.parent))
            return 1
        print("up to date")
        return 0
    OUT.write_text(text, encoding="utf-8", newline="\n")
    print("wrote %s (%d lines)" % (OUT.relative_to(ROOT.parent), text.count("\n")))
    return 0


if __name__ == "__main__":
    sys.exit(main())
