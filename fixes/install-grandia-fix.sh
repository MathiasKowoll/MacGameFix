#!/usr/bin/env bash
#
# Install the GRANDIA HD Remaster cutscene playback fix.
#
#     install-grandia-fix.sh <game folder>            install
#     install-grandia-fix.sh <game folder> --status   report
#     install-grandia-fix.sh <game folder> --restore  undo
#
# The folder is the one Steam installed, holding grandia.exe.
# The bottle or Steam Play prefix the game runs in comes in MGVF_BOTTLE.
#
# WHAT IT FIXES. Pre-rendered .mp4 cutscenes and attract videos play as a black
# screen. grandia.exe uses IMFMediaSession + IMFSampleGrabberSinkCallback and
# inserts vidreszr.dll as an MF_TOPOLOGY_TRANSFORM_NODE, which fails topology
# resolution under Wine/CrossOver with MF_E_NO_MORE_TYPES (0xc00d36b9).
#
# WHAT IT CHANGES. A 32-bit mf.dll proxy (grandia-mf-fix.c) goes beside
# grandia.exe and forwards to syswow64\mf.dll, bypassing the transform node in
# SetTopology and restoring the original session vtable in Shutdown. One value
# goes into the bottle or prefix: mf = native,builtin under
# AppDefaults\grandia.exe\DllOverrides, for this executable alone.
#
# SPDX-License-Identifier: GPL-3.0-or-later
#
# MGVF-SCOPE: folder
# MGVF-GAME: GRANDIA HD Remaster | grandia.exe |
# MGVF-WHY: Pre-rendered cutscenes play as a black screen because vidreszr.dll fails topology resolution. A 32-bit mf.dll proxy bypasses the resizer node so winegstreamer delivers frames directly to the game.
# MGVF-WAYS: folder

set -euo pipefail
: "${HOME:?this needs HOME; a caller passing an explicit environment must include it}"

usage() { sed -n '3,21p' "$0" >&2; exit 1; }
[ $# -ge 1 ] || usage

GAME="$1"
MODE="${2:---install}"
if [ "${MGVF_STATUS_ONLY:-0}" = 1 ]; then MODE=--status; fi
HERE="$(cd "$(dirname "$0")" && pwd)"

. "$HERE/bottles.sh"

EXE="grandia.exe"
LIVE="$GAME/mf.dll"
OURS="$HERE/mf-grandia.dll"
KEPT="$GAME/mf.dll.mgvf-original"
KEY="Software\\Wine\\AppDefaults\\$EXE\\DllOverrides"
MARKER='mgf grandia mf.dll'

is_ours() { [ -f "$1" ] && LC_ALL=C /usr/bin/grep -qaF "$MARKER" "$1"; }

[ -f "$GAME/$EXE" ] || {
  echo "error: no '$EXE' in $GAME" >&2
  echo "       Pick the folder GRANDIA HD Remaster is installed in." >&2
  exit 1
}

PLACE=""
if [ -n "${MGVF_BOTTLE:-}" ] && [ -f "${MGVF_BOTTLE%/}/user.reg" ] && [ -d "${MGVF_BOTTLE%/}/drive_c" ]; then
  PLACE="${MGVF_BOTTLE%/}"
fi

stopped() {
  local rc=0
  bottle_server_alive "$PLACE" || rc=$?
  case "$rc" in
  1) return 0 ;;
  0) echo "error: something is running in $PLACE." >&2
     echo "       Quit the game, and in a CrossOver bottle Steam too, then try again. Nothing was changed." >&2 ;;
  *) echo "error: cannot tell whether anything runs in $PLACE. Nothing was changed." >&2 ;;
  esac
  return 1
}

override() {
  [ -n "$PLACE" ] || return 2
  local rc=0
  user_reg_has_value "$PLACE" "$KEY" mf || rc=$?
  return "$rc"
}

case "$MODE" in
--status)
  echo "looking at $LIVE${PLACE:+ and $PLACE}"
  o=0; override || o=$?
  if is_ours "$LIVE"; then
    if ! cmp -s "$LIVE" "$OURS"; then echo "an older build of the fix is in place; installing again brings this one" >&2; echo outdated
    elif [ "$o" = 1 ]; then echo "Why: the DLL is in place and the override is not, so Wine loads its own mf.dll"; echo half
    else echo installed; fi
  elif [ "$o" = 0 ]; then echo "Why: the override is there and the DLL is not"; echo half
  else echo absent; fi
  exit 0
  ;;
--restore)
  [ -z "$PLACE" ] || stopped || exit 1
  if [ -f "$LIVE" ] && ! is_ours "$LIVE"; then
    echo "the mf.dll in the folder is not ours; it stays"
  else
    rm -f "$LIVE"
    if [ -f "$KEPT" ]; then mv -f "$KEPT" "$LIVE"; echo "put back the mf.dll that was there before"; fi
  fi
  if [ -n "$PLACE" ]; then
    user_reg_edit "$PLACE" delete "$KEY" mf || { echo "error: could not take the override out of $PLACE/user.reg" >&2; exit 1; }
  fi
  echo "restored"
  exit 0
  ;;
--install) ;;
*) usage ;;
esac

[ -n "$PLACE" ] || {
  echo "error: no bottle or Steam Play prefix was given for the game (MGVF_BOTTLE)." >&2
  echo "       The fix needs one value there; choose where the game runs, then try again. Nothing was changed." >&2
  exit 1
}
stopped || exit 1

echo "[1/2] the DLL"
if [ -f "$LIVE" ] && ! is_ours "$LIVE"; then
  if [ -f "$KEPT" ]; then
    echo "error: the folder has an mf.dll of someone else's, and one is kept as $(basename "$KEPT") already." >&2
    echo "       Move one of them out of the folder, then try again. Nothing was changed." >&2
    exit 1
  fi
  mv -f "$LIVE" "$KEPT"
  echo "  the folder's own mf.dll is kept as $(basename "$KEPT")"
fi
cp "$OURS" "$LIVE.mgvf-new" && mv -f "$LIVE.mgvf-new" "$LIVE" || {
  rm -f "$LIVE.mgvf-new"; echo "error: could not copy the DLL into the game folder" >&2; exit 1; }

echo "[2/2] telling Wine to load it, for this game only"
user_reg_edit "$PLACE" set "$KEY" mf "native,builtin" || {
  echo "error: could not write the override into $PLACE/user.reg" >&2; exit 1; }
echo
echo "installed"
