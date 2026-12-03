#!/usr/bin/env bash
#
# Install or remove the source-built Forza Horizon 6 D3DMetal compatibility
# proxy in a NotProton Steam Play prefix. In a CrossOver bottle, or with another
# runner, only the Xbox sign-in fix (fh6-signin.sh) is installed or removed.
#
#   MGVF_BOTTLE=/path/to/pfx install-fh6-fix.sh <game folder>
#   MGVF_BOTTLE=/path/to/pfx install-fh6-fix.sh <game folder> --status
#   MGVF_BOTTLE=/path/to/pfx install-fh6-fix.sh <game folder> --restore
#
# MGVF-SCOPE: prefix
# MGVF-INSTRUCTIONS: fh6-instructions.md
# MGVF-GAME: Forza Horizon 6 | forzahorizon6.exe |
# MGVF-WHY: Played at a steady 60 frames a second on a MacBook Pro M4 Max, open world, races and online, with the launch options in its instructions. Sign-in and driving validated on Rosetta with the paired ntdll, timers and exception acceleration. Other hardware remains unvalidated. The game starts on D3DMetal 4, but its shaders hit unsupported SV_ShadingRate paths and several pipelines use D3D12 layouts D3DMetal translates incorrectly; a source-built game-specific proxy fixes those paths without FH5's descriptor-stride translation. Xbox sign-in persists across starts: a fixed advapi32 in the prefix, for forzahorizon6.exe alone; in a CrossOver bottle that is the only part installed. Tested on NotProton only; CrossOver bottles are untested. It also needs NOTPROTON_ROSETTA_TRAP_BOOST=1 in FH6's Steam launch options (on the 41073 runner, three more): the improvement writes it itself when Steam is closed and keeps your own options, so quit Steam before installing and leave it in place. On 41303 the exception chain comes from this game's D3D12 proxy, hooked into NotProton's own ntdll.dll, and the fix no longer replaces ntdll.dll; played as well as the replaced file. On 41303 on Rosetta the timer-thread, online-socket and suspend fixes come from NotProton's shared Engine fixes row, which it switches on for FH6 (NOTPROTON_MGF_ENGINE=1), on NotProton's own ntdll; played that way online on 2026-11-25.
# MGVF-CREDIT: Gauthier Piarrette (Highball tsshim and FH6 measurements) | https://github.com/gauthierpiarrette/highball
# MGVF-CREDIT: xvferxedd, FH6 D3DMetal extensions preserved with fh5-d3dmetal-fix (repository no longer online) | https://github.com/Andytizer/fh5-crossover-steam-fix/tree/main/upstream/source
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-only

set -euo pipefail
: "${HOME:?this needs HOME; a caller passing an explicit environment must include it}"

HERE="$(cd "$(dirname "$0")" && pwd)"
GAME="${1:-}"
MODE="${2:---install}"
if [ "${MGVF_STATUS_ONLY:-0}" = 1 ]; then MODE=--status; fi

usage() { sed -n '3,10p' "$0" >&2; exit 1; }
[ -n "$GAME" ] || usage
[ -f "$GAME/forzahorizon6.exe" ] || {
  echo "error: no forzahorizon6.exe in $GAME" >&2
  echo "       Pick the folder where Steam installed Forza Horizon 6." >&2
  exit 1
}

. "$HERE/bottles.sh"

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
  local record build candidate
  record="$(dirname "$PFX")/notproton-build"
  if [ -f "$record" ]; then
    IFS= read -r build < "$record"
    [ -n "$build" ] || return 1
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
# $HERE/advapi32-fh6-26.3.0.39832.dll $HERE/advapi32-fh6-27.0.0.41073.dll $HERE/advapi32-fh6-27.0.0.41303.dll

# The whole improvement needs NotProton's runner for CrossOver Preview 41073 or 41303. In any
# other bottle or prefix (CrossOver's own, or another runner) only the Xbox sign-in fix goes in.
case "$RUNNER" in
  */runners/crossover-27.0.0.41073/CrossOver|*/runners/crossover-27.0.0.41073-fex/CrossOver) ;;
  */runners/crossover-27.0.0.41303/CrossOver|*/runners/crossover-27.0.0.41303-fex/CrossOver) ;;
  *)
    case "$MODE" in
      --status)
        read -r sp st < <(signin_parts)
        echo "looking at $PFX and $RUNNER"
        if [ "$st" = 0 ]; then
          echo "Why: this bottle's advapi32.dll is not one the Xbox sign-in fix was built for"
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
# this game is added to its apps. On 41303 on Rosetta, with NotProton's plugin host, only: there
# the runner keeps NotProton's own ntdll, so the row is what carries them (played online on
# 2026-11-25); elsewhere the row is not part of the fix, and 41073's ntdll pair carries them.
. "$HERE/notproton-plugins.sh"
# Bundled dependency used by notproton-plugins.sh: $HERE/steam-launch-options.pl
FH6_STEAM="${MGVF_STEAM_ROOT:-$HOME/Library/Application Support/Steam}"
np_plugins_setup 2483190 "$PFX" "$HERE/np-plugin-fh6.conf"
NP_SHARED_TEMPLATE="$HERE/np-plugin-shared.conf"; NP_SHARED_LIBRARY="$HERE/mgf-engine.dylib"
NP_SHARED_USES="NOTPROTON_MGF_ENGINE"
# The group "MacGameFix" where NotProton knows groups, as F1 25's rows (install-f125-swofty.sh).
fh6_np_knows_groups() {
  case "${MGVF_NOTPROTON_GROUPS:-}" in 0) return 1 ;; 1) return 0 ;; esac
  local run
  for run in "$FH6_STEAM"/compatibilitytools.d/notproton-*/run; do
    [ -f "$run" ] && LC_ALL=C /usr/bin/grep -qF 'names[i] == "group"' "$run" && return 0
  done
  return 1
}
if fh6_np_knows_groups; then NP_SHARED_GROUP="MacGameFix"; fi
ROWS_ON=0; ROWS_NO_HOST=0
# notproton-build's second line says what the runner runs on ("... - Rosetta" or "... - FEX").
fh6_rosetta() { /usr/bin/sed -n 2p "$(dirname "$PFX")/notproton-build" 2>/dev/null | /usr/bin/grep -q Rosetta; }
if [ "$FH6_BUILD" = 27.0.0.41303 ] && np_plugins_ready && fh6_rosetta \
   && [ -f "$NP_SHARED_LIBRARY" ] && [ -f "$NP_SHARED_TEMPLATE" ]; then
  # Without the plugin host the row's library loads and arms nothing, and nothing else carries those fixes
  # on this runner: no online sessions, the timer thread spinning, and freezes that end in
  # "nested exception on signal stack" (seen on NotProton 1.2.9, 2026-12-02). The rest of the
  # fix still goes in, and the status reads half and says why, rather than installed.
  if [ -f "$NP_SUPPORT/plugin-host.dylib" ]; then ROWS_ON=1; else ROWS_NO_HOST=1; fi
fi
FH6_NO_HOST_WHY="NotProton's plugin host is not installed, so its Engine fixes row cannot arm FH6's timer-thread, online-socket and suspend fixes: the game does not reach online sessions and can freeze (nested exception on signal stack). $NP_HOST_NEEDED"

is_proxy() { [ -f "$1" ] && cmp -s "$1" "$PROXY"; }
is_alias() { [ -f "$1" ] && cmp -s "$1" "$EXPECTED"; }
override_present() { user_reg_has_value "$PFX" "$KEY" "$VALUE"; }
pair_ok() {
  local root="$1" backend="$2"
  is_alias "$root/lib/wine/x86_64-windows/apd12.dll" \
    && [ -L "$root/lib/wine/x86_64-unix/apd12.so" ] \
    && [ "$(readlink "$root/lib/wine/x86_64-unix/apd12.so")" = "../../$backend/wine/x86_64-unix/d3d12.so" ] \
    && [ -e "$root/lib/wine/x86_64-unix/apd12.so" ]
}

parts() {
  local pieces=0 total=4
  is_proxy "$LIVE" && pieces=$((pieces + 1))
  is_alias "$P_ALIAS" && pieces=$((pieces + 1))
  pair_ok "$RUNNER" "$BACKEND" && pieces=$((pieces + 1))
  override_present && pieces=$((pieces + 1)) || true
  if [ -n "$CLONE" ]; then
    total=5
    pair_ok "$CLONE" "$CLONE_BACKEND" && pieces=$((pieces + 1))
  fi
  local sp st
  read -r sp st < <(signin_parts)
  pieces=$((pieces + sp)); total=$((total + st))
  total=$((total + 1))
  # On 41303 nothing of the fix's own is in ntdll: the runtime counts only when it is wrong (the modules'
  # ntdll.so missing, or an ntdll.dll an earlier install put in still there), so it never makes the fix
  # look present on a runner the Rosetta improvement alone has been to.
  if [ "$FH6_OWN_PE" = 1 ]; then total=$((total + 1)); fh6_runtime_ok && pieces=$((pieces + 1)) || true
  else fh6_runtime_ok || total=$((total + 1)); fi
  fh6_options status >/dev/null 2>&1 && pieces=$((pieces + 1)) || true
  # The row's files only: a row the player switched off is not a broken fix.
  if [ "$ROWS_ON" = 1 ]; then
    total=$((total + 1))
    [ "$(np_plugins_status | tail -1)" = installed ] && pieces=$((pieces + 1)) || true
  fi
  printf '%s %s\n' "$pieces" "$total"
}

status() {
  if ! fh6_game_ok; then
    echo "Why: this game update has not been validated for the FH6 runtime"
    echo norecipe; return
  fi
  local pieces total
  read -r pieces total < <(parts)
  echo "looking at $PFX and $RUNNER"
  if [ "$pieces" -eq "$total" ] && [ "$ROWS_NO_HOST" = 0 ]; then echo installed
  elif [ "$pieces" -eq "$total" ]; then
    echo "Why: everything else is in place, but $FH6_NO_HOST_WHY" >&2
    echo half
  elif [ "$pieces" -gt 0 ]; then
    echo "Why: $pieces of $total compatibility components are in place (D3D12, ntdll, Xbox sign-in and launch options$([ "$ROWS_ON" = 1 ] && echo ", and NotProton's Engine fixes row"))$([ "$ROWS_NO_HOST" = 1 ] && echo "; and $FH6_NO_HOST_WHY")" >&2
    echo half
  else echo absent; fi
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
    is_proxy "$LIVE" || { echo "error: D3D12 changed outside MacGameFix; removal refused." >&2; exit 1; }
    # The row's switch comes out of the launch options before FH6's own variables do.
    if [ -f "$NP_CONF" ] || [ -f "$NP_SWITCHED" ] || [ -f "$NP_JOURNAL" ]; then np_plugins_restore || exit 1; fi
    fh6_options restore
    fh6_restore_runtime
    if is_proxy "$LIVE"; then
      if [ -f "$KEPT" ] && ! is_proxy "$KEPT"; then mv -f "$KEPT" "$LIVE"
      else rm -f "$LIVE" "$KEPT"; fi
    else [ ! -f "$LIVE" ] || echo "the game's d3d12.dll is not ours; it stays"; fi
    signin_restore
    if is_alias "$P_ALIAS"; then rm -f "$P_ALIAS"; fi
    if [ ! -e "$P_ALIAS" ] && [ -f "$P_KEPT" ]; then mv -f "$P_KEPT" "$P_ALIAS"; fi
    user_reg_edit "$PFX" delete "$KEY" "$VALUE" || true
    if [ -n "$CLONE" ]; then
      cw="$CLONE/lib/wine/x86_64-windows/apd12.dll"
      cu="$CLONE/lib/wine/x86_64-unix/apd12.so"
      is_alias "$cw" && rm -f "$cw"
      [ -L "$cu" ] && [ "$(readlink "$cu")" = "../../$CLONE_BACKEND/wine/x86_64-unix/d3d12.so" ] && rm -f "$cu"
    fi
    drop_owner
    echo "restored the game's original D3D12 path"
    rm -f "$PFX/.mgf-fh6-managed"
    echo restored
    exit 0 ;;
  --install|install) ;;
  *) usage ;;
esac

stopped || exit 1
fh6_preflight || exit 1
if [ "$ROWS_ON" = 1 ]; then np_plugins_preflight || exit 1; fi

# A kept "original" byte for byte this fix's own DLL holds no original: the game ships its
# D3D12 runtime in D3D12/ and no d3d12.dll of its own. It was seen on 2026-11-19, beside the
# same DLL in place (a copy made on 2026-11-16, by a build or a hand before this check), and
# stopped every install. --restore already took such a copy for no original, so it goes here
# too, and the install carries on.
if [ -f "$KEPT" ] && is_proxy "$KEPT"; then
  rm -f "$KEPT"
  echo "the kept game d3d12.dll was this fix's own DLL, not an original; it was removed"
fi
if [ -f "$P_KEPT" ] && is_alias "$P_KEPT"; then
  rm -f "$P_KEPT"
  echo "the kept system32 apd12.dll was this fix's own alias, not an original; it was removed"
fi
if [ -f "$LIVE" ] && ! is_proxy "$LIVE" && [ -f "$KEPT" ]; then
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

fh6_install_runtime

made_dll=0; made_so=0
[ -e "$R_ALIAS" ] || made_dll=1
[ -e "$U_ALIAS" ] || [ -L "$U_ALIAS" ] || made_so=1
place_pair "$RUNNER" "$BACKEND"
add_owner "$made_dll" "$made_so" || { echo "error: runner ownership record is malformed" >&2; exit 1; }
if [ -n "$CLONE" ]; then place_pair "$CLONE" "$CLONE_BACKEND"; fi

if [ -f "$P_ALIAS" ] && ! is_alias "$P_ALIAS"; then mv -f "$P_ALIAS" "$P_KEPT"; fi
cp -p "$EXPECTED" "$P_ALIAS.mgf-new" && mv -f "$P_ALIAS.mgf-new" "$P_ALIAS"

if [ -f "$LIVE" ] && ! is_proxy "$LIVE"; then mv -f "$LIVE" "$KEPT"; fi
cp -p "$PROXY" "$LIVE.mgf-new" && mv -f "$LIVE.mgf-new" "$LIVE"

user_reg_edit "$PFX" set "$KEY" "$VALUE" native || {
  echo "error: files are in place, but the FH6-only d3d12 override could not be written" >&2
  exit 1
}

is_proxy "$LIVE" && is_alias "$P_ALIAS" && pair_ok "$RUNNER" "$BACKEND" && override_present || {
  echo "error: the D3D installation did not verify; --status reports the missing part" >&2
  exit 1
}
if [ -n "$CLONE" ]; then pair_ok "$CLONE" "$CLONE_BACKEND" || exit 1; fi

signin_install || exit 1
# After FH6's own launch options, so its journal never holds the row's switch.
if [ "$ROWS_ON" = 1 ]; then np_plugins_install || exit 1; fi

: > "$PFX/.mgf-fh6-managed"
echo "installed the source-built FH6 D3DMetal compatibility proxy"
echo "The existing native Visual C++ runtime override remains responsible for the November 3 crash fix."
[ "$ROWS_NO_HOST" = 0 ] || echo "note: not complete: $FH6_NO_HOST_WHY"
echo installed
