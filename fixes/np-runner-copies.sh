# NotProton's copies of a runner, for the installers that put files into a runner: sourced, then
#   np_runner_copies <runner's CrossOver folder>
# prints each copy's CrossOver folder, one a line, and
#   np_copies_follow <runner's CrossOver folder> <path under CrossOver> <file | link:<target>>
# makes that path in each copy what it is in the runner.
#
# NotProton runs a game whose rows bring a runner variant from a copy of the game's runner:
# runners/crossover-<build>+<variants>@<hash>/CrossOver, an APFS clone of the runner made the
# first time (compat_run.sh, np_variant_*). It makes the copy again only when a variant's files,
# or the runner's wine.inf, ntdll.dll or lsteamclient, change: a file put into the runner after
# the copy was made is not in the copy, and a game that runs from the copy never sees it. The
# Audio at any output rate row (2026-12-15) puts every game on a 41428 tool in such a copy, so
# the carriers FH5's and FH6's prefix way put into the runner (apd12.dll and apd12.so, ws2_o.dll
# and ws2_o.so) go into each copy as well, and come out of each with the runner's.
# A Game Mode copy (launchers/<appid>/runner) is not one of these: NotProton makes it again by
# itself once the folder it was copied from changes (its .stamp).
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-or-later

np_runner_copies() {
  local root="${1%/}" base copy
  case "$root" in */notproton/runners/crossover-*/CrossOver) ;; *) return 0 ;; esac
  base="${root%/CrossOver}"
  # A copy is never the runner of another copy.
  case "${base##*/}" in *[+@]*) return 0 ;; esac
  for copy in "$base"+*@*/CrossOver; do
    [ ! -x "$copy/bin/wine" ] || printf '%s\n' "$copy"
  done
  return 0
}

# The path in each copy as it is in the runner. The runner has it as <file> says (the same
# bytes, or with link:<target> a symbolic link to <target>): each copy gets it. The runner does
# not: each copy's is taken out where it is the same. A copy that has something else there keeps
# it, and the call fails once every copy has been looked at.
np_copies_follow() {
  local runner="${1%/}" rel="$2" same="$3" copy at target rc=0
  local from="$runner/$rel"
  while IFS= read -r copy; do
    at="$copy/$rel"
    case "$same" in
      link:*)
        target="${same#link:}"
        if [ -L "$from" ] && [ "$(readlink "$from")" = "$target" ]; then
          [ -L "$at" ] && [ "$(readlink "$at")" = "$target" ] && continue
          if [ -e "$at" ] || [ -L "$at" ]; then
            echo "error: $at is a different file or link; it was not touched." >&2
            rc=1; continue
          fi
          ln -s "$target" "$at" || rc=1
        elif [ -L "$at" ] && [ "$(readlink "$at")" = "$target" ]; then
          rm -f "$at" || rc=1
        fi ;;
      *)
        if [ -f "$from" ] && [ ! -L "$from" ] && cmp -s "$from" "$same"; then
          [ -f "$at" ] && [ ! -L "$at" ] && cmp -s "$at" "$same" && continue
          if [ -e "$at" ] || [ -L "$at" ]; then
            echo "error: $at is a different file; it was not touched." >&2
            rc=1; continue
          fi
          { cp -p "$same" "$at.mgf-new" && mv -f "$at.mgf-new" "$at"; } || rc=1
        elif [ -f "$at" ] && [ ! -L "$at" ] && cmp -s "$at" "$same"; then
          rm -f "$at" || rc=1
        fi ;;
    esac
  done < <(np_runner_copies "$runner")
  return "$rc"
}
