#!/bin/bash
# Host test of fixes/rawinput-fix.c: the export, the thread's steps, the log and DllMain, against
# a model of Wine's rule for rescanning raw input devices (wine-model.h). Built with the Mac's own
# compiler and run here: no Wine, no game, no llvm-mingw. About 7 seconds.
#
#   /bin/bash engine/tests/rawinput-fix/run.sh
#
# SPDX-License-Identifier: GPL-3.0-or-later
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
fixes="$here/../../../fixes"
[ -f "$fixes/rawinput-fix.c" ] || { echo "no $fixes/rawinput-fix.c"; exit 1; }
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# The test includes rawinput-fix.c whole, by name, and writes the DLL's log beside the program.
/usr/bin/cc -O1 -Wall -Wextra -fshort-wchar -I"$here/hosttest" -I"$here" -I"$fixes" \
  -o "$work/rawinput-wraptest" "$here/rawinput-wraptest.c"
"$work/rawinput-wraptest"
