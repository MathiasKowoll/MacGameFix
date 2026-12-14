# Copies the built Wine modules (engine/modules/<build>/<dir>/<file>) into the
# bundle flat, as engine-<build>-<dir>-<file>, since a catalog holds no folders;
# writes engine-modules.json, which says which CrossOver builds there are and which
# Wine each was built from; and prints the names. Each module is checked against
# the SHA-256 its built-for.json recorded.
#
# WHAT IS MAINTAINED. MacGameFix keeps up one CrossOver app: the latest CrossOver Preview
# (the user, 2026-12-08: CrossOver Preview 27 alone; the stable CrossOver 26.3 and the older
# Previews 41069 and 41073 left the catalog). So engine/modules has one maintained build, and it
# is a Preview; any other build there must be named under "kept" in engine/support.json with the
# day it stopped, or this refuses to bundle: a new Preview cannot come in without the one before
# it being named there, and a stable CrossOver cannot come back by being built.
#
# A kept build is there for NotProton's runner of that build alone (41073: Forza Horizon 6's
# ntdll pair, which fixes/fh6-runtime.sh puts into that runner, and its controls as last built).
# Its modules stay as they were last built, and no CrossOver app of it gets them: its
# "appSupport" is "none", and engine-modules.sh refuses such an app.
#
# WHAT SHIPS OF THE MAINTAINED BUILD. The DualSense controls, and nothing else of the modules:
# the other improvement, Rosetta's CPU for copy protection (ntdll.so, ntdll.dll, kernel32.dll,
# kernelbase.dll, user32.dll, win32u.so, dwrite.dll, directmanipulation.dll), is no longer put
# into a CrossOver (the user, 2026-12-06), and is not shipped (the user, 2026-12-08). The files
# of it that a NotProton fix still takes from this catalog ship as that fix's payload, named
# under "fixFiles" in engine/support.json: Forza Horizon 6's fix knows NotProton's runner's
# ntdll pair by them, Red Dead Redemption 2's takes win32u.so and F1 25's dwrite.dll and
# directmanipulation.dll for a runner variant. engine-modules.sh never puts them into a
# CrossOver app or a NotProton runner of that build.
#
#   python3 bundle-engine.py <engine/modules> <bundle Resources>
#
# Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
# SPDX-License-Identifier: GPL-3.0-or-later
import hashlib
import json
import os
import shutil
import sys

# The modules of Rosetta's CPU for copy protection, as engine-modules.sh's part_of names them;
# every other module is the DualSense controls'.
ROSETTA = {"ntdll.so", "ntdll.dll", "kernelbase.dll", "kernel32.dll", "user32.dll", "win32u.so",
           "dwrite.dll", "directmanipulation.dll"}

mods, res = sys.argv[1:3]
support = os.path.join(os.path.dirname(os.path.abspath(mods)), "support.json")
table = json.load(open(support)) if os.path.isfile(support) else {}
kept = table.get("kept", {})
fix_files = table.get("fixFiles", {})
for b in list(kept) + list(fix_files):
    if not os.path.isfile(os.path.join(mods, b, "built-for.json")):
        sys.exit(f"error: engine/support.json names {b}, which has no modules")
for b in fix_files:
    if b in kept:
        sys.exit(f"error: engine/support.json gives {b} fixFiles, but a kept build ships all it has")
builds = []
for b in sorted(os.listdir(mods)):
    meta = os.path.join(mods, b, "built-for.json")
    if not os.path.isfile(meta):
        continue
    d = json.load(open(meta))
    if d["build"] != b:
        sys.exit(f"error: engine/modules/{b}/built-for.json says build {d['build']}")
    crossover = d.get("crossover", b)
    if b not in kept and "Preview" not in crossover:
        sys.exit(f"error: engine/modules/{b} is {crossover}, and MacGameFix maintains CrossOver Preview alone: "
                 "name it under \"kept\" in engine/support.json or take its modules out")
    for rel in fix_files.get(b, []):
        if rel not in d["files"]:
            sys.exit(f"error: engine/support.json ships {b}/{rel} for a fix, which its built-for.json does not name")
    shipped = {}
    for rel, want in sorted(d["files"].items()):
        # Of the maintained build: the controls, and the files a fix takes.
        if b not in kept and rel.split("/")[-1] in ROSETTA and rel not in fix_files.get(b, []):
            continue
        src = os.path.join(mods, b, rel)
        if hashlib.sha256(open(src, "rb").read()).hexdigest() != want:
            sys.exit(f"error: engine/modules/{b}/{rel} is not what its built-for.json recorded")
        name = f"engine-{b}-{rel.replace('/', '-')}"
        shutil.copy2(src, os.path.join(res, name))
        print(name)
        shipped[rel] = want
    builds.append({"build": b, "crossover": crossover,
                   "wine": d["wine"].replace("Wine version ", ""), "files": shipped,
                   "support": "kept" if b in kept else "maintained",
                   "appSupport": "none" if b in kept else "maintained"})
maintained = [b["build"] for b in builds if b["support"] == "maintained"]
if len(maintained) > 1:
    sys.exit("error: more than one Preview is maintained (" + ", ".join(maintained)
             + "): name the older ones under \"kept\" in engine/support.json")
json.dump({"builds": builds}, open(os.path.join(res, "engine-modules.json"), "w"), indent=2)
