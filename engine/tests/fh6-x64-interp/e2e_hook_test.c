/* e2e_hook_test.c: End-to-end Phase 2C test loading chaintest.dll (the real exception_chain.h +
 * guarded_interp.h hook patched into stock CrossOver 41303 ntdll.dll) and running FH6's rotating
 * trampoline + native call-out + 2-trap guarded IAT tail-call workload through real Wine dispatch.
 *
 * The test verifies three invariants across disabled (MGF_FH6_GUARDED_INTERP=0) and enabled
 * (MGF_FH6_GUARDED_INTERP=1 and NOTPROTON_MGF_FH6_GUARDED_INTERP_2483190=1) runs:
 *   1. Identical 64-bit output checksum across 200 nested guarded calls.
 *   2. Exact VEH invocation counts (every entry, exit, and guarded tail-call runs the real VEH).
 *   3. All guarded function bodies are left re-encrypted at rest under rotated keys.
 *   4. An exception raised in a native callee of a guarded function can be unwound to main
 *      (the interpreter's return stub is off the stack by then), and the interpreter still
 *      runs on the thread afterwards.
 * The simulated handler uses 40 KiB of stack, which the interpreter's host stack must hold.
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include <windows.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const uint64_t test_security_cookie = 0x2b992ddfa2329876ull;

/* Verifies the MSVC /GS-style stack cookie saved by build_guarded_outer across deep call-outs. */
static __attribute__((noinline)) void verify_stack_cookie_fn(uint64_t cookie) {
    if (cookie != test_security_cookie) {
        printf("FAIL: /GS stack cookie corrupted (got=0x%llx expect=0x%llx)\n",
               (unsigned long long)cookie, (unsigned long long)test_security_cookie);
        ExitProcess(9);
    }
}

/* Unguarded native helper called indirectly from inside the guarded leaf function.
 * Exercises >1 KB of real guest stack and a Win32 heap call to verify KiUserExceptionDispatcher
 * has evacuated the guest stack before the interpreter runs. */
static __attribute__((noinline)) uint64_t native_helper_fn(uint64_t left, uint64_t right) {
    volatile uint8_t stack_probe[1024];
    for (size_t i = 0; i < sizeof(stack_probe); i += 64)
        stack_probe[i] = (uint8_t)(left ^ i);
    void *blk = HeapAlloc(GetProcessHeap(), 0, 64);
    uint64_t extra = blk ? ((uint64_t)(uintptr_t)blk & 0u) : 1u;
    if (blk) HeapFree(GetProcessHeap(), 0, blk);
    return ((left * 6364136223846793005ull + 1442695040888963407ull) ^ (right << 5)) + extra +
           (stack_probe[0] ^ (uint8_t)left);
}

/* Unguarded native function reached through the 2-trap guarded IAT tail-call stub. */
static __attribute__((noinline)) uint64_t native_tail_iat_fn(uint64_t value) {
    return (value ^ 0xabcdef0123456789ull) + 0x42424242u;
}

static uint64_t (*iat_tail_target)(uint64_t) = native_tail_iat_fn;

struct guarded_func {
    uint8_t *entry_addr;
    uint8_t *exit_ud_addr;
    uint8_t *tail_ret_ud_addr; /* non-NULL on outer func to model FH6's 2-trap IAT tail-call */
    uint8_t  displaced_insn[8];
    uint32_t displaced_len;
    size_t   body_len;
    uint32_t cipher_key;       /* rotated on every exit so ciphertext bytes change every call */
    int      encrypted;
};

#define GUARDED_FUNC_COUNT 7
static struct guarded_func guarded_funcs[GUARDED_FUNC_COUNT];
static uint8_t *trampoline_ring;
static uint32_t trampoline_cursor;
static uint8_t *iat_thunk_stub;
static uint64_t saved_tail_return_addr;
static volatile LONG64 veh_entry_count, veh_exit_count, veh_tail_count;

/* Deterministic Murmur3-style avalanche byte stream used to XOR-encrypt/decrypt guarded bodies
 * in place; rotating cipher_key on every exit forces fresh ciphertext bytes each call as FH6 does. */
static uint8_t keystream_byte(uint32_t key_seed, size_t byte_offset) {
    uint32_t mixed = key_seed ^ (uint32_t)(byte_offset * 0x9e3779b1u + 0x85ebca6bu);
    mixed ^= mixed >> 13;
    mixed *= 0xc2b2ae35u;
    return (uint8_t)(mixed ^ (mixed >> 16));
}

static void toggle_body_encryption(struct guarded_func *func, uint32_t key_seed) {
    for (size_t i = 0; i < func->body_len; i++)
        func->entry_addr[func->displaced_len + i] ^= keystream_byte(key_seed, i);
}

/* Simulated game VEH handler matching FH6's Phase 2A mechanics: rotating entry trampolines,
 * rotating single-byte ret exit trampolines, and a 2-trap guarded IAT tail-call. */
static LONG CALLBACK simulated_game_veh(EXCEPTION_POINTERS *exc) {
    if (exc->ExceptionRecord->ExceptionCode != EXCEPTION_ILLEGAL_INSTRUCTION)
        return EXCEPTION_CONTINUE_SEARCH;

    uint8_t *fault_ip = (uint8_t *)(uintptr_t)exc->ContextRecord->Rip;
    /* A real handler's stack use; on the interpreter's host stack too little room faults here. */
    volatile uint8_t stack_use[40 * 1024];
    for (size_t i = 0; i < sizeof(stack_use); i += 4096)
        stack_use[i] = (uint8_t)i;

    for (int i = 0; i < GUARDED_FUNC_COUNT; i++) {
        struct guarded_func *func = &guarded_funcs[i];
        if (!func->entry_addr)
            continue;

        if (fault_ip == func->entry_addr) {
            if (func->encrypted) {
                toggle_body_encryption(func, func->cipher_key);
                func->encrypted = 0;
            }
            /* Emit [displaced 1st prologue insn][jmp rel32 -> body] into the next ring slot. */
            uint8_t *slot = trampoline_ring + ((trampoline_cursor++) & 127u) * 32u;
            memcpy(slot, func->displaced_insn, func->displaced_len);
            slot[func->displaced_len] = 0xe9;
            int32_t rel_disp = (int32_t)((intptr_t)(func->entry_addr + func->displaced_len) -
                                         (intptr_t)(slot + func->displaced_len + 5));
            memcpy(slot + func->displaced_len + 1, &rel_disp, sizeof(rel_disp));
            exc->ContextRecord->Rip = (uint64_t)(uintptr_t)slot;
            InterlockedIncrement64(&veh_entry_count);
            return EXCEPTION_CONTINUE_EXECUTION;
        }

        if (fault_ip == func->exit_ud_addr) {
            if (func->tail_ret_ud_addr) {
                /* 1st trap of guarded IAT tail-call: redirect return to tail_ret_ud_addr and jump to IAT thunk. */
                saved_tail_return_addr = *(uint64_t *)(uintptr_t)exc->ContextRecord->Rsp;
                *(uint64_t *)(uintptr_t)exc->ContextRecord->Rsp = (uint64_t)(uintptr_t)func->tail_ret_ud_addr;
                exc->ContextRecord->Rip = (uint64_t)(uintptr_t)iat_thunk_stub;
                InterlockedIncrement64(&veh_tail_count);
                return EXCEPTION_CONTINUE_EXECUTION;
            }
            if (!func->encrypted) {
                func->cipher_key = func->cipher_key * 1664525u + 1013904223u;
                toggle_body_encryption(func, func->cipher_key);
                func->encrypted = 1;
            }
            /* Emit a single ret (0xc3) into the next rotating ring slot. */
            uint8_t *slot = trampoline_ring + ((trampoline_cursor++) & 127u) * 32u;
            slot[0] = 0xc3;
            exc->ContextRecord->Rip = (uint64_t)(uintptr_t)slot;
            InterlockedIncrement64(&veh_exit_count);
            return EXCEPTION_CONTINUE_EXECUTION;
        }

        if (func->tail_ret_ud_addr && fault_ip == func->tail_ret_ud_addr) {
            /* 2nd trap after IAT tail-callee returns: re-encrypt body and resume at original caller. */
            if (!func->encrypted) {
                func->cipher_key = func->cipher_key * 1664525u + 1013904223u;
                toggle_body_encryption(func, func->cipher_key);
                func->encrypted = 1;
            }
            exc->ContextRecord->Rip = saved_tail_return_addr;
            InterlockedIncrement64(&veh_exit_count);
            return EXCEPTION_CONTINUE_EXECUTION;
        }
    }
    return EXCEPTION_CONTINUE_SEARCH;
}

/* Emit a guarded leaf function that calls native_helper_fn indirectly and exits via 0x16 #UD. */
static void build_guarded_leaf(struct guarded_func *func, uint8_t *addr, uint32_t key_seed) {
    uint8_t *cursor = addr;
    static const uint8_t displaced_prologue[5] = { 0x48, 0x89, 0x5c, 0x24, 0x08 }; /* mov [rsp+8], rbx */

    memcpy(func->displaced_insn, displaced_prologue, sizeof(displaced_prologue));
    func->displaced_len = sizeof(displaced_prologue);
    /* 5-byte entry header starting with 1-byte #UD (0x0e = push cs in legacy 32-bit mode). */
    *cursor++ = 0x0e; *cursor++ = 0x42; *cursor++ = 0x90; *cursor++ = 0x17; *cursor++ = 0x2c;
    uint8_t *body_start = cursor;

    *cursor++ = 0x53;                                          /* push rbx */
    *cursor++ = 0x48; *cursor++ = 0x83; *cursor++ = 0xec; *cursor++ = 0x20; /* sub rsp, 0x20 */
    *cursor++ = 0x48; *cursor++ = 0x89; *cursor++ = 0xcb;      /* mov rbx, rcx */
    *cursor++ = 0x48; *cursor++ = 0x89; *cursor++ = 0xca;      /* mov rdx, rcx */
    uint64_t helper_addr = (uint64_t)(uintptr_t)native_helper_fn;
    *cursor++ = 0x48; *cursor++ = 0xb8; memcpy(cursor, &helper_addr, sizeof(helper_addr)); cursor += 8;
    *cursor++ = 0xff; *cursor++ = 0xd0;                        /* call rax (indirect native call-out) */
    *cursor++ = 0x48; *cursor++ = 0x01; *cursor++ = 0xd8;      /* add rax, rbx */
    *cursor++ = 0x48; *cursor++ = 0x83; *cursor++ = 0xc4; *cursor++ = 0x20; /* add rsp, 0x20 */
    *cursor++ = 0x5b;                                          /* pop rbx */

    func->entry_addr = addr;
    func->body_len = (size_t)(cursor - body_start);
    func->exit_ud_addr = cursor;
    func->tail_ret_ud_addr = NULL;
    *cursor++ = 0x16; /* exit #UD -> rotating ret trampoline */
    func->cipher_key = key_seed;
    toggle_body_encryption(func, func->cipher_key);
    func->encrypted = 1;
}

/* Emit a guarded outer function that calls guarded_leaf and exits via a 2-trap guarded IAT tail-call. */
static void build_guarded_outer(struct guarded_func *func, uint8_t *addr, uint8_t *callee_addr,
                                uint32_t key_seed) {
    uint8_t *cursor = addr;
    static const uint8_t displaced_prologue[5] = { 0x48, 0x89, 0x5c, 0x24, 0x10 }; /* mov [rsp+0x10], rbx */

    memcpy(func->displaced_insn, displaced_prologue, sizeof(displaced_prologue));
    func->displaced_len = sizeof(displaced_prologue);
    /* 5-byte entry header starting with 1-byte #UD (0xea = far jmp in legacy 32-bit mode). */
    *cursor++ = 0xea; *cursor++ = 0x2b; *cursor++ = 0x06; *cursor++ = 0xc7; *cursor++ = 0x74;
    uint8_t *body_start = cursor;

    *cursor++ = 0x53;                                          /* push rbx */
    *cursor++ = 0x55;                                          /* push rbp */
    *cursor++ = 0x48; *cursor++ = 0x81; *cursor++ = 0xec;      /* sub rsp, 0x208 (520B frame, 16B aligned) */
    { uint32_t frame_sz = 0x208; memcpy(cursor, &frame_sz, 4); cursor += 4; }
    *cursor++ = 0x48; *cursor++ = 0x89; *cursor++ = 0xcb;      /* mov rbx, rcx */
    /* Save MSVC /GS-style stack cookie (test_security_cookie ^ rsp) at [rsp+0x1e0]. */
    *cursor++ = 0x48; *cursor++ = 0xb8;
    memcpy(cursor, &test_security_cookie, sizeof(test_security_cookie)); cursor += 8;
    *cursor++ = 0x48; *cursor++ = 0x33; *cursor++ = 0xc4;      /* xor rax, rsp */
    *cursor++ = 0x48; *cursor++ = 0x89; *cursor++ = 0x84; *cursor++ = 0x24;
    { uint32_t cookie_off = 0x1e0; memcpy(cursor, &cookie_off, 4); cursor += 4; }
    int32_t callee_rel = (int32_t)((intptr_t)callee_addr - (intptr_t)(cursor + 5));
    *cursor++ = 0xe8; memcpy(cursor, &callee_rel, sizeof(callee_rel)); cursor += 4; /* call guarded_leaf */
    *cursor++ = 0x48; *cursor++ = 0x31; *cursor++ = 0xd8;      /* xor rax, rbx */
    *cursor++ = 0x48; *cursor++ = 0x89; *cursor++ = 0xc5;      /* mov rbp, rax (preserve result) */
    /* Verify stack cookie via native call-out, mirroring FH6's call __security_check_cookie. */
    *cursor++ = 0x48; *cursor++ = 0x8b; *cursor++ = 0x8c; *cursor++ = 0x24;
    { uint32_t cookie_off = 0x1e0; memcpy(cursor, &cookie_off, 4); cursor += 4; }
    *cursor++ = 0x48; *cursor++ = 0x33; *cursor++ = 0xcc;      /* xor rcx, rsp */
    uint64_t check_addr = (uint64_t)(uintptr_t)verify_stack_cookie_fn;
    *cursor++ = 0x48; *cursor++ = 0xb8; memcpy(cursor, &check_addr, sizeof(check_addr)); cursor += 8;
    *cursor++ = 0xff; *cursor++ = 0xd0;                        /* call rax (verify_stack_cookie_fn) */
    *cursor++ = 0x48; *cursor++ = 0x89; *cursor++ = 0xe9;      /* mov rcx, rbp (arg1 for IAT tail-call) */
    *cursor++ = 0x48; *cursor++ = 0x81; *cursor++ = 0xc4;      /* add rsp, 0x208 */
    { uint32_t frame_sz = 0x208; memcpy(cursor, &frame_sz, 4); cursor += 4; }
    *cursor++ = 0x5d;                                          /* pop rbp */
    *cursor++ = 0x5b;                                          /* pop rbx */

    func->entry_addr = addr;
    func->body_len = (size_t)(cursor - body_start);
    func->exit_ud_addr = cursor;
    *cursor++ = 0x07; /* 1st trap: guarded IAT tail-call */
    func->tail_ret_ud_addr = cursor;
    *cursor++ = 0x17; /* 2nd trap: re-encrypt and return to caller */
    func->cipher_key = key_seed;
    toggle_body_encryption(func, func->cipher_key);
    func->encrypted = 1;
}

/* Emit a simple guarded leaf that runs deterministic unsupported shld when with_bail_insn != 0. */
static void build_guarded_simple(struct guarded_func *func, uint8_t *addr,
                                 int with_bail_insn, uint32_t key_seed) {
    uint8_t *cursor = addr;
    static const uint8_t displaced_prologue[5] = { 0x48, 0x89, 0x5c, 0x24, 0x08 }; /* mov [rsp+8], rbx */

    memcpy(func->displaced_insn, displaced_prologue, sizeof(displaced_prologue));
    func->displaced_len = sizeof(displaced_prologue);
    *cursor++ = 0x0e; *cursor++ = 0x42; *cursor++ = 0x90; *cursor++ = 0x17; *cursor++ = 0x2c;
    uint8_t *body_start = cursor;

    *cursor++ = 0x48; *cursor++ = 0x89; *cursor++ = 0xc8; /* mov rax, rcx */
    if (with_bail_insn) {
        /* shld rax, rcx, 4: deterministic on Rosetta, intentionally unsupported to test backoff. */
        *cursor++ = 0x48; *cursor++ = 0x0f; *cursor++ = 0xa4; *cursor++ = 0xc8; *cursor++ = 0x04;
    } else {
        *cursor++ = 0x48; *cursor++ = 0x83; *cursor++ = 0xc0; *cursor++ = 0x2a; /* add rax, 42 */
    }
    *cursor++ = 0x48; *cursor++ = 0x8b; *cursor++ = 0x5c; *cursor++ = 0x24; *cursor++ = 0x08; /* mov rbx, [rsp+8] */

    func->entry_addr = addr;
    func->body_len = (size_t)(cursor - body_start);
    func->exit_ud_addr = cursor;
    func->tail_ret_ud_addr = NULL;
    *cursor++ = 0x16;
    func->cipher_key = key_seed;
    toggle_body_encryption(func, func->cipher_key);
    func->encrypted = 1;
}

/* Emit a guarded outer body that calls a nested guarded leaf (saving in-process VEH traps) and
 * then hits deterministic unsupported shld; must NOT back off because it saves nested traps. */
static void build_guarded_partial_bail(struct guarded_func *func, uint8_t *addr,
                                       uint8_t *callee_addr, uint32_t key_seed) {
    uint8_t *cursor = addr;
    static const uint8_t displaced_prologue[5] = { 0x48, 0x89, 0x5c, 0x24, 0x08 }; /* mov [rsp+8], rbx */

    memcpy(func->displaced_insn, displaced_prologue, sizeof(displaced_prologue));
    func->displaced_len = sizeof(displaced_prologue);
    *cursor++ = 0x0e; *cursor++ = 0x42; *cursor++ = 0x90; *cursor++ = 0x17; *cursor++ = 0x2c;
    uint8_t *body_start = cursor;

    *cursor++ = 0x53;                                          /* push rbx */
    *cursor++ = 0x48; *cursor++ = 0x83; *cursor++ = 0xec; *cursor++ = 0x20; /* sub rsp, 0x20 */
    *cursor++ = 0x48; *cursor++ = 0x89; *cursor++ = 0xcb;      /* mov rbx, rcx */
    int32_t callee_rel = (int32_t)((intptr_t)callee_addr - (intptr_t)(cursor + 5));
    *cursor++ = 0xe8; memcpy(cursor, &callee_rel, sizeof(callee_rel)); cursor += 4; /* call guarded_leaf */
    /* shld rax, rbx, 4: deterministic on Rosetta, intentionally unsupported after nested VEH saved. */
    *cursor++ = 0x48; *cursor++ = 0x0f; *cursor++ = 0xa4; *cursor++ = 0xd8; *cursor++ = 0x04;
    *cursor++ = 0x48; *cursor++ = 0x83; *cursor++ = 0xc4; *cursor++ = 0x20; /* add rsp, 0x20 */
    *cursor++ = 0x5b;                                          /* pop rbx */

    func->entry_addr = addr;
    func->body_len = (size_t)(cursor - body_start);
    func->exit_ud_addr = cursor;
    func->tail_ret_ud_addr = NULL;
    *cursor++ = 0x16;
    func->cipher_key = key_seed;
    toggle_body_encryption(func, func->cipher_key);
    func->encrypted = 1;
}

/* Unguarded native helper that raises a continuable exception no vectored handler but the
 * last takes, as a C++ throw passes them all before it is unwound. */
#define TEST_THROW_CODE 0xe0000261u
static __attribute__((noinline)) uint64_t native_raise_fn(uint64_t value) {
    RaiseException(TEST_THROW_CODE, 0, 0, NULL);
    return value * 3u + 7u;
}

int main(int argc, char **argv);
static volatile LONG unwind_reached_main, unwind_lost;

/* Registered last: walks the stack from the raise as the unwinder would, and must reach main.
 * A frame with no function entry is a leaf, which is how the unwinder takes a return stub. */
static LONG CALLBACK unwind_check_veh(EXCEPTION_POINTERS *exc) {
    if (exc->ExceptionRecord->ExceptionCode != TEST_THROW_CODE)
        return EXCEPTION_CONTINUE_SEARCH;
    CONTEXT walk = *exc->ContextRecord;
    NT_TIB *tib = (NT_TIB *)NtCurrentTeb();
    int reached = 0;
    for (int frame = 0; frame < 48 && walk.Rip; frame++) {
        DWORD64 image_base = 0;
        RUNTIME_FUNCTION *entry = RtlLookupFunctionEntry(walk.Rip, &image_base, NULL);
        if (entry) {
            void *handler_data = NULL;
            DWORD64 establisher = 0;
            if (image_base + entry->BeginAddress == (DWORD64)(uintptr_t)main) { reached = 1; break; }
            RtlVirtualUnwind(UNW_FLAG_NHANDLER, image_base, walk.Rip, entry, &walk,
                             &handler_data, &establisher, NULL);
        } else {
            if (walk.Rsp < (DWORD64)(uintptr_t)tib->StackLimit ||
                walk.Rsp + 8 > (DWORD64)(uintptr_t)tib->StackBase)
                break;
            walk.Rip = *(DWORD64 *)(uintptr_t)walk.Rsp;
            walk.Rsp += 8;
        }
    }
    InterlockedIncrement(reached ? &unwind_reached_main : &unwind_lost);
    return EXCEPTION_CONTINUE_EXECUTION;
}

/* Emit a guarded function, with unwind information as a compiler gives one, that calls
 * native_raise_fn. unwind_info is 8 bytes inside the arena; table is the function's entry. */
static void build_guarded_thrower(struct guarded_func *func, uint8_t *arena, uint8_t *addr,
                                  uint8_t *unwind_info, RUNTIME_FUNCTION *table, uint32_t key_seed) {
    uint8_t *cursor = addr;
    static const uint8_t displaced_prologue[5] = { 0x48, 0x89, 0x5c, 0x24, 0x08 }; /* mov [rsp+8], rbx */

    memcpy(func->displaced_insn, displaced_prologue, sizeof(displaced_prologue));
    func->displaced_len = sizeof(displaced_prologue);
    *cursor++ = 0x0e; *cursor++ = 0x42; *cursor++ = 0x90; *cursor++ = 0x17; *cursor++ = 0x2c;
    uint8_t *body_start = cursor;

    *cursor++ = 0x48; *cursor++ = 0x83; *cursor++ = 0xec; *cursor++ = 0x28; /* sub rsp, 0x28 */
    uint64_t raise_addr = (uint64_t)(uintptr_t)native_raise_fn;
    *cursor++ = 0x48; *cursor++ = 0xb8; memcpy(cursor, &raise_addr, sizeof(raise_addr)); cursor += 8;
    *cursor++ = 0xff; *cursor++ = 0xd0;                        /* call rax (native call-out that raises) */
    *cursor++ = 0x48; *cursor++ = 0x83; *cursor++ = 0xc0; *cursor++ = 0x01; /* add rax, 1 */
    *cursor++ = 0x48; *cursor++ = 0x83; *cursor++ = 0xc4; *cursor++ = 0x28; /* add rsp, 0x28 */
    *cursor++ = 0x48; *cursor++ = 0x8b; *cursor++ = 0x5c; *cursor++ = 0x24; *cursor++ = 0x08; /* mov rbx, [rsp+8] */

    func->entry_addr = addr;
    func->body_len = (size_t)(cursor - body_start);
    func->exit_ud_addr = cursor;
    func->tail_ret_ud_addr = NULL;
    *cursor++ = 0x16;

    /* UNWIND_INFO: version 1, a 4-byte prologue, one code: UWOP_ALLOC_SMALL of 0x28 at offset 4. */
    static const uint8_t info[8] = { 0x01, 0x04, 0x01, 0x00, 0x04, 0x42, 0x00, 0x00 };
    memcpy(unwind_info, info, sizeof(info));
    table->BeginAddress = (DWORD)(body_start - arena);
    table->EndAddress = (DWORD)(cursor - arena);
    table->UnwindData = (DWORD)(unwind_info - arena);

    func->cipher_key = key_seed;
    toggle_body_encryption(func, func->cipher_key);
    func->encrypted = 1;
}

int main(int argc, char **argv) {
    int expect_interp = argc > 1 ? atoi(argv[1]) : 0;
    setvbuf(stdout, NULL, _IONBF, 0);

    HMODULE hook_dll = LoadLibraryA("chaintest.dll");
    if (!hook_dll) {
        printf("FAIL: LoadLibrary(chaintest.dll) failed (%lu)\n", GetLastError());
        return 1;
    }
    volatile LONG64 *interp_stats =
        (volatile LONG64 *)GetProcAddress(hook_dll, "__mgf_guarded_interp_stats");
    if (!interp_stats) {
        printf("FAIL: __mgf_guarded_interp_stats not exported\n");
        return 1;
    }

    uint8_t *code_arena = VirtualAlloc(NULL, 1 << 18, MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE);
    if (!code_arena) {
        printf("FAIL: VirtualAlloc failed\n");
        return 1;
    }

    /* Lay out the rotating trampoline ring and RIP-relative IAT thunk (jmp qword ptr [rip+0]). */
    trampoline_ring = code_arena + 0x20000;
    iat_thunk_stub = code_arena + 0x30000;
    iat_thunk_stub[0] = 0xff;
    iat_thunk_stub[1] = 0x25;
    memset(iat_thunk_stub + 2, 0, 4);
    memcpy(iat_thunk_stub + 6, &iat_tail_target, sizeof(iat_tail_target));

    build_guarded_leaf(&guarded_funcs[1], code_arena + 0x10400, 0x22222222u);
    build_guarded_outer(&guarded_funcs[0], code_arena + 0x10000, code_arena + 0x10400, 0x11111111u);
    build_guarded_simple(&guarded_funcs[2], code_arena + 0x10800, 0, 0x33333333u);
    build_guarded_simple(&guarded_funcs[3], code_arena + 0x10c00, 1, 0x44444444u);
    build_guarded_simple(&guarded_funcs[5], code_arena + 0x11400, 0, 0x66666666u);
    build_guarded_partial_bail(&guarded_funcs[4], code_arena + 0x11000, code_arena + 0x11400, 0x55555555u);
    static RUNTIME_FUNCTION thrower_table;
    build_guarded_thrower(&guarded_funcs[6], code_arena, code_arena + 0x11800, code_arena + 0x38000,
                          &thrower_table, 0x77777777u);
    if (!RtlAddFunctionTable(&thrower_table, 1, (DWORD64)(uintptr_t)code_arena)) {
        printf("FAIL: RtlAddFunctionTable failed\n");
        return 1;
    }
    FlushInstructionCache(GetCurrentProcess(), code_arena, 1 << 18);

    PVOID veh_handle = AddVectoredExceptionHandler(1, simulated_game_veh);
    PVOID unwind_handle = AddVectoredExceptionHandler(0, unwind_check_veh);
    uint64_t (*outer_entry_fn)(uint64_t)   = (uint64_t (*)(uint64_t))(uintptr_t)(code_arena + 0x10000);
    uint64_t (*cold_entry_fn)(uint64_t)    = (uint64_t (*)(uint64_t))(uintptr_t)(code_arena + 0x10800);
    uint64_t (*bail_entry_fn)(uint64_t)    = (uint64_t (*)(uint64_t))(uintptr_t)(code_arena + 0x10c00);
    uint64_t (*partial_entry_fn)(uint64_t) = (uint64_t (*)(uint64_t))(uintptr_t)(code_arena + 0x11000);
    uint64_t (*thrower_entry_fn)(uint64_t) = (uint64_t (*)(uint64_t))(uintptr_t)(code_arena + 0x11800);

    const int warmup_hits = 16;
    const int backoff_limit = 64;
    const int cold_calls = 5;
    const int call_count = 200;
    const int bail_calls = 120;
    const int partial_calls = 100;
    const int thrower_calls = 40;
    const int post_calls = 20;

    /* Phase 1: cold guarded site (< warmup threshold) must remain natively on Rosetta. */
    uint64_t checksum = 0;
    for (int i = 0; i < cold_calls; i++)
        checksum += cold_entry_fn((uint64_t)(i + 1));
    LONG64 cold_gi_calls = interp_stats[0];

    /* Phase 2: hot nested guarded chain warms up on hits 1..15, then interprets hits 16..200. */
    LARGE_INTEGER qpc_freq, start_tick, end_tick;
    QueryPerformanceFrequency(&qpc_freq);
    QueryPerformanceCounter(&start_tick);
    for (int i = 0; i < call_count; i++)
        checksum += outer_entry_fn((uint64_t)(i + 1));
    QueryPerformanceCounter(&end_tick);
    double avg_us = (double)(end_tick.QuadPart - start_tick.QuadPart) * 1e6 /
                    (double)qpc_freq.QuadPart / call_count;
    LONG64 hot_gi_ok = interp_stats[1];
    LONG64 hot_gi_bail = interp_stats[2];
    LONG64 hot_gi_native = interp_stats[5];

    /* Phase 3: zero-VEH always-bailing site warms up (15), bails exactly backoff_limit (64), then backs off. */
    for (int i = 0; i < bail_calls; i++)
        checksum += bail_entry_fn((uint64_t)(i + 1));
    LONG64 useless_bail = interp_stats[2];

    /* Phase 4: partial-bailing site that saves nested VEH traps must NOT back off (15 warmup + 85 active). */
    for (int i = 0; i < partial_calls; i++)
        checksum += partial_entry_fn((uint64_t)(i + 1));

    /* Phase 5: a native callee that raises. Past warmup each call abandons an interpreter run
     * (more of them than a thread has run slots); the hot chain must still be interpreted after. */
    LONG64 partial_gi_bail = interp_stats[2];
    for (int i = 0; i < thrower_calls; i++)
        checksum += thrower_entry_fn((uint64_t)(i + 1));
    LONG64 pre_post_ok = interp_stats[1];
    for (int i = 0; i < post_calls; i++)
        checksum += outer_entry_fn((uint64_t)(i + 1000));
    LONG64 post_ok = interp_stats[1] - pre_post_ok;

    RemoveVectoredExceptionHandler(unwind_handle);
    RemoveVectoredExceptionHandler(veh_handle);

    LONG64 gi_calls = interp_stats[0];
    LONG64 gi_ok = interp_stats[1];
    LONG64 gi_bail = interp_stats[2];
    LONG64 gi_veh = interp_stats[4];
    LONG64 gi_native = interp_stats[5];
    printf("E2E expect=%d avg=%.1f us sum=%016llx veh=%lld/%lld/%lld gi_calls=%lld gi_ok=%lld gi_bail=%lld gi_veh=%lld gi_native=%lld\n",
           expect_interp, avg_us, (unsigned long long)checksum,
           (long long)veh_entry_count, (long long)veh_exit_count, (long long)veh_tail_count,
           (long long)gi_calls, (long long)gi_ok, (long long)gi_bail,
           (long long)gi_veh, (long long)gi_native);

    LONG64 expect_veh_entries = cold_calls + call_count * 2 + bail_calls + partial_calls * 2 +
                                thrower_calls + post_calls * 2;
    if (veh_entry_count != expect_veh_entries || veh_exit_count != expect_veh_entries ||
        veh_tail_count != call_count + post_calls) {
        printf("FAIL: VEH count mismatch (got %lld/%lld/%lld expect %lld/%lld/%d)\n",
               (long long)veh_entry_count, (long long)veh_exit_count, (long long)veh_tail_count,
               (long long)expect_veh_entries, (long long)expect_veh_entries, call_count + post_calls);
        return 1;
    }
    if (unwind_reached_main != thrower_calls || unwind_lost != 0) {
        printf("FAIL: of %d raises in a native callee, %ld unwound to main and %ld did not\n",
               thrower_calls, (long)unwind_reached_main, (long)unwind_lost);
        return 1;
    }
    for (int i = 0; i < GUARDED_FUNC_COUNT; i++) {
        if (!guarded_funcs[i].encrypted) {
            printf("FAIL: guarded body %d left plaintext\n", i);
            return 1;
        }
    }
    if (expect_interp) {
        int expect_hot_ok = call_count - (warmup_hits - 1);
        int expect_partial_active = partial_calls - (warmup_hits - 1);
        /* Cold site (< warmup) must never enter interpreter. */
        if (cold_gi_calls != 0) {
            printf("FAIL: cold site entered interpreter (%lld calls)\n", (long long)cold_gi_calls);
            return 1;
        }
        /* Hot chain: 15 warmup + 185 interpreted; 3 native call-outs per interpreted call. */
        if (hot_gi_ok != expect_hot_ok || hot_gi_bail != 0 || hot_gi_native != expect_hot_ok * 3) {
            printf("FAIL: hot phase expected ok=%d bail=0 native=%d, got ok=%lld bail=%lld native=%lld\n",
                   expect_hot_ok, expect_hot_ok * 3,
                   (long long)hot_gi_ok, (long long)hot_gi_bail, (long long)hot_gi_native);
            return 1;
        }
        /* Zero-VEH always-bailing site must stop at exactly backoff_limit (64) bailouts. */
        if (useless_bail != backoff_limit) {
            printf("FAIL: useless backoff phase expected bail=%d, got bail=%lld\n",
                   backoff_limit, (long long)useless_bail);
            return 1;
        }
        /* Trap-saving partial site must stay active past backoff_limit (85 partial bailouts). */
        if (partial_gi_bail != backoff_limit + expect_partial_active) {
            printf("FAIL: partial-bail phase expected bail=%d, got bail=%lld\n",
                   backoff_limit + expect_partial_active, (long long)partial_gi_bail);
            return 1;
        }
        /* Abandoned runs are not counted, and must leave the thread's run slots free. */
        if (post_ok != post_calls || gi_ok != expect_hot_ok + post_calls || gi_bail != partial_gi_bail) {
            printf("FAIL: after %d abandoned runs expected ok=+%d bail=+0, got ok=+%lld (%lld) bail=%lld\n",
                   thrower_calls - (warmup_hits - 1), post_calls, (long long)post_ok,
                   (long long)gi_ok, (long long)gi_bail);
            return 1;
        }
    } else if (gi_calls != 0) {
        printf("FAIL: expected gi_calls=0 when disabled, got %lld\n", (long long)gi_calls);
        return 1;
    }

    VirtualFree(code_arena, 0, MEM_RELEASE);
    return 0;
}
