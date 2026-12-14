#!/usr/bin/env bash
#
# Install (or remove) the fix for NINJA GAIDEN 4.
#
# Nothing the game ships is edited. One DLL is renamed and one is added:
#
#   dstorage.dll       <- our proxy, forwards every symbol to dstorage_real.dll
#   dstorage_real.dll  <- the game's original, untouched
#
# dstorage.dll is Microsoft's DirectStorage, which this title imports directly
# and which has nothing to do with video -- so a proxy in front of it cannot
# disturb what it does. It is also loaded early, which this fix needs: the gate
# it answers is asked before the game opens anything.
#
#   install-ng4-fix.sh <game folder>            install
#   install-ng4-fix.sh <game folder> --restore  remove
#   install-ng4-fix.sh <game folder> --status   report what is in place
#
# <game folder> is the one holding NINJAGAIDEN4-Steam.exe, e.g.
#   .../steamapps/common/NINJAGAIDEN4
#
# WHAT THIS FIXES, and what it does not.
#
# The game asks Media Foundation for a VP9 decoder and counts what comes back.
# Zero is fatal and immediate -- "Windows is missing required components… The
# game will now exit" -- so the count is answered. It then refuses the DXGI
# device manager, which sends decoding to software and keeps frames in system
# memory; leaving it alone reaches the video and dies inside Metal.
#
# Neither of those makes a video play on its own. The container does: stable
# CrossOver 26.3 ships no Matroska demuxer, and 399 of this title's 400 `.msd`
# files are plain WebM. Stage the codec from the app -- or
# runtime/stage-codecs.sh -- or this fix will get the game to its menu with the
# cutscene still missing. CrossOver Preview 27 needs nothing staged: its own
# GStreamer carries `matroska`, and VideoToolbox decodes the VP9 (measured
# 2026-10-14, through NotProton: intro video and menu).
#
# DirectStorage must also be off. The title then takes another I/O path and
# plays; with DirectStorage on it dies earlier, for reasons that are its own and
# not this project's. From 2026-12-08 the fix's DLL turns it off itself, either
# way it is in: it answers the game's four DirectStorage calls with E_NOTIMPL,
# which is what DirectStorage answered in every logged run, all made with its
# core (DirectStorage/dstoragecore.dll) disabled. So by NotProton's row nothing
# of the game's is renamed (with the core in place, not yet played). Beside the
# game this installer also renames DirectStorage/dstoragecore.dll; until
# 2026-12-08 it looked for dstoragecore.dll in the game folder itself, where
# Steam's copy of the game has none, so it never renamed anything.
# ng4-keep-dstorage.txt beside the fix's DLL passes the calls to DirectStorage.
#
# TOOLKIT. Apple's Game Porting Toolkit 3.0 runs this title as it is. On 4.x the
# GPU waited forever and nothing was ever presented, and that turned out to be
# two D3DMetal fence faults, which the proxy now repairs (2026-10-14): a fence
# the game resets to 0 every frame loses a signal in the race, so signals are
# made monotonic; and a queue's wait on another queue's fence is not woken when
# the value arrives later, so every wait not yet met is bridged through the CPU.
# With both the title renders on 4.0b3, Metal 4 on and off. 4.0b2 with the repair
# was never run. Putting ng4-no-fence-fix.txt beside the game turns the repair
# off; ng4-watch-fences.txt logs every fence operation to C:\ng4-fences.log.
#
# Part of MacGameVideoFix — https://github.com/MathiasKowoll/MacGameVideoFix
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
# MGVF-GAME: NINJA GAIDEN 4 | NINJAGAIDEN4-Steam.exe | 
# MGVF-WHY: The game asks Media Foundation whether anything decodes VP9 and quits if the answer is zero; on D3DMetal 4 its fences are repaired so it presents at all. Needs the staged Matroska demuxer too, except on CrossOver Preview 27, which ships it.
# MGVF-WAYS: folder plugin

set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
PROXY="${PROXY_DLL:-$HERE/dstorage-ng4.dll}"

usage() { sed -n '3,20p' "$0" >&2; exit 1; }
[ $# -ge 1 ] || usage

GAME="${1%/}"
ACTION="${2:-install}"
# A read-only caller sets MGVF_STATUS_ONLY=1. The default above is the
# DESTRUCTIVE branch, so without this the read-only property of a survey rests
# on the literal --status never being lost from one line of one caller.
# Structural beats positional.
#
# Four installers were missing this while the other nine had it, so a launcher
# setting the variable got a read-only guarantee that silently did not cover
# them. Found by the RaccoonBot session, which set the variable and then went
# and checked which scripts actually read it rather than trusting that they did.
if [ "${MGVF_STATUS_ONLY:-0}" = 1 ]; then ACTION=--status; fi

[ -d "$GAME" ] || { echo "error: no such folder: $GAME" >&2; exit 1; }

CARRIER="$GAME/dstorage.dll"
REAL="$GAME/dstorage_real.dll"
# DirectStorage's core, where the game keeps it (seen in Steam's copy, 2026-12-08). OLDCORE is
# where this installer looked before that, and renamed if it was there: undone on a restore.
CORE="$GAME/DirectStorage/dstoragecore.dll"
OLDCORE="$GAME/dstoragecore.dll"

# Our proxy names the file it forwards to in its import table, so a genuine
# DirectStorage and ours are told apart by what they reference rather than by
# which one happens to sit in the slot.
is_ours() {
  [ -f "$1" ] || return 1
  LC_ALL=C grep -qa "dstorage_real.dll" "$1"
}

# One word, and one of exactly four. The app matches the word rather than the
# first line -- an installer that answers "installed: ..." falls through to "not
# applied" and the control that would put the DLL back is greyed out. Advisories
# go to stderr for the same reason: the app merges the streams.
status() {
  # DirectStorage decides the word, it does not merely annotate it. The advisory
  # below goes to stderr, the app merges the streams and then keeps only lines
  # that are one of the four words -- so a warning about a game that is going to
  # die anyway reached nobody, under a green `installed`. If the carrier is ours
  # but DirectStorage is still live, the fix is in place and not working, which
  # is what `broken` means.
  if is_ours "$CARRIER" && [ -f "$REAL" ]; then
    # An older build of ours is "outdated"; installing again replaces it.
    if [ -f "$CORE" ]; then echo broken
    elif ! cmp -s "$CARRIER" "$PROXY"; then echo "an older build of the fix is in place; installing again brings this one" >&2; echo outdated
    else echo installed; fi
  elif is_ours "$CARRIER"; then echo broken
  elif [ ! -f "$CARRIER" ] && [ -f "$REAL" ]; then echo half
  else echo absent; fi

  # Said only when this way is in place, which renames the file. By NotProton's row the fix
  # turns DirectStorage off in the game, and when the row is not in, game-fix-row.sh hands the
  # app this status whole: the warning told a person on NotProton to rename a file that way
  # leaves alone.
  if is_ours "$CARRIER" && [ -f "$CORE" ]; then
    echo "warning: DirectStorage/dstoragecore.dll is back in place (a file verification?): install again to rename it" >&2
  fi
}

# TWO WAYS IN. Beside the game, as a proxy of its dstorage.dll: everywhere, and the only way on
# CrossOver. Or loaded by NotProton's "Game fix" row, with none of the fix's code in the game's
# folder (--plugin or MGVF_FIX_WAY=plugin; --folder names the other; game-fix-row.sh says where
# it can be done): the fix then reaches the game's own dstorage.dll under its own name
# (ng4-observe.c). Either way DirectStorage has to be off, and either way the fix's DLL does it
# in the game (2026-12-08). By the row nothing of the game's is touched (until then the row
# meant to rename dstoragecore.dll too, and looked for it where the game has none): nothing in
# the game's folder for Steam to undo, and nothing that needs the game, so the fix can be laid
# down before Steam has it (game-fixes-ahead.txt). Beside the game DirectStorage/dstoragecore.dll
# is renamed as well, which a file verification in Steam undoes (--status then says broken, and
# an install renames it again). An install that names no way keeps the one in place. The files
# the row's way uses are named here: the app carries what its installers name.
GFR_PARTS=("$HERE/notproton-plugins.sh" "$HERE/np-plugin-shared.conf" "$HERE/np-plugin-game-fix.conf"
           "$HERE/mgf-game-fixes.dll" "$HERE/steam-launch-options.pl")
. "$HERE/game-fix-row.sh"
# Its install by the row lays down files alone once the switches are in the launch options, so
# the agent may run it with Steam open (np_files_only_gate; opted in, 2026-12-14).
NP_FILES_WITH_STEAM_OPEN=1
gfr_setup "$GAME" "NINJAGAIDEN4-Steam.exe" "$PROXY"
# A row install made before 2026-12-08 renamed dstoragecore.dll in the game folder, if it was
# there: a restore by the row gives it back. Only that rename, and never over a file that is
# already there.
gfr_also_restore() {
  if [ -f "$OLDCORE.mgvf-off" ] && [ ! -f "$OLDCORE" ]; then
    mv "$OLDCORE.mgvf-off" "$OLDCORE" || return 1
  fi
}
gfr_main "$0" "$ACTION" "${3:-}" "$GAME"
if [ "$ACTION" = --install ]; then ACTION=install; fi

case "$ACTION" in
  --status) status; exit 0 ;;
  --restore)
      # Put the original back only if ours is the one in the way. Restoring over
      # a folder that was never patched would delete a real DLL.
      #
      # That was a comment and not a check. The only guard was `[ -f "$REAL" ]`,
      # so a folder whose live dstorage.dll is the game's own -- after a Steam
      # verification, say -- had that genuine DLL removed and replaced by
      # whatever the stale copy happened to be.
      [ -f "$REAL" ] || { echo "nothing to restore"; exit 0; }
      if [ -f "$CARRIER" ] && ! is_ours "$CARRIER"; then
        echo "error: $CARRIER is the game's own, not ours -- nothing was changed." >&2
        echo "       $REAL is a leftover copy; remove it by hand if you want it gone." >&2
        exit 1
      fi
      rm -f "$CARRIER"
      mv "$REAL" "$CARRIER"
      # Only undo the rename this script made, and never over a file that is
      # already there: a user who had renamed DirectStorage by hand keeps their
      # own arrangement. Both places: the core's, and the one an install before
      # 2026-12-08 used.
      for core in "$CORE" "$OLDCORE"; do
        if [ -f "$core.mgvf-off" ]; then
          if [ -f "$core" ]; then
            # Both present: the game brought its own back, so the live one wins
            # and the copy is left alone rather than deleted. Install overwrites
            # it next time round, so this does not wedge anything.
            echo "note: $core.mgvf-off is a leftover copy; the game's own is back" >&2
          else
            mv "$core.mgvf-off" "$core"
          fi
        fi
      done
      echo "restored — the game is back to its own dstorage.dll"
      exit 0 ;;
  install) ;;
  *) usage ;;
esac

[ -f "$PROXY" ] || { echo "error: no proxy at $PROXY" >&2; exit 1; }
[ -f "$CARRIER" ] || { echo "error: no dstorage.dll in $GAME" >&2; exit 1; }

# Idempotent: installing twice must not rename our own proxy into the slot the
# original belongs in, which would leave the game with two copies of the fix and
# no DirectStorage at all.
#
# Asking `[ ! -f "$REAL" ]` was the wrong question, and a destructive one. After
# a Steam verification the live dstorage.dll is the game's own again -- possibly
# newer -- while our saved copy is stale; that test saw $REAL and skipped the
# move, and the cp below then overwrote the freshly restored original, whose
# only copy it was. The right question is which of the two is ours.
moved=0
if is_ours "$CARRIER"; then
  [ -f "$REAL" ] || {
    echo "error: $CARRIER is already ours but $REAL is gone." >&2
    echo "       Verify the game files in Steam, then run this again." >&2
    exit 1
  }
else
  [ -e "$REAL" ] && echo "  $REAL was left over from before; the live dstorage.dll is the game's own, so it replaces it"
  mv -f "$CARRIER" "$REAL"
  moved=1
fi
# The rollback undoes this run, and only this run. Re-running over an install
# that is already ours moves nothing, so putting $REAL back there would not be a
# rollback -- it would be an uninstall performed by a failed repair.
cp "$PROXY" "$CARRIER" || {
  [ "$moved" = 1 ] && mv -f "$REAL" "$CARRIER" 2>/dev/null
  echo "error: could not install the proxy" >&2; exit 1
}

# DirectStorage off, which the header has always declared mandatory. The DLL
# does it in the game as well (2026-12-08); this keeps the core out of reach of
# a way into DirectStorage the DLL's hooks miss. Reversible, and a no-op once it
# is already off. Until 2026-12-08 it looked in the game folder itself, where
# Steam's copy of the game has no dstoragecore.dll, so it never renamed anything.
#
# The move overwrites any leftover .mgvf-off on purpose. Refusing when one
# existed made the repair impossible exactly where it was needed: a Steam
# verification brings dstoragecore.dll back beside the old copy, --status calls
# that `broken`, and an install that declined to touch it left the state
# unreachable by any button while still printing "installed".
if [ -f "$CORE" ]; then
  mv -f "$CORE" "$CORE.mgvf-off"
  echo "  DirectStorage turned off: DirectStorage/dstoragecore.dll -> dstoragecore.dll.mgvf-off"
fi
echo "installed — answer the codec gate, decode in software, and repair D3DMetal 4's fences"
