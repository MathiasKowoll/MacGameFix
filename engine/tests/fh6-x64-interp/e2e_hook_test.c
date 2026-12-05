/* e2e_hook_test.c: End-to-end Phase 2C test loading chaintest.dll (the real exception_chain.h +
 * guarded_interp.h hook patched into stock CrossOver 41303 ntdll.dll) and running FH6's rotating
 * trampoline + native call-out + 2-trap guarded IAT tail-call workload through real Wine dispatch.
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include <windows.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static __attribute__((noinline)) uint64_t helper_fn(uint64_t a, uint64_t b) {
    return (a * 6364136223846793005ull + 1442695040888963407ull) ^ (b << 5);
}

static __attribute__((noinline)) uint64_t tail_iat_fn(uint64_t x) {
    return (x ^ 0xabcdef0123456789ull) + 0x42424242u;
}

static uint64_t (*iat_ptr)(uint64_t) = tail_iat_fn;

struct guarded_entry {
    uint8_t *entry;
    uint8_t *exit_ud;
    uint8_t *tail_ret_ud;
    uint8_t  displaced[8];
    uint32_t displaced_len;
    size_t   body_len;
    uint32_t key;
    int      encrypted;
};

static struct guarded_entry funcs[2];
static uint8_t *tramp_ring;
static uint32_t tramp_idx;
static uint8_t *iat_stub;
static uint64_t saved_tail_ret;
static volatile LONG64 veh_ent, veh_ex, veh_tail;

static uint8_t ks(uint32_t k, size_t off) {
    uint32_t x = k ^ (uint32_t)(off * 0x9e3779b1u + 0x85ebca6bu);
    x ^= x >> 13; x *= 0xc2b2ae35u;
    return (uint8_t)(x ^ (x >> 16));
}

static void crypt_body(struct guarded_entry *f, uint32_t k) {
    for (size_t i = 0; i < f->body_len; i++)
        f->entry[f->displaced_len + i] ^= ks(k, i);
}

static LONG CALLBACK game_veh(EXCEPTION_POINTERS *exc) {
    if (exc->ExceptionRecord->ExceptionCode != EXCEPTION_ILLEGAL_INSTRUCTION)
        return EXCEPTION_CONTINUE_SEARCH;
    uint8_t *ip = (uint8_t *)(uintptr_t)exc->ContextRecord->Rip;

    for (int i = 0; i < 2; i++) {
        struct guarded_entry *f = &funcs[i];
        if (ip == f->entry) {
            if (f->encrypted) { crypt_body(f, f->key); f->encrypted = 0; }
            uint8_t *slot = tramp_ring + ((tramp_idx++) & 127u) * 32u;
            memcpy(slot, f->displaced, f->displaced_len);
            slot[f->displaced_len] = 0xe9;
            int32_t rel = (int32_t)((intptr_t)(f->entry + f->displaced_len) -
                                    (intptr_t)(slot + f->displaced_len + 5));
            memcpy(slot + f->displaced_len + 1, &rel, 4);
            exc->ContextRecord->Rip = (uint64_t)(uintptr_t)slot;
            InterlockedIncrement64(&veh_ent);
            return EXCEPTION_CONTINUE_EXECUTION;
        }
        if (ip == f->exit_ud) {
            if (f->tail_ret_ud) {
                saved_tail_ret = *(uint64_t *)(uintptr_t)exc->ContextRecord->Rsp;
                *(uint64_t *)(uintptr_t)exc->ContextRecord->Rsp = (uint64_t)(uintptr_t)f->tail_ret_ud;
                exc->ContextRecord->Rip = (uint64_t)(uintptr_t)iat_stub;
                InterlockedIncrement64(&veh_tail);
                return EXCEPTION_CONTINUE_EXECUTION;
            }
            if (!f->encrypted) {
                f->key = f->key * 1664525u + 1013904223u;
                crypt_body(f, f->key);
                f->encrypted = 1;
            }
            uint8_t *slot = tramp_ring + ((tramp_idx++) & 127u) * 32u;
            slot[0] = 0xc3;
            exc->ContextRecord->Rip = (uint64_t)(uintptr_t)slot;
            InterlockedIncrement64(&veh_ex);
            return EXCEPTION_CONTINUE_EXECUTION;
        }
        if (f->tail_ret_ud && ip == f->tail_ret_ud) {
            if (!f->encrypted) {
                f->key = f->key * 1664525u + 1013904223u;
                crypt_body(f, f->key);
                f->encrypted = 1;
            }
            exc->ContextRecord->Rip = saved_tail_ret;
            InterlockedIncrement64(&veh_ex);
            return EXCEPTION_CONTINUE_EXECUTION;
        }
    }
    return EXCEPTION_CONTINUE_SEARCH;
}

static void build_leaf(struct guarded_entry *f, uint8_t *at, uint32_t seed) {
    uint8_t *p = at;
    uint8_t disp[5] = { 0x48, 0x89, 0x5c, 0x24, 0x08 };
    memcpy(f->displaced, disp, 5); f->displaced_len = 5;
    *p++ = 0x0e; *p++ = 0x42; *p++ = 0x90; *p++ = 0x17; *p++ = 0x2c;
    uint8_t *body = p;
    *p++ = 0x53;
    *p++ = 0x48; *p++ = 0x83; *p++ = 0xec; *p++ = 0x20;
    *p++ = 0x48; *p++ = 0x89; *p++ = 0xcb;
    *p++ = 0x48; *p++ = 0x89; *p++ = 0xca;
    uint64_t h = (uint64_t)(uintptr_t)helper_fn;
    *p++ = 0x48; *p++ = 0xb8; memcpy(p, &h, 8); p += 8;
    *p++ = 0xff; *p++ = 0xd0;
    *p++ = 0x48; *p++ = 0x01; *p++ = 0xd8;
    *p++ = 0x48; *p++ = 0x83; *p++ = 0xc4; *p++ = 0x20;
    *p++ = 0x5b;
    f->entry = at; f->body_len = (size_t)(p - body);
    f->exit_ud = p; f->tail_ret_ud = NULL; *p++ = 0x16;
    f->key = seed; crypt_body(f, f->key); f->encrypted = 1;
}

static void build_outer(struct guarded_entry *f, uint8_t *at, uint8_t *callee, uint32_t seed) {
    uint8_t *p = at;
    uint8_t disp[5] = { 0x48, 0x89, 0x5c, 0x24, 0x10 };
    memcpy(f->displaced, disp, 5); f->displaced_len = 5;
    *p++ = 0xea; *p++ = 0x2b; *p++ = 0x06; *p++ = 0xc7; *p++ = 0x74;
    uint8_t *body = p;
    *p++ = 0x53;
    *p++ = 0x48; *p++ = 0x83; *p++ = 0xec; *p++ = 0x20;
    *p++ = 0x48; *p++ = 0x89; *p++ = 0xcb;
    int32_t rel = (int32_t)((intptr_t)callee - (intptr_t)(p + 5));
    *p++ = 0xe8; memcpy(p, &rel, 4); p += 4;
    *p++ = 0x48; *p++ = 0x31; *p++ = 0xd8;
    *p++ = 0x48; *p++ = 0x89; *p++ = 0xc1;
    *p++ = 0x48; *p++ = 0x83; *p++ = 0xc4; *p++ = 0x20;
    *p++ = 0x5b;
    f->entry = at; f->body_len = (size_t)(p - body);
    f->exit_ud = p; *p++ = 0x07;
    f->tail_ret_ud = p; *p++ = 0x17;
    f->key = seed; crypt_body(f, f->key); f->encrypted = 1;
}

int main(int argc, char **argv) {
    int expect_interp = argc > 1 ? atoi(argv[1]) : 0;
    setvbuf(stdout, NULL, _IONBF, 0);

    HMODULE mod = LoadLibraryA("chaintest.dll");
    if (!mod) { printf("FAIL: LoadLibrary(chaintest.dll) failed (%lu)\n", GetLastError()); return 1; }
    volatile LONG64 *gi_stats = (volatile LONG64 *)GetProcAddress(mod, "__mgf_guarded_interp_stats");
    if (!gi_stats) { printf("FAIL: __mgf_guarded_interp_stats not exported\n"); return 1; }

    uint8_t *arena = VirtualAlloc(NULL, 1 << 18, MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE);
    tramp_ring = arena + 0x20000;
    iat_stub = arena + 0x30000;
    iat_stub[0] = 0xff; iat_stub[1] = 0x25; memset(iat_stub + 2, 0, 4); memcpy(iat_stub + 6, &iat_ptr, 8);

    build_leaf(&funcs[1], arena + 0x10400, 0x22222222u);
    build_outer(&funcs[0], arena + 0x10000, arena + 0x10400, 0x11111111u);
    FlushInstructionCache(GetCurrentProcess(), arena, 1 << 18);

    PVOID h = AddVectoredExceptionHandler(1, game_veh);
    uint64_t (*fn)(uint64_t) = (uint64_t (*)(uint64_t))(uintptr_t)(arena + 0x10000);

    const int calls = 200;
    LARGE_INTEGER freq, t0, t1;
    QueryPerformanceFrequency(&freq);
    QueryPerformanceCounter(&t0);
    uint64_t sum = 0;
    for (int i = 0; i < calls; i++) sum += fn((uint64_t)(i + 1));
    QueryPerformanceCounter(&t1);
    double avg_us = (double)(t1.QuadPart - t0.QuadPart) * 1e6 / (double)freq.QuadPart / calls;

    RemoveVectoredExceptionHandler(h);

    LONG64 gi_calls = gi_stats[0], gi_ok = gi_stats[1], gi_bail = gi_stats[2];
    LONG64 gi_veh = gi_stats[4], gi_native = gi_stats[5];
    printf("E2E expect=%d avg=%.1f us sum=%016llx veh=%lld/%lld/%lld gi_calls=%lld gi_ok=%lld gi_bail=%lld gi_veh=%lld gi_native=%lld\n",
           expect_interp, avg_us, (unsigned long long)sum,
           (long long)veh_ent, (long long)veh_ex, (long long)veh_tail,
           (long long)gi_calls, (long long)gi_ok, (long long)gi_bail,
           (long long)gi_veh, (long long)gi_native);

    if (veh_ent != calls * 2 || veh_ex != calls * 2 || veh_tail != calls) {
        printf("FAIL: VEH count mismatch\n");
        return 1;
    }
    if (!funcs[0].encrypted || !funcs[1].encrypted) {
        printf("FAIL: body left plaintext\n");
        return 1;
    }
    if (expect_interp) {
        if (gi_ok != calls || gi_bail != 0 || gi_native != calls * 2) {
            printf("FAIL: expected gi_ok=%d gi_bail=0 gi_native=%d\n", calls, calls * 2);
            return 1;
        }
    } else {
        if (gi_calls != 0) {
            printf("FAIL: expected gi_calls=0 when disabled, got %lld\n", (long long)gi_calls);
            return 1;
        }
    }
    return 0;
}
