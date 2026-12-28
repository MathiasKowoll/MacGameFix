#!/usr/bin/env bash
#
# Install or remove the source-built Forza Horizon 6 D3DMetal compatibility
# proxy in a NotProton Steam Play prefix. In a CrossOver bottle, or with another
# runner, only the Xbox sign-in fix (fh6-signin.sh) is installed or removed.
#
#   MGVF_BOTTLE=/path/to/pfx install-fh6-fix.sh <game folder>
#   MGVF_BOTTLE=/path/to/pfx install-fh6-fix.sh <game folder> --status
#   MGVF_BOTTLE=/path/to/pfx install-fh6-fix.sh <game folder> --restore
#   ... --install --plugin | --folder    the way: NotProton's plugins, or the prefix (below)
#
# MGVF-SCOPE: prefix
# MGVF-WAYS: folder plugin
# MGVF-WAY-FIRST: folder
# MGVF-INSTRUCTIONS: fh6-instructions.md
# MGVF-GAME: Forza Horizon 6 | forzahorizon6.exe |
# MGVF-WHY: Played at a steady 60 frames a second on a MacBook Pro M4 Max, open world, races and online, with the launch options in its instructions. Sign-in and driving were first validated on Rosetta with the paired ntdll, timers and exception acceleration. It was also played on a MacBook Pro M5 Pro (prsloan, 2026-12-06); other Macs are untested. The game starts on D3DMetal 4, but its shaders hit unsupported SV_ShadingRate and dual-source blend paths, several pipelines use D3D12 layouts D3DMetal translates incorrectly, and on macOS 27 Metal misreads 1-block-wide sparse BC textures so painted building walls turn glossy pitch-black up close; a source-built game-specific proxy fixes those paths without FH5's descriptor-stride translation. Xbox sign-in persists across starts: a fixed advapi32 in the prefix, for forzahorizon6.exe alone. In a CrossOver bottle MacGameFix installs nothing; this installer run by hand there puts in the sign-in part alone, which is untested in a bottle. It also needs NOTPROTON_ROSETTA_TRAP_BOOST=1 in FH6's Steam launch options (on the 41073 and 41428 runners MacGameFix writes three more): the improvement writes it itself when Steam is closed and keeps your own options, so quit Steam before installing and leave it in place. On 41303 and 41428 the exception chain comes from this game's D3D12 proxy, hooked into NotProton's own ntdll.dll, and the fix puts no ntdll.dll in; on 41303 it played as well as the replaced file. On 41303 and 41428 on Rosetta the timer-thread, online-socket and suspend fixes come from NotProton's shared Engine fixes row, which it switches on for FH6 (NOTPROTON_MGF_ENGINE=1), on NotProton's own ntdll; played that way online on 41303 on 2026-11-25. There, with NotProton's plugin host, the fix goes in by NotProton's plugins; played that way on 41303 from 2026-12-05. FH6 was also played that way on 41428 on 2026-12-12.
# MGVF-CREDIT: Gauthier Piarrette (Highball tsshim and FH6 measurements) | https://github.com/gauthierpiarrette/highball
# MGVF-CREDIT: ineshd (root cause of macOS 27 narrow sparse BC texture bug, highball-engine#35) | https://gethighball.com
# MGVF-CREDIT: prsloan (the FHE21 lock-out after turning ray tracing on, #282; the black buildings fix, #286) | https://github.com/prsloan
# MGVF-CREDIT: NotProtonNot (the hooks that load the fix as a NotProton plugin) | https://github.com/NotProtonNot/NotProton
# MGVF-CREDIT: xvferxedd, FH6 D3DMetal extensions preserved with fh5-d3dmetal-fix (repository no longer online) | https://github.com/Andytizer/fh5-crossover-steam-fix/tree/main/upstream/source
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-only

set -euo pipefail
: "${HOME:?this needs HOME; a caller passing an explicit environment must include it}"

HERE="$(cd "$(dirname "$0")" && pwd)"
GAME="${1:-}"
MODE="${2:---install}"
WAY="${3:-}"
if [ "${MGVF_STATUS_ONLY:-0}" = 1 ]; then MODE=--status; fi

usage() { sed -n '3,11p' "$0" >&2; exit 1; }
[ -n "$GAME" ] || usage
[ -f "$GAME/forzahorizon6.exe" ] || {
  echo "error: no forzahorizon6.exe in $GAME" >&2
  echo "       Pick the folder where Steam installed Forza Horizon 6." >&2
  exit 1
}

. "$HERE/bottles.sh"
. "$HERE/np-prefix-build.sh"
. "$HERE/np-runner-copies.sh"

PFX="${MGVF_BOTTLE:-}"
PFX="${PFX%/}"
[ -n "$PFX" ] && [ -f "$PFX/user.reg" ] && [ -d "$PFX/drive_c/windows/system32" ] || {
  echo "error: this fix needs the Steam Play prefix in MGVF_BOTTLE." >&2
  echo "       It must contain user.reg and drive_c/windows/system32. Nothing was changed." >&2
  exit 1
}

find_runner() {
  if [ -n "${MGVF_CX:-}" ]; then
    [ -x "${MGVF_CX%/}/bin/wine" ] || return 1
    printf '%s\n' "${MGVF_CX%/}"
    return 0
  fi
  local build="" candidate
  # The runner Steam's tool for the game names, else the one notproton-build says (np-prefix-build.sh).
  # Both lines are read: piped into head -1, its second line can meet a closed pipe, and under
  # pipefail the runner then counted as not found, by timing.
  { IFS= read -r build || true; IFS= read -r _ || true; } < <(np_prefix_build "$PFX" || true)
  if [ -n "$build" ]; then
    candidate="$HOME/Library/Application Support/notproton/runners/crossover-$build/CrossOver"
    [ -x "$candidate/bin/wine" ] || return 1
    printf '%s\n' "$candidate"
    return 0
  fi
  if command -v crossover_for_bottle >/dev/null 2>&1; then
    candidate="$(crossover_for_bottle "$PFX" 2>/dev/null)" || return 1
    [ -n "$candidate" ] && [ -x "$candidate/bin/wine" ] || return 1
    printf '%s\n' "$candidate"
    return 0
  fi
  return 1
}

RUNNER="$(find_runner)" || {
  echo "error: could not identify the CrossOver/NotProton runner for this prefix." >&2
  echo "       Set MGVF_CX to its CrossOver folder. Nothing was changed." >&2
  exit 1
}

SYS="$PFX/drive_c/windows/system32"
KEY="Software\\Wine\\AppDefaults\\forzahorizon6.exe\\DllOverrides"

stopped() {
  local rc=0
  bottle_server_alive "$PFX" || rc=$?
  case "$rc" in
    1) return 0 ;;
    0) echo "error: something is running in this prefix: $PFX" >&2
       echo "       Quit Forza and Steam, then try again. Nothing was changed." >&2 ;;
    *) echo "error: cannot tell whether this prefix is stopped. Nothing was changed." >&2 ;;
  esac
  return 1
}

. "$HERE/fh6-signin.sh"
# Bundled dependencies used by fh6-signin.sh:
# $HERE/advapi32-fh6-26.3.0.39832.dll $HERE/advapi32-fh6-27.0.0.41073.dll $HERE/advapi32-fh6-27.0.0.41303.dll $HERE/advapi32-fh6-27.0.0.41428.dll $HERE/advapi32-fh6-27.0.0.41531.dll

# The whole improvement needs NotProton's runner for CrossOver Preview 41073, 41303, 41428 or 41531. In any
# other bottle or prefix (CrossOver's own, or another runner) only the Xbox sign-in fix goes in.
case "$RUNNER" in
  */runners/crossover-27.0.0.41073/CrossOver|*/runners/crossover-27.0.0.41073-fex/CrossOver) ;;
  */runners/crossover-27.0.0.41303/CrossOver|*/runners/crossover-27.0.0.41303-fex/CrossOver) ;;
  */runners/crossover-27.0.0.41428/CrossOver|*/runners/crossover-27.0.0.41428-fex/CrossOver) ;;
  */runners/crossover-27.0.0.41531/CrossOver|*/runners/crossover-27.0.0.41531-fex/CrossOver) ;;
  *)
    case "$MODE" in
      --status)
        read -r sp st < <(signin_parts)
        echo "looking at $PFX and $RUNNER"
        if [ "$st" = 0 ]; then
          echo "Why: MacGameFix has no Xbox sign-in fix yet for this version of CrossOver; a catalog update brings it."
          echo norecipe
        elif [ "$sp" = "$st" ]; then echo installed
        elif [ "$sp" -gt 0 ]; then
          echo "Why: $sp of $st Xbox sign-in components are in place (advapi32 and its override)" >&2
          echo half
        else echo absent; fi
        exit 0 ;;
      --restore) stopped || exit 1; signin_restore; echo "restored Wine's own advapi32 for forzahorizon6.exe"; echo restored; exit 0 ;;
      --install|install)
        stopped || exit 1
        signin_install || exit 1
        echo "note: in this bottle only the Xbox sign-in fix is installed; FH6's D3D12 and ntdll parts need NotProton's runner for CrossOver Preview."
        echo "note: the sign-in fix is tested on NotProton only; in a CrossOver bottle it is untested."
        echo installed; exit 0 ;;
      --diagnostics-on|--diagnostics-off) echo "error: FH6's diagnostics need NotProton's runner for CrossOver Preview." >&2; exit 1 ;;
      *) usage ;;
    esac ;;
esac

find_d3dmetal() {
  local root="$1" name
  for name in apple_gptk apple_gptk3; do
    if [ -f "$root/lib/$name/wine/x86_64-windows/d3d12.dll" ] \
       && [ -f "$root/lib/$name/wine/x86_64-unix/d3d12.so" ]; then
      printf '%s\n' "$name"
      return 0
    fi
  done
  return 1
}

BACKEND="$(find_d3dmetal "$RUNNER")" || {
  echo "error: this runner has no complete D3DMetal x86_64 module." >&2
  echo "       Select D3DMetal and install GPTK/D3DMetal first." >&2
  exit 1
}

W="$RUNNER/lib/wine/x86_64-windows"
U="$RUNNER/lib/wine/x86_64-unix"
REAL="$RUNNER/lib/$BACKEND/wine/x86_64-windows/d3d12.dll"
R_ALIAS="$W/apd12.dll"
U_ALIAS="$U/apd12.so"
U_TARGET="../../$BACKEND/wine/x86_64-unix/d3d12.so"
OWNERS="$W/.mgf-fh6-d3d12-owners"
P_ALIAS="$SYS/apd12.dll"
P_KEPT="$SYS/apd12.dll.mgf-original"
PROXY="$HERE/d3d12-fh6.dll"
LIVE="$GAME/d3d12.dll"
KEPT="$GAME/d3d12.dll.mgf-original"
VALUE="*d3d12"
NOTICES="$HERE/fh5-THIRD-PARTY-LICENCES.md"

[ -f "$PROXY" ] || { echo "error: d3d12-fh6.dll is not beside this installer" >&2; exit 1; }
[ -f "$NOTICES" ] || { echo "error: the Forza third-party notices are missing" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
EXPECTED="$WORK/apd12.dll"
cp -p "$REAL" "$EXPECTED"
perl "$HERE/pe.pl" rename-export "$EXPECTED" apd12.dll >/dev/null

perl "$HERE/pe.pl" exports "$REAL" --ordinals > "$WORK/real.exports"
perl "$HERE/pe.pl" exports "$PROXY" --ordinals > "$WORK/proxy.exports"
cmp -s "$WORK/real.exports" "$WORK/proxy.exports" || {
  echo "error: d3d12-fh6.dll does not match this D3DMetal export table." >&2
  echo "       Nothing was changed." >&2
  exit 1
}

# NotProton's Game Mode runs the game from its own copy of the runner, and makes that copy
# again, before the game next runs from it, whenever the copy's .stamp no longer says what the
# runner's lib/wine looks like (runner_stamp in NotProton's compat_run.sh): new Wine modules
# going into the runner do that. A copy in that state is on its way out, so it is not looked
# at: what it still holds, an earlier ntdll.so for one, must neither make the fix read half
# nor stop an install until the game is started again. A copy with no .stamp, or one whose
# .stamp is about another runner, is looked at as before.
clone_current() {
  local stamp="$1/.stamp" line f
  [ -f "$stamp" ] && /usr/bin/grep -Fq -- "$RUNNER/lib/wine " "$stamp" || return 0
  while IFS= read -r line; do
    /usr/bin/grep -Fqx -- "$line" "$stamp" || return 1
  done < <(stat -f '%N %i %Fm' "$RUNNER/lib/wine" "$RUNNER/lib/wine"/* 2>/dev/null)
  # The loader and, on a runner without a wine.app, ntdll.so are in the stamp too.
  for f in "$RUNNER/lib/wine/x86_64-unix/wine" "$RUNNER/lib/wine/x86_64-unix/ntdll.so"; do
    /usr/bin/grep -Fq -- "$f " "$stamp" || continue
    /usr/bin/grep -Fqx -- "$(stat -f '%N %i %Fm' "$f" 2>/dev/null)" "$stamp" || return 1
  done
  return 0
}

CLONE=""
if [ -f "$(dirname "$PFX")/notproton-build" ]; then
  candidate="$HOME/Library/Application Support/notproton/launchers/2483190/runner"
  [ ! -x "$candidate/bin/wine" ] || ! clone_current "$candidate" || CLONE="$candidate"
fi
if [ -n "$CLONE" ]; then
  CLONE_BACKEND="$(find_d3dmetal "$CLONE")" || {
    echo "error: FH6's NotProton runner clone has no D3DMetal module." >&2
    exit 1
  }
  CLONE_REAL="$CLONE/lib/$CLONE_BACKEND/wine/x86_64-windows/d3d12.dll"
  cmp -s "$CLONE_REAL" "$REAL" || {
    echo "error: FH6's runner clone and base runner have different D3DMetal DLLs." >&2
    echo "       Let NotProton refresh the clone, then install again. Nothing was changed." >&2
    exit 1
  }
fi

. "$HERE/fh6-runtime.sh"
# Bundled dependencies used by fh6-runtime.sh:
# $HERE/fh6-launch-options.pl $HERE/notproton-rosetta-trap-boost.dylib

# MacGameFix's engine fixes for FH6, through NotProton's shared "Engine fixes" row: the library
# it loads, mgf-engine.dylib, arms in this game alone engine patch 0021 (the threadpool's timer
# thread kept from spinning) and 0026 (IPv4 options on the dual-stack socket of its online
# sessions), from outside ntdll (engine/mgf-engine.c). FH6 has no row of its own: the record is
# the one F1 25 and EA SPORTS FC 27 use (np-plugin-shared.conf, plugins/mgf-shared.conf), and
# this game is added to its apps. On 41303 and 41428 on Rosetta, with NotProton's plugin host, only:
# there the runner keeps NotProton's own ntdll, so the row is what carries them (played online on
# 41303 on 2026-11-25). On 41073 the improvement's ntdll pair carries them; elsewhere nothing does.
#
# BY NOTPROTON'S PLUGINS. The D3D12 fixes and the Xbox sign-in fix are also built as one DLL
# that NotProton loads into the game (fh6-plugin.dll, build-fh6-plugin.sh; its hooks are by
# NotProton's author, fh6-d3d12/inject.h), by the "Game fix" row the other games' fixes use
# (game-fix-row.sh). In that way nothing of them is in the game's folder, the prefix or the
# runner: no d3d12.dll in front of D3DMetal's, no apd12 carrier, no advapi32, no override.
# The launch options and the Engine fixes row are the same in either way. It is offered where
# the Engine fixes row is (ROWS_ON below): there nothing of the fix is in ntdll either, so
# the whole of it is then in NotProton's plugins folder and the launch options.
#
# The way is named after the mode, --plugin or --folder, or by MGVF_FIX_WAY (the app). With
# none an install keeps the way in place, and takes the prefix's where there is none: the
# one played first. By the row it was played on 41303 from 2026-12-05, and on 41428 on 2026-12-12.
FH6_APP="${MGVF_GAME_APPID:-2483190}"
FH6_PLUGIN="$HERE/fh6-plugin.dll"
# The pacer's row in NotProton's panel (np-plugin-shared.conf), in both ways: a choice, so no
# switch of ours goes into the launch options for it.
FH6_PACER_ROW="NOTPROTON_ENV_MGF_FH6_ROSETTA_PACER"
GFR_PARTS=("$HERE/np-plugin-game-fix.conf" "$HERE/mgf-game-fixes.dll" "$HERE/mgf-engine.dylib" "$HERE/fh6-plugin.dll")
. "$HERE/game-fix-row.sh"
# Bundled dependencies used by game-fix-row.sh: $HERE/notproton-plugins.sh $HERE/steam-launch-options.pl
FH6_STEAM="${MGVF_STEAM_ROOT:-$HOME/Library/Application Support/Steam}"
# The rows as each way keeps them: one note for the game (plugins/mgf-<appid>.uses) either way,
# with the Engine fixes row alone, or with the Game fix row beside it.
fh6_rows_folder() {
  np_plugins_setup "$FH6_APP" "$PFX" "$HERE/np-plugin-fh6.conf"
  NP_SHARED_TEMPLATE="$HERE/np-plugin-shared.conf"; NP_SHARED_LIBRARY="$HERE/mgf-engine.dylib"; NP_SHARED_LIBRARIES=()
  NP_SHARED_USES="NOTPROTON_MGF_ENGINE $FH6_PACER_ROW"
  NP_SHARED_GROUP=""
  if fh6_np_knows_groups; then NP_SHARED_GROUP="MacGameFix"; fi
}
fh6_rows_plugin() {
  MGVF_GAME_APPID="$FH6_APP" gfr_setup "$GAME" forzahorizon6.exe "$FH6_PLUGIN"
  NP_SHARED_USES="NOTPROTON_MGF_ENGINE $FH6_PACER_ROW $GFR_ROW"
  NP_SHARED_LIBRARIES=("$HERE/mgf-engine.dylib")
}
# The DLL's folder is what says the fix is in by the row: the game's note and its switches
# are there in the prefix's way too, for the Engine fixes row.
fh6_plugin_here() { [ -e "$NP_PLUGINS/mgf-game-fixes/$FH6_APP" ]; }
# The group "MacGameFix" where NotProton knows groups, as F1 25's rows (install-f125-swofty.sh).
fh6_np_knows_groups() {
  case "${MGVF_NOTPROTON_GROUPS:-}" in 0) return 1 ;; 1) return 0 ;; esac
  local run
  for run in "$FH6_STEAM"/compatibilitytools.d/notproton-*/run; do
    [ -f "$run" ] && LC_ALL=C /usr/bin/grep -qF 'names[i] == "group"' "$run" && return 0
  done
  return 1
}
fh6_rows_folder
ROWS_ON=0; ROWS_NO_HOST=0
# The second line of what np_prefix_build says (as notproton-build's) is what the runner runs on ("... - Rosetta" or "... - FEX").
fh6_rosetta() { np_prefix_build "$PFX" 2>/dev/null | /usr/bin/sed -n 2p | /usr/bin/grep -q Rosetta; }
if { [ "$FH6_BUILD" = 27.0.0.41303 ] || [ "$FH6_BUILD" = 27.0.0.41428 ] || [ "$FH6_BUILD" = 27.0.0.41531 ]; } && np_plugins_ready && fh6_rosetta \
   && [ -f "$NP_SHARED_LIBRARY" ] && [ -f "$NP_SHARED_TEMPLATE" ]; then
  # Without the plugin host the row's library loads and arms nothing, and nothing else carries those fixes
  # on this runner: no online sessions, the timer thread spinning, and freezes that end in
  # "nested exception on signal stack" (seen on NotProton 1.2.9, 2026-12-02). The rest of the
  # fix still goes in, and the status reads half and says why, rather than installed.
  if [ -f "$NP_SUPPORT/plugin-host.dylib" ]; then ROWS_ON=1; else ROWS_NO_HOST=1; fi
fi
FH6_NO_HOST_WHY="NotProton's plugin host is not installed, so its Engine fixes row cannot arm FH6's timer-thread, online-socket and suspend fixes: the game does not reach online sessions and can freeze (nested exception on signal stack). $NP_HOST_NEEDED"

is_proxy() { [ -f "$1" ] && cmp -s "$1" "$PROXY"; }
# Any build of this fix's d3d12.dll, not only the one this installer carries: it is the one
# module that asks for C:\windows\system32\apd12.dll, a wide string in the file. The game ships
# no d3d12.dll of its own, so such a file beside it is never an original to keep or to put back.
# (2026-12-05: a diagnostic build of 2026-11-16 had been kept as the game's "original" by an
# install that compared byte for byte; moving the fix to NotProton's plugins put it back beside
# the game, with no apd12.dll left for it to load, and the game died at start:
# "d3d12.dll failed to initialize", status c0000142.)
is_ours() {
  [ -f "$1" ] && /usr/bin/perl -e 'local $/; open my $f, "<:raw", $ARGV[0] or exit 1; my $d = <$f>;
    exit(index($d, join("", map { "$_\0" } split //, "apd12.dll")) >= 0 ? 0 : 1)' "$1"
}
is_alias() { [ -f "$1" ] && cmp -s "$1" "$EXPECTED"; }
override_present() { user_reg_has_value "$PFX" "$KEY" "$VALUE"; }
pair_ok() {
  local root="$1" backend="$2"
  is_alias "$root/lib/wine/x86_64-windows/apd12.dll" \
    && [ -L "$root/lib/wine/x86_64-unix/apd12.so" ] \
    && [ "$(readlink "$root/lib/wine/x86_64-unix/apd12.so")" = "../../$backend/wine/x86_64-unix/d3d12.so" ] \
    && [ -e "$root/lib/wine/x86_64-unix/apd12.so" ]
}

# What of the prefix's way is in this prefix and the game's folder: the proxy, the prefix's
# carrier, the override and advapi32. Not the runner's carrier, which Forza Horizon 5 may own.
own_here() {
  local n=0 sp st
  is_ours "$LIVE" && n=$((n + 1))
  is_alias "$P_ALIAS" && n=$((n + 1))
  override_present && n=$((n + 1)) || true
  read -r sp st < <(signin_parts)
  echo $((n + sp))
}

# Which of ROWS_ON's conditions is missing, in GFR_WHY, with what to do about it. Until
# 2026-12-28 one sentence named all of them, and in issue 445 nobody could tell which it was.
fh6_rows_why() {
  local side part
  local choose="choose NotProton's Rosetta tool for CrossOver Preview 41303, 41428 or 41531 for the game in Steam"
  case "$FH6_BUILD" in
    27.0.0.41303|27.0.0.41428|27.0.0.41531) ;;
    *) GFR_WHY="the game runs on CrossOver ${FH6_BUILD:-of a version that cannot be told}, where NotProton's plugins do not carry this fix: $choose"; return ;;
  esac
  if ! np_plugins_ready; then
    GFR_WHY="NotProton has not set this game's prefix up: $choose, and start the game once"; return
  fi
  if ! fh6_rosetta; then
    side="$(np_prefix_build "$PFX" 2>/dev/null | /usr/bin/sed -n 2p)" || side=""
    case "$side" in
      *FEX*) GFR_WHY="the game runs on FEX (${side% - FEX}), where NotProton's plugins do not carry this fix: $choose" ;;
      *) GFR_WHY="NotProton does not say whether the game runs on Rosetta: $choose, and start the game once" ;;
    esac
    return
  fi
  for part in "$HERE/mgf-engine.dylib" "$HERE/np-plugin-shared.conf"; do
    [ -f "$part" ] || { GFR_WHY="$(basename "$part") is not beside the installer: update MacGameFix"; return; }
  done
  GFR_WHY="NotProton's plugin host is not installed. $NP_HOST_NEEDED"
}

# Whether the row's way can be used here, with the reason in GFR_WHY. Leaves the rows as that
# way keeps them: fh6_rows_folder puts them back.
fh6_plugin_can() {
  fh6_rows_plugin
  if [ "$ROWS_ON" != 1 ]; then fh6_rows_why; return 1; fi
  gfr_can
}

parts() {
  local pieces=0 total=4
  local sp st
  if fh6_plugin_here; then
    # By the row: the DLL, its fix.txt, the two rows and their libraries are one piece.
    total=1
    fh6_rows_plugin
    [ "$(gfr_status)" = installed ] && pieces=1
    fh6_rows_folder
  else
    is_proxy "$LIVE" && pieces=$((pieces + 1))
    is_alias "$P_ALIAS" && pieces=$((pieces + 1))
    pair_ok "$RUNNER" "$BACKEND" && copies_ok && pieces=$((pieces + 1))
    override_present && pieces=$((pieces + 1)) || true
    if [ -n "$CLONE" ]; then
      total=5
      pair_ok "$CLONE" "$CLONE_BACKEND" && pieces=$((pieces + 1))
    fi
    read -r sp st < <(signin_parts)
    pieces=$((pieces + sp)); total=$((total + st))
  fi
  total=$((total + 1))
  # On 41303 nothing of the fix's own is in ntdll: the runtime counts only when it is wrong (the modules'
  # ntdll.so missing, or an ntdll.dll an earlier install put in still there), so it never makes the fix
  # look present on a runner the Rosetta improvement alone has been to.
  if [ "$FH6_OWN_PE" = 1 ]; then total=$((total + 1)); fh6_runtime_ok && pieces=$((pieces + 1)) || true
  else fh6_runtime_ok || total=$((total + 1)); fi
  fh6_options status >/dev/null 2>&1 && pieces=$((pieces + 1)) || true
  # The row's files only: a row the player switched off is not a broken fix. (By the row's way
  # the Engine fixes row is counted with the Game fix row, above.)
  if [ "$ROWS_ON" = 1 ] && ! fh6_plugin_here; then
    total=$((total + 1))
    [ "$(np_plugins_status | tail -1)" = installed ] && pieces=$((pieces + 1)) || true
  fi
  printf '%s %s\n' "$pieces" "$total"
}

status() {
  # Whether the fix can go in by NotProton's row here, for the app's choice of way.
  if fh6_plugin_can; then echo "plugin: yes"; else echo "plugin: no: $GFR_WHY"; fi
  gfr_say_tool
  fh6_rows_folder
  if ! fh6_game_ok; then
    # No "Why:": the window says that MacGameFix waits for a recipe and a catalog update brings it.
    echo "this game update has not been validated for the FH6 runtime"
    echo norecipe; return
  fi
  local pieces total
  echo "looking at $PFX and $RUNNER"
  if fh6_plugin_here && [ "$(own_here)" -gt 0 ]; then
    echo "Why: the fix is in place both ways, in the prefix and in NotProton's plugins folder" >&2
    echo half; return
  fi
  read -r pieces total < <(parts)
  if fh6_plugin_here; then
    echo "way: plugin"
    if [ "$pieces" -eq "$total" ] && [ "$ROWS_NO_HOST" = 0 ]; then echo installed
    elif [ "$pieces" -eq "$total" ]; then
      echo "Why: everything else is in place, but $FH6_NO_HOST_WHY" >&2
      echo half
    else
      echo "Why: $pieces of $total compatibility components are in place (the DLL and the rows in NotProton's plugins folder, ntdll and launch options)$([ "$ROWS_NO_HOST" = 1 ] && echo "; and $FH6_NO_HOST_WHY")" >&2
      echo half
    fi
    return
  fi
  if [ "$pieces" -eq "$total" ] && [ "$ROWS_NO_HOST" = 0 ]; then echo "way: folder"; echo installed
  elif [ "$pieces" -eq "$total" ]; then
    echo "way: folder"
    echo "Why: everything else is in place, but $FH6_NO_HOST_WHY" >&2
    echo half
  elif [ "$pieces" -gt 0 ]; then
    echo "way: folder"
    echo "Why: $pieces of $total compatibility components are in place (D3D12, ntdll, Xbox sign-in and launch options$([ "$ROWS_ON" = 1 ] && echo ", and NotProton's Engine fixes row"))$([ "$ROWS_NO_HOST" = 1 ] && echo "; and $FH6_NO_HOST_WHY")" >&2
    echo half
  else echo absent; fi
}

# The prefix's way out of the game's folder, the prefix and the runner: the proxy, its carrier
# and override, and advapi32. Each line does nothing where its piece is not in place.
own_out() {
  if is_ours "$LIVE"; then
    if [ -f "$KEPT" ] && ! is_ours "$KEPT"; then mv -f "$KEPT" "$LIVE"
    else rm -f "$LIVE" "$KEPT"; fi
  else [ ! -f "$LIVE" ] || echo "the game's d3d12.dll is not ours; it stays"; fi
  if is_ours "$KEPT"; then rm -f "$KEPT"; fi
  signin_restore
  if is_alias "$P_ALIAS"; then rm -f "$P_ALIAS"; fi
  if [ ! -e "$P_ALIAS" ] && [ -f "$P_KEPT" ]; then mv -f "$P_KEPT" "$P_ALIAS"; fi
  user_reg_edit "$PFX" delete "$KEY" "$VALUE" || true
  if [ -n "$CLONE" ]; then
    local cw="$CLONE/lib/wine/x86_64-windows/apd12.dll" cu="$CLONE/lib/wine/x86_64-unix/apd12.so"
    # From NotProton 1.3.3 a game's copy links every lib/wine folder but <arch>-unix to the
    # runner's, so its x86_64-windows can be the runner's own: that file is left to drop_owner,
    # which keeps it while another prefix owns it.
    [ "$CLONE/lib/wine/x86_64-windows" -ef "$RUNNER/lib/wine/x86_64-windows" ] || { is_alias "$cw" && rm -f "$cw"; }
    [ -L "$cu" ] && [ "$(readlink "$cu")" = "../../$CLONE_BACKEND/wine/x86_64-unix/d3d12.so" ] && rm -f "$cu"
  fi
  drop_owner
  copies_follow || true
  return 0
}

owner_present() { [ -f "$OWNERS" ] && /usr/bin/grep -Fqx "owner=$PFX" "$OWNERS"; }
add_owner() {
  local made_dll="$1" made_so="$2"
  if [ ! -f "$OWNERS" ]; then
    { echo "created-dll=$made_dll"; echo "created-so=$made_so"; } > "$OWNERS"
  else
    /usr/bin/grep -Eq '^created-dll=[01]$' "$OWNERS" \
      && /usr/bin/grep -Eq '^created-so=[01]$' "$OWNERS" || return 1
  fi
  owner_present || echo "owner=$PFX" >> "$OWNERS"
}

drop_owner() {
  [ -f "$OWNERS" ] || return 0
  local next="$WORK/owners" made_dll=0 made_so=0 other="$W/.mgf-fh5-d3d12-owners"
  /usr/bin/grep -vF "owner=$PFX" "$OWNERS" > "$next" || true
  if /usr/bin/grep -q '^owner=' "$next"; then mv -f "$next" "$OWNERS"; return 0; fi
  /usr/bin/grep -q '^created-dll=1$' "$next" && made_dll=1 || true
  /usr/bin/grep -q '^created-so=1$' "$next" && made_so=1 || true
  # A shared apd12 carrier must stay while FH5 still owns it.
  if [ ! -f "$other" ] || ! /usr/bin/grep -q '^owner=' "$other"; then
    if [ "$made_dll" = 1 ] && is_alias "$R_ALIAS"; then rm -f "$R_ALIAS"; fi
    if [ "$made_so" = 1 ] && [ -L "$U_ALIAS" ] && [ "$(readlink "$U_ALIAS")" = "$U_TARGET" ]; then rm -f "$U_ALIAS"; fi
  fi
  rm -f "$OWNERS"
}

place_pair() {
  local root="$1" backend="$2" win unix target
  win="$root/lib/wine/x86_64-windows/apd12.dll"
  unix="$root/lib/wine/x86_64-unix/apd12.so"
  target="../../$backend/wine/x86_64-unix/d3d12.so"
  if [ -e "$win" ] && ! is_alias "$win"; then
    echo "error: $win is a different file; it was not touched." >&2
    return 1
  fi
  if [ -e "$unix" ] || [ -L "$unix" ]; then
    [ -L "$unix" ] && [ "$(readlink "$unix")" = "$target" ] && [ -e "$unix" ] || {
      echo "error: $unix is a different or broken link; it was not touched." >&2
      return 1
    }
  fi
  [ -e "$win" ] || cp -p "$EXPECTED" "$win"
  [ -e "$unix" ] || ln -s "$target" "$unix"
  pair_ok "$root" "$backend"
}

# The Pipeline cache plugin, on by default for this game (the user, 2026-12-15): asked of the app,
# which puts it in and switches it on (notproton-plugins.sh, np_plugin_want). On the Rosetta side
# only, which its row is for (a runner folder named -fex runs on Rosetta too: fh6_rosetta asks).
fh6_cache_want() {
  fh6_rosetta || return 0
  np_plugin_want NOTPROTON_MGF_PIPELINE_CACHE 2483190 "Pipeline cache"
}

# NotProton's copies of the runner (np-runner-copies.sh): each one a game with a runner variant
# runs from, Audio at any output rate's for one. Each has the runner's carrier, and loses it with
# the runner's; a copy made after this is a clone of the runner, so it has it already.
copies_fit() {
  local copy
  while IFS= read -r copy; do
    cmp -s "$copy/lib/$BACKEND/wine/x86_64-windows/d3d12.dll" "$REAL" || {
      echo "error: NotProton's copy of the runner has another D3DMetal: $copy" >&2
      echo "       Nothing was changed." >&2
      return 1
    }
    if [ -e "$copy/lib/wine/x86_64-windows/apd12.dll" ] && ! is_alias "$copy/lib/wine/x86_64-windows/apd12.dll"; then
      echo "error: $copy/lib/wine/x86_64-windows/apd12.dll is a different file. Nothing was changed." >&2
      return 1
    fi
    if [ -e "$copy/lib/wine/x86_64-unix/apd12.so" ] || [ -L "$copy/lib/wine/x86_64-unix/apd12.so" ]; then
      [ -L "$copy/lib/wine/x86_64-unix/apd12.so" ] && [ "$(readlink "$copy/lib/wine/x86_64-unix/apd12.so")" = "$U_TARGET" ] || {
        echo "error: $copy/lib/wine/x86_64-unix/apd12.so is a different link. Nothing was changed." >&2
        return 1
      }
    fi
  done < <(np_runner_copies "$RUNNER")
}
copies_follow() {
  local rc=0
  np_copies_follow "$RUNNER" lib/wine/x86_64-windows/apd12.dll "$EXPECTED" || rc=1
  np_copies_follow "$RUNNER" lib/wine/x86_64-unix/apd12.so "link:$U_TARGET" || rc=1
  return "$rc"
}
copies_ok() {
  local copy
  while IFS= read -r copy; do pair_ok "$copy" "$BACKEND" || return 1; done < <(np_runner_copies "$RUNNER")
}

case "$MODE" in
  --status) status; exit 0 ;;
  --diagnostics-on|--diagnostics-off)
    stopped || exit 1
    fh6_options "${MODE#--}"
    exit 0 ;;
  --restore)
    stopped || exit 1
    # Do not dismantle an unowned working baseline or an unknown proxy.
    [ -f "$PFX/.mgf-fh6-managed" ] || { echo "error: this baseline was installed outside MacGameFix; removal is not owned here." >&2; exit 1; }
    # The rows' switches come out of the launch options before FH6's own variables do.
    if fh6_plugin_here; then
      # By the row: the DLL's folder, the game's note and both rows' switches.
      fh6_rows_plugin
      gfr_restore || exit 1
      fh6_rows_folder
    else
      is_ours "$LIVE" || { echo "error: D3D12 changed outside MacGameFix; removal refused." >&2; exit 1; }
      if [ -f "$NP_CONF" ] || [ -f "$NP_SWITCHED" ] || [ -f "$NP_JOURNAL" ]; then np_plugins_restore || exit 1; fi
    fi
    fh6_options restore
    fh6_restore_runtime
    own_out
    echo "restored the game's original D3D12 path"
    rm -f "$PFX/.mgf-fh6-managed"
    echo restored
    exit 0 ;;
  --install|install) ;;
  *) usage ;;
esac

case "$WAY" in --plugin) WAY=plugin ;; --folder) WAY=folder ;; "") WAY="${MGVF_FIX_WAY:-}" ;; *) echo "error: unknown option $WAY" >&2; exit 1 ;; esac
case "$WAY" in plugin|folder|"") ;; *) echo "error: MGVF_FIX_WAY is plugin or folder" >&2; exit 1 ;; esac
# With no way named the one in place is kept: the agent installs again after a new catalog,
# and must not move the fix from one way to the other.
if [ -z "$WAY" ]; then if fh6_plugin_here; then WAY=plugin; else WAY=folder; fi; fi

stopped || exit 1
fh6_preflight || exit 1

if [ "$WAY" = plugin ]; then
  fh6_plugin_can || { echo "error: the fix cannot be loaded by NotProton here: $GFR_WHY." >&2
                      # The app names the way in MGVF_FIX_WAY, and nobody can type --folder there.
                      if [ -n "${MGVF_FIX_WAY:-}" ]; then echo "       Nothing was changed." >&2
                      else echo "       Nothing was changed. With --folder it goes into the prefix." >&2; fi
                      exit 1; }
  np_plugins_preflight || exit 1
  # The launch options first, so their journal never holds a row's switch; then what the
  # prefix's way left, or the fix would be in the game twice; then the DLL and the rows.
  fh6_install_runtime
  own_out
  gfr_install || exit 1
  fh6_cache_want || exit 1
  : > "$PFX/.mgf-fh6-managed"
  echo "installed Forza Horizon 6's fixes in NotProton's plugins folder"
  echo "  NotProton puts them into the game at each start; switch them in the game's Compatibility page"
  echo installed
  exit 0
fi

# Into the prefix: the row's way goes first, or the fix would be in the game twice. Its
# switches go with it, and the Engine fixes row's is put in again below.
if fh6_plugin_here; then
  fh6_rows_plugin
  gfr_restore || exit 1
  fh6_rows_folder
fi
if [ "$ROWS_ON" = 1 ]; then np_plugins_preflight || exit 1; fi

# A kept "original" that is a build of this fix's own DLL holds no original: the game ships its
# D3D12 runtime in D3D12/ and no d3d12.dll of its own. It was seen on 2026-11-19, beside the
# same DLL in place (a copy made on 2026-11-16, by a build or a hand before this check), and
# stopped every install. --restore already took such a copy for no original, so it goes here
# too, and the install carries on.
if is_ours "$KEPT"; then
  rm -f "$KEPT"
  echo "the kept game d3d12.dll was this fix's own DLL, not an original; it was removed"
fi
if [ -f "$P_KEPT" ] && is_alias "$P_KEPT"; then
  rm -f "$P_KEPT"
  echo "the kept system32 apd12.dll was this fix's own alias, not an original; it was removed"
fi
if [ -f "$LIVE" ] && ! is_ours "$LIVE" && [ -f "$KEPT" ]; then
  echo "error: both a different game d3d12.dll and a kept original exist." >&2
  exit 1
fi
if [ -f "$P_KEPT" ] && is_alias "$P_KEPT"; then
  echo "error: the kept system32 apd12.dll is another alias, not an original." >&2
  exit 1
fi
if [ -f "$P_ALIAS" ] && ! is_alias "$P_ALIAS" && [ -f "$P_KEPT" ]; then
  echo "error: both a different system32 apd12.dll and a kept original exist." >&2
  exit 1
fi
copies_fit || exit 1

fh6_install_runtime

made_dll=0; made_so=0
[ -e "$R_ALIAS" ] || made_dll=1
[ -e "$U_ALIAS" ] || [ -L "$U_ALIAS" ] || made_so=1
place_pair "$RUNNER" "$BACKEND"
add_owner "$made_dll" "$made_so" || { echo "error: runner ownership record is malformed" >&2; exit 1; }
if [ -n "$CLONE" ]; then place_pair "$CLONE" "$CLONE_BACKEND"; fi
copies_follow || { echo "error: the runner has the carrier, but a copy of it could not get it" >&2; exit 1; }

if [ -f "$P_ALIAS" ] && ! is_alias "$P_ALIAS"; then mv -f "$P_ALIAS" "$P_KEPT"; fi
cp -p "$EXPECTED" "$P_ALIAS.mgf-new" && mv -f "$P_ALIAS.mgf-new" "$P_ALIAS"

if [ -f "$LIVE" ] && ! is_ours "$LIVE"; then mv -f "$LIVE" "$KEPT"; fi
cp -p "$PROXY" "$LIVE.mgf-new" && mv -f "$LIVE.mgf-new" "$LIVE"

user_reg_edit "$PFX" set "$KEY" "$VALUE" native || {
  echo "error: files are in place, but the FH6-only d3d12 override could not be written" >&2
  exit 1
}

is_proxy "$LIVE" && is_alias "$P_ALIAS" && pair_ok "$RUNNER" "$BACKEND" && copies_ok && override_present || {
  echo "error: the D3D installation did not verify; --status reports the missing part" >&2
  exit 1
}
if [ -n "$CLONE" ]; then pair_ok "$CLONE" "$CLONE_BACKEND" || exit 1; fi

signin_install || exit 1
# After FH6's own launch options, so its journal never holds the row's switch.
if [ "$ROWS_ON" = 1 ]; then np_plugins_install || exit 1; fi
fh6_cache_want || exit 1

: > "$PFX/.mgf-fh6-managed"
echo "installed the source-built FH6 D3DMetal compatibility proxy"
echo "The existing native Visual C++ runtime override remains responsible for the November 3 crash fix."
[ "$ROWS_NO_HOST" = 0 ] || echo "note: not complete: $FH6_NO_HOST_WHY"
echo installed
