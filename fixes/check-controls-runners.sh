#!/bin/bash
# Runs the DualSense controls' checks (build-controls.sh, MGVF_CONTROLS_CHECKS) on every NotProton
# runner of this Mac, one CrossOver build each, and writes what passed into controls-checked.json,
# which the app reads to know which NotProton tools the DualSense controllers row is for
# (NotProtonPlugins.swift, ControlsChecks).
#
#   check-controls-runners.sh            build the library once, check it on every runner, write the table
#   check-controls-runners.sh --verify   say what the table lacks: a runner of this Mac it does not
#                                        name, or controls sources changed since it was written
#                                        (exit 1 then); runs nothing
#
# A runner is NotProton's runners/crossover-<build>, its variants (+<id>@<hash>) left out: they are
# the same build with a file of someone's laid over it. Each is checked with CodeWeavers' own files
# for the controls: MacGameFix's backup of them (engine-backup/<runner>) where the Improvements tab
# ever replaced them, else the runner's own, which a runner MacGameFix never touched still holds.
# A runner whose files carry MacGameFix's own modules and has no backup is skipped: there is no
# CodeWeavers file to check against. Rosetta's side (x86_64) for every runner; FEX's (arm64) where
# the runner has one.
#
# Each side reads "passed", "failed" (with the checks that failed) or "none" (no such side, or its
# checks could not run). The builds in LEFT_OUT below are not checked, and the table says so. The table also keeps a hash of the controls' sources, so --verify knows
# when the library changed after its checks.
#
# The checks start Wine in a prefix of their own, with the bus drivers off (no pad is opened), but
# not while a game runs: a game's wineserver stops this before anything starts.
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-or-later
set -uo pipefail
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
HERE="$(cd "$(dirname "$0")" && pwd)"
TABLE="${MGVF_CONTROLS_TABLE:-$HERE/controls-checked.json}"
RUNNERS="${MGVF_RUNNERS:-$HOME/Library/Application Support/notproton/runners}"
BACKUP="${MGVF_ENGINE_BACKUP:-$HOME/Library/Application Support/MacGameFix/engine-backup}"
# CrossOver builds the controls are not made for, by the start of their number: not checked, and
# named in the table as left out, so the app says so instead of "not checked yet". 26.3 is left
# out (2026-12-06): CrossOver 27 comes in a few months, and on 26.3 four of the checks fail.
LEFT_OUT="26."
left_out() { local p; for p in $LEFT_OUT; do case "$1" in "$p"*) return 0 ;; esac; done; return 1; }

# The controls' sources: what the library and its checks are built from.
sources_hash() {
  (cd "$HERE" && /usr/bin/find controls build-controls.sh -type f \( -name '*.c' -o -name '*.h' -o -name '*.S' -o -name '*.sh' \) \
    | LC_ALL=C sort | while IFS= read -r f; do printf '%s\n' "$f"; cat "$f"; done) | /usr/bin/shasum -a 256 | cut -d' ' -f1
}
# The base runners: crossover-<build>/CrossOver with a Wine in it.
runners() {
  local d
  for d in "$RUNNERS"/crossover-*; do
    case "${d##*/}" in *+*) continue ;; esac
    [ -x "$d/CrossOver/lib/wine/x86_64-unix/wine" ] && printf '%s\n' "${d##*/}"
  done
}

if [ "${1:-}" = --verify ]; then
  status=0
  if [ ! -f "$TABLE" ]; then echo "controls: no $TABLE: run fixes/check-controls-runners.sh"; exit 1; fi
  want="$(/usr/bin/python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1])).get("sources",""))' "$TABLE")"
  if [ "$want" != "$(sources_hash)" ]; then
    echo "controls: the controls' sources changed since their checks: run fixes/check-controls-runners.sh"; status=1
  fi
  for r in $(runners); do
    build="${r#crossover-}"
    left_out "$build" && continue
    if ! /usr/bin/python3 -I -c 'import json,sys; sys.exit(0 if sys.argv[2] in json.load(open(sys.argv[1]))["builds"] else 1)' "$TABLE" "$build"; then
      echo "controls: CrossOver $build (NotProton's runner on this Mac) is not checked yet: run fixes/check-controls-runners.sh"; status=1
    fi
  done
  [ "$status" = 0 ] && echo "controls: checked on every NotProton runner of this Mac, sources unchanged"
  exit "$status"
fi
[ $# -eq 0 ] || { sed -n '7,11p' "$0" >&2; exit 2; }

if /usr/bin/pgrep -qf 'wineserver'; then
  echo "error: a Wine program is running (a game?); the checks start Wine of their own. Quit it first." >&2
  exit 1
fi
command -v x86_64-w64-mingw32-gcc >/dev/null || { echo "error: no x86_64-w64-mingw32-gcc (brew install mingw-w64): the checks are Windows programs" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
echo "==> building the library once"; mkdir -p "$WORK/lib"
bash "$HERE/build-controls.sh" "$WORK/lib" > "$WORK/build.log" 2>&1 || { tail -20 "$WORK/build.log" >&2; exit 1; }
[ -f "$WORK/lib/mgf-winedevice-fex.exe" ] || cp "$HERE/mgf-winedevice-fex.exe" "$WORK/lib/" 2>/dev/null || true

results="$WORK/results.tsv"; : > "$results"
for r in $(runners); do
  build="${r#crossover-}"
  if left_out "$build"; then echo "==> CrossOver $build: left out, the controls are not made for it"; continue; fi
  runner="$RUNNERS/$r/CrossOver"
  stock="$BACKUP/$r"
  if [ ! -f "$stock/x86_64-windows/setupapi.dll" ]; then
    if LC_ALL=C /usr/bin/grep -qa '/tmp/macgamefix-' "$runner/lib/wine/x86_64-unix/winebus.so" 2>/dev/null; then
      echo "==> CrossOver $build: skipped, its runner holds MacGameFix's own modules and there is no backup of CodeWeavers' files"
      continue
    fi
    stock="$runner/lib/wine"
    # build-controls.sh takes the files from <stock>/<side>/<file>, as lib/wine lays them out.
  fi
  echo "==> CrossOver $build ($r)"
  log="$WORK/$r.log"
  MGVF_CONTROLS_CHECK_ONLY=1 MGVF_CHECK_RUNNER="$runner" MGVF_CHECK_STOCK="$stock" \
    bash "$HERE/build-controls.sh" "$WORK/lib" > "$log" 2>&1
  [ -z "${MGVF_CHECK_LOGS:-}" ] || { mkdir -p "$MGVF_CHECK_LOGS"; cp "$log" "$MGVF_CHECK_LOGS/"; }
  /usr/bin/grep -E '^  (ok|FAIL|note)' "$log" | sed 's/^/  /'
  # Rosetta's side: its checks ran when its first ones are in the log (setupapi's, the first one).
  rosetta=none; fex=none
  if /usr/bin/grep -qE '^  (ok|FAIL) +setupapi[ :]' "$log"; then
    if /usr/bin/grep -E '^  FAIL ' "$log" | /usr/bin/grep -vq '(FEX)'; then rosetta=failed; else rosetta=passed; fi
  fi
  if /usr/bin/grep -qE '^  (ok|FAIL) +[a-z_]+ \(FEX\)' "$log"; then
    if /usr/bin/grep -E '^  FAIL ' "$log" | /usr/bin/grep -q '(FEX)'; then fex=failed; else fex=passed; fi
  fi
  rfail="$(/usr/bin/grep -E '^  FAIL ' "$log" | /usr/bin/grep -v '(FEX)' | awk '{print $2}' | sed 's/,$//' | sort -u | tr '\n' ' ')"
  ffail="$(/usr/bin/grep -E '^  FAIL ' "$log" | /usr/bin/grep '(FEX)' | awk '{print $2}' | sort -u | tr '\n' ' ')"
  printf '%s\t%s\t%s\t%s\t%s\n' "$build" "$rosetta" "$fex" "$rfail" "$ffail" >> "$results"
  echo "    Rosetta: $rosetta${rfail:+ ($rfail)}, FEX: $fex${ffail:+ ($ffail)}"
done

/usr/bin/python3 -I - "$TABLE" "$results" "$(sources_hash)" "$(date +%F)" "$LEFT_OUT" <<'PY'
import json, os, sys
table, results, sources, day = sys.argv[1:5]
old = json.load(open(table)) if os.path.exists(table) else {}
left_out = sys.argv[5].split()
builds = {b: e for b, e in old.get("builds", {}).items() if not any(b.startswith(p) for p in left_out)}
for line in open(results):
    build, rosetta, fex, rfail, ffail = (line.rstrip("\n").split("\t") + [""] * 5)[:5]
    entry = {"rosetta": rosetta, "fex": fex, "checked": day}
    if rfail.split(): entry["rosettaFailed"] = rfail.split()
    if ffail.split(): entry["fexFailed"] = ffail.split()
    builds[build] = entry
out = {"note": "Written by fixes/check-controls-runners.sh: the DualSense controls' checks on each CrossOver build's NotProton runner. The app's DualSense controllers row is for the tools whose build and side passed.",
       "sources": sources, "leftOut": left_out, "builds": dict(sorted(builds.items()))}
open(table, "w").write(json.dumps(out, indent=2) + "\n")
PY
echo "wrote $TABLE"
