# A.O.T. 3 DEMO

Koei Tecmo's KTGL engine, the one [Nioh 3](Nioh-3.md) runs on, and two faults
that have nothing to do with each other: a black menu video, which Nioh 3's
video bridge fixes as it is, and a freeze in play that comes from Wine's
server, which Valve's Proton has already fixed there.

| | |
| --- | --- |
| Symptom | The menu's background video runs with sound and a black picture. In play the picture stops while the sound goes on; Cmd-Tab makes it move a few frames |
| Cause | The video: frames decoded on a D3D11 device never reach the D3D12 renderer, as in Nioh 3. The freeze: the game re-centres the cursor on almost every message and Wine 11.21's server queues a `WM_MOUSEMOVE` for each `SetCursorPos`, so the game's message loop never ends and its frame never runs |
| Fix | Nioh 3's video bridge on `amd_ags_x64.dll`, with its VP9 decoded by the fix's own reader; and `setcursorpos.dll`, which does not make a `SetCursorPos` call that would not move the cursor. The second is loaded only by NotProton's Game fix row |
| Backend | **D3DMetal**, D3D12 |
| CrossOver | Preview 27.0.0.41303 through NotProton (Rosetta), Game Porting Toolkit 4.0b3, M4 Max (2026-12-08) |

## The menu video

The demo's videos are VP9 in WebM, loose in `asset/mr_trial/`. Nioh 3's `amd_ags_x64-nioh3.dll` exports 37 symbols, and
they cover all of the demo's own `amd_ags_x64.dll`; nothing in the bridge
(`dwo-video-bridge.c`) asks which game it is in. Put beside the game with the
reader and `mgvf-own-decoder-first.txt`, as Nioh 3's installer puts them, the
menu video showed, and the bridge's log had the reader decoding 1920x1080
frames (2026-12-08). The same DLL ships for both games; the demo has its own
installer, `install-aot3-fix.sh`, because the freeze's fix is the demo's alone.

## The freeze

The picture stops in play, the sound goes on, and switching away with Cmd-Tab
makes it move a few frames. During the freeze the GPU sat at 0-2 %, and it
froze the same with `D3DM_MTL4=0` and with `WINEMSYNC=0`.

A 5-second `sample` of the frozen game had its first Win32 thread, the one that
owns the window, at 99 %, in `NtUserPeekMessage`, `NtUserSetCursor`,
`NtUserSetCursorPos` and `NtUserClipCursor`, nearly all of it in round trips to
the server. In `AOT3_Demo.exe`:

- the window procedure at `0x1434d4790` calls `ClipCursor` and
  `SetCursorPos(centre of the client area)` on almost every message while the
  window is active in play, `WM_MOUSEMOVE` and `WM_SETCURSOR` included, without
  asking `GetCursorPos` first;
- the pump at `0x1434ad2a9` is `while (PeekMessageA(PM_REMOVE)) {
  TranslateMessage; DispatchMessageA; }`, and the frame runs only after it.

Each `SetCursorPos` makes Wine's server queue one more `WM_MOUSEMOVE`, even when
the cursor does not move, and handling it makes the game call `SetCursorPos`
again, so the loop never ends. On losing focus the game stops re-centring, the
queue drains, and the picture moves until the game's own pause menu stops it.

Windows 10 1709 and later do not post that message at once. Wine's own test
says so: `test_SetCursorPos` in `dlls/user32/tests/input.c` ends with
"SetCursorPos triggers WM_MOUSEMOVE at once.", a `todo_wine` until Paul Gofman
of CodeWeavers changed the server in Valve's Wine:
[ValveSoftware/wine `cb7dbb5605`](https://github.com/ValveSoftware/wine/commit/cb7dbb5605),
"server: Queue WM_MOUSEMOVE from set_cursor_pos() at discrete intervals."
(CW-Bug-Id #28119; the test came in with
[`d0e9a877ce`](https://github.com/ValveSoftware/wine/commit/d0e9a877ce)). The
cursor moves at once and a single `WM_MOUSEMOVE` with the latest position is
queued on a 1/240 s timer. Under Proton the demo froze the same way,
[ValveSoftware/Proton#10437](https://github.com/ValveSoftware/Proton/issues/10437),
and played once that commit reached Proton's `bleeding-edge` (2026-12-04). It is
not in upstream Wine, nor in CrossOver 27.0.0.41303, which NotProton's 41303
runners are built from.

## The fix for this one game

Until the runners carry that server change, `setcursorpos.dll`
(`setcursorpos.c`) exports `SetCursorPos` and nothing else: a call whose target
is where `GetCursorPos` already says the cursor is returns `TRUE` and is not
made, and any other goes to user32's own. NotProton's Game fix row loads it
with the line `AOT3_Demo.exe|mgf-setcursorpos.dll|user32.dll:SetCursorPos` in
`fix.txt`, which points the game's import of `SetCursorPos` at it.

Played with a test build of it on 2026-12-08: 14,059 calls not made, 2 passed
on, and no freeze. It logs to `setcursorpos.log` beside itself.

Beside the game, and on CrossOver, nothing takes the game's import, so there the
installer puts in the bridge alone and the freeze stays. The server change is
the fix for every game and is to come as its own change to the runners; then
this DLL can go.
