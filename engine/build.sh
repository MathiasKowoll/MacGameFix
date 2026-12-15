#!/bin/sh
# Build the Wine modules the DualSense patches touch, from the CrossOver sources a
# CrossOver build was made from.
#
#   ./build.sh <build id> <wine source dir> <patch series> [x86_64|arm64]
#   CROSSOVER="CrossOver Preview 20261006" \
#     ./build.sh 27.0.0.41069 ~/Development/sources-cx-20261006/sources/wine wine-11.17 arm64
#
# The build id is the CrossOver build's CFBundleVersion (27.0.0.41069), which is how the
# app and NotProton's runner folders name it.
#
# x86_64 (the default) is CrossOver's Intel side, run under Rosetta: it writes
# modules/<id>/x86_64-windows/{winebus.sys,mmdevapi.dll,hidclass.sys,setupapi.dll,xaudio2_9.dll,xinput*.dll} and
# x86_64-unix/{winebus.so,winecoreaudio.so,ntdll.so}. arm64 is the FEX side, where Wine runs
# natively: aarch64-windows/ the same PE files as ARM64X (arm64 and arm64ec in one
# file, as CrossOver ships them) and aarch64-unix/{winebus.so,winecoreaudio.so}, and
# aarch64-unix/ntdll.so when the series names its patches in NTDLL_ARM64 (build.conf).
# Most ntdll patches change what Rosetta shows a game, so the FEX side's ntdll.so is
# built from a tree of its own that has only those: .build/tree-<id>-ntdll-arm64.
# The six xinput DLLs are one source, dlls/xinput1_3.
# winebus.so is built with SDL, as CodeWeavers build theirs (it opens libSDL2 when it
# runs): SDL2's headers must be installed (brew install sdl2).
# modules/<id>/built-for.json lists every file built so far.
# MACGAMEFIX_CODESIGN_IDENTITY="Developer ID Application: …" signs the unix half with that
# identity; without it, it is signed ad hoc, and tools/sign-payload.sh signs it before
# it is committed.
# The copied tree, made again when its series changes, and the build directories go under
# .build/, which git ignores.
# winebus.sys, mmdevapi.dll, hidclass.sys, setupapi.dll, xaudio2_9.dll and xinput are PE (llvm-mingw); winecoreaudio.so is the unix half
# (Wine 11 has no PE winecoreaudio.drv: mmdevapi loads the unix library itself).
# PATCHES=none builds the same modules unpatched, to compare with CodeWeavers' own.
# VARIANT=audio-rate builds one file alone, the winecoreaudio.so of NotProton's "Audio at any
# output rate" row, and leaves modules/<id> as it is (see AUDIO_RATE below).
set -eu
[ $# -eq 3 ] || [ $# -eq 4 ] || { sed -n '5,10p' "$0"; exit 2; }
here="$(cd "$(dirname "$0")" && pwd)"
ID="$1"; SERIES="$here/patches/$3"; ARCH="${4:-x86_64}"
# A wrong argument here copies the wrong tree into .build: refuse it first.
case "$ID" in *[!0-9.]*|"") echo "not a CrossOver build id: '$ID'"; exit 2 ;; esac
[ -f "$2/configure" ] && [ -f "$2/VERSION" ] || { echo "not a Wine source tree: '$2'"; exit 2; }
SRC="$(cd "$2" && pwd)"
[ -d "$SERIES" ] || { echo "no patch series $SERIES"; exit 1; }
. "$SERIES/build.conf"
case "$ARCH" in
x86_64)
  HOST=x86_64-apple-darwin; ARCHS=x86_64; PE=x86_64-windows; UNIX=x86_64-unix ;;
arm64)
  [ -n "${RPATH2_ARM64:-}" ] || { echo "$3 has no arm64 (FEX) side"; exit 1; }
  HOST=aarch64-apple-darwin; ARCHS=aarch64,arm64ec; PE=aarch64-windows; UNIX=aarch64-unix
  RPATH2="$RPATH2_ARM64" ;;
*) echo "unknown architecture $ARCH"; exit 2 ;;
esac
suffix=""; [ "${PATCHES:-}" = none ] && suffix="-unpatched"
case "${VARIANT:-}" in
"") ;;
audio-rate)
  [ -z "$suffix" ] || { echo "VARIANT=audio-rate is built from its own patches: PATCHES=none does not go with it"; exit 2; }
  [ -n "${AUDIO_RATE:-}" ] || { echo "$3 names no patches in AUDIO_RATE (build.conf), so it has no audio-rate variant"; exit 1; } ;;
*) echo "unknown variant '$VARIANT'"; exit 2 ;;
esac
TREE="$here/.build/tree-$ID$suffix"   # a patched copy; the extracted sources stay pristine
BUILD="$here/.build/build-$ID$suffix-$ARCH"
if [ -n "$suffix" ]; then OUT="$here/.build/modules-$ID$suffix"; else OUT="$here/modules/$ID"; fi
# A build whose built-for.json names an ntdll_baseline keeps the Intel side's ntdll pair it
# holds (41073's: ntdll.so and ntdll.dll from the overlay in sources/, with FH6's exception
# dispatcher, which this series does not make). It is copied aside before anything here
# removes a module folder, is not built from the series, and is put back as it was.
BASELINE=""
[ -f "$OUT/built-for.json" ] && BASELINE="$(sed -n 's/.*"ntdll_baseline": "\(.*\)".*/\1/p' "$OUT/built-for.json")"
RETAIN="$here/.build/retained-$ID"
PAIR="x86_64-unix/ntdll.so x86_64-windows/ntdll.dll"
if [ -n "$BASELINE" ] && [ -z "$suffix" ] && [ -z "${VARIANT:-}" ]; then
  for f in $PAIR; do
    [ -f "$OUT/$f" ] || continue
    mkdir -p "$RETAIN/$(dirname "$f")" && cp -p "$OUT/$f" "$RETAIN/$f"
  done
  echo "==> keeping the Intel side's ntdll pair ($BASELINE); the series does not build it"
fi
LLVM_MINGW="${LLVM_MINGW:-$HOME/.local/cxge/toolchains/llvm-mingw}"
SDL2_INCLUDE="${SDL2_INCLUDE:-/opt/homebrew/include/SDL2}"
[ -f "$SDL2_INCLUDE/SDL.h" ] || { echo "SDL2's headers not found at $SDL2_INCLUDE (brew install sdl2, or set SDL2_INCLUDE)"; exit 1; }
[ -x "$LLVM_MINGW/bin/x86_64-w64-mingw32-clang" ] || { echo "llvm-mingw not found at $LLVM_MINGW (set LLVM_MINGW)"; exit 1; }
export PATH="$LLVM_MINGW/bin:/opt/homebrew/opt/bison/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export SDKROOT="$(xcrun --show-sdk-path)"
# The unix halves need Apple's clang (its compiler runtime); llvm-mingw only builds the PE halves.
# Wine's build system does not survive a space in its path.
case "$here" in *\ *) echo "no spaces in $here"; exit 1 ;; esac
MIN="-mmacosx-version-min=$MIN"
CPU="${HOST%%-*}"; [ "$CPU" = aarch64 ] && CPU=arm64

# A series whose CrossOver built ntdll.so with libunwind (UNWIND=yes in its build.conf,
# 26.3's: nm -u shows unw_*) is built with it too; the others without, as theirs.
# pipe2 is declared from macOS 27 only in its SDK and the minimum is older, so configure
# is told it is missing, as CodeWeavers' build is (no pipe2 in their ntdll.so).
UNWIND_FLAG=--without-unwind; [ "${UNWIND:-no}" = yes ] && UNWIND_FLAG=
configure() {  # <tree> <build directory> [more LDFLAGS]
  echo "==> configuring $ARCH in $(basename "$2") (log: $2/configure.log)"
  mkdir -p "$2"
  (cd "$2" && CC="/usr/bin/clang -arch $CPU -isysroot $SDKROOT $MIN" CXX="/usr/bin/clang++ -arch $CPU -isysroot $SDKROOT $MIN" \
    LDFLAGS="-isysroot $SDKROOT $MIN${3:+ $3}" "$1/configure" --host=$HOST --enable-archs=$ARCHS \
    --without-freetype --without-x --without-gstreamer --without-vulkan --without-opengl \
    --without-cups --without-dbus --without-fontconfig --without-gnutls --without-krb5 --without-gssapi \
    --without-opencl --without-pcap --without-usb --without-v4l2 --without-sane --without-capi \
    --without-gphoto --without-netapi --without-pulse --without-alsa --without-oss --without-udev \
    $UNWIND_FLAG --without-ffmpeg --without-inotify \
    SDL2_CFLAGS="-I$SDL2_INCLUDE -D_THREAD_SAFE" ac_cv_lib_soname_SDL2=libSDL2-2.0.0.dylib \
    ac_cv_func_pipe2=no \
    >"$2/configure.log" 2>&1) || { tail -20 "$2/configure.log"; exit 1; }
}

# The shape the engine's own unix files have: CrossOver's second rpath, and signed.
#
# Signed with MACGAMEFIX_CODESIGN_IDENTITY when it is set: a Developer ID with a secure
# timestamp, which notarising the app asks of every Mach-O in it, and the hardened
# runtime, which it asks of executables and MacGameFix puts on every Mach-O so that all
# are signed one way (tools/sign-payload.sh says why it is done here and not in the
# app). The identifier stays the one the ad hoc signature gives, as tools/sign-payload.sh
# keeps it. Without it, ad hoc as before, and tools/sign-payload.sh signs them before
# they are committed.
IDENTITY="${MACGAMEFIX_CODESIGN_IDENTITY:-}"
[ "$IDENTITY" != - ] || IDENTITY=""
say_signing() {  # <what is signed>
  if [ -n "$IDENTITY" ]; then
    echo "==> signing $1 with $IDENTITY, a secure timestamp and the hardened runtime"
  else
    echo "==> signing $1 ad hoc (MACGAMEFIX_CODESIGN_IDENTITY is not set): run tools/sign-payload.sh before committing them"
  fi
}
ship_unix() {  # <built file> <where it goes>
  cp "$1" "$2"
  strip -x "$2"
  install_name_tool -add_rpath "$RPATH2" "$2" 2>/dev/null
  codesign -f -s - "$2"
  if [ -n "$IDENTITY" ]; then
    ident="$(codesign -dv "$2" 2>&1 | sed -n 's/^Identifier=//p')"
    codesign -f -s "$IDENTITY" --timestamp --options runtime -i "$ident" "$2"
  fi
}

# AUDIO_RATE (build.conf) names the patches of NotProton's "Audio at any output rate" row:
# a winecoreaudio.so with those alone on CodeWeavers' sources, which the row lays over a copy
# of NotProton's runner for this build (fixes/notproton-plugins.json, a runner variant). The
# winecoreaudio.so in modules/<id> carries the controls' patches too (0002, 0005, 0012, 0042),
# which a game gets only with the DualSense controllers row, so this one is built from a tree
# of its own, as the FEX side's ntdll.so is: .build/tree-<id>-audio-rate, its patches' SHA-256
# in .series, made again with its build directories when they change. Only
# dlls/winecoreaudio.drv is built. The file goes to fixes/, flat, as the plugins catalog
# carries its files: fixes/mgf-winecoreaudio-<build number>-<x86_64|aarch64>.so.
if [ "${VARIANT:-}" = audio-rate ]; then
  ATREE="$here/.build/tree-$ID-audio-rate"; ABUILD="$here/.build/build-$ID-audio-rate-$ARCH"
  for p in $AUDIO_RATE; do [ -f "$SERIES/$p" ] || { echo "AUDIO_RATE names $p, which $(basename "$SERIES") does not have"; exit 1; }; done
  aseries="$(for p in $AUDIO_RATE; do cat "$SERIES/$p"; done | shasum -a 256 | cut -d' ' -f1)"
  if [ -d "$ATREE" ] && [ "$(cat "$ATREE/.series" 2>/dev/null)" != "$aseries" ]; then
    echo "==> $(basename "$ATREE") does not carry AUDIO_RATE as it is now: making it again"
    rm -rf "$ATREE" "$here/.build/build-$ID-audio-rate-x86_64" "$here/.build/build-$ID-audio-rate-arm64"
  fi
  if [ ! -d "$ATREE" ]; then
    echo "==> copying $SRC for the audio-rate variant"
    mkdir -p "$ATREE" && (cd "$SRC" && tar cf - .) | (cd "$ATREE" && tar xf -)
    for p in $AUDIO_RATE; do
      echo "==> applying $p"
      (cd "$ATREE" && patch -p1 --forward <"$SERIES/$p")
    done
    echo "$aseries" >"$ATREE/.series"
  fi
  [ -f "$ABUILD/Makefile" ] || configure "$ATREE" "$ABUILD"
  echo "==> building the audio-rate variant's winecoreaudio.so for $ARCH (log: $ABUILD/make.log)"
  (cd "$ABUILD" && make -j10 dlls/winecoreaudio.drv/all >"$ABUILD/make.log" 2>&1) || { tail -30 "$ABUILD/make.log"; exit 1; }
  side=x86_64; [ "$ARCH" = arm64 ] && side=aarch64
  FIXES="$here/../fixes"; mkdir -p "$FIXES"
  so="$(cd "$FIXES" && pwd)/mgf-winecoreaudio-${ID##*.}-$side.so"
  say_signing "$(basename "$so")"
  # Signed under its own name, so its identifier is the one the modules' winecoreaudio.so has.
  rm -rf "$ABUILD/ship" && mkdir -p "$ABUILD/ship"
  ship_unix "$ABUILD/dlls/winecoreaudio.drv/winecoreaudio.so" "$ABUILD/ship/winecoreaudio.so"
  cp "$ABUILD/ship/winecoreaudio.so" "$so.new" && mv -f "$so.new" "$so"
  echo "built: $so $(shasum -a 256 "$so" | cut -d' ' -f1)"
  exit 0
fi

# A patched tree carries the series it was made from in .series: the SHA-256 of its
# patches, in the order the loop below applies them. One with no .series or another one
# (a patch added, removed or changed since, a copy never finished, or a tree made before
# this check) is made again with every build directory of that id, whose objects came
# from it: building from it would write the old modules, and built-for.json would vouch
# for them. The other side's modules came from it too: they go, so that built-for.json
# lists only what this series built and that side is missing until it is built again.
# An unpatched tree is never patched.
if [ -z "$suffix" ]; then
  series="$(for p in "$SERIES"/*.patch; do [ -f "$p" ] && cat "$p"; done | shasum -a 256 | cut -d' ' -f1)"
  if [ -d "$TREE" ] && [ "$(cat "$TREE/.series" 2>/dev/null)" != "$series" ]; then
    echo "==> $(basename "$TREE") does not carry $(basename "$SERIES") as it is now: making it again; both sides of $ID build from scratch"
    rm -rf "$TREE" "$here/.build/build-$ID-x86_64" "$here/.build/build-$ID-arm64" \
      "$here/.build/build-$ID-x86_64-win32u" "$here/.build/build-$ID-arm64-win32u"
    for d in "$OUT"/*-windows "$OUT"/*-unix; do
      case "$d" in "$OUT/$PE"|"$OUT/$UNIX") continue ;; esac
      [ -d "$d" ] || continue
      rm -rf "$d"
      case "$d" in */aarch64-*) side=arm64 ;; *) side=x86_64 ;; esac
      echo "==> removed modules/$ID/$(basename "$d"), built from the old series: build the $side side again ($0 $ID $SRC $3 $side)"
    done
  fi
fi

if [ ! -d "$TREE" ]; then
  echo "==> copying $SRC"
  mkdir -p "$TREE" && (cd "$SRC" && tar cf - .) | (cd "$TREE" && tar xf -)
  if [ -z "$suffix" ]; then
    for p in "$SERIES"/*.patch; do
      [ -f "$p" ] || continue
      echo "==> applying $(basename "$p")"
      (cd "$TREE" && patch -p1 --forward <"$p")
    done
    echo "$series" >"$TREE/.series"
  fi
fi

NTDLL=""; [ "$ARCH" = x86_64 ] && [ -z "$BASELINE" ] && NTDLL=dlls/ntdll/all
# A series whose build.conf says NTDLL_DLL=yes ships the Intel side's ntdll.dll as well:
# its patches change the PE half too (FH6's exception dispatcher), and the two halves
# go together.
NTDLL_DLL_PE=""; [ -n "$NTDLL" ] && [ "${NTDLL_DLL:-}" = yes ] && NTDLL_DLL_PE="dlls/ntdll/$PE/ntdll.dll"
[ -f "$BUILD/Makefile" ] || configure "$TREE" "$BUILD"

echo "==> building $ARCH (log: $BUILD/make.log)"
XINPUT="xinput1_1 xinput1_2 xinput1_3 xinput1_4 xinput9_1_0 xinputuap"
# A series whose build.conf says PROTECTION_MODULES=yes also ships kernelbase.dll, user32.dll
# and win32u.so (wine-11.21's 0033-0035, for 2XKO's copy protection and the Riot Client).
# kernel32.dll goes with kernelbase.dll, under the same switch: what kernel32 exports of a
# function kernelbase has is a forward to it by name, so a function a patch adds to
# kernelbase reaches a program that asks KERNEL32.dll for it only with both (0041's
# FindPackagesByPackageFamily, which EA SPORTS FC 27's activation looks up there).
PROTECTION_PE=""; [ -z "$suffix" ] && [ "${PROTECTION_MODULES:-}" = yes ] && PROTECTION_PE="dlls/kernelbase/all dlls/kernel32/all dlls/user32/all"
# One that says WINDOW_MODULES=yes also ships dwrite.dll and directmanipulation.dll
# (wine-11.21's 0039 and 0040, for a program built on GPUI: its fonts and its window).
WINDOW_PE=""; [ -z "$suffix" ] && [ "${WINDOW_MODULES:-}" = yes ] && WINDOW_PE="dlls/dwrite/all dlls/directmanipulation/all"
(cd "$BUILD" && make -j10 dlls/winebus.sys/all dlls/mmdevapi/all dlls/winecoreaudio.drv/all dlls/hidclass.sys/all dlls/setupapi/all dlls/xaudio2_9/all \
  dlls/xinput1_1/all dlls/xinput1_2/all dlls/xinput1_3/all dlls/xinput1_4/all dlls/xinput9_1_0/all dlls/xinputuap/all $NTDLL $PROTECTION_PE $WINDOW_PE \
  >"$BUILD/make.log" 2>&1) \
  || { tail -30 "$BUILD/make.log"; exit 1; }

# win32u.so, built as CodeWeavers build theirs: with FreeType and Vulkan (MoltenVK), which it
# opens by name when it runs (libfreetype.6.dylib, libMoltenVK.dylib; CrossOver 26.3's opens
# libfreetype.dylib, a link to the same file, and FREETYPE_SONAME in its build.conf says so).
# The build directory above is configured without them, for the modules it makes, so win32u
# gets one of its own from the same tree. FreeType's headers are the CrossOver sources' own,
# beside Wine's; the two libraries are only for configure's link tests, from a CrossOver of
# this build (CROSSOVER_LIB, its CrossOver/lib folder, or CrossOver/lib64 for 26.3, which
# keeps its libraries there; a NotProton runner of this build by default), copied to a path
# without spaces, which Wine's build system does not survive.
WIN32U_SO=""
if [ -n "$PROTECTION_PE" ]; then
  LIBSIDE=x86_64; [ "$CPU" = arm64 ] && LIBSIDE=aarch64
  FREETYPE_SONAME="${FREETYPE_SONAME:-libfreetype.6.dylib}"
  CXLIB="${CROSSOVER_LIB:-}"
  if [ -z "$CXLIB" ]; then
    for r in "$HOME/Library/Application Support/notproton/runners/crossover-$ID-fex" "$HOME/Library/Application Support/notproton/runners/crossover-$ID"; do
      [ -d "$r/CrossOver/lib/$LIBSIDE" ] && { CXLIB="$r/CrossOver/lib"; break; }
      [ "$LIBSIDE" = x86_64 ] && [ -f "$r/CrossOver/lib64/libfreetype.6.dylib" ] && { CXLIB="$r/CrossOver/lib64"; break; }
    done
  fi
  # The side's own folder (lib/x86_64), or lib64 itself, which holds the Intel side's.
  CXSIDE="$CXLIB/$LIBSIDE"; [ -d "$CXSIDE" ] || CXSIDE="$CXLIB"
  # FREETYPE_INCLUDE when the Wine tree was extracted without its FreeType beside it.
  FT_INCLUDE="${FREETYPE_INCLUDE:-$(dirname "$SRC")/freetype/include}"
  [ -f "$CXSIDE/libfreetype.6.dylib" ] && [ -f "$CXSIDE/libMoltenVK.dylib" ] \
    || { echo "no libfreetype.6.dylib and libMoltenVK.dylib of CrossOver $ID for $LIBSIDE (set CROSSOVER_LIB to its CrossOver/lib, or lib64)"; exit 1; }
  [ -f "$FT_INCLUDE/ft2build.h" ] || { echo "FreeType's headers are not at $FT_INCLUDE"; exit 1; }
  WLIBS="$here/.build/libs-$ID-$LIBSIDE"; WBUILD="$here/.build/build-$ID-$ARCH-win32u"
  mkdir -p "$WLIBS"
  cp "$CXSIDE/libfreetype.6.dylib" "$CXSIDE/libMoltenVK.dylib" "$WLIBS/"
  ln -sf libfreetype.6.dylib "$WLIBS/libfreetype.dylib"
  if [ ! -f "$WBUILD/Makefile" ]; then
    echo "==> configuring $ARCH for win32u.so in $(basename "$WBUILD") (log: $WBUILD/configure.log)"
    mkdir -p "$WBUILD"
    (cd "$WBUILD" && CC="/usr/bin/clang -arch $CPU -isysroot $SDKROOT $MIN" CXX="/usr/bin/clang++ -arch $CPU -isysroot $SDKROOT $MIN" \
      LDFLAGS="-isysroot $SDKROOT $MIN -L$WLIBS" "$TREE/configure" --host=$HOST --enable-archs=$ARCHS \
      --with-freetype --with-vulkan --without-x --without-gstreamer --without-opengl \
      --without-cups --without-dbus --without-fontconfig --without-gnutls --without-krb5 --without-gssapi \
      --without-opencl --without-pcap --without-usb --without-v4l2 --without-sane --without-capi \
      --without-gphoto --without-netapi --without-pulse --without-alsa --without-oss --without-udev \
      $UNWIND_FLAG --without-ffmpeg --without-inotify \
      FREETYPE_CFLAGS="-I$FT_INCLUDE" FREETYPE_LIBS="-L$WLIBS -lfreetype" ac_cv_lib_soname_freetype="$FREETYPE_SONAME" \
      SDL2_CFLAGS="-I$SDL2_INCLUDE -D_THREAD_SAFE" ac_cv_lib_soname_SDL2=libSDL2-2.0.0.dylib \
      ac_cv_func_pipe2=no \
      >"$WBUILD/configure.log" 2>&1) || { tail -20 "$WBUILD/configure.log"; exit 1; }
  fi
  grep -q "SONAME_LIBFREETYPE \"$FREETYPE_SONAME\"" "$WBUILD/include/config.h" && grep -q 'SONAME_LIBVULKAN "libMoltenVK.dylib"' "$WBUILD/include/config.h" \
    || { echo "win32u.so would be built without FreeType or MoltenVK: see $WBUILD/include/config.h"; exit 1; }
  echo "==> building win32u.so for $ARCH (log: $WBUILD/make.log)"
  (cd "$WBUILD" && make -j10 dlls/win32u/all >"$WBUILD/make.log" 2>&1) || { tail -30 "$WBUILD/make.log"; exit 1; }
  WIN32U_SO="$WBUILD/dlls/win32u/win32u.so"
fi

# The FEX side's ntdll.so, from the pristine sources and NTDLL_ARM64's patches alone. Its
# tree carries their SHA-256 in .series as the main tree does, and is made again with its
# build directory when they change.
NTDLL_ARM64_SO=""
if [ "$ARCH" = arm64 ] && [ -z "$suffix" ] && [ -n "${NTDLL_ARM64:-}" ]; then
  NTREE="$here/.build/tree-$ID-ntdll-arm64"; NBUILD="$here/.build/build-$ID-arm64-ntdll"
  for p in $NTDLL_ARM64; do [ -f "$SERIES/$p" ] || { echo "NTDLL_ARM64 names $p, which $(basename "$SERIES") does not have"; exit 1; }; done
  nseries="$(for p in $NTDLL_ARM64; do cat "$SERIES/$p"; done | shasum -a 256 | cut -d' ' -f1)"
  if [ -d "$NTREE" ] && [ "$(cat "$NTREE/.series" 2>/dev/null)" != "$nseries" ]; then
    echo "==> $(basename "$NTREE") does not carry NTDLL_ARM64 as it is now: making it again"
    rm -rf "$NTREE" "$NBUILD"
  fi
  if [ ! -d "$NTREE" ]; then
    echo "==> copying $SRC for the FEX side's ntdll.so"
    mkdir -p "$NTREE" && (cd "$SRC" && tar cf - .) | (cd "$NTREE" && tar xf -)
    for p in $NTDLL_ARM64; do
      echo "==> applying $p"
      (cd "$NTREE" && patch -p1 --forward <"$SERIES/$p")
    done
    echo "$nseries" >"$NTREE/.series"
  fi
  # Linked with room for the second rpath, which its load commands have no space for otherwise.
  [ -f "$NBUILD/Makefile" ] || configure "$NTREE" "$NBUILD" -Wl,-headerpad_max_install_names
  echo "==> building the FEX side's ntdll.so (log: $NBUILD/make.log)"
  (cd "$NBUILD" && make -j10 dlls/ntdll/all >"$NBUILD/make.log" 2>&1) || { tail -30 "$NBUILD/make.log"; exit 1; }
  NTDLL_ARM64_SO="$NBUILD/dlls/ntdll/ntdll.so"
fi

# The shape the engine's own files have: PE files stripped (winebuild already wrote the
# 32-byte builtin signature), the unix half as ship_unix leaves it.
rm -rf "${OUT:?}/$PE" "${OUT:?}/$UNIX" && mkdir -p "$OUT/$PE" "$OUT/$UNIX"
for f in dlls/winebus.sys/$PE/winebus.sys dlls/mmdevapi/$PE/mmdevapi.dll dlls/hidclass.sys/$PE/hidclass.sys dlls/setupapi/$PE/setupapi.dll dlls/xaudio2_9/$PE/xaudio2_9.dll \
         $(for x in $XINPUT; do printf 'dlls/%s/%s/%s.dll ' "$x" "$PE" "$x"; done) $NTDLL_DLL_PE \
         ${PROTECTION_PE:+dlls/kernelbase/$PE/kernelbase.dll dlls/kernel32/$PE/kernel32.dll dlls/user32/$PE/user32.dll} \
         ${WINDOW_PE:+dlls/dwrite/$PE/dwrite.dll dlls/directmanipulation/$PE/directmanipulation.dll}; do
  llvm-strip -o "$OUT/$PE/$(basename "$f")" "$BUILD/$f"
done
say_signing "$UNIX"
for f in "$BUILD/dlls/winebus.sys/winebus.so" "$BUILD/dlls/winecoreaudio.drv/winecoreaudio.so" \
         ${NTDLL:+"$BUILD/dlls/ntdll/ntdll.so"} ${NTDLL_ARM64_SO:+"$NTDLL_ARM64_SO"} ${WIN32U_SO:+"$WIN32U_SO"}; do
  ship_unix "$f" "$OUT/$UNIX/$(basename "$f")"
done

# The retained pair goes back, over whatever a rebuild left in its place.
if [ -n "$BASELINE" ] && [ -z "$suffix" ]; then
  for f in $PAIR; do
    [ -f "$RETAIN/$f" ] || continue
    mkdir -p "$OUT/$(dirname "$f")" && cp -p "$RETAIN/$f" "$OUT/$f"
  done
fi

# CROSSOVER names the release for people ("CrossOver Preview 20261006"); a rebuild keeps
# the name the folder already has.
label="${CROSSOVER:-$(sed -n 's/.*"crossover": "\(.*\)",$/\1/p' "$OUT/built-for.json" 2>/dev/null)}"
{
  printf '{\n  "build": "%s",\n  "crossover": "%s",\n  "wine": "%s",\n  "patches": "%s",\n  "files": {\n' \
    "$ID" "$label" "$(cat "$SRC/VERSION")" "$( [ -n "$suffix" ] && echo none || basename "$SERIES")"
  (cd "$OUT" && find . -type f ! -name 'built-for.json*' | sed 's|^\./||' | sort) | while read -r f; do
    printf '    "%s": "%s",\n' "$f" "$(shasum -a 256 "$OUT/$f" | cut -d' ' -f1)"
  done | sed '$ s/,$//'
  if [ -n "$BASELINE" ] && [ -z "$suffix" ]; then printf '  },\n  "ntdll_baseline": "%s"\n}\n' "$BASELINE"
  else printf '  }\n}\n'; fi
} >"$OUT/built-for.json.new" && mv "$OUT/built-for.json.new" "$OUT/built-for.json"
cat "$OUT/built-for.json"
