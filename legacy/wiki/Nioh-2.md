# Nioh 2

The third title fixed by the bridge written for
[Persona 5 Strikers](Persona-5-Strikers.md), and the one that cost nothing: no
code change, no rebuild, the same proxy binary already built for
[Nioh](Nioh.md).

| | |
| --- | --- |
| Video | WMV3 in ASF, 529 files |
| Played by | `IMFSourceReader` on Media Foundation, presented onto a shared D3D9 surface |
| Symptom | The cutscene refuses to play, then the game crashes |
| Fix | The fix's own WMV3 reader (or a staged decoder), then hand the game a share handle that exists; by NotProton's Game fix row also `setcursorpos.dll` (2026-12-09) |
| Backend | **DXMT only.** The sidecar needs `GetSharedHandle`, `E_NOTIMPL` under D3DMetal |
| CrossOver | Stable 26.3, on a copy of it carrying this project's `winegstreamer` (2026-08-31); CrossOver Preview 27 through NotProton with nothing staged (2026-10-14) |

## The cursor, by NotProton's Game fix row (2026-12-09)

In play, Nioh 2 moves the cursor back to the centre of its window again and
again, as [Nioh 3](Nioh-3.md) and [A.O.T. 3 DEMO](A-O-T-3-Demo.md) do: all three
use Koei Tecmo's engine. Most of those calls ask for the position the cursor
already has. Wine 11.21's server, which NotProton's runners are built from,
queues a `WM_MOUSEMOVE` for each one, so the game has a message to handle for
every call.

`setcursorpos.dll` (`fixes/setcursorpos.c`, the demo's DLL, unchanged) skips a
`SetCursorPos` whose target is where the cursor already is, and passes every
other on to user32. Only NotProton's Game fix row can point the game's import at
it: for Nioh 2 the installer adds the line
`nioh2.exe|mgf-setcursorpos.dll|user32.dll:SetCursorPos` to the game's
`fix.txt`, beside the bridge's. Installed beside the game, or on CrossOver,
there is the bridge alone.

Measured by hand on 2026-12-09, with the line added to `fix.txt` and the DLL in
`fixes/`, loaded by the row NotProton starts in a launched game: 37,733 calls
skipped and 117 passed on in 9 minutes of play. By minute: none skipped while
loading, then 2,708, 5,909, 7,959 and 13,794 at minutes 2 to 5, about 70 a
second once in play. The game felt smoother, at about 120 fps on average.

[Nioh](Nioh.md) makes the same calls in its code (read, not played) and does not
get the line until it is played that way.

The fix for every game is Proton's change to the server (ValveSoftware/wine
`cb7dbb5605`, by Paul Gofman of CodeWeavers). Once NotProton's runners carry
it, this DLL can go.

## Without a codec in the engine (2026-10-14)

Nioh 2 plays through Media Foundation, so it takes the route Persona 5
Strikers took. Media Foundation refused the file (`0xc00d36bb`), the bridge
handed the stream to `mgvf-asf-reader.dll`, and the game passed its D3D9 device
manager, so the frames went out as NV12 surfaces on its device. Measured on
CrossOver Preview 27 through NotProton, DXMT, nothing staged: a 1920x1080 WMV3
of about 83 seconds played through all 2482 frames, and the picture reached
the shared surface.

## What it shares with Nioh, and what it does not

Same carrier — `GfeSDK.dll`, exporting the identical 16 symbols, so the proxy
built for Nioh installs here untouched. Same WMV3-in-ASF video. Same pair of
`d3d9` and `d3d11` imports, and the same fault underneath: a shared render
target that D3D9 creates, reports `S_OK` for, and hands back with a share handle
of zero.

What differs is everything above that line. Nioh builds a DirectShow graph;
Nioh 2 imports `MF`, `MFPlat`, `MFReadWrite` and `dxva2` and goes through Media
Foundation, which is Persona 5 Strikers' route rather than its own predecessor's.

That difference is visible in what the bridge caught:

    import table: 4 of 6 Media Foundation and D3D9 entries hooked
    MFStartup(version=0x20070, flags=0x0) -> S_OK
    MFCreateSourceReaderFromByteStream -> S_OK (reader 1)
      -> ASF header, so the container is what it should be
      stream 0 offers: 'I420'   stream 0 asked for: 'NV12'

Four hooks where Nioh landed two, and a source reader Nioh never created. The
bridge needed to know none of it: it watches the shared surface, not the player.

    CreateRenderTarget(1920x1080 fmt=22, SHARED requested) -> S_OK, handle 0
    sidecar: 1920x1080 texture, GetSharedHandle -> S_OK, handle 40000102
    StretchRect INTO it
    source luma [120]: average 72, range 18..230   << has picture

## The frame format differs and nothing had to care

Nioh's frames arrived in a four-byte format at a pitch of 7680. Nioh 2's arrive
as NV12 at a pitch of 1920. The NV12-to-BGRA converter that came across from
[DYNASTY WARRIORS](Dynasty-Warriors-Origins.md) handled the difference with no
adjustment — the second time that converter has moved between titles unchanged.

## Caveats

Do not use this on a game with anti-cheat. The fix patches a running process.

Measured on DXMT only: on 2026-08-31 on stable 26.3 — on a copy of it this
project patched, carrying our `winegstreamer`, not a stock one. It was measured
on `crossover-preview-arm64-20260821` before that, which stands as a record
rather than a route, since Preview is no longer a supported engine here. Under
D3DMetal the sidecar has nothing to build on, since `GetSharedHandle` is
`E_NOTIMPL` there, so it is not expected to work — but that has not been run
either.

## What it cost

One run. The preparation was three read-only checks that could each have sent
this down a longer road and did not: the video is WMV3 in ASF like Nioh's, the
carrier exports the identical 16 symbols so no rebuild was needed, and the
executable imports both `d3d9` and `d3d11`.
