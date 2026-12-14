#!/usr/bin/env bash
#
# Install the Buckshot Roulette fix: the picture and the sound.
#
#     install-buckshot-fix.sh <game folder>            install
#     install-buckshot-fix.sh <game folder> --status   report
#     install-buckshot-fix.sh <game folder> --restore  undo
#     install-buckshot-fix.sh <...> --install --plugin   install, loaded by NotProton (game-fix-row.sh)
#
# The folder is the one Steam installed, holding Buckshot Roulette_windows, or
# that folder itself, holding Buckshot Roulette.exe.
#
# The game is Godot 4.1.1 on its Forward+ renderer, which draws through Vulkan:
# winevulkan and MoltenVK, whatever D3D backend the bottle or runner is set to.
# Two things come out wrong under CrossOver, and both are things Godot would
# not do on a Mac, or on an older Windows:
#
#   - Square 32x32-pixel tiles of the 3D view go black or dark at random. The
#     pass that lists the lights of each tile merges its writes with subgroup
#     operations in a fragment shader, which Godot's own macOS build turns off
#     ("Metal will corrupt GPU state otherwise"). The fix hides fragment-stage
#     subgroups from the game, on an Apple GPU only, so the shader compiles as
#     it does there.
#
#   - Everything crackles. Godot opens the sound with IAudioClient3 and never
#     keeps more than one 10 ms period queued; CoreAudio pulls 512 frames at a
#     time, and each pull comes up 32 frames short at 48 kHz. The fix refuses
#     IAudioClient3, so Godot opens IAudioClient and keeps its whole buffer
#     full, as it does on Windows 8.
#
# Both ride on steam_api64.dll, the one DLL the game carries beside its
# executable, built from godot-crossover-fix.c: every Steamworks export is
# forwarded to the game's own, kept as steam_api64_real.dll. Nothing in Wine or
# CrossOver is touched, and no registry key is written.
#
# Measured on 2026-12-01 on stock CrossOver 26.3.0.39832 through NotProton, on
# an M5 Pro, Steam build 16736575: no tiles in the frames checked, and Godot
# reports a 1323-frame buffer through IAudioClient where it held 480.
#
# SPDX-License-Identifier: GPL-3.0-or-later
#
# MGVF-SCOPE: folder
# MGVF-GAME: Buckshot Roulette | Buckshot Roulette.exe | Buckshot Roulette_windows
# MGVF-INSTRUCTIONS: buckshot-instructions.md
# MGVF-WHY: Square tiles of the picture flicker black, and the sound crackles. The game is Godot on Vulkan: the fix stops it using GPU operations that Metal gets wrong, as Godot's own Mac build does, and has it keep its whole sound buffer full. Any graphics backend.
# MGVF-WAYS: folder plugin

set -euo pipefail

usage() { sed -n '3,11p' "$0" >&2; exit 1; }
[ $# -ge 1 ] || usage

GAME="$1"
MODE="${2:---install}"
# A read-only caller (scripts/support-bundle.sh) sets MGVF_STATUS_ONLY=1, so
# the destructive default above can never be what a status check runs.
if [ "${MGVF_STATUS_ONLY:-0}" = 1 ]; then MODE=--status; fi
HERE="$(cd "$(dirname "$0")" && pwd)"

GAME_EXE='Buckshot Roulette.exe'
# Steam installs the executable one folder down; accept that folder too.
if [ -f "$GAME/$GAME_EXE" ]; then
  DIR="$GAME"
elif [ -f "$GAME/Buckshot Roulette_windows/$GAME_EXE" ]; then
  DIR="$GAME/Buckshot Roulette_windows"
else
  echo "error: no $GAME_EXE in $GAME or in its Buckshot Roulette_windows" >&2
  echo "       Pick the folder Buckshot Roulette is installed in." >&2
  exit 1
fi

LIVE="$DIR/steam_api64.dll"
REAL="$DIR/steam_api64_real.dll"
PROXY="$HERE/steam_api64-buckshot.dll"
EXPORTS="$HERE/pe.pl"
MARKER='godot-crossover-fix.log'

# Two ways to know a DLL is ours: the log name it writes, and, a test that
# cannot go stale when the log is renamed, its export table forwarding to
# steam_api64_real -- which the game's own steam_api64.dll never does. The
# destructive steps below rely on the second as much as the first.
is_ours() {
  [ -f "$1" ] || return 1
  LC_ALL=C grep -qa "$MARKER" "$1" && return 0
  LC_ALL=C grep -qa 'steam_api64_real\.' "$1"
}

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
gfr_setup "$GAME" "Buckshot Roulette.exe" "$PROXY"
gfr_main "$0" "$MODE" "${3:-}" "$GAME"

case "$MODE" in
--status)
  if is_ours "$LIVE" && [ -f "$REAL" ]; then
    if cmp -s "$LIVE" "$PROXY"; then echo installed
    else echo "an older build of the fix is in place; installing again brings this one" >&2; echo outdated; fi
  elif is_ours "$LIVE"; then echo broken
  elif [ ! -f "$LIVE" ] && [ -f "$REAL" ]; then echo half
  else echo absent; fi
  exit 0
  ;;
--restore)
  # When Steam has already put its own steam_api64.dll back, that one is the
  # newer original: leave it, and the copy kept aside with it.
  if [ -f "$LIVE" ] && ! is_ours "$LIVE"; then
    echo "nothing to restore — the game's own steam_api64.dll is in place"
  elif [ -f "$REAL" ]; then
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

[ -f "$PROXY" ] || { echo "error: no proxy at $PROXY" >&2; exit 1; }

# Installed already: bring the proxy up to date, which is what a repair is.
if is_ours "$LIVE" && [ -f "$REAL" ]; then
  if ! cmp -s "$LIVE" "$PROXY"; then
    cp "$PROXY" "$LIVE.new" && mv -f "$LIVE.new" "$LIVE" || {
      rm -f "$LIVE.new"; echo "error: could not replace the older build" >&2; exit 1; }
  fi
  echo "installed — the fix is up to date"
  exit 0
fi

echo "[1/3] checking steam_api64.dll"
if is_ours "$LIVE"; then
  echo "error: $LIVE is already a proxy but $REAL is gone." >&2
  echo "       Verify the game files in Steam, then run this again." >&2
  exit 1
fi
[ -f "$LIVE" ] || {
  echo "error: no steam_api64.dll in $DIR" >&2
  echo "       Verify the game files in Steam, then run this again." >&2
  exit 1
}

echo "[2/3] checking the proxy forwards everything the game imports"
# Read each side separately: piping into comm hides a failure, and an
# unreadable file would then be moved over the saved original.
if ! live_exports="$(/usr/bin/perl "$EXPORTS" exports "$LIVE" 2>&1)"; then
  echo "error: cannot read the exports of $LIVE" >&2
  echo "$live_exports" | sed 's/^/       /' >&2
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
# $REAL: on a folder that denies rename but leaves the file writable, a cp
# alone would truncate the original in place.
mv -f "$LIVE" "$REAL" || {
  echo "error: could not move the original aside; nothing was changed" >&2
  exit 1
}
[ -f "$REAL" ] || {
  echo "error: the original is not where it should be; refusing to write" >&2
  exit 1
}
cp "$PROXY" "$LIVE" || {
  echo "error: could not install the fix; putting the original back" >&2
  rm -f "$LIVE"
  mv -f "$REAL" "$LIVE" || echo "       and that failed too -- it is at $REAL" >&2
  exit 1
}
echo
echo "installed"
echo "  for $GAME_EXE in $DIR"
echo "  the 3D view draws without the flickering tiles, and the sound plays without the crackle"
