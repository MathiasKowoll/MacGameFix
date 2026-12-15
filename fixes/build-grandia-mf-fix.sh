#!/usr/bin/env bash
#
# Build mf-grandia.dll (32-bit mf.dll proxy for GRANDIA HD Remaster).
#
#   build-grandia-mf-fix.sh [output dir]      default: beside this script
#
# Needs an i686-w64-mingw32 toolchain on PATH or in MINGW_BIN.
#
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${1:-$HERE}"
CC=""
for c in "${MINGW_BIN:+$MINGW_BIN/}i686-w64-mingw32-clang" \
         "${MINGW_BIN:+$MINGW_BIN/}i686-w64-mingw32-gcc" \
         "$(command -v i686-w64-mingw32-clang 2>/dev/null || true)" \
         "$(command -v i686-w64-mingw32-gcc 2>/dev/null || true)"; do
  [ -n "$c" ] && [ -x "$c" ] && { CC="$c"; break; }
done
[ -n "$CC" ] || { echo "error: no i686-w64-mingw32 compiler (set MINGW_BIN)" >&2; exit 1; }
mkdir -p "$OUT"
"$CC" -shared -O2 -Wall -Wextra -s \
  -o "$OUT/mf-grandia.dll" "$HERE/grandia-mf-fix.c" "$HERE/grandia-mf-fix.def" \
  -lole32 -luuid -static-libgcc
echo "built $OUT/mf-grandia.dll ($(shasum -a 256 "$OUT/mf-grandia.dll" | cut -c1-12))"
