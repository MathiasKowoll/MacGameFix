/*
 * setcursorpos.c -- a SetCursorPos that is not made when the cursor is already
 * where it is asked to go. For a game whose picture stops in play while its
 * sound goes on (A.O.T. 3 DEMO); nothing in it is that game's.
 *
 * WHAT IT FIXES. In play the picture stops and the sound goes on. Switching
 * away with Cmd-Tab makes it move a few frames. The GPU sits idle meanwhile:
 * the game is not drawing, it is reading messages.
 *
 * WHERE IT COMES FROM. A.O.T. 3 DEMO's window procedure calls ClipCursor and
 * SetCursorPos(centre of the client area) on almost every message while its
 * window is active in play, WM_MOUSEMOVE and WM_SETCURSOR included, without
 * asking GetCursorPos first. Its pump is while (PeekMessageA(PM_REMOVE)) {
 * TranslateMessage; DispatchMessageA; }, and the frame runs only once that loop
 * ends. Wine 11.21's server (CrossOver 27.0.0.41303, which NotProton's runners
 * are built from) queues a WM_MOUSEMOVE for every SetCursorPos, even one that
 * does not move the cursor, so each message the game handles brings one more
 * and the loop never ends. On losing focus the game stops re-centring, the
 * queue drains and the picture moves: what Cmd-Tab shows.
 *
 * Windows 10 1709 and later do not post that message at once. Wine's own test
 * says so: test_SetCursorPos in dlls/user32/tests/input.c ends with
 * "SetCursorPos triggers WM_MOUSEMOVE at once.", a todo_wine until Valve's
 * Proton fixed the server: ValveSoftware/wine cb7dbb5605, "server: Queue
 * WM_MOUSEMOVE from set_cursor_pos() at discrete intervals.", by Paul Gofman
 * of CodeWeavers (CW-Bug-Id #28119; the test came in with d0e9a877ce, the
 * commit before it). The same freeze in this demo under Proton was
 * ValveSoftware/Proton#10437, closed once that commit reached bleeding-edge.
 * That server change is the fix for every game; this DLL is the stand-in for
 * one game until the runner carries it.
 *
 * WHAT IT DOES. A call whose target is where GetCursorPos already says the
 * cursor is returns TRUE and is not made: nothing would have moved, and the
 * server's WM_MOUSEMOVE is the only thing it would have done. Any other call
 * goes to user32's own SetCursorPos. Measured on the demo with a test build:
 * 14,059 calls not made, 2 passed on, and no freeze (2026-12-08).
 *
 * WHERE IT HOOKS. Nowhere by itself: it exports SetCursorPos and nothing
 * else. NotProton's "Game fix" row loads it with mgf-game-fixes.dll, whose
 * fix.txt line "<exe>|mgf-setcursorpos.dll|user32.dll:SetCursorPos" points the
 * game's import of that function here (mgf-game-fixes.c). The real one is
 * found by name in user32.dll, which the redirect does not touch. Logs to
 * setcursorpos.log beside itself: a line at load, the counts at minutes 1 to 5
 * and then every 5 minutes to 130 when they changed, and at exit.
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

#define LOG_NAME "setcursorpos.log"

typedef BOOL (WINAPI *set_cursor_pos_fn)(int, int);
static set_cursor_pos_fn real_set_cursor_pos;
static CRITICAL_SECTION cs;
static FILE *logf;
static volatile LONG skipped, passed;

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

__declspec(dllexport) BOOL WINAPI SetCursorPos(int x, int y)
{
    POINT p;
    if (GetCursorPos(&p) && p.x == x && p.y == y)
    {
        InterlockedIncrement(&skipped);
        return TRUE;
    }
    InterlockedIncrement(&passed);
    return real_set_cursor_pos ? real_set_cursor_pos(x, y) : FALSE;
}

static void log_counts(const char *when)
{
    log_msg("%s: %ld calls that would not have moved the cursor not made, %ld passed on to user32",
            when, (long)skipped, (long)passed);
}

/* The counts while the game runs, written only when they changed. */
static DWORD WINAPI reporter(void *unused)
{
    LONG last_skipped = 0, last_passed = 0;
    int minute;
    (void)unused;
    for (minute = 1; minute <= 30; minute++)
    {
        char when[32];
        Sleep(minute <= 5 ? 60000 : 300000);
        if (skipped == last_skipped && passed == last_passed) continue;
        last_skipped = skipped; last_passed = passed;
        sprintf(when, "after %d min", minute <= 5 ? minute : 5 + (minute - 5) * 5);
        log_counts(when);
    }
    return 0;
}

BOOL WINAPI DllMain(HINSTANCE inst, DWORD reason, void *reserved)
{
    char path[MAX_PATH], *slash;
    HANDLE t;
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
    /* user32's own: the loader points the game's import here, not user32's export. */
    real_set_cursor_pos = (set_cursor_pos_fn)GetProcAddress(GetModuleHandleA("user32.dll"), "SetCursorPos");
    mgvf_self_path_a(inst, path, sizeof(path));
    /* lstrcpyA and not strcpy: the compiler turns a strcpy of a literal into stores of its pieces, and a piece of
     * this name that ends in ".log" then sits in the code where fixes/check-builds.sh reads it as the DLL's log. */
    if ((slash = strrchr(path, '\\'))) lstrcpyA(slash + 1, LOG_NAME);
    logf = fopen(path, "w");
    log_msg("SetCursorPos fix: a call that would not move the cursor is not made, so Wine queues no WM_MOUSEMOVE for it%s",
            real_set_cursor_pos ? "" : "; user32's SetCursorPos was not found, every other call fails");
    if ((t = CreateThread(NULL, 0, reporter, NULL, 0, NULL))) CloseHandle(t);
    return TRUE;
}
