/*
 * rawinput-wraptest.c -- the export, the thread's steps, the log and DllMain of rawinput-fix.c, run
 * on the host with no Wine and no game. The file is compiled whole against hosttest/windows.h (a
 * stand-in). Around it the test puts:
 *
 *   - a made-up executable image with an import table, and the "Game fix" loader's own search
 *     (hosttest/loader-port.h) to take the slot the way the loader does;
 *   - a made-up kernel32 with ONE clock, from which the tick (in steps of 16 ms, as Wine's),
 *     QueryPerformanceCounter and the stopwatch (RIF_TSC) all come. CreateThread starts nothing:
 *     the test calls helper_begin and helper_step itself. Sleep only moves the clock, and while
 *     it moves, a made-up game makes its calls through the slot at the times they are due;
 *   - as the "real" function, wine-model.h: Wine's rule for when it rescans and what
 *     GetRawInputDeviceList answers, transcribed from the tree, plus a note of who called (the
 *     game, this DLL's thread, another thread), with what, and which last error it saw. Wine's
 *     lock is modelled as "busy until": a call that comes while a rescan runs ends when it ends.
 *
 * The last part runs real host threads at once (four as the game, one as the DLL's thread, with
 * the model's lock a real mutex) to show that what they share is counted exactly; build it with
 * -fsanitize=thread or -fsanitize=address,undefined for the rest.
 *
 * What it cannot show: the Windows ABI of the built DLL (fixes/check-builds.sh compares its export
 * table),
 * Wine's own behaviour beyond the two transcribed functions, the cost of a rescan to the rest of
 * the game, and whether a protected game tolerates the DLL.
 *
 * Usage: rawinput-wraptest [--mt-rounds N] [-v]. Exit status 0 when nothing failed. The DLL's log
 * of the last scenario stays beside the program as <program>.log.
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include <stdio.h>
#include <stdlib.h>
#include <stdarg.h>
#include <time.h>
#include <strings.h>
#include <libgen.h>
#include <pthread.h>

static unsigned long long test_tsc(void);
static FILE *test_fopen(const char *path, const char *mode);
/* Atomic, so that ThreadSanitizer sees what x86-64 does anyway; see the same lines in rawinput-fix.c. */
#ifndef WRAPTEST_PLAIN_LOADS    /* defined only to see ThreadSanitizer object to the plain reads the DLL itself makes */
#define RIF_LOAD(x) __atomic_load_n(&(x), __ATOMIC_SEQ_CST)
#define RIF_STORE(x, v) __atomic_store_n(&(x), (v), __ATOMIC_SEQ_CST)
#endif
#define RIF_TSC() test_tsc()
#define fopen test_fopen        /* the DLL's log: its path is a Windows path, the file is the test's */
#ifndef RIF_SOURCE              /* a mutation check can put a deliberately broken copy here, to see this test fail */
#define RIF_SOURCE "rawinput-fix.c"
#endif
#include RIF_SOURCE
#undef fopen
#include "wine-model.h"
#include "hosttest/loader-port.h"

static int g_failed, g_checks, g_verbose;
#define CHECK(cond, ...) do { g_checks++; if (!(cond)) { g_failed++; printf("FAIL line %d: ", __LINE__); printf(__VA_ARGS__); printf("\n"); } } while (0)

#define MS 1000000ull           /* the clock is in nanoseconds */
#define NEVER (~0ull)
enum { WHO_HELPER, WHO_GAME, WHO_OTHER, WHO_COUNT };

/* ---------------- the clock ---------------- */
static int f_mt;                            /* 1: real host threads and real time, MT_SPEED times faster */
#define MT_SPEED 100
static unsigned long long f_now_ns;         /* the one clock of the single-threaded scenarios */
static unsigned long long f_tick_base;      /* added to the tick, to put its wrap inside a run */
static unsigned long long f_tsc_mult = 1;   /* stopwatch ticks per nanosecond; 0 = a stopwatch that stands still */
static int f_qpc_stuck;
static unsigned long long mt_real0;

static unsigned long long real_ns(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (unsigned long long)t.tv_sec * 1000000000ull + (unsigned long long)t.tv_nsec;
}
static unsigned long long now_ns(void) { return f_mt ? 100000 * MS + (real_ns() - mt_real0) * MT_SPEED : f_now_ns; }
static unsigned long long test_tsc(void) { return now_ns() * f_tsc_mult; }

/* ---------------- kernel32, made up ---------------- */
static __thread DWORD f_err;
static __thread int f_who;                  /* who the calling host thread stands for */
#define SELF ((HINSTANCE)(uintptr_t)0x5e1f0000)
#define USER32_MOD ((HMODULE)(uintptr_t)0x7ff10000)
#define K32_MOD ((HMODULE)(uintptr_t)0x7ff20000)
#define CHAIN_MOD ((HMODULE)(uintptr_t)0x7ff30000)
static BYTE *img;
static size_t img_size;
static long long slot_rva = -1;             /* the slot the loader takes */
static const char *f_env_value;             /* MGF_RAWINPUT_FIX, NULL = not set */
static const char *f_self_path;
static int f_no_user32, f_no_export, f_no_setname, f_thread_fails, f_fopen_fails;
static int f_pins, f_threads_asked, f_closes, f_cs_inits, f_fopens, f_names_set, f_name_bad_handle;
static int f_sleeps, f_sleeps_2, f_sleeps_100, f_sleeps_cal;
static DWORD f_last_sleep;
static char f_name[64], f_fopen_asked[400], f_fopen_mode[8], f_log_path[1024];
static LPTHREAD_START_ROUTINE f_thread_proc;

static UINT WINAPI real_list(RAWINPUTDEVICELIST *list, UINT *count, UINT size);
static UINT WINAPI chain_list(RAWINPUTDEVICELIST *list, UINT *count, UINT size);
static void run_events(unsigned long long limit, int inclusive);
static unsigned long long rnd(void);

DWORD GetLastError(void) { return f_err; }
void SetLastError(DWORD e) { f_err = e; }
DWORD GetCurrentProcessId(void) { return 276; }
HANDLE GetCurrentThread(void) { return (HANDLE)(intptr_t)-2; }
DWORD GetTickCount(void) { return (DWORD)(f_tick_base + now_ns() / MS / 16 * 16); }
BOOL QueryPerformanceFrequency(LARGE_INTEGER *f) { f->QuadPart = 10000000; return 1; }
BOOL QueryPerformanceCounter(LARGE_INTEGER *c) { c->QuadPart = f_qpc_stuck ? 12345 : (LONGLONG)(now_ns() / 100); return 1; }
void GetLocalTime(SYSTEMTIME *t)
{
    unsigned long long s = 44020 + now_ns() / 1000000000ull;    /* 12:15:20 when the clock says 100 s */
    memset(t, 0, sizeof(*t));
    t->wYear = 2026, t->wMonth = 12, t->wDay = 10;
    t->wHour = (WORD)(s / 3600 % 24), t->wMinute = (WORD)(s / 60 % 60), t->wSecond = (WORD)(s % 60);
}
_Static_assert(sizeof(pthread_mutex_t) <= sizeof(CRITICAL_SECTION), "the stand-in CRITICAL_SECTION is too small for the host's mutex");
void InitializeCriticalSection(CRITICAL_SECTION *cs)
{
    pthread_mutexattr_t a;
    pthread_mutexattr_init(&a);
    pthread_mutexattr_settype(&a, PTHREAD_MUTEX_RECURSIVE);
    pthread_mutex_init((pthread_mutex_t *)cs, &a);
    pthread_mutexattr_destroy(&a);
    f_cs_inits++;
}
void EnterCriticalSection(CRITICAL_SECTION *cs) { pthread_mutex_lock((pthread_mutex_t *)cs); }
void LeaveCriticalSection(CRITICAL_SECTION *cs) { pthread_mutex_unlock((pthread_mutex_t *)cs); }
HMODULE GetModuleHandleW(const WCHAR *n) { return n ? NULL : (HMODULE)img; }
HMODULE GetModuleHandleA(const char *n)
{
    if (!strcasecmp(n, "user32.dll")) return f_no_user32 ? NULL : USER32_MOD;
    if (!strcasecmp(n, "kernel32.dll")) return K32_MOD;
    return NULL;
}
BOOL GetModuleHandleExA(DWORD flags, const char *addr, HMODULE *m)
{
    uintptr_t a = (uintptr_t)addr;
    *m = NULL;
    if (flags & GET_MODULE_HANDLE_EX_FLAG_PIN) { f_pins += a == (uintptr_t)SELF; *m = SELF; return 1; }
    if (img && a >= (uintptr_t)img && a < (uintptr_t)img + img_size) *m = (HMODULE)img;
    else if (a == (uintptr_t)GetRawInputDeviceList) *m = SELF;
    else if (a == (uintptr_t)real_list) *m = USER32_MOD;
    else if (a == (uintptr_t)chain_list) *m = CHAIN_MOD;
    if (!*m) f_err = 126;
    return *m != NULL;
}
DWORD GetModuleFileNameA(HMODULE m, char *out, DWORD len)
{
    const char *s = !m || m == (HMODULE)img ? "Z:\\games\\Fake Game\\FakeGame.exe" : m == SELF ? f_self_path :
                    m == USER32_MOD ? "C:\\windows\\system32\\user32.dll" : m == CHAIN_MOD ? "\\\\?\\unix\\tmp\\plug\\4115450\\mgf-apicount2.dll" : "";
    size_t n = strlen(s);
    if (n >= len) { memcpy(out, s, len); return len; }     /* cut and not terminated, as Windows leaves it */
    memcpy(out, s, n + 1);
    return (DWORD)n;
}
DWORD GetModuleFileNameW(HMODULE m, WCHAR *out, DWORD len) { (void)m, (void)len; out[0] = 0; return 0; }
static HRESULT WINAPI fake_SetThreadDescription(HANDLE h, const WCHAR *name)
{
    unsigned i;
    if (h != (HANDLE)(intptr_t)-2) f_name_bad_handle++;
    for (i = 0; name[i] && i + 1 < sizeof(f_name); i++) f_name[i] = (char)name[i];
    f_name[i] = 0;
    f_names_set++;
    f_err = 4711;       /* a real one may leave any last error; nothing here depends on it */
    return 0;
}
void *GetProcAddress(HMODULE m, const char *name)
{
    if (m == USER32_MOD && !strcmp(name, "GetRawInputDeviceList")) return f_no_export ? NULL : (void *)real_list;
    if (m == K32_MOD && !strcmp(name, "SetThreadDescription")) return f_no_setname ? NULL : (void *)fake_SetThreadDescription;
    return NULL;
}
DWORD GetEnvironmentVariableA(const char *n, char *out, DWORD len)
{
    if (strcmp(n, "MGF_RAWINPUT_FIX") || !f_env_value) return 0;
    if (strlen(f_env_value) >= len) return (DWORD)strlen(f_env_value) + 1;
    strcpy(out, f_env_value);
    return (DWORD)strlen(f_env_value);
}
BOOL DisableThreadLibraryCalls(HMODULE m) { (void)m; return 1; }
HANDLE CreateThread(void *a, SIZE_T b, LPTHREAD_START_ROUTINE fn, void *c, DWORD d, DWORD *tid)
{
    (void)a, (void)b, (void)c, (void)d;
    f_threads_asked++;
    f_thread_proc = fn;
    if (f_thread_fails) { f_err = 8; return NULL; }
    if (tid) *tid = 1234;
    return (HANDLE)(uintptr_t)0x7711;      /* nothing runs: the test makes the thread's steps itself */
}
BOOL CloseHandle(HANDLE h) { f_closes += h == (HANDLE)(uintptr_t)0x7711; return 1; }
char *lstrcpyA(char *d, const char *s) { return strcpy(d, s); }
static FILE *test_fopen(const char *path, const char *mode)
{
    f_fopens++;
    snprintf(f_fopen_asked, sizeof(f_fopen_asked), "%s", path);
    snprintf(f_fopen_mode, sizeof(f_fopen_mode), "%s", mode);
    return f_fopen_fails ? NULL : fopen(f_log_path, mode);
}

/* ---------------- the made-up world: devices, the game, other threads ---------------- */
static const struct wm_device f_all[8] = {
    { (HANDLE)(uintptr_t)1, RIM_TYPEMOUSE }, { (HANDLE)(uintptr_t)2, RIM_TYPEKEYBOARD }, { (HANDLE)(uintptr_t)4, RIM_TYPEHID },
    { (HANDLE)(uintptr_t)5, RIM_TYPEHID }, { (HANDLE)(uintptr_t)6, RIM_TYPEHID }, { (HANDLE)(uintptr_t)7, RIM_TYPEHID },
    { (HANDLE)(uintptr_t)8, RIM_TYPEHID }, { (HANDLE)(uintptr_t)9, RIM_TYPEHID } };
static unsigned f_nplugged = 4;             /* what a rescan finds: the first so many of f_all */

static struct {
    unsigned long long scan_next, scan_period, scan_stop;   /* the game's scan: the size query, then the list */
    int scan_fill;
    unsigned long long other_at[256];       /* when another thread forces a rescan, as RegisterRawInputDevices does */
    int n_other, i_other;
    struct { unsigned long long at; unsigned n; } plug[256];   /* when the number of plugged devices changes */
    int n_plug, i_plug;
    unsigned long long busy_until;          /* Wine's lock: held until then */
    unsigned long long rescan_lo[WHO_COUNT], rescan_hi[WHO_COUNT];  /* how long a rescan lasts, by who makes it */
    unsigned long long oversleep_max;       /* a Sleep(2) lasts up to this much longer */
    unsigned long long stall_helper, stall_game;   /* the next real call of that thread is held up for so long */
    DWORD real_leaves;                      /* a last error the real function leaves on every call; 0 = Wine's own */
    int chain_fails;                        /* the DLL of an earlier fix.txt line fails every call */
    int nested;
    unsigned long rescans_by[WHO_COUNT];
    unsigned long game_rescans_in[4];       /* the game's rescans by what this DLL's thread was doing then: hs.state (part 20) */
} sim;

/* what the test counts itself, from outside the DLL */
static struct {
    unsigned long long game_calls, game_untimed, game_slow, game_slow_us, game_max_us, game_behind, game_ns;
    unsigned long long helper_slow, helper_slow_ticks, helper_max_ticks, other;
    unsigned long reached;                  /* how many times the latest call through the slot reached the real function */
} T;
static struct { unsigned long calls; DWORD err_seen; void *list, *count; UINT size, count_in; int who; } rec;   /* the latest real call */
static unsigned long rec_by[WHO_COUNT], chain_calls;
static unsigned long f_inside_wrong;        /* calls of this DLL's thread that reached the real function without g_helper_inside set */
#define HC_MAX 400000
static unsigned long long hc_at[HC_MAX], hc_end[HC_MAX];   /* when each call of this DLL's thread began and ended */
static int n_hc;

static int f_inside_by_hand;
static void set_inside(int v) { RIF_STORE(g_helper_inside, v), f_inside_by_hand = v; }
static unsigned long long rnd_state;
static unsigned long long rnd(void) { rnd_state ^= rnd_state << 13; rnd_state ^= rnd_state >> 7; rnd_state ^= rnd_state << 17; return rnd_state; }

/* several host threads */
static pthread_mutex_t mt_model = PTHREAD_MUTEX_INITIALIZER;   /* rawinput_mutex */
static unsigned long mt_calls_by[WHO_COUNT], mt_rescans_by[WHO_COUNT], mt_bad_err_seen, mt_overlap;
static int mt_in_rescan;
static unsigned mt_nplugged = 4;

/* the four things wine-model.h leaves to the test */
static DWORD wm_tick(void) { return GetTickCount(); }
static void wm_lock(void)
{
    if (f_mt) pthread_mutex_lock(&mt_model);
    else if (f_now_ns < sim.busy_until) f_now_ns = sim.busy_until;      /* the wait for the lock */
}
static void wm_unlock(void) { if (f_mt) pthread_mutex_unlock(&mt_model); }
static void wm_set_last_error(DWORD e) { f_err = e; }
static unsigned wm_enumerate(struct wm_device *out, unsigned max)
{
    unsigned i, n;
    if (f_mt) {
        struct timespec t = { 0, 60000 };       /* 6 ms of the game's time */
        mt_rescans_by[f_who]++;
        if (mt_in_rescan++) mt_overlap++;
        nanosleep(&t, NULL);
        n = mt_nplugged;
        mt_in_rescan--;
    } else {
        unsigned long long lo = sim.rescan_lo[f_who], hi = sim.rescan_hi[f_who];
        while (sim.i_plug < sim.n_plug && sim.plug[sim.i_plug].at <= f_now_ns) f_nplugged = sim.plug[sim.i_plug++].n;
        f_now_ns += lo + (hi > lo ? rnd() % (hi - lo + 1) : 0);
        sim.busy_until = f_now_ns;
        sim.rescans_by[f_who]++;
        if (f_who == WHO_GAME) sim.game_rescans_in[hs.state]++;
        n = f_nplugged;
    }
    for (i = 0; i < n && i < max; i++) out[i] = f_all[i];
    return i;
}

/* The real function: Wine's, with a note of the call. For a call of this DLL's thread in a
 * single-threaded scenario, the calls other threads began while it was inside are made before it returns. */
static UINT WINAPI real_list(RAWINPUTDEVICELIST *list, UINT *count, UINT size)
{
    unsigned long long t0, ticks;
    UINT r;
    if (f_mt) {
        __atomic_add_fetch(&mt_calls_by[f_who], 1, __ATOMIC_SEQ_CST);
        if (f_who == WHO_HELPER && RIF_LOAD(g_helper_inside) != 1) __atomic_add_fetch(&f_inside_wrong, 1, __ATOMIC_SEQ_CST);
        if (f_who == WHO_GAME && f_err != 77) __atomic_add_fetch(&mt_bad_err_seen, 1, __ATOMIC_SEQ_CST);
        return wm_GetRawInputDeviceList(list, count, size);
    }
    t0 = f_now_ns;
    rec.calls++, rec.err_seen = f_err, rec.list = list, rec.count = count, rec.size = size, rec.who = f_who;
    rec.count_in = count ? *count : 0;
    rec_by[f_who]++;
    if (f_who == WHO_HELPER && RIF_LOAD(g_helper_inside) != 1) f_inside_wrong++;
    r = wm_GetRawInputDeviceList(list, count, size);
    if (f_who == WHO_HELPER) {
        f_now_ns += sim.stall_helper, sim.stall_helper = 0;
        if (!sim.nested) {
            unsigned long long end = f_now_ns;
            sim.nested = 1;
            run_events(end, 0);
            sim.nested = 0;
            f_now_ns = end;
        }
        if (n_hc < HC_MAX) hc_at[n_hc] = t0, hc_end[n_hc++] = f_now_ns;
        ticks = (f_now_ns - t0) * f_tsc_mult;
        if (ticks > T.helper_max_ticks) T.helper_max_ticks = ticks;
        if (g_slow_ticks && ticks >= g_slow_ticks) T.helper_slow++, T.helper_slow_ticks += ticks;
    } else if (f_who == WHO_GAME) {
        f_now_ns += sim.stall_game, sim.stall_game = 0;
    }
    if (sim.real_leaves) f_err = sim.real_leaves;
    return r;
}

/* The export of a DLL an earlier fix.txt line named (the counting DLL, say): it passes the call on. */
static UINT WINAPI chain_list(RAWINPUTDEVICELIST *list, UINT *count, UINT size)
{
    chain_calls++;
    if (sim.chain_fails) { f_err = 1784; return ~0u; }
    return real_list(list, count, size);
}

/* One call of the game through the slot, counted by the test from outside. */
static UINT game_call(RAWINPUTDEVICELIST *list, UINT *count, UINT size)
{
    int who = f_who;
    unsigned long before = rec.calls;
    unsigned long long ns0, t0, dt, slow, us;
    LONG behind;
    UINT r;
    f_who = WHO_GAME;
    /* Whether this call begins while the thread is inside its own is known here without the DLL's flag:
     * the simulator makes such calls from inside the thread's real call. (Two scenarios set the flag by hand.) */
    behind = sim.nested || f_inside_by_hand, slow = RIF_LOAD(g_slow_ticks);
    ns0 = f_now_ns, t0 = test_tsc();
    r = ((list_fn)(uintptr_t)rd64(img + slot_rva))(list, count, size);
    dt = test_tsc() - t0;
    T.reached = rec.calls - before;
    T.game_calls++, T.game_ns += f_now_ns - ns0;
    if (!slow) T.game_untimed++;
    else if (dt >= slow) {
        us = dt / g_ticks_per_us;
        T.game_slow++, T.game_slow_us += us, T.game_behind += behind != 0;
        if (us > T.game_max_us) T.game_max_us = us;
    }
    f_who = who;
    return r;
}

/* What a call must give back, written from a table made by reading Wine's two functions and not
 * from wine-model.h: have/nhave is the list Wine held when it answered, buf was filled with 0xAA. */
static void check_answer(const char *what, const struct wm_device *have, unsigned nhave, const RAWINPUTDEVICELIST *buf, unsigned nbuf,
                         int has_list, int has_count, UINT size, UINT cap, UINT n_after, UINT ret, DWORD err_after, DWORD leaves)
{
    static const BYTE untouched[sizeof(RAWINPUTDEVICELIST)] = { 0xAA, 0xAA, 0xAA, 0xAA, 0xAA, 0xAA, 0xAA, 0xAA,
                                                                0xAA, 0xAA, 0xAA, 0xAA, 0xAA, 0xAA, 0xAA, 0xAA };
    UINT want_ret, want_n = cap, written = 0, i;
    DWORD want_err = 77;
    if (size != 16) want_ret = ~0u, want_err = ERROR_INVALID_PARAMETER;
    else if (!has_count) want_ret = ~0u, want_err = ERROR_NOACCESS;
    else if (!has_list) want_ret = 0, want_n = nhave;
    else if (cap < nhave) want_ret = ~0u, want_err = ERROR_INSUFFICIENT_BUFFER, want_n = nhave, written = cap;
    else want_ret = nhave, written = nhave;
    if (leaves) want_err = leaves;
    CHECK(ret == want_ret, "%s: returned %u, Wine returns %u", what, ret, want_ret);
    CHECK(err_after == want_err, "%s: the caller sees last error %u, not %u", what, err_after, want_err);
    if (has_count) CHECK(n_after == want_n, "%s: *count is %u afterwards, not %u", what, n_after, want_n);
    for (i = 0; i < nbuf; i++) {
        if (has_list && i < written)
            CHECK(buf[i].hDevice == have[i].handle && buf[i].dwType == have[i].type, "%s: entry %u is not Wine's device %u", what, i, i);
        else
            CHECK(!memcmp(&buf[i], untouched, sizeof(untouched)), "%s: entry %u was written and should not have been", what, i);
    }
}

/* The game's scan: the size query, then (scan_fill) the list with the size it was told. Each answer
 * is compared with the list Wine holds right after it. */
static void game_scan(void)
{
    RAWINPUTDEVICELIST buf[WM_MAX_DEVICES + 2];
    UINT n = 0xdead, cap, r;
    DWORD err;
    f_err = 77;
    r = game_call(NULL, &n, 16);
    err = f_err;
    check_answer("scan, size query", wm_devices, wm_device_count, buf, 0, 0, 1, 16, 0xdead, n, r, err, sim.real_leaves);
    CHECK(T.reached == 1 && rec.err_seen == 77, "scan: the real function was reached %lu times and saw last error %u", T.reached, rec.err_seen);
    if (!sim.scan_fill) return;
    cap = n;
    memset(buf, 0xAA, sizeof(buf));
    f_err = 77;
    r = game_call(buf, &cap, 16);
    err = f_err;
    check_answer("scan, list", wm_devices, wm_device_count, buf, WM_MAX_DEVICES + 2, 1, 1, 16, n, cap, r, err, sim.real_leaves);
}

static void other_rescan(void)
{
    int who = f_who;
    f_who = WHO_OTHER;
    wm_forced_rescan();
    T.other++;
    f_who = who;
}

/* The calls other threads make up to limit, each at its own time. The clock is set to the time of
 * each; the caller puts it back to its own. */
static void run_events(unsigned long long limit, int inclusive)
{
    for (;;) {
        unsigned long long tg = sim.scan_period && sim.scan_next < sim.scan_stop ? sim.scan_next : NEVER;
        unsigned long long to = sim.i_other < sim.n_other ? sim.other_at[sim.i_other] : NEVER;
        unsigned long long t = tg < to ? tg : to;
        if (t == NEVER || (inclusive ? t > limit : t >= limit)) return;
        f_now_ns = t;
        if (tg <= to) sim.scan_next += sim.scan_period, game_scan();
        else sim.i_other++, other_rescan();
    }
}

void Sleep(DWORD ms)
{
    unsigned long long target;
    if (f_mt) {
        struct timespec t = { 0, (long)((unsigned long long)ms * MS / MT_SPEED) };
        nanosleep(&t, NULL);
        return;
    }
    f_sleeps++, f_last_sleep = ms;
    f_sleeps_2 += ms == RIF_POLL_MS, f_sleeps_100 += ms == RIF_IDLE_POLL_MS, f_sleeps_cal += ms == RIF_CAL_MS;
    target = f_now_ns + ms * MS + (sim.oversleep_max && ms == RIF_POLL_MS ? rnd() % (sim.oversleep_max + 1) : 0);
    run_events(target, 1);
    f_now_ns = target;
}

/* ---------------- the made-up executable ---------------- */
struct lib { const char *name; const char *const *fns; int no_lookup, ordinal; };
#define IMG_SIZE 0x3000
static void *f_slot_holds;      /* what the GetRawInputDeviceList slot holds when the DLL is loaded */

static void put32(DWORD at, DWORD v) { memcpy(img + at, &v, 4); }
static void put64(DWORD at, ULONG64 v) { memcpy(img + at, &v, 8); }

static void build_image(const struct lib *libs, int nlibs)
{
    DWORD top = 0x1000;
    int l, i, n;
    free(img);
    img = calloc(1, IMG_SIZE), img_size = IMG_SIZE;     /* its own allocation: a read past it is the sanitizer's to find */
    img[0] = 'M', img[1] = 'Z';
    put32(0x3c, 0x80);
    put32(0x80, 0x00004550);
    img[0x80 + 24] = 0x0b, img[0x80 + 25] = 0x02;
    put32(0x80 + 24 + 56, IMG_SIZE);
    put32(0x80 + 24 + 108, 16);
    put32(0x80 + 24 + 112 + 8, nlibs ? 0x400 : 0);
    for (l = 0; l < nlibs; l++) {
        DWORD d = 0x400 + (DWORD)l * 20, lookup, iat;
        for (n = 0; libs[l].fns[n]; n++) ;
        put32(d + 12, top), strcpy((char *)img + top, libs[l].name), top += (DWORD)strlen(libs[l].name) + 1;
        top = (top + 7) & ~7u;
        lookup = top, top += (DWORD)(n + 1 + !!libs[l].ordinal) * 8;
        iat = top, top += (DWORD)(n + 1 + !!libs[l].ordinal) * 8;
        put32(d, libs[l].no_lookup ? 0 : lookup), put32(d + 16, iat);
        for (i = 0; i < n; i++) {
            DWORD hint = top;
            top += 2, strcpy((char *)img + top, libs[l].fns[i]), top += (DWORD)strlen(libs[l].fns[i]) + 1, top = (top + 1) & ~1u;
            put64(lookup + (DWORD)i * 8, hint);
            put64(iat + (DWORD)i * 8, !strcmp(libs[l].fns[i], "GetRawInputDeviceList") ? (ULONG64)(uintptr_t)f_slot_holds : 0xdead0000u + (unsigned)i);
        }
        if (libs[l].ordinal) put64(lookup + (DWORD)n * 8, 0x8000000000000000ull | (unsigned)libs[l].ordinal), put64(iat + (DWORD)n * 8, 0xdead0001);
    }
    if (top > IMG_SIZE) { printf("FAIL: the test image is too small\n"); exit(2); }
}

static const char *const fn_k32[] = { "Sleep", "ExitProcess", 0 };
static const char *const fn_user32[] = { "PeekMessageW", "GetRawInputDeviceList", "RegisterRawInputDevices", 0 };
static const char *const fn_user32_other[] = { "PeekMessageW", "SetCursorPos", 0 };
static const char *const fn_none[] = { 0 };
/* the game: USER32.dll with the function, then a second, lower-case descriptor as a protector adds, then an import by ordinal */
static const struct lib game_libs[] = { { "KERNEL32.dll", fn_k32, 0, 0 }, { "USER32.dll", fn_user32, 0, 0 },
                                        { "user32.dll", fn_user32_other, 0, 0 }, { "XINPUT1_3.dll", fn_none, 0, 2 } };
/* the starter of the same name: no raw input at all */
static const struct lib starter_libs[] = { { "KERNEL32.dll", fn_k32, 0, 0 }, { "USER32.dll", fn_user32_other, 0, 0 } };

/* ---------------- one scenario ---------------- */
int DllMain(HINSTANCE inst, DWORD reason, void *reserved);

static void scenario_reset(void)
{
    if (g_log) fclose(g_log);
    g_log = NULL;
    g_real_list = NULL;
    g_game_calls = g_game_untimed = g_game_slow = g_game_slow_us = g_game_max_us = g_game_behind = g_helper_inside = 0;
    g_ticks_per_us = g_slow_ticks = 0;
    g_set_name = NULL, g_on = 0, g_tsc0 = 0, g_load_tick = 0;
    memset(&g_qpf, 0, sizeof(g_qpf)), memset(&g_qpc0, 0, sizeof(g_qpc0)), memset(&hs, 0, sizeof(hs));
    memset(wm_devices, 0, sizeof(wm_devices)), wm_device_count = 0, wm_last_check = 0;
    memset(&sim, 0, sizeof(sim)), memset(&T, 0, sizeof(T)), memset(&rec, 0, sizeof(rec)), memset(rec_by, 0, sizeof(rec_by));
    chain_calls = 0, n_hc = 0, f_inside_by_hand = 0;
    sim.scan_stop = NEVER, sim.scan_fill = 1;
    sim.rescan_lo[WHO_HELPER] = sim.rescan_hi[WHO_HELPER] = sim.rescan_lo[WHO_GAME] = sim.rescan_hi[WHO_GAME] = 6 * MS;
    sim.rescan_lo[WHO_OTHER] = sim.rescan_hi[WHO_OTHER] = 5500000;
    f_mt = 0, f_now_ns = 100000 * MS, f_tick_base = 0, f_tsc_mult = 1, f_qpc_stuck = 0, rnd_state = 0x9e3779b97f4a7c15ull;
    f_err = 0, f_who = WHO_HELPER, f_nplugged = 4;
    f_env_value = NULL, f_self_path = "unix\\tmp\\plug\\4115450\\mgf-rawinput-fix.dll";
    f_no_user32 = f_no_export = f_no_setname = f_thread_fails = f_fopen_fails = 0;
    f_pins = f_threads_asked = f_closes = f_cs_inits = f_fopens = f_names_set = f_name_bad_handle = 0;
    f_sleeps = f_sleeps_2 = f_sleeps_100 = f_sleeps_cal = 0, f_last_sleep = 0;
    f_name[0] = f_fopen_asked[0] = f_fopen_mode[0] = 0;
    f_thread_proc = NULL;
    f_slot_holds = (void *)real_list;
    slot_rva = -1;
    memset(mt_calls_by, 0, sizeof(mt_calls_by)), memset(mt_rescans_by, 0, sizeof(mt_rescans_by));
    mt_bad_err_seen = mt_overlap = 0, mt_in_rescan = 0, mt_nplugged = 4;
}

/* Load the DLL into the made-up game, then do the loader's part: its own search, and the slot now holds the export. */
static void load_into(const struct lib *libs, int nlibs)
{
    int visited;
    build_image(libs, nlibs);
    CHECK(DllMain(SELF, DLL_PROCESS_ATTACH, NULL) == 1, "DllMain refused to load");
    slot_rva = lp_loader_slot(img, img_size, "user32.dll", 10, "GetRawInputDeviceList", 21, &visited);
    if (slot_rva >= 0) put64((DWORD)slot_rva, (ULONG64)(uintptr_t)GetRawInputDeviceList);
}
static void load(void) { load_into(game_libs, 4); }
/* The same game, but its slot holds an address inside the executable when the DLL is loaded: a protector's thunk. */
static void load_slot_into_exe(void)
{
    int visited;
    build_image(game_libs, 4);
    put64((DWORD)lp_loader_slot(img, img_size, "user32.dll", 10, "GetRawInputDeviceList", 21, &visited), (ULONG64)(uintptr_t)(img + 0x2800));
    CHECK(DllMain(SELF, DLL_PROCESS_ATTACH, NULL) == 1, "DllMain refused to load");
}
static void run_until(unsigned long long ns) { while (f_now_ns < ns) helper_step(); }
static void start_scans(unsigned long long at, unsigned long long period) { sim.scan_next = at, sim.scan_period = period; }
#define T0 (100000 * MS)        /* the clock at load */

static char *read_log(void)
{
    static char text[1 << 20];
    FILE *f = fopen(f_log_path, "r");
    size_t n = f ? fread(text, 1, sizeof(text) - 1, f) : 0;
    if (f) fclose(f);
    text[n] = 0;
    return text;
}
static int count_in_log(const char *needle)
{
    const char *at = read_log();
    int n = 0;
    while ((at = strstr(at, needle))) n++, at += strlen(needle);
    return n;
}
/* The latest line of the log that has needle in it, without its time. */
static const char *last_line_with(const char *needle)
{
    static char line[1024];
    char *text = read_log(), *at = text, *found = NULL, *end;
    while ((at = strstr(at, needle))) found = at, at += strlen(needle);
    line[0] = 0;
    if (!found) return line;
    while (found > text && found[-1] != '\n') found--;
    end = strchr(found, '\n');
    snprintf(line, sizeof(line), "%.*s", (int)((end ? end : found + strlen(found)) - found), found);
    return strlen(line) > 9 ? line + 9 : line;
}
#define LOG_HAS(s) CHECK(strstr(read_log(), s) != NULL, "the log lacks: %s", s)
#define LOG_HAS_NOT(s) CHECK(strstr(read_log(), s) == NULL, "the log should not have: %s", s)

static int t_checks0, t_failed0;
static void test_begin(void) { t_checks0 = g_checks, t_failed0 = g_failed; }
static void test_end(const char *name)
{
    CHECK(f_inside_wrong == 0, "%lu calls of this DLL's thread reached the real function without g_helper_inside set", f_inside_wrong);
    f_inside_wrong = 0;
    printf("%-34s %6d checks, %d failed\n", name, g_checks - t_checks0, g_failed - t_failed0);
}

/* ---------------- 1. the call passes through untouched ---------------- */
static void shape(const char *what, int has_list, int has_count, UINT size, UINT cap)
{
    RAWINPUTDEVICELIST buf[WM_MAX_DEVICES + 2];
    UINT n = cap, r;
    LONG calls0 = g_game_calls, untimed0 = g_game_untimed;
    DWORD err;
    memset(buf, 0xAA, sizeof(buf));
    f_err = 77;
    r = game_call(has_list ? buf : NULL, has_count ? &n : NULL, size);
    err = f_err;
    CHECK(T.reached == 1, "%s: the real function was reached %lu times", what, T.reached);
    CHECK(rec.who == WHO_GAME && rec.err_seen == 77, "%s: the real function saw last error %u, the caller's was 77", what, rec.err_seen);
    CHECK(rec.list == (has_list ? (void *)buf : NULL) && rec.count == (has_count ? (void *)&n : NULL) && rec.size == size &&
          (!has_count || rec.count_in == cap), "%s: the arguments did not arrive as they were given", what);
    check_answer(what, wm_devices, wm_device_count, buf, WM_MAX_DEVICES + 2, has_list, has_count, size, cap, n, r, err, sim.real_leaves);
    CHECK(g_game_calls == calls0 + 1, "%s: %d calls counted for one", what, (int)(g_game_calls - calls0));
    CHECK(g_game_untimed == untimed0 + (g_slow_ticks ? 0 : 1), "%s: counted as %s", what, g_slow_ticks ? "not timed, with the stopwatch on" : "timed, with no stopwatch");
}

static void all_shapes(void)
{
    shape("size query", 0, 1, 16, 0xdead);
    shape("list, room for 0", 1, 1, 16, 0);
    shape("list, room for 1", 1, 1, 16, 1);
    shape("list, room for one too few", 1, 1, 16, wm_device_count - 1);
    shape("list, room for all", 1, 1, 16, wm_device_count);
    shape("list, room for one more", 1, 1, 16, wm_device_count + 1);
    shape("entry size 15", 1, 1, 15, 8);
    shape("entry size 17", 1, 1, 17, 8);
    shape("entry size 15, no count", 1, 0, 15, 0);
    shape("entry size 0, size query", 0, 1, 0, 3);
    shape("no count", 1, 0, 16, 0);
    shape("no count, no list", 0, 0, 16, 0);
}

static void t_passthrough(void)
{
    int timed, on, inside, leaves;
    test_begin();
    for (timed = 0; timed < 2; timed++) for (on = 0; on < 2; on++) for (inside = 0; inside < 2; inside++) for (leaves = 0; leaves < 2; leaves++) {
        scenario_reset();
        f_env_value = on ? NULL : "0";
        sim.real_leaves = leaves ? 555 : 0;
        load();
        if (timed) helper_begin();
        CHECK(!timed == !g_slow_ticks, "the stopwatch is %s", g_slow_ticks ? "on" : "off");
        set_inside(inside);
        all_shapes();           /* the first of them is the call on which Wine rescans: 6 ms, a slow call when timed */
        CHECK(sim.rescans_by[WHO_GAME] == 1 && g_game_slow == timed && g_game_behind == (timed && inside), "the first call's rescan: %lu by the game, %d slow, %d behind",
              sim.rescans_by[WHO_GAME], (int)g_game_slow, (int)g_game_behind);
        /* no device at all: Wine returns 0 whatever the room */
        f_nplugged = 0;
        other_rescan();
        shape("no devices, size query", 0, 1, 16, 7);
        shape("no devices, room for 0", 1, 1, 16, 0);
        shape("no devices, room for 2", 1, 1, 16, 2);
        CHECK(rec_by[WHO_HELPER] == 0, "this DLL's thread called user32 %lu times without having made a step", rec_by[WHO_HELPER]);
        CHECK(g_helper_inside == inside, "a call of the game changed g_helper_inside");
        CHECK((unsigned long long)g_game_calls == T.game_calls && (unsigned long long)g_game_untimed == T.game_untimed, "the counts differ from the test's");
    }
    /* another stopwatch rate: 3 ticks to the nanosecond */
    scenario_reset();
    f_tsc_mult = 3;
    load(), helper_begin();
    CHECK(g_ticks_per_us == 3000 && g_slow_ticks == 3000000, "at 3e9 ticks/s: %llu ticks to the microsecond, slow from %llu", (unsigned long long)g_ticks_per_us, (unsigned long long)g_slow_ticks);
    all_shapes();
    test_end("call passed through untouched");
}

/* ---------------- 2. no real function ---------------- */
static void t_no_real(void)
{
    RAWINPUTDEVICELIST buf[2];
    UINT n = 2, r;
    test_begin();
    scenario_reset();
    memset(buf, 0xAA, sizeof(buf));
    f_err = 77;
    r = GetRawInputDeviceList(buf, &n, 16);         /* nothing loaded: the pointer is NULL */
    CHECK(r == ~0u && f_err == ERROR_PROC_NOT_FOUND && n == 2 && ((BYTE *)buf)[0] == 0xAA && g_game_calls == 1,
          "with no real function: returned %u, last error %u, count %u", r, f_err, n);

    /* loaded into a game whose slot points into the executable (a protector's thunk) while user32 exports no such function */
    scenario_reset();
    f_no_export = 1;
    load_slot_into_exe();
    CHECK(g_real_list == NULL && f_threads_asked == 0 && f_fopens == 1, "no real function: pointer %p, %d threads asked for, log opened %d times",
          (void *)(uintptr_t)g_real_list, f_threads_asked, f_fopens);
    LOG_HAS("; user32's GetRawInputDeviceList was not found, every call fails");
    LOG_HAS_NOT("started");
    LOG_HAS_NOT("no thread");
    f_err = 77;
    r = GetRawInputDeviceList(NULL, &n, 16);
    CHECK(r == ~0u && f_err == ERROR_PROC_NOT_FOUND && rec.calls == 0, "the export did not fail the call: %u, last error %u", r, f_err);
    DllMain(SELF, DLL_PROCESS_DETACH, (void *)1);
    LOG_HAS("exit after 0 s: game calls 1, slow 0 taking 0.0 ms");

    /* the same with user32 not loaded at all */
    scenario_reset();
    f_no_user32 = 1;
    f_slot_holds = (void *)(uintptr_t)0xdead0000;       /* in no module */
    build_image(game_libs, 4);
    CHECK(DllMain(SELF, DLL_PROCESS_ATTACH, NULL) == 1, "DllMain refused to load");
    CHECK(g_real_list == NULL && f_threads_asked == 0, "user32 not loaded: pointer %p, %d threads", (void *)(uintptr_t)g_real_list, f_threads_asked);
    test_end("no real function");
}

/* ---------------- 3. before and at the game's first call ---------------- */
static void t_startup(void)
{
    UINT n = 0, r;
    int i;
    DWORD tick_load, tick_seen;
    char want[200];
    test_begin();
    scenario_reset();
    tick_load = GetTickCount();
    load();
    CHECK(rec.calls == 0 && f_sleeps == 0, "DllMain called the real function %lu times and slept %d times", rec.calls, f_sleeps);
    CHECK(f_pins == 1 && f_cs_inits == 1 && f_threads_asked == 1 && f_closes == 1 && f_thread_proc == helper,
          "pinned %d, critical sections %d, threads asked for %d, handles closed %d", f_pins, f_cs_inits, f_threads_asked, f_closes);
    CHECK(g_real_list == real_list && g_on == 1 && g_slow_ticks == 0 && f_names_set == 0, "after DllMain: on %d, stopwatch %llu, names set %d", g_on, (unsigned long long)g_slow_ticks, f_names_set);
    CHECK(!strcmp(f_fopen_asked, "\\\\?\\unix\\tmp\\plug\\4115450\\rawinput-fix.log") && !strcmp(f_fopen_mode, "w"), "the log was opened as %s, mode %s", f_fopen_asked, f_fopen_mode);
    LOG_HAS("12:15:20 raw input rescan fix: this DLL's own thread calls GetRawInputDeviceList often enough that Wine's rescan of input devices, due every 2 s, runs on that thread and not on the game's; the game's own calls go to user32 unchanged; pid 276\n");
    snprintf(want, sizeof(want), "12:15:20 GetRawInputDeviceList: real 0x%llx (the slot's value, in user32.dll)\n", (unsigned long long)(uintptr_t)real_list);
    LOG_HAS(want);
    LOG_HAS("12:15:20 in the lines below a/b is since the line before and since load; a call is slow at 1 ms or longer; a slow call of the game \"began behind this thread\" when this thread was inside its own call as the game's began (read just before, so a few are missed)\n");
    LOG_HAS("12:15:20 thread 1234 started\n");
    LOG_HAS_NOT("timing");

    helper_begin();
    CHECK(f_sleeps == 1 && f_sleeps_cal == 1 && rec.calls == 0, "the thread's first 50 ms: %d sleeps, the last of %u ms, %lu real calls", f_sleeps, f_last_sleep, rec.calls);
    CHECK(g_ticks_per_us == 1000 && g_slow_ticks == 1000000, "calibrated to %llu ticks/us, slow from %llu", (unsigned long long)g_ticks_per_us, (unsigned long long)g_slow_ticks);
    LOG_HAS("12:15:20 timing on, 1000000000 RDTSC ticks/s measured over 50 ms against QueryPerformanceCounter\n");

    for (i = 0; i < 29; i++) helper_step();
    CHECK(rec.calls == 0 && f_names_set == 0 && f_sleeps == 30 && f_sleeps_100 == 29 && hs.state == H_WAITING,
          "before the game's first call: %lu real calls, %d names set, %d sleeps of which %d of 100 ms", rec.calls, f_names_set, f_sleeps, f_sleeps_100);
    CHECK(f_now_ns == T0 + 2950 * MS, "the clock is at %llu ms after load", (f_now_ns - T0) / MS);
    LOG_HAS_NOT("first call");
    LOG_HAS_NOT("devices:");

    f_err = 77;
    r = game_call(NULL, &n, 16);
    CHECK(r == 0 && n == 4 && f_err == 77 && T.reached == 1, "the game's first call: returned %u, %u devices, last error %u", r, n, f_err);
    CHECK(sim.rescans_by[WHO_GAME] == 1 && sim.rescans_by[WHO_HELPER] == 0 && rec_by[WHO_HELPER] == 0, "the first rescan was not the game's own");
    CHECK(g_game_slow == 1 && g_game_slow_us == 6000 && g_game_max_us == 6000 && g_game_behind == 0, "the game's first call, a 6 ms rescan: slow %d, %d us, longest %d, behind %d",
          (int)g_game_slow, (int)g_game_slow_us, (int)g_game_max_us, (int)g_game_behind);

    tick_seen = GetTickCount();
    helper_step();
    CHECK(f_names_set == 1 && !strcmp(f_name, "mgf-rawinput-fix") && !f_name_bad_handle, "the thread's name: set %d times, \"%s\"", f_names_set, f_name);
    snprintf(want, sizeof(want), "first call from the game %u ms after load: from now on this thread calls user32 while the game keeps calling", tick_seen - tick_load);
    LOG_HAS(want);
    CHECK(rec_by[WHO_HELPER] == 1 && rec.who == WHO_HELPER && rec.list == NULL && rec.count != NULL && rec.size == 16,
          "the thread's first call: %lu calls, list %p, size %u", rec_by[WHO_HELPER], rec.list, rec.size);
    CHECK(sim.rescans_by[WHO_HELPER] == 0 && hs.state == H_TIGHT && f_last_sleep == RIF_POLL_MS && g_helper_inside == 0, "after it: state %d, slept %u ms", hs.state, f_last_sleep);
    LOG_HAS("devices: 4\n");
    for (i = 0; i < 10; i++) helper_step();
    CHECK(rec_by[WHO_HELPER] == 11 && f_sleeps_2 == 11, "ten more steps: %lu calls, %d sleeps of 2 ms", rec_by[WHO_HELPER], f_sleeps_2);

    /* A tick that is under 3,000 at load (it wrapped): the thread's own record of the game's last call
     * starts at 0, which must not read as "the game called just now". */
    scenario_reset();
    f_tick_base = 0x100000000ull - 100000 + 500;
    load(), helper_begin();
    CHECK(GetTickCount() < 1000, "the test's tick is %u", GetTickCount());
    for (i = 0; i < 80; i++) helper_step();
    CHECK(rec.calls == 0 && f_names_set == 0 && f_sleeps_100 == 80 && hs.state == H_WAITING, "with a small tick and no call of the game: %lu real calls, %d sleeps of 100 ms", rec.calls, f_sleeps_100);

    /* a kernel32 without SetThreadDescription */
    scenario_reset();
    f_no_setname = 1;
    load(), helper_begin();
    game_call(NULL, &n, 16);
    helper_step();
    CHECK(f_names_set == 0 && rec_by[WHO_HELPER] == 1, "without SetThreadDescription: %d names set, %lu calls", f_names_set, rec_by[WHO_HELPER]);
    LOG_HAS("first call from the game");

    /* a game that calls before the stopwatch is calibrated: counted, not timed, passed on */
    scenario_reset();
    load();
    f_err = 77;
    r = game_call(NULL, &n, 16);
    CHECK(r == 0 && n == 4 && g_game_calls == 1 && g_game_untimed == 1 && g_game_slow == 0, "a call in the first 50 ms: %d calls, %d not timed, %d slow", (int)g_game_calls, (int)g_game_untimed, (int)g_game_slow);
    test_end("before and at the first call");
}

/* ---------------- 4. keeping Wine's 2,000 ms from running out on the game ---------------- */
struct keep { unsigned long by_game, by_helper, by_other, helper_calls, pauses; unsigned long long game_slow, game_waits, game_behind, game_ms, game_calls; };

static struct keep keep_run(const char *label, int on, unsigned secs, unsigned long long period_ns, int n_other,
                            unsigned long long lo, unsigned long long hi, unsigned long long oversleep, unsigned long long tick_base, int print)
{
    struct keep k;
    int i, j;
    scenario_reset();
    f_env_value = on ? NULL : "0";
    f_tick_base = tick_base;
    sim.rescan_lo[WHO_HELPER] = sim.rescan_lo[WHO_GAME] = lo, sim.rescan_hi[WHO_HELPER] = sim.rescan_hi[WHO_GAME] = hi;
    sim.oversleep_max = oversleep;
    for (i = 0; i < n_other; i++) sim.other_at[i] = T0 + 3000 * MS + rnd() % ((secs - 3) * 1000ull * MS);
    for (i = 1; i < n_other; i++)       /* in order of time */
        for (j = i; j > 0 && sim.other_at[j] < sim.other_at[j - 1]; j--) {
            unsigned long long x = sim.other_at[j];
            sim.other_at[j] = sim.other_at[j - 1], sim.other_at[j - 1] = x;
        }
    sim.n_other = n_other;
    load(), helper_begin();
    start_scans(T0 + 2950 * MS + rnd() % 200000000, period_ns);
    run_until(T0 + secs * 1000ull * MS);
    k.by_game = sim.rescans_by[WHO_GAME], k.by_helper = sim.rescans_by[WHO_HELPER], k.by_other = sim.rescans_by[WHO_OTHER];
    k.helper_calls = rec_by[WHO_HELPER], k.pauses = (unsigned long)hs.n[N_PAUSES];
    k.game_slow = T.game_slow, k.game_waits = T.game_slow - sim.rescans_by[WHO_GAME], k.game_behind = T.game_behind;
    k.game_ms = T.game_ns / MS, k.game_calls = T.game_calls;
    /* the DLL's own counts against the test's, taken from outside */
    CHECK((unsigned long long)g_game_calls == T.game_calls && (unsigned long long)g_game_slow == T.game_slow && (unsigned long long)g_game_slow_us == T.game_slow_us &&
          (unsigned long long)g_game_behind == T.game_behind && (unsigned long long)g_game_untimed == T.game_untimed,
          "%s: the export counted %d calls, %d slow, %d us, %d behind; the test %llu, %llu, %llu, %llu", label, (int)g_game_calls, (int)g_game_slow,
          (int)g_game_slow_us, (int)g_game_behind, T.game_calls, T.game_slow, T.game_slow_us, T.game_behind);
    CHECK(hs.n[N_CALLS] == rec_by[WHO_HELPER] && hs.n[N_SLOW] == T.helper_slow && hs.n[N_SLOW_TICKS] == T.helper_slow_ticks && hs.max_ticks == T.helper_max_ticks,
          "%s: the thread counted %llu calls and %llu slow; the test %lu and %llu", label, (unsigned long long)hs.n[N_CALLS], (unsigned long long)hs.n[N_SLOW], rec_by[WHO_HELPER], T.helper_slow);
    CHECK(g_helper_inside == 0 && hs.n[N_FAILED] == 0, "%s: g_helper_inside %d, %llu failed calls", label, (int)g_helper_inside, (unsigned long long)hs.n[N_FAILED]);
    if (print)
        printf("  %-52s rescans: game %3lu, this thread %3lu, other %2lu | game: %5llu calls, %3llu slow (%2llu waits, %2llu behind this thread), %5llu ms inside | thread: %6lu calls, %lu pauses\n",
               label, k.by_game, k.by_helper, k.by_other, k.game_calls, k.game_slow, k.game_waits, k.game_behind, k.game_ms, k.helper_calls, k.pauses);
    return k;
}

static void t_keep(void)
{
    struct keep k;
    test_begin();
    printf("keeping the clock (a model of Wine's rule with this DLL's real code; not a measurement):\n");
    k = keep_run("20 min, scan every 257 ms, rescans of 6 ms, fix on", 1, 1200, 257 * MS, 0, 6 * MS, 6 * MS, 0, 0, 1);
    CHECK(k.by_helper * 100 >= (k.by_helper + k.by_game) * 98, "fix on: %lu of %lu rescans on this DLL's thread, under 98 %%", k.by_helper, k.by_helper + k.by_game);
    CHECK(k.by_helper + k.by_game >= 560 && k.by_helper + k.by_game <= 600, "fix on: %lu rescans in 20 minutes, Wine's clock allows about 590", k.by_helper + k.by_game);
    CHECK(k.pauses == 0 && k.game_calls >= 9300, "fix on: %lu pauses, %llu game calls", k.pauses, k.game_calls);
    k = keep_run("the same, fix off (MGF_RAWINPUT_FIX=0)", 0, 1200, 257 * MS, 0, 6 * MS, 6 * MS, 0, 0, 1);
    CHECK(k.by_helper == 0 && k.helper_calls == 0 && k.by_game >= 560 && k.game_slow == k.by_game && k.game_behind == 0,
          "fix off: %lu rescans by the thread, %lu calls of the thread, %lu by the game, %llu slow game calls", k.by_helper, k.helper_calls, k.by_game, k.game_slow);
    k = keep_run("1,357 s at the measured rates, fix on", 1, 1357, 257500000, 87, 2500000, 9 * MS, 500000, 0, 1);
    CHECK(k.by_helper * 100 >= (k.by_helper + k.by_game) * 98 && k.by_other == 87, "measured rates: %lu of %lu timed rescans on this DLL's thread", k.by_helper, k.by_helper + k.by_game);
    CHECK(k.game_slow <= 40, "measured rates: %llu slow calls left on the game's thread (588 measured without the fix)", k.game_slow);
    k = keep_run("1,357 s at the measured rates, fix off", 0, 1357, 257500000, 87, 2500000, 9 * MS, 500000, 0, 1);
    CHECK(k.by_helper == 0 && k.by_game >= 560 && k.by_game <= 640, "measured rates, off: %lu rescans by the game (588 measured)", k.by_game);
    k = keep_run("the same on, Sleep(2) lasting up to 3 ms", 1, 1357, 257500000, 87, 2500000, 9 * MS, 1 * MS, 0, 1);
    CHECK(k.by_helper * 100 >= (k.by_helper + k.by_game) * 98, "long sleeps: %lu of %lu on this DLL's thread", k.by_helper, k.by_helper + k.by_game);
    k = keep_run("the same on, a scan once a second (as another game measured)", 1, 1357, 1000 * MS, 87, 2500000, 9 * MS, 500000, 0, 1);
    CHECK(k.by_helper * 100 >= (k.by_helper + k.by_game) * 98, "a scan a second: %lu of %lu on this DLL's thread", k.by_helper, k.by_helper + k.by_game);
    /* the 32-bit tick wraps 30 s into the run */
    k = keep_run("90 s across the wrap of the 32-bit tick, fix on", 1, 90, 257 * MS, 0, 6 * MS, 6 * MS, 0, 0x100000000ull - 100000 - 30000, 1);
    CHECK(k.by_game <= 2 && k.by_helper >= 40 && k.pauses == 0, "across the tick's wrap: %lu rescans by the game, %lu by the thread, %lu pauses", k.by_game, k.by_helper, k.pauses);
    CHECK(count_in_log("after 1 min:") == 1, "across the tick's wrap: no line after one minute");
    test_end("keeping the clock");
}

/* ---------------- 5. the rest after a slow call ---------------- */
static void t_quiet(void)
{
    int i, slow_seen = 0, quick_pairs = 0;
    test_begin();
    scenario_reset();
    load(), helper_begin();
    start_scans(T0 + 300 * MS, 257 * MS);
    run_until(T0 + 60000 * MS);
    for (i = 1; i < n_hc; i++) {
        unsigned long long gap = hc_at[i] - hc_end[i - 1];
        if (hc_end[i - 1] - hc_at[i - 1] >= 1 * MS) {
            slow_seen++;
            CHECK(gap >= (RIF_QUIET_MS - 16) * MS && gap <= (RIF_QUIET_MS + 50) * MS, "after a slow call the thread called again %llu ms later", gap / MS);
        } else {
            quick_pairs++;
            CHECK(gap == RIF_POLL_MS * MS, "after a quick call the thread called again %llu us later, not 2 ms", gap / 1000);
        }
    }
    CHECK(slow_seen >= 25 && quick_pairs >= 1500, "in 60 s: %d rests and %d quick calls looked at", slow_seen, quick_pairs);
    CHECK(sim.rescans_by[WHO_GAME] == 1, "the game rescanned %lu times; only its first call should have", sim.rescans_by[WHO_GAME]);
    test_end("rest after a slow call");
}

/* ---------------- 6. the game stops asking ---------------- */
static void t_pause(void)
{
    unsigned long long last_call, resume, first_after = 0;
    unsigned long by_helper_at_stop, by_game_before;
    int i, after_stop = 0, late = 0;
    test_begin();
    scenario_reset();
    load(), helper_begin();
    start_scans(T0 + 300 * MS, 257 * MS);
    sim.scan_stop = T0 + 10000 * MS;
    run_until(T0 + 10000 * MS);
    by_helper_at_stop = sim.rescans_by[WHO_HELPER];
    last_call = sim.scan_next - sim.scan_period;
    run_until(T0 + 30000 * MS);
    resume = f_now_ns + 37 * MS;        /* inside the thread's next sleep of 100 ms */
    for (i = 0; i < n_hc; i++) {
        if (hc_at[i] > last_call) after_stop++;
        if (hc_at[i] > last_call + (RIF_IDLE_MS + 16 + RIF_IDLE_POLL_MS) * MS) late++;
    }
    CHECK(late == 0, "%d calls of the thread more than 3.116 s after the game's last", late);
    CHECK(hs.n[N_PAUSES] == 1 && hs.state == H_IDLE, "pauses %llu, state %d", (unsigned long long)hs.n[N_PAUSES], hs.state);
    CHECK(sim.rescans_by[WHO_HELPER] - by_helper_at_stop <= 2, "%lu rescans by the thread after the game's last call; two at most are expected",
          sim.rescans_by[WHO_HELPER] - by_helper_at_stop);
    if (g_verbose) printf("  pause: %d calls and %lu rescans of the thread after the game's last call\n", after_stop, sim.rescans_by[WHO_HELPER] - by_helper_at_stop);
    /* the game asks again: its call is passed on and rescans on its own thread, as it would today */
    by_game_before = sim.rescans_by[WHO_GAME];
    i = n_hc;
    sim.scan_stop = NEVER, sim.scan_next = resume;
    run_until(resume + 20000 * MS);
    if (i < n_hc) first_after = hc_at[i];
    CHECK(sim.rescans_by[WHO_GAME] == by_game_before + 1, "the game's first call after the pause: %lu rescans on its thread, one expected", sim.rescans_by[WHO_GAME] - by_game_before);
    CHECK(first_after > resume && first_after <= resume + (RIF_IDLE_POLL_MS + 16) * MS, "the thread called again %llu ms after the game did", (first_after - resume) / MS);
    CHECK(sim.rescans_by[WHO_HELPER] - by_helper_at_stop >= 8, "after the pause the thread took %lu rescans in 20 s", sim.rescans_by[WHO_HELPER] - by_helper_at_stop);
    CHECK(hs.n[N_PAUSES] == 1, "pauses %llu", (unsigned long long)hs.n[N_PAUSES]);
    test_end("the game stops asking");
}

/* ---------------- 7. another thread restarts Wine's 2,000 ms ---------------- */
static void t_reset_by_other(void)
{
    unsigned long by_game0, calls0;
    unsigned long long settle = 0;      /* 2.5 s after the last injected rescan: Wine's 2,000 ms have run out once more */
    int injected_quiet = 0, injected_tight = 0;
    test_begin();
    scenario_reset();
    load(), helper_begin();
    start_scans(T0 + 300 * MS, 257 * MS);
    run_until(T0 + 5000 * MS);
    by_game0 = sim.rescans_by[WHO_GAME];
    while (f_now_ns < T0 + 90000 * MS && (injected_tight < 5 || f_now_ns < settle)) {
        /* while the thread rests, 900 ms in: it knows nothing of this rescan */
        if (hs.state == H_QUIET && injected_quiet < 5 && (DWORD)(GetTickCount() - hs.quiet_mark) >= 900 && (DWORD)(GetTickCount() - wm_last_check) >= 900) {
            unsigned long long at = f_now_ns;
            unsigned long by_helper = sim.rescans_by[WHO_HELPER];
            other_rescan();
            f_now_ns = at;      /* the other thread's time, not this one's */
            injected_quiet++;
            calls0 = rec_by[WHO_HELPER];
            while (sim.rescans_by[WHO_HELPER] == by_helper && f_now_ns < at + 4000 * MS) helper_step();
            CHECK(sim.rescans_by[WHO_HELPER] == by_helper + 1 && f_now_ns - at >= 2000 * MS && f_now_ns - at <= 2040 * MS,
                  "after another thread's rescan during the rest, the thread's next rescan came %llu ms later", (f_now_ns - at) / MS);
            CHECK(rec_by[WHO_HELPER] - calls0 >= 400, "it called %lu times while waiting for Wine's 2,000 ms", rec_by[WHO_HELPER] - calls0);
        }
        /* while the thread calls every 2 ms: its next call waits for the other's rescan and it rests */
        else if (hs.state == H_TIGHT && injected_tight < 5 && injected_quiet > injected_tight) {
            unsigned long long at = f_now_ns;
            unsigned long long slow0 = hs.n[N_SLOW];
            other_rescan();
            f_now_ns = at;
            injected_tight++;
            settle = at + 2500 * MS;
            helper_step();
            CHECK(hs.n[N_SLOW] == slow0 + 1 && hs.state == H_QUIET, "the call behind another thread's rescan: %llu slow, state %d", (unsigned long long)(hs.n[N_SLOW] - slow0), hs.state);
        }
        helper_step();
    }
    CHECK(injected_quiet == 5 && injected_tight == 5, "the test injected %d and %d rescans", injected_quiet, injected_tight);
    CHECK(sim.rescans_by[WHO_GAME] == by_game0, "the game rescanned %lu times", sim.rescans_by[WHO_GAME] - by_game0);
    CHECK(sim.rescans_by[WHO_OTHER] == 10 && sim.rescans_by[WHO_HELPER] >= 7, "%lu rescans by another thread, %lu by this DLL's", sim.rescans_by[WHO_OTHER], sim.rescans_by[WHO_HELPER]);
    test_end("clock restarted by another");
}

/* ---------------- 8. a quick call that was held up for 2 ms ---------------- */
static void t_false_slow(void)
{
    unsigned long by_game0 = 0, by_helper0 = 0, by_game_after;
    int stalled = 0;
    test_begin();
    scenario_reset();
    load(), helper_begin();
    start_scans(T0 + 300 * MS, 257 * MS);
    run_until(T0 + 10000 * MS);
    while (f_now_ns < T0 + 20000 * MS && !stalled) {
        /* the last calls before Wine's 2,000 ms run out: hold one up, so that the thread rests just when it must not */
        if (hs.state == H_TIGHT && (DWORD)(GetTickCount() - wm_last_check) >= 1968 && (DWORD)(GetTickCount() - wm_last_check) <= 2000) {
            by_game0 = sim.rescans_by[WHO_GAME], by_helper0 = sim.rescans_by[WHO_HELPER];
            sim.stall_helper = 2 * MS;
            stalled = 1;
        }
        helper_step();
    }
    CHECK(stalled && hs.state == H_QUIET && sim.rescans_by[WHO_HELPER] == by_helper0, "the held-up call: stalled %d, state %d", stalled, hs.state);
    while (sim.rescans_by[WHO_HELPER] == by_helper0 && f_now_ns < T0 + 30000 * MS) helper_step();
    by_game_after = sim.rescans_by[WHO_GAME];
    CHECK(by_game_after - by_game0 == 1, "after the held-up call the game rescanned %lu times before the thread did again; once is expected", by_game_after - by_game0);
    run_until(f_now_ns + 60000 * MS);
    CHECK(sim.rescans_by[WHO_GAME] == by_game_after && sim.rescans_by[WHO_HELPER] >= by_helper0 + 25,
          "in the minute after: %lu rescans by the game, %lu by the thread", sim.rescans_by[WHO_GAME] - by_game_after, sim.rescans_by[WHO_HELPER] - by_helper0);
    test_end("a quick call held up");
}

/* ---------------- 9. no stopwatch ---------------- */
static void t_no_timing(void)
{
    static const struct { unsigned long long mult; int qpc_stuck; const char *what; } bad[] = {
        { 0, 0, "a stopwatch that stands still" }, { 200, 0, "200e9 ticks a second" }, { 1, 1, "a QueryPerformanceCounter that stands still" } };
    unsigned c;
    int i;
    test_begin();
    for (c = 0; c < sizeof(bad) / sizeof(bad[0]); c++) {
        scenario_reset();
        f_tsc_mult = bad[c].mult, f_qpc_stuck = bad[c].qpc_stuck;
        load(), helper_begin();
        CHECK(g_slow_ticks == 0 && g_ticks_per_us == 0, "%s: the stopwatch is on (%llu)", bad[c].what, (unsigned long long)g_slow_ticks);
        LOG_HAS("timing OFF: RDTSC did not advance sensibly against QueryPerformanceCounter over ");
        LOG_HAS(" ms; slow calls are not told apart and this thread calls every 2 ms without rest\n");
        start_scans(T0 + 300 * MS, 257 * MS);
        run_until(T0 + 30000 * MS);
        CHECK(g_game_untimed == g_game_calls && g_game_calls > 200 && g_game_slow == 0, "%s: %d of %d game calls not timed, %d slow", bad[c].what, (int)g_game_untimed, (int)g_game_calls, (int)g_game_slow);
        CHECK(hs.n[N_SLOW] == 0 && hs.state == H_TIGHT && rec_by[WHO_HELPER] > 14000, "%s: the thread made %lu calls, %llu of them slow", bad[c].what, rec_by[WHO_HELPER], (unsigned long long)hs.n[N_SLOW]);
        for (i = 1; i < n_hc; i++)
            if (hc_at[i] - hc_end[i - 1] != RIF_POLL_MS * MS) break;
        CHECK(i == n_hc, "%s: call %d of the thread came %llu us after the one before, not 2 ms", bad[c].what, i, i < n_hc ? (hc_at[i] - hc_end[i - 1]) / 1000 : 0);
        CHECK(sim.rescans_by[WHO_GAME] <= 2 && sim.rescans_by[WHO_HELPER] >= 13, "%s: %lu rescans by the game, %lu by the thread", bad[c].what, sim.rescans_by[WHO_GAME], sim.rescans_by[WHO_HELPER]);
        DllMain(SELF, DLL_PROCESS_DETACH, (void *)1);
        LOG_HAS("slow 0 taking 0.0 ms, longest 0.0 ms, began behind this thread 0, not timed ");
    }
    /* off and no stopwatch: the line does not say the thread calls */
    scenario_reset();
    f_tsc_mult = 0, f_env_value = "0";
    load(), helper_begin();
    LOG_HAS("slow calls are not told apart\n");
    test_end("no stopwatch");
}

/* ---------------- 10. which calls of the game count as slow, and as behind ---------------- */
static void t_classify(void)
{
    UINT n = 0;
    unsigned long long mult;
    test_begin();
    for (mult = 1; mult <= 3; mult += 2) {
        scenario_reset();
        f_tsc_mult = mult;
        sim.rescan_lo[WHO_GAME] = sim.rescan_hi[WHO_GAME] = 0;      /* the first call's rescan takes no time here */
        load(), helper_begin();
        game_call(NULL, &n, 16);
        CHECK(g_game_slow == 0, "a call that took no time is slow");
        set_inside(1);
        sim.stall_game = 5 * MS, game_call(NULL, &n, 16);
        CHECK(g_game_slow == 1 && g_game_behind == 1 && g_game_slow_us == 5000 && g_game_max_us == 5000, "5 ms with the thread inside: slow %d, behind %d, %d us, longest %d",
              (int)g_game_slow, (int)g_game_behind, (int)g_game_slow_us, (int)g_game_max_us);
        set_inside(0);
        sim.stall_game = 3 * MS, game_call(NULL, &n, 16);
        CHECK(g_game_slow == 2 && g_game_behind == 1 && g_game_slow_us == 8000 && g_game_max_us == 5000, "3 ms with the thread outside: slow %d, behind %d, %d us, longest %d",
              (int)g_game_slow, (int)g_game_behind, (int)g_game_slow_us, (int)g_game_max_us);
        sim.stall_game = 999999, game_call(NULL, &n, 16);
        CHECK(g_game_slow == 2 && g_game_slow_us == 8000, "999.999 us counted as slow");
        sim.stall_game = 1 * MS, game_call(NULL, &n, 16);
        CHECK(g_game_slow == 3 && g_game_slow_us == 9000, "1 ms exactly not counted as slow: %d, %d us", (int)g_game_slow, (int)g_game_slow_us);
        sim.stall_game = 3600000 * MS, game_call(NULL, &n, 16);      /* an hour: more microseconds than a LONG holds */
        CHECK(g_game_slow == 4 && g_game_max_us == 0x7fffffff, "an hour-long call: slow %d, longest %d", (int)g_game_slow, (int)g_game_max_us);
        CHECK(g_game_calls == 6 && g_game_untimed == 0 && rec_by[WHO_GAME] == 6, "six calls: %d counted, %lu reached the real function", (int)g_game_calls, rec_by[WHO_GAME]);
    }
    test_end("slow and behind");
}

/* ---------------- 11. a process that does not import the function; where the log goes ---------------- */
static void expect_slot(const char *what, const struct lib *libs, int nlibs, int want_found)
{
    const BYTE *slot;
    long long rva;
    int visited;
    build_image(libs, nlibs);
    slot = find_slot(img);
    rva = lp_loader_slot(img, img_size, "user32.dll", 10, "GetRawInputDeviceList", 21, &visited);
    CHECK((slot != NULL) == want_found, "%s: the DLL %s a slot", what, slot ? "found" : "did not find");
    CHECK((slot != NULL) == (rva >= 0) && (!slot || slot == img + rva), "%s: the DLL's slot (%lld) is not the loader's (%lld)", what, slot ? (long long)(slot - img) : -1, rva);
}

static void t_dormant(void)
{
    static const char *const fn_longer[] = { "GetRawInputDeviceListX", "GetRawInputDeviceLis", "getrawinputdevicelist", 0 };
    static const char *const fn_only[] = { "GetRawInputDeviceList", 0 };
    static const struct lib second[] = { { "USER32.dll", fn_user32_other, 0, 0 }, { "user32.dll", fn_user32, 0, 0 } };
    static const struct lib mixed_case[] = { { "User32.DLL", fn_user32, 0, 0 } };
    static const struct lib other_name[] = { { "USER32", fn_user32, 0, 0 }, { "user32.dll.dll", fn_user32, 0, 0 }, { "xuser32.dll", fn_user32, 0, 0 } };
    static const struct lib no_lookup[] = { { "USER32.dll", fn_user32, 1, 0 } };
    static const struct lib no_lookup_then[] = { { "USER32.dll", fn_user32, 1, 0 }, { "user32.dll", fn_only, 0, 0 } };
    static const struct lib near_names[] = { { "USER32.dll", fn_longer, 0, 0 } };
    static const struct lib by_ordinal[] = { { "USER32.dll", fn_none, 0, 7 } };
    static const struct lib ordinal_then_name[] = { { "USER32.dll", fn_only, 0, 7 } };
    UINT n = 0, r;
    DWORD lookup;
    test_begin();

    /* the starter: nothing but the pin, and a call would still be passed on */
    scenario_reset();
    load_into(starter_libs, 2);
    CHECK(slot_rva == -1, "the loader finds a slot in the starter");
    CHECK(f_fopens == 0 && f_threads_asked == 0 && f_cs_inits == 0 && f_pins == 1 && g_log == NULL, "the starter: log opened %d times, %d threads, %d critical sections, pinned %d",
          f_fopens, f_threads_asked, f_cs_inits, f_pins);
    CHECK(g_real_list == real_list, "the starter: the export has no function to pass a call on to");
    f_err = 77;
    f_who = WHO_GAME, r = GetRawInputDeviceList(NULL, &n, 16), f_who = WHO_HELPER;   /* the slot was not taken: straight at the export */
    CHECK(r == 0 && n == 4 && f_err == 77 && rec.calls == 1, "a call in a process without a log: %u, %u devices, last error %u", r, n, f_err);
    CHECK(DllMain(SELF, DLL_PROCESS_DETACH, (void *)1) == 1 && f_fopens == 0, "the starter's exit opened a log");

    /* the DLL's search against the loader's, on import tables a linker or a protector may leave */
    scenario_reset();
    expect_slot("the game", game_libs, 4, 1);
    expect_slot("the starter", starter_libs, 2, 0);
    expect_slot("the function in the second user32 descriptor only", second, 2, 1);
    expect_slot("User32.DLL", mixed_case, 1, 1);
    expect_slot("libraries with names near user32.dll", other_name, 3, 0);
    expect_slot("a descriptor without a lookup table", no_lookup, 1, 0);
    expect_slot("one without a lookup table, then one with", no_lookup_then, 2, 1);
    expect_slot("names one letter longer, one shorter, in lower case", near_names, 1, 0);
    expect_slot("an import by ordinal only", by_ordinal, 1, 0);
    expect_slot("the name after an import by ordinal", ordinal_then_name, 1, 1);
    expect_slot("no import directory", game_libs, 0, 0);
    /* damaged images: nothing may be read outside them (the sanitizer build watches) */
    build_image(game_libs, 4);
    put32(0x80 + 24 + 56, 0x400 + 30);                  /* the image ends inside the second descriptor */
    CHECK(find_slot(img) == NULL, "an import table cut by the image's end gave a slot");
    build_image(game_libs, 4);
    put32(0x400 + 20 + 12, IMG_SIZE + 0x100);           /* USER32's name lies outside the image */
    CHECK(find_slot(img) == NULL, "a library name outside the image gave a slot");
    build_image(game_libs, 4);
    memcpy(&lookup, img + 0x400 + 20, 4);
    put64(lookup + 8, IMG_SIZE - 1);                    /* the name of the second import lies at the image's last byte */
    CHECK(find_slot(img) == NULL, "an import name at the image's end gave a slot");
    build_image(game_libs, 4);
    put32(0x400 + 20, IMG_SIZE - 12);                   /* the lookup table runs out of the image */
    CHECK(find_slot(img) == NULL, "a lookup table at the image's end gave a slot");
    build_image(game_libs, 4);
    img[0] = 'X';
    CHECK(find_slot(img) == NULL, "an image without MZ gave a slot");
    build_image(game_libs, 4);
    put32(0x3c, 0x2000);
    CHECK(find_slot(img) == NULL, "headers outside the first page gave a slot");
    build_image(game_libs, 4);
    img[0x80 + 24] = 0x0b, img[0x80 + 25] = 0x01;       /* PE32, a 32-bit image */
    CHECK(find_slot(img) == NULL, "a 32-bit image gave a slot");

    /* where the log is opened */
    scenario_reset();
    f_self_path = "Z:\\plug\\4115450\\mgf-rawinput-fix.dll";
    load();
    CHECK(!strcmp(f_fopen_asked, "Z:\\plug\\4115450\\rawinput-fix.log"), "from a drive path the log was opened as %s", f_fopen_asked);
    scenario_reset();
    f_self_path = "mgf-rawinput-fix.dll";       /* no folder: the name cannot be replaced, so there is no log */
    load();
    CHECK(f_fopens == 0 && f_threads_asked == 1 && g_real_list == real_list, "a path without a folder: log opened %d times, %d threads", f_fopens, f_threads_asked);
    {
        static char longpath[400];
        memset(longpath, 'a', sizeof(longpath) - 1), memcpy(longpath, "Z:\\", 3), longpath[200] = '\\';
        scenario_reset();
        f_self_path = longpath;                 /* longer than MAX_PATH: cut, so no log */
        load();
        CHECK(f_fopens == 0 && f_threads_asked == 1, "a path longer than MAX_PATH: log opened %d times", f_fopens);
        longpath[258] = 0, longpath[250] = '\\';    /* 258 characters: whole, but the log's name does not fit after the last backslash */
        scenario_reset();
        f_self_path = longpath;
        load();
        CHECK(f_fopens == 0 && f_threads_asked == 1, "a path with no room for the log's name: log opened %d times", f_fopens);
    }
    /* the log cannot be opened: everything else goes on */
    scenario_reset();
    f_fopen_fails = 1;
    load(), helper_begin();
    start_scans(T0 + 300 * MS, 257 * MS);
    run_until(T0 + 70000 * MS);
    CHECK(g_log == NULL && sim.rescans_by[WHO_HELPER] >= 25 && sim.rescans_by[WHO_GAME] == 1, "without a log: %lu rescans by the thread, %lu by the game", sim.rescans_by[WHO_HELPER], sim.rescans_by[WHO_GAME]);
    CHECK(DllMain(SELF, DLL_PROCESS_DETACH, (void *)1) == 1, "exit without a log");
    test_end("process without the import; log");
}

/* ---------------- 12. the chain: what the slot held at load ---------------- */
static void t_chain(void)
{
    UINT n = 0, r;
    char want[200];
    test_begin();
    /* a DLL of an earlier fix.txt line stands in the slot: it is the real function, and it is called */
    scenario_reset();
    f_slot_holds = (void *)chain_list;
    load(), helper_begin();
    CHECK(g_real_list == chain_list, "with another DLL in the slot the real function is not that DLL's");
    snprintf(want, sizeof(want), "GetRawInputDeviceList: real 0x%llx (the slot's value, in mgf-apicount2.dll)\n", (unsigned long long)(uintptr_t)chain_list);
    LOG_HAS(want);
    f_err = 77;
    r = game_call(NULL, &n, 16);
    CHECK(r == 0 && n == 4 && chain_calls == 1 && rec.calls == 1, "the game's call: the earlier DLL was called %lu times, user32 %lu", chain_calls, rec.calls);
    helper_step();
    CHECK(chain_calls == 2 && rec_by[WHO_HELPER] == 1, "the thread's call: the earlier DLL was called %lu times in all", chain_calls);

    /* that DLL fails every call for a while: counted, nothing else changes, and the game gets the failure as it is */
    sim.chain_fails = 1;
    {
        unsigned long long failed0 = hs.n[N_FAILED], calls0 = hs.n[N_CALLS];
        int i;
        for (i = 0; i < 50; i++) helper_step();
        CHECK(hs.n[N_FAILED] - failed0 == 50 && hs.n[N_CALLS] - calls0 == 50 && g_helper_inside == 0 && hs.state == H_TIGHT,
              "50 failing calls: %llu counted as failed of %llu", (unsigned long long)(hs.n[N_FAILED] - failed0), (unsigned long long)(hs.n[N_CALLS] - calls0));
        CHECK(hs.devices == 4 && count_in_log("devices:") == 1, "a failed call changed the number of devices");
        n = 9, f_err = 77;
        r = game_call(NULL, &n, 16);
        CHECK(r == ~0u && n == 9 && f_err == 1784, "the game's call while the earlier DLL fails: %u, count %u, last error %u", r, n, f_err);
        sim.chain_fails = 0;
        helper_step();
        CHECK(hs.n[N_FAILED] - failed0 == 50 && hs.devices == 4, "after the failures: %llu failed", (unsigned long long)(hs.n[N_FAILED] - failed0));
    }
    DllMain(SELF, DLL_PROCESS_DETACH, (void *)1);
    LOG_HAS(", failed 50, pauses ");

    /* the slot points into the executable, here, or nowhere: user32's own, by name */
    scenario_reset();
    load_slot_into_exe();
    CHECK(g_real_list == real_list, "a slot into the executable: the real function is not user32's by name");
    LOG_HAS("(slot points into the exe; by name in user32.dll)\n");
    scenario_reset();
    f_slot_holds = (void *)GetRawInputDeviceList;
    load();
    CHECK(g_real_list == real_list, "a slot that already points here: the real function is not user32's by name");
    LOG_HAS("(slot points here; by name in user32.dll)\n");
    scenario_reset();
    f_slot_holds = (void *)(uintptr_t)0xdead0000;
    load();
    CHECK(g_real_list == real_list, "a slot into no module: the real function is not user32's by name");
    LOG_HAS("(slot points into no module; by name in user32.dll)\n");
    test_end("the chain");
}

/* ---------------- 13. the list grows and shrinks; a size query and its list on either side of a rescan ---------------- */
static void wait_for_helper_rescan(void)
{
    unsigned long by = sim.rescans_by[WHO_HELPER];
    unsigned long long limit = f_now_ns + 5000 * MS;
    while (sim.rescans_by[WHO_HELPER] == by && f_now_ns < limit) helper_step();
    CHECK(sim.rescans_by[WHO_HELPER] == by + 1, "the thread made no rescan within 5 s");
}

static void t_grow_shrink(void)
{
    RAWINPUTDEVICELIST buf[10];
    UINT n = 0, cap, r, i;
    DWORD err;
    unsigned long by_game;
    test_begin();
    scenario_reset();
    load(), helper_begin();
    start_scans(T0 + 300 * MS, 257 * MS);
    sim.scan_fill = 0;                              /* the scans only keep the thread calling; the pair is made by hand */
    run_until(T0 + 3000 * MS);
    by_game = sim.rescans_by[WHO_GAME];

    f_err = 77, r = game_call(NULL, &n, 16);
    CHECK(r == 0 && n == 4, "size query: %u devices", n);
    f_nplugged = 5;                                 /* a pad is plugged in between the game's two calls */
    wait_for_helper_rescan();
    LOG_HAS("devices: 5, were 4 (seen by a call of this thread that took 6.000 ms)\n");
    cap = n, memset(buf, 0xAA, sizeof(buf)), f_err = 77;
    r = game_call(buf, &cap, 16), err = f_err;
    check_answer("list after the list grew", f_all, 5, buf, 10, 1, 1, 16, 4, cap, r, err, 0);
    CHECK(r == ~0u && err == ERROR_INSUFFICIENT_BUFFER && cap == 5, "the list grew between the pair: returned %u, last error %u, count %u (Wine: -1, 122, 5)", r, err, cap);
    /* the game does what a program does with that answer: again, with the new size */
    memset(buf, 0xAA, sizeof(buf)), f_err = 77;
    r = game_call(buf, &cap, 16), err = f_err;
    check_answer("list, second try", f_all, 5, buf, 10, 1, 1, 16, 5, cap, r, err, 0);

    f_err = 77, r = game_call(NULL, &n, 16);
    CHECK(r == 0 && n == 5, "size query: %u devices", n);
    f_nplugged = 3;                                 /* two devices go between the pair */
    wait_for_helper_rescan();
    LOG_HAS("devices: 3, were 5 (seen by a call of this thread that took 6.000 ms)\n");
    cap = n, memset(buf, 0xAA, sizeof(buf)), f_err = 77;
    r = game_call(buf, &cap, 16), err = f_err;
    check_answer("list after the list shrank", f_all, 3, buf, 10, 1, 1, 16, 5, cap, r, err, 0);
    CHECK(r == 3 && err == 77 && cap == 5, "the list shrank between the pair: returned %u, last error %u, count %u (Wine: 3, untouched, 5)", r, err, cap);

    /* the size query on one side of a rescan of the thread's, the list on the other, nothing plugged: the same answer */
    f_err = 77, r = game_call(NULL, &n, 16);
    wait_for_helper_rescan();
    cap = n, memset(buf, 0xAA, sizeof(buf)), f_err = 77;
    r = game_call(buf, &cap, 16), err = f_err;
    CHECK(r == 3 && err == 77 && cap == 3, "a pair around a rescan with nothing changed: returned %u, last error %u, count %u", r, err, cap);
    for (i = 0; i < 3; i++) CHECK(buf[i].hDevice == f_all[i].handle && buf[i].dwType == f_all[i].type, "entry %u", i);
    CHECK(sim.rescans_by[WHO_GAME] == by_game, "the game rescanned %lu times during all this", sim.rescans_by[WHO_GAME] - by_game);
    CHECK(hs.devices == 3 && count_in_log("devices:") == 3, "the log has %d lines about the number of devices", count_in_log("devices:"));

    /* a cable that keeps dropping: 50 lines, one notice, and no more */
    scenario_reset();
    load(), helper_begin();
    start_scans(T0 + 300 * MS, 257 * MS);
    sim.scan_fill = 0;
    for (i = 0; i < 70; i++) sim.plug[i].at = T0 + 1000 * MS + i * 2100 * MS, sim.plug[i].n = i & 1 ? 4 : 3;
    sim.n_plug = 70;
    run_until(T0 + 160000 * MS);
    CHECK(count_in_log("devices: ") == RIF_MAX_DEVICE_LINES && count_in_log("further changes of the number of devices are not written") == 1,
          "70 changes: %d lines and %d notices", count_in_log("devices: "), count_in_log("further changes of the number of devices are not written"));
    CHECK(hs.devices == wm_device_count, "the last number of devices the thread saw is %u, Wine's list has %u", hs.devices, wm_device_count);
    test_end("list grows and shrinks");
}

/* ---------------- 14. the off switch ---------------- */
static void t_off(void)
{
    static const char *const on_values[] = { "1", "00", "", "off", "0 " };
    unsigned i;
    test_begin();
    scenario_reset();
    f_env_value = "0";
    load();
    CHECK(g_on == 0 && f_threads_asked == 1 && g_real_list == real_list && f_fopens == 1, "off: on %d, %d threads, log opened %d times", g_on, f_threads_asked, f_fopens);
    LOG_HAS("12:15:20 raw input rescan fix: off (MGF_RAWINPUT_FIX=0): this DLL's thread never calls user32 and only keeps this log; the game's calls go to user32 unchanged; pid 276\n");
    LOG_HAS("thread 1234 started\n");
    helper_begin();
    CHECK(g_slow_ticks == 1000000, "off: the stopwatch was not calibrated");
    LOG_HAS("timing on, 1000000000 RDTSC ticks/s");
    start_scans(T0 + 2950 * MS, 257 * MS);
    run_until(T0 + 300500 * MS);
    CHECK(rec_by[WHO_HELPER] == 0 && hs.n[N_CALLS] == 0 && sim.rescans_by[WHO_HELPER] == 0, "off: the thread called user32 %lu times", rec_by[WHO_HELPER]);
    CHECK(sim.rescans_by[WHO_GAME] >= 140 && (unsigned long)g_game_slow == sim.rescans_by[WHO_GAME] && g_game_behind == 0,
          "off: %lu rescans, all the game's; %d slow calls counted", sim.rescans_by[WHO_GAME], (int)g_game_slow);
    CHECK(f_names_set == 1 && hs.n[N_PAUSES] == 0 && f_sleeps_2 == 0, "off: name set %d times, %llu pauses, %d sleeps of 2 ms", f_names_set, (unsigned long long)hs.n[N_PAUSES], f_sleeps_2);
    LOG_HAS(" ms after load: this thread stays out (the fix is off)\n");
    CHECK(count_in_log(" min: game calls ") == 5, "off: %d lines of counts in five minutes", count_in_log(" min: game calls "));
    LOG_HAS("; this thread's calls 0/0, slow 0/0 taking 0.0/0.0 ms, longest 0.0/0.0 ms, failed 0/0, pauses 0/0, longest 2 ms sleep 0.0/0.0 ms; devices not known\n");
    LOG_HAS_NOT("devices:");
    DllMain(SELF, DLL_PROCESS_DETACH, (void *)1);
    LOG_HAS("exit after 300 s: game calls ");
    /* only the one-character value 0 switches it off */
    for (i = 0; i < sizeof(on_values) / sizeof(on_values[0]); i++) {
        scenario_reset();
        f_env_value = on_values[i];
        load();
        CHECK(g_on == 1, "MGF_RAWINPUT_FIX=\"%s\" switched the fix off", on_values[i]);
    }
    test_end("the off switch");
}

/* ---------------- 15. the thread cannot be made ---------------- */
static void t_no_thread(void)
{
    UINT n = 0, r;
    test_begin();
    scenario_reset();
    f_thread_fails = 1;
    load();
    CHECK(f_threads_asked == 1 && f_closes == 0, "threads asked for %d, handles closed %d", f_threads_asked, f_closes);
    LOG_HAS("no thread (error 8): the game's calls go to user32 unchanged and nothing keeps the rescan off its thread\n");
    f_err = 77;
    r = game_call(NULL, &n, 16);
    CHECK(r == 0 && n == 4 && f_err == 77 && g_game_untimed == 1, "a call without the thread: %u, %u devices", r, n);
    DllMain(SELF, DLL_PROCESS_DETACH, (void *)1);
    LOG_HAS("exit after 0 s: game calls 1, slow 0 taking 0.0 ms, longest 0.0 ms, began behind this thread 0, not timed 1; this thread's calls 0,");
    test_end("no thread");
}

/* ---------------- 16. when lines of counts are written ---------------- */
static void t_minutes(void)
{
    char want[32];
    int m;
    test_begin();
    scenario_reset();
    load(), helper_begin();
    start_scans(T0 + 300 * MS, 257 * MS);
    run_until(T0 + 37 * 60000 * MS + 500 * MS);
    for (m = 1; m <= 37; m++) {
        snprintf(want, sizeof(want), " after %d min:", m);
        CHECK(count_in_log(want) == (m <= 30 || m == 35), "a game that keeps asking: %d lines after minute %d", count_in_log(want), m);
    }
    /* a game that never asks: no line at all; one that asks for a minute and then not: the lines stop */
    scenario_reset();
    load(), helper_begin();
    run_until(T0 + 12 * 60000 * MS);
    CHECK(count_in_log(" min: game calls ") == 0, "a game that never asks: %d lines of counts", count_in_log(" min: game calls "));
    scenario_reset();
    load(), helper_begin();
    start_scans(T0 + 300 * MS, 257 * MS);
    sim.scan_stop = T0 + 50000 * MS;
    run_until(T0 + 20 * 60000 * MS);
    CHECK(count_in_log(" after 1 min:") == 1 && count_in_log(" min: game calls ") == 1, "a game that asks for 50 s: %d lines of counts", count_in_log(" min: game calls "));
    LOG_HAS(", pauses 1/1, ");
    test_end("when counts are written");
}

/* ---------------- 17. several host threads at once ---------------- */
#define MT_GAME_THREADS 4
static int mt_stop;
static unsigned long mt_game_calls, mt_bad_answer, mt_bad_err_after, mt_outer_slow, mt_outer_untimed;
static unsigned long long mt_outer_max_us;
static unsigned long mt_helper_steps;

static void *mt_game(void *arg)
{
    unsigned long calls = 0, bad = 0, bad_err = 0, slow = 0, untimed = 0, round = (unsigned long)(uintptr_t)arg;
    unsigned long long max_us = 0, old;
    list_fn fn = (list_fn)(uintptr_t)rd64(img + slot_rva);
    f_who = WHO_GAME;
    while (!__atomic_load_n(&mt_stop, __ATOMIC_SEQ_CST)) {
        RAWINPUTDEVICELIST buf[6];
        UINT n = 0xdead, cap, r, i, shape = (UINT)(round++ % 3);
        unsigned long long t0, dt, lim;
        struct timespec nap = { 0, 20000 };
        /* the size query */
        f_err = 77;
        t0 = test_tsc(), r = fn(NULL, &n, 16), dt = test_tsc() - t0;
        calls++;
        if (r != 0 || (n != 3 && n != 4)) bad++;
        if (f_err != 77) bad_err++;
        lim = RIF_LOAD(g_slow_ticks);
        if (!lim) untimed++;
        else if (dt >= lim) { slow++; if (dt / RIF_LOAD(g_ticks_per_us) > max_us) max_us = dt / RIF_LOAD(g_ticks_per_us); }
        /* the list: room for all, room for two, or a wrong entry size */
        memset(buf, 0xAA, sizeof(buf));
        cap = shape == 1 ? 2 : 4;
        f_err = 77;
        t0 = test_tsc(), r = fn(buf, &cap, shape == 2 ? 15 : 16), dt = test_tsc() - t0;
        calls++;
        lim = RIF_LOAD(g_slow_ticks);
        if (!lim) untimed++;
        else if (dt >= lim) { slow++; if (dt / RIF_LOAD(g_ticks_per_us) > max_us) max_us = dt / RIF_LOAD(g_ticks_per_us); }
        if (shape == 0) {
            if ((r != 3 && r != 4) || cap != 4) bad++;
            else for (i = 0; i < 6; i++) {
                if (i < r ? buf[i].hDevice != f_all[i].handle || buf[i].dwType != f_all[i].type : ((BYTE *)&buf[i])[0] != 0xAA) { bad++; break; }
            }
            if (f_err != 77) bad_err++;
        } else if (shape == 1) {
            if (r != ~0u || (cap != 3 && cap != 4) || buf[0].hDevice != f_all[0].handle || buf[1].hDevice != f_all[1].handle || ((BYTE *)&buf[2])[0] != 0xAA) bad++;
            if (f_err != ERROR_INSUFFICIENT_BUFFER) bad_err++;
        } else {
            if (r != ~0u || cap != 4 || ((BYTE *)&buf[0])[0] != 0xAA) bad++;
            if (f_err != ERROR_INVALID_PARAMETER) bad_err++;
        }
        nanosleep(&nap, NULL);
    }
    __atomic_add_fetch(&mt_game_calls, calls, __ATOMIC_SEQ_CST), __atomic_add_fetch(&mt_bad_answer, bad, __ATOMIC_SEQ_CST);
    __atomic_add_fetch(&mt_bad_err_after, bad_err, __ATOMIC_SEQ_CST), __atomic_add_fetch(&mt_outer_slow, slow, __ATOMIC_SEQ_CST);
    __atomic_add_fetch(&mt_outer_untimed, untimed, __ATOMIC_SEQ_CST);
    for (old = __atomic_load_n(&mt_outer_max_us, __ATOMIC_SEQ_CST); max_us > old; )
        if (__atomic_compare_exchange_n(&mt_outer_max_us, &old, max_us, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST)) break;
    return NULL;
}

static void *mt_helper(void *arg)
{
    unsigned long steps = 0;
    (void)arg;
    f_who = WHO_HELPER;
    helper_begin();
    while (!__atomic_load_n(&mt_stop, __ATOMIC_SEQ_CST)) helper_step(), steps++;
    mt_helper_steps = steps;
    return NULL;
}

static void t_threads(int rounds)
{
    pthread_t game[MT_GAME_THREADS], helper_thread;
    unsigned long total_calls = 0, total_helper = 0, total_rescans = 0, total_slow = 0, total_behind = 0, total_untimed = 0, by_game = 0;
    int round, i;
    test_begin();
    for (round = 0; round < rounds; round++) {
        struct timespec nap = { 0, 5000000 };
        LONG game_max;
        scenario_reset();
        mt_stop = 0, mt_game_calls = mt_bad_answer = mt_bad_err_after = mt_outer_slow = mt_outer_untimed = 0, mt_outer_max_us = 0, mt_helper_steps = 0;
        load();
        mt_real0 = real_ns();
        f_mt = 1;
        for (i = 0; i < MT_GAME_THREADS; i++) pthread_create(&game[i], NULL, mt_game, (void *)(uintptr_t)i);
        pthread_create(&helper_thread, NULL, mt_helper, NULL);      /* after the game: some calls come before the stopwatch is calibrated */
        for (i = 0; i < 40; i++) {                                  /* 200 ms: 20 s of the game's time, a pad plugged and unplugged all along */
            nanosleep(&nap, NULL);
            pthread_mutex_lock(&mt_model);
            mt_nplugged = i & 1 ? 4 : 3;
            pthread_mutex_unlock(&mt_model);
        }
        __atomic_store_n(&mt_stop, 1, __ATOMIC_SEQ_CST);
        for (i = 0; i < MT_GAME_THREADS; i++) pthread_join(game[i], NULL);
        pthread_join(helper_thread, NULL);
        f_mt = 0, f_who = WHO_HELPER;
        game_max = g_game_max_us > hs.game_max_us ? g_game_max_us : hs.game_max_us;
        CHECK((unsigned long)g_game_calls == mt_game_calls && mt_calls_by[WHO_GAME] == mt_game_calls,
              "round %d: the game made %lu calls, the export counted %d, the real function was reached %lu times", round, mt_game_calls, (int)g_game_calls, mt_calls_by[WHO_GAME]);
        CHECK(mt_bad_answer == 0 && mt_bad_err_after == 0 && mt_bad_err_seen == 0, "round %d: %lu answers were not Wine's, %lu last errors after and %lu before were wrong",
              round, mt_bad_answer, mt_bad_err_after, mt_bad_err_seen);
        CHECK(hs.n[N_CALLS] == mt_calls_by[WHO_HELPER] && hs.n[N_FAILED] == 0, "round %d: the thread counted %llu calls, the real function saw %lu", round, (unsigned long long)hs.n[N_CALLS], mt_calls_by[WHO_HELPER]);
        /* a call that began before the stopwatch was calibrated and ended after it: one per game thread at most */
        CHECK((unsigned long)g_game_untimed >= mt_outer_untimed && (unsigned long)g_game_untimed <= mt_outer_untimed + MT_GAME_THREADS,
              "round %d: %d calls counted as not timed, the game's threads saw %lu before the stopwatch", round, (int)g_game_untimed, mt_outer_untimed);
        CHECK((unsigned long)g_game_slow <= mt_outer_slow && g_game_behind <= g_game_slow && g_game_slow + g_game_untimed <= g_game_calls,
              "round %d: slow %d (the game's threads timed %lu from outside), behind %d, not timed %d of %d", round, (int)g_game_slow, mt_outer_slow, (int)g_game_behind, (int)g_game_untimed, (int)g_game_calls);
        CHECK((g_game_slow == 0) == (g_game_slow_us == 0) && (!g_game_slow || (unsigned long long)g_game_slow_us >= (unsigned long long)g_game_slow * 990) &&
              (unsigned long long)game_max <= mt_outer_max_us && game_max <= g_game_slow_us,
              "round %d: %d slow calls took %d us, the longest %d (from outside %llu)", round, (int)g_game_slow, (int)g_game_slow_us, (int)game_max, mt_outer_max_us);
        CHECK(g_helper_inside == 0 && mt_overlap == 0 && mt_in_rescan == 0, "round %d: g_helper_inside %d, %lu rescans overlapped", round, (int)g_helper_inside, mt_overlap);
        CHECK(g_slow_ticks != 0 && mt_helper_steps > 20 && f_names_set == 1, "round %d: the thread made %lu steps, name set %d times", round, mt_helper_steps, f_names_set);
        CHECK(DllMain(SELF, DLL_PROCESS_DETACH, (void *)1) == 1 && count_in_log("exit after ") == 1, "round %d: no exit line", round);
        total_calls += mt_game_calls, total_helper += mt_calls_by[WHO_HELPER], total_slow += (unsigned long)g_game_slow, total_behind += (unsigned long)g_game_behind;
        total_untimed += (unsigned long)g_game_untimed, by_game += mt_rescans_by[WHO_GAME];
        total_rescans += mt_rescans_by[WHO_GAME] + mt_rescans_by[WHO_HELPER];
    }
    printf("  %d rounds of %d game threads and this DLL's thread: %lu game calls (%lu not timed, %lu slow, %lu behind this thread), %lu calls of the thread, %lu rescans (%lu on a game thread)\n",
           rounds, MT_GAME_THREADS, total_calls, total_untimed, total_slow, total_behind, total_helper, total_rescans, by_game);
    CHECK(total_rescans >= (unsigned long)rounds * 3 && total_helper >= (unsigned long)rounds * 20, "the rounds were too short to show anything: %lu rescans, %lu calls of the thread", total_rescans, total_helper);
    test_end("several threads at once");
}

/* ---------------- 18. a session, read back from the log ---------------- */
struct line {
    unsigned minute;
    unsigned long long gc[2], gs[2], gb[2], gu[2], hc[2], hsl[2], hf[2], hp[2];
    double gt[2], gl[2], ht[2], hl[2], sl[2];
    unsigned devices;
};

static int parse_counts(const char *text, struct line *l)
{
    return sscanf(text, "after %u min: game calls %llu/%llu, slow %llu/%llu taking %lf/%lf ms, longest %lf/%lf ms, began behind this thread %llu/%llu, "
                        "not timed %llu/%llu; this thread's calls %llu/%llu, slow %llu/%llu taking %lf/%lf ms, longest %lf/%lf ms, failed %llu/%llu, "
                        "pauses %llu/%llu, longest 2 ms sleep %lf/%lf ms; devices %u",
                  &l->minute, &l->gc[0], &l->gc[1], &l->gs[0], &l->gs[1], &l->gt[0], &l->gt[1], &l->gl[0], &l->gl[1], &l->gb[0], &l->gb[1], &l->gu[0], &l->gu[1],
                  &l->hc[0], &l->hc[1], &l->hsl[0], &l->hsl[1], &l->ht[0], &l->ht[1], &l->hl[0], &l->hl[1], &l->hf[0], &l->hf[1], &l->hp[0], &l->hp[1],
                  &l->sl[0], &l->sl[1], &l->devices);
}
static int near(double a, double b) { return a - b < 0.051 && b - a < 0.051; }

static void t_session(void)
{
    struct line l, prev;
    struct { unsigned long long gc, gs, gus, gb, gu, hc, hsl, hticks; } snap, last = { 0, 0, 0, 0, 0, 0, 0, 0 };
    unsigned long size_before;
    unsigned long long x[8];
    double d[4];
    unsigned secs, devices;
    int lines = 0;
    test_begin();
    scenario_reset();
    memset(&prev, 0, sizeof(prev));
    load(), helper_begin();
    start_scans(T0 + 2950 * MS, 257500000);
    sim.rescan_lo[WHO_HELPER] = sim.rescan_lo[WHO_GAME] = 2500000, sim.rescan_hi[WHO_HELPER] = sim.rescan_hi[WHO_GAME] = 9 * MS;
    sim.oversleep_max = 400000;
    sim.other_at[0] = T0 + 40000 * MS, sim.other_at[1] = T0 + 95000 * MS + 300000, sim.other_at[2] = T0 + 151000 * MS, sim.n_other = 3;
    sim.plug[0].at = T0 + 70000 * MS, sim.plug[0].n = 3;        /* the pad is unplugged */
    sim.plug[1].at = T0 + 100000 * MS, sim.plug[1].n = 4;       /* and plugged in again */
    sim.n_plug = 2;
    while (f_now_ns < T0 + 185000 * MS) {
        int due = (DWORD)(GetTickCount() - g_load_tick) / 60000 >= hs.next_min;
        if (due) snap.gc = T.game_calls, snap.gs = T.game_slow, snap.gus = T.game_slow_us, snap.gb = T.game_behind, snap.gu = T.game_untimed,
                 snap.hc = rec_by[WHO_HELPER], snap.hsl = T.helper_slow, snap.hticks = T.helper_slow_ticks;
        helper_step();
        if (!due) continue;
        lines++;
        CHECK(parse_counts(last_line_with(" after "), &l) == 28, "the line of counts does not read back: %s", last_line_with(" after "));
        CHECK(l.minute == (unsigned)lines, "line %d says minute %u", lines, l.minute);
        CHECK(l.gc[1] == snap.gc && l.gc[0] == snap.gc - last.gc, "minute %d: game calls %llu/%llu, the test made %llu/%llu", lines, l.gc[0], l.gc[1], snap.gc - last.gc, snap.gc);
        CHECK(l.gs[1] == snap.gs && l.gs[0] == snap.gs - last.gs, "minute %d: slow %llu/%llu, the test timed %llu/%llu", lines, l.gs[0], l.gs[1], snap.gs - last.gs, snap.gs);
        CHECK(near(l.gt[1], (double)snap.gus / 1000) && near(l.gt[0], (double)(snap.gus - last.gus) / 1000), "minute %d: taking %.1f/%.1f ms, the test timed %.3f/%.3f", lines,
              l.gt[0], l.gt[1], (double)(snap.gus - last.gus) / 1000, (double)snap.gus / 1000);
        CHECK(l.gb[1] == snap.gb && l.gb[0] == snap.gb - last.gb && l.gu[1] == snap.gu && l.gu[0] == snap.gu - last.gu, "minute %d: behind %llu/%llu, not timed %llu/%llu", lines, l.gb[0], l.gb[1], l.gu[0], l.gu[1]);
        CHECK(l.hc[1] == snap.hc && l.hc[0] == snap.hc - last.hc, "minute %d: this thread's calls %llu/%llu, the real function saw %llu/%llu", lines, l.hc[0], l.hc[1], snap.hc - last.hc, snap.hc);
        CHECK(l.hsl[1] == snap.hsl && l.hsl[0] == snap.hsl - last.hsl, "minute %d: this thread's slow calls %llu/%llu, the test timed %llu/%llu", lines, l.hsl[0], l.hsl[1], snap.hsl - last.hsl, snap.hsl);
        CHECK(near(l.ht[1], (double)snap.hticks / 1e6) && near(l.ht[0], (double)(snap.hticks - last.hticks) / 1e6), "minute %d: this thread's slow calls took %.1f/%.1f ms", lines, l.ht[0], l.ht[1]);
        CHECK(l.gl[1] >= l.gl[0] && l.gl[1] >= prev.gl[1] && l.hl[1] >= l.hl[0] && l.hl[1] >= prev.hl[1] && l.hl[0] >= 2.5 && l.hl[1] <= 14.6,
              "minute %d: longest %.1f/%.1f and %.1f/%.1f", lines, l.gl[0], l.gl[1], l.hl[0], l.hl[1]);
        CHECK(l.hf[1] == 0 && l.hp[1] == 0 && l.sl[0] >= 2.0 && l.sl[1] <= 2.4 && l.sl[1] >= l.sl[0], "minute %d: failed %llu, pauses %llu, longest sleep %.1f/%.1f", lines, l.hf[1], l.hp[1], l.sl[0], l.sl[1]);
        CHECK(l.devices == wm_device_count, "minute %d: devices %u, Wine's list has %u", lines, l.devices, wm_device_count);
        last = snap, prev = l;
    }
    CHECK(lines == 3, "%d lines of counts in 185 s", lines);
    LOG_HAS(" ms after load: from now on this thread calls user32 while the game keeps calling\n");
    LOG_HAS("devices: 4\n");
    LOG_HAS("devices: 3, were 4 (seen by a call of this thread that took ");
    LOG_HAS("devices: 4, were 3 (seen by a call of this thread that took ");
    CHECK(count_in_log("devices:") == 3, "%d lines about the number of devices", count_in_log("devices:"));
    CHECK(sim.rescans_by[WHO_HELPER] >= 80 && sim.rescans_by[WHO_OTHER] == 3, "the session: %lu rescans by the thread, %lu by another thread", sim.rescans_by[WHO_HELPER], sim.rescans_by[WHO_OTHER]);

    /* a FreeLibrary that cannot come: nothing is written and nothing is closed */
    size_before = (unsigned long)strlen(read_log());
    CHECK(DllMain(SELF, DLL_PROCESS_DETACH, NULL) == 1 && g_log != NULL && strlen(read_log()) == size_before, "DLL_PROCESS_DETACH without the process ending wrote to the log or closed it");
    CHECK(DllMain(SELF, 2 /* DLL_THREAD_ATTACH */, NULL) == 1 && DllMain(SELF, 3, NULL) == 1 && strlen(read_log()) == size_before, "a thread notification did something");
    /* the process ends */
    CHECK(DllMain(SELF, DLL_PROCESS_DETACH, (void *)1) == 1 && g_log == NULL, "the exit did not close the log");
    CHECK(sscanf(last_line_with("exit after "), "exit after %u s: game calls %llu, slow %llu taking %lf ms, longest %lf ms, began behind this thread %llu, not timed %llu; "
                 "this thread's calls %llu, slow %llu taking %lf ms, longest %lf ms, failed %llu, pauses %llu, longest 2 ms sleep %lf ms; devices %u",
                 &secs, &x[0], &x[1], &d[0], &d[1], &x[2], &x[3], &x[4], &x[5], &d[2], &d[3], &x[6], &x[7], &d[0], &devices) == 15,
          "the exit line does not read back: %s", last_line_with("exit after "));
    CHECK(secs == 185 && x[0] == T.game_calls && x[1] == T.game_slow && x[2] == T.game_behind && x[3] == T.game_untimed && x[4] == rec_by[WHO_HELPER] &&
          x[5] == T.helper_slow && x[6] == 0 && x[7] == 0 && devices == 4,
          "the exit line: %u s, game calls %llu (%llu), slow %llu (%llu), behind %llu (%llu), this thread's calls %llu (%lu), slow %llu (%llu)",
          secs, x[0], T.game_calls, x[1], T.game_slow, x[2], T.game_behind, x[4], rec_by[WHO_HELPER], x[5], T.helper_slow);
    CHECK(near(d[1], (double)T.game_max_us / 1000) && near(d[3], (double)T.helper_max_ticks / 1e6), "the exit line: longest %.1f ms (the test timed %.3f) and %.1f ms (%.3f)",
          d[1], (double)T.game_max_us / 1000, d[3], (double)T.helper_max_ticks / 1e6);
    CHECK(DllMain(SELF, DLL_PROCESS_DETACH, (void *)1) == 1 && count_in_log("exit after ") == 1, "a second exit wrote a second line");
    test_end("a session read back from the log");
}

/* ---------------- 19. odd shapes: the same call straight to Wine and through the export ---------------- */
/* Part 1 checks each answer against a table of what Wine must give. For the shapes here no table was
 * written: the count pointer lying inside the list (Wine reads the count again after every entry it writes,
 * rawinput.c:352, so an entry can change it), a capacity or an entry size with its high bit set, both
 * pointers NULL. So the test makes each call twice from the same state of the made-up world: once the way
 * the game calls today (its slot holds user32's function) and once through the export with this DLL's thread
 * at work, and compares everything a caller can see byte for byte: the value returned, the last error, the
 * whole buffer with its padding, the count, and the list Wine is left holding. Where Wine's code leaves no
 * doubt (nothing overlaps), the answer is also compared with what rawinput.c:334-373 says, written by hand
 * here. For the overlapping shapes the answer of the host's build of wine-model.h is not claimed to be Wine's
 * (Wine is built with -fno-strict-aliasing and this test is not); only that the two calls agree. */
enum { X_SAME, X_FILLED, X_SIZE, X_PARAM, X_NOACCESS };
struct odd { const char *what; int list_at, count_at; UINT size, count_in; int expect; };   /* offsets into the buffer; -1 = NULL; count_at -2 = a count outside it */
struct odd_seen { RAWINPUTDEVICELIST buf[WM_MAX_DEVICES + 2]; UINT ret, own; DWORD err; unsigned ndev, last_check; struct wm_device dev[WM_MAX_DEVICES]; };
static const struct odd odd_shapes[] = {
    { "the count is the first entry's handle, room for 2",      0,  0, 16, 2, X_SAME },
    { "the count is the first entry's handle, room for none",   0,  0, 16, 0, X_SAME },
    { "the count is the first entry's type",                    0,  8, 16, 3, X_SAME },
    { "the count is the first entry's padding",                 0, 12, 16, 4, X_SAME },
    { "the count is the second entry's handle",                 0, 16, 16, 8, X_SAME },
    { "the count is the sixth entry's type",                    0, 88, 16, 6, X_SAME },
    { "the list starts one entry after the count",             16,  0, 16, 5, X_SAME },
    { "room for 4,294,967,295",                                 0, -2, 16, 0xffffffffu, X_FILLED },
    { "room for 2,147,483,648",                                 0, -2, 16, 0x80000000u, X_FILLED },
    { "size query, the count says 4,294,967,295",              -1, -2, 16, 0xffffffffu, X_SIZE },
    { "entry size 0, no list, no count",                       -1, -1, 0, 0, X_PARAM },      /* Wine's own test: user32/tests/input.c:2004-2008 */
    { "entry size 16, no list, no count",                      -1, -1, 16, 0, X_NOACCESS },  /* user32/tests/input.c:2010-2014 */
    { "entry size 0, a list and no count",                      0, -1, 0, 0, X_PARAM },
    { "entry size 0xfffffff0",                                  0, -2, 0xfffffff0u, 4, X_PARAM },
    { "entry size 0x80000010",                                  0, -2, 0x80000010u, 4, X_PARAM },
    { "entry size 0x00010010",                                  0, -2, 0x00010010u, 4, X_PARAM },
    { "entry size 24",                                          0, -2, 24, 4, X_PARAM },
    { "entry size 8, as a 32-bit program's entry",              0, -2, 8, 4, X_PARAM },
};
static unsigned long long odd_t_prime, odd_t_call;      /* when the call through the export was primed and made: the straight call is made at the same times */

static void odd_fill(struct odd_seen *o)
{
    size_t i;
    for (i = 0; i < sizeof(o->buf); i++) ((BYTE *)o->buf)[i] = (BYTE)(0xA0 + i % 23);   /* a pattern, so that a moved entry shows */
}

static void odd_call(const struct odd *s, int through, int timed, int inside, unsigned plugged, struct odd_seen *o)
{
    static list_fn volatile stock = real_list;      /* a pointer both times, so that the compiler builds the two calls alike */
    BYTE *bytes = (BYTE *)o->buf;
    RAWINPUTDEVICELIST *list = s->list_at < 0 ? NULL : (RAWINPUTDEVICELIST *)(void *)(bytes + s->list_at);
    UINT *count = s->count_at == -1 ? NULL : s->count_at == -2 ? &o->own : (UINT *)(void *)(bytes + s->count_at);
    UINT prime = 0;
    int i;
    scenario_reset();
    f_nplugged = plugged;
    odd_fill(o);
    o->own = s->count_in;
    if (s->count_at >= 0) memcpy(bytes + s->count_at, &s->count_in, sizeof(UINT));
    if (through) {
        load();
        if (timed) helper_begin();
        odd_t_prime = f_now_ns;
        game_call(NULL, &prime, 16);            /* the game's first call: Wine's first rescan */
        if (timed) for (i = 0; i < 40; i++) helper_step();     /* this DLL's thread is now calling every 2 ms */
        CHECK(!timed || rec_by[WHO_HELPER] == 40, "%s: this DLL's thread made %lu calls in 40 steps", s->what, rec_by[WHO_HELPER]);
        set_inside(inside);
        odd_t_call = f_now_ns;
        f_err = 77;
        o->ret = game_call(list, count, s->size);
        o->err = f_err;
        CHECK(T.reached == 1 && rec.who == WHO_GAME && rec.err_seen == 77 && rec.list == (void *)list && rec.count == (void *)count && rec.size == s->size,
              "%s: the real function was reached %lu times, or not with the arguments and last error the game had", s->what, T.reached);
        CHECK(g_game_calls == 2 && g_helper_inside == inside, "%s: %d calls counted for two, g_helper_inside %d", s->what, (int)g_game_calls, (int)g_helper_inside);
    } else {
        f_who = WHO_GAME;
        f_now_ns = odd_t_prime;
        stock(NULL, &prime, 16);
        f_now_ns = odd_t_call;
        f_err = 77;
        o->ret = stock(list, count, s->size);
        o->err = f_err;
        f_who = WHO_HELPER;
    }
    CHECK(prime == plugged && sim.rescans_by[WHO_GAME] == 1 && sim.rescans_by[WHO_HELPER] == 0, "%s: the first call told of %u devices, the game rescanned %lu times",
          s->what, prime, sim.rescans_by[WHO_GAME]);
    o->ndev = wm_device_count, o->last_check = wm_last_check;
    memcpy(o->dev, wm_devices, sizeof(o->dev));
}

static void t_odd_shapes(void)
{
    static struct odd_seen a, b, clean;
    static const unsigned plugged[] = { 4, 0, 8 };
    unsigned s, p, i;
    int timed, inside;
    test_begin();
    for (s = 0; s < sizeof(odd_shapes) / sizeof(odd_shapes[0]); s++) for (p = 0; p < 3; p++) for (timed = 0; timed < 2; timed++) for (inside = 0; inside < 2; inside++) {
        const struct odd *sh = &odd_shapes[s];
        unsigned n = plugged[p];
        memset(&a, 0, sizeof(a)), memset(&b, 0, sizeof(b));
        odd_call(sh, 1, timed, inside, n, &a);      /* through the export first: it says at which times */
        odd_call(sh, 0, timed, inside, n, &b);      /* the same call straight to Wine, as the game makes it today */
        CHECK(a.ret == b.ret, "%s, %u devices: through the export the call returns %u, straight %u", sh->what, n, a.ret, b.ret);
        CHECK(a.err == b.err, "%s, %u devices: through the export the last error is %u, straight %u", sh->what, n, a.err, b.err);
        CHECK(!memcmp(a.buf, b.buf, sizeof(a.buf)), "%s, %u devices: the buffer differs between the two calls", sh->what, n);
        CHECK(a.own == b.own, "%s, %u devices: the count is %u through the export, %u straight", sh->what, n, a.own, b.own);
        CHECK(a.ndev == b.ndev && a.last_check == b.last_check && !memcmp(a.dev, b.dev, sizeof(a.dev)), "%s, %u devices: Wine is left with another list or another time of its last rescan", sh->what, n);
        if (sh->expect == X_SAME) continue;
        /* what rawinput.c:334-373 gives, by hand */
        memset(&clean, 0, sizeof(clean)), odd_fill(&clean);
        if (sh->expect == X_FILLED) {
            CHECK(a.ret == n && a.err == 77 && a.own == sh->count_in, "%s, %u devices: returned %u, last error %u, count %u", sh->what, n, a.ret, a.err, a.own);
            for (i = 0; i < n; i++)
                CHECK(a.buf[i].hDevice == f_all[i].handle && a.buf[i].dwType == f_all[i].type && !memcmp((BYTE *)&a.buf[i] + 12, (BYTE *)&clean.buf[i] + 12, 4),
                      "%s, %u devices: entry %u is not Wine's device, or its padding was written", sh->what, n, i);
            CHECK(!memcmp(&a.buf[n], &clean.buf[n], sizeof(a.buf) - n * sizeof(a.buf[0])), "%s, %u devices: something was written after the last entry", sh->what, n);
        } else {
            UINT want_ret = sh->expect == X_SIZE ? 0 : ~0u, want_own = sh->expect == X_SIZE ? n : sh->count_in;
            DWORD want_err = sh->expect == X_SIZE ? 77 : sh->expect == X_PARAM ? ERROR_INVALID_PARAMETER : ERROR_NOACCESS;
            CHECK(a.ret == want_ret && a.err == want_err && a.own == want_own, "%s, %u devices: returned %u, last error %u, count %u; Wine gives %u, %u, %u",
                  sh->what, n, a.ret, a.err, a.own, want_ret, want_err, want_own);
            CHECK(!memcmp(a.buf, clean.buf, sizeof(a.buf)), "%s, %u devices: the buffer was written", sh->what, n);
        }
    }
    test_end("odd shapes, straight and through");
}

/* ---------------- 20. the rest never outlasts Wine's 2,000 ms ---------------- */
/* RIF_QUIET_MS is 1,850 and not 2,000 because this DLL's thread counts its rest from the tick it reads when
 * its slow call returns, while Wine counts its 2,000 ms from the tick it read when that rescan began: the
 * longer the rescan, the less rest is left. 1,850 is meant to leave room for a rescan of up to
 * 135 ms (the thread's longest call read in the game: 125.4 ms, on 2026-12-10). Part 5 looks at
 * rescans of 6 ms only. Here every rescan lasts a
 * given time, up to 135 ms, and for each rescan this DLL's thread makes the test works out, from Wine's own
 * rule (rawinput.c:292: the tick must be more than 2,000 past the last rescan's) and the tick's 16 ms grain,
 * the moment Wine's 2,000 ms ran out, and how long after it the thread's call began. While the thread is
 * calling every 2 ms that is 2 ms at most. Had the thread still been resting, it would be more, and the game
 * could have been the one to rescan: the test also counts the game's rescans by what the thread was doing
 * when each began. The game's first call rescans before the thread has seen any call (as it does without
 * this DLL); now and then the game gets to a rescan first inside those 2 ms, with the thread calling
 * (about 3 in 1,357 s were reckoned with); none may begin while the thread rests.
 * A rescan of 200 ms is the control: there the rest is too long, and the test must see it. */
static unsigned long long rest_run(unsigned long long rescan_ns, unsigned long long scan_offset_ns, unsigned secs, unsigned long *by_game, unsigned long *while_resting,
                                   unsigned *rescans)
{
    unsigned long long worst = 0;
    scenario_reset();
    sim.rescan_lo[WHO_HELPER] = sim.rescan_hi[WHO_HELPER] = sim.rescan_lo[WHO_GAME] = sim.rescan_hi[WHO_GAME] = rescan_ns;
    sim.scan_fill = 0;
    load(), helper_begin();
    start_scans(T0 + 300 * MS + scan_offset_ns, 257500000);
    *rescans = 0;
    while (f_now_ns < T0 + secs * 1000ull * MS) {
        unsigned int last_check = wm_last_check;        /* this thread's call comes first in a step, before anything of the game's */
        unsigned long before = sim.rescans_by[WHO_HELPER];
        helper_step();
        if (sim.rescans_by[WHO_HELPER] != before) {
            /* f_tick_base is 0 here: the tick is the clock in ms, rounded down to 16. Wine's 2,000 ms ran out at the first such tick above last_check + 2000. */
            unsigned long long open_ns = ((unsigned long long)last_check + 2001 + 15) / 16 * 16 * MS, began = hc_at[n_hc - 1];
            if (began > open_ns && began - open_ns > worst) worst = began - open_ns;
            CHECK(began >= open_ns, "a rescan by this DLL's thread began %llu us before Wine's 2,000 ms ran out: the test's arithmetic is wrong", (open_ns - began) / 1000);
            (*rescans)++;
        }
    }
    *by_game = sim.rescans_by[WHO_GAME], *while_resting = sim.game_rescans_in[H_QUIET];
    CHECK(sim.game_rescans_in[H_WAITING] == 1 && sim.game_rescans_in[H_IDLE] == 0 && sim.game_rescans_in[H_TIGHT] + sim.game_rescans_in[H_QUIET] + 1 == sim.rescans_by[WHO_GAME],
          "the game's rescans: %lu before this DLL's thread saw a call, %lu with it paused, %lu of %lu in all accounted for", sim.game_rescans_in[H_WAITING],
          sim.game_rescans_in[H_IDLE], sim.game_rescans_in[H_WAITING] + sim.game_rescans_in[H_TIGHT] + sim.game_rescans_in[H_QUIET], sim.rescans_by[WHO_GAME]);
    return worst;
}

static void t_rest_margin(void)
{
    static const unsigned ms[] = { 1, 3, 6, 9, 16, 25, 33, 50, 64, 100, 120, 128, 135 };
    unsigned i, o, rescans, first_bad = 0, d, all_rescans = 0;
    unsigned long by_game, resting, game_first = 0;
    unsigned long long worst, worst_all = 0;
    test_begin();
    for (i = 0; i < sizeof(ms) / sizeof(ms[0]); i++) for (o = 0; o < 4; o++) {
        /* 0.37 ms more than a round number and four starts of the game's scan, so that the rescans fall everywhere in the tick's 16 ms */
        worst = rest_run(ms[i] * MS + 370000, o * 4100000ull, 60, &by_game, &resting, &rescans);
        if (worst > worst_all) worst_all = worst;
        game_first += by_game - 1, all_rescans += rescans + (unsigned)by_game - 1;
        CHECK(worst <= RIF_POLL_MS * MS, "rescans of %u ms: one of this DLL's thread began %llu us after Wine's 2,000 ms ran out; while it calls every 2 ms that is 2,000 us at most",
              ms[i], worst / 1000);
        CHECK(resting == 0, "rescans of %u ms: %lu rescans by the game began while this DLL's thread was resting", ms[i], resting);
        CHECK(by_game <= 3, "rescans of %u ms: the game rescanned %lu times in 60 s", ms[i], by_game);
        CHECK(rescans + by_game - 1 >= 24 && rescans <= 31, "rescans of %u ms: this DLL's thread made %u in 60 s", ms[i], rescans);
    }
    worst = rest_run(200 * MS + 370000, 0, 60, &by_game, &resting, &rescans);
    CHECK(worst > 20 * MS, "the control: with rescans of 200 ms the thread's rest outlasts Wine's 2,000 ms, and the test saw at most %llu us of it", worst / 1000);
    printf("the control, rescans of 200 ms: this DLL's thread began a rescan up to %llu ms after Wine's 2,000 ms ran out, and %lu of the game's rescans began while it rested\n", worst / MS, resting);
    for (d = 136; d <= 200 && !first_bad; d++)
        for (o = 0; o < 4 && !first_bad; o++)
            if (rest_run(d * MS + 370000, o * 4100000ull, 60, &by_game, &resting, &rescans) > RIF_POLL_MS * MS) first_bad = d;
    printf("the rest after a slow call (a model, not a measurement): with rescans of 1 to 135 ms this DLL's thread was calling again every time Wine's 2,000 ms ran out\n"
           "  (its call began %llu us after, at most); the game got to %lu of %u rescans first, all with the thread calling, none with it resting;\n"
           "  the shortest rescan after which the thread was still resting: %u ms (the thread's longest call read in the game: 125.4 ms)\n", worst_all / 1000, game_first, all_rescans, first_bad);
    CHECK(first_bad > 135, "the rest is already too long after rescans of %u ms; up to 135 ms are meant to be safe", first_bad);
    test_end("rest against long rescans");
}

int main(int argc, char **argv)
{
    int rounds = 25, i;
    for (i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--mt-rounds") && i + 1 < argc) rounds = atoi(argv[++i]);
        else if (!strcmp(argv[i], "-v")) g_verbose = 1;
    }
    snprintf(f_log_path, sizeof(f_log_path), "%s.log", argv[0]);
    t_passthrough();
    t_no_real();
    t_startup();
    t_keep();
    t_quiet();
    t_pause();
    t_reset_by_other();
    t_false_slow();
    t_no_timing();
    t_classify();
    t_dormant();
    t_chain();
    t_grow_shrink();
    t_off();
    t_no_thread();
    t_minutes();
    t_threads(rounds);
    t_session();
    t_odd_shapes();
    t_rest_margin();
    if (g_failed) printf("FAILED: %d of %d checks\n", g_failed, g_checks);
    else printf("wrapper test: %d checks, all passed\n", g_checks);
    return g_failed != 0;
}
