// Unit and mock-COM integration tests for fixes/fh6-d3d12/narrow_sparse.h.
//
// Compiled as a Windows x86_64 PE and executed under Wine (see run.sh) so the exact
// production D3D12 structs, COM vtables, SRWLOCK, and Interlocked atomics are exercised.
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: GPL-3.0-only
#define INITGUID
#include <windows.h>
#include <initguid.h>
#include <d3d12.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// Minimal stubs for the symbols d3d12.c provides to narrow_sparse.h.
static int hb_debug = 0;
static int dbg = 0;
static void log_resource(const char *what, const D3D12_RESOURCE_DESC *d, HRESULT hr)
{
    (void)what; (void)d; (void)hr;
}
#define LOG(...) do { } while (0)

static void patch_slot(void **slot, void *hook, void **saved)
{
    if (*slot == hook) return;
    if (!*saved) *saved = *slot;
    *slot = hook;
}

#include "narrow_sparse.h"

static int tests_run = 0;
static int tests_failed = 0;

#define CHECK(cond, msg) do { \
    tests_run++; \
    if (!(cond)) { \
        fprintf(stderr, "FAIL [%s:%d]: %s\n", __FILE__, __LINE__, (msg)); \
        tests_failed++; \
    } \
} while (0)

// ---- mock COM objects ----------------------------------------------------------------------

typedef struct MockResource {
    ID3D12ResourceVtbl *lpVtbl;
    LONG ref;
    int destroyed;
} MockResource;

static HRESULT STDMETHODCALLTYPE mock_res_QI(ID3D12Resource *self, REFIID riid, void **out)
{
    MockResource *r = (MockResource *)self;
    if (!out) return E_POINTER;
    if (IsEqualGUID(riid, &IID_IUnknown) || IsEqualGUID(riid, &IID_ID3D12Resource)) {
        InterlockedIncrement(&r->ref);
        *out = self;
        return S_OK;
    }
    *out = NULL;
    return E_NOINTERFACE;
}
static ULONG STDMETHODCALLTYPE mock_res_AddRef(ID3D12Resource *self)
{
    return (ULONG)InterlockedIncrement(&((MockResource *)self)->ref);
}
static ULONG STDMETHODCALLTYPE mock_res_Release(ID3D12Resource *self)
{
    MockResource *r = (MockResource *)self;
    ULONG ref = (ULONG)InterlockedDecrement(&r->ref);
    if (ref == 0) r->destroyed = 1;
    return ref;
}

// Writable vtable so narrow_sparse_track_promoted can patch Release just as on D3DMetal.
static ID3D12ResourceVtbl mock_res_vtbl = {
    .QueryInterface = mock_res_QI,
    .AddRef = mock_res_AddRef,
    .Release = mock_res_Release,
};

static MockResource *mock_res_init(MockResource *r)
{
    memset(r, 0, sizeof *r);
    r->lpVtbl = &mock_res_vtbl;
    r->ref = 1;
    return r;
}

// Mock device tracking calls to CreateCommittedResource{,1,3} and CreateReservedResource{,1,2}.
typedef struct MockDevice {
    ID3D12Device10Vtbl *lpVtbl;
    int committed_calls;
    int committed1_calls;
    int committed3_calls;
    int reserved_calls;
    int reserved1_calls;
    int reserved2_calls;
    HRESULT fail_committed_hr;
    D3D12_HEAP_PROPERTIES last_heap_props;
    D3D12_RESOURCE_DESC last_desc;
    D3D12_RESOURCE_DESC1 last_desc1;
    D3D12_BARRIER_LAYOUT last_layout;
    UINT32 last_castable_count;
    MockResource *next_return;
} MockDevice;

static HRESULT STDMETHODCALLTYPE mock_CreateCommittedResource(
    ID3D12Device10 *self, const D3D12_HEAP_PROPERTIES *hp, D3D12_HEAP_FLAGS hf,
    const D3D12_RESOURCE_DESC *desc, D3D12_RESOURCE_STATES st, const D3D12_CLEAR_VALUE *cv,
    REFIID riid, void **out)
{
    MockDevice *d = (MockDevice *)self;
    (void)hf; (void)st; (void)cv; (void)riid;
    d->committed_calls++;
    if (hp) d->last_heap_props = *hp;
    if (desc) d->last_desc = *desc;
    if (FAILED(d->fail_committed_hr)) { if (out) *out = NULL; return d->fail_committed_hr; }
    if (out) *out = d->next_return;
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE mock_CreateCommittedResource1(
    ID3D12Device10 *self, const D3D12_HEAP_PROPERTIES *hp, D3D12_HEAP_FLAGS hf,
    const D3D12_RESOURCE_DESC *desc, D3D12_RESOURCE_STATES st, const D3D12_CLEAR_VALUE *cv,
    ID3D12ProtectedResourceSession *ps, REFIID riid, void **out)
{
    MockDevice *d = (MockDevice *)self;
    (void)hf; (void)st; (void)cv; (void)ps; (void)riid;
    d->committed1_calls++;
    if (hp) d->last_heap_props = *hp;
    if (desc) d->last_desc = *desc;
    if (FAILED(d->fail_committed_hr)) { if (out) *out = NULL; return d->fail_committed_hr; }
    if (out) *out = d->next_return;
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE mock_CreateCommittedResource3(
    ID3D12Device10 *self, const D3D12_HEAP_PROPERTIES *hp, D3D12_HEAP_FLAGS hf,
    const D3D12_RESOURCE_DESC1 *desc, D3D12_BARRIER_LAYOUT layout, const D3D12_CLEAR_VALUE *cv,
    ID3D12ProtectedResourceSession *ps, UINT32 nfmt, DXGI_FORMAT *fmts, REFIID riid, void **out)
{
    MockDevice *d = (MockDevice *)self;
    (void)hf; (void)cv; (void)ps; (void)fmts; (void)riid;
    d->committed3_calls++;
    if (hp) d->last_heap_props = *hp;
    if (desc) d->last_desc1 = *desc;
    d->last_layout = layout;
    d->last_castable_count = nfmt;
    if (FAILED(d->fail_committed_hr)) { if (out) *out = NULL; return d->fail_committed_hr; }
    if (out) *out = d->next_return;
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE mock_real_CreateReservedResource(
    ID3D12Device *self, const D3D12_RESOURCE_DESC *desc, D3D12_RESOURCE_STATES st,
    const D3D12_CLEAR_VALUE *cv, REFIID riid, void **out)
{
    MockDevice *d = (MockDevice *)self;
    (void)desc; (void)st; (void)cv; (void)riid;
    d->reserved_calls++;
    if (out) *out = d->next_return;
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE mock_real_CreateReservedResource1(
    ID3D12Device4 *self, const D3D12_RESOURCE_DESC *desc, D3D12_RESOURCE_STATES st,
    const D3D12_CLEAR_VALUE *cv, ID3D12ProtectedResourceSession *ps, REFIID riid, void **out)
{
    MockDevice *d = (MockDevice *)self;
    (void)desc; (void)st; (void)cv; (void)ps; (void)riid;
    d->reserved1_calls++;
    if (out) *out = d->next_return;
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE mock_real_CreateReservedResource2(
    ID3D12Device10 *self, const D3D12_RESOURCE_DESC *desc, D3D12_BARRIER_LAYOUT layout,
    const D3D12_CLEAR_VALUE *cv, ID3D12ProtectedResourceSession *ps, UINT32 nfmt,
    DXGI_FORMAT *fmts, REFIID riid, void **out)
{
    MockDevice *d = (MockDevice *)self;
    (void)desc; (void)layout; (void)cv; (void)ps; (void)nfmt; (void)fmts; (void)riid;
    d->reserved2_calls++;
    if (out) *out = d->next_return;
    return S_OK;
}

static ID3D12Device10Vtbl mock_dev_vtbl = {
    .CreateCommittedResource = mock_CreateCommittedResource,
    .CreateCommittedResource1 = mock_CreateCommittedResource1,
    .CreateCommittedResource3 = mock_CreateCommittedResource3,
};

typedef struct MockQueue {
    ID3D12CommandQueueVtbl *lpVtbl;
    int utm_forwarded;
    int ctm_forwarded;
} MockQueue;

static void STDMETHODCALLTYPE mock_real_UpdateTileMappings(
    ID3D12CommandQueue *self, ID3D12Resource *res, UINT nreg,
    const D3D12_TILED_RESOURCE_COORDINATE *coords, const D3D12_TILE_REGION_SIZE *sizes,
    ID3D12Heap *heap, UINT nranges, const D3D12_TILE_RANGE_FLAGS *flags,
    const UINT *offsets, const UINT *counts, D3D12_TILE_MAPPING_FLAGS f)
{
    (void)res; (void)nreg; (void)coords; (void)sizes; (void)heap;
    (void)nranges; (void)flags; (void)offsets; (void)counts; (void)f;
    ((MockQueue *)self)->utm_forwarded++;
}

static void STDMETHODCALLTYPE mock_real_CopyTileMappings(
    ID3D12CommandQueue *self, ID3D12Resource *dst, const D3D12_TILED_RESOURCE_COORDINATE *dc,
    ID3D12Resource *src, const D3D12_TILED_RESOURCE_COORDINATE *sc,
    const D3D12_TILE_REGION_SIZE *sz, D3D12_TILE_MAPPING_FLAGS f)
{
    (void)dst; (void)dc; (void)src; (void)sc; (void)sz; (void)f;
    ((MockQueue *)self)->ctm_forwarded++;
}

static D3D12_RESOURCE_DESC make_tex_desc(D3D12_RESOURCE_DIMENSION dim, UINT64 w, UINT h, UINT16 mips, DXGI_FORMAT fmt)
{
    D3D12_RESOURCE_DESC d;
    memset(&d, 0, sizeof d);
    d.Dimension = dim;
    d.Alignment = D3D12_DEFAULT_RESOURCE_PLACEMENT_ALIGNMENT;
    d.Width = w;
    d.Height = h;
    d.DepthOrArraySize = 1;
    d.MipLevels = mips;
    d.Format = fmt;
    d.SampleDesc.Count = 1;
    d.Layout = D3D12_TEXTURE_LAYOUT_64KB_UNDEFINED_SWIZZLE;
    return d;
}

// ---- test cases ----------------------------------------------------------------------------

static void test_bc_format_classification(void)
{
    UINT f;
    for (f = DXGI_FORMAT_BC1_TYPELESS; f <= DXGI_FORMAT_BC5_SNORM; f++)
        CHECK(narrow_sparse_is_bc_format((DXGI_FORMAT)f), "BC1-BC5 format recognized");
    for (f = DXGI_FORMAT_BC6H_TYPELESS; f <= DXGI_FORMAT_BC7_UNORM_SRGB; f++)
        CHECK(narrow_sparse_is_bc_format((DXGI_FORMAT)f), "BC6H-BC7 format recognized");

    CHECK(!narrow_sparse_is_bc_format(DXGI_FORMAT_UNKNOWN), "UNKNOWN is not BC");
    CHECK(!narrow_sparse_is_bc_format(DXGI_FORMAT_R8G8B8A8_UNORM), "RGBA8 is not BC");
    CHECK(!narrow_sparse_is_bc_format((DXGI_FORMAT)(DXGI_FORMAT_BC1_TYPELESS - 1)), "format before BC1 is not BC");
    CHECK(!narrow_sparse_is_bc_format((DXGI_FORMAT)(DXGI_FORMAT_BC5_SNORM + 1)), "format after BC5 is not BC");
    CHECK(!narrow_sparse_is_bc_format((DXGI_FORMAT)(DXGI_FORMAT_BC6H_TYPELESS - 1)), "format before BC6H is not BC");
    CHECK(!narrow_sparse_is_bc_format((DXGI_FORMAT)(DXGI_FORMAT_BC7_UNORM_SRGB + 1)), "format after BC7 is not BC");
}

static void test_promotion_predicate(void)
{
    D3D12_RESOURCE_DESC d;
    narrow_sparse_max_dim = 4;

    d = make_tex_desc(D3D12_RESOURCE_DIMENSION_TEXTURE2D, 4, 4, 3, DXGI_FORMAT_BC7_UNORM_SRGB);
    CHECK(narrow_sparse_should_promote(&d), "4x4 BC7 2D promoted (FH6 building wall case)");

    d = make_tex_desc(D3D12_RESOURCE_DIMENSION_TEXTURE2D, 4, 1024, 11, DXGI_FORMAT_BC1_UNORM);
    CHECK(narrow_sparse_should_promote(&d), "4x1024 narrow BC1 2D promoted");

    d = make_tex_desc(D3D12_RESOURCE_DIMENSION_TEXTURE2D, 512, 4, 10, DXGI_FORMAT_BC3_UNORM);
    CHECK(narrow_sparse_should_promote(&d), "512x4 narrow BC3 2D promoted");

    d = make_tex_desc(D3D12_RESOURCE_DIMENSION_TEXTURE3D, 4, 64, 4, DXGI_FORMAT_BC7_UNORM);
    CHECK(narrow_sparse_should_promote(&d), "4x64 BC7 3D promoted");

    d = make_tex_desc(D3D12_RESOURCE_DIMENSION_TEXTURE2D, 8, 8, 4, DXGI_FORMAT_BC7_UNORM_SRGB);
    CHECK(!narrow_sparse_should_promote(&d), "8x8 BC7 NOT promoted at threshold 4");

    d = make_tex_desc(D3D12_RESOURCE_DIMENSION_TEXTURE2D, 4, 4, 3, DXGI_FORMAT_R8G8B8A8_UNORM);
    CHECK(!narrow_sparse_should_promote(&d), "4x4 RGBA8 NOT promoted");

    d = make_tex_desc(D3D12_RESOURCE_DIMENSION_BUFFER, 4, 1, 1, DXGI_FORMAT_BC7_UNORM);
    CHECK(!narrow_sparse_should_promote(&d), "BUFFER NOT promoted");

    d = make_tex_desc(D3D12_RESOURCE_DIMENSION_TEXTURE1D, 4, 1, 1, DXGI_FORMAT_BC7_UNORM);
    CHECK(!narrow_sparse_should_promote(&d), "TEXTURE1D NOT promoted");

    d = make_tex_desc(D3D12_RESOURCE_DIMENSION_TEXTURE2D, 0, 4, 1, DXGI_FORMAT_BC7_UNORM);
    CHECK(!narrow_sparse_should_promote(&d), "0x4 invalid desc NOT promoted");

    d = make_tex_desc(D3D12_RESOURCE_DIMENSION_TEXTURE2D, 4, 0, 1, DXGI_FORMAT_BC7_UNORM);
    CHECK(!narrow_sparse_should_promote(&d), "4x0 invalid desc NOT promoted");

    CHECK(!narrow_sparse_should_promote(NULL), "NULL desc NOT promoted");

    narrow_sparse_max_dim = 8;
    d = make_tex_desc(D3D12_RESOURCE_DIMENSION_TEXTURE2D, 8, 256, 9, DXGI_FORMAT_BC7_UNORM);
    CHECK(narrow_sparse_should_promote(&d), "8x256 BC7 promoted when threshold is 8");

    narrow_sparse_max_dim = 0;
    d = make_tex_desc(D3D12_RESOURCE_DIMENSION_TEXTURE2D, 4, 4, 3, DXGI_FORMAT_BC7_UNORM_SRGB);
    CHECK(!narrow_sparse_should_promote(&d), "disabled when threshold is 0");

    narrow_sparse_max_dim = NARROW_SPARSE_DEFAULT_MAX_DIM;
}

static void test_hash_set_operations_and_rehash(void)
{
    NarrowSparseResourceSet s = { SRWLOCK_INIT, NULL, 0, 0, 0, 0 };
    UINT_PTR i;
    const UINT_PTR N = 3000;

    // Ignored sentinels
    narrow_sparse_set_insert(&s, NULL);
    narrow_sparse_set_insert(&s, NARROW_SPARSE_TOMBSTONE);
    CHECK(s.live_count == 0 && s.active_count == 0, "sentinels ignored on insert");
    CHECK(!narrow_sparse_set_contains(&s, NULL), "NULL never contained");
    CHECK(!narrow_sparse_set_contains(&s, NARROW_SPARSE_TOMBSTONE), "tombstone never contained");

    // Insert N unique pointers (triggers multiple resizes: 1024 -> 2048 -> 4096 -> 8192)
    for (i = 0; i < N; i++) {
        void *p = (void *)(0x100000u + i * 64u);
        narrow_sparse_set_insert(&s, p);
    }
    CHECK(s.live_count == N && (UINT_PTR)s.active_count == N, "all 3000 pointers inserted");
    CHECK(s.capacity >= 8192, "table resized cleanly above 50% load");

    // Duplicate insert must be idempotent
    narrow_sparse_set_insert(&s, (void *)0x100000u);
    CHECK(s.live_count == N && (UINT_PTR)s.active_count == N, "duplicate insert is idempotent");

    // Verify every entry is found
    int all_found = 1;
    for (i = 0; i < N; i++) {
        void *p = (void *)(0x100000u + i * 64u);
        if (!narrow_sparse_set_contains(&s, p)) { all_found = 0; break; }
    }
    CHECK(all_found, "all 3000 inserted pointers found after resizes");

    // Remove half, verify remaining half still found across tombstones
    for (i = 0; i < N; i += 2) {
        void *p = (void *)(0x100000u + i * 64u);
        narrow_sparse_set_remove(&s, p);
    }
    CHECK(s.live_count == N / 2 && (UINT_PTR)s.active_count == N / 2, "half removed accurately");

    // Double remove must be idempotent
    narrow_sparse_set_remove(&s, (void *)0x100000u);
    CHECK(s.live_count == N / 2 && (UINT_PTR)s.active_count == N / 2, "double remove is idempotent");

    int half_ok = 1;
    for (i = 0; i < N; i++) {
        void *p = (void *)(0x100000u + i * 64u);
        int expected = (i % 2) != 0;
        if (narrow_sparse_set_contains(&s, p) != expected) { half_ok = 0; break; }
    }
    CHECK(half_ok, "odd entries kept and even entries removed across tombstones");

    // Churn insert/remove to verify tombstone cleanup rehash keeps capacity bounded
    SIZE_T cap_before = s.capacity;
    for (i = 0; i < 4000; i++) {
        void *p = (void *)(0x900000u + i * 64u);
        narrow_sparse_set_insert(&s, p);
        narrow_sparse_set_remove(&s, p);
    }
    CHECK(s.capacity == cap_before, "tombstone churn rehashes in place without unbounded growth");

    // Remove remaining entries
    for (i = 1; i < N; i += 2) {
        void *p = (void *)(0x100000u + i * 64u);
        narrow_sparse_set_remove(&s, p);
    }
    CHECK(s.live_count == 0 && s.active_count == 0, "all entries cleanly removed");
    free(s.slots);
}

static void test_com_hooks_and_lifecycle(void)
{
    MockDevice dev;
    MockQueue queue;
    MockResource res0, res1, res2, res_large, res_fallback;
    void *out = NULL;
    HRESULT hr;
    D3D12_RESOURCE_DESC narrow_bc7 = make_tex_desc(D3D12_RESOURCE_DIMENSION_TEXTURE2D, 4, 4, 3, DXGI_FORMAT_BC7_UNORM_SRGB);
    D3D12_RESOURCE_DESC narrow_bc3 = make_tex_desc(D3D12_RESOURCE_DIMENSION_TEXTURE2D, 4, 256, 9, DXGI_FORMAT_BC3_UNORM);
    D3D12_RESOURCE_DESC large_bc7  = make_tex_desc(D3D12_RESOURCE_DIMENSION_TEXTURE2D, 1024, 1024, 11, DXGI_FORMAT_BC7_UNORM_SRGB);
    DXGI_FORMAT castables[2] = { DXGI_FORMAT_BC7_UNORM, DXGI_FORMAT_BC7_UNORM_SRGB };

    memset(&dev, 0, sizeof dev);
    dev.lpVtbl = &mock_dev_vtbl;
    memset(&queue, 0, sizeof queue);

    real_CreateReservedResource = mock_real_CreateReservedResource;
    real_CreateReservedResource1 = mock_real_CreateReservedResource1;
    real_CreateReservedResource2 = mock_real_CreateReservedResource2;
    real_narrow_sparse_UpdateTileMappings = mock_real_UpdateTileMappings;
    real_narrow_sparse_CopyTileMappings = mock_real_CopyTileMappings;

    // 1. CreateReservedResource (Device0) promotes 4x4 BC7
    dev.next_return = mock_res_init(&res0);
    hr = hook_CreateReservedResource((ID3D12Device *)&dev, &narrow_bc7, D3D12_RESOURCE_STATE_COMMON, NULL, &IID_ID3D12Resource, &out);
    CHECK(SUCCEEDED(hr) && out == &res0, "Device0 CreateReservedResource succeeded");
    CHECK(dev.committed_calls == 1 && dev.reserved_calls == 0, "Device0 redirected to CreateCommittedResource");
    CHECK(dev.last_heap_props.Type == D3D12_HEAP_TYPE_DEFAULT, "Device0 used DEFAULT heap");
    CHECK(dev.last_desc.Layout == D3D12_TEXTURE_LAYOUT_UNKNOWN && dev.last_desc.Alignment == 0, "Device0 cleared Layout & Alignment");
    CHECK(narrow_sparse_set_contains(&narrow_sparse_set, &res0), "Device0 promoted resource tracked");
    CHECK(res0.ref == 1, "tracking did not leak an extra COM ref");

    // Tile mapping calls on promoted resource are skipped
    hook_narrow_sparse_UpdateTileMappings((ID3D12CommandQueue *)&queue, (ID3D12Resource *)&res0, 1, NULL, NULL, NULL, 0, NULL, NULL, NULL, D3D12_TILE_MAPPING_FLAG_NONE);
    hook_narrow_sparse_CopyTileMappings((ID3D12CommandQueue *)&queue, (ID3D12Resource *)&res0, NULL, NULL, NULL, NULL, D3D12_TILE_MAPPING_FLAG_NONE);
    CHECK(queue.utm_forwarded == 0 && queue.ctm_forwarded == 0, "tile mappings skipped for promoted resource");

    // 2. CreateReservedResource1 (Device4) promotes 4x256 BC3
    dev.next_return = mock_res_init(&res1);
    hr = hook_CreateReservedResource1((ID3D12Device4 *)&dev, &narrow_bc3, D3D12_RESOURCE_STATE_COMMON, NULL, NULL, &IID_ID3D12Resource, &out);
    CHECK(SUCCEEDED(hr) && out == &res1, "Device4 CreateReservedResource1 succeeded");
    CHECK(dev.committed1_calls == 1 && dev.reserved1_calls == 0, "Device4 redirected to CreateCommittedResource1");
    CHECK(narrow_sparse_set_contains(&narrow_sparse_set, &res1), "Device4 promoted resource tracked");

    // 3. CreateReservedResource2 (Device10, FH6 path) promotes 4x4x1 mips=3 BC7_UNORM_SRGB
    dev.next_return = mock_res_init(&res2);
    hr = hook_CreateReservedResource2((ID3D12Device10 *)&dev, &narrow_bc7, D3D12_BARRIER_LAYOUT_COMMON, NULL, NULL, 2, castables, &IID_ID3D12Resource, &out);
    CHECK(SUCCEEDED(hr) && out == &res2, "Device10 CreateReservedResource2 succeeded");
    CHECK(dev.committed3_calls == 1 && dev.reserved2_calls == 0, "Device10 redirected to CreateCommittedResource3");
    CHECK(dev.last_desc1.Layout == D3D12_TEXTURE_LAYOUT_UNKNOWN && dev.last_desc1.Alignment == 0, "Device10 cleared Layout & Alignment");
    CHECK(dev.last_desc1.Width == 4 && dev.last_desc1.Height == 4 && dev.last_desc1.MipLevels == 3, "Device10 preserved dimensions & mips");
    CHECK(dev.last_layout == D3D12_BARRIER_LAYOUT_COMMON && dev.last_castable_count == 2, "Device10 preserved barrier layout & castables");
    CHECK(narrow_sparse_set_contains(&narrow_sparse_set, &res2), "Device10 promoted resource tracked");

    // 4. Non-promoted 1024x1024 BC7 stays sparse and forwards tile mappings
    dev.next_return = mock_res_init(&res_large);
    hr = hook_CreateReservedResource2((ID3D12Device10 *)&dev, &large_bc7, D3D12_BARRIER_LAYOUT_COMMON, NULL, NULL, 0, NULL, &IID_ID3D12Resource, &out);
    CHECK(SUCCEEDED(hr) && out == &res_large, "large sparse BC7 succeeded");
    CHECK(dev.committed3_calls == 1 && dev.reserved2_calls == 1, "large BC7 passed through to real CreateReservedResource2");
    CHECK(!narrow_sparse_set_contains(&narrow_sparse_set, &res_large), "large BC7 not tracked as promoted");
    hook_narrow_sparse_UpdateTileMappings((ID3D12CommandQueue *)&queue, (ID3D12Resource *)&res_large, 1, NULL, NULL, NULL, 0, NULL, NULL, NULL, D3D12_TILE_MAPPING_FLAG_NONE);
    hook_narrow_sparse_CopyTileMappings((ID3D12CommandQueue *)&queue, (ID3D12Resource *)&res_large, NULL, (ID3D12Resource *)&res_large, NULL, NULL, D3D12_TILE_MAPPING_FLAG_NONE);
    CHECK(queue.utm_forwarded == 1 && queue.ctm_forwarded == 1, "tile mappings forwarded for real sparse resource");

    // 5. Fallback to sparse when CreateCommittedResource3 fails
    dev.fail_committed_hr = E_OUTOFMEMORY;
    dev.next_return = mock_res_init(&res_fallback);
    hr = hook_CreateReservedResource2((ID3D12Device10 *)&dev, &narrow_bc7, D3D12_BARRIER_LAYOUT_COMMON, NULL, NULL, 0, NULL, &IID_ID3D12Resource, &out);
    dev.fail_committed_hr = S_OK;
    CHECK(SUCCEEDED(hr) && out == &res_fallback, "fallback succeeded when committed allocation failed");
    CHECK(dev.committed3_calls == 2 && dev.reserved2_calls == 2, "fell back to real CreateReservedResource2");
    CHECK(!narrow_sparse_set_contains(&narrow_sparse_set, &res_fallback), "fallback sparse resource is NOT tracked as promoted");

    // 6. Release() removes promoted resource when refcount reaches 0
    res0.lpVtbl->AddRef((ID3D12Resource *)&res0);
    CHECK(res0.lpVtbl->Release((ID3D12Resource *)&res0) == 1, "Release to 1 keeps resource alive");
    CHECK(narrow_sparse_set_contains(&narrow_sparse_set, &res0), "still tracked while ref > 0");
    CHECK(res0.lpVtbl->Release((ID3D12Resource *)&res0) == 0 && res0.destroyed == 1, "final Release destroys resource");
    CHECK(!narrow_sparse_set_contains(&narrow_sparse_set, &res0), "final Release evicted resource from tracking set");

    // 7. ABA / stale-pointer eviction: simulate a promoted pointer still in the set whose address
    //    is returned by a non-promoted CreateReservedResource2 call.
    CHECK(narrow_sparse_set_contains(&narrow_sparse_set, &res1), "res1 still in set before ABA test");
    dev.next_return = mock_res_init(&res1);  // address reused for a large sparse texture
    hr = hook_CreateReservedResource2((ID3D12Device10 *)&dev, &large_bc7, D3D12_BARRIER_LAYOUT_COMMON, NULL, NULL, 0, NULL, &IID_ID3D12Resource, &out);
    CHECK(SUCCEEDED(hr) && !narrow_sparse_set_contains(&narrow_sparse_set, &res1), "non-promoted CreateReservedResource2 evicted stale address");
    hook_narrow_sparse_UpdateTileMappings((ID3D12CommandQueue *)&queue, (ID3D12Resource *)&res1, 1, NULL, NULL, NULL, 0, NULL, NULL, NULL, D3D12_TILE_MAPPING_FLAG_NONE);
    CHECK(queue.utm_forwarded == 2, "reused sparse address forwards UpdateTileMappings");

    // Clean up res2
    CHECK(res2.lpVtbl->Release((ID3D12Resource *)&res2) == 0, "res2 released");
    CHECK(narrow_sparse_set.live_count == 0 && narrow_sparse_set.active_count == 0, "tracking set empty after cleanup");
}

static void test_env_init(void)
{
    SetEnvironmentVariableA("HB_TSSHIM_NARROW_SPARSE", "0");
    narrow_sparse_max_dim = NARROW_SPARSE_DEFAULT_MAX_DIM;
    narrow_sparse_init();
    CHECK(narrow_sparse_max_dim == 0, "HB_TSSHIM_NARROW_SPARSE=0 disables");

    SetEnvironmentVariableA("HB_TSSHIM_NARROW_SPARSE", "16");
    narrow_sparse_init();
    CHECK(narrow_sparse_max_dim == 16, "HB_TSSHIM_NARROW_SPARSE=16 sets threshold 16");

    SetEnvironmentVariableA("HB_TSSHIM_NARROW_SPARSE", "-5");
    narrow_sparse_init();
    CHECK(narrow_sparse_max_dim == 0, "negative HB_TSSHIM_NARROW_SPARSE disables");

    SetEnvironmentVariableA("HB_TSSHIM_NARROW_SPARSE", NULL);
    narrow_sparse_max_dim = NARROW_SPARSE_DEFAULT_MAX_DIM;
    narrow_sparse_init();
    CHECK(narrow_sparse_max_dim == 4, "unset env keeps default 4");
}

int main(void)
{
    test_bc_format_classification();
    test_promotion_predicate();
    test_hash_set_operations_and_rehash();
    test_com_hooks_and_lifecycle();
    test_env_init();

    if (tests_failed) {
        fprintf(stderr, "FAILED: %d of %d checks failed\n", tests_failed, tests_run);
        return 1;
    }
    printf("PASS: all %d narrow_sparse checks passed\n", tests_run);
    return 0;
}
