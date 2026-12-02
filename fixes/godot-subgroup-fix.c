/*
 * Square tiles of a Godot 4 game's 3D view go black or dark at random, frame to
 * frame, under CrossOver. Godot already knows why and turns the cause off --
 * but only in its macOS build. This makes its Windows build do the same.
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

#define LOGFILE "C:\\godot-subgroup-fix.log"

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
            logf_("attached: the game executable does not import GetProcAddress; nothing changed");
    }
    return TRUE;
}
