#!/bin/bash
# Proof-of-concept benchmark for Tier 2 (issue-261): userspace x86-64 interpretation of decrypted
# guarded functions under Rosetta so Rosetta never translates self-modifying code pages.
#
#   /bin/bash engine/tests/fh6-guarded-interp-poc/run.sh [calls]
#
# Runs each mode in its own Wine process (with faultstat.dylib measuring XNU task_events_info) so
# Rosetta's translation cache, SMC page faults, and Mach exception counts are isolated per mode,
# then runs the bit-exactness verification cross-check.
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
CALLS="${1:-2000}"
RUNNER="${MGVF_CHECK_RUNNER:-$HOME/Library/Application Support/notproton/runners/crossover-27.0.0.41303-fex/CrossOver}"
CC="${MGVF_MINGW_CC:-}"
if [ -z "$CC" ]; then
  for c in "$HOME/.local/cxge/toolchains/llvm-mingw/bin/x86_64-w64-mingw32-clang" x86_64-w64-mingw32-clang x86_64-w64-mingw32-gcc; do
    if [[ "$c" = */* ]]; then [ -x "$c" ] && { CC="$c"; break; }; elif command -v "$c" >/dev/null 2>&1; then CC="$c"; break; fi
  done
fi
[ -n "$CC" ] || { echo "error: no x86_64-w64-mingw32 C compiler found" >&2; exit 1; }
[ -x "$RUNNER/lib/wine/x86_64-unix/wine" ] || { echo "error: no runner at $RUNNER" >&2; exit 1; }

WORK="$(mktemp -d)"
SERVER="$RUNNER/bin/wineserver-x86"
[ -x "$SERVER" ] || SERVER="$RUNNER/bin/wineserver"
WINE="$RUNNER/lib/wine/x86_64-unix/wine"
export WINEPREFIX="$WORK/pfx" WINEDEBUG=-all WINELOADER="$WINE" WINESERVER="$SERVER"
export WINEDLLOVERRIDES="winebus.sys,winebth.sys,wineusb.sys=d"
trap 'WINEPREFIX="$WORK/pfx" "$SERVER" -k 2>/dev/null || true; rm -rf "$WORK"' EXIT

"$CC" -O2 -Wall -Wextra -Werror -o "$WORK/poc.exe" "$HERE/poc.c"
/usr/bin/clang -arch x86_64 -O2 -Wall -Wextra -Werror -mmacosx-version-min=14.0 \
  -dynamiclib "$HERE/faultstat.c" -o "$WORK/faultstat.dylib"
/usr/bin/codesign -f -s - "$WORK/faultstat.dylib" 2>/dev/null

"$WINE" wineboot -i >/dev/null 2>&1
"$SERVER" -w

run_mode() {
  local mode="$1"
  echo "==> mode: $mode (calls=$CALLS)"
  env MGF_FAULTSTAT_TAG="$mode" MGF_FAULTSTAT_MATCH="poc.exe" DYLD_INSERT_LIBRARIES="$WORK/faultstat.dylib" \
    "$WINE" "$WORK/poc.exe" "$mode" "$CALLS" 2>&1 | /usr/bin/grep -E '^(5-fn|verify:|VERIFY|FAIL|KERNEL\[)' || true
  "$SERVER" -w
}

run_mode rosetta
run_mode nested
run_mode noisy
run_mode noisy4k
run_mode rosetta-loop
run_mode loop

echo "==> cross-check (all modes in one process, bit-exactness)"
"$WINE" "$WORK/poc.exe" verify 200 2>&1 | /usr/bin/grep -E '^(verify:|VERIFY|FAIL)'
"$SERVER" -w
