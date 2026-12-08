# GStreamer decoders CrossOver does not ship

Wine plays a game's videos through GStreamer (`winegstreamer`). CrossOver ships its own
GStreamer, and leaves out the decoders it cannot or does not distribute. A game whose
videos use one of them shows a black or frozen video, or skips it, and nothing says why.

GStreamer finds its decoders as plugins, and looks in every folder `GST_PLUGIN_PATH`
names. So a missing decoder needs no change to CrossOver, Wine or the game: build
GStreamer's own plugin for it, put it in a folder, and name the folder in the game's
environment. That is all this is:

- `../build-gst-codecs.sh` builds the plugins from published sources;
- MacGameFix carries them (`../libgst*.dylib`) and puts them in
  `~/Library/Application Support/notproton/plugins/mgf-gstreamer`;
- a NotProton row sets `GST_PLUGIN_PATH` to that folder for the games it names
  (`app/NotProtonPlugins.swift`, `Codecs`).

The idea, the row and its first two games are NotProton's creator's (his `45-opus-vp9.conf`
with his own build of two plugins, 2026-12-05). MacGameFix builds its own from sources so
that what it ships can be built again by anyone, and so the next decoder is a line in a
table.

## What is carried

| Plugin | Decodes | CrossOver alone (Preview 41303, GStreamer 1.28.4) |
| --- | --- | --- |
| `libgstopus.dylib` | Opus sound | no decoder |
| `libgstvpx.dylib` | VP8 and VP9 picture, 8 and 10 bit | VP8: no decoder. VP9: decoded by VideoToolbox (`vtdec`), which GStreamer goes on choosing first; `vp9dec` is there for what it refuses |
| `libgstlibav.dylib` | Windows Media: VC-1, WMV 7/8/9 picture, WMA 1/2, Pro, Lossless and Voice sound (an LGPL FFmpeg with only these decoders) | no decoder for any of them |

Measured with `check.sh` on 2026-12-06, in the runner's own GStreamer and not in a game: a
WebM with VP9 and Opus plays its picture and never its sound without the plugins, one with
VP8 and Opus plays nothing, and with them both play whole, as does 10-bit VP9 with 5.1
Opus, on both architectures. **No game was played with these builds here**: the two games
the row names as the ones it helps (Steam apps 631510 and 3960600) are the row's author's
finding. The row itself is in every game's options in NotProton, off until the player turns
it on, since nobody can list the games whose videos want these decoders.

Measured with `check.sh` on 2026-12-07: WMV 8 with WMA 2 and WMV 7 with WMA 1 (made with
ffmpeg), and two of NINJA GAIDEN 3's own videos, WMV 9 (Simple and Main profile) with
WMA 2, open with no decoder in the runner alone and play whole with `libgstlibav`, on both
architectures. ffmpeg cannot make VC-1 (Advanced profile) or WMA Pro; `check.sh` takes a
game's own videos for those (`GST_CODECS_SAMPLES`). The games with Windows Media videos are
tested one at a time with the row on and MacGameFix's own reader (`mgvf-asf-reader.dll`)
left out; none was played yet.

**FFmpeg's version.** gst-libav 1.28.4 still names three codecs FFmpeg 9.0 removed
(`AV_CODEC_ID_V308`, `V408`, `V410`) and does not build with it; FFmpeg 8.1 has them.

Sources, hashes and licences: `../gst-codecs-LICENCES.md`, which the app also puts beside
the plugins.

## What has to match, and what was found out the hard way

**GStreamer's version.** A plugin says which GStreamer it was built for, and GStreamer
refuses one built for a newer version than itself. The plugins are built from the same
release the runner has (`GSTVER` in the build script, checked against the runner before
anything is built). CrossOver 26.3 has GStreamer 1.24.4: it does not load these (measured:
they stay out of its registry and nothing else changes), and it has no WebM reader either,
so the row is for the Preview tools only.

**GLib's headers.** GStreamer's macros turn into calls to whatever GLib the headers are
from. Built with GLib 2.80's headers, a plugin calls `g_once_init_enter_pointer`, which
the runner's GLib 2.78 does not have. So the headers are an older GLib's (2.74, from the
official GStreamer.framework), and each architecture is linked against the runner's own
libraries: a symbol they lack stops the build, not a game.

**Where the libraries are.** A plugin names GStreamer's libraries as `@rpath/...`, and in
a game nothing leads there by itself: the plugins' folder is outside the runner,
GStreamer's libraries carry no rpath, and the program NotProton runs for a game
(`lib/wine/<arch>-unix/wine.app/Contents/MacOS/wine`) carries CodeWeavers' rpath, which
from inside that bundle points nowhere. A plugin that cannot find them is skipped, with a
warning no player sees. So each plugin carries two rpaths, from the running program up to
the runner's `lib/<arch>`, for the two places Wine runs from. `check.sh` runs both.

**No scanner.** CrossOver has no `gst-plugin-scanner`, so GStreamer loads each plugin into
the game's own process to read what it offers. A plugin that crashes on load would take
the game with it; one that fails to load is only skipped.

**Both architectures.** A game on a Rosetta tool runs the x86_64 GStreamer, one on the FEX
tool the arm64 one. One universal file serves both.

**One folder.** A game gets one `GST_PLUGIN_PATH`. Every row of this kind points at the
same folder, so two rows on for one game do not overwrite each other's path.

## Adding a decoder

1. Find GStreamer's plugin for it and the tree it is in (`gst-plugins-base`, `-good`,
   `-bad`, `-ugly`), the meson option that enables it, and the library it wraps. Read both
   licences first: what goes into a file MacGameFix distributes has to allow it, and
   `../gst-codecs-LICENCES.md` has to carry the notices.
2. In `../build-gst-codecs.sh`: add the sources to `SOURCES` with their published sha256,
   build the library static for both architectures the way libopus and libvpx are (step 2
   there), and add a line to `PLUGINS`. A tree that is not built yet needs its own
   `build_tree` line.
3. Build, then `check.sh <out folder>` with a test video added for the new format: make it
   show the runner failing alone before it shows the plugin working.
4. Copy the file into `fixes/`, run `tools/sign-payload.sh`, and record its sha256, code
   hash, sources and licence in `../gst-codecs-LICENCES.md`.
5. Name the file where the others are named: `Codecs(files:)` of the row in
   `app/NotProtonPlugins.swift` (or a new row with its own games), `PAYLOAD` in
   `app/build-app.sh`, and the name pattern in `../check-builds.sh`.
6. Play a game that needs it, and write down which and when. Until then say, as above,
   that none was.

## Files

| File | What it is |
| --- | --- |
| `../build-gst-codecs.sh` | Fetches the sources, checks them and builds the plugins; its header says how and why |
| `check.sh` | Decodes test videos in the runner's GStreamer, without Wine |
| `probe.c` | The small program `check.sh` runs in Wine's place |
| `../gst-codecs-LICENCES.md` | What is shipped: sources, hashes, licences |
