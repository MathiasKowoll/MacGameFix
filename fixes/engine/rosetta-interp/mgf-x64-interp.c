/* mgf-x64-interp.c: audited userspace x86-64 interpreter for Rosetta guarded functions (issue-261).
 *
 * Design invariants:
 *   - All ALU flag computation executes via inline host x86-64 instructions seeding only arithmetic
 *     flags (0x8d5) so CF/PF/AF/ZF/SF/OF match Rosetta hardware execution bit-for-bit.
 *   - Every memory access is validated against TEB stack bounds or a small per-call page cache
 *     before dereferencing; PAGE_GUARD, PAGE_NOACCESS, misaligned SIMD, and divide faults bail out
 *     before touching memory/dividing so Windows SEH/stack growth fires identically.
 *   - Unguarded external calls execute natively via mgf_x64_native_callout on the real Win64 stack.
 *   - Zero shared mutable state; all interpreter state lives on the calling thread's stack.
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include "mgf-x64-interp.h"

#include <string.h>

#if defined(__x86_64__)

#define ARITH_FLAGS_MASK  0x000008d5u /* CF | PF | AF | ZF | SF | OF */
#define EFLAGS_TF_BIT     0x00000100u
#define DR7_ACTIVE_MASK   0x000020ffu

#define MAX_INTERP_STEPS  16384u
#define MAX_NATIVE_CALLS  256u
#define MAX_CHAIN_DEPTH   16u
#define MAX_NESTED_RUNS   4
#define CALLOUT_STACK_PAD 1024u

struct mgf_callout_frame {
    CONTEXT  *ctx;       /* offset 0, read by mgf_x64_callout_asm */
    uintptr_t host_rsp;  /* offset 8, written by mgf_x64_callout_asm */
    uintptr_t slot;      /* guest stack slot that holds the return stub's address */
    uintptr_t real_ret;  /* the guest return address the stub stands in for */
};

struct mgf_interp_tls {
    int interp_nesting;
    int callout_depth;
    struct mgf_callout_frame callout_frames[MAX_NESTED_RUNS + 4];
};

#if defined(_WIN32)
/* Use dynamic FlsAlloc() on Windows so DLL builds emit no PE .tls directory and work on
 * threads created before the DLL was loaded; its callback frees the block when the thread (or
 * fiber) ends. Preserve LastError across FlsGetValue(). */
static volatile DWORD mgf_tls_index = FLS_OUT_OF_INDEXES;

static void WINAPI mgf_tls_free(void *block) {
    if (block) VirtualFree(block, 0, MEM_RELEASE);
}

/* This thread's state if it has any, without allocating. */
static struct mgf_interp_tls *mgf_peek_tls(void) {
    DWORD idx = mgf_tls_index;
    if (idx == FLS_OUT_OF_INDEXES) return NULL;
    DWORD saved_err = GetLastError();
    struct mgf_interp_tls *tls = (struct mgf_interp_tls *)FlsGetValue(idx);
    SetLastError(saved_err);
    return tls;
}

static struct mgf_interp_tls *mgf_get_tls(void) {
    DWORD saved_err = GetLastError();
    DWORD idx = mgf_tls_index;
    if (idx == FLS_OUT_OF_INDEXES) {
        DWORD fresh = FlsAlloc(mgf_tls_free);
        if (fresh == FLS_OUT_OF_INDEXES) {
            SetLastError(saved_err);
            return NULL;
        }
        DWORD prev = (DWORD)InterlockedCompareExchange((volatile LONG *)&mgf_tls_index,
                                                       (LONG)fresh, (LONG)FLS_OUT_OF_INDEXES);
        if (prev != FLS_OUT_OF_INDEXES) {
            FlsFree(fresh);
            idx = prev;
        } else {
            idx = fresh;
        }
    }
    struct mgf_interp_tls *tls = (struct mgf_interp_tls *)FlsGetValue(idx);
    if (!tls) {
        tls = (struct mgf_interp_tls *)VirtualAlloc(NULL, sizeof(*tls),
                                                    MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
        if (tls && !FlsSetValue(idx, tls)) {
            VirtualFree(tls, 0, MEM_RELEASE);
            tls = NULL;
        }
    }
    SetLastError(saved_err);
    return tls;
}
#else
static _Thread_local struct mgf_interp_tls mgf_posix_tls;

static struct mgf_interp_tls *mgf_peek_tls(void) {
    return &mgf_posix_tls;
}

static struct mgf_interp_tls *mgf_get_tls(void) {
    return &mgf_posix_tls;
}
#endif

int mgf_x64_is_guaranteed_ud(uint8_t opcode, int legacy_d5) {
    switch (opcode) {
    case 0x06: case 0x07: case 0x0e: case 0x16: case 0x17: case 0x1e: case 0x1f:
    case 0x27: case 0x2f: case 0x37: case 0x3f: case 0x60: case 0x61: case 0xce:
    case 0xea: case 0x9a: case 0xd4:
        return 1;
    case 0xd5:
        return legacy_d5;
    default:
        return 0;
    }
}

int mgf_x64_legacy_d5_available(void) {
    uint32_t eax, ebx, ecx, edx;
    __asm__ volatile("cpuid" : "=a"(eax), "=b"(ebx), "=c"(ecx), "=d"(edx) : "a"(0), "c"(0));
    if (eax < 7) return 1;
    __asm__ volatile("cpuid" : "=a"(eax), "=b"(ebx), "=c"(ecx), "=d"(edx) : "a"(7), "c"(0));
    if (eax < 1) return 1;
    __asm__ volatile("cpuid" : "=a"(eax), "=b"(ebx), "=c"(ecx), "=d"(edx) : "a"(7), "c"(1));
    return !(edx & (1u << 21)); /* Intel APX_F: CPUID.7.1:EDX[21] */
}

int mgf_x64_context_eligible(const CONTEXT *ctx) {
    const uint32_t required = CONTEXT_CONTROL | CONTEXT_INTEGER | CONTEXT_SEGMENTS |
                              CONTEXT_FLOATING_POINT | CONTEXT_DEBUG_REGISTERS;
    if (!ctx) return 0;
    if ((ctx->ContextFlags & required) != required) return 0;
    if ((ctx->ContextFlags & CONTEXT_XSTATE) == CONTEXT_XSTATE) return 0;
    if (ctx->EFlags & EFLAGS_TF_BIT) return 0;
    if (ctx->Dr7 & DR7_ACTIVE_MASK) return 0;
    return 1;
}

/* --- Safe memory validation (TEB stack fast path + per-call region cache) --- */

/* Forget validated regions after code outside the interpreter ran. A VEH dispatch can change the
 * protection of image pages (VirtualProtect leaves them mapped), so it drops the image entries;
 * a native call can also free or reprotect anything else, so it drops them all. */
static __attribute__((noinline)) void mem_guard_invalidate(struct mgf_mem_guard *guard, int image_only) {
    guard->exec_lo = 0;
    guard->exec_hi = 0;
    guard->rw_lo = 0;
    guard->rw_hi = 0;
    for (unsigned i = 0; i < MGF_PAGE_CACHE_SIZE; i++) {
        if (!image_only || guard->cache[i].is_image)
            guard->cache[i].lo = guard->cache[i].hi = 0;
    }
}

static __attribute__((noinline)) int mem_guard_check_page(struct mgf_mem_guard *guard, uintptr_t page_addr,
                                int need_write, int need_exec) {
    if (!guard || page_addr < 0x10000u) return 0;
    /* Fast path: addresses inside committed [StackLimit, StackBase) are always RW. */
    if (!need_exec && guard->stack_limit && page_addr >= guard->stack_limit &&
        page_addr + 0x1000u <= guard->stack_base)
        return 1;
    /* Never touch the stack guard region below StackLimit; bail out so Windows grows the stack. */
    if (guard->stack_limit && page_addr < guard->stack_limit &&
        guard->stack_limit - page_addr <= 0x20000u)
        return 0;

    for (unsigned i = 0; i < MGF_PAGE_CACHE_SIZE; i++) {
        const struct mgf_page_entry *e = &guard->cache[i];
        if (page_addr >= e->lo && page_addr < e->hi) {
            if (need_write && !e->can_write) return 0;
            if (need_exec && !e->can_exec) return 0;
            if (!e->can_read) return 0;
            if (e->can_exec && !need_write) {
                guard->exec_lo = e->lo;
                guard->exec_hi = e->hi;
            } else if (!need_exec && e->can_write) {
                guard->rw_lo = e->lo;
                guard->rw_hi = e->hi;
            }
            return 1;
        }
    }

    uintptr_t lo = page_addr, hi = page_addr + 0x1000u;
    uint8_t can_read = 0, can_write = 0, can_exec = 0, is_image = 0;
    if (guard->query_region) {
        if (!guard->query_region(page_addr, &lo, &hi, &can_read, &can_write,
                                 &can_exec, &is_image, guard->query_user))
            return 0;
        if (page_addr < lo || page_addr >= hi)
            return 0;
    } else if (guard->query_page) {
        if (!guard->query_page(page_addr, &can_read, &can_write, &can_exec, guard->query_user))
            return 0;
    } else {
        return 0;
    }

    struct mgf_page_entry *slot = &guard->cache[guard->next_slot & (MGF_PAGE_CACHE_SIZE - 1)];
    guard->next_slot++;
    slot->lo = lo;
    slot->hi = hi;
    slot->can_read = can_read;
    slot->can_write = can_write;
    slot->can_exec = can_exec;
    slot->is_image = is_image;

    if (can_read && can_exec) {
        guard->exec_lo = lo;
        guard->exec_hi = hi;
    }
    if (can_read && can_write) {
        guard->rw_lo = lo;
        guard->rw_hi = hi;
    }

    if (need_write && !can_write) return 0;
    if (need_exec && !can_exec) return 0;
    return can_read != 0;
}

static inline int mem_guard_check_range(struct mgf_mem_guard *guard, uintptr_t addr, size_t size,
                                        int need_write, int need_exec) {
    if (size == 0) return 1;
    uintptr_t end = addr + size;
    if (addr < 0x10000u || end < addr) return 0;
    if (!need_exec) {
        if (guard->stack_limit && addr >= guard->stack_limit && end <= guard->stack_base)
            return 1;
        if (addr >= guard->rw_lo && end <= guard->rw_hi)
            return 1;
    } else if (!need_write && addr >= guard->exec_lo && end <= guard->exec_hi) {
        return 1;
    }
    uintptr_t first_page = addr & ~(uintptr_t)0xfffu;
    uintptr_t last_page = (end - 1) & ~(uintptr_t)0xfffu;
    if (!mem_guard_check_page(guard, first_page, need_write, need_exec)) return 0;
    if (last_page != first_page && !mem_guard_check_page(guard, last_page, need_write, need_exec))
        return 0;
    return 1;
}

static inline int safe_read(struct mgf_mem_guard *guard, uintptr_t addr, void *dst, size_t size) {
    if (!mem_guard_check_range(guard, addr, size, 0, 0)) return 0;
    memcpy(dst, (const void *)addr, size);
    return 1;
}

static inline int safe_read_exec(struct mgf_mem_guard *guard, uintptr_t addr, void *dst, size_t size) {
    if (!mem_guard_check_range(guard, addr, size, 0, 1)) return 0;
    memcpy(dst, (const void *)addr, size);
    return 1;
}

static inline int safe_write(struct mgf_mem_guard *guard, uintptr_t addr, const void *src, size_t size) {
    if (!mem_guard_check_range(guard, addr, size, 1, 0)) return 0;
    memcpy((void *)addr, src, size);
    return 1;
}

/* --- Register accessors --- */

static inline uint64_t *gpr_slot(CONTEXT *ctx, unsigned reg) {
    /* CONTEXT stores Rax..R15 contiguously in hardware encoding order (0..15). */
    return (&ctx->Rax) + (reg & 15u);
}

static inline uint64_t read_gpr(CONTEXT *ctx, unsigned reg, unsigned width, int has_rex) {
    if (width == 1) {
        if (!has_rex && reg >= 4 && reg <= 7)
            return (*gpr_slot(ctx, reg - 4) >> 8) & 0xffu;
        return *gpr_slot(ctx, reg) & 0xffu;
    }
    uint64_t val = *gpr_slot(ctx, reg);
    if (width == 2) return val & 0xffffu;
    if (width == 4) return val & 0xffffffffu;
    return val;
}

static inline void write_gpr(CONTEXT *ctx, unsigned reg, unsigned width, int has_rex, uint64_t val) {
    if (width == 1) {
        if (!has_rex && reg >= 4 && reg <= 7) {
            uint64_t *slot = gpr_slot(ctx, reg - 4);
            *slot = (*slot & ~(uint64_t)0xff00u) | ((val & 0xffu) << 8);
            return;
        }
        uint64_t *slot = gpr_slot(ctx, reg);
        *slot = (*slot & ~(uint64_t)0xffu) | (val & 0xffu);
        return;
    }
    uint64_t *slot = gpr_slot(ctx, reg);
    if (width == 2)
        *slot = (*slot & ~(uint64_t)0xffffu) | (val & 0xffffu);
    else if (width == 4)
        *slot = (uint32_t)val; /* 32-bit writes zero-extend upper 32 bits in 64-bit mode */
    else
        *slot = val;
}

/* --- Host inline-asm ALU execution (exact RFLAGS fidelity) --- */

enum alu_op {
    ALU_ADD = 0, ALU_OR  = 1, ALU_ADC = 2, ALU_SBB = 3,
    ALU_AND = 4, ALU_SUB = 5, ALU_XOR = 6, ALU_CMP = 7,
    ALU_TEST = 8
};

/* Cache constant non-arithmetic host RFLAGS once so seed_host_flags avoids a pushfq per ALU op. */
static uint64_t cached_host_flags_base;

static uint64_t seed_host_flags(uint32_t initial_flags) {
    uint64_t base = cached_host_flags_base;
    if (!base) {
        uint64_t host_flags;
        __asm__ volatile("pushfq; popq %0" : "=r"(host_flags) :: "memory");
        base = host_flags & ~(uint64_t)ARITH_FLAGS_MASK;
        cached_host_flags_base = base;
    }
    return base | (initial_flags & ARITH_FLAGS_MASK);
}

static uint32_t merge_arith_flags(uint32_t initial_flags, uint64_t observed_flags) {
    return (initial_flags & ~ARITH_FLAGS_MASK) | ((uint32_t)observed_flags & ARITH_FLAGS_MASK);
}

static void exec_alu_binary(unsigned op, unsigned width, uint64_t lhs, uint64_t rhs,
                            uint32_t initial_flags, uint64_t *out_res, uint32_t *out_flags) {
    uint64_t obs = 0;

/* Flag-independent ALU ops overwrite CF/PF/AF/ZF/SF/OF unconditionally, skipping popfq on Rosetta. */
#define RUN_BIN_NOSEED(mnem) do { \
    if (width == 8) \
        __asm__ volatile(mnem "q %[rhs], %[lhs]; pushfq; popq %[obs]" \
                         : [lhs] "+&r"(lhs), [obs] "=&r"(obs) : [rhs] "r"(rhs) : "cc"); \
    else if (width == 4) \
        __asm__ volatile(mnem "l %k[rhs], %k[lhs]; pushfq; popq %[obs]" \
                         : [lhs] "+&r"(lhs), [obs] "=&r"(obs) : [rhs] "r"(rhs) : "cc"); \
    else if (width == 2) \
        __asm__ volatile(mnem "w %w[rhs], %w[lhs]; pushfq; popq %[obs]" \
                         : [lhs] "+&r"(lhs), [obs] "=&r"(obs) : [rhs] "r"(rhs) : "cc"); \
    else \
        __asm__ volatile(mnem "b %b[rhs], %b[lhs]; pushfq; popq %[obs]" \
                         : [lhs] "+&q"(lhs), [obs] "=&r"(obs) : [rhs] "q"(rhs) : "cc"); \
} while (0)

#define RUN_BIN_SEEDED(mnem) do { \
    uint64_t seed = seed_host_flags(initial_flags); \
    if (width == 8) \
        __asm__ volatile("pushq %[seed]; popfq; " mnem "q %[rhs], %[lhs]; pushfq; popq %[obs]" \
                         : [lhs] "+&r"(lhs), [obs] "=&r"(obs) \
                         : [rhs] "r"(rhs), [seed] "r"(seed) : "cc"); \
    else if (width == 4) \
        __asm__ volatile("pushq %[seed]; popfq; " mnem "l %k[rhs], %k[lhs]; pushfq; popq %[obs]" \
                         : [lhs] "+&r"(lhs), [obs] "=&r"(obs) \
                         : [rhs] "r"(rhs), [seed] "r"(seed) : "cc"); \
    else if (width == 2) \
        __asm__ volatile("pushq %[seed]; popfq; " mnem "w %w[rhs], %w[lhs]; pushfq; popq %[obs]" \
                         : [lhs] "+&r"(lhs), [obs] "=&r"(obs) \
                         : [rhs] "r"(rhs), [seed] "r"(seed) : "cc"); \
    else \
        __asm__ volatile("pushq %[seed]; popfq; " mnem "b %b[rhs], %b[lhs]; pushfq; popq %[obs]" \
                         : [lhs] "+&q"(lhs), [obs] "=&r"(obs) \
                         : [rhs] "q"(rhs), [seed] "r"(seed) : "cc"); \
} while (0)

    switch (op) {
    case ALU_ADD:  RUN_BIN_NOSEED("add");  break;
    case ALU_OR:   RUN_BIN_NOSEED("or");   break;
    case ALU_ADC:  RUN_BIN_SEEDED("adc");  break;
    case ALU_SBB:  RUN_BIN_SEEDED("sbb");  break;
    case ALU_AND:  RUN_BIN_NOSEED("and");  break;
    case ALU_SUB:  RUN_BIN_NOSEED("sub");  break;
    case ALU_XOR:  RUN_BIN_NOSEED("xor");  break;
    case ALU_CMP:  RUN_BIN_NOSEED("cmp");  break;
    case ALU_TEST: RUN_BIN_NOSEED("test"); break;
    default: break;
    }
#undef RUN_BIN_SEEDED
#undef RUN_BIN_NOSEED

    *out_res = lhs;
    *out_flags = merge_arith_flags(initial_flags, obs);
}

static void exec_inc_dec(int is_dec, unsigned width, uint64_t val, uint32_t initial_flags,
                         uint64_t *out_res, uint32_t *out_flags) {
    uint64_t seed = seed_host_flags(initial_flags);
    uint64_t obs = seed;

#define RUN_UNARY(mnem) do { \
    if (width == 8) \
        __asm__ volatile("pushq %[seed]; popfq; " mnem "q %[val]; pushfq; popq %[obs]" \
                         : [val] "+&r"(val), [obs] "=&r"(obs) : [seed] "r"(seed) : "cc", "memory"); \
    else if (width == 4) \
        __asm__ volatile("pushq %[seed]; popfq; " mnem "l %k[val]; pushfq; popq %[obs]" \
                         : [val] "+&r"(val), [obs] "=&r"(obs) : [seed] "r"(seed) : "cc", "memory"); \
    else if (width == 2) \
        __asm__ volatile("pushq %[seed]; popfq; " mnem "w %w[val]; pushfq; popq %[obs]" \
                         : [val] "+&r"(val), [obs] "=&r"(obs) : [seed] "r"(seed) : "cc", "memory"); \
    else \
        __asm__ volatile("pushq %[seed]; popfq; " mnem "b %b[val]; pushfq; popq %[obs]" \
                         : [val] "+&q"(val), [obs] "=&r"(obs) : [seed] "r"(seed) : "cc", "memory"); \
} while (0)

    if (is_dec) RUN_UNARY("dec");
    else RUN_UNARY("inc");
#undef RUN_UNARY

    *out_res = val;
    *out_flags = merge_arith_flags(initial_flags, obs);
}

static void exec_neg(unsigned width, uint64_t val, uint32_t initial_flags,
                     uint64_t *out_res, uint32_t *out_flags) {
    uint64_t obs = 0;
    if (width == 8)
        __asm__ volatile("negq %[val]; pushfq; popq %[obs]"
                         : [val] "+&r"(val), [obs] "=&r"(obs) :: "cc");
    else if (width == 4)
        __asm__ volatile("negl %k[val]; pushfq; popq %[obs]"
                         : [val] "+&r"(val), [obs] "=&r"(obs) :: "cc");
    else if (width == 2)
        __asm__ volatile("negw %w[val]; pushfq; popq %[obs]"
                         : [val] "+&r"(val), [obs] "=&r"(obs) :: "cc");
    else
        __asm__ volatile("negb %b[val]; pushfq; popq %[obs]"
                         : [val] "+&q"(val), [obs] "=&r"(obs) :: "cc");
    *out_res = val;
    *out_flags = merge_arith_flags(initial_flags, obs);
}

/* Shift/rotate kind: 0 = rol, 1 = ror, 4 = shl, 5 = shr, 7 = sar.
 * Uses real CL or immediate form for Rosetta OF parity. */
static __attribute__((noinline)) void exec_shift(unsigned kind, unsigned width, uint64_t val,
                       uint8_t count, int is_cl, uint32_t initial_flags,
                       uint64_t *out_res, uint32_t *out_flags) {
    uint64_t seed = seed_host_flags(initial_flags);
    uint64_t obs = seed;

#define RUN_SH_CL(mnem) do { \
    if (width == 8) \
        __asm__ volatile("pushq %[seed]; popfq; " mnem "q %%cl, %[val]; pushfq; popq %[obs]" \
                         : [val] "+&r"(val), [obs] "=&r"(obs) : "c"(count), [seed] "r"(seed) : "cc", "memory"); \
    else if (width == 4) \
        __asm__ volatile("pushq %[seed]; popfq; " mnem "l %%cl, %k[val]; pushfq; popq %[obs]" \
                         : [val] "+&r"(val), [obs] "=&r"(obs) : "c"(count), [seed] "r"(seed) : "cc", "memory"); \
    else if (width == 2) \
        __asm__ volatile("pushq %[seed]; popfq; " mnem "w %%cl, %w[val]; pushfq; popq %[obs]" \
                         : [val] "+&r"(val), [obs] "=&r"(obs) : "c"(count), [seed] "r"(seed) : "cc", "memory"); \
    else \
        __asm__ volatile("pushq %[seed]; popfq; " mnem "b %%cl, %b[val]; pushfq; popq %[obs]" \
                         : [val] "+&q"(val), [obs] "=&r"(obs) : "c"(count), [seed] "r"(seed) : "cc", "memory"); \
} while (0)

#define RUN_SH_IMM_ONE(mnem, n) case n: \
    if (width == 8) \
        __asm__ volatile("pushq %[seed]; popfq; " mnem "q $" #n ", %[val]; pushfq; popq %[obs]" \
                         : [val] "+&r"(val), [obs] "=&r"(obs) : [seed] "r"(seed) : "cc", "memory"); \
    else if (width == 4) \
        __asm__ volatile("pushq %[seed]; popfq; " mnem "l $" #n ", %k[val]; pushfq; popq %[obs]" \
                         : [val] "+&r"(val), [obs] "=&r"(obs) : [seed] "r"(seed) : "cc", "memory"); \
    else if (width == 2) \
        __asm__ volatile("pushq %[seed]; popfq; " mnem "w $" #n ", %w[val]; pushfq; popq %[obs]" \
                         : [val] "+&r"(val), [obs] "=&r"(obs) : [seed] "r"(seed) : "cc", "memory"); \
    else \
        __asm__ volatile("pushq %[seed]; popfq; " mnem "b $" #n ", %b[val]; pushfq; popq %[obs]" \
                         : [val] "+&q"(val), [obs] "=&r"(obs) : [seed] "r"(seed) : "cc", "memory"); \
    break

#define RUN_SH_IMM_SWITCH(mnem) do { switch (eff_count) { \
    RUN_SH_IMM_ONE(mnem, 0);  RUN_SH_IMM_ONE(mnem, 1);  RUN_SH_IMM_ONE(mnem, 2);  RUN_SH_IMM_ONE(mnem, 3);  \
    RUN_SH_IMM_ONE(mnem, 4);  RUN_SH_IMM_ONE(mnem, 5);  RUN_SH_IMM_ONE(mnem, 6);  RUN_SH_IMM_ONE(mnem, 7);  \
    RUN_SH_IMM_ONE(mnem, 8);  RUN_SH_IMM_ONE(mnem, 9);  RUN_SH_IMM_ONE(mnem, 10); RUN_SH_IMM_ONE(mnem, 11); \
    RUN_SH_IMM_ONE(mnem, 12); RUN_SH_IMM_ONE(mnem, 13); RUN_SH_IMM_ONE(mnem, 14); RUN_SH_IMM_ONE(mnem, 15); \
    RUN_SH_IMM_ONE(mnem, 16); RUN_SH_IMM_ONE(mnem, 17); RUN_SH_IMM_ONE(mnem, 18); RUN_SH_IMM_ONE(mnem, 19); \
    RUN_SH_IMM_ONE(mnem, 20); RUN_SH_IMM_ONE(mnem, 21); RUN_SH_IMM_ONE(mnem, 22); RUN_SH_IMM_ONE(mnem, 23); \
    RUN_SH_IMM_ONE(mnem, 24); RUN_SH_IMM_ONE(mnem, 25); RUN_SH_IMM_ONE(mnem, 26); RUN_SH_IMM_ONE(mnem, 27); \
    RUN_SH_IMM_ONE(mnem, 28); RUN_SH_IMM_ONE(mnem, 29); RUN_SH_IMM_ONE(mnem, 30); RUN_SH_IMM_ONE(mnem, 31); \
    RUN_SH_IMM_ONE(mnem, 32); RUN_SH_IMM_ONE(mnem, 33); RUN_SH_IMM_ONE(mnem, 34); RUN_SH_IMM_ONE(mnem, 35); \
    RUN_SH_IMM_ONE(mnem, 36); RUN_SH_IMM_ONE(mnem, 37); RUN_SH_IMM_ONE(mnem, 38); RUN_SH_IMM_ONE(mnem, 39); \
    RUN_SH_IMM_ONE(mnem, 40); RUN_SH_IMM_ONE(mnem, 41); RUN_SH_IMM_ONE(mnem, 42); RUN_SH_IMM_ONE(mnem, 43); \
    RUN_SH_IMM_ONE(mnem, 44); RUN_SH_IMM_ONE(mnem, 45); RUN_SH_IMM_ONE(mnem, 46); RUN_SH_IMM_ONE(mnem, 47); \
    RUN_SH_IMM_ONE(mnem, 48); RUN_SH_IMM_ONE(mnem, 49); RUN_SH_IMM_ONE(mnem, 50); RUN_SH_IMM_ONE(mnem, 51); \
    RUN_SH_IMM_ONE(mnem, 52); RUN_SH_IMM_ONE(mnem, 53); RUN_SH_IMM_ONE(mnem, 54); RUN_SH_IMM_ONE(mnem, 55); \
    RUN_SH_IMM_ONE(mnem, 56); RUN_SH_IMM_ONE(mnem, 57); RUN_SH_IMM_ONE(mnem, 58); RUN_SH_IMM_ONE(mnem, 59); \
    RUN_SH_IMM_ONE(mnem, 60); RUN_SH_IMM_ONE(mnem, 61); RUN_SH_IMM_ONE(mnem, 62); RUN_SH_IMM_ONE(mnem, 63); \
    default: break; \
} } while (0)

    if (is_cl) {
        if (kind == 0) RUN_SH_CL("rol");
        else if (kind == 1) RUN_SH_CL("ror");
        else if (kind == 4) RUN_SH_CL("shl");
        else if (kind == 5) RUN_SH_CL("shr");
        else RUN_SH_CL("sar");
    } else {
        uint8_t eff_count = (uint8_t)(count & (width == 8 ? 63u : 31u));
        if (kind == 0) RUN_SH_IMM_SWITCH("rol");
        else if (kind == 1) RUN_SH_IMM_SWITCH("ror");
        else if (kind == 4) RUN_SH_IMM_SWITCH("shl");
        else if (kind == 5) RUN_SH_IMM_SWITCH("shr");
        else RUN_SH_IMM_SWITCH("sar");
    }

#undef RUN_SH_IMM_SWITCH
#undef RUN_SH_IMM_ONE
#undef RUN_SH_CL

    *out_res = val;
    *out_flags = merge_arith_flags(initial_flags, obs);
}

static void exec_imul_trunc(unsigned width, uint64_t lhs, uint64_t rhs, uint32_t initial_flags,
                            uint64_t *out_res, uint32_t *out_flags) {
    uint64_t seed = seed_host_flags(initial_flags);
    uint64_t obs = seed;
    if (width == 8)
        __asm__ volatile("pushq %[seed]; popfq; imulq %[rhs], %[lhs]; pushfq; popq %[obs]"
                         : [lhs] "+&r"(lhs), [obs] "=&r"(obs) : [rhs] "r"(rhs), [seed] "r"(seed) : "cc", "memory");
    else if (width == 4)
        __asm__ volatile("pushq %[seed]; popfq; imull %k[rhs], %k[lhs]; pushfq; popq %[obs]"
                         : [lhs] "+&r"(lhs), [obs] "=&r"(obs) : [rhs] "r"(rhs), [seed] "r"(seed) : "cc", "memory");
    else
        __asm__ volatile("pushq %[seed]; popfq; imulw %w[rhs], %w[lhs]; pushfq; popq %[obs]"
                         : [lhs] "+&r"(lhs), [obs] "=&r"(obs) : [rhs] "r"(rhs), [seed] "r"(seed) : "cc", "memory");
    *out_res = lhs;
    *out_flags = merge_arith_flags(initial_flags, obs);
}

static void exec_bt_reg(unsigned width, uint64_t base, uint64_t bit_idx, uint32_t initial_flags,
                        uint32_t *out_flags) {
    uint64_t seed = seed_host_flags(initial_flags);
    uint64_t obs = seed;
    if (width == 8)
        __asm__ volatile("pushq %[seed]; popfq; btq %[bit], %[base]; pushfq; popq %[obs]"
                         : [obs] "=&r"(obs) : [base] "r"(base), [bit] "r"(bit_idx), [seed] "r"(seed) : "cc", "memory");
    else if (width == 4)
        __asm__ volatile("pushq %[seed]; popfq; btl %k[bit], %k[base]; pushfq; popq %[obs]"
                         : [obs] "=&r"(obs) : [base] "r"(base), [bit] "r"(bit_idx), [seed] "r"(seed) : "cc", "memory");
    else
        __asm__ volatile("pushq %[seed]; popfq; btw %w[bit], %w[base]; pushfq; popq %[obs]"
                         : [obs] "=&r"(obs) : [base] "r"(base), [bit] "r"(bit_idx), [seed] "r"(seed) : "cc", "memory");
    *out_flags = merge_arith_flags(initial_flags, obs);
}

/* Real atomic host memory operations for LOCK-prefixed and XCHG instructions. */

static uint64_t exec_xchg_mem(unsigned width, uintptr_t ea, uint64_t val) {
    if (width == 8)
        __asm__ volatile("xchgq %[val], (%[ptr])" : [val] "+&r"(val) : [ptr] "r"(ea) : "memory");
    else if (width == 4)
        __asm__ volatile("xchgl %k[val], (%[ptr])" : [val] "+&r"(val) : [ptr] "r"(ea) : "memory");
    else if (width == 2)
        __asm__ volatile("xchgw %w[val], (%[ptr])" : [val] "+&r"(val) : [ptr] "r"(ea) : "memory");
    else
        __asm__ volatile("xchgb %b[val], (%[ptr])" : [val] "+&q"(val) : [ptr] "r"(ea) : "memory");
    return val;
}

static __attribute__((noinline)) void exec_xadd_mem(unsigned width, int has_lock, uintptr_t ea, uint64_t val,
                          uint32_t initial_flags, uint64_t *out_old, uint32_t *out_flags) {
    uint64_t seed = seed_host_flags(initial_flags);
    uint64_t obs = seed;
#define RUN_XADD(pfx) do { \
    if (width == 8) \
        __asm__ volatile("pushq %[seed]; popfq; " pfx "xaddq %[val], (%[ptr]); pushfq; popq %[obs]" \
                         : [val] "+&r"(val), [obs] "=&r"(obs) : [ptr] "r"(ea), [seed] "r"(seed) : "cc", "memory"); \
    else if (width == 4) \
        __asm__ volatile("pushq %[seed]; popfq; " pfx "xaddl %k[val], (%[ptr]); pushfq; popq %[obs]" \
                         : [val] "+&r"(val), [obs] "=&r"(obs) : [ptr] "r"(ea), [seed] "r"(seed) : "cc", "memory"); \
    else if (width == 2) \
        __asm__ volatile("pushq %[seed]; popfq; " pfx "xaddw %w[val], (%[ptr]); pushfq; popq %[obs]" \
                         : [val] "+&r"(val), [obs] "=&r"(obs) : [ptr] "r"(ea), [seed] "r"(seed) : "cc", "memory"); \
    else \
        __asm__ volatile("pushq %[seed]; popfq; " pfx "xaddb %b[val], (%[ptr]); pushfq; popq %[obs]" \
                         : [val] "+&q"(val), [obs] "=&r"(obs) : [ptr] "r"(ea), [seed] "r"(seed) : "cc", "memory"); \
} while (0)
    if (has_lock) RUN_XADD("lock ");
    else RUN_XADD("");
#undef RUN_XADD
    *out_old = val;
    *out_flags = merge_arith_flags(initial_flags, obs);
}

static __attribute__((noinline)) void exec_cmpxchg_mem(unsigned width, int has_lock, uintptr_t ea, uint64_t rax_in,
                             uint64_t src, uint32_t initial_flags, uint64_t *out_rax, uint32_t *out_flags) {
    uint64_t seed = seed_host_flags(initial_flags);
    uint64_t obs = seed;
    uint64_t rax = rax_in;
#define RUN_CMPX(pfx) do { \
    if (width == 8) \
        __asm__ volatile("pushq %[seed]; popfq; " pfx "cmpxchgq %[src], (%[ptr]); pushfq; popq %[obs]" \
                         : "+a"(rax), [obs] "=&r"(obs) : [src] "r"(src), [ptr] "r"(ea), [seed] "r"(seed) : "cc", "memory"); \
    else if (width == 4) \
        __asm__ volatile("pushq %[seed]; popfq; " pfx "cmpxchgl %k[src], (%[ptr]); pushfq; popq %[obs]" \
                         : "+a"(rax), [obs] "=&r"(obs) : [src] "r"(src), [ptr] "r"(ea), [seed] "r"(seed) : "cc", "memory"); \
    else if (width == 2) \
        __asm__ volatile("pushq %[seed]; popfq; " pfx "cmpxchgw %w[src], (%[ptr]); pushfq; popq %[obs]" \
                         : "+a"(rax), [obs] "=&r"(obs) : [src] "r"(src), [ptr] "r"(ea), [seed] "r"(seed) : "cc", "memory"); \
    else \
        __asm__ volatile("pushq %[seed]; popfq; " pfx "cmpxchgb %b[src], (%[ptr]); pushfq; popq %[obs]" \
                         : "+a"(rax), [obs] "=&r"(obs) : [src] "q"(src), [ptr] "r"(ea), [seed] "r"(seed) : "cc", "memory"); \
} while (0)
    if (has_lock) RUN_CMPX("lock ");
    else RUN_CMPX("");
#undef RUN_CMPX
    *out_rax = rax;
    *out_flags = merge_arith_flags(initial_flags, obs);
}

static __attribute__((noinline)) void exec_lock_alu_mem(unsigned alu, unsigned width, uintptr_t ea, uint64_t rhs,
                              uint32_t initial_flags, uint32_t *out_flags) {
    uint64_t seed = seed_host_flags(initial_flags);
    uint64_t obs = seed;
#define RUN_LOCK_BIN(mnem) do { \
    if (width == 8) \
        __asm__ volatile("pushq %[seed]; popfq; lock " mnem "q %[rhs], (%[ptr]); pushfq; popq %[obs]" \
                         : [obs] "=&r"(obs) : [rhs] "r"(rhs), [ptr] "r"(ea), [seed] "r"(seed) : "cc", "memory"); \
    else if (width == 4) \
        __asm__ volatile("pushq %[seed]; popfq; lock " mnem "l %k[rhs], (%[ptr]); pushfq; popq %[obs]" \
                         : [obs] "=&r"(obs) : [rhs] "r"(rhs), [ptr] "r"(ea), [seed] "r"(seed) : "cc", "memory"); \
    else if (width == 2) \
        __asm__ volatile("pushq %[seed]; popfq; lock " mnem "w %w[rhs], (%[ptr]); pushfq; popq %[obs]" \
                         : [obs] "=&r"(obs) : [rhs] "r"(rhs), [ptr] "r"(ea), [seed] "r"(seed) : "cc", "memory"); \
    else \
        __asm__ volatile("pushq %[seed]; popfq; lock " mnem "b %b[rhs], (%[ptr]); pushfq; popq %[obs]" \
                         : [obs] "=&r"(obs) : [rhs] "q"(rhs), [ptr] "r"(ea), [seed] "r"(seed) : "cc", "memory"); \
} while (0)
    switch (alu) {
    case ALU_ADD: RUN_LOCK_BIN("add"); break;
    case ALU_OR:  RUN_LOCK_BIN("or");  break;
    case ALU_AND: RUN_LOCK_BIN("and"); break;
    case ALU_SUB: RUN_LOCK_BIN("sub"); break;
    case ALU_XOR: RUN_LOCK_BIN("xor"); break;
    default: break;
    }
#undef RUN_LOCK_BIN
    *out_flags = merge_arith_flags(initial_flags, obs);
}

static __attribute__((noinline)) void exec_lock_inc_dec_mem(int is_dec, unsigned width, uintptr_t ea,
                                  uint32_t initial_flags, uint32_t *out_flags) {
    uint64_t seed = seed_host_flags(initial_flags);
    uint64_t obs = seed;
#define RUN_LOCK_UNARY(mnem) do { \
    if (width == 8) \
        __asm__ volatile("pushq %[seed]; popfq; lock " mnem "q (%[ptr]); pushfq; popq %[obs]" \
                         : [obs] "=&r"(obs) : [ptr] "r"(ea), [seed] "r"(seed) : "cc", "memory"); \
    else if (width == 4) \
        __asm__ volatile("pushq %[seed]; popfq; lock " mnem "l (%[ptr]); pushfq; popq %[obs]" \
                         : [obs] "=&r"(obs) : [ptr] "r"(ea), [seed] "r"(seed) : "cc", "memory"); \
    else if (width == 2) \
        __asm__ volatile("pushq %[seed]; popfq; lock " mnem "w (%[ptr]); pushfq; popq %[obs]" \
                         : [obs] "=&r"(obs) : [ptr] "r"(ea), [seed] "r"(seed) : "cc", "memory"); \
    else \
        __asm__ volatile("pushq %[seed]; popfq; lock " mnem "b (%[ptr]); pushfq; popq %[obs]" \
                         : [obs] "=&r"(obs) : [ptr] "r"(ea), [seed] "r"(seed) : "cc", "memory"); \
} while (0)
    if (is_dec) RUN_LOCK_UNARY("dec");
    else RUN_LOCK_UNARY("inc");
#undef RUN_LOCK_UNARY
    *out_flags = merge_arith_flags(initial_flags, obs);
}

#if defined(_WIN32)
/* Read directly from the thread's real %gs segment so Wine's macOS TLS layout matches Rosetta. */
static uint64_t exec_gs_read(unsigned width, uintptr_t off) {
    uint64_t val = 0;
    if (width == 8)
        __asm__ volatile("movq %%gs:(%[off]), %[val]" : [val] "=r"(val) : [off] "r"(off) : "memory");
    else if (width == 4)
        __asm__ volatile("movl %%gs:(%[off]), %k[val]" : [val] "=r"(val) : [off] "r"(off) : "memory");
    else if (width == 2)
        __asm__ volatile("movzwl %%gs:(%[off]), %k[val]" : [val] "=r"(val) : [off] "r"(off) : "memory");
    else
        __asm__ volatile("movzbl %%gs:(%[off]), %k[val]" : [val] "=r"(val) : [off] "r"(off) : "memory");
    return val;
}
#endif

static inline int eval_cc(uint8_t cc, uint32_t eflags) {
    int cf = (eflags >> 0) & 1;
    int pf = (eflags >> 2) & 1;
    int zf = (eflags >> 6) & 1;
    int sf = (eflags >> 7) & 1;
    int of = (eflags >> 11) & 1;
    int cond = 0;

    switch (cc & 0x0eu) {
    case 0x0: cond = of; break;                /* o / no */
    case 0x2: cond = cf; break;                /* b / ae */
    case 0x4: cond = zf; break;                /* e / ne */
    case 0x6: cond = cf | zf; break;           /* be / a */
    case 0x8: cond = sf; break;                /* s / ns */
    case 0xa: cond = pf; break;                /* p / np */
    case 0xc: cond = sf ^ of; break;           /* l / ge */
    case 0xe: cond = zf | (sf ^ of); break;    /* le / g */
    default: break;
    }
    return (cc & 1u) ? !cond : cond;
}

/* --- ModRM + SIB decoding --- */

struct modrm_info {
    uint8_t  reg;
    uint8_t  rm;
    uint8_t  is_mem;
    uint8_t  is_rip_rel;
    int32_t  rip_disp;
    uintptr_t ea;
    unsigned len;
};

static int decode_modrm(const uint8_t *code, unsigned pos, unsigned max_len,
                        uint8_t rex, CONTEXT *ctx, struct modrm_info *out) {
    if (pos >= max_len) return 0;
    uint8_t modrm = code[pos++];
    uint8_t mod = (modrm >> 6) & 3u;
    uint8_t reg_low = (modrm >> 3) & 7u;
    uint8_t rm_low = modrm & 7u;
    uint8_t rex_r = (rex & 4u) ? 8u : 0u;
    uint8_t rex_x = (rex & 2u) ? 8u : 0u;
    uint8_t rex_b = (rex & 1u) ? 8u : 0u;

    out->reg = reg_low | rex_r;
    out->rm = rm_low | rex_b;
    out->is_rip_rel = 0;
    out->rip_disp = 0;
    out->ea = 0;

    if (mod == 3) {
        out->is_mem = 0;
        out->len = pos;
        return 1;
    }

    out->is_mem = 1;
    uint64_t addr = 0;

    if (rm_low == 4) { /* SIB byte */
        if (pos >= max_len) return 0;
        uint8_t sib = code[pos++];
        uint8_t scale = (sib >> 6) & 3u;
        uint8_t idx = ((sib >> 3) & 7u) | rex_x;
        uint8_t base_low = sib & 7u;
        uint8_t base = base_low | rex_b;

        if (idx != 4) /* idx == 4 with rex_x == 0 means no index register */
            addr += (*gpr_slot(ctx, idx)) << scale;

        if (mod == 0 && base_low == 5) {
            if (pos + 4 > max_len) return 0;
            int32_t disp32;
            memcpy(&disp32, code + pos, 4);
            pos += 4;
            addr += (uint64_t)(int64_t)disp32;
        } else {
            addr += *gpr_slot(ctx, base);
            if (mod == 1) {
                if (pos + 1 > max_len) return 0;
                addr += (uint64_t)(int64_t)(int8_t)code[pos++];
            } else if (mod == 2) {
                if (pos + 4 > max_len) return 0;
                int32_t disp32;
                memcpy(&disp32, code + pos, 4);
                pos += 4;
                addr += (uint64_t)(int64_t)disp32;
            }
        }
    } else if (mod == 0 && rm_low == 5) { /* RIP-relative: finalized once full insn length is known */
        if (pos + 4 > max_len) return 0;
        memcpy(&out->rip_disp, code + pos, 4);
        pos += 4;
        out->is_rip_rel = 1;
    } else {
        addr = *gpr_slot(ctx, out->rm);
        if (mod == 1) {
            if (pos + 1 > max_len) return 0;
            addr += (uint64_t)(int64_t)(int8_t)code[pos++];
        } else if (mod == 2) {
            if (pos + 4 > max_len) return 0;
            int32_t disp32;
            memcpy(&disp32, code + pos, 4);
            pos += 4;
            addr += (uint64_t)(int64_t)disp32;
        }
    }

    out->ea = (uintptr_t)addr;
    out->len = pos;
    return 1;
}

static inline uintptr_t finalize_ea(const struct modrm_info *modrm, uint64_t next_rip) {
    if (modrm->is_rip_rel)
        return (uintptr_t)((int64_t)next_rip + (int64_t)modrm->rip_disp);
    return modrm->ea;
}

static inline int read_rm(CONTEXT *ctx, struct mgf_mem_guard *guard, const struct modrm_info *modrm,
                          uint64_t next_rip, unsigned width, int has_rex, uint64_t *out_val) {
    if (!modrm->is_mem) {
        *out_val = read_gpr(ctx, modrm->rm, width, has_rex);
        return 1;
    }
    uintptr_t ea = finalize_ea(modrm, next_rip);
    uint64_t val = 0;
    if (!safe_read(guard, ea, &val, width)) return 0;
    *out_val = val;
    return 1;
}

static inline int write_rm(CONTEXT *ctx, struct mgf_mem_guard *guard, const struct modrm_info *modrm,
                           uint64_t next_rip, unsigned width, int has_rex, uint64_t val) {
    if (!modrm->is_mem) {
        write_gpr(ctx, modrm->rm, width, has_rex, val);
        return 1;
    }
    uintptr_t ea = finalize_ea(modrm, next_rip);
    return safe_write(guard, ea, &val, width);
}

/* --- One-instruction step --- */

static unsigned fetch_insn(struct mgf_mem_guard *guard, uintptr_t rip, uint8_t buf[16]) {
    /* Fast path: 99.9% of instruction fetches stay inside the MRU verified executable region. */
    if (rip >= guard->exec_lo && rip + 16u <= guard->exec_hi) {
        memcpy(buf, (const void *)rip, 16);
        return 16;
    }
    unsigned max_len = 16;
    uintptr_t page_rem = 0x1000u - (rip & 0xfffu);
    if (page_rem < max_len) {
        /* Avoid crossing into an unmapped next page if the instruction fits in this page. */
        if (!mem_guard_check_page(guard, (rip + page_rem) & ~(uintptr_t)0xfffu, 0, 1))
            max_len = (unsigned)page_rem;
    }
    if (!safe_read_exec(guard, rip, buf, max_len)) return 0;
    return max_len;
}

/* 256-entry lookup table for O(1) prefix & guaranteed-#UD classification in fetch/decode.
 * Bit 0 = guaranteed 1-byte #UD (excluding 0xd5), Bit 1 = legacy prefix, Bit 2 = unsupported prefix. */
static const uint8_t opcode_class_tbl[256] = {
    [0x06] = 1, [0x07] = 1, [0x0e] = 1, [0x16] = 1, [0x17] = 1, [0x1e] = 1, [0x1f] = 1,
    [0x27] = 1, [0x2f] = 1, [0x37] = 1, [0x3f] = 1, [0x60] = 1, [0x61] = 1, [0x9a] = 1,
    [0xce] = 1, [0xd4] = 1, [0xea] = 1,
    [0x65] = 2, [0x66] = 2, [0xf0] = 2, [0xf2] = 2, [0xf3] = 2,
    [0x26] = 4, [0x2e] = 4, [0x36] = 4, [0x3e] = 4, [0x64] = 4, [0x67] = 4,
};

int mgf_x64_interp_step(CONTEXT *ctx, struct mgf_mem_guard *guard, int legacy_d5,
                        uintptr_t *out_target, uint32_t *out_reason) {
    uint8_t code[16];
    unsigned max_len = fetch_insn(guard, (uintptr_t)ctx->Rip, code);
    if (max_len == 0) {
        if (out_reason) *out_reason = MGF_REASON_MEM_UNSAFE;
        return MGF_STEP_BAILOUT;
    }

    /* Check unprefixed 1-byte #UD first via O(1) table lookup before consuming prefixes. */
    uint8_t c0 = code[0];
    uint8_t cls0 = opcode_class_tbl[c0];
    if ((cls0 & 1u) || (c0 == 0xd5 && legacy_d5)) {
        if (c0 == 0xd4 || c0 == 0xd5 || c0 == 0x9a) {
            if (max_len < 16) {
                if (out_reason) *out_reason = MGF_REASON_MEM_UNSAFE;
                return MGF_STEP_BAILOUT;
            }
        }
        return MGF_STEP_UD;
    }

    /* Parse legacy prefixes + optional REX prefix (single table check on common unprefixed path). */
    unsigned pos = 0;
    int has_66 = 0, has_f2 = 0, has_f3 = 0, has_lock = 0, has_gs = 0, has_rex = 0;
    uint8_t rex = 0;

    if (cls0 & 6u) {
        while (pos < max_len) {
            uint8_t b = code[pos];
            uint8_t cls = opcode_class_tbl[b];
            if (!(cls & 6u)) break;
            if (cls & 4u) {
                if (out_reason) *out_reason = MGF_REASON_UNSUPPORTED;
                return MGF_STEP_BAILOUT;
            }
            if (b == 0x66) has_66 = 1;
            else if (b == 0xf2) has_f2 = 1;
            else if (b == 0xf3) has_f3 = 1;
            else if (b == 0xf0) has_lock = 1;
            else has_gs = 1;
            pos++;
        }
    }
    if (pos < max_len && (code[pos] & 0xf0u) == 0x40u) {
        has_rex = 1;
        rex = code[pos++];
    }
    if (pos >= max_len) {
        if (out_reason) *out_reason = MGF_REASON_MEM_UNSAFE;
        return MGF_STEP_BAILOUT;
    }

    uint8_t op = code[pos++];
    unsigned width = (rex & 8u) ? 8u : (has_66 ? 2u : 4u);
    struct modrm_info modrm;

#define FAIL_UNSUP() do { if (out_reason) *out_reason = MGF_REASON_UNSUPPORTED; return MGF_STEP_BAILOUT; } while (0)
#define FAIL_MEM()   do { if (out_reason) *out_reason = MGF_REASON_MEM_UNSAFE;  return MGF_STEP_BAILOUT; } while (0)
#define FAIL_DIV()   do { if (out_reason) *out_reason = MGF_REASON_DIV_FAULT;   return MGF_STEP_BAILOUT; } while (0)

    /* --- Two-byte opcodes (0x0f ...) --- */
    if (op == 0x0f) {
        if (has_gs) FAIL_UNSUP();
        if (pos >= max_len) FAIL_MEM();
        uint8_t op2 = code[pos++];

        if (has_lock && op2 != 0xb0 && op2 != 0xb1 && op2 != 0xc0 && op2 != 0xc1)
            FAIL_UNSUP();

        /* cmpxchg r/m, r (0f b0/b1, optional LOCK) */
        if ((op2 == 0xb0 || op2 == 0xb1) && !has_f2 && !has_f3) {
            if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
            if (has_lock && !modrm.is_mem) FAIL_UNSUP();
            uint64_t next_rip = ctx->Rip + modrm.len;
            unsigned op_w = (op2 == 0xb0) ? 1u : width;
            uint64_t src = read_gpr(ctx, modrm.reg, op_w, has_rex);
            uint64_t new_rax = ctx->Rax;
            uint32_t new_flags = ctx->EFlags;
            if (modrm.is_mem) {
                uintptr_t ea = finalize_ea(&modrm, next_rip);
                if (!mem_guard_check_range(guard, ea, op_w, 1, 0)) FAIL_MEM();
                exec_cmpxchg_mem(op_w, has_lock, ea, ctx->Rax, src, ctx->EFlags, &new_rax, &new_flags);
            } else {
                uint64_t dst = read_gpr(ctx, modrm.rm, op_w, has_rex);
                exec_cmpxchg_mem(op_w, 0, (uintptr_t)&dst, ctx->Rax, src, ctx->EFlags, &new_rax, &new_flags);
                write_gpr(ctx, modrm.rm, op_w, has_rex, dst);
            }
            ctx->Rax = new_rax;
            ctx->EFlags = new_flags;
            ctx->Rip = next_rip;
            return MGF_STEP_OK;
        }

        /* xadd r/m, r (0f c0/c1, optional LOCK) */
        if ((op2 == 0xc0 || op2 == 0xc1) && !has_f2 && !has_f3) {
            if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
            if (has_lock && !modrm.is_mem) FAIL_UNSUP();
            uint64_t next_rip = ctx->Rip + modrm.len;
            unsigned op_w = (op2 == 0xc0) ? 1u : width;
            uint64_t src = read_gpr(ctx, modrm.reg, op_w, has_rex);
            uint64_t old_dst = 0;
            uint32_t new_flags = ctx->EFlags;
            if (modrm.is_mem) {
                uintptr_t ea = finalize_ea(&modrm, next_rip);
                if (!mem_guard_check_range(guard, ea, op_w, 1, 0)) FAIL_MEM();
                exec_xadd_mem(op_w, has_lock, ea, src, ctx->EFlags, &old_dst, &new_flags);
                write_gpr(ctx, modrm.reg, op_w, has_rex, old_dst);
            } else {
                uint64_t dst = read_gpr(ctx, modrm.rm, op_w, has_rex);
                uint64_t sum = 0;
                exec_alu_binary(ALU_ADD, op_w, dst, src, ctx->EFlags, &sum, &new_flags);
                write_gpr(ctx, modrm.reg, op_w, has_rex, dst);
                write_gpr(ctx, modrm.rm, op_w, has_rex, sum);
            }
            ctx->EFlags = new_flags;
            ctx->Rip = next_rip;
            return MGF_STEP_OK;
        }

        if (op2 == 0x0b && !has_66 && !has_f2 && !has_f3 && !has_rex)
            return MGF_STEP_UD; /* ud2 */

        /* Multi-byte nop: 0f 1f /0 */
        if (op2 == 0x1f && !has_f2 && !has_f3) {
            if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
            ctx->Rip += modrm.len;
            return MGF_STEP_OK;
        }

        /* jcc rel32: 0f 80..8f */
        if ((op2 & 0xf0u) == 0x80u && !has_66 && !has_f2 && !has_f3) {
            if (pos + 4 > max_len) FAIL_MEM();
            int32_t rel32;
            memcpy(&rel32, code + pos, 4);
            uint64_t next_rip = ctx->Rip + pos + 4;
            ctx->Rip = eval_cc(op2 & 0x0fu, ctx->EFlags) ? (uint64_t)((int64_t)next_rip + rel32) : next_rip;
            return MGF_STEP_OK;
        }

        /* cmovcc r, r/m: 0f 40..4f (always reads r/m and zero-extends 32-bit dest even if false) */
        if ((op2 & 0xf0u) == 0x40u && !has_f2 && !has_f3) {
            if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
            uint64_t next_rip = ctx->Rip + modrm.len;
            uint64_t src_val = 0;
            if (!read_rm(ctx, guard, &modrm, next_rip, width, has_rex, &src_val)) FAIL_MEM();
            if (eval_cc(op2 & 0x0fu, ctx->EFlags))
                write_gpr(ctx, modrm.reg, width, has_rex, src_val);
            else if (width == 4)
                write_gpr(ctx, modrm.reg, 4, has_rex, read_gpr(ctx, modrm.reg, 4, has_rex));
            ctx->Rip = next_rip;
            return MGF_STEP_OK;
        }

        /* setcc r/m8: 0f 90..9f */
        if ((op2 & 0xf0u) == 0x90u && !has_66 && !has_f2 && !has_f3) {
            if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
            uint64_t next_rip = ctx->Rip + modrm.len;
            uint64_t bit = eval_cc(op2 & 0x0fu, ctx->EFlags) ? 1u : 0u;
            if (!write_rm(ctx, guard, &modrm, next_rip, 1, has_rex, bit)) FAIL_MEM();
            ctx->Rip = next_rip;
            return MGF_STEP_OK;
        }

        /* movzx (0f b6/b7) and movsx (0f be/bf) */
        if ((op2 == 0xb6 || op2 == 0xb7 || op2 == 0xbe || op2 == 0xbf) && !has_f2 && !has_f3) {
            if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
            uint64_t next_rip = ctx->Rip + modrm.len;
            unsigned src_w = (op2 == 0xb6 || op2 == 0xbe) ? 1u : 2u;
            uint64_t raw = 0;
            if (!read_rm(ctx, guard, &modrm, next_rip, src_w, has_rex, &raw)) FAIL_MEM();
            uint64_t ext;
            if (op2 == 0xb6) ext = (uint8_t)raw;
            else if (op2 == 0xb7) ext = (uint16_t)raw;
            else if (op2 == 0xbe) ext = (uint64_t)(int64_t)(int8_t)raw;
            else ext = (uint64_t)(int64_t)(int16_t)raw;
            write_gpr(ctx, modrm.reg, width, has_rex, ext);
            ctx->Rip = next_rip;
            return MGF_STEP_OK;
        }

        /* imul r, r/m: 0f af */
        if (op2 == 0xaf && !has_f2 && !has_f3) {
            if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
            uint64_t next_rip = ctx->Rip + modrm.len;
            uint64_t rhs = 0, res = 0;
            if (!read_rm(ctx, guard, &modrm, next_rip, width, has_rex, &rhs)) FAIL_MEM();
            uint64_t lhs = read_gpr(ctx, modrm.reg, width, has_rex);
            uint32_t new_flags = ctx->EFlags;
            exec_imul_trunc(width, lhs, rhs, ctx->EFlags, &res, &new_flags);
            write_gpr(ctx, modrm.reg, width, has_rex, res);
            ctx->EFlags = new_flags;
            ctx->Rip = next_rip;
            return MGF_STEP_OK;
        }

        /* bt r/m, r (0f a3) and bt r/m, imm8 (0f ba /4): register operands only */
        if (op2 == 0xa3 && !has_f2 && !has_f3) {
            if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
            if (modrm.is_mem) FAIL_UNSUP();
            uint32_t new_flags = ctx->EFlags;
            exec_bt_reg(width, read_gpr(ctx, modrm.rm, width, has_rex),
                        read_gpr(ctx, modrm.reg, width, has_rex), ctx->EFlags, &new_flags);
            ctx->EFlags = new_flags;
            ctx->Rip += modrm.len;
            return MGF_STEP_OK;
        }
        if (op2 == 0xba && !has_f2 && !has_f3) {
            if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
            if ((modrm.reg & 7u) != 4 || modrm.is_mem) FAIL_UNSUP();
            if (modrm.len + 1 > max_len) FAIL_MEM();
            uint8_t bit_imm = code[modrm.len];
            uint32_t new_flags = ctx->EFlags;
            exec_bt_reg(width, read_gpr(ctx, modrm.rm, width, has_rex), bit_imm, ctx->EFlags, &new_flags);
            ctx->EFlags = new_flags;
            ctx->Rip += modrm.len + 1;
            return MGF_STEP_OK;
        }

        /* bswap r32/r64: 0f c8..cf */
        if ((op2 & 0xf8u) == 0xc8u && !has_66 && !has_f2 && !has_f3) {
            unsigned reg = (op2 & 7u) | ((rex & 1u) ? 8u : 0u);
            if (rex & 8u)
                write_gpr(ctx, reg, 8, has_rex, __builtin_bswap64(read_gpr(ctx, reg, 8, has_rex)));
            else
                write_gpr(ctx, reg, 4, has_rex, __builtin_bswap32((uint32_t)read_gpr(ctx, reg, 4, has_rex)));
            ctx->Rip += pos;
            return MGF_STEP_OK;
        }

        /* Scalar XMM data moves: movss (f3 0f 10/11) and movsd (f2 0f 10/11).
         * Memory loads zero the upper bits of the destination XMM; reg-to-reg preserves them. */
        if ((op2 == 0x10 || op2 == 0x11) && ((has_f3 && !has_f2) || (has_f2 && !has_f3))) {
            if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
            uint64_t next_rip = ctx->Rip + modrm.len;
            unsigned elem_sz = has_f3 ? 4u : 8u;
            if (op2 == 0x10) {
                if (modrm.is_mem) {
                    uint8_t vec[16] = { 0 };
                    if (!safe_read(guard, finalize_ea(&modrm, next_rip), vec, elem_sz)) FAIL_MEM();
                    memcpy(&ctx->FltSave.XmmRegisters[modrm.reg], vec, 16);
                } else {
                    uint8_t tmp[8];
                    memcpy(tmp, &ctx->FltSave.XmmRegisters[modrm.rm], elem_sz);
                    memcpy(&ctx->FltSave.XmmRegisters[modrm.reg], tmp, elem_sz);
                }
            } else {
                uint8_t tmp[8];
                memcpy(tmp, &ctx->FltSave.XmmRegisters[modrm.reg], elem_sz);
                if (modrm.is_mem) {
                    if (!safe_write(guard, finalize_ea(&modrm, next_rip), tmp, elem_sz)) FAIL_MEM();
                } else {
                    memcpy(&ctx->FltSave.XmmRegisters[modrm.rm], tmp, elem_sz);
                }
            }
            ctx->Rip = next_rip;
            return MGF_STEP_OK;
        }

        /* 128-bit XMM loads/stores: movups/movupd (10/11), movaps/movapd (28/29), movdqa/movdqu (6f/7f). */
        if ((op2 == 0x10 || op2 == 0x11) && !has_f2 && !has_f3) {
            if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
            uint64_t next_rip = ctx->Rip + modrm.len;
            uint8_t tmp[16];
            if (op2 == 0x10) {
                if (modrm.is_mem) {
                    if (!safe_read(guard, finalize_ea(&modrm, next_rip), tmp, 16)) FAIL_MEM();
                } else {
                    memcpy(tmp, &ctx->FltSave.XmmRegisters[modrm.rm], 16);
                }
                memcpy(&ctx->FltSave.XmmRegisters[modrm.reg], tmp, 16);
            } else {
                memcpy(tmp, &ctx->FltSave.XmmRegisters[modrm.reg], 16);
                if (modrm.is_mem) {
                    if (!safe_write(guard, finalize_ea(&modrm, next_rip), tmp, 16)) FAIL_MEM();
                } else {
                    memcpy(&ctx->FltSave.XmmRegisters[modrm.rm], tmp, 16);
                }
            }
            ctx->Rip = next_rip;
            return MGF_STEP_OK;
        }

        if ((op2 == 0x28 || op2 == 0x29) && !has_f2 && !has_f3) {
            if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
            uint64_t next_rip = ctx->Rip + modrm.len;
            uint8_t tmp[16];
            if (modrm.is_mem && (finalize_ea(&modrm, next_rip) & 15u) != 0) FAIL_MEM(); /* #GP alignment */
            if (op2 == 0x28) {
                if (modrm.is_mem) {
                    if (!safe_read(guard, finalize_ea(&modrm, next_rip), tmp, 16)) FAIL_MEM();
                } else {
                    memcpy(tmp, &ctx->FltSave.XmmRegisters[modrm.rm], 16);
                }
                memcpy(&ctx->FltSave.XmmRegisters[modrm.reg], tmp, 16);
            } else {
                memcpy(tmp, &ctx->FltSave.XmmRegisters[modrm.reg], 16);
                if (modrm.is_mem) {
                    if (!safe_write(guard, finalize_ea(&modrm, next_rip), tmp, 16)) FAIL_MEM();
                } else {
                    memcpy(&ctx->FltSave.XmmRegisters[modrm.rm], tmp, 16);
                }
            }
            ctx->Rip = next_rip;
            return MGF_STEP_OK;
        }

        if ((op2 == 0x6f || op2 == 0x7f) && ((has_66 && !has_f3 && !has_f2) || (has_f3 && !has_66 && !has_f2))) {
            if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
            uint64_t next_rip = ctx->Rip + modrm.len;
            uint8_t tmp[16];
            if (has_66 && modrm.is_mem && (finalize_ea(&modrm, next_rip) & 15u) != 0) FAIL_MEM(); /* movdqa */
            if (op2 == 0x6f) {
                if (modrm.is_mem) {
                    if (!safe_read(guard, finalize_ea(&modrm, next_rip), tmp, 16)) FAIL_MEM();
                } else {
                    memcpy(tmp, &ctx->FltSave.XmmRegisters[modrm.rm], 16);
                }
                memcpy(&ctx->FltSave.XmmRegisters[modrm.reg], tmp, 16);
            } else {
                memcpy(tmp, &ctx->FltSave.XmmRegisters[modrm.reg], 16);
                if (modrm.is_mem) {
                    if (!safe_write(guard, finalize_ea(&modrm, next_rip), tmp, 16)) FAIL_MEM();
                } else {
                    memcpy(&ctx->FltSave.XmmRegisters[modrm.rm], tmp, 16);
                }
            }
            ctx->Rip = next_rip;
            return MGF_STEP_OK;
        }

        /* xorps (0f 57), xorpd (66 0f 57), pxor (66 0f ef) */
        if ((op2 == 0x57 && !has_f2 && !has_f3) || (op2 == 0xef && has_66 && !has_f2 && !has_f3)) {
            if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
            uint64_t next_rip = ctx->Rip + modrm.len;
            uint64_t src[2], dst[2];
            if (modrm.is_mem) {
                uintptr_t ea = finalize_ea(&modrm, next_rip);
                if ((ea & 15u) != 0) FAIL_MEM(); /* 16-byte alignment required for xorps/pxor mem */
                if (!safe_read(guard, ea, src, 16)) FAIL_MEM();
            } else {
                memcpy(src, &ctx->FltSave.XmmRegisters[modrm.rm], 16);
            }
            memcpy(dst, &ctx->FltSave.XmmRegisters[modrm.reg], 16);
            dst[0] ^= src[0];
            dst[1] ^= src[1];
            memcpy(&ctx->FltSave.XmmRegisters[modrm.reg], dst, 16);
            ctx->Rip = next_rip;
            return MGF_STEP_OK;
        }

        /* movd/movq xmm, r/m (66 0f 6e) and movd/movq r/m, xmm (66 0f 7e) */
        if ((op2 == 0x6e || op2 == 0x7e) && has_66 && !has_f2 && !has_f3) {
            if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
            uint64_t next_rip = ctx->Rip + modrm.len;
            unsigned gpr_w = (rex & 8u) ? 8u : 4u;
            if (op2 == 0x6e) {
                uint64_t val = 0;
                if (!read_rm(ctx, guard, &modrm, next_rip, gpr_w, has_rex, &val)) FAIL_MEM();
                uint64_t vec[2] = { gpr_w == 8 ? val : (uint32_t)val, 0 };
                memcpy(&ctx->FltSave.XmmRegisters[modrm.reg], vec, 16);
            } else {
                uint64_t val = ctx->FltSave.XmmRegisters[modrm.reg].Low;
                if (!write_rm(ctx, guard, &modrm, next_rip, gpr_w, has_rex, val)) FAIL_MEM();
            }
            ctx->Rip = next_rip;
            return MGF_STEP_OK;
        }

        /* pshufd xmm, xmm/m128, imm8 (66 0f 70 /r ib) */
        if (op2 == 0x70 && has_66 && !has_f2 && !has_f3) {
            if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
            if (modrm.len + 1 > max_len) FAIL_MEM();
            uint64_t next_rip = ctx->Rip + modrm.len + 1;
            uint8_t imm = code[modrm.len];
            uint32_t src[4], dst[4];
            if (modrm.is_mem) {
                uintptr_t ea = finalize_ea(&modrm, next_rip);
                if ((ea & 15u) != 0) FAIL_MEM(); /* 16-byte alignment required for pshufd mem */
                if (!safe_read(guard, ea, src, 16)) FAIL_MEM();
            } else {
                memcpy(src, &ctx->FltSave.XmmRegisters[modrm.rm], 16);
            }
            dst[0] = src[(imm >> 0) & 3u];
            dst[1] = src[(imm >> 2) & 3u];
            dst[2] = src[(imm >> 4) & 3u];
            dst[3] = src[(imm >> 6) & 3u];
            memcpy(&ctx->FltSave.XmmRegisters[modrm.reg], dst, 16);
            ctx->Rip = next_rip;
            return MGF_STEP_OK;
        }

        FAIL_UNSUP();
    }

    /* Reject F2/F3 on scalar 1-byte opcodes (except pause/rep nop 0xf3 0x90). */
    if (has_f2 || (has_f3 && (op != 0x90 || has_lock))) FAIL_UNSUP();

    /* Only permit GS segment override on read-only mov r, gs:[m] (TEB/TLS loads). */
    if (has_gs && (has_lock || (op != 0x8a && op != 0x8b)))
        FAIL_UNSUP();

    /* Only permit LOCK on supported memory read-modify-write 1-byte opcodes. */
    if (has_lock &&
        op != 0x00 && op != 0x01 && op != 0x08 && op != 0x09 &&
        op != 0x20 && op != 0x21 && op != 0x28 && op != 0x29 &&
        op != 0x30 && op != 0x31 && op != 0x80 && op != 0x81 &&
        op != 0x83 && op != 0x86 && op != 0x87 && op != 0xfe && op != 0xff)
        FAIL_UNSUP();

    /* --- Single-byte opcodes (dense switch enables O(1) jump-table dispatch) --- */
    switch (op) {
    /* nop (90, 66 90, f3 90) and xchg rAX, r (91..97, 41 90) */
    case 0x90: case 0x91: case 0x92: case 0x93:
    case 0x94: case 0x95: case 0x96: case 0x97: {
        if (op == 0x90 && !(rex & 1u)) {
            ctx->Rip += pos;
            return MGF_STEP_OK;
        }
        if (has_f3) FAIL_UNSUP();
        unsigned reg = (op & 7u) | ((rex & 1u) ? 8u : 0u);
        uint64_t a = read_gpr(ctx, 0, width, has_rex);
        uint64_t b = read_gpr(ctx, reg, width, has_rex);
        write_gpr(ctx, 0, width, has_rex, b);
        write_gpr(ctx, reg, width, has_rex, a);
        ctx->Rip += pos;
        return MGF_STEP_OK;
    }

    /* Standard ALU family: add(00) or(08) adc(10) sbb(18) and(20) sub(28) xor(30) cmp(38) */
    case 0x00: case 0x01: case 0x02: case 0x03: case 0x04: case 0x05:
    case 0x08: case 0x09: case 0x0a: case 0x0b: case 0x0c: case 0x0d:
    case 0x10: case 0x11: case 0x12: case 0x13: case 0x14: case 0x15:
    case 0x18: case 0x19: case 0x1a: case 0x1b: case 0x1c: case 0x1d:
    case 0x20: case 0x21: case 0x22: case 0x23: case 0x24: case 0x25:
    case 0x28: case 0x29: case 0x2a: case 0x2b: case 0x2c: case 0x2d:
    case 0x30: case 0x31: case 0x32: case 0x33: case 0x34: case 0x35:
    case 0x38: case 0x39: case 0x3a: case 0x3b: case 0x3c: case 0x3d: {
        unsigned alu = (op >> 3) & 7u;
        unsigned form = op & 7u;
        uint32_t new_flags = ctx->EFlags;
        uint64_t res = 0;

        if (form == 4) { /* alu AL, imm8 */
            if (pos + 1 > max_len) FAIL_MEM();
            uint64_t lhs = read_gpr(ctx, 0, 1, 0);
            exec_alu_binary(alu, 1, lhs, code[pos], ctx->EFlags, &res, &new_flags);
            if (alu != ALU_CMP) write_gpr(ctx, 0, 1, 0, res);
            ctx->EFlags = new_flags;
            ctx->Rip += pos + 1;
            return MGF_STEP_OK;
        }
        if (form == 5) { /* alu rAX, imm16/32 */
            unsigned imm_w = (width == 2) ? 2u : 4u;
            if (pos + imm_w > max_len) FAIL_MEM();
            uint64_t imm = 0;
            if (imm_w == 2) {
                uint16_t v16; memcpy(&v16, code + pos, 2); imm = v16;
            } else {
                int32_t v32; memcpy(&v32, code + pos, 4); imm = (uint64_t)(int64_t)v32;
            }
            uint64_t lhs = read_gpr(ctx, 0, width, has_rex);
            exec_alu_binary(alu, width, lhs, imm, ctx->EFlags, &res, &new_flags);
            if (alu != ALU_CMP) write_gpr(ctx, 0, width, has_rex, res);
            ctx->EFlags = new_flags;
            ctx->Rip += pos + imm_w;
            return MGF_STEP_OK;
        }

        if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
        uint64_t next_rip = ctx->Rip + modrm.len;
        unsigned op_w = (form == 0 || form == 2) ? 1u : width;

        if (form == 0 || form == 1) { /* alu r/m, r */
            uint64_t rhs = read_gpr(ctx, modrm.reg, op_w, has_rex);
            if (has_lock) {
                if (!modrm.is_mem || alu == ALU_ADC || alu == ALU_SBB || alu == ALU_CMP)
                    FAIL_UNSUP();
                uintptr_t ea = finalize_ea(&modrm, next_rip);
                if (!mem_guard_check_range(guard, ea, op_w, 1, 0)) FAIL_MEM();
                exec_lock_alu_mem(alu, op_w, ea, rhs, ctx->EFlags, &new_flags);
            } else {
                uint64_t lhs = 0;
                if (!read_rm(ctx, guard, &modrm, next_rip, op_w, has_rex, &lhs)) FAIL_MEM();
                exec_alu_binary(alu, op_w, lhs, rhs, ctx->EFlags, &res, &new_flags);
                if (alu != ALU_CMP && !write_rm(ctx, guard, &modrm, next_rip, op_w, has_rex, res)) FAIL_MEM();
            }
        } else { /* alu r, r/m */
            if (has_lock) FAIL_UNSUP();
            uint64_t rhs = 0;
            if (!read_rm(ctx, guard, &modrm, next_rip, op_w, has_rex, &rhs)) FAIL_MEM();
            uint64_t lhs = read_gpr(ctx, modrm.reg, op_w, has_rex);
            exec_alu_binary(alu, op_w, lhs, rhs, ctx->EFlags, &res, &new_flags);
            if (alu != ALU_CMP) write_gpr(ctx, modrm.reg, op_w, has_rex, res);
        }
        ctx->EFlags = new_flags;
        ctx->Rip = next_rip;
        return MGF_STEP_OK;
    }

    /* push r64 (50..57) and pop r64 (58..5f) */
    case 0x50: case 0x51: case 0x52: case 0x53:
    case 0x54: case 0x55: case 0x56: case 0x57: {
        if (has_66) FAIL_UNSUP();
        unsigned reg = (op & 7u) | ((rex & 1u) ? 8u : 0u);
        uint64_t val = *gpr_slot(ctx, reg);
        uint64_t new_rsp = ctx->Rsp - 8;
        if (!safe_write(guard, (uintptr_t)new_rsp, &val, 8)) FAIL_MEM();
        ctx->Rsp = new_rsp;
        ctx->Rip += pos;
        return MGF_STEP_OK;
    }
    case 0x58: case 0x59: case 0x5a: case 0x5b:
    case 0x5c: case 0x5d: case 0x5e: case 0x5f: {
        if (has_66) FAIL_UNSUP();
        unsigned reg = (op & 7u) | ((rex & 1u) ? 8u : 0u);
        uint64_t val = 0;
        if (!safe_read(guard, (uintptr_t)ctx->Rsp, &val, 8)) FAIL_MEM();
        ctx->Rsp += 8;
        *gpr_slot(ctx, reg) = val;
        ctx->Rip += pos;
        return MGF_STEP_OK;
    }

    /* movsxd r, r/m32 (63) */
    case 0x63: {
        if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
        uint64_t next_rip = ctx->Rip + modrm.len;
        uint64_t raw = 0;
        unsigned src_w = (width == 2) ? 2u : 4u;
        if (!read_rm(ctx, guard, &modrm, next_rip, src_w, has_rex, &raw)) FAIL_MEM();
        uint64_t val = (width == 8) ? (uint64_t)(int64_t)(int32_t)raw : raw;
        write_gpr(ctx, modrm.reg, width, has_rex, val);
        ctx->Rip = next_rip;
        return MGF_STEP_OK;
    }

    /* push imm32 (68) and push imm8 (6a) */
    case 0x68: case 0x6a: {
        if (has_66) FAIL_UNSUP();
        unsigned imm_w = (op == 0x6a) ? 1u : 4u;
        if (pos + imm_w > max_len) FAIL_MEM();
        uint64_t val;
        if (imm_w == 1) val = (uint64_t)(int64_t)(int8_t)code[pos];
        else { int32_t v32; memcpy(&v32, code + pos, 4); val = (uint64_t)(int64_t)v32; }
        uint64_t new_rsp = ctx->Rsp - 8;
        if (!safe_write(guard, (uintptr_t)new_rsp, &val, 8)) FAIL_MEM();
        ctx->Rsp = new_rsp;
        ctx->Rip += pos + imm_w;
        return MGF_STEP_OK;
    }

    /* imul r, r/m, imm32 (69) and imul r, r/m, imm8 (6b) */
    case 0x69: case 0x6b: {
        if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
        unsigned imm_w = (op == 0x6b) ? 1u : (width == 2 ? 2u : 4u);
        if (modrm.len + imm_w > max_len) FAIL_MEM();
        uint64_t next_rip = ctx->Rip + modrm.len + imm_w;
        uint64_t lhs = 0, rhs = 0, res = 0;
        if (!read_rm(ctx, guard, &modrm, next_rip, width, has_rex, &lhs)) FAIL_MEM();
        if (imm_w == 1) rhs = (uint64_t)(int64_t)(int8_t)code[modrm.len];
        else if (imm_w == 2) { int16_t v16; memcpy(&v16, code + modrm.len, 2); rhs = (uint64_t)(int64_t)v16; }
        else { int32_t v32; memcpy(&v32, code + modrm.len, 4); rhs = (uint64_t)(int64_t)v32; }
        uint32_t new_flags = ctx->EFlags;
        exec_imul_trunc(width, lhs, rhs, ctx->EFlags, &res, &new_flags);
        write_gpr(ctx, modrm.reg, width, has_rex, res);
        ctx->EFlags = new_flags;
        ctx->Rip = next_rip;
        return MGF_STEP_OK;
    }

    /* jcc rel8 (70..7f) */
    case 0x70: case 0x71: case 0x72: case 0x73:
    case 0x74: case 0x75: case 0x76: case 0x77:
    case 0x78: case 0x79: case 0x7a: case 0x7b:
    case 0x7c: case 0x7d: case 0x7e: case 0x7f: {
        if (has_66) FAIL_UNSUP();
        if (pos + 1 > max_len) FAIL_MEM();
        int8_t rel8 = (int8_t)code[pos];
        uint64_t next_rip = ctx->Rip + pos + 1;
        ctx->Rip = eval_cc(op & 0x0fu, ctx->EFlags) ? (uint64_t)((int64_t)next_rip + rel8) : next_rip;
        return MGF_STEP_OK;
    }

    /* Group 1 ALU r/m, imm (80, 81, 83) */
    case 0x80: case 0x81: case 0x83: {
        if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
        unsigned op_w = (op == 0x80) ? 1u : width;
        unsigned imm_w = (op == 0x80 || op == 0x83) ? 1u : (width == 2 ? 2u : 4u);
        if (modrm.len + imm_w > max_len) FAIL_MEM();
        uint64_t next_rip = ctx->Rip + modrm.len + imm_w;
        uint64_t lhs = 0, rhs = 0, res = 0;
        if (op == 0x80) rhs = code[modrm.len];
        else if (op == 0x83) rhs = (uint64_t)(int64_t)(int8_t)code[modrm.len];
        else if (imm_w == 2) { uint16_t v16; memcpy(&v16, code + modrm.len, 2); rhs = v16; }
        else { int32_t v32; memcpy(&v32, code + modrm.len, 4); rhs = (uint64_t)(int64_t)v32; }
        unsigned alu = modrm.reg & 7u;
        uint32_t new_flags = ctx->EFlags;
        if (has_lock) {
            if (!modrm.is_mem || alu == ALU_ADC || alu == ALU_SBB || alu == ALU_CMP)
                FAIL_UNSUP();
            uintptr_t ea = finalize_ea(&modrm, next_rip);
            if (!mem_guard_check_range(guard, ea, op_w, 1, 0)) FAIL_MEM();
            exec_lock_alu_mem(alu, op_w, ea, rhs, ctx->EFlags, &new_flags);
        } else {
            if (!read_rm(ctx, guard, &modrm, next_rip, op_w, has_rex, &lhs)) FAIL_MEM();
            exec_alu_binary(alu, op_w, lhs, rhs, ctx->EFlags, &res, &new_flags);
            if (alu != ALU_CMP && !write_rm(ctx, guard, &modrm, next_rip, op_w, has_rex, res)) FAIL_MEM();
        }
        ctx->EFlags = new_flags;
        ctx->Rip = next_rip;
        return MGF_STEP_OK;
    }

    /* xchg r/m, r (86, 87; memory form is implicitly atomic even without LOCK) */
    case 0x86: case 0x87: {
        if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
        if (has_lock && !modrm.is_mem) FAIL_UNSUP();
        uint64_t next_rip = ctx->Rip + modrm.len;
        unsigned op_w = (op == 0x86) ? 1u : width;
        uint64_t reg_val = read_gpr(ctx, modrm.reg, op_w, has_rex);
        if (modrm.is_mem) {
            uintptr_t ea = finalize_ea(&modrm, next_rip);
            if (!mem_guard_check_range(guard, ea, op_w, 1, 0)) FAIL_MEM();
            uint64_t old_mem = exec_xchg_mem(op_w, ea, reg_val);
            write_gpr(ctx, modrm.reg, op_w, has_rex, old_mem);
        } else {
            uint64_t rm_val = read_gpr(ctx, modrm.rm, op_w, has_rex);
            write_gpr(ctx, modrm.reg, op_w, has_rex, rm_val);
            write_gpr(ctx, modrm.rm, op_w, has_rex, reg_val);
        }
        ctx->Rip = next_rip;
        return MGF_STEP_OK;
    }

    /* test r/m, r (84, 85) */
    case 0x84: case 0x85: {
        if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
        uint64_t next_rip = ctx->Rip + modrm.len;
        unsigned op_w = (op == 0x84) ? 1u : width;
        uint64_t lhs = 0, unused = 0;
        if (!read_rm(ctx, guard, &modrm, next_rip, op_w, has_rex, &lhs)) FAIL_MEM();
        uint64_t rhs = read_gpr(ctx, modrm.reg, op_w, has_rex);
        uint32_t new_flags = ctx->EFlags;
        exec_alu_binary(ALU_TEST, op_w, lhs, rhs, ctx->EFlags, &unused, &new_flags);
        ctx->EFlags = new_flags;
        ctx->Rip = next_rip;
        return MGF_STEP_OK;
    }

    /* mov r/m, r (88, 89) and mov r, r/m (8a, 8b; also supports read-only gs:[m] TEB/TLS loads) */
    case 0x88: case 0x89: case 0x8a: case 0x8b: {
        if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
        uint64_t next_rip = ctx->Rip + modrm.len;
        unsigned op_w = (op == 0x88 || op == 0x8a) ? 1u : width;
        if (has_gs) {
#if defined(_WIN32)
            /* Permit read-only loads from the committed first 4 KB of the thread's %gs block. */
            if (!modrm.is_mem || modrm.is_rip_rel || modrm.ea + op_w > 0x1000u) FAIL_UNSUP();
            uint64_t val = exec_gs_read(op_w, modrm.ea);
            write_gpr(ctx, modrm.reg, op_w, has_rex, val);
            ctx->Rip = next_rip;
            return MGF_STEP_OK;
#else
            FAIL_UNSUP();
#endif
        }
        if (op == 0x88 || op == 0x89) {
            uint64_t val = read_gpr(ctx, modrm.reg, op_w, has_rex);
            if (!write_rm(ctx, guard, &modrm, next_rip, op_w, has_rex, val)) FAIL_MEM();
        } else {
            uint64_t val = 0;
            if (!read_rm(ctx, guard, &modrm, next_rip, op_w, has_rex, &val)) FAIL_MEM();
            write_gpr(ctx, modrm.reg, op_w, has_rex, val);
        }
        ctx->Rip = next_rip;
        return MGF_STEP_OK;
    }

    /* lea r, m (8d) */
    case 0x8d: {
        if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
        if (!modrm.is_mem) FAIL_UNSUP();
        uint64_t next_rip = ctx->Rip + modrm.len;
        uintptr_t ea = finalize_ea(&modrm, next_rip);
        write_gpr(ctx, modrm.reg, width, has_rex, (uint64_t)ea);
        ctx->Rip = next_rip;
        return MGF_STEP_OK;
    }

    /* pop r/m64 (8f /0) */
    case 0x8f: {
        if (has_66) FAIL_UNSUP();
        if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
        if ((modrm.reg & 7u) != 0) FAIL_UNSUP();
        uint64_t next_rip = ctx->Rip + modrm.len;
        uint64_t val = 0;
        if (!safe_read(guard, (uintptr_t)ctx->Rsp, &val, 8)) FAIL_MEM();
        /* Re-decode EA if memory operand uses RSP, since x86 pops RSP before computing EA. */
        uint64_t saved_rsp = ctx->Rsp;
        ctx->Rsp = saved_rsp + 8;
        if (modrm.is_mem && !decode_modrm(code, pos, max_len, rex, ctx, &modrm)) {
            ctx->Rsp = saved_rsp;
            FAIL_MEM();
        }
        if (!write_rm(ctx, guard, &modrm, next_rip, 8, has_rex, val)) {
            ctx->Rsp = saved_rsp;
            FAIL_MEM();
        }
        ctx->Rip = next_rip;
        return MGF_STEP_OK;
    }

    /* cbw/cwde/cdqe (98) and cwd/cdq/cqo (99) */
    case 0x98: {
        if (width == 8) ctx->Rax = (uint64_t)(int64_t)(int32_t)ctx->Rax;
        else if (width == 4) ctx->Rax = (uint32_t)(int32_t)(int16_t)ctx->Rax;
        else write_gpr(ctx, 0, 2, has_rex, (uint16_t)(int16_t)(int8_t)ctx->Rax);
        ctx->Rip += pos;
        return MGF_STEP_OK;
    }
    case 0x99: {
        if (width == 8) ctx->Rdx = ((int64_t)ctx->Rax < 0) ? ~(uint64_t)0 : 0;
        else if (width == 4) ctx->Rdx = ((int32_t)ctx->Rax < 0) ? 0xffffffffu : 0;
        else write_gpr(ctx, 2, 2, has_rex, ((int16_t)ctx->Rax < 0) ? 0xffffu : 0);
        ctx->Rip += pos;
        return MGF_STEP_OK;
    }

    /* test AL, imm8 (a8) and test rAX, imm16/32 (a9) */
    case 0xa8: case 0xa9: {
        unsigned op_w = (op == 0xa8) ? 1u : width;
        unsigned imm_w = (op == 0xa8) ? 1u : (width == 2 ? 2u : 4u);
        if (pos + imm_w > max_len) FAIL_MEM();
        uint64_t imm = 0, unused = 0;
        if (imm_w == 1) imm = code[pos];
        else if (imm_w == 2) { uint16_t v16; memcpy(&v16, code + pos, 2); imm = v16; }
        else { int32_t v32; memcpy(&v32, code + pos, 4); imm = (uint64_t)(int64_t)v32; }
        uint32_t new_flags = ctx->EFlags;
        exec_alu_binary(ALU_TEST, op_w, read_gpr(ctx, 0, op_w, has_rex), imm, ctx->EFlags, &unused, &new_flags);
        ctx->EFlags = new_flags;
        ctx->Rip += pos + imm_w;
        return MGF_STEP_OK;
    }

    /* mov r8, imm8 (b0..b7) */
    case 0xb0: case 0xb1: case 0xb2: case 0xb3:
    case 0xb4: case 0xb5: case 0xb6: case 0xb7: {
        if (pos + 1 > max_len) FAIL_MEM();
        unsigned reg = (op & 7u) | ((rex & 1u) ? 8u : 0u);
        write_gpr(ctx, reg, 1, has_rex, code[pos]);
        ctx->Rip += pos + 1;
        return MGF_STEP_OK;
    }

    /* mov r16/32/64, imm16/32/64 (b8..bf) */
    case 0xb8: case 0xb9: case 0xba: case 0xbb:
    case 0xbc: case 0xbd: case 0xbe: case 0xbf: {
        if (pos + width > max_len) FAIL_MEM();
        unsigned reg = (op & 7u) | ((rex & 1u) ? 8u : 0u);
        uint64_t val = 0;
        memcpy(&val, code + pos, width);
        write_gpr(ctx, reg, width, has_rex, val);
        ctx->Rip += pos + width;
        return MGF_STEP_OK;
    }

    /* Shifts/rotates: c0/c1 (imm8), d0/d1 (by 1), d2/d3 (by CL); /0=rol, /1=ror, /4=shl, /5=shr, /7=sar */
    case 0xc0: case 0xc1: case 0xd0: case 0xd1: case 0xd2: case 0xd3: {
        if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
        unsigned kind = modrm.reg & 7u;
        if (kind != 0 && kind != 1 && kind != 4 && kind != 5 && kind != 7) FAIL_UNSUP();
        unsigned op_w = (op == 0xc0 || op == 0xd0 || op == 0xd2) ? 1u : width;
        unsigned extra = (op == 0xc0 || op == 0xc1) ? 1u : 0u;
        if (modrm.len + extra > max_len) FAIL_MEM();
        uint64_t next_rip = ctx->Rip + modrm.len + extra;
        uint64_t val = 0, res = 0;
        if (!read_rm(ctx, guard, &modrm, next_rip, op_w, has_rex, &val)) FAIL_MEM();
        int is_cl = (op == 0xd2 || op == 0xd3);
        uint8_t count = is_cl ? (uint8_t)(ctx->Rcx & 0xffu)
                              : (extra ? code[modrm.len] : 1u);
        uint32_t new_flags = ctx->EFlags;
        exec_shift(kind, op_w, val, count, is_cl, ctx->EFlags, &res, &new_flags);
        if (!write_rm(ctx, guard, &modrm, next_rip, op_w, has_rex, res)) FAIL_MEM();
        ctx->EFlags = new_flags;
        ctx->Rip = next_rip;
        return MGF_STEP_OK;
    }

    /* ret (c3) and ret imm16 (c2) */
    case 0xc2: case 0xc3: {
        if (has_66) FAIL_UNSUP();
        uint16_t pop_extra = 0;
        if (op == 0xc2) {
            if (pos + 2 > max_len) FAIL_MEM();
            memcpy(&pop_extra, code + pos, 2);
        }
        uint64_t ret_addr = 0;
        if (!safe_read(guard, (uintptr_t)ctx->Rsp, &ret_addr, 8)) FAIL_MEM();
        ctx->Rsp += 8u + pop_extra;
        ctx->Rip = ret_addr;
        return MGF_STEP_OK;
    }

    /* mov r/m, imm (c6 /0, c7 /0) */
    case 0xc6: case 0xc7: {
        if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
        if ((modrm.reg & 7u) != 0) FAIL_UNSUP();
        unsigned op_w = (op == 0xc6) ? 1u : width;
        unsigned imm_w = (op == 0xc6) ? 1u : (width == 2 ? 2u : 4u);
        if (modrm.len + imm_w > max_len) FAIL_MEM();
        uint64_t next_rip = ctx->Rip + modrm.len + imm_w;
        uint64_t imm = 0;
        if (imm_w == 1) imm = code[modrm.len];
        else if (imm_w == 2) { uint16_t v16; memcpy(&v16, code + modrm.len, 2); imm = v16; }
        else { int32_t v32; memcpy(&v32, code + modrm.len, 4); imm = (uint64_t)(int64_t)v32; }
        if (!write_rm(ctx, guard, &modrm, next_rip, op_w, has_rex, imm)) FAIL_MEM();
        ctx->Rip = next_rip;
        return MGF_STEP_OK;
    }

    /* call rel32 (e8) */
    case 0xe8: {
        if (has_66) FAIL_UNSUP();
        if (pos + 4 > max_len) FAIL_MEM();
        int32_t rel32;
        memcpy(&rel32, code + pos, 4);
        uint64_t next_rip = ctx->Rip + pos + 4;
        uintptr_t target = (uintptr_t)((int64_t)next_rip + rel32);
        uint8_t first = 0;
        if (!safe_read_exec(guard, target, &first, 1)) FAIL_MEM();
        if (mgf_x64_is_guaranteed_ud(first, legacy_d5)) {
            uint64_t new_rsp = ctx->Rsp - 8;
            if (!safe_write(guard, (uintptr_t)new_rsp, &next_rip, 8)) FAIL_MEM();
            ctx->Rsp = new_rsp;
            ctx->Rip = target;
            return MGF_STEP_OK;
        }
        if (out_target) *out_target = target;
        ctx->Rip = next_rip;
        return MGF_STEP_CALL_NATIVE;
    }

    /* jmp rel32 (e9) and jmp rel8 (eb) */
    case 0xe9: case 0xeb: {
        if (has_66) FAIL_UNSUP();
        unsigned imm_w = (op == 0xeb) ? 1u : 4u;
        if (pos + imm_w > max_len) FAIL_MEM();
        int64_t rel;
        if (imm_w == 1) rel = (int8_t)code[pos];
        else { int32_t v32; memcpy(&v32, code + pos, 4); rel = v32; }
        ctx->Rip = (uint64_t)((int64_t)(ctx->Rip + pos + imm_w) + rel);
        return MGF_STEP_OK;
    }

    /* Group 3: f6 (8-bit) and f7 (16/32/64-bit): test, not, neg, mul, imul, div, idiv */
    case 0xf6: case 0xf7: {
        if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
        unsigned subop = modrm.reg & 7u;
        unsigned op_w = (op == 0xf6) ? 1u : width;

        if (subop == 0 || subop == 1) { /* test r/m, imm */
            unsigned imm_w = (op == 0xf6) ? 1u : (width == 2 ? 2u : 4u);
            if (modrm.len + imm_w > max_len) FAIL_MEM();
            uint64_t next_rip = ctx->Rip + modrm.len + imm_w;
            uint64_t lhs = 0, imm = 0, unused = 0;
            if (!read_rm(ctx, guard, &modrm, next_rip, op_w, has_rex, &lhs)) FAIL_MEM();
            if (imm_w == 1) imm = code[modrm.len];
            else if (imm_w == 2) { uint16_t v16; memcpy(&v16, code + modrm.len, 2); imm = v16; }
            else { int32_t v32; memcpy(&v32, code + modrm.len, 4); imm = (uint64_t)(int64_t)v32; }
            uint32_t new_flags = ctx->EFlags;
            exec_alu_binary(ALU_TEST, op_w, lhs, imm, ctx->EFlags, &unused, &new_flags);
            ctx->EFlags = new_flags;
            ctx->Rip = next_rip;
            return MGF_STEP_OK;
        }
        if (subop == 2) { /* not r/m (flags untouched) */
            uint64_t next_rip = ctx->Rip + modrm.len;
            uint64_t val = 0;
            if (!read_rm(ctx, guard, &modrm, next_rip, op_w, has_rex, &val)) FAIL_MEM();
            if (!write_rm(ctx, guard, &modrm, next_rip, op_w, has_rex, ~val)) FAIL_MEM();
            ctx->Rip = next_rip;
            return MGF_STEP_OK;
        }
        if (subop == 3) { /* neg r/m */
            uint64_t next_rip = ctx->Rip + modrm.len;
            uint64_t val = 0, res = 0;
            if (!read_rm(ctx, guard, &modrm, next_rip, op_w, has_rex, &val)) FAIL_MEM();
            uint32_t new_flags = ctx->EFlags;
            exec_neg(op_w, val, ctx->EFlags, &res, &new_flags);
            if (!write_rm(ctx, guard, &modrm, next_rip, op_w, has_rex, res)) FAIL_MEM();
            ctx->EFlags = new_flags;
            ctx->Rip = next_rip;
            return MGF_STEP_OK;
        }
        if (subop == 4 || subop == 5) { /* 1-operand mul / imul */
            uint64_t next_rip = ctx->Rip + modrm.len;
            uint64_t rhs = 0;
            if (!read_rm(ctx, guard, &modrm, next_rip, op_w, has_rex, &rhs)) FAIL_MEM();
            uint64_t rax = ctx->Rax, rdx = ctx->Rdx;
            uint64_t seed = seed_host_flags(ctx->EFlags), obs = seed;
            if (subop == 4) {
                if (op_w == 8)
                    __asm__ volatile("pushq %[seed]; popfq; mulq %[rhs]; pushfq; popq %[obs]"
                                     : "+a"(rax), "=d"(rdx), [obs] "=&r"(obs)
                                     : [rhs] "r"(rhs), [seed] "r"(seed) : "cc", "memory");
                else if (op_w == 4)
                    __asm__ volatile("pushq %[seed]; popfq; mull %k[rhs]; pushfq; popq %[obs]"
                                     : "+a"(rax), "=d"(rdx), [obs] "=&r"(obs)
                                     : [rhs] "r"(rhs), [seed] "r"(seed) : "cc", "memory");
                else if (op_w == 2)
                    __asm__ volatile("pushq %[seed]; popfq; mulw %w[rhs]; pushfq; popq %[obs]"
                                     : "+a"(rax), "=d"(rdx), [obs] "=&r"(obs)
                                     : [rhs] "r"(rhs), [seed] "r"(seed) : "cc", "memory");
                else
                    __asm__ volatile("pushq %[seed]; popfq; mulb %b[rhs]; pushfq; popq %[obs]"
                                     : "+a"(rax), [obs] "=&r"(obs)
                                     : [rhs] "q"(rhs), [seed] "r"(seed) : "cc", "memory");
            } else {
                if (op_w == 8)
                    __asm__ volatile("pushq %[seed]; popfq; imulq %[rhs]; pushfq; popq %[obs]"
                                     : "+a"(rax), "=d"(rdx), [obs] "=&r"(obs)
                                     : [rhs] "r"(rhs), [seed] "r"(seed) : "cc", "memory");
                else if (op_w == 4)
                    __asm__ volatile("pushq %[seed]; popfq; imull %k[rhs]; pushfq; popq %[obs]"
                                     : "+a"(rax), "=d"(rdx), [obs] "=&r"(obs)
                                     : [rhs] "r"(rhs), [seed] "r"(seed) : "cc", "memory");
                else if (op_w == 2)
                    __asm__ volatile("pushq %[seed]; popfq; imulw %w[rhs]; pushfq; popq %[obs]"
                                     : "+a"(rax), "=d"(rdx), [obs] "=&r"(obs)
                                     : [rhs] "r"(rhs), [seed] "r"(seed) : "cc", "memory");
                else
                    __asm__ volatile("pushq %[seed]; popfq; imulb %b[rhs]; pushfq; popq %[obs]"
                                     : "+a"(rax), [obs] "=&r"(obs)
                                     : [rhs] "q"(rhs), [seed] "r"(seed) : "cc", "memory");
            }
            if (op_w == 1) write_gpr(ctx, 0, 2, 0, rax);
            else {
                write_gpr(ctx, 0, op_w, has_rex, rax);
                write_gpr(ctx, 2, op_w, has_rex, rdx);
            }
            ctx->EFlags = merge_arith_flags(ctx->EFlags, obs);
            ctx->Rip = next_rip;
            return MGF_STEP_OK;
        }
        if (subop == 6 || subop == 7) { /* div / idiv: pre-check #DE before executing hardware div */
            uint64_t next_rip = ctx->Rip + modrm.len;
            uint64_t div = 0;
            if (!read_rm(ctx, guard, &modrm, next_rip, op_w, has_rex, &div)) FAIL_MEM();
            if (div == 0) FAIL_DIV();
            uint64_t seed = seed_host_flags(ctx->EFlags), obs = seed;

            if (subop == 6) { /* unsigned div */
                if (op_w == 8) {
                    if (ctx->Rdx >= div) FAIL_DIV();
                    uint64_t q = ctx->Rax, r = ctx->Rdx;
                    __asm__ volatile("pushq %[seed]; popfq; divq %[d]; pushfq; popq %[obs]"
                                     : "+a"(q), "+d"(r), [obs] "=&r"(obs)
                                     : [d] "r"(div), [seed] "r"(seed) : "cc", "memory");
                    ctx->Rax = q; ctx->Rdx = r;
                } else if (op_w == 4) {
                    if ((uint32_t)ctx->Rdx >= (uint32_t)div) FAIL_DIV();
                    uint32_t q = (uint32_t)ctx->Rax, r = (uint32_t)ctx->Rdx, d = (uint32_t)div;
                    __asm__ volatile("pushq %[seed]; popfq; divl %[d]; pushfq; popq %[obs]"
                                     : "+a"(q), "+d"(r), [obs] "=&r"(obs)
                                     : [d] "r"(d), [seed] "r"(seed) : "cc", "memory");
                    ctx->Rax = q; ctx->Rdx = r;
                } else if (op_w == 2) {
                    if ((uint16_t)ctx->Rdx >= (uint16_t)div) FAIL_DIV();
                    uint16_t q = (uint16_t)ctx->Rax, r = (uint16_t)ctx->Rdx, d = (uint16_t)div;
                    __asm__ volatile("pushq %[seed]; popfq; divw %[d]; pushfq; popq %[obs]"
                                     : "+a"(q), "+d"(r), [obs] "=&r"(obs)
                                     : [d] "r"(d), [seed] "r"(seed) : "cc", "memory");
                    write_gpr(ctx, 0, 2, has_rex, q);
                    write_gpr(ctx, 2, 2, has_rex, r);
                } else {
                    uint16_t ax = (uint16_t)ctx->Rax;
                    uint8_t d = (uint8_t)div;
                    if ((ax >> 8) >= d) FAIL_DIV();
                    __asm__ volatile("pushq %[seed]; popfq; divb %[d]; pushfq; popq %[obs]"
                                     : "+a"(ax), [obs] "=&r"(obs)
                                     : [d] "q"(d), [seed] "r"(seed) : "cc", "memory");
                    write_gpr(ctx, 0, 2, 0, ax);
                }
            } else { /* signed idiv */
                if (op_w == 8) {
                    int64_t d = (int64_t)div;
                    if (d == -1 && ctx->Rdx == 0x8000000000000000ull && ctx->Rax == 0) FAIL_DIV();
                    __int128 num = ((__int128)(int64_t)ctx->Rdx << 64) | ctx->Rax;
                    __int128 q128 = num / d;
                    if (q128 < INT64_MIN || q128 > INT64_MAX) FAIL_DIV();
                    uint64_t q = ctx->Rax, r = ctx->Rdx;
                    __asm__ volatile("pushq %[seed]; popfq; idivq %[d]; pushfq; popq %[obs]"
                                     : "+a"(q), "+d"(r), [obs] "=&r"(obs)
                                     : [d] "r"(div), [seed] "r"(seed) : "cc", "memory");
                    ctx->Rax = q; ctx->Rdx = r;
                } else if (op_w == 4) {
                    int64_t num = ((int64_t)(int32_t)ctx->Rdx << 32) | (uint32_t)ctx->Rax;
                    int32_t d = (int32_t)div;
                    int64_t q64 = num / d;
                    if (q64 < INT32_MIN || q64 > INT32_MAX) FAIL_DIV();
                    uint32_t q = (uint32_t)ctx->Rax, r = (uint32_t)ctx->Rdx;
                    __asm__ volatile("pushq %[seed]; popfq; idivl %[d]; pushfq; popq %[obs]"
                                     : "+a"(q), "+d"(r), [obs] "=&r"(obs)
                                     : [d] "r"(d), [seed] "r"(seed) : "cc", "memory");
                    ctx->Rax = q; ctx->Rdx = r;
                } else if (op_w == 2) {
                    int32_t num = ((int32_t)(int16_t)ctx->Rdx << 16) | (uint16_t)ctx->Rax;
                    int16_t d = (int16_t)div;
                    int32_t q32 = num / d;
                    if (q32 < INT16_MIN || q32 > INT16_MAX) FAIL_DIV();
                    uint16_t q = (uint16_t)ctx->Rax, r = (uint16_t)ctx->Rdx;
                    __asm__ volatile("pushq %[seed]; popfq; idivw %[d]; pushfq; popq %[obs]"
                                     : "+a"(q), "+d"(r), [obs] "=&r"(obs)
                                     : [d] "r"(d), [seed] "r"(seed) : "cc", "memory");
                    write_gpr(ctx, 0, 2, has_rex, q);
                    write_gpr(ctx, 2, 2, has_rex, r);
                } else {
                    int16_t num = (int16_t)ctx->Rax;
                    int8_t d = (int8_t)div;
                    int16_t q16 = num / d;
                    if (q16 < -128 || q16 > 127) FAIL_DIV();
                    uint16_t ax = (uint16_t)ctx->Rax;
                    __asm__ volatile("pushq %[seed]; popfq; idivb %[d]; pushfq; popq %[obs]"
                                     : "+a"(ax), [obs] "=&r"(obs)
                                     : [d] "q"(d), [seed] "r"(seed) : "cc", "memory");
                    write_gpr(ctx, 0, 2, 0, ax);
                }
            }
            ctx->EFlags = merge_arith_flags(ctx->EFlags, obs);
            ctx->Rip = next_rip;
            return MGF_STEP_OK;
        }
        FAIL_UNSUP();
    }

    /* Group 4/5: fe (/0 inc8, /1 dec8) and ff (/0 inc, /1 dec, /2 call r/m64, /4 jmp r/m64, /6 push r/m64) */
    case 0xfe: case 0xff: {
        if (!decode_modrm(code, pos, max_len, rex, ctx, &modrm)) FAIL_MEM();
        unsigned subop = modrm.reg & 7u;
        uint64_t next_rip = ctx->Rip + modrm.len;

        if (subop == 0 || subop == 1) {
            unsigned op_w = (op == 0xfe) ? 1u : width;
            uint32_t new_flags = ctx->EFlags;
            if (has_lock) {
                if (!modrm.is_mem) FAIL_UNSUP();
                uintptr_t ea = finalize_ea(&modrm, next_rip);
                if (!mem_guard_check_range(guard, ea, op_w, 1, 0)) FAIL_MEM();
                exec_lock_inc_dec_mem(subop == 1, op_w, ea, ctx->EFlags, &new_flags);
            } else {
                uint64_t val = 0, res = 0;
                if (!read_rm(ctx, guard, &modrm, next_rip, op_w, has_rex, &val)) FAIL_MEM();
                exec_inc_dec(subop == 1, op_w, val, ctx->EFlags, &res, &new_flags);
                if (!write_rm(ctx, guard, &modrm, next_rip, op_w, has_rex, res)) FAIL_MEM();
            }
            ctx->EFlags = new_flags;
            ctx->Rip = next_rip;
            return MGF_STEP_OK;
        }
        if (has_lock) FAIL_UNSUP();
        if (op == 0xff && subop == 2 && !has_66) { /* call r/m64 */
            uint64_t target = 0;
            if (!read_rm(ctx, guard, &modrm, next_rip, 8, has_rex, &target)) FAIL_MEM();
            uint8_t first = 0;
            if (!safe_read_exec(guard, (uintptr_t)target, &first, 1)) FAIL_MEM();
            if (mgf_x64_is_guaranteed_ud(first, legacy_d5)) {
                uint64_t new_rsp = ctx->Rsp - 8;
                if (!safe_write(guard, (uintptr_t)new_rsp, &next_rip, 8)) FAIL_MEM();
                ctx->Rsp = new_rsp;
                ctx->Rip = target;
                return MGF_STEP_OK;
            }
            if (out_target) *out_target = (uintptr_t)target;
            ctx->Rip = next_rip;
            return MGF_STEP_CALL_NATIVE;
        }
        if (op == 0xff && subop == 4 && !has_66) { /* jmp r/m64 */
            uint64_t target = 0;
            if (!read_rm(ctx, guard, &modrm, next_rip, 8, has_rex, &target)) FAIL_MEM();
            if (out_target) *out_target = (uintptr_t)target;
            ctx->Rip = target;
            return MGF_STEP_JMP_NATIVE;
        }
        if (op == 0xff && subop == 6 && !has_66) { /* push r/m64 */
            uint64_t val = 0;
            if (!read_rm(ctx, guard, &modrm, next_rip, 8, has_rex, &val)) FAIL_MEM();
            uint64_t new_rsp = ctx->Rsp - 8;
            if (!safe_write(guard, (uintptr_t)new_rsp, &val, 8)) FAIL_MEM();
            ctx->Rsp = new_rsp;
            ctx->Rip = next_rip;
            return MGF_STEP_OK;
        }
        FAIL_UNSUP();
    }

    default:
        FAIL_UNSUP();
    }

#undef FAIL_DIV
#undef FAIL_MEM
#undef FAIL_UNSUP
}

/* --- Native Win64 call-out trampoline (thread-safe & re-entrant via TLS frame stack) --- */

/* Called from the assembly return stub with explicit ms_abi so Win64/SysV both work. */
static __attribute__((ms_abi, used, noinline)) struct mgf_callout_frame *mgf_callout_pop(void) {
    struct mgf_interp_tls *tls = mgf_get_tls();
    return &tls->callout_frames[--tls->callout_depth];
}

/* Assembly helper (ms_abi: rcx = frame_slot, rdx = target):
 *   1. Saves interpreter callee-saved regs + XMM6..15 + host_rsp into frame_slot->host_rsp.
 *   2. Switches rsp to ctx->Rsp, pushes return stub (preserving exact Win64 stack args & alignment).
 *   3. Loads all 15 GPRs, XMM0..15, and arithmetic EFlags from ctx, and jumps to target.
 *   4. On callee ret, return stub saves all post-call GPRs/XMM0..15/EFlags/rsp into ctx,
 *      restores host_rsp and interpreter callee-saved regs, and returns cleanly.
 */
extern void __attribute__((ms_abi)) mgf_x64_callout_asm(struct mgf_callout_frame *frame, uintptr_t target);
extern const uint8_t mgf_x64_callout_ret_stub[];

#if defined(__APPLE__)
#define ASM_SYM(name) "_" #name
#else
#define ASM_SYM(name) #name
#endif

__asm__(
    ".text\n\t"
    ".p2align 4\n\t"
    ".globl " ASM_SYM(mgf_x64_callout_asm) "\n"
    ASM_SYM(mgf_x64_callout_asm) ":\n\t"
    /* Save interpreter callee-saved GPRs and XMM6..15 on host stack. */
    "pushq %rbx\n\t"
    "pushq %rbp\n\t"
    "pushq %rdi\n\t"
    "pushq %rsi\n\t"
    "pushq %r12\n\t"
    "pushq %r13\n\t"
    "pushq %r14\n\t"
    "pushq %r15\n\t"
    "subq $168, %rsp\n\t"
    "movdqu %xmm6,   0(%rsp)\n\t"
    "movdqu %xmm7,  16(%rsp)\n\t"
    "movdqu %xmm8,  32(%rsp)\n\t"
    "movdqu %xmm9,  48(%rsp)\n\t"
    "movdqu %xmm10, 64(%rsp)\n\t"
    "movdqu %xmm11, 80(%rsp)\n\t"
    "movdqu %xmm12, 96(%rsp)\n\t"
    "movdqu %xmm13,112(%rsp)\n\t"
    "movdqu %xmm14,128(%rsp)\n\t"
    "movdqu %xmm15,144(%rsp)\n\t"
    /* Record host_rsp in frame->host_rsp (+8); load ctx into %rax from frame->ctx (+0). */
    "movq %rsp, 8(%rcx)\n\t"
    "movq 0(%rcx), %rax\n\t"
    /* Switch to guest stack and push return stub address. */
    "movq 0x98(%rax), %rsp\n\t"
    "leaq 1f(%rip), %r11\n\t"
    "pushq %r11\n\t"
    /* Load guest XMM0..15 (CONTEXT.FltSave.XmmRegisters starts at 0x1a0). */
    "movdqu 0x1a0(%rax), %xmm0\n\t"
    "movdqu 0x1b0(%rax), %xmm1\n\t"
    "movdqu 0x1c0(%rax), %xmm2\n\t"
    "movdqu 0x1d0(%rax), %xmm3\n\t"
    "movdqu 0x1e0(%rax), %xmm4\n\t"
    "movdqu 0x1f0(%rax), %xmm5\n\t"
    "movdqu 0x200(%rax), %xmm6\n\t"
    "movdqu 0x210(%rax), %xmm7\n\t"
    "movdqu 0x220(%rax), %xmm8\n\t"
    "movdqu 0x230(%rax), %xmm9\n\t"
    "movdqu 0x240(%rax), %xmm10\n\t"
    "movdqu 0x250(%rax), %xmm11\n\t"
    "movdqu 0x260(%rax), %xmm12\n\t"
    "movdqu 0x270(%rax), %xmm13\n\t"
    "movdqu 0x280(%rax), %xmm14\n\t"
    "movdqu 0x290(%rax), %xmm15\n\t"
    /* Seed guest arithmetic EFlags (0x8d5) into host RFLAGS without touching TF/IF/DF. */
    "pushfq\n\t"
    "popq %rcx\n\t"
    "andq $-2262, %rcx\n\t"          /* ~0x8d5 */
    "movl 0x44(%rax), %r11d\n\t"
    "andl $0x8d5, %r11d\n\t"
    "orq %r11, %rcx\n\t"
    "pushq %rcx\n\t"
    "popfq\n\t"
    /* Load remaining guest GPRs; keep target (%rdx) and ctx (%rax) via stack scratch below rsp. */
    "movq %rdx, -8(%rsp)\n\t"
    "movq 0x78(%rax), %r11\n\t"
    "movq %r11, -16(%rsp)\n\t"
    "movq 0x80(%rax), %rcx\n\t"
    "movq 0x88(%rax), %rdx\n\t"
    "movq 0x90(%rax), %rbx\n\t"
    "movq 0xa0(%rax), %rbp\n\t"
    "movq 0xa8(%rax), %rsi\n\t"
    "movq 0xb0(%rax), %rdi\n\t"
    "movq 0xb8(%rax), %r8\n\t"
    "movq 0xc0(%rax), %r9\n\t"
    "movq 0xc8(%rax), %r10\n\t"
    "movq 0xd0(%rax), %r11\n\t"
    "movq 0xd8(%rax), %r12\n\t"
    "movq 0xe0(%rax), %r13\n\t"
    "movq 0xe8(%rax), %r14\n\t"
    "movq 0xf0(%rax), %r15\n\t"
    "movq -16(%rsp), %rax\n\t"
    "jmpq *-8(%rsp)\n\t"

    /* Return stub: callee has executed ret; rsp is exact post-call guest rsp. */
    ".p2align 4\n\t"
    ".globl " ASM_SYM(mgf_x64_callout_ret_stub) "\n"
    ASM_SYM(mgf_x64_callout_ret_stub) ":\n"
    "1:\n\t"
    "pushfq\n\t"                     /* [rsp+0] = post-call rflags; original post-call rsp = rsp+8 */
    "subq $384, %rsp\n\t"            /* scratch area: [0..119]=15 GPRs, [128..383]=XMM0..15 */
    "movq %rax,   0(%rsp)\n\t"
    "movq %rcx,   8(%rsp)\n\t"
    "movq %rdx,  16(%rsp)\n\t"
    "movq %rbx,  24(%rsp)\n\t"
    "leaq 392(%rsp), %rax\n\t"
    "movq %rax,  32(%rsp)\n\t"       /* exact post-call guest rsp */
    "movq %rbp,  40(%rsp)\n\t"
    "movq %rsi,  48(%rsp)\n\t"
    "movq %rdi,  56(%rsp)\n\t"
    "movq %r8,   64(%rsp)\n\t"
    "movq %r9,   72(%rsp)\n\t"
    "movq %r10,  80(%rsp)\n\t"
    "movq %r11,  88(%rsp)\n\t"
    "movq %r12,  96(%rsp)\n\t"
    "movq %r13, 104(%rsp)\n\t"
    "movq %r14, 112(%rsp)\n\t"
    "movq %r15, 120(%rsp)\n\t"
    "movdqu %xmm0,  128(%rsp)\n\t"
    "movdqu %xmm1,  144(%rsp)\n\t"
    "movdqu %xmm2,  160(%rsp)\n\t"
    "movdqu %xmm3,  176(%rsp)\n\t"
    "movdqu %xmm4,  192(%rsp)\n\t"
    "movdqu %xmm5,  208(%rsp)\n\t"
    "movdqu %xmm6,  224(%rsp)\n\t"
    "movdqu %xmm7,  240(%rsp)\n\t"
    "movdqu %xmm8,  256(%rsp)\n\t"
    "movdqu %xmm9,  272(%rsp)\n\t"
    "movdqu %xmm10, 288(%rsp)\n\t"
    "movdqu %xmm11, 304(%rsp)\n\t"
    "movdqu %xmm12, 320(%rsp)\n\t"
    "movdqu %xmm13, 336(%rsp)\n\t"
    "movdqu %xmm14, 352(%rsp)\n\t"
    "movdqu %xmm15, 368(%rsp)\n\t"
    /* Keep pointer to scratch frame in %rbx, align stack to 16 B + 32 B Win64 shadow space. */
    "movq %rsp, %rbx\n\t"
    "andq $-16, %rsp\n\t"
    "subq $32, %rsp\n\t"
    "cld\n\t"
    "call " ASM_SYM(mgf_callout_pop) "\n\t"
    /* %rax = frame; %rcx = frame->ctx. Copy saved GPRs, XMM0..15, and arithmetic EFlags back. */
    "movq 0(%rax), %rcx\n\t"
    "movq   0(%rbx), %rdx; movq %rdx, 0x78(%rcx)\n\t"
    "movq   8(%rbx), %rdx; movq %rdx, 0x80(%rcx)\n\t"
    "movq  16(%rbx), %rdx; movq %rdx, 0x88(%rcx)\n\t"
    "movq  24(%rbx), %rdx; movq %rdx, 0x90(%rcx)\n\t"
    "movq  32(%rbx), %rdx; movq %rdx, 0x98(%rcx)\n\t"
    "movq  40(%rbx), %rdx; movq %rdx, 0xa0(%rcx)\n\t"
    "movq  48(%rbx), %rdx; movq %rdx, 0xa8(%rcx)\n\t"
    "movq  56(%rbx), %rdx; movq %rdx, 0xb0(%rcx)\n\t"
    "movq  64(%rbx), %rdx; movq %rdx, 0xb8(%rcx)\n\t"
    "movq  72(%rbx), %rdx; movq %rdx, 0xc0(%rcx)\n\t"
    "movq  80(%rbx), %rdx; movq %rdx, 0xc8(%rcx)\n\t"
    "movq  88(%rbx), %rdx; movq %rdx, 0xd0(%rcx)\n\t"
    "movq  96(%rbx), %rdx; movq %rdx, 0xd8(%rcx)\n\t"
    "movq 104(%rbx), %rdx; movq %rdx, 0xe0(%rcx)\n\t"
    "movq 112(%rbx), %rdx; movq %rdx, 0xe8(%rcx)\n\t"
    "movq 120(%rbx), %rdx; movq %rdx, 0xf0(%rcx)\n\t"
    "movdqu 128(%rbx), %xmm0; movdqu %xmm0, 0x1a0(%rcx)\n\t"
    "movdqu 144(%rbx), %xmm0; movdqu %xmm0, 0x1b0(%rcx)\n\t"
    "movdqu 160(%rbx), %xmm0; movdqu %xmm0, 0x1c0(%rcx)\n\t"
    "movdqu 176(%rbx), %xmm0; movdqu %xmm0, 0x1d0(%rcx)\n\t"
    "movdqu 192(%rbx), %xmm0; movdqu %xmm0, 0x1e0(%rcx)\n\t"
    "movdqu 208(%rbx), %xmm0; movdqu %xmm0, 0x1f0(%rcx)\n\t"
    "movdqu 224(%rbx), %xmm0; movdqu %xmm0, 0x200(%rcx)\n\t"
    "movdqu 240(%rbx), %xmm0; movdqu %xmm0, 0x210(%rcx)\n\t"
    "movdqu 256(%rbx), %xmm0; movdqu %xmm0, 0x220(%rcx)\n\t"
    "movdqu 272(%rbx), %xmm0; movdqu %xmm0, 0x230(%rcx)\n\t"
    "movdqu 288(%rbx), %xmm0; movdqu %xmm0, 0x240(%rcx)\n\t"
    "movdqu 304(%rbx), %xmm0; movdqu %xmm0, 0x250(%rcx)\n\t"
    "movdqu 320(%rbx), %xmm0; movdqu %xmm0, 0x260(%rcx)\n\t"
    "movdqu 336(%rbx), %xmm0; movdqu %xmm0, 0x270(%rcx)\n\t"
    "movdqu 352(%rbx), %xmm0; movdqu %xmm0, 0x280(%rcx)\n\t"
    "movdqu 368(%rbx), %xmm0; movdqu %xmm0, 0x290(%rcx)\n\t"
    /* Merge post-call arithmetic EFlags (at 384(%rbx)) into ctx->EFlags (0x44(%rcx)). */
    "movl 384(%rbx), %edx\n\t"
    "andl $0x8d5, %edx\n\t"
    "movl 0x44(%rcx), %r8d\n\t"
    "andl $-2262, %r8d\n\t"
    "orl %edx, %r8d\n\t"
    "movl %r8d, 0x44(%rcx)\n\t"
    /* Restore interpreter host stack and callee-saved state. */
    "movq 8(%rax), %rsp\n\t"
    "movdqu   0(%rsp), %xmm6\n\t"
    "movdqu  16(%rsp), %xmm7\n\t"
    "movdqu  32(%rsp), %xmm8\n\t"
    "movdqu  48(%rsp), %xmm9\n\t"
    "movdqu  64(%rsp), %xmm10\n\t"
    "movdqu  80(%rsp), %xmm11\n\t"
    "movdqu  96(%rsp), %xmm12\n\t"
    "movdqu 112(%rsp), %xmm13\n\t"
    "movdqu 128(%rsp), %xmm14\n\t"
    "movdqu 144(%rsp), %xmm15\n\t"
    "addq $168, %rsp\n\t"
    "popq %r15\n\t"
    "popq %r14\n\t"
    "popq %r13\n\t"
    "popq %r12\n\t"
    "popq %rsi\n\t"
    "popq %rdi\n\t"
    "popq %rbp\n\t"
    "popq %rbx\n\t"
    "ret\n\t"

    /* Resume guest directly at ctx->Rip on ctx->Rsp without an extra NtContinue syscall.
     * ms_abi: %rcx = const CONTEXT *ctx, %rdx = optional volatile int32_t *depth_ptr. */
    ".p2align 4\n\t"
    ".globl " ASM_SYM(mgf_x64_resume_ctx_asm) "\n"
    ASM_SYM(mgf_x64_resume_ctx_asm) ":\n\t"
    "movdqu 0x1a0(%rcx), %xmm0\n\t"
    "movdqu 0x1b0(%rcx), %xmm1\n\t"
    "movdqu 0x1c0(%rcx), %xmm2\n\t"
    "movdqu 0x1d0(%rcx), %xmm3\n\t"
    "movdqu 0x1e0(%rcx), %xmm4\n\t"
    "movdqu 0x1f0(%rcx), %xmm5\n\t"
    "movdqu 0x200(%rcx), %xmm6\n\t"
    "movdqu 0x210(%rcx), %xmm7\n\t"
    "movdqu 0x220(%rcx), %xmm8\n\t"
    "movdqu 0x230(%rcx), %xmm9\n\t"
    "movdqu 0x240(%rcx), %xmm10\n\t"
    "movdqu 0x250(%rcx), %xmm11\n\t"
    "movdqu 0x260(%rcx), %xmm12\n\t"
    "movdqu 0x270(%rcx), %xmm13\n\t"
    "movdqu 0x280(%rcx), %xmm14\n\t"
    "movdqu 0x290(%rcx), %xmm15\n\t"
    "movq %rcx, %rax\n\t"
    /* Release the caller's TLS run slot before seeding EFlags so decl cannot alter guest flags.
     * Guard against underflow if guarded_interp_abandon() already zeroed the depth counter. */
    "testq %rdx, %rdx\n\t"
    "jz 2f\n\t"
    "cmpl $0, (%rdx)\n\t"
    "jle 2f\n\t"
    "decl (%rdx)\n\t"
    "2:\n\t"
    /* Seed guest arithmetic EFlags (0x8d5) while still on host stack so guest stack is untouched. */
    "pushfq\n\t"
    "popq %rcx\n\t"
    "andq $-2262, %rcx\n\t"
    "movl 0x44(%rax), %r11d\n\t"
    "andl $0x8d5, %r11d\n\t"
    "orq %r11, %rcx\n\t"
    "pushq %rcx\n\t"
    "popfq\n\t"
    /* Switch to guest stack; only mov/jmp follow so restored EFlags stay exact. */
    "movq 0x98(%rax), %rsp\n\t"
    "movq 0xf8(%rax), %r11\n\t"
    "movq %r11, -8(%rsp)\n\t"
    "movq 0x78(%rax), %r11\n\t"
    "movq %r11, -16(%rsp)\n\t"
    "movq 0x80(%rax), %rcx\n\t"
    "movq 0x88(%rax), %rdx\n\t"
    "movq 0x90(%rax), %rbx\n\t"
    "movq 0xa0(%rax), %rbp\n\t"
    "movq 0xa8(%rax), %rsi\n\t"
    "movq 0xb0(%rax), %rdi\n\t"
    "movq 0xb8(%rax), %r8\n\t"
    "movq 0xc0(%rax), %r9\n\t"
    "movq 0xc8(%rax), %r10\n\t"
    "movq 0xd0(%rax), %r11\n\t"
    "movq 0xd8(%rax), %r12\n\t"
    "movq 0xe0(%rax), %r13\n\t"
    "movq 0xe8(%rax), %r14\n\t"
    "movq 0xf0(%rax), %r15\n\t"
    "movq -16(%rsp), %rax\n\t"
    "jmpq *-8(%rsp)\n\t"
);

void mgf_x64_native_callout(CONTEXT *ctx, uintptr_t target) {
    struct mgf_interp_tls *tls = mgf_get_tls();
    struct mgf_callout_frame *frame = &tls->callout_frames[tls->callout_depth++];
    frame->ctx = ctx;
    frame->host_rsp = 0;
    frame->slot = (uintptr_t)ctx->Rsp - 8;
    frame->real_ret = (uintptr_t)ctx->Rip;
    mgf_x64_callout_asm(frame, target);
}

/* An exception raised under this thread's native call-outs was not handled by the vectored
 * handlers, so the unwinder is about to walk the guest stack. The return stub has no unwind
 * information and no caller of its own there; put each real return address back in its place.
 * The guest's own frames are then what the unwinder sees, and a callee that does return goes
 * straight back into guest code, which continues under Rosetta as after a bailout at the call.
 * The interpreter runs waiting on those call-outs are dropped. Returns 1 if there were any. */
int mgf_x64_abandon_callouts(void) {
    struct mgf_interp_tls *tls = mgf_peek_tls();
    if (!tls || tls->callout_depth <= 0) return 0;
    for (int i = 0; i < tls->callout_depth; i++) {
        struct mgf_callout_frame *frame = &tls->callout_frames[i];
        uintptr_t *slot = (uintptr_t *)frame->slot;
        if (*slot == (uintptr_t)mgf_x64_callout_ret_stub) *slot = frame->real_ret;
    }
    tls->callout_depth = 0;
    tls->interp_nesting = 0;
    return 1;
}

/* --- Entry trampoline detection & main execution loop --- */

int mgf_x64_is_entry_trampoline(uintptr_t entry_fault_rip, uintptr_t resume_rip,
                                struct mgf_mem_guard *guard, uintptr_t *out_body_rip) {
    /* Only match rotating entry trampolines (displaced prologue + rel32 jmp to entry+1..16).
     * Never match inline resumes (resume_rip == entry_fault_rip + 1..16), which occur on
     * single obfuscated instructions inside unguarded functions. */
    if (resume_rip >= entry_fault_rip && resume_rip - entry_fault_rip <= 16u)
        return 0;
    uint8_t stub[16];
    if (!safe_read_exec(guard, resume_rip, stub, sizeof(stub))) return 0;
    if (stub[0] == 0xc3) return 0; /* exit trampoline: ret */
    for (unsigned off = 1; off <= 11; off++) {
        if (stub[off] == 0xe9) {
            int32_t rel = 0;
            memcpy(&rel, stub + off + 1, 4);
            uintptr_t target = (uintptr_t)((int64_t)(resume_rip + off + 5) + (int64_t)rel);
            if (target > entry_fault_rip && target - entry_fault_rip <= 16u) {
                if (out_body_rip) *out_body_rip = target;
                return 1;
            }
        }
    }
    return 0;
}

int mgf_x64_check_entry_trampoline(const CONTEXT *ctx, uintptr_t entry_fault_rip,
                                   const struct mgf_interp_callbacks *cb, void *cb_user) {
    if (!cb || !cb->dispatch_veh || !mgf_x64_context_eligible(ctx))
        return 0;
    struct mgf_mem_guard guard;
    memset(&guard, 0, sizeof(guard));
    guard.stack_limit = cb->stack_limit;
    guard.stack_base = cb->stack_base;
    guard.query_page = cb->query_page;
    guard.query_region = cb->query_region;
    guard.query_user = cb_user;
    return mgf_x64_is_entry_trampoline(entry_fault_rip, (uintptr_t)ctx->Rip, &guard, NULL);
}

static void record_bailout(struct mgf_interp_stats *stats, uint32_t reason,
                           uint64_t rip, struct mgf_mem_guard *guard) {
    if (!stats) return;
    stats->reason = reason;
    stats->bailout_rip = rip;
    memset(stats->bailout_bytes, 0, sizeof(stats->bailout_bytes));
    (void)safe_read_exec(guard, (uintptr_t)rip, stats->bailout_bytes, sizeof(stats->bailout_bytes));
}

int mgf_x64_interp_run(CONTEXT *ctx, uintptr_t entry_fault_rip,
                       uintptr_t exe_lo, uintptr_t exe_hi,
                       const struct mgf_interp_callbacks *cb, void *cb_user,
                       struct mgf_interp_stats *stats) {
    static int cached_legacy_d5 = -1;
    if (cached_legacy_d5 < 0) cached_legacy_d5 = mgf_x64_legacy_d5_available();

    if (stats) memset(stats, 0, sizeof(*stats));
    if (!cb || !cb->dispatch_veh || !mgf_x64_context_eligible(ctx)) {
        if (stats) stats->reason = MGF_REASON_CTX_INVALID;
        return 0;
    }
    struct mgf_interp_tls *tls = mgf_get_tls();
    if (!tls || tls->interp_nesting >= MAX_NESTED_RUNS) {
        if (stats) stats->reason = MGF_REASON_BUDGET;
        return 0;
    }

    struct mgf_mem_guard guard;
    memset(&guard, 0, sizeof(guard));
    guard.stack_limit = cb->stack_limit;
    guard.stack_base = cb->stack_base;
    guard.query_page = cb->query_page;
    guard.query_region = cb->query_region;
    guard.query_user = cb_user;

    uintptr_t body_rip = 0;
    if (!mgf_x64_is_entry_trampoline(entry_fault_rip, (uintptr_t)ctx->Rip, &guard, &body_rip)) {
        if (stats) stats->reason = MGF_REASON_NOT_GUARDED;
        return 0;
    }

    tls->interp_nesting++;
    uint32_t depth = 1;
    uint32_t steps = 0, veh_calls = 0, native_calls = 0, max_depth = 1;
    int pending_exit_ret = 0;
    uint64_t pending_reencrypt_rip = 0;
    int completed = 0;

    for (steps = 0; steps < MAX_INTERP_STEPS; steps++) {
        uintptr_t target = 0;
        uint32_t step_reason = 0;
        uint64_t insn_rip = ctx->Rip;

        int outcome = mgf_x64_interp_step(ctx, &guard, cached_legacy_d5, &target, &step_reason);

        if (outcome == MGF_STEP_OK) {
            if (pending_exit_ret) {
                pending_exit_ret = 0;
                if (depth > 0) depth--;
                if (depth == 0) {
                    completed = 1;
                    break;
                }
            }
            continue;
        }

        if (outcome == MGF_STEP_UD) {
            uint64_t ud_rip = ctx->Rip;
            uint64_t pre_rsp = ctx->Rsp;
            EXCEPTION_RECORD synth_rec;
            memset(&synth_rec, 0, sizeof(synth_rec));
            synth_rec.ExceptionCode = EXCEPTION_ILLEGAL_INSTRUCTION;
            synth_rec.ExceptionAddress = (void *)ud_rip;

            veh_calls++;
            if (!cb->dispatch_veh(&synth_rec, ctx, cb_user)) {
                record_bailout(stats, MGF_REASON_VEH_DECLINED, ud_rip, &guard);
                break;
            }
            /* Guarded decrypt/re-encrypt VEH modifies code in place without unmapping pages, but
             * it may change their protection: ask again for image regions, keep the others. */
            mem_guard_invalidate(&guard, 1);
            if (!mgf_x64_context_eligible(ctx)) {
                record_bailout(stats, MGF_REASON_CTX_INVALID, ctx->Rip, &guard);
                break;
            }

            /* Second trap of a verified 2-trap IAT tail-call: VEH restored caller return Rip. */
            if (pending_reencrypt_rip && ud_rip == pending_reencrypt_rip) {
                pending_reencrypt_rip = 0;
                if (depth > 0) depth--;
                if (depth == 0) {
                    completed = 1;
                    break;
                }
                continue;
            }
            pending_reencrypt_rip = 0;

            uintptr_t nested_body = 0;
            uint8_t resume_stub[2] = { 0, 0 };
            if (!safe_read_exec(&guard, (uintptr_t)ctx->Rip, &resume_stub[0], 1)) {
                record_bailout(stats, MGF_REASON_MEM_UNSAFE, ctx->Rip, &guard);
                break;
            }
            (void)safe_read_exec(&guard, (uintptr_t)ctx->Rip, resume_stub, 2);

            if (ctx->Rsp == pre_rsp &&
                mgf_x64_is_entry_trampoline((uintptr_t)ud_rip, (uintptr_t)ctx->Rip, &guard, &nested_body)) {
                /* Nested guarded function entry. */
                depth++;
                if (depth > max_depth) max_depth = depth;
                if (depth > MAX_CHAIN_DEPTH) {
                    record_bailout(stats, MGF_REASON_BUDGET, ctx->Rip, &guard);
                    break;
                }
                continue;
            }

            if (resume_stub[0] == 0xc3 && ctx->Rsp == pre_rsp) {
                /* FH6 exit trampoline (0xc3 = ret): next step executes ret and pops depth. */
                pending_exit_ret = 1;
                continue;
            }

            if (ctx->Rsp > pre_rsp) {
                /* Direct-pop exit VEH (e.g. non-trampoline exit). */
                if (depth > 0) depth--;
                if (depth == 0) {
                    completed = 1;
                    break;
                }
                continue;
            }

            /* Strict 2-trap guarded IAT tail-call (e.g. 0x1415d38cd -> ff 25 [IAT], [rsp] == ud_rip + 1). */
            uint64_t stack_ret = 0;
            uint8_t ret_first = 0;
            if (ctx->Rsp == pre_rsp &&
                resume_stub[0] == 0xff && resume_stub[1] == 0x25 &&
                safe_read(&guard, (uintptr_t)ctx->Rsp, &stack_ret, 8) &&
                stack_ret == ud_rip + 1u &&
                safe_read_exec(&guard, (uintptr_t)stack_ret, &ret_first, 1) &&
                mgf_x64_is_guaranteed_ud(ret_first, cached_legacy_d5)) {
                if (native_calls >= MAX_NATIVE_CALLS ||
                    tls->callout_depth >= (MAX_NESTED_RUNS + 4) ||
                    (guard.stack_limit && ctx->Rsp < guard.stack_limit + CALLOUT_STACK_PAD)) {
                    record_bailout(stats, MGF_REASON_BUDGET, ctx->Rip, &guard);
                    break;
                }
                uintptr_t tail_target = (uintptr_t)ctx->Rip;
                if (cb->bail_on_callout ||
                    (cb->on_callout && cb->on_callout(tail_target, (uintptr_t)stack_ret, 1, cb_user))) {
                    /* At the jmp [IAT] with the return-#UD still on the stack: native runs it as it would. */
                    record_bailout(stats, MGF_REASON_UNSUPPORTED, ctx->Rip, &guard);
                    break;
                }
                ctx->Rsp += 8; /* pop return-#UD; callout pushes its return stub instead */
                native_calls++;
                ctx->Rip = stack_ret; /* the callee returns to the adjacent re-encrypt #UD */
                mgf_x64_native_callout(ctx, tail_target);
                mem_guard_invalidate(&guard, 0);
                pending_reencrypt_rip = stack_ret;
                continue;
            }

            /* Unrecognized VEH transition (e.g. protected call rsp-8 or obfuscated jmp):
             * ctx is already at a valid post-VEH instruction boundary, so bail out cleanly. */
            record_bailout(stats, MGF_REASON_VEH_TRANSITION, ctx->Rip, &guard);
            break;
        }

        if (outcome == MGF_STEP_CALL_NATIVE) {
            if (cb->bail_on_callout ||
                (cb->on_callout && cb->on_callout(target, (uintptr_t)ctx->Rip, 0, cb_user))) {
                ctx->Rip = insn_rip;
                record_bailout(stats, MGF_REASON_UNSUPPORTED, insn_rip, &guard);
                break;
            }
            if (native_calls >= MAX_NATIVE_CALLS ||
                tls->callout_depth >= (MAX_NESTED_RUNS + 4) ||
                (guard.stack_limit && ctx->Rsp < guard.stack_limit + CALLOUT_STACK_PAD)) {
                /* Restore Rip to the call instruction itself so Rosetta runs the call cleanly. */
                ctx->Rip = insn_rip;
                record_bailout(stats, MGF_REASON_BUDGET, insn_rip, &guard);
                break;
            }
            native_calls++;
            mgf_x64_native_callout(ctx, target);
            mem_guard_invalidate(&guard, 0);
            continue;
        }

        if (outcome == MGF_STEP_JMP_NATIVE) {
            /* If tail-jump stays inside exe and is a #UD, handle in-process; otherwise bail out cleanly. */
            uint8_t first = 0;
            if (safe_read_exec(&guard, target, &first, 1) &&
                mgf_x64_is_guaranteed_ud(first, cached_legacy_d5)) {
                continue;
            }
            if (exe_lo && target >= exe_lo && target < exe_hi) {
                /* Indirect jump within exe (e.g. jump table inside guarded body): continue stepping. */
                continue;
            }
            record_bailout(stats, MGF_REASON_UNSUPPORTED, target, &guard);
            break;
        }

        /* MGF_STEP_BAILOUT: ctx is intact at insn_rip; return to Rosetta cleanly. */
        record_bailout(stats, step_reason ? step_reason : MGF_REASON_UNSUPPORTED, insn_rip, &guard);
        break;
    }

    if (!completed && steps >= MAX_INTERP_STEPS)
        record_bailout(stats, MGF_REASON_BUDGET, ctx->Rip, &guard);

    if (stats) {
        stats->steps = steps;
        stats->veh_calls = veh_calls;
        stats->native_calls = native_calls;
        stats->max_depth = max_depth;
        if (completed) stats->reason = MGF_REASON_COMPLETE;
    }

    if (tls->interp_nesting > 0) tls->interp_nesting--;
    return completed;
}

#endif /* __x86_64__ */
