#!/bin/bash
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
usage="usage: run.sh <CrossOver folder> <x86_64|arm64> <mgf-linux-uname.dylib> [<library>...]"
crossover="${1:?$usage}"; side="${2:?$usage}"; plugin="${3:?$usage}"; shift 3
support="$HOME/Library/Application Support/notproton"
case "$side" in
x86_64) wine="$crossover/lib/wine/x86_64-unix/wine"; wineserver="$crossover/bin/wineserver-x86"; [ -x "$wineserver" ] || wineserver="$crossover/bin/wineserver"
        mode=intel; inject=DYLD_INSERT_LIBRARIES ;;
arm64)  wine="$crossover/lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine"; wineserver="$crossover/bin/wineserver-arm64"
        mode=arm64; inject=NOTPROTON_PLUGIN_LIBS ;;
*) echo "$usage"; exit 2 ;;
esac
[ -x "$wine" ] && [ -x "$wineserver" ] || { echo "no $side Wine in $crossover"; exit 1; }
[ -f "$plugin" ] || { echo "no $plugin"; exit 1; }
plugin="$(cd "$(dirname "$plugin")" && pwd)/$(basename "$plugin")"
[ -f "$support/plugin-host.dylib" ] || { echo "no NotProton plugin host in $support"; exit 1; }

work="$(mktemp -d)"
export WINEPREFIX="$work/pfx" WINESERVER="$wineserver" WINELOADER="$wine" WINEDEBUG=-all
export WINEDLLOVERRIDES="mscoree,mshtml=;winebus.sys,winebth.sys,wineusb.sys=d"
trap '"$wineserver" -k 2>/dev/null || true; rm -rf "$work"' EXIT
x86_64-w64-mingw32-gcc -O1 -Wall -Wextra -Werror -o "$work/linuxuname.exe" "$here/linuxuname.c" -luser32
"$wine" wineboot -i >/dev/null 2>&1
"$wineserver" -w
if [ "$side" = arm64 ]; then
  mkdir -p "$WINEPREFIX/drive_c/Program Files (x86)/Steam"
  cp "$support/bridge/npload.so" "$WINEPREFIX/drive_c/Program Files (x86)/Steam/npload.so"
fi

fail=0
probe() {
  local want="$1" label="$2" rc=0 got=ok; shift 2
  env "$@" "$wine" "$work/linuxuname.exe" "$mode" 2>"$work/err" | sed 's/^/    /' || true
  rc="${PIPESTATUS[0]}"; "$wineserver" -w
  [ "$rc" = 0 ] || got=fails
  if [ "$got" = "$want" ]; then echo "  ok    $label (exit $rc)"
  else echo "  FAIL  $label (exit $rc)"; sed 's/^/    /' "$work/err" | tail -5; fail=1; fi
}
echo "==> $side, $(basename "$(dirname "$crossover")")"
probe fails "without the plugin it fails"
probe ok "with it" "$inject=$plugin"
for lib in "$@"; do
  probe ok "after $(basename "$lib")" "$inject=$lib:$plugin"
  probe ok "before $(basename "$lib")" "$inject=$plugin:$lib"
done
[ "$fail" = 0 ] && echo "all passed" || { echo "FAILED"; exit 1; }
