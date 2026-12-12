/*
 * loader-port.h -- for the host test: the "Game fix" loader's own search for an import slot,
 * written from fixes/mgf-game-fixes.c (redirect_import) at 588cc72, and a PE file laid out in
 * memory the way a loader maps it.
 *
 * Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
#ifndef LOADER_PORT_H
#define LOADER_PORT_H
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

/* The loader's same_name: the library's name, any case. */
static inline int lp_same_name(const char *a, size_t alen, const char *b)
{
    size_t i;
    if (alen != strlen(b)) return 0;
    for (i = 0; i < alen; i++) {
        char x = a[i], y = b[i];
        if (x >= 'A' && x <= 'Z') x = (char)(x + 32);
        if (y >= 'A' && y <= 'Z') y = (char)(y + 32);
        if (x != y) return 0;
    }
    return 1;
}

/* The loader's redirect_import, as written there, with only this added: it stops instead of
 * reading outside the image. The slot's RVA; -1 not found; -2 the search left the image.
 * *visited: how many descriptors of that library name it went through. */
static inline long long lp_loader_slot(const uint8_t *base, uint64_t size, const char *library, size_t liblen,
                                const char *function, size_t fnlen, int *visited)
{
    uint32_t lfanew, dir;
    uint64_t imp;
    *visited = 0;
    memcpy(&lfanew, base + 0x3c, 4);
    memcpy(&dir, base + lfanew + 24 + 112 + 8, 4);
    if (!dir) return -1;
    for (imp = dir; ; imp += 20) {
        uint32_t oft, name, ft;
        uint64_t names, slots;
        if (imp + 20 > size) return -2;
        memcpy(&oft, base + imp, 4), memcpy(&name, base + imp + 12, 4), memcpy(&ft, base + imp + 16, 4);
        if (!name) return -1;
        if (name >= size) return -2;
        if (!memchr(base + name, 0, size - name)) return -2;
        if (!lp_same_name(library, liblen, (const char *)(base + name)) || !oft) continue;
        ++*visited;
        for (names = oft, slots = ft; ; names += 8, slots += 8) {
            uint64_t v;
            if (names + 8 > size) return -2;
            memcpy(&v, base + names, 8);
            if (!v) break;
            if (v >> 63) continue;
            if (v + 2 >= size || !memchr(base + v + 2, 0, size - v - 2)) return -2;
            if (strlen((const char *)(base + v + 2)) != fnlen || memcmp(base + v + 2, function, fnlen)) continue;
            return (long long)slots;
        }
    }
}

/* A PE file read from disk and laid out by its section table. NULL when it is not there or not a PE file. */
static inline uint8_t *lp_map_image(const char *path, uint64_t *size)
{
    FILE *f = fopen(path, "rb");
    uint8_t hdr[4096], *img, *nt;
    uint32_t lfanew, nsec, opt, image_size, hdr_size, i;
    if (!f) return NULL;
    if (fread(hdr, 1, sizeof(hdr), f) != sizeof(hdr) || hdr[0] != 'M' || hdr[1] != 'Z') { fclose(f); return NULL; }
    memcpy(&lfanew, hdr + 0x3c, 4);
    if (lfanew > sizeof(hdr) - 0x200) { fclose(f); return NULL; }
    nt = hdr + lfanew;
    nsec = nt[6] | nt[7] << 8, opt = nt[20] | nt[21] << 8;
    memcpy(&image_size, nt + 24 + 56, 4), memcpy(&hdr_size, nt + 24 + 60, 4);
    if (!(img = calloc(1, image_size))) { fclose(f); return NULL; }
    if (hdr_size > sizeof(hdr)) hdr_size = sizeof(hdr);
    memcpy(img, hdr, hdr_size);
    for (i = 0; i < nsec; i++) {
        uint8_t *s = nt + 24 + opt + i * 40;
        uint32_t vsize, va, rsize, raw;
        if (s + 40 > hdr + sizeof(hdr)) break;
        memcpy(&vsize, s + 8, 4), memcpy(&va, s + 12, 4), memcpy(&rsize, s + 16, 4), memcpy(&raw, s + 20, 4);
        if (!rsize || va >= image_size) continue;
        if (vsize && rsize > vsize) rsize = vsize;
        if (rsize > image_size - va) rsize = image_size - va;
        fseeko(f, raw, SEEK_SET);
        if (fread(img + va, 1, rsize, f) != rsize) printf("  note: short read of section %u\n", i);
    }
    fclose(f);
    *size = image_size;
    return img;
}
#endif
