// The x64 images of the parts' Windows sides (winside.h), carried by the arm64 library as data.
// build-controls.sh builds them first and names their folder with -I.
//
// Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
// SPDX-License-Identifier: LGPL-2.1-or-later

#if defined(__aarch64__)
    .section __TEXT,__const
    .macro image name
    .globl _mgf_win_\name
    .globl _mgf_win_\name\()_end
    .p2align 4
_mgf_win_\name:
    .incbin "win-\name\().x64"
_mgf_win_\name\()_end:
    .endm
    image mmdevapi
    image xaudio2
    image xinput
#endif
