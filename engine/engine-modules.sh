#!/bin/bash
# Puts the Wine modules into one CrossOver, or takes them out.
#
#   engine-modules.sh <CrossOver folder> --status    installed, outdated, half, absent or nomodules
#                                                    ("leaving" on the line before "outdated" when
#                                                    an update only takes the modules out; "left"
#                                                    on a line before the state when files of
#                                                    ours from an earlier install are in it that
#                                                    nothing here puts in any more)
#   engine-modules.sh <CrossOver folder>             install
#   engine-modules.sh <CrossOver folder> --restore   put CrossOver's own files back
#   engine-modules.sh <CrossOver folder> --retire    only put back what this build retired (LEAVE)
#   ... --part=controls|rosetta                      the same for one improvement only
#
# The modules are two improvements, each installed and removed on its own:
#   controls  the DualSense's haptics, triggers, Bluetooth and XInput: every module but ntdll.so
#             (a NotProton runner of 41303 keeps CodeWeavers', and the DualSense controllers
#             row does this in memory for a game; one of 26.3 keeps CodeWeavers' too, and the
#             controls are not made for it: see LEAVE below)
#   rosetta   Rosetta's CPU for copy protection: ntdll.so, which also carries the
#             timer thread's fix (0021), on the FEX side too where a build has one; and
#             where a build carries them, kernelbase.dll, user32.dll and win32u.so, which
#             2XKO's copy protection and the Riot Client need (wine-11.21's 0033-0035),
#             dwrite.dll and directmanipulation.dll, with which a program built on
#             GPUI finds its fonts and opens its window (0039 and 0040), and kernel32.dll,
#             which forwards to kernelbase.dll the function EA SPORTS FC 27's activation
#             looks up (0041); and on 41073's Intel side ntdll.dll. It no longer goes into a
#             CrossOver app (the user, 2026-12-06), and from 2026-12-08 the catalog ships none of
#             it for 41303: a NotProton runner of 41303 keeps NotProton's own ntdll.dll and
#             CodeWeavers' other files (see LEAVE below), and the few files of it that ship
#             are a NotProton fix's payload (app/bundle-engine.py). It still goes into
#             NotProton's runner of 41073, for Forza Horizon 6 (fixes/fh6-runtime.sh).
# Without --part every improvement the build carries is meant, as before there were two.
# An improvement is in when the list in the backup folder names one of its modules. One
# that was never installed, or was taken out with --part, is absent whatever the other is.
#
# <CrossOver folder> is the folder that holds lib/wine: a NotProton runner's
#   ~/Library/Application Support/notproton/runners/crossover-<build>[-fex]/CrossOver
# or a CrossOver app's
#   <app>/Contents/SharedSupport/CrossOver
#
# The modules sit beside this script, flat, as engine-<build>-<dir>-<file>
# (engine-27.0.0.41303-x86_64-unix-winecoreaudio.so), and engine-modules.json says which
# builds there are and which Wine each was built from. A build is installed only into a
# CrossOver of that exact build running that Wine; both sides, Intel (x86_64) and FEX
# (aarch64), where the CrossOver has the side and the build carries it. Of the CrossOver
# apps only the latest CrossOver Preview's gets them (the user, 2026-12-08): a build kept for
# its NotProton runner alone says "appSupport": "none" there, and the stable CrossOver has no
# build in it any more.
#
# CrossOver's own files are kept under $MGVF_ENGINE_BACKUP/<runner, or app and build>,
# with a list of what was put in their place; a file kept there is never replaced, since
# the folder is one CrossOver build and its own files do not change. Nothing is changed
# while a Wine of that
# CrossOver runs. A CrossOver app is signed again (ad hoc) after a change, since changing
# files inside it breaks CodeWeavers' signature.
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-or-later
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="${1:-}"; MODE=install; PART=all
[ $# -gt 0 ] && shift
for arg in "$@"; do
  case "$arg" in
    --part=controls|--part=rosetta) PART="${arg#--part=}" ;;
    --part=*) printf 'Unknown improvement: %s\n' "${arg#--part=}"; exit 2 ;;
    *) MODE="$arg" ;;
  esac
done
ROOT="${ROOT%/}"
# Which improvement a module belongs to.
part_of() { case "${1##*/}" in ntdll.so|ntdll.dll|kernelbase.dll|kernel32.dll|user32.dll|win32u.so|dwrite.dll|directmanipulation.dll) echo rosetta ;; *) echo controls ;; esac; }
in_part() { [ "$PART" = all ] || [ "$(part_of "$1")" = "$PART" ]; }
BACKUPS="${MGVF_ENGINE_BACKUP:-$HOME/Library/Application Support/MacGameFix/engine-backup}"
LIB="$ROOT/lib/wine"
MANIFEST="$HERE/engine-modules.json"

say() { printf '%s\n' "$*"; }
[ -n "$ROOT" ] || { sed -n '4,6p' "$0"; exit 2; }
[ -f "$LIB/x86_64-unix/ntdll.so" ] || { say "No CrossOver Wine at $ROOT."; exit 1; }

APP=""
case "$ROOT" in
  */runners/crossover-*/CrossOver)
    KEY="$(basename "$(dirname "$ROOT")")"
    BUILD="${KEY#crossover-}"; BUILD="${BUILD%%-*}" ;;
  */Contents/SharedSupport/CrossOver)
    APP="${ROOT%/Contents/SharedSupport/CrossOver}"
    BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist" 2>/dev/null)"
    KEY="$(basename "$APP")-$BUILD" ;;
  *) say "Not a NotProton runner or a CrossOver app: $ROOT"; exit 1 ;;
esac
SAVE="$BACKUPS/$KEY"

# Which Wine this build's modules were built from, and whether a CrossOver app of it gets them
# ("appSupport", "none" for an older Preview kept for its NotProton runner), from engine-modules.json;
# and the builds it maintains, to tell a build older than those from a newer one.
WINE=""; APPS=""; MAINT=""; i=0
while b="$(plutil -extract "builds.$i.build" raw -o - "$MANIFEST" 2>/dev/null)"; do
  [ "$(plutil -extract "builds.$i.support" raw -o - "$MANIFEST" 2>/dev/null)" = kept ] || MAINT="$MAINT $b"
  [ "$b" = "$BUILD" ] && {
    WINE="$(plutil -extract "builds.$i.wine" raw -o - "$MANIFEST")"
    APPS="$(plutil -extract "builds.$i.appSupport" raw -o - "$MANIFEST" 2>/dev/null)"; }
  i=$((i + 1))
done
HAVE="$(LC_ALL=C grep -a -o -m1 -E 'wine-[0-9]+\.[0-9]+' "$LIB/x86_64-unix/ntdll.so")"
# Whether this build is older than every build the catalog maintains: dotted numbers compared one by one.
vless() {
  local IFS=. a b n
  a=($1); b=($2)
  for n in 0 1 2 3; do
    [ "${a[$n]:-0}" -lt "${b[$n]:-0}" ] && return 0
    [ "${a[$n]:-0}" -gt "${b[$n]:-0}" ] && return 1
  done
  return 1
}
older() {
  local m
  [ -n "$MAINT" ] || return 1
  for m in $MAINT; do vless "$BUILD" "$m" || return 1; done
  return 0
}
XINPUT_DLLS="xinput1_1.dll xinput1_2.dll xinput1_3.dll xinput1_4.dll xinput9_1_0.dll xinputuap.dll"
# NotProton's runner for CrossOver Preview 41428 (2026-12-12) leaves the same files as 41303's, both
# sides: what they carried comes from the same rows there (fixes/build-engine.sh and
# fixes/check-controls-runners.sh passed on that runner, both sides), FH6's chain from its proxy
# (exception_chain.h knows 41428's ntdll.dll), and F1 25's and RDR2's windows from their variants.
# 41531's (NotProton 1.3.3, 2026-12-24) changes the same files of CodeWeavers' as 41428's, and the
# same checks passed on it, so it leaves the same.
LEAVE=""
if [ -z "$APP" ]; then case "$BUILD" in 27.0.0.41303|27.0.0.41428|27.0.0.41531|26.3.0.39832)
  LEAVE="x86_64-windows/ntdll.dll x86_64-unix/ntdll.so x86_64-windows/kernel32.dll x86_64-windows/kernelbase.dll x86_64-windows/user32.dll x86_64-unix/win32u.so x86_64-windows/dwrite.dll x86_64-windows/directmanipulation.dll"
  LEAVE="$LEAVE x86_64-unix/winebus.so x86_64-unix/winecoreaudio.so x86_64-windows/winebus.sys x86_64-windows/mmdevapi.dll x86_64-windows/hidclass.sys x86_64-windows/setupapi.dll x86_64-windows/xaudio2_9.dll $(for x in $XINPUT_DLLS; do printf 'x86_64-windows/%s ' "$x"; done)" ;; esac
  case "$BUILD" in 27.0.0.41303|27.0.0.41428|27.0.0.41531)
  LEAVE="$LEAVE aarch64-unix/ntdll.so aarch64-windows/kernel32.dll aarch64-windows/kernelbase.dll aarch64-windows/user32.dll aarch64-unix/win32u.so aarch64-windows/dwrite.dll aarch64-windows/directmanipulation.dll"
  LEAVE="$LEAVE aarch64-unix/winebus.so aarch64-unix/winecoreaudio.so aarch64-windows/winebus.sys aarch64-windows/mmdevapi.dll aarch64-windows/hidclass.sys aarch64-windows/setupapi.dll aarch64-windows/xaudio2_9.dll $(for x in $XINPUT_DLLS; do printf 'aarch64-windows/%s ' "$x"; done)" ;; esac; fi
leaves() { case " $LEAVE " in *" $1 "*) return 0 ;; esac; return 1; }
# Why nothing goes into this CrossOver, if nothing does. MacGameFix keeps up one CrossOver app, the
# latest CrossOver Preview (the user, 2026-12-08): an app of an older Preview, or of the stable
# CrossOver, is told so, not that modules are coming. What an earlier install put in it stays until
# --restore takes it out (--status says "left"): nothing is taken out of a CrossOver app unasked.
# NotProton's runner for 26.3 is the exception: the catalog has no modules for 26.3 any more, but
# what LEAVE names still goes back to CodeWeavers' there with the next install or --retire, as it
# did from 2026-12-07 (RETIRE_ONLY), so the agent still takes an earlier install's controls out.
NOMODS=""; RETIRE_ONLY=0
preview() { grep -q '^"BuildTag" = "cxpreview-' "$ROOT/etc/CrossOver.conf" 2>/dev/null; }
UPDATE_PREVIEW="Update CrossOver Preview to keep using MacGameFix with CrossOver."
if [ -n "$APP" ] && [ "$APPS" = none ]; then
  NOMODS="MacGameFix no longer keeps up CrossOver $BUILD: it keeps up the latest CrossOver Preview alone. $UPDATE_PREVIEW"
elif [ -z "$WINE" ] && [ -n "$APP" ] && ! preview; then
  NOMODS="MacGameFix no longer keeps up the stable CrossOver ($BUILD): it keeps up CrossOver Preview alone. Install CrossOver Preview to keep using MacGameFix with CrossOver."
elif [ -z "$WINE" ] && [ -n "$APP" ] && older; then
  NOMODS="MacGameFix no longer keeps up CrossOver $BUILD: it keeps up the latest CrossOver Preview alone. $UPDATE_PREVIEW"
elif [ -z "$WINE" ] && [ -z "$APP" ] && [ -n "$LEAVE" ]; then
  RETIRE_ONLY=1
elif [ -z "$WINE" ] && older; then
  NOMODS="MacGameFix has no modules for CrossOver $BUILD any more."
elif [ -z "$WINE" ]; then
  NOMODS="There are no modules for CrossOver $BUILD yet."
elif [ "$HAVE" != "wine-$WINE" ]; then
  NOMODS="The modules for CrossOver $BUILD are for Wine $WINE; this one runs $HAVE."
fi
if [ -n "$NOMODS" ]; then
  say "$NOMODS"
  case "$MODE" in --status|--restore) ;; *) exit 1 ;; esac
fi

src() { printf '%s/engine-%s-%s' "$HERE" "$BUILD" "$(printf '%s' "$1" | tr / -)"; }
FILES=""
for side in x86_64 aarch64; do
  [ -z "$NOMODS" ] && [ "$RETIRE_ONLY" = 0 ] || break
  [ -d "$LIB/$side-unix" ] || continue
  if [ -f "$(src "$side-unix/winecoreaudio.so")" ]; then
    FILES="$FILES $side-windows/winebus.sys $side-windows/mmdevapi.dll $side-unix/winecoreaudio.so"
    # winebus.so (the Bluetooth DualSense), hidclass.sys and xinput (XInput),
    # then setupapi.dll and xaudio2_9.dll, and ntdll.so (Rosetta's CPU fidelity on the
    # Intel side, the timer fix on both) with, on 41073's Intel side, its ntdll.dll,
    # came later; a build may not carry them.
    # kernelbase.dll, user32.dll and win32u.so (2XKO) came with 41303's 0033-0035,
    # dwrite.dll and directmanipulation.dll (a GPUI program's fonts and window) with 0039-0040,
    # and kernel32.dll (its forward to kernelbase.dll's FindPackagesByPackageFamily) with 0041.
    for f in $side-unix/winebus.so $side-unix/ntdll.so $side-windows/ntdll.dll $side-windows/hidclass.sys $side-windows/setupapi.dll $side-windows/xaudio2_9.dll $XINPUT_DLLS \
             $side-windows/kernelbase.dll $side-windows/kernel32.dll $side-windows/user32.dll $side-unix/win32u.so \
             $side-windows/dwrite.dll $side-windows/directmanipulation.dll; do
      case "$f" in */*) ;; *) f="$side-windows/$f" ;; esac
      [ -f "$(src "$f")" ] && FILES="$FILES $f"
    done
  elif [ "$MODE" != --restore ]; then
    say "This CrossOver has a $side side, and there are no modules for it."
  fi
done
# What a NotProton runner leaves to NotProton. From 41303 on, its own patched ntdll.dll (CodeWeavers'
# with NotProton's Steam bridge) stays: what MacGameFix's ntdll.dll brought, Forza Horizon 6's exception
# chain (0023-0025), now comes from that game's own proxy (fixes/fh6-d3d12/exception_chain.h), which
# hooks it into this ntdll.dll, and played as well as the file (2026-11-25). The Intel side's ntdll.so,
# kernel32.dll, kernelbase.dll, user32.dll and win32u.so go back to CodeWeavers' as well: what they
# carried for a game now comes to that game alone, from NotProton's Engine fixes row
# (fixes/engine/mgf-engine.c: 0017 to 0021, 0026 to 0029, 0038 and 0041), and F1 25, EA SPORTS FC 27,
# Forza Horizon 6, Phantom Blade Zero, STAR WARS: Galactic Racer and Persona 4 Golden were played on
# NotProton's ntdll with CodeWeavers' kernel32 and kernelbase (2026-11-25). Left out: 2XKO's 0032 to
# 0036, which never made that game start; 0033's win32u.so goes to Red Dead Redemption 2 alone, for the
# Rockstar Games Launcher's window, as a runner variant its fix writes. Red Dead Online's 0037 comes
# from NotProton's Red Dead Online fix row (app/notproton-plugins/plugins/tcp-noopt.c), which RDR2's
# fix switches on. dwrite.dll and
# directmanipulation.dll (0039, 0040, Swofty Launcher's window) go to F1 25 alone, as a NotProton
# runner variant its fix writes (fixes/install-f125-swofty.sh).
# 41303's FEX side leaves the same files, from 2026-11-26: its ntdll.so's 0021, 0026 and 0027 come
# from the Engine fixes row, which arms on that side too (fixes/build-engine.sh checks it there), and
# 0037 from the Red Dead Online row; the games kernel32.dll, kernelbase.dll, user32.dll, win32u.so,
# dwrite.dll and directmanipulation.dll were for play on Rosetta. 0022 (an async status store
# Apple silicon faults on, for Phantom Blade Zero) goes too: that game plays on Rosetta, and goes
# back to FEX only once FEX runs D3D12 games; then 0022 comes back for it alone, as a variant.
# A CrossOver app is never given LEAVE: it keeps the controls, and Rosetta's no longer goes into one
# (not_for_app below). In a runner, one put in before is retired: the kept file goes back, while
# ours is still there.
# NotProton's runner for CrossOver 26.3 leaves the same modules (26.3 has no ntdll.dll of ours):
# from 2026-11-26 the modules that change Wine for a game go into the CrossOver 26.3 app alone, and
# a NotProton runner gets a game's fixes in memory, from NotProton's rows, where a row supports
# that runner (the Engine fixes row is for 41303's Rosetta tool only, so far). Its ntdll.so of
# 0017-0020, which earlier modules put in, goes back to CodeWeavers'. Its controls stayed until
# 2026-12-07 (see below).
# 41303's Intel side leaves the controls too, from 2026-11-27: all thirteen modules (winebus.so,
# winecoreaudio.so, winebus.sys, mmdevapi.dll, hidclass.sys, setupapi.dll, xaudio2_9.dll and the six
# xinput DLLs). What they did comes to a game from NotProton's DualSense controllers row
# (fixes/controls, mgf-controls.dylib), in memory, on CodeWeavers' files. A game whose row is off
# has CodeWeavers' controls and nothing of ours. Played on CodeWeavers' thirteen files with the
# row on, 2026-11-27: Marvel's Spider-Man 2 over Bluetooth (haptics), Crysis 3 Remastered (XInput),
# Crash Bandicoot 4 (DualShock 4 mode).
# 41303's FEX side leaves its thirteen controls as well: the row is offered on the FEX tool too
# (app/NotProtonPlugins.swift), where the library changes CodeWeavers' arm64 files in memory and
# runs its Windows side for the game as x64 code (fixes/controls/winside.h). That needs a NotProton
# whose ntdll.dll loads plugin libraries into arm64 programs: winedevice.exe is one, and holds
# winebus and hidclass.
# NotProton's runner for 26.3 leaves its thirteen controls too, from 2026-12-07 (the user's
# decision): the controls are not made for NotProton's CrossOver 26 tool (fixes/controls-checked.json
# leaves 26 out, and Game Feel says so for a game on that tool), so the runner is no place for
# them either. The modules an earlier install put there go back to CodeWeavers' with the next
# install, and the runner then has nothing of ours. No row brings the controls to that tool: a
# game on it has CodeWeavers' controls.
# From 2026-12-08 the catalog has no modules for 26.3 at all (the user: MacGameFix keeps up CrossOver
# Preview alone). The CrossOver 26.3 app then reads nomodules, and what an earlier install left in it
# is "left" for --restore to take out. NotProton's runner for 26.3 keeps LEAVE (RETIRE_ONLY above):
# what an earlier install put there reads "leaving", and the next install or --retire puts
# CodeWeavers' files back, as before.
# (LEAVE itself is set further up, before what goes in is read: a runner of a build the catalog no
# longer has, NotProton's for 26.3, still has what LEAVE names taken out.)
# Rosetta's CPU for copy protection no longer goes into a CrossOver app (the user, 2026-12-06),
# whatever is asked: from 2026-12-08 the catalog ships none of it for the latest Preview but files a
# NotProton fix takes (app/bundle-engine.py). One an earlier install put in an app stays, "left",
# until --restore takes it out.
not_for_app() { [ -n "$APP" ] && [ "$(part_of "$1")" = rosetta ]; }
# The improvement asked for alone.
KEEP=""
for f in $FILES; do in_part "$f" && ! leaves "$f" && ! not_for_app "$f" && KEEP="$KEEP $f"; done
FILES="$KEEP"
# The modules retired here that are still ours in this CrossOver.
retired() {
  local f r
  for f in $LEAVE; do
    in_part "$f" || continue
    r="$(recorded "$f")"
    [ -n "$r" ] && [ "$(sha "$LIB/$f")" = "$r" ] && printf '%s\n' "$f"
  done
  return 0
}
sha() { shasum -a 256 "$1" 2>/dev/null | cut -d' ' -f1; }
recorded() { [ -f "$SAVE/installed.list" ] && sed -n "s|^\([0-9a-f]*\)  $1\$|\1|p" "$SAVE/installed.list"; }
# The files of this improvement an earlier install put here that are still ours, and that nothing
# here puts in or retires now: a module the catalog no longer has for this CrossOver (the stable
# CrossOver's and the older Previews' left it on 2026-12-08), or Rosetta's in a CrossOver app. They
# stay until --restore puts CrossOver's own back. With no modules for this CrossOver at all, a
# module LEAVE retires is one of them too: no install runs here to retire it.
left() {
  local h f
  [ -f "$SAVE/installed.list" ] || return 0
  while read -r h f; do
    in_part "$f" || continue
    case " $FILES " in *" $f "*) continue ;; esac
    [ -z "$NOMODS" ] && leaves "$f" && continue
    [ "$(sha "$LIB/$f")" = "$h" ] && printf '%s\n' "$f"
  done <"$SAVE/installed.list"
  return 0
}
# --status says each, then "left" on a line of its own, before the state.
say_left() {
  local l f
  l="$(left)"
  [ -n "$l" ] || return 0
  for f in $l; do say "  $f is MacGameFix's, from an earlier install; --restore puts CrossOver's own back"; done
  say left
}
# Whether the improvement a module belongs to is in: the list names one of its modules.
part_in() {
  local p h f
  p="$(part_of "$1")"
  [ -f "$SAVE/installed.list" ] || return 1
  while read -r h f; do [ "$(part_of "$f")" = "$p" ] && return 0; done <"$SAVE/installed.list"
  return 1
}

state() {
  local n=0 ours=0 old=0 f t
  for f in $FILES; do
    n=$((n + 1)); t="$(sha "$LIB/$f")"
    if [ "$t" = "$(sha "$(src "$f")")" ]; then ours=$((ours + 1))
    elif [ -n "$t" ] && [ "$t" = "$(recorded "$f")" ]; then old=$((old + 1))
    # A file newer modules add to an improvement that is in: an update. The same file
    # of an improvement that is not in is CrossOver's own, and nothing of ours.
    elif [ -n "$t" ] && [ -z "$(recorded "$f")" ] && part_in "$f"; then
      old=$((old + 1)); fi
  done
  # A retired module still in place: an update takes it out.
  for f in $(retired); do n=$((n + 1)); old=$((old + 1)); done
  if [ "$n" -gt 0 ] && [ "$ours" -eq "$n" ]; then echo installed
  elif [ "$old" -gt 0 ] && [ $((ours + old)) -eq "$n" ]; then echo outdated
  elif [ $((ours + old)) -gt 0 ]; then echo half
  else echo absent; fi
}

# --retire: a fix that needs nothing of the improvement on this build has the files it retired
# taken out, CrossOver's own back, and puts nothing in (Forza Horizon 6 on 41303's runner).
RETIRE=0
if [ "$MODE" = --retire ]; then
  [ -n "$(retired)" ] || { say "Nothing retired is left in $ROOT."; exit 0; }
  RETIRE=1; FILES=""; MODE=install
fi

if [ "$MODE" = --status ]; then
  say_left
  [ -z "$NOMODS" ] || { say nomodules; exit 0; }
  if [ -z "$FILES" ] && [ -z "$(retired)" ]; then
    # A runner LEAVE covers has nothing coming: it is left to CodeWeavers' files.
    if [ -n "$LEAVE" ]; then say "Nothing of this improvement goes into NotProton's runner for CrossOver $BUILD any more."
    else say "There is nothing of this improvement for CrossOver $BUILD yet."; fi
    say nomodules; exit 0
  fi
  # Nothing of the improvement goes into this CrossOver any more, and what an earlier install put
  # there is still in it: an update only takes that out. Said on a line of its own before the
  # state, which stays "outdated" for an app that does not know this word.
  [ -n "$FILES" ] || say leaving
  s="$(state)"
  if [ "$s" = absent ]; then
    for f in $FILES; do
      part_in "$f" && { say "Something replaced the modules since they were installed."; break; }
    done
  fi
  say "$s"; exit 0
fi

# A Wine of this CrossOver keeps its modules open; changing them under it is not safe.
if ps -axo args= | grep -F -- "$ROOT/" | grep -v -F -e "grep" -e "$0" >/dev/null; then
  say "A game or program of this CrossOver is running. Quit it first."
  exit 1
fi

refused() {
  say "macOS did not let MacGameFix change $1."
  [ -n "$APP" ] && say "Allow MacGameFix in System Settings > Privacy & Security > App Management, then try again."
  exit 1
}

# A file goes in under another name first and is renamed over the old one, so that the
# folder holding it changes too. NotProton's Game Mode (its main since d01287d) runs each
# game from a copy of the runner, and makes the copy again only when the runner's
# lib/wine folders, its loader or the 26.3 ntdll.so change: a file written over in place
# changes none of those, and the game would keep the modules it had. The file keeps the
# mode of the one it replaces.
put() {
  local from="$1" to="$2" tmp
  tmp="$(dirname "$2")/.$(basename "$2").mgvf-new"
  rm -f "$tmp" 2>/dev/null
  if cp ${3:-} "$from" "$tmp" 2>/dev/null &&
     { [ ! -e "$to" ] || chmod "$(stat -f %Lp "$to")" "$tmp"; } && mv -f "$tmp" "$to" 2>/dev/null; then
    return 0
  fi
  rm -f "$tmp" 2>/dev/null
  return 1
}

# Wine copies its PE modules into every prefix's system32 when a prefix is made or updated,
# and updates a prefix when wine.inf is newer than the prefix's .update-timestamp. Changing
# modules alone leaves each prefix with copies of the old ones. A program that reads a
# module from system32 instead of using the loaded one sees the old file: 2XKO's copy
# protection reads ntdll.dll there and refuses the one 0023 made (0031). A newer wine.inf
# has each prefix or bottle refresh its copies the next time it starts.
refresh_prefixes() {
  [ -f "$ROOT/share/wine/wine.inf" ] && touch "$ROOT/share/wine/wine.inf"
}

resign() {
  [ -n "$APP" ] || return 0
  say "Signing $(basename "$APP") again (ad hoc): CodeWeavers' signature no longer covers its files."
  codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || say "Could not sign $APP again."
  xattr -cr "$APP" 2>/dev/null
}

case "$MODE" in
install)
  [ -n "$FILES" ] || [ -n "$(retired)" ] || { say "Nothing to install for CrossOver $BUILD."; exit 1; }
  mkdir -p "$SAVE" || exit 1
  # What another improvement put in stays on the list.
  : >"$SAVE/installed.list.new"
  if [ -f "$SAVE/installed.list" ]; then
    while read -r h f; do
      case " $FILES " in *" $f "*) ;; *) leaves "$f" && in_part "$f" || printf '%s  %s\n' "$h" "$f" >>"$SAVE/installed.list.new" ;; esac
    done <"$SAVE/installed.list"
  fi
  for f in $(retired); do
    if [ -f "$SAVE/$f.absent" ]; then rm -f "$LIB/$f" 2>/dev/null || refused "$LIB/$f"
    elif [ -f "$SAVE/$f" ]; then put "$SAVE/$f" "$LIB/$f" -p || refused "$LIB/$f"
    else continue; fi
    say "  $f: CrossOver's own back, left to NotProton"
  done
  for f in $FILES; do
    t="$(sha "$LIB/$f")"; s="$(sha "$(src "$f")")"
    # The first time, a file that is neither ours nor what we last put there is
    # CrossOver's own: keep it. One CrossOver does not have at all is noted, so
    # that removing takes ours out. Once kept, CrossOver's own stays as it was:
    # what stands in its place later (an update putting it back, a development
    # build) is replaced and not kept over it.
    if [ -f "$SAVE/$f" ] || [ -f "$SAVE/$f.absent" ]; then
      [ -n "$t" ] && [ "$t" != "$s" ] && [ "$t" != "$(recorded "$f")" ] && [ "$t" != "$(sha "$SAVE/$f")" ] &&
        say "  $f was neither CrossOver's nor ours; CrossOver's own stays kept"
    elif [ -z "$t" ] && [ -z "$(recorded "$f")" ]; then
      mkdir -p "$SAVE/$(dirname "$f")" && : > "$SAVE/$f.absent" || exit 1
    elif [ "$t" != "$s" ] && [ "$t" != "$(recorded "$f")" ]; then
      mkdir -p "$SAVE/$(dirname "$f")" && cp -p "$LIB/$f" "$SAVE/$f" || exit 1
    fi
    put "$(src "$f")" "$LIB/$f" || refused "$LIB/$f"
    say "  $f"
    printf '%s  %s\n' "$s" "$f" >>"$SAVE/installed.list.new"
  done
  mv "$SAVE/installed.list.new" "$SAVE/installed.list"
  rm -f "$SAVE/off.list"      # a note older scripts kept; the list alone says what is in
  refresh_prefixes
  resign
  if [ "$RETIRE" = 1 ]; then say "Took the retired modules out of $ROOT."
  else say "Installed the modules for CrossOver $BUILD into $ROOT."; fi ;;
--restore)
  [ -d "$SAVE" ] || { say "Nothing of MacGameFix's is in $ROOT."; exit 0; }
  for f in x86_64-windows/winebus.sys x86_64-windows/mmdevapi.dll x86_64-windows/hidclass.sys \
           x86_64-unix/winecoreaudio.so x86_64-unix/winebus.so x86_64-unix/ntdll.so x86_64-windows/ntdll.dll aarch64-windows/winebus.sys \
           aarch64-windows/mmdevapi.dll aarch64-windows/hidclass.sys aarch64-unix/winecoreaudio.so \
           aarch64-unix/winebus.so aarch64-unix/ntdll.so x86_64-windows/setupapi.dll aarch64-windows/setupapi.dll \
           x86_64-windows/xaudio2_9.dll aarch64-windows/xaudio2_9.dll \
           x86_64-windows/kernelbase.dll aarch64-windows/kernelbase.dll \
           x86_64-windows/kernel32.dll aarch64-windows/kernel32.dll x86_64-windows/user32.dll \
           aarch64-windows/user32.dll x86_64-unix/win32u.so aarch64-unix/win32u.so \
           x86_64-windows/dwrite.dll aarch64-windows/dwrite.dll \
           x86_64-windows/directmanipulation.dll aarch64-windows/directmanipulation.dll \
           $(for x in $XINPUT_DLLS; do printf 'x86_64-windows/%s aarch64-windows/%s ' "$x" "$x"; done); do
    in_part "$f" || continue
    if [ -f "$SAVE/$f.absent" ]; then
      rm -f "$LIB/$f" 2>/dev/null || refused "$LIB/$f"
      say "  $f (CrossOver had none)"
      continue
    fi
    [ -f "$SAVE/$f" ] || continue
    put "$SAVE/$f" "$LIB/$f" -p || refused "$LIB/$f"
    say "  $f"
  done
  # One improvement out: its lines leave the list. The folder goes with the last of
  # them, as it went with everything before.
  if [ "$PART" != all ] && [ -f "$SAVE/installed.list" ]; then
    : >"$SAVE/installed.list.new"
    while read -r h f; do in_part "$f" || printf '%s  %s\n' "$h" "$f" >>"$SAVE/installed.list.new"; done <"$SAVE/installed.list"
    mv "$SAVE/installed.list.new" "$SAVE/installed.list"
  fi
  if [ "$PART" = all ] || [ ! -s "$SAVE/installed.list" ]; then
    rm -rf "$SAVE"
  else
    rm -f "$SAVE/off.list"
  fi
  refresh_prefixes
  resign
  say "Put CrossOver's own files back in $ROOT." ;;
*) sed -n '4,6p' "$0"; exit 2 ;;
esac
