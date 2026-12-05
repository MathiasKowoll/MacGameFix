/* guarded_interp.h: Phase 2C opt-in userspace interpreter integration for fixes/fh6-d3d12/exception_chain.h.
 *
 * Invoked from chain_entry() right after software_exception_chain returns EXCEPTION_CONTINUE_EXECUTION
 * on a guarded function entry trampoline. Controlled by:
 *   1. Live override file C:\mgf\interp.txt ("0" or "1", checked every 1 s)
 *   2. Environment variable MGF_FH6_GUARDED_INTERP ("0" or "1")
 *   3. NotProton plugin toggle NOTPROTON_MGF_FH6_GUARDED_INTERP_2483190=1 (or un-suffixed)
 * Default is OFF unless explicitly enabled. Rosetta only (disabled on ARM64/FEX).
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

static uint8_t guarded_last_bailout_bytes[8];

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

static void guarded_interp_try(EXCEPTION_POINTERS *ptrs, void *handler, uintptr_t fault_rip) {
    if (!InterlockedCompareExchange(&guarded_interp_active, 0, 0))
        return;
    if (!guarded_interp_allow_all_addrs) {
        if (!guarded_exe_lo || fault_rip < guarded_exe_lo || fault_rip >= guarded_exe_hi)
            return;
    }

    /* Read committed stack bounds from NT_TIB (%gs:0x08 StackBase, %gs:0x10 StackLimit). */
    NT_TIB *tib = (NT_TIB *)NtCurrentTeb();
    struct guarded_dispatch_ctx dctx = { handler };
    struct mgf_interp_callbacks cb;
    cb.dispatch_veh = guarded_dispatch_veh_cb;
    cb.query_page = guarded_query_page_cb;
    cb.stack_limit = (uintptr_t)tib->StackLimit;
    cb.stack_base = (uintptr_t)tib->StackBase;

    struct mgf_interp_stats stats;
    int completed = mgf_x64_interp_run(ptrs->ContextRecord, fault_rip,
                                       guarded_exe_lo, guarded_exe_hi,
                                       &cb, &dctx, &stats);

    /* Ignore non-guarded resumes (reason == MGF_REASON_NOT_GUARDED) so counters track guarded entries only. */
    if (!completed && stats.reason == MGF_REASON_NOT_GUARDED)
        return;

    InterlockedIncrement64(&__mgf_guarded_interp_stats[GI_STAT_CALLS]);
    InterlockedAdd64(&__mgf_guarded_interp_stats[GI_STAT_STEPS], stats.steps);
    InterlockedAdd64(&__mgf_guarded_interp_stats[GI_STAT_VEH_CALLS], stats.veh_calls);
    InterlockedAdd64(&__mgf_guarded_interp_stats[GI_STAT_NATIVE_CALLS], stats.native_calls);
    if (stats.reason < 8)
        InterlockedIncrement64(&__mgf_guarded_interp_stats[8 + stats.reason]);
    if (completed) {
        InterlockedIncrement64(&__mgf_guarded_interp_stats[GI_STAT_COMPLETED]);
    } else {
        InterlockedIncrement64(&__mgf_guarded_interp_stats[GI_STAT_BAILOUTS]);
        InterlockedExchange64(&__mgf_guarded_interp_stats[GI_STAT_LAST_RIP], (LONG64)stats.bailout_rip);
        memcpy(guarded_last_bailout_bytes, stats.bailout_bytes, sizeof(guarded_last_bailout_bytes));
    }
    if ((LONG64)stats.max_depth > __mgf_guarded_interp_stats[GI_STAT_MAX_DEPTH])
        InterlockedExchange64(&__mgf_guarded_interp_stats[GI_STAT_MAX_DEPTH], (LONG64)stats.max_depth);
}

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
        LONG desired = guarded_interp_env_default;
        FILE *ctrl = fopen("C:\\mgf\\interp.txt", "r");
        if (ctrl) {
            int val = 0;
            if (fscanf(ctrl, "%d", &val) == 1)
                desired = val != 0 ? 1 : 0;
            fclose(ctrl);
        }
        InterlockedExchange(&guarded_interp_active, desired);

        if (ticks % 10 != 0) continue;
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
            fprintf(log, "10s active=%ld calls=%lld (+%lld) ok=%lld bail=%lld (+%lld) steps=+%lld veh=+%lld native=+%lld max_d=%lld "
                         "reasons=[ctx:%lld unsup:%lld mem:%lld div:%lld veh:%lld bud:%lld] last_bail=0x%llx [%02x%02x%02x%02x]\n",
                    (long)desired, (long long)calls, (long long)(calls - prev_calls),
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
                    guarded_last_bailout_bytes[0], guarded_last_bailout_bytes[1],
                    guarded_last_bailout_bytes[2], guarded_last_bailout_bytes[3]);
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
    LONG initial = guarded_interp_env_default;
    FILE *ctrl = fopen("C:\\mgf\\interp.txt", "r");
    if (ctrl) {
        int val = 0;
        if (fscanf(ctrl, "%d", &val) == 1)
            initial = val != 0 ? 1 : 0;
        fclose(ctrl);
    }
    InterlockedExchange(&guarded_interp_active, initial);

    /* Start the 1 s live-toggle / 10 s telemetry monitor thread unless running a quick probe without it. */
    LONG no_mon = 0;
    if (!read_bool_env("MGF_FH6_GUARDED_INTERP_NOMON", &no_mon) || !no_mon) {
        HANDLE thr = CreateThread(NULL, 0, guarded_interp_monitor, NULL, 0, NULL);
        if (thr) CloseHandle(thr);
    }
}

#else
static void guarded_interp_init(void) {}
static void guarded_interp_try(EXCEPTION_POINTERS *ptrs, void *handler, uintptr_t fault_rip) {
    (void)ptrs; (void)handler; (void)fault_rip;
}
#endif

#endif
