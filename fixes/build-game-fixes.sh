#!/usr/bin/env bash
#
# Build mgf-game-fixes.dll, the one DLL NotProton's "Game fix" row loads, which loads the fix of
# the game it is in (mgf-game-fixes.c says how). Not a proxy: it forwards nothing and rides on
# no DLL of a game.
#
#   build-game-fixes.sh [output dir]      default: beside this script
#
# Needs llvm-mingw (or any x86_64-w64-mingw32 toolchain) on PATH or in MINGW_BIN, like
# build-proxy.sh. Users never run this; the built DLL ships in the release. The command is the
# one check-builds.sh rebuilds it with.
#
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${1:-$HERE}"
CC="${MINGW_BIN:+$MINGW_BIN/}x86_64-w64-mingw32-clang"
command -v "$CC" >/dev/null 2>&1 || CC="${MINGW_BIN:+$MINGW_BIN/}x86_64-w64-mingw32-gcc"
command -v "$CC" >/dev/null 2>&1 || { echo "error: no x86_64-w64-mingw32 compiler (set MINGW_BIN)" >&2; exit 1; }
mkdir -p "$OUT"
"$CC" -shared -O2 -Wall -Wextra -I"$HERE" -o "$OUT/mgf-game-fixes.dll" "$HERE/mgf-game-fixes.c" \
  -Wl,--enable-stdcall-fixup -lmfplat -lmfuuid -lole32 -luuid -lshlwapi -lkernel32 -static-libgcc
echo "built $OUT/mgf-game-fixes.dll ($(shasum -a 256 "$OUT/mgf-game-fixes.dll" | cut -c1-12))"
