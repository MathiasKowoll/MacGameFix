# GStreamer decoders MacGameFix carries: what they are, their licences and their hashes

CrossOver's GStreamer comes without some decoders. MacGameFix carries GStreamer's own
plugins for them, built here from published sources, and NotProton's row points GStreamer
at the folder they are put in (`mgf-gstreamer`, in NotProton's plugins folder). How they
are built, checked and extended: `fixes/gst-codecs/README.md` in MacGameFix's repository.

| File | What it is | Built from |
| --- | --- | --- |
| `libgstopus.dylib` | GStreamer's Opus plugin (`opusdec`, `opusenc`) with libopus inside | gst-plugins-base 1.28.4 `ext/opus`, opus 1.5.2 |
| `libgstvpx.dylib` | GStreamer's VP8 and VP9 plugin, decoders only (`vp8dec`, `vp9dec`) with libvpx inside | gst-plugins-good 1.28.4 `ext/vpx`, libvpx 1.15.2 |
| `libgstlibav.dylib` | GStreamer's FFmpeg plugin with an FFmpeg inside that has only the Windows Media decoders: VC-1, WMV 7/8/9, WMA 1/2, WMA Pro, WMA Lossless, WMA Voice (and H.263, which WMV 7/8 build on) and the VC-1 parser; no encoder, demuxer, muxer, protocol or filter | gst-libav 1.28.4, FFmpeg 8.1.4 |

All are universal (x86_64 and arm64), built by `fixes/build-gst-codecs.sh` with Apple clang
21.0.0 (the first two on 2026-12-06, libgstlibav on 2026-12-07) and signed with MacGameFix's
Developer ID.

## Hashes

`fixes/check-builds.sh` checks the files in `fixes/` against the sha256 here. The code
hash is what `build-gst-codecs.sh` prints as "code": a sha256 of both architectures' code
and strings, which a signature does not change, so a build made again can be compared with
the signed file.

| File | sha256 |
| --- | --- |
| `libgstopus.dylib` | 6fba6df437dd58d6ac1ca647e087673737f8b236253d97a60766615efb77582b |
| `libgstvpx.dylib` | a4009f39c1fc002b853d9a40524420d660589bb0560b4900dfcda6f163337c5a |
| `libgstlibav.dylib` | adaa6a6c00dce2b33b7bfbf4c0291b48202522415088fa35c42c110e4b541257 |

| File | code |
| --- | --- |
| libgstopus.dylib | bc2e31c1d55f8989ac8e8018c0a82963fe6060920d7797cc432ca9684a43709b |
| libgstvpx.dylib | 7a55da177359a8a426aac37778ebc8fced0c781029726a6a40e234e85b4734d2 |
| libgstlibav.dylib | e109e841956b9e483329f341566c2b7a4333f0f6d561803273a8f410277e2e10 |

## Sources

| Archive | From | sha256 |
| --- | --- | --- |
| gstreamer-1.28.4.tar.xz (headers only) | https://gstreamer.freedesktop.org/src/gstreamer/ | f5adc7e8f448c10260b3b25aa101c9d540674c8d9a54c2b77a86d04f2b3b50dd |
| gst-plugins-base-1.28.4.tar.xz | https://gstreamer.freedesktop.org/src/gst-plugins-base/ | a898afd5766172b0049e6781558e0689098bf87b9d82b846c652e571c01d60d8 |
| gst-plugins-good-1.28.4.tar.xz | https://gstreamer.freedesktop.org/src/gst-plugins-good/ | c825ea737c59cea0e4a0c41da2388045ff5dd32d162220ac93a7a82ee4a04e61 |
| opus-1.5.2.tar.gz | https://downloads.xiph.org/releases/opus/ | 65c1d2f78b9f2fb20082c38cbe47c951ad5839345876e46941612ee87f9a7ce1 |
| libvpx 1.15.2 (GitHub's archive of tag v1.15.2) | https://github.com/webmproject/libvpx | 26fcd3db88045dee380e581862a6ef106f49b74b6396ee95c2993a260b4636aa |
| gst-libav-1.28.4.tar.xz | https://gstreamer.freedesktop.org/src/gst-libav/ | bd17a5df2874a7a58bcbaf7b940223379ad9613624db8ead783db03e74bb904b |
| ffmpeg-8.1.4.tar.xz | https://ffmpeg.org/releases/ | 8155bdaf6640bfcec206d543a152832d1737a225eb64edf7d9e4f912f0f04bac |

No source is changed. `fixes/build-gst-codecs.sh` fetches them, checks these hashes and
builds the files, so anyone can build them again, or build them with another libopus,
libvpx or FFmpeg.

## Licences

GStreamer's plugins (gst-plugins-base, gst-plugins-good, gst-libav) are under the GNU Lesser
General Public License, version 2.1 or later: https://www.gnu.org/licenses/old-licenses/lgpl-2.1.html
The files here are those plugins, so they are under it too; the sources above and the
build script are how to get, change and rebuild them.

FFmpeg is linked into libgstlibav.dylib built without `--enable-gpl`, `--enable-version3` or
`--enable-nonfree`, so its configure reports "LGPL version 2.1 or later" and that is its
licence (FFmpeg's `LICENSE.md`): the same text as above. It is linked statically; to link
libgstlibav.dylib with another FFmpeg, build it again with `fixes/build-gst-codecs.sh`
after changing `FFVER` or the FFmpeg it fetches.

libopus and libvpx are linked into the other two and keep their own licences, which follow.

### Opus 1.5.2 (`COPYING`)

```
Copyright 2001-2023 Xiph.Org, Skype Limited, Octasic,
                    Jean-Marc Valin, Timothy B. Terriberry,
                    CSIRO, Gregory Maxwell, Mark Borgerding,
                    Erik de Castro Lopo, Mozilla, Amazon

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions
are met:

- Redistributions of source code must retain the above copyright
notice, this list of conditions and the following disclaimer.

- Redistributions in binary form must reproduce the above copyright
notice, this list of conditions and the following disclaimer in the
documentation and/or other materials provided with the distribution.

- Neither the name of Internet Society, IETF or IETF Trust, nor the
names of specific contributors, may be used to endorse or promote
products derived from this software without specific prior written
permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
``AS IS'' AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER
OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF
LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING
NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

Opus is subject to the royalty-free patent licenses which are
specified at:

Xiph.Org Foundation:
https://datatracker.ietf.org/ipr/1524/

Microsoft Corporation:
https://datatracker.ietf.org/ipr/1914/

Broadcom Corporation:
https://datatracker.ietf.org/ipr/1526/
```

### libvpx 1.15.2 (`LICENSE`)

```
Copyright (c) 2010, The WebM Project authors. All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are
met:

  * Redistributions of source code must retain the above copyright
    notice, this list of conditions and the following disclaimer.

  * Redistributions in binary form must reproduce the above copyright
    notice, this list of conditions and the following disclaimer in
    the documentation and/or other materials provided with the
    distribution.

  * Neither the name of Google, nor the WebM Project, nor the names
    of its contributors may be used to endorse or promote products
    derived from this software without specific prior written
    permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

### libvpx 1.15.2 (`PATENTS`)

```
Additional IP Rights Grant (Patents)
------------------------------------

"These implementations" means the copyrightable works that implement the WebM
codecs distributed by Google as part of the WebM Project.

Google hereby grants to you a perpetual, worldwide, non-exclusive, no-charge,
royalty-free, irrevocable (except as stated in this section) patent license to
make, have made, use, offer to sell, sell, import, transfer, and otherwise
run, modify and propagate the contents of these implementations of WebM, where
such license applies only to those patent claims, both currently owned by
Google and acquired in the future, licensable by Google that are necessarily
infringed by these implementations of WebM. This grant does not include claims
that would be infringed only as a consequence of further modification of these
implementations. If you or your agent or exclusive licensee institute or order
or agree to the institution of patent litigation or any other patent
enforcement activity against any entity (including a cross-claim or
counterclaim in a lawsuit) alleging that any of these implementations of WebM
or any code incorporated within any of these implementations of WebM
constitute direct or contributory patent infringement, or inducement of
patent infringement, then any patent rights granted to you under this License
for these implementations of WebM shall terminate as of the date such
litigation is filed.
```
