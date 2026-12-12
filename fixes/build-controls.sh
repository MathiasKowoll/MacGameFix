#!/bin/bash
# Builds mgf-controls.dylib, the DualSense controls as a NotProton plugin (controls/mgf-controls.c),
# both sides (x86_64 for Rosetta, arm64 for FEX), ad hoc; tools/sign-payload.sh signs it before it
# is committed.
# And mgf-winedevice-fex.exe (controls/fex/winedevice.c), the winedevice.exe a game on NotProton's
# FEX tool runs its drivers in, which gets the library there; built with llvm-mingw (LLVM_MINGW,
# as build-engine.sh has it), and left as it is without one.
#
#   build-controls.sh [<out folder>]   # default: beside this script
#   MGVF_CONTROLS_CHECKS=1 build-controls.sh [<out folder>]   # and run the Windows side's checks
#   MGVF_CONTROLS_CHECK_ONLY=1 build-controls.sh <out folder>  # the checks alone, on the library and
#                                                             # mgf-winedevice-fex.exe already in it
#   (check-controls-runners.sh runs them so on every NotProton runner of this Mac.)
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$HERE/controls"
OUT="${1:-$HERE}"
if [ "${MGVF_CONTROLS_CHECK_ONLY:-0}" = 1 ]; then
  [ -f "$OUT/mgf-controls.dylib" ] || { echo "error: no mgf-controls.dylib in $OUT to check" >&2; exit 1; }
  MGVF_CONTROLS_CHECKS=1
else
# The parts' Windows sides as x64 code, which the arm64 library carries as data and copies into
# the module it changes (controls/winside.h): for a game under FEX, whose library is arm64. Each
# is an image that needs nothing loaded: it may call nothing outside itself and hold no address
# in its data, and one that does is refused here.
WIN="$(mktemp -d)"
for part in mmdevapi xaudio2 xinput; do
  /usr/bin/clang -arch x86_64 -mmacosx-version-min=15.0 -std=c17 -O2 -Wall -Wextra -Werror -DMGF_WIN_CODE \
    -ffreestanding -fno-stack-protector -fno-stack-check -mno-red-zone -fno-builtin \
    -dynamiclib -install_name "@rpath/win-$part.x64" -o "$WIN/win-$part.x64" "$SRC/$part.c" "$SRC/win-lib.c"
  if [ -n "$(/usr/bin/nm -u "$WIN/win-$part.x64")" ]; then
    echo "error: the Windows side of $part calls outside itself: $(/usr/bin/nm -u "$WIN/win-$part.x64" | tr '\n' ' ')" >&2; exit 1
  fi
  if /usr/bin/xcrun dyld_info -fixups "$WIN/win-$part.x64" | /usr/bin/grep -qE 'rebase|bind'; then
    echo "error: the Windows side of $part holds an address in its data:" >&2
    /usr/bin/xcrun dyld_info -fixups "$WIN/win-$part.x64" >&2; exit 1
  fi
done
/usr/bin/clang -arch arm64 -arch x86_64 -mmacosx-version-min=15.0 -Werror=unguarded-availability-new -std=c17 \
  -dynamiclib -O2 -Wall -Wextra -Werror -install_name @rpath/mgf-controls.dylib -I "$WIN" \
  -framework IOKit -framework CoreFoundation -framework CoreAudio -framework AudioToolbox -o "$OUT/mgf-controls.dylib" \
  "$SRC/mgf-controls.c" "$SRC/bus.c" "$SRC/bt.c" "$SRC/triggers.c" "$SRC/audio.c" "$SRC/pad.c" \
  "$SRC/pe.c" "$SRC/setupapi.c" "$SRC/container.c" "$SRC/mmdevapi.c" "$SRC/endpoints.c" "$SRC/xaudio2.c" "$SRC/xinput.c" "$SRC/hidclass.c" \
  "$SRC/win-code.c" "$SRC/win-code.S"
rm -rf "$WIN"
/usr/bin/codesign -f -s - "$OUT/mgf-controls.dylib" 2>/dev/null
# winedevice.exe for the FEX tool: Wine's own source, unchanged, after ours. Wine's file asks for
# six of Wine's headers by name; an empty file answers each, and controls/fex/wine.h goes before.
# Marked as a Wine builtin where winebuild marks one (0x40, over the DOS stub, with its zero): a
# file of Wine's folder that is not marked is not loaded from there.
LLVM_MINGW="${LLVM_MINGW:-$HOME/.local/cxge/toolchains/llvm-mingw}"
if [ -x "$LLVM_MINGW/bin/aarch64-w64-mingw32-clang" ]; then
  if [ "$(/usr/bin/shasum -a 256 "$SRC/fex/wine/device.c" | cut -d' ' -f1)" != f3c957bdf1a50f8d4f326dc9c038df67bc1f0d15ae2071f8770f449556355269 ]; then
    echo "error: controls/fex/wine/device.c is not Wine's file as controls/fex/wine/README names it" >&2; exit 1
  fi
  DEV="$(mktemp -d)"
  mkdir -p "$DEV/empty/ddk" "$DEV/empty/wine"
  for header in ntstatus.h windef.h winternl.h ddk/wdm.h wine/svcctl.h wine/debug.h; do : > "$DEV/empty/$header"; done
  "$LLVM_MINGW/bin/aarch64-w64-mingw32-clang" -O2 -Wall -Werror -Wno-unused-value -municode -iquote "$DEV/empty" \
    -include "$SRC/fex/wine.h" -c "$SRC/fex/wine/device.c" -o "$DEV/device.o"
  "$LLVM_MINGW/bin/aarch64-w64-mingw32-clang" -O2 -Wall -Wextra -Werror -municode -c "$SRC/fex/winedevice.c" -o "$DEV/winedevice.o"
  "$LLVM_MINGW/bin/aarch64-w64-mingw32-clang" -municode -mwindows -Wl,--no-insert-timestamp \
    -o "$OUT/mgf-winedevice-fex.exe" "$DEV/winedevice.o" "$DEV/device.o" -ladvapi32 -lntdll
  printf 'Wine builtin DLL\0' | /bin/dd of="$OUT/mgf-winedevice-fex.exe" bs=1 seek=64 conv=notrunc 2>/dev/null
  rm -rf "$DEV"
  echo "built: $OUT/mgf-winedevice-fex.exe $(/usr/bin/shasum -a 256 "$OUT/mgf-winedevice-fex.exe" | cut -c1-8)"
else
  echo "note: no llvm-mingw at $LLVM_MINGW (LLVM_MINGW), mgf-winedevice-fex.exe is left as it is"
fi
# The Sony layout as Wine's xinput reads it (controls/xinput_map.h), checked on the Mac itself.
MAPCHECK="$(mktemp -d)/xinput_map"
/usr/bin/clang -std=c17 -Wall -Wextra -Werror -o "$MAPCHECK" "$SRC/checks/xinput_map.c" && "$MAPCHECK"
rm -rf "$(dirname "$MAPCHECK")"
echo "built: $OUT/mgf-controls.dylib $(/usr/bin/shasum -a 256 "$OUT/mgf-controls.dylib" | cut -c1-8)"
fi
[ "${MGVF_CONTROLS_CHECKS:-0}" = 1 ] || exit 0
LLVM_MINGW="${LLVM_MINGW:-$HOME/.local/cxge/toolchains/llvm-mingw}"

# THE CHECKS (MGVF_CONTROLS_CHECKS=1), for the Windows side: Windows programs (controls/checks),
# run in a copy of the runner with CodeWeavers' own file for the module, without the library,
# where each has to fail, and with it. As build-engine.sh runs the engine's.
#   - checks/setupapi.c reads a device's base container id with the ANSI function: ANSI without
#     the library (exit 2), WCHAR with it, and another string still ANSI.
#     Then the same check with mgf-engine.dylib inserted before and after this library: both
#     take NtMapViewOfSection, and both have to be armed.
#   - checks/container.c stores a USB device's container as ntoskrnl does: as winebus.sys gave
#     it without the library (exit 2), the location's with it, and five others as given. No
#     module's file is put for it: the bus drivers are off here, and it is the write it checks.
#   - checks/mmdevapi.c asks every audio output for its container, with a stand-in for a
#     Bluetooth pad where the library looks for pads: no output has the pad's container
#     without the library (exit 2), one has it with it.
#   - checks/endpoints.c asks SetupAPI for the audio outputs, with the same stand-in: none has
#     the pad's container without the library (exit 2), one has it with it.
#   - checks/hid.c asks hid.dll's five exports that xinput.c holds something hid.dll refuses:
#     the same refusal with the library and without, and the library's log has to say it held
#     them. What xinput.c translates is checked on the Mac by checks/xinput_map.c at every build;
#     no check has a pad for xinput to open, nor a device for hidclass.c: those two need a game.
#   - checks/hid_view.c maps hid.dll's file a second time and unmaps it, as FH6 498592 does,
#     then asks the same five exports: hid.dll's own answers with the library and without, and
#     the library's log has to say it left that view alone.
#   - checks/hidclass.c maps ntoskrnl.exe, hidclass.sys and win32u.dll in winedevice.exe's
#     order: the library's log has to say it took the three exports hidclass.sys calls.
#   - checks/xaudio2.c names the stand-in's output to an XAudio2 mastering voice and counts the
#     voice's channels (the stand-in's has four, the Mac's own two): the default output's with
#     the xaudio2 part left out (exit 3), the named one's with it.
RUNNER="${MGVF_CHECK_RUNNER:-$HOME/Library/Application Support/notproton/runners/crossover-27.0.0.41428-fex/CrossOver}"
# CodeWeavers' files: MacGameFix's backup of them where the Improvements tab ever replaced the
# runner's, else the runner's own (as check-controls-runners.sh picks them).
STOCK="${MGVF_CHECK_STOCK:-$HOME/Library/Application Support/MacGameFix/engine-backup/crossover-27.0.0.41428-fex}"
[ -n "${MGVF_CHECK_STOCK:-}" ] || [ -f "$STOCK/x86_64-windows/setupapi.dll" ] || STOCK="$RUNNER/lib/wine"
if ! command -v x86_64-w64-mingw32-gcc >/dev/null; then echo "note: no x86_64-w64-mingw32-gcc, the checks are skipped"; exit 0; fi
if [ ! -x "$RUNNER/lib/wine/x86_64-unix/wine" ]; then echo "note: no runner at $RUNNER (MGVF_CHECK_RUNNER), the checks are skipped"; exit 0; fi
# Without MacGameFix's backup of the runner's controls (a runner the Improvements tab never changed,
# which since 2026-11-27 the modules leave to CodeWeavers), the runner's own files are CodeWeavers',
# as check-controls-runners.sh takes them; until 2026-12-08 the checks were skipped then, and the
# build ended well. A runner that still holds MacGameFix's own modules is refused instead.
if [ -z "${MGVF_CHECK_STOCK:-}" ] && [ ! -f "$STOCK/x86_64-windows/setupapi.dll" ]; then
  if LC_ALL=C /usr/bin/grep -qa '/tmp/macgamefix-' "$RUNNER/lib/wine/x86_64-unix/winebus.so" 2>/dev/null; then
    echo "error: $RUNNER holds MacGameFix's own modules and there is no backup of CodeWeavers' files (MGVF_CHECK_STOCK)" >&2; exit 1
  fi
  STOCK="$RUNNER/lib/wine"
fi
if [ ! -f "$STOCK/x86_64-windows/setupapi.dll" ]; then echo "note: no CodeWeavers setupapi.dll in $STOCK (MGVF_CHECK_STOCK), the checks are skipped"; exit 0; fi
WORK="$(mktemp -d)"
cp -cR "$RUNNER" "$WORK/runner"
WINE="$WORK/runner/lib/wine/x86_64-unix/wine"
SERVER="$WORK/runner/bin/wineserver"; [ -x "$SERVER" ] || SERVER="$WORK/runner/bin/wineserver-x86"
# No bus drivers: a check prefix that opened the HID devices would seize a controller the
# player is using in a game at the time, and start a second writer to it (2026-11-26).
export WINEDLLOVERRIDES="winebus.sys,winebth.sys,wineusb.sys=d"
export WINEPREFIX="$WORK/pfx" WINEDEBUG=-all WINELOADER="$WINE" WINESERVER="$SERVER"
trap '"$SERVER" -k 2>/dev/null || true; rm -rf "$WORK"' EXIT
"$WINE" wineboot -i >/dev/null 2>&1
"$SERVER" -w
failed=0
# Checks whose fix a newer Wine carries itself: there CodeWeavers' file passes without the library,
# and the library has to leave its answer as it is. setupapi: Wine 11.23 (CrossOver Preview 41428)
# returns the base container id as WCHAR from the ANSI function too, as engine patch 0010 and
# controls/setupapi.c do.
WINE_HAS_IT="setupapi"
wine_has_it() { case " $WINE_HAS_IT " in *" $1 "*) return 0 ;; esac; return 1; }
check() {  # <CodeWeavers' files to put, or -> <check> <the exit code without the library> [libraries the check links]
  local files="$1" name="$2" without="$3" rc file; shift 3
  if [ "$files" != - ]; then
    for file in $files; do cp "$STOCK/$file" "$WORK/runner/lib/wine/$file"; done
  fi
  x86_64-w64-mingw32-gcc -O1 -Wall -Werror -o "$WORK/$name.exe" "$SRC/checks/$name.c" "$@"
  rc=0; "$WINE" "$WORK/$name.exe" >/dev/null 2>&1 || rc=$?
  "$SERVER" -w
  local has=""; [ "$rc" = 0 ] && wine_has_it "$name" && has=1
  if [ -z "$has" ] && [ "$rc" != "$without" ]; then echo "  FAIL  $name without the library: exit $rc, not $without"; failed=1; fi
  rc=0; DYLD_INSERT_LIBRARIES="$OUT/mgf-controls.dylib" "$WINE" "$WORK/$name.exe" >/dev/null 2>&1 || rc=$?
  "$SERVER" -k 2>/dev/null || true; "$SERVER" -w 2>/dev/null || true
  if [ "$rc" != 0 ]; then echo "  FAIL  $name with the library: exit $rc"; failed=1
  elif [ -n "$has" ]; then echo "  ok    $name: CodeWeavers' Wine answers so itself, and with the library too"
  else echo "  ok    $name: fails without the library ($without), passes with it"; fi
}
# A check that the rest of the library lets pass half way: it has to fail with its own part
# left out (MGF_CONTROLS_WITHOUT), with the exit code given.
left_out() {  # <check, built by check> <the part> <the exit code without the part>
  local name="$1" part="$2" without="$3" rc=0
  MGF_CONTROLS_WITHOUT="$part" DYLD_INSERT_LIBRARIES="$OUT/mgf-controls.dylib" "$WINE" "$WORK/$name.exe" >/dev/null 2>&1 || rc=$?
  "$SERVER" -k 2>/dev/null || true; "$SERVER" -w 2>/dev/null || true
  if [ "$rc" != "$without" ]; then echo "  FAIL  $name with $part left out: exit $rc, not $without"; failed=1
  else echo "  ok    $name: fails with $part left out ($without)"; fi
}
# A check of something the library holds for others' sake: the same answer with it and without.
same() {  # <check> [libraries the check links]
  local name="$1" rc; shift
  x86_64-w64-mingw32-gcc -O1 -Wall -Werror -o "$WORK/$name.exe" "$SRC/checks/$name.c" "$@"
  rc=0; "$WINE" "$WORK/$name.exe" >/dev/null 2>&1 || rc=$?
  "$SERVER" -w
  if [ "$rc" != 0 ]; then echo "  FAIL  $name without the library: exit $rc"; failed=1; fi
  rc=0; DYLD_INSERT_LIBRARIES="$OUT/mgf-controls.dylib" "$WINE" "$WORK/$name.exe" >/dev/null 2>&1 || rc=$?
  "$SERVER" -k 2>/dev/null || true; "$SERVER" -w 2>/dev/null || true
  if [ "$rc" != 0 ]; then echo "  FAIL  $name with the library: exit $rc"; failed=1
  else echo "  ok    $name: the same with the library and without"; fi
}
check x86_64-windows/setupapi.dll setupapi 2 -lsetupapi
# With mgf-engine.dylib too, whose package-family takes the same syscall table entry as this
# library (NtMapViewOfSection): in either order both have to be armed (mgf_hooks.h).
together() {  # <the libraries, in the order they are inserted>
  local rc=0
  MGF_ENGINE_FIXES=package-family DYLD_INSERT_LIBRARIES="$1" "$WINE" "$WORK/setupapi.exe" >/dev/null 2>"$WORK/together.log" || rc=$?
  "$SERVER" -k 2>/dev/null || true; "$SERVER" -w 2>/dev/null || true
  if [ "$rc" != 0 ] || /usr/bin/grep -q 'not armed' "$WORK/together.log" || ! /usr/bin/grep -q 'FindPackagesByPackageFamily added' "$WORK/together.log"; then
    echo "  FAIL  together, $2: setupapi exit $rc; $(/usr/bin/grep -m1 'not armed' "$WORK/together.log")"; failed=1
  else echo "  ok    together, $2: both libraries armed"; fi
}
if [ -f "$HERE/mgf-engine.dylib" ]; then
  together "$HERE/mgf-engine.dylib:$OUT/mgf-controls.dylib" "mgf-engine first"
  together "$OUT/mgf-controls.dylib:$HERE/mgf-engine.dylib" "mgf-controls first"
fi
check - container 2 -lsetupapi
# The stand-in pad: a socket named as bt.c names a Bluetooth pad's, which the audio side lists, in
# a folder of the checks' own (MGF_CONTROLS_DIR): no game being played sees it. /tmp, as a
# socket's path has to be short.
export MGF_CONTROLS_DIR="/tmp/mgf-controls-check-$$"; mkdir -p "$MGF_CONTROLS_DIR"
trap '"$SERVER" -k 2>/dev/null || true; [ -z "${MGVF_KEEP_LOG:-}" ] || cp "$MGF_CONTROLS_DIR/pad.log" "$MGVF_KEEP_LOG" 2>/dev/null; rm -rf "$WORK" "$MGF_CONTROLS_DIR"' EXIT
STANDIN="$MGF_CONTROLS_DIR/pad-00c0ffee-0ce6-0ce6.sock"
/usr/bin/python3 -c 'import socket,sys,time
s=socket.socket(socket.AF_UNIX,socket.SOCK_DGRAM); s.bind(sys.argv[1]); time.sleep(300)' "$STANDIN" & standin=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -S "$STANDIN" ] && break; /bin/sleep 0.2; done
check "x86_64-windows/mmdevapi.dll x86_64-unix/winecoreaudio.so" mmdevapi 2 -lole32
check "x86_64-windows/mmdevapi.dll x86_64-unix/winecoreaudio.so" endpoints 2 -lole32 -lsetupapi
check "x86_64-windows/xaudio2_9.dll" xaudio2 2 -lole32
left_out xaudio2 xaudio2 3
{ kill "$standin" && wait "$standin"; } 2>/dev/null || true
same hid -lhid
if ! /usr/bin/grep -q 'hid.dll answers xinput about a Sony pad' "$MGF_CONTROLS_DIR/pad.log" 2>/dev/null; then
  echo "  FAIL  hid: the library did not take hid.dll's exports in that check"; failed=1
fi
: > "$MGF_CONTROLS_DIR/pad.log"
same hid_view -lhid
if ! /usr/bin/grep -q 'a second view of hid.dll' "$MGF_CONTROLS_DIR/pad.log" 2>/dev/null; then
  echo "  FAIL  hid_view: the library did not leave the second view of hid.dll alone"; failed=1
fi
: > "$MGF_CONTROLS_DIR/pad.log"
cp "$STOCK/x86_64-windows/hidclass.sys" "$WORK/runner/lib/wine/x86_64-windows/hidclass.sys"
same hidclass
if ! /usr/bin/grep -q "hidclass.sys offers a pad's collection with motors to xinput" "$MGF_CONTROLS_DIR/pad.log" 2>/dev/null; then
  echo "  FAIL  hidclass: the library did not take the three exports hidclass.sys calls"; failed=1
fi
[ "$failed" = 0 ] || exit 1

# THE FEX SIDE: the same runner's arm64 Wine, which NotProton's FEX tool runs games on, with
# CodeWeavers' own arm64 files for the controls (as build-engine.sh runs the engine's checks
# there). Its wine drops DYLD_INSERT_LIBRARIES: NotProton's arm64 ntdll.dll loads the libraries in
# NOTPROTON_PLUGIN_LIBS through npload.so, from the prefix's Steam folder.
#   The game's side: the same x86_64 programs, which FEX runs. A system module is a hybrid image
#   there, mapped as x64 sees it, and a part's Windows side is x64 code put into it
#   (controls/winside.h): setupapi, mmdevapi, endpoints, xaudio2, hid and hid_view as on Rosetta's side;
#   container too, whose part is on the macOS side.
#   The drivers' side: winedevice.exe is an arm64 program there, and NotProton's ntdll.dll loads
#   the libraries only into an x64 one (its detour: the guest site alone, 2026-11-30). So hidclass's
#   check is built for arm64 (llvm-mingw, LLVM_MINGW, as build-engine.sh has it) and asks ntdll.so
#   for the libraries itself; it says that the part is armed in an arm64 program.
#   That a game's winedevice.exe gets the library is mgf-winedevice-fex.exe's doing, and its
#   check: the prefix started with Wine's winedevice.exe has no winedevice.exe with the library
#   mapped (vmmap), and started with ours in the runner's place every one of them has it. The bus
#   drivers stay off, as above: no pad is opened.
FEX_WINE="$RUNNER/lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine"
NPLOAD="${MGVF_CHECK_NPLOAD:-$HOME/Library/Application Support/notproton/bridge/npload.so}"
if [ ! -x "$FEX_WINE" ] || [ ! -x "$RUNNER/bin/wineserver-arm64" ]; then
  echo "note: the runner has no arm64 Wine, the FEX side's checks are skipped"; exit 0
elif [ ! -f "$STOCK/aarch64-windows/setupapi.dll" ]; then
  echo "note: no CodeWeavers arm64 setupapi.dll in $STOCK (MGVF_CHECK_STOCK), the FEX side's checks are skipped"; exit 0
elif [ ! -f "$NPLOAD" ]; then
  echo "note: no npload.so at $NPLOAD (MGVF_CHECK_NPLOAD), the FEX side's checks are skipped"; exit 0
fi
"$SERVER" -k 2>/dev/null || true
cp -cR "$RUNNER" "$WORK/runner-fex"
for file in "$STOCK"/aarch64-windows/* "$STOCK"/aarch64-unix/winebus.so "$STOCK"/aarch64-unix/winecoreaudio.so; do
  [ ! -f "$file" ] || cp "$file" "$WORK/runner-fex/lib/wine/${file#"$STOCK"/}"
done
WINE="$WORK/runner-fex/lib/wine/aarch64-unix/wine.app/Contents/MacOS/wine"
SERVER="$WORK/runner-fex/bin/wineserver-arm64"
export WINEPREFIX="$WORK/pfx-fex" WINELOADER="$WINE" WINESERVER="$SERVER" FEX_X87REDUCEDPRECISION=1
"$WINE" wineboot -i >/dev/null 2>&1
"$SERVER" -w
mkdir -p "$WINEPREFIX/drive_c/Program Files (x86)/Steam"
cp "$NPLOAD" "$WINEPREFIX/drive_c/Program Files (x86)/Steam/npload.so"
fex() {  # <check, built above> <the exit code without the library>
  local name="$1" without="$2" rc=0
  "$WINE" "$WORK/$name.exe" >/dev/null 2>&1 || rc=$?
  "$SERVER" -w
  local has=""; [ "$rc" = 0 ] && wine_has_it "$name" && has=1
  if [ -z "$has" ] && [ "$rc" != "$without" ]; then echo "  FAIL  $name (FEX) without the library: exit $rc, not $without"; failed=1; fi
  rc=0; NOTPROTON_PLUGIN_LIBS="$OUT/mgf-controls.dylib" "$WINE" "$WORK/$name.exe" >/dev/null 2>&1 || rc=$?
  "$SERVER" -k 2>/dev/null || true; "$SERVER" -w 2>/dev/null || true
  if [ "$rc" != 0 ]; then echo "  FAIL  $name (FEX) with the library: exit $rc"; failed=1
  elif [ -n "$has" ]; then echo "  ok    $name (FEX): CodeWeavers' Wine answers so itself, and with the library too"
  else echo "  ok    $name (FEX): fails without the library ($without), passes with it"; fi
}
fex_left_out() {  # <check> <the part> <the exit code without the part>
  local name="$1" part="$2" without="$3" rc=0
  MGF_CONTROLS_WITHOUT="$part" NOTPROTON_PLUGIN_LIBS="$OUT/mgf-controls.dylib" "$WINE" "$WORK/$name.exe" >/dev/null 2>&1 || rc=$?
  "$SERVER" -k 2>/dev/null || true; "$SERVER" -w 2>/dev/null || true
  if [ "$rc" != "$without" ]; then echo "  FAIL  $name (FEX) with $part left out: exit $rc, not $without"; failed=1
  else echo "  ok    $name (FEX): fails with $part left out ($without)"; fi
}
fex_same() {  # <check> <what the library's log has to say>
  local name="$1" says="$2" rc=0
  "$WINE" "$WORK/$name.exe" >/dev/null 2>&1 || rc=$?
  "$SERVER" -w
  if [ "$rc" != 0 ]; then echo "  FAIL  $name (FEX) without the library: exit $rc"; failed=1; fi
  : > "$MGF_CONTROLS_DIR/pad.log"
  rc=0; NOTPROTON_PLUGIN_LIBS="$OUT/mgf-controls.dylib" "$WINE" "$WORK/$name.exe" >/dev/null 2>&1 || rc=$?
  "$SERVER" -k 2>/dev/null || true; "$SERVER" -w 2>/dev/null || true
  if [ "$rc" != 0 ]; then echo "  FAIL  $name (FEX) with the library: exit $rc"; failed=1
  elif ! /usr/bin/grep -q "$says" "$MGF_CONTROLS_DIR/pad.log" 2>/dev/null; then
    echo "  FAIL  $name (FEX): the library did not arm its part in that check"; failed=1
  else echo "  ok    $name (FEX): the same with the library and without, and its part armed"; fi
}
rm -f "$STANDIN"
/usr/bin/python3 -c 'import socket,sys,time
s=socket.socket(socket.AF_UNIX,socket.SOCK_DGRAM); s.bind(sys.argv[1]); time.sleep(300)' "$STANDIN" & standin=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -S "$STANDIN" ] && break; /bin/sleep 0.2; done
fex setupapi 2
fex container 2
fex mmdevapi 2
fex endpoints 2
fex xaudio2 2
fex_left_out xaudio2 xaudio2 3
{ kill "$standin" && wait "$standin"; } 2>/dev/null || true
fex_same hid 'hid.dll answers xinput about a Sony pad'
fex_same hid_view 'a second view of hid.dll'
if [ -x "$LLVM_MINGW/bin/aarch64-w64-mingw32-clang" ]; then
  "$LLVM_MINGW/bin/aarch64-w64-mingw32-clang" -O1 -Wall -Werror -o "$WORK/hidclass.exe" "$SRC/checks/hidclass.c" -lntdll
  fex_same hidclass "hidclass.sys offers a pad's collection with motors to xinput"
  # winedevice.exe: how many of the prefix's have the library mapped, and how many there are.
  # The prefix's are the ones with this runner copy mapped: a game being played has its own.
  devices() {
    local pid with=0 all=0
    NOTPROTON_PLUGIN_LIBS="$OUT/mgf-controls.dylib" "$WINE" cmd /c "ping -n 9 127.0.0.1 >nul" >/dev/null 2>&1 &
    /bin/sleep 4
    for pid in $(/usr/bin/pgrep -f 'winedevice\.exe'); do
      /usr/bin/vmmap "$pid" 2>/dev/null > "$WORK/vmmap.txt" || true
      /usr/bin/grep -q -F "$WORK/runner-fex/" "$WORK/vmmap.txt" || continue
      all=$((all + 1))
      ! /usr/bin/grep -q 'mgf-controls' "$WORK/vmmap.txt" || with=$((with + 1))
    done
    wait
    "$SERVER" -k 2>/dev/null || true; "$SERVER" -w 2>/dev/null || true
    echo "$with of $all"
  }
  wines="$(devices)"
  cp "$OUT/mgf-winedevice-fex.exe" "$WORK/runner-fex/lib/wine/aarch64-windows/winedevice.exe"
  ours="$(devices)"
  if [ "${ours% of *}" = 0 ] || [ "${ours% of *}" != "${ours#* of }" ]; then
    echo "  FAIL  winedevice (FEX): with mgf-winedevice-fex.exe the library is in $ours of the prefix's winedevice.exe"; failed=1
  elif [ "${wines% of *}" != 0 ]; then
    echo "  note  winedevice (FEX): this runner's ntdll.dll already loads the library there ($wines with Wine's own): ours has it in $ours"
  else
    echo "  ok    winedevice (FEX): the library is in none with Wine's winedevice.exe ($wines), in every one with ours ($ours)"
  fi
else
  echo "note: no llvm-mingw at $LLVM_MINGW (LLVM_MINGW), hidclass's check as an arm64 program and winedevice's are skipped"
fi
[ "$failed" = 0 ] || exit 1
