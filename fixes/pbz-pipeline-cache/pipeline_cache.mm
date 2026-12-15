/*
 * A cache of the GPU code of the pipelines D3DMetal compiles.
 *
 * D3DMetal caches its DXIL translation (d3dm/<exe>/shaders.cache) but leaves the
 * last step, Metal IR to GPU code, to Metal's system cache, a fixed file of about
 * 1.1 GB (functions.data stayed at 1,172,017,152 bytes whatever
 * MTL_SHADER_CACHE_SIZE said). Phantom Blade Zero's 75,000 pipelines do not fit:
 * MTLCompilerService ran at 850-1050% CPU through the last third of every
 * launch's precompile.
 *
 * Metal 4's compiler can capture what it compiles (a pipeline data set
 * serializer on MTL4CompilerDescriptor) and look compiled code up in archives
 * before compiling (MTL4CompilerTaskOptions.lookupArchives). Every Metal 4 compiler
 * D3DMetal makes gets a serializer; what it captured is written every 2,000
 * pipelines and when the game ends, and every pipeline compile gets the archives the
 * two previous sessions wrote. A classic call that misses is compiled once, into
 * an archive that holds up to 16 pipelines, and made from it (below). A game sees
 * nothing of it, as of a driver's shader cache.
 * <prefix>=0 turns it off. rosetta_pipeline_cache.mm runs it inside a Rosetta game,
 * where D3DMetal is loaded into the game itself (pbz_pipeline_cache_configure names it).
 *
 * This is MacGameFix's copy, which is now the source; it started as NotProton's
 * experiments/fex-d3dmetal-bridge at 4c8b173 and has diverged (ORIGIN.md says how).
 *
 * The folder, under <user cache>/<root>/pipelines/<exe>/, is
 * <GPU>-macos<major.minor.patch>-d3dm<D3DMetal LC_UUID, 8 hex><IR converter LC_UUID, 8 hex>:
 * the inputs that change the IR D3DMetal hands to Metal, as in D3DMetal's own
 * version.bin. It holds manifest.json (what the folder is for, when it was last used, how
 * the last session ended), .inuse (a shared flock for as long as a process uses it),
 * archive-<pid>-<n>.bin (Metal 4) and classic/. At start the other folders of the same exe go to pipelines/.trash and are
 * deleted in the background, except the most recently used one for the same GPU and macOS
 * (two runners used in turn); the folder itself starts over when the macOS build changed.
 * The writer is on only for the D3DMetal builds this code is meant for (kKnownD3DMetal).
 * Any other D3DMetal gets lookups only, which find what a <prefix>_WRITE_ANY=1 run wrote
 * in that build's own folder and nothing else, and leaves every folder as it is.
 *
 * Classic-only is the mode on every D3DMetal build: the classic calls' cache, with Metal 4
 * left alone. No Metal 4 compiler is probed or hooked, no serializer is made, no Metal 4 archive
 * is loaded or written (not at the end either) and no older session's archive is removed. The
 * archive-*.bin files already in the folder stay as they are, and do not count toward the
 * per-folder cap, which nothing in this mode could bring them under (they do count toward the
 * cap over all games, below, as they are on disk). The folder, its manifest (which names the
 * mode), .inuse, the pruning of the other folders, the cap on the classic pipelines, the
 * leftovers and the gpuarchiver sweep are as in the full mode. The mode came from PR 392
 * (ORIGIN.md). <prefix>_FULL=1, or <prefix>_CLASSIC_ONLY=0, asks for the full mode, Metal 4's
 * archives too: with the first version of this code it was played on 4.0b3 (41303), and on
 * 4.0b4 (41428) the game fell over twice while compiling with it (2026-12-12); this version's
 * full mode has run there only in a test harness. So since 2026-12-15 it is asked for, not
 * chosen by build: until then the full mode was the default and the installer chose the mode
 * by runner. <prefix>_CLASSIC_ONLY=1 still says classic only, whatever else is set.
 *
 * A CAP OVER ALL GAMES. Each folder stops at <prefix>_MAX_MB (10240), and every folder of
 * pipelines/ together, every exe and version, at <prefix>_TOTAL_MAX_MB (20480): offered to
 * every game, the cache would otherwise keep 10 GB for each. A session that writes counts the
 * other folders off the game's threads (total_queue) at start, when a pipeline is refused for
 * the cap (at most once every 5 s) and at checkpoints. When it wants room (refused, or near the
 * cap; never at start, as a game's launcher starts before the game holds its folder) it moves
 * whole folders of other exes to the trash, least recently used first, until what is on disk
 * and this session's own is a margin under the cap. A folder another process holds (.inuse),
 * or one of the same Steam game (SteamGameId/SteamAppId in its manifest), is never moved.
 * Metal 4 archives are not written past either cap (full mode). When that is not enough, what is kept is still found and nothing more is kept,
 * until a later pass makes room; the log says so once. See enforce_total_cap.
 *
 * It also counts and times every pipeline Metal is asked for, by the call D3DMetal
 * used, so a run says which path D3DMetal takes and whether the cache helped.
 */
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <CommonCrypto/CommonDigest.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <unistd.h>
#include <objc/runtime.h>
#include <algorithm>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <shared_mutex>
#include <string>
#include <unordered_map>
#include <uuid/uuid.h>
#include <vector>
#include <dirent.h>
#include <signal.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <time.h>

extern "C" NSString *MTLGetShaderCachePath(void);

namespace {

/* Every global with a destructor is made with new and never destroyed: at exit
 * D3DMetal's threads go on calling the hooks while static destructors run, and a
 * destroyed mutex aborted the process (libc++, "mutex lock failed"). */

/* What manifest.json says wrote the folder. */
const char *const kCacheVersion = "MacGameFix pipeline cache 2";

enum PipelineCall { kMtl4Render, kMtl4Compute, kRender, kRenderError, kCompute, kComputeFunction, kMesh, kCalls };
const char *const kCallNames[kCalls] = {
    "MTL4 render", "MTL4 compute", "render", "render (error only)", "compute", "compute from function", "mesh",
};

std::atomic<uint64_t> call_count[kCalls], call_ns[kCalls];
std::atomic<uint64_t> total_calls;

/* Who is logging, which variable turns the cache off, and the folder under the user
 * cache it keeps its archives in: the bridge's worker and the Rosetta plugin differ.
 * A root that starts with / is used as it is (a test harness's own folder). */
const char *log_prefix = "pbz-d3dmetal-worker";
const char *off_variable = "NOTPROTON_BRIDGE_PIPELINE_CACHE";
const char *cache_root = "notproton-bridge";

bool cache_on;
/* Off on a D3DMetal not in kKnownD3DMetal: then archives already in its folder are looked
 * up and nothing is written, pruned or moved (<prefix>_WRITE_ANY=1 turns it on anyway). */
bool writer_on;
/* The classic calls only, nothing of Metal 4 touched: the default, unless <prefix>_FULL=1 or
 * <prefix>_CLASSIC_ONLY=0 asks for the full mode (pbz_pipeline_cache_start). */
bool classic_only;
NSString *cache_directory;            /* retained */
NSArray *lookup_archives;             /* retained; read only once set */

/* The D3DMetal build that started the cache, and the IR converter it uses
 * (pbz_pipeline_cache_identify, else found among the loaded images). */
const struct mach_header *d3dmetal_header;
std::string &d3dmetal_path = *new std::string;
std::string &d3dmetal_uuid = *new std::string;   /* "8E9588FC-...", or empty */
std::string &converter_uuid = *new std::string;  /* the same for libmetalirconverter */

/* The D3DMetal builds this cache writes for (ORIGIN.md): 4.0b3, CrossOver Preview 41303's,
 * played with the first version of this code; 4.0b4, 41428's (Rosetta's x86_64 slice and the
 * arm64 slice FEX's worker loads), where the first version failed and this one has run only
 * in a test harness so far. */
const char *const kKnownD3DMetal[] = {
    "4418EC47-C3F0-3285-A056-15D87D785FFE",   /* 4.0b3 x86_64 */
    "8E9588FC-7832-3849-9E77-EF3F68CE3AC8",   /* 4.0b4 x86_64 */
    "2F5B0986-3A8C-35FB-9C4E-9F1F9EEA4519",   /* 4.0b4 arm64 */
};

/* Metal 4: what each serializer captured since it was last written.
 *
 * Writing a serializer (serializeAsArchiveAndFlushToURL) while another thread compiles
 * through its compiler faulted inside Metal, in libdispatch's dispatch_data_create_map
 * from -[_MTLBinaryArchive newArchiverIdWithBinaryKey:...] on
 * com.apple.MTLCompilerConnectionQueue: 9 of 9 runs of a standalone probe, arm64 and
 * Rosetta; under Wine a fault on such a thread ends the game (exit 5) or leaves its
 * compiles waiting. With compiles holding a reader/writer gate shared and the write
 * holding it exclusive, 4 of 4 runs were clean. So:
 *
 * Every write runs on write_queue, one at a time, never on a thread D3DMetal compiles
 * on: a fault in a Wine thread's unix call returns to Windows code without unwinding
 * (Unreal catches it in CreatePipelineState and goes on), which would leave a lock taken
 * for good, and a compile thread waiting for a write would hold whatever D3DMetal and the
 * game hold around it. Only write_queue takes compile_gate exclusive. A compile holds it
 * shared for the original call only and takes no other lock in it but, at most,
 * serializer_mutex (a compiler made inside a compile), a leaf, held only to add to or
 * copy the list. gate_depth keeps a thread from taking compile_gate twice (a writer
 * waiting in between would make that a deadlock), and gate_frame finds a hold whose
 * frames Wine dropped that way: the next compile on that thread starts from a frame
 * above it, and lets the hold go. A compile that waits kReaderWait for the gate stops
 * using it, and the writes stop: a write that never ends must not stop the game. */
struct Slot
{
    id serializer;                    /* retained; nil: the compiler only looks up */
    std::atomic<uint64_t> since{0};   /* captured since its last write; under compile_gate shared */
};
char slot_key;                        /* the associated object naming a compiler's slot */
std::mutex &serializer_mutex = *new std::mutex;
std::vector<Slot *> &slots = *new std::vector<Slot *>;   /* the ones with a serializer; under serializer_mutex */
std::shared_timed_mutex &compile_gate = *new std::shared_timed_mutex;
thread_local int gate_depth;
thread_local bool gate_owned;         /* the outermost hold on this thread took the gate */
thread_local uintptr_t gate_frame;    /* the outermost hold's frame */
std::atomic<bool> gate_dropped_said, gate_off;
dispatch_queue_t write_queue;
std::atomic<bool> write_pending;
std::atomic<uint64_t> captured_since_flush;
std::atomic<uint64_t> write_at;       /* captured_since_flush that starts the next write */
std::atomic<uint64_t> held_back;      /* captured and not written by the last write, for want of room */
std::atomic<uint32_t> archives_written, write_timeouts;
std::atomic<bool> flushes_stopped;
std::atomic<uint64_t> mtl4_ours, mtl4_quick, mtl4_flushes;
/* <prefix>_FLUSH_EVERY changes it, for a test harness that wants many writes. */
uint64_t flush_every = 2000;
std::string &flush_why = *new std::string("2000 pipelines");
/* How long a write waits for the compiles in progress (every compile waits behind it
 * meanwhile): one that does not get the gate is tried again flush_every pipelines later,
 * and after kTimeoutsToStop such waits the writes stop for the session. At the end the
 * write waits less, and the end waits for the write at most kWriteWaitAtEnd. A compile
 * waits at most kReaderWait for a write. */
constexpr double kGateWait = 10, kGateWaitAtEnd = 2, kWriteWaitAtEnd = 30, kReaderWait = 60;
constexpr uint32_t kTimeoutsToStop = 3;

struct GateShared
{
    bool held = false;
    GateShared()
    {
        const uintptr_t frame = reinterpret_cast<uintptr_t>(__builtin_frame_address(0));
        if (gate_depth && frame > gate_frame)
        {
            /* Above the frame that took the hold: that frame is gone, dropped by Wine on a
             * fault, and its hold with it. */
            if (gate_owned) compile_gate.unlock_shared();
            gate_depth = 0;
            gate_owned = false;
            if (!gate_dropped_said.exchange(true))
                std::fprintf(stderr, "%s: pipeline cache: a compile on this thread ended without returning (a "
                             "fault caught by the game); its hold on the write lock is let go\n", log_prefix);
        }
        if (!gate_depth)
        {
            gate_frame = frame;
            held = !gate_off.load(std::memory_order_relaxed) &&
                   compile_gate.try_lock_shared_for(std::chrono::duration<double>(kReaderWait));
            if (!held && !gate_off.exchange(true))
            {
                flushes_stopped = true;
                std::fprintf(stderr, "%s: pipeline cache: a compile waited %.0f s for a Metal 4 write; compiles "
                             "no longer wait for writes, and none are made again this session\n", log_prefix,
                             kReaderWait);
            }
            gate_owned = held;
        }
        ++gate_depth;
    }
    ~GateShared()
    {
        if (gate_depth) --gate_depth;
        if (held && gate_owned && !gate_depth)
        {
            gate_owned = false;
            compile_gate.unlock_shared();
        }
    }
    GateShared(const GateShared &) = delete;
    GateShared &operator=(const GateShared &) = delete;
};

/* The classic calls' cache: MTLBinaryArchives found by a key made from what a
 * pipeline's functions were made of.
 *
 * Metal inflates a classic archive opened from a file into malloc'd memory: one
 * of 165 MB, 2,000 of PBZ's pipelines, left 3.7 GB of MALLOC_LARGE resident
 * (6.3 GB at peak), and loading the 36 that two PBZ sessions wrote took a
 * process to an 80 GB footprint on a 48 GB Mac. So no archive stays open. A
 * library D3DMetal makes from data or a file is tagged with a hash of its bytes,
 * a function with its library's tag and its name, and a pipeline's key is a hash
 * of its functions' tags. A classic call opens only the archives filed under its
 * key, makes the pipeline with them, and lets them go.
 *
 * A key with no archive is compiled once, on the calling thread: the pipeline is
 * added to an open archive (the add is the compile), and the game's pipeline is
 * made from that archive. The archive goes back to a pool, and once it holds
 * kBatchSize pipelines, or has had none added for kBatchIdle seconds, one of two
 * serial queues writes it as classic/<xx>/batch-<pid>-<start>-<n>.bin (start: the
 * session's, in seconds), with the keys it holds in a .keys of the same name beside
 * it. Writing does not compile.
 *
 * Until 2026-12-15 the pipeline was made as asked and a copy of its descriptor was
 * added to an archive of its own on one of the two queues. With Metal's own cache
 * full (it holds a game's first gigabyte or so) that add compiled the pipeline a
 * second time. In PBZ on 41428 classic-only that day, the game compiled 28,356
 * classic pipelines in about 8 minutes; the two queues kept 14,616 (one file of
 * about 129 KB each), about 132 a minute, with no write at all for over 2 minutes
 * while MTLCompilerService ran at about 1,200%, and dropped 13,740 at the backlog
 * limit. A probe that day (no Wine, MTL_SHADER_CACHE_READ_ONLY=1 for a full cache)
 * measured the add after a create at 84 ms against 82 ms for the create, and the
 * same compiler CPU; adding first and then creating with the archive took 0.04-0.4 ms
 * for the create and no compiler CPU, on arm64 and under Rosetta, with or without
 * reflection. On 16 threads, one archive per thread ran as fast as no cache at all.
 *
 * Nothing waits on a lock around Metal here: a thread takes an archive out of the
 * pool (batch_mutex, held for the push or the pop only) and is the only one using it
 * until it puts it back. Adding under one lock shared by every thread made 16
 * pipeline threads queue (140 ms a pipeline instead of 17-62 ms, 2026-11; 13.7
 * pipelines a second against 147-158 in the probe of 2026-12-15). Batches of 16:
 * the probe opened a file of 1 pipeline in 4-5.5 ms, of 16 in 5.5-7.2 ms, of 256
 * in 38-107 ms, and a lookup opens a file and lets it go. A lookup probe the same
 * day (16 threads, pipelines of about 148 KB, near PBZ's 129 KB; open a file and
 * make one pipeline from it, all hits): under Rosetta 0.8 ms with files of 1,
 * 2.4-2.5 ms with files of 4, 7.0 ms with files of 8 and 3.0-3.5 ms with files
 * of 16; on arm64 0.4, 0.6, 1.2 and 0.6-0.75 ms. Why 8 is slower than 16 is not
 * known. The footprint peak was 10-12 MB under Rosetta and 7-8 MB on arm64 for
 * every size, so a file of 16 did not inflate 16 times more, as was feared. With
 * pipelines of 1.1 MB, 2.6 ms against 19 ms under Rosetta, 28 MB peak both. So a
 * warm start pays about 2-3 ms more per file opened under Rosetta, for about 16
 * times fewer files (PBZ kept 19,514 by its second session).
 *
 * Today's path stays for when that cannot be done (no archive, an add that fails,
 * the limits below, <prefix>_COMPILE_ONCE=0) and when the first kOnceCheck creates
 * show Metal compiling again instead of using the archive: the pipeline is made as
 * asked and kept later from a copy of its descriptor, one file each,
 * classic/<xx>/<key>-<pid>-<n>.bin. Past kCaptureBacklog of those waiting, new ones
 * are dropped (compiled again next time), so a Metal call that does not come back
 * cannot pile work up without end.
 *
 * The key leaves out function constants and pipeline state: Metal matches the
 * whole pipeline inside the archives, so a key shared by several pipelines only
 * means one more file to open. */
std::mutex &classic_mutex = *new std::mutex;
std::unordered_map<std::string, std::vector<std::string>> &classic_index =
    *new std::unordered_map<std::string, std::vector<std::string>>;   /* key -> files; under classic_mutex */
NSString *classic_directory;          /* retained */
dispatch_queue_t capture_queues[2], batch_queues[2];
dispatch_group_t capture_group;       /* the fallback's captures and the batches' writes */
std::atomic<uint32_t> capture_turn, batch_turn;
std::atomic<int> capture_backlog;
std::atomic<uint64_t> capture_dropped;
constexpr int kCaptureBacklog = 4096;

/* An open batch: an archive one thread at a time adds to. Out of the pool while a
 * thread uses it, so only that thread touches it; in the pool, only under
 * batch_mutex. A thread whose frames Wine drops on a fault loses the batch it held
 * (at most kBatchSize pipelines, compiled again next time). */
struct Flight
{
    double wall, up;                  /* start: wall time (folders' birth times), uptime (stuck or not) */
};
struct Batch
{
    id device;                        /* not retained: the device the archive was made on */
    id archive;                       /* retained */
    std::vector<std::string> keys;    /* one per pipeline added */
    double last_up = 0;               /* uptime of the last add */
    Flight flight;
};
std::mutex &batch_mutex = *new std::mutex;
std::vector<Batch *> &batch_pool = *new std::vector<Batch *>;   /* under batch_mutex */
/* <prefix>_COMPILE_ONCE=0 turns it off; <prefix>_BATCH sets the batch size (1-64). */
bool compile_once = true;
uint32_t batch_size = 16;
/* A harness that ended 0 s after its compiles (2026-12-15) still had 416-432 of 1,200
 * pipelines in batches after the end's 0.1 s; 5 s after, none. */
constexpr double kBatchIdle = 3;
/* Batches made and not yet written, and those handed to the queues: past either
 * limit a new pipeline goes today's way. 256 batches waiting is 4,096 pipelines,
 * about 0.5 GB of PBZ's in memory; writing is far faster than compiling, so in
 * practice few wait. */
constexpr int kOpenBatches = 64, kBatchBacklog = 256;
std::atomic<int> batches_open, batches_waiting;
std::atomic<uint64_t> batch_pending;  /* pipelines in batches not yet written */
/* After kOnceCheck pipelines compiled once, at least half must have been made from
 * their archive (a create under kQuickCreate); if not, Metal compiled them again on
 * the calling thread, and the rest of the session goes today's way. */
constexpr uint64_t kOnceCheck = 64;
constexpr double kQuickCreate = 0.010;
std::atomic<bool> once_off;
std::atomic<uint64_t> once_made, once_quick, once_add_failed, once_create_failed, once_no_batch, batches_written,
    batch_failed;
std::atomic<uint64_t> once_add_ns, once_create_ns;
dispatch_source_t batch_timer;

/* Adding a pipeline to an archive makes a gpuarchiver-* folder of about 380 KB in
 * Metal's shader cache, which serializing reads and nothing ever removes: one PBZ run
 * of this cache left 67,321 of them, 36 GB. It is one folder per archive that compiled
 * something (a probe, 2026-12-15), so a batch makes one for its pipelines. A Metal 4
 * serializer makes one at each write. Loading a written archive makes none. As in
 * Mullion, an archive is in flight from before its first add until it is let go, and a
 * sweep removes the folders made before the oldest archive in flight: at start, every
 * 4 archives let go, after every Metal 4 write, at every checkpoint (kCheckpointEvery)
 * and at the end. The checkpoint is there because in PBZ's second session on
 * 2026-12-15 the writes stopped for minutes, no archive was let go, the end's sweep
 * never ran, and 4,210 folders were left. An archive in flight for more than
 * kStuckAfter seconds no longer holds the sweep back: on 41428 one that never came
 * back kept 21,716 folders (9.4 GB) for the rest of the session. That time is counted
 * on a clock that stops while the Mac sleeps, so an add the Mac slept through is not
 * taken for one that never ends. What is kept stops at <prefix>_MAX_MB (10240 MB),
 * classic/ and the Metal 4 archives together, with what waits to be written counted
 * in: PBZ's pipelines came to about 84 KB each on 41303 and 119-129 KB on 41428. */
std::mutex &flight_mutex = *new std::mutex;
std::vector<Flight> &in_flight = *new std::vector<Flight>;        /* under flight_mutex */
std::mutex &sweep_mutex = *new std::mutex;
std::atomic<uint64_t> swept, let_go, over_cap, stuck_seen;
std::atomic<uint64_t> classic_kept_bytes, archive_kept_bytes;
/* Classic-only mode: the Metal 4 archives left in the folder. Not in the cap, as nothing in
 * this mode loads or removes them; only the manifest's archive_bytes says how big they are. */
uint64_t left_archive_bytes;
constexpr double kStuckAfter = 300;
uint64_t cap_bytes = 10240ull << 20;
const char *cap_variable = "NOTPROTON_BRIDGE_PIPELINE_CACHE_MAX_MB";

uint64_t kept_bytes()
{
    return classic_kept_bytes.load(std::memory_order_relaxed) + archive_kept_bytes.load(std::memory_order_relaxed);
}

/* The cap over every folder of pipelines/ together (<prefix>_TOTAL_MAX_MB, 20480 MB), and what
 * the last count of the other folders found (enforce_total_cap, on total_queue). Game threads
 * only read these. Until the first count ends, others_bytes is 0. */
uint64_t total_cap_bytes = 20480ull << 20;
std::atomic<uint64_t> others_bytes, over_total, evicted_folders, evicted_bytes;
std::atomic<bool> total_wanted, total_counted, total_queued, total_stuck_said;
/* Whether this session was refused room since the last pass that could move folders: only a
 * session that wants room moves other games' folders (enforce_total_cap). */
std::atomic<bool> room_refused;
/* When a refused pipeline last asked for a count (steady clock, ms): a pipeline refused for the
 * cap asks for one at once, at most one each kTotalRetryMs, rather than waiting for the next
 * checkpoint; while a count runs it asks nothing, so the next refusal after it asks again.
 * Harness case 5, 2026-12-15: with the other game's folder free again, waiting for the
 * checkpoint left the session's pipelines unkept for up to 30 s. */
std::atomic<int64_t> total_asked_ms{-1000000};
constexpr int64_t kTotalRetryMs = 5000;
int64_t steady_ms()
{
    return std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now().time_since_epoch())
        .count();
}
void total_pass_later(const char *when);

/* This session's folder on disk: what it kept, and in classic-only mode the Metal 4 archives
 * left in it, which this mode never removes but which take room all the same. */
uint64_t own_bytes()
{
    return kept_bytes() + left_archive_bytes;
}

/* The classic pipelines on disk at start (files of one, and what batches' .keys say). */
uint64_t classic_pipelines_at_start;
std::atomic<uint32_t> classic_written;
double session_started;               /* wall time; set before any write */
std::atomic<uint64_t> classic_hits, classic_misses, classic_kept, classic_failed, classic_unkeyed, classic_opened,
    classic_most, classic_variants, classic_retried, classic_tried;
/* Pipelines made with archives and slowly (kQuickCreate) are kept again, as Metal compiled
 * them (classic_call). If more than half of those made with archives were slow once
 * kVariantCheck were kept again, slowness is not a sign of a compile on this Mac, and the
 * rest of the session keeps none again. One in 8 was too few: a harness with a quarter of
 * its pipelines in another format (same keys, 2026-12-15) turned it off after 64 of 299,
 * all of them real compiles. PBZ had about 1.3% of its pipelines sharing a key. */
constexpr uint64_t kVariantCheck = 64, kVariantShare = 2;
std::atomic<bool> variants_off;

/* What waits to be written, at the mean size kept so far (128 KB before any). */
uint64_t waiting_bytes()
{
    const uint64_t pipelines = classic_pipelines_at_start + classic_kept.load(std::memory_order_relaxed);
    const uint64_t classic = classic_kept_bytes.load(std::memory_order_relaxed);
    const uint64_t mean = pipelines && classic ? classic / pipelines : 128 << 10;
    const uint64_t waiting = batch_pending.load(std::memory_order_relaxed) +
                             static_cast<uint64_t>(std::max(0, capture_backlog.load(std::memory_order_relaxed)));
    return waiting * mean;
}

/* Whether the folders of every game together, with this session's own and `waiting` more, stay
 * under the cap over all games. When not, the next checkpoint counts and makes room. */
bool total_under_cap(uint64_t waiting)
{
    if (others_bytes.load(std::memory_order_relaxed) + own_bytes() + waiting < total_cap_bytes) return true;
    total_wanted.store(true, std::memory_order_relaxed);
    room_refused.store(true, std::memory_order_relaxed);
    int64_t asked = total_asked_ms.load(std::memory_order_relaxed);
    const int64_t now = steady_ms();
    if (now - asked >= kTotalRetryMs && !total_queued.load(std::memory_order_relaxed) &&
        total_asked_ms.compare_exchange_strong(asked, now))
        total_pass_later("room wanted");
    return false;
}

/* Whether one more classic pipeline may be kept: what is kept, and what waits to be
 * written, under the folder's cap and under the cap over all games. Probe B on
 * 2026-12-15: checked only when a pipeline was queued, the 4,096 waiting could pass
 * the cap by about 0.5 GB. */
enum Room { kRoom, kFolderFull, kAllFull };
Room classic_room()
{
    const uint64_t waiting = waiting_bytes();
    if (kept_bytes() + waiting >= cap_bytes) return kFolderFull;
    return total_under_cap(waiting) ? kRoom : kAllFull;
}

/* An archive is written as <file>.part and renamed into place, so a process killed
 * while writing (wineserver kills a Wine process a second after it starts to end)
 * leaves no half archive under a real name; the next start removes the .part. */
NSURL *part_of(NSString *path)
{
    return [NSURL fileURLWithPath:[path stringByAppendingString:@".part"]];
}

bool put_in_place(NSString *path)
{
    return !rename([path stringByAppendingString:@".part"].fileSystemRepresentation, path.fileSystemRepresentation);
}

uint64_t size_of(NSString *path)
{
    struct stat info;
    return stat(path.fileSystemRepresentation, &info) ? 0 : static_cast<uint64_t>(info.st_size);
}

double wall_now()
{
    struct timespec t;
    clock_gettime(CLOCK_REALTIME, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}

double up_now()
{
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9;
}

Flight begin_flight()
{
    const Flight start = {wall_now(), up_now()};
    std::lock_guard<std::mutex> lock(flight_mutex);
    in_flight.push_back(start);
    return start;
}

void sweep(double deadline = 0);

void end_flight(Flight start)
{
    {
        std::lock_guard<std::mutex> lock(flight_mutex);
        for (auto it = in_flight.begin(); it != in_flight.end(); ++it)
            if (it->wall == start.wall && it->up == start.up) { in_flight.erase(it); break; }
    }
    /* Not on the caller's thread: a sweep can have thousands of folders to remove, and a
     * batch that could not be made ends its flight on a game thread. */
    if (let_go.fetch_add(1) % 4 == 3) dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ sweep(); });
}

/* Where Metal makes the gpuarchiver-* folders: its shader cache path, read each time
 * (D3DMetal sets it itself), and the process's own cache folder,
 * <user cache>/<bundle id>/com.apple.gpuarchiver. In a Rosetta game under NotProton
 * every folder went to the second (com.codeweavers.CrossOver.wineloader): 26,386 of
 * them, 11 GB, in PBZ's first minutes of the cache on 2026-11-01, none in the first. */
NSArray<NSString *> *archiver_folders()
{
    NSMutableArray<NSString *> *folders = [NSMutableArray array];
    NSString *metal_cache = MTLGetShaderCachePath();
    if (metal_cache.length) [folders addObject:metal_cache];
    char user_cache[PATH_MAX];
    NSString *bundle = [[NSBundle mainBundle] bundleIdentifier];
    if (bundle.length && confstr(_CS_DARWIN_USER_CACHE_DIR, user_cache, sizeof(user_cache)))
        [folders addObject:[NSString pathWithComponents:@[@(user_cache), bundle, @"com.apple.gpuarchiver"]]];
    return folders;
}

/* An archive's folder is made after it is put in flight, so a folder older than the
 * cutoff, taken with the list held, is not one an archive in flight still needs. Both
 * folders can be shared with other processes, whose archives in flight this one does
 * not know: the bundle's folder by every Wine process of the launcher, Metal's shader
 * cache path by processes of the same exe. A folder goes only when it is a minute older
 * than the cutoff too, and an add or a write takes seconds.
 *
 * A sweep that has an uptime deadline stops there: the end has little time. Under
 * wineserver a process that called exit() gets SIGKILL 31/64 s after it closed its server
 * socket (server/process.c, start_sigkill_timer), and in a test harness that kills the same
 * way the end's sweep of 1,200 folders was cut off with 485 left, and no summary or
 * manifest after it (2026-12-15). */
void sweep(double deadline)
{
    std::unique_lock<std::mutex> busy(sweep_mutex, std::try_to_lock);
    if (!busy.owns_lock()) return;
    @autoreleasepool
    {
        double cutoff;
        uint64_t stuck = 0;
        {
            std::lock_guard<std::mutex> lock(flight_mutex);
            const double up = up_now();
            cutoff = wall_now();
            for (const Flight &start : in_flight)
            {
                if (up - start.up > kStuckAfter) ++stuck;
                else cutoff = std::min(cutoff, start.wall);
            }
        }
        if (stuck && !stuck_seen.exchange(stuck))
            std::fprintf(stderr, "%s: pipeline cache: %llu pipelines have been in Metal's hands for over %.0f s; "
                         "the gpuarchiver sweep no longer waits for them\n", log_prefix,
                         static_cast<unsigned long long>(stuck), kStuckAfter);
        cutoff = std::min(cutoff, wall_now() - 60);
        for (NSString *metal_cache in archiver_folders())
        {
            DIR *folder = opendir(metal_cache.fileSystemRepresentation);
            uint64_t removed = 0;
            while (folder)
            {
                if (deadline && up_now() > deadline) break;
                struct dirent *entry = readdir(folder);
                if (!entry) break;
                if (std::strncmp(entry->d_name, "gpuarchiver-", 12)) continue;
                NSString *path = [metal_cache stringByAppendingPathComponent:@(entry->d_name)];
                struct stat info;
                if (lstat(path.fileSystemRepresentation, &info) || !S_ISDIR(info.st_mode) ||
                    info.st_birthtimespec.tv_sec + info.st_birthtimespec.tv_nsec / 1e9 >= cutoff)
                    continue;
                if ([[NSFileManager defaultManager] removeItemAtPath:path error:nil]) ++removed;
            }
            if (folder) closedir(folder);
            if (removed && !swept.fetch_add(removed))
                std::fprintf(stderr, "%s: pipeline cache: removed %llu gpuarchiver folders Metal left in %s\n", log_prefix,
                             static_cast<unsigned long long>(removed), metal_cache.UTF8String);
        }
    }
}
char tag_key;                         /* the associated object holding a tag */
IMP original_library_data, original_library_file, original_function_name, original_function_constants,
    original_function_descriptor;
Class library_class;
id<MTLDevice> cache_device;           /* retained */

IMP original_new_compiler, original_mtl4_render, original_mtl4_compute;
IMP original_render, original_render_error, original_compute, original_compute_function, original_mesh;

struct CallTimer
{
    PipelineCall call;
    std::chrono::steady_clock::time_point start = std::chrono::steady_clock::now();
    explicit CallTimer(PipelineCall which) : call(which) {}
    ~CallTimer()
    {
        const auto elapsed = std::chrono::steady_clock::now() - start;
        call_count[call].fetch_add(1, std::memory_order_relaxed);
        call_ns[call].fetch_add(std::chrono::duration_cast<std::chrono::nanoseconds>(elapsed).count(),
                                std::memory_order_relaxed);
        const uint64_t total = total_calls.fetch_add(1, std::memory_order_relaxed) + 1;
        if (total % 5000 == 0) pbz_report_pipeline_calls();
    }
    static void pbz_report_pipeline_calls();
};

void CallTimer::pbz_report_pipeline_calls()
{
    for (int i = 0; i < kCalls; ++i)
    {
        const uint64_t count = call_count[i].load(std::memory_order_relaxed);
        if (!count) continue;
        std::fprintf(stderr, "%s: pipelines %s: %llu, %.2f ms each\n", log_prefix, kCallNames[i],
                     static_cast<unsigned long long>(count),
                     call_ns[i].load(std::memory_order_relaxed) / 1e6 / count);
    }
}

double seconds_since(std::chrono::steady_clock::time_point start)
{
    return std::chrono::duration<double>(std::chrono::steady_clock::now() - start).count();
}

void say_over_cap(Room room);

/* Writes what each serializer captured since its last write into a new archive, once
 * at_least pipelines were captured; a serializer that captured nothing is left alone
 * (Metal says "Nothing to serialize"). Runs on write_queue only, so one write at a time,
 * and it checks the count again there, so a threshold crossed by several threads at once
 * is written once. */
void flush_serializers(const char *why, uint64_t at_least, double wait) API_AVAILABLE(macos(26.0))
{
    /* What a write held back for want of room counts for the last write alone (at_least 1): a
     * periodic write counting it would hold compiles again at every capture while the cap is full. */
    if (captured_since_flush.load() + (at_least == 1 ? held_back.load() : 0) < at_least) return;
    if (at_least > 1 && flushes_stopped.load()) return;
    if (gate_off.load()) return;
    std::vector<Slot *> list;
    {
        std::lock_guard<std::mutex> lock(serializer_mutex);
        list = slots;
    }
    const auto waited = std::chrono::steady_clock::now();
    if (!compile_gate.try_lock_for(std::chrono::duration<double>(wait)))
    {
        const uint32_t timeouts = write_timeouts.fetch_add(1) + 1;
        const bool stop = at_least > 1 && timeouts >= kTimeoutsToStop;
        if (stop) flushes_stopped = true;
        else if (at_least > 1) write_at = captured_since_flush.load() + flush_every;
        std::fprintf(stderr, "%s: pipeline cache: a compile did not end within %.1f s (%u times); %s\n", log_prefix,
                     seconds_since(waited), timeouts,
                     at_least == 1 ? "what was captured since the last write is not written"
                     : stop        ? "Metal 4 pipelines are not written again this session"
                                   : "the write is tried again later");
        return;
    }
    ++gate_depth;
    captured_since_flush = 0;
    write_at = flush_every;
    uint64_t held = 0;
    @autoreleasepool
    {
        for (Slot *slot : list)
        {
            if (!slot->since.load()) continue;
            /* Both caps hold for archives too: a compiler given a serializer at start, before the
             * first count over all games ended, keeps it all session (static, review of
             * 2026-12-15). What it captured is not written; the serializer keeps it in memory, and
             * its count stays, so a later write once room is made writes it, the last one of the
             * session even when nothing was captured after (held_back). Until round 4 of that
             * review the count was taken before this check, and a compiler that captured nothing
             * more was not written again. Static: not run with a full cap. */
            const Room room = kept_bytes() >= cap_bytes ? kFolderFull : total_under_cap(0) ? kRoom : kAllFull;
            if (room != kRoom)
            {
                held += slot->since.load();
                say_over_cap(room);
                continue;
            }
            const uint64_t captured = slot->since.exchange(0);
            if (!captured) continue;
            NSString *name = [NSString stringWithFormat:@"archive-%d-%u.bin", getpid(),
                                       archives_written.fetch_add(1)];
            NSString *path = [cache_directory stringByAppendingPathComponent:name];
            NSError *error = nil;
            const auto began = std::chrono::steady_clock::now();
            const bool written = [slot->serializer serializeAsArchiveAndFlushToURL:part_of(path) error:&error] &&
                                 put_in_place(path);
            const double took = seconds_since(began);
            if (!written)
                std::fprintf(stderr, "%s: pipeline cache: writing %s failed (%s, %llu pipelines, %.2f s): %s\n",
                             log_prefix, name.UTF8String, why, static_cast<unsigned long long>(captured), took,
                             error.localizedDescription.UTF8String ?: "unknown");
            else
            {
                const uint64_t bytes = size_of(path);
                archive_kept_bytes.fetch_add(bytes, std::memory_order_relaxed);
                mtl4_flushes.fetch_add(1, std::memory_order_relaxed);
                std::fprintf(stderr, "%s: pipeline cache: wrote %s (%s, %llu pipelines, %.1f MB, %.2f s; "
                             "compiles held for %.2f s so far)\n", log_prefix, name.UTF8String, why,
                             static_cast<unsigned long long>(captured), bytes / 1e6, took, seconds_since(waited));
            }
        }
    }
    held_back = held;
    --gate_depth;
    compile_gate.unlock();
    /* Not on write_queue: a sweep can have thousands of folders to remove. */
    if (at_least > 1) dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ sweep(); });
}

/* The slot of a compiler this cache gave a serializer or archives, or null. */
Slot *slot_of(id compiler)
{
    NSValue *value = compiler ? objc_getAssociatedObject(compiler, &slot_key) : nil;
    return value ? static_cast<Slot *>(value.pointerValue) : nullptr;
}

/* Whether D3DMetal made the call, from the address it returns to: Metal's
 * driver makes its own pipelines through the same calls (its acceleration
 * structure kernels), and adding those to an archive made Metal's compiler
 * call a NULL pointer. MetalFX makes Metal 4 compilers in the game's process too.
 * Only D3DMetal's are cached. */
bool called_by_d3dmetal(const void *return_address, const char *what, std::atomic<int> &said)
{
    Dl_info info;
    const bool known = dladdr(return_address, &info) && info.dli_fname;
    if (known && std::strstr(info.dli_fname, "/D3DMetal")) return true;
    if (said.fetch_add(1) < 4)
        std::fprintf(stderr, "%s: pipeline cache: not caching %s made from %s\n", log_prefix, what,
                     known ? info.dli_fname : "an unknown image");
    return false;
}

std::atomic<int> said_pipeline, said_compiler;

id hook_new_compiler(id self, SEL cmd, MTL4CompilerDescriptor *descriptor, NSError **error) API_AVAILABLE(macos(26.0))
{
    using Fn = id (*)(id, SEL, MTL4CompilerDescriptor *, NSError **);
    if (!cache_on || (descriptor && descriptor.pipelineDataSetSerializer) ||
        !called_by_d3dmetal(__builtin_return_address(0), "a Metal 4 compiler", said_compiler))
        return reinterpret_cast<Fn>(original_new_compiler)(self, cmd, descriptor, error);
    Slot *slot = new Slot;
    MTL4CompilerDescriptor *mine = nil;
    const bool folder_room = kept_bytes() < cap_bytes, all_room = folder_room && total_under_cap(0);
    if (writer_on && all_room)
    {
        MTL4PipelineDataSetSerializerDescriptor *serializer_descriptor =
            [[MTL4PipelineDataSetSerializerDescriptor alloc] init];
        serializer_descriptor.configuration = MTL4PipelineDataSetSerializerConfigurationCaptureBinaries;
        slot->serializer =
            [static_cast<id<MTLDevice>>(self) newPipelineDataSetSerializerWithDescriptor:serializer_descriptor];
        [serializer_descriptor release];
        if (slot->serializer)
        {
            mine = descriptor ? [descriptor copy] : [[MTL4CompilerDescriptor alloc] init];
            mine.pipelineDataSetSerializer = slot->serializer;
        }
    }
    else if (writer_on && !folder_room && !over_cap.fetch_add(1))
        std::fprintf(stderr, "%s: pipeline cache: %llu MB kept, the cap; later pipelines are not kept\n",
                     log_prefix, static_cast<unsigned long long>(cap_bytes >> 20));
    else if (writer_on && folder_room && !over_total.fetch_add(1))
        std::fprintf(stderr, "%s: pipeline cache: all games' folders are at the %llu MB cap over all games; "
                     "later pipelines are not kept until room is made\n", log_prefix,
                     static_cast<unsigned long long>(total_cap_bytes >> 20));
    id compiler = reinterpret_cast<Fn>(original_new_compiler)(self, cmd, mine ?: descriptor, error);
    [mine release];
    if (!compiler)
    {
        [slot->serializer release];
        delete slot;
        return compiler;
    }
    /* The slot is never freed: a compiler D3DMetal lets go of may still have captured
     * pipelines for the next write. */
    objc_setAssociatedObject(compiler, &slot_key, [NSValue valueWithPointer:slot], OBJC_ASSOCIATION_RETAIN);
    if (slot->serializer)
    {
        std::lock_guard<std::mutex> lock(serializer_mutex);
        slots.push_back(slot);
    }
    return compiler;
}

/* The task options with the previous runs' archives to look compiled code up in. */
MTL4CompilerTaskOptions *with_archives(MTL4CompilerTaskOptions *options) API_AVAILABLE(macos(26.0))
{
    if (!lookup_archives.count) return nil;
    MTL4CompilerTaskOptions *mine = options ? [options copy] : [[MTL4CompilerTaskOptions alloc] init];
    NSArray *existing = options.lookupArchives;
    mine.lookupArchives = existing.count ? [existing arrayByAddingObjectsFromArray:lookup_archives] : lookup_archives;
    return mine;
}

/* After a Metal 4 compile through one of this cache's compilers: counts it, and has the
 * serializers written on write_queue once flush_every pipelines were captured. The
 * compiling thread only asks, at most one write waits, and nothing here takes a lock. */
void after_mtl4(Slot *slot, std::chrono::steady_clock::time_point began) API_AVAILABLE(macos(26.0))
{
    mtl4_ours.fetch_add(1, std::memory_order_relaxed);
    if (seconds_since(began) < 0.002) mtl4_quick.fetch_add(1, std::memory_order_relaxed);
    if (!slot->serializer || flushes_stopped.load(std::memory_order_relaxed) ||
        captured_since_flush.load(std::memory_order_relaxed) < write_at.load(std::memory_order_relaxed) ||
        write_pending.exchange(true))
        return;
    dispatch_async(write_queue, ^{
        flush_serializers(flush_why.c_str(), flush_every, kGateWait);
        write_pending = false;
    });
}

/* The original call holds compile_gate shared and nothing more; a serializer's count goes
 * up inside it, so a write (which holds the gate exclusive) sees every pipeline it writes
 * counted and no other. */
id hook_mtl4_render(id self, SEL cmd, MTL4PipelineDescriptor *descriptor, MTL4CompilerTaskOptions *options,
                    NSError **error) API_AVAILABLE(macos(26.0))
{
    using Fn = id (*)(id, SEL, MTL4PipelineDescriptor *, MTL4CompilerTaskOptions *, NSError **);
    CallTimer timer(kMtl4Render);
    if (!cache_on) return reinterpret_cast<Fn>(original_mtl4_render)(self, cmd, descriptor, options, error);
    Slot *slot = slot_of(self);
    MTL4CompilerTaskOptions *mine = slot ? with_archives(options) : nil;
    id state;
    {
        GateShared gate;
        state = reinterpret_cast<Fn>(original_mtl4_render)(self, cmd, descriptor, mine ?: options, error);
        if (state && slot && slot->serializer)
        {
            slot->since.fetch_add(1, std::memory_order_relaxed);
            captured_since_flush.fetch_add(1, std::memory_order_relaxed);
        }
    }
    [mine release];
    if (state && slot) after_mtl4(slot, timer.start);
    return state;
}

id hook_mtl4_compute(id self, SEL cmd, MTL4ComputePipelineDescriptor *descriptor, MTL4CompilerTaskOptions *options,
                     NSError **error) API_AVAILABLE(macos(26.0))
{
    using Fn = id (*)(id, SEL, MTL4ComputePipelineDescriptor *, MTL4CompilerTaskOptions *, NSError **);
    CallTimer timer(kMtl4Compute);
    if (!cache_on) return reinterpret_cast<Fn>(original_mtl4_compute)(self, cmd, descriptor, options, error);
    Slot *slot = slot_of(self);
    MTL4CompilerTaskOptions *mine = slot ? with_archives(options) : nil;
    id state;
    {
        GateShared gate;
        state = reinterpret_cast<Fn>(original_mtl4_compute)(self, cmd, descriptor, mine ?: options, error);
        if (state && slot && slot->serializer)
        {
            slot->since.fetch_add(1, std::memory_order_relaxed);
            captured_since_flush.fetch_add(1, std::memory_order_relaxed);
        }
    }
    [mine release];
    if (state && slot) after_mtl4(slot, timer.start);
    return state;
}

/* The first 16 bytes of a SHA-256, as 32 hex digits. */
std::string hex_of(const unsigned char *digest)
{
    static const char digits[] = "0123456789abcdef";
    std::string text(32, '0');
    for (int i = 0; i < 16; ++i)
    {
        text[2 * i] = digits[digest[i] >> 4];
        text[2 * i + 1] = digits[digest[i] & 15];
    }
    return text;
}

void set_tag(id object, const unsigned char *digest)
{
    NSData *tag = [[NSData alloc] initWithBytes:digest length:CC_SHA256_DIGEST_LENGTH];
    objc_setAssociatedObject(object, &tag_key, tag, OBJC_ASSOCIATION_RETAIN);
    [tag release];
}

NSData *tag_of(id object)
{
    return object ? objc_getAssociatedObject(object, &tag_key) : nil;
}

/* A function's tag: its library's, a kind, and the names it was made from. */
void tag_function(id function, id library, unsigned char kind, NSString *name, NSString *specialized)
{
    NSData *library_tag = tag_of(library);
    if (!function || !library_tag) return;
    CC_SHA256_CTX context;
    CC_SHA256_Init(&context);
    CC_SHA256_Update(&context, library_tag.bytes, static_cast<CC_LONG>(library_tag.length));
    CC_SHA256_Update(&context, &kind, 1);
    const char *text = name.UTF8String ?: "";
    CC_SHA256_Update(&context, text, static_cast<CC_LONG>(std::strlen(text) + 1));
    text = specialized.UTF8String ?: "";
    CC_SHA256_Update(&context, text, static_cast<CC_LONG>(std::strlen(text) + 1));
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &context);
    set_tag(function, digest);
}

id hook_function_name(id self, SEL cmd, NSString *name)
{
    id function = reinterpret_cast<id (*)(id, SEL, NSString *)>(original_function_name)(self, cmd, name);
    tag_function(function, self, 0, name, nil);
    return function;
}

id hook_function_constants(id self, SEL cmd, NSString *name, MTLFunctionConstantValues *values, NSError **error)
{
    id function = reinterpret_cast<id (*)(id, SEL, NSString *, MTLFunctionConstantValues *, NSError **)>(
        original_function_constants)(self, cmd, name, values, error);
    tag_function(function, self, 1, name, nil);
    return function;
}

id hook_function_descriptor(id self, SEL cmd, MTLFunctionDescriptor *descriptor, NSError **error)
{
    id function = reinterpret_cast<id (*)(id, SEL, MTLFunctionDescriptor *, NSError **)>(
        original_function_descriptor)(self, cmd, descriptor, error);
    tag_function(function, self, 2, descriptor.name, descriptor.specializedName);
    return function;
}

IMP replace(Class cls, const char *selector, IMP replacement, IMP *original);

/* Tags a library, and the first time hooks its class's function calls. Libraries
 * of another class keep no tag, so their pipelines are made without the cache. */
void tag_library(id library, const unsigned char *digest)
{
    {
        std::lock_guard<std::mutex> lock(classic_mutex);
        if (!library_class)
        {
            library_class = object_getClass(library);
            replace(library_class, "newFunctionWithName:",
                                             reinterpret_cast<IMP>(hook_function_name), &original_function_name);
            replace(library_class, "newFunctionWithName:constantValues:error:",
                                                  reinterpret_cast<IMP>(hook_function_constants), &original_function_constants);
            replace(library_class, "newFunctionWithDescriptor:error:",
                                                   reinterpret_cast<IMP>(hook_function_descriptor), &original_function_descriptor);
        }
        if (object_getClass(library) != library_class || !original_function_name || !original_function_constants ||
            !original_function_descriptor)
            return;
    }
    set_tag(library, digest);
}

id hook_library_data(id self, SEL cmd, dispatch_data_t data, NSError **error)
{
    id library = reinterpret_cast<id (*)(id, SEL, dispatch_data_t, NSError **)>(original_library_data)(
        self, cmd, data, error);
    if (!library || !data) return library;
    __block CC_SHA256_CTX context;
    CC_SHA256_Init(&context);
    dispatch_data_apply(data, ^bool(dispatch_data_t, size_t, const void *bytes, size_t size) {
        CC_SHA256_Update(&context, bytes, static_cast<CC_LONG>(size));
        return true;
    });
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &context);
    tag_library(library, digest);
    return library;
}

id hook_library_file(id self, SEL cmd, NSString *path, NSError **error)
{
    id library = reinterpret_cast<id (*)(id, SEL, NSString *, NSError **)>(original_library_file)(
        self, cmd, path, error);
    if (!library || !path) return library;
    @autoreleasepool
    {
        NSData *bytes = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
        if (!bytes) return library;
        unsigned char digest[CC_SHA256_DIGEST_LENGTH];
        CC_SHA256(bytes.bytes, static_cast<CC_LONG>(bytes.length), digest);
        tag_library(library, digest);
    }
    return library;
}

/* A pipeline's key from its functions' tags; empty when one has none. */
std::string key_of(MTLRenderPipelineDescriptor *descriptor)
{
    NSData *vertex = tag_of(descriptor.vertexFunction), *fragment = tag_of(descriptor.fragmentFunction);
    if ((descriptor.vertexFunction && !vertex) || (descriptor.fragmentFunction && !fragment) || (!vertex && !fragment))
        return {};
    CC_SHA256_CTX context;
    CC_SHA256_Init(&context);
    const unsigned char kind[3] = {'r', static_cast<unsigned char>(vertex ? 'v' : '-'), static_cast<unsigned char>(fragment ? 'f' : '-')};
    CC_SHA256_Update(&context, kind, sizeof(kind));
    if (vertex) CC_SHA256_Update(&context, vertex.bytes, static_cast<CC_LONG>(vertex.length));
    if (fragment) CC_SHA256_Update(&context, fragment.bytes, static_cast<CC_LONG>(fragment.length));
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &context);
    return hex_of(digest);
}

std::string key_of(MTLComputePipelineDescriptor *descriptor)
{
    NSData *compute = tag_of(descriptor.computeFunction);
    if (!compute) return {};
    CC_SHA256_CTX context;
    CC_SHA256_Init(&context);
    const unsigned char kind = 'c';
    CC_SHA256_Update(&context, &kind, 1);
    CC_SHA256_Update(&context, compute.bytes, static_cast<CC_LONG>(compute.length));
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &context);
    return hex_of(digest);
}

NSString *classic_folder(const std::string &key)
{
    return [classic_directory stringByAppendingPathComponent:[NSString stringWithFormat:@"%.2s", key.c_str()]];
}

void say_over_cap(Room room)
{
    if (room == kAllFull)
    {
        if (!over_total.fetch_add(1))
            std::fprintf(stderr, "%s: pipeline cache: all games' folders would pass the %llu MB cap over all games; "
                         "what is kept is still found, later pipelines are not kept until room is made\n", log_prefix,
                         static_cast<unsigned long long>(total_cap_bytes >> 20));
        return;
    }
    if (!over_cap.fetch_add(1))
        std::fprintf(stderr, "%s: pipeline cache: %llu MB kept or waiting to be written, the cap; later pipelines "
                     "are not kept\n", log_prefix, static_cast<unsigned long long>(cap_bytes >> 20));
}

/* Files a classic archive under a key, once; under classic_mutex. */
void index_file(const std::string &key, const std::string &path)
{
    std::vector<std::string> &files = classic_index[key];
    for (const std::string &file : files)
        if (file == path) return;
    files.push_back(path);
}

/* Today's path: writes what a classic call compiled to an archive of its own, off the
 * calling thread, from a copy of its descriptor. The add compiles it again. */
template <typename Descriptor> void classic_capture_later(Descriptor *descriptor, std::string key, bool render)
{
    if (!writer_on) return;
    if (const Room room = classic_room())
    {
        say_over_cap(room);
        return;
    }
    if (capture_backlog.fetch_add(1) >= kCaptureBacklog)
    {
        capture_backlog.fetch_sub(1);
        if (!capture_dropped.fetch_add(1))
            std::fprintf(stderr, "%s: pipeline cache: %d pipelines wait to be kept; later ones are dropped until "
                         "they are (the summary counts them)\n", log_prefix, kCaptureBacklog);
        return;
    }
    /* A block copies a C++ object it names, not one it reaches through a reference.
     * The descriptor is copied here, on the calling thread: D3DMetal goes on using
     * its own and changes it for the next pipeline while this one is being kept, and
     * reading it from the other thread then corrupted the heap (Rosetta, in-process). */
    descriptor = [descriptor copy];
    dispatch_group_async(capture_group, capture_queues[capture_turn.fetch_add(1) & 1], ^{
        const Flight flight = begin_flight();
        @autoreleasepool
        {
            MTLBinaryArchiveDescriptor *empty = [[MTLBinaryArchiveDescriptor alloc] init];
            id<MTLBinaryArchive> archive = [cache_device newBinaryArchiveWithDescriptor:empty error:nil];
            [empty release];
            NSError *error = nil;
            BOOL added = archive && (render
                ? [archive addRenderPipelineFunctionsWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor
                                                               error:&error]
                : [archive addComputePipelineFunctionsWithDescriptor:(MTLComputePipelineDescriptor *)descriptor
                                                                error:&error]);
            NSString *folder = classic_folder(key);
            NSString *name = [NSString stringWithFormat:@"%s-%d-%u.bin", key.c_str(), getpid(),
                                       classic_written.fetch_add(1)];
            NSString *path = [folder stringByAppendingPathComponent:name];
            if (added)
            {
                [[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES
                                                           attributes:nil error:nil];
                added = [archive serializeToURL:part_of(path) error:&error] && put_in_place(path);
            }
            if (!added && classic_failed.fetch_add(1) < 5)
                std::fprintf(stderr, "%s: pipeline cache: keeping a pipeline failed: %s\n", log_prefix,
                             error.localizedDescription.UTF8String ?: "unknown");
            if (added)
            {
                classic_kept_bytes.fetch_add(size_of(path), std::memory_order_relaxed);
                classic_kept.fetch_add(1, std::memory_order_relaxed);
                std::lock_guard<std::mutex> lock(classic_mutex);
                index_file(key, path.UTF8String);
            }
            [archive release];
        }
        end_flight(flight);
        [descriptor release];
        capture_backlog.fetch_sub(1);
    });
}

/* Writes a batch, on a batch queue: the keys it holds as <name>.keys, then the archive
 * as <name>.bin, each through a .part and renamed into place, .keys first. A start files
 * a .bin under the keys of its .keys and removes either one left without the other. */
void write_batch(Batch *batch)
{
    const uint64_t pipelines = batch->keys.size();
    @autoreleasepool
    {
        std::vector<std::string> keys = batch->keys;
        std::sort(keys.begin(), keys.end());
        keys.erase(std::unique(keys.begin(), keys.end()), keys.end());
        NSString *folder = classic_folder(keys.front());
        /* The session's start is in the name: <pid>-<n> alone came back in a later session
         * that got the same pid, and rename() put its batch over the earlier one's (review,
         * 2026-12-15; a 1 in 256 chance per name, as the folder is the first key's). */
        NSString *name = [NSString stringWithFormat:@"batch-%d-%lld-%u", getpid(),
                                   static_cast<long long>(session_started), classic_written.fetch_add(1)];
        NSString *bin = [folder stringByAppendingPathComponent:[name stringByAppendingString:@".bin"]];
        NSString *list = [folder stringByAppendingPathComponent:[name stringByAppendingString:@".keys"]];
        const std::string list_path = list.fileSystemRepresentation, list_part = list_path + ".part";
        [[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil
                                                        error:nil];
        std::string text = "# " + std::to_string(pipelines) + " pipelines\n";
        for (const std::string &key : keys) text += key + "\n";
        bool written = false;
        if (std::FILE *file = std::fopen(list_part.c_str(), "w"))
        {
            written = std::fwrite(text.data(), 1, text.size(), file) == text.size();
            written = !std::fclose(file) && written;
        }
        NSError *error = nil;
        const auto began = std::chrono::steady_clock::now();
        written = written && [batch->archive serializeToURL:part_of(bin) error:&error];
        written = written && !rename(list_part.c_str(), list_path.c_str()) && put_in_place(bin);
        if (!written)
        {
            unlink(list_part.c_str());
            unlink(list_path.c_str());
            unlink([bin stringByAppendingString:@".part"].fileSystemRepresentation);
            if (batch_failed.fetch_add(1) < 5)
                std::fprintf(stderr, "%s: pipeline cache: writing %s.bin (%llu pipelines, %.2f s) failed: %s\n",
                             log_prefix, name.UTF8String, static_cast<unsigned long long>(pipelines),
                             seconds_since(began), error.localizedDescription.UTF8String ?: "unknown");
        }
        else
        {
            classic_kept_bytes.fetch_add(size_of(bin), std::memory_order_relaxed);
            classic_kept.fetch_add(pipelines, std::memory_order_relaxed);
            batches_written.fetch_add(1, std::memory_order_relaxed);
            const std::string path = bin.UTF8String;
            std::lock_guard<std::mutex> lock(classic_mutex);
            for (const std::string &key : keys) index_file(key, path);
        }
        [batch->archive release];
    }
    batch_pending.fetch_sub(pipelines);
    end_flight(batch->flight);
    delete batch;
}

/* A batch leaves the pool for good: to a batch queue, or let go if it holds nothing. */
void hand_to_writer(Batch *batch)
{
    batches_open.fetch_sub(1);
    if (batch->keys.empty())
    {
        [batch->archive release];
        end_flight(batch->flight);
        delete batch;
        return;
    }
    batches_waiting.fetch_add(1);
    dispatch_group_async(capture_group, batch_queues[batch_turn.fetch_add(1) & 1], ^{
        write_batch(batch);
        batches_waiting.fetch_sub(1);
    });
}

/* Hands the pool's batches that had nothing added for idle seconds to the writer:
 * every second for kBatchIdle (batch_timer), and all of them at the end. A thread
 * that stops compiling leaves its last batch in the pool. */
void flush_batches(double idle)
{
    std::vector<Batch *> ready;
    {
        std::lock_guard<std::mutex> lock(batch_mutex);
        const double now = up_now();
        for (auto it = batch_pool.begin(); it != batch_pool.end();)
            if (now - (*it)->last_up >= idle)
            {
                ready.push_back(*it);
                it = batch_pool.erase(it);
            }
            else
                ++it;
    }
    for (Batch *batch : ready) hand_to_writer(batch);
}

/* A batch for the calling thread alone: the pool's last for this device, else a new one
 * (in flight from before its first add), or null past the limits. */
Batch *take_batch(id device)
{
    {
        std::lock_guard<std::mutex> lock(batch_mutex);
        for (auto it = batch_pool.end(); it != batch_pool.begin();)
        {
            --it;
            if ((*it)->device != device) continue;
            Batch *batch = *it;
            batch_pool.erase(it);
            return batch;
        }
    }
    if (batches_open.load() >= kOpenBatches || batches_waiting.load() >= kBatchBacklog) return nullptr;
    Batch *batch = new Batch;
    batch->device = device;
    batch->flight = begin_flight();
    @autoreleasepool
    {
        MTLBinaryArchiveDescriptor *empty = [[MTLBinaryArchiveDescriptor alloc] init];
        batch->archive = [static_cast<id<MTLDevice>>(device) newBinaryArchiveWithDescriptor:empty error:nil];
        [empty release];
    }
    if (!batch->archive)
    {
        end_flight(batch->flight);
        delete batch;
        return nullptr;
    }
    batches_open.fetch_add(1);
    return batch;
}

/* After a thread's add and create: back to the pool, or to the writer once full. */
void give_back(Batch *batch)
{
    batch->last_up = up_now();
    if (batch->keys.size() >= batch_size)
    {
        hand_to_writer(batch);
        return;
    }
    std::lock_guard<std::mutex> lock(batch_mutex);
    batch_pool.push_back(batch);
}

/* A classic miss compiled once (the classic cache, above): added to a batch on the
 * calling thread, then made from that batch's archive with D3DMetal's options and
 * reflection as they are. No MTLPipelineOptionFailOnBinaryArchiveMiss (see the hit
 * path); without it the probe's creates were hits all the same (0.00-0.01 ms, no
 * compiler CPU). Returns false, having made nothing, when today's path must make the
 * pipeline; true with what the game gets otherwise. */
template <typename Descriptor> bool compile_once_call(IMP original, id self, SEL cmd, Descriptor *descriptor,
                                                      NSUInteger options, id *reflection, NSError **error,
                                                      const std::string &key, bool render, id *result)
{
    using Fn = id (*)(id, SEL, id, NSUInteger, id *, NSError **);
    if (!compile_once || once_off.load(std::memory_order_relaxed) || classic_room() != kRoom) return false;
    Batch *batch = take_batch(self);
    if (!batch)
    {
        once_no_batch.fetch_add(1, std::memory_order_relaxed);
        return false;
    }
    const auto began = std::chrono::steady_clock::now();
    BOOL added;
    @autoreleasepool
    {
        NSError *add_error = nil;
        added = render ? [batch->archive addRenderPipelineFunctionsWithDescriptor:(MTLRenderPipelineDescriptor *)descriptor
                                                                            error:&add_error]
                       : [batch->archive addComputePipelineFunctionsWithDescriptor:(MTLComputePipelineDescriptor *)descriptor
                                                                             error:&add_error];
        if (!added && once_add_failed.fetch_add(1) < 5)
            std::fprintf(stderr, "%s: pipeline cache: adding a pipeline to its batch failed (%s); it is made and "
                         "kept the old way\n", log_prefix, add_error.localizedDescription.UTF8String ?: "unknown");
    }
    if (!added)
    {
        /* What the batch holds is written now: an archive an add failed in is not used again. */
        hand_to_writer(batch);
        return false;
    }
    once_add_ns.fetch_add(std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now() - began)
                              .count(), std::memory_order_relaxed);
    batch->keys.push_back(key);
    batch_pending.fetch_add(1);
    Descriptor *mine = [descriptor copy];
    @autoreleasepool
    {
        NSArray *existing = descriptor.binaryArchives;
        mine.binaryArchives = existing.count ? [existing arrayByAddingObject:batch->archive] : @[batch->archive];
    }
    const auto created = std::chrono::steady_clock::now();
    id state = reinterpret_cast<Fn>(original)(self, cmd, mine, options, reflection, error);
    const double create_took = seconds_since(created);
    [mine release];
    if (!state)
    {
        /* The key leaves the batch before it goes back: filed under it, the batch would be
         * opened for that key in later lookups, and a make with it may fail again where
         * one as asked works (the case this branch is for). The archive still holds the
         * pipeline, under no key. Review, 2026-12-15. */
        batch->keys.pop_back();
        batch_pending.fetch_sub(1);
    }
    give_back(batch);
    once_create_ns.fetch_add(static_cast<uint64_t>(create_took * 1e9), std::memory_order_relaxed);
    if (!state)
    {
        /* The game gets one made as it asked; it is not kept. */
        if (once_create_failed.fetch_add(1) < 5)
            std::fprintf(stderr, "%s: pipeline cache: a pipeline made from its batch failed; it is made as asked\n",
                         log_prefix);
        *result = reinterpret_cast<Fn>(original)(self, cmd, descriptor, options, reflection, error);
        if (*result) classic_misses.fetch_add(1, std::memory_order_relaxed);
        return true;
    }
    classic_misses.fetch_add(1, std::memory_order_relaxed);
    const uint64_t made = once_made.fetch_add(1) + 1;
    if (create_took < kQuickCreate) once_quick.fetch_add(1, std::memory_order_relaxed);
    if (made == kOnceCheck && once_quick.load() * 2 < made && !once_off.exchange(true))
        std::fprintf(stderr, "%s: pipeline cache: of the first %llu pipelines compiled once only %llu were made from "
                     "their batch in under %.0f ms, so Metal compiled them again; for the rest of the session they "
                     "are made and kept the old way\n", log_prefix, static_cast<unsigned long long>(made),
                     static_cast<unsigned long long>(once_quick.load()), kQuickCreate * 1e3);
    *result = state;
    return true;
}

/* A classic call through the cache: looked up first, compiled and kept on a miss. */
template <typename Descriptor> id classic_call(IMP original, id self, SEL cmd, Descriptor *descriptor,
                                               NSUInteger options, id *reflection, NSError **error, bool cached,
                                               bool render)
{
    using Fn = id (*)(id, SEL, id, NSUInteger, id *, NSError **);
    if (!cached || !classic_directory || !descriptor)
        return reinterpret_cast<Fn>(original)(self, cmd, descriptor, options, reflection, error);
    const std::string key = key_of(descriptor);
    if (key.empty())
    {
        classic_unkeyed.fetch_add(1, std::memory_order_relaxed);
        return reinterpret_cast<Fn>(original)(self, cmd, descriptor, options, reflection, error);
    }
    std::vector<std::string> files;
    {
        std::lock_guard<std::mutex> lock(classic_mutex);
        auto found = classic_index.find(key);
        if (found != classic_index.end()) files = found->second;
    }
    if (!files.empty())
    {
        /* The call itself stays out of any autorelease pool of this code: the
         * reflection it hands back is autoreleased, and a pool drained here freed it
         * under D3DMetal, which released it again. */
        id state = nil;
        bool archives_tried = false;
        NSMutableArray *archives = [[NSMutableArray alloc] initWithCapacity:files.size()];
        @autoreleasepool
        {
            for (const std::string &file : files)
            {
                MTLBinaryArchiveDescriptor *source = [[MTLBinaryArchiveDescriptor alloc] init];
                source.url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:file.c_str()]];
                id<MTLBinaryArchive> archive = [static_cast<id<MTLDevice>>(self) newBinaryArchiveWithDescriptor:source
                                                                                                         error:nil];
                [source release];
                if (!archive) continue;
                [archives addObject:archive];
                [archive release];
            }
        }
        classic_opened.fetch_add(archives.count, std::memory_order_relaxed);
        uint64_t most = classic_most.load(std::memory_order_relaxed);
        while (archives.count > most && !classic_most.compare_exchange_weak(most, archives.count)) {}
        archives_tried = archives.count != 0;
        if (archives.count)
        {
            Descriptor *mine = [descriptor copy];
            NSArray *existing = descriptor.binaryArchives;
            NSArray *all = existing.count ? [existing arrayByAddingObjectsFromArray:archives] : nil;
            mine.binaryArchives = all ?: archives;
            /* No MTLPipelineOptionFailOnBinaryArchiveMiss: with it, in a Rosetta game
             * with D3DMetal in-process, 6 warm runs in 31 of the cache probe ended in
             * malloc's heap-corruption abort on the main thread; without it 1 in 32,
             * as the probe does with no cache at all (1 in 20). Metal uses the
             * archives when they hold the pipeline and compiles it otherwise: a key
             * shared by two pipelines (function constants, formats, blending) opens the
             * first one's file for the second, and Metal compiles the second. */
            const auto made = std::chrono::steady_clock::now();
            state = reinterpret_cast<Fn>(original)(self, cmd, mine, options, reflection, error);
            const double took = seconds_since(made);
            [mine release];
            const uint64_t tried = classic_tried.fetch_add(1, std::memory_order_relaxed) + 1;
            if (state && took >= kQuickCreate && writer_on && !variants_off.load(std::memory_order_relaxed))
            {
                /* Metal compiled it: the archives did not hold this pipeline. Kept the old
                 * way (a copy of the descriptor added off this thread, which compiles it
                 * once more), so it is a hit from the next start. Before 2026-12-15 such a
                 * pipeline was compiled at every start and never kept; PBZ started that day
                 * with 14,616 pipelines in 14,426 keys. A slow make that was a hit after all
                 * keeps a copy too: one more file under the key. */
                const uint64_t again = classic_variants.fetch_add(1, std::memory_order_relaxed) + 1;
                classic_capture_later(descriptor, key, render);
                if (again % kVariantCheck == 0 && again * kVariantShare > tried && !variants_off.exchange(true))
                    std::fprintf(stderr, "%s: pipeline cache: %llu of %llu pipelines made with archives took over "
                                 "%.0f ms; slowness does not show a compile here, and none is kept again this "
                                 "session\n", log_prefix, static_cast<unsigned long long>(again),
                                 static_cast<unsigned long long>(tried), kQuickCreate * 1e3);
            }
        }
        [archives release];
        if (state)
        {
            classic_hits.fetch_add(1, std::memory_order_relaxed);
            return state;
        }
        if (archives_tried)
        {
            /* Made with the archives and failed. Made again as asked, so a file on disk
             * can never cost the game a pipeline it gets without the cache; not kept, as
             * the file that failed would be opened with the new one. Until 2026-12-15 this
             * returned the failure ("the same call without them would too"); the
             * compiled-once path showed that is not certain. */
            classic_retried.fetch_add(1, std::memory_order_relaxed);
            state = reinterpret_cast<Fn>(original)(self, cmd, descriptor, options, reflection, error);
            if (state) classic_misses.fetch_add(1, std::memory_order_relaxed);
            return state;
        }
    }
    id state = nil;
    if (writer_on &&
        compile_once_call(original, self, cmd, descriptor, options, reflection, error, key, render, &state))
        return state;
    state = reinterpret_cast<Fn>(original)(self, cmd, descriptor, options, reflection, error);
    if (state)
    {
        classic_misses.fetch_add(1, std::memory_order_relaxed);
        classic_capture_later(descriptor, key, render);
    }
    return state;
}

/* The classic calls are counted and timed; D3DMetal's render and compute descriptors are cached. */
id hook_render(id self, SEL cmd, MTLRenderPipelineDescriptor *descriptor, NSUInteger options, id *reflection,
               NSError **error)
{
    CallTimer timer(kRender);
    const bool cached = called_by_d3dmetal(__builtin_return_address(0), "a pipeline", said_pipeline);
    return classic_call(original_render, self, cmd, descriptor, options, reflection, error, cached, true);
}

id hook_render_error(id self, SEL cmd, id descriptor, NSError **error)
{
    CallTimer timer(kRenderError);
    return reinterpret_cast<id (*)(id, SEL, id, NSError **)>(original_render_error)(self, cmd, descriptor, error);
}

id hook_compute(id self, SEL cmd, MTLComputePipelineDescriptor *descriptor, NSUInteger options, id *reflection,
                NSError **error)
{
    CallTimer timer(kCompute);
    const bool cached = called_by_d3dmetal(__builtin_return_address(0), "a pipeline", said_pipeline);
    return classic_call(original_compute, self, cmd, descriptor, options, reflection, error, cached, false);
}

id hook_compute_function(id self, SEL cmd, id function, NSError **error)
{
    CallTimer timer(kComputeFunction);
    return reinterpret_cast<id (*)(id, SEL, id, NSError **)>(original_compute_function)(self, cmd, function, error);
}

id hook_mesh(id self, SEL cmd, id descriptor, NSUInteger options, id *reflection, NSError **error)
{
    CallTimer timer(kMesh);
    return reinterpret_cast<id (*)(id, SEL, id, NSUInteger, id *, NSError **)>(original_mesh)(
        self, cmd, descriptor, options, reflection, error);
}

/* The original is stored before the hook goes in: another thread may call the
 * method the moment it does (D3DMetal makes functions on 16 threads while the
 * library class is hooked), and found it NULL when it was stored after. */
IMP replace(Class cls, const char *selector, IMP replacement, IMP *original)
{
    Method method = class_getInstanceMethod(cls, sel_registerName(selector));
    if (!method)
    {
        std::fprintf(stderr, "%s: pipeline cache: %s has no %s\n", log_prefix, class_getName(cls), selector);
        *original = nullptr;
        return nullptr;
    }
    __atomic_store_n(original, method_getImplementation(method), __ATOMIC_RELEASE);
    method_setImplementation(method, replacement);
    return *original;
}

NSString *sanitized(NSString *text)
{
    NSCharacterSet *bad = [[NSCharacterSet alphanumericCharacterSet] invertedSet];
    return [[text componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@"_"];
}

/* Every session captures every pipeline it compiled or found in an archive, so
 * its archives hold all it used: the two most recent sessions' are kept, the
 * older ones go. Archives are named archive-<pid>-<n>.bin. */
void prune_sessions()
{
    NSFileManager *files = [NSFileManager defaultManager];
    NSMutableDictionary *newest = [NSMutableDictionary dictionary];   /* session -> its newest time */
    NSArray *names = [files contentsOfDirectoryAtPath:cache_directory error:nil];
    for (NSString *file in names)
    {
        NSArray *parts = [file componentsSeparatedByString:@"-"];
        if (![file hasPrefix:@"archive-"] || ![file hasSuffix:@".bin"] || parts.count != 3) continue;
        NSDate *date = [[files attributesOfItemAtPath:[cache_directory stringByAppendingPathComponent:file] error:nil]
                        fileModificationDate];
        NSDate *seen = newest[parts[1]];
        if (date && (!seen || [date compare:seen] == NSOrderedDescending)) newest[parts[1]] = date;
    }
    NSArray *sessions = [newest keysSortedByValueUsingComparator:^NSComparisonResult(NSDate *a, NSDate *b) {
        return [b compare:a];
    }];
    if (sessions.count <= 2) return;
    NSSet *kept = [NSSet setWithArray:[sessions subarrayWithRange:NSMakeRange(0, 2)]];
    for (NSString *file in names)
    {
        NSArray *parts = [file componentsSeparatedByString:@"-"];
        if (![file hasPrefix:@"archive-"] || ![file hasSuffix:@".bin"] || parts.count != 3 ||
            [kept containsObject:parts[1]]) continue;
        [files removeItemAtPath:[cache_directory stringByAppendingPathComponent:file] error:nil];
        std::fprintf(stderr, "%s: pipeline cache: removed %s, from an older session\n", log_prefix,
                     file.UTF8String);
    }
}

/* An image's LC_UUID, upper case with dashes; empty when it has none. */
std::string uuid_of(const struct mach_header *header)
{
    if (!header || (header->magic != MH_MAGIC_64 && header->magic != MH_MAGIC)) return {};
    const char *command = reinterpret_cast<const char *>(header) +
                          (header->magic == MH_MAGIC_64 ? sizeof(struct mach_header_64) : sizeof(struct mach_header));
    for (uint32_t i = 0; i < header->ncmds; ++i)
    {
        const struct load_command *load = reinterpret_cast<const struct load_command *>(command);
        if (load->cmd == LC_UUID)
        {
            char text[37];
            uuid_unparse_upper(reinterpret_cast<const struct uuid_command *>(load)->uuid, text);
            return text;
        }
        command += load->cmdsize;
    }
    return {};
}

/* The first 8 hex digits of a UUID, lower case; 00000000 when there is none. */
std::string short_uuid(const std::string &uuid)
{
    if (uuid.size() < 8) return "00000000";
    std::string text = uuid.substr(0, 8);
    for (char &c : text)
        if (c >= 'A' && c <= 'F') c = static_cast<char>(c - 'A' + 'a');
    return text;
}

/* D3DMetal's own cache keys on its image's LC_UUID and on that of the image holding
 * IRCompilerSetTargetTriple (libmetalirconverter), so these are found the same way. */
void identify_images()
{
    if (!d3dmetal_header)
        for (uint32_t i = 0, count = _dyld_image_count(); i < count; ++i)
        {
            const char *name = _dyld_get_image_name(i);
            if (!name || !std::strstr(name, "/D3DMetal")) continue;
            d3dmetal_header = _dyld_get_image_header(i);
            d3dmetal_path = name;
            break;
        }
    d3dmetal_uuid = uuid_of(d3dmetal_header);
    Dl_info info;
    void *triple = dlsym(RTLD_DEFAULT, "_Z25IRCompilerSetTargetTripleP10IRCompilerPKc");
    if (triple && dladdr(triple, &info) && info.dli_fbase)
        converter_uuid = uuid_of(static_cast<const struct mach_header *>(info.dli_fbase));
}

bool known_d3dmetal()
{
    for (const char *known : kKnownD3DMetal)
        if (d3dmetal_uuid == known) return true;
    return false;
}

NSString *os_version()
{
    const NSOperatingSystemVersion v = [[NSProcessInfo processInfo] operatingSystemVersion];
    return [NSString stringWithFormat:@"%ld.%ld.%ld", static_cast<long>(v.majorVersion),
                                      static_cast<long>(v.minorVersion), static_cast<long>(v.patchVersion)];
}

NSString *os_build()
{
    char build[64] = {0};
    size_t size = sizeof(build) - 1;
    return sysctlbyname("kern.osversion", build, &size, nullptr, 0) ? @"" : @(build);
}

NSDictionary *manifest_of(NSString *folder)
{
    NSData *data = [NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:@"manifest.json"]];
    id manifest = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    return [manifest isKindOfClass:[NSDictionary class]] ? manifest : nil;
}

NSString *manifest_text(NSDictionary *manifest, NSString *key)
{
    id value = manifest[key];
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

double manifest_number(NSDictionary *manifest, NSString *key)
{
    id value = manifest[key];
    return [value isKindOfClass:[NSNumber class]] ? [value doubleValue] : 0;
}

/* What the cache folder is for and when it was last used, written as manifest.json.tmp-<pid>
 * and renamed over the old one, so a reader never sees half of it. One writer at a time
 * (manifest_mutex, a leaf no game thread takes): the checkpoint and the end can meet.
 *
 * It is written at start, at every checkpoint and at the end, and says how the session
 * ended: "running" until the end, "cleanly" from the end, "cut off" from _exit. A start
 * that finds "running" says so: that session was killed or its end never ran. In PBZ on
 * 2026-12-15 a second session exited 0 with no summary and a manifest left from its start. */
NSString *manifest_game, *manifest_gpu;   /* retained */

/* The Steam game this process was started for (SteamGameId, else SteamAppId), or "". Steam sets
 * both for the game it starts; the processes a game starts (a publisher's launcher, EADesktop.exe)
 * are expected to inherit them (inferred: not read from a running process). The cap over all games
 * never moves a folder of the same Steam game: in FC 27 on 2026-12-15 (measured, manifests)
 * Launcher.exe and EADesktop.exe started their sessions 22 s and 11 s before FC27.exe did. */
const std::string &steam_app()
{
    static const std::string app = [] {
        for (const char *name : {"SteamGameId", "SteamAppId"})
        {
            const char *value = std::getenv(name);
            if (value && *value && std::strcmp(value, "0")) return std::string(value);
        }
        return std::string();
    }();
    return app;
}
double manifest_created;
std::mutex &manifest_mutex = *new std::mutex;
const char *session_end = "running";      /* under manifest_mutex */

void write_manifest(const char *ended = nullptr)
{
    std::lock_guard<std::mutex> lock(manifest_mutex);
    if (ended) session_end = ended;
    @autoreleasepool
    {
        const double now = wall_now();
        NSMutableDictionary *manifest = [NSMutableDictionary dictionaryWithDictionary:@{
            @"schema" : @1,
            @"plugin" : @(kCacheVersion),
            @"exe" : manifest_game ?: @"",
            @"gpu" : manifest_gpu ?: @"",
            @"macos_version" : os_version(),
            @"macos_build" : os_build(),
            @"d3dmetal_path" : @(d3dmetal_path.c_str()),
            @"d3dmetal_uuid" : @(d3dmetal_uuid.c_str()),
            @"ir_converter_uuid" : @(converter_uuid.c_str()),
#if defined(__x86_64__)
            @"arch" : @"x86_64",
#else
            @"arch" : @"arm64",
#endif
            @"mode" : classic_only ? @"classic only" : @"full",
            @"created" : @(static_cast<long long>(manifest_created ? manifest_created : now)),
            @"last_used" : @(static_cast<long long>(now)),
            @"classic_bytes" : @(classic_kept_bytes.load()),
            @"archive_bytes" : @(classic_only ? left_archive_bytes : archive_kept_bytes.load()),
            @"classic_pipelines" : @(classic_pipelines_at_start + classic_kept.load()),
            @"classic_batch" : @(compile_once ? batch_size : 0),
            @"pid" : @(getpid()),
            @"started" : @(static_cast<long long>(session_started)),
            @"ended" : @(session_end),
            @"pipelines_cap_mb" : @(total_cap_bytes >> 20),
            @"evicted_folders" : @(evicted_folders.load()),
            @"steam_app" : @(steam_app().c_str()),
        }];
        /* Every folder of pipelines/ with this one, as the last count found them: only once a count ended. */
        if (total_counted.load()) manifest[@"pipelines_bytes"] = @(others_bytes.load() + own_bytes());
        NSData *data = [NSJSONSerialization dataWithJSONObject:manifest
                                                       options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                                         error:nil];
        NSString *path = [cache_directory stringByAppendingPathComponent:@"manifest.json"];
        NSString *temporary = [path stringByAppendingFormat:@".tmp-%d", getpid()];
        if (!data || ![data writeToFile:temporary atomically:NO] ||
            rename(temporary.fileSystemRepresentation, path.fileSystemRepresentation))
        {
            unlink(temporary.fileSystemRepresentation);
            std::fprintf(stderr, "%s: pipeline cache: writing %s failed\n", log_prefix, path.UTF8String);
        }
    }
}

/* A process using a folder holds a shared flock on its .inuse for as long as it lives
 * (the descriptor is never closed; the kernel lets go when the process ends). A pruner
 * moves a folder only with an exclusive lock on it, so a folder a running game uses is
 * never moved; and if a folder moved while this took its lock, the lock is taken again
 * on a new one. Returns false when no lock could be had. */
bool hold_in_use(NSString *folder, bool create)
{
    NSString *path = [folder stringByAppendingPathComponent:@".inuse"];
    for (int attempt = 0; attempt < 3; ++attempt)
    {
        if (create)
            [[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES
                                                       attributes:nil error:nil];
        const int fd = open(path.fileSystemRepresentation, (create ? O_RDWR | O_CREAT : O_RDONLY) | O_CLOEXEC, 0644);
        if (fd < 0) return false;
        if (flock(fd, LOCK_SH))
        {
            close(fd);
            return false;
        }
        struct stat held, there;
        if (!fstat(fd, &held) && !stat(path.fileSystemRepresentation, &there) && held.st_dev == there.st_dev &&
            held.st_ino == there.st_ino)
            return true;
        close(fd);
        if (!create) return false;
    }
    return false;
}

/* Moves a folder of pipelines/<exe>/ into pipelines/.trash/ if no process uses it. */
bool to_trash(NSString *pipelines, NSString *game, NSString *name)
{
    NSString *folder = [[pipelines stringByAppendingPathComponent:game] stringByAppendingPathComponent:name];
    const int fd = open([folder stringByAppendingPathComponent:@".inuse"].fileSystemRepresentation,
                        O_RDWR | O_CREAT | O_CLOEXEC, 0644);
    if (fd < 0) return false;
    if (flock(fd, LOCK_EX | LOCK_NB))
    {
        close(fd);
        std::fprintf(stderr, "%s: pipeline cache: %s/%s is in use by another process; left where it is\n", log_prefix,
                     game.UTF8String, name.UTF8String);
        return false;
    }
    NSDictionary *manifest = manifest_of(folder);
    NSString *trash = [pipelines stringByAppendingPathComponent:@".trash"];
    [[NSFileManager defaultManager] createDirectoryAtPath:trash withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *target = [trash stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%@-%d-%lld", game, name,
                                                                       getpid(), static_cast<long long>(wall_now())]];
    const bool moved = !rename(folder.fileSystemRepresentation, target.fileSystemRepresentation);
    close(fd);
    if (!moved) return false;
    if (manifest)
        std::fprintf(stderr, "%s: pipeline cache: %s/%s to the trash (%.1f MB by its manifest)\n", log_prefix,
                     game.UTF8String, name.UTF8String,
                     (manifest_number(manifest, @"classic_bytes") + manifest_number(manifest, @"archive_bytes")) / 1e6);
    else
        std::fprintf(stderr, "%s: pipeline cache: %s/%s to the trash (no manifest; its size is counted as it goes)\n",
                     log_prefix, game.UTF8String, name.UTF8String);
    return true;
}

/* The other folders of this exe: the one most recently used for the same GPU and macOS
 * within 30 days is kept, for a second runner used in turn with this one; every other
 * one, a folder of the first cache with no manifest too, goes to the trash. One process
 * at a time does this for an exe (.prune.lock). Nothing outside pipelines/<exe>/ is
 * looked at. */
void prune_others(NSString *pipelines, NSString *game, NSString *current)
{
    NSString *folder = [pipelines stringByAppendingPathComponent:game];
    const int lock = open([folder stringByAppendingPathComponent:@".prune.lock"].fileSystemRepresentation,
                          O_RDWR | O_CREAT | O_CLOEXEC, 0644);
    if (lock < 0) return;
    if (flock(lock, LOCK_EX | LOCK_NB))
    {
        close(lock);
        return;
    }
    const double now = wall_now();
    NSString *kept = nil;
    double kept_used = 0;
    NSMutableArray<NSString *> *others = [NSMutableArray array];
    for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:folder error:nil])
    {
        if ([name hasPrefix:@"."] || [name isEqualToString:current]) continue;
        struct stat info;
        if (lstat([folder stringByAppendingPathComponent:name].fileSystemRepresentation, &info) || !S_ISDIR(info.st_mode))
            continue;
        [others addObject:name];
        NSDictionary *manifest = manifest_of([folder stringByAppendingPathComponent:name]);
        const double used = manifest_number(manifest, @"last_used");
        if (manifest && [manifest_text(manifest, @"gpu") isEqualToString:manifest_gpu] &&
            [manifest_text(manifest, @"macos_version") isEqualToString:os_version()] && used >= now - 30 * 86400 &&
            used > kept_used)
        {
            kept = name;
            kept_used = used;
        }
    }
    for (NSString *name in others)
        if (![name isEqualToString:kept]) to_trash(pipelines, game, name);
    if (kept)
        std::fprintf(stderr, "%s: pipeline cache: kept %s/%s too, used %.1f days ago\n", log_prefix, game.UTF8String,
                     kept.UTF8String, (now - kept_used) / 86400);
    close(lock);
}

/* Empties pipelines/.trash, on a background thread after the cache is set up; what a
 * process ending cuts off is deleted by the next start. */
void empty_trash_later(NSString *pipelines)
{
    NSString *trash = [[pipelines stringByAppendingPathComponent:@".trash"] retain];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_BACKGROUND, 0), ^{
        @autoreleasepool
        {
            NSFileManager *files = [NSFileManager defaultManager];
            for (NSString *name in [files contentsOfDirectoryAtPath:trash error:nil])
            {
                NSString *path = [trash stringByAppendingPathComponent:name];
                uint64_t bytes = 0;
                NSDirectoryEnumerator *walk = [files enumeratorAtPath:path];
                for (NSString *relative in walk)
                {
                    (void)relative;
                    bytes += walk.fileAttributes.fileSize;
                }
                if ([files removeItemAtPath:path error:nil])
                    std::fprintf(stderr, "%s: pipeline cache: deleted %s from the trash (%.1f MB)\n", log_prefix,
                                 name.UTF8String, bytes / 1e6);
            }
        }
        [trash release];
    });
}

/* THE CAP OVER ALL GAMES (the header). Run on total_queue alone, never on a game's thread: the
 * first pass is set off from inside D3DMetal's first device call. Each pass:
 *
 * - takes pipelines/.total.lock, so two games starting together count one after the other
 *   (non-blocking, tried for up to 5 s; else the next checkpoint tries again);
 * - lists every pipelines/<exe>/<folder> but this session's own, and counts each by its
 *   manifest where that can be trusted: written by this version, and either ended (cleanly or
 *   cut off) or held by a running process, whose manifest is at most one checkpoint (30 s) old.
 *   A manifest only ever under-counts (static: its bytes are recounted from disk at each start
 *   and grow with each write). Any other folder is walked, with readdir and fstatat, within
 *   kTotalWalkBudget entries and kTotalWalkSeconds for the whole pass; a folder no process
 *   writes does not change, so its count is kept for the next pass while its mtime stands;
 * - when this session wants room (a pipeline refused for the cap, or within half the margin of
 *   it), not at start, moves folders of other exes to the trash (to_trash, which refuses a
 *   folder another process holds), least recently used first (the manifest's last_used, else
 *   the folder's mtime), until every folder with this session's own is the margin under the
 *   cap. A folder whose manifest names this session's Steam game (steam_app) never moves. The
 *   other folders of this session's own exe are counted and not moved: prune_others keeps at
 *   most one of them, for a second runner used in turn;
 * - says once when the cap cannot be met: what is kept is still found and nothing more is kept
 *   (total_under_cap), until a later pass finds room, as when another game ends.
 *
 * In the gap between counting a folder free and moving it, a game can start in it: to_trash's
 * exclusive lock fails if the game took its shared one first, and a game that waits on the lock
 * while the folder moves takes it again on a new, empty folder (hold_in_use): it starts cold, in
 * the folder used least recently of all. A lookups-only session holds no lock where .inuse is
 * missing; its folder can move under it, and its lookups then find nothing, which compiles the
 * pipelines as without the cache (static, find_and_make opens files by path). */
constexpr long kTotalWalkBudget = 200000;
constexpr double kTotalWalkSeconds = 1;
dispatch_queue_t total_queue;
NSString *pipelines_root, *own_exe, *own_key;   /* retained */
std::unordered_map<std::string, std::pair<double, uint64_t>> &walked =
    *new std::unordered_map<std::string, std::pair<double, uint64_t>>;   /* on total_queue only */
uint32_t total_passes;                                                    /* on total_queue only */

uint64_t total_margin()
{
    return std::min<uint64_t>(1024ull << 20, total_cap_bytes / 10);
}

/* Whether another process holds a folder: an exclusive lock on its .inuse that cannot be had
 * at once. Opened without O_CREAT, so a folder with no .inuse is free and stays without one. */
bool held_by_another(const std::string &folder)
{
    const int fd = open((folder + "/.inuse").c_str(), O_RDONLY | O_CLOEXEC);
    if (fd < 0) return false;
    const bool held = flock(fd, LOCK_EX | LOCK_NB) != 0;
    if (!held) flock(fd, LOCK_UN);
    close(fd);
    return held;
}

double mtime_of(const std::string &path)
{
    struct stat info;
    return lstat(path.c_str(), &info) ? 0 : info.st_mtimespec.tv_sec + info.st_mtimespec.tv_nsec / 1e9;
}

/* The bytes of the regular files under a folder, two levels down (classic/<xx>/), within the
 * pass's budget; `complete` turns false when the budget or the time ran out. */
uint64_t walk_bytes(const std::string &path, int depth, long &budget, double deadline, bool &complete)
{
    DIR *dir = opendir(path.c_str());
    if (!dir) return 0;
    const int fd = dirfd(dir);
    uint64_t bytes = 0;
    while (struct dirent *entry = readdir(dir))
    {
        if (!std::strcmp(entry->d_name, ".") || !std::strcmp(entry->d_name, "..")) continue;
        if (--budget < 0 || up_now() > deadline)
        {
            complete = false;
            break;
        }
        struct stat info;
        if (fstatat(fd, entry->d_name, &info, AT_SYMLINK_NOFOLLOW)) continue;
        if (S_ISREG(info.st_mode)) bytes += static_cast<uint64_t>(info.st_size);
        else if (S_ISDIR(info.st_mode) && depth > 0)
            bytes += walk_bytes(path + "/" + entry->d_name, depth - 1, budget, deadline, complete);
        if (!complete) break;
    }
    closedir(dir);
    return bytes;
}

struct OtherFolder
{
    NSString *exe, *name;   /* autoreleased, inside the pass's pool */
    uint64_t bytes;
    double used;
    bool held, same_game;   /* same_game: its manifest names this session's Steam game */
};

/* Every folder of pipelines/ but this session's, counted. `uncounted` is how many could be
 * counted only in part (the budget), whose bytes are then the larger of the part and the
 * manifest's. */
std::vector<OtherFolder> list_folders(long &budget, double deadline, uint64_t &uncounted)
{
    std::vector<OtherFolder> out;
    NSFileManager *files = [NSFileManager defaultManager];
    for (NSString *exe in [files contentsOfDirectoryAtPath:pipelines_root error:nil])
    {
        if ([exe hasPrefix:@"."]) continue;
        NSString *exe_folder = [pipelines_root stringByAppendingPathComponent:exe];
        struct stat info;
        if (lstat(exe_folder.fileSystemRepresentation, &info) || !S_ISDIR(info.st_mode)) continue;
        for (NSString *name in [files contentsOfDirectoryAtPath:exe_folder error:nil])
        {
            if ([name hasPrefix:@"."] || ([exe isEqualToString:own_exe] && [name isEqualToString:own_key])) continue;
            NSString *folder = [exe_folder stringByAppendingPathComponent:name];
            const std::string path = folder.fileSystemRepresentation;
            if (lstat(path.c_str(), &info) || !S_ISDIR(info.st_mode)) continue;
            OtherFolder found = {exe, name, 0, 0, held_by_another(path), false};
            NSDictionary *manifest = manifest_of(folder);
            NSString *app = manifest_text(manifest, @"steam_app");
            found.same_game = !steam_app().empty() && app && [app isEqualToString:@(steam_app().c_str())];
            const uint64_t by_manifest = static_cast<uint64_t>(manifest_number(manifest, @"classic_bytes") +
                                                               manifest_number(manifest, @"archive_bytes"));
            NSString *ended = manifest_text(manifest, @"ended");
            const bool trusted = manifest && [manifest_text(manifest, @"plugin") isEqualToString:@(kCacheVersion)] &&
                                 (found.held || [ended isEqualToString:@"cleanly"] || [ended isEqualToString:@"cut off"]);
            const double changed = std::max(mtime_of(path), mtime_of(path + "/classic"));
            if (trusted) found.bytes = by_manifest;
            else
            {
                auto known = walked.find(path);
                if (known != walked.end() && known->second.first == changed && !found.held)
                    found.bytes = known->second.second;
                else
                {
                    bool complete = true;
                    found.bytes = walk_bytes(path, 2, budget, deadline, complete);
                    if (complete) walked[path] = {changed, found.bytes};
                    else
                    {
                        ++uncounted;
                        found.bytes = std::max(found.bytes, by_manifest);
                    }
                }
            }
            found.used = manifest_number(manifest, @"last_used");
            if (!found.used) found.used = changed;
            out.push_back(found);
        }
    }
    return out;
}

/* One pass (above). `when` is for the log: "start" says what it found every time, a checkpoint
 * only when it moved something. */
void enforce_total_cap(const char *when)
{
    @autoreleasepool
    {
        ++total_passes;
        const int lock = open([pipelines_root stringByAppendingPathComponent:@".total.lock"].fileSystemRepresentation,
                              O_RDWR | O_CREAT | O_CLOEXEC, 0644);
        bool locked = false;
        for (int attempt = 0; lock >= 0 && attempt < 50; ++attempt)
        {
            if ((locked = !flock(lock, LOCK_EX | LOCK_NB))) break;
            usleep(100000);
        }
        if (!locked)
        {
            if (lock >= 0) close(lock);
            std::fprintf(stderr, "%s: pipeline cache: another process is counting pipelines/; counted again at the "
                         "next checkpoint\n", log_prefix);
            /* The next checkpoint counts again (not only every 10th), and the start's trash still
             * goes (static, review of 2026-12-15). */
            total_wanted.store(true);
            total_queued.store(false);
            if (!std::strcmp(when, "start")) empty_trash_later(pipelines_root);
            return;
        }
        long budget = kTotalWalkBudget;
        uint64_t uncounted = 0;
        const auto began = std::chrono::steady_clock::now();
        std::vector<OtherFolder> folders = list_folders(budget, up_now() + kTotalWalkSeconds, uncounted);
        uint64_t others = 0, held = 0;
        for (const OtherFolder &folder : folders)
        {
            others += folder.bytes;
            held += folder.held;
        }
        const uint64_t own = own_bytes() + waiting_bytes();
        const uint64_t target = total_cap_bytes > total_margin() ? total_cap_bytes - total_margin() : 0;
        /* Only a session that wants room moves folders: one refused a pipeline for the cap, or one
         * within half the margin of it later on. The start only counts: a game's launcher starts
         * its session before the game holds its folder, and it was free to go (FC 27's processes,
         * above steam_app; review of 2026-12-15). */
        const bool at_start = !std::strcmp(when, "start");
        const bool may_move =
            !at_start && (room_refused.exchange(false) || others + own + total_margin() / 2 > total_cap_bytes);
        std::vector<const OtherFolder *> order;
        for (const OtherFolder &folder : folders)
            if (may_move && !folder.held && !folder.same_game && ![folder.exe isEqualToString:own_exe])
                order.push_back(&folder);
        std::sort(order.begin(), order.end(), [](const OtherFolder *a, const OtherFolder *b) { return a->used < b->used; });
        uint64_t moved = 0, moved_bytes = 0;
        for (const OtherFolder *folder : order)
        {
            if (others + own <= target) break;
            /* That exe's own pruning may be moving its folders this moment (prune_others). */
            const int prune = open([[pipelines_root stringByAppendingPathComponent:folder->exe]
                                       stringByAppendingPathComponent:@".prune.lock"].fileSystemRepresentation,
                                   O_RDWR | O_CREAT | O_CLOEXEC, 0644);
            if (prune < 0) continue;
            if (!flock(prune, LOCK_EX | LOCK_NB) && to_trash(pipelines_root, folder->exe, folder->name))
            {
                others -= std::min(others, folder->bytes);
                ++moved;
                moved_bytes += folder->bytes;
            }
            close(prune);
        }
        evicted_folders.fetch_add(moved);
        evicted_bytes.fetch_add(moved_bytes);
        others_bytes.store(others);
        total_counted.store(true);
        const bool stuck = others + own >= total_cap_bytes;
        total_wanted.store(stuck);
        if (!std::strcmp(when, "start") || moved)
            std::fprintf(stderr, "%s: pipeline cache: at %s, pipelines/ holds %.1f MB in %zu folders and this game's "
                         "%.1f MB, of a %llu MB cap over all games (%llu folders held by running processes%s); %llu "
                         "folders of other games to the trash (%.1f MB); counted in %.2f s\n", log_prefix, when,
                         others / 1e6, folders.size() - static_cast<size_t>(moved), own / 1e6,
                         static_cast<unsigned long long>(total_cap_bytes >> 20), static_cast<unsigned long long>(held),
                         uncounted ? [NSString stringWithFormat:@", %llu counted in part", static_cast<unsigned long long>(
                                                                    uncounted)].UTF8String : "",
                         static_cast<unsigned long long>(moved), moved_bytes / 1e6, seconds_since(began));
        /* Said by a pass that could move folders and did not find enough: a start only counted
         * (harness case 1, 2026-12-15: a start over the cap said nothing could go). */
        if (stuck && may_move && !total_stuck_said.exchange(true))
            std::fprintf(stderr, "%s: pipeline cache: pipelines/ holds %.1f MB of a %llu MB cap over all games and "
                         "nothing more can go (in use by another process, or this game's own); what is kept is still "
                         "found, new pipelines are not kept\n", log_prefix, (others + own) / 1e6,
                         static_cast<unsigned long long>(total_cap_bytes >> 20));
        flock(lock, LOCK_UN);
        close(lock);
        total_queued.store(false);
        /* The folders just moved go too, and what an earlier process left in the trash. */
        if (moved || !std::strcmp(when, "start")) empty_trash_later(pipelines_root);
    }
}

/* A pass on total_queue, unless one is waiting there already. */
void total_pass_later(const char *when)
{
    if (!total_queue || total_queued.exchange(true)) return;
    dispatch_async(total_queue, ^{ enforce_total_cap(when); });
}

/* Whether a file a writer leaves while it writes is a leftover: archive-<pid>-<n>.bin.part,
 * <key>-<pid>-<n>.bin.part, batch-<pid>-<start>-<n>.bin.part (and .keys.part) and
 * manifest.json.tmp-<pid> name their process, and are left while
 * it lives (another process of the same exe can be writing in the same folder); Metal's
 * <UUID>.metallib names none, and is a leftover once it is 10 minutes old. */
bool leftover(NSString *path)
{
    NSString *file = path.lastPathComponent;
    NSArray<NSString *> *parts = [file componentsSeparatedByString:@"-"];
    pid_t writer = 0;
    if ([file hasSuffix:@".part"] && (parts.count == 3 || ([file hasPrefix:@"batch-"] && parts.count == 4)))
        writer = static_cast<pid_t>(parts[1].intValue);
    else if ([file hasPrefix:@"manifest.json.tmp-"] && parts.count == 2) writer = static_cast<pid_t>(parts[1].intValue);
    else if ([file hasSuffix:@".metallib"])
    {
        struct stat info;
        return !stat(path.fileSystemRepresentation, &info) && info.st_mtime < time(nullptr) - 600;
    }
    else if (![file hasSuffix:@".part"]) return false;
    if (writer <= 0 || writer == getpid()) return true;
    return kill(writer, 0) && errno != EPERM;
}

/* Whether the process a name like <x>-<pid>-<n>.<ext> names is gone, or is this one. */
bool writer_gone(const char *name)
{
    const char *dash = std::strchr(name, '-');
    const pid_t writer = dash ? static_cast<pid_t>(std::atoi(dash + 1)) : 0;
    if (writer <= 0 || writer == getpid()) return true;
    return kill(writer, 0) && errno != EPERM;
}

bool ends_with(const std::string &text, const char *end)
{
    const size_t length = std::strlen(end);
    return text.size() >= length && !text.compare(text.size() - length, length, end);
}

/* The keys a batch's .keys lists, and how many pipelines it says the batch holds. */
bool read_keys(const std::string &path, std::vector<std::string> &keys, uint64_t &pipelines)
{
    std::FILE *file = std::fopen(path.c_str(), "r");
    if (!file) return false;
    char line[256];
    pipelines = 0;
    while (std::fgets(line, sizeof(line), file))
    {
        size_t length = std::strlen(line);
        while (length && (line[length - 1] == '\n' || line[length - 1] == '\r')) line[--length] = 0;
        unsigned long long count = 0;
        if (line[0] == '#')
        {
            if (std::sscanf(line, "# %llu", &count) == 1) pipelines = count;
            continue;
        }
        if (length == 32 && std::strspn(line, "0123456789abcdef") == 32) keys.emplace_back(line, 32);
    }
    std::fclose(file);
    if (!pipelines) pipelines = keys.size();
    return !keys.empty();
}

/* What a start finds in classic/. */
struct ClassicFound
{
    uint64_t bytes = 0, files = 0, batches = 0, pipelines = 0, removed = 0;
};

/* Files classic/ in the index and counts it from what is on disk, with readdir and fstatat:
 * NSDirectoryEnumerator took 1.06-1.88 s over 19,514 files where these took 0.04-0.07 s
 * (probe B, 2026-12-15), and this runs inside D3DMetal's first device call. With remove,
 * leftovers go too: .part files and Metal's .metallib (leftover()), and a batch's .bin or
 * .keys left without the other by a process that is gone. */
void walk_classic(bool remove, ClassicFound &found)
{
    const std::string base = classic_directory.fileSystemRepresentation;
    DIR *top = opendir(base.c_str());
    if (!top) return;
    std::vector<std::string> subfolders;
    while (struct dirent *entry = readdir(top))
        if (entry->d_name[0] != '.' && entry->d_type == DT_DIR) subfolders.emplace_back(entry->d_name);
    closedir(top);
    std::lock_guard<std::mutex> lock(classic_mutex);
    for (const std::string &sub : subfolders)
    {
        const std::string folder = base + "/" + sub;
        DIR *inner = opendir(folder.c_str());
        if (!inner) continue;
        std::vector<std::string> names;
        while (struct dirent *entry = readdir(inner))
            if (entry->d_name[0] != '.') names.emplace_back(entry->d_name);
        std::sort(names.begin(), names.end());
        auto has = [&names](const std::string &name) { return std::binary_search(names.begin(), names.end(), name); };
        const int fd = dirfd(inner);
        for (const std::string &name : names)
        {
            const std::string path = folder + "/" + name;
            const bool batch = !name.compare(0, 6, "batch-");
            if (ends_with(name, ".bin"))
            {
                struct stat info;
                if (fstatat(fd, name.c_str(), &info, AT_SYMLINK_NOFOLLOW) || !S_ISREG(info.st_mode)) continue;
                if (batch)
                {
                    std::vector<std::string> keys;
                    uint64_t pipelines = 0;
                    const std::string list = name.substr(0, name.size() - 4) + ".keys";
                    if (!has(list) || !read_keys(folder + "/" + list, keys, pipelines))
                    {
                        if (remove && writer_gone(name.c_str()) && !unlink(path.c_str())) ++found.removed;
                        continue;
                    }
                    for (const std::string &key : keys) index_file(key, path);
                    found.pipelines += pipelines;
                    ++found.batches;
                }
                else
                {
                    if (name.size() < 33) continue;
                    index_file(name.substr(0, 32), path);
                    ++found.pipelines;
                }
                found.bytes += static_cast<uint64_t>(info.st_size);
                ++found.files;
            }
            else if (batch && ends_with(name, ".keys"))
            {
                if (remove && !has(name.substr(0, name.size() - 5) + ".bin") && writer_gone(name.c_str()) &&
                    !unlink(path.c_str()))
                    ++found.removed;
            }
            else if (remove && (ends_with(name, ".part") || ends_with(name, ".metallib")))
            {
                @autoreleasepool
                {
                    if (leftover(@(path.c_str())) && [[NSFileManager defaultManager] removeItemAtPath:@(path.c_str())
                                                                                                 error:nil])
                        ++found.removed;
                }
            }
        }
        closedir(inner);
    }
}

/* The batches' timer: every second, the pool's idle batches go to be written. */
void start_batch_timer()
{
    dispatch_queue_t queue = dispatch_queue_create("pipeline cache batches", dispatch_queue_attr_make_with_qos_class(
                                                       DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    batch_timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_timer(batch_timer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), NSEC_PER_SEC,
                              NSEC_PER_SEC / 4);
    dispatch_source_set_event_handler(batch_timer, ^{ flush_batches(kBatchIdle); });
    dispatch_resume(batch_timer);
}

/* The session's counts in one line: at the end, and "so far" at each checkpoint. */
void say_summary(const char *when)
{
    const uint64_t made = once_made.load();
    std::fprintf(stderr, "%s: pipeline cache: %sclassic %llu made with archives, %llu compiled (%llu of them kept, "
                 "%llu not for a backlog), %llu not keyed, %llu made slowly with archives and kept again%s, %llu made again as "
                 "asked after the archives failed; %llu compiled once (%llu made from their batch in under "
                 "%.0f ms; add %.1f ms, make %.2f ms each%s), %llu batches written, %llu pipelines in batches not "
                 "written yet, %llu the old way for want of a batch, %d waiting the old way, %llu adds, %llu makes from "
                 "a batch and %llu batch writes failed; %llu archives opened, "
                 "at most %llu for one pipeline; Metal 4 %llu compiled through this cache, %llu of them in under 2 ms, "
                 "%llu archives written; %.1f MB kept of a %llu MB cap, %llu not kept over it; all games' folders "
                 "%s of a %llu MB cap, %llu folders of other games to the trash (%.1f MB), %llu not kept over it; %llu "
                 "gpuarchiver folders removed\n",
                 log_prefix, when, static_cast<unsigned long long>(classic_hits.load()),
                 static_cast<unsigned long long>(classic_misses.load()),
                 static_cast<unsigned long long>(classic_kept.load()),
                 static_cast<unsigned long long>(capture_dropped.load()),
                 static_cast<unsigned long long>(classic_unkeyed.load()),
                 static_cast<unsigned long long>(classic_variants.load()), variants_off.load() ? " (off after the check)" : "",
                 static_cast<unsigned long long>(classic_retried.load()), static_cast<unsigned long long>(made),
                 static_cast<unsigned long long>(once_quick.load()), kQuickCreate * 1e3,
                 made ? once_add_ns.load() / 1e6 / made : 0.0, made ? once_create_ns.load() / 1e6 / made : 0.0,
                 !compile_once ? "; off" : once_off.load() ? "; off after the check" : "",
                 static_cast<unsigned long long>(batches_written.load()),
                 static_cast<unsigned long long>(batch_pending.load()),
                 static_cast<unsigned long long>(once_no_batch.load()), capture_backlog.load(),
                 static_cast<unsigned long long>(once_add_failed.load()),
                 static_cast<unsigned long long>(once_create_failed.load()),
                 static_cast<unsigned long long>(batch_failed.load()),
                 static_cast<unsigned long long>(classic_opened.load()),
                 static_cast<unsigned long long>(classic_most.load()),
                 static_cast<unsigned long long>(mtl4_ours.load()),
                 static_cast<unsigned long long>(mtl4_quick.load()),
                 static_cast<unsigned long long>(mtl4_flushes.load()), kept_bytes() / 1e6,
                 static_cast<unsigned long long>(cap_bytes >> 20),
                 static_cast<unsigned long long>(over_cap.load()),
                 total_counted.load() ? [NSString stringWithFormat:@"%.1f MB", (others_bytes.load() + own_bytes()) / 1e6]
                                            .UTF8String
                                      : "not counted",
                 static_cast<unsigned long long>(total_cap_bytes >> 20),
                 static_cast<unsigned long long>(evicted_folders.load()), evicted_bytes.load() / 1e6,
                 static_cast<unsigned long long>(over_total.load()),
                 static_cast<unsigned long long>(swept.load()));
}

/* Every kCheckpointEvery seconds, on a utility queue of its own: a sweep, which until then
 * ran only when more archives were let go (in PBZ's second session on 2026-12-15 the
 * writes stopped for minutes while Metal compiled, no sweep ran, and 4,210 folders were
 * left), and, when a count moved since, the manifest and a "so far" line. So a session
 * that is killed loses what waits to be written and the last checkpoint's counts at
 * most; a start counts what is on disk, not the manifest. */
constexpr double kCheckpointEvery = 30;
dispatch_source_t checkpoint_timer;
uint64_t checkpoint_seen = ~0ull;         /* on the timer's queue only */

void checkpoint()
{
    sweep();
    /* The cap over all games: when a pipeline was refused for it, when this session comes within
     * half the margin of it, and every 10th checkpoint (about 5 minutes) to see another running
     * game grow. Counting reads a manifest a folder for most folders; it runs on total_queue. */
    static uint32_t checkpoints;   /* on the timer's queue only */
    if (writer_on && (total_wanted.load() ||
                      others_bytes.load() + own_bytes() + waiting_bytes() + total_margin() / 2 > total_cap_bytes ||
                      ++checkpoints % 10 == 0))
        total_pass_later("a checkpoint");
    const uint64_t seen = classic_kept.load() + capture_dropped.load() + mtl4_flushes.load() + classic_failed.load() +
                          batch_failed.load() + classic_misses.load() + classic_hits.load();
    if (seen == checkpoint_seen) return;
    checkpoint_seen = seen;
    write_manifest();
    say_summary("so far: ");
}

void start_checkpoints()
{
    dispatch_queue_t queue = dispatch_queue_create("pipeline cache checkpoint", dispatch_queue_attr_make_with_qos_class(
                                                       DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    checkpoint_timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_timer(checkpoint_timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kCheckpointEvery * NSEC_PER_SEC)),
                              (uint64_t)(kCheckpointEvery * NSEC_PER_SEC), (uint64_t)(5 * NSEC_PER_SEC));
    dispatch_source_set_event_handler(checkpoint_timer, ^{ checkpoint(); });
    dispatch_resume(checkpoint_timer);
}

} // namespace

/* The Rosetta plugin runs the same cache inside the game; it names itself, its
 * variables and its folder before starting. */
extern "C" void pbz_pipeline_cache_configure(const char *prefix, const char *off, const char *cap, const char *root)
{
    log_prefix = prefix;
    off_variable = off;
    cap_variable = cap;
    cache_root = root;
}

/* The D3DMetal image whose call starts the cache (its mach header and path), for the
 * folder's key; without it the first loaded image with /D3DMetal in its path is used. */
extern "C" void pbz_pipeline_cache_identify(const void *d3dmetal, const char *path)
{
    d3dmetal_header = static_cast<const struct mach_header *>(d3dmetal);
    d3dmetal_path = path ? path : "";
}

extern "C" void pbz_pipeline_cache_start(const char *game)
{
    @autoreleasepool
    {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        if (!device) return;
        Class device_class = object_getClass(device);
        Class compiler_class = nil;

        /* Everything the hooks read is set up first; the hooks go in last. */
        if (@available(macOS 26.0, *))
        {
            const char *setting = std::getenv(off_variable);
            cache_on = !(setting && !std::strcmp(setting, "0"));
            /* Classic-only unless the full mode is asked for, on every D3DMetal build (the header). */
            const std::string only = std::string(off_variable) + "_CLASSIC_ONLY";
            const std::string full = std::string(off_variable) + "_FULL";
            const char *only_setting = std::getenv(only.c_str()), *full_setting = std::getenv(full.c_str());
            const bool only_asked = only_setting && !std::strcmp(only_setting, "1");
            const bool full_asked = (full_setting && !std::strcmp(full_setting, "1")) ||
                                    (only_setting && !std::strcmp(only_setting, "0"));
            classic_only = only_asked || !full_asked;
            /* In classic-only mode not even a probe: Metal 4's compilers stay as D3DMetal makes them. */
            if (!classic_only)
            {
                MTL4CompilerDescriptor *probe_descriptor = [[MTL4CompilerDescriptor alloc] init];
                id<MTL4Compiler> probe = [device newCompilerWithDescriptor:probe_descriptor error:nil];
                [probe_descriptor release];
                if (!probe)
                {
                    std::fprintf(stderr, "%s: pipeline cache: no Metal 4 compiler\n", log_prefix);
                    cache_on = false;
                }
                else
                {
                    compiler_class = object_getClass(probe);
                    [probe release];
                }
            }

            if (cache_on)
            {
                identify_images();
                const std::string any = std::string(off_variable) + "_WRITE_ANY";
                const char *write_any = std::getenv(any.c_str());
                writer_on = known_d3dmetal() || (write_any && !std::strcmp(write_any, "1"));
                if (!known_d3dmetal())
                    std::fprintf(stderr, "%s: pipeline cache: D3DMetal %s is not a version this cache knows; %s%s%s\n",
                                 log_prefix, d3dmetal_uuid.empty() ? "(no LC_UUID)" : d3dmetal_uuid.c_str(),
                                 writer_on ? "writing anyway, as " : "lookups only", writer_on ? any.c_str() : "",
                                 writer_on ? "=1" : "");

                char base[PATH_MAX] = {0};
                if (cache_root[0] == '/')
                    std::snprintf(base, sizeof(base), "%s", cache_root);
                else
                {
                    confstr(_CS_DARWIN_USER_CACHE_DIR, base, sizeof(base));
                    strlcat(base, "/", sizeof(base));
                    strlcat(base, cache_root, sizeof(base));
                }
                NSString *root = [NSString stringWithUTF8String:base];
                NSString *pipelines = [root stringByAppendingPathComponent:@"pipelines"];
                manifest_gpu = [device.name copy];
                manifest_game = [[NSString alloc] initWithUTF8String:game && *game ? game : "unknown"];
                NSString *name = sanitized(manifest_game);
                NSString *key = [NSString stringWithFormat:@"%@-macos%@-d3dm%s%s", sanitized(device.name), os_version(),
                                          short_uuid(d3dmetal_uuid).c_str(), short_uuid(converter_uuid).c_str()];
                cache_directory = [[[pipelines stringByAppendingPathComponent:name] stringByAppendingPathComponent:key]
                                      retain];
                NSFileManager *files = [NSFileManager defaultManager];
                if (writer_on)
                {
                    /* The folder's key has the macOS version, as D3DMetal's has, but the GPU
                     * compiler that made the code can change with the build alone (a beta):
                     * a folder written on another build starts over. */
                    NSString *built = manifest_text(manifest_of(cache_directory), @"macos_build");
                    if (built.length && os_build().length && ![built isEqualToString:os_build()])
                    {
                        std::fprintf(stderr, "%s: pipeline cache: %s was written on macOS build %s, this is %s; "
                                     "it starts over\n", log_prefix, key.UTF8String, built.UTF8String,
                                     os_build().UTF8String);
                        to_trash(pipelines, name, key);
                    }
                    if (!hold_in_use(cache_directory, true))
                        std::fprintf(stderr, "%s: pipeline cache: no lock on %s/.inuse\n", log_prefix,
                                     cache_directory.UTF8String);
                    /* Spotlight indexed the thousands of archives a first PBZ run writes,
                     * mds_stores at 87% of a core beside the game. */
                    [files createFileAtPath:[root stringByAppendingPathComponent:@".metadata_never_index"] contents:nil
                                 attributes:nil];
                    manifest_created = manifest_number(manifest_of(cache_directory), @"created");
                    /* Without this a folder's first session wrote "created" as the time of each write. */
                    if (!manifest_created) manifest_created = wall_now();
                    session_started = wall_now();
                    prune_others(pipelines, name, key);
                    /* Removes Metal 4 archives: not in classic-only mode, which leaves them as they are. */
                    if (!classic_only) prune_sessions();
                    /* Metal writes an archive through a <UUID>.metallib beside it; a process
                     * killed while writing leaves that, empty, and this code's .part. Here the
                     * folder's own files; classic/'s are walk_classic's. */
                    for (NSString *file in [files contentsOfDirectoryAtPath:cache_directory error:nil])
                    {
                        NSString *path = [cache_directory stringByAppendingPathComponent:file];
                        if (leftover(path)) [files removeItemAtPath:path error:nil];
                    }
                }
                else
                    hold_in_use(cache_directory, false);

                NSMutableArray *archives = [NSMutableArray array];
                uint64_t bytes = 0, left_files = 0;
                for (NSString *file in [files contentsOfDirectoryAtPath:cache_directory error:nil])
                {
                    if (![file hasPrefix:@"archive-"] || ![file hasSuffix:@".bin"]) continue;
                    NSString *path = [cache_directory stringByAppendingPathComponent:file];
                    /* Classic-only: not opened, only counted for the manifest and the log. They
                     * are not in the cap: nothing in this mode lowers them, so counted they could
                     * keep every classic pipeline out until the folder changes. */
                    if (classic_only)
                    {
                        bytes += size_of(path);
                        ++left_files;
                        continue;
                    }
                    NSError *error = nil;
                    id<MTL4Archive> archive = [device newArchiveWithURL:[NSURL fileURLWithPath:path] error:&error];
                    if (!archive)
                    {
                        std::fprintf(stderr, "%s: pipeline cache: %s does not load (%s)\n", log_prefix,
                                     file.UTF8String, error.localizedDescription.UTF8String ?: "unknown");
                        continue;
                    }
                    [archives addObject:archive];
                    [archive release];
                    bytes += size_of(path);
                }
                lookup_archives = [archives copy];

                classic_directory = [[cache_directory stringByAppendingPathComponent:@"classic"] retain];
                ClassicFound found;
                const auto walked = std::chrono::steady_clock::now();
                walk_classic(writer_on, found);
                const double walk_took = seconds_since(walked);
                classic_kept_bytes = found.bytes;
                classic_pipelines_at_start = found.pipelines;
                archive_kept_bytes = classic_only ? 0 : bytes;
                left_archive_bytes = classic_only ? bytes : 0;
                const char *once = std::getenv((std::string(off_variable) + "_COMPILE_ONCE").c_str());
                compile_once = !(once && !std::strcmp(once, "0"));
                const char *batch = std::getenv((std::string(off_variable) + "_BATCH").c_str());
                if (batch && std::atoi(batch) >= 1 && std::atoi(batch) <= 64)
                    batch_size = static_cast<uint32_t>(std::atoi(batch));
                const char *cap = std::getenv(cap_variable);
                if (cap && std::atoll(cap) > 0) cap_bytes = static_cast<uint64_t>(std::atoll(cap)) << 20;
                /* The cap over all games; the smaller of the two caps rules this folder. */
                const char *total = std::getenv((std::string(off_variable) + "_TOTAL_MAX_MB").c_str());
                if (total && std::atoll(total) > 0) total_cap_bytes = static_cast<uint64_t>(std::atoll(total)) << 20;
                const char *every = std::getenv((std::string(off_variable) + "_FLUSH_EVERY").c_str());
                if (every && std::atoll(every) > 0)
                {
                    flush_every = static_cast<uint64_t>(std::atoll(every));
                    flush_why = std::to_string(flush_every) + " pipelines";
                }
                write_at = flush_every;
                /* Metal 4 writes only: none in classic-only mode, which has no queue for them. */
                if (!classic_only)
                    write_queue = dispatch_queue_create("pipeline cache write", dispatch_queue_attr_make_with_qos_class(
                                                            DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
                cache_device = [device retain];
                capture_queues[0] = dispatch_queue_create("pipeline cache capture 1", dispatch_queue_attr_make_with_qos_class(
                                                              DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
                capture_queues[1] = dispatch_queue_create("pipeline cache capture 2", dispatch_queue_attr_make_with_qos_class(
                                                              DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
                batch_queues[0] = dispatch_queue_create("pipeline cache batch write 1", dispatch_queue_attr_make_with_qos_class(
                                                            DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
                batch_queues[1] = dispatch_queue_create("pipeline cache batch write 2", dispatch_queue_attr_make_with_qos_class(
                                                            DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
                capture_group = dispatch_group_create();
                if (writer_on)
                {
                    NSDictionary *last = manifest_of(cache_directory);
                    if ([manifest_text(last, @"ended") isEqualToString:@"running"])
                        std::fprintf(stderr, "%s: pipeline cache: the last session (pid %.0f) did not reach its end "
                                     "(killed, or its end never ran); its manifest is from %.0f s after it started\n",
                                     log_prefix, manifest_number(last, @"pid"),
                                     manifest_number(last, @"last_used") - manifest_number(last, @"started"));
                    write_manifest();
                    sweep();
                    start_checkpoints();
                    if (compile_once) start_batch_timer();
                }
                if (classic_only)
                    std::fprintf(stderr, "%s: pipeline cache: classic only (Metal 4 archives disabled), %s%s%s; "
                                 "%llu Metal 4 archives (%.1f MB) in the folder are left as they are, not loaded\n",
                                 log_prefix, only_asked ? "as " : "the default (", only_asked ? only.c_str() : full.c_str(),
                                 only_asked ? "=1" : "=1 for the full mode)", static_cast<unsigned long long>(left_files),
                                 bytes / 1e6);
                else
                    std::fprintf(stderr, "%s: pipeline cache: full mode (Metal 4 archives too), as %s\n", log_prefix,
                                 full_setting && !std::strcmp(full_setting, "1") ? (full + "=1").c_str()
                                                                                  : (only + "=0").c_str());
                std::fprintf(stderr, "%s: pipeline cache: %lu Metal 4 archives (%.1f MB) and %llu "
                             "classic pipelines in %zu keys (%.1f MB) in %s; D3DMetal %s, IR converter %s\n", log_prefix,
                             static_cast<unsigned long>(lookup_archives.count), classic_only ? 0.0 : bytes / 1e6,
                             static_cast<unsigned long long>(found.pipelines), classic_index.size(), found.bytes / 1e6,
                             cache_directory.UTF8String, d3dmetal_uuid.empty() ? "unknown" : d3dmetal_uuid.c_str(),
                             converter_uuid.empty() ? "not found" : converter_uuid.c_str());
                std::fprintf(stderr, "%s: pipeline cache: classic/ has %llu files, %llu of them batches; %llu leftovers "
                             "removed; walked in %.2f s; %s\n", log_prefix, static_cast<unsigned long long>(found.files),
                             static_cast<unsigned long long>(found.batches), static_cast<unsigned long long>(found.removed),
                             walk_took,
                             !writer_on      ? "lookups only"
                             : compile_once  ? [NSString stringWithFormat:@"a miss is compiled once, %u to a batch",
                                                                         batch_size].UTF8String
                                             : "a miss is kept the old way, as _COMPILE_ONCE=0");
                /* The trash is emptied after the first count over all games, which may add to it. */
                if (writer_on)
                {
                    pipelines_root = [pipelines retain];
                    own_exe = [name retain];
                    own_key = [key retain];
                    total_queue = dispatch_queue_create("pipeline cache all games", dispatch_queue_attr_make_with_qos_class(
                                                            DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
                    total_pass_later("start");
                }
            }
        }

        replace(device_class, "newRenderPipelineStateWithDescriptor:options:reflection:error:",
                                  reinterpret_cast<IMP>(hook_render), &original_render);
        replace(device_class, "newRenderPipelineStateWithDescriptor:error:",
                                        reinterpret_cast<IMP>(hook_render_error), &original_render_error);
        replace(device_class, "newComputePipelineStateWithDescriptor:options:reflection:error:",
                                   reinterpret_cast<IMP>(hook_compute), &original_compute);
        replace(device_class, "newComputePipelineStateWithFunction:error:",
                                            reinterpret_cast<IMP>(hook_compute_function), &original_compute_function);
        replace(device_class, "newRenderPipelineStateWithMeshDescriptor:options:reflection:error:",
                                reinterpret_cast<IMP>(hook_mesh), &original_mesh);
        if (@available(macOS 26.0, *))
        {
            /* No compiler class in classic-only mode (no probe), so none of the three goes in. */
            if (compiler_class && !classic_only)
            {
                replace(compiler_class, "newRenderPipelineStateWithDescriptor:compilerTaskOptions:error:",
                                               reinterpret_cast<IMP>(hook_mtl4_render), &original_mtl4_render);
                replace(compiler_class, "newComputePipelineStateWithDescriptor:compilerTaskOptions:error:",
                                                reinterpret_cast<IMP>(hook_mtl4_compute), &original_mtl4_compute);
            }
            /* A compiler made before the compile hooks were in would go through them with
             * its serializer all the same, so the compiler hook goes in after them. */
            if (cache_on && !classic_only && original_mtl4_render && original_mtl4_compute)
                replace(device_class, "newCompilerWithDescriptor:error:",
                                                reinterpret_cast<IMP>(hook_new_compiler), &original_new_compiler);
            if (cache_on)
            {
                replace(device_class, "newLibraryWithData:error:",
                                                reinterpret_cast<IMP>(hook_library_data), &original_library_data);
                replace(device_class, "newLibraryWithFile:error:",
                                                reinterpret_cast<IMP>(hook_library_file), &original_library_file);
            }
        }
        [device release];
    }
}

constexpr double kSweepAtEnd = 0.1;

/* Writes what was captured since the last archive, and says what Metal was asked for.
 *
 * Everything has until `seconds` after the call; the Metal 4 write, before the manifest and
 * the summary, until kWriteWaitAtEnd at most. The pool's batches go to be written first, so
 * they are written while the Metal 4 write runs. A Metal 4 write still going after the summary
 * gets the rest of kWriteWaitAtEnd, and the manifest is written again when it ends. Until
 * 2026-12-15 the Metal 4 write came first with up to kWriteWaitAtEnd to itself: in a harness
 * that ends as Wine does (SIGKILL 31/64 s after exit()) in the full mode, the process was
 * killed in that wait, with no summary, the manifest of a running session and 88 of 600 classic
 * pipelines left in batches (review). The worker passes 120 s, so its end is as before; the
 * Rosetta plugin passes 0.1 s. */
extern "C" void pbz_pipeline_cache_finish_within(const char *why, double seconds)
{
    const dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC));
    const dispatch_time_t metal4_deadline =
        dispatch_time(DISPATCH_TIME_NOW, (int64_t)(std::min(seconds, kWriteWaitAtEnd) * NSEC_PER_SEC));
    const dispatch_time_t metal4_last = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kWriteWaitAtEnd * NSEC_PER_SEC));
    if (cache_on && capture_group)
        /* A batch takes tens of milliseconds (it only serializes), so most fit in the wait.
         * One a thread still adds to is left. */
        flush_batches(0);
    /* On write_queue, after any write still going, so the end never takes the write lock on
     * the thread that ends the game. */
    dispatch_semaphore_t metal4 = nullptr;
    bool metal4_done = true;
    if (@available(macOS 26.0, *))
        if (cache_on && writer_on && !classic_only && write_queue)
        {
            const std::string reason(why ? why : "the end");
            metal4 = dispatch_semaphore_create(0);
            dispatch_async(write_queue, ^{
                flush_serializers(reason.c_str(), 1, kGateWaitAtEnd);
                dispatch_semaphore_signal(metal4);
            });
            metal4_done = !dispatch_semaphore_wait(metal4, metal4_deadline);
        }
    if (cache_on && capture_group)
    {
        if (dispatch_group_wait(capture_group, deadline))
            std::fprintf(stderr, "%s: pipeline cache: still writing after %.1f s (%llu pipelines in batches, %d the old "
                         "way); they are compiled and kept another time\n", log_prefix, seconds,
                         static_cast<unsigned long long>(batch_pending.load()), capture_backlog.load());
        if (!metal4_done)
            std::fprintf(stderr, "%s: pipeline cache: the end's Metal 4 write is still going; the summary comes "
                         "before it\n", log_prefix);
        /* The manifest and the summary before the sweep, which stops at kSweepAtEnd: the
         * next start sweeps what is left. */
        if (writer_on) write_manifest("cleanly");
        say_summary("");
        if (writer_on) sweep(up_now() + kSweepAtEnd);
    }
    CallTimer::pbz_report_pipeline_calls();
    if (metal4)
    {
        if (!metal4_done)
        {
            metal4_done = !dispatch_semaphore_wait(metal4, metal4_last);
            if (!metal4_done)
                std::fprintf(stderr, "%s: pipeline cache: still writing after %.0f s; the rest is left\n", log_prefix,
                             kWriteWaitAtEnd);
            else if (writer_on)
            {
                write_manifest("cleanly");
                std::fprintf(stderr, "%s: pipeline cache: the end's Metal 4 write ended after the summary; %llu "
                             "archives written\n", log_prefix, static_cast<unsigned long long>(mtl4_flushes.load()));
            }
        }
        /* The block holds its own reference (a block copied by dispatch retains it). */
        dispatch_release(metal4);
    }
}

extern "C" void pbz_pipeline_cache_finish(const char *why)
{
    pbz_pipeline_cache_finish_within(why, 120);
}

/* Whether the cache is on in this process; plain loads, so a signal handler may ask. */
extern "C" bool pbz_pipeline_cache_running()
{
    return cache_on && capture_group;
}

/* For an end that skips atexit: Wine's abort_process is _exit, which TerminateProcess on the
 * process itself reaches (Unreal's forced exit is that call). No wait and no sweep; the
 * work runs on another thread and the caller waits for it at most `seconds`, so an _exit
 * from a signal handler that interrupted a lock holder cannot hang on it. */
extern "C" void pbz_pipeline_cache_cut_off(const char *why, double seconds)
{
    if (!cache_on || !capture_group) return;
    const std::string reason(why ? why : "the process ends without its end");
    dispatch_semaphore_t done = dispatch_semaphore_create(0);   /* not released: the block may outlive the wait */
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        std::fprintf(stderr, "%s: pipeline cache: %s; %llu pipelines in batches and %d waiting the old way are "
                     "left\n", log_prefix, reason.c_str(), static_cast<unsigned long long>(batch_pending.load()),
                     capture_backlog.load());
        if (writer_on) write_manifest("cut off");
        say_summary("");
        dispatch_semaphore_signal(done);
    });
    dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)));
}
