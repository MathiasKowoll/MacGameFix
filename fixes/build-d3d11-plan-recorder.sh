#!/usr/bin/env bash
# Builds the Direct3D 11 plan recorder as version.dll, for 64-bit and 32-bit games.
#
#   fixes/build-d3d11-plan-recorder.sh [output dir]      (default: fixes/build)
#
# The DLL takes version.dll's name and forwards its exports to where Wine implements them
# (kernelbase, and kernel32 for the two language names), so no renamed original is needed.
# Needs llvm-mingw (or any mingw-w64 toolchain with both targets) on PATH or in MINGW_BIN.
#
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${1:-$HERE/build}"
MINGW_BIN="${MINGW_BIN:-$HOME/.local/cxge/toolchains/llvm-mingw/bin}"
mkdir -p "$OUT"
DEF="$OUT/version-d3d11-plan.def"
{
  echo "LIBRARY version.dll"
  echo "EXPORTS"
  for f in GetFileVersionInfoA GetFileVersionInfoExA GetFileVersionInfoExW GetFileVersionInfoSizeA GetFileVersionInfoSizeExA \
           GetFileVersionInfoSizeExW GetFileVersionInfoSizeW GetFileVersionInfoW VerFindFileA VerFindFileW VerQueryValueA VerQueryValueW; do
    echo "    $f = kernelbase.$f"
  done
  echo "    VerLanguageNameA = kernel32.VerLanguageNameA"
  echo "    VerLanguageNameW = kernel32.VerLanguageNameW"
  echo "    VerInstallFileA"
  echo "    VerInstallFileW"
} > "$DEF"
for arch in x86_64 i686; do
  cc=""
  for c in "$MINGW_BIN/$arch-w64-mingw32-clang" "$MINGW_BIN/$arch-w64-mingw32-gcc" "$(command -v $arch-w64-mingw32-clang 2>/dev/null || true)" \
           "$(command -v $arch-w64-mingw32-gcc 2>/dev/null || true)"; do
    [ -n "$c" ] && [ -x "$c" ] && { cc="$c"; break; }
  done
  [ -n "$cc" ] || { echo "error: no $arch-w64-mingw32 compiler found" >&2; exit 1; }
  name="version-d3d11-plan-$([ "$arch" = x86_64 ] && echo x64 || echo x86).dll"
  "$cc" -shared -O2 -Wall -Wextra -o "$OUT/$name" "$HERE/d3d11-plan-recorder.c" "$DEF" \
    -Wl,--enable-stdcall-fixup -Wl,--kill-at -ld3d11 -ldxguid -luuid -lkernel32 -static-libgcc
  echo "built $OUT/$name"
done
