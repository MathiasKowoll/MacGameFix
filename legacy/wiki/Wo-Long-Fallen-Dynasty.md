# Wo Long: Fallen Dynasty

The eleventh title, fixed by the [DYNASTY WARRIORS](Dynasty-Warriors-Origins.md)
bridge on the same carrier — and the one that exposed a gap that had been in
that bridge since it was written.

| | |
| --- | --- |
| Video | WebM in the game's own archives, delivered as NV12, 2560×1440, 29.97 fps |
| Played by | `IMFSourceReader` on Media Foundation, D3D11 decode and a D3D12 renderer |
| Symptom | The cutscene runs with sound and no picture, and Skip does nothing |
| Fix | The DYNASTY WARRIORS bridge, on `libxess.dll`; by NotProton's Game fix row also `setcursorpos.dll` (2026-12-10) |
| Backend | **D3DMetal**, D3D12 |
| CrossOver | Preview 27 (27.0.0.41303) through NotProton (2026-12-01); before that, stable 26.3 carrying this project's `winegstreamer` (2026-08-31) |

## Nothing new was written for it

Wo Long imports `d3d11`, `d3d12`, `dxgi`, `MFPlat` and `MFReadWrite` directly,
and ships `libxess.dll` — Intel's XeSS upscaler, which does nothing under Metal.
That is DYNASTY WARRIORS' configuration exactly, and the shipped proxy already
covered all 24 exports this build has.

## What it exposed

The first run with the bridge produced sound, no picture, and this:

    SetCurrentMediaType asked 'NV12' 2560x1440 -> S_OK     × 7
    (no ReadSample, ever)

Seven negotiations, every one answered correctly, and not a single sample read.
The game was building a player, being told yes, and tearing it down again.

What was missing from the log said why: **`D3D12 device reached, bridge armed`
never appeared.** The bridge hooks `D3D12CreateDevice` two ways — through
`GetProcAddress`, which is how DYNASTY WARRIORS reaches it via NVIDIA
Streamline, and against `sl.interposer.dll`, which is how Nioh 3 imports it. Wo
Long imports it as **ordinal 101 of `d3d12.dll`** and calls it straight through
its own import table.

An import table entry is either a name or an ordinal, and a hook that walks
names skips the ordinals entirely: it installs nothing, reports nothing, and is
never called. The bridge had no ordinal hooking at all. The probe did, which is
why the probe played the video and the bridge did not.

DYNASTY WARRIORS hid this for as long as the bridge has existed. It has the same
ordinal import, but reaches the function through Streamline at runtime, so the
`GetProcAddress` substitution caught it and the missing half never showed.

## The guard that turned a crash into a diagnosis

With the D3D12 side unarmed, the bridge refused to hand out the share handle
that only that side can recognise — a guard added the day before, after Nioh 3
crashed with `0xC0000005` for handing one out with nothing to read it.

So Wo Long got a real failure from `GetSharedHandle`, learned it could not
share, and retried. Seven clean retries instead of an access violation, and a
log that named the cause. The guard was written as a precaution; this is where
it paid.

## The cursor, by NotProton's Game fix row (2026-12-10)

In play, Wo Long sets the cursor's position again and again, as [Nioh](Nioh.md),
[Nioh 2](Nioh-2.md), [Nioh 3](Nioh-3.md) and [A.O.T. 3 DEMO](A-O-T-3-Demo.md)
do: all of them use Koei Tecmo's engine. Almost every call asks for the position
the cursor already has. Wine 11.21's server, which NotProton's runners are built
from, queues a `WM_MOUSEMOVE` for each one, so the game has a message to handle
for every call.

`setcursorpos.dll` (`fixes/setcursorpos.c`, the demo's DLL, unchanged) skips a
`SetCursorPos` whose target is where the cursor already is, and passes every
other on to user32. Only NotProton's Game fix row can point the game's import at
it: for Wo Long the installer adds the line
`WoLong.exe|mgf-setcursorpos.dll|user32.dll:SetCursorPos` to the game's
`fix.txt`, beside the bridge's. Installed beside the game, or on CrossOver,
there is the bridge alone.

Measured by hand on 2026-12-10, on NotProton with Preview 27 (27.0.0.41303),
with the line added to `fix.txt` and the DLL in `fixes/`: 16,863 calls skipped
and 69 passed on in 6 minutes, all 69 in the first minute. By minute: 1,589,
3,216, 6,955, 10,318 and 13,906 skipped at minutes 1 to 5, 50 to 60 a second in
play. A DLL in front that only counts saw 16,932 `SetCursorPos` calls in the
same run, every one from a thread other than the game's message pump. The game
felt very steady and smooth, without stutter; a run without the line the same
morning is what it was compared with.

[DYNASTY WARRIORS: ORIGINS](Dynasty-Warriors-Origins.md), from the same
installer, gets the line too, under its own executable. It makes these calls
only at times, in play with the mouse; its page has its figures.

The fix for every game is Proton's change to the server (ValveSoftware/wine
`cb7dbb5605`, by Paul Gofman of CodeWeavers). Once NotProton's runners carry
it, this DLL can go.

## Caveats

Do not use this on a game with anti-cheat. The fix patches a running process.

Measured on D3DMetal only. On 2026-12-01 on CrossOver Preview 27
(27.0.0.41303) through NotProton, D3DMetal 4.0b3, Steam version 1.305, nothing
else installed but this fix: without it, the first cutscene of a new game was
black with its sound and Skip did nothing; with it, the cutscene played. The
bridge's log read the reader's samples to number 300 and more, none empty, with
the picture's luma moving (16..16 on the first frame, 15..171 by frame 30,
16..195 by frame 120). Before that, on 2026-08-31, on stable 26.3 carrying our
`winegstreamer`, and on `crossover-preview-arm64-20260821`.

**It needs a CrossOver that opens WebM.** An earlier version of this page said
no staged codec was needed, because the reader reports its native type as NV12
with `MF_MT_COMPRESSED` at 0. That only says the decoding happens upstream of
the reader. The bridge also logs the first bytes of the clip, and they are
`1a 45 df a3 … webm`: an EBML header, a WebM file, the container stable 26.3
cannot open (see [DYNASTY WARRIORS](Dynasty-Warriors-Origins.md)). Our 26.3
copy opened it because it carried our `winegstreamer`. On a stock 26.3 the
report in [#60](https://github.com/MathiasKowoll/MacGameFix/issues/60) shows
the result: the bridge arms and nothing follows, and a `+mfplat` trace has the
game calling `MFStartup`/`MFShutdown` 782 times in ten seconds without ever
creating a source reader. Preview 27 opens the WebM as it ships.

## What it cost

Three runs. The first established the symptom and the seven retries, the second
was the probe playing the video and showing the bridge what it was missing, and
the third was the bridge with ordinal hooking.
