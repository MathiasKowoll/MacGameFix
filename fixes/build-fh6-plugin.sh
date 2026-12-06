#!/usr/bin/env bash
# Build Forza Horizon 6's fixes as the DLL NotProton's "Game fix" row loads into the game,
# from the same source as the proxy (build-fh6-d3d12.sh).
#
#   build-fh6-plugin.sh [output DLL]
#
# MGF_FH6_INJECT=1 makes the difference (fh6-d3d12/inject.h, by NotProton's author): the DLL
# is loaded beside D3DMetal's d3d12.dll, not in front of it, so it exports nothing, hooks
# D3D12CreateDevice and D3D12GetInterface where they are, and carries the Xbox sign-in fix
# as a hook on advapi32's import of DeviceIoControl.

set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$HERE/fh6-d3d12"
OUTPUT="${1:-$HERE/fh6-plugin.dll}"
CC="${MGVF_MINGW_CC:-}"

if [ -z "$CC" ]; then
  for candidate in \
    "$HOME/.local/cxge/toolchains/llvm-mingw/bin/x86_64-w64-mingw32-clang" \
    x86_64-w64-mingw32-clang x86_64-w64-mingw32-gcc; do
    if [[ "$candidate" = */* ]]; then
      [ -x "$candidate" ] && { CC="$candidate"; break; }
    elif command -v "$candidate" >/dev/null 2>&1; then
      CC="$candidate"; break
    fi
  done
fi
[ -n "$CC" ] || {
  echo "error: no x86_64-w64-mingw32 C compiler found" >&2
  exit 1
}

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# Built under the name it ships with: the PE metadata embeds it, and the rebuild check
# compares strings (check-builds.sh).
"$CC" -shared -O2 -Wall -static-libgcc -DMGF_FH6_PROFILE=1 -DMGF_FH6_INJECT=1 \
  -Wl,--exclude-all-symbols \
  -o "$WORK/fh6-plugin.dll" \
  "$SRC/d3d12.c" "$SRC/dxil_shadingrate.c" "$SRC/inspect.c" \
  "$HERE/engine/rosetta-interp/mgf-x64-interp.c" -lntdll
mv -f "$WORK/fh6-plugin.dll" "$OUTPUT"

shasum -a 256 "$OUTPUT"
