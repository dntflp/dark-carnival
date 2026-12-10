#!/usr/bin/env python3
"""Cut a Dark Carnival release.

    python3 tools/release.py 0.1.0-beta          prepare: hero plans from fresh stats, version, build,
                                                 tests, latest.json, commit, tag
    python3 tools/release.py 0.1.0-beta --push   ...then push the tag, push main, create the GitHub Release

The notes come from CHANGELOG.md, section "## <version>", with "### Русский" and "### English"
bullet lists. The tag is pushed before main: latest.json (on main) must never name a tag that
isn't on GitHub yet, or every updater would try to download a file that doesn't exist.
"""
import json
import re
import shutil
import subprocess
import sys
import urllib.request
import zlib
from datetime import date
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
HEADER = REPO_ROOT / "dark_carnival" / "src" / "header.lua"
PLAN = REPO_ROOT / "dark_carnival" / "src" / "assets" / "dc_hero_plan.lua"
BUNDLE = REPO_ROOT / "dark_carnival" / "dark_carnival.lua"
BUNDLE_REL = "dark_carnival/dark_carnival.lua"
MANIFEST = REPO_ROOT / "latest.json"
CHANGELOG = REPO_ROOT / "CHANGELOG.md"
TESTS = REPO_ROOT / "tools" / "test"
TAG_PREFIX = "dark-carnival-v"

# the same grammar dc_updater's vparse() accepts
VERSION_RE = re.compile(r"^(\d+)\.(\d+)\.(\d+)(?:-(alpha|beta|rc)(?:\.(\d+))?)?$")
PRE_RANK = {"alpha": 1, "beta": 2, "rc": 3, None: 9}


def die(msg):
    print("release: " + msg, file=sys.stderr)
    sys.exit(1)


def vkey(v):
    m = VERSION_RE.match(v)
    if not m:
        die("bad version %r (want MAJOR.MINOR.PATCH[-alpha|-beta|-rc[.N]])" % v)
    a, b, c, pre, n = m.groups()
    return (int(a), int(b), int(c), PRE_RANK[pre], int(n or 0))


def label(v):
    a, b, c, pre, n = VERSION_RE.match(v).groups()
    s = "%s.%s" % (a, b) if c == "0" else "%s.%s.%s" % (a, b, c)
    if pre:
        s += " " + pre + (" " + n if n else "")
    return s


def run(*cmd, cwd=REPO_ROOT, capture=False):
    print("$ " + " ".join(cmd))
    r = subprocess.run(cmd, cwd=cwd, text=True, capture_output=capture)
    if r.returncode != 0:
        if capture:
            print(r.stdout + r.stderr)
        die("command failed: " + " ".join(cmd))
    return r.stdout if capture else ""


def notes_for(version):
    text = CHANGELOG.read_text(encoding="utf-8") if CHANGELOG.exists() else ""
    m = re.search(r"^## %s\b.*?$(.*?)(?=^## |\Z)" % re.escape(version), text, re.M | re.S)
    if not m:
        die("CHANGELOG.md has no '## %s' section" % version)
    section = m.group(1)
    notes = {}
    for lang, title in (("ru", "Русский"), ("en", "English")):
        sm = re.search(r"^### %s\s*$(.*?)(?=^### |\Z)" % title, section, re.M | re.S)
        items = re.findall(r"^\s*[-*]\s+(.+?)\s*$", sm.group(1), re.M) if sm else []
        if not items:
            die("CHANGELOG.md '## %s' needs a '### %s' bullet list" % (version, title))
        notes[lang] = items
    return notes, section.strip()


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    push = "--push" in sys.argv
    if len(args) != 1:
        print(__doc__)
        return 2
    version = args[0]
    vkey(version)
    if MANIFEST.exists():
        current = json.loads(MANIFEST.read_text(encoding="utf-8")).get("version", "0.0.0")
        if VERSION_RE.match(current) and vkey(version) <= vkey(current):
            die("%s is not newer than the published %s" % (version, current))
    tag = TAG_PREFIX + version
    if run("git", "tag", "-l", tag, capture=True).strip():
        die("tag %s already exists" % tag)
    if run("git", "rev-parse", "--abbrev-ref", "HEAD", capture=True).strip() != "main":
        die("release from the main branch")
    dirty = [l[3:] for l in run("git", "status", "--porcelain", capture=True).splitlines()
             if l[3:] not in ("CHANGELOG.md", "dark_carnival/src/assets/dc_hero_plan.lua") and not l.startswith("??")]
    if dirty:
        die("uncommitted changes besides CHANGELOG.md: " + ", ".join(dirty))
    notes, notes_md = notes_for(version)

    # version -> build -> tests
    header = HEADER.read_text(encoding="utf-8")
    header, n = re.subn(r'^local DC_VERSION = "[^"]*"', 'local DC_VERSION = "%s"' % version, header, count=1, flags=re.M)
    if n != 1:
        die("DC_VERSION line not found in " + str(HEADER))
    HEADER.write_text(header, encoding="utf-8")
    # hero plans from the latest replay stats; offline, the release ships the plans it has
    r = subprocess.run([sys.executable, "tools/sync_stats.py", "--plan"], cwd=REPO_ROOT, text=True)
    if r.returncode != 0:
        print("release: hero plans not refreshed (stats unreachable), keeping the current ones")
    run(sys.executable, "tools/build.py")
    if shutil.which("node") and (TESTS / "node_modules").exists():
        run("node", "run.js", str(BUNDLE), cwd=TESTS)
    elif "--skip-tests" in sys.argv:
        print("release: tests skipped (--skip-tests)")
    else:
        die("tests need node + `npm install` in tools/test (or pass --skip-tests)")

    body = BUNDLE.read_bytes()
    manifest = {
        "version": version,
        "tag": tag,
        "file": BUNDLE_REL,
        "size": len(body),
        "adler32": zlib.adler32(body),
        "date": date.today().isoformat(),
        "notes": notes,
    }
    MANIFEST.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    run("git", "add", str(HEADER.relative_to(REPO_ROOT)), str(PLAN.relative_to(REPO_ROOT)), BUNDLE_REL, "latest.json", "CHANGELOG.md")
    run("git", "commit", "-m", "Release %s\n\n%s" % (label(version), notes_md))
    run("git", "tag", "-a", tag, "-m", "Dark Carnival " + label(version))
    if not push:
        print("\nprepared %s locally. Publish with: python3 tools/release.py %s --push" % (tag, version))
        print("(or undo: git tag -d %s && git reset --hard HEAD~1)" % tag)
        return 0
    publish(version, tag, notes_md)
    return 0


def origin_repo():
    # gh guesses the repo when there are several remotes (and picks "upstream" first): name it
    url = run("git", "remote", "get-url", "origin", capture=True).strip()
    m = re.search(r"github\.com[:/](.+?)(?:\.git)?$", url)
    if not m:
        die("origin is not a GitHub remote: " + url)
    return m.group(1)


def publish(version, tag, notes_md):
    repo = origin_repo()
    run("git", "push", "origin", tag)
    run("git", "push", "origin", "main")
    if run("gh", "release", "list", "--repo", repo, "--json", "tagName", "--jq", ".[].tagName", capture=True).split().count(tag):
        print("release: GitHub Release %s already exists" % tag)
        return
    cmd = ["gh", "release", "create", tag, BUNDLE_REL, "--repo", repo, "--verify-tag",
           "--title", "Dark Carnival " + label(version), "--notes", notes_md]
    if VERSION_RE.match(version).group(4):
        cmd.append("--prerelease")
    run(*cmd)
    # jsDelivr caches @main for hours; ask it to drop the old manifest (best effort, the updater
    # reads raw and the GitHub API first anyway)
    try:
        urllib.request.urlopen("https://purge.jsdelivr.net/gh/%s@main/latest.json" % repo, timeout=20).read()
    except Exception as e:
        print("release: jsDelivr purge failed (%s), its copy refreshes within 12 h" % e)


if __name__ == "__main__":
    if "--publish-existing" in sys.argv:
        # push an already prepared release (prepared without --push)
        v = [a for a in sys.argv[1:] if not a.startswith("--")][0]
        publish(v, TAG_PREFIX + v, notes_for(v)[1])
        sys.exit(0)
    sys.exit(main())
