/* The check for the rosetta-cpu fix: a Windows program, run under a NotProton runner on Rosetta.
 *
 * It reads CPUID leaf 7, then runs what a game whose copy protection checks the leaf runs when
 * it says yes: CLWB on a variable, RDPID, and a read through a non-canonical address, which it
 * expects to raise an access violation at -1. On a runner without patch 0017 the leaf has none
 * of the three bits. With the fix, or 0017, it has them, CLWB and RDPID run, RDPID gives the
 * processor GetCurrentProcessorNumber gives, and the read faults as on Windows.
 *
 * Then the execution breakpoints Rosetta lacks (Dr0-3, Dr7). As Denuvo's handler does, the
 * handler of a deliberate fault (ud2) arms a breakpoint on the faulting instruction and continues:
 * the debug exception has to come there before the fault does again, with Dr6 naming
 * breakpoint 0. And a breakpoint SetThreadContext arms on a function that does not fault has to
 * stop the thread when it calls it. Without them the ud2 faults again and the call runs through.
 *
 * Exits 0 when all of it held, 2 when the leaf lacks the bits (the bug), 1 otherwise.
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include <windows.h>
#include <cpuid.h>
#include <stdio.h>

static volatile LONG faults;
static ULONG_PTR fault_info[2];

void *ud2_at;  /* the deliberate fault below; global, so the asm can store its address */
void *ud16_at; /* one-byte invalid opcode 0x16 (fast SIGILL / TRAP_x86_DNA path) */
static volatile LONG ud2s, ud16s, steps;
static ULONG_PTR step_at, step_dr6;

/* The ud2 at ud2_at: arm a breakpoint on it the first time, give up the second. The debug
 * exception: note it, disarm, and go past the ud2 when it is the one stopped at. */
static LONG CALLBACK on_breakpoint(EXCEPTION_POINTERS *e)
{
    CONTEXT *c = e->ContextRecord;
    DWORD code = e->ExceptionRecord->ExceptionCode;
    if (code == EXCEPTION_ILLEGAL_INSTRUCTION && (void *)c->Rip == ud16_at) {
        InterlockedIncrement(&ud16s);
        c->Rip += 1;
        return EXCEPTION_CONTINUE_EXECUTION;
    }
    if (code == EXCEPTION_ILLEGAL_INSTRUCTION && (void *)c->Rip == ud2_at) {
        if (InterlockedIncrement(&ud2s) == 1) {
            c->Dr0 = c->Rip;
            c->Dr7 = 1;
        } else {
            c->Dr7 = 0;
            c->Rip += 2;
        }
        return EXCEPTION_CONTINUE_EXECUTION;
    }
    if (code == EXCEPTION_ILLEGAL_INSTRUCTION) {
        const unsigned char *at = (const unsigned char *)c->Rip;
        printf("FAIL: an illegal-instruction exception at %p (%02x %02x %02x %02x), an instruction that runs or is emulated\n",
               (void *)at, at[0], at[1], at[2], at[3]);
        ExitProcess(1);
    }
    if (code == EXCEPTION_SINGLE_STEP) {
        InterlockedIncrement(&steps);
        step_at = (ULONG_PTR)e->ExceptionRecord->ExceptionAddress;
        step_dr6 = c->Dr6;
        c->Dr7 = 0;
        if ((void *)c->Rip == ud2_at) c->Rip += 2;
        return EXCEPTION_CONTINUE_EXECUTION;
    }
    return EXCEPTION_CONTINUE_SEARCH;
}

static __attribute__((noinline)) int target(int x) { return x * 3 + 1; }
static int (*volatile call_target)(int) = target;

struct dr_worker {
    HANDLE target_thread, ready, done;
    int ok;
};

static DWORD WINAPI set_dr_worker(void *arg)
{
    struct dr_worker *w = arg;
    CONTEXT c = { .ContextFlags = CONTEXT_DEBUG_REGISTERS };
    if (WaitForSingleObject(w->ready, 5000) != WAIT_OBJECT_0) return 1;
    Sleep(10);
    if (SuspendThread(w->target_thread) == (DWORD)-1) goto out;
    if (GetThreadContext(w->target_thread, &c)) {
        c.Dr0 = (DWORD64)target;
        c.Dr6 = 0;
        c.Dr7 = 1;
        w->ok = !!SetThreadContext(w->target_thread, &c);
    }
    ResumeThread(w->target_thread);
out:
    SetEvent(w->done);
    return w->ok ? 0 : 1;
}

/* The non-canonical read below is 48 8b 00 (mov rax, [rax]): note the fault, step over it. */
static LONG CALLBACK on_exception(EXCEPTION_POINTERS *e)
{
    if (e->ExceptionRecord->ExceptionCode != EXCEPTION_ACCESS_VIOLATION) return EXCEPTION_CONTINUE_SEARCH;
    fault_info[0] = e->ExceptionRecord->ExceptionInformation[0];
    fault_info[1] = e->ExceptionRecord->ExceptionInformation[1];
    InterlockedIncrement(&faults);
    e->ContextRecord->Rip += 3;
    return EXCEPTION_CONTINUE_EXECUTION;
}

int main(void)
{
    unsigned eax, ebx, ecx, edx;
    volatile ULONG64 line[8] = {1};
    ULONG64 id = ~0ull, value = 0x8000000000000000ull;

    __cpuid_count(7, 0, eax, ebx, ecx, edx);
    printf("leaf 7: ebx %08x ecx %08x\n", ebx, ecx);
    if ((ebx & 0x01800000) != 0x01800000 || !(ecx & 0x00400000)) {
        printf("bug: leaf 7 lacks CLFLUSHOPT, CLWB or RDPID\n");
        return 2;
    }
    AddVectoredExceptionHandler(1, on_exception);

    __asm__ volatile(".byte 0x66, 0x0f, 0xae, 0x30" :: "a"(line) : "memory");  /* clwb [rax] */
    __asm__ volatile(".byte 0xf3, 0x48, 0x0f, 0xc7, 0xf8" : "=a"(id));          /* rdpid rax */
    if (id > 255) { printf("FAIL: RDPID gave %llu\n", (unsigned long long)id); return 1; }

    __asm__ volatile(".byte 0x48, 0x8b, 0x00" : "+a"(value) :: "memory");       /* mov rax, [rax] */
    if (faults != 1 || fault_info[0] != 0 || fault_info[1] != ~(ULONG_PTR)0) {
        printf("FAIL: the non-canonical read gave %ld faults, at %p (flag %lu), not one at -1\n", faults,
               (void *)fault_info[1], (unsigned long)fault_info[0]);
        return 1;
    }
    printf("ok: CLWB ran, RDPID gave processor %llu, the non-canonical read faulted at -1\n", (unsigned long long)id);

    RemoveVectoredExceptionHandler(on_exception);
    AddVectoredExceptionHandler(1, on_breakpoint);
    __asm__ volatile("leaq 1f(%%rip), %%rax\n\tmovq %%rax, ud16_at(%%rip)\n1:\t.byte 0x16" ::: "rax", "memory");
    if (ud16s != 1) {
        printf("FAIL: invalid opcode 0x16 at %p gave %ld illegal-instruction exceptions, not 1\n", ud16_at, ud16s);
        return 1;
    }
    /* Instructions that begin with a prefix, not with 0f: the fast SIGILL path must leave them to
     * whoever emulates them, and none may reach the game as an illegal instruction (on_breakpoint
     * fails the check for one). */
    {
        unsigned xcr_lo = 0, xcr_hi = 0;
        __asm__ volatile(".byte 0x66, 0x0f, 0x1f, 0x44, 0x00, 0x00");               /* nopw 0(%rax,%rax,1) */
        __asm__ volatile(".byte 0x66, 0x2e, 0x0f, 0x1f, 0x84, 0x00, 0, 0, 0, 0");   /* nopw %cs:0(%rax,%rax,1) */
        __asm__ volatile(".byte 0xf3, 0x0f, 0x1e, 0xfa");                           /* endbr64 */
        __asm__ volatile(".byte 0x48, 0x0f, 0x1f, 0x00");                           /* nopq (%rax) */
        __cpuid_count(1, 0, eax, ebx, ecx, edx);
        if (ecx & 0x08000000)                                                       /* OSXSAVE */
            __asm__ volatile(".byte 0x0f, 0x01, 0xd0" : "=a"(xcr_lo), "=d"(xcr_hi) : "c"(0));   /* xgetbv */
        printf("ok: prefixed nops ran%s\n", (ecx & 0x08000000) ? ", xgetbv ran" : "");
        (void)xcr_lo; (void)xcr_hi;
    }
    __asm__ volatile("leaq 1f(%%rip), %%rax\n\tmovq %%rax, ud2_at(%%rip)\n1:\tud2" ::: "rax", "memory");
    if (ud2s != 1 || steps != 1 || step_at != (ULONG_PTR)ud2_at || !(step_dr6 & 1)) {
        printf("FAIL: a breakpoint on the faulting ud2 at %p: %ld faults, %ld debug exceptions (at %p, Dr6 %#llx)\n",
               ud2_at, ud2s, steps, (void *)step_at, (unsigned long long)step_dr6);
        return 1;
    }
    {
        CONTEXT c = { .ContextFlags = CONTEXT_DEBUG_REGISTERS };
        int r;
        c.Dr0 = (DWORD64)target;
        c.Dr7 = 1;
        if (!SetThreadContext(GetCurrentThread(), &c)) { printf("FAIL: SetThreadContext\n"); return 1; }
        r = call_target(4);
        if (steps != 2 || step_at != (ULONG_PTR)target || r != 13) {
            printf("FAIL: a breakpoint on a call of %p: %ld debug exceptions in all (last at %p), result %d\n",
                   (void *)target, steps, (void *)step_at, r);
            return 1;
        }
    }
    {
        HANDLE self = OpenThread(THREAD_ALL_ACCESS, FALSE, GetCurrentThreadId());
        CONTEXT c = { .ContextFlags = CONTEXT_DEBUG_REGISTERS };
        int r;
        if (!self) { printf("FAIL: OpenThread\n"); return 1; }
        c.Dr0 = (DWORD64)target;
        c.Dr7 = 1;
        step_at = 0;
        step_dr6 = 0;
        if (!SetThreadContext(self, &c)) { printf("FAIL: SetThreadContext (OpenThread)\n"); CloseHandle(self); return 1; }
        CloseHandle(self);
        r = call_target(4);
        if (steps != 3 || step_at != (ULONG_PTR)target || !(step_dr6 & 1) || r != 13) {
            printf("FAIL: a breakpoint via OpenThread on %p: %ld debug exceptions in all (last at %p, Dr6 %#llx), result %d\n",
                   (void *)target, steps, (void *)step_at, (unsigned long long)step_dr6, r);
            return 1;
        }
    }
    {
        struct dr_worker w = {0};
        HANDLE worker;
        int r;
        w.target_thread = OpenThread(THREAD_ALL_ACCESS, FALSE, GetCurrentThreadId());
        w.ready = CreateEventA(NULL, FALSE, FALSE, NULL);
        w.done = CreateEventA(NULL, FALSE, FALSE, NULL);
        if (!w.target_thread || !w.ready || !w.done) { printf("FAIL: cross-thread setup\n"); return 1; }
        worker = CreateThread(NULL, 0, set_dr_worker, &w, 0, NULL);
        if (!worker) { printf("FAIL: CreateThread\n"); return 1; }
        if (SignalObjectAndWait(w.ready, w.done, 5000, FALSE) != WAIT_OBJECT_0) {
            printf("FAIL: SignalObjectAndWait\n");
            return 1;
        }
        WaitForSingleObject(worker, 5000);
        CloseHandle(worker);
        CloseHandle(w.done);
        CloseHandle(w.ready);
        CloseHandle(w.target_thread);
        if (!w.ok) { printf("FAIL: cross-thread SetThreadContext\n"); return 1; }
        step_at = 0;
        step_dr6 = 0;
        r = call_target(4);
        if (steps != 4 || step_at != (ULONG_PTR)target || !(step_dr6 & 1) || r != 13) {
            printf("FAIL: a cross-thread breakpoint on %p: %ld debug exceptions in all (last at %p, Dr6 %#llx), result %d\n",
                   (void *)target, steps, (void *)step_at, (unsigned long long)step_dr6, r);
            return 1;
        }
    }
    {
        char exe[MAX_PATH];
        DWORD len = GetModuleFileNameA(NULL, exe, sizeof(exe));
        STARTUPINFOA si = { .cb = sizeof(si) };
        PROCESS_INFORMATION pi = {0};
        CONTEXT self_c = { .ContextFlags = CONTEXT_DEBUG_REGISTERS };
        CONTEXT child_c = { .ContextFlags = CONTEXT_DEBUG_REGISTERS };
        BOOL ok;
        DWORD err = 0;
        int r;
        if (!len || len >= sizeof(exe)) { printf("FAIL: GetModuleFileNameA\n"); return 1; }
        self_c.Dr0 = (DWORD64)target;
        self_c.Dr7 = 1;
        if (!SetThreadContext(GetCurrentThread(), &self_c)) { printf("FAIL: SetThreadContext (before child)\n"); return 1; }
        if (!CreateProcessA(exe, NULL, NULL, NULL, FALSE, CREATE_SUSPENDED, NULL, NULL, &si, &pi)) {
            printf("FAIL: CreateProcessA (err %lu)\n", (unsigned long)GetLastError());
            return 1;
        }
        child_c.Dr0 = (DWORD64)on_breakpoint;
        child_c.Dr7 = 1;
        ok = SetThreadContext(pi.hThread, &child_c);
        if (!ok) err = GetLastError();
        TerminateProcess(pi.hProcess, 0);
        WaitForSingleObject(pi.hProcess, 5000);
        CloseHandle(pi.hThread);
        CloseHandle(pi.hProcess);
        if (!ok) {
            printf("FAIL: SetThreadContext on suspended child thread (err %lu)\n", (unsigned long)err);
            return 1;
        }
        step_at = 0;
        step_dr6 = 0;
        r = call_target(4);
        if (steps != 5 || step_at != (ULONG_PTR)target || !(step_dr6 & 1) || r != 13) {
            printf("FAIL: our breakpoint after child SetThreadContext on %p: %ld debug exceptions in all (last at %p, Dr6 %#llx), result %d\n",
                   (void *)target, steps, (void *)step_at, (unsigned long long)step_dr6, r);
            return 1;
        }
    }
    printf("ok: execution breakpoints stop the thread on a faulting instruction and on a call (self, OpenThread, cross-thread, child)\n");
    return 0;
}
