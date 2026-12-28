#!/bin/bash
# Builds the NotProton plugins MacGameFix carries into fixes/, where the signed fixes catalog takes
# them from (app/NotProtonPlugins.swift):
#
#   d3dmetal-freeze.dylib, d3dmetal-notifier.dylib, tcp-noopt.dylib   app/notproton-plugins/plugins/
#   mgf-shaders.dylib                                                 app/notproton-plugins/mgf-shaders.c
#   mgf-linux-uname.dylib                                             app/notproton-plugins/mgf-linux-uname.c
#   mgf-controls.dylib                                                fixes/controls/ (build-controls.sh)
#   mgf-winedevice-fex.exe                                            fixes/controls/fex/ (build-controls.sh, with llvm-mingw)
#
#   build-plugins.sh [<out folder>]   # default: beside this script
#
# Built as NotProton's Makefile builds its plugins: both architectures, so a game under Rosetta
# or FEX loads them. Ad hoc here; tools/sign-payload.sh signs them with MacGameFix's Developer ID
# before they are committed, and check-builds.sh builds them again and compares their code with
# the committed ones, so a source changed without this being run does not pass.
#
# WHY THEY ARE COMMITTED. Until 2026-11-28 build-app.sh built these into the app's bundle, so a
# change to one needed a new app, and every build of the app signed them anew: each install put
# five "new" libraries into NotProton's folder that differed only in their signature's time.
# In fixes/ they are part of the catalog, which MacGameFix updates on its own, and they change
# only when their source does.
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
SRC="$ROOT/app/notproton-plugins"
OUT="${1:-$HERE}"
mkdir -p "$OUT"
FLAGS=(-arch arm64 -arch x86_64 -mmacosx-version-min=15.0 -Werror=unguarded-availability-new -std=c17 -dynamiclib -O2 -Wall -Wextra)
for p in d3dmetal-freeze d3dmetal-notifier tcp-noopt; do
  /usr/bin/clang "${FLAGS[@]}" -install_name "@rpath/$p.dylib" -o "$OUT/$p.dylib" "$SRC/plugins/$p.c"
done
/usr/bin/clang "${FLAGS[@]}" -framework CoreFoundation -install_name "@rpath/mgf-shaders.dylib" \
  -o "$OUT/mgf-shaders.dylib" "$SRC/mgf-shaders.c"
/usr/bin/clang "${FLAGS[@]}" -install_name "@rpath/mgf-linux-uname.dylib" -o "$OUT/mgf-linux-uname.dylib" "$SRC/mgf-linux-uname.c"
for p in d3dmetal-freeze d3dmetal-notifier tcp-noopt mgf-shaders mgf-linux-uname; do
  /usr/bin/codesign -f -s - "$OUT/$p.dylib" 2>/dev/null
done
/bin/bash "$HERE/build-controls.sh" "$OUT" >/dev/null
for p in d3dmetal-freeze d3dmetal-notifier tcp-noopt mgf-shaders mgf-linux-uname mgf-controls; do
  echo "built: $OUT/$p.dylib $(/usr/bin/shasum -a 256 "$OUT/$p.dylib" | cut -c1-8)"
done
