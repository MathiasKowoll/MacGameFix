#!/bin/bash
# Build and run the unit and mock-COM integration test suite for
# fixes/fh6-d3d12/narrow_sparse.h under CrossOver Rosetta Wine.
#
#   /bin/bash engine/tests/fh6-narrow-sparse/run.sh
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

"$CC" -O2 -Wall -Wextra -Werror -I"$ROOT/fixes/fh6-d3d12" \
  -o "$WORK/narrow_sparse_test.exe" \
  "$HERE/narrow_sparse_test.c"

"$WINE" wineboot -i >/dev/null 2>&1
"$SERVER" -w
"$WINE" "$WORK/narrow_sparse_test.exe"
"$SERVER" -w
