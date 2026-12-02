/*
 * Two things a Godot 4 game's Windows build does under CrossOver that its own
 * engine would not do on a Mac, or on an older Windows, and that come out
 * wrong: one for the picture, one for the sound.
 *
 * ONE, THE PICTURE. Square tiles of the 3D view go black or dark at random,
 * frame to frame. Godot already knows why and turns the cause off -- but only
 * in its macOS build. This makes its Windows build do the same.
 *
 * WHAT GOES WRONG. Godot's Forward+ renderer splits the view into 32x32-pixel
 * cells and, every frame, works out which lights reach each one. The pass that
 * does it (servers/rendering/renderer_rd/shaders/cluster_render.glsl) is a
 * fragment shader, and where the GPU says it can, it merges its writes with
 * subgroup operations: subgroupBroadcastFirst, subgroupBallot, subgroupOr.
 * Godot 4.1.1 guards that block like this:
 *
 *     #ifndef MOLTENVK_USED // Metal will corrupt GPU state otherwise
 *
 * MOLTENVK_USED is defined when Godot is built for macOS or iOS. A Windows
 * build running under CrossOver reaches the same MoltenVK through winevulkan,
 * but nothing defines MOLTENVK_USED for it, so it takes the subgroup path. A
 * cell whose light list comes out empty is drawn with ambient light alone:
 * black where a lamp was all that lit it, darker where there was more.
 *
 * Measured on Buckshot Roulette (Godot 4.1.1, Steam build 16736575), CrossOver
 * 26.3.0.39832, MoltenVK 1.2.10, an M5 Pro, 2026-12-01: the tiles sit on a
 * 32-pixel grid of the game's 960x540 3D view, Godot reports subgroups in
 * STAGE_FRAGMENT with ballot, vote and arithmetic, and Godot's Mobile
 * renderer, which has no cells, draws no tiles.
 *
 * WHAT THIS DOES. Godot decides whether that block compiles from what Vulkan
 * says about subgroups: modules/glslang defines has_GL_KHR_shader_subgroup_*
 * for a stage only when VkPhysicalDeviceSubgroupProperties.supportedStages
 * names it. This takes VK_SHADER_STAGE_FRAGMENT_BIT out of that answer, on an
 * Apple GPU only, and leaves every other stage, operation and property as
 * MoltenVK gave them. The cluster shader then compiles exactly as it does in
 * Godot's own macOS build. Compute shaders keep their subgroups. Godot keys its
 * shader cache on the subgroup stages, so a cache made without this is not
 * reused.
 *
 * HOW IT GETS THERE. Godot loads Vulkan with volk: LoadLibrary("vulkan-1.dll")
 * and one GetProcAddress for vkGetInstanceProcAddr, through which everything
 * else is fetched, vkGetPhysicalDeviceProperties2 included. This patches the
 * game executable's own import of GetProcAddress, hands back a
 * vkGetInstanceProcAddr that answers for the two properties functions, and
 * passes every other name through. Nothing in Wine or CrossOver is touched.
 *
 * TWO, THE SOUND. Everything the game plays crackles, a steady static under
 * the music. Godot's own mix is clean: captured from inside the game with an
 * AudioEffectCapture on the master bus it carries no gaps at all. What reaches
 * the speakers has a stretch of silence every 512 frames, 32 frames long at
 * 48 kHz and about 71 at 44.1 kHz -- 512 less the 480 or 441 frames of one
 * 10 ms period.
 *
 * On Windows 10 and later Godot 4.1's WASAPI driver opens the output with
 * IAudioClient3 at the engine's 10 ms period, and then takes that one period
 * as the size of its buffer: it never writes more than buffer_frames minus
 * the padding, so it never keeps more than one period queued. Windows pulls a
 * period at a time and that is enough. CoreAudio, under Wine, pulls 512 frames
 * at a time, and each pull comes up 32 (or 71) frames short.
 *
 * When IAudioClient3 cannot be had, as on Windows 8, Godot opens the plain
 * IAudioClient, reads the real buffer size from GetBufferSize, and keeps that
 * full. This refuses IID_IAudioClient3 from IMMDevice::Activate, so Godot
 * takes that path by itself, as its own comments describe. Every other
 * interface is activated as before.
 *
 * It gets there through the executable's import of CoCreateInstance: when the
 * game creates the MMDeviceEnumerator, its GetDefaultAudioEndpoint and
 * GetDevice are wrapped, and the IMMDevice they hand out has its Activate
 * wrapped in turn.
 *
 * THE CARRIER. steam_api64.dll is the game's own, imported statically by the
 * executable, so it is loaded before the game's code runs. The original is
 * renamed steam_api64_real.dll and every export is forwarded to it.
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>

#define LOGFILE "C:\\godot-crossover-fix.log"

/* The few Vulkan definitions this needs, so that no SDK is required to build it. */
typedef int VkStructureType;
typedef void *VkInstance;
typedef void *VkPhysicalDevice;
typedef void (*PFN_vkVoidFunction)(void);
typedef PFN_vkVoidFunction (*PFN_vkGetInstanceProcAddr)(VkInstance, const char *);

#define VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_PROPERTIES 50
#define VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SUBGROUP_PROPERTIES   1000094000
#define VK_SHADER_STAGE_FRAGMENT_BIT 0x00000010u
#define APPLE_VENDOR_ID 0x106Bu

typedef struct VkBaseOutStructure {
    VkStructureType sType;
    struct VkBaseOutStructure *pNext;
} VkBaseOutStructure;

/* VkPhysicalDeviceProperties2 begins with these; the rest is not read. */
typedef struct {
    VkStructureType sType;
    void *pNext;
    unsigned int apiVersion;
    unsigned int driverVersion;
    unsigned int vendorID;
    unsigned int deviceID;
} PropertiesHead;

typedef struct {
    VkStructureType sType;
    void *pNext;
    unsigned int subgroupSize;
    unsigned int supportedStages;
    unsigned int supportedOperations;
    unsigned int quadOperationsInAllStages;
} VkPhysicalDeviceSubgroupProperties;

typedef struct {
    VkStructureType sType;
    void *pNext;
    unsigned char deviceUUID[16];
    unsigned char driverUUID[16];
    unsigned char deviceLUID[8];
    unsigned int deviceNodeMask;
    unsigned int deviceLUIDValid;
    unsigned int subgroupSize;
    unsigned int subgroupSupportedStages;
} Vulkan11PropertiesHead;

typedef void (*PFN_vkGetPhysicalDeviceProperties2)(VkPhysicalDevice, void *);
typedef FARPROC (WINAPI *PFN_GetProcAddress)(HMODULE, LPCSTR);

static PFN_GetProcAddress real_GetProcAddress;
static PFN_vkGetInstanceProcAddr real_vkGetInstanceProcAddr;
static PFN_vkGetPhysicalDeviceProperties2 real_props2, real_props2_khr;
static volatile LONG logged_once;

static void logf_(const char *fmt, ...)
{
    char buf[512], line[640];
    va_list ap;
    HANDLE h;
    DWORD wrote;
    int n;

    va_start(ap, fmt);
    n = vsnprintf(buf, sizeof(buf) - 2, fmt, ap);
    va_end(ap);
    if (n < 0) return;
    n = _snprintf(line, sizeof(line) - 2, "%s\r\n", buf);
    if (n < 0) return;
    h = CreateFileA(LOGFILE, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE,
                    NULL, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    if (h == INVALID_HANDLE_VALUE) return;
    SetFilePointer(h, 0, NULL, FILE_END);
    WriteFile(h, line, (DWORD)n, &wrote, NULL);
    CloseHandle(h);
}

/* ---- One: the picture ---------------------------------------------------- */

/* Take the fragment stage out of every subgroup answer in the chain. */
static void hide_fragment_subgroups(void *props)
{
    PropertiesHead *head = (PropertiesHead *)props;
    VkBaseOutStructure *s;

    if (!head || head->vendorID != APPLE_VENDOR_ID) return;
    for (s = (VkBaseOutStructure *)head->pNext; s; s = s->pNext)
    {
        unsigned int *stages = NULL;
        if (s->sType == VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SUBGROUP_PROPERTIES)
            stages = &((VkPhysicalDeviceSubgroupProperties *)s)->supportedStages;
        else if (s->sType == VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_PROPERTIES)
            stages = &((Vulkan11PropertiesHead *)s)->subgroupSupportedStages;
        if (!stages || !(*stages & VK_SHADER_STAGE_FRAGMENT_BIT)) continue;
        if (InterlockedExchange(&logged_once, 1) == 0)
            logf_("subgroup stages 0x%x -> 0x%x (fragment hidden, Apple GPU 0x%04x)",
                  *stages, *stages & ~VK_SHADER_STAGE_FRAGMENT_BIT, head->deviceID);
        *stages &= ~VK_SHADER_STAGE_FRAGMENT_BIT;
    }
}

static void hook_props2(VkPhysicalDevice dev, void *props)
{
    real_props2(dev, props);
    hide_fragment_subgroups(props);
}

static void hook_props2_khr(VkPhysicalDevice dev, void *props)
{
    real_props2_khr(dev, props);
    hide_fragment_subgroups(props);
}

static PFN_vkVoidFunction hook_vkGetInstanceProcAddr(VkInstance inst, const char *name)
{
    PFN_vkVoidFunction fn = real_vkGetInstanceProcAddr(inst, name);
    if (!fn || !name) return fn;
    if (strcmp(name, "vkGetInstanceProcAddr") == 0)
        return (PFN_vkVoidFunction)hook_vkGetInstanceProcAddr;
    if (strcmp(name, "vkGetPhysicalDeviceProperties2") == 0)
    {
        real_props2 = (PFN_vkGetPhysicalDeviceProperties2)fn;
        return (PFN_vkVoidFunction)hook_props2;
    }
    if (strcmp(name, "vkGetPhysicalDeviceProperties2KHR") == 0)
    {
        real_props2_khr = (PFN_vkGetPhysicalDeviceProperties2)fn;
        return (PFN_vkVoidFunction)hook_props2_khr;
    }
    return fn;
}

static FARPROC WINAPI hook_GetProcAddress(HMODULE mod, LPCSTR name)
{
    FARPROC fn = real_GetProcAddress(mod, name);
    /* An ordinal is a small integer in place of a pointer. */
    if (!fn || ((ULONG_PTR)name >> 16) == 0) return fn;
    if (strcmp(name, "vkGetInstanceProcAddr") == 0)
    {
        if (!real_vkGetInstanceProcAddr)
            logf_("vkGetInstanceProcAddr found; subgroup answers will be filtered");
        real_vkGetInstanceProcAddr = (PFN_vkGetInstanceProcAddr)(void *)fn;
        return (FARPROC)(void *)hook_vkGetInstanceProcAddr;
    }
    return fn;
}

/* ---- Two: the sound ------------------------------------------------------ */

static const GUID CLSID_MMDeviceEnumerator_ =
    {0xBCDE0395, 0xE52F, 0x467C, {0x8E, 0x3D, 0xC4, 0x57, 0x92, 0x91, 0x69, 0x2E}};
static const GUID IID_IAudioClient3_ =
    {0x7ED4EE07, 0x8E67, 0x4CD4, {0x8C, 0x1A, 0x2B, 0x7A, 0x59, 0x87, 0xAD, 0x42}};

/* Slots in the COM vtables, after QueryInterface, AddRef and Release. */
#define ENUM_GET_DEFAULT_AUDIO_ENDPOINT 4
#define ENUM_GET_DEVICE                 5
#define DEVICE_ACTIVATE                 3

typedef HRESULT (WINAPI *PFN_CoCreateInstance)(const GUID *, void *, DWORD, const GUID *, void **);
typedef HRESULT (STDMETHODCALLTYPE *PFN_GetDefaultAudioEndpoint)(void *, int, int, void **);
typedef HRESULT (STDMETHODCALLTYPE *PFN_GetDevice)(void *, const WCHAR *, void **);
typedef HRESULT (STDMETHODCALLTYPE *PFN_Activate)(void *, const GUID *, DWORD, void *, void **);

static PFN_CoCreateInstance real_CoCreateInstance;
static PFN_GetDefaultAudioEndpoint real_GetDefaultAudioEndpoint;
static PFN_GetDevice real_GetDevice;
static PFN_Activate real_Activate;
static volatile LONG refused_ac3;

/* Point one vtable slot at a replacement, once; the original goes to *orig. */
static void patch_slot(void *obj, int slot, void *repl, void **orig)
{
    void **vtbl = *(void ***)obj;
    DWORD old;
    if (vtbl[slot] == repl) return;
    if (*orig && *orig != vtbl[slot]) return; /* another class; leave it */
    if (!VirtualProtect(&vtbl[slot], sizeof(void *), PAGE_READWRITE, &old)) return;
    *orig = vtbl[slot];
    vtbl[slot] = repl;
    VirtualProtect(&vtbl[slot], sizeof(void *), old, &old);
}

static HRESULT STDMETHODCALLTYPE hook_Activate(void *self, const GUID *iid, DWORD ctx,
                                               void *params, void **out)
{
    if (iid && memcmp(iid, &IID_IAudioClient3_, sizeof(GUID)) == 0)
    {
        if (out) *out = NULL;
        if (InterlockedIncrement(&refused_ac3) == 1)
            logf_("IAudioClient3 refused: the game falls back to IAudioClient and a full buffer");
        return E_NOINTERFACE;
    }
    return real_Activate(self, iid, ctx, params, out);
}

static void wrap_device(void *dev)
{
    if (dev) patch_slot(dev, DEVICE_ACTIVATE, (void *)hook_Activate, (void **)&real_Activate);
}

static HRESULT STDMETHODCALLTYPE hook_GetDefaultAudioEndpoint(void *self, int flow, int role, void **dev)
{
    HRESULT hr = real_GetDefaultAudioEndpoint(self, flow, role, dev);
    if (SUCCEEDED(hr) && dev) wrap_device(*dev);
    return hr;
}

static HRESULT STDMETHODCALLTYPE hook_GetDevice(void *self, const WCHAR *id, void **dev)
{
    HRESULT hr = real_GetDevice(self, id, dev);
    if (SUCCEEDED(hr) && dev) wrap_device(*dev);
    return hr;
}

static HRESULT WINAPI hook_CoCreateInstance(const GUID *clsid, void *outer, DWORD ctx,
                                            const GUID *iid, void **out)
{
    HRESULT hr = real_CoCreateInstance(clsid, outer, ctx, iid, out);
    if (SUCCEEDED(hr) && out && *out && clsid &&
        memcmp(clsid, &CLSID_MMDeviceEnumerator_, sizeof(GUID)) == 0)
    {
        patch_slot(*out, ENUM_GET_DEFAULT_AUDIO_ENDPOINT, (void *)hook_GetDefaultAudioEndpoint,
                   (void **)&real_GetDefaultAudioEndpoint);
        patch_slot(*out, ENUM_GET_DEVICE, (void *)hook_GetDevice, (void **)&real_GetDevice);
    }
    return hr;
}

/* ---- Both ---------------------------------------------------------------- */

/* Rewrite one imported function in this process's own import table. */
static void *hook_import(const char *dll, const char *func, void *repl)
{
    HMODULE base = GetModuleHandleA(NULL);
    IMAGE_DOS_HEADER *dos = (IMAGE_DOS_HEADER *)base;
    IMAGE_NT_HEADERS *nt;
    IMAGE_IMPORT_DESCRIPTOR *imp;
    DWORD rva;

    if (!dos || dos->e_magic != IMAGE_DOS_SIGNATURE) return NULL;
    nt = (IMAGE_NT_HEADERS *)((char *)base + dos->e_lfanew);
    rva = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT].VirtualAddress;
    if (!rva) return NULL;

    for (imp = (IMAGE_IMPORT_DESCRIPTOR *)((char *)base + rva); imp->Name; ++imp)
    {
        IMAGE_THUNK_DATA *orig, *iat;
        if (lstrcmpiA((const char *)base + imp->Name, dll) != 0) continue;
        orig = (IMAGE_THUNK_DATA *)((char *)base + (imp->OriginalFirstThunk
                                    ? imp->OriginalFirstThunk : imp->FirstThunk));
        iat  = (IMAGE_THUNK_DATA *)((char *)base + imp->FirstThunk);
        for (; orig->u1.AddressOfData; ++orig, ++iat)
        {
            IMAGE_IMPORT_BY_NAME *n;
            DWORD old;
            void *was;
            if (IMAGE_SNAP_BY_ORDINAL(orig->u1.Ordinal)) continue;
            n = (IMAGE_IMPORT_BY_NAME *)((char *)base + orig->u1.AddressOfData);
            if (lstrcmpiA((const char *)n->Name, func) != 0) continue;
            if (!VirtualProtect(&iat->u1.Function, sizeof(void *), PAGE_READWRITE, &old))
                continue;
            was = (void *)(ULONG_PTR)iat->u1.Function;
            iat->u1.Function = (ULONG_PTR)repl;
            VirtualProtect(&iat->u1.Function, sizeof(void *), old, &old);
            return was;
        }
    }
    return NULL;
}

BOOL WINAPI DllMain(HINSTANCE inst, DWORD reason, void *reserved)
{
    (void)reserved;
    if (reason == DLL_PROCESS_ATTACH)
    {
        DisableThreadLibraryCalls(inst);
        /* Resolve our own way to the real GetProcAddress before the import is
         * changed, so the hook never depends on what it replaced. */
        real_GetProcAddress = (PFN_GetProcAddress)(void *)
            GetProcAddress(GetModuleHandleA("kernel32.dll"), "GetProcAddress");
        if (hook_import("KERNEL32.dll", "GetProcAddress", (void *)hook_GetProcAddress))
            logf_("attached: GetProcAddress hooked in the game executable");
        else
            logf_("attached: the game executable does not import GetProcAddress; picture left alone");
        real_CoCreateInstance = (PFN_CoCreateInstance)(void *)
            GetProcAddress(GetModuleHandleA("ole32.dll"), "CoCreateInstance");
        if (real_CoCreateInstance &&
            hook_import("ole32.dll", "CoCreateInstance", (void *)hook_CoCreateInstance))
            logf_("attached: CoCreateInstance hooked in the game executable");
        else
            logf_("attached: the game executable does not import CoCreateInstance; sound left alone");
    }
    return TRUE;
}
