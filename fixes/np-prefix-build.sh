# The NotProton runner a Steam Play prefix runs on next, for the installers: sourced, then
#   np_prefix_build <prefix dir>
# prints two lines as NotProton's notproton-build has them: the runner's build ("27.0.0.41428-fex")
# and what it runs on (a line that ends in " - Rosetta" or " - FEX"). It fails when it cannot tell.
#
# The tool Steam maps the game to comes first (config.vdf, CompatToolMapping: the game's own entry,
# else "0", Steam's default for every game), with the build and flavour its folder in
# compatibilitytools.d names, where NotProton has that tool's runner: the same order as the app's
# PrefixRunner.swift. notproton-build, beside the prefix, is what is left: NotProton writes it when
# it sets the prefix up for a launch, so it says the runner of the last launch, and goes stale.
# NotProton 1.3.1 (2026-12-12) replaced its 41303 runner with 41428's and moved the games' tools to
# 41428, and 37 prefixes on the user's Mac still said 27.0.0.41303-fex: FH6's fix looked for a runner
# that was gone and failed ("could not identify the CrossOver/NotProton runner"), while the game would
# start on 41428's.
#
# Only a prefix in steamapps/compatdata/<appid>/pfx is asked about Steam's tools: a CrossOver bottle
# or any other folder has no app id, and Steam's default tool is not its runner.
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-or-later

np_prefix_build() {
  local pfx="${1%/}" root app steam vdf tool dir build flavor side
  root="$(dirname "$pfx")"
  app="$(basename "$root")"
  steam="${MGVF_STEAM_ROOT:-$HOME/Library/Application Support/Steam}"
  vdf="$steam/config/config.vdf"
  case "$app" in
    *[!0-9]*|"") ;;
    *)
      if [ "$(basename "$(dirname "$root")")" = compatdata ] && [ -r "$vdf" ]; then
        tool="$(NPB_APP="$app" /usr/bin/perl -0777 -ne '
          my ($block) = /"CompatToolMapping"\s*\{(.*)/s or exit;
          for my $id ($ENV{NPB_APP}, "0") {
            if ($block =~ /"\Q$id\E"\s*\{[^{}]*?"name"\s+"([^"]+)"/s) { print $1; exit }
          }' "$vdf" 2>/dev/null)" || tool=""
        case "$(printf '%s' "$tool" | tr '[:upper:]' '[:lower:]')" in
          notproton*)
            dir="$steam/compatibilitytools.d/$tool"
            build=""; flavor=""
            [ -f "$dir/build" ] && IFS= read -r build < "$dir/build" || true
            [ -f "$dir/flavor" ] && IFS= read -r flavor < "$dir/flavor" || true
            case "$flavor" in rosetta) side="$tool - Rosetta" ;; fex) side="$tool - FEX" ;; *) side="" ;; esac
            if [ -n "$build" ] && [ -n "$side" ] \
               && [ -x "$HOME/Library/Application Support/notproton/runners/crossover-$build/CrossOver/bin/wine" ]; then
              printf '%s\n%s\n' "$build" "$side"
              return 0
            fi ;;
        esac
      fi ;;
  esac
  [ -f "$root/notproton-build" ] || return 1
  build=""; side=""
  { IFS= read -r build || true; IFS= read -r side || true; } < "$root/notproton-build"
  [ -n "$build" ] || return 1
  printf '%s\n%s\n' "$build" "$side"
}
