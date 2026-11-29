#!/bin/bash
# Makes the NotProton plugins MacGameFix packages into one zip each, for a release: for someone
# who has NotProton and not MacGameFix.
#
#   app/package-plugins.sh [--notarize] [<app>] [<folder>]
#
# <app> is app/MacGameFix.app unless another is named; the zips, notproton-plugin-<name>.zip and
# its .sha256, go into <folder>, app/dist/plugins by default.
#
# The app says which plugins there are and writes each one's files (--plugin-packages,
# --plugin-package: PluginPackages in NotProtonPlugins.swift), exactly as it installs them, so
# this carries no copy of a row's text. It is run with a home of its own, so the files come
# from the catalog of fixes the app was built with and not from one this Mac downloaded since.
#
#   1. Each package is written and checked: every library its .conf requires is in it, beside
#      the .conf (NotProton's Delete takes a row and what it requires together), and every
#      Mach-O is signed as MacGameFix signs what it ships, all by one team
#      (tools/check-signatures.sh).
#   2. It is zipped flat, as it lies in NotProton's plugins folder: unzipped there, it is
#      installed. The zip is unpacked again and compared with what went in.
#   3. --notarize: each zip is sent to Apple's notary service with the credentials
#      app/notarize.sh uses (its header says where they are), and has to come back Accepted.
#      A zip cannot carry a ticket, and neither can a library: macOS asks Apple about a
#      notarised library the first time it loads one that came from the Internet.
#      Without --notarize nothing reaches Apple, and it says so.
#   Only when every package passed do the zips replace the ones in <folder>.
#
# NOT FOR A RELEASE YET (2026-11-29): the released NotProton has no plugin host and loads none of
# these libraries, and how its app will take a plugin is not decided (NotProton issue 323). The
# files inside will not change with that; the zip around them may.
#
# xcrun is taken from PATH, so the tests can put a fake first.
#
# Exit status: 0 made (and notarised, with --notarize), 1 refused or failed, 2 a wrong argument.
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-or-later
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$HERE")"
PROFILE="${MACGAMEFIX_NOTARY_PROFILE:-itsomax-desktop-notary}"

NOTARIZE=0
ARGS=()
for a in "$@"; do
  case "$a" in
    --notarize) NOTARIZE=1 ;;
    -*) sed -n '5p' "$0"; exit 2 ;;
    *) ARGS+=("$a") ;;
  esac
done
[ "${#ARGS[@]}" -le 2 ] || { sed -n '5p' "$0"; exit 2; }
APP="${ARGS[0]:-$HERE/MacGameFix.app}"; APP="${APP%/}"
OUT="${ARGS[1]:-$HERE/dist/plugins}"

say() { printf '%s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

BIN="$APP/Contents/MacOS/MacGameFix"
[ -x "$BIN" ] || die "$APP is not MacGameFix's app; build it first (app/build-app.sh)"

# The credentials, as app/notarize.sh reads them.
CREDS=(--keychain-profile "$PROFILE")
FROM="profile $PROFILE"
if [ "$NOTARIZE" = 1 ]; then
  CONF="${MACGAMEFIX_NOTARY_CONF:-$HOME/.config/macgamefix/notary.conf}"
  if [ -f "$CONF" ]; then
    KEY=""; KEY_ID=""; ISSUER=""
    while IFS='=' read -r k v; do
      v="${v%\"}"; v="${v#\"}"
      case "$k" in KEY) KEY="${v/#\~/$HOME}" ;; KEY_ID) KEY_ID="$v" ;; ISSUER) ISSUER="$v" ;; esac
    done < <(sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e '/^#/d' -e '/^$/d' "$CONF")
    [ -n "$KEY" ] && [ -n "$KEY_ID" ] && [ -n "$ISSUER" ] || die "$CONF needs three lines: KEY=, KEY_ID= and ISSUER="
    [ -f "$KEY" ] || die "$CONF names the key $KEY, which is not there"
    CREDS=(--key "$KEY" --key-id "$KEY_ID" --issuer "$ISSUER")
    FROM="the API key $KEY_ID in $CONF"
  fi
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/home" "$WORK/assets"

LIST="$(MACGAMEFIX_HOME="$WORK/home" "$BIN" --plugin-packages 2>/dev/null)" && [ -n "$LIST" ] \
  || die "$(basename "$APP") names no plugin packages (--plugin-packages)"

TEAM=""
ASSETS=()
while IFS='|' read -r id name asset; do
  id="${id// /}"; name="${name# }"; name="${name% }"; asset="${asset// /}"
  [ -n "$id" ] && [ -n "$asset" ] || die "a line of --plugin-packages this does not understand: $id | $name | $asset"
  say "==> $name"
  P="$WORK/$id"
  MACGAMEFIX_HOME="$WORK/home" "$BIN" --plugin-package "$id" "$P" > "$WORK/written" 2>&1 \
    || { sed 's/^/    /' "$WORK/written" >&2; die "$name could not be written"; }

  # 1. Flat, whole, and signed.
  [ -z "$(find "$P" -mindepth 1 -type d)" ] || die "$name has a folder in it; a package is flat"
  ls "$P"/*.conf > /dev/null 2>&1 || die "$name has no .conf"
  while IFS= read -r need; do
    [ -f "$P/$(basename "$need")" ] || die "$name requires $(basename "$need"), which is not in the package"
    case "$need" in "Library/Application Support/notproton/plugins/$(basename "$need")") ;;
      *) die "$name requires $need, which is not in NotProton's plugins folder" ;; esac
  done < <(sed -n 's/^requires[[:space:]]*=[[:space:]]*//p' "$P"/*.conf)
  "$ROOT/tools/check-signatures.sh" "$P" ${TEAM:+"$TEAM"} > "$WORK/signatures"; rc=$?
  # 2: no Mach-O at all, which a package of rows alone would be.
  [ "$rc" = 0 ] || [ "$rc" = 2 ] || { cat "$WORK/signatures" >&2; die "a library of $name is not signed as MacGameFix signs what it ships"; }
  if [ "$rc" = 0 ] && [ -z "$TEAM" ]; then
    first="$(find "$P" -type f -name '*.dylib' | sort | head -1)"
    TEAM="$(codesign -dv "$first" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
  fi
  say "    $(ls "$P" | tr '\n' ' ')"

  # 2. The zip, flat, and what comes out of it.
  ditto -c -k --norsrc --noextattr "$P" "$WORK/assets/$asset" || die "could not zip $name"
  mkdir "$WORK/unpacked-$id" && ditto -x -k "$WORK/assets/$asset" "$WORK/unpacked-$id" \
    && diff -rq "$P" "$WORK/unpacked-$id" > /dev/null \
    || die "$asset does not unpack to what went into it"
  (cd "$WORK/assets" && shasum -a 256 "$asset" > "$asset.sha256") || die "could not write $asset.sha256"
  ASSETS+=("$asset")
done <<< "$LIST"

# 3. Apple.
if [ "$NOTARIZE" = 1 ]; then
  for asset in "${ASSETS[@]}"; do
    say "==> sending $asset to Apple's notary service ($FROM); this waits for its answer"
    xcrun notarytool submit "$WORK/assets/$asset" "${CREDS[@]}" --wait --output-format json > "$WORK/submit" 2>&1
    rc=$?
    ID="$(/usr/bin/grep -oE '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' "$WORK/submit" | tail -1 || true)"
    STATUS="$(sed -nE 's/.*"status"[[:space:]]*:[[:space:]]*"([^"]*)".*/\1/p; s/^[[:space:]]*status:[[:space:]]*(.*[^[:space:]])[[:space:]]*$/\1/p' "$WORK/submit" | tail -1)"
    [ -n "$ID" ] && say "    submission id: $ID"
    if [ "$STATUS" != Accepted ]; then
      sed 's/^/    /' "$WORK/submit" >&2
      die "Apple did not notarise $asset (exit $rc${STATUS:+, status $STATUS}); nothing was written into $OUT"
    fi
    say "    notarised"
  done
else
  say "==> not notarised: nothing was sent to Apple (--notarize sends each zip)"
fi

# Only now do they reach <folder>, each beside its .sha256.
mkdir -p "$OUT" || die "could not make $OUT"
for asset in "${ASSETS[@]}"; do
  cp "$WORK/assets/$asset" "$OUT/.$asset.new.$$" && cp "$WORK/assets/$asset.sha256" "$OUT/.$asset.sha256.new.$$" \
    && mv -f "$OUT/.$asset.new.$$" "$OUT/$asset" && mv -f "$OUT/.$asset.sha256.new.$$" "$OUT/$asset.sha256" \
    || { rm -f "$OUT/.$asset.new.$$" "$OUT/.$asset.sha256.new.$$"; die "could not write $asset into $OUT"; }
  say "$OUT/$asset  $(cut -c1-12 "$OUT/$asset.sha256")"
done
