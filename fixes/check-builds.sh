#!/usr/bin/env bash
#
# Does every shipped DLL still match the source it claims to come from?
#
#     fixes/check-builds.sh            report
#     fixes/check-builds.sh --verbose  and say what differs
#
# WHY THIS EXISTS. One afternoon this repository held three different builds of
# the same proxy at once: the source said one thing, the shipped amd_ags_x64.dll was
# several revisions behind it, and the copy installed in the game was a third
# build that matched neither. Nothing anywhere said so. Every measurement taken
# against "the fix" was really a measurement of whichever of the three happened
# to be in the path, and a fix that had been rewritten twice was still shipping
# its oldest form.
#
# It asks the binaries, not a manifest. A manifest is one more thing to forget
# to update; a rebuild cannot be out of date with itself.
#
# NOTHING IS HARDCODED except one compile flag. For each DLL in fixes/:
#   - the carrier is read from the forwarders it exports  (X_real.<symbol>)
#   - the source is the file in fixes/ or tools/ that writes the log it names
#     (<name>.log)
#   - the export table is read from the DLL itself, so no game has to be
#     installed for this to run
# It then rebuilds from that source and compares.
#
# Builds are not bit-reproducible -- the linker stamps a fresh build id every
# time -- so the comparison is on what the source decides: the export table,
# exactly, and the set of long printable strings, which is where the messages,
# the hook names and the format strings live.
#
# Needs llvm-mingw (or any x86_64-w64-mingw32 toolchain), same as the build
# scripts. Without one it says so and stops rather than reporting everything
# clean, because "no compiler" and "no drift" must never look the same.
#
# After those, five checks that need no compiler: no bottle name of this Mac in
# anything published, the MGVF-GAME lines against process-features.json, the
# MGVF-LOG lines against the DLLs, the copies inside a built MacGameFix.app
# against fixes/ and its games.json's logs against the MGVF-LOG lines, and the
# signature of every Mach-O file the app carries from fixes/ and engine/modules/.
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-or-later

set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
PE="$HERE/pe.py"
VERBOSE=0
[ "${1:-}" = "--verbose" ] && VERBOSE=1

MINGW_BIN="${MINGW_BIN:-$HOME/.local/cxge/toolchains/llvm-mingw/bin}"
CC=""
for c in "$MINGW_BIN/x86_64-w64-mingw32-clang" "$MINGW_BIN/x86_64-w64-mingw32-gcc" \
         "$(command -v x86_64-w64-mingw32-clang 2>/dev/null || true)" \
         "$(command -v x86_64-w64-mingw32-gcc 2>/dev/null || true)"; do
  [ -n "$c" ] && [ -x "$c" ] && { CC="$c"; break; }
done
[ -n "$CC" ] || {
  echo "error: no x86_64-w64-mingw32 compiler found." >&2
  echo "       set MINGW_BIN, or install llvm-mingw:" >&2
  echo "       https://github.com/mstorsjo/llvm-mingw/releases" >&2
  exit 2
}

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# The one thing that cannot be read off a binary: ng4-observe.c compiles either
# as a probe or, with this flag, as the shipped repair. The DLL that ships is
# the repair.
flags_for() {
  case "$1" in
    ng4-observe.c) echo "-DNG4_FIX" ;;
    *)             echo "" ;;
  esac
}

# Strings the linker invents rather than the source: build ids, PDB names.
# Filtered so a fresh stamp does not read as a changed fix.
meaningful() {
  LC_ALL=C strings -a "$1" \
    | grep -aE '^[ -~]{12,}$' \
    | grep -avE 'RSDS|LLD PDB|\.pdb$' \
    | sort -u
}

drifted=0
checked=0
missing_source=0

for dll in "$HERE"/*.dll; do
  name="$(basename "$dll")"

  # Third-party binaries we redistribute rather than build. They cannot be
  # rebuilt from a source in this repository, so the proxy test below says
  # nothing useful about them -- and reported as unknown they read like drift.
  # What is checked instead is that they still hash to what was published.
  case "$name" in
    ng3-*.dll|mgvf-asf-reader.dll|d3d11-wolf.dll|advapi32-fh6-*.dll)
      # advapi32-fh6-<build>.dll is Wine's own advapi32, built from a full CrossOver source
      # tree by build-fh6-advapi32.sh (minutes, and the tree is not in this repository): it is
      # checked against the sha256 fh6-advapi32/ORIGIN.md records.
      case "$name" in
        advapi32-fh6-*.dll) record="$HERE/fh6-advapi32/ORIGIN.md" ;;
        ng3-*) record="$HERE/ng3-THIRD-PARTY-LICENCES.md" ;;
        d3d11-wolf.dll) record="$HERE/wolffix-LICENCES.md" ;;
        *)     record="$HERE/mgvf-asf-reader-LICENCES.md" ;;
      esac
      want="$(grep -E "\`$name\`" "$record" 2>/dev/null | grep -oE '[0-9a-f]{64}' | tail -1)"
      have="$(shasum -a256 "$dll" | cut -d' ' -f1)"
      if [ -z "$want" ]; then
        printf '  %-32s ?  third-party, and no sha256 recorded for it\n' "$name"
      elif [ "$want" = "$have" ]; then
        printf '  %-32s ok   third-party, matches its recorded sha256\n' "$name"
      else
        printf '  %-32s DRIFTED  third-party, does not match its recorded sha256\n' "$name"
        # Counted. This used to set a variable the exit line never read, so a
        # third-party file that no longer hashed to its record still exited 0.
        drifted=$((drifted + 1))
      fi
      continue ;;
  esac

  # FH5's D3D12 proxy is a complete front end rather than the usual one-source
  # carrier: its GPL source is kept together under fh5-d3d12/ and it forwards
  # the D3D12 exports dynamically. Rebuild all three translation units under
  # the runtime name d3d12.dll, then apply the same semantic comparison as the
  # ordinary proxies (linker timestamps and build ids are intentionally free).
  if [ "$name" = d3d12-fh5.dll ] || [ "$name" = d3d12-fh6.dll ] || [ "$name" = fh6-plugin.dll ] || [ "$name" = fh5-plugin.dll ]; then
    out="$TMP/$name.d"; mkdir -p "$out"
    src="$HERE/fh5-d3d12"
    profile=""; def="d3d12.def"; extra_src=""
    # FH6's profile carries the exception chain and the guarded-call interpreter, which call
    # ntdll's own exports (build-fh6-d3d12.sh).
    [ "$name" != d3d12-fh6.dll ] || { profile="-DMGF_FH6_PROFILE=1 -lntdll"; src="$HERE/fh6-d3d12"; extra_src="$HERE/engine/rosetta-interp/mgf-x64-interp.c"; }
    # The same source as the DLL NotProton's row loads: no exports, and so no DEF (build-fh6-plugin.sh).
    # FH5's, the same way (build-fh5-plugin.sh): its source is the proxy's, with MGF_FH5_INJECT.
    [ "$name" != fh5-plugin.dll ] || { profile="-DMGF_FH5_INJECT=1 -Wl,--exclude-all-symbols -lntdll"; def=""; }
    [ "$name" != fh6-plugin.dll ] || { profile="-DMGF_FH6_PROFILE=1 -DMGF_FH6_INJECT=1 -Wl,--exclude-all-symbols -lntdll"; src="$HERE/fh6-d3d12"; def=""; extra_src="$HERE/engine/rosetta-interp/mgf-x64-interp.c"; }
    if ! "$CC" -shared -O2 -Wall -static-libgcc $profile -o "$out/d3d12.dll" \
          "$src/d3d12.c" "$src/dxil_shadingrate.c" "$src/inspect.c" ${extra_src:+"$extra_src"} ${def:+"$src/$def"} \
          2>"$out/err"; then
      printf '  %-32s !! shared Forza D3D12 source does not compile\n' "$name"
      [ "$VERBOSE" = 1 ] && sed 's/^/       /' "$out/err"
      drifted=$((drifted + 1)); continue
    fi
    checked=$((checked + 1))
    python3 "$PE" exports "$dll"             | sort > "$out/exp.old"
    python3 "$PE" exports "$out/d3d12.dll"  | sort > "$out/exp.new"
    meaningful "$dll"              > "$out/str.old"
    meaningful "$out/d3d12.dll"    > "$out/str.new"
    exp_delta="$(comm -3 "$out/exp.old" "$out/exp.new" | wc -l | tr -d ' ')"
    gone="$(comm -23 "$out/str.old" "$out/str.new")"
    came="$(comm -13 "$out/str.old" "$out/str.new")"
    n_gone="$(printf '%s' "$gone" | grep -c . )"
    n_came="$(printf '%s' "$came" | grep -c . )"
    if [ "$exp_delta" = 0 ] && [ "$n_gone" = 0 ] && [ "$n_came" = 0 ]; then
      printf '  %-32s ok   %s/ (%s profile)\n' "$name" "$(basename "$src")" "${name#d3d12-}"
    else
      drifted=$((drifted + 1))
      printf '  %-32s DRIFT  shared Forza D3D12 source  (exports %s, strings -%s +%s)\n' \
        "$name" "$exp_delta" "$n_gone" "$n_came"
      if [ "$VERBOSE" = 1 ]; then
        printf '%s\n' "$gone" | grep . | head -8 | sed 's/^/       shipped only: /'
        printf '%s\n' "$came" | grep . | head -8 | sed 's/^/       source only:  /'
      fi
    fi
    continue
  fi

  # FH5 forwards to ws2_o rather than the usual <name>_real carrier. Its DEF
  # is generated from the exact names and ordinals of the Wine ws2_32 it is
  # built for. Recreate that table from the shipped proxy itself: installer
  # validation separately refuses a runner whose table differs.
  if [ "$name" = ws2_32-fh5.dll ]; then
    out="$TMP/$name.d"; mkdir -p "$out"
    def="$out/ws2_32.def"
    {
      echo "LIBRARY ws2_32.dll"
      echo "EXPORTS"
      python3 "$PE" exports "$dll" --ordinals |
        while read -r ordinal sym; do
          case "$sym" in
            socket|WSASocketW|WSASocketA|WSAIoctl|setsockopt|closesocket)
              printf '    %s=wrap_%s @%s\n' "$sym" "$sym" "$ordinal" ;;
            *) printf '    %s=ws2_o.%s @%s\n' "$sym" "$sym" "$ordinal" ;;
          esac
        done
    } > "$def"
    if ! "$CC" -O2 -fno-builtin -fno-stack-protector -Wall -Wextra -Wno-cast-function-type \
          -shared -nostdlib -Wl,-e,DllMain -o "$out/$name" "$HERE/fh5-netfix.c" "$def" \
          -lkernel32 2>"$out/err"; then
      printf '  %-32s !! fh5-netfix.c does not compile\n' "$name"
      [ "$VERBOSE" = 1 ] && sed 's/^/       /' "$out/err"
      drifted=$((drifted + 1)); continue
    fi
    checked=$((checked + 1))
    python3 "$PE" exports "$dll"       | sort > "$out/exp.old"
    python3 "$PE" exports "$out/$name" | sort > "$out/exp.new"
    meaningful "$dll"       > "$out/str.old"
    meaningful "$out/$name" > "$out/str.new"
    exp_delta="$(comm -3 "$out/exp.old" "$out/exp.new" | wc -l | tr -d ' ')"
    gone="$(comm -23 "$out/str.old" "$out/str.new")"
    came="$(comm -13 "$out/str.old" "$out/str.new")"
    n_gone="$(printf '%s' "$gone" | grep -c . )"
    n_came="$(printf '%s' "$came" | grep -c . )"
    if [ "$exp_delta" = 0 ] && [ "$n_gone" = 0 ] && [ "$n_came" = 0 ]; then
      printf '  %-32s ok   fh5-netfix.c\n' "$name"
    else
      drifted=$((drifted + 1))
      printf '  %-32s DRIFT  fh5-netfix.c  (exports %s, strings -%s +%s)\n' \
        "$name" "$exp_delta" "$n_gone" "$n_came"
      if [ "$VERBOSE" = 1 ]; then
        printf '%s\n' "$gone" | grep . | head -8 | sed 's/^/       shipped only: /'
        printf '%s\n' "$came" | grep . | head -8 | sed 's/^/       source only:  /'
      fi
    fi
    continue
  fi

  stem="$(LC_ALL=C strings -a "$dll" | grep -aoE '^[A-Za-z0-9_]+_real\.' | head -1 | sed 's/_real\.$//')"
  mark="$(LC_ALL=C strings -a "$dll" | grep -aoE '[A-Za-z0-9_-]+\.log' | head -1)"
  # A DLL of ours that forwards to nothing (msmpeg2vdec-sw.dll, a COM server)
  # is built from its source alone and compared the same way.
  if [ -z "$mark" ]; then
    printf '  %-32s ?  not a proxy of ours, or it names neither carrier nor log\n' "$name"
    continue
  fi

  # NINJA GAIDEN 4's fix is built from a probe kept in tools/ (flags_for).
  src=""
  for d in fixes tools; do
    for candidate in "$ROOT/$d"/*.c; do
      [ -f "$candidate" ] || continue
      LC_ALL=C grep -qaF "\"$mark\"" "$candidate" 2>/dev/null && { src="$candidate"; break 2; }
      LC_ALL=C grep -qaF "$mark" "$candidate" 2>/dev/null && { src="$candidate"; break 2; }
    done
  done
  if [ -z "$src" ]; then
    printf '  %-32s ?  names %s and no source writes that\n' "$name" "$mark"
    missing_source=$((missing_source + 1))
    continue
  fi

  out="$TMP/$name.d"; mkdir -p "$out"
  def=""
  if [ -n "$stem" ]; then
    def="$out/$stem.def"
    {
      echo "LIBRARY $stem.dll"
      echo "EXPORTS"
      python3 "$PE" exports "$dll" --ordinals |
        while read -r ordinal sym; do
          printf '    %s = %s_real.%s @%s\n' "$sym" "$stem" "$sym" "$ordinal"
        done
    } > "$def"
  else
    stem="${name%.dll}"
  fi

  if ! "$CC" -shared -O2 $(flags_for "$(basename "$src")") -I"$HERE" \
        -o "$out/$stem.dll" "$src" ${def:+"$def"} \
        -Wl,--enable-stdcall-fixup \
        -lmfplat -lmfuuid -lole32 -luuid -lshlwapi -lkernel32 -static-libgcc 2>"$out/err"; then
    printf '  %-32s !! %s does not compile\n' "$name" "$(basename "$src")"
    [ "$VERBOSE" = 1 ] && sed 's/^/       /' "$out/err"
    drifted=$((drifted + 1)); continue
  fi

  checked=$((checked + 1))
  python3 "$PE" exports "$dll"           | sort > "$out/exp.old"
  python3 "$PE" exports "$out/$stem.dll" | sort > "$out/exp.new"
  meaningful "$dll"           > "$out/str.old"
  meaningful "$out/$stem.dll" > "$out/str.new"

  exp_delta="$(comm -3 "$out/exp.old" "$out/exp.new" | wc -l | tr -d ' ')"
  gone="$(comm -23 "$out/str.old" "$out/str.new")"
  came="$(comm -13 "$out/str.old" "$out/str.new")"
  n_gone="$(printf '%s' "$gone" | grep -c . )"
  n_came="$(printf '%s' "$came" | grep -c . )"

  if [ "$exp_delta" = 0 ] && [ "$n_gone" = 0 ] && [ "$n_came" = 0 ]; then
    printf '  %-32s ok   %s\n' "$name" "$(basename "$src")"
    continue
  fi

  drifted=$((drifted + 1))
  printf '  %-32s DRIFT  %s  (exports %s, strings -%s +%s)\n' \
    "$name" "$(basename "$src")" "$exp_delta" "$n_gone" "$n_came"
  if [ "$VERBOSE" = 1 ]; then
    printf '%s\n' "$gone" | grep . | head -8 | sed 's/^/       shipped only: /'
    printf '%s\n' "$came" | grep . | head -8 | sed 's/^/       source only:  /'
  fi
done

# Nobody else's bottle names in anything we ship.
#
# Bottle names are made up by whoever makes the bottle: ours are not a fact
# about anyone else's machine, and they are not ours to publish. They had leaked
# twice -- once into the wiki, once into comments inside installers that ship in
# the app -- so this reads the names actually on THIS machine and refuses to
# find them in anything that goes out.
#
# A bottle simply called "Steam" cannot be checked this way and is not: the word
# appears legitimately all over a project about Steam games. Names that are
# merely the default are not the ones that identify somebody's setup anyway.
echo
name_leak=0
while IFS= read -r root; do
  for b in "$root"/*/; do
    [ -d "$b" ] || continue
    n="$(basename "${b%/}")"
    [ ${#n} -gt 5 ] || continue
    case "$n" in Steam|steam) continue ;; esac
    hits="$(grep -rl -- "$n" "$HERE" "$ROOT/tools" "$ROOT/legacy" "$ROOT/README.md" "$ROOT/docs" \
              "$ROOT/process-features.json" "$ROOT"/app/*.swift "$ROOT"/app/*.sh 2>/dev/null \
            | grep -v '/check-builds\.sh$' || true)"
    [ -n "$hits" ] || continue
    echo "  bottle name leaked: \"$n\" appears in" >&2
    printf '%s\n' "$hits" | sed "s|$ROOT/|       |" >&2
    name_leak=1
  done
done < <(. "$HERE/bottles.sh"; bottle_roots)
[ "$name_leak" = 0 ] && echo "  no bottle name of this machine appears in anything shipped or published"

# The MGVF-GAME lines against the table.
#
# The app is built from both: build-app.sh takes every MGVF-GAME line of a
# folder installer and reads the rest of the row from process-features.json by
# executable. A line whose executable has no row is left out of the app with
# one line of build output, and a row no installer declares is never offered,
# so the two are compared here, where a mismatch is an error. The executable is
# the identity: there is no AppID anywhere here, and the folder name is
# Valve's to choose.
echo
decl_drift=0
if python3 - "$ROOT" <<'PY'
import json, re, sys, pathlib
root = pathlib.Path(sys.argv[1])
rows = json.loads((root/"process-features.json").read_text())["processes"]

got = {}
bad = []
for f in sorted((root/"fixes").glob("install-*.sh")):
    for line in re.findall(r'^# MGVF-GAME: (.+)$', f.read_text(), re.M):
        parts = [x.strip() for x in line.split("|")]
        name, exe = parts[0], (parts[1] if len(parts) > 1 else "")
        if exe in got:
            bad.append(f"{exe} is declared by both {got[exe][1]} and {f.name}")
        got[exe] = (name, f.name)

for exe, (name, script) in sorted(got.items()):
    row = rows.get(exe)
    if row is None:
        bad.append(f"{script} declares {name} ({exe}), and process-features.json has no row for it")
    elif row.get("title") != name:
        bad.append(f"{script} calls {exe} \"{name}\", process-features.json calls it \"{row.get('title')}\"")
for exe in sorted(set(rows) - set(got)):
    bad.append(f"process-features.json has {rows[exe].get('title')} ({exe}) and no installer declares it")

for b in bad:
    print(f"  declaration: {b}")
sys.exit(1 if bad else 0)
PY
then
  echo "  declarations: every MGVF-GAME line has its row in process-features.json, and every row its line"
else
  decl_drift=1
fi

# The MGVF-LOG lines against the DLLs. Each names a log an installer's DLL writes
# beside itself while the game runs, and the app's fix report (It Works… in
# Games) looks for it in the game folder: a name that no source here writes, or
# that none of the installer's DLLs carries, would have the report look for a
# file nothing makes. The other way round, a log name a DLL of ours carries with
# no folder in front of it (not C:\...) must be on its installer's line, or the
# report would leave out a log the fix does write. The third-party DLLs are left
# out of that: their names are not ours to declare.
echo
log_drift=0
if python3 - "$ROOT" <<'PY'
import re, sys, pathlib
root = pathlib.Path(sys.argv[1])
sources = [p.read_bytes() for d in ("fixes", "tools") for p in sorted((root/d).glob("*.c"))]
# A printf path such as "dualsrc-%lu.log" is not a literal file named lu.log.
# '%' therefore belongs with path separators and name characters that cannot
# start one of the local, fixed log names the report is looking for.
bare = re.compile(rb'(?:^|[^\\%A-Za-z0-9_.-])([A-Za-z0-9_-]+\.log)(?=\x00)')
# The same name as a wide string (L"x.log"), as a DLL that builds its path in WCHARs carries it.
wide = re.compile(rb'(?:^|[^\\A-Za-z0-9_.-]\x00)((?:[A-Za-z0-9_-]\x00)+\.\x00l\x00o\x00g\x00)(?=\x00\x00)')
def logs(b):
    return {x.decode() for x in bare.findall(b)} | {x.decode("utf-16-le") for x in wide.findall(b)}
bad, named = [], 0
for f in sorted((root/"fixes").glob("install-*.sh")):
    text = f.read_text()
    m = re.search(r"^# MGVF-LOG: (.*)$", text, re.M)
    names = m.group(1).split() if m else []
    dlls = sorted(set(re.findall(r"\$HERE/([A-Za-z0-9._-]+\.dll)", text)))
    data = {d: (root/"fixes"/d).read_bytes() for d in dlls if (root/"fixes"/d).exists()}
    for name in names:
        named += 1
        if not any(b'"' + name.encode() + b'"' in s for s in sources):
            bad.append(f"{f.name} names {name}, and no source in fixes/ or tools/ writes it")
        if not any(name.encode() in b for b in data.values()):
            bad.append(f"{f.name} names {name}, and none of its DLLs ({', '.join(dlls) or 'none'}) carries it")
    for d, b in data.items():
        # mgf-game-fixes.dll is no game's fix: it is the loader every installer with the row's
        # way names, and its log is its own, in NotProton's plugins folder, never beside a game.
        if d.startswith("ng3-") or d in ("mgvf-asf-reader.dll", "mgf-game-fixes.dll"):
            continue
        for found in sorted(logs(b) - set(names)):
            bad.append(f"{d} writes {found} beside itself, and {f.name} has no MGVF-LOG for it")
for b in bad:
    print(f"  log: {b}")
if not bad:
    print(f"  logs: {named} MGVF-LOG name(s), each written by a source here and carried by its installer's DLL; no DLL writes another")
sys.exit(1 if bad else 0)
PY
then :; else log_drift=1; fi

# The GStreamer decoders (libgst*.dylib) are GStreamer's own plugins with libopus, libvpx or
# FFmpeg inside, built by build-gst-codecs.sh from sources outside this repository (minutes, and a
# runner to link against). Not built again here: each is checked against the sha256
# gst-codecs-LICENCES.md records, and one with no record there counts as unattributed.
# gst-codecs/check.sh is what shows they decode.
echo
for lib in "$HERE"/libgst*.dylib; do
  [ -f "$lib" ] || continue
  name="$(basename "$lib")"
  want="$(grep -E "\`$name\`" "$HERE/gst-codecs-LICENCES.md" 2>/dev/null | grep -oE '[0-9a-f]{64}' | tail -1)"
  have="$(shasum -a256 "$lib" | cut -d' ' -f1)"
  if [ -z "$want" ]; then
    printf '  %-32s ?  a decoder with no sha256 in gst-codecs-LICENCES.md\n' "$name"
    missing_source=$((missing_source + 1))
  elif [ "$want" = "$have" ]; then
    printf '  %-32s ok   decoder, matches its recorded sha256\n' "$name"
  else
    printf '  %-32s DRIFTED  decoder, does not match its recorded sha256\n' "$name"
    drifted=$((drifted + 1))
  fi
done

# The other copy of every one of these: the app runs the copies in its bundle
# (or in a newer signed catalog), not these. A copy that differs from fixes/
# is an app built before the last change here.
echo
bundle="$ROOT/app/MacGameFix.app/Contents/Resources"
bundle_drift=0
if [ -d "$bundle" ]; then
  compared=0
  for f in "$HERE"/*.dll "$HERE"/*.dylib "$HERE"/install-*.sh "$HERE"/pe.pl "$HERE"/bottles.sh "$HERE"/sm2-shadertool \
           "$HERE"/*-LICENCES.md "$HERE"/*.recipes; do
    [ -f "$f" ] || continue
    b="$bundle/$(basename "$f")"
    [ -f "$b" ] || continue
    compared=$((compared + 1))
    cmp -s "$f" "$b" || { echo "  bundle stale: $(basename "$f")"; bundle_drift=$((bundle_drift + 1)); }
  done
  [ "$bundle_drift" = 0 ] && echo "  bundle: all $compared copies in MacGameFix.app match fixes/"
  # games.json's logs, which build-app.sh carries from the MGVF-LOG lines: a row
  # without them would have It Works… say the fix writes no log of its own.
  if [ -f "$bundle/games.json" ]; then
    python3 - "$HERE" "$bundle/games.json" <<'PY' || bundle_drift=$((bundle_drift + 1))
import json, re, sys, pathlib
table = json.load(open(sys.argv[2]))
here, rows = pathlib.Path(sys.argv[1]), table["games"] + table.get("testing", []) + table.get("byHand", [])
bad, named = [], 0
for row in rows:
    script = here / row["script"]
    if not script.exists():
        continue
    m = re.search(r"^# MGVF-LOG: (.*)$", script.read_text(), re.M)
    want = m.group(1).split() if m else []
    named += len(want)
    if row.get("logs") != want:
        bad.append(f"  bundle stale: games.json gives {row['name']} the logs {row.get('logs')}, and {row['script']} names {want}")
print("\n".join(bad) if bad else f"  bundle: games.json carries the {named} MGVF-LOG name(s) of its {len(rows)} rows' installers")
sys.exit(1 if bad else 0)
PY
  fi
else
  echo "  bundle: app/MacGameFix.app is not built, so there is nothing to compare"
fi

# The Mach-O files the app carries unchanged, sm2-shadertool and the Wine
# modules' unix halves, signed as tools/sign-payload.sh signs them: MacGameFix's
# Developer ID, a secure timestamp and the hardened runtime. build-app.sh checks
# the bundle only when it signs with a Developer ID, so without this a file
# signed ad hoc again would pass on every Mac that has none. The signatures are
# committed, so this needs no identity.
echo
PAYLOAD_TEAM=8S57F2XC5G   # the team of MacGameFix's Developer ID
sig_drift=0
for d in fixes engine/modules; do
  "$ROOT/tools/check-signatures.sh" "$ROOT/$d" "$PAYLOAD_TEAM" > "$TMP/signatures" 2>&1
  case $? in
    0) echo "  signatures: $(tail -1 "$TMP/signatures" | sed 's/^ *//')" ;;
    2) echo "  signatures: no Mach-O file in $d" ;;
    *) /usr/bin/grep '^  FAIL ' "$TMP/signatures"; echo "  signatures: $(tail -1 "$TMP/signatures" | sed 's/^ *//'); tools/sign-payload.sh signs them"
       sig_drift=1 ;;
  esac
done

# EARLIER BUILDS. An installer replaces a library in NotProton's plugin folder only when it is
# the one shipped or a build np-plugin-shared.conf names under "earlier": any other is taken for
# someone else's and left. mgf-engine.dylib was rebuilt twice (#185, #192) without the build
# before being named there, and the folder kept the old library (found 2026-11-27). So every
# build of it this repository ever committed, but the current one, has to be in that list. The
# same for notproton-rosetta-pipeline-cache.dylib, the Pipeline cache plugin's library, against
# Phantom Blade Zero's installer's CACHE_EARLIER: its install takes out a build of ours that no
# descriptor names any more, and leaves any other.
# History is asked of git; a tree with no history (a source archive) has nothing to ask.
earlier_drift=0
if git -C "$HERE" rev-parse --git-dir >/dev/null 2>&1 && [ "$(git -C "$HERE" rev-parse --is-shallow-repository)" = false ]; then
  for lib in mgf-engine.dylib notproton-rosetta-pipeline-cache.dylib; do
    case "$lib" in
      mgf-engine.dylib) listed="$(sed -n 's/^# earlier = //p' "$HERE/np-plugin-shared.conf")"; where="under \"earlier\" in np-plugin-shared.conf" ;;
      *) listed="$(sed -n 's/^CACHE_EARLIER="\(.*\)"$/\1/p' "$HERE/install-pbz-fix.sh")"; where="in CACHE_EARLIER in install-pbz-fix.sh" ;;
    esac
    current="$(shasum -a 256 "$HERE/$lib" | cut -d' ' -f1)"
    builds=0; lib_drift=0
    for commit in $(git -C "$HERE" log --format=%H -- "$lib"); do
      sha="$(git -C "$HERE" show "$commit:fixes/$lib" 2>/dev/null | shasum -a 256 | cut -d' ' -f1)"
      builds=$((builds + 1))
      [ "$sha" = "$current" ] && continue
      case " $listed " in *" $sha "*) ;; *)
        echo "  earlier builds: $lib of $(git -C "$HERE" log -1 --format='%h (%s)' "$commit") is not $where: $sha"
        earlier_drift=1; lib_drift=1 ;;
      esac
    done
    [ "$lib_drift" = 0 ] && echo "  earlier builds: all $builds committed builds of $lib are the current one or named $where"
  done
else
  echo "  earlier builds: no git history here, not checked"
fi

# THE PIPELINE CACHE'S DEFAULT. Since 2026-12-15 the library keeps classic pipelines only unless
# NOTPROTON_ROSETTA_PIPELINE_CACHE_FULL=1 is set, and the Pipeline cache plugin passes no
# _CLASSIC_ONLY=1: a library from before, whose default is the full mode, would run that mode on
# 41428, where the game fell over with the first version. The variable's name is in a library that
# has the new default.
cache_default_drift=0
if ! /usr/bin/grep -aqF NOTPROTON_ROSETTA_PIPELINE_CACHE_FULL "$HERE/notproton-rosetta-pipeline-cache.dylib" 2>/dev/null; then
  echo "  pipeline cache: fixes/notproton-rosetta-pipeline-cache.dylib is from before classic only was its default; fixes/build-pbz-pipeline-cache.sh --sign builds it"
  cache_default_drift=1
fi

# THE PLUGINS' LIBRARIES. The NotProton plugins' libraries are committed in fixes/, built by
# build-plugins.sh and signed by tools/sign-payload.sh, and the catalog carries those files. A
# source changed without them being built again would ship the old library under the new source.
# So they are built again here and their code compared: the text and the strings of both
# architectures, which a signature does not touch (sign-payload.sh checks that when it signs).
# The same compiler gives the same code for the same source; a newer Xcode may not, and then
# this says so too: build them again with it.
echo
plug_drift=0
plug_code() {
  local a
  for a in x86_64 arm64; do
    /usr/bin/otool -arch "$a" -t "$1" | tail -n +2
    /usr/bin/otool -arch "$a" -s __TEXT __cstring "$1" | tail -n +2
  done | shasum -a 256 | cut -d' ' -f1
}
PLUG="$TMP/plugins"
if /bin/bash "$HERE/build-plugins.sh" "$PLUG" > /dev/null 2> "$TMP/plugins.err"; then
  plug_same=0
  for p in d3dmetal-freeze d3dmetal-notifier tcp-noopt mgf-shaders mgf-linux-uname mgf-controls; do
    if [ ! -f "$HERE/$p.dylib" ]; then
      echo "  plugins: fixes/$p.dylib is missing; fixes/build-plugins.sh builds it and tools/sign-payload.sh signs it"
      plug_drift=1
    elif [ "$(plug_code "$HERE/$p.dylib")" = "$(plug_code "$PLUG/$p.dylib")" ]; then
      plug_same=$((plug_same + 1))
    else
      echo "  plugins: fixes/$p.dylib is not what its source builds now; run fixes/build-plugins.sh, then tools/sign-payload.sh"
      plug_drift=1
    fi
  done
  # Phantom Blade Zero's pipeline cache plugin has a build script of its own.
  if [ ! -f "$HERE/notproton-rosetta-pipeline-cache.dylib" ]; then
    echo "  plugins: fixes/notproton-rosetta-pipeline-cache.dylib is missing; fixes/build-pbz-pipeline-cache.sh --sign builds it"
    plug_drift=1
  elif ! /bin/bash "$HERE/build-pbz-pipeline-cache.sh" --out "$PLUG/notproton-rosetta-pipeline-cache.dylib" > /dev/null 2> "$TMP/pcache.err"; then
    echo "  plugins: the pipeline cache could not be built again: $(tail -1 "$TMP/pcache.err")"
    plug_drift=1
  elif [ "$(plug_code "$HERE/notproton-rosetta-pipeline-cache.dylib")" = "$(plug_code "$PLUG/notproton-rosetta-pipeline-cache.dylib")" ]; then
    plug_same=$((plug_same + 1))
  else
    echo "  plugins: fixes/notproton-rosetta-pipeline-cache.dylib is not what its source builds now; run fixes/build-pbz-pipeline-cache.sh --sign"
    plug_drift=1
  fi
  # The FEX tool's winedevice.exe is a Windows program, built the same from the same source
  # (no time in it): compared whole. Without llvm-mingw it is not built, and that is said.
  if [ ! -f "$PLUG/mgf-winedevice-fex.exe" ]; then
    echo "  plugins: fixes/mgf-winedevice-fex.exe was not built again (no llvm-mingw): not compared"
  elif ! cmp -s "$PLUG/mgf-winedevice-fex.exe" "$HERE/mgf-winedevice-fex.exe"; then
    echo "  plugins: fixes/mgf-winedevice-fex.exe is not what its source builds now; run fixes/build-plugins.sh"
    plug_drift=1
  fi
  [ "$plug_drift" = 0 ] && echo "  plugins: all $plug_same libraries in fixes/ are what their sources build"
else
  echo "  plugins: they could not be built again: $(tail -1 "$TMP/plugins.err")"
  plug_drift=1
fi

echo
echo "  $checked rebuilt and compared, $drifted drifted, $missing_source unattributed"
[ "$drifted" = 0 ] && [ "$bundle_drift" = 0 ] && [ "$missing_source" = 0 ] \
  && [ "$decl_drift" = 0 ] && [ "$log_drift" = 0 ] && [ "$name_leak" = 0 ] && [ "$sig_drift" = 0 ] \
  && [ "$earlier_drift" = 0 ] && [ "$cache_default_drift" = 0 ] && [ "$plug_drift" = 0 ] || exit 1
exit 0
