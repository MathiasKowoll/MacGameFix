#!/bin/bash
# Host test of the period arithmetic of winecoreaudio.so (patch 0045). It takes
# period_at_device_rate out of the patch, and muldiv from the CrossOver sources'
# coreaudio.c (WINE_SOURCE, CrossOver Preview 20261211's by default), builds
# period_test.c with them on the Mac's own clang and runs it. Nothing of Wine runs.
#
#   /bin/bash engine/tests/coreaudio-period/run.sh
#   WINE_SOURCE=<wine source dir> /bin/bash engine/tests/coreaudio-period/run.sh
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
patch_file="$here/../../patches/wine-11.23/0045-winecoreaudio-period-at-device-rate.patch"
source_dir="${WINE_SOURCE:-$HOME/Development/sources-cx-20261211/sources/wine}"
coreaudio="$source_dir/dlls/winecoreaudio.drv/coreaudio.c"
[ -f "$patch_file" ] || { echo "no $patch_file"; exit 1; }
[ -f "$coreaudio" ] || { echo "no $coreaudio (set WINE_SOURCE to a Wine source tree)"; exit 1; }
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# A function from its first line to the closing brace at the start of a line.
cut() {  # <first line pattern>
  awk -v first="$1" '
    !on && index($0, first) == 1 { on = 1 }
    on { print }
    on && /^}/ { exit }
  '
}
cut 'static int muldiv(' <"$coreaudio" >"$work/muldiv.h"
# The patch adds the function whole: its "+" lines, with the comment above it.
sed -n 's/^+//p' "$patch_file" | cut 'static unsigned int period_at_device_rate(' >"$work/period.h"
[ -s "$work/muldiv.h" ] || { echo "muldiv not found in $coreaudio"; exit 1; }
[ -s "$work/period.h" ] || { echo "period_at_device_rate not found in $patch_file"; exit 1; }

/usr/bin/clang -std=c99 -Wall -Wextra -Werror -I"$work" -o "$work/period_test" "$here/period_test.c"
"$work/period_test"
