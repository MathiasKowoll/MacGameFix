#!/bin/bash
# The winecoreaudio.so of NotProton's "Audio at any output rate" row, read as files: what
# VARIANT=audio-rate ../../build.sh wrote into fixes/, for each side. Nothing of Wine runs.
#
#   /bin/bash engine/tests/audio-rate-variant/run.sh
#   CROSSOVER_WINE_41428=<a CrossOver lib/wine of build 27.0.0.41428> /bin/bash engine/tests/audio-rate-variant/run.sh
#
# One pair of files for each build the row has a variant for (41428 and, from 2026-12-24, 41531),
# each from its series' 0045. Each file has to be:
#   - a Mach-O dylib of its side's architecture, signed (tools/check-signatures.sh checks whose);
#   - 0045's: the TRACE line the patch adds is in it;
#   - free of the controls' patches: no "/tmp/macgamefix-", the string the controls library
#     (fixes/controls/mgf-controls.c, ours()) takes for MacGameFix's own file and steps aside
#     from. With it, the DualSense controllers row would leave the pad's audio undone.
# And beside CodeWeavers' own file of that build (CROSSOVER_WINE_<build number>, NotProton's runner
# of the build by default; without one these are skipped and that is said):
#   - the same linked libraries, exports and imports;
#   - each CoreAudio call the controls library takes (fixes/controls/audio.c, hooks[]) bound by
#     exactly one pointer, as that library asks before it takes any;
#   - a Unix call table (__wine_unix_call_funcs) of the same length, so the entry audio.c
#     takes by its index (UNIX_GET_PROP_VALUE) is the same function.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
audio_c="$root/fixes/controls/audio.c"
fail=0
ok() { echo "  ok    $1"; }
bad() { echo "  FAIL  $1"; fail=1; }

hooks="$(sed -n '/^static const struct hook hooks\[\] = {/,/^};/s/^ *{"\([A-Za-z]*\)", hook_.*/\1/p' "$audio_c")"
[ "$(printf '%s\n' "$hooks" | /usr/bin/grep -c .)" -ge 9 ] || { echo "the hooks of $audio_c were not found"; exit 1; }

# Entries of __wine_unix_call_funcs: pointer fixups 8 bytes apart from its address.
table() {
  /usr/bin/python3 -I - "$1" <<'PY'
import subprocess, sys
f = sys.argv[1]
nm = subprocess.run(["nm", "-gU", f], capture_output=True, text=True).stdout
at = [int(l.split()[0], 16) for l in nm.splitlines() if l.endswith(" ___wine_unix_call_funcs")]
if not at:
    print(0); sys.exit()
fx = subprocess.run(["xcrun", "dyld_info", "-fixups", f], capture_output=True, text=True).stdout
seen = {int(w, 16) for l in fx.splitlines() for w in l.split()[2:3] if w.startswith("0x")}
n = 0
while at[0] + 8 * n in seen:
    n += 1
print(n)
PY
}
listing() { "$@" | tail -n +2 | sed -E 's/^[0-9a-f]+ //; s/ \(compatibility.*//' | LC_ALL=C sort; }

for pair in 41428:wine-11.23 41531:wine-12.0; do
build="${pair%%:*}"
patch_file="$root/engine/patches/${pair#*:}/0045-winecoreaudio-period-at-device-rate.patch"
trace="$(sed -n 's/^+ *TRACE("\(Period %u ([^"]*\)\\n".*/\1/p' "$patch_file")"
[ -n "$trace" ] || { echo "no TRACE line in $patch_file"; exit 1; }
cw="$(eval "printf '%s' \"\${CROSSOVER_WINE_$build:-}\"")"
if [ -z "$cw" ]; then
  for r in "$HOME/Library/Application Support/notproton/runners/crossover-27.0.0.$build-fex" \
           "$HOME/Library/Application Support/notproton/runners/crossover-27.0.0.$build"; do
    [ -d "$r/CrossOver/lib/wine" ] && { cw="$r/CrossOver/lib/wine"; break; }
  done
fi
for side in x86_64 aarch64; do
  so="$root/fixes/mgf-winecoreaudio-$build-$side.so"
  arch=$side; [ "$side" = aarch64 ] && arch=arm64
  echo "== $build $side"
  [ -f "$so" ] || { bad "$side: fixes/$(basename "$so") is missing (VARIANT=audio-rate engine/build.sh)"; continue; }
  case "$(file -b "$so")" in "Mach-O 64-bit dynamically linked shared library $arch") ok "$side: a dylib for $arch" ;; *) bad "$side: not a dylib for $arch" ;; esac
  codesign --verify --strict "$so" 2>/dev/null && ok "$side: its signature verifies" || bad "$side: its signature does not verify"
  LC_ALL=C /usr/bin/grep -aqF "$trace" "$so" && ok "$side: carries 0045 (its TRACE line)" || bad "$side: 0045's TRACE line is not in it"
  LC_ALL=C /usr/bin/grep -aq '/tmp/macgamefix-' "$so" && bad "$side: carries the controls' patches (/tmp/macgamefix-)" \
    || ok "$side: no controls' patch, so the controls library takes its calls"
  stock="$cw/$side-unix/winecoreaudio.so"
  if [ -z "$cw" ] || [ ! -f "$stock" ]; then
    echo "  skip  $side: no CodeWeavers winecoreaudio.so of 27.0.0.$build here (set CROSSOVER_WINE_$build)"
    continue
  fi
  for t in "otool -L" "nm -gU" "nm -u"; do
    # Word-split on purpose: the tool and its flag.
    # shellcheck disable=SC2086
    [ "$(listing $t "$stock")" = "$(listing $t "$so")" ] && ok "$side: $t as CodeWeavers' file" || bad "$side: $t differs from CodeWeavers' file"
  done
  fixups="$(xcrun dyld_info -fixups "$so" 2>/dev/null)"
  once=0
  for h in $hooks; do
    n="$(printf '%s\n' "$fixups" | /usr/bin/grep -c "_$h\$")"
    [ "$n" = 1 ] && once=$((once + 1)) || bad "$side: $h is bound $n times, and the controls library takes it only where it is bound once"
  done
  [ "$once" = "$(printf '%s\n' "$hooks" | /usr/bin/grep -c .)" ] && ok "$side: each of the $once CoreAudio calls the controls library takes is bound once"
  a="$(table "$stock")"; b="$(table "$so")"
  [ "$a" -gt 0 ] && [ "$a" = "$b" ] && ok "$side: a Unix call table of $b entries, as CodeWeavers' file" || bad "$side: a Unix call table of $b entries, CodeWeavers' file $a"
done
done

echo
[ "$fail" = 0 ] && echo "all passed" || { echo "FAILED"; exit 1; }
