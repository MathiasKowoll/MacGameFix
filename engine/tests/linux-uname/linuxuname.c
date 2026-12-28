#include <windows.h>
#include <stdio.h>
#include <string.h>

typedef LONG (WINAPI *unix_call_fn)(unsigned long long table, unsigned code, void *args);

static const unsigned char INTEL[] = {
    0x57, 0x56, 0x48, 0x89, 0xcf, 0x49, 0x89, 0xca, 0x89, 0xd0, 0x31, 0xd2, 0x45, 0x31, 0xc0, 0x45, 0x31, 0xc9,
    0x48, 0x83, 0xec, 0x48, 0x0f, 0x05, 0x48, 0x83, 0xc4, 0x48, 0x5e, 0x5f, 0xc3};
static const unsigned ARM64[] = {0xd2801408, 0xd4000001, 0xd65f03c0};

static int named(const char *what, LONG rc, char (*name)[65])
{
    if (rc || strcmp(name[0], "Darwin") || !name[2][0] || !name[4][0] || name[5][0]) {
        printf("%s: not answered, uname returned %#lx\n", what, rc);
        return 0;
    }
    printf("%s: %s %s %s\n", what, name[0], name[2], name[4]);
    return 1;
}

static int intel(char (*name)[65])
{
    const unsigned char *close = (const unsigned char *)GetProcAddress(GetModuleHandleA("ntdll.dll"), "NtClose");
    long long (*call)(void *, unsigned) = VirtualAlloc(NULL, sizeof(INTEL), MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE);
    unsigned number;
    LONG rc;

    if (!call || !close) return 1;
    memcpy((void *)call, INTEL, sizeof(INTEL));
    if (!named("intel", (LONG)call(name, 0x3f), name)) return 2;
    if ((rc = (LONG)call((void *)16, 0x3f)) != -14) { printf("a bad buffer returned %#lx\n", rc); return 3; }
    memcpy(&number, close + 4, 4);
    if ((rc = (LONG)call((void *)0xdeadbeec, number)) != (LONG)0xc0000008) { printf("NtClose returned %#lx\n", rc); return 4; }
    return 0;
}

static int arm64(char (*name)[65])
{
    static const unsigned long long WHERE[] = {0x2f0000000, 0x260000000};
    unix_call_fn call = (unix_call_fn)(void *)GetProcAddress(GetModuleHandleA("ntdll.dll"), "__wine_unix_call");
    int i;

    if (!call) return 1;
    for (i = 0; i < 2; i++) {
        void *code = NULL, *table[1];
        unsigned long long at;
        LONG rc;
        for (at = WHERE[i]; !code && at < WHERE[i] + 0x8000000; at += 0x10000)
            code = VirtualAlloc((void *)at, sizeof(ARM64), MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE);
        if (!code) { printf("no memory near %#llx\n", WHERE[i]); return 1; }
        memcpy(code, ARM64, sizeof(ARM64));
        FlushInstructionCache(GetCurrentProcess(), code, sizeof(ARM64));
        table[0] = code;
        memset(name, 0x55, 6 * 65);
        if (!named(i ? "arm64, low half positive" : "arm64, low half negative", call((ULONG_PTR)table, 0, name), name)) return 2;
        if ((rc = call((ULONG_PTR)table, 0, (void *)0x10000)) != -14) { printf("a bad buffer returned %#lx\n", rc); return 3; }
    }
    return 0;
}

int main(int argc, char **argv)
{
    char (*name)[65] = VirtualAlloc(NULL, 6 * 65, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);

    setvbuf(stdout, NULL, _IONBF, 0);
    if (!name || !GetDesktopWindow()) return 1;
    memset(name, 0x55, 6 * 65);
    return argc > 1 && !strcmp(argv[1], "arm64") ? arm64(name) : intel(name);
}
