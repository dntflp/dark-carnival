#!/usr/bin/env python3
"""Replay stats from madonchik123/dc-build-brain: mirror them, and turn them into hero plans.

    python3 tools/sync_stats.py --mirror DIR   copy version.txt + game/index.json + game/heroes/*.json
                                               into DIR (the layout dc_stats reads); prints "unchanged"
                                               and touches nothing when the version is the same
    python3 tools/sync_stats.py --plan         regenerate dark_carnival/src/assets/dc_hero_plan.lua
    python3 tools/sync_stats.py --plan --diff  ...and show what changed per hero

The mirror lives on the `stats` branch of this repo (kept fresh by .github/workflows/sync-stats.yml)
and is the first place the script downloads from; the original repo stays as the fallback.

A hero plan is the endgame build the shop and self-play aim for. From the all-difficulty stats:
  items      finished items (a component is skipped only when this hero usually upgrades it: some item
             built from it is bought at least half as often) bought by enough players
             (n >= MIN_SHARE of the hero's games) that win clearly more often than the hero does on
             average (wr >= hero wr + WR_EDGE); ranked by the extra wins they bring, n * (wr - hero wr);
             one pair of boots at most, first; MAX_ITEMS in all
  abilities  kept from the current plan: the first one is the hero's key spell (its augments weigh
             most) and was picked by hand - often the ultimate, which no skill order puts first.
             For a new hero: skill_order, first point of each spell, talents dropped
  attacker   kept from the current plan; for a new hero: most of its items are attack items (e = "a")
"""
import json
import re
import sys
import urllib.request
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
PLAN = REPO_ROOT / "dark_carnival" / "src" / "assets" / "dc_hero_plan.lua"
ITEM_DATA = REPO_ROOT / "dark_carnival" / "src" / "modules" / "build" / "03_data.lua"
SOURCE = "https://raw.githubusercontent.com/madonchik123/dc-build-brain/dc-brain-data/"

MIN_GAMES = 300     # heroes with fewer all-difficulty games keep their current plan (or get none)
MIN_SHARE = 0.03    # an item needs this share of the hero's games
WR_EDGE = 0.04      # ...and this much above the hero's own win rate
MAX_ITEMS = 10
MAX_ABILITIES = 4
# hand-made calls the stats can't make
OVERRIDES = {
    # Largo plays with basic spells only (Frogstomp, Croak of Genius, Catchy Lick): his song inputs
    # are driven by fight.largo_step, not by the ability priority list
    "largo": {"abilities": ["frogstomp", "croak_of_genius", "catchy_lick"]},
}


def get(url, binary=False):
    with urllib.request.urlopen(url, timeout=30) as r:
        data = r.read()
    return data if binary else data.decode("utf-8")


#region Mirror
def heroes_in(index):
    names = set()
    for rows in (index.get("tiers") or {}).values():
        for row in rows:
            if isinstance(row, dict) and str(row.get("hero", "")).startswith("npc_dota_hero_"):
                names.add(row["hero"][len("npc_dota_hero_"):])
    return sorted(names)


def mirror(out):
    out = Path(out)
    version = get(SOURCE + "version.txt").strip()
    if not version or len(version) > 64:
        sys.exit("sync_stats: bad version.txt")
    have = (out / "version.txt").read_text().strip() if (out / "version.txt").exists() else None
    if have == version and "--force" not in sys.argv:
        print("unchanged", version)
        return 0
    # download everything first and check it parses: never publish half a batch
    files = {"game/index.json": get(SOURCE + "game/index.json", binary=True)}
    index = json.loads(files["game/index.json"])
    for hero in heroes_in(index):
        path = "game/heroes/%s.json" % hero
        files[path] = get(SOURCE + path, binary=True)
        json.loads(files[path])
    for path, body in files.items():
        target = out / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(body)
    (out / "version.txt").write_text(version + "\n")
    print("updated %s -> %s (%d files, %d matches)" % (have, version, len(files), index.get("matches", 0)))
    return 0
#endregion


#region Plans
def item_data():
    """name -> {parts, boots, e} from the build helper's item table"""
    items = {}
    for line in ITEM_DATA.read_text(encoding="utf-8").splitlines():
        m = re.match(r"\s*(item_[a-z0-9_]+) = \{(.*)\},?\s*$", line)
        if not m:
            continue
        body = m.group(2)
        parts = re.search(r"parts = \{([^}]*)\}", body)
        e = re.search(r'\be = "(\w)"', body)
        items[m.group(1)] = {
            "parts": re.findall(r'"(item_[a-z0-9_]+)"', parts.group(1)) if parts else [],
            "boots": "boots = true" in body,
            "e": e.group(1) if e else None,
        }
    return items


def read_plans():
    """the current plan file: hero -> (line, {items, abilities, attacker})"""
    plans = {}
    for line in PLAN.read_text(encoding="utf-8").splitlines():
        m = re.match(r"\t([a-z0-9_]+) = \{items = \{(.*?)\}, abilities = \{(.*?)\}(, attacker = true)?\},?\s*$", line)
        if m:
            plans[m.group(1)] = {
                "items": re.findall(r'"([^"]+)"', m.group(2)),
                "abilities": re.findall(r'"([^"]+)"', m.group(3)),
                "attacker": bool(m.group(4)),
            }
    return plans


def plan_for(hero, stats, data, parents, current):
    a = stats["by_difficulty"]["all"]
    games, base = a["games"], a["wr"]
    bought = {it["item"]: it["n"] for it in a.get("items") or []}
    # Aghanim's Scepter is a part of the rarely built Scepter 2: a component only counts as one
    # when this hero actually goes on to the bigger item
    components = {x for x, ps in parents.items() if any(bought.get(p, 0) >= 0.5 * bought.get(x, 1e18) for p in ps)}
    picks = []
    for it in a.get("items") or []:
        name, n, wr = it["item"], it["n"], it["wr"]
        if name.startswith("item_dark_carnival_") or name.startswith("item_recipe_") or name in components:
            continue
        if n < MIN_SHARE * games or wr < base + WR_EDGE:
            continue
        picks.append((n * (wr - base), name))
    picks.sort(reverse=True)
    boots = [name for _, name in picks if data.get(name, {}).get("boots")]
    items = ([boots[0]] if boots else []) + [name for _, name in picks if not data.get(name, {}).get("boots")]
    items = items[:MAX_ITEMS]
    abilities = []
    prefix = hero + "_"
    for ab in a.get("skill_order") or []:
        if ab.startswith("special_bonus"):
            continue
        short = re.sub(r"_dc$", "", ab)
        short = short[len(prefix):] if short.startswith(prefix) else short
        if short not in abilities:
            abilities.append(short)
    abilities = abilities[:MAX_ABILITIES]
    if current:
        abilities = current["abilities"]
        attacker = current["attacker"]
    else:
        kinds = [data.get(name, {}).get("e") for name in items]
        attacker = kinds.count("a") > kinds.count("s")
    plan = {"items": items, "abilities": abilities, "attacker": attacker}
    plan.update(OVERRIDES.get(hero, {}))
    return plan, games


def lua_line(hero, plan):
    q = lambda xs: ", ".join('"%s"' % x for x in xs)
    return "\t%s = {items = {%s}, abilities = {%s}%s}," % (
        hero, q(plan["items"]), q(plan["abilities"]), ", attacker = true" if plan["attacker"] else "")


def regenerate(show_diff):
    index = json.loads(get(SOURCE + "game/index.json"))
    data = item_data()
    parents = {}
    for name, d in data.items():
        for part in d["parts"]:
            parents.setdefault(part, []).append(name)
    current = read_plans()
    heroes = sorted(set(heroes_in(index)) | set(current))
    lines, kept, made = [], 0, 0
    for hero in heroes:
        try:
            stats = json.loads(get(SOURCE + "game/heroes/%s.json" % hero))
            plan, games = plan_for(hero, stats, data, parents, current.get(hero))
        except Exception as e:  # no stats for this hero any more: keep what we had
            plan, games = None, 0
            print("  %s: no stats (%s)" % (hero, e))
        if plan is None or games < MIN_GAMES or len(plan["items"]) < 4:
            if hero in current:
                lines.append(lua_line(hero, current[hero]))
                kept += 1
            continue
        made += 1
        lines.append(lua_line(hero, plan))
        if show_diff:
            old = current.get(hero)
            if not old:
                print("+ %s (%d games): %s" % (hero, games, ", ".join(plan["items"])))
            elif old["items"] != plan["items"] or old["abilities"] != plan["abilities"]:
                gone = [x for x in old["items"] if x not in plan["items"]]
                new = [x for x in plan["items"] if x not in old["items"]]
                print("~ %s (%d games): +%s -%s%s" % (hero, games, ",".join(new) or "0", ",".join(gone) or "0",
                      "" if old["abilities"] == plan["abilities"] else " abilities " + ",".join(plan["abilities"])))
    header = ("-- hero plans: winning endgame builds from madonchik123/dc-build-brain (%d matches, stats of %s).\n"
              "-- Generated by tools/sync_stats.py --plan; edit OVERRIDES there, not this file.\n"
              % (index.get("matches", 0), str(index.get("generated", "?"))[:10]))
    PLAN.write_text(header + "local HERO_PLAN = {\n" + "\n".join(lines) + "\n}\nreturn HERO_PLAN\n", encoding="utf-8")
    print("plans: %d from stats, %d kept as they were -> %s" % (made, kept, PLAN.relative_to(REPO_ROOT)))
    return 0
#endregion


def main():
    if "--mirror" in sys.argv:
        i = sys.argv.index("--mirror")
        if i + 1 >= len(sys.argv):
            sys.exit("usage: sync_stats.py --mirror DIR")
        return mirror(sys.argv[i + 1])
    if "--plan" in sys.argv:
        return regenerate("--diff" in sys.argv)
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main())
