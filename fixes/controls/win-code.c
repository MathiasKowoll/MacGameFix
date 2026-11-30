// See winside.h: a part's Windows side as x64 code, copied into the module it changes (FEX side).
//
// The image is a Mach-O dylib for x86_64 that needs nothing loaded: its code reaches its data
// relative to itself, and its data holds no address. So it is copied as it lies, each segment at
// its own offset from the first, the code made to run and the data left writable. Its symbol
// table, read from the copy the library carries, says where each global is.
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: LGPL-2.1-or-later

#include "winside.h"

#if defined(__aarch64__)
#include <mach-o/fixup-chains.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <string.h>
#include "pad.h"
#include "pe.h"

// What a name that is not there gives: memory nothing reads again.
static uint8_t nowhere[4096];

static const struct load_command *command(const uint8_t *file, size_t size, uint32_t wanted, uint32_t skip) {
    const struct mach_header_64 *header = (const struct mach_header_64 *)file;
    const uint8_t *at = file + sizeof(*header), *end = file + size;
    for (uint32_t i = 0; i < header->ncmds; i++) {
        const struct load_command *c = (const struct load_command *)at;
        if (at + sizeof(*c) > end || c->cmdsize < sizeof(*c) || at + c->cmdsize > end) return NULL;
        if (c->cmd == wanted && !skip--) return c;
        at += c->cmdsize;
    }
    return NULL;
}

// No fixups: an address in the image's data would be the one it was linked at, and a name bound
// to another library would be bound to nothing.
static bool no_fixups(const uint8_t *file, size_t size) {
    const struct linkedit_data_command *chained = (const void *)command(file, size, LC_DYLD_CHAINED_FIXUPS, 0);
    if (command(file, size, LC_DYLD_INFO_ONLY, 0) || command(file, size, LC_DYLD_INFO, 0)) return false;
    if (!chained) return true;
    if ((uint64_t)chained->dataoff + chained->datasize > size || chained->datasize < sizeof(struct dyld_chained_fixups_header))
        return false;
    const struct dyld_chained_fixups_header *fixups = (const void *)(file + chained->dataoff);
    if (fixups->imports_count || fixups->starts_offset + 4 > chained->datasize) return false;
    const struct dyld_chained_starts_in_image *starts = (const void *)((const uint8_t *)fixups + fixups->starts_offset);
    if (fixups->starts_offset + 4 + (uint64_t)starts->seg_count * 4 > chained->datasize) return false;
    for (uint32_t i = 0; i < starts->seg_count; i++)
        if (starts->seg_info_offset[i]) return false;
    return true;
}

bool win_code_put(const struct pe_image *image, const uint8_t *file, size_t size, struct win_code *code) {
    const struct mach_header_64 *header = (const struct mach_header_64 *)file;
    const struct segment_command_64 *segment;
    uint64_t total = 0;
    uint8_t *room;

    code->base = NULL;
    code->file = NULL;
    code->size = 0;
    code->missing = false;
    if (size < sizeof(*header) || header->magic != MH_MAGIC_64 || header->cputype != CPU_TYPE_X86_64 ||
        header->filetype != MH_DYLIB)
        return false;
    if (!no_fixups(file, size)) return false;
    for (uint32_t i = 0; (segment = (const void *)command(file, size, LC_SEGMENT_64, i)); i++) {
        if (!strcmp(segment->segname, "__LINKEDIT")) continue;
        if (segment->fileoff + segment->filesize > size || segment->filesize > segment->vmsize) return false;
        if (segment->vmaddr + segment->vmsize > total) total = segment->vmaddr + segment->vmsize;
    }
    if (!total || total > 0x100000 || !(room = pe_room(image, total))) return false;
    for (uint32_t i = 0; (segment = (const void *)command(file, size, LC_SEGMENT_64, i)); i++) {
        if (!strcmp(segment->segname, "__LINKEDIT")) continue;
        // The room may have held this image before, in a module mapped again where it was.
        memset(room + segment->vmaddr, 0, segment->vmsize);
        memcpy(room + segment->vmaddr, file + segment->fileoff, segment->filesize);
    }
    for (uint32_t i = 0; (segment = (const void *)command(file, size, LC_SEGMENT_64, i)); i++)
        if ((segment->initprot & VM_PROT_EXECUTE) && !pe_runs(room + segment->vmaddr, segment->vmsize)) return false;
    code->base = room;
    code->file = file;
    code->size = size;
    return true;
}

void *win_code_symbol(struct win_code *code, const char *name) {
    const struct mach_header_64 *header = (const struct mach_header_64 *)code->file;
    if (code->base && header) {
        const struct symtab_command *table = (const void *)command(code->file, code->size, LC_SYMTAB, 0);
        if (table && (uint64_t)table->symoff + (uint64_t)table->nsyms * sizeof(struct nlist_64) <= code->size &&
            (uint64_t)table->stroff + table->strsize <= code->size) {
            const struct nlist_64 *symbols = (const struct nlist_64 *)(code->file + table->symoff);
            const char *strings = (const char *)code->file + table->stroff;
            for (uint32_t i = 0; i < table->nsyms; i++) {
                if ((symbols[i].n_type & N_TYPE) != N_SECT || !(symbols[i].n_type & N_EXT)) continue;
                if (symbols[i].n_un.n_strx >= table->strsize) continue;
                if (!strcmp(strings + symbols[i].n_un.n_strx, name)) return code->base + symbols[i].n_value;
            }
        }
    }
    if (!code->missing) pad_log("controls: the Windows side has no %s\n", name);
    code->missing = true;
    memset(nowhere, 0, sizeof(nowhere));
    return nowhere;
}
#endif
