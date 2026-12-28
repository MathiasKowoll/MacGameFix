#!/usr/bin/env bash
# Build MacGameFix.app: the game-folder fixes, and nothing that patches CrossOver.
#
# It carries the fixes that live in a game's own folder -- a proxy DLL beside the
# game, plus registry keys in the game's own prefix for the titles that need
# them -- so they work with a CrossOver as CodeWeavers shipped it, with CrossOver
# Preview, and with a Steam Play tool such as NotProton; the one that lives
# in the game's prefix instead, NINJA GAIDEN 3's, whose DLLs go into the
# system32 of its CrossOver bottle or Steam Play prefix for that game alone;
# and the one for a macOS game, Cyberpunk 2077's, which changes the game's own
# app and signs it again ad hoc. Nothing here touches an engine.
#
# WHICH GAMES, GATHERED AND NOT LISTED. A written-out list is the thing that went
# stale in the controller app twice. A title is in when all of this holds:
#
#   - an installer under fixes/ names it on an MGVF-GAME line, and declares
#     MGVF-SCOPE: folder, MGVF-SCOPE: prefix for a fix that goes into the
#     game's prefix and not its folder, or MGVF-SCOPE: app for one that changes
#     a macOS game's app
#   - process-features.json, generated from the wiki's own table, gives it no
#     codec -- a staged GStreamer plugin goes INTO the engine -- or names, in
#     codec_shipped_by, a CrossOver that already carries that codec as
#     CodeWeavers ships it; the app then says which one
#   - and no needs_engine -- the table's Motor column, which is what says a fix
#     depends on a winegstreamer of MacGameVideoFix's or winevideo's -- or names, in
#     engine_not_needed_on, a CrossOver where it was measured needing none
#
# So a fix that later stops needing the engine arrives here on its own, and one
# that starts needing it leaves. An installer's MGVF-LOG line, when it has one,
# names the logs its DLL writes beside itself while the game runs; games.json
# carries them as "logs", for the report It Works… saves.
#
# WHO SIGNS IT. MACGAMEFIX_CODESIGN_IDENTITY, a Developer ID Application identity
# codesign knows by its name or SHA-1; else the keychain's first one (security
# find-identity -v -p codesigning); else ad hoc, as every release before the
# Developer ID was, and the build says so. MACGAMEFIX_CODESIGN_IDENTITY=- asks for
# ad hoc. With an identity the app is signed with the hardened runtime and a
# secure timestamp, so that app/notarize.sh can have Apple notarise it, and every
# Mach-O in it must carry the same team's Developer ID (tools/check-signatures.sh):
# the ones it does not build, sm2-shadertool and the Wine modules' unix halves,
# are signed in the repository by tools/sign-payload.sh, since the bundle's
# copies must stay byte for byte what fixes/ and each built-for.json hold.
# fixes/check-builds.sh checks those signatures on any Mac, with an identity or
# without.
#
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$HERE")"
APP="$HERE/MacGameFix.app"
MACOS="$APP/Contents/MacOS"
RES="$APP/Contents/Resources"
CACHE="${TMPDIR:-/tmp}/mgf-swift-cache"
VERSION="2.1.4"
PRERELEASE_TAG=""
# The oldest app that can use the catalogs this build writes. 2.0.0 for the fixes: from it on a
# NotProton runner of 41303 keeps its own Wine files, and what the modules and the fixes put
# there before comes from NotProton's plugins, which an older app cannot install. An older
# app that took these catalogs would take MacGameFix's files out of that runner and have
# nothing to give in their place; refused, it keeps the catalogs it has and says the new
# ones need 2.0.0, and 1.6.4 and later bring themselves to it.
# From 2.1.0 the catalogs ask for 2.1.0 (the user, 2026-12-12): their installers are made for its
# app (the Game fix row's way, the agent that adopts and waits for Steam), and their table asks for
# NotProton 1.3.1 (notproton-versions.json). A 2.0.x app keeps the catalogs it has, for NotProton
# 1.3.0, until it updates to 2.1.0, which it offers by itself; nothing it has is taken away.
CATALOG_MIN_APP="2.1.0"
# The modules' catalog asks for the app that knows a CrossOver MacGameFix no longer keeps up
# (Engine.notKeptUp, "left" and Take Out): from 2026-12-08 the catalog has no modules for the stable
# CrossOver 26.3 or the older Previews' apps (the user: CrossOver Preview alone), and a 2.0.2 app
# would show such an app as "not available yet", say nothing and offer no Take Out. Refused, a 2.0.x
# app keeps the modules' catalog it has, which still keeps 26.3 up, until it updates. 2.1.0, the
# release that carries this code and the modules for CrossOver Preview 41428 (the user, 2026-12-12:
# they come with 2.1.0).
MODULES_MIN_APP="2.1.0"
# The NotProton plugins' catalog (plugins.json): no app before the one that first reads it looks
# for it, so this only has to rise when the definitions ask more of the app than their "schema" says.
# 2.1.0 with the other two (the user, 2026-12-12): its plugins are for NotProton 1.3.1 and its app.
# 2.1.1 from Audio at any output rate (2026-12-15): its variant lays a second file ("also"), which
# 2.1.0 does not read, and its row goes on for every game only where RowsByGame.everyGame names it.
# A 2.1.0 app that took these definitions would put the Rosetta side's file alone, show the plugin
# in place, and leave the row off with notes that say it goes on by itself. Refused, it keeps the
# plugins' catalog it has until it updates to 2.1.1, which carries this code. So this catalog goes
# out with that app, not before: until VERSION is 2.1.1 no released app takes it.
# The Pipeline cache plugin (2026-12-15) needs 2.1.1 too: an app before it asks only whether another
# file has the plugin's id, so 2.1.0 would write the plugin's row beside Phantom Blade Zero's own
# row for the same library from an earlier install, two switches for one cache on the game's page;
# nor does it take up the plugins a game's fix asks for (notproton-plugins.wanted).
PLUGINS_MIN_APP="2.1.1"
# The private half of the key whose public half Automation.swift carries. It
# never enters the repository; without it the build writes no release catalog.
SIGNING_KEY="${MACGAMEFIX_SIGNING_KEY:-$HOME/.config/macgamefix/catalog-signing.key}"

# Where the service that keeps the table of the app's versions is, and the key of the
# app's OAuth client there (AppUpdate.swift): two lines, BASE=https://… and SECRET=…,
# in a file that never enters the repository. Without it the app asks GitHub whether
# there is a newer MacGameFix, as a build of anybody else's does.
UPDATES_CONF="${MACGAMEFIX_UPDATES_CONF:-$HOME/.config/macgamefix/updates.conf}"
UPDATES_BASE=""
UPDATES_SECRET=""
if [ -f "$UPDATES_CONF" ]; then
  UPDATES_BASE="$(sed -n 's/^BASE=//p' "$UPDATES_CONF" | head -1)"
  UPDATES_SECRET="$(sed -n 's/^SECRET=//p' "$UPDATES_CONF" | head -1)"
  case "$UPDATES_BASE$UPDATES_SECRET" in *[\<\>\&]*) echo "error: $UPDATES_CONF holds a character an Info.plist cannot" >&2; exit 1 ;; esac
fi

SIGN_ID="${MACGAMEFIX_CODESIGN_IDENTITY:-}"
SIGN_WHY=""
IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null || true)"
if [ -z "$SIGN_ID" ]; then
  SIGN_ID="$(printf '%s\n' "$IDENTITIES" | sed -n 's/^ *[0-9]*) \([0-9A-F]\{40\}\) "Developer ID Application: .*"$/\1/p')"
  SIGN_ID="${SIGN_ID%%$'\n'*}"
  [ -n "$SIGN_ID" ] || { SIGN_ID=-; SIGN_WHY="there is no Developer ID Application identity in the keychain"; }
elif [ "$SIGN_ID" = - ]; then
  SIGN_WHY="MACGAMEFIX_CODESIGN_IDENTITY is -"
fi
if [ "$SIGN_ID" != - ]; then
  SIGN_NAME="$(printf '%s\n' "$IDENTITIES" | /usr/bin/grep -F -- "$SIGN_ID" | sed -n 's/^.*"\(.*\)"$/\1/p' || true)"
  SIGN_NAME="${SIGN_NAME%%$'\n'*}"
  SIGN_TEAM="$(printf '%s\n' "$SIGN_NAME" | sed -n 's/^Developer ID Application: .*(\([A-Z0-9]\{10\}\))$/\1/p')"
  [ -n "$SIGN_TEAM" ] || { echo "error: '$SIGN_ID' is not a valid Developer ID Application identity in the keychain" >&2; exit 1; }
fi

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

echo "==> choosing the games"
# games.json is the app's whole table: one row per title, with the installer
# that serves it. Written by python3 from the two sources above; a title the
# rules keep out is named on the way, so the build says what it left behind.
/usr/bin/python3 - "$ROOT" "$STAGE/games.json" <<'PY'
import json, re, sys, pathlib
root, out = pathlib.Path(sys.argv[1]), sys.argv[2]
procs = json.loads((root / "process-features.json").read_text())["processes"]
games, testing, by_hand_rows, left = [], [], [], []
for script in sorted((root / "fixes").glob("install-*.sh")):
    text = script.read_text()
    scope = re.search(r"^# MGVF-SCOPE: (\S+)", text, re.M)
    why = re.search(r"^# MGVF-WHY: (.*)$", text, re.M)
    # The logs the fix's DLL writes beside itself while the game runs, by name:
    # a fix's report (It Works… in Games) carries their last lines.
    logs = re.search(r"^# MGVF-LOG: (.*)$", text, re.M)
    # Companion files required alongside a generic executable name (MGVF-BESIDE:
    # amd_ags_x64.dll, amd_ags_x64_real.dll): any one present matches, so generic
    # names like game.exe (RPG Maker titles) do not match Persona 5 Strikers.
    beside = re.search(r"^# MGVF-BESIDE: (.*)$", text, re.M)
    # Steam AppIDs for a title whose executable name is too generic on its own
    # (MGVF-APPID: 1382330): checked when the folder has a Steam appmanifest,
    # while non-Steam and manually added folders still match by exe and beside.
    appid = re.search(r"^# MGVF-APPID: (.*)$", text, re.M)
    # The improvements of the Improvements tab the fix needs in the CrossOver that runs
    # the game (MGVF-NEEDS: rosetta), and, for a fix in the prefix, whether it writes
    # registry values alone (MGVF-IN-PREFIX: registry) rather than DLLs as well.
    needs = re.search(r"^# MGVF-NEEDS: (.*)$", text, re.M)
    in_prefix = re.search(r"^# MGVF-IN-PREFIX: (\S+)", text, re.M)
    # The ways a fix goes in (MGVF-WAYS: folder plugin): "plugin" for one NotProton's "Game fix"
    # row can load with nothing put in the game's folder (game-fix-row.sh). The app then lets
    # the person choose.
    ways = re.search(r"^# MGVF-WAYS: (.*)$", text, re.M)
    # The way the app starts from where the person has chosen none and none is in place
    # (MGVF-WAY-FIRST: folder), for a fix whose row's way has not been played yet: without the
    # line it is the row's wherever the row can load the fix.
    way_first = re.search(r"^# MGVF-WAY-FIRST: (\S+)$", text, re.M)
    # A fix for NotProton alone (MGVF-ONLY: notproton): its installer refuses a CrossOver
    # bottle, so the app does not offer one.
    only = re.search(r"^# MGVF-ONLY: (\S+)$", text, re.M)
    # Special instructions the user needs (MGVF-INSTRUCTIONS: <file> in fixes/): their
    # Markdown goes into games.json, and the app shows it from the game's row.
    instructions = re.search(r"^# MGVF-INSTRUCTIONS: (\S+)$", text, re.M)
    instructions_text = (root / "fixes" / instructions.group(1)).read_text() if instructions else None
    # A fix nobody has played here yet names who is testing it (MGVF-TESTING:
    # macprotips): it goes into games.json's "testing" table, which only an app
    # with the testing switch on reads. Its credits are "name | url" lines.
    in_testing = re.search(r"^# MGVF-TESTING:(.*)$", text, re.M)
    credits = [c.strip() for c in re.findall(r"^# MGVF-CREDIT: (.*)$", text, re.M)]
    # A fix that is only ever installed from the window (MGVF-BY-HAND: <why>), never by
    # the agent: one that works for minutes. It goes into games.json's "byHand" table,
    # which an app that would let it be kept never reads.
    by_hand = re.search(r"^# MGVF-BY-HAND: (.*)$", text, re.M)
    # What taking such a fix out leaves behind (MGVF-BY-HAND-REMOVE: <sentence>): Games says it
    # before Remove Fix… runs the installer with --restore.
    by_hand_remove = re.search(r"^# MGVF-BY-HAND-REMOVE: (.*)$", text, re.M)
    # The word its row shows when it must be done again by hand (MGVF-BY-HAND-BROKEN: <words>),
    # where --status answers "broken": "Compile again", not the global "Needs repair".
    by_hand_broken = re.search(r"^# MGVF-BY-HAND-BROKEN: (.*)$", text, re.M)
    # What the row says under that word, in place of the installer's reason (MGVF-BY-HAND-BROKEN-LINE:
    # <sentences>), and a page the person needs for it (MGVF-BY-HAND-PAGE: <button> | <url>): FC 27's
    # "The game updated. Live Editor works only with…" and Live Editor's Page.
    by_hand_broken_line = re.search(r"^# MGVF-BY-HAND-BROKEN-LINE: (.*)$", text, re.M)
    by_hand_page = re.search(r"^# MGVF-BY-HAND-PAGE: (.*)$", text, re.M)
    # What the window asks before such a fix is installed (MGVF-BY-HAND-ASK: <title> | <text> |
    # <button>): how long it takes, what it will ask for. Its row's button verbs (MGVF-BY-HAND-BUTTONS:
    # <not installed> | <installed> [| <to do again>]), and the grey line under a fix not installed
    # yet (MGVF-BY-HAND-LINE: <sentence>).
    by_hand_ask = re.search(r"^# MGVF-BY-HAND-ASK: (.*)$", text, re.M)
    by_hand_buttons = re.search(r"^# MGVF-BY-HAND-BUTTONS: (.*)$", text, re.M)
    by_hand_line = re.search(r"^# MGVF-BY-HAND-LINE: (.*)$", text, re.M)
    # A folder of the person's that the window asks for with its own panel and checks before the
    # installer runs (MGVF-BY-HAND-FOLDER: <variable> | <prompt> | <file>, <file>… [| <what the
    # alert says of a wrong folder>]): each file non-empty, in the folder or in exactly one folder
    # inside it. The variable gets the folder.
    by_hand_folder = re.search(r"^# MGVF-BY-HAND-FOLDER: (.*)$", text, re.M)
    # The last step a Stop ends cleanly (MGVF-BY-HAND-STOP: <n>): the window offers Stop until a
    # "[n+1/m]" line. Without it there is no Stop.
    by_hand_stop = re.search(r"^# MGVF-BY-HAND-STOP: (\d+)$", text, re.M)
    # The free space the install needs, looked at before the window asks (MGVF-BY-HAND-SPACE:
    # <GB> | <folder under the home>).
    by_hand_space = re.search(r"^# MGVF-BY-HAND-SPACE: (.*)$", text, re.M)
    # The title of the sheet that shows, after an install from the window that worked, the lines the
    # installer wrote after "installed" (MGVF-BY-HAND-AFTER: Before you play). Read for any fix, not
    # only one installed from the window alone: F1 25's warning too (the user, 2026-12-12).
    by_hand_after = re.search(r"^# MGVF-BY-HAND-AFTER: (.*)$", text, re.M)
    def fields(m, n):
        parts = [x.strip() for x in m.group(1).split("|")]
        if len(parts) not in n or not all(parts):
            sys.exit(f"error: {script.name}: {m.group(0)!r} needs {' or '.join(map(str, n))} fields separated by |")
        return parts
    for m in re.finditer(r"^# MGVF-GAME: (.*?) \| (.*?) \|(.*)$", text, re.M):
        # An optional fourth field names the other executables the title runs as
        # (MK11.exe beside MK11_DX12.exe), so the app knows it is running either way.
        rest = m.group(3).split("|")
        name, exe, carrier = m.group(1).strip(), m.group(2).strip(), rest[0].strip()
        also = [x.strip() for x in rest[1].split(",") if x.strip()] if len(rest) > 1 else []
        p = procs.get(exe)
        reason = None
        if not scope or scope.group(1) not in ("folder", "prefix", "app"):
            reason = "not a game-folder, a prefix or an app fix"
        elif p is None:
            reason = "not in process-features.json"
        elif p.get("codec") and not p.get("codec_shipped_by"):
            reason = "needs " + p["codec"] + " inside the engine"
        elif p.get("needs_engine") and not p.get("engine_not_needed_on"):
            reason = "needs a winegstreamer carrying " + p["needs_engine"]
        if reason:
            left.append((name, reason)); continue
        (by_hand_rows if by_hand else testing if in_testing else games).append({
            "name": name,
            "supportStatus": "WIP" if "# MGVF-STATUS: WIP" in text else "",
            "exe": exe,
            "alsoRuns": also,
            **({"beside": [x.strip() for x in beside.group(1).split(",") if x.strip()]} if beside else {}),
            **({"steamAppIds": [x for x in re.split(r"[\s,]+", appid.group(1).strip()) if x]} if appid else {}),
            "logs": logs.group(1).split() if logs else [],
            "improvements": needs.group(1).split() if needs else [],
            "inPrefixWhat": in_prefix.group(1) if in_prefix else "",
            **({"ways": ways.group(1).split()} if ways else {}),
            **({"wayFirst": way_first.group(1)} if way_first else {}),
            **({"only": only.group(1)} if only else {}),
            # Whether the fix puts rows into NotProton (it uses notproton-plugins.sh, or switches
            # a row on in the launch options): in a prefix NotProton keeps, the app then says
            # the fix goes into NotProton's plugins, not into "a Steam Play prefix".
            **({"rows": True} if ("notproton-plugins.sh" in text or "steam-launch-options.pl" in text) else {}),
            "carrierDir": carrier,
            "script": script.name,
            # folder, prefix or app: the app then says where the fix goes.
            "scope": scope.group(1),
            # The one installer that writes registry keys sources bottles.sh to
            # find where; the app has to name that place for it.
            "needsPrefix": ". \"$HERE/bottles.sh\"" in text,
            "symptom": p.get("symptom", ""),
            "backend": p.get("backend", ""),
            "gptk": p.get("gptk", ""),
            "gptkAlso": p.get("gptk_also", ""),
            # Empty for a title that needs no codec. For one that does, the
            # CrossOver that ships it, which is then the only one it plays on.
            "codecShippedBy": p.get("codec_shipped_by", "") if p.get("codec") else "",
            # A title whose engine requirement holds on stable 26.3 and not on
            # the CrossOver named here, which then is the one it plays on.
            "engineFreeOn": p.get("engine_not_needed_on", "") if p.get("needs_engine") else "",
            # The toolkit from which this title plays without its fix at all.
            "notNeededFrom": p.get("not_needed_from_gptk", ""),
            "why": why.group(1).strip() if why else "",
            "credits": credits,
            **({"instructions": instructions_text} if instructions_text else {}),
            **({"testing": in_testing.group(1).strip()} if in_testing else {}),
            **({"byHand": by_hand.group(1).strip()} if by_hand else {}),
            **({"byHandRemove": by_hand_remove.group(1).strip()} if by_hand and by_hand_remove else {}),
            **({"byHandBroken": by_hand_broken.group(1).strip()} if by_hand and by_hand_broken else {}),
            **({"byHandBrokenLine": by_hand_broken_line.group(1).strip()} if by_hand and by_hand_broken_line else {}),
            **({"byHandPage": fields(by_hand_page, (2,))} if by_hand and by_hand_page else {}),
            **({"byHandAsk": fields(by_hand_ask, (3,))} if by_hand and by_hand_ask else {}),
            **({"byHandButtons": fields(by_hand_buttons, (2, 3))} if by_hand and by_hand_buttons else {}),
            **({"byHandLine": by_hand_line.group(1).strip()} if by_hand and by_hand_line else {}),
            **({"byHandFolder": (lambda f: {"variable": f[0], "prompt": f[1],
                                            "files": [x.strip() for x in f[2].split(",") if x.strip()],
                                            **({"wrong": f[3]} if len(f) > 3 else {})})(fields(by_hand_folder, (3, 4)))}
               if by_hand and by_hand_folder else {}),
            **({"byHandStop": int(by_hand_stop.group(1))} if by_hand and by_hand_stop else {}),
            **({"byHandSpace": (lambda f: {"gb": float(f[0]), "under": f[1]})(fields(by_hand_space, (2,)))}
               if by_hand and by_hand_space else {}),
            **({"byHandAfter": by_hand_after.group(1).strip()} if by_hand_after else {}),
        })
games.sort(key=lambda g: g["name"].lower())
testing.sort(key=lambda g: g["name"].lower())
by_hand_rows.sort(key=lambda g: g["name"].lower())
json.dump({"games": games, "testing": testing, "byHand": by_hand_rows}, open(out, "w"), indent=2)
for g in games:
    print(f"    in   {g['name']}")
for g in testing:
    print(f"    test {g['name']}" + (f" (by {g['testing']})" if g["testing"] else ""))
for g in by_hand_rows:
    print(f"    hand {g['name']}" + (f" (being tested by {g['testing']})" if g.get("testing") else ""))
for name, reason in left:
    print(f"    out  {name}: {reason}")
if not games and not by_hand_rows:
    sys.exit("error: no game qualified; the rules above found nothing to carry")
PY

# The payload is every file the chosen installers name as $HERE/<name>, plus the
# installers themselves. Read from the scripts, so a helper an installer starts
# to use is carried without anybody remembering to add it here.
SCRIPTS=()
while IFS= read -r s; do SCRIPTS+=("$s"); done < <(
  /usr/bin/python3 -c 'import json,sys; t=json.load(open(sys.argv[1])); print("\n".join(sorted({g["script"] for g in t["games"] + t["testing"] + t.get("byHand", [])})))' "$STAGE/games.json")
PAYLOAD=()
for s in "${SCRIPTS[@]}"; do
  PAYLOAD+=("$s")
  while IFS= read -r want; do PAYLOAD+=("$want"); done < <(
    grep -oE '\$HERE/[A-Za-z0-9._-]+' "$ROOT/fixes/$s" | sed 's|\$HERE/||' | sort -u)
done
# The rows kept for every game have no game's installer to name their script (NotProtonPlugins.swift
# runs it); what it names is already what the games' installers name.
PAYLOAD+=("notproton-every-game.sh")
# The Pipeline cache plugin's library has kept classic pipelines only by default since 2026-12-15,
# and nothing passes _CLASSIC_ONLY=1 for it: a build from before would run the full mode, with which
# Phantom Blade Zero fell over twice on 41428 while compiling (2026-12-12). Neither catalog carries
# one. The name of the variable that asks for the full mode is in every build with the new default
# (check-builds.sh asks the same).
if ! LC_ALL=C grep -aqF NOTPROTON_ROSETTA_PIPELINE_CACHE_FULL "$ROOT/fixes/notproton-rosetta-pipeline-cache.dylib"; then
  echo "error: fixes/notproton-rosetta-pipeline-cache.dylib is from before classic only was its default; fixes/build-pbz-pipeline-cache.sh --sign builds it" >&2
  exit 1
fi
# The game fixes laid down before their games (GameFixesAhead in NotProtonPlugins.swift): the script
# and its tables (game-switches-ahead.txt: the games whose switch alone goes in ahead); the
# installers it runs are the games' own, carried above.
PAYLOAD+=("notproton-game-fixes-ahead.sh" "game-fixes-ahead.txt" "game-switches-ahead.txt")
# The rows switched on per game (RowsByGame.swift): the table, and the program that writes them.
PAYLOAD+=("notproton-rows.json" "steam-launch-options.pl")
# The native ports that come with an installer of their own (NativeInstallers.swift): which file of each.
PAYLOAD+=("native-installers.json")
# The NotProton versions MacGameFix was tested with (NotProtonVersion.swift).
PAYLOAD+=("notproton-versions.json")
# The NotProton plugins' libraries (NotProtonPlugins.swift), built and signed in fixes/ by
# build-plugins.sh (the pipeline cache's by build-pbz-pipeline-cache.sh) and tools/sign-payload.sh:
# part of the catalog, so a change to one needs no new app.
PAYLOAD+=("d3dmetal-freeze.dylib" "d3dmetal-notifier.dylib" "tcp-noopt.dylib" "mgf-shaders.dylib" "mgf-controls.dylib"
  "notproton-rosetta-pipeline-cache.dylib")
# The winedevice.exe the DualSense controllers plugin brings to a game on the FEX tool, as a runner
# variant (fixes/controls/fex, build-controls.sh): a Windows program, so nothing signs it.
PAYLOAD+=("mgf-winedevice-fex.exe")
# Where the controls passed their checks (fixes/check-controls-runners.sh): the row is for those
# tools (NotProtonPlugins.swift, ControlsChecks).
PAYLOAD+=("controls-checked.json")
# Said at every build, not refused: a NotProton runner of this Mac the controls were not checked
# on (a new CrossOver), or controls changed since their checks. check-controls-runners.sh mends both.
echo "==> DualSense controls' checks"
bash "$ROOT/fixes/check-controls-runners.sh" --verify 2>&1 | sed 's/^/    /' || true
# The GStreamer decoders CrossOver does not ship (fixes/build-gst-codecs.sh), for the row that
# points GStreamer at them, and their licences, which go beside them.
PAYLOAD+=("libgstopus.dylib" "libgstvpx.dylib" "libgstlibav.dylib" "gst-codecs-LICENCES.md")
PAYLOAD=($(printf '%s\n' "${PAYLOAD[@]}" | sort -u))

# The NotProton plugins' own catalog (CatalogKind.plugins): the rows' definitions, each with a
# version of its own, and every file a row brings, so a plugin changes without a new app and
# without the game fixes' catalog. The files stay in the fixes' catalog as well, where a
# MacGameFix from before this catalog reads them; the definitions are in this one alone.
PLUGINS=("notproton-plugins.json" "controls-checked.json" "gst-codecs-LICENCES.md")
while IFS= read -r n; do PLUGINS+=("$n"); done < <(/usr/bin/python3 -I - "$ROOT/fixes/notproton-plugins.json" <<'PY'
import json, sys
names = set()
for p in json.load(open(sys.argv[1]))["plugins"]:
    names.update(n for n in [p.get("library")] if n)
    for c in ([p["companion"]] if p.get("companion") else []) + p.get("companions", []):
        names.update([c["program"]] + [f["program"] for f in c.get("also", [])])
    names.update((p.get("codecs") or {}).get("files", []))
print("\n".join(sorted(names)))
PY
)
for f in "${PLUGINS[@]}"; do
  [ -e "$ROOT/fixes/$f" ] || { echo "error: fixes/$f is missing, and a NotProton plugin names it" >&2; exit 1; }
done
# A plugin whose row or files changed has a new version of its own, or the build stops here.
/usr/bin/python3 -I "$ROOT/tools/plugin-versions.py" --check | sed 's/^/==> /'

missing=0
for f in "${PAYLOAD[@]}"; do
  [ -e "$ROOT/fixes/$f" ] || { echo "error: fixes/$f is missing, and an installer here names it" >&2; missing=1; }
done
[ "$missing" = 0 ] || exit 1

rm -rf "$APP"
mkdir -p "$MACOS" "$RES" "$CACHE"

echo "==> compiling"
swiftc "$HERE/GamesReport.swift" "$HERE/LibraryFolders.swift" "$HERE/Core.swift" "$HERE/Engine.swift" "$HERE/GameMode.swift" "$HERE/ShaderCache.swift" "$HERE/Fans.swift" "$HERE/BTLink.swift" "$HERE/PrefixRunner.swift" "$HERE/ProcessorsRow.swift" "$HERE/GeneralRows.swift" "$HERE/NotProtonPlugins.swift" "$HERE/NotProtonVersion.swift" "$HERE/RowsByGame.swift" "$HERE/Pad.swift" "$HERE/PadTester.swift" "$HERE/Probe.swift" "$HERE/Automation.swift" "$HERE/AppUpdate.swift" "$HERE/MenuBar.swift" "$HERE/Instructions.swift" "$HERE/NativePort.swift" "$HERE/NativeInstallers.swift" "$HERE/MacGameFix.swift" -O -parse-as-library \
  -o "$MACOS/MacGameFix" \
  -framework SwiftUI -framework AppKit -framework IOKit -framework UserNotifications -framework GameController \
  -framework AVFoundation -framework CoreAudio -framework AudioToolbox \
  -target arm64-apple-macos14.0 \
  -module-cache-path "$CACHE"

# The fan helper (Fans.swift, fans/mgf-fans.c): Apple silicon's SMC keys, so arm64 only. It is
# signed here, before the app, like every Mach-O the app carries.
echo "==> fan helper"
mkdir -p "$RES/fans"
clang -O2 -Wall -Wextra -arch arm64 -mmacosx-version-min=14.0 -o "$RES/fans/io.github.macgamefix.fans" \
  "$HERE/fans/mgf-fans.c" -framework IOKit
if [ "$SIGN_ID" != - ]; then
  codesign --force --options runtime --timestamp --identifier io.github.macgamefix.fans \
    --sign "$SIGN_ID" "$RES/fans/io.github.macgamefix.fans"
fi

# The Bluetooth link helper (BTLink.swift, btlink/mgf-btlink.c). It carries an Info.plist inside
# the program that names MacGameFix as the app it belongs to (SMAuthorizedClients): macOS then
# counts its file access as MacGameFix's, and MacGameFix is the one the person gives Full Disk
# Access. macOS 27 keeps a helper of its own out of that list, and a daemon gets nothing from the
# per-person Files & Folders list (measured 2026-12-17).
echo "==> Bluetooth link helper"
rm -rf "$RES/btlink"; mkdir -p "$RES/btlink"
BTL="$RES/btlink/io.github.macgamefix.btlink"
BTL_PLIST=$(mktemp)
BTL_VERSION=$(/usr/bin/sed -n 's/^#define VERSION \([0-9]*\).*/\1/p' "$HERE/btlink/mgf-btlink.c")
cat > "$BTL_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.github.macgamefix.btlink</string>
  <key>CFBundleName</key><string>MacGameFix Bluetooth Link</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleShortVersionString</key><string>$BTL_VERSION</string>
  <key>CFBundleVersion</key><string>$BTL_VERSION</string>
  <key>SMAuthorizedClients</key><array>
    <string>identifier "io.github.macgamefix" and anchor apple generic and certificate leaf[subject.OU] = "8S57F2XC5G"</string>
  </array>
</dict></plist>
PLIST
clang -O2 -Wall -Wextra -arch arm64 -mmacosx-version-min=14.0 -o "$BTL" "$HERE/btlink/mgf-btlink.c" \
  -framework CoreFoundation -Wl,-sectcreate,__TEXT,__info_plist,"$BTL_PLIST"
rm -f "$BTL_PLIST"
if [ "$SIGN_ID" != - ]; then
  codesign --force --options runtime --timestamp --identifier io.github.macgamefix.btlink --sign "$SIGN_ID" "$BTL"
else
  codesign --force --identifier io.github.macgamefix.btlink --sign - "$BTL"
fi

echo "==> Info.plist"
if [ -n "$UPDATES_BASE" ] && [ -n "$UPDATES_SECRET" ]; then
  echo "    a newer MacGameFix is asked of $UPDATES_BASE"
else
  echo "    note: no $UPDATES_CONF with BASE and SECRET, so this build asks GitHub whether there is a newer MacGameFix"
fi
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>MacGameFixPrereleaseTag</key><string>$PRERELEASE_TAG</string>
  <key>MacGameFixUpdatesBase</key><string>$UPDATES_BASE</string>
  <key>MacGameFixUpdatesSecret</key><string>$UPDATES_SECRET</string>
  <key>MacGameFixRowsSchemaVersion</key><integer>1</integer>
  <key>CFBundleName</key><string>MacGameFix</string>
  <key>CFBundleDisplayName</key><string>MacGameFix</string>
  <key>CFBundleIdentifier</key><string>io.github.macgamefix</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>MacGameFixGamesReportSchemaVersion</key><integer>1</integer>
  <key>CFBundleExecutable</key><string>MacGameFix</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
</dict></plist>
PLIST

# RaccoonBot's raccoon, the same one the menu bar draws. AppIcon.icon is the
# Icon Composer source; with Xcode's actool it becomes Assets.car (the icon
# macOS 26 and later show) and AppIcon.icns. Without Xcode, the committed
# AppIcon.icns, which actool made from the same source.
echo "==> icon"
if ACTOOL="$(xcrun --find actool 2>/dev/null)" && [ -d "$HERE/AppIcon.icon" ]; then
  "$ACTOOL" "$HERE/AppIcon.icon" --compile "$RES" --app-icon AppIcon \
    --output-partial-info-plist "$CACHE/icon-partial.plist" --platform macosx \
    --minimum-deployment-target 14.0 --development-region en > /dev/null
elif [ -f "$HERE/AppIcon.icns" ]; then
  cp "$HERE/AppIcon.icns" "$RES/AppIcon.icns"
else
  echo "    note: app/AppIcon.icns is missing, so this build has no icon"
fi

# The app is GPL-3.0-or-later, and the licence travels with it.
cp "$ROOT/LICENSE" "$RES/LICENSE"

echo "==> bundling ${#PAYLOAD[@]} files"
for f in "${PAYLOAD[@]}"; do
  cp -a "$ROOT/fixes/$f" "$RES/$f"
done
for s in "${SCRIPTS[@]}" notproton-every-game.sh notproton-game-fixes-ahead.sh; do chmod +x "$RES/$s"; done
for f in "${PLUGINS[@]}"; do
  cp -a "$ROOT/fixes/$f" "$RES/$f"
done
cp "$STAGE/games.json" "$RES/games.json"
# The Controllers tab's presets: options measured per title.
python3 -I -c 'import json,sys; json.load(open(sys.argv[1]))' "$HERE/pad-presets.json" || { echo "pad-presets.json is not valid JSON"; exit 1; }
cp "$HERE/pad-presets.json" "$RES/pad-presets.json"

# The Wine modules (engine/): their installer, and every built module with
# engine-modules.json, as bundle-engine.py lays them out.
echo "==> Wine modules"
cp -a "$ROOT/engine/engine-modules.sh" "$RES/engine-modules.sh"
ENGINE=(engine-modules.sh engine-modules.json)
/usr/bin/python3 "$HERE/bundle-engine.py" "$ROOT/engine/modules" "$RES" > "$STAGE/engine-names"
while IFS= read -r n; do ENGINE+=("$n"); done < "$STAGE/engine-names"
[ -f "$RES/engine-modules.json" ] || { echo "error: the Wine modules could not be bundled" >&2; exit 1; }
echo "    ${#ENGINE[@]} files"

# catalog.json, modules.json and plugins.json: what each catalog is -- built now, so a
# newer build wins -- and every file with its hash. The agent compares a release's
# catalogs with them, each on its own: the game fixes, the Wine modules, the NotProton plugins.
# "notes" is what the catalog brings, a line for each thing, as fixes/WHATS-NEW.txt and
# engine/WHATS-NEW.txt say it when the catalog is built: the app shows it with the
# update, and the agent in its notification. Lines that start with # are not carried.
manifest() { # <name> <minimum app> <notes file> <files...>
  /usr/bin/python3 - "$RES" "$@" <<'PY'
import hashlib, json, pathlib, sys, time
res, out, minimum, notes, names = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3], pathlib.Path(sys.argv[4]), sys.argv[5:]
files = {n: hashlib.sha256((res / n).read_bytes()).hexdigest() for n in names}
manifest = {"version": int(time.time()), "minimumApp": minimum, "files": files}
if notes.is_file():
    said = "\n".join(l.rstrip() for l in notes.read_text().splitlines() if l.strip() and not l.startswith("#"))
    if said:
        manifest["notes"] = said
json.dump(manifest, open(res / out, "w"), indent=2, sort_keys=True)
PY
}
manifest catalog.json "$CATALOG_MIN_APP" "$ROOT/fixes/WHATS-NEW.txt" games.json "${PAYLOAD[@]}"
manifest modules.json "$MODULES_MIN_APP" "$ROOT/engine/WHATS-NEW.txt" "${ENGINE[@]}"
manifest plugins.json "$PLUGINS_MIN_APP" "$ROOT/fixes/PLUGINS-WHATS-NEW.txt" "${PLUGINS[@]}"

# No entitlements. Read from the code, the hardened runtime asks for one only
# for what the app does not do: it compiles no code at run time (no JIT), loads
# no library of its own (no dlopen; only the system's frameworks), sends no Apple
# Events, and records nothing (the pad test plays to the pad's audio output,
# never from an input). The agent's paths in test-automation.sh run under it;
# the window and the pad test have not been run under it yet.
# What it does run is other programs, each under its own signature: /bin/bash
# for the installers, codesign, ditto, ps, launchctl and lsregister; it downloads
# with URLSession and opens links and System Settings with NSWorkspace.
# No --deep either: the Mach-O files it carries are signed already, and signing
# them here would change the bundle's copies (WHO SIGNS IT, above).
if [ "$SIGN_ID" != - ]; then
  echo "==> signing with $SIGN_NAME: hardened runtime, secure timestamp"
  codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP"
  codesign --verify --deep --strict --verbose=2 "$APP" 2>&1 | sed 's/^/    /'
  "$ROOT/tools/check-signatures.sh" "$APP" "$SIGN_TEAM" > "$STAGE/signatures" || {
    cat "$STAGE/signatures" >&2
    echo "error: a Mach-O in the app is not signed with $SIGN_NAME; tools/sign-payload.sh signs the payload" >&2
    exit 1
  }
  tail -1 "$STAGE/signatures"
else
  echo "==> signing ad hoc: $SIGN_WHY. A download of this build is blocked on its first launch (docs/app.md: Opening it the first time), and app/notarize.sh refuses it"
  codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || \
    echo "    note: ad-hoc signing failed"
fi

# The payload must be byte for byte what fixes/ holds, for the reason the other
# two apps check it: a copy taken from a build outlives the build it came from.
for f in "${PAYLOAD[@]}" "${PLUGINS[@]}"; do
  cmp -s "$ROOT/fixes/$f" "$RES/$f" || { echo "error: $f in the bundle differs from fixes/$f" >&2; exit 1; }
done
cmp -s "$ROOT/engine/engine-modules.sh" "$RES/engine-modules.sh" \
  || { echo "error: engine-modules.sh in the bundle differs from engine/" >&2; exit 1; }
echo "==> the payload is byte-identical to fixes/ and engine/"

# The release's catalog: catalog.zip, catalog.json and its signature, for the
# agent of every installed MacGameFix to take without a new app.
if [ -f "$SIGNING_KEY" ]; then
  rm -rf "$HERE/dist"
  "$MACOS/MacGameFix" --make-catalog "$HERE/dist" --key "$SIGNING_KEY"
  echo "==> release catalogs in $HERE/dist: attach catalog.zip, catalog.json, catalog.json.sig, modules.zip,"
  echo "    modules.json, modules.json.sig, plugins.zip, plugins.json and plugins.json.sig to the release"
else
  echo "    note: no signing key at $SIGNING_KEY, so no release catalog; installed apps keep theirs"
fi
echo
echo "built: $APP"
[ "$SIGN_ID" = - ] || echo "to notarise it and write the release's app zip: app/notarize.sh (app/notarize.sh --dry-run stops before sending anything)"
