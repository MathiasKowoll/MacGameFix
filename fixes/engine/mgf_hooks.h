// What MacGameFix's NotProton plugins share on top of NotProton's plugin host
// (app/notproton-plugins/notproton_plugin.h).
//
// mgf_syscall_slot finds a function's entry in ntdll.so's syscall table even when the entry is
// not the function itself. The host's count_pointers looks for pointers to the exported
// function, which is what the table holds for most syscalls; for some, the compiler put a
// thunk in the table instead, a few instructions that extend a narrow argument and jump to the
// function. NtSetTimer on CrossOver Preview 41303's x86_64 ntdll.so, slot 0x62:
//     45 0f b6 c0        movzx r8d, r8b        (its BOOLEAN resume)
//     e9 <rel32>         jmp   NtSetTimer
// With the host alone such a syscall can't be hooked: no table entry points at the function.
//
// This reads KeServiceDescriptorTable, which ntdll.so exports, and takes the one entry that is
// the function or a thunk whose first jmp, within its first 24 bytes, lands on the function. A
// hook put in that entry chains to what the entry held, the thunk included, so the narrow
// argument is still extended as the dispatcher's callers expect.
//
// mgf_signal_first (mgf-signals.c) puts a fix's handler for a signal before Wine's: Wine
// installs its own late, from ntdll.so, and mgf-signals.c says how they are kept in front.
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: GPL-3.0-or-later

#ifndef MGF_HOOKS_H
#define MGF_HOOKS_H

#include <dlfcn.h>
#include "../../app/notproton-plugins/notproton_plugin.h"

#include <mach-o/loader.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct mgf_service_table {
    void **table;
    uintptr_t *counters;
    uint32_t limit;
    unsigned char *arguments;
};

// Where a thunk at `at` jumps, or 0: the first jmp in its first 24 bytes. On x86-64 an E9 jmp.
// On arm64 an unconditional b; the FEX side's ntdll.so (41303) has thunks of its own, packed
// one after the other with nops between them, so only the first b counts:
//     12001c84  and  w4, w4, #0xff       NtSetTimer, slot 0x62: its BOOLEAN resume
//     17ffefc1  b    NtSetTimer
//     b9400be8  ldr  w8, [sp, #8]        NtMapViewOfSection, slot 0x28: a narrow stack argument
//     b90007e8  str  w8, [sp, #4]
//     14005c8c  b    NtMapViewOfSection
static inline uintptr_t mgf_thunk_target(uintptr_t at) {
#if defined(__x86_64__)
    const unsigned char *b = (const unsigned char *)at;
    for (int i = 0; i + 5 <= 24; i++) {
        if (b[i] == 0xe9) {
            int32_t rel;
            memcpy(&rel, b + i + 1, 4);
            return at + i + 5 + (intptr_t)rel;
        }
        if (b[i] == 0xc3) return 0;  // a ret first: not a thunk
    }
#elif defined(__aarch64__)
    for (int i = 0; i < 6; i++) {
        uint32_t ins;
        memcpy(&ins, (const void *)(at + 4 * i), 4);
        if ((ins & 0xfc000000) == 0x14000000) {  // b <imm26>
            int32_t imm = (int32_t)(ins << 6) >> 6;
            return at + 4 * i + (intptr_t)imm * 4;
        }
        if ((ins & 0xfffffc1f) == 0xd65f0000) return 0;  // a ret first: not a thunk
    }
#else
    (void)at;
#endif
    return 0;
}

// A 32-bit argument of a syscall that is passed on the stack, after the eighth. Wine's syscall
// dispatcher passes stack arguments in 8-byte slots, as Windows does. On arm64, Apple's ABI packs
// them to their own size, so the FEX side's ntdll.so has a thunk that repacks them
// (NtMapViewOfSection's at slot 0x28, above). A hook in that entry sees the slots as the
// dispatcher left them, so it takes such an argument as a whole slot, and it passes the slot on
// to the thunk the same way.
#if defined(__aarch64__)
typedef uint64_t mgf_stack_u32;
#else
typedef uint32_t mgf_stack_u32;
#endif

// Two of MacGameFix's libraries can want the same entry in one game: mgf-engine's package-family
// and mgf-controls both take NtMapViewOfSection, and EA SPORTS FC 27 has both rows on. Once one
// has put its hook there the entry no longer points at the function, and the other would find
// none (measured 2026-11-27: whichever library loaded second was not armed). So each entry
// found is kept in one table for the whole process, mgf_taken_slots, which every library defines
// and all read from the library that loaded first; the second library is given the same entry,
// and chains to the first one's hook.
struct mgf_taken_slot {
    uintptr_t fn;
    uintptr_t *slot;
};
#define MGF_TAKEN_SLOTS 32
__attribute__((weak, visibility("default"))) struct mgf_taken_slot mgf_taken_slots[MGF_TAKEN_SLOTS];

// The syscall table as ntdll.so's file has it, `count` entries, each made the address it has in
// this process; 0 when it cannot be read. For an entry that no longer holds its function:
// NotProton's plugin-host takes NtMapViewOfSection (and NtMapViewOfSectionEx) for itself as
// soon as a game has a row that loads a Windows DLL or patches a Windows module, before any
// plugin is armed, and the entry then points into plugin-host.dylib (2026-12-04, NotProton
// 1.2.9.3: Rayman Legends Retold with a DLL row on, and the controls' Windows side was left
// out in every process of the game). The file still says which function each entry is for.
//
// A pointer in the file is the address the linker gave it (CrossOver 26.3's ntdll.so: classic
// rebases) or a chained fixup whose low 36 bits are that address or the offset from the image's
// start (Preview 41303's, both sides). ntdll.so is linked at 0, so the three read the same:
// low 36 bits, plus where the image is. That is checked, not assumed: the entries read this way
// must be the live ones for all but a few, or the file is not used.
static inline int mgf_file_table(const struct mach_header_64 *mh, intptr_t slide, const void *table,
                                 uintptr_t *out, uint32_t count) {
    const struct load_command *lc = (const struct load_command *)(mh + 1);
    const uintptr_t *live = (const uintptr_t *)table;
    uint64_t at = 0, base = 0, slice = 0;
    uint32_t same = 0;
    Dl_info info;
    FILE *file;
    int have = 0, text = 0;
    if (!count || !dladdr(mh, &info) || !info.dli_fname) return 0;
    for (uint32_t i = 0; i < mh->ncmds; i++, lc = (const struct load_command *)((const char *)lc + lc->cmdsize)) {
        const struct segment_command_64 *seg = (const struct segment_command_64 *)lc;
        uintptr_t lo;
        if (lc->cmd != LC_SEGMENT_64) continue;
        if (!strcmp(seg->segname, "__TEXT")) base = seg->vmaddr, text = 1;
        lo = (uintptr_t)seg->vmaddr + (uintptr_t)slide;
        if ((uintptr_t)table >= lo && (uintptr_t)table + 8ull * count <= lo + seg->filesize)
            at = seg->fileoff + ((uintptr_t)table - lo), have = 1;
    }
    if (!have || !text || !(file = fopen(info.dli_fname, "rb"))) return 0;
    {   // a universal file: the slice of this process's architecture
        unsigned char head[8], arch[20];
        if (fread(head, 1, 8, file) == 8 && head[0] == 0xca && head[1] == 0xfe && head[2] == 0xba && head[3] == 0xbe) {
            uint32_t n = (uint32_t)head[4] << 24 | (uint32_t)head[5] << 16 | (uint32_t)head[6] << 8 | head[7];
            have = 0;
            for (uint32_t i = 0; i < n && i < 8 && !have; i++) {
                if (fread(arch, 1, 20, file) != 20) break;
                uint32_t type = (uint32_t)arch[0] << 24 | (uint32_t)arch[1] << 16 | (uint32_t)arch[2] << 8 | arch[3];
                if (type != (uint32_t)mh->cputype) continue;
                slice = (uint64_t)arch[8] << 24 | (uint64_t)arch[9] << 16 | (uint64_t)arch[10] << 8 | arch[11];
                have = 1;
            }
        }
    }
    if (have && (fseeko(file, (off_t)(slice + at), SEEK_SET) || fread(out, 8, count, file) != count)) have = 0;
    fclose(file);
    if (!have) return 0;
    for (uint32_t i = 0; i < count; i++) {
        out[i] = out[i] ? (uintptr_t)((out[i] & 0xfffffffffull) - base) + (uintptr_t)mh : 0;
        if (out[i] == live[i]) same++;
    }
    return same + 8 >= count && same * 4 >= count * 3;
}

// The syscall table's one entry for `name` (as nm spells it, with its underscore), the entry
// itself or a thunk to it; NULL when there is none or more than one. *old gets what it holds:
// the function, its thunk, the hook another of MacGameFix's libraries put there, or the hook of
// someone else who took the entry first (mgf_file_table), which the caller's hook chains to.
static inline uintptr_t *mgf_syscall_slot(const struct np_plugin_api *api, const struct mach_header_64 *mh,
                                          intptr_t slide, const char *name, uintptr_t *old) {
    struct mgf_service_table *t = (struct mgf_service_table *)api->symbol(mh, slide, "_KeServiceDescriptorTable");
    struct mgf_taken_slot *taken = dlsym(RTLD_DEFAULT, "mgf_taken_slots");
    uintptr_t fn = api->symbol(mh, slide, name);
    uintptr_t *found = NULL;
    int count = 0;
    if (!t || !fn || !t->table || t->limit > 4096) return NULL;
    if (!taken) taken = mgf_taken_slots;
    for (int i = 0; i < MGF_TAKEN_SLOTS; i++)
        if (taken[i].fn == fn) {
            *old = *taken[i].slot;
            return taken[i].slot;
        }
    for (uint32_t i = 0; i < t->limit; i++) {
        uintptr_t entry = (uintptr_t)t->table[i];
        if (entry == fn || (entry && mgf_thunk_target(entry) == fn)) {
            found = (uintptr_t *)&t->table[i];
            count++;
        }
    }
    if (!count) {
        // No entry holds the function: someone took it. The file says which entry was its.
        uintptr_t *file = malloc(sizeof(*file) * t->limit);
        if (file && mgf_file_table(mh, slide, t->table, file, t->limit))
            for (uint32_t i = 0; i < t->limit; i++) {
                // an entry that is as the file has it was looked at above
                if (!file[i] || file[i] == (uintptr_t)t->table[i]) continue;
                if (file[i] == fn || mgf_thunk_target(file[i]) == fn) {
                    found = (uintptr_t *)&t->table[i];
                    count++;
                }
            }
        free(file);
    }
    if (count != 1) return NULL;
    for (int i = 0; i < MGF_TAKEN_SLOTS; i++)
        if (!taken[i].fn) {
            taken[i].slot = found;
            taken[i].fn = fn;
            break;
        }
    *old = *found;
    return found;
}

// Whether what an entry holds is a hook and not `name`'s function or its thunk: one of
// MacGameFix's, or someone else's who took the entry first. A caller says so in its log, as the
// game then runs through both.
static inline int mgf_slot_hooked(const struct np_plugin_api *api, const struct mach_header_64 *mh, intptr_t slide,
                                  const char *name, uintptr_t held) {
    uintptr_t fn = api->symbol(mh, slide, name);
    return held != fn && mgf_thunk_target(held) != fn;
}

#include <signal.h>
#include <sys/ucontext.h>

// A fix's handler: 1 when it dealt with the signal (the thread resumes from the context as the
// handler left it), 0 to pass it on, to the next fix's and then to Wine's.
typedef int (*mgf_signal_fn)(int sig, siginfo_t *info, ucontext_t *context);

// Puts `fn` before the handler ntdll.so will install for `sig`; called from a fix's arm, when
// ntdll.so has loaded and before its process setup. 0 when it cannot.
int mgf_signal_first(const struct np_plugin_api *api, const struct mach_header_64 *mh, intptr_t slide, int sig,
                     mgf_signal_fn fn);

// Called once Wine's handler for `sig` has returned to it, with the context as it is then and
// the instruction pointer the thread had when the signal came. Same conditions as above.
typedef void (*mgf_signal_after_fn)(int sig, siginfo_t *info, ucontext_t *context, uintptr_t pc);
int mgf_signal_after(const struct np_plugin_api *api, const struct mach_header_64 *mh, intptr_t slide, int sig,
                     mgf_signal_after_fn fn);

// Wine's own handler for `sig`, once ntdll.so has installed it behind ours (NULL before): a fix
// that turns one signal into another hands the context to it. Read it from a handler, not at arm.
void (*mgf_signal_wine(int sig))(int, siginfo_t *, void *);

#endif
