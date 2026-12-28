# NotProton: fans, rows and plugins

What MacGameFix does for the games NotProton runs: the fans, the rows it keeps for every game, its plugins, the shaders, a mod installer in a game's prefix, and Game Mode.

## Fans at full speed for every game

macOS raises the fans about a minute after a game starts to load its world. By
then the chip is at 73-78 °C, and the kernel's power manager sets a thermal power
budget for the processor and the graphics together: it falls from about 48 W to
15-20 W in a minute, and the performance cores are held at 1.8 GHz of 4.5 for
some three minutes, then near 2 GHz for as long as the game runs. The kernel
logs it once a second
(`log show --predicate 'process == "kernel" AND eventMessage CONTAINS "Thermal Budget"'`).

With **Improvements › Fans › Enable Fans at full speed** on, MacGameFix installs a
small helper that turns the fans to their maximum while any game NotProton runs
is open, recomps included, and hands them back to macOS when it closes. On a Mac
with fans and no helper, the window offers it once above the tabs: **Enable…**
installs it, **Not Now** hides the offer for good, and the switch stays in
Improvements. What it puts on the Mac, with your password: the helper in
`/Library/PrivilegedHelperTools/io.github.macgamefix.fans`, which runs as
administrator; `/Library/LaunchDaemons/io.github.macgamefix.fans.plist`, which
starts it with the Mac; and the row **Leave the fans to macOS** in NotProton's
plugins folder. Off removes the three; the helper's log,
`/var/log/io.github.macgamefix.fans.log`, stays. Turn it off before you delete
MacGameFix: only the app can remove the helper, and a helper left behind keeps
running the fans at full speed for every game. Measured on 2026-11-14 with Forza
Horizon 6 on a MacBook Pro M4 Max, under NotProton:

| | Fans as macOS runs them | Fans at full speed from launch |
| --- | --- | --- |
| Chip, a minute into the world | 73-78 °C | 64 °C |
| Chip, later | 60-65 °C, with the processor cut | 66-69 °C |
| Performance cores | 1.8-2.3 GHz | 4.5 GHz throughout |
| Thermal power budget | 15-20 W, then about 44 W | never set |
| Frame rate, capped at 60 | 27-50 | 59-60 |
| Seconds with a frame over 60 ms, a minute | 27-59 | 0-1 |

Both columns had the game's upscaler on and the game shown 8 processors; one
run each, standing still. The fans are loud at their maximum.

The helper is a LaunchDaemon, `/Library/PrivilegedHelperTools/io.github.macgamefix.fans`,
because only root can set the fans; macOS asks for your password when the switch
installs or removes it. It can only raise the fans, and puts them back to
automatic when no game is running, when it is stopped, and when it is removed.
If one fan refuses the forced mode, every fan goes back to automatic, so none is
left forced until the Mac restarts, and the helper does not try again until no
game runs. Apple silicon Macs with fans only.

Every game counts from helper version 5 (2026-12-14): each game Steam starts
through a compatibility tool, Steam's own games and shortcuts alike, and each
recomp listed in `nsr_proton/games.conf`, also one opened from the Finder. The
fans start within a few seconds of the game's launch. A launcher that stays
open, as a shortcut to another store's launcher may, keeps them at full speed
while it is open. Games in CrossOver's bottles and Steam's native Mac games are
not counted: no compatibility tool starts them.

To leave one game to macOS, switch on **Leave the fans to macOS** in its
NotProton options, under MacGameFix / Performance. MacGameFix puts the row into
NotProton's plugins folder (`mgf-fans.conf`); switched on for a game it writes
`NOTPROTON_MGF_FANS=0` into that game's launch options, which the helper reads
from NotProton's log. `MGF_FANS=0` in the game's launch options in Steam, before
`%command%`, does the same. When a line carries both `=0` and `=1`, `=0` wins.
`MGF_FANS=max` and `NOTPROTON_MGF_FANS=1`, which a game needed before, are no
longer needed, and do no harm where they are left.

The row is written only once the helper in place is version 5 or later. With an
older helper the row stays **Max fan speed**, which writes `NOTPROTON_MGF_FANS=1`,
because that helper only runs the fans for a game that asks. **Improvements ›
Fans** offers the update when the installed helper is older.

Both work for any game NotProton starts, also when the launch options put a
script of their own before `%command%` and that script starts something else in
the game's place, as a mod launcher's does: the line NotProton logged when the
game's script started decides, not the program's name.

A Mac with no fans, such as a MacBook Air, gets no switch: Improvements says
"This Mac has no fans: macOS cools it by slowing the chip. Nothing to install."
The helper refuses to install there (it exits with 3), the agent writes no row,
and the one-time offer is not shown. A helper already there, as one brought over
by Migration Assistant, is offered for removal. On a Mac with one fan, only that
fan is set.

The fans raise what the Mac can shed; they do not lower what a game draws. A
game that drew about 96 W uncapped was cut all the same after 2 min 40 s. With
it, cap the frame rate (NotProton's **Frame rate cap** row, below), turn the
game's upscaler to a performance mode, and show the game 8 processors
(**Processors the game sees**, which needs no helper).

Every game sees all of the Mac's processors unless it is given a count.
MacGameFix keeps a row, **Processors the game sees**, in NotProton's plugins
folder (`mgf-ncpu.conf`), written for the Mac it runs on: All by default, and
only counts below the Mac's own (with its performance cores named), so a game
is never shown processors that are not there. Picking a count for one game in
its NotProton options sets `NOTPROTON_ENV_WINENCPU` for that game alone.

Three more rows MacGameFix keeps for every game, each off until it is picked
for one:

- **Frame rate cap** (`mgf-fps.conf`, the Preview tools only: `D3DM_MAX_FPS`
  exists in D3DMetal 4 alone). D3DMetal 4 presents each frame no sooner than
  1/cap after the one before, and a Mac's display shows frames only at its own
  steps (240/n on a 120 Hz MacBook Pro: 120, 80, 60, 48, 40...). A cap of
  exactly 60 then ends at 48 fps: any cap from 48 to 60 held 48, and 70 held
  60.00 (measured on 2026-09-26 with the Metal HUD). So the row is made from
  the Mac's display, offers the rates it can hold, and each writes the cap
  halfway to the next faster step: **60 fps** writes 70. Only 60 was measured;
  the other rates follow the same rule.
- **Ray tracing off** (`mgf-dxr.conf`, in Graphics, out of the developer
  section): `D3DM_SUPPORT_DXR=0`, so D3DMetal says it has no ray tracing. For a
  game that closes where D3DMetal offers ray tracing it cannot do, as Phantom
  Blade Zero does with DLSS on, or once ray tracing is turned on, as Forza
  Horizon 6 does (FHE21 at every start). FH6's fix switches it on for FH6.
- **NVIDIA driver version** (`mgf-nvidia-driver.conf`, the Rosetta tools):
  D3DMetal tells a game its NVIDIA driver is 576.02 (561.09 in D3DMetal 3), and
  a game that wants a newer one asks for a driver update at every start. The
  row patches that version to 999.99 in memory. EA SPORTS FC 27 1.0.143, which
  wants 610.62, started with no dialog (2026-11-26).

The recomps, the native ports in the Recomp tab that Steam starts through the
NightSight Recomp tool (`nsr_proton`), get three kinds of rows and no others
(the user, 2026-12-09): the Metal HUD, the fans and the shader cache.
NotProton's own rows are not shown for a tool that is not its own.

- **Metal HUD** (`mgf-recomp-hud.conf`, in MacGameFix / Recomp): On or Off.
- **Metal HUD contents** (`mgf-recomp-hud-elements.conf`): everything, frame
  rate and GPU time, frame rate only, or Metal's own set.
- **Metal shader cache** (`mgf-recomp-shaders.conf`, in MacGameFix / Recomp):
  On (the default) or Off, `RT_METAL_CACHE`. On, KosmicKrisp keeps the Metal
  binaries it compiled in the port's data folder: Detroit: Become Human's first
  start took 597 s and the next 8.7 s (2026-12-08). Off compiles them at every
  start, for when a cached shader is suspected. Only ports whose runtime has
  the cache read it (Detroit, from Recomp-Framework's detroit-port branch).
- **Leave the fans to macOS** (`mgf-fans.conf`, in MacGameFix / Performance,
  with the fan helper in place): names NotProton's Rosetta and FEX tools and
  `nsr_proton`. For a recomp the panel writes the row's env line, `MGF_FANS=0`.
  The helper (version 5) finds the port's own process by
  `nsr_proton/games.conf`, as the tool's `run` becomes the app, and runs the
  fans at full speed for it, also when the port is opened from the Finder. Only
  a launch line of NotProton's log stamped near the port's start, handing
  `nsr_proton` a Windows program that game's glob names, can leave it to macOS.

A port shows the HUD with everything unless a game's row says otherwise. For a
tool that is not its own, NotProton's panel writes a row's variable without
`NOTPROTON_ENV_` (`MTL_HUD_ENABLED`, `RT_METAL_CACHE`), and NSR's launcher
turns `NOTPROTON_ENV_<NAME>` into `<NAME>` too; the port's runtime reads the HUD
ones and `RT_METAL_CACHE` from the saved launch options also when the app is
opened outside Steam (Recomp-Framework detroit-port, 2026-12-09).
`RT_METAL_HUD=0` and `RT_METAL_HUD_ELEMENTS` in the environment still win.

NotProton 1.3.0 shows no plugin row at all for a tool that is not its own and
does not go from macOS to macOS, which `nsr_proton` (from Windows) does not.
Its change 8c2e1d2 (2026-12-08, not in a release yet) shows the rows that name
the tool and give the game something: these four.

A game whose Steam tool becomes `nsr_proton` gets back the launch options the
agent's rows had switched on for it (`RowsByGame.onRecomps`), with Steam
closed: they do nothing there. A row the player had already taken out is
noted as theirs, so it stays out if the game goes back to NotProton, and the
report names no other row for a recomp. NSR's launcher takes only the rows that name its
tool since 2026-12-09 (before, a row that named none went to every tool).

MacGameFix also carries four of its fixes as NotProton plugins, which
NotProton's creator ported and NotProton has not released yet
(`app/notproton-plugins/ORIGIN.md`). They go into NotProton's plugins folder
under NotProton's own file names, each off until it is switched on for a game:

- **Unreal video fix** (`40-unreal-video.conf`): patches `winegstreamer.dll`
  in memory to offer the NV12 output Unreal's video player asks for, where its
  videos stay black. Not for every game: Town to City crashes on a menu video
  with it.
- **D3DMetal freeze fix** (`50-d3dmetal-freeze.conf`, `d3dmetal-freeze.dylib`):
  D3DMetal 3.0 and 4.0b2 froze on a video memory question about a second GPU
  node (Town to City, Life is Strange, FATAL FURY).
- **D3DMetal video crash fix** (`55-d3dmetal-notifier.conf`,
  `d3dmetal-notifier.dylib`): the `ID3DDestructionNotifier` older D3DMetal
  lacked, where some games crashed playing a video.
- **Red Dead Online fix** (`60-red-dead-online.conf`, `tcp-noopt.dylib`), on
  Red Dead Redemption 2 and Red Dead Online's pages only: `TCP_NOOPT` on the
  game's sockets. Red Dead Redemption 2's fix switches it on for the game.

One more is MacGameFix's own:

- **DualSense controllers** (`mgf-controls.conf`, `mgf-controls.dylib`, Preview
  41303's Rosetta and FEX tools): the DualSense in a game whose runner keeps CodeWeavers' own
  `winebus.so` and `winecoreaudio.so`. The library takes those two files' calls
  to macOS and does what the Wine modules do inside their own: the Bluetooth
  pad as a wired one, haptics, XInput, trigger effects and DualShock 4 mode,
  by the game's settings in Game Feel. Where the two files are MacGameFix's
  own it leaves them alone. The Windows side is done from the library too, on
  CodeWeavers' own files: what the Wine modules change in `setupapi.dll`,
  `winebus.sys`, `mmdevapi.dll`, `xaudio2_9.dll`, `hidclass.sys` and the
  `xinput` DLLs is done in memory in the game's processes
  (`fixes/controls/mgf-controls.c` lists each part). Five of the seven parts
  have a check that fails without them; the two for XInput (`hidclass.sys`,
  `xinput`) can only be checked with a pad in a game. None of the seven has
  been played yet with CodeWeavers' file in a runner. The macOS side was
  played on 2026-11-26 with Marvel's Spider-Man 2 (Bluetooth and a cable),
  Crysis 3 Remastered and Crash Bandicoot 4.
  On the FEX tool NotProton loads a plugin's library into x64 programs only,
  and the pad's drivers run in `winedevice.exe`, which is arm64 there. So the
  row also brings a NotProton runner variant: `mgf-winedevice-fex.exe`
  (`fixes/controls/fex/`), Wine's `winedevice.exe` that first asks for
  NotProton's plugin loader. NotProton lays it over a copy of the runner for a
  game with the row on, on the FEX tool only; its own runner and its
  `ntdll.dll` stay as they are.
  Played that way on 2026-12-01: Crysis 3 Remastered over Bluetooth, control
  and vibration.

And one keeps what D3DMetal compiles:

- **Pipeline cache** (`mgf-pipeline-cache.conf`,
  `notproton-rosetta-pipeline-cache.dylib`, the Rosetta tools of NotProton's
  41303 and 41428 runners, and CrossOver Preview x86's (`notproton-preview*`,
  as the other Rosetta rows since PR 383; not tried there); since 2026-12-15):
  a game on D3DMetal compiles its shaders again at every start once Metal's
  own cache, a file of about 1.1 GB, is full. The library keeps the GPU code of the classic pipelines D3DMetal
  compiles in a cache of its own, up to 10 GB a game and 20 GB for every game
  together, the least recently used game's going first; Metal 4's pipelines
  are left to Metal (`fixes/pbz-pipeline-cache/ORIGIN.md`). A game not on
  D3DMetal (DXVK, wined3d, DXMT) gets nothing from it, nor one on a D3DMetal
  the cache does not know (D3DMetal 3, CrossOver 26's tool: not offered
  there), nor one on the FEX tools, where D3DMetal is in another process. Any
  game can have it: the row is on every game's page, off until it is switched
  on. MacGameFix switches it on once, as for the other plugins' games
  (`fixes/notproton-rows.json`), for the three it was measured with on
  2026-12-15 on the 41428 runner's Rosetta side, with PR 393's build in
  classic-only mode (not this plugin's build, which has not been played
  yet): Phantom Blade Zero (26,689 pipelines kept, the second start compiled
  none and loaded in about 2 minutes instead of 5), EA SPORTS FC 27 (2,090
  kept, the second start compiled none) and Forza Horizon 6 (593 kept,
  25 MB: it compiles mostly through Metal 4). Those three games' fixes ask
  MacGameFix for the plugin on NotProton's Rosetta side
  (`notproton-plugins.wanted`, written by `np_plugin_want` in
  `fixes/notproton-plugins.sh`): the app takes the plugin up as installed at
  its next look with Steam and NotProton closed, once a game, so a plugin the
  player removed is not put back by a later install of the fix. An app before
  2.1.1 does not read the ask; the plugins catalog that carries the plugin
  asks for 2.1.1. It is the only row for the library: no game's fix writes a
  row for it. Phantom Blade Zero's fix, which until 2026-12-15 wrote a row of
  its own for it (**Rosetta pipeline cache**, `NOTPROTON_ROSETTA_PIPELINE_CACHE`)
  and switched it on, keeps that row and switch, and the cache working, until
  the app's note lists the plugin; the fix then reads half, and its next
  install with Steam closed takes them out, after which the app writes the
  plugin's row (the hand-over, `install-pbz-fix.sh`). A plugin file that loads
  the same library under another row (one written by hand, or that
  descriptor while it is still there) keeps the plugin out, shown as another
  plugin file's, and a row of the plugin's written before that file came is
  taken out until the file goes, so the game's page never has two switches
  for it. Past a play script of MacGameFix's before `%command%` (FC 27's
  Live Editor fix, F1 25's) the app switches the row on in front of it
  (`RowsByGame.ourWrapper`).

**A catalog of their own.** The plugins travel in a third signed catalog,
beside the game fixes' and the Wine modules' (`plugins.zip`, `plugins.json`,
`plugins.json.sig` in a release; `CatalogKind.plugins`). It holds what each
row says, as data (`fixes/notproton-plugins.json`), and every file a row
brings: the libraries, the decoders, the controls' `winedevice.exe`, the
audio row's two `winecoreaudio.so` and the table of the controls' checks. So a changed row, a rebuilt library or a new
plugin reaches an installed MacGameFix with no new app and without the game
fixes changing. It follows the fixes' update settings: taken on its own, or
shown as waiting where updates are asked first. A release without it reads as
up to date, and the app goes on with the plugins it carries. What the app
does with a row by its id (the controls' tools, what makes a row unworkable)
is still code, so a plugin that needs new behaviour needs a new app, and
`schema` in the definitions keeps an older app from reading a layout it does
not know. The libraries stay in the fixes catalog as well, for a MacGameFix
from before this catalog (2.0.1 and earlier).

**Each plugin has its own version.** `version` in its definition, `1.0.0` for
all of them on 2026-12-08, and `changes`, a sentence for whoever plays on what
the version brings. The window shows the version beside the plugin, and
*Update available: 1.0.0 → 1.1.0* with that sentence when a newer one waits;
the note of what is installed records the version that went in.
`tools/plugin-versions.py --check`, which the build runs, compares each
definition and its files with `fixes/notproton-plugins.versions.json` and
stops where a plugin changed and its version did not rise;
`tools/plugin-versions.py --record` writes the record once the version is
raised.

**What each build is made for.** A plugin is a build against one NotProton
and one CrossOver, and it can stop fitting a later one. `worksWith` in a
definition says it: `notproton`, a range of versions (`from`, `to`), and
`crossover`, the builds the row's bytes or libraries were made and checked
on. The window shows it under the plugin (*NotProton 1.3.0 and later;
CrossOver 26.3 and 27.0.0.41303*). Without a range a build is for the first
NotProton of the versions table and every later one; `to` is written only
when a later NotProton is known to break that build. The definitions may hold
several builds of one id, each with its range, and the app takes the newest
one made for the NotProton installed. Where none is, the plugin reads *not
offered* with the versions it is made for, nothing new is put in, and what
is already in NotProton stays as it is. The CrossOver list is what was
checked, shown and not enforced; the controls say theirs from the checks'
table (below).

The libraries are built and signed in `fixes/`
(`fixes/build-plugins.sh`, `tools/sign-payload.sh`), and
`fixes/check-builds.sh` builds them again
and compares their code, so a source changed without them does not pass. They
need NotProton's plugin host, which NotProton has from 1.3.0. So do the rows
that patch Wine in memory, Unreal, Videos that repeat and Utawarerumono: without the host
NotProton skips every patch, and the row would be on and do nothing. Those
three also need a NotProton that reads `patch`. Where one cannot
work its row is taken out again. A row another plugin file already declares is
left alone, with its library, so a NotProton that ships the same plugins keeps
its own.

A new NotProton can change what the plugins lean on, and then one stops
working until MacGameFix is updated. So the fixes catalog names the NotProton
versions (`fixes/notproton-versions.json`, `app/NotProtonVersion.swift`): the
first one the plugins are for, the last one tested, and a sentence for a
version known to break something. The first version is a minimum, 1.3.1
since MacGameFix 2.1.0, whose plugins need it (it names up to 128 games in a
row where 1.3.0 named 16, and it brings the runner for CrossOver Preview
41428): under the plugins the window says that the installed NotProton is one
the plugins are for, "NotProton 1.3.2: these plugins are for NotProton 1.3.1
and later.", for that version and every later one, and says nothing of a later
one being untested (until 2.0.3 it called it newer than the last tested, in
orange). A plugin, or a game's rows, are not put into an older NotProton, and
the install says which version is needed (the app, and `np_too_old` in
`fixes/notproton-plugins.sh`, which reads the same table); what such a
NotProton already has is still kept up, so an update of MacGameFix takes
nothing from a game that works. A version known to break something gets its
sentence instead. The last version tested stays in the table for MacGameFix
2.0.3 and earlier, which read it. Being in the catalog, all of it is changed
without a new app.

The row is switched on game by game. Game Feel does it from the game's own
sheet, **DualSense controllers in this game**: Turn On writes the row's
variable into the game's launch options in Steam, with Steam closed, and keeps
what each account had so that Turn Off gives it back
(`fixes/steam-launch-options.pl`, as a game's fix switches its rows on). A row
switched on in Steam's own page reads On and is switched off there. So does
one that stands in front of another program in the game's launch options:
Game Feel reads the row there, and does not write past a program. Since
2026-12-15 the play scripts of MacGameFix's own fixes are the exception, F1 25's
(`swofty/f125-swofty-play.sh`) and EA SPORTS FC 27's
(`fc27-live-editor/fc27-le-play.sh`) in MacGameFix's folder: a row goes in
front of the script, which stays right before `%command%`, and turning the row
off gives the options back with the script in them
(`steam-launch-options.pl --keep`). Only that game's own script counts, at
that path and in the double quotes its installer writes; any other program is
refused. Options that are arguments alone, such as `--launcher-skip`, are not a
program: Steam puts them after the game's command, so the row goes in as
`NAME=1 %command% --launcher-skip`, and turning it off gives the
line back. A game such a script was refused for before 2026-12-15 is tried once
more. With a catalog of fixes whose writer does not know `--keep`, from before
that day, the two games' rows wait for a newer catalog. The variables before the script reach it and the game, since the script
hands its own environment on. It is offered for a Steam game on one of the
tools the row is for, with the plugin installed. MacGameFix also switches the row on by itself, once, for every
Steam game that runs on a tool the row is for (`app/RowsByGame.swift`), while
Steam is closed: the pad's settings are every game's unless a game has its
own, and on a runner that keeps CodeWeavers' files they reach a game only
through the row. The two write through one journal and one record, so a row
turned off in Game Feel is not switched on again, and neither switches a row
on for a game that runs on a tool the row is not for. Removing the plugin
gives every game its launch options back.

Installing a plugin is not activating it (the user, 2026-12-20, after
NotProton's author found the Audio at any output rate row and others written
into his games' launch options without asking). Each plugin whose row
MacGameFix puts into games, every game's and the catalog's, has an
**Activate** beside its Remove in Improvements › NotProton plugins
(`AutoSettings.activePlugins`, `RowsByGame.active`): pressed, its row goes into
the games it is for, and into the ones Steam installs later; **Deactivate**
gives each of them its launch options back through its journal, with Steam
closed. One plugin at a time: there is no Activate All, since not every row is
wanted in every game. A plugin just installed says it is in no game yet.
Removing a plugin deactivates it. Before anyone pressed either, a plugin whose
row an earlier MacGameFix switched on counts as activated, so what is there
stays. A game's fix still switches its own rows on, laid down ahead or
installed by the agent for a game Steam installs, since the fix does nothing
without them; so does Game Feel for a game set up there, and its switch, which
Deactivate leaves alone (`notproton-rows.by-hand`).

After an install or a removal that went through, Improvements shows one line
under the plugins list: "Installed. What was done is in Settings › Log." (or
"Removed. …"). The list's states and versions already say how it went (the
user, 2026-12-15: what was done belongs in the Log). What the person has to act
on stays under the list: a refusal (Steam or NotProton open, a NotProton too
old, a row MacGameFix did not write) as it is, and what failed (a launch option
not given back, a writer's error, a script's "error:" line with the line set in
under it, a row a script left out because the NotProton in Steam does not read
it, or "Engine fixes: its installer failed: <reason>" for a script that exited
with an error and said none), followed by "The rest is in Settings › Log." when
something else was said. A line not known to say that something was done counts
as failed, so a new error shows. A game whose launch options start with a
program stays under the list too, as one sentence: MacGameFix does not try that
game again, nothing else in the window says why the row is not on there (the
Games tab only lists the rows that are on), and the Log is gone once the app
quits, while the person can put the row's variable in those options by hand.
Nothing done is "Nothing to do." (`PluginsOutcome`). The notice above the tabs
shows the same lines, three at most: past three, the first two and "The rest is
in Improvements › NotProton plugins."

The Log's entry has what the install or the removal did to the games first, in
one sentence for each row and outcome, not a line for each game
(`RowsByGame.summary`, since 2026-12-15: with a row on 41 games the install
wrote 41 lines). The games are named where there are three or fewer and
counted where there are more, by the names in Steam's appmanifests or the
catalog's titles, never by an app id: "DualSense controllers: switched on for
41 games.", "Game fix: switched on ahead for 23 games.", "Not switched on for
F1 25 and EA SPORTS FC 27: their launch options start with a program.",
"Launch options given back for 41 games." A refusal and a launch option given
back are said once for every row, since both are the game's options. A launch
option not given back names its row, each game and the reason, after a
colon: "DualSense controllers: launch options not given back for F1 25: Steam's
settings changed meanwhile; try again with Steam closed." Then come the
plugins' own lines as they are, then a line for each game and row, so a report
still names every game. The agent's log and `--plugins-install`,
`--plugins-remove` and `--rows-by-game` keep a line for each game and row.
Since 2026-12-15 a script's error and the line set in under it are one line
there as well, and a script that exits with an error and says none ends with
"<label>: its installer failed: <its last line>" in place of that last line.

One brings decoders instead of a library of its own:

- **Video codecs** (`45-opus-vp9.conf`, `libgstopus.dylib`, `libgstvpx.dylib`
  and `libgstlibav.dylib` in the folder `mgf-gstreamer`, the Preview tools):
  CrossOver's GStreamer has no Opus and no VP8 decoder, so a video that uses
  them does not play. The row points GStreamer (`GST_PLUGIN_PATH`) at a folder
  with GStreamer's own two plugins for them, libopus and libvpx inside, which
  `fixes/build-gst-codecs.sh` builds from published sources. The row and the
  two games it names are NotProton's creator's, made with his own build of the
  plugins; his was for those two games alone, and ours is in every game's
  options, off until you turn it on, with the two named as the games it is
  known to help. MacGameFix switches it on for every Steam game on a Preview
  tool, the way the DualSense controllers row is (once, with Steam closed; a
  game you switch it off for stays off), as CXPatcher and MacGameVideoFix put
  their codecs in for every game: it only adds decoders CrossOver lacks, and
  for VP9, which both have, CrossOver's VideoToolbox decoder still ranks first.
  The game fixes that carry MacGameFix's own ASF reader leave it out where the
  row is on for the game. Ours decode VP8, VP9 and Opus in the Preview 41303 runner's
  GStreamer on both architectures (`fixes/gst-codecs/check.sh`, 2026-12-06);
  no game has been played with them here. Since 2026-12-07 the row also brings
  `libgstlibav.dylib`, GStreamer's FFmpeg plugin with an LGPL FFmpeg that has
  only the Windows Media decoders (VC-1, WMV, WMA), which CrossOver's GStreamer
  has none of; it decodes WMV 7, 8 and 9 with WMA 1 and 2 in the same runner,
  NINJA GAIDEN 3's own videos among them. The games with Windows Media videos
  are being played with it one at a time, without MacGameFix's own reader:
  NieR Replicant's first video opened through Media Foundation with the row on
  (2026-12-07), with no reader asked. RESIDENT EVIL 2 and 3 and Devil May Cry 5
  played their VC-1 videos with the row on and the Game fix row off the same
  day: their fix was only a decoder for those videos, so where the row is on for
  them MacGameFix calls it not needed and takes it out (it stays for CrossOver
  and NotProton's CrossOver 26 tool, whose GStreamer the row cannot reach).
  The same way serves any other
  decoder CrossOver leaves out: `fixes/gst-codecs/README.md` says what has to
  match and how to add one, and `fixes/gst-codecs-LICENCES.md` holds the
  sources, hashes and licences.

One brings a runner variant and nothing else:

- **Audio at any output rate** (`mgf-audio-rate.conf`, in MacGameFix / Game
  fixes, the 41428 tools: `notproton-fex-rosetta-41428`, `notproton-fex-41428`
  and `notproton-preview-41428`): from CrossOver Preview 20261006 on,
  CodeWeavers' `winecoreaudio.so` writes the output's buffer size counted at
  the game's rate, so at an output that does not run at 48 kHz each new audio
  stream gets a longer period and two streams of one game run at different
  periods. Horizon Forbidden West and Days Gone crackle (issue 359; engine
  patch `0045`, `engine/README.md`). NotProton's 41428 runner keeps
  CodeWeavers' file, and the Wine modules' own `winecoreaudio.so` carries the
  controls' patches as well, which reach a game only with the DualSense
  controllers row. So the row brings a NotProton runner variant,
  `mgf-audio-rate` (variant slot "Audio driver"): a `winecoreaudio.so` with
  `0045` alone on CodeWeavers' sources for each side,
  `mgf-winecoreaudio-41428-x86_64.so` and `mgf-winecoreaudio-41428-aarch64.so`
  (`VARIANT=audio-rate engine/build.sh`), laid into
  `~/Library/Application Support/MacGameFix/audio-rate/<side>-unix/`. Its
  descriptor names builds `27.0.0.41428` and `27.0.0.41428-fex` alone, so the
  26.3 runner and older Previews never get it. From 2026-12-24 a second variant,
  `mgf-audio-rate-41531`, carries the same files built for CrossOver Preview
  41531 (`mgf-winecoreaudio-41531-*.so`, into `.../MacGameFix/audio-rate-41531/`)
  and names builds `27.0.0.41531` and `27.0.0.41531-fex`; the row names both
  variants, and NotProton lays the one whose builds name the game's runner. NotProton lays each file where
  the runner has its folder, over a copy of the runner for a game with the row
  on: an APFS clone, so the copy costs little more than the file it replaces.
  NotProton makes one copy for each set of variants a game has on. With the
  DualSense controllers row on, the games of the FEX tool also have the
  controls' `winedevice.exe` (`mgf-controls-fex`) and get one copy with both,
  and the games of the Rosetta tool, where that variant has no side, get
  another with this one alone; F1 25's Swofty Launcher window makes a third.
  The variants replace different files and their slots differ, so NotProton
  takes them together. The first start of a game on such a copy runs
  `wine.inf` again in its prefix, as any change of variant does, and a new
  prefix starts from a template of its own for that copy (about 420 MB, once
  for each Steam library and tool). A copy and a template nothing uses any
  more stay until NotProton takes the runner's build out. A copy is made once
  from the runner, so a file put into the runner later is not in it: the
  carriers Forza Horizon 5's and 6's fixes put into the runner when they go
  into the prefix (`apd12`, `ws2_o`) go into each copy too, and come out with
  the runner's (`fixes/np-runner-copies.sh`). The files export and import what
  CodeWeavers' do and keep their Unix call table, and they have none of the
  controls' patches, so with both rows on the controls library still takes
  their CoreAudio calls (`engine/tests/audio-rate-variant/run.sh`). The row
  brings no library and no patch, so it needs no plugin host; a NotProton
  that reads no variants does not get it. Activated, MacGameFix switches it on for
  every Steam game on a tool the row is for (`app/RowsByGame.swift`), once,
  with Steam closed, the user's decision of 2026-12-15: nobody can say which game
  opens two streams, and with an output and streams at 48 kHz both files give
  the same periods. Removing the plugin takes out the row, the variant's
  descriptor and its files, and gives every game its launch options back; a
  copy NotProton made stays until NotProton clears it. Not played with yet.

One patches Wine's video sound, for any game that needs it:

- **Videos that repeat** (`mgf-aac-loop.conf`, on every game's page, off until
  it is switched on; Previews 41428 and 41531, Rosetta and FEX tools): some
  videos that play in a loop freeze after a few turns. Each time a video
  starts over, Unreal Engine's player sends its decoders a flush
  (`MFT_MESSAGE_COMMAND_FLUSH`), and Wine's AAC decoder ignores it. A piece of
  sound from one turn then comes out in a later one, and the player stops the
  video. The row patches `winegstreamer.dll` in memory so that a flush makes a
  new decoder. A small program that repeats a sound clip had 3 of 4 turns
  wrong without the row and 20 of 20 right with it, on the four tools it names,
  also together with **Unreal video fix**. The reporter of issue 446 played
  PUKEY GODDESS SHOT TRICK with both rows on Preview 41428's FEX tool, and its
  videos went on past ten turns. No game was played on the Rosetta tools or on
  41531. CrossOver 26.3 is left out: there the H.264 decoder stops at
  a loop as well, which this row does not change.

One patches Wine for three games alone:

- **Utawarerumono** (`mgf-utawarerumono.conf`, on the pages of Utawarerumono:
  Mask of Deception, Mask of Truth and Prelude to the Fallen only): the three
  games are 32-bit, and at start they ask Wine's default IME window for the
  position of its status window (`WM_IME_CONTROL`, `IMC_GETSTATUSWINDOWPOS`).
  They stop with their own "SendMessage() error." unless the answer is 0, and
  since CrossOver 25 Wine's builtin IME answers 1 to every `WM_IME_CONTROL`
  (`ime_ui_window_proc` in `dlls/imm32/ime.c`). The row patches the i386
  `imm32.dll` in memory, one instruction, so that the answer is 0. That is 0
  for every `WM_IME_CONTROL`, not only for the one the games ask; it is why
  the row is for these three games and no other. The patch is found once in
  Preview 41428's and 41303's `imm32.dll`. Cuteshy found the cause and made
  the row (issue 363), and started all three games with it on the
  reporter's runner for CrossOver Preview 41428. On 2026-12-16 Cuteshy
  reported all three working with MacGameFix 2.1.0's row (PR 387); they were
  not run here (`docs/improvements/games.json`).
  NotProton applies a patch only where its plugin host is installed, and this
  one only where it reads a patch's architecture (1.3.0 and later). Where
  either is missing, the row is not offered.

One answers a system call for one game:

- **Marvel's Midnight Suns** (`mgf-midnight-suns.conf`, `mgf-linux-uname.dylib`,
  on that game's page only): the game makes Linux's `uname` system call at
  start, from code it writes itself. CrossOver's Intel side answers it for
  Borderlands 4 and PGA TOUR 2K25 alone, and its ARM64 side for no game. The
  library answers it on both. `engine/tests/linux-uname/run.sh` checks it. The
  game also needs the Engine fixes row: with this row alone it stayed on its
  loading screen, with both it reached the game (Intel side, CrossOver Preview
  41531, 2026-12-28). On the ARM64 tool the game needs
  `CX_X86_EMULATOR=crossarch`: with FEX it stops before its window opens
  (CrossOver Preview 41531, 2026-12-24). With crossarch and this row it reached
  the game, where Engine fixes armed nothing (2026-12-28). NotProton's creator
  wrote the row and the library.

And one is for every game:

- **Engine fixes** (`mgf-shared.conf`, `mgf-engine.dylib`, the Rosetta tools):
  each game gets its own fixes from the library, and a game no fix knows gets
  Rosetta's CPU as its copy protection expects it, which a game with Denuvo
  needs to start. It used to arrive only with the fix of one of five games.
  The games' installers write the same row into the same file, so here the
  app runs the catalog's `fixes/notproton-every-game.sh` rather than write it
  itself.

And one is the place every NotProton game's fix is installed from:

- **Game fixes** (`mgf-game-fixes/<app id>/`, `mgf-<app id>.uses`, the Game
  fix rows in `mgf-shared.conf`, and for NINJA GAIDEN 3, Phantom Blade Zero
  and Forza Horizon 5 a row of their own in `mgf-<app id>.conf`): the fix of
  every game in `fixes/game-fixes-ahead.txt` goes into NotProton's plugins
  folder before Steam has the game, so a game installed or bought later finds
  its fix there. NotProton's author suggested it on 2026-12-08. The catalog's
  `fixes/notproton-game-fixes-ahead.sh` runs each game's own installer ahead
  of the game (`MGVF_FIX_AHEAD=1`, `game-fix-row.sh`), so what goes in is what
  that installer writes for the game, and once Steam has the game its own
  install reads the fix as in place. Nothing goes into a prefix or into
  Steam's launch options before then: NotProton applies a row only with its
  variable in the game's launch options (a row's `default` is only what the
  game's page shows), so the app switches the game's rows on with Steam
  closed, whether Steam has the game or not (`RowsByGame`, the "ahead"
  source; until 2026-12-14 the first time it found the game in a Steam
  library). A game Steam's settings have no entry for gets one holding only
  its launch options (`steam-launch-options.pl --create`), on the tool Steam
  gives a game it has no mapping for; so does a game Steam installed and has
  not started yet, which has no entry either (a test with the real Steam on
  2026-12-14 showed Steam keeps an entry made for a game never on the Mac). The rows are the Game fix row, a row the fix brings with it (Engine
  fixes for Rayman Legends Retold and Phantom Blade Zero, which do not start
  without it), or the game's own row (the DLLs of NINJA GAIDEN 3 and of
  Phantom Blade Zero, which NotProton copies into the prefix at each start,
  and Forza Horizon 5's Xbox Live sign in row), each only for a game on a
  NotProton tool its record names (from 2026-12-08; Engine fixes is for the
  Rosetta tools). Those switches are the app's, in its own journal: a game's
  restore leaves them in its launch options, where they do nothing once the
  rows are gone. Forza Horizon 5's fix also needs two WebView2 values in the
  prefix for the Xbox sign-in page; laid down ahead, its DLL writes them at
  the game's start where they are absent, and its installer's restore takes
  them out again (2026-12-08). Phantom Blade Zero's pipeline cache is not its
  fix's since 2026-12-15 but the Pipeline cache plugin's, switched on by the
  app from its table once Steam has the game (until then it went in ahead as
  its library and a descriptor of the fix's own, with a switch that waited for
  the prefix). Where the Engine
  fixes row does not show the game the CPU (any runner but NotProton's 41303
  tool on Rosetta with the plugin host), that install also puts the CPUID
  value for `PBZ.exe` into the prefix's registry. The Witcher 3's `bin/x64`
  link belongs to the game's folder, so a fix laid down ahead does not make
  it: once Steam has the game, its installer reads half until an install makes
  the link. For the games the app has found, installing Game fixes (or Install
  All) runs each game's own installer as well, and marks the game Keep, so the
  agent puts its fix back after a Steam update; removing Game fixes takes
  those fixes out and stops keeping them.
  Games lists the NotProton games and their state but has no Install for them, except the
  fixes installed only by hand (Ori's shaders, FC 27's Live Editor).
  The games that the table leaves out are installed this way too. NINJA
  GAIDEN 4 is in the table since 2026-12-08: its fix's DLL turns DirectStorage
  off in the game, so its row renames no file of the game's (beside the game,
  on CrossOver, `DirectStorage/dstoragecore.dll` is renamed as well). Left out
  of the table:
  RESIDENT EVIL 2, RESIDENT EVIL 3 and Devil May Cry 5, whose videos the Video
  codecs row plays where the Game fix row is offered, Marvel's Spider-Man 2
  (it rebuilds its shaders from the game's own executable) and Forza Horizon 6
  (it needs the game's prefix and launch options, made at its first start).
  Spider-Man 2's switch, its Game fix row, still goes in ahead
  (`fixes/game-switches-ahead.txt`, which `--list` names beside the games
  laid down).
  A game Steam installs later gets its fix from the menu-bar agent while Game
  fixes is installed: the agent installs the fix by the Game fix row and
  marks the game Keep. The user's rule of 2026-11-28, nothing into
  NotProton's folder or Steam's launch options while either is open, is
  narrowed on 2026-12-14: writing the launch options still needs Steam
  closed, since Steam writes them back when it quits, but a fix's files go in
  with Steam and NotProton open once its switches are there. So a game whose
  installer's `--status` says `switches: on` gets its fix at once, its files
  only (`MGVF_FILES_ONLY=1`; an installer that finds a switch missing after
  all refuses with status 75 and changes nothing), and a kept game Steam
  updates gets it back at once the same way. An installer says that line only
  where it opts in (`NP_FILES_WITH_STEAM_OPEN=1`): its install by the row lays
  files and nothing else that needs Steam closed. Forza Horizon 5's and 6's and
  Phantom Blade Zero's do not, and wait for Steam and NotProton to close. The
  switches go in ahead only for a game the agent would take up: not a fix
  still being tested while those are hidden, a game whose Keep was turned off,
  or one played in CrossOver. A game whose switches are not
  there yet (one a newer catalog brings) waits for Steam and NotProton to
  close, and the agent says once that the fix goes in when they close
  (Forza Horizon 5 and 6
  after their first start, as both installers look at the game's prefix;
  Forza Horizon 5's fix, laid down ahead, then reads installed once its DLL
  has written the sign-in values, and is kept with nothing run); it promises
  nothing where the row cannot load the fix. An install the agent starts
  having found both closed is told so (`MGVF_HOST_MUST_BE_CLOSED=1`): Steam
  opened since refuses it with status 75 before anything is written, and the
  game waits, where it would otherwise put the files in with the rows off; an
  install from the window or the command line still leaves the rows off with
  Steam open. Turning Keep
  off for a game stops that for that
  game, and Update All leaves it alone too. Installing Game fixes again (its
  own Install, or Install All while it is not installed) leaves that game out
  too (from 2.1.1; until then it took every game up again): it comes back when
  its Keep is turned on again, or with Install Now.
  Every game the Steam of macOS can see is a NotProton game, also in a
  library the Steam inside a CrossOver bottle lists too (the user,
  2026-12-08): Game fixes and the agent take it up, and a fix an earlier
  MacGameFix put beside it is installed again by the Game fix row, which takes
  it from beside the game, since under NotProton the plugin is the one way.
  Not for a game whose Keep was turned off: its fix stays where it is until
  Keep is turned on again (Games' *Goes into* says what moves it). Where the
  row cannot load the fix, it stays beside the game and the agent says why
  once. A fix with no plugin form yet (Need for Speed Unbound's) still goes
  beside the game, its one way.
  A game in such a library whose fix goes beside the game can be moved to
  CrossOver instead, game by game (Play in CrossOver Instead, in Games): it
  leaves Game fixes and the agent, and Install Selected in the CrossOver tab puts its
  fix beside the game and takes the plugin out (see
  [NotProton or CrossOver](app.md#notproton-or-crossover-where-a-game-is-played)).

**Installing them.** NotProton plugins is the first section of Improvements,
and its first line says how the plugins stand beside one button: **Install
All** while one is not installed, **Update All** when only updates wait, and
none when all is as it should be. While none of them is in NotProton, a notice
above the tabs says so from any tab, with the same **Install All**; **Not Now**
sends the notice away for good. An install wants Steam
and NotProton closed: Steam reads the plugins folder each time a game's page
opens, and NotProton's app lists it and deletes from it. With either open the
install says which and changes nothing. From then on the menu bar item and the
window keep what was installed current on their own, with Steam open or not: a
row that changed, a library a newer plugins catalog carries. A plugin deleted in
NotProton's Plugins page stays out until it is installed again; until
2026-11-28 every pass wrote whatever was missing, so it came back.

Each plugin has its own button too: **Install** puts in that one alone, and
**Remove** takes it out, its row and its library, and it stays out. Both want
Steam and NotProton closed. A game that had the row switched on keeps the
variable in its launch options, which then names no row. Engine fixes removed
while a game's fix uses it stays for that game, and the removal says so. `--plugins-report` ends with the plugins catalog in use, each plugin's version and what it is made for, what the button says and the count of rows in
NotProton's folder, everyone's, of the most NotProton reads: 512 from 1.3.0,
32 before. `--plugins-install [<id>]` and `--plugins-remove <id>` do the
same from the command line. On a Mac
that had them before that, the ones already there count as installed. The tab
shows how each one stands: in place, update available, not installed, or why it
is not offered.

**As packages, for someone without MacGameFix.** Not published yet. A plugin
that is MacGameFix's alone can also be handed over as a zip: **DualSense
controllers**, **Shaders kept whole** and **Engine fixes**. The four NotProton's
creator took into NotProton are his to publish, and the rows made for each Mac
or brought by a game's fix stay with the app. A package is flat, the files as
they lie in NotProton's plugins folder (the `.conf` and the library it
requires), so unzipped there it is installed, and NotProton's Delete takes the
row and its library together. Its `.conf` starts with a line that says what it
is and which catalog of fixes it was cut from:
`# MacGameFix plugin package: DualSense controllers, fixes catalog <number>`.

The app writes a package itself, as it installs the plugin, so no second copy
of a row's text exists: `--plugin-packages` lists them and
`--plugin-package <id> <folder>` writes one into an empty folder (Engine fixes
by its own installer, run against an empty NotProton folder). A package
carries every field, `needed_for` and `improves` among them, whatever the
NotProton on the Mac it is made on reads: it is for a NotProton that can load
its library. A Mac that gets MacGameFix later finds the same files under the
same names and takes them for its own; a second file with the same id would
make NotProton refuse both.

`app/package-plugins.sh [--notarize] [<app>] [<folder>]` makes the zips,
`notproton-plugin-<name>.zip` with a `.sha256` each, into `app/dist/plugins`.
It runs the app with a home of its own, so the files come from the catalog the
app was built with; checks that every library a `.conf` requires is in the
package and that every Mach-O is signed as MacGameFix signs what it ships;
zips each flat and unpacks it again to compare. With `--notarize` each zip is
sent to Apple with the credentials `app/notarize.sh` uses and has to be
accepted; a zip cannot carry a ticket, so macOS asks Apple about the library
the first time it loads one that came from the Internet. Without it nothing
is sent. The zips reach the folder only when every package passed.

Why not yet: the released NotProton (1.2.8) has no plugin host and loads none
of these libraries, and how its app will take a plugin is not decided
(NotProton issue 323; today it says to put the `.conf` in the plugins folder).
The files inside will not change with that; the zip around them may. Not
measured either: whether a signed library that is not notarised loads once it
carries the quarantine a browser download gives it.

**Offered on the game's page.** NotProton's plugin branch reads two more fields
in a row, `needed_for` and `improves`, each a Steam app and one sentence. While
such a row is off for that game, the game's Compatibility page shows a box,
**Fixes for This Game**, that lists it with the sentence: **Apply** switches it
on, with the rows it depends on, and **Dismiss** stops offering it. So a row
MacGameFix keeps for a game no longer has to be found in the list, or typed
into the launch options. `needed_for` is for a row the game does not start or
crashes without, `improves` for the rest. MacGameFix writes the lines where
this repository names the game by its Steam app:

| Row | Game | Field | The sentence |
| --- | --- | --- | --- |
| Xbox sign-in window | Forza Horizon 5 | `needed_for` | The Xbox sign-in page closes the game. |
| Engine fixes | F1 25 | `needed_for` | The game crashes about a minute after it starts. |
| Engine fixes | EA SPORTS FC 27 | `needed_for` | The game stops at start with a setup error. |
| Engine fixes | Phantom Blade Zero | `needed_for` | The game never opens a window. |
| Engine fixes | Persona 4 Golden | `needed_for` | The game crashes about 12 seconds after it starts. |
| Engine fixes | STAR WARS: Galactic Racer | `needed_for` | The game closes before its first frame. |
| Engine fixes | Rayman Origins Enhanced Edition | `needed_for` | The game closes a few seconds after it starts. |
| Engine fixes | Rayman Legends Retold | `needed_for` | The game does not start. |
| Engine fixes | Tales of Berseria | `needed_for` | The game closes right after it starts. |
| Engine fixes | Forza Horizon 6 | `improves` | Online sessions connect, and an idle timer thread stops using the processor. |
| Rosetta exception priority | Forza Horizon 6 | `improves` | Cuts the waits while Rosetta handles the game's exceptions. |
| Pipeline cache | Phantom Blade Zero | `improves` | About 40% of the game's shaders are compiled again at every start. |
| Ray tracing off | Phantom Blade Zero | `improves` | With DLSS on, the game no longer closes as a level loads. |
| Ray tracing off | Forza Horizon 6 | `improves` | With ray tracing turned on, the game no longer closes with FHE21 at every start. |
| NVIDIA driver version | EA SPORTS FC 27 | `improves` | The game stops asking for a driver update at every start. |
| Red Dead Online fix | Red Dead Redemption 2, Red Dead Online | `improves` | Red Dead Online connects to its servers. |
| Videos that repeat | PUKEY GODDESS SHOT TRICK | `improves` | Videos that play in a loop freeze after a few turns. |
| Utawarerumono | Utawarerumono: Mask of Deception, Mask of Truth, Prelude to the Fallen | `needed_for` | The game stops at start with a SendMessage() error. |

The other rows name no game. NotProton allows neither field on a row with a
type, which **Processors the game sees**, **Frame rate cap**, **Play opens**
and **Mod profile** have. **Start through the mod tool** is a way to start a
game, not a fix, and **Leave the fans to macOS** is for whichever game is too loud. The
**Unreal video**, **D3DMetal freeze** and **D3DMetal video crash** rows are for
games this repository names by title only, or does not name: no Steam app was
guessed for them. Engine fixes, Xbox sign-in window and the Rosetta exception
priority row are there only once a game's fix has put them in place. Pipeline
cache names only Phantom Blade Zero, whose start without it was measured (40%
of its pipelines compiled again at every start, 2026-11-20); EA SPORTS FC 27
and Forza Horizon 6 have it switched on without a sentence.

A NotProton from before the fields refuses a row that carries one, so the lines
are written only when every NotProton in Steam reads the field, which each
tool's run script says; otherwise the rows are written as before. The box
itself has not been looked at with these rows: that takes Steam open on a
game's Compatibility page.

**A row a game does not start the same without.** NotProton's plugin branch
gained a third field on 2026-11-29, `steam_client = wine`: the row starts the
game through a Windows Steam inside Wine, for a game that talks only to Valve's
own client, and macOS Steam leaves that game out of what it reports as played.
No row of MacGameFix carries it. The installers know it all the same, because
it is not a line a row can do without: where one NotProton in Steam does not
read the field, a row that carries it is left out whole, with its switch, and
the install names the row; where they all read it, the row is written as its
template has it. A package carries it always. Tried with made-up rows in the
installers' tests, not with a game: the NotProton on the Mac this was written
on is from before the field.

## Each game's compiled shaders, kept whole

A game compiles each shader the first time it draws with it, and Metal keeps the
result so that the next start does not compile it again. It keeps it under the
identifier of the app the game runs from, in one of four files
(`functions.data`, `functions1.data`, `functions2.data`, `functions3.data` in
`<user cache>/<bundle id>/com.apple.metal/<GPU and macOS>/`): a process takes
one that no other process holds, reads that one alone and adds to it. NotProton
starts each game from an app of its own (`com.notproton.launcher.<app id>`), and
Steam's launcher for the game runs from the same one, so two processes take a
file each, and which of them the game gets changes from one start to the next.
When it gets an empty one it compiles everything again. Metal makes a fifth file
(`functions4.data`), and more, when more processes use the app at once: Phantom
Blade Zero's had five on 2026-11-20, held by Wine's `explorer.exe`, Steam, the
game's launcher, the game and its crash handler, and the game had an empty one
while Steam held the full one. Every numbered file there is is copied over.
The copy is made on the agent's next look, within two minutes of the game
closing: a game started again sooner may still be handed an empty file.

Measured on 2026-11-18 with Ori and the Blind Forest: Definitive Edition on a
MacBook Pro M4 Max, under NotProton (CrossOver Preview's Wine, D3DMetal 4). The
game draws with every shader it has before it shows its menu:

| Start | Compiled | Taken from the cache | Before the first frame |
| --- | --- | --- | --- |
| First, nothing kept yet | all of them | 0 | about three minutes |
| Second, as macOS left the files | 3,650 | 1 | about half a minute |
| Third, the fullest file copied over the other three | 0 | 3,510 | under a second |

With **Improvements › Shaders** on, which it is unless you turn it off,
MacGameFix's agent does that copy for every game NotProton runs, once the game
and its launcher are closed: Metal keeps a lock on the file a process took, and
nothing is copied while any of the four is held. A copy is an APFS clone and
takes no space of its own until a game writes to it. What only a smaller file
held is compiled once more the next time the game draws it. Nothing is compiled
by MacGameFix, and no game file is changed.

CrossOver's own games are left alone: every game in every bottle shares one
folder (`com.codeweavers.CrossOver.wineloader`), each of its four files holds a
different mix of games, and copying one over the others would throw away what
the others hold.

This does nothing for the first time a game draws something; that compilation
still happens once. A game that compiles as it goes, such as Ori and the Will of
the Wisps, gets the other half of it: places already seen stop hitching again.

## A mod installer in a game's prefix

A mod installer or a mod manager made for Windows has to run inside the game's
prefix, with the same Wine the game runs on, to put its files where the game
looks. In the Games tab, open the game's **⋯** menu, or right-click its row (in
the CrossOver tab, and in MacGameFix 2.1.0, select the game and open **Prefix**
under the table): **Run a Program in This Game's Prefix…** picks an exe, msi, bat or cmd file, starting in the game's folder, and runs it
with the game's own runner: the CrossOver build and FEX or Rosetta that the
game's Steam Play tool names, as NotProton's Prefixes › Run Program… does.
MacGameFix remembers the program for the game, so **Run <name> Again** starts
it next time in one click.

Quit the game first: nothing starts while the game, or anything else, runs in
its prefix, or while NotProton is setting the prefix up. What the program
printed is in `~/Library/Application Support/MacGameFix/prefix-runs/`. A mod
manager that starts the game itself starts it outside Steam, so the game then
runs without its launch options and NotProton's plugins; start the game from
Steam instead. CrossOver bottles are not offered: there, CrossOver's own Run
Command does this.

## Game Mode

macOS turns Game Mode on for a game in front, in full screen, whose app says it
is a game. NotProton does that for the games it runs, by itself: each runs from
an app of its own that says so, and `NOTPROTON_GAME_MODE=0` in a game's launch
options leaves that game out. MacGameFix has no switch for it.

Play in full screen: the green button, or Control-Command-F. Measured on
2026-10-19 and 20 with a DualSense Edge over Bluetooth:

- Game Mode doubles what the pad's Bluetooth link carries: 4.9 KB/s without it,
  9.5 KB/s with it, written back to back from a bench tool. The haptics need
  6.7 KB/s, and without Game Mode Spider-Man 2 (under NotProton) lost 27 % of them.
- With Game Mode on by itself, Spider-Man 2 and F1 23 in full screen lost none
  of their haptics.

Until 2026-11-28 MacGameFix had a switch, **Game Mode for CrossOver's games**,
for the games started from CrossOver's own bottles, which are in no app and so
never get Game Mode: it kept a small app that says it is a game for each
CrossOver it knew, and pointed each game's start at it. It is gone: NotProton
covers the games it runs, and the switch knew CrossOver 26.1, 26.3 and two
Previews, not the current one. A game started from a CrossOver bottle gets no
Game Mode; the same game in NotProton does. On a Mac where the switch was on,
what it left (the links in the temporary folder, the helper apps under
`Application Support/MacGameFix/GameMode`) is taken away by the agent's next
pass, or when the window next opens (`app/GameMode.swift`).

Game Feel's options are read when a bottle starts, so in CrossOver change them
before you open Steam there (engine/README.md, "The options").
