#!/usr/bin/env bash
#
# Install The Witcher 3 Remastered black-screen fix.
#
#     install-w3-fix.sh <game folder>            install
#     install-w3-fix.sh <game folder> --status   report
#     install-w3-fix.sh <game folder> --restore  undo
#     install-w3-fix.sh <game folder> --install --plugin   install, loaded by NotProton
#
# The folder is the one Steam or GOG installed, holding bin/x64_dx12.
#
# WHAT IT FIXES. Since patch 5.00b the game hangs on a black window at full
# CPU. At startup it builds one stream-output pipeline -- a geometry shader and
# no pixel shader -- and compiling it crashes Apple's shader converter inside
# D3DMetal; the game's crash handler then deadlocks. The proxy refuses that
# pipeline before it reaches D3DMetal, and the game carries on without it.
# Diagnosis: github.com/tholtman1-del/witcher3-crossover-fix (MIT).
#
# The same proxy lets the game offer DLSS. The game turns NVIDIA Streamline
# off when it finds Wine, so the menu said DLSS was not supported; the one
# check that decides it is told there is no Wine, and D3DMetal then carries
# DLSS to MetalFX. The menu offers frame generation too (w3-streamout-fix.c).
#
# It also gives the launch a bin/x64. 5.00b ships only bin/x64_dx12, and a
# launch that still asks for bin/x64/witcher3.exe fails with "path not found".
# When bin/x64 is missing, a link to x64_dx12 is made; a folder already there
# (a copy made by hand) is left alone and reported, because a copy goes stale
# with the next game update and a link cannot.
#
# THE CARRIER IS THE GAME'S OWN. amd_fidelityfx_loader_dx12.dll is AMD's
# FidelityFX loader, the game imports it statically, and its five exports are
# forwarded straight back to the renamed original. Nothing is redistributed,
# no registry key is written and no CrossOver file is copied.
#
# TWO WAYS IN. Beside the game, as a proxy of its amd_fidelityfx_loader_dx12.dll: everywhere, and the only way on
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
# MGVF-GAME: The Witcher 3: Wild Hunt | witcher3.exe | bin/x64_dx12
# MGVF-WHY: Refuses the stream-output pipeline that crashes D3DMetal's shader converter, and lets the game offer DLSS and frame generation.
# MGVF-WAYS: folder plugin

set -euo pipefail

usage() { sed -n '3,33p' "$0" >&2; exit 1; }
[ $# -ge 1 ] || usage

GAME="$1"
MODE="${2:---install}"
if [ "${MGVF_STATUS_ONLY:-0}" = 1 ]; then MODE=--status; fi
WAY="${MGVF_FIX_WAY:-}"
case "${3:-}" in --plugin) WAY=plugin ;; --folder) WAY=folder ;; "") ;; *) usage ;; esac
case "$WAY" in folder|plugin|"") ;; *) usage ;; esac
HERE="$(cd "$(dirname "$0")" && pwd)"

BIN="$GAME/bin/x64_dx12"
X64="$GAME/bin/x64"
LIVE="$BIN/amd_fidelityfx_loader_dx12.dll"
REAL="$BIN/amd_fidelityfx_loader_dx12_real.dll"
PROXY="$HERE/amd_fidelityfx_loader_dx12-w3.dll"
EXPORTS="$HERE/pe.pl"
MARKER='w3-streamout-fix.log'

is_ours() { [ -f "$1" ] && LC_ALL=C grep -qa "$MARKER" "$1"; }

# The same question asked a way that cannot go stale: our proxy forwards every
# export to amd_fidelityfx_loader_dx12_real, so the EXPORT table carries one
# "amd_fidelityfx_loader_dx12_real.<symbol>" string per forwarder. A genuine library never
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
  LC_ALL=C grep -qaF "amd_fidelityfx_loader_dx12_real." "$1"
}

# bin/x64 as this script left it: a link to x64_dx12 and nothing else.
x64_is_ours() { [ -L "$X64" ] && [ "$(readlink "$X64")" = "x64_dx12" ]; }

x64_state() {
  if x64_is_ours; then echo "bin/x64: linked to x64_dx12"
  elif [ -L "$X64" ]; then echo "bin/x64: a link to $(readlink "$X64"), not ours"
  elif [ -d "$X64" ]; then echo "bin/x64: a folder, left as it is (a copy goes stale with the next update)"
  else echo "bin/x64: missing"; fi
}

[ -f "$BIN/witcher3.exe" ] || {
  echo "error: no 'bin/x64_dx12/witcher3.exe' in $GAME" >&2
  echo "       Pick the folder The Witcher 3 is installed in." >&2
  exit 1
}

# A launch that still asks for bin/x64/witcher3.exe finds the DX12 build. The
# link is relative, so it survives the library moving to another drive.
x64_link() {
  if [ ! -e "$X64" ] && [ ! -L "$X64" ]; then
    if ln -s x64_dx12 "$X64" 2>/dev/null; then
      echo "linked bin/x64 to x64_dx12"
    else
      echo "note: this drive cannot hold a link, so bin/x64 is still missing." >&2
      echo "      A launch that asks for bin/x64 will fail with \"path not found\"." >&2
    fi
  fi
}

# What the row's way is made of, each named here: the app carries the files its installers name,
# and an install by the row refuses when one is not beside this script.
GFR_PARTS=("$HERE/notproton-plugins.sh" "$HERE/np-plugin-shared.conf" "$HERE/np-plugin-game-fix.conf"
           "$HERE/mgf-game-fixes.dll" "$HERE/steam-launch-options.pl")
. "$HERE/game-fix-row.sh"
# Its install by the row lays down files alone once the switches are in the launch options, so
# the agent may run it with Steam open (np_files_only_gate; opted in, 2026-12-14).
NP_FILES_WITH_STEAM_OPEN=1
gfr_setup "$GAME" "witcher3.exe" "$PROXY"
# AHEAD OF THE GAME (game-fix-row.sh, notproton-game-fixes-ahead.sh; 2026-12-08): only the row's
# part, in NotProton's plugins folder, as for the installers that call gfr_main. The bin/x64
# link is the game folder's, which is not there yet: this installer's own install makes it, and
# its --status reads half until then.
if gfr_ahead; then gfr_main_ahead "$MODE"; exit $?; fi
# With no way named, an install keeps the way that is in place: the agent installs again after a
# new catalog, and must not move a fix from NotProton's plugins folder into the game's. With
# neither in place, beside the game.
if [ -z "$WAY" ]; then if gfr_present; then WAY=plugin; else WAY=folder; fi; fi

# The proxy beside the game: installed, outdated, broken, half or absent.
folder_status() {
  # An older build of ours is "outdated"; installing again replaces it.
  if is_ours "$LIVE" && [ -f "$REAL" ]; then
    if cmp -s "$LIVE" "$PROXY"; then echo installed
    else echo "an older build of the fix is in place; installing again brings this one" >&2; echo outdated; fi
  elif is_ours "$LIVE"; then echo broken
  elif [ ! -f "$LIVE" ] && [ -f "$REAL" ]; then echo half
  else echo absent; fi
  x64_state
}

# The game's own DLL back in its place. 0 when it is, or when nothing of ours was there.
folder_restore() {
  if x64_is_ours; then rm "$X64"; echo "removed the bin/x64 link"; fi
  # mv -f overwrites, so the original goes back in one step. Removing $LIVE
  # first would open a window where neither file is in place, and being
  # interrupted inside it left a state that neither --restore nor --install
  # would touch afterwards.
  if [ -f "$REAL" ] && ! looks_like_ours "$REAL" \
       && { looks_like_ours "$LIVE" || [ ! -e "$LIVE" ]; }; then
    mv -f "$REAL" "$LIVE"
    echo "restored — the game is back to its own FidelityFX loader"
  elif looks_like_ours "$LIVE"; then
    # Our proxy is here and the game's own DLL is not saved anywhere. There is
    # nothing to put back, and saying "nothing of ours is installed" about a
    # file that is plainly ours sends the reader looking in the wrong place.
    echo "our proxy is installed, but the game's own amd_fidelityfx_loader_dx12.dll is not saved here." >&2
    echo "  Verify the game files in Steam or GOG to get it back, then run --install." >&2
    return 1
  else
    echo "nothing of ours is installed"
  fi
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
  elif [ "$row" != absent ]; then
    echo "way: plugin"
    # The row's part may have been laid down before Steam had the game (notproton-game-fixes-ahead.sh),
    # with no game folder to link in: the row alone would read installed, and nothing would run
    # the install that makes the link (2026-12-08). Only a missing bin/x64 says so: a folder or a
    # link of someone else's in its place is one the install leaves alone too.
    if [ "$row" = installed ] && [ ! -e "$X64" ] && [ ! -L "$X64" ]; then
      echo "Why: bin/x64 is missing, and a launch that asks for it fails" >&2
      echo half
    else echo "$row"; fi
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
  # One way at a time: the proxy beside the game goes first, or the fix would load twice.
  if [ "$(folder_status 2>/dev/null | /usr/bin/grep -E '^(installed|outdated|absent|half|broken)$' | head -1)" != absent ]; then folder_restore || exit 1; fi
  gfr_install || exit 1
  # The link is not the fix's code and the launch needs it either way; taking the proxy out removed it.
  x64_link
  echo
  echo "installed"
  echo "  NotProton loads the fix into the game; none of its code is in the game's folder"
  exit 0
fi
# Beside the game: the row's way goes first, for the same reason.
gfr_restore || exit 1

x64_link

if is_ours "$LIVE" && [ -f "$REAL" ]; then
  if cmp -s "$LIVE" "$PROXY"; then
    echo "the fix is already installed, nothing to do"
    x64_state
    exit 0
  fi
  # An older build of our proxy. Replace it, and only it: the game's own DLL
  # stays where it was saved. Refused unless the saved copy is genuinely the
  # game's, so this step can never put a proxy where the original belongs.
  if looks_like_ours "$REAL"; then
    echo "error: $REAL is not the game's own DLL. Verify the game files in Steam or GOG, then run this again." >&2
    exit 1
  fi
  cp "$PROXY" "$LIVE.new" && mv -f "$LIVE.new" "$LIVE" || { rm -f "$LIVE.new"; echo "error: could not update the proxy" >&2; exit 1; }
  echo "updated: an older build of the fix was installed; it is now this release's"
  x64_state
  exit 0
fi

echo "[1/3] checking amd_fidelityfx_loader_dx12.dll"
[ -f "$LIVE" ] || { echo "error: no amd_fidelityfx_loader_dx12.dll in $BIN" >&2; exit 1; }
if is_ours "$LIVE"; then
  echo "error: $LIVE is already a proxy but $REAL is gone." >&2
  echo "       Verify the game files in Steam or GOG, then run this again." >&2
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
  echo "error: this build's FidelityFX loader exports symbols the shipped proxy does not:" >&2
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
echo "  the game's own amd_fidelityfx_loader_dx12.dll is now amd_fidelityfx_loader_dx12_real.dll"
echo "  and every one of its exports reaches it"
x64_state
