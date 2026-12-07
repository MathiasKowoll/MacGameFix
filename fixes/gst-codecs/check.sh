#!/bin/bash
# Checks the GStreamer plugins of fixes/ in CrossOver's own GStreamer, without Wine or a game.
#
#   fixes/gst-codecs/check.sh [<folder with the plugins>]   # default: fixes/
#
# For each architecture of the runner, and from each of the two places NotProton runs Wine
# from (build-gst-codecs.sh, 6), a small program (probe.c) loads the runner's GStreamer with
# GST_PLUGIN_PATH on the plugins' folder, as NotProton's row sets it, and plays two-second
# videos made here with ffmpeg:
#
#   VP9 + Opus          through decodebin, which is what winegstreamer uses
#   VP8 + Opus          through decodebin
#   10-bit VP9 + Opus 5.1   with vp9dec and opusdec named, so that ours are the ones that run
#   WMV2 + WMA v2, WMV1 + WMA v1 (ASF)   through decodebin, when libgstlibav is in the folder
#
# GST_CODECS_SAMPLES may name more files, separated by ':' (a game's own videos, for codecs
# ffmpeg cannot make: VC-1, WMV3, WMA Pro); each must play to the end with pictures and sound.
#
# It passes when every plugin is in the registry FROM THAT FOLDER and every run ends with all
# the pictures and sound of the file decoded. It first shows what the runner does alone, so the
# need is seen and not assumed. x86_64 runs under Rosetta, as a game on a Rosetta tool does.
#
# It needs what build-gst-codecs.sh needs (the runner, GST_CODECS_RUNNER; GLib's headers,
# GST_CODECS_GLIB; GStreamer's headers, taken from the build folder build-gst-codecs.sh left,
# or GST_CODECS_HEADERS) and an ffmpeg with libvpx and libopus (Homebrew's has them). The
# registry it makes is its own (a folder under TMPDIR): the one games use is not touched.
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PLUGINS="$(cd "${1:-$HERE/..}" && pwd)"
SRC="${GST_CODECS_SRC:-$HOME/Development/sources/gst-codecs}"
RUNNER="${GST_CODECS_RUNNER:-$HOME/Library/Application Support/notproton/runners/crossover-27.0.0.41303-fex/CrossOver}"
GLIB="${GST_CODECS_GLIB:-/Library/Frameworks/GStreamer.framework/Versions/1.0}"
HEADERS="${GST_CODECS_HEADERS:-$(ls -d "$SRC"/build-*/host/include/gstreamer-1.0 2>/dev/null | head -1 || true)}"
die() { echo "error: $*" >&2; exit 1; }
[ -d "$HEADERS/gst" ] || die "no GStreamer headers: run build-gst-codecs.sh first, or set GST_CODECS_HEADERS"
command -v ffmpeg >/dev/null || die "ffmpeg not found (brew install ffmpeg)"
ls "$PLUGINS"/libgst*.dylib >/dev/null 2>&1 || die "no libgst*.dylib in $PLUGINS"

T="$(mktemp -d "${TMPDIR:-/tmp}/gst-codecs-check.XXXXXX")"; trap 'rm -rf "$T"' EXIT
# Only our plugins: fixes/ holds other libraries GStreamer would try, and say it could not load.
mkdir "$T/plugins"; names=""
for f in "$PLUGINS"/libgst*.dylib; do
  cp "$f" "$T/plugins/"; n="$(basename "$f" .dylib)"; names="$names ${n#libgst}"
done

src() { echo "-f lavfi -i testsrc2=size=640x360:rate=30 -f lavfi -i sine=frequency=440:sample_rate=48000 -t 2"; }
# shellcheck disable=SC2046
{ ffmpeg -hide_banner -loglevel error -y $(src) -c:v libvpx-vp9 -b:v 500k -c:a libopus -ac 2 "$T/vp9-opus.webm"
  ffmpeg -hide_banner -loglevel error -y $(src) -c:v libvpx -b:v 500k -c:a libopus -ac 2 "$T/vp8-opus.webm"
  ffmpeg -hide_banner -loglevel error -y $(src) -c:v libvpx-vp9 -pix_fmt yuv420p10le -b:v 500k -c:a libopus -ac 6 -mapping_family 1 "$T/vp9-10bit-opus51.webm"
} || die "ffmpeg could not make the test videos (it needs libvpx and libopus)"
wm=""
if [ -f "$T/plugins/libgstlibav.dylib" ]; then
  # shellcheck disable=SC2046
  { ffmpeg -hide_banner -loglevel error -y $(src) -c:v wmv2 -b:v 1M -c:a wmav2 -ac 2 -f asf "$T/wmv2-wmav2.wmv"
    ffmpeg -hide_banner -loglevel error -y $(src) -c:v wmv1 -b:v 1M -c:a wmav1 -ac 2 -f asf "$T/wmv1-wmav1.wmv"
  } || die "ffmpeg could not make the Windows Media test videos"
  wm="wmv2-wmav2.wmv wmv1-wmav1.wmv"
fi
while IFS= read -r f; do
  [ -n "$f" ] || continue; [ -f "$f" ] || die "no sample $f"
  n="sample-$(basename "$f" | tr ' ' _)"; ln -s "$f" "$T/$n"; wm="$wm $n"
done < <(printf '%s\n' "${GST_CODECS_SAMPLES:-}" | tr ':' '\n')

bin() { echo "filesrc location=$T/$1 ! decodebin name=d  d. ! queue ! video/x-raw ! fakesink name=v signal-handoffs=true  d. ! queue ! audio/x-raw ! fakesink name=a signal-handoffs=true"; }
named() { echo "filesrc location=$T/$1 ! matroskademux name=d  d. ! queue ! $2 ! fakesink name=v signal-handoffs=true  d. ! queue ! $3 ! fakesink name=a signal-handoffs=true"; }

failed=0
for pair in "arm64 aarch64" "x86_64 x86_64"; do
  a="${pair% *}"; d="${pair#* }"
  [ -f "$RUNNER/lib/$d/libgstreamer-1.0.0.dylib" ] || { echo "$a: the runner has no lib/$d: not checked"; continue; }
  # What brings GStreamer in, named and found as winegstreamer.so does it: @rpath, its own rpath.
  echo 'void mgf_gst_shim(void) {}' > "$T/shim.c"
  /usr/bin/clang -arch "$a" -dynamiclib -o "$T/shim-$a.dylib" "$T/shim.c" "$RUNNER/lib/$d/libgstreamer-1.0.0.dylib" \
    "$RUNNER/lib/$d/libgobject-2.0.0.dylib" "$RUNNER/lib/$d/libglib-2.0.0.dylib" -Wl,-rpath,"$RUNNER/lib/$d"
  for l in libgstreamer-1.0.0 libgobject-2.0.0 libglib-2.0.0; do
    install_name_tool -change "/opt/cxoffice/lib/$d/$l.dylib" "@rpath/$l.dylib" "$T/shim-$a.dylib" 2>/dev/null
  done
  /usr/bin/codesign -f -s - "$T/shim-$a.dylib" 2>/dev/null
  /usr/bin/clang -arch "$a" -O1 -w -o "$T/probe-$a" "$HERE/probe.c" -I"$HEADERS" -I"$GLIB/include/glib-2.0" \
    -I"$GLIB/lib/glib-2.0/include" -undefined dynamic_lookup
  # The runner's layout, with its libraries where the rpaths look for them.
  mkdir -p "$T/r/lib/wine/$d-unix/wine.app/Contents/MacOS"; ln -sfn "$RUNNER/lib/$d" "$T/r/lib/$d"
  cp "$T/probe-$a" "$T/r/lib/wine/$d-unix/wine"; cp "$T/probe-$a" "$T/r/lib/wine/$d-unix/wine.app/Contents/MacOS/wine"

  run() {  # <program> <plugin path> <pipeline> [<seconds to wait>]: the probe's lines
    rm -f "$T/registry.bin"
    env -i HOME="$HOME" MGF_PROBE_WAIT="${4:-60}" GST_REGISTRY="$T/registry.bin" GST_PLUGIN_PATH="$2" GST_PLUGIN_SYSTEM_PATH="$RUNNER/lib/$d/gstreamer-1.0" \
      "$1" "$T/shim-$a.dylib" "$3" $names 2>&1 || true
  }
  echo "$a, the runner alone:"
  for f in vp9-opus.webm vp8-opus.webm $wm; do
    lacks="$(run "$T/r/lib/wine/$d-unix/wine" "" "$(bin "$f")" 5 | /usr/bin/grep '^no decoder for' | sort -u | sed 's/^no decoder for: //' | tr '\n' ',' | sed 's/,$//; s/,/, /g')"
    echo "  $f: ${lacks:+no }${lacks:-every decoder it needs is there}"
  done
  for exe in "lib/wine/$d-unix/wine" "lib/wine/$d-unix/wine.app/Contents/MacOS/wine"; do
    # <file>|<pipeline>|<buffers expected>: Opus makes 101 buffers of 20 ms; WMA's packets are
    # not of one size, and a game's own video is of any length, so there only some must come.
    cases=("vp9-opus.webm|$(bin vp9-opus.webm)|^buffers: video 60, audio 10[01]$"
           "vp8-opus.webm|$(bin vp8-opus.webm)|^buffers: video 60, audio 10[01]$"
           "vp9-10bit-opus51.webm|$(named vp9-10bit-opus51.webm vp9dec opusdec)|^buffers: video 60, audio 10[01]$")
    for f in $wm; do
      case "$f" in sample-*) want='^buffers: video [1-9][0-9]*, audio [1-9][0-9]*$' ;; *) want='^buffers: video 60, audio [1-9][0-9]*$' ;; esac
      cases+=("$f|$(bin "$f")|$want")
    done
    for t in "${cases[@]}"; do
      want="${t##*|}"; t="${t%|*}"
      out="$(run "$T/r/$exe" "$T/plugins" "${t#*|}" 600)"; ok=yes
      for n in $names; do echo "$out" | /usr/bin/grep -q "^plugin $n: $T/plugins/" || ok="plugin $n did not load from the folder"; done
      echo "$out" | /usr/bin/grep -q '^end of stream' || ok="did not play to the end"
      echo "$out" | /usr/bin/grep -q "$want" || [ "$ok" != yes ] || ok="not every picture or sound buffer came out"
      if [ "$ok" = yes ]; then echo "  ok    $a $exe: ${t%%|*} $(echo "$out" | /usr/bin/grep '^buffers')"
      else echo "  FAIL  $a $exe: ${t%%|*}: $ok"; echo "$out" | sed 's/^/        /' | cut -c1-300; failed=$((failed + 1)); fi
    done
  done
done
[ "$failed" = 0 ] || { echo "$failed failed"; exit 1; }
echo "all decoded"
