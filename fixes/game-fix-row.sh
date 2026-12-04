# A game's DLL fix loaded by NotProton's "Game fix" row, with nothing put in the game's folder.
# Sourced by that game's installer, which keeps its own way (a proxy beside the game) as well.
#
#   GFR_PARTS=(<the files below, as "$HERE/<name>">)   the installer names what this way uses,
#                  so the app's build, which carries the files its installers name, carries them
#   . "$HERE/game-fix-row.sh"
#   gfr_setup <game folder> <exe>[,<exe>...] <fix DLL> [<file that goes beside it>...]
#   gfr_can        true when the fix can go in this way here; GFR_WHY says why not
#   gfr_status     installed, half or absent, with "Why:" lines on stderr
#   gfr_install    the DLL, its files and fix.txt, the row, and its switch the first time
#   gfr_restore    all of that out again
#   GFR_DIR        where the fix goes: the installer of a fix that makes files for the DLL
#                  (shaders, a settings file) writes them there
#
# WHAT GOES WHERE. NotProton's plugins folder gets mgf-game-fixes.dll, the one DLL the row
# loads, and mgf-game-fixes/<Steam app id>/ with the game's fix, the files it reads beside
# itself and fix.txt, which tells the loader which executable gets which DLL
# (mgf-game-fixes.c). The row is one of the shared rows (np-plugin-shared.conf,
# NOTPROTON_MGF_GAME_FIX), written and switched on by notproton-plugins.sh like the others.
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
[ -n "${GFR_PARTS+x}" ] || GFR_PARTS=()
GFR_ROW=NOTPROTON_MGF_GAME_FIX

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

gfr_can() {
  GFR_WHY=""
  if [ -z "$GFR_APPID" ]; then GFR_WHY="the game is not in a Steam library, so NotProton has no page for it"
  elif [ -z "$GFR_PFX" ] || [ ! -f "$(dirname "$GFR_PFX")/notproton-build" ]; then GFR_WHY="NotProton does not keep this game's prefix: run the game once with a NotProton tool"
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
  printf '%s|%s\n' "$GFR_EXES" "$(basename "$GFR_DLL")"
}

# Is anything of this way in place: the folder, the note of the row, or its switches.
gfr_present() {
  [ -n "$GFR_DIR" ] || return 1
  [ -e "$GFR_DIR" ] || [ -f "$NP_CONF" ] || [ -f "$NP_CONF_OTHER" ] || [ -f "$NP_SWITCHED" ]
}

gfr_status() {
  local f rows
  if ! gfr_present; then echo absent; return; fi
  for f in "$GFR_DLL" ${GFR_FILES[@]+"${GFR_FILES[@]}"}; do
    cmp -s "$f" "$GFR_DIR/$(basename "$f")" || { echo "Why: $(basename "$f") in NotProton's plugins folder is missing or another build" >&2; echo half; return; }
  done
  [ "$(cat "$GFR_DIR/fix.txt" 2>/dev/null)" = "$(gfr_manifest)" ] || { echo "Why: fix.txt in NotProton's plugins folder is not what this fix writes" >&2; echo half; return; }
  if ! np_knows_dll_rows; then echo "Why: the NotProton in Steam does not load a Windows DLL from a row: update NotProton, or put the fix beside the game" >&2; echo half; return; fi
  rows="$(np_plugins_status | tail -1)"
  [ "$rows" = installed ] || { echo half; return; }
  echo installed
}

gfr_install() {
  local f
  gfr_can || { echo "error: the fix cannot be loaded by NotProton here: $GFR_WHY." >&2; echo "       Nothing was changed." >&2; return 1; }
  [ -f "$GFR_DLL" ] || { echo "error: $(basename "$GFR_DLL") is not beside the installer" >&2; return 1; }
  np_plugins_preflight || return 1
  /bin/mkdir -p "$GFR_DIR" || return 1
  # Renamed into place, so a game still running keeps the DLL it loaded.
  for f in "$GFR_DLL" ${GFR_FILES[@]+"${GFR_FILES[@]}"}; do
    cmp -s "$f" "$GFR_DIR/$(basename "$f")" && continue
    cp -p "$f" "$GFR_DIR/$(basename "$f").mgf-new" && mv -f "$GFR_DIR/$(basename "$f").mgf-new" "$GFR_DIR/$(basename "$f")" || return 1
  done
  gfr_manifest > "$GFR_DIR/fix.txt.mgf-new" && mv -f "$GFR_DIR/fix.txt.mgf-new" "$GFR_DIR/fix.txt" || return 1
  echo "  NotProton: the fix is in its plugins folder (mgf-game-fixes/$GFR_APPID), loaded into $(printf '%s' "$GFR_EXES" | /usr/bin/sed 's/,/ and /g')"
  np_plugins_install
}

gfr_restore() {
  gfr_present || return 0
  np_plugins_restore || return 1
  [ -z "$GFR_DIR" ] || /bin/rm -rf "$GFR_DIR"
  # The loader's log goes with the last game's fix.
  if [ -d "$NP_PLUGINS/mgf-game-fixes" ] && [ -z "$(/bin/ls "$NP_PLUGINS/mgf-game-fixes" | /usr/bin/grep -v '^mgf-game-fixes\.log$')" ]; then
    /bin/rm -rf "$NP_PLUGINS/mgf-game-fixes"
  fi
  return 0
}
