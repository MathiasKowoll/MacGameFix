# The app: what it shows, keeps and updates

What the window shows, what each fix requires, how fixes are kept applied and updated, and fixes being tested.

## What it does

- **Finds the games.** It reads the libraries of the native macOS Steam (where a
  Steam Play tool installs Windows games), the libraries of the Steam inside
  each CrossOver bottle, and any folder you add. Only the supported games below
  are ever shown; nothing else in your libraries is named. Each game is listed
  once: in Games when it is played with NotProton, in the CrossOver tab when it
  is played in CrossOver (see
  [NotProton or CrossOver](#notproton-or-crossover-where-a-game-is-played)).
- **Says what is installed**, for each game, by asking that game's installer.
- **Installs or removes** the fix for one game or several at once. Removing puts
  the game's own files back.

Quit a game before installing or removing its fix.

The window has four tabs, and a fifth once the Wine modules are in a CrossOver:
**Games**, the fixes above, in a table: each game's symptom, what its fix requires, its state, *Keep*
and where a fix that writes registry keys goes, shown *All* (every supported game on this Mac),
*Fixed*, *Not fixed*, or *All fixes*, which adds the fixes for games that are not on this Mac, and
a *Search games* field beside the filter narrows them by name; each row's **⋯** menu, and its right
click, has **It Works…** and **Works Without the Fix…** to report a game you played (see
[Reporting a problem](reporting.md));
**Improvements**, the one part that changes CrossOver
itself (kept up for CrossOver Preview 27 alone from 2026-12-08; the other fixes for CrossOver go
beside a game, and under NotProton a game gets the controllers from NotProton's plugins),
with one section, *DualSense controllers* (patched Wine modules for a DualSense's haptics on a
cable and over Bluetooth, the pad on Bluetooth as if on a cable, XInput, trigger effects for a game
that sets none, the pad's audio output through SetupAPI and XAudio2, and the Edge or the pad shown to a
game as another pad; *Copy protection under Rosetta*, the Intel side's `ntdll.so` for
Denuvo-protected games such as Phantom Blade Zero, Persona 4 Golden and
STAR WARS: Galactic Racer, is no longer put into CrossOver and has no section: NotProton's
runners keep CodeWeavers' and NotProton's files, and those games get the same from the
**Engine fixes** row on their Compatibility page; a CrossOver that still has it from an
earlier version keeps those files until it is updated or installed again; the
games played, reported or in progress are in [`docs/improvements`](improvements)), see
[`engine/README.md`](../engine/README.md), each with a switch and an Update button for every CrossOver
app (only the latest CrossOver Preview is maintained; a NotProton runner is listed only
while it still has modules of an earlier version, which *Take Out* removes; the stable CrossOver
and an older Preview's app read "No longer kept up", with what to install instead, and *Take Out*
where an earlier install left files of MacGameFix's in it; the agent says so once for an app the
controls were kept in, and takes nothing out by itself; an older Preview's modules are kept for
its NotProton runner alone, as they were last built, and the tab says "No longer maintained" under
that runner); then *Fans* and *Shaders* (see
[Each game's compiled shaders, kept whole](notproton.md#each-games-compiled-shaders-kept-whole)), which change
nothing in CrossOver, and the modules' own updates; **Game Feel**, the DualSense's options for every game
and, in a table of the Steam games on this Mac, for each one, with what the
modules saw each game do; **Report**, for a game that does not work (see
[Reporting a problem](reporting.md)); and **Settings**, with the background agent, the game
fixes' updates, the folders searched and the log.

## NotProton or CrossOver: where a game is played

Where a game is played decides which tab lists it and how its fix goes in (the
user, 2026-12-08: "the future is NotProton, for simplicity and maintenance").
A game's folder does not decide it: one Steam library is often listed by both
the Steam of macOS and the Steam inside a CrossOver bottle, and until that day
every game in such a library counted as CrossOver's.

- **Every game the Steam of macOS can see is a NotProton game**, listed in
  Games: its library is one macOS's Steam lists, or, for a folder you added
  outside every library, macOS's Steam knows its Steam app id. Its fix comes
  from NotProton's plugins alone, installed with **Game fixes** in
  Improvements › NotProton plugins. Nothing goes beside the game: a fix in a
  folder both Steams share would also load under NotProton, beside the plugin.
  A fix an earlier MacGameFix put beside such a game is moved into the
  plugins, and *Goes into* says what moves it, by name (2.1.1): for a kept
  game, "MacGameFix moves it by itself", with the entry or without it; for
  another, "installing Game fixes, in Improvements, moves it" while that entry
  is not installed, and with it installed, MacGameFix by itself again; for a
  game whose Keep you turned off, "turning Keep on moves it" (the agent leaves
  such a game alone, and so does Game fixes, however it is installed: from
  2.1.1, installing the entry again no longer turns a game's Keep back on).
  MacGameFix moves it only while the agent runs, so with *Run from the menu
  bar* off the words end "once Run from the menu bar is on" (for a kept game,
  "MacGameFix moves it once Run from the menu bar is on"). The line takes up
  to five lines where the column is narrow, and has the whole of it on hover.
  A fix installed
  from the window only is moved by its row's own button, and in the CrossOver
  tab by *Install Selected*. Where
  NotProton's plugins cannot load the fix (a game set to a FEX tool, or whose
  prefix NotProton does not keep), it stays beside the game and the agent
  does not take the game up, saying why once; a game kept already stays kept,
  and once an update takes its fix away it is not put back beside the game. Two exceptions: a fix installed from the
  window only, which its own Install… in its row in Games puts in, and a fix that has no plugin
  form yet (no `MGVF-WAYS` line with `plugin`, such as Need for Speed
  Unbound's), which Game fixes puts beside the game, its only way.
- **A game macOS's Steam cannot see**, in a bottle or in a library only a
  bottle's Steam lists, is a CrossOver game, listed in the CrossOver tab
  (Settings › CrossOver › *Show CrossOver Tab*, off until it is turned on).
  MacGameFix does only one thing
  for it: a fix that goes beside the game. Any other fix (DLLs or registry keys
  in the bottle, the game's prefix) works only with NotProton, and the game is
  listed greyed with "Works only with NotProton", with no Install or Keep.
  When an earlier MacGameFix put part of such a fix in place, the row says so
  and can still be selected for Remove Selected, once the tab is turned on.
  MacGameFix works with CrossOver Preview only; where none is installed the
  tab says to install it.
- **In a library both Steams list**, a game whose fix can go beside the game
  can be moved to CrossOver, game by game, with **Play in CrossOver Instead**
  under its name in Games, and back with **Play with NotProton Instead** in the
  CrossOver tab. Moving asks nothing and runs nothing: the game leaves Game
  fixes and the agent, and its NotProton plugin stays until Install Selected in
  the CrossOver tab puts the fix beside the game, which takes the plugin out in the
  same install. Until then its status reads "Not beside the game yet", not
  Installed, since a bottle never loads NotProton's plugins. The choice is kept
  in `automatic.json` (`crossOverGames`). Turning *Show CrossOver Tab* off
  brings every moved game back to NotProton, and their fixes then move into
  NotProton's plugins, where CrossOver cannot load them; its help says so.
- A folder you added outside every bottle, with no Steam app id macOS's Steam
  knows, is listed in Games, as before.

The choice of way an earlier MacGameFix offered ("NotProton's plugins" or
"CrossOver: its folder") is gone, and a choice it kept in its defaults
(`fixWay.<game>`) is not read: "folder" chosen for a game in a library both
Steams list counts for nothing, since that game is NotProton's and gets
NotProton's plugin alone (decision 4); "plugin" is what it gets anyway.

## What each row of Games says

Nobody should click and think something is broken (the user, 2026-12-09), so
each NotProton row says what happens next, and the colour says whose turn it
is: green is done, grey is MacGameFix doing it or waiting, orange is yours, red
cannot be done here.

- **Each row has a ⋯ menu** beside its state (2.1.1, from eliamarinen's PR 354),
  and a right click on the row opens the same menu: *Install Now*, *Install
  Again* and *Remove Fix…* where they apply, *Run a Program in This Game's
  Prefix…* for a game with a prefix, *It Works…* and *Works Without the Fix…*,
  greyed where the row cannot report, and *FH6 Diagnostics* for Forza Horizon 6.
  Nothing has to be selected first. Until 2.1.1 the reports, *Prefix* and FH6's
  *Diagnostics* were under the table, for the one selected game; the CrossOver
  tab keeps them there. Games has no *Select All*, *Install Selected* or
  *Remove Selected*; the CrossOver tab keeps them. There, from 2.1.1, *Remove
  Selected* lets go of a kept game's Keep once its fix is out, so the agent
  does not put the fix back; until then it did, at its next look. Its tooltip
  and the Keep checkbox's say so.
- **The rows a game runs with** show under its symptom: "On: " and the names
  of MacGameFix's rows switched on for it in its Steam launch options. For a
  fix that goes in with rows (NotProton's Game fix row, or rows of its own),
  "No row of MacGameFix's is on for it in NotProton" says that none is; any
  other game has no such line, since none is expected (until 2.1.1 every game
  Steam lists read "No row of MacGameFix's on in NotProton").
- **The Testing mark** beside a game's name says, on hover, that nobody has
  validated the fix yet, and how it goes in, which is the way of any fix of its
  kind: by itself for one the agent takes up (as its Keep says), with its Keep
  alone for one it does not take up, with its row's button for one installed
  from the window only, and with *Install Selected* or Keep in the CrossOver
  tab.
- **Search games**, beside the filter, shows the games whose name has what is
  typed, under the filter chosen. The rows and the count under the table follow
  it. With no row left, the list says why and offers *Show All Games*, which
  sets the filter back to All (All fixes when every game here plays without its
  fix), clears the search and turns *Needs you* off. It shows
  only when that brings a game back.
- **The sentence beside Scan** says how the fixes go in: without the Game fixes
  entry, "Install Game fixes, in Improvements, and most fixes go in by
  themselves." with *Open Improvements*; with the agent off, "Turn on Run from
  the menu bar, in Settings, and most fixes go in by themselves." with *Open
  Settings*; otherwise "Most fixes go in by themselves. The few that need you
  have their own button."
- **A fix that goes in by itself** has no button. Under its state a line says
  what comes next, from the Game fixes entry, the agent and the game's Keep, and
  it changes as soon as Keep is switched on or off. A missing entry or agent is
  said once, by the sentence beside Scan; the row says only what it waits for:
  "Goes in once Game fixes is installed." or "Goes in once Run from the menu
  bar is on.", in grey. Then "Goes in by itself with the game closed, at times
  after Steam quits." for a kept game and for one the agent takes up by itself
  alike; "Turn Keep on to have it installed." for one whose Keep you turned off,
  whether the agent or the entry is there or not; "Only Keep installs this
  one: turn it on." for a fix that does not go into NotProton's plugins
  (Cyberpunk 2077's app, F1 25's and Red Dead Redemption 2's prefix, Need for
  Speed Unbound's folder) found after Game fixes went in; "NotProton's
  plugins cannot load this fix here: …" for one the agent leaves alone for that
  reason; "After a game update it is not put back." for one installed and not
  kept. Keep is looked at before the agent, so a game whose Keep is off is not
  told to turn the agent on or to install Game fixes. An
  older build reads *Newer fix ready*, and the notice above the tabs never
  names a fix installed from the window only: its row's *Update* offers it.
- **Keep is a switch** in Games (2.1.1; the CrossOver tab keeps its checkbox).
  It reads on for every game MacGameFix takes up: a game kept already, and,
  with the Game fixes entry installed and the agent on, a game the agent takes
  up at its next pass (the same conditions as the agent's). It reads off where
  you turned it off, where the row is blocked, and where the agent or the
  entry is missing. Turning it on keeps the game. Turning it off a game whose
  fix is in place asks once, as *Remove Fix…* does ("Remove the fix?", or
  *Quit Steam and Remove* where Steam has to quit first), and takes the fix
  out; Cancel, or a removal refused because a game is running, leaves it on.
  With nothing in place it just turns off, and stays off: neither the agent
  nor Game fixes takes the game up, until you turn it on again or choose
  *Install Now* in the row's ⋯ menu or its right-click menu, which the alert
  names. Turned off while the agent installs the game's fix, it is
  taken out again once it is in. There is no longer a way, in Games, to stop keeping a fix and
  leave it installed. Its tooltip says what turning it on or off does for that
  game. Known gaps:
  - The menu bar counts only the games kept already ("Keeping N fixes
    applied"). Right after Game fixes goes in, Games shows more switches on
    than the menu counts, until the agent's next pass keeps those games.
  - The four fixes that do not go into NotProton's plugins (Cyberpunk 2077,
    F1 25, Need for Speed Unbound, Red Dead Redemption 2) read off when Steam
    installs the game after Game fixes went in: turn them on by hand, as in
    2.1.0.
  - A kept game that is blocked, or waits for a recipe, with something of an
    earlier fix left in place, turns off with no alert, and what is in place
    stays.
- **A fix installed from the window only** has its own button (see below).
- **A game waiting for its first start** says "Start the game once from Steam
  for macOS with NotProton, then Scan again." in orange; the window looks again
  each time it comes back to the front.
- **A game that plays without its fix** ("Not needed here") is listed under *All
  fixes* alone, greyed, with "Plays without a fix here.".
- When the agent does something to a game, the window asks that game's
  installer again, so the row changes without a Scan. While the window is
  busy, the game waits and its row is asked once that ends.

`MacGameFix --games-rows` prints what each NotProton row says, for the tests.

## What each fix requires

The app says beside each game what its fix requires: the graphics backend it
was made for (D3DMetal or DXMT; God of War's works on both and names neither),
and for some games a CrossOver or D3DMetal version.

Some fixes are not needed from a D3DMetal version on (CONTROL Resonant,
Mortal Shell 2, Resonance: A Plague Tale Legacy and both Life is Strange titles
from 4.0b3). The game says so. It is only a notice: the fix still installs.

The exception is a fix that also writes registry keys: Forza Horizon 5, Forza
Horizon 6, the Kingdom Hearts titles and NieR Replicant; NINJA GAIDEN 3:
Razor's Edge, whose
DLLs go there too and nothing into its folder; and Phantom Blade Zero, whose
H.264 decoder goes there with its registry values. Those keys go into the game's prefix: under
NotProton the Steam Play prefix (`compatdata/<appid>/pfx`) NotProton makes at the game's first start,
so until the game has been started once from Steam for macOS with NotProton the row says "Start the
game once from Steam for macOS with NotProton, then Scan again." The prefix is shown in the game's
*Goes into* column. Such a fix works only with NotProton (2026-12-08): a game played in CrossOver
whose fix writes into a bottle is listed greyed in the CrossOver tab, and its bottle is offered only
so that Remove Selected can take out what an earlier MacGameFix put there. When a game has more than
one place (two Steam Play prefixes of one game, or two bottles for such a removal), that column is a
menu where any number of them can be checked, and the installer runs once for each. Two bottles of
the same name are told apart by their folder. Unchecking a place does not take the fix out of it;
removing the fix with it checked does. A bottle an earlier MacGameFix wrote such keys into for a game
now played with NotProton keeps them: NotProton never reads a bottle, and nothing in CrossOver is
removed by MacGameFix by itself.

Cyberpunk 2077's is the one fix for a macOS game. No Wine runs the game, and
nothing goes into its folder: the fix changes the game's own app, and it needs
an M3 or later. Its *Requires* column says "macOS app; changes its executable",
and *Goes into* says "Its app". Changing the app is asked about once: turning
its Keep on asks, and installing Game fixes, in Improvements, keeps it with
that same question, then does not ask again. A game kept already is not asked
again either: its Keep question said the agent changes the app without asking
again (2.1.1: until then it asked twice, and a Cancel at the second question
stopped every game's fix). A Cancel leaves Cyberpunk 2077 out of that install,
with its Keep off, and the other games' fixes go in. See
[its section](games.md#cyberpunk-2077-changes-four-bytes-of-its-app).

`MacGameFix --games-report` prints the same in a terminal, including games in
folders added in the app.

`MacGameFix --games-report-json` is its machine-readable companion. It uses the
same game discovery and writes one JSON object with `schemaVersion` (currently
`1`), `appVersion`, and a `games` array. Each entry has `name`, `executable`,
`requirement`, `manualInstall`, `needsPrefix`, and `prefixCount` (the number of
chosen prefixes). An empty library is `"games": []`. Game and prefix paths,
account details, and raw logs are not included. This is a discovery report;
it does not check whether a fix is installed or whether gameplay works.
The app advertises this interface with the integer Info.plist key
`MacGameFixGamesReportSchemaVersion = 1`, so clients need not probe an unknown
command-line flag on older versions.

`app/test-games-report-json.sh` checks the serialization; add `--integration`
after building the app to check empty, default and added libraries in a throwaway home.

`app/test-library-folders.sh` checks how a chosen folder is searched, what a
folder's status says (a disk not connected, a folder not readable, and which privacy
switch guards it), and one scan's folders, with a library's own folder saved before
2026-12-09; add `--volumes` to mount a throwaway read-only exFAT image and see it said
read-only, and `--integration` after building the app to search added folders with it
in a throwaway home.

Forza Horizon 5's fix is made from source in this repository. It puts the
D3D12 proxy in the game folder, makes `apd12.dll` from the runner's own
D3DMetal DLL, adds that private alias to the runner and prefix, and applies the
override only to `ForzaHorizon5.exe`. It also installs the Xbox UDP proxy used
for Horizon Life, and the two prefix values the Xbox sign-in window needs. The
GPU identity cannot go into the prefix, because D3DMetal reads it from the
native environment, so NotProton still needs these variables in the game's
Steam launch options:

```text
NOTPROTON_ENV_D3DM_VENDOR_ID=4318 NOTPROTON_ENV_D3DM_DEVICE_ID=10118 NOTPROTON_ENV_D3DM_DEVICE_DESCRIPTION="NVIDIA GeForce RTX 4070"
```

By NotProton's plugins (the one way under NotProton) neither proxy nor the
alias goes into the game folder, the runner or the prefix: one DLL, loaded by
the Game fix row, carries the D3D12 and Xbox UDP fixes. The installer still
writes the two sign-in values into the prefix, and the DLL also writes them
itself at the game's start where they are absent, so the fix can be laid down
before Steam has the game (2026-12-08).

The first successful run may spend several minutes at **Optimizing for your
PC**. The exact diagnosis, the files and the reversible layout are in
[Forza Horizon 5](../legacy/wiki/Forza-Horizon-5.md).

Forza Horizon 6 uses a separate build from the same audited GPL source. Its
profile keeps the general D3DMetal compatibility fixes, the shader-model and
input-layout fallbacks, the `SV_ShadingRate` rewrite, and the real-memory
report. It deliberately leaves out FH5's descriptor-handle translation,
unwind guard and Xbox UDP proxy. The installer makes the same private
`apd12.dll` alias from the selected runner and applies the override only to
`forzahorizon6.exe`. NotProton's native Visual C++ runtime override remains
responsible for the concurrent-vector crash fixed by Highball's FH6 recipe.
The measured result and remaining validation are in
[Forza Horizon 6](../legacy/wiki/Forza-Horizon-6.md).

## Keeping fixes applied, and new fixes

From version 1.4.0 the app can look after the fixes by itself, with the agent
that *Run from the menu bar*, in Settings, starts.

- **Keep.** Two fixes cannot be kept: Ori and the Will of the
  Wisps' compiles for minutes with the Mac working hard, and EA SPORTS FC 27's
  asks for your Live Editor folder, so each runs only when you press its own
  *Install…* in its row (*Install Again…* once it is in). Their Keep column
  shows a hand. Every other game can be kept. With *Run from the menu bar*
  on, the agent still watches these two once they are in,
  without installing anything (below, *A fix installed from the window only*):
  when one needs installing again it says so once, and the menu bar reads
  *Needs you: <game>…*.

  Turn a game's *Keep* on, and turn on *Run from the menu bar*. That starts a
  small agent (a LaunchAgent,
  `io.github.macgamefix.agent`) that starts when you log in and looks at the
  marked games every two minutes. When Steam updates or verifies a game and its
  fix is gone, the agent installs it again. A game whose Keep you turn on in
  the window is looked at in the agent's next pass, within two minutes, even
  if nothing changed (2.1.1: until then, after *Remove Fix…*, up to six hours
  later). It waits until the game is closed
  and Steam has finished writing it. A fix that goes into NotProton's plugins
  or Steam's launch options also waits until Steam and NotProton are closed. A
  fix made for each build of the game, Cyberpunk 2077's, waits after an update
  for a catalog that carries a recipe for the new build, and is installed when
  one arrives. When its installer will not install it, on an app changed
  outside MacGameFix or a Mac it is not for, the agent says why once for that
  build, runs nothing, and reports no failure.
- **The menu bar.** The agent lives there as a raccoon. Its menu is a summary,
  however many games are marked: how many fixes are in place, to review,
  waiting for a recipe, or not looked at yet. A count you can act
  on opens the window on those games; the window has the detail. The menu also
  looks at every game or for new fixes on demand.
  - A dot by the raccoon's ear means something new to look at: new fixes or a
    fix that failed. It goes away when you open the window.
  - With a controller connected, its battery shows beside the raccoon (the
    lowest of several), and the menu lists each one. Settings chooses what
    stands beside it: the raccoon and a gamepad, a gamepad, or nothing.
  - *Quit MacGameFix* stops the agent, and closes the window if it is open
    (a window installing a fix asks first), until you log in again or open the app. If it crashes, it starts again by
    itself.
- **Updates: one for everything.** A release brings three things: MacGameFix
  itself, the game fixes (the installers and every file they use) and the Wine
  modules. The fixes and the modules are two catalogs, each signed and
  versioned on its own, so new modules for a new CrossOver build come without
  touching the fixes and neither needs a new app. To you they are one update,
  with one choice in Settings, *Updates*, and one *Check Now*:
  - *Automatic*: the agent looks once an hour and takes the fixes and the
    modules as they come. A new MacGameFix is downloaded and checked while the
    window is open, and starts when you choose *Relaunch*.
  - *Ask first*: the agent checks what is new and tells you, and takes
    nothing. *Update*, above the tabs, or *Install the Update* in the menu bar
    takes it.
  - *Off*: nothing is looked for.

  What waits shows above the tabs as one notice with one button, and the menu
  bar has one line and one command for it. The notice and the agent's
  notification say what the update brings, in a few short lines: a catalog
  carries them under its signature (`fixes/WHATS-NEW.txt` and
  `engine/WHATS-NEW.txt` when it was built), and a new MacGameFix's come from
  its release notes.

  Improvements lists, under each improvement, every CrossOver app by its release
  ("CrossOver Preview 20261015"), with a switch, and *All* and *None*. NotProton's
  runners keep CodeWeavers' files and are not listed; one that still has modules
  of an earlier version reads "No longer put here" and shows *Take Out*. The switch is the action: on installs that improvement there, off
  puts CrossOver's own files back, and the other improvement is left as it is.
  *Copy protection under Rosetta* is no longer installed, kept or put back, and
  is not listed. A CrossOver app MacGameFix no longer keeps up (the stable CrossOver,
  an older Preview) is listed greyed: "No longer kept up", why, and *Take Out* when
  an earlier install left files of MacGameFix's in it. A game whose fix needs an improvement that is in no
  CrossOver says so in Games, beside the fix, with an *Install…* button. Only a CrossOver of a build and Wine the modules were built for can be
  turned on; the others say so. Turning on a CrossOver app asks first. With the
  Wine modules on automatic, the agent keeps them in the CrossOver installs that
  are on: it puts them back after a CrossOver or NotProton update put CrossOver's
  own files back, and updates them when newer ones come. With *New CrossOver
  builds too*, it also installs them into a runner NotProton adds for a new
  CrossOver build, once a runner that is on has them. It waits until that
  CrossOver's games are closed. A CrossOver app is only ever reported, since
  changing one asks for App Management and signs the app again.
  - The catalog is signed. The app takes it only when the signature matches the
    key built into the app, and every file matches its hash. Anything else is
    refused and the catalog in use stays.
  - A new game in the catalog shows up as a notification. With Game fixes
    installed, the agent installs and keeps a NotProton game's fix that goes
    into NotProton's plugins by itself; any other waits until you turn its
    Keep on, and the notification says so (2.1.1: until then, for a fix that
    does not go into the plugins, it said Game fixes installs it, which is
    not true of a game Steam installs after the entry).
  - A newer build of a fix already in a marked game replaces the older one.
    The installers compare the files they put in place with the catalog's, and
    the window shows *Newer fix ready* (in the CrossOver tab *Older build:
    install to update*, and for a fix installed from the window only *Update
    ready*, with its own *Update*); the agent installs it
    again once the game is closed. Spider-Man 2's says *Needs repair* instead,
    since its shaders are rebuilt for each game build as well.
  - A newer build of a fix in a game that is not marked is not installed by
    itself. The agent names the game in a notification, and the window shows
    *A newer fix is ready for: …* above the tabs, with *Install*. Its tooltip
    says that a game whose Keep is on gets the newer build by itself while
    *Run from the menu bar* is on. A game on this Mac that gets its first fix
    is named in a notification too.
- **A new MacGameFix.** A new tab, an option or a fix an older app cannot
  install needs a new app, and it comes with the same update. The agent says so
  in a notification, the menu bar carries *Update to MacGameFix …*, and the
  window shows it above the tabs:
  - *What's New* opens the release's page.
  - *Update* downloads the new app and checks it; nothing is replaced yet.
    *Relaunch* then puts it where this one is and opens it, and the menu bar
    item starts again from the new one. On *Automatic* it is downloaded
    already, and only *Relaunch* is left.
  - The download is taken only when it is signed with the same Developer ID
    and identifier as the MacGameFix asking, every file in it is what the
    signature sealed, and its version is the one offered and newer than this
    one. Anything else is refused and the app stays as it was.
  - A copy that cannot replace itself says why and sends you to the release's
    page: one macOS runs from a read-only place (move it to Applications), one
    in a folder your account cannot change, and a build signed ad hoc.
  - The question goes to MacGameFix's service, which keeps a table of the
    versions and where each one's zip is on GitHub, and to GitHub's own API when
    the service does not answer. The app sends its version and nothing about
    you or your Mac. A build of your own asks GitHub only.
- **Reporting.** When a fix fails to install, the agent says so in a
  notification with a *Report on GitHub* button. It opens a new issue, already
  filled in with the game, the versions and the installer's last lines. Your
  home folder, account name and the Mac's serial number are taken out. Nothing
  is sent until you read it and press *Submit*. The window lists what the
  agent did, with the same button.

Turning the option off removes the agent. Its settings and what it did are in
`~/Library/Application Support/MacGameFix`, and its log is in
`~/Library/Logs/MacGameFix-agent.log`.

## Fixes being tested

A fix someone else made, for a game MacGameFix has not played, comes first as a
fix being tested. **Settings > Testing > Show fixes being tested** lists those in
Games beside the others, marked *Testing*, with who is testing them in the game's
help. They install and remove like any fix: with the switch on, each goes in
and is kept the way other fixes of its kind are, as its row says. One the agent
takes up goes in by itself, one with no plugin way only once its Keep is on,
and one installed from the window only with its own button. The switch's help
and the *Testing* mark's tooltip say so (2.1.1: until then the help said to
install one only to try it, and the first 2.1.1 texts promised every one an
install by itself). Say how one went with **It Works…** or
**Report**. Once it has been played, it loses the mark and is listed for everyone.

The switch is off by default, so a fix nobody has validated reaches only someone
who turned it on. While it is off, the Report tab and a game's report still say
that the game has a fix being tested, and where the switch is. In the repository, an installer marks it with
`# MGVF-TESTING: <who is testing it>`, and `build-app.sh` puts its game into
`games.json`'s `testing` table, which apps before 1.6.0 never read. Its
`# MGVF-CREDIT: <name> | <url>` lines name whose work it is, in the app and in
[Credits](credits.md).

### A fix that takes minutes

An installer that works for minutes says how far it is. The app runs every
installer with `MGVF_PROGRESS=1`, and one that prints lines of
`MGVF-PROGRESS <done> <total>` then gets a bar in the window's status line,
with the percentage, instead of those lines in the log. An install that took
30 seconds or more ends with a notification: the fix is installed and the game
is ready, or what went wrong, in the row's words (below). Ori and the Will of the Wisps' is the first.

While it runs, the game's row says so under its name: the step, from the
installer's lines `[n/m] <what>` (the words up to the first ":", which each
installer writes in plain words), with the percentage and a bar while it says
how far it is; "Waiting for another install to finish…" while the agent holds
the lock the two share; after 30 seconds, that the window can be closed; and
after a minute with nothing new, "Still working: a step can go quiet for a few
minutes." Closing the window does not stop it: the app stays in the Dock, whose
icon opens the window again on that install, and quits once it is done if the
window was closed and not opened again (hiding the app does not count). Quitting
asks first, with the app brought to the front: *Stop and Quit* where it can
stop, else *Quit When Done*; a removal has no *Stop*. An installer whose steps stop cleanly up to a point says which with
`# MGVF-BY-HAND-STOP: <n>`: its row then has *Stop*, which sends it a TERM up to
that step and is off after it (Ori's step 4 puts the shaders in place). The row
reads "Stopping…" until the installer ends, then "Stopped. Nothing was
changed." in grey, with no *Show Details…*: the window's own flag says so, not
the exit code, and one that got to its end all the same is installed. An
installer that writes no steps reads "Installing…" (or "Removing…") all along.

Such a fix is installed from the window only. Its installer says so with
`# MGVF-BY-HAND: <why>`; `build-app.sh` puts it into `games.json`'s `byHand`
table, which apps before this field never read, so no app that could keep it
lists it. In Games its row has its own button in the Status cell, *Install…*,
*Update* for an older build of it (*Update ready*: FC 27's older play script),
or *Install Again…* once anything else of it is in place, which installs that
game alone, an installed one too (a new Live Editor after a game update, the
shaders after a macOS update). Its verbs are the installer's `#
MGVF-BY-HAND-BUTTONS: <not installed> | <installed> [| <to do again>]`: Ori's
*Compile Shaders…* and *Compile Again…*, FC 27's *Choose Live Editor…*,
*Install Again…* and *Choose New Live Editor…*. Under the button of one not
installed yet, a grey line says what it does and takes (`#
MGVF-BY-HAND-LINE`). *Update* runs the installer with `MGVF_UPDATE=1`:
MacGameFix's newer parts go in and nothing is asked again (FC 27 keeps the Live
Editor in use).

Before anything runs, the button says what the installer would refuse at once:
"Close <game> first" while the game runs, "A game is running" for a fix that
changes the launch options while any game runs, and "Not enough free space"
for a fix that names the space it needs (`# MGVF-BY-HAND-SPACE: <GB> | <folder
under the home>`: Ori's 3 GB in ~/Library/Caches, counted as its df counts it).
Then the installer's `# MGVF-BY-HAND-ASK: <title> | <text> | <button>` is asked:
how long it takes and what it asks for; where Steam quits first, the text says
so and its button reads "Quit Steam and …". A fix that takes a folder of the
person's names it with `# MGVF-BY-HAND-FOLDER: <variable> | <prompt> | <file>,
<file>…`: the window asks for it with its own panel (*Use This Folder*), opened
where the person last chose one, checks it as the installer would (each file
not empty, in the folder or in exactly one folder inside it) and passes it in
that variable, or "keep" when nothing is chosen (Update), so FC 27's installer
never opens its own folder chooser from the window. A folder that is not the one
gets the line's optional fourth field ("That folder has no Live Editor in it.
…"). *Install Again…* on one in place or half in place offers *Keep the One in
Use* beside *Choose Folder…*, unless `--status` says "MacGameFix has no copy of"
the folder: a repair after NotProton's update or Steam took its rows or launch
options needs no download again. A panel cancelled runs nothing. After an install that worked, a fix whose installer writes what to do
before playing after its "installed" line says so in a sheet, titled by its `#
MGVF-BY-HAND-AFTER: <title>` (FC 27's and F1 25's *Before you play*; F1 25's only when installed from the window, as the agent installs it in the background), with *Open Steam
Again* where the install quit Steam. What its row says is what the person does:
"broken" reads the word of the installer's `# MGVF-BY-HAND-BROKEN: <words>`
line (`byHandBroken`): *Compile again* for Ori, *Needs a new Live Editor* for
FC 27; FC 27's *Needs a new Live Editor* shows, instead of the installer's
reason, the line `# MGVF-BY-HAND-BROKEN-LINE: <sentences>` gives
(`byHandBrokenLine`: "The game updated. Live Editor works only with the version
it was made for: when its author has one for this update, download it and choose
it here. Until then the game does not start with it."), and beside it the page
`# MGVF-BY-HAND-PAGE: <button> | <url>` names (`byHandPage`: *Live Editor's
Page*); and "blocked" is orange, with the installer's reason ("Not installed"
where that reason is the window's own "Start the game once from Steam for macOS
with NotProton, then Scan again."). Ori's `--status` answers "blocked", with nothing compiled, where
NotProton never started the game or its runner has no D3DMetal; shaders
compiled before the runner went away read "broken", so *Remove Fix…* stays. It
names what changed since the shaders were compiled, field by field of its marker:
the game, D3DMetal, NotProton's runner, macOS and MacGameFix's shader list; after
a game update it adds that compiling again may not work until macprotips publish
a shader list for the new version. FC 27's installer writes
`installed-for.txt` beside the Live Editor copy when a folder is chosen (Steam's
build, FC27.exe's size and time) and answers "broken" with "Why: the game
updated since your Live Editor was installed" once FC27.exe changed; a new build
that leaves FC27.exe as it was is no game update, and keeping the Live Editor in
use, *Update*, a cancelled panel or the folder already in use chosen again (the
panel opens where the last one was chosen) leave it said: only a folder that is
copied writes the file again. At Play, `fc27-le-play.sh`
compares the same file and `fc27-le-run.cmd` writes in its window "EA SPORTS FC
27 updated after Live Editor was installed: Live Editor needs its version for
this update (MacGameFix > Games)." at the start, and again when the game ends,
with a pause, since a game that ends right after its logo leaves no time to read
the first one. No dialog. FC 27's, F1 25's and Red
Dead Redemption 2's answer "blocked", not "norecipe", for a runner they are not
for, a CrossOver bottle or no prefix: no catalog ends any of these. Ori's shaders are for NotProton alone (`# MGVF-ONLY:
notproton`): the CrossOver tab lists the game as *Works only with NotProton*. Its Keep column shows a hand whose tooltip gives the
reason, and the agent never installs it, even if an older setting kept it. After
an install of it that worked the window records it, with its folder and prefix,
in `automatic.json`'s `byHandInstalled` (and takes it out after a removal); a
Scan records one it finds in place that is not recorded yet, such as Ori's
shaders compiled before the agent watched them. The
agent asks such a fix's installer `--status` alone, with `MGVF_STATUS_ONLY=1`,
when Steam's build of the game, the macOS build or the catalog changed, every
6 hours (a new runner or D3DMetal), and at every pass while it needs the person,
but not while an installer holds the install lock. When it goes from in place
to "broken" or an older build it posts one notification, titled with the game:
"Its fix needs installing again: <the installer's reason>." The menu bar then
has *Needs you: <game>…*, which opens the window on the games that need you
(`--review`; the toggle *Needs you*, which goes off by itself
once no game is left to review), until the agent sees it in place again. The line
is left out while the game's folder is not there, and *Look at the Games Now*
works for such a fix even with no game kept. *Remove Fix…*,
in the row's ⋯ menu or its context menu, takes it out after saying what stays behind, which
the installer's `# MGVF-BY-HAND-REMOVE: <sentence>` line gives (`byHandRemove`).
Such a fix is never offered *Install with Steam Open*: FC 27's installer
refuses with Steam open when it has to change the launch options. A first
install quits Steam or does nothing, and if Steam does not quit, nothing is
installed; an install again, with the launch options already in place, goes in
with Steam open; and with a game running the window says "A game is running"
("Quit it, then Steam, and install again.", or "… remove the fix again." from
*Remove Fix…*) and runs nothing. Only the row's button installs an installed
one again: the CrossOver tab's *Install Selected* skips it, and the notice
above the tabs does not name it.
Without `MGVF_PROGRESS`, as from a terminal, the installer prints its progress
in words.

What went wrong in an install or a removal from the window shows in its row, in
orange, in the installer's words (`GameRowWords.failure`): its first `error:`
line and the indented lines that go on from it, three at most; with no `error:`
line, its last line that is not indented; "It ran, but the fix is not in place."
when it exited well and the fix is not as asked. *Show Details…* under it opens
*What happened*, with every line that run wrote, *Copy*, *Report on GitHub…*
(a filled-in issue, sent only when you submit it; the home folder and the
user's names are taken out of its title and its *What happened* too, not only
out of the lines) and *Done*. Until 2026-12-09 the row said "Failed — see the
log", and the log was in Settings.

Every row in Games shows the installer's reason, from the "Why:" line of its
`--status`, under *Half installed*, a fix to do again and an older build, and
in place of "a catalog update brings it" when a row with no recipe says why. A
fix in a prefix keeps it too. A reason says the problem only, never "install
again": most rows have no Install, and the line below them says what happens
next. A plain missing recipe for the game's build gives no "Why:" (Cyberpunk
2077, Need for Speed Unbound, Forza Horizon 6), so the row says the build and
that a catalog update brings it; one a catalog brings for another reason says
so in the person's words.

## Opening it the first time

A release is notarised by Apple and Gatekeeper accepts it, so it opens as any
app from the internet does: macOS asks once, and *Open* opens it. An app that
is not notarised is blocked on its first launch: the old releases signed ad
hoc, before the Developer ID, and an app built without one
([Building it](building.md#building-it)). For those, on macOS 14, **Right
click > Open** once, and confirm. On macOS 15 and later Apple's notes say that
no longer opens it: open it once, then click **Open Anyway** in System Settings
› Privacy & Security, and confirm. That is Apple's word; it has not been tried
with MacGameFix.
