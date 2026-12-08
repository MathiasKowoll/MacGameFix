#!/bin/bash
# Builds the GStreamer plugins MacGameFix carries for decoders CrossOver does not ship:
#
#   libgstopus.dylib   GStreamer's Opus plugin (gst-plugins-base, ext/opus) over a static libopus
#   libgstvpx.dylib    GStreamer's VP8/VP9 plugin (gst-plugins-good, ext/vpx) over a static libvpx,
#                      decoders only
#   libgstlibav.dylib  GStreamer's FFmpeg plugin (gst-libav) over a static FFmpeg that carries the
#                      Windows Media decoders alone: VC-1, WMV 1/2/3, WMA 1/2, WMA Pro, WMA
#                      Lossless and WMA Voice. FFmpeg is configured LGPL (no --enable-gpl and no
#                      --enable-nonfree), with every other component off: no encoder, demuxer,
#                      muxer, protocol, device or filter, so GStreamer's own ASF reader and
#                      Wine's media pipeline do the rest, and no decoder CrossOver already has
#                      (H.264, VP9, AAC) is offered twice.
#
#   build-gst-codecs.sh [<out folder>]   # default: beside this script
#
# Both are universal (arm64 and x86_64): a game on a Rosetta tool runs the x86_64 GStreamer,
# one on the FEX tool the arm64 one. NotProton's row points GStreamer at the folder MacGameFix
# puts them in (app/NotProtonPlugins.swift, Codecs). What they are for, what is known to work
# and how to add a decoder: fixes/gst-codecs/README.md.
#
# HOW, AND WHY THIS WAY
#
# 1. The sources are fetched once into ~/Development/sources/gst-codecs (GST_CODECS_SRC) and
#    checked against the sha256 below before anything is built from them. None is in this
#    repository.
# 2. Each decoder's library is built static, once for each architecture.
# 3. GStreamer's core and base libraries are built for this Mac alone, into a prefix that is
#    never shipped: it gives meson the headers and pkg-config files a plugin's own build asks
#    for. The plugin is then configured there, by GStreamer's own meson files, so its sources,
#    defines and warnings are GStreamer's and not a list kept here.
# 4. The plugin's compile commands are read back from meson (compile_commands.json) and run
#    again for each architecture, and each architecture is LINKED AGAINST THE RUNNER'S OWN
#    GStreamer and GLib libraries. That link is the check that matters: a symbol the runner's
#    libraries do not have fails here, at build time, and not in a game. (It caught
#    g_once_init_enter_pointer: GLib 2.80's, which GStreamer's macros use when the headers are
#    that new; the runner has GLib 2.78.)
# 5. The dependencies are then named as CrossOver's own plugins name them (@rpath/...), only
#    the two symbols GStreamer looks a plugin up by are exported, and the two architectures
#    are joined.
# 6. @rpath has to lead somewhere. CrossOver's plugins sit in the runner (lib/<arch>/
#    gstreamer-1.0) and say "@loader_path/../"; ours sit in NotProton's plugins folder, which
#    is nowhere near a runner, and GStreamer's own libraries carry no rpath at all. So each
#    plugin says where the runner's libraries are from the program that runs, the two places
#    NotProton runs Wine from:
#      lib/wine/<arch>-unix/wine                          @executable_path/../../<arch>
#      lib/wine/<arch>-unix/wine.app/Contents/MacOS/wine  @executable_path/../../../../../<arch>
#    (the second is the one games get; its own rpath, CodeWeavers' "@loader_path/../../../
#    lib/<arch>", points inside the bundle from there). These are the two rpaths NotProton's
#    creator put in his build. Without them: "Library not loaded: @rpath/libgstaudio-1.0.0.
#    dylib ... no LC_RPATH's found", and GStreamer goes on without the plugin, saying nothing
#    a player would see. fixes/gst-codecs/check.sh runs both places.
#
# NEEDS
#   - meson, ninja, pkg-config, nasm (libvpx's x86_64 assembly): Homebrew has them.
#   - A NotProton runner whose GStreamer is GSTVER, both architectures (GST_CODECS_RUNNER; the
#     default is CrossOver Preview 41303's FEX runner, which has lib/x86_64 and lib/aarch64).
#   - GLib headers NO NEWER than the runner's GLib, with their pkg-config files
#     (GST_CODECS_GLIB). The default is the official GStreamer.framework (1.24.13 carries GLib
#     2.74.4); Homebrew's GLib is too new, see 4.
#
# The build folder's path is kept out of the result (-ffile-prefix-map), so the same sources
# and compiler give the same code wherever they are built; the line "code" printed at the end
# is a sha256 of each architecture's code and strings, which a signature does not change.
# Another Xcode gives other code, so check-builds.sh does not build these again: it checks the
# files in fixes/ against the sha256 fixes/gst-codecs-LICENCES.md records, as it does for the
# other files built from sources outside this repository. That file, which the app carries
# and puts beside the plugins, also holds the decoders' licences.
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${1:-$HERE}"
SRC="${GST_CODECS_SRC:-$HOME/Development/sources/gst-codecs}"
RUNNER="${GST_CODECS_RUNNER:-$HOME/Library/Application Support/notproton/runners/crossover-27.0.0.41303-fex/CrossOver}"
GLIB="${GST_CODECS_GLIB:-/Library/Frameworks/GStreamer.framework/Versions/1.0}"
MINOS=14.0   # what CrossOver's own GStreamer plugins are built for

GSTVER=1.28.4
OPUSVER=1.5.2
VPXVER=1.15.2
FFVER=8.1.4
# FFmpeg's decoders in libgstlibav, and its parser for VC-1's elementary stream.
FFDECODERS="vc1,wmv1,wmv2,wmv3,wmav1,wmav2,wmapro,wmalossless,wmavoice"
FFPARSERS="vc1"
# name | url | sha256. GStreamer's and Opus's are the ones their sites publish beside the
# archives; libvpx publishes none for GitHub's archive of the tag, so that one is the hash of
# the file fetched on 2026-12-06.
SOURCES="
gstreamer-$GSTVER.tar.xz|https://gstreamer.freedesktop.org/src/gstreamer/gstreamer-$GSTVER.tar.xz|f5adc7e8f448c10260b3b25aa101c9d540674c8d9a54c2b77a86d04f2b3b50dd
gst-plugins-base-$GSTVER.tar.xz|https://gstreamer.freedesktop.org/src/gst-plugins-base/gst-plugins-base-$GSTVER.tar.xz|a898afd5766172b0049e6781558e0689098bf87b9d82b846c652e571c01d60d8
gst-plugins-good-$GSTVER.tar.xz|https://gstreamer.freedesktop.org/src/gst-plugins-good/gst-plugins-good-$GSTVER.tar.xz|c825ea737c59cea0e4a0c41da2388045ff5dd32d162220ac93a7a82ee4a04e61
opus-$OPUSVER.tar.gz|https://downloads.xiph.org/releases/opus/opus-$OPUSVER.tar.gz|65c1d2f78b9f2fb20082c38cbe47c951ad5839345876e46941612ee87f9a7ce1
libvpx-$VPXVER.tar.gz|https://github.com/webmproject/libvpx/archive/refs/tags/v$VPXVER.tar.gz|26fcd3db88045dee380e581862a6ef106f49b74b6396ee95c2993a260b4636aa
gst-libav-$GSTVER.tar.xz|https://gstreamer.freedesktop.org/src/gst-libav/gst-libav-$GSTVER.tar.xz|bd17a5df2874a7a58bcbaf7b940223379ad9613624db8ead783db03e74bb904b
ffmpeg-$FFVER.tar.xz|https://ffmpeg.org/releases/ffmpeg-$FFVER.tar.xz|8155bdaf6640bfcec206d543a152832d1737a225eb64edf7d9e4f912f0f04bac
"
# The plugins: name | source tree | meson option that enables it ("-" where the tree is the
# plugin and has none) | its object folder in the build | the pkg-config name of the decoder's
# library | the static libraries to link, in link order.
PLUGINS="
opus|gst-plugins-base-$GSTVER|opus|ext/opus/libgstopus.dylib.p|opus|libopus.a
vpx|gst-plugins-good-$GSTVER|vpx|ext/vpx/libgstvpx.dylib.p|vpx|libvpx.a
libav|gst-libav-$GSTVER|-|ext/libav/libgstlibav.dylib.p|libavcodec|libavfilter.a libavformat.a libavcodec.a libavutil.a
"

say() { printf '%s\n' "$*" >&2; }
die() { say "error: $*"; exit 1; }
for tool in meson ninja pkg-config nasm; do command -v "$tool" >/dev/null || die "$tool not found (brew install $tool)"; done
for a in x86_64 aarch64; do
  [ -f "$RUNNER/lib/$a/libgstreamer-1.0.0.dylib" ] || die "no lib/$a/libgstreamer-1.0.0.dylib in $RUNNER; set GST_CODECS_RUNNER"
done
# -c and not -q: grep must read strings' output to its end, or pipefail fails the pair
[ "$(strings -a "$RUNNER/lib/x86_64/libgstreamer-1.0.0.dylib" | /usr/bin/grep -cx "$GSTVER")" != 0 ] \
  || die "the runner's GStreamer is not $GSTVER: these plugins are built for the version they load into"
[ -f "$GLIB/lib/pkgconfig/glib-2.0.pc" ] || die "no GLib pkg-config files in $GLIB/lib/pkgconfig; set GST_CODECS_GLIB"

# gstreamer.freedesktop.org sent one megabyte of a file and then nothing more, time after time
# (2026-12-06, on a slow connection), and past four megabytes not even that, so an archive is
# asked for in ranges of a quarter megabyte and put together.
fetch() {
  local url="$1" out="$2" len="" have end fails=0 try
  for try in 1 2 3 4 5 6; do
    len="$(curl -sIL --max-time 30 "$url" | /usr/bin/awk 'tolower($1)=="content-length:" {n=$2+0} END {print n}')"
    [ -n "$len" ] && [ "$len" -gt 0 ] && break
  done
  if [ -z "$len" ] || [ "$len" -le 0 ]; then curl -fsSL --max-time 600 -o "$out" "$url"; return; fi   # no length to cut by: whole
  [ -f "$out.part" ] || : > "$out.part"
  while :; do
    have="$(stat -f %z "$out.part")"; [ "$have" -ge "$len" ] && break
    end=$((have + 262143)); [ "$end" -ge "$len" ] && end=$((len - 1))
    if curl -fsSL --max-time 25 -r "$have-$end" "$url" > "$out.chunk" 2>/dev/null \
       && [ "$(stat -f %z "$out.chunk")" = "$((end - have + 1))" ]; then
      cat "$out.chunk" >> "$out.part"; fails=0
    else
      fails=$((fails + 1)); [ "$fails" -lt 12 ] || { rm -f "$out.chunk"; return 1; }
    fi
  done
  rm -f "$out.chunk"; mv "$out.part" "$out"
}

mkdir -p "$SRC" "$OUT"
printf '%s\n' "$SOURCES" | while IFS='|' read -r name url sha; do
  [ -n "$name" ] || continue
  [ -f "$SRC/$name" ] || { say "fetching $name"; fetch "$url" "$SRC/$name" || die "could not fetch $url"; }
  echo "$sha  $SRC/$name" | shasum -a 256 -c - >/dev/null 2>&1 || die "$SRC/$name does not match its sha256"
done

# Everything built is under a folder named for the versions and for this script, so a change
# to either builds afresh instead of linking something stale.
W="$SRC/build-$GSTVER-$(shasum "$0" | cut -c1-8)"
if [ ! -f "$W/unpacked" ]; then
  rm -rf "$W"; mkdir -p "$W"
  printf '%s\n' "$SOURCES" | while IFS='|' read -r name url sha; do
    [ -n "$name" ] || continue
    tar xf "$SRC/$name" -C "$W"
  done
  : > "$W/unpacked"
fi
# The build folder's own path is kept out of what is compiled (assertion and log messages
# carry file names), so the folder's name does not change the result.
MAP="-ffile-prefix-map=$W=/gst-codecs"
CFLAGS_ARCH() { printf -- '-arch %s -O2 -mmacosx-version-min=%s %s' "$1" "$MINOS" "$MAP"; }

# 2. The decoders' libraries, static, for each architecture, into $W/<arch>.
for a in arm64 x86_64; do
  h="$a"; [ "$a" = arm64 ] && h=aarch64
  if [ ! -f "$W/$a/lib/libopus.a" ]; then
    say "libopus $OPUSVER, $a"
    rm -rf "$W/b-opus-$a"; mkdir -p "$W/b-opus-$a"
    ( cd "$W/b-opus-$a"
      "$W/opus-$OPUSVER/configure" --host="$h-apple-darwin" --prefix="$W/$a" --disable-shared --enable-static \
        --with-pic --disable-doc --disable-extra-programs CC=/usr/bin/clang CFLAGS="$(CFLAGS_ARCH "$a")" > configure.log 2>&1
      make -j"$(sysctl -n hw.ncpu)" > make.log 2>&1
      make install > install.log 2>&1 ) || die "libopus did not build for $a: $W/b-opus-$a/*.log"
  fi
  if [ ! -f "$W/$a/lib/libvpx.a" ]; then
    say "libvpx $VPXVER, $a"
    rm -rf "$W/b-vpx-$a"; mkdir -p "$W/b-vpx-$a"
    # Decoders only. High bit depth is on so a 10-bit VP9 video decodes instead of failing.
    ( cd "$W/b-vpx-$a"
      "$W/libvpx-$VPXVER/configure" --target="$a-darwin23-gcc" --prefix="$W/$a" --enable-static --disable-shared \
        --enable-pic --disable-examples --disable-tools --disable-docs --disable-unit-tests \
        --disable-vp8-encoder --disable-vp9-encoder --enable-vp9-highbitdepth \
        --extra-cflags="-mmacosx-version-min=$MINOS $MAP" > configure.log 2>&1
      make -j"$(sysctl -n hw.ncpu)" > make.log 2>&1
      make install > install.log 2>&1 ) || die "libvpx did not build for $a: $W/b-vpx-$a/*.log"
  fi
  if [ ! -f "$W/$a/lib/libavcodec.a" ]; then
    say "FFmpeg $FFVER (Windows Media decoders), $a"
    rm -rf "$W/b-ffmpeg-$a"; mkdir -p "$W/b-ffmpeg-$a"
    # libavfilter and libavformat are only there because gst-libav links them (its deinterlacer
    # and its muxers and demuxers); with every filter, demuxer and muxer off they add nothing a
    # game can reach. x86_64 keeps FFmpeg's assembly (nasm), arm64 its NEON code.
    ( cd "$W/b-ffmpeg-$a"
      "$W/ffmpeg-$FFVER/configure" --prefix="$W/$a" --enable-cross-compile --arch="$a" --target-os=darwin \
        --cc="/usr/bin/clang -arch $a" --extra-cflags="-mmacosx-version-min=$MINOS $MAP" \
        --extra-ldflags="-arch $a -mmacosx-version-min=$MINOS" \
        --enable-static --disable-shared --enable-pic --disable-debug --disable-doc --disable-programs \
        --disable-autodetect --disable-network --disable-everything \
        --disable-avdevice --disable-swscale --disable-swresample \
        --enable-decoder="$FFDECODERS" --enable-parser="$FFPARSERS" > configure.log 2>&1
      make -j"$(sysctl -n hw.ncpu)" > make.log 2>&1
      make install > install.log 2>&1 ) || die "FFmpeg did not build for $a: $W/b-ffmpeg-$a/*.log"
  fi
done

# 3. GStreamer's core and base libraries for this Mac, for their headers and pkg-config files.
# pkg-config sees that prefix, this Mac's decoders and the old GLib, and nothing of Homebrew's.
export PKG_CONFIG_LIBDIR="$W/host/lib/pkgconfig:$W/arm64/lib/pkgconfig:$GLIB/lib/pkgconfig"
unset PKG_CONFIG_PATH
export CC=/usr/bin/clang
COMMON=(--prefix="$W/host" --libdir=lib --buildtype=release -Dauto_features=disabled)
# What is switched off wherever a tree has it. Each tree has its own options (plugins-good has
# no "tools") and meson refuses a name it does not know, so only the ones a tree has are passed.
OFF="tools=disabled examples=disabled tests=disabled introspection=disabled nls=disabled doc=disabled orc=disabled"
off_for() {  # <tree> [more option=value]: the -D options that tree knows
  local tree="$1" f o; shift
  f="$W/$tree/meson.options"; [ -f "$f" ] || f="$W/$tree/meson_options.txt"
  for o in $OFF "$@"; do
    if /usr/bin/grep -q "^option('${o%%=*}'" "$f"; then printf -- '-D%s ' "$o"; fi
  done
}
if [ ! -f "$W/host/lib/pkgconfig/gstreamer-1.0.pc" ]; then
  say "GStreamer $GSTVER core, for its headers"
  # gst_parse needs a bison newer than macOS's, and nothing here parses a pipeline.
  # shellcheck disable=SC2046
  meson setup "$W/b-core" "$W/gstreamer-$GSTVER" "${COMMON[@]}" $(off_for "gstreamer-$GSTVER" gst_parse=false \
      benchmarks=disabled check=disabled coretracers=disabled ptp-helper=disabled bash-completion=disabled \
      libunwind=disabled libdw=disabled) > "$W/core.log" 2>&1 \
    && meson compile -C "$W/b-core" >> "$W/core.log" 2>&1 \
    && meson install -C "$W/b-core" >> "$W/core.log" 2>&1 || die "GStreamer's core did not build: $W/core.log"
fi

# The trees are configured with their plugins of the table enabled; base is installed, good
# needs its libraries' headers.
tree_options() { printf '%s\n' "$PLUGINS" | /usr/bin/awk -F'|' -v t="$1" '$2==t && $3!="-" { printf "-D%s=enabled ", $3 }'; }
build_tree() {  # <tree> <build folder> <install: yes|no> [more option=value to switch off]
  local tree="$1" b="$2" install="$3"; shift 3
  [ -f "$b/built" ] && return 0
  say "$tree, with: $(tree_options "$tree")"
  rm -rf "$b"
  # shellcheck disable=SC2046
  meson setup "$b" "$W/$tree" "${COMMON[@]}" $(off_for "$tree" "$@") $(tree_options "$tree") > "$b.log" 2>&1 \
    && meson compile -C "$b" >> "$b.log" 2>&1 || die "$tree did not build: $b.log"
  if [ "$install" = yes ]; then meson install -C "$b" >> "$b.log" 2>&1 || die "$tree did not install: $b.log"; fi
  : > "$b/built"
}
build_tree "gst-plugins-base-$GSTVER" "$W/b-gst-plugins-base-$GSTVER" yes gl=disabled
build_tree "gst-plugins-good-$GSTVER" "$W/b-gst-plugins-good-$GSTVER" no
build_tree "gst-libav-$GSTVER" "$W/b-gst-libav-$GSTVER" no

# 4 to 6. Each plugin, for each architecture, from meson's own commands.
code_of() {  # a sha256 of both architectures' code and strings: what a signature leaves alone
  local a
  for a in x86_64 arm64; do
    /usr/bin/otool -arch "$a" -t "$1" | tail -n +2
    /usr/bin/otool -arch "$a" -s __TEXT __cstring "$1" | tail -n +2
  done | /usr/bin/shasum -a 256 | cut -d' ' -f1
}
libs_of() {  # the runner's GStreamer and GLib libraries of one architecture; unused ones are dropped at link
  local d="$RUNNER/lib/$1" l
  for l in "$d"/libgst*-1.0.0.dylib "$d/libglib-2.0.0.dylib" "$d/libgobject-2.0.0.dylib" "$d/libgmodule-2.0.0.dylib" "$d/libgio-2.0.0.dylib"; do
    [ -f "$l" ] && printf '%s\n' "$l"
  done
}
printf '%s\n' "$PLUGINS" | while IFS='|' read -r name tree option objdir pc archive; do
  [ -n "$name" ] || continue
  b="$W/b-$tree"
  printf '_gst_plugin_%s_get_desc\n_gst_plugin_%s_register\n' "$name" "$name" > "$W/$name.exp"
  slices=()
  for a in arm64 x86_64; do
    d="$a"; [ "$a" = arm64 ] && d=aarch64
    o="$W/o-$name-$a"; rm -rf "$o"; mkdir -p "$o"
    /usr/bin/python3 - "$b" "$objdir" "$a" "$o" "$W/arm64" "$W/$a" "$MINOS" "$MAP" <<'PY' || die "$name did not compile for $a"
import json, os, shlex, subprocess, sys
build, target, arch, out, host_prefix, arch_prefix, minos, prefix_map = sys.argv[1:9]
for c in json.load(open(os.path.join(build, 'compile_commands.json'))):
    if (target + '/') not in c['output']:
        continue
    args, res, skip = shlex.split(c['command']), [], False
    for a in args:
        if skip:
            skip = False
        elif a in ('-MQ', '-MF'):
            skip = True                      # the dependency file and its target: not wanted
        elif a == '-MD':
            pass
        elif a == '-o':
            res += ['-o', os.path.join(out, os.path.basename(c['output']))]
            skip = True
        else:
            res.append(a.replace(host_prefix, arch_prefix))   # this architecture's decoder headers
    # meson's command starts with the compiler, behind ccache where that is installed
    first = next(i for i, a in enumerate(res) if a.startswith('-'))
    res = ['/usr/bin/clang', '-arch', arch, '-mmacosx-version-min=' + minos, prefix_map] + res[first:]
    r = subprocess.run(res, cwd=c['directory'], capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit('failed: ' + os.path.basename(c['file']) + '\n' + r.stderr[-3000:])
PY
    ls "$o"/*.o >/dev/null 2>&1 || die "meson has no objects under $objdir in $b: is the plugin enabled?"
    libs=(); while IFS= read -r l; do libs+=("$l"); done < <(libs_of "$d")
    /usr/bin/clang -arch "$a" -mmacosx-version-min="$MINOS" -dynamiclib -install_name "@rpath/libgst$name.dylib" \
      -o "$W/libgst$name-$a.dylib" "$o"/*.o $(for x in $archive; do printf '%s ' "$W/$a/lib/$x"; done) "${libs[@]}" \
      -Wl,-dead_strip -Wl,-dead_strip_dylibs -Wl,-exported_symbols_list,"$W/$name.exp" \
      -Wl,-rpath,"@executable_path/../../$d" -Wl,-rpath,"@executable_path/../../../../../$d" \
      -Wl,-headerpad_max_install_names 2> "$W/link-$name-$a.log" \
      || { cat "$W/link-$name-$a.log" >&2; die "$name did not link against the runner's libraries for $a"; }
    # nasm's objects (libvpx's x86_64 assembly) name no platform, and the linker says so once
    # for each of them; anything else it says is shown.
    /usr/bin/grep -v 'no platform load command found' "$W/link-$name-$a.log" >&2 || true
    # As CrossOver's own plugins name them: @rpath/<library>, not the path CrossOver was built at.
    otool -L "$W/libgst$name-$a.dylib" | /usr/bin/awk 'NR>2 && $1 ~ /^\/opt\/cxoffice\// {print $1}' | while IFS= read -r dep; do
      install_name_tool -change "$dep" "@rpath/${dep##*/}" "$W/libgst$name-$a.dylib"
    done
    slices+=("$W/libgst$name-$a.dylib")
  done
  lipo -create "${slices[@]}" -output "$OUT/libgst$name.dylib"
  /usr/bin/codesign -f -s - "$OUT/libgst$name.dylib" 2>/dev/null
  echo "built: $OUT/libgst$name.dylib"
  echo "  sha256 $(/usr/bin/shasum -a 256 "$OUT/libgst$name.dylib" | cut -d' ' -f1)   (changes when the file is signed)"
  echo "  code   $(code_of "$OUT/libgst$name.dylib")   (does not)"
done
