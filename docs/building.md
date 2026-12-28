# Building it, and how each fix is made

## What is in this repository

| Folder | What it holds |
| --- | --- |
| `app/` | The application: `Core.swift` (installers, games, libraries), `Engine.swift` (the Wine modules), `Pad.swift` (the Game Feel tab's options and what it writes for the modules), `Probe.swift` (the Report tab: what a game is made of, and its report; and a fix's report, which Games saves), `pad-presets.json` (options measured per title), `Automation.swift` (the background agent, signed catalog updates, reports), `AppUpdate.swift` (a newer MacGameFix found, checked and put in this one's place), `MenuBar.swift` (the agent's menu bar item), `MacGameFix.swift` (the window), `AppIcon.icon` (the icon); `build-app.sh`, `test-automation.sh`, `notarize.sh` (Apple's notarisation and the release's app zip) and `test-notarize.sh`. |
| `fixes/` | One installer per fix (`install-*.sh`), the DLLs they put in place, Cyberpunk 2077's recipe for each build of the game (`cp2077-denoiser.recipes`), the C source of each DLL and the scripts that build them (`build-proxy.sh`, `build-asf-reader.sh`, `check-builds.sh`), and the third-party notices. |
| `process-features.json` | The table: per game executable, its symptom, backend, toolkit, codec and engine needs. The app is built from it. |
| `tools/` | The probes and capture scripts the fixes were found with: video and Media Foundation observers, HID traces, a game survey; `capture-performance.sh`, which records two minutes of a game that runs slowly from outside it, and `read-performance.py`, which reads what it recorded ([how a player uses it](performance-capture.md)); `vibration-md.py`, which writes the list of games played for vibration from its JSON; and `sign-payload.sh` and `check-signatures.sh`, which sign the Mach-O files the app carries with its Developer ID and check them. |
| `docs/` | The [list of games played for vibration](vibration.md): `vibration.json`, its source, and `vibration.md`, made from it by `tools/vibration-md.py`. Also [how to record a game that runs slowly](performance-capture.md), the inventory of what the app shows (`ui-inventory.md`) and the documentation's screenshots (`images/`). |
| `engine/` | Not a game fix: patched Wine modules that go into CrossOver itself, for a DualSense or DualSense Edge: its haptics on a cable and over Bluetooth, the pad on Bluetooth as the same pad on a cable, XInput (its rumble on the motors, or the pad as an XInput controller), trigger effects for a game that sets none, the pad's audio output for games that find it through SetupAPI and XAudio2, and the Edge shown as a standard DualSense or the pad as a DualShock 4. The built modules per CrossOver build, their installer (`engine-modules.sh`), the patches and `build.sh`; see [`engine/README.md`](../engine/README.md). The app's Wine Modules tab installs them. |
| `legacy/` | What MacGameVideoFix's wiki and notes found, per game and in general (`legacy/wiki/Findings.md`, `legacy/wiki/Diagnosing-a-new-game.md`). Kept as written; some pages describe the engine work that stayed behind. |

## Building it

```
app/build-app.sh
```

It compiles the app, chooses the games as described above, copies the
installers and every file they name from `fixes/` unchanged, and fails if the
bundle differs from `fixes/` in a single byte.

**Signing.**
- **The identity:** `MACGAMEFIX_CODESIGN_IDENTITY` (a Developer ID Application
  identity's name or SHA-1), else the keychain's first "Developer ID
  Application" identity (`security find-identity -v -p codesigning`), else ad
  hoc, which the build says. `MACGAMEFIX_CODESIGN_IDENTITY=-` asks for ad hoc.
  With an identity the app is signed with the hardened runtime and a secure
  timestamp, and the build checks that every Mach-O in the bundle carries the
  same team's Developer ID, a timestamp and the runtime
  (`tools/check-signatures.sh`). The app has no entitlements: read from the
  code, it does nothing the hardened runtime asks one for (`build-app.sh` says
  what it does), and the agent's paths in `app/test-automation.sh` run under
  it; the window and the pad test have not been run under it yet.
- **The Mach-O files it carries:** `fixes/sm2-shadertool` and each
  `engine/modules/<build>/<arch>-unix/*.so` are signed in the repository, not
  in the app, since the bundle's copies must stay byte for byte what `fixes/`
  and each `built-for.json` hold. `tools/sign-payload.sh` signs them with the
  same identity, keeps each file's identifier and code (`otool -t` the same
  before and after) and writes the new hashes into `built-for.json`. Run it
  after `engine/build.sh` writes modules without `MACGAMEFIX_CODESIGN_IDENTITY`,
  or after `sm2-shadertool` is built again, and before committing them. A file
  already signed with this team's Developer ID, a secure timestamp and the
  runtime is left alone, so running it again changes nothing.
  `fixes/check-builds.sh` checks those signatures on any Mac, with an identity
  or without, so a file signed ad hoc again does not pass unseen where the
  build signs ad hoc.

**Notarising it.** `app/notarize.sh` sends the built app to Apple's notary
service and waits for the answer. Its credentials are an App Store Connect API
key named in `~/.config/macgamefix/notary.conf` (`$MACGAMEFIX_NOTARY_CONF`),
outside the repository and readable by its owner alone (`chmod 600`, the
`.p8` too):

```
KEY=~/.config/macgamefix/AuthKey_<key id>.p8
KEY_ID=<key id>
ISSUER=<issuer id>
```

Without that file, they are the notarytool keychain profile
`$MACGAMEFIX_NOTARY_PROFILE` (`itsomax-desktop-notary` unless set, made with
`xcrun notarytool store-credentials`). The file came after the profile vanished
from the build Mac four times, with nothing in this repository deleting it.
- **Accepted:** it staples the ticket to the app, checks it with `xcrun stapler
  validate` and `spctl`, and writes `app/dist/MacGameFix-<version>.zip` and its
  `.sha256`, the app assets of the release. Run it after `build-app.sh`, which
  empties `app/dist` when it writes the catalogs there.
- **Refused:** it saves Apple's log in `app/dist` and fails. When Apple answers
  that a required agreement is missing, the team's account holder has to accept
  it at developer.apple.com first, and it says so.
- **Before sending:** it refuses an app signed ad hoc, or one with a Mach-O
  that lacks the Developer ID or the secure timestamp, which Apple asks of every
  Mach-O, or the runtime, which Apple asks of the executables and MacGameFix
  puts on every Mach-O so that all are signed one way. `--dry-run` checks and
  zips the app and sends nothing. `app/test-notarize.sh` takes it through every
  answer with a fake `xcrun`, `spctl` and `ditto`, offline.
- **The assets:** they are written and checked in a temporary folder first,
  and replace the ones in `app/dist` only once the copy in the zip validates;
  any failure leaves `app/dist` as it was.

**The release's catalog.**
- **When it is written:** when the signing key is at
  `~/.config/macgamefix/catalog-signing.key` (or `$MACGAMEFIX_SIGNING_KEY`), the
  build also writes `app/dist/catalog.zip`, `app/dist/catalog.json` and
  `app/dist/catalog.json.sig`. Attach all three to the release so installed apps
  take the new fixes.
- **The key:** it never enters the repository, and only the public half is in
  `Automation.swift`. Losing it means a new key in a new app, since catalogs
  signed with another key are refused. `MacGameFix --new-signing-key <file>`
  makes one and prints the public half.

**The service that says whether there is a newer app.**
- **What the build needs:** `~/.config/macgamefix/updates.conf` (or
  `$MACGAMEFIX_UPDATES_CONF`) with two lines, `BASE=https://…` for where the
  service is and `SECRET=…` for the key of the app's OAuth client there. The
  build writes both into the app's `Info.plist` and says which service it
  named.
- **Without it:** the build says so, and the app asks GitHub's latest release
  instead. Nothing else changes.
- **The key is not a secret once it ships:** it is in every copy of the app.
  It names the app to the service, which lets that client read the table of
  versions and nothing more. It never enters the repository.
- **The tests never reach it:** with `MACGAMEFIX_APP_SOURCE` set, as
  `test-automation.sh` sets it, the app leaves the address it was built with
  alone and asks only a service the test names (`MACGAMEFIX_UPDATES_BASE`).

**What an update brings.** `fixes/WHATS-NEW.txt`, `engine/WHATS-NEW.txt` and
`fixes/PLUGINS-WHATS-NEW.txt` hold,
a line for each thing, what the catalog being built brings since the one
before it, in words for whoever plays. The build puts them into `catalog.json`,
`modules.json` and `plugins.json` as `notes`, under the signature. Rewrite them with every
change, before building: what stays there is said again with the next catalog.
A new app's come from its release notes: the bold lead of each item is what the
notice and the notification show.

**A change to the fixes, the Wine modules or the NotProton plugins alone needs no new app.** Installed
apps take each catalog from the latest release on their own, so the release
stays and only that catalog's three files are replaced. A new version is for a
change to the app itself. Each catalog names the app it needs (`minimumApp`,
set in `app/build-app.sh`): from 2.1.0 all three ask for 2.1.0, whose
installers and plugins they are and whose table asks for NotProton 1.3.1, so
a 2.0.x app keeps the catalogs it has until it updates.
1. Merge the change into main and build from main. The build writes the three
   catalogs in `app/dist`, each with a new version.
2. Run `fixes/test-installers.sh` and `fixes/check-builds.sh`, and compare the
   new `catalog.json` (or `modules.json`, or `plugins.json`) with the one on the release: only the
   files of the change differ, and `minimumApp` is the same.
3. Replace only that catalog's files on the latest release:
   `gh release upload <tag> --repo MathiasKowoll/MacGameFix --clobber
   app/dist/catalog.json app/dist/catalog.json.sig app/dist/catalog.zip`
   (or the three `modules.*` files, or the three `plugins.*` files). A changed
   plugin has a raised `version` in `fixes/notproton-plugins.json` first, or
   the build stops (`tools/plugin-versions.py`); its library goes into the
   fixes catalog too, for the apps from before the plugins catalog.
4. Download them again and compare them with `app/dist`, then let an installed
   app take them in a throwaway home:
   `MACGAMEFIX_HOME=$(mktemp -d) MacGameFix --update-from <folder>` must say it
   installed the new catalog, which proves the signature.
5. Add a dated section to the release notes, *Fixes updated, <date>*, *Wine
   modules updated, <date>* or *NotProton plugins updated, <date>*, naming the commit and the pull request, what
   changed and what was not played yet. The tag does not move: the app did not
   change.

Apps then take it within a day, or at once with *Check for New Fixes* in the
menu bar or *Check Now* in Improvements. First done on 2026-10-22, for Mortal
Kombat 11's movies (#14) in 1.5.6.

**Testing it.** `app/test-automation.sh` checks all of it offline, with a
throwaway home and a fake game and catalog:
- refused and accepted catalogs;
- the agent after a game update;
- what each fix requires, said beside the game;
- while Steam writes the game and while the game runs;
- an older build of a fix replaced with the catalog's;
- a failing installer's report;
- a macOS game's fix waiting for a recipe for the game's build, with no failure
  and no report, said once for that build through a newer catalog without one,
  until a catalog brings one;
- a macOS game's app changed outside MacGameFix, or on a Mac the fix is not
  for: the installer's reason, once for each build, never run, no failure and
  no report.

`fixes/test-installers.sh` takes every folder installer through its life on
throwaway folders, with no game needed: installed, an older build, updated,
restored to the game's own file, and an older or missing reader where a fix
has one. Cyberpunk 2077's goes through its life on a fake app built there with
`cc`: installed and signed, with every other file of the game folder as it
was; rebuilt from the original when broken; restored byte for byte; two copies
of a build sharing the kept original; the original put back after Ctrl-C while
signing and after its reader goes away. It is refused, with nothing changed,
on an M1 and an M2, while the game runs (started by another spelling of its
path), for a build with no recipe, for an executable no row was made from, for
one patched by hand, over a kept copy that is not the original, and when macOS
refuses the write. Copies kept for other builds go at an install and at a
removal, and another app's stay.

**Building a fix's DLL.** `fixes/build-proxy.sh` and
`fixes/build-asf-reader.sh` need llvm-mingw (or another x86_64-w64-mingw32
toolchain). Users never run them: the built DLLs are in `fixes/` and ship in the
app. `fixes/check-builds.sh` rebuilds each DLL from its source and compares the
two, checks the third-party ones against their recorded sha256, and compares
the MGVF-GAME lines with `process-features.json`, the MGVF-LOG lines with the
DLLs, and a built app's copies with `fixes/`. It also checks that `sm2-shadertool` and the Wine modules' unix
halves carry MacGameFix's Developer ID, a secure timestamp and the hardened
runtime.

Forza Horizon has dedicated builders because the D3D12 proxies have an unusual
forwarding layout: `build-fh5-d3d12.sh` and `build-fh6-d3d12.sh` build separate
profiles from the GPL sources under `fh5-d3d12/` and the retained FH6 instrumentation baseline under `fh6-d3d12/`. The FH6 profile omits FH5's
descriptor translation and FH5-only guards. `build-fh5-netfix.sh` generates the
exact `ws2_32` export table of its target runner before building FH5's separate
`ws2_32-fh5.dll`.

## How each fix is made

Every fix is one installer in `fixes/` and the files it puts in the game
folder; Cyberpunk 2077's puts none there, and changes four bytes of the game's
executable instead, from a recipe. A proxy DLL takes the name of a DLL the
game already loads, keeps the game's own as `<name>_real.dll`, and forwards
every export to it; the source named below is the code that runs inside it.
The source of each shipped DLL is the one that writes the log name the DLL
carries, which is how `fixes/check-builds.sh` finds it. A DLL that writes its log
beside itself, in the game folder, has it named on its installer's MGVF-LOG line,
so that a fix's report carries it. What was found, and
how, is in the game's page under `legacy/wiki/`.

| Installer | Games | What goes in the game folder | Built from | Findings |
| --- | --- | --- | --- | --- |
| `install-ayesha-bridge.sh` | Atelier Ayesha: The Alchemist of Dusk DX | `dinput8.dll` (from `dinput8-ayesha.dll`), the original copied from the bottle or prefix, and the reader; by NotProton's Game fix row nothing in the game's folder | `p5s-video-bridge.c` | [Atelier Ayesha](../legacy/wiki/Atelier-Ayesha.md) |
| `install-runtime-fix.sh` | Beast of Reincarnation, FATAL FURY: City of the Wolves, Life is Strange: Double Exposure, Life is Strange: Reunion, Mortal Shell 2, Town to City | `libogg_64.dll` under `Engine/Binaries/ThirdParty/Ogg/Win64` | `ue5-media-fix.c` | [Beast](../legacy/wiki/Beast-of-Reincarnation.md), [Double Exposure](../legacy/wiki/Life-is-Strange-Double-Exposure.md), [Reunion](../legacy/wiki/Life-is-Strange-Reunion.md), [Mortal Shell 2](../legacy/wiki/Mortal-Shell-2.md) |
| `install-ctl-fix.sh` | CONTROL Resonant | `PxFoundation_x64.dll` (from `PxFoundation_x64-ctl.dll`) | `ctl-window-fix.c` | [CONTROL Resonant](../legacy/wiki/Control-Resonant.md) |
| `install-buckshot-fix.sh` | Buckshot Roulette | `steam_api64.dll` under `Buckshot Roulette_windows` (from `steam_api64-buckshot.dll`) | `godot-crossover-fix.c` | [Buckshot Roulette](../legacy/wiki/Buckshot-Roulette.md) |
| `install-cp2077-denoiser.sh` | Cyberpunk 2077 | Nothing beside the game: four bytes of `Cyberpunk2077.app/Contents/MacOS/Cyberpunk2077`, at the offset its build's row in `cp2077-denoiser.recipes` names, and the app signed again ad hoc; the original kept in MacGameFix's `app-backup` folder | Not built: a recipe for each game build, and none of CD PROJEKT's code ships | [Its section](games.md#cyberpunk-2077-changes-four-bytes-of-its-app) |
| `install-rayman-retold-fix.sh` | Rayman Legends Retold | `amd_ags_x64.dll` (from `amd_ags_x64-rayman.dll`) | `rayman-retold-fix.c` | [Rayman Legends Retold](../legacy/wiki/Rayman-Legends-Retold.md) |
| `install-re-vc1-fix.sh` | Devil May Cry 5, RESIDENT EVIL 2, RESIDENT EVIL 3 | `amd_ags_x64.dll` (from `amd_ags_x64-dmc5.dll`, or `amd_ags_x64-re2.dll` for both RE titles), and the reader | `mf-reader-fallback.c` | [RE Engine VC-1](../legacy/wiki/RE-Engine-VC1.md) |
| `install-dwo-bridge.sh` | DYNASTY WARRIORS: ORIGINS, Wo Long: Fallen Dynasty | `libxess.dll`; by NotProton's Game fix row also `setcursorpos.dll`, which goes nowhere else | `dwo-video-bridge.c`; `setcursorpos.c`, built by `fixes/build-setcursorpos.sh` | [DYNASTY WARRIORS: ORIGINS](../legacy/wiki/Dynasty-Warriors-Origins.md), [Wo Long](../legacy/wiki/Wo-Long-Fallen-Dynasty.md) |
| `install-fh5-fix.sh` | Forza Horizon 5 | `d3d12.dll` (from `d3d12-fh5.dll`); the runner and prefix receive a private `apd12` alias made from their own D3DMetal, and the prefix receives the source-built Xbox UDP proxy | `fh5-d3d12/`; `fh5-netfix.c` | [Forza Horizon 5](../legacy/wiki/Forza-Horizon-5.md) |
| `install-fh6-fix.sh` | Forza Horizon 6 | `d3d12.dll` (from `d3d12-fh6.dll`); the runner and prefix receive a private `apd12` alias made from their own D3DMetal | `fh5-d3d12/`, built with its FH6 profile | [Forza Horizon 6](../legacy/wiki/Forza-Horizon-6.md) |
| `install-gow-fix.sh` | God of War | `libSceJobManager.dll` (from `libSceJobManager-gow.dll`) and `gow-depth-fix.ini` | `gow-depth-fix.c` | [God of War](../legacy/wiki/God-of-War.md) |
| `install-gowr-triggers.sh` | God of War Ragnarök | `bink2w64.dll` (from `bink2w64-gowr.dll`) | `gowr-triggers.c` | [Its section](games.md#god-of-war-ragnarök-sends-its-trigger-effects-to-the-pad) |
| `install-kh-bridge.sh` | KINGDOM HEARTS Dream Drop Distance, KINGDOM HEARTS HD 1.5+2.5 ReMIX | `dinput8.dll` (from `dinput8-kh.dll`); the original is the bottle's or prefix's own `dinput8`, copied beside it | `dwo-video-bridge.c` | [KINGDOM HEARTS](../legacy/wiki/Kingdom-Hearts.md) |
| `install-sm2-fix.sh` | Marvel's Spider-Man 2 | `amd_ags_x64.dll` (from `amd_ags_x64-sm2.dll`), and shaders rewritten from the game's own executable by `sm2-shadertool` | `sm2-tpose-fix.c` with `sm2fix_core.c`; the tool from `sm2-shadertool.c` and `sm2-shaderfix.c` | [Spider-Man 2](../legacy/wiki/Spider-Man-2.md) |
| `install-mk11-fix.sh` | Mortal Kombat 11 | `amd_ags_x64.dll` under `Binaries/Retail` (from `amd_ags_x64-mk11.dll`) | `mk11-face-fix.c` with `sm2fix_core.c`, `mk11-morph-shaders.h` (from `mk11-morph/`) and `mk11-movie.c` | [Mortal Kombat 11](../legacy/wiki/Mortal-Kombat-11.md) |
| `install-nier-bridge.sh` | NieR Replicant ver.1.22474487139 | `dinput8.dll` (from `dinput8-nier.dll`), the original copied from the bottle or prefix, and the reader | `dwo-video-bridge.c` | [NieR Replicant](../legacy/wiki/NieR-Replicant.md) |
| `install-ng3-fix.sh` | NINJA GAIDEN 3: Razor's Edge | Nothing: `d3d9.dll`, `qasf.dll`, `quartz.dll` and `winegstreamer.dll` (from `ng3-*.dll`) go into the prefix's `system32`, the prefix's own kept aside, with overrides for the game's executable | Not built here: d9vk v1.10.3-20250511 and winevideo 0.5's Wine builds, checked by their hashes in `ng3-THIRD-PARTY-LICENCES.md` | [NINJA GAIDEN 3](../legacy/wiki/Ninja-Gaiden-3-Razors-Edge.md) |
| `install-ng4-fix.sh` | NINJA GAIDEN 4 | `dstorage.dll` (from `dstorage-ng4.dll`); `DirectStorage/dstoragecore.dll` renamed aside beside the game (the DLL turns DirectStorage off itself either way, and by the row nothing is renamed) | `tools/ng4-observe.c`, built with `-DNG4_FIX` | [NINJA GAIDEN 4](../legacy/wiki/Ninja-Gaiden-4.md) |
| `install-nioh-bridge.sh` | Nioh, Nioh 2 | `GfeSDK.dll`, and the reader; by NotProton's Game fix row also `setcursorpos.dll`, which goes nowhere else | `p5s-video-bridge.c`; `setcursorpos.c`, built by `fixes/build-setcursorpos.sh` | [Nioh](../legacy/wiki/Nioh.md), [Nioh 2](../legacy/wiki/Nioh-2.md) |
| `install-nioh3-bridge.sh` | Nioh 3 | `amd_ags_x64.dll` (from `amd_ags_x64-nioh3.dll`), and the reader; by NotProton's Game fix row also `setcursorpos.dll`, which goes nowhere else | `dwo-video-bridge.c`; `setcursorpos.c`, built by `fixes/build-setcursorpos.sh` | [Nioh 3](../legacy/wiki/Nioh-3.md) |
| `install-aot3-fix.sh` | A.O.T. 3 DEMO, A.O.T. 3 | `amd_ags_x64.dll` (from `amd_ags_x64-nioh3.dll`, Nioh 3's bridge), and the reader; by NotProton's Game fix row also `setcursorpos.dll`, which goes nowhere else | `dwo-video-bridge.c`; `setcursorpos.c`, built by `fixes/build-setcursorpos.sh` | [A.O.T. 3 DEMO](../legacy/wiki/A-O-T-3-Demo.md), [A.O.T. 3](../legacy/wiki/A-O-T-3.md) |
| `install-pbz-fix.sh` | Phantom Blade Zero | Nothing: ten registry values for `PBZ.exe` in the prefix (the CPUID bits the Wine modules' `ntdll.so` adds, native-first overrides for its Visual C++ runtime and for the decoder) and `msmpeg2vdec.dll` in its `system32` (from `msmpeg2vdec-sw.dll`); under NotProton the decoder goes to `mgf-game-fixes/4115450/system32` in NotProton's plugins folder and the overrides into the game's own row (`mgf-4115450.conf`), which NotProton applies at each start, with the CPUID value only where the Engine fixes row does not show the game the CPU; by NotProton's Game fix row also `rawinput-fix.dll`, which goes nowhere else | `h264-software-decoder.c`; the engine's `ntdll.so` does the rest (`engine/patches/*/0017`, `0018`); `rawinput-fix.c`, built by `fixes/build-rawinput-fix.sh` | [Its section](games.md#phantom-blade-zero-needs-the-wine-modules) |
| `install-p5s-bridge.sh` | Persona 5 Strikers | `amd_ags_x64.dll`, and the reader | `p5s-video-bridge.c` | [Persona 5 Strikers](../legacy/wiki/Persona-5-Strikers.md) |
| `install-resonance-fix.sh` | RESONANCE: A Plague Tale Legacy | `NvCloth_x64.dll` (from `NvCloth_x64-resonance.dll`) | `shader-floor-fix.c` | [RESONANCE](../legacy/wiki/Resonance-A-Plague-Tale-Legacy.md) |
| `install-sop-bridge.sh` | STRANGER OF PARADISE FINAL FANTASY ORIGIN | `dinput8.dll` (from `dinput8-sop.dll`), the original copied from the bottle or prefix, and the reader; by NotProton's Game fix row nothing in the game's folder | `p5s-video-bridge.c` | [Stranger of Paradise](../legacy/wiki/Stranger-of-Paradise.md) |
| `install-tmnt-fix.sh` | TMNT: Splintered Fate | `fmod.dll` (from `fmod-tmnt.dll`) | `d3d12-guards.c` | [TMNT](../legacy/wiki/TMNT-Splintered-Fate.md) |
| `install-tormented-fix.sh` | Tormented Souls 2 | `OpenColorIO_2_3.dll` under `TormentedSouls2/Binaries/Win64` (from `OpenColorIO_2_3-tormented.dll`) | `d3d12-guards.c` | [Tormented Souls 2](../legacy/wiki/Tormented-Souls-2.md) |
| `install-w3-fix.sh` | The Witcher 3: Wild Hunt | `amd_fidelityfx_loader_dx12.dll` under `bin/x64_dx12` (from `amd_fidelityfx_loader_dx12-w3.dll`), and a `bin/x64` link | `w3-streamout-fix.c` | [The Witcher 3](../legacy/wiki/The-Witcher-3.md) |
| `install-wo3u-bridge.sh` | WARRIORS OROCHI 3 Ultimate Definitive Edition | `steam_api64.dll` (from `steam_api64-wo3u.dll`), and the reader | `p5s-video-bridge.c` | — |
| `install-yakuza6-fix.sh` | Yakuza 6: The Song of Life | `dinput8.dll` (from `dinput8-yakuza6.dll`), the original copied from the bottle or prefix; by NotProton's Game fix row nothing in the game's folder | `yakuza6-msaa-fix.c` | [Yakuza 6](../legacy/wiki/Yakuza-6.md) |

- **The reader** (`mgvf-asf-reader.dll`) is `asf-reader.c`, `wmv-dmo.c`,
  `wm-reader.c` and `dshow-graph.c` over a static FFmpeg 9.0.2 cut down to the
  demuxers and decoders these games need, built by `fixes/build-asf-reader.sh`.
  Its notices are in `fixes/mgvf-asf-reader-LICENCES.md`.
- **The proxies** are built by `fixes/build-proxy.sh <the game's DLL>
  <source.c>`, which reads the exports from the game's own DLL so the
  forwarders match it. NINJA GAIDEN 4's source is a probe that becomes the fix
  with `MGVF_CFLAGS="-DNG4_FIX"`, as the script's comments say.
- **`setcursorpos.dll`** is no proxy: it exports `SetCursorPos` alone, and
  NotProton's Game fix row points the game's import of it there. It is built by
  `fixes/build-setcursorpos.sh`, with the command `fixes/check-builds.sh`
  rebuilds it with.
- **`rawinput-fix.dll`** is no proxy: it exports `GetRawInputDeviceList` alone, and
  NotProton's Game fix row points the game's import of it there. It is built by
  `fixes/build-rawinput-fix.sh`, with the command `fixes/check-builds.sh`
  rebuilds it with. Its host test is `engine/tests/rawinput-fix/run.sh`.
- **`p5s-video-bridge.c`** is the source of five DLLs, each on another carrier:
  `amd_ags_x64.dll`, `GfeSDK.dll`, `steam_api64-wo3u.dll`, `dinput8-ayesha.dll`
  and `dinput8-sop.dll`. A change to it means all five are built again. Its test
  with movies of several sizes is `engine/tests/video-bridge-sizes/run.sh`, which
  needs a NotProton runner with DXMT and no game open.
- **`sm2-shadertool`** is a Mac program, built with clang as its source's header
  shows.
- **Work by others:** Spider-Man 2's diagnosis, raw views and rewritten
  shaders are macprotips', as `sm2-tpose-fix.c` says, and `sm2-shaderfix.c` is
  their rewriter ported to C; The Witcher 3's rule is tholtman1-del's; God of
  War's depth test was found in a r/macgaming post; NINJA GAIDEN 3's DirectShow
  diagnosis and builds are winevideo's, and its d3d9 is d9vk. See Credits.
- **Sources no shipped fix builds from:** `ue5-runtime-fix.c` and
  `electra-h264-fix.c` (earlier sources of the Unreal fix, whose builds
  `install-runtime-fix.sh` still recognises), `sleep-yield-fix.c`
  (METAL GEAR SOLID 4) and `hide-wine.c`.
