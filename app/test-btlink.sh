#!/bin/zsh
# Tests for the Bluetooth link helper (btlink/mgf-btlink.c) against a fake device list.
# Nothing real is touched: MGF_BTLINK_PREFIX stands in for /, nothing is started and bluetoothd
# is not restarted.
#
#   app/test-btlink.sh
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-or-later
set -u
HERE=${0:A:h}
WORK=$(mktemp -d "${TMPDIR:-/tmp}/mgf-btlink-test.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
BIN=$WORK/mgf-btlink
clang -O2 -Wall -Wextra -o "$BIN" "$HERE/btlink/mgf-btlink.c" -framework CoreFoundation || exit 1
export MGF_BTLINK_PREFIX=$WORK/root
LIST=$MGF_BTLINK_PREFIX/Library/Bluetooth/Library/Preferences/com.apple.MobileBluetooth.devices
DIR="$MGF_BTLINK_PREFIX/Library/Application Support/MacGameFix/btlink"
mkdir -p "${LIST:h}"
fails=0
check() { if [ "$2" = "$3" ]; then print "ok   $1"; else print "FAIL $1: got '$2', wanted '$3'"; fails=$((fails + 1)); fi; }
# The file itself, as the helper reads and writes it (macOS 27 refuses cfprefsd the real one).
F=$LIST.plist
name() { plutil -extract "$1.Name" raw -o - "$F" 2>/dev/null; }
setname() {
  [ -f "$F" ] || plutil -create binary1 "$F"
  plutil -extract "$1" raw -o - "$F" >/dev/null 2>&1 || plutil -insert "$1" -dictionary "$F"
  plutil -replace "$1.Name" -string "$2" "$F"
}
state() { sed -n 's/^state=//p' "$DIR/status"; }

setname aa-edge "DualSense Edge Wireless Controller"; setname bb-ds "DualSense Wireless Controller"
setname cc-pods "AirPods Pro"; setname dd-car "Car Kit"

check "version" "$("$BIN" --version)" "5"
# Versions 2 and 3 were an app of their own there: an install takes it away.
mkdir -p "$MGF_BTLINK_PREFIX/Library/PrivilegedHelperTools/MacGameFix Bluetooth Link.app/Contents"
"$BIN" --install edge >/dev/null; check "install edge" "$?" "0"
check "the helper is in place" "$([ -x "$MGF_BTLINK_PREFIX/Library/PrivilegedHelperTools/io.github.macgamefix.btlink" ] && echo yes)" "yes"
check "the LaunchDaemon runs it" "$(plutil -extract ProgramArguments.0 raw -o - "$MGF_BTLINK_PREFIX/Library/LaunchDaemons/io.github.macgamefix.btlink.plist")" "/Library/PrivilegedHelperTools/io.github.macgamefix.btlink"
check "the helper app of versions 2-3 is gone" "$([ -e "$MGF_BTLINK_PREFIX/Library/PrivilegedHelperTools/MacGameFix Bluetooth Link.app" ] && echo there || echo gone)" "gone"
check "the LaunchDaemon is written" "$([ -f "$MGF_BTLINK_PREFIX/Library/LaunchDaemons/io.github.macgamefix.btlink.plist" ] && echo yes)" "yes"
"$BIN" --pass >/dev/null
check "the Edge is renamed" "$(name aa-edge)" "Car Kit"
check "the regular DualSense is left" "$(name bb-ds)" "DualSense Wireless Controller"
check "AirPods are left" "$(name cc-pods)" "AirPods Pro"
check "a real car kit is left" "$(name dd-car)" "Car Kit"
check "status awake" "$(state)" "awake"
check "a copy of the list from before" "$(plutil -extract aa-edge.Name raw -o - "$DIR/devices-before.plist" 2>/dev/null)" "DualSense Edge Wireless Controller"
"$BIN" --pass >/dev/null
check "a second pass changes nothing" "$(state)" "awake"

# A macOS update gives the Edge its name back: the next pass renames it again.
setname aa-edge "DualSense Edge Wireless Controller"
MGF_BTLINK_GAME=1 "$BIN" --pass >/dev/null
check "waits while a game runs" "$(state)" "waiting-game"
check "nothing renamed under a game" "$(name aa-edge)" "DualSense Edge Wireless Controller"
"$BIN" --pass >/dev/null
check "renamed again after the update" "$(name aa-edge)" "Car Kit"

# bluetoothd writes the pad's own name back when an awake pad connects: the name goes back, with no
# restart and also under a game, since nothing drops.
setname aa-edge "DualSense Edge Wireless Controller"
out=$(MGF_BTLINK_AWAKE=edge MGF_BTLINK_GAME=1 "$BIN" --pass 2>&1)
check "an awake pad gets the name back" "$(name aa-edge)" "Car Kit"
check "with no restart" "$(print -r -- "$out" | /usr/bin/grep -c 'would restart')" "0"
check "and says awake" "$(state)" "awake"

# Both pads switched on.
"$BIN" --install dualsense,edge >/dev/null; "$BIN" --pass >/dev/null
check "the regular DualSense is renamed too" "$(name bb-ds)" "Car Kit"

# Only the regular one: the Edge gets its name back.
"$BIN" --install dualsense >/dev/null; "$BIN" --pass >/dev/null
check "the Edge gets its name back" "$(name aa-edge)" "DualSense Edge Wireless Controller"
check "the regular one stays renamed" "$(name bb-ds)" "Car Kit"

# At most three restarts an hour, for the renames macOS undoes by itself.
rm -f "$DIR/restarts"
for i in 1 2 3; do
  setname bb-ds "DualSense Wireless Controller"; "$BIN" --pass >/dev/null
done
setname bb-ds "DualSense Wireless Controller"; "$BIN" --pass >/dev/null
check "held after three restarts in an hour" "$(state)" "held"
rm -f "$DIR/restarts"; "$BIN" --pass >/dev/null

# No access: an empty answer for a file with devices.
# (MGF_BTLINK_DENY stands in for macOS's empty answer.)
MGF_BTLINK_DENY=1 "$BIN" --pass >/dev/null
check "no Full Disk Access is told" "$(state)" "no-access"

# Remove: every pad gets its name back, then the files go.
"$BIN" --remove; check "remove" "$?" "0"
check "the regular DualSense has its name back" "$(name bb-ds)" "DualSense Wireless Controller"
check "the real car kit still has its name" "$(name dd-car)" "Car Kit"
check "the helper is gone" "$([ -e "$MGF_BTLINK_PREFIX/Library/PrivilegedHelperTools/io.github.macgamefix.btlink" ] && echo there || echo gone)" "gone"
check "its folder is gone" "$([ -e "$DIR" ] && echo there || echo gone)" "gone"

print "$fails failed"
exit $((fails > 0))
