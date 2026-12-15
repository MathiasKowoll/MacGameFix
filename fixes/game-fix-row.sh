# A game's DLL fix loaded by NotProton's "Game fix" row, with nothing put in the game's folder.
# Sourced by that game's installer, which keeps its own way (a proxy beside the game) as well.
#
#   GFR_PARTS=(<the files below, as "$HERE/<name>">)   the installer names what this way uses,
#                  so the app's build, which carries the files its installers name, carries them
#   . "$HERE/game-fix-row.sh"
#   gfr_setup <game folder> <exe>[,<exe>...] <fix DLL> [<file that goes beside it>...]
#   gfr_can        true when the fix can go in this way here; GFR_WHY says why not
#   gfr_status     installed, outdated (a file of the fix is another build), half or absent,
#                  with "Why:" lines on stderr
#   gfr_install    the DLL, its files and fix.txt, the row, and its switch the first time
#   gfr_restore    all of that out again
#   GFR_REDIRECT="<library>:<function>[,<function>...]"   set before gfr_setup for a fix built
#                  to stand in a library's place beside the game (a d3d11.dll that passes all
#                  on but one function): the loader points the game's imports of those
#                  functions at the fix, which is used as it was built (mgf-game-fixes.c)
#   GFR_MORE=("<DLL>|<exe>[,<exe>...]|<library>:<function>[,<function>...]" ...)   set before
#                  gfr_setup for a second fix of the same game, loaded beside the first: its own
#                  line in fix.txt, under its own executables and with the imports it stands in
#                  for (the redirect may be left empty). A game has one folder there and one
#                  installer, so a game with two fixes names both in that installer.
#   GFR_DIR        where the fix goes: the installer of a fix that makes files for the DLL
#                  (shaders, a settings file) writes them there, in gfr_files
#   gfr_files      a function such an installer defines: it writes those files into GFR_DIR,
#                  and gfr_install runs it after the DLL is in and before fix.txt names the DLL.
#                  With Steam open a game can start while its fix goes in (MGVF_FILES_ONLY,
#                  2026-12-14), and the loader reads fix.txt: so fix.txt is written last, once
#                  everything it loads with is there (Marvel's Spider-Man 2's shaders and settings)
#   gfr_also_install, gfr_also_restore, gfr_also_status   functions an installer may define
#                  before gfr_main for what its fix needs beside the row, whichever way it is in
#                  (a file of the game's that has to be renamed): run after the row's install and
#                  restore, and asked for the word once the row itself reads installed. A fix
#                  with gfr_also_install cannot be laid down before the game (gfr_main_ahead)
#                  unless it defines gfr_also_ahead as well. Since 2026-12-08, when NINJA GAIDEN
#                  4's DLL began turning DirectStorage off itself, only Phantom Blade Zero's
#                  installer defines gfr_also_install and gfr_also_status (its pipeline cache, with
#                  gfr_also_ahead); NINJA GAIDEN 4's gfr_also_restore stays, for the rename an
#                  older install made
#   gfr_also_ahead install|restore|status   the part of that which can go into NotProton's
#                  plugins folder before the game (AHEAD OF THE GAME, below); without it such a
#                  fix is refused ahead
#   gfr_main <this script> <mode> <way, or empty> <the installer's own arguments>...
#                  the whole of it for an installer with nothing of its own to carry between
#                  the ways: called once the game, its executables and the fix's DLL are known
#                  and before the installer acts. It returns only when the installer is to go
#                  on as it always did (beside the game); otherwise it does the work and exits.
#                  The folder's side is asked of the installer itself, run again with
#                  GFR_INNER=1, so nothing of an installer's own checks is written twice.
#
# WHAT GOES WHERE. NotProton's plugins folder gets mgf-game-fixes.dll, the one DLL the row
# loads, and mgf-game-fixes/<Steam app id>/ with the game's fix, the files it reads beside
# itself and fix.txt, which tells the loader which executable gets which DLL
# (mgf-game-fixes.c). The row is one of the shared rows (np-plugin-shared.conf,
# NOTPROTON_MGF_GAME_FIX, or NOTPROTON_MGF_GAME_FIX_LAUNCHED for a game opened by a launcher),
# written and switched on by notproton-plugins.sh like the others.
#
# WHERE IT CAN. The game is one Steam installed (the app id comes from the appmanifest beside
# its library), its prefix is one NotProton keeps, NotProton's plugin host is there, and every
# NotProton in Steam loads a Windows DLL from a row (1.2.9.3 and later). Anywhere else the
# installer's own way is the one: CrossOver, GOG copies, an older NotProton.
#
# MGVF_GAME_APPID and MGVF_BOTTLE answer for a test, which has no Steam library around its folder.
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-or-later

GFR_HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$GFR_HERE/notproton-plugins.sh"

GFR_APPID=""; GFR_PFX=""; GFR_EXES=""; GFR_DLL=""; GFR_FILES=(); GFR_DIR=""; GFR_WHY=""
[ -n "${GFR_REDIRECT+x}" ] || GFR_REDIRECT=""
[ -n "${GFR_PARTS+x}" ] || GFR_PARTS=()
# "<name>|<its one line>" for each setting the fix reads from a file beside itself. Written
# here, not copied: the app carries no file for it. Nioh 3 plays its videos either way, but
# without mgvf-own-decoder-first.txt in this folder the bridge never asked the fix's reader
# first, and the engine's decoder drew the picture (seen 2026-12-05).
[ -n "${GFR_NOTES+x}" ] || GFR_NOTES=()
# A.O.T. 3 DEMO needs a video bridge and, for another fault, a SetCursorPos of its own, and the
# folder, fix.txt and the stale-DLL sweep below are one per game: so the second DLL is named here.
[ -n "${GFR_MORE+x}" ] || GFR_MORE=()
GFR_ROW=NOTPROTON_MGF_GAME_FIX

# The row a game uses. NotProton loads a row's DLL into the executable Steam starts, unless the
# row names processes; a game whose executable is opened by a launcher needs it named, and a row
# takes 8 names (np-plugin-shared.conf, NOTPROTON_MGF_GAME_FIX_LAUNCHED, says what was found).
# So the template decides: the row whose "processes" lines name one of this installer's
# executables, else the row above, which loads into what Steam starts.
gfr_row_for() {
  /usr/bin/awk -v exes="$GFR_EXES" '
    BEGIN { n = split(exes, e, ","); for (i = 1; i <= n; i++) want[tolower(e[i])] = 1 }
    /^\[/ { id = substr($0, 2, length($0) - 2) }
    /^processes[[:space:]]*=/ { v = $0; sub(/^processes[[:space:]]*=[[:space:]]*/, "", v); sub(/[[:space:]]+$/, "", v)
                                if (tolower(v) in want) { print id; exit } }' "$NP_SHARED_TEMPLATE" 2>/dev/null
}

# The Steam library folder a game folder is in, and the app that owns it.
gfr_find() {
  local d="${1%/}" common name m
  GFR_APPID="${MGVF_GAME_APPID:-}"; GFR_PFX="${MGVF_BOTTLE:-}"; GFR_PFX="${GFR_PFX%/}"
  while [ "$d" != "/" ] && [ -n "$d" ]; do
    common="$(dirname "$d")"
    if [ "$(basename "$common")" = common ] && [ "$(basename "$(dirname "$common")")" = steamapps ]; then
      name="$(basename "$d")"
      if [ -z "$GFR_APPID" ]; then
        for m in "$(dirname "$common")"/appmanifest_*.acf; do
          [ -f "$m" ] || continue
          if [ "$(/usr/bin/sed -n 's/^[[:space:]]*"installdir"[[:space:]]*"\(.*\)"[[:space:]]*$/\1/p' "$m" | head -1)" = "$name" ]; then
            GFR_APPID="$(basename "$m" .acf)"; GFR_APPID="${GFR_APPID#appmanifest_}"; break
          fi
        done
      fi
      [ -n "$GFR_PFX" ] || [ -z "$GFR_APPID" ] || GFR_PFX="$(dirname "$common")/compatdata/$GFR_APPID/pfx"
      return 0
    fi
    d="$common"
  done
  return 0
}

gfr_setup() {
  local game="$1"; GFR_EXES="$2"; GFR_DLL="$3"; shift 3
  GFR_FILES=("$@")
  gfr_find "$game"
  case "$GFR_APPID" in ""|*[!0-9]*) GFR_APPID="" ;; esac
  GFR_DIR=""
  [ -n "$GFR_APPID" ] || return 0
  GFR_DIR="$NP_PLUGINS/mgf-game-fixes/$GFR_APPID"
  NP_SHARED_TEMPLATE="$GFR_HERE/np-plugin-shared.conf"
  NP_SHARED_LIBRARY="$GFR_HERE/mgf-game-fixes.dll"
  GFR_ROW="$(gfr_row_for)"; [ -n "$GFR_ROW" ] || GFR_ROW=NOTPROTON_MGF_GAME_FIX
  NP_SHARED_USES="$GFR_ROW"
  NP_SHARED_GROUP=""
  if gfr_knows_groups; then NP_SHARED_GROUP="MacGameFix"; fi
  np_plugins_setup "$GFR_APPID" "${GFR_PFX:-/nonexistent/pfx}" "$GFR_HERE/np-plugin-game-fix.conf"
}

# A NotProton that knows no groups refuses a row that names one (its run script checks the
# field by name). MGVF_NOTPROTON_GROUPS=0 or 1 answers for a test.
gfr_knows_groups() {
  case "${MGVF_NOTPROTON_GROUPS:-}" in 0) return 1 ;; 1) return 0 ;; esac
  local run
  for run in "${MGVF_STEAM_ROOT:-$HOME/Library/Application Support/Steam}"/compatibilitytools.d/[Nn]ot[Pp]roton*/run; do
    [ -f "$run" ] && LC_ALL=C /usr/bin/grep -qF 'names[i] == "group"' "$run" && return 0
  done
  return 1
}

# The shared row is for NotProton's Rosetta tools: its record says "tools = notproton-fex-rosetta*"
# and "tools = notproton-preview*" (plus "tools = notproton-26*", np-plugin-shared.conf), and
# NotProton matches those against the name of the tool the game runs under. On another tool it
# neither shows the row nor loads its DLL, and a fix installed by it would be in place and do
# nothing. (Found on 2026-12-04: Persona 5 Strikers, mapped to the FEX tool, read "installed" and
# its videos' fix was never loaded.)
#
# So the question is asked the way NotProton answers it: the tool Steam maps the game to
# (config.vdf, CompatToolMapping: the game's own entry, else the entry "0", Steam's default for
# every game), against the row's own patterns. The side the prefix was last built for, which
# NotProton writes on the second line of notproton-build, is only what is left when Steam's file
# says nothing: it goes stale. Mortal Shell 2's prefix still said FEX, from October, while the
# game was mapped to the Rosetta tool, and Life is Strange: Reunion's said FEX until the moment
# NotProton rebuilt it (2026-12-04).
gfr_tool() {
  local vdf="${MGVF_STEAM_ROOT:-$HOME/Library/Application Support/Steam}/config/config.vdf"
  [ -r "$vdf" ] || return 0
  /usr/bin/perl -0777 -ne '
    my ($block) = /"CompatToolMapping"\s*\{(.*)/s or exit;
    for my $id ($ENV{GFR_APP}, "0") {
      if ($block =~ /"\Q$id\E"\s*\{[^{}]*?"name"\s+"([^"]+)"/s) { print $1; exit }
    }' "$vdf" 2>/dev/null
}
gfr_row_tools() {
  /usr/bin/awk -v id="[$GFR_ROW]" '$0 == id { on = 1; next } /^\[/ { on = 0 }
    on && /^tools[[:space:]]*=/ { sub(/^tools[[:space:]]*=[[:space:]]*/, ""); print }' "$NP_SHARED_TEMPLATE" 2>/dev/null
}
gfr_rosetta() {
  local tool pattern any=0
  tool="$(GFR_APP="$GFR_APPID" gfr_tool)"
  if [ -n "$tool" ]; then
    while IFS= read -r pattern; do
      [ -n "$pattern" ] || continue
      any=1
      # shellcheck disable=SC2254
      case "$tool" in $pattern) return 0 ;; esac
    done < <(gfr_row_tools)
    # A row with no "tools" line is for every tool.
    [ "$any" = 1 ] || return 0
    return 1
  fi
  /usr/bin/sed -n 2p "$(dirname "$GFR_PFX")/notproton-build" 2>/dev/null | /usr/bin/grep -q Rosetta
}
# "tool: <name>" for the app, which offers the plugins for a game D3DMetal 4.0b3 fixes by itself
# only under a tool whose D3DMetal is older (NotProton's CrossOver 26 tool). Nothing when Steam's
# file does not say.
# Said by every --status of a Game fix row installer: the tool, and, for an installer that set
# NP_FILES_WITH_STEAM_OPEN=1, whether the row's switches are in the game's launch options
# (np_switches_said, 2026-12-14). That line is what lets the agent run the install with Steam
# open, so it is said only where the install by the row lays files and nothing else: since the
# review of 2026-12-14 an installer opts in, rather than every caller of this saying it (Forza
# Horizon 5's and 6's say none, nor Phantom Blade Zero's, whose own preflight needs Steam closed).
# Ahead there are no launch options.
gfr_say_tool() {
  local tool; tool="$(GFR_APP="$GFR_APPID" gfr_tool)"
  [ -z "$tool" ] || echo "tool: $tool"
  if [ "${NP_FILES_WITH_STEAM_OPEN:-0}" = 1 ] && ! gfr_ahead; then gfr_switches_said; fi
}
gfr_switches_said() { np_switches_said; }

# Files only (MGVF_FILES_ONLY, the agent with Steam or NotProton open): a step that does more than
# lay the row's files, such as taking the row out (its switches leave the launch options), is
# refused with 75 before it changes anything, and the agent waits for both to close.
gfr_files_only_refuse() {
  [ "${MGVF_FILES_ONLY:-0}" = 1 ] && ! gfr_ahead || return 0
  echo "error: $1 needs Steam and NotProton closed. Nothing was changed." >&2
  exit 75
}

# The gate of an install by the row, before anything of it is written (np_files_only_gate). A row
# of the game's own (gfs_setup) has its own gate: its switch is in a template not written yet.
gfr_files_only_gate() { np_files_only_gate; }

# What the game runs under, for what an install says.
gfr_tool_said() {
  local tool; tool="$(GFR_APP="$GFR_APPID" gfr_tool)"
  if [ -n "$tool" ]; then printf 'under the tool %s' "$tool"; else printf 'on a NotProton FEX tool'; fi
}

# A game that was never started has no prefix, and NotProton has written nothing beside where
# it will be. Steam's own mapping still says which tool will run it, and the row's files go into
# NotProton's plugins folder and Steam's launch options, not into the prefix: so a game Steam
# maps to a NotProton tool can take the row before its first start. (Found on 2026-12-04: NieR
# Replicant, just installed and mapped to the Rosetta tool, was refused until run once.)
gfr_tool_notproton() {
  case "$(GFR_APP="$GFR_APPID" gfr_tool)" in [Nn]ot[Pp]roton*) return 0 ;; esac
  return 1
}

# MACGAMEFIX'S VIDEO CODECS ROW, WHERE IT TAKES A READER'S PLACE. Several fixes carry MacGameFix's own
# ASF reader (mgvf-asf-reader.dll) for videos no CrossOver decodes, and hand a video to it only when
# Media Foundation refuses it. MacGameFix's Video codecs row (NOTPROTON_OPUS_VP9,
# NotProtonPlugins.swift) brings GStreamer's FFmpeg plugin with the Windows Media decoders, and
# MacGameFix switches it on for every Steam game on a tool it is for (RowsByGame.swift): with it on,
# Media Foundation does not refuse those videos (NieR Replicant, 2026-12-07, played on NotProton's
# Preview 41303 Rosetta tool: no reader asked, picture and sound right). So by the row's way the
# reader stays out where that row can load and is on for the game: its record in NotProton's
# plugins folder requires the named decoder library, every file it requires is there, Steam maps
# the game to a tool the record names, and the game's launch options carry NOTPROTON_OPUS_VP9=1.
# Anywhere else the reader goes in as before: beside the game, in CrossOver, under NotProton's
# CrossOver 26 tool, whose GStreamer is 1.24 and loads none of the row's 1.28 plugins, and where
# the player switched the row off. A game that moves to one of those reads half (the reader is
# missing) and the next install puts the reader back.
#
#   gfr_codecs_drop <library the videos need> <file>   after gfr_setup: <file> leaves the fix's
#                  files where the row plays the game's videos with <library>
GFR_CODECS_ID=NOTPROTON_OPUS_VP9
gfr_codecs_field() { /usr/bin/sed -n "/^\[$GFR_CODECS_ID\]/,/^\[/s|^$2 = ||p" "$1"; }
gfr_codecs_on() {
  local conf req tool pattern lib=0 on=0
  [ -n "$GFR_APPID" ] || return 1
  conf="$(/usr/bin/grep -lx "\[$GFR_CODECS_ID\]" "$NP_PLUGINS"/*.conf 2>/dev/null | head -1)"; [ -n "$conf" ] || return 1
  while IFS= read -r req; do
    [ -n "$req" ] || continue
    [ -f "$HOME/$req" ] || return 1
    case "$req" in */"$1") lib=1 ;; esac
  done < <(gfr_codecs_field "$conf" requires)
  [ "$lib" = 1 ] || return 1
  tool="$(GFR_APP="$GFR_APPID" gfr_tool)"; [ -n "$tool" ] || return 1
  while IFS= read -r pattern; do
    [ -n "$pattern" ] || continue
    # shellcheck disable=SC2254
    case "$tool" in $pattern) on=1 ;; esac
  done < <(gfr_codecs_field "$conf" tools)
  [ "$on" = 1 ] || return 1
  # Reads only: a status writes no journal.
  /usr/bin/perl "$GFR_HERE/steam-launch-options.pl" status "$GFR_APPID" /dev/null "$GFR_CODECS_ID=1" >/dev/null 2>&1
}
gfr_codecs_drop() {
  local f keep=()
  gfr_codecs_on "$1" || return 0
  for f in ${GFR_FILES[@]+"${GFR_FILES[@]}"}; do [ "$f" = "$2" ] || keep+=("$f"); done
  GFR_FILES=(${keep[@]+"${keep[@]}"})
}

# A fix that was only ever a decoder for the game's videos is not needed at all where the row
# plays them: RESIDENT EVIL 2 and 3 and Devil May Cry 5 played their VC-1 videos on NotProton's
# Preview 41303 Rosetta tool with the row on and the Game fix row off (2026-12-07). There, by
# either way, the fix is taken out and its installer answers "notneeded"; a fix still in place
# reads "outdated", so the agent's next install takes it out. Restore is untouched. Where the
# row does not play them (as for gfr_codecs_drop) the installer goes on as before, and a game
# that moves there reads absent and the fix goes back in.
#
#   gfr_codecs_cover <library> <this script> <mode> <the installer's own arguments>...
#                  after gfr_setup and before gfr_main; returns when the installer is to go on
gfr_codecs_cover() {
  local lib="$1" script="$2" mode="$3" folder; shift 3
  [ "${GFR_INNER:-0}" = 1 ] && return 0
  gfr_codecs_on "$lib" || return 0
  local why="MacGameFix's Video codecs row plays this game's videos, so the fix is not needed"
  case "$mode" in
  --status|status)
    # Its install takes the fix out, switches and all: never one of the files only.
    NP_FILES_WITH_STEAM_OPEN=0 gfr_say_tool
    folder="$(gfr_folder_word "$script" "$@")"
    if gfr_present || { [ -n "$folder" ] && [ "$folder" != absent ]; }; then
      echo "Why: MacGameFix's Video codecs row plays this game's videos, so the fix is no longer needed" >&2; echo outdated
    else
      echo "Why: $why" >&2; echo notneeded
    fi
    exit 0 ;;
  --install|install)
    gfr_files_only_refuse "taking a fix out that is no longer needed"
    gfr_restore || exit 1
    folder="$(gfr_folder_word "$script" "$@")"
    if [ -n "$folder" ] && [ "$folder" != absent ]; then
      GFR_INNER=1 /bin/bash "$script" "$@" --restore || exit 1
    fi
    echo "notneeded -- $why; nothing of it is in place"
    exit 0 ;;
  esac
  return 0
}

gfr_can() {
  GFR_WHY=""
  if [ -z "$GFR_APPID" ]; then GFR_WHY="the game is not in a Steam library, so NotProton has no page for it"
  elif gfr_ahead; then :
  elif [ -z "$GFR_PFX" ] || { [ ! -f "$(dirname "$GFR_PFX")/notproton-build" ] && ! gfr_tool_notproton; }; then GFR_WHY="NotProton does not keep this game's prefix: choose a NotProton tool for the game in Steam, or run the game once with one"
  elif ! gfr_ahead && ! gfr_rosetta; then GFR_WHY="the game runs $(gfr_tool_said), where the Game fix row is not offered: choose one of NotProton's Rosetta tools or its CrossOver 26 tool for the game in Steam, or put the fix beside the game"
  elif ! np_knows_dll_rows; then GFR_WHY="the NotProton in Steam does not load a Windows DLL from a row: update NotProton"
  elif [ ! -f "$NP_SUPPORT/plugin-host.dylib" ]; then GFR_WHY="NotProton's plugin host is not there: update NotProton"
  else
    local part
    for part in ${GFR_PARTS[@]+"${GFR_PARTS[@]}"} "$NP_SHARED_LIBRARY"; do
      [ -f "$part" ] || { GFR_WHY="$(basename "$part") is not beside the installer: update MacGameFix"; break; }
    done
  fi
  [ -z "$GFR_WHY" ]
}

# fix.txt as this fix writes it.
gfr_manifest() {
  printf '# MacGameFix writes this file for app %s and removes it with the fix; edits do not last.\n' "$GFR_APPID"
  printf '%s|%s%s\n' "$GFR_EXES" "$(gfr_name)" "${GFR_REDIRECT:+|$GFR_REDIRECT}"
  local more dll rest exes redir
  for more in ${GFR_MORE[@]+"${GFR_MORE[@]}"}; do
    dll="${more%%|*}"; rest="${more#*|}"; exes="${rest%%|*}"; redir=""
    [ "$rest" = "$exes" ] || redir="${rest#*|}"
    printf '%s|mgf-%s%s\n' "$exes" "$(basename "$dll")" "${redir:+|$redir}"
  done
}

# The fix's name in the plugins folder: never the name of a DLL the game has. Several fixes are
# shipped under the name of the library they ride on beside the game (libxess.dll,
# amd_ags_x64.dll), and a module of that name loaded first would be what the game finds when it
# asks for its own library by name.
gfr_name() { printf 'mgf-%s' "$(basename "$GFR_DLL")"; }

# "<source>|<name there>" for the fix and each file that goes beside it.
gfr_payload() {
  local f
  printf '%s|%s\n' "$GFR_DLL" "$(gfr_name)"
  for f in ${GFR_MORE[@]+"${GFR_MORE[@]}"}; do f="${f%%|*}"; printf '%s|mgf-%s\n' "$f" "$(basename "$f")"; done
  for f in ${GFR_FILES[@]+"${GFR_FILES[@]}"}; do printf '%s|%s\n' "$f" "$(basename "$f")"; done
}

gfr_notes() {
  local n
  for n in ${GFR_NOTES[@]+"${GFR_NOTES[@]}"}; do printf '%s\n' "$n"; done
}

# Is anything of this way in place: the folder, the note of the row, or its switches.
gfr_present() {
  [ -n "$GFR_DIR" ] || return 1
  [ -e "$GFR_DIR" ] || [ -f "$NP_CONF" ] || [ -f "$NP_CONF_OTHER" ] || [ -f "$NP_SWITCHED" ]
}

# A file of the fix that is there and differs from the one beside the installer is an older
# build of ours (or a newer one, from another catalog): the fix reads "outdated", which the app
# offers as an update and the agent puts in by itself for a game marked Keep, once the rest of
# the fix is whole. Until 2026-12-08 it read "half", like a missing file, and a fix whose DLL
# a later catalog had changed stayed in place as it was, shown as half installed.
gfr_status() {
  local f rows stale=""
  if ! gfr_present; then echo absent; return; fi
  while IFS='|' read -r f rows; do
    [ -f "$GFR_DIR/$rows" ] || { echo "Why: $rows in NotProton's plugins folder is missing" >&2; echo half; return; }
    cmp -s "$f" "$GFR_DIR/$rows" || { echo "Why: $rows in NotProton's plugins folder is another build: install to update" >&2; stale=1; }
  done < <(gfr_payload)
  while IFS='|' read -r rows f; do
    [ "$(cat "$GFR_DIR/$rows" 2>/dev/null)" = "$f" ] || { echo "Why: $rows is missing from NotProton's plugins folder" >&2; echo half; return; }
  done < <(gfr_notes)
  [ "$(cat "$GFR_DIR/fix.txt" 2>/dev/null)" = "$(gfr_manifest)" ] || { echo "Why: fix.txt in NotProton's plugins folder is not what this fix writes" >&2; echo half; return; }
  if ! np_knows_dll_rows; then echo "Why: the NotProton in Steam does not load a Windows DLL from a row: update NotProton, or put the fix beside the game" >&2; echo half; return; fi
  if ! gfr_ahead && ! gfr_rosetta; then echo "Why: the game runs $(gfr_tool_said) now, where the Game fix row is not offered and the fix is not loaded: choose one of NotProton's Rosetta tools or its CrossOver 26 tool for the game in Steam, or install the fix beside the game" >&2; echo half; return; fi
  rows="$(np_plugins_status | tail -1)"
  [ "$rows" = installed ] || { echo half; return; }
  if [ -n "$stale" ]; then echo outdated; else echo installed; fi
}

gfr_install() {
  local f
  gfr_can || { echo "error: the fix cannot be loaded by NotProton here: $GFR_WHY." >&2; echo "       Nothing was changed." >&2; return 1; }
  [ -f "$GFR_DLL" ] || { echo "error: $(basename "$GFR_DLL") is not beside the installer" >&2; return 1; }
  gfr_files_only_gate
  # The record of what was switched on is kept beside the prefix: for a game never started,
  # the folder Steam will make for it.
  /bin/mkdir -p "$(dirname "$GFR_PFX")" || return 1
  np_plugins_preflight || return 1
  /bin/mkdir -p "$GFR_DIR" || return 1
  # Renamed into place, so a game still running keeps the DLL it loaded.
  local name old
  while IFS='|' read -r f name; do
    cmp -s "$f" "$GFR_DIR/$name" && continue
    cp -p "$f" "$GFR_DIR/$name.mgf-new" && mv -f "$GFR_DIR/$name.mgf-new" "$GFR_DIR/$name" || return 1
  done < <(gfr_payload)
  while IFS='|' read -r name f; do
    printf '%s\n' "$f" > "$GFR_DIR/$name.mgf-new" && mv -f "$GFR_DIR/$name.mgf-new" "$GFR_DIR/$name" || return 1
  done < <(gfr_notes)
  # A DLL an earlier install left there under another name goes: fix.txt no longer names it.
  # (Matched in the shell: a pipe into grep -q ends at the first match, and under pipefail the
  # writer's broken pipe then read as "not named", which deleted the fix when a reader followed it.)
  local named; named="$(gfr_payload)"
  for old in "$GFR_DIR"/*.dll; do
    [ -f "$old" ] || continue
    case "$named" in *"|$(basename "$old")"*) ;; *) /bin/rm -f "$old" ;; esac
  done
  # What the DLL reads beside itself, before fix.txt names it (gfr_files).
  if declare -F gfr_files >/dev/null; then gfr_files || return 1; fi
  gfr_manifest > "$GFR_DIR/fix.txt.mgf-new" && mv -f "$GFR_DIR/fix.txt.mgf-new" "$GFR_DIR/fix.txt" || return 1
  echo "  NotProton: the fix is in its plugins folder (mgf-game-fixes/$GFR_APPID), loaded into $(printf '%s' "$GFR_EXES" | /usr/bin/sed 's/,/ and /g')"
  np_plugins_install
}

gfr_restore() {
  gfr_present || return 0
  gfr_files_only_refuse "taking the fix out of NotProton's plugins"
  np_plugins_restore || return 1
  [ -z "$GFR_DIR" ] || /bin/rm -rf "$GFR_DIR"
  # The loader's log goes with the last game's fix.
  if [ -d "$NP_PLUGINS/mgf-game-fixes" ] && [ -z "$(/bin/ls "$NP_PLUGINS/mgf-game-fixes" | /usr/bin/grep -v '^mgf-game-fixes\.log$')" ]; then
    /bin/rm -rf "$NP_PLUGINS/mgf-game-fixes"
  fi
  return 0
}

# The installer's own --status word, from a run of itself that skips this file's part.
gfr_folder_word() {
  GFR_INNER=1 /bin/bash "$@" --status 2>/dev/null | /usr/bin/grep -E '^(installed|outdated|absent|half|broken|norecipe|blocked)$' | head -1
}

# AHEAD OF THE GAME. MGVF_FIX_AHEAD=1 (notproton-game-fixes-ahead.sh): the fix is laid down in
# NotProton's plugins folder for a game Steam does not have yet, so that a game installed or
# bought later finds it there. Only what goes into that folder: the fix's own folder, fix.txt,
# the game's note of the row it uses and the shared rows' file with the game in it (for a fix
# that is a row of the game's own, gfs_setup below: its DLLs and the game's record). Nothing
# goes into a prefix or Steam's launch options, which the game does not have yet: the row is
# switched on once the game is in a Steam library, by the app (RowsByGame), and the tool the
# game will run under is not asked. Status, install and restore of this part alone; the
# installer's own way is not asked either, since there is no game folder.
gfr_ahead() { [ "${MGVF_FIX_AHEAD:-0}" = 1 ]; }

# A fix that needs something beside the row (gfr_also_install) is refused ahead, as NINJA GAIDEN
# 4's renaming of the game's own files was until 2026-12-08, unless its installer also defines
# gfr_also_ahead: what of that part goes into NotProton's plugins folder alone, called as
# "gfr_also_ahead install", "restore" or "status" (which prints the word) after the row's own.
# Phantom Blade Zero's pipeline cache lays its library and descriptor that way; its switch, a
# launch option, waits for the game (2026-12-08).
gfr_main_ahead() {
  local word
  case "$1" in
  --status|status)
    word="$(gfr_status)"
    if [ "$word" = installed ] && declare -F gfr_also_ahead >/dev/null; then word="$(gfr_also_ahead status)"; fi
    echo "$word" ;;
  --restore|restore|--remove|remove)
    gfr_restore || return 1
    if declare -F gfr_also_ahead >/dev/null; then gfr_also_ahead restore || return 1; fi
    echo "restored" ;;
  --install|install)
    if declare -F gfr_also_install >/dev/null && ! declare -F gfr_also_ahead >/dev/null; then
      echo "error: this fix needs the game's own files as well, so it cannot be laid down before the game" >&2; return 1
    fi
    gfr_install || return 1
    if declare -F gfr_also_ahead >/dev/null; then gfr_also_ahead install || return 1; fi
    echo "installed" ;;
  *) echo "error: unknown mode $1" >&2; return 1 ;;
  esac
}

gfr_main() {
  local script="$1" mode="$2" way="$3" folder row; shift 3
  [ "${GFR_INNER:-0}" = 1 ] && return 0
  if gfr_ahead; then gfr_main_ahead "$mode"; exit $?; fi
  case "$way" in --plugin) way=plugin ;; --folder) way=folder ;; "") way="${MGVF_FIX_WAY:-}" ;; *) echo "error: unknown option $way" >&2; exit 1 ;; esac
  case "$way" in plugin|folder|"") ;; *) echo "error: MGVF_FIX_WAY is plugin or folder" >&2; exit 1 ;; esac
  case "$mode" in
  --status|status)
    # Whether the fix can go in by NotProton's row here, for the app's choice of way.
    if gfr_can; then echo "plugin: yes"; else echo "plugin: no: $GFR_WHY"; fi
    gfr_say_tool
    folder="$(gfr_folder_word "$script" "$@")"; row="$(gfr_status)"
    # A row that copies DLLs into the prefix leaves them there, without the installer's own
    # override: to the installer that reads as its way half in place. It is not: only its way
    # whole (installed or an older build) beside the row is both ways.
    if [ "${GFR_KIND:-load}" = stage ] && [ "$row" != absent ] && [ "$folder" != installed ] && [ "$folder" != outdated ]; then folder=absent; fi
    if [ "$row" != absent ] && [ -n "$folder" ] && [ "$folder" != absent ]; then
      echo "Why: the fix is in place both ways, beside the game and in NotProton's plugins folder" >&2
      echo half
    elif [ "$row" != absent ]; then
      # What the installer itself needs beside the row (a file of the game's renamed): its word.
      if [ "$row" = installed ] && declare -F gfr_also_status >/dev/null; then row="$(gfr_also_status)"; fi
      echo "way: plugin"; echo "$row"
    else
      [ -z "$folder" ] || [ "$folder" = absent ] || echo "way: folder"
      GFR_INNER=1 /bin/bash "$script" "$@" --status
      exit $?
    fi
    exit 0 ;;
  --restore|restore|--remove|remove)
    # The installer's own way is taken out only where it is in place: asked to restore a prefix
    # it never installed into, one of them removes the prefix's own files of its DLLs' names.
    # (Asked once the row is out: what NotProton copied into a prefix looks, to the installer,
    # like its own files without their override.)
    if gfr_present; then
      gfr_restore || exit 1
      if declare -F gfr_also_restore >/dev/null; then gfr_also_restore || exit 1; fi
      folder="$(gfr_folder_word "$script" "$@")"
      if [ "$folder" = absent ]; then echo "restored -- the fix is out of NotProton's plugins folder"; exit 0; fi
    fi
    GFR_INNER=1 /bin/bash "$script" "$@" --restore
    exit $? ;;
  esac
  # An install. With no way named it keeps the way in place: the agent installs again after a
  # new catalog, and must not move a fix from NotProton's plugins folder into the game's.
  if [ -z "$way" ]; then if gfr_present; then way=plugin; else way=folder; fi; fi
  if [ "$way" = folder ]; then
    gfr_files_only_refuse "an install beside the game"
    # Beside the game: the row's way goes first, or the fix would load twice.
    gfr_restore || exit 1
    return 0
  fi
  gfr_can || { echo "error: the fix cannot be loaded by NotProton here: $GFR_WHY." >&2
               echo "       Nothing was changed. With --folder it goes beside the game." >&2; exit 1; }
  # Files only, with Steam open (the agent, MGVF_FILES_ONLY): refused here if a switch is missing.
  gfr_files_only_gate
  # One way at a time: what is beside the game goes first. GFR_MOVING=1 tells the installer the
  # removal is part of this install, which puts the fix back in by the row (Phantom Blade Zero's
  # keeps its earlier pipeline cache then, cache_restore).
  folder="$(gfr_folder_word "$script" "$@")"
  if [ -n "$folder" ] && [ "$folder" != absent ]; then
    GFR_INNER=1 GFR_MOVING=1 /bin/bash "$script" "$@" --restore || { echo "error: the fix beside the game could not be taken out; nothing else was changed" >&2; exit 1; }
  fi
  gfr_install || exit 1
  if declare -F gfr_also_install >/dev/null; then gfr_also_install || exit 1; fi
  echo
  echo "installed"
  echo "  NotProton puts the fix into the game at each start; switch it in the game's Compatibility page"
  exit 0
}

# ---- A FIX THAT IS DLLs OF THE PREFIX'S system32 --------------------------------------------
#
# Some fixes are a Direct3D or another Wine DLL replaced for one game: nothing a loaded DLL can
# do, since the library is in the process before any row's DLL. NotProton has a row for that
# too: "stage = <folder>" copies the folder's files into the prefix's system32 at every start,
# and "overrides = ..." sets WINEDLLOVERRIDES for it. So such a fix can be a row of the game's
# own, with its DLLs in NotProton's plugins folder, instead of files the installer puts into
# the prefix once and a registry override: switched in the game's Compatibility page, and put
# back by NotProton if the prefix is made again.
#
#   gfs_setup <prefix> <row id> <label> <description> <overrides> <source>|<name in system32>...
#   then gfr_can, gfr_status, gfr_install, gfr_restore and gfr_main as above: the same names,
#   so an installer's block reads the same for either kind.
#
# The row is the game's own record (plugins/mgf-<appid>.conf), written from a template this
# keeps in plugins/mgf-game-fixes/<appid>/row.template, with the DLLs in system32/ beside it and,
# in stock/, the prefix's own files of those names as they were before NotProton first wrote
# over them, which a restore puts back.

GFS_PFX=""; GFS_ROW=""; GFS_LABEL=""; GFS_WHAT=""; GFS_OVERRIDES=""; GFS_FILES=()

gfs_setup() {
  GFS_PFX="${1%/}"; GFS_ROW="$2"; GFS_LABEL="$3"; GFS_WHAT="$4"; GFS_OVERRIDES="$5"; shift 5
  GFS_FILES=("$@")
  GFR_PFX="$GFS_PFX"
  GFR_APPID="${MGVF_GAME_APPID:-}"
  # A prefix NotProton keeps is .../steamapps/compatdata/<app id>/pfx.
  if [ -z "$GFR_APPID" ] && [ "$(basename "$GFS_PFX")" = pfx ] && [ "$(basename "$(dirname "$(dirname "$GFS_PFX")")")" = compatdata ]; then
    GFR_APPID="$(basename "$(dirname "$GFS_PFX")")"
  fi
  case "$GFR_APPID" in ""|*[!0-9]*) GFR_APPID="" ;; esac
  GFR_DIR=""
  if [ -n "$GFR_APPID" ]; then
    GFR_DIR="$NP_PLUGINS/mgf-game-fixes/$GFR_APPID"
    NP_SHARED_TEMPLATE=""; NP_SHARED_LIBRARY=""; NP_SHARED_USES=""; NP_SHARED_GROUP=""
    if gfr_knows_groups; then NP_SHARED_GROUP="MacGameFix"; fi
    np_plugins_setup "$GFR_APPID" "$GFS_PFX" "$GFR_DIR/row.template"
  fi
  GFR_KIND=stage
  gfr_files_only_gate() { gfs_files_only_gate; }
  gfr_switches_said() { gfs_with_template np_switches_said; }
  gfr_can() { gfs_can; }
  gfr_present() { gfs_present; }
  gfr_status() { gfs_status; }
  gfr_install() { gfs_install; }
  gfr_restore() { gfs_restore; }
}

gfs_template() {
  printf '# MacGameFix writes this file for app %s and removes it with the fix; edits do not last.\n' "$GFR_APPID"
  printf '[%s]\nlabel = %s\nsubgroup = Game fixes\ndescription = %s\non = 1\n' "$GFS_ROW" "$GFS_LABEL" "$GFS_WHAT"
  printf 'stage = %s/mgf-game-fixes/%s/system32\noverrides = %s\n' "$NP_REQUIRES_BASE" "$GFR_APPID" "$GFS_OVERRIDES"
}

gfs_can() {
  GFR_WHY=""
  if [ -z "$GFR_APPID" ]; then GFR_WHY="the prefix is not one a Steam Play tool keeps, so NotProton has no page for the game"
  # Ahead of the game (MGVF_FIX_AHEAD) there is no prefix yet: the row's DLLs go only into
  # NotProton's plugins folder, and NotProton copies them into the prefix it makes (2026-12-08).
  elif ! gfr_ahead && [ ! -f "$(dirname "$GFS_PFX")/notproton-build" ]; then GFR_WHY="NotProton does not keep this game's prefix: run the game once with a NotProton tool"
  elif [ ! -d "$NP_SUPPORT" ]; then GFR_WHY="NotProton's support folder is not there: open NotProton once"
  elif ! np_knows_field stage || ! np_knows_field overrides; then GFR_WHY="the NotProton in Steam does not copy a row's DLLs into a prefix: update NotProton"
  else
    local part
    for part in ${GFR_PARTS[@]+"${GFR_PARTS[@]}"}; do
      [ -f "$part" ] || { GFR_WHY="$(basename "$part") is not beside the installer: update MacGameFix"; break; }
    done
  fi
  [ -z "$GFR_WHY" ]
}

gfs_present() {
  [ -n "$GFR_DIR" ] || return 1
  [ -e "$GFR_DIR" ] || [ -f "$NP_CONF" ] || [ -f "$NP_CONF_OTHER" ] || [ -f "$NP_SWITCHED" ]
}

gfs_status() {
  local pair rows stale=""
  if ! gfs_present; then echo absent; return; fi
  for pair in ${GFS_FILES[@]+"${GFS_FILES[@]}"}; do
    [ -f "$GFR_DIR/system32/${pair##*|}" ] || { echo "Why: ${pair##*|} in NotProton's plugins folder is missing" >&2; echo half; return; }
    cmp -s "${pair%%|*}" "$GFR_DIR/system32/${pair##*|}" || { echo "Why: ${pair##*|} in NotProton's plugins folder is another build: install to update" >&2; stale=1; }
  done
  [ "$(cat "$GFR_DIR/row.template" 2>/dev/null)" = "$(gfs_template)" ] || { echo "Why: the row's template in NotProton's plugins folder is not what this fix writes" >&2; echo half; return; }
  rows="$(np_plugins_status | tail -1)"
  [ "$rows" = installed ] || { echo half; return; }
  if [ -n "$stale" ]; then echo outdated; else echo installed; fi
}

# The files-only gate of a row of the game's own. Its switch is in the template, which the first
# install writes into the plugins folder; so the gate reads the template from a file of its own,
# outside that folder, and the install writes nothing before it (until the review of 2026-12-14
# the template went in first, and a refusal that said "Nothing was changed" had changed it).
gfs_files_only_gate() {
  # The agent's Steam-closed install (MGVF_HOST_MUST_BE_CLOSED) goes through the same gate.
  { [ "${MGVF_FILES_ONLY:-0}" = 1 ] || [ "${MGVF_HOST_MUST_BE_CLOSED:-0}" = 1 ]; } && ! gfr_ahead || return 0
  local rc=0
  gfs_with_template np_files_only_gate || rc=$?
  [ "$rc" = 0 ] || exit "$rc"
}

# <command> run, in a subshell, with the template this install writes standing for the one in
# the plugins folder: for the gate, and for --status's switches line before a first install.
gfs_with_template() {
  local t rc=0
  t="$(/usr/bin/mktemp "${TMPDIR:-/tmp}/mgf-row-template.XXXXXX")" || return 1
  gfs_template > "$t" || { /bin/rm -f "$t"; return 1; }
  ( np_plugins_setup "$GFR_APPID" "$GFS_PFX" "$t"; "$@" ) || rc=$?
  /bin/rm -f "$t"
  return "$rc"
}

gfs_install() {
  local pair src name sys="$GFS_PFX/drive_c/windows/system32"
  gfs_can || { echo "error: the fix cannot go in by a NotProton row here: $GFR_WHY." >&2; echo "       Nothing was changed." >&2; return 1; }
  # Files only with a switch missing: refused with 75 before anything is written.
  gfs_files_only_gate
  local made=0
  [ -d "$GFR_DIR" ] || made=1
  /bin/mkdir -p "$GFR_DIR/system32" "$GFR_DIR/stock" || return 1
  gfs_template > "$GFR_DIR/row.template.mgf-new" && mv -f "$GFR_DIR/row.template.mgf-new" "$GFR_DIR/row.template" || return 1
  # Again, now that the template is there: it is what says the game has a record of its own.
  np_plugins_setup "$GFR_APPID" "$GFS_PFX" "$GFR_DIR/row.template"
  # Refused here, a folder this install made goes again, so the fix does not read as half in place
  # (until 2026-12-08 it stayed, with only the template in it).
  if ! np_plugins_preflight; then
    if [ "$made" = 1 ]; then
      /bin/rm -rf "$GFR_DIR"
      /bin/rmdir "$NP_PLUGINS/mgf-game-fixes" 2>/dev/null || true
    fi
    return 1
  fi
  for pair in ${GFS_FILES[@]+"${GFS_FILES[@]}"}; do
    src="${pair%%|*}"; name="${pair##*|}"
    [ -f "$src" ] || { echo "error: $(basename "$src") is not beside the installer" >&2; return 1; }
    # The prefix's own file of that name, once, before NotProton writes over it at a start.
    if [ -f "$sys/$name" ] && [ ! -e "$GFR_DIR/stock/$name" ] && ! cmp -s "$src" "$sys/$name"; then cp -p "$sys/$name" "$GFR_DIR/stock/$name" || return 1; fi
    cmp -s "$src" "$GFR_DIR/system32/$name" && continue
    cp -p "$src" "$GFR_DIR/system32/$name.mgf-new" && mv -f "$GFR_DIR/system32/$name.mgf-new" "$GFR_DIR/system32/$name" || return 1
  done
  echo "  NotProton: the fix's DLLs are in its plugins folder (mgf-game-fixes/$GFR_APPID/system32); it copies them into the prefix at each start"
  np_plugins_install
}

gfs_restore() {
  local pair name sys="$GFS_PFX/drive_c/windows/system32"
  gfs_present || return 0
  gfr_files_only_refuse "taking the fix out of NotProton's plugins"
  np_plugins_restore || return 1
  # What NotProton copied into the prefix goes with the row: the prefix's own file back where
  # one was kept, else ours out, and Wine loads its builtin again.
  for pair in ${GFS_FILES[@]+"${GFS_FILES[@]}"}; do
    name="${pair##*|}"
    [ -f "$GFR_DIR/system32/$name" ] && cmp -s "$GFR_DIR/system32/$name" "$sys/$name" || continue
    if [ -f "$GFR_DIR/stock/$name" ]; then cp -p "$GFR_DIR/stock/$name" "$sys/$name.mgf-new" && mv -f "$sys/$name.mgf-new" "$sys/$name"
    else /bin/rm -f "$sys/$name"; fi
  done
  /bin/rm -rf "$GFR_DIR"
  if [ -d "$NP_PLUGINS/mgf-game-fixes" ] && [ -z "$(/bin/ls "$NP_PLUGINS/mgf-game-fixes" | /usr/bin/grep -v '^mgf-game-fixes\.log$')" ]; then
    /bin/rm -rf "$NP_PLUGINS/mgf-game-fixes"
  fi
  return 0
}
