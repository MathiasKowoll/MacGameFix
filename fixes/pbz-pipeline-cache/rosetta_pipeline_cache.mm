/*
 * The worker's pipeline cache (pipeline_cache.mm) for a game that runs D3DMetal in
 * its own process, as a game on the Rosetta side of a runner does.
 *
 * Metal's system cache, a fixed file of about 1.1 GB, fills during Phantom Blade
 * Zero's precompile: on the Preview runner under Rosetta functions2.data stood at
 * 1,110,048,768 bytes and the precompile slowed from about 64% on, every pipeline
 * after that compiled again on every launch.
 *
 * NotProton loads this library into every process of a launch whose
 * NOTPROTON_ROSETTA_PIPELINE_CACHE plugin is on (DYLD_INSERT_LIBRARIES). Nothing
 * happens until D3DMetal itself asks Metal for a device: MTLCreateSystemDefaultDevice
 * and MTLCopyAllDevices are interposed, and the first call made from D3DMetal's image
 * starts the cache, after the call has returned, outside any loader lock. Other
 * processes, and the bridge's worker, which keeps its own cache, are left alone.
 *
 * Archives go to <user cache>/notproton-rosetta/pipelines/<exe>/<GPU>-macos<version>-d3dm<ids>/,
 * a folder for each D3DMetal build and macOS version (pipeline_cache.mm).
 * NOTPROTON_ROSETTA_PIPELINE_CACHE_MAX_MB caps what is kept (10240).
 * NOTPROTON_ROSETTA_PIPELINE_CACHE_WRITE_ANY=1 writes on a D3DMetal the cache does not
 * know, which otherwise only looks up. NOTPROTON_ROSETTA_PIPELINE_CACHE_TEST_ROOT, an
 * absolute path, puts the whole cache there instead of the user cache, and
 * NOTPROTON_ROSETTA_PIPELINE_CACHE_FLUSH_EVERY writes Metal 4 archives every so many
 * pipelines instead of 2,000: both for a test harness, so that it never touches a game's
 * cache and can write often. NOTPROTON_ROSETTA_PIPELINE_CACHE_CLASSIC_ONLY=1 keeps the
 * classic calls' cache alone and leaves Metal 4 untouched (pipeline_cache.mm); MacGameFix's
 * installer finds that name in this library to know the library has the mode.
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

extern "C" void pbz_pipeline_cache_configure(const char *prefix, const char *off, const char *cap, const char *root);
extern "C" void pbz_pipeline_cache_identify(const void *d3dmetal, const char *path);
extern "C" void pbz_pipeline_cache_start(const char *game);
extern "C" void pbz_pipeline_cache_finish_within(const char *why, double seconds);

namespace {

std::atomic<bool> started;

/* pipeline_cache.mm makes the same name from the off variable; this one is for the log line
 * and for the installer, which looks for it in the library. */
const char kClassicOnly[] = "NOTPROTON_ROSETTA_PIPELINE_CACHE_CLASSIC_ONLY";

/* wineserver kills a Wine process about a second after it starts to end, so the end
 * waits a little for pipelines still being written; what is cut off is compiled and
 * kept again next time, and the next start removes its folders and .part files. */
void finish_at_exit()
{
    pbz_pipeline_cache_finish_within("the game ended", 0.3);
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
    const char *test_root = std::getenv("NOTPROTON_ROSETTA_PIPELINE_CACHE_TEST_ROOT");
    pbz_pipeline_cache_configure("notproton-rosetta", "NOTPROTON_ROSETTA_PIPELINE_CACHE",
                                 "NOTPROTON_ROSETTA_PIPELINE_CACHE_MAX_MB",
                                 test_root && test_root[0] == '/' ? test_root : "notproton-rosetta");
    /* The folder is keyed on this D3DMetal image's build (its LC_UUID). */
    pbz_pipeline_cache_identify(info.dli_fbase, info.dli_fname);
    const char *only = std::getenv(kClassicOnly);
    const bool classic = only && !std::strcmp(only, "1");
    std::fprintf(stderr, "notproton-rosetta: pipeline cache: starting for %s%s%s%s\n", getprogname(),
                 classic ? " (" : "", classic ? kClassicOnly : "", classic ? "=1)" : "");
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
};
