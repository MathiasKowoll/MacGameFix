#!/bin/bash
# Build and run the Phase 2B differential, integration, and fault-safety test suite for
# fixes/engine/rosetta-interp/mgf-x64-interp.c under CrossOver Rosetta.
#
#   /bin/bash engine/tests/fh6-x64-interp/run.sh
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../../.." && pwd)"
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

# 1. Verify mgf-x64-interp.c compiles cleanly as both macOS x86_64/arm64 (for mgf-engine.dylib)
#    and Windows x86_64 PE (for the differential test harness).
/usr/bin/clang -arch x86_64 -mmacosx-version-min=15.0 -std=c17 -O2 -Wall -Wextra -Werror \
  -c "$ROOT/fixes/engine/rosetta-interp/mgf-x64-interp.c" -o "$WORK/interp-macos-x86_64.o"
/usr/bin/clang -arch arm64 -mmacosx-version-min=15.0 -std=c17 -O2 -Wall -Wextra -Werror \
  -c "$ROOT/fixes/engine/rosetta-interp/mgf-x64-interp.c" -o "$WORK/interp-macos-arm64.o"
"$CC" -O2 -Wall -Wextra -Werror -o "$WORK/diff_test.exe" \
  "$HERE/diff_test.c" "$ROOT/fixes/engine/rosetta-interp/mgf-x64-interp.c"

"$WINE" wineboot -i >/dev/null 2>&1
"$SERVER" -w
"$WINE" "$WORK/diff_test.exe"
"$SERVER" -w
