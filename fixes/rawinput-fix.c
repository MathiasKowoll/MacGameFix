/*
 * rawinput-fix.c -- keeps Wine's rescan of the raw input devices off the
 * thread of a game that asks GetRawInputDeviceList several times a second. For
 * a game with one frame a few milliseconds longer than its neighbours about 26
 * times a minute (Phantom Blade Zero); nothing in it is that game's.
 *
 * WHAT IT FIXES. In play, about every 2.3 seconds, one frame is 2 to 25 ms
 * longer than the frames around it. The game's thread is held in that time:
 * it is inside GetRawInputDeviceList, waiting for Wine to close and reopen
 * every mouse, keyboard and HID device.
 *
 * WHERE IT COMES FROM. Phantom Blade Zero's own code reads the DualSense's
 * Create button, and to find the pad it asks GetRawInputDeviceList twice (the
 * size, then the list) every 0.25 s on the thread that pumps messages, the
 * one named "GameThread". Wine 11.21 (CrossOver 27.0.0.41303, which
 * NotProton's runners are built from) rebuilds its list of devices inside
 * that call whenever more than 2,000 ms have passed since it last did, in
 * the thread that calls, with its lock held from start to end:
 * rawinput_update_device_list in dlls/win32u/rawinput.c closes every device
 * and reads them all again from the prefix's registry. Wine c63da7c412,
 * "win32u: Only rescan rawinput devices if the devices config could have
 * changed.", by Paul Gofman of CodeWeavers (in Wine from 11.22; Valve's
 * Proton has it as a8aac02c58, CW-Bug-Id #27978), rescans only when the
 * DeviceClasses registry key has changed. That change is the fix for every
 * game; this DLL is the stand-in for one game until the runner carries it.
 *
 * WHAT IT DOES. It answers nothing itself. Its own thread makes the size
 * query the game makes, often enough to be the caller that finds the 2,000 ms
 * passed, so Wine's rescan runs on that thread; the game's calls go to user32
 * with their arguments untouched and find the list just rebuilt. The thread
 * calls nothing before the game's first call and stops 3 s after the game's
 * last. After a call of its own that took 1 ms or longer (a rescan, or a wait
 * behind somebody else's) it rests 1,850 ms, because Wine cannot rescan again
 * before 2,000 ms; then it calls every 2 ms until the next slow call.
 * RegisterRawInputDevices, which rescans every time it is called, is not
 * touched: only the Wine change helps there.
 * Measured without this DLL (2026-12-10, 1,357 s of play): 10,066 calls, all
 * from "GameThread", 588 of them of 1 ms or longer (5.8 ms on average, the
 * longest 24.3 ms), and of the 524 of those that fell in a counted frame 515
 * fell in a frame of 16.667 ms or longer. With this DLL the same day, a
 * counting DLL in front of it, three runs, each played with a controller (on
 * Bluetooth and on a USB cable). 3,632 s: 26,924 calls of the game, 38 of
 * them of 1 ms or longer (172.9 ms in all, the longest 16.6 ms), 24 of those
 * begun while this DLL's thread was inside its own call; the thread made
 * 141,369 calls, 1,706 of them of 1 ms or longer (the longest 57.7 ms). 537
 * s: 3,724 calls, 8 of 1 ms or longer (the longest 5.8 ms). 1,497 s: 10,928
 * calls, 34 of 1 ms or longer (377.8 ms in all, the longest 30.2 ms), 27 of
 * those begun while the thread was inside its own call; the thread's 694 slow
 * calls took 12.6 ms on average there (5.2 ms in the first run), the longest
 * 125.4 ms. This DLL moves the scan to its own thread and does not make it
 * cheaper: in the third run Wine's server was slow for another reason from
 * the tenth minute to the exit, at its worst for about ten minutes, in which
 * the thread's slow calls took 10 to 30 ms on average in each minute (4 to 6
 * ms before, 10 to 15 ms in the six minutes after), and a call of the game
 * that begins during one waits for it. That slowing rose with the DLL loaded,
 * had only partly eased when the game was quit, and was seen once the same
 * day without it. The game ran each time with the DLL loaded, its protection
 * included, and closed normally: this DLL's log of the first and third run
 * ends with its exit line, and the counting DLL's log has the second run's
 * exit (this DLL's log of that run was overwritten by the third). Not
 * measured: whether the frames as a whole are steadier.
 *
 * WHERE IT HOOKS. Nowhere by itself: it exports GetRawInputDeviceList and
 * nothing else. NotProton's "Game fix" row loads it with mgf-game-fixes.dll,
 * whose fix.txt line "<exe>|mgf-rawinput-fix.dll|user32.dll:GetRawInputDeviceList"
 * points the game's import of that function here (mgf-game-fixes.c). The
 * real one is what the game's import held when this DLL was loaded, so that a
 * DLL of an earlier fix.txt line stays in the chain; when that is no library's
 * function it is found by name in user32.dll. A process whose executable does
 * not import the function (the game's small starter has the same file name)
 * gets no thread and no log. MGF_RAWINPUT_FIX=0 in the environment keeps the
 * thread from calling user32 and changes nothing else: the run to compare
 * with. Logs to rawinput-fix.log beside itself: lines at load, the counts
 * every minute to minute 30 and then every 5 minutes when they changed, a
 * line when the number of devices changes, and the counts at exit. The
 * exported function writes nothing and waits for nothing of this DLL's.
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>
#include "mgvf-self.h"

#define LOG_NAME "rawinput-fix.log"
#define FN_NAME "GetRawInputDeviceList"

#define RIF_POLL_MS 2               /* between two calls of this DLL's thread while Wine's 2,000 ms may run out */
#define RIF_QUIET_MS 1850           /* no call for this long after a slow one: Wine cannot rescan before 2,000 ms */
#define RIF_IDLE_MS 3000            /* no call from the game for this long: this DLL's thread stops calling */
#define RIF_IDLE_POLL_MS 100        /* how often the thread looks for a call from the game while it is not calling */
#define RIF_CAL_MS 50               /* the stretch RDTSC is measured over, from load */
#define RIF_SLOW_US 1000            /* a call is slow from here on */
#define RIF_MAX_DEVICE_LINES 50     /* lines about the number of devices; a bad cable must not fill the log */

/* The host test puts atomic loads and stores here: a plain read of a volatile is one instruction on
 * x86-64, but ThreadSanitizer cannot know that and reports it. It also replaces the stopwatch. */
#ifndef RIF_LOAD
#define RIF_LOAD(x) (x)
#define RIF_STORE(x, v) ((x) = (v))
#endif
#ifndef RIF_TSC
#define RIF_TSC() __builtin_ia32_rdtsc()
#endif

typedef UINT (WINAPI *list_fn)(RAWINPUTDEVICELIST *, UINT *, UINT);
typedef HRESULT (WINAPI *name_fn)(HANDLE, const WCHAR *);

static list_fn g_real_list;                 /* set once in DllMain, before the loader points the slot here */
static volatile LONG g_game_calls;          /* every call that reached the export */
static volatile LONG g_game_untimed;        /* calls made before the stopwatch was calibrated */
static volatile LONG g_game_slow;           /* timed calls of RIF_SLOW_US or longer */
static volatile LONG g_game_slow_us;        /* their sum, microseconds */
static volatile LONG g_game_max_us;         /* the longest since this DLL's thread last took it for a line */
static volatile LONG g_game_behind;         /* slow calls that began while this DLL's thread was inside the real function */
static volatile LONG g_helper_inside;       /* 1 while this DLL's thread is inside the real function */
static volatile ULONG64 g_ticks_per_us;     /* RDTSC ticks per microsecond; written before g_slow_ticks */
static volatile ULONG64 g_slow_ticks;       /* RIF_SLOW_US in RDTSC ticks; 0 until calibrated, and 0 means "do not time" */

static CRITICAL_SECTION g_cs;
static FILE *g_log;
static name_fn g_set_name;                  /* kernel32's SetThreadDescription, asked for by name; NULL where there is none */
static int g_on;                            /* 0 with MGF_RAWINPUT_FIX=0 */
static LARGE_INTEGER g_qpf, g_qpc0;         /* where the measurement of RDTSC starts */
static ULONG64 g_tsc0;
static DWORD g_load_tick;

static void log_msg(const char *fmt, ...)
{
    va_list ap;
    SYSTEMTIME t;
    if (!g_log) return;
    GetLocalTime(&t);
    EnterCriticalSection(&g_cs);
    fprintf(g_log, "%02d:%02d:%02d ", t.wHour, t.wMinute, t.wSecond);
    va_start(ap, fmt); vfprintf(g_log, fmt, ap); va_end(ap);
    fputc('\n', g_log); fflush(g_log);
    LeaveCriticalSection(&g_cs);
}

/* Interlocked operations and nothing else: this runs on the game's thread. */
static void note_slow(ULONG64 dt, LONG behind)
{
    ULONG64 per = RIF_LOAD(g_ticks_per_us), us64 = per ? dt / per : 0;
    LONG us = us64 > 0x7fffffff ? 0x7fffffff : (LONG)us64, seen;
    int tries;
    InterlockedIncrement(&g_game_slow);
    InterlockedExchangeAdd(&g_game_slow_us, us);
    if (behind) InterlockedIncrement(&g_game_behind);
    /* Four tries at most: a longest call lost to another thread of the game is a number of the log a
     * little low, and the game's thread must not loop here. */
    for (tries = 0, seen = RIF_LOAD(g_game_max_us); tries < 4 && us > seen; tries++) {
        LONG was = InterlockedCompareExchange(&g_game_max_us, us, seen);
        if (was == seen) break;
        seen = was;
    }
}

/* The game's call, passed on as it came. The real function sees the caller's last error and the
 * caller sees the real function's: nothing before or after the real call touches it. Written
 * GetRawInputDeviceList(...) in this file would be a call to this function, so the real one is only
 * ever called through its pointer. */
__declspec(dllexport) UINT WINAPI GetRawInputDeviceList(RAWINPUTDEVICELIST *list, UINT *count, UINT size)
{
    list_fn real = g_real_list;
    ULONG64 slow = RIF_LOAD(g_slow_ticks), t0, dt;
    LONG behind;
    UINT ret;
    InterlockedIncrement(&g_game_calls);
    if (!real) { SetLastError(ERROR_PROC_NOT_FOUND); return ~0u; }
    if (!slow) { InterlockedIncrement(&g_game_untimed); return real(list, count, size); }
    /* Read before the call: a wait that starts in the microseconds between this read and Wine's lock is
     * counted as not behind this DLL's thread. The log's head says so. */
    behind = RIF_LOAD(g_helper_inside);
    t0 = RIF_TSC();
    ret = real(list, count, size);
    dt = RIF_TSC() - t0;
    if (dt >= slow) note_slow(dt, behind);
    return ret;
}

/* ------------------------------------------------------------------------------------------
 * The numbers of the log.
 * ---------------------------------------------------------------------------------------- */
enum { H_WAITING, H_IDLE, H_TIGHT, H_QUIET };
enum { N_GAME_CALLS, N_GAME_SLOW, N_GAME_SLOW_US, N_GAME_BEHIND, N_GAME_UNTIMED,
       N_CALLS, N_SLOW, N_SLOW_TICKS, N_FAILED, N_PAUSES, N_COUNT };

/* While the game runs, this DLL's thread alone writes here; DllMain sets next_min before it starts that
 * thread. For the exit line DllMain fills the N_GAME_ entries and game_max_us itself and reads the rest,
 * after Wine's server has told that thread to end and without waiting for it: a number in that line can
 * be one step old. */
static struct {
    int state;                      /* H_WAITING until the game's first call */
    LONG seen_calls;                /* g_game_calls at the last look */
    DWORD active_tick;              /* GetTickCount when a new call of the game was last seen */
    DWORD quiet_mark;               /* GetTickCount when the last slow call of this thread returned */
    DWORD next_min;                 /* the minute after load at which the next line of counts is due */
    ULONG64 n[N_COUNT];             /* since load; the N_GAME_ entries are filled when a line is written */
    ULONG64 at_line[N_COUNT];       /* the same at the line before */
    ULONG64 max_ticks, max_ticks_line;      /* this thread's longest call: since load, since the line before */
    ULONG64 max_sleep, max_sleep_line;      /* its longest Sleep(RIF_POLL_MS), in RDTSC ticks */
    LONG game_max_us;               /* the game's longest call up to the line before */
    UINT devices;                   /* what the last call that did not fail said */
    int devices_known;
    unsigned device_lines;
} hs;

static ULONG64 ticks_to_us(ULONG64 ticks)
{
    ULONG64 per = RIF_LOAD(g_ticks_per_us);
    return per ? ticks / per : 0;
}

/* "3.1" for 3,149 microseconds, or "6.214" with three decimals. */
static const char *ms_text(char *out, size_t len, ULONG64 us, int decimals)
{
    if (decimals == 3) snprintf(out, len, "%llu.%03u", (unsigned long long)(us / 1000), (unsigned)(us % 1000));
    else snprintf(out, len, "%llu.%u", (unsigned long long)((us + 50) / 1000), (unsigned)((us + 50) % 1000 / 100));
    return out;
}

/* One number of a line of counts: "since the line before/since load", or at exit the latter alone. */
static char *put(char *o, char *end, const char *label, int both, ULONG64 a, ULONG64 b, int as_ms, const char *unit)
{
    char ta[32], tb[32];
    if (as_ms) ms_text(ta, sizeof(ta), a, 1), ms_text(tb, sizeof(tb), b, 1);
    else snprintf(ta, sizeof(ta), "%llu", (unsigned long long)a), snprintf(tb, sizeof(tb), "%llu", (unsigned long long)b);
    o += snprintf(o, (size_t)(end - o), "%s %s%s%s%s", label, both ? ta : "", both ? "/" : "", tb, unit);
    return o < end ? o : end - 1;
}

/* The line of counts. exit_s < 0: a line while the game runs, written by this DLL's thread, which then
 * starts a new "since the line before". Otherwise the exit line, written by DllMain. */
static void counts_line(DWORD minute, long exit_s)
{
    char line[640], *o = line, *end = line + sizeof(line), when[40], dev[24];
    ULONG64 *n = hs.n, *p = hs.at_line;
    int both = exit_s < 0, i;
    LONG game_max;
    n[N_GAME_CALLS] = (DWORD)RIF_LOAD(g_game_calls);
    n[N_GAME_SLOW] = (DWORD)RIF_LOAD(g_game_slow);
    n[N_GAME_SLOW_US] = (DWORD)RIF_LOAD(g_game_slow_us);
    n[N_GAME_BEHIND] = (DWORD)RIF_LOAD(g_game_behind);
    n[N_GAME_UNTIMED] = (DWORD)RIF_LOAD(g_game_untimed);
    if (both) {
        /* Only when a number changed: a game left paused overnight must not write a line every 5 minutes. */
        for (i = 0; i < N_COUNT && n[i] == p[i]; i++) ;
        if (i == N_COUNT) return;
        /* The game's longest call since the line before: taken, and the game's threads start again from 0. */
        game_max = InterlockedExchange(&g_game_max_us, 0);
        snprintf(when, sizeof(when), "after %lu min:", (unsigned long)minute);
    } else {
        game_max = RIF_LOAD(g_game_max_us);
        snprintf(when, sizeof(when), "exit after %ld s:", exit_s);
    }
    if (game_max > hs.game_max_us) hs.game_max_us = game_max;
    if (hs.devices_known) snprintf(dev, sizeof(dev), "%u", hs.devices);
    else snprintf(dev, sizeof(dev), "not known");
    o += snprintf(o, (size_t)(end - o), "%s", when);
    o = put(o, end, " game calls", both, n[N_GAME_CALLS] - p[N_GAME_CALLS], n[N_GAME_CALLS], 0, ",");
    o = put(o, end, " slow", both, n[N_GAME_SLOW] - p[N_GAME_SLOW], n[N_GAME_SLOW], 0, "");
    o = put(o, end, " taking", both, n[N_GAME_SLOW_US] - p[N_GAME_SLOW_US], n[N_GAME_SLOW_US], 1, " ms,");
    o = put(o, end, " longest", both, (ULONG64)game_max, (ULONG64)hs.game_max_us, 1, " ms,");
    o = put(o, end, " began behind this thread", both, n[N_GAME_BEHIND] - p[N_GAME_BEHIND], n[N_GAME_BEHIND], 0, ",");
    o = put(o, end, " not timed", both, n[N_GAME_UNTIMED] - p[N_GAME_UNTIMED], n[N_GAME_UNTIMED], 0, ";");
    o = put(o, end, " this thread's calls", both, n[N_CALLS] - p[N_CALLS], n[N_CALLS], 0, ",");
    o = put(o, end, " slow", both, n[N_SLOW] - p[N_SLOW], n[N_SLOW], 0, "");
    o = put(o, end, " taking", both, ticks_to_us(n[N_SLOW_TICKS] - p[N_SLOW_TICKS]), ticks_to_us(n[N_SLOW_TICKS]), 1, " ms,");
    o = put(o, end, " longest", both, ticks_to_us(hs.max_ticks_line), ticks_to_us(hs.max_ticks), 1, " ms,");
    o = put(o, end, " failed", both, n[N_FAILED] - p[N_FAILED], n[N_FAILED], 0, ",");
    o = put(o, end, " pauses", both, n[N_PAUSES] - p[N_PAUSES], n[N_PAUSES], 0, ",");
    snprintf(when, sizeof(when), " longest %d ms sleep", RIF_POLL_MS);
    o = put(o, end, when, both, ticks_to_us(hs.max_sleep_line), ticks_to_us(hs.max_sleep), 1, " ms;");
    snprintf(o, (size_t)(end - o), " devices %s", dev);
    log_msg("%s", line);
    if (both) {
        memcpy(p, n, sizeof(hs.n));
        hs.max_ticks_line = hs.max_sleep_line = 0;
    }
}

/* A line when the number of devices Wine lists changes: what unplugging and plugging the pad looks like. */
static void device_line(UINT devices, ULONG64 dt)
{
    char took[32];
    if (hs.devices_known && devices == hs.devices) return;
    if (hs.device_lines < RIF_MAX_DEVICE_LINES) {
        if (!hs.devices_known) log_msg("devices: %u", devices);
        else if (!RIF_LOAD(g_ticks_per_us)) log_msg("devices: %u, were %u", devices, hs.devices);
        else log_msg("devices: %u, were %u (seen by a call of this thread that took %s ms)", devices, hs.devices,
                     ms_text(took, sizeof(took), ticks_to_us(dt), 3));
    } else if (hs.device_lines == RIF_MAX_DEVICE_LINES) {
        log_msg("further changes of the number of devices are not written");
    }
    if (hs.device_lines <= RIF_MAX_DEVICE_LINES) hs.device_lines++;
    hs.devices = devices, hs.devices_known = 1;
}

/* a * b / c without losing the high half of the product; all ones when the result does not fit. */
static ULONG64 muldiv64(ULONG64 a, ULONG64 b, ULONG64 c)
{
    ULONG64 a0 = (DWORD)a, a1 = a >> 32, b0 = (DWORD)b, b1 = b >> 32;
    ULONG64 p00 = a0 * b0, p01 = a0 * b1, p10 = a1 * b0, p11 = a1 * b1;
    ULONG64 mid = (p00 >> 32) + (DWORD)p01 + (DWORD)p10;
    ULONG64 lo = (mid << 32) | (DWORD)p00;
    ULONG64 hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);
    ULONG64 q = 0, r = hi;
    int i;
    if (!c || hi >= c) return ~(ULONG64)0;
    for (i = 63; i >= 0; i--) {
        int carry = (int)(r >> 63);
        r = (r << 1) | ((lo >> i) & 1);
        q <<= 1;
        if (carry || r >= c) { r -= c; q |= 1; }
    }
    return q;
}

/* RDTSC against QueryPerformanceCounter, from the pair DllMain took to now. An answer that makes no
 * sense leaves both units 0: the export then times nothing and this thread never rests. */
static void calibrate(void)
{
    LARGE_INTEGER q;
    ULONG64 dt, dq, tps = 0, ms = 0;
    QueryPerformanceCounter(&q);
    dt = RIF_TSC() - g_tsc0;
    if (q.QuadPart > g_qpc0.QuadPart && g_qpf.QuadPart > 0) {
        dq = (ULONG64)(q.QuadPart - g_qpc0.QuadPart);
        ms = muldiv64(dq, 1000, (ULONG64)g_qpf.QuadPart);
        tps = muldiv64(dt, (ULONG64)g_qpf.QuadPart, dq);
    }
    if (tps >= 1000000 && tps <= 100000000000ull) {
        /* The unit the export divides by first, the one that switches its timing on last. */
        RIF_STORE(g_ticks_per_us, tps / 1000000);
        RIF_STORE(g_slow_ticks, tps / (1000000 / RIF_SLOW_US));
        log_msg("timing on, %llu RDTSC ticks/s measured over %llu ms against QueryPerformanceCounter",
                (unsigned long long)tps, (unsigned long long)ms);
    } else {
        log_msg("timing OFF: RDTSC did not advance sensibly against QueryPerformanceCounter over %llu ms; slow calls are not told apart%s",
                (unsigned long long)ms, g_on ? " and this thread calls every 2 ms without rest" : "");
    }
}

/* ------------------------------------------------------------------------------------------
 * This DLL's thread.
 * ---------------------------------------------------------------------------------------- */

/* The one place this thread calls user32: the size query the game itself makes. Wine answers 0 and
 * writes the number of devices; when more than 2,000 ms have passed since its last rescan, this is the
 * call that rescans. */
static __attribute__((noinline)) UINT rif_poll(ULONG64 *dt)
{
    UINT n = 0, r;
    ULONG64 t0;
    RIF_STORE(g_helper_inside, 1);
    t0 = RIF_TSC();
    r = g_real_list(NULL, &n, sizeof(RAWINPUTDEVICELIST));
    *dt = RIF_TSC() - t0;
    RIF_STORE(g_helper_inside, 0);
    return r == ~0u ? ~0u : n;
}

/* The first 50 ms: what the counting DLL's thread did in the measured session, a sleep and one
 * QueryPerformanceCounter, and nothing else. */
static void helper_begin(void)
{
    Sleep(RIF_CAL_MS);
    calibrate();
}

/* One step. Every tick compared here was read by this thread: no time stamp crosses threads. */
static __attribute__((noinline)) void helper_step(void)
{
    DWORD now = GetTickCount(), since, minute = (DWORD)(now - g_load_tick) / 60000;
    LONG calls;
    ULONG64 dt, slow, t;
    UINT devices;

    if (minute >= hs.next_min) {
        counts_line(minute, -1);
        hs.next_min = minute < 30 ? minute + 1 : (minute / 5 + 1) * 5;
    }

    calls = RIF_LOAD(g_game_calls);
    if (calls != hs.seen_calls) {
        hs.seen_calls = calls;
        hs.active_tick = now;
        if (hs.state == H_WAITING) {
            /* Until now this thread only slept: the game's first answer was Wine's, and its first
             * rescan was not caused from here. The name is put on only now for the same reason. */
            hs.state = H_IDLE;
            if (g_set_name) g_set_name(GetCurrentThread(), L"mgf-rawinput-fix");
            log_msg("first call from the game %lu ms after load: %s", (unsigned long)(DWORD)(now - g_load_tick),
                    g_on ? "from now on this thread calls user32 while the game keeps calling"
                         : "this thread stays out (the fix is off)");
        }
    }

    /* Wine rescans because of this DLL only while the game is asking. */
    if (!g_on || hs.state == H_WAITING || (DWORD)(now - hs.active_tick) >= RIF_IDLE_MS) {
        if (hs.state == H_TIGHT || hs.state == H_QUIET) hs.state = H_IDLE, hs.n[N_PAUSES]++;
        Sleep(RIF_IDLE_POLL_MS);
        return;
    }
    if (hs.state == H_IDLE) hs.state = H_TIGHT;     /* after a pause nothing is known about Wine's 2,000 ms */

    if (hs.state == H_QUIET) {
        since = (DWORD)(now - hs.quiet_mark);
        if (since < RIF_QUIET_MS) {
            /* In pieces, so that a game that stops asking is noticed and the minute's line is on time. */
            Sleep(RIF_QUIET_MS - since < RIF_IDLE_POLL_MS ? RIF_QUIET_MS - since : RIF_IDLE_POLL_MS);
            return;
        }
        hs.state = H_TIGHT;
    }

    devices = rif_poll(&dt);
    hs.n[N_CALLS]++;
    if (dt > hs.max_ticks) hs.max_ticks = dt;
    if (dt > hs.max_ticks_line) hs.max_ticks_line = dt;
    if (devices == ~0u) hs.n[N_FAILED]++;
    else device_line(devices, dt);
    slow = RIF_LOAD(g_slow_ticks);
    if (slow && dt >= slow) {
        /* A rescan of this thread's, or a wait behind another thread's: either way Wine's 2,000 ms have
         * just started again. A quick call that the system held up for a millisecond lands here too;
         * then the game may get to one rescan first, as it does today, and the next round puts it right. */
        hs.n[N_SLOW]++;
        hs.n[N_SLOW_TICKS] += dt;
        hs.quiet_mark = GetTickCount();
        hs.state = H_QUIET;
        return;
    }
    t = RIF_TSC();
    Sleep(RIF_POLL_MS);
    t = RIF_TSC() - t;
    if (t > hs.max_sleep) hs.max_sleep = t;
    if (t > hs.max_sleep_line) hs.max_sleep_line = t;
}

/* Never stopped and never waited for: at process exit Wine's server tells every other thread to end
 * (SIGQUIT, or the end of its wait for one that waits on the server) before DllMain is called and
 * does not wait for them, so this thread can run a moment longer. This DLL is pinned, so the code
 * under the thread stays mapped until the process is gone. */
static DWORD WINAPI helper(void *unused)
{
    (void)unused;
    helper_begin();
    for (;;) helper_step();
}

/* ------------------------------------------------------------------------------------------
 * Load.
 * ---------------------------------------------------------------------------------------- */
static DWORD rd32(const BYTE *p) { DWORD v; memcpy(&v, p, sizeof(v)); return v; }
static ULONG64 rd64(const BYTE *p) { ULONG64 v; memcpy(&v, p, sizeof(v)); return v; }

static int same_library(const char *a, const char *b)
{
    for (;; a++, b++) {
        char x = *a, y = *b;
        if (x >= 'A' && x <= 'Z') x = (char)(x + 32);
        if (y >= 'A' && y <= 'Z') y = (char)(y + 32);
        if (x != y) return 0;
        if (!x) return 1;
    }
}

/* The slot of the executable's import table the loader will point at this DLL, found the way the
 * loader finds it (redirect_import in mgf-game-fixes.c): descriptors in table order, those not named
 * user32.dll (any case) or without a lookup table skipped, imports by ordinal skipped, the name
 * compared exactly, the first match taken. NULL when there is none. Unlike the loader this reads
 * through memcpy and stops at the image's end: a protector's tables are not always aligned or
 * terminated the way a linker's are, and this runs before the game's first instruction. */
static const BYTE *find_slot(const BYTE *base)
{
    const BYTE *nt;
    ULONG64 size, d, names, slots, v, i;
    DWORD lfanew, dir;
    if (base[0] != 'M' || base[1] != 'Z') return NULL;
    lfanew = rd32(base + 0x3c);
    if (lfanew > 0x1000 - 24 - 112 - 16) return NULL;              /* the headers are in the image's first page */
    nt = base + lfanew;
    if (rd32(nt) != 0x00004550 || nt[24] != 0x0b || nt[25] != 0x02) return NULL;   /* "PE", PE32+ */
    size = rd32(nt + 24 + 56);                                      /* SizeOfImage */
    if (rd32(nt + 24 + 108) < 2 || !(dir = rd32(nt + 24 + 112 + 8))) return NULL;  /* no import directory */
    for (d = dir; d + 20 <= size; d += 20) {                        /* IMAGE_IMPORT_DESCRIPTOR */
        DWORD lookup = rd32(base + d), name = rd32(base + d + 12), iat = rd32(base + d + 16);
        if (!name) return NULL;                                     /* the table's end */
        if (name >= size || !memchr(base + name, 0, size - name)) return NULL;
        if (!lookup || !same_library((const char *)(base + name), "user32.dll")) continue;
        for (names = lookup, slots = iat; names + 8 <= size && slots + 8 <= size; names += 8, slots += 8) {
            if (!(v = rd64(base + names))) break;
            if (v >> 63) continue;                                  /* by ordinal */
            if (v + 2 >= size) return NULL;
            for (i = 0; v + 2 + i < size && base[v + 2 + i] == (BYTE)FN_NAME[i]; i++)
                if (!FN_NAME[i]) return base + slots;
        }
    }
    return NULL;
}

/* The module an address lies in and its file's bare name; NULL when it lies in none. */
static HMODULE module_of(const void *addr, char *name, size_t len)
{
    char path[MAX_PATH], *base;
    HMODULE m = NULL;
    DWORD n;
    name[0] = 0;
    if (!addr) return NULL;
    if (!GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                            (const char *)addr, &m) || !m) return NULL;
    n = GetModuleFileNameA(m, path, sizeof(path));
    if (!n || n >= sizeof(path)) { snprintf(name, len, "?"); return m; }
    for (base = path + n; base > path && base[-1] != '\\' && base[-1] != '/'; base--) ;
    snprintf(name, len, "%s", base);
    return m;
}

/* The real function. What the slot holds now, when that lies in a library: user32's function, or the
 * export of a DLL an earlier fix.txt line put there, which then stays in the chain behind this one.
 * The loader points the slot here only after DllMain has returned. A slot that points into the
 * executable (a protector's thunk), here or nowhere is not called: user32's own, by name. */
static list_fn find_real(HMODULE self, HMODULE exe, const BYTE *slot, char *from, size_t len)
{
    void *held = (void *)(ULONG_PTR)rd64(slot);
    char mod[64];
    HMODULE m = module_of(held, mod, sizeof(mod)), user32;
    if (m && m != self && m != exe) {
        snprintf(from, len, "the slot's value, in %s", mod);
        return (list_fn)held;
    }
    snprintf(from, len, "%sby name in user32.dll", m == exe ? "slot points into the exe; " : m == self ? "slot points here; " :
             "slot points into no module; ");
    user32 = GetModuleHandleA("user32.dll");
    return user32 ? (list_fn)(void *)GetProcAddress(user32, FN_NAME) : NULL;
}

BOOL WINAPI DllMain(HINSTANCE inst, DWORD reason, void *reserved)
{
    char path[MAX_PATH], from[112], v[8], *slash;
    const BYTE *slot;
    HMODULE pinned, exe, k32;
    list_fn real;
    HANDLE t;
    DWORD n, tid = 0;

    if (reason == DLL_PROCESS_DETACH) {
        /* reserved is NULL for a FreeLibrary, which the pin below rules out; were one to come anyway, the
         * game's slot and the thread still need everything here. Otherwise the process is ending: Wine's
         * server has told the other threads to end and has not waited for them, so this DLL's thread may
         * still be in a step. A critical section one of them holds (the log's) does not block during
         * shutdown; Wine's own lock on its raw input devices is of another kind, and nothing here takes it. */
        if (!reserved || !g_log) return TRUE;
        counts_line(0, (long)((DWORD)(GetTickCount() - g_load_tick) / 1000));
        fclose(g_log);
        g_log = NULL;
        return TRUE;
    }
    if (reason != DLL_PROCESS_ATTACH) return TRUE;
    /* Asked for, and in Wine not granted: its loader refuses this for a module with a TLS directory,
     * which the C runtime gives this DLL. So DllMain is called whenever a thread of the game starts or
     * ends, and the line above returns at once. */
    DisableThreadLibraryCalls(inst);
    /* Never unloaded: the game's slot and the thread point into this DLL. */
    GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_PIN | GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS, (const char *)inst, &pinned);

    /* A process whose executable does not import the function gets nothing more: no log, no thread.
     * Phantom Blade Zero's starter is also called PBZ.exe, matches the same fix.txt line and lives as
     * long as the game; with a log of its own name the two would write one file. The loader's log says
     * "the game does not import it by name from that library" for that process. */
    exe = GetModuleHandleW(NULL);
    if (!exe || !(slot = find_slot((const BYTE *)exe))) {
        /* Should the loader take a slot all the same (its search and the one here would have to differ),
         * the export still has user32's function to pass the call on to. */
        if ((k32 = GetModuleHandleA("user32.dll"))) g_real_list = (list_fn)(void *)GetProcAddress(k32, FN_NAME);
        return TRUE;
    }

    real = find_real(inst, exe, slot, from, sizeof(from));
    g_real_list = real;
    n = GetEnvironmentVariableA("MGF_RAWINPUT_FIX", v, sizeof(v));
    g_on = !(n == 1 && v[0] == '0');
    /* Asked for by name and not imported, so the DLL loads where kernel32 has none. */
    if ((k32 = GetModuleHandleA("kernel32.dll"))) g_set_name = (name_fn)(void *)GetProcAddress(k32, "SetThreadDescription");

    InitializeCriticalSection(&g_cs);
    n = mgvf_self_path_a(inst, path, sizeof(path));
    /* lstrcpyA and not strcpy: the compiler turns a strcpy of a literal into stores of its pieces, and a piece of
     * this name that ends in ".log" then sits in the code where fixes/check-builds.sh reads it as the DLL's log. */
    if (n && n < sizeof(path) && (slash = strrchr(path, '\\')) && (size_t)(path + sizeof(path) - (slash + 1)) > sizeof(LOG_NAME)) {
        lstrcpyA(slash + 1, LOG_NAME);
        g_log = fopen(path, "w");
    }

    /* Where the measurement of RDTSC starts; the thread ends it 50 ms from now. Nothing sleeps here. */
    QueryPerformanceFrequency(&g_qpf);
    QueryPerformanceCounter(&g_qpc0);
    g_tsc0 = RIF_TSC();
    g_load_tick = GetTickCount();
    hs.next_min = 1;

    if (g_on)
        log_msg("raw input rescan fix: this DLL's own thread calls " FN_NAME " often enough that Wine's rescan of input devices, "
                "due every 2 s, runs on that thread and not on the game's; the game's own calls go to user32 unchanged; pid %lu%s",
                (unsigned long)GetCurrentProcessId(), real ? "" : "; user32's " FN_NAME " was not found, every call fails");
    else
        log_msg("raw input rescan fix: off (MGF_RAWINPUT_FIX=0): this DLL's thread never calls user32 and only keeps this log; "
                "the game's calls go to user32 unchanged; pid %lu%s",
                (unsigned long)GetCurrentProcessId(), real ? "" : "; user32's " FN_NAME " was not found, every call fails");
    if (!real) return TRUE;     /* nothing for a thread to call, and the export fails every call by itself */
    log_msg(FN_NAME ": real 0x%llx (%s)", (unsigned long long)(ULONG_PTR)real, from);
    log_msg("in the lines below a/b is since the line before and since load; a call is slow at 1 ms or longer; a slow call of the "
            "game \"began behind this thread\" when this thread was inside its own call as the game's began (read just before, "
            "so a few are missed)");

    if ((t = CreateThread(NULL, 0, helper, NULL, 0, &tid))) {
        CloseHandle(t);
        log_msg("thread %lu started", (unsigned long)tid);
    } else {
        log_msg("no thread (error %lu): the game's calls go to user32 unchanged and nothing keeps the rescan off its thread",
                (unsigned long)GetLastError());
    }
    return TRUE;
}
