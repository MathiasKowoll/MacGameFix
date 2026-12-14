#!/usr/bin/env bash
#
# Install the Nioh 3 video bridge.
#
#     install-nioh3-bridge.sh <game folder>            install
#     install-nioh3-bridge.sh <game folder> --status   report
#     install-nioh3-bridge.sh <game folder> --restore  undo
#     install-nioh3-bridge.sh <...> --install --plugin   install, loaded by NotProton (game-fix-row.sh)
#
# Separate from install-nioh-bridge.sh despite the family name, because almost
# nothing is shared. Nioh and Nioh 2 are DXMT titles fixed by the Persona 5
# Strikers bridge riding on GfeSDK.dll. Nioh 3 is D3D12 on D3DMetal and is
# fixed by the DYNASTY WARRIORS bridge riding on amd_ags_x64.dll. Same series,
# different fault, different code.
#
# The carrier name collides with Persona 5 Strikers', which uses a different
# bridge -- so the shipped proxy is kept as amd_ags_x64-nioh3.dll and only
# takes the plain name once it is in the game's folder. The two games' AGS
# builds do not even export the same symbols.
#
# THE CURSOR. In play, Nioh 3 re-centres the cursor the way A.O.T. 3 DEMO does (same Koei Tecmo
# engine): SetCursorPos to where the cursor already is, again and again, and Wine 11.21's server
# queues a WM_MOUSEMOVE for each (setcursorpos.c says the whole of it, and where Proton fixed it).
# Loaded by NotProton's Game fix row, setcursorpos.dll skips the calls that would not move the
# cursor (GFR_MORE). By hand on 2026-12-08: 34,603 calls skipped and 667 passed on in 16 minutes
# of play, which felt smoother; some crackle in the sound stayed. Nioh 3 never froze as the demo
# does. Beside the game, and on CrossOver, there is the bridge alone.
#
# SPDX-License-Identifier: GPL-3.0-or-later
#
# WHAT THIS SCRIPT IS FOR, in a form something other than a human can read.
#
# One MGVF-GAME line per title this installer serves -- four of them serve more
# than one, which the manifest could not express before. The fields are the
# game's name, its shipping executable, and where the carrier sits relative to
# the game folder (empty means the folder itself). The executable is the
# identity: there is no AppID anywhere in this project, and the folder name is
# Valve's to choose -- Mortal Shell 2 installs into one called Sparta.
#
# runtime/check-builds.sh checks these against the app's own table, so the two
# copies cannot drift apart in silence.
#
# MGVF-SCOPE: folder
# MGVF-GAME: Nioh 3 | Nioh3.exe | 
# MGVF-WHY: Cutscene runs with sound, picture black. Same bridge as DYNASTY WARRIORS on a different carrier; its VP9 is decoded by the fix's own reader, since Preview's decoder draws magenta blocks into it. By NotProton's Game fix row, a SetCursorPos that is not made when the cursor is already there spares the game a message for each re-centring in play.
# MGVF-LOG: setcursorpos.log
# MGVF-WAYS: folder plugin

set -euo pipefail

usage() { sed -n '3,21p' "$0" >&2; exit 1; }
[ $# -ge 1 ] || usage

GAME="$1"
MODE="${2:---install}"
# A read-only caller (scripts/support-bundle.sh) sets MGVF_STATUS_ONLY=1. The
# default above is the DESTRUCTIVE branch, so without this the read-only
# property of a whole support bundle rests on the literal --status never being
# lost from one line of one other script. Structural beats positional.
if [ "${MGVF_STATUS_ONLY:-0}" = 1 ]; then MODE=--status; fi
HERE="$(cd "$(dirname "$0")" && pwd)"

LIVE="$GAME/amd_ags_x64.dll"
REAL="$GAME/amd_ags_x64_real.dll"
PROXY="$HERE/amd_ags_x64-nioh3.dll"
# Its cutscenes are VP9 in WebM. CrossOver Preview 27 decodes them through
# VideoToolbox with magenta blocks in the bright areas; a software decode of the
# same file is clean (2026-10-14). The reader decodes them itself, and the
# marker tells the bridge to ask it first -- Media Foundation opens these files,
# so a fallback alone would never reach it.
READER="$HERE/mgvf-asf-reader.dll"
READER_LICENCES="$HERE/mgvf-asf-reader-LICENCES.md"
LIVE_READER="$GAME/mgvf-asf-reader.dll"
LIVE_LICENCES="$GAME/mgvf-asf-reader-LICENCES.md"
FIRST="$GAME/mgvf-own-decoder-first.txt"
FIRST_TEXT="Ask the fix's own reader before the engine's decoder (MacGameVideoFix)."
EXPORTS="$HERE/pe.pl"
MARKER='dwo-video-bridge.log'

is_ours() { [ -f "$1" ] && LC_ALL=C grep -qa "$MARKER" "$1"; }

[ -f "$GAME/Nioh3.exe" ] || {
  echo "error: no Nioh3.exe in $GAME" >&2
  echo "       Pick the folder Nioh 3 is installed in." >&2
  exit 1
}

# TWO WAYS IN. Beside the game, as this script has always put it: everywhere, and the only way on
# CrossOver. Or loaded by NotProton's "Game fix" row, with none of the fix's code in the game's
# folder (--plugin or MGVF_FIX_WAY=plugin; --folder names the other), so that a file verification
# or a game update in Steam leaves the fix alone. game-fix-row.sh does that part, and says where
# it can be done; an install that names no way keeps the one in place. The files it uses are
# named here: the app carries what its installers name.
GFR_PARTS=("$HERE/notproton-plugins.sh" "$HERE/np-plugin-shared.conf" "$HERE/np-plugin-game-fix.conf"
           "$HERE/mgf-game-fixes.dll" "$HERE/steam-launch-options.pl" "$HERE/setcursorpos.dll")
# The marker goes with the fix in NotProton's plugins too: the bridge looks for it beside itself.
GFR_NOTES=("$(basename "$FIRST")|$FIRST_TEXT")
. "$HERE/game-fix-row.sh"
# Its install by the row lays down files alone once the switches are in the launch options, so
# the agent may run it with Steam open (np_files_only_gate; opted in, 2026-12-14).
NP_FILES_WITH_STEAM_OPEN=1
# The cursor's fix, loaded beside the bridge with the game's import of SetCursorPos pointed at it.
GFR_MORE=("$HERE/setcursorpos.dll|Nioh3.exe|user32.dll:SetCursorPos")
gfr_setup "$GAME" "Nioh3.exe" "$PROXY" "$READER"
gfr_main "$0" "$MODE" "${3:-}" "$GAME"

case "$MODE" in
--status)
  if is_ours "$LIVE" && [ -f "$REAL" ]; then
    # A missing reader or setting is a repair; an older bridge or reader, an update.
    if [ ! -f "$LIVE_READER" ] || [ ! -f "$FIRST" ]; then
      echo "a file of the fix is missing; install again" >&2; echo broken
    elif cmp -s "$LIVE" "$PROXY" && cmp -s "$LIVE_READER" "$READER"; then echo installed
    else echo "an older build of the fix is in place; installing again brings this one" >&2; echo outdated; fi
  elif is_ours "$LIVE"; then echo broken
  elif [ ! -f "$LIVE" ] && [ -f "$REAL" ]; then echo half
  else echo absent; fi
  exit 0
  ;;
--restore)
  rm -f "$LIVE_READER" "$LIVE_LICENCES" "$FIRST"
  if [ -f "$REAL" ]; then
    mv -f "$REAL" "$LIVE"
    echo "restored — the game is back to its own amd_ags_x64.dll"
  else
    echo "nothing to restore"
  fi
  exit 0
  ;;
--install) ;;
*) usage ;;
esac

[ -f "$READER" ] || { echo "error: no reader at $READER" >&2; exit 1; }

# Installed already: bring our files up to date -- a newer bridge, the reader,
# the marker. "Nothing to do" here once left an older bridge in place.
if is_ours "$LIVE" && [ -f "$REAL" ]; then
  if ! cmp -s "$LIVE" "$PROXY"; then
    cp "$PROXY" "$LIVE.new" && mv -f "$LIVE.new" "$LIVE" || {
      rm -f "$LIVE.new"; echo "error: could not replace the older bridge" >&2; exit 1; }
  fi
  cp "$READER" "$LIVE_READER" && cp "$READER_LICENCES" "$LIVE_LICENCES" \
    && printf '%s\n' "$FIRST_TEXT" > "$FIRST" || {
    echo "error: could not copy the reader beside the game" >&2; exit 1; }
  echo "installed — the bridge and its reader are up to date"
  echo "  the SetCursorPos fix goes in only by NotProton's Game fix row: install with --plugin"
  exit 0
fi

echo "[1/3] checking amd_ags_x64.dll"
if is_ours "$LIVE"; then
  echo "error: $LIVE is already a proxy but $REAL is gone." >&2
  echo "       Verify the game files in Steam, then run this again." >&2
  exit 1
fi
[ -f "$LIVE" ] || {
  echo "error: no amd_ags_x64.dll in $GAME" >&2
  echo "       This build of the game has no carrier for the bridge to ride on." >&2
  exit 1
}

echo "[2/3] checking the proxy forwards everything the game imports"
# Read each side separately: piping into comm hides a failure, and an
# unreadable file would then be moved over the saved original.
if ! live_exports="$(/usr/bin/perl "$EXPORTS" exports "$LIVE" 2>&1)"; then
  echo "error: cannot read the exports of $LIVE" >&2
  echo "$live_exports" | sed 's/^/       /' >&2
  [ -f "$REAL" ] && echo "       Your original is beside it; restore before anything else." >&2
  exit 1
fi
if ! proxy_exports="$(/usr/bin/perl "$EXPORTS" exports "$PROXY" 2>&1)"; then
  echo "error: cannot read the exports of $PROXY" >&2
  exit 1
fi
missing="$(comm -23 <(printf '%s\n' "$live_exports" | sort) \
                    <(printf '%s\n' "$proxy_exports" | sort))"
if [ -n "$missing" ]; then
  echo "error: this build's amd_ags exports symbols the shipped proxy does not:" >&2
  echo "$missing" | sed 's/^/       /' >&2
  echo "       This is the check that stops Persona 5 Strikers' proxy being" >&2
  echo "       installed here: the two games ship different AGS builds." >&2
  exit 1
fi

echo "[3/3] installing"
# Nothing may write over $LIVE until the original is known to be safe under
# $REAL. Without this the two commands are independent: on a directory that
# denies rename but leaves the file writable the mv fails, the cp truncates the
# original in place, and the script exits 0 printing "installed".
mv -f "$LIVE" "$REAL" || {
  echo "error: could not move the original aside; nothing was changed" >&2
  exit 1
}
[ -f "$REAL" ] || {
  echo "error: the original is not where it should be; refusing to write" >&2
  exit 1
}
cp "$PROXY" "$LIVE" && cp "$READER" "$LIVE_READER" && cp "$READER_LICENCES" "$LIVE_LICENCES" \
  && printf '%s\n' "$FIRST_TEXT" > "$FIRST" || {
  echo "error: could not install the bridge; putting the original back" >&2
  rm -f "$LIVE" "$LIVE_READER" "$LIVE_LICENCES" "$FIRST"
  mv -f "$REAL" "$LIVE" || echo "       and that failed too -- it is at $REAL" >&2
  exit 1
}
echo
echo "installed"
echo "  the video bridge is in place, and its VP9 is decoded by the fix's own reader"
# Its videos are WebM. A stock 26.3 opens none, and the game gives up before the
# bridge or the reader is reached: black panels, no crash (measured 2026-12-01).
echo "  its videos are WebM: they need a CrossOver that opens it, Preview 27 as it ships, or 26.3 with the codec staged"
# Beside the game nothing takes the game's import of SetCursorPos (setcursorpos.c).
echo "  the SetCursorPos fix goes in only by NotProton's Game fix row: install with --plugin"
