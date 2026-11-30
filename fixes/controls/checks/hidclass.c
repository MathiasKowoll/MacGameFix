/* A check for hidclass.c's arming: it maps the three modules in the order winedevice.exe has
 * them, ntoskrnl.exe, then hidclass.sys, then win32u.dll (which hidclass.sys needs, so the loader
 * maps it after), so that the library sees them as it does in a game.
 *
 * It only maps them; build-controls.sh then looks in the library's log for the line that says
 * the three exports hidclass.sys calls were taken. What the part does with them needs a pad that
 * winebus has opened, which no check has.
 * 0: the three were mapped. 1: one could not be; the line it prints says which.
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: LGPL-2.1-or-later */

#include <windows.h>
#include <winternl.h>
#include <stdio.h>

#ifdef __aarch64__
/* Built for arm64 it is what winedevice.exe is on the FEX side, an arm64 program. NotProton's
 * ntdll.dll loads the libraries in NOTPROTON_PLUGIN_LIBS only into an x64 program there, so this
 * asks ntdll.so for them itself, in the way that ntdll.dll does: npload.so, by its name, with
 * the memory query Wine keeps for loading a library of the macOS side. */
NTSTATUS WINAPI NtQueryVirtualMemory(HANDLE process, const void *address, ULONG kind, void *info, SIZE_T size, SIZE_T *returned);

static void load_plugin_libraries(void)
{
    static WCHAR path[] = L"\\??\\C:\\Program Files (x86)\\Steam\\npload.so";
    UNICODE_STRING name = {sizeof(path) - sizeof(WCHAR), sizeof(path), path};
    ULONG64 result[2];
    NtQueryVirtualMemory((HANDLE)~(ULONG_PTR)0, &name, 1002, result, sizeof(result), NULL);
}
#else
static void load_plugin_libraries(void) {}
#endif

int main(void)
{
    static const char *const modules[] = {"C:\\windows\\system32\\ntoskrnl.exe",
                                          "C:\\windows\\system32\\drivers\\hidclass.sys",
                                          "C:\\windows\\system32\\win32u.dll"};
    unsigned i;

    load_plugin_libraries();
    if (GetModuleHandleA("win32u.dll")) return printf("win32u.dll is here already: the order cannot be checked\n"), 1;
    for (i = 0; i < sizeof(modules) / sizeof(modules[0]); i++)
        if (!LoadLibraryExA(modules[i], NULL, DONT_RESOLVE_DLL_REFERENCES))
            return printf("%s could not be mapped: %lu\n", modules[i], GetLastError()), 1;
    printf("ntoskrnl.exe, hidclass.sys and win32u.dll mapped, in that order\n");
    return 0;
}
