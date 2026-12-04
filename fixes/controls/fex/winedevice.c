// winedevice.exe for a game on NotProton's FEX tool: Wine's own program (wine/device.c, as
// CrossOver ships it), which first asks ntdll.so for NotProton's plugin loader.
//
// On that tool the game is x64 and the programs of the prefix are arm64. Its wine drops
// DYLD_INSERT_LIBRARIES, so NotProton loads a game's plugin libraries from its ntdll.dll, and
// only into an x64 program. The pad's drivers (winebus.sys, hidclass.sys) run in winedevice.exe,
// which is arm64: the controls library never got there, and with it nothing of the pad's macOS
// side (bus.c, bt.c), its container, nor hidclass.c.
//
// So the request NotProton's ntdll.dll makes for an x64 program is made here, by the program
// itself: NtQueryVirtualMemory's MemoryWineLoadUnixLibByName (Wine's own class) with the loader
// NotProton puts in the prefix. The loader reads NOTPROTON_PLUGIN_LIBS and does nothing without
// it, and a prefix without the loader gets an error that is not looked at: then this is Wine's
// winedevice.exe and no more.
//
// ntoskrnl.exe is loaded after that and not imported: an import is mapped before a program's
// first line runs, and the library takes ntoskrnl.exe when it is mapped (hidclass.c).
//
// It goes into a game's runner as a NotProton variant, in lib/wine/aarch64-windows. Nothing of
// ntdll is replaced or changed.
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: LGPL-2.1-or-later

#define WIN32_NO_STATUS
#include <windows.h>
#undef WIN32_NO_STATUS
#include <winternl.h>

#define MEMORY_WINE_LOAD_UNIX_LIB_BY_NAME 1002  // include/winternl.h in Wine

NTSTATUS WINAPI NtQueryVirtualMemory(HANDLE process, const void *addr, int info_class, void *info, SIZE_T size,
                                     SIZE_T *got);
int __cdecl wine_wmain(int argc, WCHAR *argv[]);  // wine/device.c's wmain

static NTSTATUS (WINAPI *load_driver)(const UNICODE_STRING *);
static NTSTATUS (WINAPI *unload_driver)(const UNICODE_STRING *);
static NTSTATUS (__cdecl *main_loop)(HANDLE);
static void (__cdecl *enumerate_root_devices)(const WCHAR *);

// What wine/device.c calls of ntoskrnl.exe, through its exports.
NTSTATUS WINAPI ZwLoadDriver(const UNICODE_STRING *service_name) { return load_driver(service_name); }
NTSTATUS WINAPI ZwUnloadDriver(const UNICODE_STRING *service_name) { return unload_driver(service_name); }
NTSTATUS __cdecl wine_ntoskrnl_main_loop(HANDLE stop_event) { return main_loop(stop_event); }
void __cdecl wine_enumerate_root_devices(const WCHAR *driver_name) { enumerate_root_devices(driver_name); }

int __cdecl wmain(int argc, WCHAR *argv[]) {
    static WCHAR loader[] = L"\\??\\C:\\Program Files (x86)\\Steam\\npload.so";
    UNICODE_STRING name;
    ULONG64 handle[2];
    HMODULE kernel;

    RtlInitUnicodeString(&name, loader);
    NtQueryVirtualMemory(GetCurrentProcess(), &name, MEMORY_WINE_LOAD_UNIX_LIB_BY_NAME, handle, sizeof(handle), NULL);

    if (!(kernel = LoadLibraryW(L"ntoskrnl.exe"))) return 1;
    load_driver = (void *)GetProcAddress(kernel, "ZwLoadDriver");
    unload_driver = (void *)GetProcAddress(kernel, "ZwUnloadDriver");
    main_loop = (void *)GetProcAddress(kernel, "wine_ntoskrnl_main_loop");
    enumerate_root_devices = (void *)GetProcAddress(kernel, "wine_enumerate_root_devices");
    if (!load_driver || !unload_driver || !main_loop || !enumerate_root_devices) return 1;
    return wine_wmain(argc, argv);
}
