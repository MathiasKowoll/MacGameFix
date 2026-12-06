#!/usr/bin/env bash
# Builds mgf-fh5.dll for NotProton's Windows DLL plugins

set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$HERE/fh5-d3d12"
OUTPUT="${1:-$HERE/mgf-fh5.dll}"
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

"$CC" -shared -O2 -Wall -static-libgcc -DMGF_FH5_INJECT=1 \
  -Wl,--exclude-all-symbols \
  -o "$WORK/mgf-fh5.dll" \
  "$SRC/d3d12.c" "$SRC/dxil_shadingrate.c" "$SRC/inspect.c" -lntdll
mv -f "$WORK/mgf-fh5.dll" "$OUTPUT"

shasum -a 256 "$OUTPUT"
