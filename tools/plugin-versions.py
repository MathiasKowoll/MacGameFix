#!/usr/bin/env python3
"""Each NotProton plugin's own version, kept honest.

fixes/notproton-plugins.json gives every plugin a version of its own, which the app shows and
installed copies are compared by. This checks that a plugin whose row or files changed got a new
version: fixes/notproton-plugins.versions.json records, for each plugin, the version and a digest
of what it is (its definition without the version and its note, and every file it names: its
library, its decoders, its variant's files). A plugin can have several builds, one for each
range of NotProton versions it is made for ("worksWith"); each is recorded by the first NotProton
of its range.

  tools/plugin-versions.py --check    exit 1 where a plugin changed and its version did not, or
                                      where the record is not the one --record would write
  tools/plugin-versions.py --record   write the record; refused where a changed plugin kept its
                                      version or took a lower one

app/build-app.sh runs --check, so a build with a changed plugin and an old version stops there.

SPDX-License-Identifier: GPL-3.0-or-later
"""
import hashlib
import json
import pathlib
import sys

FIXES = pathlib.Path(__file__).resolve().parent.parent / "fixes"
DEFINITIONS = FIXES / "notproton-plugins.json"
RECORD = FIXES / "notproton-plugins.versions.json"


def numbers(version):
    return [int(part) if part.isdigit() else 0 for part in version.split(".")]


def files(plugin):
    names = []
    if plugin.get("library"):
        names.append(plugin["library"])
    names += plugin.get("codecs", {}).get("files", [])
    for c in ([plugin["companion"]] if plugin.get("companion") else []) + plugin.get("companions", []):
        names.append(c["program"])
        names += [f["program"] for f in c.get("also", [])]
    return names


def digest(plugin):
    # What it is made for is part of what it is; its version and its note are not.
    what = {k: v for k, v in plugin.items() if k not in ("version", "changes")}
    h = hashlib.sha256(json.dumps(what, sort_keys=True, ensure_ascii=False).encode())
    for name in files(plugin):
        h.update(name.encode() + b"\0" + hashlib.sha256((FIXES / name).read_bytes()).digest())
    return h.hexdigest()


def main():
    if len(sys.argv) != 2 or sys.argv[1] not in ("--check", "--record"):
        sys.exit(__doc__)
    plugins = json.loads(DEFINITIONS.read_text())["plugins"]
    recorded = json.loads(RECORD.read_text()) if RECORD.is_file() else {}
    now, problems = {}, []
    for p in plugins:
        # One record for each build: a plugin can have a build for each NotProton it is made for.
        key = p["id"] + "@" + (p.get("worksWith", {}).get("notproton", {}).get("from") or "any")
        if key in now:
            sys.exit(f'plugin versions: two builds of {p["id"]} are for the same first NotProton')
        was, entry = recorded.get(key), {"version": p["version"], "digest": digest(p)}
        now[key] = entry
        if not was or was == entry:
            continue
        if was["digest"] != entry["digest"] and numbers(p["version"]) <= numbers(was["version"]):
            problems.append(f'{p["name"]} changed and is still {p["version"]} (recorded {was["version"]}): '
                            f'raise "version" in fixes/{DEFINITIONS.name}, say what changed in "changes", then --record')
        elif was["digest"] == entry["digest"] and numbers(p["version"]) < numbers(was["version"]):
            problems.append(f'{p["name"]} went from {was["version"]} back to {p["version"]}')
    if problems:
        sys.exit("plugin versions:\n  " + "\n  ".join(problems))
    if sys.argv[1] == "--record":
        RECORD.write_text(json.dumps(now, indent=2, sort_keys=True) + "\n")
        print(f"recorded {len(now)} plugins in fixes/{RECORD.name}")
    elif now != recorded:
        stale = sorted(set(now) ^ set(recorded) | {k for k in now if recorded.get(k) != now[k]})
        sys.exit(f"plugin versions: fixes/{RECORD.name} is not current for {', '.join(stale)}; run tools/plugin-versions.py --record")
    else:
        print(f"plugin versions: {len(now)} plugins, each as recorded")


if __name__ == "__main__":
    main()
