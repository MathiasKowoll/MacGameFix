#!/usr/bin/env bash
#
# Install (or remove) the source-built Forza Horizon 5 fix for D3DMetal and
# Xbox networking under a NotProton Steam Play prefix.
#
#   MGVF_BOTTLE=/path/to/pfx install-fh5-fix.sh <game folder>
#   MGVF_BOTTLE=/path/to/pfx install-fh5-fix.sh <game folder> --status
#   MGVF_BOTTLE=/path/to/pfx install-fh5-fix.sh <game folder> --restore
#   ... --install --plugin | --folder    the way: NotProton's plugins, or the prefix (below)
#
# The shipped d3d12-fh5.dll is built from fh5-d3d12/, not copied from a release.
# The real apd12.dll carrier is made at install time from this runner's own
# D3DMetal d3d12.dll. MacGameFix therefore redistributes no Apple DLL.
#
# WHAT IT FIXES. D3DMetal's descriptor increment and several D3D12 behaviours
# differ from the NVIDIA-like device FH5 expects. The game used to finish Xbox
# sign-in, then stay forever in its blurred loading screen. With the proxy it
# reaches PLEASE WAIT, Optimizing for your PC and the normal game load. The
# companion ws2_32 proxy keeps FH5's Xbox UDP socket open for Horizon Life.
# On NotProton's runner for CrossOver Preview 41303 it also gives the game a
# NotProton row that keeps the Xbox sign-in page from closing it (below).
#
# MGVF-SCOPE: prefix
# MGVF-WAYS: folder plugin
# MGVF-WAY-FIRST: folder
# MGVF-GAME: Forza Horizon 5 | ForzaHorizon5.exe |
# MGVF-WHY: After Xbox sign-in it never leaves the blurred loading screen: a source-built D3D12 proxy translates the NVIDIA-style descriptor layout Forza expects to D3DMetal and fills the D3D12 gaps it reaches; the Xbox UDP proxy keeps online play's socket open. On NotProton's CrossOver Preview 41303 runner it also keeps the Xbox sign-in page from closing the game. By NotProton's plugins the same fixes are one DLL its Game fix row loads into the game, with nothing in the game's folder or the runner.
# MGVF-LOG: fh5-netfix.log
# MGVF-CREDIT: xvferxedd, fh5-d3dmetal-fix (github.com/xvferxedd/fh5-d3dmetal-fix, no longer online) | https://github.com/Andytizer/fh5-crossover-steam-fix/tree/main/upstream/source
# MGVF-CREDIT: Andytizer, who preserved it (fh5-crossover-steam-fix) | https://github.com/Andytizer/fh5-crossover-steam-fix
# MGVF-CREDIT: Gauthier Piarrette (Highball tsshim) | https://github.com/gauthierpiarrette/highball
# MGVF-CREDIT: MACxus (FH5 profile: the NVIDIA identity)
# MGVF-CREDIT: NotProtonNot (the hooks that load the fix as a NotProton plugin) | https://github.com/NotProtonNot/NotProton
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

usage() { sed -n '3,12p' "$0" >&2; exit 1; }
[ -n "$GAME" ] || usage
[ -f "$GAME/ForzaHorizon5.exe" ] || {
  echo "error: no ForzaHorizon5.exe in $GAME" >&2
  echo "       Pick the folder where Steam installed Forza Horizon 5." >&2
  exit 1
}

. "$HERE/bottles.sh"
. "$HERE/np-prefix-build.sh"
. "$HERE/np-runner-copies.sh"

# The row's way (BY NOTPROTON'S PLUGINS, below). Sourced here, before the prefix is asked for,
# because a fix laid down ahead of the game has no prefix to ask about.
FH5_APP="${MGVF_GAME_APPID:-1551360}"
FH5_PLUGIN="$HERE/fh5-plugin.dll"
GFR_PARTS=("$HERE/np-plugin-game-fix.conf" "$HERE/mgf-game-fixes.dll" "$HERE/fh5-plugin.dll")
. "$HERE/game-fix-row.sh"
# Bundled dependencies used by game-fix-row.sh: $HERE/notproton-plugins.sh $HERE/steam-launch-options.pl

# AHEAD OF THE GAME (notproton-game-fixes-ahead.sh, MGVF_FIX_AHEAD=1): only what the row's way
# puts into NotProton's plugins folder, the same pairing as fh5_rows_plugin below: the DLL and its
# fix.txt, the Game fix row and the game's own sign-in row. No prefix, runner or launch options:
# the game has none yet. The two WebView2 values, the one part of the fix that lives in the
# prefix, are written by the DLL itself at the game's start (fh5-d3d12/d3d12.c,
# fh5_signin_values), so nothing of the prefix is needed ahead (2026-12-08).
if gfr_ahead; then
  [ -f "$HERE/np-plugin-fh5.conf" ] || { echo "error: np-plugin-fh5.conf is not beside the installer" >&2; exit 1; }
  MGVF_GAME_APPID="$FH5_APP" gfr_setup "$GAME" ForzaHorizon5.exe "$FH5_PLUGIN"
  np_plugins_setup "$FH5_APP" "$GFR_PFX" "$HERE/np-plugin-fh5.conf"
  gfr_main_ahead "$MODE"; exit $?
fi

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
  echo "error: could not identify the CrossOver/NotProton runner that owns this prefix." >&2
  echo "       Set MGVF_CX to its CrossOver folder. Nothing was changed." >&2
  exit 1
}

# D3DMetal is kept apart from Wine's normal d3d12. NotProton's d3dmetal
# backend selects apple_gptk; apple_gptk3 is accepted for older runners.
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
  echo "       Select D3DMetal for this game and install GPTK/D3DMetal first." >&2
  exit 1
}

W="$RUNNER/lib/wine/x86_64-windows"
U="$RUNNER/lib/wine/x86_64-unix"
REAL="$RUNNER/lib/$BACKEND/wine/x86_64-windows/d3d12.dll"
REAL_UNIX="$RUNNER/lib/$BACKEND/wine/x86_64-unix/d3d12.so"
R_ALIAS="$W/apd12.dll"
U_ALIAS="$U/apd12.so"
U_TARGET="../../$BACKEND/wine/x86_64-unix/d3d12.so"
OWNERS="$W/.mgf-fh5-d3d12-owners"
SYS="$PFX/drive_c/windows/system32"
P_ALIAS="$SYS/apd12.dll"
P_KEPT="$SYS/apd12.dll.mgf-original"
PROXY="$HERE/d3d12-fh5.dll"
LIVE="$GAME/d3d12.dll"
KEPT="$GAME/d3d12.dll.mgf-original"
KEY="Software\\Wine\\AppDefaults\\ForzaHorizon5.exe\\DllOverrides"
VALUE="*d3d12"
NET_INSTALLER="$HERE/install-fh5-netfix.sh"
NET_PROXY="$HERE/ws2_32-fh5.dll"
NOTICES="$HERE/fh5-THIRD-PARTY-LICENCES.md"
# The Xbox sign-in window is FH5's own WebView2 (Edge 91). On this stack it
# needs WebView2 to run as Windows 7, and Chromium's native window-occlusion
# tracking off; without either, the session ends right after login. Edge 91
# reads its extra browser arguments from WebView2's policy key, by host
# executable, as well as from WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS, so both
# settings live in the prefix rather than in Steam's launch options. Values
# found there before are kept in SIGNIN_STATE and put back by --restore. By
# the row the fix's DLL writes the same two values at the game's start where
# they are absent (BY NOTPROTON'S PLUGINS, below): with no SIGNIN_STATE, a
# value equal to ours in a NotProton prefix is taken for the DLL's, and --restore
# takes it out; in a CrossOver bottle, where the DLL is never loaded, it is the
# player's and stays.
WV_VER_KEY="Software\\Wine\\AppDefaults\\msedgewebview2.exe"
WV_VER_NAME="Version"
WV_VER_DATA="win7"
WV_ARG_KEY="Software\\Policies\\Microsoft\\Edge\\WebView2\\AdditionalBrowserArguments"
WV_ARG_NAME="ForzaHorizon5.exe"
WV_ARG_DATA="--disable-features=CalculateNativeWinOcclusion"
SIGNIN_STATE="$PFX/.mgf-fh5-signin"
# Where the fix's DLL can have written them itself: a NotProton prefix (its runner's record
# beside it), the only place NotProton's Game fix row loads the DLL. A CrossOver bottle never
# loads it, so a value equal to ours there was set by hand.
fh5_dll_may_write() { [ -f "$(dirname "$PFX")/notproton-build" ]; }

# THE SIGN-IN WINDOW'S ROW, on NotProton's runner for CrossOver Preview 41303
# (Rosetta). The sign-in page is drawn by a WebView2 process into a window of
# the game's. CodeWeavers' win32u.so flushes such a window's surface with a
# message to the other process, and did so with the USER lock held when the
# window's shape was set: Wine's check for that stopped the browser process,
# and the game closed two seconds later (engine/README.md, "Forza Horizon 5:
# the Xbox sign-in window"). The Wine modules' win32u.so has the fix in its
# source (engine patch 0043), which a CrossOver app gets with Rosetta's
# improvement; NotProton's shared runner keeps CodeWeavers' file, so there the
# game gets a row of its own (np-plugin-fh5.conf): a patch of win32u.so in
# memory, for this game alone. Only where NotProton has its plugin host and
# every NotProton in Steam reads "patch"; elsewhere nothing changes.
# With the row, the sign-in completed on 2026-11-26.
# Without the plugin host (a NotProton older than 1.3.0) nothing carries the
# fix on that runner, and taking MacGameFix's win32u.so instead would drop
# NotProton's own: so the fix reads half there and says why (ROWS_NO_HOST), as
# F1 25 does, rather than installed.
#
# BY NOTPROTON'S PLUGINS. The D3D12 fixes and the Xbox UDP fix are also built as one DLL that
# NotProton loads into the game (fh5-plugin.dll, build-fh5-plugin.sh; its hooks are by
# NotProton's author, fh5-d3d12/inject.h), by the "Game fix" row the other games' fixes use
# (game-fix-row.sh). In that way nothing of them is in the game's folder or the runner: no
# d3d12.dll in front of D3DMetal's, no apd12 carrier, no ws2_32 proxy, no override. What stays
# in the prefix either way is the two WebView2 values for the sign-in page, and the sign-in
# window's row is the game's own in both. By the row the DLL also writes those two values at
# the game's start, where they are absent, as plain strings (fh5_signin_values in
# fh5-d3d12/d3d12.c), so a fix laid down before the game (above) gets them at its first start;
# an install by the row writes them as well. Until 2026-12-08 this said no DLL in the game could
# set them in time: nothing measured it, and the sign-in page opens long after the DLL loads
# (mgf-game-fixes.dll loads it in its own DllMain); a first sign-in in a fresh prefix is the
# test of it. The way is named after the mode, --plugin or --folder, or by MGVF_FIX_WAY (the
# app). With none an install keeps the way in place, and takes the prefix's where there is
# none: the one played first. By the row it was played on 2026-12-06, with the values written
# by the installer: one run hung at the Xbox sign-in, the next one completed it.
FH5_GROUP=""
ROWS_ON=0; ROWS_KNOWN=0; ROWS_NO_HOST=0
if [ -f "$(dirname "$PFX")/notproton-build" ] && [ -d "$HOME/Library/Application Support/notproton" ] \
   && [ -f "$HERE/notproton-plugins.sh" ] && [ -f "$HERE/np-plugin-fh5.conf" ] && [ -f "$HERE/steam-launch-options.pl" ]; then
  np_plugins_setup "$FH5_APP" "$PFX" "$HERE/np-plugin-fh5.conf"
  ROWS_KNOWN=1
  FH5_STEAM="${MGVF_STEAM_ROOT:-$HOME/Library/Application Support/Steam}"
  fh5_runs=0; fh5_patch=1
  for run in "$FH5_STEAM"/compatibilitytools.d/notproton-*/run; do
    [ -f "$run" ] || continue
    fh5_runs=1
    LC_ALL=C /usr/bin/grep -q 'split("label description.* patch ' "$run" || fh5_patch=0
    # The group "MacGameFix" where NotProton knows groups, as the shared rows.
    LC_ALL=C /usr/bin/grep -qF 'names[i] == "group"' "$run" && NP_SHARED_GROUP="MacGameFix"
  done
  case "${MGVF_NOTPROTON_GROUPS:-}" in 0) NP_SHARED_GROUP="" ;; 1) NP_SHARED_GROUP="MacGameFix" ;; esac
  FH5_GROUP="$NP_SHARED_GROUP"
  # notproton-build: the runner's build, then what it runs on ("... - Rosetta" or "... - FEX").
  fh5_build=""; fh5_side=""
  { IFS= read -r fh5_build || true; IFS= read -r fh5_side || true; } < <(np_prefix_build "$PFX" || true)
  case "$fh5_build" in 27.0.0.41303|27.0.0.41303-fex|27.0.0.41428|27.0.0.41428-fex|27.0.0.41531|27.0.0.41531-fex)
    case "$fh5_side" in *Rosetta*)
      if [ -f "$NP_SUPPORT/plugin-host.dylib" ]; then
        [ "$fh5_runs" = 1 ] && [ "$fh5_patch" = 1 ] && ROWS_ON=1
      else
        ROWS_NO_HOST=1
      fi ;;
    esac ;;
  esac
fi
# The rows as each way keeps them: the game's own record (the sign-in window's row) either way,
# and by the row's way the Game fix row and its library beside it.
fh5_rows_folder() {
  [ "$ROWS_KNOWN" = 1 ] || return 0
  np_plugins_setup "$FH5_APP" "$PFX" "$HERE/np-plugin-fh5.conf"
  NP_SHARED_TEMPLATE=""; NP_SHARED_LIBRARY=""; NP_SHARED_LIBRARIES=(); NP_SHARED_USES=""
  NP_SHARED_GROUP="$FH5_GROUP"
}
fh5_rows_plugin() {
  MGVF_GAME_APPID="$FH5_APP" gfr_setup "$GAME" ForzaHorizon5.exe "$FH5_PLUGIN"
  # gfr_setup keeps a note for a game with no record of its own: this one has the sign-in row.
  np_plugins_setup "$FH5_APP" "$PFX" "$HERE/np-plugin-fh5.conf"
}
# The DLL's folder is what says the fix is in by the row.
fh5_plugin_here() { [ -e "$NP_PLUGINS/mgf-game-fixes/$FH5_APP" ]; }
# Whether the row's way can be used here, with the reason in GFR_WHY.
fh5_plugin_can() {
  local rc=0
  fh5_rows_plugin
  gfr_can || rc=1
  fh5_rows_folder
  return "$rc"
}
# The row's files and its first switch only: a row the player switched off is not a broken fix.
rows_ok() { [ "$ROWS_ON" = 0 ] || [ "$(np_plugins_status 2>/dev/null | tail -1)" = installed ]; }
FH5_NO_HOST_WHY="NotProton's plugin host is not installed, so NotProton's Xbox Live sign in row cannot be offered, and the game closes while you sign in to Xbox: ${NP_HOST_NEEDED:-NotProton 1.3.0 and later have the plugin host}"

[ -f "$PROXY" ] || { echo "error: d3d12-fh5.dll is not beside this installer" >&2; exit 1; }
[ -x "$NET_INSTALLER" ] && [ -f "$NET_PROXY" ] || {
  echo "error: the FH5 network-fix helper or its payload is missing" >&2
  exit 1
}
[ -f "$NOTICES" ] || { echo "error: the FH5 third-party notices are missing" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
EXPECTED="$WORK/apd12.dll"
cp -p "$REAL" "$EXPECTED"
perl "$HERE/pe.pl" rename-export "$EXPECTED" apd12.dll >/dev/null

# Refuse a proxy built with a different D3D12 export table.
perl "$HERE/pe.pl" exports "$REAL" --ordinals > "$WORK/real.exports"
perl "$HERE/pe.pl" exports "$PROXY" --ordinals > "$WORK/proxy.exports"
EXPORTS_OK=1
cmp -s "$WORK/real.exports" "$WORK/proxy.exports" || EXPORTS_OK=0
exports_ok() {
  [ "$EXPORTS_OK" = 1 ] && return 0
  echo "error: d3d12-fh5.dll does not match this D3DMetal export table." >&2
  echo "       Nothing was changed." >&2
  return 1
}

# NotProton launches through a per-game runner clone. Install the same private
# alias there when it exists; otherwise the next launch can clone the base
# runner that was just prepared.
CLONE=""
if [ -f "$(dirname "$PFX")/notproton-build" ]; then
  candidate="$HOME/Library/Application Support/notproton/launchers/1551360/runner"
  [ ! -x "$candidate/bin/wine" ] || CLONE="$candidate"
fi
if [ -n "$CLONE" ]; then
  CLONE_BACKEND="$(find_d3dmetal "$CLONE")" || {
    echo "error: Forza's NotProton runner clone has no D3DMetal module." >&2
    exit 1
  }
  CLONE_REAL="$CLONE/lib/$CLONE_BACKEND/wine/x86_64-windows/d3d12.dll"
  cmp -s "$CLONE_REAL" "$REAL" || {
    echo "error: Forza's runner clone and its base runner have different D3DMetal DLLs." >&2
    echo "       Let NotProton refresh the clone, then install again. Nothing was changed." >&2
    exit 1
  }
fi

is_proxy() { [ -f "$1" ] && cmp -s "$1" "$PROXY"; }
# Any build of this fix's d3d12.dll, not only the one this installer carries: it is the module
# that asks for C:\windows\system32\apd12.dll, a wide string in the file (as install-fh6-fix.sh).
is_ours() {
  [ -f "$1" ] && /usr/bin/perl -e 'local $/; open my $f, "<:raw", $ARGV[0] or exit 1; my $d = <$f>;
    exit(index($d, join("", map { "$_\0" } split //, "apd12.dll")) >= 0 ? 0 : 1)' "$1"
}
is_alias() { [ -f "$1" ] && cmp -s "$1" "$EXPECTED"; }
override_present() { user_reg_has_value "$PFX" "$KEY" "$VALUE"; }

# Prints one HKCU string value from user.reg. 0 printed, 1 absent, 3 present but
# not a plain string (this installer then leaves it alone).
reg_get() {
  MGVF_REG_KEY="$1" MGVF_REG_VALUE="$2" LC_ALL=C /usr/bin/perl -e '
    use strict; use warnings;
    my ($key, $name) = @ENV{qw(MGVF_REG_KEY MGVF_REG_VALUE)};
    (my $k = $key)  =~ s/([\\\[\]])/\\$1/g;
    (my $n = $name) =~ s/([\\"])/\\$1/g;
    my ($head, $val, $in) = (lc "[$k]", lc "\"$n\"=", 0);
    while (my $l = <STDIN>) {
      if ($l =~ /^\[/) {
        my $h = lc $l;
        $in = substr($h, 0, length $head) eq $head && substr($h, length $head, 1) =~ /^[ \n]$/;
        next;
      }
      next unless $in && index(lc $l, $val) == 0;
      my $rest = substr($l, length $val);
      exit 3 unless $rest =~ /^"((?:[^"\\]|\\.)*)"\s*$/;
      (my $d = $1) =~ s/\\(.)/$1/g;
      print $d; exit 0;
    }
    exit 1;
  ' < "$PFX/user.reg"
}
signin_present() {
  [ "$(reg_get "$WV_VER_KEY" "$WV_VER_NAME")" = "$WV_VER_DATA" ] \
    && [ "$(reg_get "$WV_ARG_KEY" "$WV_ARG_NAME")" = "$WV_ARG_DATA" ]
}
# What one value was before the first install: "absent", or "value:<data>".
signin_before() {
  local data rc=0
  data="$(reg_get "$1" "$2")" || rc=$?
  case "$rc" in
    0) printf 'value:%s\n' "$data" ;;
    1) echo absent ;;
    *) return 1 ;;
  esac
}
signin_install() {
  local ver arg
  if [ ! -f "$SIGNIN_STATE" ]; then
    ver="$(signin_before "$WV_VER_KEY" "$WV_VER_NAME")" \
      && arg="$(signin_before "$WV_ARG_KEY" "$WV_ARG_NAME")" || {
      echo "error: a WebView2 sign-in value in user.reg is not a plain string; it was not touched." >&2
      return 1
    }
    # In a NotProton prefix a value that is already ours, with no record of an earlier install,
    # is one the fix's DLL wrote at a start (a fix laid down ahead, or installed by the row
    # before): recorded as absent, so --restore takes it out instead of putting it back as the
    # player's own. Elsewhere the DLL is never loaded, so such a value was set by hand and is
    # recorded as it is.
    if fh5_dll_may_write; then
      [ "$ver" != "value:$WV_VER_DATA" ] || ver=absent
      [ "$arg" != "value:$WV_ARG_DATA" ] || arg=absent
    fi
    { echo "version-before=$ver"; echo "arguments-before=$arg"; } > "$SIGNIN_STATE.mgf-new"
    mv -f "$SIGNIN_STATE.mgf-new" "$SIGNIN_STATE"
  fi
  user_reg_edit "$PFX" set "$WV_VER_KEY" "$WV_VER_NAME" "$WV_VER_DATA" \
    && user_reg_edit "$PFX" set "$WV_ARG_KEY" "$WV_ARG_NAME" "$WV_ARG_DATA"
}
# Puts back what the first install found, but only where the value is still ours.
signin_restore_one() {  # key name ours before-label
  local before
  before="$(/usr/bin/sed -n "s/^$4-before=//p" "$SIGNIN_STATE" | head -1)"
  [ "$(reg_get "$1" "$2")" = "$3" ] || return 0
  case "$before" in
    value:*) user_reg_edit "$PFX" set "$1" "$2" "${before#value:}" ;;
    *) user_reg_edit "$PFX" delete "$1" "$2" ;;
  esac
}
signin_restore() {
  # No record: no install of the installer's wrote them, but in a NotProton prefix the DLL may
  # have, at a start (a fix laid down ahead). There a value whose data is ours goes and any other
  # value is left alone; elsewhere nothing is touched, as nothing of the fix's wrote them.
  if [ ! -f "$SIGNIN_STATE" ]; then
    fh5_dll_may_write || return 0
    [ "$(reg_get "$WV_VER_KEY" "$WV_VER_NAME")" != "$WV_VER_DATA" ] || user_reg_edit "$PFX" delete "$WV_VER_KEY" "$WV_VER_NAME" || return 1
    [ "$(reg_get "$WV_ARG_KEY" "$WV_ARG_NAME")" != "$WV_ARG_DATA" ] || user_reg_edit "$PFX" delete "$WV_ARG_KEY" "$WV_ARG_NAME" || return 1
    return 0
  fi
  signin_restore_one "$WV_VER_KEY" "$WV_VER_NAME" "$WV_VER_DATA" version \
    && signin_restore_one "$WV_ARG_KEY" "$WV_ARG_NAME" "$WV_ARG_DATA" arguments \
    && rm -f "$SIGNIN_STATE"
}
pair_ok() {
  local root="$1" backend="$2"
  is_alias "$root/lib/wine/x86_64-windows/apd12.dll" \
    && [ -L "$root/lib/wine/x86_64-unix/apd12.so" ] \
    && [ "$(readlink "$root/lib/wine/x86_64-unix/apd12.so")" = "../../$backend/wine/x86_64-unix/d3d12.so" ] \
    && [ -e "$root/lib/wine/x86_64-unix/apd12.so" ]
}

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

net_status() {
  MGVF_CX="$RUNNER" MGVF_BOTTLE="$PFX" MGVF_STATUS_ONLY=1 \
    "$NET_INSTALLER" "$GAME" --status 2>/dev/null | tail -1
}

d3d_parts() {
  local pieces=0 total=5
  is_proxy "$LIVE" && pieces=$((pieces + 1))
  is_alias "$P_ALIAS" && pieces=$((pieces + 1))
  pair_ok "$RUNNER" "$BACKEND" && copies_ok && pieces=$((pieces + 1))
  override_present && pieces=$((pieces + 1)) || true
  signin_present && pieces=$((pieces + 1)) || true
  if [ -n "$CLONE" ]; then
    total=6
    pair_ok "$CLONE" "$CLONE_BACKEND" && pieces=$((pieces + 1))
  fi
  printf '%s %s\n' "$pieces" "$total"
}

# What of the prefix's way is in this prefix and the game's folder: the proxy, the prefix's
# carrier, the override and the network fix. Not the runner's carrier, which Forza Horizon 6
# may own, nor the WebView2 values, which both ways keep.
own_here() {
  local n=0 net
  is_ours "$LIVE" && n=$((n + 1))
  is_alias "$P_ALIAS" && n=$((n + 1))
  override_present && n=$((n + 1)) || true
  net="$(net_status || true)"
  case "$net" in installed|half) n=$((n + 1)) ;; esac
  echo "$n"
}

status() {
  local pieces total net row
  # Whether the fix can go in by NotProton's row here, for the app's choice of way.
  if fh5_plugin_can; then echo "plugin: yes"; else echo "plugin: no: $GFR_WHY"; fi
  gfr_say_tool
  if fh5_plugin_here; then
    echo "looking at $PFX and NotProton's plugins folder"
    if [ "$(own_here)" -gt 0 ]; then
      echo "Why: the fix is in place both ways, in the prefix and in NotProton's plugins folder" >&2
      echo half; return
    fi
    echo "way: plugin"
    fh5_rows_plugin
    row="$(gfr_status)"
    fh5_rows_folder
    if { [ "$row" = installed ] || [ "$row" = outdated ]; } && signin_present; then echo "$row"
    elif [ "$row" = installed ] || [ "$row" = outdated ]; then
      echo "Why: the WebView2 values the Xbox sign-in page needs are not in the prefix yet: the fix's DLL writes them at the game's next start with the Game fix row on" >&2
      echo half
    else echo half; fi
    return
  fi
  read -r pieces total < <(d3d_parts)
  net="$(net_status || true)"
  echo "looking at $PFX and $RUNNER"
  [ "$pieces" -eq 0 ] && [ "${net:-absent}" = absent ] || echo "way: folder"
  if [ "$pieces" -eq "$total" ] && [ "$net" = installed ] && [ "$ROWS_NO_HOST" = 1 ]; then
    echo "Why: everything else is in place, but $FH5_NO_HOST_WHY" >&2
    echo half
  elif [ "$pieces" -eq "$total" ] && [ "$net" = installed ] && rows_ok; then
    echo installed
  elif [ "$pieces" -eq "$total" ] && [ "$net" = installed ]; then
    echo "Why: NotProton's Xbox Live sign in row is not in place, or was never switched on" >&2
    echo half
  elif [ "$pieces" -gt 0 ] || [ "$net" = installed ] || [ "$net" = half ]; then
    echo "Why: $pieces of $total D3D parts are in place; network fix is ${net:-absent}" >&2
    echo half
  else
    echo absent
  fi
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
  local next="$WORK/owners" made_dll=0 made_so=0
  /usr/bin/grep -vF "owner=$PFX" "$OWNERS" > "$next" || true
  if /usr/bin/grep -q '^owner=' "$next"; then mv -f "$next" "$OWNERS"; return 0; fi
  /usr/bin/grep -q '^created-dll=1$' "$next" && made_dll=1 || true
  /usr/bin/grep -q '^created-so=1$' "$next" && made_so=1 || true
  if [ "$made_dll" = 1 ] && is_alias "$R_ALIAS"; then rm -f "$R_ALIAS"; fi
  if [ "$made_so" = 1 ] && [ -L "$U_ALIAS" ] && [ "$(readlink "$U_ALIAS")" = "$U_TARGET" ]; then rm -f "$U_ALIAS"; fi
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

# The prefix's way out of the game's folder, the prefix and the runner: the network fix, the
# proxy, its carrier and override. Each line does nothing where its piece is not in place.
# The WebView2 values stay: both ways use them.
folder_out() {
  local rc=0
  MGVF_CX="$RUNNER" MGVF_BOTTLE="$PFX" "$NET_INSTALLER" "$GAME" --restore || rc=$?
  if is_ours "$LIVE"; then
    if [ -f "$KEPT" ] && ! is_ours "$KEPT"; then mv -f "$KEPT" "$LIVE"
    else rm -f "$LIVE" "$KEPT"; fi
  else
    [ ! -f "$LIVE" ] || echo "the game's d3d12.dll is not ours; it stays"
  fi
  if is_ours "$KEPT"; then rm -f "$KEPT"; fi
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
  return "$rc"
}

# D3DMetal reads the GPU identity with the native getenv, inside D3DMetal.framework,
# so no registry value reaches it: it has to come from the launch environment.
say_identity() {
  if [ -f "$(dirname "$PFX")/notproton-build" ]; then
    echo "For NotProton, keep these Steam launch variables until MacGameFix can set them per game:"
    echo "  NOTPROTON_ENV_D3DM_VENDOR_ID=4318 NOTPROTON_ENV_D3DM_DEVICE_ID=10118"
    echo "  NOTPROTON_ENV_D3DM_DEVICE_DESCRIPTION=\"NVIDIA GeForce RTX 4070\""
  else
    echo "Keep these environment variables on the CrossOver bottle:"
    echo "  D3DM_VENDOR_ID=4318 D3DM_DEVICE_ID=10118"
    echo "  D3DM_DEVICE_DESCRIPTION=\"NVIDIA GeForce RTX 4070\""
  fi
}

case "$MODE" in
  --status) status; exit 0 ;;
  --restore)
    stopped || exit 1
    net_rc=0
    # By the row: the DLL's folder, the game's rows and their switches.
    if fh5_plugin_here; then
      fh5_rows_plugin
      gfr_restore || exit 1
      fh5_rows_folder
    fi
    folder_out || net_rc=$?
    signin_restore || echo "the WebView2 sign-in values could not be put back; .mgf-fh5-signin in the prefix says what they were" >&2
    if [ "$ROWS_KNOWN" = 1 ] && { [ -f "$NP_CONF" ] || [ -f "$NP_SWITCHED" ] || [ -f "$NP_JOURNAL" ]; }; then
      np_plugins_restore || net_rc=1
    fi
    echo "restored the game's D3D12 path and the FH5 network fix"
    [ "$net_rc" = 0 ] || exit "$net_rc"
    echo restored
    exit 0 ;;
  --install|install) ;;
  *) usage ;;
esac

case "$WAY" in --plugin) WAY=plugin ;; --folder) WAY=folder ;; "") WAY="${MGVF_FIX_WAY:-}" ;; *) echo "error: unknown option $WAY" >&2; exit 1 ;; esac
case "$WAY" in plugin|folder|"") ;; *) echo "error: MGVF_FIX_WAY is plugin or folder" >&2; exit 1 ;; esac
# With no way named the one in place is kept: the agent installs again after a new catalog,
# and must not move the fix from one way to the other.
if [ -z "$WAY" ]; then if fh5_plugin_here; then WAY=plugin; else WAY=folder; fi; fi

stopped || exit 1

if [ "$WAY" = plugin ]; then
  fh5_plugin_can || { echo "error: the fix cannot be loaded by NotProton here: $GFR_WHY." >&2
                      echo "       Nothing was changed. With --folder it goes into the prefix." >&2; exit 1; }
  fh5_rows_plugin
  np_plugins_preflight || exit 1
  # What the prefix's way left goes first, or the fix would be in the game twice; then the
  # DLL and the rows, and the WebView2 values.
  folder_out || { echo "error: the fix in the prefix could not be taken out; install again" >&2; exit 1; }
  gfr_install || exit 1
  signin_install || {
    echo "error: the fix is in NotProton's plugins folder, but the Xbox sign-in values could not be written" >&2
    exit 1
  }
  echo "installed Forza Horizon 5's fixes in NotProton's plugins folder, and the Xbox sign-in values"
  echo "  NotProton puts them into the game at each start; switch them in the game's Compatibility page"
  say_identity
  echo installed
  exit 0
fi

exports_ok || exit 1
# Into the prefix: the row's way goes first, or the fix would be in the game twice.
if fh5_plugin_here; then
  fh5_rows_plugin
  gfr_restore || exit 1
  fh5_rows_folder
fi
if [ "$ROWS_ON" = 1 ]; then np_plugins_preflight || exit 1; fi

# Refuse ambiguous files before changing anything.
# A kept "original" that is a build of this fix's own DLL holds no original: the game ships no
# d3d12.dll of its own (as install-fh6-fix.sh).
if is_ours "$KEPT"; then
  rm -f "$KEPT"
  echo "the kept game d3d12.dll was this fix's own DLL, not an original; it was removed"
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

signin_install || {
  echo "error: files are in place, but the Xbox sign-in values could not be written" >&2
  exit 1
}
user_reg_edit "$PFX" set "$KEY" "$VALUE" native || {
  echo "error: files are in place, but the Forza-only d3d12 override could not be written" >&2
  exit 1
}

is_proxy "$LIVE" && is_alias "$P_ALIAS" && pair_ok "$RUNNER" "$BACKEND" && copies_ok && override_present && signin_present || {
  echo "error: the D3D installation did not verify; --status reports the missing part" >&2
  exit 1
}
if [ -n "$CLONE" ]; then pair_ok "$CLONE" "$CLONE_BACKEND" || exit 1; fi

# Online play is a separate mechanism but one MacGameFix action installs both.
MGVF_CX="$RUNNER" MGVF_BOTTLE="$PFX" "$NET_INSTALLER" "$GAME" --install || {
  echo "error: the D3D fix is installed, but the Xbox UDP helper failed." >&2
  echo "       Run this installer again after correcting the reported network-fix issue." >&2
  exit 1
}

if [ "$ROWS_ON" = 1 ]; then
  np_plugins_install || {
    echo "error: the fixes are installed, but NotProton's Xbox Live sign in row could not be written." >&2
    exit 1
  }
fi

echo "installed the source-built FH5 D3DMetal and Xbox UDP fixes, and the Xbox sign-in values"
[ "$ROWS_NO_HOST" = 1 ] && echo "note: not complete: $FH5_NO_HOST_WHY."
say_identity
echo installed
