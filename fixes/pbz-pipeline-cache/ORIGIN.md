# Pipeline cache for Phantom Blade Zero

Phantom Blade Zero compiles about 66,000 Metal pipelines as it loads. D3DMetal keeps its
own DXIL translation, but the GPU code Metal compiles from it goes to Metal's system cache,
`<user cache>/<bundle>/com.apple.metal/<GPU>/functionsN.data`, and each of those files stops
at about 1.11 GB. PBZ's pipelines need about 8 GB, so every start found the file full and
compiled roughly 40% of them again.

`rosetta_pipeline_cache.mm` and `pipeline_cache.mm` are a plugin NotProton loads into a
Rosetta game's processes when the row that loads it is on for the game: the row of MacGameFix's
NotProton plugin "Pipeline cache", `NOTPROTON_MGF_PIPELINE_CACHE`, on every game's page since
2026-12-15 (`../notproton-plugins.json`). It waits until D3DMetal asks Metal for a device, then keeps every
classic pipeline D3DMetal compiles, and looks each pipeline up there before Metal compiles it.
What it keeps stops at `NOTPROTON_ROSETTA_PIPELINE_CACHE_MAX_MB` (10240) per folder and at
`NOTPROTON_ROSETTA_PIPELINE_CACHE_TOTAL_MAX_MB` (20480) for every folder together (below).
`NOTPROTON_ROSETTA_PIPELINE_CACHE=0` keeps it off where it is loaded.

A game that does not use D3DMetal gets nothing from it (static): the cache starts only on
`MTLCreateSystemDefaultDevice` or `MTLCopyAllDevices` called from an image whose path has
`/D3DMetal` in it, and every classic and Metal 4 call it caches is filtered by its caller the
same way. A game on DXVK/MoltenVK, wined3d or DXMT loads the library, whose three interposers
pass through, and makes no folder. A D3DMetal build outside the known list below, such as the
D3DMetal 3 in CrossOver 26 and in 41428's `apple_gptk3` (`9EA3950A-A93F-35BD-8B03-2BF9DC7A1FA4`,
x86_64, measured with `dwarfdump --uuid`), gets lookups only, which in practice is no cache.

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
  folder was made and last used, the bytes and classic pipelines kept, the batch size, and the
  session: its pid, when it started, and how it ended (`running`, `cleanly`, or `cut off` by
  `_exit`). Written as a temporary file and renamed: at start, every 30 s when a count moved,
  and when the game ends. A start that finds `running` says the last session did not reach its
  end. A start counts what is on disk, not what the manifest says.
- `.inuse`: every process using the folder holds a shared `flock` on it for as long as it
  lives.
- `archive-<pid>-<n>.bin`: what Metal 4's compiler captured, written every 2,000 pipelines
  and when the game ends; the two most recent sessions' are kept. Full mode only (below).
- While a file is written it is `<name>.part` (Metal's own temporary is a `<UUID>.metallib`),
  and `manifest.json.tmp-<pid>`. A start removes those of processes that are gone, and a
  `.metallib` once it is 10 minutes old; another process of the same exe may be writing.
- `classic/<xx>/batch-<pid>-<n>.bin`: up to 16 pipelines made through the classic calls, with
  `batch-<pid>-<n>.keys` beside it, the keys it holds (one per line). A start files the `.bin`
  under those keys, and removes a `.bin` or `.keys` left without the other by a process that is
  gone. `classic/<xx>/<key>-<pid>-<n>.bin`: one pipeline, as written before 2026-12-15 and still
  when a pipeline is kept the old way (below). Both kinds are read.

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

- **Classic-only mode**, the default on every D3DMetal build since 2026-12-15 (until then it was
  asked for with `NOTPROTON_ROSETTA_PIPELINE_CACHE_CLASSIC_ONLY=1`, which still says it whatever
  else is set). The plugin probes and hooks no Metal 4 compiler, makes
  no serializer, loads no Metal 4 archive and writes none, also not when the game ends. It does not
  remove older sessions' `archive-*.bin` files either: those already in the folder stay as they
  are, unless the whole folder goes to the trash by the rules above. It keeps the classic calls'
  cache, the folder, its manifest (which says `classic only`), `.inuse`, the pruning of the other
  folders, the cap, the leftover cleanup and the gpuarchiver sweep. The cap counts the classic
  pipelines only: the `archive-*.bin` files left in the folder are not in it, as nothing in this
  mode removes them, and counted they could keep every classic pipeline out. The manifest's
  `archive_bytes` still gives their size, so the folder can hold up to 10 GB of classic pipelines
  plus those files. They do count toward the cap over all games, as they are on disk. The start
  log says `classic only (Metal 4 archives disabled), the default` (or `as ..._CLASSIC_ONLY=1`),
  and the end still prints its summary.
- **Full mode**, asked for with `NOTPROTON_ROSETTA_PIPELINE_CACHE_FULL=1` (or `_CLASSIC_ONLY=0`):
  the classic calls' cache and the Metal 4 cache, as described above. The start log says
  `full mode (Metal 4 archives too), as ...`. With the first version it was played on 41303's
  4.0b3; on 41428's 4.0b4 the game fell over twice while compiling (2026-12-12), and this
  version's full mode has run there only in a test harness. So it is no longer chosen by runner.

Until 2026-12-15 the full mode was the default and `install-pbz-fix.sh` chose the mode by runner
(full on 41303, classic only on 41428's Rosetta side, none on its FEX side). The mode is the
library's now, and both variable names are kept in it as strings: `_FULL` is in a library whose
default is classic only. `app/build-app.sh` refuses to carry a library without it, in either
catalog, and `check-builds.sh` reports one. A build from before (63040a9e..., the last one
`install-pbz-fix.sh` laid down) can still be in a plugins folder, loaded by a row someone wrote for
it: where such a row's key is still switched on for PBZ by someone else, the installer leaves
`_CLASSIC_ONLY=1` in (`cache_keep_classic`) rather than run that build's full mode.

## A cap over all games

Offered on every game's page, the cache could keep 10 GB for each game. So every folder of
`pipelines/` together, every exe and version, stops at `NOTPROTON_ROSETTA_PIPELINE_CACHE_TOTAL_MAX_MB`
(20480), on top of the 10 GB of each folder; the smaller of the two rules a folder.

A session that writes counts the other folders at its start, as soon as a pipeline is refused
for the cap (at most once every 5 s), and at its checkpoints (when it comes within half a margin
of the cap, and every 10th checkpoint, about every 5 minutes, to see another running game grow),
on a queue of its own:
never on a game's thread, as the start runs inside D3DMetal's first device call. Game threads
only read the last count. A pass:

- takes `pipelines/.total.lock`, so two games starting together count one after the other (tried
  for up to 5 s; else the next checkpoint tries again);
- counts each folder by its manifest where that can be trusted (written by this version, and
  ended `cleanly` or `cut off`, or held by a running process, whose manifest is at most 30 s
  old). A manifest only under-counts: its bytes are recounted from disk at each start and grow
  with each write. Any other folder is walked, within 200,000 entries and 1 s for the whole pass,
  and its count is kept for later passes while its mtime stands;
- when this session wants room, and never at its start, moves whole folders of other exes to
  `pipelines/.trash/` (deleted in the background), least recently used first (the manifest's
  `last_used`, else the folder's mtime), until every folder
  with this session's own (what it kept, what waits to be written and, in classic-only mode, the
  Metal 4 archives left in its folder) is a margin under the cap: 1 GB, or a tenth of the cap
  when that is smaller. A folder another process holds (`.inuse`) is never moved, nor one whose
  manifest's `steam_app` is this session's Steam game (`SteamGameId`, else `SteamAppId`). The other
  folders of this session's own exe are counted and not moved (`prune_others` keeps at most one).
  Wanting room is a pipeline refused for the cap since the last such pass, or coming within half
  the margin of it. The start only counts: a game's launcher starts its session before the game
  takes its folder (FC 27 on 2026-12-15, measured from the manifests: `Launcher.exe` 22 s and
  `EADesktop.exe` 11 s before `FC27.exe`), and a start that moved folders could move the folder of
  the game being started, if it was the one used least recently. The processes a game starts are
  expected to inherit Steam's variables (inferred, not read from a running process); where they
  do not, waiting for a refusal still leaves the game the time to take its folder;
- when the cap cannot be met, what is kept is still found and nothing more is kept, and the log
  says so once; a later pass can find room, as when the other game ends. In full mode a Metal 4
  archive is not written past either cap either: the serializer keeps what it captured, and the
  next write once there is room writes it with the rest (static; the harness compiles no Metal 4
  pipeline);
- when another process holds the lock past 5 s, the next checkpoint counts again, and a start's
  trash is emptied all the same.

The manifest records `pipelines_bytes` (every folder with this one, as the last count found them), `steam_app`,
`pipelines_cap_mb` and `evicted_folders`; the summary line ends with them.

What it does not cover (static or inferred): a lookups-only session holds no lock where `.inuse` is
missing, so its folder can be moved while it runs, and its pipelines are then compiled as without
the cache. Two games writing at once each count the other by a manifest up to 30 s old, so the disk
can pass the cap by about one checkpoint of growth per running game (inferred: about 200 MB at PBZ's
cold-start rate). What waits in `.trash` for deletion is not counted. Exe names are what Windows
names them, so two games with the same exe name (`Launcher.exe`, `Game.exe`) on one runner share a
folder and its 10 GB.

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
the game compiled and exited 0 there later, on 2026-12-15, with the signed classic-only build
(a71f7ffa..., below). It does not show how many compiles the classic archives saved, either:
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
  PBZ's pipelines in one start; with 256, half of a test harness's 600 were dropped. (Since
  2026-12-15 this is the fallback only; see the next section.)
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

## Compiled once, and the end of a session (2026-12-15)

Measured in PBZ that day by the main session (NotProton runner 41428, D3DMetal 4.0b4, Rosetta
side, classic-only mode, M4 Max, macOS 27.3), with the build of the section above:

- Cold start: the game compiled 28,356 classic pipelines in about 8 min 15 s. 14,616 were kept
  (1.7 GB, about 129 KB each, one file each) and 13,740 were dropped at the backlog limit of
  4,096. The two queues kept about 132 a minute, and wrote nothing at all from 08:32:26 to
  08:34:45 while MTLCompilerService ran at about 1,200%. Exit 0, no exception, and no hang at
  69-78% as with the first version.
- Second start: 14,616 pipelines in 14,426 keys at start; the game reached its 68% in under
  2 minutes, then compiled what had been dropped, and 4,898 more files were kept (19,514). The
  backlog filled again. That session printed no summary and left the manifest of its start,
  although the launcher stub NotProton waits for exited 0. 4,210 `gpuarchiver-*` folders were left.

Why the writes were slow (a probe that day, outside Wine, `MTL_SHADER_CACHE_READ_ONLY=1` to stand
in for Metal's full cache): adding a pipeline to an archive after it was made compiled it again
(84 ms against 82 ms for the create, the same compiler CPU), on arm64 and under Rosetta. Metal
keeps in its own cache what a create compiled, never what an add compiled. Adding first and then
making the pipeline with that archive was a hit: 0.04-0.4 ms, no compiler CPU, with or without
reflection, and the archive written afterwards was a hit in a new process. Inferred, not measured
in the game: PBZ's captures compiled every pipeline a second time at utility QoS, behind the
game's own compiles.

So, from this version:

- **A classic miss is compiled once**, on the calling thread: added to an open archive, then made
  from it with D3DMetal's descriptor, options and reflection as they are, the archive added to its
  `binaryArchives`. No `MTLPipelineOptionFailOnBinaryArchiveMiss` (heap corruption under Rosetta,
  above). A thread takes an archive out of a pool and is the only one using it until it puts it
  back; the pool's lock is held for the push or pop only, never around Metal. One shared archive
  with its add under a lock ran 13.7 pipelines a second in the probe against 147-158 with no cache;
  one archive per thread ran as fast as no cache.
- **Up to 16 pipelines go to one file**, `batch-<pid>-<start>-<n>.bin` with its `.keys` (start:
  the session's, in seconds, so a later session with the same pid cannot write over a batch). A
  full archive, or one with nothing added for 3 s, goes to one of two serial queues, which only
  serialize. In the probe a file of 1 pipeline opened in 4-5.5 ms, of 16 in 5.5-7.2 ms, of 256 in
  38-107 ms, so not more. A lookup probe (16 threads, pipelines of about 148 KB, all hits) took
  0.8 ms under Rosetta with files of 1, 2.4-2.5 ms with files of 4, 7.0 ms with files of 8 and
  3.0-3.5 ms with files of 16 (arm64: 0.4, 0.6, 1.2 and 0.6-0.75 ms); why 8 is slower than 16 is not
  known. The footprint peak was 7-12 MB for every size, so a file of 16 did not inflate 16 times
  more (one of 2,000 took 3.7 GB on 2026-10-30). Inferred from those numbers: a warm start pays
  about 2-3 ms more per file opened under Rosetta, for about 16 times fewer files.
- **Today's way stays as the fallback**: when no archive can be made, an add fails, 64 batches are
  open or 256 wait to be written, `NOTPROTON_ROSETTA_PIPELINE_CACHE_COMPILE_ONCE=0` is set, or the
  first 64 pipelines compiled once were mostly not made from their archive in under 10 ms (Metal
  compiled them again on the calling thread). Then the pipeline is made as asked and kept later,
  one file each, as before. A make from the archive that fails is made again as asked, and its
  key is taken out of the batch, so the batch is never opened for it (review, 2026-12-15: filed
  under that key, the lookups of later sessions would have made it with the batch and failed).
- **A lookup whose make with the archives fails is made again as asked.** Until then it returned
  the failure, on the reasoning that the same call without archives would fail too; the fallback
  above shows that is not certain, and a file on disk must never cost the game a pipeline.
- **A pipeline made with archives that took 10 ms or more is kept again**, the old way: Metal
  compiled it, as the archives did not hold it. The key leaves out function constants and
  pipeline state, so a second pipeline of the same functions (PBZ started its second session with
  14,616 pipelines in 14,426 keys) was compiled at every start and never kept. If more than half
  of the pipelines made with archives are that slow by the 64th kept again, slowness is not taken
  for a compile for the rest of the session.
- **The cap counts what waits to be written**, at the mean size kept so far.
- **A checkpoint every 30 s** sweeps the `gpuarchiver-*` folders (which also go every 4 archives
  let go) and, when a count moved, writes the manifest and a `so far:` line with the summary's counts.
- **The end** hands the pool's batches to the queues, waits 0.1 s, writes the manifest and the
  summary, then sweeps for at most 0.1 s. wineserver sends SIGKILL 31/64 s after a process that
  calls `exit()` closed its socket, and every atexit handler shares that time (probe B, from
  Wine's `server/process.c`). The old end waited 0.3 s and swept without a limit. In the full
  mode the end's Metal 4 write starts after the batches are handed over and gets the same 0.1 s
  before the summary; it may go on up to 30 s after it, and the manifest is written again if it
  ends. Before, it had up to 30 s before anything else: in a harness that ends as Wine does, in
  the full mode, the process was killed in that wait with no summary, the manifest of a running
  session, and 88 of 600 classic pipelines left in batches (review, 2026-12-15).
- **`_exit` is interposed** in the Rosetta plugin, for the process that started the cache only:
  TerminateProcess on itself ends a Wine process by `_exit`, which runs no atexit handler. It writes
  the manifest (`cut off`) and the summary on another thread and waits at most 0.2 s. Which end
  PBZ's second session took is not known; the next session's log will say. A thread wineserver
  kills (SIGQUIT) reaches `_exit` from Wine's signal handler, through `abort_thread`, which blocks
  SIGQUIT first; `NtTerminateProcess` on itself does not. So with SIGQUIT blocked it writes one
  line with `write` and does nothing else. In a review harness that kills threads as Wine does,
  with malloc busy on every thread, the work on that path turned more of those ends into crashes:
  47 of 150 clean exits under Rosetta, against 116 of 150 without the cache.
- **A start counts classic/ with readdir and fstatat** (0.04-0.07 s over 19,514 files, against
  1.06-1.88 s for NSDirectoryEnumerator, probe B), inside D3DMetal's first device call.
- The manifest's `created` was the time of each write in a folder's first session; fixed.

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
yet. `install-pbz-fix.sh` then switched the full mode on on 41303, as it did the first version, and
the classic-only mode on 41428 on Rosetta (since 2026-12-15 classic only is the default everywhere).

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
- Then a 30 MB dummy archive went in, `classic/` was emptied and the cap was meant to be set to
  20 MB. The run set `NOTPROTON_BRIDGE_PIPELINE_CACHE_MAX_MB=20`, which the Rosetta plugin does
  not read (it reads `NOTPROTON_ROSETTA_PIPELINE_CACHE_MAX_MB`): its log says "8.3 MB kept of a
  10240 MB cap" (found on 2026-12-15 in a later reading). So the run kept all 600 classic
  pipelines under the 10 GB cap, and does not show that the archives left in the folder are out of
  the cap; that is static only. The manifest's `archive_bytes` said 31.5 MB.
- The stand-in's Metal 4 compiles took 5.9-7.0 ms each, against 32-54 ms in the full mode's runs
  below.

The full mode, run again after the change (one cold and one warm run per arch, writes every 100
pipelines): exit 0, 27 writes a run, no failed write; the warm runs had 2,584 (arm64) and 2,574
(x86_64) of 3,000 Metal 4 pipelines in under 2 ms and all 600 classic ones made with archives. Its
manifest said `full`.

On 2026-12-15, the compiled-once build, same Mac, with a harness of its own
(`session-work/cache-research/compile-once/harness/`): the stand-in makes 1,200 classic pipelines on
16 threads, a quarter of them render pipelines and an eighth of the compute ones with reflection,
with `_WRITE_ANY=1`, classic-only, and `MTL_SHADER_CACHE_READ_ONLY=1` for a full Metal cache unless
said. The compiler CPU is that of the MTLCompilerService processes the run started, from `ps`:

| per arch, cold run | no cache | before (b36cd00a) | compiled once |
|---|---|---|---|
| ms per pipeline, as the game sees it | 5.6-6.7 | 6.1-6.3 | 8.5-10.8 |
| compiler CPU, compiles done / 20 s later | 6.0 / 6.0 s | 6.4-6.6 / 16.1-16.7 s | 8.0-8.6 / 8.9-9.4 s |
| files kept | — | 1,200 | 79-83 |
| `gpuarchiver-*` left at exit | 0 | 1,200 | 79-83 |

- Before, every pipeline was compiled twice: the captures' CPU came after the game's compiles.
  Compiled once, about 2-4 ms more per pipeline on the calling thread (the probe: an add costs a
  create plus 2-3 ms) and no second compile. Inferred, not measured: for PBZ's pipelines, which
  take far longer to compile, those milliseconds weigh little.
- In 18 compiled-once cold runs (both arches, with and without a writable Metal cache, classic
  only and full mode) every pipeline was made from its batch in under 10 ms (0.01-0.03 ms), none
  failed, none went the old way, and every one was kept. Every warm run made all of them with the
  archives and compiled none (compiler CPU 0.0 s); a lookup took 0.54-0.60 ms on arm64 and
  1.33-1.83 ms under Rosetta, against 0.39-0.47 and 0.68-0.93 ms with files of one.
- `_COMPILE_ONCE=0` behaved as before (1,200 files, compiler CPU 15.6-17.2 s).
- The full mode, cold and warm per arch, writes every 100 pipelines: 27 Metal 4 writes a run, none
  failed, 2,568-2,584 of 3,000 Metal 4 pipelines under 2 ms on the warm runs, as before.
- Ends, each followed by a normal run in the same folder: SIGKILL in the middle of the compiles
  (2 threads, after 2 s), SIGKILL 36 s in, `_exit` 5 s after the compiles, and `exit()` with a
  SIGKILL 31/64 s later (as wineserver), 0 s and 5 s after the compiles. Every next start counted
  what was on disk, kept every pipeline it compiled, and compiled none it had found. After either
  SIGKILL it said the last session did not reach its end; after 36 s its manifest was from the
  checkpoint 30-31 s in, with a `so far:` line in the log. `_exit` printed its line and the summary
  and left the manifest `cut off`. The Wine-style ends printed the summary; 0 s after the compiles,
  416-432 of 1,200 pipelines were still in batches after the 0.1 s wait and were compiled and kept
  by the next run. 5 s after, nothing was left.
- Not tested: the check that turns compiling once off (no harness makes Metal miss the archive),
  the batch limits, a failing add, and D3DMetal's own descriptors, which only the game has.

After a review the same day (the fixes above: a failed make leaves its batch, a failed lookup is
made again, slow lookups are kept again, the batch names, the end's order and `_exit` with
SIGQUIT blocked), the build 0bac9ca4... ran the same harness on both arches: classic-only,
full mode and `_COMPILE_ONCE=0`, cold and warm, and every end above with a next run, plus a
full-mode Wine-style end 0 s and 5 s after the compiles.

- Every run exited 0 (the SIGKILL runs 137). Cold runs: 8.4-11.6 ms per pipeline, every one made
  from its batch in under 10 ms, all kept in 80-84 files. Warm runs: all hits, compiler CPU 0.0 s
  in classic-only, 0.52-0.58 ms per pipeline on arm64 (one run 1.17) and 1.39-1.46 ms under Rosetta.
- Full mode: 27 Metal 4 writes a run, none failed; 2,577-2,584 of 3,000 Metal 4 pipelines under
  2 ms on warm runs. The Wine-style end 0 s after the compiles now printed the summary, and the
  next start did not report an unfinished session; 416-432 of 600 classic pipelines were written in the 0.1 s and the next
  run compiled and kept the rest. 5 s after the compiles, all 600.
- A variant test: 400 classic pipelines with heavy fragment functions (render ones 37-40 ms to
  compile), then twice with the same render functions in RGBA16F instead of BGRA8 (same keys).
  The first variant run kept all 100 again (compiler CPU 6.6-6.7 s); the second compiled none
  (0.0 s), 0.75 ms (arm64) and 1.70 ms (Rosetta) per pipeline. With the check at one in 8 it
  turned itself off after 64 and the next run still compiled 36. Harness pipelines that compile
  in under 10 ms are not caught: with the light functions 16-17 of 300 variants were kept a run.
  One Wine-style next run under Rosetta kept 1 pipeline again that was a hit, a slow make by
  chance (1,201 pipelines on disk after it).
- `_exit` with SIGQUIT blocked, in the review's harness that kills threads as Wine does (150 runs
  each, cache on / off): 121 / 107 clean exits under Rosetta, 142 / 147 on arm64. Before the
  change the review counted 47 / 116 and 134 / 145. A plain `_exit` still writes its line, the
  summary and the manifest `cut off`.
- `_COMPILE_ONCE=0` behaved as before: 1,200 files, compiler CPU 16.7-16.8 s.
- Not tested: a make from a batch that fails, and a lookup whose make with archives fails, which
  no harness causes.


## Where it comes from

NotProton's `experiments/fex-d3dmetal-bridge` at commit 4c8b173 (Mathias Kowoll, GPL-3.0),
the same author as this repository. MacGameFix's copy is now the source and has diverged from
that commit as described above. `../build-pbz-pipeline-cache.sh` builds it; its output no longer
matches the experiment's build (389defc2...).

## Where it goes

The signed library goes to
`~/Library/Application Support/notproton/plugins/notproton-rosetta-pipeline-cache.dylib` with the
row of MacGameFix's NotProton plugin "Pipeline cache" (`../notproton-plugins.json`), which the app
writes as `plugins/mgf-pipeline-cache.conf` (`inject`, relative `requires`, `tools =
notproton-fex-rosetta*`: the Rosetta tools of NotProton's 41303 and 41428 runners only). Both
catalogs carry the library, as for the other plugins. The plugin is installed by the player with
MacGameFix's NotProton plugins (Install All, or `--plugins-install NOTPROTON_MGF_PIPELINE_CACHE`);
from then on the row is on every game's page, off until it is switched on for a game, so any game
can opt in. The app switches it on once, with Steam closed, for the games it was measured in
(`../notproton-rows.json`): Phantom Blade Zero, EA SPORTS FC 27 and Forza Horizon 6; the player's
off sticks. Until the plugin is installed those three have no cache. No game's installer writes a
row for the library or lays it down. A CrossOver bottle gets none of this: CrossOver has no way to
load the plugin.

One row for the library, whichever way a game's fix went in. Until 2026-12-15
`../install-pbz-fix.sh` wrote a descriptor of its own, `rosetta-pipeline-cache.conf` with the key
`NOTPROTON_ROSETTA_PIPELINE_CACHE`, and put that variable (with `_CLASSIC_ONLY=1` on 41428's
Rosetta side) in PBZ's launch options through its own journal. Its install now takes out what that
journal says an install put in (Steam closed) and the descriptor when it is one it wrote and no
Steam account still switches that key on. A descriptor someone wrote for the same library stays,
and the install names it. While a plugin file other than the plugin's own loads the library (that
descriptor, or one written by hand as on the Mac this was measured on), the app takes the plugin as
that file's and leaves it out, so NotProton never shows two switches for it
(`NotProtonPlugins.libraryTaken`, from the app after 2.1.0; 2.1.0 itself checks the plugin's id
only, and there both rows show until Phantom Blade Zero's next install takes its descriptor out).
With two rows on NotProton loads the library once, as it loads a path once (its run script,
`np_feat_dylibs`; a relative and an absolute `requires` to the same file make the same path). The
same key in two files would be refused by NotProton for the file read later (files are read in byte
order; the panel says "Another plugin uses this ID"). If a copy of the library were loaded from a
second path, the second copy stays out of a cache the first started (a mark in the Objective-C
runtime; static only).
