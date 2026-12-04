// Checks mgf_syscall_slot against a real ntdll.so, natively and without Wine: the entry of a
// syscall is found as the table has it, and found again, the same one, after someone else has
// put a hook in it, which is what NotProton's plugin-host does to NtMapViewOfSection and
// NtMapViewOfSectionEx in a game with a row that loads a Windows DLL (mgf_hooks.h).
//
//   syscall-slot-check <ntdll.so>      (built for the file's architecture)
//
// Exit 0 when every case holds; each failure is one line.
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: GPL-3.0-or-later

#include <mach-o/dyld.h>
#include <mach/mach.h>
#include <stdio.h>

#include "mgf_hooks.h"

static void *g_lib;

static uintptr_t symbol(const struct mach_header_64 *mh, intptr_t slide, const char *name) {
    (void)mh, (void)slide;
    return (uintptr_t)dlsym(g_lib, name + 1);
}

static void foreign_hook(void) {}
static void foreign_hook_ex(void) {}

static int write_entry(uintptr_t *slot, uintptr_t value) {
    vm_address_t page = (vm_address_t)slot & ~(vm_address_t)(vm_page_size - 1);
    if (vm_protect(mach_task_self(), page, vm_page_size, 0, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY)) return 0;
    *slot = value;
    return 1;
}

static void forget(void) { memset(mgf_taken_slots, 0, sizeof(mgf_taken_slots)); }

int main(int argc, char **argv) {
    static const char *const NAMES[] = {"_NtMapViewOfSection", "_NtMapViewOfSectionEx", "_NtSetTimer",
                                        "_NtQueryValueKey"};
    enum { N = sizeof(NAMES) / sizeof(NAMES[0]) };
    struct np_plugin_api api = {.symbol = symbol};
    const struct mach_header_64 *mh = NULL;
    intptr_t slide = 0;
    uintptr_t *first[N], held[N], old;
    int bad = 0;
    if (argc < 2 || !(g_lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL))) {
        fprintf(stderr, "syscall-slot-check: %s\n", argc < 2 ? "which ntdll.so?" : dlerror());
        return 2;
    }
    for (uint32_t i = 0; i < _dyld_image_count() && !mh; i++)
        if (!strcmp(_dyld_get_image_name(i), argv[1])) {
            mh = (const struct mach_header_64 *)_dyld_get_image_header(i);
            slide = _dyld_get_image_vmaddr_slide(i);
        }
    if (!mh) {
        fprintf(stderr, "syscall-slot-check: %s is not among the loaded images\n", argv[1]);
        return 2;
    }
    for (int i = 0; i < N; i++) {
        forget();
        first[i] = mgf_syscall_slot(&api, mh, slide, NAMES[i], &held[i]);
        if (!first[i]) printf("FAIL: %s has no entry in the table as it is\n", NAMES[i]), bad++;
    }
    if (bad) return 1;
    if (first[0] == first[1]) printf("FAIL: the two map calls share an entry\n"), bad++;
    // Someone takes both map entries, as plugin-host does.
    if (!write_entry(first[0], (uintptr_t)foreign_hook) || !write_entry(first[1], (uintptr_t)foreign_hook_ex)) {
        fprintf(stderr, "syscall-slot-check: the table can't be written\n");
        return 2;
    }
    for (int i = 0; i < N; i++) {
        uintptr_t want = i == 0 ? (uintptr_t)foreign_hook : i == 1 ? (uintptr_t)foreign_hook_ex : held[i];
        forget();
        uintptr_t *slot = mgf_syscall_slot(&api, mh, slide, NAMES[i], &old);
        if (slot != first[i]) printf("FAIL: with the map entries taken, %s gives %s\n", NAMES[i],
                                     slot ? "another entry" : "none"), bad++;
        else if (old != want) printf("FAIL: %s's entry is said to hold %#lx, not %#lx\n", NAMES[i],
                                     (unsigned long)old, (unsigned long)want), bad++;
    }
    // One of MacGameFix's libraries has it, then the other asks: the same entry, holding the first one's hook.
    forget();
    mgf_syscall_slot(&api, mh, slide, NAMES[0], &old);
    write_entry(first[0], (uintptr_t)main);
    if (mgf_syscall_slot(&api, mh, slide, NAMES[0], &old) != first[0] || old != (uintptr_t)main)
        printf("FAIL: the second library is not given the first one's entry\n"), bad++;
    {
        struct mgf_service_table *t = (struct mgf_service_table *)symbol(mh, slide, "_KeServiceDescriptorTable");
        uintptr_t *file = malloc(sizeof(*file) * t->limit);
        if (!mgf_file_table(mh, slide, t->table, file, t->limit)) printf("FAIL: the file's table is not read\n"), bad++;
        // A table that differs from the file in more than a few entries is not the file's: not used.
        uintptr_t kept[16];
        for (int i = 0; i < 16; i++) {
            kept[i] = (uintptr_t)t->table[60 + i];
            write_entry((uintptr_t *)&t->table[60 + i], (uintptr_t)foreign_hook);
        }
        if (mgf_file_table(mh, slide, t->table, file, t->limit))
            printf("FAIL: a table with 18 entries that are not the file's is taken for it\n"), bad++;
        forget();
        if (mgf_syscall_slot(&api, mh, slide, NAMES[1], &old))
            printf("FAIL: an entry is named from a file that does not match the table\n"), bad++;
        for (int i = 0; i < 16; i++) write_entry((uintptr_t *)&t->table[60 + i], kept[i]);
        printf("%s: %u entries, map %ld, map ex %ld\n", argv[1], t->limit, (long)(first[0] - (uintptr_t *)t->table),
               (long)(first[1] - (uintptr_t *)t->table));
        free(file);
    }
    if (!bad) printf("syscall-slot-check: ok\n");
    return bad ? 1 : 0;
}
