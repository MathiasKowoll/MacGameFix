# Keep the controller's Bluetooth link awake (design)

Status: built in this pull request, as a test build. An optional setting, off by default. Nothing changes for anyone who does
not turn it on.

## The problem

macOS puts a game controller's Bluetooth link into a power saving mode (sniff) a moment after
every transfer. `bluetoothd` asks for it again about 60 ms after the link wakes, and no setting
turns that off. In that mode the link carries about 5 KB/s each way, and that limit is behind
three problems we had measured for months without knowing the cause:

- Rumble over Bluetooth costs a game 3-5 fps: the game's writes queue behind the link.
- Haptics feel choppy: they need 6.7 KB/s, more than the link carries.
- The pad's input stops for about 73 ms every 3.03 s.

## The way around it

`bluetoothd` leaves one kind of device awake: a car stereo. It decides that a device is one by
its name before it looks at the device's Bluetooth class, and the name `Car Kit` always counts.
So the remembered name of the pad, in
`/Library/Bluetooth/Library/Preferences/com.apple.MobileBluetooth.devices.plist`, is changed to
`Car Kit`, and `bluetoothd` is restarted to read it.

The HID side does not change. Apps and games still see `DualSense Wireless Controller` or
`DualSense Edge Wireless Controller`, 054c:0ce6 or 054c:0df2. macOS lists no sound device for it.

The way was found by [TxCsOffc/dualsense-mac-bluetooth](https://github.com/TxCsOffc/dualsense-mac-bluetooth)
(MIT), whose `link.sh` does it for the regular DualSense.

## Measured on our Mac (2026-12-17)

DualSense Edge over Bluetooth, M4 Max, macOS 27.3, no game running, Steam closed:

| | Link in sniff (as macOS ships) | Link kept awake |
|---|---|---|
| Input reports a second | 60 | 575-646 |
| The 73 ms input gap every 3.03 s | there | gone |
| Output 0x31 (78 bytes) | 62.6/s, 4.8 KB/s | 605/s, 46 KB/s |
| Output 0x32 (142 bytes, the haptics size) | 30/s, 4.2 KB/s | 322/s, 45 KB/s |
| Output writes over 10 ms, in 5 s | 161 | 25 |

Then Marvel's Spider-Man 2 over Bluetooth with the link awake: rumble no longer costs frames
(played by the owner). `bluetoothd` used 0.2-3.7% of a core, as before.

## What the setting does

In the Improvements tab, next to "Fans at full speed" (the other helper MacGameFix installs), one
switch: **Keep the controller's Bluetooth link awake**, with one line under it:
"Less input delay, and rumble no longer costs frames. Asks for your password and restarts
Bluetooth for a few seconds."

It is there and not in Game Feel because it helps the pad everywhere: native games, Steam and
CrossOver too, and without the Wine controller modules, which Game Feel needs. Game Feel shows one
status line (the link awake or asleep) with a button that opens Improvements.

Turning it on:

1. Refuses while a game runs, as the installers do: restarting Bluetooth drops the pad.
2. Lists the paired DualSense and DualSense Edge pads. Each pad has its own switch.
3. Installs the helper, below, as root (macOS asks for the password).
4. The device list is protected, even from root, so the helper needs Full Disk Access, and on
   macOS 27 it gets it through MacGameFix (measured 2026-12-17, macOS 27.3):
   - The helper's program carries an Info.plist that names MacGameFix as its app
     (`SMAuthorizedClients`). macOS then counts the helper's file access as MacGameFix's, and the
     person gives **MacGameFix** Full Disk Access. MacGameFix opens that list.
   - What did not work: the helper as an app of its own. Full Disk Access's + sends it to
     Files & Folders, which asks for a folder; and a Files & Folders grant is the person's, so a
     root daemon gets nothing from it (`tccd`: forwardMessage error, Connection invalid).
   - The old link to the list (`com.apple.preference.security?Privacy_AllFiles`) opens Files &
     Folders on macOS 27; `com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles` opens
     Full Disk Access.
   - The helper reads and writes the file itself: `defaults` asks cfprefsd, which macOS refuses.
   - In the window (2026-12-17, the user asked for it to say clearly why and how): while the
     helper reports `no-access`, Improvements › Bluetooth controller shows "One more step: Full
     Disk Access for MacGameFix": why (the device list is protected even from an administrator,
     the helper changes only it and keeps a copy first, the access is MacGameFix's because macOS
     lists no helper of its own, and it can be taken away), five numbered steps, MacGameFix's icon
     to drag into the list, Show in Finder and Open Full Disk Access. The helper's status is read
     again every 5 s while it shows, so it goes away by itself once the helper, which looks every
     minute, has the access.
5. The helper saves a copy of the device list, renames the chosen pads and restarts Bluetooth.
6. The row shows the result: **Awake** or **Asleep** for each pad, read from System Information
   (`Minor Type: Car Stereo` or `Gamepad`), which needs no permission.

Turning it off gives every pad the helper renamed its own name back, restarts Bluetooth, and
removes the helper.

## Keeping it after a restart or an update

The name lives in the device list, so a restart of the Mac should keep it (to be confirmed).
A macOS update resets it (seen by the author on the 27.3 update), and pairing a pad again may
too.

The helper is a LaunchDaemon, like the fan helper (`app/fans/mgf-fans.c`). At start-up, and when
the device list changes, it checks the pads that were turned on. It never renames a pad that was
not turned on, and it never renames a real car stereo back.

`bluetoothd` writes the pad's own name back into the list every time the pad connects, while it
keeps the pad awake: it decides the type when it starts. So a name in the list is not a sleeping
pad. The first build took it for one and restarted Bluetooth three times in 21 s, each time
dropping the pad, until its hourly limit held it (measured 2026-12-17). Now the helper asks System
Information for the pads' type: an awake pad only gets `Car Kit` written again, for the next start
of `bluetoothd`, with no restart; only a pad macOS really keeps as a gamepad gets the restart.

## Still open

- **Renaming in System Settings does not do it** (measured 2026-12-17). Renaming the Edge to
  `Car Kit` in System Settings › Bluetooth sets an alias: System Information shows the new name,
  but the pad stays a gamepad, at 62-66 input reports a second with the 3 s gap, also after
  `bluetoothd` is restarted. So the root helper and Full Disk Access are needed.
- **Restart.** Whether a restart keeps the name.
- **Games under Wine at 600 a second.** Wine falls behind at that rate: its hidclass.sys hands
  the game one report at a time, so input lags more and more (Wine bug 59955, seen in Phantom
  Blade Zero). Game Feel's **Bluetooth input rate** gives the game 250 a second by default, as on
  a cable, with a button change at once; over 76 minutes hidclass stayed 0-1 report behind
  (measured 2026-12-17). Its experimental choice gives every report. Turning AWDL off
  (`sudo ifconfig awdl0 down`) does not help: the awake link kept the same rate and the same short
  gaps, and in a 39-minute game the queue still grew (35 reports, 278 ms) when the game took 9-11
  cores (measured 2026-12-18). The queue follows the game's CPU use, not the radio.
- **AirPods Max paging.** While macOS pages AirPods Max to reconnect them, the pad's input falls
  to about 26 a second for 5-20 s, until the page times out. Setting the AirPods to connect
  when last connected to this Mac avoids it.
- **The 73 ms gap every 3 s** while the link sleeps may be AWDL (AirDrop, Handoff) taking the
  shared radio to another Wi-Fi channel. Not measured with the link asleep.
- **Battery.** The pad probably drains faster with the link awake. Not measured.
- **Long sessions.** The link stayed up through one game session. Hours not measured yet.

## What the setting does not do

The pad's speaker and microphone over Bluetooth, which the same project also adds, need a
sound driver. They are not part of this.
