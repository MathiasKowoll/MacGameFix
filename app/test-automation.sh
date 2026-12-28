#!/usr/bin/env bash
# The automation, offline: the Wine modules put into a runner and taken out, a
# signed catalog taken or refused, and the agent
# keeping a marked fix applied across game updates, while Steam writes the game,
# while the game runs, and when the installer fails, waiting for a recipe for a
# macOS game's new build until a catalog brings one, and left alone where that
# game's installer refuses; and a fix's report, with the two forms Games opens
# with it; and a newer MacGameFix found, refused when it is not signed as this
# one is, and put in a copy of this app's place. Nothing here touches the
# real Steam libraries or GitHub: MACGAMEFIX_HOME points everything at a
# throwaway home, and the fixes catalog is a fake one signed with a test key.
#
# Usage: app/test-automation.sh  (after app/build-app.sh)
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
BIN="$HERE/MacGameFix.app/Contents/MacOS/MacGameFix"
[ -x "$BIN" ] || { echo "build MacGameFix.app first (build-app.sh)" >&2; exit 1; }
# Every plugin activated (AutoSettings.activePlugins; installing is not activating since 2026-12-20):
# these tests write automatic.json over many times, so MACGAMEFIX_ACTIVE_PLUGINS stands in for it.
# The checks of activation itself run without it (env -u).
export MACGAMEFIX_ACTIVE_PLUGINS=all
T="${KEEP_T:-$(mktemp -d)}"
trap '[ "${GAME_PID:-0}" -gt 0 ] && kill "$GAME_PID" 2>/dev/null; [ "${STUB_PID:-0}" -gt 0 ] && kill "$STUB_PID" 2>/dev/null; [ -n "${KEEP:-}" ] || rm -rf "$T"' EXIT
export MACGAMEFIX_HOME="$T/home"
# What the Steam store says of each app, saved: no test asks the network.
export MACGAMEFIX_STORE_DIR="$T/store"
# Where macOS keeps each game's compiled shaders: a folder of the test's, never the real one.
export MACGAMEFIX_CACHE_DIR="$T/cache"
mkdir -p "$MACGAMEFIX_STORE_DIR"
# The SMC the fan helper reads (app/fans/mgf-fans.c): a file of the test's with two fans, so that
# nothing here reads or writes the Mac's own, also where the app asks the helper how many fans
# there are.
export MGF_FANS_FAKE_SMC="$T/fake-smc"
printf 'FNum ui8 2\nF0Md ui8 0 locked\nF1Md ui8 0 locked\nF0Mx flt 5777\nF1Mx flt 5777\nF0Tg flt 0\nF1Tg flt 0\nFtst ui8 0\n' > "$MGF_FANS_FAKE_SMC"
# Every pass of the agent asks whether there is a newer MacGameFix: a release of this
# very version answers, so none of them asks the site or GitHub.
APPV="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$HERE/MacGameFix.app/Contents/Info.plist")"
export MACGAMEFIX_APP_SOURCE="$T/app-none"
mkdir -p "$MACGAMEFIX_APP_SOURCE"
printf '{"tag_name":"v%s","assets":[]}' "$APPV" > "$MACGAMEFIX_APP_SOURCE/release.json"
printf '{"4242":{"success":true,"data":{"categories":[{"id":28,"description":"Full controller support"}]}}}' > "$MACGAMEFIX_STORE_DIR/4242.json"
SUPPORT="$MACGAMEFIX_HOME/Library/Application Support"
GAME="$SUPPORT/Steam/steamapps/common/Fake Game"
MANIFEST="$SUPPORT/Steam/steamapps/appmanifest_4242.acf"
mkdir -p "$GAME" "$SUPPORT/MacGameFix"
touch "$GAME/FakeGame.exe"
fail=0
ok() { echo "  ok    $1"; }
bad() { echo "  FAIL  $1"; fail=1; }
check() { if eval "$1"; then ok "$2"; else bad "$2"; fi; }
steam() { # buildid, StateFlags
  printf '"AppState"\n{\n\t"appid"\t\t"4242"\n\t"name"\t\t"Fake Game"\n\t"StateFlags"\t\t"%s"\n\t"installdir"\t\t"Fake Game"\n\t"buildid"\t\t"%s"\n}\n' "$2" "$1" > "$MANIFEST"
}
agent() { "$BIN" --agent-once 2>&1; }
menu() { "$BIN" --menu-report 2>&1; }
# A refusal exits 1; what is checked is what it says.
update() { "$BIN" --update-from "$@" 2>&1 || true; }
has() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }

# The Wine modules, from the bundle's own catalog (no catalog is downloaded yet):
# a fake NotProton runner of a build the catalog carries, with both sides, and
# one of a build it does not.
echo "== the Wine modules"
RUNNER="$SUPPORT/notproton/runners/crossover-27.0.0.41073-fex/CrossOver"
OTHER="$SUPPORT/notproton/runners/crossover-27.0.0.1-fex/CrossOver"
for side in x86_64 aarch64; do mkdir -p "$RUNNER/lib/wine/$side-unix" "$RUNNER/lib/wine/$side-windows"; done
mkdir -p "$OTHER/lib/wine/x86_64-unix"
printf 'x wine-11.17-8909 x' > "$RUNNER/lib/wine/x86_64-unix/ntdll.so"
printf 'x wine-11.17-8909 x' > "$OTHER/lib/wine/x86_64-unix/ntdll.so"
mkdir -p "$RUNNER/etc" "$OTHER/etc"
printf '"BuildTag" = "cxpreview-20261015-rc1"\n' > "$RUNNER/etc/CrossOver.conf"
printf '"BuildTag" = "cxpreview-20261099-rc1"\n' > "$OTHER/etc/CrossOver.conf"
ENGINE_FILES="x86_64-windows/winebus.sys x86_64-windows/mmdevapi.dll x86_64-windows/hidclass.sys x86_64-unix/winecoreaudio.so
  x86_64-unix/winebus.so aarch64-windows/winebus.sys aarch64-windows/mmdevapi.dll aarch64-windows/hidclass.sys
  aarch64-unix/winecoreaudio.so aarch64-unix/winebus.so
  x86_64-windows/xinput1_1.dll x86_64-windows/xinput1_2.dll x86_64-windows/xinput1_3.dll x86_64-windows/xinput1_4.dll
  x86_64-windows/xinput9_1_0.dll x86_64-windows/xinputuap.dll aarch64-windows/xinput1_1.dll aarch64-windows/xinput1_2.dll
  aarch64-windows/xinput1_3.dll aarch64-windows/xinput1_4.dll aarch64-windows/xinput9_1_0.dll aarch64-windows/xinputuap.dll"
for f in $ENGINE_FILES; do echo "CodeWeavers' $f" > "$RUNNER/lib/wine/$f"; done
engine() { "$BIN" --engine-report 2>&1 | grep -F "runner · CrossOver Preview $1 |" || true; }
check 'has "$(engine 20261015)" "| fex | absent"' "a runner of a carried build, both sides, is absent, named by its Preview's date"
check 'has "$(engine 20261099)" "noModules"' "a runner of a build with no modules says so"
# 20261015 (41073) is an older Preview: its modules are kept (engine/support.json) for its NotProton
# runner alone, not maintained.
check 'has "$(engine 20261015)" "| kept" && ! has "$(engine 20261099)" "| kept"' "a runner of a Preview that is only kept says so, and one with no modules does not"
# 20261223 (41531): NotProton's runner and the CrossOver Preview app are both maintained (the latest
# Preview's app since 2026-11-28; from 2026-12-08 the only CrossOver app that is). 20261211 (41428),
# the Preview before it, is kept from 2026-12-24: its runner says so.
KR="$SUPPORT/notproton/runners/crossover-27.0.0.41531-fex/CrossOver"
OR="$SUPPORT/notproton/runners/crossover-27.0.0.41428-fex/CrossOver"
KA="$MACGAMEFIX_HOME/Applications/CrossOver Preview Latest.app"; KX="$KA/Contents/SharedSupport/CrossOver"
for root in "$KR" "$KX" "$OR"; do
  mkdir -p "$root/lib/wine/x86_64-unix" "$root/etc"
  printf 'x wine-12.0-rc2-1 x' > "$root/lib/wine/x86_64-unix/ntdll.so"
  printf '"BuildTag" = "cxpreview-20261223-rc1"\n' > "$root/etc/CrossOver.conf"
done
printf 'x wine-11.23-1 x' > "$OR/lib/wine/x86_64-unix/ntdll.so"
printf '"BuildTag" = "cxpreview-20261211-rc1"\n' > "$OR/etc/CrossOver.conf"
/usr/libexec/PlistBuddy -c 'Add :CFBundleVersion string 27.0.0.41531' "$KA/Contents/Info.plist" >/dev/null
KREP="$("$BIN" --engine-report 2>&1)"
krunner="$(printf '%s\n' "$KREP" | grep -F "runner · CrossOver Preview 20261223 |" || true)"
kapp="$(printf '%s\n' "$KREP" | grep -F "CrossOver Preview 20261223" | grep -v -F "runner ·" || true)"
orunner="$(printf '%s\n' "$KREP" | grep -F "runner · CrossOver Preview 20261211 |" || true)"
check '[ -n "$krunner" ] && ! has "$krunner" "| kept" && [ -n "$kapp" ] && ! has "$kapp" "| kept"' "41531: NotProton's runner and the CrossOver Preview app are both maintained"
check '! has "$kapp" "not kept up"' "and the CrossOver Preview app is kept up"
check 'has "$orunner" "| kept"' "41428, the Preview before it, is kept"
# MacGameFix keeps up the latest CrossOver Preview alone (the user, 2026-12-08): the bundle has no
# modules for the stable CrossOver 26.3, and 41073's are for its NotProton runner, not its app. Each
# such app says so, with nothing to install.
K26="$MACGAMEFIX_HOME/Applications/CrossOver.app"; K73="$MACGAMEFIX_HOME/Applications/CrossOver Preview Old.app"
for app in "$K26" "$K73"; do mkdir -p "$app/Contents/SharedSupport/CrossOver/lib/wine/x86_64-unix" "$app/Contents/SharedSupport/CrossOver/etc"; done
printf 'x wine-11.0-1 x' > "$K26/Contents/SharedSupport/CrossOver/lib/wine/x86_64-unix/ntdll.so"
printf 'x wine-11.17-8909 x' > "$K73/Contents/SharedSupport/CrossOver/lib/wine/x86_64-unix/ntdll.so"
printf '"BuildTag" = "cxpreview-20261015-rc1"\n' > "$K73/Contents/SharedSupport/CrossOver/etc/CrossOver.conf"
/usr/libexec/PlistBuddy -c 'Add :CFBundleVersion string 26.3.0.39832' "$K26/Contents/Info.plist" >/dev/null
/usr/libexec/PlistBuddy -c 'Add :CFBundleVersion string 27.0.0.41073' "$K73/Contents/Info.plist" >/dev/null
KREP="$("$BIN" --engine-report 2>&1)"
k26="$(printf '%s\n' "$KREP" | grep -F "CrossOver 26.3 |" | grep -v -F "runner ·" || true)"
k73="$(printf '%s\n' "$KREP" | grep -F "CrossOver Preview 20261015 |" | grep -v -F "runner ·" || true)"
check '[ -n "$k26" ] && has "$k26" "| not kept up" && has "$k26" "| controls noModules"' "the bundle keeps nothing up for a CrossOver 26.3 app: not kept up, nothing to install"
check '[ -n "$k73" ] && has "$k73" "| not kept up" && has "$k73" "| controls noModules"' "nor for an app of the older Preview whose runner it keeps"
rm -rf "$KA" "$K26" "$K73" "$SUPPORT/notproton/runners/crossover-27.0.0.41531-fex" "$SUPPORT/notproton/runners/crossover-27.0.0.41428-fex"
"$BIN" --engine-install "$RUNNER" >/dev/null 2>&1 || true
same=1
for f in $ENGINE_FILES; do
  cmp -s "$RUNNER/lib/wine/$f" "$HERE/MacGameFix.app/Contents/Resources/engine-27.0.0.41073-$(printf '%s' "$f" | tr / -)" || same=0
done
check '[ "$same" = 1 ] && has "$(engine 20261015)" "installed"' "installing puts both sides' modules in"
check '[ "$(cat "$SUPPORT/MacGameFix/engine-backup/crossover-27.0.0.41073-fex/x86_64-windows/winebus.sys")" = "CodeWeavers'"'"' x86_64-windows/winebus.sys" ]' "and keeps CrossOver's own"
printf 'x wine-11.0-1 x' > "$RUNNER/lib/wine/x86_64-unix/ntdll.so"
check 'has "$(engine 20261015)" "noModules"' "a runner whose Wine is not the build's is refused"
printf 'x wine-11.17-8909 x' > "$RUNNER/lib/wine/x86_64-unix/ntdll.so"
# A development build left in a runner is neither CrossOver's nor ours: installing
# again replaces it and keeps CrossOver's own as it was.
echo "a development build" > "$RUNNER/lib/wine/x86_64-unix/winebus.so"
"$BIN" --engine-install "$RUNNER" >/dev/null 2>&1 || true
check '[ "$(cat "$SUPPORT/MacGameFix/engine-backup/crossover-27.0.0.41073-fex/x86_64-unix/winebus.so")" = "CodeWeavers'"'"' x86_64-unix/winebus.so" ] && has "$(engine 20261015)" "installed"' "a development build in a module's place does not replace CrossOver's own kept file"
"$BIN" --engine-remove "$RUNNER" >/dev/null 2>&1 || true
check '[ "$(cat "$RUNNER/lib/wine/aarch64-unix/winecoreaudio.so")" = "CodeWeavers'"'"' aarch64-unix/winecoreaudio.so" ] && [ "$(cat "$RUNNER/lib/wine/x86_64-unix/winebus.so")" = "CodeWeavers'"'"' x86_64-unix/winebus.so" ] && has "$(engine 20261015)" "absent"' "removing puts CrossOver's own back"
# A CrossOver without one of the files: removing takes ours out again.
rm -f "$RUNNER/lib/wine/aarch64-unix/winebus.so"
"$BIN" --engine-install "$RUNNER" >/dev/null 2>&1 || true
"$BIN" --engine-remove "$RUNNER" >/dev/null 2>&1 || true
check '[ ! -e "$RUNNER/lib/wine/aarch64-unix/winebus.so" ] && has "$(engine 20261015)" "absent"' "a file CrossOver did not have is taken out again"
rm -rf "$SUPPORT/notproton"

# A catalog with one fake fix: a marker in the game folder, or a failure when
# the folder holds FAIL; with NOCARRIER, --status gives no word, and says why with
# what the file holds, on an "error:" line as the installers do, when it holds anything.
RES="$T/res"
mkdir -p "$RES"
cat > "$RES/install-fake.sh" <<'SH'
#!/bin/bash
# Build 2 of the fake fix; a marker holding anything else is an older build.
dir="$1"
case "${2:-}" in
  --status)
    if [ -f "$dir/NOCARRIER" ]; then
      if [ -s "$dir/NOCARRIER" ]; then
        echo "error: $(cat "$dir/NOCARRIER")" >&2
        echo "       Set MGVF_CX to its CrossOver folder. Nothing was changed." >&2
      fi
      exit 1
    fi
    if [ ! -f "$dir/fixed.marker" ]; then echo absent
    elif [ "$(cat "$dir/fixed.marker")" = 2 ]; then echo installed
    else echo outdated; fi
    exit 0 ;;
  --restore) rm -f "$dir/fixed.marker"; exit 0 ;;
esac
echo "installing into $dir"
# As an installer that takes minutes says how far it is, when it is asked to.
if [ "${MGVF_PROGRESS:-0}" = 1 ]; then echo "MGVF-PROGRESS 1 2"; fi
if [ -f "$dir/FAIL" ]; then echo "cannot write $dir/fake.dll"; exit 1; fi
echo 2 > "$dir/fixed.marker"
SH
# A fix that also writes a key into the prefix it is given, as the Kingdom
# Hearts and NieR installers do.
cat > "$RES/install-fakekeys.sh" <<'SH'
#!/bin/bash
dir="$1"; pfx="${MGVF_BOTTLE:?no prefix given}"
case "${2:-}" in
  --status)
    if [ -f "$dir/keys.marker" ] && [ -f "$pfx/fake.key" ]; then echo installed
    elif [ -f "$dir/keys.marker" ] || [ -f "$pfx/fake.key" ]; then echo half
    else echo absent; fi
    exit 0 ;;
  --restore) rm -f "$dir/keys.marker" "$pfx/fake.key"; exit 0 ;;
esac
echo "installing into $dir and $pfx"
echo 1 > "$dir/keys.marker"; touch "$pfx/fake.key"
SH
# A fix made for each build of a macOS game, as Cyberpunk 2077's is: the game's
# build is in its app, and the catalog's fakeapp.recipes lists the builds it has
# a recipe for. Every install it is asked for is written down in "runs". A file
# "blocked" or "half" in the game folder holds the reason it gives on a "Why:"
# line, as Cyberpunk 2077's does for an executable changed outside MacGameFix
# or a Mac the fix is not for, and it then refuses to install.
cat > "$RES/install-fakeapp.sh" <<'SH'
#!/bin/bash
dir="$1"; HERE="$(cd "$(dirname "$0")" && pwd)"
build="$(cat "$dir/FakeNative.app/Contents/build")"
echo "Game build: $build"
case "${2:-}" in --status|--restore) ;; *) echo "$build" >> "$dir/runs" ;; esac
for word in blocked half; do
  [ -f "$dir/$word" ] || continue
  case "${2:-}" in --status) echo "Why: $(cat "$dir/$word")"; echo "$word"; exit 0 ;; esac
  echo "error: $(cat "$dir/$word")"; exit 1
done
if ! /usr/bin/grep -qx "$build" "$HERE/fakeapp.recipes"; then
  case "${2:-}" in --status) echo norecipe; exit 0 ;; --restore) exit 0 ;; esac
  echo "no recipe for build $build"; exit 1
fi
case "${2:-}" in
  --status) [ -f "$dir/fixed.marker" ] && echo installed || echo absent; exit 0 ;;
  --restore) rm -f "$dir/fixed.marker"; exit 0 ;;
esac
touch "$dir/fixed.marker"
SH
printf '1\n' > "$RES/fakeapp.recipes"
# A fix with a DLL of its own, in its carrier's folder Bin, and a log it writes there
# (games.json's logs, an installer's MGVF-LOG line): what a fix's report reads.
cat > "$RES/install-fakedll.sh" <<'SH'
#!/bin/bash
dir="$1"; HERE="$(cd "$(dirname "$0")" && pwd)"
case "${2:-}" in
  --status)
    echo "looking at $dir/Bin/fake.dll"
    if [ ! -f "$dir/Bin/fake.dll" ]; then echo absent
    elif cmp -s "$dir/Bin/fake.dll" "$HERE/fakefix.dll"; then echo installed
    else echo outdated; fi
    exit 0 ;;
  --restore) rm -f "$dir/Bin/fake.dll"; exit 0 ;;
esac
cp "$HERE/fakefix.dll" "$dir/Bin/fake.dll"
SH
printf 'MZ the fake fix, build 1\n' > "$RES/fakefix.dll"
# Made for DXMT, with a codec only CrossOver Preview 27 ships; a second game
# whose fix writes registry keys; a third whose DLLs go into the prefix, as
# NINJA GAIDEN 3's do; a macOS game whose app its fix changes; and the fix above
# with a DLL and a log of its own.
cat > "$RES/games.json" <<'JSON'
{"games": [{"name": "Fake Game", "exe": "FakeGame.exe", "carrierDir": "", "script": "install-fake.sh",
  "needsPrefix": false, "symptom": "test", "backend": "dxmt", "gptk": "", "gptkAlso": "",
  "codecShippedBy": "CrossOver Preview 27", "engineFreeOn": "", "notNeededFrom": "", "why": ""},
 {"name": "Fake Keys", "exe": "FakeKeys.exe", "carrierDir": "", "script": "install-fakekeys.sh",
  "needsPrefix": true, "symptom": "test", "backend": "d3dmetal", "gptk": "", "gptkAlso": "",
  "codecShippedBy": "", "engineFreeOn": "", "notNeededFrom": "", "why": ""},
 {"name": "Fake Prefix", "exe": "FakePrefix.exe", "carrierDir": "", "script": "install-fakekeys.sh",
  "needsPrefix": true, "scope": "prefix", "symptom": "test", "backend": "dxvk", "gptk": "", "gptkAlso": "",
  "codecShippedBy": "", "engineFreeOn": "", "notNeededFrom": "", "why": ""},
 {"name": "Fake Native", "exe": "FakeNative", "carrierDir": "FakeNative.app/Contents/MacOS", "script": "install-fakeapp.sh",
  "needsPrefix": false, "scope": "app", "symptom": "test", "backend": "", "gptk": "", "gptkAlso": "",
  "codecShippedBy": "", "engineFreeOn": "", "notNeededFrom": "", "why": ""},
 {"name": "Fake Fixed", "exe": "FakeFixed.exe", "alsoRuns": [], "logs": ["fake-fix.log"], "carrierDir": "Bin",
  "script": "install-fakedll.sh", "needsPrefix": false, "scope": "folder", "symptom": "test", "backend": "d3dmetal",
  "gptk": "", "gptkAlso": "", "codecShippedBy": "", "engineFreeOn": "", "notNeededFrom": "", "why": ""}],
 "testing": [{"name": "Fake Trial", "exe": "FakeGame.exe", "carrierDir": "", "script": "install-fake.sh",
  "needsPrefix": false, "symptom": "test", "backend": "d3dmetal", "gptk": "", "gptkAlso": "",
  "codecShippedBy": "", "engineFreeOn": "", "notNeededFrom": "", "why": "", "testing": "a friend",
  "credits": ["A Friend | https://example.invalid/fix"]},
  {"name": "Fake Hidden", "exe": "FakeHidden.exe", "carrierDir": "", "script": "install-fake.sh",
  "needsPrefix": false, "symptom": "test", "backend": "d3dmetal", "gptk": "", "gptkAlso": "",
  "codecShippedBy": "", "engineFreeOn": "", "notNeededFrom": "", "why": "", "testing": "a friend"}],
 "byHand": [{"name": "Fake Hand", "exe": "FakeHand.exe", "carrierDir": "", "script": "install-fake.sh",
  "needsPrefix": false, "symptom": "test", "backend": "d3dmetal", "gptk": "", "gptkAlso": "",
  "codecShippedBy": "", "engineFreeOn": "", "notNeededFrom": "", "why": "", "byHand": "It works for minutes."}]}
JSON
/usr/bin/python3 - "$RES" <<'PY'
import hashlib, json, pathlib, sys
res = pathlib.Path(sys.argv[1])
files = {n: hashlib.sha256((res / n).read_bytes()).hexdigest() for n in ("install-fake.sh", "install-fakekeys.sh", "install-fakeapp.sh", "fakeapp.recipes", "install-fakedll.sh", "fakefix.dll", "games.json")}
json.dump({"version": 4000000000, "minimumApp": "1.4.0", "files": files}, open(res / "catalog.json", "w"))
PY
PUB="$("$BIN" --new-signing-key "$T/test.key")"
"$BIN" --make-catalog "$T/release" --key "$T/test.key" --from "$RES" >/dev/null

echo "== a signed catalog"
cp -R "$T/release" "$T/zip-changed"; printf 'x' >> "$T/zip-changed/catalog.zip"
check 'has "$(update "$T/zip-changed" --pubkey "$PUB")" "catalog.zip does not match"' "a changed catalog.zip is refused"
cp -R "$T/release" "$T/json-changed"; sed -i '' 's/4000000000/4000000001/' "$T/json-changed/catalog.json"
check 'has "$(update "$T/json-changed" --pubkey "$PUB")" "not signed"' "a changed catalog.json is refused"
check 'has "$(update "$T/release")" "not signed"' "a catalog signed with another key is refused"
check '[ ! -e "$SUPPORT/MacGameFix/catalog/current" ]' "nothing refused was put in place"
check 'has "$(update "$T/release" --pubkey "$PUB")" "catalog 4000000000"' "a signed catalog is taken"
check '[ "$(readlink "$SUPPORT/MacGameFix/catalog/current")" = 4000000000 ] && [ -x "$SUPPORT/MacGameFix/catalog/current/install-fake.sh" ]' "and switched to, its installer executable"
check 'has "$(update "$T/release" --pubkey "$PUB")" "up to date"' "the same catalog again is up to date"

echo "== what each fix requires"
steam 1 4
games() { "$BIN" --games-report 2>&1; }
check 'has "$(games)" "Fake Game | runs on DXMT, its videos need CrossOver Preview 27, which ships their codec"' "a fix's requirements are said beside the game, and nothing is asked"
check '! has "$(games)" "Fake Trial"' "a fix being tested is not listed while the testing switch is off"
touch "$GAME/FakeHand.exe"
check 'has "$(games)" "Fake Hand | runs on D3DMetal | installed from the window only"' "a fix installed from the window only is listed, and says so"
rm -f "$GAME/FakeHand.exe"
printf '{"testingFixes":true,"updates":false}' > "$SUPPORT/MacGameFix/automatic.json"
check 'has "$(games)" "Fake Trial | runs on D3DMetal" && has "$(games)" "Fake Game |"' "with it on, the fix being tested is listed beside the others"
rm -f "$SUPPORT/MacGameFix/automatic.json"

echo "== the agent"
printf '{"kept":[{"name":"Fake Hand","folder":"%s"}],"updates":false}' "$GAME" > "$SUPPORT/MacGameFix/automatic.json"
steam 1 4; rm -f "$GAME/fixed.marker"; touch "$GAME/FakeHand.exe"
check '[ -z "$(agent)" ] && [ ! -f "$GAME/fixed.marker" ]' "a fix installed from the window only is never run by the agent, even marked Keep"
rm -f "$GAME/FakeHand.exe"
printf '{"kept":[{"name":"Fake Game","folder":"%s"}],"updates":false}' "$GAME" > "$SUPPORT/MacGameFix/automatic.json"
steam 1 4
check 'has "$(agent)" "ok Fake Game: The fix was missing" && [ -f "$GAME/fixed.marker" ]' "a marked fix that is missing is installed"
check '[ -z "$(agent)" ]' "nothing changed, nothing done"
rm -f "$GAME/fixed.marker"; steam 2 4
check 'has "$(agent)" "Steam changed the game" && [ -f "$GAME/fixed.marker" ]' "after a game update the fix is put back"
rm -f "$GAME/fixed.marker"; steam 3 1026
check '[ -z "$(agent)" ] && [ ! -f "$GAME/fixed.marker" ]' "not while Steam is still writing the game"
steam 3 4
check 'has "$(agent)" "back in place" && [ -f "$GAME/fixed.marker" ]' "once Steam is done"
# A process whose command line names the game's executable, as Wine's does.
mkdir -p "$T/run"; printf '#!/bin/bash\nsleep 60\n' > "$T/run/FakeGame.exe"; chmod +x "$T/run/FakeGame.exe"
"$T/run/FakeGame.exe" 60 & GAME_PID=$!
rm -f "$GAME/fixed.marker"; steam 4 4
check '[ -z "$(agent)" ] && [ ! -f "$GAME/fixed.marker" ]' "not while the game runs"
kill "$GAME_PID"; wait "$GAME_PID" 2>/dev/null || true; GAME_PID=0
check 'has "$(agent)" "back in place" && [ -f "$GAME/fixed.marker" ]' "once the game is closed"
rm -f "$GAME/fixed.marker"; touch "$GAME/FAIL"; steam 5 4
OUT="$(agent)"
check 'has "$OUT" "FAILED Fake Game: The installer failed (status 1)."' "a failing installer is reported"
REPORT="$(echo "$OUT" | sed -n 's/^report //p' | /usr/bin/python3 -c 'import sys, urllib.parse; print(urllib.parse.unquote(sys.stdin.read()))')"
check 'has "$REPORT" "issues/new" && has "$REPORT" "cannot write ~/Library"' "with a filled-in issue holding the installer output"
check 'has "$REPORT" "installing into" && ! has "$REPORT" "MGVF-PROGRESS"' "and none of the lines the installer says its progress with"
check '! has "$REPORT" "$MACGAMEFIX_HOME"' "and the home folder replaced by ~"
check '[ "$(/usr/bin/python3 -c "import json,sys; print(len(json.load(open(sys.argv[1]))[\"events\"]))" "$SUPPORT/MacGameFix/agent-state.json")" = 5 ]' "the agent's events are kept for the window"
OUT="$(menu)"
check 'has "$OUT" "summary | 1 to review" && has "$OUT" "Fake Game | Failed | The installer failed (status 1). | report"' "the menu bar counts the failure, and the window has it with its report"
check 'has "$OUT" "news | yes"' "and the menu bar shows its dot"
printf '{"kept":[{"name":"Fake Game","folder":"%s"}],"updates":false,"seen":9999999999}' "$GAME" > "$SUPPORT/MacGameFix/automatic.json"
check 'has "$(menu)" "news | no"' "until the window has been opened"
printf '{"kept":[{"name":"Fake Game","folder":"%s"}],"updates":false}' "$GAME" > "$SUPPORT/MacGameFix/automatic.json"

echo "== the agent, whatever runs the game"
# A settings file an older version wrote, with what the user said the game runs
# on: nothing of it is read any more, and the rest of the file still is.
printf '{"kept":[{"name":"Fake Game","folder":"%s"}],"updates":false,"runtimes":{"%s|Fake Game":{"source":"your choice","build":"26.3.0.39832","backend":"d3dmetal","noD3DMetal":false,"setUpHere":false}}}' "$GAME" "$GAME" > "$SUPPORT/MacGameFix/automatic.json"
rm -f "$GAME/FAIL" "$GAME/fixed.marker"; steam 6 4
check 'has "$(agent)" "back in place" && [ -f "$GAME/fixed.marker" ]' "the fix goes back into the game folder whatever runs the game"
check 'has "$(menu)" "summary | 1 in place"' "and the menu bar counts it in place"
printf '{"kept":[{"name":"Fake Game","folder":"%s"},{"name":"Gone Game","folder":"%s"}],"updates":false}' "$GAME" "$T/gone" > "$SUPPORT/MacGameFix/automatic.json"
OUT="$(menu)"
check 'has "$OUT" "summary | 1 to review" && has "$OUT" "Gone Game | Folder not found"' "a marked game whose folder is gone is to review"

echo "== an older build of a fix"
printf '{"kept":[{"name":"Fake Game","folder":"%s"}],"updates":false}' "$GAME" > "$SUPPORT/MacGameFix/automatic.json"
echo 1 > "$GAME/fixed.marker"; steam 7 4
check 'has "$(agent)" "ok Fake Game: The fix is updated to the newer build." && [ "$(cat "$GAME/fixed.marker")" = 2 ]' "an older build in the game folder is replaced with the catalog's"

echo "== an installer that gives no word"
# As FH6's did on 2026-12-12, when its prefix named a runner NotProton had replaced: the reason is
# the installer's own, not that nothing was found in the game folder.
printf 'could not identify the CrossOver/NotProton runner for this prefix' > "$GAME/NOCARRIER"; steam 8 4
OUT="$(agent)"
check 'has "$OUT" "FAILED Fake Game: The installer stopped before it could check the fix; the report has its reason." && ! has "$(echo "$OUT" | sed -n "/^FAILED/p")" "MGVF_CX"' "the agent says the installer stopped, not that nothing was found, and keeps its words for the report"
REPORT="$(echo "$OUT" | sed -n 's/^report //p' | /usr/bin/python3 -c 'import sys, urllib.parse; print(urllib.parse.unquote(sys.stdin.read()))')"
check 'has "$REPORT" "error: could not identify the CrossOver/NotProton runner" && has "$REPORT" "Set MGVF_CX to its CrossOver folder."' "and its report holds the installer's error with the line under it"
check 'has "$("$BIN" --games-rows 2>&1)" "The installer stopped before it could check the fix here." && ! has "$("$BIN" --games-rows 2>&1)" "ride on"' "and the window says so beside the game"
: > "$GAME/NOCARRIER"; steam 9 4
check 'has "$(agent)" "FAILED Fake Game: The installer found nothing in the game folder for the fix to ride on."' "one that says nothing keeps the general reason"
rm -f "$GAME/NOCARRIER"; steam 10 4
check 'has "$(agent)" "ok Fake Game: The fix is in place."' "and once it answers again, the fix in place is said"
# Kept again in the window after the fix was taken out (KeptGame.since, 2.1.1): looked at in the next
# pass, though nothing changed. Until then it waited for a change or the six-hour recheck.
rm -f "$GAME/fixed.marker"
check '[ -z "$(agent)" ] && [ ! -f "$GAME/fixed.marker" ]' "a fix taken out with nothing changed is not looked at again before the recheck"
SINCE="$(/usr/bin/python3 -c 'import time; print(time.time() - 978307200)')"
printf '{"kept":[{"name":"Fake Game","folder":"%s","since":%s}],"updates":false}' "$GAME" "$SINCE" > "$SUPPORT/MacGameFix/automatic.json"
check 'has "$(agent)" "ok Fake Game: The fix was missing and is back in place." && [ -f "$GAME/fixed.marker" ]' "kept again since the last look, it is looked at in the next pass and put back"
check '[ -z "$(agent)" ]' "and not again in the pass after it"
printf '{"kept":[{"name":"Fake Game","folder":"%s"}],"updates":false}' "$GAME" > "$SUPPORT/MacGameFix/automatic.json"

echo "== a fix that writes registry keys, into more than one prefix"
KEYS="$SUPPORT/Steam/steamapps/common/Fake Keys"; KEYS2="$T/elsewhere/Fake Keys"
PA="$T/prefix-a"; PB="$T/prefix-b"; PC="$T/prefix-c"
mkdir -p "$KEYS" "$KEYS2" "$PA" "$PB" "$PC"; touch "$KEYS/FakeKeys.exe" "$KEYS2/FakeKeys.exe"
# As a version before 1.5.1 wrote it: one prefix.
printf '{"kept":[{"name":"Fake Keys","folder":"%s","prefix":"%s"}],"updates":false}' "$KEYS" "$PA" \
  > "$SUPPORT/MacGameFix/automatic.json"
check 'has "$(agent)" "ok Fake Keys: The fix was missing" && [ -f "$PA/fake.key" ] && [ ! -f "$PB/fake.key" ]' "a game kept with the one prefix an older version saved still gets it"
printf '{"kept":[{"name":"Fake Keys","folder":"%s","prefix":"%s"},{"name":"Fake Keys","folder":"%s","prefixes":["%s","%s"]}],"updates":false}' \
  "$KEYS" "$PA" "$KEYS2" "$PB" "$PC" > "$SUPPORT/MacGameFix/automatic.json"
check 'has "$(agent)" "ok Fake Keys: The fix was missing" && [ -f "$KEYS2/keys.marker" ] && [ -f "$PB/fake.key" ] && [ -f "$PC/fake.key" ]' "with two prefixes chosen, the keys go into both"
check 'has "$(menu)" "summary | 2 in place"' "and the menu bar counts both games in place"

echo "== a fix whose DLLs go into the prefix"
FP="$SUPPORT/Steam/steamapps/common/Fake Prefix"
mkdir -p "$FP" "$SUPPORT/Steam/steamapps/compatdata/4343/pfx"; touch "$FP/FakePrefix.exe" "$SUPPORT/Steam/steamapps/compatdata/4343/pfx/user.reg"
printf '"AppState"\n{\n\t"appid"\t\t"4343"\n\t"name"\t\t"Fake Prefix"\n\t"StateFlags"\t\t"4"\n\t"installdir"\t\t"Fake Prefix"\n}\n' \
  > "$SUPPORT/Steam/steamapps/appmanifest_4343.acf"
check 'has "$(games)" "Fake Prefix | runs on DXVK | DLLs into the Steam Play prefix (4343)"' "its DLLs are said to go into the game's Steam Play prefix"
rm -rf "$FP" "$SUPPORT/Steam/steamapps/compatdata/4343" "$SUPPORT/Steam/steamapps/appmanifest_4343.acf"
check 'has "$(games)" "Fake Game |" && ! has "$(games)" "Fake Prefix"' "and a game that is not on disk is not listed"
printf '{"kept":[{"name":"Fake Game","folder":"%s"}],"updates":false}' "$GAME" > "$SUPPORT/MacGameFix/automatic.json"

echo "== a fix for a macOS game's app, made for each build of the game"
# The executable's name stays out of every command line here: the agent takes a
# process naming it for the game running.
FN="$SUPPORT/Steam/steamapps/common/Fake Native"
mkdir -p "$FN/FakeNative.app/Contents/MacOS"; touch "$FN/FakeNative.app/Contents/MacOS/FakeNative"
native() { # the build: Steam's buildid, and the app's own
  printf '"AppState"\n{\n\t"appid"\t\t"4545"\n\t"name"\t\t"Fake Native"\n\t"StateFlags"\t\t"4"\n\t"installdir"\t\t"Fake Native"\n\t"buildid"\t\t"%s"\n}\n' "$1" \
    > "$SUPPORT/Steam/steamapps/appmanifest_4545.acf"
  echo "$1" > "$FN/FakeNative.app/Contents/build"
}
native 2
check 'has "$(games)" "Fake Native | macOS app; changes its executable"' "a fix that changes a macOS game's app says so beside the game"
printf '{"kept":[{"name":"Fake Native","folder":"%s"}],"updates":false,"modulesUpdates":false}' "$FN" > "$SUPPORT/MacGameFix/automatic.json"
OUT="$(agent)"
check 'has "$OUT" "ok Fake Native: No recipe for this build yet; MacGameFix puts it back when one arrives." && ! has "$OUT" "FAILED" && ! has "$OUT" "report " && [ ! -e "$FN/runs" ]' "with no recipe for the game's build the agent waits: no installer run, no failure, no report"
check '[ -z "$(agent)" ]' "and nothing more while nothing changes"
# A newer catalog, still with no recipe for build 2: the agent looks again, and
# does not say it again.
recatalog() { # recatalog <dir> <version>: <dir>'s files, signed as that catalog
  /usr/bin/python3 - "$1" "$2" <<'PY'
import hashlib, json, pathlib, sys
res = pathlib.Path(sys.argv[1])
m = json.load(open(res / "catalog.json"))
m["version"] = int(sys.argv[2])
m["files"] = {n: hashlib.sha256((res / n).read_bytes()).hexdigest() for n in m["files"]}
json.dump(m, open(res / "catalog.json", "w"))
PY
  "$BIN" --make-catalog "$1.release" --key "$T/test.key" --from "$1" >/dev/null
}
cp -R "$RES" "$T/res-norecipe"; recatalog "$T/res-norecipe" 4000000001
check 'has "$(update "$T/res-norecipe.release" --pubkey "$PUB")" "catalog 4000000001"' "a newer catalog with still no recipe for that build is taken"
check '[ -z "$(agent)" ] && [ ! -e "$FN/runs" ] && has "$(menu)" "Fake Native | Waiting for a recipe"' "and the agent, looking again, says nothing twice for the same build"
OUT="$(menu)"
check 'has "$OUT" "Fake Native | Waiting for a recipe" && has "$OUT" "summary | 1 waiting for a recipe" && ! has "$OUT" "to review"' "the menu bar counts it waiting for a recipe, not to review"
native 3
check 'has "$(agent)" "ok Fake Native: No recipe for this build yet" && [ ! -e "$FN/runs" ]' "a Steam update to another build with no recipe is said again, once for that build"
# The next catalog carries a recipe for build 3.
cp -R "$RES" "$T/res-recipe"; printf '1\n3\n' > "$T/res-recipe/fakeapp.recipes"; recatalog "$T/res-recipe" 4000000002
check 'has "$(update "$T/res-recipe.release" --pubkey "$PUB")" "catalog 4000000002"' "a newer catalog with a recipe for that build is taken"
OUT="$(agent)"
check 'has "$OUT" "ok Fake Native: A recipe for this build arrived; the fix is in place." && [ -f "$FN/fixed.marker" ] && [ "$(cat "$FN/runs")" = 3 ] && has "$(menu)" "Fake Native | In place"' "and the agent installs the fix at its next look"
# After a game update, the executable patched outside MacGameFix: its installer
# refuses, and running it would fail at every look.
WHY_HALF="The executable is patched, but not by MacGameFix. Verify the game in Steam, then install here."
echo "$WHY_HALF" > "$FN/half"; native 4
OUT="$(agent)"
check 'has "$OUT" "ok Fake Native: $WHY_HALF" && ! has "$OUT" "FAILED" && ! has "$OUT" "report " && [ "$(cat "$FN/runs")" = 3 ]' "patched outside MacGameFix: the installer's reason, and no installer run, no failure, no report"
OUT="$(menu)"
check 'has "$OUT" "Fake Native | Cannot be installed here | $WHY_HALF" && ! has "$OUT" "$WHY_HALF | report"' "the menu bar has it to review, with that reason and no report"
# Six hours on, nothing changed: looked at again, and not said again.
/usr/bin/python3 - "$SUPPORT/MacGameFix/agent-state.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
for g in d["games"].values(): g["checked"] = g.get("checked", 0) - 7 * 3600
json.dump(d, open(sys.argv[1], "w"))
PY
check '[ -z "$(agent)" ] && [ "$(cat "$FN/runs")" = 3 ]' "and at the recheck hours later, nothing is run or said again"
WHY_CHIP="This Mac has an Apple M2 Pro. Apple lists MetalFX denoised upscaling for M3 and later."
rm -f "$FN/half"; echo "$WHY_CHIP" > "$FN/blocked"; native 5
OUT="$(agent)"
check 'has "$OUT" "ok Fake Native: $WHY_CHIP" && ! has "$OUT" "FAILED" && ! has "$OUT" "report " && [ "$(cat "$FN/runs")" = 3 ]' "blocked, on a Mac the fix is not for: the same, with that reason"
rm -rf "$FN" "$SUPPORT/Steam/steamapps/appmanifest_4545.acf"
printf '{"kept":[{"name":"Fake Game","folder":"%s"}],"updates":false}' "$GAME" > "$SUPPORT/MacGameFix/automatic.json"

echo "== the controllers' options"
export MACGAMEFIX_PAD_LOG="$T/pad.log"
P="$SUPPORT/MacGameFix"
padwrite() { "$BIN" --pad-write >/dev/null 2>&1; }
padreport() { "$BIN" --pad-report 2>&1; }
padwrite
check '[ -f "$P/pad.json" ] && has "$(cat "$P/pad.conf")" "bluetooth=wired" && has "$(cat "$P/pad.conf")" "motor_power=full" && has "$(cat "$P/pad.conf")" "edge_haptics_gain_cable=1.00" && has "$(cat "$P/pad.conf")" "edge_haptics_gain_bluetooth=1.00" && has "$(cat "$P/pad.conf")" "haptics_gain_bluetooth=1.00"' "every game's options start as measured, in pad.conf"
check 'has "$(cat "$P/pad.d/1593500.conf")" "edge=dualsense" && ! has "$(cat "$P/pad.d/1593500.conf")" "bluetooth="' "a game with a preset gets its own file, with only what differs"
check '/usr/bin/grep -qx "bluetooth=off" "$P/pad.d/3764200.conf" && /usr/bin/grep -qx "bluetooth=off" "$P/pad.d/3357650.conf" && ! /usr/bin/grep -q "^xinput=" "$P/pad.d/3764200.conf"' "Resident Evil Requiem and PRAGMATA get a Bluetooth pad as it is, with which they vibrate, and nothing else of their own"
/usr/bin/python3 - "$P/pad.json" <<'PY2'
import json, sys
d = json.load(open(sys.argv[1])); d["games"] = {"1593500": {"name": "God of War", "options": {"edgeAsDualSense": False}}, "3764200": {"name": "Resident Evil Requiem", "options": {"bluetoothAsCable": True}}, "4242": {"name": "Fake Game", "options": {"hapticsGain": 2.5}}, "4243": {"name": "Other Game", "options": {"hapticsGainBluetooth": 2}}, "4244": {"name": "XInput Game", "options": {"xinput": "off", "triggerR2": "weapon@6", "triggerL2": "rumble", "triggerR2WithL2": "weapon@8", "triggerR2Replace": True}}}
json.dump(d, open(sys.argv[1], "w"))
PY2
padwrite
check '[ ! -f "$P/pad.d/3764200.conf" ] && [ -f "$P/pad.d/3357650.conf" ]' "someone who turns Bluetooth as a cable on for a game whose preset has it off keeps it on"
check '[ ! -f "$P/pad.d/1593500.conf" ]' "the user's own options win over a preset, and a game left as every game loses its file"
check 'has "$(cat "$P/pad.d/4242.conf")" "haptics_gain_cable=2.50" && has "$(cat "$P/pad.d/4242.conf")" "haptics_gain_bluetooth=2.50"' "a game's own gain, written with a point whatever the language; one gain from before counts for both connections"
check 'has "$(cat "$P/pad.d/4243.conf")" "haptics_gain_bluetooth=2.00" && ! has "$(cat "$P/pad.d/4243.conf")" "haptics_gain_cable="' "a gain over Bluetooth alone leaves the cable to every game's"
check 'has "$(cat "$P/pad.conf")" "xinput=rumble" && has "$(cat "$P/pad.conf")" "rumble=motors" && has "$(cat "$P/pad.conf")" "trigger_r2=off" && has "$(cat "$P/pad.d/4244.conf")" "xinput=off" && has "$(cat "$P/pad.d/4244.conf")" "trigger_r2=weapon@6" && has "$(cat "$P/pad.d/4244.conf")" "trigger_l2=rumble" && has "$(cat "$P/pad.d/4244.conf")" "trigger_r2_with_l2=weapon@8" && has "$(cat "$P/pad.conf")" "trigger_l2_with_r2=off" && has "$(cat "$P/pad.conf")" "trigger_r2_replace=off" && has "$(cat "$P/pad.d/4244.conf")" "trigger_r2_replace=on" && ! has "$(cat "$P/pad.d/4244.conf")" "trigger_l2_replace"' "XInput's rumble for every game, triggers free; a game's own written as the modules read them, a second effect and a replaced effect too"
check 'has "$(cat "$P/pad.conf")" "input_rate=250"' "a Bluetooth pad's input reaches every game at a cable's rate, 250 a second, unless a game asks for every report"
check 'has "$(cat "$P/pad.d/4242.conf")" "xinput=pad" && has "$(cat "$(dirname "$P")/MacGameFix/pad.json")" "\"dualSense\" : false"' "a game the store does not list for the DualSense gets the pad as an XInput controller, and the answer is kept"
# A pad shown as a DualShock 4 is one game's alone, and is written as wired over
# Bluetooth whatever the game's Bluetooth row says; its XInput line is always
# written, off unless the game asks for XInput's rumble (ds4XInputRumble), never
# the pad as a controller.
/usr/bin/python3 - "$P/pad.json" <<'PY4'
import json, sys
d = json.load(open(sys.argv[1])); d["defaults"]["asDualShock4"] = True; d["games"]["4245"] = {"name": "PS4 Game", "options": {"asDualShock4": True, "xinput": "pad", "bluetoothAsCable": False}}
json.dump(d, open(sys.argv[1], "w"))
PY4
padwrite
ds4every() { /usr/bin/python3 -c 'import json, sys; print("asDualShock4" in json.load(open(sys.argv[1]))["defaults"])' "$P/pad.json"; }
check 'has "$(cat "$P/pad.d/4245.conf")" "pad_as=dualshock4" && has "$(cat "$P/pad.d/4245.conf")" "bluetooth=wired" && ! has "$(cat "$P/pad.d/4245.conf")" "bluetooth=off" && has "$(cat "$P/pad.d/4245.conf")" "xinput=off" && ! has "$(cat "$P/pad.d/4245.conf")" "xinput=pad" && ! has "$(cat "$P/pad.conf")" "pad_as=" && [ "$(ds4every)" = False ]' "a game shown as a DualShock 4 gets pad_as=dualshock4, Bluetooth as a cable and XInput off; every game's never gets it"
/usr/bin/python3 - "$P/pad.json" <<'PY4'
import json, sys
d = json.load(open(sys.argv[1])); d["games"]["4245"]["options"]["ds4XInputRumble"] = True
json.dump(d, open(sys.argv[1], "w"))
PY4
padwrite
check 'has "$(cat "$P/pad.d/4245.conf")" "xinput=rumble" && ! has "$(cat "$P/pad.d/4245.conf")" "xinput=off" && ! has "$(cat "$P/pad.d/4245.conf")" "xinput=pad"' "shown as a DualShock 4 with XInput's rumble asked for, the game's own file says xinput=rumble"
# Every game's Edge shown as a DualSense: winecoreaudio.so reads edge alone, so a game shown as a
# DualShock 4 says edge=edge in its own file, which the modules read first. The whole file, read back.
/usr/bin/python3 - "$P/pad.json" <<'PY4'
import json, sys
d = json.load(open(sys.argv[1])); d["defaults"]["edgeAsDualSense"] = True
json.dump(d, open(sys.argv[1], "w"))
PY4
padwrite
check 'has "$(cat "$P/pad.conf")" "edge=dualsense" && [ "$(/usr/bin/grep -v "^#" "$P/pad.d/4245.conf" | tr "\n" " ")" = "bluetooth=wired edge=edge pad_as=dualshock4 xinput=rumble " ]' "every game's Edge shown as a DualSense, a game shown as a DualShock 4 gets edge=edge beside pad_as=dualshock4 in its own file, and nothing else changes there"
/usr/bin/python3 - "$P/pad.json" <<'PY4'
import json, sys
d = json.load(open(sys.argv[1])); d["defaults"]["edgeAsDualSense"] = False
json.dump(d, open(sys.argv[1], "w"))
PY4
/usr/bin/python3 - "$P/pad.json" <<'PY4'
import json, sys
d = json.load(open(sys.argv[1])); del d["games"]["4245"]["options"]["ds4XInputRumble"]
json.dump(d, open(sys.argv[1], "w"))
PY4
/usr/bin/python3 - "$P/pad.json" <<'PY4'
import json, sys
d = json.load(open(sys.argv[1])); del d["games"]["4245"]["options"]["asDualShock4"]
json.dump(d, open(sys.argv[1], "w"))
PY4
padwrite
check 'has "$(cat "$P/pad.d/4245.conf")" "xinput=pad" && has "$(cat "$P/pad.d/4245.conf")" "bluetooth=off" && ! has "$(cat "$P/pad.d/4245.conf")" "pad_as=" && ! has "$(cat "$P/pad.d/4245.conf")" "bluetooth=wired"' "cleared, the line goes and the game's other options stay, its Bluetooth row again"
printf '10:00:00 [1] game=4242 observed: the game plays haptics on the Bluetooth DualSense Edge%ss output\n10:00:01 [2] game=4242 observed: the game sets trigger effects on the DualSense Edge\n10:00:02 [3] game=- the Bluetooth DualSense Edge at location 32c48ef2 is shown as wired\n10:00:03 [4] game=4242 observ' "'" > "$MACGAMEFIX_PAD_LOG"
padwrite
check 'has "$(padreport)" "4242 | Fake Game | " && has "$(padreport)" "seen haptics,triggers"' "what the modules logged is kept per game; a line with no game says nothing"
printf 'ed: the game rumbles the DualSense%ss motors\n' "'" >> "$MACGAMEFIX_PAD_LOG"
padwrite
check 'has "$(padreport)" "seen haptics,motors,triggers"' "a line the log had only half of is read once it is whole"
/usr/bin/python3 - "$P/pad.json" <<'PY3'
import json, sys
d = json.load(open(sys.argv[1])); d["games"].setdefault("4242", {"name": "Fake Game"})["diagnose"] = True
json.dump(d, open(sys.argv[1], "w"))
PY3
padwrite
check 'has "$(cat "$P/pad.d/4242.conf")" "diagnostics=on" && ! has "$(cat "$P/pad.conf")" "diagnostics=on"' "diagnosing one game turns the modules' diagnostics on for that game alone"
printf '10:00:05 [5] game=999 observed: the game rumbles the DualSense%ss motors\n10:00:06 [6] game=4242 the DualSense%ss Bluetooth writer is not listening at %s/x.sock\n' "'" "'" "$MACGAMEFIX_HOME" >> "$MACGAMEFIX_PAD_LOG"
"$BIN" --pad-game-report 4242 "$T/report.md" >/dev/null 2>&1
check 'has "$(cat "$T/report.md")" "Steam app 4242" && has "$(cat "$T/report.md")" "game=4242 observed: the game sets trigger effects" && has "$(cat "$T/report.md")" "xinput=pad" && ! has "$(cat "$T/report.md")" "game=999" && ! has "$(cat "$T/report.md")" "$MACGAMEFIX_HOME"' "a game's report has its log and settings, no other game, and no home folder"
"$BIN" --pad-export "$T/pad-export.json"
check 'has "$(cat "$T/pad-export.json")" "\"appid\" : \"4242\"" && ! has "$(cat "$T/pad-export.json")" "$MACGAMEFIX_HOME" && ! has "$(cat "$T/pad-export.json")" "/Users/"' "the export has the games and no paths"
# Which game an exe is, for the modules in a CrossOver bottle.
OX="$SUPPORT/Steam/steamapps/common/Other Exe"
mkdir -p "$OX/a/b/c/d"
printf '"AppState"\n{\n\t"appid"\t\t"4646"\n\t"name"\t\t"Other Exe"\n\t"installdir"\t\t"Other Exe"\n}\n' \
  > "$SUPPORT/Steam/steamapps/appmanifest_4646.acf"
touch "$OX/Other.EXE" "$OX/Shared.exe" "$GAME/Shared.exe" "$OX/a/b/c/Four.exe" "$OX/a/b/c/d/Deep.exe"
padwrite
check '[ "$(/usr/bin/grep -v "^#" "$P/pad-exes.conf" | sort | tr "\n" " ")" = "fakegame.exe=4242 four.exe=4646 other.exe=4646 " ]' "each exe one game alone has is named for it, in lower case, four folders deep; one two games share is not"
echo "# kept" >> "$P/pad-exes.conf"
padwrite
check 'has "$(cat "$P/pad-exes.conf")" "# kept"' "the same games are not looked through again"
printf '"AppState"\n{\n\t"appid"\t\t"4747"\n\t"name"\t\t"New Exe"\n\t"installdir"\t\t"New Exe"\n}\n' \
  > "$SUPPORT/Steam/steamapps/appmanifest_4747.acf"
mkdir -p "$SUPPORT/Steam/steamapps/common/New Exe" && touch "$SUPPORT/Steam/steamapps/common/New Exe/New.exe"
padwrite
check 'has "$(cat "$P/pad-exes.conf")" "new.exe=4747" && ! has "$(cat "$P/pad-exes.conf")" "# kept"' "a new game is"
rm -rf "$OX" "$SUPPORT/Steam/steamapps/common/New Exe" "$GAME/Shared.exe" \
  "$SUPPORT/Steam/steamapps/appmanifest_4646.acf" "$SUPPORT/Steam/steamapps/appmanifest_4747.acf"
# A game outside Steam the user added to it: listed by its shortcut, under the game id
# Steam starts it with, which is the id the modules log and read pad.d/ by.
SC="$SUPPORT/Steam/userdata/12345/config"
mkdir -p "$SC"
/usr/bin/python3 - "$SC/shortcuts.vdf" <<'PY3'
import struct, sys
def s(k, v): return b"\x01" + k.encode() + b"\x00" + v.encode() + b"\x00"
def i(k, v): return b"\x02" + k.encode() + b"\x00" + struct.pack("<I", v)
def m(k, body): return b"\x00" + k.encode() + b"\x00" + body + b"\x08"
one = i("appid", 4227251710) + s("AppName", "FC 27") + s("Exe", '"/x/FC27.app"') + m("tags", s("0", "Football"))
two = i("appid", 100) + s("appname", "Lower Game")
zero = i("appid", 0) + s("AppName", "No Id")
open(sys.argv[1], "wb").write(m("shortcuts", m("0", one) + m("1", two) + m("2", zero)) + b"\x08")
PY3
FC=18155907846443630592
/usr/bin/python3 - "$P/pad.json" "$FC" <<'PY4'
import json, sys
d = json.load(open(sys.argv[1])); d["games"][sys.argv[2]] = {"name": sys.argv[2], "options": {"hapticsGain": 2.5}}
json.dump(d, open(sys.argv[1], "w"))
PY4
printf '10:07:00 [13] game=%s observed: the game rumbles the DualSense%ss motors\n' "$FC" "'" >> "$MACGAMEFIX_PAD_LOG"
padwrite
check 'has "$(cat "$P/pad.d/$FC.conf")" "# FC 27" && has "$(cat "$P/pad.d/$FC.conf")" "haptics_gain_cable=2.50"' "a game added to Steam gets its own file under its game id, named by its shortcut"
check 'has "$(padreport)" "$FC | FC 27 | " && has "$(padreport)" "seen motors"' "what the modules saw of it is kept under its name"
check '! /usr/bin/python3 -c "import json,sys; g=json.load(open(sys.argv[1]))[\"games\"][sys.argv[2]]; sys.exit(0 if \"storeUnknown\" in g or \"dualSense\" in g else 1)" "$P/pad.json" "$FC"' "and the Steam store is not asked about it"
"$BIN" --pad-game-report "$FC" "$T/fc-report.md" >/dev/null 2>&1
check 'has "$(cat "$T/fc-report.md")" "FC 27, a non-Steam game added to Steam, game id $FC" && ! has "$(cat "$T/fc-report.md")" "Steam app $FC"' "its report says what it is, not a Steam app"
rm -rf "$SUPPORT/Steam/userdata" "$P/pad.d/$FC.conf"
/usr/bin/python3 - "$P/pad.json" "$FC" <<'PY5'
import json, sys
d = json.load(open(sys.argv[1])); d["games"].pop(sys.argv[2], None)
json.dump(d, open(sys.argv[1], "w"))
PY5
# The settings form's link, its fields read as GitHub reads them: a bare + is a space.
shareform() {
    /usr/bin/python3 - "$("$BIN" --pad-share-url "$1")" <<'PY3'
import sys, urllib.parse
for k, v in urllib.parse.parse_qsl(urllib.parse.urlsplit(sys.argv[1]).query):
    print(k + ": " + v.replace("\n", " | "))
PY3
}
check 'has "$(shareform 4242)" "template: game-feel-settings.yml" && has "$(shareform 4242)" "game: Fake Game (Steam app 4242)" && has "$(shareform 4242)" "settings: bluetooth=" && has "$(shareform 4242)" " | xinput=pad | " && has "$(shareform 4242)" " | trigger_l2_with_r2="' "sharing a game's settings opens the settings form with the game and every option it gets"
/usr/bin/python3 - "$P/pad.json" <<'PY3'
import json, sys
d = json.load(open(sys.argv[1])); d["games"]["4343"] = {"name": "Plus 1.5+2.5"}
json.dump(d, open(sys.argv[1], "w"))
PY3
check 'has "$(shareform 4343)" "title: [Settings] Plus 1.5+2.5"' "a plus in a game's name stays a plus"
# The form It Vibrates opens: the pad and the connection of the game's latest session, the last process that named it.
vibratesform() {
    /usr/bin/python3 - "$("$BIN" --pad-vibrates-url "$1")" <<'PY3'
import sys, urllib.parse
for k, v in urllib.parse.parse_qsl(urllib.parse.urlsplit(sys.argv[1]).query):
    print(k + ": " + v.replace("\n", " | "))
PY3
}
printf '10:01:00 [7] game=4242 the Bluetooth DualSense Edge at location 32c48ef2 is shown as wired\n10:01:01 [7] game=4242 observed: the game plays haptics on the Bluetooth DualSense Edge%ss output\n' "'" >> "$MACGAMEFIX_PAD_LOG"
check 'has "$(vibratesform 4242)" "template: vibration-works.yml" && has "$(vibratesform 4242)" "title: [Vibrates] Fake Game · DualSense Edge · Bluetooth" && has "$(vibratesform 4242)" "controller: DualSense Edge" && has "$(vibratesform 4242)" "connection: Bluetooth" && has "$(vibratesform 4242)" "game: Fake Game (Steam app 4242)" && has "$(vibratesform 4242)" "settings: bluetooth=" && ! has "$(vibratesform 4242)" "shown-as:"' "saying a game vibrates opens the vibration form with the pad and the connection of its latest session, and no identity for a pad shown as itself"
printf '10:02:00 [8] game=4242 the wired DualSense sent 2000 input reports in 2 s\n10:02:01 [8] game=4242 the Bluetooth DualSense Edge at location 32c48ef2 is shown as wired\n' >> "$MACGAMEFIX_PAD_LOG"
check '! has "$(vibratesform 4242)" "controller:" && ! has "$(vibratesform 4242)" "connection:" && has "$(vibratesform 4242)" "title: [Vibrates] Fake Game"' "a session with two pads and two connections leaves both to the player"
# A pad shown as a DualShock 4, as 0013 names it in the log: the identity goes into its field and the title.
printf '10:03:00 [9] game=4242 the Bluetooth DualSense Edge (shown as a DualShock 4) at location 32c48ef2 is shown as wired\n10:03:00 [9] game=4242 the DualSense Edge (shown as a DualShock 4) at location 32c48ef2 is shown to the game as a USB DualShock 4 (054C:05C4)\n10:03:05 [9] game=4242 observed: the game rumbles the DualSense Edge (shown as a DualShock 4)%ss motors\n' "'" >> "$MACGAMEFIX_PAD_LOG"
check 'has "$(vibratesform 4242)" "title: [Vibrates] Fake Game · DualSense Edge · Bluetooth · shown as a DualShock 4" && has "$(vibratesform 4242)" "controller: DualSense Edge" && has "$(vibratesform 4242)" "shown-as: DualShock 4" && [ "$(vibratesform 4242 | cut -d: -f1 | tr "\n" " ")" = "template title game controller connection shown-as seen settings " ]' "a pad shown as a DualShock 4 is reported as shown as one, in its own field and in the title, and no other field changes"
# The next session shows the pad as itself: the identity was the earlier session's alone.
printf '10:04:00 [10] game=4242 the Bluetooth DualSense Edge at location 32c48ef2 is shown as wired\n' >> "$MACGAMEFIX_PAD_LOG"
check '! has "$(vibratesform 4242)" "shown-as:" && has "$(vibratesform 4242)" "title: [Vibrates] Fake Game · DualSense Edge · Bluetooth" && ! has "$(vibratesform 4242)" "shown as a"' "an identity an earlier session of the game had is not reported for its latest, which showed the pad as itself"
# Two pads, an Edge shown as a DualSense (0004's wording) and a standard DualSense as itself: the identity is
# one pad's, so it is left to the player with the controller.
printf '10:05:00 [11] game=4242 the Bluetooth DualSense Edge (shown as a DualSense) at location 32c48ef2 is shown as wired\n10:05:01 [11] game=4242 the Bluetooth DualSense at location 1ac3b41b is shown as wired\n' >> "$MACGAMEFIX_PAD_LOG"
check '! has "$(vibratesform 4242)" "controller:" && ! has "$(vibratesform 4242)" "shown-as:" && has "$(vibratesform 4242)" "connection: Bluetooth" && ! has "$(vibratesform 4242)" "shown as a"' "a session with two pads, one of them shown as another, leaves the identity to the player with the controller"
printf '10:06:00 [12] game=4242 the Bluetooth DualSense Edge (shown as a DualShock 4) at location 32c48ef2 is shown as wired\n10:06:01 [12] game=4242 the Bluetooth DualSense Edge (shown as a DualSense) at location 32c48ef2 is shown as wired\n' >> "$MACGAMEFIX_PAD_LOG"
check '! has "$(vibratesform 4242)" "shown-as:" && has "$(vibratesform 4242)" "title: [Vibrates] Fake Game · DualSense Edge · Bluetooth" && ! has "$(vibratesform 4242)" "shown as a"' "a session that showed the pad as two pads leaves the identity to the player"
unset MACGAMEFIX_PAD_LOG

echo "== the Report tab's probe"
PG="$SUPPORT/Steam/steamapps/common/Probe Game"
PFX="$SUPPORT/Steam/steamapps/compatdata/4949/pfx"
mkdir -p "$PG/ProbeGame/Binaries/Win64" "$PG/Content/Movies" "$PFX/drive_c/users/steamuser/AppData/Local/ProbeGame/Saved/Logs"
printf '"AppState"\n{\n\t"appid"\t\t"4949"\n\t"name"\t\t"Probe Game"\n\t"installdir"\t\t"Probe Game"\n}\n' \
  > "$SUPPORT/Steam/steamapps/appmanifest_4949.acf"
touch "$PFX/user.reg" "$PG/ProbeGame/Binaries/Win64/sl.interposer.dll" "$PG/ProbeGame/Binaries/Win64/libxess.dll" \
  "$PG/ProbeGame/Binaries/Win64/libScePad.dll" "$PG/ProbeGame/Binaries/Win64/CrashReportClient.exe"
# A Windows executable as small as one can be: one section holding its imports and the delay-loaded ones,
# each a list with commas, and the branch name Unreal builds into its executables.
pe() { # <file> <imports> [delay-loaded]
/usr/bin/python3 - "$@" <<'PY4'
import struct, sys
dlls = [d.encode() for d in sys.argv[2].split(",") if d]
delay = [d.encode() for d in (sys.argv[3] if len(sys.argv) > 3 else "").split(",") if d]
va, raw = 0x1000, 0x400
sec = bytearray(0x1000)
imp, dly = 0, 20 * (len(dlls) + 1)
at, rvas = dly + 32 * (len(delay) + 1), []
for d in dlls + delay:
    sec[at:at + len(d)] = d; rvas.append(va + at); at += len(d) + 1
for i in range(len(dlls)): struct.pack_into("<IIIII", sec, imp + 20 * i, 0, 0, 0, rvas[i], 0)
for j in range(len(delay)): struct.pack_into("<8I", sec, dly + 32 * j, 1, rvas[len(dlls) + j], 0, 0, 0, 0, 0, 0)
opt = bytearray(240)
struct.pack_into("<H", opt, 0, 0x20b); struct.pack_into("<Q", opt, 24, 0x140000000); struct.pack_into("<I", opt, 108, 16)
struct.pack_into("<II", opt, 112 + 8, va + imp, 20 * (len(dlls) + 1))
struct.pack_into("<II", opt, 112 + 8 * 13, va + dly, 32 * (len(delay) + 1))
dos = bytearray(64); dos[0:2] = b"MZ"; struct.pack_into("<I", dos, 0x3c, 0x40)
head = bytes(dos) + struct.pack("<4sHHIIIHH", b"PE\0\0", 0x8664, 1, 0, 0, 0, 240, 0x22) + bytes(opt) \
    + struct.pack("<8sIIIIIIHHI", b".idata\0\0", 0x1000, va, 0x1000, raw, 0, 0, 0, 0, 0xC0000040)
image = bytearray(raw); image[:len(head)] = head
open(sys.argv[1], "wb").write(bytes(image + sec) + "++UE5+Release-5.3".encode("utf-16-le"))
PY4
}
pe "$PG/ProbeGame/Binaries/Win64/ProbeGame-Win64-Shipping.exe" \
  d3d12.dll,dxgi.dll,XINPUT1_4.dll,mfplat.dll,api-ms-win-core-synch-l1-2-0.dll hid.dll
printf '\x1a\x45\xdf\xa3....webm....V_VP9....' > "$PG/Content/Movies/intro.webm"
printf '\x30\x26\xb2\x75\x8e\x66\xcf\x11....WMV3....' > "$PG/Content/Movies/old.wmv"
HOST_NAME="$(hostname -s)"
printf 'LogInit: Computer: %s\nLogInit: Base directory: Z:%s/Library\nPROBE LAST LINE\n' \
  "$(printf '%s' "$HOST_NAME" | tr '[:lower:]' '[:upper:]')" "$MACGAMEFIX_HOME" \
  > "$PFX/drive_c/users/steamuser/AppData/Local/ProbeGame/Saved/Logs/ProbeGame.log"
check 'has "$("$BIN" --probe-games)" "4949 | Probe Game | Steam Play prefix (4949)"' "every Steam game is listed, with the prefix it runs in"
"$BIN" --probe-report 4949 "$T/probe.md" video
PR="$(cat "$T/probe.md")"
check 'has "$PR" "Main executable: ProbeGame/Binaries/Win64/ProbeGame-Win64-Shipping.exe (x64)" && has "$PR" "Graphics: Direct3D 12" && has "$PR" "Engine: Unreal Engine 5.3" && has "$PR" "Controller: XInput, raw HID (reads controllers directly), Sony'"'"'s pad library (libScePad)"' "the main executable, its imports and the delay-loaded one, the engine and the controller libraries"
check 'has "$PR" "Video: Media Foundation, 1 WebM, VP9 (Content/Movies/intro.webm), 1 ASF, WMV3 (Content/Movies/old.wmv)" || has "$PR" "Video: Media Foundation, 1 ASF, WMV3 (Content/Movies/old.wmv), 1 WebM, VP9 (Content/Movies/intro.webm)"' "the videos by container and codec"
check 'has "$PR" "Middleware: NVIDIA Streamline, XeSS" && has "$PR" "(and 1 Windows API sets)" && ! has "$PR" "api-ms-win" && has "$PR" "What goes wrong: Videos or cutscenes"' "the middleware, the imports without the API sets, and what goes wrong"
check 'has "$PR" "ProbeGame.log, its last lines" && has "$PR" "PROBE LAST LINE" && has "$PR" "Z:~/Library" && ! has "$PR" "$MACGAMEFIX_HOME" && ! has "$PR" "$HOST_NAME" && ! has "$PR" "$(printf '%s' "$HOST_NAME" | tr '[:lower:]' '[:upper:]')" && ! has "$PR" "Fake Game"' "the game's own log, the home folder as ~, no Mac name and no other game"
check 'has "$PR" "- MacGameFix: has no fix for it"' "a game with no fix at all says so"
# A fix being tested that Games leaves out while its switch is off (issue 443, 2026-12-28): the report said no fix.
touch "$PG/FakeHidden.exe"; AUTO="$SUPPORT/MacGameFix/automatic.json"; [ ! -f "$AUTO" ] || cp "$AUTO" "$T/automatic.aside"
printf '{"testingFixes":false,"updates":false}' > "$AUTO"
"$BIN" --probe-report 4949 "$T/probe.md" start
check 'has "$(cat "$T/probe.md")" "- MacGameFix: has a fix being tested for it (Fake Hidden), not shown in Games: Show fixes being tested is off" && ! has "$(cat "$T/probe.md")" "has no fix for it"' "a fix being tested is named in the report while its switch is off, and the switch with it"
printf '{"testingFixes":true,"updates":false}' > "$AUTO"
"$BIN" --probe-report 4949 "$T/probe.md" start
check 'has "$(cat "$T/probe.md")" "- MacGameFix: has a fix for it (Fake Hidden)"' "and with the switch on it is a fix like any other"
rm -f "$PG/FakeHidden.exe" "$AUTO"; [ ! -f "$T/automatic.aside" ] || mv "$T/automatic.aside" "$AUTO"
# What NotProton starts the game with (issue 420, 2026-12-19): the Steam tool it is mapped to and that tool's runner,
# its whole launch options, NotProton's own lines about it and the Wine output of its last start, each naming the home folder.
NPT="$SUPPORT/Steam/compatibilitytools.d/notproton-fex-rosetta-41303"; NPRN="$SUPPORT/notproton/runners/crossover-27.0.0.41303/CrossOver"
mkdir -p "$NPT" "$NPRN/lib/wine/x86_64-unix" "$NPRN/bin" "$SUPPORT/Steam/config" "$SUPPORT/Steam/userdata/7/config" "$SUPPORT/notproton/launchers/4949"
printf '27.0.0.41303\n' > "$NPT/build"; printf 'rosetta\n' > "$NPT/flavor"
printf '#!/bin/sh\n' > "$NPRN/lib/wine/x86_64-unix/wine"; printf '#!/bin/sh\n' > "$NPRN/bin/wineserver"
chmod +x "$NPRN/lib/wine/x86_64-unix/wine" "$NPRN/bin/wineserver"
printf '"InstallConfigStore"\n{\n\t"Software"\n\t{\n\t\t"Valve"\n\t\t{\n\t\t\t"Steam"\n\t\t\t{\n\t\t\t\t"CompatToolMapping"\n\t\t\t\t{\n\t\t\t\t\t"4949"\n\t\t\t\t\t{\n\t\t\t\t\t\t"name"\t\t"notproton-fex-rosetta-41303"\n\t\t\t\t\t\t"config"\t\t""\n\t\t\t\t\t\t"priority"\t\t"250"\n\t\t\t\t\t}\n\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n}\n' \
  > "$SUPPORT/Steam/config/config.vdf"
printf '"UserLocalConfigStore"\n{\n\t"Software"\n\t{\n\t\t"Valve"\n\t\t{\n\t\t\t"Steam"\n\t\t\t{\n\t\t\t\t"apps"\n\t\t\t\t{\n\t\t\t\t\t"4949"\n\t\t\t\t\t{\n\t\t\t\t\t\t"LaunchOptions"\t\t"NOTPROTON_ENV_D3DM_VENDOR_ID=4318 NOTPROTON_ENV_D3DM_DEVICE_DESCRIPTION=\\"NVIDIA GeForce RTX 4070\\" %%command%% -dx12"\n\t\t\t\t\t}\n\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n}\n' \
  > "$SUPPORT/Steam/userdata/7/config/localconfig.vdf"
{ printf '2026-12-19 14:00:00 [notproton] info compatsvc: app 4949 is offered 2 entr(ies), running under notproton-fex-rosetta-41303\n'
  printf '2026-12-19 14:00:01 [notproton] info compatsvc: app 5050 is offered 1 entr(ies)\n'
  printf '2026-12-19 14:00:02 [notproton] info [spawn] pid 49490 left\n'
  printf "2026-12-19 14:00:03 [notproton] info [launch] handed to /bin/sh -c: X=1 '%s/Library/Application Support/Steam/compatibilitytools.d/notproton-fex-rosetta-41303/.'/run waitforexitandrun  '%s/ProbeGame.exe'\n" "$MACGAMEFIX_HOME" "$PG"
} > "$SUPPORT/notproton/notproton.log"
for n in $(seq 1 200); do
  if [ "$n" = 199 ]; then printf 'err:module:load Z:%s/Library/x.dll\n' "$MACGAMEFIX_HOME"; else printf 'wine line %04d\n' "$n"; fi
done > "$SUPPORT/notproton/launchers/4949/notproton-wine.log"
"$BIN" --probe-report 4949 "$T/probe.md" start
PR="$(cat "$T/probe.md")"
check 'has "$PR" "- NotProton runner: notproton-fex-rosetta-41303 (CrossOver 27.0.0.41303, Rosetta)"' "the report names the Steam tool the game is mapped to, and its runner's CrossOver build and flavour"
check 'has "$PR" "- Steam launch options: \`NOTPROTON_ENV_D3DM_VENDOR_ID=4318 NOTPROTON_ENV_D3DM_DEVICE_DESCRIPTION=\"NVIDIA GeForce RTX 4070\" %command% -dx12\`"' "and the game's whole launch options, as Steam holds them, quotes undone"
check 'has "$PR" "## NotProton'"'"'s log for this game, its last lines" && has "$PR" "app 4949 is offered" && has "$PR" "handed to /bin/sh -c: X=1 '"'"'~/Library/Application Support/Steam" && ! has "$PR" "app 5050" && ! has "$PR" "pid 49490"' "NotProton's own lines about the game, by its app id or its folder, and no other game's, the home folder as ~"
check 'has "$PR" "## The game'"'"'s Wine output: notproton-wine.log, its last lines" && has "$PR" "wine line 0200" && has "$PR" "wine line 0081" && ! has "$PR" "wine line 0080" && has "$PR" "Z:~/Library/x.dll" && ! has "$PR" "$MACGAMEFIX_HOME"' "the last 120 lines of the Wine output NotProton kept for its last start, the home folder as ~"
rm "$SUPPORT/Steam/config/config.vdf" "$SUPPORT/Steam/userdata/7/config/localconfig.vdf" "$SUPPORT/notproton/launchers/4949/notproton-wine.log"
"$BIN" --probe-report 4949 "$T/probe.md" start
PR="$(cat "$T/probe.md")"
check 'has "$PR" "- NotProton runner: MacGameFix cannot tell which NotProton runner this game uses." && has "$PR" "- Steam launch options: none" && ! has "$PR" "Wine output"' "a game mapped to no tool says the runner is not known; with no launch options, none; with no Wine output, no section"
rm -rf "$NPT" "$SUPPORT/notproton/runners/crossover-27.0.0.41303" "$SUPPORT/Steam/userdata/7" "$SUPPORT/notproton/launchers/4949" "$SUPPORT/notproton/notproton.log"
# The library It Vibrates fills in, by the list's names: Sony's library whenever the game ships it, as for Mortal
# Kombat 11, which reads its input through DirectInput 8 and rumbles through libScePad, and for Crysis 2
# Remastered, which rumbles through XInput (the list keeps XInput); DirectInput for a game with no other way.
pe "$PG/ProbeGame/Binaries/Win64/ProbeGame-Win64-Shipping.exe" d3d11.dll,dxgi.dll,XINPUT1_3.dll
check 'has "$(MACGAMEFIX_PAD_LOG="$T/pad.log" vibratesform 4949)" "library: Sony libScePad"' "a game that imports XInput and ships Sony's library is reported as Sony libScePad, the folder's guess"
pe "$PG/ProbeGame/Binaries/Win64/ProbeGame-Win64-Shipping.exe" d3d11.dll,dinput8.dll
check 'has "$(MACGAMEFIX_PAD_LOG="$T/pad.log" vibratesform 4949)" "library: Sony libScePad"' "a game that imports DirectInput 8 and ships Sony's library is reported as Sony libScePad"
rm "$PG/ProbeGame/Binaries/Win64/libScePad.dll"
check 'has "$(MACGAMEFIX_PAD_LOG="$T/pad.log" vibratesform 4949)" "library: DirectInput"' "and one whose only way to the pad is DirectInput 8 as DirectInput"
rm -rf "$PG" "$SUPPORT/Steam/steamapps/compatdata/4949" "$SUPPORT/Steam/steamapps/appmanifest_4949.acf"

echo "== a fix's report: It Works… and Works Without the Fix…"
# Fake Fixed in a Steam Play prefix of its own, its fix installed: the catalog's DLL in Bin, beside the
# original it forwards to, a file of the same size that is not the catalog's, and the log the DLL writes.
# A NotProton runner carrying one D3DMetal, and the modules' log with a line for the game and one for another.
FX="$SUPPORT/Steam/steamapps/common/Fake Fixed"
mkdir -p "$FX/Bin" "$SUPPORT/Steam/steamapps/compatdata/5151/pfx"
touch "$FX/Bin/FakeFixed.exe" "$SUPPORT/Steam/steamapps/compatdata/5151/pfx/user.reg"
printf '"AppState"\n{\n\t"appid"\t\t"5151"\n\t"name"\t\t"Fake Fixed"\n\t"StateFlags"\t\t"4"\n\t"installdir"\t\t"Fake Fixed"\n\t"buildid"\t\t"77"\n}\n' \
  > "$SUPPORT/Steam/steamapps/appmanifest_5151.acf"
cp "$SUPPORT/MacGameFix/catalog/current/fakefix.dll" "$FX/Bin/fake.dll"
printf 'MZ the game own library, b1\n' > "$FX/Bin/fake_real.dll"
printf 'MZ not the fix, build 1!\n' > "$FX/decoy.dll"
fixlog() { # fixlog <text before each number>: 250 lines, one naming the home folder and this Mac
  for n in $(seq 1 250); do
    if [ "$n" = 249 ]; then printf 'loaded from Z:%s/Library on %s\n' "$MACGAMEFIX_HOME" "$(printf '%s' "$HOST_NAME" | tr '[:lower:]' '[:upper:]')"
    else printf '%s %04d\n' "$1" "$n"; fi
  done > "$FX/Bin/fake-fix.log"
}
fixlog "fake fix line"
FR="$SUPPORT/notproton/runners/crossover-27.0.0.41069-fex/CrossOver"
mkdir -p "$FR/lib/wine/x86_64-unix" "$FR/etc" "$FR/lib/apple_gptk/external/D3DMetal.framework/Resources"
printf 'x wine-11.17-8909 x' > "$FR/lib/wine/x86_64-unix/ntdll.so"
printf '"BuildTag" = "cxpreview-20261006-rc2"\n' > "$FR/etc/CrossOver.conf"
/usr/libexec/PlistBuddy -c 'Add :CFBundleShortVersionString string 4.0b3' \
  "$FR/lib/apple_gptk/external/D3DMetal.framework/Resources/Info.plist" >/dev/null
export MACGAMEFIX_PAD_LOG="$T/pad-fix.log"
printf '10:00:00 [1] game=5151 observed: the game rumbles the DualSense%ss motors\n10:00:01 [2] game=999 observed: the game plays haptics\n' "'" \
  > "$MACGAMEFIX_PAD_LOG"
# The form's fields as GitHub reads them, and BAD for a field the form does not have, a dropdown value it does not
# offer, a field longer than an issue link carries (Report.longest), or a control character other than a line's end.
fixform() { # fixform <flag> <game>
  /usr/bin/python3 - "$("$BIN" "$1" "$2")" "$HERE/../.github/ISSUE_TEMPLATE" <<'PY5'
import re, sys, urllib.parse
fields = urllib.parse.parse_qsl(urllib.parse.urlsplit(sys.argv[1]).query)
form = dict(fields).get("template", "")
ids, options, cur, listing = set(), {}, None, False
for line in open(sys.argv[2] + "/" + form).read().split("\n") if form else []:
    m = re.match(r"^    id: (\S+)$", line)
    if m: cur = m.group(1); ids.add(cur)
    if re.match(r"^      options:$", line): options[cur] = []; listing = True; continue
    m = re.match(r"^        - (.+)$", line)
    if listing and m: options[cur].append(m.group(1)); continue
    listing = False
for k, v in fields:
    print(k + ": " + v.replace("\n", " | "))
    if k not in ids | {"template", "title"}: print("BAD field " + k)
    if k in options and v not in options[k]: print("BAD option " + k + ": " + v)
    if len(v.encode()) > 5000: print("BAD long " + k + ": " + str(len(v.encode())))
    if any(ord(c) < 32 and c not in "\t\n" for c in v): print("BAD control character in " + k)
PY5
}
# Everything under the home, by name, time and size: making a report or a form writes nothing there.
homestat() { find "$MACGAMEFIX_HOME" -exec stat -f '%N %m %z' {} + | sort; }
BEFORE="$(homestat)"
# A refusal exits 1, and what it says is what is checked: no call here stops the suite.
"$BIN" --fix-report "Fake Fixed" "$T/fix.md" works || true
FXR="$(cat "$T/fix.md" 2>/dev/null || true)"
check 'has "$FXR" "# MacGameFix fix report: Fake Fixed" && has "$FXR" "- Report: its fix works, played with the fix installed" && has "$FXR" "## What the game is made of" && ! has "$FXR" "What goes wrong"' "a fix report is the Report tab's report for the game, with no symptom"
check 'has "$FXR" "## The fix" && has "$FXR" "- State: Installed" && has "$FXR" "- Installer: install-fakedll.sh, of catalog 4000000002" && has "$FXR" "$(printf "\`\`\`\nlooking at ~/Library/Application Support/Steam/steamapps/common/Fake Fixed/Bin/fake.dll\ninstalled\n\`\`\`")" && has "$FXR" "- Steam'"'"'s build: 77"' "the fix's section: its state, its installer and catalog, the installer's whole --status, and Steam's build"
check '[ "$(wc -c < "$FX/decoy.dll")" = "$(wc -c < "$FX/Bin/fake.dll")" ] && has "$FXR" "- \`Bin/fake.dll\` is the catalog'"'"'s \`fakefix.dll\`" && ! has "$FXR" "decoy.dll" && ! has "$FXR" "fake_real.dll"' "the file that is the catalog's by its SHA-256, and not one of the same size that is not"
check 'has "$FXR" "- In: Steam Play prefix (5151)" && has "$FXR" "- NotProton runner · CrossOver Preview 20261006, build 27.0.0.41069: D3DMetal 4.0b3 (lib/apple_gptk)" && has "$FXR" "- Graphics backend: not read; the fix is made for D3DMetal" && has "$FXR" "- This Mac: " && has "$FXR" ", macOS "' "where it runs: the prefix, the runner with its D3DMetal, the backend the fix is made for, and this Mac"
check 'has "$FXR" "#### Bin/fake-fix.log, last written 20" && has "$FXR" "its last 200 of 250 lines" && has "$FXR" "fake fix line 0250" && ! has "$FXR" "fake fix line 0050"' "the fix's own log, with when it was written, its last 200 lines"
check 'has "$FXR" "game=5151 observed: the game rumbles" && ! has "$FXR" "game=999" && has "$FXR" "None. Settings › Log is kept in memory only"' "the modules' lines for the game alone, and Settings › Log said to have none"
check '! has "$FXR" "$MACGAMEFIX_HOME" && ! has "$FXR" "$HOST_NAME" && ! has "$FXR" "$(printf '"'"'%s'"'"' "$HOST_NAME" | tr "[:lower:]" "[:upper:]")" && has "$FXR" "loaded from Z:~/Library on <this Mac>"' "the report writes the home folder as ~ and leaves this Mac's name out"
OUT="$(fixform --fix-works-url "Fake Fixed")"
"$BIN" --works-without-url "Fake Fixed" >/dev/null 2>&1 || true
check '[ "$BEFORE" = "$(homestat)" ]' "making the report and the forms writes nothing under the home: not in the game folder, its prefix or MacGameFix's own"
"$BIN" --probe-report 5151 "$T/probe-fix.md" start
check 'has "$(cat "$T/probe-fix.md")" "- MacGameFix'"'"'s fix here: Installed"' "a game report says the fix's state as its row in Games says it"
check 'has "$OUT" "template: fix-works.yml" && has "$OUT" "title: [Works] Fake Fixed" && has "$OUT" "game: Fake Fixed (Steam app 5151)" && has "$OUT" "runs: A NotProton runner" && has "$OUT" "game-version: Steam build 77" && ! has "$OUT" "backend:"' "It Works… opens the form with the game, where it runs and the game's build, and leaves the backend, which is not read, to the player"
check 'has "$OUT" "versions: MacGameFix " && has "$OUT" ", catalog 4000000002; NotProton runner · CrossOver Preview 20261006 (27.0.0.41069, D3DMetal 4.0b3); macOS "' "and the versions: MacGameFix and its catalog, the runner and its D3DMetal, macOS"
check 'has "$OUT" "log: Bin/fake-fix.log, last written 20" && has "$OUT" " | fake fix line 0250 | " && ! has "$OUT" "fake fix line 0050" && has "$OUT" "Settings › Log: nothing this window ran for this game." && ! has "$OUT" "BAD" && ! has "$OUT" "$MACGAMEFIX_HOME" && ! has "$OUT" "$HOST_NAME"' "the fix's own log goes into the log field when it fits, and every field and option is the form's own"
# Settings › Log, which the window keeps in memory, from a file standing for it: the game's own block, and not another
# game's or the Wine modules', in the report and in the field.
SESSION="$T/session.log"
printf '\n▸ Fake Fixed — %s\n  installed fake.dll into %s/Bin\n\n▸ Fake Game — %s\n  another game%ss line\n\n▸ Wine modules — NotProton runner — %s\n  a modules line\n' \
  "$FX" "$FX" "$GAME" "'" "$FR" > "$SESSION"
MACGAMEFIX_SESSION_LOG="$SESSION" "$BIN" --fix-report "Fake Fixed" "$T/fix-session.md" works || true
FXS="$(cat "$T/fix-session.md" 2>/dev/null || true)"
OUT="$(MACGAMEFIX_SESSION_LOG="$SESSION" fixform --fix-works-url "Fake Fixed")"
FXDIR="~/Library/Application Support/Steam/steamapps/common/Fake Fixed"
check 'has "$FXS" "$(printf "### Settings › Log\n\n\`\`\`\n▸ Fake Fixed — %s\n  installed fake.dll into %s/Bin\n\`\`\`" "$FXDIR" "$FXDIR")" && ! has "$FXS" "another game" && ! has "$FXS" "a modules line"' "the report carries this window's Settings › Log block for the game, and not another game's or the Wine modules'"
check 'has "$OUT" " | fake fix line 0250 |  | ▸ Fake Fixed — $FXDIR |   installed fake.dll into $FXDIR/Bin" && ! has "$OUT" "another game" && ! has "$OUT" "a modules line" && ! has "$OUT" "BAD"' "and the log field, after the fix's own log, when both fit"
{ printf '▸ Fake Fixed — %s\n' "$FX"; for n in $(seq 1 40); do printf '  a line the installer wrote, number %04d, long enough to count\n' "$n"; done; } > "$SESSION"
MACGAMEFIX_SESSION_LOG="$SESSION" "$BIN" --fix-report "Fake Fixed" "$T/fix-session.md" works || true
OUT="$(MACGAMEFIX_SESSION_LOG="$SESSION" fixform --fix-works-url "Fake Fixed")"
check 'has "$OUT" " | fake fix line 0250 |  | Settings › Log'"'"'s lines for this game are in the attached report: more than this link carries." && ! has "$OUT" "number 0040" && ! has "$OUT" "BAD" && has "$(cat "$T/fix-session.md")" "  a line the installer wrote, number 0040"' "Settings › Log lines that do not fit beside the fix's own log are left to the report, and the field says so"
# An own log that fits the link alone, and not with the line that says Settings › Log has nothing: 4980 bytes in
# the field, its 53-byte heading, 200 lines of 23 and 24 characters and the line ends between them.
/usr/bin/python3 -c 'import sys; open(sys.argv[1], "w").write("".join(("edge line %04d" % n).ljust(24 if n > 122 else 23, ".") + "\n" for n in range(1, 251)))' "$FX/Bin/fake-fix.log"
OUT="$(fixform --fix-works-url "Fake Fixed")"
check 'has "$OUT" "log: The fix'"'"'s own log, fake-fix.log, is in the attached report: more than this link carries. |  | Settings › Log: nothing this window ran for this game." && ! has "$OUT" "Settings › Log'"'"'s lines" && ! has "$OUT" "BAD"' "with no Settings › Log lines, the field never says they are in the report, and stays within the link"
# A log that is there and cannot be read is said to be so, not missing.
chmod 000 "$FX/Bin/fake-fix.log"
"$BIN" --fix-report "Fake Fixed" "$T/fix-unread.md" works || true
OUT="$(fixform --fix-works-url "Fake Fixed")"
chmod 644 "$FX/Bin/fake-fix.log"
check 'has "$(cat "$T/fix-unread.md")" "Bin/fake-fix.log is there and could not be read (Permission denied)." && ! has "$(cat "$T/fix-unread.md")" "not in the game'"'"'s folder" && has "$OUT" "log: Bin/fake-fix.log is there and could not be read (Permission denied)."' "a log that cannot be read is said to be there and unreadable, in the report and the field"
# A log a fix let grow, with binary in it: only its end is read, a long line is cut, and no control character goes on.
/usr/bin/python3 -c 'import sys; open(sys.argv[1], "wb").write(b"x" * 290000 + b"\na line with a NUL \x00 and a \xff byte\n" + b"y" * 3000 + b"\nthe last line\n")' "$FX/Bin/fake-fix.log"
"$BIN" --fix-report "Fake Fixed" "$T/fix-big.md" works || true
BIG="$(cat "$T/fix-big.md" 2>/dev/null || true)"
OUT="$(fixform --fix-works-url "Fake Fixed")"
check '[ "$(wc -c < "$T/fix-big.md")" -lt 50000 ] && [ "$(tr -cd "\000" < "$T/fix-big.md" | wc -c | tr -d " ")" = 0 ] && has "$BIG" "lines, read from the end of its 293" && has "$BIG" "a line with a NUL � and a � byte" && has "$BIG" " [cut: 3000 characters]" && has "$BIG" "the last line" && ! has "$BIG" "xxxxxxxxxxxxxxxxxxxx"' "a large log is read from its end alone, its long line cut and its control characters replaced"
check 'has "$OUT" " | the last line |  | " && ! has "$OUT" "BAD"' "and the field carries no control character"
# A bottle whose Steam lists the game's library, named after another game: counted, never named, and it changes
# neither where the game runs nor the versions.
OB="$SUPPORT/CrossOver/Bottles/Other Title"
mkdir -p "$OB/drive_c/windows/system32" "$OB/drive_c/Program Files (x86)/Steam/config" "$OB/dosdevices"
touch "$OB/drive_c/windows/system32/dinput8.dll"
ln -s / "$OB/dosdevices/z:"
printf '"libraryfolders"\n{\n\t"0"\n\t{\n\t\t"path"\t\t"Z:%s"\n\t}\n}\n' "$(printf '%s' "$SUPPORT/Steam" | sed 's#/#\\\\#g')" \
  > "$OB/drive_c/Program Files (x86)/Steam/config/libraryfolders.vdf"
fixlog "fake fix line"
"$BIN" --fix-report "Fake Fixed" "$T/fix-bottle.md" works || true
FXB="$(cat "$T/fix-bottle.md" 2>/dev/null || true)"
OUT="$(fixform --fix-works-url "Fake Fixed")"
check 'has "$FXB" "- Runs in: a Steam Play prefix (~/Library/Application Support/Steam/steamapps/compatdata/5151/pfx); another CrossOver bottle whose Steam lists its library, not named here" && has "$FXB" "- In: Steam Play prefix (5151), another CrossOver bottle whose Steam lists its library, not named here" && ! has "$FXB" "Other Title"' "a bottle whose Steam lists the game's library, and holds another game, is counted in the report and not named"
check '! has "$OUT" "Other Title" && has "$OUT" "runs: A NotProton runner" && has "$OUT" ", catalog 4000000002; NotProton runner · CrossOver Preview 20261006 (27.0.0.41069, D3DMetal 4.0b3); macOS "' "and it changes neither where the form says the game runs nor the versions"
# With no prefix of its own yet, the game is still the Steam of macOS's, played with NotProton (the user,
# 2026-12-08): the form says so, as Games lists it, and not "A CrossOver bottle" from the bottle alone.
mv "$SUPPORT/Steam/steamapps/compatdata/5151" "$T/compat-5151"
OUT="$(fixform --fix-works-url "Fake Fixed")"
mv "$T/compat-5151" "$SUPPORT/Steam/steamapps/compatdata/5151"
check 'has "$OUT" "runs: A NotProton runner" && ! has "$OUT" "A CrossOver bottle" && ! has "$OUT" "BAD"' "a game the Steam of macOS has, with no prefix yet and a bottle whose Steam lists its library, runs in a NotProton runner"
rm -rf "$OB"
fixlog "a fix log line long enough that two hundred of them are more than an issue link carries"
OUT="$(fixform --fix-works-url "Fake Fixed")"
check 'has "$OUT" "log: The fix'"'"'s own log, fake-fix.log, is in the attached report: more than this link carries." && ! has "$OUT" "long enough"' "a log too long for the link is left to the report, and the field says so"
check 'has "$("$BIN" --works-without-url "Fake Fixed" 2>&1)" "Fake Fixed: Installed; Works Without the Fix… needs Not installed" && ! "$BIN" --works-without-url "Fake Fixed" >/dev/null 2>&1' "Works Without the Fix… is refused while the fix is installed"
rm "$FX/Bin/fake.dll"
OUT="$(fixform --works-without-url "Fake Fixed")"
check 'has "$OUT" "template: works-without-fix.yml" && has "$OUT" "title: [No longer needed] Fake Fixed" && has "$OUT" "game: Fake Fixed (Steam app 5151)" && has "$OUT" "toolkit: 4.0b3" && has "$OUT" "versions: MacGameFix " && [ "$(printf "%s\n" "$OUT" | cut -d: -f1 | tr "\n" " ")" = "template title game toolkit versions " ]' "with the fix removed, Works Without the Fix… opens its form with the game, the one D3DMetal there and the versions, and nothing else"
check 'has "$("$BIN" --fix-works-url "Fake Fixed" 2>&1)" "Fake Fixed: Not installed; It Works… needs Installed" && ! "$BIN" --fix-report "Fake Fixed" "$T/refused.md" >/dev/null 2>&1 && [ ! -e "$T/refused.md" ]' "and It Works… is refused, its report not written"
"$BIN" --fix-report "Fake Fixed" "$T/fix-without.md" without || true
check 'has "$(cat "$T/fix-without.md")" "- Report: it works without its fix, played with the fix removed" && has "$(cat "$T/fix-without.md")" "- State: Not installed" && has "$(cat "$T/fix-without.md")" "Written while the fix was in place: it is not installed now."' "the report without the fix says so, and that its log was written while the fix was in place"
rm "$FX/Bin/fake-fix.log"
"$BIN" --fix-report "Fake Fixed" "$T/fix-nolog.md" without || true
check 'has "$(cat "$T/fix-nolog.md")" "fake-fix.log: not in the game'"'"'s folder. The fix writes it beside its DLL while the game runs."' "a log the fix writes and is not there is said to be missing"
"$BIN" --fix-report "Fake Game" "$T/fix-game.md" || true
OUT="$(fixform --fix-works-url "Fake Game")"
check 'has "$(cat "$T/fix-game.md")" "The fix writes no log of its own beside its DLL." && has "$OUT" "log: The fix writes no log of its own. | " && ! has "$OUT" "backend:" && ! has "$OUT" "runs:" && ! has "$OUT" "BAD"' "a fix that writes no log says so, in the report and the form, and where it runs and the backend are left to the player"
# A macOS game, its fix in place: no Wine runs it, so where it runs and the backend are read from the folder.
mkdir -p "$FN/FakeNative.app/Contents/MacOS"; touch "$FN/FakeNative.app/Contents/MacOS/FakeNative" "$FN/fixed.marker"
native 1
OUT="$(fixform --fix-works-url "Fake Native")"
check 'has "$OUT" "runs: Native macOS (no Wine)" && has "$OUT" "backend: None (a macOS game)" && ! has "$OUT" "BAD"' "a macOS game's form says it runs natively, with no graphics backend"
unset MACGAMEFIX_PAD_LOG
rm -rf "$FX" "$FN" "$SUPPORT/Steam/steamapps/compatdata/5151" "$SUPPORT/Steam/steamapps/appmanifest_5151.acf" \
  "$SUPPORT/Steam/steamapps/appmanifest_4545.acf" "$SUPPORT/notproton"

echo "== new fixes, asked first"
# A newer release of the same fake catalog, and the agent pointed at it.
cp -R "$RES" "$T/res2"
/usr/bin/python3 - "$T/res2/catalog.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["version"] = 4000000005
# What the catalog says it brings, a line for each thing.
d["notes"] = "Fake Game, F.G. 2, runs its movies. And more words about it.\nA second thing"
json.dump(d, open(sys.argv[1], "w"))
PY
"$BIN" --make-catalog "$T/release2" --key "$T/test.key" --from "$T/res2" >/dev/null
check '/usr/bin/grep -q "Fake Game, F.G. 2, runs its movies" "$T/release2/catalog.json"' "a release's catalog carries what it brings, under its signature"
# A game's key as the app makes it (gameKey): its folder with symlinks resolved, which Foundation
# writes without /private when that is the same place.
fkey() { local p; p="$(cd "$1" && pwd -P)"; case "$p" in /private/*) [ -e "${p#/private}" ] && p="${p#/private}" ;; esac; printf '%s|%s' "$p" "$2"; }
due() { /usr/bin/python3 - "$SUPPORT/MacGameFix/agent-state.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["lastUpdateCheck"] = -1e9; json.dump(d, open(sys.argv[1], "w"))
PY
}
waiting() { /usr/bin/python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("available", 0))' "$SUPPORT/MacGameFix/agent-state.json"; }
newagent() { MACGAMEFIX_CATALOG_SOURCE="$T/release2" MACGAMEFIX_CATALOG_PUBKEY="$PUB" "$BIN" --agent-once 2>&1; }
before="$(readlink "$SUPPORT/MacGameFix/catalog/current")"
printf '{"kept":[],"updates":true,"askFirst":true}' > "$SUPPORT/MacGameFix/automatic.json"; due
check 'out="$(newagent)"; has "$out" "New fixes are ready (catalog 4000000005)" && has "$out" "Fake Game, F.G. 2, runs its movies. A second thing." && [ "$(readlink "$SUPPORT/MacGameFix/catalog/current")" = "$before" ] && [ "$(waiting)" = 4000000005 ]' "asked first, a newer catalog is offered and nothing is installed"
check 'out="$("$BIN" --updates-report 2>&1)"; has "$out" "fixes | catalog $before, of " && has "$out" "notice | An update is available: new fixes." && has "$out" "button | Update" && ! has "$out" "Relaunch"' "the notice offers the new fixes with Update, and there is no Relaunch for a catalog"
due
check '! has "$(newagent)" "New fixes are ready" && [ "$(readlink "$SUPPORT/MacGameFix/catalog/current")" = "$before" ]' "and offered once"
printf '{"kept":[],"updates":false,"askFirst":false}' > "$SUPPORT/MacGameFix/automatic.json"; due
newagent >/dev/null
check '[ "$(readlink "$SUPPORT/MacGameFix/catalog/current")" = "$before" ]' "with updates off, the agent takes nothing"
printf '{"kept":[],"updates":true,"askFirst":false}' > "$SUPPORT/MacGameFix/automatic.json"; due
out="$(newagent)"
check '[ "$(readlink "$SUPPORT/MacGameFix/catalog/current")" = 4000000005 ] && [ "$(waiting)" = 0 ]' "automatic, it is installed and no longer waiting"
check 'has "$out" "The fixes were updated. Fake Game, F.G. 2, runs its movies. A second thing."' "and the agent says what it brings, a name with dots in it whole"

echo "== what Settings › Updates says"
# --updates-report prints the section's lines and the notice's, from the words the window uses.
upd() { "$BIN" --updates-report "$@" 2>&1 || true; }
every() { printf '{"kept":[],"updates":%s,"askFirst":false,"updateMinutes":%s}' "$1" "$2" > "$SUPPORT/MacGameFix/automatic.json"; upd; }
out="$(upd)"
check 'has "$out" "app | MacGameFix $APPV" && has "$out" "fixes | catalog 4000000005, of " && has "$out" "modules | catalog "' "the app's version and each catalog in use, by its number and its day"
check 'has "$out" "looks | every hour" && has "$out" "notice | none"' "updates are looked for every hour, and with nothing waiting there is no notice"
check 'has "$(every true 10)" "looks | every 10 minutes" && has "$(every true 1440)" "looks | once a day" && has "$(every true 120)" "looks | every 2 hours"' "another interval in the settings file is said as it is"
check 'has "$(every true 1)" "looks | every 10 minutes" && has "$(every false 60)" "looks | never"' "nothing under ten minutes, and never with updates off"
# When anything new was last looked for: the latest of the four questions, whoever asked.
looked() { /usr/bin/python3 - "$SUPPORT/MacGameFix/agent-state.json" "$@" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
for key, value in zip(("lastUpdateCheck", "lastModulesCheck", "lastPluginsCheck", "lastAppCheck"), sys.argv[2:]): d[key] = float(value)
json.dump(d, open(sys.argv[1], "w"))
PY
}
cp "$SUPPORT/MacGameFix/agent-state.json" "$T/state.before-looked"
# Dates in the state file count from 2001: -1e9 is before any look, and 5e8 and 6e8 are days in 2016 and 2020.
looked -1e9 -1e9 -1e9 -1e9
check 'has "$(upd)" "looked | Not yet"' "before the first look, Settings says it has not looked yet"
looked 5e8 -1e9 -1e9 6e8
check 'out="$(upd)"; has "$out" "looked | " && has "$out" "2020" && ! has "$out" "2016" && ! has "$out" "Not yet"' "after it, the day and time of the latest of the four questions"
looked -1e9 -1e9 6e8 -1e9
check 'out="$(upd)"; has "$out" "2020" && ! has "$out" "Not yet"' "and a look for the NotProton plugins alone counts as one"
cp "$T/state.before-looked" "$SUPPORT/MacGameFix/agent-state.json"
printf '{"kept":[],"updates":true,"askFirst":false}' > "$SUPPORT/MacGameFix/automatic.json"

echo "== the Wine modules, on their own"
# A Wine modules' catalog of fake modules for build 27.0.0.41069, signed with the test key.
RESM="$T/resm"; mkdir -p "$RESM"
cp "$HERE/MacGameFix.app/Contents/Resources/engine-modules.sh" "$RESM/"
MODS="x86_64-windows/winebus.sys x86_64-windows/mmdevapi.dll x86_64-unix/winecoreaudio.so"
for f in $MODS; do echo "module $f" > "$RESM/engine-27.0.0.41069-$(printf '%s' "$f" | tr / -)"; done
/usr/bin/python3 - "$RESM" <<'PY'
import hashlib, json, os, sys
res = sys.argv[1]
mods = sorted(n for n in os.listdir(res) if n.startswith("engine-27"))
files = {n[len("engine-27.0.0.41069-"):].replace("-windows-", "-windows/").replace("-unix-", "-unix/"):
         hashlib.sha256(open(os.path.join(res, n), "rb").read()).hexdigest() for n in mods}
json.dump({"builds": [{"build": "27.0.0.41069", "crossover": "Test", "wine": "11.17", "files": files}]},
          open(os.path.join(res, "engine-modules.json"), "w"))
names = mods + ["engine-modules.sh", "engine-modules.json"]
json.dump({"version": 4000000010, "minimumApp": "1.5.0",
           "files": {n: hashlib.sha256(open(os.path.join(res, n), "rb").read()).hexdigest() for n in names}},
          open(os.path.join(res, "modules.json"), "w"))
PY
# A module with an extended attribute of its own, which --make-catalog copies with the file: without
# ditto's --noextattr it would go into modules.zip as an AppleDouble "._" entry beside the file.
xattr -w com.macgamefix.test 1 "$RESM/engine-27.0.0.41069-x86_64-windows-winebus.sys"
"$BIN" --make-catalog "$T/mrelease" --key "$T/test.key" --from "$RESM" >/dev/null
# No AppleDouble "._" entry beside each file (the released modules.zip of 2.0.2 carried 118).
check '[ -f "$T/mrelease/modules.zip" ] && /usr/bin/unzip -Z1 "$T/mrelease/modules.zip" | grep -q "x86_64-windows-winebus.sys" && ! /usr/bin/unzip -Z1 "$T/mrelease/modules.zip" | grep -q "\._"' "modules.zip carries no AppleDouble entries, even for a file with an extended attribute"
cp "$T/release2/"catalog.* "$T/mrelease/"
modagent() { MACGAMEFIX_CATALOG_SOURCE="$T/mrelease" MACGAMEFIX_CATALOG_PUBKEY="$PUB" "$BIN" --agent-once 2>&1; }
mdue() { /usr/bin/python3 - "$SUPPORT/MacGameFix/agent-state.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["lastModulesCheck"] = -1e9; d["lastUpdateCheck"] = 1e10; json.dump(d, open(sys.argv[1], "w"))
PY
}
runner() { # a fake runner with CodeWeavers' files: <folder name> <Preview date>
  local r="$SUPPORT/notproton/runners/$1/CrossOver"
  mkdir -p "$r/lib/wine/x86_64-unix" "$r/lib/wine/x86_64-windows" "$r/etc"
  printf '"BuildTag" = "cxpreview-%s-rc1"\n' "$2" > "$r/etc/CrossOver.conf"
  printf 'x wine-11.17-8909 x' > "$r/lib/wine/x86_64-unix/ntdll.so"
  for f in $MODS; do echo "CodeWeavers' $f" > "$r/lib/wine/$f"; done
  printf '%s' "$r"
}
ours() { [ "$(cat "$1/lib/wine/x86_64-windows/winebus.sys")" = "module x86_64-windows/winebus.sys" ]; }
settings() { # modulesAskFirst, kept list, declined list (JSON)
  printf '{"kept":[],"updates":false,"modulesUpdates":true,"modulesAskFirst":%s,"modulesKept":%s,"modulesDeclined":%s}' "$1" "$2" "$3" \
    > "$SUPPORT/MacGameFix/automatic.json"
}
R1="$(runner crossover-27.0.0.41069-fex 20261006)"
settings false "[\"$R1\"]" "[]"; mdue
OUT="$(modagent)"
check '[ "$(readlink "$SUPPORT/MacGameFix/modules/current")" = 4000000010 ] && has "$OUT" "DualSense controllers put back in NotProton runner · CrossOver Preview 20261006" && ours "$R1"' "automatic: the modules' own catalog is taken, and the modules go back into a runner they were kept in"
check '[ "$(readlink "$SUPPORT/MacGameFix/catalog/current")" = 4000000005 ]' "without touching the fixes' catalog"
for f in $MODS; do echo "CodeWeavers' updated $f" > "$R1/lib/wine/$f"; done
check 'has "$(modagent)" "put back in" && ours "$R1"' "after a CrossOver update they are put back"
R2="$(runner crossover-27.0.0.41069 20261007)"
check 'has "$(modagent)" "installed in the new NotProton runner · CrossOver Preview 20261007" && ours "$R2"' "a runner for a new CrossOver build gets them, since a runner has them"
RV="$(runner 'crossover-27.0.0.41069-fex+mgf-test-window@0123456789ab' 20261006)"
OUT="$(modagent)"
check '! ours "$RV" && ! has "$OUT" "mgf-test-window" && ! has "$("$BIN" --engine-report 2>&1)" "mgf-test-window"' "a NotProton runner variant (a copy NotProton remakes) is neither listed nor given the modules"
rm -rf "$SUPPORT/notproton/runners/crossover-27.0.0.41069-fex+mgf-test-window@0123456789ab"
printf '{"kept":[],"updates":false,"modulesUpdates":true,"modulesAskFirst":false,"modulesKept":["%s"],"modulesDeclined":[],"modulesNewBuilds":false}' "$R1" \
  > "$SUPPORT/MacGameFix/automatic.json"
R3="$(runner crossover-27.0.0.41069-other 20261008)"
modagent >/dev/null
check '! ours "$R3"' "unless new CrossOver builds are turned off"
rm -rf "$SUPPORT/notproton/runners/crossover-27.0.0.41069-other"
settings false "[\"$R1\"]" "[\"$R2\"]"
for f in $MODS; do echo "CodeWeavers' $f" > "$R2/lib/wine/$f"; done
modagent >/dev/null
check '! ours "$R2"' "a runner the user took them out of is left alone"
APPDIR="$MACGAMEFIX_HOME/Applications/CrossOver Test.app"
mkdir -p "$APPDIR/Contents/SharedSupport/CrossOver/lib/wine/x86_64-unix" "$APPDIR/Contents/SharedSupport/CrossOver/lib/wine/x86_64-windows"
/usr/libexec/PlistBuddy -c 'Add :CFBundleVersion string 27.0.0.41069' "$APPDIR/Contents/Info.plist" >/dev/null
printf 'x wine-11.17-8909 x' > "$APPDIR/Contents/SharedSupport/CrossOver/lib/wine/x86_64-unix/ntdll.so"
for f in $MODS; do echo "CodeWeavers' $f" > "$APPDIR/Contents/SharedSupport/CrossOver/lib/wine/$f"; done
settings false "[\"$R1\", \"$APPDIR/Contents/SharedSupport/CrossOver\"]" "[]"
OUT="$(modagent)"
check 'has "$OUT" "needs the DualSense controllers improvement again" && ! ours "$APPDIR/Contents/SharedSupport/CrossOver"' "a CrossOver app is only reported, even on automatic"
# A CrossOver app MacGameFix no longer keeps up (the stable CrossOver 26.3, which the catalog has no
# modules for from 2026-12-08), as an earlier install left it: the controls kept there, ours in place.
# The agent says so once, with what to install instead, and changes nothing in it; the report names
# what of ours is left, and Take Out (--engine-remove) puts CrossOver's own back.
STABLE="$MACGAMEFIX_HOME/Applications/CrossOver.app"; SX="$STABLE/Contents/SharedSupport/CrossOver"
SB="$SUPPORT/MacGameFix/engine-backup/CrossOver.app-26.3.0.39832"
mkdir -p "$SX/lib/wine/x86_64-unix" "$SX/lib/wine/x86_64-windows"
/usr/libexec/PlistBuddy -c 'Add :CFBundleVersion string 26.3.0.39832' "$STABLE/Contents/Info.plist" >/dev/null
printf 'x wine-11.0-8726 x' > "$SX/lib/wine/x86_64-unix/ntdll.so"
for f in $MODS; do
  mkdir -p "$SB/$(dirname "$f")"; echo "CodeWeavers' $f" > "$SB/$f"; echo "module $f" > "$SX/lib/wine/$f"
  printf '%s  %s\n' "$(shasum -a 256 "$SX/lib/wine/$f" | cut -d' ' -f1)" "$f" >> "$SB/installed.list"
done
settings false "[\"$R1\", \"$SX\"]" "[]"
OUT="$(modagent)"
check 'has "$OUT" "MacGameFix no longer keeps up CrossOver 26.3. Install CrossOver Preview to keep using MacGameFix with CrossOver." && has "$OUT" "Take Out on its row" && ! has "$OUT" "CrossOver 26.3 needs" && ours "$SX"' "a CrossOver 26.3 app the controls were kept in: the agent says MacGameFix no longer keeps it up, to install CrossOver Preview and that Take Out takes ours out, and leaves it as it is"
check '! has "$(modagent)" "no longer keeps up CrossOver 26.3"' "and says it once"
s26="$("$BIN" --engine-report 2>&1 | grep -F "CrossOver 26.3 |" || true)"
check 'has "$s26" "| not kept up" && has "$s26" "| controls noModules left"' "the report says it is not kept up and what of ours is left in it"
"$BIN" --engine-remove "$SX" --part controls >/dev/null 2>&1 || true
check '[ "$(cat "$SX/lib/wine/x86_64-windows/winebus.sys")" = "CodeWeavers'"'"' x86_64-windows/winebus.sys" ] && ! [ -d "$SB" ] && ! has "$("$BIN" --engine-report 2>&1 | grep -F "CrossOver 26.3 |")" "left"' "taking it out by hand puts CrossOver's own back from the backup"
# Nothing of ours in it any more, the controls still kept there, and a CrossOver Preview app that
# MacGameFix keeps up beside it: the agent says to play with that one, not to install it, says nothing
# of MacGameFix's is left in CrossOver 26.3, and no longer counts the controls as kept there.
PV="$MACGAMEFIX_HOME/Applications/CrossOver Preview.app"; PX="$PV/Contents/SharedSupport/CrossOver"
mkdir -p "$PX/lib/wine/x86_64-unix" "$PX/lib/wine/x86_64-windows" "$PX/etc"
/usr/libexec/PlistBuddy -c 'Add :CFBundleVersion string 27.0.0.41069' "$PV/Contents/Info.plist" >/dev/null
printf '"BuildTag" = "cxpreview-20261006-rc1"\n' > "$PX/etc/CrossOver.conf"
printf 'x wine-11.17-8909 x' > "$PX/lib/wine/x86_64-unix/ntdll.so"
for f in $MODS; do echo "CodeWeavers' $f" > "$PX/lib/wine/$f"; done
settings false "[\"$R1\", \"$SX\"]" "[]"
OUT="$(modagent)"
check 'has "$OUT" "It keeps up CrossOver Preview 20261006, which you have" && has "$OUT" "Nothing of MacGameFix'"'"'s is in CrossOver 26.3 any more" && ! has "$OUT" "Install CrossOver Preview" && ! grep -q "Applications/CrossOver.app" "$SUPPORT/MacGameFix/automatic.json"' "with a kept-up CrossOver Preview beside it and nothing of ours left: use that one, nothing is left, and it is no longer kept"
rm -rf "$STABLE" "$PV"
# NotProton's runner for 26.3, which the catalog has no build for any more, with the controls an
# earlier install put there and kept: the agent still takes them out, as it did while the catalog had
# 26.3 (engine-modules.sh, LEAVE), and the runner is no longer counted as kept.
R26="$SUPPORT/notproton/runners/crossover-26.3.0.39832/CrossOver"; S26="$SUPPORT/MacGameFix/engine-backup/crossover-26.3.0.39832"
mkdir -p "$R26/lib/wine/x86_64-unix" "$R26/lib/wine/x86_64-windows"
printf 'x wine-11.0-8726 x' > "$R26/lib/wine/x86_64-unix/ntdll.so"
for f in $MODS; do
  mkdir -p "$S26/$(dirname "$f")"; echo "CodeWeavers' $f" > "$S26/$f"; echo "module $f" > "$R26/lib/wine/$f"
  printf '%s  %s\n' "$(shasum -a 256 "$R26/lib/wine/$f" | cut -d' ' -f1)" "$f" >> "$S26/installed.list"
done
settings false "[\"$R1\", \"$R26\"]" "[]"
OUT="$(modagent)"
check 'has "$OUT" "DualSense controllers taken out of NotProton runner · CrossOver 26.3" && [ "$(cat "$R26/lib/wine/x86_64-windows/winebus.sys")" = "CodeWeavers'"'"' x86_64-windows/winebus.sys" ] && ! grep -q "crossover-26.3" "$SUPPORT/MacGameFix/automatic.json"' "NotProton's 26.3 runner with an earlier install's controls: the agent puts CodeWeavers' back and forgets it"
rm -rf "$SUPPORT/notproton/runners/crossover-26.3.0.39832"
for f in $MODS; do echo "CodeWeavers' $f" > "$R1/lib/wine/$f"; done
settings true "[\"$R1\"]" "[]"
OUT="$(modagent)"
check 'has "$OUT" "needs the DualSense controllers improvement again" && ! ours "$R1"' "asked first, a runner is reported and left as it is"
settings false "[\"$R1\"]" "[]"
printf '{"kept":[],"updates":false,"modulesUpdates":false}' > "$SUPPORT/MacGameFix/automatic.json"
modagent >/dev/null
check '! ours "$R1"' "with the Wine modules off, nothing is done"
# Copy protection under Rosetta (the Intel side's ntdll.so) is no longer put into a CrossOver
# (EnginePart.offered): the agent neither installs it nor puts it back, whatever the settings of
# an earlier version say, and the command line still takes it out. A modules' catalog that
# carries the file stands in.
RESM2="$T/resm2"; mkdir -p "$RESM2"; cp "$RESM"/engine-27* "$RESM"/engine-modules.sh "$RESM2/"
printf 'module x wine-11.17-8909 x' > "$RESM2/engine-27.0.0.41069-x86_64-unix-ntdll.so"
/usr/bin/python3 - "$RESM2" <<'PY'
import hashlib, json, os, sys
res = sys.argv[1]
mods = sorted(n for n in os.listdir(res) if n.startswith("engine-27"))
files = {n[len("engine-27.0.0.41069-"):].replace("-windows-", "-windows/").replace("-unix-", "-unix/"):
         hashlib.sha256(open(os.path.join(res, n), "rb").read()).hexdigest() for n in mods}
json.dump({"builds": [{"build": "27.0.0.41069", "crossover": "Test", "wine": "11.17", "files": files}]},
          open(os.path.join(res, "engine-modules.json"), "w"))
names = mods + ["engine-modules.sh", "engine-modules.json"]
json.dump({"version": 4000000011, "minimumApp": "1.5.0",
           "files": {n: hashlib.sha256(open(os.path.join(res, n), "rb").read()).hexdigest() for n in names}},
          open(os.path.join(res, "modules.json"), "w"))
PY
"$BIN" --make-catalog "$T/mrelease2" --key "$T/test.key" --from "$RESM2" >/dev/null
cp "$T/release2/"catalog.* "$T/mrelease2/"
modagent2() { MACGAMEFIX_CATALOG_SOURCE="$T/mrelease2" MACGAMEFIX_CATALOG_PUBKEY="$PUB" "$BIN" --agent-once 2>&1; }
r1ntdll() { cat "$R1/lib/wine/x86_64-unix/ntdll.so"; }
printf '{"kept":[],"updates":false,"modulesUpdates":true,"modulesAskFirst":false,"modulesKept":["%s"],"modulesDeclined":[],"rosettaKept":["%s"]}' "$R1" "$R1" \
  > "$SUPPORT/MacGameFix/automatic.json"; mdue
OUT="$(modagent2)"
check '[ "$(readlink "$SUPPORT/MacGameFix/modules/current")" = 4000000011 ] && ours "$R1" && [ "$(r1ntdll)" = "x wine-11.17-8909 x" ] && ! has "$OUT" "Copy protection"' "the agent no longer puts Copy protection under Rosetta into a runner, even one an earlier version kept it in; the controls still go in"
"$BIN" --engine-install "$R1" --part rosetta >/dev/null 2>&1 || true
check '[ "$(r1ntdll)" = "module x wine-11.17-8909 x" ] && has "$(engine 20261006)" "| rosetta installed"' "a runner that has it, as an earlier version left it"
printf 'x wine-11.17-8909 x' > "$R1/lib/wine/x86_64-unix/ntdll.so"
OUT="$(modagent2)"
check '[ "$(r1ntdll)" = "x wine-11.17-8909 x" ] && ! has "$OUT" "Copy protection"' "after a CrossOver update replaced it, the agent neither puts it back nor asks for it"
"$BIN" --engine-install "$R1" --part rosetta >/dev/null 2>&1 || true
"$BIN" --engine-remove "$R1" --part rosetta >/dev/null 2>&1 || true
check '[ "$(r1ntdll)" = "x wine-11.17-8909 x" ] && ours "$R1" && has "$(engine 20261006)" "| rosetta absent"' "taking it out puts CrossOver's own file back and leaves the controls in"
# NotProton's runner for CrossOver 26.3 no longer gets the controls (LEAVE in engine-modules.sh,
# 2026-12-07: the controls are not made for NotProton's CrossOver 26 tool). One that has them
# from an earlier version reads outdated; the agent's update takes them out, CodeWeavers' own
# back, says so without calling it a failure, and no longer keeps the runner. A modules' catalog
# that also carries modules for 26.3 stands in.
RESM3="$T/resm3"; mkdir -p "$RESM3"; cp "$RESM2"/engine-27* "$RESM2"/engine-modules.sh "$RESM3/"
for f in $MODS; do echo "module $f" > "$RESM3/engine-26.3.0.39832-$(printf '%s' "$f" | tr / -)"; done
/usr/bin/python3 - "$RESM3" <<'PY'
import hashlib, json, os, sys
res = sys.argv[1]
def files(build):
    pre = "engine-%s-" % build
    return {n[len(pre):].replace("-windows-", "-windows/").replace("-unix-", "-unix/"):
            hashlib.sha256(open(os.path.join(res, n), "rb").read()).hexdigest()
            for n in sorted(os.listdir(res)) if n.startswith(pre)}
json.dump({"builds": [{"build": "27.0.0.41069", "crossover": "Test", "wine": "11.17", "files": files("27.0.0.41069")},
                      {"build": "26.3.0.39832", "crossover": "Test stable", "wine": "11.0", "files": files("26.3.0.39832")}]},
          open(os.path.join(res, "engine-modules.json"), "w"))
names = sorted(n for n in os.listdir(res) if n.startswith("engine-"))
json.dump({"version": 4000000012, "minimumApp": "1.5.0",
           "files": {n: hashlib.sha256(open(os.path.join(res, n), "rb").read()).hexdigest() for n in names}},
          open(os.path.join(res, "modules.json"), "w"))
PY
"$BIN" --make-catalog "$T/mrelease3" --key "$T/test.key" --from "$RESM3" >/dev/null
cp "$T/release2/"catalog.* "$T/mrelease3/"
modagent3() { MACGAMEFIX_CATALOG_SOURCE="$T/mrelease3" MACGAMEFIX_CATALOG_PUBKEY="$PUB" "$BIN" --agent-once 2>&1; }
R26="$SUPPORT/notproton/runners/crossover-26.3.0.39832/CrossOver"; B26="$SUPPORT/MacGameFix/engine-backup/crossover-26.3.0.39832"
mkdir -p "$R26/lib/wine/x86_64-unix" "$R26/lib/wine/x86_64-windows"
printf 'x wine-11.0-8726 x' > "$R26/lib/wine/x86_64-unix/ntdll.so"
for f in $MODS; do   # as an earlier version left it: ours in place and on the list, CodeWeavers' kept
  mkdir -p "$B26/$(dirname "$f")"; echo "CodeWeavers' $f" > "$B26/$f"; echo "module $f" > "$R26/lib/wine/$f"
  printf '%s  %s\n' "$(shasum -a 256 "$R26/lib/wine/$f" | cut -d' ' -f1)" "$f" >> "$B26/installed.list"
done
cw26() { local f; for f in $MODS; do [ "$(cat "$R26/lib/wine/$f")" = "CodeWeavers' $f" ] || return 1; done; }
engine26() { "$BIN" --engine-report 2>&1 | grep -F "runner · CrossOver 26.3 |" || true; }
# The catalog is taken first, with the 26.3 runner not kept, so nothing is changed in it yet.
printf '{"kept":[],"updates":false,"modulesUpdates":true,"modulesAskFirst":false,"modulesKept":["%s"],"modulesDeclined":[],"modulesNewBuilds":false}' "$R1" \
  > "$SUPPORT/MacGameFix/automatic.json"; mdue
modagent3 >/dev/null
# Asked first, the agent's note says what the update does: it takes the improvement out.
printf '{"kept":[],"updates":false,"modulesUpdates":true,"modulesAskFirst":true,"modulesKept":["%s","%s"],"modulesDeclined":[]}' "$R1" "$R26" \
  > "$SUPPORT/MacGameFix/automatic.json"
OUT="$(modagent3)"
check '[ "$(readlink "$SUPPORT/MacGameFix/modules/current")" = 4000000012 ] && has "$OUT" "DualSense controllers is no longer put into NotProton runner · CrossOver 26.3. Update it in MacGameFix'"'"'s Improvements tab to put CrossOver'"'"'s own files back." && ! has "$OUT" "CrossOver 26.3 needs a newer" && ! cw26 && has "$(engine26)" "| controls outdated"' "asked first, a 26.3 runner that still has the controls: the note says the update takes them out, not that newer ones are needed, and nothing is changed"
printf '{"kept":[],"updates":false,"modulesUpdates":true,"modulesAskFirst":false,"modulesKept":["%s","%s"],"modulesDeclined":[]}' "$R1" "$R26" \
  > "$SUPPORT/MacGameFix/automatic.json"
OUT="$(modagent3)"
check 'has "$OUT" "DualSense controllers taken out of NotProton runner · CrossOver 26.3" && ! has "$OUT" "could not go into" && cw26' "NotProton's runner for CrossOver 26.3 that still has the controls: the agent takes them out, CodeWeavers' own back, and does not call it a failure"
check 'has "$(engine26)" "| controls noModules" && ! grep -q "crossover-26.3.0.39832" "$SUPPORT/MacGameFix/automatic.json" && grep -q "crossover-27.0.0.41069-fex" "$SUPPORT/MacGameFix/automatic.json" && ours "$R1"' "then there is nothing of the controls for that runner, it is no longer kept, and the other runner keeps its own"
OUT="$(modagent3)"
check '! has "$OUT" "CrossOver 26.3" && cw26' "and the next pass leaves it alone"
rm -rf "$SUPPORT/notproton/runners/crossover-26.3.0.39832" "$B26"
printf '{"kept":[],"updates":false,"modulesUpdates":false}' > "$SUPPORT/MacGameFix/automatic.json"

echo "== the games on this Mac that new fixes touch"
# The next catalog carries build 3 of the fake fix and a first fix for a game that is on this
# Mac, Fake New; Fake Game has build 2 in its folder and is not marked Keep.
mkdir -p "$T/res3"; cp "$T/res2"/* "$T/res3/"
sed -i '' -e 's/Build 2 of the fake fix/Build 3 of the fake fix/' -e 's/= 2 \]; then echo installed/= 3 ]; then echo installed/' \
  -e 's/^echo 2 > /echo 3 > /' "$T/res3/install-fake.sh"
/usr/bin/python3 - "$T/res3" <<'PY'
import hashlib, json, pathlib, sys
res = pathlib.Path(sys.argv[1])
table = json.load(open(res / "games.json"))
new = dict(table["games"][0]); new.update(name="Fake New", exe="FakeNew.exe")
table["games"].append(new)
json.dump(table, open(res / "games.json", "w"))
d = json.load(open(res / "catalog.json")); d["version"] = 4000000007; d["notes"] = "Fake Game's fix, build 3"
d["files"] = {n: hashlib.sha256((res / n).read_bytes()).hexdigest() for n in d["files"]}
json.dump(d, open(res / "catalog.json", "w"))
PY
"$BIN" --make-catalog "$T/release3" --key "$T/test.key" --from "$T/res3" >/dev/null
NEWGAME="$SUPPORT/Steam/steamapps/common/Fake New"
mkdir -p "$NEWGAME"; touch "$NEWGAME/FakeNew.exe"
echo 2 > "$GAME/fixed.marker"; steam 7 4
thirdagent() { MACGAMEFIX_CATALOG_SOURCE="$T/release3" MACGAMEFIX_CATALOG_PUBKEY="$PUB" "$BIN" --agent-once 2>&1; }
learned() { /usr/bin/python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get("gamesCatalog", 0), len(d.get("fixesKnown") or []))' "$SUPPORT/MacGameFix/agent-state.json"; }
check '[ "$(learned)" = "4000000005 6" ]' "the agent has learned the fixes of the catalog in use, and said nothing of them"
printf '{"kept":[],"updates":true,"askFirst":true}' > "$SUPPORT/MacGameFix/automatic.json"; due
out="$(thirdagent)"
check 'has "$out" "New fixes are ready (catalog 4000000007)" && ! has "$out" "A newer fix is ready" && ! has "$out" "now has a fix"' "asked first, the catalog that waits is not looked into: no game is named yet"
printf '{"kept":[],"updates":true,"askFirst":false}' > "$SUPPORT/MacGameFix/automatic.json"; due
out="$(thirdagent)"
check '[ "$(readlink "$SUPPORT/MacGameFix/catalog/current")" = 4000000007 ] && has "$out" "ok : A newer fix is ready for: Fake Game. Game fixes, in MacGameFix'"'"'s Improvements › NotProton plugins, installs it; a game marked Keep gets it by itself."' "once the catalog is taken, a game here whose fix has a newer build is named, with Game fixes as where a NotProton game's fix is installed from"
check 'has "$out" "ok : MacGameFix now has a fix for: Fake New, on this Mac."' "and so is a game here that got its first fix"
check '[ "$(cat "$GAME/fixed.marker")" = 2 ] && [ ! -e "$NEWGAME/fixed.marker" ]' "nothing is installed in a game that is not marked Keep"
check 'has "$(menu)" "news | yes"' "and the menu bar shows its dot"
check 'has "$("$BIN" --updates-report 2>&1)" "games | A newer fix is ready for: Fake Game."' "the window's second notice names the game"
# A fix installed from the window only is not in that notice: its row's Install Again… offers it.
HANDGAME="$SUPPORT/Steam/steamapps/common/Fake Hand"
mkdir -p "$HANDGAME"; touch "$HANDGAME/FakeHand.exe"; echo 2 > "$HANDGAME/fixed.marker"
check 'out="$("$BIN" --updates-report 2>&1)"; has "$out" "games | A newer fix is ready for: Fake Game." && ! has "$out" "Fake Hand"' "an older build of a fix installed by hand is not in the notice"
rm -rf "$HANDGAME"
due
check '[ -z "$(thirdagent)" ]' "said once for a catalog"
# A game whose Keep the person turned off is told to turn it on, whatever its fix (2.1.1, Hint.of):
# Fake Game's fix is not one NotProton's Game fix row loads, and installing Game fixes leaves it out.
/usr/bin/python3 - "$SUPPORT/MacGameFix/agent-state.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["gamesCatalog"] = 4000000005; json.dump(d, open(sys.argv[1], "w"))
PY
printf '{"kept":[],"updates":true,"askFirst":false,"keepDeclined":["%s"]}' "$(fkey "$GAME" "Fake Game")" > "$SUPPORT/MacGameFix/automatic.json"; due
out="$(thirdagent)"
check 'has "$out" "A newer fix is ready for: Fake Game. Turn Keep on for the game in MacGameFix'"'"'s Games tab, and MacGameFix installs it." && ! has "$out" "Game fixes, in MacGameFix" && [ "$(cat "$GAME/fixed.marker")" = 2 ]' "a game whose Keep is off is told to turn it on, also one whose fix NotProton's plugins do not load, and nothing is installed"
# With the Game fixes entry installed, a fix NotProton's plugins do not load is told to turn Keep on
# too, not declined (2.1.1, Hint.of): Game fixes installs nothing for a game Steam installs later.
/usr/bin/python3 - "$SUPPORT/MacGameFix/agent-state.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["gamesCatalog"] = 4000000005; json.dump(d, open(sys.argv[1], "w"))
PY
printf '{"kept":[],"updates":true,"askFirst":false,"gameFixes":true}' > "$SUPPORT/MacGameFix/automatic.json"; due
out="$(thirdagent)"
check 'has "$out" "A newer fix is ready for: Fake Game. Turn Keep on for the game in MacGameFix'"'"'s Games tab, and MacGameFix installs it." && ! has "$out" "Game fixes, in MacGameFix" && [ "$(cat "$GAME/fixed.marker")" = 2 ]' "with the Game fixes entry installed, a game whose fix the plugins do not load is told to turn Keep on, not to install Game fixes"
# A fix being tested is named only while the testing switch is on: Fake Trial is the same folder's.
printf '{"kept":[],"updates":false,"testingFixes":true}' > "$SUPPORT/MacGameFix/automatic.json"
check 'has "$("$BIN" --updates-report 2>&1)" "games | A newer fix is ready for: Fake Game, Fake Trial."' "with the testing switch on, a fix being tested that is behind is named too"
printf '{"kept":[],"updates":false,"testingFixes":false}' > "$SUPPORT/MacGameFix/automatic.json"
check 'out="$("$BIN" --updates-report 2>&1)"; has "$out" "games | A newer fix is ready for: Fake Game." && ! has "$out" "Fake Trial"' "and with it off again, it is not"
printf '{"kept":[],"updates":true,"askFirst":false}' > "$SUPPORT/MacGameFix/automatic.json"
echo 3 > "$GAME/fixed.marker"
check 'has "$("$BIN" --updates-report 2>&1)" "games | none"' "with the newer build installed, the window's notice is gone"
# The same catalog arriving for a game marked Keep: the agent installs the newer build and says that alone.
/usr/bin/python3 - "$SUPPORT/MacGameFix/agent-state.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["gamesCatalog"] = 4000000005; json.dump(d, open(sys.argv[1], "w"))
PY
echo 2 > "$GAME/fixed.marker"
printf '{"kept":[{"name":"Fake Game","folder":"%s"}],"updates":true,"askFirst":false}' "$GAME" > "$SUPPORT/MacGameFix/automatic.json"
out="$(thirdagent)"
check 'has "$out" "ok Fake Game: The fix is updated to the newer build." && ! has "$out" "A newer fix is ready" && [ "$(cat "$GAME/fixed.marker")" = 3 ]' "a game marked Keep gets the newer build by itself, and is not named as waiting"
# A MacGameFix that has never looked: it learns what is there and says nothing.
/usr/bin/python3 - "$SUPPORT/MacGameFix/agent-state.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d.pop("gamesCatalog", None); d.pop("fixesKnown", None); json.dump(d, open(sys.argv[1], "w"))
PY
echo 2 > "$GAME/fixed.marker"
printf '{"kept":[],"updates":false}' > "$SUPPORT/MacGameFix/automatic.json"
check '[ -z "$(thirdagent)" ] && [ "$(learned)" = "4000000007 7" ]' "the first look only learns: a fix that was already behind is not announced"
echo 3 > "$GAME/fixed.marker"; rm -rf "$NEWGAME"

echo "== a NotProton game Steam installs after the Game fixes entry"
# A fix NotProton's Game fix row can load (its "ways" have "plugin"), which puts rows into NotProton
# ("rows", as every such fix of the catalog does). With the Game fixes entry
# installed (automatic.json's gameFixes), the agent installs it by the row once Steam and NotProton
# are closed and marks the game Keep (Agent.adoptFound). The fake installer writes the way each
# install was asked for into "runs" and the way it went in by into row.marker; a file NOROW holds
# why the row cannot be used here, FAIL makes the install fail, WINDOW is a script it runs
# while it installs, standing for the window saving the settings meanwhile, and OLD makes a fix
# in place an older build's, and HALF one in place but not whole. SWITCHES holds what --status says
# of the row's switches in the game's launch options, on or off (none said without it, as an older
# catalog's installers say none); each install writes its MGVF_FILES_ONLY into "filesonly", and
# REFUSE makes an install of the files only refuse with 75, as one that finds a switch missing.
# Each install writes its MGVF_HOST_MUST_BE_CLOSED into "hostclosed", and OPENED stands for Steam
# opened after the agent found it closed: with that variable the install refuses with 75, as
# notproton-plugins.sh's gate does; without it the files go in, as with the rows left off.
# Each --status adds a line to "looks", so a test can tell the agent did not ask.
mkdir -p "$T/res4"; cp "$T/res3"/* "$T/res4/"
cat > "$T/res4/install-fakerow.sh" <<'SH'
#!/bin/bash
dir="$1"
case "${2:-}" in
  --status)
    echo x >> "$dir/looks"
    if [ -f "$dir/NOROW" ]; then echo "plugin: no: $(cat "$dir/NOROW")"; else echo "plugin: yes"; fi
    if [ -f "$dir/SWITCHES" ]; then echo "switches: $(cat "$dir/SWITCHES")"; fi
    if [ -f "$dir/row.marker" ]; then
      echo "way: $(cat "$dir/row.marker")"
      if [ -f "$dir/HALF" ]; then echo half; elif [ -f "$dir/OLD" ]; then echo outdated; else echo installed; fi
    else echo absent; fi
    exit 0 ;;
  --restore) rm -f "$dir/row.marker"; exit 0 ;;
esac
echo "${MGVF_FIX_WAY:-none}" >> "$dir/runs"
echo "${MGVF_FILES_ONLY:-0}" >> "$dir/filesonly"
if [ "${MGVF_FILES_ONLY:-0}" = 1 ] && [ -f "$dir/REFUSE" ]; then echo "error: Steam is open: the game's launch options need it closed. Nothing was changed." >&2; exit 75; fi
echo "${MGVF_HOST_MUST_BE_CLOSED:-0}" >> "$dir/hostclosed"
if [ "${MGVF_HOST_MUST_BE_CLOSED:-0}" = 1 ] && [ -f "$dir/OPENED" ]; then echo "error: Steam is open: the game's launch options need it closed. Nothing was changed." >&2; exit 75; fi
if [ -f "$dir/WINDOW" ]; then /bin/bash "$dir/WINDOW"; fi
if [ -f "$dir/FAIL" ]; then echo "cannot write the row"; exit 1; fi
echo "${MGVF_FIX_WAY:-folder}" > "$dir/row.marker"
SH
# The same for a fix that needs the game's prefix, as Forza Horizon 6's does: the prefix it is
# given is written into "runs" with the way, and the fix goes into that prefix.
cat > "$T/res4/install-fakerowpfx.sh" <<'SH'
#!/bin/bash
dir="$1"; pfx="${MGVF_BOTTLE:?no prefix given}"
case "${2:-}" in
  --status)
    echo "plugin: yes"
    if [ -f "$pfx/row.marker" ]; then echo "way: $(cat "$pfx/row.marker")"; echo installed; else echo absent; fi
    exit 0 ;;
  --restore) rm -f "$pfx/row.marker"; exit 0 ;;
esac
echo "${MGVF_FIX_WAY:-none} $pfx" >> "$dir/runs"
echo "${MGVF_FIX_WAY:-folder}" > "$pfx/row.marker"
SH
/usr/bin/python3 - "$T/res4" <<'PY'
import hashlib, json, pathlib, sys
res = pathlib.Path(sys.argv[1])
table = json.load(open(res / "games.json"))
row = dict(table["games"][0]); row.update(name="Fake Row", exe="FakeRow.exe", script="install-fakerow.sh", ways=["folder", "plugin"], rows=True)
table["games"].append(row)
row = dict(table["games"][0]); row.update(name="Fake Row Prefix", exe="FakeRowPrefix.exe", script="install-fakerowpfx.sh", needsPrefix=True, ways=["folder", "plugin"])
table["games"].append(row)
json.dump(table, open(res / "games.json", "w"))
d = json.load(open(res / "catalog.json")); d["version"] = 4000000008; d.pop("notes", None)
d["files"]["install-fakerow.sh"] = ""; d["files"]["install-fakerowpfx.sh"] = ""
d["files"] = {n: hashlib.sha256((res / n).read_bytes()).hexdigest() for n in d["files"]}
json.dump(d, open(res / "catalog.json", "w"))
PY
"$BIN" --make-catalog "$T/release4" --key "$T/test.key" --from "$T/res4" >/dev/null
check 'has "$(update "$T/release4" --pubkey "$PUB")" "catalog 4000000008"' "a catalog with a fix NotProton's Game fix row loads is taken"
FR4="$SUPPORT/Steam/steamapps/common/Fake Row"; mkdir -p "$FR4" "$SUPPORT/notproton"; touch "$FR4/FakeRow.exe"
rowsteam() { # buildid, StateFlags
  printf '"AppState"\n{\n\t"appid"\t\t"4646"\n\t"name"\t\t"Fake Row"\n\t"StateFlags"\t\t"%s"\n\t"installdir"\t\t"Fake Row"\n\t"buildid"\t\t"%s"\n}\n' "$2" "$1" > "$SUPPORT/Steam/steamapps/appmanifest_4646.acf"
}
rowagent() { MACGAMEFIX_CATALOG_SOURCE="$T/release4" MACGAMEFIX_CATALOG_PUBKEY="$PUB" MGVF_STEAM_RUNNING="${ROWSTEAM:-0}" \
  MGVF_NOTPROTON_RUNNING="${ROWNP:-0}" "$BIN" --agent-once 2>&1; }
rowsettings() { # what automatic.json says: the games kept | those declined | gameFixes | batteryIcon
  /usr/bin/python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(",".join(k["name"] for k in d.get("kept", [])) + "|" + ",".join(d.get("keepDeclined", [])) + "|" + str(d.get("gameFixes")) + "|" + d.get("batteryIcon", "raccoon"))' "$SUPPORT/MacGameFix/automatic.json"
}
rowruns() { [ -f "$FR4/runs" ] && /usr/bin/grep -c . "$FR4/runs" || echo 0; }
rownew() { # the agent takes the catalog as new again, and Fake Row as a fix it did not have
  /usr/bin/python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["gamesCatalog"] = 4000000007; d["fixesKnown"] = [n for n in d.get("fixesKnown") or [] if n != "Fake Row"]; json.dump(d, open(sys.argv[1], "w"))' "$SUPPORT/MacGameFix/agent-state.json"
}
# The Steam inside a CrossOver bottle lists this library too, as the user's bottle lists the library
# on his external disk (SteamLibraryCross): the games here are still NotProton's, for everything in
# this section (the user, 2026-12-08: one library both Steams share; until then they were CrossOver's).
SB="$SUPPORT/CrossOver/Bottles/Shared Steam"
mkdir -p "$SB/drive_c/Program Files (x86)/Steam/config" "$SB/dosdevices"
ln -s / "$SB/dosdevices/z:"
printf '"libraryfolders"\n{\n\t"0"\n\t{\n\t\t"path"\t\t"Z:%s"\n\t}\n\t"1"\n\t{\n\t\t"path"\t\t"Z:%s"\n\t}\n}\n' \
  "$(printf '%s' "$SUPPORT/Steam" | sed 's#/#\\\\#g')" "$(printf '%s' "$T/cxlib" | sed 's#/#\\\\#g')" \
  > "$SB/drive_c/Program Files (x86)/Steam/config/libraryfolders.vdf"
rowsteam 1 4
printf '{"kept":[],"updates":false,"modulesUpdates":false}' > "$SUPPORT/MacGameFix/automatic.json"
OUT="$(rowagent)"
check '! has "$OUT" "Fake Row:" && [ "$(rowruns)" = 0 ] && [ "$(rowsettings)" = "||False|raccoon" ]' "with no Game fixes entry recorded, the agent reads it once from the entry, which this catalog has no installer for, records it as not installed, and installs nothing"
printf '{"kept":[],"updates":false,"modulesUpdates":false,"gameFixes":false}' > "$SUPPORT/MacGameFix/automatic.json"
check '[ -z "$(rowagent)" ] && [ "$(rowruns)" = 0 ] && [ "$(rowsettings)" = "||False|raccoon" ]' "with the entry removed, nothing either"
printf '{"kept":[],"updates":false,"modulesUpdates":false,"gameFixes":true}' > "$SUPPORT/MacGameFix/automatic.json"
rownew
check 'OUT="$(ROWSTEAM=1 rowagent)"; ! has "$OUT" "now has a fix for: Fake Row" && has "$OUT" "ok Fake Row: Its fix goes in by itself once Steam is closed." && [ "$(rowruns)" = 0 ]' "with the entry installed, a catalog with a fix for a NotProton game here does not send the user to the Games tab: the agent installs it, and says it waits for Steam to close"
check '[ -z "$(ROWSTEAM=1 rowagent)" ] && [ -z "$(ROWNP=1 rowagent)" ] && [ "$(rowruns)" = 0 ] && [ "$(rowsettings)" = "||True|raccoon" ]' "with the entry installed, nothing is run while Steam or NotProton is open, and the wait is said once"
rowforget() { # the agent forgets what it said of Fake Row while it waited
  /usr/bin/python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["games"] = {k: v for k, v in d.get("games", {}).items() if not (k.startswith("wait:") and k.endswith("|Fake Row"))}; json.dump(d, open(sys.argv[1], "w"))' "$SUPPORT/MacGameFix/agent-state.json"
}
rowforget
check 'has "$(ROWNP=1 rowagent)" "ok Fake Row: Its fix goes in by itself once NotProton is closed." && [ "$(rowruns)" = 0 ]' "the wait names NotProton when it alone is open"
rowforget
check 'has "$(ROWSTEAM=1 ROWNP=1 rowagent)" "ok Fake Row: Its fix goes in by itself once Steam and NotProton are closed." && [ "$(rowruns)" = 0 ]' "and both when both are open"
rowforget; echo plugin > "$FR4/row.marker"
check '[ -z "$(ROWSTEAM=1 rowagent)" ] && [ "$(rowruns)" = 0 ]' "a fix already in place (laid down ahead), which the agent keeps with nothing run, is not promised"
rm -f "$FR4/row.marker"; rowforget; echo "the game runs a FEX tool" > "$FR4/NOROW"
check '[ -z "$(ROWSTEAM=1 rowagent)" ] && [ "$(rowruns)" = 0 ]' "nor one the row cannot load, which the agent refuses"
rm -f "$FR4/NOROW"; rowforget
touch "$FR4/FAIL"
OUT="$(rowagent)"
check 'has "$OUT" "FAILED Fake Row: The installer failed (status 1)." && [ "$(cat "$FR4/runs")" = plugin ] && [ "$(rowsettings)" = "||True|raccoon" ]' "a failing install by the row is reported, and the game is not kept"
check '[ -z "$(rowagent)" ] && [ "$(rowruns)" = 1 ]' "and said once: nothing is run or said again while nothing changes"
check '[ -z "$(ROWSTEAM=1 rowagent)" ] && [ "$(rowruns)" = 1 ]' "nor that it waits for Steam: what failed is not promised to go in"
# The game's key as the app writes it (gameKey), from what the agent remembers of the game.
ROWKEY="$(/usr/bin/python3 -c 'import json,sys; print(next(iter([k[6:] for k in json.load(open(sys.argv[1])).get("games", {}) if k.startswith("adopt:") and k.endswith("|Fake Row")]), ""))' "$SUPPORT/MacGameFix/agent-state.json" || true)"
check '[ -n "$ROWKEY" ]' "the agent remembers the game it could not install, by its key"
rowsteam 2 4
printf '{"kept":[],"updates":false,"modulesUpdates":false,"gameFixes":true,"keepDeclined":["%s"]}' "$ROWKEY" > "$SUPPORT/MacGameFix/automatic.json"
check '[ -z "$(rowagent)" ] && [ "$(rowruns)" = 1 ] && [ "$(rowsettings)" = "|$ROWKEY|True|raccoon" ]' "a game whose Keep the user turned off is left alone, a new build of it too"
rownew
check 'OUT="$(rowagent)"; has "$OUT" "now has a fix for: Fake Row, on this Mac. Turn Keep on for the game in MacGameFix'"'"'s Games tab, and MacGameFix installs it." && [ "$(rowruns)" = 1 ]' "and a catalog with a fix for it says to turn its Keep on in Games, where nothing else installs it"
printf '{"kept":[],"updates":false,"modulesUpdates":false,"gameFixes":true}' > "$SUPPORT/MacGameFix/automatic.json"
check 'has "$(rowagent)" "FAILED Fake Row: The installer failed (status 1)." && [ "$(rowruns)" = 2 ]' "otherwise a new build of the game is tried again, and a failure said again"
# While it installs, the window saves the settings: another game kept, another icon.
rm -f "$FR4/FAIL"; rowsteam 3 4
printf '/usr/bin/python3 -c '"'"'import json,sys; d=json.load(open(sys.argv[1])); d["kept"].append({"name": "Window Game", "folder": "/nonexistent"}); d["batteryIcon"] = "none"; json.dump(d, open(sys.argv[1], "w"))'"'"' "%s"\n' "$SUPPORT/MacGameFix/automatic.json" > "$FR4/WINDOW"
OUT="$(rowagent)"
check 'has "$OUT" "ok Fake Row: The fix is installed by NotProton'"'"'s Game fix row; MacGameFix keeps it after updates." && [ "$(cat "$FR4/row.marker")" = plugin ] && [ "$(rowruns)" = 3 ] && [ "$(tail -1 "$FR4/runs")" = plugin ]' "with the install working, the fix goes in by the row, and that is said"
check '[ "$(rowsettings)" = "Window Game,Fake Row||True|none" ]' "the game is kept, and what the window saved meanwhile is kept too"
rm -f "$FR4/WINDOW"
check '[ -z "$(rowagent)" ] && [ "$(rowruns)" = 3 ] && [ "$(rowsettings)" = "Window Game,Fake Row||True|none" ]' "the next pass says nothing, and runs nothing"
# Kept from then on: after a Steam update that took the fix away, the agent puts it back by the row,
# not beside the game, which is where an install that names no way puts a fix that is not in.
rm -f "$FR4/row.marker"; rowsteam 4 4
check 'has "$(rowagent)" "ok Fake Row: Steam changed the game; the fix is back in place." && [ "$(cat "$FR4/row.marker")" = plugin ] && [ "$(tail -1 "$FR4/runs")" = plugin ]' "a kept NotProton game's fix is put back by the row"
rm -f "$FR4/row.marker"; echo "the game runs a FEX tool" > "$FR4/NOROW"; rowsteam 5 4
OUT="$(rowagent)"
check 'has "$OUT" "ok Fake Row: NotProton'"'"'s plugins cannot load this fix here: the game runs a FEX tool." && [ ! -e "$FR4/row.marker" ] && [ "$(rowruns)" = 4 ]' "where the row cannot load it, nothing is put beside the game instead, and the reason is said"
# A Mac from before the setting, whose Game fixes entry is installed: the catalog's script for it
# says so, for these two passes alone. The agent remembers Fake Row as a game it kept, which is
# not kept now: its Keep was lost when the fixes moved to the plugins, and it is taken up again
# (the user, 2026-12-08). Its fix is in place, so nothing is run and nothing is said.
rm -f "$FR4/NOROW"; echo plugin > "$FR4/row.marker"
AHEAD="$SUPPORT/MacGameFix/catalog/current/notproton-game-fixes-ahead.sh"
printf '#!/bin/bash\ncase "${1:-}" in --status) echo installed ;; esac\nexit 0\n' > "$AHEAD"
printf '{"kept":[],"updates":false,"modulesUpdates":false}' > "$SUPPORT/MacGameFix/automatic.json"
check '[ -z "$(rowagent)" ] && [ "$(rowruns)" = 4 ] && [ "$(rowsettings)" = "Fake Row||True|raccoon" ]' "with no Game fixes entry recorded and the entry installed, it is recorded installed, and a game the agent once kept, whose Keep was lost, is kept again, nothing declined"
# A game the agent never kept, as one Steam installed after the entry: taken up in that same pass.
/usr/bin/python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["games"] = {k: v for k, v in d.get("games", {}).items() if not k.endswith("|Fake Row")}; json.dump(d, open(sys.argv[1], "w"))' "$SUPPORT/MacGameFix/agent-state.json"
rm -f "$FR4/row.marker"; rowsteam 6 4
printf '{"kept":[],"updates":false,"modulesUpdates":false}' > "$SUPPORT/MacGameFix/automatic.json"
OUT="$(rowagent)"
check 'has "$OUT" "ok Fake Row: The fix is installed by NotProton'"'"'s Game fix row; MacGameFix keeps it after updates." && [ "$(rowruns)" = 5 ] && [ "$(tail -1 "$FR4/runs")" = plugin ] && [ "$(rowsettings)" = "Fake Row||True|raccoon" ]' "and a game the agent never kept is installed by the row and kept in that same pass"
# With the game's switches already in its launch options (written ahead with Steam closed,
# RowsByGame), its fix's files go in with Steam and NotProton's app open (the user, 2026-12-14):
# MGVF_FILES_ONLY tells the installer to refuse rather than leave a switch off.
rowfiles() { tail -1 "$FR4/filesonly" 2>/dev/null; }
# Builds 107 to 111: the CrossOver tests below go on from build 11.
rowdrop() { # Fake Row neither kept nor remembered, as a game Steam has just installed
  printf '{"kept":[],"updates":false,"modulesUpdates":false,"gameFixes":true}' > "$SUPPORT/MacGameFix/automatic.json"
  /usr/bin/python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["games"] = {k: v for k, v in d.get("games", {}).items() if not k.endswith("|Fake Row")}; json.dump(d, open(sys.argv[1], "w"))' "$SUPPORT/MacGameFix/agent-state.json"
}
rm -f "$FR4/row.marker"; rowsteam 107 4; echo on > "$FR4/SWITCHES"
OUT="$(ROWSTEAM=1 ROWNP=1 rowagent)"
check 'has "$OUT" "ok Fake Row: Steam changed the game; the fix is back in place." && [ "$(cat "$FR4/row.marker")" = plugin ] && [ "$(rowruns)" = 6 ] && [ "$(rowfiles)" = 1 ]' "a kept game Steam updated, whose switches are on, gets its fix back by the row with Steam and NotProton open, its files only"
rowlooks() { [ -f "$FR4/looks" ] && /usr/bin/grep -c . "$FR4/looks" || echo 0; }
rm -f "$FR4/row.marker"; rowsteam 108 4; echo off > "$FR4/SWITCHES"
OUT="$(ROWSTEAM=1 rowagent)"
check 'has "$OUT" "ok Fake Row: Its fix goes in by itself once Steam is closed." && [ "$(rowruns)" = 6 ] && [ ! -e "$FR4/row.marker" ]' "with its switches off it waits while Steam is open, and that is said"
ROWL="$(rowlooks)"
check '[ -z "$(ROWSTEAM=1 rowagent)" ] && [ "$(rowruns)" = 6 ] && [ "$(rowlooks)" = "$ROWL" ]' "said once, and while Steam stays open its --status is not asked again (its wait: memory)"
check 'has "$(rowagent)" "ok Fake Row: Steam changed the game; the fix is back in place." && [ "$(rowruns)" = 7 ] && [ "$(rowfiles)" = 0 ]' "and goes in whole once Steam and NotProton are closed"
rowdrop; rm -f "$FR4/row.marker"; rowsteam 109 4
OUT="$(ROWSTEAM=1 rowagent)"
check 'has "$OUT" "ok Fake Row: Its fix goes in by itself once Steam is closed." && [ "$(rowruns)" = 7 ] && [ "$(rowsettings)" = "||True|raccoon" ]' "a game Steam installed whose switches are off waits for Steam to close, and that is said"
rowsteam 110 4; echo on > "$FR4/SWITCHES"
OUT="$(ROWSTEAM=1 ROWNP=1 rowagent)"
check 'has "$OUT" "ok Fake Row: The fix is installed by NotProton'"'"'s Game fix row; MacGameFix keeps it after updates." && ! has "$OUT" "goes in by itself" && [ "$(rowruns)" = 8 ] && [ "$(tail -1 "$FR4/runs")" = plugin ] && [ "$(rowfiles)" = 1 ] && [ "$(rowsettings)" = "Fake Row||True|raccoon" ]' "one whose switches are on is installed by the row at once, with Steam and NotProton open, its files only, and kept"
check '[ -z "$(ROWSTEAM=1 rowagent)" ] && [ "$(rowruns)" = 8 ]' "and the next pass runs nothing"
rowdrop; rm -f "$FR4/row.marker"; rowsteam 111 4; touch "$FR4/REFUSE"
OUT="$(ROWSTEAM=1 rowagent)"
check '! has "$OUT" "FAILED" && has "$OUT" "ok Fake Row: Its fix goes in by itself once Steam is closed." && [ "$(rowruns)" = 9 ] && [ "$(rowsettings)" = "||True|raccoon" ]' "an install of the files only refused with 75 is no failure: the game waits for Steam, and that is said"
check '[ -z "$(ROWSTEAM=1 rowagent)" ] && [ "$(rowruns)" = 9 ]' "said once, and not run again while nothing changes"
rm -f "$FR4/REFUSE"
check 'has "$(rowagent)" "ok Fake Row: The fix is installed by NotProton'"'"'s Game fix row; MacGameFix keeps it after updates." && [ "$(rowruns)" = 10 ] && [ "$(rowfiles)" = 0 ] && [ "$(rowsettings)" = "Fake Row||True|raccoon" ]' "with Steam closed it goes in at the next pass, whole"
# The kept games' loop, refused with 75 (the review of 2026-12-14): it waits as adoptFound's games
# do, said once, and is not asked again, nor its installer run, while Steam stays open.
rowwaitkey() { /usr/bin/python3 -c 'import json,sys; print(sum(1 for k in json.load(open(sys.argv[1])).get("games", {}) if k.startswith("wait:") and k.endswith("|Fake Row")))' "$SUPPORT/MacGameFix/agent-state.json"; }
rm -f "$FR4/row.marker"; rowsteam 112 4; echo on > "$FR4/SWITCHES"; touch "$FR4/REFUSE"
OUT="$(ROWSTEAM=1 rowagent)"
check '! has "$OUT" "FAILED" && has "$OUT" "ok Fake Row: Its fix goes in by itself once Steam is closed." && [ "$(rowruns)" = 11 ] && [ "$(rowfiles)" = 1 ] && [ "$(rowwaitkey)" = 1 ]' "a kept game whose install of the files only is refused with 75 waits, no failure, and that is said"
ROWL="$(rowlooks)"
check '[ -z "$(ROWSTEAM=1 rowagent)" ] && [ "$(rowruns)" = 11 ] && [ "$(rowlooks)" = "$ROWL" ]' "and while Steam stays open neither its --status nor its installer is run again"
rm -f "$FR4/REFUSE"
check 'has "$(rowagent)" "ok Fake Row: Steam changed the game; the fix is back in place." && [ "$(rowruns)" = 12 ] && [ "$(rowfiles)" = 0 ] && [ "$(rowwaitkey)" = 0 ]' "with Steam closed it goes back in whole, and its wait is forgotten"
# A game started while its install waits for another (Fixer.run, unlessRunning): the agent asks again
# once it holds the lock, and with the game running starts no installer and reports nothing. Here a
# helper holds the lock until the agent has looked at the game, then starts the game and lets go. The
# game's path is in the helper's environment, not its command line, which the agent reads.
mkdir -p "$T/run"; printf '#!/bin/bash\nsleep 60\n' > "$T/run/FakeRow.exe"; chmod +x "$T/run/FakeRow.exe"
rowlocked() { # starts the helper and waits until it holds the lock
  rm -f "$T/rowgame.pid" "$T/rowlock.held"
  ROWGAME="$T/run/FakeRow.exe" /usr/bin/python3 - "$SUPPORT/MacGameFix/installer.lock" "$FR4/looks" "$T/rowgame.pid" "$T/rowlock.held" <<'PY' &
import fcntl, os, subprocess, sys, time
lock, looks, pidfile, held = sys.argv[1:5]
def count():
    try:
        return sum(1 for _ in open(looks))
    except OSError:
        return 0
fd = os.open(lock, os.O_CREAT | os.O_RDWR, 0o600)
fcntl.flock(fd, fcntl.LOCK_EX)
start = count()
open(held, "w").close()
end = time.time() + 30
while count() == start and time.time() < end:
    time.sleep(0.05)
time.sleep(1.5)
game = subprocess.Popen([os.environ["ROWGAME"], "60"], start_new_session=True)
open(pidfile, "w").write(str(game.pid))
time.sleep(0.5)
fcntl.flock(fd, fcntl.LOCK_UN)
PY
  ROWLOCK_PID=$!
  while [ ! -e "$T/rowlock.held" ]; do sleep 0.05; done
}
rowgameoff() { if [ -f "$T/rowgame.pid" ]; then kill "$(cat "$T/rowgame.pid")" 2>/dev/null || true; rm -f "$T/rowgame.pid"; fi; GAME_PID=0; }
rm -f "$FR4/row.marker"; rowsteam 113 4
rowlocked
OUT="$(ROWSTEAM=1 rowagent)"; wait "$ROWLOCK_PID" 2>/dev/null || true; GAME_PID="$(cat "$T/rowgame.pid" 2>/dev/null || echo 0)"
check '[ -z "$OUT" ] && [ "$(rowruns)" = 12 ] && [ ! -e "$FR4/row.marker" ] && [ "$GAME_PID" -gt 0 ]' "a kept game started while its install waited for the lock gets no installer run with Steam open, and no failure"
check '[ -z "$(ROWSTEAM=1 rowagent)" ] && [ "$(rowruns)" = 12 ]' "nor at the next pass while it runs"
rowgameoff
check 'has "$(ROWSTEAM=1 rowagent)" "ok Fake Row: Steam changed the game; the fix is back in place." && [ "$(rowruns)" = 13 ] && [ "$(rowfiles)" = 1 ]' "once it is closed its files go in, with Steam open"
# The same in adoptFound's loop for Steam open: a game found running is not asked its --status at
# every pass, and one started while its install waited for the lock gets no installer.
rowdrop; rm -f "$FR4/row.marker"; rowsteam 114 4
"$T/run/FakeRow.exe" 60 & GAME_PID=$!
ROWL="$(rowlooks)"
check '[ -z "$(ROWSTEAM=1 rowagent)" ] && [ -z "$(ROWSTEAM=1 rowagent)" ] && [ "$(rowruns)" = 13 ] && [ "$(rowlooks)" = "$ROWL" ] && [ "$(rowsettings)" = "||True|raccoon" ]' "a game Steam installed that is running is not asked its --status while Steam is open, pass after pass"
kill "$GAME_PID" 2>/dev/null; wait "$GAME_PID" 2>/dev/null || true; GAME_PID=0
rowlocked
OUT="$(ROWSTEAM=1 rowagent)"; wait "$ROWLOCK_PID" 2>/dev/null || true; GAME_PID="$(cat "$T/rowgame.pid" 2>/dev/null || echo 0)"
check '! has "$OUT" "FAILED" && ! has "$OUT" "installed by NotProton" && [ "$(rowruns)" = 13 ] && [ "$(rowsettings)" = "||True|raccoon" ]' "one started while its install waited for the lock gets no installer, and is not kept"
rowgameoff
check 'has "$(ROWSTEAM=1 rowagent)" "ok Fake Row: The fix is installed by NotProton'"'"'s Game fix row; MacGameFix keeps it after updates." && [ "$(rowruns)" = 14 ] && [ "$(rowfiles)" = 1 ] && [ "$(rowsettings)" = "Fake Row||True|raccoon" ]' "once it is closed its files go in with Steam open, and it is kept"
rowhost() { tail -1 "$FR4/hostclosed" 2>/dev/null; }
check '[ "$(rowhost)" = 0 ]' "an install of the files only is not one told Steam is closed"
# A kept game whose fix is in place but not whole, where the row cannot load it (a tool the Game fix
# row is not offered on): the pass with Steam closed would not put it in by the row, so while Steam
# is open it is promised nothing, as adoptFound promises nothing to such a game (the review of
# 2026-12-14; until then it was told its fix goes in by itself).
rowsteam 115 4; touch "$FR4/HALF"; echo "the game runs a FEX tool" > "$FR4/NOROW"
OUT="$(ROWSTEAM=1 rowagent)"
check '! has "$OUT" "goes in by itself" && ! has "$OUT" "FAILED" && [ "$(rowruns)" = 14 ]' "a kept game whose fix the row cannot load is not promised to go in by itself while Steam is open"
rm -f "$FR4/HALF" "$FR4/NOROW"
# Steam opened between the agent's look, which found it closed, and the install it started: the
# install is told Steam was found closed (MGVF_HOST_MUST_BE_CLOSED), refuses with 75 with nothing
# written, and the game waits, no failure, in both loops (the review of 2026-12-14). Until then it
# put the files in with the rows off, which a first install read as installed.
rm -f "$FR4/row.marker"; rowsteam 116 4; touch "$FR4/OPENED"
OUT="$(rowagent)"
check '! has "$OUT" "FAILED" && has "$OUT" "ok Fake Row: Its fix goes in by itself once Steam is closed." && [ "$(rowruns)" = 15 ] && [ "$(rowhost)" = 1 ] && [ ! -e "$FR4/row.marker" ] && [ "$(rowwaitkey)" = 1 ]' "a kept game whose install, started with Steam found closed, finds Steam open waits, no failure, and that is said"
rm -f "$FR4/OPENED"
check 'has "$(rowagent)" "ok Fake Row: Steam changed the game; the fix is back in place." && [ "$(rowruns)" = 16 ] && [ "$(rowhost)" = 1 ] && [ "$(rowfiles)" = 0 ] && [ "$(rowwaitkey)" = 0 ]' "and goes in at the next pass with Steam closed, its wait forgotten"
rowdrop; rm -f "$FR4/row.marker"; rowsteam 117 4; touch "$FR4/OPENED"
OUT="$(rowagent)"
check '! has "$OUT" "FAILED" && has "$OUT" "ok Fake Row: Its fix goes in by itself once Steam is closed." && [ "$(rowruns)" = 17 ] && [ "$(rowhost)" = 1 ] && [ ! -e "$FR4/row.marker" ] && [ "$(rowsettings)" = "||True|raccoon" ]' "a game Steam installed whose install, started with Steam found closed, finds Steam open waits, no failure, and is not kept"
rm -f "$FR4/OPENED"
check 'has "$(rowagent)" "ok Fake Row: The fix is installed by NotProton'"'"'s Game fix row; MacGameFix keeps it after updates." && [ "$(rowruns)" = 18 ] && [ "$(rowhost)" = 1 ] && [ "$(rowsettings)" = "Fake Row||True|raccoon" ]' "and is installed and kept at the next pass with Steam closed"
rm -f "$FR4/SWITCHES"
rm -f "$AHEAD"
rm -rf "$FR4" "$SUPPORT/Steam/steamapps/appmanifest_4646.acf"
# A fix that needs the game's prefix, as Forza Horizon 6's does: nothing before the game's first
# start makes its prefix; then the fix goes into that prefix by the row, and is put back there.
FRP="$SUPPORT/Steam/steamapps/common/Fake Row Prefix"; FRPX="$SUPPORT/Steam/steamapps/compatdata/4848/pfx"
mkdir -p "$FRP"; touch "$FRP/FakeRowPrefix.exe"
rowpsteam() { # buildid
  printf '"AppState"\n{\n\t"appid"\t\t"4848"\n\t"name"\t\t"Fake Row Prefix"\n\t"StateFlags"\t\t"4"\n\t"installdir"\t\t"Fake Row Prefix"\n\t"buildid"\t\t"%s"\n}\n' "$1" > "$SUPPORT/Steam/steamapps/appmanifest_4848.acf"
}
rowpruns() { [ -f "$FRP/runs" ] && /usr/bin/grep -c . "$FRP/runs" || echo 0; }
rowpkept() { /usr/bin/python3 -c 'import json,sys; print(" ".join(k["name"] + ":" + ",".join(k.get("prefixes", [])) for k in json.load(open(sys.argv[1])).get("kept", [])))' "$SUPPORT/MacGameFix/automatic.json"; }
rowpsteam 1
printf '{"kept":[],"updates":false,"modulesUpdates":false,"gameFixes":true}' > "$SUPPORT/MacGameFix/automatic.json"
check '! has "$(rowagent)" "Fake Row Prefix" && [ "$(rowpruns)" = 0 ] && [ -z "$(rowpkept)" ]' "a game whose fix needs its prefix waits for its first start to make one"
mkdir -p "$FRPX"; touch "$FRPX/user.reg"
OUT="$(rowagent)"
check 'has "$OUT" "ok Fake Row Prefix: The fix is installed by NotProton'"'"'s Game fix row; MacGameFix keeps it after updates." && [ "$(rowpruns)" = 1 ] && has "$(cat "$FRP/runs")" "plugin " && has "$(cat "$FRP/runs")" "/compatdata/4848/pfx" && [ "$(cat "$FRPX/row.marker")" = plugin ]' "then its fix goes into the game's Steam Play prefix by the row"
check 'has "$(rowpkept)" "Fake Row Prefix:" && has "$(rowpkept)" "/compatdata/4848/pfx"' "and the game is kept with that prefix"
rm -f "$FRPX/row.marker"; rowpsteam 2
OUT="$(rowagent)"
check 'has "$OUT" "ok Fake Row Prefix: Steam changed the game; the fix is back in place." && [ "$(rowpruns)" = 2 ] && has "$(tail -1 "$FRP/runs")" "plugin " && [ "$(cat "$FRPX/row.marker")" = plugin ]' "after a Steam update the agent puts it back into the prefix by the row"
rm -rf "$FRP" "$SUPPORT/Steam/steamapps/compatdata/4848" "$SUPPORT/Steam/steamapps/appmanifest_4848.acf"

echo "== where a game is played: NotProton, or CrossOver as an option"
# The bottle above lists macOS Steam's own library, shared, and one only it lists ($T/cxlib). A game
# macOS's Steam can see is NotProton's; one whose fix goes beside the game can be moved to CrossOver
# (automatic.json's crossOverGames); one only a bottle's Steam sees is CrossOver's, and there a fix
# that needs more than files beside the game works only with NotProton (the user, 2026-12-08).
mkdir -p "$FR4"; touch "$FR4/FakeRow.exe"; rm -f "$FR4/runs" "$FR4/row.marker"; rowsteam 10 4
CXP="$T/cxlib/steamapps/common/Fake Row Prefix"; mkdir -p "$CXP"; touch "$CXP/FakeRowPrefix.exe"
printf '"AppState"\n{\n\t"appid"\t\t"4848"\n\t"name"\t\t"Fake Row Prefix"\n\t"StateFlags"\t\t"4"\n\t"installdir"\t\t"Fake Row Prefix"\n\t"buildid"\t\t"1"\n}\n' > "$T/cxlib/steamapps/appmanifest_4848.acf"
printf '{"kept":[],"updates":false,"modulesUpdates":false,"gameFixes":false}' > "$SUPPORT/MacGameFix/automatic.json"
OUT="$(games)"
check 'L="$(printf "%s\n" "$OUT" | grep -F "Fake Row |")"; has "$L" "| library shared with CrossOver, can move there" && ! has "$L" "played in CrossOver"' "a game in a library both Steams list is NotProton's, and can move to CrossOver"
check 'has "$(printf "%s\n" "$OUT" | grep -F "Fake Row Prefix |")" "played in CrossOver, works only with NotProton"' "a game only a bottle's Steam sees is CrossOver's, and its fix in a prefix works only with NotProton"
CXKEY="$(fkey "$FR4" "Fake Row")"
cxsettings() { # kept games (JSON), the games moved to CrossOver, more settings (",..." JSON)
  printf '{"kept":%s,"updates":false,"modulesUpdates":false,"gameFixes":true,"crossOverGames":%s%s}' "$1" "$2" "${3:-}" > "$SUPPORT/MacGameFix/automatic.json"
}
cxnew() { # the agent takes the catalog as new again, and the game named as a fix it did not have ("" for none)
  /usr/bin/python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["gamesCatalog"] = 4000000007; d["fixesKnown"] = [n for n in d.get("fixesKnown") or [] if n != sys.argv[2]]; json.dump(d, open(sys.argv[1], "w"))' "$SUPPORT/MacGameFix/agent-state.json" "$1"
}
cxsettings '[]' "[\"$CXKEY\"]"
check 'has "$(games | grep -F "Fake Row |")" "| played in CrossOver"' "moved by the person, it is played in CrossOver"
# Moved to CrossOver with Game fixes installed: the agent does not take it up, and a catalog that
# brings its fix sends the person to the CrossOver tab.
rownew
OUT="$(rowagent)"
check 'has "$OUT" "now has a fix for: Fake Row, on this Mac. Install it from MacGameFix'"'"'s CrossOver tab." && [ "$(rowruns)" = 0 ] && [ ! -e "$FR4/row.marker" ]' "a game moved to CrossOver is not installed by the agent, and its notice points to the CrossOver tab"
# Kept in CrossOver, with its fix still in NotProton's plugins from when it was NotProton's: the
# agent moves it beside the game, the one way a bottle loads.
echo plugin > "$FR4/row.marker"; rowsteam 11 4
cxsettings "[{\"name\":\"Fake Row\",\"folder\":\"$FR4\"}]" "[\"$CXKEY\"]"
OUT="$(rowagent)"
check 'has "$OUT" "ok Fake Row: The fix moved from NotProton'"'"'s plugins to beside the game, for CrossOver." && [ "$(cat "$FR4/row.marker")" = folder ] && [ "$(tail -1 "$FR4/runs")" = folder ]' "a kept CrossOver game's fix in NotProton's plugins is moved beside the game"
# Not kept, with a newer build of its fix in the catalog: the notice points to the CrossOver tab, and
# says how to show it unless the person turned it on (Settings › CrossOver).
touch "$FR4/OLD"; cxsettings '[]' "[\"$CXKEY\"]"; cxnew ""
check 'has "$(rowagent)" "ok : A newer fix is ready for: Fake Row. Install it from MacGameFix'"'"'s CrossOver tab; a game marked Keep gets it by itself. If MacGameFix has no CrossOver tab, turn on Show CrossOver Tab in its Settings."' "a CrossOver game's newer fix is said with the CrossOver tab, and how to show that tab"
cxsettings '[]' "[\"$CXKEY\"]" ',"crossOver":true'; cxnew ""
check 'OUT="$(rowagent)"; has "$OUT" "A newer fix is ready for: Fake Row. Install it from MacGameFix'"'"'s CrossOver tab" && ! has "$OUT" "Show CrossOver Tab"' "with the tab turned on, the notice does not say how to show it"
rm -f "$FR4/OLD"
# Back to NotProton, still kept: the fix beside the game moves into the plugins (decision 4: under
# NotProton nothing beside the game, where it would load beside the plugin).
rowsteam 12 4
cxsettings "[{\"name\":\"Fake Row\",\"folder\":\"$FR4\"}]" '[]'
OUT="$(rowagent)"
check 'has "$OUT" "ok Fake Row: The fix moved from beside the game into NotProton'"'"'s plugins." && [ "$(cat "$FR4/row.marker")" = plugin ] && [ "$(tail -1 "$FR4/runs")" = plugin ]' "back with NotProton, a kept game's fix beside the game is moved into the plugins"
# Not kept, with its fix beside the game, as an earlier MacGameFix left the games of a shared library,
# where NotProton's plugins cannot load it: not taken up, since kept it would stay beside the game
# (decision 4), and the fix is left where it is; the reason is said.
echo folder > "$FR4/row.marker"; echo "the game runs a FEX tool" > "$FR4/NOROW"; rowsteam 13 4
cxsettings '[]' '[]'
OUT="$(rowagent)"
check 'has "$OUT" "ok Fake Row: NotProton'"'"'s plugins cannot load this fix here: the game runs a FEX tool. The fix beside the game stays there, and MacGameFix does not keep it." && [ "$(cat "$FR4/row.marker")" = folder ] && [ "$(rowsettings)" = "||True|raccoon" ]' "a shared game's fix found beside the game, where the plugins cannot load it, is not taken up, and that is said"
# Where they can: with Game fixes installed the agent installs it by the row, which takes it from
# beside the game.
rm -f "$FR4/NOROW"; rowsteam 14 4
OUT="$(rowagent)"
check 'has "$OUT" "ok Fake Row: The fix is installed by NotProton'"'"'s Game fix row; MacGameFix keeps it after updates." && [ "$(cat "$FR4/row.marker")" = plugin ] && [ "$(rowsettings)" = "Fake Row||True|raccoon" ]' "a shared game's fix found beside the game is taken up by Game fixes and moved into the plugins"
# Kept in CrossOver from an earlier MacGameFix, with a fix that needs its prefix, here the bottle: never
# run (a run would write "runs" beside the game), said once.
cxsettings "[{\"name\":\"Fake Row Prefix\",\"folder\":\"$CXP\",\"prefixes\":[\"$SB\"]}]" '[]'
OUT="$(rowagent)"
check 'has "$OUT" "ok Fake Row Prefix: Its fix works only with NotProton, and the game is played in CrossOver: nothing was installed." && [ ! -e "$CXP/runs" ] && [ ! -e "$SB/row.marker" ]' "a kept CrossOver game whose fix is NotProton's alone is not run, and that is said"
check '! has "$(rowagent)" "Fake Row Prefix" && [ ! -e "$CXP/runs" ]' "and said once a build"
# Not kept, in a bottle that can take a prefix fix (its Steam lists the library, and it has the DLL a
# bottle's fixes ride on): a catalog with a fix for it names nothing, since nothing can be installed.
mkdir -p "$SB/drive_c/windows/system32"; touch "$SB/drive_c/windows/system32/dinput8.dll"
cxsettings '[]' '[]'; cxnew "Fake Row Prefix"
check 'OUT="$(rowagent)"; ! has "$OUT" "Fake Row Prefix" && [ ! -e "$CXP/runs" ]' "a catalog's fix for a CrossOver game that works only with NotProton is not announced"
# A folder outside every Steam library (one added by hand): inside a bottle, CrossOver's, and its kept
# fix moves beside the game...
FRB="$SB/drive_c/Games/Fake Row"; mkdir -p "$FRB"; touch "$FRB/FakeRow.exe"; echo plugin > "$FRB/row.marker"
printf '{"kept":[{"name":"Fake Row","folder":"%s"}],"updates":false,"modulesUpdates":false,"gameFixes":false}' "$FRB" > "$SUPPORT/MacGameFix/automatic.json"
OUT="$(rowagent)"
check 'has "$OUT" "ok Fake Row: The fix moved from NotProton'"'"'s plugins to beside the game, for CrossOver." && [ "$(cat "$FRB/row.marker")" = folder ] && [ "$(tail -1 "$FRB/runs")" = folder ]' "a kept game in a folder inside a bottle, outside every library, is CrossOver's: its fix goes beside the game"
# ...but one whose Steam app id the Steam of macOS has is NotProton's, inside a bottle too.
FRC="$SB/drive_c/Lib/steamapps/common/Fake Row"; mkdir -p "$FRC"; touch "$FRC/FakeRow.exe"; echo folder > "$FRC/row.marker"
cp "$SUPPORT/Steam/steamapps/appmanifest_4646.acf" "$SB/drive_c/Lib/steamapps/"
printf '{"kept":[{"name":"Fake Row","folder":"%s"}],"updates":false,"modulesUpdates":false,"gameFixes":false}' "$FRC" > "$SUPPORT/MacGameFix/automatic.json"
OUT="$(rowagent)"
check 'has "$OUT" "ok Fake Row: The fix moved from beside the game into NotProton'"'"'s plugins." && [ "$(cat "$FRC/row.marker")" = plugin ] && [ "$(tail -1 "$FRC/runs")" = plugin ]' "a kept game outside every library whose app id the Steam of macOS has is NotProton's, even inside a bottle"
# In the shared library, a game whose fix does not go beside the game cannot be moved: a choice
# for it is not kept, and it stays NotProton's.
rm -rf "$T/cxlib"
SRP="$SUPPORT/Steam/steamapps/common/Fake Row Prefix"; mkdir -p "$SRP"; touch "$SRP/FakeRowPrefix.exe"
cxsettings '[]' "[\"$(fkey "$SRP" "Fake Row Prefix")\"]"
check 'L="$(games | grep -F "Fake Row Prefix |")"; has "$L" "| library shared with CrossOver" && ! has "$L" "can move there" && ! has "$L" "played in CrossOver"' "a shared game whose fix needs its prefix stays NotProton's, whatever is chosen"
rm -rf "$FR4" "$SRP" "$SB" "$SUPPORT/Steam/steamapps/appmanifest_4646.acf"
printf '{"kept":[],"updates":false}' > "$SUPPORT/MacGameFix/automatic.json"

echo "== what each row of Games says"
# Games for someone without technical knowledge (the user, 2026-12-09): a NotProton game whose fix
# goes in by itself says what happens next, aware of the Game fixes entry, the agent and Keep; one
# installed from the window only has its own button, Install Again… once it is in, a hand in Keep
# and Remove Fix…; a game that plays without its fix is under All fixes alone. --games-rows prints
# what the window shows (GameRowWords). A catalog with a fix the installer says is not needed, and
# what removing the fix installed from the window only leaves behind (MGVF-BY-HAND-REMOVE).
mkdir -p "$T/res5"; cp "$T/res4"/* "$T/res5/"
cat > "$T/res5/install-fakenn.sh" <<'NN'
#!/bin/bash
case "${2:-}" in --status) echo "Why: NotProton's Video codecs plugin plays its videos"; echo notneeded; exit 0 ;; esac
exit 0
NN
/usr/bin/python3 - "$T/res5" <<'PY'
import hashlib, json, pathlib, sys
res = pathlib.Path(sys.argv[1])
table = json.load(open(res / "games.json"))
row = dict(table["games"][0]); row.update(name="Fake Needless", exe="FakeNeedless.exe", script="install-fakenn.sh")
table["games"].append(row)
table["byHand"][0]["byHandRemove"] = "The test's own folder stays."
json.dump(table, open(res / "games.json", "w"))
d = json.load(open(res / "catalog.json")); d["version"] = 4000000009; d.pop("notes", None)
d["files"]["install-fakenn.sh"] = ""
d["files"] = {n: hashlib.sha256((res / n).read_bytes()).hexdigest() for n in d["files"]}
json.dump(d, open(res / "catalog.json", "w"))
PY
"$BIN" --make-catalog "$T/release5" --key "$T/test.key" --from "$T/res5" >/dev/null
check 'has "$(update "$T/release5" --pubkey "$PUB")" "catalog 4000000009"' "a catalog with a fix that is not needed, and with what removing a fix installed by hand leaves, is taken"
LIB="$SUPPORT/Steam/steamapps/common"
GR="$LIB/Fake Row"; GH="$LIB/Fake Hand"; GN="$LIB/Fake Needless"; GP="$LIB/Fake Row Prefix"
mkdir -p "$GR" "$GH" "$GN" "$GP"; touch "$GR/FakeRow.exe" "$GH/FakeHand.exe" "$GN/FakeNeedless.exe" "$GP/FakeRowPrefix.exe"
rowsteam 20 4
AGENTPLIST="$MACGAMEFIX_HOME/Library/LaunchAgents/io.github.macgamefix.agent.plist"
rm -f "$AGENTPLIST"
grows() { "$BIN" --games-rows 2>&1; }
grow() { grows | grep -F "$1 |" | head -1; }
rowset() { # kept games (JSON), declined keys (JSON), gameFixes
  printf '{"kept":%s,"keepDeclined":%s,"updates":false,"modulesUpdates":false,"gameFixes":%s}' "$1" "$2" "$3" > "$SUPPORT/MacGameFix/automatic.json"
}
GRKEY="$(fkey "$GR" "Fake Row")"
rowset '[]' '[]' false
echo plugin > "$GR/row.marker"; touch "$GR/HALF"
check 'has "$(grow "Fake Row")" "Fake Row | Half installed | Or install Game fixes, in Improvements, to have it put right by itself. [Open Improvements] | button Install Again |"' "without the Game fixes entry, a half fix has its own Install Again, and the entry is the other way, in grey"
rm -f "$GR/HALF" "$GR/row.marker"
OUT="$(grows)"
check 'has "$OUT" "bar | orange: Install Game fixes, in Improvements, and most fixes go in by themselves. [Open Improvements]"' "without the Game fixes entry, the bar sends the person to Improvements"
# The CrossOver tab is off until the person turns it on, for everyone (the user, 2026-12-09): the
# controllers kept in a CrossOver app no longer show it by themselves.
check 'has "$OUT" "crossover tab | hidden"' "the CrossOver tab is hidden by default"
printf '{"kept":[],"updates":false,"modulesUpdates":false,"modulesKept":["/Applications/CrossOver Preview.app/Contents/SharedSupport/CrossOver"]}' > "$SUPPORT/MacGameFix/automatic.json"
check 'has "$(grows)" "crossover tab | hidden"' "and stays hidden where MacGameFix keeps the controllers in a CrossOver app"
printf '{"kept":[],"updates":false,"modulesUpdates":false,"crossOver":true}' > "$SUPPORT/MacGameFix/automatic.json"
check 'has "$(grows)" "crossover tab | shown"' "it shows once the person turned it on"
rowset '[]' '[]' false
# The bar says what is missing, once, with its button; each row says only what it waits for
# (2.1.1: until then every row said it again, in orange).
check '[ "$(grow "Fake Row")" = "Fake Row | Not installed | Goes in once Game fixes is installed. | no button | Keep off | in All, Not fixed, All fixes" ]' "and a game whose fix goes in by itself waits for Game fixes, in grey, with no button of its own"
check '[ "$(grow "Fake Hand")" = "Fake Hand | Not installed | no line | button Install… | hand: You install this one yourself: It works for minutes. | in All, Not fixed, All fixes" ]' "a fix installed from the window only has its own Install… and a hand in Keep, with its reason"
check '[ "$(grow "Fake Needless")" = "Fake Needless | Not needed here | Plays without a fix here. | no button | Keep off | in All fixes" ]' "a game that plays without its fix is listed under All fixes alone, greyed, and says so"
check 'has "$(grow "Fake Row Prefix")" "Fake Row Prefix | Not installed | orange: Start the game once from Steam for macOS with NotProton, then Scan again. | no line | no button"' "a game waiting for its first start says so in orange, with nothing more"
# Each row's ⋯ menu, which its right click shares (GameRowMenu, 2.1.1): the reports are there with no
# selecting first, greyed where 2.1.0's buttons under the table were (FixReport.target on the row).
gmenu() { grows | grep -F "row menu | $1 |" | head -1; }
check '[ "$(gmenu "Fake Row")" = "row menu | Fake Row | It Works… (greyed) | Works Without the Fix…" ]' "a fix that is not installed has Works Without the Fix… in its row's ⋯ menu, and It Works… greyed"
check '[ "$(gmenu "Fake Row Prefix")" = "row menu | Fake Row Prefix | It Works… (greyed) | Works Without the Fix… (greyed)" ]' "a row that cannot be selected, as one waiting for its first start, cannot report, as under the table in 2.1.0"
# The line under the symptom that names a game's rows (GameRowWords.rowsLine, 2.1.1): that none is on
# is said only for a fix that goes in with rows; for any other it is what is expected.
check 'has "$(grows)" "rows line | Fake Row | No row of MacGameFix'"'"'s is on for it in NotProton" && ! has "$(grows)" "in NotProton."' "a game whose fix goes in with rows and has none on says so, in a whole sentence with no period, as the On: form"
printf '"AppState"\n{\n\t"appid"\t\t"4647"\n\t"name"\t\t"Fake Needless"\n\t"StateFlags"\t\t"4"\n\t"installdir"\t\t"Fake Needless"\n\t"buildid"\t\t"1"\n}\n' > "$SUPPORT/Steam/steamapps/appmanifest_4647.acf"
check 'has "$(grows)" "rows line | Fake Needless | no line"' "a game whose fix uses no row has no such line"
# A row that is on is named for every game, one whose fix uses no row too (GameRowWords.rowsLine).
RLV="$SUPPORT/Steam/userdata/1/config/localconfig.vdf"; mkdir -p "$(dirname "$RLV")"
printf '"UserLocalConfigStore"\n{\n\t"Software"\n\t{\n\t\t"Valve"\n\t\t{\n\t\t\t"Steam"\n\t\t\t{\n\t\t\t\t"apps"\n\t\t\t\t{\n\t\t\t\t\t"4647"\n\t\t\t\t\t{\n\t\t\t\t\t\t"LaunchOptions"\t\t"NOTPROTON_ENV_D3DM_MAX_FPS=60 %%command%%"\n\t\t\t\t\t}\n\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n}\n' > "$RLV"
# The catalog of these tests carries no launch-options writer: the app's own reads them.
check 'has "$(MACGAMEFIX_LAUNCH_OPTIONS="$HERE/MacGameFix.app/Contents/Resources/steam-launch-options.pl" "$BIN" --games-rows 2>&1)" "rows line | Fake Needless | On: Frame cap 60"' "a game whose fix uses no row still names a row of MacGameFix's that is on for it"
rm -rf "$SUPPORT/Steam/userdata"
rm -f "$SUPPORT/Steam/steamapps/appmanifest_4647.acf"
rowset '[]' '[]' true
OUT="$(grows)"
check 'has "$OUT" "bar | orange: Turn on Run from the menu bar, in Settings, and most fixes go in by themselves. [Open Settings]" && has "$(grow "Fake Row")" "| Goes in once Run from the menu bar is on. | no button | Keep off |"' "with the entry and the agent off, the bar sends the person to Settings, and the row says what it waits for, in grey"
# Keep is decided before the agent: turning the agent on does nothing for a game whose Keep is off.
rowset '[]' "[\"$GRKEY\"]" true
check 'has "$(grow "Fake Row")" "| Turn Keep on to have it installed. |"' "with the agent off and its Keep turned off, the row says to turn Keep on, not the agent"
rowset '[]' '[]' true
echo plugin > "$GR/row.marker"; touch "$GR/OLD"
check 'has "$(grow "Fake Row")" "Fake Row | Newer fix ready | Or turn on Run from the menu bar, in Settings, to have it put right by itself. [Open Settings] | button Update |"' "with the agent off, an older build has its own Update, and the agent is the other way, in grey"
rm -f "$GR/OLD" "$GR/row.marker"
mkdir -p "$(dirname "$AGENTPLIST")"; touch "$AGENTPLIST"
OUT="$(grows)"
check 'has "$OUT" "bar | Most fixes go in by themselves. The few that need you have their own button." && has "$(grow "Fake Row")" "| Goes in by itself with the game closed, at times after Steam quits. |"' "with the entry and the agent on, a game not kept yet goes in by itself with the game closed"
# Keep is a switch that reads on for every game the agent takes up (2.1.1, GameRowWords.keepOn):
# --games-rows prints "Keep on (agent)" for one not kept yet, as the window draws it on.
check 'has "$(grow "Fake Row")" "| no button | Keep on (agent) |"' "with the entry and the agent on, a game the agent takes up reads Keep on before it is kept"
check 'has "$(grow "Fake Needless")" "| Keep off |"' "a game whose fix NotProton's plugins do not load reads Keep off: the agent does not take it up"
check 'has "$(grow "Fake Row Prefix")" "| Keep off |"' "a game waiting for its first start reads Keep off: the agent does not take it up yet"
# A fix the agent does not take up by itself (no plugin way, as Cyberpunk 2077's app): only Keep
# installs it, and it reads off until the person turns it on.
FGMARK="$(cat "$GAME/fixed.marker" 2>/dev/null || true)"; rm -f "$GAME/fixed.marker"
check 'L="$(grow "Fake Game")"; has "$L" "| Only Keep installs this one: turn it on. |" && has "$L" "| Keep off |"' "with the entry and the agent on, a fix only Keep installs says so, and reads Keep off"
rowset '[]' "[\"$(fkey "$GAME" "Fake Game")\"]" true
check 'L="$(grow "Fake Game")"; has "$L" "| Turn Keep on to have it installed. |" && has "$L" "| Keep off |"' "turned off by the person, it says to turn Keep on"
rowset '[]' '[]' true
if [ -n "$FGMARK" ]; then echo "$FGMARK" > "$GAME/fixed.marker"; fi
rowset '[]' "[\"$GRKEY\"]" true
check 'has "$(grow "Fake Row")" "| no button | Keep off |"' "a game whose Keep the person turned off reads off, with the entry and the agent on"
rowset '[]' '[]' false
check 'has "$(grow "Fake Row")" "| no button | Keep off |"' "with the Game fixes entry missing, a game not kept reads Keep off, the agent on or not"
rowset "[{\"name\":\"Fake Row\",\"folder\":\"$GR\"}]" '[]' true
check 'has "$(grow "Fake Row")" "| Goes in by itself with the game closed, at times after Steam quits. | no button | Keep on |" && ! has "$(grow "Fake Row")" "Keep on (agent)"' "kept, it reads Keep on as before, with the same sentence as a game the agent takes up"
# Goes into names what really moves a fix found beside the game into the plugins (2.1.1,
# GameRowWords.whatMoves): the agent, only with Run from the menu bar on; Keep for a game turned off;
# Game fixes while the entry is out.
echo folder > "$GR/row.marker"
check 'has "$(grows)" "moves | Fake Row | MacGameFix moves it by itself"' "a kept game's fix beside the game is moved by MacGameFix by itself"
rowset '[]' "[\"$GRKEY\"]" true
check 'has "$(grows)" "moves | Fake Row | turning Keep on moves it" && ! has "$(grows)" "moves | Fake Row | turning Keep on moves it once"' "one whose Keep is off is moved by turning Keep on"
rowset '[]' '[]' false
check 'has "$(grows)" "moves | Fake Row | installing Game fixes, in Improvements, moves it"' "one not kept with the entry out is moved by installing Game fixes"
rowset '[]' '[]' true
check 'has "$(grows)" "moves | Fake Row | MacGameFix moves it by itself"' "one not kept with the entry installed is moved by MacGameFix by itself: the agent takes it up"
rm -f "$AGENTPLIST"
check 'has "$(grows)" "moves | Fake Row | MacGameFix moves it once Run from the menu bar is on"' "and with the agent off, once Run from the menu bar is on"
rowset "[{\"name\":\"Fake Row\",\"folder\":\"$GR\"}]" '[]' true
check 'has "$(grows)" "moves | Fake Row | MacGameFix moves it once Run from the menu bar is on"' "with the agent off, a kept game's fix is moved once Run from the menu bar is on"
rowset '[]' "[\"$GRKEY\"]" true
check 'has "$(grows)" "moves | Fake Row | turning Keep on moves it once Run from the menu bar is on"' "and turning Keep on moves it only once Run from the menu bar is on"
touch "$AGENTPLIST"; rm -f "$GR/row.marker"
# The Testing capsule says how the row's fix goes in, as any fix of its kind (GameRowWords.testingHelp,
# the review of PR 3): Fake Trial has no plugin way, so the agent does not take it up and only Keep
# installs it; a fix the agent takes up goes in by itself.
printf '{"kept":[],"keepDeclined":[],"updates":false,"modulesUpdates":false,"gameFixes":true,"testingFixes":true}' > "$SUPPORT/MacGameFix/automatic.json"
check 'has "$(grows)" "testing | Fake Trial | Being tested: nobody has validated this fix yet. Only its Keep installs it: turn it on. Say how it went with It Works… or Report." && ! has "$(grows)" "testing | Fake Row"' "a fix being tested that the agent does not take up says only its Keep installs it, not that it goes in by itself"
rowset '[]' '[]' true
check '! has "$(grows)" "testing |"' "with Show fixes being tested off, no fix being tested is listed"
check '! has "$(grows)" "moves | Fake Row"' "a fix not in place has nothing to move"
# Installing Game fixes leaves a game whose Keep is off out (2.1.1, the user's decision 1): with the
# entry out, neither a kept game nor one turned off is sent to install it.
rowset "[{\"name\":\"Fake Row\",\"folder\":\"$GR\"}]" '[]' false
check 'has "$(grow "Fake Row")" "| Goes in by itself with the game closed, at times after Steam quits. |" && ! has "$(grow "Fake Row")" "Game fixes"' "with the entry out, a kept game is not sent to install Game fixes: the agent keeps it"
rowset '[]' "[\"$GRKEY\"]" false
check 'has "$(grow "Fake Row")" "| Turn Keep on to have it installed. |" && ! has "$(grow "Fake Row")" "Game fixes"' "with the entry out, a game whose Keep is off is told to turn Keep on, not to install Game fixes"
# Where NotProton's row cannot load the fix, the agent does not take the game up (Agent.adoptFound):
# an older build says why, and a fix beside the game is not followed after an update.
rowset '[]' '[]' true
echo "the game runs a FEX tool" > "$GR/NOROW"; echo plugin > "$GR/row.marker"; touch "$GR/OLD"
check 'has "$(grow "Fake Row")" "Fake Row | Newer fix ready | orange: NotProton'"'"'s plugins cannot load this fix here: the game runs a FEX tool. | no button |"' "where the row cannot load it, an older build says why instead of a promise the agent does not keep, with no Update its installer would refuse"
rm -f "$GR/OLD"; echo folder > "$GR/row.marker"
check 'has "$(grow "Fake Row")" "Fake Row | Installed | After a game update it is not put back. |" && has "$(grow "Fake Row")" "| menu Install Again |"' "and a fix beside the game there is not followed after an update, and goes in again beside it from the menu"
echo plugin > "$GR/row.marker"
check '! has "$(grow "Fake Row")" "menu Install Again"' "one in NotProton's plugins where they cannot load it has no Install Again in the menu"
rm -f "$GR/NOROW" "$GR/row.marker"
rowset '[]' "[\"$GRKEY\"]" true
check 'has "$(grow "Fake Row")" "| Turn Keep on to have it installed. |"' "with its Keep turned off, the row says to turn it on, in grey: the person chose it"
# Remove Fix… takes a fix that goes in by itself out and turns its Keep off; Install Now puts it
# back now (the user, 2026-12-13: Games had no way to take PBZ's fix out).
check 'has "$(grow "Fake Row")" "| menu Install Now |" && ! has "$(grow "Fake Row")" "menu Remove Fix"' "out, with its Keep turned off: Install Now in the menu, and nothing to remove"
check '[ "$(gmenu "Fake Row")" = "row menu | Fake Row | Install Now | It Works… (greyed) | Works Without the Fix…" ]' "and its ⋯ menu, which its right click shares, has Install Now first, from the same list"
echo plugin > "$GR/row.marker"
check 'has "$(grow "Fake Row")" "Fake Row | Installed | After a game update it is not put back. |"' "installed with its Keep turned off, the row says an update is not followed"
check 'has "$(grow "Fake Row")" "| menu Remove Fix… |" && ! has "$(grow "Fake Row")" "menu Install Now"' "in place, with its Keep turned off: Remove Fix… in the menu, and no Install Now"
# A fix that goes in by itself and is in place but not right has its own button, whatever its Keep
# (the user, 2026-12-09: Red Dead Redemption 2 read "Half installed" with nothing to click).
touch "$GR/HALF"
check 'has "$(grow "Fake Row")" "| Or turn Keep on to have it put right by itself. | button Install Again | Keep off |"' "half installed with its Keep turned off: Install Again, and Keep as the other way, not in orange"
rm -f "$GR/HALF"; touch "$GR/OLD"
check 'has "$(grow "Fake Row")" "Fake Row | Newer fix ready | Or turn Keep on to have it put right by itself. | button Update | Keep off |" && ! has "$(grow "Fake Row")" "menu Install Again"' "an older build with its Keep turned off: Update, and no Install Again in the menu"
rm -f "$GR/OLD"
rowset "[{\"name\":\"Fake Row\",\"folder\":\"$GR\"}]" '[]' true
check 'has "$(grow "Fake Row")" "Fake Row | Installed | no line | no button | Keep on | menu Install Again | menu Remove Fix… | in All, Fixed, All fixes"' "installed and kept, nothing more is said, and the context menu puts it in again or takes it out"
check '[ "$(gmenu "Fake Row")" = "row menu | Fake Row | Install Again | Remove Fix… | It Works… | Works Without the Fix… (greyed)" ]' "its ⋯ menu has the same items, then It Works…, and Works Without the Fix… greyed while the fix is in"
touch "$GR/OLD"
check 'has "$(grow "Fake Row")" "Fake Row | Newer fix ready | The newer fix goes in by itself with the game closed, at times after Steam quits. |"' "an older build of a fix that goes in by itself reads Newer fix ready, not install to update"
rm -f "$GR/OLD" "$GR/row.marker"
/bin/bash "$SUPPORT/MacGameFix/catalog/current/install-fake.sh" "$GH" >/dev/null 2>&1
check '[ "$(grow "Fake Hand")" = "Fake Hand | Installed | no line | button Install Again… | hand: You install this one yourself: It works for minutes. | Remove Fix…: The test'"'"'s own folder stays. | in All, Fixed, All fixes" ]' "installed by hand, it can be installed again and removed, and the removal says what stays"
check '[ "$(gmenu "Fake Hand")" = "row menu | Fake Hand | Remove Fix… | It Works… | Works Without the Fix… (greyed)" ]' "and its ⋯ menu has Remove Fix… and It Works…"
rm -f "$GH/fixed.marker"
# What an install or a removal asks about Steam (GameRowWords.steamAsk): a fix installed from the
# window only is never offered "Install with Steam Open", which its installer refuses.
sask() { "$BIN" --steam-ask "$@" 2>&1; }
check '[ "$(sask hand absent install steam-open no-game -)" = "quitOrCancel | Quit Steam and Install | Cancel" ]' "a first install by hand with Steam open quits Steam or does nothing"
check '[ "$(sask hand installed install steam-open no-game -)" = none ] && [ "$(sask hand broken install steam-open no-game -)" = none ] && [ "$(sask hand half install steam-open no-game "the play script is not in place")" = none ]' "installed again, its launch options in place, it goes in with Steam open"
check '[ "$(sask hand half install steam-open no-game "Steam'"'"'s launch options do not start the play script")" = "quitOrCancel | Quit Steam and Install | Cancel" ] && [ "$(sask hand half install steam-open no-game -)" = "quitOrCancel | Quit Steam and Install | Cancel" ]' "half in place for its launch options, or for no reason known, Steam quits first"
check '[ "$(sask hand installed install steam-closed game-running -)" = "gameRunning | OK | Quit it, then Steam, and install again." ] && [ "$(sask hand absent install steam-open game-running -)" = "gameRunning | OK | Quit it, then Steam, and install again." ]' "with a game running, a fix by hand gets only A game is running"
check '[ "$(sask hand installed remove steam-closed game-running -)" = "gameRunning | OK | Quit it, then Steam, and remove the fix again." ]' "and from Remove Fix… it says to remove it again, not to install"
check '[ "$(sask hand installed remove steam-open no-game -)" = "quitOrCancel | Quit Steam and Remove | Cancel" ]' "removing it with Steam open quits Steam first"
check '[ "$(sask auto absent install steam-open no-game -)" = "three | Quit Steam and Install | Install with Steam Open | Cancel" ] && [ "$(sask auto absent install steam-open game-running -)" = "runningInstall | Install | Cancel" ]' "a fix that goes in by itself keeps its three answers"
# A game with a Steam Play prefix has the prefix's item in its ⋯ menu, before the reports. Only a
# fix that needs a prefix reads it (Fake Row Prefix's), once its appmanifest names the game's appid.
printf '"AppState"\n{\n\t"appid"\t\t"4848"\n\t"name"\t\t"Fake Row Prefix"\n\t"StateFlags"\t\t"4"\n\t"installdir"\t\t"Fake Row Prefix"\n\t"buildid"\t\t"1"\n}\n' > "$SUPPORT/Steam/steamapps/appmanifest_4848.acf"
mkdir -p "$SUPPORT/Steam/steamapps/compatdata/4848/pfx"; touch "$SUPPORT/Steam/steamapps/compatdata/4848/pfx/user.reg"
check 'has "$(gmenu "Fake Row Prefix")" "| Run a Program in This Game'"'"'s Prefix… | It Works…"' "a game with a Steam Play prefix has Run a Program in This Game's Prefix… in its ⋯ menu"
rm -rf "$SUPPORT/Steam/steamapps/compatdata/4848" "$SUPPORT/Steam/steamapps/appmanifest_4848.acf"
rm -rf "$GR" "$GH" "$GN" "$GP" "$AGENTPLIST" "$SUPPORT/Steam/steamapps/appmanifest_4646.acf"
printf '{"kept":[],"updates":false}' > "$SUPPORT/MacGameFix/automatic.json"

echo "== a row's reasons, and what went wrong"
# Reasons instead of bare words (the user, 2026-12-09): the installer's "Why:" under a fix half in
# place, one to do again and an older build, kept for a fix in a prefix too, and said once; a fix
# installed from the window only reads its catalog's word for broken (MGVF-BY-HAND-BROKEN), "Update
# ready" with Update for an older build, and what stops it in orange; a row waiting for a recipe
# says the installer's reason. Fake Hand Word's installer answers the word in its folder's WORD and
# the reason in WHY; Fake Prefix Why's, those in its prefix.
mkdir -p "$T/res6"; cp "$T/res5"/* "$T/res6/"
cat > "$T/res6/install-fakehand.sh" <<'SH'
#!/bin/bash
dir="$1"
# Each run, with what it was asked and MGVF_STATUS_ONLY: the agent only ever asks --status.
echo "${2:-install} ${MGVF_STATUS_ONLY:-}" >> "$dir/RUNS"
case "${2:-}" in
  --status)
    if [ -f "$dir/WHY" ]; then echo "Why: $(cat "$dir/WHY")" >&2; fi
    if [ -f "$dir/WORD" ]; then cat "$dir/WORD"; else echo absent; fi
    exit 0 ;;
  --restore) rm -f "$dir/WORD"; exit 0 ;;
esac
echo installed > "$dir/WORD"
SH
cat > "$T/res6/install-fakepfxwhy.sh" <<'SH'
#!/bin/bash
pfx="${MGVF_BOTTLE:?no prefix given}"
case "${2:-}" in
  --status)
    if [ -f "$pfx/WHY" ]; then echo "Why: $(cat "$pfx/WHY")" >&2; fi
    if [ -f "$pfx/WORD" ]; then cat "$pfx/WORD"; else echo absent; fi
    exit 0 ;;
  --restore) rm -f "$pfx/WORD"; exit 0 ;;
esac
echo installed > "$pfx/WORD"
SH
# Fake Hand Word works with what Ori's shaders work with in the app's own catalog (MGVF-ONLY).
/usr/bin/python3 - "$T/res6" "$HERE/MacGameFix.app/Contents/Resources/games.json" <<'PY2'
import hashlib, json, pathlib, sys
res = pathlib.Path(sys.argv[1])
table = json.load(open(res / "games.json"))
ori = [r for r in json.load(open(sys.argv[2])).get("byHand", []) if r["name"] == "Ori and the Will of the Wisps"]
row = dict(table["byHand"][0]); row.update(name="Fake Hand Word", exe="FakeHandWord.exe", script="install-fakehand.sh",
    byHand="It asks you something.", byHandRemove="Your own copy stays.", byHandBroken="Do it again",
    only=ori[0].get("only", "") if ori else "")
table["byHand"].append(row)
# One whose catalog says what to do when it must be done again, with a page for it
# (MGVF-BY-HAND-BROKEN-LINE, MGVF-BY-HAND-PAGE), as FC 27's does.
row = dict(table["byHand"][0]); row.update(name="Fake Hand Page", exe="FakeHandPage.exe", script="install-fakehand.sh",
    byHand="It asks you for a folder.", byHandBroken="Needs a new one", byHandBrokenLine="The game updated. Choose a new one.",
    byHandPage=["Its Page", "https://example.invalid/page"], byHandButtons=["Choose…", "Install Again…", "Choose New…"])
table["byHand"].append(row)
row = dict(table["games"][0]); row.update(name="Fake Prefix Why", exe="FakePrefixWhy.exe", script="install-fakepfxwhy.sh",
    needsPrefix=True, scope="prefix")
table["games"].append(row)
json.dump(table, open(res / "games.json", "w"))
d = json.load(open(res / "catalog.json")); d["version"] = 4000000010; d.pop("notes", None)
d["files"]["install-fakehand.sh"] = ""; d["files"]["install-fakepfxwhy.sh"] = ""
d["files"] = {n: hashlib.sha256((res / n).read_bytes()).hexdigest() for n in d["files"]}
json.dump(d, open(res / "catalog.json", "w"))
PY2
"$BIN" --make-catalog "$T/release6" --key "$T/test.key" --from "$T/res6" >/dev/null
check 'has "$(update "$T/release6" --pubkey "$PUB")" "catalog 4000000010"' "a catalog whose installers give their reasons is taken"
HW="$LIB/Fake Hand Word"; PW="$LIB/Fake Prefix Why"; PWX="$SUPPORT/Steam/steamapps/compatdata/5353/pfx"
mkdir -p "$HW" "$PW" "$PWX/drive_c"; touch "$HW/FakeHandWord.exe" "$PW/FakePrefixWhy.exe" "$PWX/user.reg"
printf '"AppState"\n{\n\t"appid"\t\t"5353"\n\t"name"\t\t"Fake Prefix Why"\n\t"StateFlags"\t\t"4"\n\t"installdir"\t\t"Fake Prefix Why"\n\t"buildid"\t\t"1"\n}\n' \
  > "$SUPPORT/Steam/steamapps/appmanifest_5353.acf"
rowset '[]' '[]' true
mkdir -p "$(dirname "$AGENTPLIST")"; touch "$AGENTPLIST"
hand() { printf '%s\n' "$1" > "$HW/WORD"; if [ -n "${2:-}" ]; then printf '%s\n' "$2" > "$HW/WHY"; else rm -f "$HW/WHY"; fi; }
hand broken "the game changed since it was done."
check '[ "$(grow "Fake Hand Word")" = "Fake Hand Word | Do it again | why: orange: The game changed since it was done. | no line | button Install Again… | hand: You install this one yourself: It asks you something. | Remove Fix…: Your own copy stays. | in All, Fixed, All fixes" ]' "a fix installed by hand that must be done again reads its catalog's word, with the installer's reason in orange under it"
hand outdated "MacGameFix has a newer part for the game."
check 'has "$(grow "Fake Hand Word")" "Fake Hand Word | Update ready | why: MacGameFix has a newer part for the game. | no line | button Update |"' "an older build of it reads Update ready, with its reason in grey and an Update button"
hand half "the second part is not in place"
check 'has "$(grow "Fake Hand Word")" "Fake Hand Word | Half installed | why: orange: The second part is not in place | no line | button Install Again… |"' "half in place, it says what is missing"
hand blocked "start the game once, then Scan again."
check 'has "$(grow "Fake Hand Word")" "Fake Hand Word | Cannot be installed here | orange: Start the game once, then Scan again. | no line | no button |" && ! has "$(grow "Fake Hand Word")" "why:"' "what stops it is said once, in orange, with no button"
hand blocked "Start the game once from Steam for macOS with NotProton, then Scan again."
check 'has "$(grow "Fake Hand Word")" "Fake Hand Word | Not installed | orange: Start the game once from Steam for macOS with NotProton, then Scan again. | no line | no button |"' "one waiting for the game's first start reads Not installed, as the window's own first-start rows do"
hand broken
check 'has "$(grow "Fake Hand Word")" "Fake Hand Word | Do it again | no line | button Install Again… |"' "with no reason from its installer, only its word"
# A catalog line for it to do again (MGVF-BY-HAND-BROKEN-LINE) says what to do in place of the
# installer's reason, and its page (MGVF-BY-HAND-PAGE) is a button beside the row's own (step 4).
HP="$LIB/Fake Hand Page"; mkdir -p "$HP"; touch "$HP/FakeHandPage.exe"
printf 'broken\n' > "$HP/WORD"; printf 'the game updated since it was installed\n' > "$HP/WHY"
check 'has "$(grow "Fake Hand Page")" "Fake Hand Page | Needs a new one | why: orange: The game updated. Choose a new one. | no line | button Choose New… | page Its Page https://example.invalid/page |"' "a fix installed by hand to do again says its catalog's line and has its page beside its button"
printf 'installed\n' > "$HP/WORD"
check 'L="$(grow "Fake Hand Page")"; has "$L" "Fake Hand Page | Installed |" && ! has "$L" "page " && ! has "$L" "Choose a new one"' "in place, neither the line nor the page"
rm -rf "$HP"
# The agent and a fix installed from the window only (step 4, the user 2026-12-09): recorded after an
# install that worked (AutoSettings.byHandInstalled), it is never installed by the agent, only asked
# --status with MGVF_STATUS_ONLY=1, when Steam's build, macOS or the catalog changed, at each recheck,
# and at each pass while it needs the person. Going from in place to needing installing again is said
# once, with the installer's reason, and the menu says "Needs you: <game>…" until it is in place again.
handsteam() { printf '"AppState"\n{\n\t"appid"\t\t"5455"\n\t"name"\t\t"Fake Hand Word"\n\t"StateFlags"\t\t"4"\n\t"installdir"\t\t"Fake Hand Word"\n\t"buildid"\t\t"%s"\n}\n' "$1" > "$SUPPORT/Steam/steamapps/appmanifest_5455.acf"; }
handset() { printf '{"kept":[],"byHandInstalled":%s,"updates":false,"modulesUpdates":false}' "$1" > "$SUPPORT/MacGameFix/automatic.json"; }
handruns() { sort -u "$HW/RUNS" 2>/dev/null | tr '\n' ';'; }
handsteam 1; handset "[{\"name\":\"Fake Hand Word\",\"folder\":\"$HW\"}]"
hand installed; rm -f "$HW/RUNS"
OUT="$(agent)"
check '! has "$OUT" "Fake Hand Word" && [ "$(handruns)" = "--status 1;" ] && ! has "$(menu)" "Needs you"' "the agent asks a fix installed by hand --status alone, with MGVF_STATUS_ONLY=1, and says nothing while it is in place"
hand broken "the game changed since it was done."; rm -f "$HW/RUNS"
check '! has "$(agent)" "Fake Hand Word" && [ ! -e "$HW/RUNS" ]' "with nothing changed it is not asked again"
handsteam 2
OUT="$(agent)"
check 'has "$OUT" "ok Fake Hand Word: Its fix needs installing again: the game changed since it was done." && [ "$(handruns)" = "--status 1;" ] && [ "$(cat "$HW/WORD")" = broken ]' "a new build of the game: asked again, read-only, and that it needs installing again is said with the installer's reason"
M="$(menu)"
check 'has "$M" "needs you | Needs you: Fake Hand Word… | Its fix needs installing again: the game changed since it was done." && ! has "$M" "summary |"' "the menu bar says Needs you for it, apart from the games kept"
check '! has "$(agent)" "Fake Hand Word" && has "$(menu)" "Needs you: Fake Hand Word…"' "it is said once, and the menu keeps saying it"
check 'has "$(menu)" "look now | on" && has "$(handset "[]"; menu)" "look now | off"' "Look at the Games Now is there for a fix installed by hand alone, with no game kept"
handset "[{\"name\":\"Fake Hand Word\",\"folder\":\"$HW\"}]"
check '[ "$("$BIN" --games-rows --review 2>&1 | grep "^review |")" = "review | Needs you (1) | on | Fake Hand Word" ]' "opened from Needs you, the window lists that game alone, with the toggle on"
# Its folder gone (the game uninstalled, or its disk away): the menu leaves it out, and says it
# again, with no second notification, once the folder is back.
mv "$HW" "$HW.away"
check '! has "$(agent)" "Fake Hand Word" && ! has "$(menu)" "Needs you"' "its folder gone, the menu stops saying Needs you for it"
mv "$HW.away" "$HW"
check '! has "$(agent)" "Fake Hand Word" && has "$(menu)" "Needs you: Fake Hand Word…"' "back again, it is said in the menu, and not notified twice"
hand installed
check '[ "$("$BIN" --games-rows --review 2>&1 | grep "^review |")" = "review | no toggle | off" ]' "installed again in that window, the toggle goes off by itself and every game is listed, before the agent's next pass"
check '! has "$(agent)" "Fake Hand Word" && ! has "$(menu)" "Needs you"' "installed again from the window, the menu stops saying it at the agent's next pass"
# A folder that is there without the game: Steam uninstalled it. Its memory goes, and the menu has
# nothing to say of it even when the game comes back needing installing again; a new look does.
hand broken "the game changed since it was done."; handsteam 4
check 'has "$(agent)" "ok Fake Hand Word: Its fix needs installing again" && has "$(menu)" "Needs you: Fake Hand Word…"' "a new build needing it again is said again"
mv "$HW/FakeHandWord.exe" "$HW/FakeHandWord.away"
check '! has "$(agent)" "Fake Hand Word" && ! has "$(menu)" "Needs you"' "its game uninstalled with the folder left, the menu stops saying it and its memory goes"
mv "$HW/FakeHandWord.away" "$HW/FakeHandWord.exe"; hand installed
check '! has "$(agent)" "Fake Hand Word" && ! has "$(menu)" "Needs you"' "the game back and in place, nothing is said"
hand outdated "MacGameFix has a newer part for the game."; handsteam 3
check 'has "$(agent)" "ok Fake Hand Word: Its fix needs installing again: MacGameFix has a newer part for the game."' "an older build of it is said too, a name's capital kept"
handset '[]'; rm -f "$HW/RUNS"
check '! has "$(agent)" "Fake Hand Word" && [ ! -e "$HW/RUNS" ] && ! has "$(menu)" "Needs you"' "removed from the window, it is no longer asked or said"
# A fix installed by hand before the agent watched such fixes (before step 4) is not recorded: a
# look records it when it is in place, and only then.
handrec() { /usr/bin/python3 -c 'import json,sys; print(";".join(g["name"] + " " + g["folder"] for g in json.load(open(sys.argv[1])).get("byHandInstalled", [])))' "$SUPPORT/MacGameFix/automatic.json"; }
hand half "the second part is not in place"
check '[ -z "$("$BIN" --by-hand-watch 2>&1)" ] && [ -z "$(handrec)" ]' "a fix installed by hand that is not in place is not recorded for the agent"
hand installed
check '[ "$("$BIN" --by-hand-watch 2>&1)" = "watched | Fake Hand Word" ] && [ "$(handrec)" = "Fake Hand Word $(cd "$HW" && pwd -P)" ] && [ -z "$("$BIN" --by-hand-watch 2>&1)" ] && [ "$(handrec)" = "Fake Hand Word $(cd "$HW" && pwd -P)" ]' "one in place from before is recorded at a look, once"
handset '[]'
rm -f "$SUPPORT/Steam/steamapps/appmanifest_5455.acf"; rowset '[]' '[]' true
rm -f "$HW/WORD" "$HW/WHY"
printf 'half\n' > "$PWX/WORD"; printf 'the second key is missing\n' > "$PWX/WHY"
check 'has "$(grow "Fake Prefix Why")" "Fake Prefix Why | Half installed | why: orange: The second key is missing |"' "a fix in a prefix keeps its installer's reason: half in place, it says what is missing"
printf 'norecipe\n' > "$PWX/WORD"; printf 'it needs another runner; choose it in NotProton\n' > "$PWX/WHY"
check 'has "$(grow "Fake Prefix Why")" "Fake Prefix Why | No recipe for this build yet | grey: It needs another runner; choose it in NotProton |" && ! has "$(grow "Fake Prefix Why")" "why:" && ! has "$(grow "Fake Prefix Why")" "a catalog update brings it"' "a row with no recipe says its installer's reason, once, not that a catalog brings one"
rm -f "$PWX/WHY"
check 'has "$(grow "Fake Prefix Why")" "grey: MacGameFix waits for a recipe for the game'"'"'s new build; a catalog update brings it."' "and with no reason from its installer, that a catalog brings one"
# A fix for NotProton alone (MGVF-ONLY: notproton, as Ori's shaders are), installed from the window only,
# in a library only a bottle's Steam lists: the CrossOver tab says it works only with NotProton.
SB2="$SUPPORT/CrossOver/Bottles/Other Steam"; CXL2="$T/cxlib2"
mkdir -p "$SB2/drive_c/Program Files (x86)/Steam/config" "$SB2/dosdevices" "$CXL2/steamapps/common/Fake Hand Word"
ln -s / "$SB2/dosdevices/z:"
printf '"libraryfolders"\n{\n\t"0"\n\t{\n\t\t"path"\t\t"Z:%s"\n\t}\n}\n' "$(printf '%s' "$CXL2" | sed 's#/#\\\\#g')" \
  > "$SB2/drive_c/Program Files (x86)/Steam/config/libraryfolders.vdf"
touch "$CXL2/steamapps/common/Fake Hand Word/FakeHandWord.exe"
printf '"AppState"\n{\n\t"appid"\t\t"5454"\n\t"name"\t\t"Fake Hand Word"\n\t"StateFlags"\t\t"4"\n\t"installdir"\t\t"Fake Hand Word"\n}\n' > "$CXL2/steamapps/appmanifest_5454.acf"
check 'L="$(games | grep -F "Fake Hand Word |" | grep -F "played in CrossOver")"; has "$L" "installed from the window only | played in CrossOver, works only with NotProton"' "a fix installed from the window only that works only with NotProton, as Ori's shaders do, is listed so in the CrossOver tab"
rm -rf "$SB2" "$CXL2"
# The app's own catalog: Ori's shaders work only with NotProton, and each fix installed by hand has
# its word for a fix to do again.
BUNDLED="$HERE/MacGameFix.app/Contents/Resources/games.json"
bundled() { /usr/bin/python3 -c 'import json,sys; t=json.load(open(sys.argv[1])); g=[r for r in t.get("byHand", []) if r["name"] == sys.argv[2]]; print(("%s|%s" % (g[0].get("only", ""), g[0].get("byHandBroken", ""))) if g else "missing")' "$BUNDLED" "$1"; }
check '[ "$(bundled "Ori and the Will of the Wisps")" = "notproton|Compile again" ] && [ "$(bundled "EA SPORTS FC 27")" = "notproton|Needs a new Live Editor" ]' "the app's catalog has Ori's shaders for NotProton alone, and the words Compile again and Needs a new Live Editor"
# The line a row shows after an install or a removal that went wrong (GameRowWords.failure): no "see
# the log", but the installer's own words.
outcome() { printf "$1" | "$BIN" --install-outcome "$2" "$3" "$4" 2>&1; }
check '[ "$(outcome "[1/4] tools\n  kept\nerror: NotProton has not started the game on this Mac.\n       Start the game once with NotProton, close it, and install again.\n       Under CrossOver, its own app does it:\n       https://example.invalid\n       one more\n" 1 no install)" = "NotProton has not started the game on this Mac. Start the game once with NotProton, close it, and install again. Under CrossOver, its own app does it: https://example.invalid" ]' "a failure reads the installer's first error line and up to three indented lines after it"
check '[ "$(outcome "error: the shaders are being compiled already.\nerror: a second one\n" 1 no install)" = "The shaders are being compiled already." ]' "and stops at the next error line"
check '[ "$(outcome "looking at the game\nQuit Steam first: it rewrites the launch options when it quits. Nothing was changed.\n  at line 144\n" 2 no install)" = "Quit Steam first: it rewrites the launch options when it quits. Nothing was changed." ]' "with no error line, the last line that is not indented"
check '[ "$(outcome "" 1 no install)" = "It stopped without saying why." ]' "with no line at all, that it said nothing"
check '[ "$(outcome "installed\n" 0 no install)" = "It ran, but the fix is not in place." ] && [ "$(outcome "restored\n" 0 no remove)" = "It ran, but the fix is still in place." ]' "a run that ended well with the fix not as asked says so"
check '[ "$(outcome "installed\n" 0 yes install)" = none ]' "and a run that went well says nothing"
# What happened's Report on GitHub… files that line as the issue's title and its "What happened": the
# home folder in it is written as ~ there too, as in the lines.
OUTR="$(printf 'error: something is running in %s/Library/pfx.\n' "$MACGAMEFIX_HOME" | "$BIN" --install-outcome 1 no install report "Fake Game" 2>&1)"
issue() { printf '%s\n' "$OUTR" | sed -n 's/^report //p' | /usr/bin/python3 -c 'import sys, urllib.parse; q = urllib.parse.parse_qs(urllib.parse.urlsplit(sys.stdin.read().strip()).query); print(q[sys.argv[1]][0])' "$1"; }
check '[ "$(printf "%s\n" "$OUTR" | head -1)" = "Something is running in $MACGAMEFIX_HOME/Library/pfx." ] && [ "$(issue title)" = "Fake Game: Something is running in ~/Library/pfx." ] && has "$(issue body)" "**What happened:** Something is running in ~/Library/pfx." && ! has "$(issue title)$(issue body)" "$MACGAMEFIX_HOME"' "the report of a failure has the home folder as ~ in its title and its What happened, not only in its lines"
rm -rf "$HW" "$PW" "$SUPPORT/Steam/steamapps/compatdata/5353" "$SUPPORT/Steam/steamapps/appmanifest_5353.acf" "$AGENTPLIST"
printf '{"kept":[],"updates":false}' > "$SUPPORT/MacGameFix/automatic.json"

echo "== before and during an install by hand"
# Step 3 of the Games redesign (the user, 2026-12-09): before a fix installed from the window only,
# its catalog's alert (MGVF-BY-HAND-ASK) after what would refuse at once (the game running, free
# space); the person's folder from the window's own panel, checked as the installer checks it
# (MGVF-BY-HAND-FOLDER); the step and progress in the row, "Still working…", Stop (MGVF-BY-HAND-STOP)
# and "Waiting for another install to finish…"; quitting while it runs; and "Before you play"
# (MGVF-BY-HAND-AFTER). The app's own catalog first.
APPRES="$HERE/MacGameFix.app/Contents/Resources"
ORI="Ori and the Will of the Wisps"; FC="EA SPORTS FC 27"
check '[ "$("$BIN" --by-hand-ask "$APPRES" "$ORI" stays 2>&1)" = "Compile the shaders now? | It takes 5 to 30 minutes and the Mac works hard meanwhile. Keep the game closed until it is done. Do it again after an update to macOS, NotProton or the game. | Compile | Cancel" ]' "Ori's shaders are asked about first: how long, the Mac working hard, the game closed"
check '[ "$("$BIN" --by-hand-ask "$APPRES" "$FC" quits 2>&1)" = "Install your Live Editor? | Next you choose the Live Editor folder you downloaded and unpacked, the version for this game update. Live Editor is not part of MacGameFix: you use it at your own risk, offline only. Do it again after each game update. Steam quits first: it rewrites the game'"'"'s launch options. | Quit Steam and Choose Folder… | Special Instructions | Cancel" ]' "FC 27's alert says what comes next and the risk; with Steam open it says Steam quits first, and offers the special instructions"
check '[ "$("$BIN" --by-hand-ask "$APPRES" "$FC" stays 2>&1 | cut -d"|" -f3)" = " Choose Folder… " ]' "with Steam closed its first button is Choose Folder…"
# Install Again… on FC 27 half in place for its rows or launch options: the copy in use can stay, as
# the installer's own chooser let Cancel do; not when --status says the copy is gone, nor for a new one.
check '[ "$("$BIN" --by-hand-ask "$APPRES" "$FC" stays half "the game'"'"'s rows or the library are not in NotProton'"'"'s plugins folder" 2>&1)" = "Install your Live Editor? | MacGameFix has a copy of the folder you chose before. Keep it, or choose a new one. | Keep the One in Use | Choose Folder… | Special Instructions | Cancel" ] && has "$("$BIN" --by-hand-ask "$APPRES" "$FC" quits installed - 2>&1)" "Keep it, or choose a new one. Steam quits first: it rewrites the game'"'"'s launch options. | Keep the One in Use |"' "installing FC 27 again, half or in place, offers to keep the Live Editor in use instead of a new download"
check '[ "$("$BIN" --by-hand-ask "$APPRES" "$FC" stays half "MacGameFix has no copy of your Live Editor" 2>&1 | cut -d"|" -f3)" = " Choose Folder… " ] && [ "$("$BIN" --by-hand-ask "$APPRES" "$FC" stays broken - 2>&1 | cut -d"|" -f3)" = " Choose Folder… " ] && ! has "$("$BIN" --by-hand-ask "$APPRES" "$ORI" stays half - 2>&1)" "Keep the One"' "with no copy in use, one needing a new Live Editor, or a fix with no folder, there is nothing to keep"
bundledhand() { /usr/bin/python3 -c 'import json,sys; t=json.load(open(sys.argv[1])); g=[r for r in t.get("byHand", []) if r["name"] == sys.argv[2]][0]; print(json.dumps([g.get(k) for k in sys.argv[3:]], ensure_ascii=False))' "$APPRES/games.json" "$@"; }
check '[ "$(bundledhand "$ORI" byHandButtons byHandLine byHandStop byHandSpace byHandFolder byHandAfter)" = "[[\"Compile Shaders…\", \"Compile Again…\"], \"Stops the hitching when something new comes on screen. Takes 5 to 30 minutes; the Mac works hard.\", 3, {\"gb\": 3.0, \"under\": \"Library/Caches\"}, null, null]" ]' "Ori's catalog row: its verbs, its line, Stop up to step 3, about 3 GB in ~/Library/Caches"
check '[ "$(bundledhand "$FC" byHandButtons byHandLine byHandStop byHandAfter)" = "[[\"Choose Live Editor…\", \"Install Again…\", \"Choose New Live Editor…\"], \"Needs your own Live Editor folder.\", null, \"Before you play\"]" ]' "FC 27's: its verbs, its line, no Stop, and Before you play"
# F1 25 is not installed from the window alone, and has its Before you play too (the user, 2026-12-12).
check '[ "$(/usr/bin/python3 -c '"'"'import json,sys; t=json.load(open(sys.argv[1])); print([r.get("byHandAfter") for k in ("games", "testing", "byHand") for r in t.get(k, []) if r["name"] == "F1 25"])'"'"' "$APPRES/games.json")" = "['"'"'Before you play'"'"']" ]' "F1 25's catalog row has Before you play, though the agent may install it"
check '[ "$(bundledhand "$FC" byHandBrokenLine byHandPage)" = "[\"The game updated. Live Editor works only with the version it was made for: when its author has one for this update, download it and choose it here. Until then the game does not start with it.\", [\"Live Editor'"'"'s Page\", \"https://github.com/xAranaktu/FC-27-Live-Editor\"]]" ] && [ "$(bundledhand "$ORI" byHandBrokenLine byHandPage)" = "[null, null]" ]' "FC 27's game update: what to do, and Live Editor's Page; Ori says its installer's reason"
# The folder: the one chosen or the one folder inside it holding the three files, none of them empty.
LEF="$T/le"; mkle() { mkdir -p "$1/FakeEAACLauncher"; echo l > "$1/Launcher.exe"; echo d > "$1/FCLiveEditor.DLL"; echo s > "$1/FakeEAACLauncher/EAAntiCheat.GameServiceLauncher.exe"; }
mkle "$LEF/around/LiveEditor"; mkle "$LEF/itself"; mkle "$LEF/two/a"; mkle "$LEF/two/b"; mkle "$LEF/empty/LiveEditor"; : > "$LEF/empty/LiveEditor/FCLiveEditor.DLL"
bhf() { "$BIN" --by-hand-folder "$APPRES" "$FC" "$1" 2>&1; }
check '[ "$(bhf "$LEF/around")" = "MGVF_LIVE_EDITOR | $LEF/around/LiveEditor" ] && [ "$(bhf "$LEF/itself")" = "MGVF_LIVE_EDITOR | $LEF/itself" ]' "the folder chosen, or the one inside it that is a Live Editor, goes to the installer in MGVF_LIVE_EDITOR"
check '[ "$(bhf "$LEF/two")" = "Not the right folder | That folder has no Live Editor in it. Choose the unpacked folder with Launcher.exe." ] && has "$(bhf "$LEF/empty")" "Not the right folder |"' "two Live Editors inside, or an empty file, is not the right folder, said in the catalog's words before anything runs"
# The row while it works.
check '[ "$("$BIN" --install-step "[3/4] compiling the shaders: this takes 5 to 30 minutes" 0.42 2>&1)" = "Step 3 of 4: compiling the shaders — 42 %" ] && [ "$("$BIN" --install-step "[1/3] copying your Live Editor" - 2>&1)" = "Step 1 of 3: copying your Live Editor" ]' "a step reads in plain words up to its colon, with the progress"
check '[ "$("$BIN" --install-step "  kept in /x" - 2>&1)" = none ] && [ "$("$BIN" --install-step "MGVF-PROGRESS 1 2" - 2>&1)" = none ]' "and other lines are no step"
check '[ "$("$BIN" --install-step - - 2>&1)" = "Installing…" ] && [ "$("$BIN" --install-step - - remove 2>&1)" = "Removing…" ]' "before a step, or from an installer that writes none, the row says Installing… or Removing…, not Starting…"
check '[ "$("$BIN" --can-stop "$APPRES" "$ORI" "[3/4] compiling the shaders" 2>&1)" = Stop ] && [ "$("$BIN" --can-stop "$APPRES" "$ORI" "-" 2>&1)" = Stop ] && [ "$("$BIN" --can-stop "$APPRES" "$ORI" "[4/4] putting them where the game reads them" 2>&1)" = "Stop off: It cannot stop now: this step puts the fix in place." ] && [ "$("$BIN" --can-stop "$APPRES" "$FC" "-" 2>&1)" = "no Stop" ]' "Ori's Stop works up to step 3 and is off at step 4, with why; FC 27 has none"
check '[ "$("$BIN" --running-lines 20 20 2>&1)" = none ] && [ "$("$BIN" --running-lines 40 10 2>&1)" = "You can close the window: MacGameFix keeps going and says when it is done. Click its Dock icon to see it again." ] && [ "$("$BIN" --running-lines 400 61 2>&1)" = "Still working: a step can go quiet for a few minutes. | You can close the window: MacGameFix keeps going and says when it is done. Click its Dock icon to see it again." ]' "after 30 seconds the row says the window can be closed, and after a minute without progress that it still works"
check '[ "$("$BIN" --space-ask 3 1200000000 2>&1)" = "Needs about 3 GB free; this Mac has 1.2 GB." ] && [ "$("$BIN" --space-ask 3 3100000000 2>&1)" = none ] && [ "$("$BIN" --space-ask 3 3000000000 2>&1)" != none ]' "too little free space is said before anything is asked, as the installer counts it"
check '[ "$("$BIN" --quit-ask "$ORI" stoppable "[3/4] compiling the shaders" 0.42 2>&1)" = "The fix for $ORI is still being installed | Step 3 of 4: compiling the shaders — 42 %. Stop it and quit: nothing is changed. | Stop and Quit | Keep Going" ] && [ "$("$BIN" --quit-ask "$FC" not "[2/3] the play script" - 2>&1)" = "The fix for $FC is still being installed | Step 2 of 3: the play script. MacGameFix quits once it is done. | Quit When Done | Keep Going" ]' "quitting while a fix is installed asks: Stop and Quit where it can stop, else Quit When Done"
check '[ "$("$BIN" --quit-ask "$ORI" removing - - 2>&1)" = "The fix for $ORI is still being removed | MacGameFix quits once it is done. | Quit When Done | Keep Going" ] && [ "$("$BIN" --quit-ask "$ORI" stoppable - - 2>&1)" = "The fix for $ORI is still being installed | Stop it and quit: nothing is changed. | Stop and Quit | Keep Going" ]' "a removal is said as one and never offered Stop; with no step yet, no step is made up"
check '[ "$(printf "  1 of 2\ninstalled\n  WARNING: Be careful.\n\n  Press Play twice.\n" | "$BIN" --after-installed 2>&1 | tr "\n" "|")" = "WARNING: Be careful.|Press Play twice.|" ]' "Before you play shows the lines after installed, one paragraph each"
check '[ "$(printf "[3/4] compiling\nstopped; nothing the game reads was changed\n" | "$BIN" --install-outcome 2 no install stopped 2>&1)" = "Stopped. Nothing was changed." ] && [ "$(printf "installed\n" | "$BIN" --install-outcome 0 yes install stopped 2>&1)" = none ]' "a Stop reads Stopped. Nothing was changed., by the window's flag, and nothing when it ended anyway"
# Run as the window runs it: a fake fix installed by hand, with a folder, two steps and Stop up to the
# first; and a catalog whose Fake Hand Word has verbs and a line of its own.
mkdir -p "$T/res7"; cp "$T/res6"/* "$T/res7/"
cat > "$T/res7/install-fakelong.sh" <<'SH'
#!/bin/bash
dir="$1"
case "${2:-}" in
  --status) if [ -f "$dir/DONE" ]; then echo installed; else echo absent; fi; exit 0 ;;
  --restore) rm -f "$dir/DONE"; exit 0 ;;
esac
trap 'echo termed > "$dir/TERMED"; echo "stopped; nothing was changed" >&2; exit 2' TERM
printf '%s\n' "${FAKE_FOLDER:-none}" > "$dir/FOLDER"
echo "[1/2] waiting: a while"
if [ -f "$dir/HOLD" ]; then for _ in $(seq 1 100); do sleep 0.1; done; fi
echo "[2/2] finishing"
if [ -f "$dir/HOLD2" ]; then for _ in $(seq 1 10); do sleep 0.1; done; fi
touch "$dir/DONE"
echo installed
SH
/usr/bin/python3 - "$T/res7" <<'PY3'
import hashlib, json, pathlib, sys
res = pathlib.Path(sys.argv[1])
table = json.load(open(res / "games.json"))
for r in table["byHand"]:
    if r["name"] == "Fake Hand Word":
        r.update(byHandButtons=["Do It…", "Do It Again…", "Redo…"], byHandLine="It does a thing for you.")
row = dict(table["byHand"][0]); row.update(name="Fake Long", exe="FakeLong.exe", script="install-fakelong.sh",
    byHand="It takes a while.", byHandStop=1, byHandAfter="Before you play",
    byHandFolder={"variable": "FAKE_FOLDER", "prompt": "Choose it.", "files": ["a.txt"]})
table["byHand"].append(row)
json.dump(table, open(res / "games.json", "w"))
d = json.load(open(res / "catalog.json")); d["version"] = 4000000011; d.pop("notes", None)
d["files"]["install-fakelong.sh"] = ""
d["files"] = {n: hashlib.sha256((res / n).read_bytes()).hexdigest() for n in d["files"]}
json.dump(d, open(res / "catalog.json", "w"))
PY3
"$BIN" --make-catalog "$T/release7" --key "$T/test.key" --from "$T/res7" >/dev/null
check 'has "$(update "$T/release7" --pubkey "$PUB")" "catalog 4000000011"' "a catalog with a fix installed by hand that takes a folder and can stop is taken"
LG="$T/fakelong"; mkdir -p "$LG"
irun() { "$BIN" --install-run "Fake Long" "$LG" "$@" 2>&1; }
OUT="$(irun)"
check '[ "$OUT" = "$(printf "step | Step 1 of 2: waiting\nstep | Step 2 of 2: finishing\noutcome | none\ncode | 0")" ] && [ "$(cat "$LG/FOLDER")" = keep ]' "run as the window runs it, each step is said, and a fix that takes a folder and was given none gets keep, never a chooser of its own"
rm -f "$LG/DONE"; touch "$LG/HOLD"
OUT="$(irun stop-at 1)"
check 'has "$OUT" "step | Step 1 of 2: waiting" && has "$OUT" "outcome | Stopped. Nothing was changed." && ! has "$OUT" "Step 2 of 2" && [ -f "$LG/TERMED" ] && [ ! -f "$LG/DONE" ]' "Stop sends the installer a TERM, and the row says Stopped. Nothing was changed."
rm -f "$LG/HOLD" "$LG/TERMED"; touch "$LG/HOLD2"
OUT="$(irun stop-at 2)"
check 'has "$OUT" "outcome | none" && [ ! -f "$LG/TERMED" ] && [ -f "$LG/DONE" ]' "past the last step that can stop, Stop does nothing and it finishes"
rm -f "$LG/HOLD2" "$LG/DONE"
/usr/bin/perl -e 'use Fcntl qw(:flock); open(my $f, ">>", $ARGV[0]) or die; flock($f, LOCK_EX) or die; open(my $r, ">", $ARGV[1]); close($r); sleep 2' "$SUPPORT/MacGameFix/installer.lock" "$T/locked" &
LOCKER=$!; while [ ! -e "$T/locked" ]; do sleep 0.1; done
OUT="$(irun)"; wait "$LOCKER" 2>/dev/null || true
check '[ "$(printf "%s\n" "$OUT" | head -2 | tr "\n" "|")" = "waiting|going on|" ] && has "$OUT" "outcome | none"' "while another install holds the lock, the row says it waits, then goes on"
rm -rf "$LG" "$LEF" "$T/locked"
HW="$LIB/Fake Hand Word"; mkdir -p "$HW"; touch "$HW/FakeHandWord.exe"
rowset '[]' '[]' true
mkdir -p "$(dirname "$AGENTPLIST")"; touch "$AGENTPLIST"
check 'has "$(grow "Fake Hand Word")" "Fake Hand Word | Not installed | It does a thing for you. | button Do It… |"' "a fix installed by hand not in yet has its catalog's verb, and its line under it"
printf 'broken\n' > "$HW/WORD"
check 'has "$(grow "Fake Hand Word")" "Fake Hand Word | Do it again | no line | button Redo… |"' "one to do again, its verb for that"
printf 'installed\n' > "$HW/WORD"
check 'has "$(grow "Fake Hand Word")" "Fake Hand Word | Installed | no line | button Do It Again… |"' "and one in place, its verb for installing again"
rm -rf "$HW" "$AGENTPLIST"
printf '{"kept":[],"updates":false}' > "$SUPPORT/MacGameFix/automatic.json"

echo "== each game's compiled shaders, kept whole"
# Metal's cache of one NotProton game: four files a process takes one of, with a list beside each.
# Here one is full, two hold less and one is missing; and CrossOver's own folder, which every bottle
# game shares, with files that differ.
export MACGAMEFIX_CACHE_DIR="$T/cache"
MC="$MACGAMEFIX_CACHE_DIR/com.notproton.launcher.4242/com.apple.metal/16777235_467"
CXC="$MACGAMEFIX_CACHE_DIR/com.codeweavers.CrossOver.wineloader/com.apple.metal/16777235_467"
mkdir -p "$MC" "$CXC"
fill() { /usr/bin/python3 -c 'import sys; open(sys.argv[1], "w").write(sys.argv[2] * int(sys.argv[3]))' "$1" "$2" "$3"; }
fill "$MC/functions.data" a 10; fill "$MC/functions.list" a 4
fill "$MC/functions1.data" full 200; fill "$MC/functions1.list" full 20
fill "$MC/functions2.data" b 100; fill "$MC/functions2.list" b 8
# A fifth, as Metal makes when five processes use the bundle at once (Phantom Blade Zero's).
fill "$MC/functions4.data" c 20; fill "$MC/functions4.list" c 2
fill "$CXC/functions.data" one 50; fill "$CXC/functions.list" one 5
fill "$CXC/functions1.data" other 500; fill "$CXC/functions1.list" other 9
# The full one was the last written, as a game's own file is when it closes.
touch -t 202611190000 "$MC/functions.data" "$MC/functions2.data" "$MC/functions4.data"
cp "$MC/functions1.data" "$T/full.data"; cp "$MC/functions1.list" "$T/full.list"
shaders() { "$BIN" --shader-cache-keep 2>&1; }
allfull() { for n in functions functions1 functions2 functions3 functions4; do cmp -s "$MC/$n.data" "$T/full.data" && cmp -s "$MC/$n.list" "$T/full.list" || return 1; done; }
out="$(shaders)"
check 'has "$out" "com.notproton.launcher.4242: the latest shader cache copied over 4 others" && allfull' "the latest full one of a game's cache files is copied over the others, a fifth one too, lists and all"
check 'has "$out" "1 game with compiled shaders, 1 kept whole"' "and the game counts as whole"
check 'out="$(shaders)"; ! has "$out" "copied" && allfull' "four files that are the same are left alone"
check '[ "$(cat "$CXC/functions.data")" != "$(cat "$CXC/functions1.data")" ] && [ ! -e "$CXC/functions2.data" ]' "CrossOver's own folder, which every bottle game shares, is not touched"
# The game ran and added to the file it took: that one is the latest now. While a process still holds
# any of the four, nothing is copied.
fill "$MC/functions2.data" fullmore 300; fill "$MC/functions2.list" fullmore 30
cp "$MC/functions2.data" "$T/full.data"; cp "$MC/functions2.list" "$T/full.list"
# perl, not python3: /usr/bin/python3 is a launcher, and killing it can leave the python it started holding the lock.
/usr/bin/perl -e 'use Fcntl ":flock"; $| = 1; open(my $f, "<", $ARGV[0]) or die; flock($f, LOCK_EX) or die; print "held\n"; sleep 60' "$MC/functions3.data" > "$T/held" &
HOLD_PID=$!
for i in 1 2 3 4 5 6 7 8 9 10; do [ -s "$T/held" ] && break; /usr/bin/python3 -c 'import time; time.sleep(0.2)'; done
check 'out="$(shaders)"; ! has "$out" "copied" && ! allfull' "while a process holds one of the four, nothing is copied"
kill "$HOLD_PID" 2>/dev/null; wait "$HOLD_PID" 2>/dev/null || true
agent >/dev/null || true
check 'allfull' "once it is free, the agent's next look copies the latest over the others"
# A game moved to another tool (Ori and the Blind Forest, Rosetta to FEX, 2026-11): a larger file
# written for the old one, a file Metal has just made empty, and the game's own, smaller and last.
fill "$MC/functions3.data" rosetta 500; fill "$MC/functions3.list" rosetta 50; touch -t 202611190000 "$MC/functions3.data" "$MC/functions3.list"
fill "$MC/functions1.data" e 5; fill "$MC/functions1.list" e 1; touch -t 202611281514 "$MC/functions1.data"
fill "$MC/functions2.data" fexrun 280; fill "$MC/functions2.list" fexrun 28
cp "$MC/functions2.data" "$T/full.data"; cp "$MC/functions2.list" "$T/full.list"
check 'out="$(shaders)"; has "$out" "the latest shader cache copied over" && allfull' "the file the game wrote last wins over a larger one written for another tool, and over one Metal just made empty"
# A helper process that took a file and closed after the game: Metal's empty file is the newest of all.
fill "$MC/functions4.data" e 5; fill "$MC/functions4.list" e 1
check 'out="$(shaders)"; has "$out" "the latest shader cache copied over 1 other" && allfull' "an empty file written after the game's is not copied over it: the game's is copied over the empty one"
fill "$MC/functions.data" fullest 400; fill "$MC/functions.list" fullest 40
printf '{"kept":[],"updates":false,"shaderCache":false}' > "$SUPPORT/MacGameFix/automatic.json"
agent >/dev/null || true
check '[ "$(cat "$MC/functions.data")" != "$(cat "$MC/functions1.data")" ]' "with the option off, the agent leaves the files as they are"
printf '{"kept":[],"updates":true,"askFirst":false}' > "$SUPPORT/MacGameFix/automatic.json"

echo "== The App Management notice"
check '[ "$("$BIN" --blocked-names "" "CrossOver A;CrossOver A;CrossOver B;CrossOver B" "CrossOver A;CrossOver A;CrossOver B;CrossOver B")" = "CrossOver A;CrossOver B" ]' "a CrossOver refused for two improvements is named once"
check '[ "$("$BIN" --blocked-names "CrossOver A;CrossOver C" "CrossOver A;CrossOver B" "CrossOver B")" = "CrossOver C;CrossOver B" ]' "one allowed now leaves the notice, one not looked at stays"

echo "== Fans at full speed for every game"
FH="$HERE/MacGameFix.app/Contents/Resources/fans/io.github.macgamefix.fans"
FR="$T/fansroot"; mkdir -p "$FR/Library/PrivilegedHelperTools" "$FR/Library/LaunchDaemons" "$SUPPORT/notproton/plugins"
export MACGAMEFIX_FANS_PREFIX="$FR"
check '[ -x "$FH" ] && [ "$("$BIN" --fans-state)" = absent ]' "the app carries the helper, and nothing is installed before"
"$BIN" --fans-install >/dev/null 2>&1
check 'cmp -s "$FR/Library/PrivilegedHelperTools/io.github.macgamefix.fans" "$FH" && plutil -lint "$FR/Library/LaunchDaemons/io.github.macgamefix.fans.plist" >/dev/null && [ "$("$BIN" --fans-state)" = installed ]' "installing puts the helper and its LaunchDaemon in place"
FROW="$SUPPORT/notproton/plugins/mgf-fans.conf"
check 'has "$(cat "$FROW")" "[NOTPROTON_MGF_FANS]" && /usr/bin/grep -qx "on = 0" "$FROW" && /usr/bin/grep -q "^label = Leave the fans to macOS" "$FROW" && /usr/bin/grep -qx "description = The fans wait for macOS, so a hot game may slow down." "$FROW" && ! has "$(cat "$FROW")" "[MGF_FANS]"' "and the row for NotProton's panel that leaves one game to macOS, with an id NotProton takes (NOTPROTON_), switched on as 0"
# The row is for recomps too: NotProton's two tools and nsr_proton by name (a row naming none is
# NotProton's alone), and an env line, which is what the panel writes for a tool not its own.
check '/usr/bin/grep -qx "tools = rosetta" "$FROW" && /usr/bin/grep -qx "tools = fex" "$FROW" && /usr/bin/grep -qx "tools = nsr_proton" "$FROW" && /usr/bin/grep -qx "env = MGF_FANS=0" "$FROW" && /usr/bin/grep -qx "section = dev" "$FROW"' "the fans row names NotProton's tools and the recomp tool, and sets MGF_FANS=0"
printf '#!/bin/sh\necho 0\n' > "$FR/Library/PrivilegedHelperTools/io.github.macgamefix.fans"
check '[ "$("$BIN" --fans-state)" = outdated ]' "a helper of an older version reads as outdated"
printf '#!/bin/sh\necho this needs root >&2; exit 1\n' > "$FR/Library/PrivilegedHelperTools/io.github.macgamefix.fans"
check '[ "$("$BIN" --fans-state)" = outdated ]' "and so does one from before it said its version"
# A helper of version 4 forces the fans only for a game that asks: while it is there the agent keeps
# the Max fan speed row, or a game would read as having the fans while it had not.
printf '#!/bin/sh\necho 4\n' > "$FR/Library/PrivilegedHelperTools/io.github.macgamefix.fans"
check '[ "$("$BIN" --fans-state)" = outdated ] && [ "$("$BIN" --fans-row-keep)" = "fans row: written" ] && /usr/bin/grep -qx "on = 1" "$FROW" && /usr/bin/grep -qx "env = MGF_FANS=max" "$FROW" && /usr/bin/grep -q "^label = Max fan speed" "$FROW" && [ "$("$BIN" --fans-row-keep)" = "fans row: nothing to do" ]' "with a helper of version 4 in place the agent keeps the Max fan speed row"
printf '#!/bin/sh\n# another build of the same helper\n"%s" "$@"\n' "$FH" > "$FR/Library/PrivilegedHelperTools/io.github.macgamefix.fans"
check '[ "$("$BIN" --fans-state)" = installed ] && ! cmp -s "$FR/Library/PrivilegedHelperTools/io.github.macgamefix.fans" "$FH"' "another build of the same version is not asked to be replaced"
"$BIN" --fans-install >/dev/null 2>&1
check '/usr/bin/grep -qx "on = 0" "$FROW" && /usr/bin/grep -qx "env = MGF_FANS=0" "$FROW"' "the update to version 5 turns the row into Leave the fans to macOS"
FG="$T/Fans Library/steamapps/common/FanGame"
NL="$T/np.log"
printf '2026-11-14 10:00:00 [notproton] info [launch] handed to /bin/sh -c: MGF_FANS=max D3DM_MAX_FPS=60 %s/run waitforexitandrun %s\n' "'/tool'" "'$FG/a.exe'" > "$NL"
printf '2026-11-14 10:05:00 [notproton] info [launch] handed to /bin/sh -c: XMGF_FANS=max MGF_FANS=maximum %s/run waitforexitandrun %s\n' "'/tool'" "'$FG/b.exe'" >> "$NL"
check '[ "$("$FH" --asked "$NL" "$FG/a.exe")" = yes ] && [ "$("$FH" --asked "$NL" "$FG/b.exe")" = no ] && [ "$("$FH" --asked "$NL" "$FG/c.exe")" = no ]' "a NotProton game asks with MGF_FANS=max in its launch options, as a word of its own"
printf '2026-11-14 10:09:00 [notproton] info [launch] handed to /bin/sh -c: D3DM_MAX_FPS=60 %s/run waitforexitandrun %s\n' "'/tool'" "'$FG/a.exe'" >> "$NL"
check '[ "$("$FH" --asked "$NL" "$FG/a.exe")" = no ]' "its last launch decides"
printf '2026-11-23 10:00:00 [notproton] info [launch] handed to /bin/sh -c: NOTPROTON_MGF_FANS=1 %s/run waitforexitandrun %s\n' "'/tool'" "'$FG/d.exe'" >> "$NL"
printf '2026-11-23 10:01:00 [notproton] info [launch] handed to /bin/sh -c: NOTPROTON_MGF_FANS=0 XNOTPROTON_MGF_FANS=1 %s/run waitforexitandrun %s\n' "'/tool'" "'$FG/e.exe'" >> "$NL"
printf '2026-11-23 10:02:00 [notproton] info [launch] handed to /bin/sh -c: XMGF_FANS=max MGF_FANS=max %s/run waitforexitandrun %s\n' "'/tool'" "'$FG/f.exe'" >> "$NL"
check '[ "$("$FH" --asked "$NL" "$FG/d.exe")" = yes ] && [ "$("$FH" --asked "$NL" "$FG/e.exe")" = no ] && [ "$("$FH" --asked "$NL" "$FG/f.exe")" = yes ]' "the panel row's NOTPROTON_MGF_FANS=1 asks too, as a word of its own, and a word anywhere on the line counts"
check '[ "$("$FH" --version)" -ge 2 ]' "a helper that reads the panel row says version 2, so an installed older one is offered the update"
# A launch option with a script of its own before %command%: Steam's command names the game, the
# script has the tool run cmd.exe, and the helper sees only the latter. The line is found by its time.
printf '2026-11-23 20:41:01 [notproton] info [launch] handed to /bin/sh -c: "/w/play.sh" %s/run waitforexitandrun %s\n' "'/tool'" "'steam2ea://launchgame/1?a=b&c=d'" >> "$NL"
printf '2026-11-23 20:56:05 [notproton] info [launch] handed to /bin/sh -c: NOTPROTON_MGF_FANS=1 "/w/play.sh" %s/run waitforexitandrun %s\n' "'/tool'" "'$FG/g.exe'" >> "$NL"
check '[ "$("$FH" --asked "$NL" cmd.exe)" = no ] && [ "$("$FH" --asked "$NL" cmd.exe "2026-11-23 20:56:05")" = yes ] && [ "$("$FH" --asked "$NL" cmd.exe "2026-11-23 20:56:07")" = yes ]' "a game started through a launch option's own script asks too: its line is the one written when the script started"
check '[ "$("$FH" --asked "$NL" cmd.exe "2026-11-23 20:41:01")" = no ] && [ "$("$FH" --asked "$NL" cmd.exe "2026-11-23 20:41:30")" = no ]' "and one started that way without the variable does not, whatever a later launch asks"
printf '2026-11-23 21:10:00 [notproton] info [launch] handed to /bin/sh -c: MGF_FANS=max NOTE=cmd.exe %s/run waitforexitandrun %s\n' "'/tool'" "'$FG/h.exe'" >> "$NL"
printf '2026-11-23 21:20:00 [notproton] info [launch] handed to /bin/sh -c: "/w/play.sh" %s/run waitforexitandrun %s\n' "'/tool'" "'$FG/i.exe'" >> "$NL"
check '[ "$("$FH" --asked "$NL" cmd.exe)" = yes ] && [ "$("$FH" --asked "$NL" cmd.exe "2026-11-23 21:20:01")" = no ]' "the line of its own time decides over an earlier one that happens to name the program"
check '[ "$("$FH" --asked "$NL" "$FG/d.exe" "2026-11-23 23:00:00")" = yes ] && [ "$("$FH" --asked "$NL" "$FG/e.exe" "2026-11-23 23:00:00")" = no ]' "with no line near the start, the last line naming the program decides, as before"
check '! "$FH" --asked "$NL" cmd.exe "yesterday" >/dev/null 2>&1 && [ "$("$FH" --version)" -ge 4 ]' "a start that is no time is refused, and this helper says version 4 or later"
# Version 5: every game has the fans, and a game opts out with MGF_FANS=0 (the panel's env line, and
# what NotProton's own tools carry too) or NOTPROTON_MGF_FANS=0 (the row's id). =0 wins over =1.
check '[ "$("$FH" --version)" -ge 5 ]' "this helper says version 5, so an installed older one is offered the update"
printf '2026-12-14 10:00:00 [notproton] info [launch] handed to /bin/sh -c: MGF_FANS=0 %s/run waitforexitandrun %s\n' "'/tool'" "'$FG/j.exe'" >> "$NL"
printf '2026-12-14 10:01:00 [notproton] info [launch] handed to /bin/sh -c: NOTPROTON_MGF_FANS=0 %s/run waitforexitandrun %s\n' "'/tool'" "'$FG/k.exe'" >> "$NL"
printf '2026-12-14 10:02:00 [notproton] info [launch] handed to /bin/sh -c: NOTPROTON_MGF_FANS=1 MGF_FANS=max MGF_FANS=0 %s/run waitforexitandrun %s\n' "'/tool'" "'$FG/l.exe'" >> "$NL"
printf '2026-12-14 10:03:00 [notproton] info [launch] handed to /bin/sh -c: NOTPROTON_MGF_FANS=1 MGF_FANS=max %s/run waitforexitandrun %s\n' "'/tool'" "'$FG/m.exe'" >> "$NL"
printf '2026-12-14 10:04:00 [notproton] info [launch] handed to /bin/sh -c: XMGF_FANS=0 MGF_FANS=00 %s/run waitforexitandrun %s\n' "'/tool'" "'$FG/n.exe'" >> "$NL"
check '[ "$("$FH" --opted-out "$NL" "$FG/j.exe")" = yes ] && [ "$("$FH" --opted-out "$NL" "$FG/k.exe")" = yes ] && [ "$("$FH" --opted-out "$NL" "$FG/m.exe")" = no ] && [ "$("$FH" --opted-out "$NL" "$FG/n.exe")" = no ] && [ "$("$FH" --opted-out "$NL" "$FG/none.exe")" = no ]' "a game leaves its fans to macOS with MGF_FANS=0 or NOTPROTON_MGF_FANS=0, as a word of its own; one with no line, or asking for them, does not"
check '[ "$("$FH" --opted-out "$NL" "$FG/l.exe")" = yes ] && [ "$("$FH" --asked "$NL" "$FG/l.exe")" = yes ] && [ "$("$FH" --opted-out "$NL" cmd.exe "2026-12-14 10:02:01")" = yes ] && [ "$("$FH" --opted-out "$NL" cmd.exe "2026-12-14 10:03:01")" = no ]' "=0 wins over =1 and max on the same line, and the line of the launch's own time decides"
# A recomp: nsr_proton's run becomes the port's app, so the helper knows its process by
# games.conf, and its line by the tool it hands the launch to and the time.
GC="$T/nsr-games.conf"
printf '# appid\tapp executable\texe glob\n1222140\t/Apps/Detroit Become Human.app/Contents/MacOS/DetroitBecomeHuman\tDetroitBecomeHuman.exe\t\tyes\tDetroit\n387290\t/Apps/OriDE.app/Contents/MacOS/oride\toriDE*.exe\n' > "$GC"
check '[ "$("$FH" --recomp "$GC" "/Apps/Detroit Become Human.app/Contents/MacOS/DetroitBecomeHuman")" = DetroitBecomeHuman.exe ] && [ "$("$FH" --recomp "$GC" "/Apps/OriDE.app/Contents/MacOS/oride")" = "oriDE*.exe" ] && [ "$("$FH" --recomp "$GC" "/Apps/OriDE.app/Contents/MacOS/orid")" = no ] && [ "$("$FH" --recomp "$GC" "# appid")" = no ] && [ "$("$FH" --recomp "$T/none.conf" "/Apps/OriDE.app/Contents/MacOS/oride")" = no ]' "a recomp's process is one whose program games.conf lists, the last column or not"
printf '2026-12-09 12:00:00 [notproton] info [launch] handed to /bin/sh -c: MGF_FANS=max %s/run waitforexitandrun  %s\n' "'/Users/u/Library/Application Support/Steam/compatibilitytools.d/nsr_proton/.'" "'/lib/Detroit/DetroitBecomeHuman.exe'" >> "$NL"
printf '2026-12-09 12:30:00 [notproton] info [launch] handed to /bin/sh -c: NOTPROTON_OPUS_VP9=1 %s/run waitforexitandrun  %s\n' "'/Users/u/Library/Application Support/Steam/compatibilitytools.d/nsr_proton/.'" "'/lib/OriDE/oriDE.exe'" >> "$NL"
check '[ "$("$FH" --asked-recomp "$NL" DetroitBecomeHuman.exe "2026-12-09 12:00:01")" = yes ] && [ "$("$FH" --asked-recomp "$NL" "detroit*.EXE" "2026-12-09 12:00:01")" = yes ] && [ "$("$FH" --asked-recomp "$NL" "oriDE*.exe" "2026-12-09 12:30:01")" = no ]' "a recomp asks with the panel's MGF_FANS=max on its launch line, its program matched as nsr_proton matches it, and one launched without it does not"
check '[ "$("$FH" --asked-recomp "$NL" "oriDE*.exe" "2026-12-09 12:00:01")" = no ] && [ "$("$FH" --asked-recomp "$NL" DetroitBecomeHuman.exe "2026-12-09 18:00:00")" = no ]' "another game's line does not speak for a recomp, nor does an old one: a port opened from the Finder asks nothing"
printf '2026-12-14 11:00:00 [notproton] info [launch] handed to /bin/sh -c: MGF_FANS=0 %s/run waitforexitandrun  %s\n' "'/Users/u/Library/Application Support/Steam/compatibilitytools.d/nsr_proton/.'" "'/lib/Detroit/DetroitBecomeHuman.exe'" >> "$NL"
check '[ "$("$FH" --opted-out-recomp "$NL" DetroitBecomeHuman.exe "2026-12-14 11:00:01")" = yes ] && [ "$("$FH" --opted-out-recomp "$NL" DetroitBecomeHuman.exe "2026-12-09 12:00:01")" = no ] && [ "$("$FH" --opted-out-recomp "$NL" DetroitBecomeHuman.exe "2026-12-14 18:00:00")" = no ]' "a recomp opts out with the panel's MGF_FANS=0 on its own launch line; one opened from the Finder has no line and does not"
mkdir -p "$T/odd"; ln -sf /dev/zero "$T/odd/zero.conf"; mkfifo "$T/odd/fifo.conf"
check '[ "$(/usr/bin/perl -e "alarm 5; exec @ARGV" "$FH" --recomp "$T/odd/zero.conf" /x)" = no ] && [ "$(/usr/bin/perl -e "alarm 5; exec @ARGV" "$FH" --recomp "$T/odd/fifo.conf" /x)" = no ] && [ "$(/usr/bin/perl -e "alarm 5; exec @ARGV" "$FH" --asked-recomp "$T/odd/fifo.conf" x.exe "2026-12-09 12:00:01")" = no ]' "a games.conf or log that is no plain file is not read, and does not stop the helper"
# The daemon itself, one round at a time (--once), on the fake SMC and with a home of the test's
# (MGF_FANS_HOME): only a tool under it counts, so a game being played on this Mac is never seen.
FS="$MGF_FANS_FAKE_SMC"
FHOME="$(cd "$T" && pwd -P)/fanhome"
FTOOL="$FHOME/Library/Application Support/Steam/compatibilitytools.d/NotProton"
FLOG="$FHOME/Library/Application Support/notproton/notproton.log"
mkdir -p "$FTOOL" "$(dirname "$FLOG")" "$FHOME/games"; : > "$FLOG"
smc() { printf "$1" > "$FS"; rm -f "$FS.writes" "$FS.forced" "$FS.refused"; }
smc2() { smc 'FNum ui8 2\nF0Md ui8 0 locked\nF1Md ui8 0 locked\nF0Mx flt 5777\nF1Mx flt 5777\nF0Tg flt 0\nF1Tg flt 0\nFtst ui8 0\n'; }
once() { MGF_FANS_HOME="$FHOME" "$FH" --once 2>&1; }
# A game as Steam starts it through a compatibility tool: NotProton's launch line, with the variables
# given, and the run script, waiting.
playing() {
  printf '%s [notproton] info [launch] handed to /bin/sh -c: %s %s/run waitforexitandrun %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "${2:-}" "'$FTOOL'" "'$FHOME/games/$1'" >> "$FLOG"
  /bin/bash -c 'sleep 60; :' "$FTOOL/run" waitforexitandrun "$FHOME/games/$1" & FPID=$!
  for _ in 1 2 3 4 5 6 7 8 9 10; do ps -o args= -p "$FPID" | /usr/bin/grep -q waitforexitandrun && break; sleep 0.1; done; }
# Only the test's own processes are stopped: the script, then what it was waiting for.
closed() { local kids; kids="$(pgrep -P "$FPID" || true)"; kill "$FPID" 2>/dev/null || true; wait "$FPID" 2>/dev/null || true
  [ -z "$kids" ] || kill $kids 2>/dev/null || true; }
smc2
check 'out="$(once)"; [ -z "$out" ] && [ ! -e "$FS.writes" ]' "with no game running the daemon writes nothing"
playing "Fan Game/game.exe"
check 'out="$(once)"; has "$out" "a game is running: full speed on" && /usr/bin/grep -q "^F0Md ui8 1" "$FS" && /usr/bin/grep -q "^F1Md ui8 1" "$FS" && /usr/bin/grep -qx "F0Tg flt 5777" "$FS" && /usr/bin/grep -qx "F1Tg flt 5777" "$FS" && [ -e "$FS.forced" ]' "every game NotProton runs has the fans at full speed, with nothing in its launch line: each fan forced to its maximum"
/usr/bin/sed -i '' 's/^F0Md ui8 1/F0Md ui8 0/' "$FS"
check 'out="$(once)"; has "$out" "the forced mode was taken back; setting it again" && /usr/bin/grep -q "^F0Md ui8 1" "$FS"' "a forced mode macOS took back is set again"
closed
check 'out="$(once)"; has "$out" "no game wants full speed: automatic" && /usr/bin/grep -q "^F0Md ui8 0" "$FS" && /usr/bin/grep -q "^F1Md ui8 0" "$FS" && /usr/bin/grep -qx "Ftst ui8 0" "$FS" && [ ! -e "$FS.forced" ]' "when it closes, the fans go back to automatic and Ftst to 0"
smc2
playing "Quiet Game/quiet.exe" "NOTPROTON_MGF_FANS=1 MGF_FANS=0"
check 'out="$(once)"; [ -z "$out" ] && [ ! -e "$FS.writes" ]' "a game whose launch line leaves its fans to macOS is left alone, NOTPROTON_MGF_FANS=1 beside MGF_FANS=0 included"
closed
# A recomp: its own app, listed in nsr_proton's games.conf, opened from the Finder with no launch line.
FPORT="$FHOME/Apps/Port.app/Contents/MacOS/port"; mkdir -p "$(dirname "$FPORT")" "$FHOME/Library/Application Support/Steam/compatibilitytools.d/nsr_proton"
printf '#include <unistd.h>\nint main(void) { sleep(60); return 0; }\n' | clang -x c -o "$FPORT" - 2>/dev/null
printf '387290\t%s\tport*.exe\n' "$FPORT" > "$FHOME/Library/Application Support/Steam/compatibilitytools.d/nsr_proton/games.conf"
"$FPORT" & RPID=$!; sleep 0.3
check 'out="$(once)"; has "$out" "a game is running: full speed on" && /usr/bin/grep -q "^F0Md ui8 1" "$FS"' "a recomp in games.conf has the fans at full speed too, also opened from the Finder"
kill "$RPID" 2>/dev/null; wait "$RPID" 2>/dev/null || true
check 'out="$(once)"; has "$out" "no game wants full speed: automatic"' "and back to automatic when it closes"
smc2
printf '%s [notproton] info [launch] handed to /bin/sh -c: MGF_FANS=0 %s/run waitforexitandrun  %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "'$FHOME/Library/Application Support/Steam/compatibilitytools.d/nsr_proton/.'" "'/lib/Port/port_x64.exe'" >> "$FLOG"
"$FPORT" & RPID=$!; sleep 0.3
check 'out="$(once)"; [ -z "$out" ] && [ ! -e "$FS.writes" ]' "a recomp whose own launch line has MGF_FANS=0 is left to macOS"
kill "$RPID" 2>/dev/null; wait "$RPID" 2>/dev/null || true
# One fan: only fan 0's keys are written.
smc 'FNum ui8 1\nF0Md ui8 0\nF0Mx flt 6000\nF0Tg flt 0\nFtst ui8 0\n'
playing "Fan Game/game.exe"
check 'out="$(once)"; has "$out" "full speed on" && [ "$(cat "$FS.writes")" = "$(printf "F0Md 1\nF0Tg 6000")" ]' "on a Mac with one fan only F0Md and F0Tg are written"
# A Mac whose SMC names the mode F<i>md, as Stats reads it where F0md exists.
smc 'FNum ui8 2\nF0md ui8 0\nF1md ui8 0\nF0Mx flt 5777\nF1Mx flt 5777\nF0Tg flt 0\nF1Tg flt 0\n'
check '[ "$("$FH" --fans)" = "fans: 2, mode key: md" ] && out="$(once)" && has "$out" "full speed on" && /usr/bin/grep -qx "F0md ui8 1" "$FS" && /usr/bin/grep -qx "F1md ui8 1" "$FS" && out="$(once)" && ! has "$out" "taken back"' "a lowercase mode key (F0md) is found and used, and its forced mode is not read as taken back"
closed
check 'out="$(once)"; has "$out" "no game wants full speed: automatic" && /usr/bin/grep -qx "F0md ui8 0" "$FS" && /usr/bin/grep -qx "F1md ui8 0" "$FS" && [ ! -e "$FS.forced" ]' "and when the game closes, the fans go back to automatic through the same lowercase key"
# A game with no NotProton log at all (deleted, or not written yet) has the fans too.
rm -f "$FLOG"; smc2
playing "Fan Game/game.exe"; rm -f "$FLOG"
check 'out="$(once)"; has "$out" "a game is running: full speed on" && [ -e "$FS.forced" ]' "a game counts when there is no NotProton log at all"
closed; once >/dev/null; : > "$FLOG"
playing "Fan Game/game.exe"
# One fan refuses its forced mode: the one forced before goes back to automatic, and Ftst to 0.
smc 'FNum ui8 2\nF0Md ui8 0 locked\nF1Md ui8 0 refuse\nF0Mx flt 5777\nF1Mx flt 5777\nF0Tg flt 0\nF1Tg flt 0\nFtst ui8 0\n'
check 'out="$(once)"; has "$out" "fan 1: the forced mode was refused" && has "$out" "every fan back to automatic" && has "$out" "full speed REFUSED" && has "$out" "the fans are left to macOS until no game runs" && /usr/bin/grep -qx "F0Md 1" "$FS.writes" && ! /usr/bin/grep -q "Tg " "$FS.writes" && /usr/bin/grep -q "^F0Md ui8 0" "$FS" && /usr/bin/grep -qx "Ftst ui8 0" "$FS" && [ ! -e "$FS.forced" ]' "when one fan refuses, no fan is left forced, no target was raised meanwhile, and Ftst goes back to 0"
check 'rm -f "$FS.writes"; out="$(once)"; [ -z "$out" ] && [ ! -e "$FS.writes" ]' "and the fans are not tried again while the game runs, so they are not raised and dropped over and over"
closed
check 'out="$(once)"; [ -z "$out" ] && [ ! -e "$FS.refused" ] && [ ! -e "$FS.writes" ]' "once no game runs the refusal is forgotten"
playing "Fan Game/game.exe"
check 'out="$(once)"; has "$out" "full speed REFUSED"' "and the next game tries again"
# No fans, as on a MacBook Air: FNum 0, or no FNum at all.
smc 'FNum ui8 0\n'; touch "$FS.forced"
check 'out="$(once)"; has "$out" "no fans: nothing to do" && ! has "$out" "taken back" && ! has "$out" "full speed" && [ ! -e "$FS.writes" ] && [ "$("$FH" --fans)" = "fans: 0, mode key: Md" ]' "on a Mac with no fans (FNum 0) a running game writes nothing, and a mark left from before is not read as taken back"
smc ''
check 'out="$(once)"; has "$out" "no fans: nothing to do" && [ ! -e "$FS.writes" ] && [ ! -e "$FS.forced" ]' "nor with no FNum at all"
closed
mkdir -p "$T/nofansroot/Library/PrivilegedHelperTools" "$T/nofansroot/Library/LaunchDaemons"
check 'out="$(MGF_FANS_PREFIX="$T/nofansroot" "$FH" --install 2>&1)"; rc=$?; [ "$rc" = 3 ] && has "$out" "this Mac has no fans" && [ ! -e "$T/nofansroot/Library/PrivilegedHelperTools/io.github.macgamefix.fans" ]' "the helper will not install on a Mac with no fans (exit 3)"
check '[ "$("$BIN" --fans-state)" = nofans ] && [ "$("$BIN" --fans-row-keep)" = "fans row: removed, this Mac has no fans" ] && [ ! -e "$FROW" ] && [ "$("$BIN" --fans-row-keep)" = "fans row: nothing to do" ] && [ ! -e "$FROW" ]' "the app reads a Mac with no fans as nofans, and writes no fans row there (one left there is taken away)"
check 'out="$("$BIN" --fans-install 2>&1)"; has "$out" "this Mac has no fans" && [ "$("$BIN" --fans-state)" = nofans ]' "and installing there says why it cannot"
smc2
printf '[MGF_FANS]\nlabel = Fans at full speed\non = max\n' > "$SUPPORT/notproton/plugins/mgf-fans.conf"
check '[ "$("$BIN" --fans-row-keep)" = "fans row: written" ] && has "$(cat "$SUPPORT/notproton/plugins/mgf-fans.conf")" "[NOTPROTON_MGF_FANS]" && [ "$("$BIN" --fans-row-keep)" = "fans row: nothing to do" ]' "the row an earlier MacGameFix wrote is rewritten once while the helper is in place"
"$BIN" --fans-remove >/dev/null 2>&1
check '[ ! -e "$FR/Library/PrivilegedHelperTools/io.github.macgamefix.fans" ] && [ ! -e "$FR/Library/LaunchDaemons/io.github.macgamefix.fans.plist" ] && [ ! -e "$SUPPORT/notproton/plugins/mgf-fans.conf" ] && [ "$("$BIN" --fans-state)" = absent ]' "removing takes the helper, its LaunchDaemon and the row away"
unset MACGAMEFIX_FANS_PREFIX
smc2

echo "== A program run in a game's NotProton prefix"
PL="$T/prefixlib/steamapps"; PAPP=4242; PROOT="$PL/compatdata/$PAPP"; PPFX="$PROOT/pfx"
mkdir -p "$PPFX/drive_c/windows/system32" "$PL/common/ModGame/Mods"
# A PE ntdll.dll of the machine given (8664 x86_64, aa64 arm64): MZ, e_lfanew = 0x40, PE\0\0 and the machine.
mkpe() { { printf 'MZ'; head -c 58 /dev/zero; printf '\x40\x00\x00\x00PE\x00\x00'; printf "\\x${1#??}\\x${1%??}"; } > "$2"; }
mkpe 8664 "$PPFX/drive_c/windows/system32/ntdll.dll"
PSTEAM="$MACGAMEFIX_HOME/Library/Application Support/Steam"
mkdir -p "$PSTEAM/config"
PRUN="$SUPPORT/notproton/runners"
PREC="$T/prefix-ran.txt"
# A runner whose loader only writes down what it was given, for each flavour.
mkrunner() {
  local cx="$PRUN/crossover-$1/CrossOver"
  mkdir -p "$cx/bin" "$cx/lib/wine/x86_64-unix" "$cx/lib/wine/aarch64-unix/wine.app/Contents/MacOS"
  for l in "$cx/lib/wine/x86_64-unix/wine" "$cx/lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine"; do
    printf '#!/bin/sh\nprintf "%%s\\n" "loader=$0" "pwd=$(pwd -P)" "args=$*" "WINEPREFIX=$WINEPREFIX" "WINESERVER=$WINESERVER" "WINEMSYNC=$WINEMSYNC" "CX_ROOT=$CX_ROOT" > "%s"\n' "$PREC" > "$l"
    chmod +x "$l"
  done
  printf '#!/bin/sh\n' > "$cx/bin/wineserver"; printf '#!/bin/sh\n' > "$cx/bin/wineserver-arm64"
  chmod +x "$cx/bin/wineserver" "$cx/bin/wineserver-arm64"
}
mkrunner 26.3.0.39832; mkrunner 27.0.0.41303-fex
mktool() { mkdir -p "$PSTEAM/compatibilitytools.d/$1"; printf '%s\n' "$2" > "$PSTEAM/compatibilitytools.d/$1/build"; printf '%s\n' "$3" > "$PSTEAM/compatibilitytools.d/$1/flavor"; }
mktool notproton-26.3 26.3.0.39832 rosetta; mktool notproton-fex-41303 27.0.0.41303-fex fex
mkmap() { printf '"InstallConfigStore"\n{\n\t"Software"\n\t{\n\t\t"Valve"\n\t\t{\n\t\t\t"Steam"\n\t\t\t{\n\t\t\t\t"CompatToolMapping"\n\t\t\t\t{\n%s\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n}\n' "$1" > "$PSTEAM/config/config.vdf"; }
maprow() { printf '\t\t\t\t\t"%s"\n\t\t\t\t\t{\n\t\t\t\t\t\t"name"\t\t"%s"\n\t\t\t\t\t\t"config"\t\t""\n\t\t\t\t\t\t"priority"\t\t"250"\n\t\t\t\t\t}\n' "$1" "$2"; }
PEXE="$PL/common/ModGame/Mods/Mod Setup.exe"; printf 'MZ' > "$PEXE"
waitrec() { for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do [ -s "$PREC" ] && return 0; sleep 0.25; done; return 1; }

mkmap "$(maprow 0 notproton-26.3; maprow $PAPP notproton-fex-41303)"
check 'has "$("$BIN" --prefix-target "$PPFX")" "27.0.0.41303-fex | fex | $PRUN/crossover-27.0.0.41303-fex/CrossOver/lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine | $PRUN/crossover-27.0.0.41303-fex/CrossOver/bin/wineserver-arm64 | notproton-fex-41303"' "the game's own Steam tool names the runner and the flavour: FEX's loader and wineserver"
mkmap "$(maprow 0 notproton-26.3)"
check 'has "$("$BIN" --prefix-target "$PPFX")" "26.3.0.39832 | rosetta | $PRUN/crossover-26.3.0.39832/CrossOver/lib/wine/x86_64-unix/wine | $PRUN/crossover-26.3.0.39832/CrossOver/bin/wineserver | notproton-26.3"' "a game with no tool of its own gets Steam's default one, with Rosetta's loader"
mkmap ""
check 'has "$("$BIN" --prefix-target "$PPFX")" "refused | MacGameFix cannot tell which NotProton runner"' "with no tool and no record of the prefix's build, it refuses"
printf '27.0.0.41303-fex\nCrossOver 2026 - Rosetta\n' > "$PROOT/notproton-build"
check 'has "$("$BIN" --prefix-target "$PPFX")" "27.0.0.41303-fex | rosetta | $PRUN/crossover-27.0.0.41303-fex/CrossOver/lib/wine/x86_64-unix/wine" && has "$("$BIN" --prefix-target "$PPFX")" "| record"' "else the build NotProton recorded in the prefix, in the flavour of the prefix's ntdll (x86_64: Rosetta)"
mkpe aa64 "$PPFX/drive_c/windows/system32/ntdll.dll"
check 'has "$("$BIN" --prefix-target "$PPFX")" "27.0.0.41303-fex | fex |"' "an arm64 ntdll is FEX's"
mkpe 8664 "$PPFX/drive_c/windows/system32/ntdll.dll"
printf '27.0.0.40000-fex\n' > "$PROOT/notproton-build"
check 'has "$("$BIN" --prefix-target "$PPFX")" "refused | The game'"'"'s runner (CrossOver build 27.0.0.40000-fex) is not in NotProton'"'"'s runners"' "a runner NotProton no longer has is named, and nothing runs"

mkmap "$(maprow $PAPP notproton-26.3)"
printf '1\n' > "$PROOT/notproton-msync"
rm -f "$PREC"
OUT="$("$BIN" --prefix-run "$PPFX" "$PEXE" --remember "key-modgame" || true)"
waitrec || true
R="$(cat "$PREC" 2>/dev/null)"
check 'has "$OUT" "Started Mod Setup.exe in the game'"'"'s prefix, with CrossOver 26.3.0.39832 (Rosetta)" && has "$R" "args=$PEXE" && has "$R" "pwd=$(cd "$PL/common/ModGame/Mods" && pwd -P)" && has "$R" "WINEPREFIX=$PPFX"' "the program starts with the game's loader, in its own folder and the game's prefix"
check 'has "$R" "WINESERVER=$PRUN/crossover-26.3.0.39832/CrossOver/bin/wineserver" && has "$R" "WINEMSYNC=1" && has "$R" "CX_ROOT=$PRUN/crossover-26.3.0.39832/CrossOver"' "with NotProton's environment: its wineserver, CX_ROOT, and the prefix's msync choice"
check '[ "$("$BIN" --prefix-last key-modgame)" = "$PEXE" ] && has "$(cat "$SUPPORT/MacGameFix/prefix-runs/$PAPP.log")" "$PEXE"' "the program is remembered for the game, and the run has a log of its own"
PMSI="$PL/common/ModGame/Mods/pack.msi"; printf 'x' > "$PMSI"; rm -f "$PREC"
"$BIN" --prefix-run "$PPFX" "$PMSI" >/dev/null || true; waitrec || true
check 'has "$(cat "$PREC")" "args=msiexec /i $PMSI"' "an msi goes through msiexec /i, as NotProton runs it"
PTXT="$PL/common/ModGame/Mods/readme.txt"; printf 'x' > "$PTXT"
check 'has "$("$BIN" --prefix-run "$PPFX" "$PTXT")" "refused | readme.txt is not a Windows program"' "a file that is not a program is refused"

# In use: NotProton's lock held, then a wineserver of this prefix with its socket folder open.
rm -f "$PREC"
/usr/bin/python3 -c 'import fcntl,sys,time; f=open(sys.argv[1],"w"); fcntl.flock(f,fcntl.LOCK_EX); open(sys.argv[2],"w").close(); time.sleep(30)' "$PROOT/.notproton-prefix.lock" "$T/locked" &
LOCK_PID=$!
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do [ -e "$T/locked" ] && break; sleep 0.25; done
check 'has "$("$BIN" --prefix-run "$PPFX" "$PEXE")" "refused | NotProton is setting the game'"'"'s prefix up" && [ ! -e "$PREC" ]' "while NotProton holds the prefix's lock, nothing starts"
kill "$LOCK_PID" 2>/dev/null; wait "$LOCK_PID" 2>/dev/null || true
export MACGAMEFIX_WINE_SERVER_ROOT="$T/wineservers"
read -r PDEV PINO <<<"$(stat -f '%d %i' "$PPFX")"
PSRV="$MACGAMEFIX_WINE_SERVER_ROOT/server-$(printf '%x' "$PDEV")-$(printf '%x' "$PINO")"
mkdir -p "$PSRV"; : > "$PSRV/socket"
sleep 30 < "$PSRV/socket" &
SRV_PID=$!
sleep 0.5
check 'has "$("$BIN" --prefix-run "$PPFX" "$PEXE")" "refused | The game, or another program, is running in this prefix" && [ ! -e "$PREC" ]' "while anything runs in the prefix (its wineserver's folder is open), nothing starts"
kill "$SRV_PID" 2>/dev/null; wait "$SRV_PID" 2>/dev/null || true
"$BIN" --prefix-run "$PPFX" "$PEXE" >/dev/null || true; waitrec || true
check '[ -s "$PREC" ]' "once the game has quit and its wineserver has gone, it runs"
unset MACGAMEFIX_WINE_SERVER_ROOT
rm -f "$PSTEAM/config/config.vdf"; rmdir "$PSTEAM/config" 2>/dev/null || true
rm -rf "$PSTEAM/compatibilitytools.d" "$PRUN/crossover-26.3.0.39832" "$PRUN/crossover-27.0.0.41303-fex"
echo "== NotProton's processors row, made for this Mac"
NPP="$SUPPORT/notproton/plugins"; NPR="$NPP/mgf-ncpu.conf"; CT="$MACGAMEFIX_HOME/Library/Application Support/Steam/compatibilitytools.d"
rm -f "$NPR"
check '[ "$(MACGAMEFIX_CPUS=16,12 "$BIN" --cpu-row-keep)" = "processors row: written for 16 processors" ]' "the row is written where NotProton is"
R=$(cat "$NPR")
check 'has "$R" "[NOTPROTON_ENV_WINENCPU]" && has "$R" "type = choice" && has "$R" "default = 0" && has "$R" "choice = 0 = All (16)"' "every game sees All by default, and picking All clears a game's option"
check 'has "$R" "choice = 12 = 12 (performance cores)" && has "$R" "choice = 14" && ! /usr/bin/grep -Eq "^choice = (1[6-9]|[2-9][0-9])" "$NPR"' "it offers only counts below this Mac's, and names the performance cores"
check '! has "$R" "group = " && has "$R" "label = CPU cores (MacGameFix)"' "without a NotProton that knows groups, no group line (an older one refuses the row), and the label says whose row it is"
check '[ "$(MACGAMEFIX_CPUS=16,12 "$BIN" --cpu-row-keep)" = "processors row: nothing to do" ]' "a row already right is left as it is"
mkdir -p "$CT/notproton-a" "$CT/notproton-b"
printf '      split("label description section on off type choice default apps patch variants group improves needed_for", f, " ")\n' > "$CT/notproton-a/run"
printf '      split("label description section on off type choice default apps patch variants", f, " ")\n' > "$CT/notproton-b/run"
MACGAMEFIX_CPUS=16,12 "$BIN" --cpu-row-keep >/dev/null
check '! has "$(cat "$NPR")" "group = "' "one NotProton in Steam that does not know groups keeps the group out"
rm -rf "$CT/notproton-b"
MACGAMEFIX_CPUS=16,12 "$BIN" --cpu-row-keep >/dev/null
check 'has "$(cat "$NPR")" "group = MacGameFix / Performance" && [ "$(/usr/bin/grep -c MacGameFix "$NPR")" = 1 ]' "with every NotProton knowing groups, the row goes in MacGameFix / Performance and names MacGameFix there alone"
mkdir -p "$CT/notproton-gone"; : > "$CT/notproton-gone/run.backup"
MACGAMEFIX_CPUS=16,12 "$BIN" --cpu-row-keep >/dev/null
check 'has "$(cat "$NPR")" "group = MacGameFix / Performance"' "a notproton folder with no run script (a tool NotProton emptied) has no say"
rm -rf "$CT/notproton-gone"
MACGAMEFIX_CPUS=10,4 "$BIN" --cpu-row-keep >/dev/null
check 'has "$(cat "$NPR")" "choice = 0 = All (10)" && has "$(cat "$NPR")" "choice = 4 = 4 (performance cores)" && has "$(cat "$NPR")" "choice = 8" && ! /usr/bin/grep -Eq "^choice = (1[0-9])" "$NPR"' "a Mac with 10 is offered All, 4, 6 and 8"
MACGAMEFIX_CPUS=32,24 "$BIN" --cpu-row-keep >/dev/null
check '[ "$(/usr/bin/grep -c "^choice = " "$NPR")" -le 16 ] && has "$(cat "$NPR")" "choice = 24 = 24 (performance cores)" && ! has "$(cat "$NPR")" "choice = 32"' "a Mac with 32 stays within NotProton's 16 values"
cp "$NPR" "$T/ncpu-before"
printf '[NOTPROTON_ENV_WINENCPU]\nlabel = Theirs\ntype = choice\nchoice = 4\n' > "$NPP/someone-else.conf"
check 'has "$(MACGAMEFIX_CPUS=16,12 "$BIN" --cpu-row-keep)" "another plugin file has NOTPROTON_ENV_WINENCPU" && cmp -s "$NPR" "$T/ncpu-before"' "an id another file declares is left alone (NotProton would show neither)"
rm -f "$NPP/someone-else.conf" "$NPR"
for i in $(seq 1 32); do printf '[NOTPROTON_FULL_%s]\nlabel = Row %s\n' "$i" "$i"; done > "$NPP/full.conf"
check 'has "$(MGVF_NOTPROTON_VERSION=1.2.9 MACGAMEFIX_CPUS=16,12 "$BIN" --cpu-row-keep)" "32 rows are taken" && [ ! -e "$NPR" ]' "with the 32 rows of a NotProton before 1.3.0 taken, it adds none"
check 'MGVF_NOTPROTON_VERSION=1.3.1 MACGAMEFIX_CPUS=16,12 "$BIN" --cpu-row-keep >/dev/null && [ -f "$NPR" ]' "NotProton 1.3.0 reads 512 rows: with 32 there, the row is added"
rm -f "$NPR"
rm -f "$NPP/full.conf"
echo "== NotProton's frame rate cap, ray tracing and NVIDIA driver rows"
NPF="$NPP/mgf-fps.conf"; NPD="$NPP/mgf-dxr.conf"; NPV="$NPP/mgf-nvidia-driver.conf"
rm -f "$NPF" "$NPD" "$NPV"
OUT=$(MACGAMEFIX_CPUS=16,12 MACGAMEFIX_DISPLAY=120,240 "$BIN" --rows-keep)
check 'has "$OUT" "frame rate cap row: written for a 120 Hz display" && has "$OUT" "ray tracing row: written"' "the agent's rows for every game are written beside the processors row"
NPH1="$NPP/mgf-recomp-hud.conf"; NPH2="$NPP/mgf-recomp-hud-elements.conf"
HFULL="device,rosetta,layersize,layerscale,refreshrate,memory,thermal,gamemode,fps,frameinterval,gputime,presentdelay,metalcpu,shaders,disk,frameintervalgraph,gputimeline"
check 'has "$OUT" "recomp Metal HUD row: written" && has "$OUT" "recomp Metal HUD contents row: written" && has "$(cat "$NPH1")" "[NOTPROTON_ENV_MTL_HUD_ENABLED]" && has "$(cat "$NPH1")" "default = 1" && has "$(cat "$NPH1")" "choice = 0 = Off" && has "$(cat "$NPH1")" "group = MacGameFix / Recomp"' "the recomps' Metal HUD row is written for every game, on by default"
check 'has "$(cat "$NPH2")" "default = $HFULL" && has "$(cat "$NPH2")" "choice = $HFULL = Everything" && has "$(cat "$NPH2")" "choice = default = Metal'"'"'s own set" && [ "$(/usr/bin/grep -c "^tools = " "$NPH1" "$NPH2" | /usr/bin/grep -c ":1$")" = 2 ] && /usr/bin/grep -qx "tools = nsr_proton" "$NPH1" && /usr/bin/grep -qx "tools = nsr_proton" "$NPH2"' "its contents default to every element the runtime shows, and both rows are for the NSR tool alone"
check '! /usr/bin/grep -Eq "^(improves|needed_for|section)" "$NPH1" "$NPH2"' "the HUD rows name no game and stay out of the developer section"
# A recomp's shader cache (the user, 2026-12-09: the Metal HUD, the fans and the shaders): on by
# default, Off writes RT_METAL_CACHE=0 for the port's runtime, and only for the NSR tool.
NPSC="$NPP/mgf-recomp-shaders.conf"
check 'has "$OUT" "recomp shader cache row: written" && has "$(cat "$NPSC")" "[NOTPROTON_ENV_RT_METAL_CACHE]" && has "$(cat "$NPSC")" "default = 1" && has "$(cat "$NPSC")" "choice = 0 = Off" && has "$(cat "$NPSC")" "group = MacGameFix / Recomp" && [ "$(/usr/bin/grep -c "^tools = " "$NPSC")" = 1 ] && /usr/bin/grep -qx "tools = nsr_proton" "$NPSC" && ! /usr/bin/grep -Eq "^(improves|needed_for|section)" "$NPSC"' "the recomps' shader cache row is written for every game, on by default, for the NSR tool alone"
check '[ -z "$(MACGAMEFIX_CPUS=16,12 MACGAMEFIX_DISPLAY=120,240 "$BIN" --rows-keep | /usr/bin/grep "recomp shader cache")" ]' "and is left alone once it is right"
F=$(cat "$NPF")
check 'has "$F" "[NOTPROTON_ENV_D3DM_MAX_FPS]" && has "$F" "default = 0" && has "$F" "choice = 0 = No limit (120 Hz)" && has "$F" "group = MacGameFix / Performance"' "every game is unlimited by default, and picking No limit clears a game's cap"
check 'has "$F" "choice = 70 = 60 fps" && has "$F" "choice = 100 = 80 fps" && has "$F" "choice = 54 = 48 fps" && has "$F" "choice = 44 = 40 fps" && has "$F" "choice = 32 = 30 fps"' "each rate writes the cap halfway to the next faster step: 60 fps writes 70, as measured"
check '! has "$F" "120 fps" && ! has "$F" "34 fps" && ! has "$F" "27 fps"' "no rate the display's fastest, and no step that is not a whole rate"
check 'has "$F" "tools = notproton-fex*" && has "$F" "tools = notproton-preview*" && ! has "$F" "notproton-2"' "only for the Preview tools, which run D3DMetal 4 (D3DMetal 3 has no cap)"
MACGAMEFIX_DISPLAY=60,0 "$BIN" --rows-keep >/dev/null
check 'has "$(cat "$NPF")" "choice = 0 = No limit (60 Hz)" && has "$(cat "$NPF")" "choice = 45 = 30 fps" && [ "$(/usr/bin/grep -c "^choice = " "$NPF")" = 2 ]' "a 60 Hz display with fixed steps is offered No limit and 30"
check 'has "$(MACGAMEFIX_DISPLAY=0,0 "$BIN" --rows-keep)" "frame rate cap row: this Mac'"'"'s display could not be read"' "with no display read, the cap row is not touched"
D=$(cat "$NPD")
check 'has "$D" "[NOTPROTON_MGF_DXR_OFF]" && has "$D" "on = 1" && has "$D" "env = D3DM_SUPPORT_DXR=0" && has "$D" "group = MacGameFix / Graphics" && ! has "$D" "section = dev"' "the ray tracing row, switched on, gives the game D3DM_SUPPORT_DXR=0; a Graphics row for every game, out of the developer section"
V=$(cat "$NPV")
check 'has "$OUT" "NVIDIA driver row: written" && has "$V" "[NOTPROTON_MGF_NVIDIA_DRIVER]" && has "$V" "on = 1" && has "$V" "group = MacGameFix / Graphics" && has "$V" "tools = notproton-fex-rosetta*" && has "$V" "tools = notproton-preview*"' "the NVIDIA driver row is written for every game, for the Rosetta tools it was played on"
check '[ "$(/usr/bin/grep -c "^patch = D3DMetal/x86_64: " "$NPV")" = 2 ] && [ "$(/usr/bin/grep -o "=9f [a-f0-9]*=86 00=01 00 48 b8" "$NPV" | /usr/bin/grep -c .)" = 4 ] && [ "$(/usr/bin/grep -c "72 36 31 36 5f 34 31 | .* 72 35 36 30 5f 38 38$" "$NPV")" = 2 ]' "its two patches write 99999 over D3DMetal's driver version, one form for D3DMetal 4 and one for D3DMetal 3"
check 'has "$D" "improves = 4115450 With DLSS on, the game crashes while a level loads." && has "$D" "improves = 2483190 With ray tracing turned on, the game closes with FHE21 at every start." && has "$V" "improves = 4080220 The game asks you to update your graphics driver every time it starts." && ! has "$D$V" "needed_for"' "a NotProton that reads improves is told the game each row is for: ray tracing off for Phantom Blade Zero, the driver version for EA SPORTS FC 27"
check '! /usr/bin/grep -Eq "^(improves|needed_for)" "$NPF" "$NPR"' "the rows with a type name no game: NotProton refuses the fields there"
MACGAMEFIX_CPUS=16,12 MACGAMEFIX_DISPLAY=120,240 "$BIN" --rows-keep >/dev/null
check '[ "$(MACGAMEFIX_CPUS=16,12 MACGAMEFIX_DISPLAY=120,240 "$BIN" --rows-keep)" = "rows: nothing to do" ]' "rows already right are left as they are"
cp "$CT/notproton-a/run" "$T/run-with-patch"
# A NotProton from before needed_for and improves refuses a row that carries them: it gets the
# rows as they were before the fields.
DXR0="$(printf '%s\n' '[NOTPROTON_MGF_DXR_OFF]' 'label = Ray tracing off' 'group = MacGameFix / Graphics' \
  'description = The game sees no ray tracing. For a game that closes when ray tracing is offered or turned on: Phantom Blade Zero with DLSS on, Forza Horizon 6' 'on = 1' 'env = D3DM_SUPPORT_DXR=0')"
NVD0="$(printf '%s\n' '[NOTPROTON_MGF_NVIDIA_DRIVER]' 'label = NVIDIA driver version' 'group = MacGameFix / Graphics' \
  'description = The game presents a nag about the NVIDIA driver being out of date.' 'on = 1' 'tools = notproton-fex-rosetta*' 'tools = notproton-preview*' \
  'patch = D3DMetal/x86_64: 48 c7 42 04 02=9f e1=86 00=01 00 48 b8 72 36 31 36 5f 34 31 | 48 c7 42 04 2d=9f db=86 00=01 00 48 b8 72 35 36 30 5f 38 38' \
  'patch = D3DMetal/x86_64: c7 01 02=9f e1=86 00=01 00 48 b8 72 36 31 36 5f 34 31 | c7 01 2d=9f db=86 00=01 00 48 b8 72 35 36 30 5f 38 38')"
check '[ "$(/usr/bin/grep -v "^improves = " "$NPD")" = "$DXR0" ] && [ "$(/usr/bin/grep -v "^improves = " "$NPV")" = "$NVD0" ]' "the line is all that the fields add to a row"
printf '      split("label description section on off type choice default apps patch variants group", f, " ")\n' > "$CT/notproton-a/run"
OUT=$(MACGAMEFIX_CPUS=16,12 MACGAMEFIX_DISPLAY=120,240 "$BIN" --rows-keep)
check 'has "$OUT" "ray tracing row: written" && has "$OUT" "NVIDIA driver row: written" && [ "$(cat "$NPD")" = "$DXR0" ] && [ "$(cat "$NPV")" = "$NVD0" ]' "a NotProton that reads neither field gets the rows as they were before the fields"
printf '      split("label description section on off type choice default apps patch variants group improves", f, " ")\n' > "$CT/notproton-a/run"
mkdir -p "$CT/notproton-b"; printf '      split("label description section on off type choice default apps patch variants group", f, " ")\n' > "$CT/notproton-b/run"
MACGAMEFIX_CPUS=16,12 MACGAMEFIX_DISPLAY=120,240 "$BIN" --rows-keep >/dev/null
check '[ "$(cat "$NPD")" = "$DXR0" ] && [ "$(cat "$NPV")" = "$NVD0" ]' "one NotProton in Steam that does not read improves keeps the line out"
rm -rf "$CT/notproton-b"
MACGAMEFIX_CPUS=16,12 MACGAMEFIX_DISPLAY=120,240 "$BIN" --rows-keep >/dev/null
check 'has "$(cat "$NPD")" "improves = 4115450 " && has "$(cat "$NPV")" "improves = 4080220 "' "with every NotProton reading improves, the rows name their games again"
cp "$T/run-with-patch" "$CT/notproton-a/run"
MACGAMEFIX_CPUS=16,12 MACGAMEFIX_DISPLAY=120,240 "$BIN" --rows-keep >/dev/null
printf '      split("label description section on off type choice default apps group", f, " ")\n' > "$CT/notproton-a/run"
check 'has "$(MACGAMEFIX_CPUS=16,12 MACGAMEFIX_DISPLAY=120,240 "$BIN" --rows-keep)" "NVIDIA driver row: taken out, the NotProton in Steam does not read patch" && [ ! -e "$NPV" ]' "a NotProton that does not read patch loses the NVIDIA driver row"
check '[ "$(MACGAMEFIX_CPUS=16,12 MACGAMEFIX_DISPLAY=120,240 "$BIN" --rows-keep)" = "rows: nothing to do" ]' "and is not given it again"
cp "$T/run-with-patch" "$CT/notproton-a/run"
rm -f "$NPF" "$NPD" "$NPV" "$NPR" "$NPH1" "$NPH2"
rm -rf "$CT"
echo "== The NotProton plugins MacGameFix carries"
NPU="$NPP/40-unreal-video.conf"; NPZ="$NPP/50-d3dmetal-freeze.conf"; NPN="$NPP/55-d3dmetal-notifier.conf"; NPT="$NPP/60-red-dead-online.conf"; NPC="$NPP/mgf-controls.conf"; NPH="$NPP/mgf-shaders.conf"
NPLIB="$HERE/MacGameFix.app/Contents/Resources"; NPHOST="$SUPPORT/notproton/plugin-host.dylib"
NPO="$NPP/45-opus-vp9.conf"; NPG="$NPP/mgf-gstreamer"; rm -rf "$NPO" "$NPG"
NPW="$NPP/mgf-utawarerumono.conf"
NPL="$NPP/mgf-aac-loop.conf"
NPA="$NPP/mgf-audio-rate.conf"; NPAV="$SUPPORT/notproton/variants/mgf-audio-rate.conf"; NPAF="$SUPPORT/MacGameFix/audio-rate"; rm -rf "$NPA" "$NPAV" "$NPAF"
NPAV9="$SUPPORT/notproton/variants/mgf-audio-rate-41531.conf"; NPAF9="$SUPPORT/MacGameFix/audio-rate-41531"; rm -rf "$NPAV9" "$NPAF9"
export MACGAMEFIX_CPUS=16,12 MACGAMEFIX_DISPLAY=120,240
rm -f "$NPU" "$NPZ" "$NPN" "$NPT" "$NPC" "$NPH" "$NPW" "$NPL" "$NPP"/d3dmetal-freeze.dylib "$NPP"/d3dmetal-notifier.dylib "$NPP"/tcp-noopt.dylib "$NPP"/mgf-controls.dylib "$NPP"/mgf-shaders.dylib
mkdir -p "$CT/notproton-a"
# NotProton's tools as it lays them out, a runner build and a side each: the DualSense controllers
# row is for those whose build and side passed the controls' checks (controls-checked.json, which
# the app carries: Preview 41303 passed on both sides, 26.3 is left out), not for one not checked yet.
mktools() {
for tool in "notproton-fex-rosetta-41303 27.0.0.41303-fex rosetta" "notproton-fex-41303 27.0.0.41303-fex fex" \
            "notproton-26.3 26.3.0.39832 rosetta" "notproton-fex-rosetta-49999 27.0.0.49999-fex rosetta"; do
  set -- $tool; mkdir -p "$CT/$1"; printf '%s\n' "$2" > "$CT/$1/build"; printf '%s\n' "$3" > "$CT/$1/flavor"
done
}
mktools
printf '      split("label description description_on section on off depends requires inject env overrides stage tools type choice min max step default suffix hide_crossover apps patch variants group improves needed_for", f, " ")\n' > "$CT/notproton-a/run"
printf '      np_feat_log "$np_feat_vk has no variant for this tool, runs without one"\n' >> "$CT/notproton-a/run"
check '[ -f "$NPLIB/d3dmetal-freeze.dylib" ] && [ -f "$NPLIB/d3dmetal-notifier.dylib" ] && [ -f "$NPLIB/tcp-noopt.dylib" ] && has "$(lipo -archs "$NPLIB/tcp-noopt.dylib")" arm64 && has "$(lipo -archs "$NPLIB/tcp-noopt.dylib")" x86_64 && has "$(lipo -archs "$NPLIB/mgf-controls.dylib")" arm64 && has "$(lipo -archs "$NPLIB/mgf-controls.dylib")" x86_64 && has "$(lipo -archs "$NPLIB/mgf-shaders.dylib")" arm64 && has "$(lipo -archs "$NPLIB/mgf-shaders.dylib")" x86_64' "the app carries the five libraries, for both architectures"
# Nothing goes into NotProton until the player installs, and an install wants Steam and NotProton
# closed. MGVF_STEAM_RUNNING and MGVF_NOTPROTON_RUNNING answer for the Steam of the Mac the tests run on.
export MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1
NPNOTE="$SUPPORT/MacGameFix/notproton-plugins.installed"; rm -f "$NPNOTE"
"$BIN" --rows-keep >/dev/null
check '[ ! -e "$NPU" ] && [ ! -e "$NPC" ] && [ ! -e "$NPO" ] && has "$("$BIN" --plugins-report)" "Video codecs: not installed"' "the agent's pass puts no plugin in that the player has not installed"
check 'has "$("$BIN" --plugins-report)" "button: Install All, Not installed yet. Quit Steam and NotProton first."' "with none installed, the one button installs them all and says what has to be closed"
OUT=$(MGVF_STEAM_RUNNING=1 "$BIN" --plugins-install) && RC=0 || RC=$?
check '[ "$RC" = 1 ] && has "$OUT" "Steam is open. Quit it, then install. Nothing was changed." && [ ! -e "$NPU" ]' "with Steam open the install is refused, and nothing is written"
OUT=$(MGVF_NOTPROTON_RUNNING=1 "$BIN" --plugins-install) && RC=0 || RC=$?
check '[ "$RC" = 1 ] && has "$OUT" "NotProton is open. Quit it, then install." && [ ! -e "$NPU" ]' "and with NotProton's app open"
check 'has "$(MGVF_STEAM_RUNNING=1 MGVF_NOTPROTON_RUNNING=1 "$BIN" --plugins-install || true)" "Steam and NotProton are open. Quit them, then install."' "both open are both named"
OUT=$("$BIN" --plugins-install)
# A patch is the plugin host's work too: NotProton 1.3.1 skips every patch without plugin-host.dylib,
# so the Unreal and Utawarerumono rows wait for it as the library rows do (2026-12-14).
check '! has "$OUT" "Unreal video row: written" && [ ! -e "$NPU" ] && ! has "$OUT" "Utawarerumono row: written" && [ ! -e "$NPW" ] && ! has "$OUT" "Videos that repeat row: written" && [ ! -e "$NPL" ] && [ ! -e "$NPZ" ] && [ ! -e "$NPN" ] && [ ! -e "$NPT" ] && [ ! -e "$NPC" ] && [ ! -e "$NPP/tcp-noopt.dylib" ] && [ ! -e "$NPP/mgf-controls.dylib" ] && [ ! -e "$NPH" ] && [ ! -e "$NPP/mgf-shaders.dylib" ] && [ -f "$NPO" ] && [ -f "$NPA" ]' "without NotProton's plugin host, only the rows that bring neither a library nor a patch, Video codecs and Audio at any output rate: a library would load and do nothing, and NotProton skips every patch"
OUT=$("$BIN" --plugins-report)
check 'has "$OUT" "Video codecs: in place" && has "$OUT" "D3DMetal freeze fix: not offered, NotProton'"'"'s plugin host is not installed" && has "$OUT" "Unreal Engine videos: not offered, NotProton'"'"'s plugin host is not installed"' "the window says which plugins are in place and why one is not offered, a row of patches as well as a library"
# The Utawarerumono row's one patch is for the i386 imm32.dll (issue 363). A NotProton that reads no
# architecture gets the x86_64 patches alone (untagged), so this row would have none: it is not
# offered there. The NotProton MacGameFix asks for (1.3.1) reads them; this pins an older one.
check 'has "$OUT" "Utawarerumono: not offered, the NotProton in Steam does not read a patch'"'"'s architecture"' "where NotProton reads no patch's architecture, the Utawarerumono row is not offered: it would have no patch"
# The decoders CrossOver does not ship: GStreamer plugins in a folder of their own, and a row
# that points GStreamer at it. Nothing is injected, so they go in without the plugin host.
O=$(cat "$NPO" 2>/dev/null)
check '[ -f "$NPLIB/libgstopus.dylib" ] && has "$(lipo -archs "$NPLIB/libgstvpx.dylib")" arm64 && has "$(lipo -archs "$NPLIB/libgstvpx.dylib")" x86_64 && cmp -s "$NPLIB/libgstopus.dylib" "$NPG/libgstopus.dylib" && cmp -s "$NPLIB/libgstvpx.dylib" "$NPG/libgstvpx.dylib" && cmp -s "$NPLIB/libgstlibav.dylib" "$NPG/libgstlibav.dylib" && cmp -s "$NPLIB/gst-codecs-LICENCES.md" "$NPG/gst-codecs-LICENCES.md" && [ ! -e "$NPHOST" ]' "the Opus, VP8/VP9 and Windows Media decoders the app carries go into one folder of NotProton's plugins, with no plugin host"
check 'has "$O" "[NOTPROTON_OPUS_VP9]" && has "$O" "tools = notproton-fex*" && has "$O" "tools = notproton-preview*" && has "$O" "env = GST_PLUGIN_PATH=~/Library/Application Support/notproton/plugins/mgf-gstreamer" && ! has "$O" "apps = " && has "$O" "improves = 631510 " && has "$O" "improves = 3960600 " && has "$O" "requires = Library/Application Support/notproton/plugins/mgf-gstreamer/libgstopus.dylib" && has "$O" "requires = Library/Application Support/notproton/plugins/mgf-gstreamer/libgstvpx.dylib" && has "$O" "requires = Library/Application Support/notproton/plugins/mgf-gstreamer/libgstlibav.dylib" && ! has "$O" "inject" && has "$("$BIN" --plugins-report)" "Video codecs: in place"' "their row points GStreamer at that folder, is offered for every game, names the two games it is known to help, and injects nothing"
printf 'an older build' > "$NPG/libgstvpx.dylib"
check 'has "$("$BIN" --plugins-report)" "Video codecs: update available" && has "$("$BIN" --rows-keep)" "Video codecs decoders: put in place" && cmp -s "$NPLIB/libgstvpx.dylib" "$NPG/libgstvpx.dylib"' "a decoder that differs from the carried one is replaced"
OUT=$("$BIN" --plugins-remove NOTPROTON_OPUS_VP9)
check 'has "$OUT" "Video codecs row: removed" && has "$OUT" "Video codecs decoders: removed" && [ ! -e "$NPO" ] && [ ! -e "$NPG" ] && /usr/bin/grep -qx "NOTPROTON_UNREAL_VIDEO waiting" "$NPNOTE"' "removing it takes the row, the decoders and their folder, and leaves the other plugins"
"$BIN" --plugins-install NOTPROTON_OPUS_VP9 >/dev/null
check '[ -f "$NPO" ] && [ -f "$NPG/libgstopus.dylib" ]' "and installing it again brings them back"
: > "$NPHOST"
OUT=$("$BIN" --rows-keep)
check 'has "$OUT" "D3DMetal freeze library: put in place" && has "$OUT" "D3DMetal freeze row: written" && has "$OUT" "D3DMetal video crash row: written" && has "$OUT" "Red Dead Online row: written" && has "$OUT" "DualSense controllers library: put in place" && has "$OUT" "DualSense controllers row: written" && has "$OUT" "Unreal video row: written" && [ -f "$NPU" ]' "with the plugin host, the four rows and their libraries go in, and the Unreal row with its patches"
U=$(cat "$NPU")
check 'has "$U" "[NOTPROTON_UNREAL_VIDEO]" && has "$U" "group = MacGameFix / Game fixes" && has "$U" "on = 1" && [ "$(/usr/bin/grep -c "^patch = winegstreamer.dll: " "$NPU")" = 2 ] && [ "$(/usr/bin/grep -c "^patch = " "$NPU")" = 2 ] && has "$U" "label = Unreal Engine videos" && [ "$(/usr/bin/grep -c MacGameFix "$NPU")" = 1 ]' "the Unreal row is NotProton's own, with its two patches, in MacGameFix / Game fixes, and names MacGameFix there alone"
check '[ ! -e "$NPW" ] && has "$("$BIN" --plugins-report)" "Utawarerumono: not offered, the NotProton in Steam does not read a patch'"'"'s architecture"' "with the plugin host and no patch's architecture, the Utawarerumono row still stays out"
# A NotProton that reads a patch's architecture gets the arm64 patches too, for its FEX tool.
printf '    if (mod ~ /\\/(x86_64|arm64|i386)$/) sub(/\\/[a-z0-9_]+$/, "", mod)\n' >> "$CT/notproton-a/run"
"$BIN" --rows-keep >/dev/null
check '[ "$(/usr/bin/grep -c "^patch = winegstreamer.dll/x86_64: " "$NPU")" = 2 ] && [ "$(/usr/bin/grep -c "^patch = winegstreamer.dll/arm64: " "$NPU")" = 2 ] && [ "$(/usr/bin/grep -c "^patch = " "$NPU")" = 4 ] && has "$("$BIN" --plugins-report)" "Unreal Engine videos: in place"' "where NotProton reads a patch's architecture, the Unreal row names it and brings the two arm64 patches"
L6=$(cat "$NPL")
check 'has "$L6" "[NOTPROTON_MGF_AAC_LOOP]" && has "$L6" "label = Videos that repeat" && has "$L6" "group = MacGameFix / Game fixes" && has "$L6" "description = A video that plays in a loop freezes after a few turns." && has "$L6" "on = 1" && [ "$(/usr/bin/grep -c "^patch = winegstreamer.dll/x86_64: " "$NPL")" = 1 ] && [ "$(/usr/bin/grep -c "^patch = winegstreamer.dll/arm64: " "$NPL")" = 1 ] && [ "$(/usr/bin/grep -c "^patch = " "$NPL")" = 2 ] && [ "$(/usr/bin/grep -c "^tools = " "$NPL")" = 4 ] && /usr/bin/grep -qx "tools = notproton-fex-rosetta-41428" "$NPL" && /usr/bin/grep -qx "tools = notproton-fex-41428" "$NPL" && /usr/bin/grep -qx "tools = notproton-fex-rosetta-41531" "$NPL" && /usr/bin/grep -qx "tools = notproton-fex-41531" "$NPL" && has "$L6" "improves = 4150720 " && ! /usr/bin/grep -Eq "^(apps|inject|requires|needed_for)" "$NPL" && has "$("$BIN" --plugins-report)" "Videos that repeat: in place"' "the Videos that repeat row patches winegstreamer.dll for both architectures, is offered for every game on the tools it was checked on, names the game it helps, and loads no library"
# The row given to try in issues 358 and 446 has the plugin's file name and id: an install takes it over.
{ printf '# Test row for issue 358 (PUKEY).\n# A second line.\n'; /usr/bin/grep -v "^improves" "$NPL"; } > "$T/aac-test-row"
"$BIN" --plugins-remove NOTPROTON_MGF_AAC_LOOP >/dev/null; cp "$T/aac-test-row" "$NPL"
OUT=$("$BIN" --plugins-install NOTPROTON_MGF_AAC_LOOP)
check 'has "$OUT" "Videos that repeat row: written" && [ "$(cat "$NPL")" = "$L6" ] && has "$("$BIN" --plugins-report)" "Videos that repeat: in place"' "installed over the test row two issues were given, the plugin's own row takes its place"
W=$(cat "$NPW")
check 'has "$W" "[NOTPROTON_MGF_UTAWARERUMONO]" && has "$W" "label = Utawarerumono" && has "$W" "group = MacGameFix / Game fixes" && has "$W" "description = The game stops at start with a SendMessage() error." && has "$W" "on = 1" && [ "$(/usr/bin/grep -c "^patch = imm32.dll/i386: 81 fb 83 02 00 00 75 ?? bb=31 01=db 00=90 00=90 00=90$" "$NPW")" = 1 ] && [ "$(/usr/bin/grep -c "^patch = " "$NPW")" = 1 ] && [ "$(/usr/bin/grep -c "^apps = " "$NPW")" = 3 ] && /usr/bin/grep -qx "apps = 1149550" "$NPW" && /usr/bin/grep -qx "apps = 1151440" "$NPW" && /usr/bin/grep -qx "apps = 1151450" "$NPW" && [ "$(/usr/bin/grep -c "^needed_for = 11[45][0-9]* The game stops at start with a SendMessage() error.$" "$NPW")" = 3 ] && ! /usr/bin/grep -Eq "^(inject|requires|improves|tools)" "$NPW" && has "$("$BIN" --plugins-report)" "Utawarerumono: in place"' "the Utawarerumono row patches the i386 imm32.dll alone, shows for the three games alone, says each needs it, and loads no library"
check 'cmp -s "$NPLIB/d3dmetal-freeze.dylib" "$NPP/d3dmetal-freeze.dylib" && cmp -s "$NPLIB/d3dmetal-notifier.dylib" "$NPP/d3dmetal-notifier.dylib" && cmp -s "$NPLIB/tcp-noopt.dylib" "$NPP/tcp-noopt.dylib" && [ -x "$NPP/tcp-noopt.dylib" ]' "each library is the one the app carries"
check 'has "$(cat "$NPZ")" "requires = Library/Application Support/notproton/plugins/d3dmetal-freeze.dylib" && has "$(cat "$NPZ")" "inject = 1" && has "$(cat "$NPZ")" "group = MacGameFix / Graphics"' "a library's row injects it and requires it where it was put"
T6=$(cat "$NPT")
check 'has "$T6" "[NOTPROTON_TCP_NOOPT]" && has "$T6" "apps = 1174180" && has "$T6" "apps = 1404210" && has "$T6" "group = MacGameFix / Game fixes"' "the Red Dead Online row shows for Red Dead Redemption 2 and Red Dead Online only"
M6=$(cat "$NPP/mgf-midnight-suns.conf")
check 'has "$M6" "[NOTPROTON_MGF_MIDNIGHT_SUNS]" && [ "$(/usr/bin/grep "^apps = " "$NPP/mgf-midnight-suns.conf")" = "apps = 368260" ] && has "$M6" "group = MacGameFix / Game fixes" && has "$M6" "inject = 1" && ! has "$M6" "tools = " && cmp -s "$NPLIB/mgf-linux-uname.dylib" "$NPP/mgf-linux-uname.dylib"' "the Marvel's Midnight Suns row shows for that game only, on every tool"
C6=$(cat "$NPC")
check 'has "$C6" "[NOTPROTON_MGF_CONTROLS]" && has "$C6" "label = DualSense controllers" && has "$C6" "group = MacGameFix / Controllers" && has "$C6" "inject = 1" && /usr/bin/grep -qx "tools = notproton-fex-rosetta-41303" "$NPC" && /usr/bin/grep -qx "tools = notproton-fex-41303" "$NPC" && ! has "$C6" "tools = notproton-26.3" && ! has "$C6" "49999" && has "$C6" "requires = Library/Application Support/notproton/plugins/mgf-controls.dylib" && ! /usr/bin/grep -q "^apps" "$NPC" && cmp -s "$NPLIB/mgf-controls.dylib" "$NPP/mgf-controls.dylib"' "the DualSense controllers row is on every game's page, for the tools whose CrossOver passed the controls' checks (Preview 41303, Rosetta and FEX), not 26.3's, which is left out, nor one not checked yet, and loads the library the app carries"
NPV="$SUPPORT/notproton/variants/mgf-controls-fex.conf"; NPX="$SUPPORT/MacGameFix/controls-fex/aarch64-windows/winedevice.exe"
check 'has "$C6" "variants = mgf-controls-fex" && ! has "$C6" "NOTPROTON_MGF_CONTROLS_FEX" && [ "$(/usr/bin/grep -c "^\[" "$NPC")" = 1 ] && [ "$(/usr/bin/grep -c "^tools = " "$NPC")" = 2 ]' "the row itself brings the runner variant, with no second row"
check 'cmp -s "$NPLIB/mgf-winedevice-fex.exe" "$NPX" && [ "$(dd if="$NPX" bs=1 skip=64 count=16 2>/dev/null)" = "Wine builtin DLL" ] && /usr/bin/grep -qx "\[mgf-controls-fex\]" "$NPV" && /usr/bin/grep -qx "src = $SUPPORT/MacGameFix/controls-fex" "$NPV" && /usr/bin/grep -qx "dst = lib/wine" "$NPV" && /usr/bin/grep -qx "build = 27.0.0.41303-fex" "$NPV" && /usr/bin/grep -qx "variant = Controller drivers" "$NPV" && /usr/bin/grep -q "MacGameFix" "$NPV"' "the variant is the winedevice.exe the app carries, marked as Wine marks its own, laid over lib/wine of Preview 41303's FEX runner"
sed -i '' 's/ patch variants group / patch group /' "$CT/notproton-a/run"
OUT=$(MGVF_STEAM_RUNNING=1 "$BIN" --rows-keep)
check '! /usr/bin/grep -q "^variants" "$NPC" && /usr/bin/grep -q "^\[NOTPROTON_MGF_CONTROLS\]" "$NPC" && [ ! -e "$NPV" ] && [ ! -e "$NPX" ] && has "$("$BIN" --plugins-report)" "DualSense controllers: in place"' "a NotProton that reads no variants gets the plugin's own row alone, and no variant"
sed -i '' 's/ patch group / patch variants group /' "$CT/notproton-a/run"
OUT=$(MGVF_STEAM_RUNNING=1 "$BIN" --rows-keep)
check '/usr/bin/grep -q "^variants = mgf-controls-fex" "$NPC" && [ -f "$NPV" ] && cmp -s "$NPLIB/mgf-winedevice-fex.exe" "$NPX"' "and one that reads them gets both back at the next pass"
sed -i '' 's/has no variant for this tool/has no variant here/' "$CT/notproton-a/run"
OUT=$(MGVF_STEAM_RUNNING=1 "$BIN" --rows-keep)
check '! /usr/bin/grep -q "^variants" "$NPC" && /usr/bin/grep -q "^\[NOTPROTON_MGF_CONTROLS\]" "$NPC" && [ ! -e "$NPV" ] && [ ! -e "$NPX" ]' "a NotProton that skips a row whose variant has nothing for the tool gets the row without it: the Rosetta tool keeps the controls"
sed -i '' 's/has no variant here/has no variant for this tool/' "$CT/notproton-a/run"
OUT=$(MGVF_STEAM_RUNNING=1 "$BIN" --rows-keep)
check '/usr/bin/grep -q "^variants = mgf-controls-fex" "$NPC" && [ -f "$NPV" ]' "and gets it back once NotProton runs such a row without it"
# Audio at any output rate: a row that brings a runner variant and nothing else, CodeWeavers'
# winecoreaudio.so with engine patch 0045 alone, one file a side, for the 41428 runners alone.
A6=$(cat "$NPA" 2>/dev/null)
check 'has "$A6" "[NOTPROTON_MGF_AUDIO_RATE]" && has "$A6" "label = Audio at any output rate" && has "$A6" "group = MacGameFix / Game fixes" && has "$A6" "description = Game audio crackles when the Mac'"'"'s sound output does not run at 48 kHz." && [ "$(/usr/bin/grep -c "^tools = " "$NPA")" = 6 ] && /usr/bin/grep -qx "tools = notproton-fex-rosetta-41428" "$NPA" && /usr/bin/grep -qx "tools = notproton-fex-41428" "$NPA" && /usr/bin/grep -qx "tools = notproton-preview-41428" "$NPA" && /usr/bin/grep -qx "tools = notproton-fex-rosetta-41531" "$NPA" && /usr/bin/grep -qx "tools = notproton-fex-41531" "$NPA" && /usr/bin/grep -qx "tools = notproton-preview-41531" "$NPA" && /usr/bin/grep -qx "variants = mgf-audio-rate" "$NPA" && /usr/bin/grep -qx "variants = mgf-audio-rate-41531" "$NPA" && has "$A6" "improves = 2420110 " && ! /usr/bin/grep -Eq "^(inject|requires|env|patch|apps|on) " "$NPA" && [ "$(/usr/bin/grep -c "^\[" "$NPA")" = 1 ] && has "$("$BIN" --plugins-report)" "Audio at any output rate: in place"' "the Audio at any output rate row is on every game's page of the 41428 and 41531 tools, brings its variants and nothing else: no library, no patch"
check '/usr/bin/grep -qx "\[mgf-audio-rate\]" "$NPAV" && /usr/bin/grep -qx "variant = Audio driver" "$NPAV" && /usr/bin/grep -qx "src = $NPAF" "$NPAV" && /usr/bin/grep -qx "dst = lib/wine" "$NPAV" && [ "$(/usr/bin/grep "^build = " "$NPAV" | tr "\n" " ")" = "build = 27.0.0.41428 build = 27.0.0.41428-fex " ] && /usr/bin/grep -q "MacGameFix" "$NPAV"' "its variant is laid over lib/wine of the 41428 runners alone, Rosetta's and FEX's, and of no 26.3 or older runner"
check 'cmp -s "$NPLIB/mgf-winecoreaudio-41428-x86_64.so" "$NPAF/x86_64-unix/winecoreaudio.so" && cmp -s "$NPLIB/mgf-winecoreaudio-41428-aarch64.so" "$NPAF/aarch64-unix/winecoreaudio.so" && [ "$(lipo -archs "$NPAF/x86_64-unix/winecoreaudio.so")" = x86_64 ] && [ "$(lipo -archs "$NPAF/aarch64-unix/winecoreaudio.so")" = arm64 ] && [ "$(ls "$NPAF" | tr "\n" " ")" = "aarch64-unix x86_64-unix " ]' "one variant holds both sides' winecoreaudio.so, the ones the app carries, each where NotProton lays it"
check '/usr/bin/grep -qx "\[mgf-audio-rate-41531\]" "$NPAV9" && /usr/bin/grep -qx "variant = Audio driver" "$NPAV9" && /usr/bin/grep -qx "src = $NPAF9" "$NPAV9" && [ "$(/usr/bin/grep "^build = " "$NPAV9" | tr "\n" " ")" = "build = 27.0.0.41531 build = 27.0.0.41531-fex " ] && cmp -s "$NPLIB/mgf-winecoreaudio-41531-x86_64.so" "$NPAF9/x86_64-unix/winecoreaudio.so" && cmp -s "$NPLIB/mgf-winecoreaudio-41531-aarch64.so" "$NPAF9/aarch64-unix/winecoreaudio.so" && ! cmp -s "$NPAF/x86_64-unix/winecoreaudio.so" "$NPAF9/x86_64-unix/winecoreaudio.so"' "a second variant, for the 41531 runners alone, holds the files built for 41531, in a folder of its own"
printf 'an older build' > "$NPAF/aarch64-unix/winecoreaudio.so"
check 'has "$("$BIN" --plugins-report)" "Audio at any output rate: update available" && has "$(MGVF_STEAM_RUNNING=1 "$BIN" --rows-keep)" "Audio at any output rate variant: its file put in place" && cmp -s "$NPLIB/mgf-winecoreaudio-41428-aarch64.so" "$NPAF/aarch64-unix/winecoreaudio.so"' "a side's file that differs from the carried one is put back, Steam open or not"
sed -i '' 's/ patch variants group / patch group /' "$CT/notproton-a/run"
OUT=$(MGVF_STEAM_RUNNING=1 "$BIN" --rows-keep)
check 'has "$OUT" "Audio at any output rate row: taken out, the NotProton in Steam does not read variants" && has "$OUT" "Audio at any output rate variant: removed" && [ ! -e "$NPA" ] && [ ! -e "$NPAV" ] && [ ! -e "$NPAF" ] && [ ! -e "$NPAV9" ] && [ ! -e "$NPAF9" ] && has "$("$BIN" --plugins-report)" "Audio at any output rate: not offered, the NotProton in Steam does not read variants"' "a NotProton that reads no variants does not get the row, which would do nothing there, nor its variant"
sed -i '' 's/has no variant for this tool/has no variant here/' "$CT/notproton-a/run"; sed -i '' 's/ patch group / patch variants group /' "$CT/notproton-a/run"
OUT=$(MGVF_STEAM_RUNNING=1 "$BIN" --rows-keep)
check '[ ! -e "$NPA" ] && [ ! -e "$NPAV" ] && has "$("$BIN" --plugins-report)" "Audio at any output rate: not offered, the NotProton in Steam cannot lay its runner variant"' "nor one that skips a row whose variant has nothing for the tool"
sed -i '' 's/has no variant here/has no variant for this tool/' "$CT/notproton-a/run"
OUT=$(MGVF_STEAM_RUNNING=1 "$BIN" --rows-keep)
check 'has "$OUT" "Audio at any output rate row: written" && [ -f "$NPA" ] && [ -f "$NPAV" ] && cmp -s "$NPLIB/mgf-winecoreaudio-41428-x86_64.so" "$NPAF/x86_64-unix/winecoreaudio.so" && cmp -s "$NPLIB/mgf-winecoreaudio-41428-aarch64.so" "$NPAF/aarch64-unix/winecoreaudio.so" && has "$("$BIN" --plugins-report)" "Audio at any output rate: in place"' "and once NotProton can lay it again, the row, its variant and both files come back at the next pass"
# Deleted in NotProton, which takes the row's file alone and no variant: the variant goes with it,
# or NotProton's variant picker would still offer it for every game.
rm -f "$NPA"
OUT=$(MGVF_STEAM_RUNNING=1 "$BIN" --rows-keep)
check 'has "$OUT" "Audio at any output rate row: deleted from NotProton'"'"'s plugins" && has "$OUT" "Audio at any output rate variant: removed" && [ ! -e "$NPAV" ] && [ ! -e "$NPAF" ] && [ ! -e "$NPA" ] && [ ! -e "$NPAV9" ] && [ ! -e "$NPAF9" ]' "a row deleted in NotProton takes its variants and their files with it"
"$BIN" --plugins-install NOTPROTON_MGF_AUDIO_RATE >/dev/null; MGVF_STEAM_RUNNING=1 "$BIN" --rows-keep >/dev/null
check '[ -f "$NPA" ] && [ -f "$NPAV" ] && cmp -s "$NPLIB/mgf-winecoreaudio-41428-aarch64.so" "$NPAF/aarch64-unix/winecoreaudio.so" && has "$("$BIN" --plugins-report)" "Audio at any output rate: in place"' "and installed again, all of it is back"
S6=$(cat "$NPH")
check 'has "$S6" "[NOTPROTON_MGF_SHADERS]" && has "$S6" "label = Shader cache" && has "$S6" "group = MacGameFix / Performance" && has "$S6" "inject = 1" && has "$S6" "requires = Library/Application Support/notproton/plugins/mgf-shaders.dylib" && has "$S6" "improves = 387290 " && has "$S6" "improves = 1057090 " && has "$S6" "improves = 4115450 " && ! /usr/bin/grep -q "^apps" "$NPH" && cmp -s "$NPLIB/mgf-shaders.dylib" "$NPP/mgf-shaders.dylib"' "the shaders row is on every game's page, names Ori and Phantom Blade Zero to NotProton, and loads the library the app carries"
# The library itself, loaded by a stand-in process on a stand-in cache (MGF_SHADERS_CACHE_DIR and
# MGF_SHADERS_BUNDLE, honoured only together; HOME too, so it finds no real plugin host to log to): the
# latest full file over the others, nothing while one is held.
printf '#include <dlfcn.h>\nint main(int c, char **v) { (void)c; return dlopen(v[1], RTLD_NOW) ? 0 : 1; }\n' > "$T/load.c" && clang -o "$T/load" "$T/load.c"
SB=com.notproton.launcher.387290; SC="$T/metal-cache"; SD="$SC/$SB/com.apple.metal/gpu"; mkdir -p "$SD"
printf 1234567890 > "$SD/functions.data"; printf ab > "$SD/functions.list"; printf 123 > "$SD/functions1.data"; printf a > "$SD/functions1.list"
touch -t 202611190000 "$SD/functions1.data" "$SD/functions1.list"
# The holder says when it has the lock, and keeps it until it is stopped: a loaded Mac can start it late.
rm -f "$T/sheld"
/usr/bin/perl -e 'use Fcntl ":flock"; $| = 1; open my $f, "<", $ARGV[0] or die; flock($f, LOCK_EX) or die; open my $m, ">", $ARGV[1]; close $m; sleep 60' "$SD/functions1.data" "$T/sheld" & SHELD=$!
for i in $(seq 1 100); do [ -e "$T/sheld" ] && break; /usr/bin/perl -e 'select(undef, undef, undef, 0.1)'; done
HOME="$T" MGF_SHADERS_CACHE_DIR="$SC" MGF_SHADERS_BUNDLE=$SB "$T/load" "$NPLIB/mgf-shaders.dylib" 2>/dev/null
check '[ "$(cat "$SD/functions1.data")" = 123 ] && [ ! -e "$SD/functions2.data" ]' "the shaders library leaves the files alone while a process holds one"
kill "$SHELD" 2>/dev/null; wait "$SHELD" 2>/dev/null || true
HOME="$T" MGF_SHADERS_CACHE_DIR="$SC" "$T/load" "$NPLIB/mgf-shaders.dylib" 2>/dev/null
check '[ "$(cat "$SD/functions1.data")" = 123 ]' "and, outside a game's bundle, without the stand-in bundle too"
HOME="$T" MGF_SHADERS_CACHE_DIR="$SC" MGF_SHADERS_BUNDLE=$SB "$T/load" "$NPLIB/mgf-shaders.dylib" 2>/dev/null
check '( for k in 1 2 3; do cmp -s "$SD/functions.data" "$SD/functions$k.data" && cmp -s "$SD/functions.list" "$SD/functions$k.list" || exit 1; done ) && [ ! -e "$SD/functions1.data.mgf-new" ]' "with none held, the latest full file and its list are cloned over the other three"
printf 12345678901234567890 > "$SD/functions3.data"; printf abcd > "$SD/functions3.list"; touch -t 202611190000 "$SD/functions3.data" "$SD/functions3.list"
printf 123456789012 > "$SD/functions2.data"; printf abc > "$SD/functions2.list"
HOME="$T" MGF_SHADERS_CACHE_DIR="$SC" MGF_SHADERS_BUNDLE=$SB "$T/load" "$NPLIB/mgf-shaders.dylib" 2>/dev/null
check '( for k in "" 1 3; do [ "$(cat "$SD/functions$k.data")" = 123456789012 ] && [ "$(cat "$SD/functions$k.list")" = abc ] || exit 1; done )' "and the file written last wins over a larger one written before it"
check '[ "$("$BIN" --plugins-report | /usr/bin/grep -c ": in place$")" = 12 ]' "with the plugin host, the window shows all twelve in place"
check 'has "$("$BIN" --plugins-report)" "button: none, "' "with every plugin in place there is no button"
check '[ "$("$BIN" --rows-keep)" = "rows: nothing to do" ]' "plugins already right are left as they are"
# The Pipeline cache plugin (2026-12-15): one row on every game's page, Rosetta tools only, named to
# NotProton for Phantom Blade Zero, loading the library the app carries (the same file the fixes
# catalog carries for Phantom Blade Zero's install).
NPPC="$NPP/mgf-pipeline-cache.conf"; PC6=$(cat "$NPPC" 2>/dev/null)
check 'has "$PC6" "[NOTPROTON_MGF_PIPELINE_CACHE]" && has "$PC6" "label = Pipeline cache" && has "$PC6" "group = MacGameFix / Performance" && has "$PC6" "inject = 1" && /usr/bin/grep -qx "tools = notproton-fex-rosetta\*" "$NPPC" && /usr/bin/grep -qx "tools = notproton-preview\*" "$NPPC" && [ "$(/usr/bin/grep -c "^tools = " "$NPPC")" = 2 ] && has "$PC6" "requires = Library/Application Support/notproton/plugins/notproton-rosetta-pipeline-cache.dylib" && has "$PC6" "improves = 4115450 " && [ "$(/usr/bin/grep -c "^improves = " "$NPPC")" = 1 ] && ! /usr/bin/grep -q "^apps" "$NPPC" && [ "$(/usr/bin/grep -c "^\[" "$NPPC")" = 1 ] && cmp -s "$NPLIB/notproton-rosetta-pipeline-cache.dylib" "$NPP/notproton-rosetta-pipeline-cache.dylib" && /usr/bin/grep -q NOTPROTON_ROSETTA_PIPELINE_CACHE_FULL "$NPP/notproton-rosetta-pipeline-cache.dylib"' "the Pipeline cache row is one row on every game's page, for the Rosetta tools alone (CrossOver Preview x86's too), names Phantom Blade Zero to NotProton, and loads the classic-only-by-default library the app carries"
# A row of another id that loads the same library, as one written by hand: the plugin is that file's
# and stays out, so NotProton never shows two switches for one library; the other file is left.
"$BIN" --plugins-remove NOTPROTON_MGF_PIPELINE_CACHE >/dev/null
printf '[NOTPROTON_ROSETTA_PIPELINE_CACHE]\nlabel = by hand\nsection = dev\ninject = 1\nrequires = %s\n' "$NPP/notproton-rosetta-pipeline-cache.dylib" > "$NPP/rosetta-pipeline-cache.conf"
OUT=$("$BIN" --plugins-install NOTPROTON_MGF_PIPELINE_CACHE 2>&1 || true)
check '[ ! -e "$NPPC" ] && has "$OUT" "Pipeline cache row: plugins/rosetta-pipeline-cache.conf loads notproton-rosetta-pipeline-cache.dylib already, left alone" && has "$("$BIN" --plugins-report)" "Pipeline cache: another plugin file has it" && /usr/bin/grep -qx "label = by hand" "$NPP/rosetta-pipeline-cache.conf"' "beside a row of another id that loads the same library, the Pipeline cache plugin stays out, says why, and the other file is left"
rm -f "$NPP/rosetta-pipeline-cache.conf"
check '"$BIN" --plugins-install NOTPROTON_MGF_PIPELINE_CACHE >/dev/null && [ -f "$NPPC" ] && has "$("$BIN" --plugins-report)" "Pipeline cache: in place"' "and with that file gone it goes in"
# A row of the plugin's already written when such a file comes (an app before 2.1.1 asked only for the
# id, so it wrote its row beside Phantom Blade Zero's earlier one): the next pass takes the plugin's
# row out and keeps it waiting, the other file and the library stay, and the row comes back once the
# other file is gone (the review of 2026-12-15).
printf '[NOTPROTON_ROSETTA_PIPELINE_CACHE]\nlabel = Rosetta pipeline cache\nsection = dev\ninject = 1\nrequires = Library/Application Support/notproton/plugins/notproton-rosetta-pipeline-cache.dylib\n' > "$NPP/rosetta-pipeline-cache.conf"
OUT=$("$BIN" --rows-keep)
check '[ ! -e "$NPPC" ] && has "$OUT" "Pipeline cache row: taken out, plugins/rosetta-pipeline-cache.conf loads notproton-rosetta-pipeline-cache.dylib already; it comes back once that file is gone" && [ -f "$NPP/rosetta-pipeline-cache.conf" ] && [ -f "$NPP/notproton-rosetta-pipeline-cache.dylib" ] && /usr/bin/grep -qx "NOTPROTON_MGF_PIPELINE_CACHE waiting" "$SUPPORT/MacGameFix/notproton-plugins.installed" && has "$("$BIN" --plugins-report)" "Pipeline cache: another plugin file has it"' "a row of the plugin's written before another file loaded its library is taken out and waits, so the game's page has one switch"
rm -f "$NPP/rosetta-pipeline-cache.conf"
OUT=$("$BIN" --rows-keep)
check 'has "$OUT" "Pipeline cache row: written" && [ -f "$NPPC" ] && has "$("$BIN" --plugins-report)" "Pipeline cache: in place"' "and with that file gone the next pass writes it again"
# A game's fix asks for the plugin (notproton-plugins.wanted, np_plugin_want): the next pass with Steam and
# NotProton closed takes it up as installed, once, and marks the ask done; with Steam open it waits; a
# plugin the player removed after that is not taken up again from the same ask.
"$BIN" --plugins-remove NOTPROTON_MGF_PIPELINE_CACHE >/dev/null
NPWANT="$SUPPORT/MacGameFix/notproton-plugins.wanted"
printf 'NOTPROTON_MGF_PIPELINE_CACHE 4115450\nNOTPROTON_NOT_OURS 1\n' > "$NPWANT"
check '[ "$(MGVF_STEAM_RUNNING=1 "$BIN" --rows-keep)" = "rows: nothing to do" ] && [ ! -e "$NPPC" ] && /usr/bin/grep -qx "NOTPROTON_MGF_PIPELINE_CACHE 4115450" "$NPWANT"' "a plugin a game's fix asks for waits while Steam is open"
OUT=$("$BIN" --rows-keep)
check 'has "$OUT" "Pipeline cache: installed, MacGameFix'"'"'s fix for 4115450 uses it" && has "$OUT" "Pipeline cache row: written" && [ -f "$NPPC" ] && [ "$(cat "$NPWANT")" = "$(printf "NOTPROTON_MGF_PIPELINE_CACHE 4115450 done\nNOTPROTON_NOT_OURS 1")" ] && has "$("$BIN" --plugins-report)" "Pipeline cache: in place"' "with both closed it is taken up as installed and put in, the ask marked done, and an ask for no plugin of this catalog left for a later one"
"$BIN" --plugins-remove NOTPROTON_MGF_PIPELINE_CACHE >/dev/null
check '[ "$("$BIN" --rows-keep)" = "rows: nothing to do" ] && [ ! -e "$NPPC" ] && has "$("$BIN" --plugins-report)" "Pipeline cache: not installed"' "removed by the player after that, the same ask does not put it back"
rm -f "$NPWANT"
"$BIN" --plugins-install NOTPROTON_MGF_PIPELINE_CACHE >/dev/null
check 'has "$T6" "improves = 1174180 Red Dead Online can'"'"'t connect to Rockstar'"'"'s servers." && has "$T6" "improves = 1404210 Red Dead Online can'"'"'t connect to Rockstar'"'"'s servers." && ! has "$T6" "needed_for"' "a NotProton that reads improves is told the Red Dead Online row is for Red Dead Redemption 2 and Red Dead Online"
check '! /usr/bin/grep -Eq "^(improves|needed_for)" "$NPU" "$NPZ" "$NPN" "$NPC"' "the rows whose games this repository does not name by Steam app name none"
RDO0="$(printf '%s\n' '[NOTPROTON_TCP_NOOPT]' 'label = Red Dead Online' 'group = MacGameFix / Game fixes' 'description = Red Dead Online can'"'"'t connect to Rockstar'"'"'s servers.' \
  'on = 1' 'inject = 1' 'apps = 1174180' 'apps = 1404210' 'requires = Library/Application Support/notproton/plugins/tcp-noopt.dylib')"
cp "$CT/notproton-a/run" "$T/run-with-fields"
printf '      split("label description description_on section on off depends requires inject env overrides stage tools type choice min max step default suffix hide_crossover apps patch variants group", f, " ")\n' > "$CT/notproton-a/run"
printf '      np_feat_log "$np_feat_vk has no variant for this tool, runs without one"\n' >> "$CT/notproton-a/run"
printf '    if (mod ~ /\\/(x86_64|arm64|i386)$/) sub(/\\/[a-z0-9_]+$/, "", mod)\n' >> "$CT/notproton-a/run"
OUT=$("$BIN" --rows-keep)
check 'has "$OUT" "Red Dead Online row: written" && ! has "$OUT" "Unreal" && ! has "$OUT" "D3DMetal freeze" && ! has "$OUT" "video crash" && has "$OUT" "Shaders kept whole row: written" && ! /usr/bin/grep -q "^improves" "$NPH" && has "$OUT" "Pipeline cache row: written" && ! /usr/bin/grep -q "^improves" "$NPPC" && has "$OUT" "Video codecs row: written" && ! /usr/bin/grep -q "^improves" "$NPO" && ! has "$OUT" "decoders" && ! has "$OUT" "DualSense" && ! has "$OUT" "library" && [ "$(cat "$NPT")" = "$RDO0" ] && has "$OUT" "Utawarerumono row: written" && ! /usr/bin/grep -q "^needed_for" "$NPW" && [ "$("$BIN" --plugins-report | /usr/bin/grep -c ": in place$")" = 12 ]' "a NotProton that does not read improves gets the Red Dead Online, decoders, shaders, Pipeline cache and Utawarerumono rows without the fields, and no other carried plugin changes"
cp "$T/run-with-fields" "$CT/notproton-a/run"
OUT=$("$BIN" --rows-keep)
check 'has "$OUT" "Red Dead Online row: written" && [ "$(/usr/bin/grep -v "^improves = " "$NPT")" = "$RDO0" ] && [ "$(/usr/bin/grep -c "^improves = " "$NPT")" = 2 ] && [ "$(/usr/bin/grep -c "^improves = " "$NPH")" = 3 ] && [ "$("$BIN" --rows-keep)" = "rows: nothing to do" ]' "and one that reads it again gets the two lines back, and nothing else"
printf 'an older build' > "$NPP/tcp-noopt.dylib"
check 'has "$("$BIN" --plugins-report)" "Red Dead Online: update available"' "a library that differs shows as having an update"
check 'has "$("$BIN" --plugins-report)" "button: Update All, 1 has an update."' "with only an update waiting, the button updates"
check '[ "$("$BIN" --rows-keep)" = "Red Dead Online library: put in place" ] && cmp -s "$NPLIB/tcp-noopt.dylib" "$NPP/tcp-noopt.dylib" && [ ! -e "$NPP/.tcp-noopt.dylib.mgf-new" ]' "a library that differs is replaced, through a rename, and nothing is left beside it"
rm -f "$NPN"; printf 'theirs' > "$NPP/d3dmetal-notifier.dylib"
printf '[NOTPROTON_D3DMETAL_NOTIFIER]\nlabel = Theirs\non = 1\n' > "$NPP/someone-else.conf"
check 'has "$("$BIN" --plugins-report)" "D3DMetal video crash fix: another plugin file has it"' "an id another file declares shows as theirs"
check 'has "$("$BIN" --rows-keep)" "another plugin file has NOTPROTON_D3DMETAL_NOTIFIER, left alone" && [ ! -e "$NPN" ] && [ "$(cat "$NPP/d3dmetal-notifier.dylib")" = theirs ]' "an id another file declares is left alone, and so is its library"
rm -f "$NPP/someone-else.conf" "$NPP/d3dmetal-notifier.dylib"
# NotProton's Plugins page deletes a plugin by moving its row and its library to the Trash.
OUT=$(MGVF_STEAM_RUNNING=1 "$BIN" --rows-keep)
check 'has "$OUT" "D3DMetal video crash row: deleted from NotProton'"'"'s plugins, left out until it is installed again" && [ ! -e "$NPN" ] && [ ! -e "$NPP/d3dmetal-notifier.dylib" ] && [ "$("$BIN" --rows-keep)" = "rows: nothing to do" ] && has "$("$BIN" --plugins-report)" "D3DMetal video crash fix: not installed"' "a plugin deleted in NotProton is not put back by the agent's pass"
check '! MGVF_STEAM_RUNNING=1 "$BIN" --plugins-install >/dev/null && [ ! -e "$NPN" ]' "nor by an install while Steam is open"
OUT=$("$BIN" --plugins-install)
check 'has "$OUT" "D3DMetal video crash library: put in place" && has "$OUT" "D3DMetal video crash row: written" && [ -f "$NPN" ] && cmp -s "$NPLIB/d3dmetal-notifier.dylib" "$NPP/d3dmetal-notifier.dylib" && ! has "$OUT" "Unreal" && ! has "$OUT" "DualSense"' "installing again brings it back, and touches no other plugin"
# The NotProton versions are a table of the catalog (NotProtonVersion.swift), the first one a minimum:
# the report's first line, and the window under the plugins, say how the installed one stands to it.
npv() { MGVF_NOTPROTON_VERSION="$1" "$BIN" --plugins-report | head -1; }
check '/usr/bin/python3 -c "
import json, sys
t = json.load(open(sys.argv[1]))
n = lambda v: [int(x) for x in v.split(\".\")]
sys.exit(0 if t[\"schema\"] == 1 and n(t[\"oldest\"]) == [1, 3, 1] and n(t[\"newest\"]) and isinstance(t[\"notes\"], list) else 1)" "$HERE/MacGameFix.app/Contents/Resources/notproton-versions.json"' "the app carries the table of NotProton versions: the first one the plugins are for (1.3.1), the last one tested, and notes"
# The catalogs ask for MacGameFix 2.1.0, so a 2.0.x app keeps its own, for NotProton 1.3.0 (the user, 2026-12-12).
# The plugins' asks for 2.1.1 (2026-12-15): Audio at any output rate's variant lays two files, which 2.1.0 does not.
check '/usr/bin/python3 -c "
import json, sys
m = lambda n: json.load(open(sys.argv[1] + \"/\" + n))[\"minimumApp\"]
sys.exit(0 if m(\"catalog.json\") == m(\"modules.json\") == \"2.1.0\" and m(\"plugins.json\") == \"2.1.1\" else 1)" "$HERE/MacGameFix.app/Contents/Resources"' "the fixes' and modules' catalogs ask for MacGameFix 2.1.0, with the NotProton 1.3.1 their plugins need, and the plugins' for 2.1.1, whose app keeps the Pipeline cache to one row"
NPVT="$T/notproton-versions.json"; export MACGAMEFIX_NOTPROTON_VERSIONS="$NPVT"
printf '{"schema": 1, "oldest": "1.2.7", "newest": "1.2.9.4", "notes": []}\n' > "$NPVT"
check '[ "$(npv 1.2.8)" = "NotProton 1.2.8: these plugins are for NotProton 1.2.7 and later." ] && [ "$(npv 1.2.7)" = "NotProton 1.2.7: these plugins are for NotProton 1.2.7 and later." ] && [ "$(npv 1.2.9.4)" = "NotProton 1.2.9.4: these plugins are for NotProton 1.2.7 and later." ]' "a NotProton at the first version or later reads as one the plugins are for"
check '[ "$(npv 1.2.9.4-plugins.1)" = "NotProton 1.2.9.4-plugins.1: these plugins are for NotProton 1.2.7 and later." ]' "a build of one's own counts by the numbers before its suffix"
# The first version is a minimum (the user, 2026-12-12): one later than the last tested is no warning.
check '[ "$(npv 1.2.10)" = "NotProton 1.2.10: these plugins are for NotProton 1.2.7 and later." ] && [ "$(npv 1.3)" = "NotProton 1.3: these plugins are for NotProton 1.2.7 and later." ] && ! has "$(npv 1.3.1-local.1)" "newer than"' "a NotProton later than the last tested is not called untested"
check '[ "$(npv 1.2.6)" = "NotProton 1.2.6 is older than 1.2.7, the first one these plugins are for. Update NotProton." ]' "an older one than the first says to update NotProton"
check '[ "$(MGVF_NOTPROTON_VERSION=1.2.10 "$BIN" --plugins-report | /usr/bin/grep -c ": in place$")" = "$(MGVF_NOTPROTON_VERSION=1.2.8 "$BIN" --plugins-report | /usr/bin/grep -c ": in place$")" ]' "and no plugin is held back for it"
printf '{"schema": 1, "oldest": "1.2.7", "newest": "1.3.1", "notes": [{"from": "1.3.0", "to": "1.3.0", "text": "its plugins folder moved. Update MacGameFix."}, {"from": "2.0", "text": "not tried yet."}]}\n' > "$NPVT"
check '[ "$(npv 1.3.0)" = "NotProton 1.3.0: its plugins folder moved. Update MacGameFix." ] && [ "$(npv 1.3.1)" = "NotProton 1.3.1: these plugins are for NotProton 1.2.7 and later." ] && [ "$(npv 2.4)" = "NotProton 2.4: not tried yet." ]' "a note of the catalog is what a version in its range reads, and one with no end covers every later version"
printf '{"schema": 1, "oldest": "1.2.7", "notes": []}\n' > "$NPVT"
check '[ "$(npv 1.4)" = "NotProton 1.4: these plugins are for NotProton 1.2.7 and later." ]' "a table without newest, which this app does not read, is used"
printf '{"schema": 2, "oldest": "1.2.7", "newest": "1.2.9.4", "notes": []}\n' > "$NPVT"
check '! has "$(npv 1.2.8)" "NotProton 1.2.8"' "a table of a newer schema than the app reads is not used"
printf '{"schema": 1, "oldest": "1.2.7", "newest": "1.2.9.4", "notes": []}\n' > "$NPVT"
check '! has "$(npv "")" "NotProton " && has "$(npv "")" ": in place"' "a NotProton that says no version gets no line, and its plugins read as before"
unset MACGAMEFIX_NOTPROTON_VERSIONS
check '[ "$(npv 1.2.8)" = "NotProton 1.2.8 is older than 1.3.1, the first one these plugins are for. Update NotProton." ]' "without a table to stand in, the catalog's own is read"
# The version is what NotProton's last install into Steam wrote (install-build.json), not its app's:
# an app in Applications can be an older copy than the one that installed. The record is read
# before any app, here before one in the home's Applications that says 1.3.5.
NPB="$SUPPORT/notproton/install-build.json"; NPAPP="$MACGAMEFIX_HOME/Applications/NotProton.app"
mkdir -p "$NPAPP/Contents"
printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleShortVersionString</key><string>1.3.5</string></dict></plist>\n' > "$NPAPP/Contents/Info.plist"
printf '{"version":"1.2.9","builtAt":1797000000}\n' > "$NPB"
npvr() { env -u MGVF_NOTPROTON_VERSION "$BIN" --plugins-report | head -1; }
check '[ "$(npvr)" = "NotProton 1.2.9 is older than 1.3.1, the first one these plugins are for. Update NotProton." ]' "the version NotProton's last install wrote is read before its app's"
printf '{"version":"1.3.1-local.2","builtAt":1797000000}\n' > "$NPB"
check '[ "$(npvr)" = "NotProton 1.3.1-local.2: these plugins are for NotProton 1.3.1 and later." ]' "and a newer install than an app says 1.2.9 is not refused"
/bin/rm -f "$NPB"
check '! has "$(npvr)" "1.3.1-local.2" && has "$(npvr)" "NotProton 1."' "with no record, an app's version is read"
/bin/rm -rf "$MACGAMEFIX_HOME/Applications"
# A plugin is not put into a NotProton older than the first one the plugins are for; the ones
# it has are still kept up, and into that version it goes.
"$BIN" --plugins-remove NOTPROTON_TCP_NOOPT >/dev/null
OUT=$(MGVF_NOTPROTON_VERSION=1.2.9.4-plugins.1 "$BIN" --plugins-install NOTPROTON_TCP_NOOPT) && RC=0 || RC=$?
check '[ "$RC" = 1 ] && [ "$OUT" = "NotProton 1.2.9.4-plugins.1 is older than 1.3.1, the first one MacGameFix'"'"'s plugins work with. Update NotProton, then install. Nothing was changed." ] && [ ! -e "$NPT" ]' "a plugin is not installed into a NotProton older than 1.3.1, and the refusal says which version is needed"
printf 'an older build' > "$NPP/d3dmetal-freeze.dylib"
check 'has "$(MGVF_NOTPROTON_VERSION=1.2.9 "$BIN" --rows-keep)" "put in place" && cmp -s "$NPLIB/d3dmetal-freeze.dylib" "$NPP/d3dmetal-freeze.dylib" && [ ! -e "$NPT" ]' "the plugins it already has are still kept up there"
check 'MGVF_NOTPROTON_VERSION=1.3.1 "$BIN" --plugins-install NOTPROTON_TCP_NOOPT >/dev/null && [ -f "$NPT" ]' "and into 1.3.1 it goes"
# One plugin at a time: removed, it is out of NotProton and of the note, and stays out; installed by
# its id, it alone comes back. Both want Steam and NotProton closed.
check 'has "$("$BIN" --plugins-report | tail -1)" "rows: $(cat "$NPP"/*.conf | /usr/bin/grep -c "^\[") of 512"' "the report counts the rows in NotProton's folder, of the 512 NotProton 1.3.0 reads"
OUT=$(MGVF_STEAM_RUNNING=1 "$BIN" --plugins-remove NOTPROTON_MGF_CONTROLS) && RC=0 || RC=$?
check '[ "$RC" = 1 ] && has "$OUT" "Steam is open. Quit it, then remove it. Nothing was changed." && [ -f "$NPC" ] && [ -f "$NPP/mgf-controls.dylib" ]' "with Steam open a plugin is not removed"
OUT=$("$BIN" --plugins-remove NOTPROTON_MGF_CONTROLS)
check 'has "$OUT" "DualSense controllers row: removed" && has "$OUT" "DualSense controllers library: removed" && has "$OUT" "DualSense controllers variant: removed" && [ ! -e "$NPC" ] && [ ! -e "$NPP/mgf-controls.dylib" ] && [ ! -e "$NPV" ] && [ ! -e "$NPX" ] && ! /usr/bin/grep -q NOTPROTON_MGF_CONTROLS "$NPNOTE" && [ -f "$NPT" ] && [ -f "$NPP/tcp-noopt.dylib" ] && [ -f "$NPU" ]' "removed with both closed: its row, its library and its place in the note, and no other plugin"
check '[ "$(MGVF_STEAM_RUNNING=1 "$BIN" --rows-keep)" = "rows: nothing to do" ] && [ ! -e "$NPC" ] && has "$("$BIN" --plugins-report)" "DualSense controllers: not installed"' "a removed plugin is not put back by the agent's pass"
"$BIN" --plugins-remove NOTPROTON_TCP_NOOPT >/dev/null
OUT=$("$BIN" --plugins-install NOTPROTON_MGF_CONTROLS)
check 'has "$OUT" "DualSense controllers row: written" && has "$OUT" "DualSense controllers variant: written" && [ -f "$NPC" ] && [ -f "$NPV" ] && [ -f "$NPX" ] && cmp -s "$NPLIB/mgf-controls.dylib" "$NPP/mgf-controls.dylib" && [ ! -e "$NPT" ] && has "$("$BIN" --plugins-report)" "Red Dead Online: not installed"' "installed by its id, that plugin alone comes back: another one removed stays out"
check '! MGVF_NOTPROTON_RUNNING=1 "$BIN" --plugins-install NOTPROTON_TCP_NOOPT >/dev/null && [ ! -e "$NPT" ] && "$BIN" --plugins-install NOTPROTON_TCP_NOOPT >/dev/null && [ -f "$NPT" ] && [ "$("$BIN" --plugins-report | /usr/bin/grep -c ": in place$")" = 12 ]' "one plugin's install waits for NotProton to close too, and with it back all twelve are in place"
OUT=$("$BIN" --plugins-remove NOTPROTON_NO_SUCH_PLUGIN) && RC=0 || RC=$?
check '[ "$RC" = 1 ] && has "$OUT" "is no plugin of MacGameFix"' "an id that is no plugin of MacGameFix's is refused"
cp "$NPZ" "$T/freeze-row"; printf '[NOTPROTON_D3DMETAL_NODEGUARD]\nlabel = Written by hand\non = 1\n' > "$NPZ"
OUT=$("$BIN" --plugins-remove NOTPROTON_D3DMETAL_NODEGUARD) && RC=0 || RC=$?
check '[ "$RC" = 1 ] && has "$OUT" "is not one MacGameFix wrote, left alone" && has "$(cat "$NPZ")" "Written by hand"' "a row under a plugin's file name that MacGameFix did not write is not removed"
cp "$T/freeze-row" "$NPZ"
# Game Feel switches "DualSense controllers" on for one game: the row's variable in the game's Steam
# launch options, with what the account had kept so that turning it off gives it back. Only with
# Steam closed, for a game on a tool the row is for, with the plugin installed.
# With the app's own catalog: the downloaded one of the tests above is put back after.
mv "$SUPPORT/MacGameFix/catalog" "$T/catalog-aside"
GFV="$PSTEAM/userdata/1/config/localconfig.vdf"; mkdir -p "$(dirname "$GFV")" "$PSTEAM/config"
printf '"UserLocalConfigStore"\n{\n\t"Software"\n\t{\n\t\t"Valve"\n\t\t{\n\t\t\t"Steam"\n\t\t\t{\n\t\t\t\t"apps"\n\t\t\t\t{\n\t\t\t\t\t"4242"\n\t\t\t\t\t{\n\t\t\t\t\t\t"LaunchOptions"\t\t"MTL_HUD_ENABLED=0 %%command%%"\n\t\t\t\t\t}\n\t\t\t\t\t"4343"\n\t\t\t\t\t{\n\t\t\t\t\t\t"LastPlayed"\t\t"1"\n\t\t\t\t\t}\n\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n}\n' > "$GFV"
cp "$GFV" "$T/localconfig.before"
mkmap "$(maprow 4242 notproton-fex-rosetta-41303; maprow 4343 notproton-fex-rosetta-41303; maprow 4444 notproton-26.3; maprow 4545 notproton-fex-rosetta-41303; maprow 4747 notproton-fex-rosetta-49999)"
GFJ="$SUPPORT/MacGameFix/notproton-rows/4242-NOTPROTON_MGF_CONTROLS.json"
gfrow() { "$BIN" --controls-row "$@"; }
check '[ "$(gfrow status 4242)" = off ] && [ ! -e "$GFJ" ]' "Game Feel reads the DualSense controllers row as off for a game whose launch options do not carry it"
OUT=$(MGVF_STEAM_RUNNING=1 gfrow on 4242) && RC=0 || RC=$?
check '[ "$RC" = 1 ] && has "$OUT" "Steam is open. Quit it, then turn it on. Nothing was changed." && cmp -s "$GFV" "$T/localconfig.before" && [ ! -e "$GFJ" ]' "with Steam open it is not switched on, and the settings of Steam are untouched"
check '[ "$(gfrow on 4242)" = "on, switched on here" ] && /usr/bin/grep -q "\"NOTPROTON_MGF_CONTROLS=1 MTL_HUD_ENABLED=0 %command%\"" "$GFV" && [ -f "$GFJ" ] && [ "$(gfrow status 4242)" = "on, switched on here" ]' "switched on with Steam closed, the variable goes in front of what the options of the game had, and what they had is kept"
OUT=$(MGVF_STEAM_RUNNING=1 gfrow off 4242) && RC=0 || RC=$?
check '[ "$RC" = 1 ] && has "$OUT" "Quit it, then turn it off" && [ "$(gfrow status 4242)" = "on, switched on here" ]' "nor switched off with Steam open"
check '[ "$(gfrow off 4242)" = off ] && cmp -s "$GFV" "$T/localconfig.before" && [ ! -e "$GFJ" ]' "switched off, the settings of Steam are byte for byte what they were"
check '/usr/bin/grep -qx "4242 NOTPROTON_MGF_CONTROLS off" "$SUPPORT/MacGameFix/notproton-rows.applied"' "and it is noted as switched off, where the agent reads which rows it may switch on"
check '[ "$(gfrow on 4343)" = "on, switched on here" ] && /usr/bin/grep -q "\"NOTPROTON_MGF_CONTROLS=1 %command%\"" "$GFV" && [ "$(gfrow off 4343)" = off ] && /usr/bin/grep -q "\"LaunchOptions\" \"\"" "$GFV" && [ "$(/usr/bin/grep -v "\"LaunchOptions\" \"\"" "$GFV")" = "$(cat "$T/localconfig.before")" ]' "a game with no launch options gets them, and switched off is left with empty ones, as Steam writes them, and nothing else changed"
sed -i '' 's|"MTL_HUD_ENABLED=0 %command%"|"NOTPROTON_MGF_CONTROLS=1 MTL_HUD_ENABLED=0 %command%"|' "$GFV"
OUT=$(gfrow off 4242) && RC=0 || RC=$?
check '[ "$(gfrow status 4242)" = on ] && [ "$RC" = 1 ] && has "$OUT" "Game Feel did not switch it on" && /usr/bin/grep -q "NOTPROTON_MGF_CONTROLS=1 MTL_HUD_ENABLED=0" "$GFV"' "a row the player switched on in Steam reads on, and is theirs to switch off there"
# A game whose options run a program of another fix before the game (a mod tool's play script):
# the row in front of it is read, and where it is not there Game Feel does not write past a program.
cp "$T/localconfig.before" "$GFV"
sed -i '' 's|"MTL_HUD_ENABLED=0 %command%"|"NOTPROTON_MGF_CONTROLS=1 MTL_HUD_ENABLED=0 \\"/x/play.sh\\" %command%"|' "$GFV"
check '[ "$(gfrow status 4242)" = on ]' "a row in front of another program in the launch options reads on"
sed -i '' 's|"NOTPROTON_MGF_CONTROLS=1 MTL_HUD_ENABLED=0 |"MTL_HUD_ENABLED=0 |' "$GFV"
OUT=$(gfrow on 4242) && RC=0 || RC=$?
check '[ "$(gfrow status 4242)" = off ] && [ "$RC" = 1 ] && has "$OUT" "start with a program" && /usr/bin/grep -q "\"MTL_HUD_ENABLED=0 .*play.sh.* %command%\"" "$GFV"' "without it the game reads off, and Game Feel does not write options that run a program: it says to set them by hand"
cp "$T/localconfig.before" "$GFV"
OUT=$(gfrow on 4545) && RC=0 || RC=$?
check '[ "$RC" = 1 ] && has "$OUT" "Start it once in Steam first" && cmp -s "$GFV" "$T/localconfig.before"' "a game Steam has no settings for yet is not switched on, and says to start it once"
check 'has "$(gfrow status 4444)" "not for notproton-26.3: The controls are not made for this game'"'"'s CrossOver (26.3.0.39832): they are for NotProton'"'"'s CrossOver 27 tools" && has "$(gfrow status 4747)" "not for notproton-fex-rosetta-49999: The controls are not checked yet on this game'"'"'s CrossOver (27.0.0.49999-fex, Rosetta)" && has "$(gfrow status 4646)" "not for this game" && has "$(gfrow status 4646)" "In CrossOver the controls are its own modules"' "a game on a tool the row is not for is told why: its CrossOver is left out (26.3), or is not checked yet; on no NotProton tool, why NotProton is the controls' way"
check '[ "$(gfrow status 18155907846443630592)" = "a game added to Steam" ]' "a game added to Steam keeps its options elsewhere: it is pointed to Steam"
"$BIN" --plugins-remove NOTPROTON_MGF_CONTROLS >/dev/null
check '[ "$(gfrow status 4242)" = "not installed" ]' "with the plugin removed from NotProton, the row is not offered for a game"
"$BIN" --plugins-install NOTPROTON_MGF_CONTROLS >/dev/null
rm -rf "$PSTEAM/userdata" "$PSTEAM/config" "$SUPPORT/MacGameFix/notproton-rows" "$SUPPORT/MacGameFix/notproton-rows.applied"
mv "$T/catalog-aside" "$SUPPORT/MacGameFix/catalog"
# The plugins' libraries are part of the plugins catalog (fixes/build-plugins.sh): a newer catalog's
# library reaches NotProton with no new app, and a library a catalog does not have is the app's own.
# They stay files of the fixes catalog too, where a MacGameFix from before the plugins catalog reads them.
mv "$SUPPORT/MacGameFix/catalog" "$T/catalog-aside"
check '[ -f "$NPLIB/mgf-shaders.dylib" ] && [ -f "$NPLIB/mgf-controls.dylib" ] && [ ! -e "$NPLIB/notproton-plugins" ] && /usr/bin/python3 -c "import json,sys; f=json.load(open(sys.argv[1]))[\"files\"]; sys.exit(0 if all(n in f for n in (\"mgf-shaders.dylib\", \"mgf-controls.dylib\", \"tcp-noopt.dylib\", \"d3dmetal-freeze.dylib\", \"d3dmetal-notifier.dylib\")) else 1)" "$NPLIB/catalog.json"' "the five plugin libraries are files of the fixes catalog, by name and hash, and no longer a folder of the app"
check '/usr/bin/python3 -c "import json,sys; f=json.load(open(sys.argv[1]))[\"files\"]; sys.exit(0 if all(n in f for n in (\"notproton-plugins.json\", \"controls-checked.json\", \"mgf-shaders.dylib\", \"mgf-controls.dylib\", \"mgf-winedevice-fex.exe\", \"tcp-noopt.dylib\", \"d3dmetal-freeze.dylib\", \"d3dmetal-notifier.dylib\", \"libgstopus.dylib\", \"libgstvpx.dylib\", \"notproton-rosetta-pipeline-cache.dylib\")) and \"games.json\" not in f else 1)" "$NPLIB/plugins.json"' "and of the plugins catalog, with the rows' definitions, the decoders, the controls' program and their checks"
"$BIN" --rows-keep >/dev/null
check 'cmp -s "$NPLIB/mgf-shaders.dylib" "$NPP/mgf-shaders.dylib" && [ "$("$BIN" --rows-keep)" = "rows: nothing to do" ]' "with no other catalog, NotProton has the library the app carries"
mkdir -p "$SUPPORT/MacGameFix/catalog/4200000000"
printf '{"version": 4200000000, "minimumApp": "1.0.0", "files": {}}\n' > "$SUPPORT/MacGameFix/catalog/4200000000/catalog.json"
cp "$NPLIB/tcp-noopt.dylib" "$SUPPORT/MacGameFix/catalog/4200000000/mgf-shaders.dylib"
ln -s 4200000000 "$SUPPORT/MacGameFix/catalog/current"
check 'has "$("$BIN" --plugins-report)" "Shader cache: in place" && [ "$("$BIN" --rows-keep)" = "rows: nothing to do" ]' "a newer fixes catalog with another build of a plugin's library changes nothing: this app reads the plugins catalog"
rm -rf "$SUPPORT/MacGameFix/catalog"
PCAT="$SUPPORT/MacGameFix/plugins-catalog"
mkdir -p "$PCAT/4200000000"
printf '{"version": 4200000000, "minimumApp": "1.0.0", "files": {}}\n' > "$PCAT/4200000000/plugins.json"
cp "$NPLIB/tcp-noopt.dylib" "$PCAT/4200000000/mgf-shaders.dylib"
ln -s 4200000000 "$PCAT/current"
check 'has "$("$BIN" --plugins-report)" "Shader cache: update available" && has "$(MGVF_STEAM_RUNNING=1 "$BIN" --rows-keep)" "Shaders kept whole library: put in place" && cmp -s "$PCAT/4200000000/mgf-shaders.dylib" "$NPP/mgf-shaders.dylib" && cmp -s "$NPLIB/tcp-noopt.dylib" "$NPP/tcp-noopt.dylib" && cmp -s "$NPLIB/mgf-controls.dylib" "$NPP/mgf-controls.dylib"' "a newer plugins catalog with another build of a library puts that one into NotProton, with Steam open too; a library it does not have, and the rows' definitions, stay the ones of the app"
rm -rf "$PCAT"
check 'has "$("$BIN" --rows-keep)" "Shaders kept whole library: put in place" && cmp -s "$NPLIB/mgf-shaders.dylib" "$NPP/mgf-shaders.dylib"' "and without that catalog the library of the app goes back"
mv "$T/catalog-aside" "$SUPPORT/MacGameFix/catalog"

# The plugins' own catalog (CatalogKind.plugins): what each row says, as data, with every file a row
# brings. Each plugin has a version of its own, and says which NotProton and CrossOver it is made for.
echo "== the NotProton plugins' catalog"
PVER=$(/usr/bin/python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['version'])" "$NPLIB/plugins.json")
pcatalog() { # pcatalog <name> <version> <python>: the app's plugins catalog, its definitions changed by the python (d, plugins, by), signed
  rm -rf "$T/$1" "$T/$1.release"; mkdir -p "$T/$1"
  /usr/bin/python3 - "$NPLIB" "$T/$1" "$2" "$3" <<'PY'
import hashlib, json, pathlib, shutil, sys
res, out, version, edit = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
m = json.load(open(res / "plugins.json"))
for n in m["files"]: shutil.copy(res / n, out / n)
d = json.load(open(out / "notproton-plugins.json"))
plugins = d["plugins"]
by = {p["id"]: p for p in plugins}
exec(edit)
json.dump(d, open(out / "notproton-plugins.json", "w"))
m["version"] = version
# The built catalog asks for the release's app (2.1.1); this test app has the repository's number.
m["minimumApp"] = __import__("os").environ.get("PCAT_MIN", "2.0.0")
m["notes"] = "Shader cache: a test's line."
m["files"] = {n: hashlib.sha256((out / n).read_bytes()).hexdigest() for n in m["files"]}
json.dump(m, open(out / "plugins.json", "w"))
PY
  "$BIN" --make-catalog "$T/$1.release" --key "$T/test.key" --from "$T/$1" >/dev/null
}
ptake() { update "$T/$1.release" --kind plugins --pubkey "$PUB"; }
"$BIN" --plugins-install NOTPROTON_MGF_SHADERS >/dev/null; "$BIN" --plugins-install NOTPROTON_TCP_NOOPT >/dev/null; "$BIN" --rows-keep >/dev/null
OUT=$("$BIN" --plugins-report)
check 'has "$OUT" "plugins catalog: $PVER" && has "$OUT" "version | Shader cache | 1.0.0" && has "$OUT" "version | Red Dead Online | 1.0.0" && /usr/bin/grep -qx "NOTPROTON_MGF_SHADERS 1.0.0" "$NPNOTE"' "each plugin has a version of its own: the report says it, and the note of what is installed records the one that went in"
check 'has "$OUT" "works with | Unreal Engine videos | NotProton 1.3.1 and later; CrossOver 26.3, 27.0.0.41303, 27.0.0.41428, and 27.0.0.41531" && has "$OUT" "works with | Video codecs | NotProton 1.3.1 and later; CrossOver 27.0.0.41303, 27.0.0.41428, and 27.0.0.41531" && has "$OUT" "works with | Shader cache | NotProton 1.3.1 and later" && has "$OUT" "works with | DualSense controllers | NotProton 1.3.1 and later; CrossOver "' "and which NotProton and CrossOver each build is made for: from the first version of the table where it names no range, and the controls from their checks"
check 'has "$("$BIN" --updates-report 2>&1)" "plugins | catalog $PVER"' "Settings shows the plugins catalog in use beside the fixes' and the modules'"
check 'has "$(update "$T/release" --kind plugins --pubkey "$PUB")" "The NotProton plugins are up to date (catalog $PVER)." && [ ! -e "$PCAT" ]' "a release from before the plugins catalog has none: that reads as up to date, not as a failure"
# One that asks for a newer MacGameFix than this one is refused, and nothing is taken: so a 2.1.0 app
# keeps its plugins' catalog when the one for 2.1.1 comes (Audio at any output rate's two files).
PNEXT="$(/usr/bin/python3 -c "import plistlib,sys; v=plistlib.load(open(sys.argv[1],'rb'))['CFBundleShortVersionString'].split('.'); v[-1]=str(int(v[-1])+1); print('.'.join(v))" "$HERE/MacGameFix.app/Contents/Info.plist")"
PCAT_MIN="$PNEXT" pcatalog pcnext 4300000000 'pass'
check 'has "$(ptake pcnext)" "need MacGameFix $PNEXT or later" && [ ! -e "$PCAT/current" ] && has "$("$BIN" --plugins-report)" "plugins catalog: $PVER"' "a plugins catalog that asks for a newer MacGameFix is refused, and the one in use stays"
pcatalog pc1 4300000001 'by["NOTPROTON_MGF_SHADERS"].update(version="1.1.0", changes="Starts faster.", description=by["NOTPROTON_MGF_SHADERS"]["description"] + " Now.")'
cp -R "$T/pc1.release" "$T/pc1-changed"; printf 'x' >> "$T/pc1-changed/plugins.zip"
FIXESNOW="$(readlink "$SUPPORT/MacGameFix/catalog/current")"
check 'has "$(update "$T/pc1-changed" --kind plugins --pubkey "$PUB")" "plugins.zip does not match" && has "$(update "$T/pc1.release" --kind plugins)" "not signed" && [ ! -e "$PCAT/current" ]' "a changed plugins.zip is refused, and one signed with another key"
check 'has "$(ptake pc1)" "New NotProton plugins installed: catalog 4300000001." && [ "$(readlink "$PCAT/current")" = 4300000001 ] && [ "$(readlink "$SUPPORT/MacGameFix/catalog/current")" = "$FIXESNOW" ]' "a signed plugins catalog is taken, into its own folder, and the fixes' catalog is not touched"
OUT=$("$BIN" --plugins-report)
check 'has "$OUT" "plugins catalog: 4300000001" && has "$OUT" "Shader cache: update available" && has "$OUT" "version | Shader cache | 1.0.0 → 1.1.0" && has "$OUT" "version | Red Dead Online | 1.0.0" && has "$OUT" "Red Dead Online: in place" && has "$OUT" "button: Update All, 1 has an update."' "its changed row is an update of that plugin alone, from its version to the new one"
check 'has "$(MGVF_STEAM_RUNNING=1 "$BIN" --rows-keep)" "Shaders kept whole row: written" && /usr/bin/grep -q "^description = .* Now\.$" "$NPP/mgf-shaders.conf" && /usr/bin/grep -qx "NOTPROTON_MGF_SHADERS 1.1.0" "$NPNOTE" && /usr/bin/grep -qx "NOTPROTON_TCP_NOOPT 1.0.0" "$NPNOTE" && has "$("$BIN" --plugins-report)" "version | Shader cache | 1.1.0"' "the next pass writes the catalog's row, with Steam open too, and notes the new version"
# The agent takes a newer one as it takes the fixes: looked for once a day, taken on its own.
pcatalog pc2 4300000002 'by["NOTPROTON_MGF_SHADERS"].update(version="1.2.0", description=by["NOTPROTON_MGF_SHADERS"]["description"] + " Again.")'
cp "$SUPPORT/MacGameFix/automatic.json" "$T/automatic.before" 2>/dev/null || true
cp "$SUPPORT/MacGameFix/agent-state.json" "$T/agent-state.before" 2>/dev/null || true
printf '{"updates":true}' > "$SUPPORT/MacGameFix/automatic.json"
/usr/bin/python3 - "$SUPPORT/MacGameFix/agent-state.json" <<'PY'
import json, os, sys
d = json.load(open(sys.argv[1])) if os.path.exists(sys.argv[1]) else {}
d["lastPluginsCheck"] = -1e9; d["lastUpdateCheck"] = 1e10; d["lastModulesCheck"] = 1e10
json.dump(d, open(sys.argv[1], "w"))
PY
OUT=$(MACGAMEFIX_CATALOG_SOURCE="$T/pc2.release" MACGAMEFIX_CATALOG_PUBKEY="$PUB" "$BIN" --agent-once 2>&1)
check 'has "$OUT" "The NotProton plugins were updated. Shader cache: a test'"'"'s line." && [ "$(readlink "$PCAT/current")" = 4300000002 ] && /usr/bin/grep -qx "NOTPROTON_MGF_SHADERS 1.2.0" "$NPNOTE" && /usr/bin/grep -q "^description = .* Again\.$" "$NPP/mgf-shaders.conf"' "the agent takes a newer plugins catalog on its own and says what it brings, and the same pass puts the plugin's new version in"
if [ -f "$T/automatic.before" ]; then cp "$T/automatic.before" "$SUPPORT/MacGameFix/automatic.json"; else rm -f "$SUPPORT/MacGameFix/automatic.json"; fi
if [ -f "$T/agent-state.before" ]; then cp "$T/agent-state.before" "$SUPPORT/MacGameFix/agent-state.json"; else rm -f "$SUPPORT/MacGameFix/agent-state.json"; fi
# Two builds of one plugin, each for its NotProton versions: the app takes the one made for the
# NotProton installed.
pcatalog pc3 4300000003 'old = by["NOTPROTON_TCP_NOOPT"]; new = dict(old, version="2.0.0", description=old["description"] + " Rebuilt.", worksWith={"notproton": {"from": "1.4.0"}}); old["worksWith"] = {"notproton": {"from": "1.3.0", "to": "1.3.9"}}; plugins.append(new)'
check 'has "$(ptake pc3)" "catalog 4300000003"' "a catalog with two builds of one plugin is taken"
OUT=$("$BIN" --plugins-report)
check 'has "$OUT" "Red Dead Online: in place" && has "$OUT" "version | Red Dead Online | 1.0.0" && has "$OUT" "works with | Red Dead Online | NotProton 1.3.0 to 1.3.9" && [ "$(printf "%s\n" "$OUT" | /usr/bin/grep -c "^Red Dead Online: ")" = 1 ]' "on NotProton 1.3.0 the build made for 1.3.0 to 1.3.9 is the plugin, once"
OUT=$(MGVF_NOTPROTON_VERSION=1.4.2 "$BIN" --plugins-report)
check 'has "$OUT" "Red Dead Online: update available" && has "$OUT" "version | Red Dead Online | 1.0.0 → 2.0.0" && has "$OUT" "works with | Red Dead Online | NotProton 1.4.0 and later"' "on NotProton 1.4.2 the build made for 1.4.0 and later is, as an update of the one installed"
# A plugin whose only build is made for another NotProton is not offered, and the one already in
# NotProton stays as it is.
pcatalog pc4 4300000004 'by["NOTPROTON_TCP_NOOPT"].update(version="3.0.0", description="Another.", worksWith={"notproton": {"from": "9.0.0"}})'
check 'has "$(ptake pc4)" "catalog 4300000004"' "a catalog whose build of a plugin is for a later NotProton is taken"
cp "$NPP/60-red-dead-online.conf" "$T/rdo.before"
OUT=$("$BIN" --plugins-report)
check 'has "$OUT" "Red Dead Online: not offered, made for NotProton 9.0.0 and later, and this one is 1.3.1" && has "$OUT" "version | Red Dead Online | 1.0.0" && has "$OUT" "works with | Red Dead Online | NotProton 9.0.0 and later"' "a build made for another NotProton is not offered, says for which it is made, and the one in NotProton keeps its version"
check '! has "$(MGVF_STEAM_RUNNING=1 "$BIN" --rows-keep)" "Red Dead Online" && cmp -s "$NPP/60-red-dead-online.conf" "$T/rdo.before" && [ -f "$NPP/tcp-noopt.dylib" ] && /usr/bin/grep -qx "NOTPROTON_TCP_NOOPT 1.0.0" "$NPNOTE"' "and the one already in NotProton stays as it is, row, library and noted version"
"$BIN" --plugins-remove NOTPROTON_TCP_NOOPT >/dev/null
"$BIN" --plugins-install NOTPROTON_TCP_NOOPT >/dev/null || true
check '[ ! -e "$NPT" ] && /usr/bin/grep -qx "NOTPROTON_TCP_NOOPT waiting" "$NPNOTE" && has "$("$BIN" --plugins-report)" "Red Dead Online: not offered, made for NotProton 9.0.0 and later"' "removed and asked for again, it is not put in: it waits for a build made for this NotProton"
# Definitions of a layout this app does not know are not read: the app goes on with its own.
pcatalog pc5 4300000005 'd["schema"] = 2; plugins.clear()'
check 'has "$(ptake pc5)" "catalog 4300000005" && [ "$("$BIN" --plugins-report | /usr/bin/grep -c "^version | ")" -ge 2 ] && has "$("$BIN" --plugins-report)" "plugins catalog: 4300000005"' "definitions of a newer schema than the app reads are left alone, and the app's own are used"
check 'has "$(MGVF_STEAM_RUNNING=1 "$BIN" --rows-keep)" "Red Dead Online row: written" && [ -f "$NPT" ] && /usr/bin/grep -qx "NOTPROTON_TCP_NOOPT 1.0.0" "$NPNOTE"' "and with a build that fits this NotProton again, the plugin that waited goes in"
rm -rf "$PCAT"
"$BIN" --plugins-install NOTPROTON_TCP_NOOPT >/dev/null; "$BIN" --rows-keep >/dev/null
OUT=$("$BIN" --plugins-report)
check 'has "$OUT" "plugins catalog: $PVER" && has "$OUT" "Shader cache: in place" && has "$OUT" "Red Dead Online: in place" && /usr/bin/grep -qx "NOTPROTON_MGF_SHADERS 1.0.0" "$NPNOTE" && cmp -s "$NPLIB/tcp-noopt.dylib" "$NPP/tcp-noopt.dylib"' "without a downloaded catalog the app's own plugins are back, each at its version"
# Engine fixes, the row for every game: the catalog's script writes it, into the file the games' installers share.
NPS="$NPP/mgf-shared.conf"; NPE="$NPP/mgf-engine.dylib"; NPRES="$HERE/MacGameFix.app/Contents/Resources"
check 'has "$("$BIN" --plugins-report)" "Engine fixes: not offered, this catalog of fixes has no installer for it"' "a downloaded catalog from before the installer existed does not offer Engine fixes"
# The app's own catalog from here: the downloaded one of the tests above is put back after.
mv "$SUPPORT/MacGameFix/catalog" "$T/catalog-aside"
# What the window makes of the script's own words (NotProtonPlugins.scriptSaid), with a catalog whose
# installer of Engine fixes says what "$T/every-mode" asks for: an error with the line set in under
# it is one line, a script that exits with an error and says none ends with its reason, and a row
# left out for an older NotProton stays under the list. The catalog is taken out after.
mkdir -p "$SUPPORT/MacGameFix/catalog/4999999999"
printf '{"version": 4999999999, "minimumApp": "1.0.0", "files": {}}\n' > "$SUPPORT/MacGameFix/catalog/4999999999/catalog.json"
for f in notproton-versions.json notproton-rows.json steam-launch-options.pl; do [ -f "$NPRES/$f" ] && cp "$NPRES/$f" "$SUPPORT/MacGameFix/catalog/4999999999/"; done
cat > "$SUPPORT/MacGameFix/catalog/4999999999/notproton-every-game.sh" <<FAKE
#!/bin/bash
case "\$1" in --status) echo absent; exit 0 ;; --adopt|--list) exit 0 ;; esac
case "\$(cat "$T/every-mode")" in
  rows) echo "error: NotProton reads at most 512 plugin rows, and with these there would be more." >&2
        echo "       Remove a plugin you do not use in NotProton's Plugins page; nothing was changed." >&2; exit 1 ;;
  cp) echo "NotProton: 1 row(s) for every game"; echo "cp: mgf-engine.dylib: Permission denied" >&2; exit 1 ;;
  old) echo "  NotProton: the row Engine fixes is left out: the NotProton in Steam does not read requires. Update NotProton, then install again."; echo "Installed." ;;
esac
FAKE
chmod +x "$SUPPORT/MacGameFix/catalog/4999999999/notproton-every-game.sh"
ln -s 4999999999 "$SUPPORT/MacGameFix/catalog/current"
echo rows > "$T/every-mode"
OUT=$("$BIN" --plugins-install NOTPROTON_MGF_ENGINE 2>&1 || true)
check 'has "$OUT" "Engine fixes: error: NotProton reads at most 512 plugin rows, and with these there would be more. Remove a plugin you do not use in NotProton'"'"'s Plugins page; nothing was changed." && [ "$(printf "%s\n" "$OUT" | /usr/bin/grep -c "^Engine fixes: ")" = 1 ] && has "$(printf "%s\n" "$OUT" | "$BIN" --plugins-outcome install done)" "Remove a plugin you do not use"' "a script's error and the line set in under it are one line, and the plugins section says both"
echo cp > "$T/every-mode"
OUT=$("$BIN" --plugins-install NOTPROTON_MGF_ENGINE 2>&1 || true)
check 'has "$OUT" "Engine fixes: NotProton: 1 row(s) for every game" && has "$OUT" "Engine fixes: its installer failed: cp: mgf-engine.dylib: Permission denied" && ! has "$OUT" "Engine fixes: cp: " && has "$(printf "%s\n" "$OUT" | "$BIN" --plugins-outcome install done)" "Engine fixes: its installer failed: cp: mgf-engine.dylib: Permission denied"' "a script that exits with an error and says none is named as failed, with its last line as the reason, and the section shows it"
echo old > "$T/every-mode"
OUT=$("$BIN" --plugins-install NOTPROTON_MGF_ENGINE 2>&1 || true)
check 'has "$OUT" "Engine fixes: NotProton: the row Engine fixes is left out:" && [ "$(printf "%s\n" "$OUT" | "$BIN" --plugins-outcome install done | head -n 1)" = "Engine fixes: NotProton: the row Engine fixes is left out: the NotProton in Steam does not read requires. Update NotProton, then install again." ]' "a row the script left out for an older NotProton stays under the plugins list, with what to do"
rm -rf "$SUPPORT/MacGameFix/catalog"
check '[ -x "$NPRES/notproton-every-game.sh" ] && [ -f "$NPRES/mgf-engine.dylib" ] && has "$("$BIN" --plugins-report)" "Engine fixes: not installed" && [ ! -e "$NPS" ]' "the app carries the installer of the rows for every game, and nothing of them is there before an install"
check 'has "$(MGVF_STEAM_RUNNING=1 "$BIN" --plugins-install || true)" "Steam is open" && [ ! -e "$NPS" ] && [ ! -e "$NPE" ]' "with every other plugin installed, Engine fixes alone still waits for Steam to close"
OUT=$("$BIN" --plugins-install)
check 'has "$OUT" "Engine fixes: NotProton: 1 row(s) for every game" && has "$(cat "$NPS")" "[NOTPROTON_MGF_ENGINE]" && ! /usr/bin/grep -q "^apps" "$NPS" && has "$(cat "$NPS")" "requires = Library/Application Support/notproton/plugins/mgf-engine.dylib" && cmp -s "$NPRES/mgf-engine.dylib" "$NPE" && has "$("$BIN" --plugins-report)" "Engine fixes: in place" && [ "$("$BIN" --plugins-install)" = "plugins: nothing to do" ]' "the install puts Engine fixes on every game's page, with no game's fix installed, and its library beside it"
# Removed as any other plugin; where a game's fix uses the row it stays, and the removal says so.
OUT=$(MGVF_STEAM_RUNNING=1 "$BIN" --plugins-remove NOTPROTON_MGF_ENGINE) && RC=0 || RC=$?
check '[ "$RC" = 1 ] && has "$OUT" "Steam is open" && [ -f "$NPS" ]' "Engine fixes is not removed with Steam open"
check '[ "$("$BIN" --plugins-remove NOTPROTON_MGF_ENGINE)" = "Engine fixes: removed" ] && [ ! -e "$NPS" ] && [ ! -e "$NPE" ] && [ ! -e "$NPP/mgf-every-game.uses" ] && has "$("$BIN" --plugins-report)" "Engine fixes: not installed" && [ "$(MGVF_STEAM_RUNNING=1 "$BIN" --rows-keep)" = "rows: nothing to do" ] && [ ! -e "$NPS" ]' "removed with both closed, its file, its library and its note are gone, and no pass puts it back"
"$BIN" --plugins-install NOTPROTON_MGF_ENGINE >/dev/null
printf '# MacGameFix writes this file for app 4080220 and removes it with the fix; edits do not last.\n# shared rows: NOTPROTON_MGF_ENGINE\n' > "$NPP/mgf-4080220.uses"
check 'has "$("$BIN" --plugins-report)" "Engine fixes: in place" && has "$("$BIN" --plugins-remove NOTPROTON_MGF_ENGINE)" "Engine fixes: NotProton: the row stays, the fix of 1 game(s) uses it" && has "$(cat "$NPS")" "[NOTPROTON_MGF_ENGINE]" && [ -f "$NPE" ]' "installed by its id; and removed while a game's fix uses it, the row and the library stay for that game, and the removal says so"
rm -f "$NPP/mgf-4080220.uses"; "$BIN" --plugins-install NOTPROTON_MGF_ENGINE >/dev/null
echo "description = edited by hand" >> "$NPS"
check 'has "$("$BIN" --plugins-report)" "Engine fixes: update available" && has "$(MGVF_STEAM_RUNNING=1 "$BIN" --rows-keep)" "Engine fixes: " && ! /usr/bin/grep -q "edited by hand" "$NPS" && has "$("$BIN" --plugins-report)" "Engine fixes: in place"' "once installed it is kept current by the agent's pass, with Steam open too"
printf 'not a build of ours' > "$NPE"
check 'has "$("$BIN" --rows-keep)" "Engine fixes: error: mgf-engine.dylib in NotProton'"'"'s plugins folder is not one MacGameFix shipped; nothing was changed." && [ "$(cat "$NPE")" = "not a build of ours" ]' "a library there that MacGameFix never shipped is left as it is, and the pass says so"
rm -f "$NPS" "$NPE"
check 'has "$("$BIN" --plugins-report)" "Engine fixes: not installed" && [ "$(MGVF_STEAM_RUNNING=1 "$BIN" --rows-keep)" = "rows: nothing to do" ] && [ ! -e "$NPS" ]' "deleted in NotProton, it stays out as well"
rm -f "$NPP/mgf-every-game.uses"
# A Mac from before the notes, where a game's fix put Engine fixes in: the first pass takes it as
# installed, as it does the plugins whose rows are there.
rm -f "$NPNOTE"
printf '# MacGameFix writes this file for app 4080220 and removes it with the fix; edits do not last.\n# shared rows: NOTPROTON_MGF_ENGINE\n' > "$NPP/mgf-4080220.uses"
( HOME="$MACGAMEFIX_HOME"; . "$NPRES/notproton-plugins.sh"; NP_SHARED_TEMPLATE="$NPRES/np-plugin-shared.conf"; NP_SHARED_GROUP=""; np_shared_write ); cp "$NPRES/mgf-engine.dylib" "$NPE"
check 'has "$("$BIN" --plugins-report)" "Engine fixes: not installed" && [ "$(MGVF_STEAM_RUNNING=1 "$BIN" --rows-keep)" = "rows: nothing to do" ] && [ -f "$NPP/mgf-every-game.uses" ] && [ "$("$BIN" --plugins-report | /usr/bin/grep -c ": in place$")" = 13 ]' "on a Mac from before the notes, what is already there is taken as installed: Engine fixes a game's fix put in, and the twelve plugins"
rm -f "$NPP/mgf-4080220.uses" "$NPP/mgf-every-game.uses" "$NPS" "$NPE"
mv "$T/catalog-aside" "$SUPPORT/MacGameFix/catalog"
rm -f "$NPHOST"
OUT=$("$BIN" --rows-keep)
check 'has "$OUT" "D3DMetal freeze row: taken out, NotProton'"'"'s plugin host is not installed" && [ ! -e "$NPZ" ] && [ ! -e "$NPN" ] && [ ! -e "$NPT" ] && [ ! -e "$NPC" ] && has "$OUT" "Unreal video row: taken out, NotProton'"'"'s plugin host is not installed" && [ ! -e "$NPU" ] && has "$OUT" "Utawarerumono row: taken out, NotProton'"'"'s plugin host is not installed" && [ ! -e "$NPW" ]' "with the plugin host gone, the library rows come out, and so do the Unreal and Utawarerumono rows, whose patches NotProton skips without it"
: > "$NPHOST"; "$BIN" --rows-keep >/dev/null
printf '      split("label description section on off depends requires inject env type choice default apps", f, " ")\n' > "$CT/notproton-a/run"
OUT=$("$BIN" --rows-keep)
check 'has "$OUT" "Unreal video row: taken out, the NotProton in Steam does not read patch" && [ ! -e "$NPU" ] && has "$OUT" "Utawarerumono row: taken out, the NotProton in Steam does not read patch" && [ ! -e "$NPW" ]' "with the plugin host back, a NotProton that does not read patch loses the Unreal and Utawarerumono rows"
rm -f "$NPHOST"
printf '[NOTPROTON_D3DMETAL_NODEGUARD]\nlabel = Written by hand\non = 1\n' > "$NPZ"
"$BIN" --rows-keep >/dev/null
check 'has "$(cat "$NPZ")" "label = Written by hand"' "a file MacGameFix did not write stays where its plugin cannot work"
rm -f "$NPZ" "$NPP"/*.dylib "$NPF" "$NPD" "$NPV" "$NPR" "$NPNOTE"
rm -rf "$CT"
unset MACGAMEFIX_CPUS MACGAMEFIX_DISPLAY MGVF_STEAM_RUNNING MGVF_NOTPROTON_RUNNING MGVF_NOTPROTON_VERSION

echo "== NotProton plugins as packages"
# A plugin's files written into a folder of their own, as the app installs them (PluginPackages),
# and one zip of each (package-plugins.sh). From a home with no Steam and no NotProton, as the
# packager runs it: a package does not depend on what the Mac it is made on has.
PK="$T/packages"; PKH="$T/package-home"; mkdir -p "$PKH"
pk() { MACGAMEFIX_HOME="$PKH" "$BIN" "$@"; }
R=$(pk --plugin-packages)
check '[ "$(printf "%s\n" "$R" | /usr/bin/grep -c .)" = 3 ] && has "$R" "NOTPROTON_MGF_CONTROLS | DualSense controllers | notproton-plugin-dualsense-controllers.zip" && has "$R" "NOTPROTON_MGF_SHADERS | " && has "$R" "NOTPROTON_MGF_ENGINE | Engine fixes | notproton-plugin-engine-fixes.zip" && ! has "$R" NOTPROTON_TCP_NOOPT' "three plugins are packaged, and none of the four NotProton has taken as its own"
OUT=$(pk --plugin-package NOTPROTON_MGF_CONTROLS "$PK/c")
check '[ "$OUT" = "$(printf "mgf-controls.conf\nmgf-controls.dylib")" ] && [ "$(ls "$PK/c" | tr "\n" " ")" = "mgf-controls.conf mgf-controls.dylib " ]' "a package is the row and the library it requires, and nothing else"
check 'head -1 "$PK/c/mgf-controls.conf" | /usr/bin/grep -qE "^# MacGameFix plugin package: DualSense controllers, fixes catalog [0-9]+$" && [ "$(sed -n 2p "$PK/c/mgf-controls.conf")" = "[NOTPROTON_MGF_CONTROLS]" ]' "its first line says what the package is and which catalog it was cut from, the row under it"
check '! /usr/bin/grep -q "_FEX\|variants" "$PK/c/mgf-controls.conf"' "a package has the plugin's own row alone: its variant is a file of this Mac"
check '/usr/bin/grep -qx "group = MacGameFix / Controllers" "$PK/c/mgf-controls.conf" && /usr/bin/grep -qx "requires = Library/Application Support/notproton/plugins/mgf-controls.dylib" "$PK/c/mgf-controls.conf" && cmp -s "$PK/c/mgf-controls.dylib" "$NPLIB/mgf-controls.dylib"' "the row has its group and names its library where NotProton keeps plugins; the library is the one the app carries"
pk --plugin-package NOTPROTON_MGF_SHADERS "$PK/s" >/dev/null
check '[ "$(/usr/bin/grep -c "^improves = " "$PK/s/mgf-shaders.conf")" = 3 ]' "the games a row is for are in it, with no NotProton on the Mac to ask what it reads"
OUT=$(pk --plugin-package NOTPROTON_MGF_ENGINE "$PK/e")
check '[ "$OUT" = "$(printf "mgf-engine.dylib\nmgf-every-game.uses\nmgf-shared.conf")" ] && cmp -s "$PK/e/mgf-engine.dylib" "$NPLIB/mgf-engine.dylib"' "Engine fixes is what its installer writes: the rows, the note that they are for every game, and the library"
check '[ "$(/usr/bin/grep -c "^\[" "$PK/e/mgf-shared.conf")" = 1 ] && /usr/bin/grep -qx "\[NOTPROTON_MGF_ENGINE\]" "$PK/e/mgf-shared.conf" && /usr/bin/grep -q "^needed_for = " "$PK/e/mgf-shared.conf" && ! /usr/bin/grep -q "^apps = " "$PK/e/mgf-shared.conf" && /usr/bin/grep -qx "group = MacGameFix / Game fixes" "$PK/e/mgf-shared.conf"' "one row, for every game, with the games it is needed for and its group; no row of one game's fix"
check '[ ! -e "$PKH/Library/Application Support/notproton" ] && [ ! -e "$PKH/Library/Application Support/Steam" ]' "nothing was written where NotProton or Steam would be"
OUT=$(pk --plugin-package NOTPROTON_TCP_NOOPT "$PK/x") && RC=0 || RC=$?
check '[ "$RC" = 1 ] && has "$OUT" "is no plugin MacGameFix packages" && [ ! -e "$PK/x" ]' "a plugin that is not packaged is refused, and no folder is made"
OUT=$(pk --plugin-package NOTPROTON_MGF_SHADERS "$PK/c") && RC=0 || RC=$?
check '[ "$RC" = 1 ] && has "$OUT" "is not empty" && [ "$(ls "$PK/c" | /usr/bin/grep -c .)" = 2 ]' "a folder with something in it is refused and left as it was"
# The other door: a Mac where the packages were unzipped into NotProton's folder, and MacGameFix came later.
# Its NotProton has the plugin host and reads every field, as one that loads these libraries does.
export MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1
mkdir -p "$CT/notproton-a"; : > "$NPHOST"
printf '      split("label description description_on section on off depends requires inject env overrides stage tools type choice min max step default suffix hide_crossover apps patch variants group improves needed_for", f, " ")\n' > "$CT/notproton-a/run"
# The catalog these tests downloaded is from before Engine fixes had an installer: the app's own stands in.
mv "$SUPPORT/MacGameFix/catalog" "$T/catalog-aside"
mv "$NPP" "$T/npp.before-packages"; mkdir -p "$NPP"; cp "$PK/c/"* "$PK/e/"* "$NPP/"
[ ! -f "$NPNOTE" ] || mv "$NPNOTE" "$T/npnote.before-packages"
"$BIN" --rows-keep >/dev/null
R=$("$BIN" --plugins-report)
check 'has "$R" "DualSense controllers: in place" && has "$R" "Engine fixes: in place" && has "$R" "Shader cache: not installed"' "MacGameFix takes the unzipped packages for its own, and no plugin that was not there"
check '[ "$(head -1 "$NPP/mgf-controls.conf")" = "[NOTPROTON_MGF_CONTROLS]" ] && [ "$(/usr/bin/grep -l "NOTPROTON_MGF_CONTROLS\]" "$NPP"/*.conf | /usr/bin/grep -c .)" = 1 ] && [ "$(/usr/bin/grep -l "NOTPROTON_MGF_ENGINE\]" "$NPP"/*.conf | /usr/bin/grep -c .)" = 1 ]' "under the same file names: each id is still in one file, now written as the app writes it"
rm -rf "$NPP" "$NPNOTE"; mv "$T/npp.before-packages" "$NPP"; [ ! -f "$T/npnote.before-packages" ] || mv "$T/npnote.before-packages" "$NPNOTE"
rm -rf "$CT" "$NPHOST"; unset MGVF_STEAM_RUNNING MGVF_NOTPROTON_RUNNING MGVF_NOTPROTON_VERSION
mv "$T/catalog-aside" "$SUPPORT/MacGameFix/catalog"
# The zips. A fake xcrun stands for Apple: nothing is sent anywhere.
ZP="$T/plugin-zips"; export MACGAMEFIX_NOTARY_CONF="$T/no-notary.conf"
OUT=$(/bin/bash "$HERE/package-plugins.sh" "$HERE/MacGameFix.app" "$ZP" 2>&1) && RC=0 || RC=$?
check '[ "$RC" = 0 ] && [ "$(ls "$ZP" | /usr/bin/grep -c "^notproton-plugin-.*\.zip$")" = 3 ] && (cd "$ZP" && /usr/bin/shasum -a 256 -c ./*.sha256 >/dev/null 2>&1) && has "$OUT" "not notarised: nothing was sent to Apple"' "the packager makes one zip a plugin, each with its checksum, and says nothing was sent to Apple"
mkdir -p "$T/unzipped" && /usr/bin/ditto -x -k "$ZP/notproton-plugin-dualsense-controllers.zip" "$T/unzipped"
check '[ "$(ls "$T/unzipped" | tr "\n" " ")" = "mgf-controls.conf mgf-controls.dylib " ] && cmp -s "$T/unzipped/mgf-controls.dylib" "$NPLIB/mgf-controls.dylib" && /usr/bin/codesign --verify --strict "$T/unzipped/mgf-controls.dylib" 2>/dev/null' "a zip is flat, as its files lie in NotProton's plugins folder, and the library in it still verifies"
mkdir -p "$T/fakebin"
printf '#!/bin/sh\necho "$@" >> "%s/xcrun.calls"\nprintf \047{"id": "11111111-2222-3333-4444-555555555555", "status": "%%s"}\\n\047 "$(cat "%s/xcrun.answer")"\n' "$T" "$T" > "$T/fakebin/xcrun"; chmod +x "$T/fakebin/xcrun"
echo Accepted > "$T/xcrun.answer"; : > "$T/xcrun.calls"
OUT=$(PATH="$T/fakebin:$PATH" /bin/bash "$HERE/package-plugins.sh" --notarize "$HERE/MacGameFix.app" "$T/plugin-zips-notarised" 2>&1) && RC=0 || RC=$?
check '[ "$RC" = 0 ] && [ "$(/usr/bin/grep -c "notarytool submit .*notproton-plugin-.*\.zip --keychain-profile" "$T/xcrun.calls")" = 3 ] && [ "$(printf "%s\n" "$OUT" | /usr/bin/grep -c "^    notarised$")" = 3 ] && [ "$(ls "$T/plugin-zips-notarised" | /usr/bin/grep -c "\.zip$")" = 3 ]' "with --notarize each zip is sent, and written once all three are accepted"
echo Invalid > "$T/xcrun.answer"
OUT=$(PATH="$T/fakebin:$PATH" /bin/bash "$HERE/package-plugins.sh" --notarize "$HERE/MacGameFix.app" "$T/plugin-zips-refused" 2>&1) && RC=0 || RC=$?
check '[ "$RC" = 1 ] && has "$OUT" "Apple did not notarise" && [ ! -e "$T/plugin-zips-refused" ]' "a zip Apple does not accept stops it, and nothing is written"
unset MACGAMEFIX_NOTARY_CONF
echo "== NotProton rows switched on per game"
# The catalog's table and Game Feel name rows for games (RowsByGame.swift); each one goes into the
# game's launch options once, where its plugin is in place, the game is in a Steam library and
# Steam is closed. MACGAMEFIX_LAUNCH_OPTIONS is a copy of the writer that does not look for the
# Mac's own Steam; MACGAMEFIX_ROWS_TABLE is the table this build carries.
export MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1
mkdir -p "$CT/notproton-a"
printf '      split("label description description_on section on off depends requires inject env overrides stage tools type choice min max step default suffix hide_crossover apps patch variants group improves needed_for", f, " ")\n' > "$CT/notproton-a/run"
# A NotProton that runs a row whose variant has nothing for the tool (plugin-pt3): the Audio at any
# output rate row, whose variant is all it brings, is offered only there.
printf '      np_feat_log "$np_feat_vk has no variant for this tool, runs without one"\n' >> "$CT/notproton-a/run"
: > "$NPHOST"
RG="$MACGAMEFIX_HOME/Library/Application Support/Steam"; RGVDF="$RG/userdata/1/config/localconfig.vdf"
mktools
mkdir -p "$RG/steamapps" "$(dirname "$RGVDF")"
for a in 387290 4115450 1174180 4080220 2483190; do printf '"AppState"\n{\n\t"appid"\t\t"%s"\n\t"name"\t\t"Game %s"\n\t"installdir"\t\t"G%s"\n}\n' "$a" "$a" "$a" > "$RG/steamapps/appmanifest_$a.acf"; done
printf '"UserLocalConfigStore"\n{\n\t"Software" { "Valve" { "Steam" { "apps" {\n\t\t"387290" { "LaunchOptions" "MINE=1 %%command%%" }\n\t\t"4115450" { "LaunchOptions" "\\"/x/wrap.sh\\" %%command%%" }\n\t\t"1174180" { "LaunchOptions" "" }\n\t\t"4080220" { "LaunchOptions" "" }\n\t\t"2483190" { "LaunchOptions" "" }\n\t} } } }\n}\n' > "$RGVDF"
RGVDF0="$(cat "$RGVDF")"
# Each game's tool: Preview 41303's Rosetta one, 5555 and 2483190 (Forza Horizon 6 here) on its FEX one, and 2222 on CrossOver 26.3's,
# where the controls row is not offered; 6666 on Preview 41428's Rosetta tool and 7777 on its FEX
# one, the tools the Audio at any output rate row is for.
mkdir -p "$RG/config"
mkmap "$(for a in 387290 4115450 1174180 1057090 3333; do maprow $a notproton-fex-rosetta-41303; done; maprow 2222 notproton-26.3; maprow 5555 notproton-fex-41303; maprow 6666 notproton-fex-rosetta-41428; maprow 7777 notproton-fex-41428; maprow 4080220 notproton-fex-rosetta-41303; maprow 2483190 notproton-fex-41303)"
for a in 2222 3333 5555 6666 7777; do printf '"AppState"\n{\n\t"appid"\t\t"%s"\n\t"name"\t\t"Game %s"\n}\n' "$a" "$a" > "$RG/steamapps/appmanifest_$a.acf"; done
/usr/bin/perl -pi -e 's/(\t\t"1174180")/\t\t"2222" { "LaunchOptions" "" }\n\t\t"3333" { "LaunchOptions" "" }\n\t\t"5555" { "LaunchOptions" "" }\n\t\t"6666" { "LaunchOptions" "" }\n\t\t"7777" { "LaunchOptions" "" }\n$1/' "$RGVDF"
RGVDF0="$(cat "$RGVDF")"
cp "$NPRES/steam-launch-options.pl" "$T/slo.pl" && sed -i '' 's|/bin/ps -axo comm=|/usr/bin/true|' "$T/slo.pl"
export MACGAMEFIX_LAUNCH_OPTIONS="$T/slo.pl" MACGAMEFIX_ROWS_TABLE="$NPRES/notproton-rows.json"
/usr/bin/python3 - "$P/pad.json" <<'PYRG'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except OSError:
    d = {}
d.setdefault("games", {})["1174180"] = {"name": "Red Dead Redemption 2", "options": {"xinput": "pad"}}
d["games"]["2222"] = {"name": "A game on the CrossOver 26.3 tool", "options": {"xinput": "pad"}}
d["games"]["3333"] = {"name": "A game switched off in Game Feel", "options": {"xinput": "pad"}}
json.dump(d, open(sys.argv[1], "w"))
PYRG
# An entry made for a game Steam had none for is on lines of its own (steam-launch-options.pl --create).
opts() { /usr/bin/perl -0777 -ne 'print "$1\n" if /"'"$1"'"\s*\{\s*"LaunchOptions"\s*"((?:\\.|[^"\\])*)"/' "$RGVDF"; }
check '[ "$(/usr/libexec/PlistBuddy -c "Print :MacGameFixRowsSchemaVersion" "$HERE/MacGameFix.app/Contents/Info.plist")" = 1 ] && [ -f "$NPRES/notproton-rows.json" ] && [ -f "$NPRES/steam-launch-options.pl" ]' "the app says which table it reads, and carries the table and the writer"
# Installing a plugin is not activating it (the user, 2026-12-20): until its Activate is pressed, its
# row goes into no game, and the install says so. Here activation itself is read.
check 'has "$(env -u MACGAMEFIX_ACTIVE_PLUGINS "$BIN" --rows-by-game-report)" "387290 NOTPROTON_MGF_SHADERS (catalog): the plugin is not activated"' "before anyone activated a plugin, the report says its rows wait for that"
OUT=$(env -u MACGAMEFIX_ACTIVE_PLUGINS "$BIN" --plugins-install NOTPROTON_MGF_PIPELINE_CACHE 2>&1 || true)
check '[ "$(cat "$RGVDF")" = "$RGVDF0" ] && ! has "$OUT" ": switched on (" && has "$OUT" "Installed, and in no game yet: press Activate" && [ -e "$NPP/mgf-pipeline-cache.conf" ]' "a plugin installed goes into NotProton and into no game's launch options, and the install says so"
check 'has "$(env -u MACGAMEFIX_ACTIVE_PLUGINS "$BIN" --plugins-activate NOTPROTON_MGF_GAME_FIX on || true)" "has no Activate"' "a row that is no plugin with an Activate cannot be activated"
"$BIN" --plugins-remove NOTPROTON_MGF_PIPELINE_CACHE >/dev/null 2>&1; "$BIN" --plugins-remove NOTPROTON_OPUS_VP9 >/dev/null 2>&1
check 'has "$("$BIN" --rows-by-game-report)" "387290 NOTPROTON_MGF_SHADERS (catalog): waits for its plugin"' "a row waits for its plugin to be installed"
# The Pipeline cache plugin installed alone, for games with no fix of MacGameFix's here: on by the
# table for Phantom Blade Zero, EA SPORTS FC 27 and Forza Horizon 6 alone (notproton-rows.json), on a
# Rosetta tool only; every other game gets nothing, its row off for the player to switch on. (The
# Video codecs row, which every game gets, comes with any plugin's install.) Both are taken out again
# after, so what follows starts from the launch options as they were.
check 'has "$("$BIN" --rows-by-game-report)" "4080220 NOTPROTON_MGF_PIPELINE_CACHE (catalog): waits for its plugin"' "the Pipeline cache row waits for its plugin too"
# EA SPORTS FC 27 with MacGameFix's Live Editor fix: its play script stands before %command% (as
# install-fc27-live-editor.sh puts it, in a folder of MacGameFix's), and the row goes in front of it,
# where a program of the player's own (Phantom Blade Zero's /x/wrap.sh here) is refused.
FCW="$SUPPORT/MacGameFix/fc27-live-editor/fc27-le-play.sh"; mkdir -p "$(dirname "$FCW")"; printf '#!/bin/sh\n' > "$FCW"
FCW="$FCW" /usr/bin/perl -pi -e 's|("4080220" \{ "LaunchOptions" )""|$1"\\"$ENV{FCW}\\" %command%"|' "$RGVDF"
RGVDFW="$(cat "$RGVDF")"
OUT=$("$BIN" --plugins-install NOTPROTON_MGF_PIPELINE_CACHE 2>&1 || true)
RPT="$("$BIN" --rows-by-game-report)"
check 'has "$OUT" "4080220 NOTPROTON_MGF_PIPELINE_CACHE: switched on (catalog)" && has "$(opts 4080220)" "NOTPROTON_MGF_PIPELINE_CACHE=1 " && has "$(opts 4080220)" "fc27-le-play.sh\\\" %command%" && [ "$(opts 4080220 | /usr/bin/grep -o fc27-le-play.sh | /usr/bin/grep -c .)" = 1 ] && ! has "$OUT" "NOTPROTON_MGF_SHADERS" && ! has "$OUT" "NOTPROTON_MGF_CONTROLS" && has "$OUT" "4115450 NOTPROTON_MGF_PIPELINE_CACHE: not switched on, the game'"'"'s launch options start with a program"' "the Pipeline cache plugin installed alone switches its row on for a game of the table on a Rosetta tool, with no fix of the game's in, and in front of MacGameFix's own play script, once; a program of the player's is refused"
check '! has "$(opts 2483190)" PIPELINE_CACHE && ! has "$OUT" "2483190 NOTPROTON_MGF_PIPELINE_CACHE: switched on" && has "$RPT" "2483190 NOTPROTON_MGF_PIPELINE_CACHE (catalog): the game does not run on a NotProton tool the row is for"' "on a FEX tool the Pipeline cache row is not switched on, and the report says why"
check '[ "$(printf "%s\n" "$RPT" | /usr/bin/grep NOTPROTON_MGF_PIPELINE_CACHE | /usr/bin/awk "{ print \$1 }" | sort -u | tr "\n" " ")" = "2483190 4080220 4115450 " ] && ( for a in 387290 1174180 1057090 2222 3333 5555; do ! has "$(opts $a)" PIPELINE_CACHE || exit 1; done )' "no other game gets the Pipeline cache row, nor is named for it"
OUT=$("$BIN" --plugins-remove NOTPROTON_MGF_PIPELINE_CACHE 2>&1); "$BIN" --plugins-remove NOTPROTON_OPUS_VP9 >/dev/null 2>&1
# The two switches came off one by one, so the game whose options were empty keeps a bare %command%.
check 'has "$OUT" "4080220 NOTPROTON_MGF_PIPELINE_CACHE: launch options given back" && [ "$(cat "$RGVDF")" = "$RGVDFW" ] && [ ! -e "$NPP/mgf-pipeline-cache.conf" ] && [ ! -e "$NPP/notproton-rosetta-pipeline-cache.dylib" ]' "removed, the Pipeline cache plugin gives the launch options back, the play script kept where it stood, and takes its row and its library out"
printf '%s\n' "$RGVDF0" > "$RGVDF"; rm -rf "$SUPPORT/MacGameFix/fc27-live-editor"
OUT=$("$BIN" --plugins-install 2>&1 || true)
check 'has "$OUT" "387290 NOTPROTON_MGF_SHADERS: switched on (catalog)" && [ "$(opts 387290)" = "NOTPROTON_OPUS_VP9=1 NOTPROTON_MGF_SHADERS=1 NOTPROTON_MGF_CONTROLS=1 MINE=1 %command%" ]' "installing the plugin with Steam closed puts the catalog's row in front of the game's own options"
check 'has "$OUT" "387290 NOTPROTON_MGF_CONTROLS: switched on (every game)" && has "$("$BIN" --rows-by-game-report)" "387290 NOTPROTON_MGF_CONTROLS (every game): switched on"' "a game nobody set up in Game Feel gets the DualSense controllers row too: every Steam game on a tool the row is for"
check 'has "$OUT" "5555 NOTPROTON_MGF_CONTROLS: switched on (every game)" && [ "$(opts 5555)" = "NOTPROTON_OPUS_VP9=1 NOTPROTON_MGF_CONTROLS=1 %command%" ] && ! has "$OUT" "_FEX"' "a game on Preview 41303's FEX tool gets it as well, and no second row"
check 'has "$OUT" "1174180 NOTPROTON_MGF_CONTROLS: switched on (Game Feel)" && [ "$(opts 1174180)" = "NOTPROTON_OPUS_VP9=1 NOTPROTON_MGF_CONTROLS=1 %command%" ]' "a game set up in Game Feel gets the DualSense controllers row"
check 'has "$OUT" "4115450 NOTPROTON_MGF_SHADERS: not switched on, the game'"'"'s launch options start with a program" && has "$(opts 4115450)" "wrap.sh"' "options that start with a program are left as they are, and that is said"
check 'has "$OUT" "387290 NOTPROTON_OPUS_VP9: switched on (every game)" && has "$OUT" "5555 NOTPROTON_OPUS_VP9: switched on (every game)" && has "$OUT" "1174180 NOTPROTON_OPUS_VP9: switched on (every game)" && has "$("$BIN" --rows-by-game-report)" "387290 NOTPROTON_OPUS_VP9 (every game): switched on"' "the Video codecs row goes into every Steam game on a Preview tool, Rosetta or FEX, as the controls row does"
# What the window shows of that install (RowsByGame.summary): one sentence for each row and outcome,
# the games named up to three and counted past that, never by an app id; the activity log, the agent
# and the command line keep the lines of each game (the user, 2026-12-15).
SUM="$(printf '%s\n' "$OUT" | "$BIN" --plugins-summary)"
printf '%s\n' "$SUM" > "$T/plugins-summary.txt"
# Each sentence is looked for on its own, not by its place, and the every-game counts are the
# install's own lines, so games another test adds above (PR 397's 6666 and 7777) move no check;
# the DualSense one names its games while there are three or fewer and counts them past that.
VCN="$(printf '%s\n' "$OUT" | /usr/bin/grep -c -E '^[0-9]+ NOTPROTON_OPUS_VP9: switched on \(every game\)$')"
DSN="$(printf '%s\n' "$OUT" | /usr/bin/grep -c -E '^[0-9]+ NOTPROTON_MGF_CONTROLS: switched on \(every game\)$')"
if [ "$DSN" -gt 3 ]; then DSGAMES="$DSN games"; else DSGAMES="Game 387290 and Game 5555"; fi
check '! /usr/bin/grep -q -E "^[0-9]+ NOTPROTON_" "$T/plugins-summary.txt" && /usr/bin/grep -q -x "DualSense controllers: switched on for $DSGAMES." "$T/plugins-summary.txt" && /usr/bin/grep -q -x "DualSense controllers: switched on for Game 1174180 and Game 3333, from Game Feel." "$T/plugins-summary.txt" && [ "$VCN" -gt 3 ] && /usr/bin/grep -q -x "Video codecs: switched on for $VCN games." "$T/plugins-summary.txt" && /usr/bin/grep -q -E -x ".+: switched on for Game 387290, from the catalog\." "$T/plugins-summary.txt" && [ "$(/usr/bin/grep -c "^DualSense controllers: " "$T/plugins-summary.txt")" = 2 ] && [ "$(/usr/bin/grep -c "^Video codecs: " "$T/plugins-summary.txt")" = 1 ]' "the window says the rows switched on as one sentence for each row and source, not a line for each game"
check '[ "$(tail -n 1 "$T/plugins-summary.txt")" = "Not switched on for Game 4115450: its launch options start with a program." ] && [ "$(/usr/bin/grep -c "start with a program" "$T/plugins-summary.txt")" = 1 ]' "a game whose launch options start with a program is named once, for every row"
check 'printf "%s\n" "$OUT" | /usr/bin/grep -q -v -E "^[0-9]+ NOTPROTON_" && [ "$(printf "%s\n" "$OUT" | /usr/bin/grep -v -E "^[0-9]+ NOTPROTON_")" = "$(head -n "$(printf "%s\n" "$OUT" | /usr/bin/grep -c -v -E "^[0-9]+ NOTPROTON_")" "$T/plugins-summary.txt")" ]' "every other line of the install is kept as it is, before the sentences"
SUM="$(printf '%s\n' "Some plugin row: written" "9001 NOTPROTON_MGF_CONTROLS: switched on (every game)" "9002 NOTPROTON_MGF_CONTROLS: switched on (every game)" "387290 NOTPROTON_MGF_CONTROLS: launch options given back" "5555 NOTPROTON_OPUS_VP9: launch options given back" "9003 NOTPROTON_MGF_CONTROLS: launch options not given back, the journal is gone" "387290 NOTPROTON_MGF_CONTROLS: launch options given back, the game is a recomp now" | "$BIN" --plugins-summary)"
check '[ "$SUM" = "$(printf "%s\n" "Some plugin row: written" "DualSense controllers: switched on for 2 games." "DualSense controllers: launch options not given back for Steam app 9003: the journal is gone." "Launch options given back for Game 387290 and Game 5555." "Launch options given back for Game 387290, which is a recomp now.")" ]' "a game with no name is counted; a launch option not given back names its row, the game and the reason"
# The reason is steam-launch-options.pl's last line, most often a sentence of its own with its stop;
# and the controls' retired FEX row, which the catalog no longer lists, is said as the controls row.
SUM="$(printf '%s\n' "9004 NOTPROTON_MGF_CONTROLS: launch options not given back, Steam's settings changed meanwhile; try again with Steam closed." "9005 NOTPROTON_MGF_CONTROLS_FEX: launch options not given back, The launch options have no %command%" | "$BIN" --plugins-summary)"
check '[ "$SUM" = "$(printf "%s\n" "DualSense controllers: launch options not given back for Steam app 9004: Steam'"'"'s settings changed meanwhile; try again with Steam closed." "DualSense controllers: launch options not given back for Steam app 9005: The launch options have no %command%.")" ]' "a reason that ends with a full stop gets no second one, and the retired FEX row of the controls is said as the controls row"
# With the rows in front of MacGameFix's own play scripts (PR 397), a refusal says "a program that is not ours".
SUM="$(printf '%s\n' "9006 NOTPROTON_MGF_CONTROLS: not switched on, the game's launch options start with a program that is not ours" | "$BIN" --plugins-summary)"
check '[ "$SUM" = "Not switched on for 1 game: its launch options start with a program." ]' "a refusal for a program that is not MacGameFix's reads as the same sentence"
# A variant of two files (Audio at any output rate's, one for each tool) says "its files": done, not a failure.
check '[ "$(printf "%s\n" "Audio at any output rate variant: its files put in place" "Audio at any output rate variant: written" "Audio at any output rate row: written" | "$BIN" --plugins-outcome install done | head -n 1)" = "Installed. What was done is in Settings › Log." ]' "a variant whose files were put in place is a thing done, said in the Log"
# What the window shows under the plugins list (PluginsOutcome, the user, 2026-12-15): no list of
# what was done, which the list's states say; one line that says where the rest is. The Log has the
# sentences for the rows first, then the plugins' own lines, then the line of each game. A game whose
# launch options start with a program (4115450 here) stays under the list as well: it is not tried
# again, and nothing else in the window says why its row is not on.
PO="$(printf '%s\n' "$OUT" | "$BIN" --plugins-outcome install done)"
GL="$(printf '%s\n' "$OUT" | /usr/bin/grep -E '^[0-9]+ NOTPROTON_')"
check 'has "$OUT" "4115450 NOTPROTON_MGF_SHADERS: not switched on" && [ "$(printf "%s\n" "$PO" | head -n 3)" = "$(printf "%s\n" "Installed. What was done is in Settings › Log." "Not switched on for Game 4115450: its launch options start with a program." "--")" ]' "after an install that went through, the plugins section says where the rest is, and names a game whose options start with a program"
check '[ "$(printf "%s\n" "$PO" | /usr/bin/sed "1,3d")" = "$(printf "%s\n" "$GL" | "$BIN" --plugins-summary; printf "%s\n" "$OUT" | /usr/bin/grep -v -E "^[0-9]+ NOTPROTON_"; printf "%s\n" "$GL")" ]' "and the Log's entry has the sentences for the rows first, then the plugins' own lines, then every game's line"
check '[ "$(printf "%s\n" "Audio at any output rate variant: its file put in place" "Audio at any output rate variant: written" "Audio at any output rate row: written" "9001 NOTPROTON_MGF_AUDIO_RATE: switched on (every game)" "9002 NOTPROTON_MGF_AUDIO_RATE: switched on (every game)" | "$BIN" --plugins-outcome install done | head -n 2)" = "$(printf "%s\n" "Installed. What was done is in Settings › Log." "--")" ]' "with no game whose options start with a program, an install that went through leaves the one line"
# What failed stays under the list, as the summary says it, with where the rest is; a script's own
# words stay in the Log, its error under the list.
PO="$(printf '%s\n' "Some plugin row: written" "Some plugin library: Operation not permitted" "Engine fixes: NotProton: 1 row(s) for every game, in plugins/mgf-shared.conf, off until switched on for a game" "Engine fixes: error: the shared row could not be written" "9001 NOTPROTON_MGF_CONTROLS: switched on (every game)" "9003 NOTPROTON_MGF_CONTROLS: launch options not given back, the journal is gone" "9006 NOTPROTON_MGF_CONTROLS: not switched on, the game's launch options start with a program that is not ours" | "$BIN" --plugins-outcome install done)"
check '[ "$PO" = "$(printf "%s\n" "Some plugin library: Operation not permitted" "Engine fixes: error: the shared row could not be written" "DualSense controllers: launch options not given back for Steam app 9003: the journal is gone." "Not switched on for 1 game: its launch options start with a program." "The rest is in Settings › Log." "--" "DualSense controllers: switched on for 1 game." "DualSense controllers: launch options not given back for Steam app 9003: the journal is gone." "Not switched on for 1 game: its launch options start with a program." "Some plugin row: written" "Some plugin library: Operation not permitted" "Engine fixes: NotProton: 1 row(s) for every game, in plugins/mgf-shared.conf, off until switched on for a game" "Engine fixes: error: the shared row could not be written" "9001 NOTPROTON_MGF_CONTROLS: switched on (every game)" "9003 NOTPROTON_MGF_CONTROLS: launch options not given back, the journal is gone" "9006 NOTPROTON_MGF_CONTROLS: not switched on, the game'"'"'s launch options start with a program that is not ours")" ]' "what failed stays under the plugins list with where the rest is, and the Log has it all"
# The notice above the tabs shows three lines at most: past three, two and where the rest is.
check '[ "$(printf "%s\n" "$PO" | /usr/bin/sed "/^--$/,\$d" | "$BIN" --plugins-notice)" = "$(printf "%s\n" "Some plugin library: Operation not permitted" "Engine fixes: error: the shared row could not be written" "The rest is in Improvements › NotProton plugins.")" ] && [ "$(printf "%s\n" "a" "b" "c" | "$BIN" --plugins-notice)" = "$(printf "%s\n" a b c)" ]' "the notice above the tabs shows two lines and where the rest is past three, and three as they are"
check '[ "$(printf "%s\n" "Engine fixes: its installer failed" | "$BIN" --plugins-outcome install done)" = "$(printf "%s\n" "Engine fixes: its installer failed" "--" "Engine fixes: its installer failed")" ] && [ "$(printf "%s\n" "Engine fixes: its installer failed: cp: x: Permission denied" | "$BIN" --plugins-outcome install done | head -n 2)" = "$(printf "%s\n" "Engine fixes: its installer failed: cp: x: Permission denied" "--")" ] && [ "$(printf "%s\n" "Some plugin row: NotProton'"'"'s 512 rows are taken" | "$BIN" --plugins-outcome install done | head -n 1)" = "Some plugin row: NotProton'"'"'s 512 rows are taken" ]' "a failure alone is said alone, with no line about the rest, and a line not known to say that something was done counts as failed"
check '[ "$(printf "%s\n" "Engine fixes: NotProton: the row Windows Steam is left out: the NotProton in Steam does not read steam_client. Update NotProton, then install again." "Some plugin row: written" | "$BIN" --plugins-outcome install done | head -n 3)" = "$(printf "%s\n" "Engine fixes: NotProton: the row Windows Steam is left out: the NotProton in Steam does not read steam_client. Update NotProton, then install again." "The rest is in Settings › Log." "--")" ]' "a row a script left out, which says to update NotProton, stays under the list"
check '[ "$(printf "%s\n" "Steam is open. Quit it, then install. Nothing was changed." | "$BIN" --plugins-outcome install refused)" = "$(printf "%s\n" "Steam is open. Quit it, then install. Nothing was changed." "--" "Steam is open. Quit it, then install. Nothing was changed.")" ] && [ "$(printf "" | "$BIN" --plugins-outcome install done)" = "$(printf "%s\n" "Nothing to do." "--" "Nothing to do.")" ]' "a refusal stays under the plugins list as it is, and nothing done is Nothing to do."
check '[ "$(opts 2222)" = "" ] && ! has "$OUT" "2222" && has "$("$BIN" --rows-by-game-report)" "2222 NOTPROTON_MGF_CONTROLS (Game Feel): the game does not run on a NotProton tool the row is for"' "a game set up in Game Feel that runs on a tool the row is not for is left alone, and the report says why"
check 'has "$OUT" "6666 NOTPROTON_MGF_AUDIO_RATE: switched on (every game)" && has "$OUT" "7777 NOTPROTON_MGF_AUDIO_RATE: switched on (every game)" && [ "$(opts 6666)" = "NOTPROTON_OPUS_VP9=1 NOTPROTON_MGF_CONTROLS=1 NOTPROTON_MGF_AUDIO_RATE=1 %command%" ] && [ "$(opts 7777)" = "NOTPROTON_OPUS_VP9=1 NOTPROTON_MGF_CONTROLS=1 NOTPROTON_MGF_AUDIO_RATE=1 %command%" ] && has "$("$BIN" --rows-by-game-report)" "6666 NOTPROTON_MGF_AUDIO_RATE (every game): switched on"' "the Audio at any output rate row goes into every Steam game on a 41428 tool, Rosetta or FEX, beside the controls and the codecs"
check '[ "$(printf "%s\n" "$OUT" | /usr/bin/grep -c "NOTPROTON_MGF_AUDIO_RATE: switched on")" = 2 ] && ! has "$(opts 387290)$(opts 5555)$(opts 2222)$(opts 1174180)$(opts 3333)" "NOTPROTON_MGF_AUDIO_RATE" && ! has "$("$BIN" --rows-by-game-report)" "387290 NOTPROTON_MGF_AUDIO_RATE"' "and into no game on a 41303 or 26.3 tool, where its variant has nothing to lay"
# Game Feel's own switch writes through the same journal and record: turned off there, the pass leaves it off.
check '[ "$(opts 3333)" = "NOTPROTON_OPUS_VP9=1 NOTPROTON_MGF_CONTROLS=1 %command%" ] && [ "$("$BIN" --controls-row status 3333)" = "on, switched on here" ] && [ "$("$BIN" --controls-row off 3333)" = off ] && [ "$(opts 3333)" = "NOTPROTON_OPUS_VP9=1 %command%" ] && [ -z "$("$BIN" --rows-by-game | /usr/bin/grep ": switched on (")" ] && [ "$(opts 3333)" = "NOTPROTON_OPUS_VP9=1 %command%" ] && has "$("$BIN" --rows-by-game-report)" "3333 NOTPROTON_MGF_CONTROLS (Game Feel): switched off in Game Feel"' "a row the pass switched on reads in Game Feel as switched on here; turned off there, the pass does not switch it on again"
check 'has "$("$BIN" --rows-by-game-report)" "1057090 NOTPROTON_MGF_SHADERS (catalog): the game is not installed" && ! has "$(cat "$RGVDF")" "1057090"' "a game no library has is left out"
# Settings › Steam turned off: each row the pass switched on is given back, with Steam closed; a row
# Game Feel's switch put in is the person's and stays. Everything is put back as it was after.
RGOFF="$T/rows-off"; rm -rf "$RGOFF"; mkdir -p "$RGOFF"; cp "$RGVDF" "$RGOFF/vdf"; cp "$SUPPORT/MacGameFix/notproton-rows.applied" "$RGOFF/applied"; cp -R "$SUPPORT/MacGameFix/notproton-rows" "$RGOFF/journals"
"$BIN" --controls-row on 3333 >/dev/null
# Nobody pressed Activate or Deactivate yet (an earlier MacGameFix's settings): a plugin whose row
# the pass switched on counts as activated, so what is there stays and goes on as before.
rgact() { /usr/bin/python3 -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d.pop("activePlugins",None); json.dump(d,open(p,"w"))' "$SUPPORT/MacGameFix/automatic.json"; }
rgact
OUT=$(env -u MACGAMEFIX_ACTIVE_PLUGINS "$BIN" --rows-by-game)
check '! has "$OUT" "given back" && ! has "$OUT" ": switched on (" && has "$(opts 387290)" "NOTPROTON_MGF_SHADERS=1" && has "$(opts 6666)" "NOTPROTON_MGF_AUDIO_RATE=1"' "with no plugin activated by hand yet, the rows switched on before stay, and the file is not edited"
OUT=$(env -u MACGAMEFIX_ACTIVE_PLUGINS MGVF_STEAM_RUNNING=1 "$BIN" --plugins-activate NOTPROTON_MGF_SHADERS off)
check '! has "$OUT" "given back" && has "$(opts 387290)" "NOTPROTON_MGF_SHADERS=1" && /usr/bin/grep -q "NOTPROTON_MGF_AUDIO_RATE" "$SUPPORT/MacGameFix/automatic.json" && ! /usr/bin/grep -q "NOTPROTON_MGF_SHADERS" "$SUPPORT/MacGameFix/automatic.json"' "deactivated with Steam open, it is recorded and nothing is given back yet; the other plugins stay activated"
OUT=$(env -u MACGAMEFIX_ACTIVE_PLUGINS "$BIN" --plugins-activate NOTPROTON_MGF_AUDIO_RATE off)
check 'has "$OUT" "387290 NOTPROTON_MGF_SHADERS: launch options given back" && has "$OUT" "6666 NOTPROTON_MGF_AUDIO_RATE: launch options given back" && ! has "$(opts 387290)" "NOTPROTON_MGF_SHADERS" && has "$(opts 387290)" "NOTPROTON_MGF_CONTROLS=1" && ! has "$(opts 6666)" NOTPROTON_MGF_AUDIO_RATE && has "$(opts 6666)" NOTPROTON_MGF_CONTROLS' "with Steam closed, each deactivated plugin's rows are given back, and the other plugins' stay ($(opts 387290) | $(opts 6666))"
OUT=$(env -u MACGAMEFIX_ACTIVE_PLUGINS "$BIN" --plugins-activate NOTPROTON_MGF_CONTROLS off)
check 'has "$OUT" "387290 NOTPROTON_MGF_CONTROLS: launch options given back" && ! has "$OUT" "3333 NOTPROTON_MGF_CONTROLS" && ! has "$OUT" "1174180 NOTPROTON_MGF_CONTROLS" && has "$(opts 3333)" "NOTPROTON_MGF_CONTROLS=1" && has "$(opts 1174180)" "NOTPROTON_MGF_CONTROLS=1"' "a game set up in Game Feel, and one Game Feel's switch turned on, keep the controls row ($(opts 3333) | $(opts 1174180))"
OUT=$(env -u MACGAMEFIX_ACTIVE_PLUGINS "$BIN" --plugins-activate NOTPROTON_MGF_AUDIO_RATE on)
check 'has "$OUT" "6666 NOTPROTON_MGF_AUDIO_RATE: switched on (every game)" && has "$(opts 6666)" NOTPROTON_MGF_AUDIO_RATE=1 && ! has "$OUT" "NOTPROTON_MGF_SHADERS" && ! has "$(env -u MACGAMEFIX_ACTIVE_PLUGINS "$BIN" --rows-by-game)" ": switched on ("' "activated again, its rows go back in, and nothing of the plugins left deactivated"
rgact
cp "$RGOFF/vdf" "$RGVDF"; cp "$RGOFF/applied" "$SUPPORT/MacGameFix/notproton-rows.applied"; rm -rf "$SUPPORT/MacGameFix/notproton-rows" "$SUPPORT/MacGameFix/notproton-rows.by-hand"; cp -R "$RGOFF/journals" "$SUPPORT/MacGameFix/notproton-rows"
# A game fix laid down before its game (GameFixesAhead, notproton-game-fixes-ahead.sh --list): its
# rows go into its launch options with Steam closed, whether Steam has the game or not (the user,
# 2026-12-14), a game Steam's settings have no entry for getting one; so a fix's files can go in
# later with Steam open. The app's own catalog: the one these tests downloaded is from before the script.
mv "$SUPPORT/MacGameFix/catalog" "$T/catalog-ahead"
mkdir -p "$NPP/mgf-game-fixes/1382330" "$NPP/mgf-game-fixes/4084710" "$NPP/mgf-game-fixes/1369760" "$NPP/mgf-game-fixes/4115450"
printf '# MacGameFix writes this file for app 1382330 and removes it with the fix; edits do not last.\n# shared rows: NOTPROTON_MGF_GAME_FIX\n' > "$NPP/mgf-1382330.uses"
# Laid down too: The Wolf Among Us Remastered, a fix still being tested, and God of War. A switch
# written ahead lets a fix go in with Steam open, so it goes only to a game the agent would take up
# (the review of 2026-12-14): not a fix being tested while those are hidden, not a game whose Keep
# the person turned off, not one played in CrossOver. Those settings name a game by folder and title.
for a in 3884860 1593500; do
  mkdir -p "$NPP/mgf-game-fixes/$a"
  printf '# MacGameFix writes this file for app %s and removes it with the fix; edits do not last.\n# shared rows: NOTPROTON_MGF_GAME_FIX\n' "$a" > "$NPP/mgf-$a.uses"
done
rgset() { # testingFixes, keepDeclined and crossOverGames in automatic.json: true|false, then a title or "-" for each list
  /usr/bin/python3 -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["testingFixes"]=sys.argv[2]=="true"; d["keepDeclined"]=[] if sys.argv[3]=="-" else ["/Volumes/Games/x|"+sys.argv[3]]; d["crossOverGames"]=[] if sys.argv[4]=="-" else ["/Volumes/Games/y|"+sys.argv[4]]; json.dump(d, open(p,"w"))' "$SUPPORT/MacGameFix/automatic.json" "$@"
}
cp "$SUPPORT/MacGameFix/automatic.json" "$T/automatic-before-ahead.json"
rgset false "God of War" -
# The rows a note names are read from the shared rows' file, as an install leaves it (2026-12-08):
# Rayman Legends Retold's fix brings Engine fixes with it, and NINJA GAIDEN 3's is a row of its own.
printf '# MacGameFix writes this file for app 4084710 and removes it with the fix; edits do not last.\n# shared rows: NOTPROTON_MGF_ENGINE NOTPROTON_MGF_GAME_FIX\n' > "$NPP/mgf-4084710.uses"
# Engine fixes is for NotProton's Rosetta tools, as its record says; Phantom Blade Zero's own row names
# no tool, so it is for every NotProton tool.
printf '[NOTPROTON_MGF_ENGINE]\nlabel = Engine fixes\non = 1\ntools = notproton-fex-rosetta*\n[NOTPROTON_MGF_GAME_FIX]\nlabel = Game fix\napps = 1382330\napps = 4084710\n' > "$NPP/mgf-shared.conf"
printf '[NOTPROTON_MGF_NG3_DLLS_1369760]\nlabel = Direct3D 9 and video DLLs\napps = 1369760\n' > "$NPP/mgf-1369760.conf"
printf '# MacGameFix writes this file for app 4115450 and removes it with the fix; edits do not last.\n# shared rows: NOTPROTON_MGF_ENGINE\n[NOTPROTON_MGF_PBZ_DLLS_4115450]\nlabel = Visual C++ runtime and H.264 decoder\napps = 4115450\n' > "$NPP/mgf-4115450.conf"
# Phantom Blade Zero mapped to the FEX tool here, which Engine fixes is not for. The others have no
# library: Marvel's Spider-Man 2 (game-switches-ahead.txt, its switch alone ahead) has no mapping
# either, and Steam has no default tool, so nothing says it runs on NotProton.
mkmap "$(for a in 387290 1174180 1057090 3333 1382330 4084710 1369760 3884860 1593500; do maprow $a notproton-fex-rosetta-41303; done; maprow 2222 notproton-26.3; maprow 5555 notproton-fex-41303; maprow 4080220 notproton-fex-rosetta-41303; maprow 2483190 notproton-fex-41303; maprow 4115450 notproton-fex-41303)"
REPORT="$("$BIN" --rows-by-game-report)"
check 'has "$REPORT" "1382330 NOTPROTON_MGF_GAME_FIX (ahead): to switch on while Steam is closed" && has "$REPORT" "2651280 NOTPROTON_MGF_GAME_FIX (ahead): the game does not run on a NotProton tool the row is for" && ! has "$(cat "$RGVDF")" "1382330"' "a game fix laid down ahead waits only for Steam to close, not for Steam to have its game"
RGVDF1="$(cat "$RGVDF")"
OUT=$(MGVF_STEAM_RUNNING=1 "$BIN" --rows-by-game)
check '[ "$(cat "$RGVDF")" = "$RGVDF1" ] && ! has "$OUT" ": switched on ("' "with Steam open no ahead row is written"
OUT=$("$BIN" --rows-by-game)
check '[ "$(printf "%s\n" "$OUT" | "$BIN" --plugins-summary | head -n 3)" = "$(printf "%s\n" "Game fix: switched on ahead for NINJA GAIDEN 3: Razor'"'"'s Edge, Persona 5 Strikers and Rayman Legends Retold." "Engine fixes: switched on ahead for Rayman Legends Retold." "Not switched on for Game 4115450: its launch options start with a program.")" ]' "the window says the rows switched on ahead by row, a game's own row under Game fix, named by the fixes' titles where Steam does not have the game"
check 'has "$OUT" "1382330 NOTPROTON_MGF_GAME_FIX: switched on (ahead)" && [ "$(opts 1382330)" = "NOTPROTON_MGF_GAME_FIX=1 %command%" ] && /usr/bin/grep -q "\"created\" : true" "$SUPPORT/MacGameFix/notproton-rows/1382330-NOTPROTON_MGF_GAME_FIX.json"' "with Steam closed, a game Steam does not have gets its Game fix row in an entry of its own"
check 'has "$OUT" "4084710 NOTPROTON_MGF_ENGINE: switched on (ahead)" && has "$OUT" "4084710 NOTPROTON_MGF_GAME_FIX: switched on (ahead)" && has "$(opts 4084710)" "NOTPROTON_MGF_ENGINE=1" && has "$(opts 4084710)" "NOTPROTON_MGF_GAME_FIX=1"' "and Rayman Legends Retold's Engine fixes row with its Game fix row, which it does not start without"
check 'has "$OUT" "1369760 NOTPROTON_MGF_NG3_DLLS_1369760: switched on (ahead)" && has "$(opts 1369760)" "NOTPROTON_MGF_NG3_DLLS_1369760=1"' "and NINJA GAIDEN 3's row of its own"
check '! has "$OUT" "3884860 NOTPROTON_MGF_GAME_FIX" && ! has "$REPORT" "3884860 NOTPROTON_MGF_GAME_FIX" && ! has "$(cat "$RGVDF")" "\"3884860\""' "a fix still being tested gets no switch ahead while fixes being tested are hidden"
check '! has "$OUT" "1593500 NOTPROTON_MGF_GAME_FIX" && ! has "$REPORT" "1593500 NOTPROTON_MGF_GAME_FIX" && ! has "$(cat "$RGVDF")" "\"1593500\""' "nor a game whose Keep the person turned off, in whatever folder"
rgset true - -
# The Wolf Among Us Remastered installed by Steam and never started: Steam has its game, and its
# settings no entry for it yet (Steam makes one at a first start). Its entry is made as for a game
# Steam does not have; until the review of 2026-12-14 it was refused at every pass as missing from
# Steam's user settings.
printf '"AppState"\n{\n\t"appid"\t\t"1593500"\n\t"name"\t\t"Game 1593500"\n}\n' > "$RG/steamapps/appmanifest_1593500.acf"
OUT2=$("$BIN" --rows-by-game)
check 'has "$OUT2" "3884860 NOTPROTON_MGF_GAME_FIX: switched on (ahead)" && has "$OUT2" "1593500 NOTPROTON_MGF_GAME_FIX: switched on (ahead)" && [ "$(opts 3884860)" = "NOTPROTON_MGF_GAME_FIX=1 %command%" ]' "with fixes being tested shown and the Keep back on, both get theirs"
check 'has "$(opts 1593500)" "NOTPROTON_MGF_GAME_FIX=1" && /usr/bin/grep -q "\"created\" : true" "$SUPPORT/MacGameFix/notproton-rows/1593500-NOTPROTON_MGF_GAME_FIX.json" && ! has "$("$BIN" --rows-by-game-report)" "1593500 NOTPROTON_MGF_GAME_FIX (ahead): to switch on"' "a game Steam installed and never started, with no entry in its settings, gets one with its switch"
check '! has "$OUT" "2651280 NOTPROTON_MGF_GAME_FIX: " && ! has "$(cat "$RGVDF")" "2651280" && ! /usr/bin/grep -q "^2651280 " "$SUPPORT/MacGameFix/notproton-rows.applied"' "a game not installed on no NotProton tool is skipped, with nothing written or recorded"
# A row the list of plugins does not have goes by the tools its record in NotProton's plugins folder
# names (RowsByGame.runsOn, 2026-12-08): Engine fixes is not switched on for a game on the FEX tool,
# a row whose record names no tool is tried there (and refused here, its options start with a program).
REPORT="$("$BIN" --rows-by-game-report)"
check '! has "$OUT" "4115450 NOTPROTON_MGF_ENGINE:" && has "$REPORT" "4115450 NOTPROTON_MGF_ENGINE (ahead): the game does not run on a NotProton tool the row is for" && ! has "$(opts 4115450)" "NOTPROTON_MGF_ENGINE"' "a row a fix laid down ahead brings is not switched on for a game on a tool its record does not name"
check 'has "$OUT" "4115450 NOTPROTON_MGF_PBZ_DLLS_4115450: not switched on, the game'"'"'s launch options start with a program" && has "$REPORT" "4115450 NOTPROTON_MGF_PBZ_DLLS_4115450 (ahead): not switched on, the launch options start with a program"' "and Phantom Blade Zero's row of its own, which names no tool, is tried on any NotProton tool"
# Steam's default tool is the one a game it has no mapping for runs on (PrefixRunner.mappedTool):
# a NotProton one, and Spider-Man 2's switch goes in ahead; its fix's files wait for the game.
mkmap "$(maprow 0 notproton-fex-rosetta-41303; for a in 387290 1174180 1057090 3333 1382330 4084710 1369760 3884860 1593500; do maprow $a notproton-fex-rosetta-41303; done; maprow 2222 notproton-26.3; maprow 5555 notproton-fex-41303; maprow 4080220 notproton-fex-rosetta-41303; maprow 2483190 notproton-fex-41303; maprow 4115450 notproton-fex-41303)"
rgset false - "Marvel's Spider-Man 2"
OUT=$("$BIN" --rows-by-game)
check '! has "$OUT" "2651280 NOTPROTON_MGF_GAME_FIX" && ! has "$(cat "$RGVDF")" "\"2651280\"" && ! has "$("$BIN" --rows-by-game-report)" "2651280 NOTPROTON_MGF_GAME_FIX"' "a game of the switches' table played in CrossOver gets no switch ahead"
rgset false - -
OUT=$("$BIN" --rows-by-game)
check 'has "$OUT" "2651280 NOTPROTON_MGF_GAME_FIX: switched on (ahead)" && [ "$(opts 2651280)" = "NOTPROTON_MGF_GAME_FIX=1 %command%" ] && [ "$(opts 1382330)" = "NOTPROTON_MGF_GAME_FIX=1 %command%" ]' "a game of the switches' table on Steam's default NotProton tool gets its Game fix row ahead, and nothing goes in twice"
# Once Steam has the game, nothing ahead is left to write: its entry is the one made ahead (the
# rows for every game go into it as into any game's).
for a in 1382330 4084710 1369760; do
  printf '"AppState"\n{\n\t"appid"\t\t"%s"\n\t"name"\t\t"Game %s"\n}\n' "$a" "$a" > "$RG/steamapps/appmanifest_$a.acf"
done
RGVDF1="$(cat "$RGVDF")"
OUT=$("$BIN" --rows-by-game)
check '! has "$OUT" ": switched on (ahead)" && has "$OUT" "1382330 NOTPROTON_MGF_GAME_FIX (ahead): switched on" && [ "$(/usr/bin/grep -c "\"1382330\"" "$RGVDF")" = 1 ]' "once Steam has the game, the rows written ahead are not written again, nor is its entry made twice"
for a in 1382330 4084710 1369760 2651280 3884860 1593500; do
  /usr/bin/perl -0pi -e 's/\t\t"'"$a"'"\n\t\t\{\n\t\t\t"LaunchOptions"\t\t"[^"]*"\n\t\t\}\n//' "$RGVDF"
  rm -f "$RG/steamapps/appmanifest_$a.acf" "$SUPPORT/MacGameFix/notproton-rows/$a-"*
  /usr/bin/sed -i '' "/^$a /d" "$SUPPORT/MacGameFix/notproton-rows.applied"
done
/usr/bin/sed -i '' -e '/^4115450 NOTPROTON_MGF_ENGINE /d' -e '/^4115450 NOTPROTON_MGF_PBZ_DLLS_4115450 /d' "$SUPPORT/MacGameFix/notproton-rows.applied"
mv "$T/automatic-before-ahead.json" "$SUPPORT/MacGameFix/automatic.json"
rm -rf "$NPP/mgf-game-fixes" "$NPP/mgf-3884860.uses" "$NPP/mgf-1593500.uses" "$NPP/mgf-1382330.uses" "$NPP/mgf-4084710.uses" "$NPP/mgf-1369760.conf" "$NPP/mgf-4115450.conf" "$NPP/mgf-shared.conf"
mkmap "$(for a in 387290 4115450 1174180 1057090 3333; do maprow $a notproton-fex-rosetta-41303; done; maprow 2222 notproton-26.3; maprow 5555 notproton-fex-41303; maprow 4080220 notproton-fex-rosetta-41303; maprow 2483190 notproton-fex-41303)"
mv "$T/catalog-ahead" "$SUPPORT/MacGameFix/catalog"
# Installed later, while Steam is open: it waits for Steam to close.
printf '"AppState"\n{\n\t"appid"\t\t"1057090"\n\t"name"\t\t"Game 1057090"\n}\n' > "$RG/steamapps/appmanifest_1057090.acf"
/usr/bin/perl -pi -e 's/(\t\t"1174180")/\t\t"1057090" { "LaunchOptions" "" }\n$1/' "$RGVDF"
RGVDF1="$(cat "$RGVDF")"
OUT=$(MGVF_STEAM_RUNNING=1 "$BIN" --rows-by-game)
check '[ "$(cat "$RGVDF")" = "$RGVDF1" ] && has "$OUT" "1057090 NOTPROTON_MGF_SHADERS (catalog): to switch on while Steam is closed"' "with Steam open nothing is written, and the report says what waits"
OUT=$("$BIN" --rows-by-game)
check 'has "$OUT" "1057090 NOTPROTON_MGF_SHADERS: switched on (catalog)" && [ "$(opts 1057090)" = "NOTPROTON_OPUS_VP9=1 NOTPROTON_MGF_SHADERS=1 NOTPROTON_MGF_CONTROLS=1 %command%" ]' "and goes in at the next pass with Steam closed"
/usr/bin/perl -pi -e 's/NOTPROTON_MGF_SHADERS=1 //' "$RGVDF"
OUT=$("$BIN" --rows-by-game)
check '[ "$(opts 387290)" = "NOTPROTON_OPUS_VP9=1 NOTPROTON_MGF_CONTROLS=1 MINE=1 %command%" ] && has "$OUT" "387290 NOTPROTON_MGF_SHADERS (catalog): switched on" && ! has "$OUT" ": switched on (catalog)"' "a row the player switched off in Steam is not switched on again"
check 'has "$(cat "$SUPPORT/MacGameFix/notproton-rows.applied")" "4115450 NOTPROTON_MGF_SHADERS refused" && [ -z "$("$BIN" --rows-by-game | /usr/bin/grep -v "^[0-9]* NOTPROTON_[A-Z0-9_]* (")" ]' "nor is one refused tried again"
# A game Steam now starts through the recomp tool (a native port took its place): what the pass
# switched on is given back, its own options kept, and nothing goes in again while it stays there.
mkmap "$(for a in 387290 4115450 1174180 3333; do maprow $a notproton-fex-rosetta-41303; done; maprow 1057090 nsr_proton; maprow 2222 notproton-26.3; maprow 5555 notproton-fex-41303; maprow 4080220 notproton-fex-rosetta-41303; maprow 2483190 notproton-fex-41303)"
RGVDF1="$(cat "$RGVDF")"
OUT=$(MGVF_STEAM_RUNNING=1 "$BIN" --rows-by-game)
check '[ "$(cat "$RGVDF")" = "$RGVDF1" ] && has "$(opts 1057090)" "NOTPROTON_MGF_CONTROLS=1"' "a game moved to the recomp tool keeps its switches while Steam is open"
OUT=$("$BIN" --rows-by-game)
check '[ "$(printf "%s\n" "$OUT" | "$BIN" --plugins-summary | head -n 1)" = "Launch options given back for Game 1057090, which is a recomp now." ]' "and the launch options given back to a recomp once for its rows"
check 'has "$OUT" "1057090 NOTPROTON_MGF_CONTROLS: launch options given back, the game is a recomp now" && ! has "$(opts 1057090)" "NOTPROTON_" && [ "$(opts 387290)" = "NOTPROTON_OPUS_VP9=1 NOTPROTON_MGF_CONTROLS=1 MINE=1 %command%" ]' "with Steam closed, the rows the pass switched on are taken out of its launch options, and no other game's"
# Its Shaders row the player had taken out in Steam (above): nothing to give back, and noted so.
check '! has "$OUT" "1057090 NOTPROTON_MGF_SHADERS: launch options given back" && has "$(cat "$SUPPORT/MacGameFix/notproton-rows.applied")" "1057090 NOTPROTON_MGF_SHADERS refused the player took it out of the launch options"' "a row the player had taken out is not given back, and is noted as theirs"
check '[ -z "$("$BIN" --rows-by-game | /usr/bin/grep 1057090)" ] && ! has "$(opts 1057090)" "NOTPROTON_" && ! /usr/bin/grep -q "^1057090 [A-Z0-9_]* on$" "$SUPPORT/MacGameFix/notproton-rows.applied"' "and none goes in again while the game is a recomp, nor is it named in the report"
mkmap "$(for a in 387290 4115450 1174180 1057090 3333; do maprow $a notproton-fex-rosetta-41303; done; maprow 2222 notproton-26.3; maprow 5555 notproton-fex-41303; maprow 4080220 notproton-fex-rosetta-41303; maprow 2483190 notproton-fex-41303)"
OUT=$("$BIN" --rows-by-game)
check 'has "$OUT" "1057090 NOTPROTON_MGF_CONTROLS: switched on" && ! has "$(opts 1057090)" "NOTPROTON_MGF_SHADERS"' "back on a NotProton tool, the rows go in again, and the one the player took out stays out"
RF=$(MGVF_STEAM_RUNNING=1 "$BIN" --plugins-remove NOTPROTON_MGF_CONTROLS) && RC=0 || RC=$?
check '[ "$RC" != 0 ] && has "$RF" "Steam is open" && [ "$(printf "%s\n" "$RF" | "$BIN" --plugins-outcome remove refused | head -n 1)" = "$RF" ]' "a refused removal is said under the plugins list as it is"
# A game on CrossOver 26.3's tool that nobody set up: not a game the row is for, so nothing names it.
printf '"AppState"\n{\n\t"appid"\t\t"4444"\n\t"name"\t\t"Game 4444"\n}\n' > "$RG/steamapps/appmanifest_4444.acf"
mkmap "$(for a in 387290 4115450 1174180 1057090 3333; do maprow $a notproton-fex-rosetta-41303; done; maprow 2222 notproton-26.3; maprow 5555 notproton-fex-41303; maprow 4080220 notproton-fex-rosetta-41303; maprow 2483190 notproton-fex-41303; maprow 4444 notproton-26.3)"
check '! has "$("$BIN" --rows-by-game)" "4444"' "a game on a tool the row is not for, and not set up in Game Feel, is not named at all"
# MacGameFix's own play scripts (the user, 2026-12-15): F1 25's and EA SPORTS FC 27's fixes put
# theirs right before %command%, and the rows go in front of it, the script kept where it is. A
# game's own script only, as its installer writes it: F1 25's script in another game's options is
# a program that is not ours. Until 2026-12-15 those two games were refused as starting with a
# program, and such a refusal is tried once more; another game's old refusal stays.
export RGF1S="$SUPPORT/MacGameFix/swofty/f125-swofty-play.sh" RGFCS="$SUPPORT/MacGameFix/fc27-live-editor/fc27-le-play.sh"
for a in 3059520 4080220 4090000; do printf '"AppState"\n{\n\t"appid"\t\t"%s"\n\t"name"\t\t"Game %s"\n}\n' "$a" "$a" > "$RG/steamapps/appmanifest_$a.acf"; done
# EA SPORTS FC 27 has an entry from the start, for the Pipeline cache row (above), which the passes
# since then wrote rows into: this one takes its place, and what was noted for the first goes with it.
/usr/bin/perl -ni -e 'print unless /^\t\t"4080220" \{ "LaunchOptions" "[^\n]*" \}$/' "$RGVDF"
sed -i '' '/^4080220 /d' "$SUPPORT/MacGameFix/notproton-rows.applied"; rm -f "$SUPPORT/MacGameFix/notproton-rows/4080220-"*.json
# The Pipeline cache row's place before FC 27's script is checked above; out here, so what follows
# looks at the every-game rows alone.
"$BIN" --plugins-remove NOTPROTON_MGF_PIPELINE_CACHE >/dev/null 2>&1
/usr/bin/perl -pi -e 's/(\t\t"1174180")/\t\t"3059520" { "LaunchOptions" "NOTPROTON_MGF_FANS=1 \\"$ENV{RGF1S}\\" %command%" }\n\t\t"4080220" { "LaunchOptions" "NOTPROTON_MGF_CONTROLS=1 NOTPROTON_MGF_FANS=1 \\"$ENV{RGFCS}\\" %command%" }\n\t\t"4090000" { "LaunchOptions" "\\"$ENV{RGF1S}\\" %command%" }\n$1/' "$RGVDF"
RGF1="$(opts 3059520)"; RGFC="$(opts 4080220)"; RGFX="$(opts 4090000)"
for r in NOTPROTON_MGF_AUDIO_RATE NOTPROTON_MGF_CONTROLS NOTPROTON_OPUS_VP9; do
  printf '3059520 %s refused the launch options start with a program\n4080220 %s refused the launch options start with a program\n' "$r" "$r" >> "$SUPPORT/MacGameFix/notproton-rows.applied"
done
printf '4090000 NOTPROTON_MGF_AUDIO_RATE refused the launch options start with a program\n' >> "$SUPPORT/MacGameFix/notproton-rows.applied"
mkmap "$(for a in 387290 4115450 1174180 1057090 3333; do maprow $a notproton-fex-rosetta-41303; done; maprow 2222 notproton-26.3; maprow 5555 notproton-fex-41303; maprow 4444 notproton-26.3; for a in 3059520 4080220 4090000; do maprow $a notproton-fex-rosetta-41428; done)"
check 'has "$("$BIN" --rows-by-game-report)" "3059520 NOTPROTON_MGF_AUDIO_RATE (every game): to switch on while Steam is closed" && has "$("$BIN" --rows-by-game-report)" "4090000 NOTPROTON_MGF_AUDIO_RATE (every game): not switched on, the launch options start with a program"' "a game whose play script of ours was refused before is to be tried again, and another game's old refusal stays"
OUT=$("$BIN" --rows-by-game)
check 'has "$OUT" "3059520 NOTPROTON_MGF_AUDIO_RATE: switched on (every game)" && has "$OUT" "3059520 NOTPROTON_MGF_CONTROLS: switched on (every game)" && has "$OUT" "3059520 NOTPROTON_OPUS_VP9: switched on (every game)" && [ "$(opts 3059520)" = "NOTPROTON_OPUS_VP9=1 NOTPROTON_MGF_CONTROLS=1 NOTPROTON_MGF_AUDIO_RATE=1 $RGF1" ]' "F1 25's rows go in front of its play script, which stays right before %command%, also where they were refused before"
check 'has "$OUT" "4080220 NOTPROTON_MGF_AUDIO_RATE: switched on (every game)" && has "$OUT" "4080220 NOTPROTON_OPUS_VP9: switched on (every game)" && [ "$(opts 4080220)" = "NOTPROTON_OPUS_VP9=1 NOTPROTON_MGF_AUDIO_RATE=1 $RGFC" ]' "and EA SPORTS FC 27's in front of its own, a row it had already kept as it was"
check 'has "$OUT" "4090000 NOTPROTON_MGF_CONTROLS: not switched on, the game'"'"'s launch options start with a program that is not ours" && ! has "$OUT" "4090000 NOTPROTON_MGF_AUDIO_RATE:" && [ "$(opts 4090000)" = "$RGFX" ] && /usr/bin/grep -qx "4090000 NOTPROTON_MGF_CONTROLS refused the launch options start with a program that is not ours" "$SUPPORT/MacGameFix/notproton-rows.applied" && /usr/bin/grep -qx "4090000 NOTPROTON_MGF_AUDIO_RATE refused the launch options start with a program" "$SUPPORT/MacGameFix/notproton-rows.applied"' "F1 25's script in another game's options is a program that is not ours: refused, recorded so, and its old refusal not tried again"
check '! /usr/bin/grep -q "^3059520 .* refused" "$SUPPORT/MacGameFix/notproton-rows.applied" && ! /usr/bin/grep -q "^4080220 .* refused" "$SUPPORT/MacGameFix/notproton-rows.applied" && [ -z "$("$BIN" --rows-by-game | /usr/bin/grep -E "^(3059520|4080220|4090000) NOTPROTON_[A-Z0-9_]*:")" ]' "the old refusals are gone from the record, and the next pass tries none of the three games again"
# Game Feel offers the row only on a tool whose controls passed their checks (ControlsChecks): 41303's here.
RGMAP="$(for a in 387290 4115450 1174180 1057090 3333; do maprow $a notproton-fex-rosetta-41303; done; maprow 2222 notproton-26.3; maprow 5555 notproton-fex-41303; maprow 4444 notproton-26.3; for a in 4080220 4090000; do maprow $a notproton-fex-rosetta-41428; done)"
mkmap "$RGMAP$(maprow 3059520 notproton-fex-rosetta-41303)"
check '[ "$("$BIN" --controls-row status 3059520)" = "on, switched on here" ] && [ "$("$BIN" --controls-row off 3059520)" = off ] && [ "$(opts 3059520)" = "NOTPROTON_OPUS_VP9=1 NOTPROTON_MGF_AUDIO_RATE=1 $RGF1" ] && [ "$("$BIN" --controls-row on 3059520)" = "on, switched on here" ] && [ "$(opts 3059520)" = "NOTPROTON_MGF_CONTROLS=1 NOTPROTON_OPUS_VP9=1 NOTPROTON_MGF_AUDIO_RATE=1 $RGF1" ]' "Game Feel switches the controls row off and on in front of F1 25's play script too"
# A catalog of fixes from before 2026-12-15 has a writer that dies on --keep, and a catalog
# published later from a branch without it is the active one (the review of 2026-12-15). Game
# Feel still reads the row in front of the script, and the pass leaves the two games waiting.
sed 's/'"'"'--keep'"'"'/'"'"'--keep-unknown'"'"'/g' "$T/slo.pl" > "$T/slo-old.pl"
mkmap "$(for a in 387290 4115450 1174180 1057090 3333 3059520 4080220; do maprow $a notproton-fex-rosetta-41303; done; maprow 2222 notproton-26.3; maprow 5555 notproton-fex-41303; maprow 4444 notproton-26.3; maprow 4090000 notproton-fex-rosetta-41428)"
RGS1="$("$BIN" --controls-row status 3059520)"; RGSC="$("$BIN" --controls-row status 4080220)"
check '[ "$RGS1" = "on, switched on here" ] && has "$RGSC" "on" && [ "$(MACGAMEFIX_LAUNCH_OPTIONS="$T/slo-old.pl" "$BIN" --controls-row status 3059520)" = "$RGS1" ] && [ "$(MACGAMEFIX_LAUNCH_OPTIONS="$T/slo-old.pl" "$BIN" --controls-row status 4080220)" = "$RGSC" ] && has "$(MACGAMEFIX_LAUNCH_OPTIONS="$T/slo-old.pl" /usr/bin/perl "$T/slo-old.pl" status 3059520 "$T/j-old.json" --keep "$RGF1S" NOTPROTON_MGF_CONTROLS=1 2>&1)" "not KEY=VALUE: --keep"' "with a writer that does not know --keep, Game Feel reads the rows in front of F1 25's and FC 27's play scripts as before"
mkmap "$RGMAP$(maprow 3059520 notproton-fex-rosetta-41428)"
sed -i '' '/^4080220 NOTPROTON_MGF_CONTROLS /d' "$SUPPORT/MacGameFix/notproton-rows.applied"; rm -f "$SUPPORT/MacGameFix/notproton-rows/4080220-NOTPROTON_MGF_CONTROLS.json"
printf '4080220 NOTPROTON_MGF_CONTROLS refused the launch options start with a program\n' >> "$SUPPORT/MacGameFix/notproton-rows.applied"
RGFC2="$(opts 4080220)"
OUT=$(MACGAMEFIX_LAUNCH_OPTIONS="$T/slo-old.pl" "$BIN" --rows-by-game)
check '! has "$OUT" "4080220 NOTPROTON_MGF_CONTROLS:" && [ "$(opts 4080220)" = "$RGFC2" ] && has "$(MACGAMEFIX_LAUNCH_OPTIONS="$T/slo-old.pl" "$BIN" --rows-by-game-report)" "4080220 NOTPROTON_MGF_CONTROLS (every game): waits for a catalog of fixes that keeps the game'"'"'s play script" && ! /usr/bin/grep -q "^4080220 .* not ours" "$SUPPORT/MacGameFix/notproton-rows.applied"' "with that writer, a row of FC 27's refused before waits, untouched and not refused again"
OUT=$("$BIN" --rows-by-game)
check 'has "$OUT" "4080220 NOTPROTON_MGF_CONTROLS: switched on (every game)" && [ "$(opts 4080220)" = "$RGFC2" ] && ! /usr/bin/grep -q "^4080220 .* refused" "$SUPPORT/MacGameFix/notproton-rows.applied"' "with a writer that keeps it, the row goes in: FC 27 had it in its own options already, which stay as they were"
OUT=$("$BIN" --plugins-remove NOTPROTON_MGF_CONTROLS)
BACKN="$(printf '%s\n' "$OUT" | /usr/bin/grep -c -E '^[0-9]+ NOTPROTON_MGF_CONTROLS: launch options given back$')"
# The plugin's own lines (row, library, a variant where it has one) stay as they are, first.
RMSUM="$(printf '%s\n' "$OUT" | "$BIN" --plugins-summary)"
check '[ "$BACKN" -gt 3 ] && [ "$(printf "%s\n" "$RMSUM" | tail -n 1)" = "Launch options given back for $BACKN games." ] && ! printf "%s\n" "$RMSUM" | /usr/bin/grep -q -E "^[0-9]+ NOTPROTON_" && [ "$(printf "%s\n" "$RMSUM" | /usr/bin/sed \$d)" = "$(printf "%s\n" "$OUT" | /usr/bin/grep -v -E "^[0-9]+ NOTPROTON_")" ] && has "$RMSUM" "DualSense controllers row: removed"' "the window says a removal's launch options given back in one sentence"
check '[ "$(printf "%s\n" "$OUT" | "$BIN" --plugins-outcome remove done | head -n 2)" = "$(printf "%s\n" "Removed. What was done is in Settings › Log." "--")" ] && [ "$(printf "%s\n" "$OUT" | "$BIN" --plugins-outcome remove done | /usr/bin/sed "1,2d" | tail -n "$BACKN" | /usr/bin/grep -c -E "^[0-9]+ NOTPROTON_MGF_CONTROLS: launch options given back$")" = "$BACKN" ]' "after a removal that went through, the section says only where the rest is, and the Log keeps every game's line"
check 'has "$OUT" "387290 NOTPROTON_MGF_CONTROLS: launch options given back" && [ "$(opts 387290)" = "NOTPROTON_OPUS_VP9=1 MINE=1 %command%" ] && ! has "$(opts 1057090)" "NOTPROTON_MGF_CONTROLS"' "removing the plugin takes the row out of every game it went into, and leaves each game its own options"
check '[ "$(opts 5555)" = "NOTPROTON_OPUS_VP9=1 %command%" ]' "and out of a game on the FEX tool"
check 'has "$OUT" "1174180 NOTPROTON_MGF_CONTROLS: launch options given back" && [ "$(opts 1174180)" = "NOTPROTON_OPUS_VP9=1 %command%" ] && [ ! -e "$SUPPORT/MacGameFix/notproton-rows/1174180-NOTPROTON_MGF_CONTROLS.json" ] && ! /usr/bin/grep -q "1174180 NOTPROTON_MGF_CONTROLS" "$SUPPORT/MacGameFix/notproton-rows.applied"' "removing the plugin gives each game its launch options back as they were"
printf '{"schema": 2, "games": [{"appid": "387290", "title": "x", "rows": ["NOTPROTON_MGF_SHADERS"]}]}\n' > "$T/rows-2.json"
check '! has "$(MACGAMEFIX_ROWS_TABLE="$T/rows-2.json" "$BIN" --rows-by-game-report)" "(catalog)"' "a table of a newer schema than the app reads is not applied"
OUT=$("$BIN" --plugins-remove NOTPROTON_OPUS_VP9)
check 'has "$OUT" "387290 NOTPROTON_OPUS_VP9: launch options given back" && ! has "$(opts 1174180)$(opts 5555)$(opts 387290)$(opts 3333)" "NOTPROTON_OPUS_VP9" && [ "$(opts 387290)" = "MINE=1 %command%" ] && ! /usr/bin/grep -q "NOTPROTON_OPUS_VP9" "$SUPPORT/MacGameFix/notproton-rows.applied"' "removing the Video codecs plugin takes its row out of every game it went into, and leaves each game its own options"
OUT=$("$BIN" --plugins-remove NOTPROTON_MGF_AUDIO_RATE)
check 'has "$OUT" "Audio at any output rate row: removed" && has "$OUT" "Audio at any output rate variant: removed" && has "$OUT" "6666 NOTPROTON_MGF_AUDIO_RATE: launch options given back" && has "$OUT" "7777 NOTPROTON_MGF_AUDIO_RATE: launch options given back" && ! has "$(opts 6666)$(opts 7777)" "NOTPROTON_MGF_AUDIO_RATE" && [ ! -e "$NPP/mgf-audio-rate.conf" ] && [ ! -e "$SUPPORT/notproton/variants/mgf-audio-rate.conf" ] && [ ! -e "$SUPPORT/MacGameFix/audio-rate" ] && ! /usr/bin/grep -q "NOTPROTON_MGF_AUDIO_RATE" "$SUPPORT/MacGameFix/notproton-rows.applied"' "removing the Audio at any output rate plugin takes its row, its variant and its files out, and its row out of every game it went into"
check '[ "$(opts 3059520)" = "$RGF1" ] && [ "$(opts 4080220)" = "$RGFC" ] && [ "$(opts 4090000)" = "$RGFX" ] && [ ! -e "$SUPPORT/MacGameFix/notproton-rows/3059520-NOTPROTON_MGF_AUDIO_RATE.json" ]' "with the three plugins removed, F1 25 and EA SPORTS FC 27 have their launch options back byte for byte, play script and all, and FC 27 keeps the controls row it had"
unset RGF1S RGFCS
"$BIN" --plugins-remove NOTPROTON_MGF_SHADERS >/dev/null
rm -rf "$RG/steamapps/appmanifest_"* "$RG/userdata" "$RG/config" "$SUPPORT/MacGameFix/notproton-rows" "$SUPPORT/MacGameFix/notproton-rows.applied" "$NPHOST"
rm -f "$NPP"/*.conf "$NPP"/*.dylib "$NPNOTE"
rm -rf "$CT"
unset MACGAMEFIX_LAUNCH_OPTIONS MACGAMEFIX_ROWS_TABLE MGVF_STEAM_RUNNING MGVF_NOTPROTON_RUNNING MGVF_NOTPROTON_VERSION

echo "== Native ports with their own installer"
# NightSightProductions' ports and the two Ori ports come as a disk image with an installer.
# MacGameFix downloads the one file the catalog names, checks its size and SHA-256, takes the
# installer out and lets the image go
# (NativeInstallers.swift). A disk image made here stands in for a port's, at a file:// address.
NIRES="$HERE/MacGameFix.app/Contents/Resources"
check '/usr/bin/python3 -c "
import json, re, sys
t = json.load(open(sys.argv[1]))
ns = [p for p in t[\"ports\"] if p[\"by\"] == \"NightSightProductions\"]; own = [p for p in t[\"ports\"] if p[\"by\"] == \"MathiasKowoll\"]
ok = t[\"schema\"] == 1 and len(ns) == 6 and len(own) == 2 and len(t[\"ports\"]) == 8 and all(p[\"bundle\"] == \"recomp\" and p[\"url\"].startswith(\"https://github.com/NightSightProductions/\") for p in ns) and all(p[\"bundle\"].endswith(\"-recomp\") and p[\"bundleID\"].endswith(\".\" + p[\"bundle\"]) and p[\"url\"].startswith(\"https://github.com/MathiasKowoll/\") and p[\"buildTime\"] for p in own) and all(re.fullmatch(\"[0-9a-f]{64}\", p[\"sha256\"]) and p[\"size\"] > 0 and p[\"url\"].endswith(\".dmg\") and \"/v\" + p[\"version\"] + \"/\" in p[\"url\"] for p in t[\"ports\"])
sys.exit(0 if ok else 1)" "$NIRES/native-installers.json"' "the app carries the table of eight ports (six of NightSightProductions', two Ori ports), each with one release's file by its address, size and SHA-256"
check '/usr/bin/python3 -c "
import json, sys
t = json.load(open(sys.argv[1]))
sys.exit(0 if all(p[\"url\"] == \"https://github.com/\" + p[\"repo\"] + \"/releases/download/v\" + p[\"version\"] + \"/\" + p[\"asset\"] for p in t[\"ports\"]) else 1)" "$NIRES/native-installers.json"' "and each names its GitHub repository and its installer's file there, the release it names being one of that repository's"
NI="$T/ni"; mkdir -p "$NI/dmg/Install Fake Recomp.app/Contents/MacOS"
# A program of its own, so that it shows as a process by its path when it runs (a copy of the
# system's sleep is not let run from another place).
printf '#include <stdlib.h>\n#include <unistd.h>\nint main(int c, char **v) { sleep(c > 1 ? atoi(v[1]) : 1); return 0; }\n' > "$NI/wait.c" && clang -o "$NI/dmg/Install Fake Recomp.app/Contents/MacOS/Install" "$NI/wait.c"
/usr/bin/hdiutil create -volname Fake -srcfolder "$NI/dmg" -ov -format UDZO "$NI/Fake.dmg" >/dev/null
NISHA=$(/usr/bin/shasum -a 256 "$NI/Fake.dmg" | cut -d" " -f1); NISIZE=$(/usr/bin/stat -f %z "$NI/Fake.dmg")
nitable() { printf '{"schema": %s, "ports": [{"id": "fake-port", "title": "Fake, recomp", "summary": "s", "by": "Someone", "steamApp": "5151", "gameExecutable": "Fake_x64.exe", "app": "Fake.app", "bundle": "recomp", "installer": "%s", "version": "%s", "url": "file://%s", "sha256": "%s", "size": %s, "page": "https://example.com"}]}\n' "$1" "$2" "$3" "$NI/Fake.dmg" "$4" "$NISIZE" > "$NI/table.json"; }
export MACGAMEFIX_NATIVE_INSTALLERS="$NI/table.json"
nitable 1 "Install Fake Recomp.app" 1.2.0 "$NISHA"
NIDIR="$SUPPORT/MacGameFix/native-installers"
nirep() { "$BIN" --native-installers-report; }
check '[ "$(nirep)" = "fake-port 1.2.0: not installed; the game is in no Steam library" ]' "a port is not installed until its app is in Applications, and its game is looked for in the Steam libraries"
NIST="$MACGAMEFIX_HOME/Library/Application Support/Steam/steamapps"; mkdir -p "$NIST/common/FakeGame"
printf '"AppState"\n{\n\t"appid"\t\t"5151"\n\t"installdir"\t\t"FakeGame"\n}\n' > "$NIST/appmanifest_5151.acf"
check 'has "$(nirep)" "the game is in no Steam library" && : > "$NIST/common/FakeGame/Fake_x64.exe" && has "$(nirep)" "the game is in a Steam library"' "the game counts as there where its Steam folder holds the Windows program"
OUT=$("$BIN" --native-installer-stage fake-port) && RC=0 || RC=$?
check '[ "$RC" = 0 ] && [ "$OUT" = "$NIDIR/fake-port/Install Fake Recomp.app" ] && [ -x "$OUT/Contents/MacOS/Install" ] && [ -f "$NIDIR/fake-port-1.2.0.dmg" ] && [ ! -e "$NIDIR/mount-fake-port" ] && ! /usr/bin/hdiutil info | /usr/bin/grep -q "mount-fake-port"' "the installer is downloaded, checked and taken out of its disk image, and the image is not left mounted"
# While the installer MacGameFix took out runs, the port reads as being installed, and as it was once it ends.
"$NIDIR/fake-port/Install Fake Recomp.app/Contents/MacOS/Install" 30 & NIPID=$!
for i in 1 2 3 4 5 6 7 8 9 10; do /bin/ps -axo comm= | /usr/bin/grep -qF "$NIDIR/fake-port/" && break; sleep 0.2; done
check 'has "$(nirep)" "fake-port 1.2.0: its installer is running"' "a port whose installer is running says so"
kill "$NIPID" 2>/dev/null || true; wait "$NIPID" 2>/dev/null || true
check 'has "$(nirep)" "fake-port 1.2.0: not installed"' "and reads as it stands once the installer has ended"
nitable 1 "Install Fake Recomp.app" 1.2.0 "0000000000000000000000000000000000000000000000000000000000000000"
OUT=$("$BIN" --native-installer-stage fake-port) && RC=0 || RC=$?
check '[ "$RC" = 1 ] && has "$OUT" "is not the installer its release lists" && [ ! -e "$NIDIR/fake-port-1.2.0.dmg" ]' "a file that is not the one the catalog names, by its SHA-256, is deleted and not opened"
nitable 1 "Install Nothing.app" 1.2.0 "$NISHA"
OUT=$("$BIN" --native-installer-stage fake-port) && RC=0 || RC=$?
check '[ "$RC" = 1 ] && has "$OUT" "The disk image has no Install Nothing.app" && [ ! -e "$NIDIR/fake-port/Install Nothing.app" ] && ! /usr/bin/hdiutil info | /usr/bin/grep -q "mount-fake-port"' "a disk image without the installer the catalog names is refused, and let go"
nitable 1 "Install Fake Recomp.app" 1.2.0 "$NISHA"
# Steam leaves a shortcut called after the game in the user's Applications: an application with no
# bundle identifier, which is not the port.
mkdir -p "$MACGAMEFIX_HOME/Applications/Fake.app/Contents"
printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleExecutable</key><string>run.sh</string></dict></plist>\n' > "$MACGAMEFIX_HOME/Applications/Fake.app/Contents/Info.plist"
check 'has "$(nirep)" "fake-port 1.2.0: not installed"' "an application with the name of the port that is not the port, as a Steam shortcut called after the game, is not the port installed"
printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.example.Fake-Recomp</string></dict></plist>\n' > "$MACGAMEFIX_HOME/Applications/Fake.app/Contents/Info.plist"
check 'has "$(nirep)" "fake-port 1.2.0: installed, by an installer MacGameFix did not open"' "a port whose app is in Applications is installed, whoever installed it"
printf 'fake-port 1.1.0\n' > "$SUPPORT/MacGameFix/native-installers.installed"
check 'has "$(nirep)" "fake-port 1.2.0: installed, 1.1.0; 1.2.0 to install"' "a later version in the catalog than the installer last opened is an update to install"
printf 'fake-port 1.2.0\n' > "$SUPPORT/MacGameFix/native-installers.installed"
check 'has "$(nirep)" "fake-port 1.2.0: installed, 1.2.0;"' "and the same version is up to date"
nitable 2 "Install Fake Recomp.app" 1.2.0 "$NISHA"
check '[ "$(nirep)" = "native installers: none" ]' "a table of a newer schema than the app reads is not used"
nitable 1 "../Install Fake Recomp.app" 1.2.0 "$NISHA"
check '[ "$(nirep)" = "native installers: none" ] && ! "$BIN" --native-installer-stage fake-port >/dev/null' "an installer name that is a path is not a port"
# A port that names its GitHub repository and its file there has that repository's latest release.
# A folder stands for GitHub: a release as its API writes one, for each repository.
nirtable() { printf '{"schema": 1, "ports": [{"id": "fake-port", "title": "Fake, recomp", "summary": "s", "by": "Someone", "steamApp": "5151", "gameExecutable": "Fake_x64.exe", "app": "Fake.app", "bundle": "recomp", "installer": "Install Fake Recomp.app", "repo": "%s", "asset": "Fake.dmg", "version": "1.2.0", "url": "file://%s", "sha256": "%s", "size": %s, "page": "https://example.com"}]}\n' "$1" "$NI/Fake.dmg" "$NISHA" "$NISIZE" > "$NI/table.json"; }
NIREL="$T/ni-releases"; mkdir -p "$NIREL"
nirel() { printf '{"tag_name": "v%s", "draft": false, "prerelease": %s, "assets": [{"name": "%s", "size": %s, "digest": "sha256:%s", "browser_download_url": "%s"}]}\n' "$1" "$2" "$3" "$NISIZE" "$4" "$5" > "$NIREL/someone_fake.json"; }
export MACGAMEFIX_NATIVE_RELEASES="$NIREL"
nirtable someone/fake
check 'has "$(nirep)" "fake-port 1.2.0: installed, 1.2.0;" && has "$(nirep)" "from the catalog'"'"'s release, as GitHub did not answer"' "a port whose repository does not answer has the catalog's release, and the report says so"
cp "$NI/Fake.dmg" "$NI/Fake-1.3.0.dmg"
nirel 1.3.0 false Fake.dmg "$NISHA" "file://$NI/Fake-1.3.0.dmg"
check 'has "$(nirep)" "fake-port 1.3.0: installed, 1.2.0; 1.3.0 to install" && has "$(nirep)" "from its latest release on GitHub"' "the repository's latest release is the port's, with no change to the catalog, and is offered as an update"
OUT=$("$BIN" --native-installer-stage fake-port) && RC=0 || RC=$?
check '[ "$RC" = 0 ] && [ -f "$NIDIR/fake-port-1.3.0.dmg" ] && [ -x "$OUT/Contents/MacOS/Install" ]' "and its installer is downloaded from that release, checked by the size and SHA-256 it lists, and taken out"
nirel 1.3.1 false Fake.dmg "0000000000000000000000000000000000000000000000000000000000000000" "file://$NI/Fake-1.3.0.dmg"
OUT=$("$BIN" --native-installer-stage fake-port) && RC=0 || RC=$?
check '[ "$RC" = 1 ] && has "$OUT" "is not the installer its release lists" && [ ! -e "$NIDIR/fake-port-1.3.1.dmg" ]' "a file that is not the one its release lists, by its SHA-256, is deleted and not opened"
nirel 1.3.0 false Other.dmg "$NISHA" "file://$NI/Fake-1.3.0.dmg"
check 'has "$(nirep)" "fake-port 1.2.0: installed, 1.2.0;"' "a release without the port's file is not used"
nirel 1.3.0 true Fake.dmg "$NISHA" "file://$NI/Fake-1.3.0.dmg"
check 'has "$(nirep)" "fake-port 1.2.0: installed, 1.2.0;"' "nor a pre-release"
nirel 1.3.0 false Fake.dmg "$NISHA" "https://example.com/Fake.dmg"
check 'has "$(nirep)" "fake-port 1.2.0: installed, 1.2.0;"' "nor one whose file is not in that repository's own releases"
nirel 1.3.0 false Fake.dmg "$NISHA" "file://$NI/Fake-1.3.0.dmg"
nirtable "someone/../fake"
check 'has "$(nirep)" "fake-port 1.2.0: installed, 1.2.0;" && ! has "$(nirep)" "from "' "a repository name that is a path is not asked"
unset MACGAMEFIX_NATIVE_RELEASES
nitable 1 "Install Fake Recomp.app" 1.2.0 "$NISHA"
# A port added to Steam as a non-Steam game (SteamShortcuts.add): an entry as Steam writes one, put
# in before the end of each account's shortcuts.vdf with everything else left byte for byte, only
# with Steam closed. A reader of the binary file, apart from the app's own, says what is in it.
cat > "$T/shortcuts.py" <<'PYSC'
import struct, sys
d = open(sys.argv[1], "rb").read()
i = 0
def cstr():
    global i
    j = d.index(b"\0", i); s = d[i:j].decode(); i = j + 1; return s
assert d[0] == 0; i = 1; assert cstr() == "shortcuts"
path = []; n = 0
while True:
    t = d[i]; i += 1
    if t == 8:
        if not path: break
        path.pop(); continue
    k = cstr()
    if t == 0:
        path.append(k)
        if len(path) == 1: n += 1
    elif t == 1: print(".".join(path + [k]) + "=" + cstr())
    elif t == 2: print(".".join(path + [k]) + "=%d" % struct.unpack("<I", d[i:i+4])[0]); i += 4
    else: sys.exit("type %d" % t)
assert d[i:] == b"\x08", d[i:]
print("count=%d" % n)
PYSC
scread() { /usr/bin/python3 "$T/shortcuts.py" "$1"; }
NSU="$MACGAMEFIX_HOME/Library/Application Support/Steam/userdata/7/config"; mkdir -p "$NSU"; NSF="$NSU/shortcuts.vdf"
NSA="$MACGAMEFIX_HOME/Applications/Fake.app"; NSB="$MACGAMEFIX_HOME/Applications/Other Port.app"; mkdir -p "$NSB/Contents/Resources"
printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleIconFile</key><string>Icon</string></dict></plist>\n' > "$NSB/Contents/Info.plist"; : > "$NSB/Contents/Resources/Icon.icns"
sc() { MGVF_STEAM_RUNNING="${SCSTEAM:-0}" "$BIN" --steam-shortcut "$@"; }
check '[ "$(sc has "$NSA")" = "not in Steam" ]' "a port that is in no account's list of non-Steam games is not in Steam"
OUT=$(SCSTEAM=1 sc add "Fake" "$NSA") && RC=0 || RC=$?
check '[ "$RC" = 1 ] && has "$OUT" "Steam is open. Quit it, then add the game" && [ ! -e "$NSF" ]' "with Steam open nothing is added, and no file is made"
check '[ "$(sc add "Fake" "$NSA")" = "added for 1 account(s)" ] && [ "$(sc has "$NSA")" = "in Steam" ]' "with Steam closed the port is added to the account, where there was no list yet"
R=$(scread "$NSF")
check 'has "$R" "count=1" && has "$R" "0.AppName=Fake" && has "$R" "0.Exe=\"$NSA\"" && has "$R" "0.StartDir=\"$MACGAMEFIX_HOME/Applications\"" && has "$R" "0.AllowOverlay=1" && has "$R" "0.IsHidden=0" && has "$R" "0.tags.0=MacGameFix" && [ "$(printf "%s\n" "$R" | /usr/bin/sed -n "s/^0.appid=//p")" -ge 2147483648 ]' "the entry reads as one Steam writes: the name, the app and its folder in quotes, the overlay allowed, a tag, and an id with the top bit set"
cp "$NSF" "$T/shortcuts.one"
check '[ "$(sc add "Fake" "$NSA")" = "already in Steam" ] && cmp -s "$NSF" "$T/shortcuts.one"' "adding it again changes nothing"
check '[ "$(sc add "Other Port" "$NSB")" = "added for 1 account(s)" ] && cmp -s "$NSF.mgf-backup" "$T/shortcuts.one" && [ "$(/usr/bin/head -c $(( $(/usr/bin/stat -f %z "$T/shortcuts.one") - 2 )) "$NSF" | /usr/bin/shasum | cut -d" " -f1)" = "$(/usr/bin/head -c $(( $(/usr/bin/stat -f %z "$T/shortcuts.one") - 2 )) "$T/shortcuts.one" | /usr/bin/shasum | cut -d" " -f1)" ]' "a second port goes in after the first, whose bytes are untouched, and the list as it was is kept beside it"
R=$(scread "$NSF")
check 'has "$R" "count=2" && has "$R" "1.AppName=Other Port" && has "$R" "1.icon=$NSB/Contents/Resources/Icon.icns" && has "$R" "0.AppName=Fake"' "it is the second entry, with the icon of the app"
check 'has "$("$BIN" --steam-shortcut has "$NSB")" "in Steam"' "and reads as in Steam"
mkdir -p "$MACGAMEFIX_HOME/Library/Application Support/Steam/userdata/8/config"; printf 'not a list' > "$MACGAMEFIX_HOME/Library/Application Support/Steam/userdata/8/config/shortcuts.vdf"
cp "$NSF" "$T/shortcuts.two"; mkdir -p "$MACGAMEFIX_HOME/Applications/Third.app"
OUT=$(sc add "Third" "$MACGAMEFIX_HOME/Applications/Third.app") && RC=0 || RC=$?
check '[ "$RC" = 1 ] && has "$OUT" "does not read as Steam" && cmp -s "$NSF" "$T/shortcuts.two" && [ "$(cat "$MACGAMEFIX_HOME/Library/Application Support/Steam/userdata/8/config/shortcuts.vdf")" = "not a list" ]' "the file of one account that does not read as a list stops it before any account is written"
rm -rf "$MACGAMEFIX_HOME/Library/Application Support/Steam/userdata" "$NSB" "$MACGAMEFIX_HOME/Applications/Third.app"
# Settings' Log (WindowLog): one list for every tab. Empty, it says what it is; a thing done is a
# header and what was said of it, and the same thing done again at once is listed once.
R=$("$BIN" --window-log-report)
check 'has "$R" "Nothing yet. What this window installs, removes or switches is listed here, until it is closed."' "an empty Log says what it lists"
check '[ "$(printf "%s\n" "$R" | /usr/bin/sed -n "3,4p")" = "$(printf "▸ BioShock Infinite, recomp\n  Build started.")" ]' "the first thing done is a header and what was said, with no blank line above it"
check '[ "$(printf "%s\n" "$R" | /usr/bin/grep -c "Game Feel — options for every game saved")" = 1 ]' "the same thing done twice in a row with nothing said is listed once"
check '[ "$(printf "%s\n" "$R" | /usr/bin/tail -4)" = "$(printf "\n▸ NotProton plugins — install Shaders kept whole\n  installed\n  1 row")" ]' "each line said is indented under its header, a blank line after the one before"
# The Update button of a port built from sources (NativePort.updateBrings): offered only while it
# could change the downloaded sources. Read from the folders, with no git and no network.
NPS="$SUPPORT/MacGameFix/NativePorts"; NPSB="$NPS/bioshock-infinite-recomp"
NPSPIN=$(/usr/bin/sed -n 's/.*"\([0-9a-f]\{40\}\)"),.*/\1/p' "$HERE/NativePort.swift" | /usr/bin/head -1)
check '[ ${#NPSPIN} = 40 ]' "the commit MacGameFix names for BioShock Infinite is read from the source"
R=$("$BIN" --native-sources-report)
check 'has "$R" "bioshock-infinite-recomp: Update offered" && has "$R" "bioshock-infinite-recomp: not downloaded"' "sources that are not downloaded yet have something to get"
mkdir -p "$NPSB/.git"; printf '%s\n' "$NPSPIN" > "$NPSB/.git/HEAD"
R=$("$BIN" --native-sources-report)
check 'has "$R" "bioshock-infinite-recomp: Update not offered" && has "$R" "at the commit MacGameFix names"' "downloaded sources at the commit MacGameFix names offer no Update"
printf '0123456789abcdef0123456789abcdef01234567\n' > "$NPSB/.git/HEAD"
check 'has "$("$BIN" --native-sources-report)" "bioshock-infinite-recomp: Update offered"' "at another commit, Update is offered"
printf 'ref: refs/heads/main\n' > "$NPSB/.git/HEAD"
check 'has "$("$BIN" --native-sources-report)" "bioshock-infinite-recomp: Update offered"' "on a branch, Update is offered"
mkdir -p "$NPS/BMAA-Recomp/.git" "$NPS/Recomp-Framework/.git" "$NPS/DecompRecomp/.git"
for d in BMAA-Recomp Recomp-Framework DecompRecomp; do printf 'ref: refs/heads/main\n' > "$NPS/$d/.git/HEAD"; done
R=$("$BIN" --native-sources-report)
check 'has "$R" "BMAA-Recomp: Update offered" && has "$R" "BMAA-Recomp: follows its branch"' "a port with no commit named follows its branch, and always offers Update"
rm -rf "$NPS"
rm -rf "$NI" "$NIDIR" "$SUPPORT/MacGameFix/native-installers.installed" "$MACGAMEFIX_HOME/Applications/Fake.app" "$NIST/appmanifest_5151.acf" "$NIST/common/FakeGame"
unset MACGAMEFIX_NATIVE_INSTALLERS

echo "== Game Mode for CrossOver's games: what an earlier version left is taken away"
# The switch is gone (NotProton does this for its games); a Mac where it was on has links in ntdll's
# folders for the loader and helper apps in MacGameFix's folder, made here as that version left them.
export MACGAMEFIX_TEMP_DIR="$T/tmp"
WT="$T/tmp/winetemp-1-2-3-4"; COPY="$SUPPORT/MacGameFix/GameMode/CrossOver GM 27.0.0.41073 x86_64/CrossOver Game.app"
mkdir -p "$WT" "$COPY/Contents/MacOS"; : > "$COPY/Contents/MacOS/wine"; : > "$SUPPORT/MacGameFix/GameMode/scan.json"
ln -s "$COPY/Contents/MacOS/ModeGame.exe" "$WT/ModeGame.exe"
ln -s "$T/elsewhere/wine" "$WT/Other.exe"; : > "$WT/Plain.exe"
printf '{"kept":[],"updates":false,"modulesUpdates":false,"gameMode":true}' > "$SUPPORT/MacGameFix/automatic.json"
OUT="$("$BIN" --agent-once 2>&1)"
check '[ ! -L "$WT/ModeGame.exe" ] && [ ! -d "$SUPPORT/MacGameFix/GameMode" ]' "the agent takes the links of ours and the helper apps away, with settings that still say it is on"
check '[ "$(readlink "$WT/Other.exe")" = "$T/elsewhere/wine" ] && [ -f "$WT/Plain.exe" ]' "a link of somebody else and a file of ntdll are left alone"
check 'has "$OUT" "is no longer part of MacGameFix"' "and it says so"
check '! has "$("$BIN" --agent-once 2>&1)" "is no longer part of MacGameFix"' "once: the next pass has nothing to take and says nothing"
printf '{"kept":[],"updates":false,"modulesUpdates":false}' > "$SUPPORT/MacGameFix/automatic.json"
unset MACGAMEFIX_TEMP_DIR

echo "== a newer MacGameFix"
# The app asked about is a copy of this build, so that what is replaced is the copy.
# The newer ones are this build too, with another version and signed again with the
# identity that signed it: without a Developer ID no copy replaces itself, and only
# that refusal is checked.
A="$T/app"
mkdir -p "$A/installed"
cp -R "$HERE/MacGameFix.app" "$A/installed/"
COPY="$A/installed/MacGameFix.app/Contents/MacOS/MacGameFix"
copyv() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$A/installed/MacGameFix.app/Contents/Info.plist"; }
AUTH="$(codesign -dvv "$HERE/MacGameFix.app" 2>&1 | sed -n 's/^Authority=\(Developer ID Application: .*\)$/\1/p' | head -1)"
variant() { # <name> <version> <identity>: a copy of the build under that version, signed
  mkdir -p "$A/$1"
  cp -R "$HERE/MacGameFix.app" "$A/$1/"
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $2" -c "Set :CFBundleVersion $2" "$A/$1/MacGameFix.app/Contents/Info.plist"
  if [ "$3" = - ]; then codesign --force --deep --sign - "$A/$1/MacGameFix.app" >/dev/null 2>&1
  else codesign --force --options runtime --timestamp=none --sign "$3" "$A/$1/MacGameFix.app" >/dev/null 2>&1; fi
}
release() { # <name> <version GitHub names>: the folder's app as GitHub's latest release
  mkdir -p "$A/rel-$1"
  (cd "$A/$1" && ditto -c -k --norsrc --noextattr --keepParent MacGameFix.app "$A/rel-$1/MacGameFix-$2.zip")
  (cd "$A/rel-$1" && shasum -a 256 "MacGameFix-$2.zip" > "MacGameFix-$2.zip.sha256")
  /usr/bin/python3 - "$A/rel-$1" "$2" <<'PY'
import json, pathlib, sys
d, v = pathlib.Path(sys.argv[1]), sys.argv[2]
names = (f"MacGameFix-{v}.zip", f"MacGameFix-{v}.zip.sha256")
# The release's notes as they are written: a heading, items with a bold lead, nested ones.
body = f"## MacGameFix {v}\n\n### App\n\n- **One update for everything.** More words about it.\n  - A nested item.\n- A second thing. And more.\n"
json.dump({"tag_name": "v" + v, "html_url": f"https://example.invalid/releases/tag/v{v}", "body": body,
           "assets": [{"name": n, "browser_download_url": (d / n).as_uri()} for n in names]}, open(d / "release.json", "w"))
PY
}
appcheck() { MACGAMEFIX_APP_SOURCE="$A/rel-$1" "$COPY" --app-update-check 2>&1 || true; }
appupdate() { MACGAMEFIX_APP_SOURCE="$A/rel-$1" "$COPY" --app-update 2>&1 || true; }
appdue() { /usr/bin/python3 - "$SUPPORT/MacGameFix/agent-state.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["lastAppCheck"] = -1e9; json.dump(d, open(sys.argv[1], "w"))
PY
}
check 'has "$("$COPY" --app-update-check 2>&1)" "up to date ($APPV)"' "a release of this very version is nothing new"
if [ -z "$AUTH" ]; then
  variant new 9.9.9 -
  release new 9.9.9
  check 'has "$(appcheck new)" "available 9.9.9"' "a newer MacGameFix is found"
  check 'has "$(appupdate new)" "not signed with a Developer ID" && [ "$(copyv)" = "$APPV" ]' "a build signed ad hoc does not replace itself"
  check 'out="$(MACGAMEFIX_APP_SOURCE="$A/rel-new" "$COPY" --updates-report --downloaded 2>&1)"; has "$out" "notice | An update is available: MacGameFix 9.9.9." && has "$out" "button | none" && has "$out" "cannot | " && ! has "$out" "Relaunch"' "and its notice has no button: neither Update nor Relaunch"
  echo "  skip  this build has no Developer ID: the replacement itself is not checked"
else
  variant new 9.9.9 "$AUTH"
  release new 9.9.9
  check 'has "$(appcheck new)" "available 9.9.9"' "a newer MacGameFix is found"
  check 'has "$(appcheck new)" "brings One update for everything. A second thing."' "with what it brings, from the release's notes"
  # The agent says so once, the menu carries it, and with the setting off it does not look.
  printf '{"kept":[],"updates":false,"modulesUpdates":false}' > "$SUPPORT/MacGameFix/automatic.json"; appdue
  check 'has "$(MACGAMEFIX_APP_SOURCE="$A/rel-new" "$BIN" --agent-once 2>&1)" "MacGameFix 9.9.9 is available. Open MacGameFix to update. One update for everything. A second thing."' "the agent says so, and what it brings"
  check 'has "$(menu)" "app | Update to MacGameFix 9.9.9"' "and the menu offers it"
  appdue
  check '! has "$(MACGAMEFIX_APP_SOURCE="$A/rel-new" "$BIN" --agent-once 2>&1)" "is available"' "once for a version"
  appdue; "$BIN" --agent-once >/dev/null 2>&1
  check '! has "$(menu)" "app |"' "and no longer once the release is this version"
  printf '{"kept":[],"updates":false,"modulesUpdates":false,"appUpdates":false}' > "$SUPPORT/MacGameFix/automatic.json"; appdue
  check '! has "$(MACGAMEFIX_APP_SOURCE="$A/rel-new" "$BIN" --agent-once 2>&1)" "is available" && ! has "$(menu)" "app |"' "with the setting off, the agent does not look"
  printf '{"kept":[],"updates":false,"modulesUpdates":false}' > "$SUPPORT/MacGameFix/automatic.json"

  # The notice's one button. Relaunch is for a new MacGameFix alone, downloaded and
  # checked, with no catalog waiting; and then it is always there.
  notice() { MACGAMEFIX_APP_SOURCE="$A/rel-$1" "$COPY" --updates-report "${@:2}" 2>&1 || true; }
  fixeswait() { /usr/bin/python3 - "$SUPPORT/MacGameFix/agent-state.json" "$1" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["available"] = int(sys.argv[2]); json.dump(d, open(sys.argv[1], "w"))
PY
  }
  check 'out="$(notice new)"; has "$out" "notice | An update is available: MacGameFix 9.9.9." && has "$out" "button | Update" && ! has "$out" "Relaunch"' "a newer MacGameFix not yet downloaded is offered with Update"
  check 'out="$(notice new --downloaded)"; has "$out" "notice | MacGameFix 9.9.9 is ready. Relaunch to finish updating." && has "$out" "button | Relaunch"' "downloaded and checked, it has Relaunch"
  check '[ "$(copyv)" = "$APPV" ] && [ "$(ls "$A/installed")" = MacGameFix.app ]' "and nothing was put in the app's place before Relaunch"
  fixeswait 4999999999
  check 'out="$(notice new --downloaded)"; has "$out" "notice | An update is available: MacGameFix 9.9.9, new fixes." && has "$out" "button | Update" && ! has "$out" "Relaunch"' "with new fixes waiting beside it, Update comes first"
  check 'out="$("$COPY" --updates-report --downloaded 2>&1)"; has "$out" "notice | An update is available: new fixes." && has "$out" "button | Update" && ! has "$out" "Relaunch"' "new fixes alone never have Relaunch"
  fixeswait 0
  check 'has "$("$COPY" --updates-report --downloaded 2>&1)" "notice | none"' "and with nothing new there is no notice"

  # What is refused, and leaves the copy as it was.
  cp -R "$A/new" "$A/changed"; printf 'x' >> "$A/changed/MacGameFix.app/Contents/Resources/games.json"
  release changed 9.9.9
  check 'has "$(appupdate changed)" "not signed as MacGameFix is" && [ "$(copyv)" = "$APPV" ]' "an app changed after it was signed is refused"
  variant adhoc 9.9.9 -
  release adhoc 9.9.9
  check 'has "$(appupdate adhoc)" "not signed as MacGameFix is" && [ "$(copyv)" = "$APPV" ]' "one signed ad hoc is refused"
  check 'out="$(notice adhoc --downloaded)"; has "$out" "refused | " && has "$out" "button | Update" && ! has "$out" "Relaunch"' "and a download that was refused never has Relaunch"
  variant other 9.9.8 "$AUTH"
  release other 9.9.9
  mv "$A/rel-other/MacGameFix-9.9.9.zip" "$A/rel-other/x.zip"
  (cd "$A/other" && ditto -c -k --norsrc --noextattr --keepParent MacGameFix.app "$A/rel-other/MacGameFix-9.9.9.zip")
  (cd "$A/rel-other" && rm x.zip && shasum -a 256 MacGameFix-9.9.9.zip > MacGameFix-9.9.9.zip.sha256)
  check 'has "$(appupdate other)" "is MacGameFix 9.9.8, not 9.9.9" && [ "$(copyv)" = "$APPV" ]' "one of another version than the release names is refused"
  cp -R "$A/rel-new" "$A/rel-sum"
  /usr/bin/python3 - "$A/rel-sum" <<'PY'
import json, pathlib, sys
d = pathlib.Path(sys.argv[1]); r = json.load(open(d / "release.json"))
for a in r["assets"]: a["browser_download_url"] = (d / a["name"]).as_uri()
json.dump(r, open(d / "release.json", "w"))
(d / "MacGameFix-9.9.9.zip.sha256").write_text("0" * 64 + "  MacGameFix-9.9.9.zip\n")
PY
  check 'has "$(appupdate sum)" "does not match the release" && [ "$(copyv)" = "$APPV" ]' "a download that does not match the checksum is refused"
  check '[ "$(ls "$A/installed")" = MacGameFix.app ] && codesign --verify --deep --strict "$A/installed/MacGameFix.app" 2>/dev/null' "and every refusal left the app whole, with nothing beside it"

  # The service answers first; GitHub only when the service gives nothing that can be read.
  SUM="$(cut -d' ' -f1 "$A/rel-new/MacGameFix-9.9.9.zip.sha256")"
  /usr/bin/python3 - "$A" "$SUM" "$APPV" <<'PY'
import json, pathlib, sys
a, s, v = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3]
row = {"version": "9.9.9", "tag": "v9.9.9", "prerelease": False, "releaseUrl": "https://example.invalid/releases/tag/v9.9.9",
       "downloadUrl": (a / "rel-new" / "MacGameFix-9.9.9.zip").as_uri(), "sha256": s.upper(), "sizeBytes": 1, "minimumSystem": "14.0",
       "notes": "- **Said by the service.** And more."}
json.dump(row, open(a / "site-new.json", "w"))
json.dump(dict(row, version=v), open(a / "site-same.json", "w"))
json.dump(dict(row, downloadUrl="ftp://example.invalid/MacGameFix-9.9.9.zip"), open(a / "site-ftp.json", "w"))
(a / "site-broken.json").write_text("<html>502</html>")
PY
  check 'out="$(MACGAMEFIX_APP_SITE="$A/site-new.json" "$COPY" --app-update-check 2>&1)"; has "$out" "available 9.9.9" && has "$out" "brings Said by the service."' "the service's answer is taken, with what it says the version brings"
  check 'has "$(MACGAMEFIX_APP_SITE="$A/site-same.json" appcheck new)" "up to date"' "and GitHub is not asked when the service answers"
  check 'has "$(MACGAMEFIX_APP_SITE="$A/site-broken.json" appcheck new)" "available 9.9.9" && has "$(MACGAMEFIX_APP_SITE="$A/none.json" appcheck new)" "available 9.9.9"' "a service that answers nothing readable, or not at all, leaves the question to GitHub"
  check 'has "$(MACGAMEFIX_APP_SITE="$A/site-ftp.json" "$COPY" --app-update-check 2>&1)" "up to date"' "a download the service names over anything but HTTPS is not taken"

  # The service itself, as a stand-in on this Mac: a token for the app's client, then
  # the table with it. GitHub's stand-in is the release of this very version, so
  # "available" can only be the service's word.
  mkdir -p "$A/stub"
  cat > "$A/stub.py" <<'PY'
import http.server, json, pathlib, sys, urllib.parse
d = pathlib.Path(sys.argv[1]); row = pathlib.Path(sys.argv[2]).read_bytes(); issued = []
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def answer(self, status, body):
        self.send_response(status); self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def note(self, line):
        with open(d / "log", "a") as f: f.write(line + "\n")
    def do_POST(self):
        form = urllib.parse.parse_qs(self.rfile.read(int(self.headers.get("Content-Length", 0))).decode())
        good = (self.path == "/connect/token" and form.get("grant_type") == ["client_credentials"]
                and form.get("client_id") == ["Itsomax_MacGameFix_Updates"] and form.get("client_secret") == ["key+with a space"]
                and form.get("scope") == ["Itsomax.MacGameFix.AppReleases"])
        self.note("token " + ("given" if good else "refused"))
        if not good: return self.answer(401, b'{"error":"invalid_client"}')
        issued.append("tok-%d" % (len(issued) + 1))
        self.answer(200, json.dumps({"access_token": issued[-1], "token_type": "Bearer", "expires_in": 3600}).encode())
    def do_GET(self):
        held = self.headers.get("Authorization", "")
        if self.path != "/api/macgamefix/app-releases/latest": return self.answer(404, b"{}")
        if (d / "down").exists(): self.note("latest 500"); return self.answer(500, b'{"error":{}}')
        if (d / "expire").exists():
            (d / "expire").unlink(); self.note("latest 401"); return self.answer(401, b"")
        if not issued or held != "Bearer " + issued[-1]: self.note("latest 401"); return self.answer(401, b"")
        self.note("latest 200 " + self.headers.get("User-Agent", "") + (" cookie" if self.headers.get("Cookie") else ""))
        self.answer(200, row)
s = http.server.HTTPServer(("127.0.0.1", 0), H)
(d / "port").write_text(str(s.server_address[1]))
s.serve_forever()
PY
  /usr/bin/python3 "$A/stub.py" "$A/stub" "$A/site-new.json" & STUB_PID=$!
  for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$A/stub/port" ] && break; /bin/sleep 0.3; done
  STUB="http://127.0.0.1:$(cat "$A/stub/port")"
  asked() { MACGAMEFIX_UPDATES_BASE="$STUB" MACGAMEFIX_UPDATES_SECRET="$1" "$COPY" --app-update-check 2>&1 || true; }
  stublog() { tr '\n' ';' < "$A/stub/log"; : > "$A/stub/log"; }
  : > "$A/stub/log"
  check 'has "$(asked "key+with a space")" "available 9.9.9" && [ "$(stublog)" = "token given;latest 200 MacGameFix/$APPV;" ]' "the service is asked with a token for the app's client, and no cookie"
  touch "$A/stub/expire"
  check 'has "$(asked "key+with a space")" "available 9.9.9" && [ "$(stublog)" = "token given;latest 401;token given;latest 200 MacGameFix/$APPV;" ]' "a token the service refuses is asked for once more"
  check 'has "$(asked "another key")" "up to date" && [ "$(stublog)" = "token refused;" ]' "a key the service does not know is tried once, and leaves the question to GitHub"
  touch "$A/stub/down"
  check 'has "$(asked "key+with a space")" "up to date" && [ "$(stublog)" = "token given;latest 500;" ]' "and so does a service that fails"
  rm -f "$A/stub/down"
  # The address and key the build was given (Info.plist): asked when nothing else is
  # named, and left alone by a test that names its own release, as every test here
  # does, so that none of them reaches the real service.
  mkdir -p "$A/given"
  cp -R "$HERE/MacGameFix.app" "$A/given/"
  plutil -replace MacGameFixUpdatesBase -string "$STUB" "$A/given/MacGameFix.app/Contents/Info.plist"
  plutil -replace MacGameFixUpdatesSecret -string "key+with a space" "$A/given/MacGameFix.app/Contents/Info.plist"
  codesign --force --deep --sign - "$A/given/MacGameFix.app" >/dev/null 2>&1
  GIVEN="$A/given/MacGameFix.app/Contents/MacOS/MacGameFix"
  check 'has "$("$GIVEN" --app-update-check 2>&1)" "up to date" && [ -z "$(stublog)" ]' "a test that names its own release does not reach the address the build was given"
  check 'has "$(env -u MACGAMEFIX_APP_SOURCE "$GIVEN" --app-update-check 2>&1)" "available 9.9.9" && [ "$(stublog)" = "token given;latest 200 MacGameFix/$APPV;" ]' "and with none named, the build's own address and key are asked"
  check 'out="$(MACGAMEFIX_APP_SOURCE="$A/rel-new" "$GIVEN" --updates-report --downloaded 2>&1)"; has "$out" "notice | An update is available: MacGameFix 9.9.9." && has "$out" "button | none" && has "$out" "cannot | " && ! has "$out" "Relaunch"' "a copy that cannot replace itself has no button for the new MacGameFix: neither Update nor Relaunch"
  kill "$STUB_PID" 2>/dev/null; STUB_PID=0
  check 'has "$(asked "key+with a space")" "up to date"' "and one that is not there"

  # And the one that is taken.
  check 'has "$(MACGAMEFIX_APP_SITE="$A/site-new.json" "$COPY" --app-update 2>&1)" "installed 9.9.9" && [ "$(copyv)" = 9.9.9 ]' "a newer MacGameFix signed as this one is put in its place"
  check '[ "$(ls "$A/installed")" = MacGameFix.app ] && codesign --verify --deep --strict "$A/installed/MacGameFix.app" 2>/dev/null' "whole, with nothing left beside it"
  check 'has "$(appcheck new)" "up to date (9.9.9)"' "and it finds nothing newer than itself"
fi

[ "$fail" = 0 ] && echo "==> MacGameFix automation: the Wine modules and their own updates, signed catalogs taken automatically or asked first, what each game runs on, the agent's updates, waits and reports, a macOS game waiting for a recipe or refused by its installer, the menu bar's summary, a fix's report and its forms" || exit 1
