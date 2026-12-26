# WARNING: AT YOUR OWN RISK

**MacGameFix takes no responsibility for failures in the game.**

This starts EA SPORTS FC 27 without EA AntiCheat, with FC 27 Live Editor inside it: a third-party mod tool that you download and provide, that changes the game while it runs. MacGameFix did not make Live Editor or its stand-in for EA AntiCheat's launcher, does not include or download them, and does not maintain them. If the game stops starting, crashes, behaves wrongly, or a save or a career is lost or damaged, or something happens to your EA account, that is not something MacGameFix can answer for or promises to fix. What EA's and Steam's terms say about running the game this way is yours to read.

**Offline only.** Do not use it in any online mode.

It is a fix being tested, played on one Mac. If that is not acceptable to you, do not install it. Removing it gives Steam's Play back as it was.

# Before you install

- Start EA SPORTS FC 27 once from Steam, so NotProton makes the game's prefix and the EA app installs in it. No game starts yet; stop it from Steam and go on.
- The game must be on NotProton's runner for CrossOver Preview 41531, 41428 or 41303, on Rosetta. The fix loads its libraries through NotProton's plugin host, which NotProton has from 1.3.0: update NotProton if yours is older; without the plugin host the install stops.
- Download **FC 27 Live Editor** from its author (xAranaktu), the version made for your version of the game, and unpack it. MacGameFix does not download it or look for it: the install **asks you for that folder**, the one that holds `Launcher.exe` and `FCLiveEditor.DLL`, and copies it.
- Steam has to be closed for the first install, since it writes the launch options when it quits: MacGameFix offers to quit it, and after the install **Before you play** has **Open Steam Again**.

# The first start

Press Play in Steam. The first time, a console window says that Live Editor's launcher opens for a moment and closes again: it has to write its settings once. When the window says so, press a key and **press Play again**.

A version of Live Editor that is out for its patrons first asks you to **sign in to Patreon** once: at the first Play with it, your browser opens for the sign-in and that start ends without the game. Finish signing in; the console window waits for it and then says so. Press Play again. Live Editor keeps the sign-in in the game's prefix, and a version that is public does not ask.

From then on Play does all of it: Live Editor's launcher opens, the EA app checks your licence, the game starts and the launcher closes itself. In the game, **F9** (fn + F9 on a Mac keyboard) shows and hides Live Editor's window.

Do not close Live Editor's launcher window yourself while the game is starting, and do not switch to another app until the game is at its "press any key" screen.

# What you get, and what you do not

The game runs offline and without EA AntiCheat: no Ultimate Team, no online seasons, nothing that needs EA's servers to trust the game. A message about online services is expected.

The game does not start here without Live Editor: EA AntiCheat's own launcher starts nothing on a Mac. With the row **Start through the mod tool** off, Play starts nothing.

While a session starts, Live Editor's launcher replaces one file in the game folder (`EAAntiCheat.GameServiceLauncher.exe`, keeping the game's own as `.backup`) and gives it back when it closes. If Steam ever says the game's files need repair after a session that was cut short, let it verify them, or remove the fix: Remove puts the file back.

# EA's newest squads

Each Play also asks EA's servers for the newest squads, the ones EA sends to the game online, in the background while the game starts. When there are new ones, they are added to your saved squads as **EA_Squads** and the date EA made them (for example `EA_Squads20261123000000`). To use them: **Customise > Squads > Load Squads**, and pick that file.

- Nothing is loaded for you, and nothing you saved is replaced: it only adds a file, and only when EA has a new one.
- It brings players, ratings, transfers and teams, not faces. A new face comes with a game update.
- Its notes for the last start are in `fc27-squads.log`, beside the other logs below.
- Removing the fix leaves the squad files it added in the game's settings: they are yours.

The squad unpacker comes from xAranaktu's [FIFASquadFileDownloader](https://github.com/xAranaktu/FIFASquadFileDownloader) (MIT).

# The rows in NotProton

The fix adds no row of its own. It uses three of MacGameFix's rows, in the group **MacGameFix** on the game's Compatibility page in NotProton, which every game with a MacGameFix fix shares, each with its own settings:

| Row | What it does |
|---|---|
| **Engine fixes** | Loads one MacGameFix library that, for FC 27, gives the game the Windows function its activation asks for and lets Live Editor's window work on a Mac. Off, the game says "There is a problem with your game's setup", or closes when Live Editor's window goes in. The install switches it on; leave it on. |
| **Start through the mod tool** | On: Play starts the game with Live Editor. Off: Play starts the game's own launcher, which starts nothing. The first install switches it on. |
| **Play opens** | **The game**; **The game, with exception notes for a report**, for one start when you report a game that closes; or **The mod tool's window**, Live Editor's launcher alone. |

FC 27 has no start without Live Editor: EA AntiCheat's own launcher starts nothing on a Mac. The row **Mod profile**, with its **Vanilla, without mods**, is F1 25's: FC 27's start does not read it.

Choose **The mod tool's window** to look at the launcher's settings before a session. Its own "Run Game" button starts nothing here; close the window, set the row back to **The game** and press Play.

# A new version of Live Editor

Updating it is by hand, as installing it was. When the game updates, Live Editor needs its matching version:

1. Download the new version from its author and unpack it.
2. Quit the game, and in MacGameFix's Games press **Install Again…** (or **Choose New Live Editor…**) on the game's row. It asks for the folder again: choose the new one. Cancel changes nothing, and the Live Editor in use stays.

The copy that was in use is kept once, as `LiveEditor.previous` beside the new one, in `~/Library/Application Support/MacGameFix/fc27-live-editor`: Lua scripts or anything else you kept inside the old folder are there.

Because it asks you for a folder, MacGameFix never installs this fix again by itself after a game update, as it does with other fixes: it is yours to do. It tells you when: after a game update the row reads **Needs a new Live Editor**, with **Live Editor's Page** beside **Choose New Live Editor…**; with the menu bar on, MacGameFix posts a notification once and its menu says **Needs you: EA SPORTS FC 27…**; and at Play the window that opens with the game says that the game updated after Live Editor was installed, and says it again when the game ends. Choosing the folder already in use again does not end it: only a new Live Editor does.

This starts with the first Live Editor folder you choose from MacGameFix's window from this version on: an install from before has no note of the game's version.

Until Live Editor has a version for a new game update, the game does not start with it. Steam's game properties let you choose when the game updates.

# If something goes wrong

The play script's notes for the last start are in `~/Library/Application Support/MacGameFix/fc27-live-editor/fc27-le-run.log`, the library's in `fc27-le-hooks.log` beside it, and Live Editor's own in `LiveEditor/Logs`.

| What you see | What to do |
|---|---|
| "There is a problem with your game's setup. Please reinstall your game." | The row **Engine fixes** is off: switch it on. If it is on, the row needs NotProton's plugin host, which NotProton has from 1.3.0: update NotProton, then install the fix again. |
| The launcher stays at "Injecting" with "Starting EA Javelin Anticheat…" for more than half a minute | Stop the game from Steam and press Play again. |
| The browser opens for a Patreon sign-in and no game starts | Expected at the first Play with a Live Editor version that is out for its patrons first. Sign in, wait for the console window to say it was saved, and press Play again. |
| The game closes right after the EA SPORTS logo | The row **Engine fixes** is off or lost its library, or Live Editor is not the version for this game. Install the fix again; check Live Editor's version. |
| Play starts nothing | The row **Start through the mod tool** is off. Switch it on in the game's Compatibility page. |
| The fix reads partial after a NotProton or prefix update | Install it again, with Steam closed. |
| No EA_Squads file in Load Squads | It appears after a Play once EA has squads newer than the files you have; `fc27-squads.log` says what EA has and whether it was added. |

For a report of a game that closes, set the row **Play opens** to **The game, with exception notes for a report** for one start, and send NotProton's Wine log for the game with the three logs above. Set it back to **The game** afterwards: the log grows fast.

# Removing it

Remove gives the launch options back as they were and takes the game out of MacGameFix's rows in NotProton. Your Live Editor folder stays in `~/Library/Application Support/MacGameFix/fc27-live-editor`, and its settings in the prefix (`C:\FC 27 Live Editor`).
