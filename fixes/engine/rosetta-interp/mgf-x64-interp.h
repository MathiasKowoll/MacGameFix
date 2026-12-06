/* mgf-x64-interp.h: audited userspace x86-64 interpreter for Rosetta guarded functions (issue-261).
 *
 * Executes decrypted guarded function bodies in userspace while keeping self-modifying code pages
 * and rotating trampoline ring buffers out of Rosetta's translation cache. Every #UD invokes the
 * host's real VEH chain verbatim; unguarded external calls run natively via a Win64 call-out
 * trampoline; any unsupported instruction, fault risk, or budget limit bails out cleanly with
 * exact architectural CONTEXT state.
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#ifndef MGF_X64_INTERP_H
#define MGF_X64_INTERP_H

#include <stdint.h>

#if defined(_WIN32)
#include <windows.h>
#else
/* Layout-compatible subset of Win64 CONTEXT and EXCEPTION_RECORD for macOS x86_64 builds. */
typedef struct __attribute__((aligned(16))) mgf_m128a {
    uint64_t Low;
    int64_t  High;
} MGF_M128A;

typedef struct __attribute__((aligned(16))) mgf_xsave_format {
    uint16_t  ControlWord;
    uint16_t  StatusWord;
    uint8_t   TagWord;
    uint8_t   Reserved1;
    uint16_t  ErrorOpcode;
    uint32_t  ErrorOffset;
    uint16_t  ErrorSelector;
    uint16_t  Reserved2;
    uint32_t  DataOffset;
    uint16_t  DataSelector;
    uint16_t  Reserved3;
    uint32_t  MxCsr;
    uint32_t  MxCsr_Mask;
    MGF_M128A FloatRegisters[8];
    MGF_M128A XmmRegisters[16];
    uint8_t   Reserved4[96];
} MGF_XSAVE_FORMAT;

typedef struct __attribute__((aligned(16))) mgf_context {
    uint64_t P1Home, P2Home, P3Home, P4Home, P5Home, P6Home;
    uint32_t ContextFlags;
    uint32_t MxCsr;
    uint16_t SegCs, SegDs, SegEs, SegFs, SegGs, SegSs;
    uint32_t EFlags;
    uint64_t Dr0, Dr1, Dr2, Dr3, Dr6, Dr7;
    uint64_t Rax, Rcx, Rdx, Rbx, Rsp, Rbp, Rsi, Rdi;
    uint64_t R8, R9, R10, R11, R12, R13, R14, R15;
    uint64_t Rip;
    union {
        MGF_XSAVE_FORMAT FltSave;
        struct {
            MGF_M128A Header[2];
            MGF_M128A Legacy[8];
            MGF_M128A Xmm0, Xmm1, Xmm2, Xmm3, Xmm4, Xmm5, Xmm6, Xmm7;
            MGF_M128A Xmm8, Xmm9, Xmm10, Xmm11, Xmm12, Xmm13, Xmm14, Xmm15;
        };
    };
    MGF_M128A VectorRegister[26];
    uint64_t VectorControl;
    uint64_t DebugControl;
    uint64_t LastBranchToRip, LastBranchFromRip;
    uint64_t LastExceptionToRip, LastExceptionFromRip;
} CONTEXT;

typedef struct mgf_exception_record {
    uint32_t ExceptionCode;
    uint32_t ExceptionFlags;
    struct mgf_exception_record *ExceptionRecord;
    void    *ExceptionAddress;
    uint32_t NumberParameters;
    uint64_t ExceptionInformation[15];
} EXCEPTION_RECORD;

#define EXCEPTION_ILLEGAL_INSTRUCTION 0xC000001Du
#define CONTEXT_AMD64                 0x00100000u
#define CONTEXT_CONTROL               (CONTEXT_AMD64 | 0x01u)
#define CONTEXT_INTEGER               (CONTEXT_AMD64 | 0x02u)
#define CONTEXT_SEGMENTS              (CONTEXT_AMD64 | 0x04u)
#define CONTEXT_FLOATING_POINT        (CONTEXT_AMD64 | 0x08u)
#define CONTEXT_DEBUG_REGISTERS       (CONTEXT_AMD64 | 0x10u)
#define CONTEXT_XSTATE                (CONTEXT_AMD64 | 0x40u)
#endif

/* Step outcome codes returned by mgf_x64_interp_step. */
enum mgf_interp_step_result {
    MGF_STEP_OK          = 0,  /* instruction executed, ctx updated */
    MGF_STEP_UD          = 1,  /* guaranteed #UD reached; ctx->Rip points to #UD */
    MGF_STEP_CALL_NATIVE = 2,  /* unguarded native call target in *out_target; return addr already pushed */
    MGF_STEP_JMP_NATIVE  = 3,  /* unguarded native indirect/direct tail-jump target in *out_target */
    MGF_STEP_BAILOUT     = 4   /* unsupported opcode, fault risk, or alignment check; ctx untouched */
};

/* Bailout reason codes for diagnostics and test verification. */
enum mgf_interp_reason {
    MGF_REASON_COMPLETE     = 0,  /* outer guarded function returned cleanly */
    MGF_REASON_CTX_INVALID  = 1,  /* CONTEXT flags, TF, Dr7, or XSTATE ineligible */
    MGF_REASON_UNSUPPORTED  = 2,  /* unsupported prefix or opcode */
    MGF_REASON_MEM_UNSAFE   = 3,  /* unreadable/unwritable page, guard page, or misaligned SIMD */
    MGF_REASON_DIV_FAULT    = 4,  /* divide-by-zero or signed overflow; hand back for real #DE */
    MGF_REASON_VEH_DECLINED = 5,  /* real VEH did not return EXCEPTION_CONTINUE_EXECUTION */
    MGF_REASON_BUDGET       = 6,  /* step, call, or nesting budget exceeded */
    MGF_REASON_NOT_GUARDED  = 7,  /* resume_rip is not a guarded entry or trampoline */
    MGF_REASON_VEH_TRANSITION = 8 /* the game's VEH left a state the run does not follow */
};

/* Small thread-local cache of validated guest virtual memory regions. */
#define MGF_PAGE_CACHE_SIZE 16

struct mgf_page_entry {
    uintptr_t lo;
    uintptr_t hi;
    uint8_t   can_read;
    uint8_t   can_write;
    uint8_t   can_exec;
    uint8_t   is_image;
};

struct mgf_mem_guard {
    uintptr_t stack_limit; /* TEB->StackLimit: committed stack floor */
    uintptr_t stack_base;  /* TEB->StackBase: committed stack ceiling */
    uintptr_t exec_lo;     /* MRU executable region floor for fast instruction fetch */
    uintptr_t exec_hi;     /* MRU executable region ceiling */
    uintptr_t rw_lo;       /* MRU readable+writable data region floor */
    uintptr_t rw_hi;       /* MRU readable+writable data region ceiling */
    int (*query_page)(uintptr_t page_addr, uint8_t *can_read, uint8_t *can_write,
                      uint8_t *can_exec, void *user);
    int (*query_region)(uintptr_t addr, uintptr_t *out_lo, uintptr_t *out_hi,
                        uint8_t *can_read, uint8_t *can_write, uint8_t *can_exec,
                        uint8_t *is_image, void *user);
    void *query_user;
    unsigned next_slot;
    struct mgf_page_entry cache[MGF_PAGE_CACHE_SIZE];
};

struct mgf_interp_callbacks {
    /* Invoke the host's real VEH chain; return 1 for EXCEPTION_CONTINUE_EXECUTION, 0 otherwise. */
    int (*dispatch_veh)(EXCEPTION_RECORD *rec, CONTEXT *ctx, void *user);
    /* Query 4 KB page permissions without faulting; return 1 if committed and non-guard. */
    int (*query_page)(uintptr_t page_addr, uint8_t *can_read, uint8_t *can_write,
                      uint8_t *can_exec, void *user);
    /* Optional: query full uniform-protection [out_lo, out_hi) region (avoids per-page queries). */
    int (*query_region)(uintptr_t addr, uintptr_t *out_lo, uintptr_t *out_hi,
                        uint8_t *can_read, uint8_t *can_write, uint8_t *can_exec,
                        uint8_t *is_image, void *user);
    uintptr_t stack_limit;
    uintptr_t stack_base;
    /* Optional, for diagnosis: told of each native call-out (its target and the return address
     * the guarded body would have pushed). Where it returns nonzero, or with bail_on_callout, the
     * run hands back to real execution at the call instead, so the callee runs natively with its
     * real return address. is_tail is set for a guarded IAT tail-call, where target is the
     * body's own jmp [IAT] rather than the callee. */
    int (*on_callout)(uintptr_t target, uintptr_t ret_rip, int is_tail, void *user);
    int bail_on_callout;
};

struct mgf_interp_stats {
    uint32_t steps;
    uint32_t veh_calls;
    uint32_t native_calls;
    uint32_t max_depth;
    uint32_t reason;
    uint64_t bailout_rip;
    uint8_t  bailout_bytes[8];
};

/* Check whether opcode is an unconditional 64-bit #UD (respecting Intel APX for 0xd5). */
int mgf_x64_is_guaranteed_ud(uint8_t opcode, int legacy_d5);

/* Query CPUID leaf 7.1 once to check whether 0xd5 is legacy AAD (#UD) vs APX REX2. */
int mgf_x64_legacy_d5_available(void);

/* Check whether CONTEXT is eligible for userspace interpretation (no TF, Dr7, or XSTATE). */
int mgf_x64_context_eligible(const CONTEXT *ctx);

/* Check whether resume_rip is a guarded entry trampoline jumping back to entry_fault_rip + 1..16. */
int mgf_x64_is_entry_trampoline(uintptr_t entry_fault_rip, uintptr_t resume_rip,
                                struct mgf_mem_guard *guard, uintptr_t *out_body_rip);

/* Check eligibility and rotating entry trampoline without starting execution (used before stack switch). */
int mgf_x64_check_entry_trampoline(const CONTEXT *ctx, uintptr_t entry_fault_rip,
                                   const struct mgf_interp_callbacks *cb, void *cb_user);

/* Execute one x86-64 instruction at ctx->Rip; on MGF_STEP_BAILOUT, ctx is left unmodified. */
int mgf_x64_interp_step(CONTEXT *ctx, struct mgf_mem_guard *guard, int legacy_d5,
                        uintptr_t *out_target, uint32_t *out_reason);

/* Invoke an unguarded native x86-64 callee on ctx->Rsp with full GPR/XMM/RFLAGS preservation.
 * ctx->Rip is the guest address the callee returns to. */
void mgf_x64_native_callout(CONTEXT *ctx, uintptr_t target);

/* Before an exception unwinds past this thread's native call-outs: restore the guest return
 * addresses their return stubs replaced and drop the runs waiting on them. 1 if there were any. */
int mgf_x64_abandon_callouts(void);

/* Restore all GPRs/XMM/EFlags/Rsp from ctx, optionally decrement *depth_ptr, and jump to ctx->Rip. */
void __attribute__((ms_abi, noreturn)) mgf_x64_resume_ctx_asm(const CONTEXT *ctx, volatile int32_t *depth_ptr);

/* Run the interpreter after an initial guarded-entry VEH dispatch until outer exit or bailout. */
int mgf_x64_interp_run(CONTEXT *ctx, uintptr_t entry_fault_rip,
                       uintptr_t exe_lo, uintptr_t exe_hi,
                       const struct mgf_interp_callbacks *cb, void *cb_user,
                       struct mgf_interp_stats *stats);

#endif
