#!/bin/bash
#
# Every folder installer through its life, offline:
#
#     fixes/test-installers.sh
#
# absent -> installed -> an older build ("outdated") -> installed again ->
# restored to the game's own file, and for the fixes that carry a reader, an
# older reader (outdated) and a missing one (broken). KINGDOM HEARTS and NieR
# copy their original out of a bottle, so for them only what --status says is
# tried; nothing here asks or starts a bottle. NINJA GAIDEN 3 goes into a
# prefix, and its whole life is tried in a fake Steam Play one. Cyberpunk 2077's
# changes a macOS game's app, and its whole life is tried on a fake app built
# here with cc and signed ad hoc.
#
# No game is needed. The game's "original" is the fix's own DLL with its
# markers and forwarder names blanked: the same exports, and not recognised as
# ours.
#
# It runs the installers as the app does: /bin/bash and the system PATH only.
# (Homebrew's bash 5.3.15 crashed in about 9 runs in 100 here on macOS 27,
# inside CoreFoundation's locale lookup, which reads as an installer failing.)
#
# SPDX-License-Identifier: GPL-3.0-or-later
set -uo pipefail
# With pipefail, never pipe an installer into grep -q: grep leaves at its first match, the
# installer's next line gets SIGPIPE, and the check fails by timing (seen 2026-12-10, twice in a
# row, on "no plugin host"). Read its output first: grep -q ... <<< "$(installer --status 2>&1)".
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
FIX="$(cd "$(dirname "$0")" && pwd)"
W="$(mktemp -d)"
trap '[ -n "${KEEP:-}" ] || rm -rf "$W"' EXIT
fails=0
say() { printf '  %-5s %s\n' "$1" "$2"; [ "$1" = ok ] || { fails=$((fails+1)); ls -la "${g:-/nonexistent}" 2>/dev/null | sed 's/^/        /'; }; }
st() { /bin/bash "$FIX/$1" "$2" --status 2>/dev/null | /usr/bin/grep -E '^(installed|outdated|absent|half|broken|norecipe|blocked)$' | head -1; }
fake() { # fake <proxy> <dest> <marker>...
  /usr/bin/python3 -I - "$@" <<'PY'
import sys
src, dst, *marks = sys.argv[1:]
b = open(src, 'rb').read()
for m in marks + ['_real.']:
    mb = m.encode()
    b = b.replace(mb, b'x' * len(mb))
open(dst, 'wb').write(b)
PY
}
older() { printf 'x' >> "$1"; }

cycle() { # cycle <label> <installer> <game folder> <live> <proxy> [reader live] [reader]
  local label="$1" sh="$2" g="$3" live="$4" proxy="$5" rlive="${6:-}" rsrc="${7:-}"
  local orig; orig="$(mktemp "$W/orig.XXXX")"; cp "$live" "$orig"
  [ "$(st "$sh" "$g")" = absent ] && say ok "$label: absent before" || say FAIL "$label: absent before ($(st "$sh" "$g"))"
  /bin/bash "$FIX/$sh" "$g" > "$W/$label.install1.log" 2>&1 || say FAIL "$label: install failed: $(tail -2 "$W/$label.install1.log")"
  [ "$(st "$sh" "$g")" = installed ] && say ok "$label: installed" || say FAIL "$label: installed ($(st "$sh" "$g"))"
  older "$live"
  [ "$(st "$sh" "$g")" = outdated ] && say ok "$label: an older build is outdated" || say FAIL "$label: older build ($(st "$sh" "$g"))"
  /bin/bash "$FIX/$sh" "$g" > "$W/$label.install2.log" 2>&1 || say FAIL "$label: update failed: $(tail -2 "$W/$label.install2.log")"
  [ "$(st "$sh" "$g")" = installed ] && cmp -s "$live" "$proxy" && say ok "$label: installing again updates it" \
    || say FAIL "$label: update ($(st "$sh" "$g"))"
  if [ -n "$rlive" ]; then
    older "$rlive"
    [ "$(st "$sh" "$g")" = outdated ] && say ok "$label: an older reader is outdated" || say FAIL "$label: older reader ($(st "$sh" "$g"))"
    /bin/bash "$FIX/$sh" "$g" > /dev/null 2>&1
    [ "$(st "$sh" "$g")" = installed ] && cmp -s "$rlive" "$rsrc" && say ok "$label: and updated" || say FAIL "$label: reader update ($(st "$sh" "$g"))"
    rm -f "$rlive"
    [ "$(st "$sh" "$g")" = broken ] && say ok "$label: a missing reader is broken" || say FAIL "$label: missing reader ($(st "$sh" "$g"))"
    /bin/bash "$FIX/$sh" "$g" > /dev/null 2>&1
    [ "$(st "$sh" "$g")" = installed ] && say ok "$label: and repaired" || say FAIL "$label: reader repair ($(st "$sh" "$g"))"
  fi
  /bin/bash "$FIX/$sh" "$g" --restore > "$W/$label.restore.log" 2>&1 || say FAIL "$label: restore failed: $(tail -2 "$W/$label.restore.log")"
  [ "$(st "$sh" "$g")" = absent ] && cmp -s "$live" "$orig" && say ok "$label: restored to the game's own" \
    || say FAIL "$label: restore ($(st "$sh" "$g"))"
}

g="$W/tmnt"; mkdir -p "$g"; touch "$g/TMNTSF.exe"
fake "$FIX/fmod-tmnt.dll" "$g/fmod.dll" d3d12-guards.log rootsig-guard.log
cycle tmnt install-tmnt-fix.sh "$g" "$g/fmod.dll" "$FIX/fmod-tmnt.dll"

g="$W/tormented"; b="$g/TormentedSouls2/Binaries/Win64"; mkdir -p "$b"; touch "$g/TormentedSouls2.exe"
fake "$FIX/OpenColorIO_2_3-tormented.dll" "$b/OpenColorIO_2_3.dll" d3d12-guards.log
cycle tormented install-tormented-fix.sh "$g" "$b/OpenColorIO_2_3.dll" "$FIX/OpenColorIO_2_3-tormented.dll"

g="$W/ctl"; mkdir -p "$g"; touch "$g/CONTROLResonant.exe"
fake "$FIX/PxFoundation_x64-ctl.dll" "$g/PxFoundation_x64.dll" ctl-window-fix.log
cycle ctl install-ctl-fix.sh "$g" "$g/PxFoundation_x64.dll" "$FIX/PxFoundation_x64-ctl.dll"

g="$W/w3"; b="$g/bin/x64_dx12"; mkdir -p "$b"; touch "$b/witcher3.exe"
fake "$FIX/amd_fidelityfx_loader_dx12-w3.dll" "$b/amd_fidelityfx_loader_dx12.dll" w3-streamout-fix.log
cycle w3 install-w3-fix.sh "$g" "$b/amd_fidelityfx_loader_dx12.dll" "$FIX/amd_fidelityfx_loader_dx12-w3.dll"

g="$W/ng4"; mkdir -p "$g"; touch "$g/NINJAGAIDEN4-Steam.exe"
fake "$FIX/dstorage-ng4.dll" "$g/dstorage.dll"
cycle ng4 install-ng4-fix.sh "$g" "$g/dstorage.dll" "$FIX/dstorage-ng4.dll"

g="$W/resonance"; mkdir -p "$g"; touch "$g/Resonance.exe"
fake "$FIX/NvCloth_x64-resonance.dll" "$g/NvCloth_x64.dll"
cycle resonance install-resonance-fix.sh "$g" "$g/NvCloth_x64.dll" "$FIX/NvCloth_x64-resonance.dll"

g="$W/p5s"; mkdir -p "$g"; touch "$g/game.exe"
fake "$FIX/amd_ags_x64.dll" "$g/amd_ags_x64.dll" p5s-video-bridge.log mf-observe.log
cycle p5s install-p5s-bridge.sh "$g" "$g/amd_ags_x64.dll" "$FIX/amd_ags_x64.dll" "$g/mgvf-asf-reader.dll" "$FIX/mgvf-asf-reader.dll"

g="$W/wolong"; mkdir -p "$g"; touch "$g/WoLong.exe"
fake "$FIX/libxess.dll" "$g/libxess.dll" dwo-video-bridge.log
cycle wolong install-dwo-bridge.sh "$g" "$g/libxess.dll" "$FIX/libxess.dll"

g="$W/beast"; o="$g/Engine/Binaries/ThirdParty/Ogg/Win64/VS2015"; mkdir -p "$o"
fake "$FIX/libogg_64.dll" "$o/libogg_64.dll" ue5-runtime-fix.log ue5-vpx-cpupath.log electra-probe.log electra-h264-fix.log ue5-media-fix.log
cycle runtime install-runtime-fix.sh "$g" "$o/libogg_64.dll" "$FIX/libogg_64.dll"

g="$W/gow"; mkdir -p "$g"; touch "$g/GoW.exe"
fake "$FIX/libSceJobManager-gow.dll" "$g/libSceJobManager.dll" gow-depth-fix.log
cycle gow install-gow-fix.sh "$g" "$g/libSceJobManager.dll" "$FIX/libSceJobManager-gow.dll"

g="$W/gowr"; mkdir -p "$g"; touch "$g/GoWR.exe"
fake "$FIX/bink2w64-gowr.dll" "$g/bink2w64.dll" gowr-triggers.log
cycle gowr install-gowr-triggers.sh "$g" "$g/bink2w64.dll" "$FIX/bink2w64-gowr.dll"

g="$W/mk11"; b="$g/Binaries/Retail"; mkdir -p "$b"; touch "$b/MK11_DX12.exe"
fake "$FIX/amd_ags_x64-mk11.dll" "$b/amd_ags_x64.dll" mk11-face-fix.log
cycle mk11 install-mk11-fix.sh "$g" "$b/amd_ags_x64.dll" "$FIX/amd_ags_x64-mk11.dll"

g="$W/rayman"; mkdir -p "$g"; touch "$g/RaymanLegendsRetold_steam.exe"
fake "$FIX/amd_ags_x64-rayman.dll" "$g/amd_ags_x64.dll" rayman-retold-fix.log
cycle rayman install-rayman-retold-fix.sh "$g" "$g/amd_ags_x64.dll" "$FIX/amd_ags_x64-rayman.dll"

g="$W/nioh"; mkdir -p "$g"; touch "$g/nioh.exe"
fake "$FIX/GfeSDK.dll" "$g/GfeSDK.dll" p5s-video-bridge.log
cycle nioh install-nioh-bridge.sh "$g" "$g/GfeSDK.dll" "$FIX/GfeSDK.dll" "$g/mgvf-asf-reader.dll" "$FIX/mgvf-asf-reader.dll"

g="$W/wo3u"; mkdir -p "$g"; touch "$g/WO3U.exe"
fake "$FIX/steam_api64-wo3u.dll" "$g/steam_api64.dll" p5s-video-bridge.log
cycle wo3u install-wo3u-bridge.sh "$g" "$g/steam_api64.dll" "$FIX/steam_api64-wo3u.dll" "$g/mgvf-asf-reader.dll" "$FIX/mgvf-asf-reader.dll"

# Buckshot Roulette keeps its executable one folder down; the installer is given the
# folder Steam made, as the app gives it.
g="$W/buckshot"; mkdir -p "$g/Buckshot Roulette_windows"; touch "$g/Buckshot Roulette_windows/Buckshot Roulette.exe"
fake "$FIX/steam_api64-buckshot.dll" "$g/Buckshot Roulette_windows/steam_api64.dll" godot-crossover-fix.log
cycle buckshot install-buckshot-fix.sh "$g" "$g/Buckshot Roulette_windows/steam_api64.dll" "$FIX/steam_api64-buckshot.dll"

g="$W/nioh3"; mkdir -p "$g"; touch "$g/Nioh3.exe"
fake "$FIX/amd_ags_x64-nioh3.dll" "$g/amd_ags_x64.dll" dwo-video-bridge.log
cycle nioh3 install-nioh3-bridge.sh "$g" "$g/amd_ags_x64.dll" "$FIX/amd_ags_x64-nioh3.dll" "$g/mgvf-asf-reader.dll" "$FIX/mgvf-asf-reader.dll"

# A.O.T. 3 DEMO: Nioh 3's bridge beside the game; its other fix goes in by the row alone (below).
g="$W/aot3"; mkdir -p "$g"; touch "$g/AOT3_Demo.exe"
fake "$FIX/amd_ags_x64-nioh3.dll" "$g/amd_ags_x64.dll" dwo-video-bridge.log
cycle aot3 install-aot3-fix.sh "$g" "$g/amd_ags_x64.dll" "$FIX/amd_ags_x64-nioh3.dll" "$g/mgvf-asf-reader.dll" "$FIX/mgvf-asf-reader.dll"
# The full game, A.O.T. 3: the same installer, found by its own executable.
g="$W/aot3full"; mkdir -p "$g"; touch "$g/AOT3.exe"
fake "$FIX/amd_ags_x64-nioh3.dll" "$g/amd_ags_x64.dll" dwo-video-bridge.log
cycle aot3full install-aot3-fix.sh "$g" "$g/amd_ags_x64.dll" "$FIX/amd_ags_x64-nioh3.dll" "$g/mgvf-asf-reader.dll" "$FIX/mgvf-asf-reader.dll"

g="$W/dmc5"; mkdir -p "$g"; touch "$g/DevilMayCry5.exe"
fake "$FIX/amd_ags_x64-dmc5.dll" "$g/amd_ags_x64.dll" mgvf-mf-fallback.log
cycle dmc5 install-re-vc1-fix.sh "$g" "$g/amd_ags_x64.dll" "$FIX/amd_ags_x64-dmc5.dll" "$g/mgvf-asf-reader.dll" "$FIX/mgvf-asf-reader.dll"

# Installed from a bottle's own dinput8, so only what --status says is tried:
# an older bridge, and for NieR a missing reader.
g="$W/kh"; mkdir -p "$g"; touch "$g/KINGDOM HEARTS HD 1.5+2.5 Launcher.exe"
cp "$FIX/dinput8-kh.dll" "$g/dinput8.dll"; older "$g/dinput8.dll"; touch "$g/dinput8_real.dll"
[ "$(st install-kh-bridge.sh "$g")" = outdated ] && say ok "kh: an older bridge is outdated" || say FAIL "kh: older bridge ($(st install-kh-bridge.sh "$g"))"
g="$W/nier"; mkdir -p "$g"; touch "$g/NieR Replicant ver.1.22474487139.exe"
cp "$FIX/dinput8-nier.dll" "$g/dinput8.dll"; older "$g/dinput8.dll"; touch "$g/dinput8_real.dll"
cp "$FIX/mgvf-asf-reader.dll" "$g/mgvf-asf-reader.dll"
[ "$(st install-nier-bridge.sh "$g")" = outdated ] && say ok "nier: an older bridge is outdated" || say FAIL "nier: older bridge ($(st install-nier-bridge.sh "$g"))"
cp "$FIX/mgvf-asf-reader.dll" "$g/mgvf-asf-reader.dll"; cp "$FIX/dinput8-nier.dll" "$g/dinput8.dll"; older "$g/mgvf-asf-reader.dll"
[ "$(st install-nier-bridge.sh "$g")" = outdated ] && say ok "nier: an older reader is outdated" || say FAIL "nier: older reader ($(st install-nier-bridge.sh "$g"))"
rm "$g/mgvf-asf-reader.dll"
[ "$(st install-nier-bridge.sh "$g")" = broken ] && say ok "nier: a missing reader is broken" || say FAIL "nier: missing reader ($(st install-nier-bridge.sh "$g"))"
pfx="$W/pfx"; mkdir -p "$pfx/drive_c/windows/system32"; touch "$pfx/user.reg" "$pfx/system.reg"
cp "$FIX/mgvf-asf-reader.dll" "$g/mgvf-asf-reader.dll"; older "$g/dinput8.dll"
[ "$(MGVF_BOTTLE="$pfx" st install-nier-bridge.sh "$g")" = outdated ] && say ok "nier in a Steam Play prefix: an older bridge is outdated" \
  || say FAIL "nier prefix: older bridge ($(MGVF_BOTTLE="$pfx" st install-nier-bridge.sh "$g"))"
cp "$FIX/dinput8-nier.dll" "$g/dinput8.dll"
[ "$(MGVF_BOTTLE="$pfx" st install-nier-bridge.sh "$g")" = installed ] && say ok "nier in a Steam Play prefix: the current bridge is installed" \
  || say FAIL "nier prefix: current bridge ($(MGVF_BOTTLE="$pfx" st install-nier-bridge.sh "$g"))"
# Atelier Ayesha DX: the Strikers bridge on dinput8, with the reader, for two executables.
g="$W/ayesha"; mkdir -p "$g"; touch "$g/Atelier_Ayesha.exe"
cp "$FIX/dinput8-ayesha.dll" "$g/dinput8.dll"; older "$g/dinput8.dll"; touch "$g/dinput8_real.dll"
cp "$FIX/mgvf-asf-reader.dll" "$g/mgvf-asf-reader.dll"
[ "$(st install-ayesha-bridge.sh "$g")" = outdated ] && say ok "ayesha: an older bridge is outdated" || say FAIL "ayesha: older bridge ($(st install-ayesha-bridge.sh "$g"))"
rm "$g/mgvf-asf-reader.dll"
[ "$(st install-ayesha-bridge.sh "$g")" = broken ] && say ok "ayesha: a missing reader is broken" || say FAIL "ayesha: missing reader ($(st install-ayesha-bridge.sh "$g"))"
rm -f "$g/dinput8.dll" "$g/dinput8_real.dll"
ap="$W/ayeshapfx"; mkdir -p "$ap/drive_c/windows/system32"; touch "$ap/system.reg"
printf 'WINE REGISTRY Version 2\n;; All keys relative to \\\\User\\\\S-1-5-21-0-0-0-1000\n\n#arch=win64\n' > "$ap/user.reg"
cp "$FIX/dinput8-yakuza6.dll" "$ap/drive_c/windows/system32/dinput8.dll"
ast() { MGVF_BOTTLE="$ap" st install-ayesha-bridge.sh "$g"; }
ayesha() { MGVF_BOTTLE="$ap" /bin/bash "$FIX/install-ayesha-bridge.sh" "$g" "$@"; }
akeys() { [ "$(/usr/bin/grep -cE '^\[Software\\\\Wine\\\\AppDefaults\\\\Atelier_Ayesha(_EN)?\.exe\\\\DllOverrides\]' "$ap/user.reg")" = 2 ] \
  && [ "$(/usr/bin/grep -cF '"dinput8"="native,builtin"' "$ap/user.reg")" = 2 ]; }
[ "$(ast)" = absent ] && say ok "ayesha in a Steam Play prefix: absent before" || say FAIL "ayesha prefix: absent before ($(ast))"
ayesha > "$W/ayesha.install.log" 2>&1 && [ "$(ast)" = installed ] && cmp -s "$g/dinput8.dll" "$FIX/dinput8-ayesha.dll" \
  && cmp -s "$g/mgvf-asf-reader.dll" "$FIX/mgvf-asf-reader.dll" && akeys \
  && say ok "ayesha in a Steam Play prefix: the bridge, its reader and an override for each of its two executables" \
  || say FAIL "ayesha prefix: install ($(ast)): $(tail -2 "$W/ayesha.install.log")"
last="$(ayesha --restore 2>/dev/null | tail -1)"
[ "$(ast)" = absent ] && ! /usr/bin/grep -qF '"dinput8"' "$ap/user.reg" && [ ! -e "$g/mgvf-asf-reader.dll" ] && [ ! -e "$g/dinput8_real.dll" ] \
  && say ok "ayesha in a Steam Play prefix: restored, both overrides and the files gone" || say FAIL "ayesha prefix: restore ($last, $(ast))"
# Stranger of Paradise: the same bridge and reader on dinput8, for its one executable.
g="$W/sop"; mkdir -p "$g"; touch "$g/SOPFFO.exe"
cp "$FIX/dinput8-sop.dll" "$g/dinput8.dll"; older "$g/dinput8.dll"; touch "$g/dinput8_real.dll"
cp "$FIX/mgvf-asf-reader.dll" "$g/mgvf-asf-reader.dll"
[ "$(st install-sop-bridge.sh "$g")" = outdated ] && say ok "sop: an older bridge is outdated" || say FAIL "sop: older bridge ($(st install-sop-bridge.sh "$g"))"
rm "$g/mgvf-asf-reader.dll"
[ "$(st install-sop-bridge.sh "$g")" = broken ] && say ok "sop: a missing reader is broken" || say FAIL "sop: missing reader ($(st install-sop-bridge.sh "$g"))"
rm -f "$g/dinput8.dll" "$g/dinput8_real.dll"
sp="$W/soppfx"; mkdir -p "$sp/drive_c/windows/system32"; touch "$sp/system.reg"
printf 'WINE REGISTRY Version 2\n;; All keys relative to \\\\User\\\\S-1-5-21-0-0-0-1000\n\n#arch=win64\n' > "$sp/user.reg"
cp "$FIX/dinput8-yakuza6.dll" "$sp/drive_c/windows/system32/dinput8.dll"
sst() { MGVF_BOTTLE="$sp" st install-sop-bridge.sh "$g"; }
sop() { MGVF_BOTTLE="$sp" /bin/bash "$FIX/install-sop-bridge.sh" "$g" "$@"; }
skeys() { [ "$(/usr/bin/grep -cE '^\[Software\\\\Wine\\\\AppDefaults\\\\SOPFFO\.exe\\\\DllOverrides\]' "$sp/user.reg")" = 1 ] \
  && [ "$(/usr/bin/grep -cF '"dinput8"="native,builtin"' "$sp/user.reg")" = 1 ]; }
[ "$(sst)" = absent ] && say ok "sop in a Steam Play prefix: absent before" || say FAIL "sop prefix: absent before ($(sst))"
sop > "$W/sop.install.log" 2>&1 && [ "$(sst)" = installed ] && cmp -s "$g/dinput8.dll" "$FIX/dinput8-sop.dll" \
  && cmp -s "$g/mgvf-asf-reader.dll" "$FIX/mgvf-asf-reader.dll" && skeys \
  && say ok "sop in a Steam Play prefix: the bridge, its reader and an override for its executable" \
  || say FAIL "sop prefix: install ($(sst)): $(tail -2 "$W/sop.install.log")"
last="$(sop --restore 2>/dev/null | tail -1)"
[ "$(sst)" = absent ] && ! /usr/bin/grep -qF '"dinput8"' "$sp/user.reg" && [ ! -e "$g/mgvf-asf-reader.dll" ] && [ ! -e "$g/dinput8_real.dll" ] \
  && say ok "sop in a Steam Play prefix: restored, the override and the files gone" || say FAIL "sop prefix: restore ($last, $(sst))"
g="$W/yakuza6"; mkdir -p "$g"; touch "$g/Yakuza6.exe"
cp "$FIX/dinput8-yakuza6.dll" "$g/dinput8.dll"; older "$g/dinput8.dll"; touch "$g/dinput8_real.dll"
[ "$(st install-yakuza6-fix.sh "$g")" = outdated ] && say ok "yakuza6: an older fix is outdated" || say FAIL "yakuza6: older fix ($(st install-yakuza6-fix.sh "$g"))"
rm "$g/dinput8_real.dll"
[ "$(st install-yakuza6-fix.sh "$g")" = broken ] && say ok "yakuza6: the fix without the copy of dinput8 is broken" || say FAIL "yakuza6: no copy ($(st install-yakuza6-fix.sh "$g"))"
touch "$g/dinput8_real.dll"
[ "$(MGVF_BOTTLE="$pfx" st install-yakuza6-fix.sh "$g")" = outdated ] && say ok "yakuza6 in a Steam Play prefix: an older fix is outdated" \
  || say FAIL "yakuza6 prefix: older fix ($(MGVF_BOTTLE="$pfx" st install-yakuza6-fix.sh "$g"))"
cp "$FIX/dinput8-yakuza6.dll" "$g/dinput8.dll"
[ "$(MGVF_BOTTLE="$pfx" st install-yakuza6-fix.sh "$g")" = installed ] && say ok "yakuza6 in a Steam Play prefix: the current fix is installed" \
  || say FAIL "yakuza6 prefix: current fix ($(MGVF_BOTTLE="$pfx" st install-yakuza6-fix.sh "$g"))"

# NINJA GAIDEN 3 goes into the prefix, not the game folder. A Steam Play prefix
# is edited as a file while nothing runs in it, so its whole life is tried here:
# the prefix's own d3d9 kept aside and put back, the four overrides written and
# taken out, a Wine build put back over one of ours read as broken and kept as
# the prefix's own when the fix is repaired, and none of ours kept as an original
# by installing twice.
# winevideo's qasf and quartz as shipped: loadable as native DLLs (no builtin mark), and qasf's call to winevideo's
# own ntdll answered in place (ng3-winevideo-native.py).
ng3mark() { LC_ALL=C /usr/bin/grep -c -a "Wine builtin DLL" "$FIX/$1" || true; }
[ "$(ng3mark ng3-qasf.dll)" = 0 ] && [ "$(ng3mark ng3-quartz.dll)" = 0 ] && [ "$(ng3mark ng3-winegstreamer.dll)" = 1 ] \
  && [ "$(/usr/bin/xxd -s 0x31b7 -l 6 -p "$FIX/ng3-qasf.dll")" = b84000000090 ] \
  && say ok "ng3: qasf and quartz load as native DLLs, winegstreamer stays builtin, qasf needs no winevideo ntdll" \
  || say FAIL "ng3: the shipped qasf/quartz are not the native builds"
g="$W/ng3"; mkdir -p "$g"; touch "$g/NINJA GAIDEN 3 Razor's Edge.exe"
pfx="$W/ng3pfx"; sys="$pfx/drive_c/windows/system32"; mkdir -p "$sys"
printf 'WINE REGISTRY Version 2\n;; All keys relative to \\\\User\\\\S-1-5-21-0-0-0-1000\n\n#arch=win64\n' > "$pfx/user.reg"
touch "$pfx/system.reg"
echo "the prefix's own d3d9" > "$sys/d3d9.dll"
ng3st() { MGVF_BOTTLE="$pfx" st install-ng3-fix.sh "$g"; }
ng3() { MGVF_BOTTLE="$pfx" /bin/bash "$FIX/install-ng3-fix.sh" "$g" "$@"; }
keyed() { /usr/bin/grep -c "native,builtin" "$pfx/user.reg"; }
[ "$(ng3st)" = absent ] && say ok "ng3 in a Steam Play prefix: absent before" || say FAIL "ng3 prefix: absent before ($(ng3st))"
ng3 > "$W/ng3.install1.log" 2>&1 || say FAIL "ng3 prefix: install failed: $(tail -2 "$W/ng3.install1.log")"
[ "$(ng3st)" = installed ] && cmp -s "$sys/d3d9.dll" "$FIX/ng3-d3d9.dll" && [ "$(cat "$sys/d3d9.dll.mgvf-stock")" = "the prefix's own d3d9" ] \
  && say ok "ng3 in a Steam Play prefix: installed, the prefix's own d3d9 kept aside" || say FAIL "ng3 prefix: installed ($(ng3st))"
[ "$(keyed)" = 4 ] && /usr/bin/grep -qF "[Software\\\\Wine\\\\AppDefaults\\\\NINJA GAIDEN 3 Razor's Edge.exe\\\\DllOverrides]" "$pfx/user.reg" \
  && say ok "ng3 in a Steam Play prefix: four overrides, for its executable only" || say FAIL "ng3 prefix: overrides ($(keyed))"
echo "Wine's own qasf" > "$sys/qasf.dll"
[ "$(ng3st)" = broken ] && say ok "ng3 in a Steam Play prefix: a Wine build put back over one of ours is broken" || say FAIL "ng3 prefix: replaced qasf ($(ng3st))"
ng3 > "$W/ng3.install2.log" 2>&1 || say FAIL "ng3 prefix: repair failed: $(tail -2 "$W/ng3.install2.log")"
[ "$(ng3st)" = installed ] && [ "$(keyed)" = 4 ] && say ok "ng3 in a Steam Play prefix: installing again repairs it" || say FAIL "ng3 prefix: repair ($(ng3st), $(keyed))"
last="$(ng3 --restore 2>/dev/null | tail -1)"
[ "$last" = restored ] && [ "$(ng3st)" = absent ] && [ "$(cat "$sys/d3d9.dll")" = "the prefix's own d3d9" ] \
  && [ "$(cat "$sys/qasf.dll")" = "Wine's own qasf" ] && [ ! -e "$sys/quartz.dll" ] && [ -z "$(ls "$sys" | /usr/bin/grep mgvf-stock)" ] \
  && ! /usr/bin/grep -q "NINJA GAIDEN" "$pfx/user.reg" \
  && say ok "ng3 in a Steam Play prefix: restored, the overrides gone" || say FAIL "ng3 prefix: restore ($last, $(ng3st))"

# Red Dead Online's fix switches on NotProton's Red Dead Online row (NOTPROTON_TCP_NOOPT=1 in
# the game's launch options), on 41303's runner on Rosetta, where MacGameFix keeps that row, and
# gives the Rockstar Games Launcher's window 0033's win32u.so as a runner variant the options ask for.
rh="$W/rdohome"; rc="$W/rdo/compatdata/1174180"; rp="$rc/pfx"; rg="$W/rdo/game"; rfix="$W/rdo/fixes"
rnp="$rh/Library/Application Support/notproton"; rvdf="$rh/Library/Application Support/Steam/userdata/1/config/localconfig.vdf"
mkdir -p "$rp/drive_c" "$rg" "$rnp/plugins" "$rfix" "$(dirname "$rvdf")"; : > "$rp/system.reg"; : > "$rp/user.reg"; : > "$rg/RDR2.exe"
for n in install-rdo-tcp.sh bottles.sh np-prefix-build.sh steam-launch-options.pl; do cp "$FIX/$n" "$rfix/$n"; done
rw32="$rfix/engine-27.0.0.41303-x86_64-unix-win32u.so"; echo "ours win32u.so" > "$rw32"   # as the modules catalog names it
rwin="$rh/Library/Application Support/MacGameFix/rdr2/launcher-window"; rvar="$rnp/variants/mgf-rdr2-launcher.conf"
sed -i '' 's|/bin/ps -axo comm=|/usr/bin/true|' "$rfix/steam-launch-options.pl"
printf '27.0.0.41303-fex\nCrossOver Preview 27.0.0.41303 - Rosetta\n' > "$rc/notproton-build"
printf '"UserLocalConfigStore"\n{\n\t"Software" { "Valve" { "Steam" { "apps" {\n\t\t"1174180"\n\t\t{\n\t\t\t"LaunchOptions"\t\t"NOTPROTON_ENV_WINE_TCP_NOOPT=1 %%command%%"\n\t\t}\n\t} } } }\n}\n' > "$rvdf"
rvdf0="$(cat "$rvdf")"
rdo() { HOME="$rh" MGVF_BOTTLE="$rp" /bin/bash "$rfix/install-rdo-tcp.sh" "$rg" "$@"; }
rdost() { rdo --status 2>/dev/null | /usr/bin/grep -E '^(installed|absent|half|norecipe|blocked)$' | tail -1; }
[ "$(rdost)" = absent ] && say ok "rdo: absent before" || say FAIL "rdo: absent before ($(rdost))"
! rdo > "$W/rdo1.log" 2>&1 && [ "$(cat "$rvdf")" = "$rvdf0" ] && /usr/bin/grep -q 'Red Dead Online row is not' "$W/rdo1.log" \
  && say ok "rdo: refused while NotProton has no Red Dead Online row, nothing written" || say FAIL "rdo: refused without the row"
: > "$rnp/plugin-host.dylib"; : > "$rnp/plugins/tcp-noopt.dylib"
printf '[NOTPROTON_TCP_NOOPT]\nlabel = Red Dead Online\ninject = 1\nrequires = Library/Application Support/notproton/plugins/tcp-noopt.dylib\n' > "$rnp/plugins/60-red-dead-online.conf"
: > "$rc/notproton-tcp-noopt"
[ "$(rdost)" = half ] && say ok "rdo: the switch file of the 0037 version alone is half" || say FAIL "rdo: old switch ($(rdost))"
MGVF_STATUS_ONLY=1 rdo > /dev/null 2>&1; [ "$(cat "$rvdf")" = "$rvdf0" ] \
  && say ok "rdo: MGVF_STATUS_ONLY never installs" || say FAIL "rdo: MGVF_STATUS_ONLY wrote the launch options"
rdo > "$W/rdo2.log" 2>&1 && [ "$(rdost)" = installed ] && [ ! -e "$rc/notproton-tcp-noopt" ] \
  && /usr/bin/grep -q 'NOTPROTON_TCP_NOOPT=1 ' "$rvdf" && /usr/bin/grep -q 'NOTPROTON_RUNNER_VARIANT=mgf-rdr2-launcher-window ' "$rvdf" \
  && /usr/bin/grep -q 'NOTPROTON_ENV_WINE_TCP_NOOPT=1 %command%' "$rvdf" \
  && cmp -s "$rwin/x86_64-unix/win32u.so" "$rw32" && /usr/bin/grep -qx '\[mgf-rdr2-launcher-window\]' "$rvar" \
  && /usr/bin/grep -qx "src = $rwin" "$rvar" && /usr/bin/grep -qx 'build = 27.0.0.41303-fex' "$rvar" && /usr/bin/grep -qx 'apps = 1174180' "$rvar" \
  && [ -z "$(ls -A "$rg" | /usr/bin/grep -v '^RDR2.exe$')" ] \
  && say ok "rdo: installed, the row and the Launcher window's variant on in the launch options, the variant with 0033's win32u.so, the old switch gone, nothing in the game folder" || say FAIL "rdo: install ($(rdost), $(tail -1 "$W/rdo2.log"))"
rm -rf "$rwin"
[ "$(rdost)" = half ] && rdo > /dev/null 2>&1 && [ "$(rdost)" = installed ] && cmp -s "$rwin/x86_64-unix/win32u.so" "$rw32" \
  && say ok "rdo: the Launcher window's module gone is half, and installing again brings it" || say FAIL "rdo: window repair ($(rdost))"
rm "$rnp/plugins/tcp-noopt.dylib"
[ "$(rdost)" = half ] && say ok "rdo: half when the row's library is gone" || say FAIL "rdo: half ($(rdost))"
: > "$rnp/plugins/tcp-noopt.dylib"
rvdf1="$(cat "$rvdf")"
rvars="$(HOME="$rh" /usr/bin/perl "$rfix/steam-launch-options.pl" vars 1174180 999 2>&1)"
printf '%s\n' "$rvars" | /usr/bin/grep -qx '1174180 NOTPROTON_TCP_NOOPT=1' && printf '%s\n' "$rvars" | /usr/bin/grep -qx '1174180 NOTPROTON_ENV_WINE_TCP_NOOPT=1' \
  && ! printf '%s\n' "$rvars" | /usr/bin/grep -q '^999 ' && [ "$(cat "$rvdf")" = "$rvdf1" ] \
  && say ok "launch options vars: each game's words before its program, one a line, for many games, writing nothing" || say FAIL "launch options vars ($rvars)"
# --create (2026-12-14): a game Steam has no entry for gets one holding only its LaunchOptions,
# written as the entries beside it, so a game fix's switch goes in before the game is installed.
ch="$W/slocreate"; cvdf="$ch/Library/Application Support/Steam/userdata/1/config/localconfig.vdf"; cj="$W/slocreate.json"
mkdir -p "$(dirname "$cvdf")"
printf '"UserLocalConfigStore"\n{\n\t"Software"\n\t{\n\t\t"Valve"\n\t\t{\n\t\t\t"Steam"\n\t\t\t{\n\t\t\t\t"apps"\n\t\t\t\t{\n\t\t\t\t\t"10"\n\t\t\t\t\t{\n\t\t\t\t\t\t"LastPlayed"\t\t"1"\n\t\t\t\t\t}\n\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n}\n' > "$cvdf"
cvdf0="$(cat "$cvdf")"
slo() { HOME="$ch" /usr/bin/perl "$rfix/steam-launch-options.pl" "$@"; }
cout="$(slo install 2651280 "$cj" NOTPROTON_MGF_GAME_FIX=1 2>&1)"
[ "$(cat "$cvdf")" = "$cvdf0" ] && [ ! -e "$cj" ] && case "$cout" in *"missing from Steam's user settings"*) true ;; *) false ;; esac \
  && [ "$(slo status 2651280 "$cj" NOTPROTON_MGF_GAME_FIX=1 2>&1)" = absent ] \
  && say ok "launch options: without --create a game Steam has no entry for is refused, nothing written, and status reads it absent" || say FAIL "launch options: refusal without --create ($cout)"
slo preflight 2651280 "$cj" --create NOTPROTON_MGF_GAME_FIX=1 > /dev/null 2>&1 && [ "$(cat "$cvdf")" = "$cvdf0" ] && [ ! -e "$cj" ] \
  && say ok "launch options: preflight with --create passes and writes nothing" || say FAIL "launch options: preflight --create"
cwant="$(printf '%s\n\t\t\t\t\t"2651280"\n\t\t\t\t\t{\n\t\t\t\t\t\t"LaunchOptions"\t\t"NOTPROTON_MGF_GAME_FIX=1 %%command%%"\n\t\t\t\t\t}\n%s' "$(printf '%s\n' "$cvdf0" | sed -n 1,14p)" "$(printf '%s\n' "$cvdf0" | sed -n '15,$p')")"
slo install 2651280 "$cj" --create NOTPROTON_MGF_GAME_FIX=1 > /dev/null 2>&1 && [ "$(cat "$cvdf")" = "$cwant" ] \
  && /usr/bin/grep -q '"created" : true' "$cj" && /usr/bin/grep -q '"empty" : true' "$cj" \
  && say ok "launch options: install with --create adds an entry with only the options, indented as its siblings, and journals it as created and empty" || say FAIL "launch options: install --create ($(cat "$cvdf"))"
[ "$(slo status 2651280 "$cj" NOTPROTON_MGF_GAME_FIX=1 2>&1)" = installed ] \
  && say ok "launch options: status reads the created entry as installed" || say FAIL "launch options: status after --create"
cj1="$(cat "$cj")"
slo install 2651280 "$cj" --create NOTPROTON_MGF_GAME_FIX=1 > /dev/null 2>&1 && [ "$(cat "$cvdf")" = "$cwant" ] && [ "$(cat "$cj")" = "$cj1" ] \
  && MGVF_STEAM_RUNNING=1 slo install 2651280 "$cj" --create NOTPROTON_MGF_GAME_FIX=1 > /dev/null 2>&1 \
  && say ok "launch options: install with --create again changes nothing, and so passes with Steam open" || say FAIL "launch options: --create twice"
slo restore 2651280 "$cj" NOTPROTON_MGF_GAME_FIX=1 > /dev/null 2>&1 && [ ! -e "$cj" ] \
  && [ "$(cat "$cvdf")" = "$(printf '%s\n' "$cwant" | /usr/bin/sed 's/"NOTPROTON_MGF_GAME_FIX=1 %command%"/""/')" ] \
  && say ok "launch options: restore leaves the created entry's options empty, as for options that were empty" || say FAIL "launch options: restore after --create ($(cat "$cvdf"))"
printf '"UserLocalConfigStore"\n{\n\t"Software" { "Valve" { "Steam" { } } }\n}\n' > "$cvdf"; cvdf0="$(cat "$cvdf")"
! slo install 2651280 "$cj" --create NOTPROTON_MGF_GAME_FIX=1 > /dev/null 2>&1 && [ "$(cat "$cvdf")" = "$cvdf0" ] && [ ! -e "$cj" ] \
  && printf '{\n' > "$cvdf" && ! slo install 2651280 "$cj" --create NOTPROTON_MGF_GAME_FIX=1 > /dev/null 2>&1 && [ "$(cat "$cvdf")" = '{' ] \
  && say ok "launch options: --create still refuses settings with no list of games, or a malformed file" || say FAIL "launch options: --create with no list"
# A quoted string in localconfig.vdf longer than 65534 repeats of one regular expression, as
# Steam keeps for some people (issue 419: "Complex regular subexpression recursion limit"):
# both scripts read past it, by length and by escapes, and the file comes back byte for byte.
lh="$W/slolong"; lvdf="$lh/Library/Application Support/Steam/userdata/1/config/localconfig.vdf"; lj="$W/slolong.json"
mkdir -p "$(dirname "$lvdf")" "$W/slolong-pfx"
/usr/bin/perl -e 'my $e = q{x\"} x 70000; my $p = "a" x 100000; print qq{"UserLocalConfigStore"\n{\n\t"WebStorage"\n\t{\n\t\t"escaped"\t\t"$e"\n\t\t"plain"\t\t"$p"\n\t}\n\t"Software"\n\t{\n\t\t"Valve"\n\t\t{\n\t\t\t"Steam"\n\t\t\t{\n\t\t\t\t"apps"\n\t\t\t\t{\n\t\t\t\t\t"2483190"\n\t\t\t\t\t{\n\t\t\t\t\t\t"LaunchOptions"\t\t"NOTPROTON_ROSETTA_TRAP_BOOST=1 %command%"\n\t\t\t\t\t}\n\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n}\n}' > "$lvdf"
cp "$lvdf" "$W/slolong.before"
cp "$FIX/fh6-launch-options.pl" "$rfix/fh6-launch-options.pl"; sed -i '' 's|/bin/ps -axo comm=|/usr/bin/true|' "$rfix/fh6-launch-options.pl"
lslo() { HOME="$lh" /usr/bin/perl "$rfix/steam-launch-options.pl" "$@"; }
lout="$(lslo vars 2483190 2>&1)"
[ "$lout" = "2483190 NOTPROTON_ROSETTA_TRAP_BOOST=1" ] && lslo install 2483190 "$lj" NOTPROTON_MGF_GAME_FIX=1 > /dev/null 2>&1 \
  && [ "$(lslo status 2483190 "$lj" NOTPROTON_MGF_GAME_FIX=1 2>&1)" = installed ] \
  && lslo restore 2483190 "$lj" NOTPROTON_MGF_GAME_FIX=1 > /dev/null 2>&1 && cmp -s "$lvdf" "$W/slolong.before" \
  && say ok "launch options: a string longer than 65534 repeats, plain or escaped, is read past, and install and restore give the file back byte for byte" || say FAIL "launch options: long string ($lout)"
lout="$(HOME="$lh" /usr/bin/perl "$rfix/fh6-launch-options.pl" preflight "$W/slolong-pfx" 2>&1)"
case "$lout" in *recursion*|*"Ambiguous or malformed"*) false ;; *) true ;; esac && cmp -s "$lvdf" "$W/slolong.before" \
  && say ok "fh6 launch options: the same file is read, not refused as malformed" || say FAIL "fh6 launch options: long string ($lout)"
rdo --restore > /dev/null 2>&1 && [ "$(rdost)" = absent ] && [ "$(cat "$rvdf")" = "$rvdf0" ] && [ ! -e "$rvar" ] && [ ! -e "$rwin" ] \
  && say ok "rdo: restore gives the launch options back as they were, and takes the variant out" || say FAIL "rdo: restore ($(rdost))"
mv "$rw32" "$rw32.away"
! rdo > "$W/rdo3.log" 2>&1 && /usr/bin/grep -q 'update MacGameFix' "$W/rdo3.log" && [ "$(cat "$rvdf")" = "$rvdf0" ] && [ ! -e "$rvar" ] \
  && say ok "rdo: a modules catalog without win32u.so is refused, nothing written" || say FAIL "rdo: no win32u ($(tail -1 "$W/rdo3.log"))"
mv "$rw32.away" "$rw32"
printf '27.0.0.41303-fex\nCrossOver Preview 27.0.0.41303 - FEX\n' > "$rc/notproton-build"
rout="$(rdo --status 2>&1)"
[ "$(rdost)" = blocked ] && ! rdo > /dev/null 2>&1 && [ "$(cat "$rvdf")" = "$rvdf0" ] \
  && case "$rout" in *"Why: Needs NotProton's runner for CrossOver Preview 41531, 41428 or 41303 on Rosetta; the game runs on the one for CrossOver 27.0.0.41303 (FEX). Choose the Rosetta 41428 runner for the game in NotProton, start the game once, then Scan again."*) true ;; *) false ;; esac \
  && say ok "rdo: the FEX side is blocked, says which runner it needs and what to do, and is refused" || say FAIL "rdo: FEX ($(rdost)): $rout"
# 41428's runner on Rosetta: its own win32u.so and a variant for that build.
rw32n="$rfix/engine-27.0.0.41428-x86_64-unix-win32u.so"; echo "ours win32u.so, 41428" > "$rw32n"
printf '27.0.0.41428-fex\nCrossOver 2026 12 11-ARM64 - Rosetta\n' > "$rc/notproton-build"
rdo > "$W/rdo4.log" 2>&1 && [ "$(rdost)" = installed ] && cmp -s "$rwin/x86_64-unix/win32u.so" "$rw32n" \
  && /usr/bin/grep -qx 'build = 27.0.0.41428-fex' "$rvar" && /usr/bin/grep -qx 'build = 27.0.0.41428' "$rvar" && ! /usr/bin/grep -q '41303' "$rvar" \
  && say ok "rdo on 41428: installed with 41428's win32u.so, the variant for that build" || say FAIL "rdo on 41428 ($(rdost), $(tail -1 "$W/rdo4.log"))"
printf '27.0.0.41303-fex\nCrossOver Preview 27.0.0.41303 - Rosetta\n' > "$rc/notproton-build"
[ "$(rdost)" = half ] && rdo --restore > /dev/null 2>&1 && [ "$(rdost)" = absent ] && [ "$(cat "$rvdf")" = "$rvdf0" ] \
  && say ok "rdo: back on 41303, 41428's variant is half, and restore takes it out" || say FAIL "rdo: back on 41303 ($(rdost))"
printf '27.0.0.41073-fex\nCrossOver Preview 27.0.0.41073 - Rosetta\n' > "$rc/notproton-build"
rout="$(rdo --status 2>&1)"
[ "$(rdost)" = blocked ] && ! rdo > /dev/null 2>&1 \
  && case "$rout" in *"the game runs on the one for CrossOver 27.0.0.41073 (Rosetta). Choose"*) true ;; *) false ;; esac \
  && say ok "rdo: another runner build is blocked, and refused" || say FAIL "rdo: another build ($(rdost)): $rout"
: > "$rp/cxbottle.conf"
rout="$(rdo --status 2>&1)"
[ "$(rdost)" = blocked ] && ! rdo > /dev/null 2>&1 \
  && case "$rout" in *"Why: The game runs in a CrossOver bottle, and this works only with NotProton."*) true ;; *) false ;; esac \
  && say ok "rdo: a CrossOver bottle is blocked, says why, and is refused" || say FAIL "rdo: a bottle ($(rdost)): $rout"

# Phantom Blade Zero's fix is registry values for PBZ.exe and the H.264 decoder
# in system32: tried in a fake Steam Play prefix, as NINJA GAIDEN 3's.
pfx="$W/pbzpfx"; psys="$pfx/drive_c/windows/system32"; mkdir -p "$psys"
echo "CrossOver's own msmpeg2vdec" > "$psys/msmpeg2vdec.dll"
printf 'WINE REGISTRY Version 2\n;; All keys relative to \\\\User\\\\S-1-5-21-0-0-0-1000\n\n#arch=win64\n' > "$pfx/user.reg"
touch "$pfx/system.reg"
pbzst() { MGVF_BOTTLE="$pfx" st install-pbz-fix.sh "$W/pbz"; }
pbz() { MGVF_BOTTLE="$pfx" /bin/bash "$FIX/install-pbz-fix.sh" "$W/pbz" "$@"; }
mkdir -p "$W/pbz"
[ "$(pbzst)" = absent ] && say ok "pbz in a Steam Play prefix: absent before" || say FAIL "pbz prefix: absent before ($(pbzst))"
pbz > "$W/pbz.install.log" 2>&1 || say FAIL "pbz prefix: install failed: $(tail -2 "$W/pbz.install.log")"
[ "$(pbzst)" = installed ] && /usr/bin/grep -qF '"WINE_ROSETTA_CPUID7_OR"="01800000,00400000"' "$pfx/user.reg" \
  && [ "$(/usr/bin/grep -c '"=\"native,builtin\"' "$pfx/user.reg")" = 9 ] \
  && /usr/bin/grep -qF "[Software\\\\Wine\\\\AppDefaults\\\\PBZ.exe\\\\Environment]" "$pfx/user.reg" \
  && cmp -s "$psys/msmpeg2vdec.dll" "$FIX/msmpeg2vdec-sw.dll" \
  && [ "$(cat "$psys/msmpeg2vdec.dll.mgvf-stock")" = "CrossOver's own msmpeg2vdec" ] \
  && say ok "pbz in a Steam Play prefix: the CPUID value, nine overrides and the decoder, for PBZ.exe only" || say FAIL "pbz prefix: installed ($(pbzst))"
MGVF_BOTTLE="$pfx" /bin/bash -c '. "$0/bottles.sh"; user_reg_edit "$1" delete "Software\\Wine\\AppDefaults\\PBZ.exe\\DllOverrides" "*msvcp140"' "$FIX" "$pfx"
[ "$(pbzst)" = half ] && say ok "pbz in a Steam Play prefix: a value taken out is half" || say FAIL "pbz prefix: half ($(pbzst))"
pbz > "$W/pbz.install2.log" 2>&1 && [ "$(pbzst)" = installed ] && say ok "pbz in a Steam Play prefix: installing again repairs it" || say FAIL "pbz prefix: repair ($(pbzst))"
cp "$psys/msmpeg2vdec.dll.mgvf-stock" "$psys/msmpeg2vdec.dll"
[ "$(pbzst)" = half ] && say ok "pbz in a Steam Play prefix: the decoder put back by a prefix update is half" || say FAIL "pbz prefix: decoder half ($(pbzst))"
pbz > "$W/pbz.install3.log" 2>&1 && [ "$(pbzst)" = installed ] \
  && [ "$(cat "$psys/msmpeg2vdec.dll.mgvf-stock")" = "CrossOver's own msmpeg2vdec" ] \
  && say ok "pbz in a Steam Play prefix: installing over it keeps CrossOver's file once" || say FAIL "pbz prefix: reinstall over stock ($(pbzst))"
last="$(pbz --restore 2>/dev/null | tail -1)"
[ "$last" = restored ] && [ "$(pbzst)" = absent ] && ! /usr/bin/grep -q '"WINE_ROSETTA_CPUID7_OR"\|native,builtin' "$pfx/user.reg" \
  && [ "$(cat "$psys/msmpeg2vdec.dll")" = "CrossOver's own msmpeg2vdec" ] && [ ! -e "$psys/msmpeg2vdec.dll.mgvf-stock" ] \
  && say ok "pbz in a Steam Play prefix: restored, every value gone and CrossOver's decoder back" || say FAIL "pbz prefix: restore ($last, $(pbzst))"
# A CrossOver bottle, reg.exe through a stand-in wine as for FH6's: the raw-input fix is not put in, and the
# install says why.
pcx="$W/pbzcx/CrossOver.app/Contents/SharedSupport/CrossOver"; pb="$W/pbzbottle"; mkdir -p "$pcx/bin" "$pb/drive_c/windows/system32" "$W/pbzcxgame" "$W/pbzcxhome"
printf '#!/bin/sh\nexit 0\n' > "$pcx/bin/wine"; chmod +x "$pcx/bin/wine"; : > "$pb/cxbottle.conf"
printf 'WINE REGISTRY Version 2\n' > "$pb/user.reg"; printf 'WINE REGISTRY Version 2\n' > "$pb/system.reg"
HOME="$W/pbzcxhome" MGVF_CX="$pcx" MGVF_BOTTLE="$pb" /bin/bash "$FIX/install-pbz-fix.sh" "$W/pbzcxgame" > "$W/pbzcx.install.log" 2>&1 \
  && [ "$(tail -1 "$W/pbzcx.install.log")" = installed ] && cmp -s "$pb/drive_c/windows/system32/msmpeg2vdec.dll" "$FIX/msmpeg2vdec-sw.dll" \
  && /usr/bin/grep -qx "note: the raw-input fix is not put in here: only NotProton's Game fix row loads it, and a CrossOver bottle has no such row" "$W/pbzcx.install.log" \
  && [ -z "$(ls -A "$W/pbzcxhome")" ] && [ ! -e "$W/pbzcxgame/rawinput-fix.dll" ] \
  && say ok "pbz in a CrossOver bottle: the raw-input fix is not put in, and the install says a bottle has no Game fix row" \
  || say FAIL "pbz bottle: raw-input note ($(tail -2 "$W/pbzcx.install.log" | tr '\n' ' '))"

# In a NotProton prefix the pipeline cache is MacGameFix's Pipeline cache plugin since 2026-12-15,
# which the app installs and switches on (fixes/notproton-plugins.json, notproton-rows.json): the
# fix writes no row and lays no library for it, but asks the app for the plugin
# (notproton-plugins.wanted). What an earlier install put in for it (its own descriptor and its
# switch through PBZ's journal) stays until the app has the plugin in its note
# (notproton-plugins.installed), and then comes out (the hand-over). A disposable HOME, and a copy
# of the launch-options editor that does not look for Steam.
npc="$W/pbznp"; nhome="$npc/home"; npfx="$npc/compatdata/4115450/pfx"
mkdir -p "$npfx/drive_c/windows/system32" "$nhome/Library/Application Support/notproton" "$npc/fixes"
printf 'WINE REGISTRY Version 2\n#arch=win64\n' > "$npfx/user.reg"; touch "$npfx/system.reg"
echo 27.0.0.41303-fex > "$npc/compatdata/4115450/notproton-build"
for n in install-pbz-fix.sh bottles.sh np-prefix-build.sh msmpeg2vdec-sw.dll notproton-rosetta-pipeline-cache.dylib steam-launch-options.pl notproton-plugins.sh np-plugin-pbz.conf np-plugin-shared.conf mgf-engine.dylib game-fix-row.sh mgf-game-fixes.dll rawinput-fix.dll; do cp "$FIX/$n" "$npc/fixes/$n"; done
sed -i '' 's|/bin/ps -axo comm=|/usr/bin/true|' "$npc/fixes/steam-launch-options.pl"
nvdf="$nhome/Library/Application Support/Steam/userdata/1/config/localconfig.vdf"; mkdir -p "$(dirname "$nvdf")"
printf '"UserLocalConfigStore"\n{\n\t"Software" { "Valve" { "Steam" { "apps" {\n\t\t"4115450"\n\t\t{\n\t\t\t"LaunchOptions"\t\t"D3DM_SUPPORT_DXR=0 %%command%%"\n\t\t}\n\t} } } }\n}\n' > "$nvdf"
nvdf0="$(cat "$nvdf")"
nplug="$nhome/Library/Application Support/notproton/plugins"
npst() { HOME="$nhome" MGVF_BOTTLE="$npfx" /bin/bash "$npc/fixes/install-pbz-fix.sh" "$npc/game" --status 2>/dev/null | tail -1; }
# Steam closed unless a case says otherwise: the test must not see the Steam of the Mac it runs on.
npbz() { HOME="$nhome" MGVF_BOTTLE="$npfx" MGVF_STEAM_RUNNING="${MGVF_STEAM_RUNNING:-0}" /bin/bash "$npc/fixes/install-pbz-fix.sh" "$npc/game" "$@"; }
mkdir -p "$npc/game"
npjournal="$npfx/.mgf-pbz-launch-options.json"; nplib=notproton-rosetta-pipeline-cache.dylib
ncache="$nplug/rosetta-pipeline-cache.conf"
# MacGameFix's own notes, as its app keeps them: the plugins asked for by games' fixes, and installed.
nmgf="$nhome/Library/Application Support/MacGameFix"; nwanted="$nmgf/notproton-plugins.wanted"; nnote="$nmgf/notproton-plugins.installed"
nplisted() { mkdir -p "$nmgf"; echo "NOTPROTON_MGF_PIPELINE_CACHE waiting" > "$nnote"; }
# The descriptor earlier installs wrote (its 2026-12-08 form) and their switches, put in through
# the same journal and editor as they did.
npold() {
  mkdir -p "$nplug"
  printf '%s\n' '[NOTPROTON_ROSETTA_PIPELINE_CACHE]' 'label = Rosetta pipeline cache' 'group = MacGameFix / Performance' \
    "description = Keeps the GPU code of the pipelines D3DMetal compiles in a Rosetta game, beyond Metal's 1.1 GB cache" \
    'improves = 4115450 The game recompiles its shaders each time it is launched.' 'section = dev' 'on = 1' 'inject = 1' \
    'requires = Library/Application Support/notproton/plugins/notproton-rosetta-pipeline-cache.dylib' > "$ncache"
  cp "$FIX/$nplib" "$nplug/$nplib"
  [ "$#" = 0 ] || HOME="$nhome" /usr/bin/perl "$npc/fixes/steam-launch-options.pl" install 4115450 "$npjournal" "$@" > /dev/null
}
[ "$(npst)" = absent ] && say ok "pbz in NotProton: absent before" || say FAIL "pbz NotProton: absent before ($(npst))"
npbz > "$W/pbznp.install.log" 2>&1 || say FAIL "pbz NotProton: install failed: $(tail -2 "$W/pbznp.install.log")"
[ "$(npst)" = installed ] && [ ! -e "$nplug/$nplib" ] && [ ! -e "$ncache" ] && [ "$(cat "$nvdf")" = "$nvdf0" ] \
  && [ "$(cat "$nwanted")" = "NOTPROTON_MGF_PIPELINE_CACHE 4115450" ] \
  && /usr/bin/grep -qx "  Pipeline cache: MacGameFix installs its NotProton plugin at its next look with Steam and NotProton closed, and switches it on for the game" "$W/pbznp.install.log" \
  && say ok "pbz in NotProton without Rosetta named or the plugin host: no pipeline cache of the fix's own; the install asks the app for the Pipeline cache plugin and says so" \
  || say FAIL "pbz NotProton: installed ($(npst), $(cat "$nwanted" 2>&1), $(tail -2 "$W/pbznp.install.log" | tr '\n' ' '))"
# THE HAND-OVER (the review of 2026-12-15). An earlier install on 41303 from a catalog before the
# plugin: its descriptor, our library and its journaled switch, and no ask. The fix reads half until it
# has asked for the plugin; installing again asks and leaves the earlier way, which keeps the cache
# working until the app has the plugin; then nothing changes at another install.
rm -f "$nwanted"; npold NOTPROTON_ROSETTA_PIPELINE_CACHE=1
npaskwhy="$(HOME="$nhome" MGVF_BOTTLE="$npfx" /bin/bash "$npc/fixes/install-pbz-fix.sh" "$npc/game" --status 2>&1 >/dev/null)"
npask="$(npbz 2>&1)"
npask0="$(cat "$nvdf" "$ncache" "$npjournal"; shasum -a 256 "$nplug/$nplib")"
[ "$(npst)" = installed ] && case "$npaskwhy" in *"Why: the pipeline cache is MacGameFix's Pipeline cache plugin now, and the fix has not asked for it"*) true ;; *) false ;; esac \
  && [ "$(cat "$nwanted")" = "NOTPROTON_MGF_PIPELINE_CACHE 4115450" ] && /usr/bin/grep -qF '"NOTPROTON_ROSETTA_PIPELINE_CACHE=1 D3DM_SUPPORT_DXR=0 %command%"' "$nvdf" \
  && [ -f "$ncache" ] && [ -f "$npjournal" ] && cmp -s "$nplug/$nplib" "$FIX/$nplib" \
  && case "$npask" in *"pipeline cache: what an earlier install put in stays, and keeps the cache working, until MacGameFix has put its Pipeline cache plugin in"*) true ;; *) false ;; esac \
  && npbz > /dev/null 2>&1 && [ "$(cat "$nvdf" "$ncache" "$npjournal"; shasum -a 256 "$nplug/$nplib")" = "$npask0" ] && [ "$(npst)" = installed ] \
  && say ok "pbz in NotProton: an earlier install's cache without the plugin asked for reads half; installing again asks for it and keeps the earlier cache, switch, descriptor and library, until the app has the plugin" \
  || say FAIL "pbz NotProton: hand-over, before the plugin ($(npst), $(printf '%s' "$npaskwhy" | tr '\n' ' '), $(printf '%s' "$npask" | tail -3 | tr '\n' ' '))"
# The removal inside an install that moves the fix to NotProton's row (game-fix-row.sh, GFR_MOVING) keeps
# the earlier cache while the plugin is not listed, as that install's cache_install does; a removal
# of the fix takes it out (below, once listed).
GFR_INNER=1 GFR_MOVING=1 npbz --restore > /dev/null 2>&1
[ "$(cat "$nvdf" "$ncache" "$npjournal"; shasum -a 256 "$nplug/$nplib")" = "$npask0" ] && npbz > /dev/null 2>&1 && [ "$(npst)" = installed ] \
  && say ok "pbz in NotProton: moved to the row's way before the app has the plugin, the earlier cache stays" \
  || say FAIL "pbz NotProton: hand-over, a move ($(npst), $(/usr/bin/grep LaunchOptions "$nvdf"))"
# The app took the plugin up (its note lists it): now the earlier switch reads half, says why, and with
# Steam open the install refuses before it changes anything.
nplisted
npoldwhy="$(HOME="$nhome" MGVF_BOTTLE="$npfx" /bin/bash "$npc/fixes/install-pbz-fix.sh" "$npc/game" --status 2>&1 >/dev/null)"
npopen="$(MGVF_STEAM_RUNNING=1 npbz 2>&1)" && npopenrc=0 || npopenrc=$?
[ "$(npst)" = half ] && case "$npoldwhy" in *"Why: the Pipeline cache plugin takes the place of the switch an earlier install put in the game's launch options"*) true ;; *) false ;; esac \
  && [ "$npopenrc" = 1 ] && case "$npopen" in *"Quit Steam first: the switch an earlier install put in for the pipeline cache comes out"*) true ;; *) false ;; esac \
  && /usr/bin/grep -qF '"NOTPROTON_ROSETTA_PIPELINE_CACHE=1 D3DM_SUPPORT_DXR=0 %command%"' "$nvdf" && [ -f "$ncache" ] \
  && say ok "pbz in NotProton: once the app lists the plugin, an earlier install's cache switch reads half and says why, and with Steam open the install refuses (1, from the window) before it changes anything" \
  || say FAIL "pbz NotProton: old switch half ($(npst), $npopenrc, $(printf '%s' "$npoldwhy" | tr '\n' ' '), $(printf '%s' "$npopen" | tail -2 | tr '\n' ' '))"
# The agent's install, having found Steam closed (MGVF_HOST_MUST_BE_CLOSED): Steam opened since is 75,
# which has the game wait for Steam to close, and nothing changes (review of 2026-12-15).
npagent="$(MGVF_HOST_MUST_BE_CLOSED=1 MGVF_STEAM_RUNNING=1 npbz 2>&1)" && npagentrc=0 || npagentrc=$?
[ "$npagentrc" = 75 ] && /usr/bin/grep -qF '"NOTPROTON_ROSETTA_PIPELINE_CACHE=1 D3DM_SUPPORT_DXR=0 %command%"' "$nvdf" && [ -f "$ncache" ] && [ -f "$npjournal" ] \
  && say ok "pbz in NotProton: for the agent, Steam opened since it looked refuses the earlier switch's removal with 75 and changes nothing" \
  || say FAIL "pbz NotProton: agent with Steam open ($npagentrc, $(printf '%s' "$npagent" | tail -2 | tr '\n' ' '))"
npmig="$(npbz 2>&1)"
[ "$(npst)" = installed ] && [ "$(cat "$nvdf")" = "$nvdf0" ] && [ ! -e "$npjournal" ] && [ ! -e "$ncache" ] && [ ! -e "$nplug/$nplib" ] \
  && case "$npmig" in *"pipeline cache: the switch an earlier install put in the game's launch options is taken out"*"rosetta-pipeline-cache.conf, an earlier install's descriptor, taken out"*) true ;; *) false ;; esac \
  && [ "$(cat "$nwanted")" = "NOTPROTON_MGF_PIPELINE_CACHE 4115450" ] \
  && say ok "pbz in NotProton: with the plugin listed, installing again takes the earlier switch, descriptor and library out where no row loads the cache, and asks for the plugin once" \
  || say FAIL "pbz NotProton: migration off the rows ($(npst), $(printf '%s' "$npmig" | tail -3 | tr '\n' ' '))"
# An earlier install on 41428 on Rosetta: the classic-only switch too.
npold NOTPROTON_ROSETTA_PIPELINE_CACHE=1 NOTPROTON_ROSETTA_PIPELINE_CACHE_CLASSIC_ONLY=1
[ "$(npst)" = half ] && npbz > /dev/null 2>&1 && [ "$(npst)" = installed ] && [ "$(cat "$nvdf")" = "$nvdf0" ] && [ ! -e "$ncache" ] \
  && say ok "pbz in NotProton: an earlier classic-only switch comes out with the cache's" || say FAIL "pbz NotProton: old classic-only switch ($(npst))"
# THE CLASSIC-ONLY SWITCH (review of 2026-12-15, defect 1). A library from before classic only was its
# default (no _FULL in it: here a fixture, ours by CACHE_EARLIER) runs the full mode without
# _CLASSIC_ONLY=1. Where the old key's switch comes out with it (the journal put both in), nothing
# loads that library for the game, and both go.
printf 'fixture\000NOTPROTON_ROSETTA_PIPELINE_CACHE_CLASSIC_ONLY\000' > "$W/pbz-fulldefault.dylib"
npfullsum="$(shasum -a 256 "$W/pbz-fulldefault.dylib" | cut -d' ' -f1)"
cp "$npc/fixes/install-pbz-fix.sh" "$W/install-pbz-fix.saved"
sed -i '' "s/^CACHE_EARLIER=\"/CACHE_EARLIER=\"$npfullsum /" "$npc/fixes/install-pbz-fix.sh"
npold NOTPROTON_ROSETTA_PIPELINE_CACHE=1 NOTPROTON_ROSETTA_PIPELINE_CACHE_CLASSIC_ONLY=1; cp "$W/pbz-fulldefault.dylib" "$nplug/$nplib"
npbz > /dev/null 2>&1 && [ "$(npst)" = installed ] && [ "$(cat "$nvdf")" = "$nvdf0" ] && [ ! -e "$npjournal" ] && [ ! -e "$ncache" ] && [ ! -e "$nplug/$nplib" ] \
  && say ok "pbz in NotProton: with a full-mode-default library and both old switches the journal's, both come out, and the descriptor and that library with them" \
  || say FAIL "pbz NotProton: classic-only out with an old library ($(npst), $(/usr/bin/grep LaunchOptions "$nvdf"))"
# Where the old key's switch is the person's (in the options before the install's journal) and a row of
# that key still loads such a library: the classic-only switch stays, alone in the journal, and the fix
# reads installed; by the install and by the removal.
sed -i '' 's/"D3DM_SUPPORT_DXR=0 %command%"/"NOTPROTON_ROSETTA_PIPELINE_CACHE=1 D3DM_SUPPORT_DXR=0 %command%"/' "$nvdf"
npold NOTPROTON_ROSETTA_PIPELINE_CACHE=1 NOTPROTON_ROSETTA_PIPELINE_CACHE_CLASSIC_ONLY=1; cp "$W/pbz-fulldefault.dylib" "$nplug/$nplib"
npkeep="$(npbz 2>&1)"
[ "$(npst)" = installed ] && /usr/bin/grep -qF '"NOTPROTON_ROSETTA_PIPELINE_CACHE_CLASSIC_ONLY=1 NOTPROTON_ROSETTA_PIPELINE_CACHE=1 D3DM_SUPPORT_DXR=0 %command%"' "$nvdf" \
  && [ -f "$npjournal" ] && /usr/bin/grep -q CLASSIC_ONLY "$npjournal" && ! /usr/bin/grep -q '"NOTPROTON_ROSETTA_PIPELINE_CACHE"' "$npjournal" && [ -f "$ncache" ] && [ -f "$nplug/$nplib" ] \
  && case "$npkeep" in *"note: NOTPROTON_ROSETTA_PIPELINE_CACHE_CLASSIC_ONLY=1, which an earlier install put in, stays"*) true ;; *) false ;; esac \
  && npbz --restore > /dev/null 2>&1 && /usr/bin/grep -q 'NOTPROTON_ROSETTA_PIPELINE_CACHE_CLASSIC_ONLY=1 ' "$nvdf" && [ -f "$npjournal" ] && [ "$(npst)" = absent ] \
  && say ok "pbz in NotProton: beside the person's old cache switch and a full-mode-default library, the classic-only switch stays, by the install and the removal, and the fix reads installed, then absent" \
  || say FAIL "pbz NotProton: classic-only kept ($(npst), $(/usr/bin/grep LaunchOptions "$nvdf"), $(printf '%s' "$npkeep" | tail -3 | tr '\n' ' '))"
# The library replaced by one whose default is classic only (as the plugin's install does): nothing needs
# the switch any more, the fix reads half and says why, and installing again takes it out.
npbz > /dev/null 2>&1; cp "$FIX/$nplib" "$nplug/$nplib"
npkeepwhy="$(HOME="$nhome" MGVF_BOTTLE="$npfx" /bin/bash "$npc/fixes/install-pbz-fix.sh" "$npc/game" --status 2>&1 >/dev/null)"
npbz > /dev/null 2>&1
[ "$(npst)" = installed ] && ! /usr/bin/grep -q CLASSIC_ONLY "$nvdf" && /usr/bin/grep -q 'NOTPROTON_ROSETTA_PIPELINE_CACHE=1 ' "$nvdf" && [ ! -e "$npjournal" ] \
  && case "$npkeepwhy" in *"put NOTPROTON_ROSETTA_PIPELINE_CACHE_CLASSIC_ONLY=1 in the game's launch options, and nothing needs it there any more"*) true ;; *) false ;; esac \
  && say ok "pbz in NotProton: once the library's default is classic only, the kept switch reads half and the next install takes it out, the person's switch left" \
  || say FAIL "pbz NotProton: kept classic-only out ($(npst), $(/usr/bin/grep LaunchOptions "$nvdf"), $(printf '%s' "$npkeepwhy" | tr '\n' ' '))"
sed -i '' 's/NOTPROTON_ROSETTA_PIPELINE_CACHE=1 //' "$nvdf"; cp "$W/install-pbz-fix.saved" "$npc/fixes/install-pbz-fix.sh"
npbz > /dev/null 2>&1
[ "$(cat "$nvdf")" = "$nvdf0" ] && [ ! -e "$ncache" ] && [ ! -e "$nplug/$nplib" ] && [ "$(npst)" = installed ] \
  || say FAIL "pbz NotProton: after the classic-only cases ($(npst), $(/usr/bin/grep LaunchOptions "$nvdf"))"
# The descriptor of an earlier install while a game still has the old switch on (the person's, with no
# journal): it stays, and so does the library it loads.
npold
sed -i '' 's/"D3DM_SUPPORT_DXR=0 %command%"/"NOTPROTON_ROSETTA_PIPELINE_CACHE=1 D3DM_SUPPORT_DXR=0 %command%"/' "$nvdf"
npkept="$(npbz 2>&1)"
[ "$(npst)" = installed ] && [ -f "$ncache" ] && cmp -s "$nplug/$nplib" "$FIX/$nplib" && /usr/bin/grep -q 'NOTPROTON_ROSETTA_PIPELINE_CACHE=1 ' "$nvdf" \
  && case "$npkept" in *"rosetta-pipeline-cache.conf, an earlier install's, stays: NOTPROTON_ROSETTA_PIPELINE_CACHE=1 is still in a game's launch options"*) true ;; *) false ;; esac \
  && case "$npkept" in *"note: NOTPROTON_ROSETTA_PIPELINE_CACHE=1 in the game's launch options was not put there by MacGameFix"*) true ;; *) false ;; esac \
  && say ok "pbz in NotProton: an earlier descriptor stays while a switch of its key is on, and the install says so" \
  || say FAIL "pbz NotProton: old descriptor in use ($(npst), $(printf '%s' "$npkept" | tail -3 | tr '\n' ' '))"
# The person's own row for the cache and their switch: theirs, both left and named, by the install and the
# restore; the library stays while their descriptor names it.
printf '[NOTPROTON_ROSETTA_PIPELINE_CACHE]\nlabel = mine\ninject = 1\nrequires = /abs/notproton-rosetta-pipeline-cache.dylib\n' > "$ncache"
npown="$(npbz 2>&1)"
[ "$(npst)" = installed ] && /usr/bin/grep -q '^label = mine$' "$ncache" && [ -f "$nplug/$nplib" ] && /usr/bin/grep -q 'NOTPROTON_ROSETTA_PIPELINE_CACHE=1 ' "$nvdf" \
  && case "$npown" in *"note: plugins/rosetta-pipeline-cache.conf, not MacGameFix's, has a pipeline cache row of its own (NOTPROTON_ROSETTA_PIPELINE_CACHE) for the same library; it is left as it is"*) true ;; *) false ;; esac \
  && npbz --restore > /dev/null 2>&1 && /usr/bin/grep -q '^label = mine$' "$ncache" && [ -f "$nplug/$nplib" ] && /usr/bin/grep -q 'NOTPROTON_ROSETTA_PIPELINE_CACHE=1 ' "$nvdf" \
  && say ok "pbz in NotProton: the person's own cache row and switch are left and named, by the install and the restore" \
  || say FAIL "pbz NotProton: the person's row ($(npst), $(printf '%s' "$npown" | tail -3 | tr '\n' ' '))"
npbz --restore > /dev/null 2>&1; sed -i '' 's/NOTPROTON_ROSETTA_PIPELINE_CACHE=1 //' "$nvdf"; rm -f "${ncache:?}" "${nplug:?}/${nplib:?}"
[ "$(cat "$nvdf")" = "$nvdf0" ] && [ "$(npst)" = absent ] && say ok "pbz in NotProton: restored as before" || say FAIL "pbz NotProton: restore ($(npst))"
# On 41303 on Rosetta, with NotProton's plugin host: PBZ also takes the shared "Engine fixes"
# row (0017, 0019 and 0020 from mgf-engine.dylib); the pipeline cache is still the plugin's.
[ ! -e "$nplug/mgf-4115450.uses" ] && say ok "pbz in NotProton without the plugin host or Rosetta named: no Engine fixes row" \
  || say FAIL "pbz NotProton: a row without the host"
printf '27.0.0.41303-fex\nCrossOver 2026 11 11-ARM64 - Rosetta\n' > "$npc/compatdata/4115450/notproton-build"
echo host > "$nhome/Library/Application Support/notproton/plugin-host.dylib"
npbzr() { MGVF_NOTPROTON_VERSION=1.3.1 MGVF_STEAM_RUNNING=0 npbz "$@"; }
npstr() { HOME="$nhome" MGVF_BOTTLE="$npfx" MGVF_NOTPROTON_VERSION=1.3.1 MGVF_STEAM_RUNNING=0 /bin/bash "$npc/fixes/install-pbz-fix.sh" "$npc/game" --status 2>/dev/null | tail -1; }
[ "$(npstr)" = absent ] && say ok "pbz in NotProton on 41303 Rosetta: absent before" || say FAIL "pbz rows: absent before ($(npstr))"
npout="$(MGVF_NOTPROTON_MINIMUM=1.3.0 MGVF_NOTPROTON_VERSION=1.2.9 MGVF_STEAM_RUNNING=0 npbz 2>&1)" && nprc=0 || nprc=$?
[ "$nprc" != 0 ] && printf '%s' "$npout" | /usr/bin/grep -q "NotProton 1.2.9 is older than 1.3.0" && [ "$(npstr)" = absent ] && [ ! -e "$nplug/mgf-4115450.conf" ] \
  && say ok "pbz in NotProton: a game's rows are not put into a NotProton older than the minimum" || say FAIL "pbz rows: an older NotProton ($nprc, $(printf '%s' "$npout" | tail -2 | tr '\n' ' '))"
( export MGVF_NOTPROTON_VERSION=1.2.9 MGVF_NOTPROTON_MINIMUM=; . "$FIX/notproton-plugins.sh"; ! np_too_old 2>/dev/null ) \
  && ( export MGVF_NOTPROTON_VERSION=1.3.1; unset MGVF_NOTPROTON_MINIMUM; . "$FIX/notproton-plugins.sh"; [ "$(np_minimum)" = 1.3.1 ] && ! np_too_old 2>/dev/null ) \
  && ( export MGVF_NOTPROTON_VERSION=1.3.0; unset MGVF_NOTPROTON_MINIMUM; . "$FIX/notproton-plugins.sh"; np_too_old 2>/dev/null ) \
  && say ok "the minimum is the table's oldest (1.3.1): 1.3.0 is too old, 1.3.1 is not, and with no minimum to read nothing is refused" || say FAIL "np_too_old: the table's minimum"
( export MGVF_NOTPROTON_VERSION=1.2.9; . "$FIX/notproton-plugins.sh"; [ "$(np_records_max)" = 32 ] ) \
  && ( export MGVF_NOTPROTON_VERSION=1.3.1; . "$FIX/notproton-plugins.sh"; [ "$(np_records_max)" = 512 ] ) \
  && ( export MGVF_NOTPROTON_VERSION=1.3.0-local.1; . "$FIX/notproton-plugins.sh"; [ "$(np_records_max)" = 512 ] ) \
  && say ok "NotProton reads 512 plugin rows from 1.3.0 and 32 before" || say FAIL "np_records_max: 32 before 1.3.0, 512 from it"
# NotProton's version is what its last install into Steam wrote (install-build.json), before any app's.
nvh="$W/npversion-home"; mkdir -p "$nvh/Library/Application Support/notproton" "$nvh/Applications/NotProton.app/Contents"
printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleShortVersionString</key><string>1.3.5</string></dict></plist>\n' > "$nvh/Applications/NotProton.app/Contents/Info.plist"
printf '{"version":"1.2.9","builtAt":1797000000}\n' > "$nvh/Library/Application Support/notproton/install-build.json"
( export HOME="$nvh"; unset MGVF_NOTPROTON_VERSION MGVF_NOTPROTON_MINIMUM; . "$FIX/notproton-plugins.sh"; [ "$(np_version)" = 1.2.9 ] && np_too_old 2>/dev/null ) \
  && ( export HOME="$nvh" MGVF_NOTPROTON_VERSION=1.3.0; . "$FIX/notproton-plugins.sh"; [ "$(np_version)" = 1.3.0 ] ) \
  && /bin/rm "$nvh/Library/Application Support/notproton/install-build.json" \
  && ( export HOME="$nvh"; unset MGVF_NOTPROTON_VERSION; . "$FIX/notproton-plugins.sh"; v="$(np_version)"; [ -n "$v" ] && [ "$v" != 1.2.9 ] ) \
  && say ok "NotProton's version is what its last install wrote, before its app's; with no record, an app's" || say FAIL "np_version: the install record first"
npbzr > "$W/pbzrows.install.log" 2>&1 && [ "$(npstr)" = installed ] \
  && cmp -s "$nplug/mgf-engine.dylib" "$FIX/mgf-engine.dylib" && [ ! -e "$nplug/$nplib" ] \
  && /usr/bin/grep -q '^# shared rows: NOTPROTON_MGF_ENGINE$' "$nplug/mgf-4115450.uses" \
  && /usr/bin/grep -qxF '[NOTPROTON_MGF_ENGINE]' "$nplug/mgf-shared.conf" && ! /usr/bin/grep -q 'PIPELINE_CACHE\|pipeline-cache' "$nplug/mgf-shared.conf" \
  && ! /usr/bin/grep -q '^apps' "$nplug/mgf-shared.conf" && ! /usr/bin/grep -q '^section' "$nplug/mgf-shared.conf" \
  && /usr/bin/grep -qF '"NOTPROTON_MGF_ENGINE=1 D3DM_SUPPORT_DXR=0 %command%"' "$nvdf" \
  && [ ! -e "$ncache" ] && ! /usr/bin/grep -q 'PIPELINE_CACHE' "$nvdf" \
  && /usr/bin/grep -qx "  Pipeline cache: MacGameFix's NotProton plugin is installed, and MacGameFix switches it on for the game once" "$W/pbzrows.install.log" \
  && say ok "pbz in NotProton on 41303 Rosetta: the shared Engine fixes row, its library and its switch; no pipeline cache row, library or switch of the fix's, and the install names the plugin" \
  || say FAIL "pbz rows: install ($(npstr), $(tail -3 "$W/pbzrows.install.log" | tr '\n' ' '))"
rm -f "${nplug:?}/mgf-shared.conf"
[ "$(npstr)" = half ] && say ok "pbz in NotProton on 41303 Rosetta: the shared row missing is half" || say FAIL "pbz rows: missing row ($(npstr))"
npbzr > /dev/null 2>&1 && [ "$(npstr)" = installed ] && say ok "pbz in NotProton on 41303 Rosetta: installing again puts it back" || say FAIL "pbz rows: repair ($(npstr))"
# THE PLUGIN IN PLACE (the app's install: mgf-pipeline-cache.conf, the library, the switch from the table
# of rows). The fix changes none of it, by the install or the removal, and says the row is there.
npplugrow() { printf '%s\n' '[NOTPROTON_MGF_PIPELINE_CACHE]' 'label = Pipeline cache' 'group = MacGameFix / Performance' \
  "description = Games on D3DMetal compile their shaders again at every start once Metal's own shader cache is full; games not on D3DMetal are not helped." \
  'on = 1' 'inject = 1' 'tools = notproton-fex-rosetta*' 'tools = notproton-preview*' 'requires = Library/Application Support/notproton/plugins/notproton-rosetta-pipeline-cache.dylib' > "$nplug/mgf-pipeline-cache.conf"
  cp "$FIX/$nplib" "$nplug/$nplib"; }
npplugrow; sed -i '' 's/"NOTPROTON_MGF_ENGINE=1 /"NOTPROTON_MGF_PIPELINE_CACHE=1 NOTPROTON_MGF_ENGINE=1 /' "$nvdf"
npplug0="$(cat "$nplug/mgf-pipeline-cache.conf"; shasum -a 256 "$nplug/$nplib"; /usr/bin/grep -o 'NOTPROTON_MGF_PIPELINE_CACHE=1' "$nvdf")"
npplugout="$(npbzr 2>&1)"
[ "$(npstr)" = installed ] && [ "$(cat "$nplug/mgf-pipeline-cache.conf"; shasum -a 256 "$nplug/$nplib"; /usr/bin/grep -o 'NOTPROTON_MGF_PIPELINE_CACHE=1' "$nvdf")" = "$npplug0" ] \
  && ! /usr/bin/grep -q PIPELINE_CACHE "$nplug/mgf-shared.conf" && ! /usr/bin/grep -q PIPELINE_CACHE "$nplug/mgf-4115450.uses" \
  && case "$npplugout" in *"Pipeline cache: MacGameFix's NotProton plugin is installed, and MacGameFix switches it on for the game once"*) true ;; *) false ;; esac \
  && npbzr --restore > /dev/null 2>&1 && [ "$(cat "$nplug/mgf-pipeline-cache.conf"; shasum -a 256 "$nplug/$nplib"; /usr/bin/grep -o 'NOTPROTON_MGF_PIPELINE_CACHE=1' "$nvdf")" = "$npplug0" ] \
  && say ok "pbz in NotProton: the Pipeline cache plugin in place is left as it is by the fix's install and removal, row, library and switch, and is the one row for the cache" \
  || say FAIL "pbz NotProton: beside the plugin ($(npstr), $(printf '%s' "$npplugout" | tail -3 | tr '\n' ' '))"
# An earlier install's switch and descriptor beside the plugin: they come out, the plugin's row and its
# library (which its row names) stay.
npold NOTPROTON_ROSETTA_PIPELINE_CACHE=1; npplugrow
npmig="$(npbzr 2>&1)"
[ "$(npstr)" = installed ] && [ ! -e "$ncache" ] && [ ! -e "$npjournal" ] && cmp -s "$nplug/$nplib" "$FIX/$nplib" && [ -f "$nplug/mgf-pipeline-cache.conf" ] \
  && ! /usr/bin/grep -q 'ROSETTA_PIPELINE' "$nvdf" && /usr/bin/grep -q 'NOTPROTON_MGF_PIPELINE_CACHE=1 ' "$nvdf" \
  && case "$npmig" in *"is taken out"*"an earlier install's descriptor, taken out"*) true ;; *) false ;; esac \
  && npbzr --restore > /dev/null 2>&1 && [ -f "$nplug/$nplib" ] && [ -f "$nplug/mgf-pipeline-cache.conf" ] \
  && say ok "pbz in NotProton on 41303 Rosetta: an earlier install's switch and descriptor come out beside the plugin, whose row and library stay" \
  || say FAIL "pbz rows: migration beside the plugin ($(npstr), $(printf '%s' "$npmig" | tail -3 | tr '\n' ' '))"
rm -f "$nplug/mgf-pipeline-cache.conf" "${nplug:?}/${nplib:?}"; sed -i '' 's/NOTPROTON_MGF_PIPELINE_CACHE=1 //' "$nvdf"
# 41428 on Rosetta and FEX: the same, nothing of the cache's.
npbuild="$npc/compatdata/4115450/notproton-build"
printf '27.0.0.41428-fex\nCrossOver 2026 12 11-ARM64 - Rosetta\n' > "$npbuild"
npold NOTPROTON_ROSETTA_PIPELINE_CACHE=1 NOTPROTON_ROSETTA_PIPELINE_CACHE_CLASSIC_ONLY=1
npbzr > /dev/null 2>&1 && [ "$(npstr)" = installed ] && ! /usr/bin/grep -q 'PIPELINE_CACHE' "$nvdf" && [ ! -e "$ncache" ] && [ ! -e "$nplug/$nplib" ] \
  && say ok "pbz 41428 Rosetta: an earlier install's classic-only switches come out, and nothing of the cache goes in" || say FAIL "pbz 41428 Rosetta: cache ($(npstr))"
npbzr --restore > /dev/null 2>&1
printf '27.0.0.41428-fex\nCrossOver 2026 12 11-ARM64 - FEX\n' > "$npbuild"
npbzr > /dev/null 2>&1 && ! /usr/bin/grep -q PIPELINE_CACHE "$nvdf" && [ ! -e "$nplug/$nplib" ] \
  && say ok "pbz 41428 FEX: nothing of the cache" || say FAIL "pbz 41428 FEX: cache ($(npstr))"
# The ask itself (np_plugin_want): one line a game, said as it stands: to come, removed by the player
# since (the app marked the line done and its note no longer lists it), installed.
( export HOME="$W/npwant-home"; . "$FIX/notproton-plugins.sh"
  np_plugin_want NOTPROTON_X 1 X | /usr/bin/grep -q "X: MacGameFix installs its NotProton plugin at its next look" \
  && np_plugin_want NOTPROTON_X 1 X >/dev/null && [ "$(cat "$NP_WANTED")" = "NOTPROTON_X 1" ] \
  && printf 'NOTPROTON_X 1 done\n' > "$NP_WANTED" && np_plugin_want NOTPROTON_X 1 X | /usr/bin/grep -q "^note: X, MacGameFix's NotProton plugin, was removed since the fix asked for it" \
  && [ "$(cat "$NP_WANTED")" = "NOTPROTON_X 1 done" ] && np_plugin_want NOTPROTON_X 2 X >/dev/null && [ "$(/usr/bin/grep -c . "$NP_WANTED")" = 2 ] \
  && echo "NOTPROTON_X 1.0.0" > "$NP_INSTALLED_NOTE" && np_plugin_want NOTPROTON_X 1 X | /usr/bin/grep -q "X: MacGameFix's NotProton plugin is installed" \
  && np_plugin_listed NOTPROTON_X && ! np_plugin_listed NOTPROTON_X_OTHER ) \
  && say ok "a game's fix asks the app for a plugin once a game, and says whether it is to come, was removed, or is installed" || say FAIL "np_plugin_want"
npbzr --restore > /dev/null 2>&1
printf '27.0.0.41303-fex\nCrossOver 2026 11 11-ARM64 - Rosetta\n' > "$npbuild"
npbzr > /dev/null 2>&1 && [ "$(npstr)" = installed ] || say FAIL "pbz: reinstall after the 41428 cases ($(npstr))"
# No release of NotProton has the plugin host yet (1.2.9): without it the row's library
# arms nothing, so the fix is not complete and says so, rather than reading installed.
nphost="$nhome/Library/Application Support/notproton/plugin-host.dylib"; mv "$nphost" "$nphost.away"
npwhy="$(HOME="$nhome" MGVF_BOTTLE="$npfx" MGVF_NOTPROTON_VERSION=1.3.1 MGVF_STEAM_RUNNING=0 /bin/bash "$npc/fixes/install-pbz-fix.sh" "$npc/game" --status 2>&1)"
[ "$(npstr)" = half ] && case "$npwhy" in *"Why: everything else is in place, but NotProton's plugin host is not installed"*"NotProton 1.3.0 and later have the plugin host"*) true ;; *) false ;; esac \
  && npbzr > "$W/pbzrows.nohost.log" 2>&1 && /usr/bin/grep -q "^note: not complete: NotProton's plugin host is not installed" "$W/pbzrows.nohost.log" \
  && ! /usr/bin/grep -q 'put the Rosetta improvement in it' "$W/pbzrows.nohost.log" && [ "$(npstr)" = half ] \
  && say ok "pbz in NotProton on 41303 Rosetta without the plugin host: half, the status and the install say the host is missing and that NotProton has it from 1.3.0" \
  || say FAIL "pbz rows: no host ($(npstr), $(printf '%s' "$npwhy" | tr '\n' ' '), $(tail -2 "$W/pbzrows.nohost.log" | tr '\n' ' '))"
mv "$nphost.away" "$nphost"
[ "$(npstr)" = installed ] && say ok "pbz in NotProton on 41303 Rosetta: with the plugin host back, installed" || say FAIL "pbz rows: host back ($(npstr))"
# The games a row is for (needed_for, improves) are written only where every NotProton in Steam
# reads the fields, which each tool's run script says. For one that does not, the rows are what
# they were before the fields existed: it refuses a row with a field it does not know.
nshared0="$(printf '%s\n' '# MacGameFix writes this file for the games whose fixes use its rows, and removes it with the last of them; edits do not last.' \
  '[NOTPROTON_MGF_ENGINE]' 'label = Engine fixes (MacGameFix)' \
  "description = Denuvo games released in October 2026 or later don't run under Rosetta CrossOver." \
  'on = 1' 'inject = 1' 'requires = Library/Application Support/notproton/plugins/mgf-engine.dylib' 'tools = notproton-fex-rosetta*' 'tools = notproton-preview*')"
nshared="$nplug/mgf-shared.conf"
[ "$(cat "$nshared")" = "$nshared0" ] && [ ! -e "$ncache" ] \
  && say ok "pbz in NotProton: with no NotProton that reads needed_for and improves, the rows are written as before the fields" \
  || say FAIL "pbz rows: the rows without the fields ($(cat "$nshared" | tr '\n' '|'))"
ntool="$nhome/Library/Application Support/Steam/compatibilitytools.d"; mkdir -p "$ntool/notproton-a"
nrun() { printf '      split("label description section on off depends requires inject env tools type choice default apps patch%s", f, " ")\n' "$2" > "$ntool/$1/run"; }
nrun notproton-a " group improves needed_for"
[ "$(npstr)" = half ] && npbzr > /dev/null 2>&1 && [ "$(npstr)" = installed ] \
  && /usr/bin/grep -qx 'needed_for = 4115450 The game never opens a window.' "$nshared" && /usr/bin/grep -qx 'needed_for = 3059520 The game crashes about a minute after it starts.' "$nshared" \
  && /usr/bin/grep -qx 'needed_for = 4315530 The game closes a few seconds after it starts.' "$nshared" \
  && /usr/bin/grep -qx 'needed_for = 4084710 The game does not start.' "$nshared" \
  && /usr/bin/grep -qx 'needed_for = 429660 The game closes right after it starts.' "$nshared" \
  && [ "$(/usr/bin/grep -c '^needed_for = ' "$nshared")" = 8 ] && [ "$(/usr/bin/grep -c '^improves = ' "$nshared")" = 1 ] \
  && /usr/bin/grep -qx 'improves = 2483190 Online sessions do not connect, and an idle timer thread keeps a processor busy.' "$nshared" \
  && [ "$(/usr/bin/grep -vE '^(needed_for|improves) = ' "$nshared")" = "$nshared0" ] \
  && say ok "pbz in NotProton: a NotProton that reads the fields gets the games each row is for, Engine fixes for every game it has a fix for, and nothing else changes" \
  || say FAIL "pbz rows: the games a row is for ($(npstr), $(cat "$nshared" | tr '\n' '|'))"
! /usr/bin/awk '/^\[/ { delete seen } /^(needed_for|improves) = / { if ($3 in seen) bad = 1; seen[$3] = 1; if (length($0) - index($0, $3) - length($3) > 200) bad = 1 } /^type = / { typed = 1 } END { exit !(bad || typed) }' "$nshared" \
  && say ok "pbz in NotProton: no game is named twice in a row, no sentence is past NotProton's 200 characters, and no such row has a type" \
  || say FAIL "pbz rows: a row NotProton would refuse ($(cat "$nshared" | tr '\n' '|'))"
mkdir -p "$ntool/notproton-b"; nrun notproton-b " group"
[ "$(npstr)" = half ] && npbzr > /dev/null 2>&1 && [ "$(npstr)" = installed ] && [ "$(cat "$nshared")" = "$nshared0" ] \
  && say ok "pbz in NotProton: one NotProton in Steam that does not read the fields, and the rows are as before them again" \
  || say FAIL "pbz rows: one NotProton without the fields ($(npstr), $(cat "$nshared" | tr '\n' '|'))"
nrun notproton-b " group improves"
npbzr > /dev/null 2>&1 && [ "$(npstr)" = installed ] && ! /usr/bin/grep -q '^needed_for' "$nshared" && [ "$(/usr/bin/grep -c '^improves = ' "$nshared")" = 1 ] \
  && /usr/bin/grep -q '^improves = 2483190 ' "$nshared" \
  && say ok "pbz in NotProton: a field only some NotProton reads is left out, the one they all read is written" \
  || say FAIL "pbz rows: improves alone ($(npstr), $(cat "$nshared" | tr '\n' '|'))"
printf '[NOTPROTON_ROSETTA_PIPELINE_CACHE]\nlabel = mine\ninject = 1\nrequires = Library/Application Support/notproton/plugins/notproton-rosetta-pipeline-cache.dylib\n' > "$ncache"
npbzr > /dev/null 2>&1 && /usr/bin/grep -q '^label = mine$' "$ncache" && ! /usr/bin/grep -q '^improves' "$ncache" && [ "$(npstr)" = installed ] \
  && ! /usr/bin/grep -q PIPELINE_CACHE "$nshared" \
  && say ok "pbz in NotProton: a pipeline cache descriptor the user wrote is left as it is, and no row of the fix's goes beside it" || say FAIL "pbz rows: the user's descriptor ($(cat "$ncache" | tr '\n' '|'))"
rm -f "${ncache:?}"
# A shared row that is not on every game's page names only the games whose fix uses it.
nrun notproton-b " group improves needed_for"
( HOME="$nhome"; . "$npc/fixes/notproton-plugins.sh"
  printf '%s\n' '# every game = NOTPROTON_MGF_ALL' '[NOTPROTON_MGF_ALL]' 'label = All' 'improves = 111 One.' 'needed_for = 222 Two.' \
    '[NOTPROTON_MGF_SOME]' 'label = Some' 'needed_for = 111 One.' 'needed_for = 222 Two.' 'improves = 333 Three.' 'improves = 444 Four.' > "$npc/shared-test.conf"
  NP_SHARED_TEMPLATE="$npc/shared-test.conf"; NP_PLUGINS="$npc/no-plugins"
  got="$(printf '222 NOTPROTON_MGF_ALL\n222 NOTPROTON_MGF_SOME\n333 NOTPROTON_MGF_SOME\n' | MGVF_NOTPROTON_VERSION=1.3.1 np_shared_expected | /usr/bin/grep -v '^#' | tr '\n' '|')"
  [ "$got" = '[NOTPROTON_MGF_ALL]|label = All (MacGameFix)|improves = 111 One.|needed_for = 222 Two.|[NOTPROTON_MGF_SOME]|label = Some (MacGameFix)|needed_for = 222 Two.|improves = 333 Three.|apps = 222|apps = 333|' ] ) \
  && say ok "shared rows: a row for every game names every game the template gives it; a row with apps names only the games that use it" \
  || say FAIL "shared rows: the games of a row with apps"
# How many games a shared row names follows what NotProton's run scripts say it takes: 16 in
# 1.3.0, more in one that raised it. Past that the row names none and is on every game's page.
# The fewest of the tools decides; a run script with no limits to read, or none at all, is 16.
# The NotProton app's own run script counts too, as Steam's tools follow it at Steam's next start.
nmax="$npc/apps-max"; rm -rf "$nmax"; mkdir -p "$nmax/a/compatibilitytools.d/notproton-x" "$nmax/a/compatibilitytools.d/notproton-y" "$nmax/none"
napp="$nmax/NotProton.app/Contents/Resources/NotProtonApp_NotProtonApp.bundle/Contents/Resources/payload"; mkdir -p "$napp"
nlimf() { printf '      split("label description section on off apps improves needed_for", f, " ")\n      split("1 1 1 1 1 %s 16 16", m, " ")\n' "$2" > "$1"; }
nlim() { nlimf "$nmax/a/compatibilitytools.d/$1/run" "$2"; }
amx() { ( MGVF_STEAM_ROOT="$nmax/$1"; MGVF_NOTPROTON_APP="${nappdir-$nmax/NotProton.app}"; . "$npc/fixes/notproton-plugins.sh"; np_apps_max ); }
napps() { ( HOME="$nhome"; MGVF_STEAM_ROOT="$nmax/a"; MGVF_NOTPROTON_APP="$nmax/NotProton.app"; . "$npc/fixes/notproton-plugins.sh"
  printf '%s\n' '[NOTPROTON_MGF_SOME]' 'label = Some' > "$npc/shared-many.conf"
  NP_SHARED_TEMPLATE="$npc/shared-many.conf"; NP_PLUGINS="$npc/no-plugins"
  i=100; while [ $i -lt $((100 + $1)) ]; do printf '%s NOTPROTON_MGF_SOME\n' $i; i=$((i + 1)); done \
    | MGVF_NOTPROTON_VERSION=1.3.1 np_shared_expected | /usr/bin/grep -c '^apps = ' ); }
nlim notproton-x 16; nlim notproton-y 16; nlimf "$napp/run" 128
[ "$(amx a)" = 16 ] && [ "$(napps 16)" = 16 ] && [ "$(napps 17)" = 0 ] \
  && nlim notproton-x 128 && [ "$(amx a)" = 16 ] && [ "$(napps 17)" = 0 ] \
  && nlim notproton-y 128 && [ "$(amx a)" = 128 ] && [ "$(napps 17)" = 17 ] && [ "$(napps 128)" = 128 ] && [ "$(napps 129)" = 0 ] \
  && nlimf "$napp/run" 16 && [ "$(amx a)" = 16 ] && [ "$(napps 17)" = 0 ] && [ "$(nappdir="$nmax/no-app" amx a)" = 128 ] && nlimf "$napp/run" 128 \
  && printf '      split("label description apps", f, " ")\n' > "$nmax/a/compatibilitytools.d/notproton-y/run" && [ "$(amx a)" = 16 ] \
  && [ "$(amx none)" = 16 ] && [ "$(MGVF_NOTPROTON_APPS_MAX=7 amx none)" = 7 ] \
  && say ok "shared rows: as many games as every NotProton's run script takes (16, or 128 once all say so, the app's own too), none past it, 16 where none says" \
  || say FAIL "shared rows: the apps limit from the run scripts ($(amx a), $(napps 17), $(napps 128))"
# A row that does not work without a field (steam_client = wine, which starts the game through a
# Windows Steam): written whole where every NotProton in Steam reads the field, left out whole
# where one does not, with its switch, and the install says which row.
printf '%s\n' '[NOTPROTON_T_ONE]' 'label = One' '[NOTPROTON_T_WINSTEAM]' 'label = Windows Steam' 'overrides = lsteamclient=d' 'steam_client = wine' '[NOTPROTON_T_THREE]' 'label = Three' > "$npc/sc-test.conf"
printf '%s\n' '[NOTPROTON_T_WINSTEAM]' 'label = Windows Steam' 'steam_client = wine' > "$npc/sc-only.conf"
printf '%s\n' '# every game = NOTPROTON_MGF_ALL' '[NOTPROTON_MGF_ALL]' 'label = All' '[NOTPROTON_MGF_WS]' 'label = Windows Steam' 'steam_client = wine' > "$npc/sc-shared.conf"
sc_all='[NOTPROTON_T_ONE_999]|label = One (MacGameFix)|apps = 999|[NOTPROTON_T_WINSTEAM_999]|label = Windows Steam (MacGameFix)|overrides = lsteamclient=d|steam_client = wine|apps = 999|[NOTPROTON_T_THREE_999]|label = Three (MacGameFix)|apps = 999|'
sc_less='[NOTPROTON_T_ONE_999]|label = One (MacGameFix)|apps = 999|[NOTPROTON_T_THREE_999]|label = Three (MacGameFix)|apps = 999|'
# Each answer on a line of its own: the rows, the switches, the rows left out, what is said, the
# name of the file of a game whose only row is that one, and the shared rows.
sctry() { ( HOME="$nhome"; export MGVF_NOTPROTON_VERSION=1.3.1; . "$npc/fixes/notproton-plugins.sh"; NP_PLUGINS="$npc/no-plugins"
  np_plugins_setup 999 "$npc/pfx" "$npc/sc-test.conf"
  np_expected | /usr/bin/grep -v '^#' | tr '\n' '|'; echo
  np_switches | tr '\n' ' '; echo
  np_left_out "$npc/sc-test.conf" | tr '\n' ' '; echo
  np_left_out_said "" "$npc/sc-test.conf" | tr '\n' ' '; echo
  np_plugins_setup 999 "$npc/pfx" "$npc/sc-only.conf"; basename "$NP_CONF"
  NP_SHARED_TEMPLATE="$npc/sc-shared.conf"
  printf '222 NOTPROTON_MGF_ALL\n222 NOTPROTON_MGF_WS\n' | np_shared_expected | /usr/bin/grep -v '^#' | tr '\n' '|'; echo ); }
scline() { printf '%s\n' "$sc" | /usr/bin/sed -n "$1p"; }
nrun notproton-a " group steam_client"; nrun notproton-b " group steam_client"; sc="$(sctry)"
[ "$(scline 1)" = "$sc_all" ] && [ "$(scline 2)" = 'NOTPROTON_T_ONE_999=1 NOTPROTON_T_WINSTEAM_999=1 NOTPROTON_T_THREE_999=1 ' ] && [ -z "$(scline 3)$(scline 4)" ] \
  && [ "$(scline 5)" = mgf-999.conf ] && [ "$(scline 6)" = '[NOTPROTON_MGF_ALL]|label = All (MacGameFix)|[NOTPROTON_MGF_WS]|label = Windows Steam (MacGameFix)|steam_client = wine|apps = 222|' ] \
  && say ok "rows: where every NotProton reads steam_client, a row that carries it is written whole, with its switch, in a game and in the shared rows" \
  || say FAIL "rows: steam_client read by all ($(printf '%s' "$sc" | tr '\n' '~'))"
nrun notproton-b " group"; sc="$(sctry)"
[ "$(scline 1)" = "$sc_less" ] && [ "$(scline 2)" = 'NOTPROTON_T_ONE_999=1 NOTPROTON_T_THREE_999=1 ' ] && [ "$(scline 3)" = 'NOTPROTON_T_WINSTEAM ' ] \
  && [ "$(scline 6)" = '[NOTPROTON_MGF_ALL]|label = All (MacGameFix)|' ] \
  && say ok "rows: one NotProton that does not read steam_client, and the row is left out whole, its switch too, and the other rows are untouched" \
  || say FAIL "rows: steam_client not read by one ($(printf '%s' "$sc" | tr '\n' '~'))"
[ "$(scline 4)" = '  NotProton: the row Windows Steam is left out: the NotProton in Steam does not read steam_client. Update NotProton, then install again. ' ] \
  && say ok "rows: the install names the row it left out, and the field" || say FAIL "rows: what is said of a row left out ($(scline 4))"
[ "$(scline 5)" = mgf-999.uses ] && say ok "rows: a game whose only row is left out keeps a note, not a file with no row for NotProton to list" \
  || say FAIL "rows: the file of a game whose only row is left out ($(scline 5))"
sc="$(MGVF_NOTPROTON_FIELDS=all sctry)"
[ "$(scline 1)" = "$sc_all" ] && [ "$(scline 5)" = mgf-999.conf ] && say ok "rows: a package carries the row whatever the NotProton of the Mac that makes it reads" \
  || say FAIL "rows: steam_client in a package ($(scline 1))"
! /usr/bin/grep -hE '^steam_client[[:space:]]*=' "$FIX"/np-plugin-*.conf | /usr/bin/grep -vqx 'steam_client = wine' \
  && say ok "rows: no template carries a steam_client NotProton would refuse, which takes only wine" || say FAIL "rows: a steam_client that is not wine"
rm -f "$npc/sc-test.conf" "$npc/sc-only.conf" "$npc/sc-shared.conf"
rm -rf "$ntool" "$ncache" "$npc/shared-test.conf"
npbzr > /dev/null 2>&1; [ "$(npstr)" = installed ] && [ "$(cat "$nshared")" = "$nshared0" ] && [ ! -e "$ncache" ] \
  || say FAIL "pbz rows: back to a NotProton without the fields ($(npstr))"
# The raw-input fix (rawinput-fix.dll), by NotProton's Game fix row beside the Engine fixes row. Up to here
# no NotProton in Steam loaded a Windows DLL from a row, and Steam Play's prefix above has no NotProton: the
# fix read installed without it, and each install said that it is not put in.
npraw="$nplug/mgf-game-fixes/4115450"
/usr/bin/grep -qx "note: the raw-input fix is not put in here: only NotProton's Game fix row loads it, and it goes in with the Engine fixes row: on NotProton's 41303, 41428 or 41531 runner on Rosetta, with its plugin host" "$W/pbz.install.log" \
  && /usr/bin/grep -qx 'note: the raw-input fix is not put in here: the NotProton in Steam does not load a Windows DLL from a row: update NotProton' "$W/pbzrows.install.log" \
  && [ ! -e "$nplug/mgf-game-fixes" ] && [ ! -e "$nplug/mgf-game-fixes.dll" ] && ! /usr/bin/grep -q NOTPROTON_MGF_GAME_FIX "$nvdf" \
  && say ok "pbz: where no Game fix row can load it the raw-input fix stays out, the install says so, and the fix reads installed" \
  || say FAIL "pbz raw input: left out ($(npstr), $(/usr/bin/grep -h '^note' "$W/pbz.install.log" "$W/pbzrows.install.log" | tr '\n' ' '))"
# A NotProton that loads one. The install above, with the Engine fixes row alone, is what a catalog from
# before this fix left: it reads half, and installing again brings the DLL and switches the row on, once.
mkdir -p "$ntool/notproton-a"; nrun notproton-a " processes"
npwhy="$(HOME="$nhome" MGVF_BOTTLE="$npfx" MGVF_NOTPROTON_VERSION=1.3.1 MGVF_STEAM_RUNNING=0 /bin/bash "$npc/fixes/install-pbz-fix.sh" "$npc/game" --status 2>&1 >/dev/null)"
npold="$(npstr)"
# Steam open at the install the new catalog brings: the Engine fixes switch is already in the options, so
# nothing refuses; the files go in, the row new to the fix stays off, and the fix reads half until an
# install with Steam closed (notproton-plugins.sh). The install after it, below, is that one.
HOME="$nhome" MGVF_BOTTLE="$npfx" MGVF_NOTPROTON_VERSION=1.3.1 MGVF_STEAM_RUNNING=1 /bin/bash "$npc/fixes/install-pbz-fix.sh" "$npc/game" > "$W/pbzraw.0.log" 2>&1; npopen=$?
npopenwhy="$(HOME="$nhome" MGVF_BOTTLE="$npfx" MGVF_NOTPROTON_VERSION=1.3.1 MGVF_STEAM_RUNNING=1 /bin/bash "$npc/fixes/install-pbz-fix.sh" "$npc/game" --status 2>&1 >/dev/null | head -1)"
[ "$npopen" = 0 ] && [ "$(tail -1 "$W/pbzraw.0.log")" = installed ] \
  && /usr/bin/grep -q "Steam is open, so the row new to this fix is off (NOTPROTON_MGF_GAME_FIX" "$W/pbzraw.0.log" \
  && [ "$(npstr)" = half ] && [ "$npopenwhy" = "Why: a row new to this fix is not switched on yet" ] \
  && cmp -s "$npraw/mgf-rawinput-fix.dll" "$FIX/rawinput-fix.dll" && ! /usr/bin/grep -q NOTPROTON_MGF_GAME_FIX "$nvdf" \
  && say ok "pbz by the Game fix row: installed over an earlier install with Steam open, the files go in, the new row stays off and the fix reads half" \
  || say FAIL "pbz raw input: Steam open ($npopen, $(npstr), $npopenwhy, $(tail -3 "$W/pbzraw.0.log" | tr '\n' ' '))"
[ "$npold" = half ] && printf '%s\n' "$npwhy" | /usr/bin/grep -qx "Why: NotProton's Engine fixes row, or the Game fix row that loads the raw-input fix, is not in place for the game" \
  && npbzr > "$W/pbzraw.1.log" 2>&1 && [ "$(npstr)" = installed ] \
  && /usr/bin/grep -q "a row new to this fix, switched on in the game's launch options: NOTPROTON_MGF_GAME_FIX=1" "$W/pbzraw.1.log" \
  && ! /usr/bin/grep -q 'the raw-input fix is not put in here' "$W/pbzraw.1.log" \
  && /usr/bin/grep -qx "  raw-input fix: rawinput-fix.dll is in NotProton's plugins folder, for its Game fix row to load into PBZ.exe" "$W/pbzraw.1.log" \
  && [ "$(/usr/bin/grep -v '^#' "$npraw/fix.txt")" = 'PBZ.exe|mgf-rawinput-fix.dll|user32.dll:GetRawInputDeviceList' ] \
  && cmp -s "$npraw/mgf-rawinput-fix.dll" "$FIX/rawinput-fix.dll" && cmp -s "$nplug/mgf-game-fixes.dll" "$FIX/mgf-game-fixes.dll" \
  && [ "$(ls "$npraw" | tr '\n' ' ')" = 'fix.txt mgf-rawinput-fix.dll ' ] \
  && /usr/bin/grep -qx '# shared rows: NOTPROTON_MGF_ENGINE NOTPROTON_MGF_GAME_FIX' "$nplug/mgf-4115450.uses" && [ ! -e "$nplug/mgf-4115450.conf" ] \
  && /usr/bin/grep -qxF '[NOTPROTON_MGF_ENGINE]' "$nshared" && /usr/bin/grep -qxF '[NOTPROTON_MGF_GAME_FIX]' "$nshared" \
  && /usr/bin/grep -qF '"NOTPROTON_MGF_GAME_FIX=1 NOTPROTON_MGF_ENGINE=1 D3DM_SUPPORT_DXR=0 %command%"' "$nvdf" \
  && say ok "pbz by the Game fix row: an install from before the raw-input fix reads half; installing again brings the DLL, its line of fix.txt and the loader, and switches the row on" \
  || say FAIL "pbz raw input: install ($npold, $(npstr), $(printf '%s' "$npwhy" | tr '\n' ' '), $(tail -3 "$W/pbzraw.1.log" | tr '\n' ' '), $(cat "$nvdf" | tr '\n' ' '))"
# The folder the registry way puts the DLL in is not the row's way: the status and the way are the
# registry way's.
npstw="$(HOME="$nhome" MGVF_BOTTLE="$npfx" MGVF_NOTPROTON_VERSION=1.3.1 MGVF_STEAM_RUNNING=0 /bin/bash "$npc/fixes/install-pbz-fix.sh" "$npc/game" --status 2>/dev/null | tr '\n' '|')"
case "$npstw" in *"way: folder|installed|") true ;; *) false ;; esac \
  && say ok "pbz by the Game fix row: the raw-input fix's folder by the registry way reads as that way, not the row's" \
  || say FAIL "pbz raw input: the registry way's folder read as the row's ($npstw)"
rm -f "$npraw/mgf-rawinput-fix.dll"
[ "$(npstr)" = half ] && npbzr > "$W/pbzraw.2.log" 2>&1 && [ "$(npstr)" = installed ] && cmp -s "$npraw/mgf-rawinput-fix.dll" "$FIX/rawinput-fix.dll" \
  && say ok "pbz by the Game fix row: without the DLL it reads half, and installing again brings it" \
  || say FAIL "pbz raw input: a missing DLL ($(npstr), $(tail -2 "$W/pbzraw.2.log" 2>/dev/null | tr '\n' ' '))"
printf 'PBZ.exe|mgf-rawinput-fix.dll\n' > "$npraw/fix.txt"
[ "$(npstr)" = half ] && npbzr > /dev/null 2>&1 && [ "$(npstr)" = installed ] && [ "$(/usr/bin/grep -v '^#' "$npraw/fix.txt")" = 'PBZ.exe|mgf-rawinput-fix.dll|user32.dll:GetRawInputDeviceList' ] \
  && say ok "pbz by the Game fix row: a fix.txt that is not what the fix writes reads half, and installing again writes it" \
  || say FAIL "pbz raw input: fix.txt ($(npstr), $(cat "$npraw/fix.txt" | tr '\n' ' '))"
printf 'MZ an older build' > "$npraw/mgf-rawinput-fix.dll"
npodw="$(HOME="$nhome" MGVF_BOTTLE="$npfx" MGVF_NOTPROTON_VERSION=1.3.1 MGVF_STEAM_RUNNING=0 /bin/bash "$npc/fixes/install-pbz-fix.sh" "$npc/game" --status 2>&1 >/dev/null)"
[ "$(npstr)" = outdated ] && printf '%s\n' "$npodw" | /usr/bin/grep -qx "Why: mgf-rawinput-fix.dll in NotProton's plugins folder is another build: install to update" \
  && npbzr > /dev/null 2>&1 && [ "$(npstr)" = installed ] && cmp -s "$npraw/mgf-rawinput-fix.dll" "$FIX/rawinput-fix.dll" \
  && say ok "pbz by the Game fix row: another build of the DLL reads outdated, and installing again replaces it" \
  || say FAIL "pbz raw input: another build ($(npstr), $(printf '%s' "$npodw" | tr '\n' ' '))"
# The DLL writes its log beside itself, and the loader its own in the folder of game folders; the registry
# way's restore takes both folders with it.
echo "a run" > "$npraw/rawinput-fix.log"; echo "a run" > "$nplug/mgf-game-fixes/mgf-game-fixes.log"
last="$(npbzr --restore 2>/dev/null | tail -1)"
[ "$last" = restored ] && [ "$(npstr)" = absent ] && [ "$(cat "$nvdf")" = "$nvdf0" ] \
  && [ ! -e "$nplug/mgf-4115450.uses" ] && [ ! -e "$nplug/mgf-shared.conf" ] && [ ! -e "$nplug/mgf-engine.dylib" ] \
  && [ ! -e "$nplug/mgf-game-fixes" ] && [ ! -e "$nplug/mgf-game-fixes.dll" ] \
  && say ok "pbz in NotProton on 41303 Rosetta: restored, the rows, their libraries, the raw-input fix's folder and the three switches gone" \
  || say FAIL "pbz rows: restore ($last, $(npstr), $(cat "$nvdf" | tr '\n' ' '), $(ls "$nplug" | tr '\n' ' '))"
npbzr > "$W/pbzraw.3.log" 2>&1 && [ "$(npstr)" = installed ] && cmp -s "$npraw/mgf-rawinput-fix.dll" "$FIX/rawinput-fix.dll" \
  && /usr/bin/grep -qF '"NOTPROTON_MGF_ENGINE=1 NOTPROTON_MGF_GAME_FIX=1 D3DM_SUPPORT_DXR=0 %command%"' "$nvdf" \
  && say ok "pbz by the Game fix row: a first install brings the raw-input fix with the rest, both rows switched on" \
  || say FAIL "pbz raw input: a first install ($(npstr), $(tail -3 "$W/pbzraw.3.log" | tr '\n' ' '), $(cat "$nvdf" | tr '\n' ' '))"
# Steam open at the removal: the switches cannot come out of the launch options, so nothing goes. Until
# 2026-12-11 the values and the decoder went, the rows and the raw-input fix's folder stayed with the Game fix
# row switched on, and the removal ended restored-except-registry.
npreg1="$(cat "$npfx/user.reg")"; npvdf1="$(cat "$nvdf")"; npls1="$(ls -RA "$nplug" "$npfx/drive_c/windows/system32" "$npc/compatdata/4115450")"
npout="$(MGVF_NOTPROTON_VERSION=1.3.1 MGVF_STEAM_RUNNING=1 npbz --restore 2>&1)" && nprc=0 || nprc=$?
[ "$nprc" != 0 ] && printf '%s\n' "$npout" | /usr/bin/grep -q '^error: Quit Steam first' && ! printf '%s\n' "$npout" | /usr/bin/grep -q '^restored' \
  && [ "$(cat "$npfx/user.reg")" = "$npreg1" ] && [ "$(cat "$nvdf")" = "$npvdf1" ] && [ "$(ls -RA "$nplug" "$npfx/drive_c/windows/system32" "$npc/compatdata/4115450")" = "$npls1" ] \
  && cmp -s "$npraw/mgf-rawinput-fix.dll" "$FIX/rawinput-fix.dll" && [ -f "$npraw/fix.txt" ] && [ -f "$nplug/mgf-game-fixes.dll" ] && /usr/bin/grep -q 'NOTPROTON_MGF_GAME_FIX=1 ' "$nvdf" \
  && [ "$(npstr)" = installed ] \
  && last="$(npbzr --restore 2>/dev/null | tail -1)" && [ "$last" = restored ] && [ "$(npstr)" = absent ] && [ "$(cat "$nvdf")" = "$nvdf0" ] \
  && [ ! -e "$nplug/mgf-game-fixes" ] && [ ! -e "$nplug/mgf-game-fixes.dll" ] \
  && npbzr > /dev/null 2>&1 && [ "$(npstr)" = installed ] && [ "$(cat "$nvdf")" = "$npvdf1" ] \
  && say ok "pbz by the Game fix row: a removal with Steam open changes nothing, the raw-input fix and its row's switch included; with Steam closed it takes all out" \
  || say FAIL "pbz raw input: a removal with Steam open ($nprc, $(npstr), $(printf '%s' "$npout" | tail -2 | tr '\n' ' '), $(ls "$npraw" 2>&1 | tr '\n' ' '), $(cat "$nvdf" | tr '\n' ' '))"
# Launch options the removal cannot write (a folder it may not write in): NotProton's rows stay, switched on
# (np_plugins_restore fails at the switches), and so does the raw-input fix's folder. A removal that can write
# them takes all out.
chmod a-w "$(dirname "$nvdf")"
last="$(npbzr --restore 2>/dev/null | tail -1)"
chmod u+w "$(dirname "$nvdf")"
[ "$last" = restored-except-registry ] && cmp -s "$npraw/mgf-rawinput-fix.dll" "$FIX/rawinput-fix.dll" && [ -f "$npraw/fix.txt" ] \
  && [ -f "$nplug/mgf-4115450.uses" ] && [ -f "$nplug/mgf-game-fixes.dll" ] && [ "$(cat "$nvdf")" = "$npvdf1" ] \
  && last="$(npbzr --restore 2>/dev/null | tail -1)" && [ "$last" = restored ] && [ "$(npstr)" = absent ] && [ "$(cat "$nvdf")" = "$nvdf0" ] \
  && [ ! -e "$nplug/mgf-game-fixes" ] && [ ! -e "$nplug/mgf-game-fixes.dll" ] && [ ! -e "$nplug/mgf-4115450.uses" ] \
  && say ok "pbz by the Game fix row: where NotProton's rows and their switches could not come out, the raw-input fix's folder stays with them, and the next removal takes all out" \
  || say FAIL "pbz raw input: rows left by a removal ($last, $(npstr), $(ls "$npraw" 2>&1 | tr '\n' ' '), $(ls "$nplug" | tr '\n' ' '))"
npbzr > /dev/null 2>&1; [ "$(npstr)" = installed ] && [ "$(cat "$nvdf")" = "$npvdf1" ] || say FAIL "pbz raw input: installed again after the removals ($(npstr))"
sed -i '' 's/NOTPROTON_MGF_GAME_FIX=1 //' "$nvdf"
[ "$(npstr)" = installed ] && npbzr > /dev/null 2>&1 && ! /usr/bin/grep -q NOTPROTON_MGF_GAME_FIX "$nvdf" \
  && say ok "pbz by the Game fix row: the row the player switched off is not a broken fix, and installing again leaves it off" \
  || say FAIL "pbz raw input: the player's switch ($(npstr), $(cat "$nvdf" | tr '\n' ' '))"
# Steam maps the game to a tool the Game fix row is not for. The tool is not asked, as it is not for the
# Engine fixes row: the row's own "tools" lines keep NotProton from offering it there, and the raw-input
# fix stays in with the rest.
nconfig="$nhome/Library/Application Support/Steam/config/config.vdf"; mkdir -p "$(dirname "$nconfig")"
printf '"InstallConfigStore" { "Software" { "Valve" { "Steam" { "CompatToolMapping" { "4115450" { "name" "notproton-fex-41303" "config" "" "priority" "250" } } } } } }\n' > "$nconfig"
[ "$(npstr)" = installed ] && npbzr > "$W/pbzraw.4.log" 2>&1 && [ "$(npstr)" = installed ] \
  && ! /usr/bin/grep -q 'the raw-input fix is not put in here' "$W/pbzraw.4.log" \
  && /usr/bin/grep -qx '# shared rows: NOTPROTON_MGF_ENGINE NOTPROTON_MGF_GAME_FIX' "$nplug/mgf-4115450.uses" && cmp -s "$npraw/mgf-rawinput-fix.dll" "$FIX/rawinput-fix.dll" \
  && say ok "pbz under a tool the Game fix row is not for: the tool is not asked, and the raw-input fix stays in with the Engine fixes row" \
  || say FAIL "pbz raw input: another tool ($(npstr), $(tail -2 "$W/pbzraw.4.log" | tr '\n' ' '))"
rm -f "$nconfig"
# Out of NotProton's 41303 runner on Rosetta after the install: the next install leaves the raw-input fix
# out and says why, and the restore still takes its folder, the loader and the Game fix row out.
printf '27.0.0.41073-fex\nCrossOver Preview 27.0.0.41073 - Rosetta\n' > "$npc/compatdata/4115450/notproton-build"
npbzr > "$W/pbzraw.5.log" 2>&1 && [ "$(npstr)" = installed ] && [ -f "$npraw/fix.txt" ] \
  && /usr/bin/grep -qx "note: the raw-input fix is not put in here: only NotProton's Game fix row loads it, and it goes in with the Engine fixes row: on NotProton's 41303, 41428 or 41531 runner on Rosetta, with its plugin host" "$W/pbzraw.5.log" \
  && last="$(npbzr --restore 2>/dev/null | tail -1)" && [ "$last" = restored ] && [ "$(npstr)" = absent ] && [ "$(cat "$nvdf")" = "$nvdf0" ] \
  && [ ! -e "$nplug/mgf-game-fixes" ] && [ ! -e "$nplug/mgf-game-fixes.dll" ] && [ ! -e "$nplug/mgf-4115450.uses" ] && [ ! -e "$nplug/mgf-shared.conf" ] \
  && say ok "pbz moved off the 41303 Rosetta runner: the install says the raw-input fix is not put in, and the restore still takes its folder and the loader out" \
  || say FAIL "pbz raw input: restore off the runner ($last, $(npstr), $(tail -2 "$W/pbzraw.5.log" | tr '\n' ' '), $(ls "$nplug" | tr '\n' ' '))"
printf '27.0.0.41303-fex\nCrossOver 2026 11 11-ARM64 - Rosetta\n' > "$npc/compatdata/4115450/notproton-build"
# An install from main's catalog of 2026-12-11 (PR 356): the registry way with the raw-input fix's folder,
# the loader and the Game fix row in the note, and no row of the game's own. It reads installed by the
# registry way, an install that names no way keeps that way, and the restore takes it all out.
npbzr > /dev/null 2>&1; rm -rf "$nplug/mgf-game-fixes/4115450"; mkdir -p "$npraw"
cp "$FIX/rawinput-fix.dll" "$npraw/mgf-rawinput-fix.dll"; echo "a run" > "$npraw/rawinput-fix.log"
printf '%s\n' '# MacGameFix writes this file for app 4115450 and removes it with the fix; edits do not last.' 'PBZ.exe|mgf-rawinput-fix.dll|user32.dll:GetRawInputDeviceList' > "$npraw/fix.txt"
npstw="$(HOME="$nhome" MGVF_BOTTLE="$npfx" MGVF_NOTPROTON_VERSION=1.3.1 MGVF_STEAM_RUNNING=0 /bin/bash "$npc/fixes/install-pbz-fix.sh" "$npc/game" --status 2>/dev/null | tr '\n' '|')"
case "$npstw" in *"way: folder|installed|") true ;; *) false ;; esac && npbzr > /dev/null 2>&1 && [ ! -e "$npraw/row.template" ] && [ ! -e "$nplug/mgf-4115450.conf" ] \
  && last="$(npbzr --restore 2>/dev/null | tail -1)" && [ "$last" = restored ] && [ "$(npstr)" = absent ] && [ "$(cat "$nvdf")" = "$nvdf0" ] \
  && [ ! -e "$nplug/mgf-game-fixes" ] && [ ! -e "$nplug/mgf-game-fixes.dll" ] && [ ! -e "$nplug/mgf-4115450.uses" ] \
  && say ok "pbz installed from main's catalog: read as the registry way with the raw-input fix, kept so, and taken out whole" \
  || say FAIL "pbz raw input: main's install ($npstw, $last, $(npstr), $(ls -R "$nplug" | tr '\n' ' '))"
# A loader, or a record of the Game fix row, in NotProton's plugins folder that MacGameFix did not put there:
# the raw-input part stays out and the install says why, the rest goes in and reads installed, and the
# other file is left where it is, by the install and by the restore. Refused whole, as np_plugins_preflight
# would refuse it, a fix that went in without the part would come out at the next repair.
mkdir -p "$nplug"
for other in loader record; do
  if [ "$other" = loader ]; then printf 'MZ another loader' > "$nplug/mgf-game-fixes.dll"; otherf="$nplug/mgf-game-fixes.dll"
    otherwhy="note: the raw-input fix is not put in here: NotProton's plugins folder has an mgf-game-fixes.dll that MacGameFix did not ship"
  else printf '[NOTPROTON_MGF_GAME_FIX]\nlabel = by hand\n' > "$nplug/by-hand.conf"; otherf="$nplug/by-hand.conf"
    otherwhy="note: the raw-input fix is not put in here: another plugin file in NotProton's plugins folder already has NOTPROTON_MGF_GAME_FIX"; fi
  othersum="$(cksum < "$otherf")"
  npout="$(npbzr 2>&1)" && nprc=0 || nprc=$?
  [ "$nprc" = 0 ] && [ "$(printf '%s\n' "$npout" | tail -1)" = installed ] && printf '%s\n' "$npout" | /usr/bin/grep -qxF "$otherwhy" && [ "$(npstr)" = installed ] \
    && /usr/bin/grep -qx '# shared rows: NOTPROTON_MGF_ENGINE' "$nplug/mgf-4115450.uses" && [ ! -e "$npraw" ] && ! /usr/bin/grep -q NOTPROTON_MGF_GAME_FIX "$nvdf" \
    && /usr/bin/grep -q 'NOTPROTON_MGF_ENGINE=1 ' "$nvdf" && /usr/bin/grep -q 'AppDefaults' "$npfx/user.reg" && [ "$(cksum < "$otherf")" = "$othersum" ] \
    && last="$(npbzr --restore 2>/dev/null | tail -1)" && [ "$last" = restored ] && [ "$(npstr)" = absent ] && [ "$(cat "$nvdf")" = "$nvdf0" ] \
    && [ ! -e "$nplug/mgf-4115450.uses" ] && ! /usr/bin/grep -q 'AppDefaults' "$npfx/user.reg" && [ "$(cksum < "$otherf")" = "$othersum" ] \
    && say ok "pbz beside a Game fix $other MacGameFix did not put there: the rest of the fix goes in without the raw-input part, the install says why, and that file is left alone" \
    || say FAIL "pbz raw input: another $other ($nprc, $(npstr), $(printf '%s' "$npout" | tail -3 | tr '\n' ' '))"
  rm -f "$otherf"; npbzr --restore > /dev/null 2>&1
done
# rawinput-fix.dll missing beside the script where it goes in: the install is refused before anything
# changes (pbz_preflight), not after the values, the decoder, the cache and the rows went in.
npreg0="$(cat "$npfx/user.reg")"
mv "$npc/fixes/rawinput-fix.dll" "$npc/rawinput-fix.dll.aside"
npout="$(npbzr 2>&1)" && nprc=0 || nprc=$?
mv "$npc/rawinput-fix.dll.aside" "$npc/fixes/rawinput-fix.dll"
[ "$nprc" != 0 ] && [ "$(printf '%s\n' "$npout" | tail -1)" = "error: rawinput-fix.dll is not beside this script" ] \
  && [ "$(cat "$npfx/user.reg")" = "$npreg0" ] && [ "$(cat "$nvdf")" = "$nvdf0" ] && [ ! -e "$nplug/mgf-4115450.uses" ] && [ ! -e "$npraw" ] \
  && [ "$(npstr)" = absent ] \
  && say ok "pbz without rawinput-fix.dll beside the script, where the raw-input fix goes in: refused before anything changes" \
  || say FAIL "pbz raw input: the DLL not beside the script ($nprc, $(npstr), $(printf '%s' "$npout" | tail -2 | tr '\n' ' '))"
rm -rf "$ntool"
rm -f "$nhome/Library/Application Support/notproton/plugin-host.dylib"
printf '"UserLocalConfigStore" { "Software" { "Valve" { "Steam" { "apps" { "4115450" { "LaunchOptions" "wrapper %%command%%" } } } } } }\n' > "$nvdf"
# Off the rows (no plugin host, 41073) nothing goes into the launch options any more (until
# 2026-12-15 the pipeline cache's switch did, and such options stopped the install): they are left.
npbz > /dev/null 2>&1 && [ ! -e "$nplug/notproton-rosetta-pipeline-cache.dylib" ] && /usr/bin/grep -qF '"wrapper %command%"' "$nvdf" \
  && npbz --restore > /dev/null 2>&1 && /usr/bin/grep -qF '"wrapper %command%"' "$nvdf" \
  && say ok "pbz in NotProton off the rows: options that start with a program are left, as nothing goes into them" || say FAIL "pbz NotProton: wrapper off the rows"
# Under NotProton the app names the row's way for every game (the user, 2026-12-08): PBZ's runtime
# and decoder by a row of its own, which NotProton applies at each start (game-fix-row.sh,
# gfs_setup), beside the Engine fixes row. An install played the registry
# way (2026-11-25) is not taken for the row's, and stays while it reads installed: the agent runs
# no install then, and an install that names no way, as one by hand, leaves it where it is.
echo host > "$nphost"
printf '"UserLocalConfigStore"\n{\n\t"Software" { "Valve" { "Steam" { "apps" {\n\t\t"4115450"\n\t\t{\n\t\t\t"LaunchOptions"\t\t"D3DM_SUPPORT_DXR=0 %%command%%"\n\t\t}\n\t} } } }\n}\n' > "$nvdf"
nvdf0="$(cat "$nvdf")"; npsys="$npfx/drive_c/windows/system32"; nprow="$nplug/mgf-game-fixes/4115450"
# The prefix's own decoder, the file Wine puts in system32 for its builtin.
printf "CrossOver's own msmpeg2vdec" > "$npsys/msmpeg2vdec.dll"
npw() { HOME="$nhome" MGVF_BOTTLE="$npfx" MGVF_NOTPROTON_VERSION=1.3.1 MGVF_STEAM_RUNNING="${npsteam:-0}" MGVF_NOTPROTON_FIELDS=all /bin/bash "$npc/fixes/install-pbz-fix.sh" "$npc/game" "$@"; }
npwst() { npw --status 2>/dev/null | tr '\n' '|'; }
npown() { [ "$(cat "$npsys/msmpeg2vdec.dll" 2>/dev/null)" = "CrossOver's own msmpeg2vdec" ]; }
npw > "$W/pbzway.1.log" 2>&1
case "$(npwst)" in "plugin: yes|way: folder|installed|") true ;; *) false ;; esac && [ -f "$nplug/mgf-4115450.uses" ] && [ ! -e "$nprow/row.template" ] \
  && [ "$(ls "$nprow" | tr '\n' ' ')" = 'fix.txt mgf-rawinput-fix.dll ' ] && /usr/bin/grep -qx '# shared rows: NOTPROTON_MGF_ENGINE NOTPROTON_MGF_GAME_FIX' "$nplug/mgf-4115450.uses" \
  && say ok "pbz by its row: an install played the registry way, with the raw-input fix, reads installed and in that way, where the row could go in" \
  || say FAIL "pbz by its row: the registry way's status ($(npwst), $(tail -2 "$W/pbzway.1.log" | tr '\n' '|'))"
# Its switches are in the launch options here, and still --status says nothing of them: its own
# preflight (a row switched on the first time) needs Steam closed, so it is not one the agent may
# run with Steam open (NP_FILES_WITH_STEAM_OPEN unset; the review of 2026-12-14). Asked to anyway,
# with Steam open, its install is refused before anything changes.
npsw="$(npw --status 2>/dev/null | /usr/bin/grep -c '^switches:' || true)"
npfiles="$(cd "$nhome" && find . -type f -exec /sbin/md5 -r {} + | sort)"
npfrc=0; npsteam=1 MGVF_FILES_ONLY=1 MGVF_FIX_WAY=plugin npw > "$W/pbzway.files.log" 2>&1 || npfrc=$?
[ "$npsw" = 0 ] && /usr/bin/grep -q 'NOTPROTON_MGF_GAME_FIX=1' "$nvdf" \
  && say ok "pbz by its row: --status says no switches line though they are in the launch options, so the agent never installs it with Steam open" \
  || say FAIL "pbz by its row: switches said ($npsw, $(npwst))"
[ "$npfrc" != 0 ] && [ "$(cd "$nhome" && find . -type f -exec /sbin/md5 -r {} + | sort)" = "$npfiles" ] \
  && say ok "pbz by its row: an install of the files only, which its status never offers, changes nothing" \
  || say FAIL "pbz by its row: files only ($npfrc, $(tail -2 "$W/pbzway.files.log" | tr '\n' ' '))"
npw > /dev/null 2>&1; case "$(npwst)" in *"way: folder|installed|") true ;; *) false ;; esac && [ ! -e "$nprow/row.template" ] && [ ! -e "$nplug/mgf-4115450.conf" ] \
  && /usr/bin/grep -qF 'AppDefaults\\PBZ.exe\\DllOverrides' "$npfx/user.reg" \
  && say ok "pbz by its row: an install that names no way, as one by hand, keeps the registry way" \
  || say FAIL "pbz by its row: no way named ($(npwst))"
# A prefix update puts CrossOver's decoder back: the registry way reads half, and the agent's repair
# names the row's way where the row can load the fix (Automation.swift, the kept games' loop), so the
# fix moves to the row: the registry values go, CrossOver's decoder is back in system32 and kept in
# the row's stock/ for a removal.
cp "$npsys/msmpeg2vdec.dll.mgvf-stock" "$npsys/msmpeg2vdec.dll"
case "$(npwst)" in "plugin: yes|way: folder|half|") true ;; *) false ;; esac \
  && say ok "pbz by its row: the registry way with CrossOver's decoder put back by a prefix update reads half, and the row can go in" \
  || say FAIL "pbz by its row: registry way half ($(npwst))"
MGVF_FIX_WAY=plugin npw > "$W/pbzway.2.log" 2>&1
case "$(npwst)" in *"way: plugin|installed|") true ;; *) false ;; esac && cmp -s "$nprow/system32/msmpeg2vdec.dll" "$FIX/msmpeg2vdec-sw.dll" \
  && /usr/bin/grep -qx '\[NOTPROTON_MGF_PBZ_DLLS_4115450\]' "$nplug/mgf-4115450.conf" && /usr/bin/grep -qx '# shared rows: NOTPROTON_MGF_ENGINE NOTPROTON_MGF_GAME_FIX' "$nplug/mgf-4115450.conf" \
  && cmp -s "$nprow/mgf-rawinput-fix.dll" "$FIX/rawinput-fix.dll" && [ "$(/usr/bin/grep -v '^#' "$nprow/fix.txt")" = 'PBZ.exe|mgf-rawinput-fix.dll|user32.dll:GetRawInputDeviceList' ] \
  && /usr/bin/grep -qx 'overrides = msvcp140,msvcp140_1,msvcp140_2,msvcp140_atomic_wait,msvcp140_codecvt_ids,vcruntime140,vcruntime140_1,vcruntime140_threads,msmpeg2vdec=n,b' "$nplug/mgf-4115450.conf" \
  && [ ! -e "$nplug/mgf-4115450.uses" ] && ! /usr/bin/grep -q 'AppDefaults' "$npfx/user.reg" \
  && npown && [ ! -e "$npsys/msmpeg2vdec.dll.mgvf-stock" ] && [ "$(cat "$nprow/stock/msmpeg2vdec.dll" 2>/dev/null)" = "CrossOver's own msmpeg2vdec" ] \
  && /usr/bin/grep -q 'NOTPROTON_MGF_PBZ_DLLS_4115450=1 ' "$nvdf" && /usr/bin/grep -q 'NOTPROTON_MGF_ENGINE=1 ' "$nvdf" && ! /usr/bin/grep -q 'PIPELINE_CACHE' "$nvdf" \
  && /usr/bin/grep -q 'NOTPROTON_MGF_GAME_FIX=1 ' "$nvdf" \
  && say ok "pbz by its row: the agent's install moves a half registry way to the row: the decoder and the overrides are its row's, with Engine fixes and the raw-input fix, CrossOver's decoder kept, nothing of the registry way's left" \
  || say FAIL "pbz by its row: to the row ($(npwst), $(tail -3 "$W/pbzway.2.log" | tr '\n' '|'))"
# NotProton copies the decoder into the prefix at each start: that is not the registry way in place.
cp "$FIX/msmpeg2vdec-sw.dll" "$npsys/msmpeg2vdec.dll"
npw > /dev/null 2>&1; case "$(npwst)" in *"way: plugin|installed|") true ;; *) false ;; esac && ! /usr/bin/grep -q 'AppDefaults' "$npfx/user.reg" \
  && say ok "pbz by its row: the decoder NotProton copied into the prefix is not taken for the registry way, and no way named keeps the row's" \
  || say FAIL "pbz by its row: staged decoder ($(npwst))"
# The raw-input part by the row's way: its word comes from gfr_also_status (pbz_raw_word), not from the
# row's own status, which does not look at it.
rm -f "$nprow/mgf-rawinput-fix.dll"
npwhy="$(npw --status 2>&1 >/dev/null)"
case "$(npwst)" in *"way: plugin|half|") true ;; *) false ;; esac \
  && printf '%s\n' "$npwhy" | /usr/bin/grep -qx "Why: mgf-rawinput-fix.dll, the raw-input fix, is not in NotProton's plugins folder" \
  && npw > /dev/null 2>&1 && case "$(npwst)" in *"way: plugin|installed|") true ;; *) false ;; esac && cmp -s "$nprow/mgf-rawinput-fix.dll" "$FIX/rawinput-fix.dll" \
  && say ok "pbz by its row: without the raw-input fix's DLL it reads half by the row's way, and installing again brings it" \
  || say FAIL "pbz by its row: a missing raw-input DLL ($(npwst), $(printf '%s' "$npwhy" | tr '\n' '|'))"
printf 'MZ an older build' > "$nprow/mgf-rawinput-fix.dll"
case "$(npwst)" in *"way: plugin|outdated|") true ;; *) false ;; esac \
  && npw > /dev/null 2>&1 && case "$(npwst)" in *"way: plugin|installed|") true ;; *) false ;; esac && cmp -s "$nprow/mgf-rawinput-fix.dll" "$FIX/rawinput-fix.dll" \
  && say ok "pbz by its row: another build of the raw-input fix's DLL reads outdated, and installing again replaces it" \
  || say FAIL "pbz by its row: another raw-input build ($(npwst))"
printf 'PBZ.exe|mgf-rawinput-fix.dll\n' > "$nprow/fix.txt"
case "$(npwst)" in *"way: plugin|half|") true ;; *) false ;; esac \
  && npw > /dev/null 2>&1 && case "$(npwst)" in *"way: plugin|installed|") true ;; *) false ;; esac \
  && [ "$(/usr/bin/grep -v '^#' "$nprow/fix.txt")" = 'PBZ.exe|mgf-rawinput-fix.dll|user32.dll:GetRawInputDeviceList' ] \
  && say ok "pbz by its row: a fix.txt that is not what the fix writes reads half, and installing again writes it" \
  || say FAIL "pbz by its row: fix.txt ($(npwst), $(cat "$nprow/fix.txt" | tr '\n' ' '))"
echo "a run" > "$nprow/rawinput-fix.log"; echo "a run" > "$nplug/mgf-game-fixes/mgf-game-fixes.log"
nplast="$(npw --restore 2>/dev/null | tail -1)"
case "$nplast" in restored*) true ;; *) false ;; esac && case "$(npwst)" in *"|absent|") true ;; *) false ;; esac \
  && [ ! -e "$nprow" ] && [ ! -e "$nplug/mgf-4115450.conf" ] && npown && [ "$(cat "$nvdf")" = "$nvdf0" ] \
  && [ ! -e "$nplug/rosetta-pipeline-cache.conf" ] && [ ! -e "$nplug/mgf-engine.dylib" ] && [ ! -e "$nplug/mgf-game-fixes.dll" ] && [ ! -e "$nplug/mgf-game-fixes" ] \
  && say ok "pbz by its row: restored, the row, the raw-input fix and its log, the loader's log and the switches gone, and CrossOver's decoder back over the one NotProton copied" \
  || say FAIL "pbz by its row: restore ($nplast, $(npwst), $(ls "$nplug" | tr '\n' ' '))"
# Each file the row's way needs beside the installer for the raw-input fix and the shared rows, taken away
# in turn: the status says the row cannot go in and why, and an install by the row, in the prefix or ahead
# of the game, is refused with nothing written. With all three back the same install ahead goes in.
npah="$npc/ahead-home"; npahp="$npah/Library/Application Support/notproton/plugins"; mkdir -p "$(dirname "$npahp")"; echo host > "$(dirname "$npahp")/plugin-host.dylib"
npahead() { HOME="$npah" MGVF_NOTPROTON_VERSION=1.3.1 MGVF_NOTPROTON_FIELDS=all MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_FIX_AHEAD=1 MGVF_GAME_APPID=4115450 \
  MGVF_BOTTLE="$npc/ahead/compatdata/4115450/pfx" /bin/bash "$npc/fixes/install-pbz-fix.sh" "$npc/ahead/game" "$@" --plugin; }
mkdir -p "$npc/ahead/compatdata/4115450/pfx/drive_c" "$npc/ahead/game"; : > "$npc/ahead/game/PBZ.exe"; npahd0="$(cd "$npc/ahead" && find . | sort)"
npreg0="$(cat "$npfx/user.reg")"; npsys0="$(ls "$npsys")"; npplug0="$(ls -RA "$nplug" 2>/dev/null)"
for nppart in rawinput-fix.dll mgf-game-fixes.dll np-plugin-shared.conf; do
  mv "$npc/fixes/$nppart" "$npc/$nppart.aside"
  npst1="$(npw --status 2>/dev/null | head -1)"
  npout="$(MGVF_FIX_WAY=plugin npw 2>&1)" && nprc=0 || nprc=$?
  npaout="$(npahead --install 2>&1)" && nparc=0 || nparc=$?
  mv "$npc/$nppart.aside" "$npc/fixes/$nppart"
  [ "$npst1" = "plugin: no: $nppart is not beside the installer: update MacGameFix" ] \
    && [ "$nprc" != 0 ] && [ "$(ls -RA "$nplug" 2>/dev/null)" = "$npplug0" ] && [ "$(cat "$npfx/user.reg")" = "$npreg0" ] && [ "$(ls "$npsys")" = "$npsys0" ] && npown \
    && [ "$(cat "$nvdf")" = "$nvdf0" ] \
    && [ "$nparc" != 0 ] && printf '%s\n' "$npaout" | /usr/bin/grep -qF "$nppart is not beside the installer" && printf '%s\n' "$npaout" | /usr/bin/grep -q 'Nothing was changed' \
    && [ ! -e "$npahp" ] && [ "$(cd "$npc/ahead" && find . | sort)" = "$npahd0" ] \
    && say ok "pbz by its row without $nppart beside the installer: the row cannot go in, and an install by it, here or ahead of the game, writes nothing" \
    || say FAIL "pbz by its row: $nppart not beside the installer ($npst1, $nprc, $(printf '%s' "$npout" | tail -2 | tr '\n' '|'), $nparc, $(printf '%s' "$npaout" | tail -2 | tr '\n' '|'), $(ls -RA "$npahp" 2>/dev/null | tr '\n' ' '))"
done
[ "$(npahead --install 2>/dev/null | tail -1)" = installed ] && [ "$(npahead --status 2>/dev/null | tail -1)" = installed ] && cmp -s "$npahp/mgf-game-fixes/4115450/mgf-rawinput-fix.dll" "$FIX/rawinput-fix.dll" \
  && [ "$(npahead --restore 2>/dev/null | tail -1)" = restored ] && [ "$(npahead --status 2>/dev/null | tail -1)" = absent ] \
  || say FAIL "pbz by its row: ahead with every part beside the installer ($(npahead --status 2>&1 | tr '\n' '|'))"
rm -rf "$npah" "$npc/ahead"
# Refused before anything changes: Steam open for the agent's install (it found Steam closed:
# MGVF_HOST_MUST_BE_CLOSED; 75, the game waits for Steam to close), and options that start with a
# program. The same command with Steam closed and plain options goes in by the row, so the refusal
# is the row's way's. (From the window, Steam open puts the files in with the rows off, as for every
# row's fix; until 2026-12-15 the pipeline cache's own switch refused that install too.)
npreg0="$(cat "$npfx/user.reg")"; npsys0="$(ls "$npsys")"
npout="$(npsteam=1 MGVF_HOST_MUST_BE_CLOSED=1 MGVF_FIX_WAY=plugin npw 2>&1)" && nprc=0 || nprc=$?
[ "$nprc" = 75 ] && printf '%s' "$npout" | /usr/bin/grep -q 'Steam is open' && [ ! -e "$nprow" ] && [ ! -e "$nplug/mgf-4115450.conf" ] \
  && [ ! -e "$nplug/notproton-rosetta-pipeline-cache.dylib" ] && [ "$(cat "$nvdf")" = "$nvdf0" ] \
  && [ "$(cat "$npfx/user.reg")" = "$npreg0" ] && [ "$(ls "$npsys")" = "$npsys0" ] && npown \
  && say ok "pbz by its row: with Steam open since the agent looked, 75 and nothing is written" || say FAIL "pbz by its row: Steam open ($nprc, $(printf '%s' "$npout" | tail -2 | tr '\n' '|'))"
printf '"UserLocalConfigStore" { "Software" { "Valve" { "Steam" { "apps" { "4115450" { "LaunchOptions" "wrapper %%command%%" } } } } } }\n' > "$nvdf"
npout="$(MGVF_FIX_WAY=plugin npw 2>&1)" && nprc=0 || nprc=$?
[ "$nprc" != 0 ] && printf '%s' "$npout" | /usr/bin/grep -q 'start with a program' && [ ! -e "$nprow" ] && [ ! -e "$nplug/mgf-4115450.conf" ] \
  && [ ! -e "$nplug/notproton-rosetta-pipeline-cache.dylib" ] && [ "$(cat "$npfx/user.reg")" = "$npreg0" ] && [ "$(ls "$npsys")" = "$npsys0" ] && npown \
  && say ok "pbz by its row: options it cannot edit stop the install before anything changes" || say FAIL "pbz by its row: wrapper not refused up front ($nprc, $(printf '%s' "$npout" | tail -2 | tr '\n' '|'))"
printf '%s\n' "$nvdf0" > "$nvdf"
MGVF_FIX_WAY=plugin npw > "$W/pbzway.4.log" 2>&1; case "$(npwst)" in *"way: plugin|installed|") true ;; *) false ;; esac \
  && say ok "pbz by its row: with Steam closed and plain options the same install goes in by the row" \
  || say FAIL "pbz by its row: after the refusals ($(npwst), $(tail -2 "$W/pbzway.4.log" | tr '\n' '|'))"
npvdf1="$(cat "$nvdf")"; npls1="$(ls -RA "$nplug" "$npsys" "$npc/compatdata/4115450")"
npout="$(npsteam=1 npw --restore 2>&1)" && nprc=0 || nprc=$?
[ "$nprc" != 0 ] && printf '%s\n' "$npout" | /usr/bin/grep -q '^error: Quit Steam first' && [ "$(cat "$nvdf")" = "$npvdf1" ] \
  && [ "$(ls -RA "$nplug" "$npsys" "$npc/compatdata/4115450")" = "$npls1" ] && case "$(npwst)" in *"way: plugin|installed|") true ;; *) false ;; esac \
  && say ok "pbz by its row: a removal with Steam open changes nothing" \
  || say FAIL "pbz by its row: a removal with Steam open ($nprc, $(npwst), $(printf '%s' "$npout" | tail -2 | tr '\n' '|'))"
# Both ways in place (the registry way's own install, run beside the row as gfr_main runs it):
# that is half, and the row's way named takes the registry way out and keeps the row's switches.
GFR_INNER=1 npw > /dev/null 2>&1; echo "a run" > "$nprow/rawinput-fix.log"
case "$(npwst)" in *"|half|") true ;; *) false ;; esac && /usr/bin/grep -q 'in place both ways' <<< "$(npw --status 2>&1)" \
  && MGVF_FIX_WAY=plugin npw > "$W/pbzway.5.log" 2>&1 && case "$(npwst)" in *"way: plugin|installed|") true ;; *) false ;; esac \
  && [ "$(cat "$nprow/rawinput-fix.log" 2>/dev/null)" = "a run" ] \
  && ! /usr/bin/grep -q 'AppDefaults' "$npfx/user.reg" && [ ! -e "$npsys/msmpeg2vdec.dll.mgvf-stock" ] && npown && [ ! -e "$nplug/mgf-4115450.uses" ] \
  && /usr/bin/grep -q 'NOTPROTON_MGF_PBZ_DLLS_4115450=1 ' "$nvdf" && /usr/bin/grep -q 'NOTPROTON_MGF_ENGINE=1 ' "$nvdf" && ! /usr/bin/grep -q 'PIPELINE_CACHE' "$nvdf" \
  && say ok "pbz by its row: both ways in place is half, and the row's way named takes the registry way out with the row's switches, its folder and the DLL's log kept" \
  || say FAIL "pbz by its row: both ways ($(npwst), $(tail -3 "$W/pbzway.5.log" | tr '\n' '|'))"
# Back the registry way from the row (--folder, or MGVF_FIX_WAY=folder): the row goes, the registry
# values and the decoder come back, and a restore gives the launch options as they were.
npw install --folder > "$W/pbzway.6.log" 2>&1
case "$(npwst)" in *"way: folder|installed|") true ;; *) false ;; esac && /usr/bin/grep -qF 'AppDefaults\\PBZ.exe\\DllOverrides' "$npfx/user.reg" \
  && [ ! -e "$nprow/row.template" ] && [ ! -e "$nprow/system32" ] && [ -f "$nprow/fix.txt" ] && [ ! -e "$nplug/mgf-4115450.conf" ] && [ -f "$nplug/mgf-4115450.uses" ] && cmp -s "$npsys/msmpeg2vdec.dll" "$FIX/msmpeg2vdec-sw.dll" \
  && [ "$(cat "$npsys/msmpeg2vdec.dll.mgvf-stock" 2>/dev/null)" = "CrossOver's own msmpeg2vdec" ] \
  && /usr/bin/grep -q 'NOTPROTON_MGF_ENGINE=1 ' "$nvdf" && ! /usr/bin/grep -q 'NOTPROTON_MGF_PBZ_DLLS_4115450' "$nvdf" \
  && nplast="$(npw --restore 2>/dev/null | tail -1)" && [ "$nplast" = restored ] && [ "$(cat "$nvdf")" = "$nvdf0" ] && npown && [ ! -e "$nprow" ] \
  && case "$(npwst)" in *"|absent|") true ;; *) false ;; esac \
  && say ok "pbz by its row: --folder moves the fix from the row back to the registry way, and its restore gives the launch options as they were" \
  || say FAIL "pbz by its row: back to the registry way ($(npwst), $(tail -3 "$W/pbzway.6.log" | tr '\n' '|'))"
# Refused by NotProton's rows after the row's own checks passed (a NotProton older than the
# minimum): the folder the install made goes again, so nothing reads as half in place.
npout="$(HOME="$nhome" MGVF_BOTTLE="$npfx" MGVF_NOTPROTON_VERSION=1.2.9 MGVF_NOTPROTON_MINIMUM=1.3.0 MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_FIELDS=all MGVF_FIX_WAY=plugin \
  /bin/bash "$npc/fixes/install-pbz-fix.sh" "$npc/game" 2>&1)" && nprc=0 || nprc=$?
[ "$nprc" != 0 ] && printf '%s' "$npout" | /usr/bin/grep -q 'older than 1.3.0' && [ ! -e "$nprow" ] && [ ! -e "$nplug/mgf-game-fixes" ] \
  && case "$(npwst)" in *"|absent|") true ;; *) false ;; esac \
  && say ok "pbz by its row: refused by NotProton's rows, the install leaves no folder of the row behind" \
  || say FAIL "pbz by its row: refused by the rows ($nprc, $(npwst), $(ls -R "$nplug/mgf-game-fixes" 2>/dev/null | tr '\n' ' '))"
# Installed by the row on 41303 Rosetta, the game then moved to Preview 41073's runner, where the rows
# do not go in: a restore still takes out both shared rows, their libraries and the raw-input fix.
npb41303="$(cat "$npc/compatdata/4115450/notproton-build")"
np_off() { printf '27.0.0.41073-fex\nCrossOver Preview 27.0.0.41073 - Rosetta\n' > "$npc/compatdata/4115450/notproton-build"; }
np_none_left() {
  [ ! -e "$nplug/mgf-engine.dylib" ] && [ ! -e "$nplug/mgf-game-fixes.dll" ] && [ ! -e "$nplug/mgf-shared.conf" ] \
    && [ ! -e "$nplug/mgf-game-fixes" ] && [ ! -e "$nplug/mgf-4115450.conf" ] && [ ! -e "$nplug/mgf-4115450.uses" ] \
    && [ "$(cat "$nvdf")" = "$nvdf0" ] && npown
}
MGVF_FIX_WAY=plugin npw > "$W/pbzway.7.log" 2>&1
case "$(npwst)" in *"way: plugin|installed|") true ;; *) false ;; esac && [ -f "$nplug/mgf-engine.dylib" ] && [ -f "$nplug/mgf-game-fixes.dll" ] \
  && np_off && nplast="$(npw --restore 2>/dev/null | tail -1)" && case "$nplast" in restored*) true ;; *) false ;; esac \
  && case "$(npwst)" in *"|absent|") true ;; *) false ;; esac && np_none_left \
  && say ok "pbz by its row, moved off the 41303 Rosetta runner: the restore takes both shared rows, their libraries and the raw-input fix out" \
  || say FAIL "pbz by its row: restore off the runner ($nplast, $(npwst), $(ls "$nplug" | tr '\n' ' '))"
printf '%s\n' "$npb41303" > "$npc/compatdata/4115450/notproton-build"
# The same move, then an install by the row there and one beside the game (--folder): the row's way
# taken out by that install leaves no library of the rows behind either.
MGVF_FIX_WAY=plugin npw > /dev/null 2>&1; np_off
MGVF_FIX_WAY=plugin npw > /dev/null 2>&1; npw install --folder > "$W/pbzway.8.log" 2>&1
case "$(npwst)" in *"way: folder|installed|") true ;; *) false ;; esac && [ ! -e "$nplug/mgf-engine.dylib" ] && [ ! -e "$nplug/mgf-game-fixes.dll" ] \
  && nplast="$(npw --restore 2>/dev/null | tail -1)" && [ "$nplast" = restored ] && case "$(npwst)" in *"|absent|") true ;; *) false ;; esac && np_none_left \
  && say ok "pbz by its row, moved off the 41303 Rosetta runner: --folder takes the row's shared rows and their libraries out, and the restore leaves nothing" \
  || say FAIL "pbz by its row: --folder off the runner ($nplast, $(npwst), $(tail -2 "$W/pbzway.8.log" | tr '\n' '|'), $(ls "$nplug" | tr '\n' ' '))"
printf '%s\n' "$npb41303" > "$npc/compatdata/4115450/notproton-build"
rm -f "$npsys/msmpeg2vdec.dll"
# Where the Engine fixes row does not show the game the CPU (Preview 41073's runner), the row's way
# keeps the CPUID value for PBZ.exe in the prefix's registry, for the Rosetta improvement's ntdll.
printf '27.0.0.41073-fex\nCrossOver Preview 27.0.0.41073 - Rosetta\n' > "$npc/compatdata/4115450/notproton-build"
MGVF_FIX_WAY=plugin npw > "$W/pbzway.3.log" 2>&1
case "$(npwst)" in *"way: plugin|installed|") true ;; *) false ;; esac && /usr/bin/grep -qF '"WINE_ROSETTA_CPUID7_OR"="01800000,00400000"' "$npfx/user.reg" \
  && ! /usr/bin/grep -q 'native,builtin' "$npfx/user.reg" && ! /usr/bin/grep -q '^# shared rows' "$nplug/mgf-4115450.conf" && ! /usr/bin/grep -q 'NOTPROTON_MGF_ENGINE' "$nvdf" \
  && /usr/bin/grep -q 'note: this runner.s ntdll.so does not read WINE_ROSETTA_CPUID7_OR' "$W/pbzway.3.log" \
  && [ ! -e "$nprow/fix.txt" ] && [ ! -e "$nprow/mgf-rawinput-fix.dll" ] && ! /usr/bin/grep -q 'NOTPROTON_MGF_GAME_FIX' "$nvdf" \
  && /usr/bin/grep -qx "note: the raw-input fix is not put in here: only NotProton's Game fix row loads it, and it goes in with the Engine fixes row: on NotProton's 41303, 41428 or 41531 runner on Rosetta, with its plugin host" "$W/pbzway.3.log" \
  && say ok "pbz by its row on 41073: the CPUID value for PBZ.exe in the registry, no Engine fixes row nor raw-input fix, and the notes that the runner's ntdll.so must read it and why the raw-input fix is not put in" \
  || say FAIL "pbz by its row on 41073 ($(npwst), $(tail -3 "$W/pbzway.3.log" | tr '\n' '|'))"
MGVF_STEAM_RUNNING=0 HOME="$nhome" MGVF_BOTTLE="$npfx" /bin/bash -c '. "$0/bottles.sh"; user_reg_edit "$1" delete "Software\\Wine\\AppDefaults\\PBZ.exe\\Environment" "WINE_ROSETTA_CPUID7_OR"' "$npc/fixes" "$npfx"
case "$(npwst)" in *"way: plugin|half|") true ;; *) false ;; esac && MGVF_FIX_WAY=plugin npw > /dev/null 2>&1 && case "$(npwst)" in *"way: plugin|installed|") true ;; *) false ;; esac \
  && say ok "pbz by its row on 41073: the CPUID value taken out is half, and an install puts it back" || say FAIL "pbz by its row on 41073: half ($(npwst))"
nplast="$(npw --restore 2>/dev/null | tail -1)"
case "$nplast" in restored*) true ;; *) false ;; esac && ! /usr/bin/grep -q 'WINE_ROSETTA_CPUID7_OR' "$npfx/user.reg" && [ "$(cat "$nvdf")" = "$nvdf0" ] && [ ! -e "$nprow" ] \
  && say ok "pbz by its row on 41073: restored, the CPUID value with it" || say FAIL "pbz by its row on 41073: restore ($nplast, $(npwst))"

# F1 25 through Swofty Launcher, in a NotProton prefix: the launcher copied from the player's
# own download, the play script beside it, two registry values and a link in the prefix, the
# library that keeps the game's memory low, and the script before %command% in Steam's launch
# options. A disposable HOME with a stand-in for NotProton's plugin host, a stock runner (the
# library does 0038's job), and a release .zip made here (nothing is downloaded).
fc="$W/f125"; fhome="$fc/home"; fpfx="$fc/compatdata/3059520/pfx"; fstore="$fc/store"
mkdir -p "$fpfx/drive_c/Program Files (x86)/Steam" "$fc/fixes" "$fc/game" "$fc/runner/lib/wine/x86_64-unix" "$fc/rel/swofty-launcher-v9.9.9-windows-x86_64/bin" "$fc/rel/swofty-launcher-v9.9.9-windows-x86_64/loader"
touch "$fc/game/F1_25.exe" "$fpfx/system.reg"
freg0='WINE REGISTRY Version 2\n#arch=win64\n\n[Software\\\\Valve\\\\Steam\\\\ActiveProcess] 1795450608\n#time=1dd7b660a4f4a78\n"pid"=dword:00000020\n'
printf "$freg0" > "$fpfx/user.reg"
printf '27.0.0.41303-fex\nCrossOver 2026 11 11-ARM64 - Rosetta\n' > "$fc/compatdata/3059520/notproton-build"
echo stock > "$fc/runner/lib/wine/x86_64-unix/ntdll.so"
echo launcher > "$fc/rel/swofty-launcher-v9.9.9-windows-x86_64/bin/swofty.exe"; echo core > "$fc/rel/swofty-launcher-v9.9.9-windows-x86_64/loader/version.dll"
(cd "$fc/rel" && ditto -c -k --keepParent swofty-launcher-v9.9.9-windows-x86_64 "$fc/sw.zip")
for n in install-f125-swofty.sh bottles.sh np-prefix-build.sh f125-swofty-play.sh f125-swofty-run.cmd steam-launch-options.pl notproton-plugins.sh np-plugin-f125-swofty.conf mgf-engine.dylib np-plugin-shared.conf; do cp "$FIX/$n" "$fc/fixes/$n"; done
# Swofty Launcher's window modules, as the Wine modules catalog names them (MGVF_MODULES unset: beside the installer).
for n in dwrite.dll directmanipulation.dll; do echo "ours $n" > "$fc/fixes/engine-27.0.0.41303-x86_64-windows-$n"; done
fnp="$fhome/Library/Application Support/notproton"; mkdir -p "$fnp"; fplug="$fnp/plugins"; echo host > "$fnp/plugin-host.dylib"
sed -i '' 's|/bin/ps -axo comm=|/usr/bin/true|' "$fc/fixes/steam-launch-options.pl"
fsteam="$fhome/Library/Application Support/Steam"; fvdf="$fsteam/userdata/1/config/localconfig.vdf"; mkdir -p "$(dirname "$fvdf")" "$fsteam/config"
fvdf_with() { printf '"UserLocalConfigStore" { "Software" { "Valve" { "Steam" { "apps" { "3059520" { "LaunchOptions" "%s" } } } } } }\n' "$1" > "$fvdf"; }
fvdf_with 'MGF_FANS=max %command%'; fvdf0="$(cat "$fvdf")"
mkdir -p "$fsteam/depotcache" "$fsteam/logs"; echo list > "$fsteam/depotcache/3059521_44.manifest"; echo log > "$fsteam/logs/content_log.txt"
printf '"AppState"\n{\n\t"appid"\t\t"3059520"\n\t"InstalledDepots"\n\t{\n\t\t"3059521"\n\t\t{\n\t\t\t"manifest"\t\t"44"\n\t\t\t"size"\t\t"1"\n\t\t}\n\t\t"3059522"\n\t\t{\n\t\t\t"manifest"\t\t"55"\n\t\t}\n\t}\n\t"UserConfig"\n\t{\n\t}\n}\n' > "$fc/appmanifest_3059520.acf"
fbridge="$fpfx/drive_c/Program Files (x86)/Steam"
printf '"users"\n{\n\t"76561198037788801"\n\t{\n\t\t"AccountName"\t\t"someone"\n\t\t"MostRecent"\t\t"1"\n\t}\n}\n' > "$fsteam/config/loginusers.vdf"
f1env() { env HOME="$fhome" MGVF_BOTTLE="$fpfx" MGVF_CX="$fc/runner" MGVF_SWOFTY_STORE="$fstore" MGVF_NOTPROTON_VERSION=1.3.1 MGVF_STEAM_RUNNING=0 "$@"; }
f1() { f1env MGVF_SWOFTY="$fc/sw.zip" /bin/bash "$fc/fixes/install-f125-swofty.sh" "$fc/game" "$@"; }
f1st() { f1 --status 2>/dev/null | tail -1; }
# Each switch once, before the play script, which stands right before %command%.
fswitched() {
  local o; o="$(/usr/bin/sed -n 's/.*"LaunchOptions" "\(.*\)".*/\1/p' "$fvdf")"
  for k in "$@"; do case " $o " in *" ${k}=1 "*) ;; *) return 1 ;; esac; done
  case "$o" in *"\\\"$fstore/f125-swofty-play.sh\\\" %command%") ;; *) return 1 ;; esac
  [ "$(printf '%s' "$o" | /usr/bin/grep -o 'f125-swofty-play.sh' | /usr/bin/grep -c .)" = 1 ]
}
flogin="$fpfx/drive_c/Program Files (x86)/Steam/config/loginusers.vdf"
fprof="$fpfx/drive_c/users/steamuser/AppData/Local/Swofty/profiles"; mkdir -p "$fprof"
for n in default race-setup 'bad name' vanilla; do echo '{}' > "$fprof/$n.json"; done
[ "$(f1st)" = absent ] && say ok "f1 25 in NotProton: absent before" || say FAIL "f1 25: absent before ($(f1st))"
f1 > "$W/f125.install.log" 2>&1 || say FAIL "f1 25: install failed: $(tail -2 "$W/f125.install.log")"
[ "$(f1st)" = installed ] && [ "$(cat "$fstore/launcher/bin/swofty.exe")" = launcher ] && [ -f "$fstore/launcher/loader/version.dll" ] \
  && cmp -s "$fstore/f125-swofty-play.sh" "$FIX/f125-swofty-play.sh" && [ -x "$fstore/f125-swofty-play.sh" ] && cmp -s "$fstore/f125-swofty-run.cmd" "$FIX/f125-swofty-run.cmd" \
  && /usr/bin/grep -qx '"version"="native,builtin"' "$fpfx/user.reg" && /usr/bin/grep -qx '"ActiveUser"=dword:049ee881' "$fpfx/user.reg" \
  && [ -L "$flogin" ] && /usr/bin/grep -q someone "$flogin" \
  && [ "$(cat "$fbridge/depotcache/3059521_44.manifest")" = list ] && [ ! -e "$fbridge/depotcache/3059522_55.manifest" ] && [ "$(cat "$fbridge/logs/content_log.txt")" = log ] \
  && fswitched NOTPROTON_MGF_MODTOOL NOTPROTON_MGF_ENGINE && /usr/bin/grep -q 'MGF_FANS=max' "$fvdf" \
  && [ "$(/usr/bin/grep -c '^\[' "$fplug/mgf-3059520.uses")" = 0 ] && /usr/bin/grep -qx '# shared rows: NOTPROTON_MGF_ENGINE NOTPROTON_MGF_MODTOOL NOTPROTON_MGF_PLAY NOTPROTON_MGF_PROFILE' "$fplug/mgf-3059520.uses" \
  && [ "$(/usr/bin/grep -c '^\[' "$fplug/mgf-shared.conf")" = 4 ] && /usr/bin/grep -qx '\[NOTPROTON_MGF_ENGINE\]' "$fplug/mgf-shared.conf" \
  && /usr/bin/grep -qx 'choice = default = default' "$fplug/mgf-shared.conf" && /usr/bin/grep -qx 'choice = race-setup = race-setup' "$fplug/mgf-shared.conf" \
  && ! /usr/bin/grep -q 'choice = bad' "$fplug/mgf-shared.conf" && [ "$(/usr/bin/grep -c '^choice = vanilla' "$fplug/mgf-shared.conf")" = 1 ] \
  && /usr/bin/grep -qx '\[NOTPROTON_MGF_MODTOOL\]' "$fplug/mgf-shared.conf" && /usr/bin/grep -qx '\[NOTPROTON_MGF_PLAY\]' "$fplug/mgf-shared.conf" \
  && [ "$(/usr/bin/grep -c '^apps = 3059520$' "$fplug/mgf-shared.conf")" = 3 ] && [ "$(/usr/bin/grep -c '^apps' "$fplug/mgf-shared.conf")" = 3 ] \
  && [ "$(/usr/bin/grep -c '^description = ' "$fplug/mgf-shared.conf")" = 4 ] && [ "$(/usr/bin/grep -c '^label = .* (MacGameFix)$' "$fplug/mgf-shared.conf")" = 4 ] \
  && /usr/bin/grep -qx 'requires = Library/Application Support/notproton/plugins/mgf-engine.dylib' "$fplug/mgf-shared.conf" && cmp -s "$fplug/mgf-engine.dylib" "$FIX/mgf-engine.dylib" \
  && ! /usr/bin/grep -q 'NOTPROTON_MGF_PLAY' "$fvdf" \
  && cmp -s "$fstore/window/x86_64-windows/dwrite.dll" "$fc/fixes/engine-27.0.0.41303-x86_64-windows-dwrite.dll" \
  && cmp -s "$fstore/window/x86_64-windows/directmanipulation.dll" "$fc/fixes/engine-27.0.0.41303-x86_64-windows-directmanipulation.dll" \
  && /usr/bin/grep -qx '\[mgf-f125-swofty-window\]' "$fnp/variants/mgf-f125-swofty.conf" && /usr/bin/grep -qx "src = $fstore/window" "$fnp/variants/mgf-f125-swofty.conf" \
  && /usr/bin/grep -qx 'build = 27.0.0.41303-fex' "$fnp/variants/mgf-f125-swofty.conf" && /usr/bin/grep -qx 'apps = 3059520' "$fnp/variants/mgf-f125-swofty.conf" \
  && say ok "f1 25 in NotProton: Swofty Launcher's window gets the two Wine modules as a runner variant for 41303; the player's launcher, the play script, the two values, the links, no row of its own but four shared rows for it, each saying where it was played, Swofty's profiles offered by name (not one it could not carry, nor vanilla twice), the engine library, both shared switches and the script in the launch options, on a runner without patch 0038" || say FAIL "f1 25: installed ($(f1st)): $(tail -3 "$W/f125.install.log")"
# Before you play (MGVF-BY-HAND-AFTER): from the window, the warning as one "WARNING: " line after
# "installed", then what Play does; a terminal gets it in a box.
fapp="$(MGVF_FRONTEND=app f1 2>&1)"
/usr/bin/grep -q '^  \*  WARNING: AT YOUR OWN RISK' "$W/f125.install.log" && [ "$(f1st)" = installed ] \
  && printf '%s\n' "$fapp" | /usr/bin/sed -n '/^installed$/,$p' | /usr/bin/grep -q "^  WARNING: AT YOUR OWN RISK. MacGameFix takes no responsibility for failures in the game. F1 25 now starts without EA AntiCheat" \
  && ! printf '%s\n' "$fapp" | /usr/bin/sed -n '/^installed$/,$p' | /usr/bin/grep -q '\*\*\*' \
  && printf '%s\n' "$fapp" | /usr/bin/sed -n '/^installed$/,$p' | /usr/bin/grep -q "^  Steam's Play now starts F1 25 through Swofty Launcher" \
  && /usr/bin/grep -qx '# MGVF-BY-HAND-AFTER: Before you play' "$FIX/install-f125-swofty.sh" \
  && say ok "f1 25: Before you play, the warning as one line for the window and in a box for a terminal" || say FAIL "f1 25: before you play ($(f1st), $(printf '%s' "$fapp" | tail -4 | tr '\n' ' '))"
mv "$fnp/plugin-host.dylib" "$fnp/plugin-host.away"
fout="$(f1 --status 2>&1)"   # read whole: a reader that leaves early would end the status with a broken pipe
[ "$(f1st)" = half ] && case "$fout" in *"NotProton 1.3.0 and later have the plugin host, and NotProton's Update brings it"*) true ;; *) false ;; esac \
  && say ok "f1 25 in NotProton: without NotProton's plugin host it is half, and says NotProton has it from 1.3.0 and its Update brings it" || say FAIL "f1 25: no plugin host ($(f1st))"
mv "$fnp/plugin-host.away" "$fnp/plugin-host.dylib"
echo '# older' >> "$fstore/f125-swofty-play.sh"
[ "$(f1st)" = outdated ] && f1 > /dev/null 2>&1 && [ "$(f1st)" = installed ] \
  && say ok "f1 25 in NotProton: an older play script is outdated, and installing again brings this one" || say FAIL "f1 25: outdated ($(f1st))"
MGVF_BOTTLE="$fpfx" /bin/bash -c '. "$0/bottles.sh"; user_reg_edit "$1" delete "Software\\Wine\\AppDefaults\\F1_25.exe\\DllOverrides" version' "$FIX" "$fpfx"
[ "$(f1st)" = half ] && f1 > /dev/null 2>&1 && [ "$(f1st)" = installed ] \
  && say ok "f1 25 in NotProton: the override taken out is half, and installing again repairs it" || say FAIL "f1 25: half and repair ($(f1st))"
rm -f "$fbridge/depotcache/3059521_44.manifest"
[ "$(f1st)" = half ] && f1 > /dev/null 2>&1 && [ "$(f1st)" = installed ] && [ -L "$fbridge/depotcache/3059521_44.manifest" ] \
  && say ok "f1 25 in NotProton: a link to Steam's list taken out is half, and installing again repairs it" || say FAIL "f1 25: half and repair ($(f1st))"
rm -f "$fplug/mgf-engine.dylib"
[ "$(f1st)" = half ] && f1 > /dev/null 2>&1 && [ "$(f1st)" = installed ] && cmp -s "$fplug/mgf-engine.dylib" "$FIX/mgf-engine.dylib" \
  && say ok "f1 25 in NotProton: the library taken out is half, and installing again puts it back" || say FAIL "f1 25: library repair ($(f1st))"
echo "ours dwrite.dll, a newer build" > "$fc/fixes/engine-27.0.0.41303-x86_64-windows-dwrite.dll"
[ "$(f1st)" = half ] && f1 > /dev/null 2>&1 && [ "$(f1st)" = installed ] && cmp -s "$fstore/window/x86_64-windows/dwrite.dll" "$fc/fixes/engine-27.0.0.41303-x86_64-windows-dwrite.dll" \
  && mv "$fc/fixes/engine-27.0.0.41303-x86_64-windows-dwrite.dll" "$fc/dwrite.away" && ! f1 > "$W/f125.nowindow.log" 2>&1 && /usr/bin/grep -q 'update MacGameFix' "$W/f125.nowindow.log" \
  && say ok "f1 25 in NotProton: a newer window module in the catalog is half and installing again brings it; a catalog without one is refused" || say FAIL "f1 25: window modules ($(f1st)): $(tail -2 "$W/f125.nowindow.log" 2>/dev/null)"
[ -f "$fc/dwrite.away" ] && mv "$fc/dwrite.away" "$fc/fixes/engine-27.0.0.41303-x86_64-windows-dwrite.dll"
# The game moved to NotProton's runner for CrossOver Preview 41428: the window's variant is 41303's,
# so it reads half, and installing again brings 41428's two modules and a variant for that build.
for n in dwrite.dll directmanipulation.dll; do echo "ours $n, 41428" > "$fc/fixes/engine-27.0.0.41428-x86_64-windows-$n"; done
printf '27.0.0.41428-fex\nCrossOver 2026 12 11-ARM64 - Rosetta\n' > "$fc/compatdata/3059520/notproton-build"
[ "$(f1st)" = half ] && f1 > /dev/null 2>&1 && [ "$(f1st)" = installed ] \
  && cmp -s "$fstore/window/x86_64-windows/dwrite.dll" "$fc/fixes/engine-27.0.0.41428-x86_64-windows-dwrite.dll" \
  && cmp -s "$fstore/window/x86_64-windows/directmanipulation.dll" "$fc/fixes/engine-27.0.0.41428-x86_64-windows-directmanipulation.dll" \
  && /usr/bin/grep -qx 'build = 27.0.0.41428-fex' "$fnp/variants/mgf-f125-swofty.conf" && ! /usr/bin/grep -q '41303' "$fnp/variants/mgf-f125-swofty.conf" \
  && say ok "f1 25 in NotProton on 41428: the window's variant of 41303 is half there, and installing again brings 41428's modules and a variant for it" \
  || say FAIL "f1 25 on 41428 ($(f1st))"
printf '27.0.0.41303-fex\nCrossOver 2026 11 11-ARM64 - Rosetta\n' > "$fc/compatdata/3059520/notproton-build"
f1 > /dev/null 2>&1
last="$(f1 --restore 2>/dev/null | tail -1)"
[ "$last" = restored ] && [ "$(f1st)" = absent ] && [ "$(cat "$fvdf")" = "$fvdf0" ] && [ "$(cat "$fpfx/user.reg")" = "$(printf "$freg0")" ] \
  && [ ! -e "$fplug/mgf-3059520.uses" ] && [ ! -e "$fplug/mgf-shared.conf" ] && [ ! -e "$fplug/mgf-engine.dylib" ] && [ ! -e "$flogin" ] && [ ! -L "$flogin" ] && [ ! -L "$fbridge/depotcache/3059521_44.manifest" ] && [ ! -L "$fbridge/logs/content_log.txt" ] && [ ! -e "$fstore/f125-swofty-play.sh" ] && [ -f "$fstore/launcher/bin/swofty.exe" ] && [ ! -e "$fpfx/.mgf-f125-swofty" ] \
  && [ ! -e "$fnp/variants/mgf-f125-swofty.conf" ] && [ ! -e "$fstore/window" ] \
  && say ok "f1 25 in NotProton: restored, the launch options and the registry as they were, the library and the window's variant out, the launcher kept" || say FAIL "f1 25: restore ($last, $(f1st))"
# A profile made in Swofty's window since: the fix reads half, and installing again offers it.
f1 > /dev/null 2>&1; echo '{}' > "$fprof/wet.json"
[ "$(f1st)" = half ] && f1 > /dev/null 2>&1 && [ "$(f1st)" = installed ] && /usr/bin/grep -qx 'choice = wet = wet' "$fplug/mgf-shared.conf" \
  && rm -f "$fprof/wet.json" && [ "$(f1st)" = half ] && f1 > /dev/null 2>&1 && ! /usr/bin/grep -q 'choice = wet' "$fplug/mgf-shared.conf" \
  && say ok "f1 25 in NotProton: a Swofty profile made or removed since reads half, and installing again offers what is there" || say FAIL "f1 25: profiles followed ($(f1st))"
f1 --restore > /dev/null 2>&1
# A row MacGameFix switches on for every game goes in front of the play script, which stays
# (RowsByGame, steam-launch-options.pl --keep, 2026-12-15): the fix still reads installed, its
# restore takes out only what it put in, and the row's own restore then gives the options back.
frow() { HOME="$fhome" MGVF_STEAM_RUNNING=0 /usr/bin/perl "$fc/fixes/steam-launch-options.pl" "$1" 3059520 "$W/f125-row.json" --keep "$fstore/f125-swofty-play.sh" NOTPROTON_MGF_AUDIO_RATE=1; }
f1 > /dev/null 2>&1; frow install > /dev/null 2>&1
fo="$(/usr/bin/sed -n 's/.*"LaunchOptions" "\(.*\)".*/\1/p' "$fvdf")"
case "$fo" in "NOTPROTON_MGF_AUDIO_RATE=1 "*) true ;; *) false ;; esac && fswitched NOTPROTON_MGF_AUDIO_RATE NOTPROTON_MGF_MODTOOL NOTPROTON_MGF_ENGINE && [ "$(f1st)" = installed ] \
  && f1 > /dev/null 2>&1 && [ "$(f1st)" = installed ] && fswitched NOTPROTON_MGF_AUDIO_RATE \
  && [ "$(f1 --restore 2>/dev/null | tail -1)" = restored ] && [ "$(f1st)" = absent ] \
  && [ "$(/usr/bin/sed -n 's/.*"LaunchOptions" "\(.*\)".*/\1/p' "$fvdf")" = "NOTPROTON_MGF_AUDIO_RATE=1 MGF_FANS=max %command%" ] \
  && frow restore > /dev/null 2>&1 && [ "$(cat "$fvdf")" = "$fvdf0" ] \
  && say ok "f1 25 in NotProton: a row put in front of the play script leaves the fix installed, its restore takes out only its own, and the row's restore gives the options back" \
  || say FAIL "f1 25: a row in front of the play script ($(f1st)): $(/usr/bin/sed -n 's/.*"LaunchOptions" "\(.*\)".*/\1/p' "$fvdf")"
rm -f "$W/f125-row.json"
# Two games on the shared rows: each row's apps are the games that use it (Engine fixes has none:
# it shows on every game), and removing one leaves the rows, their library and the other game's
# app. A stand-in descriptor plays FC 27's part.
printf '# MacGameFix writes this file for app 4080220 and removes it with the fix; edits do not last.\n# shared rows: NOTPROTON_MGF_ENGINE NOTPROTON_MGF_MODTOOL NOTPROTON_MGF_PLAY\n' > "$fplug/mgf-4080220.uses"
f1 > /dev/null 2>&1
[ "$(f1st)" = installed ] && [ "$(/usr/bin/grep -c '^apps = ' "$fplug/mgf-shared.conf")" = 5 ] && [ "$(/usr/bin/grep -c '^apps = 4080220$' "$fplug/mgf-shared.conf")" = 2 ] \
  && f1 --restore > /dev/null 2>&1 && [ "$(f1st)" = absent ] && /usr/bin/grep -qx 'apps = 4080220' "$fplug/mgf-shared.conf" && ! /usr/bin/grep -q 'apps = 3059520' "$fplug/mgf-shared.conf" \
  && cmp -s "$fplug/mgf-engine.dylib" "$FIX/mgf-engine.dylib" \
  && say ok "f1 25 in NotProton: two games share the rows, and removing one leaves them and the library for the other" || say FAIL "f1 25: shared engine row ($(f1st))"
# A game whose fix uses no shared row writes the shared file again too, and names no template:
# Engine fixes still gets no apps from it (FH5's install took the row off every other game's page).
[ "$(printf '4080220 NOTPROTON_MGF_ENGINE\n4080220 NOTPROTON_MGF_MODTOOL\n' | HOME="$fhome" MGVF_NOTPROTON_VERSION=1.3.1 /bin/bash -c '. "$1"; NP_SHARED_TEMPLATE=""; np_shared_expected' _ "$FIX/notproton-plugins.sh" | /usr/bin/grep -c '^apps = ')" = 1 ] \
  && say ok "shared rows: written by a game that names no template, Engine fixes still shows on every game" || say FAIL "shared rows: Engine fixes got apps from a game that names no template"
rm -f "$fplug/mgf-4080220.uses" "$fplug/mgf-shared.conf" "$fplug/mgf-engine.dylib"
# The rows kept for every game (notproton-every-game.sh): Engine fixes for a Mac where no game's
# fix was installed, put in only with Steam and NotProton closed, by the writer the games use.
egh="$W/every/home"; egnp="$egh/Library/Application Support/notproton"; egp="$egnp/plugins"
egtool="$egh/Library/Application Support/Steam/compatibilitytools.d/notproton-a"; mkdir -p "$egtool"
printf '      split("label description section on off depends requires inject env tools type choice default apps patch group improves needed_for", f, " ")\n      if (names[i] == "group") next\n' > "$egtool/run"
eg() { HOME="$egh" MGVF_NOTPROTON_VERSION=1.3.1 MGVF_STEAM_RUNNING="${egsteam:-0}" MGVF_NOTPROTON_RUNNING="${egapp:-0}" /bin/bash "$FIX/notproton-every-game.sh" "$@"; }
egst() { eg --status 2>/dev/null | tail -1; }
[ "$(egst)" = unavailable ] && ! eg > /dev/null 2>&1 && [ ! -d "$egp" ] \
  && say ok "every game's rows: with no NotProton there is nothing to install into, and nothing is made" || say FAIL "every game's rows: no NotProton ($(egst))"
mkdir -p "$egnp"
[ "$(egst)" = unavailable ] && /usr/bin/grep -q "plugin host is not installed" <<< "$(eg --status 2>&1)" \
  && say ok "every game's rows: a NotProton with no plugin host could not load the library, so they are not offered" || say FAIL "every game's rows: no plugin host ($(egst))"
echo host > "$egnp/plugin-host.dylib"
[ "$(egst)" = absent ] && say ok "every game's rows: absent before an install" || say FAIL "every game's rows: before an install ($(egst))"
# A NotProton older than the first one the plugins are for (notproton-versions.json beside the
# installer: 1.3.1) gets no rows; one that has them already is still kept up (below).
egold() { HOME="$egh" MGVF_NOTPROTON_VERSION="$1" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 /bin/bash "$FIX/notproton-every-game.sh" 2>&1; }
egout="$(egold 1.2.9.4-plugins.1)" && egrc=0 || egrc=$?
[ "$egrc" = 1 ] && printf '%s' "$egout" | /usr/bin/grep -q "NotProton 1.2.9.4-plugins.1 is older than 1.3.1, the first one MacGameFix's plugins work with" \
  && printf '%s' "$egout" | /usr/bin/grep -q "nothing was changed" && [ ! -d "$egp" ] \
  && say ok "every game's rows: a NotProton older than 1.3.1 gets none, and the refusal names the version needed" || say FAIL "every game's rows: an older NotProton ($egrc, $egout)"
egout="$(egsteam=1 eg 2>&1)" && egrc=0 || egrc=$?
[ "$egrc" = 1 ] && printf '%s' "$egout" | /usr/bin/grep -q "Steam is open. Quit Steam" && [ ! -d "$egp" ] \
  && say ok "every game's rows: with Steam open the install is refused and nothing is written" || say FAIL "every game's rows: Steam open ($egrc, $egout)"
egout="$(egapp=1 eg 2>&1)" && egrc=0 || egrc=$?
[ "$egrc" = 1 ] && printf '%s' "$egout" | /usr/bin/grep -q "NotProton is open. Quit NotProton" && [ ! -d "$egp" ] \
  && say ok "every game's rows: and with NotProton's app open" || say FAIL "every game's rows: NotProton open ($egrc, $egout)"
eg > /dev/null 2>&1
egout="$(egold 1.2.9)" && egrc=0 || egrc=$?
[ "$egrc" = 0 ] && say ok "every game's rows: installed already, they are still kept up on an older NotProton" || say FAIL "every game's rows: kept on an older NotProton ($egrc, $egout)"
[ "$(egst)" = installed ] && /usr/bin/grep -qx '\[NOTPROTON_MGF_ENGINE\]' "$egp/mgf-shared.conf" && [ "$(/usr/bin/grep -c '^\[' "$egp/mgf-shared.conf")" = 1 ] \
  && ! /usr/bin/grep -q '^apps' "$egp/mgf-shared.conf" && /usr/bin/grep -qx 'group = MacGameFix / Game fixes' "$egp/mgf-shared.conf" \
  && /usr/bin/grep -q '^needed_for = 3059520 ' "$egp/mgf-shared.conf" && cmp -s "$FIX/mgf-engine.dylib" "$egp/mgf-engine.dylib" \
  && /usr/bin/grep -qx '# shared rows: NOTPROTON_MGF_ENGINE' "$egp/mgf-every-game.uses" \
  && say ok "every game's rows: installed with both closed, Engine fixes is on every game's page with its library, and no other shared row" || say FAIL "every game's rows: install ($(egst), $(cat "$egp/mgf-shared.conf" 2>/dev/null | tr '\n' '|'))"
# A game's fix that uses the shared rows, after: its rows join, Engine fixes is still for every
# game, and removing the game's leaves Engine fixes and the library.
printf '# MacGameFix writes this file for app 4080220 and removes it with the fix; edits do not last.\n# shared rows: NOTPROTON_MGF_ENGINE NOTPROTON_MGF_MODTOOL\n' > "$egp/mgf-4080220.uses"
egwrite() { ( HOME="$egh"; export MGVF_NOTPROTON_VERSION=1.3.1; . "$FIX/notproton-plugins.sh"; NP_SHARED_TEMPLATE="$FIX/np-plugin-shared.conf"; NP_SHARED_LIBRARY="$FIX/mgf-engine.dylib"; NP_SHARED_GROUP=MacGameFix; np_shared_write ); }
egwrite
[ "$(/usr/bin/grep -c '^\[' "$egp/mgf-shared.conf")" = 2 ] && [ "$(/usr/bin/grep -c '^apps = ' "$egp/mgf-shared.conf")" = 1 ] && /usr/bin/grep -qx 'apps = 4080220' "$egp/mgf-shared.conf" \
  && ! /usr/bin/grep -qx 'apps = 0' "$egp/mgf-shared.conf" && [ "$(egst)" = installed ] \
  && say ok "every game's rows: a game's fix adds its own rows to the same file, for its app alone, and Engine fixes stays for every game" || say FAIL "every game's rows: with a game ($(cat "$egp/mgf-shared.conf" | tr '\n' '|'))"
rm -f "$egp/mgf-4080220.uses"; egwrite
[ "$(/usr/bin/grep -c '^\[' "$egp/mgf-shared.conf")" = 1 ] && [ "$(egst)" = installed ] && [ -f "$egp/mgf-engine.dylib" ] \
  && say ok "every game's rows: the game's fix removed, Engine fixes and its library stay" || say FAIL "every game's rows: after the game left ($(egst))"
echo "description = edited by hand" >> "$egp/mgf-shared.conf"
[ "$(egst)" = half ] && egsteam=1 eg > /dev/null 2>&1 && [ "$(egst)" = installed ] \
  && say ok "every game's rows: once installed they are brought up to date with Steam open too" || say FAIL "every game's rows: upkeep ($(egst))"
printf 'not a build of ours' > "$egp/mgf-engine.dylib"
! eg > /dev/null 2>&1 && [ "$(cat "$egp/mgf-engine.dylib")" = "not a build of ours" ] \
  && say ok "every game's rows: a library there that MacGameFix never shipped is not replaced" || say FAIL "every game's rows: foreign library"
cp "$FIX/mgf-engine.dylib" "$egp/mgf-engine.dylib"
# NotProton's Plugins page deletes the file and the library it requires; the note stays.
rm -f "$egp/mgf-shared.conf" "$egp/mgf-engine.dylib"
[ "$(egst)" = absent ] && ! egsteam=1 eg > /dev/null 2>&1 && [ ! -e "$egp/mgf-shared.conf" ] && eg > /dev/null 2>&1 && [ "$(egst)" = installed ] \
  && say ok "every game's rows: deleted in NotProton they read absent, and come back only by an install with Steam closed" || say FAIL "every game's rows: deleted in NotProton ($(egst))"
# A Mac from before the note, where a game's fix put Engine fixes in: adopted, it reads installed
# with nothing rewritten, and it stays when that game's fix goes.
rm -f "$egp/mgf-every-game.uses"
printf '# MacGameFix writes this file for app 4080220 and removes it with the fix; edits do not last.\n# shared rows: NOTPROTON_MGF_ENGINE\n' > "$egp/mgf-4080220.uses"
egwrite; egbefore="$(cat "$egp/mgf-shared.conf")"
[ "$(egst)" = absent ] && egsteam=1 eg --adopt > /dev/null 2>&1 && [ "$(egst)" = installed ] && [ "$(cat "$egp/mgf-shared.conf")" = "$egbefore" ] \
  && rm -f "$egp/mgf-4080220.uses" && egwrite && [ "$(egst)" = installed ] && ! eg --adopt > /dev/null 2>&1 \
  && say ok "every game's rows: where a game's fix already put them in they are adopted as installed, with Steam open and nothing rewritten" || say FAIL "every game's rows: adopt ($(egst))"
rm -f "$egp/mgf-every-game.uses" "$egp/mgf-shared.conf"
! eg --adopt > /dev/null 2>&1 && [ ! -e "$egp/mgf-every-game.uses" ] && eg > /dev/null 2>&1 \
  && say ok "every game's rows: with no row there, there is nothing to adopt" || say FAIL "every game's rows: adopt with nothing"
# MacGameFix's Pipeline cache plugin beside them (the app's install of fixes/notproton-plugins.json):
# its file, its library and a game's switch. The rows for every game never carry the cache, and the
# install, the upkeep, the adoption and the removal leave the plugin's three as they are: one row for
# the cache, the plugin's (the user, 2026-12-15).
egpc() { printf '%s\n' '[NOTPROTON_MGF_PIPELINE_CACHE]' 'label = Pipeline cache' 'group = MacGameFix / Performance' 'on = 1' 'inject = 1' \
  'tools = notproton-fex-rosetta*' 'tools = notproton-preview*' 'requires = Library/Application Support/notproton/plugins/notproton-rosetta-pipeline-cache.dylib' > "$egp/mgf-pipeline-cache.conf"
  cp "$FIX/notproton-rosetta-pipeline-cache.dylib" "$egp/notproton-rosetta-pipeline-cache.dylib"; }
egpcsum() { cat "$egp/mgf-pipeline-cache.conf" 2>/dev/null; shasum -a 256 "$egp/notproton-rosetta-pipeline-cache.dylib" 2>/dev/null; }
egpc; egpc0="$(egpcsum)"
eg > /dev/null 2>&1 && [ "$(egst)" = installed ] && [ "$(egpcsum)" = "$egpc0" ] && ! /usr/bin/grep -q 'PIPELINE_CACHE\|pipeline-cache' "$egp/mgf-shared.conf" \
  && /usr/bin/grep -qx '# shared rows: NOTPROTON_MGF_ENGINE' "$egp/mgf-every-game.uses" \
  && echo "description = edited by hand" >> "$egp/mgf-shared.conf" && egsteam=1 eg > /dev/null 2>&1 && [ "$(egst)" = installed ] && [ "$(egpcsum)" = "$egpc0" ] \
  && eg --restore > /dev/null 2>&1 && [ "$(egst)" = absent ] && [ "$(egpcsum)" = "$egpc0" ] && [ ! -e "$egp/mgf-shared.conf" ] \
  && eg > /dev/null 2>&1 && [ "$(egst)" = installed ] && [ "$(egpcsum)" = "$egpc0" ] && [ "$(/usr/bin/grep -c '^\[NOTPROTON_MGF_PIPELINE_CACHE\]$' "$egp"/*.conf | awk -F: '{ n += $2 } END { print n }')" = 1 ] \
  && say ok "every game's rows: beside the Pipeline cache plugin, the install, the upkeep and the removal leave its file and library alone, and the cache has one row, the plugin's" \
  || say FAIL "every game's rows: beside the Pipeline cache plugin ($(egst), $(cat "$egp/mgf-shared.conf" 2>/dev/null | tr '\n' '|'))"
rm -f "$egp/mgf-pipeline-cache.conf" "$egp/notproton-rosetta-pipeline-cache.dylib"
# Removed while a game's fix uses the row: the note goes, the row and the library stay, and it says so.
printf '# MacGameFix writes this file for app 4080220 and removes it with the fix; edits do not last.\n# shared rows: NOTPROTON_MGF_ENGINE\n' > "$egp/mgf-4080220.uses"
egout="$(eg --restore 2>&1)"
printf '%s' "$egout" | /usr/bin/grep -q "the row stays, the fix of 1 game(s) uses it" && [ "$(egst)" = absent ] && /usr/bin/grep -qx '\[NOTPROTON_MGF_ENGINE\]' "$egp/mgf-shared.conf" && [ -f "$egp/mgf-engine.dylib" ] \
  && say ok "every game's rows: removed while a game's fix uses the row, it stays for that game and the removal says so" || say FAIL "every game's rows: restore with a game ($egout)"
rm -f "$egp/mgf-4080220.uses"; eg > /dev/null 2>&1
! egsteam=1 eg --restore > /dev/null 2>&1 && [ "$(egst)" = installed ] && eg --restore > /dev/null 2>&1 && [ "$(egst)" = absent ] \
  && [ ! -e "$egp/mgf-shared.conf" ] && [ ! -e "$egp/mgf-engine.dylib" ] && [ ! -e "$egp/mgf-every-game.uses" ] \
  && say ok "every game's rows: removed with both closed, the file, the library and the note are gone" || say FAIL "every game's rows: restore ($(egst), $(ls "$egp" | tr '\n' ' '))"
# An earlier install's mgf-low-allocations.dylib, the build PR #154 shipped, is taken out; a file of that name that is not that build stays.
if /usr/bin/git -C "$FIX" show 1a2cb2a:fixes/mgf-low-allocations.dylib > "$W/f125-old-lib" 2>/dev/null; then
  mkdir -p "$fplug"; cp "$W/f125-old-lib" "$fplug/mgf-low-allocations.dylib"
  f1 > "$W/f125.retire.log" 2>&1; [ ! -e "$fplug/mgf-low-allocations.dylib" ] && /usr/bin/grep -q 'no longer uses, taken out' "$W/f125.retire.log" \
    && echo other > "$fplug/mgf-low-allocations.dylib" && f1 > /dev/null 2>&1 && [ "$(cat "$fplug/mgf-low-allocations.dylib")" = other ] \
    && say ok "f1 25 in NotProton: the library an earlier install put in is taken out, and a file of that name that is not ours stays" || say FAIL "f1 25: retired library: $(tail -2 "$W/f125.retire.log")"
  rm -f "$fplug/mgf-low-allocations.dylib"; f1 --restore > /dev/null 2>&1
fi
# The player's switches are theirs: a row turned off stays off through another install, and the fix still reads installed.
f1 > /dev/null 2>&1; sed -i '' 's/NOTPROTON_MGF_MODTOOL=1 //' "$fvdf"
[ "$(f1st)" = installed ] && f1 > /dev/null 2>&1 && ! /usr/bin/grep -q 'NOTPROTON_MGF_MODTOOL' "$fvdf" && fswitched NOTPROTON_MGF_ENGINE \
  && say ok "f1 25 in NotProton: a row the player switched off is not a broken fix, and installing again leaves it off" || say FAIL "f1 25: the player's switch ($(f1st))"
# An install from before the memory row: its switch was never put in. The install that brings the row switches it on, once, and leaves the player's other switch as it is.
fsw="$fc/compatdata/3059520/.mgf-notproton-plugins-switched"
/usr/bin/sed -i '' '/^NOTPROTON_MGF_ENGINE=/d' "$fsw"; sed -i '' 's/NOTPROTON_MGF_ENGINE=1 //' "$fvdf"
[ "$(f1st)" = half ] && f1 > "$W/f125.newrow.log" 2>&1 && [ "$(f1st)" = installed ] && fswitched NOTPROTON_MGF_ENGINE && ! /usr/bin/grep -q 'NOTPROTON_MGF_MODTOOL' "$fvdf" \
  && /usr/bin/grep -q 'a row new to this fix' "$W/f125.newrow.log" && /usr/bin/grep -qx 'NOTPROTON_MGF_ENGINE=1' "$fsw" \
  && sed -i '' 's/NOTPROTON_MGF_ENGINE=1 //' "$fvdf" && f1 > /dev/null 2>&1 && ! /usr/bin/grep -q 'NOTPROTON_MGF_ENGINE' "$fvdf" \
  && say ok "f1 25 in NotProton: a row the fix gained and never switched on reads half; the install switches it on, once, and the player's other switch stays off" || say FAIL "f1 25: new row ($(f1st)): $(tail -2 "$W/f125.newrow.log")"
f1 --restore > /dev/null 2>&1; [ "$(cat "$fvdf")" = "$fvdf0" ] && [ "$(f1st)" = absent ] || say FAIL "f1 25: restore after the new row ($(f1st))"
# An install from before the rows: the script already in the options, the rows never switched. The switches still go in.
f1 > /dev/null 2>&1
rm -f "$fsw" "$fc/compatdata/3059520/.mgf-notproton-plugins.json" "$fplug/mgf-3059520.uses"
sed -i '' -e 's/NOTPROTON_MGF_MODTOOL=1 //' -e 's/NOTPROTON_MGF_ENGINE=1 //' "$fvdf"
f1 > "$W/f125.rows.log" 2>&1 && [ "$(f1st)" = installed ] && fswitched NOTPROTON_MGF_MODTOOL NOTPROTON_MGF_ENGINE \
  && say ok "f1 25 in NotProton: over an install from before the rows, the switches go in and the script stays once" || say FAIL "f1 25: rows over an earlier install ($(f1st)): $(tail -2 "$W/f125.rows.log")"
f1 --restore > /dev/null 2>&1; [ "$(f1st)" = absent ] || say FAIL "f1 25: restore after the rows ($(f1st))"
fvdf_with 'MGF_FANS=max %command%'
# Where NotProton knows groups, the rows carry one of the game's own; where it does not, none, as it would refuse the row.
MGVF_NOTPROTON_GROUPS=1 f1 > /dev/null 2>&1
[ "$(/usr/bin/grep -c '^group = MacGameFix / Mods$' "$fplug/mgf-shared.conf")" = 3 ] && [ "$(/usr/bin/grep -c '^group = MacGameFix / Game fixes$' "$fplug/mgf-shared.conf")" = 1 ] && ! /usr/bin/grep -q '^subgroup' "$fplug/mgf-shared.conf" && ! /usr/bin/grep -q '^label = .*MacGameFix' "$fplug/mgf-shared.conf" && ! /usr/bin/grep -q '^description = .*MacGameFix' "$fplug/mgf-shared.conf" && [ "$(MGVF_NOTPROTON_GROUPS=1 f1 --status 2>/dev/null | tail -1)" = installed ] \
  && say ok "f1 25 in NotProton: with a NotProton that knows groups, every shared row is in MacGameFix's group and names it nowhere else" || say FAIL "f1 25: grouped rows ($(MGVF_NOTPROTON_GROUPS=1 f1 --status 2>/dev/null | tail -1))"
f1 > /dev/null 2>&1; ! /usr/bin/grep -q '^group' "$fplug/mgf-shared.conf" && [ "$(/usr/bin/grep -c '^label = .* (MacGameFix)$' "$fplug/mgf-shared.conf")" = 4 ] && [ "$(f1st)" = installed ] \
  && say ok "f1 25 in NotProton: with one that does not, the rows carry no group and their labels name MacGameFix" || say FAIL "f1 25: ungrouped rows ($(f1st))"
f1 --restore > /dev/null 2>&1
# What the user had before stays theirs: an override, an ActiveUser and a loginusers.vdf of their own.
MGVF_BOTTLE="$fpfx" /bin/bash -c '. "$0/bottles.sh"; user_reg_edit "$1" set "Software\\Wine\\AppDefaults\\F1_25.exe\\DllOverrides" version native,builtin; user_reg_edit "$1" setdword "Software\\Valve\\Steam\\ActiveProcess" ActiveUser 7' "$FIX" "$fpfx"
mkdir -p "$(dirname "$flogin")"; echo mine > "$flogin"
f1 > /dev/null 2>&1; [ "$(f1st)" = installed ] || say FAIL "f1 25: install over the user's own values ($(f1st))"
f1 --restore > /dev/null 2>&1
/usr/bin/grep -qx '"version"="native,builtin"' "$fpfx/user.reg" && /usr/bin/grep -qx '"ActiveUser"=dword:00000007' "$fpfx/user.reg" && [ "$(cat "$flogin")" = mine ] && [ "$(cat "$fvdf")" = "$fvdf0" ] \
  && [ "$(f1st)" = absent ] \
  && say ok "f1 25 in NotProton: values and a loginusers.vdf that were there before stay after a restore, which reads absent" || say FAIL "f1 25: the user's own values ($(f1st))"
printf "$freg0" > "$fpfx/user.reg"; rm -rf "$flogin" "$fstore" "$fbridge/depotcache" "$fbridge/logs" "$fplug"
# Swofty Launcher is the player's: nothing given and none kept is refused with where to get it;
# something that is not its release is refused; the window asks, and Cancel changes nothing.
f1bare() { f1env "$@" /bin/bash "$fc/fixes/install-f125-swofty.sh" "$fc/game"; }
! f1bare > "$W/f125.none.log" 2>&1 && /usr/bin/grep -q 'f1.swofty.net' "$W/f125.none.log" && /usr/bin/grep -q 'MGVF_SWOFTY=' "$W/f125.none.log" \
  && [ ! -e "$fstore/launcher" ] && ! /usr/bin/grep -q native "$fpfx/user.reg" && [ ! -e "$fplug/mgf-3059520.uses" ] && [ "$(cat "$fvdf")" = "$fvdf0" ] \
  && say ok "f1 25 in NotProton: with no Swofty given and none kept nothing changes, and it says where to download it" || say FAIL "f1 25: no Swofty not refused: $(tail -3 "$W/f125.none.log")"
mkdir -p "$fc/notswofty"; echo x > "$fc/notswofty/readme.txt"
! f1bare MGVF_SWOFTY="$fc/notswofty" > "$W/f125.not.log" 2>&1 && /usr/bin/grep -q 'bin/swofty.exe and loader/' "$W/f125.not.log" \
  && [ ! -e "$fstore/launcher" ] && ! /usr/bin/grep -q native "$fpfx/user.reg" && [ "$(cat "$fvdf")" = "$fvdf0" ] \
  && say ok "f1 25 in NotProton: a folder that is not Swofty's release is refused before anything changes" || say FAIL "f1 25: not Swofty taken: $(tail -2 "$W/f125.not.log")"
printf '#!/bin/sh\nexit 0\n' > "$fc/cancel"; chmod +x "$fc/cancel"
! f1bare MGVF_FRONTEND=app MGVF_CHOOSER="$fc/cancel" > "$W/f125.cancel.log" 2>&1 && /usr/bin/grep -q 'choose the download when you are asked' "$W/f125.cancel.log" \
  && [ ! -e "$fstore/launcher" ] && ! /usr/bin/grep -q native "$fpfx/user.reg" && [ "$(cat "$fvdf")" = "$fvdf0" ] \
  && say ok "f1 25 in NotProton: Cancel in the window's chooser changes nothing" || say FAIL "f1 25: cancel: $(tail -2 "$W/f125.cancel.log")"
printf '#!/bin/sh\necho "%s/bin/swofty.exe"\n' "$fc/rel/swofty-launcher-v9.9.9-windows-x86_64" > "$fc/pick"; chmod +x "$fc/pick"
f1bare MGVF_FRONTEND=app MGVF_CHOOSER="$fc/pick" > "$W/f125.pick.log" 2>&1 && [ "$(cat "$fstore/launcher/bin/swofty.exe")" = launcher ] && [ -f "$fstore/launcher/loader/version.dll" ] && [ "$(f1st)" = installed ] \
  && say ok "f1 25 in NotProton: from the window, swofty.exe in an unpacked download is taken, with its folder" || say FAIL "f1 25: picked exe: $(tail -2 "$W/f125.pick.log")"
printf '#!/bin/sh\necho asked > "%s/asked"\n' "$fc" > "$fc/tattle"; chmod +x "$fc/tattle"
f1bare MGVF_FRONTEND=app MGVF_CHOOSER="$fc/tattle" > /dev/null 2>&1 && [ ! -e "$fc/asked" ] && [ "$(f1st)" = installed ] \
  && say ok "f1 25 in NotProton: with a launcher kept, installing again asks nothing" || say FAIL "f1 25: asked with a launcher kept"
f1 --restore > /dev/null 2>&1
printf "$freg0" > "$fpfx/user.reg"; rm -rf "$flogin" "$fstore" "$fbridge/depotcache" "$fbridge/logs" "$fplug"
# Refused before anything is written: no plugin host, options with another program, Steam not signed in.
mv "$fnp/plugin-host.dylib" "$fnp/plugin-host.away"
! f1 > "$W/f125.refuse.log" 2>&1 && /usr/bin/grep -q 'plugin host' "$W/f125.refuse.log" && [ ! -e "$fstore" ] && [ "$(cat "$fvdf")" = "$fvdf0" ] && ! /usr/bin/grep -q native "$fpfx/user.reg" \
  && say ok "f1 25 in NotProton: without NotProton's plugin host the install stops before anything changes" || say FAIL "f1 25: no plugin host not refused"
mv "$fnp/plugin-host.away" "$fnp/plugin-host.dylib"
fvdf_with 'gamemoderun %command%'
! f1 > /dev/null 2>&1 && [ ! -e "$fstore/launcher" ] && ! /usr/bin/grep -q native "$fpfx/user.reg" && [ ! -e "$flogin" ] && [ ! -e "$fplug/mgf-3059520.uses" ] \
  && say ok "f1 25 in NotProton: launch options with another program stop the install before anything changes" || say FAIL "f1 25: wrapper not refused up front"
fvdf_with 'MGF_FANS=max %command%'; mv "$fsteam/config/loginusers.vdf" "$fsteam/config/loginusers.vdf.away"
! f1 > "$W/f125.refuse.log" 2>&1 && /usr/bin/grep -q 'signed in' "$W/f125.refuse.log" && [ ! -e "$fstore/launcher" ] \
  && say ok "f1 25 in NotProton: no signed-in Steam account stops the install" || say FAIL "f1 25: no account not refused"
mv "$fsteam/config/loginusers.vdf.away" "$fsteam/config/loginusers.vdf"
# The FEX side and a CrossOver bottle are blocked, with what to do: no catalog brings either.
printf '27.0.0.41303-fex\nCrossOver 2026 11 11-ARM64 - FEX\n' > "$fc/compatdata/3059520/notproton-build"
fout="$(f1 --status 2>&1)"
[ "$(f1st)" = blocked ] && case "$fout" in *"Why: Needs NotProton's runner for CrossOver Preview 41531, 41428 or 41303 on Rosetta; the game runs on the one for CrossOver 27.0.0.41303 (FEX). Choose the Rosetta 41428 runner for the game in NotProton, start the game once, then Scan again."*) true ;; *) false ;; esac \
  && say ok "f1 25 in NotProton: the FEX side is blocked, and says which runner it needs and what to do" || say FAIL "f1 25: FEX ($(f1st)): $fout"
printf '27.0.0.41303-fex\nCrossOver 2026 11 11-ARM64 - Rosetta\n' > "$fc/compatdata/3059520/notproton-build"
# The play script, with a tool that only says what it was given: the rows are variables in its
# environment, and the profile row's choice reaches Swofty as its --profile.
printf '#!/bin/sh\nprintf "%%s|" "$@"; printf "\\nprofile=%%s opens=%%s%%s%%s\\n" "${NOTPROTON_ENV_F125_PROFILE:-}" "${NOTPROTON_ENV_F125_OPENS:-}" "${WINEDEBUG:+ debug=$WINEDEBUG}" "${NOTPROTON_RUNNER_VARIANT:+ variant=$NOTPROTON_RUNNER_VARIANT}"\n' > "$fc/tool"; chmod +x "$fc/tool"
mkdir -p "$fc/play/launcher/bin" "$fc/playpfx/pfx/dosdevices"; cp "$FIX/f125-swofty-play.sh" "$FIX/f125-swofty-run.cmd" "$fc/play/"; touch "$fc/play/launcher/bin/swofty.exe"
fplay() { env -i HOME="$fhome" PATH=/usr/bin:/bin STEAM_COMPAT_APP_ID=3059520 STEAM_COMPAT_DATA_PATH="$fc/playpfx" "$@" "$fc/play/f125-swofty-play.sh" "$fc/tool" waitforexitandrun /lib/steamapps/common/F1/F1_25.exe; }
fout="$(fplay)"; case "$fout" in "waitforexitandrun|/lib/steamapps/common/F1/F1_25.exe|"*) true ;; *) false ;; esac \
  && say ok "f1 25's play script: with the row off, Steam's own command goes through" || say FAIL "f1 25 play: row off: $fout"
fout="$(fplay NOTPROTON_MGF_MODTOOL=1)"; case "$fout" in "waitforexitandrun|cmd.exe|/d|/c|call|"*"profile= opens=") true ;; *) false ;; esac \
  && fout="$(fplay NOTPROTON_MGF_MODTOOL=1 NOTPROTON_MGF_PLAY=game)" && case "$fout" in *"profile= opens=") true ;; *) false ;; esac \
  && fout="$(fplay NOTPROTON_MGF_MODTOOL=1 NOTPROTON_MGF_PROFILE=vanilla)" && case "$fout" in *"profile=vanilla opens=") true ;; *) false ;; esac \
  && fout="$(fplay NOTPROTON_MGF_MODTOOL=1 NOTPROTON_MGF_PROFILE=race-setup)" && case "$fout" in *"profile=race-setup opens=") true ;; *) false ;; esac \
  && fout="$(fplay NOTPROTON_MGF_MODTOOL=1 NOTPROTON_MGF_PROFILE=active)" && case "$fout" in *"profile= opens=") true ;; *) false ;; esac \
  && fout="$(fplay NOTPROTON_MGF_MODTOOL=1 'NOTPROTON_MGF_PROFILE=a b&c')" && case "$fout" in *"profile= opens=") true ;; *) false ;; esac \
  && fout="$(fplay NOTPROTON_MGF_MODTOOL=1 NOTPROTON_MGF_PLAY=window)" && case "$fout" in *"profile= opens=window") true ;; *) false ;; esac \
  && fout="$(fplay NOTPROTON_MGF_MODTOOL=1 NOTPROTON_MGF_PLAY=notes)" && case "$fout" in *"profile= opens= debug=err+all,fixme-all,+seh,+timestamp,+pid") true ;; *) false ;; esac \
  && fout="$(fplay NOTPROTON_MGF_MODTOOL=1 'NOTPROTON_MGF_PLAY=a b&c')" && case "$fout" in *"profile= opens=") true ;; *) false ;; esac \
  && mkdir -p "$fnp/variants" && touch "$fnp/variants/mgf-f125-swofty.conf" \
  && fout="$(fplay NOTPROTON_MGF_MODTOOL=1)" && case "$fout" in *"profile= opens= variant=mgf-f125-swofty-window") true ;; *) false ;; esac \
  && fout="$(fplay NOTPROTON_MGF_MODTOOL=1 NOTPROTON_RUNNER_VARIANT=other)" && case "$fout" in *" variant=other+mgf-f125-swofty-window") true ;; *) false ;; esac \
  && fout="$(fplay)" && case "$fout" in *variant=*) false ;; *) true ;; esac && rm -f "$fnp/variants/mgf-f125-swofty.conf" \
  && say ok "f1 25's play script: the batch file takes the command's place; with the window's variant written, NotProton is asked for it, after any other; Mod profile's vanilla or a profile's name reaches Swofty as its profile (active and a name it could not carry do not); Play opens' window opens its window and notes turns Wine's exception notes on" || say FAIL "f1 25 play: rows: $fout"
# The variables in front of the script reach what it starts, the game's command or the tool: it
# does not reset its environment, so a row MacGameFix puts in front of it still works.
printf '#!/bin/sh\nprintf "%%s audio=%%s\\n" "$1" "${NOTPROTON_MGF_AUDIO_RATE:-}"\n' > "$fc/tool-env"; chmod +x "$fc/tool-env"
fenv() { env -i HOME="$fhome" PATH=/usr/bin:/bin STEAM_COMPAT_APP_ID=3059520 STEAM_COMPAT_DATA_PATH="$fc/playpfx" NOTPROTON_MGF_AUDIO_RATE=1 "$@" "$fc/play/f125-swofty-play.sh" "$fc/tool-env" waitforexitandrun /lib/steamapps/common/F1/F1_25.exe; }
[ "$(fenv)" = "waitforexitandrun audio=1" ] && [ "$(fenv NOTPROTON_MGF_MODTOOL=1)" = "waitforexitandrun audio=1" ] \
  && say ok "f1 25's play script: a row's variable in front of it reaches the command it starts, with the mod tool off or on" || say FAIL "f1 25 play: variables passed on: $(fenv) / $(fenv NOTPROTON_MGF_MODTOOL=1)"
touch "$fpfx/cxbottle.conf"; fout="$(f1 --status 2>&1)"
[ "$(f1st)" = blocked ] && case "$fout" in *"Why: The game runs in a CrossOver bottle, and this works only with NotProton."*) true ;; *) false ;; esac \
  && say ok "f1 25: a CrossOver bottle is blocked, and says why" || say FAIL "f1 25: bottle ($(f1st)): $fout"; rm -f "$fpfx/cxbottle.conf"

# EA SPORTS FC 27 with FC 27 Live Editor, in a NotProton prefix: the Live Editor folder the
# player names copied to the store (nothing is downloaded or looked for), the play script beside
# it, the script before %command% in Steam's launch options, and two rows and a library in
# NotProton's plugins. A disposable HOME with a stand-in for NotProton's plugin host, a stock
# runner (the activation fix's library does 0041's job), and Live Editor folders made here.
ec="$W/fc27"; ehome="$ec/home"; epfx="$ec/compatdata/4080220/pfx"; estore="$ec/store"; edl="$ec/unpacked"
mkdir -p "$epfx/drive_c" "$ec/fixes" "$ec/game" "$ec/runner/lib/wine/x86_64-windows" "$edl"
touch "$ec/game/FC27.exe" "$epfx/system.reg"; printf 'WINE REGISTRY Version 2\n#arch=win64\n' > "$epfx/user.reg"
printf '27.0.0.41303-fex\nCrossOver 2026 11 11-ARM64 - Rosetta\n' > "$ec/compatdata/4080220/notproton-build"
echo stock > "$ec/runner/lib/wine/x86_64-windows/kernel32.dll"
# A Live Editor folder: <where> <what its DLL holds> <its DLL's time, touch -t>.
editor() { mkdir -p "$1/FakeEAACLauncher" "$1/lua" "$1/Logs"; echo launcher > "$1/Launcher.exe"; echo "$2" > "$1/FCLiveEditor.DLL"; echo standin > "$1/FakeEAACLauncher/EAAntiCheat.GameServiceLauncher.exe"; echo used > "$1/Logs/a.log"; touch -t "$3" "$1/FCLiveEditor.DLL"; }
for n in install-fc27-live-editor.sh bottles.sh np-prefix-build.sh fc27-le-play.sh fc27-le-run.cmd fc27-squads.pl steam-launch-options.pl notproton-plugins.sh np-plugin-fc27-live-editor.conf mgf-engine.dylib np-plugin-shared.conf; do cp "$FIX/$n" "$ec/fixes/$n"; done
enp="$ehome/Library/Application Support/notproton"; mkdir -p "$enp"; eplug="$enp/plugins"; echo host > "$enp/plugin-host.dylib"
sed -i '' 's|/bin/ps -axo comm=|/usr/bin/true|' "$ec/fixes/steam-launch-options.pl"
evdf="$ehome/Library/Application Support/Steam/userdata/1/config/localconfig.vdf"; mkdir -p "$(dirname "$evdf")"
printf '"UserLocalConfigStore" { "Software" { "Valve" { "Steam" { "apps" { "4080220" { "LaunchOptions" "%s" } } } } } }\n' 'MGF_FANS=max %command%' > "$evdf"; evdf0="$(cat "$evdf")"
e1() { HOME="$ehome" MGVF_BOTTLE="$epfx" MGVF_CX="$ec/runner" MGVF_FC27_STORE="$estore" MGVF_NOTPROTON_VERSION=1.3.1 MGVF_STEAM_RUNNING=0 /bin/bash "$ec/fixes/install-fc27-live-editor.sh" "$ec/game" "$@"; }
e1st() { e1 --status 2>/dev/null | tail -1; }
# Each switch once, before the play script, which stands right before %command%.
eswitched() {
  local o; o="$(/usr/bin/sed -n 's/.*"LaunchOptions" "\(.*\)".*/\1/p' "$evdf")"
  for k in "$@"; do case " $o " in *" ${k}=1 "*) ;; *) return 1 ;; esac; done
  case "$o" in *"\\\"$estore/fc27-le-play.sh\\\" %command%") ;; *) return 1 ;; esac
  [ "$(printf '%s' "$o" | /usr/bin/grep -o 'fc27-le-play.sh' | /usr/bin/grep -c .)" = 1 ]
}
[ "$(e1st)" = absent ] && say ok "fc 27 in NotProton: absent before" || say FAIL "fc 27: absent before ($(e1st))"
eout="$(e1 2>&1)" && say FAIL "fc 27: installed with no Live Editor to take" || { case "$eout" in *'is not part of MacGameFix'*'MGVF_LIVE_EDITOR='*'Nothing was changed'*) true ;; *) false ;; esac \
  && [ "$(cat "$evdf")" = "$evdf0" ] && [ ! -e "$estore" ] && [ ! -e "$eplug" ] \
  && say ok "fc 27 in NotProton: with no Live Editor folder given it stops, says how to give one, and changes nothing" || say FAIL "fc 27: no editor: $eout"; }
# From MacGameFix's window the install asks; a chooser of the test's stands in for macOS's.
printf '#!/bin/sh\ncat "%s/answer" 2>/dev/null\n' "$ec" > "$ec/chooser"; chmod +x "$ec/chooser"
ewin() { MGVF_FRONTEND=app MGVF_CHOOSER="$ec/chooser" e1 "$@"; }
: > "$ec/answer"
eout="$(ewin 2>&1)" && say FAIL "fc 27: installed after the chooser was cancelled" || { case "$eout" in *'choose the unpacked folder when you are asked'*'Nothing was changed'*) true ;; *) false ;; esac \
  && [ "$(cat "$evdf")" = "$evdf0" ] && [ ! -e "$estore" ] \
  && say ok "fc 27 in NotProton: from the window, a chooser the player cancels with no Live Editor in use changes nothing" || say FAIL "fc 27: cancelled: $eout"; }
editor "$edl/FC 27 LE v1" one 202611010000
printf '%s/\n' "$edl" > "$ec/answer"   # the folder around it, as the chooser gives one: with a slash
# The library an earlier install put in, the build PR #147 shipped: this install takes it out.
mkdir -p "$eplug"; /usr/bin/git -C "$FIX" show 17b51da:fixes/mgf-d3dmetal-hookable.dylib > "$eplug/mgf-d3dmetal-hookable.dylib" 2>/dev/null || rm -f "$eplug/mgf-d3dmetal-hookable.dylib"
ewin > "$W/fc27.install.log" 2>&1 || say FAIL "fc 27: install failed: $(tail -2 "$W/fc27.install.log")"
[ "$(e1st)" = installed ] && [ "$(cat "$estore/LiveEditor/FCLiveEditor.DLL")" = one ] && [ -f "$estore/LiveEditor/FakeEAACLauncher/EAAntiCheat.GameServiceLauncher.exe" ] && [ ! -e "$estore/LiveEditor/Logs" ] \
  && cmp -s "$estore/fc27-le-play.sh" "$FIX/fc27-le-play.sh" && [ -x "$estore/fc27-le-play.sh" ] && cmp -s "$estore/fc27-le-run.cmd" "$FIX/fc27-le-run.cmd" && cmp -s "$estore/fc27-squads.pl" "$FIX/fc27-squads.pl" \
  && eswitched NOTPROTON_MGF_MODTOOL NOTPROTON_MGF_ENGINE && /usr/bin/grep -q 'MGF_FANS=max' "$evdf" && ! /usr/bin/grep -q PIPELINE_CACHE "$evdf" \
  && [ "$(/usr/bin/grep -c '^\[' "$eplug/mgf-4080220.uses")" = 0 ] && /usr/bin/grep -qx '# shared rows: NOTPROTON_MGF_ENGINE NOTPROTON_MGF_MODTOOL NOTPROTON_MGF_PLAY' "$eplug/mgf-4080220.uses" \
  && [ "$(/usr/bin/grep -c '^\[' "$eplug/mgf-shared.conf")" = 3 ] && [ "$(/usr/bin/grep -c '^apps = 4080220$' "$eplug/mgf-shared.conf")" = 2 ] \
  && [ ! -e "$eplug/notproton-rosetta-pipeline-cache.dylib" ] && ! /usr/bin/grep -q PIPELINE_CACHE "$eplug/mgf-shared.conf" \
  && ! /usr/bin/grep -q 'NOTPROTON_MGF_PLAY' "$evdf" && /usr/bin/grep -qx 'inject = 1' "$eplug/mgf-shared.conf" \
  && cmp -s "$eplug/mgf-engine.dylib" "$FIX/mgf-engine.dylib" && [ ! -e "$eplug/mgf-d3dmetal-hookable.dylib" ] \
  && [ ! -e "$ec/game/EAAntiCheat.GameServiceLauncher.exe" ] \
  && case "$(cat "$W/fc27.install.log")" in *'AT YOUR OWN RISK'*'Offline only'*) true ;; *) false ;; esac \
  && [ "$(cat "$ehome/Library/Application Support/MacGameFix/notproton-plugins.wanted")" = "NOTPROTON_MGF_PIPELINE_CACHE 4080220" ] \
  && /usr/bin/grep -qx "  Pipeline cache: MacGameFix installs its NotProton plugin at its next look with Steam and NotProton closed, and switches it on for the game" "$W/fc27.install.log" \
  && say ok "fc 27 in NotProton: the folder the player chose (the one around Live Editor's) copied without its logs, the play script, no row of its own but the three shared rows for it and the engine library, the two shared switches and the script in the launch options, on a runner without patch 0041, nothing in the game folder, the warning, and the Pipeline cache plugin asked of the app" || say FAIL "fc 27: installed ($(e1st)): $(tail -3 "$W/fc27.install.log")"
mv "$enp/plugin-host.dylib" "$enp/plugin-host.away"
eout="$(e1 --status 2>&1)"
[ "$(e1st)" = half ] && case "$eout" in *"NotProton 1.3.0 and later have the plugin host, and NotProton's Update brings it"*) true ;; *) false ;; esac \
  && ! e1 > "$W/fc27.nohost.log" 2>&1 && /usr/bin/grep -q 'plugin host' "$W/fc27.nohost.log" \
  && say ok "fc 27 in NotProton: without NotProton's plugin host it is half and says NotProton has it from 1.3.0, and an install stops" || say FAIL "fc 27: no plugin host ($(e1st))"
mv "$enp/plugin-host.away" "$enp/plugin-host.dylib"
# An install from before the activation row: its switch was never put in. It reads half, and the
# install that brings the row switches it on, once, with the play script already in the options.
esw="$ec/compatdata/4080220/.mgf-notproton-plugins-switched"
/usr/bin/sed -i '' '/^NOTPROTON_MGF_ENGINE=/d' "$esw"; sed -i '' 's/NOTPROTON_MGF_ENGINE=1 //' "$evdf"
[ "$(e1st)" = half ] && e1 > "$W/fc27.newrow.log" 2>&1 && [ "$(e1st)" = installed ] && eswitched NOTPROTON_MGF_MODTOOL NOTPROTON_MGF_ENGINE \
  && say ok "fc 27 in NotProton: over an install from before the engine row, the row is switched on once and the script stays once" || say FAIL "fc 27: new row ($(e1st)): $(tail -2 "$W/fc27.newrow.log")"
# MacGameFix's Pipeline cache plugin in place, as the app installs it and switches it on for FC 27
# (notproton-rows.json): the game's install, a reinstall and its removal leave its file, its library
# and its switch as they are, and add no row of their own for the cache (the user, 2026-12-15).
printf '%s\n' '[NOTPROTON_MGF_PIPELINE_CACHE]' 'label = Pipeline cache' 'on = 1' 'inject = 1' 'tools = notproton-fex-rosetta*' 'tools = notproton-preview*' \
  'requires = Library/Application Support/notproton/plugins/notproton-rosetta-pipeline-cache.dylib' > "$eplug/mgf-pipeline-cache.conf"
cp "$FIX/notproton-rosetta-pipeline-cache.dylib" "$eplug/notproton-rosetta-pipeline-cache.dylib"
/usr/bin/sed -i '' 's/"LaunchOptions" "/"LaunchOptions" "NOTPROTON_MGF_PIPELINE_CACHE=1 /' "$evdf"
epc() { cat "$eplug/mgf-pipeline-cache.conf"; shasum -a 256 "$eplug/notproton-rosetta-pipeline-cache.dylib"; /usr/bin/grep -o 'NOTPROTON_MGF_PIPELINE_CACHE=1' "$evdf"; }
epc0="$(epc)"
e1 > "$W/fc27.plugin.log" 2>&1 && [ "$(e1st)" = installed ] && [ "$(epc)" = "$epc0" ] && eswitched NOTPROTON_MGF_MODTOOL NOTPROTON_MGF_ENGINE NOTPROTON_MGF_PIPELINE_CACHE \
  && ! /usr/bin/grep -q PIPELINE_CACHE "$eplug/mgf-shared.conf" && ! /usr/bin/grep -q PIPELINE_CACHE "$eplug/mgf-4080220.uses" \
  && say ok "fc 27 in NotProton: beside the Pipeline cache plugin and its switch, the install leaves all three and adds no row for the cache" \
  || say FAIL "fc 27: beside the plugin ($(e1st)): $(tail -3 "$W/fc27.plugin.log")"
rm -f "$eplug/mgf-pipeline-cache.conf" "$eplug/notproton-rosetta-pipeline-cache.dylib"; /usr/bin/sed -i '' 's/NOTPROTON_MGF_PIPELINE_CACHE=1 //' "$evdf"
# A new version by hand: installing again asks again. Cancel keeps the copy in use, the same
# folder is not copied twice, and a new one is taken with the copy that was in use kept once.
echo mine > "$estore/LiveEditor/lua/mine.lua"
: > "$ec/answer"; ewin > /dev/null 2>&1
[ "$(e1st)" = installed ] && [ "$(cat "$estore/LiveEditor/FCLiveEditor.DLL")" = one ] && [ ! -e "$estore/LiveEditor.previous" ] && [ -f "$estore/LiveEditor/lua/mine.lua" ] \
  && say ok "fc 27 in NotProton: installing again and cancelling the chooser keeps the Live Editor in use" || say FAIL "fc 27: cancel with one in use"
printf '%s\n' "$edl/FC 27 LE v1" > "$ec/answer"; ewin > /dev/null 2>&1
[ ! -e "$estore/LiveEditor.previous" ] && [ -f "$estore/LiveEditor/lua/mine.lua" ] \
  && say ok "fc 27 in NotProton: choosing the Live Editor already in use copies nothing" || say FAIL "fc 27: same folder copied again"
editor "$ec/newer/FC 27 LE v2" two 202612010000
printf '%s\n' "$ec/newer/FC 27 LE v2" > "$ec/answer"; ewin > /dev/null 2>&1
[ "$(e1st)" = installed ] && [ "$(cat "$estore/LiveEditor/FCLiveEditor.DLL")" = two ] && [ "$(cat "$estore/LiveEditor.previous/FCLiveEditor.DLL")" = one ] && [ -f "$estore/LiveEditor.previous/lua/mine.lua" ] \
  && say ok "fc 27 in NotProton: a new Live Editor is taken by installing again and choosing its folder, and the copy that was in use is kept" || say FAIL "fc 27: new version ($(cat "$estore/LiveEditor/FCLiveEditor.DLL"))"
mkdir -p "$ec/notit"; echo x > "$ec/notit/Launcher.exe"
eout="$(MGVF_LIVE_EDITOR="$ec/notit" e1 2>&1)" && say FAIL "fc 27: took a folder that is no Live Editor" || { case "$eout" in *'is not a Live Editor folder'*) true ;; *) false ;; esac && [ "$(cat "$estore/LiveEditor/FCLiveEditor.DLL")" = two ] \
  && say ok "fc 27 in NotProton: a folder that is no Live Editor is refused, and the one in use stays" || say FAIL "fc 27: notit: $eout"; }
# A game update after the Live Editor was chosen (step 4 of the Games redesign, 2026-12-09): the
# folder chosen writes installed-for.txt (Steam's build, FC27.exe's size and time); --status reads
# broken with its reason only once FC27.exe changed, not for a new build alone, and only a folder
# chosen again ends it. The play script hands the batch file FC27_UPDATED for its window.
emark="$estore/installed-for.txt"
[ -f "$emark" ] && [ "$(/usr/bin/sed -n 's/^exe = //p' "$emark")" = "$(stat -L -f '%z %m' "$ec/game/FC27.exe")" ] \
  && /usr/bin/grep -qx "folder = $ec/game" "$emark" && /usr/bin/grep -qx 'buildid = ' "$emark" \
  && say ok "fc 27 in NotProton: a Live Editor folder chosen notes FC27.exe as it is, beside the copy" || say FAIL "fc 27: installed-for: $(cat "$emark" 2>/dev/null | tr '\n' ' ')"
printf '"AppState"\n{\n\t"appid"\t\t"4080220"\n\t"buildid"\t\t"700"\n}\n' > "$W/appmanifest_4080220.acf"
[ "$(e1st)" = installed ] && say ok "fc 27 in NotProton: a new build from Steam that leaves FC27.exe as it was is no game update" || say FAIL "fc 27: build alone ($(e1st))"
printf 'a new version' >> "$ec/game/FC27.exe"; touch -t 202612050000 "$ec/game/FC27.exe"
eout="$(e1 --status 2>&1)"
[ "$(e1st)" = broken ] && case "$eout" in *"Why: the game updated since your Live Editor was installed"*) true ;; *) false ;; esac \
  && say ok "fc 27 in NotProton: FC27.exe changed after the Live Editor was chosen reads broken, and says the game updated" || say FAIL "fc 27: game updated ($(e1st)): $eout"
printf '#!/bin/sh\nprintf "updated=%%s\\n" "${NOTPROTON_ENV_FC27_UPDATED:-}"\n' > "$ec/tool-upd"; chmod +x "$ec/tool-upd"
eupd() { env -i HOME="$ehome" PATH=/usr/bin:/bin STEAM_COMPAT_APP_ID=4080220 NOTPROTON_MGF_MODTOOL=1 "$@" "$estore/fc27-le-play.sh" "$ec/tool-upd" waitforexitandrun 'steam2ea://launchgame/4080220?platform=steam'; }
[ "$(eupd)" = "updated=1" ] && [ "$(eupd STEAM_COMPAT_INSTALL_PATH="$ec/game")" = "updated=1" ] \
  && /usr/bin/grep -q '^if not "%FC27_UPDATED%"=="1" goto updatedsaid' "$FIX/fc27-le-run.cmd" \
  && /usr/bin/grep -qF 'echo EA SPORTS FC 27 updated after Live Editor was installed: Live Editor needs its version for this update (MacGameFix ^> Games).' "$FIX/fc27-le-run.cmd" \
  && [ "$(/usr/bin/sed -n '/^:close$/,/^exit \/b 0$/p' "$FIX/fc27-le-run.cmd" | /usr/bin/grep -c -e '^if not "%FC27_UPDATED%"=="1" goto closed$' -e '^echo EA SPORTS FC 27 updated after Live Editor was installed: ' -e '^pause$')" = 3 ] \
  && say ok "fc 27's play script: after a game update it tells the batch file, which says it in its window at Play, and again when the game ends, with a pause" || say FAIL "fc 27 play: updated ($(eupd))"
MGVF_LIVE_EDITOR=keep ewin > /dev/null 2>&1; ek="$(e1st)"; : > "$ec/answer"; ewin > /dev/null 2>&1; ec2="$(e1st)"
MGVF_UPDATE=1 ewin > /dev/null 2>&1
[ "$ek" = broken ] && [ "$ec2" = broken ] && [ "$(e1st)" = broken ] \
  && say ok "fc 27 in NotProton: keeping the Live Editor in use, a cancelled chooser or an Update leave the game update said" || say FAIL "fc 27: kept after an update ($ek, $ec2, $(e1st))"
# The chooser opens where the last folder was chosen: that folder again, the Live Editor in use,
# is no new one, and the update stays said, in the install's words too.
eout="$(MGVF_LIVE_EDITOR="$ec/newer/FC 27 LE v2" e1 2>&1)"
[ "$(e1st)" = broken ] && ! /usr/bin/grep -qx 'buildid = 700' "$emark" && [ "$(eupd)" = "updated=1" ] \
  && case "$eout" in *"the game update is still said: this is the Live Editor chosen before it"*) true ;; *) false ;; esac \
  && say ok "fc 27 in NotProton: the Live Editor in use chosen again after the update leaves the update said" || say FAIL "fc 27: same folder after the update ($(e1st), $(eupd)): $eout"
editor "$ec/newer/FC 27 LE v3" three 202612060000
MGVF_LIVE_EDITOR="$ec/newer/FC 27 LE v3" e1 > /dev/null 2>&1
[ "$(e1st)" = installed ] && /usr/bin/grep -qx 'buildid = 700' "$emark" && [ "$(eupd)" = "updated=" ] && [ "$(cat "$estore/LiveEditor/FCLiveEditor.DLL")" = three ] \
  && say ok "fc 27 in NotProton: a new Live Editor folder chosen after the update ends it, at Play too" || say FAIL "fc 27: chosen after the update ($(e1st), $(eupd))"
mv "$emark" "$emark.away"; printf 'older' >> "$ec/game/FC27.exe"
[ "$(e1st)" = installed ] && [ "$(eupd)" = "updated=" ] && say ok "fc 27 in NotProton: an install from before the note reads as it did" || say FAIL "fc 27: no note ($(e1st))"
mv "$emark.away" "$emark"; MGVF_LIVE_EDITOR="$ec/newer/FC 27 LE v2" e1 > /dev/null 2>&1; rm -f "$W/appmanifest_4080220.acf"
echo '# older' >> "$estore/fc27-le-play.sh"
[ "$(e1st)" = outdated ] && e1 > /dev/null 2>&1 && [ "$(e1st)" = installed ] && say ok "fc 27 in NotProton: an older play script reads outdated, and installing again brings this one" || say FAIL "fc 27: outdated ($(e1st))"
# The window's Update for that (MGVF_UPDATE=1): from the window, the chooser is not opened and the
# Live Editor in use stays; the older play script says why on its "Why:" line.
echo '# older' >> "$estore/fc27-le-play.sh"; printf '%s\n' "$ec/newer/FC 27 LE v2" > "$ec/answer"; : > "$ec/asked"
printf '#!/bin/sh\necho asked >> "%s/asked"\ncat "%s/answer"\n' "$ec" "$ec" > "$ec/chooser"
eout="$(e1 --status 2>&1)"
case "$eout" in *"Why: MacGameFix has a newer play script for the game."*) true ;; *) false ;; esac \
  && MGVF_UPDATE=1 ewin > /dev/null 2>&1 && [ "$(e1st)" = installed ] && [ ! -s "$ec/asked" ] && [ "$(cat "$estore/LiveEditor/FCLiveEditor.DLL")" = two ] \
  && say ok "fc 27 in NotProton: an older play script says why, and the window's Update brings the new one without asking for a folder" || say FAIL "fc 27: update ($(e1st), asked: $(cat "$ec/asked"))"
# The window's own folder panel (step 3 of the Games redesign, 2026-12-09): the window always passes
# MGVF_LIVE_EDITOR, the folder chosen or "keep" for the copy in use, so this script's own chooser
# never opens from it. Each step is named in plain words, which the window shows in the game's row,
# and the warning is one plain line for its "Before you play"; a terminal keeps the box.
printf '#!/bin/sh\necho asked >> "%s/asked"\ncat "%s/answer"\n' "$ec" "$ec" > "$ec/chooser"; : > "$ec/asked"
MGVF_LIVE_EDITOR=keep ewin > "$W/fc27.keep.log" 2>&1 && [ "$(e1st)" = installed ] && [ ! -s "$ec/asked" ] && [ "$(cat "$estore/LiveEditor/FCLiveEditor.DLL")" = two ] \
  && /usr/bin/grep -qx '\[1/3\] keeping your Live Editor' "$W/fc27.keep.log" && /usr/bin/grep -qx '\[2/3\] the play script' "$W/fc27.keep.log" \
  && /usr/bin/grep -q "^\[3/3\] setting up Steam's Play: " "$W/fc27.keep.log" \
  && /usr/bin/grep -q '^  WARNING: AT YOUR OWN RISK\. .*Offline only\.' "$W/fc27.keep.log" && ! /usr/bin/grep -q '\*\*\*\*' "$W/fc27.keep.log" \
  && /usr/bin/grep -q "choose it with Install Again… or Choose New Live Editor… in Games" "$W/fc27.keep.log" \
  && say ok "fc 27 in NotProton: from the window, MGVF_LIVE_EDITOR=keep installs again with the Live Editor in use and opens no chooser; each step in plain words, the warning one plain line" \
  || say FAIL "fc 27: keep from the window ($(e1st), asked: $(cat "$ec/asked")): $(head -3 "$W/fc27.keep.log" | tr '\n' ' ')"
MGVF_LIVE_EDITOR="$ec/newer/FC 27 LE v2" e1 > "$W/fc27.term.log" 2>&1 && /usr/bin/grep -qx '\[1/3\] copying your Live Editor' "$W/fc27.term.log" \
  && /usr/bin/grep -q '^  \*  WARNING: AT YOUR OWN RISK' "$W/fc27.term.log" && [ ! -s "$ec/asked" ] \
  && say ok "fc 27 in NotProton: a folder given is copied as the first step, and a terminal gets the warning in its box" || say FAIL "fc 27: terminal ($(e1st)): $(head -3 "$W/fc27.term.log" | tr '\n' ' ')"
printf '#!/bin/sh\ncat "%s/answer" 2>/dev/null\n' "$ec" > "$ec/chooser"
mv "$estore/LiveEditor" "$estore/LiveEditor.away"
eout="$(e1 --status 2>&1)"
[ "$(e1st)" = half ] && case "$eout" in *"Why: MacGameFix has no copy of your Live Editor"*) true ;; *) false ;; esac \
  && say ok "fc 27 in NotProton: without the copy of the Live Editor it is half, and says so in words" || say FAIL "fc 27: no copy ($(e1st)): $eout"
# "keep" with no Live Editor in use: nothing to keep, so it stops, says so, and asks nothing.
printf '#!/bin/sh\necho asked >> "%s/asked"\n' "$ec" > "$ec/chooser"; : > "$ec/asked"
eout="$(MGVF_LIVE_EDITOR=keep ewin 2>&1)" && say FAIL "fc 27: keep with no Live Editor in use installed" || { case "$eout" in *'no Live Editor folder was given'*'Nothing was changed'*) true ;; *) false ;; esac \
  && [ ! -s "$ec/asked" ] && [ ! -e "$estore/LiveEditor" ] \
  && say ok "fc 27 in NotProton: keep with no Live Editor in use stops, says so and opens no chooser" || say FAIL "fc 27: keep with none: $eout"; }
printf '#!/bin/sh\ncat "%s/answer" 2>/dev/null\n' "$ec" > "$ec/chooser"
mv "$estore/LiveEditor.away" "$estore/LiveEditor"
# The play script, with a tool that only says what it was given.
printf '#!/bin/sh\nprintf "%%s|" "$@"; printf "\\nopens=%%s trace=%%s log=%%s\\n" "${NOTPROTON_ENV_FC27_OPENS:-}" "${WINEDEBUG:-}" "${NOTPROTON_ENV_MGF_D3DM_HOOKABLE_LOG:-}"\n' > "$ec/tool"; chmod +x "$ec/tool"
ecfg="$epfx/drive_c/FC 27 Live Editor/le_config.json"; mkdir -p "$(dirname "$ecfg")"
ecfg_new() { printf '{\n    "launcher": {\n        "auto_inject": false,\n        "dll_inject_delay": 100,\n        "no_mods": false\n    }\n}\n' > "$ecfg"; }
elink='steam2ea://launchgame/4080220?platform=steam&theme=fc27'
esrv="$ec/ea"; eset="$epfx/drive_c/users/steamuser/AppData/Local/EA SPORTS FC 27/settings"
eplay() { env -i HOME="$ehome" PATH=/usr/bin:/bin STEAM_COMPAT_APP_ID=4080220 STEAM_COMPAT_DATA_PATH="$ec/compatdata/4080220" MGF_FC27_SQUADS_URL="file://$esrv" "$@" "$estore/fc27-le-play.sh" "$ec/tool" waitforexitandrun "$elink"; }
ecfg_new; eout="$(eplay)"
case "$eout" in "waitforexitandrun|$elink|"*) true ;; *) false ;; esac && /usr/bin/grep -q '"dll_inject_delay": 100,' "$ecfg" \
  && say ok "fc 27's play script: with the row off, Steam's own command goes through and Live Editor's settings are left alone" || say FAIL "fc 27 play: row off: $eout"
eout="$(eplay NOTPROTON_MGF_MODTOOL=1)"
case "$eout" in "waitforexitandrun|cmd.exe|/d|/c|call|Z:$(printf '%s' "$estore/fc27-le-run.cmd" | tr / '\\')|"*"opens= trace= log=$estore/fc27-le-hooks.log") true ;; *) false ;; esac \
  && /usr/bin/grep -q '"dll_inject_delay": 1000,' "$ecfg" && /usr/bin/grep -q '"auto_inject": true,' "$ecfg" && /usr/bin/grep -q '"no_mods": false' "$ecfg" \
  && say ok "fc 27's play script: with the row on, the batch file takes the command's place, and the launcher's delay is raised and its injection switched on" || say FAIL "fc 27 play: row on: $eout / $(tr -d '\n' < "$ecfg")"
sed -i '' 's/"dll_inject_delay": 1000/"dll_inject_delay": 2500/' "$ecfg"; eplay NOTPROTON_MGF_MODTOOL=1 > /dev/null
# EA's newest squads, from a server of the test's: a rosterupdate.xml and a compressed database
# of 20 literal bytes and a 5-byte copy back, "DB\0\x08" and 25 bytes unpacked. With the row on,
# Play adds it to the game's saved squads in the background, wrapped as a saved squad file.
# The earlier Plays started it too, with no settings folder to write to: they end first.
squads_quiet() { local i=0; while [ $i -lt 50 ] && /usr/bin/pgrep -f "$estore/fc27-squads.pl" > /dev/null; do /bin/sleep 0.2; i=$((i+1)); done; }
squads_quiet
mkdir -p "$esrv/fc/fclive/genxtitle/roster/pc64" "$eset"
printf '<squad><squadInfoSet><squadInfo platform="ps5"><dbMajor>1</dbMajor><dbMajorLoc>fc/fclive/genxtitle/roster/ps5/squads_20260101_1_1_n1.bin</dbMajorLoc></squadInfo><squadInfo platform="pc64"><dbMajor>7</dbMajor><dbMajorLoc>fc/fclive/genxtitle/roster/pc64/squads_20261101_7_1_n2.bin</dbMajorLoc></squadInfo></squadInfoSet></squad>\n' > "$esrv/fc/fclive/genxtitle/rosterupdate.xml"
/usr/bin/perl -e 'print "\x10\xfb\x00\x00\x1d\x00\x00\x00\x00\x00", "\xe4", "ABCDEFGHIJKLMNOPQRST", "\x08\x13"' > "$esrv/fc/fclive/genxtitle/roster/pc64/squads_20261101_7_1_n2.bin"
esq="$eset/Squads20261101000000"
wait_squads() { /bin/sleep 0.2; squads_quiet; }
rm -f "$estore/fc27-squads.log"; eplay NOTPROTON_MGF_MODTOOL=1 > /dev/null; wait_squads
[ -f "$esq" ] && [ "$(/usr/bin/wc -c < "$esq" | tr -d ' ')" = $((1126 + 48 + 4 + 29 + 45985)) ] \
  && /bin/dd if="$esq" bs=1 skip=1178 count=29 2>/dev/null | /usr/bin/cmp -s - <(printf 'DB\000\010ABCDEFGHIJKLMNOPQRSTABCDE') \
  && [ "$(/bin/dd if="$esq" bs=1 skip=18 count=23 2>/dev/null)" = EA_Squads20261101000000 ] \
  && [ "$(/bin/dd if="$esq" bs=1 skip=1126 count=15 2>/dev/null)" = SaveType_Squads ] \
  && [ "$(/bin/dd if="$esq" bs=1 skip=1207 count=4 2>/dev/null)" = BNRY ] \
  && say ok "fc 27's play script: with the row on, EA's newest squads (pc64) are unpacked and added to the game's saved squads, in the background" || say FAIL "fc 27 squads: added: $(cat "$estore/fc27-squads.log" 2>/dev/null)"
echo mine > "$esq"; rm -f "$estore/fc27-squads.log"; eplay NOTPROTON_MGF_MODTOOL=1 > /dev/null; wait_squads
[ "$(cat "$esq")" = mine ] && /usr/bin/grep -q 'has it' "$estore/fc27-squads.log" \
  && say ok "fc 27's play script: a squad file already there is never replaced" || say FAIL "fc 27 squads: replaced: $(cat "$estore/fc27-squads.log" 2>/dev/null)"
rm -f "$esq"; mv "$esrv" "$esrv.away"; rm -f "$estore/fc27-squads.log"; eout="$(eplay NOTPROTON_MGF_MODTOOL=1)"; wait_squads
case "$eout" in "waitforexitandrun|cmd.exe|"*) true ;; *) false ;; esac && [ ! -e "$esq" ] && ! ls "$eset" | /usr/bin/grep -q part \
  && /usr/bin/grep -q 'could not' "$estore/fc27-squads.log" \
  && say ok "fc 27's play script: with EA's server out of reach the game still starts, nothing is added and the log says so" || say FAIL "fc 27 squads: offline: $eout / $(cat "$estore/fc27-squads.log" 2>/dev/null)"
mv "$esrv.away" "$esrv"
/usr/bin/grep -q '"dll_inject_delay": 2500,' "$ecfg" && say ok "fc 27's play script: a longer delay the player set is kept" || say FAIL "fc 27 play: lowered a delay"
ecfg_new; eout="$(eplay NOTPROTON_MGF_MODTOOL=1 NOTPROTON_MGF_PLAY=window)"
case "$eout" in *"opens=window trace= log="*) true ;; *) false ;; esac && /usr/bin/grep -q '"auto_inject": false,' "$ecfg" && /usr/bin/grep -q '"dll_inject_delay": 100,' "$ecfg" \
  && ecfg_new && eout="$(eplay NOTPROTON_MGF_MODTOOL=1 NOTPROTON_MGF_PLAY=notes)" \
  && case "$eout" in *"opens= trace=err+all,fixme-all,+seh,+timestamp,+pid log="*) true ;; *) false ;; esac && /usr/bin/grep -q '"auto_inject": true,' "$ecfg" \
  && say ok "fc 27's play script: Play opens' window asks for the launcher's window with the settings as they are, and its notes choice starts the game with Wine's exception notes on" || say FAIL "fc 27 play: window and notes: $eout"
eout="$(env -i HOME="$ehome" PATH=/usr/bin:/bin STEAM_COMPAT_APP_ID=4080220 NOTPROTON_MGF_MODTOOL=1 "$estore/fc27-le-play.sh" "$ec/tool" waitforexitandrun /some/installer.exe)"
case "$eout" in "waitforexitandrun|/some/installer.exe|"*) true ;; *) false ;; esac && say ok "fc 27's play script: anything else Steam runs through the tool goes through unchanged" || say FAIL "fc 27 play: other: $eout"
printf '#!/bin/sh\nprintf "%%s audio=%%s\\n" "$1" "${NOTPROTON_MGF_AUDIO_RATE:-}"\n' > "$ec/tool-env"; chmod +x "$ec/tool-env"
eenv() { env -i HOME="$ehome" PATH=/usr/bin:/bin STEAM_COMPAT_APP_ID=4080220 STEAM_COMPAT_DATA_PATH="$ec/compatdata/4080220" MGF_FC27_SQUADS_URL="file://$ec/no-squads" NOTPROTON_MGF_AUDIO_RATE=1 "$@" "$estore/fc27-le-play.sh" "$ec/tool-env" waitforexitandrun "$elink"; }
eo1="$(eenv)"; eo2="$(eenv NOTPROTON_MGF_MODTOOL=1)"; squads_quiet
[ "$eo1" = "waitforexitandrun audio=1" ] && [ "$eo2" = "waitforexitandrun audio=1" ] \
  && say ok "fc 27's play script: a row's variable in front of it reaches the command it starts, with the mod tool off or on" || say FAIL "fc 27 play: variables passed on: $eo1 / $eo2"
# Groups, where NotProton knows them: both rows carry the game's own, and the library still goes in.
e1 --restore > /dev/null 2>&1
MGVF_NOTPROTON_GROUPS=1 e1 > /dev/null 2>&1
[ "$(MGVF_NOTPROTON_GROUPS=1 e1st)" = installed ] && [ "$(/usr/bin/grep -c '^group = MacGameFix / ' "$eplug/mgf-shared.conf")" = 3 ] && /usr/bin/grep -qx 'group = MacGameFix / Game fixes' "$eplug/mgf-shared.conf" && cmp -s "$eplug/mgf-engine.dylib" "$FIX/mgf-engine.dylib" \
  && say ok "fc 27 in NotProton: where NotProton knows groups the shared rows carry MacGameFix's, and the library is found all the same" || say FAIL "fc 27: groups ($(MGVF_NOTPROTON_GROUPS=1 e1st))"
# A game with no row of its own keeps its note of the shared rows out of NotProton's list: as
# mgf-<appid>.uses, not as a .conf, which NotProton's app lists by its file name. The .conf an
# earlier install left reads half, and the next install takes it away.
[ -f "$eplug/mgf-4080220.uses" ] && [ ! -e "$eplug/mgf-4080220.conf" ] && [ "$(/usr/bin/grep -c '^\[' "$eplug/mgf-4080220.uses")" = 0 ] \
  && say ok "fc 27 in NotProton: its note of the shared rows it uses is no .conf, so NotProton's app does not list it" || say FAIL "fc 27: the note's name" "$(ls "$eplug")"
mv "$eplug/mgf-4080220.uses" "$eplug/mgf-4080220.conf"
enote="$(MGVF_NOTPROTON_GROUPS=1 e1st)"
MGVF_NOTPROTON_GROUPS=1 e1 > /dev/null 2>&1
[ "$enote" = half ] && [ "$(MGVF_NOTPROTON_GROUPS=1 e1st)" = installed ] && [ -f "$eplug/mgf-4080220.uses" ] && [ ! -e "$eplug/mgf-4080220.conf" ] \
  && /usr/bin/grep -q '^apps = 4080220$' "$eplug/mgf-shared.conf" \
  && say ok "fc 27 in NotProton: the note an earlier install left as a .conf reads half, and installing again renames it" || say FAIL "fc 27: the note migrated ($enote, $(MGVF_NOTPROTON_GROUPS=1 e1st))" "$(ls "$eplug")"
# Removing: the options and NotProton as they were, the player's Live Editor kept, and the game's
# own EA AntiCheat launcher back where a cut-short session left the stand-in.
echo standin > "$ec/game/EAAntiCheat.GameServiceLauncher.exe"; echo theirs > "$ec/game/EAAntiCheat.GameServiceLauncher.exe.backup"
MGVF_NOTPROTON_GROUPS=1 e1 --restore > "$W/fc27.restore.log" 2>&1
[ "$(e1st)" = absent ] && [ "$(cat "$evdf")" = "$evdf0" ] && [ ! -e "$eplug/mgf-4080220.uses" ] && [ ! -e "$eplug/mgf-d3dmetal-hookable.dylib" ] && [ ! -e "$eplug/mgf-shared.conf" ] && [ ! -e "$eplug/mgf-engine.dylib" ] \
  && [ ! -e "$estore/fc27-le-play.sh" ] && [ "$(cat "$estore/LiveEditor/FCLiveEditor.DLL")" = two ] \
  && [ "$(cat "$ec/game/EAAntiCheat.GameServiceLauncher.exe")" = theirs ] && [ ! -e "$ec/game/EAAntiCheat.GameServiceLauncher.exe.backup" ] \
  && say ok "fc 27 in NotProton: removed, the launch options and NotProton are as before, the player's Live Editor stays, and the game's own EA AntiCheat launcher is back" || say FAIL "fc 27: restore ($(e1st)): $(tail -3 "$W/fc27.restore.log")"
# What stops it is blocked, with what to do on its "Why:" line: no catalog brings any of it.
printf '27.0.0.41303-fex\nCrossOver 2026 11 11-ARM64 - FEX\n' > "$ec/compatdata/4080220/notproton-build"
eout="$(e1 --status 2>&1)"
[ "$(e1st)" = blocked ] && case "$eout" in *"Why: Needs NotProton's runner for CrossOver Preview 41531, 41428 or 41303 on Rosetta; the game runs on the one for CrossOver 27.0.0.41303 (FEX). Choose the Rosetta 41428 runner for the game in NotProton, start the game once, then Scan again."*) true ;; *) false ;; esac \
  && say ok "fc 27: the FEX side is blocked, and says which runner it needs and what to do" || say FAIL "fc 27: FEX ($(e1st)): $eout"
printf '27.0.0.41303-fex\nCrossOver 2026 11 11-ARM64 - Rosetta\n' > "$ec/compatdata/4080220/notproton-build"
touch "$epfx/cxbottle.conf"; eout="$(e1 --status 2>&1)"
[ "$(e1st)" = blocked ] && case "$eout" in *"Why: The game runs in a CrossOver bottle, and this works only with NotProton."*) true ;; *) false ;; esac \
  && say ok "fc 27: a CrossOver bottle is blocked, and says why" || say FAIL "fc 27: bottle ($(e1st))"; rm -f "$epfx/cxbottle.conf"
eout="$(HOME="$ehome" MGVF_BOTTLE= MGVF_FC27_STORE="$estore" /bin/bash "$ec/fixes/install-fc27-live-editor.sh" "$ec/game" --status 2>&1)"
case "$eout" in *"Why: Start the game once from Steam for macOS with NotProton, then Scan again."*blocked) true ;; *) false ;; esac \
  && say ok "fc 27: with no prefix yet it is blocked, and says to start the game once" || say FAIL "fc 27: no prefix: $eout"

# Need for Speed Unbound's fix changes the game's renderer DLL by recipe, keyed
# by its sha256. The game's DLL is not here, so the test makes one: the recipe's
# "from" bytes at their offsets in a file of 0xcc, and recipe rows for it, the
# real rows' bytes under this file's sha256s, beside a copy of the installer.
nf="$W/nfsfix"; g="$W/nfs"; mkdir -p "$nf" "$g"; touch "$g/NeedForSpeedUnbound.exe"
cp "$FIX/install-nfsu-fix.sh" "$nf/"
nd="$g/Engine.Render.Core2.PlatformPcDx12.dll"
/usr/bin/python3 -I - "$FIX/nfsu-prebuild.recipes" "$nf/nfsu-prebuild.recipes" "$nd" "$W/nfs-older.dll" <<'PY'
import hashlib, sys
src, rec, dll, old = sys.argv[1:]
rows = [l.split() for l in open(src) if l.strip() and not l.startswith('#')]
edits, older = [r for r in rows if r[0] == 'edit'], [r for r in rows if r[0] == 'older'][0]
def put(b, off, hexs): o = int(off, 16); v = bytes.fromhex(hexs); b[o:o + len(v)] = v
d = bytearray(b'\xcc' * 0x220000)
for e in edits: put(d, e[2], e[3])
put(d, older[3], older[4])
h = hashlib.sha256(d).hexdigest()
p = bytearray(d); [put(p, e[2], e[4]) for e in edits]
q = bytearray(d); put(q, older[3], older[5])
out = [f'result {h} {hashlib.sha256(p).hexdigest()}'] + [f'edit {h} {e[2]} {e[3]} {e[4]}' for e in edits]
out.append(f'older {hashlib.sha256(q).hexdigest()} {h} {older[3]} {older[4]} {older[5]}')
open(rec, 'w').write('\n'.join(out) + '\n')
open(dll, 'wb').write(d); open(old, 'wb').write(q)
PY
cp "$nd" "$W/nfs-orig.dll"
nfsst() { FIX="$nf" st install-nfsu-fix.sh "$g"; }
nfs() { /bin/bash "$nf/install-nfsu-fix.sh" "$g" "$@"; }
[ "$(nfsst)" = absent ] && say ok "nfs unbound: absent before" || say FAIL "nfs unbound: absent before ($(nfsst))"
nfs > "$W/nfs.install.log" 2>&1 && [ "$(nfsst)" = installed ] && cmp -s "$nd.mgvf-original" "$W/nfs-orig.dll" \
  && say ok "nfs unbound: installed, the original kept beside it" || say FAIL "nfs unbound: install ($(nfsst)): $(tail -2 "$W/nfs.install.log")"
nfs --restore > /dev/null 2>&1 && [ "$(nfsst)" = absent ] && cmp -s "$nd" "$W/nfs-orig.dll" && [ ! -e "$nd.mgvf-original" ] \
  && say ok "nfs unbound: restored from the kept original" || say FAIL "nfs unbound: restore ($(nfsst))"
nfs > /dev/null 2>&1; rm -f "$nd.mgvf-original"
nfs --restore > /dev/null 2>&1 && cmp -s "$nd" "$W/nfs-orig.dll" \
  && say ok "nfs unbound: restored without the kept copy, by undoing the recipe" || say FAIL "nfs unbound: restore by undoing ($(nfsst))"
cp "$W/nfs-older.dll" "$nd"
[ "$(nfsst)" = half ] && say ok "nfs unbound: the first fix (pre-build off) is half" || say FAIL "nfs unbound: older fix ($(nfsst))"
nfs > /dev/null 2>&1 && [ "$(nfsst)" = installed ] && cmp -s "$nd.mgvf-original" "$W/nfs-orig.dll" \
  && say ok "nfs unbound: installing over the first fix undoes it, and keeps the true original" || say FAIL "nfs unbound: over the first fix ($(nfsst))"
nfs --restore > /dev/null 2>&1
printf x >> "$nd"
[ "$(nfsst)" = norecipe ] && ! nfs > /dev/null 2>&1 && nfsnr="$(nfs --status 2>&1)" && ! printf '%s\n' "$nfsnr" | /usr/bin/grep -q '^Why:' \
  && say ok "nfs unbound: another build waits for a recipe, untouched, with no reason of its own (the window says a catalog brings one)" || say FAIL "nfs unbound: unknown build ($(nfsst))"

# The Wolf Among Us Remastered's fix is a d3d11.dll beside the game and one
# override in the prefix: tried in a fake Steam Play prefix.
wp="$W/wolfpfx"; mkdir -p "$wp/drive_c"; touch "$wp/system.reg"
printf 'WINE REGISTRY Version 2\n;; All keys relative to \\\\User\\\\S-1-5-21-0-0-0-1000\n\n#arch=win64\n' > "$wp/user.reg"
g="$W/wolf"; mkdir -p "$g"; touch "$g/TheWolfAmongUsRemastered.exe"
wst() { MGVF_BOTTLE="$wp" st install-wolf-fix.sh "$g"; }
wolf() { MGVF_BOTTLE="$wp" /bin/bash "$FIX/install-wolf-fix.sh" "$g" "$@"; }
wolfkey() { /usr/bin/grep -qF '"d3d11"="native,builtin"' "$wp/user.reg"; }
[ "$(wst)" = absent ] && say ok "wolf in a Steam Play prefix: absent before" || say FAIL "wolf: absent before ($(wst))"
echo "someone else's d3d11" > "$g/d3d11.dll"
wolf > "$W/wolf.install.log" 2>&1 && [ "$(wst)" = installed ] && cmp -s "$g/d3d11.dll" "$FIX/d3d11-wolf.dll" && wolfkey \
  && [ "$(cat "$g/d3d11.dll.mgvf-original")" = "someone else's d3d11" ] \
  && say ok "wolf in a Steam Play prefix: the DLL, the override for its exe, and the folder's own d3d11 kept" || say FAIL "wolf: install ($(wst)): $(tail -2 "$W/wolf.install.log")"
MGVF_BOTTLE="$wp" /bin/bash -c '. "$1/bottles.sh"; user_reg_edit "$2" delete "Software\\Wine\\AppDefaults\\TheWolfAmongUsRemastered.exe\\DllOverrides" d3d11' _ "$FIX" "$wp"
[ "$(wst)" = half ] && say ok "wolf in a Steam Play prefix: the override taken out is half" || say FAIL "wolf: half ($(wst))"
wolf > /dev/null 2>&1 && [ "$(wst)" = installed ] && say ok "wolf in a Steam Play prefix: installing again repairs it" || say FAIL "wolf: repair ($(wst))"
older "$g/d3d11.dll"
[ "$(wst)" = outdated ] && say ok "wolf in a Steam Play prefix: an older build is outdated" || say FAIL "wolf: older build ($(wst))"
wolf > /dev/null 2>&1
last="$(wolf --restore 2>/dev/null | tail -1)"
[ "$last" = restored ] && [ "$(wst)" = absent ] && ! wolfkey && [ "$(cat "$g/d3d11.dll")" = "someone else's d3d11" ] && [ ! -e "$g/d3d11.dll.mgvf-original" ] \
  && say ok "wolf in a Steam Play prefix: restored, the override gone and the folder's own d3d11 back" || say FAIL "wolf: restore ($last, $(wst))"

# Cyberpunk 2077's fix writes four bytes into a macOS game's executable and signs
# the app again, so it is tried on a fake app: a small executable built here,
# with the word the recipe changes behind a tag the test finds it by, signed ad
# hoc so the app has a seal, and a framework inside signed on its own. The
# installer is copied beside a recipe made for that executable. Its whole life:
# installed, with the hardened runtime and the two entitlements, the framework
# untouched and nothing else in the game folder changed; installed again, and
# after a Steam verify, without the kept original being replaced; a broken
# signature, or a change beside the patch, rebuilt from the original; restored
# byte for byte; two copies of one build sharing the kept original; stopped by
# Ctrl-C while signing, or by its reader going away, and put back. Refused, with nothing changed: on an M1
# or an M2, while the game runs (started by another spelling of its path), for
# a build with no recipe or an executable no row was made from, for one patched
# by hand, over a kept copy that is not the original, and when macOS refuses
# the write; one changed again after an install is put back from the kept
# original. The copies kept for other builds of this app go at an install and
# at a removal, a removal on a build with no recipe too; those of another app,
# or of another bundle id that begins the same, stay.
# The fake is called Cyberpunk2077, as the game is: the installer knows no other
# name, and finds the game running by its executable.
g="$W/cp2077"; app="$g/Cyberpunk2077.app"; exe="$app/Contents/MacOS/Cyberpunk2077"; seal="$app/Contents/_CodeSignature/CodeResources"
lib="$app/Contents/Frameworks/libFake.dylib"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks" "$W/cpfix" "$W/cpbin" "$W/cpm1" "$W/cpslow"
cat > "$W/cp.c" <<'C'
#include <stdlib.h>
#include <unistd.h>
/* "MGVFTEST", then mov w0,#0. */
const volatile unsigned int word[] = { 0x4656474d, 0x54534554, 0x52800000 };
int main(int argc, char **argv) { if (argc > 1) sleep(atoi(argv[1])); return word[0] == 0x4656474d ? 0 : 1; }
C
printf 'int fake(void) { return 1; }\n' > "$W/lib.c"
cc -O1 -o "$exe" "$W/cp.c" && cc -dynamiclib -o "$lib" "$W/lib.c" || say FAIL "cp2077: the fake app could not be built (cc)"
/usr/libexec/PlistBuddy -c 'Add :CFBundleIdentifier string io.github.macgamefix.test.cp2077' -c 'Add :CFBundleExecutable string Cyberpunk2077' \
  -c 'Add :CFBundlePackageType string APPL' -c 'Add :CFBundleShortVersionString string 9.9' -c 'Add :CFBundleVersion string 42' \
  "$app/Contents/Info.plist" >/dev/null
codesign --force --sign - "$lib" 2>/dev/null && codesign --force --sign - "$app" 2>/dev/null || say FAIL "cp2077: the fake app could not be signed"
cp "$exe" "$W/cp.orig"; cp "$seal" "$W/cp.seal"; cp "$lib" "$W/cp.lib"; cp "$app/Contents/Info.plist" "$W/cp.plist"
# A second copy of the same build, in another folder, for the kept copy they share.
g2="$W/cp2077-second"; ditto "$g" "$g2"
off="$(/usr/bin/python3 -I -c 'import sys; print(open(sys.argv[1], "rb").read().find(b"MGVFTEST") + 8)' "$exe")"
cp "$exe" "$W/cp.patched"; printf '\040\000\200\122' | dd of="$W/cp.patched" bs=4 seek=$((off / 4)) count=1 conv=notrunc 2>/dev/null
cp "$FIX/install-cp2077-denoiser.sh" "$W/cpfix/"
row="42 $(shasum -a 256 "$exe" | cut -d' ' -f1) $(printf '0x%x' "$off") 00008052 20008052 $(shasum -a 256 "$W/cp.patched" | cut -d' ' -f1)"
printf '# The fake app'"'"'s recipe.\n%s\n' "$row" > "$W/cpfix/cp2077-denoiser.recipes"
export MGVF_APP_BACKUP="$W/app-backup"
# The installer names the app by its real path: $W may be reached through a symbolic link.
canon="$(cd "$app" && pwd -P)"
kept="$MGVF_APP_BACKUP/io.github.macgamefix.test.cp2077-42"; stale="$MGVF_APP_BACKUP/io.github.macgamefix.test.cp2077-41"
mkdir -p "$stale"; echo "an older build's executable" > "$stale/Cyberpunk2077"; echo "$canon" > "$stale/apps"
other="$MGVF_APP_BACKUP/io.github.macgamefix.test.cp2077-40"; mkdir -p "$other"; echo "/elsewhere/Cyberpunk2077.app" > "$other/apps"
beta="$MGVF_APP_BACKUP/io.github.macgamefix.test.cp2077-beta-7"; mkdir -p "$beta"; echo "$canon" > "$beta/apps"
cpst() { FIX="$W/cpfix" st install-cp2077-denoiser.sh "$g"; }
cpst2() { FIX="$W/cpfix" st install-cp2077-denoiser.sh "$g2"; }
cp2077() { /bin/bash "$W/cpfix/install-cp2077-denoiser.sh" "$g" "$@"; }
at() { dd if="$exe" bs=4 skip=$((off / 4)) count=1 2>/dev/null | od -An -tx1 | tr -d ' \n'; }
back() { ditto "$W/cp.orig" "$exe"; ditto "$W/cp.seal" "$seal"; }
# Every file of the game folder and its sha256, to see what changed.
tree() { (cd "$g" && find . -type f -exec shasum -a 256 {} + | sort -k2); }
changed() { diff "$1" "$2" | sed -n 's/^[<>] [0-9a-f]*  //p' | sort -u | tr '\n' ' '; }
running() { # a fake game started from inside its folder, by a relative path
  (cd "$g" && exec ./Cyberpunk2077.app/Contents/MacOS/Cyberpunk2077 30) & cppid=$!
  sleep 1
}
stopped() { kill "$cppid" 2>/dev/null; wait "$cppid" 2>/dev/null; }
[ "$(cpst)" = absent ] && say ok "cp2077 on a fake app: absent before" || say FAIL "cp2077: absent before ($(cpst))"
printf '#!/bin/sh\necho "Apple M2 Pro"\n' > "$W/cpbin/sysctl"; chmod +x "$W/cpbin/sysctl"
printf '#!/bin/sh\necho "Apple M1"\n' > "$W/cpm1/sysctl"; chmod +x "$W/cpm1/sysctl"
m2st="$(PATH="$W/cpbin:$PATH" cpst)"; m1st="$(PATH="$W/cpm1:$PATH" cpst)"
! PATH="$W/cpbin:$PATH" cp2077 > "$W/cp.m2.log" 2>&1 && /usr/bin/grep -q "M3 and later" "$W/cp.m2.log" && cmp -s "$exe" "$W/cp.orig" \
  && ! PATH="$W/cpm1:$PATH" cp2077 > "$W/cp.m1.log" 2>&1 && /usr/bin/grep -q "an Apple M1\. " "$W/cp.m1.log" && cmp -s "$exe" "$W/cp.orig" \
  && [ "$m2st" = blocked ] && [ "$m1st" = blocked ] && [ ! -e "$kept" ] && [ -d "$stale" ] \
  && say ok "cp2077 on a fake app: blocked on an M1 and an M2, and installing there changes nothing" || say FAIL "cp2077: M1/M2 ($m1st, $m2st, $(tail -1 "$W/cp.m2.log"))"
running
! /bin/bash "$W/cpfix/install-cp2077-denoiser.sh" "$g/" > "$W/cp.run.log" 2>&1 && /usr/bin/grep -q "is running" "$W/cp.run.log" && cmp -s "$exe" "$W/cp.orig" \
  && say ok "cp2077 on a fake app: refused while the game runs, started and named by other spellings of its path" || say FAIL "cp2077: running ($(tail -1 "$W/cp.run.log"))"
stopped
mkdir -p "$kept"; echo "not the original" > "$kept/Cyberpunk2077"; cp "$kept/Cyberpunk2077" "$W/cp.junk"
! cp2077 > "$W/cp.junk.log" 2>&1 && /usr/bin/grep -q "is not this build's original" "$W/cp.junk.log" && cmp -s "$exe" "$W/cp.orig" \
  && cmp -s "$kept/Cyberpunk2077" "$W/cp.junk" && [ "$(cpst)" = absent ] \
  && say ok "cp2077 on a fake app: a kept copy that is not the original is refused, and both stay as they were" || say FAIL "cp2077: junk copy ($(cpst), $(tail -1 "$W/cp.junk.log"))"
rm -rf "$kept"
# Two rows for one build: the one made from this executable is found, whichever comes first.
printf '42 %s 0x%x 00008052 20008052 %s\n%s\n' "$(printf 'a%.0s' $(seq 64))" "$off" "$(printf 'b%.0s' $(seq 64))" "$row" > "$W/cpfix/cp2077-denoiser.recipes"
[ "$(cpst)" = absent ] && say ok "cp2077 on a fake app: of two rows for one build, the one made from this executable is taken" || say FAIL "cp2077: two rows ($(cpst))"
tree > "$W/cp.tree.before"
cp2077 > "$W/cp.install1.log" 2>&1 || say FAIL "cp2077: install failed: $(tail -2 "$W/cp.install1.log")"
keys="$(codesign -d --entitlements - --xml "$app" 2>/dev/null | /usr/bin/grep -o '<key>[^<]*</key>' | tr '\n' ' ')"
[ "$(cpst)" = installed ] && [ "$(at)" = 20008052 ] && codesign --verify --strict "$app" 2>/dev/null \
  && say ok "cp2077 on a fake app: installed, the four bytes written, the app's signature verifies" || say FAIL "cp2077: installed ($(cpst), $(at))"
flags="$(codesign -dv "$app" 2>&1 | /usr/bin/grep -o 'flags=[^ ]*')"
[ "$flags" = "flags=0x10002(adhoc,runtime)" ] \
  && [ "$keys" = "<key>com.apple.security.cs.allow-dyld-environment-variables</key> <key>com.apple.security.cs.disable-library-validation</key> " ] \
  && say ok "cp2077 on a fake app: signed ad hoc with the hardened runtime and the two entitlements" || say FAIL "cp2077: signature ($flags, $keys)"
tree > "$W/cp.tree.installed"
[ "$(changed "$W/cp.tree.before" "$W/cp.tree.installed")" = "./Cyberpunk2077.app/Contents/MacOS/Cyberpunk2077 " ] && cmp -s "$seal" "$W/cp.seal" && cmp -s "$lib" "$W/cp.lib" \
  && say ok "cp2077 on a fake app: of every file in the game folder only the executable changed; the seal and the framework are the same" \
  || say FAIL "cp2077: files changed: $(changed "$W/cp.tree.before" "$W/cp.tree.installed")"
[ "$(cd "$kept" && ls -A | tr '\n' ' ')" = "CodeResources Cyberpunk2077 apps " ] && cmp -s "$kept/Cyberpunk2077" "$W/cp.orig" && cmp -s "$kept/CodeResources" "$W/cp.seal" \
  && [ "$(cat "$kept/apps")" = "$canon" ] \
  && say ok "cp2077 on a fake app: the original and its seal kept outside the app, for this app, and nothing else there" || say FAIL "cp2077: kept copy ($(cd "$kept" && ls -A | tr '\n' ' '))"
[ ! -e "$stale" ] && /usr/bin/grep -q "removed the copy kept for build 41" "$W/cp.install1.log" && [ -d "$other" ] && [ -d "$beta" ] \
  && say ok "cp2077 on a fake app: the copy kept for another build of this app is removed; another app's, and another bundle id's, stay" || say FAIL "cp2077: stale copies"
"$exe" && say ok "cp2077 on a fake app: the signed executable starts" || say FAIL "cp2077: the signed executable does not start"
inode="$(stat -f %i "$kept/Cyberpunk2077")"; cp "$exe" "$W/cp.installed"
cp2077 > "$W/cp.install2.log" 2>&1 && [ "$(cpst)" = installed ] && [ "$(stat -f %i "$kept/Cyberpunk2077")" = "$inode" ] && cmp -s "$exe" "$W/cp.installed" \
  && say ok "cp2077 on a fake app: installing again changes nothing" || say FAIL "cp2077: install twice ($(cpst))"
back
[ "$(cpst)" = absent ] && cp2077 > "$W/cp.install3.log" 2>&1 && [ "$(cpst)" = installed ] && [ "$(stat -f %i "$kept/Cyberpunk2077")" = "$inode" ] \
  && say ok "cp2077 on a fake app: after the original comes back it installs again, and the kept original is not replaced" || say FAIL "cp2077: after a verify ($(cpst))"
ditto "$W/cp.patched" "$exe"
[ "$(cpst)" = broken ] && cp2077 > "$W/cp.install4.log" 2>&1 && [ "$(cpst)" = installed ] && codesign --verify --strict "$app" 2>/dev/null \
  && say ok "cp2077 on a fake app: patched and not signed is broken, and installing signs it" || say FAIL "cp2077: broken ($(cpst))"
# Patched, with its tag changed too, and not signed: installing starts from the
# original, so the tag comes back and the executable starts (it fails without it).
cp "$W/cp.patched" "$W/cp.tampered"; printf 'X' | dd of="$W/cp.tampered" bs=1 seek=$((off - 8)) count=1 conv=notrunc 2>/dev/null
ditto "$W/cp.tampered" "$exe"
[ "$(cpst)" = broken ] && cp2077 > "$W/cp.install5.log" 2>&1 && [ "$(cpst)" = installed ] && "$exe" \
  && say ok "cp2077 on a fake app: a broken executable changed beside the patch is rebuilt from the original" || say FAIL "cp2077: tampered ($(cpst), $(tail -1 "$W/cp.install5.log"))"
# Ctrl-C while the app is being signed: the original goes back. The installer
# runs in a process group of its own with Ctrl-C not ignored, as from a
# terminal (a background job of a script ignores it), and its codesign waits
# until it is told.
printf '#!/bin/sh\ncase " $* " in *" --force "*) : > "%s"; sleep 5 ;; esac\nexec /usr/bin/codesign "$@"\n' "$W/cp.signing" > "$W/cpslow/codesign"
chmod +x "$W/cpslow/codesign"
back
PATH="$W/cpslow:$PATH" /usr/bin/python3 -I -c 'import os, signal, sys; os.setpgrp(); signal.signal(signal.SIGINT, signal.SIG_DFL); os.execv(sys.argv[1], sys.argv[1:])' \
  /bin/bash "$W/cpfix/install-cp2077-denoiser.sh" "$g" > "$W/cp.interrupted.log" 2>&1 & ipid=$!
n=0; while [ ! -e "$W/cp.signing" ] && [ $n -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
kill -INT -- "-$ipid" 2>/dev/null; wait "$ipid"; irc=$?
[ -e "$W/cp.signing" ] && [ "$irc" != 0 ] && cmp -s "$exe" "$W/cp.orig" && cmp -s "$seal" "$W/cp.seal" && [ "$(cpst)" = absent ] \
  && [ -z "$(ls "$app/Contents/MacOS" | /usr/bin/grep -v '^Cyberpunk2077$')" ] && /usr/bin/grep -q "back in place" "$W/cp.interrupted.log" \
  && say ok "cp2077 on a fake app: Ctrl-C while signing puts the original back" || say FAIL "cp2077: interrupted ($(cpst), rc $irc, $(tail -1 "$W/cp.interrupted.log"))"
# The reader of its output gone in the middle, as when MacGameFix quits: the
# next line it writes fails, and the original goes back. Its sha256 is slowed
# so that the reader is gone by then, and SIGPIPE is not ignored, whatever
# started this test.
mkdir -p "$W/cpslowsha"; printf '#!/bin/sh\nsleep 1\nexec /usr/bin/shasum "$@"\n' > "$W/cpslowsha/shasum"; chmod +x "$W/cpslowsha/shasum"
PATH="$W/cpslowsha:$PATH" /usr/bin/python3 -I -c 'import os, signal, sys; signal.signal(signal.SIGPIPE, signal.SIG_DFL); os.execv(sys.argv[1], sys.argv[1:])' \
  /bin/bash "$W/cpfix/install-cp2077-denoiser.sh" "$g" 2> "$W/cp.gone.log" | head -n 4 > "$W/cp.gone.out"
[ "$(tail -1 "$W/cp.gone.out" | cut -c1-5)" = "[2/3]" ] && cmp -s "$exe" "$W/cp.orig" && cmp -s "$seal" "$W/cp.seal" && [ "$(cpst)" = absent ] \
  && /usr/bin/grep -q "back in place" "$W/cp.gone.log" \
  && say ok "cp2077 on a fake app: its reader gone after the write, the original goes back" || say FAIL "cp2077: reader gone ($(cpst), $(tail -1 "$W/cp.gone.log"))"
cp2077 > "$W/cp.install6.log" 2>&1 && [ "$(cpst)" = installed ] || say FAIL "cp2077: install after the interruption ($(cpst))"
# The second copy of the build shares the kept original, and keeps it until it is removed too.
/bin/bash "$W/cpfix/install-cp2077-denoiser.sh" "$g2" > "$W/cp.second.log" 2>&1 && [ "$(cpst2)" = installed ] \
  && [ "$(sort "$kept/apps" | tr '\n' ' ')" = "$(printf '%s\n%s\n' "$canon" "$(cd "$g2/Cyberpunk2077.app" && pwd -P)" | sort | tr '\n' ' ')" ] \
  && say ok "cp2077 on a fake app: a second copy of the build shares the kept original" || say FAIL "cp2077: second copy ($(cpst2))"
running
! cp2077 --restore > "$W/cp.restore-run.log" 2>&1 && /usr/bin/grep -q "is running" "$W/cp.restore-run.log" && [ "$(cpst)" = installed ] \
  && say ok "cp2077 on a fake app: removing is refused while the game runs" || say FAIL "cp2077: restore while running ($(cpst))"
stopped
mkdir -p "$stale"; echo "an older build's executable" > "$stale/Cyberpunk2077"; echo "$canon" > "$stale/apps"
cp2077 --restore > "$W/cp.restore.log" 2>&1 || say FAIL "cp2077: restore failed: $(tail -2 "$W/cp.restore.log")"
[ "$(cpst)" = absent ] && cmp -s "$exe" "$W/cp.orig" && cmp -s "$seal" "$W/cp.seal" && codesign --verify --strict "$app" 2>/dev/null \
  && tree > "$W/cp.tree.restored" && cmp -s "$W/cp.tree.before" "$W/cp.tree.restored" \
  && say ok "cp2077 on a fake app: restored byte for byte, every file as before, its own signature back" || say FAIL "cp2077: restore ($(cpst))"
[ ! -e "$stale" ] && /usr/bin/grep -q "removed the copy kept for build 41" "$W/cp.restore.log" \
  && say ok "cp2077 on a fake app: removing drops the copy kept for another build too" || say FAIL "cp2077: stale copy at restore"
[ -d "$kept" ] && [ "$(cat "$kept/apps")" = "$(cd "$g2/Cyberpunk2077.app" && pwd -P)" ] && [ "$(cpst2)" = installed ] \
  && /bin/bash "$W/cpfix/install-cp2077-denoiser.sh" "$g2" --restore > "$W/cp.second-restore.log" 2>&1 && [ "$(cpst2)" = absent ] && [ ! -e "$kept" ] \
  && say ok "cp2077 on a fake app: the shared copy stays for the other copy, and goes when that one is removed" || say FAIL "cp2077: shared copy ($(cpst2))"
/usr/libexec/PlistBuddy -c 'Set :CFBundleVersion 43' "$app/Contents/Info.plist"
[ "$(cpst)" = norecipe ] && ! cp2077 > "$W/cp.norecipe.log" 2>&1 && cmp -s "$exe" "$W/cp.orig" && [ ! -e "$MGVF_APP_BACKUP/io.github.macgamefix.test.cp2077-43" ] \
  && cpnr="$(cp2077 --status 2>&1)" && ! printf '%s\n' "$cpnr" | /usr/bin/grep -q '^Why:' && printf '%s\n' "$cpnr" | /usr/bin/grep -q '^Game build: ' \
  && say ok "cp2077 on a fake app: a build with no recipe is norecipe with its build and no reason of its own (the window says a catalog brings one), and installing changes nothing" || say FAIL "cp2077: norecipe ($(cpst))"
# After a game update with no recipe yet, removing is all that clears the copy
# kept for the build before.
mkdir -p "$kept"; cp "$W/cp.orig" "$kept/Cyberpunk2077"; echo "$canon" > "$kept/apps"
cp2077 --restore > "$W/cp.restore-norecipe.log" 2>&1 && [ ! -e "$kept" ] && /usr/bin/grep -q "removed the copy kept for build 42" "$W/cp.restore-norecipe.log" \
  && cmp -s "$exe" "$W/cp.orig" && [ "$(cpst)" = norecipe ] \
  && say ok "cp2077 on a fake app: removing on a build with no recipe drops the copy kept for the build before" || say FAIL "cp2077: restore on norecipe ($(tail -1 "$W/cp.restore-norecipe.log"))"
rm -f "$app/Contents/Info.plist"
nost="$(/bin/bash "$W/cpfix/install-cp2077-denoiser.sh" "$g" --status 2>&1)"
case "$nost" in *"Will Create"*|*"Game build"*) nost_ok=0 ;; *) nost_ok=1 ;; esac
[ "$nost_ok" = 1 ] && [ "$(cpst)" = norecipe ] && say ok "cp2077 on a fake app: with no Info.plist it names no build and has no recipe" || say FAIL "cp2077: no Info.plist ($nost)"
cp "$W/cp.plist" "$app/Contents/Info.plist"
# Signed again by someone else: neither the original nor patched, with a row for its build.
codesign --force --sign - --options runtime "$app" 2>/dev/null; cp "$exe" "$W/cp.other"
[ "$(cpst)" = blocked ] && ! cp2077 > "$W/cp.other.log" 2>&1 && /usr/bin/grep -q "Verify integrity" "$W/cp.other.log" && cmp -s "$exe" "$W/cp.other" \
  && say ok "cp2077 on a fake app: an executable no row was made from is blocked, with Steam's verify as the way back" || say FAIL "cp2077: other executable ($(cpst))"
back; cp2077 > /dev/null 2>&1; ditto "$W/cp.other" "$exe"
[ "$(cpst)" = blocked ] && cp2077 --restore > "$W/cp.restore-other.log" 2>&1 && [ "$(cpst)" = absent ] && cmp -s "$exe" "$W/cp.orig" && [ ! -e "$kept" ] \
  && say ok "cp2077 on a fake app: changed again after MacGameFix installed, it is blocked, and removing puts the kept original back" \
  || say FAIL "cp2077: changed after install ($(cpst), $(tail -1 "$W/cp.restore-other.log"))"
back; printf '\040\000\200\122' | dd of="$exe" bs=4 seek=$((off / 4)) count=1 conv=notrunc 2>/dev/null; cp "$exe" "$W/cp.byhand"
[ "$(cpst)" = half ] && ! cp2077 > "$W/cp.half.log" 2>&1 && /usr/bin/grep -q "Verify integrity" "$W/cp.half.log" && ! cp2077 --restore > /dev/null 2>&1 \
  && cmp -s "$exe" "$W/cp.byhand" && say ok "cp2077 on a fake app: patched by hand is half, and install and restore leave it" || say FAIL "cp2077: half ($(cpst))"
# App Management refuses a write into the app with EPERM; a sandbox that denies
# writes inside the app does the same.
back
! /usr/bin/sandbox-exec -p "(version 1)(allow default)(deny file-write* (subpath \"$canon\"))" \
    /bin/bash "$W/cpfix/install-cp2077-denoiser.sh" "$g" > "$W/cp.refused.log" 2>&1 \
  && /usr/bin/grep -q "App Management" "$W/cp.refused.log" && cmp -s "$exe" "$W/cp.orig" && [ "$(cpst)" = absent ] \
  && say ok "cp2077 on a fake app: a write macOS refuses points to App Management, nothing changed" || say FAIL "cp2077: refused ($(tail -2 "$W/cp.refused.log"))"
unset MGVF_APP_BACKUP

# Forza Horizon 5's user-facing installer coordinates two proxies and makes a
# private D3DMetal alias from the selected runner. A fake Steam Play prefix is
# enough to exercise its whole reversible life: the shipped proxies stand in
# for the runner modules because only their export tables are used here.
fh="$W/fh5"; fhhome="$fh/home"; fhrun="$fh/runner"; fhpfx="$fh/pfx"; fhgame="$fh/game"
mkdir -p "$fhhome" "$fhrun/bin" \
  "$fhrun/lib/apple_gptk/wine/x86_64-windows" "$fhrun/lib/apple_gptk/wine/x86_64-unix" \
  "$fhrun/lib/wine/x86_64-windows" "$fhrun/lib/wine/x86_64-unix" \
  "$fhpfx/drive_c/windows/system32" "$fhgame"
printf '#!/bin/sh\nexit 0\n' > "$fhrun/bin/wine"; chmod +x "$fhrun/bin/wine"
cp "$FIX/d3d12-fh5.dll" "$fhrun/lib/apple_gptk/wine/x86_64-windows/d3d12.dll"
touch "$fhrun/lib/apple_gptk/wine/x86_64-unix/d3d12.so"
cp "$FIX/ws2_32-fh5.dll" "$fhrun/lib/wine/x86_64-windows/ws2_32.dll"
touch "$fhrun/lib/wine/x86_64-unix/ws2_32.so"
# A WebView2 Version set before the fix must come back after --restore.
printf 'WINE REGISTRY Version 2\n\n[Software\\\\Wine\\\\AppDefaults\\\\msedgewebview2.exe] 1700000000\n#time=1d9e0a1b2c3d4e5\n"Version"="winxp"\n' > "$fhpfx/user.reg"
printf 'WINE REGISTRY Version 2\n' > "$fhpfx/system.reg"
printf 'fake executable\n' > "$fhgame/ForzaHorizon5.exe"
printf 'original game d3d12\n' > "$fhgame/d3d12.dll"
printf 'original prefix apd12\n' > "$fhpfx/drive_c/windows/system32/apd12.dll"
printf 'original prefix ws2\n' > "$fhpfx/drive_c/windows/system32/ws2_32.dll"
cp "$fhgame/d3d12.dll" "$fh/orig-d3d12"
cp "$fhpfx/drive_c/windows/system32/apd12.dll" "$fh/orig-apd12"
cp "$fhpfx/drive_c/windows/system32/ws2_32.dll" "$fh/orig-ws2"
fhdo() { HOME="$fhhome" MGVF_CX="$fhrun" MGVF_BOTTLE="$fhpfx" /bin/bash "$FIX/install-fh5-fix.sh" "$fhgame" "$@"; }
fhst() { fhdo --status 2>/dev/null | /usr/bin/grep -E '^(installed|absent|half)$' | tail -1; }
fhreg() { /usr/bin/grep -c -F "$1" "$fhpfx/user.reg" || true; }
[ "$(fhst)" = absent ] && say ok "fh5 on a fake prefix: absent before" || say FAIL "fh5: absent before ($(fhst))"
fhdo --install > "$fh/install.log" 2>&1 \
  && [ "$(fhst)" = installed ] \
  && cmp -s "$fhgame/d3d12.dll" "$FIX/d3d12-fh5.dll" \
  && [ -f "$fhgame/d3d12.dll.mgf-original" ] \
  && [ -f "$fhpfx/drive_c/windows/system32/apd12.dll.mgf-original" ] \
  && [ -f "$fhpfx/drive_c/windows/system32/ws2_32.dll.mgf-stock" ] \
  && [ "$(fhreg '"Version"="win7"')" = 1 ] && [ "$(fhreg '"Version"="winxp"')" = 0 ] \
  && [ "$(fhreg '"ForzaHorizon5.exe"="--disable-features=CalculateNativeWinOcclusion"')" = 1 ] \
  && /usr/bin/grep -q -F '[Software\\Policies\\Microsoft\\Edge\\WebView2\\AdditionalBrowserArguments] ' "$fhpfx/user.reg" \
  && say ok "fh5 on a fake prefix: both source-built proxies, the runner alias and the sign-in values installed" \
  || say FAIL "fh5: install ($(fhst), $(tail -2 "$fh/install.log" | tr '\n' ' '))"
fhdo --install > "$fh/reinstall.log" 2>&1 && [ "$(fhst)" = installed ] \
  && say ok "fh5 on a fake prefix: installing again is safe" || say FAIL "fh5: reinstall ($(fhst))"
fhdo --restore > "$fh/restore.log" 2>&1 \
  && [ "$(fhst)" = absent ] \
  && cmp -s "$fhgame/d3d12.dll" "$fh/orig-d3d12" \
  && cmp -s "$fhpfx/drive_c/windows/system32/apd12.dll" "$fh/orig-apd12" \
  && cmp -s "$fhpfx/drive_c/windows/system32/ws2_32.dll" "$fh/orig-ws2" \
  && [ ! -e "$fhrun/lib/wine/x86_64-windows/apd12.dll" ] \
  && [ ! -e "$fhrun/lib/wine/x86_64-unix/apd12.so" ] \
  && [ ! -e "$fhrun/lib/wine/x86_64-windows/ws2_o.dll" ] \
  && [ ! -e "$fhrun/lib/wine/x86_64-unix/ws2_o.so" ] \
  && [ "$(fhreg '"Version"="winxp"')" = 1 ] && [ "$(fhreg '"Version"="win7"')" = 0 ] \
  && [ "$(fhreg 'CalculateNativeWinOcclusion')" = 0 ] && [ ! -e "$fhpfx/.mgf-fh5-signin" ] \
  && say ok "fh5 on a fake prefix: originals, runner and the earlier WebView2 Version restored" \
  || say FAIL "fh5: restore ($(fhst), $(tail -2 "$fh/restore.log" | tr '\n' ' '))"
# Outside a NotProton prefix the fix's DLL is never loaded, so a value equal to the fix's with no
# record was set by hand (as the wiki's sign-in section describes): a restore with no fix leaves
# it, and the folder way's install records it and its restore puts it back (2026-12-08).
/usr/bin/sed -i '' 's/"Version"="winxp"/"Version"="win7"/' "$fhpfx/user.reg"
fhdo --restore > /dev/null 2>&1 && [ "$(fhreg '"Version"="win7"')" = 1 ] \
  && fhdo --install > "$fh/install-hand.log" 2>&1 && /usr/bin/grep -qx 'version-before=value:win7' "$fhpfx/.mgf-fh5-signin" \
  && fhdo --restore > "$fh/restore-hand.log" 2>&1 && [ "$(fhst)" = absent ] \
  && [ "$(fhreg '"Version"="win7"')" = 1 ] && [ "$(fhreg 'CalculateNativeWinOcclusion')" = 0 ] && [ ! -e "$fhpfx/.mgf-fh5-signin" ] \
  && say ok "fh5 on a fake prefix: a WebView2 Version set to the fix's value by hand outlives a restore with no fix and an install and restore" \
  || say FAIL "fh5: hand-set win7 ($(fhst), $(fhreg '"Version"="win7"'), $(tail -2 "$fh/restore-hand.log" 2>/dev/null | tr '\n' ' '))"

# On NotProton's runner for CrossOver Preview 41303 (Rosetta) the fix also gives the game a row of
# its own, a patch of win32u.so in memory for the Xbox sign-in, and switches it on the first time.
# Only where NotProton has its plugin host and reads "patch". A disposable HOME, and a copy of the
# launch-options editor that does not look for Steam.
fn="$W/fh5np"; fnhome="$fn/home"; fnpfx="$fn/compatdata/1551360/pfx"; fngame="$fn/game"; fnfix="$fn/fixes"
fnnp="$fnhome/Library/Application Support/notproton"; fnrun="$fnnp/runners/crossover-27.0.0.41303-fex/CrossOver"
fntool="$fnhome/Library/Application Support/Steam/compatibilitytools.d/notproton-a"
mkdir -p "$fnrun/bin" "$fnrun/lib/apple_gptk/wine/x86_64-windows" "$fnrun/lib/apple_gptk/wine/x86_64-unix" \
  "$fnrun/lib/wine/x86_64-windows" "$fnrun/lib/wine/x86_64-unix" "$fnpfx/drive_c/windows/system32" "$fngame" "$fnfix" "$fntool"
printf '#!/bin/sh\nexit 0\n' > "$fnrun/bin/wine"; chmod +x "$fnrun/bin/wine"
cp "$FIX/d3d12-fh5.dll" "$fnrun/lib/apple_gptk/wine/x86_64-windows/d3d12.dll"; touch "$fnrun/lib/apple_gptk/wine/x86_64-unix/d3d12.so"
cp "$FIX/ws2_32-fh5.dll" "$fnrun/lib/wine/x86_64-windows/ws2_32.dll"; touch "$fnrun/lib/wine/x86_64-unix/ws2_32.so"
printf 'WINE REGISTRY Version 2\n' > "$fnpfx/user.reg"; printf 'WINE REGISTRY Version 2\n' > "$fnpfx/system.reg"
printf 'fake executable\n' > "$fngame/ForzaHorizon5.exe"
printf '27.0.0.41303-fex\nCrossOver Preview 20261111 - Rosetta\n' > "$fn/compatdata/1551360/notproton-build"
for n in install-fh5-fix.sh install-fh5-netfix.sh bottles.sh np-prefix-build.sh np-runner-copies.sh pe.pl d3d12-fh5.dll ws2_32-fh5.dll fh5-THIRD-PARTY-LICENCES.md notproton-plugins.sh np-plugin-fh5.conf steam-launch-options.pl game-fix-row.sh np-plugin-game-fix.conf np-plugin-shared.conf mgf-game-fixes.dll fh5-plugin.dll; do cp "$FIX/$n" "$fnfix/$n"; done
sed -i '' 's|/bin/ps -axo comm=|/usr/bin/true|' "$fnfix/steam-launch-options.pl"
fnvdf="$fnhome/Library/Application Support/Steam/userdata/1/config/localconfig.vdf"; mkdir -p "$(dirname "$fnvdf")"
printf '"UserLocalConfigStore"\n{\n\t"Software" { "Valve" { "Steam" { "apps" {\n\t\t"1551360"\n\t\t{\n\t\t\t"LaunchOptions"\t\t"NOTPROTON_ENV_D3DM_VENDOR_ID=4318 %%command%%"\n\t\t}\n\t} } } }\n}\n' > "$fnvdf"
fnvdf0="$(cat "$fnvdf")"; fnconf="$fnnp/plugins/mgf-1551360.conf"
fnrun_with() { printf '      split("label description section on off depends requires inject env tools type choice default apps%s group", f, " ")\n      if (names[i] == "group") next\n' "$1" > "$fntool/run"; }
fnp() { HOME="$fnhome" MGVF_BOTTLE="$fnpfx" MGVF_NOTPROTON_VERSION=1.3.1 MGVF_STEAM_RUNNING=0 /bin/bash "$fnfix/install-fh5-fix.sh" "$fngame" "$@"; }
fnst() { fnp --status 2>/dev/null | /usr/bin/grep -E '^(installed|absent|half)$' | tail -1; }
# No plugin host: the fix goes in without the row.
fnrun_with " patch"
# Nothing else carries the sign-in fix on that runner, so the fix reads half and says why.
fnp --install > "$fn/install0.log" 2>&1 && [ "$(fnst)" = half ] && [ ! -e "$fnconf" ] && [ "$(cat "$fnvdf")" = "$fnvdf0" ] \
  && /usr/bin/grep -q "^note: not complete: NotProton's plugin host is not installed, so NotProton's Xbox Live sign in row cannot be offered" "$fn/install0.log" \
  && /usr/bin/grep -q "^Why: everything else is in place, but NotProton's plugin host is not installed.*NotProton 1.3.0 and later have the plugin host" <<< "$(fnp --status 2>&1)" \
  && say ok "fh5 in NotProton: without NotProton's plugin host the fix installs, writes no row, reads half and says why" || say FAIL "fh5 NotProton: no host ($(fnst), $(tail -2 "$fn/install0.log" | tr '\n' ' '))"
: > "$fnnp/plugin-host.dylib"; fnrun_with ""
[ "$(fnst)" = installed ] && fnp --install > /dev/null 2>&1 && [ ! -e "$fnconf" ] \
  && say ok "fh5 in NotProton: a NotProton that does not read patch gets no row either" || say FAIL "fh5 NotProton: no patch field ($(fnst))"
fnrun_with " patch"
[ "$(fnst)" = half ] && fnout="$(fnp --status 2>&1)" && printf '%s\n' "$fnout" | /usr/bin/grep -q "Xbox Live sign in row is not in place" \
  && say ok "fh5 in NotProton: with the plugin host and patch, a fix without its row reads half and says why" || say FAIL "fh5 NotProton: half before the row ($(fnst))"
fnp --install > "$fn/install.log" 2>&1 && [ "$(fnst)" = installed ] \
  && /usr/bin/grep -qx '\[NOTPROTON_MGF_FH5_SIGNIN_1551360\]' "$fnconf" && /usr/bin/grep -qx 'label = Xbox Live sign in' "$fnconf" \
  && /usr/bin/grep -qx 'group = MacGameFix / Game fixes' "$fnconf" && ! /usr/bin/grep -q '^subgroup' "$fnconf" && /usr/bin/grep -qx 'apps = 1551360' "$fnconf" && /usr/bin/grep -qx 'tools = notproton-fex-rosetta\*' "$fnconf" && /usr/bin/grep -qx 'tools = notproton-preview\*' "$fnconf" \
  && [ "$(/usr/bin/grep -c '^patch = win32u.so/x86_64: .* e9=c3 ?? ?? ?? ??$' "$fnconf")" = 1 ] && [ "$(/usr/bin/grep -c 'MacGameFix' "$fnconf")" = 2 ] \
  && /usr/bin/grep -qF '"NOTPROTON_MGF_FH5_SIGNIN_1551360=1 NOTPROTON_ENV_D3DM_VENDOR_ID=4318 %command%"' "$fnvdf" \
  && say ok "fh5 in NotProton: the sign-in row for this game alone, in MacGameFix's group, patching win32u.so, switched on in front of the player's options" \
  || say FAIL "fh5 NotProton: the row ($(fnst), $(tail -2 "$fn/install.log" | tr '\n' ' '))"
sed -i '' 's/NOTPROTON_MGF_FH5_SIGNIN_1551360=1 //' "$fnvdf"
[ "$(fnst)" = installed ] && fnp --install > /dev/null 2>&1 && ! /usr/bin/grep -q 'NOTPROTON_MGF_FH5_SIGNIN' "$fnvdf" \
  && say ok "fh5 in NotProton: a row the player switched off stays off, and the fix still reads installed" || say FAIL "fh5 NotProton: the player's switch ($(fnst))"
MGVF_NOTPROTON_GROUPS=0 fnp --install > /dev/null 2>&1 && /usr/bin/grep -qx 'label = Xbox Live sign in (MacGameFix)' "$fnconf" && ! /usr/bin/grep -q -E '^(sub)?group' "$fnconf" \
  && [ "$(MGVF_NOTPROTON_GROUPS=0 fnp --status 2>/dev/null | tail -1)" = installed ] \
  && say ok "fh5 in NotProton: where NotProton knows no groups, the row's label names MacGameFix" || say FAIL "fh5 NotProton: ungrouped row"
fnp --install > /dev/null 2>&1
# The row says the game does not run without it (needed_for) only to a NotProton that reads the
# field: NotProton then offers the row on the game's page when it is off. For one that does not
# read it, the descriptor is what it was before the field existed.
fnconf0="$(printf '%s\n' '# MacGameFix writes this file for app 1551360 and removes it with the fix; edits do not last.' \
  '[NOTPROTON_MGF_FH5_SIGNIN_1551360]' 'label = Xbox Live sign in' 'group = MacGameFix / Game fixes' \
  'on = 1' 'tools = notproton-fex-rosetta*' 'tools = notproton-preview*' \
  'patch = win32u.so/x86_64: 48 8d 7b 38 e8 ?? ?? ?? ?? 48 89 df 48 83 c4 08 5b 41 5e 41 5f 5d e9=c3 ?? ?? ?? ??' 'apps = 1551360')"
[ "$(cat "$fnconf")" = "$fnconf0" ] && say ok "fh5 in NotProton: a NotProton that does not read needed_for gets the row as before the field" \
  || say FAIL "fh5 NotProton: the row without needed_for ($(cat "$fnconf" | tr '\n' '|'))"
fnrun_with " patch improves needed_for"
[ "$(fnst)" = half ] && fnp --install > /dev/null 2>&1 && [ "$(fnst)" = installed ] \
  && /usr/bin/grep -qx 'needed_for = 1551360 The game closes when the Xbox Live sign in page opens.' "$fnconf" && ! /usr/bin/grep -q '^improves' "$fnconf" \
  && [ "$(/usr/bin/grep -v '^needed_for = ' "$fnconf")" = "$fnconf0" ] && ! /usr/bin/grep -q 'NOTPROTON_MGF_FH5_SIGNIN' "$fnvdf" \
  && say ok "fh5 in NotProton: a NotProton that reads needed_for is told the game needs the row; the row the player switched off stays off" \
  || say FAIL "fh5 NotProton: needed_for ($(fnst), $(cat "$fnconf" | tr '\n' '|'))"
mkdir -p "$fntool/../notproton-b"; printf '      split("label description section on off type choice default apps patch group", f, " ")\n      if (names[i] == "group") next\n' > "$fntool/../notproton-b/run"
[ "$(fnst)" = half ] && fnp --install > /dev/null 2>&1 && [ "$(fnst)" = installed ] && [ "$(cat "$fnconf")" = "$fnconf0" ] \
  && say ok "fh5 in NotProton: one NotProton in Steam that does not read needed_for, and the row is as before the field again" \
  || say FAIL "fh5 NotProton: one NotProton without needed_for ($(fnst), $(cat "$fnconf" | tr '\n' '|'))"
rm -rf "$fntool/../notproton-b"; fnrun_with " patch"
fnp --restore > "$fn/restore.log" 2>&1 && [ "$(fnst)" = absent ] && [ ! -e "$fnconf" ] && [ "$(cat "$fnvdf")" = "$fnvdf0" ] \
  && say ok "fh5 in NotProton: restored, the row gone and the launch options as they were" || say FAIL "fh5 NotProton: restore ($(fnst), $(tail -2 "$fn/restore.log" | tr '\n' ' '))"
# NotProton's copy of the runner for a runner variant (np-runner-copies.sh): with Audio at any
# output rate every game on a 41428 tool runs from one, made once from the runner. The D3D12
# carrier and the network fix's aliases go into it with the runner's, and come out with them.
fncopy="${fnrun%/CrossOver}+mgf-audio-rate@0123456789ab/CrossOver"
cp -R "${fnrun%/CrossOver}" "${fncopy%/CrossOver}"
fncw="$fncopy/lib/wine/x86_64-windows"; fncu="$fncopy/lib/wine/x86_64-unix"
fnp --install > "$fn/copy.log" 2>&1 && [ "$(fnst)" = installed ] \
  && cmp -s "$fncw/apd12.dll" "$fnrun/lib/wine/x86_64-windows/apd12.dll" && [ "$(readlink "$fncu/apd12.so")" = ../../apple_gptk/wine/x86_64-unix/d3d12.so ] \
  && cmp -s "$fncw/ws2_o.dll" "$fnrun/lib/wine/x86_64-windows/ws2_o.dll" && [ "$(readlink "$fncu/ws2_o.so")" = ws2_32.so ] \
  && say ok "fh5 in the prefix: NotProton's copy of the runner for a variant gets the D3D12 carrier and the network fix's aliases too" \
  || say FAIL "fh5: the runner's copy ($(fnst), $(tail -2 "$fn/copy.log" | tr '\n' ' '))"
rm -f "$fncu/ws2_o.so"
[ "$(fnst)" = half ] && fnp --install > /dev/null 2>&1 && [ "$(fnst)" = installed ] && [ "$(readlink "$fncu/ws2_o.so")" = ws2_32.so ] \
  && say ok "fh5 in the prefix: a copy without one of them reads half, and installing again puts it back" || say FAIL "fh5: a copy missing a piece ($(fnst))"
fnp --restore > "$fn/copy-restore.log" 2>&1 && [ "$(fnst)" = absent ] && [ ! -e "$fncw/apd12.dll" ] && [ ! -L "$fncu/apd12.so" ] \
  && [ ! -e "$fncw/ws2_o.dll" ] && [ ! -L "$fncu/ws2_o.so" ] && [ "$(cat "$fnvdf")" = "$fnvdf0" ] \
  && say ok "fh5 in the prefix: restored, they come out of the copy with the runner's" || say FAIL "fh5: restore of the copy ($(fnst), $(tail -2 "$fn/copy-restore.log" | tr '\n' ' '))"
printf 'another file\n' > "$fncw/apd12.dll"
! fnp --install > "$fn/copy-other.log" 2>&1 && /usr/bin/grep -q "apd12.dll is a different file. Nothing was changed." "$fn/copy-other.log" \
  && [ "$(fnst)" = absent ] && [ ! -e "$fnrun/lib/wine/x86_64-windows/apd12.dll" ] && [ "$(cat "$fncw/apd12.dll")" = "another file" ] \
  && say ok "fh5 in the prefix: a copy with another apd12.dll stops the install before anything changes" || say FAIL "fh5: a copy with another file ($(fnst), $(tail -2 "$fn/copy-other.log" | tr '\n' ' '))"
rm -rf "${fncopy%/CrossOver}"

# BY NOTPROTON'S PLUGINS. The D3D12 fixes and the Xbox UDP fix as one DLL the Game fix row loads
# (fh5-plugin.dll, the hooks by NotProton's author): then nothing of them is in the game's folder,
# the prefix's system32 or the runner, and the game's own sign-in row stays beside the Game fix
# row. The WebView2 values stay in the prefix either way.
fnrun_with " patch processes"
fnway() { fnp --status 2>/dev/null | /usr/bin/sed -n 's/^way: //p'; }
fnpdir="$fnnp/plugins/mgf-game-fixes/1551360"; fnsys="$fnpfx/drive_c/windows/system32"
fnclean() { [ ! -e "$fngame/d3d12.dll" ] && [ ! -e "$fnsys/apd12.dll" ] && [ ! -e "$fnsys/ws2_32.dll" ] && [ ! -e "$fnsys/ws2_o.dll" ] \
  && ! /usr/bin/grep -q -e '"\*d3d12"' -e '"\*ws2_32"' "$fnpfx/user.reg"; }
fnwv() { /usr/bin/grep -q '"Version"="win7"' "$fnpfx/user.reg" && /usr/bin/grep -q 'CalculateNativeWinOcclusion' "$fnpfx/user.reg"; }
[ "$(fnst)" = absent ] && [ "$(fnp --status 2>/dev/null | /usr/bin/grep -c '^plugin: yes$')" = 1 ] && [ -z "$(fnway)" ] \
  && say ok "fh5 by the row: offered on 41303 with the plugin host, and absent before" || say FAIL "fh5 by the row: before ($(fnp --status 2>&1 | tr '\n' ' '))"
fnp --install --plugin > "$fn/plugin1.log" 2>&1 && [ "$(fnst)" = installed ] && [ "$(fnway)" = plugin ] \
  && cmp -s "$fnpdir/mgf-fh5-plugin.dll" "$FIX/fh5-plugin.dll" && /usr/bin/grep -qx 'ForzaHorizon5.exe|mgf-fh5-plugin.dll' "$fnpdir/fix.txt" \
  && /usr/bin/grep -qx '\[NOTPROTON_MGF_FH5_SIGNIN_1551360\]' "$fnconf" && /usr/bin/grep -qx '# shared rows: NOTPROTON_MGF_GAME_FIX' "$fnconf" \
  && /usr/bin/grep -qxF '[NOTPROTON_MGF_GAME_FIX]' "$fnnp/plugins/mgf-shared.conf" && cmp -s "$fnnp/plugins/mgf-game-fixes.dll" "$FIX/mgf-game-fixes.dll" \
  && /usr/bin/grep -q 'NOTPROTON_MGF_GAME_FIX=1 ' "$fnvdf" && /usr/bin/grep -q 'NOTPROTON_MGF_FH5_SIGNIN_1551360=1 ' "$fnvdf" \
  && /usr/bin/grep -q 'NOTPROTON_ENV_D3DM_VENDOR_ID=4318 %command%' "$fnvdf" && fnclean && fnwv \
  && say ok "fh5 by the row: the DLL under its app id, the Game fix row beside the game's sign-in row, both switched on, the WebView2 values, and nothing in the game's folder, system32 or overrides" \
  || say FAIL "fh5 by the row: install ($(fnst) $(fnway), $(cat "$fnvdf" | tr '\n' ' '), $(tail -3 "$fn/plugin1.log" | tr '\n' ' '))"
fnp --install > "$fn/plugin2.log" 2>&1 && [ "$(fnst)" = installed ] && [ "$(fnway)" = plugin ] && fnclean \
  && [ "$(/usr/bin/grep -o 'NOTPROTON_MGF_GAME_FIX=1' "$fnvdf" | /usr/bin/grep -c .)" = 1 ] \
  && say ok "fh5 by the row: installing again with no way named keeps it there, the switches once" || say FAIL "fh5 by the row: reinstall ($(fnst) $(fnway))"
fnp --install --folder > "$fn/plugin3.log" 2>&1 && [ "$(fnst)" = installed ] && [ "$(fnway)" = folder ] \
  && cmp -s "$fngame/d3d12.dll" "$FIX/d3d12-fh5.dll" && cmp -s "$fnsys/ws2_32.dll" "$FIX/ws2_32-fh5.dll" && [ ! -e "$fnpdir" ] \
  && /usr/bin/grep -qx '\[NOTPROTON_MGF_FH5_SIGNIN_1551360\]' "$fnconf" && ! /usr/bin/grep -q 'shared rows' "$fnconf" \
  && ! /usr/bin/grep -q NOTPROTON_MGF_GAME_FIX "$fnvdf" && /usr/bin/grep -q 'NOTPROTON_MGF_FH5_SIGNIN_1551360=1 ' "$fnvdf" && fnwv \
  && say ok "fh5 by the row: into the prefix takes the row's way out first, and the game's sign-in row stays on" \
  || say FAIL "fh5 by the row: to the prefix ($(fnst) $(fnway), $(cat "$fnvdf" | tr '\n' ' '), $(tail -3 "$fn/plugin3.log" | tr '\n' ' '))"
fnp --install --plugin > "$fn/plugin4.log" 2>&1 && [ "$(fnst)" = installed ] && [ "$(fnway)" = plugin ] && fnclean && fnwv \
  && /usr/bin/grep -q 'NOTPROTON_MGF_GAME_FIX=1 ' "$fnvdf" \
  && say ok "fh5 by the row: by the row takes the proxy, its carrier, the network fix and the overrides out first" \
  || say FAIL "fh5 by the row: back to the row ($(fnst) $(fnway), $(tail -3 "$fn/plugin4.log" | tr '\n' ' '))"
cp "$FIX/d3d12-fh5.dll" "$fngame/d3d12.dll"
fnwhy="$(fnp --status 2>&1 >/dev/null)"
[ "$(fnst)" = half ] && case "$fnwhy" in *"both ways"*) true ;; *) false ;; esac \
  && fnp --install --plugin > "$fn/plugin5.log" 2>&1 && [ "$(fnst)" = installed ] && fnclean \
  && say ok "fh5 by the row: in place both ways reads half, and installing again keeps one" || say FAIL "fh5 by the row: both ways ($(fnst), $fnwhy)"
rm -f "$fnpdir/mgf-fh5-plugin.dll"
[ "$(fnst)" = half ] && fnp --install > "$fn/plugin6.log" 2>&1 && [ "$(fnst)" = installed ] && [ "$(fnway)" = plugin ] \
  && say ok "fh5 by the row: its DLL missing reads half, and installing again brings it" || say FAIL "fh5 by the row: missing DLL ($(fnst))"
fnp --restore > "$fn/plugin7.log" 2>&1 && [ "$(fnst)" = absent ] && [ ! -e "$fnnp/plugins/mgf-game-fixes" ] && [ ! -e "$fnconf" ] \
  && [ ! -e "$fnnp/plugins/mgf-shared.conf" ] && [ "$(cat "$fnvdf")" = "$fnvdf0" ] && fnclean && ! fnwv \
  && say ok "fh5 by the row: restore takes the DLL, both rows, their switches and the WebView2 values out, the launch options as they were" \
  || say FAIL "fh5 by the row: restore ($(fnst), $(cat "$fnvdf" | tr '\n' ' '), $(tail -3 "$fn/plugin7.log" | tr '\n' ' '))"
# Laid down ahead (notproton-game-fixes-ahead.sh, 2026-12-08): nothing goes into a prefix or the
# launch options. Once Steam has the game, its own status reads the same files as in place by the
# row, half until the WebView2 values are in the prefix: the fix's DLL writes them at the game's
# start where they are absent (fh5_signin_values), as plain strings, appended here as wineserver
# saves them into a fresh prefix. With them it reads installed, and a restore with no record of
# earlier values takes them out.
fnfresh() { printf 'WINE REGISTRY Version 2\n' > "$fnpfx/user.reg"; }
fndllvalues() { printf '\n[Software\\\\Wine\\\\AppDefaults\\\\msedgewebview2.exe] 1\n"Version"="win7"\n\n[Software\\\\Policies\\\\Microsoft\\\\Edge\\\\WebView2\\\\AdditionalBrowserArguments] 1\n"ForzaHorizon5.exe"="--disable-features=CalculateNativeWinOcclusion"\n' >> "$fnpfx/user.reg"; }
fnahead() { HOME="$fnhome" MGVF_NOTPROTON_VERSION=1.3.1 MGVF_STEAM_RUNNING=0 MGVF_FIX_AHEAD=1 MGVF_GAME_APPID=1551360 MGVF_BOTTLE="$fn/aheadpfx/pfx" \
  /bin/bash "$fnfix/install-fh5-fix.sh" "$fngame" "$@"; }
# The prefix as notproton-game-fixes-ahead.sh makes it: empty but for drive_c.
fnfresh; mkdir -p "$fn/aheadpfx/pfx/drive_c"
fnahead --install --plugin > "$fn/ahead.log" 2>&1
fnwhy="$(fnp --status 2>&1 >/dev/null)"
[ "$(tail -1 "$fn/ahead.log")" = installed ] && [ "$(fnahead --status 2>/dev/null | tail -1)" = installed ] && [ "$(fnway)" = plugin ] && [ "$(fnst)" = half ] \
  && case "$fnwhy" in *"WebView2 values"*"writes them at the game's next start"*) true ;; *) false ;; esac \
  && cmp -s "$fnpdir/mgf-fh5-plugin.dll" "$FIX/fh5-plugin.dll" && /usr/bin/grep -qx '\[NOTPROTON_MGF_FH5_SIGNIN_1551360\]' "$fnconf" \
  && /usr/bin/grep -qx '# shared rows: NOTPROTON_MGF_GAME_FIX' "$fnconf" && [ "$(cat "$fnvdf")" = "$fnvdf0" ] && [ "$(cd "$fn/aheadpfx" && find . | sort | tr '\n' ' ')" = ". ./pfx ./pfx/drive_c " ] && fnclean && ! fnwv \
  && say ok "fh5 ahead: laid down with nothing in a prefix or the launch options; once Steam has it, it reads by the row, half for the WebView2 values alone" \
  || say FAIL "fh5 ahead: ($(fnst) $(fnway), $fnwhy, $(tail -2 "$fn/ahead.log" | tr '\n' ' '))"
fndllvalues
[ "$(fnst)" = installed ] && fnp --restore > "$fn/ahead-restore.log" 2>&1 && [ "$(fnst)" = absent ] && ! fnwv \
  && ! /usr/bin/grep -q -e '"Version"=' -e '"ForzaHorizon5.exe"=' "$fnpfx/user.reg" && [ ! -e "$fnpfx/.mgf-fh5-signin" ] \
  && [ ! -e "$fnnp/plugins/mgf-game-fixes" ] && [ ! -e "$fnconf" ] && [ "$(cat "$fnvdf")" = "$fnvdf0" ] \
  && say ok "fh5 ahead: with the values the DLL writes at the start it reads installed, and a restore takes them out with no record of earlier ones" \
  || say FAIL "fh5 ahead: values from the DLL ($(fnst), $(tail -2 "$fn/ahead-restore.log" | tr '\n' ' '))"
# The game's own install by the row (the window, or the agent for a kept game after a new catalog)
# after the DLL wrote the values at a start: it records them as absent, not as the player's own, so
# its restore takes them out instead of putting them back.
fnfresh; fndllvalues
fnp --install --plugin > "$fn/ahead-install.log" 2>&1 && [ "$(fnst)" = installed ] && [ "$(fnway)" = plugin ] \
  && /usr/bin/grep -qx 'version-before=absent' "$fnpfx/.mgf-fh5-signin" && /usr/bin/grep -qx 'arguments-before=absent' "$fnpfx/.mgf-fh5-signin" \
  && fnp --restore > "$fn/ahead-restore2.log" 2>&1 && [ "$(fnst)" = absent ] && ! fnwv && [ ! -e "$fnpfx/.mgf-fh5-signin" ] \
  && [ "$(cat "$fnvdf")" = "$fnvdf0" ] && fnclean \
  && say ok "fh5 by the row: installed after the DLL wrote the WebView2 values, a restore leaves none of them" \
  || say FAIL "fh5 by the row: install after the DLL's values ($(fnst), $(cat "$fnpfx/.mgf-fh5-signin" 2>/dev/null | tr '\n' ' '), $(tail -2 "$fn/ahead-restore2.log" 2>/dev/null | tr '\n' ' '))"
# A value someone else set, with no record of an install: a restore leaves it.
fnfresh; printf '\n[Software\\\\Wine\\\\AppDefaults\\\\msedgewebview2.exe] 1\n"Version"="win10"\n' >> "$fnpfx/user.reg"
fnp --restore > /dev/null 2>&1 && /usr/bin/grep -q '"Version"="win10"' "$fnpfx/user.reg" \
  && say ok "fh5: a restore with no record leaves a WebView2 value that is not the fix's" || say FAIL "fh5: restore with someone else's value"
# One value the player's, the other the DLL's: each is recorded for what it is, so the restore puts
# the player's back and takes the DLL's out.
fnfresh; printf '\n[Software\\\\Wine\\\\AppDefaults\\\\msedgewebview2.exe] 1\n"Version"="win10"\n\n[Software\\\\Policies\\\\Microsoft\\\\Edge\\\\WebView2\\\\AdditionalBrowserArguments] 1\n"ForzaHorizon5.exe"="--disable-features=CalculateNativeWinOcclusion"\n' >> "$fnpfx/user.reg"
fnp --install --plugin > "$fn/mixed-install.log" 2>&1 && /usr/bin/grep -qx 'version-before=value:win10' "$fnpfx/.mgf-fh5-signin" \
  && /usr/bin/grep -qx 'arguments-before=absent' "$fnpfx/.mgf-fh5-signin" \
  && fnp --restore > "$fn/mixed-restore.log" 2>&1 && /usr/bin/grep -q '"Version"="win10"' "$fnpfx/user.reg" \
  && ! /usr/bin/grep -q 'CalculateNativeWinOcclusion' "$fnpfx/user.reg" && [ ! -e "$fnpfx/.mgf-fh5-signin" ] && [ "$(cat "$fnvdf")" = "$fnvdf0" ] && fnclean \
  && say ok "fh5 by the row: with the player's Version and the DLL's arguments, a restore puts back the one and takes out the other" \
  || say FAIL "fh5 by the row: mixed WebView2 values ($(cat "$fnpfx/.mgf-fh5-signin" 2>/dev/null | tr '\n' ' '), $(tail -2 "$fn/mixed-restore.log" 2>/dev/null | tr '\n' ' '))"
fnfresh
# The DLL the row loads carries the two values (wide strings, as the DLL hands them to ntdll); the
# proxy beside the game does not, its installer writes them.
fhwide() { /usr/bin/perl -e 'local $/; open my $f, "<:raw", $ARGV[0] or exit 1; my $d = <$f>; exit(index($d, join("", map { "$_\0" } split //, $ARGV[1])) >= 0 ? 0 : 1)' "$@"; }
fhwide "$FIX/fh5-plugin.dll" 'Software\Wine\AppDefaults\msedgewebview2.exe' && fhwide "$FIX/fh5-plugin.dll" 'Software\Policies\Microsoft\Edge\WebView2\AdditionalBrowserArguments' \
  && fhwide "$FIX/fh5-plugin.dll" '--disable-features=CalculateNativeWinOcclusion' && ! fhwide "$FIX/d3d12-fh5.dll" AdditionalBrowserArguments \
  && say ok "fh5: the row's DLL carries the WebView2 sign-in values, the proxy beside the game does not" || say FAIL "fh5: WebView2 values in the DLLs"
fnrun_with " patch"
! fnp --install --plugin > "$fn/plugin8.log" 2>&1 && /usr/bin/grep -q 'does not load a Windows DLL' "$fn/plugin8.log" && [ ! -e "$fnnp/plugins/mgf-game-fixes" ] \
  && [ "$(cat "$fnvdf")" = "$fnvdf0" ] && fnclean \
  && say ok "fh5 by the row: a NotProton that loads no Windows DLL from a row is not offered it, and asked for it changes nothing" \
  || say FAIL "fh5 by the row: no DLL rows ($(tail -2 "$fn/plugin8.log" | tr '\n' ' '))"

# FH6 uses its own profile of the shared D3D12 source. It deliberately has no
# FH5 network proxy or descriptor translation, but has the same reversible
# private-alias layout.
f6="$W/fh6"; f6home="$f6/home"; f6run="$f6/home/Library/Application Support/notproton/runners/crossover-27.0.0.41073-fex/CrossOver"; f6pfx="$f6/pfx"; f6game="$f6/game"
mkdir -p "$f6home" "$f6run/bin" \
  "$f6run/lib/apple_gptk/wine/x86_64-windows" "$f6run/lib/apple_gptk/wine/x86_64-unix" \
  "$f6run/lib/wine/x86_64-windows" "$f6run/lib/wine/x86_64-unix" \
  "$f6pfx/drive_c/windows/system32" "$f6game"
printf '#!/bin/sh\nexit 0\n' > "$f6run/bin/wine"; chmod +x "$f6run/bin/wine"
cp "$FIX/d3d12-fh5.dll" "$f6run/lib/apple_gptk/wine/x86_64-windows/d3d12.dll"
touch "$f6run/lib/apple_gptk/wine/x86_64-unix/d3d12.so"
printf 'WINE REGISTRY Version 2\n' > "$f6pfx/user.reg"
printf 'WINE REGISTRY Version 2\n' > "$f6pfx/system.reg"
printf 'fake executable\n' > "$f6game/forzahorizon6.exe"
printf 'original game d3d12\n' > "$f6game/d3d12.dll"
printf 'original prefix apd12\n' > "$f6pfx/drive_c/windows/system32/apd12.dll"
cp "$f6game/d3d12.dll" "$f6/orig-d3d12"
cp "$f6pfx/drive_c/windows/system32/apd12.dll" "$f6/orig-apd12"
# Exercise the exact installer on a fake executable, substituting only the fixture hash
# in a disposable copy. Production has no environment switch to bypass the build gate.
f6fix="$f6/fixes"; mkdir -p "$f6fix"
# np-prefix-build.sh: the runner Steam's tool names comes before notproton-build, which says the
# last launch's. NotProton 1.3.1 replaced its 41303 runner with 41428's and moved the games' tools,
# and FH6's prefix still said 27.0.0.41303-fex: the fix found no runner (2026-12-12).
nb="$W/npbuild"; nbh="$nb/home"; nbs="$nbh/Library/Application Support/Steam"
nbr="$nbh/Library/Application Support/notproton/runners"
mkdir -p "$nb/lib/steamapps/compatdata/2483190/pfx" "$nb/lib/steamapps/compatdata/42/pfx" "$nb/bottle/pfx" "$nbs/config" \
  "$nbs/compatibilitytools.d/notproton-fex-rosetta-41428" "$nbs/compatibilitytools.d/notproton-fex-41999" \
  "$nbr/crossover-27.0.0.41428-fex/CrossOver/bin"
printf '#!/bin/sh\n' > "$nbr/crossover-27.0.0.41428-fex/CrossOver/bin/wine"; chmod +x "$nbr/crossover-27.0.0.41428-fex/CrossOver/bin/wine"
printf '27.0.0.41428-fex\n' > "$nbs/compatibilitytools.d/notproton-fex-rosetta-41428/build"
printf 'rosetta\n' > "$nbs/compatibilitytools.d/notproton-fex-rosetta-41428/flavor"
printf '27.0.0.41999-fex\n' > "$nbs/compatibilitytools.d/notproton-fex-41999/build"
printf 'fex\n' > "$nbs/compatibilitytools.d/notproton-fex-41999/flavor"
for d in compatdata/2483190 compatdata/42; do printf '27.0.0.41303-fex\nCrossOver 2026 11 11-ARM64 - Rosetta\n' > "$nb/lib/steamapps/$d/notproton-build"; done
printf '27.0.0.41303-fex\nCrossOver 2026 11 11-ARM64 - Rosetta\n' > "$nb/bottle/notproton-build"
cat > "$nbs/config/config.vdf" <<'VDF'
"InstallConfigStore"
{
	"Software"
	{
		"Valve"
		{
			"Steam"
			{
				"CompatToolMapping"
				{
					"0"
					{
						"name"		"notproton-fex-41999"
						"config"		""
					}
					"2483190"
					{
						"name"		"notproton-fex-rosetta-41428"
						"config"		""
						"priority"		"250"
					}
				}
			}
		}
	}
}
VDF
npb() { HOME="$nbh" /bin/bash -c '. "$0/np-prefix-build.sh"; np_prefix_build "$1"' "$FIX" "$1" | tr '\n' '|'; }
[ "$(npb "$nb/lib/steamapps/compatdata/2483190/pfx")" = "27.0.0.41428-fex|notproton-fex-rosetta-41428 - Rosetta|" ] \
  && say ok "a prefix whose notproton-build names a runner NotProton removed: the runner of the tool Steam maps the game to" \
  || say FAIL "np_prefix_build did not take Steam's tool over a stale notproton-build: $(npb "$nb/lib/steamapps/compatdata/2483190/pfx")"
[ "$(npb "$nb/lib/steamapps/compatdata/42/pfx")" = "27.0.0.41303-fex|CrossOver 2026 11 11-ARM64 - Rosetta|" ] \
  && say ok "Steam's default tool, whose runner NotProton does not have: notproton-build's lines" \
  || say FAIL "np_prefix_build with the default tool's runner missing: $(npb "$nb/lib/steamapps/compatdata/42/pfx")"
[ "$(npb "$nb/bottle/pfx")" = "27.0.0.41303-fex|CrossOver 2026 11 11-ARM64 - Rosetta|" ] \
  && say ok "a folder outside compatdata is not asked about Steam's tools" \
  || say FAIL "np_prefix_build asked Steam about a folder outside compatdata: $(npb "$nb/bottle/pfx")"
rm -f "$nb/lib/steamapps/compatdata/42/notproton-build"
[ -z "$(npb "$nb/lib/steamapps/compatdata/42/pfx")" ] \
  && say ok "neither a tool with its runner nor notproton-build: np_prefix_build says nothing" \
  || say FAIL "np_prefix_build made a runner up: $(npb "$nb/lib/steamapps/compatdata/42/pfx")"
# The Forza installers' own lookup, with the runner's two lines written apart: piped into head -1,
# the second met a closed pipe, and the runner counted as not found (21 of 6000 tries, 2026-12-25).
nbrun="$nbh/Library/Application Support/notproton/runners/crossover-27.0.0.41428-fex/CrossOver"
nbslow() { # nbslow <installer>: what its find_runner prints
  /usr/bin/sed -n '/^find_runner() {/,/^}/p' "$FIX/$1" > "$nb/lookup.sh"
  HOME="$nbh" /bin/bash -c 'set -euo pipefail; unset MGVF_CX; PFX=/nonexistent
    np_prefix_build() { printf "27.0.0.41428-fex\n"; sleep 0.3; printf "a tool - Rosetta\n"; }
    . "$1"; find_runner' nbslow "$nb/lookup.sh" 2>/dev/null
}
for n in install-fh5-fix.sh install-fh5-netfix.sh install-fh6-fix.sh; do
  [ "$(nbslow "$n")" = "$nbrun" ] && say ok "$n: finds the runner when its two lines come apart" \
    || say FAIL "$n: the runner whose two lines come apart was not found"
done

for n in install-fh6-fix.sh fh6-runtime.sh fh6-launch-options.pl bottles.sh np-prefix-build.sh np-runner-copies.sh pe.pl d3d12-fh6.dll fh5-THIRD-PARTY-LICENCES.md notproton-rosetta-trap-boost.dylib fh6-signin.sh advapi32-fh6-26.3.0.39832.dll advapi32-fh6-27.0.0.41073.dll advapi32-fh6-27.0.0.41303.dll advapi32-fh6-27.0.0.41428.dll notproton-plugins.sh np-plugin-fh6.conf np-plugin-shared.conf mgf-engine.dylib steam-launch-options.pl game-fix-row.sh np-plugin-game-fix.conf mgf-game-fixes.dll fh6-plugin.dll; do cp "$FIX/$n" "$f6fix/$n"; done
# The prefix's own advapi32.dll stands for 41073's: that build's hash is the fake's. The
# runner's must stay as it is.
printf "CodeWeavers' advapi32\n" > "$f6pfx/drive_c/windows/system32/advapi32.dll"
printf "runner advapi32\n" > "$f6run/lib/wine/x86_64-windows/advapi32.dll"
sed -i '' "s/^    7c5e5f2f573e001eabfc39d252428dfcc79c773262b7d00b46301f53fb143dab)/    $(shasum -a 256 "$f6pfx/drive_c/windows/system32/advapi32.dll" | cut -d' ' -f1))/" "$f6fix/fh6-signin.sh"
# The separate launch-options tests exercise the running-Steam refusal. This fixture
# substitutes only process discovery so the real user's open Steam is irrelevant.
sed -i '' 's|/bin/ps -axo comm=|/usr/bin/true|' "$f6fix/fh6-launch-options.pl" "$f6fix/steam-launch-options.pl"
fixturesha="$(shasum -a 256 "$f6game/forzahorizon6.exe" | cut -d' ' -f1)"
sed -i '' "s/^GAME_SHA=.*/GAME_SHA=$fixturesha/" "$f6fix/fh6-runtime.sh"
f6modules="$f6/modules"; mkdir -p "$f6modules"
python3 "$FIX/../app/bundle-engine.py" "$FIX/../engine/modules" "$f6modules" >/dev/null
cp "$FIX/../engine/engine-modules.sh" "$f6modules/engine-modules.sh"
cp "$f6modules/engine-27.0.0.41073-x86_64-unix-ntdll.so" "$f6run/lib/wine/x86_64-unix/ntdll.so"
printf 'original runner PE\n' > "$f6run/lib/wine/x86_64-windows/ntdll.dll"
printf 'original prefix PE\n' > "$f6pfx/drive_c/windows/system32/ntdll.dll"
# FH6's own runner clone, as NotProton's Game Mode makes it.
f6clone="$f6home/Library/Application Support/notproton/launchers/2483190/runner"
mkdir -p "$(dirname "$f6clone")"; cp -R "$f6run" "$f6clone"
printf '27.0.0.41073-fex\n' > "$f6/notproton-build"
f6config="$f6home/Library/Application Support/Steam/userdata/1/config"; mkdir -p "$f6config"
printf '"UserLocalConfigStore" { "Software" { "Valve" { "Steam" { "apps" { "2483190" { "LaunchOptions" "PERSONAL=keep %%command%%" } } } } } }\n' > "$f6config/localconfig.vdf"
# MGVF_FH6_GPU_IDENTITY: the tests decide, not the Mac they run on (F6GPU=1 for the identity).
f6do() { HOME="$f6home" MGVF_MODULES="$f6modules" MGVF_CX="$f6run" MGVF_BOTTLE="$f6pfx" MGVF_FH6_GPU_IDENTITY="${F6GPU:-0}" /bin/bash "$f6fix/install-fh6-fix.sh" "$f6game" "$@"; }
f6st() { f6do --status 2>/dev/null | /usr/bin/grep -E '^(installed|absent|half)$' | tail -1; }
[ "$(f6st)" = absent ] && say ok "fh6 on a fake prefix: absent before" || say FAIL "fh6: absent before ($(f6st))"
# GAME_SHA lists every validated executable: the second one counts too, an unknown one is refused.
f6shas() { sed -i '' "s/^GAME_SHA=.*/GAME_SHA=\"$1\"/" "$f6fix/fh6-runtime.sh"; }
f6nr() { f6do --status 2>/dev/null | /usr/bin/grep -c '^norecipe$'; }
f6shas "63791d0b686186c23ade10a1ae02efd785045bd818cc89816f472cad9a69fcb9 $fixturesha"
if [ "$(f6st)" = absent ] && [ "$(f6nr)" = 0 ]; then
  f6shas "63791d0b686186c23ade10a1ae02efd785045bd818cc89816f472cad9a69fcb9 4d20b8b9fd162c59dffcb55e0525c2ee09e4483dd67240ab65b873bd5b7ed3fa"
  [ "$(f6nr)" = 1 ] && ! f6do --install > /dev/null 2>&1 && ! cmp -s "$f6game/d3d12.dll" "$FIX/d3d12-fh6.dll" \
    && say ok "fh6: any validated build is accepted, another one refused" || say FAIL "fh6: an unknown build ($(f6nr))"
else say FAIL "fh6: the second validated build ($(f6st), $(f6nr))"; fi
f6shas "$fixturesha"
f6do --install > "$f6/install.log" 2>&1 \
  && [ "$(f6st)" = installed ] \
  && cmp -s "$f6game/d3d12.dll" "$FIX/d3d12-fh6.dll" \
  && [ -f "$f6game/d3d12.dll.mgf-original" ] \
  && [ -f "$f6pfx/drive_c/windows/system32/apd12.dll.mgf-original" ] \
  && [ ! -e "$f6pfx/drive_c/windows/system32/ws2_32.dll.mgf-stock" ] \
  && cmp -s "$f6pfx/drive_c/windows/system32/advapi32.dll" "$FIX/advapi32-fh6-27.0.0.41073.dll" \
  && [ "$(cat "$f6pfx/drive_c/windows/system32/advapi32.dll.mgf-fh6-original")" = "CodeWeavers' advapi32" ] \
  && /usr/bin/grep -q '^"advapi32"="native,builtin"' "$f6pfx/user.reg" \
  && [ "$(cat "$f6run/lib/wine/x86_64-windows/advapi32.dll")" = "runner advapi32" ] \
  && [ "$(cat "$f6clone/lib/wine/x86_64-windows/advapi32.dll")" = "runner advapi32" ] \
  && [ ! -e "$f6game/advapi32.dll" ] \
  && say ok "fh6 on a fake prefix: source-built profile, private runner alias and sign-in fix in the prefix" \
  || say FAIL "fh6: install ($(f6st), $(tail -2 "$f6/install.log" | tr '\n' ' '))"
f6do --install > "$f6/reinstall.log" 2>&1 && [ "$(f6st)" = installed ] \
  && say ok "fh6 on a fake prefix: installing again is safe" || say FAIL "fh6: reinstall ($(f6st))"
f6do --restore > "$f6/restore.log" 2>&1 \
  && [ "$(f6st)" = absent ] \
  && cmp -s "$f6game/d3d12.dll" "$f6/orig-d3d12" \
  && cmp -s "$f6pfx/drive_c/windows/system32/apd12.dll" "$f6/orig-apd12" \
  && [ ! -e "$f6run/lib/wine/x86_64-windows/apd12.dll" ] \
  && [ ! -e "$f6run/lib/wine/x86_64-unix/apd12.so" ] \
  && [ "$(cat "$f6pfx/drive_c/windows/system32/advapi32.dll")" = "CodeWeavers' advapi32" ] \
  && [ ! -e "$f6pfx/drive_c/windows/system32/advapi32.dll.mgf-fh6-original" ] \
  && ! /usr/bin/grep -q '^"advapi32"=' "$f6pfx/user.reg" \
  && say ok "fh6 on a fake prefix: originals, runner and clone restored byte for byte" \
  || say FAIL "fh6: restore ($(f6st), $(tail -2 "$f6/restore.log" | tr '\n' ' '))"
# Another advapi32.dll in the prefix: the D3D12 fix goes in, the sign-in fix does not.
printf "another advapi32\n" > "$f6pfx/drive_c/windows/system32/advapi32.dll"
f6do --install > "$f6/other.log" 2>&1 && [ "$(f6st)" = installed ] \
  && [ "$(cat "$f6pfx/drive_c/windows/system32/advapi32.dll")" = "another advapi32" ] \
  && [ ! -e "$f6pfx/drive_c/windows/system32/advapi32.dll.mgf-fh6-original" ] \
  && ! /usr/bin/grep -q '^"advapi32"=' "$f6pfx/user.reg" \
  && /usr/bin/grep -q 'not one the Xbox sign-in fix was built for' "$f6/other.log" \
  && say ok "fh6 on a fake prefix: another prefix advapi32 gets no sign-in fix" \
  || say FAIL "fh6: other advapi32 ($(f6st), $(tail -2 "$f6/other.log" | tr '\n' ' '))"
f6do --restore > /dev/null 2>&1
# NotProton's Update or Repair copies its own ntdll.dll into the prefix again (#231): the kept
# original is then the same as the live file. The install goes on and puts the pair's back; a
# file that is neither stays, and the install says so; a restore with the two the same drops the copy.
f6sys="$f6pfx/drive_c/windows/system32"
f6do --install > /dev/null 2>&1
cp "$f6sys/ntdll.dll.mgf-fh6-original" "$f6sys/ntdll.dll"
f6do --install > "$f6/stale.log" 2>&1 && [ "$(f6st)" = installed ] \
  && cmp -s "$f6sys/ntdll.dll" "$f6modules/engine-27.0.0.41073-x86_64-windows-ntdll.dll" \
  && [ "$(cat "$f6sys/ntdll.dll.mgf-fh6-original")" = "original prefix PE" ] \
  && say ok "fh6 on a fake prefix: a kept ntdll.dll the same as the live one is NotProton's put back, and the install goes on" \
  || say FAIL "fh6: kept original equal to the live file ($(f6st), $(tail -2 "$f6/stale.log" | tr '\n' ' '))"
printf 'someone else\n' > "$f6sys/ntdll.dll"
! f6do --install > "$f6/foreign.log" 2>&1 \
  && /usr/bin/grep -q "system32/ntdll.dll changed outside MacGameFix; it stays" "$f6/foreign.log" \
  && [ "$(cat "$f6sys/ntdll.dll")" = "someone else" ] && [ "$(cat "$f6sys/ntdll.dll.mgf-fh6-original")" = "original prefix PE" ] \
  && say ok "fh6 on a fake prefix: an ntdll.dll changed by someone else stays, and the install says why it stopped" \
  || say FAIL "fh6: a foreign ntdll.dll ($(f6st), $(tail -2 "$f6/foreign.log" | tr '\n' ' '))"
cp "$f6sys/ntdll.dll.mgf-fh6-original" "$f6sys/ntdll.dll"
f6do --restore > "$f6/stale-restore.log" 2>&1 && [ "$(f6st)" = absent ] \
  && [ "$(cat "$f6sys/ntdll.dll")" = "original prefix PE" ] && [ ! -e "$f6sys/ntdll.dll.mgf-fh6-original" ] \
  && say ok "fh6 on a fake prefix: restoring with the kept ntdll.dll already in place drops the copy" \
  || say FAIL "fh6: restore with the original in place ($(f6st), $(tail -2 "$f6/stale-restore.log" | tr '\n' ' '))"
# Apple M5 and M4 Pro (#231, #245, #303): FHE21 at startup until D3DMetal shows the game an NVIDIA GPU. The
# install adds the three identity values, an install without them reads half, a value the player
# set is kept, and a restore gives back the player's launch options as they were.
f6opts() { /usr/bin/perl -ne 'if (/"LaunchOptions" "((?:\\.|[^"\\])*)"/) { ($o = $1) =~ s/\\(.)/$1/g; print "$o\n" }' "$f6config/localconfig.vdf"; }
f6gpu_before="$(f6opts)"
f6do --install > /dev/null 2>&1
F6GPU=1 f6st | /usr/bin/grep -qx half \
  && F6GPU=1 f6do --install > "$f6/gpu.log" 2>&1 && [ "$(F6GPU=1 f6st)" = installed ] \
  && f6opts | /usr/bin/grep -q 'NOTPROTON_ENV_D3DM_DEVICE_DESCRIPTION="NVIDIA GeForce RTX 4070" NOTPROTON_ENV_D3DM_DEVICE_ID=10118 NOTPROTON_ENV_D3DM_VENDOR_ID=4318 .*PERSONAL=keep %command%$' \
  && [ "$(f6st)" = installed ] \
  && say ok "fh6 GPU identity: the install adds the NVIDIA identity to the launch options, and reads half without it" \
  || say FAIL "fh6: GPU identity ($(F6GPU=1 f6st), $(f6opts), $(tail -2 "$f6/gpu.log" | tr '\n' ' '))"
f6do --restore > /dev/null 2>&1
[ "$(f6opts)" = "$f6gpu_before" ] && say ok "fh6 GPU identity: a restore gives back the launch options as they were" || say FAIL "fh6: GPU identity restore ($(f6opts))"
f6gpu_vdf="$(cat "$f6config/localconfig.vdf")"
printf '"UserLocalConfigStore" { "Software" { "Valve" { "Steam" { "apps" { "2483190" { "LaunchOptions" "NOTPROTON_ENV_D3DM_VENDOR_ID=4098 PERSONAL=keep %%command%%" } } } } } }\n' > "$f6config/localconfig.vdf"
F6GPU=1 f6do --install > "$f6/gpu-own.log" 2>&1 && [ "$(F6GPU=1 f6st)" = installed ] \
  && f6opts | /usr/bin/grep -q 'NOTPROTON_ENV_D3DM_VENDOR_ID=4098 PERSONAL=keep %command%$' && [ "$(f6opts | /usr/bin/grep -o 'D3DM_VENDOR_ID' | wc -l | tr -d ' ')" = 1 ] \
  && say ok "fh6 GPU identity: a GPU vendor the player set stays, and the rest is added" \
  || say FAIL "fh6: GPU identity with the player's own vendor ($(F6GPU=1 f6st), $(f6opts))"
F6GPU=1 f6do --restore > /dev/null 2>&1
printf '%s\n' "$f6gpu_vdf" > "$f6config/localconfig.vdf"
# A kept "original" that is the fix's own DLL, beside the same DLL in place (seen on a real
# FH6 folder, where the game ships no d3d12.dll): installed, the copy dropped; restored, no
# d3d12.dll is left. The fixture's own d3d12.dll goes back afterwards.
cp "$FIX/d3d12-fh6.dll" "$f6game/d3d12.dll"; cp "$FIX/d3d12-fh6.dll" "$f6game/d3d12.dll.mgf-original"
f6do --install > "$f6/keptproxy.log" 2>&1 && [ "$(f6st)" = installed ] \
  && cmp -s "$f6game/d3d12.dll" "$FIX/d3d12-fh6.dll" && [ ! -e "$f6game/d3d12.dll.mgf-original" ] \
  && /usr/bin/grep -q "was this fix's own DLL, not an original" "$f6/keptproxy.log" \
  && f6do --restore > /dev/null 2>&1 && [ "$(f6st)" = absent ] && [ ! -e "$f6game/d3d12.dll" ] \
  && say ok "fh6 on a fake prefix: a kept copy of its own DLL is no original: dropped at install, nothing left at restore" \
  || say FAIL "fh6: kept copy of its own DLL ($(f6st), $(tail -2 "$f6/keptproxy.log" | tr '\n' ' '))"
cp "$f6/orig-d3d12" "$f6game/d3d12.dll"
# NotProton's copy of the runner for a runner variant (np-runner-copies.sh): with Audio at any
# output rate every game on a 41428 tool runs from one, made once from the runner. The carrier
# goes into it with the runner's, and comes out with it.
f6copy="${f6run%/CrossOver}+mgf-audio-rate@0123456789ab/CrossOver"
cp -R "${f6run%/CrossOver}" "${f6copy%/CrossOver}"
f6cw="$f6copy/lib/wine/x86_64-windows"; f6cu="$f6copy/lib/wine/x86_64-unix"
f6do --install > "$f6/copy.log" 2>&1 && [ "$(f6st)" = installed ] \
  && cmp -s "$f6cw/apd12.dll" "$f6run/lib/wine/x86_64-windows/apd12.dll" && [ "$(readlink "$f6cu/apd12.so")" = "$(readlink "$f6run/lib/wine/x86_64-unix/apd12.so")" ] \
  && say ok "fh6 on a fake prefix: NotProton's copy of the runner for a variant gets the carrier too" \
  || say FAIL "fh6: the runner's copy ($(f6st), $(tail -2 "$f6/copy.log" | tr '\n' ' '))"
rm -f "$f6cu/apd12.so"
[ "$(f6st)" = half ] && f6do --install > /dev/null 2>&1 && [ "$(f6st)" = installed ] && [ -L "$f6cu/apd12.so" ] \
  && say ok "fh6 on a fake prefix: a copy without it reads half, and installing again puts it back" || say FAIL "fh6: a copy missing its link ($(f6st))"
f6do --restore > "$f6/copy-restore.log" 2>&1 && [ "$(f6st)" = absent ] && [ ! -e "$f6cw/apd12.dll" ] && [ ! -L "$f6cu/apd12.so" ] \
  && say ok "fh6 on a fake prefix: restored, it comes out of the copy with the runner's" || say FAIL "fh6: restore of the copy ($(f6st), $(tail -2 "$f6/copy-restore.log" | tr '\n' ' '))"
printf 'another file\n' > "$f6cw/apd12.dll"
! f6do --install > "$f6/copy-other.log" 2>&1 && /usr/bin/grep -q "apd12.dll is a different file. Nothing was changed." "$f6/copy-other.log" \
  && [ "$(f6st)" = absent ] && [ ! -e "$f6run/lib/wine/x86_64-windows/apd12.dll" ] && [ "$(cat "$f6cw/apd12.dll")" = "another file" ] \
  && say ok "fh6 on a fake prefix: a copy with another apd12.dll stops the install before anything changes" || say FAIL "fh6: a copy with another file ($(f6st), $(tail -2 "$f6/copy-other.log" | tr '\n' ' '))"
rm -rf "${f6copy%/CrossOver}"
# NotProton 1.3.3's copy for a game (launchers/<app id>/runner) links every lib/wine folder but
# <arch>-unix to the runner's, so its x86_64-windows is the runner's own. Restoring FH6 while FH5
# still owns the carrier leaves the runner's apd12.dll in place.
f6clw="$f6clone/lib/wine/x86_64-windows"; f6rw="$f6run/lib/wine/x86_64-windows"
mv "$f6clw" "$f6/clone-x86_64-windows"; ln -s "$f6rw" "$f6clw"
f6do --install > "$f6/linked.log" 2>&1 && [ "$(f6st)" = installed ] && printf 'owner=/another/prefix\n' > "$f6rw/.mgf-fh5-d3d12-owners" \
  && f6do --restore > "$f6/linked-restore.log" 2>&1 && [ -f "$f6rw/apd12.dll" ] && [ -L "$f6run/lib/wine/x86_64-unix/apd12.so" ] \
  && say ok "fh6 on a fake prefix: a game copy that links the runner's folder keeps the carrier FH5 still owns" \
  || say FAIL "fh6: a linked game copy ($(f6st), $([ -f "$f6rw/apd12.dll" ] && echo kept || echo deleted), $(tail -2 "$f6/linked-restore.log" | tr '\n' ' '))"
rm -f "$f6rw/.mgf-fh5-d3d12-owners" "$f6rw/apd12.dll" "$f6run/lib/wine/x86_64-unix/apd12.so" "$f6clw"; mv "$f6/clone-x86_64-windows" "$f6clw"
[ "$(f6st)" = absent ] && say ok "fh6 on a fake prefix: once FH5 lets the carrier go too, nothing of the fix is left" || say FAIL "fh6: after the linked copy ($(f6st))"

# The priority plugin: an earlier MacGameFix build is replaced by the one beside the installer,
# a user's own is kept. The fixture's "earlier build" is a fake whose hash stands for 28315251.
f6pl="$f6home/Library/Application Support/notproton/plugins"; mkdir -p "$f6pl"
printf 'earlier MacGameFix plugin\n' > "$f6pl/notproton-rosetta-trap-boost.dylib"; printf '[x]\n' > "$f6pl/rosetta-trap-boost.conf"
sed -i '' "s/28315251485196c816b3579c90a8e9fa81a4bb7b9b61d87c4269c8972c9f4197/$(shasum -a 256 "$f6pl/notproton-rosetta-trap-boost.dylib" | cut -d' ' -f1)/" "$f6fix/fh6-runtime.sh"
f6do --install > "$f6/plugin.log" 2>&1 && cmp -s "$f6pl/notproton-rosetta-trap-boost.dylib" "$FIX/notproton-rosetta-trap-boost.dylib" \
  && [ "$(cat "$f6pl/rosetta-trap-boost.conf")" = "[x]" ] \
  && say ok "fh6 on a fake prefix: an earlier MacGameFix priority plugin is updated" \
  || say FAIL "fh6: plugin update ($(tail -2 "$f6/plugin.log" | tr '\n' ' '))"
f6do --restore > /dev/null 2>&1
printf 'my own plugin\n' > "$f6pl/notproton-rosetta-trap-boost.dylib"
f6do --install > "$f6/plugin2.log" 2>&1 && [ "$(cat "$f6pl/notproton-rosetta-trap-boost.dylib")" = "my own plugin" ] \
  && say ok "fh6 on a fake prefix: a user's own priority plugin is kept" \
  || say FAIL "fh6: own plugin ($(tail -2 "$f6/plugin2.log" | tr '\n' ' '))"
# The priority plugin's descriptor names Forza Horizon 6 as the game it improves only for a
# NotProton that reads the field; the installer's own descriptor follows what NotProton reads,
# and one that is not its own stays.
f6boost="$f6pl/rosetta-trap-boost.conf"; f6ct="$f6home/Library/Application Support/Steam/compatibilitytools.d/notproton-a"
f6boost0="$(printf '%s\n' '[NOTPROTON_ROSETTA_TRAP_BOOST]' 'label = Rosetta exception priority' 'description = The game hitches (similar to stuttering, but worse).' \
  'section = dev' 'on = 1' 'inject = 1' 'requires = Library/Application Support/notproton/plugins/notproton-rosetta-trap-boost.dylib')"
rm -f "$f6boost"
f6do --install > /dev/null 2>&1 && [ "$(cat "$f6boost")" = "$f6boost0" ] \
  && say ok "fh6 on a fake prefix: with no NotProton that reads improves, the priority plugin's descriptor is as before the field" \
  || say FAIL "fh6: descriptor without improves ($(cat "$f6boost" | tr '\n' '|'))"
mkdir -p "$f6ct"; printf '      split("label description section on off depends requires inject env tools type choice default apps patch improves needed_for", f, " ")\n' > "$f6ct/run"
f6do --install > /dev/null 2>&1 && /usr/bin/grep -qx "improves = 2483190 The game hitches because Rosetta cannot handle the game's exceptions fast enough." "$f6boost" \
  && [ "$(/usr/bin/grep -v '^improves = ' "$f6boost")" = "$f6boost0" ] \
  && say ok "fh6 on a fake prefix: a NotProton that reads improves is told the priority plugin is for this game" \
  || say FAIL "fh6: descriptor with improves ($(cat "$f6boost" | tr '\n' '|'))"
printf '      split("label description section on off depends requires inject env tools type choice default apps patch", f, " ")\n' > "$f6ct/run"
f6do --install > /dev/null 2>&1 && [ "$(cat "$f6boost")" = "$f6boost0" ] \
  && say ok "fh6 on a fake prefix: a NotProton that no longer reads improves gets the descriptor without it" \
  || say FAIL "fh6: descriptor back without improves ($(cat "$f6boost" | tr '\n' '|'))"
printf '      split("label description section on off depends requires inject env tools type choice default apps patch improves needed_for", f, " ")\n' > "$f6ct/run"
printf '[x]\n' > "$f6boost"
f6do --install > /dev/null 2>&1 && [ "$(cat "$f6boost")" = "[x]" ] \
  && say ok "fh6 on a fake prefix: a descriptor that is not the installer's own is not given the line" \
  || say FAIL "fh6: a user's descriptor ($(cat "$f6boost" | tr '\n' '|'))"
rm -rf "$f6home/Library/Application Support/Steam/compatibilitytools.d"; printf 'my own plugin\n' > "$f6pl/notproton-rosetta-trap-boost.dylib"
# FH6's runner clone holding an earlier ntdll.so, as new Wine modules in the runner leave it.
# While the clone is the runner's current copy it is looked at: the fix reads half and an
# install refuses what it did not put there. Once NotProton is going to make the clone again
# (its .stamp no longer says what the runner's lib/wine looks like) it is not looked at.
f6cso="$f6clone/lib/wine/x86_64-unix/ntdll.so"
cp "$f6cso" "$f6/clone-ntdll.so"; printf 'stock\n' > "$f6cso.mgf-fh6-original"; printf 'an earlier build\n' > "$f6cso"
[ "$(f6st)" = half ] && ! f6do --install > "$f6/clone1.log" 2>&1 && /usr/bin/grep -q 'changed outside MacGameFix' "$f6/clone1.log" \
  && say ok "fh6 runner clone: an earlier ntdll.so in a clone with no stamp reads half and is not replaced" \
  || say FAIL "fh6 clone: no stamp ($(f6st), $(tail -1 "$f6/clone1.log"))"
printf '%s/lib/wine 1 1.000000000\n' "$f6run" > "$f6clone/.stamp"
[ "$(f6st)" = installed ] && f6do --install > "$f6/clone2.log" 2>&1 && [ "$(f6st)" = installed ] \
  && [ "$(cat "$f6cso")" = "an earlier build" ] \
  && say ok "fh6 runner clone: one NotProton will make again is not looked at: installed, and an install goes through" \
  || say FAIL "fh6 clone: stale stamp ($(f6st), $(tail -1 "$f6/clone2.log"))"
stat -f '%N %i %Fm' "$f6run/lib/wine" "$f6run/lib/wine"/* > "$f6clone/.stamp"
[ "$(f6st)" = half ] \
  && say ok "fh6 runner clone: one whose stamp is the runner's is looked at" \
  || say FAIL "fh6 clone: current stamp ($(f6st))"
printf '/another/runner/lib/wine 1 1.000000000\n' > "$f6clone/.stamp"
[ "$(f6st)" = half ] \
  && say ok "fh6 runner clone: a stamp about another runner changes nothing" \
  || say FAIL "fh6 clone: another runner's stamp ($(f6st))"
rm -f "$f6clone/.stamp" "$f6cso.mgf-fh6-original"; cp "$f6/clone-ntdll.so" "$f6cso"
f6do --restore > /dev/null 2>&1

# 41303 with engine patch 0025: the chain's switches are in ntdll.dll, so the launch options
# need only the plugin's, and the build shipped before it (6664770a) counts as MacGameFix's own
# when an update replaces it. The real DLLs: the new one from the modules, the old from git.
f6n="$W/fh6-41303"; mkdir -p "$f6n/m"
cp "$FIX/../engine/modules/27.0.0.41303/x86_64-windows/ntdll.dll" "$f6n/m/engine-27.0.0.41303-x86_64-windows-ntdll.dll"
git -C "$FIX/.." show 6373a11:engine/modules/27.0.0.41303/x86_64-windows/ntdll.dll > "$f6n/old.dll" 2>/dev/null
git -C "$FIX/.." show 5e74061:engine/modules/27.0.0.41303/x86_64-windows/ntdll.dll > "$f6n/0025.dll" 2>/dev/null
# The modules built again (0038 to 0041) are other files with the same ntdll.dll source: the one
# shipped before them (fe379ae0, #117) is replaced like the others, and the chain still reads as in the DLL.
git -C "$FIX/.." show 545bc09:engine/modules/27.0.0.41303/x86_64-windows/ntdll.dll > "$f6n/2xko.dll" 2>/dev/null
printf 'not ours\n' > "$f6n/other.dll"
git -C "$FIX/.." show 545bc09:engine/modules/27.0.0.41073/x86_64-windows/ntdll.dll > "$f6n/41073-before-0044.dll" 2>/dev/null
f6n_run() {
  HERE="$f6n" MGVF_MODULES="$f6n/m" RUNNER="$1" /bin/bash -c '. "$0"; '"$2" "$FIX/fh6-runtime.sh"
}
if [ "$(shasum -a 256 "$f6n/old.dll" | cut -c1-8)" != 6664770a ]; then
  say ok "fh6 on 41303: skipped, the shipped 6664770a is not in this checkout's history"
elif [ "$(f6n_run /x/runners/crossover-27.0.0.41303-fex/CrossOver fh6_chain_in_ntdll)" = 1 ] \
  && [ "$(f6n_run /x/runners/crossover-27.0.0.41073-fex/CrossOver fh6_chain_in_ntdll)" = 0 ] \
  && f6n_run /x/runners/crossover-27.0.0.41303-fex/CrossOver "fh6_pe_known '$f6n/old.dll'" \
  && f6n_run /x/runners/crossover-27.0.0.41303-fex/CrossOver "fh6_pe_known '$f6n/0025.dll'" \
  && { [ "$(shasum -a 256 "$f6n/2xko.dll" | cut -c1-8)" != fe379ae0 ] || cmp -s "$f6n/2xko.dll" "$f6n/m/engine-27.0.0.41303-x86_64-windows-ntdll.dll" \
       || f6n_run /x/runners/crossover-27.0.0.41303-fex/CrossOver "fh6_pe_known '$f6n/2xko.dll'"; } \
  && ! f6n_run /x/runners/crossover-27.0.0.41303-fex/CrossOver "fh6_pe_ok '$f6n/0025.dll'" \
  && ! f6n_run /x/runners/crossover-27.0.0.41303-fex/CrossOver "fh6_pe_ok '$f6n/old.dll'" \
  && ! f6n_run /x/runners/crossover-27.0.0.41303-fex/CrossOver "fh6_pe_known '$f6n/other.dll'" \
  && ! f6n_run /x/runners/crossover-27.0.0.41073-fex/CrossOver "fh6_pe_known '$f6n/old.dll'" \
  && f6n_run /x/runners/crossover-27.0.0.41073-fex/CrossOver "fh6_pe_known '$f6n/41073-before-0044.dll'" \
  && ! f6n_run /x/runners/crossover-27.0.0.41303-fex/CrossOver "fh6_pe_known '$f6n/41073-before-0044.dll'"; then
  say ok "fh6 on 41303: the modules' ntdll drops the chain variables, and the builds before it are updated, not refused"
else
  say FAIL "fh6 on 41303: chain-in-ntdll detection or the previous build's acceptance"
fi
# 41303: the game's runner copy loses an ntdll.so of ours an earlier install put in, the kept one back,
# or, with none kept, the runner's own; one that is not ours stays. The fix asks for none.
f6u="$W/fh6-unix"; mkdir -p "$f6u/clone" "$f6u/runner"
printf 'ours\n' > "$f6n/m/engine-27.0.0.41303-x86_64-unix-ntdll.so"
cp "$f6n/m/engine-27.0.0.41303-x86_64-unix-ntdll.so" "$f6u/clone/ntdll.so"; printf 'kept\n' > "$f6u/clone/ntdll.so.mgf-fh6-original"
printf 'runner own\n' > "$f6u/runner/ntdll.so"
cp "$f6n/m/engine-27.0.0.41303-x86_64-unix-ntdll.so" "$f6u/clone/second.so"
printf 'someone else\n' > "$f6u/clone/other.so"
f6u_run() { f6n_run /x/runners/crossover-27.0.0.41303-fex/CrossOver "$1"; }
if [ "$(f6u_run 'echo $FH6_OWN_UNIX')" = 0 ] \
   && f6u_run "fh6_unix_out '$f6u/clone/ntdll.so' '$f6u/runner/ntdll.so'" && [ "$(cat "$f6u/clone/ntdll.so")" = kept ] && [ ! -e "$f6u/clone/ntdll.so.mgf-fh6-original" ] \
   && f6u_run "fh6_unix_out '$f6u/clone/second.so' '$f6u/runner/ntdll.so'" && [ "$(cat "$f6u/clone/second.so")" = "runner own" ] \
   && f6u_run "fh6_unix_out '$f6u/clone/other.so' '$f6u/runner/ntdll.so'" && [ "$(cat "$f6u/clone/other.so")" = "someone else" ] \
   && [ "$(f6n_run /x/runners/crossover-27.0.0.41073-fex/CrossOver 'echo $FH6_OWN_UNIX')" = 1 ]; then
  say ok "fh6 on 41303: an ntdll.so of ours in the game's runner copy goes, the kept or the runner's own back; 41073 keeps its pair"
else
  say FAIL "fh6 on 41303: the runner copy's ntdll.so ($(cat "$f6u/clone/ntdll.so" "$f6u/clone/second.so" "$f6u/clone/other.so" 2>&1 | tr '\n' ' '))"
fi

# 41303 on Rosetta, with NotProton's plugin host: FH6 also takes the shared "Engine fixes" row
# (0021 and 0026 from mgf-engine.dylib), its switch going into the launch options after FH6's
# own variables, and out again before them. On 41073 (above) the row is not part of the fix.
[ ! -e "$f6home/Library/Application Support/notproton/plugins/mgf-2483190.uses" ] \
  && say ok "fh6 on 41073: no Engine fixes row" || say FAIL "fh6 on 41073: a row was written"
f6r="$W/fh6-rows"; f6rhome="$f6r/home"; f6rnp="$f6rhome/Library/Application Support/notproton"; f6rplug="$f6rnp/plugins"
f6rrun="$f6rnp/runners/crossover-27.0.0.41303-fex/CrossOver"; f6rpfx="$f6r/pfx"; f6rfix="$f6r/fixes"
mkdir -p "$f6rrun" "$f6rfix" "$f6r/game"
cp -R "$f6run/" "$f6rrun/"; cp -R "$f6pfx" "$f6rpfx"; cp "$f6game/forzahorizon6.exe" "$f6r/game/"
# On 41303 the runner's ntdll.so is CodeWeavers' (the Wine modules leave it): FH6's part comes from the row.
printf "CodeWeavers' x86_64-unix/ntdll.so wine-11.21\n" > "$f6rrun/lib/wine/x86_64-unix/ntdll.so"
# Its FEX side too, which FH6 has no use for: the install puts none of the improvement's modules there.
mkdir -p "$f6rrun/lib/wine/aarch64-unix" "$f6rrun/lib/wine/aarch64-windows"
printf "CodeWeavers' aarch64-unix/ntdll.so wine-11.21\n" > "$f6rrun/lib/wine/aarch64-unix/ntdll.so"
echo host > "$f6rnp/plugin-host.dylib"
printf '27.0.0.41303-fex\nCrossOver 2026 11 11-ARM64 - Rosetta\n' > "$f6r/notproton-build"
for n in install-fh6-fix.sh fh6-runtime.sh fh6-launch-options.pl bottles.sh np-prefix-build.sh np-runner-copies.sh pe.pl d3d12-fh6.dll fh5-THIRD-PARTY-LICENCES.md notproton-rosetta-trap-boost.dylib fh6-signin.sh advapi32-fh6-26.3.0.39832.dll advapi32-fh6-27.0.0.41073.dll advapi32-fh6-27.0.0.41303.dll advapi32-fh6-27.0.0.41428.dll notproton-plugins.sh np-plugin-fh6.conf np-plugin-shared.conf mgf-engine.dylib steam-launch-options.pl game-fix-row.sh np-plugin-game-fix.conf mgf-game-fixes.dll fh6-plugin.dll; do cp "$FIX/$n" "$f6rfix/$n"; done
# The prefix's advapi32.dll stands for 41303's here.
sed -i '' "s/^    8790c1b25ce4805c6f5fe1f5f103ea51c9439869c04297763652f2970b94febc)/    $(shasum -a 256 "$f6rpfx/drive_c/windows/system32/advapi32.dll" | cut -d' ' -f1))/" "$f6rfix/fh6-signin.sh"
sed -i '' 's|/bin/ps -axo comm=|/usr/bin/true|' "$f6rfix/fh6-launch-options.pl" "$f6rfix/steam-launch-options.pl"
sed -i '' "s/^GAME_SHA=.*/GAME_SHA=$fixturesha/" "$f6rfix/fh6-runtime.sh"
f6rconfig="$f6rhome/Library/Application Support/Steam/userdata/1/config"; mkdir -p "$f6rconfig"
printf '"UserLocalConfigStore" { "Software" { "Valve" { "Steam" { "apps" { "2483190" { "LaunchOptions" "PERSONAL=keep %%command%%" } } } } } }\n' > "$f6rconfig/localconfig.vdf"
f6rdo() { HOME="$f6rhome" MGVF_MODULES="$f6modules" MGVF_CX="$f6rrun" MGVF_BOTTLE="$f6rpfx" MGVF_NOTPROTON_VERSION=1.3.1 MGVF_STEAM_RUNNING=0 MGVF_FH6_GPU_IDENTITY="${F6GPU:-0}" /bin/bash "$f6rfix/install-fh6-fix.sh" "$f6r/game" "$@"; }
f6rst() { f6rdo --status 2>/dev/null | /usr/bin/grep -E '^(installed|absent|half)$' | tail -1; }
f6ropts() { /usr/bin/perl -ne 'print "$1\n" if /"LaunchOptions" "([^"]*)"/' "$f6rconfig/localconfig.vdf"; }
[ "$(f6rst)" = absent ] && say ok "fh6 on 41303 with the plugin host: absent before" || say FAIL "fh6 rows: absent before ($(f6rst))"
f6rdo --install > "$f6r/install.log" 2>&1 && [ "$(f6rst)" = installed ] \
  && cmp -s "$f6rplug/mgf-engine.dylib" "$FIX/mgf-engine.dylib" \
  && [ -f "$f6rplug/mgf-2483190.uses" ] && /usr/bin/grep -q '^# shared rows: NOTPROTON_MGF_ENGINE NOTPROTON_ENV_MGF_FH6_ROSETTA_PACER$' "$f6rplug/mgf-2483190.uses" \
  && [ "$(/usr/bin/grep -c '^\[' "$f6rplug/mgf-shared.conf")" = 2 ] && /usr/bin/grep -qxF '[NOTPROTON_ENV_MGF_FH6_ROSETTA_PACER]' "$f6rplug/mgf-shared.conf" \
  && ! /usr/bin/grep -q PIPELINE_CACHE "$f6rplug/mgf-shared.conf" && [ ! -e "$f6rplug/notproton-rosetta-pipeline-cache.dylib" ] \
  && /usr/bin/grep -q '^\[NOTPROTON_MGF_ENGINE\]$' "$f6rplug/mgf-shared.conf" \
  && /usr/bin/grep -qxF '[NOTPROTON_MGF_ENGINE]' "$f6rplug/mgf-shared.conf" \
  && [ "$(/usr/bin/grep -c '^apps' "$f6rplug/mgf-shared.conf")" = 1 ] && [ "$(tail -1 "$f6rplug/mgf-shared.conf")" = "apps = 2483190" ] \
  && f6ropts | /usr/bin/grep -q '^NOTPROTON_MGF_ENGINE=1 .*NOTPROTON_ROSETTA_TRAP_BOOST=1 .*PERSONAL=keep %command%$' && ! f6ropts | /usr/bin/grep -q PIPELINE_CACHE && ! f6ropts | /usr/bin/grep -q ROSETTA_PACER \
  && [ "$(cat "$f6rhome/Library/Application Support/MacGameFix/notproton-plugins.wanted")" = "NOTPROTON_MGF_PIPELINE_CACHE 2483190" ] \
  && say ok "fh6 on 41303 with the plugin host: the shared Engine fixes row, its library and its switch go in with the fix, the pacer's choice row for this game alone, and the Pipeline cache plugin asked of the app" \
  || say FAIL "fh6 rows: install ($(f6rst), $(f6ropts), $(tail -3 "$f6r/install.log" | tr '\n' ' '))"
# A pipeline cache row someone wrote by hand for the same library under the old key (as on the Mac
# this was made on, plugins/rosetta-pipeline-cache.conf), and MacGameFix's Pipeline cache plugin beside
# it: the game's install leaves both files and the library alone and writes no cache row of its own.
printf '%s\n' '[NOTPROTON_ROSETTA_PIPELINE_CACHE]' 'label = by hand' 'section = dev' 'inject = 1' "requires = $f6rplug/notproton-rosetta-pipeline-cache.dylib" > "$f6rplug/rosetta-pipeline-cache.conf"
printf '%s\n' '[NOTPROTON_MGF_PIPELINE_CACHE]' 'label = Pipeline cache' 'inject = 1' 'tools = notproton-fex-rosetta*' 'tools = notproton-preview*' \
  'requires = Library/Application Support/notproton/plugins/notproton-rosetta-pipeline-cache.dylib' > "$f6rplug/mgf-pipeline-cache.conf"
printf 'a build by hand' > "$f6rplug/notproton-rosetta-pipeline-cache.dylib"
f6pc() { cat "$f6rplug/rosetta-pipeline-cache.conf" "$f6rplug/mgf-pipeline-cache.conf" "$f6rplug/notproton-rosetta-pipeline-cache.dylib"; }
f6pc0="$(f6pc)"
f6rdo --install > "$f6r/install.cache.log" 2>&1 && [ "$(f6rst)" = installed ] && [ "$(f6pc)" = "$f6pc0" ] && ! /usr/bin/grep -q PIPELINE_CACHE "$f6rplug/mgf-shared.conf" \
  && ! f6ropts | /usr/bin/grep -q PIPELINE_CACHE \
  && say ok "fh6 on 41303 with the plugin host: beside a cache row by hand and the Pipeline cache plugin, the install leaves both and their library, and adds no cache row" \
  || say FAIL "fh6 rows: beside cache rows ($(f6rst), $(f6ropts), $(tail -3 "$f6r/install.cache.log" | tr '\n' ' '))"
rm -f "$f6rplug/rosetta-pipeline-cache.conf" "$f6rplug/mgf-pipeline-cache.conf" "$f6rplug/notproton-rosetta-pipeline-cache.dylib"
[ "$(cat "$f6rrun/lib/wine/aarch64-unix/ntdll.so")" = "CodeWeavers' aarch64-unix/ntdll.so wine-11.21" ] \
  && [ -z "$(ls -A "$f6rrun/lib/wine/aarch64-windows")" ] \
  && say ok "fh6 on 41303: nothing of the Rosetta improvement goes into the runner, on the FEX side either" \
  || say FAIL "fh6 on 41303: the improvement went into the runner ($(ls "$f6rrun/lib/wine/aarch64-windows" | tr '\n' ' '))"
rm -f "$f6rplug/mgf-shared.conf"
f6rwhy="$(f6rdo --status 2>&1)"
[ "$(f6rst)" = half ] && case "$f6rwhy" in *"Engine fixes row"*) true ;; *) false ;; esac \
  && say ok "fh6 on 41303: the shared row missing reads half, and says so" || say FAIL "fh6 rows: missing row ($(f6rst))"
f6rdo --install > "$f6r/install2.log" 2>&1 && [ "$(f6rst)" = installed ] \
  && [ "$(f6ropts | /usr/bin/grep -o 'NOTPROTON_MGF_ENGINE=1' | /usr/bin/grep -c .)" = 1 ] \
  && say ok "fh6 on 41303: installing again puts the row back, the switch once" || say FAIL "fh6 rows: reinstall ($(f6rst), $(f6ropts))"
# 41303 leaves ntdll.dll to NotProton (the exception chain is the proxy's): the install puts none in, and
# one an earlier install put in the prefix goes, the kept one back in its place.
f6rsys="$f6rpfx/drive_c/windows/system32"
! cmp -s "$f6rsys/ntdll.dll" "$f6modules/engine-27.0.0.41303-x86_64-windows-ntdll.dll" && ! cmp -s "$f6rrun/lib/wine/x86_64-windows/ntdll.dll" "$f6modules/engine-27.0.0.41303-x86_64-windows-ntdll.dll" \
  && say ok "fh6 on 41303: no ntdll.dll of MacGameFix's in the runner or the prefix" || say FAIL "fh6 on 41303: an ntdll.dll of ours went in"
cp "$f6modules/engine-27.0.0.41303-x86_64-windows-ntdll.dll" "$f6rsys/ntdll.dll"; printf "NotProton's ntdll.dll\n" > "$f6rsys/ntdll.dll.mgf-fh6-original"
[ "$(f6rst)" = half ] && say ok "fh6 on 41303: the ntdll.dll an earlier install put in the prefix reads half" || say FAIL "fh6 on 41303: earlier ntdll.dll ($(f6rst))"
f6rdo --install > "$f6r/install-pe.log" 2>&1 && [ "$(cat "$f6rsys/ntdll.dll")" = "NotProton's ntdll.dll" ] && [ ! -e "$f6rsys/ntdll.dll.mgf-fh6-original" ] && [ "$(f6rst)" = installed ] \
  && say ok "fh6 on 41303: installing again puts the kept ntdll.dll back in the prefix" || say FAIL "fh6 on 41303: ntdll.dll out ($(f6rst), $(tail -2 "$f6r/install-pe.log" | tr '\n' ' '))"
# The engine library #156 shipped is replaced like our own; another is refused.
if git -C "$FIX/.." show 5ac1817:fixes/mgf-engine.dylib > "$f6rplug/mgf-engine.dylib" 2>/dev/null; then
  f6rdo --install > "$f6r/install3.log" 2>&1 && cmp -s "$f6rplug/mgf-engine.dylib" "$FIX/mgf-engine.dylib" \
    && say ok "fh6 on 41303: the engine library an earlier MacGameFix shipped is updated" \
    || say FAIL "fh6 rows: earlier library ($(tail -2 "$f6r/install3.log" | tr '\n' ' '))"
else say ok "fh6 on 41303: skipped, #156's engine library is not in this checkout's history"; fi
printf 'not ours\n' > "$f6rplug/mgf-engine.dylib"
! f6rdo --install > "$f6r/install4.log" 2>&1 && /usr/bin/grep -q 'is not a build these fixes know; nothing was changed' "$f6r/install4.log" \
  && /usr/bin/grep -q 'Check for Updates' "$f6r/install4.log" \
  && /usr/bin/grep -qx "sha256 of the file found: $(printf 'not ours\n' | /usr/bin/shasum -a 256 | cut -d' ' -f1)" "$f6r/install4.log" \
  && say ok "fh6 on 41303: an engine library that is not ours is refused, pointing at the update first, with its sha256" || say FAIL "fh6 rows: other library ($(tail -2 "$f6r/install4.log" | tr '\n' ' '))"
cp "$FIX/mgf-engine.dylib" "$f6rplug/mgf-engine.dylib"
# No release of NotProton has the plugin host yet (1.2.9). Without it the row's library arms
# nothing, and on this runner nothing else carries its fixes (no online, freezes ending in "nested
# exception on signal stack", seen 2026-12-02): the rest goes in, and the fix reads half, saying why.
mv "$f6rnp/plugin-host.dylib" "$f6rnp/plugin-host.away"
f6rwhy="$(f6rdo --status 2>&1)"
[ "$(f6rst)" = half ] && case "$f6rwhy" in *"Why: everything else is in place, but NotProton's plugin host is not installed"*"online"*"nested exception on signal stack"*"NotProton 1.3.0 and later have the plugin host"*) true ;; *) false ;; esac \
  && say ok "fh6 on 41303 without the plugin host: half, and the status names the host, what is lost, and that NotProton has it from 1.3.0" \
  || say FAIL "fh6 rows: no host ($(f6rst), $(printf '%s' "$f6rwhy" | tr '\n' ' '))"
f6rdo --install > "$f6r/install-nohost.log" 2>&1 && /usr/bin/grep -q "^note: not complete: NotProton's plugin host is not installed" "$f6r/install-nohost.log" \
  && [ "$(tail -1 "$f6r/install-nohost.log")" = installed ] && [ "$(f6rst)" = half ] \
  && say ok "fh6 on 41303 without the plugin host: the install puts the rest in and says it is not complete" \
  || say FAIL "fh6 rows: no host install ($(f6rst), $(tail -3 "$f6r/install-nohost.log" | tr '\n' ' '))"
mv "$f6rnp/plugin-host.away" "$f6rnp/plugin-host.dylib"
[ "$(f6rst)" = installed ] && say ok "fh6 on 41303: with the plugin host back, installed" || say FAIL "fh6 rows: host back ($(f6rst))"
f6rdo --restore > "$f6r/restore.log" 2>&1 \
  && [ ! -e "$f6rplug/mgf-2483190.uses" ] && [ ! -e "$f6rplug/mgf-shared.conf" ] && [ ! -e "$f6rplug/mgf-engine.dylib" ] \
  && ! f6ropts | /usr/bin/grep -q NOTPROTON_MGF_ENGINE \
  && say ok "fh6 on 41303: restore takes the row, its library and its switch out" \
  || say FAIL "fh6 rows: restore ($(f6rst), $(f6ropts), $(tail -3 "$f6r/restore.log" | tr '\n' ' '))"
# The app's "Ray tracing off" row in NotProton's plugins: the install switches it on for FH6, and
# restore takes the switch out with the rest.
printf '[NOTPROTON_MGF_DXR_OFF]\nlabel = Ray tracing off\non = 1\nenv = D3DM_SUPPORT_DXR=0\n' > "$f6rplug/mgf-dxr.conf"
f6rdo --install > "$f6r/install-dxr.log" 2>&1 && f6ropts | /usr/bin/grep -q 'NOTPROTON_MGF_DXR_OFF=1 .*PERSONAL=keep %command%$' \
  && f6rdo --restore > "$f6r/restore-dxr.log" 2>&1 && ! f6ropts | /usr/bin/grep -q NOTPROTON_MGF_DXR_OFF \
  && say ok "fh6 on 41303: where the ray tracing row is kept, the install switches it on and restore takes the switch out" \
  || say FAIL "fh6 ray tracing row ($(f6ropts), $(tail -3 "$f6r/install-dxr.log" | tr '\n' ' '))"
rm -f "$f6rplug/mgf-dxr.conf"

# BY NOTPROTON'S PLUGINS. The D3D12 fixes and the Xbox sign-in fix as one DLL the Game fix row
# loads (fh6-plugin.dll, the hooks by NotProton's author): then nothing of them is in the game's
# folder, the prefix or the runner, and the game uses two shared rows of two libraries.
f6pdo() { HOME="$f6rhome" MGVF_MODULES="$f6modules" MGVF_CX="$f6rrun" MGVF_BOTTLE="$f6rpfx" MGVF_NOTPROTON_VERSION=1.3.1 MGVF_NOTPROTON_RUNNING=0 MGVF_STEAM_RUNNING=0 MGVF_FH6_GPU_IDENTITY=0 /bin/bash "$f6rfix/install-fh6-fix.sh" "$f6r/game" "$@"; }
f6pst() { f6pdo --status 2>/dev/null | /usr/bin/grep -E '^(installed|absent|half)$' | tail -1; }
f6pway() { f6pdo --status 2>/dev/null | /usr/bin/sed -n 's/^way: //p'; }
f6pdir="$f6rplug/mgf-game-fixes/2483190"; f6psys="$f6rpfx/drive_c/windows/system32"
# A NotProton that loads a Windows DLL from a row: "processes" among the fields its run script reads.
f6ptool="$f6rhome/Library/Application Support/Steam/compatibilitytools.d/notproton-fex-rosetta-41303"; mkdir -p "$f6ptool"
printf 'split("label description requires inject apps group improves needed_for name graphics_backends processes stage overrides", names, " ")\nif (names[i] == "group") x\n' > "$f6ptool/run"
f6padv="$(cat "$f6psys/advapi32.dll")"; f6papd="$(cat "$f6psys/apd12.dll" 2>/dev/null)"; f6popts0="$(f6ropts)"
# Nothing of the prefix's way: no proxy, the prefix's apd12.dll as it was before the fix (this
# prefix had one of its own), no override, Wine's own advapi32.
f6pclean() { [ ! -e "$f6r/game/d3d12.dll" ] && [ "$(cat "$f6psys/apd12.dll" 2>/dev/null)" = "$f6papd" ] && ! /usr/bin/grep -q '"\*d3d12"' "$f6rpfx/user.reg" \
  && [ "$(cat "$f6psys/advapi32.dll")" = "$f6padv" ] && [ ! -e "$f6psys/advapi32.dll.mgf-fh6-original" ]; }
[ "$(f6pst)" = absent ] && [ "$(f6pdo --status 2>/dev/null | /usr/bin/grep -c '^plugin: yes$')" = 1 ] && [ -z "$(f6pway)" ] \
  && say ok "fh6 by the row: offered on 41303 with the plugin host, and absent before" || say FAIL "fh6 by the row: before ($(f6pdo --status 2>&1 | tr '\n' ' '))"
f6pdo --install --plugin > "$f6r/plugin1.log" 2>&1 && [ "$(f6pst)" = installed ] && [ "$(f6pway)" = plugin ] \
  && cmp -s "$f6pdir/mgf-fh6-plugin.dll" "$FIX/fh6-plugin.dll" && /usr/bin/grep -qx 'forzahorizon6.exe|mgf-fh6-plugin.dll' "$f6pdir/fix.txt" \
  && /usr/bin/grep -q '^# shared rows: NOTPROTON_MGF_ENGINE NOTPROTON_ENV_MGF_FH6_ROSETTA_PACER NOTPROTON_MGF_GAME_FIX$' "$f6rplug/mgf-2483190.uses" \
  && [ "$(/usr/bin/sed -n '/^\[NOTPROTON_ENV_MGF_FH6_ROSETTA_PACER\]$/,/^\[/p' "$f6rplug/mgf-shared.conf" | /usr/bin/grep -c -x -e 'type = choice' -e 'default = 0' -e 'choice = 0 = Off' -e 'choice = 60 = 60 (recommended)')" = 4 ] \
  && ! f6ropts | /usr/bin/grep -q ROSETTA_PACER \
  && /usr/bin/grep -qxF '[NOTPROTON_MGF_ENGINE]' "$f6rplug/mgf-shared.conf" && /usr/bin/grep -qxF '[NOTPROTON_MGF_GAME_FIX]' "$f6rplug/mgf-shared.conf" \
  && cmp -s "$f6rplug/mgf-engine.dylib" "$FIX/mgf-engine.dylib" && cmp -s "$f6rplug/mgf-game-fixes.dll" "$FIX/mgf-game-fixes.dll" \
  && f6ropts | /usr/bin/grep -q 'NOTPROTON_MGF_ENGINE=1 ' && f6ropts | /usr/bin/grep -q 'NOTPROTON_MGF_GAME_FIX=1 ' && f6ropts | /usr/bin/grep -q 'PERSONAL=keep %command%$' \
  && f6pclean \
  && say ok "fh6 by the row: the DLL under its app id, both rows and both libraries, both switches, the pacer as a choice with no switch of ours, and nothing in the game's folder or the prefix" \
  || say FAIL "fh6 by the row: install ($(f6pst) $(f6pway), $(f6ropts), $(tail -3 "$f6r/plugin1.log" | tr '\n' ' '))"
# Its install needs Steam closed beyond the files (its prefix, the pacer's choice): no switches line,
# so the agent waits for Steam to close (the review of 2026-12-14).
[ "$(f6pdo --status 2>/dev/null | /usr/bin/grep -c '^switches:' || true)" = 0 ] && f6ropts | /usr/bin/grep -q 'NOTPROTON_MGF_GAME_FIX=1 ' \
  && say ok "fh6 by the row: --status says no switches line, its switches in the launch options or not" || say FAIL "fh6 by the row: switches said"
f6pdo --install > "$f6r/plugin2.log" 2>&1 && [ "$(f6pst)" = installed ] && [ "$(f6pway)" = plugin ] && f6pclean \
  && [ "$(f6ropts | /usr/bin/grep -o 'NOTPROTON_MGF_GAME_FIX=1' | /usr/bin/grep -c .)" = 1 ] \
  && say ok "fh6 by the row: installing again with no way named keeps it there, the switches once" || say FAIL "fh6 by the row: reinstall ($(f6pst) $(f6pway), $(f6ropts))"
f6pdo --install --folder > "$f6r/plugin3.log" 2>&1 && [ "$(f6pst)" = installed ] && [ "$(f6pway)" = folder ] \
  && cmp -s "$f6r/game/d3d12.dll" "$FIX/d3d12-fh6.dll" && [ ! -e "$f6pdir" ] && [ ! -e "$f6rplug/mgf-game-fixes.dll" ] \
  && /usr/bin/grep -q '^# shared rows: NOTPROTON_MGF_ENGINE NOTPROTON_ENV_MGF_FH6_ROSETTA_PACER$' "$f6rplug/mgf-2483190.uses" && ! /usr/bin/grep -qxF '[NOTPROTON_MGF_GAME_FIX]' "$f6rplug/mgf-shared.conf" \
  && /usr/bin/grep -qxF '[NOTPROTON_ENV_MGF_FH6_ROSETTA_PACER]' "$f6rplug/mgf-shared.conf" \
  && f6ropts | /usr/bin/grep -q 'NOTPROTON_MGF_ENGINE=1 ' && ! f6ropts | /usr/bin/grep -q NOTPROTON_MGF_GAME_FIX \
  && say ok "fh6 by the row: into the prefix takes the row's way out first, and the Engine fixes row stays on" \
  || say FAIL "fh6 by the row: to the prefix ($(f6pst) $(f6pway), $(f6ropts), $(tail -3 "$f6r/plugin3.log" | tr '\n' ' '))"
f6pdo --install --plugin > "$f6r/plugin4.log" 2>&1 && [ "$(f6pst)" = installed ] && [ "$(f6pway)" = plugin ] && f6pclean \
  && f6ropts | /usr/bin/grep -q 'NOTPROTON_MGF_ENGINE=1 ' && f6ropts | /usr/bin/grep -q 'NOTPROTON_MGF_GAME_FIX=1 ' \
  && say ok "fh6 by the row: by the row takes the proxy, its carrier, the override and advapi32 out first" \
  || say FAIL "fh6 by the row: back to the row ($(f6pst) $(f6pway), $(f6ropts), $(tail -3 "$f6r/plugin4.log" | tr '\n' ' '))"
cp "$FIX/d3d12-fh6.dll" "$f6r/game/d3d12.dll"
f6pwhy="$(f6pdo --status 2>&1 >/dev/null)"
[ "$(f6pst)" = half ] && case "$f6pwhy" in *"both ways"*) true ;; *) false ;; esac \
  && f6pdo --install --plugin > "$f6r/plugin5.log" 2>&1 && [ "$(f6pst)" = installed ] && f6pclean \
  && say ok "fh6 by the row: in place both ways reads half, and installing again keeps one" || say FAIL "fh6 by the row: both ways ($(f6pst), $f6pwhy)"
rm -f "$f6pdir/mgf-fh6-plugin.dll"
[ "$(f6pst)" = half ] && f6pdo --install > "$f6r/plugin6.log" 2>&1 && [ "$(f6pst)" = installed ] && [ "$(f6pway)" = plugin ] \
  && say ok "fh6 by the row: its DLL missing reads half, and installing again brings it" || say FAIL "fh6 by the row: missing DLL ($(f6pst))"
# An earlier build of this fix's own d3d12.dll is no original of the game's, which ships none.
# (2026-12-05, on the user's Mac: a diagnostic build of 2026-11-16 had been kept as the "original",
# was put back beside the game when the fix moved to the row, and the game died at start.)
f6pold="$f6r/older-proxy.dll"; cat "$FIX/d3d12-fh6.dll" > "$f6pold"; printf 'x' >> "$f6pold"
f6pdo --install --folder > "$f6r/plugin8.log" 2>&1; cp "$f6pold" "$f6r/game/d3d12.dll.mgf-original"
f6pdo --install --plugin > "$f6r/plugin9.log" 2>&1 && [ "$(f6pst)" = installed ] && [ "$(f6pway)" = plugin ] && f6pclean && [ ! -e "$f6r/game/d3d12.dll.mgf-original" ] \
  && say ok "fh6 by the row: an earlier build of the fix's d3d12.dll kept as an original is not put back beside the game" \
  || say FAIL "fh6 by the row: kept earlier build ($(f6pst) $(f6pway), $(ls "$f6r/game" | tr '\n' ' '), $(tail -2 "$f6r/plugin9.log" | tr '\n' ' '))"
cp "$f6pold" "$f6r/game/d3d12.dll"
[ "$(f6pst)" = half ] && f6pdo --install --folder > "$f6r/plugin10.log" 2>&1 && [ "$(f6pst)" = installed ] && [ "$(f6pway)" = folder ] \
  && cmp -s "$f6r/game/d3d12.dll" "$FIX/d3d12-fh6.dll" && [ ! -e "$f6r/game/d3d12.dll.mgf-original" ] \
  && f6pdo --install --plugin > "$f6r/plugin11.log" 2>&1 && [ "$(f6pst)" = installed ] && [ "$(f6pway)" = plugin ] && f6pclean \
  && say ok "fh6 by the row: an earlier build beside the game reads half, and an install replaces it without keeping it" \
  || say FAIL "fh6 by the row: earlier build beside the game ($(f6pst) $(f6pway), $(ls "$f6r/game" | tr '\n' ' '), $(tail -2 "$f6r/plugin10.log" | tr '\n' ' '))"
f6pdo --restore > "$f6r/plugin7.log" 2>&1 && [ "$(f6pst)" = absent ] && [ ! -e "$f6rplug/mgf-game-fixes" ] && [ ! -e "$f6rplug/mgf-2483190.uses" ] \
  && [ ! -e "$f6rplug/mgf-shared.conf" ] && [ ! -e "$f6rplug/mgf-engine.dylib" ] && [ ! -e "$f6rplug/mgf-game-fixes.dll" ] \
  && [ "$(f6ropts)" = "$f6popts0" ] && f6pclean \
  && say ok "fh6 by the row: restore takes the DLL, both rows and their switches out, the launch options as they were" \
  || say FAIL "fh6 by the row: restore ($(f6pst), $(f6ropts), $(tail -3 "$f6r/plugin7.log" | tr '\n' ' '))"
# What is missing is said by itself, with what to do (issue 445: one sentence named every condition).
f6pno() { # f6pno <what> <the reason's pattern>: --status and a refused install both say it, and nothing changes
  local why before after
  why="$(f6pdo --status 2>/dev/null | /usr/bin/sed -n 's/^plugin: no: //p')"
  before="$(cd "$f6r" && /usr/bin/find game pfx home -type f | LC_ALL=C sort | /usr/bin/shasum)"
  if printf '%s\n' "$why" | /usr/bin/grep -q -E "$2" && ! MGVF_FIX_WAY=plugin f6pdo --install > "$f6r/why.log" 2>&1 \
     && /usr/bin/grep -qF "the fix cannot be loaded by NotProton here: $why." "$f6r/why.log" \
     && /usr/bin/grep -q 'Nothing was changed' "$f6r/why.log" && ! /usr/bin/grep -q -- '--folder' "$f6r/why.log" \
     && after="$(cd "$f6r" && /usr/bin/find game pfx home -type f | LC_ALL=C sort | /usr/bin/shasum)" && [ "$before" = "$after" ]; then
    say ok "fh6 by the row, $1: the reason says that alone, and nothing changes"
  else say FAIL "fh6 by the row, $1: $why ($(tail -2 "$f6r/why.log" | tr '\n' ' '))"; fi
}
cp "$f6r/notproton-build" "$f6r/notproton-build.kept"
printf '27.0.0.41303-fex\nnotproton-fex-41303 - FEX\n' > "$f6r/notproton-build"
f6pno "on FEX" '^the game runs on FEX \(notproton-fex-41303\), where .*: choose NotProton.s Rosetta tool [^.]*$'
printf '27.0.0.41303-fex\n' > "$f6r/notproton-build"
f6pno "on a side NotProton does not say" '^NotProton does not say whether the game runs on Rosetta: '
rm -f "$f6r/notproton-build"
f6pno "with no notproton-build" "^NotProton has not set this game's prefix up: "
mv "$f6r/notproton-build.kept" "$f6r/notproton-build"
mv "$f6rnp/plugin-host.dylib" "$f6r/host.kept"
f6pno "with no plugin host" "^NotProton's plugin host is not installed\\. NotProton 1\\.3\\.0 and later"
mv "$f6r/host.kept" "$f6rnp/plugin-host.dylib"
mv "$f6rfix/mgf-engine.dylib" "$f6r/engine.kept"
f6pno "with no mgf-engine.dylib" '^mgf-engine\.dylib is not beside the installer: update MacGameFix$'
mv "$f6r/engine.kept" "$f6rfix/mgf-engine.dylib"
[ "$(f6pdo --status 2>/dev/null | /usr/bin/grep -c '^plugin: yes$')" = 1 ] \
  && say ok "fh6 by the row: with every condition met it is offered again" || say FAIL "fh6 by the row: not offered again ($(f6pdo --status 2>/dev/null | /usr/bin/grep '^plugin:'))"
# Where the Engine fixes row is not used the fix is partly in ntdll, and the row's way is not offered.
[ "$(f6do --status 2>/dev/null | /usr/bin/grep -c '^plugin: no: the game runs on CrossOver 27.0.0.41073, where .*choose NotProton.s Rosetta tool')" = 1 ] && ! f6do --install --plugin > "$f6/plugin-refused.log" 2>&1 \
  && /usr/bin/grep -q 'Nothing was changed' "$f6/plugin-refused.log" && [ ! -e "$f6home/Library/Application Support/notproton/plugins/mgf-game-fixes" ] \
  && say ok "fh6 by the row: on 41073 it is not offered, and asked for it changes nothing" || say FAIL "fh6 by the row: 41073 ($(f6do --status 2>&1 | head -3 | tr '\n' ' '), $(tail -2 "$f6/plugin-refused.log" 2>&1 | tr '\n' ' '))"

# 41428 (2026-12-12) as 41303: the runner's ntdll pair stays NotProton's and CodeWeavers', the shared
# Engine fixes row goes in, nothing of the improvement goes into the runner, and the Xbox sign-in fix
# is the one built against 41428's advapi32.dll.
f6q="$W/fh6-41428"; f6qhome="$f6q/home"; f6qnp="$f6qhome/Library/Application Support/notproton"; f6qplug="$f6qnp/plugins"
f6qrun="$f6qnp/runners/crossover-27.0.0.41428-fex/CrossOver"; f6qpfx="$f6q/pfx"; f6qfix="$f6q/fixes"
mkdir -p "$f6qrun" "$f6qfix" "$f6q/game"
cp -R "$f6run/" "$f6qrun/"; cp -R "$f6rpfx" "$f6qpfx"; cp "$f6game/forzahorizon6.exe" "$f6q/game/"
rm -f "$f6qpfx/drive_c/windows/system32/advapi32.dll.mgf-fh6-original"
printf "CodeWeavers' advapi32 wine-11.23\n" > "$f6qpfx/drive_c/windows/system32/advapi32.dll"
for f in x86_64-unix/ntdll.so x86_64-windows/ntdll.dll aarch64-unix/ntdll.so; do mkdir -p "$f6qrun/lib/wine/$(dirname "$f")"; printf "NotProton's %s wine-11.23\n" "$f" > "$f6qrun/lib/wine/$f"; done
mkdir -p "$f6qrun/lib/wine/aarch64-windows"; rm -f "$f6qrun/lib/wine/aarch64-windows/"*
echo host > "$f6qnp/plugin-host.dylib"
printf '27.0.0.41428-fex\nCrossOver 2026 12 11-ARM64 - Rosetta\n' > "$f6q/notproton-build"
for n in install-fh6-fix.sh fh6-runtime.sh fh6-launch-options.pl bottles.sh np-prefix-build.sh np-runner-copies.sh pe.pl d3d12-fh6.dll fh5-THIRD-PARTY-LICENCES.md notproton-rosetta-trap-boost.dylib fh6-signin.sh advapi32-fh6-26.3.0.39832.dll advapi32-fh6-27.0.0.41073.dll advapi32-fh6-27.0.0.41303.dll advapi32-fh6-27.0.0.41428.dll notproton-plugins.sh np-plugin-fh6.conf np-plugin-shared.conf mgf-engine.dylib steam-launch-options.pl game-fix-row.sh np-plugin-game-fix.conf mgf-game-fixes.dll fh6-plugin.dll; do cp "$FIX/$n" "$f6qfix/$n"; done
# The prefix's advapi32.dll stands for 41428's here.
sed -i '' "s/^    73c37dde328e9721d26ca5e49db4d7eb1702bd9fb145214b0a62141eb96892d0)/    $(shasum -a 256 "$f6qpfx/drive_c/windows/system32/advapi32.dll" | cut -d' ' -f1))/" "$f6qfix/fh6-signin.sh"
sed -i '' 's|/bin/ps -axo comm=|/usr/bin/true|' "$f6qfix/fh6-launch-options.pl" "$f6qfix/steam-launch-options.pl"
sed -i '' "s/^GAME_SHA=.*/GAME_SHA=$fixturesha/" "$f6qfix/fh6-runtime.sh"
f6qconfig="$f6qhome/Library/Application Support/Steam/userdata/1/config"; mkdir -p "$f6qconfig"
printf '"UserLocalConfigStore" { "Software" { "Valve" { "Steam" { "apps" { "2483190" { "LaunchOptions" "PERSONAL=keep %%command%%" } } } } } }\n' > "$f6qconfig/localconfig.vdf"
f6qdo() { HOME="$f6qhome" MGVF_MODULES="$f6modules" MGVF_CX="$f6qrun" MGVF_BOTTLE="$f6qpfx" MGVF_NOTPROTON_VERSION=1.3.1 MGVF_STEAM_RUNNING=0 MGVF_FH6_GPU_IDENTITY=0 /bin/bash "$f6qfix/install-fh6-fix.sh" "$f6q/game" "$@"; }
f6qst() { f6qdo --status 2>/dev/null | /usr/bin/grep -E '^(installed|absent|half)$' | tail -1; }
f6qopts() { /usr/bin/perl -ne 'print "$1\n" if /"LaunchOptions" "([^"]*)"/' "$f6qconfig/localconfig.vdf"; }
f6qnt() { local f; for f in x86_64-unix/ntdll.so x86_64-windows/ntdll.dll aarch64-unix/ntdll.so; do [ "$(cat "$f6qrun/lib/wine/$f")" = "NotProton's $f wine-11.23" ] || return 1; done; [ -z "$(ls -A "$f6qrun/lib/wine/aarch64-windows")" ]; }
[ "$(f6qst)" = absent ] && f6qdo --install > "$f6q/install.log" 2>&1 && [ "$(f6qst)" = installed ] \
  && cmp -s "$f6qpfx/drive_c/windows/system32/advapi32.dll" "$FIX/advapi32-fh6-27.0.0.41428.dll" \
  && cmp -s "$f6qplug/mgf-engine.dylib" "$FIX/mgf-engine.dylib" && /usr/bin/grep -q '^\[NOTPROTON_MGF_ENGINE\]$' "$f6qplug/mgf-shared.conf" \
  && f6qopts | /usr/bin/grep -q '^NOTPROTON_MGF_ENGINE=1 .*PERSONAL=keep %command%$' && f6qnt \
  && say ok "fh6 on 41428: installed, 41428's sign-in fix in the prefix, the shared Engine fixes row and its switch, and the runner's ntdll pair and FEX side left as they were" \
  || say FAIL "fh6 on 41428: install ($(f6qst), $(f6qopts), $(tail -3 "$f6q/install.log" | tr '\n' ' '))"
f6qdo --restore > "$f6q/restore.log" 2>&1 && [ "$(f6qst)" = absent ] \
  && [ "$(cat "$f6qpfx/drive_c/windows/system32/advapi32.dll")" = "CodeWeavers' advapi32 wine-11.23" ] && f6qnt \
  && say ok "fh6 on 41428: restore puts the prefix's advapi32.dll back and leaves the runner alone" \
  || say FAIL "fh6 on 41428: restore ($(f6qst), $(tail -3 "$f6q/restore.log" | tr '\n' ' '))"

# A CrossOver bottle: only the Xbox sign-in fix, nothing in CrossOver itself.
f6cx="$f6/cx/CrossOver.app/Contents/SharedSupport/CrossOver"; f6b="$f6/bottle"; mkdir -p "$f6cx/bin" "$f6cx/lib/wine/x86_64-windows" "$f6b/drive_c/windows/system32" "$f6/cxgame"
printf '#!/bin/sh\nexit 0\n' > "$f6cx/bin/wine"; chmod +x "$f6cx/bin/wine"
printf 'cx advapi32\n' > "$f6cx/lib/wine/x86_64-windows/advapi32.dll"
printf 'WINE REGISTRY Version 2\n' > "$f6b/user.reg"; printf 'WINE REGISTRY Version 2\n' > "$f6b/system.reg"
printf "CodeWeavers' advapi32\n" > "$f6b/drive_c/windows/system32/advapi32.dll"
printf 'any build\n' > "$f6/cxgame/forzahorizon6.exe"
f6bdo() { HOME="$f6home" MGVF_CX="$f6cx" MGVF_BOTTLE="$f6b" /bin/bash "$f6fix/install-fh6-fix.sh" "$f6/cxgame" "$@"; }
f6bst() { f6bdo --status 2>/dev/null | /usr/bin/grep -E '^(installed|absent|half|norecipe)$' | tail -1; }
[ "$(f6bst)" = absent ] && say ok "fh6 in a CrossOver bottle: absent before" || say FAIL "fh6 bottle: absent before ($(f6bst))"
f6bdo --install > "$f6/bottle.log" 2>&1 && [ "$(f6bst)" = installed ] \
  && cmp -s "$f6b/drive_c/windows/system32/advapi32.dll" "$FIX/advapi32-fh6-27.0.0.41073.dll" \
  && /usr/bin/grep -q '^"advapi32"="native,builtin"' "$f6b/user.reg" \
  && ! /usr/bin/grep -q 'd3d12' "$f6b/user.reg" && [ ! -e "$f6/cxgame/d3d12.dll" ] \
  && [ "$(cat "$f6cx/lib/wine/x86_64-windows/advapi32.dll")" = "cx advapi32" ] \
  && /usr/bin/grep -q 'only the Xbox sign-in fix' "$f6/bottle.log" \
  && say ok "fh6 in a CrossOver bottle: the sign-in fix alone, CrossOver untouched" \
  || say FAIL "fh6 bottle: install ($(f6bst), $(tail -2 "$f6/bottle.log" | tr '\n' ' '))"
# An update of the bottle puts Wine's copy back: half, and installing again mends it.
printf "CodeWeavers' advapi32\n" > "$f6b/drive_c/windows/system32/advapi32.dll"
[ "$(f6bst)" = half ] && f6bdo --install >/dev/null 2>&1 && [ "$(f6bst)" = installed ] \
  && say ok "fh6 in a CrossOver bottle: a bottle update shows half, installing again mends it" \
  || say FAIL "fh6 bottle: after an update ($(f6bst))"
f6bdo --restore > "$f6/bottle-restore.log" 2>&1 && [ "$(f6bst)" = absent ] \
  && [ "$(cat "$f6b/drive_c/windows/system32/advapi32.dll")" = "CodeWeavers' advapi32" ] \
  && [ ! -e "$f6b/drive_c/windows/system32/advapi32.dll.mgf-fh6-original" ] \
  && ! /usr/bin/grep -q '^"advapi32"=' "$f6b/user.reg" \
  && say ok "fh6 in a CrossOver bottle: restored byte for byte" \
  || say FAIL "fh6 bottle: restore ($(f6bst), $(tail -2 "$f6/bottle-restore.log" | tr '\n' ' '))"
printf "another advapi32\n" > "$f6b/drive_c/windows/system32/advapi32.dll"
[ "$(f6bst)" = norecipe ] && say ok "fh6 in a CrossOver bottle: another advapi32 has no recipe" || say FAIL "fh6 bottle: other advapi32 ($(f6bst))"

# Ori and the Will of the Wisps' shaders, compiled ahead of time: macprotips'
# programs are fetched, the game's runner draws their list, and what comes out
# goes where the game reads it. None of that is here, so the test makes all of
# it: a release zip of its own (a reader that lists what a file in the game
# folder names, a list of combinations), a runner whose loader writes the draws
# it was asked for and a cache as D3DMetal and Metal would, and a cache folder.
# Its whole life: refused with no runner, with a download that is not the pinned
# one, while a process holds one of the game's cache files and for a game the
# list was not recorded from, each with nothing changed; installed, the four
# numbered files and D3DMetal's folder replaced and nothing left behind; a
# loader that stops half way started again after its last draw; broken once the
# game or D3DMetal is another; forgotten, with the compiled shaders left.
o="$W/ori"; g="$o/steamapps/common/Ori and the Will of the Wisps"; mkdir -p "$g"; touch "$g/oriwotw.exe"
printf '"AppState"\n{\n\t"appid"\t\t"1057090"\n\t"buildid"\t\t"100"\n}\n' > "$o/steamapps/appmanifest_1057090.acf"
for n in 1 2 3 4 5 6; do echo "s$n"; done > "$g/shaders.txt"
orun="$o/runner"; oload="$orun/lib/wine/x86_64-unix/wine.app/Contents/MacOS/wine"
mkdir -p "$(dirname "$oload")" "$orun/bin" "$orun/share/crossover/data" "$orun/lib/apple_gptk/external/D3DMetal.framework/Resources"
printf '"ProductVersion" = "27.0.0.1"\n' > "$orun/share/crossover/data/CrossOver.conf"
echo "D3DMetal" > "$orun/lib/apple_gptk/external/D3DMetal.framework/D3DMetal"
printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleShortVersionString</key><string>4.0</string></dict></plist>\n' \
  > "$orun/lib/apple_gptk/external/D3DMetal.framework/Resources/Info.plist"
printf '#!/bin/sh\nexit 0\n' > "$orun/bin/wineserver"
# The loader: <exe> <shaders> --plan <list> --skipdraws <n> --sleep <ms>, paths as Z:\... .
cat > "$oload" <<'SH'
#!/bin/bash
unix() { printf '%s' "${1#Z:}" | tr '\\' '/'; }
exe="$(unix "$1")"; plan="$(unix "$4")"; skip="$6"; root="$CX_ROOT"
echo "$skip" >> "$root/skips.txt"
# A compile that takes its time, for Stop.
while [ -f "$root/slow" ]; do sleep 0.2; done
lines="$(wc -l < "$plan" | tr -d ' ')"
stop="$lines"; [ -f "$root/stop-half-way" ] && { stop=$((lines / 2)); rm -f "$root/stop-half-way"; }
out="$MGVF_ORI_CACHES/d3dm/$(basename "$exe")/shaders.cache"
mkdir -p "$out/1_2" "$out/MTLGPUFamilyTest"
i="$skip"; while [ "$i" -lt "$stop" ]; do echo "DRAW $i" >> warm.log; echo "f$i" >> "$out/1_2/functions.data"; i=$((i + 1)); done
echo "list" > "$out/1_2/functions.list"; echo "pipelines of $(basename "$exe")" > "$out/MTLGPUFamilyTest/pipeline_cache.bin"
[ "$stop" = "$lines" ] || exit 1
echo "SUMMARY $lines" >> warm.log
SH
chmod 755 "$oload" "$orun/bin/wineserver"
mkdir -p "$o/zip/Test.app/Contents/Resources"
printf '#!/bin/sh\nmkdir -p "$2" && while read -r n; do : > "$2/$n.dxbc"; done < "$1/shaders.txt"\n' > "$o/zip/Test.app/Contents/Resources/extract"
chmod 755 "$o/zip/Test.app/Contents/Resources/extract"
echo "not a program" > "$o/zip/Test.app/Contents/Resources/oriwarm_t.exe"
for n in 1 2 3 4 5; do echo "s$n s6 a/D/b/c/1 l 16"; echo "s$n - a/D/b/c/1 l 16"; done | gzip > "$o/zip/Test.app/Contents/Resources/plan.txt.gz"
(cd "$o/zip" && ditto -c -k --keepParent Test.app "$o/tools.zip")
osha="$(shasum -a 256 "$o/tools.zip" | cut -d' ' -f1)"
oc="$o/caches"; om="$oc/com.notproton.launcher.1057090/com.apple.metal/1_2"; mkdir -p "$om" "$oc/d3dm/oriwotw.exe/shaders.cache/MTLGPUFamilyTest"
for n in "" 1 2 3; do echo "the game's own $n" > "$om/functions$n.data"; echo "l$n" > "$om/functions$n.list"; done
echo "the game's own pipelines" > "$oc/d3dm/oriwotw.exe/shaders.cache/MTLGPUFamilyTest/pipeline_cache.bin"
ori() { MGVF_ORI_RUNNER="$orun" MGVF_ORI_CACHES="$oc" MGVF_ORI_STORE="$o/store" MGVF_ORI_URL="file://$o/tools.zip" \
  MGVF_ORI_SHA256="${OSHA:-$osha}" MGVF_ORI_POLL=1 /bin/bash "$FIX/install-ori-shaders.sh" "$g" "$@"; }
orist() { ori --status 2>/dev/null | /usr/bin/grep -E '^(installed|absent|broken|blocked)$' | head -1; }
oriwhy() { ori --status 2>/dev/null | /usr/bin/sed -n 's/^Why: //p'; }
oriown() { [ "$(cat "$om/functions2.data")" = "the game's own 2" ] && [ "$(cat "$oc/d3dm/oriwotw.exe/shaders.cache/MTLGPUFamilyTest/pipeline_cache.bin")" = "the game's own pipelines" ] && [ ! -e "$g/mgf-shaders-compiled.txt" ]; }
[ "$(orist)" = absent ] && say ok "ori shaders: absent before" || say FAIL "ori shaders: absent before ($(orist))"
# What stops a compile is said before a click: blocked, with what to do.
ostat="$(MGVF_ORI_RUNNER="$o/none" MGVF_ORI_CACHES="$oc" MGVF_ORI_STORE="$o/store" /bin/bash "$FIX/install-ori-shaders.sh" "$g" --status 2>/dev/null)"
[ "$(printf '%s\n' "$ostat" | tail -1)" = blocked ] && [ "$(printf '%s\n' "$ostat" | /usr/bin/sed -n 's/^Why: //p')" = "Start the game once from Steam for macOS with NotProton, then Scan again." ] \
  && say ok "ori shaders: where NotProton never started the game, --status is blocked and says to start it once" || say FAIL "ori shaders: no runner status ($ostat)"
mv "$orun/lib/apple_gptk/external/D3DMetal.framework/D3DMetal" "$o/D3DMetal.away"
[ "$(orist)" = blocked ] && [ "$(oriwhy)" = "NotProton's runner for this game has no D3DMetal: choose a D3DMetal runner for it in NotProton, start the game once, then Scan again." ] \
  && say ok "ori shaders: a runner with no D3DMetal is blocked, and says what to do" || say FAIL "ori shaders: no D3DMetal ($(orist): $(oriwhy))"
mv "$o/D3DMetal.away" "$orun/lib/apple_gptk/external/D3DMetal.framework/D3DMetal"
! MGVF_ORI_RUNNER="$o/none" MGVF_ORI_CACHES="$oc" MGVF_ORI_STORE="$o/store" /bin/bash "$FIX/install-ori-shaders.sh" "$g" > "$o/norunner.log" 2>&1 \
  && /usr/bin/grep -q 'Start the game once with NotProton' "$o/norunner.log" && oriown \
  && say ok "ori shaders: refused where NotProton never started the game, nothing changed" || say FAIL "ori shaders: no runner ($(tail -1 "$o/norunner.log"))"
! OSHA="$(printf '%064d' 0)" ori > "$o/sha.log" 2>&1 && /usr/bin/grep -q 'not the expected file' "$o/sha.log" && oriown && [ ! -d "$o/store/tools-000000000000" ] \
  && say ok "ori shaders: a download that is not the pinned one is refused, nothing changed or kept" || say FAIL "ori shaders: wrong download ($(tail -1 "$o/sha.log"))"
/usr/bin/perl -e 'use Fcntl qw(:flock); open(my $f, "<", $ARGV[0]) or die; flock($f, LOCK_EX) or die; open(my $r, ">", $ARGV[1]); close($r); sleep 120' "$om/functions2.data" "$o/held" &
oholder=$!; while [ ! -e "$o/held" ]; do sleep 0.1; done
! ori > "$o/held.log" 2>&1 && /usr/bin/grep -q 'is running' "$o/held.log" && oriown \
  && say ok "ori shaders: refused while a process holds one of the game's cache files" || say FAIL "ori shaders: held ($(tail -1 "$o/held.log"))"
kill "$oholder" 2>/dev/null; wait "$oholder" 2>/dev/null
echo "s1" > "$g/shaders.txt"
! ori > "$o/version.log" 2>&1 && /usr/bin/grep -q 'not the one the list was recorded from' "$o/version.log" && oriown \
  && say ok "ori shaders: refused for a game the list was not recorded from, nothing changed" || say FAIL "ori shaders: other version ($(tail -1 "$o/version.log"))"
for n in 1 2 3 4 5 6; do echo "s$n"; done > "$g/shaders.txt"
# The window's Stop (MGVF-BY-HAND-STOP: 3): a TERM while the shaders compile ends it with exit 2,
# nothing the game reads changed and nothing left running or behind. The steps are named in plain
# words, which the window shows in the row.
touch "$orun/slow"
# A simple command, so that $! is the installer itself and not a shell around the ori function.
MGVF_ORI_RUNNER="$orun" MGVF_ORI_CACHES="$oc" MGVF_ORI_STORE="$o/store" MGVF_ORI_URL="file://$o/tools.zip" \
  MGVF_ORI_SHA256="$osha" MGVF_ORI_POLL=1 /bin/bash "$FIX/install-ori-shaders.sh" "$g" > "$o/stop.log" 2>&1 & ostop=$!
for _ in $(seq 1 100); do /usr/bin/grep -q '^\[3/4\]' "$o/stop.log" 2>/dev/null && break; sleep 0.1; done
sleep 1; kill -TERM "$ostop"; ocode=0; wait "$ostop" || ocode=$?
rm -f "$orun/slow"; sleep 0.3
[ "$ocode" = 2 ] && /usr/bin/grep -q 'stopped; nothing the game reads was changed' "$o/stop.log" && oriown && [ ! -e "$o/store/work" ] \
  && ! /usr/bin/pgrep -f "$oload" > /dev/null \
  && /usr/bin/grep -qx '\[1/4\] getting the shader tool (first time only): .*' "$o/stop.log" && /usr/bin/grep -qx "\[2/4\] reading the game's shaders" "$o/stop.log" \
  && /usr/bin/grep -q '^\[3/4\] compiling the shaders: ' "$o/stop.log" \
  && say ok "ori shaders: stopped while compiling, nothing the game reads changed and nothing left; each step in plain words" \
  || say FAIL "ori shaders: stop ($ocode, $(tail -2 "$o/stop.log" | tr '\n' ' '))"
ori > "$o/install.log" 2>&1; ocode=$?
osame=yes; for n in "" 1 2 3; do cmp -s "$om/functions$n.data" "$om/functions.data" && cmp -s "$om/functions$n.list" "$om/functions.list" || osame=no; done
[ "$ocode" = 0 ] && [ "$(orist)" = installed ] && [ "$osame" = yes ] && [ "$(wc -l < "$om/functions.data" | tr -d ' ')" = 10 ] \
  && [ "$(cat "$oc/d3dm/oriwotw.exe/shaders.cache/MTLGPUFamilyTest/pipeline_cache.bin")" = "pipelines of mgf-oriwarm.exe" ] \
  && /usr/bin/grep -q '^combinations = 10$' "$g/mgf-shaders-compiled.txt" \
  && /usr/bin/grep -qx '\[4/4\] putting them where the game reads them' "$o/install.log" \
  && say ok "ori shaders: installed, the four numbered files the same and D3DMetal's folder the new one" \
  || say FAIL "ori shaders: install ($ocode, $(orist), $(tail -2 "$o/install.log" | tr '\n' ' '))"
[ ! -e "$oc/d3dm/mgf-oriwarm.exe" ] && [ ! -e "$o/store/work" ] && [ -z "$(find "$oc" -name '*.mgf-*')" ] && [ -x "$o/store/tools-${osha:0:12}/extract" ] \
  && say ok "ori shaders: nothing left behind but the fetched programs" || say FAIL "ori shaders: left behind ($(find "$oc" "$o/store" -maxdepth 3 | tail -5 | tr '\n' ' '))"
: > "$orun/skips.txt"; touch "$orun/stop-half-way"
ori > "$o/again.log" 2>&1 && [ "$(tr '\n' ' ' < "$orun/skips.txt")" = "0 5 " ] && [ "$(wc -l < "$om/functions3.data" | tr -d ' ')" = 10 ] && [ "$(orist)" = installed ] \
  && say ok "ori shaders: a loader that stops half way is started again after its last draw" || say FAIL "ori shaders: restart ($(tr '\n' ' ' < "$orun/skips.txt"), $(tail -1 "$o/again.log"))"
sed -i '' 's/"100"/"101"/' "$o/steamapps/appmanifest_1057090.acf"
[ "$(orist)" = broken ] && [ "$(oriwhy)" = "the game changed since the shaders were compiled. Compiling again may not work until macprotips publish a shader list for the new version of the game." ] && ori > /dev/null 2>&1 && [ "$(orist)" = installed ] \
  && say ok "ori shaders: a game update shows broken, says the game changed and that compiling may wait for a list for its new version, and installing again compiles for it" || say FAIL "ori shaders: game update ($(orist): $(oriwhy))"
echo "another" >> "$orun/lib/apple_gptk/external/D3DMetal.framework/D3DMetal"
[ "$(orist)" = broken ] && [ "$(oriwhy)" = "D3DMetal changed since the shaders were compiled." ] && say ok "ori shaders: another D3DMetal shows broken, and says so with no word of the list" || say FAIL "ori shaders: other D3DMetal ($(orist): $(oriwhy))"
[ "$(OSHA=0123456789abcdef orist)" = broken ] && [ "$(OSHA=0123456789abcdef oriwhy)" = "D3DMetal and MacGameFix's shader list changed since the shaders were compiled." ] \
  && say ok "ori shaders: a newer shader list from MacGameFix shows broken, and is named" || say FAIL "ori shaders: other list ($(OSHA=0123456789abcdef oriwhy))"
sed -i '' 's/"101"/"102"/' "$o/steamapps/appmanifest_1057090.acf"
[ "$(oriwhy)" = "the game and D3DMetal changed since the shaders were compiled. Compiling again may not work until macprotips publish a shader list for the new version of the game." ] && say ok "ori shaders: two changes are named together" || say FAIL "ori shaders: two changes ($(oriwhy))"
/usr/bin/sed -i '' 's/^compiled_with = .*/compiled_with = old/' "$g/mgf-shaders-compiled.txt"
[ "$(orist)" = broken ] && [ "$(oriwhy)" = "Something changed since the shaders were compiled." ] && say ok "ori shaders: a marker of another form still reads broken, with a reason" || say FAIL "ori shaders: old marker ($(orist): $(oriwhy))"
ori > /dev/null 2>&1
mkdir -p "$o/metal.away"; mv "$om"/functions*.data "$o/metal.away/"
[ "$(orist)" = broken ] && [ "$(oriwhy)" = "The compiled shaders are gone from macOS's cache." ] && say ok "ori shaders: compiled shaders gone read broken, and say so" || say FAIL "ori shaders: gone ($(orist): $(oriwhy))"
mv "$o/metal.away"/* "$om/"
ori > /dev/null 2>&1
# Compiled, then NotProton's runner for the game gone (another runner chosen): broken, not blocked,
# so Remove Fix… stays in the row, and removing works with no runner.
onone() { MGVF_ORI_RUNNER="$o/none" MGVF_ORI_CACHES="$oc" MGVF_ORI_STORE="$o/store" /bin/bash "$FIX/install-ori-shaders.sh" "$g" "$@"; }
cp "$g/mgf-shaders-compiled.txt" "$o/marker.kept"
onst="$(onone --status 2>/dev/null)"
[ "$(printf '%s\n' "$onst" | tail -1)" = broken ] && printf '%s\n' "$onst" | /usr/bin/grep -q "^Why: .*NotProton's runner.* changed since the shaders were compiled.$" \
  && onone --restore > /dev/null 2>&1 && [ ! -e "$g/mgf-shaders-compiled.txt" ] \
  && say ok "ori shaders: compiled and then the runner gone reads broken, says so, and removing works" || say FAIL "ori shaders: runner gone after a compile ($onst)"
cp "$o/marker.kept" "$g/mgf-shaders-compiled.txt"; ori > /dev/null 2>&1
last="$(ori --restore 2>/dev/null | head -1)"
[ "${last%% *}" = restored ] && [ "$(orist)" = absent ] && [ ! -e "$o/store" ] && [ "$(wc -l < "$om/functions.data" | tr -d ' ')" = 10 ] \
  && say ok "ori shaders: forgotten, the fetched programs gone and the compiled shaders left" || say FAIL "ori shaders: restore ($last, $(orist))"

# Rayman Legends Retold's fix loaded by NotProton's "Game fix" row (--plugin): the DLL and fix.txt in
# NotProton's plugins folder under the game's app id, the loader and the shared row, the row's switch
# in the launch options, and nothing in the game's folder. One way at a time, either way round.
# The game has Denuvo and does not start in NotProton without the Engine fixes row, so this
# installer brings that row with the Game fix row: its record (the row is one kept on every
# game's page, so it names no app), mgf-engine.dylib and its switch.
gh="$W/gfrhome"; gl="$W/gfr/steamapps"; gg="$gl/common/Rayman Legends Retold"; gc="$gl/compatdata/4084710"; gfix="$W/gfr/fixes"
gnp="$gh/Library/Application Support/notproton"; gplug="$gnp/plugins"; gsteam="$gh/Library/Application Support/Steam"
gvdf="$gsteam/userdata/1/config/localconfig.vdf"; grun="$gsteam/compatibilitytools.d/notproton-fex-rosetta-41303/run"
mkdir -p "$gg" "$gc/pfx/drive_c" "$gfix" "$gnp" "$(dirname "$gvdf")" "$(dirname "$grun")"
: > "$gg/RaymanLegendsRetold_steam.exe"; fake "$FIX/amd_ags_x64-rayman.dll" "$gg/amd_ags_x64.dll" rayman-retold-fix.log
cp "$gg/amd_ags_x64.dll" "$W/gfr/own.dll"
printf '"AppState"\n{\n\t"appid"\t\t"4084710"\n\t"installdir"\t\t"Rayman Legends Retold"\n}\n' > "$gl/appmanifest_4084710.acf"
printf '27.0.0.41303-fex\nCrossOver Preview 27.0.0.41303 - Rosetta\n' > "$gc/notproton-build"
for n in install-rayman-retold-fix.sh game-fix-row.sh notproton-plugins.sh np-plugin-shared.conf np-plugin-game-fix.conf mgf-game-fixes.dll mgf-engine.dylib amd_ags_x64-rayman.dll pe.pl steam-launch-options.pl; do cp "$FIX/$n" "$gfix/$n"; done
sed -i '' 's|/bin/ps -axo comm=|/usr/bin/true|' "$gfix/steam-launch-options.pl"
printf '"UserLocalConfigStore"\n{\n\t"Software" { "Valve" { "Steam" { "apps" {\n\t\t"4084710"\n\t\t{\n\t\t\t"LaunchOptions"\t\t"MTL_HUD_ENABLED=1 %%command%%"\n\t\t}\n\t} } } }\n}\n' > "$gvdf"
gvdf0="$(cat "$gvdf")"
# A NotProton from before it loaded a Windows DLL from a row: no "processes" among the fields its run script reads.
printf 'split("label description requires inject apps group improves needed_for", names, " ")\nif (names[i] == "group") x\n' > "$grun"
gfr() { HOME="$gh" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1 /bin/bash "$gfix/install-rayman-retold-fix.sh" "$gg" "$@"; }
gfrst() { gfr --status 2>/dev/null | /usr/bin/grep -E '^(installed|outdated|absent|half|broken)$' | tail -1; }
gfrway() { gfr --status 2>/dev/null | /usr/bin/sed -n 's/^way: //p'; }
[ "$(gfrst)" = absent ] && say ok "game fix row: absent before" || say FAIL "game fix row: absent before ($(gfrst))"
! gfr --install --plugin > "$W/gfr1.log" 2>&1 && /usr/bin/grep -q 'does not load a Windows DLL' "$W/gfr1.log" && [ ! -e "$gplug" ] \
  && [ "$(cat "$gvdf")" = "$gvdf0" ] && cmp -s "$gg/amd_ags_x64.dll" "$W/gfr/own.dll" \
  && say ok "game fix row: refused where NotProton loads no Windows DLL, nothing written" || say FAIL "game fix row: old NotProton ($(tail -2 "$W/gfr1.log"))"
printf 'split("label description requires inject apps group improves needed_for name graphics_backends processes stage overrides", names, " ")\nif (names[i] == "group") x\n' > "$grun"
! gfr --install --plugin > "$W/gfr2.log" 2>&1 && /usr/bin/grep -q 'plugin host is not there' "$W/gfr2.log" && [ ! -e "$gplug" ] \
  && say ok "game fix row: refused without NotProton's plugin host" || say FAIL "game fix row: no plugin host ($(tail -2 "$W/gfr2.log"))"
echo host > "$gnp/plugin-host.dylib"
gfr --install --plugin > "$W/gfr3.log" 2>&1 && [ "$(gfrst)" = installed ] && [ "$(gfrway)" = plugin ] \
  && cmp -s "$gplug/mgf-game-fixes/4084710/mgf-amd_ags_x64-rayman.dll" "$FIX/amd_ags_x64-rayman.dll" && cmp -s "$gplug/mgf-game-fixes.dll" "$FIX/mgf-game-fixes.dll" \
  && /usr/bin/grep -qx 'RaymanLegendsRetold_steam.exe|mgf-amd_ags_x64-rayman.dll' "$gplug/mgf-game-fixes/4084710/fix.txt" \
  && /usr/bin/grep -qx '\[NOTPROTON_MGF_GAME_FIX\]' "$gplug/mgf-shared.conf" && /usr/bin/grep -qx 'apps = 4084710' "$gplug/mgf-shared.conf" \
  && /usr/bin/grep -qx 'group = MacGameFix / Game fixes' "$gplug/mgf-shared.conf" \
  && [ "$(/usr/bin/sed -n '/^\[NOTPROTON_MGF_GAME_FIX\]/,$p' "$gplug/mgf-shared.conf" | /usr/bin/grep -c '^improves\|^needed_for')" = 1 ] && /usr/bin/grep -q '^improves = 4084710 ' "$gplug/mgf-shared.conf" \
  && /usr/bin/grep -qx 'requires = Library/Application Support/notproton/plugins/mgf-game-fixes.dll' "$gplug/mgf-shared.conf" \
  && /usr/bin/grep -qx '\[NOTPROTON_MGF_ENGINE\]' "$gplug/mgf-shared.conf" && /usr/bin/grep -qx 'needed_for = 4084710 The game does not start.' "$gplug/mgf-shared.conf" \
  && /usr/bin/grep -qx 'requires = Library/Application Support/notproton/plugins/mgf-engine.dylib' "$gplug/mgf-shared.conf" && cmp -s "$gplug/mgf-engine.dylib" "$FIX/mgf-engine.dylib" \
  && /usr/bin/grep -qx '# shared rows: NOTPROTON_MGF_ENGINE NOTPROTON_MGF_GAME_FIX' "$gplug/mgf-4084710.uses" \
  && /usr/bin/grep -q 'NOTPROTON_MGF_ENGINE=1 NOTPROTON_MGF_GAME_FIX=1 MTL_HUD_ENABLED=1 %command%' "$gvdf" \
  && /usr/bin/grep -q 'The Engine fixes row, which the game needs to start, comes with it' "$W/gfr3.log" \
  && cmp -s "$gg/amd_ags_x64.dll" "$W/gfr/own.dll" && [ "$(ls -A "$gg" | /usr/bin/grep -c .)" = 2 ] \
  && say ok "game fix row: installed, the fix and fix.txt under the app id, the loader, the shared row for this game alone, the Engine fixes row with it, both switches on, nothing in the game's folder" \
  || say FAIL "game fix row: install ($(gfrst), $(tail -2 "$W/gfr3.log"))"
printf 'x' >> "$gplug/mgf-game-fixes/4084710/mgf-amd_ags_x64-rayman.dll"
[ "$(gfrst)" = outdated ] && gfr > /dev/null 2>&1 && [ "$(gfrst)" = installed ] && [ "$(gfrway)" = plugin ] && cmp -s "$gg/amd_ags_x64.dll" "$W/gfr/own.dll" \
  && cmp -s "$gplug/mgf-game-fixes/4084710/mgf-amd_ags_x64-rayman.dll" "$FIX/amd_ags_x64-rayman.dll" \
  && say ok "game fix row: another build of the fix in the plugins folder is outdated (an update, not a broken fix), and installing again with no way named brings this one and keeps the row's way" || say FAIL "game fix row: update ($(gfrst))"
mv "$gplug/mgf-game-fixes/4084710/mgf-amd_ags_x64-rayman.dll" "$W/gfr/kept.dll"
[ "$(gfrst)" = half ] && gfr > /dev/null 2>&1 && [ "$(gfrst)" = installed ] \
  && say ok "game fix row: a fix whose DLL is missing from the plugins folder is half, and installing again puts it back" || say FAIL "game fix row: repair ($(gfrst))"
rm -f "$W/gfr/kept.dll"
cp "$FIX/amd_ags_x64-rayman.dll" "$gplug/mgf-game-fixes/4084710/amd_ags_x64-rayman.dll"
gfr > /dev/null 2>&1; [ ! -e "$gplug/mgf-game-fixes/4084710/amd_ags_x64-rayman.dll" ] && [ "$(gfrst)" = installed ] \
  && say ok "game fix row: a DLL an earlier install left under another name goes at the next one" || say FAIL "game fix row: stale DLL left"
gfr --install --folder > "$W/gfr4.log" 2>&1 && [ "$(gfrst)" = installed ] && [ "$(gfrway)" = folder ] && cmp -s "$gg/amd_ags_x64.dll" "$FIX/amd_ags_x64-rayman.dll" \
  && cmp -s "$gg/amd_ags_x64_real.dll" "$W/gfr/own.dll" && [ ! -e "$gplug/mgf-game-fixes" ] && [ ! -e "$gplug/mgf-shared.conf" ] \
  && [ ! -e "$gplug/mgf-game-fixes.dll" ] && [ ! -e "$gplug/mgf-engine.dylib" ] && [ "$(cat "$gvdf")" = "$gvdf0" ] \
  && say ok "game fix row: installing beside the game takes the row's way out first: folder, rows, loader, engine library and switches gone" \
  || say FAIL "game fix row: plugin to folder ($(gfrst) $(gfrway), $(tail -2 "$W/gfr4.log"))"
gfr --install --plugin > "$W/gfr5.log" 2>&1 && [ "$(gfrst)" = installed ] && [ "$(gfrway)" = plugin ] && cmp -s "$gg/amd_ags_x64.dll" "$W/gfr/own.dll" \
  && [ ! -e "$gg/amd_ags_x64_real.dll" ] && [ -f "$gplug/mgf-game-fixes/4084710/fix.txt" ] && /usr/bin/grep -q 'NOTPROTON_MGF_ENGINE=1 NOTPROTON_MGF_GAME_FIX=1 ' "$gvdf" \
  && say ok "game fix row: installing by the row takes the proxy beside the game out first: the game has its own DLL back" \
  || say FAIL "game fix row: folder to plugin ($(gfrst) $(gfrway), $(tail -2 "$W/gfr5.log"))"
cp "$FIX/amd_ags_x64-rayman.dll" "$gg/amd_ags_x64.dll.x" && mv "$gg/amd_ags_x64.dll" "$gg/amd_ags_x64_real.dll" && mv "$gg/amd_ags_x64.dll.x" "$gg/amd_ags_x64.dll"
[ "$(gfrst)" = half ] && [ "$(gfr --status 2>&1 | /usr/bin/grep -c 'both ways')" = 1 ] \
  && say ok "game fix row: in place both ways is half, and says so" || say FAIL "game fix row: both ways ($(gfrst))"
gfr --restore > "$W/gfr6.log" 2>&1 && [ "$(gfrst)" = absent ] && cmp -s "$gg/amd_ags_x64.dll" "$W/gfr/own.dll" && [ ! -e "$gg/amd_ags_x64_real.dll" ] \
  && [ ! -e "$gplug/mgf-game-fixes" ] && [ ! -e "$gplug/mgf-shared.conf" ] && [ ! -e "$gplug/mgf-game-fixes.dll" ] && [ ! -e "$gplug/mgf-engine.dylib" ] && [ "$(cat "$gvdf")" = "$gvdf0" ] \
  && say ok "game fix row: restore takes both ways out and gives the launch options back" || say FAIL "game fix row: restore ($(gfrst), $(tail -2 "$W/gfr6.log"))"
# The row's switches as --status says them (np_switches_said, 2026-12-14), and an install of the
# files only while Steam is open (MGVF_FILES_ONLY, the menu-bar agent): refused with status 75 and
# nothing written while a switch is missing; with them all there, the files go in.
gfro() { HOME="$gh" MGVF_STEAM_RUNNING=1 MGVF_NOTPROTON_RUNNING=1 MGVF_NOTPROTON_VERSION=1.3.1 MGVF_FILES_ONLY="${gfrfiles:-0}" /bin/bash "$gfix/install-rayman-retold-fix.sh" "$gg" "$@"; }
gfrsw() { gfr --status 2>/dev/null | /usr/bin/sed -n 's/^switches: //p'; }
[ "$(gfrsw)" = off ] && say ok "game fix row: --status says the switches are off where the launch options lack them" || say FAIL "game fix row: switches off ($(gfrsw))"
gfrtree="$(cd "$gnp" && find . | sort)"
gfrfiles=1 gfro --install --plugin > "$W/gfr15.log" 2>&1; gfrrc=$?
[ "$gfrrc" = 75 ] && /usr/bin/grep -qx "error: Steam is open: the game's launch options need it closed. Nothing was changed." "$W/gfr15.log" \
  && [ "$(cd "$gnp" && find . | sort)" = "$gfrtree" ] && [ "$(cat "$gvdf")" = "$gvdf0" ] && cmp -s "$gg/amd_ags_x64.dll" "$W/gfr/own.dll" && [ "$(gfrst)" = absent ] \
  && say ok "game fix row: files only with Steam open and a switch missing is refused with status 75, nothing written" || say FAIL "game fix row: files only refused ($gfrrc, $(tail -2 "$W/gfr15.log"))"
# An install the agent started having found Steam closed (MGVF_HOST_MUST_BE_CLOSED, the review of
# 2026-12-14), with Steam opened since: refused with 75 the same way, nothing written, where it
# would otherwise put the files in with the rows off and write no record of switches.
gfrrc=0; MGVF_HOST_MUST_BE_CLOSED=1 gfro --install --plugin > "$W/gfr15h.log" 2>&1 || gfrrc=$?
[ "$gfrrc" = 75 ] && /usr/bin/grep -qx "error: Steam is open: the game's launch options need it closed. Nothing was changed." "$W/gfr15h.log" \
  && [ "$(cd "$gnp" && find . | sort)" = "$gfrtree" ] && [ "$(cat "$gvdf")" = "$gvdf0" ] && cmp -s "$gg/amd_ags_x64.dll" "$W/gfr/own.dll" && [ "$(gfrst)" = absent ] \
  && say ok "game fix row: an install told Steam was found closed, with Steam open and a switch missing, is refused with status 75, nothing written" \
  || say FAIL "game fix row: Steam found closed, open now ($gfrrc, $(tail -2 "$W/gfr15h.log"))"
gfro --install --plugin > "$W/gfr16.log" 2>&1 && [ -f "$gplug/mgf-game-fixes/4084710/fix.txt" ] && [ "$(cat "$gvdf")" = "$gvdf0" ] \
  && /usr/bin/grep -q 'Steam is open, so the rows are off' "$W/gfr16.log" \
  && say ok "game fix row: without files only, Steam open puts the files in with the rows off, as before" || say FAIL "game fix row: Steam open ($(tail -2 "$W/gfr16.log"))"
gfr --restore > /dev/null 2>&1
printf '"UserLocalConfigStore"\n{\n\t"Software" { "Valve" { "Steam" { "apps" {\n\t\t"4084710"\n\t\t{\n\t\t\t"LaunchOptions"\t\t"NOTPROTON_MGF_ENGINE=1 NOTPROTON_MGF_GAME_FIX=1 MTL_HUD_ENABLED=1 %%command%%"\n\t\t}\n\t} } } }\n}\n' > "$gvdf"
gvdf2="$(cat "$gvdf")"
[ "$(gfrsw)" = on ] && gfrfiles=1 gfro --install --plugin > "$W/gfr17.log" 2>&1 && [ "$(gfrst)" = installed ] && [ "$(gfrsw)" = on ] \
  && [ -f "$gplug/mgf-game-fixes/4084710/fix.txt" ] && [ "$(cat "$gvdf")" = "$gvdf2" ] \
  && say ok "game fix row: with every switch there, --status says so, and files only goes in with Steam and NotProton open" || say FAIL "game fix row: files only ($(gfrsw), $(gfrst), $(tail -2 "$W/gfr17.log"))"
gfr --restore > /dev/null 2>&1; printf '%s\n' "$gvdf0" > "$gvdf"
# An install from before the Engine fixes row came with the fix: the game's note names the Game fix row
# alone, and that row's switch is the only one an install put in. It reads half, and the next install
# brings the row and switches it on, once.
gfr --install --plugin > /dev/null 2>&1
sed -i '' 's/^# shared rows: .*/# shared rows: NOTPROTON_MGF_GAME_FIX/' "$gplug/mgf-4084710.uses"
sed -i '' '/^NOTPROTON_MGF_ENGINE=/d' "$gc/.mgf-notproton-plugins-switched"
sed -i '' 's/NOTPROTON_MGF_ENGINE=1 //' "$gvdf"
[ "$(gfrst)" = half ] && gfr > "$W/gfr13.log" 2>&1 && [ "$(gfrst)" = installed ] && [ "$(gfrway)" = plugin ] \
  && /usr/bin/grep -q 'a row new to this fix, switched on in the game.s launch options: NOTPROTON_MGF_ENGINE=1' "$W/gfr13.log" \
  && /usr/bin/grep -q 'NOTPROTON_MGF_ENGINE=1 NOTPROTON_MGF_GAME_FIX=1 MTL_HUD_ENABLED=1 %command%' "$gvdf" \
  && say ok "game fix row: an install from before the Engine fixes row came with it is half, and the next one brings the row and switches it on" \
  || say FAIL "game fix row: Engine fixes row gained ($(gfrst), $(tail -3 "$W/gfr13.log"))"
sed -i '' 's/NOTPROTON_MGF_ENGINE=1 //' "$gvdf"
gfr > "$W/gfr14.log" 2>&1; [ "$(gfrst)" = installed ] && ! /usr/bin/grep -q 'NOTPROTON_MGF_ENGINE=1' "$gvdf" \
  && say ok "game fix row: the Engine fixes row the player switched off stays off at the next install" || say FAIL "game fix row: switched off row turned on again ($(gfrst))"
gfr --restore > /dev/null 2>&1; [ "$(cat "$gvdf")" = "$gvdf0" ] || say FAIL "game fix row: launch options after the gained row's restore"
# The player had switched the Engine fixes row on in NotProton before the fix was installed (the game
# does not start without it): a restore leaves that switch as it was.
sed -i '' 's/MTL_HUD_ENABLED=1 %command%/NOTPROTON_MGF_ENGINE=1 MTL_HUD_ENABLED=1 %command%/' "$gvdf"; gvdf1="$(cat "$gvdf")"
gfr --install --plugin > /dev/null 2>&1 && [ "$(gfrst)" = installed ] && /usr/bin/grep -q 'NOTPROTON_MGF_GAME_FIX=1 ' "$gvdf" \
  && gfr --restore > /dev/null 2>&1 && [ "$(gfrst)" = absent ] && [ "$(cat "$gvdf")" = "$gvdf1" ] \
  && say ok "game fix row: an Engine fixes switch the player had put in before is left as it was by a restore" \
  || say FAIL "game fix row: the player's own Engine fixes switch ($(gfrst), $(/usr/bin/grep LaunchOptions "$gvdf"))"
printf '%s\n' "$gvdf0" > "$gvdf"
# The shared row is for NotProton's Rosetta tools: on its FEX tool the fix would be in place and never loaded.
printf '27.0.0.41303-fex\nCrossOver Preview 27.0.0.41303 - FEX\n' > "$gc/notproton-build"
! gfr --install --plugin > "$W/gfr8.log" 2>&1 && [ "$(/usr/bin/grep -c 'NotProton FEX tool' "$W/gfr8.log")" = 1 ] && [ ! -e "$gplug/mgf-game-fixes" ] && [ "$(cat "$gvdf")" = "$gvdf0" ] \
  && say ok "game fix row: refused for a game on NotProton's FEX tool, nothing written" || say FAIL "game fix row: FEX tool ($(tail -2 "$W/gfr8.log"))"
printf '27.0.0.41303-fex\nCrossOver Preview 27.0.0.41303 - Rosetta\n' > "$gc/notproton-build"
gfr --install --plugin > /dev/null 2>&1
printf '27.0.0.41303-fex\nCrossOver Preview 27.0.0.41303 - FEX\n' > "$gc/notproton-build"
[ "$(gfrst)" = half ] && [ "$(gfr --status 2>&1 | /usr/bin/grep -c 'FEX tool now')" = 1 ] \
  && say ok "game fix row: installed, then the game moved to the FEX tool: half, and it says the fix is not loaded there" || say FAIL "game fix row: moved to FEX ($(gfrst))"
printf '27.0.0.41303-fex\nCrossOver Preview 27.0.0.41303 - Rosetta\n' > "$gc/notproton-build"
[ "$(gfrst)" = installed ] && gfr --restore > /dev/null 2>&1 && [ "$(gfrst)" = absent ] && say ok "game fix row: back on a Rosetta tool it is installed again" || say FAIL "game fix row: back on Rosetta ($(gfrst))"
# The tool is asked of Steam first (config.vdf, CompatToolMapping: the game's entry, else "0"), against the row's own
# "tools" patterns: the prefix's record goes stale when the game's tool is changed and the game not started since.
gcfg="$gsteam/config/config.vdf"; mkdir -p "$(dirname "$gcfg")"
gmap() { printf '"InstallConfigStore"\n{\n\t"Software" { "Valve" { "Steam" {\n\t\t"CompatToolMapping"\n\t\t{\n\t\t\t"0"\n\t\t\t{\n\t\t\t\t"name"\t\t"notproton-fex-rosetta-41303"\n\t\t\t\t"config"\t\t""\n\t\t\t\t"priority"\t\t"75"\n\t\t\t}\n%s\t\t}\n\t} } }\n}\n' "$1" > "$gcfg"; }
gown() { printf '\t\t\t"4084710"\n\t\t\t{\n\t\t\t\t"name"\t\t"%s"\n\t\t\t\t"config"\t\t""\n\t\t\t\t"priority"\t\t"250"\n\t\t\t}\n' "$1"; }
gmap "$(gown notproton-fex-41303)"
! gfr --install --plugin > "$W/gfr9.log" 2>&1 && [ "$(/usr/bin/grep -c 'under the tool notproton-fex-41303' "$W/gfr9.log")" = 1 ] && [ ! -e "$gplug/mgf-game-fixes" ] \
  && [ "$(gfr --status 2>/dev/null | /usr/bin/grep -cx 'tool: notproton-fex-41303')" = 1 ] \
  && say ok "game fix row: refused for a game Steam maps to NotProton's FEX tool, which it names, though the prefix was built for Rosetta" || say FAIL "game fix row: mapped to FEX ($(tail -2 "$W/gfr9.log"))"
printf '27.0.0.41303-fex\nCrossOver Preview 27.0.0.41303 - FEX\n' > "$gc/notproton-build"; gmap ""
gfr --install --plugin > "$W/gfr10.log" 2>&1 && [ "$(gfrst)" = installed ] && [ "$(gfr --status 2>/dev/null | /usr/bin/grep -cx 'tool: notproton-fex-rosetta-41303')" = 1 ] \
  && say ok "game fix row: installed for a game on Steam's default, a Rosetta tool, though the prefix's record still says FEX" || say FAIL "game fix row: stale record ($(gfrst), $(tail -2 "$W/gfr10.log"))"
gmap "$(gown notproton-preview-41303)"
[ "$(gfrst)" = installed ] && [ "$(/usr/bin/grep -c '^tools = notproton-preview\*$' "$gplug/mgf-shared.conf")" = 2 ] \
  && [ "$(gfr --status 2>/dev/null | /usr/bin/grep -cx 'tool: notproton-preview-41303')" = 1 ] \
  && say ok "game fix row: installed under NotProton's x86 CrossOver Preview Rosetta tool (notproton-preview-*)" || say FAIL "game fix row: Preview Rosetta tool ($(gfrst))"
gmap "$(gown notproton-26.3)"
[ "$(gfrst)" = installed ] && [ "$(/usr/bin/grep -c '^tools = notproton-26\*$' "$gplug/mgf-shared.conf")" = 1 ] && [ "$(/usr/bin/grep -c '^tools = ' "$gplug/mgf-shared.conf")" = 5 ] \
  && say ok "game fix row: installed under NotProton's CrossOver 26 tool, which the row is for too" || say FAIL "game fix row: CrossOver 26 tool ($(gfrst))"
gfr --restore > /dev/null 2>&1
# A game never started: nothing of NotProton beside where its prefix will be. Steam's mapping to a
# NotProton tool is enough; with no mapping and no record there is nothing to go by.
rm -f "$gc/notproton-build"; gmap ""
gfr --install --plugin > "$W/gfr11.log" 2>&1 && [ "$(gfrst)" = installed ] && [ "$(gfrway)" = plugin ] && [ -f "$gplug/mgf-game-fixes/4084710/fix.txt" ] \
  && say ok "game fix row: installed before the game's first start, for a game Steam maps to a NotProton tool" || say FAIL "game fix row: before the first start ($(gfrst), $(tail -2 "$W/gfr11.log"))"
gfr --restore > /dev/null 2>&1; rm -f "$gcfg"
! gfr --install --plugin > "$W/gfr12.log" 2>&1 && /usr/bin/grep -q 'choose a NotProton tool for the game in Steam, or run the game once with one' "$W/gfr12.log" && [ ! -e "$gplug/mgf-game-fixes" ] \
  && say ok "game fix row: refused for a game never started that Steam maps to no tool, and says what to do" || say FAIL "game fix row: no tool, no prefix ($(tail -2 "$W/gfr12.log"))"
printf '27.0.0.41303-fex\nCrossOver Preview 27.0.0.41303 - Rosetta\n' > "$gc/notproton-build"
g="$W/rayman"
! HOME="$gh" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 /bin/bash "$gfix/install-rayman-retold-fix.sh" "$g" --install --plugin > "$W/gfr7.log" 2>&1 \
  && /usr/bin/grep -q 'not in a Steam library' "$W/gfr7.log" && [ "$(st install-rayman-retold-fix.sh "$g")" = absent ] \
  && say ok "game fix row: a copy outside a Steam library is refused, and goes beside the game as before" || say FAIL "game fix row: no library ($(tail -2 "$W/gfr7.log"))"

# The same second way for the other fixes that have it, each in the Steam library and NotProton of the test above.
# The row a game is written into, and the one its executables call for: a game opened by a
# launcher has its executables named in the second row's "processes", where NotProton loads into
# them and not into what Steam starts; any other uses the first.
rowof() { /usr/bin/awk -v a="apps = $1" '/^\[/ { id = substr($0, 2, length($0) - 2) } $0 == a { print id }' "$gplug/mgf-shared.conf"; }
rowfor() {
  local e="${1%%,*}"
  /usr/bin/awk -v p="processes = $e" '/^\[/ { id = substr($0, 2, length($0) - 2) } $0 == p { print id; f = 1; exit } END { if (!f) print "NOTPROTON_MGF_GAME_FIX" }' "$FIX/np-plugin-shared.conf"
}
rowcycle() { # <label> <installer> <app id> <install dir> <folder of the exe, from the game's> <exe> <carrier> <proxy> <fix.txt's executables> <marker>...
  local label="$1" sh="$2" app="$3" dir="$4" sub="$5" exe="$6" carrier="$7" proxy="$8" exes="$9"; shift 9
  local game="$gl/common/$dir" bin own="$W/gfr/own-$app.dll" before
  bin="$game${sub:+/$sub}"
  mkdir -p "$bin" "$gl/compatdata/$app/pfx/drive_c"; : > "$bin/$exe"; fake "$FIX/$proxy" "$bin/$carrier" "$@"; cp "$bin/$carrier" "$own"
  printf '"AppState"\n{\n\t"appid"\t\t"%s"\n\t"installdir"\t\t"%s"\n}\n' "$app" "$dir" > "$gl/appmanifest_$app.acf"
  printf '27.0.0.41303-fex\nCrossOver Preview 27.0.0.41303 - Rosetta\n' > "$gl/compatdata/$app/notproton-build"
  cp "$FIX/$sh" "$FIX/$proxy" "$gfix/"
  # What the installer names beside itself, as the app carries it.
  for n in $(/usr/bin/grep -oE '\$HERE/[A-Za-z0-9._-]+' "$FIX/$sh" | sed 's|\$HERE/||' | sort -u); do [ -e "$gfix/$n" ] || [ ! -f "$FIX/$n" ] || cp "$FIX/$n" "$gfix/$n"; done
  /usr/bin/perl -0pi -e 's/(\t\} \} \} \}\n\}\n)$/\t\t"'"$app"'"\n\t\t{\n\t\t\t"LaunchOptions"\t\t"%command%"\n\t\t}\n$1/' "$gvdf"
  before="$(cat "$gvdf")"
  rrun() { HOME="$gh" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1 /bin/bash "$gfix/$sh" "$game" "$@"; }
  rst() { rrun --status 2>/dev/null | /usr/bin/grep -E '^(installed|outdated|absent|half|broken)$' | tail -1; }
  rway() { rrun --status 2>/dev/null | /usr/bin/sed -n 's/^way: //p'; }
  g="$bin"
  [ "$(rst)" = absent ] && say ok "$label by the row: absent before" || say FAIL "$label by the row: absent before ($(rst))"
  rrun --install --plugin > "$W/$label.row1.log" 2>&1 && [ "$(rst)" = installed ] && [ "$(rway)" = plugin ] \
    && cmp -s "$gplug/mgf-game-fixes/$app/mgf-$proxy" "$FIX/$proxy" && /usr/bin/grep -qx "$exes|mgf-$proxy" "$gplug/mgf-game-fixes/$app/fix.txt" \
    && /usr/bin/grep -qx "apps = $app" "$gplug/mgf-shared.conf" \
    && [ "$(rowof "$app")" = "$(rowfor "$exes")" ] && /usr/bin/grep -q "$(rowfor "$exes")=1 " "$gvdf" \
    && { ! /usr/bin/grep -qE "^(improves|needed_for) = $app " "$FIX/np-plugin-shared.conf" || /usr/bin/grep -qE "^(improves|needed_for) = $app " "$gplug/mgf-shared.conf"; } \
    && /usr/bin/grep -q "\"$app\"" "$gvdf" && [ "$(cat "$gvdf")" != "$before" ] && cmp -s "$bin/$carrier" "$own" && [ ! -e "$bin/${carrier%.dll}_real.dll" ] \
    && say ok "$label by the row: installed under its app id, on its page alone, switched on, the game's own DLL untouched" \
    || say FAIL "$label by the row: install ($(rst) $(rway), $(tail -2 "$W/$label.row1.log"))"
  rrun --install --folder > "$W/$label.row2.log" 2>&1 && [ "$(rst)" = installed ] && [ "$(rway)" = folder ] && cmp -s "$bin/$carrier" "$FIX/$proxy" \
    && cmp -s "$bin/${carrier%.dll}_real.dll" "$own" && [ ! -e "$gplug/mgf-game-fixes/$app" ] && [ "$(cat "$gvdf")" = "$before" ] \
    && say ok "$label by the row: installing beside the game takes the row's way out first" || say FAIL "$label by the row: to the folder ($(rst) $(rway), $(tail -2 "$W/$label.row2.log"))"
  rrun --install --plugin > "$W/$label.row3.log" 2>&1 && [ "$(rst)" = installed ] && [ "$(rway)" = plugin ] && cmp -s "$bin/$carrier" "$own" \
    && [ ! -e "$bin/${carrier%.dll}_real.dll" ] \
    && say ok "$label by the row: installing by the row takes the proxy out first" || say FAIL "$label by the row: to the row ($(rst) $(rway), $(tail -2 "$W/$label.row3.log"))"
  rrun --restore > "$W/$label.row4.log" 2>&1 && [ "$(rst)" = absent ] && cmp -s "$bin/$carrier" "$own" && [ ! -e "$gplug/mgf-game-fixes/$app" ] \
    && [ "$(cat "$gvdf")" = "$before" ] \
    && say ok "$label by the row: restore takes it out and gives the launch options back" || say FAIL "$label by the row: restore ($(rst), $(tail -2 "$W/$label.row4.log"))"
}
rowcycle mk11 install-mk11-fix.sh 976310 "Mortal Kombat 11" Binaries/Retail MK11_DX12.exe amd_ags_x64.dll amd_ags_x64-mk11.dll "MK11_DX12.exe,MK11.exe" mk11-face-fix.log
rowcycle gow install-gow-fix.sh 1593500 GodOfWar "" GoW.exe libSceJobManager.dll libSceJobManager-gow.dll GoW.exe gow-depth-fix.log
rowcycle w3 install-w3-fix.sh 292030 "The Witcher 3" bin/x64_dx12 witcher3.exe amd_fidelityfx_loader_dx12.dll amd_fidelityfx_loader_dx12-w3.dll witcher3.exe w3-streamout-fix.log
# The fixes that hook and keep nothing beside themselves (app ids of the test's own where Steam's is not written here).
rowcycle tmnt install-tmnt-fix.sh 2996040 "TMNT Splintered Fate" "" TMNTSF.exe fmod.dll fmod-tmnt.dll TMNTSF.exe d3d12-guards.log rootsig-guard.log
mkdir -p "$gl/common/Tormented Souls 2"; : > "$gl/common/Tormented Souls 2/TormentedSouls2.exe"
rowcycle tormented install-tormented-fix.sh 990001 "Tormented Souls 2" TormentedSouls2/Binaries/Win64 TormentedSouls2.exe OpenColorIO_2_3.dll OpenColorIO_2_3-tormented.dll TormentedSouls2-Win64-Shipping.exe d3d12-guards.log
rowcycle ctl install-ctl-fix.sh 3669870 "CONTROL Resonant" "" CONTROLResonant.exe PxFoundation_x64.dll PxFoundation_x64-ctl.dll CONTROLResonant.exe ctl-window-fix.log
rowcycle resonance install-resonance-fix.sh 990002 "Resonance" "" Resonance.exe NvCloth_x64.dll NvCloth_x64-resonance.dll Resonance.exe
rowcycle buckshot install-buckshot-fix.sh 990003 "Buckshot Roulette" "" "Buckshot Roulette.exe" steam_api64.dll steam_api64-buckshot.dll "Buckshot Roulette.exe" godot-crossover-fix.log
rowcycle gowr install-gowr-triggers.sh 990004 "GodOfWarRagnarok" "" GoWR.exe bink2w64.dll bink2w64-gowr.dll GoWR.exe gowr-triggers.log
rowcycle unreal install-runtime-fix.sh 2584270 "Sparta" Engine/Binaries/ThirdParty/Ogg/Win64/VS2015 MortalShell2-Win64-Shipping.exe libogg_64.dll libogg_64.dll "MortalShell2-Win64-Shipping.exe,BeastOfReincarnation-Win64-Shipping.exe,Iris-Win64-Shipping.exe,Chronos-Win64-Shipping.exe,CotW-Win64-Shipping.exe,TownToCity-Win64-Shipping.exe" ue5-runtime-fix.log ue5-vpx-cpupath.log electra-probe.log electra-h264-fix.log ue5-media-fix.log
# The video bridges: the reader they load beside themselves goes along.
rowcycle p5s install-p5s-bridge.sh 1382330 "P5S" "" game.exe amd_ags_x64.dll amd_ags_x64.dll game.exe p5s-video-bridge.log mf-observe.log
rowcycle nioh install-nioh-bridge.sh 990005 "Nioh" "" nioh.exe GfeSDK.dll GfeSDK.dll "nioh.exe,nioh2.exe" p5s-video-bridge.log
rowcycle wo3u install-wo3u-bridge.sh 990006 "WO3U" "" WO3U.exe steam_api64.dll steam_api64-wo3u.dll WO3U.exe p5s-video-bridge.log
rowcycle nioh3 install-nioh3-bridge.sh 990007 "Nioh3" "" Nioh3.exe amd_ags_x64.dll amd_ags_x64-nioh3.dll Nioh3.exe dwo-video-bridge.log
rowcycle aot3 install-aot3-fix.sh 4517540 "AOT3_Demo" "" AOT3_Demo.exe amd_ags_x64.dll amd_ags_x64-nioh3.dll AOT3_Demo.exe dwo-video-bridge.log
rowcycle aot3full install-aot3-fix.sh 2916700 "AOT3" "" AOT3.exe amd_ags_x64.dll amd_ags_x64-nioh3.dll AOT3.exe dwo-video-bridge.log
rowcycle wolong install-dwo-bridge.sh 990008 "WoLong" "" WoLong.exe libxess.dll libxess.dll "DWORIGINS.exe,WoLong.exe" dwo-video-bridge.log
rowcycle dmc5 install-re-vc1-fix.sh 990009 "Devil May Cry 5" "" DevilMayCry5.exe amd_ags_x64.dll amd_ags_x64-dmc5.dll "DevilMayCry5.exe,re2.exe,re3.exe" mgvf-mf-fallback.log
# Nioh 3's marker: the bridge asks the fix's own reader first only with this file beside it, and
# by the row "beside it" is NotProton's plugins folder. It was written beside the game alone.
n3() { HOME="$gh" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1 /bin/bash "$gfix/install-nioh3-bridge.sh" "$gl/common/Nioh3" "$@"; }
n3st() { n3 --status 2>/dev/null | /usr/bin/grep -E '^(installed|outdated|absent|half|broken)$' | tail -1; }
n3m="$gplug/mgf-game-fixes/990007/mgvf-own-decoder-first.txt"
n3 --install --plugin > "$W/nioh3.mark1.log" 2>&1 && [ "$(n3st)" = installed ] && /usr/bin/grep -q "own reader" "$n3m" \
  && [ ! -e "$gl/common/Nioh3/mgvf-own-decoder-first.txt" ] \
  && say ok "nioh3 by the row: the own-reader marker goes beside the fix, none beside the game" \
  || say FAIL "nioh3 by the row: the own-reader marker ($(n3st), $(tail -2 "$W/nioh3.mark1.log"))"
rm -f "$n3m"
[ "$(n3st)" = half ] && n3 --install --plugin > "$W/nioh3.mark2.log" 2>&1 && [ "$(n3st)" = installed ] && [ -f "$n3m" ] \
  && say ok "nioh3 by the row: without its marker it asks for the install again, which brings it" \
  || say FAIL "nioh3 by the row: a missing marker ($(n3st), $(tail -2 "$W/nioh3.mark2.log" 2>/dev/null))"
n3 --restore > "$W/nioh3.mark3.log" 2>&1 && [ "$(n3st)" = absent ] && [ ! -e "$gplug/mgf-game-fixes/990007" ] \
  || say FAIL "nioh3 by the row: restore after the marker test ($(n3st))"
# A.O.T. 3 DEMO: two DLLs in one game's folder (GFR_MORE). Nioh 3's bridge, and setcursorpos.dll with the game's import
# of SetCursorPos pointed at it, each on its own line of fix.txt; the bridge's marker beside them.
a3() { HOME="$gh" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1 /bin/bash "$gfix/install-aot3-fix.sh" "$gl/common/AOT3_Demo" "$@"; }
a3st() { a3 --status 2>/dev/null | /usr/bin/grep -E '^(installed|outdated|absent|half|broken)$' | tail -1; }
a3d="$gplug/mgf-game-fixes/4517540"
a3 --install --plugin > "$W/aot3.more1.log" 2>&1 && [ "$(a3st)" = installed ] \
  && /usr/bin/grep -qx 'AOT3_Demo.exe|mgf-amd_ags_x64-nioh3.dll' "$a3d/fix.txt" \
  && /usr/bin/grep -qx 'AOT3_Demo.exe|mgf-setcursorpos.dll|user32.dll:SetCursorPos' "$a3d/fix.txt" \
  && [ "$(/usr/bin/grep -vc '^#' "$a3d/fix.txt")" = 2 ] \
  && cmp -s "$a3d/mgf-setcursorpos.dll" "$FIX/setcursorpos.dll" && cmp -s "$a3d/mgf-amd_ags_x64-nioh3.dll" "$FIX/amd_ags_x64-nioh3.dll" \
  && cmp -s "$a3d/mgvf-asf-reader.dll" "$FIX/mgvf-asf-reader.dll" && /usr/bin/grep -q "own reader" "$a3d/mgvf-own-decoder-first.txt" \
  && [ ! -e "$gl/common/AOT3_Demo/mgvf-own-decoder-first.txt" ] && [ ! -e "$gl/common/AOT3_Demo/amd_ags_x64_real.dll" ] \
  && say ok "aot3 by the row: the bridge and the SetCursorPos fix in one folder, each on its line of fix.txt, the marker beside them" \
  || say FAIL "aot3 by the row: two DLLs ($(a3st), $(tail -2 "$W/aot3.more1.log"))"
rm -f "$a3d/mgf-setcursorpos.dll"
[ "$(a3st)" = half ] && a3 --install --plugin > "$W/aot3.more2.log" 2>&1 && [ "$(a3st)" = installed ] && cmp -s "$a3d/mgf-setcursorpos.dll" "$FIX/setcursorpos.dll" \
  && say ok "aot3 by the row: without the SetCursorPos fix it reads half, and installing again brings it" \
  || say FAIL "aot3 by the row: a missing second DLL ($(a3st), $(tail -2 "$W/aot3.more2.log" 2>/dev/null))"
a3 --restore > "$W/aot3.more3.log" 2>&1 && [ "$(a3st)" = absent ] && [ ! -e "$a3d" ] \
  && say ok "aot3 by the row: restore takes both DLLs out with the folder" || say FAIL "aot3 by the row: restore ($(a3st), $(tail -2 "$W/aot3.more3.log"))"
# The full game: the same two lines under its own executable and app id, and not the demo's.
a3f() { HOME="$gh" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1 /bin/bash "$gfix/install-aot3-fix.sh" "$gl/common/AOT3" "$@"; }
a3fst() { a3f --status 2>/dev/null | /usr/bin/grep -E '^(installed|outdated|absent|half|broken)$' | tail -1; }
a3fd="$gplug/mgf-game-fixes/2916700"
a3f --install --plugin > "$W/aot3full.more1.log" 2>&1 && [ "$(a3fst)" = installed ] \
  && [ "$(/usr/bin/grep -v '^#' "$a3fd/fix.txt")" = "$(printf '%s\n' 'AOT3.exe|mgf-amd_ags_x64-nioh3.dll' 'AOT3.exe|mgf-setcursorpos.dll|user32.dll:SetCursorPos')" ] \
  && cmp -s "$a3fd/mgf-setcursorpos.dll" "$FIX/setcursorpos.dll" && /usr/bin/grep -q "own reader" "$a3fd/mgvf-own-decoder-first.txt" \
  && [ ! -e "$a3d" ] && [ ! -e "$gl/common/AOT3/amd_ags_x64_real.dll" ] \
  && say ok "aot3full by the row: fix.txt names AOT3.exe alone, for the bridge and the SetCursorPos fix, under the full game's app id" \
  || say FAIL "aot3full by the row: two DLLs ($(a3fst), $(tail -2 "$W/aot3full.more1.log"))"
a3f --restore > "$W/aot3full.more2.log" 2>&1 && [ "$(a3fst)" = absent ] && [ ! -e "$a3fd" ] \
  && say ok "aot3full by the row: restore takes it out" || say FAIL "aot3full by the row: restore ($(a3fst), $(tail -2 "$W/aot3full.more2.log"))"
# Nioh 2 and Nioh have the bridge and the cursor fix by the row, each on its line of fix.txt, the
# cursor's under the game's own executable alone (2026-12-09).
rowcycle nioh2 install-nioh-bridge.sh 990012 "Nioh2" "" nioh2.exe GfeSDK.dll GfeSDK.dll "nioh.exe,nioh2.exe" p5s-video-bridge.log
n2() { HOME="$gh" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1 /bin/bash "$gfix/install-nioh-bridge.sh" "$gl/common/Nioh2" "$@"; }
n2st() { n2 --status 2>/dev/null | /usr/bin/grep -E '^(installed|outdated|absent|half|broken)$' | tail -1; }
n2d="$gplug/mgf-game-fixes/990012"
n2 --install --plugin > "$W/nioh2.more1.log" 2>&1 && [ "$(n2st)" = installed ] \
  && [ "$(/usr/bin/grep -v '^#' "$n2d/fix.txt")" = "$(printf '%s\n' 'nioh.exe,nioh2.exe|mgf-GfeSDK.dll' 'nioh2.exe|mgf-setcursorpos.dll|user32.dll:SetCursorPos')" ] \
  && cmp -s "$n2d/mgf-setcursorpos.dll" "$FIX/setcursorpos.dll" && cmp -s "$n2d/mgf-GfeSDK.dll" "$FIX/GfeSDK.dll" \
  && say ok "nioh2 by the row: the bridge and the SetCursorPos fix, each on its line of fix.txt" || say FAIL "nioh2 by the row: two DLLs ($(n2st), $(tail -2 "$W/nioh2.more1.log"))"
rm -f "$n2d/mgf-setcursorpos.dll"
[ "$(n2st)" = half ] && n2 --install --plugin > "$W/nioh2.more2.log" 2>&1 && [ "$(n2st)" = installed ] && cmp -s "$n2d/mgf-setcursorpos.dll" "$FIX/setcursorpos.dll" \
  && say ok "nioh2 by the row: without the SetCursorPos fix it reads half, and installing again brings it" \
  || say FAIL "nioh2 by the row: a missing second DLL ($(n2st), $(tail -2 "$W/nioh2.more2.log" 2>/dev/null))"
n2 --restore > "$W/nioh2.more3.log" 2>&1 && [ "$(n2st)" = absent ] && [ ! -e "$n2d" ] \
  && say ok "nioh2 by the row: restore takes both DLLs out with the folder" || say FAIL "nioh2 by the row: restore ($(n2st), $(tail -2 "$W/nioh2.more3.log"))"
n1() { HOME="$gh" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1 /bin/bash "$gfix/install-nioh-bridge.sh" "$gl/common/Nioh" "$@"; }
n1st() { n1 --status 2>/dev/null | /usr/bin/grep -E '^(installed|outdated|absent|half|broken)$' | tail -1; }
n1d="$gplug/mgf-game-fixes/990005"
n1 --install --plugin > "$W/nioh.more1.log" 2>&1 && [ "$(n1st)" = installed ] \
  && [ "$(/usr/bin/grep -v '^#' "$n1d/fix.txt")" = "$(printf '%s\n' 'nioh.exe,nioh2.exe|mgf-GfeSDK.dll' 'nioh.exe|mgf-setcursorpos.dll|user32.dll:SetCursorPos')" ] \
  && cmp -s "$n1d/mgf-setcursorpos.dll" "$FIX/setcursorpos.dll" \
  && say ok "nioh by the row: the bridge and the SetCursorPos fix, the cursor's line under nioh.exe" || say FAIL "nioh by the row: two DLLs ($(n1st), $(tail -2 "$W/nioh.more1.log"))"
n1 --restore > "$W/nioh.more2.log" 2>&1 && [ "$(n1st)" = absent ] || say FAIL "nioh by the row: restore after the cursor test ($(n1st))"
# Wo Long and DYNASTY WARRIORS: ORIGINS, from the same installer, have the bridge and the cursor
# fix by the row, each on its line of fix.txt, the cursor's under the game's own executable
# (2026-12-10).
wl() { HOME="$gh" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1 /bin/bash "$gfix/install-dwo-bridge.sh" "$gl/common/WoLong" "$@"; }
wlst() { wl --status 2>/dev/null | /usr/bin/grep -E '^(installed|outdated|absent|half|broken)$' | tail -1; }
wld="$gplug/mgf-game-fixes/990008"
wl --install --plugin > "$W/wolong.more1.log" 2>&1 && [ "$(wlst)" = installed ] \
  && [ "$(/usr/bin/grep -v '^#' "$wld/fix.txt")" = "$(printf '%s\n' 'DWORIGINS.exe,WoLong.exe|mgf-libxess.dll' 'WoLong.exe|mgf-setcursorpos.dll|user32.dll:SetCursorPos')" ] \
  && cmp -s "$wld/mgf-setcursorpos.dll" "$FIX/setcursorpos.dll" && cmp -s "$wld/mgf-libxess.dll" "$FIX/libxess.dll" \
  && say ok "wolong by the row: the bridge and the SetCursorPos fix, each on its line of fix.txt" || say FAIL "wolong by the row: two DLLs ($(wlst), $(tail -2 "$W/wolong.more1.log"))"
rm -f "$wld/mgf-setcursorpos.dll"
[ "$(wlst)" = half ] && wl --install --plugin > "$W/wolong.more2.log" 2>&1 && [ "$(wlst)" = installed ] && cmp -s "$wld/mgf-setcursorpos.dll" "$FIX/setcursorpos.dll" \
  && say ok "wolong by the row: without the SetCursorPos fix it reads half, and installing again brings it" \
  || say FAIL "wolong by the row: a missing second DLL ($(wlst), $(tail -2 "$W/wolong.more2.log" 2>/dev/null))"
wl --restore > "$W/wolong.more3.log" 2>&1 && [ "$(wlst)" = absent ] && [ ! -e "$wld" ] \
  && say ok "wolong by the row: restore takes both DLLs out with the folder" || say FAIL "wolong by the row: restore ($(wlst), $(tail -2 "$W/wolong.more3.log"))"
rowcycle dwo install-dwo-bridge.sh 990013 "DWORIGINS" "" DWORIGINS.exe libxess.dll libxess.dll "DWORIGINS.exe,WoLong.exe" dwo-video-bridge.log
dw() { HOME="$gh" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1 /bin/bash "$gfix/install-dwo-bridge.sh" "$gl/common/DWORIGINS" "$@"; }
dwst() { dw --status 2>/dev/null | /usr/bin/grep -E '^(installed|outdated|absent|half|broken)$' | tail -1; }
dwd="$gplug/mgf-game-fixes/990013"
dw --install --plugin > "$W/dwo.more1.log" 2>&1 && [ "$(dwst)" = installed ] \
  && [ "$(/usr/bin/grep -v '^#' "$dwd/fix.txt")" = "$(printf '%s\n' 'DWORIGINS.exe,WoLong.exe|mgf-libxess.dll' 'DWORIGINS.exe|mgf-setcursorpos.dll|user32.dll:SetCursorPos')" ] \
  && cmp -s "$dwd/mgf-setcursorpos.dll" "$FIX/setcursorpos.dll" && cmp -s "$dwd/mgf-libxess.dll" "$FIX/libxess.dll" \
  && say ok "dwo by the row: the bridge and the SetCursorPos fix, under the game's own executable" || say FAIL "dwo by the row: two DLLs ($(dwst), $(tail -2 "$W/dwo.more1.log"))"
dw --restore > "$W/dwo.more2.log" 2>&1 && [ "$(dwst)" = absent ] || say FAIL "dwo by the row: restore after the cursor test ($(dwst))"
# Nioh 3 has the bridge and the cursor fix by the row, each on its line of fix.txt (2026-12-09).
n3d="$gplug/mgf-game-fixes/990007"
n3 --install --plugin > "$W/nioh3.more.log" 2>&1 && [ "$(n3st)" = installed ] \
  && [ "$(/usr/bin/grep -v '^#' "$n3d/fix.txt")" = "$(printf '%s\n' 'Nioh3.exe|mgf-amd_ags_x64-nioh3.dll' 'Nioh3.exe|mgf-setcursorpos.dll|user32.dll:SetCursorPos')" ] \
  && cmp -s "$n3d/mgf-setcursorpos.dll" "$FIX/setcursorpos.dll" && cmp -s "$n3d/mgf-amd_ags_x64-nioh3.dll" "$FIX/amd_ags_x64-nioh3.dll" \
  && say ok "nioh3 by the row: the bridge and the SetCursorPos fix, each on its line of fix.txt" || say FAIL "nioh3 by the row: two DLLs ($(n3st), $(tail -2 "$W/nioh3.more.log"))"
rm -f "$n3d/mgf-setcursorpos.dll"
[ "$(n3st)" = half ] && n3 --install --plugin > "$W/nioh3.more2.log" 2>&1 && [ "$(n3st)" = installed ] && cmp -s "$n3d/mgf-setcursorpos.dll" "$FIX/setcursorpos.dll" \
  && say ok "nioh3 by the row: without the SetCursorPos fix it reads half, and installing again brings it" \
  || say FAIL "nioh3 by the row: a missing second DLL ($(n3st), $(tail -2 "$W/nioh3.more2.log" 2>/dev/null))"
n3 --restore > /dev/null 2>&1; [ "$(n3st)" = absent ] || say FAIL "nioh3 by the row: restore after the aot3 test ($(n3st))"
# The second row's names: an installer has all of its executables there or none, since a game
# uses one row, and NotProton reads 8 processes from a row.
lrow() { /usr/bin/awk '/^\[/ { id = $0 } /^processes = / { sub(/^processes = /, ""); print id " " $0 }' "$FIX/np-plugin-shared.conf"; }
lmost="$(lrow | /usr/bin/cut -d' ' -f1 | sort | uniq -c | sort -rn | /usr/bin/awk 'NR == 1 { print $1 }')"
lbad=""
for f in "$FIX"/install-*.sh; do
  e="$(/usr/bin/sed -n 's/^[[:space:]]*gfr_setup "[^"]*" "\([^"$]*\)".*/\1/p' "$f" | head -1)"; [ -n "$e" ] || continue
  # The rows its executables are named in: one row for all of them, or none for any.
  rows="$(printf '%s\n' "$e" | tr ',' '\n' | while IFS= read -r x; do r="$(lrow | /usr/bin/awk -v x="$x" '{ id = $1; sub(/^[^ ]+ /, "") } tolower($0) == tolower(x) { print id }')"; echo "${r:-none}"; done | sort -u | /usr/bin/grep -c .)"
  [ "$rows" = 1 ] || lbad="$lbad $(basename "$f")"
done
[ -z "$lbad" ] && [ "${lmost:-0}" -ge 1 ] && [ "${lmost:-0}" -le 8 ] && [ "$(lrow | /usr/bin/cut -d' ' -f2- | sort | uniq -d | /usr/bin/grep -c .)" = 0 ] \
  && lrow | /usr/bin/grep -q ' CotW-Win64-Shipping.exe$' && lrow | /usr/bin/grep -q ' TormentedSouls2-Win64-Shipping.exe$' && lrow | /usr/bin/grep -q ' nioh.exe$' && lrow | /usr/bin/grep -q ' witcher3.exe$' \
  && lrow | /usr/bin/grep -q ' KINGDOM HEARTS Dream Drop Distance.exe$' && lrow | /usr/bin/grep -q ' KINGDOM HEARTS HD 1.5+2.5 Launcher.exe$' \
  && say ok "game fix row: a row for games opened by a launcher names at most 8 processes, none twice, and each installer's executables are all in one such row or in none" \
  || say FAIL "game fix row: the launcher rows' names (most in a row: ${lmost:-0}; split:$lbad)"
p5g="$gl/common/P5S"; g="$p5g"
HOME="$gh" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1 /bin/bash "$gfix/install-p5s-bridge.sh" "$p5g" --install --plugin > /dev/null 2>&1 \
  && cmp -s "$gplug/mgf-game-fixes/1382330/mgvf-asf-reader.dll" "$FIX/mgvf-asf-reader.dll" && [ ! -e "$p5g/mgvf-asf-reader.dll" ] \
  && [ ! -e "$gplug/mgf-game-fixes/1382330/amd_ags_x64.dll" ] && [ -f "$gplug/mgf-game-fixes/1382330/mgf-amd_ags_x64.dll" ] \
  && say ok "p5s by the row: the reader is beside the fix in the plugins folder, the fix under a name the game's library does not have, none beside the game" \
  || say FAIL "p5s by the row: reader"
HOME="$gh" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 /bin/bash "$gfix/install-p5s-bridge.sh" "$p5g" --restore > /dev/null 2>&1
# Kingdom Hearts and NieR ride on a dinput8.dll the game does not have, with an override in the bottle: by the row they
# need neither. (Their way beside the game needs a bottle and CrossOver, which this test has not.)
rowonly() { # <label> <installer> <app id> <install dir> <exe> <proxy> <fix.txt's executables>
  local label="$1" sh="$2" app="$3" dir="$4" exe="$5" proxy="$6" exes="$7" game="$gl/common/$4" before
  mkdir -p "$game" "$gl/compatdata/$app/pfx/drive_c"; : > "$game/$exe"
  printf '"AppState"\n{\n\t"appid"\t\t"%s"\n\t"installdir"\t\t"%s"\n}\n' "$app" "$dir" > "$gl/appmanifest_$app.acf"
  printf '27.0.0.41303-fex\nCrossOver Preview 27.0.0.41303 - Rosetta\n' > "$gl/compatdata/$app/notproton-build"
  cp "$FIX/$sh" "$FIX/$proxy" "$gfix/"
  for n in $(/usr/bin/grep -oE '\$HERE/[A-Za-z0-9._-]+' "$FIX/$sh" | sed 's|\$HERE/||' | sort -u); do [ -e "$gfix/$n" ] || [ ! -f "$FIX/$n" ] || cp "$FIX/$n" "$gfix/$n"; done
  /usr/bin/perl -0pi -e 's/(\t\} \} \} \}\n\}\n)$/\t\t"'"$app"'"\n\t\t{\n\t\t\t"LaunchOptions"\t\t"%command%"\n\t\t}\n$1/' "$gvdf"
  before="$(cat "$gvdf")"; g="$game"
  o() { HOME="$gh" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1 /bin/bash "$gfix/$sh" "$game" "$@"; }
  o --install --plugin > "$W/$label.only1.log" 2>&1 && [ "$(o --status 2>/dev/null | /usr/bin/grep -cx 'way: plugin')" = 1 ] && [ "$(o --status 2>/dev/null | /usr/bin/grep -cx installed)" = 1 ] \
    && cmp -s "$gplug/mgf-game-fixes/$app/mgf-$proxy" "$FIX/$proxy" && /usr/bin/grep -qx "$exes|mgf-$proxy" "$gplug/mgf-game-fixes/$app/fix.txt" \
    && [ "$(ls -A "$game" | /usr/bin/grep -c .)" = 1 ] \
    && [ "$(rowof "$app")" = "$(rowfor "$exes")" ] && /usr/bin/grep -q "$(rowfor "$exes")=1 " "$gvdf" \
    && say ok "$label by the row: installed by the row that names its executables, with nothing put in the game's folder and no bottle asked for" || say FAIL "$label by the row: install ($(tail -2 "$W/$label.only1.log"))"
  o --restore > "$W/$label.only2.log" 2>&1; [ ! -e "$gplug/mgf-game-fixes/$app" ] && [ "$(cat "$gvdf")" = "$before" ] \
    && say ok "$label by the row: restore takes it out" || say FAIL "$label by the row: restore ($(tail -2 "$W/$label.only2.log"))"
  # The app names the game's Steam Play prefix (MGVF_BOTTLE) at every call. NieR's installer answered
  # for that prefix and left before it reached the row's part: no "plugin:" line, so no choice of way
  # in the app (2026-12-04). The way is named as the app names it too, by MGVF_FIX_WAY.
  touch "$gl/compatdata/$app/pfx/user.reg" "$gl/compatdata/$app/pfx/system.reg"
  ob() { MGVF_BOTTLE="$gl/compatdata/$app/pfx" o "$@"; }
  [ "$(ob --status 2>/dev/null | /usr/bin/grep -cx 'plugin: yes')" = 1 ] && [ "$(ob --status 2>/dev/null | /usr/bin/grep -cx absent)" = 1 ] \
    && MGVF_FIX_WAY=plugin ob --install > "$W/$label.only3.log" 2>&1 && [ "$(ob --status 2>/dev/null | /usr/bin/grep -cx 'way: plugin')" = 1 ] \
    && [ "$(ob --status 2>/dev/null | /usr/bin/grep -cx installed)" = 1 ] && [ "$(ls -A "$game" | /usr/bin/grep -c .)" = 1 ] \
    && say ok "$label with its Steam Play prefix named: the row's way is offered and taken" || say FAIL "$label with its prefix named ($(ob --status 2>&1 | tr '\n' ' '))"
  ob --restore > "$W/$label.only4.log" 2>&1; [ ! -e "$gplug/mgf-game-fixes/$app" ] && [ "$(cat "$gvdf")" = "$before" ] \
    && say ok "$label with its Steam Play prefix named: restore takes it out" || say FAIL "$label with its prefix named: restore ($(tail -2 "$W/$label.only4.log"))"
}
rowonly kh install-kh-bridge.sh 990010 "KINGDOM HEARTS" "KINGDOM HEARTS HD 1.5+2.5 Launcher.exe" dinput8-kh.dll "KINGDOM HEARTS Dream Drop Distance.exe,KINGDOM HEARTS HD 2.8 Launcher.exe,KINGDOM HEARTS FINAL MIX.exe,KINGDOM HEARTS Re_Chain of Memories.exe,KINGDOM HEARTS II FINAL MIX.exe,KINGDOM HEARTS Birth by Sleep FINAL MIX.exe,KINGDOM HEARTS Theater.exe,KINGDOM HEARTS HD 1.5+2.5 Launcher.exe"
rowonly nier install-nier-bridge.sh 990011 "NieR Replicant" "NieR Replicant ver.1.22474487139.exe" dinput8-nier.dll "NieR Replicant ver.1.22474487139.exe"
rowonly yakuza6 install-yakuza6-fix.sh 990040 "Yakuza 6" "Yakuza6.exe" dinput8-yakuza6.dll "Yakuza6.exe"
rowonly ayesha install-ayesha-bridge.sh 990041 "Atelier Ayesha DX" "Atelier_Ayesha.exe" dinput8-ayesha.dll "Atelier_Ayesha.exe,Atelier_Ayesha_EN.exe"
rowonly sop install-sop-bridge.sh 990042 "STRANGER OF PARADISE FINAL FANTASY ORIGIN" "SOPFFO.exe" dinput8-sop.dll "SOPFFO.exe"
# NieR by the row where MacGameFix's Video codecs row can load and is on for the game: the reader stays out. Where the
# row is switched off, or under NotProton's CrossOver 26 tool, whose GStreamer loads none of the row's plugins, it is back.
ncg="$gl/common/NieR Replicant"; ncd="$gplug/mgf-game-fixes/990011"
nccfg="$(cat "$gcfg")"; ncbefore="$(cat "$gvdf")"
mkdir -p "$gplug/mgf-gstreamer"; for n in libgstopus.dylib libgstvpx.dylib libgstlibav.dylib; do : > "$gplug/mgf-gstreamer/$n"; done
{ printf '[NOTPROTON_OPUS_VP9]\nlabel = Video codecs\ntools = notproton-fex*\ntools = notproton-preview*\n'
  for n in libgstopus.dylib libgstvpx.dylib libgstlibav.dylib; do printf 'requires = Library/Application Support/notproton/plugins/mgf-gstreamer/%s\n' "$n"; done; } > "$gplug/45-opus-vp9.conf"
nc() { HOME="$gh" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1 /bin/bash "$gfix/install-nier-bridge.sh" "$ncg" "$@"; }
ncown() { printf '\t\t\t"990011"\n\t\t\t{\n\t\t\t\t"name"\t\t"%s"\n\t\t\t\t"config"\t\t""\n\t\t\t\t"priority"\t\t"250"\n\t\t\t}\n' "$1"; }
# The switch as MacGameFix's pass for every game writes it.
ncon() { /usr/bin/perl -0pi -e 's/("990011"\s*\{\s*"LaunchOptions"\s*")/${1}NOTPROTON_OPUS_VP9=1 /' "$gvdf"; }
ncoff() { sed -i '' 's/NOTPROTON_OPUS_VP9=1 //' "$gvdf"; }
g="$ncg"; gmap ""; ncon
nc --install --plugin > "$W/nier-codecs1.log" 2>&1 && [ "$(nc --status 2>/dev/null | /usr/bin/grep -cx installed)" = 1 ] \
  && cmp -s "$ncd/mgf-dinput8-nier.dll" "$FIX/dinput8-nier.dll" && [ ! -e "$ncd/mgvf-asf-reader.dll" ] \
  && say ok "nier by the row, with the Video codecs row in place and on for the game on a Preview tool: no reader" \
  || say FAIL "nier by the row with the codecs row ($(tail -2 "$W/nier-codecs1.log"))"
ncoff
[ "$(nc --status 2>/dev/null | /usr/bin/grep -cx half)" = 1 ] && nc --install > /dev/null 2>&1 && cmp -s "$ncd/mgvf-asf-reader.dll" "$FIX/mgvf-asf-reader.dll" \
  && [ "$(nc --status 2>/dev/null | /usr/bin/grep -cx installed)" = 1 ] \
  && say ok "nier: the codecs row switched off for the game reads half, and the next install brings the reader back" || say FAIL "nier: codecs row off"
ncon; nc --install > /dev/null 2>&1; [ ! -e "$ncd/mgvf-asf-reader.dll" ] && gmap "$(ncown notproton-26.3)" \
  && [ "$(nc --status 2>/dev/null | /usr/bin/grep -cx half)" = 1 ] && nc --install > "$W/nier-codecs2.log" 2>&1 \
  && cmp -s "$ncd/mgvf-asf-reader.dll" "$FIX/mgvf-asf-reader.dll" && [ "$(nc --status 2>/dev/null | /usr/bin/grep -cx installed)" = 1 ] \
  && say ok "nier moved to NotProton's CrossOver 26 tool: half without the reader, and the next install brings it back" \
  || say FAIL "nier on the 26 tool ($(nc --status 2>&1 | tr '\n' ' '))"
gmap ""; sed -i '' '/libgstlibav/d' "$gplug/45-opus-vp9.conf"
nc --install > /dev/null 2>&1; cmp -s "$ncd/mgvf-asf-reader.dll" "$FIX/mgvf-asf-reader.dll" && [ "$(nc --status 2>/dev/null | /usr/bin/grep -cx installed)" = 1 ] \
  && say ok "nier: a Video codecs row without the Windows Media decoders (an older MacGameFix's) leaves the reader in" || say FAIL "nier: older codecs row"
nc --restore > "$W/nier-codecs3.log" 2>&1; ncoff; [ ! -e "$ncd" ] && [ "$(cat "$gvdf")" = "$ncbefore" ] \
  && say ok "nier: restore takes the fix out and leaves the launch options as they were" || say FAIL "nier: codecs restore ($(tail -2 "$W/nier-codecs3.log"))"
# Devil May Cry 5 (and RESIDENT EVIL 2 and 3, the same installer) where the Video codecs row plays its videos: the fix
# was only a decoder for them, so it is not needed at all, by either way; where the row does not play them it goes in.
printf 'requires = Library/Application Support/notproton/plugins/mgf-gstreamer/libgstlibav.dylib\n' >> "$gplug/45-opus-vp9.conf"
dmg="$gl/common/Devil May Cry 5"; dmd="$gplug/mgf-game-fixes/990009"; dmbefore="$(cat "$gvdf")"; dmown="$(cat "$dmg/amd_ags_x64.dll")"
dm() { HOME="$gh" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1 /bin/bash "$gfix/install-re-vc1-fix.sh" "$dmg" "$@"; }
dmw() { dm --status 2>/dev/null | /usr/bin/grep -E '^(installed|outdated|absent|half|broken|notneeded)$' | tail -1; }
dmon() { /usr/bin/perl -0pi -e 's/("990009"\s*\{\s*"LaunchOptions"\s*")/${1}NOTPROTON_OPUS_VP9=1 /' "$gvdf"; }
dmok() { [ ! -e "$dmd" ] && [ "$(cat "$dmg/amd_ags_x64.dll")" = "$dmown" ] && [ ! -e "$dmg/amd_ags_x64_real.dll" ] && [ ! -e "$dmg/mgvf-asf-reader.dll" ]; }
g="$dmg"; gmap ""
dm --install --plugin > /dev/null 2>&1 && [ "$(dmw)" = installed ] && dmon && [ "$(dmw)" = outdated ] \
  && /usr/bin/grep -q "^Why: MacGameFix's Video codecs row plays this game's videos, so the fix is no longer needed$" <<< "$(dm --status 2>&1)" \
  && dm --install > "$W/dmc5-codecs1.log" 2>&1 && /usr/bin/grep -q '^notneeded -- ' "$W/dmc5-codecs1.log" && [ "$(dmw)" = notneeded ] && dmok \
  && [ "$(ncoff; cat "$gvdf")" = "$dmbefore" ] \
  && say ok "dmc5 by the row, then the Video codecs row on for the game: outdated, and the next install takes the fix and its switch out (notneeded)" \
  || say FAIL "dmc5 with the codecs row, by the row ($(dmw), $(tail -2 "$W/dmc5-codecs1.log"))"
[ "$(dmw)" = absent ] && dm --install --folder > /dev/null 2>&1 && [ "$(dmw)" = installed ] && dmon && [ "$(dmw)" = outdated ] \
  && dm --install --plugin > "$W/dmc5-codecs2.log" 2>&1 && [ "$(dmw)" = notneeded ] && dmok \
  && say ok "dmc5 beside the game, then the codecs row on: the next install, whatever way it names, takes it out" \
  || say FAIL "dmc5 with the codecs row, beside the game ($(dmw), $(tail -2 "$W/dmc5-codecs2.log"))"
gmap "$(printf '\t\t\t"990009"\n\t\t\t{\n\t\t\t\t"name"\t\t"notproton-26.3"\n\t\t\t\t"config"\t\t""\n\t\t\t\t"priority"\t\t"250"\n\t\t\t}\n')"
[ "$(dmw)" = absent ] && dm --install > "$W/dmc5-codecs3.log" 2>&1 && [ "$(dmw)" = installed ] && [ -f "$dmg/mgvf-asf-reader.dll" ] \
  && say ok "dmc5 moved to NotProton's CrossOver 26 tool, the codecs row still switched on: absent, and the fix goes in with its reader" \
  || say FAIL "dmc5 on the 26 tool ($(dmw), $(tail -2 "$W/dmc5-codecs3.log"))"
gmap ""; dm --restore > /dev/null 2>&1; dm --restore > "$W/dmc5-codecs4.log" 2>&1 && [ "$(dmw)" = notneeded ] && dmok && ncoff && [ "$(cat "$gvdf")" = "$dmbefore" ] \
  && say ok "dmc5: restore with the codecs row on leaves nothing and changes nothing" || say FAIL "dmc5: codecs restore ($(dmw), $(tail -2 "$W/dmc5-codecs4.log"))"
rm -rf "$gplug/mgf-gstreamer" "$gplug/45-opus-vp9.conf"; printf '%s\n' "$nccfg" > "$gcfg"
# God of War's settings go with the fix, either way round, and a value someone chose is kept.
gowg="$gl/common/GodOfWar"; gowini="$gplug/mgf-game-fixes/1593500/gow-depth-fix.ini"
gowrun() { HOME="$gh" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1 /bin/bash "$gfix/install-gow-fix.sh" "$gowg" "$@"; }
g="$gowg"
gowrun --install --plugin > /dev/null 2>&1 && /usr/bin/grep -qx 'equal_depth = greater_equal' "$gowini" && [ ! -e "$gowg/gow-depth-fix.ini" ] \
  && say ok "gow by the row: its settings file is written beside the fix, not beside the game" || say FAIL "gow by the row: settings file"
sed -i '' 's/^equal_depth = .*/equal_depth = less_equal/' "$gowini"
gowrun --install --folder > /dev/null 2>&1 && /usr/bin/grep -qx 'equal_depth = less_equal' "$gowg/gow-depth-fix.ini" \
  && gowrun --install --plugin > /dev/null 2>&1 && /usr/bin/grep -qx 'equal_depth = less_equal' "$gowini" && [ ! -e "$gowg/gow-depth-fix.ini" ] \
  && say ok "gow by the row: a value someone chose goes along to the game's folder and back" || say FAIL "gow by the row: chosen value ($(cat "$gowini" 2>/dev/null | head -3 | tr '\n' ' '))"
gowrun --restore > /dev/null 2>&1
# The Witcher 3's bin/x64 link is made either way: the launch needs it, and it is none of the fix's code.
w3g="$gl/common/The Witcher 3"; g="$w3g/bin"
HOME="$gh" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1 /bin/bash "$gfix/install-w3-fix.sh" "$w3g" --install --plugin > /dev/null 2>&1 \
  && [ "$(readlink "$w3g/bin/x64")" = x64_dx12 ] && say ok "w3 by the row: bin/x64 is linked all the same" || say FAIL "w3 by the row: bin/x64"
HOME="$gh" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 /bin/bash "$gfix/install-w3-fix.sh" "$w3g" --restore > /dev/null 2>&1; [ ! -e "$w3g/bin/x64" ] && [ ! -L "$w3g/bin/x64" ] \
  && say ok "w3 by the row: restore takes the link out" || say FAIL "w3 by the row: link left"
# A fix laid down before Steam had the game (notproton-game-fixes-ahead.sh), in this NotProton,
# for a game then found in this Steam library (2026-12-08).
gah() { # <app id> <installer> <the executable, from the game's folder>
  local d="$W/gah/$1/steamapps"; mkdir -p "$d/compatdata/$1/pfx/drive_c" "$(dirname "$d/common/game/$3")"; : > "$d/common/game/$3"
  HOME="$gh" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1 MGVF_FIX_AHEAD=1 MGVF_GAME_APPID="$1" MGVF_BOTTLE="$d/compatdata/$1/pfx" \
    /bin/bash "$gfix/$2" "$d/common/game" --install --plugin 2>/dev/null < /dev/null | tail -1
}
# The Witcher 3's: the row alone does not make the bin/x64 link, so its status asks for an install, which does.
w3r() { HOME="$gh" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1 /bin/bash "$gfix/install-w3-fix.sh" "$w3g" "$@"; }
[ "$(gah 292030 install-w3-fix.sh bin/x64_dx12/witcher3.exe)" = installed ] && [ ! -e "$w3g/bin/x64" ] && w3st="$(w3r --status 2>&1)" \
  && printf '%s\n' "$w3st" | /usr/bin/grep -qx 'way: plugin' && printf '%s\n' "$w3st" | /usr/bin/grep -q '^Why: bin/x64 is missing' && [ "$(printf '%s\n' "$w3st" | tail -1)" = half ] \
  && w3r --install > "$W/w3ah.log" 2>&1 && [ "$(readlink "$w3g/bin/x64")" = x64_dx12 ] && [ "$(w3r --status 2>/dev/null | tail -1)" = installed ] \
  && [ "$(w3r --status 2>/dev/null | /usr/bin/sed -n 's/^way: //p')" = plugin ] && [ ! -e "$w3g/bin/x64_dx12/amd_fidelityfx_loader_dx12_real.dll" ] \
  && say ok "w3 laid down ahead: once Steam has it, a missing bin/x64 reads half, and the install by the row links it" \
  || say FAIL "w3 laid down ahead: ($(printf '%s' "${w3st:-}" | tr '\n' '|'), $(tail -2 "$W/w3ah.log" 2>/dev/null | tr '\n' '|'))"
w3r --restore > /dev/null 2>&1
# God of War's: the settings file laid down ahead is the default one, and a setting chosen beside
# the game in a library Steam could not see then is the one the install by the row keeps.
gwg="$gl/common/GodOfWar"; gwi="$gplug/mgf-game-fixes/1593500/gow-depth-fix.ini"
gwr() { HOME="$gh" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1 /bin/bash "$gfix/install-gow-fix.sh" "$gwg" "$@"; }
gwr --install --folder > "$W/gwah.1.log" 2>&1 && /usr/bin/sed -i '' 's/^equal_depth = .*/equal_depth = less_equal/' "$gwg/gow-depth-fix.ini" \
  && [ "$(gah 1593500 install-gow-fix.sh GoW.exe)" = installed ] && /usr/bin/grep -qx 'equal_depth = greater_equal' "$gwi" \
  && [ "$(gwr --status 2>/dev/null | tail -1)" = half ] && gwr --install > "$W/gwah.2.log" 2>&1 \
  && [ "$(gwr --status 2>/dev/null | /usr/bin/sed -n 's/^way: //p')" = plugin ] && [ "$(gwr --status 2>/dev/null | tail -1)" = installed ] \
  && /usr/bin/grep -qx 'equal_depth = less_equal' "$gwi" && [ ! -e "$gwg/gow-depth-fix.ini" ] \
  && say ok "gow laid down ahead: a setting chosen beside the game wins over the default file laid down ahead" \
  || say FAIL "gow laid down ahead: ($(gwr --status 2>/dev/null | tr '\n' '|'), $(cat "$gwi" 2>/dev/null | /usr/bin/grep '^equal_depth'), $(tail -2 "$W/gwah.2.log" 2>/dev/null | tr '\n' '|'))"
# One chosen in NotProton's plugins folder is kept as it was.
/usr/bin/sed -i '' 's/^equal_depth = .*/equal_depth = off/' "$gwi"; printf 'equal_depth = less_equal\n' > "$gwg/gow-depth-fix.ini"
gwr --install > /dev/null 2>&1 && /usr/bin/grep -qx 'equal_depth = off' "$gwi" \
  && say ok "gow by the row: a setting chosen beside the fix in NotProton's plugins folder is kept" || say FAIL "gow by the row: the plugins folder's setting ($(cat "$gwi" 2>/dev/null | /usr/bin/grep '^equal_depth'))"
rm -f "$gwg/gow-depth-fix.ini"; gwr --restore > /dev/null 2>&1

# NINJA GAIDEN 3's fix by a NotProton row of the game's own: its four DLLs in NotProton's plugins folder, which NotProton
# copies into the prefix at each start ("stage"), with their overrides; nothing written into the prefix or its registry.
n3app=990020; n3c="$gl/compatdata/$n3app"; n3p="$n3c/pfx"; n3s="$n3p/drive_c/windows/system32"; n3g="$gl/common/NINJA GAIDEN 3"; n3d="$gplug/mgf-game-fixes/$n3app"
mkdir -p "$n3s" "$n3g"; : > "$n3g/NINJA GAIDEN 3 Razor's Edge.exe"; : > "$n3p/system.reg"
printf 'WINE REGISTRY Version 2\n;; All keys relative to \\\\User\\\\S-1-5-21-0-0-0-1000\n\n#arch=win64\n' > "$n3p/user.reg"
echo "the prefix's own d3d9" > "$n3s/d3d9.dll"
printf '27.0.0.41303-fex\nCrossOver Preview 27.0.0.41303 - Rosetta\n' > "$n3c/notproton-build"
for n in install-ng3-fix.sh bottles.sh ng3-d3d9.dll ng3-qasf.dll ng3-quartz.dll ng3-winegstreamer.dll ng3-THIRD-PARTY-LICENCES.md; do [ ! -f "$FIX/$n" ] || cp "$FIX/$n" "$gfix/$n"; done
for n in $(/usr/bin/grep -oE '\$HERE/[A-Za-z0-9._-]+' "$FIX/install-ng3-fix.sh" | sed 's|\$HERE/||' | sort -u); do [ -e "$gfix/$n" ] || [ ! -e "$FIX/$n" ] || cp -R "$FIX/$n" "$gfix/$n"; done
/usr/bin/perl -0pi -e 's/(\t\} \} \} \}\n\}\n)$/\t\t"'"$n3app"'"\n\t\t{\n\t\t\t"LaunchOptions"\t\t"%command%"\n\t\t}\n$1/' "$gvdf"
n3before="$(cat "$gvdf")"; g="$n3s"
n3() { HOME="$gh" MGVF_BOTTLE="$n3p" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1 /bin/bash "$gfix/install-ng3-fix.sh" "$n3g" "$@"; }
n3st() { n3 --status 2>/dev/null | /usr/bin/grep -E '^(installed|outdated|absent|half|broken)$' | tail -1; }
n3way() { n3 --status 2>/dev/null | /usr/bin/sed -n 's/^way: //p'; }
n3said="$(n3 --status 2>/dev/null)"
[ "$(n3st)" = absent ] && printf '%s\n' "$n3said" | /usr/bin/grep -cx 'plugin: yes' > /dev/null && [ "$(printf '%s\n' "$n3said" | /usr/bin/grep -cx 'plugin: yes')" = 1 ] && say ok "ng3 by a row: absent before, and the row can be used" || say FAIL "ng3 by a row: before ($(n3st))"
# Files only with Steam open (MGVF_FILES_ONLY): its row's switch is in a template the first install
# writes, and the install is refused with 75 before anything is written, the template too (until the
# review of 2026-12-14 the template went in first).
n3o() { HOME="$gh" MGVF_BOTTLE="$n3p" MGVF_STEAM_RUNNING=1 MGVF_NOTPROTON_RUNNING=1 MGVF_NOTPROTON_VERSION=1.3.1 MGVF_FILES_ONLY=1 /bin/bash "$gfix/install-ng3-fix.sh" "$n3g" "$@"; }
n3tree="$(cd "$gnp" && find . | sort)"
n3rc=0; n3o install --plugin > "$W/n3.files.log" 2>&1 || n3rc=$?
[ "$(printf '%s\n' "$n3said" | /usr/bin/sed -n 's/^switches: //p')" = off ] && [ "$n3rc" = 75 ] && [ "$(cd "$gnp" && find . | sort)" = "$n3tree" ] \
  && [ ! -e "$n3d" ] && [ "$(cat "$gvdf")" = "$n3before" ] && [ "$(cat "$n3s/d3d9.dll")" = "the prefix's own d3d9" ] \
  && say ok "ng3 by a row: --status says its switch is off, and files only with Steam open is refused with 75 with nothing written, not even the row's template" \
  || say FAIL "ng3 by a row: files only ($n3rc, $(tail -2 "$W/n3.files.log" | tr '\n' ' '))"
# The same for an install the agent started having found Steam closed (MGVF_HOST_MUST_BE_CLOSED),
# with Steam opened since: its row of its own goes through the same gate, before the template.
n3rc=0; HOME="$gh" MGVF_BOTTLE="$n3p" MGVF_STEAM_RUNNING=1 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1 MGVF_HOST_MUST_BE_CLOSED=1 \
  /bin/bash "$gfix/install-ng3-fix.sh" "$n3g" install --plugin > "$W/n3.host.log" 2>&1 || n3rc=$?
[ "$n3rc" = 75 ] && [ "$(cd "$gnp" && find . | sort)" = "$n3tree" ] && [ ! -e "$n3d" ] && [ "$(cat "$gvdf")" = "$n3before" ] && [ "$(cat "$n3s/d3d9.dll")" = "the prefix's own d3d9" ] \
  && say ok "ng3 by a row: an install told Steam was found closed, with Steam open, is refused with 75 with nothing written, not even the row's template" \
  || say FAIL "ng3 by a row: Steam found closed, open now ($n3rc, $(tail -2 "$W/n3.host.log" | tr '\n' ' '))"
n3 install --plugin > "$W/n3.1.log" 2>&1 && [ "$(n3st)" = installed ] && [ "$(n3way)" = plugin ] \
  && cmp -s "$n3d/system32/d3d9.dll" "$FIX/ng3-d3d9.dll" && cmp -s "$n3d/system32/winegstreamer.dll" "$FIX/ng3-winegstreamer.dll" \
  && [ "$(ls "$n3d/system32" | /usr/bin/grep -c .)" = 4 ] && [ "$(cat "$n3d/stock/d3d9.dll")" = "the prefix's own d3d9" ] \
  && /usr/bin/grep -qx "\[NOTPROTON_MGF_NG3_DLLS_$n3app\]" "$gplug/mgf-$n3app.conf" \
  && /usr/bin/grep -qx "stage = Library/Application Support/notproton/plugins/mgf-game-fixes/$n3app/system32" "$gplug/mgf-$n3app.conf" \
  && /usr/bin/grep -qx 'overrides = d3d9,qasf,quartz,winegstreamer=n,b' "$gplug/mgf-$n3app.conf" && /usr/bin/grep -qx "apps = $n3app" "$gplug/mgf-$n3app.conf" \
  && /usr/bin/grep -q "NOTPROTON_MGF_NG3_DLLS_$n3app=1 %command%" "$gvdf" \
  && [ "$(cat "$n3s/d3d9.dll")" = "the prefix's own d3d9" ] && ! /usr/bin/grep -q "native,builtin" "$n3p/user.reg" \
  && say ok "ng3 by a row: installed, four DLLs staged in NotProton's plugins folder, the game's own row with its overrides switched on, the prefix and its registry untouched" \
  || say FAIL "ng3 by a row: install ($(n3st) $(n3way), $(tail -2 "$W/n3.1.log"))"
# What NotProton does at a start: the staged DLLs over the prefix's own.
cp "$n3d/system32/"*.dll "$n3s/"
[ "$(n3st)" = installed ] && [ "$(n3way)" = plugin ] && say ok "ng3 by a row: still installed once NotProton has copied the DLLs into the prefix" || say FAIL "ng3 by a row: after a start ($(n3st) $(n3way))"
n3 install --folder > "$W/n3.2.log" 2>&1 && [ "$(n3st)" = installed ] && [ "$(n3way)" = folder ] && [ ! -e "$n3d" ] && [ ! -e "$gplug/mgf-$n3app.conf" ] \
  && [ "$(cat "$gvdf")" = "$n3before" ] && cmp -s "$n3s/d3d9.dll" "$FIX/ng3-d3d9.dll" && [ "$(/usr/bin/grep -c 'native,builtin' "$n3p/user.reg")" = 4 ] \
  && [ "$(cat "$n3s/d3d9.dll.mgvf-stock")" = "the prefix's own d3d9" ] \
  && say ok "ng3 by a row: installing the first way takes the row out, gives the prefix its own DLLs back and then installs as before" \
  || say FAIL "ng3 by a row: to the prefix ($(n3st) $(n3way), $(tail -2 "$W/n3.2.log"))"
n3 install --plugin > "$W/n3.3.log" 2>&1 && [ "$(n3st)" = installed ] && [ "$(n3way)" = plugin ] && [ "$(cat "$n3s/d3d9.dll")" = "the prefix's own d3d9" ] \
  && ! /usr/bin/grep -q "native,builtin" "$n3p/user.reg" \
  && say ok "ng3 by a row: installing by the row takes the DLLs and overrides out of the prefix first" || say FAIL "ng3 by a row: to the row ($(n3st) $(n3way), $(tail -2 "$W/n3.3.log"))"
cp "$n3d/system32/"*.dll "$n3s/"
n3 --restore > "$W/n3.4.log" 2>&1 && [ "$(n3st)" = absent ] && [ ! -e "$n3d" ] && [ ! -e "$gplug/mgf-$n3app.conf" ] && [ "$(cat "$gvdf")" = "$n3before" ] \
  && [ "$(cat "$n3s/d3d9.dll")" = "the prefix's own d3d9" ] && [ ! -e "$n3s/qasf.dll" ] \
  && say ok "ng3 by a row: restore takes the row out, puts the prefix's own d3d9 back and takes out the DLLs it had none of" \
  || say FAIL "ng3 by a row: restore ($(n3st), $(tail -2 "$W/n3.4.log"), $(ls "$n3s" | tr '\n' ' '))"

# Marvel's Spider-Man 2: its installer rebuilds four shaders from the game's executable with Microsoft's tools and
# writes a settings file for the game's build. By the row, all of that goes beside the DLL in NotProton's plugins
# folder. The shader tools are stood in for here: what is tested is where the installer puts things, not the shaders.
s2app=2651280; s2g="$gl/common/Marvel's Spider-Man 2"; s2d="$gplug/mgf-game-fixes/$s2app"; s2tools="$W/gfr/sm2tools"
mkdir -p "$s2g" "$gl/compatdata/$s2app/pfx/drive_c" "$s2tools/Helpers" "$s2tools/Frameworks"
/usr/bin/python3 -I -c 'import sys,struct
b=bytearray(4096); b[0:2]=b"MZ"; b[0x3c:0x40]=struct.pack("<I",0x80); b[0x80:0x84]=b"PE\0\0"
b[0x88:0x8c]=struct.pack("<I",0x6a79a155); b[0xd0:0xd4]=struct.pack("<I",0x0d069000); open(sys.argv[1],"wb").write(b)' "$s2g/Spider-Man2.exe"
fake "$FIX/amd_ags_x64-sm2.dll" "$s2g/amd_ags_x64.dll" sm2-tpose-fix.log; cp "$s2g/amd_ags_x64.dll" "$W/gfr/own-sm2.dll"
printf '"AppState"\n{\n\t"appid"\t\t"%s"\n\t"installdir"\t\t"%s"\n}\n' "$s2app" "Marvel's Spider-Man 2" > "$gl/appmanifest_$s2app.acf"
printf '27.0.0.41303-fex\nCrossOver Preview 27.0.0.41303 - Rosetta\n' > "$gl/compatdata/$s2app/notproton-build"
cp "$FIX/install-sm2-fix.sh" "$FIX/amd_ags_x64-sm2.dll" "$gfix/"
for n in $(/usr/bin/grep -oE '\$HERE/[A-Za-z0-9._-]+' "$FIX/install-sm2-fix.sh" | sed 's|\$HERE/||' | sort -u); do [ -e "$gfix/$n" ] || [ ! -f "$FIX/$n" ] || cp "$FIX/$n" "$gfix/$n"; done
# Stand-ins: the shader tool hands each shader's id through and answers the hash the installer expects for it.
cat > "$gfix/sm2-shadertool" <<'TOOL'
#!/bin/bash
case "$1" in
  extract) printf '%s\n' "$3" > "$4" ;;
  rewrite|rewrite-uav) cp "$2" "$5" ;;
  hash) case "$(cat "$2")" in 3d50acdb571dce22) echo 589ed5a9fddc545f ;; 14902794dd7134e4) echo ee434fbf42f24d08 ;; 9538ca33c087a84c) echo ce7b280115b2aa10 ;; 125a4957ab64d24d) echo b84c589e5ae4b5c5 ;; esac ;;
esac
TOOL
chmod +x "$gfix/sm2-shadertool"
printf '#!/bin/bash\nif [ "$1" = --version ]; then echo "dxc 6e0fab36"; else cp "$2" "$4"; fi\n' > "$s2tools/Helpers/dxc"
printf '#!/bin/bash\ncp "$3" "$2"\n' > "$s2tools/Helpers/dxa"; printf '#!/bin/bash\ncp "$1" "$3"\n' > "$s2tools/Helpers/dxv"
chmod +x "$s2tools/Helpers/"*; : > "$s2tools/Frameworks/libdxcompiler.dylib"
/usr/bin/perl -0pi -e 's/(\t\} \} \} \}\n\}\n)$/\t\t"'"$s2app"'"\n\t\t{\n\t\t\t"LaunchOptions"\t\t"%command%"\n\t\t}\n$1/' "$gvdf"
s2before="$(cat "$gvdf")"; g="$s2g"
s2() { HOME="$gh" MGVF_SM2_TOOLS="$s2tools" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1 /bin/bash "$gfix/install-sm2-fix.sh" "$s2g" "$@"; }
s2st() { s2 --status 2>/dev/null | /usr/bin/grep -E '^(installed|outdated|absent|half|broken)$' | tail -1; }
s2way() { s2 --status 2>/dev/null | /usr/bin/sed -n 's/^way: //p'; }
if [ "$(uname -m)" = arm64 ]; then
[ "$(s2st)" = absent ] && say ok "sm2 by the row: absent before" || say FAIL "sm2 by the row: before ($(s2st))"
s2 --install --plugin > "$W/s2.1.log" 2>&1 && [ "$(s2st)" = installed ] && [ "$(s2way)" = plugin ] \
  && cmp -s "$s2d/mgf-amd_ags_x64-sm2.dll" "$FIX/amd_ags_x64-sm2.dll" && [ "$(ls "$s2d" | /usr/bin/grep -c '^sm2fix-pool-.*\.dxil$')" = 4 ] \
  && /usr/bin/grep -qx 'game_build = 6a79a155-0d069000' "$s2d/sm2fix.ini" && /usr/bin/grep -qx 'mgvf_fog_barrier = 1' "$s2d/sm2fix.ini" \
  && cmp -s "$s2g/amd_ags_x64.dll" "$W/gfr/own-sm2.dll" && [ "$(ls -A "$s2g" | /usr/bin/grep -c .)" = 2 ] \
  && say ok "sm2 by the row: installed, the DLL, four shaders and the settings for the game's build in NotProton's plugins folder, nothing in the game's" \
  || say FAIL "sm2 by the row: install ($(s2st) $(s2way), $(tail -2 "$W/s2.1.log"))"
rm "$s2d/sm2fix-pool-9538ca33c087a84c.dxil"
# A second name for a shader and the settings in place: an update that copied over them would change
# what those names hold, one renamed into place leaves them as they were (the review of 2026-12-14).
ln "$s2d/sm2fix-pool-3d50acdb571dce22.dxil" "$W/gfr/sm2-shader-before"; ln "$s2d/sm2fix.ini" "$W/gfr/sm2-ini-before"
printf 'x' >> "$s2d/sm2fix-pool-3d50acdb571dce22.dxil"; s2old="$(cat "$W/gfr/sm2-shader-before")"
[ "$(s2st)" = broken ] && s2 > /dev/null 2>&1 && [ "$(s2st)" = installed ] && [ "$(s2way)" = plugin ] && [ ! -e "$s2g/sm2fix.ini" ] \
  && say ok "sm2 by the row: a shader gone is broken, and installing again with no way named rebuilds it there" || say FAIL "sm2 by the row: repair ($(s2st) $(s2way))"
[ "$(cat "$W/gfr/sm2-shader-before")" = "$s2old" ] && ! cmp -s "$W/gfr/sm2-shader-before" "$s2d/sm2fix-pool-3d50acdb571dce22.dxil" \
  && [ "$(stat -f %i "$W/gfr/sm2-ini-before")" != "$(stat -f %i "$s2d/sm2fix.ini")" ] && [ -z "$(ls "$s2d" | /usr/bin/grep 'mgf-new$')" ] \
  && say ok "sm2 by the row: an update renames each shader and the settings into place, never writing over the files a game may be reading" \
  || say FAIL "sm2 by the row: update in place ($(ls "$s2d" | tr '\n' ' '))"
rm -f "$W/gfr/sm2-shader-before" "$W/gfr/sm2-ini-before"
sed -i '' 's/^mgvf_fog_barrier = .*/mgvf_fog_barrier = 0/' "$s2d/sm2fix.ini"
s2 --install --folder > "$W/s2.2.log" 2>&1 && [ "$(s2st)" = installed ] && [ "$(s2way)" = folder ] && [ ! -e "$s2d" ] && [ "$(cat "$gvdf")" = "$s2before" ] \
  && cmp -s "$s2g/amd_ags_x64.dll" "$FIX/amd_ags_x64-sm2.dll" && cmp -s "$s2g/amd_ags_x64_real.dll" "$W/gfr/own-sm2.dll" \
  && /usr/bin/grep -qx 'mgvf_fog_barrier = 0' "$s2g/sm2fix.ini" && [ "$(ls "$s2g" | /usr/bin/grep -c '^sm2fix-pool-')" = 4 ] \
  && say ok "sm2 by the row: installing beside the game takes the row's way out, and the fog barrier someone turned off stays off" \
  || say FAIL "sm2 by the row: to the folder ($(s2st) $(s2way), $(tail -2 "$W/s2.2.log"))"
s2 --install --plugin > "$W/s2.3.log" 2>&1 && [ "$(s2st)" = installed ] && [ "$(s2way)" = plugin ] && cmp -s "$s2g/amd_ags_x64.dll" "$W/gfr/own-sm2.dll" \
  && [ "$(ls -A "$s2g" | /usr/bin/grep -c .)" = 2 ] && /usr/bin/grep -qx 'mgvf_fog_barrier = 0' "$s2d/sm2fix.ini" \
  && say ok "sm2 by the row: and back by the row: the game's folder holds the game's own files alone, the setting kept" \
  || say FAIL "sm2 by the row: to the row ($(s2st) $(s2way), $(tail -2 "$W/s2.3.log"), $(ls -A "$s2g" | tr '\n' ' '))"
s2 --restore > "$W/s2.4.log" 2>&1; [ "$(s2st)" = absent ] && [ ! -e "$s2d" ] && [ "$(cat "$gvdf")" = "$s2before" ] && cmp -s "$s2g/amd_ags_x64.dll" "$W/gfr/own-sm2.dll" \
  && say ok "sm2 by the row: restore takes it out" || say FAIL "sm2 by the row: restore ($(s2st), $(tail -2 "$W/s2.4.log"))"
fi

# NINJA GAIDEN 4 by the row. DirectStorage has to be off either way, and either way the fix's DLL
# does it in the game (2026-12-08): by the row nothing of the game's is renamed, beside the game
# its core is renamed as well. The core is in the game's DirectStorage folder, as in Steam's copy;
# until 2026-12-08 the installer looked for it beside the exe, where a file of that name here
# shows the row and the folder way now leave alone.
rowcycle ng4 install-ng4-fix.sh 2627260 "NINJAGAIDEN4" "" NINJAGAIDEN4-Steam.exe dstorage.dll dstorage-ng4.dll NINJAGAIDEN4-Steam.exe
n4g="$gl/common/NINJAGAIDEN4"; g="$n4g"; n4c="$n4g/DirectStorage/dstoragecore.dll"; n4o="$n4g/dstoragecore.dll"
mkdir -p "$n4g/DirectStorage"; echo "the game's DirectStorage core" > "$n4c"; echo "a file of the game's" > "$n4o"
n4() { HOME="$gh" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1 /bin/bash "$gfix/install-ng4-fix.sh" "$n4g" "$@"; }
n4st() { n4 --status 2>/dev/null | /usr/bin/grep -E '^(installed|outdated|absent|half|broken)$' | tail -1; }
n4words() { n4 --status 2>/dev/null | /usr/bin/grep -E '^(way: .*|installed|outdated|absent|half|broken)$' | tr '\n' '|'; }
n4same() { [ "$(cat "$n4c")" = "the game's DirectStorage core" ] && [ "$(cat "$n4o")" = "a file of the game's" ] \
  && [ ! -e "$n4c.mgvf-off" ] && [ ! -e "$n4o.mgvf-off" ]; }
# With neither way in, the app is handed the folder way's status whole: it must not tell a person
# on NotProton to rename a file the row's way leaves alone.
n4out="$(n4 --status 2>&1)"
[ "$(n4st)" = absent ] && ! printf '%s\n' "$n4out" | /usr/bin/grep -qi 'rename' \
  && say ok "ng4 by the row: before an install the status asks for no rename" || say FAIL "ng4 by the row: status before ($(printf '%s' "$n4out" | tr '\n' '|'))"
n4 --install --plugin > "$W/n4.1.log" 2>&1 && [ "$(n4words)" = "way: plugin|installed|" ] && n4same && cmp -s "$n4g/dstorage.dll" "$W/gfr/own-2627260.dll" \
  && say ok "ng4 by the row: installed with the core in place, DirectStorage turned off by the fix in the game, nothing of the game's renamed" \
  || say FAIL "ng4 by the row: install ($(n4words), $(ls "$n4g" "$n4g/DirectStorage" | tr '\n' ' '), $(tail -2 "$W/n4.1.log"))"
# An older row install, as every NotProton player of the game has: an older DLL in the plugins
# folder, and the rename it made of dstoragecore.dll beside the exe. The agent installs again with
# no way named; the rename is left for a restore, and nothing is renamed anew.
printf x >> "$gplug/mgf-game-fixes/2627260/mgf-dstorage-ng4.dll"; mv "$n4o" "$n4o.mgvf-off"
n4up="$(n4st)"
n4 --install > "$W/n4.2.log" 2>&1 && [ "$n4up" = outdated ] && [ "$(n4words)" = "way: plugin|installed|" ] \
  && cmp -s "$gplug/mgf-game-fixes/2627260/mgf-dstorage-ng4.dll" "$FIX/dstorage-ng4.dll" && [ -f "$n4o.mgvf-off" ] && [ ! -e "$n4o" ] \
  && [ "$(cat "$n4c")" = "the game's DirectStorage core" ] && [ ! -e "$n4c.mgvf-off" ] \
  && say ok "ng4 by the row: an older row install is outdated, and installing again updates the DLL and renames nothing" \
  || say FAIL "ng4 by the row: update ($n4up, $(n4words), $(tail -2 "$W/n4.2.log"))"
n4 --restore > "$W/n4.3.log" 2>&1; [ "$(n4st)" = absent ] && n4same \
  && say ok "ng4 by the row: restore gives back the file an older install renamed" || say FAIL "ng4 by the row: restore ($(n4st), $(tail -2 "$W/n4.3.log"))"
# Beside the game the core in DirectStorage/ is renamed, and a verification that brings it back is
# broken, said.
n4 --install --folder > "$W/n4.4.log" 2>&1 && [ "$(n4st)" = installed ] && [ ! -e "$n4c" ] && [ "$(cat "$n4c.mgvf-off")" = "the game's DirectStorage core" ] \
  && [ "$(cat "$n4o")" = "a file of the game's" ] && [ ! -e "$gplug/mgf-game-fixes/2627260" ] \
  && say ok "ng4 beside the game: DirectStorage/dstoragecore.dll renamed as well" || say FAIL "ng4 beside the game: install ($(n4st), $(tail -2 "$W/n4.4.log"))"
echo "the game's DirectStorage core" > "$n4c"
[ "$(n4st)" = broken ] && /usr/bin/grep -q 'install again to rename it' <<< "$(n4 --status 2>&1)" && n4 > /dev/null 2>&1 && [ "$(n4st)" = installed ] && [ ! -e "$n4c" ] \
  && say ok "ng4 beside the game: the core back after a verification is broken, said, and installing again renames it" \
  || say FAIL "ng4 beside the game: verification ($(n4st))"
n4 --restore > "$W/n4.5.log" 2>&1; [ "$(n4st)" = absent ] && n4same && cmp -s "$n4g/dstorage.dll" "$W/gfr/own-2627260.dll" \
  && say ok "ng4 beside the game: restore gives the game its own files back" || say FAIL "ng4 beside the game: restore ($(n4st), $(tail -2 "$W/n4.5.log"))"
# The shipped DLL turns DirectStorage off itself, before the game can ask for it: on in the
# NG4_FIX build, hooked from DllMain and through GetProcAddress, and each of the four entry points
# refused with E_NOTIMPL before anything of DirectStorage's is called. (What the game does with it
# only a run can say: docs/games.md, NINJA GAIDEN 4.)
n4src="$FIX/../tools/ng4-observe.c"
n4first() { /usr/bin/sed -n "/^static HRESULT WINAPI my_$1(/,/^}/p" "$n4src" | /usr/bin/grep -m1 -oE 'refuse_dstorage_factory|real_DStorage[A-Za-z0-9]*|set_config1_cpu_only'; }
n4bad=""; for n4fn in DStorageGetFactory DStorageSetConfiguration DStorageSetConfiguration1 DStorageCreateCompressionCodec; do
  [ "$(n4first "$n4fn")" = refuse_dstorage_factory ] || n4bad="$n4bad $n4fn"; done
/usr/bin/grep -qx 'static BOOL refuse_dstorage_factory = TRUE;  /\* NG4_FIX: DirectStorage off \*/' "$n4src" && [ -z "$n4bad" ] \
  && /usr/bin/sed -n '/^static HRESULT ds_refuse(/,/^}/p' "$n4src" | /usr/bin/grep -qx '    return E_NOTIMPL;' \
  && /usr/bin/sed -n '/^BOOL WINAPI DllMain/,/^}/p' "$n4src" | /usr/bin/grep -q 'hook_dstorage_early()' \
  && /usr/bin/sed -n '/^static FARPROC WINAPI my_GetProcAddress/,/^}/p' "$n4src" | /usr/bin/grep -q 'SWAP(DStorageGetFactory)' \
  && LC_ALL=C /usr/bin/grep -qa 'refused without asking DirectStorage -> 0x%08lx (E_NOTIMPL' "$FIX/dstorage-ng4.dll" \
  && ! LC_ALL=C /usr/bin/grep -qa 'its answer with dstoragecore.dll renamed' "$FIX/dstorage-ng4.dll" \
  && LC_ALL=C /usr/bin/grep -qa 'ng4-keep-dstorage.txt' "$FIX/dstorage-ng4.dll" \
  && say ok "ng4: the shipped fix refuses DirectStorage's four entry points with E_NOTIMPL, hooked from DllMain and through GetProcAddress" \
  || say FAIL "ng4: DirectStorage is not turned off by the shipped fix (first call before the refusal in:${n4bad:- none})"
# The Wolf Among Us: macprotips' d3d11.dll, built to stand in d3d11.dll's place beside the game. By the row it is loaded
# as it is and the loader is told which of the game's imports to point at it.
wfapp=990030; wfg="$gl/common/TheWolfAmongUs"; wfp="$gl/compatdata/$wfapp/pfx"; wfd="$gplug/mgf-game-fixes/$wfapp"
mkdir -p "$wfg" "$wfp/drive_c/windows/system32"; : > "$wfg/TheWolfAmongUsRemastered.exe"; : > "$wfp/system.reg"
printf 'WINE REGISTRY Version 2\n;; All keys relative to \\\\User\\\\S-1-5-21-0-0-0-1000\n\n#arch=win64\n' > "$wfp/user.reg"
printf '"AppState"\n{\n\t"appid"\t\t"%s"\n\t"installdir"\t\t"TheWolfAmongUs"\n}\n' "$wfapp" > "$gl/appmanifest_$wfapp.acf"
printf '27.0.0.41303-fex\nCrossOver Preview 27.0.0.41303 - Rosetta\n' > "$gl/compatdata/$wfapp/notproton-build"
cp "$FIX/install-wolf-fix.sh" "$gfix/"
for n in $(/usr/bin/grep -oE '\$HERE/[A-Za-z0-9._-]+' "$FIX/install-wolf-fix.sh" | sed 's|\$HERE/||' | sort -u); do [ -e "$gfix/$n" ] || [ ! -f "$FIX/$n" ] || cp "$FIX/$n" "$gfix/$n"; done
/usr/bin/perl -0pi -e 's/(\t\} \} \} \}\n\}\n)$/\t\t"'"$wfapp"'"\n\t\t{\n\t\t\t"LaunchOptions"\t\t"%command%"\n\t\t}\n$1/' "$gvdf"
wfbefore="$(cat "$gvdf")"; g="$wfg"
wf() { HOME="$gh" MGVF_BOTTLE="$wfp" MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 MGVF_NOTPROTON_VERSION=1.3.1 /bin/bash "$gfix/install-wolf-fix.sh" "$wfg" "$@"; }
wfst() { wf --status 2>/dev/null | /usr/bin/grep -E '^(installed|outdated|absent|half|broken)$' | tail -1; }
wfway() { wf --status 2>/dev/null | /usr/bin/sed -n 's/^way: //p'; }
wf --install --plugin > "$W/wf.1.log" 2>&1 && [ "$(wfst)" = installed ] && [ "$(wfway)" = plugin ] && cmp -s "$wfd/mgf-d3d11-wolf.dll" "$FIX/d3d11-wolf.dll" \
  && /usr/bin/grep -qx 'TheWolfAmongUsRemastered.exe|mgf-d3d11-wolf.dll|d3d11.dll:D3D11CreateDevice,D3D11CreateDeviceAndSwapChain' "$wfd/fix.txt" \
  && [ "$(ls -A "$wfg" | /usr/bin/grep -c .)" = 1 ] && ! /usr/bin/grep -q 'native,builtin' "$wfp/user.reg" \
  && say ok "wolf by the row: installed as it was built, the loader told which imports to point at it, no d3d11.dll beside the game and no override" \
  || say FAIL "wolf by the row: install ($(wfst) $(wfway), $(tail -2 "$W/wf.1.log"))"
wf --install --folder > "$W/wf.2.log" 2>&1 && [ "$(wfst)" = installed ] && [ "$(wfway)" = folder ] && [ ! -e "$wfd" ] && cmp -s "$wfg/d3d11.dll" "$FIX/d3d11-wolf.dll" \
  && /usr/bin/grep -qF '"d3d11"="native,builtin"' "$wfp/user.reg" && [ "$(cat "$gvdf")" = "$wfbefore" ] \
  && say ok "wolf by the row: installing beside the game takes the row's way out and writes the override" || say FAIL "wolf by the row: to the folder ($(wfst) $(wfway), $(tail -2 "$W/wf.2.log"))"
wf --install --plugin > "$W/wf.3.log" 2>&1 && [ "$(wfst)" = installed ] && [ "$(wfway)" = plugin ] && [ ! -e "$wfg/d3d11.dll" ] && ! /usr/bin/grep -q 'native,builtin' "$wfp/user.reg" \
  && say ok "wolf by the row: and back by the row: the d3d11.dll and its override are gone" || say FAIL "wolf by the row: to the row ($(wfst) $(wfway), $(tail -2 "$W/wf.3.log"))"
wf --restore > "$W/wf.4.log" 2>&1; [ "$(wfst)" = absent ] && [ ! -e "$wfd" ] && [ "$(cat "$gvdf")" = "$wfbefore" ] \
  && say ok "wolf by the row: restore takes it out" || say FAIL "wolf by the row: restore ($(wfst), $(tail -2 "$W/wf.4.log"))"

# Game fixes laid down before the game (notproton-game-fixes-ahead.sh, game-fixes-ahead.txt): each
# game's own installer, run with MGVF_FIX_AHEAD=1, puts into NotProton's plugins folder what it
# puts there for the game, so a game installed later reads its fix as in place.
ah="$W/ahead/home"; ahnp="$ah/Library/Application Support/notproton"; ahp="$ahnp/plugins"; ahs="$ah/Library/Application Support/Steam"
mkdir -p "$ahs/steamapps"
ahn="$(/usr/bin/grep -c -v -E '^[[:space:]]*(#|$)' "$FIX/game-fixes-ahead.txt")"
# The games whose switch alone goes in ahead (game-switches-ahead.txt, 2026-12-14): --list names them too.
ahswn="$(/usr/bin/grep -c -v -E '^[[:space:]]*(#|$)' "$FIX/game-switches-ahead.txt")"
ahswre="$(/usr/bin/grep -v -E '^[[:space:]]*(#|$)' "$FIX/game-switches-ahead.txt" | cut -d'|' -f1 | paste -sd'|' -)"
aenv() { HOME="$ah" MGVF_NOTPROTON_VERSION=1.3.1 MGVF_NOTPROTON_FIELDS=all MGVF_NOTPROTON_GROUPS=1 MGVF_STEAM_RUNNING="${ahsteam:-0}" MGVF_NOTPROTON_RUNNING=0 "$@"; }
ahead() { aenv /bin/bash "$FIX/notproton-game-fixes-ahead.sh" "$@"; }
ahst() { ahead --status 2>/dev/null | tail -1; }
[ "$(ahst)" = unavailable ] && ! ahead > /dev/null 2>&1 && [ ! -d "$ahp" ] \
  && say ok "fixes ahead: with no NotProton nothing is laid down" || say FAIL "fixes ahead: no NotProton ($(ahst))"
mkdir -p "$ahnp"; echo host > "$ahnp/plugin-host.dylib"
ahout="$(ahsteam=1 ahead 2>&1)" && ahrc=0 || ahrc=$?
[ "$(ahst)" = absent ] && [ "$ahrc" = 1 ] && printf '%s' "$ahout" | /usr/bin/grep -q "Steam is open" && [ ! -d "$ahp" ] && [ -z "$(ahead --list)" ] \
  && say ok "fixes ahead: absent before an install, and with Steam open the first install is refused with nothing written" || say FAIL "fixes ahead: before ($(ahst), $ahrc)"
mkdir -p "$W/ahead/tmp"
TMPDIR="$W/ahead/tmp" ahead > "$W/ahead.1.log" 2>&1; ahrc=$?
ahlaid="$(ls "$ahp/mgf-game-fixes" 2>/dev/null | /usr/bin/grep -c '^[0-9]*$')"
# NotProton takes 16 apps a row: up to 16 games the Game fix row names each, past 16 it names
# none and shows on every game's page (notproton-plugins.sh), where the loader finds no folder for
# a game without a fix and loads nothing (mgf-game-fixes.c).
ahapps_ok() {
  local n a
  n="$(ahead --list | /usr/bin/grep -v -E "^($ahswre) " | /usr/bin/grep -c ' NOTPROTON_MGF_GAME_FIX$')"
  a="$(/usr/bin/awk '/^\[/ { on = ($0 == "[NOTPROTON_MGF_GAME_FIX]") } on && /^apps = / { c++ } END { print c + 0 }' "$ahp/mgf-shared.conf")"
  if [ "$n" -le 16 ]; then [ "$a" = "$n" ] && /usr/bin/grep -qx 'apps = 1382330' "$ahp/mgf-shared.conf"; else [ "$a" = 0 ]; fi
}
[ "$ahrc" = 0 ] && [ "$(ahst)" = installed ] && [ "$ahlaid" = "$ahn" ] && [ "$(ahead --list | cut -d' ' -f1 | sort -u | /usr/bin/grep -c .)" = "$((ahn + ahswn))" ] \
  && /usr/bin/grep -qx '\[NOTPROTON_MGF_GAME_FIX\]' "$ahp/mgf-shared.conf" && ahapps_ok \
  && /usr/bin/grep -qx '1382330 NOTPROTON_MGF_GAME_FIX' <(ahead --list) && /usr/bin/grep -qx '485510 NOTPROTON_MGF_GAME_FIX_LAUNCHED_2' <(ahead --list) \
  && /usr/bin/grep -qx '2651280 NOTPROTON_MGF_GAME_FIX' <(ahead --list) && [ ! -e "$ahp/mgf-game-fixes/2651280" ] \
  && [ ! -e "$ahs/steamapps/compatdata" ] && [ ! -e "$ahs/userdata" ] \
  && say ok "fixes ahead: every game of the table ($ahn) laid down with both closed, each with the row it uses, nothing in Steam's folders; --list names Spider-Man 2's switch too, with nothing laid down for it" \
  || say FAIL "fixes ahead: install ($ahrc, $(ahst), $ahlaid of $ahn, $(tail -3 "$W/ahead.1.log" | tr '\n' '|'))"
[ -z "$(ls -A "$W/ahead/tmp")" ] && say ok "fixes ahead: an install leaves no temporary folder behind" \
  || say FAIL "fixes ahead: temporary folders left ($(ls "$W/ahead/tmp" | /usr/bin/grep -c .))"
# The games whose installers keep a way of their own beside the game, or a row of their own, each
# laid down by the row's part alone (2026-12-08).
ahgw="$ahp/mgf-game-fixes/1593500"
cmp -s "$ahgw/mgf-libSceJobManager-gow.dll" "$FIX/libSceJobManager-gow.dll" && /usr/bin/grep -qx 'equal_depth = greater_equal' "$ahgw/gow-depth-fix.ini" \
  && /usr/bin/grep -qx '1593500 NOTPROTON_MGF_GAME_FIX' <(ahead --list) \
  && say ok "fixes ahead: God of War is laid down with its settings file beside the fix" || say FAIL "fixes ahead: God of War ($(ls "$ahgw" 2>/dev/null | tr '\n' ' '))"
ahmk="$ahp/mgf-game-fixes/976310"
cmp -s "$ahmk/mgf-amd_ags_x64-mk11.dll" "$FIX/amd_ags_x64-mk11.dll" && /usr/bin/grep -qx 'MK11_DX12.exe,MK11.exe|mgf-amd_ags_x64-mk11.dll' "$ahmk/fix.txt" \
  && /usr/bin/grep -qx '976310 NOTPROTON_MGF_GAME_FIX' <(ahead --list) \
  && say ok "fixes ahead: Mortal Kombat 11 is laid down, loaded into both its executables" || say FAIL "fixes ahead: Mortal Kombat 11 ($(ls "$ahmk" 2>/dev/null | tr '\n' ' '))"
ahw3="$ahp/mgf-game-fixes/292030"
cmp -s "$ahw3/mgf-amd_fidelityfx_loader_dx12-w3.dll" "$FIX/amd_fidelityfx_loader_dx12-w3.dll" && /usr/bin/grep -qx 'witcher3.exe|mgf-amd_fidelityfx_loader_dx12-w3.dll' "$ahw3/fix.txt" \
  && /usr/bin/grep -qx '292030 NOTPROTON_MGF_GAME_FIX_LAUNCHED_2' <(ahead --list) \
  && say ok "fixes ahead: The Witcher 3 is laid down, in the launched row that names witcher3.exe" || say FAIL "fixes ahead: The Witcher 3 ($(ahead --list | /usr/bin/grep '^292030 '))"
ahn4="$ahp/mgf-game-fixes/2627260"
cmp -s "$ahn4/mgf-dstorage-ng4.dll" "$FIX/dstorage-ng4.dll" && /usr/bin/grep -qx 'NINJAGAIDEN4-Steam.exe|mgf-dstorage-ng4.dll' "$ahn4/fix.txt" \
  && /usr/bin/grep -qx '2627260 NOTPROTON_MGF_GAME_FIX' <(ahead --list) \
  && say ok "fixes ahead: NINJA GAIDEN 4 is laid down by the row alone, its DLL turning DirectStorage off in the game" \
  || say FAIL "fixes ahead: NINJA GAIDEN 4 ($(ls "$ahn4" 2>/dev/null | tr '\n' ' '))"
ahrm="$ahp/mgf-game-fixes/4084710"
cmp -s "$ahrm/mgf-amd_ags_x64-rayman.dll" "$FIX/amd_ags_x64-rayman.dll" && cmp -s "$ahp/mgf-engine.dylib" "$FIX/mgf-engine.dylib" \
  && /usr/bin/grep -qx '# shared rows: NOTPROTON_MGF_ENGINE NOTPROTON_MGF_GAME_FIX' "$ahp/mgf-4084710.uses" && /usr/bin/grep -qx '\[NOTPROTON_MGF_ENGINE\]' "$ahp/mgf-shared.conf" \
  && [ "$(ahead --list | /usr/bin/grep '^4084710 ' | tr '\n' ' ')" = "4084710 NOTPROTON_MGF_ENGINE 4084710 NOTPROTON_MGF_GAME_FIX " ] \
  && say ok "fixes ahead: Rayman Legends Retold is laid down with the Engine fixes row it does not start without, and --list names both rows" \
  || say FAIL "fixes ahead: Rayman Legends Retold ($(ahead --list | /usr/bin/grep '^4084710 ' | tr '\n' ' '))"
# A choice row a game's note names is not one to switch on with "=1" (Forza Horizon 6's mod
# profile; no game of the table uses one yet): a note that names the profile row beside its Game
# fix row, and the profile's record in the shared file, give the Game fix row alone.
cp "$ahp/mgf-2835570.uses" "$W/ahead/uses.kept"; cp "$ahp/mgf-shared.conf" "$W/ahead/shared.kept"
/usr/bin/sed -i '' 's/^# shared rows: .*/# shared rows: NOTPROTON_MGF_GAME_FIX NOTPROTON_MGF_PROFILE/' "$ahp/mgf-2835570.uses"
/usr/bin/awk '/^\[/ { p = ($0 == "[NOTPROTON_MGF_PROFILE]") } p' "$FIX/np-plugin-shared.conf" >> "$ahp/mgf-shared.conf"
/usr/bin/grep -qx '# shared rows: NOTPROTON_MGF_GAME_FIX NOTPROTON_MGF_PROFILE' "$ahp/mgf-2835570.uses" && /usr/bin/grep -qx 'type = choice' "$ahp/mgf-shared.conf" \
  && [ "$(ahead --list | /usr/bin/grep '^2835570 ')" = '2835570 NOTPROTON_MGF_GAME_FIX' ] \
  && say ok "fixes ahead: a choice row a game's note names is left out of --list" || say FAIL "fixes ahead: choice row ($(ahead --list | /usr/bin/grep '^2835570 ' | tr '\n' ' '))"
mv "$W/ahead/uses.kept" "$ahp/mgf-2835570.uses"; mv "$W/ahead/shared.kept" "$ahp/mgf-shared.conf"
ahn3="$ahp/mgf-game-fixes/1369760"
[ "$(ls "$ahn3/system32" 2>/dev/null | /usr/bin/grep -c .)" = 4 ] && cmp -s "$ahn3/system32/d3d9.dll" "$FIX/ng3-d3d9.dll" && cmp -s "$ahn3/system32/qasf.dll" "$FIX/ng3-qasf.dll" \
  && [ -z "$(ls -A "$ahn3/stock" 2>/dev/null)" ] && /usr/bin/grep -qx '\[NOTPROTON_MGF_NG3_DLLS_1369760\]' "$ahp/mgf-1369760.conf" \
  && /usr/bin/grep -qx 'overrides = d3d9,qasf,quartz,winegstreamer=n,b' "$ahp/mgf-1369760.conf" && /usr/bin/grep -qx 'apps = 1369760' "$ahp/mgf-1369760.conf" \
  && [ "$(ahead --list | /usr/bin/grep '^1369760 ')" = '1369760 NOTPROTON_MGF_NG3_DLLS_1369760' ] \
  && say ok "fixes ahead: NINJA GAIDEN 3's four DLLs are laid down by a row of its own, which --list names" \
  || say FAIL "fixes ahead: NINJA GAIDEN 3 ($(ls "$ahn3" 2>/dev/null | tr '\n' ' '))"
# Forza Horizon 5: its DLL (which writes the WebView2 values at the game's start), the Game fix row
# and the game's own Xbox Live sign in row, both listed; no prefix (2026-12-08).
ahf5="$ahp/mgf-game-fixes/1551360"
cmp -s "$ahf5/mgf-fh5-plugin.dll" "$FIX/fh5-plugin.dll" && /usr/bin/grep -qx 'ForzaHorizon5.exe|mgf-fh5-plugin.dll' "$ahf5/fix.txt" \
  && /usr/bin/grep -qx '\[NOTPROTON_MGF_FH5_SIGNIN_1551360\]' "$ahp/mgf-1551360.conf" && /usr/bin/grep -qx '# shared rows: NOTPROTON_MGF_GAME_FIX' "$ahp/mgf-1551360.conf" \
  && /usr/bin/grep -qx 'apps = 1551360' "$ahp/mgf-1551360.conf" \
  && [ "$(ahead --list | /usr/bin/grep '^1551360 ' | tr '\n' ' ')" = "1551360 NOTPROTON_MGF_FH5_SIGNIN_1551360 1551360 NOTPROTON_MGF_GAME_FIX " ] \
  && say ok "fixes ahead: Forza Horizon 5 is laid down with its Game fix row and its own sign-in row, which --list names both" \
  || say FAIL "fixes ahead: Forza Horizon 5 ($(ls "$ahf5" 2>/dev/null | tr '\n' ' '), $(ahead --list | /usr/bin/grep '^1551360 ' | tr '\n' ' '))"
# Phantom Blade Zero: its decoder by a row of its own, the Engine fixes row it does not start
# without on NotProton's own ntdll. Nothing of the pipeline cache: since 2026-12-15 it is MacGameFix's
# Pipeline cache plugin, which the app installs and switches on (until then a descriptor of the fix's
# and a launch option that waited for the game).
ahpz="$ahp/mgf-game-fixes/4115450"
cmp -s "$ahpz/system32/msmpeg2vdec.dll" "$FIX/msmpeg2vdec-sw.dll" && [ -z "$(ls -A "$ahpz/stock" 2>/dev/null)" ] \
  && /usr/bin/grep -qx '\[NOTPROTON_MGF_PBZ_DLLS_4115450\]' "$ahp/mgf-4115450.conf" && /usr/bin/grep -qx '# shared rows: NOTPROTON_MGF_ENGINE NOTPROTON_MGF_GAME_FIX' "$ahp/mgf-4115450.conf" \
  && cmp -s "$ahpz/mgf-rawinput-fix.dll" "$FIX/rawinput-fix.dll" && [ "$(/usr/bin/grep -v '^#' "$ahpz/fix.txt")" = 'PBZ.exe|mgf-rawinput-fix.dll|user32.dll:GetRawInputDeviceList' ] \
  && /usr/bin/grep -qx 'overrides = msvcp140,msvcp140_1,msvcp140_2,msvcp140_atomic_wait,msvcp140_codecvt_ids,vcruntime140,vcruntime140_1,vcruntime140_threads,msmpeg2vdec=n,b' "$ahp/mgf-4115450.conf" \
  && [ ! -e "$ahp/notproton-rosetta-pipeline-cache.dylib" ] && ! /usr/bin/grep -q PIPELINE_CACHE "$ahp/mgf-shared.conf" && [ ! -e "$ahp/rosetta-pipeline-cache.conf" ] \
  && [ "$(ahead --list | /usr/bin/grep '^4115450 ' | tr '\n' ' ')" = "4115450 NOTPROTON_MGF_ENGINE 4115450 NOTPROTON_MGF_GAME_FIX 4115450 NOTPROTON_MGF_PBZ_DLLS_4115450 " ] \
  && say ok "fixes ahead: Phantom Blade Zero's decoder and overrides are laid down by a row of its own with Engine fixes, the raw-input fix by the Game fix row, nothing of the pipeline cache, and --list names the three rows" \
  || say FAIL "fixes ahead: Phantom Blade Zero ($(ls "$ahpz" 2>/dev/null | tr '\n' ' '); $(ahead --list | /usr/bin/grep '^4115450 ' | tr '\n' ' '))"
# Without the raw-input fix's DLL, what was laid down reads half (gfr_also_ahead's status), and the next
# install puts it back.
[ "$(ahst)" = installed ] && rm -f "$ahpz/mgf-rawinput-fix.dll" && [ "$(ahst)" = half ] \
  && ahead > /dev/null 2>&1 && [ "$(ahst)" = installed ] && cmp -s "$ahpz/mgf-rawinput-fix.dll" "$FIX/rawinput-fix.dll" \
  && say ok "fixes ahead: Phantom Blade Zero without the raw-input fix's DLL reads half, and the next install puts it back" \
  || say FAIL "fixes ahead: Phantom Blade Zero's raw-input DLL ($(ahst))"
# What was laid down is what the game's own installer writes: once Steam has the game, its install
# by the row reads it as in place.
ahg="$ahs/steamapps/common/P5S"; ahpfx="$ahs/steamapps/compatdata/1382330/pfx"
mkdir -p "$ahg" "$ahpfx/drive_c" "$ahs/config"; : > "$ahg/game.exe"; printf 'x\nRosetta\n' > "$ahs/steamapps/compatdata/1382330/notproton-build"
printf '"AppState"\n{\n\t"appid"\t\t"1382330"\n\t"installdir"\t\t"P5S"\n}\n' > "$ahs/steamapps/appmanifest_1382330.acf"
printf '"InstallConfigStore"\n{\n\t"Software"\n\t{\n\t\t"Valve"\n\t\t{\n\t\t\t"Steam"\n\t\t\t{\n\t\t\t\t"CompatToolMapping"\n\t\t\t\t{\n\t\t\t\t\t"1382330"\n\t\t\t\t\t{\n\t\t\t\t\t\t"name"\t\t"notproton-fex-rosetta-41303"\n\t\t\t\t\t}\n\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n}\n' > "$ahs/config/config.vdf"
ahp5() { aenv env MGVF_BOTTLE="$ahpfx" /bin/bash "$FIX/install-p5s-bridge.sh" "$ahg" "$@"; }
ahp5st="$(ahp5 --status 2>/dev/null)"
printf '%s\n' "$ahp5st" | /usr/bin/grep -qx 'way: plugin' && [ "$(printf '%s\n' "$ahp5st" | tail -1)" = installed ] \
  && say ok "fixes ahead: a game Steam then has reads its fix as installed by the row, the same files its own installer writes" \
  || say FAIL "fixes ahead: the game's own status ($(printf '%s' "$ahp5st" | tr '\n' '|'))"
[ "$(ahst)" = installed ] && ahead --restore > /dev/null 2>&1 && [ "$(ahst)" = absent ] && [ -d "$ahp/mgf-game-fixes/1382330" ] \
  && [ "$(ls "$ahp/mgf-game-fixes" | /usr/bin/grep -c '^[0-9]*$')" = 1 ] && /usr/bin/grep -qx 'apps = 1382330' "$ahp/mgf-shared.conf" \
  && say ok "fixes ahead: a game Steam has is left to its own install: not counted, and not taken out by a restore of the rest" \
  || say FAIL "fixes ahead: restore with a game Steam has ($(ahst))"
# The pipeline cache's descriptor as a NotProton that reads "improves" and "group" has it is 9 lines,
# and until 2026-12-08 only one of 8 or fewer was taken out: it and its library stayed.
[ ! -e "$ahp/mgf-game-fixes/4115450" ] && [ ! -e "$ahp/mgf-4115450.conf" ] && [ ! -e "$ahp/rosetta-pipeline-cache.conf" ] \
  && [ ! -e "$ahp/notproton-rosetta-pipeline-cache.dylib" ] \
  && say ok "fixes ahead: Phantom Blade Zero's restore takes its row, the pipeline cache's descriptor and its library out" \
  || say FAIL "fixes ahead: Phantom Blade Zero's restore ($(ls "$ahp" | tr '\n' ' '))"
ahead > /dev/null 2>&1; rm -f "$ahp/mgf-game-fixes/2835570/fix.txt"
[ "$(ahst)" = half ] && ahsteam=1 ahead > /dev/null 2>&1 && [ "$(ahst)" = installed ] \
  && say ok "fixes ahead: once some are in, one out of date is put right with Steam open too, as the agent does after a new catalog" \
  || say FAIL "fixes ahead: upkeep ($(ahst))"
# A setting someone chose in God of War's file is kept by the upkeep.
sed -i '' 's/^equal_depth = .*/equal_depth = less_equal/' "$ahp/mgf-game-fixes/1593500/gow-depth-fix.ini"
ahsteam=1 ahead > /dev/null 2>&1; [ "$(ahst)" = installed ] && /usr/bin/grep -qx 'equal_depth = less_equal' "$ahp/mgf-game-fixes/1593500/gow-depth-fix.ini" \
  && say ok "fixes ahead: God of War's chosen setting is kept by a later install" || say FAIL "fixes ahead: God of War's setting ($(ahst))"
# Once Steam has Rayman Legends Retold and NINJA GAIDEN 3, their own installers read what was laid
# down ahead as their row's way, in place: Engine fixes with it, and the DLLs NotProton stages.
ahrg="$ahs/steamapps/common/Rayman Legends Retold"; ahn3g="$ahs/steamapps/common/NG3"; ahn3p="$ahs/steamapps/compatdata/1369760/pfx"
mkdir -p "$ahrg" "$ahs/steamapps/compatdata/4084710/pfx/drive_c" "$ahn3g" "$ahn3p/drive_c/windows/system32"
: > "$ahrg/RaymanLegendsRetold_steam.exe"; : > "$ahn3g/NINJA GAIDEN 3 Razor's Edge.exe"
printf 'WINE REGISTRY Version 2\n' > "$ahn3p/user.reg"; printf 'WINE REGISTRY Version 2\n' > "$ahn3p/system.reg"
for ahid in 4084710 1369760; do printf 'x\nRosetta\n' > "$ahs/steamapps/compatdata/$ahid/notproton-build"; done
printf '"AppState"\n{\n\t"appid"\t\t"4084710"\n\t"installdir"\t\t"Rayman Legends Retold"\n}\n' > "$ahs/steamapps/appmanifest_4084710.acf"
printf '"AppState"\n{\n\t"appid"\t\t"1369760"\n\t"installdir"\t\t"NG3"\n}\n' > "$ahs/steamapps/appmanifest_1369760.acf"
/usr/bin/perl -0pi -e 's/("CompatToolMapping"\n\t*\{\n)/$1\t\t\t\t\t"4084710"\n\t\t\t\t\t{\n\t\t\t\t\t\t"name"\t\t"notproton-fex-rosetta-41303"\n\t\t\t\t\t}\n/' "$ahs/config/config.vdf"
ahrmst="$(aenv env MGVF_BOTTLE="$ahs/steamapps/compatdata/4084710/pfx" /bin/bash "$FIX/install-rayman-retold-fix.sh" "$ahrg" --status 2>/dev/null)"
ahn3st="$(aenv env MGVF_BOTTLE="$ahn3p" /bin/bash "$FIX/install-ng3-fix.sh" "$ahn3g" --status 2>/dev/null)"
printf '%s\n' "$ahrmst" | /usr/bin/grep -qx 'way: plugin' && [ "$(printf '%s\n' "$ahrmst" | tail -1)" = installed ] \
  && printf '%s\n' "$ahn3st" | /usr/bin/grep -qx 'way: plugin' && [ "$(printf '%s\n' "$ahn3st" | tail -1)" = installed ] \
  && say ok "fixes ahead: once Steam has them, Rayman Legends Retold and NINJA GAIDEN 3 read what was laid down as installed by their rows" \
  || say FAIL "fixes ahead: own status once Steam has them ($(printf '%s' "$ahrmst" | tr '\n' '|'); $(printf '%s' "$ahn3st" | tr '\n' '|'))"
# NINJA GAIDEN 3 after a start, with its DLLs staged in the prefix by NotProton: its own install
# keeps the row's way, and its restore takes the staged DLLs out with the row. Laid down ahead,
# nothing of the prefix's own was kept (stock/ is empty), so nothing is put back in their place.
ahn3s="$ahn3p/drive_c/windows/system32"
ahn3r() { aenv env MGVF_BOTTLE="$ahn3p" /bin/bash "$FIX/install-ng3-fix.sh" "$ahn3g" "$@"; }
ahn3stage() { for ahd3 in d3d9 qasf quartz winegstreamer; do cp "$FIX/ng3-$ahd3.dll" "$ahn3s/$ahd3.dll"; done; }
# Steam's launch options for the game, which a start in Steam leaves.
ahn3v="$ahs/userdata/1/config/localconfig.vdf"; mkdir -p "$(dirname "$ahn3v")"
printf '"UserLocalConfigStore"\n{\n\t"Software" { "Valve" { "Steam" { "apps" {\n\t\t"1369760"\n\t\t{\n\t\t\t"LaunchOptions"\t\t"%%command%%"\n\t\t}\n\t} } } }\n}\n' > "$ahn3v"
ahn3v0="$(cat "$ahn3v")"
ahn3stage
ahn3r --install > "$W/ahead.ng3.1.log" 2>&1 && ahn3st="$(ahn3r --status 2>/dev/null)" && printf '%s\n' "$ahn3st" | /usr/bin/grep -qx 'way: plugin' \
  && [ "$(printf '%s\n' "$ahn3st" | tail -1)" = installed ] && [ "$(ls "$ahn3/system32" | /usr/bin/grep -c .)" = 4 ] && cmp -s "$ahn3/system32/d3d9.dll" "$FIX/ng3-d3d9.dll" \
  && /usr/bin/grep -q 'NOTPROTON_MGF_NG3_DLLS_1369760=1 ' "$ahn3v" \
  && /usr/bin/grep -qx '\[NOTPROTON_MGF_NG3_DLLS_1369760\]' "$ahp/mgf-1369760.conf" && ! /usr/bin/grep -q 'AppDefaults' "$ahn3p/user.reg" \
  && say ok "fixes ahead: NINJA GAIDEN 3's own install after a start keeps the row laid down ahead, with no override of its own" \
  || say FAIL "fixes ahead: NINJA GAIDEN 3's own install ($(printf '%s' "$ahn3st" | tr '\n' '|'), $(tail -2 "$W/ahead.ng3.1.log" | tr '\n' '|'))"
ahn3stage
ahn3r --restore > "$W/ahead.ng3.2.log" 2>&1 && [ "$(ahn3r --status 2>/dev/null | tail -1)" = absent ] && [ -z "$(ls -A "$ahn3s")" ] \
  && [ ! -e "$ahp/mgf-1369760.conf" ] && [ ! -e "$ahn3" ] && [ "$(cat "$ahn3v")" = "$ahn3v0" ] \
  && say ok "fixes ahead: NINJA GAIDEN 3's own restore takes the row out and the DLLs it staged, with no copy of the prefix's own to put back" \
  || say FAIL "fixes ahead: NINJA GAIDEN 3's own restore ($(ls -A "$ahn3s" | tr '\n' ' '), $(tail -2 "$W/ahead.ng3.2.log" | tr '\n' '|'))"
# Phantom Blade Zero once Steam has it and NotProton has made its prefix on the 41303 Rosetta tool,
# with the rows the app switched on, the Pipeline cache row's among them: what was laid down reads
# as the row's way. A descriptor an earlier ahead install laid down for the cache (until
# 2026-12-15) reads half once the app lists its Pipeline cache plugin (the hand-over), until the
# agent's install (the row's way) takes it out; nothing goes into the prefix's registry or
# system32, where NotProton copies the decoder.
ahpg="$ahs/steamapps/common/PBZ"; ahpp="$ahs/steamapps/compatdata/4115450/pfx"
mkdir -p "$ahpg" "$ahpp/drive_c/windows/system32"; : > "$ahpg/PBZ.exe"
printf 'WINE REGISTRY Version 2\n' > "$ahpp/user.reg"; printf 'WINE REGISTRY Version 2\n' > "$ahpp/system.reg"
printf '27.0.0.41303-fex\nCrossOver Preview 27.0.0.41303 - Rosetta\n' > "$ahs/steamapps/compatdata/4115450/notproton-build"
printf '"AppState"\n{\n\t"appid"\t\t"4115450"\n\t"installdir"\t\t"PBZ"\n}\n' > "$ahs/steamapps/appmanifest_4115450.acf"
printf '"UserLocalConfigStore"\n{\n\t"Software" { "Valve" { "Steam" { "apps" {\n\t\t"4115450"\n\t\t{\n\t\t\t"LaunchOptions"\t\t"NOTPROTON_MGF_PBZ_DLLS_4115450=1 NOTPROTON_MGF_ENGINE=1 NOTPROTON_MGF_GAME_FIX=1 NOTPROTON_MGF_PIPELINE_CACHE=1 %%command%%"\n\t\t}\n\t} } } }\n}\n' > "$ahn3v"
ahpb() { aenv env MGVF_BOTTLE="$ahpp" /bin/bash "$FIX/install-pbz-fix.sh" "$ahpg" "$@"; }
printf '%s\n' '[NOTPROTON_ROSETTA_PIPELINE_CACHE]' 'label = Rosetta pipeline cache' 'group = MacGameFix / Performance' \
  "description = Keeps the GPU code of the pipelines D3DMetal compiles in a Rosetta game, beyond Metal's 1.1 GB cache" \
  'improves = 4115450 The game recompiles its shaders each time it is launched.' 'section = dev' 'on = 1' 'inject = 1' \
  'requires = Library/Application Support/notproton/plugins/notproton-rosetta-pipeline-cache.dylib' > "$ahp/rosetta-pipeline-cache.conf"
ahmgf="$ah/Library/Application Support/MacGameFix"; mkdir -p "$ahmgf"
printf 'NOTPROTON_MGF_PIPELINE_CACHE 1.0.0\n' > "$ahmgf/notproton-plugins.installed"
printf 'NOTPROTON_MGF_PIPELINE_CACHE 4115450 done\n' > "$ahmgf/notproton-plugins.wanted"
ahpbst="$(ahpb --status 2>&1)"
printf '%s\n' "$ahpbst" | /usr/bin/grep -qx 'way: plugin' && [ "$(printf '%s\n' "$ahpbst" | tail -1)" = half ] \
  && printf '%s\n' "$ahpbst" | /usr/bin/grep -q "^Why: the Pipeline cache plugin takes the place of an earlier install's descriptor for the pipeline cache, plugins/rosetta-pipeline-cache.conf" \
  && say ok "fixes ahead: once Steam has Phantom Blade Zero, its own status reads what was laid down as its row's, half while an earlier ahead install's cache descriptor is there" \
  || say FAIL "fixes ahead: Phantom Blade Zero's own status ($(printf '%s' "$ahpbst" | tr '\n' '|'))"
aenv env MGVF_FIX_WAY=plugin MGVF_BOTTLE="$ahpp" /bin/bash "$FIX/install-pbz-fix.sh" "$ahpg" > "$W/ahead.pbz.1.log" 2>&1
ahpbst="$(ahpb --status 2>/dev/null)"
printf '%s\n' "$ahpbst" | /usr/bin/grep -qx 'way: plugin' && [ "$(printf '%s\n' "$ahpbst" | tail -1)" = installed ] \
  && /usr/bin/grep -q 'NOTPROTON_MGF_PIPELINE_CACHE=1 ' "$ahn3v" && ! /usr/bin/grep -q 'AppDefaults' "$ahpp/user.reg" && [ -z "$(ls -A "$ahpp/drive_c/windows/system32")" ] \
  && [ ! -e "$ahp/rosetta-pipeline-cache.conf" ] \
  && /usr/bin/grep -qx '# shared rows: NOTPROTON_MGF_ENGINE NOTPROTON_MGF_GAME_FIX' "$ahp/mgf-4115450.conf" && cmp -s "$ahp/mgf-game-fixes/4115450/mgf-rawinput-fix.dll" "$FIX/rawinput-fix.dll" \
  && say ok "fixes ahead: Phantom Blade Zero's install by its row then takes the earlier cache descriptor out, and puts nothing in the prefix" \
  || say FAIL "fixes ahead: Phantom Blade Zero's own install ($(printf '%s' "$ahpbst" | tr '\n' '|'), $(tail -3 "$W/ahead.pbz.1.log" | tr '\n' '|'))"
# Its restore after a start, with the decoder NotProton copied into the prefix. Laid down ahead,
# nothing of the prefix's own was kept (stock/ is empty), so the decoder goes and none is put back,
# as for NINJA GAIDEN 3. The switches the app put in (RowsByGame), the Pipeline cache row's among
# them, are in its own journal, not the installer's, and stay.
cp "$FIX/msmpeg2vdec-sw.dll" "$ahpp/drive_c/windows/system32/msmpeg2vdec.dll"
ahpbr="$(ahpb --restore 2>"$W/ahead.pbz.2.log" | tail -1)"
case "$ahpbr" in restored*) true ;; *) false ;; esac && [ "$(ahpb --status 2>/dev/null | tail -1)" = absent ] \
  && [ ! -e "$ahp/mgf-4115450.conf" ] && [ ! -e "$ahp/mgf-game-fixes/4115450" ] && [ -z "$(ls -A "$ahpp/drive_c/windows/system32")" ] \
  && [ ! -e "$ahp/rosetta-pipeline-cache.conf" ] \
  && /usr/bin/grep -qF '"NOTPROTON_MGF_PBZ_DLLS_4115450=1 NOTPROTON_MGF_ENGINE=1 NOTPROTON_MGF_GAME_FIX=1 NOTPROTON_MGF_PIPELINE_CACHE=1 %command%"' "$ahn3v" \
  && say ok "fixes ahead: Phantom Blade Zero's own restore takes the row and the staged decoder out, and leaves the app's switches" \
  || say FAIL "fixes ahead: Phantom Blade Zero's own restore ($ahpbr, $(ahpb --status 2>/dev/null | tr '\n' '|'), $(/usr/bin/grep LaunchOptions "$ahn3v"), $(ls "$ahp" | tr '\n' ' '))"
rm -rf "$ahpg" "$ahs/steamapps/compatdata/4115450" "$ahs/steamapps/appmanifest_4115450.acf" "$ahmgf"
rm -rf "$ahs/userdata" "$ahrg" "$ahn3g" "$ahs/steamapps/compatdata/4084710" "$ahs/steamapps/compatdata/1369760" "$ahs/steamapps/appmanifest_4084710.acf" "$ahs/steamapps/appmanifest_1369760.acf"
# Each of those installers run ahead on its own: one word last, nothing beside the game, nothing in
# the prefix's folder, and the game's launch options as they were with Steam closed.
ahd="$W/ahead/direct"; ahdh="$ahd/home"; ahdl="$ahd/steamapps"
mkdir -p "$ahdh/Library/Application Support/notproton"; echo host > "$ahdh/Library/Application Support/notproton/plugin-host.dylib"
ahdv="$ahdh/Library/Application Support/Steam/userdata/1/config/localconfig.vdf"; mkdir -p "$(dirname "$ahdv")"
{ printf '"UserLocalConfigStore"\n{\n\t"Software" { "Valve" { "Steam" { "apps" {\n'
  for ahid in 1593500 976310 4084710 292030 1369760 2627260 1551360 4115450; do printf '\t\t"%s"\n\t\t{\n\t\t\t"LaunchOptions"\t\t"%%command%%"\n\t\t}\n' "$ahid"; done
  printf '\t} } } }\n}\n'; } > "$ahdv"
ahdv0="$(cat "$ahdv")"
ahdrun() { HOME="$ahdh" MGVF_NOTPROTON_VERSION=1.3.1 MGVF_NOTPROTON_FIELDS=all MGVF_NOTPROTON_GROUPS=1 MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 \
  MGVF_FIX_AHEAD=1 MGVF_GAME_APPID="$1" MGVF_BOTTLE="$ahdl/compatdata/$1/pfx" /bin/bash "$FIX/$2" "$ahdl/common/$1" "$3" --plugin 2>/dev/null < /dev/null | tail -1; }
while IFS='|' read -r ahid ahinst ahexe; do
  mkdir -p "$ahdl/compatdata/$ahid/pfx/drive_c" "$(dirname "$ahdl/common/$ahid/$ahexe")"; : > "$ahdl/common/$ahid/$ahexe"
  ahd0="$(cd "$ahdl" && find . | sort)"
  [ "$(ahdrun "$ahid" "$ahinst" --status)" = absent ] && [ "$(ahdrun "$ahid" "$ahinst" --install)" = installed ] && [ "$(ahdrun "$ahid" "$ahinst" --status)" = installed ] \
    && [ "$(cd "$ahdl" && find . | sort)" = "$ahd0" ] && [ "$(cat "$ahdv")" = "$ahdv0" ] \
    && [ "$(ahdrun "$ahid" "$ahinst" --restore)" = restored ] && [ "$(ahdrun "$ahid" "$ahinst" --status)" = absent ] \
    && say ok "fixes ahead: $ahinst run ahead says absent, installed and restored, with nothing beside the game, in the prefix or in the launch options" \
    || say FAIL "fixes ahead: $ahinst run ahead ($(ahdrun "$ahid" "$ahinst" --status))"
done <<'AHEOF'
1593500|install-gow-fix.sh|GoW.exe
976310|install-mk11-fix.sh|Binaries/Retail/MK11_DX12.exe
4084710|install-rayman-retold-fix.sh|RaymanLegendsRetold_steam.exe
292030|install-w3-fix.sh|bin/x64_dx12/witcher3.exe
1369760|install-ng3-fix.sh|NINJA GAIDEN 3 Razor's Edge.exe
2627260|install-ng4-fix.sh|NINJAGAIDEN4-Steam.exe
1551360|install-fh5-fix.sh|ForzaHorizon5.exe
4115450|install-pbz-fix.sh|PBZ.exe
AHEOF
# Phantom Blade Zero ahead where the raw-input part cannot go in: the rest is laid down and reads installed,
# the install says why the part is not, and a loader MacGameFix did not ship is left as it was. Without
# NotProton's plugin host the Engine fixes row does not go in, nor the part with it.
ahdp="$ahdh/Library/Application Support/notproton/plugins"; ahdpz="$ahdp/mgf-game-fixes/4115450"
ahdfull() { HOME="$ahdh" MGVF_NOTPROTON_VERSION=1.3.1 MGVF_NOTPROTON_FIELDS=all MGVF_NOTPROTON_GROUPS=1 MGVF_STEAM_RUNNING=0 MGVF_NOTPROTON_RUNNING=0 \
  MGVF_FIX_AHEAD=1 MGVF_GAME_APPID=4115450 MGVF_BOTTLE="$ahdl/compatdata/4115450/pfx" /bin/bash "$FIX/install-pbz-fix.sh" "$ahdl/common/4115450" "$1" --plugin < /dev/null; }
mkdir -p "$ahdp"
for ahcase in loader host; do
  if [ "$ahcase" = loader ]; then printf 'MZ another loader' > "$ahdp/mgf-game-fixes.dll"
    ahwhy="note: the raw-input fix is not put in here: NotProton's plugins folder has an mgf-game-fixes.dll that MacGameFix did not ship"
  else mv "$ahdh/Library/Application Support/notproton/plugin-host.dylib" "$ahd/plugin-host.dylib.aside"
    ahwhy="note: the raw-input fix is not put in here: only NotProton's Game fix row loads it, and it goes in with the Engine fixes row: on NotProton's 41303, 41428 or 41531 runner on Rosetta, with its plugin host"; fi
  ahout="$(ahdfull --install 2>&1)" && ahrc=0 || ahrc=$?
  [ "$ahrc" = 0 ] && [ "$(printf '%s\n' "$ahout" | tail -1)" = installed ] && printf '%s\n' "$ahout" | /usr/bin/grep -qxF "$ahwhy" \
    && [ "$(ahdfull --status 2>/dev/null | tail -1)" = installed ] && [ -f "$ahdpz/row.template" ] && [ ! -e "$ahdpz/fix.txt" ] && [ ! -e "$ahdpz/mgf-rawinput-fix.dll" ] \
    && { [ "$ahcase" != loader ] || [ "$(cat "$ahdp/mgf-game-fixes.dll")" = 'MZ another loader' ]; } \
    && [ "$(ahdfull --restore 2>/dev/null | tail -1)" = restored ] && [ "$(ahdfull --status 2>/dev/null | tail -1)" = absent ] && [ ! -e "$ahdpz" ] \
    && { [ "$ahcase" != loader ] || [ "$(cat "$ahdp/mgf-game-fixes.dll")" = 'MZ another loader' ]; } \
    && say ok "fixes ahead: Phantom Blade Zero where the raw-input part cannot go in ($ahcase): the rest is laid down and reads installed, and the install says why" \
    || say FAIL "fixes ahead: Phantom Blade Zero without the raw-input part ($ahcase, $ahrc, $(printf '%s' "$ahout" | tail -3 | tr '\n' '|'), $(ls -A "$ahdpz" 2>/dev/null | tr '\n' ' '))"
  rm -f "$ahdp/mgf-game-fixes.dll"; [ ! -f "$ahd/plugin-host.dylib.aside" ] || mv "$ahd/plugin-host.dylib.aside" "$ahdh/Library/Application Support/notproton/plugin-host.dylib"
done
# A fix that needs the game's own files as well (gfr_also_install) cannot be laid down ahead
# unless it defines gfr_also_ahead. Since NINJA GAIDEN 4's DLL turns DirectStorage off itself
# (2026-12-08) the one installer with gfr_also_install, Phantom Blade Zero's, has gfr_also_ahead
# too, so a stub without it keeps the refusal tested: nothing written, not even the prefix's
# folder.
ahstub="$W/ahead/stub"; mkdir -p "$ahstub/game"; : > "$ahstub/game/Stub.exe"
printf '%s\n' 'set -euo pipefail' '. "$1/game-fix-row.sh"' 'gfr_setup "$2" Stub.exe "$1/dstorage-ng4.dll"' \
  'gfr_also_install() { :; }' 'gfr_main "$0" "$3" "$4" "$2"' 'echo "the installer'"'"'s own way"' > "$ahstub/stub.sh"
ahout="$(aenv env MGVF_FIX_AHEAD=1 MGVF_GAME_APPID=990099 MGVF_BOTTLE="$ahstub/pfx/pfx" /bin/bash "$ahstub/stub.sh" "$FIX" "$ahstub/game" --install --plugin 2>&1)" && ahrc=0 || ahrc=$?
[ "$ahrc" != 0 ] && printf '%s\n' "$ahout" | /usr/bin/grep -q 'cannot be laid down before the game' && [ ! -e "$ahp/mgf-game-fixes/990099" ] \
  && [ ! -e "$ahstub/pfx" ] && [ "$(ls -A "$ahstub/game")" = Stub.exe ] \
  && say ok "fixes ahead: a fix that needs the game's own files as well is refused ahead, with nothing written" || say FAIL "fixes ahead: gfr_also_install ahead ($ahrc, $ahout)"
# Nor Marvel's Spider-Man 2's, whose shaders are rebuilt from the game's own executable: an install
# ahead is refused with nothing fetched or written, its status ahead is the row's, and it is not in
# the table. The menu-bar agent installs it once Steam has the game (Agent.adoptFound).
ahs2="$W/ahead/sm2"; ahs2t="$W/ahead/sm2-tools"; mkdir -p "$ahs2"
ahs2env() { aenv env MGVF_FIX_AHEAD=1 MGVF_GAME_APPID=2651280 MGVF_BOTTLE="$W/ahead/sm2pfx/pfx" MGVF_SM2_TOOLS="$ahs2t" /bin/bash "$FIX/install-sm2-fix.sh" "$ahs2" "$@"; }
ahs20="$(cd "$W/ahead" && find . | sort)"
ahout="$(ahs2env --install --plugin 2>&1)" && ahrc=0 || ahrc=$?
[ "$ahrc" = 1 ] && printf '%s\n' "$ahout" | /usr/bin/grep -qF "rebuilds its shaders from the game's own Spider-Man2.exe, so it cannot be laid down before the game" \
  && [ "$(cd "$W/ahead" && find . | sort)" = "$ahs20" ] && [ ! -e "$ahs2t" ] && [ "$(ahs2env --status 2>/dev/null | tail -1)" = absent ] \
  && ! /usr/bin/grep -q '^2651280|' "$FIX/game-fixes-ahead.txt" \
  && say ok "fixes ahead: Spider-Man 2's fix, rebuilt from the game's executable, is refused ahead with nothing fetched or written, and is not in the table" \
  || say FAIL "fixes ahead: Spider-Man 2 ($ahrc, $ahout)"
# Every table line names a game its installer has an MGVF-GAME line for.
ahbad=""; while IFS='|' read -r ahid ahinst ahtitle ahrest; do
  /usr/bin/grep -q "^# MGVF-GAME: $ahtitle |" "$FIX/$ahinst" 2>/dev/null || ahbad="$ahbad $ahid"
done < <(/usr/bin/grep -v -E '^[[:space:]]*(#|$)' "$FIX/game-fixes-ahead.txt")
[ -z "$ahbad" ] && say ok "fixes ahead: each game of the table is one its installer names" || say FAIL "fixes ahead: unknown titles:$ahbad"
# And every line of the switches' table names a game some installer has an MGVF-GAME line for, the
# row its install uses (game-fix-row.sh's gfr_row_for for the executable that line names, the
# launched games' row where the shared rows' "processes" name it), and a game the other table does
# not have. Until the review of 2026-12-14 any Game fix row passed.
ahbad=""; while IFS='|' read -r ahid ahrow ahtitle; do
  ahexe="$(/usr/bin/awk -v t="$ahtitle" '/^# MGVF-GAME: / { n = $0; sub(/^# MGVF-GAME: /, "", n); split(n, f, / \| ?/)
            if (f[1] == t) { print f[2]; exit } }' "$FIX"/install-*.sh)"
  ahwant="$(HOME="$W/ahead/rowfor" /bin/bash -c '. "$1/game-fix-row.sh"; GFR_EXES="$2"; NP_SHARED_TEMPLATE="$1/np-plugin-shared.conf"; gfr_row_for' _ "$FIX" "$ahexe")"
  [ -n "$ahwant" ] || ahwant=NOTPROTON_MGF_GAME_FIX
  [ -n "$ahexe" ] || ahbad="$ahbad $ahid"
  [ "$ahrow" = "$ahwant" ] || ahbad="$ahbad $ahid:$ahrow:not-$ahwant"
  ! /usr/bin/grep -q "^$ahid|" "$FIX/game-fixes-ahead.txt" || ahbad="$ahbad $ahid:twice"
done < <(/usr/bin/grep -v -E '^[[:space:]]*(#|$)' "$FIX/game-switches-ahead.txt")
[ -z "$ahbad" ] && [ "$ahswn" -ge 1 ] && say ok "fixes ahead: each game of the switches' table is one an installer names, with the row its install uses for its executable" || say FAIL "fixes ahead: switches' table:$ahbad"
# The check itself tells the two rows apart: an executable a launcher opens takes the other row.
ahlaunched="$(/usr/bin/sed -n 's/^processes[[:space:]]*=[[:space:]]*//p' "$FIX/np-plugin-shared.conf" | head -1)"
ahother="$(HOME="$W/ahead/rowfor" /bin/bash -c '. "$1/game-fix-row.sh"; GFR_EXES="$2"; NP_SHARED_TEMPLATE="$1/np-plugin-shared.conf"; gfr_row_for' _ "$FIX" "$ahlaunched")"
[ -n "$ahlaunched" ] && [ -n "$ahother" ] && [ "$ahother" != NOTPROTON_MGF_GAME_FIX ] \
  && say ok "fixes ahead: an executable a launcher opens would need another row than the Game fix row, so the check above can fail" || say FAIL "fixes ahead: rows not told apart ($ahlaunched, $ahother)"

# A "Why:" of --status shows under a row of Games, and most rows have no Install: it says the
# problem, never "install again" (the agent or the row's own button does that). F1 25's half
# reason is built from its miss() calls.
whybad="$(cd "$FIX" && /usr/bin/grep -n -E '(Why: |miss ").*[Ii]nstall(ing)? again' install-*.sh game-fix-row.sh notproton-plugins.sh)"
[ -z "$whybad" ] && say ok "no installer's reason under a row says to install again" || say FAIL "reasons that say to install again: $whybad"
# THE PIPELINE CACHE IS ONE PLUGIN (the user, 2026-12-15): its row is defined once, in the plugins
# catalog, for NotProton's Rosetta tools alone, CrossOver Preview x86's included (never FEX, never 26.3,
# where D3DMetal 3 only reads);
# the table switches it on for Phantom Blade Zero, EA SPORTS FC 27 and Forza Horizon 6 alone; no
# installer template or shared row carries it; and the library it loads is the classic-only build.
/usr/bin/python3 - "$FIX" <<'PYPC' && say ok "the pipeline cache is one row, the plugins catalog's: Rosetta tools only, on by the table for PBZ, FC 27 and FH6 alone, in no installer's template, classic only by default" || say FAIL "the pipeline cache's one row"
import json, pathlib, sys
fix = pathlib.Path(sys.argv[1])
plugins = [p for p in json.load(open(fix / "notproton-plugins.json"))["plugins"] if p["id"] == "NOTPROTON_MGF_PIPELINE_CACHE"]
assert len(plugins) == 1
p = plugins[0]
assert p["library"] == "notproton-rosetta-pipeline-cache.dylib" and p["version"] == "1.0.1" and p["label"] == "Pipeline cache"
assert [r for r in p["rest"] if r.startswith("tools")] == ["tools = notproton-fex-rosetta*", "tools = notproton-preview*"]
assert "notproton" not in p.get("worksWith", {}) and p.get("worksWith", {}).get("crossover") == ["27.0.0.41303", "27.0.0.41428", "27.0.0.41531"]
assert p["description"].count(".") == 1 and "not on D3DMetal are not helped" in p["description"]
rows = json.load(open(fix / "notproton-rows.json"))["games"]
on = sorted(g["appid"] for g in rows if "NOTPROTON_MGF_PIPELINE_CACHE" in g["rows"])
assert on == ["2483190", "4080220", "4115450"], on
for t in list(fix.glob("np-plugin-*.conf")):
    assert "PIPELINE_CACHE" not in t.read_text() and "pipeline-cache" not in t.read_text(), t
assert b"NOTPROTON_ROSETTA_PIPELINE_CACHE_FULL" in (fix / "notproton-rosetta-pipeline-cache.dylib").read_bytes()
PYPC

# Steam's launch options, on settings of the test's own (steam-launch-options.pl).
slo="$(/usr/bin/python3 "$FIX/test-steam-launch-options.py" 2>&1)" && say ok "Steam's launch options: put in, read and given back" || { say FAIL "Steam's launch options"; printf '%s\n' "$slo" | tail -n 5; }

if [ "$fails" = 0 ]; then echo "==> every installer: installed, outdated, updated, restored; Cyberpunk 2077's app patched, signed and put back"; else echo "==> $fails failed"; exit 1; fi
