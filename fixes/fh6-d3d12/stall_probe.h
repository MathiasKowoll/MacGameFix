// stall_probe: where the game's threads are while it stops submitting frames, for one diagnostic run.
//
// Forza Horizon 6 at rest stops for 115-265 ms every 7-18 s. The frame trace shows no D3D12 call slow in
// those gaps: the render thread submits, and then nobody calls D3D12 until the gap ends. Measured from
// outside the process, one thread runs alone at 100% in user mode with no page faults and no system calls
// while the rest wait (2026-11-15). Which code that thread runs cannot be seen from outside without
// attaching a profiler, so this looks from inside.
//
// MGF_FH6_STALL_PROBE=1 turns it on, and turns the frame trace on with it, because the time of the last
// ExecuteCommandLists is its signal. A thread of its own polls that time every 5 ms. Once the game has
// submitted steadily for three seconds:
// - every 30 s, in a calm moment, it looks at every thread once (CALM), which records where the threads
//   that never move are parked;
// - when 35 ms pass with no submission it looks at every thread once, and then again and again, until
//   submissions resume, at the ones that were neither in a system call nor where they were parked (STALL).
// Looking at a thread is SuspendThread, GetThreadContext, a copy of the top of its stack, ResumeThread.
// Nothing between the suspend and the resume takes a lock the suspended thread could hold: no allocation,
// no output, no loader call. A thread waiting in a system call has its instruction pointer on the ret of
// an ntdll or win32u system call stub; one inside a Unix call has it in the calling library and does not
// move, which is why the calm look is needed to tell a parked thread from one that is computing there.
// GetThreadTimes would name the busy thread directly, but Wine does not implement it on macOS.
//
// C:\mgf\fh6-stall-<pid>.log:
//   M base size name path                       a loaded module, written again when the set changes
//   CALM  qpc filetime threads looked in_syscall sweep_us
//   STALL qpc filetime gap_at_detection_us threads looked in_syscall sweep_us rounds gap_at_end_us resumed
//   P tid rip rsp                               not in a system call, exactly where it was last time
//   R tid us_since_last_submission rip rsp | return addresses found on the stack   first look in a sweep
//   S ...                                       the same, for the repeated looks
// Addresses are module+offset. A stack line lists every value in the top 2 KB of the stack that points
// into an executable section of a module: a superset of the call chain, in stack order.
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: GPL-3.0-or-later
#ifndef MGF_STALL_PROBE_H
#define MGF_STALL_PROBE_H
#include <tlhelp32.h>

#define SP_THREADS 1024
#define SP_MODULES 512
#define SP_SAMPLES 640
#define SP_STACK 256
#define SP_CANDIDATES 24

struct sp_thread { DWORD tid; HANDLE h; DWORD64 rip, rsp; LONG moved; int changed; char seen; };
struct sp_module { DWORD64 base, size, x0[8], x1[8]; int nx; char name[48], path[208]; };
struct sp_sample { LONGLONG qpc; DWORD64 rip, rsp; DWORD tid, nstack; char kind; DWORD64 stack[SP_STACK]; };

static struct sp_thread sp_threads[SP_THREADS]; static int sp_nthreads;
static struct sp_module sp_modules[SP_MODULES]; static int sp_nmodules;
static struct sp_sample *sp_samples; static int sp_nsamples;
static DWORD64 sp_sys_base[2], sp_sys_size[2];
static FILE *sp_file;

static void sp_refresh_threads(void)
{
    HANDLE s = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
    THREADENTRY32 te; DWORD pid = GetCurrentProcessId(), self_tid = GetCurrentThreadId(); int i, n;
    if (s == INVALID_HANDLE_VALUE) return;
    for (i = 0; i < sp_nthreads; i++) sp_threads[i].seen = 0;
    te.dwSize = sizeof te;
    if (Thread32First(s, &te)) do {
        if (te.th32OwnerProcessID != pid || te.th32ThreadID == self_tid) continue;
        for (i = 0; i < sp_nthreads; i++) if (sp_threads[i].tid == te.th32ThreadID) break;
        if (i < sp_nthreads) { sp_threads[i].seen = 1; continue; }
        if (sp_nthreads < SP_THREADS) {
            HANDLE h = OpenThread(THREAD_SUSPEND_RESUME | THREAD_GET_CONTEXT | THREAD_QUERY_INFORMATION, FALSE, te.th32ThreadID);
            if (h) { struct sp_thread *t = &sp_threads[sp_nthreads++]; memset(t, 0, sizeof *t); t->tid = te.th32ThreadID; t->h = h; t->seen = 1; }
        }
    } while (Thread32Next(s, &te));
    CloseHandle(s);
    for (i = n = 0; i < sp_nthreads; i++) {
        if (!sp_threads[i].seen) { CloseHandle(sp_threads[i].h); continue; }
        if (n != i) sp_threads[n] = sp_threads[i];
        n++;
    }
    sp_nthreads = n;
}

static void sp_refresh_modules(void)
{
    static BYTE hdr[0x1000];
    HANDLE s = CreateToolhelp32Snapshot(TH32CS_SNAPMODULE, 0);
    MODULEENTRY32W me; int n = 0, i; DWORD64 sum = 0; static DWORD64 last_sum;
    if (s == INVALID_HANDLE_VALUE) return;
    me.dwSize = sizeof me;
    if (Module32FirstW(s, &me)) do {
        struct sp_module *m = &sp_modules[n]; SIZE_T got = 0; char *c;
        m->base = (DWORD64)(ULONG_PTR)me.modBaseAddr; m->size = me.modBaseSize; m->nx = 0;
        WideCharToMultiByte(CP_ACP, 0, me.szModule, -1, m->name, sizeof m->name, NULL, NULL); m->name[sizeof m->name - 1] = 0;
        WideCharToMultiByte(CP_ACP, 0, me.szExePath, -1, m->path, sizeof m->path, NULL, NULL); m->path[sizeof m->path - 1] = 0;
        for (c = m->name; *c; c++) if (*c == ' ') *c = '_';
        if (ReadProcessMemory(GetCurrentProcess(), me.modBaseAddr, hdr, sizeof hdr, &got) && got == sizeof hdr) {
            IMAGE_DOS_HEADER *dos = (void *)hdr;
            if (dos->e_magic == IMAGE_DOS_SIGNATURE && dos->e_lfanew > 0 && dos->e_lfanew < 0x800) {
                IMAGE_NT_HEADERS64 *nt = (void *)(hdr + dos->e_lfanew);
                if (nt->Signature == IMAGE_NT_SIGNATURE) {
                    IMAGE_SECTION_HEADER *sec = IMAGE_FIRST_SECTION(nt);
                    for (i = 0; i < nt->FileHeader.NumberOfSections && (BYTE *)(sec + i + 1) <= hdr + sizeof hdr && m->nx < 8; i++)
                        if (sec[i].Characteristics & IMAGE_SCN_MEM_EXECUTE) {
                            m->x0[m->nx] = m->base + sec[i].VirtualAddress;
                            m->x1[m->nx] = m->x0[m->nx] + sec[i].Misc.VirtualSize;
                            m->nx++;
                        }
                }
            }
        }
        if (!m->nx) { m->x0[0] = m->base; m->x1[0] = m->base + m->size; m->nx = 1; }
        sum += m->base * 31 + m->size;
        n++;
    } while (n < SP_MODULES && Module32NextW(s, &me));
    CloseHandle(s);
    if (!n) return;
    sp_nmodules = n;
    sp_sys_size[0] = sp_sys_size[1] = 0;
    for (i = 0; i < n; i++) {
        int k = !_stricmp(sp_modules[i].name, "ntdll.dll") ? 0 : !_stricmp(sp_modules[i].name, "win32u.dll") ? 1 : -1;
        if (k >= 0) { sp_sys_base[k] = sp_modules[i].base; sp_sys_size[k] = sp_modules[i].size; }
    }
    if (sum != last_sum && sp_file) {
        last_sum = sum;
        for (i = 0; i < n; i++)
            fprintf(sp_file, "M %llx %llx %s %s\n", (unsigned long long)sp_modules[i].base, (unsigned long long)sp_modules[i].size, sp_modules[i].name, sp_modules[i].path);
        fflush(sp_file);
    }
}

static const struct sp_module *sp_module_of(DWORD64 a)
{
    int i;
    for (i = 0; i < sp_nmodules; i++) if (a - sp_modules[i].base < sp_modules[i].size) return &sp_modules[i];
    return NULL;
}
static int sp_is_code(DWORD64 a)
{
    const struct sp_module *m = sp_module_of(a); int i;
    if (m) for (i = 0; i < m->nx; i++) if (a >= m->x0[i] && a < m->x1[i]) return 1;
    return 0;
}
static void sp_print_addr(FILE *f, DWORD64 a, int describe)
{
    const struct sp_module *m = sp_module_of(a);
    if (m) { fprintf(f, "%s+%llx", m->name, (unsigned long long)(a - m->base)); return; }
    fprintf(f, "?%llx", (unsigned long long)a);
    if (describe) {
        MEMORY_BASIC_INFORMATION mbi;
        if (VirtualQuery((void *)(ULONG_PTR)a, &mbi, sizeof mbi))
            fprintf(f, "[alloc=%llx,prot=%lx,type=%lx]", (unsigned long long)(ULONG_PTR)mbi.AllocationBase, (unsigned long)mbi.Protect, (unsigned long)mbi.Type);
    }
}
// On the ret of a system call stub: the thread is inside a system call, which here means waiting.
static int sp_in_syscall(DWORD64 rip)
{
    int k;
    for (k = 0; k < 2; k++) if (sp_sys_size[k] && rip - sp_sys_base[k] < sp_sys_size[k]) return *(const BYTE *)(ULONG_PTR)rip == 0xC3;
    return 0;
}

// One look at one thread. Between the suspend and the resume only system calls are made.
static int sp_take(struct sp_thread *t, struct sp_sample *s)
{
    static CONTEXT ctx;
    SIZE_T got = 0, want;
    if (SuspendThread(t->h) == (DWORD)-1) return 0;
    ctx.ContextFlags = CONTEXT_CONTROL | CONTEXT_INTEGER;
    if (!GetThreadContext(t->h, &ctx)) { ResumeThread(t->h); return 0; }
    s->nstack = 0;
    for (want = sizeof s->stack; want >= 256 && !s->nstack; want /= 2) {
        got = 0;
        if (ReadProcessMemory(GetCurrentProcess(), (void *)(ULONG_PTR)ctx.Rsp, s->stack, want, &got) || got >= 64) s->nstack = (DWORD)((got ? got : want) / 8);
    }
    ResumeThread(t->h);
    s->qpc = ft_now(); s->rip = ctx.Rip; s->rsp = ctx.Rsp; s->tid = t->tid;
    return 1;
}

static void sp_write(const char *header, LONGLONG last, LONGLONG freq)
{
    int i, j, n;
    fprintf(sp_file, "%s\n", header);
    for (i = 0; i < sp_nsamples; i++) {
        struct sp_sample *s = &sp_samples[i];
        if (s->kind == 'P') {
            fprintf(sp_file, "P %lu ", (unsigned long)s->tid); sp_print_addr(sp_file, s->rip, 0);
            fprintf(sp_file, " %llx\n", (unsigned long long)s->rsp);
            continue;
        }
        fprintf(sp_file, "%c %lu %lld ", s->kind, (unsigned long)s->tid, (long long)((s->qpc - last) * 1000000 / freq));
        sp_print_addr(sp_file, s->rip, 1);
        fprintf(sp_file, " %llx |", (unsigned long long)s->rsp);
        for (j = n = 0; j < (int)s->nstack && n < 28; j++)
            if (sp_is_code(s->stack[j])) { fputc(' ', sp_file); sp_print_addr(sp_file, s->stack[j], 0); n++; }
        fputc('\n', sp_file);
    }
    fflush(sp_file);
}

// calm: one look at every thread. Otherwise: that, then repeated looks at the candidates until the game
// submits again or half a second has passed.
static void sp_capture(int calm, LONGLONG last, LONGLONG freq)
{
    static struct sp_sample scratch;
    struct sp_thread *cand[SP_CANDIDATES];
    int ncand = 0, i, j, pass, looked = 0, insys = 0, rounds = 0;
    LONGLONG t0 = ft_now(), t1, t2;
    FILETIME ft; char header[256];
    GetSystemTimePreciseAsFileTime(&ft);
    sp_nsamples = 0;
    for (pass = 0; pass < 2; pass++) for (i = 0; i < sp_nthreads; i++) {      // threads seen moving in earlier stalls go first
        struct sp_thread *t = &sp_threads[i]; int parked;
        if ((t->moved > 0) != (pass == 0)) continue;
        if (!sp_take(t, &scratch)) continue;
        looked++;
        parked = t->rip == scratch.rip && t->rsp == scratch.rsp;
        t->rip = scratch.rip; t->rsp = scratch.rsp; t->changed = 0;
        if (sp_in_syscall(scratch.rip)) { insys++; continue; }
        if (sp_nsamples < SP_SAMPLES) {
            struct sp_sample *s = &sp_samples[sp_nsamples++];
            if (parked) { s->kind = 'P'; s->tid = scratch.tid; s->rip = scratch.rip; s->rsp = scratch.rsp; s->nstack = 0; s->qpc = scratch.qpc; }
            else { *s = scratch; s->kind = 'R'; }
        }
        if (!parked && !calm && ncand < SP_CANDIDATES) cand[ncand++] = t;
    }
    t1 = ft_now();
    while (!calm && ncand && ft_last_execute == last && (ft_now() - t0) * 1000 / freq < 500 && sp_nsamples + ncand <= SP_SAMPLES) {
        for (j = 0; j < ncand; j++) {
            struct sp_sample *s = &sp_samples[sp_nsamples];
            if (!sp_take(cand[j], s)) continue;
            s->kind = 'S'; sp_nsamples++;
            if (s->rip != cand[j]->rip || s->rsp != cand[j]->rsp) cand[j]->changed++;
            cand[j]->rip = s->rip; cand[j]->rsp = s->rsp;
        }
        rounds++;
        Sleep(1);
    }
    t2 = ft_now();
    for (j = 0; j < ncand; j++) if (cand[j]->changed) cand[j]->moved++;
    if (calm)
        snprintf(header, sizeof header, "CALM %lld %llu %d %d %d %lld", (long long)t0, ((unsigned long long)ft.dwHighDateTime << 32) | ft.dwLowDateTime,
                 sp_nthreads, looked, insys, (long long)((t1 - t0) * 1000000 / freq));
    else
        snprintf(header, sizeof header, "STALL %lld %llu %lld %d %d %d %lld %d %lld %d", (long long)t0, ((unsigned long long)ft.dwHighDateTime << 32) | ft.dwLowDateTime,
                 (long long)((t0 - last) * 1000000 / freq), sp_nthreads, looked, insys, (long long)((t1 - t0) * 1000000 / freq), rounds,
                 (long long)((t2 - last) * 1000000 / freq), ft_last_execute != last);
    sp_write(header, last, freq);
}

static DWORD WINAPI sp_watch(LPVOID path)
{
    LARGE_INTEGER fq; LONGLONG freq, last_refresh = 0, last_calm = 0, handled = 0, sec_start;
    LONG sec_count; int captures = 0, steady = 0;
    QueryPerformanceFrequency(&fq); freq = fq.QuadPart;
    if (!(sp_file = fopen((const char *)path, "w"))) return 0;
    fprintf(sp_file, "# fh6 stall probe (see stall_probe.h); qpc_frequency %lld\n", (long long)freq);
    fflush(sp_file);
    SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_HIGHEST);
    sec_start = ft_now(); sec_count = ft_execute_count;
    for (;;) {
        LONGLONG now, last, gap_ms;
        Sleep(5);
        now = ft_now(); last = ft_last_execute; gap_ms = (now - last) * 1000 / freq;
        if (now - sec_start >= freq) {      // steady: at least 300 submissions in each of the last seconds
            LONG c = ft_execute_count;
            steady = c - sec_count >= 300 ? steady + 1 : 0;
            sec_count = c; sec_start = now;
        }
        if (gap_ms < 20 && (!last_refresh || now - last_refresh >= 5 * freq)) {
            sp_refresh_threads(); sp_refresh_modules(); last_refresh = ft_now();
            continue;
        }
        if (steady < 3 || !sp_nthreads || !sp_nmodules) continue;
        if (gap_ms < 20 && (!last_calm || now - last_calm >= 30 * freq)) {
            sp_capture(1, last, freq); last_calm = ft_now();
            continue;
        }
        if (gap_ms >= 35 && last != handled && last_calm && captures < 400) {
            handled = last; captures++;
            sp_capture(0, last, freq);
        }
    }
    return 0;
}

static void sp_init(void)
{
    static char path[MAX_PATH];
    if (!stall_probe || !frame_trace) return;
    sp_samples = VirtualAlloc(NULL, sizeof(struct sp_sample) * SP_SAMPLES, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    if (!sp_samples) return;
    CreateDirectoryA("C:\\mgf", NULL);
    snprintf(path, sizeof path, "C:\\mgf\\fh6-stall-%lu.log", (unsigned long)GetCurrentProcessId());
    CloseHandle(CreateThread(NULL, 0, sp_watch, path, 0, NULL));
}
#endif
