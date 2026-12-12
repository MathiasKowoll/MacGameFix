/*
 * A stand-in for <windows.h>, for rawinput-wraptest.c alone: the types, constants and kernel32
 * calls rawinput-fix.c and mgvf-self.h use, so the whole file (the export, the thread's steps,
 * the log, DllMain) compiles for the host and runs against a made-up executable image, a
 * made-up kernel32 and a model of Wine's GetRawInputDeviceList. __declspec is nothing here;
 * CRITICAL_SECTION, the error codes and GetTickCount are the test's. Layouts match Win64
 * where the code depends on them (RAWINPUTDEVICELIST is 16 bytes, LONG is 32 bits).
 * Compile with -fshort-wchar: WCHAR is 16 bits and L"" must be too.
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#ifndef RAWINPUT_FIX_FAKE_WINDOWS_H
#define RAWINPUT_FIX_FAKE_WINDOWS_H
#include <stdint.h>
#include <stddef.h>
#include <string.h>

#define WINAPI
#define CALLBACK
#define __declspec(x)       /* the host compiler refuses __declspec(dllexport) */
typedef int BOOL;
typedef uint8_t BYTE;
typedef uint16_t WORD, USHORT, WCHAR;
typedef uint32_t DWORD, UINT, ULONG;
typedef int32_t LONG, HRESULT;
typedef int64_t LONG64, LONGLONG;
typedef uint64_t ULONG64;
typedef uintptr_t ULONG_PTR, SIZE_T;
typedef void *HANDLE, *HMODULE, *HINSTANCE;
typedef union { struct { DWORD LowPart; LONG HighPart; }; LONGLONG QuadPart; } LARGE_INTEGER;
typedef struct { HANDLE hDevice; DWORD dwType; } RAWINPUTDEVICELIST;
typedef struct { WORD wYear, wMonth, wDayOfWeek, wDay, wHour, wMinute, wSecond, wMilliseconds; } SYSTEMTIME;
typedef struct { uint64_t space[12]; } CRITICAL_SECTION;   /* room for the host's mutex; the test checks it fits */
typedef DWORD (WINAPI *LPTHREAD_START_ROUTINE)(void *);

#define TRUE 1
#define FALSE 0
#ifndef NULL
#define NULL ((void *)0)
#endif
#define MAX_PATH 260
#define ERROR_INVALID_PARAMETER 87
#define ERROR_INSUFFICIENT_BUFFER 122
#define ERROR_PROC_NOT_FOUND 127
#define ERROR_NOACCESS 998
#define RIM_TYPEMOUSE 0
#define RIM_TYPEKEYBOARD 1
#define RIM_TYPEHID 2
#define GET_MODULE_HANDLE_EX_FLAG_PIN 1
#define GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT 2
#define GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS 4
#define DLL_PROCESS_DETACH 0
#define DLL_PROCESS_ATTACH 1

static inline LONG InterlockedCompareExchange(volatile LONG *p, LONG x, LONG c) { return __sync_val_compare_and_swap(p, c, x); }
static inline LONG InterlockedExchange(volatile LONG *p, LONG x) { return __atomic_exchange_n(p, x, __ATOMIC_SEQ_CST); }
static inline LONG InterlockedExchangeAdd(volatile LONG *p, LONG v) { return __sync_fetch_and_add(p, v); }
static inline LONG InterlockedIncrement(volatile LONG *p) { return __sync_add_and_fetch(p, 1); }

/* kernel32, defined by the test */
DWORD GetLastError(void);
void SetLastError(DWORD);
DWORD GetCurrentProcessId(void);
HANDLE GetCurrentThread(void);
DWORD GetTickCount(void);
BOOL QueryPerformanceCounter(LARGE_INTEGER *);
BOOL QueryPerformanceFrequency(LARGE_INTEGER *);
void Sleep(DWORD);
void GetLocalTime(SYSTEMTIME *);
void InitializeCriticalSection(CRITICAL_SECTION *);
void EnterCriticalSection(CRITICAL_SECTION *);
void LeaveCriticalSection(CRITICAL_SECTION *);
HMODULE GetModuleHandleA(const char *);
HMODULE GetModuleHandleW(const WCHAR *);
BOOL GetModuleHandleExA(DWORD, const char *, HMODULE *);
DWORD GetModuleFileNameA(HMODULE, char *, DWORD);
DWORD GetModuleFileNameW(HMODULE, WCHAR *, DWORD);
void *GetProcAddress(HMODULE, const char *);
DWORD GetEnvironmentVariableA(const char *, char *, DWORD);
BOOL DisableThreadLibraryCalls(HMODULE);
HANDLE CreateThread(void *, SIZE_T, LPTHREAD_START_ROUTINE, void *, DWORD, DWORD *);
BOOL CloseHandle(HANDLE);
char *lstrcpyA(char *, const char *);
#endif
