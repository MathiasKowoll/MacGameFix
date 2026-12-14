#!/usr/bin/env bash
#
# Game fixes laid down in NotProton's plugins folder before the game is installed, so that a game
# installed or bought later already has its fix (game-fixes-ahead.txt names the games).
#
#   notproton-game-fixes-ahead.sh             install: Steam and NotProton have to be closed
#   notproton-game-fixes-ahead.sh --status    installed, half, absent, or unavailable
#   notproton-game-fixes-ahead.sh --restore   taken out again, for the games Steam does not have
#   notproton-game-fixes-ahead.sh --list      "<app id> <row>" for each game laid down and each row
#                                             it uses, and for each game of game-switches-ahead.txt
#                                             (the app switches them on, installed or not)
#
# WHY. Suggested by NotProton's author (2026-12-08): keep every plugin and patch installed, so a
# game installed later finds its fix in place. A game's fix used to go in once MacGameFix found
# the game on disk, and only after the player's OK.
#
# HOW. Each game's own installer does it, so what goes into the folder is what that installer
# writes for the game: run with MGVF_FIX_AHEAD=1 (game-fix-row.sh, "AHEAD OF THE GAME") against
# a folder made for it here, in a Steam library of its own in a temporary folder, holding an
# empty file of the executable its MGVF-GAME line names. Nothing of the game's is read: the
# installers that go in by the Game fix row, or by a row of the game's own whose DLLs NotProton
# copies into the prefix, decide nothing from the game's files.
#
# A game Steam has is left to MacGameFix's per-game install, as before: the files laid down
# ahead are the same files, so that install reads them as in place; and they are not taken out
# here, which would take a game's fix away from it.
#
# The rows stay off until they are switched on for a game: by the app, while Steam is closed,
# whether Steam has the game or not (RowsByGame, the "ahead" source; until 2026-12-14 only once
# Steam had it), or in the game's Compatibility page. With its switches there, a game's fix goes
# in with Steam open once Steam installs it (the user, 2026-12-14): only writing the launch
# options needs Steam closed.
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-or-later

# No "set -u": the library reads its game's templates as an array, empty here, which the
# system's bash 3.2 takes for unset.
HERE="$(cd "$(dirname "$0")" && pwd)"
MODE="${1:-}"
case "$MODE" in ""|--status|--restore|--list) ;; *) sed -n '3,10p' "$0" >&2; exit 1 ;; esac

. "$HERE/notproton-plugins.sh"
TABLE="$HERE/game-fixes-ahead.txt"
SWITCHES="$HERE/game-switches-ahead.txt"
STEAM_ROOT="${MGVF_STEAM_ROOT:-$HOME/Library/Application Support/Steam}"

# Every game of the table: "<app id>|<installer>|<title>[|<file>,...]".
ahead_games() { /usr/bin/grep -v -E '^[[:space:]]*(#|$)' "$TABLE"; }

# The Steam libraries: Steam's own folder and those libraryfolders.vdf names.
steam_libraries() {
  printf '%s\n' "$STEAM_ROOT"
  /usr/bin/sed -n 's/^[[:space:]]*"path"[[:space:]]*"\(.*\)"[[:space:]]*$/\1/p' "$STEAM_ROOT/steamapps/libraryfolders.vdf" 2>/dev/null
}

# Whether a Steam library has the game.
steam_has() {
  local lib
  while IFS= read -r lib; do
    [ -n "$lib" ] && [ -f "$lib/steamapps/appmanifest_$1.acf" ] && return 0
  done < <(steam_libraries)
  return 1
}

# "<executable>|<carrier folder>" from the installer's MGVF-GAME line for the title.
game_line() {
  /usr/bin/awk -v t="$2" -F' [|] ?' '
    /^# MGVF-GAME: / { n = $0; sub(/^# MGVF-GAME: /, "", n); split(n, f, / \| ?/)
                       if (f[1] == t) { sub(/[[:space:]]+$/, "", f[3]); print f[2] "|" f[3]; exit } }' "$HERE/$1"
}

WORK=""
cleanup() { [ -z "$WORK" ] || /bin/rm -rf "${WORK:?}"; }
trap cleanup EXIT

# The game's installer, run ahead in a folder made for it: its output.
run_installer() {  # run_installer <app id> <installer> <title>[|<file>,...] <mode>
  local id="$1" installer="$2" title="${3%%|*}" files="" mode="$4" line exe carrier lib dir f
  case "$3" in *"|"*) files="${3#*|}" ;; esac
  line="$(game_line "$installer" "$title")"
  [ -n "$line" ] || { echo "Why: $installer has no MGVF-GAME line for $title" >&2; return 1; }
  exe="${line%%|*}"; carrier="${line#*|}"
  [ -n "$WORK" ] || WORK="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/mgf-ahead.XXXXXX")" || return 1
  lib="$WORK/$id/steamapps"
  dir="$lib/common/game${carrier:+/$carrier}"
  # The prefix as NotProton makes it, empty: an installer asks that it is one before it asks
  # anything else. Nothing is written into it ahead.
  /bin/mkdir -p "$dir" "$lib/compatdata/$id/pfx/drive_c" || return 1
  : > "$dir/$exe"
  # The files of the game's an installer looks for before it gets to the row (the table's fourth
  # field): only their names, empty.
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    /bin/mkdir -p "$(dirname "$dir/$f")" && : > "$dir/$f" || return 1
  done < <(printf '%s\n' "$files" | tr ',' '\n')
  MGVF_FIX_AHEAD=1 MGVF_GAME_APPID="$id" MGVF_BOTTLE="$lib/compatdata/$id/pfx" MGVF_FIX_WAY=plugin \
    /bin/bash "$HERE/$installer" "$dir" "$mode" --plugin 2>&1
}

# The games of the table Steam does not have, whose installer this catalog carries (an app's
# catalog carries the installers of the games it offers).
pending() {
  local id installer rest
  ahead_games | while IFS='|' read -r id installer rest; do
    [ -f "$HERE/$installer" ] || continue
    steam_has "$id" || printf '%s|%s|%s\n' "$id" "$installer" "$rest"
  done
}

# Why the fixes cannot be laid down here, on stderr; true when they can.
workable() {
  [ -d "$NP_SUPPORT" ] || { echo "Why: NotProton is not installed" >&2; return 1; }
  [ -f "$NP_SUPPORT/plugin-host.dylib" ] || { echo "Why: NotProton's plugin host is not installed: $NP_HOST_NEEDED" >&2; return 1; }
  np_knows_dll_rows || { echo "Why: the NotProton in Steam does not load a Windows DLL from a row: update NotProton" >&2; return 1; }
}

status() {
  local id installer title word any=0 all=1
  workable || { echo unavailable; return; }
  # Each game's installer asked at once: one after the other they take seconds, and the app asks
  # at every scan.
  [ -n "$WORK" ] || WORK="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/mgf-ahead.XXXXXX")" || return 1
  local n=0
  while IFS='|' read -r id installer title; do
    n=$((n + 1))
    { run_installer "$id" "$installer" "$title" --status | tail -1 > "$WORK/word.$n"; printf '%s\n' "${title%%|*}" > "$WORK/title.$n"; } &
  done < <(pending)
  wait
  while [ "$n" -gt 0 ]; do
    word="$(cat "$WORK/word.$n" 2>/dev/null)"; title="$(cat "$WORK/title.$n" 2>/dev/null)"
    case "$word" in
    installed) any=1 ;;
    absent) all=0 ;;
    *) any=1; all=0; echo "Why: $title: $word" >&2 ;;
    esac
    n=$((n - 1))
  done
  if [ "$all" = 1 ]; then echo installed
  elif [ "$any" = 1 ]; then echo half
  else echo absent; fi
}

# The app ids of the table whose fix is in NotProton's plugins folder.
laid() {
  local id rest
  ahead_games | while IFS='|' read -r id rest; do [ ! -d "$NP_PLUGINS/mgf-game-fixes/$id" ] || echo "$id"; done
}

install() {
  local id installer title out failed=0 done=0
  workable 2>&1 | /usr/bin/sed 's/^Why: /error: /' >&2
  workable 2>/dev/null || return 1
  # Putting them in the first time wants Steam and NotProton closed; keeping them current, as
  # the agent does after a new catalog, does not (notproton-every-game.sh does the same).
  if [ -z "$(laid)" ]; then
    np_too_old && return 1
    if np_steam_running; then echo "error: Steam is open. Quit Steam, then install again; nothing was changed." >&2; return 1; fi
    if np_notproton_running; then echo "error: NotProton is open. Quit NotProton, then install again; nothing was changed." >&2; return 1; fi
  fi
  # Made here, not in run_installer: that runs in a $(...) subshell below, which would make one
  # for each game that the cleanup on exit never sees (a temporary folder left per game at each
  # run until 2026-12-08).
  [ -n "$WORK" ] || WORK="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/mgf-ahead.XXXXXX")" || return 1
  while IFS='|' read -r id installer title; do
    if out="$(run_installer "$id" "$installer" "$title" --install)" && [ "$(printf '%s\n' "$out" | tail -1)" = installed ]; then
      done=$((done + 1))
    else
      failed=1; echo "error: $title: $(printf '%s\n' "$out" | /usr/bin/grep -m1 -E '^error:' | /usr/bin/sed 's/^error: //')" >&2
    fi
  done < <(pending)
  echo "  NotProton: the fixes of $done game(s) Steam does not have yet are in its plugins folder, off until each game is installed"
  [ "$failed" = 0 ]
}

restore() {
  local id installer title failed=0
  while IFS='|' read -r id installer title; do
    run_installer "$id" "$installer" "$title" --restore >/dev/null || { failed=1; echo "error: $title: the fix could not be taken out" >&2; }
  done < <(pending)
  [ "$failed" = 0 ]
}

# The rows each game of the table uses, read from its note in the plugins folder: for every game
# laid down, whether Steam has it now or not. The shared rows its note names that are switches
# (a choice row, such as Forza Horizon 6's profile, is not: the app writes "<row>=1"), and the
# rows of the game's own record. Until 2026-12-08 only the Game fix rows: Rayman Legends Retold
# brings Engine fixes with its fix, without which it does not start, and NINJA GAIDEN 3's fix is
# a row of its own (game-fix-row.sh, gfs_setup).
list() {
  local id f uses
  laid | while IFS= read -r id; do
    for f in "$NP_PLUGINS/mgf-$id.uses" "$NP_PLUGINS/mgf-$id.conf"; do
      [ -f "$f" ] || continue
      uses="$(/usr/bin/sed -n "s/^$NP_SHARED_MARK //p" "$f")"
      [ -z "$uses" ] || np_toggles " $uses " < "$NP_SHARED_CONF"
      np_toggles "" < "$f"
    done | cut -d= -f1 | /usr/bin/grep '^NOTPROTON_MGF_' | sort -u | /usr/bin/sed "s/^/$id /"
  done
  switches
}

# The games whose switch alone goes in ahead (game-switches-ahead.txt, 2026-12-14): "<app id>
# <row>", once a fix is laid down (the Game fix row is then in NotProton's plugins folder), for
# each game whose installer this catalog carries. A game of the other table is named above.
switches() {
  local id row title
  [ -f "$SWITCHES" ] && [ -n "$(laid)" ] || return 0
  /usr/bin/grep -v -E '^[[:space:]]*(#|$)' "$SWITCHES" | while IFS='|' read -r id row title; do
    case "$id" in ""|*[!0-9]*) continue ;; esac
    case "$row" in NOTPROTON_MGF_*) ;; *) continue ;; esac
    ahead_games | /usr/bin/grep -q "^$id|" && continue
    /usr/bin/grep -l -F "# MGVF-GAME: $title |" "$HERE"/install-*.sh > /dev/null 2>&1 || continue
    printf '%s %s\n' "$id" "$row"
  done
}

case "$MODE" in
--status) status ;;
--restore) restore || exit 1; echo "Restored." ;;
--list) list ;;
*) install || exit 1; echo "Installed." ;;
esac
