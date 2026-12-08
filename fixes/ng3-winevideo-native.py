#!/usr/bin/env python3
"""Make winevideo 0.5's qasf.dll and quartz.dll load as native DLLs on any engine.

    python3 -I ng3-winevideo-native.py <winevideo qasf.dll> <winevideo quartz.dll> <out dir>

writes ng3-qasf.dll and ng3-quartz.dll into <out dir>, as MacGameFix ships them.

Two changes, both measured on NotProton's CrossOver Preview 41303 Rosetta tool
with NINJA GAIDEN 3: Razor's Edge (2026-12-08, WINEDEBUG=+quartz,+qasf,+wmvcore):

1. Both DLLs are Wine builds and carry "Wine builtin DLL" at 0x40. Wine takes a
   file with that mark in the prefix's system32 for a builtin and loads the
   engine's own copy from its lib/wine instead, so the "n,b" override never put
   winevideo's builds in the process: the game ran Wine's stock ASF reader, whose
   video sample blocked the reader's callback thread in the game's renderer while
   audio waited for the same thread to preroll, and the graph never reached
   Running (the boot movie froze or never started). The mark is cleared, 32 zero
   bytes, so Wine loads these as native DLLs. (winegstreamer.dll keeps its mark:
   as a native DLL it would lose its Unix half.)

2. Loaded, qasf.dll called ntdll.RtlQueryWineVideoFeatures, which only
   winevideo's own ntdll exports, and Wine stopped the game ("Unimplemented
   function"). Its one call is in asf_stream_start_delivery, which hands video to
   the serialized worker (winevideo's fix) only when the answer has bit 0x40 set
   and the video pin's ReceiveCanBlock says it can block. The 6-byte indirect call
   becomes "mov eax, 0x40; nop": the worker is always allowed, nothing else of the
   file changes. With both changes the boot movie and the next one played to the
   end, picture and sound (EC_COMPLETE twice in the log).

Part of MacGameFix -- https://github.com/MathiasKowoll/MacGameFix
SPDX-License-Identifier: LGPL-2.1-or-later
"""
import hashlib
import os
import sys

MARK = b"Wine builtin DLL"
# winevideo 0.5's builds, as shipped by MacGameFix up to 2026-12-07.
QASF_IN = "712c0d7924f1a5200abcb3ebe63c1343704b9549bd956a0860871b39662f3ca5"
QUARTZ_IN = "d938b12c1affb545c57b4f9a4bb0608d3b8dfdea999f4e8bfdb4d6c89fd8ca6e"
# File offset of the call in qasf.dll's .text (RVA 0x31b7, raw offset equal).
CALL_AT = 0x31B7
CALL = bytes.fromhex("ff152b4e0200")   # call [rip+0x24e2b] -> __imp_RtlQueryWineVideoFeatures
INSTEAD = bytes.fromhex("b84000000090")  # mov eax, 0x40 ; nop


def native(data):
    if data[0x40:0x50] != MARK:
        sys.exit("error: no builtin mark at 0x40")
    data[0x40:0x60] = bytes(32)


def main():
    if len(sys.argv) != 4:
        sys.exit(__doc__.strip().splitlines()[2])
    qasf_path, quartz_path, out = sys.argv[1:]
    qasf = bytearray(open(qasf_path, "rb").read())
    quartz = bytearray(open(quartz_path, "rb").read())
    if hashlib.sha256(qasf).hexdigest() != QASF_IN or hashlib.sha256(quartz).hexdigest() != QUARTZ_IN:
        sys.exit("error: these are not winevideo 0.5's qasf.dll and quartz.dll")
    native(qasf)
    native(quartz)
    if qasf[CALL_AT:CALL_AT + len(CALL)] != CALL:
        sys.exit("error: qasf.dll's call to RtlQueryWineVideoFeatures is not where it was")
    qasf[CALL_AT:CALL_AT + len(CALL)] = INSTEAD
    for name, data in (("ng3-qasf.dll", qasf), ("ng3-quartz.dll", quartz)):
        with open(os.path.join(out, name), "wb") as f:
            f.write(data)
        print(name, hashlib.sha256(data).hexdigest())


if __name__ == "__main__":
    main()
