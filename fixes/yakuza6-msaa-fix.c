/*
 * yakuza6-msaa-fix.c -- Yakuza 6: The Song of Life closes before the title screen.
 *
 * WHERE IT COMES FROM. The game makes some of its render targets with 8x MSAA. Apple GPUs have no
 * 8x: they give 1, 2 and 4 samples. A Direct3D 11 that runs on Metal can refuse such a texture,
 * and the game does not expect CreateTexture2D to fail there, so it closes before the title
 * screen. macprotips found this and made the first fix for it, for DXMT in CrossOver
 * (https://github.com/macprotips/yakuza6-cx-fix, 2026-12-16): the 8x requests are made 4x. This
 * file is MacGameFix's own build of that idea, written for both of its ways in (beside the game,
 * and NotProton's Game fix row).
 *
 * MEASURED, with a test program that imports dinput8 and D3D11CreateDevice as the game does, in
 * a bottle of NotProton's CrossOver Preview 41428 runner (2026-12-17): on DXMT, CreateTexture2D
 * with 8 samples returns E_INVALIDARG and CheckMultisampleQualityLevels answers 0 levels for 8;
 * with this fix the texture is made with 4 samples. On D3DMetal (4.0b4) the 8x texture is made
 * with 4 samples without the fix, and with it the same.
 *
 * WHAT IT DOES. When the game makes its device, the device is asked once whether it has 8x for
 * an ordinary colour format. Only if it has none does anything change: from then on a texture
 * asked for with 8 samples is made with 4, with the same quality the game asked for when that is
 * one of the standard patterns, and quality 0 otherwise. A device with real 8x is left as it is,
 * and so is every texture with 4 samples or fewer. D3DMetal answers 0 levels for 8 too, but
 * makes an 8x texture with 4 samples by itself (above, and The Wolf Among Us, fixes/wolffix.c),
 * so there this changes the request to what D3DMetal makes anyway.
 *
 * Not played: we do not have the game. macprotips played it with their fix on CrossOver with
 * DXMT. The log says what this build did in a run.
 *
 * WHERE IT HOOKS. The executable imports D3D11CreateDevice or D3D11CreateDeviceAndSwapChain from
 * d3d11.dll; those imports are pointed here, and the device that comes back has its
 * CreateTexture2D replaced in its method table. Carried on dinput8.dll, which the game imports;
 * its five exports are forwarded to dinput8_real.dll, a copy of the bottle's own
 * (fixes/build-proxy.sh). Loaded by NotProton's Game fix row it carries nothing and only hooks.
 * Logs to yakuza6-msaa-fix.log beside itself.
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#define WIN32_LEAN_AND_MEAN
#define COBJMACROS
#include <windows.h>
#include <d3d11.h>
#include <stddef.h>
#include <stdio.h>
#include <stdarg.h>
#include "mgvf-self.h"

typedef HRESULT (WINAPI *create_device_fn)(IDXGIAdapter *, D3D_DRIVER_TYPE, HMODULE, UINT,
        const D3D_FEATURE_LEVEL *, UINT, UINT, ID3D11Device **, D3D_FEATURE_LEVEL *,
        ID3D11DeviceContext **);
typedef HRESULT (WINAPI *create_device_swap_fn)(IDXGIAdapter *, D3D_DRIVER_TYPE, HMODULE, UINT,
        const D3D_FEATURE_LEVEL *, UINT, UINT, const DXGI_SWAP_CHAIN_DESC *, IDXGISwapChain **,
        ID3D11Device **, D3D_FEATURE_LEVEL *, ID3D11DeviceContext **);
typedef HRESULT (STDMETHODCALLTYPE *create_tex2d_fn)(ID3D11Device *, const D3D11_TEXTURE2D_DESC *,
        const D3D11_SUBRESOURCE_DATA *, ID3D11Texture2D **);

#define TEX2D_INDEX (offsetof(ID3D11DeviceVtbl, CreateTexture2D) / sizeof(void *))

static HMODULE g_self;
static SRWLOCK g_lock = SRWLOCK_INIT;
static FILE *g_log;
static create_device_fn g_real_create;
static create_device_swap_fn g_real_create_swap;
/* One entry for each method table that was changed: another layer may wrap the device in a table
 * of its own, and each table keeps the CreateTexture2D it had. */
static struct { void **vtbl; create_tex2d_fn orig; BOOL clamp; } g_hooks[16];
static unsigned int g_hook_count;
static volatile LONG g_clamped;

static void log_msg(const char *fmt, ...)
{
    va_list ap;
    SYSTEMTIME t;

    AcquireSRWLockExclusive(&g_lock);
    if (!g_log) {
        char path[MAX_PATH * 2];
        DWORD n = mgvf_self_path_a(g_self, path, MAX_PATH);
        char *slash = n ? strrchr(path, '\\') : NULL;
        if (slash) {
            /* lstrcpyA, not strcpy: an inlined copy puts the name in the code in pieces, and
             * check-builds.sh finds a DLL's source by the log name it carries whole. */
            lstrcpyA(slash + 1, "yakuza6-msaa-fix.log");
            g_log = fopen(path, "a");
        }
    }
    if (g_log) {
        GetLocalTime(&t);
        fprintf(g_log, "%02u:%02u:%02u.%03u ", t.wHour, t.wMinute, t.wSecond, t.wMilliseconds);
        va_start(ap, fmt);
        vfprintf(g_log, fmt, ap);
        va_end(ap);
        fputc('\n', g_log);
        fflush(g_log);
    }
    ReleaseSRWLockExclusive(&g_lock);
}

/* The original CreateTexture2D of this device's method table, and whether that device has no 8x. */
static create_tex2d_fn original_for(ID3D11Device *dev, BOOL *clamp)
{
    void **vtbl = *(void ***)dev;
    create_tex2d_fn fn = NULL;
    unsigned int i;

    *clamp = FALSE;
    AcquireSRWLockShared(&g_lock);
    for (i = 0; i < g_hook_count; i++)
        if (g_hooks[i].vtbl == vtbl) {
            fn = g_hooks[i].orig;
            *clamp = g_hooks[i].clamp;
        }
    /* A copy of a changed table (a layer that wraps the device and copied its methods): the
     * first original stands for it, as in fixes/wolffix.c. */
    if (!fn && g_hook_count) {
        fn = g_hooks[0].orig;
        *clamp = g_hooks[0].clamp;
    }
    ReleaseSRWLockShared(&g_lock);
    return fn;
}

static HRESULT STDMETHODCALLTYPE hook_create_tex2d(ID3D11Device *dev, const D3D11_TEXTURE2D_DESC *desc,
        const D3D11_SUBRESOURCE_DATA *data, ID3D11Texture2D **out)
{
    BOOL clamp;
    create_tex2d_fn orig = original_for(dev, &clamp);
    D3D11_TEXTURE2D_DESC mine;
    HRESULT hr;
    LONG n;

    if (!orig)
        return E_FAIL;
    if (!clamp || !desc || desc->SampleDesc.Count != 8)
        return orig(dev, desc, data, out);

    mine = *desc;
    mine.SampleDesc.Count = 4;
    /* The two standard patterns mean the same at any count; any other quality was the 8x
     * device's own and has no meaning at 4. */
    if (mine.SampleDesc.Quality != D3D11_STANDARD_MULTISAMPLE_PATTERN
            && mine.SampleDesc.Quality != D3D11_CENTER_MULTISAMPLE_PATTERN)
        mine.SampleDesc.Quality = 0;
    hr = orig(dev, &mine, data, out);
    n = InterlockedIncrement(&g_clamped);
    /* The first ten, every hundredth and every failure, so a long run keeps a short log. */
    if (n <= 10 || n % 100 == 0 || FAILED(hr))
        log_msg("texture %ux%u format %u: 8 samples made 4 (quality %u -> %u), hr 0x%08lx, %ld so far",
                desc->Width, desc->Height, desc->Format, desc->SampleDesc.Quality,
                mine.SampleDesc.Quality, (unsigned long)hr, n);
    return hr;
}

/* Whether this device has 8x: asked for a format every Direct3D 11 renders to. */
static BOOL has_8x(ID3D11Device *dev)
{
    UINT levels = 0;
    HRESULT hr = ID3D11Device_CheckMultisampleQualityLevels(dev, DXGI_FORMAT_R8G8B8A8_UNORM, 8, &levels);
    log_msg("the device answers %u quality levels for 8 samples (hr 0x%08lx)", levels, (unsigned long)hr);
    return SUCCEEDED(hr) && levels > 0;
}

static void hook_device(ID3D11Device *dev)
{
    void **vtbl;
    DWORD old;
    BOOL protect, clamp, done = FALSE;
    unsigned int i;

    if (!dev)
        return;
    vtbl = *(void ***)dev;
    AcquireSRWLockShared(&g_lock);
    for (i = 0; i < g_hook_count; i++)
        if (g_hooks[i].vtbl == vtbl)
            done = TRUE;
    ReleaseSRWLockShared(&g_lock);
    if (done || vtbl[TEX2D_INDEX] == (void *)hook_create_tex2d)
        return;

    clamp = !has_8x(dev);
    AcquireSRWLockExclusive(&g_lock);
    if (g_hook_count == ARRAYSIZE(g_hooks)) {
        ReleaseSRWLockExclusive(&g_lock);
        return;
    }
    /* D3DMetal 3 keeps its method tables in memory Wine has no record of: VirtualProtect refuses
     * it, yet it is writable as it is (fixes/gow-depth-fix.c, issue 226). */
    protect = VirtualProtect(&vtbl[TEX2D_INDEX], sizeof(void *), PAGE_READWRITE, &old);
    if (!protect && IsBadWritePtr(&vtbl[TEX2D_INDEX], sizeof(void *))) {
        ReleaseSRWLockExclusive(&g_lock);
        log_msg("the device's method table cannot be written; nothing changed");
        return;
    }
    g_hooks[g_hook_count].vtbl = vtbl;
    g_hooks[g_hook_count].orig = (create_tex2d_fn)vtbl[TEX2D_INDEX];
    g_hooks[g_hook_count].clamp = clamp;
    g_hook_count++;
    vtbl[TEX2D_INDEX] = (void *)hook_create_tex2d;
    if (protect)
        VirtualProtect(&vtbl[TEX2D_INDEX], sizeof(void *), old, &old);
    ReleaseSRWLockExclusive(&g_lock);
    log_msg(clamp ? "device hooked: it has no 8x, so 8x textures are made 4x"
                  : "device hooked: it has 8x, so nothing is changed");
}

static HRESULT WINAPI mgvf_D3D11CreateDevice(IDXGIAdapter *adapter, D3D_DRIVER_TYPE type, HMODULE sw,
        UINT flags, const D3D_FEATURE_LEVEL *levels, UINT count, UINT sdk, ID3D11Device **dev,
        D3D_FEATURE_LEVEL *level, ID3D11DeviceContext **ctx)
{
    HRESULT hr = g_real_create(adapter, type, sw, flags, levels, count, sdk, dev, level, ctx);
    log_msg("D3D11CreateDevice: hr 0x%08lx", (unsigned long)hr);
    if (SUCCEEDED(hr) && dev)
        hook_device(*dev);
    return hr;
}

static HRESULT WINAPI mgvf_D3D11CreateDeviceAndSwapChain(IDXGIAdapter *adapter, D3D_DRIVER_TYPE type,
        HMODULE sw, UINT flags, const D3D_FEATURE_LEVEL *levels, UINT count, UINT sdk,
        const DXGI_SWAP_CHAIN_DESC *desc, IDXGISwapChain **swap, ID3D11Device **dev,
        D3D_FEATURE_LEVEL *level, ID3D11DeviceContext **ctx)
{
    HRESULT hr = g_real_create_swap(adapter, type, sw, flags, levels, count, sdk, desc, swap, dev, level, ctx);
    log_msg("D3D11CreateDeviceAndSwapChain: hr 0x%08lx, swap chain with %u samples", (unsigned long)hr,
            desc ? desc->SampleDesc.Count : 0);
    if (SUCCEEDED(hr) && dev)
        hook_device(*dev);
    return hr;
}

/* Points the executable's imports of the two device functions here. */
static int redirect_imports(void)
{
    char *base = (char *)GetModuleHandleW(NULL);
    IMAGE_NT_HEADERS *nt = (IMAGE_NT_HEADERS *)(base + ((IMAGE_DOS_HEADER *)base)->e_lfanew);
    IMAGE_DATA_DIRECTORY *dir = &nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
    IMAGE_IMPORT_DESCRIPTOR *imp;
    int n = 0;

    if (!dir->VirtualAddress)
        return 0;
    for (imp = (IMAGE_IMPORT_DESCRIPTOR *)(base + dir->VirtualAddress); imp->Name; imp++) {
        IMAGE_THUNK_DATA *orig, *iat;

        if (lstrcmpiA(base + imp->Name, "d3d11.dll") || !imp->OriginalFirstThunk)
            continue;
        orig = (IMAGE_THUNK_DATA *)(base + imp->OriginalFirstThunk);
        iat = (IMAGE_THUNK_DATA *)(base + imp->FirstThunk);
        for (; orig->u1.AddressOfData; orig++, iat++) {
            IMAGE_IMPORT_BY_NAME *name;
            void *ours;
            DWORD old;

            if (IMAGE_SNAP_BY_ORDINAL(orig->u1.Ordinal))
                continue;
            name = (IMAGE_IMPORT_BY_NAME *)(base + orig->u1.AddressOfData);
            if (!lstrcmpA((const char *)name->Name, "D3D11CreateDevice")) {
                ours = (void *)mgvf_D3D11CreateDevice;
                g_real_create = (create_device_fn)(ULONG_PTR)iat->u1.Function;
            } else if (!lstrcmpA((const char *)name->Name, "D3D11CreateDeviceAndSwapChain")) {
                ours = (void *)mgvf_D3D11CreateDeviceAndSwapChain;
                g_real_create_swap = (create_device_swap_fn)(ULONG_PTR)iat->u1.Function;
            } else
                continue;
            if (!VirtualProtect(&iat->u1.Function, sizeof(void *), PAGE_READWRITE, &old))
                continue;
            iat->u1.Function = (ULONG_PTR)ours;
            VirtualProtect(&iat->u1.Function, sizeof(void *), old, &old);
            log_msg("import %s redirected", (const char *)name->Name);
            n++;
        }
    }
    return n;
}

BOOL WINAPI DllMain(HINSTANCE inst, DWORD reason, LPVOID reserved)
{
    (void)reserved;
    if (reason == DLL_PROCESS_ATTACH) {
        char exe[MAX_PATH];
        g_self = inst;
        DisableThreadLibraryCalls(inst);
        GetModuleFileNameA(NULL, exe, MAX_PATH);
        log_msg("loaded into %s", exe);
        if (!redirect_imports())
            log_msg("the executable imports neither device function from d3d11.dll; nothing changed");
    }
    return TRUE;
}
