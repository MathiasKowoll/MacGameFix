#!/bin/bash
# app/bundle-engine.py's rules, offline, on a fake engine/modules and engine/support.json: what is
# maintained (the latest CrossOver Preview alone, the user, 2026-12-08), what a kept build is, and
# what of the maintained build ships (the controls, and the files a NotProton fix takes, "fixFiles").
# Then the same rules on the real engine/modules.
#
#   /bin/bash engine/tests/bundle-engine/run.sh
#
# SPDX-License-Identifier: GPL-3.0-or-later
set -u
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fails=0
check() { if eval "$1"; then printf '  ok    %s\n' "$2"; else printf '  FAIL  %s\n' "$2"; fails=$((fails + 1)); fi; }

# build <name> <crossover> <file>...: a build's modules and its built-for.json, with their hashes.
build() {
  local b="$1" cx="$2" f; shift 2
  mkdir -p "$T/engine/modules/$b"
  for f in "$@"; do mkdir -p "$T/engine/modules/$b/$(dirname "$f")"; printf '%s %s\n' "$b" "$f" >"$T/engine/modules/$b/$f"; done
  /usr/bin/python3 - "$T/engine/modules/$b" "$b" "$cx" "$@" <<'PY'
import hashlib, json, os, sys
d, b, cx, files = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
json.dump({"build": b, "crossover": cx, "wine": "Wine version 11.21",
           "files": {f: hashlib.sha256(open(os.path.join(d, f), "rb").read()).hexdigest() for f in files}},
          open(os.path.join(d, "built-for.json"), "w"))
PY
}
support() { printf '%s\n' "$1" >"$T/engine/support.json"; }
bundle() { rm -rf "$T/res"; mkdir -p "$T/res"; /usr/bin/python3 "$ROOT/app/bundle-engine.py" "$T/engine/modules" "$T/res" >"$T/out" 2>&1; }
fresh() { rm -rf "$T/engine"; mkdir -p "$T/engine/modules"; }
field() { /usr/bin/python3 -c 'import json,sys; b=[x for x in json.load(open(sys.argv[1]))["builds"] if x["build"]==sys.argv[2]][0]; v=b[sys.argv[3]]; print(" ".join(sorted(v)) if isinstance(v, dict) else v)' "$T/res/engine-modules.json" "$1" "$2"; }

PREV=27.0.0.41303; OLD=27.0.0.41073; STABLE=26.3.0.39832
CONTROLS="x86_64-unix/winecoreaudio.so x86_64-windows/winebus.sys"

# A stable CrossOver's modules not named under "kept": refused, so 26.3 cannot come back by being built.
fresh; build "$PREV" "CrossOver Preview 20261111" $CONTROLS; build "$STABLE" "CrossOver 26.3" $CONTROLS; support '{"kept": {}}'
check '! bundle && grep -q "MacGameFix maintains CrossOver Preview alone" "$T/out"' "a stable CrossOver that is not kept is refused"

# Two Previews maintained at once: refused, the older one has to be named under "kept".
fresh; build "$PREV" "CrossOver Preview 20261111" $CONTROLS; build "$OLD" "CrossOver Preview 20261015" $CONTROLS; support '{"kept": {}}'
check '! bundle && grep -q "more than one Preview is maintained" "$T/out"' "two maintained Previews are refused"

# fixFiles naming a file the build's built-for.json does not have: refused.
fresh; build "$PREV" "CrossOver Preview 20261111" $CONTROLS; support "{\"kept\": {}, \"fixFiles\": {\"$PREV\": [\"x86_64-unix/ntdll.so\"]}}"
check '! bundle && grep -q "which its built-for.json does not name" "$T/out"' "fixFiles naming an absent file is refused"

# fixFiles on a kept build: refused, a kept build ships all it has.
fresh; build "$PREV" "CrossOver Preview 20261111" $CONTROLS; build "$OLD" "CrossOver Preview 20261015" $CONTROLS x86_64-unix/ntdll.so
support "{\"kept\": {\"$OLD\": \"2026-11-18\"}, \"fixFiles\": {\"$OLD\": [\"x86_64-unix/ntdll.so\"]}}"
check '! bundle && grep -q "a kept build ships all it has" "$T/out"' "fixFiles on a kept build is refused"

# The maintained Preview: its controls and the Rosetta files a fix takes ship, the other Rosetta files
# do not, and engine-modules.json lists what shipped. A kept build ships all it has, for its NotProton
# runner alone: "appSupport" none.
fresh
build "$PREV" "CrossOver Preview 20261111" $CONTROLS x86_64-unix/ntdll.so x86_64-windows/kernel32.dll aarch64-unix/win32u.so
build "$OLD" "CrossOver Preview 20261015" $CONTROLS x86_64-unix/ntdll.so x86_64-windows/ntdll.dll
support "{\"kept\": {\"$OLD\": \"2026-11-18\"}, \"fixFiles\": {\"$PREV\": [\"x86_64-unix/ntdll.so\"]}}"
check 'bundle' "a maintained Preview with fixFiles and a kept Preview bundle"
check '[ -f "$T/res/engine-$PREV-x86_64-unix-winecoreaudio.so" ] && [ -f "$T/res/engine-$PREV-x86_64-unix-ntdll.so" ] && ! [ -e "$T/res/engine-$PREV-x86_64-windows-kernel32.dll" ] && ! [ -e "$T/res/engine-$PREV-aarch64-unix-win32u.so" ]' "the maintained Preview ships its controls and its fix's file, not the rest of Rosetta's"
check '[ "$(field "$PREV" files)" = "x86_64-unix/ntdll.so x86_64-unix/winecoreaudio.so x86_64-windows/winebus.sys" ] && [ "$(field "$PREV" support)" = maintained ] && [ "$(field "$PREV" appSupport)" = maintained ]' "and engine-modules.json lists exactly what shipped, maintained for its app"
check '[ -f "$T/res/engine-$OLD-x86_64-windows-ntdll.dll" ] && [ "$(field "$OLD" support)" = kept ] && [ "$(field "$OLD" appSupport)" = none ]' "a kept build ships all it has, and no CrossOver app of it gets them"

# A module that is not what its built-for.json recorded: refused.
printf 'changed\n' >"$T/engine/modules/$PREV/x86_64-windows/winebus.sys"
check '! bundle && grep -q "is not what its built-for.json recorded" "$T/out"' "a changed module is refused"

# The real engine/modules: it bundles, its one maintained build is a Preview, and of that build only the
# controls and the fixFiles ship.
REAL="$T/real"; mkdir -p "$REAL"
check '/usr/bin/python3 "$ROOT/app/bundle-engine.py" "$ROOT/engine/modules" "$REAL" >/dev/null' "the real engine/modules bundles"
check '/usr/bin/python3 - "$REAL/engine-modules.json" "$ROOT/engine/support.json" <<'"'"'PY'"'"'
import json, sys
builds = json.load(open(sys.argv[1]))["builds"]
fix = json.load(open(sys.argv[2])).get("fixFiles", {})
rosetta = {"ntdll.so", "ntdll.dll", "kernelbase.dll", "kernel32.dll", "user32.dll", "win32u.so", "dwrite.dll", "directmanipulation.dll"}
kept = [b for b in builds if b["support"] == "maintained"]
assert len(kept) == 1 and "Preview" in kept[0]["crossover"], kept
b = kept[0]
assert all(f.split("/")[-1] not in rosetta or f in fix.get(b["build"], []) for f in b["files"]), b["files"]
assert all(x["appSupport"] == "none" for x in builds if x["support"] == "kept")
assert not any(x["build"].startswith("26.") for x in builds)
PY' "and only the latest Preview is maintained, shipping its controls and its fixes' files alone; no 26.3"
echo "==> $fails failed"
exit $((fails > 0))
