#!/usr/bin/env bash
#
# Build setcursorpos.dll, a SetCursorPos that is not made when the cursor is already there
# (setcursorpos.c says why). Loaded by NotProton's "Game fix" row, which points a game's import
# of SetCursorPos at it: not a proxy, it forwards nothing and rides on no DLL of a game.
#
#   build-setcursorpos.sh [output dir]      default: beside this script
#
# Needs llvm-mingw (or any x86_64-w64-mingw32 toolchain) in MINGW_BIN or on PATH, found as
# check-builds.sh finds it. Users never run this; the built DLL ships in the release. The command is the
# one check-builds.sh rebuilds it with.
#
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${1:-$HERE}"
MINGW_BIN="${MINGW_BIN:-$HOME/.local/cxge/toolchains/llvm-mingw/bin}"
CC=""
for c in "$MINGW_BIN/x86_64-w64-mingw32-clang" "$MINGW_BIN/x86_64-w64-mingw32-gcc" \
         "$(command -v x86_64-w64-mingw32-clang 2>/dev/null || true)" \
         "$(command -v x86_64-w64-mingw32-gcc 2>/dev/null || true)"; do
  [ -n "$c" ] && [ -x "$c" ] && { CC="$c"; break; }
done
[ -n "$CC" ] || { echo "error: no x86_64-w64-mingw32 compiler (set MINGW_BIN)" >&2; exit 1; }
mkdir -p "$OUT"
"$CC" -shared -O2 -Wall -Wextra -I"$HERE" -o "$OUT/setcursorpos.dll" "$HERE/setcursorpos.c" \
  -Wl,--enable-stdcall-fixup -lmfplat -lmfuuid -lole32 -luuid -lshlwapi -lkernel32 -static-libgcc
echo "built $OUT/setcursorpos.dll ($(shasum -a 256 "$OUT/setcursorpos.dll" | cut -c1-12))"
