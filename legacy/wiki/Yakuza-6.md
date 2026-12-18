# Yakuza 6: The Song of Life

The game closes before the title screen on Apple Silicon. The cause and the
first fix are macprotips' ([yakuza6-cx-fix](https://github.com/macprotips/yakuza6-cx-fix),
2026-12-16). MacGameFix's fix is its own build of the same idea, for both of its
ways in. We have not played it: we do not have the game.

| | |
| --- | --- |
| Symptom | The game closes before the title screen |
| Cause | The game makes some of its render targets with 8x MSAA. Apple GPUs have 1, 2 and 4 samples and no 8, and the texture is refused |
| Fix | On a device that has no 8x, a texture asked for with 8 samples is made with 4 |
| Backend | **DXMT**, D3D11, as macprotips played it. On D3DMetal the 8x texture is made with 4 samples without the fix, so the game may not close there; not played |
| CrossOver | macprotips: CrossOver and Sikarugir, with `ROSETTA_ADVERTISE_AVX=1` and `WINEMSYNC=1`. Not played by us |

## Where it comes from

macprotips found that the game asks `CreateTexture2D` for textures with
`SampleDesc.Count` 8. Metal on Apple GPUs has no 8x, so a Direct3D 11 on Metal
can refuse the texture, and the game does not expect that call to fail. Their
fix makes those requests 4x, and with it the game reaches the title screen.

We measured both with a test program that imports `dinput8.dll` and
`D3D11CreateDevice` as the game does, in a bottle of NotProton's CrossOver
Preview 41428 runner (2026-12-17). Each line is one texture of 1280 by 720,
`R8G8B8A8_UNORM`, made as a render target:

| Backend | Levels for 8 samples | 8 samples, without the fix | 8 samples, with the fix | 4 samples |
| --- | --- | --- | --- | --- |
| DXMT | 0 | refused, `E_INVALIDARG` | made with 4 | made with 4 |
| D3DMetal 4.0b4 | 0 | made with 4 | made with 4 | made with 4 |

So on DXMT the texture is refused, as macprotips found. D3DMetal makes it with
4 samples and does not fail, as The Wolf Among Us Remastered showed
(`fixes/wolffix.c`), so the game may not close on D3DMetal at all. Whether it
does is not known: nobody has played it there that we know of.

## The fix

`fixes/yakuza6-msaa-fix.c` points the executable's imports of
`D3D11CreateDevice` and `D3D11CreateDeviceAndSwapChain` at itself. When the
device is made, it asks the device once how many quality levels it has for 8
samples of `R8G8B8A8_UNORM`. Only on a device that answers 0 does it change
anything: then a texture asked for with 8 samples is made with 4, with the same
quality where it is one of the two standard patterns and 0 otherwise. A device
with real 8x, and every texture with 4 samples or fewer, are left as they are.

macprotips' fix makes every 8x request 4x. This one asks the device first, so
it does nothing where 8x exists.

It rides on `dinput8.dll`, which the game imports, as
[NieR Replicant](NieR-Replicant.md)'s does: beside the game in a CrossOver
bottle, with a copy of the bottle's own `dinput8.dll` as `dinput8_real.dll` and
an override for `Yakuza6.exe` alone. By NotProton's Game fix row nothing goes in
the game's folder. It writes `yakuza6-msaa-fix.log` beside itself: the imports
it redirected, what the device answered for 8 samples, and the first ten
textures it changed.

## To try

1. Install the fix from MacGameFix's Games tab.
2. In CrossOver, run the game with DXMT, as macprotips did. In NotProton, choose
   one of its Rosetta tools; the Game fix row is switched on by the install.
3. Start the game. If it still closes, attach `yakuza6-msaa-fix.log` to an issue.
