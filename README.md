# Dark Carnival

An Umbrella script for Dota 2's Dark Carnival mode: self-play bot, lobby autoplay, combo helper,
build helper and visuals. Based on [vovchikscripts/dark-carnival-update](https://github.com/vovchikscripts/dark-carnival-update) 2.5.4.

## Install

Download `dark_carnival.lua` from the [latest release](../../releases/latest) and put it into
Umbrella's `scripts` folder (remove older `dark_carnival*.lua` copies first). Settings live under
Miscellaneous → Other → Dark Carnival. Later versions can be installed from the script's own
"Updates" section.

## Layout

| Path | What |
|---|---|
| `dark_carnival/src/` | sources: `header.lua`, `assets/*` (shared modules), `modules/*` (callback modules; `selfplay/` and `build/` are split by region) |
| `dark_carnival/dark_carnival.lua` | the single file Umbrella loads, assembled by `tools/build.py` (don't edit it by hand) |
| `latest.json` | update manifest read by the in-script updater |
| `tools/build.py` | assemble the bundle (`--check`: fail when it is out of date) |
| `tools/test/` | runs the bundle in a Lua 5.3 VM against a mocked Umbrella API (`npm install` once, then `node run.js`) |
| `tools/release.py` | cut a release from `CHANGELOG.md` |
| `server/` | run log receiver for the home network (`receiver.py` + systemd unit + `install.sh`) |

## Releasing

1. Add a `## <version>` section to `CHANGELOG.md` with `### Русский` and `### English` lists.
2. `python3 tools/release.py 0.2.0` — sets the version, builds, runs the tests, writes
   `latest.json`, commits and tags locally.
3. `python3 tools/release.py 0.2.0 --publish-existing` (or run step 2 with `--push`) — pushes the tag,
   then `main`, and creates the GitHub Release.
