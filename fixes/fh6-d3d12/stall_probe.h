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
// submitted steadily (200 times a second or more) for three seconds:
// - every 20 s, in a calm moment, it looks at every thread once (CALM), which records where the threads
//   that never move are parked and which ones were running;
// - when 60 ms pass with no submission it looks, again and again until submissions resume, at the focus
//   threads only (STALL): those found running in at least two of the last eight calm looks, and the one that
//   submits. In the game a look at every thread takes 15 to 90 ms, as long as the stall itself, and a gap of
//   30 to 60 ms about once a second is normal there: the first version, which swept at 35 ms, spent its
//   captures on those (2026-11-16) and sampled only two real stalls more than once.
// Looking at a thread is SuspendThread, GetThreadContext, a copy of the top of its stack, ResumeThread.
// Nothing between the suspend and the resume takes a lock the suspended thread could hold: no allocation,
// no output, no loader call. A thread waiting in a system call has its instruction pointer on the ret of
// an ntdll or win32u system call stub; one inside a Unix call has it in the calling library and does not
// move, which is why the calm look is needed to tell a parked thread from one that is computing there.
// GetThreadTimes would name the busy thread directly, but Wine does not implement it on macOS.
//
// A look can fail to come back: in the first run inside the game (2026-11-15) the second capture never
// returned, one game thread stayed suspended, and the game exited by itself 64 s later. So a guard thread
// watches every look. One that has not finished in 60 ms is given up: the guard resumes the thread, writes
// a HUNG line and starts a new looking thread; the old one ends when its call returns, if it ever does. The
// thread is left alone for three seconds (in the game such a look was only slow: four in eight minutes, each
// on a thread that went on running), and after sixteen the probe stops. The thread being looked at
// and the step reached are also kept in a small mapped file, C:\mgf\fh6-stall-<pid>.last (thread id,
// step 1 suspend, 2 context, 3 stack, 4 resume, 0 none), which survives the process.
//
// DO NOT RUN THIS IN FORZA HORIZON 6 ON AN ntdll.so WITHOUT ENGINE PATCH 0028. The second run (2026-11-16) hung the game as well, and the cause is
// below the probe: the game's protection makes its system calls with a syscall instruction in private
// memory (threads in one show an instruction pointer like ?2c20202, prot 10, private), which Wine on macOS
// only receives as SIGSYS, and on CrossOver 27.0.0.41303 under Rosetta a thread that makes such calls does
// not survive being suspended. Outside the game, .diag/stalltest/waittest shows both outcomes within a
// second, with and without msync: the thread spins for ever inside a signal handler and GetThreadContext
// never returns (the first run), or a thread waiting in a direct system call is never woken although it
// still answers looks (the second run: the main thread entered one 183 ms into the gap and stayed). The
// same test with ntdll's own stubs loses nothing in 13 million waits and 73,000 looks. The guard cannot
// help with the second outcome. Engine patch 0028 (wine-11.21) makes the engine handle a suspend during a
// direct system call; with it in the runner the same test passes, and the probe can be tried again.
//
// C:\mgf\fh6-stall-<pid>.log:
//   M base size name path                       a loaded module, written again when the set changes
//   CALM  qpc filetime threads looked in_syscall sweep_us
//   STALL qpc filetime gap_at_detection_us threads looked in_syscall sweep_us rounds gap_at_end_us resumed
//   P tid rip rsp                               not in a system call, exactly where it was last time
//   R tid us_since_last_submission rip rsp | return addresses found on the stack   first look in a sweep
//   S ...                                       the same, for the repeated looks
//   HUNG qpc tid step rip rsp                   a look given up; where the thread was the last time it was seen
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
#define SP_FOCUS 8

struct sp_thread { DWORD tid; HANDLE h; DWORD64 rip, rsp; LONG moved; int changed; char seen; volatile char bad; volatile LONGLONG bad_until;
                   unsigned char calm_bits; };     // calm_bits: found running in each of the last eight calm looks
struct sp_module { DWORD64 base, size, x0[8], x1[8]; int nx; char name[48], path[208]; };
struct sp_sample { LONGLONG qpc; DWORD64 rip, rsp; DWORD tid, nstack; char kind; DWORD64 stack[SP_STACK]; };

static struct sp_thread sp_threads[SP_THREADS]; static int sp_nthreads;
static struct sp_module sp_modules[SP_MODULES]; static int sp_nmodules;
static struct sp_sample *sp_samples; static int sp_nsamples;
static DWORD64 sp_sys_base[2], sp_sys_size[2];
static FILE *sp_file;
static LONGLONG sp_freq;
static int sp_captures;
// The look in progress, for the guard. sp_gen is the looking thread's generation: the guard raises it when
// it gives a look up, and a looking thread of an older generation ends without touching anything shared.
static volatile LONG sp_gen, sp_busy_step;
static volatile HANDLE sp_busy_h; static volatile DWORD sp_busy_tid; static volatile LONGLONG sp_busy_since;
static struct sp_crumb { DWORD tid, step; LONGLONG qpc; } sp_crumb_none, *volatile sp_crumb = &sp_crumb_none;
static DWORD sp_own[16]; static volatile LONG sp_nown;      // the probe's own threads, never looked at
#ifdef SP_TEST_HANG
static DWORD sp_test_hang_tid;                               // stalltest only: a look at this thread never returns
#endif

static void sp_refresh_threads(void)
{
    HANDLE s = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
    THREADENTRY32 te; DWORD pid = GetCurrentProcessId(); int i, n;
    if (s == INVALID_HANDLE_VALUE) return;
    for (i = 0; i < sp_nthreads; i++) sp_threads[i].seen = 0;
    te.dwSize = sizeof te;
    if (Thread32First(s, &te)) do {
        if (te.th32OwnerProcessID != pid) continue;
        for (i = 0; i < sp_nown && i < 16; i++) if (sp_own[i] == te.th32ThreadID) break;
        if (i < sp_nown && i < 16) continue;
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

// One look at one thread. Between the suspend and the resume only system calls are made. After each call
// that can block, a looking thread the guard has given up on resumes the thread and ends.
#define SP_GIVEN_UP(gen, h) do { if (sp_gen != (gen)) { ResumeThread(h); ExitThread(0); } } while (0)
static int sp_take(struct sp_thread *t, struct sp_sample *s, LONG gen)
{
    CONTEXT ctx;
    SIZE_T got = 0, want; BOOL ok; DWORD r; HANDLE h = t->h;
    if (sp_gen != gen) ExitThread(0);
    if (t->bad) { if (ft_now() < t->bad_until) return 0; t->bad = 0; }     // a slow look keeps a thread out for three seconds
    sp_busy_since = ft_now(); sp_busy_tid = sp_crumb->tid = t->tid; sp_crumb->qpc = sp_busy_since;
    sp_busy_step = sp_crumb->step = 1; sp_busy_h = h;      // from here the guard may give this look up
    r = SuspendThread(h);
    SP_GIVEN_UP(gen, h);
    if (r == (DWORD)-1) { sp_busy_h = NULL; sp_crumb->step = 0; return 0; }
    sp_busy_step = sp_crumb->step = 2;
#ifdef SP_TEST_HANG
    if (t->tid == sp_test_hang_tid) Sleep(INFINITE);
#endif
    ctx.ContextFlags = CONTEXT_CONTROL | CONTEXT_INTEGER;
    ok = GetThreadContext(h, &ctx);
    SP_GIVEN_UP(gen, h);
    s->nstack = 0;
    sp_busy_step = sp_crumb->step = 3;
    for (want = sizeof s->stack; ok && want >= 256 && !s->nstack; want /= 2) {
        got = 0;
        if (ReadProcessMemory(GetCurrentProcess(), (void *)(ULONG_PTR)ctx.Rsp, s->stack, want, &got) || got >= 64) s->nstack = (DWORD)((got ? got : want) / 8);
        SP_GIVEN_UP(gen, h);
    }
    sp_busy_step = sp_crumb->step = 4;
    ResumeThread(h);
    if (sp_gen != gen) ExitThread(0);
    sp_busy_h = NULL; sp_crumb->step = 0;
    if (!ok) return 0;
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

// calm: one look at every thread, which also notes who was running. Otherwise: no sweep, which in the game takes
// 15 to 90 ms, as long as the stall. Only the focus threads are looked at, again and again, until the game submits
// again or half a second has passed: those found running in at least two of the last eight calm looks (the game's
// main thread and the ones that never rest), any that moved in an earlier stall, and the one that submits.
static int sp_popcount8(unsigned char b) { int n = 0; while (b) { n += b & 1; b >>= 1; } return n; }
static void sp_capture(int calm, LONGLONG last, LONGLONG freq, LONG gen)
{
    static struct sp_sample scratch;
    struct sp_thread *cand[SP_CANDIDATES];
    int ncand = 0, i, j, pass, looked = 0, insys = 0, rounds = 0;
    LONGLONG t0 = ft_now(), t1, t2;
    FILETIME ft; char header[256];
    GetSystemTimePreciseAsFileTime(&ft);
    sp_nsamples = 0;
    if (!calm) {
        DWORD submitter = ft_execute_tid;
        for (pass = 8; pass >= 2 && ncand < SP_FOCUS; pass--) for (i = 0; i < sp_nthreads && ncand < SP_FOCUS; i++)
            if (sp_popcount8(sp_threads[i].calm_bits) == pass) cand[ncand++] = &sp_threads[i];
        for (i = 0; i < sp_nthreads && ncand < SP_FOCUS + 2; i++) {
            struct sp_thread *t = &sp_threads[i];
            if (t->tid != submitter && !(t->moved > 0 && sp_popcount8(t->calm_bits) < 2)) continue;
            for (j = 0; j < ncand; j++) if (cand[j] == t) break;
            if (j == ncand) cand[ncand++] = t;
        }
        for (j = 0; j < ncand; j++) {
            struct sp_sample *s = &sp_samples[sp_nsamples];
            if (!sp_take(cand[j], s, gen)) continue;
            looked++; if (sp_in_syscall(s->rip)) insys++;
            s->kind = 'R'; sp_nsamples++;
            cand[j]->rip = s->rip; cand[j]->rsp = s->rsp; cand[j]->changed = 0;
        }
    }
    else for (pass = 0; pass < 2; pass++) for (i = 0; i < sp_nthreads; i++) {      // threads seen moving in earlier stalls go first
        struct sp_thread *t = &sp_threads[i]; int parked;
        if ((t->moved > 0) != (pass == 0)) continue;
        if (!sp_take(t, &scratch, gen)) { t->calm_bits <<= 1; continue; }
        looked++;
        parked = t->rip == scratch.rip && t->rsp == scratch.rsp;
        t->rip = scratch.rip; t->rsp = scratch.rsp; t->changed = 0;
        t->calm_bits = (unsigned char)((t->calm_bits << 1) | (!parked && !sp_in_syscall(scratch.rip)));
        if (sp_in_syscall(scratch.rip)) { insys++; continue; }
        if (sp_nsamples < SP_SAMPLES) {
            struct sp_sample *s = &sp_samples[sp_nsamples++];
            if (parked) { s->kind = 'P'; s->tid = scratch.tid; s->rip = scratch.rip; s->rsp = scratch.rsp; s->nstack = 0; s->qpc = scratch.qpc; }
            else { *s = scratch; s->kind = 'R'; }
        }
    }
    t1 = ft_now();
    while (!calm && ncand && ft_last_execute == last && (ft_now() - t0) * 1000 / freq < 500 && sp_nsamples + ncand <= SP_SAMPLES) {
        for (j = 0; j < ncand; j++) {
            struct sp_sample *s = &sp_samples[sp_nsamples];
            if (!sp_take(cand[j], s, gen)) continue;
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

static DWORD WINAPI sp_watch(LPVOID param)
{
    LONG gen = (LONG)(LONG_PTR)param, sec_count, i;
    LONGLONG freq = sp_freq, last_refresh = 0, last_calm = 0, handled = 0, sec_start;
    int steady = 0;
    if ((i = InterlockedIncrement(&sp_nown) - 1) < 16) sp_own[i] = GetCurrentThreadId();
    SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_HIGHEST);
    sec_start = ft_now(); sec_count = ft_execute_count;
    while (sp_gen == gen) {
        LONGLONG now, last, gap_ms;
        Sleep(5);
        now = ft_now(); last = ft_last_execute; gap_ms = (now - last) * 1000 / freq;
        if (now - sec_start >= freq) {      // steady: at least 200 submissions in each of the last seconds
            LONG c = ft_execute_count;
            steady = c - sec_count >= 200 ? steady + 1 : 0;
            sec_count = c; sec_start = now;
        }
        if (gap_ms < 20 && (!last_refresh || now - last_refresh >= 5 * freq)) {
            sp_refresh_threads(); sp_refresh_modules(); last_refresh = ft_now();
            continue;
        }
        if (steady < 3 || !sp_nthreads || !sp_nmodules) continue;
        if (gap_ms < 20 && (!last_calm || now - last_calm >= 20 * freq)) {
            sp_capture(1, last, freq, gen); last_calm = ft_now();
            continue;
        }
        if (gap_ms >= 60 && last != handled && last_calm && sp_captures < 400) {
            handled = last; sp_captures++;
            sp_capture(0, last, freq, gen);
        }
    }
    return 0;
}

// Opens the log, starts the looking thread and then watches its looks.
static DWORD WINAPI sp_guard(LPVOID path)
{
    LARGE_INTEGER fq; char crumb[MAX_PATH]; HANDLE f, m; void *view; int hung = 0, i;
    QueryPerformanceFrequency(&fq); sp_freq = fq.QuadPart;
    if (!(sp_file = fopen((const char *)path, "w"))) return 0;
    fprintf(sp_file, "# fh6 stall probe (see stall_probe.h); qpc_frequency %lld\n", (long long)sp_freq);
    fflush(sp_file);
    snprintf(crumb, sizeof crumb, "C:\\mgf\\fh6-stall-%lu.last", (unsigned long)GetCurrentProcessId());
    f = CreateFileA(crumb, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ, NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    if (f != INVALID_HANDLE_VALUE && (m = CreateFileMappingA(f, NULL, PAGE_READWRITE, 0, sizeof(struct sp_crumb), NULL))
        && (view = MapViewOfFile(m, FILE_MAP_WRITE, 0, 0, sizeof(struct sp_crumb)))) sp_crumb = view;
    sp_own[0] = GetCurrentThreadId(); sp_nown = 1;
    SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_HIGHEST);
    CloseHandle(CreateThread(NULL, 0, sp_watch, (LPVOID)(LONG_PTR)sp_gen, 0, NULL));
    for (;;) {
        HANDLE h; LONGLONG since; DWORD tid; LONG step; DWORD64 rip = 0, rsp = 0;
        Sleep(10);
        h = sp_busy_h; since = sp_busy_since;
        if (!h || (ft_now() - since) * 1000 / sp_freq < 60) continue;
        tid = sp_busy_tid; step = sp_busy_step;
        if (sp_busy_h != h || sp_busy_since != since) continue;      // that look ended meanwhile
        InterlockedIncrement(&sp_gen); sp_busy_h = NULL;
        ResumeThread(h);
        for (i = 0; i < sp_nthreads; i++) if (sp_threads[i].tid == tid) { sp_threads[i].bad_until = ft_now() + 3 * sp_freq; sp_threads[i].bad = 1; rip = sp_threads[i].rip; rsp = sp_threads[i].rsp; }
        fprintf(sp_file, "HUNG %lld %lu %ld ", (long long)ft_now(), (unsigned long)tid, (long)step);
        sp_print_addr(sp_file, rip, 1);
        fprintf(sp_file, " %llx\n", (unsigned long long)rsp);
        if (++hung >= 16) { fprintf(sp_file, "# sixteen looks given up: the probe stops here\n"); fflush(sp_file); return 0; }
        fflush(sp_file);
        CloseHandle(CreateThread(NULL, 0, sp_watch, (LPVOID)(LONG_PTR)sp_gen, 0, NULL));
    }
    return 0;
}

static void sp_init(void)
{
    static char path[MAX_PATH];
    if (!stall_probe || !frame_trace) return;
#ifdef MGF_FH6_SYSCALL_DUMP
    return;   // frame_trace.h: that build asks ntdll.so for the system calls and suspends nothing
#endif
    sp_samples = VirtualAlloc(NULL, sizeof(struct sp_sample) * SP_SAMPLES, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    if (!sp_samples) return;
    CreateDirectoryA("C:\\mgf", NULL);
    snprintf(path, sizeof path, "C:\\mgf\\fh6-stall-%lu.log", (unsigned long)GetCurrentProcessId());
    CloseHandle(CreateThread(NULL, 0, sp_guard, path, 0, NULL));
}
#endif
