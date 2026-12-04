/* stepping.c -- a thread that faults or single-steps with the trap flag set, alone and while another thread
 * suspends it. Written for Rayman Origins Enhanced Edition, whose copy protection does both at start
 * (engine/README.md, "Rayman Origins Enhanced Edition meets the exceptions' half").
 *
 * Each case runs in a thread of its own and the program says whether that thread went on, died or hangs:
 *
 *   0 to 4   an undefined instruction, then the trap flag followed by a nop, an undefined instruction, a read of 0
 *            and CLWB. A CPU delivers the fault with TF in its EFlags; a handler that clears TF and steps over the
 *            instruction lets the thread go on.
 *   5        single-stepping a loop for 2 s, alone.
 *   6        the same while the main thread suspends and resumes it.
 *   7        the same while the main thread suspends it, reads its context and resumes it.
 *
 * Measured 2026-12-03 under Rosetta, CrossOver Preview 41303 (NotProton's runner): 0 to 5 pass with and without
 * mgf-engine.dylib. 6 leaves the thread in usr1_handler for ever and 7 hangs the process, without the library and
 * with rosetta-cpu alone; both pass with direct-syscall armed.
 *
 *   x86_64-w64-mingw32-clang -O1 -Wall -o stepping.exe stepping.c
 *   wine stepping.exe          every case
 *   wine stepping.exe 6        one case; 7 can hang for good without the fix, so end it from outside
 *
 * The exit code is the number of cases whose thread did not go on. Not part of build-engine.sh's checks.
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#include <windows.h>
#include <stdio.h>

static DWORD codes[16], eflags[16]; static DWORD64 at[16]; static volatile LONG seen;
static volatile LONG keep_stepping, stop_stepping;
static volatile LONG skip;   /* bytes of the faulting instruction */

static LONG CALLBACK veh(EXCEPTION_POINTERS *p)
{
    LONG i = InterlockedIncrement(&seen) - 1;
    DWORD code = p->ExceptionRecord->ExceptionCode;
    if (i < 16) { codes[i] = code; eflags[i] = p->ContextRecord->EFlags; at[i] = (DWORD64)p->ExceptionRecord->ExceptionAddress; }
    if (code == EXCEPTION_SINGLE_STEP)
    {
        if (keep_stepping && !stop_stepping) p->ContextRecord->EFlags |= 0x100; else p->ContextRecord->EFlags &= ~0x100;
        return EXCEPTION_CONTINUE_EXECUTION;
    }
    if (code == EXCEPTION_ILLEGAL_INSTRUCTION || code == EXCEPTION_ACCESS_VIOLATION)
    {
        p->ContextRecord->Rip += skip;
        p->ContextRecord->EFlags &= ~0x100;
        return EXCEPTION_CONTINUE_EXECUTION;
    }
    return EXCEPTION_CONTINUE_SEARCH;
}

#define TF_ON "pushfq\n orl $0x100, (%rsp)\n popfq\n"
__asm__(".text\n.globl case_nop\ncase_nop:\n" TF_ON "nop\n nop\n nop\n ret\n");
__asm__(".text\n.globl case_ud2\ncase_ud2:\n" TF_ON "ud2\n nop\n ret\n");
__asm__(".text\n.globl case_read\ncase_read:\n xorl %eax, %eax\n" TF_ON "movl (%rax), %ecx\n nop\n ret\n");
__asm__(".text\n.globl case_clwb\ncase_clwb:\n" TF_ON ".byte 0x66, 0x0f, 0xae, 0x34, 0x24\n nop\n ret\n");   /* clwb (%rsp) */
__asm__(".text\n.globl case_plain_ud2\ncase_plain_ud2:\n ud2\n nop\n ret\n");
__asm__(".text\n.globl case_loop\ncase_loop:\n" TF_ON "1: movl stop_stepping(%rip), %eax\n addl $1, %ecx\n testl %eax, %eax\n jz 1b\n nop\n ret\n");
extern void case_loop(void);
extern void case_nop(void), case_ud2(void), case_read(void), case_clwb(void), case_plain_ud2(void);

static struct { const char *name; void (*fn)(void); LONG skip; } cases[] = {
    { "ud2, no trap flag", case_plain_ud2, 2 },
    { "trap flag, then nop", case_nop, 0 },
    { "trap flag, then ud2", case_ud2, 2 },
    { "trap flag, then a read of 0", case_read, 2 },
    { "trap flag, then clwb", case_clwb, 5 },
    { "stepping, alone, 2 s", case_loop, 0 },
    { "stepping while suspended", case_loop, 0 },
    { "stepping while its context is read", case_loop, 0 },
};

static volatile LONG done;
static DWORD WINAPI run(void *arg) { ((void (*)(void))arg)(); InterlockedExchange(&done, 1); return 0; }

int main(int argc, char **argv)
{
    unsigned i, failed = 0; LONG k;
    AddVectoredExceptionHandler(1, veh);
    for (i = 0; i < sizeof(cases) / sizeof(cases[0]); i++)
    {
        HANDLE t; DWORD w;
        if (argc > 1 && (unsigned)atoi(argv[1]) != i) continue;
        seen = 0; done = 0; skip = cases[i].skip;
        keep_stepping = cases[i].fn == case_loop; stop_stepping = 0;
        t = CreateThread(NULL, 0, run, (void *)cases[i].fn, 0, NULL);
        if (keep_stepping)
        {
            DWORD until = GetTickCount() + 2000; unsigned rounds = 0;
            while (GetTickCount() < until && WaitForSingleObject(t, 0) == WAIT_TIMEOUT)
            {
                if (i == 6) { SuspendThread(t); ResumeThread(t); rounds++; }
                else if (i == 7) { CONTEXT c; c.ContextFlags = CONTEXT_ALL; SuspendThread(t); GetThreadContext(t, &c); ResumeThread(t); rounds++; }
                else Sleep(10);
            }
            stop_stepping = 1;
            printf("  (%u rounds) ", rounds);
        }
        w = WaitForSingleObject(t, 5000);
        printf("%-28s: %s", cases[i].name, done ? "the thread went on" : w == WAIT_TIMEOUT ? "the thread HANGS" : "the thread DIED");
        for (k = 0; k < seen && k < (keep_stepping ? 2 : 16); k++) printf("; %08lx at +%lld tf=%d", (unsigned long)codes[k], (long long)(at[k] - (DWORD64)cases[i].fn), !!(eflags[k] & 0x100));
        if (seen > (keep_stepping ? 2 : 16)) printf("; ... %ld exceptions", (long)seen);
        printf("\n"); fflush(stdout);
        if (!done) failed++;
        if (w == WAIT_TIMEOUT) TerminateThread(t, 0);
        CloseHandle(t);
    }
    return failed;
}
