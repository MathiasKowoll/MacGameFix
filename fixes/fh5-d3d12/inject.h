// Hooks D3DMetal's d3d12.dll and ws2_32 in memory
#ifndef MGF_INJECT_H
#define MGF_INJECT_H

#include <windows.h>
#include <string.h>

#define MGF_SIO_UDP_NETRESET 0x9800000FUL
#define MGF_SOL_SOCKET 0xFFFF
#define MGF_SO_TYPE 0x1008
#define MGF_SOCK_DGRAM 2
#define MGF_IPPROTO_IP 0
#define MGF_IPPROTO_IPV6 41
#define MGF_WSAEINVAL 10022
#define MGF_WSAENOPROTOOPT 10042

// Returns 0 for any instruction that would break if copied into the trampoline
static int inj_insn_len(const BYTE *p)
{
    if (p[0] == 0x66 && p[1] == 0x90) return 2;
    int rex = (p[0] & 0xF0) == 0x40, o = rex;
    BYTE op = p[o];
    if (op >= 0x50 && op <= 0x57) return o + 1;
    if (op == 0x83 && p[o + 1] == 0xEC && rex) return o + 3;
    if (op == 0x81 && p[o + 1] == 0xEC && rex) return o + 6;
    if (op == 0x89 || op == 0x8B) {
        BYTE m = p[o + 1];
        if ((m & 0xC0) == 0xC0) return o + 2;
        if ((m & 0xC0) == 0x40 && (m & 7) == 4 && p[o + 2] == 0x24) return o + 4;
    }
    return 0;
}

static void inj_write(void *at, const void *bytes, size_t n)
{
    DWORD old;
    if (!VirtualProtect(at, n, PAGE_EXECUTE_READWRITE, &old)) return;
    memcpy(at, bytes, n);
    VirtualProtect(at, n, old, &old);
    FlushInstructionCache(GetCurrentProcess(), at, n);
}

static void inj_jump_bytes(BYTE *j, void *to)
{
    j[0] = 0xFF; j[1] = 0x25; memset(j + 2, 0, 4);
    memcpy(j + 6, &to, sizeof to);
}

// Within 2 GB of the function so a 5-byte jump reaches it
static BYTE *inj_alloc_near(BYTE *fn)
{
    SYSTEM_INFO si;
    GetSystemInfo(&si);
    UINT_PTR gran = si.dwAllocationGranularity, start = (UINT_PTR)fn & ~(gran - 1);
    for (UINT_PTR d = gran; d < 0x7FF00000; d += gran) {
        BYTE *p;
        if (start > d && (p = VirtualAlloc((void *)(start - d), 64, MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE))) return p;
        if ((p = VirtualAlloc((void *)(start + d), 64, MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE))) return p;
    }
    return NULL;
}

static void *inj_hook(BYTE *fn, void *hook, const char **how)
{
    // Older D3DMetal jumps through a pointer so only the pointer gets swapped
    if (fn[0] == 0x48 && fn[1] == 0x8B && fn[2] == 0x05 && fn[7] == 0x48 && fn[8] == 0xFF && fn[9] == 0xE0) {
        void **slot = (void **)(fn + 7 + *(INT32 *)(fn + 3)), *orig = *slot;
        inj_write(slot, &hook, sizeof hook);
        *how = "mgf-fh5: hooked %s by swapping its pointer\n";
        return orig;
    }
    // Newer D3DMetal gets its first instructions moved into a trampoline to make room for the jump
    int n = 0, len;
    while (n < 14 && (len = inj_insn_len(fn + n))) n += len;
    if (n >= 14) {
        BYTE *tramp = VirtualAlloc(NULL, 64, MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE), j[14];
        if (!tramp) { *how = "mgf-fh5: can't hook %s, out of memory\n"; return NULL; }
        memcpy(tramp, fn, n);
        inj_jump_bytes(tramp + n, fn + n);
        inj_jump_bytes(j, hook);
        inj_write(fn, j, sizeof j);
        *how = "mgf-fh5: hooked %s through a trampoline\n";
        return tramp;
    }
    // Wine's ws2_32 has as few as 5 bytes before its first rip-relative instruction
    if (n < 5) { *how = "mgf-fh5: can't hook %s, it starts with an instruction mgf-fh5 doesn't know\n"; return NULL; }
    BYTE *tramp = inj_alloc_near(fn), j[14] = { 0xE9 };
    if (!tramp) { *how = "mgf-fh5: can't hook %s, no memory near it\n"; return NULL; }
    memcpy(tramp, fn, n);
    inj_jump_bytes(tramp + n, fn + n);
    inj_jump_bytes(tramp + n + 14, hook);
    INT32 rel = (INT32)(tramp + n + 14 - (fn + 5));
    memcpy(j + 1, &rel, 4);
    memset(j + 5, 0x90, n - 5);
    inj_write(fn, j, n);
    *how = "mgf-fh5: hooked %s through a near trampoline\n";
    return tramp;
}

typedef int (WINAPI *inj_ioctl_fn)(UINT_PTR, DWORD, void *, DWORD, void *, DWORD, DWORD *, void *, void *);
typedef int (WINAPI *inj_sockopt_fn)(UINT_PTR, int, int, const char *, int);
typedef int (WINAPI *inj_getopt_fn)(UINT_PTR, int, int, char *, int *);
static inj_ioctl_fn inj_real_WSAIoctl;
static inj_sockopt_fn inj_real_setsockopt;
static inj_getopt_fn inj_getsockopt;
static volatile LONG inj_said_netreset, inj_said_sockopt;

static int WINAPI inj_WSAIoctl(UINT_PTR s, DWORD code, void *in, DWORD in_len, void *out, DWORD out_len,
                               DWORD *ret, void *ov, void *done)
{
    int r = inj_real_WSAIoctl(s, code, in, in_len, out, out_len, ret, ov, done);
    if (r == 0 || code != MGF_SIO_UDP_NETRESET) return r;
    int type = 0, size = sizeof type;
    DWORD err = GetLastError();
    if (inj_getsockopt(s, MGF_SOL_SOCKET, MGF_SO_TYPE, (char *)&type, &size) || type != MGF_SOCK_DGRAM) {
        SetLastError(err);
        return r;
    }
    if (ret) *ret = 0;
    SetLastError(0);
    if (!InterlockedExchange(&inj_said_netreset, 1)) fprintf(stderr, "mgf-fh5: SIO_UDP_NETRESET answered as Windows does\n");
    return 0;
}

static int WINAPI inj_setsockopt(UINT_PTR s, int level, int option, const char *value, int len)
{
    int r = inj_real_setsockopt(s, level, option, value, len);
    if (r == 0 || level != MGF_IPPROTO_IP) return r;
    DWORD err = GetLastError();
    if (err != MGF_WSAEINVAL && err != MGF_WSAENOPROTOOPT) return r;
    int v6 = option == 4 ? 4 : option == 10 ? 10 : option == 11 ? 11 : option == 3 ? 39 : -1;
    if (v6 >= 0) inj_real_setsockopt(s, MGF_IPPROTO_IPV6, v6, value, len);
    SetLastError(0);
    if (!InterlockedExchange(&inj_said_sockopt, 1)) fprintf(stderr, "mgf-fh5: IPv4 option %d on a dual-stack socket set as IPv6\n", option);
    return 0;
}

static void inj_netfix(void)
{
    char v[8];
    if (GetEnvironmentVariableA("MGF_FH5_NETFIX", v, sizeof v) == 1 && v[0] == '0') {
        fprintf(stderr, "mgf-fh5: online socket fix is off (MGF_FH5_NETFIX=0)\n");
        return;
    }
    HMODULE ws = LoadLibraryW(L"ws2_32.dll");
    BYTE *ioctl = ws ? (BYTE *)GetProcAddress(ws, "WSAIoctl") : NULL, *sockopt = ws ? (BYTE *)GetProcAddress(ws, "setsockopt") : NULL;
    inj_getsockopt = ws ? (inj_getopt_fn)GetProcAddress(ws, "getsockopt") : NULL;
    if (!ioctl || !sockopt || !inj_getsockopt) { fprintf(stderr, "mgf-fh5: online socket fix not applied, ws2_32.dll isn't loaded\n"); return; }
    const char *how_ioctl = NULL, *how_sockopt = NULL;
    inj_real_WSAIoctl = inj_hook(ioctl, (void *)inj_WSAIoctl, &how_ioctl);
    inj_real_setsockopt = inj_hook(sockopt, (void *)inj_setsockopt, &how_sockopt);
    fprintf(stderr, how_ioctl, "WSAIoctl");
    fprintf(stderr, how_sockopt, "setsockopt");
}

#endif
