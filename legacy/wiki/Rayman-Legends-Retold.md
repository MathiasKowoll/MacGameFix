# Rayman Legends Retold

One fault, the one [Mortal Kombat 11](Mortal-Kombat-11.md) has in its faces,
here in the particles: D3DMetal reads a three-float buffer view as if it held
two floats an element. The game runs at 60 frames a second with ray tracing on,
and everything but the particles is drawn right.

| | |
| --- | --- |
| Symptom | Glows, light shafts and sparks -- around lums, portals and cages -- are drawn away from where they belong: blurred discs beside their object, or large bright polygons and streaks that burst out for a frame and change every frame |
| Cause | The vertex shaders fetch each particle's position and direction from `DXGI_FORMAT_R32G32B32_FLOAT` buffer views, and D3DMetal serves those as two floats an element with z = 0 |
| Fix | Each buffer the game makes such a view of is copied into a four-float one as the view is made, and the view is made there; no shader is changed |
| Backend | **D3DMetal** with D3D12 (`RaymanLegendsRetold_steam.exe -dx12`), through Streamline |
| CrossOver | Preview 27 through NotProton (Rosetta), Game Porting Toolkit 4.0b3, M4 Max, Steam builds 26720422 (2026-12-03) and 26941194 (2026-12-07) |
| To start | The game has Denuvo. Under Rosetta it needs the copy-protection improvement, which in NotProton is the **Engine fixes** row: without it the game does not start. Installed by NotProton's plugins, this fix brings that row and switches it on; installed beside the game it does not, and the row is switched on in the game's Compatibility page, where NotProton offers it |

## Where it comes from

The game draws its particles without vertex buffers. A vertex shader takes
`SV_InstanceID`, loads that particle's position, direction, size and colour from
typed buffers, and builds a quad that faces the camera. Of 3,895 shaders in
D3DMetal's cache for the game, 429 vertex shaders and 2 compute shaders load
from a `Buffer<float3>`; the position always comes from one.

The game creates the views of those buffers as `R32G32B32_FLOAT`. Metal has no
three-float texel format, and D3DMetal says once in the system log what it does
instead:

    [D3DMetal:] Unsupported: R32G32B32 typed buffers not supported, using R32G32 instead

Element i then comes back as the floats 2i and 2i+1 with z = 0, where Direct3D
gives 3i, 3i+1 and 3i+2 (the table on [Mortal Kombat 11](Mortal-Kombat-11.md)'s
page, read on a device). The first particle of a system has its x and y and no
z; every other one is placed with another particle's numbers, which change each
frame as the particles move. That is the shape of the fault: a glow a little
beside its lum, and now and then a quad with one corner far away.

## The fix

`rayman-retold-fix.c` changes one call, `CreateShaderResourceView`. For a
three-float buffer view it keeps a companion buffer for the buffer the view is
on, 4/3 its size, in which element i sits at byte 16 i with 1 as its fourth
float -- what Direct3D returns for the component a three-float format lacks. It
copies the view's elements there and makes the view on the companion as
`R32G32B32A32_FLOAT`, with the same first element and the same count. The
shaders are the game's own, untouched: whatever type one declares, it reads the
numbers Direct3D would give it.

An element's place in the companion depends on its index alone, so the
companion follows whatever the game does with its buffer: when the game reuses
a range for the next frame's particles and makes a view of it, the same range
of the companion is written again.

The copy is made when the view is created, so it is right only if the game has
written its data by then. That was measured before it was relied on, with a
build that kept each source mapped and compared it with its copy again later:

| | |
| --- | --- |
| Three-float views in two minutes, world map and a level | 62,797, about 450 a second |
| Heap they were on | Upload, every one (1,296,870 of 1,296,870 in an eleven-minute session) |
| Elements in a view | Mostly 5 to 64; the largest 225 |
| Buffers they were on | One, of 8 MB |
| Compared again 4 to 14 ms later | 3,552 -- none had changed |
| Compared again later than that | 59,219 -- none had changed |

A view on any other heap cannot be read back by the fix and is left as the game
asked for it; the log counts those, and there were none.

## What was tried first

Mortal Kombat 11's recipe: the view made `R32_FLOAT` three times as long, which
D3DMetal reads correctly at any offset (measured in the game: eight views
starting at bytes 0 to 52 of a buffer all read right), and every shader that
declares a `Buffer<float3>` rewritten to load three floats. The rewrite was done
on the shader's text with the game's own `dxcompiler.dll`; 479 shaders were
changed and signed and no pipeline was refused.

It cured the portals and the glows in the levels, and it put large white blobs
in the world map's foliage, drifting and changing size, that are not there
without any fix. The game's shaders do not bind a buffer to a slot: each
declares unbounded arrays and picks an element with an index computed at run
time, and many declare a wider type than they use -- 145 loads from a
`Buffer<float4>` read only x. So the type a shader declares does not say which
format it will be handed, and a rewritten shader that is handed a view that
never was three-float reads the wrong elements from it. That is a reading of
the blobs, not a measurement; what was seen is that they came with the rewrite
and went with the copies.

Copying the data does not depend on what any shader declares, and needs no
compiler at run time.

## Installing

`install-rayman-retold-fix.sh` puts `amd_ags_x64.dll`, built from
`rayman-retold-fix.c`, in the game's folder and keeps the game's own as
`amd_ags_x64_real.dll`; all 36 of its exports are forwarded there. The
executable imports that library itself. It reaches Direct3D through Streamline,
so there is no import of `D3D12CreateDevice` to redirect: the fix makes a device
of its own at start and changes the call in the device class's table.

`rayman-retold-fix.log`, beside the DLL, says how many views were served from
copies and how many were left as they were.
