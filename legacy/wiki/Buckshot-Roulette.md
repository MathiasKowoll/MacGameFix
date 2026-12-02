# Buckshot Roulette

Two faults with one cause in common: the Windows build of a Godot 4 game does
things under CrossOver that Godot itself would not do on a Mac, or on an older
Windows. Neither has anything to do with Direct3D: the game draws through
Vulkan, so the bottle's or runner's graphics backend does not matter.

| | |
| --- | --- |
| Symptom | Square tiles of the 3D view flicker black or dark at random; everything the game plays crackles |
| Cause | Subgroup operations in a fragment shader, which Metal gets wrong; a sound buffer one period long, which CoreAudio drains faster |
| Fix | Hide fragment-stage subgroups from the game; refuse `IAudioClient3`, so Godot opens `IAudioClient` |
| Backend | **Vulkan**, any D3D backend: Godot 4.1.1 (custom build) on Forward+, through winevulkan and MoltenVK 1.2.10 |
| CrossOver | Stock 26.3.0.39832, through NotProton (2026-12-01), M5 Pro, Steam build 16736575 |

## The tiles

They are 32×32 pixels of the game's 960×540 3D view, on a grid that starts at
its top-left corner: measured on three tiles in a screenshot, each began on a
multiple of 32. Some are black, some only darker.

That is the size of Forward+'s light clusters. Every frame Godot works out
which lights reach each 32×32 cell, in a fragment shader,
`servers/rendering/renderer_rd/shaders/cluster_render.glsl`, which merges its
writes with `subgroupBroadcastFirst`, `subgroupBallot` and `subgroupOr` when
the GPU offers them in that stage. A cell whose list comes out empty is drawn
with ambient light alone: black where a lamp lit it, darker where more did.

Godot 4.1.1 guards that block itself:

    #ifndef MOLTENVK_USED // Metal will corrupt GPU state otherwise

`MOLTENVK_USED` is defined in Godot's macOS and iOS builds. The Windows build
reaches the same MoltenVK through winevulkan without knowing it, and with
`--verbose` Godot reports subgroups in `STAGE_FRAGMENT` with ballot, vote and
arithmetic, so it takes the path its Mac build never does. Godot's Mobile
renderer, which has no clusters, drew no tiles (it drew pink blotches of its
own, so it is no fix).

Godot defines `has_GL_KHR_shader_subgroup_*` for a stage only when
`VkPhysicalDeviceSubgroupProperties.supportedStages` names it
(`modules/glslang/register_types.cpp`). The fix takes
`VK_SHADER_STAGE_FRAGMENT_BIT` out of that answer on an Apple GPU, and nothing
else: the cluster shader then compiles as in the Mac build, compute shaders
keep their subgroups, and Godot's shader cache, keyed on the stages, is built
again. After it, Godot reports `STAGE_TESSELLATION_CONTROL, STAGE_COMPUTE`, the
log says `subgroup stages 0x32 -> 0x22`, and the frames checked carry no tiles.

## The crackle

Recordings of the game's output, captured digitally, had 16 to 67 dropouts a
second, each a stretch of near-silence on a grid of 512 output frames. It was
the same at 44.1 kHz (Bluetooth headphones) and 48 kHz (the speakers), with
Rosetta told to advertise AVX or not, and on either renderer; the low-pass
filter the game moves on its music bus every frame was not it either, since
the menu music, on a bus with no effects, crackled the same.

The gaps were 32 frames long at 48 kHz and about 71 at 44.1 kHz, and Godot's
own mix had none: `tools/godot-audio-probe.gd`, loaded through an
`override.cfg`, put an `AudioEffectCapture` on the master bus and wrote it to a
file, and that file is clean. The damage is after the mixer.

32 is 512 less 480, and 71 is 512 less 441: one 10 ms period at each rate. On
Windows 10 and later Godot 4.1's WASAPI driver
(`drivers/wasapi/audio_driver_wasapi.cpp`) opens the output with `IAudioClient3`
at the engine period, sets its buffer size to that one period, and writes no
more than the buffer size less the padding. Windows pulls a period at a time,
so that is enough there. CoreAudio, under Wine, pulls 512 frames at a time, and
every pull comes up short by the difference.

Without `IAudioClient3`, as on Windows 8, Godot opens `IAudioClient`, reads
`GetBufferSize` and keeps all of it full. The fix refuses `IID_IAudioClient3`
from `IMMDevice::Activate`; Godot logs `Couldn't activate output_device with
IAudioClient3 interface, falling back to IAudioClient interface` and a buffer
of 1323 frames, and the crackle is gone.

## How it gets in

`godot-crossover-fix.c`, built as a proxy of the game's own `steam_api64.dll`,
which the executable imports and so loads before any of the game's code. Every
export forwards to the original, kept as `steam_api64_real.dll`. In `DllMain`
it patches two of the executable's imports:

- `GetProcAddress`, so the `vkGetInstanceProcAddr` that Godot's volk fetches
  from `vulkan-1.dll` answers for `vkGetPhysicalDeviceProperties2` (and its KHR
  name);
- `CoCreateInstance`, so the `MMDeviceEnumerator` the WASAPI driver creates
  hands out devices whose `Activate` refuses `IAudioClient3`.

Its log is `C:\godot-crossover-fix.log`.

## Sharper pixels

Not a fault: with Retina off, the 960×540 picture is stretched 1.575× onto a
1512×982 screen without smoothing, so each game pixel is one or two screen
pixels (two or four physical ones, measured). On a 1080p PC it is an even two.
With NotProton's `NOTPROTON_RETINA=1`, or CrossOver's High Resolution Mode, the
stretch is 3.15× and each pixel three or four physical ones, measured again.
The game's instructions say so.
