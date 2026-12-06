// Hooks D3DMetal's d3d12.dll and advapi32 in memory
#ifndef MGF_INJECT_H
#define MGF_INJECT_H

#include <windows.h>
#include <string.h>

#define MGF_IOCTL_MOUNTMGR_ENUMERATE_CREDENTIALS CTL_CODE('m', 51, METHOD_BUFFERED, FILE_READ_ACCESS)

// Returns 0 for any instruction that would break if copied into the trampoline
static int inj_insn_len(const BYTE *p)
{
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

static void inj_jump(BYTE *at, void *to)
{
    BYTE j[14] = { 0xFF, 0x25, 0, 0, 0, 0 };
    memcpy(j + 6, &to, sizeof to);
    inj_write(at, j, sizeof j);
}

static void *inj_hook(BYTE *fn, void *hook, const char **how)
{
    // Older D3DMetal jumps through a pointer so only the pointer gets swapped
    if (fn[0] == 0x48 && fn[1] == 0x8B && fn[2] == 0x05 && fn[7] == 0x48 && fn[8] == 0xFF && fn[9] == 0xE0) {
        void **slot = (void **)(fn + 7 + *(INT32 *)(fn + 3)), *orig = *slot;
        inj_write(slot, &hook, sizeof hook);
        *how = "mgf-fh6: hooked %s by swapping its pointer\n";
        return orig;
    }
    // Newer D3DMetal gets its first instructions moved into a trampoline to make room for the jump
    int n = 0, len;
    while (n < 14 && (len = inj_insn_len(fn + n))) n += len;
    if (n < 14) { *how = "mgf-fh6: can't hook %s, it starts with an instruction mgf-fh6 doesn't know\n"; return NULL; }
    BYTE *tramp = VirtualAlloc(NULL, 64, MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE);
    if (!tramp) { *how = "mgf-fh6: can't hook %s, out of memory\n"; return NULL; }
    memcpy(tramp, fn, n);
    inj_jump(tramp + n, fn + n);
    inj_jump(fn, hook);
    *how = "mgf-fh6: hooked %s through a trampoline\n";
    return tramp;
}

static BOOL (WINAPI *inj_real_DeviceIoControl)(HANDLE, DWORD, void *, DWORD, void *, DWORD, DWORD *, OVERLAPPED *);
static BOOL WINAPI inj_DeviceIoControl(HANDLE h, DWORD code, void *in, DWORD in_len, void *out, DWORD out_len,
                                       DWORD *ret_len, OVERLAPPED *ov)
{
    BOOL ok = inj_real_DeviceIoControl(h, code, in, in_len, out, out_len, ret_len, ov);
    if (!ok && code == MGF_IOCTL_MOUNTMGR_ENUMERATE_CREDENTIALS && GetLastError() == ERROR_NOT_FOUND)
        SetLastError(ERROR_NOT_SUPPORTED);
    return ok;
}

static int inj_import(HMODULE mod, const char *dll, const char *name, void *hook, void **orig)
{
    BYTE *base = (BYTE *)mod;
    IMAGE_NT_HEADERS *nt = (IMAGE_NT_HEADERS *)(base + ((IMAGE_DOS_HEADER *)base)->e_lfanew);
    IMAGE_DATA_DIRECTORY dir = nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
    if (!dir.VirtualAddress) return 0;
    for (IMAGE_IMPORT_DESCRIPTOR *d = (void *)(base + dir.VirtualAddress); d->Name; d++) {
        if (lstrcmpiA((char *)(base + d->Name), dll) || !d->OriginalFirstThunk) continue;
        IMAGE_THUNK_DATA *names = (void *)(base + d->OriginalFirstThunk), *slots = (void *)(base + d->FirstThunk);
        for (; names->u1.AddressOfData; names++, slots++) {
            if (IMAGE_SNAP_BY_ORDINAL(names->u1.Ordinal)) continue;
            if (strcmp((char *)((IMAGE_IMPORT_BY_NAME *)(base + names->u1.AddressOfData))->Name, name)) continue;
            *orig = (void *)slots->u1.Function;
            inj_write(&slots->u1.Function, &hook, sizeof hook);
            return 1;
        }
    }
    return 0;
}

static const char *inj_signin(void)
{
    char v[8];
    if (GetEnvironmentVariableA("MGF_FH6_SIGNIN", v, sizeof v) == 1 && v[0] == '0') return "Xbox sign in fix is off (MGF_FH6_SIGNIN=0)";
    HMODULE adv = LoadLibraryW(L"advapi32.dll");
    if (!adv) return "Xbox sign in fix not applied, advapi32.dll isn't loaded";
    void *orig = NULL;
    if (!inj_import(adv, "kernelbase.dll", "DeviceIoControl", (void *)inj_DeviceIoControl, &orig)
        && !inj_import(adv, "kernel32.dll", "DeviceIoControl", (void *)inj_DeviceIoControl, &orig))
        return "Xbox sign in fix not applied, advapi32 doesn't import DeviceIoControl";
    inj_real_DeviceIoControl = orig;
    return "Xbox sign in fix is on";
}

#endif
