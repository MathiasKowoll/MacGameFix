#!/usr/bin/env bash
#
# Install (or remove) what EA SPORTS FC 27 needs to start with FC 27 Live Editor from Steam's Play.
#
#   install-fc27-live-editor.sh <game folder>            install
#   install-fc27-live-editor.sh <game folder> --status   report
#   install-fc27-live-editor.sh <game folder> --restore  remove
#
# The prefix is MGVF_BOTTLE: the Steam Play prefix NotProton keeps for the game,
#   .../steamapps/compatdata/4080220/pfx
#
# AT YOUR OWN RISK. MacGameFix takes no responsibility for failures in the game: this starts
# it without EA AntiCheat, with a third-party mod tool inside it that the player downloaded
# and provides. MacGameFix made neither FC 27 Live Editor nor its stand-in for EA AntiCheat's
# launcher, does not distribute them, and does not answer for a game that stops working, a
# save or a career that is lost, or what EA does about an account. Offline only. The install
# says so before it ends, and fc27-instructions.md opens with it.
#
# WHAT THIS IS FOR. The Steam copy of EA SPORTS FC 27 starts through the EA app, which checks
# the licence and starts EA AntiCheat's launcher. On a Mac with NotProton (2026-11-23, the
# runner for CrossOver Preview 41303, Rosetta) the EA app and the licence work, and three
# things were in the way of the game with Live Editor (github.com/xAranaktu/FC-27-Live-Editor,
# an editor of players, teams and the career database that runs inside the game, offline),
# and the title update of 2026-11-26 (1.0.143) brought a fourth:
#
#   1. The game imports FindPackagesByPackageFamily from kernel32, which Wine 11.21 lacks:
#      "There is a problem with your game's setup. Please reinstall your game."
#      MacGameFix's engine library (engine/mgf-engine.c), which NotProton loads through the
#      shared "Engine fixes" row and which arms its fix for this game alone, adds it in memory
#      to the kernel32.dll Wine maps in the game's process
#      (engine/package-family/mgf-package-family.c). It does what engine patch 0041 does in the
#      runner's kernelbase.dll and kernel32.dll for every game, so the runner need not carry
#      0041, and a runner that does is left as it is.
#   2. EA AntiCheat's launcher ends after 10 s with 0xE111000B and starts no game. Live
#      Editor's own launcher puts a stand-in in its place for the session; with the stand-in
#      alone the game ends 9 s in, with Live Editor's DLL injected it goes on. So the game
#      runs here only with Live Editor in it, and Steam's Play has to open Live Editor's
#      launcher first, start the game and stay until it is gone: fc27-le-play.sh and
#      fc27-le-run.cmd, from the launch options.
#   3. Live Editor draws its window inside the game by hooking Direct3D methods, and
#      D3DMetal's start with a jump such a hook cannot copy: the game closed the moment the
#      hooks went in. MacGameFix's engine library, which NotProton loads into the game through
#      the shared "Engine fixes" row, rewrites those starts in FC 27 alone
#      (d3dmetal-hookable/mgf-d3dmetal-hookable.c).
#   4. From 1.0.143 the game asks Windows the enumerator name of each input device's parent
#      (CM_DRP_ENUMERATOR_NAME) when it sets its controllers up. Wine 11.21 cannot answer it
#      and gives a length of 0, which the game takes for good: it wipes its own memory and
#      stays at a black window, in its crash handler. The engine library answers the name in
#      FC 27's process (engine/enumerator-name/mgf-enumerator-name.c).
#
# LIVE EDITOR IS THE PLAYER'S TO PROVIDE. It is not part of MacGameFix and nothing here
# downloads it or looks for it: its author distributes it, and each version is made for one
# version of the game. The player unpacks the download, and the install ASKS for the folder
# (the one that holds Launcher.exe and FCLiveEditor.DLL, or the one around it), every time it
# is run from MacGameFix's window, with that window's own folder panel. That is also how a new
# version goes in, by hand: install again and choose the new folder. The copy that was in use
# is kept once, as LiveEditor.previous, for the Lua scripts and anything else the player kept in
# it. Because it asks, the fix is installed from the window only (MGVF-BY-HAND): the agent never
# runs it in the background.
# The window checks the folder as editor_in does (MGVF-BY-HAND-FOLDER) and always passes
# MGVF_LIVE_EDITOR: the folder chosen, or "keep" for the copy in use, which its Update passes
# with MGVF_UPDATE=1 when an older play script is in place (--status "outdated"): MacGameFix's
# newer parts go in and the Live Editor in use stays. Install Again… on one in place or half in
# place offers Keep the One in Use, which passes "keep" too, unless --status says "MacGameFix has no
# copy of" it: the window reads those words. A panel the player cancels runs nothing.
# From a terminal nothing is asked either: without MGVF_LIVE_EDITOR the copy in use stays. Only
# an older window, which passes neither, opens macOS's folder chooser below, where Cancel keeps
# the copy in use.
#
# A GAME UPDATE. Each Live Editor is made for one version of the game. When a folder is chosen,
# the install writes installed-for.txt beside the copy: Steam's build of the game and FC27.exe's
# size and time. --status answers "broken" with "Why: the game updated since your Live Editor was
# installed" once FC27.exe is not that file any more; a new build from Steam that leaves FC27.exe
# as it was (languages, content) is not one. Only a folder chosen writes it again: Keep the One in
# Use, Update and a cancelled chooser leave the warning. The window shows it as "Needs a new Live
# Editor" with the author's page (MGVF-BY-HAND-BROKEN-LINE, MGVF-BY-HAND-PAGE), and MacGameFix's
# agent, which runs --status alone (MGVF_STATUS_ONLY=1), says it once in a notification. At Play,
# fc27-le-play.sh compares the same file and fc27-le-run.cmd says it in its window. An install from
# before the file has none, and reads as it did.
#
# What stops it is said by --status as "blocked" with a "Why:" line, which the window shows
# before anybody clicks: no prefix yet, a CrossOver bottle, or a runner it is not for. None of
# them is a recipe a catalog brings, so none is "norecipe".
#
# WHAT IT PUTS WHERE.
#   - The Live Editor folder the player chose, copied to
#     ~/Library/Application Support/MacGameFix/fc27-live-editor/LiveEditor.
#   - installed-for.txt beside it: what the game was when that Live Editor was chosen.
#   - fc27-le-play.sh and fc27-le-run.cmd beside it, and fc27-squads.pl, which the play script
#     runs at each start to add EA's newest squads to the game's saved squads.
#   - In Steam's launch options for the game: the play script before %command%
#     (steam-launch-options.pl; Steam must be closed).
#   - In NotProton's plugins folder: no row of its own. The game is added to MacGameFix's shared
#     rows (notproton-plugins.sh, np-plugin-shared.conf, plugins/mgf-shared.conf), shown on its
#     Compatibility page with every game that uses them: "Engine fixes", whose library,
#     mgf-engine.dylib, adds the function the activation asks for and makes D3DMetal's methods
#     hookable for Live Editor's window; "Start through the mod tool", the switch the play script
#     reads; and "Play opens", the game, the game with Wine's exception notes for a report, or
#     Live Editor's launcher window. The two switches go on by the install that first brings
#     them. Whatever a player may set is a row: nothing is typed into the launch options by hand.
#     The library needs NotProton's plugin host, which NotProton has from 1.3.0
#     (NP_HOST_NEEDED); the install refuses without it. An earlier install's rows of its own, mgf-d3dmetal-hookable.dylib and
#     mgf-package-family.dylib are taken out.
# Nothing is written into the prefix. Live Editor's launcher keeps its own settings there
# (C:\FC 27 Live Editor), and the play script raises one of them, the injection delay. At
# each Play, fc27-squads.pl adds a saved squad file to the game's settings folder when EA has
# new squads; it never replaces one, and removing the fix leaves those files to the player.
#
# THE GAME FOLDER. This script puts nothing in it. Live Editor's launcher does, while a session
# starts: it keeps EA AntiCheat's launcher as EAAntiCheat.GameServiceLauncher.exe.backup, puts
# its stand-in there and gives the file back when it closes. A session that is cut short can
# leave the backup behind; --restore puts it back when it finds one.
#
# WHAT IT DOES NOT DO. Nothing here reads, changes or re-creates Live Editor, its DLL or its
# stand-in: they run as their author made them, started by their own launcher.
#
# Played on 2026-11-23 with these steps done by hand: licence checked by the EA app, the game
# to its main menu with Live Editor's window on F9, a session of 4 min 35 s closed by the
# player. Not played: the editors themselves, a long session, a match.
#
# MGVF-SCOPE: prefix
# MGVF-ONLY: notproton
# MGVF-GAME: EA SPORTS FC 27 | FC27.exe |
# MGVF-TESTING: Mathias Kowoll
# MGVF-INSTRUCTIONS: fc27-instructions.md
# MGVF-BY-HAND: It asks you for your Live Editor folder, so it is never run in the background: install it again from here when a game update needs a new Live Editor.
# MGVF-BY-HAND-REMOVE: Steam's Play starts the game's own launcher again, which does not start the game on a Mac. Your Live Editor folder stays.
# MGVF-BY-HAND-BROKEN: Needs a new Live Editor
# MGVF-BY-HAND-BROKEN-LINE: The game updated. Live Editor works only with the version it was made for: when its author has one for this update, download it and choose it here. Until then the game does not start with it.
# MGVF-BY-HAND-PAGE: Live Editor's Page | https://github.com/xAranaktu/FC-27-Live-Editor
# MGVF-BY-HAND-ASK: Install your Live Editor? | Next you choose the Live Editor folder you downloaded and unpacked, the version for this game update. Live Editor is not part of MacGameFix: you use it at your own risk, offline only. Do it again after each game update. | Choose Folder…
# MGVF-BY-HAND-BUTTONS: Choose Live Editor… | Install Again… | Choose New Live Editor…
# MGVF-BY-HAND-LINE: Needs your own Live Editor folder.
# MGVF-BY-HAND-FOLDER: MGVF_LIVE_EDITOR | Choose the Live Editor folder you unpacked: the one with Launcher.exe and FCLiveEditor.DLL. | Launcher.exe, FCLiveEditor.DLL, FakeEAACLauncher/EAAntiCheat.GameServiceLauncher.exe | That folder has no Live Editor in it. Choose the unpacked folder with Launcher.exe.
# MGVF-BY-HAND-AFTER: Before you play
# MGVF-WHY: The Steam copy only starts on a Mac with FC 27 Live Editor in it, a mod tool you download and provide: EA AntiCheat's launcher starts nothing here, and the game closed the moment the editor's window went in. This asks you for your Live Editor folder and copies it, gives the game, alone, the Windows function its activation asks for, loads a library that lets its Direct3D hooks work on D3DMetal and makes Steam's Play start the game with it. Offline, without EA AntiCheat or online modes. NotProton with CrossOver Preview 41303 (Rosetta) only. AT YOUR OWN RISK: MacGameFix does not answer for failures in the game, its saves, its mods or your account.
# MGVF-CREDIT: xAranaktu, FC 27 Live Editor, the mod tool this starts and does not include | https://github.com/xAranaktu/FC-27-Live-Editor
# MGVF-CREDIT: xAranaktu, FIFASquadFileDownloader, whose squad unpacker fc27-squads.pl ports (MIT) | https://github.com/xAranaktu/FIFASquadFileDownloader
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-or-later

set -euo pipefail

usage() { sed -n '3,7p' "$0" >&2; exit 1; }
[ $# -ge 1 ] || usage
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/bottles.sh"
. "$HERE/np-prefix-build.sh"
. "$HERE/notproton-plugins.sh"

GAME="${1%/}"
MODE="${2:---install}"
# See install-p5s-bridge.sh: a read-only caller must never land on --install.
if [ "${MGVF_STATUS_ONLY:-0}" = 1 ]; then MODE=--status; fi
case "$MODE" in --install|install|--status|--restore) ;; *) usage ;; esac

[ -f "$GAME/FC27.exe" ] || {
  echo "error: no FC27.exe in $GAME" >&2
  echo "       Pick the folder EA SPORTS FC 27 is installed in." >&2
  exit 1
}

APPID=4080220
PLAY="$HERE/fc27-le-play.sh"
RUN="$HERE/fc27-le-run.cmd"
SQUADS="$HERE/fc27-squads.pl"
OPTIONS="$HERE/steam-launch-options.pl"
ENGINE="$HERE/mgf-engine.dylib"
SHARED_ROWS="$HERE/np-plugin-shared.conf"
STORE="${MGVF_FC27_STORE:-$HOME/Library/Application Support/MacGameFix/fc27-live-editor}"
EDITOR="$STORE/LiveEditor"
STEAM="${MGVF_STEAM_ROOT:-$HOME/Library/Application Support/Steam}"
AC="EAAntiCheat.GameServiceLauncher.exe"

PFX="${MGVF_BOTTLE:-}"; PFX="${PFX%/}"
# What stops the install here, with what to do, for the window to show before a click.
blocked() { echo "Why: $1" >&2; echo blocked; exit 0; }
refuse() { echo "error: $1" >&2; echo "       Nothing was changed." >&2; exit 1; }
if [ -z "$PFX" ] || [ ! -f "$PFX/system.reg" ] || [ ! -d "$PFX/drive_c" ]; then
  [ "$MODE" = --status ] && blocked "Start the game once from Steam for macOS with NotProton, then Scan again."
  refuse "no prefix to work on: start the game once from Steam so NotProton makes its prefix, then install again."
fi
if [ -f "$PFX/cxbottle.conf" ] || [ ! -f "$(dirname "$PFX")/notproton-build" ]; then
  [ "$MODE" = --status ] && blocked "The game runs in a CrossOver bottle, and this works only with NotProton."
  refuse "$PFX is not a prefix NotProton keeps; this is for NotProton only."
fi

# notproton-build: the runner's build on the first line (27.0.0.41303-fex), and on the second
# what it runs on ("... - Rosetta" or "... - FEX"). MGVF_CX, when the app passes it, is that
# runner's CrossOver folder.
BUILD=""; SIDE=""
{ IFS= read -r BUILD || true; IFS= read -r SIDE || true; } < <(np_prefix_build "$PFX" || true)
RUNNER="${MGVF_CX:-$HOME/Library/Application Support/notproton/runners/crossover-$BUILD/CrossOver}"
RUNNER="${RUNNER%/}"
right_runner() {
  case "$BUILD" in 27.0.0.41303|27.0.0.41303-fex|27.0.0.41428|27.0.0.41428-fex|27.0.0.41531|27.0.0.41531-fex) ;; *) return 1 ;; esac
  case "$SIDE" in *Rosetta*) return 0 ;; esac
  return 1
}

# The shared rows get the group "MacGameFix" where NotProton knows groups, as F1 25's do
# (install-f125-swofty.sh says how a NotProton that knows groups is told from one that does not).
ROWS="$HERE/np-plugin-fc27-live-editor.conf"
np_knows_groups() {
  case "${MGVF_NOTPROTON_GROUPS:-}" in 0) return 1 ;; 1) return 0 ;; esac
  local run
  for run in "$STEAM"/compatibilitytools.d/notproton-*/run; do
    [ -f "$run" ] && LC_ALL=C /usr/bin/grep -qF 'names[i] == "group"' "$run" && return 0
  done
  return 1
}
np_plugins_setup "$APPID" "$PFX" "$ROWS"
# The game's rows are MacGameFix's shared ones (np-plugin-shared.conf), in the group
# "MacGameFix" where NotProton knows groups.
NP_SHARED_TEMPLATE="$SHARED_ROWS"; NP_SHARED_LIBRARY="$ENGINE"
NP_SHARED_USES="NOTPROTON_MGF_ENGINE NOTPROTON_MGF_MODTOOL NOTPROTON_MGF_PLAY"
if np_knows_groups; then NP_SHARED_GROUP="MacGameFix"; fi
NP_WRAPPER="$STORE/fc27-le-play.sh"
# NotProton loads a row's library through its plugin host; without it the rows are not offered.
host_ok() { [ -f "$NP_SUPPORT/plugin-host.dylib" ]; }
JOURNAL="$PFX/.mgf-fc27-launch-options.json"

options() { /usr/bin/perl "$OPTIONS" "$1" "$APPID" "$JOURNAL" --wrapper "$STORE/fc27-le-play.sh"; }

# A folder is a Live Editor when it holds its launcher, its DLL and its stand-in.
is_editor() { [ -s "$1/Launcher.exe" ] && [ -s "$1/FCLiveEditor.DLL" ] && [ -s "$1/FakeEAACLauncher/$AC" ]; }
editor_ok() { is_editor "$EDITOR"; }
# The folder as the player gave it, or the one folder inside it that is a Live Editor: the
# download unpacks to a folder of its own, and either is a fair thing to point at.
editor_in() {  # <folder>
  local d="${1%/}" inner found="" n=0
  if is_editor "$d"; then printf '%s\n' "$d"; return 0; fi
  for inner in "$d"/*/; do
    inner="${inner%/}"
    is_editor "$inner" && { found="$inner"; n=$((n+1)); }
  done
  [ "$n" = 1 ] && printf '%s\n' "$found"
}
# macOS's folder chooser, from MacGameFix's window only. Prints the folder, or nothing when the
# player cancels. MGVF_CHOOSER stands in for it in the tests.
ask_folder() {
  local prompt="Choose your FC 27 Live Editor folder: the one that holds Launcher.exe and FCLiveEditor.DLL."
  editor_ok && prompt="$prompt Cancel keeps the Live Editor already in use."
  if [ -n "${MGVF_CHOOSER:-}" ]; then "$MGVF_CHOOSER" "$prompt" 2>/dev/null || true; return 0; fi
  /usr/bin/osascript -e 'on run argv' -e 'try' -e 'return POSIX path of (choose folder with prompt (item 1 of argv))' \
    -e 'on error' -e 'return ""' -e 'end try' -e 'end run' "$prompt" 2>/dev/null || true
}
# The folder this install takes, or nothing when the copy in use stays.
chosen() {
  local d=""
  if [ "${MGVF_LIVE_EDITOR:-}" = keep ]; then d=""
  elif [ -n "${MGVF_LIVE_EDITOR:-}" ]; then d="${MGVF_LIVE_EDITOR%/}"
  elif [ "${MGVF_UPDATE:-0}" = 1 ] && editor_ok; then d=""
  elif [ "${MGVF_FRONTEND:-}" = app ]; then d="$(ask_folder)"; d="${d%/}"
  fi
  [ -n "$d" ] && printf '%s\n' "$d"
  return 0
}
# TOOK=1 once a folder was copied; the Live Editor already in use chosen again copies nothing.
TOOK=0
take_editor() {  # <folder>
  local from="$1"
  if editor_ok && cmp -s "$from/FCLiveEditor.DLL" "$EDITOR/FCLiveEditor.DLL" && cmp -s "$from/Launcher.exe" "$EDITOR/Launcher.exe"; then
    echo "  $from is the Live Editor already in use: kept in $EDITOR"
    # The chooser opens where the last folder was chosen: that folder again is no Live Editor for
    # a game update, and the update stays said.
    game_updated && echo "  the game update is still said: this is the Live Editor chosen before it"
    return 0
  fi
  mkdir -p "$STORE"
  rm -rf "$EDITOR.new"
  ditto "$from" "$EDITOR.new" || { rm -rf "$EDITOR.new"; echo "error: could not copy $from" >&2; return 1; }
  # A copy of a folder that was used elsewhere brings that use's logs along.
  rm -rf "$EDITOR.new/Logs"
  if [ -d "$EDITOR" ]; then rm -rf "$EDITOR.previous"; mv "$EDITOR" "$EDITOR.previous"; echo "  the copy that was in use is kept as $EDITOR.previous"; fi
  mv "$EDITOR.new" "$EDITOR"
  TOOK=1
  echo "  copied from $from"
}

# What the game was when the Live Editor in use was chosen (installed-for.txt): Steam's build, and
# FC27.exe's size and time, which a game update changes and fc27-le-play.sh compares too.
FOR="$STORE/installed-for.txt"
exe_now() { stat -L -f '%z %m' "$GAME/FC27.exe" 2>/dev/null; }
build_now() {
  local acf="$GAME/../../appmanifest_$APPID.acf"
  [ -r "$acf" ] && sed -n 's/^[[:space:]]*"buildid"[[:space:]]*"\([0-9]*\)".*/\1/p' "$acf" | head -1
  return 0
}
write_installed_for() {
  printf '# EA SPORTS FC 27 when this Live Editor was chosen. --status and fc27-le-play.sh compare\n# FC27.exe with the exe line: a game update changes it, and Live Editor is made for one version.\nbuildid = %s\nexe = %s\nfolder = %s\n' \
    "$(build_now)" "$(exe_now)" "$GAME" > "$FOR.new" && mv -f "$FOR.new" "$FOR"
}
# The game updated since: FC27.exe is not the file it was. No file, no answer (an older install).
game_updated() {
  local was=""
  [ -r "$FOR" ] && was="$(sed -n 's/^exe = //p' "$FOR" | head -1)"
  [ -n "$was" ] && [ "$was" != "$(exe_now)" ]
}

scripts_ok() { cmp -s "$PLAY" "$STORE/fc27-le-play.sh" && cmp -s "$RUN" "$STORE/fc27-le-run.cmd" && cmp -s "$SQUADS" "$STORE/fc27-squads.pl"; }
scripts_any() { [ -e "$STORE/fc27-le-play.sh" ] || [ -e "$STORE/fc27-le-run.cmd" ] || [ -e "$STORE/fc27-squads.pl" ]; }

stopped() {
  local rc=0
  bottle_server_alive "$PFX" || rc=$?
  case "$rc" in
  1) return 0 ;;
  0) echo "error: something is running in $PFX." >&2
     echo "       Quit EA SPORTS FC 27 and wait for Steam to show it stopped, then try again. Nothing was changed." >&2 ;;
  *) echo "error: cannot tell whether anything runs in $PFX. Nothing was changed." >&2 ;;
  esac
  return 1
}

case "$MODE" in
--status)
  right_runner || blocked "Needs NotProton's runner for CrossOver Preview 41531, 41428 or 41303 on Rosetta; the game runs on the one for CrossOver ${BUILD%-fex}${SIDE:+ (${SIDE##* - })}. Choose the Rosetta 41428 runner for the game in NotProton, start the game once, then Scan again."
  echo "looking at $STORE, NotProton's plugins and Steam's launch options"
  have=0; of=4; why=""; old_scripts=0
  miss() { why="${why:+$why; }$1"; }
  editor_ok && have=$((have+1)) || miss "MacGameFix has no copy of your Live Editor"
  scripts_ok && have=$((have+1)) || { scripts_any && old_scripts=1; miss "the play script is not in place"; }
  wrapped=0; options status >/dev/null 2>&1 && { have=$((have+1)); wrapped=1; } || miss "Steam's launch options do not start the play script"
  # The rows' files only: a row the player switched off is not a broken fix.
  rows="$(np_plugins_status 2>/dev/null | tail -1)"
  [ "$rows" = installed ] && have=$((have+1)) || miss "the game's rows or the library are not in NotProton's plugins folder"
  # Absent is judged by what is only ever this script's: the play script, the launch option and
  # the rows. The Live Editor folder is the player's and stays after a restore.
  if [ "$wrapped" = 0 ] && ! scripts_any && [ "$rows" = absent ]; then echo absent
  elif game_updated; then
    # Before anything else: whatever else is missing, a new Live Editor chosen puts it back too.
    echo "Why: the game updated since your Live Editor was installed${why:+; $why}" >&2
    echo broken
  elif [ "$have" -eq "$of" ] && host_ok; then echo installed
  elif [ "$have" -eq "$of" ]; then
    echo "Why: everything is in place, but NotProton's plugin host is not, so the rows that load the libraries are not offered, and the game says \"There is a problem with your game's setup\": $NP_HOST_NEEDED" >&2
    echo half
  elif [ "$have" -eq $((of-1)) ] && [ "$old_scripts" = 1 ] && editor_ok; then
    echo "Why: MacGameFix has a newer play script for the game." >&2
    echo outdated
  else
    echo "Why: $why" >&2
    echo half
  fi
  exit 0 ;;
--restore)
  stopped || exit 1
  [ ! -f "$JOURNAL" ] || options preflight >/dev/null || exit 1
  [ ! -f "$JOURNAL" ] || options restore >/dev/null || exit 1
  # After the play script is out of the launch options: the rows' switches are plain variables.
  np_plugins_restore || exit 1
  rm -f "$STORE/fc27-le-play.sh" "$STORE/fc27-le-run.cmd" "$STORE/fc27-squads.pl" "$STORE/fc27-squads.log"
  # What a session that was cut short leaves in the game folder: the game's own file, kept by
  # Live Editor's launcher under another name, with the stand-in in its place.
  if [ -f "$GAME/$AC.backup" ]; then
    mv -f "$GAME/$AC.backup" "$GAME/$AC" && echo "  EA AntiCheat's own launcher is back in the game folder (a session had left Live Editor's stand-in there)"
  fi
  echo "restored -- Steam's Play starts EA SPORTS FC 27's own launcher again"
  echo "  your Live Editor folder stays in $EDITOR, and its settings in the prefix; remove them by hand if you want them gone"
  echo restored
  exit 0 ;;
esac

right_runner || refuse "the game runs on NotProton's runner for CrossOver $BUILD${SIDE:+ ($SIDE)}; this needs CrossOver Preview 41531's, 41428's or 41303's, on Rosetta."
np_plugins_ready || refuse "NotProton's support folder ($NP_SUPPORT) is not there: open NotProton once, then install again."
host_ok || refuse "NotProton's plugin host ($NP_SUPPORT/plugin-host.dylib) is not there, and the rows that load the libraries need it: $NP_HOST_NEEDED. Install such a NotProton, then install again."
[ -f "$ENGINE" ] && [ -f "$SHARED_ROWS" ] || refuse "mgf-engine.dylib and np-plugin-shared.conf are not beside the installer."
stopped || exit 1
# Everything that can refuse without the player's folder does so before the player is asked,
# and everything that can refuse at all before anything is written.
if ! np_plugins_preflight || ! options preflight >/dev/null; then exit 1; fi
GIVEN="$(chosen)"
FROM=""
if [ -n "$GIVEN" ]; then
  FROM="$(editor_in "$GIVEN" || true)"
  [ -n "$FROM" ] || refuse "$GIVEN is not a Live Editor folder: it, or one folder inside it, has to hold Launcher.exe, FCLiveEditor.DLL and FakeEAACLauncher."
elif ! editor_ok; then
  echo "error: no Live Editor folder was given." >&2
  echo "       FC 27 Live Editor is not part of MacGameFix: download it from its author and unpack it," >&2
  if [ "${MGVF_FRONTEND:-}" = app ]; then echo "       then install again and choose the unpacked folder when you are asked." >&2
  else echo "       then install again with MGVF_LIVE_EDITOR=<the unpacked folder>." >&2; fi
  echo "       Nothing was changed." >&2
  exit 1
fi

# The steps in plain words: the window shows the words after "] " up to the first ":".
if [ -n "$FROM" ]; then
  echo "[1/3] copying your Live Editor"; take_editor "$FROM" || exit 1
  # A folder chosen and copied is the Live Editor for the game as it is now; keeping the one in
  # use is not, nor choosing it again.
  if [ "$TOOK" = 1 ]; then write_installed_for; fi
else echo "[1/3] keeping your Live Editor"; echo "  kept in $EDITOR"; fi
editor_ok || refuse "the Live Editor folder is not usable in $EDITOR."

echo "[2/3] the play script"
cp "$PLAY" "$STORE/fc27-le-play.sh.new" && chmod 755 "$STORE/fc27-le-play.sh.new" && mv -f "$STORE/fc27-le-play.sh.new" "$STORE/fc27-le-play.sh"
cp "$RUN" "$STORE/fc27-le-run.cmd.new" && mv -f "$STORE/fc27-le-run.cmd.new" "$STORE/fc27-le-run.cmd"
cp "$SQUADS" "$STORE/fc27-squads.pl.new" && mv -f "$STORE/fc27-squads.pl.new" "$STORE/fc27-squads.pl"

echo "[3/3] setting up Steam's Play: NotProton's rows and library, and Steam's launch options"
np_plugins_install || exit 1
options install >/dev/null || exit 1
# The Pipeline cache plugin, on by default for this game (the user, 2026-12-15): asked of the app,
# which puts it in and switches it on past the play script (notproton-plugins.sh, np_plugin_want).
np_plugin_want NOTPROTON_MGF_PIPELINE_CACHE "$APPID" "Pipeline cache" || exit 1

echo "installed"
# What the player needs before the first Play. The window shows these lines in "Before you play"
# (MGVF-BY-HAND-AFTER), each line a paragraph and a "WARNING: " one in orange; a terminal gets
# the warning in a box.
if [ "${MGVF_FRONTEND:-}" = app ]; then
  echo "  WARNING: AT YOUR OWN RISK. MacGameFix takes no responsibility for failures in the game. EA SPORTS FC 27 now starts without EA AntiCheat, with FC 27 Live Editor inside it: a third-party mod tool that you downloaded, that MacGameFix neither made nor distributes. Offline only. A game that stops working, a save or career that is lost, or what happens to an account is not MacGameFix's to answer for. Removing the fix gives Steam's Play back."
else
  echo
  echo "  ****************************************************************************"
  echo "  *  WARNING: AT YOUR OWN RISK                                               *"
  echo "  *  MacGameFix takes no responsibility for failures in the game.            *"
  echo "  *  EA SPORTS FC 27 now starts without EA AntiCheat, with FC 27 Live        *"
  echo "  *  Editor inside it: a third-party mod tool that you downloaded, that      *"
  echo "  *  MacGameFix neither made nor distributes. Offline only. A game that      *"
  echo "  *  stops working, a save or career that is lost, or what happens to an     *"
  echo "  *  account is not MacGameFix's to answer for. Removing the fix gives       *"
  echo "  *  Steam's Play back.                                                      *"
  echo "  ****************************************************************************"
  echo
fi
echo "  Steam's Play now starts EA SPORTS FC 27 with Live Editor; F9 shows its window in the game."
echo "  The first Play only has Live Editor's launcher write its settings, and asks you to press Play again."
echo "  Each Play also adds EA's newest squads, when there are new ones: Customise > Squads > Load Squads."
echo "  On the game's Compatibility page in NotProton, \"Play opens\" chooses Live Editor's launcher window, or exception notes for a report."
if [ "${MGVF_FRONTEND:-}" = app ]; then
  echo "  A new version of Live Editor: download and unpack it, then choose it with Install Again… or Choose New Live Editor… in Games."
else
  echo "  A new version of Live Editor: download and unpack it, install this again and choose the new folder."
fi
