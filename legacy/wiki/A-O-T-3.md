# A.O.T. 3

The full game of [A.O.T. 3 DEMO](A-O-T-3-Demo.md): Koei Tecmo's, on the same
KTGL engine, out on Steam on 2026-12-09 (app 2916700). It gets the demo's two
fixes from the demo's installer, `install-aot3-fix.sh`. **Not tried on the full
game**: it was not out when its entry was written, so everything below is the
demo's, and its entry is read from Steam's launch config, not from the game.

| | |
| --- | --- |
| Symptom | Not seen yet. Its demo's: the menu's background video runs with sound and a black picture, and in play the picture stops while the sound goes on |
| Cause | Its demo's, on the same engine: frames decoded on a D3D11 device never reach the D3D12 renderer, and Wine 11.21's server queues a `WM_MOUSEMOVE` for each `SetCursorPos` the game makes, so its message loop never ends ([the demo's page](A-O-T-3-Demo.md)) |
| Fix | The demo's: Nioh 3's video bridge on `amd_ags_x64.dll`, with its VP9 decoded by the fix's own reader; and `setcursorpos.dll`, loaded only by NotProton's Game fix row |
| Backend | **D3DMetal**, D3D12 (the demo's) |
| CrossOver | Not tried; the demo played on Preview 27.0.0.41303 through NotProton (Rosetta), Game Porting Toolkit 4.0b3 (2026-12-08) |

## Where its entry comes from

Steam's own record of the app (`appinfo.vdf`, read on 2026-12-08, before
release) launches `AOT3.exe` from the folder `AOT3`, as the demo's launches
`AOT3_Demo.exe`. The installer takes whichever of the two it finds in the folder
it is given, and `fix.txt` names that one alone:

```
AOT3.exe|mgf-amd_ags_x64-nioh3.dll
AOT3.exe|mgf-setcursorpos.dll|user32.dll:SetCursorPos
```

The launch config also names `AOT3D.exe`, a debug build Steam runs only on
internal betas; the fix leaves it out.

## What is not known until it is played

- Whether the full game's `amd_ags_x64.dll` exports anything Nioh 3's bridge
  does not. Beside the game the installer checks this before it writes, and
  refuses with the names it found; by NotProton's Game fix row the game keeps its
  own DLL and the question does not arise.
- Whether its window procedure re-centres the cursor on every message as the
  demo's does. Either way `setcursorpos.dll` passes on to user32's own every
  call that would move the cursor, and drops only those that would not.
- Whether its videos are VP9 in WebM, as the demo's are, which is what the
  bridge's reader decodes.
