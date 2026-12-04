/*
 * mgf-game-fixes: the one DLL behind NotProton's "Game fixes" row. It loads the fix of the
 * game it finds itself in.
 *
 * WHY ONE DLL. NotProton loads a row's Windows DLL into a game ("inject = 1", "requires =
 * x.dll"), which lets a game's fix load with nothing put in the game's folder. But NotProton
 * reads at most 32 rows for every game together, and MacGameFix has more game fixes than that.
 * So there is one row, switched on per game, and this DLL chooses.
 *
 * THE LAYOUT, in NotProton's plugins folder:
 *
 *   mgf-game-fixes.dll          this DLL, which the row names
 *   mgf-game-fixes/
 *     mgf-game-fixes.log        one line per fix loaded, or per fix that would not load
 *     <Steam app id>/
 *       fix.txt                 one line per fix: <exe>[,<exe>...]|<dll>
 *       <dll>                   the fix, and beside it whatever it reads (ini, shaders, a reader)
 *
 * A process that is none of a game's executables (a launcher, a crash reporter, Steam's own
 * helpers) loads nothing and logs nothing. The game is told by SteamAppId, which Steam sets
 * for what it starts; without it, every folder's fix.txt is asked for this executable.
 *
 * WHEN IT RUNS. NotProton queues the load when kernel32 is mapped: after the DllMain of every
 * DLL the exe imports, before the exe's entry point. The fix is loaded from here, inside this
 * DllMain, so it runs at that same moment: early enough for hooks on the exe's imports and on
 * a device made later, too late for anything that must precede an imported DLL.
 *
 * It calls kernel32 alone and links like every fix here (kernel32 and the C runtime's startup
 * DLLs), so it brings into a game nothing a fix would not bring anyway. No user32: a console
 * program has none, and this must not be what loads it.
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include <windows.h>
#include "mgvf-self.h"

static WCHAR g_dir[MAX_PATH * 2];   /* the folder mgf-game-fixes beside this DLL, with its trailing backslash */
static size_t g_dirlen;
static char g_exe[MAX_PATH];        /* this process's executable, its bare name */

static char *app(char *o, const char *s)
{
    while (*s) *o++ = *s++;
    *o = 0;
    return o;
}

static char *num(char *o, unsigned v, unsigned width)
{
    char tmp[12];
    unsigned n = 0;
    do tmp[n++] = (char)('0' + v % 10); while (v /= 10);
    while (n < width) tmp[n++] = '0';
    while (n) *o++ = tmp[--n];
    *o = 0;
    return o;
}

static void logline(const char *game, const char *dll, const char *what, DWORD err)
{
    WCHAR path[MAX_PATH * 2 + 32];
    char buf[640], *o = buf;
    SYSTEMTIME t;
    HANDLE f;
    DWORD done;
    lstrcpyW(path, g_dir);
    /* A narrow literal: check-builds.sh finds a DLL's source by the log name it carries. */
    MultiByteToWideChar(CP_ACP, 0, "mgf-game-fixes.log", -1, path + g_dirlen, 32);
    f = CreateFileW(path, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL, OPEN_ALWAYS,
                    FILE_ATTRIBUTE_NORMAL, NULL);
    if (f == INVALID_HANDLE_VALUE) return;
    GetLocalTime(&t);
    o = num(o, t.wYear, 4), o = app(o, "-"), o = num(o, t.wMonth, 2), o = app(o, "-"), o = num(o, t.wDay, 2);
    o = app(o, " "), o = num(o, t.wHour, 2), o = app(o, ":"), o = num(o, t.wMinute, 2), o = app(o, ":");
    o = num(o, t.wSecond, 2), o = app(o, " game "), o = app(o, game), o = app(o, " "), o = app(o, g_exe);
    o = app(o, " pid "), o = num(o, GetCurrentProcessId(), 0), o = app(o, ": "), o = app(o, dll);
    o = app(o, " "), o = app(o, what);
    if (err) o = app(o, " (error "), o = num(o, err, 0), o = app(o, ")");
    o = app(o, "\r\n");
    WriteFile(f, buf, (DWORD)(o - buf), &done, NULL);
    CloseHandle(f);
}

static int same_name(const char *a, size_t alen, const char *b)
{
    size_t i;
    if (alen != (size_t)lstrlenA(b)) return 0;
    for (i = 0; i < alen; i++) {
        char x = a[i], y = b[i];
        if (x >= 'A' && x <= 'Z') x = (char)(x + 32);
        if (y >= 'A' && y <= 'Z') y = (char)(y + 32);
        if (x != y) return 0;
    }
    return 1;
}

/* A fix's name is a bare file name: nothing in fix.txt reaches outside its own folder. */
static int bare(const char *s, size_t len)
{
    size_t i;
    if (!len || len > 96) return 0;
    for (i = 0; i < len; i++)
        if (s[i] == '\\' || s[i] == '/' || s[i] == ':' || (unsigned char)s[i] < 0x20) return 0;
    return !(len <= 2 && s[0] == '.');
}

/* One game's folder: load each fix its fix.txt names for this executable. */
static void load_game(const char *game)
{
    WCHAR path[MAX_PATH * 2 + 160];
    char text[4096], *line, *end;
    size_t at;
    DWORD got = 0;
    HANDLE f;
    lstrcpyW(path, g_dir);
    at = g_dirlen + (size_t)MultiByteToWideChar(CP_ACP, 0, game, -1, path + g_dirlen, 64) - 1;
    lstrcpyW(path + at, L"\\fix.txt");
    f = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
    if (f == INVALID_HANDLE_VALUE) return;
    ReadFile(f, text, sizeof(text) - 1, &got, NULL);
    CloseHandle(f);
    text[got] = 0;
    for (line = text; *line; line = end) {
        char *bar = NULL, *p, *exe;
        int mine = 0;
        for (end = line; *end && *end != '\n'; end++) if (*end == '|' && !bar) bar = end;
        p = end;
        if (*end) end++;
        while (p > line && (p[-1] == '\r' || p[-1] == ' ' || p[-1] == '\t')) p--;
        if (*line == '#' || !bar || bar >= p) continue;
        for (exe = line; exe < bar; ) {
            char *comma = exe;
            while (comma < bar && *comma != ',') comma++;
            if (same_name(exe, (size_t)(comma - exe), g_exe)) mine = 1;
            exe = comma + (comma < bar);
        }
        if (!mine) continue;
        {
            char dll[100];
            size_t len = (size_t)(p - bar - 1);
            if (!bare(bar + 1, len)) continue;
            CopyMemory(dll, bar + 1, len);
            dll[len] = 0;
            path[at] = L'\\';
            MultiByteToWideChar(CP_ACP, 0, dll, -1, path + at + 1, 100);
            if (LoadLibraryW(path)) logline(game, dll, "loaded", 0);
            else logline(game, dll, "would not load", GetLastError());
        }
    }
}

BOOL WINAPI DllMain(HINSTANCE inst, DWORD reason, void *reserved)
{
    (void)reserved;
    if (reason == DLL_PROCESS_ATTACH) {
        char full[MAX_PATH], game[32], *base;
        WCHAR *slash = NULL, *p;
        DWORD n;
        DisableThreadLibraryCalls(inst);
        if (!mgvf_self_path_w(inst, g_dir, MAX_PATH + 8)) return TRUE;
        for (p = g_dir; *p; p++) if (*p == L'\\' || *p == L'/') slash = p;
        if (!slash) return TRUE;
        slash[1] = 0;
        lstrcatW(g_dir, L"mgf-game-fixes\\");
        g_dirlen = (size_t)lstrlenW(g_dir);
        GetModuleFileNameA(NULL, full, sizeof(full));
        for (base = full + lstrlenA(full); base > full && base[-1] != '\\' && base[-1] != '/'; base--) ;
        lstrcpynA(g_exe, base, sizeof(g_exe));
        n = GetEnvironmentVariableA("SteamAppId", game, sizeof(game));
        if (!n || n >= sizeof(game)) n = GetEnvironmentVariableA("SteamGameId", game, sizeof(game));
        if (n && n < sizeof(game) && bare(game, n)) {
            load_game(game);
        } else {
            /* Not started by Steam's Play: ask every game's folder for this executable. */
            WIN32_FIND_DATAA fd;
            WCHAR all[MAX_PATH * 2 + 8];
            char alla[MAX_PATH * 2 + 8];
            HANDLE h;
            lstrcpyW(all, g_dir);
            lstrcpyW(all + g_dirlen, L"*");
            if (!WideCharToMultiByte(CP_ACP, 0, all, -1, alla, sizeof(alla), NULL, NULL)) return TRUE;
            h = FindFirstFileA(alla, &fd);
            if (h == INVALID_HANDLE_VALUE) return TRUE;
            do {
                if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) && fd.cFileName[0] != '.' &&
                    lstrlenA(fd.cFileName) < (int)sizeof(game))
                    load_game(fd.cFileName);
            } while (FindNextFileA(h, &fd));
            FindClose(h);
        }
    }
    return TRUE;
}
