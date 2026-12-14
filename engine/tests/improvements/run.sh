#!/bin/bash
# engine-modules.sh by improvement, offline: a fake runner and a fake catalog carrying
# both improvements (the controls' modules and ntdll.so).
#
#   /bin/bash engine/tests/improvements/run.sh
#
# SPDX-License-Identifier: GPL-3.0-or-later
set -u
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
HERE="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fails=0
check() { if eval "$1"; then printf '  ok    %s\n' "$2"; else printf '  FAIL  %s\n' "$2"; fails=$((fails + 1)); fi; }

B=27.0.0.41073
CAT="$T/catalog"; mkdir -p "$CAT"
cp "$HERE/../../engine-modules.sh" "$CAT/"
FILES="x86_64-windows/winebus.sys x86_64-windows/mmdevapi.dll x86_64-unix/winecoreaudio.so x86_64-unix/winebus.so x86_64-unix/ntdll.so"
for f in $FILES; do printf 'ours %s wine-11.17-1\n' "$f" >"$CAT/engine-$B-$(printf '%s' "$f" | tr / -)"; done
printf '{"builds": [{"build": "%s", "crossover": "Preview", "wine": "11.17", "files": {}}]}\n' "$B" >"$CAT/engine-modules.json"

R="$T/notproton/runners/crossover-$B-fex/CrossOver"
mkdir -p "$R/lib/wine/x86_64-unix" "$R/lib/wine/x86_64-windows"
for f in $FILES; do printf "CodeWeavers' %s wine-11.17-1\n" "$f" >"$R/lib/wine/$f"; done
export MGVF_ENGINE_BACKUP="$T/backup"
E() { /bin/bash "$CAT/engine-modules.sh" "$R" "$@" 2>&1; }
st() { E --status "$@" | tail -1; }
cw() { [ "$(cat "$R/lib/wine/$1")" = "CodeWeavers' $1 wine-11.17-1" ]; }
ours() { cmp -s "$R/lib/wine/$1" "$CAT/engine-$B-$(printf '%s' "$1" | tr / -)"; }

check '[ "$(st)" = absent ] && [ "$(st --part=controls)" = absent ] && [ "$(st --part=rosetta)" = absent ]' "nothing in: every improvement absent"
E >/dev/null
check '[ "$(st)" = installed ] && ours x86_64-unix/ntdll.so && ours x86_64-unix/winebus.so' "a plain install puts both in"
E --restore --part=rosetta >/dev/null
check 'cw x86_64-unix/ntdll.so && ours x86_64-windows/winebus.sys && ours x86_64-unix/winebus.so' "taking Rosetta's out puts CrossOver's ntdll.so back and leaves the controls"
check '[ "$(st --part=rosetta)" = absent ] && [ "$(st --part=controls)" = installed ]' "then Rosetta's is absent, not outdated, and the controls installed"
E --part=rosetta >/dev/null
check '[ "$(st --part=rosetta)" = installed ] && [ "$(st --part=controls)" = installed ] && ours x86_64-unix/ntdll.so' "putting Rosetta's back in keeps the controls on the list"
E --restore --part=controls >/dev/null
check 'cw x86_64-unix/winebus.so && cw x86_64-windows/mmdevapi.dll && ours x86_64-unix/ntdll.so' "taking the controls out leaves Rosetta's in"
check '[ "$(st --part=controls)" = absent ] && [ "$(st --part=rosetta)" = installed ]' "controls absent, Rosetta's installed"
E --restore --part=rosetta >/dev/null
check 'cw x86_64-unix/ntdll.so && ! [ -d "$MGVF_ENGINE_BACKUP/crossover-$B-fex" ] && [ "$(st)" = absent ]' "the last one out removes the backup folder: all CrossOver's own"
# One improvement alone, never the other (issue #50): the other is absent, not outdated,
# and nothing is said to have replaced it.
E --part=controls >/dev/null
check '[ "$(st --part=controls)" = installed ] && [ "$(st --part=rosetta)" = absent ] && cw x86_64-unix/ntdll.so' "the controls alone: Rosetta's, never installed, is absent"
check '[ "$(E --status --part=rosetta | wc -l)" -eq 1 ]' "and nothing is said to have replaced it"
check '[ "$(st)" = half ]' "both together read half: one of the two is in"
E --restore --part=controls >/dev/null
E --part=rosetta >/dev/null
check '[ "$(st --part=rosetta)" = installed ] && [ "$(st --part=controls)" = absent ] && cw x86_64-unix/winebus.so' "Rosetta's alone: the controls, never installed, are absent"
E --restore --part=rosetta >/dev/null
# Newer modules add a file to an improvement that is in: that one has an update, the
# other is still absent.
mv "$CAT/engine-$B-x86_64-unix-winebus.so" "$T/held"
E --part=controls >/dev/null
mv "$T/held" "$CAT/engine-$B-x86_64-unix-winebus.so"
check '[ "$(st --part=controls)" = outdated ] && [ "$(st --part=rosetta)" = absent ]' "a module added to the controls is an update of the controls alone"
E --part=controls >/dev/null
check '[ "$(st --part=controls)" = installed ] && ours x86_64-unix/winebus.so' "which installing again brings in"
# CrossOver's own files back over an improvement that is in: absent, and said so.
for f in $FILES; do [ "$f" = x86_64-unix/ntdll.so ] || printf "CodeWeavers' %s wine-11.17-1\n" "$f" >"$R/lib/wine/$f"; done
check '[ "$(st --part=controls)" = absent ] && E --status --part=controls | grep -q "Something replaced"' "the controls replaced from outside: absent, and it says something replaced them"
check '[ "$(E --status --part=rosetta | wc -l)" -eq 1 ]' "while nothing is said about Rosetta's"
E --part=controls >/dev/null
# The note an older script left when an improvement was taken out is not needed and goes.
echo rosetta >"$MGVF_ENGINE_BACKUP/crossover-$B-fex/off.list"
check '[ "$(st --part=rosetta)" = absent ]' "an older script's note changes nothing"
E --part=rosetta >/dev/null
check '! [ -f "$MGVF_ENGINE_BACKUP/crossover-$B-fex/off.list" ]' "and the next install removes it"
E --restore >/dev/null
check 'cw x86_64-unix/ntdll.so && cw x86_64-unix/winebus.so && ! [ -d "$MGVF_ENGINE_BACKUP/crossover-$B-fex" ]' "a plain restore takes everything out"
check '[ "$(E --part=nothing | tail -1)" = "Unknown improvement: nothing" ]' "an unknown improvement is refused"

# NotProton's Game Mode copies the runner for each game and copies it again when this
# stamp changes: runner_stamp, as NotProton's main has it in dylib/feats/compat_run.sh
# (e67dd9b). Every change of the modules must change it, on a runner whose loader is in a
# wine.app (Preview 27) and on one whose loader is not (26.3).
runner_stamp() {
  if [ -d "$wine_unix/wine.app" ]; then
    set -- "$wine_unix/wine.app/Contents" "$wine_unix/wine.app/Contents/MacOS" \
      "$wine_unix/wine.app/Contents/MacOS/wine"
  else
    set -- "$wine_unix/wine" "$wine_unix/ntdll.so"
  fi
  stat -f '%N %i %Fm' "$CX_ROOT/lib/wine" "$CX_ROOT/lib/wine"/* "$@"
}
stamp() { CX_ROOT="$R" wine_unix="$R/lib/wine/x86_64-unix" runner_stamp 2>/dev/null | shasum; }
changes() { local a; a="$(stamp)"; "$@" >/dev/null; [ "$(stamp)" != "$a" ]; }
mkdir -p "$R/lib/wine/x86_64-unix/wine.app/Contents/MacOS"
: >"$R/lib/wine/x86_64-unix/wine.app/Contents/MacOS/wine"
check 'changes E' "an install changes NotProton's stamp (a loader in a wine.app)"
for f in $FILES; do printf 'newer %s wine-11.17-1\n' "$f" >"$CAT/engine-$B-$(printf '%s' "$f" | tr / -)"; done
check 'changes E && ours x86_64-windows/winebus.sys' "so does an update of the modules"
check 'changes E --restore --part=controls && cw x86_64-windows/winebus.sys' "and taking the controls out"
check 'changes E --restore --part=rosetta && cw x86_64-unix/ntdll.so' "and taking Rosetta's out"
rm -rf "$R/lib/wine/x86_64-unix/wine.app"; : >"$R/lib/wine/x86_64-unix/wine"
check 'changes E --part=controls' "a controls install changes it on a runner whose loader is not in a wine.app"
check 'changes E --restore' "and so does a restore"
chmod 755 "$R/lib/wine/x86_64-unix/ntdll.so"
E >/dev/null
check '[ "$(stat -f %Lp "$R/lib/wine/x86_64-unix/ntdll.so")" = 755 ] && [ -z "$(find "$R/lib/wine" -name "*.mgvf-new")" ]' "a module keeps the mode of the file it replaces, and nothing is left beside it"
E --restore >/dev/null

# A runner with a FEX side, and a catalog whose ntdll.so (the timer fix) is on both sides:
# Rosetta's improvement puts both in and takes both out.
A="aarch64-windows/winebus.sys aarch64-windows/mmdevapi.dll aarch64-unix/winecoreaudio.so aarch64-unix/ntdll.so"
mkdir -p "$R/lib/wine/aarch64-unix" "$R/lib/wine/aarch64-windows"
for f in $A; do
  printf 'ours %s wine-11.17-1\n' "$f" >"$CAT/engine-$B-$(printf '%s' "$f" | tr / -)"
  printf "CodeWeavers' %s wine-11.17-1\n" "$f" >"$R/lib/wine/$f"
done
E --part=rosetta >/dev/null
check 'ours x86_64-unix/ntdll.so && ours aarch64-unix/ntdll.so && cw aarch64-unix/winecoreaudio.so' "Rosetta's improvement installs ntdll.so on both sides and nothing else"
E --restore --part=rosetta >/dev/null
check 'cw x86_64-unix/ntdll.so && cw aarch64-unix/ntdll.so && [ "$(st --part=rosetta)" = absent ]' "and taking it out puts CrossOver's ntdll.so back on both"
E >/dev/null; E --restore >/dev/null
check 'cw aarch64-unix/ntdll.so && cw aarch64-windows/winebus.sys && ! [ -d "$MGVF_ENGINE_BACKUP/crossover-$B-fex" ]' "a plain restore takes the FEX side's out too"

# dwrite.dll and directmanipulation.dll (a GPUI program's fonts and window) belong to Rosetta's
# improvement, on both sides: in with it, out with it, and no business of the controls.
W="x86_64-windows/dwrite.dll x86_64-windows/directmanipulation.dll aarch64-windows/dwrite.dll aarch64-windows/directmanipulation.dll"
for f in $W; do
  printf 'ours %s wine-11.17-1\n' "$f" >"$CAT/engine-$B-$(printf '%s' "$f" | tr / -)"
  printf "CodeWeavers' %s wine-11.17-1\n" "$f" >"$R/lib/wine/$f"
done
E --part=controls >/dev/null
check 'cw x86_64-windows/dwrite.dll && cw aarch64-windows/directmanipulation.dll && ours x86_64-windows/winebus.sys' "the controls leave dwrite.dll and directmanipulation.dll alone"
E --part=rosetta >/dev/null
check 'ours x86_64-windows/dwrite.dll && ours x86_64-windows/directmanipulation.dll && ours aarch64-windows/dwrite.dll && ours aarch64-windows/directmanipulation.dll && ours x86_64-unix/ntdll.so' "Rosetta's improvement installs them on both sides, with ntdll.so"
check '[ "$(st)" = installed ]' "and with both improvements in, everything reads installed"
E --restore --part=rosetta >/dev/null
check 'cw x86_64-windows/dwrite.dll && cw aarch64-windows/directmanipulation.dll && ours x86_64-windows/winebus.sys && [ "$(st --part=rosetta)" = absent ]' "taking Rosetta's out puts CrossOver's two back and leaves the controls"
E --restore >/dev/null
check '! [ -d "$MGVF_ENGINE_BACKUP/crossover-$B-fex" ]' "and a plain restore leaves nothing behind"

# kernel32.dll (its forward to kernelbase.dll's FindPackagesByPackageFamily) belongs to
# Rosetta's improvement with kernelbase.dll, on both sides. It joined modules that were
# already installed: an install made before it has CrossOver's own, which is an update of
# Rosetta's improvement, is kept when ours goes in and is put back when ours comes out.
KB="x86_64-windows/kernelbase.dll aarch64-windows/kernelbase.dll"
K32="x86_64-windows/kernel32.dll aarch64-windows/kernel32.dll"
for f in $KB $K32; do printf "CodeWeavers' %s wine-11.17-1\n" "$f" >"$R/lib/wine/$f"; done
for f in $KB; do printf 'ours %s wine-11.17-1\n' "$f" >"$CAT/engine-$B-$(printf '%s' "$f" | tr / -)"; done
kept() { [ "$(cat "$MGVF_ENGINE_BACKUP/crossover-$B-fex/$1" 2>/dev/null)" = "CodeWeavers' $1 wine-11.17-1" ]; }
E >/dev/null
check 'ours x86_64-windows/kernelbase.dll && cw x86_64-windows/kernel32.dll && cw aarch64-windows/kernel32.dll && [ "$(st)" = installed ]' "modules without kernel32.dll leave CrossOver's in place and read installed"
for f in $K32; do printf 'ours %s wine-11.17-1\n' "$f" >"$CAT/engine-$B-$(printf '%s' "$f" | tr / -)"; done
check '[ "$(st --part=rosetta)" = outdated ] && [ "$(st --part=controls)" = installed ] && [ "$(st)" = outdated ]' "kernel32.dll added to the modules is an update of Rosetta's improvement alone"
E --part=controls >/dev/null
check 'cw x86_64-windows/kernel32.dll && cw aarch64-windows/kernel32.dll && [ "$(st --part=rosetta)" = outdated ]' "the controls leave kernel32.dll alone"
E --part=rosetta >/dev/null
check 'ours x86_64-windows/kernel32.dll && ours aarch64-windows/kernel32.dll && ours x86_64-windows/kernelbase.dll && ours aarch64-windows/kernelbase.dll && [ "$(st)" = installed ]' "installing Rosetta's again brings it in on both sides, beside kernelbase.dll"
check 'kept x86_64-windows/kernel32.dll && kept aarch64-windows/kernel32.dll && kept x86_64-windows/kernelbase.dll' "with CrossOver's own kernel32.dll kept beside its kernelbase.dll"
E --restore --part=rosetta >/dev/null
check 'cw x86_64-windows/kernel32.dll && cw aarch64-windows/kernel32.dll && cw x86_64-windows/kernelbase.dll && ours x86_64-windows/winebus.sys && [ "$(st --part=rosetta)" = absent ]' "taking Rosetta's out puts CrossOver's kernel32.dll and kernelbase.dll back and leaves the controls"
E --restore >/dev/null
check 'cw x86_64-windows/kernel32.dll && ! [ -d "$MGVF_ENGINE_BACKUP/crossover-$B-fex" ]' "and a plain restore leaves nothing behind"

# 41303: a NotProton runner leaves its Intel side's ntdll.dll to NotProton and its ntdll.so to
# CodeWeavers (what they carried for a game comes from NotProton's Engine fixes row now); a
# CrossOver app keeps both. Ones the modules put in before are retired: the kept files come back
# from the backup, and the improvement reads outdated until an install does it.
B3=27.0.0.41303
F3="x86_64-unix/ntdll.so x86_64-windows/ntdll.dll x86_64-windows/dwrite.dll x86_64-unix/winecoreaudio.so"
for f in $F3; do printf 'ours %s wine-11.21\n' "$f" >"$CAT/engine-$B3-$(printf '%s' "$f" | tr / -)"; done
printf '{"builds": [{"build": "%s", "crossover": "Preview", "wine": "11.21", "files": {}}]}\n' "$B3" >"$CAT/engine-modules.json"
R3="$T/notproton/runners/crossover-$B3-fex/CrossOver"; A3="$T/CrossOver Preview.app"; X3="$A3/Contents/SharedSupport/CrossOver"
mkdir -p "$R3/lib/wine/x86_64-unix" "$R3/lib/wine/x86_64-windows" "$X3/lib/wine/x86_64-unix" "$X3/lib/wine/x86_64-windows" "$A3/Contents"
for root in "$R3" "$X3"; do for f in x86_64-unix/ntdll.so x86_64-windows/dwrite.dll x86_64-unix/winecoreaudio.so; do printf "CodeWeavers' %s wine-11.21\n" "$f" >"$root/lib/wine/$f"; done; done
printf "NotProton's x86_64-windows/ntdll.dll\n" >"$R3/lib/wine/x86_64-windows/ntdll.dll"
printf "CodeWeavers' x86_64-windows/ntdll.dll\n" >"$X3/lib/wine/x86_64-windows/ntdll.dll"
/usr/libexec/PlistBuddy -c "Add :CFBundleVersion string $B3" "$A3/Contents/Info.plist" >/dev/null
E3() { /bin/bash "$CAT/engine-modules.sh" "$1" "${@:2}" 2>&1; }
st3() { E3 "$@" --status | tail -1; }
ours3() { cmp -s "$1/lib/wine/$2" "$CAT/engine-$B3-$(printf '%s' "$2" | tr / -)"; }
cwso3() { [ "$(cat "$1/lib/wine/x86_64-unix/ntdll.so")" = "CodeWeavers' x86_64-unix/ntdll.so wine-11.21" ]; }
npdll3() { [ "$(cat "$R3/lib/wine/x86_64-windows/ntdll.dll")" = "NotProton's x86_64-windows/ntdll.dll" ]; }
cwdw3() { [ "$(cat "$1/lib/wine/x86_64-windows/dwrite.dll")" = "CodeWeavers' x86_64-windows/dwrite.dll wine-11.21" ]; }
E3 "$R3" --part=rosetta >/dev/null; E3 "$X3" --part=rosetta >/dev/null
check 'cwso3 "$R3" && npdll3 && cwdw3 "$R3" && [ "$(st3 "$R3" --part=rosetta)" = nomodules ]' "41303, a NotProton runner: its Intel side keeps CodeWeavers' ntdll.so and dwrite.dll (F1 25 gets ours as a variant) and NotProton's ntdll.dll"
# Rosetta's CPU no longer goes into a CrossOver app (2026-12-06), even where the catalog has the files
# (a NotProton fix's payload) and it is asked for by name: nothing goes in.
cwdll3() { [ "$(cat "$X3/lib/wine/x86_64-windows/ntdll.dll")" = "CodeWeavers' x86_64-windows/ntdll.dll" ]; }
check 'cwso3 "$X3" && cwdll3 && cwdw3 "$X3" && [ "$(st3 "$X3" --part=rosetta)" = nomodules ] && ! E3 "$X3" --part=rosetta >/dev/null' "41303, a CrossOver app: Rosetta's goes in no more, asked by name or not"
# A runner the modules gave both before this: ours in place and on the list, the runner's own kept.
S3="$MGVF_ENGINE_BACKUP/crossover-$B3-fex"
mkdir -p "$S3/x86_64-windows" "$S3/x86_64-unix"
for f in x86_64-windows/ntdll.dll x86_64-unix/ntdll.so x86_64-windows/dwrite.dll; do
  cp "$R3/lib/wine/$f" "$S3/$f"; cp "$CAT/engine-$B3-$(printf '%s' "$f" | tr / -)" "$R3/lib/wine/$f"
  printf '%s  %s\n' "$(shasum -a 256 "$R3/lib/wine/$f" | cut -d' ' -f1)" "$f" >>"$S3/installed.list"
done
check '[ "$(st3 "$R3" --part=rosetta)" = outdated ]' "41303, a runner that still has the modules' ntdll pair: outdated"
E3 "$R3" --part=rosetta >/dev/null
check 'npdll3 && cwso3 "$R3" && cwdw3 "$R3" && ! grep -q "ntdll\|dwrite" "$S3/installed.list" && [ "$(st3 "$R3" --part=rosetta)" = nomodules ]' "an install puts NotProton's ntdll.dll and CodeWeavers' ntdll.so and dwrite.dll back, and takes them off the list"
E3 "$R3" --restore --part=rosetta >/dev/null
check 'cwso3 "$R3" && npdll3' "and a restore leaves both as they are"
# --retire (Forza Horizon 6's fix on 41303): what was retired comes back, and nothing is put in,
# on the FEX side either.
printf 'ours aarch64-unix/ntdll.so wine-11.21\n' >"$CAT/engine-$B3-aarch64-unix-ntdll.so"
R4="$T/notproton/runners/crossover-$B3/CrossOver"; S4="$MGVF_ENGINE_BACKUP/crossover-$B3"
mkdir -p "$R4/lib/wine/x86_64-unix" "$R4/lib/wine/aarch64-unix" "$R4/lib/wine/x86_64-windows" "$S4/x86_64-unix"
printf "CodeWeavers' x86_64-unix/ntdll.so wine-11.21\n" >"$S4/x86_64-unix/ntdll.so"
cp "$CAT/engine-$B3-x86_64-unix-ntdll.so" "$R4/lib/wine/x86_64-unix/ntdll.so"
printf '%s  %s\n' "$(shasum -a 256 "$R4/lib/wine/x86_64-unix/ntdll.so" | cut -d' ' -f1)" x86_64-unix/ntdll.so >"$S4/installed.list"
for f in aarch64-unix/ntdll.so x86_64-unix/winecoreaudio.so; do printf "CodeWeavers' %s wine-11.21\n" "$f" >"$R4/lib/wine/$f"; done
cwfex4() { [ "$(cat "$R4/lib/wine/aarch64-unix/ntdll.so")" = "CodeWeavers' aarch64-unix/ntdll.so wine-11.21" ]; }
E3 "$R4" --part=rosetta --retire >/dev/null
check 'cwso3 "$R4" && cwfex4 && ! grep -q ntdll "$S4/installed.list"' "--retire puts CodeWeavers' ntdll.so back and leaves the FEX side's alone"
check '[ "$(E3 "$R4" --part=rosetta --retire | tail -1)" = "Nothing retired is left in $R4." ] && cwfex4' "--retire again changes nothing"
# 41303's FEX side leaves them too (2026-11-26): an ntdll.so earlier modules put there goes back to
# the runner's own, and its controls stay.
printf 'ours aarch64-unix/winecoreaudio.so wine-11.21\n' >"$CAT/engine-$B3-aarch64-unix-winecoreaudio.so"
R6="$T/notproton/runners/crossover-$B3-fex6/CrossOver"; S6="$MGVF_ENGINE_BACKUP/crossover-$B3-fex6"
mkdir -p "$R6/lib/wine/x86_64-unix" "$R6/lib/wine/aarch64-unix" "$S6/aarch64-unix"
printf "CodeWeavers' x86_64-unix/ntdll.so wine-11.21\n" >"$R6/lib/wine/x86_64-unix/ntdll.so"
printf "NotProton's aarch64-unix/ntdll.so wine-11.21\n" >"$S6/aarch64-unix/ntdll.so"
for f in aarch64-unix/ntdll.so aarch64-unix/winecoreaudio.so; do
  cp "$CAT/engine-$B3-$(printf '%s' "$f" | tr / -)" "$R6/lib/wine/$f"
  printf '%s  %s\n' "$(shasum -a 256 "$R6/lib/wine/$f" | cut -d' ' -f1)" "$f" >>"$S6/installed.list"
done
npfex6() { [ "$(cat "$R6/lib/wine/aarch64-unix/ntdll.so")" = "NotProton's aarch64-unix/ntdll.so wine-11.21" ]; }
check '[ "$(st3 "$R6" --part=rosetta)" = outdated ]' "41303, a runner whose FEX side still has the modules' ntdll.so: outdated"
E3 "$R6" --part=rosetta >/dev/null
check 'npfex6 && ! grep -q ntdll "$S6/installed.list" && [ "$(st3 "$R6" --part=rosetta)" = nomodules ]' "an install puts the runner's own FEX ntdll.so back and takes it off the list"
check 'ours3 "$R6" aarch64-unix/winecoreaudio.so && grep -q winecoreaudio "$S6/installed.list"' "and the FEX side's controls stay"
# 41303's Intel side leaves the controls too (2026-11-27): NotProton's DualSense controllers row does
# them in memory for a game, on CodeWeavers' files, and its FEX side leaves them as well once the row
# is offered on the FEX tool. Ones the modules put in before are retired, on either side; a CrossOver
# app keeps both sides'.
R7="$T/notproton/runners/crossover-$B3-fex7/CrossOver"; S7="$MGVF_ENGINE_BACKUP/crossover-$B3-fex7"
C7="x86_64-unix/winecoreaudio.so x86_64-windows/winebus.sys x86_64-windows/mmdevapi.dll aarch64-unix/winecoreaudio.so aarch64-windows/winebus.sys aarch64-windows/mmdevapi.dll"
for f in $C7; do printf 'ours %s wine-11.21\n' "$f" >"$CAT/engine-$B3-$(printf '%s' "$f" | tr / -)"; done
mkdir -p "$R7/lib/wine/x86_64-unix" "$R7/lib/wine/x86_64-windows" "$R7/lib/wine/aarch64-unix" "$R7/lib/wine/aarch64-windows"
for f in x86_64-unix/ntdll.so $C7; do printf "CodeWeavers' %s wine-11.21\n" "$f" >"$R7/lib/wine/$f"; done
for f in x86_64-windows/winebus.sys x86_64-windows/mmdevapi.dll; do printf "CodeWeavers' %s wine-11.21\n" "$f" >"$X3/lib/wine/$f"; done
cwca7() { [ "$(cat "$R7/lib/wine/x86_64-unix/winecoreaudio.so")" = "CodeWeavers' x86_64-unix/winecoreaudio.so wine-11.21" ]; }
E3 "$R7" --part=controls >/dev/null
cwfex7() { [ "$(cat "$R7/lib/wine/aarch64-unix/winecoreaudio.so")" = "CodeWeavers' aarch64-unix/winecoreaudio.so wine-11.21" ] && [ "$(cat "$R7/lib/wine/aarch64-windows/winebus.sys")" = "CodeWeavers' aarch64-windows/winebus.sys wine-11.21" ]; }
check 'cwca7 && cwfex7 && ! grep -q . "$S7/installed.list" 2>/dev/null && [ "$(st3 "$R7" --part=controls)" = nomodules ]' "41303, a NotProton runner: both sides keep CodeWeavers' controls, and there is nothing of the improvement for it"
for f in x86_64-unix/winecoreaudio.so aarch64-unix/winecoreaudio.so aarch64-windows/winebus.sys; do
  mkdir -p "$S7/$(dirname "$f")"; cp "$R7/lib/wine/$f" "$S7/$f"
  cp "$CAT/engine-$B3-$(printf '%s' "$f" | tr / -)" "$R7/lib/wine/$f"
  printf '%s  %s\n' "$(shasum -a 256 "$R7/lib/wine/$f" | cut -d' ' -f1)" "$f" >>"$S7/installed.list"
done
check '[ "$(st3 "$R7" --part=controls)" = outdated ]' "41303, a runner that still has the modules' controls, on either side: outdated"
E3 "$R7" --part=controls >/dev/null
check 'cwca7 && cwfex7 && ! grep -q -e x86_64 -e aarch64 "$S7/installed.list" 2>/dev/null && [ "$(st3 "$R7" --part=controls)" = nomodules ]' "an install puts CodeWeavers' controls back on both sides and takes them off the list"
E3 "$X3" --part=controls >/dev/null
check 'ours3 "$X3" x86_64-unix/winecoreaudio.so && ours3 "$X3" x86_64-windows/winebus.sys && [ "$(st3 "$X3" --part=controls)" = installed ]' "41303, a CrossOver app: the Intel side's controls go in, as before"
E3 "$X3" >/dev/null
check 'cwso3 "$X3" && cwdll3 && cwdw3 "$X3" && ours3 "$X3" x86_64-unix/winecoreaudio.so && [ "$(st3 "$X3")" = installed ]' "41303, a CrossOver app: a plain install puts the controls alone in, which then read installed"
# An app an earlier install gave Rosetta's (the user's Preview has fifteen such files): they are ours,
# "left" in the status, kept on the list by the controls' install, and --restore takes them out.
S3A="$MGVF_ENGINE_BACKUP/CrossOver Preview.app-$B3"
for f in x86_64-unix/ntdll.so x86_64-windows/dwrite.dll; do
  mkdir -p "$S3A/$(dirname "$f")"; cp "$X3/lib/wine/$f" "$S3A/$f"
  printf 'earlier ours %s wine-11.21\n' "$f" >"$X3/lib/wine/$f"
  printf '%s  %s\n' "$(shasum -a 256 "$X3/lib/wine/$f" | cut -d' ' -f1)" "$f" >>"$S3A/installed.list"
done
check 'E3 "$X3" --status --part=rosetta | grep -qx left && E3 "$X3" --status --part=rosetta | grep -q "x86_64-unix/ntdll.so is MacGameFix'"'"'s" && [ "$(st3 "$X3" --part=rosetta)" = nomodules ]' "41303, an app with Rosetta's from an earlier install: the status names the files as ours, left"
check 'E3 "$X3" --status | grep -qx left && [ "$(st3 "$X3")" = installed ] && ! E3 "$X3" --status --part=controls | grep -qx left' "with the controls installed beside them, and nothing left of the controls"
E3 "$X3" --part=controls >/dev/null
check 'grep -q "  x86_64-unix/ntdll.so$" "$S3A/installed.list" && [ "$(cat "$X3/lib/wine/x86_64-unix/ntdll.so")" = "earlier ours x86_64-unix/ntdll.so wine-11.21" ]' "an install of the controls leaves them where they are and on the list"
E3 "$X3" --restore --part=rosetta >/dev/null
check 'cwso3 "$X3" && cwdw3 "$X3" && ours3 "$X3" x86_64-unix/winecoreaudio.so && ! E3 "$X3" --status | grep -qx left && [ "$(st3 "$X3" --part=controls)" = installed ]' "and --restore --part=rosetta puts CrossOver's own back by the backup, the controls left in"
E3 "$X3" --restore >/dev/null
# 41428 (2026-12-12): NotProton's runner leaves both sides' files to NotProton and CodeWeavers, as
# 41303's: the Rosetta part and the controls alike, and there is nothing of the improvement for it.
B8=27.0.0.41428
F8="x86_64-unix/ntdll.so x86_64-windows/ntdll.dll x86_64-windows/dwrite.dll x86_64-unix/winecoreaudio.so x86_64-windows/winebus.sys aarch64-unix/ntdll.so aarch64-unix/winecoreaudio.so aarch64-windows/winebus.sys"
for f in $F8; do printf 'ours %s wine-11.23\n' "$f" >"$CAT/engine-$B8-$(printf '%s' "$f" | tr / -)"; done
printf '{"builds": [{"build": "%s", "crossover": "Preview", "wine": "11.23", "files": {}}]}\n' "$B8" >"$CAT/engine-modules.json"
R8="$T/notproton/runners/crossover-$B8-fex/CrossOver"
mkdir -p "$R8/lib/wine/x86_64-unix" "$R8/lib/wine/x86_64-windows" "$R8/lib/wine/aarch64-unix" "$R8/lib/wine/aarch64-windows"
for f in $F8; do printf "CodeWeavers' %s wine-11.23\n" "$f" >"$R8/lib/wine/$f"; done
cw8() { local f; for f in $F8; do [ "$(cat "$R8/lib/wine/$f")" = "CodeWeavers' $f wine-11.23" ] || return 1; done; }
E3 "$R8" --part=rosetta >/dev/null; E3 "$R8" --part=controls >/dev/null
check 'cw8 && ! grep -q . "$MGVF_ENGINE_BACKUP/crossover-$B8-fex/installed.list" 2>/dev/null && [ "$(st3 "$R8" --part=rosetta)" = nomodules ] && [ "$(st3 "$R8" --part=controls)" = nomodules ]' "41428, a NotProton runner: both sides keep their own files, Rosetta's part and the controls, and there is nothing of the improvement for it"
# 26.3 (CrossOver stable), with a catalog that still has modules for it, as before 2026-12-08: the
# app gets the controls; NotProton's runner for 26.3 leaves all of it to CodeWeavers, as 41303's
# does (its controls too from 2026-12-07: they are not made for NotProton's CrossOver 26 tool), and
# what earlier modules put in it goes back to CodeWeavers'.
B5=26.3.0.39832
F5="x86_64-unix/ntdll.so x86_64-unix/win32u.so x86_64-windows/kernelbase.dll x86_64-windows/user32.dll x86_64-unix/winebus.so x86_64-windows/winebus.sys x86_64-windows/mmdevapi.dll"
for f in $F5; do printf 'ours %s wine-11.0-1\n' "$f" >"$CAT/engine-$B5-$(printf '%s' "$f" | tr / -)"; done
printf 'ours x86_64-unix/winecoreaudio.so wine-11.0-1\n' >"$CAT/engine-$B5-x86_64-unix-winecoreaudio.so"
printf '{"builds": [{"build": "%s", "crossover": "CrossOver 26.3", "wine": "11.0", "files": {}}]}\n' "$B5" >"$CAT/engine-modules.json"
R5="$T/notproton/runners/crossover-$B5/CrossOver"; A5="$T/CrossOver.app"; X5="$A5/Contents/SharedSupport/CrossOver"
for root in "$R5" "$X5"; do
  mkdir -p "$root/lib/wine/x86_64-unix" "$root/lib/wine/x86_64-windows"
  for f in $F5 x86_64-unix/winecoreaudio.so; do printf "CodeWeavers' %s wine-11.0-1\n" "$f" >"$root/lib/wine/$f"; done
done
/usr/libexec/PlistBuddy -c "Add :CFBundleVersion string $B5" "$A5/Contents/Info.plist" >/dev/null
ours5() { cmp -s "$1/lib/wine/$2" "$CAT/engine-$B5-$(printf '%s' "$2" | tr / -)"; }
cw5() { [ "$(cat "$1/lib/wine/$2")" = "CodeWeavers' $2 wine-11.0-1" ]; }
E3 "$X5" >/dev/null
check 'cw5 "$X5" x86_64-unix/ntdll.so && cw5 "$X5" x86_64-unix/win32u.so && cw5 "$X5" x86_64-windows/kernelbase.dll && cw5 "$X5" x86_64-windows/user32.dll && ours5 "$X5" x86_64-unix/winebus.so && [ "$(st3 "$X5")" = installed ]' "26.3, the CrossOver app, with a catalog that still has 26.3: the controls go in, Rosetta's does not"
# The runner with nothing of ours: nothing goes in, and there is nothing of either improvement for it.
E3 "$R5" >/dev/null
check 'cw5 "$R5" x86_64-unix/ntdll.so && cw5 "$R5" x86_64-unix/winebus.so && cw5 "$R5" x86_64-windows/winebus.sys && cw5 "$R5" x86_64-unix/winecoreaudio.so' "26.3, NotProton's runner: an install puts nothing in"
check '[ "$(st3 "$R5" --part=rosetta)" = nomodules ] && [ "$(st3 "$R5" --part=controls)" = nomodules ] && [ "$(st3 "$R5")" = nomodules ]' "and there is nothing of either improvement for it"
# The runner as earlier modules left it: their ntdll.so and their controls in place and on the
# list, CodeWeavers' kept.
S5="$MGVF_ENGINE_BACKUP/crossover-$B5"; mkdir -p "$S5/x86_64-unix" "$S5/x86_64-windows"; : >"$S5/installed.list"
for f in x86_64-unix/ntdll.so x86_64-unix/winebus.so x86_64-windows/winebus.sys x86_64-windows/mmdevapi.dll x86_64-unix/winecoreaudio.so; do
  cp "$R5/lib/wine/$f" "$S5/$f"
  printf 'earlier %s wine-11.0-1\n' "$f" >"$R5/lib/wine/$f"
  printf '%s  %s\n' "$(shasum -a 256 "$R5/lib/wine/$f" | cut -d' ' -f1)" "$f" >>"$S5/installed.list"
done
check '[ "$(st3 "$R5" --part=rosetta)" = outdated ] && [ "$(st3 "$R5" --part=controls)" = outdated ]' "26.3, NotProton's runner with an earlier ntdll.so and controls of ours: both outdated"
check 'E3 "$R5" --status --part=controls | grep -qx leaving && E3 "$R5" --status | grep -qx leaving && ! E3 "$X5" --status --part=controls | grep -qx leaving' "and the status says an update only takes them out (leaving), which it does not say of the CrossOver 26.3 app"
E3 "$R5" --part=controls >/dev/null
check 'cw5 "$R5" x86_64-unix/winebus.so && cw5 "$R5" x86_64-windows/winebus.sys && cw5 "$R5" x86_64-windows/mmdevapi.dll && cw5 "$R5" x86_64-unix/winecoreaudio.so && ! cw5 "$R5" x86_64-unix/ntdll.so' "an install of the controls puts CodeWeavers' controls back in the runner and leaves the other improvement alone"
check '[ "$(st3 "$R5" --part=controls)" = nomodules ] && [ "$(st3 "$R5" --part=rosetta)" = outdated ] && ! grep -q -e winebus -e mmdevapi -e winecoreaudio "$S5/installed.list"' "then the runner has nothing of the controls, and they are off the list"
E3 "$R5" >/dev/null
check 'cw5 "$R5" x86_64-unix/ntdll.so && cw5 "$R5" x86_64-unix/win32u.so && cw5 "$R5" x86_64-windows/kernelbase.dll && cw5 "$R5" x86_64-windows/user32.dll' "a plain install puts CodeWeavers' ntdll.so back as well, and leaves its win32u.so, kernelbase.dll and user32.dll"
check '[ "$(st3 "$R5")" = nomodules ] && ! grep -q . "$S5/installed.list" 2>/dev/null' "then the runner has nothing of ours"
check 'ours5 "$X5" x86_64-unix/winebus.so && ours5 "$X5" x86_64-windows/winebus.sys && [ "$(st3 "$X5" --part=controls)" = installed ]' "and the CrossOver 26.3 app keeps its controls"

# From 2026-12-08 the catalog has no modules for 26.3 (the user: MacGameFix keeps up CrossOver Preview
# alone) and its older Previews are kept for their NotProton runners only. The CrossOver 26.3 app as an
# earlier install left it, the controls and Rosetta's in: nothing goes in or comes out unasked, the
# status says plainly it is no longer kept up and names the files still ours, and --restore takes
# them out by the backup.
printf '{"builds": [{"build": "%s", "crossover": "Preview", "wine": "11.21", "files": {}, "support": "maintained", "appSupport": "maintained"}, {"build": "%s", "crossover": "Preview", "wine": "11.17", "files": {}, "support": "kept", "appSupport": "none"}]}\n' "$B3" "$B" >"$CAT/engine-modules.json"
for f in "$CAT"/engine-$B5-*; do rm -f "$f"; done
A8="$T/apps/CrossOver.app"; X8="$A8/Contents/SharedSupport/CrossOver"; S8="$MGVF_ENGINE_BACKUP/CrossOver.app-$B5"
F8="x86_64-unix/winebus.so x86_64-windows/winebus.sys x86_64-unix/ntdll.so x86_64-windows/kernelbase.dll"
mkdir -p "$X8/lib/wine/x86_64-unix" "$X8/lib/wine/x86_64-windows" "$X8/etc" "$S8/x86_64-unix" "$S8/x86_64-windows"
/usr/libexec/PlistBuddy -c "Add :CFBundleVersion string $B5" "$A8/Contents/Info.plist" >/dev/null
printf '"BuildTag" = "cx-26.3.0-39832"\n' >"$X8/etc/CrossOver.conf"
printf "CodeWeavers' x86_64-unix/winecoreaudio.so wine-11.0-1\n" >"$X8/lib/wine/x86_64-unix/winecoreaudio.so"
for f in $F8; do
  printf "CodeWeavers' %s wine-11.0-1\n" "$f" >"$S8/$f"
  printf 'earlier %s wine-11.0-1\n' "$f" >"$X8/lib/wine/$f"
  printf '%s  %s\n' "$(shasum -a 256 "$X8/lib/wine/$f" | cut -d' ' -f1)" "$f" >>"$S8/installed.list"
done
E8() { /bin/bash "$CAT/engine-modules.sh" "$X8" "$@" 2>&1; }
check '[ "$(E8 --status | tail -1)" = nomodules ] && E8 --status | grep -qx left && E8 --status | grep -q "no longer keeps up the stable CrossOver" && E8 --status | grep -q "Install CrossOver Preview"' "26.3, the CrossOver app with nothing in the catalog: nomodules, its files of ours left, and it says to install CrossOver Preview"
check 'E8 --status --part=controls | grep -q "x86_64-unix/winebus.so is MacGameFix" && ! E8 --status --part=controls | grep -q ntdll && E8 --status --part=rosetta | grep -q "x86_64-unix/ntdll.so is MacGameFix"' "each improvement names its own files"
check '! E8 >/dev/null && ! E8 --part=controls >/dev/null && [ "$(cat "$X8/lib/wine/x86_64-unix/winebus.so")" = "earlier x86_64-unix/winebus.so wine-11.0-1" ]' "an install is refused and changes nothing"
E8 --restore --part=controls >/dev/null
check '[ "$(cat "$X8/lib/wine/x86_64-unix/winebus.so")" = "CodeWeavers'"'"' x86_64-unix/winebus.so wine-11.0-1" ] && [ "$(cat "$X8/lib/wine/x86_64-windows/winebus.sys")" = "CodeWeavers'"'"' x86_64-windows/winebus.sys wine-11.0-1" ] && [ "$(cat "$X8/lib/wine/x86_64-unix/ntdll.so")" = "earlier x86_64-unix/ntdll.so wine-11.0-1" ]' "--restore --part=controls puts CrossOver's own controls back, and leaves Rosetta's"
check '! E8 --status --part=controls | grep -qx left && E8 --status --part=rosetta | grep -qx left' "then only Rosetta's is left"
E8 --restore >/dev/null
check '[ "$(cat "$X8/lib/wine/x86_64-unix/ntdll.so")" = "CodeWeavers'"'"' x86_64-unix/ntdll.so wine-11.0-1" ] && [ "$(cat "$X8/lib/wine/x86_64-windows/kernelbase.dll")" = "CodeWeavers'"'"' x86_64-windows/kernelbase.dll wine-11.0-1" ] && ! [ -d "$S8" ] && ! E8 --status | grep -qx left' "and a plain restore puts the rest back and leaves nothing behind"
# NotProton's runner for 26.3 with the controls of an earlier install. The catalog has no modules for
# 26.3 any more, but LEAVE still covers that runner: the status reads "leaving" and outdated, as it did
# while the catalog had 26.3, and a plain install (the agent's) puts CodeWeavers' own back, after which
# the runner has nothing of ours and reads nomodules, without promising modules that are not coming.
R9="$T/notproton/runners/crossover-$B5-left/CrossOver"; S9="$MGVF_ENGINE_BACKUP/crossover-$B5-left"
seed9() {
  mkdir -p "$R9/lib/wine/x86_64-unix" "$R9/lib/wine/x86_64-windows" "$S9/x86_64-unix"
  printf "CodeWeavers' x86_64-unix/ntdll.so wine-11.0-1\n" >"$R9/lib/wine/x86_64-unix/ntdll.so"
  printf "CodeWeavers' x86_64-unix/winebus.so wine-11.0-1\n" >"$S9/x86_64-unix/winebus.so"
  printf 'earlier x86_64-unix/winebus.so wine-11.0-1\n' >"$R9/lib/wine/x86_64-unix/winebus.so"
  printf '%s  %s\n' "$(shasum -a 256 "$R9/lib/wine/x86_64-unix/winebus.so" | cut -d' ' -f1)" x86_64-unix/winebus.so >"$S9/installed.list"
}
cw9() { [ "$(cat "$R9/lib/wine/x86_64-unix/winebus.so")" = "CodeWeavers' x86_64-unix/winebus.so wine-11.0-1" ]; }
seed9
check '[ "$(E3 "$R9" --status --part=controls | tail -1)" = outdated ] && E3 "$R9" --status --part=controls | grep -qx leaving && ! E3 "$R9" --status | grep -qx left' "26.3, NotProton's runner with controls of an earlier install: an update takes them out (leaving), as before the catalog dropped 26.3"
E3 "$R9" --part=controls >/dev/null
check 'cw9 && [ "$(E3 "$R9" --status --part=controls | tail -1)" = nomodules ] && ! grep -q . "$S9/installed.list" 2>/dev/null && E3 "$R9" --status | grep -q "goes into NotProton.s runner for CrossOver $B5 any more" && ! E3 "$R9" --status | grep -q yet' "and a plain install puts CodeWeavers' own back; then nomodules, said without a yet"
rm -rf "$S9"; seed9
E3 "$R9" --retire >/dev/null
check 'cw9 && [ "$(E3 "$R9" --status | tail -1)" = nomodules ]' "--retire does the same"
rm -rf "$S9"; seed9
E3 "$R9" --restore >/dev/null
check 'cw9 && ! [ -d "$S9" ]' "and --restore puts CodeWeavers' own back too"
# An app and a runner of a Preview older than the one maintained that the catalog has no build for
# at all (41069): the app is told to update CrossOver Preview, the runner that its modules are gone;
# neither is told modules are coming.
A11="$T/apps/CrossOver Preview 41069.app"; X11="$A11/Contents/SharedSupport/CrossOver"
R11="$T/notproton/runners/crossover-27.0.0.41069-fex/CrossOver"
mkdir -p "$X11/lib/wine/x86_64-unix" "$X11/etc" "$R11/lib/wine/x86_64-unix"
/usr/libexec/PlistBuddy -c "Add :CFBundleVersion string 27.0.0.41069" "$A11/Contents/Info.plist" >/dev/null
printf '"BuildTag" = "cxpreview-20261006-rc2"\n' >"$X11/etc/CrossOver.conf"
printf "CodeWeavers' x86_64-unix/ntdll.so wine-11.17-1\n" >"$X11/lib/wine/x86_64-unix/ntdll.so"
printf "CodeWeavers' x86_64-unix/ntdll.so wine-11.17-1\n" >"$R11/lib/wine/x86_64-unix/ntdll.so"
check '[ "$(E3 "$X11" --status | tail -1)" = nomodules ] && E3 "$X11" --status | grep -q "Update CrossOver Preview" && ! E3 "$X11" --status | grep -q yet' "41069, a CrossOver app the catalog no longer names: update CrossOver Preview, no yet"
check '[ "$(E3 "$R11" --status | tail -1)" = nomodules ] && E3 "$R11" --status | grep -q "no modules for CrossOver 27.0.0.41069 any more"' "and its NotProton runner: no modules any more"
# A Preview newer than the catalog's may still get modules: that one says yet.
A12="$T/apps/CrossOver Preview Next.app"; X12="$A12/Contents/SharedSupport/CrossOver"
mkdir -p "$X12/lib/wine/x86_64-unix" "$X12/etc"
/usr/libexec/PlistBuddy -c "Add :CFBundleVersion string 27.0.0.41400" "$A12/Contents/Info.plist" >/dev/null
printf '"BuildTag" = "cxpreview-20261220-rc1"\n' >"$X12/etc/CrossOver.conf"
printf "CodeWeavers' x86_64-unix/ntdll.so wine-11.22-1\n" >"$X12/lib/wine/x86_64-unix/ntdll.so"
check 'E3 "$X12" --status | grep -q "no modules for CrossOver 27.0.0.41400 yet"' "a Preview newer than the catalog's: no modules yet"
# An app of an older Preview the catalog keeps for its NotProton runner alone (41073): no modules
# for the app, said plainly, while that build's runner still gets them.
A10="$T/apps/CrossOver Preview.app"; X10="$A10/Contents/SharedSupport/CrossOver"
mkdir -p "$X10/lib/wine/x86_64-unix" "$X10/lib/wine/x86_64-windows" "$X10/etc"
/usr/libexec/PlistBuddy -c "Add :CFBundleVersion string $B" "$A10/Contents/Info.plist" >/dev/null
printf '"BuildTag" = "cxpreview-20261015-rc1"\n' >"$X10/etc/CrossOver.conf"
for f in $FILES; do printf "CodeWeavers' %s wine-11.17-1\n" "$f" >"$X10/lib/wine/$f"; done
check '[ "$(/bin/bash "$CAT/engine-modules.sh" "$X10" --status | tail -1)" = nomodules ] && /bin/bash "$CAT/engine-modules.sh" "$X10" --status | grep -q "Update CrossOver Preview" && ! /bin/bash "$CAT/engine-modules.sh" "$X10" >/dev/null 2>&1 && [ "$(cat "$X10/lib/wine/x86_64-unix/winebus.so")" = "CodeWeavers'"'"' x86_64-unix/winebus.so wine-11.17-1" ]' "41073, a CrossOver app: nothing goes in, and it says to update CrossOver Preview"
check '[ "$(st)" = absent ] && E >/dev/null && [ "$(st)" = installed ] && E --restore >/dev/null' "while NotProton's 41073 runner still gets its modules"
echo "==> $fails failed"
exit $((fails > 0))
