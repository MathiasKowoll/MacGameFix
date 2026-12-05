/* poc.c: Proof-of-concept benchmark for Tier 2 (issue-261): executing decrypted guarded functions
 * in a userspace x86-64 interpreter inside the exception dispatcher so Rosetta never translates
 * the self-modifying code pages.
 *
 * Models the nested 5-function chain A -> B -> C -> D -> E observed in FH6 run 8/9 (556, 1470,
 * 1413, 269, 252 bytes; 10 traps/call), with B..E packed onto one 16 KB Apple Silicon page and
 * re-encrypted under a fresh rolling key on every exit. Compares Rosetta native execution,
 * single-trap nested interpretation, shared-page native neighbors (16 KB and 4 KB), and bounded
 * caller-loop lookahead, then cross-checks bit-exactness and ciphertext-at-rest.
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include <windows.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MARK_ENTRY       0x16
#define MARK_EXIT        0x06
#define MAX_CHAIN_CALLS  64
#define MAX_LOOKAHEAD    64
#define MAX_INTERP_STEPS 200000

struct guarded_func {
    BYTE *base;         /* base[0] = MARK_ENTRY, base[1..body] = code, base[1+body] = MARK_EXIT */
    SIZE_T body_len;
    uint32_t key;       /* rolling XOR keystream seed; rotated on every re-encrypt */
    int encrypted;
};

static struct guarded_func guarded_funcs[8];
static int num_guarded_funcs;
static volatile LONG64 veh_entries, veh_exits;
static int interp_mode; /* 0 = rosetta-native, 1 = interp-nested, 2 = interp-loop */
static double qpc_us_per_tick;

/* Deterministic Murmur3-style avalanche byte stream used to XOR-encrypt/decrypt guarded bodies. */
static uint32_t keystream_byte(uint32_t key_seed, SIZE_T byte_offset) {
    uint32_t mixed = key_seed ^ (uint32_t)(byte_offset * 0x9e3779b1u + 0x85ebca6bu);
    mixed ^= mixed >> 13;
    mixed *= 0xc2b2ae35u;
    return (mixed ^ (mixed >> 16)) & 0xffu;
}

static void toggle_crypt(struct guarded_func *func, uint32_t key) {
    for (SIZE_T i = 0; i < func->body_len; i++)
        func->base[1 + i] ^= (BYTE)keystream_byte(key, i);
}

/* Unmodified game VEH model: decrypt on entry #UD, re-encrypt under a fresh key on exit #UD. */
static LONG CALLBACK real_game_veh(EXCEPTION_POINTERS *exc) {
    if (exc->ExceptionRecord->ExceptionCode != EXCEPTION_ILLEGAL_INSTRUCTION)
        return EXCEPTION_CONTINUE_SEARCH;

    BYTE *fault_ip = (BYTE *)exc->ContextRecord->Rip;
    for (int i = 0; i < num_guarded_funcs; i++) {
        struct guarded_func *func = &guarded_funcs[i];
        if (fault_ip == func->base) {
            if (func->encrypted) {
                toggle_crypt(func, func->key);
                func->encrypted = 0;
            }
            exc->ContextRecord->Rip = (DWORD64)(func->base + 1);
            InterlockedIncrement64(&veh_entries);
            return EXCEPTION_CONTINUE_EXECUTION;
        }
        if (fault_ip == func->base + 1 + func->body_len) {
            if (!func->encrypted) {
                /* Rotate key on every exit so Rosetta never sees repeated plaintext bytes. */
                func->key = func->key * 1664525u + 1013904223u;
                toggle_crypt(func, func->key);
                func->encrypted = 1;
            }
            exc->ContextRecord->Rip = *(DWORD64 *)exc->ContextRecord->Rsp;
            exc->ContextRecord->Rsp += 8;
            InterlockedIncrement64(&veh_exits);
            return EXCEPTION_CONTINUE_EXECUTION;
        }
    }
    return EXCEPTION_CONTINUE_SEARCH;
}

/* Minimal x86-64 interpreter for the guarded bodies and caller loop; returns 0 to bail out. */
static int interp_step(CONTEXT *ctx, int *hit_ud) {
    const BYTE *insn = (const BYTE *)ctx->Rip;
    *hit_ud = 0;

    if (insn[0] == MARK_ENTRY || insn[0] == MARK_EXIT) {
        *hit_ud = 1;
        return 1;
    }
    if (insn[0] == 0x90) { /* nop */
        ctx->Rip += 1;
        return 1;
    }
    if (insn[0] == 0x55) { /* push rbp */
        ctx->Rsp -= 8;
        *(DWORD64 *)ctx->Rsp = ctx->Rbp;
        ctx->Rip += 1;
        return 1;
    }
    if (insn[0] == 0x5d) { /* pop rbp */
        ctx->Rbp = *(DWORD64 *)ctx->Rsp;
        ctx->Rsp += 8;
        ctx->Rip += 1;
        return 1;
    }
    if (insn[0] == 0x53) { /* push rbx */
        ctx->Rsp -= 8;
        *(DWORD64 *)ctx->Rsp = ctx->Rbx;
        ctx->Rip += 1;
        return 1;
    }
    if (insn[0] == 0x5b) { /* pop rbx */
        ctx->Rbx = *(DWORD64 *)ctx->Rsp;
        ctx->Rsp += 8;
        ctx->Rip += 1;
        return 1;
    }
    if (insn[0] == 0xc3) { /* ret */
        ctx->Rip = *(DWORD64 *)ctx->Rsp;
        ctx->Rsp += 8;
        return 1;
    }
    if (insn[0] == 0xe8) { /* call rel32 */
        int32_t disp32;
        memcpy(&disp32, insn + 1, sizeof disp32);
        ctx->Rsp -= 8;
        *(DWORD64 *)ctx->Rsp = ctx->Rip + 5;
        ctx->Rip = (DWORD64)((int64_t)(ctx->Rip + 5) + disp32);
        return 1;
    }
    if (insn[0] == 0xff && insn[1] == 0xd0) { /* call rax */
        ctx->Rsp -= 8;
        *(DWORD64 *)ctx->Rsp = ctx->Rip + 2;
        ctx->Rip = ctx->Rax;
        return 1;
    }
    if (insn[0] == 0xff && insn[1] == 0xd7) { /* call rdi */
        ctx->Rsp -= 8;
        *(DWORD64 *)ctx->Rsp = ctx->Rip + 2;
        ctx->Rip = ctx->Rdi;
        return 1;
    }
    if (insn[0] == 0xff && insn[1] == 0xce) { /* dec esi */
        uint32_t dec_val = (uint32_t)ctx->Rsi - 1u;
        ctx->Rsi = dec_val;
        ctx->EFlags = (ctx->EFlags & ~0x40u) | (dec_val == 0 ? 0x40u : 0u);
        ctx->Rip += 2;
        return 1;
    }
    if (insn[0] == 0x83 && insn[1] == 0xee) { /* sub esi, imm8 */
        uint32_t sub_val = (uint32_t)ctx->Rsi - (uint32_t)(int32_t)(int8_t)insn[2];
        ctx->Rsi = sub_val;
        ctx->EFlags = (ctx->EFlags & ~0x40u) | (sub_val == 0 ? 0x40u : 0u);
        ctx->Rip += 3;
        return 1;
    }
    if (insn[0] == 0x75) { /* jne rel8 */
        int8_t disp8 = (int8_t)insn[1];
        ctx->Rip = (ctx->EFlags & 0x40u) ? (ctx->Rip + 2) : (DWORD64)((int64_t)(ctx->Rip + 2) + disp8);
        return 1;
    }
    if (insn[0] == 0x48) { /* REX.W integer subset */
        if (insn[1] == 0x89 && insn[2] == 0xe5) { /* mov rbp, rsp */
            ctx->Rbp = ctx->Rsp;
            ctx->Rip += 3;
            return 1;
        }
        if (insn[1] == 0x83 && insn[2] == 0xec) { /* sub rsp, imm8 */
            ctx->Rsp -= (uint8_t)insn[3];
            ctx->Rip += 4;
            return 1;
        }
        if (insn[1] == 0x83 && insn[2] == 0xc4) { /* add rsp, imm8 */
            ctx->Rsp += (uint8_t)insn[3];
            ctx->Rip += 4;
            return 1;
        }
        if (insn[1] == 0x89 && insn[2] == 0x4d) { /* mov [rbp+disp8], rcx */
            *(DWORD64 *)(ctx->Rbp + (int8_t)insn[3]) = ctx->Rcx;
            ctx->Rip += 4;
            return 1;
        }
        if (insn[1] == 0x33 && insn[2] == 0x45) { /* xor rax, [rbp+disp8] */
            ctx->Rax ^= *(DWORD64 *)(ctx->Rbp + (int8_t)insn[3]);
            ctx->Rip += 4;
            return 1;
        }
        if (insn[1] == 0x05) { /* add rax, signext(imm32) */
            int32_t imm32;
            memcpy(&imm32, insn + 2, sizeof imm32);
            ctx->Rax += (int64_t)imm32;
            ctx->Rip += 6;
            return 1;
        }
        if (insn[1] == 0x31 && insn[2] == 0xc8) { /* xor rax, rcx */
            ctx->Rax ^= ctx->Rcx;
            ctx->Rip += 3;
            return 1;
        }
        if (insn[1] == 0x01 && insn[2] == 0xc3) { /* add rbx, rax */
            ctx->Rbx += ctx->Rax;
            ctx->Rip += 3;
            return 1;
        }
        if (insn[1] == 0x01 && insn[2] == 0xc1) { /* add rcx, rax */
            ctx->Rcx += ctx->Rax;
            ctx->Rip += 3;
            return 1;
        }
        if (insn[1] == 0xff && insn[2] == 0xc1) { /* inc rcx */
            ctx->Rcx += 1;
            ctx->Rip += 3;
            return 1;
        }
    }
    return 0; /* unrecognized opcode: bail out cleanly to Rosetta */
}

/* Dispatcher wrapper modeling KiUserExceptionDispatcher + userspace interpreter. */
static LONG CALLBACK dispatcher_veh(EXCEPTION_POINTERS *exc) {
    LONG status = real_game_veh(exc);
    if (status != EXCEPTION_CONTINUE_EXECUTION || interp_mode == 0)
        return status;
    if (exc->ExceptionRecord->ExceptionCode != EXCEPTION_ILLEGAL_INSTRUCTION)
        return status;

    CONTEXT *ctx = exc->ContextRecord;
    EXCEPTION_RECORD synth_rec;
    EXCEPTION_POINTERS synth_exc = { &synth_rec, ctx };
    int depth = 1;
    int chained_outer_calls = 0;
    int lookahead = 0;

    /* Step decrypted bodies in-process, dispatching every nested #UD to real_game_veh verbatim. */
    for (int step = 0; step < MAX_INTERP_STEPS; step++) {
        int hit_ud = 0;
        if (!interp_step(ctx, &hit_ud))
            break;
        if (hit_ud) {
            BYTE marker = *(BYTE *)ctx->Rip;
            memset(&synth_rec, 0, sizeof synth_rec);
            synth_rec.ExceptionCode = EXCEPTION_ILLEGAL_INSTRUCTION;
            synth_rec.ExceptionAddress = (void *)ctx->Rip;
            if (real_game_veh(&synth_exc) != EXCEPTION_CONTINUE_EXECUTION)
                break;
            if (marker == MARK_ENTRY) {
                depth++;
                lookahead = 0;
            } else {
                depth--;
                if (depth == 0) {
                    chained_outer_calls++;
                    if (interp_mode == 1 || chained_outer_calls >= MAX_CHAIN_CALLS)
                        break;
                    lookahead = MAX_LOOKAHEAD;
                }
            }
        } else if (depth == 0) {
            /* Bounded lookahead window in the caller to catch tight guarded-call loops. */
            if (--lookahead <= 0)
                break;
        }
    }
    return EXCEPTION_CONTINUE_EXECUTION;
}

/* Emit a guarded function of ~target_body bytes framed by MARK_ENTRY and MARK_EXIT, encrypted at rest. */
static void build_guarded_func(struct guarded_func *func, BYTE *addr, SIZE_T target_body,
                               BYTE *callee, uint32_t seed) {
    BYTE *cursor = addr;
    *cursor++ = MARK_ENTRY;
    BYTE *body_start = cursor;

    /* Prologue (11 bytes): push rbp; mov rbp, rsp; sub rsp, 0x20; mov [rbp-8], rcx. */
    *cursor++ = 0x55;
    *cursor++ = 0x48; *cursor++ = 0x89; *cursor++ = 0xe5;
    *cursor++ = 0x48; *cursor++ = 0x83; *cursor++ = 0xec; *cursor++ = 0x20;
    *cursor++ = 0x48; *cursor++ = 0x89; *cursor++ = 0x4d; *cursor++ = 0xf8;

    SIZE_T tail_bytes = (callee ? 5 : 0) + 9;
    SIZE_T used_bytes = (SIZE_T)(cursor - body_start);
    SIZE_T fill_bytes = target_body > used_bytes + tail_bytes ? target_body - used_bytes - tail_bytes : 9;
    uint32_t imm = seed | 1u;

    /* Body: repeating (add rax, imm32; xor rax, rcx) blocks padded to target_body bytes. */
    while (fill_bytes >= 9) {
        *cursor++ = 0x48; *cursor++ = 0x05; memcpy(cursor, &imm, sizeof imm); cursor += 4;
        *cursor++ = 0x48; *cursor++ = 0x31; *cursor++ = 0xc8;
        imm += 0x01010101u;
        fill_bytes -= 9;
    }
    while (fill_bytes-- > 0) *cursor++ = 0x90;

    if (callee) {
        int32_t rel32 = (int32_t)(callee - (cursor + 5));
        *cursor++ = 0xe8; memcpy(cursor, &rel32, sizeof rel32); cursor += 4;
    }

    /* Epilogue (9 bytes): xor rax, [rbp-8]; add rsp, 0x20; pop rbp. */
    *cursor++ = 0x48; *cursor++ = 0x33; *cursor++ = 0x45; *cursor++ = 0xf8;
    *cursor++ = 0x48; *cursor++ = 0x83; *cursor++ = 0xc4; *cursor++ = 0x20;
    *cursor++ = 0x5d;

    func->base = addr;
    func->body_len = (SIZE_T)(cursor - body_start);
    *cursor++ = MARK_EXIT;
    func->key = seed;
    toggle_crypt(func, func->key);
    func->encrypted = 1;
}

/* Tight caller loop using instructions the PoC interpreter recognizes (for interp-loop). */
static uint64_t run_guarded_loop(void *entry_fn, uint32_t count, uint64_t seed) {
    uint64_t checksum = 0;
    __asm__ volatile(
        "movq %[fn], %%rdi\n\t"
        "movl %[cnt], %%esi\n\t"
        "movq %[seed], %%rcx\n\t"
        "xorq %%rbx, %%rbx\n\t"
        "movq %%rcx, %%rax\n\t"
        "1:\n\t"
        "call *%%rdi\n\t"
        "addq %%rax, %%rbx\n\t"
        "incq %%rcx\n\t"
        "subl $1, %%esi\n\t"
        "jne 1b\n\t"
        "movq %%rbx, %[acc]\n\t"
        : [acc] "=r"(checksum)
        : [fn] "r"(entry_fn), [cnt] "r"(count), [seed] "r"(seed)
        : "rax", "rbx", "rcx", "rdi", "rsi", "cc", "memory"
    );
    return checksum;
}

static int compare_i64(const void *lhs, const void *rhs) {
    LONGLONG a = *(const LONGLONG *)lhs;
    LONGLONG b = *(const LONGLONG *)rhs;
    return a < b ? -1 : a > b;
}

static uint64_t bench_single_calls(const char *label, void *entry_fn, int mode, int calls,
                                   void (*neighbor_fn)(void)) {
    LONGLONG *samples = malloc(sizeof *samples * calls);
    LARGE_INTEGER start_tick, end_tick;
    double total_ticks = 0;
    uint64_t checksum = 0;
    LONGLONG entries_before = veh_entries, exits_before = veh_exits;

    interp_mode = mode;
    for (int i = 0; i < calls; i++) {
        uint64_t call_result;
        if (neighbor_fn) neighbor_fn();
        QueryPerformanceCounter(&start_tick);
        __asm__ volatile(
            "movq %[seed], %%rcx\n\t"
            "movq %[seed], %%rax\n\t"
            "call *%[fn]\n\t"
            : "=a"(call_result)
            : [fn] "r"(entry_fn), [seed] "r"((uint64_t)(i + 1))
            : "rcx", "cc", "memory"
        );
        QueryPerformanceCounter(&end_tick);
        checksum += call_result;
        samples[i] = end_tick.QuadPart - start_tick.QuadPart;
        total_ticks += samples[i];
    }

    qsort(samples, calls, sizeof *samples, compare_i64);
    printf("%-34s calls=%-5d med=%6.1f p90=%6.1f p99=%7.1f mean=%6.1f max=%8.1f us  veh=%lld/%lld  sum=%016llx\n",
           label, calls,
           samples[calls / 2] * qpc_us_per_tick,
           samples[calls * 9 / 10] * qpc_us_per_tick,
           samples[calls * 99 / 100] * qpc_us_per_tick,
           (total_ticks / calls) * qpc_us_per_tick,
           samples[calls - 1] * qpc_us_per_tick,
           (long long)(veh_entries - entries_before),
           (long long)(veh_exits - exits_before),
           (unsigned long long)checksum);
    fflush(stdout);
    free(samples);
    return checksum;
}

static uint64_t bench_loop_case(const char *label, void *entry_fn, int mode, uint32_t calls) {
    LARGE_INTEGER start_tick, end_tick;
    LONGLONG entries_before = veh_entries, exits_before = veh_exits;

    interp_mode = mode;
    QueryPerformanceCounter(&start_tick);
    uint64_t checksum = run_guarded_loop(entry_fn, calls, 1);
    QueryPerformanceCounter(&end_tick);

    double total_us = (end_tick.QuadPart - start_tick.QuadPart) * qpc_us_per_tick;
    printf("%-34s calls=%-5u total=%8.1f ms  avg=%6.2f us/call  veh=%lld/%lld  sum=%016llx\n",
           label, calls, total_us / 1000.0, total_us / calls,
           (long long)(veh_entries - entries_before),
           (long long)(veh_exits - exits_before),
           (unsigned long long)checksum);
    fflush(stdout);
    return checksum;
}

static int verify_all_encrypted(void) {
    for (int i = 0; i < num_guarded_funcs; i++) {
        if (!guarded_funcs[i].encrypted) {
            printf("FAIL: body %d left plaintext!\n", i);
            return 0;
        }
    }
    return 1;
}

/* Pack A on page_a and B..E onto one 16 KB page_be matching FH6 run 9's sizes. */
static void init_chain(BYTE *page_a, BYTE *page_be) {
    num_guarded_funcs = 5;
    build_guarded_func(&guarded_funcs[4], page_be + 0x1000, 252,  NULL,             0x55555555u);
    build_guarded_func(&guarded_funcs[3], page_be + 0x0e00, 269,  page_be + 0x1000, 0x44444444u);
    build_guarded_func(&guarded_funcs[2], page_be + 0x0700, 1413, page_be + 0x0e00, 0x33333333u);
    build_guarded_func(&guarded_funcs[1], page_be + 0x0000, 1470, page_be + 0x0700, 0x22222222u);
    build_guarded_func(&guarded_funcs[0], page_a,           556,  page_be + 0x0000, 0x11111111u);
}

/* Usage: poc.exe [mode: all|verify|rosetta|rosetta-loop|nested|loop|noisy|noisy4k] [calls] */
int main(int argc, char **argv) {
    const char *mode_arg = argc > 1 ? argv[1] : "all";
    int calls = argc > 2 ? atoi(argv[2]) : 2000;
    LARGE_INTEGER qpc_freq;

    QueryPerformanceFrequency(&qpc_freq);
    qpc_us_per_tick = 1e6 / (double)qpc_freq.QuadPart;
    setvbuf(stdout, NULL, _IONBF, 0);
    AddVectoredExceptionHandler(1, dispatcher_veh);

    /* Allocate fresh 16 KB-aligned regions so Rosetta SMC page state never bleeds between modes. */
    BYTE *code_arena = VirtualAlloc(NULL, 1 << 20, MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE);
    if (!code_arena) {
        fprintf(stderr, "VirtualAlloc failed\n");
        return 2;
    }

    /* Unguarded native leaves sharing B..E's 16 KB page (0x13e00) or E's 4 KB subpage (0x11400). */
    BYTE *neighbor_16k = code_arena + 0x13e00;
    BYTE *neighbor_4k = code_arena + 0x11400;
    neighbor_16k[0] = 0xb8; neighbor_16k[1] = 1; neighbor_16k[2] = 0;
    neighbor_16k[3] = 0;    neighbor_16k[4] = 0; neighbor_16k[5] = 0xc3;
    memcpy(neighbor_4k, neighbor_16k, 6);

    if (!strcmp(mode_arg, "rosetta") || !strcmp(mode_arg, "all")) {
        init_chain(code_arena + 0x20000, code_arena + 0x30000);
        FlushInstructionCache(GetCurrentProcess(), code_arena + 0x20000, 0x20000);
        bench_single_calls("5-fn chain: rosetta-native", code_arena + 0x20000, 0, calls, NULL);
        if (!verify_all_encrypted()) return 1;
    }

    if (!strcmp(mode_arg, "rosetta-loop")) {
        init_chain(code_arena + 0x20000, code_arena + 0x30000);
        FlushInstructionCache(GetCurrentProcess(), code_arena + 0x20000, 0x20000);
        bench_loop_case("5-fn loop:  rosetta-native", code_arena + 0x20000, 0, (uint32_t)calls);
        if (!verify_all_encrypted()) return 1;
    }

    if (!strcmp(mode_arg, "nested") || !strcmp(mode_arg, "all")) {
        init_chain(code_arena + 0x40000, code_arena + 0x50000);
        FlushInstructionCache(GetCurrentProcess(), code_arena + 0x40000, 0x20000);
        bench_single_calls("5-fn chain: interp-nested", code_arena + 0x40000, 1, calls, NULL);
        if (!verify_all_encrypted()) return 1;
    }

    if (!strcmp(mode_arg, "loop") || !strcmp(mode_arg, "all")) {
        init_chain(code_arena + 0x60000, code_arena + 0x70000);
        FlushInstructionCache(GetCurrentProcess(), code_arena + 0x60000, 0x20000);
        bench_loop_case("5-fn loop:  interp-loop (cap 64)", code_arena + 0x60000, 2, (uint32_t)calls);
        if (!verify_all_encrypted()) return 1;
    }

    if (!strcmp(mode_arg, "noisy") || !strcmp(mode_arg, "all")) {
        init_chain(code_arena + 0x00000, code_arena + 0x10000);
        FlushInstructionCache(GetCurrentProcess(), code_arena, 0x20000);
        bench_single_calls("5-fn chain: interp + 16KB neighbor", code_arena, 1, calls,
                           (void (*)(void))neighbor_16k);
        if (!verify_all_encrypted()) return 1;
    }

    if (!strcmp(mode_arg, "noisy4k")) {
        init_chain(code_arena + 0x00000, code_arena + 0x10000);
        FlushInstructionCache(GetCurrentProcess(), code_arena, 0x20000);
        bench_single_calls("5-fn chain: interp + 4KB neighbor", code_arena, 1, calls,
                           (void (*)(void))neighbor_4k);
        if (!verify_all_encrypted()) return 1;
    }

    if (!strcmp(mode_arg, "verify") || !strcmp(mode_arg, "all")) {
        uint64_t ref_single, got_single, ref_loop, got_loop;

        init_chain(code_arena + 0x80000, code_arena + 0x90000);
        ref_single = bench_single_calls("verify: rosetta-native", code_arena + 0x80000, 0, 200, NULL);
        ref_loop = bench_loop_case("verify: rosetta-loop", code_arena + 0x80000, 0, 200);

        init_chain(code_arena + 0xa0000, code_arena + 0xb0000);
        got_single = bench_single_calls("verify: interp-nested", code_arena + 0xa0000, 1, 200, NULL);
        got_loop = bench_loop_case("verify: interp-loop", code_arena + 0xa0000, 2, 200);

        if (ref_single != got_single || ref_loop != got_loop) {
            printf("FAIL: checksum mismatch! single %016llx vs %016llx, loop %016llx vs %016llx\n",
                   (unsigned long long)ref_single, (unsigned long long)got_single,
                   (unsigned long long)ref_loop, (unsigned long long)got_loop);
            return 1;
        }
        printf("VERIFY OK: bit-identical checksums (%016llx / %016llx), all bodies re-encrypted\n",
               (unsigned long long)got_single, (unsigned long long)got_loop);
    }
    return 0;
}
