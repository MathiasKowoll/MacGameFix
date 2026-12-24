# Engine modules: the DualSense on a cable and over Bluetooth

Unlike the game fixes, these files go into CrossOver itself: patched Wine
modules that replace CrossOver's own in `lib/wine`, in the CrossOver Preview app (the
only CrossOver app MacGameFix keeps up from 2026-12-08; see "Which CrossOver builds are
maintained") or a NotProton runner. They give a DualSense or DualSense Edge its haptics on a
cable, the same pad on Bluetooth as if it were on a cable, XInput (its vibration
on the motors, or the pad as an XInput controller), trigger effects for a game
that sets none, and options per game that the app's **Game Feel** tab sets.
One more, `ntdll.so`, is not about the pad: on the Intel side it lets copy
protection that checks the CPU start under Rosetta (see
[Rosetta's CPU, for copy protection](#rosettas-cpu-for-copy-protection)), and on
both sides it stops Wine's threadpool timer thread from spinning (see
[The threadpool's timer thread](#the-threadpools-timer-thread)).

## What they fix

On a USB cable, macOS shows a DualSense as a 4-channel audio output. Games with
DualSense haptics play them as audio on that output, and find it by matching the
endpoint's `DEVPKEY_Device_ContainerId` with the pad's HID device, as Windows
gives both one container. Under Wine on macOS neither side has a stable
container, so these games never open the pad's output: the adaptive triggers
work, the haptics don't.

The patches give both sides the same container, derived from the USB location ID
they share. With a DualSense Edge on a cable, the HID device reports
`LocationID = 0x02100000` and CoreAudio names its output
`AppleUSBAudioEngine:Sony Interactive Entertainment:DualSense Edge Wireless Controller:2100000:1`.

| Patch | Module | Change |
|---|---|---|
| `0001-winebus.patch` | `winebus.sys` | A USB device with a location ID (`desc.uid`, set by the IOHID and Xbox 360 buses) gets a container built from it instead of a random one. |
| `0002-winecoreaudio.patch` | `winecoreaudio.so` | `get_prop_value` answers `DEVPKEY_Device_ContainerId` for an `AppleUSBAudioEngine:` endpoint with the same container. The wow64 thunk passes `VT_CLSID` through. |
| `0003-mmdevapi.patch` | `mmdevapi.dll` | The property store asks the driver for an active endpoint's container instead of reading the registry, which cannot hold a GUID and would keep it after the device is gone. |
| `0012-winecoreaudio-edge-output-name.patch` | `winecoreaudio.so` | An Edge shown as a standard DualSense (`edge=dualsense`) has the DualSense's audio device on a cable too: its output and microphone are named "DualSense Wireless Controller" instead of macOS's "DualSense Edge Wireless Controller", and their instance id carries the DualSense's product id, as the Bluetooth output already has from `0005`. Under NotProton's bridge NINJA GAIDEN 4 read every output's name and vibrated; that bridge's output was named "DualSense Wireless Controller (Bluetooth Bridge)". |

Both derivations use one namespace, `{<location>-27F2-4948-9654-152804AF6378}`.
Keep them in sync.

### Over Bluetooth

On Bluetooth a game gets less from the pad, or nothing: Sony's PC library plays
the haptics only on a cable, where it finds the 4-channel output by its
container. macOS gives a Bluetooth pad a location ID too, the low four bytes of
its address (an Edge at `50:EE:32:C4:8E:F2` is `0x32C48EF2`), so two more patches
show the Bluetooth pad as the same pad on a cable:

| Patch | Module | Change |
|---|---|---|
| `0004-winebus-bluetooth.patch` | `winebus.so` | A DualSense or Edge on Bluetooth gets the wired pad's bus type and report descriptor and keeps its location ID, so `0001` gives it the wired container. Input `0x31` becomes USB `0x01`; the game's USB `0x02` becomes Bluetooth `0x31` with its sequence and CRC. One thread per pad is the only writer to it: the game's output merged, at most every 16 ms, and the haptics, which arrive on a socket from `winecoreaudio.so` and go out 64 frames at a time in reports `0x32` (`0x33` first) every 21.3 ms. A Bluetooth link drains about 65 reports a second. |
| `0005-winecoreaudio-bluetooth.patch` | `winecoreaudio.so` | `dualsense_bt.h`, a CoreAudio facade `coreaudio.c` calls through: for each Bluetooth pad `winebus.so` serves, an output with the UID the wired pad's would have (`0002` gives it the pad's container). A thread pulls Wine's render callback at the device period, filters channels 3 and 4 to the pad's 3 kHz and sends them to the writer. The same file amplifies a wired pad's haptics in its real output's render callback when a gain is set. |

### XInput, and the triggers

A game that reads the pad itself but rumbles through XInput, such as Beast of
Reincarnation, gets no vibration: Wine's `xinput` drives a pad's motors through a
HID haptics collection, and no descriptor Sony ships has one. Replacing the
descriptor, as Wine's SDL bus does, costs the triggers, the haptics and Sony's
library. Three more patches, from MacGameVideoFix's `mgvf-0010`, `0011`, `0012`,
`0027`, `0028` and `0030`, add one instead:

| Patch | Module | Change |
|---|---|---|
| `0006-winebus-xinput-and-triggers.patch` | `winebus.so` | With `xinput=rumble`, the pad's descriptor is left as it is and one more top-level collection follows it: a multi-axis controller with no axis and no button, and two haptics collections, rumble and buzz (winebus's own template), on report ids the DualSense and the Edge do not use (output `0x03`, feature `0x04`, input `0x06`). What `xinput` writes there becomes the pad's `0x02` with the motors (flag0 `0x01`\|`0x02`), handled as the game's own output: the Edge's length, the motor power, the Bluetooth writer. With `trigger_r2=` or `trigger_l2=`, an effect on that trigger, written when the pad starts and kept when a game writes the trigger off; a game that writes an effect of its own owns that trigger from then on. Stopping releases them, and a marker in `/tmp/macgamefix-<uid>` lets the next start release what a torn-down Wine left set. It also changes `0004`'s Bluetooth writer: the haptics stream stays open through silences while the game sends and has no motor values, the queue is held near 32 ms, and with `rumble=haptics` the motor values play on the actuators. A rumble asked for in the old emulation (flag0 `0x01`) is given the improved one of firmware 2.24 (byte 39 `0x04`), as SDL 3 asks for it, on a pad that takes it: every Edge, and a DualSense from 2.24 (feature report `0x20`, bytes 44 and 45). SDL 2, 2.32 included, compares the Edge's own firmware number (`0x0217` on one here) with `0x0224` and asks it for the old one at half strength, so to an Edge the game is shown as an Edge it goes at twice what was written, up to `0xff`; Sony's library and winebus's own XInput rumble keep their strength. Over Bluetooth the writer sets the bits, out of audio mode only. |
| `0008-xinput-sony-order.patch` | `xinput1_1` to `xinput1_4`, `xinput9_1_0`, `xinputuap` (one source) | A pad with Sony's vendor id and its own descriptor (an unsigned X axis; Wine's SDL descriptor has a signed one) is read in Sony's order: the right stick on Z and Rz, the triggers on Rx and Ry, the buttons as they sit on the face (Square, Cross, Circle, Triangle, ... PS as Guide), the hat counted from its own minimum (0..7, 8 centred), and Y turned over for both sticks, as winexinput turns it over for its own report. |
| `0007-hidclass-xinput.patch` | `hidclass.sys` | A gamepad, joystick or multi-axis collection with a haptics collection is also offered under the interface `xinput` enumerates. One that carries motors and nothing else is offered to `xinput` only, and to no raw input: it has the pad's vendor and product ids, and Sony's library, which finds its pad by walking the HID interface, would see two. |

The trigger effects are the layouts NotProton's controller bridge wrote: resist
from zone 3 (strength 4 unless given), weapon from zone 3 giving way at zone 6
(7), slope from zone 2 rising to the strength (8), vibrate at 25 Hz from zone 2
(3), and rumble at 40 Hz with the game's motor, R2 with the light one and L2 with
the heavy one, in eight steps and at most one change every 60 ms. A host test
compared all 2340 cases with the bridge's `Controls.h`: the same bytes. `recoil`
follows the motor the same way, the stronger of the two, with a resistance from
zone 2 instead.

A game that sets effects of its own (God of War Ragnarök with its fix, say) takes a
trigger over the first time it writes one, and the chosen effect stops. One more
patch lets the chosen effect take the game's place instead, and lets Game Feel's
changes reach a game that is running:

| Patch | Module | Change |
|---|---|---|
| `0014-winebus-trigger-replace-and-live-settings.patch` | `winebus.so` | With `trigger_r2_replace=on` or `trigger_l2_replace=on` and an effect chosen for that trigger, the game's effects on it are rewritten: an effect the game turns on becomes the chosen one (or its second, while the other trigger is held), and one it turns off stays off; a `rumble` or `recoil` effect follows the motors while the game's is on. Until the game writes an effect on that trigger the chosen one applies as without the option, so a game that sets none is not changed. While a pad sends input, `pad.d/<game>.conf` and `pad.conf` are looked at once a second (their modification times), and when either changed every line is read again: the trigger effects are put on the pad at once, a trigger whose effect was ours and is now off is released, a trigger the game had taken follows the new choice until the game writes again, and the marker file follows. |

Over Bluetooth the writer took the motors from any game report with a rumble flag,
and a report with 0x02 alone (stay in the rumble mode) carries no motor values.
One more patch reads the flags the way the pad does on a cable:

| Patch | Module | Change |
|---|---|---|
| `0016-winebus-rumble-flag-0x02-keeps-the-motors.patch` | `winebus.so` | A game report sets the motors over Bluetooth only with 0x01 of the first flag byte (or the improved emulation's 0x04 of byte 39); with 0x02 alone the pad keeps rumbling with the values it has; with neither the emulated rumble ends, as before. Grand Theft Auto V Enhanced rumbles with 0x03 and updates its lights and triggers with 0x02 and the motors at 0: on a cable it vibrates, and over Bluetooth every rumble stopped within a few milliseconds (2026-10-26). The log's motor rises and falls, and the trigger effects that follow the motors, read the flags the same way. |

`winebus.so` and `winecoreaudio.so` share one header, `include/wine/mgf_pad.h`
(added by `0004`): the log, Game Feel's settings files, the game id, the clock,
the real-time thread and the Bluetooth pads' socket. What only `diagnostics=on`
says is in a patch of its own, the series' last, so the patches before it hold
only what a game needs:

| Patch | Module | Change |
|---|---|---|
| `0042-controls-diagnostics.patch` | `winebus.so`, `winecoreaudio.so` | With `diagnostics=on`: the pad's input rate (in 2 s windows, said once a minute and at once for a gap of 100 ms or more), when the game's motors rise and fall, each shape of what a game writes, the feature reports it reads and sets, the motor power it sets, the Bluetooth haptics' queue and delay, the haptics' level, and what a game asks of the haptics output and keeps waiting in it. The `observed:` lines MacGameFix reads back are not part of it. |

With `xinput=pad`, `0006` puts the two haptics collections inside the pad's own
top-level collection instead, so `0007` offers the pad itself to `xinput`, which
reads it with `0008` and drives its motors through the same reports. The pad
keeps Sony's vendor and product ids, which `XInputGetCapabilitiesEx` hands a game,
so a game that chooses its button prompts from them can show PlayStation's. Its
own report lengths do not move: the feature report added is 17 bytes and the
output 5. A game that also reads the pad itself would get its input twice; that
is what `xinput=rumble` is for.

With `xinput=rumble` the pad is two HID devices to Wine, so its own gets an
`&Col01` in its device id; both keep its container.

### Shown as a DualShock 4

Some games' Sony code knows only the DualShock 4. Mortal Kombat 11 plays with a
DualSense (`edge=dualsense`, `xinput=off`) and never vibrates: its rumble goes to
its 2017 `libScePad`, which opens a USB DualShock 4 and nothing else. One more
patch shows the pad as that one:

| Patch | Module | Change |
|---|---|---|
| `0013-winebus-dualshock4.patch` | `winebus.so` | With `pad_as=dualshock4`, a DualSense or an Edge on a cable, or over Bluetooth shown as wired, is a USB DualShock 4 to the game: `054C:05C4`, "Wireless Controller", the pad's own version number, and the 467-byte DualShock 4 descriptor ViGEmBus gives its virtual pad. `dualshock4.h` translates both ways, as Linux's `hid-playstation.c` lays both pads out. The pad's input `0x01` becomes the DualShock 4's: sticks, buttons, PS and the touchpad click, a 6-bit counter, triggers, the timestamp divided by 16, gyro and accelerometer as they come, unscaled (feature `0x02` gives the game the pad's own calibration to read them with), the battery, and one touch report with Y scaled from 1080 to 942; mute and the Edge's Fn and back buttons have nowhere to go. The game's output `0x05` becomes the pad's `0x02`: the motors, kept through a report that sets only the light bar, as a DualShock 4 keeps them, and the light bar; a blink (flag `0x04` with an on or off time that is not 0) is logged and not played. From there, read from code and not measured, it takes the path of any `0x02` the game writes: the improved rumble emulation (without the doubling an Edge shown as an Edge gets), `motor_power=full`, the chosen trigger effects, over Bluetooth the writer, which is where `rumble=haptics` plays. The output `0x05` has no motor power, so nothing in the game claims it; `motor_power=full` claims it at `0x00` for either pad shown as a DualShock 4, on a cable as over Bluetooth. Feature reports are answered in the module and never reach the pad, whose ids mean other things: `0x02` from the pad's own calibration (its `0x05`, read once), `0x12` and `0x81` from its address (its `0x09`), `0xa3` ViGEmBus's (hardware `0x3100`), any other declared id zeros; every set is acknowledged and dropped. XInput carries at most its rumble: `xinput=rumble` from the game's own file (every game's `pad.conf` line does not reach it, so a DualShock 4 game stays a single device unless it asks) keeps `0006`'s collection, its feature report moved from `0x04`, which the DualShock 4 declares, to `0x07`; `xinput=pad` is refused and logged. Over Bluetooth it gets no haptics output. Everything that drives the pad itself (the writer, the triggers, the motor power, the logs) goes by its real product id. |

Read from code, not measured: Mortal Kombat 11's `libScePad.dll` accepts `054C`
with `05C4` or `09CC`, an input report of 64 bytes, no Bluetooth feature `0x06`,
and a feature `0xa3` whose hardware version (bytes 35 and 36) is `0x3100` or more;
it reads features `0x12`, `0xa3` and `0x02`, sets `0x14` (17 bytes), and rumbles
with output `0x05`, flag `0x01`. Crysis 2 Remastered's executable makes the same
product id check and the same `0x3100` comparison.

Measured: `tests/dualshock4/run.sh` (run with `/bin/bash`) takes `dualshock4.h` out
of the patch, builds it with the Mac's clang and checks every input field, the
output at 48 and 64 bytes, a blink and blink times of 0, the feature replies and the
descriptor: 125 checks passed on 2026-10-22, and the four `winebus.so` were built with it.

Played on 2026-10-22: Mortal Kombat 11's `libScePad` opened the pad shown as a
DualShock 4 (it read `0x12`, `0xa3` and `0x02` and set `0x14`) and the game rumbled
it, with an Edge over Bluetooth and on a cable and a standard DualSense over
Bluetooth, XInput off. Crysis 2 Remastered opened it the same way and showed
PlayStation's prompts, but sent no rumble to it. Played again the same day with
`xinput=rumble` beside the identity, an Edge over Bluetooth: nothing was written to
XInput either. It rumbles only the XInput controller it plays with, so it stays one
(see [`docs/vibration.md`](../docs/vibration.md#2096600)); no game played has vibrated
through XInput's rumble beside the identity yet. With `diagnostics=on` the log says
which DualShock 4 feature reports a game reads and sets, and whether it writes `0x05`.

By default the app chooses for each Steam game from its store page: a game listed
as supporting the DualSense (category 57) gets `xinput=rumble`, which every game
gets, and one that is not gets `xinput=pad`. An exception gets a preset once it is
measured: God of War Ragnarök, for one, lists the DualSense, but under Wine it does
not load Sony's library and reads XInput. For `xinput=pad` Steam Input must be off for the game,
or it sees Steam's controller beside the pad; Steam's own default turns Steam
Input on for a PlayStation pad in exactly the games the store does not list.

None of these patches touch a device that is not a DualSense. Without the Game
Feel options they behave as `0001`-`0003` alone.

### The pad's audio output through SetupAPI

Some games find the pad's audio output through SetupAPI instead of the endpoint's property
store: they read the HID device's container (`SPDRP_BASE_CONTAINERID`) and look for the audio
render interface (`{e6327cad-dcec-4949-ae8a-991e976a79d2}`) with the same container. Nioh 3 does,
about 70 times a second. Wine registers no audio device with SetupAPI, so the list is always empty:
such a game never opens the pad's output, and with a DualSense it rumbles nothing at all.
Nioh 3 also reads the endpoints' containers with `SetupDiGetDeviceRegistryPropertyA` and the pad's with
the W function: Windows gives a WCHAR string from both, Wine's A function an ANSI one, so the two never
compare equal.

| Patch | Module | Change |
|---|---|---|
| `0009-mmdevapi-setupapi-endpoints.patch` | `mmdevapi.dll` | Each endpoint is also written as Windows lists it: a device `SWD\MMDEVAPI\<endpoint id>` of the AudioEndpoint class, with the driver's container as its `ContainerId`, and the render or capture interface, linked while the endpoint is active. Its path, `\\?\SWD#MMDEVAPI#<endpoint id>#<interface class>`, is one `ActivateAudioInterfaceAsync` takes, and the endpoint id in it one `GetDevice` takes. |
| `0010-setupapi-base-containerid-wchar.patch` | `setupapi.dll` | `SetupDiGetDeviceRegistryPropertyA` returns `SPDRP_BASE_CONTAINERID` as the W function does, a WCHAR string, as Windows returns it. |
| `0011-xaudio2-mastering-voice-device.patch` | `xaudio2_9.dll` | A mastering voice opens the device the game names, by its endpoint id or its render interface's path, instead of the default one: Wine passed no device to FAudio. The name becomes FAudio's device index, the active render endpoints in the enumerator's order with the default one at 0. |

Measured on 2026-10-22 with a DualSense Edge over Bluetooth: with the three patches Nioh 3 found the
pad's output, created an XAudio2 mastering voice with that interface's path as its device id
(`\\?\swd#mmdevapi#{0.0.0.00000000}.{…}#{e6327cad-…}`, which `0011` resolved to the pad's endpoint)
and played its haptics on the Bluetooth pad's output, in its Immersive mode; the player felt them. It
needed the Edge shown as a standard DualSense and XInput off (`edge=dualsense`, `xinput=off`, its
suggested settings): with the Edge shown as an Edge, or with XInput's motors device beside the pad
(`&Col01` in the pad's id), it found the output and never created the voice. In Functional mode, and
without the patches, it never sends a motor value.

### What the site shows of them

`docs/engine/engine.json` is what the site's /wine page reads from main: every series in
`engine/patches/` with its patches, the modules each changes and a permalink to the last commit
that changed it, and the code the page shows, cut from the patches. `tools/export-engine-docs.py`
writes it from two hand-written files: `docs/engine/patches.json`, one line per patch saying what
it does (a patch without one fails), and `docs/engine/excerpts.json`, which function to cut, or
which hunk. It also lists every CrossOver build there are modules for, with its series and
whether it is maintained or only kept (`crossover`; see "Which CrossOver builds are
maintained"). After committing a change to a patch, run the script and commit what it writes; the
Engine docs check (`--check`) fails a pull request that leaves it behind.

### The options

The modules read their options from MacGameFix's support folder, written by its
Game Feel tab: `pad.d/<Steam app id>.conf` for the game, then `pad.conf` for
every game; the first line with a key wins. A game is known by the Steam app id
Steam and NotProton give it (`SteamAppId`, `SteamGameId`,
`STEAM_COMPAT_APP_ID`), else by its prefix's path (`compatdata/<id>/pfx`). A
CrossOver bottle gave neither on 2026-10-19 (`game=-` in the log), so in a bottle
only `pad.conf` applies.

When they are read: `winebus.so` reads every line but the haptics' strength once,
when its `winedevice.exe` starts with the prefix. Under NotProton every launch
starts the game's own prefix, so a change applies from the game's next start; in
a CrossOver bottle the prefix starts with Steam or the game opened there and
stays up, so a change waits until Steam is quit there and opened again. From
`0014`, `winebus.so` reads them again within a second of a change while a pad
sends input: the trigger effects follow then, and so does a line read on each
report, `motor_power` among them; what shapes the device the game sees
(`bluetooth`, `edge`, `pad_as`, `xinput`) waits for the next start as before
(read from code; not yet tried on a pad). The
haptics' strength is read by `winecoreaudio.so`, in the game, each time a game
starts its haptics; `edge` is read there too, when a process lists its audio
devices, for the game as `winebus.so` knows it, so that both name the Edge alike.
`winecoreaudio.so` reads `edge` alone and never `pad_as`, while `winebus.so` lets
`pad_as=dualshock4` win over `edge=dualsense`: for a game whose pad is shown as a
DualShock 4 the app writes `edge=edge` beside `pad_as=dualshock4` in its own file,
which is read first, so `winecoreaudio.so` does not name an Edge's audio device a
DualSense's. Over Bluetooth such a pad gets no haptics output (`0013`); on a cable
it keeps the audio device macOS shows, under its own name, so a standard DualSense
there is still offered to the game as a DualSense's audio device (the modules' side
read from their code, not played).

| Line | Effect |
|---|---|
| `bluetooth=wired` | A Bluetooth pad shown as wired (`0004`). |
| `motor_power=full` | `winebus.so` claims an Edge's motor power at `0x00` in every report (`0004`). Sony's library claims it so for a standard DualSense and never for an Edge, which then stays at the reduction it stores. With `pad_as=dualshock4` it claims it for either pad (`0013`): the DualShock 4's output has no motor power to claim it with. |
| `edge=dualsense` | `winebus.so` shows an Edge to the game as a standard DualSense, on a cable or over Bluetooth (`0004`), unless `pad_as=dualshock4` shows it as a DualShock 4; `winecoreaudio.so` names the wired Edge's audio device, output and microphone, as a DualSense's too (`0012`), and reads no `pad_as`. For titles whose Sony library does not know the Edge, or that look for the pad's output by its name. |
| `pad_as=dualshock4` | A DualSense or an Edge shown to the game as a USB DualShock 4, its reports translated (`0013`): for titles whose Sony code knows only that pad, such as Mortal Kombat 11's `libScePad` (read from its code). On a cable, or over Bluetooth with `bluetooth=wired`; without it a Bluetooth pad is left as it is, and the log says so. In `winebus.so` it wins over `edge=dualsense`; `winecoreaudio.so` does not read it. XInput gets the pad's rumble only with `xinput=rumble` in the game's own file, never the pad itself; for a Bluetooth pad it does not take, `xinput=` applies as usual. The app writes `bluetooth=wired`, `edge=edge` and the XInput line beside it: `bluetooth=wired` so that it takes over Bluetooth too, `edge=edge` so that every game's `edge=dualsense` does not name that pad's audio device a DualSense's in `winecoreaudio.so`. The game gets no haptics and sets no trigger effects of its own; the chosen trigger effects take the same path as for any game (read from code). Played with Mortal Kombat 11 (see `0013`). |
| `haptics_gain_cable=<1-4>`, `edge_haptics_gain_cable=<1-4>` | The haptics multiplied on a cable, a DualSense's and an Edge's, with a soft limit: linear to 0.8, then a curve that never passes 1.0. |
| `haptics_gain_bluetooth=<1-4>`, `edge_haptics_gain_bluetooth=<1-4>` | The same over Bluetooth. A pad does not feel every game alike on both: a standard DualSense felt the same at 1 in Spider-Man 2, and F1 23's light haptics needed 2 over Bluetooth to feel as steady as on a cable. An older file's `haptics_gain` or `edge_haptics_gain` counts for both connections. |
| `xinput=off\|rumble\|pad` | What XInput gets of the pad (`0006`-`0008`): nothing; its vibration on the motors (every game's default); the pad itself as an XInput controller (the default for a game the store does not list for the DualSense). |
| `trigger_r2=<effect>[@1-8]`, `trigger_l2=<effect>[@1-8]` | A trigger effect for a game that sets none: `off` (the default), `resist`, `weapon`, `slope`, `vibrate`, `rumble` or `recoil`, with an optional strength. `rumble` vibrates and `recoil` resists with the game's own motor values. |
| `rumble=haptics` | Over Bluetooth, the game's motor values played on the actuators while it plays no haptics of its own: the heavy motor a 65 Hz tone on the left, the light one 160 Hz on the right, ramped per 64-frame block, at the haptics' strength over Bluetooth (`haptics_gain_bluetooth`, `edge_haptics_gain_bluetooth`) up to full scale; at 1× NotProton's bridge synthesizer, sample for sample in a host test. On a cable the pad's own rumble plays. Off (`motors`) by default. |
| `trigger_r2_with_l2=<effect>[@1-8]`, `trigger_l2_with_r2=<effect>[@1-8]` | A second effect for a trigger while the other is pressed (from 40 of 255, released under 20, read from the pad's input): a weapon on R2 while L2 aims. `off`, the default, keeps the first. |
| `trigger_r2_replace=on`, `trigger_l2_replace=on` | The chosen effect in place of the game's own, on the game's timing: on while the game's is on, off while it is off (`0014`). Without an effect chosen for that trigger the game's own goes through. `off`, the default, leaves a trigger to a game that sets an effect. |
| `diagnostics=on` | What a game writes to the pad and reads from it, and a level meter of its haptics, in the log; the pad's input rate once a minute, and at once for a gap of 100 ms or more (`0042`). |

The modules log to `/tmp/macgamefix-<uid>/pad.log`, each line naming its game;
what a game was seen to do (haptics, motors, trigger effects, motor power,
Bluetooth) the app reads back into its table.

Upstream, Wine MR !360 does the same for PulseAudio on Linux. It has been a
draft since July 2022, and its author notes it needs MR !359 (mmdevapi) and a
winebus counterpart.

## Rosetta's CPU, for copy protection

> From MacGameFix 2.0.0 this improvement is no longer put into a CrossOver: Improvements has
> no section for it, and the agent neither installs it nor puts it back. NotProton's runners
> did not use it: there a game gets the same from the **Engine fixes** row. A CrossOver that
> still has it from an earlier version keeps those files until CrossOver is updated or
> installed again; `engine-modules.sh <CrossOver> --restore --part=rosetta` takes them out by
> hand, and `--status --part=rosetta` names them (`left`). From 2026-12-08 the catalog no longer
> ships it for CrossOver Preview 41303 either, but five files a NotProton fix takes
> ("Which CrossOver builds are maintained"); NotProton's runner for Preview 41073 still gets it,
> for Forza Horizon 6. What follows is what the patches do, which is also what that row does.

Under Rosetta, Phantom Blade Zero's Denuvo spins one core at 100% and never opens
a window. Rosetta's x86 CPU lacks what the protection checks for, and two of its
answers differ from a real CPU's. Two patches to the Intel side's `ntdll.so` make
it look more like one, and a third runs code Rosetta skips. The game's code is
not touched. The first two come from Hrava's `ntdll-rosetta-cpu-fidelity` and a
D3DMetal fallback, both written for CrossOver 26.3 and handed to us in a package
for that game; the Wine 11.17 copy is ported to 41073, where every signal-path
helper takes `struct thread_data`. The third, `0019`, is ours, from Persona 4
Golden, and so is `0020`, which turns `0017`'s CPUID bits on for every game.

| Patch | Module | Change |
|---|---|---|
| `0017-ntdll-rosetta-cpu-fidelity.patch` | `ntdll.so` | Under Rosetta only (`is_rosetta2`): CPUID leaf 7 gains CLFLUSHOPT and CLWB (EBX) and RDPID (ECX) in Rosetta's own CPUID table, only when `WINE_ROSETTA_CPUID7_OR` asks for them; CLWB and RDPID are emulated on the invalid-opcode trap; Dr0-Dr3 execution breakpoints set through `NtSetContextThread` are emulated with non-executable pages and single-stepping, and Dr7's bit 10 reads as set while one is enabled; an access through a non-canonical address is reported as Windows reports the general protection fault, an access violation at address -1, instead of the real address. |
| `0019-ntdll-rosetta-smc-cpuid.patch` | `ntdll.so` | Rosetta runs the instructions of a block as it translated them, even when one of them has just rewritten the next: copy protection decrypts a `cpuid` that way (`add dword [rip+0], key`, then the four bytes it changed), and Rosetta runs the old bytes. When the old first instruction is one byte long it carries on from the `cpuid`'s second byte, `0xa2`, which decodes as `mov [imm64], al` and faults on the eight bytes after it. That fault, with `0f a2` just before the faulting address and the address those eight bytes hold, means the `cpuid` never ran: `ntdll` runs it, with Rosetta's own answers (and `0017`'s leaf 7), and resumes after it. A `cpuid` skipped without a fault cannot be seen. |
| `0020-ntdll-rosetta-cpuid-by-default.patch` | `ntdll.so` | `0017`'s CPUID bits are on when `WINE_ROSETTA_CPUID7_OR` is unset, so a game with this kind of protection needs no setting of its own; `WINE_ROSETTA_CPUID7_OR=0` leaves Rosetta's leaf 7 as it is. Every CLWB and RDPID it emulates is counted, and the count is logged (an `err:seh` line) at 1, 10, 100... times, since each costs a trap. |
| `0018-ntdll-d3dmetal-fallback.patch` | `ntdll.so` | A 64-bit process with `CX_GRAPHICS_BACKEND=d3dmetal` gets D3DMetal's DLL folder first in its DLL path when it is not there: `lib/apple_gptk/wine` (`lib/apple_gptk3/wine` with `CX_GRAPHICS_BACKEND_VERSION=3`), or 26.3's `lib64/apple_gptk/wine`. Phantom Blade Zero started by NotProton got wined3d's DXGI and vkd3d without it and refused to start ("failed the SM6 hardware preflight"). `CX_ACTIVE_GRAPHICS_BACKEND` cannot tell whether it was routed: the game inherits it from its bootstrapper. A process CrossOver did route is left as it is. |

The CPUID bits are on for every process (`0020`), and a game can turn them off or
choose them: `WINE_ROSETTA_CPUID7_OR=0`, or `01800000,00400000` for all three (EBX
bits, then ECX bits, in hex; any other bit is ignored). `ntdll.so` reads it from the environment, or from
`HKCU\Software\Wine\AppDefaults\<exe>\Environment`. The registry suits a game
started by a Steam client that was already running, which does not inherit the
launch's environment. NotProton drops `WINE_*` variables from launch options;
`NOTPROTON_ENV_WINE_ROSETTA_CPUID7_OR=0 %command%` passes it. Before `0020` the
bits were off unless asked for. The rest takes effect only when a
program meets it: an instruction Rosetta does not have, a hardware breakpoint,
or a fault through a non-canonical address.

On NotProton, `rosetta-cpu` in `fixes/engine` (the **Engine fixes** row) does what
`0017`, `0019` and `0020` do from outside `ntdll.so`, execution breakpoints
included, so a runner with CodeWeavers' own `ntdll.so` needs none of the three.
In NotProton's runner for CrossOver Preview 41303 the Intel side now keeps
CodeWeavers' `ntdll.so`, `kernel32.dll`, `kernelbase.dll`, `user32.dll`,
`win32u.so`, `dwrite.dll` and `directmanipulation.dll` and NotProton's `ntdll.dll`
(`LEAVE` in `engine-modules.sh`); a runner the modules gave them before gets the
kept files back on its next update. What they carried comes per game from the
Engine fixes row (`0017` to `0021`, `0026` to `0029`, `0038`, `0041`), and `0039`
and `0040` reach F1 25 alone as a runner variant (see "A GPUI program's fonts and
window"). Left behind: 2XKO's `0032` to `0036`, which never made it start; `0033`'s
`win32u.so` reaches Red Dead Redemption 2 alone as a runner variant, since without it the
Rockstar Games Launcher never shows Social Club's window and gives up after 30 s (twice
with CodeWeavers' `win32u.so`, then signed in with `0033`'s, 2026-11-26). Red Dead
Online's `0037` comes from NotProton's **Red Dead Online fix** row, which Red Dead
Redemption 2's fix switches on (see below). From 2026-11-26 the runner's FEX side leaves
the same files too: its `0021`, `0026` and `0027` come from the Engine fixes row, which arms
there (see "The engine fixes on the FEX side"), and the games the rest were for play on
Rosetta. `0022` goes as well. Phantom Blade Zero plays on Rosetta, and returns to FEX only
once FEX runs D3D12 games; `0022` would then come back for it alone, as a variant. A
CrossOver app keeps every module. `engine-modules.sh <runner> --retire` takes out only what a build retired, putting
nothing in: Forza Horizon 6's fix runs that on 41303, where it needs nothing of the
improvement. Played on 2026-11-25 on NotProton's `ntdll` with CodeWeavers' `kernel32`
and `kernelbase`: F1 25, EA SPORTS FC 27, Forza Horizon 6, Phantom Blade Zero,
STAR WARS: Galactic Racer and Persona 4 Golden.
Measured on 2026-11-25 with Phantom Blade Zero on CrossOver Preview 41303's
runner: with NotProton's `ntdll.so` and `rosetta-cpu` without the breakpoints,
Denuvo spun for minutes, twice; with CodeWeavers' `ntdll.so` plus `0017` alone it
started; with NotProton's `ntdll.so` and `rosetta-cpu` with the breakpoints it
reached Unreal in 12 seconds, after more than ten emulated breakpoints.
From 2026-12-16 (PR 379, by bxsonic) `rosetta-cpu` also arms a breakpoint that one
thread sets on another with `SetThreadContext`, at once, rather than when the
target next takes a signal from Wine, which a thread blocked in a server wait
never does. It arms one set through a handle to the calling thread too, sets
Dr6's bit for the breakpoint that fired, and leaves alone a thread of another
process. Tales of Berseria's protection sets its breakpoint from a worker thread
while the main thread waits, and closed with exit code 10 without it. Phantom
Blade Zero, Rayman Legends Retold, STAR WARS: Galactic Racer and Forza Horizon 6
still played with it, 2026-12-16.

`ntdll.so` is built from the same CrossOver sources as CodeWeavers', so their
hacks stay: CW HACK 22144, the loader link, among them. Like CodeWeavers', 26.3's is built with
libunwind (`UNWIND=yes` in `wine-11.0/build.conf`) and 41073's without, and
neither uses `pipe2`, which the SDK declares from macOS 27 only. The FEX side
keeps CrossOver's own: the patches are for Rosetta.

Measured on 2026-11-01, CrossOver Preview 27.0.0.41073's NotProton runner, Intel
side, with the same two patches built by NotProton's experiment:

- A probe saw leaf 7 extended, and CLWB and RDPID run, only with
  `WINE_ROSETTA_CPUID7_OR` set.
- Phantom Blade Zero passed Denuvo, compiled its shaders, reached the menu and
  was played for 32 minutes; it quit cleanly.
- A D3D12 probe failed 2 times in 150 runs with this `ntdll.so` and 2 in 150 with
  CodeWeavers'. Each failure starts as macOS's malloc aborting on heap corruption
  (`tiny_free_no_lock`) in D3DMetal's process, which Wine dispatches as a Windows
  exception. `RtlVirtualUnwind2` then reads a garbage Rsp walking macOS's frames:
  `0017` reports that fault as the general protection fault, CodeWeavers' as an
  access violation at that address.

Persona 4 Golden's Denuvo (2026-11-01): with or without `WINE_ROSETTA_CPUID7_OR` it
died about 12 s in, at `P4G.exe+0x269d745b`, writing `0xfffffff22d819090`, `rax=0x80000002`,
the fault it had in September on 26.3. The bytes there at the fault are a stub that decrypts
a `cpuid` (leaf `0x80000002`, the processor's name) with the instruction before it, and the
address is the eight bytes after that `cpuid`. Its 34 bytes, copied into a small program,
fault the same way under Rosetta with no Wine at all (a macOS x86_64 binary, `SIGSEGV` at
the same address); with a jump between the add and the `cpuid` they run, and with other
instructions in place of the `cpuid` Rosetta runs the old bytes every time. With `0019` the
stub runs a thousand times and returns the name's first four bytes. Persona 4 Golden then
played at about 60 fps on Preview 41073's NotProton runner with `0019` and no
`WINE_ROSETTA_CPUID7_OR` at all: it needs `0019` alone.

Not played yet: CrossOver 26.3, and a CrossOver app's bottle (only the runner),
with these builds.

Reported by NotProton (2026-11-02), not played here: Planet Zoo 2 and STAR WARS: Galactic
Racer run under Rosetta with this `ntdll.so` and no fix or launch option of their own, on an
M4 Pro with macOS 27.2 and Game Porting Toolkit 4.0b3 (D3DMetal 4). Galactic Racer was seen
racing at about 80 fps with MetalFX's temporal scaling.

Measured here on 2026-11-03, an M4 Max with macOS 27.2, Preview 41073's NotProton
runner: with `0017` and `0019` and no setting, both died before their first frame,
Planet Zoo 2 on an unhandled access violation at address -1 in its own code. With
the CPUID bits both got past Denuvo, which led to `0020`. Galactic Racer then ran,
and since `0020` it starts with no launch option. Planet Zoo 2 stops a few seconds
later on an assertion in its DirectStorage texture loader
(`frTextureLoadQueue_DirectStorage.cpp`), with `DXGI_ERROR_UNSUPPORTED` from
`DStorageCore.dll` on its stack; without `dstoragecore.dll` it stops earlier, so it
has no path without DirectStorage. Not yet explained.

## The threadpool's timer thread

Wine 11.17's threadpool keeps its timers in two queues, absolute and relative,
and its timer thread waits on one Wine timer for each. When no relative timer is
pending it arms that one with `rel_now - MAXLONGLONG`, as good as never. wineserver
turns a relative expiry into a deadline by subtracting its monotonic clock
(`timeout_to_abstime`), which overflows for that value, and the timer is signalled
at once. A program whose threadpool timers all have an absolute due time then keeps
the thread waking and re-arming both timers, two `set_timer` requests and a wait each
turn, until its next timer is due. Wine 11.0 (CrossOver 26.3) has the older timer
thread, which waits on a condition variable, and is not affected.

| Patch | Module | Change |
|---|---|---|
| `0021-ntdll-timer-relative-overflow.patch` | `ntdll.so` | `NtSetTimer` sends wineserver a relative expiry of at most 2^62 (about 14,600 years), which cannot overflow, instead of one closer to `-MAXLONGLONG`. |

Measured on 2026-11-10, an M4 Max with macOS 27.2, Preview 41073's NotProton
runner (Intel side), with a probe that re-arms a one-shot threadpool timer with an
absolute due time from its own callback, and counts of the requests the process
sends wineserver:

| Due time | Before: `set_timer`/s | Before: waits/s | After: `set_timer`/s | After: waits/s |
|---|---|---|---|---|
| now + 16 ms | 75,022 | 37,449 | 226 | 57 |
| now + 1 ms | 58,982 | 28,724 | 3,058 | 765 |

A timer set with a relative expiry of `-MAXLONGLONG`, or of `rel_now - MAXLONGLONG`,
was signalled within 100 ms before; it is not after. Relative and periodic
threadpool timers were already fine (a 1 ms periodic timer: about 1,600 to 2,000
`set_timer` a second for 1,000 callbacks, before and after). The absolute timer now
fires when wineserver wakes, about 0.3 to 1 ms after its due time, as any Wine
timer does; the spinning thread had caught it a little sooner, so the 1 ms probe
runs 764 callbacks a second instead of 983.

Forza Horizon 6 at its title screen, D3DMetal, the same day: before, 88,000
`set_timer` requests a second, all from the `wine_threadpool_timerqueue` thread,
which used half a core, and wineserver at 57% of a core. After (this `ntdll.so` in
its runner only): no `set_timer` among the requests it sends most, 12,000 requests a
second in all (registry reads from one of its own threads), the timer thread under
20 ms of CPU in 5 s, wineserver at 8%. The process makes 850,000 system calls a
second instead of 1,100,000. Its hitch about once a second is the copy protection's
work under Rosetta and stays; in one 3-minute run its frames lost 38 ms a second
to it, against 45 before, which one run does not establish.

On the FEX side (the same runner's arm64 Wine, the same day) the overflow is the
same: both expiries were signalled within 100 ms before and are not after. The probe
re-arming a 16 ms absolute timer for 3 s used 1.6 s of CPU (0.39 user, 1.22 system)
and wineserver 1.6 s before; after, 0.07 s and 0.17 s, at 57 callbacks a second
instead of 62.

Not fixed here: `NtDelayExecution` with a relative timeout of `-MAXLONGLONG`
returns at once too (the same probe, 2026-11-10); waits with such a timeout do not.

## The FEX side's async I/O status

Wine completes an asynchronous read or write by storing its `IO_STATUS_BLOCK`'s
`Information`, then its `Status` with release semantics (`set_async_iosb`), which
clang emits on arm64 as `stlr`. On Apple silicon `stlr` faults when its four bytes
cross a 16-byte boundary, and an x86 game under FEX may put its `OVERLAPPED` there:
Phantom Blade Zero lost an early thread to it, in two runs, on NotProton's FEX
runner. The Intel side stores with an x86 `mov` and is not affected.

| Patch | Module | Change |
|---|---|---|
| `0022-ntdll-aarch64-unaligned-iosb-status.patch` | `ntdll.so` (FEX side) | On aarch64, a release barrier (`dmb ish`) and a plain store, which may sit anywhere, in place of the store-release: the same ordering. |

It does in source what NotProton's experimental binary patch of 41073's FEX
`ntdll.so` (`6fbdff6` on its `experiment/fex-d3dmetal-bridge` branch) did, so that
installing this `ntdll.so` over that one loses nothing. Measured on 2026-11-10 with
that branch's probe, an overlapped pipe read whose `Status` sits at a given offset
of a 16-byte granule: CodeWeavers' own `ntdll.so` dies at offset 14; this one passes
at offsets 0, 2, 13, 14 and 15.

## The engine fixes on the FEX side

`mgf-engine.dylib` has had an arm64 half from the start, but until 2026-11-26 nothing
checked it. On the FEX side, NotProton's arm64 `ntdll.dll` loads the libraries named in
`NOTPROTON_PLUGIN_LIBS` through `npload.so`, which it finds in the prefix's Steam folder.
That side's wine drops `DYLD_INSERT_LIBRARIES`. `fixes/build-engine.sh` now runs the
checks there too, on CodeWeavers' own arm64 `ntdll.so`, `kernel32.dll` and `kernelbase.dll`.

Two things kept the fixes from arming there:

- The arm64 `ntdll.so` (41303) puts thunks in its syscall table, as the x86_64 one does for
  a few. `NtSetTimer`'s, at slot 0x62, is `and w4, w4, #0xff` then `b NtSetTimer`.
  `NtMapViewOfSection`'s, at slot 0x28, moves its tenth argument within the stack and then
  branches. `mgf_thunk_target` reads those now. `package-family` and `low-allocations`
  look the entry up through `mgf_syscall_slot` and chain to what it held, the thunk
  included.
- Wine's dispatcher passes stack arguments in 8-byte slots. Apple's arm64 ABI packs them to
  their own size, which is why that thunk exists. A hook in the entry takes those 32-bit
  arguments as whole slots (`mgf_stack_u32`).

How each fix does on the FEX side, 2026-11-26:

- **Checked there:** timer-overflow, dualstack-ipv4 and enumerator-name. Each fails without
  the library and passes with it.
- **Arm there, no check of their own:** low-allocations and once-reentry.
- **Not there yet:** package-family. On this side kernel32.dll is an ARM64X image, mapped
  with `NtMapViewOfSectionEx`, and an x64 program reads its ARM64EC exports. Its check runs
  and only reports.
- **Rosetta's alone:** rosetta-cpu and direct-syscall.

## IPv4 options on a dual-stack socket

Windows applies an `IPPROTO_IP` option set on an `AF_INET6` socket to the socket's
IPv4 traffic, which on a dual-stack socket (`IPV6_V6ONLY` off) is its IPv4-mapped
peers. macOS refuses every `IPPROTO_IP` option on an `AF_INET6` socket with
`EINVAL`, and Wine hands that on as `WSAEINVAL` (10022). Linux is said to accept
them, which would leave Proton unaffected; that was not measured here.

Forza Horizon 6 opens its UDP game socket that way before matchmaking: `[::]`, port
3074, `IPV6_V6ONLY` 0, `SIO_UDP_CONNRESET` and `SIO_UDP_NETRESET` (both accepted),
then `IP_DONTFRAGMENT` 1 and `IP_TTL` 255. Both options fail, the game closes the
socket, tries 5250 and later 5002 the same way, and never joins a session: no UDP
socket stays open, and the online session search fails with or without a VPN
(`WINEDEBUG=+winsock`, Steam edition on NotProton's 41303 Rosetta runner,
2026-11-13).

Found, patched and probed by [prsloan](https://github.com/prsloan) (#73).

| Patch | Module | Change |
|---|---|---|
| `0026-ntdll-dualstack-ipv4-options.patch` | `ntdll.so` (both sides) | When the host refuses `IP_DONTFRAGMENT`, `IP_TTL`, `IP_MULTICAST_TTL` or `IP_MULTICAST_LOOP` on an `AF_INET6` socket with `EINVAL`, the option is set, or read, as its IPv6 counterpart (`IPV6_DONTFRAG`, `IPV6_UNICAST_HOPS`, `IPV6_MULTICAST_HOPS`, `IPV6_MULTICAST_LOOP`). Read before anything set them, the hop limits answer -1 ("the system default"); `IP_TTL` then reports the TTL in use (`net.inet.ip.ttl`, 64) and `IP_MULTICAST_TTL` 1, as Windows reports its own defaults. A host that accepts the IPv4 option never takes this path. `IP_TOS` is left as it was: no game here needs it, and Windows ignores it by default. |
| `0027-ntdll-dualstack-ipv4-options-switch.patch` | `ntdll.so` (both sides) | `WINE_DUALSTACK_IPV4_OPTIONS=0` turns `0026` off for a program: it sees macOS's refusal as before. On by default. Through NotProton it is `NOTPROTON_ENV_WINE_DUALSTACK_IPV4_OPTIONS=0` in the game's launch options |

The counterpart is not a stand-in: on macOS it reaches IPv4-mapped traffic. A
native probe (macOS 27.3 beta, arm64 and x86_64 under Rosetta) sent a datagram to
`::ffff:127.0.0.1` from a dual-stack socket with `IPV6_UNICAST_HOPS` 200, and the
IPv4 receiver read TTL 200 (`IP_RECVTTL`; the default is 64). It also reaches the
socket's IPv6 traffic, which an IPv4 option does not on Windows, and on an
`IPV6_V6ONLY` socket that is all it reaches. It is not Rosetta's or FEX's: both sides'
Wine meet the same kernel, so `NTDLL_ARM64` names it too.

`tests/dualstack-udp/run.sh` runs both probes. Without arguments it builds `dsprobe.c`
for arm64 and x86_64 and checks the kernel's side above (26 checks). Given a runner's
`CrossOver` folder and a side, it builds `udpopts.c` with llvm-mingw and runs it under
that side's Wine in a throwaway prefix: a Windows program that opens the socket as FH6
does, reads three of the options before anything sets them, sets and reads back all four,
sends to `::ffff:127.0.0.1`, and checks that an `AF_INET` socket's own options still work
(26 checks). In copies of the 41303 NotProton runner on 2026-11-14, the runner's own
`ntdll.so` failed 11 on both sides: the defaults read and the four options set and read,
all with 10022. With `0026`, none failed on either side, and `IP_TTL` read 64 before it
was set. The `AF_INET` socket's checks passed every time. (An earlier `0026` answered that
first read with the hop limit's -1, 4294967295 to the program; FH6 never reads it.)

For those runs the FEX side's `ntdll.so` was built from `NTDLL_ARM64`'s tree with
`build.sh`'s configure line, on its own: `build.sh 27.0.0.41303 … arm64` stopped before
that step, in `0023`'s `context->Rip` in `dlls/ntdll/unix/server.c`, which the main arm64
tree compiles and `0023` wrote for x86_64 only. `0023` now keeps those two lines to
x86_64, and `build.sh` builds both sides again.

The modules in `modules/27.0.0.41303` carry `0026` and `0027` since 2026-11-15: `x86_64-unix/ntdll.so`
and `aarch64-unix/ntdll.so`, built by `build.sh` from the series as above. The rest of
that folder is as it was, `ntdll.dll` included: `0026` changes `socket.c` only, which is
in the unix half, and a rebuilt PE file differs from the last in its bytes without
differing in its code. With these two files in a copy of the 41303 NotProton runner,
`run.sh` failed none of the 26 checks on either side (11 before, on both), and with
`WINE_DUALSTACK_IPV4_OPTIONS=0` in its environment it failed the same 11 again, on both.

`0026` is on for every program because it only acts where the program was about to get
`WSAEINVAL`. The switch is for a program that does worse with the counterpart than with
the refusal; none is known.

Played the same day: Forza Horizon 6, Steam edition, build 483970, with this pair in
the runner (`+winsock` on). Both UDP sockets took the counterparts
(`IPv4 option 28 on an IPv6 socket: IPv6 option 62 = 1, applied`, and option 4 = 255)
and stayed open, port 3074 carried 27,643 sends in a 15-minute session, and an online
Eliminator event was played to its end. FH6 also sets `IPPROTO_IP` option 76
(`IP_USER_MTU`, 1384), which Wine's `ws2_32` does not know (a FIXME); the game carries
on without it. The FEX side was not played.

## A direct system call while the thread is suspended

Copy protection makes some of its system calls with a `syscall` instruction of its own, in
memory it allocated, not through ntdll's stubs. Wine on macOS receives each one as
`SIGSYS` and sends the thread into its system call dispatcher from the handler. Under
Rosetta 2 that signal does not wait for its turn. When `SIGUSR1` reaches the thread at
the same instruction (another thread called `SuspendThread` or `GetThreadContext` on it,
or the server has a system APC for it), `SIGUSR1`'s frame is built first, with the thread
just after the instruction and the system call not made, and then:

- `SIGSYS` is delivered on top of that frame before `usr1_handler` has run. Its context
  is the entry of the signal trampoline on the signal stack, and Wine sends that into the
  dispatcher: the system call runs on the signal stack with whatever the registers hold
  and returns into the middle of the trampoline. `usr1_handler` never runs, the thread
  that suspended it waits for ever in `GetThreadContext`, and the thread itself spins in
  user mode. One run also printed an assertion of Rosetta's own runtime:
  `assertion failed [guest_ucontext->uc_link == nullptr]: uc_link not null
  (ThreadContextSignals.cpp:480 sigreturn)`;
- or `SIGSYS` is not delivered at all, and the program carries on after its instruction
  with the system call number in `rax` where the status should be.

Blocking `SIGSYS` in the other handlers' masks turns the first into the second: Rosetta
drops a blocked one.

The signal of an exception meets `SIGUSR1` the same way: `SIGILL`, `SIGSEGV`, `SIGBUS`,
`SIGFPE` or `SIGTRAP` is delivered on top of `SIGUSR1`'s frame, with the trampoline's
entry as its context. Wine takes that for the place of the exception, finds it on the
signal stack and ends the thread:
`err:virtual:virtual_setup_exception nested exception on signal stack addr 0x7ff811803400
stack 0x10014fff0`. Copy protection raises exceptions on purpose by the thousand (an
undefined instruction, a breakpoint, a bad address) and steps over them in a handler of
its own, so a thread of it that is being suspended does not last.

Found on 2026-11-16 with a diagnostic that suspended Forza Horizon 6's threads to read
where they were (the game's protection makes direct system calls: a thread in one shows
its instruction pointer in private executable memory). Two sessions ended that way, one
with the game exiting with status 1, one with it hung, and a third hung the same day
with `0028` alone in the runner, which is how the exceptions' half was found. Which of
the two ended each session was not established, and whether the game meets either
without a tool, through the server's own `SIGUSR1`, was not measured.

Rayman Origins Enhanced Edition meets the exceptions' half with no tool at all
(2026-12-03, CrossOver Preview 41303 through NotProton): its copy protection raises
some 640 deliberate exceptions in its main thread at start, and that thread ended with
`nested exception on signal stack` about 3 s after Ubisoft Connect started the game, in
every start. With the fix armed for it (`direct-syscall` in `mgf-engine.dylib`, through
`MGF_ENGINE_FIXES` at first) the line is gone and the game reached its menu in four of
five starts; the fifth ended with a stack overflow in the same thread, before the first
emulated execution breakpoint, and is not explained. `tests/direct-syscall-suspend/stepping.c`
shows the same fault without the game: a thread single-stepping in a loop while another
suspends it, or suspends it and reads its context, stays in `usr1_handler` for ever or
hangs the process, and goes on with the fix.

| Patch | Module | Change |
|---|---|---|
| `0028-ntdll-direct-syscall-under-suspend.patch` | `ntdll.so` (Intel side) | `sigsys_handler` only notes a `SIGSYS` whose context is on the signal stack, and `usr1_handler`, when it is done, enters the system call from the context it was given if one was noted. With none noted it enters it only if the two bytes before the thread are `0f 05`, `rax` could be a system call number, the thread has not been through the dispatcher (which leaves the return address in `rcx`, as the instruction does) and `r10` equals `rcx`, as after the `mov r10,rcx` a system call stub starts with: those two bytes can end any instruction, so a program that loads `r10` another way keeps the second outcome. A `SIGSYS` whose thread is not just after a `syscall` instruction, or has been through the dispatcher already, is ignored (never seen). Under Rosetta only. `WINE_DIRECT_SYSCALL_DEFERRAL=0` turns it off; through NotProton that is `NOTPROTON_ENV_WINE_DIRECT_SYSCALL_DEFERRAL=0` in the game's launch options |
| `0029-ntdll-exception-ahead-of-suspend.patch` | `ntdll.so` (Intel side) | A signal that finds the thread on the signal stack with nothing on it yet was delivered ahead of another handler. `segv_handler` and `fpe_handler` ignore it there: the instruction has not run and faults again once the other handler returns to it. `trap_handler` notes a breakpoint, whose instruction has run, and `usr1_handler` sends the thread back onto its `int3` when it is done. A single step delivered that way is ignored and not replayed. Under Rosetta only, and under `0028`'s switch |

`tests/direct-syscall-suspend/run.sh <CrossOver folder>` runs threads that make direct
system calls and check every result, a pair that waits and wakes through them, four
pairs that do so through kernel32, three threads that raise an exception in a loop (an
undefined instruction, a breakpoint, a bad address) and count it in a vectored handler,
and a thread that suspends them all in turn without pause. Measured the same day in
copies of the 41303 NotProton runner (macOS 27.2, M4 Max), with msync and without; the
first four rows are from before the test raised exceptions:

| `x86_64-unix/ntdll.so` | Result |
|---|---|
| the runner's (`0027`) | fails in 1 to 3 s, every run: a look never returns from `GetThreadContext` |
| `SIGSYS` blocked in the other handlers (tried, not kept) | no look is lost, and 4 of some 3,000 direct calls made in 9 s return `0x31`, their own number |
| with `0028` | 30 s each way: 150,511 and 139,843 looks, 164,106 and 160,341 pairs of direct calls, nothing lost, none run twice |
| with `0028`, `WINE_DIRECT_SYSCALL_DEFERRAL=0` | fails as the runner's does |
| with `0028`, the test raising exceptions | no look is lost, and all three raising threads are ended by Wine within seconds (`nested exception on signal stack`) |
| with `0028` and `0029` | 30 s each way: 155,596 and 162,912 looks, 221,003 and 192,106 pairs of direct calls, 1.08 and 1.61 million exceptions, each seen once, nothing lost |
| with both, `WINE_DIRECT_SYSCALL_DEFERRAL=0` | fails: a raising thread is ended and a look never returns |

In a 30 s run with one thread making direct calls and 419,492 looks at it, an
instrumented build counted 562 system calls entered because their `SIGSYS` came on top
of the handler and 7 because it never came; two 40 s runs of the same on the patch as
it is returned no wrong status. The same test through ntdll's stubs alone
(nine kinds of wait, 13 million waits, 73,000 looks) loses nothing without the patch:
the defect needs the direct call.

A fourth raising thread, which sets the trap flag (`run.sh <folder> <seconds> step`), is
left out by default: with it Rosetta's own runtime once stopped the process, with `0029`
in place, `assertion failed: emulated forward to an arm pc that isn't in translated code
... (ThreadContextRegisterState.cpp:694 move_to_instruction_boundary)`, at that thread's
`popfq`. Nothing in Wine was found to answer for that, and nothing here addresses it.

The diagnostic itself, run against threads of all these kinds outside the game for 60 s
with both patches: 9 captures, every look returned, 3.9 million exceptions and 1.2
million direct calls all accounted for.

The modules in `modules/27.0.0.41303` carry `0028` and `0029` since 2026-11-16:
`x86_64-unix/ntdll.so`, built by `build.sh` from the series. The rest of that folder is
as it was. `tests/dualstack-udp/run.sh` still fails none of its 26 checks with it. The
patch is in `signal_x86_64.c`, which the FEX side's `ntdll.so` does not compile; what
that side does with a program's `syscall` instruction was not looked at. Forza Horizon 6
was played with `0028` alone (menus, a load and the open world, as before it); it has not
been played with `0029` yet.

## 2XKO's copy protection, and an ntdll.dll shaped like Windows'

2XKO (Riot, free to play; Vanguard left it in patch 1.3.3b) starts `Lion-Win64-Shipping.exe`,
whose `stub.dll` unpacks the game in its `DllMain`. Among the first things it does is read
`C:\windows\system32\ntdll.dll` from disk and parse it. With the `ntdll.dll` these modules
installed since `0023` it ran off the end of what it had read, took its failure path through
a chain of nested exceptions, and the process died a second later with `0xC000001D` (or, on
the way there, overflowed its stack in the dispatcher): the game's `.text` was never made
executable. `0023` gave `ntdll.dll` 40 MB of static diagnostic storage, so its `.data` was
`0x2610e9c` bytes in memory against `0x1000` in the file, and `SizeOfImage` `0x26ca000`.
CodeWeavers' own `ntdll.dll`, 26.3's, and one built here from 41303's sources without the
series all passed. With the stores taken out of the image the whole series passes. What the
protection reads on disk matters, not what is loaded: CodeWeavers' file on disk with this
series' file loaded passes, and this series' file on disk fails whatever is loaded.

| Patch | Module | Change |
|---|---|---|
| `0031-ntdll-diagnostic-stores-on-demand.patch` | `ntdll.dll` (Intel side) | The FH6 diagnostic stores, `__wine_exception_burst_records` (16 MB), `__wine_bridge_refusal_records` (21 MB), `__wine_software_exception_bridge_census` (2 MB) and `__wine_software_exception_chain_diagnostics` (51 KB), are allocated when their capture is switched on (`WINE_EXCEPTION_BURST_AUTO`, `WINE_BRIDGE_REFUSAL_TRACE`, the private probe's mode), prefaulted as the static ones were. Their exports are now pointers, NULL until then: a reader takes the export's value, not its address. `.data` is back to `0x44bc` and `SizeOfImage` to `0xbf000`. Nothing changes while no capture runs |

The other four are the work of NotProton's creator (https://github.com/NotProtonNot/NotProton),
who plays 2XKO on CrossOver Preview and handed them to the user on 2026-11-18: diffs against
41303's sources and binaries built from them. Thanks to them, 2XKO runs here at all. Their binaries were checked against our own builds of the same diffs (exports and
imports equal; the toolchain differs, theirs needs macOS 27.2 for `pipe2`) and are not used:
these modules are built here.

| Patch | Module | Change |
|---|---|---|
| `0032-ntdll-writecopy-pagefile-views-on-macos.patch` | `ntdll.so` (Intel side) | A copy-on-write view of a section backed by the page file is mapped writable and shared, not copy-on-write, outside Linux. Without it (and everything else in place) the game wrote nothing more after starting and exited after 66 s, short of the screen with which it starts; with it, it reached its sign-in screen in 30 s. On its own it changes every program's mapping of such sections; `0036` keeps it to the Riot Client's and 2XKO's processes |
| `0033-win32u-draw-into-other-process-top-level-windows.patch` | `win32u.so` | A shared-memory window surface flushed to a top-level window of another process is drawn at the window's visible origin. The Riot Client draws its window from another process (Electron). With CrossOver's own `win32u.so` the client's Wine process crashed in its main run loop (macOS reports for "Menu Helper", 2026-11-17 and 19); with this patch the client showed and worked. Which of the two the patch answers for was not isolated |
| `0034-kernelbase-device-paths-from-GetMappedFileNameW.patch` | `kernelbase.dll` | `GetMappedFileNameW` answers with a device path, `\Device\HarddiskVolume1\...`, as Windows does, instead of `\??\C:\...`. Copy protection checks where its modules are mapped with it |
| `0035-user32-GetPointerDevice-stub.patch` | `user32.dll` | `GetPointerDevice`, which the game imports, exists and fails with `ERROR_INVALID_PARAMETER` |
| `0036-ntdll-writecopy-shared-only-for-riot.patch` (ours) | `ntdll.so` (Intel side) | `0032` only where its executable is `Lion.exe`, `Lion-Win64-Shipping.exe`, `RiotClient*.exe` or `Riot Client.exe`; `WINE_WRITECOPY_SHARED=1` or `0` turns it on or off for any process. See below |

**Why `0032` is kept to Riot's processes.** On Windows, a copy-on-write view of a section keeps
what its process writes to itself. Mapped shared, as `0032` does, every write goes back into the
section and every other view of it sees it. Shipped as it came in modules catalog 1795122029,
that applied to every program the Rosetta improvement reaches. A probe of ours
(`CreateFileMapping` on the page file, one view `FILE_MAP_WRITE` and one `FILE_MAP_COPY`, a write
through the copy-on-write view, read back through the other), run on 2026-11-19 in a copy of
NotProton's 41303 runner:

| ntdll.so | Executable | The copy-on-write view's write reaches the section | It sees a later write to the section |
|---|---|---|---|
| main before `0036` | `probe.exe` | yes | yes |
| main before `0036` | `Lion-Win64-Shipping.exe` | yes | yes |
| with `0036` | `probe.exe` | no, as Windows | no, as CrossOver's own |
| with `0036` | `Lion-Win64-Shipping.exe`, `Lion.exe`, `RiotClientServices.exe`, `Riot Client.exe` | yes | yes |
| with `0036` | `LionHeart.exe` | no | no |
| with `0036`, `WINE_WRITECOPY_SHARED=1` | `probe.exe` | yes | yes |
| with `0036`, `WINE_WRITECOPY_SHARED=0` | `Lion-Win64-Shipping.exe` | no | no |

Neither behaviour is Windows' whole: Windows keeps the write private *and* shows the view the
section's later writes on pages it has not written. macOS's private mappings do not give the
second, which is what `0032` buys for 2XKO; every other program gets CrossOver's own behaviour
back.

`build.sh` builds `kernelbase.dll`, `user32.dll` and `win32u.so` when the series' `build.conf`
says `PROTECTION_MODULES=yes`, and `kernel32.dll` with `kernelbase.dll` since `0041` (see
"EA SPORTS FC 27: FindPackagesByPackageFamily"). `win32u.so` is built as CodeWeavers build theirs, with FreeType
and MoltenVK, in a build directory of its own (`build-<id>-<arch>-win32u`) configured with them;
the libraries for its link tests come from a CrossOver of the build (`CROSSOVER_LIB`, a
NotProton runner's by default). `engine-modules.sh` puts all three in the Rosetta improvement
with `ntdll`, since they are for copy protection.

Measured on 2026-11-19 (M4 Max, macOS 27.2.1, CrossOver Preview 41303 in its Steam bottle,
the player's patches on CodeWeavers' files): the game reached its title screen and played,
signed in through the Riot Client. Two minutes in training mode: 52.2 frames a second
(57.2 the median second, 60 the cap), 5.6 ms of graphics a frame, no shaders compiled, but a
gap over 100 ms in 35 of 121 seconds, coming in runs of several seconds, the longest 432 ms,
and one second at 1 frame. The processor ran at full speed with no thermal warning. Not yet
explained; the protection decrypting code on first use is the suspect.

## Red Dead Online: TCP connections without TCP options, on request

`0037` (wine-11.21, both sides' `ntdll.so`) connects a process's TCP sockets with macOS's
`TCP_NOOPT` when it is asked for: the SYN carries no MSS, window scale, SACK or timestamp
option, and the connection uses none.

- **Asked for with** NotProton's own switch, the file `notproton-tcp-noopt` beside the prefix
  (`compatdata/<app id>/notproton-tcp-noopt`), which earlier versions of Red Dead Redemption
  2's fix (`fixes/install-rdo-tcp.sh`) wrote, or with `WINE_TCP_NOOPT=1` in the process's environment.
  NotProton does not always hand a launch option's `WINE_*` variable to the game (a launch
  through `open` keeps only `NOTPROTON_ENV_*`), so in its launch options that is
  `NOTPROTON_ENV_WINE_TCP_NOOPT=1 %command%`.
  `WINE_TCP_NOOPT=0` turns it off even where the file is. Read once per process.
- **Why:** Red Dead Online's connection to its servers needs it on a Mac. NotProton's creator
  (https://github.com/NotProtonNot/NotProton) found it and handed us a patch that sets it in
  wineserver, where the `connect()` is made. Socket options belong to the socket, not to one
  descriptor of it, so `0037` sets the same option on the same socket from ntdll, through the
  process's own descriptor, just before ntdll hands `IOCTL_AFD_WINE_CONNECT` to wineserver
  (`connect` and `ConnectEx` both go that way). It then ships in the `ntdll.so` MacGameFix
  already carries instead of a `wineserver` of its own, and it is decided per process rather
  than for the whole prefix.
- **What it costs:** with no window scaling a connection keeps at most 64 KB in flight, and
  with no MSS option the server sends segments of 536 bytes. Fine for a game's control
  connection; slow for a large download over the same process. So it is never on by default.

Measured on 2026-11-20 with `engine/tests/tcp-noopt/run.sh` in a copy of NotProton's 41303
runner, both sides (a Winsock `connect()` to a listener on 127.0.0.1, which reads macOS's
`TCP_CONNECTION_INFO` and `TCP_MAXSEG` of the connection it accepts):

| ntdll.so | Asked for | TCP options of the connection | MSS the listener sees |
|---|---|---|---|
| main (`2a707b5a`) | `WINE_TCP_NOOPT=1`, or the file | timestamps, SACK, window scale | 4024 |
| with `0037` | nothing | timestamps, SACK, window scale | 4024 |
| with `0037` | `WINE_TCP_NOOPT=1` | none | 536 |
| with `0037` | the file | none | 536 |
| with `0037` | the file and `WINE_TCP_NOOPT=0` | timestamps, SACK, window scale | 4024 |

The FEX side gives the same rows.

In NotProton's 41303 runner on Rosetta the Intel side keeps NotProton's own `ntdll.so`,
without `0037`. There Red Dead Redemption 2's fix switches on NotProton's **Red Dead Online
fix** row instead (`NOTPROTON_TCP_NOOPT=1` in the game's launch options), whose library,
NotProton's creator's `tcp-noopt.dylib` that MacGameFix carries
(`app/notproton-plugins/plugins/tcp-noopt.c`), sets the same option on the game's sockets
from outside `ntdll`, leaving loopback connections alone. Checked on 2026-11-26 with
`run.sh <runner> --plugin <tcp-noopt.dylib>` on that runner, with NotProton's `ntdll.so`
(`13b6d0b2`), to this Mac's own network address: timestamps, SACK and window scale and an
MSS of 4024 without the library; none and 536 with it. Red Dead Online was played with the
row on 2026-11-26 and reached its online world.

## Allocations with no address stay low

`0038` (wine-11.21, the Intel side's `ntdll.so`) keeps an allocation that names no
address below the area Wine reserves near the top of the address space.

- **What changed in Wine:** Wine 11.21 reserves `0x10000`-`0x200000000` and
  `0x7ff000000000`-`0x7ff600000000` in a 64-bit process and searches its reserved areas
  bottom-up (`map_view`, `map_reserved_area` in `dlls/ntdll/unix/virtual.c`). A program
  that fills the low area, 8 GB less its own image, then gets addresses from
  `0x7ff000000000` up. Wine 11.0 (CrossOver 26.3) reserved about 1.6 GB low and asked
  macOS after that, which gives low addresses, as Windows does for such an allocation.
- **Who it broke:** F1 25, a 6.5 GB image (`0x140000000`-`0x158…`). On CrossOver Preview
  41303 and on NotProton's runner for it, 2026-11-23, started by Swofty Launcher: 11
  sessions of 11 ended 42 to 62 s after the game started; with the mod loader attached,
  at `F1_25.exe+0x416a797`, reading through `r15 = 0x000080000c656760`, a pointer to a
  low object with bit 47 set. The loader's log had the game's objects at `0x7ff0…`,
  `0x7ff1…` and `0x7ff2…`; on CrossOver 26.3, where the game ran, at `0x28e…`, `0x3dd…`
  and `0x4…`.
- **With `0038`:** an allocation with no address, no upper limit and no `MEM_TOP_DOWN`
  takes the reserved areas below the high one, then what the host gives, and the high
  area only when the host has nothing. The game's objects are at `0x4…`, `0x5…` and
  `0x6…`, and it plays, modded and not, from CrossOver Preview and from NotProton.
- **`WINE_LOW_ALLOCATIONS_FIRST=0`** gives the old order back. Read once per process.

Not done: the run with the switch at `0` on the same build, a game that never fills the
low area, and the FEX side, whose `ntdll.so` does not carry it (`NTDLL_ARM64`).

## A GPUI program's fonts and window

`0039` and `0040` (wine-11.21, `dwrite.dll` and `directmanipulation.dll`, both sides) let
a program built on GPUI open its window. Swofty Launcher is one, as the Zed editor is.

- **`0039`, DirectWrite:** `IDWriteFontSet::GetMatchingFonts(family, weight, stretch,
  style)` was a stub that returned `E_NOTIMPL`. GPUI looks its fonts up there, found
  none and stopped: "failed to resolve font '.SystemUIFont' or any of the fallbacks:
  .ZedMono, .ZedSans, Helvetica, Segoe UI, …, Arial". It now returns the set's fonts of
  that family, the closest to the weight, stretch and style asked for first, in the
  order a family's own `GetMatchingFonts` gives. The family is matched on the Win32
  family name, the one family name a set's entry can be asked for in that file, so a
  family whose faces carry Win32 names of their own gives only the faces under the name
  asked for.
- **`0040`, Direct Manipulation:** with fonts, GPUI stopped at "failed to open window:
  initializing Direct Manipulation: Not implemented (0x80004001)". Nothing in Wine hands
  a touch or a precision touchpad's pointer to Direct Manipulation, so no manipulation
  ever starts; the calls that set a viewport up now succeed all the same. A viewport
  keeps its rectangle, its status and one event handler, which is never called; the
  manager's `Activate` and `Deactivate`, the update manager's `Update` and the viewport's
  `SetContact` and `Stop` do nothing. Touchpad pinch and inertia do not happen; the wheel
  does.
- **Still the program's to ask for:** `GPUI_DISABLE_DIRECT_COMPOSITION=1`. Wine's
  DirectComposition gives a window nothing to draw to, and GPUI has that switch for it.
- **Where they go:** a CrossOver app gets both. NotProton's 41303 runner keeps
  CodeWeavers' on its Intel side; F1 25's fix copies ours from the modules catalog
  into `swofty/window` and writes a NotProton runner variant for them
  (`notproton/variants/mgf-f125-swofty.conf`), which the play script asks for with
  `NOTPROTON_RUNNER_VARIANT`. Only starts through Swofty run on that runner copy.

Played on 2026-11-23 on NotProton's 41303 runner (Rosetta) with Swofty Launcher's
official 1.10.35 release and no third-party DLL: with CodeWeavers' two modules its log
ends at the font error; with `0039`, at Direct Manipulation; with both, at "window
drawn" and "window opened", and its Play started F1 25. Not done: the FEX side, and a
program that uses neither.

## EA SPORTS FC 27: FindPackagesByPackageFamily

`0041` (wine-11.21, `kernelbase.dll` and `kernel32.dll`, both sides) adds
`FindPackagesByPackageFamily`, which Wine 11.21 does not have.

- **What it is:** the Windows function that lists the installed packages of a package
  family: it takes the family's name and a filter, and fills a count, the packages' full
  names and their properties. Wine has `GetPackagesByPackageFamily`, which says no package
  is installed; `kernelbase.spec` had this one as a commented stub, and `kernel32.spec`
  did not name it.
- **Who it stopped:** EA SPORTS FC 27 (Steam, 1.0.142.20665) on NotProton's runner for
  CrossOver Preview 41303, 2026-11-23. Its activation log,
  `ProgramData\Origin\Logs\FC27_16425884_OnlineActivation_Log.html`, says "License
  signature is good." and then "Missing DLL: KERNEL32.dll Function:
  FindPackagesByPackageFamily", four starts of four, and the game ends at the dialog
  "There is a problem with your game's setup. Please reinstall your game."
- **With `0041`:** `kernelbase.dll` has the function and `kernel32.dll` exports it as a
  forward to `kernelbase.dll`'s. It reports no packages: count 0, buffer length 0,
  `ERROR_SUCCESS`, as `GetPackagesByPackageFamily` does; `ERROR_INVALID_PARAMETER` when
  the count or the buffer length is a null pointer.
- **`kernel32.dll` is a module since then**, as the game asks `KERNEL32.dll` for the
  function. `build.sh` builds it wherever it builds `kernelbase.dll`
  (`PROTECTION_MODULES=yes`), and `engine-modules.sh` installs and restores it with
  Rosetta's improvement, beside `kernelbase.dll`. An install made before the modules had
  it reads as outdated; installing again keeps CrossOver's own `kernel32.dll` in the
  backup folder and puts ours in its place.

Played on 2026-11-23 on NotProton's 41303 runner (Rosetta) with ad hoc builds of the two
modules from this tree, put in by hand: the game started. Not done: these signed files
themselves, the FEX side, and a program that gets packages back from the function on
Windows.

## Forza Horizon 5: the Xbox sign-in window

`0043` (wine-11.21, `win32u.so`, both sides) keeps a shared-memory window surface from
being flushed while the USER lock is held.

- **What it is:** a window whose parent is in another process gets CodeWeavers'
  shared-memory surface (CX HACK 23950, `dlls/win32u/dce.c`). Its flush is a message to the
  parent's process, `WM_WINE_FLUSHSHMSURFACE`, sent with `send_message_timeout`. No message
  is sent with the USER lock held: `send_inter_thread_message` calls
  `user_check_not_lock`, which asserts.
- **Where it went wrong:** `apply_window_pos` calls `update_surface_region` while it holds
  the window pointer, which is the USER lock, and `update_surface_region` holds it too when
  it calls `window_surface_set_shape`. That ends in `window_surface_flush`, and so in the
  surface's flush: a driver call for every other surface, a message for this one. With
  something to flush at that moment, the process aborts: `err:system:user_check_not_lock
  BUG: holding USER lock`, `Assertion failed: (0), function user_check_not_lock, file
  sysparams.c, line 351`.
- **Who it stopped:** Forza Horizon 5 (Steam) on NotProton's runner for CrossOver Preview
  41303. The game's WebView2 browser process (`msedgewebview2.exe`, thread `CrBrowserMain`)
  aborted so while the Xbox sign-in page was up, and the game faulted two seconds later, as
  it does when its WebView2 window goes away (a read of 0 at `exe+0x53441F9`). Seen on
  2026-11-18, twice, while the page was typed in, and on 2026-11-26 with the stack: its
  return addresses, read in CodeWeavers' `win32u.so`, are `apply_window_pos`,
  `window_surface_set_shape`, `window_surface_flush`'s call through `funcs->flush`, and
  `send_message_timeout( 0x80000011, SMTO_ABORTIFHUNG | SMTO_BLOCK, 500 )`. A player who is
  signed in already does not meet it: the browser's window is then never drawn.
- **With `0043`:** with the lock held the flush does nothing and says so, so the surface's
  bounds stay as they are, and the message loop's own flush (`flush_window_surfaces`),
  which holds no lock, sends them, as it sends every other draw. The lock's check is
  unchanged.
- **Where it reaches a game:** a CrossOver app gets `win32u.so` with Rosetta's
  improvement. NotProton's 41303 runner keeps CodeWeavers' `win32u.so` (`LEAVE` in
  `engine-modules.sh`), so there the fix comes to the game alone, in memory: Forza
  Horizon 5's fix writes a NotProton row of the game's own (`fixes/np-plugin-fh5.conf`),
  a `patch =` on `win32u.so`. `window_surface_set_shape` ends in a jump to
  `window_surface_flush`, and the row turns that jump into a return (one byte, found once
  in CodeWeavers' file), which leaves the shape to the message loop's flush as well. It
  needs NotProton's plugin host and a NotProton that reads `patch`. Without the plugin host
  (a NotProton older than 1.3.0) nothing carries the fix on that runner, and MacGameFix
  does not put a `win32u.so` of its own in NotProton's runner, which would drop NotProton's:
  the fix reads half there and says why.

The same code is in Wine 11.0 and 11.17 as CrossOver ships them; `win32u.so` is built for
41303 alone.

## Two audio streams at an output that does not run at 48 kHz

`0045` (wine-11.23, `winecoreaudio.so`, both sides) counts the device's buffer frame size at
the device's own rate.

- **What it is:** `unix_create_stream` turned the stream's period into frames at the
  stream's rate, clamped them against `kAudioDevicePropertyBufferFrameSizeRange` and wrote
  them as `kAudioDevicePropertyBufferFrameSize`. The device counts both in frames at its own
  nominal rate, and `unix_get_device_period` reads the size back with that rate. mmdevapi
  gives every shared stream the device's period (`adjust_timing`), so with an output at
  44.1 kHz and a game's streams at 48 kHz each new stream made the device's period longer:
  512 frames are 116100, written back as 557; the next stream read 126304 and wrote 606.
  CrossOver Preview 20261006 and later have this code; CrossOver 26.3 gave every stream
  10 ms and never wrote the size.
- **Who it stopped:** Horizon Forbidden West and Days Gone crackle when the Mac's output is
  not at 48 kHz (MacGameFix issue 359). The game's spatial stream had 557 frames a period and
  its stereo stream 606, and the game filled the spatial one once every period of the other:
  44,119 frames a second where 48,000 are played, the rest silence. Reproduced on 2026-12-15
  with a MacBook Pro's speakers at 44,100 Hz, NotProton's 41428 Rosetta tool: the main menu
  crackles; at 48,000 Hz it is clean.
- **With `0045`:** the device's frames come from the period at the device's rate, so a
  stream that asks for the device's period writes back the size it read, and every shared
  stream gets the same period, as on Windows, where the shared streams of one endpoint run
  at the engine's period. A period outside the range becomes the nearest one the device
  takes, and the stream's frames follow it. The stream's frames stay at its own rate and its
  period is their length.
- **Checked:** `tests/coreaudio-period/run.sh` (run with `/bin/bash`) takes
  `period_at_device_rate` out of the patch and `muldiv` out of the CrossOver sources, and
  makes streams of 44.1, 48 and 96 kHz on devices of 22.05, 44.1, 48, 88.2, 96, 176.4 and
  192 kHz, with ranges that clamp, as mmdevapi makes them: the device's size stays as the first stream left
  it, every stream is asked for one period, two streams' periods differ by less than a frame,
  and each stream gets its rate in frames a second. The arithmetic before `0045` must fail it
  on a 44.1 kHz device, with the issue's numbers (116100 and 126304, 557 and 606 frames).
- **Where it reaches a game:** a CrossOver Preview app with the controllers' improvement
  gets `winecoreaudio.so` with it. NotProton's 41428 runner keeps CodeWeavers'
  `winecoreaudio.so` (`LEAVE` in `engine-modules.sh`), and the modules' own file carries the
  controls' patches too (`0002`, `0005`, `0012`, `0042`), which reach a game only with the
  DualSense controllers row. So on NotProton `0045` comes from a row of its own, **Audio at
  any output rate** (`docs/notproton.md`): a runner variant with a `winecoreaudio.so` that has
  `0045` alone on CodeWeavers' sources, both sides, for the 41428 and 41531 runners only, one
  variant for each build (`companions` in `fixes/notproton-plugins.json`).
  `VARIANT=audio-rate ./build.sh` builds it from the patches `AUDIO_RATE` names in the
  series' `build.conf`, into `fixes/mgf-winecoreaudio-<41428|41531>-x86_64.so` and
  `fixes/mgf-winecoreaudio-<41428|41531>-aarch64.so` (Building them, below). They export and import
  what CodeWeavers' files do, bind each CoreAudio call the controls library takes once and
  have the same Unix call table, so with both rows on the controls still take their calls
  (`tests/audio-rate-variant/run.sh`). MacGameFix switches the row on for every Steam game on
  a 41428 or 41531 tool.
- **Left as it was:** a stream made with `IAudioClient3::InitializeSharedAudioStream` asks for
  its own period (mmdevapi's `stream_init` without `force_def_period`), and that period still
  becomes the device's buffer frame size. A stream opened before it keeps its own period, so
  two streams can still differ. Windows answers such a call with
  `AUDCLNT_E_ENGINE_PERIODICITY_LOCKED` when its engine already runs at another period. The issue's log has no such call: Horizon
  Forbidden West opens its streams with `Initialize`.

## Measured

Measured on 2026-10-18 on CrossOver Preview 27.0.0.41069, in a NotProton runner,
with PR #203's wrapper taken out:

- Six games played their haptics on a cable with a DualSense Edge and with a
  standard DualSense: Marvel's Spider-Man 2, CONTROL Resonant, F1 23, Beast of
  Reincarnation, Ghost of Tsushima and Returnal.
- Mortal Shell II, which drives the motors and trigger effects itself, kept
  working.
- The pad's HID got `ContainerId = {02100000-27F2-4948-9654-152804AF6378}`.
- The pad's output was in use while playing.
- The game process mapped the patched `mmdevapi.dll` and `winecoreaudio.so`.

That round ran on an earlier build of the same patches: its unix half was built
with llvm-mingw's clang and macOS 27 as the minimum. The `modules/27.0.0.41069`
of MacGameFix 1.5.0 came from `build.sh` as it was then: CONTROL Resonant played
its haptics on a cable with it, on the Intel side, installed by the app.

Bluetooth and the options, measured on 2026-10-18 with Marvel's Spider-Man 2 on
the 41069 runner's Intel side, a DualSense Edge, with development builds of
`0004` and `0005`:

- Over Bluetooth the Edge was the wired pad: `Enum\USB\VID_054C&PID_0DF2` with
  `ContainerId = {32C48EF2-27F2-4948-9654-152804AF6378}`; the adaptive triggers
  worked, and the haptics, "the same as on a cable".
- The game claims the motor power at `0x00` in every report when it sees a
  standard DualSense, and never when it sees an Edge. It sends the same haptic
  signal to both (a level meter: same peaks and RMS for the same moments, peaks to
  1.1). With the power claimed and the Edge's haptics at 2x, the Edge felt like a
  standard DualSense, over Bluetooth and on a cable.
- It reads feature reports `0x09`, `0x20` and `0x05` only, never the Edge's
  profile reports (`0x70`-`0x7b`).

Measured on 2026-10-19 with the modules as built here, installed by the app, on
the Intel side, Steam Input off for the game unless said:

- Marvel's Spider-Man 2, 41069 runner: an Edge and a standard DualSense, on a
  cable and over Bluetooth: triggers and haptics. Its own gain in `pad.d/` was
  read before `pad.conf`, and felt.
- F1 23, 41069 runner: an Edge shown as a DualSense (`edge=dualsense` from its
  `pad.d/`) and a standard DualSense, on a cable and over Bluetooth, and both pads
  over Bluetooth at once. A standard DualSense over Bluetooth felt jerky at 1x and
  steady at 2x, where on a cable 1x was steady. With Steam Input on, its haptics
  over Bluetooth started and stopped, in two runs; off, they were steady. The
  level meter showed the same continuous signal leaving the module either way.
- CONTROL Resonant, 41073 runner: an Edge over Bluetooth and a standard
  DualSense on a cable: haptics and triggers.
- In a CrossOver Preview 27.0.0.41073 bottle: F1 23 with an Edge on a cable,
  seen as an Edge (buttons, haptics, triggers), and Beast of Reincarnation with an
  Edge over Bluetooth: haptics and triggers, and motor rumble only once Steam
  Input was on.
- A pad switched on after the game started got its triggers and not its
  haptics: Wine's `mmdevapi` lists the audio outputs once, when the game starts.

Measured later on 2026-10-19, `0006`-`0008`, an Edge over Bluetooth, Steam Input off:

- Onimusha: Way of the Sword, 41069 runner, `xinput=pad` by the store's rule: the
  game was controlled through XInput and rumbled on the motors, and R2's recoil while
  L2 was pressed worked. R2's slope on its own was left free: a launch starts and
  stops Wine more than once, and a Wine that stopped released the triggers after the
  next one had set them. A fixed effect is now written again as its trigger starts to
  be pressed (not played yet).
- Uncharted: Legacy of Thieves Collection, 41073 runner, with diagnostics: the game
  asked 32 ms of buffer on a cable and 30 ms over Bluetooth, and kept 21 ms and
  10-30 ms waiting there. Over Bluetooth the haptics stream restarted 54 times in two
  minutes, each restart a mode switch, 30 ms and the pad's audio set up again; kept
  open, the writer's queue then sat at its 170 ms. The link was the cause: the game
  sends motor values all the time beside its haptics, each one a control report, up
  to ~18 a second, and while haptics stream the writer clears the motors from them,
  so they were copies of one another in the room the haptics need (46.875 of the
  link's ~65 reports a second), and the haptics got about 40. While haptics stream a
  copy is no longer written, and the queue keeps 64 ms at most, losing its oldest
  frames past that. Played again with a DualSense Edge: the queue held 29 ms on
  average and 34 at most, 94 haptics reports went out every 2 s, nothing was
  dropped, and the haptics came with the action.
- MacGameFix's thirty-second tries: the haptics test and every trigger effect,
  with the bytes the modules write, felt over Bluetooth; no macOS permission asked.
- `rumble=haptics`, a DualSense Edge over Bluetooth with Game Mode, NotProton (2026-10-20). Onimusha:
  Way of the Sword rumbles through XInput and sets the motors back to 0 between hits: the stream ran in
  bursts, 16 to 64 reports in a 2 s window, with nothing queued and nothing dropped, and it felt right.
  In Mortal Kombat 1 the stream ran without a break for 90 s, the tone the whole fight. That was ours: the game
  (SDL 2) ends a rumble with a report that has no rumble bit, which puts a pad on a cable back to audio
  haptics, and the Bluetooth writer kept the last motor values. Since 0006 such a report ends the rumble over
  Bluetooth too: played again with a standard DualSense over Bluetooth, 15 rumbles in 38 s, each about 250 ms
  (one a hit), the motors on 9 % of the time, and it felt right. With a DualSense Edge over Bluetooth, which
  SDL 2 asks for the old emulation at half strength (0x3f to 0x7f), the improved one at twice that: 34 rumbles
  in 73 s, none longer than 239 ms, the motors on 8 % of the time, and it felt right too. On a cable, the same Edge: the game wrote
  0x19 to 0x7f, the old way, and each rumble went out the improved way at twice that; 17 rumbles in 74 s, 237 ms
  each at the median and 745 at most, the motors on 6 % of the time, each one ended by SDL's stop. With a standard DualSense (firmware 0x0630) the same game asks for the
  improved emulation at full strength (byte 39 0x04, up to 0xff).
  Onimusha with `rumble=haptics` off, the same Edge over Bluetooth: XInput's rumble, asked for the old way,
  gets the improved one at the strength the game wrote (the same motor values as with the actuators on): 82
  rumbles in 218 s, 154 ms each at the median and 857 at most, the motors on 7 % of the time, no haptics
  stream and nothing dropped.

Not played yet: the FEX (arm64) side, `xinput=pad` with God of War Ragnarök and the tries on a cable.

## Modules

CrossOver 27 runs a bottle either on the Intel side, under Rosetta (x86_64), or
on the FEX side, where Wine runs natively on arm64 and FEX translates only the
game's code. Each side has its own copy of these modules, so both are built.
CrossOver 26.3 has only the Intel side. 41069's modules do not carry `ntdll.so`
yet. The FEX side's `ntdll.so` (41073) is built from a tree of its own with the
patches `NTDLL_ARM64` names in the series' `build.conf`, `0021` and `0022`: the
others change what Rosetta shows a game or route a process to D3DMetal, which the
FEX side does not have. On 41073's Intel side the `ntdll.so` and `ntdll.dll` are the
retained FH6 pair instead (see "Forza preview baseline" below): `built-for.json` names it
in `ntdll_baseline`, and `build.sh` keeps it as it is and does not build that side's
`ntdll.so` from the series. 41303 has no retained pair: its Intel `ntdll.so` and
`ntdll.dll` are built from the series, whose `0023` is the 41073 pair's dispatcher
ported (`NTDLL_DLL=yes` in `build.conf` makes `build.sh` ship `ntdll.dll` too).

`0023` is the difference between the 41073 pair's source (`Wine-11.17-FH6-corresponding-source`)
and 11.17 with `0001`-`0021`: FH6's opt-in exception dispatcher, gated on
`forzahorizon6.exe`'s headers and `WINE_SOFTWARE_EXCEPTION_CHAIN`, its counters, and
NotProton's Steam client bridge (`notproton_bridge_observer.h`, from NotProton's
`ntdll-patch/detour.c`, reading `WINE_MODREF` by field rather than by offset). On
11.21 every hunk applied but one, a mark before `send_debug_event`, which lost an
argument. The `ntdll.so` exports what CodeWeavers' does; the `ntdll.dll` adds the
dispatcher's nine `__wine_` diagnostic exports and lacks none.

`0024` is the register bridge's next step, from the experiment that carried the
dispatcher (its 11.21 forward port, `preview-41303-mul-20261111`): with the ALU path on,
the bridge also evaluates LEA, INC, byte XOR and TEST (`register_extra.inc`) and
register MUL (`register_mul.inc`), and stages MUL's second result beside the first, so
that neither is written before the jump and target checks pass. It touches only the PE
half: `ntdll.so` is the one built with `0023`, unchanged. The `ntdll.dll` built here
disassembles the same as the experiment's and differs only in the source paths its
strings carry. The experiment's probe (`exception_chain_probe.c`) and its refusal
validator are test tools, not part of the DLL, and stay with it.

`0025` moves the dispatcher's switches into the DLL. For the build-guarded
`forzahorizon6.exe` (its name, machine, timestamp, image size and checksum, as before)
the chain is on unless `WINE_SOFTWARE_EXCEPTION_CHAIN` is set to something other than
`1`, and the ALU bridge is on wherever the chain is (`mode == 2` joins the probe's
modes); `WINE_SOFTWARE_EXCEPTION_CHAIN=0` still turns both off, and
`WINE_SOFTWARE_ALU_BRIDGE=0` the bridge alone. The
bridge resume was already off and the counters already on by default. So FH6 needs no
chain variables in its launch options on 41303; only the priority plugin's
`NOTPROTON_ROSETTA_TRAP_BOOST=1` stays, as NotProton loads a plugin only when its
variable is set. With the variables FH6 had (`CHAIN=1 ALU_BRIDGE=1 BRIDGE_RESUME=0`), the
DLL behaves as before. Built in the same tree, the DLL before `0025` strips to
`6664770a`, the one shipped; the one with it differs in that one function's code
only. PE half only; `ntdll.so` is unchanged.

### Wine 11.21 (41303)

`wine-11.21` is `wine-11.17` ported, one commit per patch, every patch applying
with no fuzz. Wine 11.21 changed three things the series touches, all in
`winebus.sys`:

- A device's container ID comes from a hash of its parent (`desc.parent`, in
  `get_container_id`); `device_extension.container_id` and
  `make_unique_container_id` are gone. `0001` keeps the USB location's container,
  which winecoreaudio gives the same device's audio endpoints, inside
  `get_container_id`.
- `struct device_desc` has no `uid`. The IOHID bus keeps the location ID in
  `desc.index`, the value `uid` held, and the series' five uses of `desc.uid`
  read `desc.index`.
- `bus_iohid.c` includes `<IOKit/usb/IOUSBLib.h>`; `0004`'s includes follow it.

The port missed two more, both of which took the haptics away from a Bluetooth pad
shown as wired (`0004`), and `0030` puts them back as Wine 11.17 had them:

- `bus_iohid.c` asks every USB device for its USB interface (`get_usb_device_info`)
  and sets the bus type to unknown when there is none. The pad has none, so it was
  `WINEBUS\VID_054C&PID_0CE6` where Wine 11.17 had `USB\VID_054C&PID_0CE6`. `0030`
  does not ask it.
- `winebus.sys` answers `BusQueryContainerID` only for a device with several
  interfaces. A DualSense on a cable has three; the Bluetooth pad has one, so the
  PnP manager made up a container for it while its haptics output kept the
  location's (`0001`). `0030` answers for a device with a USB location as well.

Found on 2026-11-17 with FC27, which pairs the pad with its haptics output by
container: in the prefix's registry the pad had `{ca7cef8a-e1b9-11f1-...}` and its
output `{32C48EF2-27F2-...}`, and in the launches over Bluetooth logged since 2026-11-13
the game never opened that output, while on a cable (both `{00100000-27F2-...}`) it had.
A bottle last run on Wine 11.17 has the same pad as `USB\VID_054C&PID_0DF2` with
`{32C48EF2-27F2-...}`. With `0030` in the runner the game opened the Bluetooth
haptics output and the pad vibrated (DualSense Edge shown as a DualSense, XInput
off, one session). The game ended twice at start-up that night, once before `0030`
had any effect, with the same dump as an earlier launch on the published modules
(a jump to one of its own functions' address plus `0x40000000`); what causes it was
not established. Not played: another title, a standard DualSense over Bluetooth,
the FEX side.

CodeWeavers' 41303 `winebus.so` links `libinotify` (only `bus_udev.c`, which
watches Linux's `/dev/input`, uses it; it imports none of its symbols) and has one
more rpath. Ours is built without it, as for 41073. Every other module matches
CodeWeavers' in exports, linked libraries, rpaths and minimum macOS.

Measured on 2026-11-11 in a copy of CrossOver Preview 27.0.0.41303, with the probes
of "The threadpool's timer thread" and "The FEX side's async I/O status":
CodeWeavers' `ntdll.so` signals a relative timer of `rel_now - MAXLONGLONG` or
`-MAXLONGLONG` within 100 ms on both sides, and its FEX one dies at offset 14; with
these, neither timer is signalled, and offsets 0, 2, 13, 14 and 15 pass.

### Wine 11.0 (26.3)

Dropped on 2026-12-08 (the user: MacGameFix keeps up CrossOver Preview alone; see "Which CrossOver
builds are maintained"): the `wine-11.0` series and the 26.3 modules left the repository, and git
keeps both (the last commit with them is the parent of the one that took them out). What follows is
the record of what was built and measured for 26.3.

`wine-11.0` had the haptics on a cable only (`0001`-`0003`). On 2026-11-18 it got the rest of
the controller series, `0004`-`0016`, which are `wine-11.17`'s made again against Wine 11.0 so
that each applies with no offset or fuzz. `bus_iohid.c`, where most of the series lives,
differs from 11.17's in three lines; the patches' other files differ more (`xinput1_3/main.c`
in 311 lines, `winecoreaudio.drv/coreaudio.c` in 330, `setupapi/devinst.c` in 1965,
`hidclass.sys/pnp.c` in 58), and what the series changes in them sits in code the two share:

- `0010` is the one patch written again. 11.17's hunk goes into
  `SetupDiGetDeviceInterfaceDetailA` here (`patch` reports success, with fuzz 2), where the
  names it uses do not exist; in Wine 11.0 `SetupDiGetDeviceRegistryPropertyA` reads the
  registry itself, and the hunk goes in front of that.
- `0008` applied with fuzz in three hunks and landed where it belongs; it was made again as
  the others were.
- `coreaudio.c` makes the same CoreAudio calls as 11.17's, all of which `dualsense_bt.h`
  takes over (`0005`).
- `0030` is not needed: Wine 11.0 has no `get_usb_device_info`, and answers
  `BusQueryContainerID` for every device.

The modules go from four files to fourteen: `winebus.so`, `hidclass.sys`, `setupapi.dll`,
`xaudio2_9.dll` and the six `xinput` DLLs are replaced in a CrossOver 26.3 for the first time.
`ntdll.so` and `winebus.sys` are the files that were there, since nothing they are built from
changed. Each module exports what CodeWeavers' does. Their imports differ by toolchain, as
before: ours call `strcpy`, `wcslen` and `__chkstk` where CodeWeavers' call `memcmp`, and
`setupapi.dll` (cabinet, comdlg32, ole32, shell32, user32, wintrust) and `mmdevapi.dll`
(winmm) name their delay-loaded DLLs in the PE's delay-import table, which CodeWeavers' 26.3
files do not have. CodeWeavers' `winebus.so` lists `libinotify.0.dylib` and a third rpath
here too, and imports no symbol ours does not.

Run on 2026-11-18 with `tests/pad-probe/run.sh` in two copies of the 26.3 NotProton runner,
an Edge connected on Bluetooth, the options at their defaults. With the four modules the
runner had: the pad is `hid#vid_054c&pid_0df2` with a container Wine made up, the ANSI read
of its container gives no WCHAR string, the four XInput slots are empty and none of the
eight audio endpoints has a container. With these fourteen: the pad is
`hid#vid_054c&pid_0df2&col01` with `{32C48EF2-27F2-4948-9654-152804AF6378}`, its location's,
from both functions; XInput slot 0 is connected; and a ninth endpoint, "DualSense Edge
Wireless Controller", has that container. Both prefixes were created by the run, and Wine
wrote the same errors in both.

The same day the app's installer put them into CrossOver 26.3 (the app, signed again ad hoc)
and into its NotProton runner, CodeWeavers' fourteen files kept in the backup, and the probe
printed the same on the runner itself.

No game is played on 26.3 with them yet, the haptics on a cable included.

#### The rest of the engine (2026-11-26)

From 2026-11-26 the CrossOver 26.3 app gets the whole engine as Wine modules, every one built
from 26.3's own sources, as the latest Preview's app gets 41303's (that app is maintained the
same way again since 2026-11-28); NotProton's runners get a game's fixes in memory, from
NotProton's rows, and keep CodeWeavers' files (see "Which CrossOver builds are maintained"). So `wine-11.0` now carries every `wine-11.21` patch whose defect is in Wine 11.0,
with the same numbers and names, and `build.conf` says `PROTECTION_MODULES=yes` and
`WINDOW_MODULES=yes`: the modules go from fourteen files to twenty, `win32u.so`,
`kernelbase.dll`, `kernel32.dll`, `user32.dll`, `dwrite.dll` and `directmanipulation.dll` with
`ntdll.so`. There is no `ntdll.dll`: no patch in the series changes ntdll's PE half.

Each patch was tried on 11.0 with `0001`-`0020` applied, then the series as a whole on the
pristine sources, every patch with no offset or fuzz:

| Patch | On Wine 11.0 |
|---|---|
| `0021` timer | Ported; the patch is 11.21's, its comment rewritten. 11.0's threadpool waits on a condition variable and never arms the timer that spins (see "The threadpool's timer thread"), but wineserver's `timeout_to_abstime` (`server/file.h`) overflows the same way for a program that sets one |
| `0026`, `0027` dual-stack options | Ported as they are: `socket.c` is the same there |
| `0028`, `0029` direct system calls under a suspend | Written again: 11.0's handlers take no `thread_data` (`init_handler` returns the context, `get_syscall_frame()`, `amd64_thread_data()` and `is_inside_syscall( sp )` take none), and its `amd64_thread_data` ends at `mxcsr` (`0x33c`), so the two new fields go at `0x340` and `0x342`. 11.0's `sigsys_handler` sends whatever context it gets into the dispatcher, as 11.21's did, and its `segv_handler`, `trap_handler` and `fpe_handler` take a signal on top of `SIGUSR1`'s frame for the exception's place: the defect is the same |
| `0032`-`0037` | Ported as they are |
| `0039`-`0041` | Ported as they are; 11.0's `kernelbase.spec` has the same commented `FindPackagesByPackageFamily` stub |
| `0043` USER lock | The `dce.c` and `sysparams.c` hunks as they are; the declaration goes beside `user_check_not_lock` in `win32u_private.h`, where 11.0 has it. `apply_window_pos`, `update_surface_region` and `window_surface_set_shape` take the same path there |
| `0022` FEX async status | Left out: 26.3 has no FEX side, and the patch is for aarch64 alone |
| `0023`-`0025`, `0031` FH6's exception dispatcher | Left out: 13 of `0023`'s 15 hunks in `signal_x86_64.c` fail (11.0's file differs from 11.21's in about 1,100 lines), Forza Horizon 6's fix installs only its sign-in part in a CrossOver bottle, and on 41303 the chain comes from the game's own D3D12 proxy now, not from `ntdll.dll`. `0031` only moves `0023`'s stores out of the image |
| `0030` Bluetooth pad as USB | Not needed (above) |
| `0038` low allocations | Left out: Wine 11.0 reserves `0x10000`-`0x68000000` and asks macOS after that (`virtual.c`), which gives low addresses, and F1 25 ran on 26.3 |

`win32u.so` is built as CodeWeavers build 26.3's: with FreeType and MoltenVK, opening FreeType as
`libfreetype.dylib` (`FREETYPE_SONAME` in `build.conf`; their file's strings name it so, a link to
`lib64/libfreetype.6.dylib`). 26.3 keeps its libraries in `CrossOver/lib64`, which `build.sh` now
takes for `CROSSOVER_LIB`, and its source archive was extracted without FreeType's headers here,
so they came from `crossover-sources-26.3.0.tar.gz` (FreeType 2.13.3) through `FREETYPE_INCLUDE`.
The fourteen controls' files are the ones that were there, since nothing they are built from
changed; `ntdll.so` and the six new ones are new. Each exports what CodeWeavers' does, plus
`FindPackagesByPackageFamily` in `kernelbase.dll` and `kernel32.dll` (`0041`) and
`GetPointerDevice` in `user32.dll` (`0035`); `ntdll.so` and `win32u.so` link the same libraries,
with the same rpaths and minimum macOS, as CodeWeavers'.

Run on 2026-11-26 in two copies of the CrossOver folder of NotProton's 26.3 runner, one with
CodeWeavers' `ntdll.so` and files, one with these seven files:

| Probe | CodeWeavers' | These |
|---|---|---|
| `tests/direct-syscall-suspend/run.sh`, msync on and off | fails within 10 s: the three raising threads ended by Wine (`nested exception on signal stack`), direct calls that never wake | 20 s each way: 102,284 and 107,128 looks, 144,164 and 127,759 pairs of direct calls, every exception seen once, nothing lost |
| `tests/dualstack-udp/run.sh` | 12 of 26 checks fail | 1 fails: `SIO_UDP_NETRESET`, which Wine 11.0's `ws2_32` does not have (11.21's does) and no patch here adds |
| `tests/tcp-noopt/run.sh` | - | all four rows as on 41303: options and 4024 without, none and 536 with |
| `FindPackagesByPackageFamily`, `GetPointerDevice`, `GetMappedFileNameW` (a probe not kept in the repository) | none in `kernel32.dll` and `user32.dll`; `\??\C:\windows\...` | count 0 and `ERROR_SUCCESS`; `ERROR_INVALID_PARAMETER`; `\Device\HarddiskVolume1\windows\...` |

**What Wine 11.0 does not have stays so.** Where a game's fix needs something Wine 11.0 does not
implement, nothing is written for it here: that game is offered CrossOver Preview with NotProton
instead, where it was played. So far that is Forza Horizon 6: its exception chain (`0023`-`0025`)
and its online game socket, whose `SIO_UDP_NETRESET` 11.0's `ws2_32` refuses, are for NotProton's
41303 runner (its fix already installs only the Xbox sign-in part in a CrossOver bottle), and a
game on the FEX side (`0022`) is NotProton's FEX runner's too.

The prefixes those probes made started on the new `win32u.so`, `user32.dll`, `kernelbase.dll`
and `kernel32.dll`. Nothing else was run: no game is played on 26.3 with these, and `0021`,
`0032`/`0036`, `0033`, `0039`, `0040` and `0043` were not probed on 11.0.

| CrossOver | Sources | Wine | Intel (x86_64) | FEX (arm64) |
|---|---|---|---|---|
| Preview 27.0.0.41069 (20261006) | `crossover-sources-20261006.tar.gz` | 11.17 | played; see "Measured". Dropped 2026-12-08 | built, not played. Dropped 2026-12-08 |
| Preview 27.0.0.41073 (20261015) | `crossover-sources-20261015.tar.gz` | 11.17 | played; see "Measured". Kept for NotProton's runner alone from 2026-12-08 | built, not played |
| Preview 27.0.0.41303 (20261111) | `crossover-sources-20261111.tar.gz` | 11.21 | built from `wine-11.21`; `0021` checked with the probe, not played. From 2026-12-08 only the controls ship, and five files of Rosetta's part as NotProton fixes' payload | built; `0021` and `0022` checked with the probes, not played. From 2026-12-08 only the controls ship |
| 26.3.0.39832 | `crossover-sources-26.3.0.tar.gz` | 11.0 | `0001`-`0016` (the controllers; `0004`-`0016` built on 2026-11-18) and, from 2026-11-26, the rest of the engine (`0017`-`0043` but `0022`-`0025`, `0030`, `0031` and `0038`), built, checked with the probes, not played; see "Wine 11.0 (26.3)". Dropped 2026-12-08 | no FEX side |

`modules/<id>/` holds the files laid out as in `lib/wine` (`x86_64-windows`,
`x86_64-unix`, `aarch64-windows`, `aarch64-unix`), plus `built-for.json` with the
Wine version, the patch series and each file's SHA-256. The two Previews' Wine
trees differ only in `ntdll/loader.c`. On the FEX side the PE files are ARM64X
(arm64 and arm64ec in one file), as CrossOver ships them. Built unpatched, the
20261006 modules match CodeWeavers' on both sides in exports, imports, linked
libraries, rpaths and minimum macOS.

The DirectX 12 games that use the haptics need D3DMetal, which the FEX side does
not have, so the FEX modules cannot be played with them. There is no i386 PE
half for 32-bit games yet.

## Building them

We ship the built modules. Building them yourself is up to you; this is how we
do it.

1. **Get the CrossOver sources for your CrossOver build** from CodeWeavers:
   - stable: <https://www.codeweavers.com/crossover/source>;
   - Preview: <https://www.codeweavers.com/preview/download>, which needs a
     CodeWeavers account.

   Extract only the Wine tree: `tar -xzf crossover-sources-<id>.tar.gz sources/wine`.
2. **Install the tools:**
   - Xcode or its command line tools, for Apple's clang, which builds the unix
     half;
   - [llvm-mingw](https://github.com/mstorsjo/llvm-mingw), for the PE halves. Set
     `LLVM_MINGW` to the folder that holds its `bin/`;
   - Homebrew's `bison`, and `sdl2` for its headers: CodeWeavers build
     `winebus.so` with SDL, which it opens when it runs, and so does `build.sh`.
3. **Build:**

   ```sh
   ./build.sh <build id> <path to sources/wine> <patch series> [x86_64|arm64]
   ./build.sh 27.0.0.41303 ~/sources-cx-20261111/sources/wine wine-11.21
   ./build.sh 27.0.0.41303 ~/sources-cx-20261111/sources/wine wine-11.21 arm64
   ```

   `x86_64` (the default) builds the Intel side and `arm64` the FEX side. A series
   without a FEX side refuses `arm64`.

   Use `wine-11.21` for Wine 11.21 (CrossOver 27 Preview 20261111) and `wine-11.17` for
   Wine 11.17 (Preview 20261015, kept for its NotProton runner and not built for any more). The
   `wine-11.0` series for CrossOver 26.3 was dropped on 2026-12-08, with the 26.3 modules; git
   keeps it. A rebuild gives different bytes even with no source change, so
   compare builds by what they import and export, not by hash. `build.conf` in each series sets the
   minimum macOS version and the second rpath that CodeWeavers' own
   `winecoreaudio.so` has.

   The unix halves are signed with `MACGAMEFIX_CODESIGN_IDENTITY` when it is set
   (a Developer ID with a secure timestamp, which notarising the app asks of
   every Mach-O in it, and the hardened runtime, which it asks of executables
   and MacGameFix puts on every Mach-O so that all are signed one way), and ad
   hoc otherwise, and `build.sh` says which. Modules built ad hoc are signed with
   `tools/sign-payload.sh` before they are committed; it keeps their code and
   identifier and writes the new hashes into `built-for.json`.
   `tests/build-signing/run.sh` runs `build.sh` itself on a fake tree, its tools
   stubbed, both ways.

   `PATCHES=none ./build.sh …` builds the same modules unpatched, into `.build/`,
   to compare them with CodeWeavers' own. For 20261006 they match in exports,
   imports and linked libraries.

   `VARIANT=audio-rate ./build.sh …` builds one file alone and leaves `modules/<id>` as
   it is: the `winecoreaudio.so` of NotProton's Audio at any output rate row, with the
   patches `AUDIO_RATE` names in `build.conf` (wine-11.23: `0045`) on the pristine
   sources, from a tree of its own (`.build/tree-<id>-audio-rate`, its patches' SHA-256 in
   `.series`, made again with its build directories when they change). It is signed as the
   modules are and goes to `fixes/mgf-winecoreaudio-<build number>-<x86_64|aarch64>.so`,
   where the plugins catalog takes it from:

   ```sh
   VARIANT=audio-rate ./build.sh 27.0.0.41428 ~/sources-cx-20261211/sources/wine wine-11.23
   VARIANT=audio-rate ./build.sh 27.0.0.41428 ~/sources-cx-20261211/sources/wine wine-11.23 arm64
   ```

   A new build of it changes its hashes, so the row's plugin needs a new version
   (`tools/plugin-versions.py`).

   The patched copy of the sources in `.build/` carries the series it was made
   from: `.series`, the SHA-256 of its patches in the order they are applied.
   When its `.series` is missing or differs from the series as it is now (a patch
   added, removed or changed, a copy never finished, or a copy made before this
   check, as every older `.build/` has), `build.sh` says so, makes the copy again
   and builds both sides of that build from scratch. The other side's modules in
   `modules/<id>/` came from the old copy too: it removes them and says which
   side to build again, so the `built-for.json` it writes lists no file of the
   old series. Run with the script itself on a small fake tree, its tools stubbed,
   not yet on a Wine build.

## Which CrossOver builds are maintained

One is: the latest CrossOver Preview (20261223, build 27.0.0.41531 on Wine 12.0-rc2, the `wine-12.0`
series, since 2026-12-24). New patches are built for
it, and what is played is played on it (the user, 2026-12-08: "the future is NotProton, for
simplicity and maintenance"; of CrossOver, MacGameFix keeps up only the fixes that go beside a game
and these controls, and the controls only for CrossOver Preview 27).

The stable CrossOver is not maintained any more: on 2026-12-08 the 26.3 modules and the `wine-11.0`
series left the catalog and the repository (git keeps them), and so did Preview 20261006
(27.0.0.41069). Where a CrossOver 26.3 app is the only one installed, the CrossOver tab says plainly
that MacGameFix no longer keeps it up and to install CrossOver Preview to keep using MacGameFix with
CrossOver (to update it, for an older Preview's app; to play with the CrossOver Preview app that is
kept up, where one is installed beside it); the agent says the same once, for an app the controls
were kept in, and adds that Take Out puts CrossOver's own back only where something of ours is still
there (with nothing left, it says so and stops counting the controls as kept in that app). Nothing is
taken out of a CrossOver app unasked: what an earlier install put there stays as it is,
`engine-modules.sh --status` names it (`left`), and the CrossOver tab's Take Out (which asks first,
saying what the DualSense loses) or `--restore` puts CrossOver's own files back from the backup.
NotProton's runner for 26.3 is a separate question, left as it was: the modules go into no runner of
26.3 (`LEAVE`), and the controls are not made for that tool (`fixes/controls-checked.json` leaves 26
out). Though the catalog has no build for 26.3, `LEAVE` still covers that runner: what an earlier
install put there reads `leaving`, and the next install (the agent's, or Take Out on its row) puts
CodeWeavers' files back, as it did before 2026-12-08.

How the latest Preview gets them differs by where a game runs. The CrossOver Preview app gets the
controllers' modules, copied over CodeWeavers' files in place with CodeWeavers' own kept in the
backup folder; Rosetta's improvement no longer goes into it (the user, 2026-12-06), and from
2026-12-08 the catalog does not ship it: `app/bundle-engine.py` ships of that build the controls and
only the five files of Rosetta's part a NotProton fix takes from the catalog, named under
`"fixFiles"` in `support.json` (Forza Horizon 6's fix knows the runner's ntdll pair by
`x86_64-unix/ntdll.so` and `x86_64-windows/ntdll.dll`, Red Dead Redemption 2's takes `win32u.so`,
F1 25's `dwrite.dll` and `directmanipulation.dll`), and `engine-modules.sh` never puts those into an
app. NotProton's runners get a game's fix in memory, from NotProton's rows (`fixes/engine/mgf-engine.c`
and the game's own rows), and keep CodeWeavers' files (`LEAVE` in `engine-modules.sh`), the
controls' included: on 41303, both sides, a game gets them from NotProton's DualSense controllers row.

An older Preview's modules can be **kept for its NotProton runner**: they stay in the catalog as
they were last built, NotProton's runner of that build still gets them, and no CrossOver app of it
does. Nothing new is built or checked for them. Kept that way: Preview 20261015 (27.0.0.41073,
since 2026-11-18, on the `wine-11.17` series), because Forza Horizon 6's fix still puts its ntdll
pair into NotProton's runner of that build (`fixes/fh6-runtime.sh`) and NotProton still offers its
tools (`SupportedRunner.swift`). Its app has been refused since 2026-12-08, and the CrossOver tab
says to update CrossOver Preview. Kept the same way: Preview 20261111 (27.0.0.41303, since
2026-12-12) and Preview 20261211 (27.0.0.41428, since 2026-12-24), whose NotProton runners the
games' tools still point at when 41531 comes.

`support.json` here holds it: `"kept"` names each build kept for its runner, with the day it stopped
being maintained, and `"fixFiles"` the files of the maintained build that ship for a fix.
`app/bundle-engine.py` writes `"support"` (`maintained` or `kept`) and `"appSupport"` (`maintained`,
or `none` for a kept build) for every build into the catalog's `engine-modules.json`, and refuses a
second maintained build or a maintained one that is not a Preview, so a new Preview's modules cannot
be bundled before the one before it is named there, and a stable CrossOver's cannot come back by
being built. From it the app says "No longer maintained" under a kept runner in the CrossOver tab,
in `--engine-report` (`| kept`) and in the reports it writes, and "No longer kept up" under an app it
keeps nothing up in (`| not kept up`); `tools/export-engine-docs.py` puts the same list into
`docs/engine/engine.json` (`crossover`) for the site.

## A new CrossOver build

Every CrossOver Preview build needs its own modules:

1. Get its sources and read `sources/wine/VERSION`.
2. Pick the series for that Wine. If the patches no longer apply, make a new
   series next to the others, as `wine-11.0` was made for CrossOver 26.3.
3. Build both sides, if the build has a FEX side.
4. Run `tests/pad-probe/run.sh` on a copy of the build with the new modules in it and a
   pad connected: it prints what a game would find (the pad's container, the XInput slots,
   the pad's audio endpoint).
5. Play one haptics game on a cable with the new modules, then add the build to
   the table above.
6. For a new Preview, name the Preview before it under `"kept"` in `support.json`
   ("Which CrossOver builds are maintained") if a fix still needs its modules in NotProton's
   runner of it, or take its modules out. A stable CrossOver gets no modules (the user,
   2026-12-08): `app/bundle-engine.py` refuses one that is not named as kept.

## Installing them

The app's **CrossOver** tab (its Improvements; the Improvements tab until 2026-12-08) says at the top
which CrossOver it keeps up ("Kept up for the latest CrossOver Preview (20261111)", named by its date
as the rows name Preview apps), lists every CrossOver app (in `/Applications` and `~/Applications`),
every NotProton runner the modules still go into, and every runner with files of ours an earlier
install left ("No longer put here", with Take Out), by its release, says what is in each, and
installs or removes the DualSense controllers (every module but `ntdll.so`) with a switch. Copy
protection under Rosetta is no longer offered (the user, 2026-12-06). A CrossOver app MacGameFix no
longer keeps up (the stable CrossOver, an older Preview) is listed greyed, "No longer kept up", with
an orange note above the list that says what to do instead and, where an earlier install left files
of ours, Take Out on its row.
It runs `engine-modules.sh` with `--part=controls` (or `--part=rosetta`), which the catalog
carries with the modules (flat, as `engine-<build>-<dir>-<file>`, with
`engine-modules.json`). They travel in their own signed catalog (`modules.zip`,
`modules.json`, `modules.json.sig` in a release), apart from the game fixes', so
modules for a new CrossOver build come without a new app and without touching
the fixes. The same tab decides, on its own, whether they are installed
automatically, asked about first, or not looked for; on automatic the agent keeps
them in the CrossOver installs that are on ([docs/app.md](../docs/app.md) says how).

`engine-modules.sh`:

- installs a build's modules only into a CrossOver of that exact build
  (`CFBundleVersion`, or the runner folder's name) running that Wine;
- installs both sides where the CrossOver has the side and the build carries it,
  `winebus.so` too where the build has it;
- keeps CrossOver's own files under `~/Library/Application Support/MacGameFix/engine-backup/`,
  and takes them again if an update has put new ones in; a file CrossOver does not
  have is noted, and removing the modules takes ours out again;
- refuses while a game or program of that CrossOver runs.

What else each kind of CrossOver needs:

- **NotProton runner:** nothing else. The PE files carry no macOS signature,
  and `winebus.so`, `winecoreaudio.so` and `ntdll.so` carry MacGameFix's Developer ID
  (`tools/sign-payload.sh`). The eight Wine loaders of the CrossOver apps and
  runners on the test Mac (2026-10-22, both sides) all have
  `com.apple.security.cs.disable-library-validation`, so they may load a library
  of another team, ad hoc or Developer ID alike. A test library signed as the
  modules are loaded into a host signed that way, on both sides, and a host with
  the hardened runtime and without that entitlement refused it. In a game, the
  Developer ID modules have not been played yet.
- **CrossOver app:** macOS asks to allow MacGameFix under App Management.
  Changing files inside the app breaks CodeWeavers' signature, so the app is
  signed again ad hoc (`codesign --force --deep --sign -`) and its quarantine attribute
  cleared. That was done to CrossOver 26.3 and CrossOver Preview 41303 from 2026-11-18 on
  ("Wine 11.0 (26.3)"): both are signed ad hoc since, with no Team ID, and `codesign --verify
  --strict` passes, but the signature is no longer CodeWeavers' Developer ID, and `--restore`
  signs the app ad hoc again too: only CrossOver installed again from CodeWeavers' download
  brings CodeWeavers' signature back. That signature does not reach the modules under
  `lib/wine`: on a fake app (2026-10-22) `codesign --force --deep --sign -` left
  their sha256 and their Developer ID as they were, so the status check still
  finds them. A CrossOver update puts its own files back.
- **NotProton:** "Update" or "Reinstall" may put the runner's own files back. On 41303's and
  26.3's runners only the controls' modules go in; an `ntdll.so` or another module of Rosetta's
  improvement that earlier modules put there goes back to CodeWeavers' with the next install.
  NotProton builds that carry PR #203 replace `mmdevapi.dll` with its wrapper.

`tools/runner-swap.sh` is the developer tool the first tests used. It keeps its
backups under `.build/runner-backup/`, separate from the app's.

## Licence

Wine is LGPL-2.1-or-later, and so are these modules. Their source is
CodeWeavers' `crossover-sources-<id>.tar.gz` for the build they target, plus the
patches in `patches/`. `build.sh` is the whole recipe.

### Forza preview baseline (2026-11-11)

Preview 41073's existing **Copy protection under Rosetta** improvement now includes
both `x86_64-unix/ntdll.so` and `x86_64-windows/ntdll.dll`, with timer patch 0021 and
the opt-in, build-guarded FH6 dispatcher. Other runner builds are unchanged.
See the [retained source overlay](sources/fh6-20261111/README.md) and
[prerelease validation and limits](../docs/releases/1.6.1-pre.1.md).
Do not replace this pair with a controller-only rebuild's ntdll. Use the dedicated
source archive/build script for subsequent ntdll work and validate it separately.
