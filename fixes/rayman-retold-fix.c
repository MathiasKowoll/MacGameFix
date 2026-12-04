/*
 * rayman-retold-fix.c -- Rayman Legends Retold: glow and spark particles drawn
 * as stretched shapes that flicker.
 *
 * WHAT IT FIXES. Soft glows, light shafts and sparks -- around lums, portals,
 * cages -- are drawn away from where they belong, as blurred discs beside their
 * object or as large bright polygons and streaks that appear for a frame and
 * change every frame. Everything else in the picture is right.
 *
 * WHERE IT COMES FROM. The game draws particles without vertex buffers: the
 * vertex shader fetches each particle's position and direction from typed
 * buffers over DXGI_FORMAT_R32G32B32_FLOAT views. Metal has no three-float
 * texel format, and D3DMetal serves such a view as two floats an element (it
 * says so once in the system log: "R32G32B32 typed buffers not supported, using
 * R32G32 instead"). Element i comes back as the floats 2i and 2i+1 with z = 0,
 * where Direct3D gives 3i, 3i+1 and 3i+2 (measured for Mortal Kombat 11,
 * legacy/wiki/Mortal-Kombat-11.md). So every particle after the first is placed
 * with another particle's numbers.
 *
 * WHAT IT DOES. The data are copied, and no shader is changed. Each buffer the
 * game makes a three-float view of gets a companion buffer in which element i
 * sits at 16 * i, with 1 as its fourth float -- what Direct3D returns for the
 * component a three-float format lacks. The view is then made on the companion
 * as R32G32B32A32_FLOAT, which D3DMetal reads correctly, at the same first
 * element and with the same count. A shader reads the same numbers whatever
 * type it declared.
 *
 * The copy is made when the view is created, so it holds only because the game
 * writes its data first. Measured in the world map and a level: of 62,797 views
 * in two minutes, each compared with its source again between 4 ms and a few
 * frames later, none had changed. All of them were on upload heaps, about 450 a
 * second, the largest 225 elements, all in one 8 MB buffer. A view on any other
 * heap cannot be read back and is left as the game asked for it; the log counts
 * those.
 *
 * WHAT WAS TRIED FIRST, AND WHY NOT. Mortal Kombat 11's recipe: the view made
 * R32_FLOAT three times as long, and every shader that declares Buffer<float3>
 * rewritten to load three floats. It cured the particles above and put large
 * white blobs in the world map's foliage that were not there before. The
 * game's shaders pick their buffers by an index computed at run time and many
 * declare a wider type than they use, so a shader's declared type does not say
 * which format it will be handed; a rewritten one that is handed a view that
 * never was three-float reads it wrong. That reading of the blobs was not
 * proven; that they came with the rewrite and went with the copies was seen.
 *
 * WHERE IT HOOKS. The executable reaches Direct3D through Streamline, so there
 * is no import of D3D12CreateDevice to redirect. A device of this DLL's own
 * reaches the same class, and the class's CreateShaderResourceView is what is
 * changed. Carried on amd_ags_x64.dll, which the executable imports; every
 * export is forwarded to the renamed original (fixes/build-proxy.sh). Logs to
 * rayman-retold-fix.log beside itself.
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#define WIN32_LEAN_AND_MEAN
#define COBJMACROS
#include <windows.h>
#include <initguid.h>
#include <d3d12.h>
#include <stddef.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include "mgvf-self.h"

#define LOG_NAME "rayman-retold-fix.log"
#define DEV_IDX(m) (offsetof(ID3D12Device8Vtbl, m) / sizeof(void *))

static CRITICAL_SECTION cs;
static FILE *logf;
static LONG views_seen, copies_made, copies_refused, companions_made;

static void log_msg(const char *fmt, ...)
{
    va_list ap;
    SYSTEMTIME t;
    if (!logf) return;
    GetLocalTime(&t);
    EnterCriticalSection(&cs);
    fprintf(logf, "%02d:%02d:%02d ", t.wHour, t.wMinute, t.wSecond);
    va_start(ap, fmt); vfprintf(logf, fmt, ap); va_end(ap);
    fputc('\n', logf); fflush(logf);
    LeaveCriticalSection(&cs);
}

/* ---- vtable hooks ---------------------------------------------------------- */
static struct { void **vtbl; unsigned int index; void *orig; } hooks[16];
static unsigned int hook_n;
static SRWLOCK hook_lock = SRWLOCK_INIT;

static void *orig_fn(void *obj, unsigned int index)
{
    void **vtbl = *(void ***)obj, *fn = NULL;
    unsigned int i;
    AcquireSRWLockShared(&hook_lock);
    for (i = 0; i < hook_n; i++)
        if (hooks[i].vtbl == vtbl && hooks[i].index == index) fn = hooks[i].orig;
    ReleaseSRWLockShared(&hook_lock);
    return fn;
}

static void hook_slot(void *obj, unsigned int index, void *hook)
{
    void **vtbl = *(void ***)obj;
    DWORD old;
    unsigned int i;
    AcquireSRWLockExclusive(&hook_lock);
    for (i = 0; i < hook_n; i++)
        if (hooks[i].vtbl == vtbl && hooks[i].index == index) goto done;
    if (hook_n == ARRAYSIZE(hooks) || !vtbl[index] || vtbl[index] == hook
            || !VirtualProtect(&vtbl[index], sizeof(void *), PAGE_READWRITE, &old))
        goto done;
    hooks[hook_n].vtbl = vtbl;
    hooks[hook_n].index = index;
    hooks[hook_n].orig = vtbl[index];
    hook_n++;
    vtbl[index] = hook;
    VirtualProtect(&vtbl[index], sizeof(void *), old, &old);
done:
    ReleaseSRWLockExclusive(&hook_lock);
}

/* ---- four-float copies ------------------------------------------------------- */
typedef void (STDMETHODCALLTYPE *create_view_fn)(ID3D12Device *, ID3D12Resource *,
        const D3D12_SHADER_RESOURCE_VIEW_DESC *, D3D12_CPU_DESCRIPTOR_HANDLE);

/* A companion belongs to a buffer's address and size. A buffer the game frees and makes again at the same address
 * with the same size finds its companion still right, because an element's place in it depends on its index alone. */
static CRITICAL_SECTION copy_lock;
static struct companion { ID3D12Resource *src; UINT64 width; ID3D12Resource *copy; float *mem; } companions[256];
static unsigned int companion_n, companion_next;

static void copy3to4(const float *from, float *to, UINT n)
{
    UINT i;
    for (i = 0; i < n; i++, from += 3, to += 4) { to[0] = from[0]; to[1] = from[1]; to[2] = from[2]; to[3] = 1.0f; }
}

static struct companion *companion_of(ID3D12Device *dev, ID3D12Resource *res, UINT64 width)
{
    static const D3D12_HEAP_PROPERTIES upload = { D3D12_HEAP_TYPE_UPLOAD, 0, 0, 0, 0 };
    D3D12_RESOURCE_DESC bd;
    struct companion *c;
    ID3D12Resource *copy = NULL;
    void *mem = NULL;
    unsigned int i;
    for (i = 0; i < companion_n; i++)
        if (companions[i].src == res && companions[i].width == width) return &companions[i];
    memset(&bd, 0, sizeof(bd));
    bd.Dimension = D3D12_RESOURCE_DIMENSION_BUFFER;
    bd.Width = (width / 12 + 1) * 16;
    bd.Height = 1; bd.DepthOrArraySize = 1; bd.MipLevels = 1; bd.SampleDesc.Count = 1;
    bd.Layout = D3D12_TEXTURE_LAYOUT_ROW_MAJOR;
    if (FAILED(ID3D12Device_CreateCommittedResource(dev, &upload, D3D12_HEAP_FLAG_NONE, &bd,
            D3D12_RESOURCE_STATE_GENERIC_READ, NULL, &IID_ID3D12Resource, (void **)&copy)) || !copy)
        return NULL;
    if (FAILED(ID3D12Resource_Map(copy, 0, NULL, &mem)) || !mem) { ID3D12Resource_Release(copy); return NULL; }
    for (i = 0; i < companion_n; i++) if (companions[i].src == res) break;      /* same address, another size */
    if (i == companion_n)
    {
        if (companion_n < ARRAYSIZE(companions)) i = companion_n++;
        else i = companion_next++ % ARRAYSIZE(companions);
    }
    c = &companions[i];
    if (c->copy) ID3D12Resource_Release(c->copy);
    c->src = res; c->width = width; c->copy = copy; c->mem = mem;
    log_msg("companion %ld: for a buffer of %llu bytes", InterlockedIncrement(&companions_made),
            (unsigned long long)width);
    return c;
}

/* Make the view on the companion, as four floats an element. FALSE: nothing was done, the view is the game's to make. */
static BOOL four_float_view(ID3D12Device *dev, ID3D12Resource *res, const D3D12_SHADER_RESOURCE_VIEW_DESC *desc,
        D3D12_CPU_DESCRIPTOR_HANDLE h, create_view_fn orig)
{
    static const D3D12_RANGE none = { 0, 0 };
    D3D12_HEAP_PROPERTIES hp; D3D12_HEAP_FLAGS flags;
    D3D12_RESOURCE_DESC rd;
    D3D12_SHADER_RESOURCE_VIEW_DESC four = *desc;
    UINT64 first = desc->Buffer.FirstElement;
    UINT n = desc->Buffer.NumElements;
    struct companion *c;
    void *base = NULL;
    BOOL ok = FALSE;

    memset(&hp, 0, sizeof(hp)); memset(&rd, 0, sizeof(rd));
    if (FAILED(ID3D12Resource_GetHeapProperties(res, &hp, &flags)) || hp.Type != D3D12_HEAP_TYPE_UPLOAD) return FALSE;
    res->lpVtbl->GetDesc(res, &rd);
    if (rd.Dimension != D3D12_RESOURCE_DIMENSION_BUFFER || (first + n) * 12 > rd.Width) return FALSE;

    EnterCriticalSection(&copy_lock);
    if ((c = companion_of(dev, res, rd.Width)) && SUCCEEDED(ID3D12Resource_Map(res, 0, NULL, &base)) && base)
    {
        copy3to4((const float *)((const char *)base + first * 12), c->mem + first * 4, n);
        ID3D12Resource_Unmap(res, 0, &none);
        four.Format = DXGI_FORMAT_R32G32B32A32_FLOAT;
        orig(dev, c->copy, &four, h);
        ok = TRUE;
        if (InterlockedIncrement(&copies_made) == 1)
            log_msg("first three-float view: %u elements from %llu, served from a four-float copy", n,
                    (unsigned long long)first);
    }
    LeaveCriticalSection(&copy_lock);
    return ok;
}

static void STDMETHODCALLTYPE hk_CreateShaderResourceView(ID3D12Device *dev, ID3D12Resource *res,
        const D3D12_SHADER_RESOURCE_VIEW_DESC *desc, D3D12_CPU_DESCRIPTOR_HANDLE h)
{
    create_view_fn orig = orig_fn(dev, DEV_IDX(CreateShaderResourceView));
    if (desc && desc->ViewDimension == D3D12_SRV_DIMENSION_BUFFER)
    {
        InterlockedIncrement(&views_seen);
        if (res && desc->Format == DXGI_FORMAT_R32G32B32_FLOAT && !(desc->Buffer.Flags & D3D12_BUFFER_SRV_FLAG_RAW))
        {
            if (four_float_view(dev, res, desc, h, orig)) return;
            if (InterlockedIncrement(&copies_refused) == 1)
                log_msg("a three-float view that cannot be copied (not on an upload heap, or past its buffer) is "
                        "left as the game made it");
        }
    }
    orig(dev, res, desc, h);
}

/* ---- the device ------------------------------------------------------------ */
static void hook_device(ID3D12Device *dev)
{
    static const IID *ifaces[] = { &IID_ID3D12Device, &IID_ID3D12Device1, &IID_ID3D12Device2, &IID_ID3D12Device3,
        &IID_ID3D12Device4, &IID_ID3D12Device5, &IID_ID3D12Device6, &IID_ID3D12Device7, &IID_ID3D12Device8 };
    unsigned int i;
    for (i = 0; i < ARRAYSIZE(ifaces); i++)
    {
        IUnknown *it = NULL;
        if (FAILED(ID3D12Device_QueryInterface(dev, ifaces[i], (void **)&it)) || !it) continue;
        hook_slot(it, DEV_IDX(CreateShaderResourceView), (void *)hk_CreateShaderResourceView);
        IUnknown_Release(it);
    }
    log_msg("device class hooked (%u slots)", hook_n);
}

static void log_counts(const char *when)
{
    log_msg("%s: %ld three-float views served from four-float copies, %ld left as they were (of %ld buffer views); "
            "%ld companion buffers", when, copies_made, copies_refused, views_seen, companions_made);
}

typedef HRESULT (WINAPI *create_fn)(IUnknown *, D3D_FEATURE_LEVEL, REFIID, void **);

/* A device of our own reaches the class the game's device will be made of. */
static DWORD WINAPI starter(void *unused)
{
    HMODULE d3d12 = LoadLibraryA("d3d12.dll");
    create_fn create = d3d12 ? (create_fn)GetProcAddress(d3d12, "D3D12CreateDevice") : NULL;
    ID3D12Device *dev = NULL;
    HRESULT hr = create ? create(NULL, D3D_FEATURE_LEVEL_11_0, &IID_ID3D12Device, (void **)&dev) : E_FAIL;
    int minute;
    (void)unused;
    if (SUCCEEDED(hr) && dev) { hook_device(dev); ID3D12Device_Release(dev); }
    else log_msg("no D3D12 device of our own (%08lx), nothing is changed", (unsigned long)hr);
    for (minute = 1; minute <= 30; minute++)
    {
        char when[32];
        Sleep(minute <= 5 ? 60000 : 300000);
        sprintf(when, "after %d min", minute <= 5 ? minute : 5 + (minute - 5) * 5);
        log_counts(when);
    }
    return 0;
}

BOOL WINAPI DllMain(HINSTANCE inst, DWORD reason, void *reserved)
{
    char path[MAX_PATH], *slash;
    (void)reserved;
    if (reason == DLL_PROCESS_DETACH && logf)
    {
        log_counts("exit");
        fclose(logf);
        logf = NULL;
        return TRUE;
    }
    if (reason != DLL_PROCESS_ATTACH) return TRUE;
    DisableThreadLibraryCalls(inst);
    InitializeCriticalSection(&cs);
    InitializeCriticalSection(&copy_lock);
    mgvf_self_path_a(inst, path, sizeof(path));
    /* lstrcpyA and not strcpy: the compiler turns a strcpy of a literal into stores of its pieces, and a piece of
     * this name that ends in ".log" then sits in the code where fixes/check-builds.sh reads it as the DLL's log. */
    if ((slash = strrchr(path, '\\'))) lstrcpyA(slash + 1, LOG_NAME);
    logf = fopen(path, "w");
    log_msg("Rayman Legends Retold particle fix: three-float buffer views are served from four-float copies");
    CloseHandle(CreateThread(NULL, 0, starter, NULL, 0, NULL));
    return TRUE;
}
