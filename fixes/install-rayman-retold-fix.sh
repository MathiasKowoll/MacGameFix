#!/usr/bin/env bash
#
# Install the Rayman Legends Retold particle fix.
#
#     install-rayman-retold-fix.sh <game folder>            install
#     install-rayman-retold-fix.sh <game folder> --status   report
#     install-rayman-retold-fix.sh <game folder> --restore  undo
#     install-rayman-retold-fix.sh <game folder> --install --plugin   install, loaded by NotProton
#
# The folder is the one Steam installed, holding RaymanLegendsRetold_steam.exe.
#
# TWO WAYS IN. Beside the game, as a proxy of its amd_ags_x64.dll: everywhere, and the only way
# on CrossOver. Or loaded by NotProton's "Game fix" row, with nothing put in the game's folder
# (--plugin, or MGVF_FIX_WAY=plugin; game-fix-row.sh says where that can be done): a file
# verification or a game update in Steam then leaves the fix alone, and the Engine fixes row,
# which the game needs to start in NotProton, comes with it. One way at a time: an
# install that names the other way (--folder, MGVF_FIX_WAY=folder) takes this one out first,
# one that names none keeps the way in place, --status says which that is ("way: ..."), and
# --restore takes out whichever is.
#
# WHAT IT FIXES. Glows, light shafts and sparks -- around lums, portals and
# cages -- are drawn away from where they belong: blurred discs beside their
# object, or large bright polygons and streaks that burst out for a frame and
# change every frame. The rest of the picture is right, and the game runs at
# full speed.
#
# The game fetches each particle's position and direction in the vertex shader
# from three-float (R32G32B32_FLOAT) buffer views, and D3DMetal reads such a
# view as if it held two floats an element, so every particle after the first
# is placed with another particle's numbers. The fix copies those buffers into
# four-float ones as the game makes its views, and makes the views there; no
# shader is changed. legacy/wiki/Rayman-Legends-Retold.md has the measurements.
#
# THE CARRIER IS THE GAME'S OWN. amd_ags_x64.dll is AMD's GPU services library,
# the game imports it statically, and its exports are forwarded straight back
# to the renamed original. Nothing is redistributed, no registry key is written
# and no CrossOver file is copied.
#
# SPDX-License-Identifier: GPL-3.0-or-later
#
# MGVF-SCOPE: folder
# MGVF-GAME: Rayman Legends Retold | RaymanLegendsRetold_steam.exe |
# MGVF-WHY: Glows and sparks burst into large bright shapes that flicker. The fix hands the game's three-float particle buffers to D3DMetal as four-float ones, which it reads correctly. The game has Denuvo: in NotProton it starts with the Engine fixes row on, which the fix brings when NotProton loads it.
# MGVF-WAYS: folder plugin
# MGVF-LOG: rayman-retold-fix.log

set -euo pipefail

usage() { sed -n '3,38p' "$0" >&2; exit 1; }
[ $# -ge 1 ] || usage

GAME="$1"
MODE="${2:---install}"
if [ "${MGVF_STATUS_ONLY:-0}" = 1 ]; then MODE=--status; fi
WAY="${MGVF_FIX_WAY:-}"
case "${3:-}" in --plugin) WAY=plugin ;; --folder) WAY=folder ;; "") ;; *) usage ;; esac
case "$WAY" in folder|plugin|"") ;; *) usage ;; esac
HERE="$(cd "$(dirname "$0")" && pwd)"

BIN="$GAME"
LIVE="$BIN/amd_ags_x64.dll"
REAL="$BIN/amd_ags_x64_real.dll"
PROXY="$HERE/amd_ags_x64-rayman.dll"
EXPORTS="$HERE/pe.pl"
MARKER='rayman-retold-fix.log'

is_ours() { [ -f "$1" ] && LC_ALL=C grep -qa "$MARKER" "$1"; }

# The same question asked a way that cannot go stale: our proxy forwards every
# export to amd_ags_x64_real, so the EXPORT table carries one
# "amd_ags_x64_real.<symbol>" string per forwarder. A genuine library never
# forwards to its own _real variant. Markers are for reporting; this is what the
# destructive step is allowed to rely on.
#
# The pattern is the prefix with its dot and NOT the ".dll" spelling, which
# never appears in the file: build-proxy.sh emits pure forwarders and no import
# descriptor, so the old test could not match, ever, and degenerated into the
# marker check it was written to outlive.
looks_like_ours() {
  [ -f "$1" ] || return 1
  is_ours "$1" && return 0
  LC_ALL=C grep -qaF "amd_ags_x64_real." "$1"
}

[ -f "$BIN/RaymanLegendsRetold_steam.exe" ] || {
  echo "error: no 'RaymanLegendsRetold_steam.exe' in $GAME" >&2
  echo "       Pick the folder Rayman Legends Retold is installed in." >&2
  exit 1
}

# What the row's way is made of, each named here: the app carries the files its installers name,
# and an install by the row refuses when one is not beside this script.
GFR_PARTS=("$HERE/notproton-plugins.sh" "$HERE/np-plugin-shared.conf" "$HERE/np-plugin-game-fix.conf"
           "$HERE/mgf-game-fixes.dll" "$HERE/mgf-engine.dylib" "$HERE/steam-launch-options.pl")
. "$HERE/game-fix-row.sh"
# Its install by the row lays down files alone once the switches are in the launch options, so
# the agent may run it with Steam open (np_files_only_gate; opted in, 2026-12-14).
NP_FILES_WITH_STEAM_OPEN=1
gfr_setup "$GAME" "RaymanLegendsRetold_steam.exe" "$PROXY"
# THE ENGINE FIXES ROW COMES WITH THE ROW'S WAY. The game has Denuvo, and in NotProton it does
# not start without the Engine fixes row (np-plugin-shared.conf, NOTPROTON_MGF_ENGINE; the
# author's word, 2026-12-07). So where NotProton loads this fix, the install brings that row
# as well, the way Forza Horizon 6's does: the game is one of the row's games, mgf-engine.dylib
# is kept in the plugins folder, and the first install switches both rows on. An install from
# before the row came with it reads half until the next one, which switches the row on, once;
# from then on the switch is the player's, like the other. A switch the player had put in
# before is left as it was by a restore (steam-launch-options.pl keeps what was there).
# Beside the game nothing is written into NotProton: there the row is the one NotProton offers
# on the game's page. Under NotProton's CrossOver 26 tool the row's record names other tools,
# so NotProton neither shows nor loads it there; the game was not started under that tool.
if [ -n "$GFR_APPID" ]; then
  NP_SHARED_USES="NOTPROTON_MGF_ENGINE $GFR_ROW"
  NP_SHARED_LIBRARIES=("$HERE/mgf-engine.dylib")
fi
# AHEAD OF THE GAME (game-fix-row.sh, notproton-game-fixes-ahead.sh; 2026-12-08): only the row's
# part, in NotProton's plugins folder, as for the installers that call gfr_main, with the Engine
# fixes row above: --list names both rows, and the app switches both on once Steam has the game.
if gfr_ahead; then gfr_main_ahead "$MODE"; exit $?; fi
# With no way named, an install keeps the way that is in place: the agent installs again after a
# new catalog, and must not move a fix from NotProton's plugins folder into the game's. With
# neither in place, beside the game.
if [ -z "$WAY" ]; then if gfr_present; then WAY=plugin; else WAY=folder; fi; fi

# The proxy beside the game: installed, outdated, broken, half or absent.
folder_status() {
  # An older build of ours is "outdated": it works, and installing again
  # replaces it with this one. The agent does that after a new catalog.
  if is_ours "$LIVE" && [ -f "$REAL" ]; then
    if cmp -s "$LIVE" "$PROXY"; then echo installed
    else echo "an older build of the fix is in place; installing again brings this one" >&2; echo outdated; fi
  elif is_ours "$LIVE"; then echo broken
  elif [ ! -f "$LIVE" ] && [ -f "$REAL" ]; then echo half
  else echo absent; fi
}

# The game's own DLL back in its place. 0 when it is, or when nothing of ours was there.
folder_restore() {
  # mv -f overwrites, so the original goes back in one step. Removing $LIVE
  # first would open a window where neither file is in place, and being
  # interrupted inside it left a state that neither --restore nor --install
  # would touch afterwards.
  if [ -f "$REAL" ] && ! looks_like_ours "$REAL" \
       && { looks_like_ours "$LIVE" || [ ! -e "$LIVE" ]; }; then
    mv -f "$REAL" "$LIVE"
    echo "restored — the game is back to its own amd_ags_x64"
  elif looks_like_ours "$LIVE"; then
    # Our proxy is here and the game's own DLL is not saved anywhere. There is
    # nothing to put back, and saying "nothing of ours is installed" about a
    # file that is plainly ours sends the reader looking in the wrong place.
    echo "our proxy is installed, but the game's own amd_ags_x64.dll is not saved here." >&2
    echo "  Verify the game files in Steam to get it back, then run --install." >&2
    return 1
  else
    echo "nothing of ours is in the game's folder"
  fi
}

case "$MODE" in
--status)
  # Whether the fix can go in by NotProton's row here, for the app's choice of way.
  if gfr_can; then echo "plugin: yes"; else echo "plugin: no: $GFR_WHY"; fi
  gfr_say_tool
  folder="$(folder_status)"; row="$(gfr_status)"
  if [ "$row" != absent ] && [ "$folder" != absent ]; then
    echo "Why: the fix is in place both ways, beside the game and in NotProton's plugins folder" >&2
    echo half
  elif [ "$row" != absent ]; then echo "way: plugin"; echo "$row"
  elif [ "$folder" != absent ]; then echo "way: folder"; echo "$folder"
  else echo absent; fi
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
  # One way at a time: the proxy beside the game goes first, or the fix would load twice.
  if [ "$(folder_status 2>/dev/null)" != absent ]; then folder_restore || exit 1; fi
  gfr_install || exit 1
  echo
  echo "installed"
  echo "  NotProton loads the fix into the game; nothing of it is in the game's folder"
  echo "  The Engine fixes row, which the game needs to start, comes with it"
  exit 0
fi
# Beside the game: the row's way goes first, for the same reason.
gfr_restore || exit 1

if is_ours "$LIVE" && [ -f "$REAL" ]; then
  if cmp -s "$LIVE" "$PROXY"; then
    echo "the fix is already installed, nothing to do"
    exit 0
  fi
  # An older build of ours: the game's own DLL stays where it was saved, and
  # only our file is replaced, once this build forwards everything it exports.
  if looks_like_ours "$REAL"; then
    echo "error: $REAL is not the game's own DLL. Verify the game files in Steam, then run this again." >&2
    exit 1
  fi
  if ! real_exports="$(/usr/bin/perl "$EXPORTS" exports "$REAL" 2>&1)" \
     || ! proxy_exports="$(/usr/bin/perl "$EXPORTS" exports "$PROXY" 2>&1)"; then
    echo "error: cannot read the exports to compare; the older build stays in place" >&2; exit 1
  fi
  missing="$(comm -23 <(printf '%s\n' "$real_exports" | sort) \
                      <(printf '%s\n' "$proxy_exports" | sort))"
  if [ -n "$missing" ]; then
    echo "error: the game's own amd_ags_x64 exports symbols this build of the fix does not;" >&2
    echo "       the older build stays in place:" >&2
    echo "$missing" | head -8 | sed 's/^/       /' >&2
    exit 1
  fi
  cp "$PROXY" "$LIVE.new" && mv -f "$LIVE.new" "$LIVE" || {
    rm -f "$LIVE.new"; echo "error: could not replace the older build of the fix" >&2; exit 1; }
  echo "updated: an older build of the fix was in place; it is now this release's"
  exit 0
fi

echo "[1/3] checking amd_ags_x64.dll"
[ -f "$LIVE" ] || { echo "error: no amd_ags_x64.dll in $BIN" >&2; exit 1; }
if is_ours "$LIVE"; then
  echo "error: $LIVE is already a proxy but $REAL is gone." >&2
  echo "       Verify the game files in Steam, then run this again." >&2
  exit 1
fi

echo "[2/3] checking the proxy forwards everything the original exports"
if ! real_exports="$(/usr/bin/perl "$EXPORTS" exports "$LIVE" 2>&1)"; then
  echo "error: cannot read the exports of $LIVE" >&2; exit 1
fi
if ! proxy_exports="$(/usr/bin/perl "$EXPORTS" exports "$PROXY" 2>&1)"; then
  echo "error: cannot read the exports of $PROXY" >&2; exit 1
fi
missing="$(comm -23 <(printf '%s\n' "$real_exports" | sort) \
                    <(printf '%s\n' "$proxy_exports" | sort))"
if [ -n "$missing" ]; then
  echo "error: this build's amd_ags_x64 exports symbols the shipped proxy does not:" >&2
  echo "$missing" | head -8 | sed 's/^/       /' >&2
  echo "       The game has been updated; rebuild the proxy against it." >&2
  exit 1
fi

echo "[3/3] installing"
# What must never happen is moving a PROXY onto the saved original: that
# destroys the only copy of the game's own DLL. What is merely untidy is a
# leftover $REAL sitting beside a genuine $LIVE, which is exactly what a Steam
# file verification or a game patch leaves behind -- there the genuine library
# is the live one, and saving it over the stale copy is the right move.
#
# An earlier version of this refused on "$REAL exists" alone. That is the wrong
# question: it locked the ordinary post-verification state out of both install
# and restore, with no way back.
if looks_like_ours "$LIVE"; then
  echo "error: $LIVE is already a proxy, so the game's own DLL is not here to save." >&2
  echo "       Run --restore, or verify the game files in Steam, then try again." >&2
  exit 1
fi
if [ -e "$REAL" ]; then
  echo "  $REAL was left over from before; $LIVE is the game's own, so it replaces it"
fi
mv -f "$LIVE" "$REAL"
cp "$PROXY" "$LIVE" || { mv -f "$REAL" "$LIVE"; echo "error: could not install" >&2; exit 1; }
echo
echo "installed"
echo "  the game's own amd_ags_x64.dll is now amd_ags_x64_real.dll"
echo "  and every one of its exports reaches it"
