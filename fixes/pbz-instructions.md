# Launch options

The line to play with, in the game's launch options in Steam. Under NotProton MacGameFix installs the fix by the game's own row, and on NotProton's runner for CrossOver Preview 41428 (or 41303), on Rosetta, it also switches on the Engine fixes row and, where NotProton loads a Windows DLL from a row, the Game fix row:

```
NOTPROTON_ROSETTA_PIPELINE_CACHE=1 NOTPROTON_MGF_ENGINE=1 NOTPROTON_MGF_GAME_FIX=1 NOTPROTON_MGF_PBZ_DLLS_4115450=1 D3DM_SUPPORT_DXR=0 %command%
```

On the 41428 runner on Rosetta, `NOTPROTON_ROSETTA_PIPELINE_CACHE_CLASSIC_ONLY=1` is there too, and on its FEX side the cache's switches are not. On any other NotProton runner, `NOTPROTON_MGF_ENGINE=1` and `NOTPROTON_MGF_GAME_FIX=1` are not there. A fix installed before 2026-12-08, the registry way, has no `NOTPROTON_MGF_PBZ_DLLS_4115450=1` either, until MacGameFix next installs it.

| Variable and value | What it does |
|---|---|
| `NOTPROTON_ROSETTA_PIPELINE_CACHE=1` | Needed in NotProton, except on the FEX side of its 41428 runner (see Shaders). Turns the pipeline cache on. MacGameFix writes it itself when you install the fix and keeps the options you already had. Quit Steam first, or it cannot save them, and do not remove it afterwards: without it the game compiles its shaders again at every start. |
| `NOTPROTON_ROSETTA_PIPELINE_CACHE_CLASSIC_ONLY=1` | Only on NotProton's 41428 runner on Rosetta (see Shaders). MacGameFix writes it beside the cache's switch, and takes it out again when the game goes back to the 41303 runner. The cache then keeps the classic pipelines only and leaves Metal 4 alone. |
| `NOTPROTON_MGF_PBZ_DLLS_4115450=1` | Needed in NotProton when the fix is installed by its row (see Its own row). MacGameFix writes it. Without it the game quits on Wine's Visual C++ runtime and its menu video stays black. |
| `NOTPROTON_MGF_ENGINE=1` | Needed on NotProton's 41428 or 41303 runner on Rosetta (see Engine fixes row). MacGameFix writes it. Without it the game never opens a window. |
| `NOTPROTON_MGF_GAME_FIX=1` | On the same runner, where NotProton loads a Windows DLL from a row (see Raw input row). MacGameFix writes it. It loads the raw-input part; the game plays without it. |
| `D3DM_SUPPORT_DXR=0` | Needed for DLSS. With DLSS available the game closes as it loads a level, whatever upscaler is chosen; this keeps DLSS and stops that. Write it yourself, before `%command%`. |

If you would rather not use DLSS, `D3DM_ENABLE_METALFX=0` in its place turns DLSS off, and you choose TSR in the game. TSR ran better than DLSS in play, but that was not measured.

# Its own row

Under NotProton the fix is a row of the game's own, **Visual C++ runtime and H.264 decoder**, on its Compatibility page in NotProton. At each start NotProton copies MacGameFix's H.264 decoder into the game's prefix and loads it and Microsoft's Visual C++ runtime before Wine's. Leave it on. MacGameFix puts the row in NotProton's plugins folder before Steam has the game, and switches it on once the game is installed. A fix installed the registry way, as before 2026-12-08, stays so while it is whole; the next time MacGameFix installs it, from the window or to repair it, it goes in by the row. The row's way has not been played yet. In a CrossOver bottle the fix is the registry way, as it always was.

# Engine fixes row

On NotProton's runner for CrossOver Preview 41428 (or 41303), on Rosetta, the fix also adds the game to MacGameFix's shared row **Engine fixes**, on its Compatibility page in NotProton, and switches it on the first time: `NOTPROTON_MGF_ENGINE=1` goes in front of the launch options, so quit Steam before installing. The row's library makes Rosetta look to this game alone like the CPU its copy protection checks for: CPUID shows CLFLUSHOPT, CLWB and RDPID, the last two are emulated, an access through a non-canonical address faults as on Windows, a CPUID Rosetta skips after self-modifying code is run, and x86 execution breakpoints work. That runner keeps NotProton's own `ntdll`, so the row is what gets the game past Denuvo there, and the Rosetta improvement is not needed; played that way on 2026-11-25. Leave it on. On other runners the fix asks for the same CPU in the prefix's registry, which only the Rosetta improvement's `ntdll` reads.

# Shaders

The game compiles about 66,000 Metal pipelines while it loads, about 8 GB of GPU code. Metal's own cache stops at about 1.1 GB a file, so without the pipeline cache some 40% of them are compiled again at every start, and the loading bar slows down from about 60%.

With the cache, the first start compiles everything once and keeps it: on a MacBook Pro M4 Max that took about 15 minutes and wrote 7.9 GB. From the next start on, only the few pipelines the game has never asked for before are compiled (113 and 133 in the two starts measured, on 2026-11-20), and the game loads quickly.

- The cache is in your user cache folder, `notproton-rosetta/pipelines/PBZ_exe/`, in a folder for each GPU, macOS version and D3DMetal build. Each folder is limited to 10 GB.
- After a macOS update, on another GPU or with another D3DMetal (another runner, or another GPTK chosen), the cache starts over in a folder of its own, because the compiled code is not valid there. The first start after such a change is a slow one again. At that start the older folders are deleted, except the most recently used one for the same GPU and macOS, so two runners used in turn keep theirs: up to about 20 GB in all.
- Removing the fix takes the launch option out, but leaves the cache folder where it is.
- On NotProton's 41428 runner on Rosetta the fix turns the cache on in its classic-only mode: `NOTPROTON_ROSETTA_PIPELINE_CACHE_CLASSIC_ONLY=1` goes in beside the cache's switch. The cache then keeps the pipelines D3DMetal makes through Metal's classic calls and leaves those it makes through Metal 4 to Metal. So, we expect (not measured), the shaders it makes through Metal 4 are still compiled again at every start, as without the cache. With the cache's first version the game fell over twice there while compiling its shaders, about a minute into the start; with the switch off it compiled and played for 8 minutes (2026-12-12). In classic-only mode the game compiled, played and quit cleanly for another player, on 41428 with its arm64 D3DMetal through their own CrossOver setup (PR 392). It has not been played on NotProton's Rosetta side yet.
- On the FEX side of the 41428 runner the fix does not turn the cache on, and installing it takes out a switch an earlier install put in.
- When the game moves between the 41303 and 41428 runners, install the fix again with Steam closed: it puts in the switches that runner takes and takes out those it does not. A switch you put in yourself stays.

# Raw input row

On the same runner, where NotProton loads a Windows DLL from a row, the fix also switches on MacGameFix's shared row **Game fix** for the game the first time: `NOTPROTON_MGF_GAME_FIX=1` goes in front of the launch options, so quit Steam before installing. It loads a DLL that keeps Wine's rescan of the raw input devices off the game's thread. In three runs on 2026-12-10 the game's calls for the device list that took 1 ms or longer were 0.6 to 1.4 a minute with it, against 26 a minute without it. Whether play as a whole is smoother was not measured. Switch the row off in NotProton to play without it; the fix stays installed.

If Steam was open when the fix was installed over an earlier install, the DLL is in place and the row is off: the fix reads partial until you quit Steam and install it again.

# CrossOver

The pipeline cache works in NotProton only: CrossOver has no way to load it. In a CrossOver bottle the rest of the fix is installed, and the game keeps compiling part of its shaders at every start. The raw-input part is not installed in a bottle either: only NotProton's Game fix row loads it.

# Optional

Add these yourself if you want them; none is needed to play.

| Variable and value | What it does |
|---|---|
| `MTL_HUD_ENABLED=1` | Shows the Metal HUD. |
| `MGF_RAWINPUT_FIX=0` | Keeps the raw-input part's thread from calling; the DLL still loads and writes its log. For comparing play with and without it. |

The fans need no variable: with **Improvements › Fans** on in MacGameFix, they run at full speed for every game. `MGF_FANS=max` is no longer needed, and does no harm if it is still there.

# After an update

If a NotProton or prefix update leaves the fix partial, install it again, with Steam closed. With the fix kept applied, MacGameFix does it by itself, by the row, once Steam and NotProton are closed. Removing the fix also needs Steam closed where the fix switched something on in the launch options: with Steam open nothing is changed. A removal leaves `NOTPROTON_MGF_PBZ_DLLS_4115450=1` and `NOTPROTON_MGF_ENGINE=1` in the launch options when MacGameFix switched them on before the fix was installed; with the rows gone they do nothing.
