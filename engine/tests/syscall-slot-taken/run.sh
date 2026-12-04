#!/bin/bash
# The controls' Windows side in a process where NotProton's plugin-host took NtMapViewOfSection
# first, which it does for a row that loads a Windows DLL (plugin-pt3 0e10e0c, 2026-12-04).
# mapmods.exe loads setupapi.dll, hid.dll and mmdevapi.dll; the controls' log must say all three
# were changed, with and without the DLL row, on Rosetta's side and on FEX's.
#
#   run.sh [<mgf-controls.dylib>]     default: fixes/mgf-controls.dylib
#
# Measured 2026-12-04 with the library before this test existed: with the row, "no one syscall
# table entry for NtMapViewOfSection, the Windows modules are left as they are" on both sides.
#
# Needs NotProton's 41303 runner, its plugin-host.dylib and (FEX) bridge/npload.so, and
# llvm-mingw. Its own prefixes, no bus drivers: no pad is opened. Refuses while a Wine session
# runs, as a game's would be.
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-or-later
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LIB="${1:-$HERE/../../../fixes/mgf-controls.dylib}"
NP="$HOME/Library/Application Support/notproton"
R="${MGVF_CHECK_RUNNER:-$NP/runners/crossover-27.0.0.41303-fex/CrossOver}"
HOST="$NP/plugin-host.dylib"
CC="${LLVM_MINGW:-$HOME/.local/cxge/toolchains/llvm-mingw}/bin/x86_64-w64-mingw32-clang"
LOG="/tmp/macgamefix-$(id -u)/pad.log"
for f in "$LIB" "$HOST" "$CC" "$R/lib/wine/x86_64-unix/wine"; do
  [ -e "$f" ] || { echo "skipped: no $f"; exit 0; }
done
if pgrep -q wineserver; then echo "refused: a Wine session is running" >&2; exit 3; fi
WORK="$(mktemp -d)"
SERVERS=""
cleanup() {
  local s
  while IFS= read -r s; do [ -z "$s" ] || WINEPREFIX="${s#*|}" "${s%%|*}" -k 2>/dev/null || true; done <<<"$SERVERS"
  rm -rf "$WORK"
}
trap cleanup EXIT
"$CC" -O1 -o "$WORK/mapmods.exe" "$HERE/mapmods.c" || exit 1
"$CC" -shared -O1 -o "$WORK/noop.dll" "$HERE/noop.c" || exit 1
export CX_ROOT="$R" WINEDEBUG=-all WINEDLLOVERRIDES="winebus.sys,winebth.sys,wineusb.sys=d;mscoree,mshtml="
fail=0
tag=999100
one() {  # <side> <how the libraries go in> <with the row: 1|0>
  local before lines want
  tag=$((tag + 1))
  before=$(wc -l < "$LOG" 2>/dev/null || echo 0)
  ( export SteamGameId="$tag" SteamAppId="$tag" "$2=$HOST:$LIB"
    [ "$3" = 0 ] || export NOTPROTON_PLUGIN_DLLS="$(printf 'TEST\tmapmods.exe\t%s' "$WORK/noop.dll")"
    "$WINELOADER" "$WORK/mapmods.exe" >/dev/null 2>&1 & pid=$!; n=0
    while kill -0 $pid 2>/dev/null && [ $n -lt 180 ]; do /bin/sleep 1; n=$((n + 1)); done
    if kill -0 $pid 2>/dev/null; then kill $pid; fi )
  lines="$(tail -n +"$((before + 1))" "$LOG" 2>/dev/null | /usr/bin/grep "game=$tag ")"
  want=3
  for m in setupapi.dll hid.dll mmdevapi.dll; do
    printf '%s\n' "$lines" | /usr/bin/grep -q "controls: $m " || want=$((want - 1))
  done
  if [ "$want" = 3 ]; then echo "  ok    $1, $([ "$3" = 1 ] && echo "with a DLL row" || echo "no DLL row"): the three modules are changed"
  else
    echo "  FAIL  $1, $([ "$3" = 1 ] && echo "with a DLL row" || echo "no DLL row"): $want of 3 modules changed"
    printf '%s\n' "$lines" | /usr/bin/grep "controls:" | sed 's/^/          /' | head -5
    fail=1
  fi
}
export WINEPREFIX="$WORK/pfx" WINELOADER="$R/lib/wine/x86_64-unix/wine"
export WINESERVER="$R/bin/wineserver"; [ -x "$WINESERVER" ] || WINESERVER="$R/bin/wineserver-x86"
SERVERS="$WINESERVER|$WINEPREFIX"
"$WINELOADER" wineboot -i >/dev/null 2>&1
one Rosetta DYLD_INSERT_LIBRARIES 0
one Rosetta DYLD_INSERT_LIBRARIES 1
"$WINESERVER" -k 2>/dev/null
FEX="$R/lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine"
if [ ! -x "$FEX" ] || [ ! -x "$R/bin/wineserver-arm64" ] || [ ! -f "$NP/bridge/npload.so" ]; then
  echo "note: no arm64 Wine or no npload.so, the FEX side is skipped"
else
  # FEX's wine drops DYLD_INSERT_LIBRARIES: NotProton's ntdll.dll loads NOTPROTON_PLUGIN_LIBS
  # through npload.so, from the prefix's Steam folder (as build-engine.sh sets its checks up).
  export WINEPREFIX="$WORK/pfx-fex" WINELOADER="$FEX" WINESERVER="$R/bin/wineserver-arm64" FEX_X87REDUCEDPRECISION=1
  SERVERS="$SERVERS
$WINESERVER|$WINEPREFIX"
  "$WINELOADER" wineboot -i >/dev/null 2>&1
  "$WINESERVER" -w
  mkdir -p "$WINEPREFIX/drive_c/Program Files (x86)/Steam"
  cp "$NP/bridge/npload.so" "$WINEPREFIX/drive_c/Program Files (x86)/Steam/npload.so"
  one FEX NOTPROTON_PLUGIN_LIBS 0
  one FEX NOTPROTON_PLUGIN_LIBS 1
fi
exit $fail
