# Notes on the games

The list of games is in the [README](../README.md#the-games). These are the notes behind it: what was measured, and what a game needs beyond its fix.

## How the list is made, and what was measured

The list is not written by hand. The build takes every installer in `fixes/`
that declares a game-folder, a prefix or an app fix, and keeps the games for which the table
records no engine requirement, and either no codec or a CrossOver that ships
that codec as CodeWeavers distributes it.

**Measured, and what was not.** Every Windows game's fix here was measured on a CrossOver 26.3
that carried MacGameVideoFix's engine patches, which do not touch these fixes;
Spider-Man 2, God of War and Mortal Kombat 11 on CrossOver Preview 27 through NotProton;
NINJA GAIDEN 3 in a bottle of a patched CrossOver Preview 27 (27.0.0.40921), on 2026-08-28;
Wo Long on CrossOver Preview 27 (27.0.0.41303) through NotProton, D3DMetal 4.0b3, on 2026-12-01;
Nioh 3 on the same, with CrossOver 26.3.0.39832 through NotProton for comparison, on 2026-12-01.
For KINGDOM HEARTS Dream Drop Distance, that the fix needs
nothing of the engine is read off how it works, not established by a run on an
untouched CrossOver. Cyberpunk 2077's, which no Wine runs, has its own
measurements in its section.

**Game Porting Toolkit 4.0b3.** The app marks five titles as not needing their
fix from 4.0b3 on: the four below and Mortal Shell 2, which was also played
without its fix on 4.0b3, cutscenes included (2026-10-14). On 2026-10-13 and 14, with D3DMetal 4.0b3 and
every fix removed, CONTROL Resonant drew its windows correctly, RESONANCE
started and played, and both Life is Strange titles played without problems:
none of the four needs its fix there. (The Life is Strange freeze was never
reproduced on demand, even on 4.0b2, so for those two the sessions show that
nothing went wrong rather than a fault cured.) Spider-Man 2, The Witcher 3, Tormented Souls 2, TMNT and Wo Long still
needed theirs, Mortal Kombat 11's was made on 4.0b3, and God of War runs on DXMT, which the toolkit does not change. Every
fix stays, for anyone on 4.0b2 and earlier.

## Switching away from a game: play in Borderless

A Windows game in exclusive fullscreen can stop drawing when you switch away with Cmd-Tab
and come back: the window is there and the game keeps running, but the picture no longer
changes. In fullscreen the game owns the display and has to set up its output again on its
way back, and under Wine and D3DMetal that step can fail. In a borderless window (the game's
**Borderless** or **Windowed Fullscreen** display mode) it is an ordinary window the size of
the screen, and Cmd-Tab only moves the focus.

So set every game you play this way to Borderless when it offers one. Seen on F1 25 under
NotProton (CrossOver Preview 41303 on Rosetta, 2026-11-25): in Fullscreen it stopped drawing
after a Cmd-Tab, in Borderless it switched back and forth without a problem. Steam's overlay
was off for the game at the time, so which of the two made the difference was not separated.

## Nioh and Nioh 2 decode their own video

Their cutscenes are WMV3, which no CrossOver decodes. Nioh plays them through
DirectShow, and its fix gives the video the Windows Media reader Windows would
give it, with a WMV3 decoder of its own behind it. Nioh 2 plays them through
Media Foundation and uses the same reader as Persona 5 Strikers. Both must run
on **DXMT**: with a Steam Play tool, set `CX_GRAPHICS_BACKEND=dxmt %command%`.
Measured on 2026-10-14 on CrossOver Preview 27 through NotProton, with nothing
else installed: the videos play.

## Nioh 3 decodes its own video too

Its cutscenes are VP9. CrossOver Preview 27 decodes them through VideoToolbox
with magenta blocks in the bright areas, so its fix decodes them itself, with
the same reader, and asks for it before CrossOver's decoder. Measured on
2026-10-14 on CrossOver Preview 27 through NotProton: the picture is clean and
smooth.

Its videos are WebM, so like Wo Long it needs a CrossOver that opens one.
Measured on 2026-12-01 through NotProton, with the fix installed: on CrossOver
Preview 27 (27.0.0.41303, D3DMetal 4.0b3) the skill tree's demonstration videos
play, loop, and open and close as the cursor moves; on CrossOver 26.3.0.39832
(D3DMetal 3.0) the panel stays black and the game never opens the video at all,
so neither the bridge nor the reader is reached.

## NieR Replicant decodes its own video, and needs a prefix

Its video is WMV2 with WMA v2 audio, which no CrossOver decodes; its fix uses
the same reader as Persona 5 Strikers. Measured on 2026-10-14 on CrossOver
Preview 27 through NotProton, with nothing else installed: the intro plays
with its sound. Like KINGDOM HEARTS below, its fix also tells Wine, in the
game's prefix, to load the DLL beside it, so the app asks which prefix.

## KINGDOM HEARTS needs a prefix

Its fix adds a DLL beside the game and also tells Wine, in the registry of that
game's prefix, to load it. The app finds the prefix itself:

- for a Steam Play tool, `steamapps/compatdata/<appid>/pfx` beside the library;
- for CrossOver, a bottle whose Steam declares the library the game is in.

When both exist it lets you choose. A Steam Play prefix is edited only while
nothing runs in it, and the installer refuses otherwise. The CrossOver route is
the one measured with the game. The Steam Play route was tested on a prefix --
install, check, remove, and Wine reading the key back -- but not yet with
KINGDOM HEARTS itself running from one.

## NINJA GAIDEN 3: Razor's Edge goes into the prefix

It is the Master Collection's Direct3D 9 title, and under CrossOver's own DXVK
it does not start: it says "Insufficient VRAM", because that DXVK cannot create
a Vulkan device for it. Its fix puts four DLLs into the `system32` of the
game's prefix, d9vk for Direct3D 9 and winevideo's builds of `qasf`, `quartz`
and `winegstreamer` for its ASF movies, keeps the prefix's own copies aside, and
tells Wine to load them for this game's executable only. Every other game in
the same bottle or prefix is left as it was, and nothing goes into the game
folder.

Measured on 2026-08-28 in a CrossOver bottle: the game starts, runs at 60 fps
and its cutscenes play. The boot movie stops on its first frame; one click
skips it. A Steam Play prefix, as a NotProton runner keeps, is edited only while
nothing runs in it, as for the other prefix fixes. That route was tested on a
prefix (install, check, repair, remove) but not yet with the game running from
one.

A CrossOver update that updated the bottle was measured putting back Wine's
own copies of three of the four DLLs. The game then shows as needing repair,
and installing again puts them back; with "Keep it applied" on, the agent does
it.

## Phantom Blade Zero needs the Wine modules

Under Rosetta its Denuvo spins one core and never opens a window: it checks the
CPU for CLFLUSHOPT, CLWB and RDPID, which Rosetta does not have. The Wine modules'
`ntdll.so` (engine patches `0017`, `0018` and `0020`, see
[engine/README.md](../engine/README.md#rosettas-cpu-for-copy-protection)) shows them
to every process and emulates the two instructions. Modules from before `0020`
showed them only to a process that asked with `WINE_ROSETTA_CPUID7_OR`, so the fix
still asks for `PBZ.exe` alone, in the prefix's registry
(`AppDefaults\PBZ.exe\Environment`), where a game started by a Steam client that
was already running still finds it. It also loads Microsoft's Visual C++ runtime
before Wine's for it, which the game checks. Nothing goes into its folder, and no
launch option is needed.

Its menu video is H.264 played by Unreal's Electra, which takes NV12 frames and
nothing else. CrossOver's H.264 decoder does not offer NV12 on macOS (its CW HACK
26265) and says it is D3D aware, so the menu stays black. The fix puts
`msmpeg2vdec.dll` (built from `fixes/h264-software-decoder.c`) into the prefix's
`system32` and loads it for `PBZ.exe` alone: it serves the same decoder over
CrossOver's own and answers as winevideo's patch `0006` makes Wine answer, NV12
offered and no D3D awareness, so Electra decodes into system memory. The engine
is not changed, and the one file serves CrossOver 26.3 and Preview 27, whose
decoder code is the same there. CrossOver's file stays beside it as
`msmpeg2vdec.dll.mgvf-stock`.

Under NotProton, from 2026-12-08, the runtime and the decoder go in by a
NotProton row of the game's own instead (`NOTPROTON_MGF_PBZ_DLLS_4115450`, as
NINJA GAIDEN 3's; the app names this way for every NotProton game): the
decoder waits in NotProton's plugins folder
(`mgf-game-fixes/4115450/system32`), NotProton copies it into the prefix's
`system32` at each start and loads it and the Visual C++ runtime before
Wine's, and on NotProton's 41303 tool on Rosetta, with the plugin host, the
Engine fixes row shows the game the CPU, so nothing of the fix is in the
prefix's registry. Wherever the Engine fixes row does not show the game the
CPU (any other runner, the FEX side, or 41303 without the plugin host), the
row's way still writes the CPUID value for `PBZ.exe` into the prefix's
registry, and reads half until it is there. MacGameFix lays this row and Engine
fixes down before Steam has the game (`fixes/game-fixes-ahead.txt`), and
switches the rows on once the game is installed. The pipeline cache is the
Pipeline cache plugin's since 2026-12-15 (`docs/notproton.md`), which the fix
asks the app to install and switch on for the game; the cache row and switches
earlier installs put in stay until the app has the plugin, and an install
then takes them out. An install made the registry way, as the one played on
2026-11-25, reads installed and is left as it is while it does. Once it reads
half (a prefix update puts CrossOver's decoder back, or a catalog brings
another build of the Engine fixes library), the agent's repair, or an install
from the window, moves it to the row's way: the registry values go,
CrossOver's decoder is put back in `system32` and kept in the row's `stock`
folder for a removal. The row's way has not been played yet; until it has,
`install-pbz-fix.sh <prefix> install --folder` puts the registry way back.

TSR is the recommended upscaler: played on an M4 Max, it ran better than DLSS
(as felt in play, not measured). Either way one D3DMetal variable is needed.
With DLSS available (D3DMetal's default) PBZ turns on NVIDIA's opacity
micromaps, because D3DMetal's NVAPI says it supports them; D3DMetal then cannot
build them (`Unknown geometry type 2`) and the game closes as it loads a level,
whatever upscaler its menu has, TSR included. So:

- For TSR, turn DLSS off for the game (`D3DM_ENABLE_METALFX=0`) and choose TSR
  in its graphics settings.
- For DLSS, set `D3DM_SUPPORT_DXR=0`: with D3DMetal's ray tracing off the game
  does not ask for the micromaps, and DLSS works.

D3DMetal reads these from the macOS environment, which the prefix's registry
does not reach, so they go where the CrossOver that runs the game takes
variables:

- NotProton (a Steam Play prefix): the game's launch options in Steam,
  `D3DM_ENABLE_METALFX=0 %command%` for TSR, or `D3DM_SUPPORT_DXR=0 %command%`
  for DLSS.
- A CrossOver bottle: for TSR, CrossOver's own DLSS switch in the bottle's
  settings, off (it is `D3DM_ENABLE_METALFX`). For DLSS, the bottle's
  `cxbottle.conf`, under `[EnvironmentVariables]`, as
  `"D3DM_SUPPORT_DXR" = "0"`, with CrossOver closed. The Windows Steam inside a
  bottle does not read `VAR=value %command%` launch options, and every game of
  the bottle gets the variable, so a bottle of its own keeps ray tracing for the
  others.

In a CrossOver Preview 27 bottle, everything but DLSS's variable is in the
bottle's settings:

1. Turn the Wine modules on for CrossOver Preview in MacGameFix, and install
   this fix for the bottle.
2. In the bottle's settings: graphics D3DMetal, AVX on (every run played had it
   on), MSync on.
3. For TSR (recommended): turn DLSS off there, and choose TSR in the game.
4. For DLSS: leave DLSS on, quit CrossOver, add `"D3DM_SUPPORT_DXR" = "0"`
   under `[EnvironmentVariables]` in the bottle's `cxbottle.conf`, and open
   CrossOver again.

NotProton's pipeline cache (the Pipeline cache plugin, `NOTPROTON_MGF_PIPELINE_CACHE`;
`NOTPROTON_ROSETTA_PIPELINE_CACHE` before 2026-12-15), on in every run played, does not exist in a bottle. These steps have not been played yet.

It needs the Wine modules on for the CrossOver that runs it (CrossOver's own
`ntdll.so` ignores the value), the Intel side, and D3DMetal 4: CrossOver Preview
27 carries it, 26.3 carries 3.0, so PBZ is for Preview 27. Played on 2026-11-01
on Preview 41073's NotProton runner, first with the values as launch options for
32 minutes, then through this installer with CrossOver's own winegstreamer: the
menu video played from our decoder, the pad vibrated, and with
`D3DM_SUPPORT_DXR=0` a level loaded with DLSS on. The decoder DLL was measured
with a probe on all four CrossOvers: NV12 offered and the clip decoded (30 of 30
frames, 29 on the 26.3 runner), where CrossOver's own offers no NV12. In a
CrossOver bottle the game has not been played.

On NotProton's 41303 runner on Rosetta, where NotProton loads a Windows DLL
from a row, the fix has one more part: `rawinput-fix.dll`, loaded by the Game
fix row (`NOTPROTON_MGF_GAME_FIX=1`) through the line
`PBZ.exe|mgf-rawinput-fix.dll|user32.dll:GetRawInputDeviceList` of
`plugins/mgf-game-fixes/4115450/fix.txt`. It goes in by either way, the
registry way or the game's own row, and with the rest of the fix ahead of the
game, into that same folder. The game asks `GetRawInputDeviceList` twice every
0.25 s from its game thread, and Wine 11.21 scans every raw input device again
inside a call made more than 2,000 ms after the last scan. The DLL passes the
game's calls on unchanged and makes the same size query from a thread of its
own every 2 ms, so the scan falls there; it rests 1,850 ms after a slow call
and stops 3 s after the game's last.

Measured on 2026-12-10: without it 588 of 10,066 calls took 1 ms or longer in
1,357 s (26 a minute, the longest 24.3 ms). With it, three runs, each played
with a controller (on Bluetooth and on a USB cable): 38 of 26,924 in 3,632 s
(0.6 a minute, the longest 16.6 ms), 8 of 3,724 in 537 s (0.9, the longest 5.8
ms) and 34 of 10,928 in 1,497 s (1.4, the longest 30.2 ms). A call of the game
that begins while the DLL's thread is in a scan waits for it: 24 of the 38 and
27 of the 34 began that way. The DLL moves the scan to its own thread and does
not make it cheaper: in the third run Wine's server was slow for another reason
from the tenth minute to the exit, at its worst for about ten minutes, in which
the thread's scans took 10 to 30 ms on average in each minute (4 to 6 ms
before, 10 to 15 ms in the six minutes after; 12.6 ms over the whole run,
against 5.2 ms in the first). That slowing rose with the DLL loaded, had only
partly eased when the game was quit, and was seen once the same day without it.
The game closed normally each time: the DLL's log of the first and third run
ends with its exit line, and the counting DLL's log has the second run's exit
(the DLL's log of that run was overwritten by the third). Those runs had a
counting DLL in front of it and the files put in by hand; as the installer lays
it down it has not been run in the game. Not measured: whether the frames as a
whole are steadier.

Reasoned and not seen: a hang at exit if the exit catches the DLL's thread
inside Wine's lock on its raw input devices and something asks for raw input
afterwards; a game that waits for all its threads. A scan longer than about
148 ms outlasts the thread's rest of 1,850 ms, so the next one can fall on the
game (the host test's part 20): the thread's longest call was 57.7 ms in the
first run and 125.4 ms in the third. `RegisterRawInputDevices`, which scans at
every call, is not touched. `MGF_RAWINPUT_FIX=0` in the launch options keeps
the thread from calling.

The DLL writes `rawinput-fix.log` beside itself, in NotProton's
`plugins/mgf-game-fixes/4115450/`, new at every start. The Game fix row is a
row new to this fix, so quit Steam before installing over an earlier install:
with Steam open the install puts the files in and leaves the new row off, and
the fix reads half until it is installed again with Steam closed. The menu-bar
agent waits for Steam and NotProton to be closed before it installs. Wine has
the cause fixed from 11.22 (`c63da7c412`); a runner built from that needs no
DLL.

In a CrossOver bottle, anywhere but NotProton's 41303 runner on Rosetta with
its plugin host, with a NotProton in Steam that loads no Windows DLL from a
row, or with a Game fix loader or record in NotProton's plugins folder that
MacGameFix did not put there, this part is left out, the install says so, and
the fix reads installed without it. The install does not ask which tool Steam
runs the game under. NotProton offers the Engine fixes row only on its Rosetta
tools, but the Game fix row also under its CrossOver 26 tool: a game mapped to
that tool after the install loads the raw-input DLL there, untested, without
the Engine fixes row.

## Beast of Reincarnation needs CrossOver Preview

On stable CrossOver 26.3 its video stalls after two frames unless the engine
carries a change from winevideo, which MacGameVideoFix installed. CrossOver
Preview 27 does not need it: its own video decoder already behaves that way.
Measured on 2026-10-14 on CrossOver Preview 27 through NotProton, D3DMetal,
with nothing else installed: the startup video plays.

## DYNASTY WARRIORS: ORIGINS needs CrossOver Preview

Its cutscenes are VP9 in WebM, like NINJA GAIDEN 4's, and the same holds:
stable CrossOver 26.3 cannot open them, while CrossOver Preview 27 can, by
itself. The fix is a bridge that carries each decoded frame from the game's
D3D11 video device to its D3D12 renderer. Measured on 2026-10-14 on CrossOver
Preview 27 through NotProton, D3DMetal, with nothing else installed: the
cutscene plays with its sound.

## Wo Long needs CrossOver Preview

Its cutscenes are WebM too: the clip the game hands Media Foundation starts with
the WebM header. It takes the DYNASTY WARRIORS bridge, on the same `libxess.dll`.
Measured on 2026-12-01 on CrossOver Preview 27 (27.0.0.41303) through NotProton,
D3DMetal 4.0b3, Steam version 1.305: without the fix the first cutscene of a new
game is black with its sound and Skip does nothing; with it, the cutscene plays.
On stable CrossOver 26.3, which cannot open a WebM, a `+mfplat` trace shows the
game opening and closing Media Foundation hundreds of times without ever
creating a reader, so the bridge has nothing to carry
([#60](https://github.com/MathiasKowoll/MacGameFix/issues/60)).

## NINJA GAIDEN 4 needs CrossOver Preview

Its videos are VP9 in WebM. Stable CrossOver 26.3 cannot open a WebM, so there
the game reaches its menu with every video missing; MacGameVideoFix staged the
codec for it, which this app does not do. CrossOver Preview 27 ships what it
needs: its own GStreamer opens the WebM and VideoToolbox decodes the VP9.

The fix itself does three things. It answers the game's question about a VP9
decoder, which a Windows install answers with a codec pack. It turns
DirectStorage off. And it repairs two faults in how D3DMetal 4 handles D3D12
fences, without which the game runs with sound and never draws a frame.

From 2026-12-08 the fix's DLL turns DirectStorage off itself, whichever way it
is in: it answers the game's DirectStorage calls with `E_NOTIMPL` and no factory,
which is what DirectStorage answered in every run logged so far, all of them
made with its core, `DirectStorage/dstoragecore.dll`, disabled. On NotProton the
fix goes in by the Game fix row and nothing is put in or renamed in the game
folder, so a file verification in Steam cannot undo it and the fix can be laid
down before Steam has the game. The game has not yet been played with the core
in place.

Beside the game, on CrossOver, the fix is a `dstorage.dll` in the game folder,
and the installer also renames `DirectStorage/dstoragecore.dll`; removing the
fix renames it back. Until 2026-12-08 it looked for `dstoragecore.dll` in the
game folder itself, where Steam's copy of the game has none, so it never renamed
anything there.

A file named `ng4-keep-dstorage.txt` beside the fix's DLL passes the game's
calls on to DirectStorage. That turns DirectStorage on only where its core is in
place: not beside the game once the installer has renamed it. By the row the
DLL is in `~/Library/Application Support/notproton/plugins/mgf-game-fixes/2627260/`.

Measured on 2026-10-14: on CrossOver Preview 27 through NotProton, with D3DMetal
4.0b3 and Metal 4 on, the intro video played and the menu came up. The same
repair, in a diagnostic build, brought the game up on 4.0b3 with Metal 4 on and
off, on a CrossOver carrying MacGameVideoFix's engine. D3DMetal 4.0b2 with the
repair was not run.

## Devil May Cry 5 and RESIDENT EVIL 2 and 3 decode their own videos

Some of their videos are VC-1: Devil May Cry 5's skill previews on the
Customize screen, and the two RESIDENT EVIL games' cutscenes. That is the same
codec as Persona 5 Strikers' videos, and these games use the same reader.
Measured on 2026-10-14 on CrossOver Preview 27 through NotProton, with nothing
else installed: the previews and the videos play, with their sound.

## Persona 5 Strikers decodes its own video

Its cutscenes are VC-1 with WMA Pro audio, which no CrossOver decodes. The fix
adds `mgvf-asf-reader.dll` beside the game: a video reader built on FFmpeg
(LGPL; its notice is installed with it), used only when CrossOver cannot open
the video. The game must run on **DXMT**. With a Steam Play tool such as
NotProton, set the launch option `CX_GRAPHICS_BACKEND=dxmt %command%`.

Measured on 2026-10-14 on CrossOver Preview 27 through NotProton, with nothing
else installed: the intro videos play with sound in sync. Stable CrossOver 26.3
without MacGameVideoFix's codec was not run.

## Spider-Man 2 downloads one thing

Its installer rebuilds the fix's four shaders from your own `Spider-Man2.exe`,
with Microsoft's shader tools taken from the release of
[SpiderMan2Fix](https://github.com/macprotips/SpiderMan2Fix). They are downloaded
once, cached in `~/Library/Caches/MacGameVideoFix`, and checked against the
verified result before anything is installed.

On CrossOver 26.3 with D3DMetal 3, D3DMetal keeps its D3D12 tables in memory
Wine cannot change, so the fix gives the device a copy of its table and hooks
that ([#28](https://github.com/MathiasKowoll/MacGameFix/issues/28)). The command
lists cannot take a copy, because the game crashed within a minute when they did.
So there the fix corrects the T-pose but adds no fog barrier, and the black blocks
in volumetric fog remain; `sm2-tpose-fix.log` says so. Played on 2026-10-25: four
minutes, characters right, no crash. With D3DMetal 4 the fix works as before.

## Ori and the Will of the Wisps downloads one thing too

Its installer compiles the game's shaders ahead of time with
[Ori Shader Warmer](https://github.com/macprotips/ori-shader-warmer) by
macprotips: a program that reads the shaders out of your own copy of the game,
one that draws them, and the list of about 90,000 combinations they recorded
from the game. Their release is downloaded once from their repository, checked
against a pinned sha256 and kept in `~/Library/Caches/MacGameFix`; MacGameFix
ships none of it.

It is for a game NotProton starts, with a Rosetta runner and D3DMetal. The
drawing runs with the runner NotProton made for the game, for 5 to 30 minutes
with the game closed, and the result goes under the game's own bundle
(`com.notproton.launcher.1057090`) and executable, where the running game was
seen to read it. Nothing another game uses is replaced. Under CrossOver every
bottle shares one Metal cache and a build for Ori replaces it, so the installer
refuses there; macprotips' own app does that.

Measured on 2026-11-18 on an M4 Max, from Metal's own record of the game:
1,123 shaders compiled in 222 seconds of play before, 70 of those seconds with
a frame more than 50 ms late; 6 compiled and 1,092 taken from the cache in 158
seconds after, 21 seconds with a frame that late. Compiling took 272 seconds.
The games row reads **Compile again** once macOS, the game, NotProton's
runner, D3DMetal or MacGameFix's list is not what the shaders were compiled
with, says which under it, and has *Compile Again…*. Before the game was
started once with NotProton, or with a runner that has no D3DMetal, the row says
so instead, with no button. The CrossOver tab lists the game as *Works only with
NotProton*. It cannot be marked
Keep, so the agent never starts those minutes of compiling by itself while you
may be about to play. *Compile Shaders…* asks first, with how long it takes,
and says so at once when the game is open or less than about 3 GB is free in
~/Library/Caches. While it compiles, the game's row shows the step and a bar
with the percentage, and *Stop* until the shaders are put in place, which
leaves everything the game reads as it was; a notification says when the game
is ready (see [A fix that takes minutes](app.md#a-fix-that-takes-minutes)).

## God of War: the specks without the solid grass

God of War's white specks are fixed by loosening one depth test, and loosening it
for every draw also drew nearby grass and branches as solid shapes (reported
2026-10-22). The game writes a stencil reference per kind of object in that pass,
so the fix now loosens it only for references 0x01 and 0x03: characters and small
objects such as the axe on Kratos' back. Played on 2026-11-16 with DXMT and
`d3d11.defuseFma` on CrossOver Preview 27 (through Heroic, Epic edition): no
specks, grass and leaves drawn right, the axe steady. Played again on 2026-11-15
with D3DMetal under Rosetta, on NotProton's runner for CrossOver Preview 41303
(Steam edition): the same three references, no specks, grass and leaves drawn
right. `stencil_refs = all` in `gow-depth-fix.ini` brings back the earlier
behaviour. See [God of War](../legacy/wiki/God-of-War.md).

## God of War Ragnarök sends its trigger effects to the pad

Under Wine, Steam tells Ragnarök it runs on a Steam Deck, and on a Steam Deck the
game never loads Sony's library: the adaptive-trigger effects it builds go to
its own `scePadSetTriggerEffect` wrapper, which drops them. A probe counted 979
in eight minutes on 2026-10-23, every one dropped. The fix puts a jump at that
wrapper and writes each effect to the pad as the DualSense's own trigger effect,
in an output report that carries only the trigger fields, so the rumble the
game sends through XInput, or Steam through Steam Input, is left alone. It
answers the game what the wrapper always answered, and on the game's exit it
releases the triggers.

- **Where it finds the code.** By the name the wrapper hands on: the one
  function that loads the address of the string `scePadSetTriggerEffect` and
  starts as the wrapper does. A game update that changed that code finds
  nothing, and the game runs as it does without the fix; `gowr-triggers.log`
  says so.
- **Which pad.** A DualSense or an Edge shown with the wired output report,
  which is what the Wine modules show on a cable and over Bluetooth with
  *Bluetooth as a cable*. Over Bluetooth without it, nothing is written. The
  Wine modules see the effect as the game's own, so a trigger effect chosen in
  Game Feel gives way on that trigger.
- **Played** on 2026-10-23 with Steam Input on and a DualSense Edge shown as a
  DualSense over Bluetooth: L2's vibration near the end of its travel came
  through. The effects seen in that play were all L2 vibration; R2 and the
  other modes are converted the way Sony documents them and were not seen.
  Not played on a cable, nor with a standard DualSense.
- **Steam Input on** is this game's configuration: the game then takes its
  controller and PlayStation buttons from Steam (see the vibration list).

## Cyberpunk 2077 changes four bytes of its app

Cyberpunk 2077 for Mac carries Apple's MetalFX denoiser
(`MTLFXTemporalDenoisedScaler`) and does not offer it: its renderer answers
"not supported" from a method of two instructions, `mov w0,#0; ret`. CD
PROJEKT's notes for 2.5 first said "Added support for MetalFX Frame
Interpolation and Denoising on Mac", published on 2026-10-21, and were edited
within a day to drop "Denoising". The fix writes `mov w0,#1` over the first
instruction, so that the method answers "supported" and the game offers the
denoiser. It is the one fix here for a macOS game: no Wine runs it, and
nothing goes beside the app.

- **What changes.** Four bytes of `Cyberpunk2077.app/Contents/MacOS/Cyberpunk2077`,
  `20 00 80 52` at file offset `0x1494640` in 2.5.0 (build 5814786), and the
  app's signature. A community script that does the same also turns four
  branches after the call into no-ops. Each of them follows the same call
  directly, so once the method answers 1 they change nothing, and MacGameFix
  writes only the one word. That the four change nothing, and that the one
  word is enough for the game to offer the denoiser, is read off the code, and
  the game played on 2026-10-22 had that one word written by hand: the same
  executable, byte for byte, that this installer leaves.
- **The signature.** The changed executable is no longer covered by CD
  PROJEKT's signature, so the app is signed again ad hoc:
  `codesign --force --sign - --options runtime --entitlements <plist> <app>`,
  without `--deep` and without clearing extended attributes. The entitlements
  are two of CD PROJEKT's own, `com.apple.security.cs.allow-dyld-environment-variables`
  and `com.apple.security.cs.disable-library-validation`; without the second,
  the ad hoc executable cannot load CD PROJEKT's frameworks under the hardened
  runtime. Only the executable changes: the four dylibs in `Contents/Frameworks`
  keep CD PROJEKT's signatures, and `Contents/_CodeSignature/CodeResources` is
  written again byte for byte the same.
- **What is lost.** The entitlements only CD PROJEKT's provisioning profile
  allows: `com.apple.developer.sustained-execution`, the application identifier
  and the team identifier. An ad hoc signature that carries them is killed at
  launch. Apple describes sustained execution as holding a game at its steady
  level of performance from launch, rather than a burst first; what losing it
  does to this game was not measured.
- **The original is kept** in
  `~/Library/Application Support/MacGameFix/app-backup/<bundle id>-<build>/`:
  the executable and its `CodeResources`, copied before anything is written and
  never replaced, and in `apps` the app it is kept for. *Remove* puts both
  back, checks that CD PROJEKT's signature verifies again, and deletes the
  copy; two copies of the game at the same build share it, and it goes when
  both are removed. Steam's *Verify integrity of game files* should put the
  original back as well; that was not tried. A copy kept for an earlier build
  of the same app is deleted at the next install or removal that works, since
  that executable is gone, and by *Remove Selected* on a row waiting for a
  recipe, the one thing it does there.
- **Stopped half way.** From the four bytes written to a signature that
  verifies, the executable cannot start. Stopped there, by an error, by Ctrl-C,
  or by MacGameFix quitting while it runs, the installer puts the original
  back. Broken all the same (*Needs repair*), installing again starts from the
  kept original, so what is signed is always the recipe's executable.
- **M3 or later.** Apple lists MetalFX denoised upscaling for Apple9 GPUs and
  later: M3, M4 and M5. The game does not ask MetalFX whether the Mac can do
  it, so on an M1 or an M2 the option would appear with nothing behind it: the
  row shows *Cannot be installed here*, with the reason, and the installer
  refuses. A fix already in can still be removed there.
- **A game update waits for a recipe.** The recipe is data: a row for each
  executable of each game build in `fixes/cp2077-denoiser.recipes`. A build
  with no row shows *No recipe for this build yet*, and nothing is changed;
  with *Keep it applied* on, the agent says so once for that build, however
  often it looks, and waits. The row for a new build comes in a catalog update,
  with no new app, and the agent then installs the fix.
- **Changed outside MacGameFix.** An executable patched outside MacGameFix,
  with no copy of its original kept, shows *Half installed*; one changed any
  other way, signed again by another tool for instance, so that no row was
  made from it, shows *Cannot be installed here*. Either way MacGameFix
  installs and removes nothing there, and says why beside the game. With *Keep
  it applied* on, the agent says it once for that build, with no failure and
  no report, and the menu bar counts the game to review. Steam's verify should
  put CD PROJEKT's executable back (not tried), and the fix installs from there.
- **Asked first.** Installing it, with Game fixes in Improvements or the
  notice's *Install*, asks before it changes the app, as
  turning on the Wine modules in a CrossOver app does, and so does turning on
  *Keep it applied*, since the agent then changes the app in the background. macOS may ask you to
  allow MacGameFix under System Settings › Privacy & Security › App
  Management, and a write it refuses changes nothing; the log says so. Whether
  it asks for a game in a Steam library on an external volume was not measured.

**How a row is made for a new build.** The anchors, as found in 2.5.0: the
setting's name, `MetalFX_Denoiser`, appears in the code as its 64-bit FNV-1a
hash, `0x78134c36793c27dc`; beside it the game asks the renderer, through slot
`0x388` of its virtual table (`ldr x8, [x8, #0x388]`, then `blr x8`), whether
the denoiser is supported; and the method in that slot is the two-instruction
override, `mov w0,#0; ret`, at `0x101494640`, which is file offset `0x1494640`.
For a new build, find the three again in the new executable, check that the
word at the method reads `00008052`, write `20008052` into a copy, and take the
copy's sha256 before signing it. Then sign the copy as above, check it with
`codesign --verify --strict`, and check in the game that the option appears.
Only then does the row go in:
`<CFBundleVersion> <sha256 before> <offset> 00008052 20008052 <sha256 after>`.
A build shipped with more than one executable under one CFBundleVersion gets a
row for each; the installer takes the row made from the executable it finds.

Measured on 2026-10-22 on an M4 Max. On copies of the game's app: the four
bytes, and the signing, after which only the executable differed from CD
PROJEKT's app, its four frameworks kept their signatures and `CodeResources`
came out the same. With test executables: an ad hoc one under the hardened
runtime without `disable-library-validation` could not load one of CD
PROJEKT's dylibs, and one carrying the restricted entitlements was killed at
launch. The game on that Mac, with the one word written by hand, was played
the same day and looked good to the player. The installer on the real game,
run from a terminal: it refused that hand-patched executable (*Half
installed*); after CD PROJEKT's executable was put back, it installed, removed
(CD PROJEKT's signature verified again and the kept copy was deleted) and
installed again, and what it left is the hand-patched executable byte for byte
(sha256 `2f7c3ca9…651d`). Not measured: frame times with the denoiser on or
off, any M3 Mac, what Steam's verify does to the changed app, and the install
run from MacGameFix, where macOS may ask for App Management.
