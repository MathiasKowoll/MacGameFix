#!/usr/bin/env bash
#
# Install the God of War (2018) depth fix.
#
#     install-gow-fix.sh <game folder>            install
#     install-gow-fix.sh <game folder> --status   report
#     install-gow-fix.sh <game folder> --restore  undo
#     install-gow-fix.sh <game folder> --install --plugin   install, loaded by NotProton
#
# White specks cover the characters in dim light: the G-buffer pass tests depth
# with EQUAL against a prepass, and the translated shaders do not reproduce the
# prepass depth to the last bit. The fix creates that depth test as
# GREATER_EQUAL; see gow-depth-fix.c. Measured on DXMT under Rosetta and under
# FEX: specks without it, none with it. Played on D3DMetal under Rosetta as well:
# it needs neither backend in particular.
#
# It rides on libSceJobManager.dll, which the game imports and no runner ships,
# so no DLL override is needed under any launcher, and nothing is copied out of
# CrossOver: a DXMT or D3DMetal update needs nothing done here.
#
# gow-depth-fix.ini beside the game says what an EQUAL test becomes:
# greater_equal (the fix, written by default), less_equal, or off, and for which
# stencil references (stencil_refs, default 0x01, 0x03: characters and small
# objects, not the grass and leaves). A value someone chose is kept across
# reinstalls; an ini without stencil_refs gets the default.
#
# TWO WAYS IN. Beside the game, as a proxy of its libSceJobManager.dll: everywhere, and the only way on
# CrossOver. Or loaded by NotProton's "Game fix" row, with nothing of the fix's code put in the
# game's folder (--plugin, or MGVF_FIX_WAY=plugin; game-fix-row.sh says where that can be done):
# a file verification or a game update in Steam then leaves the fix alone. One way at a time: an
# install that names the other way (--folder, MGVF_FIX_WAY=folder) takes this one out first, one
# that names none keeps the way in place, --status says which that is ("way: ..."), and
# --restore takes out whichever is.
#
# SPDX-License-Identifier: GPL-3.0-or-later
#
# MGVF-SCOPE: folder
# MGVF-GAME: God of War | GoW.exe |
# MGVF-WHY: White specks on characters in dim light: an EQUAL depth test after a prepass, which the translated shaders do not match bit for bit.
# MGVF-WAYS: folder plugin
# MGVF-LOG: gow-depth-fix.log
# MGVF-CREDIT: The author of "God Of War 2018 White Dot Fix (through Crossover)" on r/macgaming (the depth test behind the specks)
# MGVF-CREDIT: tombirdQAQ (the stencil references: the fix only for the characters) | https://github.com/tombirdQAQ

set -euo pipefail

usage() { sed -n '3,8p' "$0" >&2; exit 1; }
[ $# -ge 1 ] || usage

GAME="$1"
MODE="${2:---install}"
# See install-p5s-bridge.sh: a read-only caller must never land on --install.
if [ "${MGVF_STATUS_ONLY:-0}" = 1 ]; then MODE=--status; fi
WAY="${MGVF_FIX_WAY:-}"
case "${3:-}" in --plugin) WAY=plugin ;; --folder) WAY=folder ;; "") ;; *) usage ;; esac
case "$WAY" in folder|plugin|"") ;; *) usage ;; esac
HERE="$(cd "$(dirname "$0")" && pwd)"

LIVE="$GAME/libSceJobManager.dll"
REAL="$GAME/libSceJobManager_real.dll"
PROXY="$HERE/libSceJobManager-gow.dll"
EXPORTS="$HERE/pe.pl"
INI="$GAME/gow-depth-fix.ini"
MARKER='gow-depth-fix.log'

is_ours() { [ -f "$1" ] && LC_ALL=C grep -qa "$MARKER" "$1"; }

[ -f "$GAME/GoW.exe" ] || {
  echo "error: no GoW.exe in $GAME" >&2
  echo "       Pick the folder God of War is installed in (usually GodOfWar)." >&2
  exit 1
}

# The settings file as an install writes it the first time.
default_ini() {
  printf '# God of War depth fix (MacGameVideoFix): what an EQUAL depth test becomes.\n# greater_equal (the fix), less_equal, or off.\nequal_depth = greater_equal\n# For which stencil references: 0x01, 0x03 (characters and small objects; the\n# default), all (every draw: grass and leaves turn into solid cards), or none.\nstencil_refs = 0x01, 0x03\n'
}

# What the row's way is made of, each named here: the app carries the files its installers name,
# and an install by the row refuses when one is not beside this script.
GFR_PARTS=("$HERE/notproton-plugins.sh" "$HERE/np-plugin-shared.conf" "$HERE/np-plugin-game-fix.conf"
           "$HERE/mgf-game-fixes.dll" "$HERE/steam-launch-options.pl")
. "$HERE/game-fix-row.sh"
# Its install by the row lays down files alone once the switches are in the launch options, so
# the agent may run it with Steam open (np_files_only_gate; opted in, 2026-12-14).
NP_FILES_WITH_STEAM_OPEN=1
gfr_setup "$GAME" "GoW.exe" "$PROXY"
# AHEAD OF THE GAME (game-fix-row.sh, notproton-game-fixes-ahead.sh; 2026-12-08): only the row's
# part, in NotProton's plugins folder, as gfr_main_ahead does it for the installers that call
# gfr_main, and the settings file the DLL reads beside itself. One a later install finds there
# is kept, with the value someone chose. There is no game folder to touch.
if gfr_ahead; then
  if [ "$MODE" = --install ]; then
    out="$(gfr_main_ahead --install)" || { printf '%s\n' "$out"; exit 1; }
    [ -f "$GFR_DIR/gow-depth-fix.ini" ] || default_ini > "$GFR_DIR/gow-depth-fix.ini" || exit 1
    printf '%s\n' "$out"; exit 0
  fi
  gfr_main_ahead "$MODE"; exit $?
fi
# With no way named, an install keeps the way that is in place: the agent installs again after a
# new catalog, and must not move a fix from NotProton's plugins folder into the game's. With
# neither in place, beside the game.
if [ -z "$WAY" ]; then if gfr_present; then WAY=plugin; else WAY=folder; fi; fi

# The proxy beside the game: installed, outdated, broken, half or absent.
folder_status() {
  if is_ours "$LIVE" && [ -f "$REAL" ]; then
    # An older build of ours still works, and installing again brings the
    # current one: "outdated".
    if cmp -s "$LIVE" "$PROXY"; then echo installed
    else echo "an older build of the fix is in place; installing again brings this one" >&2; echo outdated; fi
  elif is_ours "$LIVE"; then echo broken
  elif [ ! -f "$LIVE" ] && [ -f "$REAL" ]; then echo half
  else echo absent; fi
}

# The game's own DLL back in its place. 0 when it is, or when nothing of ours was there.
folder_restore() {
  if [ -f "$REAL" ]; then
    mv -f "$REAL" "$LIVE"
    echo "restored -- the game is back to its own libSceJobManager.dll"
  else
    echo "nothing to restore"
  fi
  rm -f "$INI" "$GAME/$MARKER"
}

case "$MODE" in
--status)
  # Whether the fix can go in by NotProton's row here, for the app's choice of way.
  if gfr_can; then echo "plugin: yes"; else echo "plugin: no: $GFR_WHY"; fi
  gfr_say_tool
  folder="$(folder_status | /usr/bin/grep -E '^(installed|outdated|absent|half|broken)$' | head -1)"; row="$(gfr_status)"
  if [ "$row" != absent ] && [ "$folder" != absent ]; then
    echo "Why: the fix is in place both ways, beside the game and in NotProton's plugins folder" >&2
    echo half
  elif [ "$row" != absent ]; then echo "way: plugin"; echo "$row"
  elif [ "$folder" != absent ]; then echo "way: folder"; folder_status
  else folder_status; fi
  exit 0
  ;;
--restore)
  gfr_restore || exit 1
  folder_restore || exit 1
  exit 0
  ;;
--install) ;;
*) usage ;;
esac

if [ "$WAY" = plugin ]; then
  gfr_can || { echo "error: the fix cannot be loaded by NotProton here: $GFR_WHY." >&2
               echo "       Nothing was changed. With --folder it goes beside the game." >&2; exit 1; }
  # Files only, with Steam open (the agent, MGVF_FILES_ONLY): refused here if a switch is missing.
  np_files_only_gate
  # The settings someone chose go along: the DLL reads them beside itself.
  kept_ini=""; if [ -f "$INI" ]; then kept_ini="$(cat "$INI")"; fi
  # One way at a time: the proxy beside the game goes first, or the fix would load twice.
  if [ "$(folder_status 2>/dev/null | /usr/bin/grep -E '^(installed|outdated|absent|half|broken)$' | head -1)" != absent ]; then folder_restore || exit 1; fi
  # The file beside the fix wins, unless it is still the default one: a fix laid down ahead
  # (notproton-game-fixes-ahead.sh) writes that before anyone chose anything, and a library Steam
  # could not see then may hold a copy beside the game with a setting someone chose (2026-12-08).
  # Written before fix.txt names the DLL, and renamed into place (gfr_files): with Steam open the
  # game can start while its fix goes in (2026-12-14), and finds the settings chosen for it.
  gfr_files() {
    local ini="$GFR_DIR/gow-depth-fix.ini"
    if [ ! -f "$ini" ] || { [ -n "$kept_ini" ] && [ "$(cat "$ini")" = "$(default_ini)" ]; }; then
      if [ -n "$kept_ini" ]; then printf '%s\n' "$kept_ini" > "$ini.mgf-new"; else default_ini > "$ini.mgf-new"; fi \
        && mv -f "$ini.mgf-new" "$ini" || { /bin/rm -f "$ini.mgf-new"; return 1; }
    fi
  }
  gfr_install || exit 1
  echo "  $(/usr/bin/sed -n 's/^equal_depth[[:space:]]*=[[:space:]]*/equal_depth = /p' "$GFR_DIR/gow-depth-fix.ini" | head -1), in gow-depth-fix.ini beside the fix in NotProton's plugins folder"
  echo
  echo "installed"
  echo "  NotProton loads the fix into the game; none of its code is in the game's folder"
  exit 0
fi
# Beside the game: the row's way goes first, for the same reason. The settings someone chose
# there come along.
if [ -n "$GFR_DIR" ] && [ -f "$GFR_DIR/gow-depth-fix.ini" ] && [ ! -f "$INI" ]; then cp -p "$GFR_DIR/gow-depth-fix.ini" "$INI"; fi
gfr_restore || exit 1

if is_ours "$LIVE" && [ -f "$REAL" ] && cmp -s "$LIVE" "$PROXY" && [ -f "$INI" ]; then
  echo "the fix is already installed, nothing to do"
  exit 0
fi
if is_ours "$LIVE" && [ ! -f "$REAL" ]; then
  echo "error: $LIVE is already the fix but $REAL is gone." >&2
  echo "       Verify the game files in Steam, then run this again." >&2
  exit 1
fi
# The saved original must never be overwritten (see install-sm2-fix.sh).
if ! is_ours "$LIVE" && [ -f "$REAL" ]; then
  echo "error: $REAL already exists and $LIVE is not this fix." >&2
  echo "       Run this with --restore first, or verify the game files in Steam." >&2
  exit 1
fi

if ! is_ours "$LIVE"; then
  echo "[1/3] checking the proxy forwards everything the game imports"
  if ! live_exports="$(/usr/bin/perl "$EXPORTS" exports "$LIVE" 2>&1)"; then
    echo "error: cannot read the exports of $LIVE" >&2
    exit 1
  fi
  proxy_exports="$(/usr/bin/perl "$EXPORTS" exports "$PROXY")"
  missing="$(comm -23 <(printf '%s\n' "$live_exports" | sort) <(printf '%s\n' "$proxy_exports" | sort))"
  if [ -n "$missing" ]; then
    echo "error: this build's libSceJobManager exports symbols the shipped proxy does not:" >&2
    echo "$missing" | sed 's/^/       /' >&2
    exit 1
  fi
else
  echo "[1/3] the fix's libSceJobManager.dll is in place"
fi

echo "[2/3] settings"
if [ -f "$INI" ]; then
  echo "  keeping $(basename "$INI"): $(sed -n 's/^equal_depth[[:space:]]*=[[:space:]]*//p' "$INI" | head -1)"
else
  default_ini > "$INI.new"
  mv -f "$INI.new" "$INI"
  echo "  equal_depth = greater_equal, stencil_refs = 0x01, 0x03"
fi

echo "[3/3] installing"
if is_ours "$LIVE"; then
  if ! cmp -s "$LIVE" "$PROXY"; then
    # The original stays under $REAL; only our own file is replaced.
    cp "$PROXY" "$LIVE.new" && mv -f "$LIVE.new" "$LIVE" || {
      rm -f "$LIVE.new"; echo "error: could not replace the older fix DLL" >&2; exit 1; }
  fi
else
  # The original is moved aside before anything is written over it
  # (see install-p5s-bridge.sh for the failure this order prevents).
  mv -f "$LIVE" "$REAL" || { echo "error: could not move the original aside; nothing was changed" >&2; exit 1; }
  [ -f "$REAL" ] || { echo "error: the original is not where it should be; refusing to write" >&2; exit 1; }
  cp "$PROXY" "$LIVE" || {
    echo "error: could not install the fix; putting the original back" >&2
    mv -f "$REAL" "$LIVE" || echo "       and that failed too -- it is at $REAL" >&2
    exit 1
  }
fi
echo
echo "installed"
echo "  EQUAL depth tests are loosened for characters; the game writes $MARKER beside itself"
