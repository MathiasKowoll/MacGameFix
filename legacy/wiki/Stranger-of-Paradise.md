# STRANGER OF PARADISE FINAL FANTASY ORIGIN

New Game never finishes loading. Without a VC-1 decoder the game says that one is
missing. Reported in
[issue 434](https://github.com/MathiasKowoll/MacGameFix/issues/434). The fix is
the bridge that plays the movies of [Nioh 2](Nioh-2.md), by the same studio, and
of [Persona 5 Strikers](Persona-5-Strikers.md). We have not played it: we do not
have the game.

| | |
| --- | --- |
| Symptom | "Missing decoder: Windows Media Video 9". With the Video codecs row on, New Game never finishes loading |
| Cause | The movies are VC-1 in ASF, read through Media Foundation, which has no VC-1 decoder in CrossOver. With a decoder, the last line of the log is DXMT's "ImportSharedTexture: Invalid shared handle type". The likely cause, not measured, is the one in Nioh 2 and Persona 5 Strikers: the surface shared between Direct3D 9 and 11 comes back without a handle |
| Fix | The Persona 5 Strikers bridge on `dinput8.dll` hands the game a real shared surface, and `mgvf-asf-reader.dll` decodes the movies that Media Foundation refuses |
| Backend | **DXMT**, as the person who reported it plays it. On D3DMetal the bridge's shared surface stays null in WARRIORS OROCHI 3 Ultimate |
| CrossOver | NotProton's CrossOver Preview 27.0.0.41428 runner, the Rosetta tool, as reported. Not played by us |

## What the report shows

The main executable, `SOPFFO.exe`, imports `mf.dll`, `mfplat.dll`,
`mfreadwrite.dll`, `dxva2.dll`, `d3d9.dll`, `d3d11.dll` and `dinput8.dll`. The
folder has 541 ASF movies, VC-1 video (`movie/EV01_04.wmv` is one), and one MP4,
`movie/EV00_01.mp4`, in H.264. Steam starts `SOPFFO.exe` itself.

The main menu works. With the Video codecs row off, the game says that the
Windows Media Video 9 decoder is missing, for a 1920x1080 movie opened with
`MFCreateSourceReaderFromByteStream`. With the row on, that message is gone and
New Game never finishes loading. So a decoder is not all the game needs.

## The fix

`fixes/p5s-video-bridge.c` points the executable's Media Foundation and Direct3D
imports at itself. Where Media Foundation refuses a movie, it hands the movie to
`mgvf-asf-reader.dll`, which decodes VC-1 and WMA with FFmpeg. Where Wine's
Direct3D 9 gives a shared surface no handle, it gives the game one from a DXMT
texture. It is the same source as the bridge of
[Atelier Ayesha](Atelier-Ayesha.md), built as `dinput8-sop.dll`.

The game's movies are not all of one size: the log of issue 434 has 1920x1080
movies and then one of 1352x764. Until 2026-12-28 the bridge kept the first
movie's texture for all of them, so the smaller movie was drawn in the corner of
the larger one. Each size now has its own texture. A test program shows it on
DXMT (`engine/tests/video-bridge-sizes/run.sh`). No game was played with it yet.

It rides on `dinput8.dll`, which the game imports. In a CrossOver bottle or a
Steam Play prefix it goes beside the game, with a copy of the bottle's own
`dinput8.dll` as `dinput8_real.dll` and an override for `SOPFFO.exe` alone. By
NotProton's Game fix row nothing goes in the game's folder.

The bridge changes the running game's import table. The report found no
anti-cheat. Whether the game has an anti-tamper protection that minds this is
not known.

The bridge writes `C:\p5s-video-bridge.log` in the prefix: the imports it
hooked, each movie it opened and whether the reader was asked.

## To try

1. Install the fix from MacGameFix's Games tab.
2. In NotProton, use the game's Rosetta tool with DXMT, as before. The Game fix
   row is switched on by the install.
3. Start a new game. If it still never finishes loading, attach
   `p5s-video-bridge.log` from the prefix's `drive_c` to the issue.
