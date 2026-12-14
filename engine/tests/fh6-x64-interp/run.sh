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
RUNNER="${MGVF_CHECK_RUNNER:-$HOME/Library/Application Support/notproton/runners/crossover-27.0.0.41428-fex/CrossOver}"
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

# 2. End-to-end Phase 2C test through the real exception_chain.h hook patched into stock 41428 ntdll.dll.
# CodeWeavers' own files: MacGameFix's backup of them where the Improvements tab replaced the app's, else the app's.
STOCK="${MGVF_CHECK_STOCK:-$HOME/Library/Application Support/MacGameFix/engine-backup/CrossOver Preview.app-27.0.0.41428}"
[ -n "${MGVF_CHECK_STOCK:-}" ] || [ -f "$STOCK/x86_64-windows/ntdll.dll" ] || STOCK="/Applications/CrossOver Preview.app/Contents/SharedSupport/CrossOver/lib/wine"
if [ -f "$STOCK/x86_64-windows/ntdll.dll" ] && [ -f "$STOCK/x86_64-unix/ntdll.so" ]; then
  echo "==> Phase 2C end-to-end ntdll.dll hook check (off vs MGF env vs the default)"
  cp -cR "$RUNNER" "$WORK/runner"
  cp "$STOCK/x86_64-unix/ntdll.so" "$WORK/runner/lib/wine/x86_64-unix/ntdll.so"
  cp "$STOCK/x86_64-windows/ntdll.dll" "$WORK/runner/lib/wine/x86_64-windows/ntdll.dll"
  WINE2="$WORK/runner/lib/wine/x86_64-unix/wine"
  SERVER2="$WORK/runner/bin/wineserver-x86"
  [ -x "$SERVER2" ] || SERVER2="$WORK/runner/bin/wineserver"
  mkdir -p "$WORK/e2e"
  "$CC" -shared -O2 -Wall -I"$ROOT/fixes/fh6-d3d12" -o "$WORK/e2e/chaintest.dll" \
    "$ROOT/engine/tests/fh6-exception-chain/chaintest.c" \
    "$ROOT/fixes/engine/rosetta-interp/mgf-x64-interp.c" \
    "$ROOT/engine/tests/fh6-exception-chain/chaintest.def" -lntdll
  "$CC" -O2 -Wall -Wextra -Werror -o "$WORK/e2e/exception_chain_probe.exe" "$HERE/e2e_hook_test.c"

  WINEPREFIX="$WORK/pfx2" WINELOADER="$WINE2" WINESERVER="$SERVER2" "$WINE2" wineboot -i >/dev/null 2>&1
  WINEPREFIX="$WORK/pfx2" "$SERVER2" -w

  S_OFF="$(cd "$WORK/e2e" && env WINEPREFIX="$WORK/pfx2" WINELOADER="$WINE2" WINESERVER="$SERVER2" \
    WINE_SOFTWARE_EXCEPTION_CHAIN=probe MGF_FH6_GUARDED_INTERP=0 MGF_FH6_GUARDED_INTERP_ALL=1 MGF_FH6_GUARDED_INTERP_NOMON=1 \
    "$WINE2" exception_chain_probe.exe 0)"
  WINEPREFIX="$WORK/pfx2" "$SERVER2" -w
  echo "$S_OFF"

  S_ENV="$(cd "$WORK/e2e" && env WINEPREFIX="$WORK/pfx2" WINELOADER="$WINE2" WINESERVER="$SERVER2" \
    WINE_SOFTWARE_EXCEPTION_CHAIN=probe MGF_FH6_GUARDED_INTERP=1 MGF_FH6_GUARDED_INTERP_ALL=1 MGF_FH6_GUARDED_INTERP_NOMON=1 \
    "$WINE2" exception_chain_probe.exe 1)"
  WINEPREFIX="$WORK/pfx2" "$SERVER2" -w
  echo "$S_ENV"

  S_NP="$(cd "$WORK/e2e" && env WINEPREFIX="$WORK/pfx2" WINELOADER="$WINE2" WINESERVER="$SERVER2" \
    WINE_SOFTWARE_EXCEPTION_CHAIN=probe MGF_FH6_GUARDED_INTERP_ALL=1 MGF_FH6_GUARDED_INTERP_NOMON=1 \
    "$WINE2" exception_chain_probe.exe 1)"
  WINEPREFIX="$WORK/pfx2" "$SERVER2" -w
  WINEPREFIX="$WORK/pfx2" "$SERVER2" -k 2>/dev/null || true
  echo "$S_NP"

  SUM_OFF="$(printf '%s\n' "$S_OFF" | /usr/bin/sed -n 's/.*sum=\([0-9a-f]*\).*/\1/p')"
  SUM_ENV="$(printf '%s\n' "$S_ENV" | /usr/bin/sed -n 's/.*sum=\([0-9a-f]*\).*/\1/p')"
  SUM_NP="$(printf '%s\n' "$S_NP" | /usr/bin/sed -n 's/.*sum=\([0-9a-f]*\).*/\1/p')"
  [ -n "$SUM_OFF" ] && [ "$SUM_OFF" = "$SUM_ENV" ] && [ "$SUM_OFF" = "$SUM_NP" ] || {
    echo "FAIL: E2E checksum mismatch ($SUM_OFF vs $SUM_ENV vs $SUM_NP)" >&2; exit 1;
  }
  echo "PASS [Suite 4]: real ntdll.dll hook E2E bit-identical ($SUM_OFF) across off, MGF env and the default (on)"
else
  # Until 2026-12-08 the suite was skipped here without a word and the run passed.
  echo "error: no CodeWeavers ntdll.dll and ntdll.so in $STOCK (MGVF_CHECK_STOCK): the end-to-end hook check cannot run" >&2
  exit 1
fi
