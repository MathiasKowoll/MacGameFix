# Pipeline cache for Phantom Blade Zero

Phantom Blade Zero compiles about 66,000 Metal pipelines as it loads. D3DMetal keeps its
own DXIL translation, but the GPU code Metal compiles from it goes to Metal's system cache,
`<user cache>/<bundle>/com.apple.metal/<GPU>/functionsN.data`, and each of those files stops
at about 1.11 GB. PBZ's pipelines need about 8 GB, so every start found the file full and
compiled roughly 40% of them again.

`rosetta_pipeline_cache.mm` and `pipeline_cache.mm` are a plugin NotProton loads into a
Rosetta game's processes when its switch, `NOTPROTON_ROSETTA_PIPELINE_CACHE=1`, is in the
game's launch options. It waits until D3DMetal asks Metal for a device, then keeps every
pipeline D3DMetal compiles, and looks each pipeline up there before Metal compiles it. What
it keeps stops at `NOTPROTON_ROSETTA_PIPELINE_CACHE_MAX_MB` (10240) per folder.

## The folder

`<user cache>/notproton-rosetta/pipelines/<exe>/<GPU>-macos<major.minor.patch>-d3dm<D><I>/`,
where `D` and `I` are the first 8 hex digits of the LC_UUID of the D3DMetal image that started
the cache and of the image holding `IRCompilerSetTargetTriple` (libmetalirconverter). These are
the inputs that change the IR D3DMetal hands to Metal; D3DMetal's own cache keys on the same
ones (its `version.bin`). The macOS version is `NSProcessInfo.operatingSystemVersion`, as
D3DMetal reads it, not the build. For example
`PBZ_exe/Apple_M4_Max-macos27.3.0-d3dm8e9588fc682d9697/`. In it:

- `manifest.json`: schema 1, the plugin, exe, GPU, macOS version and build, D3DMetal's path
  and UUID, the IR converter's UUID, the arch, the mode (`full` or `classic only`), when the
  folder was made and last used, and the bytes kept. Written as a temporary file and renamed, at start and when the game ends.
- `.inuse`: every process using the folder holds a shared `flock` on it for as long as it
  lives.
- `archive-<pid>-<n>.bin`: what Metal 4's compiler captured, written every 2,000 pipelines
  and when the game ends; the two most recent sessions' are kept. Full mode only (below).
- While a file is written it is `<name>.part` (Metal's own temporary is a `<UUID>.metallib`),
  and `manifest.json.tmp-<pid>`. A start removes those of processes that are gone, and a
  `.metallib` once it is 10 minutes old; another process of the same exe may be writing.
- `classic/<xx>/<key>-<pid>-<n>.bin`: one archive per pipeline made through the classic calls.

At start the other folders of the same exe go to `pipelines/.trash/` (renamed, which is
instant) and are deleted on a background thread: all but the most recently used one with a
manifest for the same GPU and macOS version, used within 30 days, which is kept so that two
runners used in turn do not start over each time. A folder another process holds in use is
left. Folders of the first cache, which have no manifest (`<GPU>-Version_...`), go too.
Nothing outside `pipelines/` is touched. The folder itself starts over (to the trash) when its
manifest names another macOS build: the key has the version only, as D3DMetal's has, but the
GPU compiler can change with the build alone, as between two betas.

The cache writes only on the D3DMetal builds it is meant for: 4.0b3 (x86_64,
`4418EC47-C3F0-3285-A056-15D87D785FFE`), played with the first version, and 4.0b4 (x86_64
`8E9588FC-7832-3849-9E77-EF3F68CE3AC8`, arm64 `2F5B0986-3A8C-35FB-9C4E-9F1F9EEA4519`), where the
first version failed and this one has run only in a test harness. On any other it only looks up,
and says so in the log; `NOTPROTON_ROSETTA_PIPELINE_CACHE_WRITE_ANY=1` writes anyway. As that
build's folder is written only by such a run, a lookups-only start in practice uses no cache, and
it moves and deletes nothing: other folders stay until a start that writes.

## Two modes

The plugin has a full mode and a classic-only mode. The folder is the same for both.

- **Full mode**, the default: the classic calls' cache and the Metal 4 cache, as described above.
- **Classic-only mode**, with `NOTPROTON_ROSETTA_PIPELINE_CACHE_CLASSIC_ONLY=1` beside the switch
  (the switch's name with `_CLASSIC_ONLY`). The plugin probes and hooks no Metal 4 compiler, makes
  no serializer, loads no Metal 4 archive and writes none, also not when the game ends. It does not
  remove older sessions' `archive-*.bin` files either: those already in the folder stay as they
  are, unless the whole folder goes to the trash by the rules above. It keeps the classic calls'
  cache, the folder, its manifest (which says `classic only`), `.inuse`, the pruning of the other
  folders, the cap, the leftover cleanup and the gpuarchiver sweep. The cap counts the classic
  pipelines only: the `archive-*.bin` files left in the folder are not in it, as nothing in this
  mode removes them, and counted they could keep every classic pipeline out. The manifest's
  `archive_bytes` still gives their size, so the folder can hold up to 10 GB of classic pipelines
  plus those files. The start log says `classic only (Metal 4 archives disabled)`, and the end
  still prints its summary.

`install-pbz-fix.sh` picks the mode by runner: the full mode on 41303, the classic-only mode on
41428 on Rosetta when the library beside it has the mode (the variable's name is in the file), and
no cache on 41428's FEX side. When the game moves between the two runners, an install takes out
what the journal says an earlier install put in and puts in that runner's switches.

The classic-only mode comes from PR 392 by tlzxsun, which was written against the first version
of this code and is merged here into the second.

What tlzxsun reported (their measurements, not repeated here): PBZ on an M5, macOS 27.2.1,
CrossOver Preview 41428 CrossArch with its arm64 D3DMetal 4.0b4, through a CrossOver setup of
their own. With the first version's full mode the precompile stalled at 68-69% with a worker in
`flush_serializers`, and they saw XPC interruptions, "Failed to generate machO" and crashes of
Metal's compiler service in `MTLCompilerObject::generateMachO`. In classic-only mode the precompile
finished, the next start was quick, play was smooth and the game exited with 0. 26,632 to 26,636
classic files were kept, and three starts counted 27,680, 27,674 and 29,734 classic pipelines made
with archives supplied.

What that shows: on that setup, leaving Metal 4 alone avoided the stall and the compiler crashes,
and the classic cache was used. What it does not show: how the game runs on NotProton's 41428
Rosetta side, where D3DMetal is the x86_64 build inside the game, as this installer sets it up;
that has not been played. It does not show how many compiles the classic archives saved, either:
Metal can still compile a pipeline it is given archives for, so the counter is of pipelines made
with archives supplied. And it says nothing of this version's full mode on 41428, which keeps
Metal 4 writes apart from compiles and has not been played there. Inferred, not measured: D3DMetal
4.0b4 makes most of its render pipelines through Metal 4 (above), so in classic-only mode those are
compiled again at every start, as without the cache.

## Measured

On 2026-11-20 with the NotProton runner for CrossOver Preview 41303 (D3DMetal 4.0b3),
Rosetta side, M4 Max, macOS 27.2.1 (build 26B131):

| | Before (Metal's cache only) | First start with the plugin | Second start with the plugin |
|---|---|---|---|
| Pipelines compiled | ~40% again on every start | 65,685 (all) | 113 (0.17%), new to that session |
| Plugin cache | — | 7.9 GB in ~15 min | +11 MB |
| Game's memory | — | up to 14 GB | 13 GB |

Metal's five files stayed at their cap throughout; no `gpuarchiver` folders were left
behind, and no half-written archive.

On 2026-12-12 with the runner for Preview 41428 (D3DMetal 4.0b4), same Mac and macOS, the
first version of this code failed. D3DMetal 4.0b4 makes most of its render pipelines through
Metal 4's compiler (5,650 to 40,272 a session, against 15 on 4.0b3). The game crashed (Wine's
"Exception c0000005 in system thread", then exit status 5) or stopped at about 69% of its
compile, and one session left 21,716 `gpuarchiver-*` folders (9.4 GB) in three minutes. The
folder also still held 41303's pipelines, 10,739 MB that no 4.0b4 pipeline could hit, so the cap
was reached at start. `install-pbz-fix.sh` stopped switching the cache on for 41428.

## What changed from the first version, and why

- **Metal 4 writes are kept apart from compiles.** A standalone probe that does what the first
  version did, writing a serializer (`serializeAsArchiveAndFlushToURL`) while other threads
  compile through its compiler, crashed in 9 of 9 runs, arm64 and Rosetta: SIGSEGV at 0x30 in
  libdispatch's `dispatch_data_create_map`, from `-[_MTLBinaryArchive newArchiverIdWithBinaryKey:...]`,
  on `com.apple.MTLCompilerConnectionQueue`. Under Wine that thread has no TEB, and a fault there
  ends the process or leaves it waiting. With a reader/writer lock, compiles shared and the write
  exclusive, 4 of 4 runs were clean. The plugin now holds a lock of that kind around every Metal 4
  compile and every write.
- **Writes run on a queue of their own**, one at a time, never on a thread D3DMetal compiles on.
  When a Wine thread faults in a unix call, Wine returns to the Windows side without unwinding
  (Unreal catches it in `CreatePipelineState`, as the 41428 logs show, and goes on), so a lock held
  on such a thread would stay taken. A compile thread only asks for a write once 2,000 pipelines
  were captured, and the write checks the count again, so one write follows a threshold. A
  serializer that captured nothing is not written: that was the alternating "Nothing to
  serialize" in the 41428 logs. A compile that ended that way leaves its hold on the lock, and the
  next compile on the same thread, which starts from a frame above it, lets it go.
- **No wait is without end.** A write waits at most 10 s for the compiles in progress (all of
  them wait behind it meanwhile), and is tried again 2,000 pipelines later; after three such waits
  no more writes are made that session. A compile waits at most 60 s for a write, and then
  compiles stop waiting and the writes stop. At the end the write waits 2 s for compiles, and the
  end waits at most 30 s for it.
- **Only D3DMetal's Metal 4 compilers** get a serializer and the archives, as only D3DMetal's
  classic calls were cached already. MetalFX makes pipelines in the game's process too.
- **Classic captures run on two serial queues.** Past 4,096 waiting, new ones are dropped and
  counted (they are compiled and kept another time), so a Metal call that never returns cannot
  pile work up without end. The first version had no limit, and on 41303 it kept all 65,685 of
  PBZ's pipelines in one start; with 256, half of a test harness's 600 were dropped.
- **The gpuarchiver sweep** no longer waits for a capture that has been in Metal's hands for
  over 5 minutes, counted on a clock that stops while the Mac sleeps, and also runs after every
  Metal 4 write. The minute's margin stays, as other processes write to the same folders.
- **The folder is keyed on D3DMetal's build**, with a manifest and pruning (above). The cap now
  counts the Metal 4 archives as well as `classic/`.
- **The writer is gated by D3DMetal's UUID** (above).
- All the state the hooks read is set up before they go in.

For tests only, `NOTPROTON_ROSETTA_PIPELINE_CACHE_TEST_ROOT` (an absolute path) puts the whole
cache in another folder, and `NOTPROTON_ROSETTA_PIPELINE_CACHE_FLUSH_EVERY` writes Metal 4
archives every so many pipelines instead of 2,000.

## Tested outside the game

On 2026-12-14 (M4 Max, macOS 27.3, build 26C62), with a harness that inserts the built library
as NotProton does and a stand-in for D3DMetal at a path with `/D3DMetal/` in it. The stand-in
compiles 3,000 Metal 4 pipelines (a quarter of them render) and 600 classic compute pipelines on
16 threads, and the cache writes every 100 pipelines, 27-28 writes a run:

- The first version of this code crashed in all 4 runs (2 arm64, 2 x86_64 under Rosetta), each
  within 2 s, at the same place as the probe.
- This version ran 16 times (4 cold and 4 warm runs per arch) with no crash or hang and no failed
  write. A write took 0.08-0.38 s, and all Metal 4 compiles waited for it. With the default
  2,000, 3 writes a run, the largest took 1.8-2.2 s (2 runs per arch).
- On the warm runs, with Metal's own cache emptied first, 2,552-2,584 of the 3,000 Metal 4
  pipelines took under 2 ms; most of the others had waited for a write. Every classic pipeline
  kept on the cold run was found again. No classic pipeline was dropped at the backlog limit.
- About 600 `gpuarchiver-*` folders, the run's last minute, were left at exit. The next start,
  70 s later, removed them.
- Pruning, against fake sibling folders, did as described above. The one held by another process
  was left, and the current folder, with a manifest of another macOS build, started over. A run on
  an unknown D3DMetal without `_WRITE_ANY` wrote nothing. Leftovers named after a live process
  stayed, those of a gone one went, and a `.metallib` went only when old.
- Not tested: a capture stuck for over 5 minutes, a write or compile that times out, and a hold
  left by a fault, which only Wine causes.

Compiles with the cache on took 29-42 ms each against 6-8 ms with it off, also with only 3
writes in the run. The serializer's capture seems to cost that rather than the lock; that was not
measured cleanly, and its cost in the game is not measured. The new version has not been played
yet. `install-pbz-fix.sh` switches the full mode on on 41303, as it did the first version, and the
classic-only mode on 41428 on Rosetta.

On 2026-12-15, same Mac and harness, the classic-only mode: per arch, 2 cold runs (the second
with `classic/` and Metal's cache emptied) and 2 warm runs (Metal's cache emptied first), with
`_WRITE_ANY=1`. Before the second cold run three dummy `archive-*.bin` files of three sessions,
which the full mode would try to load and prune, were put in the folder:

- All 8 runs exited with 0. Each start logged the classic-only line, and no run logged a Metal 4
  write, load, prune or compile through the cache; the summary counted 0 Metal 4 pipelines through
  the cache and 0 archives written. The harness's own Metal 4 compiler had no serializer.
- Each cold run kept all 600 classic pipelines; each warm run made all 600 with archives, and none
  was compiled or kept again.
- The dummies' bytes and modification times were the same after the four runs, and the manifest
  said `classic only`.
- Then a 30 MB dummy archive went in, `classic/` was emptied and the cap was set to 20 MB
  (`NOTPROTON_BRIDGE_PIPELINE_CACHE_MAX_MB=20`): the run kept all 600 classic pipelines (8.3 MB)
  and logged no cap line, so the archives left in the folder are not in the cap. The manifest's
  `archive_bytes` said 31.5 MB. That run was not repeated with a build that counts them.
- The stand-in's Metal 4 compiles took 5.9-7.0 ms each, against 32-54 ms in the full mode's runs
  below.

The full mode, run again after the change (one cold and one warm run per arch, writes every 100
pipelines): exit 0, 27 writes a run, no failed write; the warm runs had 2,584 (arm64) and 2,574
(x86_64) of 3,000 Metal 4 pipelines in under 2 ms and all 600 classic ones made with archives. Its
manifest said `full`.

## Where it comes from

NotProton's `experiments/fex-d3dmetal-bridge` at commit 4c8b173 (Mathias Kowoll, GPL-3.0),
the same author as this repository. MacGameFix's copy is now the source and has diverged from
that commit as described above. `../build-pbz-pipeline-cache.sh` builds it; its output no longer
matches the experiment's build (389defc2...).

## Where it goes

`../install-pbz-fix.sh`, for a NotProton prefix only, copies the signed library to
`~/Library/Application Support/notproton/plugins/notproton-rosetta-pipeline-cache.dylib`,
writes the descriptor `rosetta-pipeline-cache.conf` beside it if there is none, and adds
`NOTPROTON_ROSETTA_PIPELINE_CACHE=1` to PBZ's Steam launch options (`../steam-launch-options.pl`),
with `NOTPROTON_ROSETTA_PIPELINE_CACHE_CLASSIC_ONLY=1` beside it on 41428 on Rosetta, and neither on
41428's FEX side. A CrossOver bottle gets none of this: CrossOver has no way to load the
plugin.
