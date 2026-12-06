// narrow_sparse.h: workaround for macOS 27 Metal's sparse block-compressed texture mip bug.
//
// Background (highball-engine#35, root cause diagnosed by ineshd):
// On macOS 27, Apple's Metal driver misreads the smaller mip levels of sparse block-compressed
// (BC1-BC7) textures whose base level is one 4x4 block wide (Width <= 4 or Height <= 4), returning
// zeros or another mip level's data. Forza Horizon 6 allocates 4x4x1 mips=3 BC7_UNORM_SRGB sparse
// textures via ID3D12Device10::CreateReservedResource2 for near-LOD painted building wall shading;
// when those mips read back as zero, buildings flip glossy pitch-black as the camera approaches.
//
// Why promoting to ordinary committed storage is safe:
// - A <= 4 px BC texture is smaller than a single 64 KB standard tile, so every mip lives in the
//   GPU-opaque packed mip tail. Per D3D12 rules, packed mips cannot be populated by raw heap
//   aliasing and must be uploaded via CopyTextureRegion, which works identically on a committed
//   DEFAULT resource.
// - D3DMetal's D3D12Device::GetResourceTiling computes tile geometry from the Metal texture's
//   pixel format, sample count, and mipmap count without requiring the underlying MTLTexture to
//   be sparse, so tiling queries, CopyTextureRegion, SRVs, and barriers continue working unchanged.
// - UpdateTileMappings and CopyTileMappings become no-ops for promoted resources because their
//   storage is already permanently backed.
//
// Lifetime / ABA safety:
// - Promoted resource pointers are stored in an open-addressing hash set protected by an SRWLOCK
//   with an atomic active-count fast path (zero lock overhead when no promoted resources exist).
// - We hook ID3D12Resource::Release once on the promoted resource's vtable to remove entries when
//   refcount reaches 0, AND we defensively evict the returned pointer on every non-promoted
//   CreateReservedResource{,1,2} call so an address recycled on another thread between Release()
//   and removal can never inherit a stale no-op tile-mapping entry.
//
// Configuration:
// - HB_TSSHIM_NARROW_SPARSE=0 disables promotion; a positive integer overrides the max base
//   width/height threshold (default 4, i.e., one 4x4 BC block).
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: GPL-3.0-only
#ifndef MGF_NARROW_SPARSE_H
#define MGF_NARROW_SPARSE_H

#define NARROW_SPARSE_DEFAULT_MAX_DIM 4
#define NARROW_SPARSE_INITIAL_CAPACITY 1024u
#define NARROW_SPARSE_TOMBSTONE ((void *)(UINT_PTR)1)

typedef struct NarrowSparseResourceSet {
    SRWLOCK lock;
    void **slots;
    SIZE_T capacity;        // always a power of 2 once allocated
    SIZE_T live_count;      // active promoted pointers currently in slots
    SIZE_T occupied_count;  // live_count + tombstones (drives rehash/cleanup)
    volatile LONG active_count;  // lock-free fast-path mirror of live_count
} NarrowSparseResourceSet;

static int narrow_sparse_max_dim = NARROW_SPARSE_DEFAULT_MAX_DIM;
static NarrowSparseResourceSet narrow_sparse_set = { SRWLOCK_INIT, NULL, 0, 0, 0, 0 };
static LONG narrow_sparse_promoted_total;
static LONG narrow_sparse_update_tile_skipped;
static LONG narrow_sparse_copy_tile_skipped;
static LONG narrow_sparse_logged_once;

static ULONG (STDMETHODCALLTYPE *real_narrow_sparse_Release)(ID3D12Resource *);
static void (STDMETHODCALLTYPE *real_narrow_sparse_UpdateTileMappings)(
    ID3D12CommandQueue *, ID3D12Resource *, UINT, const D3D12_TILED_RESOURCE_COORDINATE *,
    const D3D12_TILE_REGION_SIZE *, ID3D12Heap *, UINT, const D3D12_TILE_RANGE_FLAGS *,
    const UINT *, const UINT *, D3D12_TILE_MAPPING_FLAGS);
static void (STDMETHODCALLTYPE *real_narrow_sparse_CopyTileMappings)(
    ID3D12CommandQueue *, ID3D12Resource *, const D3D12_TILED_RESOURCE_COORDINATE *,
    ID3D12Resource *, const D3D12_TILED_RESOURCE_COORDINATE *, const D3D12_TILE_REGION_SIZE *,
    D3D12_TILE_MAPPING_FLAGS);

static void narrow_sparse_init(void)
{
    char env_val[16];
    DWORD len = GetEnvironmentVariableA("HB_TSSHIM_NARROW_SPARSE", env_val, sizeof env_val);
    if (len && len < sizeof env_val) {
        int parsed = atoi(env_val);
        narrow_sparse_max_dim = parsed > 0 ? parsed : 0;
    }
}

// BC1-BC5 occupy DXGI_FORMAT 70..84; BC6H-BC7 occupy 94..99. All use 4x4 texel blocks.
static int narrow_sparse_is_bc_format(DXGI_FORMAT format)
{
    return (format >= DXGI_FORMAT_BC1_TYPELESS && format <= DXGI_FORMAT_BC5_SNORM)
        || (format >= DXGI_FORMAT_BC6H_TYPELESS && format <= DXGI_FORMAT_BC7_UNORM_SRGB);
}

// Promote 2D/3D sparse BC textures whose base width or height is at most narrow_sparse_max_dim
// (default 4 px = one 4x4 BC block). Zero-sized invalid descriptors are left untouched so D3DMetal
// returns the standard E_INVALIDARG error.
static int narrow_sparse_should_promote(const D3D12_RESOURCE_DESC *desc)
{
    if (narrow_sparse_max_dim <= 0 || !desc) return 0;
    if (desc->Dimension != D3D12_RESOURCE_DIMENSION_TEXTURE2D
        && desc->Dimension != D3D12_RESOURCE_DIMENSION_TEXTURE3D)
        return 0;
    if (!desc->Width || !desc->Height) return 0;
    if (!narrow_sparse_is_bc_format(desc->Format)) return 0;
    return desc->Width <= (UINT64)narrow_sparse_max_dim || desc->Height <= (UINT)narrow_sparse_max_dim;
}

static SIZE_T narrow_sparse_hash_ptr(const void *ptr)
{
    UINT64 h = (UINT64)(UINT_PTR)ptr;
    h ^= h >> 33;
    h *= 0xff51afd7ed558ccdULL;
    h ^= h >> 33;
    return (SIZE_T)h;
}

// Rebuilds the open-addressing table at new_capacity, clearing accumulated tombstones.
// Caller must hold set->lock exclusively.
static void narrow_sparse_set_rehash_locked(NarrowSparseResourceSet *set, SIZE_T new_capacity)
{
    void **new_slots = calloc(new_capacity, sizeof *new_slots);
    SIZE_T i, mask = new_capacity - 1;
    if (!new_slots) return;
    for (i = 0; i < set->capacity; i++) {
        void *entry = set->slots[i];
        if (entry && entry != NARROW_SPARSE_TOMBSTONE) {
            SIZE_T idx = narrow_sparse_hash_ptr(entry) & mask;
            while (new_slots[idx]) idx = (idx + 1) & mask;
            new_slots[idx] = entry;
        }
    }
    free(set->slots);
    set->slots = new_slots;
    set->capacity = new_capacity;
    set->occupied_count = set->live_count;
}

static void narrow_sparse_set_insert(NarrowSparseResourceSet *set, void *resource)
{
    SIZE_T idx, mask, probes, first_tombstone = ~(SIZE_T)0;
    if (!resource || resource == NARROW_SPARSE_TOMBSTONE) return;
    AcquireSRWLockExclusive(&set->lock);
    if (!set->capacity) {
        narrow_sparse_set_rehash_locked(set, NARROW_SPARSE_INITIAL_CAPACITY);
    } else if ((set->occupied_count + 1) * 2 >= set->capacity) {
        // Double capacity when live entries exceed 25%; otherwise rehash in place to purge tombstones.
        SIZE_T target = set->live_count * 4 >= set->capacity ? set->capacity * 2 : set->capacity;
        narrow_sparse_set_rehash_locked(set, target);
    }
    // Keep at least one empty sentinel slot even if a rehash allocation failed under OOM.
    if (set->capacity && set->occupied_count + 1 < set->capacity) {
        mask = set->capacity - 1;
        idx = narrow_sparse_hash_ptr(resource) & mask;
        for (probes = 0; probes < set->capacity; probes++) {
            void *entry = set->slots[idx];
            if (entry == resource) break;
            if (!entry) {
                if (first_tombstone != ~(SIZE_T)0) {
                    set->slots[first_tombstone] = resource;
                } else {
                    set->slots[idx] = resource;
                    set->occupied_count++;
                }
                set->live_count++;
                InterlockedIncrement(&set->active_count);
                break;
            }
            if (entry == NARROW_SPARSE_TOMBSTONE && first_tombstone == ~(SIZE_T)0)
                first_tombstone = idx;
            idx = (idx + 1) & mask;
        }
    }
    ReleaseSRWLockExclusive(&set->lock);
}

static void narrow_sparse_set_remove(NarrowSparseResourceSet *set, const void *resource)
{
    SIZE_T idx, mask, probes;
    if (!resource || resource == NARROW_SPARSE_TOMBSTONE || !InterlockedCompareExchange(&set->active_count, 0, 0))
        return;
    AcquireSRWLockExclusive(&set->lock);
    if (set->capacity) {
        mask = set->capacity - 1;
        idx = narrow_sparse_hash_ptr(resource) & mask;
        for (probes = 0; probes < set->capacity; probes++) {
            void *entry = set->slots[idx];
            if (!entry) break;
            if (entry == resource) {
                set->slots[idx] = NARROW_SPARSE_TOMBSTONE;
                set->live_count--;
                InterlockedDecrement(&set->active_count);
                break;
            }
            idx = (idx + 1) & mask;
        }
    }
    ReleaseSRWLockExclusive(&set->lock);
}

static int narrow_sparse_set_contains(NarrowSparseResourceSet *set, const void *resource)
{
    SIZE_T idx, mask, probes;
    int found = 0;
    if (!resource || resource == NARROW_SPARSE_TOMBSTONE || !InterlockedCompareExchange(&set->active_count, 0, 0))
        return 0;
    AcquireSRWLockShared(&set->lock);
    if (set->capacity) {
        mask = set->capacity - 1;
        idx = narrow_sparse_hash_ptr(resource) & mask;
        for (probes = 0; probes < set->capacity; probes++) {
            void *entry = set->slots[idx];
            if (!entry) break;
            if (entry == resource) { found = 1; break; }
            idx = (idx + 1) & mask;
        }
    }
    ReleaseSRWLockShared(&set->lock);
    return found;
}

static ULONG STDMETHODCALLTYPE hook_narrow_sparse_Release(ID3D12Resource *resource)
{
    ULONG ref = real_narrow_sparse_Release(resource);
    if (ref == 0) narrow_sparse_set_remove(&narrow_sparse_set, resource);
    return ref;
}

// Records a newly promoted committed resource and hooks ID3D12Resource::Release on its vtable so
// the pointer is removed when its last COM reference drops.
static void narrow_sparse_track_promoted(void *resource_obj, const D3D12_RESOURCE_DESC *desc, const char *entrypoint)
{
    ID3D12Resource *canonical = NULL;
    LONG count;
    if (!resource_obj) return;
    if (SUCCEEDED(((IUnknown *)resource_obj)->lpVtbl->QueryInterface((IUnknown *)resource_obj, &IID_ID3D12Resource, (void **)&canonical)) && canonical) {
        if (canonical->lpVtbl->Release != hook_narrow_sparse_Release) {
            AcquireSRWLockExclusive(&narrow_sparse_set.lock);
            // Only patch if this vtable matches the saved Release implementation (or is the first seen).
            if (!real_narrow_sparse_Release || canonical->lpVtbl->Release == real_narrow_sparse_Release)
                patch_slot((void **)&canonical->lpVtbl->Release, (void *)hook_narrow_sparse_Release, (void **)&real_narrow_sparse_Release);
            ReleaseSRWLockExclusive(&narrow_sparse_set.lock);
        }
        narrow_sparse_set_insert(&narrow_sparse_set, canonical);
        if ((void *)canonical != resource_obj) narrow_sparse_set_insert(&narrow_sparse_set, resource_obj);
        canonical->lpVtbl->Release(canonical);
    } else {
        narrow_sparse_set_insert(&narrow_sparse_set, resource_obj);
    }
    count = InterlockedIncrement(&narrow_sparse_promoted_total);
    if (hb_debug && !InterlockedExchange(&narrow_sparse_logged_once, 1))
        fprintf(stderr, "tsshim: promoted narrow sparse BC texture to committed storage via %s (%llux%ux%u mips=%u fmt=%u; HB_TSSHIM_NARROW_SPARSE=%d)\n",
                entrypoint, (unsigned long long)desc->Width, (unsigned)desc->Height, (unsigned)desc->DepthOrArraySize,
                (unsigned)desc->MipLevels, (unsigned)desc->Format, narrow_sparse_max_dim);
    if (dbg && (count <= 20 || !(count % 100)))
        LOG("narrow sparse BC #%ld promoted via %s: res=%p %llux%ux%u mips=%u fmt=%u",
            (long)count, entrypoint, resource_obj, (unsigned long long)desc->Width, (unsigned)desc->Height,
            (unsigned)desc->DepthOrArraySize, (unsigned)desc->MipLevels, (unsigned)desc->Format);
}

// Defensive ABA cleanup: if a real (non-promoted) reserved resource happens to recycle an address
// that belonged to a recently released promoted resource, evict it before the caller can issue
// UpdateTileMappings on the new sparse texture.
static void narrow_sparse_evict_stale(void *resource_obj)
{
    ID3D12Resource *canonical = NULL;
    if (!resource_obj || !InterlockedCompareExchange(&narrow_sparse_set.active_count, 0, 0)) return;
    narrow_sparse_set_remove(&narrow_sparse_set, resource_obj);
    if (SUCCEEDED(((IUnknown *)resource_obj)->lpVtbl->QueryInterface((IUnknown *)resource_obj, &IID_ID3D12Resource, (void **)&canonical)) && canonical) {
        if ((void *)canonical != resource_obj) narrow_sparse_set_remove(&narrow_sparse_set, canonical);
        canonical->lpVtbl->Release(canonical);
    }
}

static D3D12_HEAP_PROPERTIES narrow_sparse_default_heap_properties(void)
{
    D3D12_HEAP_PROPERTIES heap_props = {
        D3D12_HEAP_TYPE_DEFAULT,
        D3D12_CPU_PAGE_PROPERTY_UNKNOWN,
        D3D12_MEMORY_POOL_UNKNOWN,
        0, 0
    };
    return heap_props;
}

// Converts a reserved texture description (D3D12_TEXTURE_LAYOUT_64KB_UNDEFINED_SWIZZLE) into an
// equivalent committed texture description (UNKNOWN layout, default alignment).
static D3D12_RESOURCE_DESC narrow_sparse_committed_desc(const D3D12_RESOURCE_DESC *reserved_desc)
{
    D3D12_RESOURCE_DESC committed = *reserved_desc;
    committed.Alignment = 0;
    committed.Layout = D3D12_TEXTURE_LAYOUT_UNKNOWN;
    return committed;
}

#ifdef __ID3D12Device10_INTERFACE_DEFINED__
static D3D12_RESOURCE_DESC1 narrow_sparse_committed_desc1(const D3D12_RESOURCE_DESC *reserved_desc)
{
    D3D12_RESOURCE_DESC1 committed;
    memset(&committed, 0, sizeof committed);
    committed.Dimension = reserved_desc->Dimension;
    committed.Alignment = 0;
    committed.Width = reserved_desc->Width;
    committed.Height = reserved_desc->Height;
    committed.DepthOrArraySize = reserved_desc->DepthOrArraySize;
    committed.MipLevels = reserved_desc->MipLevels;
    committed.Format = reserved_desc->Format;
    committed.SampleDesc = reserved_desc->SampleDesc;
    committed.Layout = D3D12_TEXTURE_LAYOUT_UNKNOWN;
    committed.Flags = reserved_desc->Flags;
    return committed;
}
#endif

static void STDMETHODCALLTYPE hook_narrow_sparse_UpdateTileMappings(
    ID3D12CommandQueue *queue, ID3D12Resource *resource, UINT num_regions,
    const D3D12_TILED_RESOURCE_COORDINATE *region_coords, const D3D12_TILE_REGION_SIZE *region_sizes,
    ID3D12Heap *heap, UINT num_ranges, const D3D12_TILE_RANGE_FLAGS *range_flags,
    const UINT *heap_offsets, const UINT *tile_counts, D3D12_TILE_MAPPING_FLAGS flags)
{
    if (resource && narrow_sparse_set_contains(&narrow_sparse_set, resource)) {
        LONG skipped = InterlockedIncrement(&narrow_sparse_update_tile_skipped);
        if (dbg && (skipped <= 10 || !(skipped % 500)))
            LOG("UpdateTileMappings skipped for promoted narrow BC res=%p (%ld total)", (void *)resource, (long)skipped);
        return;
    }
    real_narrow_sparse_UpdateTileMappings(queue, resource, num_regions, region_coords, region_sizes,
                                          heap, num_ranges, range_flags, heap_offsets, tile_counts, flags);
}

static void STDMETHODCALLTYPE hook_narrow_sparse_CopyTileMappings(
    ID3D12CommandQueue *queue, ID3D12Resource *dst_resource, const D3D12_TILED_RESOURCE_COORDINATE *dst_coord,
    ID3D12Resource *src_resource, const D3D12_TILED_RESOURCE_COORDINATE *src_coord,
    const D3D12_TILE_REGION_SIZE *region_size, D3D12_TILE_MAPPING_FLAGS flags)
{
    if ((dst_resource && narrow_sparse_set_contains(&narrow_sparse_set, dst_resource))
        || (src_resource && narrow_sparse_set_contains(&narrow_sparse_set, src_resource))) {
        LONG skipped = InterlockedIncrement(&narrow_sparse_copy_tile_skipped);
        if (dbg && (skipped <= 10 || !(skipped % 500)))
            LOG("CopyTileMappings skipped for promoted narrow BC dst=%p src=%p (%ld total)",
                (void *)dst_resource, (void *)src_resource, (long)skipped);
        return;
    }
    real_narrow_sparse_CopyTileMappings(queue, dst_resource, dst_coord, src_resource, src_coord, region_size, flags);
}

static HRESULT (STDMETHODCALLTYPE *real_CreateReservedResource)(
    ID3D12Device *, const D3D12_RESOURCE_DESC *, D3D12_RESOURCE_STATES, const D3D12_CLEAR_VALUE *, REFIID, void **);
static HRESULT STDMETHODCALLTYPE hook_CreateReservedResource(
    ID3D12Device *dev, const D3D12_RESOURCE_DESC *desc, D3D12_RESOURCE_STATES initial_state,
    const D3D12_CLEAR_VALUE *clear_value, REFIID riid, void **out_resource)
{
    HRESULT hr;
    if (dbg >= 2) log_resource("CreateReservedResource begin", desc, 0);
    if (narrow_sparse_should_promote(desc)) {
        D3D12_HEAP_PROPERTIES heap_props = narrow_sparse_default_heap_properties();
        D3D12_RESOURCE_DESC committed_desc = narrow_sparse_committed_desc(desc);
        hr = dev->lpVtbl->CreateCommittedResource(dev, &heap_props, D3D12_HEAP_FLAG_NONE, &committed_desc,
                                                  initial_state, clear_value, riid, out_resource);
        if (SUCCEEDED(hr)) {
            if (out_resource && *out_resource)
                narrow_sparse_track_promoted(*out_resource, desc, "CreateReservedResource");
            if (dbg >= 2) {
                log_resource("CreateReservedResource promoted", desc, hr);
                LOG("  -> res=%p", out_resource ? *out_resource : NULL);
            }
            return hr;
        }
        if (dbg) LOG("narrow sparse BC promotion via CreateReservedResource failed (hr=0x%08lx), falling back to sparse", (unsigned long)hr);
    }
    hr = real_CreateReservedResource(dev, desc, initial_state, clear_value, riid, out_resource);
    if (SUCCEEDED(hr) && out_resource && *out_resource) narrow_sparse_evict_stale(*out_resource);
    if (dbg >= 2) {
        log_resource("CreateReservedResource done", desc, hr);
        if (desc && desc->Dimension != D3D12_RESOURCE_DIMENSION_BUFFER)
            LOG("  -> res=%p", out_resource ? *out_resource : NULL);
    }
    return hr;
}

static HRESULT (STDMETHODCALLTYPE *real_CreateReservedResource1)(
    ID3D12Device4 *, const D3D12_RESOURCE_DESC *, D3D12_RESOURCE_STATES, const D3D12_CLEAR_VALUE *,
    ID3D12ProtectedResourceSession *, REFIID, void **);
static HRESULT STDMETHODCALLTYPE hook_CreateReservedResource1(
    ID3D12Device4 *dev, const D3D12_RESOURCE_DESC *desc, D3D12_RESOURCE_STATES initial_state,
    const D3D12_CLEAR_VALUE *clear_value, ID3D12ProtectedResourceSession *protected_session,
    REFIID riid, void **out_resource)
{
    HRESULT hr;
    if (dbg >= 2) log_resource("CreateReservedResource1 begin", desc, 0);
    if (narrow_sparse_should_promote(desc)) {
        D3D12_HEAP_PROPERTIES heap_props = narrow_sparse_default_heap_properties();
        D3D12_RESOURCE_DESC committed_desc = narrow_sparse_committed_desc(desc);
        hr = dev->lpVtbl->CreateCommittedResource1(dev, &heap_props, D3D12_HEAP_FLAG_NONE, &committed_desc,
                                                   initial_state, clear_value, protected_session, riid, out_resource);
        if (SUCCEEDED(hr)) {
            if (out_resource && *out_resource)
                narrow_sparse_track_promoted(*out_resource, desc, "CreateReservedResource1");
            if (dbg >= 2) {
                log_resource("CreateReservedResource1 promoted", desc, hr);
                LOG("  -> res=%p", out_resource ? *out_resource : NULL);
            }
            return hr;
        }
        if (dbg) LOG("narrow sparse BC promotion via CreateReservedResource1 failed (hr=0x%08lx), falling back to sparse", (unsigned long)hr);
    }
    hr = real_CreateReservedResource1(dev, desc, initial_state, clear_value, protected_session, riid, out_resource);
    if (SUCCEEDED(hr) && out_resource && *out_resource) narrow_sparse_evict_stale(*out_resource);
    if (dbg >= 2) {
        log_resource("CreateReservedResource1 done", desc, hr);
        if (desc && desc->Dimension != D3D12_RESOURCE_DIMENSION_BUFFER)
            LOG("  -> res=%p", out_resource ? *out_resource : NULL);
    }
    return hr;
}

#ifdef __ID3D12Device10_INTERFACE_DEFINED__
static HRESULT (STDMETHODCALLTYPE *real_CreateReservedResource2)(
    ID3D12Device10 *, const D3D12_RESOURCE_DESC *, D3D12_BARRIER_LAYOUT, const D3D12_CLEAR_VALUE *,
    ID3D12ProtectedResourceSession *, UINT32, DXGI_FORMAT *, REFIID, void **);
static HRESULT STDMETHODCALLTYPE hook_CreateReservedResource2(
    ID3D12Device10 *dev, const D3D12_RESOURCE_DESC *desc, D3D12_BARRIER_LAYOUT initial_layout,
    const D3D12_CLEAR_VALUE *clear_value, ID3D12ProtectedResourceSession *protected_session,
    UINT32 num_castable_formats, DXGI_FORMAT *castable_formats, REFIID riid, void **out_resource)
{
    HRESULT hr;
    if (dbg >= 2) log_resource("CreateReservedResource2 begin", desc, 0);
    if (narrow_sparse_should_promote(desc)) {
        D3D12_HEAP_PROPERTIES heap_props = narrow_sparse_default_heap_properties();
        D3D12_RESOURCE_DESC1 committed_desc = narrow_sparse_committed_desc1(desc);
        hr = dev->lpVtbl->CreateCommittedResource3(dev, &heap_props, D3D12_HEAP_FLAG_NONE, &committed_desc,
                                                   initial_layout, clear_value, protected_session,
                                                   num_castable_formats, castable_formats, riid, out_resource);
        if (SUCCEEDED(hr)) {
            if (out_resource && *out_resource)
                narrow_sparse_track_promoted(*out_resource, desc, "CreateReservedResource2");
            if (dbg >= 2) {
                log_resource("CreateReservedResource2 promoted", desc, hr);
                LOG("  -> res=%p", out_resource ? *out_resource : NULL);
            }
            return hr;
        }
        if (dbg) LOG("narrow sparse BC promotion via CreateReservedResource2 failed (hr=0x%08lx), falling back to sparse", (unsigned long)hr);
    }
    hr = real_CreateReservedResource2(dev, desc, initial_layout, clear_value, protected_session,
                                      num_castable_formats, castable_formats, riid, out_resource);
    if (SUCCEEDED(hr) && out_resource && *out_resource) narrow_sparse_evict_stale(*out_resource);
    if (dbg >= 2) {
        log_resource("CreateReservedResource2 done", desc, hr);
        if (desc && desc->Dimension != D3D12_RESOURCE_DIMENSION_BUFFER)
            LOG("  -> res=%p", out_resource ? *out_resource : NULL);
    }
    return hr;
}
#endif

#endif // MGF_NARROW_SPARSE_H
