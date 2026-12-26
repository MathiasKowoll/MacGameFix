# Launch options

The line to play with, in the game's launch options in Steam:

```
NOTPROTON_ENV_WINENCPU=8 D3DM_MAX_FPS=60 MGF_FH6_ROSETTA_PACER=60 NOTPROTON_ROSETTA_TRAP_BOOST=1 %command%
```

| Variable and value | What it does |
|---|---|
| `NOTPROTON_ROSETTA_TRAP_BOOST=1` | Needed. Turns on the priority plugin, which cuts scheduling waits while exceptions are handled under Rosetta. MacGameFix writes it itself when you install the improvement, and keeps the options you already had. Quit Steam first, or it cannot save them, and do not remove it afterwards. |
| `NOTPROTON_ENV_WINENCPU=8` | Shows the game 8 processors, so its engine starts fewer worker threads and the Mac runs cooler. |
| `D3DM_MAX_FPS=60` | Caps the frame rate (see Frame rate). |
| `MGF_FH6_ROSETTA_PACER=60` | Shortens the stop of 0.1 to 0.17 s the game makes every ten seconds or so (see Stutter). The number is not a setting to copy: it has to be tried on each Mac. `40` to `60` is the range that was played on this one. |

The first is needed and MacGameFix writes it. The other three are recommended: write them yourself, before `%command%`.

MacGameFix also writes `NOTPROTON_ENV_D3DM_VENDOR_ID=4318 NOTPROTON_ENV_D3DM_DEVICE_ID=10118 NOTPROTON_ENV_D3DM_DEVICE_DESCRIPTION="NVIDIA GeForce RTX 4070"`, so D3DMetal shows the game an NVIDIA GPU, as the Forza Horizon 5 fix does. Without it, build 498592 closed at startup on M5 Macs with **FHE21** (an `ACCESS_VIOLATION_READ` at address `0x10`, #231 and #245), and with it the game started (#245, 2026-12-03). The same crash came on an M4 Pro (#303). An M4 Max starts without it and plays the same with it, so every Mac gets it. A value you set yourself for one of the three stays as it is.

Where NotProton has MacGameFix's Ray tracing off row, MacGameFix also writes `NOTPROTON_MGF_DXR_OFF=1`: D3DMetal then shows the game no ray tracing (`D3DM_SUPPORT_DXR=0`). With ray tracing offered, turning it on in the game's Video settings saved it, and the game closed with **FHE21** at that start and every start after, until the setting was taken out of its saved settings (#282, on an M5 Pro with the NVIDIA identity above). Without it the game does not offer the setting and drops one already saved. The row can be switched off in the game's Compatibility page; MacGameFix keeps that choice when the fix is installed again.

With that line, DLSS in a performance mode and the game's own frame rate setting on unlimited, it was played on a MacBook Pro M4 Max: on 2026-11-16 with `40`, in the open world and in races, and the player saw a steady 60 frames a second; on 2026-11-17 with `60`, 43 minutes in the open world and in races, and the player noticed no stop.

On NotProton's runner for CrossOver Preview 41303, FH6's exception handling needs no variables of its own. Installing the improvement again takes out what earlier versions wrote for it (`NOTPROTON_ENV_WINE_SOFTWARE_EXCEPTION_CHAIN=1`, `NOTPROTON_ENV_WINE_SOFTWARE_ALU_BRIDGE=1`, `NOTPROTON_ENV_WINE_SOFTWARE_BRIDGE_RESUME=0` and `NOTPROTON_ENV_WINE_SOFTWARE_EXCEPTION_STATS=0`), each only while it still has the value MacGameFix gave it. On the 41073 and 41428 runners MacGameFix writes the first three, and `NOTPROTON_ENV_WINE_SOFTWARE_EXCEPTION_STATS=0` where you have not set it, and shows the improvement as half installed without the first three. On 41428 the game's D3D12 proxy turns that exception handling on without them as well; FH6 has not been played there without them.

On the 41303, 41428 and 41531 runners, on Rosetta, the improvement also adds FH6 to MacGameFix's shared row **Engine fixes**, on the game's Compatibility page in NotProton, and switches it on the first time: `NOTPROTON_MGF_ENGINE=1` goes in front of the launch options, so quit Steam before installing. The row's library arms three Wine fixes in FH6 alone, from outside `ntdll`: the threadpool's timer thread kept from spinning (without it, about 88,000 timer requests a second); the IPv4 options of the online sessions' socket, without which no session is joined; and the system calls and exceptions of the game's protection that Rosetta delivers on top of a thread being suspended, which otherwise hang or end that thread. Those runners keep NotProton's own `ntdll`, so the row is what carries them; FH6 was played that way on the 41303 runner, online included, on 2026-11-25. Leave it on.

The exception handling built into the improvement's `ntdll` (the chain that hands the game's protection its next deliberate invalid instruction without a trip through macOS) is now also in the game's D3D12 proxy, which can hook it into the `ntdll.dll` of CrossOver Preview 41303 and 41428, which NotProton ships. Played A/B on 2026-11-25 on the same route, it is what makes the game playable: with it 58 frames a second and 2.4% of seconds holding a frame over 100 ms; without it (`NOTPROTON_ENV_WINE_SOFTWARE_EXCEPTION_CHAIN=0`) 48 and 69%. On NotProton's runners for 41303 and 41428 that is how it comes: the improvement puts no `ntdll.dll` in the runner, the game's copy of it or the prefix, and the Wine modules leave the runner's to NotProton, so FH6 runs on NotProton's own `ntdll.dll`, with its Steam bridge, and the proxy's chain. Played that way on 2026-11-25, same route: 59.0 frames a second outside menus and loads, and 3.0% of seconds holding a frame over 100 ms, against 59.2 and 2.4% with the improvement's own `ntdll.dll`. Installing the improvement again takes out the `ntdll.dll` an earlier version put in. On the 41073 runner nothing changes.

# Frame rate

The steadiest play so far: set the frame rate to unlimited in the game's own video settings, and cap it with D3DMetal 4 instead, with one of these before `%command%` in the same launch options:

| Variable and value | What it does |
|---|---|
| `D3DM_MAX_FPS=48` | Caps the frame rate at 48. |
| `D3DM_MAX_FPS=60` | Caps the frame rate at 60. On a MacBook Pro's ProMotion display it may hold 48 all the same. |

Short stutters remain even so: with the car nearly still, a stop of 0.1 to 0.17 s every ten seconds or so. They are not shader compilation, the graphics settings or the online session. See Stutter.

### Reclaiming extra frames (Tokyo / Ultra)

Measured on a MacBook Pro M5 Pro (macOS 27.3, D3DMetal 4.0b3, Tokyo Ultra), GPU utilisation climbed from 56% (~45 fps) to 90–91% (52–65 fps) with three adjustments:

- **Controller vibration off (in-game):** while driving with a gamepad, Wine's `winedevice.exe` fires synchronous `corehaptics` rumble calls (~50/s), adding 7–10 ms of CPU wait per frame and 51–76 ms spikes every second. Turning Controller Vibration off in the game's settings cuts the frame-to-GPU gap to 0.8–2.7 ms and removes those spikes.
- **VSync off, frame rate set to 120 / unlimited (in-game):** avoids 14–16 ms missed-VSync stalls when a frame runs just past 16.67 ms.
- **Skip Steam's overlay library (`STEAM_DYLD_INSERT_LIBRARIES=""`):** Steam still injects its overlay dylib even when the overlay is switched off in settings, bridging every D3DMetal 4 frame through an extra Metal 3 pass. Clearing `STEAM_DYLD_INSERT_LIBRARIES` removes that pass.
- **Keep Metal 4 on (do not set `D3DM_MTL4=0`):** Metal 3 uses ~31% more render encoders per frame in Tokyo (~120 vs ~79–92) and drops GPU pace significantly in dense scenes.
- **Cooling:** either the fans at full speed (**Improvements › Fans**) or a manual fan curve keeps `thermalmonitord` from stepping the GPU down from Maximum to Medium performance state. On an 18-core M5 Pro, leaving `NOTPROTON_ENV_WINENCPU` unset also avoided CPU-starvation gaps that `=8` introduced.

# Stutter

The game's protection rewrites its own code all the time. Rosetta translates each rewritten piece again and keeps the translations in a store; when the store fills, Rosetta empties it in one go, and every thread that needs a translation waits meanwhile. That is the stop. Rosetta does the same with no game and no Wine: `tools/rosetta-store-stop/trapfreeze.c` in MacGameFix's source shows it. It is reported to Apple as FB25605182. Only a change in Rosetta takes the stop away; what follows makes it shorter. If you see the stop as well, a report of your own to Apple that names that number adds weight to it.

The FH6 `d3d12.dll` can make Rosetta empty the store more often, while it holds less, so each stop is shorter. It is off unless you ask for it, before `%command%`:

| Variable and value | What it does |
|---|---|
| `MGF_FH6_ROSETTA_PACER=60` | Runs a thread that keeps Rosetta's store small. The number is how much of the time it works, from 1 to 100. |
| `MGF_FH6_ROSETTA_PACER=60,4096` | The same, with the size in bytes of the code it runs each time (2048 to 65536; 4096 if left out). |

On NotProton's CrossOver Preview 41303, 41428 and 41531 tools on Rosetta the value can also be picked in the game's Compatibility page, under MacGameFix / Performance: **Rosetta stutter pacer**, with 60 marked as the one to start from. The row and a value typed in the launch options are the same setting: the row shows a typed value, and picking another one there replaces it.

There is no value that is right everywhere. It depends on the processor and has to be tried case by case: start in the range of `40` to `60`, play, and move it if the stops stay (try higher) or a fine, constant stutter appears (try lower). The measurements below are one MacBook Pro M4 Max.

Played on a MacBook Pro M4 Max on 2026-11-16, standing in the world, 75 to 90 seconds a value, the frame rate the same in all of them:

| Value | Stops of 0.1 s or more | Longest |
|---|---|---|
| off | 2 to 4 | 0.13 to 0.17 s |
| `15` | 12 | 0.13 s |
| `25` | 1 | 0.10 s |
| `40` | 1 | 0.10 s |
| `50` | 0 | 0.09 s |
| `65` | 0 | 0.08 s |
| `100` | 1 | 0.11 s, with a pause of 0.09 s every second |

More is not better. The thread takes the translator from the game's own threads, and from about `65` up the game's usual short pause, about 0.055 s every second or so, grows instead: at `100` it is worse than off. `40` to `50` is where the long stops go and the short pause barely changes (0.06 s). Another processor may want another value, a faster one most likely a lower one.

`60` was then played for a whole session on 2026-11-17, 43 minutes in the world and in races. The thread's own log met no stop of 0.05 s in it (the longest 0.047 s), three minutes sampled from outside showed no stop, and the player noticed none. The gaps between frames were not measured in that session, so how `60` compares with `40` on the short pause is not known.

To try values without starting the game again: with the variable set, write a file `pacer.txt` in the `mgf` folder of the game's prefix (`drive_c/mgf`), holding just the number, or the number and the size. The game reads it twice a second and uses it in place of the variable while the file is there. `fh6-pacer-<number>.log` in the same folder gets a line every ten seconds whose last figure is the longest stop the thread itself met, in millionths of a second.

A later session at `40` had races in it. Which stretches were races was not noted: two three-minute stretches in a row had no gap of 0.1 s or more, and others had gaps of 0.3 to 2.7 s, which a loading screen gives as well.

Only on Rosetta, only one run a value so far, and only one Mac.

# Engine sound

After a car switch, your car's engine sound, and the sound of its collisions, can come in minutes late. The game's copy protection keeps the code that loads those sounds encrypted, and every call decrypts it and encrypts it again. Rosetta has to translate that code anew each time, so loading one car's sounds takes far longer than on a PC. The fix now runs that code itself without handing it back to Rosetta (prsloan's work, from issue #261). It is on by default, both beside the game and by NotProton's plugins, on Rosetta only.

To switch it off, add `MGF_FH6_GUARDED_INTERP=0` to the launch options. To switch it while the game runs, write a file `interp.txt` holding just `0` or `1` in the `mgf` folder of the game's prefix (`drive_c/mgf`); the game reads it every second. With `MGF_FH6_GUARDED_INTERP_LOG=1` it writes its counts to `fh6-interp-<pid>.log` in that folder.

Many cars around you, in Tokyo's traffic for one, still slow it down: the game loads the sounds of the cars you pass before yours.

On the pause menu's tiled screen it once dropped the game to about 10 fps. The copy protection checks who calls some of its own code, and the fix used to call that code from MacGameFix's DLL, so the protection redid a check, with a hash, on every frame. Now the fix leaves those calls to the game itself, and that screen runs at the same 25 to 30 fps as without the fix.

To find a case like that, a file `interp-sites.txt` in the same `mgf` folder limits which encrypted functions the fix runs, by their address: lines `only <from> <to>` or `skip <from> <to>`, in hex. The game reads it every second, as it does `interp.txt`.

# Heat

Entering the world heats the Mac faster than macOS raises its fans. Near 75 °C macOS cuts the processor to less than half its speed for minutes, and the game stutters. The fans at full speed, `NOTPROTON_ENV_WINENCPU=8` and the frame-rate cap keep FH6 under that. From MacGameFix 2.1.1, with **Improvements › Fans** on, the helper runs the fans at full speed for every game, so they need no variable (`MGF_FANS=max` is no longer needed, and does no harm if it is still there). With MacGameFix 2.1.0, or while **Improvements › Fans** offers to update the helper, the fans run at full speed only for a game that asks: switch on *Max fan speed* in the game's NotProton options, under MacGameFix / Performance, or keep `MGF_FANS=max` in the line. The processor count and the cap are in the line above.

In the game's video settings, turn the upscaler (DLSS) on in a performance mode as well. It takes load off the graphics, and under macOS's limit that goes to the processor.

Measured on a MacBook Pro M4 Max, one run each, standing still: with all of it the performance cores stayed at 4.5 GHz instead of 1.8-2.3, and a frame took over 60 ms in 0-1 seconds of a minute instead of 27-59.

# Online

On the 41303, 41428 and 41531 runners the Engine fixes row keeps the game's network socket open (on 41073, the improvement's `ntdll`). Before, macOS refused two options the game sets on it, the game closed it, and no online session was ever joined.

The row's library arms its fixes through NotProton's plugin host, which NotProton has from 1.3.0. Without it, on the 41303, 41428 and 41531 runners on Rosetta nothing carries the row's three fixes: no online session is joined, the timer thread spins, and the game can freeze, its log ending in `err:virtual:virtual_setup_exception nested exception on signal stack` (seen on NotProton 1.2.9, 2026-12-02). MacGameFix then does not put the improvement in, and shows one already in place as half installed and says why. The plugin host is the missing part, and installing again does not add it: update NotProton to 1.3.0 or later.

If the open world still shows no other players, turn cross-play on in the game's settings. Played on 2026-11-15, Steam edition: with cross-play off the game held its session with Forza's server and showed nobody; with it on, it connected.

# Optional

Add these yourself if you want them; none is needed to play.

| Variable and value | What it does |
|---|---|
| `NOTPROTON_RAW_CONTROLLERS=0` | Keeps NotProton's usual controller handling instead of forcing direct access. Not an FPS improvement. |
| `NOTPROTON_GAME_MODE=0` | Starts the game without NotProton's Game Mode. Every measurement on this page was played with it; whether it changes anything here is not measured. |
| `NOTPROTON_ENV_WINE_SOFTWARE_EXCEPTION_STATS=0` | Turns the exception counters off. They are on by default, so `=1` changes nothing. Whether turning them off helps the stutter is not measured. |
| `NOTPROTON_ENV_WINE_DUALSTACK_IPV4_OPTIONS=0` | On the 41073 runner, turns the improvement's `ntdll` socket handling for Online off. Only to compare, or if the game does worse with it. On 41303 and 41428 it does nothing: the Engine fixes row does it. |
| `NOTPROTON_ENV_WINE_DIRECT_SYSCALL_DEFERRAL=0` | On the 41073 runner, turns the improvement's `ntdll` handling of system calls and exceptions that come during a suspend off. Only to compare. On 41303 and 41428 it does nothing: the Engine fixes row does it. |
| `MTL_HUD_ENABLED=1` | Shows the Metal HUD. |
| `MTL_HUD_LOG_ENABLED=1` | Asks for the HUD's text log. That log can be missing; `metalperftrace` is used beside it for now. |
| `HB_TSSHIM_NARROW_SPARSE=0` | Turns off the macOS 27 narrow sparse BC texture workaround (by default, 1-block-wide sparse BC1–BC7 textures with width or height ≤ 4 are allocated as ordinary committed storage so near-LOD painted building walls do not turn glossy pitch-black). A positive integer overrides the max width/height threshold (default `4`). |
| `HB_TSSHIM_DUALSRC_FIX=0` | Turns off the dual-source blend workaround (on by default to prevent 8 `ShaderIncompatibleWithDualSourceBlending` no-op PSO failures on D3DMetal 4.0b3). |

# After an update

If a CrossOver, NotProton or prefix update leaves the improvement partial, FH6 still starts but asks for Xbox sign-in again. Install the improvement again to put the fix back.

# By NotProton's plugins

On NotProton's CrossOver Preview 41303, 41428 and 41531 tools on Rosetta, with NotProton's plugin host, the improvement goes in as a NotProton plugin: the Game fix row loads it, and nothing is put in the game's folder, the prefix or the runner. For a game played with NotProton, MacGameFix puts it in this way only. Where the row cannot load it (the 41073 runner, a FEX tool, or a NotProton without its plugin host), MacGameFix does not put it in, and a copy an earlier version put in the prefix stays there and is updated there. Where the row can load it, such a copy moves into NotProton's plugins when MacGameFix installs the improvement again. In a CrossOver bottle MacGameFix puts nothing in: the improvement needs NotProton. Run by hand there, the installer puts in the Xbox sign-in fix alone, which is untested in a bottle. The hooks that make it loadable are by NotProton's author. FH6 was played this way on NotProton's 41303 runner from 2026-12-05. It was also played this way on the 41428 runner on 2026-12-12.
