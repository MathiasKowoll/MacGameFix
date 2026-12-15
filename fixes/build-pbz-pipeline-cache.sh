#!/bin/bash
# Build the pipeline cache plugin Phantom Blade Zero's fix installs into NotProton,
# fixes/notproton-rosetta-pipeline-cache.dylib, from pbz-pipeline-cache/.
#
#   build-pbz-pipeline-cache.sh                 # the ad-hoc build, and its sha256
#   build-pbz-pipeline-cache.sh --out FILE      # also a copy of the ad-hoc build at FILE
#   build-pbz-pipeline-cache.sh --sign          # also the Developer ID copy in fixes/
#
# The two sources in pbz-pipeline-cache/ are MacGameFix's own; they began as NotProton's
# experiments/fex-d3dmetal-bridge at 4c8b173 and have changed since (pbz-pipeline-cache/ORIGIN.md),
# so the build no longer matches that experiment's (389defc2..., played in PBZ on 2026-11-20).
# The ad-hoc universal file is what --out copies, for a test by hand. The copy in fixes/ is
# that file signed with Developer ID, a timestamp and the hardened runtime, as MacGameFix
# distributes Mach-O files; its code is unchanged, which the script checks.
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$HERE/pbz-pipeline-cache"
SIGN=0; COPY=""
while [ $# -gt 0 ]; do
  case "$1" in
    --sign) SIGN=1 ;;
    --out) [ $# -ge 2 ] || { echo "--out needs a file" >&2; exit 2; }
           case "$2" in /*) COPY="$2" ;; *) COPY="$PWD/$2" ;; esac; shift ;;
    *) echo "usage: $0 [--out FILE] [--sign]" >&2; exit 2 ;;
  esac
  shift
done
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cp "$SRC/rosetta_pipeline_cache.mm" "$SRC/pipeline_cache.mm" "$WORK/"
cd "$WORK"
mkdir build
/usr/bin/clang++ -arch x86_64 -arch arm64 -std=c++17 -dynamiclib -mmacosx-version-min=14.0 \
  -Wall -Wextra -Werror -I. rosetta_pipeline_cache.mm pipeline_cache.mm -framework Foundation -framework Metal \
  -install_name @rpath/notproton-rosetta-pipeline-cache.dylib -o build/notproton-rosetta-pipeline-cache.dylib
shasum -a 256 build/notproton-rosetta-pipeline-cache.dylib
if [ -n "$COPY" ]; then
  cp build/notproton-rosetta-pipeline-cache.dylib "$COPY"
  chmod 755 "$COPY"
  echo "ad-hoc build copied to $COPY"
fi
[ "$SIGN" = 1 ] || exit 0
ID="${MGVF_SIGN_ID:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)}"
[ -n "$ID" ] || { echo "no Developer ID Application identity" >&2; exit 1; }
OUT="$HERE/notproton-rosetta-pipeline-cache.dylib"
cp build/notproton-rosetta-pipeline-cache.dylib signed.dylib
/usr/bin/codesign -f -s "$ID" --timestamp --options runtime signed.dylib
for arch in x86_64 arm64; do
  cmp -s <(otool -arch "$arch" -t build/notproton-rosetta-pipeline-cache.dylib | sed 1d) \
         <(otool -arch "$arch" -t signed.dylib | sed 1d) \
    || { echo "signing changed the $arch code" >&2; exit 1; }
done
cp signed.dylib "$OUT"
chmod 755 "$OUT"
shasum -a 256 "$OUT"
