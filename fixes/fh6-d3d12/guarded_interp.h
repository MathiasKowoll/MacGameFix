/* guarded_interp.h: Phase 2C opt-in userspace interpreter integration for fixes/fh6-d3d12/exception_chain.h.
 *
 * Invoked from chain_entry() right after software_exception_chain returns EXCEPTION_CONTINUE_EXECUTION
 * on a guarded function entry trampoline. On by default, in both ways the fix goes in (d3d12-fh6.dll
 * beside the game, fh6-plugin.dll by NotProton's Game fix row). Switched by:
 *   1. Live override file C:\mgf\interp.txt ("0" or "1", checked every 1 s)
 *   2. Environment variable MGF_FH6_GUARDED_INTERP ("0" turns it off), from the launch options
 * Rosetta only (disabled on ARM64/FEX).
 * MGF_FH6_GUARDED_INTERP_LOG=1 also writes C:\mgf\fh6-interp-<pid>.log; without it no file or
 * directory is created. With the log, each line is followed by the sites that ran most in those
 * seconds, with how many completed and bailed.
 * C:\mgf\interp-sites.txt, read every second like interp.txt, limits which guarded sites are
 * interpreted, by their entry address: lines "only <lo> <hi>" (interpret only sites in [lo, hi))
 * and "skip <lo> <hi>" (never those), in hex, up to GUARDED_FILTER_MAX of them. Two more kinds
 * are for diagnosis: "nocall <lo> <hi>" hands those sites' runs back to real execution at their
 * first native call, and "trace <lo> <hi>" logs those sites' native calls (target and the return
 * address the body pushes) and the rax their completed runs return; "nocallret <lo> <hi>" hands
 * back at a native call whose return address is in [lo, hi), whichever site runs it; "allcalls
 * <lo> <hi>" lets those sites call the protection's own code from the run, as before
 * guarded_target_is_protection. It is how a site
 * whose interpreted result makes the game behave differently is found while the game runs:
 * halve the range until the behaviour follows one site (2026-12-06, FH6's tiled pause screen).
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#ifndef MGF_GUARDED_INTERP_H
#define MGF_GUARDED_INTERP_H

#if defined(__x86_64__) && !defined(__arm64ec__)

#include <stdio.h>
#include "../engine/rosetta-interp/mgf-x64-interp.h"

static volatile LONG guarded_interp_active;
static LONG guarded_interp_env_default;
static LONG guarded_interp_allow_all_addrs;
static LONG guarded_interp_initialized;
static uintptr_t guarded_exe_lo, guarded_exe_hi;

static void guarded_parse_ctrl_file(LONG default_active) {
    LONG desired = default_active;
    FILE *ctrl = fopen("C:\\mgf\\interp.txt", "r");
    if (ctrl) {
        int val = 0;
        if (fscanf(ctrl, "%d", &val) == 1)
            desired = val != 0 ? 1 : 0;
        fclose(ctrl);
    }
    InterlockedExchange(&guarded_interp_active, desired);
}

/* Aggregate diagnostics exported for telemetry logging and automated end-to-end checks. */
LONG64 __mgf_guarded_interp_stats[24];
#define GI_STAT_CALLS        0
#define GI_STAT_COMPLETED    1
#define GI_STAT_BAILOUTS     2
#define GI_STAT_STEPS        3
#define GI_STAT_VEH_CALLS    4
#define GI_STAT_NATIVE_CALLS 5
#define GI_STAT_MAX_DEPTH    6
#define GI_STAT_LAST_RIP     7
/* Indices 8..16 count outcomes by enum mgf_interp_reason (0..8). */

static volatile LONG64 guarded_last_bailout_bytes64;

/* Per-thread interpreter stack and CONTEXT staging slots.
 *
 * Wine's KiUserExceptionDispatcher builds EXCEPTION_RECORD and CONTEXT directly below
 * the faulting guest RSP (only 128 bytes of red zone). Executing a guarded function body
 * or its native call-outs while still inside KiUserExceptionDispatcher would overwrite the
 * live exception frame and corrupt stack cookies. Instead, guarded_interp_try() copies the
 * post-VEH CONTEXT here and lets Wine's NtContinue evacuate KiUserExceptionDispatcher onto
 * a dedicated per-thread host stack, leaving the guest stack completely free. */
#define GUARDED_MAX_NESTED_SLOTS 4
/* Each host stack is its own allocation with a PAGE_NOACCESS page below it, so a handler that
 * needs more faults there and cannot reach a saved CONTEXT or another stack. 64 KiB is not a
 * measured high-water mark of FH6's handler; the end-to-end test's handler uses 40 KiB. */
#define GUARDED_HOST_STACK_SIZE  0x10000u
#define GUARDED_HOST_STACK_GUARD 0x1000u

#define GUARDED_SITE_TABLE_SIZE 4096u
#define GUARDED_SITE_MAX_PROBES 32u
#define GUARDED_WARMUP_HITS     16
#define GUARDED_BAIL_BACKOFF    64
#define GUARDED_USEFUL_WEIGHT   8

/* Per-site hotness and bailout tracking (standard tiered-execution warmup + deopt backoff).
 * Cold one-shot startup/init guarded functions stay on Rosetta (avoiding startup caller-stack
 * checks and fragility), while hot audio/VFS loops activate after GUARDED_WARMUP_HITS calls.
 * A run is useful when it completes, or bails out after saving >= 1 nested VEH trap without
 * having spent the whole step budget. A useful run saves far more (a Rosetta re-translation,
 * 100 us and up) than a bailout costs (the steps up to it), so a site is worth keeping while at
 * least one run in GUARDED_USEFUL_WEIGHT + 1 is useful. It backs off once its bailouts lead
 * GUARDED_USEFUL_WEIGHT times its useful runs by GUARDED_BAIL_BACKOFF: a site that only bails
 * after exactly that many, a site that completes some calls and bails on others never, and a
 * site that was useful once and then only bails after a few more. */
struct guarded_site_entry {
    volatile LONG64 rip;
    volatile LONG   hits;
    volatile LONG   useful;
    volatile LONG   bail;
    /* For the log only: runs since warm-up, how many completed, and where the last bail was. */
    volatile LONG64 runs;
    volatile LONG64 ok;
    volatile LONG64 last_bail;
};

static struct guarded_site_entry guarded_site_table[GUARDED_SITE_TABLE_SIZE];
static volatile LONG guarded_site_count;

/* C:\mgf\interp-sites.txt, as the monitor thread last read it. Two copies: the monitor fills the
 * one not in use and then switches, so a reader never sees one half written; a reader still in
 * the old copy a second later, when it is filled again, is not a case this has to cover. */
#define GUARDED_FILTER_MAX 16
struct guarded_dispatch_ctx {
    void *handler;
    int traced;     /* the run's site is marked "trace" in C:\mgf\interp-sites.txt */
    int all_calls;  /* ... or "allcalls": the protection's own code is called from the run too */
};

enum { GF_SKIP, GF_ONLY, GF_NOCALL, GF_TRACE, GF_NOCALLRET, GF_ALLCALLS };
struct guarded_filter {
    LONG n, n_only;
    struct { int kind; uintptr_t lo, hi; } r[GUARDED_FILTER_MAX];
};
static struct guarded_filter guarded_filters[2];
static volatile LONG guarded_filter_cur = -1;  /* -1: no file */
static char guarded_filter_text[512];          /* the monitor's copy, to log a change */

static int guarded_site_filtered(uintptr_t site) {
    LONG cur = guarded_filter_cur;
    if (cur < 0) return 0;
    const struct guarded_filter *f = &guarded_filters[cur & 1];
    int in_only = 0;
    for (LONG i = 0; i < f->n; i++) {
        if (site < f->r[i].lo || site >= f->r[i].hi) continue;
        if (f->r[i].kind == GF_SKIP) return 1;
        if (f->r[i].kind == GF_ONLY) in_only = 1;
    }
    return f->n_only && !in_only;
}

static int guarded_site_marked(uintptr_t site, int kind) {
    LONG cur = guarded_filter_cur;
    if (cur < 0) return 0;
    const struct guarded_filter *f = &guarded_filters[cur & 1];
    for (LONG i = 0; i < f->n; i++)
        if (f->r[i].kind == kind && site >= f->r[i].lo && site < f->r[i].hi) return 1;
    return 0;
}

/* What "trace" sites did: their native calls by (target, return address), and their results. */
#define GUARDED_TRACE_MAX 64
static struct { volatile LONG64 target, ret, count; } guarded_trace[GUARDED_TRACE_MAX];
static volatile LONG64 guarded_trace_runs, guarded_trace_ok, guarded_trace_last_rax, guarded_trace_last_ret;

static int guarded_ret_marked(uintptr_t ret_rip);

/* Code the copy protection decrypted in memory: its bytes differ from the executable's on disk.
 * The interpreter calls native code with a return address in this DLL (mgf_x64_callout_asm's
 * stub), and some of the protection's own functions look at who called them: FH6's tiled pause
 * screen ran one menu-text function (0x1408d8960) interpreted, and every call of it then made
 * the protection hash again (BCryptCreateHash, ~300 a second, against none run natively), and the
 * screen dropped from 30 to 10 fps. Handing the run back at its call to 0x14351db10, encrypted on
 * disk, stopped it; handing it back at the next call did not (MacGameFix, 2026-12-06). So a run
 * that is about to call such code hands back to real execution at the call: the callee gets its
 * real return address, and the rest of the body runs natively.
 * The answer for each target is kept. Only where the executable sits at its preferred base, where
 * memory and file agree on everything but what the protection rewrote; anywhere else, nothing is
 * classed as the protection's. */
#define GUARDED_PROT_CACHE 2048u
static struct { volatile LONG64 target; volatile LONG verdict; } guarded_prot_cache[GUARDED_PROT_CACHE];
static volatile LONG guarded_prot_count, guarded_prot_state;  /* state: 0 unknown, 1 usable, 2 not */
static HANDLE guarded_prot_file = INVALID_HANDLE_VALUE;
static volatile LONG64 guarded_prot_handbacks;

static int guarded_prot_setup(void) {
    LONG st = guarded_prot_state;
    if (st) return st == 1;
    IMAGE_NT_HEADERS *nt = guarded_exe_lo ? RtlImageNtHeader((PVOID)guarded_exe_lo) : NULL;
    WCHAR path[MAX_PATH];
    HANDLE h = INVALID_HANDLE_VALUE;
    if (nt && nt->OptionalHeader.ImageBase == (ULONGLONG)guarded_exe_lo &&
        GetModuleFileNameW(NULL, path, MAX_PATH) && GetLastError() != ERROR_INSUFFICIENT_BUFFER)
        h = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                        NULL, OPEN_EXISTING, 0, NULL);
    if (h != INVALID_HANDLE_VALUE &&
        InterlockedCompareExchangePointer((PVOID *)&guarded_prot_file, h, INVALID_HANDLE_VALUE) != INVALID_HANDLE_VALUE)
        CloseHandle(h);  /* another thread got there first */
    InterlockedCompareExchange(&guarded_prot_state, guarded_prot_file != INVALID_HANDLE_VALUE ? 1 : 2, 0);
    return guarded_prot_state == 1;
}

/* 1 if the 16 bytes at target, inside the executable, differ from the file's. */
static int guarded_prot_compare(uintptr_t target) {
    IMAGE_NT_HEADERS *nt = RtlImageNtHeader((PVOID)guarded_exe_lo);
    IMAGE_SECTION_HEADER *sec = IMAGE_FIRST_SECTION(nt);
    DWORD rva = (DWORD)(target - guarded_exe_lo);
    for (WORD i = 0; i < nt->FileHeader.NumberOfSections; i++, sec++) {
        if (rva < sec->VirtualAddress || rva - sec->VirtualAddress + 16 > sec->SizeOfRawData) continue;
        uint8_t disk[16];
        DWORD got = 0;
        OVERLAPPED ov;
        memset(&ov, 0, sizeof(ov));
        ov.Offset = sec->PointerToRawData + (rva - sec->VirtualAddress);
        if (!ReadFile(guarded_prot_file, disk, sizeof(disk), &got, &ov) || got != sizeof(disk)) return 0;
        return memcmp(disk, (const void *)target, sizeof(disk)) != 0;
    }
    return 0;
}

static int guarded_target_is_protection(uintptr_t target) {
    if (!guarded_exe_lo || target < guarded_exe_lo || target + 16 > guarded_exe_hi) return 0;
    uint32_t h = (uint32_t)((target >> 4) ^ (target >> 17)) & (GUARDED_PROT_CACHE - 1u);
    for (uint32_t i = 0; i < 16; i++) {
        uint32_t k = (h + i) & (GUARDED_PROT_CACHE - 1u);
        LONG64 t = guarded_prot_cache[k].target;
        if (t == (LONG64)target) {
            LONG v = guarded_prot_cache[k].verdict;
            if (v) return v == 2;
            break;  /* being filled by another thread: work it out again */
        }
        if (t == 0) break;
    }
    DWORD saved_err = GetLastError();
    int prot = guarded_prot_setup() && guarded_prot_compare(target);
    SetLastError(saved_err);
    for (uint32_t i = 0; i < 16; i++) {
        uint32_t k = (h + i) & (GUARDED_PROT_CACHE - 1u);
        LONG64 t = guarded_prot_cache[k].target;
        if (t == 0) t = InterlockedCompareExchange64(&guarded_prot_cache[k].target, (LONG64)target, 0);
        if (t == 0 || t == (LONG64)target) {
            if (InterlockedCompareExchange(&guarded_prot_cache[k].verdict, prot ? 2 : 1, 0) == 0 && prot)
                InterlockedIncrement(&guarded_prot_count);
            break;
        }
    }
    return prot;
}

static int guarded_callout_hook(uintptr_t target, uintptr_t ret_rip, int is_tail, void *user) {
    const struct guarded_dispatch_ctx *dctx = (const struct guarded_dispatch_ctx *)user;
    if (!is_tail && !dctx->all_calls && guarded_target_is_protection(target)) {
        InterlockedIncrement64(&guarded_prot_handbacks);
        return 1;
    }
    if (!dctx->traced) return guarded_ret_marked(ret_rip);
    for (unsigned i = 0; i < GUARDED_TRACE_MAX; i++) {
        LONG64 t = guarded_trace[i].target;
        if (t == 0 && InterlockedCompareExchange64(&guarded_trace[i].target, (LONG64)target, 0) == 0) {
            guarded_trace[i].ret = (LONG64)ret_rip;
            t = (LONG64)target;
        }
        if (t == (LONG64)target && guarded_trace[i].ret == (LONG64)ret_rip) {
            InterlockedIncrement64(&guarded_trace[i].count);
            break;
        }
    }
    return guarded_ret_marked(ret_rip);
}

static int guarded_ret_marked(uintptr_t ret_rip) {
    LONG cur = guarded_filter_cur;
    if (cur < 0) return 0;
    const struct guarded_filter *f = &guarded_filters[cur & 1];
    for (LONG i = 0; i < f->n; i++)
        if (f->r[i].kind == GF_NOCALLRET && ret_rip >= f->r[i].lo && ret_rip < f->r[i].hi) return 1;
    return 0;
}

/* Reads the file into the copy not in use and switches to it; returns 1 if its text changed. */
static int guarded_parse_filter_file(void) {
    char text[sizeof(guarded_filter_text)];
    size_t len = 0;
    FILE *fp = fopen("C:\\mgf\\interp-sites.txt", "r");
    if (fp) {
        len = fread(text, 1, sizeof(text) - 1, fp);
        fclose(fp);
    }
    text[len] = 0;
    if (!fp) {
        int changed = guarded_filter_cur >= 0;
        InterlockedExchange(&guarded_filter_cur, -1);
        guarded_filter_text[0] = 0;
        return changed;
    }
    if (guarded_filter_cur >= 0 && !strcmp(text, guarded_filter_text)) return 0;
    memcpy(guarded_filter_text, text, len + 1);
    LONG next = guarded_filter_cur < 0 ? 0 : (guarded_filter_cur + 1) & 1;
    struct guarded_filter *f = &guarded_filters[next];
    f->n = f->n_only = 0;
    char *line = text;
    while (line && *line && f->n < GUARDED_FILTER_MAX) {
        char *end = strchr(line, '\n');
        if (end) *end = 0;
        char kind[16];
        unsigned long long lo = 0, hi = 0;
        int k = -1;
        if (sscanf(line, "%15s %llx %llx", kind, &lo, &hi) == 3 && lo < hi)
            k = !strcmp(kind, "skip") ? GF_SKIP : !strcmp(kind, "only") ? GF_ONLY :
                !strcmp(kind, "nocall") ? GF_NOCALL : !strcmp(kind, "trace") ? GF_TRACE :
                !strcmp(kind, "nocallret") ? GF_NOCALLRET : !strcmp(kind, "allcalls") ? GF_ALLCALLS : -1;
        if (k >= 0) {
            f->r[f->n].kind = k;
            f->r[f->n].lo = (uintptr_t)lo;
            f->r[f->n].hi = (uintptr_t)hi;
            if (k == GF_ONLY) f->n_only++;
            f->n++;
        }
        line = end ? end + 1 : NULL;
    }
    InterlockedExchange(&guarded_filter_cur, next);
    return 1;
}

static int guarded_site_backed_off(const struct guarded_site_entry *e) {
    return (LONG64)e->bail - (LONG64)e->useful * GUARDED_USEFUL_WEIGHT >= GUARDED_BAIL_BACKOFF;
}

/* A useful run. Counted only while the site is within reach of backing off, so it cannot wrap. */
static void guarded_site_credit(struct guarded_site_entry *e) {
    if ((LONG64)e->useful * GUARDED_USEFUL_WEIGHT - (LONG64)e->bail < 0x100000)
        InterlockedIncrement(&e->useful);
}

/* Read-only lookup used as a zero-syscall fast-reject for already backed-off sites. A site
 * whose GUARDED_SITE_MAX_PROBES slots are all taken by others is never recorded or interpreted. */
static struct guarded_site_entry *guarded_lookup_site(uintptr_t fault_rip) {
    uint32_t h = (uint32_t)(((uint64_t)fault_rip >> 4) ^ ((uint64_t)fault_rip >> 16));
    for (uint32_t i = 0; i < GUARDED_SITE_MAX_PROBES; i++) {
        struct guarded_site_entry *e = &guarded_site_table[(h + i) & (GUARDED_SITE_TABLE_SIZE - 1u)];
        LONG64 cur = e->rip;
        if (cur == 0)
            return NULL;
        if (cur == (LONG64)fault_rip)
            return e;
    }
    return NULL;
}

static struct guarded_site_entry *guarded_find_site(uintptr_t fault_rip) {
    uint32_t h = (uint32_t)(((uint64_t)fault_rip >> 4) ^ ((uint64_t)fault_rip >> 16));
    for (uint32_t i = 0; i < GUARDED_SITE_MAX_PROBES; i++) {
        struct guarded_site_entry *e = &guarded_site_table[(h + i) & (GUARDED_SITE_TABLE_SIZE - 1u)];
        LONG64 cur = e->rip;
        if (cur == 0) {
            cur = InterlockedCompareExchange64(&e->rip, (LONG64)fault_rip, 0);
            if (cur == 0) {
                InterlockedIncrement(&guarded_site_count);
                return e;
            }
        }
        if (cur == (LONG64)fault_rip)
            return e;
    }
    return NULL;
}

/* Read-mostly cache of MEM_IMAGE regions inside the main executable. Caching them avoids
 * repeated NtQueryVirtualMemory (and Wine virtual_mutex) acquisitions on every guarded call.
 * Main PE sections never unmap, but VirtualProtect can change a region's protection or split
 * it: the monitor thread asks again for every cached region each second, and the first one
 * that differs switches the cache off for the rest of the process (guarded_image_cache_off).
 * Without the monitor thread nothing checks it, so it stays off.
 * Entries [0, guarded_image_cache_count) are complete and never change. */
#define GUARDED_IMAGE_CACHE_SIZE 64u

struct guarded_image_region {
    uintptr_t lo;
    uintptr_t hi;
    uint8_t   can_read;
    uint8_t   can_write;
    uint8_t   can_exec;
};

static struct guarded_image_region guarded_image_cache[GUARDED_IMAGE_CACHE_SIZE];
static volatile LONG guarded_image_cache_count;
static volatile LONG guarded_image_cache_lock;
static volatile LONG guarded_image_cache_off = 1;

struct guarded_run_slot {
    CONTEXT                   ctx;
    uintptr_t                 fault_rip;
    void                     *handler;
    volatile int32_t         *depth_ptr;
    struct guarded_site_entry *site;
    DWORD                     saved_last_error;
};

struct guarded_tls_state {
    volatile int32_t        depth;
    uint32_t                pad[3];
    struct guarded_run_slot slots[GUARDED_MAX_NESTED_SLOTS];
    uint8_t                *host_stacks[GUARDED_MAX_NESTED_SLOTS];  /* each allocated at its first use */
};

/* A fiber-local slot, for its callback: the state is freed when the thread (or fiber) ends. */
static volatile DWORD guarded_tls_index = FLS_OUT_OF_INDEXES;

static void WINAPI guarded_tls_free(void *block) {
    struct guarded_tls_state *tls = (struct guarded_tls_state *)block;
    if (!tls) return;
    for (unsigned i = 0; i < GUARDED_MAX_NESTED_SLOTS; i++)
        if (tls->host_stacks[i]) VirtualFree(tls->host_stacks[i], 0, MEM_RELEASE);
    VirtualFree(tls, 0, MEM_RELEASE);
}

static struct guarded_tls_state *guarded_get_tls(void) {
    DWORD saved_err = GetLastError();
    DWORD idx = guarded_tls_index;
    if (idx == FLS_OUT_OF_INDEXES) {
        DWORD fresh = FlsAlloc(guarded_tls_free);
        if (fresh == FLS_OUT_OF_INDEXES) {
            SetLastError(saved_err);
            return NULL;
        }
        DWORD prev = (DWORD)InterlockedCompareExchange((volatile LONG *)&guarded_tls_index,
                                                       (LONG)fresh, (LONG)FLS_OUT_OF_INDEXES);
        if (prev != FLS_OUT_OF_INDEXES) {
            FlsFree(fresh);
            idx = prev;
        } else {
            idx = fresh;
        }
    }
    struct guarded_tls_state *tls = (struct guarded_tls_state *)FlsGetValue(idx);
    if (!tls) {
        tls = (struct guarded_tls_state *)VirtualAlloc(NULL, sizeof(*tls),
                                                       MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
        if (tls && !FlsSetValue(idx, tls)) {
            VirtualFree(tls, 0, MEM_RELEASE);
            tls = NULL;
        }
    }
    SetLastError(saved_err);
    return tls;
}

/* The top of nested run idx's host stack, allocated above a PAGE_NOACCESS page; 0 if it cannot be. */
static uintptr_t guarded_host_stack_top(struct guarded_tls_state *tls, int32_t idx) {
    uint8_t *mem = tls->host_stacks[idx];
    if (!mem) {
        DWORD saved_err = GetLastError();
        mem = (uint8_t *)VirtualAlloc(NULL, GUARDED_HOST_STACK_GUARD + GUARDED_HOST_STACK_SIZE,
                                      MEM_RESERVE, PAGE_NOACCESS);
        if (mem && !VirtualAlloc(mem + GUARDED_HOST_STACK_GUARD, GUARDED_HOST_STACK_SIZE,
                                 MEM_COMMIT, PAGE_READWRITE)) {
            VirtualFree(mem, 0, MEM_RELEASE);
            mem = NULL;
        }
        SetLastError(saved_err);
        if (!mem) return 0;
        tls->host_stacks[idx] = mem;
    }
    return (uintptr_t)(mem + GUARDED_HOST_STACK_GUARD + GUARDED_HOST_STACK_SIZE) & ~(uintptr_t)15u;
}

/* An exception the vectored handlers did not handle is about to be unwound: see
 * mgf_x64_abandon_callouts. The runs it drops no longer hold this thread's run slots. */
static void guarded_interp_abandon(void) {
    if (!mgf_x64_abandon_callouts()) return;
    DWORD idx = guarded_tls_index;
    if (idx == FLS_OUT_OF_INDEXES) return;
    DWORD saved_err = GetLastError();
    struct guarded_tls_state *tls = (struct guarded_tls_state *)FlsGetValue(idx);
    SetLastError(saved_err);
    if (tls) tls->depth = 0;
}


static int guarded_dispatch_veh_cb(EXCEPTION_RECORD *rec, CONTEXT *ctx, void *user) {
    struct guarded_dispatch_ctx *dctx = (struct guarded_dispatch_ctx *)user;
    EXCEPTION_POINTERS ptrs = { rec, ctx };
    return chain_thunk(&ptrs, dctx->handler) == EXCEPTION_CONTINUE_EXECUTION ? 1 : 0;
}

static int guarded_query_page_cb(uintptr_t page_addr, uint8_t *can_read, uint8_t *can_write,
                                 uint8_t *can_exec, void *user) {
    MEMORY_BASIC_INFORMATION mbi;
    (void)user;
    if (NtQueryVirtualMemory(GetCurrentProcess(), (PVOID)page_addr, MemoryBasicInformation,
                             &mbi, sizeof(mbi), NULL) != 0)
        return 0;
    if (mbi.State != MEM_COMMIT || (mbi.Protect & (PAGE_GUARD | PAGE_NOACCESS)))
        return 0;
    DWORD prot = mbi.Protect & 0xffu;
    *can_read = (prot == PAGE_READONLY || prot == PAGE_READWRITE || prot == PAGE_WRITECOPY ||
                 prot == PAGE_EXECUTE_READ || prot == PAGE_EXECUTE_READWRITE ||
                 prot == PAGE_EXECUTE_WRITECOPY) ? 1 : 0;
    *can_write = (prot == PAGE_READWRITE || prot == PAGE_WRITECOPY ||
                  prot == PAGE_EXECUTE_READWRITE || prot == PAGE_EXECUTE_WRITECOPY) ? 1 : 0;
    *can_exec = (prot == PAGE_EXECUTE || prot == PAGE_EXECUTE_READ ||
                 prot == PAGE_EXECUTE_READWRITE || prot == PAGE_EXECUTE_WRITECOPY) ? 1 : 0;
    return *can_read;
}

/* The uniform-protection region around addr, from NtQueryVirtualMemory; 0 if it is not readable. */
static int guarded_query_region(uintptr_t addr, uintptr_t *out_lo, uintptr_t *out_hi,
                                uint8_t *can_read, uint8_t *can_write, uint8_t *can_exec,
                                uint8_t *is_image) {
    MEMORY_BASIC_INFORMATION mbi;
    if (NtQueryVirtualMemory(GetCurrentProcess(), (PVOID)addr, MemoryBasicInformation,
                             &mbi, sizeof(mbi), NULL) != 0)
        return 0;
    if (mbi.State != MEM_COMMIT || (mbi.Protect & (PAGE_GUARD | PAGE_NOACCESS)))
        return 0;
    DWORD prot = mbi.Protect & 0xffu;
    *can_read = (prot == PAGE_READONLY || prot == PAGE_READWRITE || prot == PAGE_WRITECOPY ||
                 prot == PAGE_EXECUTE_READ || prot == PAGE_EXECUTE_READWRITE ||
                 prot == PAGE_EXECUTE_WRITECOPY) ? 1 : 0;
    *can_write = (prot == PAGE_READWRITE || prot == PAGE_WRITECOPY ||
                  prot == PAGE_EXECUTE_READWRITE || prot == PAGE_EXECUTE_WRITECOPY) ? 1 : 0;
    *can_exec = (prot == PAGE_EXECUTE || prot == PAGE_EXECUTE_READ ||
                 prot == PAGE_EXECUTE_READWRITE || prot == PAGE_EXECUTE_WRITECOPY) ? 1 : 0;
    *is_image = (mbi.Type == MEM_IMAGE) ? 1 : 0;
    *out_lo = (uintptr_t)mbi.BaseAddress;
    *out_hi = *out_lo + mbi.RegionSize;
    return *out_hi > *out_lo && *can_read;
}

static int guarded_query_region_cb(uintptr_t addr, uintptr_t *out_lo, uintptr_t *out_hi,
                                   uint8_t *can_read, uint8_t *can_write, uint8_t *can_exec,
                                   uint8_t *is_image, void *user) {
    int in_exe = guarded_exe_lo && addr >= guarded_exe_lo && addr < guarded_exe_hi;
    (void)user;
    if (in_exe && !guarded_image_cache_off) {
        LONG count = guarded_image_cache_count;
        for (LONG i = 0; i < count; i++) {
            const struct guarded_image_region *r = &guarded_image_cache[i];
            if (addr >= r->lo && addr < r->hi) {
                *out_lo = r->lo;
                *out_hi = r->hi;
                *can_read = r->can_read;
                *can_write = r->can_write;
                *can_exec = r->can_exec;
                *is_image = 1;
                return r->can_read;
            }
        }
    }

    if (!guarded_query_region(addr, out_lo, out_hi, can_read, can_write, can_exec, is_image))
        return 0;

    /* One writer at a time, and a thread that finds the lock taken does not wait for it. */
    if (in_exe && *is_image && *out_lo >= guarded_exe_lo && *out_hi <= guarded_exe_hi &&
        !guarded_image_cache_off && guarded_image_cache_count < (LONG)GUARDED_IMAGE_CACHE_SIZE &&
        InterlockedCompareExchange(&guarded_image_cache_lock, 1, 0) == 0) {
        LONG count = guarded_image_cache_count, i;
        for (i = 0; i < count; i++)
            if (guarded_image_cache[i].lo == *out_lo && guarded_image_cache[i].hi == *out_hi) break;
        if (i == count && count < (LONG)GUARDED_IMAGE_CACHE_SIZE) {
            struct guarded_image_region *dst = &guarded_image_cache[count];
            dst->lo = *out_lo;
            dst->hi = *out_hi;
            dst->can_read = *can_read;
            dst->can_write = *can_write;
            dst->can_exec = *can_exec;
            InterlockedExchange(&guarded_image_cache_count, count + 1);
        }
        InterlockedExchange(&guarded_image_cache_lock, 0);
    }
    return 1;
}

/* The monitor thread's check, once a second: every cached region as NtQueryVirtualMemory gives
 * it now. A region whose bounds or protection changed switches the cache off for good. */
static void guarded_image_cache_validate(void) {
    LONG count = guarded_image_cache_count;
    if (guarded_image_cache_off) return;
    for (LONG i = 0; i < count; i++) {
        const struct guarded_image_region *r = &guarded_image_cache[i];
        uintptr_t lo = 0, hi = 0;
        uint8_t can_read = 0, can_write = 0, can_exec = 0, is_image = 0;
        if (!guarded_query_region(r->lo, &lo, &hi, &can_read, &can_write, &can_exec, &is_image) ||
            lo != r->lo || hi != r->hi || can_read != r->can_read || can_write != r->can_write ||
            can_exec != r->can_exec || !is_image) {
            InterlockedExchange(&guarded_image_cache_off, 1);
            return;
        }
    }
}

static __attribute__((used, noreturn, noinline))
void guarded_interp_run_trampoline(struct guarded_run_slot *slot) {
    /* Running on the dedicated per-thread host stack; KiUserExceptionDispatcher has unwound. */
    SetLastError(slot->saved_last_error);

    NT_TIB *tib = (NT_TIB *)NtCurrentTeb();
    struct guarded_dispatch_ctx dctx = { slot->handler, 0, 0 };
    struct mgf_interp_callbacks cb;
    cb.dispatch_veh = guarded_dispatch_veh_cb;
    cb.query_page = guarded_query_page_cb;
    cb.query_region = guarded_query_region_cb;
    cb.stack_limit = (uintptr_t)tib->StackLimit;
    cb.stack_base = (uintptr_t)tib->StackBase;
    int traced = guarded_site_marked(slot->fault_rip, GF_TRACE);
    dctx.traced = traced;
    dctx.all_calls = guarded_site_marked(slot->fault_rip, GF_ALLCALLS);
    cb.on_callout = guarded_callout_hook;
    cb.bail_on_callout = guarded_site_marked(slot->fault_rip, GF_NOCALL);
    uint64_t entry_ret = 0;
    if (traced) memcpy(&entry_ret, (void *)(uintptr_t)slot->ctx.Rsp, 8);

    struct mgf_interp_stats stats;
    int completed = mgf_x64_interp_run(&slot->ctx, slot->fault_rip,
                                       guarded_exe_lo, guarded_exe_hi,
                                       &cb, &dctx, &stats);
    if (traced) {
        InterlockedIncrement64(&guarded_trace_runs);
        if (completed) {
            InterlockedIncrement64(&guarded_trace_ok);
            InterlockedExchange64(&guarded_trace_last_rax, (LONG64)slot->ctx.Rax);
            InterlockedExchange64(&guarded_trace_last_ret, (LONG64)entry_ret);
        }
    }

    if (completed || stats.reason != MGF_REASON_NOT_GUARDED) {
        InterlockedIncrement64(&__mgf_guarded_interp_stats[GI_STAT_CALLS]);
        InterlockedAdd64(&__mgf_guarded_interp_stats[GI_STAT_STEPS], stats.steps);
        InterlockedAdd64(&__mgf_guarded_interp_stats[GI_STAT_VEH_CALLS], stats.veh_calls);
        InterlockedAdd64(&__mgf_guarded_interp_stats[GI_STAT_NATIVE_CALLS], stats.native_calls);
        if (stats.reason <= MGF_REASON_VEH_TRANSITION)
            InterlockedIncrement64(&__mgf_guarded_interp_stats[8 + stats.reason]);
        if (slot->site) InterlockedIncrement64(&slot->site->runs);
        if (completed) {
            InterlockedIncrement64(&__mgf_guarded_interp_stats[GI_STAT_COMPLETED]);
            if (slot->site) {
                guarded_site_credit(slot->site);
                InterlockedIncrement64(&slot->site->ok);
            }
        } else {
            LONG64 packed_bytes = 0;
            memcpy(&packed_bytes, stats.bailout_bytes, sizeof(packed_bytes));
            InterlockedIncrement64(&__mgf_guarded_interp_stats[GI_STAT_BAILOUTS]);
            if (slot->site) {
                /* A run that spent the whole step budget cost more than the traps it saved. */
                if (stats.veh_calls > 0 && stats.reason != MGF_REASON_BUDGET)
                    guarded_site_credit(slot->site);
                InterlockedIncrement(&slot->site->bail);
                InterlockedExchange64(&slot->site->last_bail, (LONG64)stats.bailout_rip);
            }
            InterlockedExchange64(&__mgf_guarded_interp_stats[GI_STAT_LAST_RIP], (LONG64)stats.bailout_rip);
            InterlockedExchange64(&guarded_last_bailout_bytes64, packed_bytes);
        }
        if ((LONG64)stats.max_depth > __mgf_guarded_interp_stats[GI_STAT_MAX_DEPTH])
            InterlockedExchange64(&__mgf_guarded_interp_stats[GI_STAT_MAX_DEPTH], (LONG64)stats.max_depth);
    }

    mgf_x64_resume_ctx_asm(&slot->ctx, slot->depth_ptr);
}

extern void guarded_interp_trampoline_asm(void);
__asm__(
    ".text\n\t"
    ".p2align 4\n"
    "guarded_interp_trampoline_asm:\n\t"
    "cld\n\t"
    "subq $32, %rsp\n\t"
    "call guarded_interp_run_trampoline\n\t"
);

static void guarded_interp_try(EXCEPTION_POINTERS *ptrs, void *handler, uintptr_t fault_rip) {
    if (!InterlockedCompareExchange(&guarded_interp_active, 0, 0))
        return;
    if (!guarded_interp_allow_all_addrs) {
        if (!guarded_exe_lo || fault_rip < guarded_exe_lo || fault_rip >= guarded_exe_hi)
            return;
    }
    if (guarded_site_filtered(fault_rip))
        return;

    /* Fast-reject already backed-off sites with zero syscalls before validating the trampoline. */
    struct guarded_site_entry *known = guarded_lookup_site(fault_rip);
    if (known && guarded_site_backed_off(known) && !guarded_site_marked(fault_rip, GF_TRACE))
        return;

    NT_TIB *tib = (NT_TIB *)NtCurrentTeb();
    struct guarded_dispatch_ctx dctx = { handler, 0, 0 };
    struct mgf_interp_callbacks cb;
    cb.dispatch_veh = guarded_dispatch_veh_cb;
    cb.query_page = guarded_query_page_cb;
    cb.query_region = guarded_query_region_cb;
    cb.stack_limit = (uintptr_t)tib->StackLimit;
    cb.stack_base = (uintptr_t)tib->StackBase;
    cb.on_callout = NULL;
    cb.bail_on_callout = 0;

    if (!mgf_x64_check_entry_trampoline(ptrs->ContextRecord, fault_rip, &cb, &dctx))
        return;

    struct guarded_site_entry *site = known ? known : guarded_find_site(fault_rip);
    if (!site)
        return;
    /* Counted only while warming up, so it cannot wrap. */
    if (site->hits < GUARDED_WARMUP_HITS && InterlockedIncrement(&site->hits) < GUARDED_WARMUP_HITS)
        return;
    if (guarded_site_backed_off(site) && !guarded_site_marked(fault_rip, GF_TRACE))
        return;

    struct guarded_tls_state *tls = guarded_get_tls();
    if (!tls || tls->depth < 0 || tls->depth >= GUARDED_MAX_NESTED_SLOTS)
        return;
    uintptr_t stack_top = guarded_host_stack_top(tls, tls->depth);
    if (!stack_top)
        return;

    int32_t idx = tls->depth++;
    struct guarded_run_slot *slot = &tls->slots[idx];
    slot->ctx = *ptrs->ContextRecord;
    slot->fault_rip = fault_rip;
    slot->handler = handler;
    slot->depth_ptr = &tls->depth;
    slot->site = site;
    slot->saved_last_error = GetLastError();

    ptrs->ContextRecord->Rip = (uint64_t)(uintptr_t)guarded_interp_trampoline_asm;
    ptrs->ContextRecord->Rsp = (uint64_t)stack_top;
    ptrs->ContextRecord->Rcx = (uint64_t)(uintptr_t)slot;
}

static LONG guarded_interp_log;  /* MGF_FH6_GUARDED_INTERP_LOG=1 */

static DWORD WINAPI guarded_interp_monitor(LPVOID unused) {
    FILE *log = NULL;
    char log_path[MAX_PATH];
    unsigned ticks = 0;
    LONG64 prev_calls = 0, prev_steps = 0, prev_veh = 0, prev_native = 0, prev_bail = 0;
    /* Each site's counts at the last line, by its slot in guarded_site_table (a slot keeps its site). */
    static LONG64 prev_runs[GUARDED_SITE_TABLE_SIZE], prev_ok[GUARDED_SITE_TABLE_SIZE];
    int filter_changed = 0;
    (void)unused;

    for (;;) {
        Sleep(1000);
        ticks++;

        /* Live toggle via C:\mgf\interp.txt ("0" or "1"); absent file falls back to env default. */
        guarded_parse_ctrl_file(guarded_interp_env_default);
        LONG desired = InterlockedCompareExchange(&guarded_interp_active, 0, 0);
        if (guarded_parse_filter_file()) filter_changed = 1;

        guarded_image_cache_validate();
        if (!guarded_interp_log) continue;

        /* Flush at 1..5 s during startup so early crashes still leave telemetry, then every 10 s. */
        if (ticks > 5 && ticks % 10 != 0) continue;
        LONG64 calls = __mgf_guarded_interp_stats[GI_STAT_CALLS];
        if (calls == 0 && !log) continue;

        if (!log) {
            CreateDirectoryA("C:\\mgf", NULL);
            snprintf(log_path, sizeof(log_path), "C:\\mgf\\fh6-interp-%lu.log",
                     (unsigned long)GetCurrentProcessId());
            log = fopen(log_path, "w");
            if (log) {
                fprintf(log, "# fh6 guarded interpreter (active=%ld exe=0x%llx..0x%llx)\n",
                        (long)desired, (unsigned long long)guarded_exe_lo, (unsigned long long)guarded_exe_hi);
                fflush(log);
            }
        }
        if (log) {
            LONG64 steps = __mgf_guarded_interp_stats[GI_STAT_STEPS];
            LONG64 veh = __mgf_guarded_interp_stats[GI_STAT_VEH_CALLS];
            LONG64 native = __mgf_guarded_interp_stats[GI_STAT_NATIVE_CALLS];
            LONG64 bail = __mgf_guarded_interp_stats[GI_STAT_BAILOUTS];
            LONG64 last_rip = __mgf_guarded_interp_stats[GI_STAT_LAST_RIP];
            LONG64 packed_bytes = InterlockedCompareExchange64(&guarded_last_bailout_bytes64, 0, 0);
            uint8_t bbytes[8];
            memcpy(bbytes, &packed_bytes, sizeof(bbytes));
            fprintf(log, "10s active=%ld sites=%ld/%u img=%ld%s calls=%lld (+%lld) ok=%lld bail=%lld (+%lld) steps=+%lld veh=+%lld native=+%lld max_d=%lld "
                         "reasons=[ctx:%lld unsup:%lld mem:%lld div:%lld veh:%lld bud:%lld trans:%lld] last_bail=0x%llx [%02x%02x%02x%02x]\n",
                    (long)desired, (long)guarded_site_count, GUARDED_SITE_TABLE_SIZE,
                    (long)guarded_image_cache_count, guarded_image_cache_off ? "(off)" : "",
                    (long long)calls, (long long)(calls - prev_calls),
                    (long long)__mgf_guarded_interp_stats[GI_STAT_COMPLETED],
                    (long long)bail, (long long)(bail - prev_bail),
                    (long long)(steps - prev_steps), (long long)(veh - prev_veh),
                    (long long)(native - prev_native),
                    (long long)__mgf_guarded_interp_stats[GI_STAT_MAX_DEPTH],
                    (long long)__mgf_guarded_interp_stats[8 + MGF_REASON_CTX_INVALID],
                    (long long)__mgf_guarded_interp_stats[8 + MGF_REASON_UNSUPPORTED],
                    (long long)__mgf_guarded_interp_stats[8 + MGF_REASON_MEM_UNSAFE],
                    (long long)__mgf_guarded_interp_stats[8 + MGF_REASON_DIV_FAULT],
                    (long long)__mgf_guarded_interp_stats[8 + MGF_REASON_VEH_DECLINED],
                    (long long)__mgf_guarded_interp_stats[8 + MGF_REASON_BUDGET],
                    (long long)__mgf_guarded_interp_stats[8 + MGF_REASON_VEH_TRANSITION],
                    (unsigned long long)last_rip,
                    bbytes[0], bbytes[1], bbytes[2], bbytes[3]);
            fprintf(log, "  protection code: %ld targets, %lld calls handed back\n",
                    (long)guarded_prot_count, (long long)guarded_prot_handbacks);
            if (filter_changed) {
                fprintf(log, "  sites file: %s\n", guarded_filter_cur < 0 ? "(none)" : guarded_filter_text);
                filter_changed = 0;
            }
            /* The sites that ran most since the last line. */
            enum { TOP = 40 };
            unsigned top[TOP];
            LONG64 top_runs[TOP];
            int ntop = 0;
            for (unsigned i = 0; i < GUARDED_SITE_TABLE_SIZE; i++) {
                const struct guarded_site_entry *e = &guarded_site_table[i];
                if (!e->rip) continue;
                LONG64 d = e->runs - prev_runs[i];
                if (d <= 0) continue;
                int at = ntop < TOP ? ntop++ : TOP;
                if (at == TOP && d <= top_runs[TOP - 1]) continue;
                if (at == TOP) at = TOP - 1;
                while (at > 0 && top_runs[at - 1] < d) { top[at] = top[at - 1]; top_runs[at] = top_runs[at - 1]; at--; }
                top[at] = i; top_runs[at] = d;
            }
            for (int k = 0; k < ntop; k++) {
                const struct guarded_site_entry *e = &guarded_site_table[top[k]];
                LONG64 ok = e->ok - prev_ok[top[k]];
                fprintf(log, "  site 0x%llx runs=+%lld ok=+%lld bail=+%lld last_bail=0x%llx%s\n",
                        (unsigned long long)e->rip, (long long)top_runs[k], (long long)ok,
                        (long long)(top_runs[k] - ok), (unsigned long long)e->last_bail,
                        guarded_site_backed_off(e) ? " (backed off)" : "");
            }
            if (guarded_trace_runs) {
                fprintf(log, "  trace runs=%lld ok=%lld last_rax=0x%llx last_caller=0x%llx\n",
                        (long long)guarded_trace_runs, (long long)guarded_trace_ok,
                        (unsigned long long)guarded_trace_last_rax, (unsigned long long)guarded_trace_last_ret);
                for (unsigned i = 0; i < GUARDED_TRACE_MAX && guarded_trace[i].target; i++)
                    fprintf(log, "  trace call 0x%llx ret=0x%llx count=%lld\n",
                            (unsigned long long)guarded_trace[i].target, (unsigned long long)guarded_trace[i].ret,
                            (long long)guarded_trace[i].count);
            }
            for (unsigned i = 0; i < GUARDED_SITE_TABLE_SIZE; i++) {
                prev_runs[i] = guarded_site_table[i].runs;
                prev_ok[i] = guarded_site_table[i].ok;
            }
            fflush(log);
            prev_calls = calls; prev_steps = steps; prev_veh = veh;
            prev_native = native; prev_bail = bail;
        }
    }
    return 0;
}

static int read_bool_env(const char *name, LONG *out_val) {
    char buf[16];
    DWORD len = GetEnvironmentVariableA(name, buf, sizeof(buf));
    if (len == 0 || len >= sizeof(buf)) return 0;
    if (buf[0] == '0' && buf[1] == '\0') { *out_val = 0; return 1; }
    if (buf[0] == '1' && buf[1] == '\0') { *out_val = 1; return 1; }
    return 0;
}

static void guarded_interp_init(void) {
    if (InterlockedCompareExchange(&guarded_interp_initialized, 1, 0) != 0)
        return;

    /* Rosetta only: never arm on ARM64/FEX. */
    {
        USHORT process_arch = 0, native_arch = 0;
        BOOL (WINAPI *is_wow64_2)(HANDLE, USHORT *, USHORT *) =
            (void *)GetProcAddress(GetModuleHandleA("kernel32.dll"), "IsWow64Process2");
        if (is_wow64_2 && is_wow64_2(GetCurrentProcess(), &process_arch, &native_arch) &&
            native_arch == IMAGE_FILE_MACHINE_ARM64)
            return;
    }

    /* Cache main PE executable bounds once for guarded-site scoping. */
    uintptr_t base = (uintptr_t)chain_teb()->Peb->ImageBaseAddress;
    IMAGE_NT_HEADERS *nt = base ? RtlImageNtHeader((PVOID)base) : NULL;
    if (nt) {
        guarded_exe_lo = base;
        guarded_exe_hi = base + nt->OptionalHeader.SizeOfImage;
    }

    LONG env_val = 1;
    (void)read_bool_env("MGF_FH6_GUARDED_INTERP", &env_val);
    guarded_interp_env_default = env_val;

    LONG allow_all = 0;
    if (read_bool_env("MGF_FH6_GUARDED_INTERP_ALL", &allow_all))
        guarded_interp_allow_all_addrs = allow_all;

    /* Honor C:\mgf\interp.txt immediately at startup before any guarded calls run. */
    guarded_parse_ctrl_file(guarded_interp_env_default);

    LONG want_log = 0;
    if (read_bool_env("MGF_FH6_GUARDED_INTERP_LOG", &want_log))
        guarded_interp_log = want_log;

    /* Start the monitor thread (the 1 s live toggle and image-cache check, and the 10 s log when
     * asked for) unless running a quick probe without it. The image cache is on only with it. */
    LONG no_mon = 0;
    if (!read_bool_env("MGF_FH6_GUARDED_INTERP_NOMON", &no_mon) || !no_mon) {
        // The image cache stays off (MacGameFix, 2026-12-06): checked once a second, it can
        // answer with a protection the game changed since, and the interpreter then reads a page
        // it may not. engine/tests/fh6-exception-chain did that and died; asked each run instead.
        HANDLE thr = CreateThread(NULL, 0, guarded_interp_monitor, NULL, 0, NULL);
        if (thr) CloseHandle(thr);
    }
}

#else
static void guarded_interp_init(void) {}
static void guarded_interp_abandon(void) {}
static void guarded_interp_try(EXCEPTION_POINTERS *ptrs, void *handler, uintptr_t fault_rip) {
    (void)ptrs; (void)handler; (void)fault_rip;
}
#endif

#endif
