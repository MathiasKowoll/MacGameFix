// What Wine's programs/winedevice/device.c takes from Wine's headers, for a build outside
// Wine's tree: build-controls.sh puts this before wine/device.c, which is not changed, and
// answers its six includes with empty files.
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: LGPL-2.1-or-later

#define WIN32_NO_STATUS
#include <windows.h>
#undef WIN32_NO_STATUS
#include <ntstatus.h>
#include <winternl.h>
#include <winsvc.h>
#include <stdlib.h>
#include <wchar.h>

// include/wine/svcctl.idl
#define SERVICE_CONTROL_START 0
#define SERVICE_CONTROL_FORWARD_FLAG 0x80000000

// include/wine/debug.h: nothing is traced, and what a trace names still counts as used.
#define WINE_DEFAULT_DEBUG_CHANNEL(channel)
#define TRACE(format, ...) ((void)sizeof((void)(__VA_ARGS__ + 0), 0))
#define FIXME(format, ...) ((void)sizeof((void)(__VA_ARGS__ + 0), 0))
#define wine_dbgstr_w(text) (text)
#ifndef CDECL
#define CDECL __cdecl
#endif

// include/ddk/wdm.h: ntoskrnl.exe's, which winedevice.c answers.
NTSTATUS WINAPI ZwLoadDriver(const UNICODE_STRING *service_name);
NTSTATUS WINAPI ZwUnloadDriver(const UNICODE_STRING *service_name);

// Its wmain runs after winedevice.c's.
#define wmain wine_wmain
