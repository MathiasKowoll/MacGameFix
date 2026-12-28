# MacGameFix

Fixes for Windows games on a Mac, and the small macOS app that installs, checks
and removes them. It works with [CrossOver](https://www.codeweavers.com/crossover)
through [NotProton](https://github.com/NotProtonNot/NotProton), the Steam Play
tool for macOS. NotProton is the recommended way to use MacGameFix: it sets
things up for each game, and some games work only through it.

> **We are away for the holidays.** Replies to issues, new fixes and releases will
> be back after the holidays. You can still open an issue, and we will read it then.

**[Download the latest release](https://github.com/MathiasKowoll/MacGameFix/releases/latest)**
· [Guide](https://macgamefix.app/docs) · [Report a problem](docs/reporting.md)

It needs a Mac with Apple silicon and macOS 14 or later. Releases are signed
and notarised, and the app updates itself.

## What it does

- **Fixes games.** It finds the supported games in your Steam libraries (macOS
  Steam, the Steam in each CrossOver bottle, any folder you add), says whether
  each one's fix is installed, and installs or removes it. Removing puts the
  game's own files back. Only the supported games are ever shown.
- **Keeps them fixed.** A menu bar agent puts a fix back after Steam updates or
  verifies a game. New fixes arrive in signed catalogs, without a new app.
- **NotProton plugins.** *Engine fixes* for games with copy protection under
  Rosetta, *DualSense controllers*, each game's compiled shaders kept whole,
  and rows for any game: the processors it sees, a frame rate cap, ray tracing
  off. Most game fixes can also be loaded as a plugin, with nothing put in the
  game's folder.
- **Fans at full speed.** For every game NotProton runs, recomps included, on a
  Mac with fans, once the helper is installed. A game can be left to macOS.
- **Game Feel.** A DualSense or DualSense Edge as on a PS5: haptics on a cable
  and over Bluetooth, adaptive triggers and XInput, set for every game or for
  one.
- **Recomp.** Games that run as Apple silicon programs, built on your Mac from
  the copy you own, without Wine: Batman: Arkham Asylum, BioShock Infinite,
  DOOM (2016), DOOM Eternal, four Wolfenstein games and both Ori games.
- **Report.** For a game that does not work, it reads the game's folder and
  writes a report that names that game alone.

## Using it

1. Download the app, move it to Applications and open it.
2. In **Games**, select a game and click **Install**. Quit the game first.
3. For NotProton: **Improvements › NotProton plugins › Install**, with Steam and
   NotProton closed.

Each game says what its fix requires: the graphics backend, and for some a
CrossOver or D3DMetal version.

## The games

| Game | What the fix is for | Needs |
| --- | --- | --- |
| A.O.T. 3 | Its demo's two faults; not tried on the full game, out 2026-12-09 | D3DMetal, CrossOver Preview 27; the freeze is fixed only by NotProton's Game fix row |
| A.O.T. 3 DEMO | Menu video plays with sound, no picture; in play the picture stops while the sound goes on | D3DMetal, CrossOver Preview 27; the freeze is fixed only by NotProton's Game fix row |
| Atelier Ayesha: The Alchemist of Dusk DX | Movies are black or skipped; not played by us | DXMT, NotProton |
| Beast of Reincarnation | Startup video plays with sound, no picture | D3DMetal, CrossOver Preview 27 |
| Buckshot Roulette | Square tiles of the picture flicker black; the sound crackles | Any backend: the game draws through Vulkan |
| CONTROL Resonant | Lit rooms behind windows drawn in flat colours | D3DMetal |
| Cyberpunk 2077 | The MetalFX denoiser it ships is left off | The macOS version 2.5.0, an M3 or later |
| Devil May Cry 5 | Crashes when a skill preview plays | D3DMetal |
| FATAL FURY: City of the Wolves | Startup video plays with sound, no picture, and the game closes | D3DMetal, NotProton |
| DYNASTY WARRIORS: ORIGINS | Cutscenes with sound and no picture | D3DMetal, CrossOver Preview 27 |
| Forza Horizon 5 | Never leaves the loading screen after Xbox sign-in | D3DMetal 4, a prefix |
| Forza Horizon 6 | Sign-in, online, open world and races played at 60 fps; needs the launch options in its instructions | D3DMetal 4, NotProton's CrossOver Preview 41303 or 41428 runner on Rosetta, a prefix |
| God of War | White specks on characters in dim light | D3DMetal or DXMT |
| God of War Ragnarök | Adaptive triggers never reach the pad | A DualSense or DualSense Edge, Bluetooth as a cable over Bluetooth |
| KINGDOM HEARTS Dream Drop Distance | Cutscenes with a solid green picture; a crash dialog on exit | D3DMetal, a prefix |
| KINGDOM HEARTS HD 1.5+2.5 ReMIX | The same, for the six titles of the package | D3DMetal, a prefix |
| Life is Strange: Double Exposure | Freezes after a while | D3DMetal 4 |
| Life is Strange: Reunion | Freezes after a while | D3DMetal 4 |
| Marvel's Spider-Man 2 | T-pose, a broken symbiote, black blocks in the sandstorm | D3DMetal |
| Mortal Kombat 11 | Dark smeared patches on bare faces once they animate; movies grey with purple and green bands, and choppy | D3DMetal (DirectX 12) or DXMT (DirectX 11) |
| Mortal Shell 2 | Crash on the first cutscene | D3DMetal |
| NieR Replicant ver.1.22474487139 | Crashes when the first video starts | D3DMetal, a prefix |
| NINJA GAIDEN 3: Razor's Edge | Will not start: "Insufficient VRAM" | DXVK, a prefix |
| NINJA GAIDEN 4 | Says the VP9 codec is missing, then exits; on D3DMetal 4, nothing is ever drawn | D3DMetal 3 or 4.0b3, CrossOver Preview 27 |
| Nioh | "Failure to play movie", then a crash | DXMT |
| Nioh 2 | Cutscene refuses to play, then a crash | DXMT |
| Nioh 3 | "Failed to play movie"; on CrossOver 26.3 its videos stay black | D3DMetal, CrossOver Preview 27 |
| Ori and the Will of the Wisps | Hitches whenever something new comes on screen | NotProton with a Rosetta runner, D3DMetal |
| Persona 5 Strikers | Video never starts; sound only | DXMT |
| Phantom Blade Zero | Never opens a window under Rosetta (Denuvo); black menu video | D3DMetal 4, the Wine modules on, a prefix |
| Rayman Legends Retold | Glows and sparks burst into large bright shapes that flicker | D3DMetal; it has Denuvo, so in NotProton the Engine fixes row on |
| RESIDENT EVIL 2 | Crashes when a video plays | D3DMetal |
| RESIDENT EVIL 3 | Crashes when a video plays | D3DMetal |
| RESONANCE: A Plague Tale Legacy | "Shader Model 6.7 is not supported" | D3DMetal |
| STRANGER OF PARADISE FINAL FANTASY ORIGIN | New Game never finishes loading, or a decoder is said to be missing; not played by us | DXMT, NotProton |
| TMNT: Splintered Fate | Opens a window, then closes | D3DMetal |
| The Witcher 3: Wild Hunt | Black screen at start; DLSS said to be unsupported | D3DMetal |
| Tormented Souls 2 | Fatal error before the first frame | D3DMetal |
| Town to City | Freezes on D3DMetal 3.0 and 4.0b2 | D3DMetal, NotProton |
| WARRIORS OROCHI 3 Ultimate Definitive Edition | Startup and story videos are black | DXMT |
| Yakuza 6: The Song of Life | Closes before the title screen; not played by us | DXMT, a prefix |
| Wo Long: Fallen Dynasty | Cutscene with sound and a black picture, and Skip does nothing | D3DMetal, CrossOver Preview 27 |

Two more are listed only with **Settings › Testing › Show fixes being tested**
on, since nobody here has played them yet: Need for Speed Unbound and The Wolf
Among Us Remastered.

What each game needs beyond its fix is in [Notes on the games](docs/games.md),
and what went wrong with each and why in [The fixes, game by game](docs/fixes).

## Documentation

| | |
| --- | --- |
| [The guide](https://macgamefix.app/docs) | The app, with pictures |
| [The app](docs/app.md) | Its tabs, what each fix requires, the menu bar agent, updates, fixes being tested |
| [NotProton](docs/notproton.md) | The plugins and rows, the fans, the shaders, a mod installer in a game's prefix, Game Mode |
| [Recomp](docs/recomp.md) | The native ports |
| [Notes on the games](docs/games.md) | What was measured, and each game's own notes |
| [The fixes, game by game](docs/fixes) | Symptom, cause, fix and code for every game |
| [The Wine modules](engine/README.md) | The patched Wine modules for the controllers and for Rosetta, and how they are built |
| [Games played for vibration](docs/vibration.md) | What each game does with a DualSense |
| [A game that runs slowly](docs/performance-capture.md) | Recording two minutes of it for a report |
| [Reporting a problem](docs/reporting.md) | Which form fits, and what each report holds |
| [Building it](docs/building.md) | The build, signing, notarising, the catalogs, the tests, and how each fix is made |

The fixes started in [MacGameVideoFix](https://github.com/MathiasKowoll/MacGameVideoFix),
now archived. What it found, game by game, is kept in [`legacy/`](legacy/wiki).

## Building it

```
app/build-app.sh
```

It compiles the app and carries the installers and every file they name from
`fixes/`, unchanged. Signing, notarising and the tests are in
[Building it](docs/building.md).

## Thanks

MacGameFix stands on other people's work. Thank you to:

- **[NotProtonNot](https://github.com/NotProtonNot)**, NotProton's creator: for
  NotProton and its plugins, the patches that let 2XKO through its copy
  protection, Red Dead Online's connection fix, FATAL FURY's and Town to City's
  fixes, and the four fixes ported to NotProton plugins.
- **[prsloan](https://github.com/prsloan)**: Forza Horizon 6's online sessions,
  its ray tracing lock-out and its black buildings, and Buckshot Roulette's fix.
- **[tombirdQAQ](https://github.com/tombirdQAQ)**: God of War's fix for the
  characters alone, bottles behind a symlink, and Forza Horizon 5's sign-in
  notes from a CrossOver bottle.
- **[bmbowdish](https://github.com/bmbowdish)**: the native port of BioShock
  Infinite.
- **[Yxanu](https://github.com/Yxanu)**: the JSON report of the games found.
- **[macprotips](https://github.com/macprotips)**: the fixes for Marvel's
  Spider-Man 2, Need for Speed Unbound, Ori and the Will of the Wisps, The
  Wolf Among Us Remastered and Yakuza 6: The Song of Life.
- **[NightSightProductions](https://github.com/NightSightProductions)**: the
  Recomp-Framework, and the ports of DOOM (2016), DOOM Eternal and four
  Wolfenstein games.
- **xvferxedd**, **[Andytizer](https://github.com/Andytizer)**,
  **[Gauthier Piarrette](https://github.com/gauthierpiarrette/highball)**
  (Highball), **MACxus** and **ineshd**: the work behind the Forza Horizon
  fixes.
- **[tholtman1-del](https://github.com/tholtman1-del)**,
  **sbhaleraoopen** and **maple-quartz18**: The Witcher 3.
- **[winevideo](https://github.com/Jfishin/winevideo)'s author** and
  **[d9vk](https://github.com/Sikarugir-App/d9vk)**: NINJA GAIDEN 3.
- **Hrava**: the patch that shows Denuvo the CPU it checks for under Rosetta.
- **[Cuteshy](https://github.com/Cuteshy)**: the Utawarerumono games' fix.
- **[Deceased-prince](https://github.com/Deceased-prince)** and
  **[Kokonico](https://github.com/Kokonico)**: the reports and the test behind
  the row for videos that repeat.
- **[tlzxsun](https://github.com/tlzxsun)**: Phantom Blade Zero's classic-only
  pipeline cache, for NotProton's 41428 runner.
- **[eliamarinen](https://github.com/eliamarinen)**: the ideas behind the Games
  tab's row menus, its search and its empty list.
- **[NsCrosu](https://github.com/NsCrosu)**: the Rosetta rows on NotProton's
  tools for the x86 CrossOver Preview builds.
- **[bxsonic](https://github.com/bxsonic)**: execution breakpoints set from
  another thread under Rosetta, which Tales of Berseria needs.
- **[TxCsOffc](https://github.com/TxCsOffc)**: the way to keep a DualSense's
  Bluetooth link awake.
- **[xAranaktu](https://github.com/xAranaktu)** (FC 27 Live Editor) and
  **[Swofty Launcher](https://f1.swofty.net)**: the mod tools two fixes start,
  and do not include.
- **Ariel O** and **u/ales_sandr**: the first Need for Speed Unbound fix.
- The author of "God Of War 2018 White Dot Fix (through Crossover)" on
  r/macgaming, and the unknown author of the Cyberpunk 2077 script.
- **[TLin-Y](https://github.com/TLin-Y)** and
  **[BUKOWSKIREAL](https://github.com/BUKOWSKIREAL)**, whose reports became
  fixes, and everyone who opened an issue:
  1matiasm, 5z6pfz878h-bit, aliafridi666-cmd, AliAnam71, Anger-leleda,
  BagulDemonRules, CrushCil, doniyordevv, eliaaventuri, Finalsoar,
  fpunch1000, HansenMulia, HarizoR, iAwoo, Kaysocco, liuyahaox, Lokilittle,
  macsRnot4gaming, nevershow, oluwalonimioyepariola, produceraid, Psicojoey,
  Radek27, sibai2501, suruiij, therealbeastkaya, TimmyTurner51,
  vishaltripathi224-maker, yd5sdjt7s4-collab.
- **CodeWeavers**, for CrossOver and the Wine sources they publish, and the
  **Wine** and **FFmpeg** projects.

Whose work each part stands on, in detail, is in [Credits](docs/credits.md).

## License

[GPL-3.0-or-later](LICENSE). Every release attaches the sources of the LGPL
parts it carries. The third-party notices, and where their sources are, are in [`fixes/mgvf-asf-reader-LICENCES.md`](fixes/mgvf-asf-reader-LICENCES.md)
and [`fixes/ng3-THIRD-PARTY-LICENCES.md`](fixes/ng3-THIRD-PARTY-LICENCES.md).
