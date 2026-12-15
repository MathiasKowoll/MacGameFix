/*
 * The worker's pipeline cache (pipeline_cache.mm) for a game that runs D3DMetal in
 * its own process, as a game on the Rosetta side of a runner does.
 *
 * Metal's system cache, a fixed file of about 1.1 GB, fills during Phantom Blade
 * Zero's precompile: on the Preview runner under Rosetta functions2.data stood at
 * 1,110,048,768 bytes and the precompile slowed from about 64% on, every pipeline
 * after that compiled again on every launch.
 *
 * NotProton loads this library into every process of a launch whose row loading it is on
 * (DYLD_INSERT_LIBRARIES): MacGameFix's Pipeline cache plugin's row, NOTPROTON_MGF_PIPELINE_CACHE
 * (fixes/notproton-plugins.json), on every game's page, or a row of the person's own. Nothing
 * happens until D3DMetal itself asks Metal for a device: MTLCreateSystemDefaultDevice
 * and MTLCopyAllDevices are interposed, and the first call made from D3DMetal's image
 * starts the cache, after the call has returned, outside any loader lock. Other
 * processes, and the bridge's worker, which keeps its own cache, are left alone.
 *
 * Archives go to <user cache>/notproton-rosetta/pipelines/<exe>/<GPU>-macos<version>-d3dm<ids>/,
 * a folder for each D3DMetal build and macOS version (pipeline_cache.mm).
 * A game that never has D3DMetal ask for a device (DXVK, wined3d, DXMT) never starts it.
 * NOTPROTON_ROSETTA_PIPELINE_CACHE=0 keeps it off where it is loaded.
 * NOTPROTON_ROSETTA_PIPELINE_CACHE_MAX_MB caps what a folder keeps (10240), and
 * NOTPROTON_ROSETTA_PIPELINE_CACHE_TOTAL_MAX_MB what every folder keeps together (20480).
 * NOTPROTON_ROSETTA_PIPELINE_CACHE_WRITE_ANY=1 writes on a D3DMetal the cache does not
 * know, which otherwise only looks up. NOTPROTON_ROSETTA_PIPELINE_CACHE_TEST_ROOT, an
 * absolute path, puts the whole cache there instead of the user cache, and
 * NOTPROTON_ROSETTA_PIPELINE_CACHE_FLUSH_EVERY writes Metal 4 archives every so many
 * pipelines instead of 2,000: both for a test harness, so that it never touches a game's
 * cache and can write often. The classic calls' cache alone, with Metal 4 untouched, is the
 * mode on every D3DMetal build (pipeline_cache.mm); NOTPROTON_ROSETTA_PIPELINE_CACHE_FULL=1
 * (or _CLASSIC_ONLY=0) asks for the full mode, and _CLASSIC_ONLY=1 still says classic only.
 * Both names are kept in the library as strings: MacGameFix's installers and check-builds.sh
 * find _FULL in it to know it is a build whose default is classic only (until 2026-12-15 the
 * full mode was the default and _CLASSIC_ONLY=1 was passed for 41428).
 * NOTPROTON_ROSETTA_PIPELINE_CACHE_COMPILE_ONCE=0 keeps classic misses the way of before
 * 2026-12-15 (made as asked, then added to an archive of their own, which compiles them
 * again), and NOTPROTON_ROSETTA_PIPELINE_CACHE_BATCH sets how many go to one archive (16).
 *
 * This is MacGameFix's copy and the source of the plugin (ORIGIN.md).
 */
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <objc/runtime.h>
#include <pthread.h>
#include <signal.h>
#include <unistd.h>

extern "C" void pbz_pipeline_cache_configure(const char *prefix, const char *off, const char *cap, const char *root);
extern "C" void pbz_pipeline_cache_identify(const void *d3dmetal, const char *path);
extern "C" void pbz_pipeline_cache_start(const char *game);
extern "C" void pbz_pipeline_cache_finish_within(const char *why, double seconds);
extern "C" void pbz_pipeline_cache_cut_off(const char *why, double seconds);
extern "C" bool pbz_pipeline_cache_running();

namespace {

std::atomic<bool> started, ending;
pid_t started_pid;   /* a child Wine forks inherits started, not this pid */

/* pipeline_cache.mm makes the same names from the off variable, and decides the mode; these are
 * here for MacGameFix's installers and check-builds.sh, which look for them in the library. */
__attribute__((used)) const char kClassicOnly[] = "NOTPROTON_ROSETTA_PIPELINE_CACHE_CLASSIC_ONLY";
__attribute__((used)) const char kFull[] = "NOTPROTON_ROSETTA_PIPELINE_CACHE_FULL";

/* A mark in the Objective-C runtime that a copy of this library started the cache in this
 * process. Two rows loading two copies of the file from different paths would load two images
 * (NotProton loads one path once: its run script, np_feat_dylibs); each would start a cache of
 * its own in the same folder. The runtime's class table is one per process, and registering a
 * name a second time fails. Not seen; static only. */
bool first_copy()
{
    Class mark = objc_allocateClassPair([NSObject class], "MGFRosettaPipelineCacheStarted", 0);
    if (!mark) return false;
    objc_registerClassPair(mark);
    return true;
}

/* wineserver kills a Wine process 31/64 s after exit_process closes its server socket
 * (server/process.c, start_sigkill_timer), before exit() runs this, and every atexit
 * handler shares that time. So the end waits only 0.1 s for pipelines still being written,
 * then writes the manifest and the summary; what is cut off is compiled and kept again next
 * time, and the next start removes its folders and .part files. In the full mode the end's
 * Metal 4 write gets the same 0.1 s before the summary and up to 30 s after it, which a Wine
 * process does not live to see. (Until 2026-12-15 this comment said about a second, the end
 * waited 0.3 s and then swept without a limit, and in the full mode it waited up to 30 s for
 * the Metal 4 write before anything else.) */
void finish_at_exit()
{
    if (ending.exchange(true) || getpid() != started_pid) return;
    pbz_pipeline_cache_finish_within("the game ended", 0.1);
}

/* TerminateProcess on itself ends a Wine process by _exit (abort_process), which runs no
 * atexit handler: a test harness ended so exited 0 with no summary and the manifest of its
 * start (2026-12-15). PBZ's second session that day exited 0 with no summary too; which end
 * it took is not known. Wine's forked children _exit too; the pid tells them apart. The
 * work runs on another thread and this waits for it at most 0.2 s.
 *
 * A thread killed by wineserver (SIGQUIT to every thread, quit_handler) also ends in
 * abort_thread, and the last one in abort_process, inside the signal handler. abort_thread
 * blocks Wine's server signals, SIGQUIT among them, first (dlls/ntdll/unix/thread.c), and
 * NtTerminateProcess on itself calls abort_process with them unblocked. So with SIGQUIT
 * blocked this writes one line with write(2) and nothing else: in a harness that kills
 * threads as Wine does, malloc and dispatch on that path turned more of those ends into a
 * crash (review, 2026-12-15: 47 of 150 clean exits under Rosetta, against 116 without the
 * cache). The next start says the session did not reach its end. */
void interposed_exit(int status)
{
    if (started.load(std::memory_order_acquire) && getpid() == started_pid && pbz_pipeline_cache_running() &&
        !ending.exchange(true))
    {
        sigset_t blocked;
        if (!pthread_sigmask(SIG_BLOCK, nullptr, &blocked) && sigismember(&blocked, SIGQUIT))
        {
            static const char line[] = "notproton-rosetta: pipeline cache: the process ends by _exit with SIGQUIT "
                                       "blocked (killed by wineserver?); no summary\n";
            (void)!write(STDERR_FILENO, line, sizeof(line) - 1);
        }
        else
            pbz_pipeline_cache_cut_off("the process ends by _exit (TerminateProcess on itself?)", 0.2);
    }
    _exit(status);
}

/* Starts the cache the first time D3DMetal asks for a device. */
void start_for(const void *caller)
{
    if (started.load(std::memory_order_acquire)) return;
    Dl_info info;
    if (!dladdr(caller, &info) || !info.dli_fname || !std::strstr(info.dli_fname, "/D3DMetal")) return;
    /* The bridge's worker loads D3DMetal too, and caches with its own copy of this code. */
    const char *main_image = _dyld_get_image_name(0);
    if (main_image && std::strstr(main_image, "pbz-d3dmetal-worker")) return;
    if (started.exchange(true)) return;
    if (!first_copy())
    {
        std::fprintf(stderr, "notproton-rosetta: pipeline cache: another copy of this library started the cache in "
                     "this process; this one stays out\n");
        return;
    }
    started_pid = getpid();
    const char *test_root = std::getenv("NOTPROTON_ROSETTA_PIPELINE_CACHE_TEST_ROOT");
    pbz_pipeline_cache_configure("notproton-rosetta", "NOTPROTON_ROSETTA_PIPELINE_CACHE",
                                 "NOTPROTON_ROSETTA_PIPELINE_CACHE_MAX_MB",
                                 test_root && test_root[0] == '/' ? test_root : "notproton-rosetta");
    /* The folder is keyed on this D3DMetal image's build (its LC_UUID). */
    pbz_pipeline_cache_identify(info.dli_fbase, info.dli_fname);
    /* The mode is pipeline_cache.mm's to decide and to log. */
    std::fprintf(stderr, "notproton-rosetta: pipeline cache: starting for %s\n", getprogname());
    pbz_pipeline_cache_start(getprogname());
    std::atexit(finish_at_exit);
}

id<MTLDevice> interposed_create_device(void)
{
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    start_for(__builtin_return_address(0));
    return device;
}

NSArray<id<MTLDevice>> *interposed_copy_devices(void)
{
    NSArray<id<MTLDevice>> *devices = MTLCopyAllDevices();
    start_for(__builtin_return_address(0));
    return devices;
}

} // namespace

/* dyld's interposing: every other image's calls come here; this image's own go to Metal. */
__attribute__((used, section("__DATA,__interpose"))) static const struct
{
    const void *replacement;
    const void *original;
} interposers[] = {
    {reinterpret_cast<const void *>(interposed_create_device), reinterpret_cast<const void *>(MTLCreateSystemDefaultDevice)},
    {reinterpret_cast<const void *>(interposed_copy_devices), reinterpret_cast<const void *>(MTLCopyAllDevices)},
    {reinterpret_cast<const void *>(interposed_exit), reinterpret_cast<const void *>(_exit)},
};
