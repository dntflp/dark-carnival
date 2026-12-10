#!/usr/bin/env python3
"""Turn Dark Carnival run logs into a report (markdown on stdout).

    python3 tools/analyze_runs.py                         every *.jsonl under runs/
    python3 tools/analyze_runs.py --pull root@192.168.2.51   first copy the receiver's logs into runs/
    python3 tools/analyze_runs.py path/or/file ...        other places
    --since 2026-12-10                                     only runs from that day on (by folder/file date)

runs/ is git-ignored: logs stay on this machine. Event types: see dark_carnival/src/assets/dc_runlog.lua.
"""
import json
import subprocess
import sys
from collections import Counter, defaultdict
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
RUNS = REPO_ROOT / "runs"
PROFILES = {0: "Careful", 1: "Balanced", 2: "Farm"}


def load(paths, since):
    runs = []
    files = []
    seen = set()
    for p in paths:
        p = Path(p)
        files += sorted(p.rglob("*.jsonl")) if p.is_dir() else [p]
    for f in files:
        if since and since.replace("-", "") > "".join(ch for ch in (f.parent.name + f.name) if ch.isdigit())[:8]:
            continue
        events = []
        for line in f.read_text(encoding="utf-8", errors="replace").splitlines():
            try:
                ev = json.loads(line)
            except ValueError:
                continue
            if isinstance(ev, dict) and isinstance(ev.get("t"), str):
                events.append(ev)
        first = json.dumps(events[0], sort_keys=True) if events else ""
        if any(e["t"] != "probe" for e in events) and first not in seen:
            seen.add(first)  # the same match sent twice (by hand and by the script) counts once
            runs.append({"file": f, "events": events})
    return runs


def first(events, t):
    return next((e for e in events if e["t"] == t), None)


def table(rows, head):
    out = ["| " + " | ".join(head) + " |", "|" + "---|" * len(head)]
    out += ["| " + " | ".join(str(c) for c in r) + " |" for r in rows]
    return "\n".join(out)


def top(counter, n=10):
    return [(k, v) for k, v in counter.most_common(n)]


def pct(a, b):
    return "%d%%" % round(100 * a / b) if b else "-"


def report(runs):
    out = ["# Dark Carnival runs: %d" % len(runs), ""]
    if not runs:
        return "\n".join(out + ["No run logs found."])

    # --- outcome by hero / profile / difficulty
    groups = defaultdict(lambda: {"runs": 0, "rounds": [], "won": 0, "known": 0, "deaths": 0, "mins": [], "cut": 0})
    for r in runs:
        ev = r["events"]
        start, end = first(ev, "match_start") or {}, first(ev, "match_end") or {}
        hero = str(start.get("hero", "?")).replace("npc_dota_hero_", "")
        diff = str(start.get("difficulty") or "?")
        if start.get("difficulty_raw") is not None:
            diff += " (lobby %s)" % start["difficulty_raw"]
        # our own step out of hazards (menu switch since beta 13; on before it)
        hz = (start.get("settings") or {}).get("hazard_dodge")
        key = (hero, PROFILES.get(start.get("profile"), "?"), diff, "off" if hz is False else "on")
        g = groups[key]
        g["runs"] += 1
        if end.get("reason") == "interrupted" or not end:
            g["cut"] += 1
        if isinstance(end.get("round"), (int, float)):
            g["rounds"].append(end["round"])
        if isinstance(end.get("won"), bool):
            g["known"] += 1
            g["won"] += end["won"]
        g["deaths"] += sum(1 for e in ev if e["t"] == "death")
        if ev and isinstance(ev[-1].get("gt"), (int, float)) and isinstance(ev[0].get("gt"), (int, float)):
            g["mins"].append((ev[-1]["gt"] - ev[0]["gt"]) / 60)
    rows = []
    for (hero, prof, diff, hz), g in sorted(groups.items(), key=lambda kv: -kv[1]["runs"]):
        avg = lambda xs: "%.1f" % (sum(xs) / len(xs)) if xs else "-"
        rows.append((hero, prof, diff, hz, g["runs"], avg(g["rounds"]), "%d/%d" % (g["won"], g["known"]) if g["known"] else "-",
                     "%.1f" % (g["deaths"] / g["runs"]), avg(g["mins"]), g["cut"]))
    out += ["## Outcome", "", table(rows, ["hero", "profile", "difficulty", "own hazard step", "runs", "avg round", "won", "deaths/run", "minutes",
                                            "interrupted"]), ""]

    # --- deaths
    deaths = [e for r in runs for e in r["events"] if e["t"] == "death"]
    # the player steering (the bot yields to their clicks as "dodge_manual") for 2 s or more of the
    # last 10: that death is the player's play as much as the bot's, so it is counted apart
    def assisted(d):
        return sum(1 for s in d.get("box") or [] if s.get("task") == "dodge_manual") >= 4
    helped = [d for d in deaths if assisted(d)]
    out += ["## Deaths: %d (bot alone %d, with the player steering %d)" % (len(deaths), len(deaths) - len(helped), len(helped)), ""]
    deaths = [d for d in deaths if not assisted(d)]
    if helped:
        out.append("Only the bot's own deaths below; with the player steering: " +
                   ", ".join("%s %d" % kv for kv in top(Counter(str(d.get("enc") or "?") for d in helped))))
        out.append("")
    if deaths:
        by_enc = Counter(str(d.get("enc") or "?") for d in deaths)
        by_task = Counter(str(d.get("task") or "?") for d in deaths)
        crowd, drop, fast = [], [], 0
        for d in deaths:
            box = d.get("box") or []
            if box:
                crowd.append(max(s.get("near", 0) for s in box))
                hp = [s.get("hp") for s in box if isinstance(s.get("hp"), (int, float))]
                if len(hp) >= 2:
                    drop.append(hp[0] - hp[-1])
                    # from over half HP to dead inside the last 3 s of snapshots
                    if len(hp) >= 6 and hp[-6] > 0.5:
                        fast += 1
        out.append(table(top(by_enc), ["stage", "deaths"]))
        out.append("")
        out.append(table(top(by_task), ["task at death", "deaths"]))
        out.append("")
        if crowd:
            out.append("- most enemies within 700 in the last 10 s: avg %.1f, max %d" % (sum(crowd) / len(crowd), max(crowd)))
        if drop:
            out.append("- HP lost over the last 10 s: avg %d%%" % round(100 * sum(drop) / len(drop)))
        out.append("- burst deaths (over 50%% HP three seconds before): %d of %d" % (fast, len(deaths)))
        out.append("")
        killers, dmg = Counter(), Counter()
        for d in deaths:
            hurt = d.get("hurt") or []
            if hurt:
                killers[hurt[0].get("src", "?")] += 1
            for h in hurt:
                dmg[h.get("src", "?")] += h.get("dmg", 0)
        if killers:
            out.append(table([(k, killers[k], dmg[k]) for k, _ in top(killers)],
                             ["biggest damage source in the last 10 s", "deaths", "damage"]))
            out.append("")

    # --- stages (stage_end)
    ends = [e for r in runs for e in r["events"] if e["t"] == "stage_end"]
    if ends:
        by = defaultdict(lambda: {"n": 0, "s": [], "deaths": 0, "think": 0, "tasks": Counter(), "hurt": Counter(),
                                  "slow": Counter(), "lives": [], "slow_task": Counter()})
        for e in ends:
            d = by[str(e.get("enc") or "?")]
            d["n"] += 1
            if isinstance(e.get("s"), (int, float)):
                d["s"].append(e["s"])
            d["deaths"] += e.get("deaths") or 0
            d["think"] = max(d["think"], e.get("think_ms") or 0)
            for k, v in (e.get("tasks") or {}).items():
                d["tasks"][k] += v
            for h in e.get("hurt") or []:
                d["hurt"][h.get("src", "?")] += h.get("dmg", 0)
            parts = {k: v for k, v in (e.get("tick_ms") or {}).items() if k != "total"}
            if parts:
                k = max(parts, key=parts.get)
                d["slow"]["%s %.0fms" % (k, parts[k])] += 1
                d["think"] = max(d["think"], (e.get("tick_ms") or {}).get("total", 0))
            for x in e.get("slow") or []:
                d["slow_task"][x.get("task", "?")] = max(d["slow_task"][x.get("task", "?")], x.get("ms", 0))
            lv = e.get("lives") or {}
            if lv.get("hearts"):
                d["lives"].append("%d/%d" % (lv["hearts"] - lv.get("spent", 0), lv["hearts"]))
        rows = []
        for enc, d in sorted(by.items(), key=lambda kv: -kv[1]["deaths"]):
            total = sum(d["tasks"].values()) or 1
            share = ", ".join("%s %d%%" % (k, round(100 * v / total)) for k, v in d["tasks"].most_common(3))
            rows.append((enc, d["n"], "%.0f" % (sum(d["s"]) / len(d["s"])) if d["s"] else "-", d["deaths"], share,
                         ", ".join(k for k, _ in d["hurt"].most_common(2)), "%.0f" % d["think"],
                         ", ".join(k for k, _ in d["slow"].most_common(1)),
                         ", ".join("%s %.0f" % kv for kv in d["slow_task"].most_common(2)), " ".join(d["lives"][-3:])))
        out += ["## Stages", "", table(rows, ["stage", "times", "avg s", "deaths", "time spent on", "hurt most by",
                                             "slowest tick ms", "slowest part", "slowest think by task", "lives at end"]), ""]
        manual = sum(e.get("tasks", {}).get("dodge_manual", 0) for e in ends)
        alltime = sum(sum((e.get("tasks") or {}).values()) for e in ends) or 1
        zone = sum(e.get("tasks", {}).get("evade_zone", 0) for e in ends)
        overrides = Counter(str(e.get("enc", "?")) for r in runs for e in r["events"] if e["t"] == "dodger_override")
        out.append("- player steering: %.0f s of %.0f (%d%%); stepping out of hazards: %.0f s; taken from the Dodger: %d%s" % (
            manual, alltime, round(100 * manual / alltime), zone, sum(overrides.values()),
            (" (" + ", ".join("%s %d" % kv for kv in overrides.most_common(4)) + ")") if overrides else ""))
        out.append("")

    # --- stars from the round summary screen
    sums = [e for r in runs for e in r["events"] if e["t"] == "round_summary"]
    if sums:
        rowstat = defaultdict(lambda: {"n": 0, "earned": 0, "stars": 0, "texts": Counter()})
        for e in sums:
            for row in e.get("rows") or []:
                d = rowstat[row.get("row", "?")]
                d["n"] += 1
                d["earned"] += row.get("earned", 0)
                d["stars"] += row.get("stars", 0)
                for t in row.get("texts") or []:
                    d["texts"][t] += 1
        out += ["## Round summary (stars)", "",
                table([(k, d["n"], "%d/%d" % (d["earned"], d["stars"]), "; ".join(t for t, _ in d["texts"].most_common(3)))
                       for k, d in sorted(rowstat.items())], ["row", "rounds", "stars earned", "texts"]), ""]

    # --- stage exit
    gates = Counter(e.get("why", "?") for r in runs for e in r["events"] if e["t"] == "gate")
    harvest = [e for r in runs for e in r["events"] if e["t"] == "harvest"]
    out += ["## Stage exit", "", table(top(gates), ["gate opened by", "times"]), ""]
    if harvest:
        hr = Counter(h.get("why", "?") for h in harvest)
        secs = defaultdict(list)
        for h in harvest:
            if isinstance(h.get("s"), (int, float)):
                secs[h.get("why", "?")].append(h["s"])
        out.append(table([(k, v, "%.1f" % (sum(secs[k]) / len(secs[k])) if secs[k] else "-") for k, v in top(hr)],
                         ["clear-before-exit ended by", "times", "avg seconds"]))
        out.append("")

    # --- stack & burst
    stack = Counter(e.get("phase", "?") for r in runs for e in r["events"] if e["t"] == "stack")
    casts = [e for r in runs for e in r["events"] if e["t"] == "cast"]
    out += ["## Stack & Burst", ""]
    pulls = stack.get("pull", 0)
    out.append("- gathers: %d · cast %s · timed out %s · gave up %s · aborted %s" % (
        pulls, pct(stack.get("done", 0), pulls), pct(stack.get("timeout", 0), pulls), pct(stack.get("gave_up", 0), pulls),
        pct(stack.get("aborted", 0), pulls)))
    if casts:
        by_spell = defaultdict(list)
        for c in casts:
            by_spell[str(c.get("spell", "?"))].append(c.get("hits") or 0)
        out.append("")
        out.append(table([(s, len(h), "%.1f" % (sum(h) / len(h)), sum(1 for x in h if x <= 2))
                          for s, h in sorted(by_spell.items(), key=lambda kv: -len(kv[1]))],
                         ["ultimate / big AoE", "casts", "avg caught", "casts on 2 or fewer"]))
    fails = [e for r in runs for e in r["events"] if e["t"] == "cast_fail"]
    if fails:
        out.append("")
        out.append(table([(k, v) for k, v in top(Counter("%s -> %s" % (e.get("spell", "?"), e.get("target") or e.get("kind", "?"))
                                                          for e in fails))], ["cast that never went off", "times"]))
    out.append("")

    # --- problems
    stuck = Counter("%s (%s)" % (e.get("task", "?"), e.get("enc", "?")) for r in runs for e in r["events"] if e["t"] == "stuck")
    flaps = Counter("%s <-> %s" % tuple(sorted((str(e.get("a")), str(e.get("b"))))) for r in runs for e in r["events"] if e["t"] == "flap")
    errors = Counter(str(e.get("msg", "?"))[:120] for r in runs for e in r["events"] if e["t"] == "error")
    thinkers = Counter("%s (r %s, %ss, by %s)" % (e.get("modifier", "?"), e.get("radius", "?"),
                                                  round(e["duration"], 1) if isinstance(e.get("duration"), (int, float)) else "?",
                                                  e.get("caster", "?"))
                       for r in runs for e in r["events"] if e["t"] == "thinker")
    out += ["## Problems", ""]
    for title, c, head in (("Stuck (watchdog)", stuck, "task (stage)"), ("Flapping", flaps, "pair"),
                           ("Errors", errors, "message"), ("Unknown enemy thinkers (hazard candidates)", thinkers, "modifier")):
        out.append("**%s:** %s" % (title, "none" if not c else ""))
        if c:
            out.append("")
            out.append(table(top(c), [head, "times"]))
        out.append("")

    # --- big hits: what stood around when a fifth of our health went in one blow
    hits = [e for r in runs for e in r["events"] if e["t"] == "big_hit"]
    if hits:
        by_src = defaultdict(list)
        for e in hits:
            by_src[str(e.get("src", "?"))].append(e)
        rows = []
        for src, es in sorted(by_src.items(), key=lambda kv: -sum(e.get("dmg") or 0 for e in kv[1])):
            near = Counter()
            for e in es:
                for a in e.get("around") or []:
                    if a.get("name") == "":
                        near["(nameless %s: %s)" % (a.get("class", "?"), a.get("mods") or "-")] += 1
                    else:
                        near[a.get("mods") or (a.get("name", "?") + (" winding " + a["windup"] if a.get("windup") else ""))] += 1
            froms = [e["from"] for e in es if isinstance(e.get("from"), (int, float))]
            rows.append((src, len(es), round(sum(e.get("dmg") or 0 for e in es) / len(es)),
                         round(sum(froms) / len(froms)) if froms else "?",
                         pct(sum(1 for e in es if e.get("in_zone")), len(es)),
                         "; ".join("%s ×%d" % kv for kv in near.most_common(4))))
        out += ["## Big hits (a fifth of health or more)", "",
                table(rows[:15], ["source", "hits", "avg dmg", "from (u)", "in a known zone", "around us"]), ""]

    # --- shop and NPCs
    buys = Counter(str(e.get("item", "?")) for r in runs for e in r["events"] if e["t"] == "buy" and not e.get("partial"))
    picks = Counter("%s #%s" % (e.get("npc", "?"), e.get("pick", "?")) for r in runs for e in r["events"] if e["t"] == "npc_pick")
    out += ["## Shop and NPCs", "", table(top(buys, 15), ["bought", "times"]), "", table(top(picks, 10), ["NPC option", "times"]), ""]
    offers = [e for r in runs for e in r["events"] if e["t"] == "npc_offer"]
    if offers:
        rows = []
        for e in offers[-25:]:
            opts = e.get("options") or []
            taken = next((o.get("text", "") for o in opts if o.get("i") == e.get("pick")), "?")
            rows.append((str(e.get("npc", "?")).replace("npc_dota_dark_carnival_funhouse_event_npc_", ""), taken,
                         " · ".join(o.get("text", "") for o in opts if o.get("i") != e.get("pick"))[:120]))
        out += [table(rows, ["NPC", "taken", "passed over"]), ""]

    # --- prediction (the last report of each run)
    pred = defaultdict(list)
    for r in runs:
        last = [e for e in r["events"] if e["t"] == "prediction"]
        if last:
            for model, v in last[-1].items():
                if isinstance(v, dict) and isinstance(v.get("err"), (int, float)):
                    pred[model].append((v["err"], v.get("best", 0), v.get("types", 0)))
    if pred:
        out += ["## Motion prediction (error at 0.5 s, last report per run)", "",
                table([(m, "%du" % round(sum(x[0] for x in v) / len(v)), sum(x[1] for x in v), sum(x[2] for x in v))
                       for m, v in sorted(pred.items())], ["model", "avg error", "best for (unit types)", "of"]), ""]
    # --- HUD probe: what the mode shows for stars / lives, to learn how to read them
    probes = [e for r in runs for e in r["events"] if e["t"] == "probe_hud" and not e.get("same")]
    if probes:
        ids = defaultdict(lambda: {"n": 0, "cls": Counter(), "text": Counter(), "path": Counter()})
        fields = defaultdict(Counter)
        mods = defaultdict(Counter)
        for pr in probes:
            for pn in pr.get("panels") or []:
                d = ids[pn.get("id") or "(no id)"]
                d["n"] += 1
                d["cls"][" ".join(pn.get("cls") or [])] += 1
                if pn.get("text"):
                    d["text"][pn["text"]] += 1
                d["path"][pn.get("path", "")] += 1
            for k, v in (pr.get("fields") or {}).items():
                fields[k][str(v)] += 1
            for m in pr.get("mods") or []:
                mods[m.get("name", "?")][str(m.get("stacks"))] += 1
        out += ["## HUD probe (%d snapshots)" % len(probes), ""]
        rows = [(i, d["n"], "; ".join(c for c, _ in d["cls"].most_common(4)), "; ".join(t for t, _ in d["text"].most_common(4)),
                 d["path"].most_common(1)[0][0]) for i, d in sorted(ids.items(), key=lambda kv: -kv[1]["n"])[:40]]
        out += [table(rows, ["panel id", "seen", "classes", "texts", "path"]), ""]
        if fields:
            out += [table([(k, ", ".join("%s×%d" % (v, n) for v, n in c.most_common(8))) for k, c in sorted(fields.items())],
                          ["game mode field", "values seen"]), ""]
        if mods:
            out += [table([(k, ", ".join("%s×%d" % (v, n) for v, n in c.most_common(6))) for k, c in sorted(mods.items())],
                          ["hero modifier", "stacks seen"]), ""]
    return "\n".join(out)


def main():
    args = sys.argv[1:]
    since = None
    if "--since" in args:
        i = args.index("--since")
        since = args[i + 1]
        del args[i:i + 2]
    if "--pull" in args:
        i = args.index("--pull")
        host = args[i + 1]
        del args[i:i + 2]
        RUNS.mkdir(exist_ok=True)
        subprocess.run(["rsync", "-a", "%s:/var/lib/dcruns/" % host, str(RUNS) + "/"], check=True)
    paths = args or [RUNS]
    print(report(load(paths, since)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
