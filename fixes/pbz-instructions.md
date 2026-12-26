# Launch options

The line to play with, in the game's launch options in Steam. Under NotProton MacGameFix installs the fix by the game's own row, and on NotProton's runner for CrossOver Preview 41531, 41428 or 41303, on Rosetta, it also switches on the Engine fixes row and, where NotProton loads a Windows DLL from a row, the Game fix row. It also asks MacGameFix to install its Pipeline cache plugin, and switches that one on too (see Shaders):

```
NOTPROTON_MGF_PIPELINE_CACHE=1 NOTPROTON_MGF_ENGINE=1 NOTPROTON_MGF_GAME_FIX=1 NOTPROTON_MGF_PBZ_DLLS_4115450=1 D3DM_SUPPORT_DXR=0 %command%
```

On any other NotProton runner, and on the FEX side of these, `NOTPROTON_MGF_PIPELINE_CACHE=1`, `NOTPROTON_MGF_ENGINE=1` and `NOTPROTON_MGF_GAME_FIX=1` are not there; without the Pipeline cache plugin the first is not there either. A fix installed before 2026-12-15 has `NOTPROTON_ROSETTA_PIPELINE_CACHE=1` (and on 41428 `NOTPROTON_ROSETTA_PIPELINE_CACHE_CLASSIC_ONLY=1`) instead of the first, until MacGameFix has put the plugin in and installs the fix again with Steam closed. A fix installed before 2026-12-08, the registry way, has no `NOTPROTON_MGF_PBZ_DLLS_4115450=1` either, until MacGameFix next installs it.

| Variable and value | What it does |
|---|---|
| `NOTPROTON_MGF_PIPELINE_CACHE=1` | The Pipeline cache plugin's row, on NotProton's 41531, 41428 or 41303 runner on Rosetta (see Shaders). Once the plugin is in, MacGameFix switches it on the first time Steam is closed and keeps the options you already had. Without it the game compiles its shaders again at every start. |
| `NOTPROTON_MGF_PBZ_DLLS_4115450=1` | Needed in NotProton when the fix is installed by its row (see Its own row). MacGameFix writes it. Without it the game quits on Wine's Visual C++ runtime and its menu video stays black. |
| `NOTPROTON_MGF_ENGINE=1` | Needed on NotProton's 41531, 41428 or 41303 runner on Rosetta (see Engine fixes row). MacGameFix writes it. Without it the game never opens a window. |
| `NOTPROTON_MGF_GAME_FIX=1` | On the same runner, where NotProton loads a Windows DLL from a row (see Raw input row). MacGameFix writes it. It loads the raw-input part; the game plays without it. |
| `D3DM_SUPPORT_DXR=0` | Needed for DLSS. With DLSS available the game closes as it loads a level, whatever upscaler is chosen; this keeps DLSS and stops that. Write it yourself, before `%command%`. |

If you would rather not use DLSS, `D3DM_ENABLE_METALFX=0` in its place turns DLSS off, and you choose TSR in the game. TSR ran better than DLSS in play, but that was not measured.

# Its own row

Under NotProton the fix is a row of the game's own, **Visual C++ runtime and H.264 decoder**, on its Compatibility page in NotProton. At each start NotProton copies MacGameFix's H.264 decoder into the game's prefix and loads it and Microsoft's Visual C++ runtime before Wine's. Leave it on. MacGameFix puts the row in NotProton's plugins folder before Steam has the game, and switches it on once the game is installed. A fix installed the registry way, as before 2026-12-08, stays so while it is whole; the next time MacGameFix installs it, from the window or to repair it, it goes in by the row. The row's way has not been played yet. In a CrossOver bottle the fix is the registry way, as it always was.

# Engine fixes row

On NotProton's runner for CrossOver Preview 41531, 41428 or 41303, on Rosetta, the fix also adds the game to MacGameFix's shared row **Engine fixes**, on its Compatibility page in NotProton, and switches it on the first time: `NOTPROTON_MGF_ENGINE=1` goes in front of the launch options, so quit Steam before installing. The row's library makes Rosetta look to this game alone like the CPU its copy protection checks for: CPUID shows CLFLUSHOPT, CLWB and RDPID, the last two are emulated, an access through a non-canonical address faults as on Windows, a CPUID Rosetta skips after self-modifying code is run, and x86 execution breakpoints work. That runner keeps NotProton's own `ntdll`, so the row is what gets the game past Denuvo there, and the Rosetta improvement is not needed; played that way on 2026-11-25. Leave it on. On other runners the fix asks for the same CPU in the prefix's registry, which only the Rosetta improvement's `ntdll` reads.

# Shaders

The game compiles about 66,000 Metal pipelines while it loads, about 8 GB of GPU code. Metal's own cache stops at about 1.1 GB a file, so without the pipeline cache some 40% of them are compiled again at every start, and the loading bar slows down from about 60%.

With the cache's first version, which kept Metal 4's pipelines too, the first start on the 41303 runner compiled everything once and kept it: on a MacBook Pro M4 Max that took about 15 minutes and wrote 7.9 GB. From the next start on, only the few pipelines the game had never asked for before were compiled (113 and 133 in the two starts measured, on 2026-11-20). That was the full mode, which the fix no longer uses (below).

Since 2026-12-15 the cache keeps only the pipelines D3DMetal makes through Metal's classic calls, on every runner. On the 41428 runner on Rosetta, with the build before the Pipeline cache plugin's in that mode, the first start kept 26,689 pipelines (3.3 GB), and the second compiled none of them and loaded in about 2 minutes instead of 5. The plugin's own build has not been played yet. On the 41303 runner this mode was not measured. We expect (not measured) that the shaders the game makes through Metal 4 are compiled again at every start, as without the cache.

- The cache is MacGameFix's NotProton plugin **Pipeline cache**, not part of this fix. The fix asks MacGameFix for it, and MacGameFix installs it the next time Steam and NotProton are closed (Install All in MacGameFix's NotProton plugins does it too). Its row is then on every game's Compatibility page in NotProton, off until it is switched on for a game, and MacGameFix switches it on for this one the first time Steam is closed. A plugin you removed is not put back by installing the fix again. MacGameFix 2.1.0 does not install it.
- The cache is in your user cache folder, `notproton-rosetta/pipelines/PBZ_exe/`, in a folder for each GPU, macOS version and D3DMetal build. Each folder is limited to 10 GB, and every game's folders together to 20 GB: past that, the game used least recently loses its folder first.
- After a macOS update, on another GPU or with another D3DMetal (another runner, or another GPTK chosen), the cache starts over in a folder of its own, because the compiled code is not valid there. The first start after such a change is a slow one again. At that start the older folders are deleted, except the most recently used one for the same GPU and macOS, so two runners used in turn keep theirs: up to about 20 GB in all.
- Removing the fix leaves the Pipeline cache row and the cache folder as they are; switch the row off in NotProton, or remove the plugin, to play without it.
- The cache leaves the pipelines D3DMetal makes through Metal 4 to Metal, on every runner, 41303's too, where until 2026-12-15 the fix kept them as well. With the cache's first version, which kept Metal 4's, the game fell over twice on the 41428 runner while compiling its shaders (2026-12-12).
- On the FEX side of the 41428 runner the row is not offered.
- A fix installed before 2026-12-15 had a row of its own for the cache, **Rosetta pipeline cache**, and its switch in the launch options. They stay, and keep the cache working, until MacGameFix has put the Pipeline cache plugin in; then the fix reads half, and installing it again with Steam closed takes both out, and the plugin's row takes their place. From the MacGameFix after 2.1.0, while a plugin file other than the plugin's own loads the cache's library (that row, or one you wrote yourself), MacGameFix leaves the plugin out, so the game's page does not get two switches for the cache. A row or a switch you put in yourself stays, and on the 41428 runner `NOTPROTON_ROSETTA_PIPELINE_CACHE_CLASSIC_ONLY=1` stays beside a `NOTPROTON_ROSETTA_PIPELINE_CACHE=1` you put in yourself while the library in NotProton's plugins folder is a build from before 2026-12-15, which would otherwise keep Metal 4's pipelines too.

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

From MacGameFix 2.1.1, with **Improvements › Fans** on, the fans run at full speed for every game, so they need no variable. `MGF_FANS=max` is no longer needed, and does no harm if it is still there. With MacGameFix 2.1.0, or while **Improvements › Fans** offers to update the helper, the fans run at full speed only for a game that asks: switch on *Max fan speed* in the game's NotProton options, under MacGameFix / Performance, or add `MGF_FANS=max` to the launch options.

# After an update

If a NotProton or prefix update leaves the fix partial, install it again, with Steam closed. With the fix kept applied, MacGameFix does it by itself, by the row, once Steam and NotProton are closed. Removing the fix also needs Steam closed where the fix switched something on in the launch options: with Steam open nothing is changed. A removal leaves `NOTPROTON_MGF_PBZ_DLLS_4115450=1` and `NOTPROTON_MGF_ENGINE=1` in the launch options when MacGameFix switched them on before the fix was installed; with the rows gone they do nothing.
