/* diff_test.c: Phase 2B differential fuzzing, FH6 trampoline integration, and fault-safety suite
 * for fixes/engine/rosetta-interp/mgf-x64-interp.c under CrossOver Rosetta.
 *
 *   Suite 1: Single-instruction differential verification against native Rosetta across all
 *            Phase 2A instruction families (GPRs, RFLAGS 0x8d5, XMM0..15, memory, 8/16/32/64-bit,
 *            AH..BH vs REX SPL..R15B, SIB, RIP-relative, shifts, imul/div, cmov/setcc, SIMD).
 *   Suite 2: Realistic FH6 guarded-chain integration test with rotating entry/exit trampolines,
 *            direct native helper calls, indirect vtable calls, and a 2-trap guarded IAT tail-call.
 *   Suite 3: Risk-mitigation safety tests (PAGE_NOACCESS, div-by-zero, misaligned movaps,
 *            unsupported opcode bailout, TF/Dr7/XSTATE gate, stack guard-page protection).
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include <windows.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "../../../fixes/engine/rosetta-interp/mgf-x64-interp.h"

#define ARITH_MASK 0x000008d5u

static uint64_t rng_state = 0x243f6a8885a308d3ull;

static uint64_t rng_next(void) {
    uint64_t x = rng_state;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    rng_state = x;
    return x;
}

static int win_query_page(uintptr_t page_addr, uint8_t *can_read, uint8_t *can_write,
                          uint8_t *can_exec, void *user) {
    MEMORY_BASIC_INFORMATION mbi;
    (void)user;
    if (VirtualQuery((const void *)page_addr, &mbi, sizeof(mbi)) != sizeof(mbi))
        return 0;
    if (mbi.State != MEM_COMMIT || (mbi.Protect & (PAGE_GUARD | PAGE_NOACCESS)))
        return 0;
    DWORD prot = mbi.Protect & 0xffu;
    *can_read = (prot == PAGE_READONLY || prot == PAGE_READWRITE || prot == PAGE_WRITECOPY ||
                 prot == PAGE_EXECUTE_READ || prot == PAGE_EXECUTE_READWRITE ||
                 prot == PAGE_EXECUTE_WRITECOPY) ? 1 : 0;
    *can_write = (prot == PAGE_READWRITE || prot == PAGE_WRITECOPY ||
                  prot == PAGE_EXECUTE_READWRITE || prot == PAGE_EXECUTE_WRITECOPY) ? 1 : 0;
    *can_exec = (prot == PAGE_EXECUTE || prot == PAGE_EXECUTE_READ ||
                 prot == PAGE_EXECUTE_READWRITE || prot == PAGE_EXECUTE_WRITECOPY) ? 1 : 0;
    return *can_read;
}

static int win_query_region(uintptr_t addr, uintptr_t *out_lo, uintptr_t *out_hi,
                            uint8_t *can_read, uint8_t *can_write, uint8_t *can_exec,
                            uint8_t *is_image, void *user) {
    MEMORY_BASIC_INFORMATION mbi;
    (void)user;
    if (VirtualQuery((const void *)addr, &mbi, sizeof(mbi)) != sizeof(mbi))
        return 0;
    if (mbi.State != MEM_COMMIT || (mbi.Protect & (PAGE_GUARD | PAGE_NOACCESS)))
        return 0;
    DWORD prot = mbi.Protect & 0xffu;
    *out_lo = (uintptr_t)mbi.BaseAddress;
    *out_hi = *out_lo + mbi.RegionSize;
    *can_read = (prot == PAGE_READONLY || prot == PAGE_READWRITE || prot == PAGE_WRITECOPY ||
                 prot == PAGE_EXECUTE_READ || prot == PAGE_EXECUTE_READWRITE ||
                 prot == PAGE_EXECUTE_WRITECOPY) ? 1 : 0;
    *can_write = (prot == PAGE_READWRITE || prot == PAGE_WRITECOPY ||
                  prot == PAGE_EXECUTE_READWRITE || prot == PAGE_EXECUTE_WRITECOPY) ? 1 : 0;
    *can_exec = (prot == PAGE_EXECUTE || prot == PAGE_EXECUTE_READ ||
                 prot == PAGE_EXECUTE_READWRITE || prot == PAGE_EXECUTE_WRITECOPY) ? 1 : 0;
    *is_image = (mbi.Type == MEM_IMAGE) ? 1 : 0;
    return *can_read;
}

static void get_teb_stack_bounds(uintptr_t *limit, uintptr_t *base) {
    NT_TIB *tib = (NT_TIB *)NtCurrentTeb();
    *limit = (uintptr_t)tib->StackLimit;
    *base = (uintptr_t)tib->StackBase;
}

static void init_random_ctx(CONTEXT *ctx, uint8_t *scratch_mem, uint8_t *stack_top) {
    memset(ctx, 0, sizeof(*ctx));
    ctx->ContextFlags = CONTEXT_CONTROL | CONTEXT_INTEGER | CONTEXT_SEGMENTS |
                        CONTEXT_FLOATING_POINT | CONTEXT_DEBUG_REGISTERS;
    uint64_t *gprs = &ctx->Rax;
    for (int i = 0; i < 16; i++) gprs[i] = rng_next();
    ctx->Rsp = (uint64_t)(uintptr_t)stack_top;
    ctx->Rbx = (uint64_t)(uintptr_t)(scratch_mem + 64); /* aligned base for memory operands */
    ctx->Rbp = (uint64_t)(uintptr_t)(scratch_mem + 128);
    ctx->Rsi = (uint64_t)(uintptr_t)(scratch_mem + 192);
    ctx->Rdi = 2; /* small index for SIB scaling tests */
    ctx->EFlags = 0x202u | ((uint32_t)rng_next() & ARITH_MASK);
    for (int i = 0; i < 16; i++) {
        ctx->FltSave.XmmRegisters[i].Low = rng_next();
        ctx->FltSave.XmmRegisters[i].High = (int64_t)rng_next();
    }
}

/* --- Suite 1: single-instruction differential verification against native Rosetta --- */

static int diff_one_insn(const char *name, const uint8_t *insn, size_t insn_len,
                         uint8_t *exec_slot, struct mgf_mem_guard *guard, int legacy_d5,
                         int iter, int mask_flags) {
    __attribute__((aligned(4096))) uint8_t mem_native[512];
    __attribute__((aligned(4096))) uint8_t mem_interp[512];
    __attribute__((aligned(4096))) uint8_t stack_native[2048];
    __attribute__((aligned(4096))) uint8_t stack_interp[2048];
    CONTEXT ctx_native, ctx_interp;

    for (size_t i = 0; i < sizeof(mem_native); i++) mem_native[i] = (uint8_t)rng_next();
    memcpy(mem_interp, mem_native, sizeof(mem_native));
    memset(stack_native, 0xaa, sizeof(stack_native));
    memset(stack_interp, 0xaa, sizeof(stack_interp));

    init_random_ctx(&ctx_native, mem_native, stack_native + 1536);
    memcpy(&ctx_interp, &ctx_native, sizeof(ctx_native));
    ctx_interp.Rsp = (uint64_t)(uintptr_t)(stack_interp + 1536);
    ctx_interp.Rbx = (uint64_t)(uintptr_t)(mem_interp + 64);
    ctx_interp.Rbp = (uint64_t)(uintptr_t)(mem_interp + 128);
    ctx_interp.Rsi = (uint64_t)(uintptr_t)(mem_interp + 192);

    /* Ensure non-zero small divisors for div/idiv tests (when mask_flags == 2). */
    if (mask_flags == 2) {
        uint64_t d = (rng_next() % 17u) + 3u;
        uint64_t q = (rng_next() % 50u) + 1u;
        uint64_t r = rng_next() % d;
        ctx_native.Rcx = ctx_interp.Rcx = d;
        ctx_native.Rdx = ctx_interp.Rdx = 0;
        ctx_native.Rax = ctx_interp.Rax = q * d + r;
    }

    memcpy(exec_slot, insn, insn_len);
    exec_slot[insn_len] = 0xc3; /* ret back to native callout stub */
    FlushInstructionCache(GetCurrentProcess(), exec_slot, insn_len + 1);

    /* 1. Native Rosetta execution. */
    mgf_x64_native_callout(&ctx_native, (uintptr_t)exec_slot);

    /* 2. Interpreter execution. */
    ctx_interp.Rip = (uint64_t)(uintptr_t)exec_slot;
    uintptr_t target = 0;
    uint32_t reason = 0;
    int step_rc = mgf_x64_interp_step(&ctx_interp, guard, legacy_d5, &target, &reason);
    if (step_rc != MGF_STEP_OK) {
        printf("FAIL [Suite 1] %s iter=%d: interp_step returned %d (reason=%u)\n",
               name, iter, step_rc, reason);
        return 0;
    }
    if (ctx_interp.Rip != (uint64_t)(uintptr_t)(exec_slot + insn_len)) {
        printf("FAIL [Suite 1] %s iter=%d: RIP mismatch got=0x%llx exp=0x%llx\n",
               name, iter, (unsigned long long)ctx_interp.Rip,
               (unsigned long long)(uintptr_t)(exec_slot + insn_len));
        return 0;
    }

    /* Compare all 16 GPRs (normalizing the intentionally distinct base pointers for mem/stack). */
    const uint64_t *gn = &ctx_native.Rax;
    const uint64_t *gi = &ctx_interp.Rax;
    int64_t mem_delta = (int64_t)(uintptr_t)mem_interp - (int64_t)(uintptr_t)mem_native;
    int64_t stk_delta = (int64_t)(uintptr_t)stack_interp - (int64_t)(uintptr_t)stack_native;

    for (int r = 0; r < 16; r++) {
        uint64_t vn = gn[r], vi = gi[r];
        if (r == 4) {
            if ((int64_t)(vi - vn) != stk_delta) {
                printf("FAIL [Suite 1] %s iter=%d: RSP delta mismatch\n", name, iter);
                return 0;
            }
            continue;
        }
        if ((r == 3 || r == 5 || r == 6) && (int64_t)(vi - vn) == mem_delta)
            continue;
        if (vn != vi) {
            /* Allow lea targeting mem_native vs mem_interp to differ by exact mem_delta. */
            if ((int64_t)(vi - vn) == mem_delta) continue;
            printf("FAIL [Suite 1] %s iter=%d: GPR[%d] native=0x%016llx interp=0x%016llx\n",
                   name, iter, r, (unsigned long long)vn, (unsigned long long)vi);
            return 0;
        }
    }

    if (mask_flags == 0) {
        uint32_t fn = ctx_native.EFlags & ARITH_MASK;
        uint32_t fi = ctx_interp.EFlags & ARITH_MASK;
        if (fn != fi) {
            printf("FAIL [Suite 1] %s iter=%d: EFlags native=0x%03x interp=0x%03x\n",
                   name, iter, fn, fi);
            return 0;
        }
    }

    if (memcmp(ctx_native.FltSave.XmmRegisters, ctx_interp.FltSave.XmmRegisters,
               sizeof(ctx_native.FltSave.XmmRegisters)) != 0) {
        printf("FAIL [Suite 1] %s iter=%d: XMM mismatch\n", name, iter);
        return 0;
    }

    if (memcmp(mem_native, mem_interp, sizeof(mem_native)) != 0) {
        printf("FAIL [Suite 1] %s iter=%d: scratch memory mismatch\n", name, iter);
        return 0;
    }

    /* Compare stack memory at and above the guest stack pointer (below rsp is callout scratch). */
    size_t sp_off = (size_t)((uintptr_t)ctx_interp.Rsp - (uintptr_t)stack_interp);
    if (sp_off < sizeof(stack_native) &&
        memcmp(stack_native + sp_off, stack_interp + sp_off, sizeof(stack_native) - sp_off) != 0) {
        printf("FAIL [Suite 1] %s iter=%d: stack memory mismatch\n", name, iter);
        return 0;
    }
    return 1;
}

struct insn_case {
    const char *name;
    uint8_t     bytes[16];
    size_t      len;
    int         mask_flags; /* 0 = exact flags, 2 = div setup (exact flags still compared? use 1 for undef) */
};

static int run_suite_1(void) {
    uint8_t *exec_slot = VirtualAlloc(NULL, 4096, MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE);
    if (!exec_slot) return 0;

    struct mgf_mem_guard guard;
    memset(&guard, 0, sizeof(guard));
    get_teb_stack_bounds(&guard.stack_limit, &guard.stack_base);
    guard.query_page = win_query_page;
    guard.query_region = win_query_region;
    int legacy_d5 = mgf_x64_legacy_d5_available();

    /* Fixed table placed at exec_slot + 0x100 for RIP-relative load tests. */
    uint64_t rip_const = 0x1122334455667788ull;
    memcpy(exec_slot + 0x100, &rip_const, 8);

    static const struct insn_case cases[] = {
        /* 8/16/32/64-bit ALU reg-reg, mem, imm, AH..BH vs REX SPL..R15B */
        { "addq r8, r9",          { 0x4d, 0x01, 0xc8 }, 3, 0 },
        { "addl eax, ecx",        { 0x01, 0xc8 }, 2, 0 },
        { "addw ax, cx",          { 0x66, 0x01, 0xc8 }, 3, 0 },
        { "addb ah, ch (no REX)", { 0x00, 0xec }, 2, 0 },
        { "addb dil, sil (REX)",  { 0x40, 0x00, 0xf7 }, 3, 0 },
        { "addb bpl, dil (REX)",  { 0x40, 0x00, 0xfd }, 3, 0 },
        { "subq r10, [rbx+8]",    { 0x4c, 0x2b, 0x53, 0x08 }, 4, 0 },
        { "xorl [rbx+rdi*4+4], edx", { 0x31, 0x54, 0xbb, 0x04 }, 4, 0 },
        { "orq rax, imm32",       { 0x48, 0x0d, 0x78, 0x56, 0x34, 0x82 }, 6, 0 },
        { "andb al, 0x5a",        { 0x24, 0x5a }, 2, 0 },
        { "adcq r11, r12",        { 0x4d, 0x11, 0xe3 }, 3, 0 },
        { "sbbq r13, r14",        { 0x4d, 0x19, 0xf5 }, 3, 0 },
        { "cmpq rcx, imm8(-1)",   { 0x48, 0x83, 0xf9, 0xff }, 4, 0 },
        { "cmpb [rbx], 0x42",     { 0x80, 0x3b, 0x42 }, 3, 0 },
        { "subb [rbx+1], 0x13",   { 0x80, 0x6b, 0x01, 0x13 }, 4, 0 },
        { "testq r8, r9",         { 0x4d, 0x85, 0xc8 }, 3, 0 },
        { "testb r12b, 0x81",     { 0x41, 0xf6, 0xc4, 0x81 }, 4, 0 },
        { "testl eax, imm32",     { 0xa9, 0x0f, 0xf0, 0x0f, 0x00 }, 5, 0 },
        /* inc, dec (CF preserved!), not (no flags!), neg */
        { "incq rcx",             { 0x48, 0xff, 0xc1 }, 3, 0 },
        { "decl eax",             { 0xff, 0xc8 }, 2, 0 },
        { "incw r8w",             { 0x66, 0x41, 0xff, 0xc0 }, 4, 0 },
        { "decb [rbx+2]",         { 0xfe, 0x4b, 0x02 }, 3, 0 },
        { "notq rdx",             { 0x48, 0xf7, 0xd2 }, 3, 0 },
        { "notb cl",              { 0xf6, 0xd1 }, 2, 0 },
        { "negq r15",             { 0x49, 0xf7, 0xdf }, 3, 0 },
        { "negl r8d",             { 0x41, 0xf7, 0xd8 }, 3, 0 },
        /* shifts: imm8 (0, 1, 5, 31, 63), by-1, by-CL across 8/32/64-bit */
        { "shlq rax, 1",          { 0x48, 0xd1, 0xe0 }, 3, 0 },
        { "shrq rax, 5",          { 0x48, 0xc1, 0xe8, 0x05 }, 4, 0 },
        { "sarq r10, 63",         { 0x49, 0xc1, 0xfa, 0x3f }, 4, 0 },
        { "shll edx, cl",         { 0xd3, 0xe2 }, 2, 0 },
        { "shrb [rbx+3], 3",      { 0xc0, 0x6b, 0x03, 0x03 }, 4, 0 },
        { "shlb al, 0",           { 0xc0, 0xe0, 0x00 }, 3, 0 },
        /* imul, mul, div, idiv */
        { "imulq r8, r9",         { 0x4d, 0x0f, 0xaf, 0xc1 }, 4, 0 },
        { "imull eax, ecx, -7",   { 0x6b, 0xc1, 0xf9 }, 3, 0 },
        { "imulq r10, [rbx], imm32", { 0x4c, 0x69, 0x13, 0xdc, 0x05, 0x00, 0x00 }, 7, 0 },
        { "mulq rcx",             { 0x48, 0xf7, 0xe1 }, 3, 0 },
        { "divl ecx",             { 0xf7, 0xf1 }, 2, 2 },
        { "divq rcx",             { 0x48, 0xf7, 0xf1 }, 3, 2 },
        { "idivl ecx",            { 0xf7, 0xf9 }, 2, 2 },
        /* data movement, movzx, movsx, movsxd, lea, bswap, cdq/cqo, bt */
        { "movq r11, [rbx+16]",   { 0x4c, 0x8b, 0x5b, 0x10 }, 4, 0 },
        { "movl eax, [rbx+4]",    { 0x8b, 0x43, 0x04 }, 3, 0 },
        { "movzbl r9d, [rbx+5]",  { 0x44, 0x0f, 0xb6, 0x4b, 0x05 }, 5, 0 },
        { "movzwl edx, [rbx+6]",  { 0x0f, 0xb7, 0x53, 0x06 }, 4, 0 },
        { "movslq r12, [rbx+8]",  { 0x4c, 0x63, 0x63, 0x08 }, 4, 0 },
        { "movsbq rax, cl",       { 0x48, 0x0f, 0xbe, 0xc1 }, 4, 0 },
        { "movabsq r14, imm64",   { 0x49, 0xbe, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88 }, 10, 0 },
        { "movq [rbx+24], imm32", { 0x48, 0xc7, 0x43, 0x18, 0xfe, 0xff, 0xff, 0x7f }, 8, 0 },
        { "leaq rax, [rbx+rdi*8+0x10]", { 0x48, 0x8d, 0x44, 0xfb, 0x10 }, 5, 0 },
        { "leal r8d, [rcx+rdx*2-4]",    { 0x44, 0x8d, 0x44, 0x51, 0xfc }, 5, 0 },
        { "movq rax, [rip+0xf9]", { 0x48, 0x8b, 0x05, 0xf9, 0x00, 0x00, 0x00 }, 7, 0 },
        { "bswapq r13",           { 0x49, 0x0f, 0xcd }, 3, 0 },
        { "cdqe",                 { 0x48, 0x98 }, 2, 0 },
        { "cqo",                  { 0x48, 0x99 }, 2, 0 },
        { "btl eax, ecx",         { 0x0f, 0xa3, 0xc8 }, 3, 0 },
        { "btq r8, 17",           { 0x49, 0x0f, 0xba, 0xe0, 0x11 }, 5, 0 },
        /* cmovcc (verify 32-bit zero-ext even when false!) and setcc */
        { "cmovnel eax, ecx",     { 0x0f, 0x45, 0xc1 }, 3, 0 },
        { "cmovaq r9, [rbx+8]",   { 0x4c, 0x0f, 0x47, 0x4b, 0x08 }, 5, 0 },
        { "cmovbl r10d, r11d",    { 0x45, 0x0f, 0x42, 0xd3 }, 4, 0 },
        { "cmovel edx, [rbx+4]",  { 0x0f, 0x44, 0x53, 0x04 }, 4, 0 },
        { "sete [rbx+7]",         { 0x0f, 0x94, 0x43, 0x07 }, 4, 0 },
        { "setne r12b",           { 0x41, 0x0f, 0x95, 0xc4 }, 4, 0 },
        /* 128-bit XMM Phase 2A subset */
        { "movups xmm0, [rbx+3]", { 0x0f, 0x10, 0x43, 0x03 }, 4, 0 },
        { "movups [rbx+5], xmm1", { 0x0f, 0x11, 0x4b, 0x05 }, 4, 0 },
        { "movaps xmm2, [rbx]",   { 0x0f, 0x28, 0x13 }, 3, 0 },
        { "movaps [rbx+16], xmm3",{ 0x0f, 0x29, 0x5b, 0x10 }, 4, 0 },
        { "movdqa xmm8, [rbp]",   { 0x66, 0x44, 0x0f, 0x6f, 0x45, 0x00 }, 6, 0 },
        { "movdqu [rbp+3], xmm9", { 0xf3, 0x44, 0x0f, 0x7f, 0x4d, 0x03 }, 6, 0 },
        { "xorps xmm4, xmm4",     { 0x0f, 0x57, 0xe4 }, 3, 0 },
        { "xorps xmm5, [rbx]",    { 0x0f, 0x57, 0x2b }, 3, 0 },
        { "pxor xmm10, xmm11",    { 0x66, 0x45, 0x0f, 0xef, 0xd3 }, 5, 0 },
        { "movq xmm6, r10",       { 0x66, 0x49, 0x0f, 0x6e, 0xf2 }, 5, 0 },
        { "movq r11, xmm7",       { 0x66, 0x49, 0x0f, 0x7e, 0xfb }, 5, 0 },
        /* multi-byte nop */
        { "nopl 0(%rax)",         { 0x0f, 0x1f, 0x40, 0x00 }, 4, 0 },
        /* xchg & atomic LOCK operations */
        { "xchg rdx, rcx",        { 0x48, 0x87, 0xca }, 3, 0 },
        { "xchg eax, r8d",        { 0x41, 0x90 }, 2, 0 },
        { "xchg rax, r9",         { 0x49, 0x91 }, 2, 0 },
        { "xchg [rbx], rdx",      { 0x48, 0x87, 0x13 }, 3, 0 },
        { "xchg [rbx], ecx",      { 0x87, 0x0b }, 2, 0 },
        { "xchg [rbx], dl",       { 0x86, 0x13 }, 2, 0 },
        { "xadd rcx, rdx",        { 0x48, 0x0f, 0xc1, 0xd1 }, 4, 0 },
        { "lock xadd [rbx], edx", { 0xf0, 0x0f, 0xc1, 0x13 }, 4, 0 },
        { "lock xadd [rbx], rdx", { 0xf0, 0x48, 0x0f, 0xc1, 0x13 }, 5, 0 },
        { "lock xadd [rbx], cl",  { 0xf0, 0x0f, 0xc0, 0x0b }, 4, 0 },
        { "cmpxchg rcx, rdx",     { 0x48, 0x0f, 0xb1, 0xd1 }, 4, 0 },
        { "lock cmpxchg [rbx], edx", { 0xf0, 0x0f, 0xb1, 0x13 }, 4, 0 },
        { "lock cmpxchg [rbx], rdx", { 0xf0, 0x48, 0x0f, 0xb1, 0x13 }, 5, 0 },
        { "lock cmpxchg [rbx], cl",  { 0xf0, 0x0f, 0xb0, 0x0b }, 4, 0 },
        { "lock incl [rbx]",      { 0xf0, 0xff, 0x03 }, 3, 0 },
        { "lock decl [rbx]",      { 0xf0, 0xff, 0x0b }, 3, 0 },
        { "lock incq [rbx]",      { 0xf0, 0x48, 0xff, 0x03 }, 4, 0 },
        { "lock addl [rbx], edx", { 0xf0, 0x01, 0x13 }, 3, 0 },
        { "lock subq [rbx], rdx", { 0xf0, 0x48, 0x29, 0x13 }, 4, 0 },
        { "lock orl [rbx], 7",    { 0xf0, 0x83, 0x0b, 0x07 }, 4, 0 },
        { "lock andb [rbx], 0x55",{ 0xf0, 0x80, 0x23, 0x55 }, 4, 0 },
        { "lock xorq [rbx], rcx", { 0xf0, 0x48, 0x31, 0x0b }, 4, 0 },
        /* read-only gs: TEB/TLS loads (MSVC operator new / GetCurrentThreadId / TLS) */
        { "mov rax, gs:[0x30]",   { 0x65, 0x48, 0x8b, 0x04, 0x25, 0x30, 0x00, 0x00, 0x00 }, 9, 0 },
        { "mov rdx, gs:[0x58]",   { 0x65, 0x48, 0x8b, 0x14, 0x25, 0x58, 0x00, 0x00, 0x00 }, 9, 0 },
        { "mov eax, gs:[0x48]",   { 0x65, 0x8b, 0x04, 0x25, 0x48, 0x00, 0x00, 0x00 }, 8, 0 },
        /* rotates (rol / ror — __security_check_cookie & hash loops) */
        { "rolq rcx, 0x10",       { 0x48, 0xc1, 0xc1, 0x10 }, 4, 0 },
        { "rorq rdx, cl",         { 0x48, 0xd3, 0xca }, 3, 0 },
        { "roll eax, 1",          { 0xd1, 0xc0 }, 2, 0 },
        { "rorb dl, 3",           { 0xc0, 0xca, 0x03 }, 3, 0 },
        /* pshufd (66 0f 70 /r ib) */
        { "pshufd xmm0, xmm1, 0x1b", { 0x66, 0x0f, 0x70, 0xc1, 0x1b }, 5, 0 },
        { "pshufd xmm1, xmm0, 0xe4", { 0x66, 0x0f, 0x70, 0xc8, 0xe4 }, 5, 0 },
        { "pshufd xmm9, [rbx], 0x4e",{ 0x66, 0x44, 0x0f, 0x70, 0x0b, 0x4e }, 6, 0 },
        /* scalar XMM moves: movss / movsd (upper bits zeroed on mem load, preserved on reg-reg) */
        { "movss xmm1, [rbx+4]",     { 0xf3, 0x0f, 0x10, 0x4b, 0x04 }, 5, 0 },
        { "movss xmm2, xmm1",        { 0xf3, 0x0f, 0x10, 0xd1 }, 4, 0 },
        { "movss [rbx+4], xmm3",     { 0xf3, 0x0f, 0x11, 0x5b, 0x04 }, 5, 0 },
        { "movss xmm8, xmm9",        { 0xf3, 0x45, 0x0f, 0x11, 0xc8 }, 5, 0 },
        { "movsd xmm1, [rbx+8]",     { 0xf2, 0x0f, 0x10, 0x4b, 0x08 }, 5, 0 },
        { "movsd xmm4, xmm5",        { 0xf2, 0x0f, 0x10, 0xe5 }, 4, 0 },
        { "movsd [rbx+8], xmm6",     { 0xf2, 0x0f, 0x11, 0x73, 0x08 }, 5, 0 },
        { "movsd xmm10, xmm11",      { 0xf2, 0x45, 0x0f, 0x11, 0xda }, 5, 0 },
    };

    int total_checks = 0;
    const int iters = 32;
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        for (int it = 0; it < iters; it++) {
            if (!diff_one_insn(cases[i].name, cases[i].bytes, cases[i].len,
                               exec_slot, &guard, legacy_d5, it, cases[i].mask_flags)) {
                VirtualFree(exec_slot, 0, MEM_RELEASE);
                return 0;
            }
            total_checks++;
        }
    }

    /* Verify pushq / popq stack behavior directly. */
    {
        __attribute__((aligned(32))) uint8_t stk[256];
        CONTEXT ctx;
        init_random_ctx(&ctx, stk, stk + 192);
        uint8_t push_r12[2] = { 0x41, 0x54 };
        uint8_t pop_r13[2]  = { 0x41, 0x5d };
        memcpy(exec_slot, push_r12, 2);
        memcpy(exec_slot + 2, pop_r13, 2);
        FlushInstructionCache(GetCurrentProcess(), exec_slot, 4);
        ctx.Rip = (uint64_t)(uintptr_t)exec_slot;
        uint64_t orig_r12 = ctx.R12, orig_rsp = ctx.Rsp;
        if (mgf_x64_interp_step(&ctx, &guard, legacy_d5, NULL, NULL) != MGF_STEP_OK ||
            ctx.Rsp != orig_rsp - 8 || *(uint64_t *)(uintptr_t)ctx.Rsp != orig_r12) {
            printf("FAIL [Suite 1] push r12\n");
            VirtualFree(exec_slot, 0, MEM_RELEASE);
            return 0;
        }
        if (mgf_x64_interp_step(&ctx, &guard, legacy_d5, NULL, NULL) != MGF_STEP_OK ||
            ctx.Rsp != orig_rsp || ctx.R13 != orig_r12) {
            printf("FAIL [Suite 1] pop r13\n");
            VirtualFree(exec_slot, 0, MEM_RELEASE);
            return 0;
        }
        total_checks += 2;
    }

    /* Verify all 16 jcc rel8 conditions (taken + not-taken). */
    for (uint8_t cc = 0; cc < 16; cc++) {
        for (int it = 0; it < 16; it++) {
            CONTEXT ctx;
            __attribute__((aligned(32))) uint8_t stk[2048];
            init_random_ctx(&ctx, stk, stk + 1536);
            exec_slot[0] = (uint8_t)(0x70u + cc);
            exec_slot[1] = 0x10;
            ctx.Rip = (uint64_t)(uintptr_t)exec_slot;
            /* Reference via real conditional setcc on host. */
            uint8_t set_insn[3] = { 0x0f, (uint8_t)(0x90u + cc), 0xc0 }; /* setcc al */
            CONTEXT ref = ctx;
            memcpy(exec_slot + 64, set_insn, 3);
            exec_slot[67] = 0xc3;
            FlushInstructionCache(GetCurrentProcess(), exec_slot + 64, 4);
            mgf_x64_native_callout(&ref, (uintptr_t)(exec_slot + 64));
            int expect_taken = (ref.Rax & 1u) != 0;

            if (mgf_x64_interp_step(&ctx, &guard, legacy_d5, NULL, NULL) != MGF_STEP_OK) {
                printf("FAIL [Suite 1] jcc 0x%02x failed\n", 0x70 + cc);
                VirtualFree(exec_slot, 0, MEM_RELEASE);
                return 0;
            }
            uint64_t expect_rip = (uint64_t)(uintptr_t)(exec_slot + (expect_taken ? 0x12 : 2));
            if (ctx.Rip != expect_rip) {
                printf("FAIL [Suite 1] jcc 0x%02x eflags=0x%03x got_taken=%d exp=%d\n",
                       0x70 + cc, (unsigned)(ctx.EFlags & ARITH_MASK),
                       ctx.Rip != (uint64_t)(uintptr_t)(exec_slot + 2), expect_taken);
                VirtualFree(exec_slot, 0, MEM_RELEASE);
                return 0;
            }
            total_checks++;
        }
    }

    VirtualFree(exec_slot, 0, MEM_RELEASE);
    printf("PASS [Suite 1]: %d randomized differential checks bit-identical to Rosetta\n", total_checks);
    return 1;
}

/* --- Suite 2: realistic FH6 guarded chain with rotating trampolines, native call-outs & IAT tail-call --- */

struct vtable_obj {
    uint64_t (**vtable)(struct vtable_obj *self, uint64_t x, uint64_t y, uint64_t z, uint64_t w, uint64_t fifth);
    uint64_t salt;
};

static __attribute__((noinline)) uint64_t native_vtable_method(struct vtable_obj *self, uint64_t x,
                                                               uint64_t y, uint64_t z,
                                                               uint64_t w, uint64_t fifth) {
    /* 6 arguments forces Win64 5th/6th stack arguments to prove call-out preserves stack layout! */
    return (x * 31u) ^ (y + self->salt) ^ (z << 3) ^ (w >> 1) ^ (fifth * 131u);
}

static __attribute__((noinline)) uint64_t native_helper(uint64_t a, uint64_t b, uint64_t c) {
    uint64_t acc = a ^ 0x9e3779b97f4a7c15ull;
    for (int i = 0; i < 8; i++)
        acc = (acc * 1664525u + b + (uint64_t)i) ^ (c >> (i & 7));
    return acc;
}

static __attribute__((noinline)) uint64_t native_tail_iat(uint64_t x) {
    return (x ^ 0x55aa55aa55aa55aaull) + 0x13579bdfu;
}

static uint64_t (*iat_tail_ptr)(uint64_t) = native_tail_iat;

/* Guarded functions modeled on FH6: rotating 5-byte entry trampolines, 1-byte exit ret trampolines,
 * direct native call-outs, indirect 6-arg vtable calls, XMM 16-byte copies, and a 2-trap IAT tail-call. */
struct fh6_guarded {
    uint8_t *entry;
    uint8_t *exit_ud;
    uint8_t *tail_ret_ud; /* non-NULL for 2-trap guarded IAT tail-call (0x1415d38cd / ce model) */
    uint8_t  displaced[8];
    uint32_t displaced_len;
    size_t   body_len;
    uint32_t key;
    int      encrypted;
};

static struct fh6_guarded fh6_funcs[4];
static int num_fh6_funcs;
static uint8_t *tramp_ring;
static uint32_t tramp_cursor;
static uint64_t tail_saved_ret;
static uint8_t *iat_thunk_stub;
static volatile LONG64 s2_veh_entries, s2_veh_exits, s2_veh_tails;
static int s2_use_interp;
static struct mgf_interp_stats s2_last_stats;

/* Deterministic Murmur3-style avalanche byte stream used to XOR-encrypt/decrypt guarded bodies
 * in place; rotating key on every exit forces fresh ciphertext bytes each call as FH6 does. */
static uint8_t s2_keystream(uint32_t key_seed, size_t byte_offset) {
    uint32_t mixed = key_seed ^ (uint32_t)(byte_offset * 0x9e3779b1u + 0x85ebca6bu);
    mixed ^= mixed >> 13;
    mixed *= 0xc2b2ae35u;
    return (uint8_t)(mixed ^ (mixed >> 16));
}

static void s2_crypt(struct fh6_guarded *func, uint32_t key_seed) {
    for (size_t i = 0; i < func->body_len; i++)
        func->entry[func->displaced_len + i] ^= s2_keystream(key_seed, i);
}

static uint8_t *alloc_tramp_slot(void) {
    uint32_t idx = (tramp_cursor++) & 127u; /* 128 rotating 32-byte slots on one 4 KB page */
    return tramp_ring + idx * 32u;
}

static LONG CALLBACK fh6_model_veh(EXCEPTION_POINTERS *exc) {
    if (exc->ExceptionRecord->ExceptionCode != EXCEPTION_ILLEGAL_INSTRUCTION)
        return EXCEPTION_CONTINUE_SEARCH;
    uint8_t *ip = (uint8_t *)(uintptr_t)exc->ContextRecord->Rip;

    for (int i = 0; i < num_fh6_funcs; i++) {
        struct fh6_guarded *f = &fh6_funcs[i];
        if (ip == f->entry) {
            if (f->encrypted) {
                s2_crypt(f, f->key);
                f->encrypted = 0;
            }
            /* Rotating entry trampoline: [displaced 1st insn][jmp rel32 -> entry + displaced_len] */
            uint8_t *slot = alloc_tramp_slot();
            memcpy(slot, f->displaced, f->displaced_len);
            slot[f->displaced_len] = 0xe9;
            int32_t rel = (int32_t)((intptr_t)(f->entry + f->displaced_len) -
                                    (intptr_t)(slot + f->displaced_len + 5));
            memcpy(slot + f->displaced_len + 1, &rel, 4);
            exc->ContextRecord->Rip = (uint64_t)(uintptr_t)slot;
            InterlockedIncrement64(&s2_veh_entries);
            return EXCEPTION_CONTINUE_EXECUTION;
        }
        if (ip == f->exit_ud) {
            if (f->tail_ret_ud) {
                /* 1st trap of 2-trap guarded IAT tail-call: redirect return to tail_ret_ud, jump to IAT thunk. */
                tail_saved_ret = *(uint64_t *)(uintptr_t)exc->ContextRecord->Rsp;
                *(uint64_t *)(uintptr_t)exc->ContextRecord->Rsp = (uint64_t)(uintptr_t)f->tail_ret_ud;
                exc->ContextRecord->Rip = (uint64_t)(uintptr_t)iat_thunk_stub;
                InterlockedIncrement64(&s2_veh_tails);
                return EXCEPTION_CONTINUE_EXECUTION;
            }
            if (!f->encrypted) {
                f->key = f->key * 1664525u + 1013904223u;
                s2_crypt(f, f->key);
                f->encrypted = 1;
            }
            /* Rotating exit trampoline: single ret (0xc3). */
            uint8_t *slot = alloc_tramp_slot();
            slot[0] = 0xc3;
            exc->ContextRecord->Rip = (uint64_t)(uintptr_t)slot;
            InterlockedIncrement64(&s2_veh_exits);
            return EXCEPTION_CONTINUE_EXECUTION;
        }
        if (f->tail_ret_ud && ip == f->tail_ret_ud) {
            /* 2nd trap of guarded IAT tail-call: re-encrypt and resume at original caller return address. */
            if (!f->encrypted) {
                f->key = f->key * 1664525u + 1013904223u;
                s2_crypt(f, f->key);
                f->encrypted = 1;
            }
            exc->ContextRecord->Rip = tail_saved_ret;
            InterlockedIncrement64(&s2_veh_exits);
            return EXCEPTION_CONTINUE_EXECUTION;
        }
    }
    return EXCEPTION_CONTINUE_SEARCH;
}

static int s2_dispatch_cb(EXCEPTION_RECORD *rec, CONTEXT *ctx, void *user) {
    EXCEPTION_POINTERS ep = { rec, ctx };
    (void)user;
    return fh6_model_veh(&ep) == EXCEPTION_CONTINUE_EXECUTION ? 1 : 0;
}

static LONG CALLBACK s2_outer_veh(EXCEPTION_POINTERS *exc) {
    uint64_t fault_rip = exc->ContextRecord->Rip;
    LONG rc = fh6_model_veh(exc);
    if (rc != EXCEPTION_CONTINUE_EXECUTION || !s2_use_interp)
        return rc;

    struct mgf_interp_callbacks cb;
    memset(&cb, 0, sizeof(cb));
    cb.dispatch_veh = s2_dispatch_cb;
    cb.query_page = win_query_page;
    cb.query_region = win_query_region;
    get_teb_stack_bounds(&cb.stack_limit, &cb.stack_base);

    mgf_x64_interp_run(exc->ContextRecord, (uintptr_t)fault_rip, 0, 0, &cb, NULL, &s2_last_stats);
    return EXCEPTION_CONTINUE_EXECUTION;
}

/* Emit a realistic guarded function body (calling callee + native_helper + vtable_method + XMM copy). */
static void build_s2_leaf(struct fh6_guarded *f, uint8_t *at, uint32_t seed) {
    /* Leaf: mov [rsp+8], rbx (displaced 5B); push rbx; sub rsp, 0x30;
     *       mov rbx, rcx; mov rdx, rcx; mov r8, rcx; mov rax, &native_helper; call rax;
     *       xorps xmm0, xmm0; movups [rsp+0x20], xmm0; movdqu xmm1, [rsp+0x20]; movq rdx, xmm1;
     *       add rax, rbx; xor rax, rdx; add rsp, 0x30; pop rbx; [0x16 exit] */
    uint8_t *p = at;
    uint8_t displaced[5] = { 0x48, 0x89, 0x5c, 0x24, 0x08 };
    memcpy(f->displaced, displaced, 5);
    f->displaced_len = 5;
    *p++ = 0x0e; *p++ = 0x42; *p++ = 0x90; *p++ = 0x17; *p++ = 0x2c; /* 5-byte entry marker */
    uint8_t *body = p;

    *p++ = 0x53;                                     /* push rbx */
    *p++ = 0x48; *p++ = 0x83; *p++ = 0xec; *p++ = 0x30; /* sub rsp, 0x30 (aligned: 8+8+48=64) */
    *p++ = 0x48; *p++ = 0x89; *p++ = 0xcb;           /* mov rbx, rcx */
    *p++ = 0x48; *p++ = 0x89; *p++ = 0xca;           /* mov rdx, rcx */
    *p++ = 0x49; *p++ = 0x89; *p++ = 0xc8;           /* mov r8, rcx */
    uint64_t helper_addr = (uint64_t)(uintptr_t)native_helper;
    *p++ = 0x48; *p++ = 0xb8; memcpy(p, &helper_addr, 8); p += 8; /* movabs rax, native_helper */
    *p++ = 0xff; *p++ = 0xd0;                        /* call rax (indirect native call-out!) */
    *p++ = 0x0f; *p++ = 0x57; *p++ = 0xc0;           /* xorps xmm0, xmm0 */
    *p++ = 0x0f; *p++ = 0x11; *p++ = 0x44; *p++ = 0x24; *p++ = 0x20; /* movups [rsp+0x20], xmm0 */
    *p++ = 0xf3; *p++ = 0x0f; *p++ = 0x6f; *p++ = 0x4c; *p++ = 0x24; *p++ = 0x20; /* movdqu xmm1, [rsp+0x20] */
    *p++ = 0x66; *p++ = 0x48; *p++ = 0x0f; *p++ = 0x7e; *p++ = 0xca; /* movq rdx, xmm1 */
    *p++ = 0x48; *p++ = 0x01; *p++ = 0xd8;           /* add rax, rbx */
    *p++ = 0x48; *p++ = 0x31; *p++ = 0xd0;           /* xor rax, rdx */
    *p++ = 0x48; *p++ = 0x83; *p++ = 0xc4; *p++ = 0x30; /* add rsp, 0x30 */
    *p++ = 0x5b;                                     /* pop rbx */

    f->entry = at;
    f->body_len = (size_t)(p - body);
    f->exit_ud = p;
    f->tail_ret_ud = NULL;
    *p++ = 0x16;
    f->key = seed;
    s2_crypt(f, f->key);
    f->encrypted = 1;
}

static void build_s2_mid_tail(struct fh6_guarded *f, uint8_t *at, uint8_t *callee,
                              struct vtable_obj *obj, uint32_t seed) {
    /* Calls guarded callee, then calls 6-arg vtable method indirectly, then ends in 2-trap IAT tail-call! */
    uint8_t *p = at;
    uint8_t displaced[5] = { 0x48, 0x89, 0x5c, 0x24, 0x10 };
    memcpy(f->displaced, displaced, 5);
    f->displaced_len = 5;
    *p++ = 0xea; *p++ = 0x2b; *p++ = 0x06; *p++ = 0xc7; *p++ = 0x74;
    uint8_t *body = p;

    *p++ = 0x53;                                     /* push rbx */
    *p++ = 0x48; *p++ = 0x83; *p++ = 0xec; *p++ = 0x40; /* sub rsp, 0x40 (32B shadow + 2 stack args + align) */
    *p++ = 0x48; *p++ = 0x89; *p++ = 0xcb;           /* mov rbx, rcx */
    int32_t rel = (int32_t)((intptr_t)callee - (intptr_t)(p + 5));
    *p++ = 0xe8; memcpy(p, &rel, 4); p += 4;         /* call callee (nested guarded call!) */
    *p++ = 0x48; *p++ = 0x01; *p++ = 0xc3;           /* add rbx, rax */
    /* Prepare 6-arg vtable call: rcx=obj, rdx=rbx, r8=0x11, r9=0x22, [rsp+0x20]=0x33, [rsp+0x28]=0x44 */
    uint64_t obj_addr = (uint64_t)(uintptr_t)obj;
    *p++ = 0x48; *p++ = 0xb9; memcpy(p, &obj_addr, 8); p += 8; /* movabs rcx, obj */
    *p++ = 0x48; *p++ = 0x89; *p++ = 0xda;           /* mov rdx, rbx */
    *p++ = 0x41; *p++ = 0xb8; { uint32_t v = 0x11; memcpy(p, &v, 4); p += 4; } /* mov r8d, 0x11 */
    *p++ = 0x41; *p++ = 0xb9; { uint32_t v = 0x22; memcpy(p, &v, 4); p += 4; } /* mov r9d, 0x22 */
    *p++ = 0x48; *p++ = 0xc7; *p++ = 0x44; *p++ = 0x24; *p++ = 0x20; { uint32_t v = 0x33; memcpy(p, &v, 4); p += 4; }
    *p++ = 0x48; *p++ = 0xc7; *p++ = 0x44; *p++ = 0x24; *p++ = 0x28; { uint32_t v = 0x44; memcpy(p, &v, 4); p += 4; }
    *p++ = 0x48; *p++ = 0x8b; *p++ = 0x01;           /* mov rax, [rcx] (vtable ptr) */
    *p++ = 0xff; *p++ = 0x10;                        /* call [rax] (indirect memory vtable call!) */
    *p++ = 0x48; *p++ = 0x89; *p++ = 0xc1;           /* mov rcx, rax (arg1 for IAT tail-call) */
    *p++ = 0x48; *p++ = 0x83; *p++ = 0xc4; *p++ = 0x40; /* add rsp, 0x40 */
    *p++ = 0x5b;                                     /* pop rbx */

    f->entry = at;
    f->body_len = (size_t)(p - body);
    f->exit_ud = p;
    *p++ = 0x07;                                     /* 1st trap: guarded IAT tail-call */
    f->tail_ret_ud = p;
    *p++ = 0x17;                                     /* 2nd trap: re-encrypt and return to caller */
    f->key = seed;
    s2_crypt(f, f->key);
    f->encrypted = 1;
}

static int run_suite_2(void) {
    uint8_t *arena = VirtualAlloc(NULL, 1 << 18, MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE);
    if (!arena) return 0;

    tramp_ring = arena + 0x20000;
    iat_thunk_stub = arena + 0x30000;
    /* Emit IAT thunk: jmp qword ptr [rip + 0] followed by &native_tail_iat */
    iat_thunk_stub[0] = 0xff; iat_thunk_stub[1] = 0x25;
    memset(iat_thunk_stub + 2, 0, 4);
    memcpy(iat_thunk_stub + 6, &iat_tail_ptr, 8);

    uint64_t (*vtable_entries[1])(struct vtable_obj *, uint64_t, uint64_t, uint64_t, uint64_t, uint64_t) = {
        native_vtable_method
    };
    struct vtable_obj obj = { vtable_entries, 0xfeedfacecafebeefull };

    num_fh6_funcs = 2;
    build_s2_leaf(&fh6_funcs[1], arena + 0x10400, 0x22222222u);
    build_s2_mid_tail(&fh6_funcs[0], arena + 0x10000, arena + 0x10400, &obj, 0x11111111u);
    FlushInstructionCache(GetCurrentProcess(), arena, 1 << 18);

    PVOID veh = AddVectoredExceptionHandler(1, s2_outer_veh);
    uint64_t (*entry_fn)(uint64_t) = (uint64_t (*)(uint64_t))(uintptr_t)(arena + 0x10000);
    const int calls = 300;
    LARGE_INTEGER freq, t0, t1;
    QueryPerformanceFrequency(&freq);

    /* Run 1: Rosetta native baseline. */
    s2_use_interp = 0;
    s2_veh_entries = s2_veh_exits = s2_veh_tails = 0;
    uint64_t sum_native = 0;
    QueryPerformanceCounter(&t0);
    for (int i = 0; i < calls; i++) sum_native += entry_fn((uint64_t)(i + 1));
    QueryPerformanceCounter(&t1);
    double native_us = (double)(t1.QuadPart - t0.QuadPart) * 1e6 / (double)freq.QuadPart / calls;
    LONG64 n_ent = s2_veh_entries, n_ex = s2_veh_exits, n_tl = s2_veh_tails;

    /* Rebuild on fresh pages for interpreter so Rosetta never sees them. */
    build_s2_leaf(&fh6_funcs[1], arena + 0x14400, 0x22222222u);
    build_s2_mid_tail(&fh6_funcs[0], arena + 0x14000, arena + 0x14400, &obj, 0x11111111u);
    entry_fn = (uint64_t (*)(uint64_t))(uintptr_t)(arena + 0x14000);
    FlushInstructionCache(GetCurrentProcess(), arena + 0x14000, 0x4000);

    /* Run 2: Tier 2 interpreter with rotating trampolines + native call-outs + guarded IAT tail-call. */
    s2_use_interp = 1;
    s2_veh_entries = s2_veh_exits = s2_veh_tails = 0;
    uint64_t sum_interp = 0;
    int bailouts = 0;
    QueryPerformanceCounter(&t0);
    for (int i = 0; i < calls; i++) {
        sum_interp += entry_fn((uint64_t)(i + 1));
        if (s2_last_stats.reason != MGF_REASON_COMPLETE) bailouts++;
    }
    QueryPerformanceCounter(&t1);
    double interp_us = (double)(t1.QuadPart - t0.QuadPart) * 1e6 / (double)freq.QuadPart / calls;

    RemoveVectoredExceptionHandler(veh);

    int ok = 1;
    if (sum_native != sum_interp) {
        printf("FAIL [Suite 2]: checksum mismatch native=%016llx interp=%016llx\n",
               (unsigned long long)sum_native, (unsigned long long)sum_interp);
        ok = 0;
    }
    if (bailouts != 0) {
        printf("FAIL [Suite 2]: %d unexpected bailouts (last reason=%u rip=0x%llx)\n",
               bailouts, s2_last_stats.reason, (unsigned long long)s2_last_stats.bailout_rip);
        ok = 0;
    }
    if (s2_veh_entries != n_ent || s2_veh_exits != n_ex || s2_veh_tails != n_tl) {
        printf("FAIL [Suite 2]: VEH count mismatch ent=%lld/%lld ex=%lld/%lld tail=%lld/%lld\n",
               (long long)s2_veh_entries, (long long)n_ent,
               (long long)s2_veh_exits, (long long)n_ex,
               (long long)s2_veh_tails, (long long)n_tl);
        ok = 0;
    }
    if (!fh6_funcs[0].encrypted || !fh6_funcs[1].encrypted) {
        printf("FAIL [Suite 2]: body left plaintext!\n");
        ok = 0;
    }
    if (ok) {
        printf("PASS [Suite 2]: FH6 trampoline+callout+IAT-tail chain bit-identical (%016llx), "
               "0 bailouts, native=%.1f us vs interp=%.1f us (%.1fx), veh=%lld/%lld/%lld\n",
               (unsigned long long)sum_interp, native_us, interp_us, native_us / interp_us,
               (long long)s2_veh_entries, (long long)s2_veh_exits, (long long)s2_veh_tails);
    }

    /* Suite 2B: pure interpreter throughput benchmark (~600 instructions/call: ALU, mov, stack, branch). */
    if (ok) {
        uint8_t *loop_fn = arena + 0x18000;
        uint8_t *lp = loop_fn;
        /* Body: rcx = count (100), rdx = scratch_ptr; runs 6 insns * 100 iters = ~605 insns/call.
         *   xor eax, eax                 (31 c0)
         *   mov r8, rcx                  (49 89 c8)
         * loop:
         *   add rax, r8                  (4c 01 c0)
         *   xor rax, [rdx]               (48 33 02)
         *   add [rdx], r8                (4c 01 02)
         *   ror rax, 3                   (48 c1 c8 03)
         *   dec r8                       (49 ff c8)
         *   jnz loop (-18 = 0xee)        (75 ee)
         *   ret                          (c3) */
        *lp++ = 0x31; *lp++ = 0xc0;
        *lp++ = 0x49; *lp++ = 0x89; *lp++ = 0xc8;
        uint8_t *loop_head = lp;
        *lp++ = 0x4c; *lp++ = 0x01; *lp++ = 0xc0;
        *lp++ = 0x48; *lp++ = 0x33; *lp++ = 0x02;
        *lp++ = 0x4c; *lp++ = 0x01; *lp++ = 0x02;
        *lp++ = 0x48; *lp++ = 0xc1; *lp++ = 0xc8; *lp++ = 0x03;
        *lp++ = 0x49; *lp++ = 0xff; *lp++ = 0xc8;
        *lp++ = 0x75;
        { int8_t rel_loop = (int8_t)(loop_head - (lp + 1)); *lp++ = (uint8_t)rel_loop; }
        *lp++ = 0xc3;
        FlushInstructionCache(GetCurrentProcess(), loop_fn, 64);

        uint64_t (*native_loop)(uint64_t, uint64_t *) = (uint64_t (*)(uint64_t, uint64_t *))(uintptr_t)loop_fn;
        uint64_t native_mem = 0x123456789abcdef0ull;
        uint64_t expect_res = native_loop(100, &native_mem);

        struct mgf_mem_guard bguard;
        memset(&bguard, 0, sizeof(bguard));
        get_teb_stack_bounds(&bguard.stack_limit, &bguard.stack_base);
        bguard.query_page = win_query_page;
        bguard.query_region = win_query_region;
        int legacy_d5 = mgf_x64_legacy_d5_available();

        __attribute__((aligned(16))) uint8_t bstk[1024];
        const int bench_runs = 200;
        uint64_t total_steps = 0;
        uint64_t got_res = 0, got_mem = 0;
        QueryPerformanceCounter(&t0);
        for (int r = 0; r < bench_runs; r++) {
            uint64_t bmem = 0x123456789abcdef0ull;
            CONTEXT bctx;
            memset(&bctx, 0, sizeof(bctx));
            bctx.ContextFlags = CONTEXT_CONTROL | CONTEXT_INTEGER | CONTEXT_SEGMENTS |
                                CONTEXT_FLOATING_POINT | CONTEXT_DEBUG_REGISTERS;
            bctx.EFlags = 0x202;
            bctx.Rip = (uint64_t)(uintptr_t)loop_fn;
            bctx.Rsp = (uint64_t)(uintptr_t)(bstk + 512);
            *(uint64_t *)(uintptr_t)bctx.Rsp = 0xdeadbeef00000000ull;
            bctx.Rcx = 100;
            bctx.Rdx = (uint64_t)(uintptr_t)&bmem;
            while (bctx.Rip != 0xdeadbeef00000000ull) {
                if (mgf_x64_interp_step(&bctx, &bguard, legacy_d5, NULL, NULL) != MGF_STEP_OK) {
                    printf("FAIL [Suite 2B]: unexpected bailout at rip=0x%llx\n",
                           (unsigned long long)bctx.Rip);
                    ok = 0;
                    break;
                }
                total_steps++;
            }
            if (!ok) break;
            got_res = bctx.Rax;
            got_mem = bmem;
        }
        QueryPerformanceCounter(&t1);
        if (ok && (got_res != expect_res || got_mem != native_mem)) {
            printf("FAIL [Suite 2B]: result mismatch got=%016llx/%016llx expect=%016llx/%016llx\n",
                   (unsigned long long)got_res, (unsigned long long)got_mem,
                   (unsigned long long)expect_res, (unsigned long long)native_mem);
            ok = 0;
        }
        if (ok) {
            double ns_per_step = (double)(t1.QuadPart - t0.QuadPart) * 1e9 /
                                 (double)freq.QuadPart / (double)total_steps;
            printf("PASS [Suite 2B]: throughput %llu steps bit-identical (%016llx), %.1f ns/insn\n",
                   (unsigned long long)total_steps, (unsigned long long)got_res, ns_per_step);
        }
    }

    VirtualFree(arena, 0, MEM_RELEASE);
    return ok;
}

/* --- Suite 3: risk-mitigation & fault-safety tests --- */

static volatile LONG s3_av_seen, s3_de_seen;
static void *s3_expected_fault_ip;
static uint64_t s3_expected_rax;
static int s3_fault_mismatch;

static LONG CALLBACK s3_fault_veh(EXCEPTION_POINTERS *exc) {
    DWORD code = exc->ExceptionRecord->ExceptionCode;
    if (code == EXCEPTION_ACCESS_VIOLATION && exc->ExceptionRecord->ExceptionAddress == s3_expected_fault_ip) {
        InterlockedIncrement(&s3_av_seen);
        if (exc->ContextRecord->Rax != s3_expected_rax) s3_fault_mismatch = 1;
        /* Skip the 3-byte faulting mov or movaps to recover cleanly. */
        exc->ContextRecord->Rip += 3;
        return EXCEPTION_CONTINUE_EXECUTION;
    }
    if (code == EXCEPTION_INT_DIVIDE_BY_ZERO && exc->ExceptionRecord->ExceptionAddress == s3_expected_fault_ip) {
        InterlockedIncrement(&s3_de_seen);
        if (exc->ContextRecord->Rax != s3_expected_rax) s3_fault_mismatch = 1;
        exc->ContextRecord->Rip += 2; /* skip divl ecx */
        return EXCEPTION_CONTINUE_EXECUTION;
    }
    return EXCEPTION_CONTINUE_SEARCH;
}

struct s3_mock_veh_cfg {
    uint64_t next_rip;
    int64_t  rsp_delta;
    uint64_t push_val;
};

static int s3_mock_dispatch_veh(EXCEPTION_RECORD *rec, CONTEXT *ctx, void *user) {
    struct s3_mock_veh_cfg *cfg = (struct s3_mock_veh_cfg *)user;
    (void)rec;
    if (cfg->rsp_delta < 0) {
        ctx->Rsp = (uint64_t)((int64_t)ctx->Rsp + cfg->rsp_delta);
        *(uint64_t *)(uintptr_t)ctx->Rsp = cfg->push_val;
    }
    ctx->Rip = cfg->next_rip;
    return 1;
}


/* Suite 3L: the callout hook. Records what it was told and answers s3_hook_answer. */
static uintptr_t s3_hook_target, s3_hook_ret;
static int s3_hook_tail, s3_hook_answer;
static int s3_callout_hook(uintptr_t target, uintptr_t ret_rip, int is_tail, void *user) {
    (void)user;
    s3_hook_target = target; s3_hook_ret = ret_rip; s3_hook_tail = is_tail;
    return s3_hook_answer;
}

static int run_suite_3(void) {
    struct mgf_mem_guard guard;
    memset(&guard, 0, sizeof(guard));
    get_teb_stack_bounds(&guard.stack_limit, &guard.stack_base);
    guard.query_page = win_query_page;
    guard.query_region = win_query_region;
    int legacy_d5 = mgf_x64_legacy_d5_available();

    uint8_t *code = VirtualAlloc(NULL, 4096, MEM_COMMIT | MEM_RESERVE, PAGE_EXECUTE_READWRITE);
    void *noaccess = VirtualAlloc(NULL, 4096, MEM_COMMIT | MEM_RESERVE, PAGE_NOACCESS);
    if (!code || !noaccess) return 0;

    /* 3A. Context eligibility gate: TF, Dr7, XSTATE must all be rejected. */
    CONTEXT ctx;
    memset(&ctx, 0, sizeof(ctx));
    ctx.ContextFlags = CONTEXT_CONTROL | CONTEXT_INTEGER | CONTEXT_SEGMENTS |
                       CONTEXT_FLOATING_POINT | CONTEXT_DEBUG_REGISTERS;
    if (!mgf_x64_context_eligible(&ctx)) { printf("FAIL [Suite 3A]: valid ctx rejected\n"); return 0; }
    ctx.EFlags = 0x100u; /* TF */
    if (mgf_x64_context_eligible(&ctx)) { printf("FAIL [Suite 3A]: TF not rejected\n"); return 0; }
    ctx.EFlags = 0; ctx.Dr7 = 1;
    if (mgf_x64_context_eligible(&ctx)) { printf("FAIL [Suite 3A]: Dr7 not rejected\n"); return 0; }
    ctx.Dr7 = 0; ctx.ContextFlags |= CONTEXT_XSTATE;
    if (mgf_x64_context_eligible(&ctx)) { printf("FAIL [Suite 3A]: XSTATE not rejected\n"); return 0; }

    /* 3B. PAGE_NOACCESS read must bail out with MGF_REASON_MEM_UNSAFE before dereferencing,
     * leaving Rip intact so Rosetta delivers the real EXCEPTION_ACCESS_VIOLATION. */
    uint32_t reason = 0;
    memset(&ctx, 0, sizeof(ctx));
    ctx.ContextFlags = CONTEXT_CONTROL | CONTEXT_INTEGER | CONTEXT_SEGMENTS |
                       CONTEXT_FLOATING_POINT | CONTEXT_DEBUG_REGISTERS;
    ctx.Rax = 0x123456789abcdef0ull;
    ctx.Rcx = (uint64_t)(uintptr_t)noaccess;
    /* mov rax, [rcx] (48 8b 01) ; ret (c3) */
    code[0] = 0x48; code[1] = 0x8b; code[2] = 0x01; code[3] = 0xc3;
    FlushInstructionCache(GetCurrentProcess(), code, 4);
    ctx.Rip = (uint64_t)(uintptr_t)code;
    if (mgf_x64_interp_step(&ctx, &guard, legacy_d5, NULL, &reason) != MGF_STEP_BAILOUT ||
        reason != MGF_REASON_MEM_UNSAFE || ctx.Rip != (uint64_t)(uintptr_t)code) {
        printf("FAIL [Suite 3B]: PAGE_NOACCESS did not bail out safely (reason=%u)\n", reason);
        return 0;
    }
    /* Handing ctx back to Rosetta must deliver the real AV at code+0 with Rax intact! */
    PVOID veh = AddVectoredExceptionHandler(1, s3_fault_veh);
    s3_av_seen = 0; s3_fault_mismatch = 0;
    s3_expected_fault_ip = code; s3_expected_rax = ctx.Rax;
    __attribute__((aligned(32))) uint8_t stk[2048];
    ctx.Rsp = (uint64_t)(uintptr_t)(stk + 1536);
    mgf_x64_native_callout(&ctx, (uintptr_t)code);
    if (s3_av_seen != 1 || s3_fault_mismatch) {
        printf("FAIL [Suite 3B]: real AV not delivered cleanly (seen=%ld mismatch=%d)\n",
               (long)s3_av_seen, s3_fault_mismatch);
        RemoveVectoredExceptionHandler(veh);
        return 0;
    }

    /* 3C. Divide by zero must bail out with MGF_REASON_DIV_FAULT and let Rosetta raise real #DE. */
    code[0] = 0xf7; code[1] = 0xf1; code[2] = 0xc3; /* divl ecx; ret */
    FlushInstructionCache(GetCurrentProcess(), code, 3);
    ctx.Rip = (uint64_t)(uintptr_t)code;
    ctx.Rax = 42; ctx.Rdx = 0; ctx.Rcx = 0;
    reason = 0;
    if (mgf_x64_interp_step(&ctx, &guard, legacy_d5, NULL, &reason) != MGF_STEP_BAILOUT ||
        reason != MGF_REASON_DIV_FAULT || ctx.Rip != (uint64_t)(uintptr_t)code) {
        printf("FAIL [Suite 3C]: div-by-zero did not bail out safely (reason=%u)\n", reason);
        RemoveVectoredExceptionHandler(veh);
        return 0;
    }
    s3_de_seen = 0; s3_fault_mismatch = 0;
    s3_expected_fault_ip = code; s3_expected_rax = 42;
    mgf_x64_native_callout(&ctx, (uintptr_t)code);
    if (s3_de_seen != 1 || s3_fault_mismatch) {
        printf("FAIL [Suite 3C]: real #DE not delivered cleanly (seen=%ld)\n", (long)s3_de_seen);
        RemoveVectoredExceptionHandler(veh);
        return 0;
    }
    RemoveVectoredExceptionHandler(veh);

    /* 3D. Misaligned movaps must bail out with MGF_REASON_MEM_UNSAFE before touching memory. */
    __attribute__((aligned(16))) uint8_t buf[32];
    code[0] = 0x0f; code[1] = 0x28; code[2] = 0x01; /* movaps xmm0, [rcx] */
    FlushInstructionCache(GetCurrentProcess(), code, 3);
    ctx.Rip = (uint64_t)(uintptr_t)code;
    ctx.Rcx = (uint64_t)(uintptr_t)(buf + 1); /* misaligned! */
    reason = 0;
    if (mgf_x64_interp_step(&ctx, &guard, legacy_d5, NULL, &reason) != MGF_STEP_BAILOUT ||
        reason != MGF_REASON_MEM_UNSAFE) {
        printf("FAIL [Suite 3D]: misaligned movaps did not bail out (reason=%u)\n", reason);
        return 0;
    }

    /* 3E. Stack guard region below StackLimit must bail out without probing guard page. */
    code[0] = 0x48; code[1] = 0x8b; code[2] = 0x01; /* mov rax, [rcx] */
    FlushInstructionCache(GetCurrentProcess(), code, 3);
    ctx.Rip = (uint64_t)(uintptr_t)code;
    ctx.Rcx = (uint64_t)(guard.stack_limit - 0x1000u);
    reason = 0;
    if (mgf_x64_interp_step(&ctx, &guard, legacy_d5, NULL, &reason) != MGF_STEP_BAILOUT ||
        reason != MGF_REASON_MEM_UNSAFE) {
        printf("FAIL [Suite 3E]: stack guard-region read did not bail out (reason=%u)\n", reason);
        return 0;
    }

    /* 3F. Unsupported opcode (rdtsc = 0f 31) must bail out cleanly with MGF_REASON_UNSUPPORTED. */
    code[0] = 0x0f; code[1] = 0x31; /* rdtsc */
    FlushInstructionCache(GetCurrentProcess(), code, 2);
    ctx.Rip = (uint64_t)(uintptr_t)code;
    reason = 0;
    if (mgf_x64_interp_step(&ctx, &guard, legacy_d5, NULL, &reason) != MGF_STEP_BAILOUT ||
        reason != MGF_REASON_UNSUPPORTED || ctx.Rip != (uint64_t)(uintptr_t)code) {
        printf("FAIL [Suite 3F]: unsupported opcode rdtsc did not bail out cleanly (reason=%u)\n", reason);
        return 0;
    }

    /* 3G. Inline obfuscated #UD resume (resume_rip == fault_rip + 4) must NOT be treated as a guarded entry. */
    code[0] = 0x1f; code[1] = 0x36; code[2] = 0x27; code[3] = 0x4d;
    code[4] = 0x90; code[5] = 0xc3;
    FlushInstructionCache(GetCurrentProcess(), code, 16);
    if (mgf_x64_is_entry_trampoline((uintptr_t)code, (uintptr_t)(code + 4), &guard, NULL)) {
        printf("FAIL [Suite 3G]: inline resume_rip == fault_rip + 4 falsely matched entry trampoline\n");
        return 0;
    }

    /* 3H. Non-IAT obfuscated #UD inside a guarded body when [rsp] happens to point to a #UD byte
     * must bail out cleanly without popping ctx->Rsp (regression check for /GS cookie crash). */
    uint8_t *tramp = code + 0x100;
    uint8_t *body = code + 0x200;
    uint8_t *fake_ret_ud = code + 0x300;
    uint8_t *jump_target = code + 0x400;
    body[0] = 0x0e; /* entry marker */
    body[1] = 0x90; body[2] = 0x90; body[3] = 0x90; body[4] = 0x90;
    body[5] = 0x37; /* internal obfuscated #UD inside guarded body */
    fake_ret_ud[0] = 0x16; /* unrelated #UD byte sitting at address stored on [rsp] */
    jump_target[0] = 0x48; jump_target[1] = 0x89; jump_target[2] = 0xc8; jump_target[3] = 0xc3;
    tramp[0] = 0x90; /* displaced nop */
    tramp[1] = 0xe9;
    {
        int32_t rel = (int32_t)((intptr_t)(body + 5) - (intptr_t)(tramp + 6));
        memcpy(tramp + 2, &rel, 4);
    }
    FlushInstructionCache(GetCurrentProcess(), code, 0x500);

    struct s3_mock_veh_cfg mock_cfg = { (uint64_t)(uintptr_t)jump_target, 0, 0 };
    struct mgf_interp_callbacks cb3;
    memset(&cb3, 0, sizeof(cb3));
    cb3.dispatch_veh = s3_mock_dispatch_veh;
    cb3.query_page = win_query_page;
    cb3.query_region = win_query_region;
    cb3.stack_limit = guard.stack_limit;
    cb3.stack_base = guard.stack_base;
    struct mgf_interp_stats st3;

    ctx.Rsp = (uint64_t)(uintptr_t)(stk + 1536);
    *(uint64_t *)(uintptr_t)ctx.Rsp = (uint64_t)(uintptr_t)fake_ret_ud;
    ctx.Rip = (uint64_t)(uintptr_t)tramp;
    if (mgf_x64_interp_run(&ctx, (uintptr_t)body, 0, 0, &cb3, &mock_cfg, &st3) != 0 ||
        st3.reason != MGF_REASON_VEH_TRANSITION ||
        ctx.Rsp != (uint64_t)(uintptr_t)(stk + 1536) ||
        ctx.Rip != (uint64_t)(uintptr_t)jump_target) {
        printf("FAIL [Suite 3H]: non-IAT #UD with #UD at [rsp] corrupted rsp/rip (reason=%u rsp_diff=%lld)\n",
               st3.reason, (long long)(ctx.Rsp - (uint64_t)(uintptr_t)(stk + 1536)));
        return 0;
    }

    /* 3I. Protected call (rsp_delta = -8) inside a guarded body must bail out cleanly with pushed ret intact. */
    mock_cfg.next_rip = (uint64_t)(uintptr_t)jump_target;
    mock_cfg.rsp_delta = -8;
    mock_cfg.push_val = (uint64_t)(uintptr_t)(body + 10);
    ctx.Rsp = (uint64_t)(uintptr_t)(stk + 1536);
    ctx.Rip = (uint64_t)(uintptr_t)tramp;
    if (mgf_x64_interp_run(&ctx, (uintptr_t)body, 0, 0, &cb3, &mock_cfg, &st3) != 0 ||
        st3.reason != MGF_REASON_VEH_TRANSITION ||
        ctx.Rsp != (uint64_t)(uintptr_t)(stk + 1528) ||
        *(uint64_t *)(uintptr_t)ctx.Rsp != (uint64_t)(uintptr_t)(body + 10) ||
        ctx.Rip != (uint64_t)(uintptr_t)jump_target) {
        printf("FAIL [Suite 3I]: protected call (rsp-8) did not bail out cleanly (reason=%u)\n", st3.reason);
        return 0;
    }

    /* 3J. Guarded body using atomic lock xadd + rol + gs:[0x30] + native call-out completes cleanly. */
    {
        uint8_t *g_tramp = code + 0x500;
        uint8_t *g_body  = code + 0x600;
        uint8_t *g_exit  = code + 0x680;
        g_exit[0] = 0xc3;

        /* g_body:
         *   mov eax, 1            (b8 01 00 00 00)
         *   lock xadd [rcx], eax  (f0 0f c1 01)
         *   rol rdx, 0x10         (48 c1 c2 10)
         *   mov r10, gs:[0x30]    (65 4c 8b 14 25 30 00 00 00)
         *   exit #UD              (16) */
        unsigned p = 0;
        g_body[p++] = 0x0e; /* entry #UD */
        g_body[p++] = 0xb8; g_body[p++] = 0x01; g_body[p++] = 0x00; g_body[p++] = 0x00; g_body[p++] = 0x00;
        g_body[p++] = 0xf0; g_body[p++] = 0x0f; g_body[p++] = 0xc1; g_body[p++] = 0x01;
        g_body[p++] = 0x48; g_body[p++] = 0xc1; g_body[p++] = 0xc2; g_body[p++] = 0x10;
        g_body[p++] = 0x65; g_body[p++] = 0x4c; g_body[p++] = 0x8b; g_body[p++] = 0x14;
        g_body[p++] = 0x25; g_body[p++] = 0x30; g_body[p++] = 0x00; g_body[p++] = 0x00; g_body[p++] = 0x00;
        g_body[p++] = 0x16;

        g_tramp[0] = 0x90;
        g_tramp[1] = 0xe9;
        {
            int32_t rt = (int32_t)((intptr_t)(g_body + 1) - (intptr_t)(g_tramp + 6));
            memcpy(g_tramp + 2, &rt, 4);
        }
        FlushInstructionCache(GetCurrentProcess(), code + 0x500, 0x200);

        uint32_t refcount = 41;
        mock_cfg.next_rip = (uint64_t)(uintptr_t)g_exit;
        mock_cfg.rsp_delta = 0;
        mock_cfg.push_val = 0;
        ctx.Rsp = (uint64_t)(uintptr_t)(stk + 1536);
        *(uint64_t *)(uintptr_t)ctx.Rsp = 0x1122334455667788ull;
        ctx.Rip = (uint64_t)(uintptr_t)g_tramp;
        ctx.Rcx = (uint64_t)(uintptr_t)&refcount;
        ctx.Rdx = 0x0123456789abcdefull;
        ctx.R10 = 0;
        if (mgf_x64_interp_run(&ctx, (uintptr_t)g_body, 0, 0, &cb3, &mock_cfg, &st3) != 1 ||
            refcount != 42 || ctx.Rax != 41 ||
            ctx.Rdx != 0x456789abcdef0123ull ||
            ctx.R10 != (uint64_t)(uintptr_t)NtCurrentTeb()) {
            printf("FAIL [Suite 3J]: lock xadd + rol + gs:[0x30] guarded body mismatch (ref=%u rax=%llu rdx=0x%llx r10=0x%llx rsn=%u)\n",
                   refcount, (unsigned long long)ctx.Rax, (unsigned long long)ctx.Rdx,
                   (unsigned long long)ctx.R10, st3.reason);
            return 0;
        }
    }

    /* 3L. A native call the callout hook declines hands back at the call itself: ctx is the
     * state before the call (rip on it, rsp untouched, earlier work kept), so the callee then
     * runs natively with its real return address. Accepted, the same call runs as a call-out. */
    {
        uint8_t *l_tramp = code + 0x700;
        uint8_t *l_body  = code + 0x780;
        uint8_t *l_fn    = code + 0x800;
        uint8_t *l_exit  = code + 0x840;
        l_exit[0] = 0xc3;
        l_fn[0] = 0xb8; l_fn[1] = 99; l_fn[2] = 0; l_fn[3] = 0; l_fn[4] = 0; l_fn[5] = 0xc3;  /* mov eax, 99; ret */
        unsigned p = 0;
        l_body[p++] = 0x0e;                                                  /* entry #UD */
        l_body[p++] = 0xb8; l_body[p++] = 7; l_body[p++] = 0; l_body[p++] = 0; l_body[p++] = 0;  /* mov eax, 7 */
        uint8_t *l_call = l_body + p;
        l_body[p++] = 0xe8;
        {
            int32_t rel = (int32_t)((intptr_t)l_fn - (intptr_t)(l_call + 5));
            memcpy(l_body + p, &rel, 4); p += 4;
        }
        l_body[p++] = 0x16;                                                  /* exit #UD */
        l_tramp[0] = 0x90;
        l_tramp[1] = 0xe9;
        {
            int32_t rt = (int32_t)((intptr_t)(l_body + 1) - (intptr_t)(l_tramp + 6));
            memcpy(l_tramp + 2, &rt, 4);
        }
        FlushInstructionCache(GetCurrentProcess(), code + 0x700, 0x180);

        cb3.on_callout = s3_callout_hook;
        mock_cfg.next_rip = (uint64_t)(uintptr_t)l_exit;
        mock_cfg.rsp_delta = 0;
        mock_cfg.push_val = 0;

        s3_hook_answer = 1;
        s3_hook_target = s3_hook_ret = 0;
        ctx.Rsp = (uint64_t)(uintptr_t)(stk + 1536);
        *(uint64_t *)(uintptr_t)ctx.Rsp = 0x1122334455667788ull;
        ctx.Rip = (uint64_t)(uintptr_t)l_tramp;
        ctx.Rax = 0;
        if (mgf_x64_interp_run(&ctx, (uintptr_t)l_body, 0, 0, &cb3, &mock_cfg, &st3) != 0 ||
            st3.reason != MGF_REASON_UNSUPPORTED ||
            ctx.Rip != (uint64_t)(uintptr_t)l_call || ctx.Rsp != (uint64_t)(uintptr_t)(stk + 1536) ||
            ctx.Rax != 7 || s3_hook_target != (uintptr_t)l_fn || s3_hook_ret != (uintptr_t)(l_call + 5) ||
            s3_hook_tail != 0) {
            printf("FAIL [Suite 3L]: a declined call-out did not hand back at the call (rsn=%u rip_off=%lld rax=%llu)\n",
                   st3.reason, (long long)(ctx.Rip - (uint64_t)(uintptr_t)l_call), (unsigned long long)ctx.Rax);
            return 0;
        }

        s3_hook_answer = 0;
        ctx.Rsp = (uint64_t)(uintptr_t)(stk + 1536);
        *(uint64_t *)(uintptr_t)ctx.Rsp = 0x1122334455667788ull;
        ctx.Rip = (uint64_t)(uintptr_t)l_tramp;
        ctx.Rax = 0;
        if (mgf_x64_interp_run(&ctx, (uintptr_t)l_body, 0, 0, &cb3, &mock_cfg, &st3) != 1 || ctx.Rax != 99) {
            printf("FAIL [Suite 3L]: an accepted call-out did not run (rsn=%u rax=%llu)\n",
                   st3.reason, (unsigned long long)ctx.Rax);
            return 0;
        }
        cb3.on_callout = NULL;
    }

    /* 3K. Adjacent valid RW page + PAGE_NOACCESS page: region cache must never cross protection boundary. */
    {
        uint8_t *two_pages = VirtualAlloc(NULL, 8192, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
        if (!two_pages) return 0;
        DWORD old_prot = 0;
        if (!VirtualProtect(two_pages + 4096, 4096, PAGE_NOACCESS, &old_prot)) {
            VirtualFree(two_pages, 0, MEM_RELEASE);
            return 0;
        }
        *(uint64_t *)(two_pages + 4088) = 0x1122334455667788ull;

        /* mov rax, [rcx] (48 8b 01) */
        code[0] = 0x48; code[1] = 0x8b; code[2] = 0x01;
        FlushInstructionCache(GetCurrentProcess(), code, 16);

        /* Valid read at last 8 bytes of page 0 populates the region cache. */
        ctx.Rip = (uint64_t)(uintptr_t)code;
        ctx.Rcx = (uint64_t)(uintptr_t)(two_pages + 4088);
        ctx.Rax = 0;
        if (mgf_x64_interp_step(&ctx, &guard, legacy_d5, NULL, &reason) != MGF_STEP_OK ||
            ctx.Rax != 0x1122334455667788ull) {
            printf("FAIL [Suite 3K]: valid boundary read failed\n");
            VirtualFree(two_pages, 0, MEM_RELEASE);
            return 0;
        }
        /* Straddling read across page 0 -> PAGE_NOACCESS page 1 must bail out cleanly. */
        ctx.Rip = (uint64_t)(uintptr_t)code;
        ctx.Rcx = (uint64_t)(uintptr_t)(two_pages + 4092);
        reason = 0;
        if (mgf_x64_interp_step(&ctx, &guard, legacy_d5, NULL, &reason) != MGF_STEP_BAILOUT ||
            reason != MGF_REASON_MEM_UNSAFE) {
            printf("FAIL [Suite 3K]: straddling PAGE_NOACCESS read did not bail out (reason=%u)\n", reason);
            VirtualFree(two_pages, 0, MEM_RELEASE);
            return 0;
        }
        /* Direct read on PAGE_NOACCESS page 1 must bail out cleanly. */
        ctx.Rip = (uint64_t)(uintptr_t)code;
        ctx.Rcx = (uint64_t)(uintptr_t)(two_pages + 4096);
        reason = 0;
        if (mgf_x64_interp_step(&ctx, &guard, legacy_d5, NULL, &reason) != MGF_STEP_BAILOUT ||
            reason != MGF_REASON_MEM_UNSAFE) {
            printf("FAIL [Suite 3K]: adjacent PAGE_NOACCESS read did not bail out (reason=%u)\n", reason);
            VirtualFree(two_pages, 0, MEM_RELEASE);
            return 0;
        }
        VirtualFree(two_pages, 0, MEM_RELEASE);
    }

    VirtualFree(noaccess, 0, MEM_RELEASE);
    VirtualFree(code, 0, MEM_RELEASE);
    printf("PASS [Suite 3]: all 12 risk-mitigation & fault-safety checks verified\n");
    return 1;
}

int main(void) {
    setvbuf(stdout, NULL, _IONBF, 0);
    if (!run_suite_1()) return 1;
    if (!run_suite_2()) return 1;
    if (!run_suite_3()) return 1;
    printf("ALL PHASE 2B CHECKS PASSED\n");
    return 0;
}
