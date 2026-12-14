#!/usr/bin/env bash
#
# Install the WARRIORS OROCHI 3 Ultimate video bridge.
#
#     install-wo3u-bridge.sh <game folder>            install
#     install-wo3u-bridge.sh <game folder> --status   report
#     install-wo3u-bridge.sh <game folder> --restore  undo
#     install-wo3u-bridge.sh <...> --install --plugin   install, loaded by NotProton (game-fix-row.sh)
#
# The game's videos, inside LINKFILE_*.BIN, are WMV9 (WVC1, 1280x720) with WMA
# Pro in 5.1. It reads them with MFCreateSourceReaderFromByteStream, puts each
# frame into a D3D9Ex render target it asks to share, and draws that from its
# D3D11 renderer through the share handle. Two things fail under CrossOver: no
# engine decodes WVC1 or WMA Pro, so Media Foundation refuses the stream; and
# Wine's d3d9 answers the shared render target with S_OK and a null handle, so
# the game drops the reader before it reads a sample and tries again, about
# sixty times, and the startup video stays black.
#
# The fix is Persona 5 Strikers' and Nioh's bridge (p5s-video-bridge.c), which
# hands the game a real shared handle from a DXMT texture, and the reader beside
# it (asf-reader.c), which decodes the stream Media Foundation refuses. It rides
# on steam_api64.dll, the one DLL the game carries in its folder, forwarding
# every Steamworks export to the game's own, kept as steam_api64_real.dll.
#
# Measured on 2026-11-30 on NotProton's CrossOver 27.0.0.41303 runner under
# Rosetta, backend DXMT: the startup video plays, 1,436 samples to 24.8 s of
# 71.6 s. On D3DMetal the share handle stays null and the video stays black, so
# it runs on DXMT only.
#
# SPDX-License-Identifier: GPL-3.0-or-later
#
# MGVF-SCOPE: folder
# MGVF-GAME: WARRIORS OROCHI 3 Ultimate Definitive Edition | WO3U.exe |
# MGVF-WHY: Videos are black. They are WMV9 with WMA Pro, which the fix decodes itself where the engine cannot, and the game shares their surface between D3D9 and D3D11, which Wine cannot. Runs on DXMT only.
# MGVF-WAYS: folder plugin

set -euo pipefail

usage() { sed -n '3,8p' "$0" >&2; exit 1; }
[ $# -ge 1 ] || usage

GAME="$1"
MODE="${2:---install}"
# A read-only caller (scripts/support-bundle.sh) sets MGVF_STATUS_ONLY=1. The
# default above is the DESTRUCTIVE branch, so without this the read-only
# property of a whole support bundle rests on the literal --status never being
# lost from one line of one other script. Structural beats positional.
if [ "${MGVF_STATUS_ONLY:-0}" = 1 ]; then MODE=--status; fi
HERE="$(cd "$(dirname "$0")" && pwd)"

LIVE="$GAME/steam_api64.dll"
REAL="$GAME/steam_api64_real.dll"
PROXY="$HERE/steam_api64-wo3u.dll"
READER="$HERE/mgvf-asf-reader.dll"
READER_LICENCES="$HERE/mgvf-asf-reader-LICENCES.md"
LIVE_READER="$GAME/mgvf-asf-reader.dll"
LIVE_LICENCES="$GAME/mgvf-asf-reader-LICENCES.md"
EXPORTS="$HERE/pe.pl"
# Built from the same source as the Strikers bridge, so it carries the same
# log name -- which is what identifies one of ours.
MARKER='p5s-video-bridge.log'

is_ours() { [ -f "$1" ] && LC_ALL=C grep -qa "$MARKER" "$1"; }

[ -f "$GAME/WO3U.exe" ] || {
  echo "error: no WO3U.exe in $GAME" >&2
  echo "       Pick the folder WARRIORS OROCHI 3 Ultimate is installed in." >&2
  exit 1
}
GAME_EXE=WO3U.exe

# TWO WAYS IN. Beside the game, as this script has always put it: everywhere, and the only way on
# CrossOver. Or loaded by NotProton's "Game fix" row, with none of the fix's code in the game's
# folder (--plugin or MGVF_FIX_WAY=plugin; --folder names the other), so that a file verification
# or a game update in Steam leaves the fix alone. game-fix-row.sh does that part, and says where
# it can be done; an install that names no way keeps the one in place. The files it uses are
# named here: the app carries what its installers name.
GFR_PARTS=("$HERE/notproton-plugins.sh" "$HERE/np-plugin-shared.conf" "$HERE/np-plugin-game-fix.conf"
           "$HERE/mgf-game-fixes.dll" "$HERE/steam-launch-options.pl")
. "$HERE/game-fix-row.sh"
# Its install by the row lays down files alone once the switches are in the launch options, so
# the agent may run it with Steam open (np_files_only_gate; opted in, 2026-12-14).
NP_FILES_WITH_STEAM_OPEN=1
gfr_setup "$GAME" "WO3U.exe" "$PROXY" "$READER"
# Where MacGameFix's Video codecs row plays the game's Windows Media videos (game-fix-row.sh says
# when), the reader stays out. Not yet played that way (2026-12-07): NieR Replicant's were.
gfr_codecs_drop libgstlibav.dylib "$READER"
gfr_main "$0" "$MODE" "${3:-}" "$GAME"

case "$MODE" in
--status)
  # A missing reader is one an install repairs; an older bridge or reader,
  # one it updates.
  if is_ours "$LIVE" && [ -f "$REAL" ]; then
    if [ ! -f "$LIVE_READER" ]; then echo "the reader is missing; install again" >&2; echo broken
    elif cmp -s "$LIVE" "$PROXY" && cmp -s "$LIVE_READER" "$READER"; then echo installed
    else echo "an older build of the fix is in place; installing again brings this one" >&2; echo outdated; fi
  elif is_ours "$LIVE"; then echo broken
  elif [ ! -f "$LIVE" ] && [ -f "$REAL" ]; then echo half
  else echo absent; fi
  exit 0
  ;;
--restore)
  rm -f "$LIVE_READER" "$LIVE_LICENCES"
  if [ -f "$REAL" ]; then
    mv -f "$REAL" "$LIVE"
    echo "restored — the game is back to its own steam_api64.dll"
  else
    echo "nothing to restore"
  fi
  exit 0
  ;;
--install) ;;
*) usage ;;
esac

[ -f "$READER" ] || { echo "error: no reader at $READER" >&2; exit 1; }

# Installed already: bring our two files up to date, which is what a repair is.
if is_ours "$LIVE" && [ -f "$REAL" ]; then
  if ! cmp -s "$LIVE" "$PROXY"; then
    cp "$PROXY" "$LIVE.new" && mv -f "$LIVE.new" "$LIVE" || {
      rm -f "$LIVE.new"; echo "error: could not replace the older bridge" >&2; exit 1; }
  fi
  cp "$READER" "$LIVE_READER" && cp "$READER_LICENCES" "$LIVE_LICENCES" || {
    echo "error: could not copy the reader beside the game" >&2; exit 1; }
  echo "installed — the bridge and its decoder are up to date"
  exit 0
fi

echo "[1/3] checking steam_api64.dll"
if is_ours "$LIVE"; then
  echo "error: $LIVE is already a proxy but $REAL is gone." >&2
  echo "       Verify the game files in Steam, then run this again." >&2
  exit 1
fi
[ -f "$LIVE" ] || {
  echo "error: no steam_api64.dll in $GAME" >&2
  echo "       Verify the game files in Steam, then run this again." >&2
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
  echo "error: this build's steam_api64 exports symbols the shipped proxy does not:" >&2
  echo "$missing" | sed 's/^/       /' >&2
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
cp "$PROXY" "$LIVE" && cp "$READER" "$LIVE_READER" && cp "$READER_LICENCES" "$LIVE_LICENCES" || {
  echo "error: could not install the bridge; putting the original back" >&2
  rm -f "$LIVE" "$LIVE_READER" "$LIVE_LICENCES"
  mv -f "$REAL" "$LIVE" || echo "       and that failed too -- it is at $REAL" >&2
  exit 1
}
echo
echo "installed"
echo "  the video bridge is in place for $GAME_EXE"
echo "  where the engine cannot decode WMV9 and WMA Pro, the fix's own decoder does"
echo "  the game must run on DXMT: CX_GRAPHICS_BACKEND=dxmt"
