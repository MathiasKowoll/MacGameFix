/*
 * A fix's own file name, good for a file call wherever the DLL was loaded from.
 *
 * A fix builds the names of its log, its ini and the files it ships with from its own module's
 * path. In the game's folder, as the carrier the game imports, that path is a drive path. As a
 * NotProton plugin row ("requires = x.dll") it is not: plugin-host loads the DLL with
 * LoadLibraryW(L"\\\\?\\unix\\Users\\..."), and GetModuleFileName then answers
 * "unix\Users\...", the prefix gone, which no file call takes (CreateFile: error 3). Measured
 * 2026-12-04 on NotProton 1.2.9.3 with Rayman Legends Retold: the fix worked and wrote no log.
 * These put the prefix back, so one DLL serves both ways.
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#ifndef MGVF_SELF_H
#define MGVF_SELF_H

#include <windows.h>
#include <string.h>

static inline DWORD mgvf_self_path_a(HMODULE module, char *out, DWORD len)
{
    DWORD n = GetModuleFileNameA(module, out, len);
    if (n >= 5 && n + 5 <= len && !memcmp(out, "unix\\", 5)) {
        memmove(out + 4, out, n + 1);
        memcpy(out, "\\\\?\\", 4);
        n += 4;
    }
    return n;
}

static inline DWORD mgvf_self_path_w(HMODULE module, WCHAR *out, DWORD len)
{
    DWORD n = GetModuleFileNameW(module, out, len);
    if (n >= 5 && n + 5 <= len && !memcmp(out, L"unix\\", 5 * sizeof(WCHAR))) {
        memmove(out + 4, out, (n + 1) * sizeof(WCHAR));
        memcpy(out, L"\\\\?\\", 4 * sizeof(WCHAR));
        n += 4;
    }
    return n;
}

#endif
