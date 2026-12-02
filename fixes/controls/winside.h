// How a part's Windows side is built: the functions of a part that the game runs as Windows
// code (windows.h), and the variables they share with the macOS side of the part.
//
// Under Rosetta the game is x86_64 and so is the library: those functions are the library's own,
// and a COM method or an export is pointed straight at one.
//
// Under FEX the library is arm64 and the game is still x64, run by FEX. There the same functions
// are built as x64 code, each part's into a small image of its own (build-controls.sh, with
// MGF_WIN_CODE), which the arm64 library carries as data (win-code.S) and copies into the module
// it changes when that module is mapped (win_code_put: into pe_room, which on that side is inside
// the module, where FEX takes it for x64 code as it takes the module's own). FEX then runs them
// as it runs the game: they reach the thread block through gs, call the module's functions as any
// x64 caller does, and are called by the module's arm64 code as any x64 function is.
//
// So a part is written once, in three kinds of text:
//   WIN_STATE   a variable both sides use. Under Rosetta a static of the library; in the x64 image
//               a global, found there by its name; in the arm64 library only declared, for its type.
//   WIN_ENTRY   a function something is pointed at. Static under Rosetta, a global in the x64 image.
//   #if WIN_SIDE ... #endif   what runs as Windows code: left out of the arm64 library.
//   #if MAC_SIDE ... #endif   what runs when a module is mapped: left out of the x64 image.
// and the macOS side names the other side's things through W(), W_ENTRY() and WIN_LOAD():
//   W(variable)        the variable itself, wherever the Windows side is
//   W_ENTRY(function)  the function's address there
//   WIN_LOAD(image)    the Windows side put where the game can run it; false when it could not be
//   WIN_MISSING        whether something asked of it since was not there: looked at before the
//                      module is changed
//
// Nothing in the x64 image may hold an address in its data (it is copied, not loaded: no fixup
// is applied), nor call anything outside itself; build-controls.sh refuses an image that does.
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: LGPL-2.1-or-later

#ifndef MGF_CONTROLS_WINSIDE_H
#define MGF_CONTROLS_WINSIDE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

struct pe_image;

#if defined(MGF_WIN_CODE)
#define WIN_SIDE 1
#define MAC_SIDE 0
#define WIN_STATE __attribute__((visibility("default")))
#define WIN_ENTRY __attribute__((visibility("default")))

#elif defined(__x86_64__)
#define WIN_SIDE 1
#define MAC_SIDE 1
#define WIN_STATE static
#define WIN_ENTRY static
#define W(name) (name)
#define W_ENTRY(name) ((uintptr_t)(name))
#define WIN_CODE(part)
#define WIN_LOAD(image) true
#define WIN_MISSING false

#else
#define WIN_SIDE 0
#define MAC_SIDE 1
#define WIN_STATE extern

// A part's x64 image where it was copied into a module.
struct win_code {
    uint8_t *base;        // NULL: not there
    const uint8_t *file;  // the image as the library carries it
    size_t size;
    bool missing;         // a name it was asked for is not in it
};
// The image copied into the module's room and made to run; false when the module has no room
// for it or the image is not what this expects.
bool win_code_put(const struct pe_image *image, const uint8_t *file, size_t size, struct win_code *code);
// Where a global of the image is, by its name with the leading underscore. A name it has not
// gives memory of no use and sets `missing`, so a part asks for all it needs and then looks.
void *win_code_symbol(struct win_code *code, const char *name);

#define WIN_CODE(part)                                                 \
    extern const uint8_t mgf_win_##part[], mgf_win_##part##_end[];     \
    static struct win_code win_code;                                   \
    static const uint8_t *const win_file = mgf_win_##part, *const win_file_end = mgf_win_##part##_end;
#define WIN_LOAD(image) win_code_put(image, win_file, (size_t)(win_file_end - win_file), &win_code)
#define W(name) (*(__typeof__(name) *)win_code_symbol(&win_code, "_" #name))
#define W_ENTRY(name) ((uintptr_t)win_code_symbol(&win_code, "_" #name))
#define WIN_MISSING win_code.missing
#endif

#endif
