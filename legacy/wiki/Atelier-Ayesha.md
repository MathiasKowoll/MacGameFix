# Atelier Ayesha: The Alchemist of Dusk DX

The game's movies do not play. With no VC-1 decoder they are black, and with
NotProton's Video codecs row on they are skipped. Reported in
[issue 414](https://github.com/MathiasKowoll/MacGameFix/issues/414). The fix is
the bridge that plays the movies of WARRIORS OROCHI 3 Ultimate, another Koei
Tecmo game, and of Persona 5 Strikers. We have not played it: we do not have the
game.

| | |
| --- | --- |
| Symptom | The movies are black, or skipped with the Video codecs row on |
| Cause | The movies are VC-1 in ASF, read through Media Foundation, which has no VC-1 decoder in CrossOver. With a decoder the movies are still skipped; WARRIORS OROCHI 3 Ultimate did the same when the surface it shares between Direct3D 9 and 11 came back with a null handle, which is the likely cause here, not measured |
| Fix | The Persona 5 Strikers bridge on `dinput8.dll` hands the game a real shared surface, and `mgvf-asf-reader.dll` decodes the movies that Media Foundation refuses |
| Backend | **DXMT**, as the person who reported it plays it. On D3DMetal the bridge's shared surface stays null in WARRIORS OROCHI 3 Ultimate |
| CrossOver | NotProton's CrossOver Preview 27.0.0.41428 runner, as reported. Not played by us |

## What the report shows

The main executable, `Atelier_Ayesha.exe`, imports `mf.dll`, `mfplat.dll`,
`mfreadwrite.dll`, `dxva2.dll`, `d3d9.dll` and `d3d11.dll`. The folder has 44
ASF movies in `Res/x64/movie`, VC-1 video. Steam starts
`Atelier_AyeshaLauncher.exe`, which starts `Atelier_Ayesha.exe` or
`Atelier_Ayesha_EN.exe`.

The first report had the Video codecs row off and the movies black. With the
row on, the movies were skipped instead. So a decoder is not all the game needs,
which is what WARRIORS OROCHI 3 Ultimate showed: there the game gave each movie
up when its shared Direct3D 9 surface came back without a handle.

## The fix

`fixes/p5s-video-bridge.c` points the executable's Media Foundation and
Direct3D imports at itself. Where Media Foundation refuses a movie, it hands
the movie to `mgvf-asf-reader.dll`, which decodes VC-1 and WMA with FFmpeg.
Where Wine's Direct3D 9 gives a shared surface no handle, it gives the game one
from a DXMT texture. It is the same source as WARRIORS OROCHI 3 Ultimate's
bridge, built as `dinput8-ayesha.dll`.

It rides on `dinput8.dll`, which the game imports, as
[NieR Replicant](NieR-Replicant.md)'s does. The game's only DLL of its own is
`steam_api64.dll`, and a proxy of it needs that file's exports, which we cannot
read without the game. In a CrossOver bottle or a Steam Play prefix it goes
beside the game, with a copy of the bottle's own `dinput8.dll` as
`dinput8_real.dll` and an override for each of the two executables. By
NotProton's Game fix row nothing goes in the game's folder, and the row names
both executables, because the launcher starts them.

The reader stays in even with the Video codecs row on, unlike in NieR
Replicant: the movies were skipped with the row on.

The bridge writes `C:\p5s-video-bridge.log` in the prefix: the imports it
hooked, each movie it opened and whether the reader was asked.

## To try

1. Install the fix from MacGameFix's Games tab.
2. In NotProton, use the game's Rosetta tool with DXMT, as before. The Game fix
   row is switched on by the install.
3. Start the game and watch the opening movie. If it is still black or skipped,
   attach `p5s-video-bridge.log` from the prefix's `drive_c` to the issue.
