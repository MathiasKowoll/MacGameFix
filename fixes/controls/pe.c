// See pe.h.
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: LGPL-2.1-or-later

#include "pe.h"
#include "nt.h"
#include "pad.h"
#include "../engine/mgf_hooks.h"
#if defined(__aarch64__)
#include <libkern/OSCacheControl.h>
#endif

#define CURRENT_PROCESS ((HANDLE)(intptr_t)-1)
#define MEM_COMMIT 0x1000
#define MEM_RESERVE 0x2000
#define MEM_RELEASE 0x8000
#define PAGE_READWRITE 0x04
#define PAGE_EXECUTE_READ 0x20

// ntdll.so is built for the host ABI, not ms_abi.
typedef NTSTATUS (*map_fn)(HANDLE section, HANDLE process, void **addr, uintptr_t zero_bits, size_t commit,
                           const int64_t *offset, size_t *size, uint32_t inherit, mgf_stack_u32 type,
                           mgf_stack_u32 protect);
typedef NTSTATUS (*alloc_fn)(HANDLE process, void **addr, uintptr_t zero_bits, size_t *size, uint32_t type,
                             uint32_t protect);
typedef NTSTATUS (*protect_fn)(HANDLE process, void **addr, size_t *size, uint32_t prot, uint32_t *old);
typedef NTSTATUS (*free_fn)(HANDLE process, void **addr, size_t *size, uint32_t type);
typedef NTSTATUS (*query_fn)(HANDLE process, const void *addr, int info_class, void *info, size_t size, size_t *got);

// MEMORY_BASIC_INFORMATION, for NtQueryVirtualMemory's MemoryBasicInformation (class 0).
struct memory_info {
    void *base, *allocation_base;
    uint32_t allocation_protect;
    uint16_t partition;
    size_t region_size;
    uint32_t state, protect, type;
};
#define MEM_IMAGE 0x1000000

// A hybrid image (FEX side) is mapped with this one: it says which machine's view is wanted.
typedef NTSTATUS (*map_ex_fn)(HANDLE section, HANDLE process, void **addr, const int64_t *offset, size_t *size,
                              uint32_t type, uint32_t protect, void *parameters, mgf_stack_u32 count);

static map_fn real_map;
#if defined(__aarch64__)
static map_ex_fn real_map_ex;
#endif
static alloc_fn alloc;
static protect_fn protect;
static free_fn release;
static query_fn query;

static struct {
    const char *dll;
    pe_mapped_fn fn;
    uint8_t *taken;  // the view given to fn, which keeps pointers into it
} wanted[24];
static unsigned wanted_count;

struct export_directory {
    uint32_t characteristics, time_date_stamp;
    uint16_t major, minor;
    uint32_t name, base, number_of_functions, number_of_names;
    uint32_t address_of_functions, address_of_names, address_of_name_ordinals;
};

void pe_on_map(const char *dll, pe_mapped_fn fn) {
    if (wanted_count == sizeof(wanted) / sizeof(*wanted)) return;
    wanted[wanted_count].dll = dll;
    wanted[wanted_count++].fn = fn;
}

// The export directory of a 64-bit image mapped as an image, with its size; NULL for anything else.
static struct export_directory *exports_of(uint8_t *base, size_t mapped, uint32_t *image_size, uint32_t *dir_size) {
    if (mapped < 0x1000 || base[0] != 'M' || base[1] != 'Z') return NULL;
    uint32_t nt = *(uint32_t *)(base + 0x3c);
    if (nt > 0x1000 - 0x108 || memcmp(base + nt, "PE\0\0", 4)) return NULL;
    uint8_t *opt = base + nt + 24;
    if (*(uint16_t *)opt != 0x20b) return NULL;     // PE32+
    if (*(uint32_t *)(opt + 108) < 1) return NULL;  // NumberOfRvaAndSizes
    uint32_t dir = *(uint32_t *)(opt + 112), size = *(uint32_t *)(opt + 116);
    *image_size = *(uint32_t *)(opt + 56);          // SizeOfImage
    // A file mapped as data has its sections where the file has them, not at their RVAs.
    if (mapped < *image_size) return NULL;
    if (!dir || size < sizeof(struct export_directory) || (uint64_t)dir + size > *image_size) return NULL;
    *dir_size = size;
    return (struct export_directory *)(base + dir);
}

static bool named(const struct pe_image *image, const struct export_directory *d, const char *want) {
    if (d->name >= image->size - 64) return false;
    const char *name = (const char *)image->base + d->name;
    for (; *want; name++, want++)
        if ((*name | 0x20) != (*want | 0x20)) return false;
    return !*name;
}

static bool headers(const struct pe_image *image, uint8_t **opt, uint8_t **sections, unsigned *count);

static struct export_directory *directory(const struct pe_image *image, uint32_t *dir_size) {
    uint32_t image_size;
    return exports_of(image->base, image->size, &image_size, dir_size);
}

// The function array's entry for an export by name.
static uint32_t *entry_of(const struct pe_image *image, const char *name, uint32_t *dir_size) {
    struct export_directory *d = directory(image, dir_size);
    if (!d) return NULL;
    uint64_t names_end = (uint64_t)d->address_of_names + (uint64_t)d->number_of_names * 4;
    uint64_t ordinals_end = (uint64_t)d->address_of_name_ordinals + (uint64_t)d->number_of_names * 2;
    uint64_t functions_end = (uint64_t)d->address_of_functions + (uint64_t)d->number_of_functions * 4;
    if (names_end > image->size || ordinals_end > image->size || functions_end > image->size) return NULL;
    const uint32_t *names = (const uint32_t *)(image->base + d->address_of_names);
    const uint16_t *ordinals = (const uint16_t *)(image->base + d->address_of_name_ordinals);
    uint32_t *functions = (uint32_t *)(image->base + d->address_of_functions);
    size_t length = strlen(name) + 1;
    for (uint32_t i = 0; i < d->number_of_names; i++) {
        if ((uint64_t)names[i] + length > image->size) continue;
        if (memcmp(image->base + names[i], name, length)) continue;
        return ordinals[i] < d->number_of_functions ? &functions[ordinals[i]] : NULL;
    }
    return NULL;
}

uint8_t *pe_export(const struct pe_image *image, const char *name) {
    uint32_t dir_size;
    uint32_t *entry = entry_of(image, name, &dir_size);
    if (!entry || !*entry || *entry >= image->size) return NULL;
    // An address inside the export directory is a forward to another module, not code.
    uint8_t *at = image->base + *entry, *d = (uint8_t *)directory(image, &dir_size);
    if (at >= d && at < d + dir_size) return NULL;
    return at;
}

#if defined(__aarch64__)
// The FEX side. FEX runs as x64 code only what it has noted as executable: every allocation and
// protection change that Wine's Windows side tells it of, and of an image, when it is told the
// image was mapped, each executable section as long as its header says (VirtualSize). A call to
// ntdll.so's own functions from here passes none of that on (2026-11-30: an export pointed at
// memory taken with NtAllocateVirtualMemory from here, or at the unused end of a section's last
// page, ended in a page fault on execute access right there).
// So the room is taken inside the image, and its section is made that much longer in the header
// before FEX reads it: this library sees the image first. The sections of these images start
// 64 KB apart, and the one with the x64 export thunks (.hexpthk) uses a few KB of that.
static struct {
    uint8_t *base;
} rooms[24];

static uint8_t *room_in_image(const struct pe_image *image, size_t size) {
    uint8_t *opt, *sections;
    unsigned count;
    if (!headers(image, &opt, &sections, &count)) return NULL;
    for (unsigned i = 0; i < count; i++) {
        uint8_t *sec = sections + i * 40;
        if (memcmp(sec, ".hexpthk", 8)) continue;
        uint32_t *virtual_size = (uint32_t *)(sec + 8), rva = *(uint32_t *)(sec + 12);
        uint32_t next = i + 1 < count ? *(uint32_t *)(sec + 40 + 12) : image->size;
        unsigned r = 0;
        while (r < sizeof(rooms) / sizeof(*rooms) && rooms[r].base && rooms[r].base != image->base) r++;
        if (r == sizeof(rooms) / sizeof(*rooms)) return NULL;
        // The first room starts at the page after the thunks; the next where the last ended.
        uint32_t from = rooms[r].base ? rva + *virtual_size : (rva + *virtual_size + 0xfff) & ~0xfffu;
        uint32_t take = ((uint32_t)size + 0xfff) & ~0xfffu;
        if (next > image->size || from < rva || from + take > next) return NULL;
        void *addr = image->base + from;
        size_t len = take;
        uint32_t old;
        if (protect(CURRENT_PROCESS, &addr, &len, PAGE_READWRITE, &old)) return NULL;
        addr = virtual_size;
        len = sizeof(*virtual_size);
        if (protect(CURRENT_PROCESS, &addr, &len, PAGE_READWRITE, &old)) return NULL;
        *virtual_size = from + take - rva;
        addr = virtual_size;
        len = sizeof(*virtual_size);
        protect(CURRENT_PROCESS, &addr, &len, old, &old);
        rooms[r].base = image->base;
        return image->base + from;
    }
    return NULL;
}
#endif

uint8_t *pe_room(const struct pe_image *image, size_t size) {
#if defined(__aarch64__)
    if (pe_x64(image)) return room_in_image(image, size);
#endif
    uintptr_t at = ((uintptr_t)image->base + image->size + 0xffff) & ~(uintptr_t)0xffff;
    uintptr_t last = (uintptr_t)image->base + 0xffff0000u - size;
    for (; at <= last; at += 0x10000) {
        void *addr = (void *)at;
        size_t len = size;
        if (!alloc(CURRENT_PROCESS, &addr, 0, &len, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE)) {
            if (addr == (void *)at) return addr;
            len = 0;
            release(CURRENT_PROCESS, &addr, &len, MEM_RELEASE);
        }
    }
    return NULL;
}

bool pe_runs(uint8_t *room, size_t size) {
    void *addr = room;
    uint32_t old;
    return !protect(CURRENT_PROCESS, &addr, &size, PAGE_EXECUTE_READ, &old);
}

bool pe_point_export(const struct pe_image *image, const char *name, const uint8_t *target) {
    uint32_t dir_size, old;
    uint32_t *entry = entry_of(image, name, &dir_size);
    if (!entry || target < image->base || (uint64_t)(target - image->base) > 0xffffffffu) return false;
    void *addr = entry;
    size_t len = sizeof(*entry);
    if (protect(CURRENT_PROCESS, &addr, &len, PAGE_READWRITE, &old)) return false;
    *entry = (uint32_t)(target - image->base);
    addr = entry;
    len = sizeof(*entry);
    protect(CURRENT_PROCESS, &addr, &len, old, &old);
    return true;
}

// The optional header of the image and its section table; false for anything but a PE32+ image.
static bool headers(const struct pe_image *image, uint8_t **opt, uint8_t **sections, unsigned *count) {
    uint8_t *base = image->base;
    if (image->size < 0x1000 || base[0] != 'M' || base[1] != 'Z') return false;
    uint32_t nt = *(uint32_t *)(base + 0x3c);
    if (nt > 0x1000 - 0x108 || memcmp(base + nt, "PE\0\0", 4)) return false;
    *opt = base + nt + 24;
    if (*(uint16_t *)*opt != 0x20b) return false;
    *count = *(uint16_t *)(base + nt + 6);
    *sections = *opt + *(uint16_t *)(base + nt + 20);
    return (uint64_t)(*sections - base) + (uint64_t)*count * 40 <= 0x1000;
}

bool pe_section(const struct pe_image *image, unsigned index, uint8_t **start, uint32_t *size, bool *code) {
    uint8_t *opt, *sections;
    unsigned count;
    if (!headers(image, &opt, &sections, &count) || index >= count) return false;
    const uint8_t *s = sections + index * 40;
    uint32_t virtual_size = *(uint32_t *)(s + 8), rva = *(uint32_t *)(s + 12);
    *start = image->base + rva;
    *size = (uint64_t)rva + virtual_size <= image->size ? virtual_size : 0;
    *code = *(uint32_t *)(s + 36) & 0x20000000;  // IMAGE_SCN_MEM_EXECUTE
    return true;
}

uint32_t pe_code(const struct pe_image *image, const uint8_t *at) {
    uint8_t *start;
    uint32_t size;
    bool code;
    for (unsigned i = 0; pe_section(image, i, &start, &size, &code); i++)
        if (code && at >= start && at < start + size) return (uint32_t)(start + size - at);
    return 0;
}

uint32_t pe_x64_code(const struct pe_image *image, const uint8_t *at) {
    uint8_t *opt, *sections;
    unsigned count;
    if (!headers(image, &opt, &sections, &count) || *(uint32_t *)(opt + 108) < 11) return 0;
    // The load configuration (directory 10) has the address of the hybrid metadata at 0xc8; the
    // metadata, after its version, where the code map is and how many runs it has; each run its
    // start, with its kind in the low two bits (1: x64-compatible arm64), and its length.
    uint32_t config = *(uint32_t *)(opt + 112 + 10 * 8), config_size = *(uint32_t *)(opt + 112 + 10 * 8 + 4);
    uint64_t image_base = *(uint64_t *)(opt + 24);
    if (!config || (uint64_t)config + 0xd0 > image->size || config_size < 0xd0) return 0;
    if (*(uint32_t *)(image->base + config) < 0xd0) return 0;
    uint64_t metadata = *(uint64_t *)(image->base + config + 0xc8);
    if (metadata < image_base || metadata - image_base + 12 > image->size) return 0;
    const uint32_t *m = (const uint32_t *)(image->base + (metadata - image_base));
    uint32_t map = m[1], runs = m[2];
    if (!map || (uint64_t)map + (uint64_t)runs * 8 > image->size) return 0;
    const uint32_t *run = (const uint32_t *)(image->base + map);
    for (uint32_t i = 0; i < runs; i++, run += 2) {
        if ((run[0] & 3) != 1) continue;
        const uint8_t *start = image->base + (run[0] & ~3u);
        if ((uint64_t)(run[0] & ~3u) + run[1] > image->size) continue;
        if (at >= start && at < start + run[1]) return (uint32_t)(start + run[1] - at);
    }
    return 0;
}

bool pe_has_text(const struct pe_image *image, const char *text) {
    uint8_t *start;
    uint32_t size;
    bool code;
    for (unsigned i = 0; pe_section(image, i, &start, &size, &code); i++)
        if (!code && size && memmem(start, size, text, strlen(text))) return true;
    return false;
}

bool pe_take_export(const struct pe_image *image, const char *name, const void *with, void **real) {
    // mov rax, <with>; jmp rax
    uint8_t jump[12] = {0x48, 0xb8, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xe0};
    uint8_t *was = pe_export(image, name), *room;
    if (!was) return false;
    // A function inside the image's reach (a part's x64 code in the module itself, FEX side) is
    // the export's new target as it is.
    if ((const uint8_t *)with >= image->base && (uint64_t)((const uint8_t *)with - image->base) <= 0xffffffffu &&
        pe_x64(image) && (const uint8_t *)with < image->base + image->size) {
        *real = was;
        return pe_point_export(image, name, with);
    }
#if defined(__aarch64__)
    // An arm64 program's view (winedevice.exe): ldr x16, <with>; br x16; and <with> after them.
    if (!pe_x64(image)) {
        uint32_t jump_arm64[4] = {0x58000050, 0xd61f0200, (uint32_t)(uintptr_t)with, (uint32_t)((uintptr_t)with >> 32)};
        if (!(room = pe_room(image, sizeof(jump_arm64)))) return false;
        memcpy(room, jump_arm64, sizeof(jump_arm64));
        *real = was;
        if (!pe_runs(room, sizeof(jump_arm64))) return false;
        sys_icache_invalidate(room, sizeof(jump_arm64));
        return pe_point_export(image, name, room);
    }
#endif
    if (!(room = pe_room(image, sizeof(jump)))) return false;
    memcpy(jump + 2, &with, 8);
    memcpy(room, jump, sizeof(jump));
    *real = was;
    return pe_runs(room, sizeof(jump)) && pe_point_export(image, name, room);
}

bool pe_write_pointer(uintptr_t *slot, uintptr_t value) {
    void *addr = slot;
    size_t len = sizeof(*slot);
    uint32_t old;
    if (protect(CURRENT_PROCESS, &addr, &len, PAGE_READWRITE, &old)) return false;
    *slot = value;
    addr = slot;
    len = sizeof(*slot);
    protect(CURRENT_PROCESS, &addr, &len, old, &old);
    return true;
}

bool pe_x64(const struct pe_image *image) {
    // The file header's Machine. A hybrid image mapped for an x64 program says AMD64 there, as
    // Wine's ntdll.so has by then applied the image's relocations for that view.
    return *(uint16_t *)(image->base + *(uint32_t *)(image->base + 0x3c) + 4) == 0x8664;
}

// Whether the image view at base is still mapped. Without NtQueryVirtualMemory every view counts
// as gone, which takes the newest as before.
static bool still_mapped(uint8_t *base) {
    struct memory_info info;
    size_t got = 0;
    if (!query || query(CURRENT_PROCESS, base, 0, &info, sizeof(info), &got) < 0) return false;
    return info.allocation_base == base && info.state == MEM_COMMIT && info.type == MEM_IMAGE;
}

// A view that was just mapped: a module some part asked for is handed to it.
static void mapped_view(void *base, size_t size) {
    struct pe_image image = {.base = base};
    uint32_t dir_size;
    struct export_directory *d = exports_of(image.base, size, &image.size, &dir_size);
    if (!d) return;
#if defined(__aarch64__)
    // Mapped anew where an image was before: its header is the file's again, with no room taken.
    for (unsigned r = 0; r < sizeof(rooms) / sizeof(*rooms); r++)
        if (rooms[r].base == image.base) rooms[r].base = NULL;
#endif
    for (unsigned i = 0; i < wanted_count; i++) {
        if (!named(&image, d, wanted[i].dll)) continue;
        // A second view of a DLL already taken (a game mapping the file to check it,
        // FH6 498592 does with hid.dll) is left alone: fn keeps the pointers of the view
        // it took, and the second one may be unmapped while they are still called.
        if (wanted[i].taken && still_mapped(wanted[i].taken)) {
            pad_log("controls: a second view of %s at %p left as it is\n", wanted[i].dll, image.base);
            continue;
        }
        wanted[i].taken = image.base;
        wanted[i].fn(&image);
    }
}

static NTSTATUS map_hook(HANDLE section, HANDLE process, void **addr, uintptr_t zero_bits, size_t commit,
                         const int64_t *offset, size_t *size, uint32_t inherit, mgf_stack_u32 type,
                         mgf_stack_u32 protect_) {
    NTSTATUS status = real_map(section, process, addr, zero_bits, commit, offset, size, inherit, type, protect_);
    if (status >= 0 && process == CURRENT_PROCESS && addr && *addr && size) mapped_view(*addr, *size);
    return status;
}

#if defined(__aarch64__)
static NTSTATUS map_ex_hook(HANDLE section, HANDLE process, void **addr, const int64_t *offset, size_t *size,
                            uint32_t type, uint32_t protect_, void *parameters, mgf_stack_u32 count) {
    NTSTATUS status = real_map_ex(section, process, addr, offset, size, type, protect_, parameters, count);
    if (status >= 0 && process == CURRENT_PROCESS && addr && *addr && size) mapped_view(*addr, *size);
    return status;
}
#endif

void pe_arm(const struct np_plugin_api *api, const struct mach_header_64 *mh, intptr_t slide) {
    uintptr_t map = 0;
    uintptr_t *slot;
    if (!wanted_count) return;
    alloc = (alloc_fn)api->symbol(mh, slide, "_NtAllocateVirtualMemory");
    protect = (protect_fn)api->symbol(mh, slide, "_NtProtectVirtualMemory");
    release = (free_fn)api->symbol(mh, slide, "_NtFreeVirtualMemory");
    query = (query_fn)api->symbol(mh, slide, "_NtQueryVirtualMemory");
    if (!alloc || !protect || !release) {
        pad_log("controls: ntdll.so lacks a memory function, the Windows modules are left as they are\n");
        return;
    }
    // What the entry holds: the function, or the thunk to it (FEX side), which the hook chains to.
    if (!(slot = mgf_syscall_slot(api, mh, slide, "_NtMapViewOfSection", &map))) {
        pad_log("controls: no one syscall table entry for NtMapViewOfSection, the Windows modules are left as they are\n");
        return;
    }
    real_map = (map_fn)map;
    if (!api->swap_pointer(slot, map, (uintptr_t)map_hook))
        pad_log("controls: the syscall table could not be written, the Windows modules are left as they are\n");
    else if (mgf_slot_hooked(api, mh, slide, "_NtMapViewOfSection", map))
        pad_log("controls: NtMapViewOfSection's entry already held a hook (NotProton's or the engine fixes'): chained to it\n");
#if defined(__aarch64__)
    // The same for NtMapViewOfSectionEx, which Wine's loader maps a hybrid image with (the FEX
    // side's system DLLs: arm64 code and x64-compatible code in one file). Rosetta's side has no
    // such image, and its entry is left alone.
    if (!(slot = mgf_syscall_slot(api, mh, slide, "_NtMapViewOfSectionEx", &map))) {
        pad_log("controls: no one syscall table entry for NtMapViewOfSectionEx, a hybrid module is left as it is\n");
        return;
    }
    real_map_ex = (map_ex_fn)map;
    if (!api->swap_pointer(slot, map, (uintptr_t)map_ex_hook))
        pad_log("controls: the syscall table could not be written for NtMapViewOfSectionEx\n");
    else if (mgf_slot_hooked(api, mh, slide, "_NtMapViewOfSectionEx", map))
        pad_log("controls: NtMapViewOfSectionEx's entry already held a hook: chained to it\n");
#endif
}
