/* guarded_interp.h: Phase 2C opt-in userspace interpreter integration for fixes/fh6-d3d12/exception_chain.h.
 *
 * Invoked from chain_entry() right after software_exception_chain returns EXCEPTION_CONTINUE_EXECUTION
 * on a guarded function entry trampoline. Controlled by:
 *   1. Live override file C:\mgf\interp.txt ("0" or "1", checked every 1 s)
 *   2. Environment variable MGF_FH6_GUARDED_INTERP ("0" or "1")
 *   3. NotProton plugin toggle NOTPROTON_MGF_FH6_GUARDED_INTERP_2483190=1 (or un-suffixed)
 * Off unless one of these enables it; the row in fixes/np-plugin-fh6.conf sets 2 and is on by
 * default. Rosetta only (disabled on ARM64/FEX).
 * MGF_FH6_GUARDED_INTERP_LOG=1 also writes C:\mgf\fh6-interp-<pid>.log; without it no file or
 * directory is created.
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
LONG64 __mgf_guarded_interp_stats[16];
#define GI_STAT_CALLS        0
#define GI_STAT_COMPLETED    1
#define GI_STAT_BAILOUTS     2
#define GI_STAT_STEPS        3
#define GI_STAT_VEH_CALLS    4
#define GI_STAT_NATIVE_CALLS 5
#define GI_STAT_MAX_DEPTH    6
#define GI_STAT_LAST_RIP     7
/* Indices 8..15 count outcomes by enum mgf_interp_reason (0..7). */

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
};

static struct guarded_site_entry guarded_site_table[GUARDED_SITE_TABLE_SIZE];
static volatile LONG guarded_site_count;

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

struct guarded_dispatch_ctx {
    void *handler;
};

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
    struct guarded_dispatch_ctx dctx = { slot->handler };
    struct mgf_interp_callbacks cb;
    cb.dispatch_veh = guarded_dispatch_veh_cb;
    cb.query_page = guarded_query_page_cb;
    cb.query_region = guarded_query_region_cb;
    cb.stack_limit = (uintptr_t)tib->StackLimit;
    cb.stack_base = (uintptr_t)tib->StackBase;

    struct mgf_interp_stats stats;
    int completed = mgf_x64_interp_run(&slot->ctx, slot->fault_rip,
                                       guarded_exe_lo, guarded_exe_hi,
                                       &cb, &dctx, &stats);

    if (completed || stats.reason != MGF_REASON_NOT_GUARDED) {
        InterlockedIncrement64(&__mgf_guarded_interp_stats[GI_STAT_CALLS]);
        InterlockedAdd64(&__mgf_guarded_interp_stats[GI_STAT_STEPS], stats.steps);
        InterlockedAdd64(&__mgf_guarded_interp_stats[GI_STAT_VEH_CALLS], stats.veh_calls);
        InterlockedAdd64(&__mgf_guarded_interp_stats[GI_STAT_NATIVE_CALLS], stats.native_calls);
        if (stats.reason < 8)
            InterlockedIncrement64(&__mgf_guarded_interp_stats[8 + stats.reason]);
        if (completed) {
            InterlockedIncrement64(&__mgf_guarded_interp_stats[GI_STAT_COMPLETED]);
            if (slot->site) guarded_site_credit(slot->site);
        } else {
            LONG64 packed_bytes = 0;
            memcpy(&packed_bytes, stats.bailout_bytes, sizeof(packed_bytes));
            InterlockedIncrement64(&__mgf_guarded_interp_stats[GI_STAT_BAILOUTS]);
            if (slot->site) {
                /* A run that spent the whole step budget cost more than the traps it saved. */
                if (stats.veh_calls > 0 && stats.reason != MGF_REASON_BUDGET)
                    guarded_site_credit(slot->site);
                InterlockedIncrement(&slot->site->bail);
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

    /* Fast-reject already backed-off sites with zero syscalls before validating the trampoline. */
    struct guarded_site_entry *known = guarded_lookup_site(fault_rip);
    if (known && guarded_site_backed_off(known))
        return;

    NT_TIB *tib = (NT_TIB *)NtCurrentTeb();
    struct guarded_dispatch_ctx dctx = { handler };
    struct mgf_interp_callbacks cb;
    cb.dispatch_veh = guarded_dispatch_veh_cb;
    cb.query_page = guarded_query_page_cb;
    cb.query_region = guarded_query_region_cb;
    cb.stack_limit = (uintptr_t)tib->StackLimit;
    cb.stack_base = (uintptr_t)tib->StackBase;

    if (!mgf_x64_check_entry_trampoline(ptrs->ContextRecord, fault_rip, &cb, &dctx))
        return;

    struct guarded_site_entry *site = known ? known : guarded_find_site(fault_rip);
    if (!site)
        return;
    /* Counted only while warming up, so it cannot wrap. */
    if (site->hits < GUARDED_WARMUP_HITS && InterlockedIncrement(&site->hits) < GUARDED_WARMUP_HITS)
        return;
    if (guarded_site_backed_off(site))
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
    (void)unused;

    for (;;) {
        Sleep(1000);
        ticks++;

        /* Live toggle via C:\mgf\interp.txt ("0" or "1"); absent file falls back to env default. */
        guarded_parse_ctrl_file(guarded_interp_env_default);
        LONG desired = InterlockedCompareExchange(&guarded_interp_active, 0, 0);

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
                         "reasons=[ctx:%lld unsup:%lld mem:%lld div:%lld veh:%lld bud:%lld] last_bail=0x%llx [%02x%02x%02x%02x]\n",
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
                    (unsigned long long)last_rip,
                    bbytes[0], bbytes[1], bbytes[2], bbytes[3]);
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

    LONG env_val = 0;
    if (!read_bool_env("MGF_FH6_GUARDED_INTERP", &env_val)) {
        if (!read_bool_env("NOTPROTON_MGF_FH6_GUARDED_INTERP_2483190", &env_val))
            (void)read_bool_env("NOTPROTON_MGF_FH6_GUARDED_INTERP", &env_val);
    }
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
        HANDLE thr = CreateThread(NULL, 0, guarded_interp_monitor, NULL, 0, NULL);
        if (thr) {
            InterlockedExchange(&guarded_image_cache_off, 0);
            CloseHandle(thr);
        }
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
