#!/bin/bash
# The video bridge with movies of more than one size (sizes.c), on DXMT, in a prefix of its own.
# Builds the program and the bridge, or takes a built bridge. The runner is only read. About 30 s.
#
#   /bin/bash engine/tests/video-bridge-sizes/run.sh <runner>/CrossOver [bridge.dll]
#
# Needs llvm-mingw (MINGW_BIN) and a runner with lib/dxmt. Do not run it beside a game.
# SPDX-License-Identifier: GPL-3.0-or-later
set -eu
here="$(cd "$(dirname "$0")" && pwd)"; fixes="$here/../../../fixes"
cx="${1:?the runner, .../CrossOver}"; bridge="${2:-}"
ps -axo comm | /usr/bin/grep -q -i -E 'wineserver|wine64|wine-preloader' && { echo "a Wine process is running, not started"; exit 2; }
[ -d "$cx/lib/dxmt" ] || { echo "no DXMT in $cx"; exit 2; }
CC="${MINGW_BIN:-$HOME/.local/cxge/toolchains/llvm-mingw/bin}/x86_64-w64-mingw32-clang"
work="$(mktemp -d)"; server="$cx/bin/wineserver-x86"; [ -x "$server" ] || server="$cx/bin/wineserver"
export WINEPREFIX="$work/p" WINESERVER="$server" WINEDEBUG="${WINEDEBUG:-fixme-all,err-all}"
export WINEDLLOVERRIDES="mscoree,mshtml,winedbg=" WINEMSYNC=1 DYLD_FALLBACK_LIBRARY_PATH="$cx/lib/x86_64:$cx/lib64:/usr/lib"
trap '"$server" -k 2>/dev/null || true; rm -rf "$work"' EXIT
"$CC" -O2 -Wall -o "$work/sizes.exe" "$here/sizes.c" -ld3d9 -ld3d11 -luser32
if [ -n "$bridge" ]; then cp "$bridge" "$work/bridge.dll"; else
  "$CC" -shared -O2 -I"$fixes" -o "$work/bridge.dll" "$fixes/p5s-video-bridge.c" -Wl,--enable-stdcall-fixup \
    -lmfuuid -lole32 -luuid -lshlwapi -lkernel32 -static-libgcc
fi
wine="$cx/lib/wine/x86_64-unix/wine"
( sleep 90; "$server" -k ) >/dev/null 2>&1 & wd=$!
"$wine" wineboot -i >/dev/null 2>&1 || true
# cxcompatdb.so picks the DXMT folder by these two.
export CX_ROOT="$cx" CX_GRAPHICS_BACKEND=dxmt WINEDLLPATH="$cx/lib/wine/x86_64-windows:$cx/lib/wine/x86_64-unix"
rc=0; (cd "$work" && "$wine" "$work/sizes.exe" "$(printf 'Z:%s' "$work/bridge.dll")") || rc=$?
{ kill $wd; wait $wd; } 2>/dev/null || true
for log in "$work"/*.log "$WINEPREFIX"/drive_c/*.log "$WINEPREFIX"/drive_c/*.txt; do
  [ -f "$log" ] && { echo "--- $(basename "$log")"; /usr/bin/grep -E 'sidecar|OpenShared|fill:|CreateRenderTarget|multithread|armed|import table' "$log" || true; }
done
exit $rc
