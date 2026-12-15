#!/usr/bin/env bash
#
# Install (or remove) the fix for Phantom Blade Zero.
#
#   install-pbz-fix.sh <bottle>            install
#   install-pbz-fix.sh <bottle> --restore  remove
#   install-pbz-fix.sh <bottle> --status   report what is in place
#   install-pbz-fix.sh <prefix> install --plugin|--folder
#                                          in a prefix NotProton keeps, install by the game's own
#                                          NotProton row, or the registry way (MGVF_FIX_WAY=plugin
#                                          or folder says the same); naming neither keeps the way
#                                          in place, and with none in place it is the registry way
#
# <bottle> is the CrossOver bottle the game runs in, e.g.
#   ~/Library/Application Support/CrossOver/Bottles/Steam
# or the Steam Play prefix a runner such as NotProton keeps for it,
#   .../steamapps/compatdata/4115450/pfx
# With MGVF_FIX_AHEAD=1 and MGVF_BOTTLE naming the prefix NotProton will make, only the row's way
# goes in, into NotProton's plugins folder, before Steam has the game (TWO WAYS IN, below).
#
# NOTHING IN THE GAME FOLDER IS TOUCHED. The fix is ten registry values under
# HKCU\Software\Wine\AppDefaults\PBZ.exe, so they apply to this executable only
# (its Steam bootstrapper and the game share the name), and one DLL in the
# prefix's system32, msmpeg2vdec.dll, which only that override loads; CrossOver's
# own is kept beside it as msmpeg2vdec.dll.mgvf-stock and every other program
# keeps CrossOver's builtin. That is the registry way. In a prefix NotProton keeps the
# fix goes by a NotProton row of the game's own instead, and can be laid down before the game
# (TWO WAYS IN, below).
#
# WHAT THIS FIXES.
#
# Under Rosetta the game's Denuvo spins one core at 100% and never opens a
# window. The Rosetta improvement's ntdll.so (engine patch 0017, the Intel side of a
# CrossOver app or of NotProton's 41073 runner) can show Rosetta's CPU with the leaf 7 bits
# the protection checks for, CLFLUSHOPT, CLWB and RDPID, and emulate the two
# instructions; it does so for a process only when WINE_ROSETTA_CPUID7_OR asks,
# and reads that from AppDefaults\<exe>\Environment as well as from the
# environment. The registry reaches the game when a Steam client that was already
# running starts it, which the launch's environment does not, and NotProton
# drops WINE_* variables from launch options.
#
# The game also checks its Visual C++ runtime and quits on Wine's builtin one,
# so msvcp140 and vcruntime140 and their parts load native first, for it alone.
#
# Its menu video is H.264 through Unreal's Electra, which takes NV12 and nothing
# else, and CrossOver on macOS does not offer NV12 from its H.264 decoder while
# saying the decoder is D3D aware: the menu stays black. msmpeg2vdec-sw.dll,
# built from h264-software-decoder.c, serves the same decoder class over
# CrossOver's own decoder and answers as winevideo's patch 0006 makes Wine
# answer: NV12 offered, no D3D awareness, so Electra decodes into system memory.
# It is the same file for CrossOver 26.3 and Preview 27.
#
# IN A NOTPROTON PREFIX it also turns on a pipeline cache. The game compiles about
# 66,000 Metal pipelines as it loads, and Metal's own cache stops at about 1.11 GB a
# file, so every start compiled some 40% of them again. NotProton loads
# notproton-rosetta-pipeline-cache.dylib (pbz-pipeline-cache/ORIGIN.md) into the game
# when NOTPROTON_ROSETTA_PIPELINE_CACHE=1 is in its launch options, and it keeps each
# pipeline D3DMetal compiles in a cache of its own, up to 10 GB for each D3DMetal
# build and macOS version. So this copies the library into NotProton's plugins
# folder with its descriptor, and puts that variable in front of PBZ's Steam launch
# options, which needs Steam closed. Measured on
# 2026-11-20 with the 41303 runner: the first start with it compiled 65,685 and wrote
# 7.9 GB; the next one compiled 113. A CrossOver bottle has no way to load it.
#
# What else it needs, and this does not do: outside NotProton's 41303 runner on
# Rosetta, the Rosetta improvement (Improvements tab), since CrossOver's own ntdll
# ignores the value (the install says so where it is missing); D3DMetal 4 (CrossOver
# Preview 27 carries it; 26.3 carries 3.0); the Intel side, not FEX. Played on
# 2026-11-01 with the same values passed in the launch options, on Preview
# 41073's NotProton runner: it passed Denuvo and was played for 32 minutes,
# with the menu video from winegstreamer carrying 0006. The decoder DLL was
# measured with a probe on all four CrossOvers (NV12 offered and 30 frames
# decoded into the caller's system-memory samples, where CrossOver's own offers
# no NV12); in the game it has not been played yet.
#
# The raw-input fix (rawinput-fix.c), on NotProton's 41303 runner on Rosetta and only where
# every NotProton in Steam loads a Windows DLL from a row. The game asks user32 for the list
# of raw input devices from its game thread, and in Wine 11.21 a call made more than two
# seconds after the last scan scans the devices again, in the thread that calls.
# rawinput-fix.dll, which NotProton's Game fix row (NOTPROTON_MGF_GAME_FIX=1) loads from
# plugins/mgf-game-fixes/4115450, takes the game's import of GetRawInputDeviceList and keeps
# that scan on a thread of its own. Measured on 2026-12-10 on that runner: without it 588 of
# the game's 10,066 calls took 1 ms or longer in 1,357 s (26 a minute, the longest 24.3 ms);
# with it, in three runs played with a controller, 38 of 26,924 in 3,632 s (0.6 a minute),
# 8 of 3,724 in 537 s (0.9) and 34 of 10,928 in 1,497 s (1.4), the longest 30.2 ms. The DLL
# moves the scan to its own thread and does not make it cheaper, and a call of the game that
# begins while that thread is in a scan waits for it: 51 of the 72 slow calls of the first
# and third run began that way. In the third run Wine's server was slow for another reason
# from the tenth minute to the exit, at its worst for about ten minutes, in which the thread's
# scans took 10 to 30 ms on average in each minute (4 to 6 ms before, 10 to 15 ms in the six
# minutes after); that slowing rose with the DLL loaded, had only partly eased when the game
# was quit, and was seen once the same day without it. The game ran each time with the DLL
# loaded and closed normally: this DLL's log of the first and third run ends with its exit
# line, and the counting DLL's log has the second run's exit (this DLL's log of that run was
# overwritten by the third). In those runs a counting DLL stood in front of it and the files
# were put there by hand: laid down by this installer it has not been run in the game. Not measured:
# whether the frames as a whole are steadier. Anywhere else the fix is complete without it,
# and the install says that it is not put in. MGF_RAWINPUT_FIX=0 in the launch options keeps
# the DLL's thread from calling user32. Wine has the cause fixed from 11.22 (c63da7c412);
# with a runner built from that, this part can go.
# By either way in (TWO WAYS IN, below), and ahead of the game, the DLL and fix.txt go into the
# same folder, plugins/mgf-game-fixes/4115450, where the row's way keeps its own files too.
#
# MGVF-SCOPE: prefix
# MGVF-INSTRUCTIONS: pbz-instructions.md
# MGVF-GAME: Phantom Blade Zero | PBZ.exe | platform/steam
# MGVF-WHY: Never opens a window under Rosetta: its Denuvo checks the CPU for instructions Rosetta does not have. The Rosetta improvement's ntdll shows them to this executable alone, it loads Microsoft's Visual C++ runtime first, and an H.264 decoder that offers NV12 brings back the black menu video. In NotProton it also turns on a pipeline cache, so the shaders Metal's own cache has no room for are not compiled again at every start. On NotProton's 41428 runner on Rosetta the cache keeps the classic pipelines only and leaves Metal 4 alone (NOTPROTON_ROSETTA_PIPELINE_CACHE_CLASSIC_ONLY=1): with the first version of the cache the game fell over twice while compiling there (2026-12-12). In that mode the game compiled, played and quit cleanly for PR 392's author, on Preview 41428 with its arm64 D3DMetal through their own CrossOver setup. On NotProton's Rosetta side, with the mode's first build, the game compiled its shaders and quit with exit 0 in two sessions on 2026-12-15; this build, which compiles each pipeline once instead of twice, has not been played yet. Not on that runner's FEX side. On NotProton's 41303 runner on Rosetta the improvement is not needed: the fix switches on the shared Engine fixes row for the game (NOTPROTON_MGF_ENGINE=1), whose library shows the protection that CPU, on NotProton's own ntdll; played that way on 2026-11-25. There, by NotProton's Game fix row (NOTPROTON_MGF_GAME_FIX=1), a DLL also keeps Wine's rescan of the raw input devices, which the game's own calls set off in its game thread about every two seconds, on a thread of its own; whether play as a whole is smoother was not measured. Under NotProton the runtime and the decoder go in by a row of the game's own, which NotProton applies at each start and which is laid down before Steam has the game; not played that way yet.
# MGVF-LOG: rawinput-fix.log
# MGVF-WAYS: folder plugin
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-or-later

set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"

usage() { sed -n '3,20p' "$0" >&2; exit 1; }

# A bottle or a Steam Play prefix, from $1 or MGVF_BOTTLE, as install-ng3-fix.sh
# takes them (it says why both): the app passes the game folder as $1 and the
# place it chose in MGVF_BOTTLE.
is_bottle() { [ -n "$1" ] && [ -f "$1/cxbottle.conf" ] && [ -d "$1/drive_c" ]; }
is_prefix() {
  [ -n "$1" ] && [ -f "$1/user.reg" ] && [ -f "$1/system.reg" ] && [ ! -f "$1/cxbottle.conf" ] && [ -d "$1/drive_c" ]
}

BOTTLE=""
PFX=""
AHEAD=0
if is_bottle "${1:-}"; then
  BOTTLE="${1%/}"
elif is_prefix "${1:-}"; then
  PFX="${1%/}"
elif is_bottle "${MGVF_BOTTLE:-}"; then
  BOTTLE="${MGVF_BOTTLE%/}"
elif is_prefix "${MGVF_BOTTLE:-}"; then
  PFX="${MGVF_BOTTLE%/}"
elif [ "${MGVF_FIX_AHEAD:-0}" = 1 ] && [ -n "${MGVF_BOTTLE:-}" ] && [ "$(basename "${MGVF_BOTTLE%/}")" = pfx ]; then
  # Ahead of the game (game-fix-row.sh, "AHEAD OF THE GAME"; 2026-12-08): the prefix NotProton
  # will make, which has no registry yet, as install-ng3-fix.sh takes it. Only the row's way goes
  # in ahead, with the pipeline cache's library and descriptor: nothing is written into the
  # prefix or Steam's launch options, and gfr_main below ends the run before anything here would.
  PFX="${MGVF_BOTTLE%/}"; AHEAD=1
else
  echo "error: no bottle or Steam Play prefix to work on." >&2
  echo "       Pass one, e.g. ~/Library/Application Support/CrossOver/Bottles/Steam," >&2
  echo "       or set MGVF_BOTTLE. A bottle is a folder with cxbottle.conf and drive_c;" >&2
  echo "       a Steam Play prefix, one with user.reg, system.reg and drive_c." >&2
  [ -n "${1:-}" ] && echo "       '$1' is not one." >&2
  [ -n "${MGVF_BOTTLE:-}" ] && echo "       MGVF_BOTTLE='$MGVF_BOTTLE' is not one either." >&2
  exit 1
fi
ACTION="${2:-install}"
if [ "${MGVF_STATUS_ONLY:-0}" = 1 ]; then ACTION=--status; fi
# The ahead runner and game-fix-row.sh say --install; this script's own word is install.
if [ "$ACTION" = --install ]; then ACTION=install; fi

EXE="PBZ.exe"
ENV_KEY="Software\\Wine\\AppDefaults\\$EXE\\Environment"
DLL_KEY="Software\\Wine\\AppDefaults\\$EXE\\DllOverrides"
CPUID_NAME="WINE_ROSETTA_CPUID7_OR"
# CLFLUSHOPT and CLWB in EBX, RDPID in ECX: the only bits 0017 accepts.
CPUID_DATA="01800000,00400000"
DLLS="msvcp140 msvcp140_1 msvcp140_2 msvcp140_atomic_wait msvcp140_codecvt_ids vcruntime140 vcruntime140_1 vcruntime140_threads"
COUNT=10  # the CPUID value, one override per runtime DLL, and the decoder's
# Named literally: build-app.sh ships the files an installer names beside itself.
DECODER="$HERE/msmpeg2vdec-sw.dll"
SYS="${BOTTLE:-$PFX}/drive_c/windows/system32"

# The pipeline cache, for a prefix NotProton keeps (it writes notproton-build beside
# pfx) while NotProton's support folder is there: Remove Everything takes that folder
# away, and this does not make it again.
NP_SUPPORT="$HOME/Library/Application Support/notproton"
PLUGINS="$NP_SUPPORT/plugins"
CACHE_LIB="$HERE/notproton-rosetta-pipeline-cache.dylib"
OPTIONS="$HERE/steam-launch-options.pl"
CACHE_ID=NOTPROTON_ROSETTA_PIPELINE_CACHE
CACHE_CONF="$PLUGINS/rosetta-pipeline-cache.conf"
CACHE_LIVE="$PLUGINS/notproton-rosetta-pipeline-cache.dylib"
APPID=4115450
JOURNAL="$PFX/.mgf-pbz-launch-options.json"
# Earlier builds of the plugin, any of which is replaced by the one beside this script: the
# experiment's own build, the copy its install script signed ad hoc, the first build MacGameFix
# signed (the experiment's code, shipped up to 2.1.0), the first signed build of the second version
# (PR 393, 17f2040c...), the signed build with the classic-only mode (a71f7ffa..., played in PBZ on
# 41428 on 2026-12-15), and ad-hoc builds of the newer source (build-pbz-pipeline-cache.sh --out),
# which are put in NotProton's plugins folder by hand to try them: before the classic-only mode
# (364e4aad...), with it (b36cd00a...), and compiling classic pipelines once (0bac9ca4...,
# 2026-12-15, not played yet). Each ad-hoc build tried by hand goes in this list.
CACHE_EARLIER="389defc20850ff9fdc43cfc87b804f15c5243ef738202de559717bdd3229f1d6 0d19abb364a827508b695300bcb85ceafadcf916f210a4a9b9c662366c48b9a2 3747e2b589eb4e41b980b127372ff2d496dd84a46200a96d4bbc6afb3c33d937 364e4aadc8fb024f1e70a50606608c978deec6eb1f0e3108e3e3bc2e6d276083 17f2040cad5a0eb55a608625b641da17e6edfdaced5650e8c9b5188e441fd691 b36cd00aff20f0952e4eceb500684c8661c7a0489e78160eb697c761eb7b3d14 a71f7ffacb416bc3e5eae1bf8448045182706900f0478d7506f9eb46f15e334c 0bac9ca41cd04787a9c99de2ec15ce0e806f62aca3f79b2a0850893d50b9d8d8"
NOTPROTON=0
if [ -n "$PFX" ] && { [ -f "$(dirname "$PFX")/notproton-build" ] || [ "$AHEAD" = 1 ]; } && [ -d "$NP_SUPPORT" ]; then NOTPROTON=1; fi

# MacGameFix's engine fixes for PBZ, through NotProton's shared "Engine fixes" row: the library
# it loads, mgf-engine.dylib, arms in this game alone what engine patches 0017, 0019 and 0020 do
# in the Wine modules' ntdll (Rosetta's CPUID leaf 7, CLWB, RDPID, non-canonical faults, the
# CPUID Rosetta skips), from outside ntdll (engine/mgf-engine.c). PBZ has no row of its own: the
# record is the one other games use (np-plugin-shared.conf, plugins/mgf-shared.conf), and this
# game is added to its apps. On NotProton's runner for CrossOver Preview 41303 on Rosetta, with
# its plugin host, only. That runner keeps NotProton's own ntdll.so, so there the row is what
# shows the game the CPU (played on 2026-11-25), and the CPUID value below goes unread.
ROWS_ON=0; ROWS_NO_HOST=0; pbz_build=""; pbz_side=""
# The raw-input fix (above), which only NotProton's Game fix row loads: RAW_ON=1 where it goes in,
# which is wherever the Engine fixes row goes in (ROWS_ON=1), every NotProton in Steam loads a
# Windows DLL from a row, and NotProton's plugins folder has no loader and no Game fix record that
# MacGameFix did not put there, which would make np_plugins_preflight refuse the whole fix
# (pbz_raw_free). The tool Steam runs the game under is not asked, as it is not asked for the
# Engine fixes row, and ahead of the game there is no tool to ask. NotProton offers the Engine
# fixes row only on its Rosetta tools (np-plugin-shared.conf), but the Game fix row there and under
# its CrossOver 26 tool too (notproton-26*): a game mapped to that tool after the install gets the
# raw-input fix without the Engine fixes row, untested. Anywhere else RAW_WHY is what the install
# says of it, and the status does not count it.
RAW_ON=0; RAW_WHY=""
# Whether NotProton's plugins folder is free for the Game fix row's loader and record: else RAW_WHY
# says why, and the rest of the fix goes in without the raw-input part.
pbz_raw_free() {
  if [ -f "$NP_PLUGINS/mgf-game-fixes.dll" ] && ! np_lib_ours "$HERE/mgf-game-fixes.dll"; then
    RAW_WHY="NotProton's plugins folder has an mgf-game-fixes.dll that MacGameFix did not ship"; return 1
  fi
  # Matched in the shell, not by a pipe into grep -q (game-fix-row.sh says why). The newlines around
  # the list are written out, as $(...) drops the last one.
  case "
$(np_other_records)
" in
    *"
NOTPROTON_MGF_GAME_FIX
"*) RAW_WHY="another plugin file in NotProton's plugins folder already has NOTPROTON_MGF_GAME_FIX"; return 1 ;;
  esac
  return 0
}
# The Game fix row and its loader beside the Engine fixes row: where the raw-input fix goes in, and
# at every removal, which takes them out wherever an install put them in, whether or not they could
# go in now.
pbz_raw_rows() {
  NP_SHARED_LIBRARIES=()
  if [ "$RAW_ON" = 1 ] || [ "$ACTION" = --restore ]; then
    NP_SHARED_USES="$NP_SHARED_USES NOTPROTON_MGF_GAME_FIX"; NP_SHARED_LIBRARIES=("$HERE/mgf-game-fixes.dll")
  fi
}
# The registry way's rows: PBZ's note of the shared Engine fixes row, and of the Game fix row with
# the raw-input fix. Set here, set again once RAW_ON is known, and set again once game-fix-row.sh,
# which sources notproton-plugins.sh afresh for the row's way, hands back.
pbz_rows_setup() {
  np_plugins_setup "$APPID" "$PFX" "$HERE/np-plugin-pbz.conf"
  NP_SHARED_TEMPLATE="$HERE/np-plugin-shared.conf"; NP_SHARED_LIBRARY="$HERE/mgf-engine.dylib"
  NP_SHARED_USES="NOTPROTON_MGF_ENGINE"; NP_SHARED_GROUP=""
  pbz_raw_rows
  # The group "MacGameFix" where NotProton knows groups, as F1 25's rows (install-f125-swofty.sh).
  local run
  for run in "$PBZ_STEAM"/compatibilitytools.d/notproton-*/run; do
    [ -f "$run" ] && LC_ALL=C /usr/bin/grep -qF 'names[i] == "group"' "$run" && NP_SHARED_GROUP="MacGameFix"
  done
  case "${MGVF_NOTPROTON_GROUPS:-}" in 0) NP_SHARED_GROUP="" ;; 1) NP_SHARED_GROUP="MacGameFix" ;; esac
  return 0
}
# The pipeline cache (pbz-pipeline-cache/ORIGIN.md) was measured on 41303's D3DMetal 4.0b3. On 41428's
# D3DMetal 4.0b4, Rosetta side, the game fell over twice while compiling with it: Metal's compiler
# faulted in libdispatch, then D3DMetal in CreatePipelineState, and a nested exception ended it. With
# its switch off in NotProton it compiled and played for 8 minutes (2026-12-12, M4 Max, macOS 27.2.1,
# build 26B131). The plugin now keeps Metal 4 writes apart from compiles, the cause a standalone probe
# found, but the game has not been played with that full mode on 41428. Its classic-only mode
# (CACHE_CLASSIC_ID=1 beside the switch) keeps the classic pipelines and leaves Metal 4 alone: in PR
# 392's author's runs (an M5, macOS 27.2.1, Preview 41428 with its arm64 D3DMetal 4.0b4 through their
# own CrossOver setup, not NotProton's Rosetta side) the game compiled, played and quit with exit 0
# that way (pbz-pipeline-cache/ORIGIN.md). On NotProton's 41428 Rosetta side, with the signed
# classic-only build (a71f7ffa...), the game compiled and exited 0 in a cold and a warm session on
# 2026-12-15 (M4 Max, macOS 27.3); the build that compiles each classic pipeline once has not been played. So on 41428
# on Rosetta, with a library beside
# this script that has the mode (its name is in the file), the cache goes on in classic-only mode.
# On 41428's FEX side, or with a library that has no such mode, it stays off there, and an install
# takes out a switch an earlier one put in. On 41303 the full mode, as before. Moving between the two
# runners, an install takes out what the journal says an earlier one put in and puts in this runner's.
CACHE_HERE=1
CACHE_CLASSIC=0
CACHE_CLASSIC_ID="${CACHE_ID}_CLASSIC_ONLY"
if [ "$NOTPROTON" = 1 ]; then
  . "$HERE/notproton-plugins.sh"
  . "$HERE/np-prefix-build.sh"
  PBZ_STEAM="${MGVF_STEAM_ROOT:-$HOME/Library/Application Support/Steam}"
  pbz_rows_setup
  if [ "$AHEAD" = 1 ]; then
    # Ahead there is no notproton-build to read, and the tool the game will run under is not asked
    # (game-fix-row.sh): the Engine fixes row goes in with the rest wherever its files and
    # NotProton's plugin host are, and NotProton offers it only on its Rosetta tools.
    if [ -f "$NP_SHARED_LIBRARY" ] && [ -f "$NP_SHARED_TEMPLATE" ] && [ -f "$NP_SUPPORT/plugin-host.dylib" ]; then ROWS_ON=1; fi
  else
    # notproton-build: the runner's build, then what it runs on ("... - Rosetta" or "... - FEX").
    { IFS= read -r pbz_build || true; IFS= read -r pbz_side || true; } < <(np_prefix_build "$PFX" || true)
  fi
  case "$pbz_build" in 27.0.0.41428|27.0.0.41428-fex)
    CACHE_HERE=0
    case "$pbz_side" in *Rosetta*)
      if [ -f "$CACHE_LIB" ] && LC_ALL=C /usr/bin/grep -aqF "$CACHE_CLASSIC_ID" "$CACHE_LIB"; then
        CACHE_HERE=1; CACHE_CLASSIC=1
      fi ;;
    esac ;;
  esac
  case "$pbz_build" in 27.0.0.41303|27.0.0.41303-fex|27.0.0.41428|27.0.0.41428-fex)
    case "$pbz_side" in *Rosetta*)
      # Without the plugin host the row's library loads and arms nothing, and nothing else on this runner
      # shows the game the CPU: the rest of the fix goes in, and the status reads half and says why.
      if [ -f "$NP_SHARED_LIBRARY" ] && [ -f "$NP_SHARED_TEMPLATE" ]; then
        if [ -f "$NP_SUPPORT/plugin-host.dylib" ]; then ROWS_ON=1; else ROWS_NO_HOST=1; fi
      fi ;;
    esac ;;
  esac
fi
if [ -n "$BOTTLE" ]; then RAW_WHY="only NotProton's Game fix row loads it, and a CrossOver bottle has no such row"
elif [ "$ROWS_ON" = 0 ]; then RAW_WHY="only NotProton's Game fix row loads it, and it goes in with the Engine fixes row: on NotProton's 41303 or 41428 runner on Rosetta, with its plugin host"
elif ! np_knows_dll_rows; then RAW_WHY="the NotProton in Steam does not load a Windows DLL from a row: update NotProton"
elif ! pbz_raw_free; then :
else RAW_ON=1; pbz_rows_setup; fi
PBZ_NO_HOST_WHY="NotProton's plugin host is not installed, so its Engine fixes row cannot show the game's copy protection the CPU it checks for (CPUID leaf 7, CLWB, RDPID), and nothing else does on this runner. ${NP_HOST_NEEDED:-}"

# bottles.sh answers from user.reg without starting wine, and edits a prefix's.
[ -f "$HERE/bottles.sh" ] && . "$HERE/bottles.sh"

wine_in_bottle() {
  local bottle="$1" cx="$2"
  shift 2
  CX_BOTTLE_PATH="$(dirname "$bottle")" \
    "$cx/bin/wine" --bottle "$(basename "$bottle")" "$@"
}

# The CrossOver that owns the bottle, as install-ng3-fix.sh finds it: MGVF_CX
# when the caller names one, else the bottle's own engine, else by name. Running
# reg.exe under another engine updates the bottle to it.
find_crossover() {
  if [ -n "${MGVF_CX:-}" ]; then
    if [ -x "${MGVF_CX%/}/bin/wine" ]; then
      printf '%s' "${MGVF_CX%/}"; return 0
    fi
    echo "error: MGVF_CX is set to '$MGVF_CX' and there is no bin/wine there." >&2
    return 1
  fi
  if command -v crossover_for_bottle >/dev/null 2>&1 && [ -n "${BOTTLE:-}" ]; then
    local byBottle
    if byBottle="$(crossover_for_bottle "$BOTTLE" 2>/dev/null)" && [ -n "$byBottle" ]; then
      printf '%s' "$byBottle"; return 0
    fi
  fi
  local c
  for c in "/Applications/CrossOver.app" "/Applications/CrossOver"*.app "$HOME/Applications/CrossOver"*.app; do
    [ -x "$c/Contents/SharedSupport/CrossOver/bin/wine" ] || continue
    echo "$c/Contents/SharedSupport/CrossOver"; return 0
  done
  return 1
}

reachable() {
  wine_in_bottle "$1" "$2" --cx-app reg.exe query "HKEY_CURRENT_USER\\Software" \
    >/dev/null 2>&1
}

prefix_stopped() {  # prefix_stopped <prefix dir>
  local rc=0
  bottle_server_alive "$1" || rc=$?
  case "$rc" in
  1) return 0 ;;
  0) echo "error: something is running in this prefix: $1" >&2
     echo "       Quit the game first. Nothing was changed." >&2 ;;
  *) echo "error: cannot tell whether anything runs in this prefix: $1" >&2
     echo "       Nothing was changed." >&2 ;;
  esac
  return 1
}

if [ -n "$PFX" ]; then
  command -v user_reg_edit >/dev/null 2>&1 || {
    echo "error: a Steam Play prefix needs bottles.sh beside this script, and it is not there." >&2
    exit 1
  }
fi

# Each value as "<key>|<name>|<data>", one per line.
values() {
  printf '%s|%s|%s\n' "$ENV_KEY" "$CPUID_NAME" "$CPUID_DATA"
  local d
  for d in $DLLS; do printf '%s|*%s|native,builtin\n' "$DLL_KEY" "$d"; done
  # native,builtin: should the prefix lose our file, CrossOver's decoder loads.
  printf '%s|*msmpeg2vdec|native,builtin\n' "$DLL_KEY"
}

# Is our decoder the prefix's msmpeg2vdec.dll.
decoder_placed() { [ -f "$SYS/msmpeg2vdec.dll" ] && cmp -s "$SYS/msmpeg2vdec.dll" "$DECODER"; }

# CrossOver's file back, or ours gone when there is none to put back. A kept
# copy that is ours is not CrossOver's, as install-ng3-fix.sh learned.
decoder_out() {
  if [ -f "$SYS/msmpeg2vdec.dll.mgvf-stock" ] && ! cmp -s "$SYS/msmpeg2vdec.dll.mgvf-stock" "$DECODER"; then
    mv -f "$SYS/msmpeg2vdec.dll.mgvf-stock" "$SYS/msmpeg2vdec.dll"
  elif decoder_placed || [ -f "$SYS/msmpeg2vdec.dll.mgvf-stock" ]; then
    rm -f "$SYS/msmpeg2vdec.dll" "$SYS/msmpeg2vdec.dll.mgvf-stock"
  fi
}

# How many of the values are there. From user.reg for a prefix, and for a bottle
# while nothing runs in it (asking would start wine); otherwise the bottle is asked.
present() {
  local n=0 key name data alive=2 cx=""
  if [ -z "$PFX" ]; then
    if command -v bottle_server_alive >/dev/null 2>&1; then
      bottle_server_alive "$BOTTLE" && alive=0 || alive=$?
    fi
    if [ "$alive" != 1 ] || ! command -v user_reg_has_value >/dev/null 2>&1; then
      cx="$(find_crossover)" && reachable "$BOTTLE" "$cx" || cx=""
    fi
  fi
  while IFS='|' read -r key name data; do
    if [ -n "$cx" ]; then
      wine_in_bottle "$BOTTLE" "$cx" --cx-app reg.exe query "HKEY_CURRENT_USER\\$key" /v "$name" \
        >/dev/null 2>&1 && n=$((n+1))
    else
      user_reg_has_value "${PFX:-$BOTTLE}" "$key" "$name" && n=$((n+1))
    fi
  done < <(values)
  echo "$n"
}

cache_sha() { shasum -a 256 "$1" 2>/dev/null | cut -d' ' -f1; }
# Our library, or the same code from before it was signed.
cache_lib_ours() {
  [ -f "$CACHE_LIVE" ] || return 1
  cmp -s "$CACHE_LIVE" "$CACHE_LIB" && return 0
  case " $CACHE_EARLIER " in *" $(cache_sha "$CACHE_LIVE") "*) return 0 ;; esac
  return 1
}
# A descriptor for the plugin's id, ours or one the user wrote, and a library for it.
cache_plugin_ok() { [ -f "$CACHE_CONF" ] && /usr/bin/grep -qx "\[$CACHE_ID\]" "$CACHE_CONF" && cache_lib_ours; }
# The switch, and in classic-only mode the mode's beside it. A restore takes out every switch the
# journal says an install put in, whichever are named here (steam-launch-options.pl).
cache_options() {
  local mode="$1"
  set -- "$CACHE_ID=1"
  [ "$CACHE_CLASSIC" = 0 ] || set -- "$@" "$CACHE_CLASSIC_ID=1"
  /usr/bin/perl "$OPTIONS" "$mode" "$APPID" "$JOURNAL" "$@"
}
# An install for 41428's classic-only mode put the mode's switch in, and this runner wants the full
# mode: it comes out (cache_install). One the person put in themselves is not in the journal, and stays.
cache_changed_runner() {
  [ "$CACHE_CLASSIC" = 0 ] && [ -f "$JOURNAL" ] && /usr/bin/grep -qF "\"$CACHE_CLASSIC_ID\"" "$JOURNAL"
}
# In classic-only mode the library in NotProton's plugins folder must be the one beside this script,
# which has the mode: an earlier build of ours that does not (CACHE_EARLIER) would run the full mode.
cache_on() {
  cache_plugin_ok && ! cache_changed_runner && cache_options status >/dev/null 2>&1 || return 1
  [ "$CACHE_CLASSIC" = 0 ] || cmp -s "$CACHE_LIVE" "$CACHE_LIB"
}
# The plugin can serve other games too: only PBZ's switch says the fix is partly here.
cache_any() { /usr/bin/perl "$OPTIONS" status "$APPID" "$JOURNAL" "$CACHE_ID=1" >/dev/null 2>&1; }
# The cache as this runner wants it: on, in this runner's mode, or on 41428's FEX side (or with a library
# that has no classic-only mode) not on by an install of ours (CACHE_HERE). Only a
# switch the journal says an install put in counts: one the person switched on in NotProton, or that
# was there before an install, is theirs, and an install could not take it out (steam-launch-options.pl
# restores from its journal alone).
cache_ours_on() { [ -f "$JOURNAL" ] && cache_any; }
cache_right() { if [ "$CACHE_HERE" = 1 ]; then cache_on; else ! cache_ours_on; fi; }
cache_why() {
  if [ "$CACHE_HERE" = 0 ]; then
    echo "an earlier install switched the pipeline cache on, and on this runner the game falls over while it compiles with it; installing again takes it out"
  elif cache_changed_runner; then
    echo "an earlier install switched the pipeline cache on in its classic-only mode, for NotProton's 41428 runner; this runner takes the full mode, and installing again switches that on"
  elif [ "$CACHE_CLASSIC" = 1 ] && cache_plugin_ok && cache_options status >/dev/null 2>&1; then
    echo "the pipeline cache's library in NotProton's plugins folder is not the one with the classic-only mode this runner needs; installing again puts it in"
  elif [ "$CACHE_CLASSIC" = 1 ]; then
    echo "the pipeline cache is not on in NotProton in its classic-only mode ($CACHE_CLASSIC_ID=1), which this runner needs"
  else echo "the pipeline cache is not on in NotProton"; fi
}

# The plugin's descriptor. With 1 it names this game ("improves"), so NotProton offers the row on
# PBZ's Compatibility page when it is off; only for a NotProton that reads the field, as one
# that does not refuses the row (notproton-plugins.sh, "THE GAMES A ROW IS FOR").
cache_conf_text() {
  printf '[%s]\nlabel = Rosetta pipeline cache\n' "$CACHE_ID"
  [ "${2:-0}" != 1 ] || printf 'group = MacGameFix / Performance\n'
  printf "description = Keeps the GPU code of the pipelines D3DMetal compiles in a Rosetta game, beyond Metal's 1.1 GB cache\n"
  if [ "$1" = 1 ] && [ "${3:-}" = old ]; then printf 'improves = %s The game compiles far fewer shaders at each start.\n' "$APPID"
  elif [ "$1" = 1 ]; then printf 'improves = %s The game recompiles its shaders each time it is launched.\n' "$APPID"; fi
  printf 'section = dev\non = 1\ninject = 1\n'
  printf 'requires = Library/Application Support/notproton/plugins/notproton-rosetta-pipeline-cache.dylib\n'
}

# A descriptor this installer wrote, in any of the forms it has written: with the game's line or
# without, with the group or without, and the game's line as it was first worded.
cache_conf_ours() {
  local have n g
  have="$(cat "$CACHE_CONF" 2>/dev/null)" || return 1
  [ "$have" = "$(cache_conf_text 1 0 old)" ] && return 0
  [ "$have" = "$(cache_conf_text 1 1 old)" ] && return 0
  for n in 0 1; do for g in 0 1; do [ "$have" = "$(cache_conf_text "$n" "$g")" ] && return 0; done; done
  return 1
}

# The library and its descriptor in NotProton's plugins folder: the part that is no game's and can
# be laid down before the game (MGVF_FIX_AHEAD). The switch in PBZ's launch options is
# cache_install's.
cache_lay() {
  mkdir -p "$PLUGINS"
  # The library is renamed into place, so a game still running keeps the one it loaded.
  if ! cmp -s "$CACHE_LIVE" "$CACHE_LIB"; then
    if [ -f "$CACHE_LIVE" ] && ! cache_lib_ours; then
      echo "error: $CACHE_LIVE is a different library; it was not touched." >&2
      return 1
    fi
    cp -p "$CACHE_LIB" "$CACHE_LIVE.mgf-new" && mv -f "$CACHE_LIVE.mgf-new" "$CACHE_LIVE"
  fi
  # One the user wrote stays: NotProton refuses a second descriptor for the same id. Ours, as
  # this installer writes it with the game's line or without, is brought to what NotProton reads.
  local named=0 grouped=0 text have
  np_knows_field improves && named=1
  np_knows_field group && grouped=1
  text="$(cache_conf_text "$named" "$grouped")"; have="$(cat "$CACHE_CONF" 2>/dev/null || true)"
  if ! /usr/bin/grep -lqx "\[$CACHE_ID\]" "$PLUGINS"/*.conf 2>/dev/null \
     || { [ "$have" != "$text" ] && cache_conf_ours; }; then
    printf '%s\n' "$text" > "$CACHE_CONF.mgf-new" && mv -f "$CACHE_CONF.mgf-new" "$CACHE_CONF"
  fi
}

cache_install() {
  if [ "$CACHE_HERE" = 0 ]; then
    cache_restore || return 1
    if cache_any; then
      echo "note: the pipeline cache's switch is on in the game's launch options, and not by MacGameFix: it is left as it is, though on this runner the game falls over while it compiles with it"
    else
      echo "  pipeline cache: not switched on, as on this runner the game falls over while it compiles with it"
    fi
    return 0
  fi
  cache_lay || return 1
  # Back from 41428: the classic-only switch out, with the rest of what the journal says an install put
  # in, then this runner's switch in.
  if cache_changed_runner; then cache_options restore >/dev/null || return 1; fi
  cache_options install >/dev/null || return 1
  if [ "$CACHE_CLASSIC" = 1 ]; then
    echo "  pipeline cache: classic only (Metal 4 archives disabled) on this runner, $CACHE_CLASSIC_ID=1 beside its switch"
  fi
  echo "  pipeline cache: plugin in NotProton's plugins folder, $CACHE_ID=1 in PBZ's launch options"
}

# Our launch option out; the plugin too once no game's launch options name it.
cache_restore() {
  if [ -f "$JOURNAL" ]; then cache_options restore >/dev/null || return 1; fi
  local f
  # steam-launch-options.pl edits the accounts under $HOME's Steam, so those are the ones asked.
  for f in "$HOME/Library/Application Support/Steam/userdata"/*/config/localconfig.vdf; do
    [ -f "$f" ] && /usr/bin/grep -q "$CACHE_ID=1" "$f" && return 0
  done
  # Only a descriptor this installer wrote. Until 2026-12-08 that was one of 8 lines or fewer: the
  # one with the game's line and the group is 9, so it was never taken out, and a descriptor the
  # user wrote, short and requiring the same file, was.
  if cache_conf_ours; then rm -f "$CACHE_CONF"; fi
  # The library stays while any descriptor still names the id.
  /usr/bin/grep -lqx "\[$CACHE_ID\]" "$PLUGINS"/*.conf 2>/dev/null || ! cache_lib_ours || rm -f "$CACHE_LIVE"
  return 0
}

# Whether the fix is in by NotProton's row of the game's own (game-fix-row.sh, gfs_setup, below):
# what only that way puts in its folder in NotProton's plugins folder (the row's template, the DLLs
# NotProton copies, the prefix's own files kept aside), or the game's record, mgf-<app id>.conf.
# Not the registry way's note of the Engine fixes row (mgf-<app id>.uses), nor the record of the
# switches and their journal beside the prefix, which both ways keep under the same names
# (notproton-plugins.sh): read as the row's, they made a fix installed and played the registry way
# on 2026-11-25 read as in place both ways. Nor the folder alone: the raw-input fix's DLL and
# fix.txt are in it by either way, and an install from a catalog before the row's way left them
# there with the registry way.
pbz_stage_in() {
  [ -n "${GFR_DIR:-}" ] || return 1
  [ -e "$GFR_DIR/row.template" ] || [ -e "$GFR_DIR/system32" ] || [ -e "$GFR_DIR/stock" ] || [ -f "$PLUGINS/mgf-${GFR_APPID:-$APPID}.conf" ]
}

# The raw-input fix's files, by either way: the DLL and fix.txt as game-fix-row.sh writes them
# (gfr_payload, gfr_manifest), in the game's folder in NotProton's plugins folder (PBZ_RAW_DIR, set
# with the row's way below). The Game fix row, its loader and its switch are NotProton's rows'
# (pbz_raw_rows).
pbz_raw_in() {
  local src name
  /bin/mkdir -p "$PBZ_RAW_DIR" || return 1
  # Renamed into place, so a game still running keeps the DLL it loaded.
  while IFS='|' read -r src name; do
    [ -f "$src" ] || { echo "error: $(basename "$src") is not beside this script" >&2; return 1; }
    cmp -s "$src" "$PBZ_RAW_DIR/$name" && continue
    cp -p "$src" "$PBZ_RAW_DIR/$name.mgf-new" && mv -f "$PBZ_RAW_DIR/$name.mgf-new" "$PBZ_RAW_DIR/$name" || return 1
  done < <(gfr_payload)
  gfr_manifest > "$PBZ_RAW_DIR/fix.txt.mgf-new" && mv -f "$PBZ_RAW_DIR/fix.txt.mgf-new" "$PBZ_RAW_DIR/fix.txt" || return 1
  echo "  raw-input fix: rawinput-fix.dll is in NotProton's plugins folder, for its Game fix row to load into $EXE"
}
# installed, outdated (the DLL there is another build) or half, with a "Why:" line on stderr.
pbz_raw_word() {
  local src name
  while IFS='|' read -r src name; do
    [ -f "$PBZ_RAW_DIR/$name" ] || { echo "Why: $name, the raw-input fix, is not in NotProton's plugins folder" >&2; echo half; return; }
  done < <(gfr_payload)
  [ "$(cat "$PBZ_RAW_DIR/fix.txt" 2>/dev/null)" = "$(gfr_manifest)" ] || { echo "Why: fix.txt in NotProton's plugins folder is not what this fix writes" >&2; echo half; return; }
  while IFS='|' read -r src name; do
    cmp -s "$src" "$PBZ_RAW_DIR/$name" || { echo "Why: $name in NotProton's plugins folder is another build: install to update" >&2; echo outdated; return; }
  done < <(gfr_payload)
  echo installed
}
# Out with the registry way: the folder goes as game-fix-row.sh's restore takes it (the DLL's log is
# in it), and NotProton's folder of game folders with the last of them. Not where the row's way is
# in place: the folder and the files are its, and go with it (gfs_restore).
pbz_raw_out() {
  [ -n "${PBZ_RAW_DIR:-}" ] && [ -e "$PBZ_RAW_DIR" ] || return 0
  pbz_stage_in && return 0
  /bin/rm -rf "$PBZ_RAW_DIR" || return 1
  if [ -d "$PLUGINS/mgf-game-fixes" ] && [ -z "$(/bin/ls "$PLUGINS/mgf-game-fixes" | /usr/bin/grep -v '^mgf-game-fixes\.log$')" ]; then
    /bin/rm -rf "$PLUGINS/mgf-game-fixes"
  fi
  return 0
}

# What the registry way alone leaves: an override value for PBZ.exe, CrossOver's decoder kept
# aside, or its note of the Engine fixes row.
pbz_registry_own() {
  local key name data
  [ -f "$SYS/msmpeg2vdec.dll.mgvf-stock" ] && return 0
  [ -f "$PLUGINS/mgf-$APPID.uses" ] && return 0
  while IFS='|' read -r key name data; do
    [ "$key" = "$DLL_KEY" ] || continue
    user_reg_has_value "$PFX" "$key" "$name" && return 0
  done < <(values)
  return 1
}

# Where the Rosetta improvement's ntdll.so is the only reader of the CPUID value, whether this
# runner's reads it.
pbz_ntdll_note() {
  local ntdll="$NP_SUPPORT/runners/crossover-$pbz_build/CrossOver/lib/wine/x86_64-unix/ntdll.so"
  /usr/bin/grep -aqF "$CPUID_NAME" "$ntdll" 2>/dev/null \
    || echo "note: this runner's ntdll.so does not read $CPUID_NAME; put the Rosetta improvement in it."
}

# The rows' files only: a row the player switched off is not a broken fix. The raw-input fix's own
# files are asked last (pbz_raw_word).
rows_ok() { [ "$ROWS_ON" = 0 ] || [ "$(np_plugins_status | tail -1)" = installed ]; }

status() {
  local n
  # The row's way alone leaves what this way's status would count as its own half in place: the
  # decoder NotProton copied into system32, the CPUID value, the pipeline cache's switch. Only
  # what this way alone writes says it is here.
  if [ -n "$PFX" ] && pbz_stage_in && ! pbz_registry_own; then echo absent; return; fi
  n="$(present)"
  if [ "$n" -eq "$COUNT" ] && decoder_placed && { [ "$NOTPROTON" = 0 ] || cache_right; } && rows_ok && [ "$ROWS_NO_HOST" = 0 ]; then
    if [ "$RAW_ON" = 1 ]; then pbz_raw_word; else echo installed; fi
  elif [ "$n" -gt 0 ] || decoder_placed || { [ "$NOTPROTON" = 1 ] && cache_any; }; then
    if [ "$n" -eq "$COUNT" ] && decoder_placed; then
      if [ "$NOTPROTON" = 1 ] && ! cache_right; then echo "Why: $(cache_why)" >&2
      elif [ "$ROWS_NO_HOST" = 1 ]; then echo "Why: everything else is in place, but $PBZ_NO_HOST_WHY" >&2
      elif [ "$RAW_ON" = 1 ]; then echo "Why: NotProton's Engine fixes row, or the Game fix row that loads the raw-input fix, is not in place for the game" >&2
      else echo "Why: NotProton's Engine fixes row is not in place for the game" >&2; fi
    fi
    echo half
  else echo absent; fi
}

# What an install would refuse, before anything changes: the decoder beside this script, nothing
# running in the prefix, and in NotProton the pipeline cache's files, Steam closed, the game in its
# settings and no program in front of %command% in its launch options.
pbz_preflight() {
  [ -f "$DECODER" ] || { echo "error: msmpeg2vdec-sw.dll is not beside this script" >&2; return 1; }
  if [ -n "$PFX" ]; then prefix_stopped "$PFX" || return 1; fi
  if [ "$NOTPROTON" = 1 ]; then
    [ -f "$CACHE_LIB" ] && [ -f "$OPTIONS" ] || { echo "error: the pipeline cache's files are not beside this script" >&2; return 1; }
    cache_options preflight >/dev/null || return 1
    # On 41428's FEX side, or back on 41303 from 41428's classic-only mode, the install takes an earlier
    # install's switch out (cache_install), an edit the preflight above, which asks about putting
    # switches in, does not see.
    if { { [ "$CACHE_HERE" = 0 ] && cache_ours_on; } || cache_changed_runner; } && np_steam_running; then
      echo "error: Quit Steam first: on this runner the pipeline cache's switch comes out of the game's launch options, which Steam rewrites when it quits. Nothing was changed." >&2
      return 1
    fi
  fi
  if [ "$RAW_ON" = 1 ] && [ ! -f "$HERE/rawinput-fix.dll" ]; then echo "error: rawinput-fix.dll is not beside this script" >&2; return 1; fi
  return 0
}
# And a removal: the prefix idle, and Steam closed where the cache's switch is to come out.
pbz_restore_preflight() {
  if [ -n "$PFX" ]; then prefix_stopped "$PFX" || return 1; fi
  if [ "$NOTPROTON" = 1 ] && [ -f "$JOURNAL" ]; then cache_options preflight >/dev/null || return 1; fi
  pbz_restore_steam
}
# Steam closed where a removal has switches to take out of the game's launch options: those a
# journal says an install switched on, the pipeline cache's ($JOURNAL) and NotProton's rows'
# ($NP_JOURNAL). steam-launch-options.pl refuses to edit the options while Steam runs. Until
# 2026-12-11 the registry way's removal went on past that refusal: it took the values and the
# decoder out, left the rows and their switches on, and said only that some values could not be
# taken out (in a throwaway home).
pbz_restore_steam() {
  [ "$NOTPROTON" = 1 ] || return 0
  [ -f "$JOURNAL" ] || [ -f "$NP_JOURNAL" ] || return 0
  np_steam_running || return 0
  echo "error: Quit Steam first: the fix's switches come out of the game's launch options, which Steam rewrites when it quits. Nothing was changed." >&2
  return 1
}

# TWO WAYS IN, in a prefix NotProton keeps. As this script has always done it, the registry way:
# the decoder into the prefix's system32 and the ten values for PBZ.exe into its registry. Or by a
# NotProton row of the game's own, as NINJA GAIDEN 3's (--plugin or MGVF_FIX_WAY=plugin; --folder
# names the other): the decoder stays in NotProton's plugins folder, NotProton copies it into the
# prefix's system32 at each start and sets the runtime's and the decoder's overrides for the start,
# and the row is switched in the game's Compatibility page. Under NotProton a game's fix goes by
# NotProton's plugins alone (the user, 2026-12-08: the app names this way for every NotProton
# game). The row's way keeps the rest of the fix: the shared Engine fixes row where it shows the
# game the CPU (NotProton's 41303 tool on Rosetta, with the plugin host), elsewhere the CPUID value
# for PBZ.exe in the prefix's registry, which only the Rosetta improvement's ntdll.so reads, and
# the pipeline cache either way. An install that names no way, as one by hand, keeps the way in
# place. The app names the row's way: the window always under NotProton, and the menu-bar agent
# where the row can load the fix (Agent.adoptFound, and the kept games' loop when the fix does not
# read installed). So a fix installed and played the registry way (2026-11-25) stays so while it
# reads installed, and the first repair the agent makes moves it to the row's way, as the user's
# decision of 2026-12-08 has it.
#
# Not played this way yet: the overrides are for every process NotProton starts for the game, not
# for PBZ.exe alone as the registry's are, so a native Visual C++ runtime in the prefix's system32
# would load in those processes too.
#
# AHEAD OF THE GAME (MGVF_FIX_AHEAD): the row, the Engine fixes row and the pipeline cache's library
# and descriptor go into NotProton's plugins folder (gfr_also_ahead below), and nothing into a
# prefix or Steam's launch options. The cache's switch, a launch option, waits for an install once
# Steam has the game and NotProton has made its prefix: the menu-bar agent's (Agent.adoptFound).
# Until then the game starts with the rows the app switches on (RowsByGame), without the cache.
if [ -n "$PFX" ]; then
  GFR_PARTS=("$HERE/notproton-plugins.sh" "$HERE/steam-launch-options.pl" "$DECODER" "$CACHE_LIB" \
    "$HERE/np-plugin-shared.conf" "$HERE/mgf-game-fixes.dll" "$HERE/rawinput-fix.dll")
  . "$HERE/game-fix-row.sh"
  gfs_setup "$PFX" NOTPROTON_MGF_PBZ_DLLS "Visual C++ runtime and H.264 decoder" \
    "The game quits on Wine's Visual C++ runtime, and its menu video stays black." \
    "msvcp140,msvcp140_1,msvcp140_2,msvcp140_atomic_wait,msvcp140_codecvt_ids,vcruntime140,vcruntime140_1,vcruntime140_threads,msmpeg2vdec=n,b" \
    "$DECODER|msmpeg2vdec.dll"
  # Only the row's own files say it is in place (pbz_stage_in), not those it shares with the
  # registry way.
  gfs_present() { pbz_stage_in; }
  # The row's way taken out, by a removal or by an install that moves the fix beside the game: with
  # both shared rows and the Game fix row's loader, wherever an install put them in, whether or not
  # they could go in now. With only those of this runner, an install --folder after the game left
  # the 41303 runner left mgf-engine.dylib and mgf-game-fixes.dll in the plugins folder, named by no
  # descriptor (2026-12-11, in a throwaway home).
  gfr_restore() {
    NP_SHARED_TEMPLATE="$HERE/np-plugin-shared.conf"; NP_SHARED_LIBRARY="$HERE/mgf-engine.dylib"
    NP_SHARED_USES="NOTPROTON_MGF_ENGINE NOTPROTON_MGF_GAME_FIX"; NP_SHARED_LIBRARIES=("$HERE/mgf-game-fixes.dll")
    gfs_restore
  }
  # The raw-input fix as game-fix-row.sh's Game fix row way lays a fix (gfr_payload, gfr_manifest),
  # into the same folder by either way: one line of fix.txt, which has the loader point PBZ.exe's
  # import of GetRawInputDeviceList at the DLL. Steam's Play starts two PBZ.exe, a small starter and
  # the game, and both take the row's loader and the DLL (the loader's log, 2026-12-10); the starter
  # does not import the function, and there the DLL does nothing.
  GFR_EXES="$EXE"; GFR_DLL="$HERE/rawinput-fix.dll"; GFR_REDIRECT="user32.dll:GetRawInputDeviceList"
  PBZ_RAW_DIR="${GFR_DIR:-$NP_PLUGINS/mgf-game-fixes/$APPID}"
  # The Engine fixes row in the game's record, as the registry way has it in its note, and the Game
  # fix row with the raw-input fix; at a removal both, whatever goes in now (pbz_raw_rows).
  if [ "$ROWS_ON" = 1 ] || [ "$ACTION" = --restore ]; then
    NP_SHARED_TEMPLATE="$HERE/np-plugin-shared.conf"; NP_SHARED_LIBRARY="$HERE/mgf-engine.dylib"
    NP_SHARED_USES="NOTPROTON_MGF_ENGINE"
    pbz_raw_rows
  fi
  # What the install says where the raw-input fix does not go in.
  pbz_raw_note() { [ "$RAW_ON" = 1 ] || echo "note: the raw-input fix is not put in here: $RAW_WHY"; }
  # What the row's way needs beside the row, once the game has its prefix.
  gfr_also_install() {
    cache_install || return 1
    if [ "$RAW_ON" = 1 ]; then pbz_raw_in || return 1; else pbz_raw_note; fi
    [ "$ROWS_ON" = 0 ] || return 0
    if ! user_reg_edit "$PFX" set "$ENV_KEY" "$CPUID_NAME" "$CPUID_DATA" || ! user_reg_has_value "$PFX" "$ENV_KEY" "$CPUID_NAME"; then
      echo "error: could not write $CPUID_NAME into $PFX/user.reg" >&2; return 1
    fi
    echo "  the CPUID value written for $EXE only, into the prefix's user.reg"
    if [ "$ROWS_NO_HOST" = 1 ]; then echo "note: not complete: $PBZ_NO_HOST_WHY"; else pbz_ntdll_note; fi
  }
  gfr_also_status() {
    if ! cache_right; then echo "Why: $(cache_why)" >&2; echo half
    elif [ "$ROWS_ON" = 0 ] && ! user_reg_has_value "$PFX" "$ENV_KEY" "$CPUID_NAME"; then
      echo "Why: the CPUID value for $EXE is not in the prefix's registry" >&2; echo half
    elif [ "$ROWS_NO_HOST" = 1 ]; then echo "Why: everything else is in place, but $PBZ_NO_HOST_WHY" >&2; echo half
    elif [ "$RAW_ON" = 1 ]; then pbz_raw_word
    else echo installed; fi
  }
  gfr_also_restore() {
    cache_restore || return 1
    if user_reg_has_value "$PFX" "$ENV_KEY" "$CPUID_NAME"; then user_reg_edit "$PFX" delete "$ENV_KEY" "$CPUID_NAME" || return 1; fi
    return 0
  }
  # Ahead, the pipeline cache's library and descriptor alone, the game having no launch options yet,
  # and the raw-input fix's files; they go out with the row's folder (gfs_restore).
  gfr_also_ahead() {
    case "$1" in
    install)
      cache_lay || return 1
      if [ "$RAW_ON" = 1 ]; then pbz_raw_in; else pbz_raw_note; fi ;;
    restore) cache_restore ;;
    status)
      if ! cache_plugin_ok; then echo "Why: the pipeline cache's library or descriptor is not in NotProton's plugins folder" >&2; echo half
      elif [ "$RAW_ON" = 1 ]; then pbz_raw_word
      else echo installed; fi ;;
    esac
  }
  if [ "$AHEAD" = 0 ] && [ "${GFR_INNER:-0}" != 1 ]; then
    case "$ACTION" in
    install) pbz_preflight || exit 1 ;;
    --restore) pbz_restore_preflight || exit 1 ;;
    esac
  fi
  case "$ACTION" in install|--status|--restore) gfr_main "$0" "$ACTION" "${3:-}" "${1:-}" ;; esac
  # Back here for the registry way: its note of the Engine fixes row again, which game-fix-row.sh
  # (sourcing notproton-plugins.sh afresh) and gfs_setup had set to the row's.
  if [ "$NOTPROTON" = 1 ]; then pbz_rows_setup; fi
fi

case "$ACTION" in
  --status) status; exit 0 ;;
  --restore)
      gone=1
      if [ -n "$PFX" ]; then prefix_stopped "$PFX" || exit 1; fi
      if [ "$NOTPROTON" = 1 ] && [ -f "$JOURNAL" ]; then cache_options preflight >/dev/null || exit 1; fi
      # Asked again here: this removal also runs inside an install that moves the fix to the row's
      # way (game-fix-row.sh), which asked only what an install asks. Not where the row's way is in
      # place too: the rows' switches and their journal are that way's and stay.
      if [ -z "$PFX" ] || ! pbz_stage_in; then pbz_restore_steam || exit 1; fi
      [ "$NOTPROTON" = 0 ] || cache_restore || gone=0
      rows_out=1
      if [ "$NOTPROTON" = 1 ] && { [ -f "$NP_CONF" ] || [ -f "$NP_SWITCHED" ] || [ -f "$NP_JOURNAL" ]; }; then
        if [ -n "$PFX" ] && pbz_stage_in; then
          # The row's way is in place too, and an install is moving the fix there: the record of
          # the switches and their journal are the row's now, under the same names, and stay.
          # Only this way's note goes, and the shared rows' games are written again. The raw-input
          # fix's files and the Game fix row's loader stay with the row's way.
          rm -f "$NP_CONF"; np_shared_write || gone=0
        else
          # With the Engine fixes row, the Game fix row's loader where no other game's row names it
          # (pbz_raw_rows), and the switches from their journal, the Game fix row's among them.
          np_plugins_restore || { gone=0; rows_out=0; }
        fi
      fi
      # The raw-input fix's DLL and fix.txt, from an install of either catalog, whether or not they
      # could go in now. Not where the rows stayed (np_plugins_restore failed, as it does where the
      # launch options cannot be written): the Game fix row is still switched on, and its folder keeps
      # the DLL, fix.txt and the log.
      if [ "$NOTPROTON" = 1 ] && [ "$rows_out" = 1 ]; then pbz_raw_out || gone=0; fi
      decoder_out
      if [ -n "$PFX" ]; then
        while IFS='|' read -r key name data; do
          user_reg_edit "$PFX" delete "$key" "$name" || gone=0
        done < <(values)
      elif cx="$(find_crossover)" && reachable "$BOTTLE" "$cx"; then
        while IFS='|' read -r key name data; do
          wine_in_bottle "$BOTTLE" "$cx" --cx-app reg.exe query "HKEY_CURRENT_USER\\$key" /v "$name" >/dev/null 2>&1 || continue
          wine_in_bottle "$BOTTLE" "$cx" --cx-app reg.exe delete "HKEY_CURRENT_USER\\$key" /v "$name" /f \
            >/dev/null 2>&1 || gone=0
        done < <(values)
      else
        gone=0
      fi
      if [ "$gone" = 1 ]; then
        echo "removed the values for $EXE and put CrossOver's msmpeg2vdec.dll back"
        echo "restored"
      else
        echo "warning: some of the values for $EXE could not be taken out; --status says which state is left." >&2
        echo "restored-except-registry"
      fi
      exit 0 ;;
  install) ;;
  *) usage ;;
esac

pbz_preflight || exit 1
if [ "$ROWS_ON" = 1 ]; then np_plugins_preflight || exit 1; fi
[ -d "$SYS" ] || { echo "error: no system32 here yet -- run the game once first" >&2; exit 1; }
# Only CrossOver's own file is kept aside: ours, from an earlier install, is not
# an original to put back.
if [ -f "$SYS/msmpeg2vdec.dll" ] && [ ! -f "$SYS/msmpeg2vdec.dll.mgvf-stock" ] && ! decoder_placed; then
  mv "$SYS/msmpeg2vdec.dll" "$SYS/msmpeg2vdec.dll.mgvf-stock"
fi
cp "$DECODER" "$SYS/msmpeg2vdec.dll"
echo "  msmpeg2vdec.dll  <- msmpeg2vdec-sw.dll"

if [ -n "$PFX" ]; then
  while IFS='|' read -r key name data; do
    # Written and then read back, as install-ng3-fix.sh does.
    if ! user_reg_edit "$PFX" set "$key" "$name" "$data" \
       || ! user_reg_has_value "$PFX" "$key" "$name"; then
      echo "error: could not write $name into $PFX/user.reg" >&2
      exit 1
    fi
  done < <(values)
  echo "  $COUNT values written for $EXE only, into the prefix's user.reg"
  [ "$NOTPROTON" = 0 ] || cache_install || exit 1
  if [ "$ROWS_ON" = 1 ]; then
    np_plugins_install || exit 1
    if [ "$RAW_ON" = 1 ]; then pbz_raw_in || exit 1; fi
  elif [ "$ROWS_NO_HOST" = 1 ]; then echo "note: not complete: $PBZ_NO_HOST_WHY"
  elif [ "$NOTPROTON" = 1 ]; then
    # Without the row, only the Rosetta improvement's ntdll.so reads the value.
    pbz_ntdll_note
  fi
else
  cx="$(find_crossover)" || { echo "error: no CrossOver found in /Applications" >&2; exit 1; }
  reachable "$BOTTLE" "$cx" || { echo "error: this bottle cannot run reg.exe, so nothing was written." >&2; exit 1; }
  while IFS='|' read -r key name data; do
    if ! wine_in_bottle "$BOTTLE" "$cx" --cx-app reg.exe add "HKEY_CURRENT_USER\\$key" \
           /v "$name" /d "$data" /f >/dev/null 2>&1 \
       || ! wine_in_bottle "$BOTTLE" "$cx" --cx-app reg.exe query "HKEY_CURRENT_USER\\$key" \
           /v "$name" >/dev/null 2>&1; then
      echo "error: could not write $name" >&2
      exit 1
    fi
  done < <(values)
  echo "  $COUNT values written for $EXE only, through the bottle"
  # The values do nothing under CrossOver's own ntdll.
  /usr/bin/grep -aqF "$CPUID_NAME" "$cx/lib/wine/x86_64-unix/ntdll.so" 2>/dev/null \
    || echo "note: this CrossOver's ntdll.so does not read $CPUID_NAME; put the Rosetta improvement in it."
fi
[ "$RAW_ON" = 1 ] || echo "note: the raw-input fix is not put in here: $RAW_WHY"
echo "installed"
