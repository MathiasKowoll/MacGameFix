# Current status: WIP with validated progress

Since MacGameFix 1.6.2 (2026-11-12) the improvement targets NotProton's CrossOver Preview 27.0.0.41303 runner under Rosetta, with D3DMetal 4: the paired `ntdll` (timers 0021, exception dispatcher 0023, register bridge 0024, and since 0025 the dispatcher's switches built in, so only `NOTPROTON_ROSETTA_TRAP_BOOST=1` is left in the launch options), the priority plugin, and an `advapi32` that keeps the Xbox sign-in across starts (held over four starts in a row). Sign-in, menu and driving are validated on NotProton only. Short stutters remain; see [Frame pacing](#frame-pacing-2026-11-12). The 41073 notes below describe earlier investigation. Earlier release evidence: [1.6.1-pre.1](../../docs/releases/1.6.1-pre.1.md).

# Forza Horizon 6

| | |
| --- | --- |
| Symptom | The game starts on D3DMetal 4, but shader conversion reports unsupported shading-rate and dual-source blend paths, and on macOS 27 painted building walls turn glossy pitch-black up close |
| Cause | FH6 emits `SV_ShadingRate` and non-dual-source `SRC1` blend pipelines D3DMetal rejects as no-ops, uses `APPEND_ALIGNED_ELEMENT` layouts D3DMetal misplaces, and on macOS 27 Metal misreads smaller mip levels of 1-block-wide sparse BC textures (`4x4` BC7 via `CreateReservedResource2`) as zero |
| Fix | A source-built FH6 profile of the Highball-derived D3D12 proxy rewrites those shaders and layouts, fixes dual-source blends, and promotes narrow (`<= 4 px`) sparse BC textures to ordinary committed storage |
| Backend | **D3DMetal** 4, D3D12 |
| CrossOver | NotProton's `crossover-27.0.0.41073-fex` runner, Steam Play prefix |

## Current result

Tested on 2026-11-10 with native macOS Steam, NotProton's
`crossover-27.0.0.41073-fex` FEX runner, CrossOver 27 Preview's Wine 11.17 and
D3DMetal 4. Before the proxy, the game reached the title and Xbox device-login
screen, while the log repeatedly printed
`[metal-shaderconverter] Warning: Unsupported: shadingrate`. With the FH6
profile installed, it reaches the same Xbox login and the warning is absent.
The game process loaded the game-folder proxy, the private runner alias, Apple's
D3DMetal framework, and the native Microsoft Visual C++ runtime together.

Xbox sign-in and entry into gameplay are still being validated. The unsupported
GPU dialog was passed with **Ignore**; an NVIDIA identity was not added to the
Steam launch options for this measurement.

## Why this is not the FH5 fix copied whole

The proxy is built from the audited GPL source already carried for FH5, which
itself derives from Highball's `tsshim` and the source preserved by
`Andytizer/fh5-crossover-steam-fix`. FH6 gets a separate compile-time profile.
It keeps the general fixes relevant to both games:

- shader-model fallback and the `SV_ShadingRate` rewrite;
- explicit `APPEND_ALIGNED_ELEMENT` offsets;
- depth-resolve, unused dual-source blend, and dual-source blend handling;
- narrow sparse BC texture promotion to ordinary committed storage (macOS 27 Metal workaround); and
- the physical-memory report used instead of Wine's much larger virtual-size
  number.

It intentionally does not enable FH5's 24-to-32-byte descriptor translation,
unwind guard or Xbox UDP proxy. No DLL from an external
release is copied into the game.

## Native Visual C++ runtime

Highball's FH6 recipe installs native `concrt140`. Its investigation of the
November 3 startup crash identified a race in Wine's built-in
`concurrent_vector` implementation. NotProton already detects the Microsoft
runtime shipped with this game and sets native-first overrides for
`concrt140`, `msvcp140` and the related runtime DLLs. The MacGameFix installer
does not duplicate or replace that policy; it prints that dependency after a
successful install.

## Reproducible MacGameFix layout

`fixes/install-fh6-fix.sh` performs and reverses the installation:

1. validates that `d3d12-fh6.dll` exports exactly what the selected runner's
   D3DMetal module exports;
2. makes `apd12.dll` locally from that runner's own D3DMetal DLL by changing
   its PE export name;
3. places the Windows alias and Unix-half link in the base runner and FH6's
   existing NotProton runner clone;
4. puts the discovery copy in the prefix and the source-built proxy in the game
   folder;
5. writes the native override only for `forzahorizon6.exe`; and
6. keeps displaced files and restores them byte for byte.

The base-runner alias is shared safely with FH5 through separate ownership
records. Removing either fix leaves the alias while the other still owns it.

## Frame pacing (2026-11-12)

The steadiest play so far comes from unlocking the frame rate in the game's own
settings and capping it with D3DMetal 4's `D3DM_MAX_FPS` (48 or 60) in the
launch options. Short stutters remain.

Measured with the car nearly still (1 km/h), cap in effect, Game Mode on for
the whole minute, from Metal's presentation telemetry:

| | |
| --- | --- |
| Frames in 60 s | 2,848, 47.47 FPS on average |
| Longest presentation interval | 95.83 ms (about 4.6 frames at 48 FPS) |
| One-second windows with an interval over 50 ms | 8 (66.67 to 95.83 ms); none over 100 ms |
| New shader compilations | none recorded |

These are aggregated windows, not single frames: they place a stall, they do
not name it. GPU time in the affected windows was no higher than in the others
(median of the window maxima 31.41 ms against 33.06 ms), which points at
work submission or synchronisation rather than GPU load, without ruling the GPU
out. The intervals between affected windows vary; nothing supports a fixed
period. An earlier slow phase (29 to 35 FPS for the first half minute) is a
separate effect: it coincided with a cold Mac and with Game Mode being paused
and switched off and on, and is not explained by either alone.

`D3DM_MAX_FPS` is a no-sooner-than interval (`presentDrawable:afterMinimumDuration:`),
and the MacBook Pro's ProMotion panel shows frames only at 240/n Hz (120, 80,
60, 48, 40...). On this Mac in September, with another D3DMetal 4 title, every
cap from 48 to 60 held 48 and a cap of 70 held 60. That is why 48 and 60 can
behave alike here; a cap above the rate to hold has not been tried with FH6.

The exception statistics of the dispatcher (`WINE_SOFTWARE_EXCEPTION_STATS`)
are on by default: only `=0` turns them off, and `=1` changes nothing. The
measurement above had them on. Whether turning them off changes the stutter has
not been measured.

Not known yet: which thread or wait holds the frame back. Candidates are an
exception burst, the bridge's own cost, contention on its counters, a runnable
thread not getting a core, a synchronisation wait, file or memory activity,
and thermal or scheduler changes. A diagnostic that records the dispatcher's
timings in-process is prepared outside MacGameFix and has not run on FH6. It
ships with nothing here. A system trace attached to FH6 earlier preceded a
critical-section hang and the game's own watchdog crash, so profilers on the
live game are weighed against that.

## Black near-LOD buildings, dual-source PSOs and Tokyo frame pacing (2026-12-06)

Measured on a MacBook Pro M5 Pro (48 GB, macOS 27.3, CrossOver Preview
`27.0.0.41303`, D3DMetal 4.0b3) driving in Tokyo at Ultra settings:

- **Black/glossy near-LOD building walls:** Buildings looked normal in the
  distance and flipped pitch-black up close across both Metal 4 and Metal 3 and
  every in-game quality level. On macOS 27, Metal misreads the smaller mip
  levels of sparse block-compressed textures whose base level is one block wide
  (diagnosed by `ineshd` in `highball-engine#35`). In FH6,
  `ID3D12Device10::CreateReservedResource2` allocates `4x4x1` `mips=3`
  `DXGI_FORMAT_BC7_UNORM_SRGB` (`fmt=99`) sparse textures for near-LOD wall
  shading. Promoting sparse BC1–BC7 textures with `Width <= 4 || Height <= 4`
  from `CreateReservedResource{,1,2}` to ordinary `CreateCommittedResource{,1,3}`
  `DEFAULT` storage and turning their `UpdateTileMappings` / `CopyTileMappings`
  calls into no-ops restored building wall colours immediately (`HB_TSSHIM_NARROW_SPARSE=0`
  disables; a positive integer overrides the threshold).
- **8 dual-source blend no-op PSOs:** D3DMetal 4.0b3 logged 8
  `ShaderIncompatibleWithDualSourceBlending` failures (`marking PSO(...) as no-op`)
  on every launch because `MGF_FH6_PROFILE=1` hardcoded `keep_dualsrc = 1`.
  Re-enabling `fix_dual_source()` eliminated all 8 failures (`HB_TSSHIM_DUALSRC_FIX=0`
  disables).
- **Tokyo Ultra GPU headroom & frame pacing:** Baseline (VSync on, 60 fps cap,
  controller vibration on, Steam overlay dylib loaded) averaged `44.7 fps` at
  `56.1%` GPU utilisation (`43.9%` idle). Disabling in-game Controller Vibration
  eliminated ~50 Hz synchronous `com.apple.corehaptics` calls from `winedevice.exe`,
  shrinking the `Frame Interval - GPU Walltime` gap from `7–10 ms` to `0.8–2.7 ms`
  and removing every-second `51–76 ms` spikes. Combined with VSync off (120 Hz cap),
  `STEAM_DYLD_INSERT_LIBRARIES=""`, Metal 4 default (~79–92 render encoders/fr vs
  ~120.5 on Metal 3 `D3DM_MTL4=0`), and a custom fan curve, Tokyo Ultra rose to
  `58.3 fps` average (`61–65 fps` mid-Tokyo, `49–56 fps` at 13k–16.8k draws/fr) at
  `90–91%` GPU utilisation.

## Open

- Find what holds the frame back in the stutters above, then fix that one
  thing, with one change at a time against the working baseline.
- CrossOver bottles: only the sign-in fix installs there, untested.
- FEX/Mullion and hardware beyond this Mac.

## Sources and credits

- **Gauthier Piarrette**, [Highball](https://github.com/gauthierpiarrette/highball):
  `tsshim`, the FH6 recipe and the native-`concrt140` crash diagnosis.
- **ineshd**, [Highball](https://gethighball.com) (`highball-engine#35`):
  root-cause diagnosis of the macOS 27 Metal narrow sparse block-compressed
  texture mip bug affecting FH6 building walls.
- **xvferxedd**, `fh5-d3dmetal-fix` (GPL-3.0), originally at
  `github.com/xvferxedd/fh5-d3dmetal-fix`, now offline: the preserved D3D12
  proxy source and FH6 extensions.
- **Andytizer**,
  [fh5-crossover-steam-fix](https://github.com/Andytizer/fh5-crossover-steam-fix),
  whose v1.0.1 preserves the source tree.
