#!/usr/bin/env bash
#
# Build rawinput-fix.dll, which keeps Wine's rescan of the raw input devices off the thread of
# a game that asks GetRawInputDeviceList several times a second (rawinput-fix.c says why).
# Loaded by NotProton's "Game fix" row, which points a game's import of GetRawInputDeviceList
# at it: not a proxy, it forwards nothing and rides on no DLL of a game.
#
#   build-rawinput-fix.sh [output dir]      default: beside this script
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
"$CC" -shared -O2 -Wall -Wextra -I"$HERE" -o "$OUT/rawinput-fix.dll" "$HERE/rawinput-fix.c" \
  -Wl,--enable-stdcall-fixup -lmfplat -lmfuuid -lole32 -luuid -lshlwapi -lkernel32 -static-libgcc
echo "built $OUT/rawinput-fix.dll ($(shasum -a 256 "$OUT/rawinput-fix.dll" | cut -c1-12))"
