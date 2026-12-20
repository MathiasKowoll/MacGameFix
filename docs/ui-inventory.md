<!-- Working reference for writing the user guide. It was first read at MacGameFix 1.5.6 (2a83427) and has been brought up to each change since; this state is MacGameFix 2.1.1's Games changes, on 2.1.0 (3c25183). Strings are quoted from the code; file:line refer to app/. Line references written before 2.1.0 were not all carried forward, so a bare number can be off: the names in backticks are the ones to search for. Update it with each change to the UI; it is not the guide itself. -->

# MacGameFix 2.1.1: everything a user can see and do

Read from the app's Swift files, the README and the GitHub issue forms the app opens, at MacGameFix 2.1.1's Games changes, on 2.1.0. First written at 1.5.6.

Files read (line references below use these short names):
- `app/MacGameFix.swift`, `MenuBar.swift`, `PadTester.swift`, `Pad.swift`, `Probe.swift`, `Engine.swift`, `GameMode.swift`, `Core.swift`, `Automation.swift`
- `README.md`
- `.github/ISSUE_TEMPLATE/` (`controller.yml`, `game-report.yml`, `game-feel-settings.yml`, `vibration-works.yml`, `game-fix.yml`, `fix-works.yml`, `works-without-fix.yml`)
- `app/build-app.sh` and `app/pad-presets.json`, and the installers' `MGVF-LOG` lines in `fixes/`

Wherever a quoted string is built from a value, `<…>` stands for that value.

---

## 1. The main window

**The window itself**
- It is a `WindowGroup("MacGameFix")`: default size 1080×760, minimum 720×460 (MacGameFix.swift:2250-2253, 893).
- It starts a game scan when it opens (896).
- When that scan finishes, it looks at the CrossOver installs if it has not yet (348).
- Opening the window removes the dot from the menu bar icon (90-96). If the agent is on, opening it also restarts or re-registers the agent (100-106).
- Closing the last window quits this process (2237). While the window is busy (an install, a scan) it does not: the app stays in the Dock, finishes, and quits once it is done, if its window was closed and not opened again (a hidden app, ⌘H, stays open: since 2026-12-09); its Dock icon opens the window again on that install (since 2026-12-09; until then the quit waited for the install, and the Dock icon was not said). Quitting while a fix is installed asks first (section 3, T).
- The log (`WindowLog`) is the app's, not a window's: a window opened again shows what the app ran.

**Tabs, in order** (871-884)

| # | Tab | Shown when | Purpose |
|---|---|---|---|
| 1 | "Games" | always | Install or remove the game fixes, and report one that works, or a game that works without its fix |
| 2 | "Wine Modules" | always | The patched Wine modules that go into CrossOver apps and NotProton runners, and their updates |
| 3 | "Game Feel" | only while `padAvailable` | DualSense options for every game and for each game |
| 4 | "Report" | always | Every Steam game on the Mac, to make a report about one that doesn't work |
| 5 | "Settings" | always | Background agent, game-fix updates, recent agent events, folders searched, the log |

- **When Game Feel appears:** at least one CrossOver row must be "Installed" or "Older modules: install again", and that build's modules must include `unix/winebus.so` (577-582).
  - The CrossOver rows are only filled in after the first game scan. So on a Mac that has the modules, the Game Feel tab shows up a few seconds after launch.

**Status line under the tabs, on every tab** (885-888): a small spinner while busy, then `model.status`. The possible texts:
- Scanning games: "Looking for games…", then "No supported game found in these folders." or "<n> game(s) found." (330, 346)
- Install/Remove with nothing to do: "Nothing selected needs installing." / "Nothing selected is installed." (377)
- Installing or removing fixes:
  - "Installing <game> (<i> of <n>)…" / "Removing <game> (<i> of <n>)…" (386)
  - first, when the person chose to quit Steam, "Quitting Steam…"; the log then says "Steam quit, so the rows can be switched on." or "Steam did not quit: the files go in and the rows stay off until an install with Steam closed." A fix installed from the window only that needs Steam closed (FC 27 not in yet) is not run then, since its installer refuses with Steam open: "Steam did not quit: nothing was installed." (also the status line), or with other fixes going in, "Steam did not quit: <game>'s fix was not installed; the others go in with their rows off until an install with Steam closed." For Remove Fix… "Steam quit, so the launch options can be put back." or "Steam did not quit: the launch options stay as they are."
  - while an installer says how far it is (lines of `MGVF-PROGRESS <done> <total>`, which never reach the log): a 160 pt bar in place of the spinner, and "Installing <game> (<i> of <n>): <p> %". Only Ori and the Will of the Wisps' installer says it today. The game's row says it too, with the step (see "While a fix is installed" under the table columns).
  - an install that took 30 seconds or more ends with a notification from the window, titled with the game: "The fix is installed: the game is ready to play.", or, when it went wrong, the row's failure line (see the status cell, 2). Until 2026-12-09 that one read "The install did not finish. MacGameFix's log says why." The window asks for the alert permission then, if the agent never did. None follows a Stop. The window can be closed meanwhile: the app stays in the Dock, finishes the install, and quits once it is done with no window open; its Dock icon opens the window again on that install (one model for every window, `Model.shared`; not tried in the window). Until 2026-12-09 closing the window also asked the app to quit, which waited for the install without a word.
  - then "Done: <n> game(s).", "Done, <f> of <n> need attention." (408), or, after a Stop that stopped it, "Stopped. Nothing was changed." (one that got to its end all the same reads "Done: …").
- Scanning CrossOver: "Looking at CrossOver and the NotProton runners…", then "No CrossOver or NotProton runner found." or "<n> CrossOver install(s) found." (805, 812)
- Installing or removing Wine modules:
  - "Installing the modules into <name>…" / "Removing the modules from <name>…", with " (<i> of <n>)…" when there are several (551-552)
  - then "Done." or "<f> of <n> need attention — see the log in Settings." (568)
  - If App Management blocked some installs, this is appended: " <names> needs App Management: see Wine Modules." ("need" for several) (543-545)
- Updates:
  - "Looking for new fixes…" / "Looking for new Wine modules…" (282, 261)
  - then "New fixes installed: catalog <n>." / "New Wine modules installed: catalog <n>." (Automation.swift:533-534)
  - or "The fixes are up to date (catalog <n>)." / "The Wine modules are up to date (catalog <n>)." (Automation.swift:481)
  - or "Could not update: <error>" (270, 291). The error texts are at Automation.swift:430-434: "the release has no <file>", "catalog.json is not signed with MacGameFix's key", "<file> does not match the signed catalog", "the catalog names a file it may not: <file>", "the new fixes need MacGameFix <v> or later".
- Export: "Exported the controller settings of <n> game(s)." / "Could not export: <error>" (790, 792)
- A fix's report, from It Works… or Works Without the Fix…: "Making <game>'s fix report…" while it is made, cleared as the Save panel opens (752, 759); or, when the installer now gives the game another state than the row showed, "<game>: <state>; <It Works…|Works Without the Fix…> needs <Installed|Not installed>", with no Save panel (760-767).

---

## 2. Each tab

### 2.1 Games (`GamesView`, MacGameFix.swift:901-1067)

**Header** (`GamesView`, scope `.notProton`)
- Title "NotProton".
- Subtitle, one sentence since 2.1.1 (from eliamarinen's PR 354): "NotProton loads most fixes from its plugins, so a file check or an update in Steam leaves them alone." Tooltip (`GameRowWords.headerHelp`): "Most fixes put nothing into the game's folder. A few fixes also go into the game's prefix, one into a macOS game's app, and a fix that has no plugin yet goes beside the game. The Goes into column says where each one goes. Quit a game before changing its fix." Until 2.1.1 the whole text was the subtitle, with no tooltip. The CrossOver tab's subtitle is as it was.
- At the right of the button row, a sentence in small text that says how the fixes go in (`GameRowWords.bar`; the user, 2026-12-09):
  - The Game fixes entry not installed: "Install Game fixes, in Improvements, and most fixes go in by themselves." in orange, with the link **"Open Improvements"**, which brings the Improvements tab forward (help "Game fixes is in Improvements › NotProton plugins.").
  - The entry installed and the agent off (Settings › Run from the menu bar): "Turn on Run from the menu bar, in Settings, and most fixes go in by themselves." in orange, with the link **"Open Settings"**, which brings the Settings tab forward (help "Run from the menu bar is in Settings.").
  - Both in place: "Most fixes go in by themselves." in grey, followed by " The few that need you have their own button." when the list has a fix installed from the window only.
  - The entry counts as installed when `automatic.json` records it (`gameFixes`) or Improvements shows it in place (`Model.gameFixesInstalled`).
- Games has no Select All, Install Selected or Remove Selected since 2026-12-09: a fix that goes in by itself has no button until it is in place but not right (below), and one installed from the window only has its own in its row. The CrossOver tab keeps the three.

**Where a game is listed: Games (NotProton) or the CrossOver tab** (`Libraries.Placement`, Core.swift; the user, 2026-12-08). A game's folder no longer decides it: one Steam library is often listed by both the Steam of macOS and the Steam inside a CrossOver bottle.
- A game the Steam of macOS can see is NotProton's and listed in Games: its library is one macOS's Steam lists, or, for a folder added by hand outside every library, macOS's Steam has an appmanifest for its app id. Its fix goes in from NotProton's plugins alone, with Game fixes (Improvements › NotProton plugins).
- A game macOS's Steam cannot see, in a bottle or in a library only a bottle's Steam lists, is CrossOver's and listed in the CrossOver tab (shown by Settings › CrossOver).
- Any other folder added by hand, outside every bottle and with no app id macOS's Steam knows, is NotProton's, as before 2026-12-08.
- In a library both Steams list, a game whose fix can go beside the game (`Game.besideTheGame`: the folder's way, nothing into a prefix, a bottle or an app; an installer with no `MGVF-WAYS` line counts, its one way being the folder) has, under its symptom, the link **"Play in CrossOver Instead"**. Tooltip: "For playing it with the Steam in CrossOver, which has this game too. The game moves to the CrossOver tab, and Game fixes no longer installs or keeps its fix. Install Selected there puts the fix beside the game and takes its NotProton plugin out. MacGameFix works with CrossOver Preview only." (until 2.1.1 "Install there …", a button the tab does not have) It asks nothing and runs nothing: the game's key goes into `automatic.json`'s `crossOverGames`, its Keep goes, the CrossOver tab is turned on, and the games are scanned again. In the CrossOver tab the same game has **"Play with NotProton Instead"**. Tooltip: "The game moves back to Games, where its fix goes into NotProton's plugins and out of the game's folder, since both would load under NotProton. Games says what moves it." Its Keep stays as it was.
- A game moved to CrossOver while the agent is installing its plugin is not kept by the agent (`Agent.adoptFound` reads `crossOverGames` before each game and before it saves).
- A choice is kept only while the game can move: a library a bottle stops listing, or a fix that no longer goes beside the game, brings it back to Games.
- `--games-report` adds "| played in CrossOver", "| played in CrossOver, works only with NotProton", "| library shared with CrossOver, can move there" or "| library shared with CrossOver" to a game that is not simply NotProton's.

**The CrossOver tab's Games** (`GamesView`, scope `.crossOver`): the same table for the games played in CrossOver.
- Subtitle: "The games you play in CrossOver. Their fixes go beside the game, in its own folder; a fix that needs more than that works only with NotProton. Quit a game before changing its fix."
- Below it in orange, when the CrossOver installs were looked at and no CrossOver Preview app is among them (`Model.noCrossOverPreview`): "MacGameFix works with CrossOver Preview only. Install CrossOver Preview to keep using MacGameFix with CrossOver."
- NotProton's plugins are never offered there: "Goes into" is plain "Beside the game" (tooltip "The fix goes into the game's own folder. A file check or an update in Steam can take it out; Keep puts it back."), and, for a fix still in NotProton's plugins from when the game was NotProton's, "Now in NotProton's plugins; Install Selected moves it" ("; Install moves it" until 2.1.1, a button the tab does not have), up to three lines, with the tooltip "A bottle does not load NotProton's plugins. Install Selected puts the fix beside the game and takes it out of the plugins." (2.1.1; until then two lines and no tooltip). Its status then reads "Not beside the game yet" in orange, not "Installed", and Fixed does not list it (Not fixed does): a bottle never loads NotProton's plugins. Install Selected installs it although it is in place, which puts it beside the game, and the same install takes the plugin out.
- A game whose fix needs more than files beside the game, or one for NotProton alone (`# MGVF-ONLY: notproton`; Ori and the Will of the Wisps' shaders since 2026-12-09, which compile for the bundle NotProton starts the game from), is listed greyed: its status reads "Works only with NotProton", with "Its fix needs more than files beside the game. To fix it, install the game with Steam for macOS and play it with NotProton." below it in grey, "—" in Goes into, and it has no Install, Keep or way. Fixed never lists it.
- The same game with part of its fix still in place from an earlier MacGameFix (Installed, an older build, half or needing repair: `Hit.leftover`) says instead, in orange, "MacGameFix put part of its fix in place before; Remove Selected takes it out. To fix the game, install it with Steam for macOS and play it with NotProton.", Goes into names where it is (its folder, or the bottle, a menu when there are several), and the row can be selected for Remove Selected alone; Install skips it. It also makes the tab show by itself (`crossOverInUse`).
- Empty, with no game played in CrossOver: "No game here is played in CrossOver.", followed, when Games has a game that can move, by " A game that both Steam for macOS and the Steam in CrossOver have can be moved here with Play in CrossOver Instead, in Games."
- All fixes adds only the fixes that go beside the game, and none for a game Games lists.

**Button row** (962-971). All buttons are disabled while busy.
- **"Scan"**: looks through the libraries again and asks each game's installer for its state. Tooltip (2.1.1): "Looks through the game folders again and asks each fix's installer how it is."
- **"Add Folder…"**: tooltip (2.1.1, the same on Settings' Add Folder…): "Adds a folder where MacGameFix looks for games: a Steam library, its steamapps/common folder, or a game folder that MacGameFix does not find by itself." It opens a folder picker (multiple folders allowed). Its message is "Choose a Steam library, its steamapps/common folder, or a game folder." (309-320). The chosen folders are saved and a scan runs. A library's own folder, or its `steamapps`, is saved and searched as its `steamapps/common` (`LibraryFolder.common`), so all three choices find the games.
- **A line in orange under the buttons**, in the NotProton and the CrossOver tab alike, after a scan in which a searched folder could not be searched, as Settings › Folders searched says of it (a disk not connected, a folder MacGameFix may not read, or a folder the user added that is not there; not a read-only disk, whose games are listed): "One folder could not be searched: see Settings › Folders searched." or "<n> folders could not be searched: …". It is shown as soon as a scan has looked at the folders, before it asks the installers of the games it found, together with what Settings › Folders searched says, and it is gone after a scan where every folder could be searched. It is kept apart from the status line at the bottom of the window, which the look for CrossOver installs writes in the same turn.
- The three below are the CrossOver tab's alone; they act on the rows selected in that tab only (`GamesView.scoped`).
- **"Select All"**: selects every row the current filter shows that can be selected.
- **"Install Selected"**: installs on the selected rows that are not already "Installed", and on an Installed one whose fix sits the other way (`Model.movesWay`: a fix with two ways that sits the other way from where the game is played, such as one in NotProton's plugins for a game played in CrossOver), which the install moves; it skips a selected row waiting for a recipe and any other blocked row (375). An Installed fix installed from the window only is skipped too (Ori's shaders compile for minutes): only its row's Install Again… installs it again, which the CrossOver tab does not have. Its keyboard shortcut is Return (968).
- **"Remove Selected"**: runs the installer with `--restore` on the selected rows that are not "Not installed" (375, 390). Tooltip (2.1.1; none until then): "Takes the fix out of each selected game, and stops keeping it." From 2.1.1 a kept game whose fix it took out is no longer kept (`Model.apply`, `setKept` with nothing declined): until then the agent's kept loop put the fix back at its next look. A removal that did not take leaves Keep as it was, and a game moved back to Games is not left out there.
  - A row waiting for a recipe can be selected for this alone (Core.swift:336): Cyberpunk 2077's installer then deletes the copies it kept for the game's earlier builds, and the row stays "No recipe for this build yet", which counts as done (397-398).
- After each run the app asks the installer again, and that answer decides the result. The selection is then cleared (394-404).

**Filter row**
- A segmented picker with hidden label "Show", options **"All" / "Fixed" / "Not fixed" / "All fixes"** (907-909, 975-980). It resets to "All" every time the window opens (904).
  - "Fixed" shows Installed, Older build (Newer fix ready), Half installed and Needs repair.
  - "Not fixed" shows Not installed, Cannot be fixed here, No recipe for this build yet and Cannot be installed here (925).
  - "All fixes" adds the catalog's games that are not on this Mac (933-937), and the NotProton games here that play without their fix ("Not needed here"), which no other filter lists (`GameRowWords.shows`; the user, 2026-12-09: someone looking for RESIDENT EVIL 2 finds it there; from 2026-12-08 they were listed nowhere).
- In Games only, a search field beside the picker, with the prompt **"Search games"** (2.1.1, from eliamarinen's PR 354; tooltip "Shows the games whose name has these letters, under the filter chosen."). It keeps the games whose name has what is typed, in any case and with any accents (`GameRowWords.named`), inside the same rule as the filter (`GamesView.shows`): the rows, the count and, under All fixes, the games not on this Mac follow it, and a selected row it hides is let go. While it holds text, an **xmark** button beside it clears it (tooltip "Clear the search"). The CrossOver tab has no search: its Select All and Remove Selected act on its rows, and the tab is as it was. The search is not kept when the window closes.
- A toggle **"Needs you (<n>)"**, with the tooltip "Shows only the games that need you: a kept fix that failed, or a fix installed by hand that needs installing again." (981-984; until 2026-12-09 "Only the marked games to review (<n>)", until 2.1.1 "Only the games that need you (<n>)", which took two lines at 720 pt beside the search).
  - It only appears when some game needs the user: a kept game the agent reported "Failed", "Folder not found" or "Cannot be installed here" (MenuBar.swift:31), or, since 2026-12-09, a fix installed from the window only that the agent found needing installing again (`KeptLine.byHand`, the menu bar's "Needs you: <game>…"), until its row reads Installed again. While it is on it stays in sight, and it goes off by itself once no game is left to review (a fix installed by hand put back in this window, or the agent's next pass), so the list is never left empty with nothing to turn it off (`Model.reviewStays`; before that review, 2026-12-09, it stayed on with "No game here." and no toggle until the window was opened again).
  - When on, only those games are listed.
  - It is already on when the window was opened from the menu bar's "<n> to review…" item or a "Needs you: <game>…" item (`--review`, MacGameFix.swift:56).
  - A game whose folder is gone has no row, so in practice the kept games here are the "Failed" ones, beside the fixes installed by hand that need installing again ("Compile again", "Needs a new Live Editor", "Update ready"). This is my inference from the code.
  - `--games-rows --review` adds a line for the tests: "review | Needs you (<n>) | on | <the games listed>", or "review | no toggle | off" once none is left.
- A count: "<n> fix(es), <m> of their games here" under All fixes, otherwise "<shown> game(s)" (`GamesView.count`). Both count only the games the search keeps. In the CrossOver tab it is on the right of this line; in Games it is under the table, on the right, while the list has a row (2.1.1: with the search, this line would need about 797 pt under All fixes, and the window's least width leaves 688).

**Empty state** (`GamesView.emptyLine`; 2.1.1, from eliamarinen's PR 354)
- One of these lines, the first that holds:
  - "Looking…" while busy
  - in the CrossOver tab with no game played in CrossOver, the line above
  - "No supported game found yet." when no games were found
  - with a search: "No game matches "<search>" under this filter." with a filter other than All, "No game matches "<search>" among the games that need you." under All with Needs you on, otherwise "No game matches "<search>"."
  - with Needs you on: "No game needs you." under All, else "No game that needs you is under <filter>."
  - "No game is fixed yet." under Fixed (until 2.1.1 followed by "Not fixed shows the supported games found.")
  - "No game here is missing its fix." under Not fixed
  - "No game here." otherwise
- Below it, when a filter, Needs you or a search left the list empty, the tab has games found and the app is not busy: the button **"Show All Games"**, which sets the filter to All (All fixes when every game of the tab plays without its fix, which All does not list), clears the search and turns Needs you off, so a game always comes back (`GamesView.allFilter`, `narrowed`). Tooltip: "Shows every game found in this tab, with no search and not only the games that need you." In both tabs. Needs you is one switch for both tabs, so the button turns it off in the other tab too. A tab with no game of its own, such as the CrossOver tab with no game played in CrossOver, has no button.
- Below that: "Supported: <every game name>".

**Table columns** (1008-1043). The CrossOver tab's table allows several rows to be selected; Games keeps one at most since 2.1.1 (below). Any row that is not blocked can be selected (2026-12-09), so the CrossOver tab's It Works…, Works Without the Fix…, Prefix and Diagnostics work for every game, and in Games a row that can be selected can report from its menus (below); from 2026-12-08 to 2026-12-09 only a fix installed from the window only could be, and clicking any other NotProton row did nothing. A row that is blocked can never be selected, except one waiting for a recipe (Core.swift `Hit.selectable`). Opening a tab lets go of the rows selected in the other tab.

| Column | Content | Tooltip |
|---|---|---|
| "Game" | Name in bold, with an orange capsule "Testing" for a fix being tested ("WIP" where the catalog says so); symptom below; in Games, then the rows line, the "Last: …" line and the fix's logs (below) | The folder path, a blank line, then the game's "why" text (1015). The Testing capsule has its own (2.1.1, `GameRowWords.testingHelp`), by how the row's fix goes in: "Being tested: nobody has validated this fix yet. " then, in the CrossOver tab, "Install Selected installs it, and Keep keeps it in."; for a fix installed from the window only, "You install it with its row's button."; for one the agent does not take up by itself (`Agent.adoptable`: no plugin way), "Only its Keep installs it: turn it on."; for one it takes up, "MacGameFix installs it and keeps it in by itself, as its Keep says."; for a game not on this Mac, "Nothing goes in until the game is on this Mac."; then " Say how it went with It Works… or Report." The first 2.1.1 text promised every testing fix an install by itself, which three of the four did not get. |
| "Requires" | The requirement note, or "—" | The same note |
| "Status" | The status cell below, or "Not on this Mac" for catalog-only rows. In Games, the row's ⋯ menu at the right of the state (below) | — |
| "Keep" | In Games a small switch (2.1.1), in the CrossOver tab a checkbox; a hand (SF Symbol `hand.raised`, grey) for a fix installed from the window only | Games: by state (`GameRowWords.keepHelp`, below). The CrossOver tab: "Keep it applied: put it back after a game update. Remove Selected turns it off." (2.1.1; until then without the second sentence); the hand's: "You install this one yourself: " followed by the installer's reason |
| "Goes into" | The place cell below, or "—" | See below |

Ideal widths (2.1.1): Game 160, Requires 110, Status 150 (wider so its orange lines are not cut after three lines), Keep 44, Goes into 135 pt (so "NotProton's plugins" is not cut): 599 pt, 684 pt with the 17 pt the table puts beside each column, against the 688 pt inside the window's least width (720 pt). The minimums add up to 559 pt (644 pt). In 2.1.0 the ideal widths came to 729 pt with the spacing, and Goes into was cut at 720 pt.

- **The rows line** under a NotProton game's symptom, for a game Steam lists (`GameRowWords.rowsLine`, `Model.rowsOn`): "On: " and the names of MacGameFix's rows switched on for it in its Steam launch options, in the accent colour, or, for a fix that goes in with rows (`Game.hasRows` or the plugin way), "No row of MacGameFix's is on for it in NotProton" in grey, with no period, as the "On: " form. Any other game with none on has no line (2.1.1; until then every such game read "No row of MacGameFix's on in NotProton", which looked like a fault where no row is expected). Tooltip: "MacGameFix's rows switched on for the game in its Steam launch options, which NotProton's options for the game write." `--games-rows` prints `rows line | <game> | <line>`, or `no line`.
- **Requires** notes are built from these parts (Core.swift:209-232): "runs on DXMT/D3DMetal/DXVK", "needs D3DMetal <v>" or "needs D3DMetal <v> or <v2>", "its videos need <CrossOver>, which ships their codec", "not needed on D3DMetal <v> or later; kept for earlier ones", "needs <CrossOver>; stable CrossOver 26.3 needed MacGameVideoFix's engine, now archived", and for a fix that changes a macOS game's app, first, "macOS app; changes its executable" (Core.swift:211).
- **Keep** switch in Games (2.1.1, the user, 2026-12-14; `GameRowWords.keepOn`, `Model.setKeepSwitch`):
  - It reads on for a kept game and, with the Game fixes entry installed and the agent on, for every game the agent takes up at its next pass, with `Agent.adoptFound`'s own conditions: not turned off by the person, a fix NotProton's Game fix row loads (`Agent.adoptable`), a row Keep can be turned on for (`Hit.keepable`), the prefix there for a fix that needs one, and either a fix the agent keeps with nothing run (in place and not beside the game, not needed, waiting for a recipe) or one NotProton's plugins can load here. It reads off where the person turned it off, where the row is blocked, and where the agent or the entry is missing. Nothing ticks itself after the agent's pass any more.
  - Turning it on keeps the game (`Model.setKept`), as the checkbox did, with the time it was turned on (`KeptGame.since`, 2.1.1): the agent's next pass, within two minutes, looks at the game even if nothing changed (until then a game kept again after Remove Fix… waited for a change or the six-hour recheck). For a fix that changes a macOS game's app (Cyberpunk 2077) it asks first, with the Keep form of alert L, and Cancel leaves it off. Turning it off a fix with something in place (`GameRowWords.removableByItself`) goes through Remove Fix… (`Model.removeByItself`) with its one alert, "Remove the fix?" with **"Remove"** and **"Cancel"**, or **"Quit Steam and Remove"** and **"Cancel"** where Steam quits first; a macOS game that is open gets alert Q and a game running in Wine alert O. On Cancel, or a refused removal, the switch reads on again. With nothing it can take out, it just turns off (declined); turned off while the agent installs the game's fix, the agent takes the fix out again once it is in (`Agent.adoptFound`). The 2.1.0 choice "stop keeping it, but leave it installed" is gone from Games.
  - Its accessibility label is "Keep the fix for <game>" (the CrossOver tab's checkbox has the same one).
  - Its tooltip says what turning it on or off does for this game, true for its state (`GameRowWords.keepHelp`; the review of 2026-12-14). "Turning it off" ends with " Turning it off takes the fix out, after asking." where a fix is in place, " Turning it off leaves the game out." otherwise.
    - Off and blocked: "Keep cannot be turned on for this game: its Status says why."
    - A fix in place where NotProton's plugins cannot load it (the agent cannot put it back after an update): "A game update can take this fix out, and MacGameFix cannot put it back here." and, off, " Turning it on does not change that."
    - On: "MacGameFix keeps this fix in after game updates." with a fix in place, "MacGameFix puts this fix in by itself when it can, and keeps it in." without; with the agent off, "MacGameFix keeps this fix in after game updates once Run from the menu bar is on." and "MacGameFix puts this fix in and keeps it in once Run from the menu bar is on.".
    - Off with a fix in place: "The fix stays, but a game update can take it out. Turning it on keeps it in." (" … keeps it in once Run from the menu bar is on." with the agent off).
    - Off with nothing in place, turned off by the person: "MacGameFix leaves this game out. " followed by "Turning it on puts its fix in when it can, and keeps it in." (with the agent off, "Turning it on puts its fix in once Run from the menu bar is on."); for one of the four fixes only Keep installs: "Only Keep installs this fix. " followed by the same.
    - Off only because the entry or the agent is missing: "Installing Game fixes puts this fix in. Turning Keep on puts it in without Game fixes, and keeps it in." (" … without Game fixes once Run from the menu bar is on." with the agent off too); with the entry installed and the agent off, "MacGameFix takes this game up once Run from the menu bar is on. Turning it on now does the same."
  - Known gaps: the menu bar counts only the games kept already ("Keeping N fixes applied"), so right after Game fixes goes in, Games shows more switches on than the menu counts, until the agent's next pass; the four fixes that do not go into NotProton's plugins (Cyberpunk 2077, F1 25, Need for Speed Unbound, Red Dead Redemption 2) read off when Steam installs the game after the entry, and are turned on by hand; a kept game that is blocked or waits for a recipe, with something of an earlier fix left, turns off with no alert, and what is left stays.
- **Keep** checkbox (the CrossOver tab):
  - Checking it saves the game, its folder and its chosen prefixes for the agent (147-158).
  - It is disabled when the row is blocked or the app is busy, except for a row waiting for a recipe: that one can be kept, and the agent installs its fix when a recipe arrives (1033; Core.swift:331). A row already kept can always be unchecked, blocked or not.
  - Checking it on a fix that changes a macOS game's app (Cyberpunk 2077) asks first, with the Keep form of alert L; Cancel leaves it unchecked (147-150).
  - A fix installed from the window only (games.json's `byHand` table, the installer's `MGVF-BY-HAND` line; today EA SPORTS FC 27, with the testing switch on, and Ori and the Will of the Wisps) has no checkbox: a grey hand (`hand.raised`), its accessibility label "By hand", its tooltip "You install this one yourself: " followed by the installer's reason. Until 2026-12-09 it was a greyed checkbox with the tooltip "Installed from here only. " and the reason. The agent never installs such a game, even if it is in the kept list; from 2026-12-09 it asks its installer --status alone and says when it needs installing again (section 5, "Each fix installed from the window only").
  - With the agent off, the line under a NotProton game's status says so (see the status cell).

**Status cell** (`GameStatusCell`, 1071-1095), top to bottom:
1. The state, in colour (Core.swift:254-276). In Games (NotProton) some read differently (`GameRowWords.label`; `FixState.label` stays the same everywhere else): an older build of a fix that goes in by itself reads **"Newer fix ready"** in blue, not "Older build: install to update", which the CrossOver tab keeps; a game that plays without its fix reads "Not needed here" in grey; and a game waiting for its first start reads "Not installed" (its installer cannot be asked yet; it read "…"). A fix installed from the window only reads what the person has to do (since 2026-12-09):
   - "broken": its catalog's word, from the installer's `# MGVF-BY-HAND-BROKEN:` line (games.json's `byHandBroken`), in orange: **"Compile again"** for Ori and the Will of the Wisps, **"Needs a new Live Editor"** for EA SPORTS FC 27 (whose installer answers "broken" since 2026-12-09, once FC27.exe changed after the Live Editor was chosen). Without the line, "Needs repair". Its button has the verb for it (below).
   - "outdated": **"Update ready"** in blue (FC 27's older play script), not "Older build: install to update".
   - "blocked": "Cannot be installed here" in orange, not red: the person ends each such case. Where the installer's reason is the window's own first-start sentence ("Start the game once from Steam for macOS with NotProton, then Scan again.", Ori never started with NotProton), the state reads "Not installed", as the window's own first-start rows do.

   | State | Colour |
   |---|---|
   | "…" | grey |
   | "Installed" | green |
   | "Older build: install to update" | blue |
   | "Not installed" | grey |
   | "Half installed" | orange |
   | "Needs repair" | orange |
   | "Cannot be fixed here" | red |
   | "No recipe for this build yet" | grey (Cyberpunk 2077 on a game build its catalog has no recipe for) |
   | "Cannot be installed here" | red (Cyberpunk 2077: an executable changed outside MacGameFix that no recipe row was made from, or an M1 or M2 Mac) |

   - For a fix installed from the window only, in Games, its own small bordered button under the state (`GameRowWords.button`; bordered since 2026-12-09, as a plain button in a table row draws as grey text that reads as a label), with its catalog's verbs (the installer's `# MGVF-BY-HAND-BUTTONS: <not installed> | <installed> [| <to do again>]`, games.json's `byHandButtons`, since 2026-12-09):
     - Ori and the Will of the Wisps: **"Compile Shaders…"** when it is not installed, **"Compile Again…"** once anything of it is in place.
     - EA SPORTS FC 27: **"Choose Live Editor…"** when it is not installed, **"Choose New Live Editor…"** for "Needs a new Live Editor", **"Install Again…"** for the rest (installed or half).
     - For "Needs a new Live Editor", under the line below the state, a second small button from the installer's `# MGVF-BY-HAND-PAGE: <button> | <url>` (games.json's `byHandPage`, since 2026-12-09; `GameRowWords.page`): **"Live Editor's Page"**, which opens https://github.com/xAranaktu/FC-27-Live-Editor in the browser (tooltip: the address). Not tied to busy. No other state has it.
     - Without the line: **"Install…"** and **"Install Again…"**.
     - **"Update"** for an older build ("Update ready"), for every such fix.

     It installs that game alone (`Model.installByHand`, then `apply`), Installed included, after the checks and the alert of section 3, P to S. Update asks nothing and passes `MGVF_UPDATE=1` and, for FC 27, `MGVF_LIVE_EDITOR=keep`: MacGameFix's newer parts go in and the Live Editor in use stays. Its tooltip is the installer's reason (`MGVF-BY-HAND`). There is none while a blocker says what is missing first, nor in the CrossOver tab. Disabled while busy.
   - For a fix that goes in by itself, in Games, the same small bordered button once it is in place but not right (`GameRowWords.button`, since 2026-12-09; the user: Red Dead Redemption 2 read "Half installed" with nothing to click): **"Install Again"** for half or needing repair, **"Update"** for an older build. Not installed, it has none: it goes in by itself (Keep, the agent). None either for a fix in NotProton's plugins that they cannot load here (`GameRowWords.againCan`): its installer refuses it; one beside the game there goes in again beside it. It goes through `Model.installByHand` too, but its catalog has no alert or folder, so only the running game and Steam are looked at; `MGVF_UPDATE` is not passed. A fix that writes launch options itself rather than by NotProton's Game fix row (Red Dead Redemption 2's; `GameRowWords.closedSteamOnly`) is asked about Steam as one installed from the window only: with its launch options to write, Quit Steam and Install or Cancel, since its installer refuses with Steam open. Tooltip: "Puts the fix in again now, for this game alone."
   - Under that button, for such a fix not installed yet and not blocked, a grey line from the installer's `# MGVF-BY-HAND-LINE:` (games.json's `byHandLine`, since 2026-12-09): Ori and the Will of the Wisps "Stops the hitching when something new comes on screen. Takes 5 to 30 minutes; the Mac works hard."; EA SPORTS FC 27 "Needs your own Live Editor folder." Shown whole, never cut short.
2. In orange, what went wrong in the last install or removal from the window (`GameRowWords.failure`; until 2026-12-09 "Failed — see the log" or "Did not take — see the log"), up to three lines:
   - the installer exited with an error: its first `error:` line, without "error: " and with a capital first, followed by the indented lines that go on from it (three at most; what to do is often there), as one sentence. For example "NotProton has not started Ori and the Will of the Wisps on this Mac with a Rosetta runner. Start the game once with NotProton, close it, and install again. …";
   - it exited with an error and wrote no `error:` line: its last line that is not indented (Steam's launch options refuse so: "Quit Steam first: …");
   - it wrote nothing at all: "It stopped without saying why.";
   - it exited well but the fix is not as asked: "It ran, but the fix is not in place." (install) or "It ran, but the fix is still in place." (removal).

   - the person pressed Stop (the window's own flag, not the exit code): **"Stopped. Nothing was changed."** in grey, not orange, and no Show Details… under it: nothing went wrong (since 2026-12-09).

   Below it, except after a Stop, a link-style **"Show Details…"** opens the sheet **What happened** (`WhatHappenedSheet`): the title "<game>: what happened", the same line in orange, every line that run wrote in a monospaced, selectable box ("The installer wrote nothing." when there were none), and **"Copy"** (the lines to the clipboard), **"Report on GitHub…"** (GitHub's new-issue page filled in with the game, that line, MacGameFix's and the catalog's versions, macOS and the lines, the issue's title and its "What happened" (that line) included, without the home folder or the user's names (the line under the row keeps them); tooltip "Opens a new issue on GitHub with these lines filled in. Nothing is sent until you submit it.") and **"Done"** (Return). The line and its lines stay until the next Scan.
3. In red, why the row is blocked (Core.swift:302-326). In Games, not for a game that plays without its fix: that one has its line instead. Shown with a capital first, unless its first word has capitals of its own ("macOS …").
   - "The installer found nothing in this folder for the fix to ride on."; since 2026-12-12 its "Why:" reason where it gives one, and "The installer stopped before it could check the fix here." where its `--status` stopped on an "error:" line (Forza Horizon 6's prefix naming a runner NotProton had replaced).
   - "Start the game once from Steam for macOS with NotProton, then Scan again." in **orange** since 2026-12-09, not red: the person ends it by playing (a NotProton game whose fix needs the prefix NotProton makes at its first start; until 2026-12-08 "No prefix for this game was found. Run it once with NotProton or CrossOver, then Scan again.", and a bottle whose Steam listed the library was offered instead). The window looks for that prefix again, and asks the installer, each time it comes back to the front.
   - "Choose at least one place for its DLLs." (NINJA GAIDEN 3) or "Choose at least one place for its registry keys."
   - "MacGameFix waits for a recipe for the game's build <version> (<build>); a catalog update brings it.", or "… for the game's new build; …" when the installer named no build (Core.swift:306-309); Cyberpunk 2077, Need for Speed Unbound and Forza Horizon 6 give no "Why:" for a plain missing recipe, so this shows. An installer that says why on a "Why:" line has its reason shown instead (since 2026-12-09), in the person's words and only for a recipe a catalog brings: Forza Horizon 6 in a bottle or runner whose advapi32.dll its Xbox sign-in fix was not built for, "MacGameFix has no Xbox sign-in fix yet for this version of CrossOver; a catalog update brings it." This one is grey, not red (1083), leaves Keep available, and the row can still be selected for Remove. The installer answers this only when its catalog has no row for the game's build.
   - For "Cannot be installed here" of a fix installed from the window only, in orange (since 2026-12-09), the installer's reason:
     - Ori and the Will of the Wisps, with nothing compiled yet: "Start the game once from Steam for macOS with NotProton, then Scan again." (NotProton never started the game, so it has no runner of the game's; the state reads "Not installed") or "NotProton's runner for this game has no D3DMetal: choose a D3DMetal runner for it in NotProton, start the game once, then Scan again." Before 2026-12-09 both read "Not installed", and the install failed after the click. Disk space and a running game change by the minute, so they are not said here but when the button is clicked (section 3, Q and R). Shaders compiled before the runner went away read "Compile again" instead, with what changed, and keep Remove Fix….
     - EA SPORTS FC 27 (before 2026-12-09 "No recipe for this build yet" with "… a catalog update brings it.", which no catalog does): "Needs NotProton's runner for CrossOver Preview 41303 on Rosetta; the game runs on the one for CrossOver <build> (<Rosetta or FEX>). Choose the Rosetta 41303 runner for the game in NotProton, start the game once, then Scan again." (`<build>` without its "-fex"), "The game runs in a CrossOver bottle, and this works only with NotProton." and, from a terminal with no prefix, "Start the game once from Steam for macOS with NotProton, then Scan again."
   - For "Cannot be installed here" of F1 25 and Red Dead Redemption 2 (since 2026-12-09; before, "No recipe for this build yet", and the agent said a recipe would come): the same three sentences as EA SPORTS FC 27's.
   - For "Cannot be installed here", and for "Half installed" on a fix that changes a macOS game's app, the installer's own reason, from the "Why:" line of its `--status` (Core.swift:313-318). Cyberpunk 2077's are, with `<build>`, `<chip>` and the Steam sentence filled in: "This executable is not one the recipes for build <build> were made from. In Steam, Properties > Installed Files > Verify integrity of game files should put CD PROJEKT's back, then install here.", "The executable is patched, but not by MacGameFix: no copy of its original is kept. In Steam, … then install here.", "The executable is patched, and the copy MacGameFix kept for this build is not its original. In Steam, … then install here.", and "This Mac has an <chip>. Apple lists MetalFX denoised upscaling for M3 and later, and the game does not ask, so it would offer an option this Mac cannot run." Without a "Why:" line the app says "The installer cannot install the fix here." or "The executable was patched outside MacGameFix; nothing can be installed or removed here."
   - Under "Half installed", the fix to do again ("Compile again", "Needs repair") and an older build, when no blocker shows: the installer's reason from the "Why:" line of its `--status` (`GameRowWords.why`), with a capital first, in orange (grey for an older build). A fix in a prefix keeps it too (`Fixer.look` over its prefixes; until 2026-12-09 only the word was kept, and only "Half installed" showed a reason). A blocker that says the reason is never followed by it again. Ori and the Will of the Wisps' reasons for "Compile again" name what changed since the shaders were compiled, together in one sentence ("macOS and the game changed since the shaders were compiled."): macOS, the game, NotProton's runner, D3DMetal, MacGameFix's shader list (until 2026-12-09 "MacGameFix's list of the game's shaders"); after a game update the sentence goes on "Compiling again may not work until macprotips publish a shader list for the new version of the game." (since 2026-12-09); or "Something changed since the shaders were compiled." for a marker of an older form, and "The compiled shaders are gone from macOS's cache." EA SPORTS FC 27's "Needs a new Live Editor" (since 2026-12-09) shows its catalog's line instead of the installer's reason, from the installer's `# MGVF-BY-HAND-BROKEN-LINE:` (games.json's `byHandBrokenLine`), in orange and never cut short (since 2026-12-09 no reason of a fix installed from the window only is cut short, Ori and the Will of the Wisps' caveat included; the others keep three lines): "The game updated. Live Editor works only with the version it was made for: when its author has one for this update, download it and choose it here. Until then the game does not start with it." Its tooltip adds the installer's reason, "The game updated since your Live Editor was installed" (and what else is missing, after "; "). EA SPORTS FC 27's other reasons: under "Update ready" "MacGameFix has a newer play script for the game." in grey; under "Half installed" what is missing, such as "MacGameFix has no copy of your Live Editor; the play script is not in place". Every such reason says the problem alone, never "install again" (most rows have no Install; fixes/test-installers.sh checks it): for example "MacGameFix's Video codecs row plays this game's videos, so the fix is no longer needed" (under "Newer fix ready", a decoder fix still in place where the Video codecs row plays the videos), "The game's own dstoragecore.dll is back in its folder, so DirectStorage is on again" (NINJA GAIDEN 4), "A shader of the fix is missing from NotProton's plugins folder" (Marvel's Spider-Man 2) and "The fix is in place both ways, beside the game and in NotProton's plugins folder". Cyberpunk 2077's "Needs repair": "The executable is patched and its signature does not verify."
4. If the agent failed on a kept game: "In the background: <detail, or 'the fix did not take.'>" in orange. When there is a report link, a **"Report on GitHub…"** button follows, which opens the pre-filled issue (1085-1091). The Game cell's "Last: …" line is left out when it is this same failure (`GameRowWords.sameFailure`, 2.1.1): the failure is said once.
5. For a NotProton game whose fix goes in by itself, what happens next (`Model.nextLine`, `GameRowWords.next`; the user, 2026-12-09). Grey when MacGameFix does it or it waits, orange when it is the person's turn. Switching Keep on or off changes it at once. The first that applies:
   - Plays without its fix (state "notneeded", or a fix the D3DMetal of its tool makes unneeded): "Plays without a fix here." in grey; its tooltip is the installer's reason when it gives one.
   - A blocker (above) says why: nothing more.
   - Installed and kept: nothing. Installed, not kept, with the entry installed, the agent on, its Keep not turned off and a fix NotProton's Game fix row loads (the agent takes it up at its next pass): nothing, unless the fix sits beside the game where NotProton's plugins cannot load it, which the agent leaves alone. Any other installed one: "After a game update it is not put back."
   - Not installed, an older build, half or needing repair, with the Game fixes entry not installed, neither kept nor turned off: "Goes in once Game fixes is installed." ("The newer fix goes in once Game fixes is installed." for an older build, "Put right once Game fixes is installed." for half or needing repair), in grey, with no button: the sentence beside Scan says it once, in orange, with **"Open Improvements"** (2.1.1; until then every row said "Install Game fixes, in Improvements, to fix it." in orange). A kept game is not sent to Game fixes (the agent keeps it without the entry), nor one turned off (Game fixes leaves it out).
   - Not kept, its Keep not turned off, and a fix NotProton's plugins cannot load here (the installer's "plugin: no: <why>"): "NotProton's plugins cannot load this fix here: <why>." in orange. The agent says the same and does not take the game up.
   - Not kept, and either its Keep turned off or a fix the agent does not take up by itself (`Agent.adoptable`): "Turn Keep on to have it installed." in grey for one turned off, "Only Keep installs this one: turn it on." in grey for a fix that does not go into NotProton's plugins (2.1.1), whether the agent runs or not (in orange until 2026-12-13: turning it off, or Remove Fix…, is the person's choice, not something left to do). In place but not right (half, needing repair or an older build), where its own button puts it right: "Or turn Keep on to have it put right by itself." in grey. Likewise, not kept and with its own button, the two lines above and below are said as the other way, in grey: "Or install Game fixes, in Improvements, to have it put right by itself." and "Or turn on Run from the menu bar, in Settings, to have it put right by itself.", with their buttons.
   - The agent off: "Goes in once Run from the menu bar is on." ("The newer fix goes in once Run from the menu bar is on." for an older build, "Put right once Run from the menu bar is on." for half or needing repair), in grey, with no button: the sentence beside Scan says it once, in orange, with **"Open Settings"** (2.1.1).
   - Kept, or neither kept nor turned off with a fix NotProton's Game fix row loads, the same sentence (2.1.1): "Goes in by itself with the game closed, at times after Steam quits." (not installed), "The newer fix goes in by itself with the game closed, at times after Steam quits." (an older build), "Put right by itself with the game closed, at times after Steam quits." (half or needing repair). The agent's kept loop and `Agent.adoptFound` both wait for the game to close, and for Steam and NotProton's app to quit, unless the game's switches are in its launch options already: then its files go in with them open (since 2026-12-14). Until 2.1.1 a kept game read "MacGameFix puts it in by itself, with the game closed." and one not kept yet "Goes in by itself once Steam and NotProton are closed.".
- When the agent says what it did with a game (it posts the settings notification after a pass with something to say), the window asks that game's installer again, so the row changes without a Scan. While the window is busy (a Scan, an install), the game waits and its row is asked once that ends; an event the window read another way (Keep toggled, Settings opened) counts too. Each time the window comes back to the front, and nothing runs, it asks again the rows installed from the window only and those waiting for the game's first start.
- `--games-rows` prints the bar's sentence and, for each NotProton game, its state, blocker (with "grey", "orange" or "red"), the installer's reason under the state ("why: …", "why: orange: …"), line (for a fix installed from the window only, its `MGVF-BY-HAND-LINE`), button, Keep cell ("Keep on", "Keep off", or "Keep on (agent)" for a switch that reads on because the agent takes the game up before it is kept), Remove Fix… text, "menu Install Again" and the filters that list it, as the window shows them; the tests read it.

**While a fix is installed** (`RunningRow`, since 2026-12-09), under the game's name and symptom in the Game column (the Status column, about 170 pt, has no room), for the game whose installer runs:
- A small spinner and the step, from the installer's lines "[n/m] <what>" (`GameRowWords.step`): "Step <n> of <m>: <what>", with the words up to the first ":"; and, while the installer says how far it is, " — <p> %" after it and a bar under it (at most 220 pt) in place of the spinner. Before the first step, and all along for an installer that writes no steps (the CrossOver tab's): "Installing…", or "Removing…" for Remove Fix…. The installers' steps, in plain words since 2026-12-09:
  - Ori and the Will of the Wisps: "getting the shader tool (first time only)", "reading the game's shaders", "compiling the shaders", "putting them where the game reads them" (they were "macprotips' Ori Shader Warmer", "reading the shaders out of your copy of the game", "compiling", "putting the compiled shaders where the game reads them").
  - EA SPORTS FC 27: "copying your Live Editor" (or "keeping your Live Editor" when the one in use stays), "the play script", "setting up Steam's Play" (they were "your Live Editor", "the play script", "NotProton's rows and library, and Steam's launch options").
- **"Stop"**, small, for an install (never a removal) of a fix whose catalog names the last step a Stop ends with nothing changed (the installer's `# MGVF-BY-HAND-STOP: <n>`, games.json's `byHandStop`; Ori and the Will of the Wisps: 3). Not tied to busy: it is the one thing to do meanwhile. Tooltip "Stops it. Nothing the game reads is changed." It sends the installer a TERM; the step reads **"Stopping…"** until the installer ends (it may finish the command it is in), and the row then says "Stopped. Nothing was changed." in grey. Off from the step after (Ori's step 4), with the tooltip "It cannot stop now: this step puts the fix in place.", and off while it waits.
- **"Waiting for another install to finish…"** with a spinner while the menu bar's agent, or another window, runs an installer (the lock they share); Stop is off then. Until 2026-12-09 the row said nothing, and the status line said "Installing…" all the while.
- After 30 seconds, in grey: "You can close the window: MacGameFix keeps going and says when it is done. Click its Dock icon to see it again."
- After a minute with no new step and no progress, in grey, above it: "Still working: a step can go quiet for a few minutes." (Ori's compiler can pause for minutes, and its installer restarts it after five.)
- `--install-step`, `--can-stop`, `--running-lines` and `--install-run` print these for the tests.

**"Goes into" cell** (`GamePrefixCell`, 1100-1133)
- Fix that changes a macOS game's app (Cyberpunk 2077): "Its app", with the tooltip "Changes the game's executable and signs it again ad hoc; the original is kept in MacGameFix's app-backup folder." (1111-1113).
- A NotProton game whose fix NotProton's Game fix row loads: "NotProton's plugins". Its tooltip says what the plugins do ("NotProton loads the fix into the game: nothing goes into the game's folder, so a file verification or a game update in Steam leaves the fix alone.", or for a fix into the prefix "The fix's DLLs stay in NotProton's plugins: …"), then, for a fix in place the other way, " It is installed in the game's folder now" (or "in the game's prefix") followed by what moves it (`Model.whatMoves`), and "NotProton's plugins cannot be used here: <why>." where they cannot.
  - Under it, for a fix in place beside the game (or in its prefix): "Now beside the game" (or "Now in its prefix") followed by what moves it, named as what really does it (`GameRowWords.whatMoves`, 2.1.1): "; <the row's button> moves it" (a fix installed from the window only, such as "; Install Again… moves it"), "; turning Keep on moves it" (the game's Keep turned off), "; MacGameFix moves it by itself" (a kept game, with the entry or without it; or the entry installed and the agent takes it up), "; installing Game fixes, in Improvements, moves it" (neither, with the Game fixes entry not installed), or nothing where the plugins cannot load the fix here. MacGameFix moves it only while the agent runs: with Run from the menu bar off, the two that wait for the agent end " once Run from the menu bar is on", and the kept game's reads "; MacGameFix moves it once Run from the menu bar is on". The line takes up to five lines (`lineLimit(5)`; at the column's 125 pt least width, less its padding, the longest takes four or five) and has the whole line as its tooltip (2.1.1; with two lines, the first 2.1.1 build cut off the agent's ending). Until 2.1.1: "; Install moves it", "; turn Keep on, and MacGameFix moves it" and "; Game fixes, in Improvements › NotProton plugins, moves it", and "MacGameFix moves it by itself" with the agent off too. `--games-rows` prints `moves | <game> | <what>`.
  - Then, where the plugins cannot load it: "No plugins: <cause>", the whole reason in its tooltip.
- A game played in CrossOver whose fix goes beside the game: "Beside the game" (see the CrossOver tab above).
- A game in the CrossOver tab that works only with NotProton: "—", unless part of its fix is still in place (see the CrossOver tab above).
- Fix that needs no prefix: "Its folder".
  - The code also has an "Its prefix" branch for a game that is in-prefix but needs no prefix. It is probably unreachable, since NG3 needs a prefix. I can't confirm that without games.json.
- Zero or one prefix: plain text with the prefix name or "—".
  - Tooltip: "Registry keys go into <place or 'no prefix found'>." For NG3 it starts "Its DLLs and overrides go into" (Core.swift:186).
- Several prefixes: a **menu** with one checkable item per prefix (1120-1132). Since 2026-12-08 a NotProton game is offered only its Steam Play prefixes and a CrossOver game only its bottles (`Game.places`), so the menu shows for a game with two Steam Play prefixes, or for removing a fix an earlier MacGameFix put into two bottles.
  - Label: "Choose…", the single chosen name, or "<n> places".
  - Tooltip: "<Registry keys go into / Its DLLs and overrides go into>: <names or 'none chosen'>."
  - Checking or unchecking a prefix asks the installer again. If the game is kept, the new set is saved for the agent (164-178).
- Prefix names (Core.swift:243-248): "Steam Play prefix (<appid>)" and "CrossOver bottle “<name>”". Two bottles with the same name get " (<parent>/<root>)" appended (1104-1108).

**Each row's ⋯ menu, in Games** (`GameRowMenu`, `GameRowMenuButton`, `GameRowWords.rowItems`; 2.1.1, from eliamarinen's PR 354)
- An `ellipsis.circle` button at the right of the state, in the Status cell, on every row that is a game found (not on "Not on this Mac" rows). It sits in a cell both tabs have so that the CrossOver tab gets no empty column, since an `if` between a Table's columns needs macOS 14.4. Accessibility label "More actions for <game>"; tooltip "More actions for <game>. A right click on the row opens the same menu." Games keeps one selected row at most (a Cmd-click keeps the row clicked, Cmd-A or a Shift-click the first row of those it adds), so a right click always opens the menu of the row clicked; the CrossOver tab still allows several.
- The row's context menu in Games shows the same menu, from the same view. The CrossOver tab's context menu is as it was: the prefix's items alone.
- Its items, in this order, with a divider between the three groups; each is disabled while busy:
  - **"Remove Fix…"** for a fix installed from the window only with something of it in place, **"Install Again"**, **"Install Now"** and **"Remove Fix…"** for a fix that goes in by itself, each where it applies (below);
  - **"Run a Program in This Game's Prefix…"** and **"Run <file name> Again"** for a game with a Steam Play prefix (below);
  - **"It Works…"** and **"Works Without the Fix…"**, always there, greyed where the row cannot report, and **"FH6 Diagnostics"** for Forza Horizon 6, a submenu with **"Enable HUD and Counters"** and **"Disable HUD and Counters"**, greyed where its row cannot be selected (tooltip "For the next FH6 launch. Quit Steam first so its settings can be saved safely.").
- A row reports with no selecting first, by 2.1.0's rule for the buttons under the table on that row (`GameRowWords.canReport`: `FixReport.target([hit].filter(\.selectable), kind:)`): It Works… needs the state "Installed", Works Without the Fix… "Not installed", and a row that cannot be selected reports neither (a game waiting for its first start, or one whose fix NotProton's plugins cannot load here).
  - It Works…'s tooltip: "For a game whose fix is installed: saves its fix report and opens a new issue on GitHub that says the fix works, for the list of verified games, with the game, the versions and the fix's own log filled in, and where it runs when its folder shows it."
  - Works Without the Fix…'s tooltip: "For a game whose fix is not installed: saves its fix report and opens a new issue on GitHub that says the game works without the fix, with the game and the versions filled in. Remove the fix and play the moment it was for first."
  - Either then works as the buttons below do: `--status` first, the Save panel, then the form.
- `--games-rows` prints the menu of each game after every row's line: "row menu | <game> | <item> | <item> …", with " (greyed)" after an item that cannot act on the row.
- Until 2.1.1 Games had the reports, Prefix and FH6's Diagnostics under the table, for the one selected game, and its context menu had neither the reports nor Diagnostics.

**Under the table, in the CrossOver tab: It Works… and Works Without the Fix…** (1047-1064). Games has no such bar since 2.1.1: its rows' menus replace it.
- On the left, in small grey text: "Played a game? Select it to report that its fix works, or that it works without it."
- **"It Works…"**: enabled when exactly one row is selected, its state is "Installed", and the app is not busy (740-742, 1054-1055). The rule is `FixReport.target` (Probe.swift:702-712), which the command-line flags below apply too.
  - Tooltip: "For one selected game whose fix is installed: saves its fix report and opens a new issue on GitHub that says the fix works, for the list of verified games, with the game, the versions and the fix's own log filled in, and where it runs when its folder shows it."
- **"Works Without the Fix…"**: enabled when exactly one row is selected, its state is "Not installed", and the app is not busy (1059-1060). A row under All fixes that is "Not on this Mac" cannot be selected, so it never enables either button.
  - Tooltip: "For one selected game whose fix is not installed: saves its fix report and opens a new issue on GitHub that says the game works without the fix, with the game and the versions filled in. Remove the fix and play the moment it was for first."
- Either button runs the game's installer with `--status` (once per chosen prefix for a fix that needs one), reads the game folder as the Report tab does, then opens the Save panel (section 3, E) and, once the file is saved, the form in the browser (749-771). Cancel in the Save panel opens no form. When that `--status` gives another state than the one the button needs (a game update took the fix away, or the agent put it back, since the row was last read), nothing is saved and no form opens: the row takes the new state, which turns the button off, and the status line says why (760-767).
- They sit under the table rather than in the button row: the comment at 1047-1049 gives the measured widths (seven buttons about 790 pt against the 688 pt the window's least width leaves).

**A program in a game's prefix: the "Prefix" menu and the row's context menu** (PrefixRunner.swift; `Model.runInPrefix`, `PrefixRunItems`, `PrefixRunMenu`)
- In Games, the items of the row's ⋯ menu and its context menu, for a game with a Steam Play prefix (`steamapps/compatdata/<appid>/pfx`), even one that cannot be selected.
- In the CrossOver tab, under the table, before "It Works…": a **"Prefix"** menu when exactly one row is selected and that game has a Steam Play prefix. Tooltip: "Run a Windows program, such as a mod installer or a mod manager, in <game>'s NotProton prefix." The same items are in the row's context menu there.
- In Games, a fix installed from the window only with something of it in place also has **"Remove Fix…"** in its ⋯ menu and its context menu, first, whatever its prefix (until 2026-12-09 Remove Selected took it out, and the menu showed only with a prefix). It opens the alert "Remove the fix?" (section 3, M). Disabled while busy.
- In Games, a fix that goes in by itself and is installed has **"Install Again"** in its ⋯ menu and its context menu (`GameRowWords.installAgain`, since 2026-12-09), whatever its Keep: it puts the fix in again now, as its row's button does for one not right (the same checks, then `apply` with `again`), the way it is in where NotProton's plugins cannot load it here, and not at all for one in the plugins there. Disabled while busy.
- In Games, a fix that goes in by itself with something of it in place and no blocker has **"Remove Fix…"** in its ⋯ menu and its context menu (`GameRowWords.removableByItself`, `Model.removeByItself`, since 2026-12-13; before, Games had no way to take one out). A macOS game that is open gets "Close <game> first" (alert Q); with a game running in Wine, alert O; with Steam open and a fix in NotProton's rows, the alert offers **"Quit Steam and Remove"** and **"Cancel"**, otherwise **"Remove"** and **"Cancel"**. Its text (`GameRowWords.removeByItselfText`): "MacGameFix takes its fix out, and leaves the game without it until you turn its Keep on or choose Install Now in the row's ⋯ menu or its right-click menu.", or, for a fix in place where NotProton's plugins cannot load it (a FEX tool: Keep is greyed and Install Now not offered once it is out), "MacGameFix takes its fix out, and cannot put it back here while NotProton's plugins cannot load it." (until 2.1.1 "… until you choose Install Now or turn its Keep on.", which did not say where Install Now is). On Remove, its Keep goes off and the game is declined (`AutoSettings.keepDeclined`), then `apply` removes it: neither the agent, a catalog, a NotProton update, an update of the plugins nor installing the Game fixes entry again puts it back (the kept loop reads the settings again before it installs). From 2.1.1 the Keep switch turned off takes the same way. Until 2.1.1, installing the Game fixes entry with its own Install asked for every game's fix and did.
- In Games, a fix that goes in by itself, not in place, whose Keep the person turned off (Remove Fix… does), has **"Install Now"** in its ⋯ menu and its context menu (`GameRowWords.installNow`): Keep goes on (a macOS game's app is asked about once, there), then the same way as Install Again. A fix never turned off goes in by Game fixes and the agent and has no Install Now.
- **"Run a Program in This Game's Prefix…"**: an Open panel limited to exe, msi, bat and cmd, opening in the folder of the program last run for the game, else in the game's folder; prompt "Run", message "Choose a Windows program (exe, msi, bat or cmd) to run in <game>'s prefix, with the runner the game uses." Tooltip: "Runs a Windows program, such as a mod installer or a mod manager, inside this game's NotProton prefix with the runner the game uses. Quit the game first."
- **"Run <file name> Again"**: when a program was started for the game before and is still there; its tooltip is the program's path.
- Both are disabled while the app is busy. CrossOver bottles get neither: running a program in one goes through CrossOver's own launcher.
- The status line: "Started <file> in the game's prefix, with CrossOver <build> (FEX|Rosetta)." Or, nothing started: "<game>: <why>", one of: "The game has no prefix yet. Start it once from Steam first."; "MacGameFix cannot tell which NotProton runner this game uses. Start it once from Steam with NotProton first."; "The game's runner (CrossOver build <build>) is not in NotProton's runners. Start the game once from Steam, or set its tool up again in NotProton."; "NotProton is setting the game's prefix up. Wait for it, or quit the game first."; "The game, or another program, is running in this prefix. Quit it first."; "<file> is not a Windows program. Pick an exe, msi, bat or cmd file."; "<file> is no longer at <folder>." The same line goes to Settings › Log.
- The runner: the game's tool in Steam's `config/config.vdf` (CompatToolMapping, the game's own, else "0", Steam's default), whose `compatibilitytools.d/<tool>/build` and `flavor` name NotProton's `runners/crossover-<build>/CrossOver` and FEX's or Rosetta's loader and wineserver; a tool that says neither falls back to the prefix's `notproton-build` and the machine of its `ntdll.dll`. The environment is NotProton's Run Program…'s: CX_ROOT, CX_HOME, WINELOADER, WINESERVER, WINEDLLPATH, WINEPREFIX, WINEMSYNC (the prefix's `notproton-msync`), PATH; the program starts in its own folder; an msi goes through `msiexec /i`.
- What a run printed goes to `~/Library/Application Support/MacGameFix/prefix-runs/<appid>.log`; the program last started per game is in `prefix-programs.json` beside it.
- In Games, It Works… and Works Without the Fix… are in the ⋯ menu and the context menu since 2.1.1 (above). In the CrossOver tab they are not in the context menu.

**The fix report** (`FixReport`, Probe.swift:569-1049)
- It is the Report tab's report for the game (section 3, D) titled "MacGameFix fix report: <game>", with no "What goes wrong" line, and after its first lines "- Report: its fix works, played with the fix installed" or "- Report: it works without its fix, played with the fix removed" (Probe.swift:976-1048). It writes the home folder as ~ and leaves the Mac's name out, as that report does.
- Its "- Runs in:" line, as the Report tab's report's, names the game's own Steam Play prefix, a CrossOver bottle that holds the game folder, and, for a fix that needs a prefix, the ones chosen in Games; any other bottle whose Steam lists the game's library is counted, "another CrossOver bottle whose Steam lists its library, not named here" or "<n> other CrossOver bottles …", since a bottle is often named after another game (`Probe.places`, Probe.swift:477-496).
- "## The fix": the state, as its installer says now; the installer and the catalog's version; the game's build when its installer names one (Cyberpunk 2077's), and Steam's build id from the appmanifest.
- "### What its installer says (--status)": every line `--status` printed, run as the window runs it (`Fixer.statusRun`, Core.swift:637-643); for a fix that needs a prefix, once for each chosen one, under "Into the <prefix>: <state>".
- "### Files that match the catalog": the files in the game folder itself and in its carrier's folder, and for a fix whose DLLs go into the prefix, in each chosen prefix's `windows/system32`, none looked into further, whose SHA-256 is that of a file of the catalog in use: "`<file>` is the catalog's `<name>`". Only a file the size of one of the catalog's is hashed (Probe.swift:728-764). Otherwise "None: no file in the game folder or in <carrier> matches a file of catalog <n>."
- "### Where it runs": "In: <prefixes and bottles>", named and counted as on the "Runs in" line (the chosen ones for a fix that needs one); for a report made from Games, the runners follow where the game is played (`Hit.crossOver`, the user, 2026-12-08): each CrossOver app for a game played in CrossOver, each NotProton runner for any other, never both; with the D3DMetal builds it carries and where, read from `lib*/apple_gptk*/external/D3DMetal.framework/Resources/Info.plist` (Engine.swift:251-268); "Which of these ran the game is not read" when there are several; "Graphics backend: not read; the fix is made for <backend>", from games.json; "This Mac: <model>, <chip>, macOS <version>" (sysctl's `hw.model` and `machdep.cpu.brand_string`; no serial number).
- "### The fix's own log": for each name in the game's `logs` (games.json, from its installer's `# MGVF-LOG:` line, `build-app.sh:100`), the file in the carrier's folder or the game folder, when it was last written, and its last 200 lines ("its last <n> of <total> lines"). Only the last 256 KB of a log is read; a larger one says "its last <n> lines, read from the end of its <size> bytes". A line over 1000 characters is cut, with " [cut: <n> characters]", and a control character other than the tab is shown as U+FFFD (Probe.swift:788-823). "<path> is there and could not be read (<reason>)." for one that cannot be read ("Permission denied", or "it is not a file" for a folder of that name); "<name>: not in the game's folder. The fix writes it beside its DLL while the game runs." when it is not there, and "The fix writes no log of its own beside its DLL." for a fix that names none. From Works Without the Fix…, a log found adds "Written while the fix was in place: it is not installed now." The names today: `mk11-face-fix.log` (Mortal Kombat 11), `sm2-tpose-fix.log` (Marvel's Spider-Man 2) and `gow-depth-fix.log` (God of War). Every other DLL of ours names its log under `C:\`, in the prefix, which the report does not read (the DLLs' strings, read 2026-10-23); NINJA GAIDEN 3's third-party DLLs declare none.
- "### Settings › Log": this window's in-memory lines for the game, each block from "▸ <game> — <folder>" through the indented lines under it, the folder compared as `gameKey` compares it (Probe.swift:825-842), or "None. Settings › Log is kept in memory only and holds what this window ran since it opened; it ran nothing for <game>."
- Then the Report tab's own sections: what the game is made of, the Wine modules in each CrossOver, the modules' log lines that name the game's app id (none without one), and the game's own log.

### 2.2 Wine Modules (`EngineView`, 1139-1223)

**1. App Management notice.** This section only appears while macOS has refused a write to a CrossOver app (1144-1161).
- A lock-shield label: "macOS does not let MacGameFix change <app names>."
  - Each CrossOver is named once, however many improvements it was refused for, and macOS is asked once per CrossOver.
- Caption: "Turn MacGameFix on in System Settings › Privacy & Security › App Management, then check again. Releases signed with MacGameFix's Developer ID are expected to keep this permission across updates; the first update from a release made before the Developer ID, or a build not signed with it, may need it turned on again." Expected, not measured: macOS keeps the permission for the app's designated requirement, which with the Developer ID is the bundle identifier and the team, the same in every release; signed ad hoc, it is the build's own hash, so the first update from an ad hoc release to a Developer ID one changes it.
- **"Check Again"**: tries the write again on each CrossOver app that is on or was refused (526-530).
- **"Open App Management…"** (Return): opens `x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles` (532-536).
- How the refusal happens: the app creates and deletes `lib/wine/.macgamefix-access` inside the app (507-513). This runs once per launch for CrossOver apps that are on (824-828), and before every install or removal in a CrossOver app (541).

**CrossOver tab, top section** (`CrossOverImprovementsView`; the same rows, from 2026-12-08)
- Label "Kept up for the latest CrossOver Preview (<date>)", the date of the latest Preview the catalog maintains, as the rows name Preview apps ("Kept up for the latest CrossOver Preview" when the catalog names none; `Engine.keptUpPreview`), and under it "DualSense controllers, below, goes into the CrossOver Preview app itself and stays kept up there. The other fixes for CrossOver go beside a game, in Games above. Under NotProton nothing here is needed: a game gets the controllers from NotProton's plugins."
- When a CrossOver app MacGameFix no longer keeps up is found, an orange warning: for one app, its reason (`Engine.notKeptUp`): "MacGameFix no longer keeps up CrossOver 26.3." (an older Preview: "MacGameFix no longer keeps up CrossOver Preview <date>: it keeps up the latest CrossOver Preview alone.") followed by "Install CrossOver Preview to keep using MacGameFix with CrossOver." (an older Preview: "Update CrossOver Preview …"), or, with a kept-up CrossOver Preview app installed, "It keeps up <that app>, which you have: play with that one, and turn DualSense controllers on for it in the CrossOver tab."; for several, the same in one sentence naming them all. Only where an earlier install left files of MacGameFix's in one of them: " What an earlier MacGameFix put there stays until you use Take Out on its row below."

**2. Main section**
- Header: "The DualSense's haptics and triggers, on a cable and over Bluetooth".
- Caption: "On installs the Wine modules into that CrossOver; off puts CrossOver's own back."
- Header tooltip: "Unlike the game fixes, these go into CrossOver itself. Quit that CrossOver's games first. In a CrossOver app, macOS asks to allow MacGameFix under App Management, and the app is signed again ad hoc." (1184-1192)
- Footer: "Only a CrossOver of a build and Wine the modules were built for can be turned on." (1194)

One row per CrossOver app (in /Applications and ~/Applications) and per NotProton runner (`EngineSwitch`, 2062-2091):
- **Name**, for example "CrossOver Preview 20261006", "CrossOver 26.3", or "NotProton runner · CrossOver Preview 20261015". Copies with the same name get " (<app or runner folder>)" (Engine.swift:122, 134, 139-144).
- **Caption**: "<build> · <state>", or "<build> · no modules for this build" when no modules exist (2071-2072).
  - States (Engine.swift:41-57): "…", "Installed" (green), "Older modules: install again" (orange), "Partly installed" (orange), "Not installed", "No modules for this build yet".
  - After a failed run, an orange "Failed — see the log in Settings" is added (563).
  - Under a NotProton runner whose modules are only kept (an older Preview; `engine/support.json`), an orange "No longer maintained", with the tooltip "Its modules stay as they were last built: nothing new is built or tested for this CrossOver. MacGameFix keeps up the latest CrossOver Preview alone." (`Engine.keptNote`, `Engine.keptDetail`). The reports the app writes add ", no longer maintained" to such a CrossOver's state.
  - Under a CrossOver app MacGameFix no longer keeps up (the stable CrossOver, an older Preview's app; from 2026-12-08), "<build> · No longer kept up" (`Engine.notKeptUp`). What to do instead is said once, above the list (CrossOver tab, below). When an earlier install left files of MacGameFix's in it, the row adds, in orange, "What MacGameFix put in it earlier is still there. Take Out puts CrossOver's own files back." and a **Take Out** button. `--engine-report` adds " | not kept up" to the row and " left" to a part with such files.
  - A NotProton runner the improvement has nothing for, with files of MacGameFix's an earlier install left (an older Preview's runner the catalog no longer has), reads "<build> · No longer put here", with the same orange line and **Take Out**.
  - **Take Out** asks first: "Take MacGameFix's files out of <name>?", "CrossOver's own files go back in. In games you play with <name>, your DualSense loses haptics, adaptive triggers, Bluetooth as a cable and XInput vibration." plus, when Copy protection under Rosetta is also left there, that it goes too and a game that needed it may no longer start, and for an app the App Management and ad hoc signing sentence; buttons **Take Out** and **Cancel** (`Model.engineConfirmTakeOut`, `Model.engineTakeOut`).
- **"Update"** (state Older modules) or **"Install Again"** (Not installed or Partly installed). These only appear when the switch is on but the modules are behind (797-799, 2080-2083).
- **Switch**: on installs the modules, off removes them (470-474).
  - Turning on a CrossOver app first shows the "Change CrossOver itself?" alert (section 3). Turning on a runner, or turning anything off, shows no question.
  - The switch is disabled while the state is "…", when there are no modules, or while busy (465, 2087).
  - Row tooltip: the install's root path (2089).

Below the rows:
- Empty state: "Looking…", "No CrossOver or NotProton runner found.", or, when the only ones found are NotProton runners the improvement has nothing for, "Nothing to install here. In NotProton each game gets this from its own options." Such a runner has no row, unless an earlier install left files of MacGameFix's in it: then it keeps a greyed row with **Take Out**. A CrossOver app without modules keeps its greyed row.
- Toggle **"New CrossOver builds too"** (default on). Tooltip: "With updates on Automatic: when NotProton adds a runner for a new CrossOver build and there are modules for it, they go there too, once a runner that is on has them." (1167-1171)
- Buttons, all disabled while busy (1172-1183):
  - **"All"** / **"None"**: each shows a confirmation alert, then installs into or removes from every row that has modules and is not already in that state.
  - **"Update All"**: only appears when some row is behind. Tooltip: "Brings the modules up to date in every CrossOver that is on and behind."
  - **"Look Again"**: scans the CrossOver installs again.

**3. "Runners" section**
- Toggle **"Also into runners for new CrossOver builds"**. Tooltip: "With updates on Automatic: when NotProton adds a runner for a new CrossOver build and there are modules for it, each improvement goes there too, once a runner that is on has it."
- **"Update All (<n>)"**, only when some row is behind, and **"Look Again"**.
- Footer: "New Wine modules come with MacGameFix's updates, in Settings. This MacGameFix has modules for: <CrossOver list>." A build kept for its NotProton runner alone (`appSupport` "none") reads "<CrossOver> (only for games on NotProton)".
- The choice of how new modules arrive and their "Check Now" are no longer here: Settings › Updates has one of each for everything.
  - Getting a new catalog does not change any CrossOver. The rows then show "Older modules: install again", along with "Update" and "Update All".

### 2.3 Game Feel (`ControllersView`, 1411-1505)

**Top area** (1429-1439)
- "Every game" (headline), with a summary of the global options below, joined by " · ".
  - On first run this starts "Bluetooth as a cable · full motor power · Edge shown as an Edge · DualSense haptics 1× on a cable · …" and is cut to two lines (Pad.swift:155-180, 60-64).
- **"Every Game's Settings…"** opens the global sheet.
  - Tooltip: "What every game gets unless it has settings of its own: the connection, XInput, the haptics' strength and the trigger effects, each with a thirty-second try."

**"Per game" area** (1446-1451)
- A **"Search"** field: matches part of a name (any case) or an exact app ID (1422).
- **"Look Again"**: reads the Steam games and the modules' log again, and asks the Steam store about games it hasn't asked about yet (585-613).
- The list holds every Steam game with an appmanifest, and every game outside Steam the user added to Steam ("Add a Non-Steam Game"), read from each account's `userdata/<id>/config/shortcuts.vdf` (`SteamShortcuts`, Pad.swift). Such a game is listed under the game id Steam starts it with, `(app id << 32) | 0x02000000`, which is the id the modules log and read `pad.d/<id>.conf` by. Its cover is the art the user gave it in Steam (`config/grid/<app id>p`); the Steam store is not asked about it, and its sheet says "Added to Steam as a non-Steam game, game id …".
- **"Export…"**: tooltip "The settings and what was seen of each game, to share. No paths or accounts."

**Table** (1453-1463). A single click on a row opens that game's sheet (1464-1466).
- **"Game"**: Steam cover and name. The name is in the accent colour when the game has options of its own.
- **"Settings"**: "As every game", or the differences joined by ", ".
  - " (suggested)" is added when the difference comes from a preset, or from the Steam-store rule ("an XInput controller"), rather than from the user (1496-1500).
- **"Seen"**: what the modules logged the game doing: "haptics as audio", "rumble motors", "rumble through XInput", "trigger effects", "sets the motor power", "played over Bluetooth" (Pad.swift:282-291).
- Covers come from Steam's `appcache/librarycache/<appid>/library_600x900.jpg` or `header.jpg`. A grey tile with a gamepad stands in where Steam has none (1804-1849).

**Footer** (1467-1482)
- "No Steam game found." / "No game matches." / "<n> game(s)".
- A **"Show"** picker with 15/25/50/100, tooltip "How many games a page shows.", saved in UserDefaults under `gameFeelPerPage`.
- Back and forward chevrons, and "Page <x> of <y>".

### 2.4 Report (`ReportView`, 1227-1302)

- Header (1245-1248): "A game that does not work", with this caption: "Click it. MacGameFix looks at what the game is made of, without changing anything in it, and walks you through a report for an issue on GitHub, which is where it gets fixed. The report names that game alone."
- A **"Search"** field (name or app ID) and **"Look Again"**, which reads the Steam games and the catalog again (1256-1258).
- Table (1260-1274). A single click opens the Report sheet (1275-1277).
  - **"Game"**: cover and name.
  - **"Runs in"**: the prefix and bottle names, or "—".
  - **"MacGameFix"**: "Has a fix" or "—".
- Footer: the same count texts as Game Feel, plus the "Show" picker (15/25/50/100, no tooltip, saved under `reportPerPage`), chevrons and "Page x of y" (1278-1292).
- The list is every Steam appmanifest whose install folder exists, except app 228980 (Probe.swift:23-43).

### 2.5 Settings (`SettingsView`, 2095-2219)

**"Background"** (2100-2125)
- **"Run from the menu bar"**: installs or removes the LaunchAgent (211-218).
  - Tooltip: "MacGameFix starts when you log in and stays in the menu bar. Every two minutes it puts back the fix of a game marked “Keep it applied” after Steam updates or verifies it, once the game is closed."
  - If the agent can't be started, the error goes to the Log, not to an alert: "Could not start the agent: …" (213).
- **"Show the controller's battery"**: default on. Disabled while the agent is off.
  - Tooltip: "Beside the raccoon in the menu bar: a gamepad and the battery left in a connected controller, the lowest if there are several. The menu lists each one."
- **"Icon"** picker: **"Raccoon and gamepad" / "Gamepad" / "Battery only"**. Disabled unless the agent is on and the battery option is on.
  - Tooltip: "What stands beside the battery in the menu bar. With no controller connected, the gamepad stays if it is chosen; otherwise the raccoon shows."
- For each kept game whose folder is gone: "<name>: folder gone" in orange, with a **"Stop Keeping It"** button that removes the game from the kept list (2118-2124). From 2.1.1 it does not turn the game's Keep off: a game removed in Steam and installed again later is taken up again by the agent, except the four fixes that do not go into NotProton's plugins (Cyberpunk 2077, F1 25, Need for Speed Unbound, Red Dead Redemption 2), which are turned on by hand. Until then it was declined.

**"NotProton plugins"** (Improvements tab, first)
- Under the list, after an install or a removal, in grey (`Model.pluginsLine`, `PluginsOutcome.section`; since 2026-12-15 no list of what was done, which the list's states and versions already say): one that went through, "Installed. What was done is in Settings › Log." (or "Removed. What was done is in Settings › Log."), then "Not switched on for <games>: <its|their> launch options start with a program." where there are such games; a refusal as it is ("Steam is open. Quit it, then install. Nothing was changed.", NotProton too old, "<plugin> row: <file> is not one MacGameFix wrote, left alone"); what failed and those games, then "The rest is in Settings › Log." when something else was said: a plugin's error ("<plugin> library: <error>", "<plugin> row: NotProton's 512 rows are taken", a script's "Engine fixes: error: …" with the line set in under it, "Engine fixes: NotProton: the row <row> is left out: … Update NotProton, then install again.", "Engine fixes: its installer failed: <reason>"; any line not known to say that something was done) and "<row>: launch options not given back for <games>: <reason>."; "Nothing to do." when nothing changed. A game whose launch options start with a program stays there because MacGameFix does not try it again and nothing else in the window says why its row is not on. The notice above the tabs shows the same lines, three at most: past three, the first two and "The rest is in Improvements › NotProton plugins." (`PluginsOutcome.notice`).
- The Log's entry (`PluginsOutcome.entry`, Settings › Log): first what it did to the games, one sentence for each row and outcome (`RowsByGame.summary`, since 2026-12-15; until then a line for each game and row, 41 of them for a row switched on for every game): "<row>: switched on for <games>." (every game), "<row>: switched on ahead for <games>.", "<row>: switched on for <games>, from the catalog." (or "from Game Feel"), "<row>: launch options not given back for <games>: <reason>." (the reason as steam-launch-options.pl wrote it, a full stop added if it has none), then "Not switched on for <games>: its (their) launch options start with a program.", "Launch options given back for <games>." and "Launch options given back for <games>, which is a recomp now." (are recomps). <games> names up to three games ("A", "A and B", "A, B and C") by Steam's appmanifests or the catalog's titles, and counts more ("41 games", or "1 game" for one with no name); a launch option not given back names every game, "Steam app <id>" for one with no name. The row is its label in NotProton (the plugin's, "Engine fixes", "Game fix" for a game's own rows; the retired controls FEX row as "DualSense controllers"). Then the plugins' own lines as they are ("DualSense controllers row: written"), then the line of each game and row, for a report.
- The notice above the tabs shows the same text, three lines at most.

**"Fans"** (Improvements tab)
- Header: fan symbol, "Fans", "macOS raises the fans about a minute late; by then it has cut the processor to less than half its speed. With the fans already turning, it does not.", and "On" or "Off". On a Mac with no fans the summary is "Fans at full speed while a game runs, on a Mac that has them." and the count "—".
- Toggle **"Enable Fans at full speed"** (default off): it turns the fans at full speed on for every game NotProton runs (helper version 5; the user, 2026-12-14). Under it, always: "Runs the fans at full speed for every game NotProton runs, recomps included. It installs a helper that runs as administrator from the Mac's start, in /Library/PrivilegedHelperTools with its LaunchDaemon. macOS asks for your password. Off removes it." On installs the helper and off removes it; either way macOS shows its own password prompt ("MacGameFix installs the helper that runs the fans at full speed while a game runs.", or "removes"), and cancelling it changes nothing. Disabled while the app is busy.
  - Tooltip: "Installs a small helper that turns the fans to their maximum while any game NotProton runs is open, and back to automatic when it closes. macOS asks for your password, because only an administrator can set the fans. It can only raise them."
- **"This MacGameFix carries a newer helper"** with **"Update…"**, in orange, when the installed helper's version is older than the one in the app (the helper answers `--version`; another build of the same version is left alone). Below it, with a helper older than version 5: "Until it is updated, the fans run at full speed only for the games with Max fan speed switched on."
- With the helper in place, its last log line when there is one ("a game is running: full speed on", "no game wants full speed: automatic").
- An error from installing or removing, in red.
- Footer: "To leave one game to macOS, switch on "Leave the fans to macOS" in its NotProton options, under MacGameFix / Performance. Apple silicon Macs with fans only." With no helper in place, or a helper of version 4 (whose row is still Max fan speed), only "Apple silicon Macs with fans only."; on a Mac with no fans, no footer. Until 2026-12-14 it said to turn on Max fan speed for each game. The two lines that gave the variables to type (`MGF_FANS=max`, `NOTPROTON_ENV_WINENCPU=8`) went on 2026-11-28: both are NotProton rows now.
- On a Mac with no fans (the bundled helper's `--fans` says `fans: 0`; `--fans-state` prints `nofans`): no switch and no footer, only "This Mac has no fans: macOS cools it by slowing the chip. Nothing to install." If a helper is installed there anyway: "A fan helper is installed, with nothing to do here" with **"Remove…"**.

**"Shaders"** (Improvements tab, after Fans)
- Header: stacked-squares symbol, "Shaders", "A game compiles each shader the first time it draws with it, and should not have to do it twice.", and "On" or "Off".
- Toggle **"Keep each game's compiled shaders whole"** (default on).
  - Tooltip: "macOS keeps the shaders a game compiled in one of several files, and hands the game whichever is free at its next start: sometimes an empty one, and the game compiles them all again. With this on, once a game is closed its fullest file is copied over the others, so every start finds them. The copies take no space of their own."
- With the toggle on, a line: "<n> game(s) with compiled shaders, <m> kept whole. A game is done once it is closed.", or "No game NotProton runs has compiled shaders yet." Turning the toggle on does the copies at once for every game that is closed; opening the tab only counts.
- Footer: "For the games NotProton runs. Done from the menu bar while a game is closed; nothing is compiled, and nothing of CrossOver's own cache is touched."

**"Updates"**: one choice and one check for everything a release brings (MacGameFix itself, the game fixes, the Wine modules, the NotProton plugins).
- Picker **"Updates"**: "Automatic" / "Ask first" / "Off" (default Automatic).
  - Tooltip: "MacGameFix, its game fixes, its Wine modules and its NotProton plugins, looked for <how often, as below>. Automatic takes the fixes, the modules and the plugins as they come and downloads a new MacGameFix, which starts when you choose Relaunch. “Ask first” tells you, and takes nothing until you choose Update. Off does not look."
  - A settings file from an older MacGameFix may hold one choice for the fixes and another for the modules: the more careful of the two becomes the one choice, and is written back, when the window opens.
- **"MacGameFix <version>"**, with three lines below it, "Fixes: catalog <number>, of <date>", "Wine modules: catalog <number>, of <date>" and "NotProton plugins: catalog <number>, of <date>" (a catalog's version is the moment it was built, and the number is how release notes and reports name it), and **"Check Now"**.
  - Tooltip: "The MacGameFix that is running and the three catalogs in use. A catalog's version is the moment it was made: the number a release's notes and a report name it by."
  - "Check Now" looks now and takes what is new: every catalog is installed whatever the choice says, and a newer MacGameFix is downloaded and checked.
- **"Looks for updates"**, a pop-up: "Every 10 minutes", "Every hour" (the default) or "Once a day". It writes `updateMinutes` in `automatic.json`, which the agent reads at each pass, so the next one already goes by it. Another value written into the file by hand is kept and offered as a fourth choice in the same words ("Every 2 hours"); nothing under 10 minutes is taken. With the choice above at Off it is not a pop-up: it reads "Never".
- **"Last looked"**: the day and time anything new was last looked for, by the menu bar's agent or by this window, or "Not yet". It is the latest of the four questions (fixes, Wine modules, NotProton plugins, MacGameFix), which one pass asks together. The window reads it again when Settings opens, after its own checks, and every ten minutes. (`--updates-report` prints it as `looked | …`.)
  - Tooltip: "How often MacGameFix asks whether anything is new: the app, the fixes, the Wine modules and the NotProton plugins are asked about together. What is found is taken or told as the choice above says."
- One line below, in orange while something waits, with the notice's own words ("An update is available: <what>." or "MacGameFix <version> is ready. Relaunch to finish updating."), otherwise what the last check said ("Everything is up to date.").
- Footer: "One update brings everything: MacGameFix, the game fixes, the Wine modules and the NotProton plugins."

**"Steam"** (since 2026-12-20)
- Toggle **"Switch rows on in Steam's launch options"** (`AutoSettings.launchOptionsRows`, default off; `Model.setLaunchOptionsRows`): MacGameFix switches NotProton's rows on in games' launch options by itself (`RowsByGame.pass`) and installs the fix of each NotProton game Steam installs (`Agent.adoptFound`). Off, the rows it switched on are given back, now with Steam closed, else after Steam quits; the Log says "Rows in Steam's launch options — on" or "— off", with what was done, "Nothing to change." or "Steam is open: done once it is closed." Tooltip: "MacGameFix puts NotProton's rows into each game's launch options by itself: the DualSense controllers, the video codecs and audio at any output rate for every game, and the fix of each game Steam installs. Off, it takes out the rows it put in, while Steam is closed."
- Footer: "Off, a NotProton plugin does nothing in a game until you switch its row on in the game's NotProton options in Steam. A game's fix you install, and Game Feel's switch, still change that game's options."
- With it off, a plugin install says under the list "Rows: not switched on in your games, as Settings › Steam says. Switch one on in a game's NotProton options in Steam." (`RowsByGame.leftAlone`).

**"Testing"**
- Toggle **"Show fixes being tested"** (`AutoSettings.testingFixes`, default off): Games also lists the fixes being tested, with the Testing capsule. Tooltip (2.1.1): "Games also lists the fixes nobody has validated yet, marked Testing. With this on, each goes in the way its row says, as other fixes do. Say how one went with It Works… or Report." (The first 2.1.1 text said MacGameFix installs and keeps them all, which held only for the fixes the agent takes up.) Until 2.1.1 it said "Install one only to try it", which the agent did not hold to: with the switch on, `Catalog.games` lists them, and the agent and Game fixes take them up like any other fix of their kind (the user, 2026-12-14).
- Footer: "A fix being tested has not been played by MacGameFix yet. It joins the others once it has been."

**"CrossOver"**
- Toggle **"Show CrossOver Tab"**. It shows the tab ("Install in CrossOver" until 2026-12-08, which read as if it installed something). Tooltip: "For the games you play in CrossOver, and the DualSense controllers MacGameFix keeps in CrossOver Preview. Off, the games you moved to CrossOver go back to NotProton, and their fixes move into NotProton's plugins, which CrossOver cannot load." Turning it off empties `crossOverGames`, so a game Games can list is never in neither tab; the agent then moves those games' fixes into the plugins as for any NotProton game.
- Off until the person turns it on, for everyone (`Model.crossOverShown`; the user, 2026-12-09). From 2026-12-08 until then it was on by itself where MacGameFix kept something for CrossOver (the controllers in a CrossOver app, a game in CrossOver with its fix). **Play in CrossOver Instead** turns it on. `--games-rows` prints `crossover tab | shown` or `hidden`.
- Footer: "Every game Steam for macOS has gets its fix from NotProton's plugins. A game only the Steam in CrossOver has, or one you chose to play there, is listed in the CrossOver tab, with its fix beside the game. MacGameFix works with CrossOver Preview only."

**The notice above the tabs** (`UpdateBanner`), in every tab, only while something waits:
- "An update is available: <MacGameFix <version>, new fixes, new Wine modules, new NotProton plugins>." with **"Update"**: takes the catalogs that wait and downloads the new MacGameFix.
- "Downloading MacGameFix <version>…" while it comes.
- "MacGameFix <version> is ready. Relaunch to finish updating." with **"Relaunch"**: puts the new app in this one's place, starts the menu bar item from it and opens it.
- The one button is **"Relaunch"** only for a new MacGameFix, downloaded and checked, with no catalog waiting, and always then. New fixes or Wine modules never have it: they are in use once taken. With a catalog waiting beside a downloaded MacGameFix the button is "Update" first, and "Relaunch" follows. (`UpdateWords.step`; `--updates-report [--downloaded]` prints the line and the button for the tests.)
- **"What's New"** opens the release's page, when a new MacGameFix is part of it.
- Below, up to six short lines of what the update brings, each with a bullet: a new MacGameFix's from its release notes, a catalog's from its own notes.
- A copy that cannot replace itself says why in small print ("… Take the new MacGameFix from its page: What's New."), and a failure shows in orange.

**The second notice above the tabs** (`FixesBanner`), in every tab, while a game on this Mac has a fix installed that the catalog in use carries a newer build of (its row in Games says "Newer fix ready"; the CrossOver tab says "Older build: install to update"). A fix installed from the window only is never named here (`Model.behind` leaves it out): its row says "Update ready" and offers Update itself.
- "A newer fix is ready for: <games>." with **"Install"**: installs the newer build in each of them. Tooltip (2.1.1): "Installs the newer build of the fix in each of these games now. A game whose Keep is on gets it by itself while Run from the menu bar is on, with the game closed, and for some fixes Steam and NotProton too." The line itself has the second sentence as its tooltip (`UpdateWords.behindHelp`). Until 2.1.1 the tooltip was "Installs the newer build of the fix in each of these games." (until 2026-12-09 it ended ", as Install Selected does in Games.", a button Games no longer has).
- A catalog that was taken changes nothing in a game's folder by itself, so the notice stays until the newer build is installed. A game marked Keep is named only until the agent's next look, which installs it.
- `--updates-report` prints it for the tests, as `games | <the line>` or `games | none`.

**The fans offer above the tabs** (`FansBanner`), once, on a Mac with fans and no fan helper (the user, 2026-12-14):
- Fan symbol, "Fans at full speed for every game", **"Not Now"** and **"Enable…"**.
- **"Not Now"** hides it for good. Tooltip: "Hides this notice. The switch stays in Improvements, Fans."
- **"Enable…"** opens Improvements and installs the helper, as the Fans switch does; macOS asks for the password. Tooltip: "Installs a small helper that turns the fans to their maximum while any game NotProton runs is open, so macOS does not slow the chip while it heats. macOS asks for your password."
- **"Not Now"**, or a helper found in place (after **"Enable…"** or the switch installed it, or one an earlier MacGameFix installed), records `fansOfferOff` in `automatic.json`, and it does not come back, also after the helper is removed. A cancelled password prompt or a failed install leaves the offer there.

**"Recent"**. Only shown when the agent has recorded events (2169-2185).
- Up to 5 of the newest events, as "<game>: <message>" (orange if it failed), with the abbreviated date.
- A **"Report…"** button when the event has a report link.

**"Games"** (2187-2202)
- A disclosure group **"Folders searched (<n>)"** listing every library path, with the number of games found in it. The ones the user added have a **"Remove"** button, a library's own folder saved before 2026-12-09 too, on its steamapps/common, where it is searched. The list, the lines under the paths, the Remove buttons and the Games tab's orange line come from the same scan, together.
- Under a path, a line when the folder could not be searched as usual (`LibraryFolder.Status`, as `LibraryFolder.said` filters it), in orange when no game in it can be found: the disk is not connected (a `/Volumes/<name>` that is not mounted), the folder is not there (said only of a folder the user added: the default Steam folder and the libraries `libraryfolders.vdf` and the bottles name are listed whether they exist or not), MacGameFix may not read it (its permissions, or the Files and Folders switch in Privacy & Security that guards where it is: Documents Folder, Desktop Folder or Downloads Folder for a folder in ~/Documents, ~/Desktop or ~/Downloads, Removable Volumes or Network Volumes for one under /Volumes; elsewhere only its permissions are named), or the disk is read-only (NTFS, which macOS does not write, is named), where a fix that goes beside the game cannot be installed.
- **"Add Folder…"**, the same as on the Games tab.

**"Log"**, a disclosure group (2204-2214)
- Monospaced, selectable text, 160 pt tall.
- Empty, it says so in place of the box: "Nothing yet. What this window installs, removes or switches is listed here, until it is closed."
- One list for every tab (`WindowLog`): "▸ <what>", then what was said of it, indented. Games: "▸ <game> — <folder>", "  into the <prefix>", the installer's output. Improvements: "▸ Wine modules — <name> — <root>", "▸ NotProton plugins — install <plugin>" (or "remove <plugin>", "install all"), with one sentence for each row and outcome first, then the plugins' own lines, then a line for each game and row ("<app id> <row>: switched on (every game)"); the plugins section shows only a refusal, what failed, or a line that points here (below, "NotProton plugins"), "▸ Fans — helper installed", "▸ Shaders kept whole — on". Native: "▸ <port>" with "Build started.", "Built.", what stopped a build, "Added to Steam…", and what the tab says of an installer. Game Feel: "▸ <game> — Game Feel options saved", "▸ Game Feel — options for every game saved", "▸ <game> — DualSense controllers in this game, on". Also "The report could not be saved: …" and "Could not start the agent: …".
- The same thing done again at once with nothing said of it (a slider being dragged) is listed once. (`--window-log-report` prints the empty line and three things done, for the tests.)
- **The log is kept in memory only** (`WindowLog`). It holds what the window ran and is lost when the app quits, which closing the last window does once nothing is running. The README and `game-fix.yml` both tell users to copy lines from Settings › Log, so the guide should say to copy them before closing the window.

---

## 3. Sheets, popovers, dialogs and alerts

**A. Folder picker.** Opened by "Add Folder…" on Games or Settings. Described in 2.1.

**B. Alert "Change CrossOver itself?"** (492-501)
- Opened by turning on a switch for a CrossOver *app* (not a runner), or by "All" when the list includes an app.
- Text: "MacGameFix puts its Wine modules into <names>. macOS asks you to allow MacGameFix under App Management, and the app is signed again ad hoc, so CodeWeavers' signature no longer covers it. Turning it off puts CrossOver's own files back."
- **"Install"** goes ahead. **"Cancel"** leaves the switch off.

**C. Alert from "All" or "None"** (477-490)
- Title: "Install the Wine modules into <n> CrossOver install(s)?" or "Remove the Wine modules from <n> CrossOver install(s)?"
- Body: the install names, one per line.
- Buttons: **"Install"** or **"Remove"**, and **"Cancel"**. If no row would change, nothing appears at all.

**D. Report sheet.** Opened by clicking a game in the Report tab (`ReportSheet`, 1306-1406).
- **Header**: a large cover and the name, then:
  - "Steam app <id>. Runs in: <places>." or "Steam app <id>. No prefix or bottle found beside its library."
  - "MacGameFix has a fix for it in Games: <fix>." or "MacGameFix has no fix for it yet."
- **Picker "What goes wrong"** (Probe.swift:527-534):
  - "It does not start, or closes at once"
  - "It crashes while playing"
  - "Videos or cutscenes are black, frozen or missing"
  - "Something looks wrong on screen"
  - "It runs slowly"
  - "The controller, its haptics or its triggers"
  - "Sound"
  - "Something else"
- **"1. What MacGameFix found in the game"**
  - While the folder is read: a spinner and "Looking through the game's folder…".
  - Then these rows: "Main executable", "Graphics", "Engine", "Controller", "Video", "Middleware", "Anti-cheat". Values can be "none found" or "not recognised" (Probe.swift:171-180).
  - Footer: "Read from the game's folder alone; nothing in it was changed."
- **"2. Before you make the report"**: numbered steps that depend on the symptom. The full text is at Probe.swift:539-566.
  - For "The controller, …" there is also a **"Diagnose this game"** toggle, with tooltip "The Wine modules log what this game writes to the pad, from its next start. Turn it off again afterwards."
  - If Game Feel isn't available, that toggle is replaced by "The Wine modules are in no CrossOver yet: turn them on in Wine Modules first." (1361-1372)
- **"3. The report"**
  - Text: "Saves the report and opens a new issue on GitHub. Attach the report there, with any screenshot, and say what happens in your own words."
  - Button **"Save the Report and Open an Issue…"**, disabled until the folder has been read.
  - Footer: "The report names this game alone, writes your home folder as ~ and leaves your Mac's name out. It adds the game's own log when the game writes one."
- **"Done"** (Return) closes the sheet.

**E. Saving a report, then opening a GitHub issue** (`saveReport`, 684-697)
- A Save panel opens in **~/Downloads** with a suggested name:
  - "MacGameFix game report - <game> - <YYYY-MM-DD>.md" from the Report sheet
  - "MacGameFix report - …" from Make a Report…
  - "MacGameFix settings - …" from Share These Settings…
  - "MacGameFix vibration report - …" from It Vibrates…
  - "MacGameFix fix report - …" from It Works…, and "MacGameFix report without the fix - …" from Works Without the Fix…
- After saving, the file is shown in Finder and the browser opens a GitHub issue form, pre-filled (Pad.swift:676-725, MacGameFix.swift:639-642, 648-673, 728-732, 749-771):

  | Button | Form | Pre-filled fields |
  |---|---|---|
  | Save the Report and Open an Issue… | `game-report.yml` | title "[Game] <name>", game "<name> (Steam app <id>)", what "<symptom>. " |
  | Make a Report… | `controller.yml` | title "[Controller] <name>", game |
  | Share These Settings… | `game-feel-settings.yml` | title "[Settings] <name>", game, settings = the key=value lines |
  | It Vibrates… | `vibration-works.yml` | title "[Vibrates] <name> · <controller> · <connection> · shown as a <identity>", each part after the name only when the modules' log has a single one for the game's latest session, the identity only with a single controller too (`PadSession`, Pad.swift:728-757); game; controller ("DualSense" or "DualSense Edge"); connection ("Cable" or "Bluetooth"); shown-as ("DualShock 4" or "DualSense", when the pad was shown as another); seen; library ("Sony libScePad", "SDL", "Raw HID", "XInput" or "DirectInput", guessed from the game's folder: "Sony libScePad" whenever it ships Sony's library, Probe.swift:139-151); settings |
  | It Works… | `fix-works.yml` | title "[Works] <name>"; game "<name> (Steam app <id>)", the name alone without an app id; runs "A NotProton runner" (a game played with NotProton, with a NotProton runner on the Mac), "A CrossOver bottle" (a game played in CrossOver) or "Native macOS (no Wine)" (a macOS game), else unset: where the game is played decides it (`FixReport.kinds` follows `Hit.crossOver`, the user, 2026-12-08), so a game Steam for macOS has, with no prefix yet and a bottle whose Steam lists its library, is "A NotProton runner", not "A CrossOver bottle" as before; backend "None (a macOS game)" for a macOS game, else unset: which backend ran a Windows game is not read, and games.json's backend is what the fix was made for (Mortal Kombat 11's says D3DMetal, and its fix works on DXMT too), which the report gives instead; versions "MacGameFix <v>, catalog <n>; <CrossOver app or runner> (<build>, D3DMetal <v> and <v>) or …; macOS <v>; <chip>"; game-version, the build the installer names or "Steam build <id>", when either is known; log, the fix's own log lines (as "<path>, last written <time>:"), or "The fix writes no log of its own." or "No <names> in the game's folder.", or "<path> is there and could not be read (<reason>).", then this window's Settings › Log lines for the game, or "Settings › Log: nothing this window ran for this game." when it has none. The field stays within 5000 bytes (`Report.longest`, Automation.swift:609, the limit of the agent's failure link): the own log is kept when it fits beside the shortest Settings › Log part, else it is "The fix's own log, <names>, is in the attached report: more than this link carries."; Settings › Log's lines are kept when they fit after it, else "Settings › Log's lines for this game are in the attached report: more than this link carries.", which is never said when there are none (Probe.swift:858-968) |
  | Works Without the Fix… | `works-without-fix.yml` | title "[No longer needed] <name>"; game; toolkit, the D3DMetal version when the CrossOver apps or runners of the kind the game runs in carry exactly one, else unset; versions, as above |

- For those two, a field the app cannot read is left out of the link, not sent empty (`Issue.new(template:fields:)`, Pad.swift:683-691), and every dropdown value is one of the form's options exactly. Each value is written with the home folder as ~ and without the Mac's name, as the report is.

- If the user cancels the Save panel, no issue opens.

**F. "Every Game's Settings…" sheet** (`PadGlobalSheet`, 1876-1932)
- Section header "Every game", with this caption: "The Wine modules read these when a game starts; in CrossOver, when Steam or the game opens the bottle, so make a change before you open it there, or quit and open it again. The haptics' strength is read each time a game starts its haptics. A game's own settings win, and so do its suggested ones."
- Option rows. Each has a caption that is always visible (1546-1608):
  - Toggle **"Bluetooth as a cable"**
  - Picker **"Bluetooth input rate"**: "250 a second, as on a cable" (the first-run choice) or "As often as the pad sends it (experimental)". Caption for 250: "A pad whose Bluetooth link is kept awake sends some 600 reports a second; the game gets 250 of them, as on a cable, and a button press at once. With all of them, Phantom Blade Zero's controls lagged more and more. A pad left to sleep sends about 64, which this leaves as they are. On NotProton." Caption for the other: "Experimental: every report reaches the game. A pad whose Bluetooth link is kept awake sends some 600 a second, and Wine can fall behind with them: in Phantom Blade Zero the controls lagged more and more." Written as `input_rate`, `250` or `max`; read by NotProton's DualSense controllers plugin (bus.c). The table's "Settings" column says "Bluetooth input 250 times a second" or "Bluetooth input as often as the pad sends it".
  - Toggle **"Full motor power on the Edge"**
  - Toggle **"Show the Edge as a standard DualSense"**
  - Picker **"XInput"**: "Off" / "Its rumble on the motors" / "The pad as an XInput controller". Its caption changes with the choice (1546-1563).
  - Toggle **"Rumble on the haptic actuators"**
- Toggle **"Diagnostics in the modules' log"**. Tooltip: "What a game writes to the pad and reads from it, and a level meter of its haptics, in /tmp/macgamefix-<uid>/pad.log."
- **"Haptics strength"**: a grid with columns "DualSense" and "DualSense Edge" and rows "Cable" and "Bluetooth". Each cell is a picker with 1×, 1.5×, 2×, 2.5×, 3×. Each cell has its own tooltip, for example "A standard DualSense on a cable." (1775-1801). A haptics try row follows.
- **"Trigger effects"**
  - Caption: "For a game that sets none of its own, such as an XInput title. A game that sets one takes that trigger over, unless the trigger replaces the game's own effect. A change reaches a game that is running within a second."
  - Grid columns "Effect" and "Strength". Rows "R2", "  while L2 is pressed", "L2", "  while R2 is pressed".
  - Effect choices: "Off", "Resist", "Weapon", "Slope", "Vibrate", "Rumble with the motor", "Recoil with the motor". In the second rows, "Off" reads "The same as R2" or "The same as L2".
  - Strength choices: "Default", 1–8. Disabled when the effect is off.
  - Toggles **"R2: replace the game's own effect"** and **"L2: replace the game's own effect"**, disabled while that trigger's effect is off, with a dot when the game's own. Tooltip: "When the game sets an effect of its own on <R2|L2>, the pad gets the one chosen above instead: on while the game's is on, off while it is off. A game that sets none keeps the chosen one throughout, as with this off." Written as `trigger_r2_replace` / `trigger_l2_replace`, `on` or `off`.
  - Lines below, such as "R2, weapon: <feel>".
  - Button **"What Each Effect Does…"** opens popover G.
  - Footer: a triggers try row, and "Measured with NOTPROTON_RAW_CONTROLLERS=1 in the game's launch options and Steam Input off."
- Every change writes `pad.json`, `pad.conf` and `pad.d/` right away (617-623). There is no Save button.
- **"Done"** (Return) closes the sheet. Closing it stops any running try.

**G. Popover "What each effect does"** (1633-1666)
- A table with columns "Effect", "How it feels", "Suits", "Default strength". The row texts are at 1617-1630.
- Two notes under it:
  - "While the other is pressed: a second effect that replaces a trigger's own while the other trigger is held, a weapon on R2 while L2 aims, say. The other counts as pressed from about a sixth of its travel."
  - "Strength runs from 1, light, to 8, the pad's strongest; Default is each effect's own. The pad keeps an effect until something else is written: the Wine modules release the triggers when the game's Wine stops, or when the next game starts."

**H. Per-game Game Feel sheet.** Opened by clicking a game in Game Feel (`PadGameSheet`, 1936-2058).
- **Header**: a cover and the name, then:
  - "In blue, or marked with a dot, what is this game's own; the rest follows every game's." If the game has a preset, the end reads "the suggested settings, then every game's."
  - "They apply under NotProton, from the game's next start; the trigger effects while it runs. A CrossOver bottle does not tell the modules which game runs, so there every game's settings apply."
- **"DualSense controllers in this game"**, the first row, where NotProton is installed: NotProton's row of that name for this game, read from the game's launch options in Steam. MacGameFix switches it on by itself, once, for every Steam game on a tool the row is for, while Steam is closed (`RowsByGame.swift`).
  - "On", with **"Turn Off"** when Game Feel switched it on; "Off" with **"Turn On"**. Both write the game's launch options in Steam, and with Steam open they say "Steam is open. Quit it, then turn it on. Nothing was changed." in orange under the row.
  - "Not installed: Improvements, NotProton plugins" when the plugin is not in NotProton; "For NotProton's Preview tools; this game runs on <tool>" for a game on another tool; "Turn it on in the game's NotProton options in Steam" for a game added to Steam.
  - Tooltip: "The row loads the controls into this game; off, a NotProton runner that keeps CodeWeavers' files gives the game the pad as Wine does, and the settings below do not reach it."
- **Options**: the same option rows, haptics grid, trigger grid and both try rows as sheet F.
  - One row is here alone, after "Show the Edge as a standard DualSense": toggle **"Show the pad as a DualShock 4"**, with the caption "For a game whose controller code knows only the PS4 pad, such as Mortal Kombat 11, which vibrates through it (played on 2026-10-22). The pad is shown to the game as a DualShock 4 on a cable, over Bluetooth too." (1588-1595). It writes `pad_as=dualshock4`, `bluetooth=wired`, `edge=edge` and an XInput line to the game's `pad.d/<appid>.conf`, whatever the Bluetooth and Edge rows held: `edge=edge` so that every game's `edge=dualsense` does not name the pad's audio device a DualSense's, and `xinput=off`, or `xinput=rumble` when the picker below says so (PadOptions.ds4XInputRumble); turned off again, the `pad_as` line goes and the Bluetooth and Edge rows' values come back (Pad.swift:107-148). Sheet F never shows it, and every game's settings never carry it (Pad.swift:471-473).
  - While it is on, "Bluetooth as a cable" shows on and "Show the Edge as a standard DualSense" shows off, both greyed out (1523, 1566-1587); the Bluetooth caption reads "On while the pad is shown as a DualShock 4: the game sees a DualShock 4 on a cable." and the Edge caption "Off while the pad is shown as a DualShock 4: the game sees a DualShock 4, whichever pad it is." The "XInput" picker offers "Off" and "Its rumble on the motors" only, the game's own choice (Off unless asked; 1537-1544, 1596-1600), with the captions "XInput gets nothing. A game that rumbles through the DualShock 4, as Mortal Kombat 11 does, needs nothing more." and "For a game that shows PlayStation buttons through the DualShock 4 but rumbles only through XInput: its rumble goes to the motors. No game played has vibrated through it: Crysis 2 Remastered, played with it on 2026-10-22, sent XInput no rumble." (1546-1554). The "Full motor power on the Edge" caption reads "Shown as a DualShock 4, the game cannot set the motor power: a DualShock 4 has none. This claims it at full for either pad." (1575-1576). The table's "Settings" column says "shown as a DualShock 4", drops the Bluetooth and Edge words, and gives XInput as "XInput's rumble" or "no XInput" (Pad.swift:155-180).
  - The game's own values show as accent-coloured titles, or with a small dot.
  - Setting a value back to what the game would get anyway stops it being the game's own (1948-1961).
  - There is no Diagnostics toggle and no "Measured with" line here.
- **"About this game"** (1999-2041)
  - Toggle **"Diagnose this game"**. Tooltip: "The Wine modules log what this game writes to the pad, the haptics' levels and delays, for this game alone, from its next start."
  - **"It Vibrates…"** (2006-2009). Tooltip: "Saves this game's report and opens a new issue on GitHub that says it vibrates, with the controller, the connection and what the pad was shown to the game as, as the Wine modules saw them, for the list of games played for vibration." It opens the `vibration-works.yml` form (section 3, E).
  - **"Share These Settings…"**. Tooltip: "Saves this game's report and opens a new issue on GitHub with these settings in it, to attach it to."
  - **"Make a Report…"**. Tooltip: "Saves this game's report and opens a new issue on GitHub to attach it to."
  - Three captions (2016-2025): "To report a problem: turn on Diagnose, play the moment that goes wrong, close the game, then make a report and attach it to the issue that opens. …", "If these settings feel right, share them the same way: shared settings that a report backs become this game's suggested ones for everyone." and "If it vibrates, say so the same way, once for each controller and connection you played: a game's report that it vibrates adds it to the list of games played for vibration."
  - Info lines:
    - "Suggested: <summary>. <measured note>" when a preset exists. Presets exist for God of War 1593500, F1 23 2108330, Nioh 3 3681010 and Marvel's Spider-Man 2 2651280 (pad-presets.json).
    - One of: "The Steam store lists it as supporting the DualSense.", "The Steam store does not list it as supporting the DualSense, so it gets the pad as an XInput controller.", or "Not asked of the Steam store yet."
    - "Seen: …." when something was seen.
    - "Steam app <id>".
- **Bottom bar**
  - When the game has options of its own: **"Use Every Game's"** (no preset) or **"Use the Suggested"** (preset). Either one clears the game's own options (2045-2049).
  - **"Done"** (Return). Closing the sheet stops any running try.

**I. Export Save panel.** From "Export…" in Game Feel.
- Suggested name "MacGameFix controllers.json", JSON only, no default folder set (783-794).
- Contents: the global options and, for each game, the app ID, name, options that differ, what was seen, and the preset note (Pad.swift:588-615).

**J. Try rows.** These are inline in sheets F and H, not separate windows (`PadTryRow`, 1853-1873; PadTester.swift).
- Idle text for haptics: "Plays a rumble soft, medium and strong, then hits left and right, at the strength above for the pad connected and how it is connected."
- Idle text for triggers: "Sets the effects above on the pad connected; rumble and recoil follow a stand-in for a game's rumble."
- Button **"Try for 30 Seconds"**, which becomes **"Stop"** while running. Tooltip: "Close any game first: the try writes to the pad as the Wine modules do."
- Messages while trying:
  - "Haptics on the <DualSense|DualSense Edge> <over Bluetooth|on a cable> at <n>×, <s> s"
  - "Trigger effects on the <pad>, <s> s"
- Error messages:
  - "No DualSense or DualSense Edge is connected."
  - "The <pad>'s audio output was not found."
  - "The <pad>'s audio output did not start: <error>"
  - "No trigger effect is chosen."
- Only the first DualSense or DualSense Edge found is used (PadTester.swift:90, 235). The try stops by itself after 30 s.

**K. Agent notifications.** These come from the menu-bar agent, not the window (Automation.swift:668-700).
- Title is the game name or "MacGameFix". Body is the event message (all messages are in section 5).
- A failure has the action **"Report on GitHub…"**. It opens `issues/new` with the title "<game>: <problem>" and a body containing Game, What happened, the MacGameFix version and catalog, the macOS version, and the installer's last 60 lines, with home, user name and serial number removed from the lines and from the problem in the title and in What happened.
- That link uses no template, so it opens GitHub's blank issue form (Automation.swift:613-641).

**M. Alert "Remove the fix?"** (`Model.removeByHand`), from Remove Fix… on a fix installed from the window only (the user, 2026-12-09).
- Text: what removing it leaves behind, from the installer's `# MGVF-BY-HAND-REMOVE:` line (games.json's `byHandRemove`):
  - EA SPORTS FC 27: "Steam's Play starts the game's own launcher again, which does not start the game on a Mac. Your Live Editor folder stays."
  - Ori and the Will of the Wisps: "MacGameFix forgets that the shaders were compiled; those already compiled stay until macOS clears its cache."
  - A catalog without the line: "MacGameFix takes its fix out of the game."
- Buttons **"Remove"** and **"Cancel"**. For a fix that changed the game's launch options (FC 27) with Steam open, the text ends " Steam quits first: it rewrites the game's launch options." and the buttons are **"Quit Steam and Remove"** and **"Cancel"**: Steam is quit, then the installer runs with `--restore`. With a game running, alert O instead, with its removal text, and nothing runs.

**N. Alert "Steam is open"** (`Model.confirmSteamClosed`), before installing a fix that switches rows on in a game's launch options, with Steam open (`GameRowWords.steamAsk`; `--steam-ask` prints the question and its buttons for the tests).
- A fix that goes in by itself: "<game>'s fix is switched on in the game's launch options, which Steam writes over while it is open. Quit Steam and the fix is switched on now. With Steam left open the files go in and the fix stays off until you switch its row on in the game's Compatibility page." with **"Quit Steam and Install"**, **"Install with Steam Open"** and **"Cancel"**. With a game running: "… A game is running, so Steam is left open: the files go in now and the fix stays off until you install again with Steam closed, or switch its row on in the game's Compatibility page." with **"Install"** and **"Cancel"**. Several fixes start "These fixes are switched on…".
- A fix installed from the window only (FC 27) is never offered "Install with Steam Open", which its installer refuses (steam-launch-options.pl: "Quit Steam first"). Not installed yet, or half in place for its launch options (or for a reason the window does not know): "<game>'s fix changes the game's launch options. Steam quits first: it rewrites them while it is open." with **"Quit Steam and Install"** and **"Cancel"**. Installed again (installed, an older build, needing repair, or half for another reason), its launch options already in place: no alert, and it goes in with Steam open.

**O. Alert "A game is running"**, for a fix installed from the window only that changes the game's launch options, while any game runs (a wineserver is running): "Quit it, then Steam, and install again." with **"OK"** alone. From Remove Fix… the text is "Quit it, then Steam, and remove the fix again." (until 2026-12-09 it said to install again there too). Nothing runs. `--steam-ask` prints the text after the button. Until 2026-12-09 the Steam alert offered "Install", which failed.

**P. Alert before an install by hand** (`Model.installByHand`, `GameRowWords.ask`; since 2026-12-09), from the button of a fix installed from the window only, after the checks Q and R and alert O. Its title, text and first button are the installer's `# MGVF-BY-HAND-ASK: <title> | <text> | <button>` (games.json's `byHandAsk`):
- Ori and the Will of the Wisps: **"Compile the shaders now?"**, "It takes 5 to 30 minutes and the Mac works hard meanwhile. Keep the game closed until it is done. Do it again after an update to macOS, NotProton or the game.", **"Compile"** and **"Cancel"**.
- EA SPORTS FC 27: **"Install your Live Editor?"**, "Next you choose the Live Editor folder you downloaded and unpacked, the version for this game update. Live Editor is not part of MacGameFix: you use it at your own risk, offline only. Do it again after each game update.", **"Choose Folder…"**, **"Special Instructions"** (a fix with special instructions: they open, and nothing is installed) and **"Cancel"**.
- With Steam open where Steam must quit first (a first install of FC 27, or half for its launch options: `GameRowWords.needsSteamClosed`), the text ends " Steam quits first: it rewrites the game's launch options." and the first button reads "Quit Steam and " followed by it (**"Quit Steam and Choose Folder…"**); alert N is not shown then. Installed again with Steam open, nothing is said of Steam.
- Install Again… on a fix that takes a folder (FC 27), installed or half in place, whose `--status` does not say "MacGameFix has no copy of" the folder (`GameRowWords.keepsFolder`): the text is "MacGameFix has a copy of the folder you chose before. Keep it, or choose a new one." (with " Steam quits first: it rewrites the game's launch options." where it does), and the buttons **"Keep the One in Use"** (no panel: the installer gets "keep"), **"Choose Folder…"** (panel S), **"Special Instructions"** and **"Cancel"**. Until this alert came, the installer's own chooser kept the copy in use on Cancel. Choose New Live Editor… (needing a new one) asks as a first install.
- Update ("Update ready") shows none. A catalog without the line shows none either, and alert N asks about Steam as before.
- `--by-hand-ask <catalog folder> <game> quits|stays [<state> <note or ->]` prints it.

**Q. Alert "Close <game> first"**, from that button while the game runs (`isRunning`, the game's executable in a process's command line): "Its fix cannot go in while the game runs." with **"OK"**. Nothing runs. Until 2026-12-09 the installer refused after the click.

**R. Alert "Not enough free space"**, from that button for a fix whose catalog names the space it needs (the installer's `# MGVF-BY-HAND-SPACE: <GB> | <folder under the home>`, games.json's `byHandSpace`; Ori and the Will of the Wisps: 3 GB in ~/Library/Caches), when the volume has less, counted as the installer's df counts it: "Needs about 3 GB free; this Mac has <n.n> GB." with **"OK"**. Nothing runs. Until 2026-12-09 the installer refused a moment after it started. `--space-ask <GB> <bytes>` prints it.

**S. Folder panel**, for a fix that takes a folder of the person's (the installer's `# MGVF-BY-HAND-FOLDER: <variable> | <prompt> | <files> [| <wrong folder>]`, games.json's `byHandFolder`; EA SPORTS FC 27), after alert P: macOS's open panel, the window's own (since 2026-12-09; until then the installer opened osascript's folder chooser, which could open behind the window while the row showed a spinner):
- Folders only, one. Message "Choose the Live Editor folder you unpacked: the one with Launcher.exe and FCLiveEditor.DLL.", button **"Use This Folder"**. It opens in the folder chosen last for the game (`chosenFolders` in `automatic.json`), so choosing it again is one click.
- The folder, or exactly one folder inside it, has to hold Launcher.exe, FCLiveEditor.DLL and FakeEAACLauncher/EAAntiCheat.GameServiceLauncher.exe, none of them empty, as the installer checks it (`ByHandFolder.find`). Otherwise alert **"Not the right folder"**: "That folder has no Live Editor in it. Choose the unpacked folder with Launcher.exe." (the catalog line's optional fourth field, `wrong`; a fix without it says "That folder does not hold <files>.") with **"Choose Again…"** (the panel again) and **"Cancel"**. Nothing runs.
- Cancel in the panel: nothing runs and the row stays as it was (until 2026-12-09 a cancelled chooser read as a failure).
- The folder found goes to the installer as `MGVF_LIVE_EDITOR`. Every install from the window passes it, the folder or "keep" (the Live Editor in use stays: Update, or Keep the One in Use in alert P), so the installer's own chooser never opens from the window. `--by-hand-folder <catalog folder> <game> <folder>` prints what is found.

**T. Alert on quitting while a fix is installed** (`WindowApp`, `GameRowWords.quitAsk`; since 2026-12-09), from ⌘Q, the Dock's Quit or the menu bar's Quit MacGameFix (the app comes to the front for it): title **"The fix for <game> is still being installed"** (**"… is still being removed"** for Remove Fix…), the text the row's step followed by ". " ("Step 3 of 4: compiling the shaders — 42 %. "; nothing before the first step or from an installer that writes none), then:
- where Stop works at that step, for an install: "Stop it and quit: nothing is changed." with **"Stop and Quit"** (Stop, then the app quits once the installer has ended) and **"Keep Going"**;
- elsewhere, and for a removal: "MacGameFix quits once it is done." with **"Quit When Done"** and **"Keep Going"**.
- Busy with something that is no install (a scan), the app quits when it ends, without asking. Until 2026-12-09 every quit waited without a word, up to Ori's 30 minutes. `--quit-ask` prints it.

**U. Sheet "<game>: before you play"** (`BeforePlaySheet`; since 2026-12-09), after an install that worked of a fix whose catalog has `# MGVF-BY-HAND-AFTER: <title>` (games.json's `byHandAfter`, for any fix since 2026-12-12; EA SPORTS FC 27's and F1 25's "Before you play", F1 25's only when installed from the window): the lines its installer wrote after "installed" (`GameRowWords.afterInstalled`), each a paragraph, selectable; one that starts "WARNING: " in orange and semibold, without those words. FC 27's: "AT YOUR OWN RISK. MacGameFix takes no responsibility for failures in the game. …" (the warning), "Steam's Play now starts EA SPORTS FC 27 with Live Editor; F9 shows its window in the game.", "The first Play only has Live Editor's launcher write its settings, and asks you to press Play again.", "Each Play also adds EA's newest squads, when there are new ones: Customise > Squads > Load Squads.", "On the game's Compatibility page in NotProton, "Play opens" chooses Live Editor's launcher window, or exception notes for a report." and "A new version of Live Editor: download and unpack it, then choose it with Install Again… or Choose New Live Editor… in Games." Buttons: **"Open Steam Again"** where the install quit Steam (tooltip "MacGameFix quit Steam to change the game's launch options."), and **"Done"** (Return). Until 2026-12-09 these lines were in Settings › Log alone, and FC 27's install is too short for its notification. `--after-installed` prints the lines.

**L. Alert "Change <game>'s app?"** (MacGameFix.swift:415-433)
- Opened by Game fixes' Install, in Improvements › NotProton plugins, and by the notice's Install, when a fix to install changes a macOS game's app; today only Cyberpunk 2077's (a NotProton game's row in Games, which has no Install Selected). With several such rows the title is "Change <n> games' apps?". Also opened, for that one row, by turning its Keep on.
- Game fixes' Install asks once for each such game (2.1.1, `Model.gameFixes`): in the Keep form as it turns the game's Keep on; the install that follows does not ask again. A game kept already is not asked: its Keep question said the agent changes the app without asking again, and the kept loop would undo a Cancel at its next look. Only a game that cannot be kept and is still to install gets the install form. Cancel leaves that game out of the install, with its Keep off, and the other games' fixes go in. Until 2.1.1 it asked twice, and a Cancel at the second question stopped every game's fix while every game stayed kept.
- Text, one row: "MacGameFix writes the recipe's bytes into its executable and signs it again ad hoc, so the developer's signature no longer covers the executable. macOS may ask you to allow MacGameFix under App Management. Remove puts the original back from the copy MacGameFix keeps."
- Text, several rows: "MacGameFix writes the recipe's bytes into the executables of <names> and signs each again ad hoc, so the developers' signatures no longer cover them. macOS may ask you to allow MacGameFix under App Management. Remove puts the original back from the copy MacGameFix keeps." The names are joined by the system's list format ("A and B", "A, B, and C").
- From Keep, the text ends with " With Keep on, the agent does this in the background whenever the fix is missing, after a game update too, without asking again." and the first button is **"Keep"**.
- **"Install"** goes ahead with every selected row. **"Cancel"** installs nothing. Removing asks nothing.

---

## 4. The menu bar item (`MenuBar.swift`)

It only exists while the agent runs: "Run from the menu bar" is on.

**Icon** (165-185)
- A raccoon, drawn as a template image, with a dot by the ear when something new happened since the window was last opened. "Something new" means a failure, or a catalog or module event (Automation.swift:126, 211).
- With "Show the controller's battery" on and a controller connected, the lowest battery is shown:
  - "Raccoon and gamepad": raccoon, gamepad, then " NN%"
  - "Gamepad": gamepad (with a dot when there is news), then " NN%"
  - "Battery only": no image, just "• NN%" or "NN%"
  - With no controller, every choice except Gamepad falls back to the raccoon.
- Accessibility label: "MacGameFix: something new to look at" or "MacGameFix", plus ", <pad> battery <n> percent".

**Menu**, rebuilt each time it opens (192-249):
1. **"MacGameFix"** in bold (not clickable).
2. Either "No game is marked “Keep it applied”." or "Keeping 1 fix applied" / "Keeping <n> fixes applied". A fix installed from the window only is never counted here. It counts the games kept already: a game whose Keep switch reads on in Games because the agent takes it up at its next pass is counted once that pass keeps it.
3. Indented counts, each with an icon:
   - "<n> in place" (checkmark)
   - **"<n> to review…"** (eye). This is the only clickable count: it opens the window with only those games shown (`--review`). It counts the kept games the agent reported "Failed", "Folder not found" or "Cannot be installed here" (MenuBar.swift:31).
   - "<n> waiting for a recipe" (hourglass): a kept game whose fix is made for each game build, after an update its catalog has no recipe for yet (MenuBar.swift:81). Not clickable, and not counted to review.
   - "<n> not looked at yet" (clock)
4. If controllers are connected, between separators: "<name>: NN%", plus ", charging" or ", charged", with a battery icon (211-221, 452-462).
5. "Looking at the games…" while a pass runs, otherwise "Last look: <time>".
   - Right under the title, when the agent found one: **"Update to MacGameFix <version>…"**, which opens the window.
   - Under that, since 2026-12-09, one line for each fix installed from the window only that the agent found needing installing again (`KeptLine.byHand`): **"Needs you: <game>…"** with a raised hand (`hand.raised`), its tooltip the agent's sentence ("Its fix needs installing again: <why>."). It opens the window on the games that need you (`--review`), as "<n> to review…" does. It goes once the agent sees the fix in place again, at its next pass. It is left out while the game's folder is not there (the game uninstalled or moved, or its disk away) and comes back, with no second notification, when the folder does; a folder that is there without the game forgets what the agent knew of it.
6. Separator, then one line for every update: "An update is available: <what>.", "Update check failed: <why>" or "MacGameFix <version> and its fixes are up to date."
7. **"Look at the Games Now"**: checks every kept game, and every fix installed from the window only, even if Steam didn't change it. Disabled while a pass runs, or when no game is kept and no fix installed from the window only is recorded (`KeptLine.lookable`; until 2026-12-09 a fix installed by hand alone left it disabled). `--menu-report` ends with "look now | on" or "look now | off".
8. **"Check for Updates"**, which reads **"Install the Update"** when a verified catalog is waiting.
   - It asks now about both catalogs and the app, and installs a newer catalog of either kind even in "Ask first" or "Off" mode, because the forced path skips the ask branch.
   - Afterwards it posts one notification with that same line.
10. **"Open MacGameFix…"**: brings an open window forward, or launches the window (286-297).
11. Separator, then **"Quit MacGameFix"**: asks any open window to quit (a window that is installing a fix asks first, section 3, T), then quits the agent (274-281).
    - The LaunchAgent only restarts after a crash. It comes back at the next login, or when the window is opened.

---

## 5. App menus, Settings window, shortcuts, command line, background agent

**Menus.** No custom commands are defined: there is no `.commands`, no `Settings {}` scene, and no SwiftUI MenuBarExtra.
- The menu bar shows only SwiftUI's standard menus for a window app. The app menu has no "Settings…" item; settings are the Settings *tab*.
- File › New Window (⌘N) opens a second window on the same model (`Model.shared`, since 2026-12-09; before, each window made its own model, scan and log). Not tried in the window.

**Keyboard shortcuts.** Only Return, as the default button:
- "Install Selected" (the CrossOver tab's Games, 968)
- "Open App Management…" (1157)
- "Done" in the Report sheet, the Every Game's Settings sheet and the per-game sheet (1396, 1925, 2051)

**Command-line flags**, all in one binary (2264-2514):
- `--agent`: the menu bar agent
- `--review`: opens the window with only the games to review
- One-off commands that print or write and then exit: `--agent-once`, `--menu-report`, `--pad-write`, `--pad-export <file>`, `--pad-report`, `--games-report` (named in the README), `--plugin-packages`, `--plugin-package <id> <folder>`, `--engine-report`, `--pad-game-report <appid> <path>`, `--probe-report <appid> <path> [symptom]`, `--probe-games`, `--pad-share-url <appid>`, `--pad-vibrates-url <appid>`, `--fix-report <game name> <path> [works|without]`, `--fix-works-url <game name>`, `--works-without-url <game name>`, `--engine-install|--engine-remove <root>`, `--update-from <dir> [--pubkey --kind modules]`, `--updates-report [--downloaded]`, `--games-rows` (what each NotProton row of Games says, then each row's ⋯ menu; with `--review`, the review toggle too), `--by-hand-watch` (records the fixes installed by hand found in place, as a Scan does), `--steam-ask <hand|auto> <state> <install|remove> <steam-open|steam-closed> <game-running|no-game> <reason|->` (the Steam question, for the tests), `--install-outcome <code> <yes|no> <install|remove> [stopped|report <game>]` (a row's failure line, the installer's lines on standard input), `--plugins-summary` (the sentences for the rows of an install or a removal, the lines of `--plugins-install` or `--plugins-remove` on standard input), `--plugins-outcome <install|remove> <done|refused>` (what the plugins section shows, then "--" and the Log's entry, the same lines on standard input), `--plugins-notice` (the plugins section as the notice above the tabs shows it, the section's lines on standard input), and, for an install by hand (section 3, P to U): `--by-hand-ask <catalog folder> <game> <quits|stays>`, `--by-hand-folder <catalog folder> <game> <folder>`, `--install-step <line> <fraction|->`, `--can-stop <catalog folder> <game> <step line|->`, `--running-lines <seconds since start> <seconds since a step or progress>`, `--space-ask <GB> <bytes free>`, `--quit-ask <game> <stoppable|not> <step line|-> <fraction|->`, `--after-installed` (lines on standard input) and `--install-run <game> <folder> [stop-at <step>]` (the installer run as the window runs it, Stop and the wait for the lock included), `--new-signing-key <file>`, `--make-catalog <out> --key <file> [--from]`
  - `--fix-report`, `--fix-works-url` and `--works-without-url` (2404-2433) find the game in Games by its catalog name and ask its installer, as the window does. Each refuses as its button would, printing "<game>: <state>; <It Works…|Works Without the Fix…> needs <Installed|Not installed>" and exiting 1, and writes the report or prints the form's link otherwise. The rule is the buttons' own (`FixReport.target`), on the game's row whether it can be selected or not: the window's row menus also need a row that can be selected (`GameRowWords.canReport`). They have no window: `MACGAMEFIX_SESSION_LOG`, a file standing for Settings › Log, gives the game's blocks to the report and the log field as the window's log would (2400-2403); without it, the report's Settings › Log section says none. The tests use it.

**Background agent** (`--agent`)
- It is a LaunchAgent with label `io.github.macgamefix.agent`. It starts at login and restarts only after a crash (Automation.swift:705-725).
- It does a pass at start and every 120 s (MenuBar.swift:114-118). Battery readings refresh every 60 s and when a controller connects or disconnects.
- Each pass (Automation.swift:279-397) does the following.

*Fixes catalog.* At most once an hour (`updateMinutes`), if updates are on.
- In "Ask first" mode it only verifies the signature. Once per version it notes: "New fixes are ready (catalog <n>). Install them from the menu bar or MacGameFix's Settings."
- In "Automatic" mode it installs, then notes "New fixes: <names>" or "The fixes were updated."

*The games on this Mac that new fixes touch* (`Agent.noteGames`). When another fixes catalog comes into use, however it came (taken by the agent, by "Update" in the window, or inside a new MacGameFix), once for each catalog:
- "A newer fix is ready for: <games>." names the games not marked Keep whose installed fix has a newer build in the catalog. Nothing is installed in them.
- "MacGameFix now has a fix for: <games>, on this Mac." names the games here that the catalog had no fix for before.
- Each is followed by where the fix is installed from, one notice for each (`Agent.Hint`, the user, 2026-12-08):
  - a NotProton game: "Game fixes, in MacGameFix's Improvements › NotProton plugins, installs it; a game marked Keep gets it by itself." (for a new fix, without "; a game marked Keep …"), while the Game fixes entry is not installed;
  - a NotProton game whose Keep the user turned off, whatever its fix (2.1.1; until then only a fix NotProton's Game fix row loads, the others read the Game fixes sentence, which installing the entry no longer makes true), and, with the entry installed, a game whose fix NotProton's plugins do not load (`Agent.adoptable` false, Cyberpunk 2077's among them; 2.1.1: until then it read the Game fixes sentence, which is not true for a game Steam installs after the entry): "Turn Keep on for the game in MacGameFix's Games tab, and MacGameFix installs it.";
  - a fix installed from the window only: "Install it from MacGameFix's Games tab.";
  - a game played in CrossOver: "Install it from MacGameFix's CrossOver tab; a game marked Keep gets it by itself." (for a new fix, "Install it from MacGameFix's CrossOver tab."), followed, unless the person turned the tab on (`crossOver` true), by "If MacGameFix has no CrossOver tab, turn on Show CrossOver Tab in its Settings.": the agent cannot tell whether the window shows the tab by itself.
- A game in the CrossOver tab whose fix works only with NotProton is never named.
- While the Game fixes entry is installed (`gameFixes`), neither names a NotProton game whose fix NotProton's Game fix row can load, unless the user turned its Keep off: the agent installs that one itself (below).
- Both show the menu bar's dot. Each game's installer is only asked its state. A game Steam is still writing is not asked.
- The first look only learns which fixes there are and says nothing. In "Ask first" mode no game is named while the catalog waits: it is not downloaded yet.
- A game marked Keep is left to the look at each kept game, below, which installs the newer build.

*Wine modules catalog.* The same as the fixes catalog, with "New Wine modules are ready (catalog <n>). Install them from the menu bar or MacGameFix's Settings." and "The Wine modules were updated."
- That message says "Settings", but the window's install button for modules is in the Wine Modules tab.

*Wine modules in each CrossOver*, when modules updates are on (Engine.swift:198-249).
- For each install that is on, or a new runner covered by "New CrossOver builds too", that is behind:
  - **CrossOver apps, and everything in "Ask first" mode**, are only reported, once: "<name> needs <newer Wine modules | the Wine modules again: something replaced them, such as a CrossOver or NotProton update | the Wine modules: it is a new CrossOver build>. Install them from MacGameFix's Wine Modules tab."
  - **Runners in "Automatic" mode** get the modules installed once that CrossOver's games are closed: "Wine modules updated in / put back in / installed in the new <name>."
  - A failed install gives "The Wine modules could not go into <name>: <last line>."

*Game Mode.* MacGameFix has no switch for it since 2026-11-28 (NotProton does it for its games). What the switch left on a Mac where it was on, the links and the helper apps, is taken away once (GameMode.swift), and the agent's output says "Game Mode for CrossOver's games is no longer part of MacGameFix: its links and helper apps were taken away".

*Shaders.* If it is on, for each game NotProton runs whose four Metal cache files differ and are held by no process, the fullest is copied over the others (ShaderCache.swift). The agent's output has a line for each: "<bundle>: the fullest shader cache copied over <n> other(s)". Nothing is shown in the window or as a notification.

*Game Feel.* If `pad.json` exists:
- It refreshes `pad-exes.conf`, reads new lines from the modules' log, and asks the Steam store about new games.
- If the store taught it anything, it rewrites `pad.conf` and `pad.d/`.

*The NotProton games Steam installs after the Game fixes entry* (`Agent.adoptFound`). While `gameFixes` is true and Settings › Steam is on (`RowsByGame.switchesOn`, since 2026-12-20), with Steam and NotProton closed, or with either open for a game whose switches are in its launch options already (below):
- On a Mac from before the setting, the entry's state is read once and recorded (`notproton-game-fixes-ahead.sh --status`). No game is recorded in `keepDeclined` then: an earlier MacGameFix lost the Keep of NotProton games when their fixes moved to the plugins, and the agent takes them up again (the user, 2026-12-08).
- Each NotProton game found whose fix NotProton's Game fix row can load, not kept, not in `keepDeclined`, settled in Steam, not running and, for a fix that needs the prefix, with its Steam Play prefix made (Forza Horizon 5 and 6 after their first start), is looked at when its build or the catalog changed, or after 6 h.
- A fix already in place (laid down ahead), not needed, or waiting for a recipe: the game is marked Keep, and nothing is said. A fix in place beside the game, where an earlier MacGameFix put it while the game counted as CrossOver's, is installed again by the row, which takes it from beside the game (under NotProton nothing goes beside the game, the user, 2026-12-08); where the row cannot load it, the game is not taken up, its fix stays beside it, and once for each Steam build: "NotProton's plugins cannot load this fix here: <why>. The fix beside the game stays there, and MacGameFix does not keep it."
- While Steam or NotProton is open, each such game has its installer asked `--status` (which changes nothing) once for each Steam build and catalog, with "everything", or after 6 h. The user's rule of 2026-11-28, nothing into NotProton's folder or Steam's launch options while either is open, is narrowed on 2026-12-14: writing the launch options still needs Steam closed, but a fix's files go in with Steam and NotProton open once its switches are there. So a game whose fix that pass would install and whose status says `switches: on` (the Game fix row's switches written ahead by `RowsByGame`, with Steam closed) is installed now by the row, its files only (`MGVF_FILES_ONLY=1`), as with both closed, and kept: "The fix is installed by NotProton's Game fix row; MacGameFix keeps it after updates." An installer that finds a switch missing after all refuses with status 75, having changed nothing: no failure, the game waits. Only an installer that opts in (`NP_FILES_WITH_STEAM_OPEN=1`) says `switches:`; Forza Horizon 5's and 6's and Phantom Blade Zero's do not. A game running is not asked its `--status`; one started while its install waited for the install lock gets no installer (`Fixer.run`, `unlessRunning`) and is looked at again once it is closed. Any other game whose fix that pass would install is named once for each Steam build and catalog (the user, 2026-12-14): "Its fix goes in by itself once Steam is closed.", "… once NotProton is closed." or "… once Steam and NotProton are closed." A fix it would keep with nothing run, or one it would refuse, is not named. What was looked at and said is remembered under `wait:` in the agent's memory, apart from the game's `adopt:` memory.
- Otherwise its fix is installed by the row and the game is marked Keep: "The fix is installed by NotProton's Game fix row; MacGameFix keeps it after updates."
- Refused, once for each Steam build, not kept: the installer's reason, "The installer cannot install the fix here.", or "NotProton's plugins cannot load this fix here: <why>."
- A failed install, once for each build and catalog, with a report link, not kept: "The installer failed (status <n>)." or "The fix did not take."
- The settings are read again before each game and before they are saved: a game whose Keep the user turned off meanwhile is not kept, and if the entry was removed meanwhile the fix just installed is taken out again and nothing is said.

*Each kept game*
- It skips a game that is not in the catalog, whose folder no longer matches, that Steam is still writing (StateFlags ≠ 4), or that is running.
- It checks a game when its build or the catalog changed, when "everything" was asked for, or after 6 h.
- Messages:
  - "The fix is in place." (only after an earlier state that was not installed)
  - "The fix is updated to the newer build."
  - "Steam changed the game; the fix is back in place."
  - "The fix was missing and is back in place."
  - "A recipe for this build arrived; the fix is in place." (after waiting for one)
- Where the game is played is asked as the window asks it (`Libraries.Placement`, with `crossOverGames`).
- A NotProton game whose fix NotProton's Game fix row can load is put back by the row. Where the row cannot load it and the fix is not in, nothing is put beside the game instead, and it says once for each Steam build, not as a failure: "NotProton's plugins cannot load this fix here: <why>."
- A fix that goes into NotProton's plugins or Steam's launch options waits while Steam or NotProton is open, and goes in at the next pass with both closed. Since 2026-12-14 a fix by the row whose status says `switches: on` is put back with them open, its files only (`MGVF_FILES_ONLY=1`), so a Steam update of a kept game gets its fix back at once. A game that waits (its switches off, or a refusal with status 75: a switch missing after all) is told once for each Steam build and catalog, "Its fix goes in by itself once Steam is closed." (or NotProton, or both), and is remembered under `wait:`: its `--status` is not asked again while they stay open, until another build or catalog, "everything" or 6 h.
- A game played in CrossOver gets its fix beside the game.
- A fix in place the other way is installed again, which moves it: "The fix moved from beside the game into NotProton's plugins." or "The fix moved from NotProton's plugins to beside the game, for CrossOver."
- A game played in CrossOver whose fix needs more than files beside the game is never run, and it says once for each Steam build: "Its fix works only with NotProton, and the game is played in CrossOver: nothing was installed."
- Waiting, not a failure, with no report link and no dot: "No recipe for this build yet; MacGameFix puts it back when one arrives." It runs the installer only to ask its state, never to install, and says this once for each Steam build, however many catalogs or rechecks come before a recipe (Automation.swift:351-360). The menu bar shows the game as "Waiting for a recipe".
- Refused by the installer, not a failure, with no report link and no dot: for "Cannot be installed here", and for "Half installed" on a fix that changes a macOS game's app, the message is the installer's reason (see the blockers in 2.1), or "The installer cannot install the fix here." without one. It runs the installer only to ask its state, and says this once for each Steam build (Automation.swift:334-350). The menu bar shows the game as "Cannot be installed here", with that reason, and counts it to review.
- Failures, which carry a report link:
  - "The installer found nothing in the game folder for the fix to ride on."; since 2026-12-12 its "Why:" reason where it gives one, and "The installer stopped before it could check the fix; the report has its reason." where its `--status` stopped on an "error:" line, whose lines (the indented ones under it too) go in the report. The pass that takes up games found in place says "The installer stopped before it could check the fix." there, without a report.
  - "The installer failed (status <n>)."
  - "The fix did not take."

*Each fix installed from the window only* (`Agent.byHandPass`, since 2026-12-09; the user chose a notification and the menu line, decision 2). The window records such a fix after an install that worked, with its folder and prefix (`automatic.json`'s `byHandInstalled`), and takes it out after a removal that worked. A Scan also records one it finds in place that is not recorded yet, such as Ori's shaders compiled before 2026-12-09 (`Model.byHandToWatch`; `--by-hand-watch` does the same for the tests and prints "watched | <game>"). The agent never installs it:
- It asks its installer `--status` alone, with `MGVF_STATUS_ONLY=1`, when Steam's build of the game, the macOS build or the catalog changed, when "everything" was asked for, after 6 h (NotProton's runner or D3DMetal may have changed), and at every pass while it needs the person. It skips a game whose folder no longer matches or that Steam is still writing, and the whole look while an installer holds the install lock (the window compiling Ori's shaders).
- From in place (or a first look) to "broken" or an older build, once, as a notification titled with the game: "Its fix needs installing again: <the installer's "Why:" reason>." (or "Its fix needs installing again." without one). For example "Its fix needs installing again: macOS changed since the shaders were compiled." and "Its fix needs installing again: the game updated since your Live Editor was installed." Not a failure: no report link and no dot.
- The catalog's notice "A newer fix is ready for: …" leaves such a game out while it is recorded: the line above says it.
- A fix no longer recorded is forgotten, and so is what it knew of one the catalog no longer has or whose folder is there without the game. A folder that is not there at all keeps it: the disk may be away.

*Notifications.* Every event from the pass becomes a notification. The newest 50 events are kept for Settings › Recent (Automation.swift:213-216, 395).

---

## 6. Files and permissions

**`~/Library/Application Support/MacGameFix/`** (Core.swift:19-25 and the other files)

| Path | Contents |
|---|---|
| `automatic.json` | Settings: kept games, update modes, which CrossOvers are on or off, battery and icon choice, last-seen date, whether the Game fixes entry is installed (`gameFixes`), the games whose Keep the user turned off (`keepDeclined`), whether the CrossOver tab shows (`crossOver`) and the games moved to CrossOver (`crossOverGames`, written by the window alone) |
| `agent-state.json` | The agent's memory and its events |
| `installer.lock` | Lock so the window and the agent never run an installer at once |
| `catalog/<version>/`, `catalog/current` | Downloaded fixes catalogs; two versions are kept |
| `modules/…` | The same, for the Wine modules |
| `engine-backup/` | CrossOver's own files, kept while the modules are in (Engine.swift:71) |
| `app-backup/<bundle id>-<build>/` | The original executable and `_CodeSignature/CodeResources` of a macOS game whose app a fix changed (Cyberpunk 2077), and `apps`, the app or apps it is kept for, one path a line. Kept until the fix is removed from every app listed; a copy kept for another build of the same app is deleted at the next install or removal that works (Core.swift:27; `fixes/install-cp2077-denoiser.sh`) |
| `pad.json` | Everything Game Feel keeps |
| `pad.conf` | Every game's options. First line: "# Written by MacGameFix (Game Feel); read by its Wine modules. Edit it there.". Keys: `bluetooth`, `motor_power`, `edge`, `haptics_gain_cable`, `edge_haptics_gain_cable`, `haptics_gain_bluetooth`, `edge_haptics_gain_bluetooth`, `xinput`, `rumble`, `trigger_r2`, `trigger_l2`, `trigger_r2_with_l2`, `trigger_l2_with_r2`, `trigger_r2_replace`, `trigger_l2_replace`, `diagnostics=on` (Pad.swift:119-148, 528-548) |
| `pad.d/<appid>.conf` | One game's differing lines and its Diagnose setting, headed "# <name>"; for a game shown as a DualShock 4 also `pad_as=dualshock4`, `bluetooth=wired`, `edge=edge` and its XInput line (Pad.swift:107-148). Removed when no longer needed |
| `pad-exes.conf` | Exe name to app ID, for CrossOver bottles (Pad.swift:768-834) |
| `GameMode/` | Left by the Game Mode switch MacGameFix had until 2026-11-28: its helper apps and `scan.json`. Taken away by the agent's next pass or when the window opens (GameMode.swift). |

**Other locations**
- `~/Library/LaunchAgents/io.github.macgamefix.agent.plist`: the agent's job (Automation.swift:707).
- `~/Library/Logs/MacGameFix-agent.log`: the agent's output (Automation.swift:713).
- `/tmp/macgamefix-<uid>/pad.log`: the Wine modules' log. The modules write it; the app reads it. It can be moved with `MACGAMEFIX_PAD_LOG`, and it is emptied on restart (Pad.swift:459-462, 561).
- `$TMPDIR/winetemp-*/<exe>`: the links the Game Mode switch left, those that point into `GameMode/`; taken away with it (GameMode.swift).
- Inside each game folder and prefix: whatever that game's installer puts there. Spider-Man 2's tools are cached in `~/Library/Caches/MacGameVideoFix` (README:373-379).
- Reports: wherever the user saves them, ~/Downloads by default. The export goes wherever the user saves it.
- `games.json`, in the app's Resources or a downloaded catalog: one row per game. Its `logs` (optional, decoded as `Game.logs`, Core.swift:150-152) names the logs the fix writes beside its DLL, from the installer's `# MGVF-LOG:` line; `fixes/check-builds.sh` checks that a source in `fixes/` or `tools/` writes each name, that a DLL of the installer carries it, that no DLL of ours writes another log beside itself undeclared, as a narrow or a wide (UTF-16) string, and that a built app's games.json carries each installer's names.
- App preferences (domain `io.github.macgamefix`): `extraFolders`, `reportPerPage`, `gameFeelPerPage`.

**Network.** Users may want to know about these:
- The GitHub API at `releases/latest`, for catalog checks.
- Steam's public store API, once per installed Steam game (never for a game added to Steam from outside it), to learn whether it lists the DualSense: `https://store.steampowered.com/api/appdetails?appids=<id>&filters=categories` (Pad.swift:389). It runs from Game Feel and from the agent.

**Permission prompts**
- **App Management**
  - Triggered by any install or removal of modules in a CrossOver *app*, by the once-per-launch check, and by "Check Again".
  - macOS shows its own notification; its text is not in the code. The comment at 821-823 says the app deliberately shows no alert of its own.
  - The app's own texts about it are the "Change CrossOver itself?" alert (B) and the Wine Modules notice (2.2).
  - NotProton runners need no App Management (508).
  - Installing or removing Cyberpunk 2077's fix writes into the game's app and may meet the same refusal. The app does not probe for it; the installer says "macOS did not let MacGameFix change <app>." and points to App Management, in Settings › Log.
- **Notifications**: the agent asks for alert permission when it starts (Automation.swift:678). The prompt is macOS's standard one.
- **First launch**: a notarised download is expected to open after macOS's usual question for an app from the internet; not measured, since no MacGameFix build has been notarised so far. One that is not notarised (the releases signed ad hoc, before the Developer ID, or a build without one) is blocked by Gatekeeper. The README says "Right click > Open" once on macOS 14 and, from Apple's notes, "Open Anyway" in System Settings › Privacy & Security on macOS 15 and later, which has not been tried with MacGameFix (README:544-554).
- Not requested in the code: Input Monitoring, Bluetooth, or folder access. The pad tries use IOHID and CoreAudio directly. I can't tell from the code whether macOS asks for anything for those, so check it on a real Mac.

---

## 7. Suggested screenshots (clicks from launch)

**Games**
1. Games tab, normal: launch, wait until the status line says "<n> game(s) found."
2. All fixes: click the "All fixes" segment. The "Not on this Mac" rows and the "<n> fix(es), …" count show.
3. Fixed, nothing fixed: click "Fixed" on a Mac with no fix installed. Shows "No game is fixed yet.", "Show All Games" and the "Supported: …" list. Type a name no game has in "Search games": "No game matches "<search>" under this filter."; Show All Games brings every game back and clears the search.
4. Installing: on Ori and the Will of the Wisps, click the row's own "Install…" in its Status cell. The spinner and "Installing <game> (1 of 1)…" show. In the CrossOver tab: select a row, click "Install Selected" (or press Return).
5. Goes into: on KINGDOM HEARTS, NieR or NINJA GAIDEN 3, a NotProton game started once from Steam for macOS shows its prefix; one never started shows the orange blocker "Start the game once from Steam for macOS with NotProton, then Scan again." The menu itself shows only with two places, which a NotProton game rarely has (see the Goes into cell).
6. Tooltips: hover the Game column (folder and why), the Requires note, and the Keep switch (in a row with its fix in place and in one without). Turn a Keep switch off on a row with its fix in place: "Remove the fix?" asks once, and Cancel leaves the switch on.
7. Add Folder: click "Add Folder…" to show the folder picker and its message.
8. Review mode: this needs a kept game that failed in the background, or a fix installed by hand that the agent found needing installing again (menu bar › "Needs you: <game>…"). Menu bar icon › "<n> to review…" (or "Needs you: <game>…") opens the Games tab with "Needs you (<n>)" on, and the orange "In the background: …" line with "Report on GitHub…".
9. It Works… and Works Without the Fix…: open the ⋯ menu of a game whose fix is installed, and right-click the same row: the two menus match. Choose It Works… for the Save panel, then the `fix-works.yml` form filled in. Remove a fix with Remove Fix… in the same menu and choose Works Without the Fix… for `works-without-fix.yml`. A row waiting for its first start has both greyed. Check the ⋯ at 720 pt and 830 pt, with the review toggle and the search field showing. In the CrossOver tab, select a game and use the two buttons under the table. Then, with a row Installed, move the fix's DLL out of the game folder in the Finder and choose It Works… without scanning again: no Save panel, the status line says "<game>: Not installed; It Works… needs Installed", and the row shows Not installed (not tried in the window; the command-line flags refuse the same way).

**Wine Modules**

10. Normal: click the Wine Modules tab and wait for "<n> CrossOver install(s) found."
11. Change CrossOver alert: turn on the switch of a CrossOver *app*, take the picture, then Cancel.
12. All alert: click "All", take the picture, then Cancel.
13. App Management notice: after macOS refused a change, the lock notice shows at the top. Click "Open App Management…" for the System Settings pane.
14. Behind: a row that is on but behind shows "Update" or "Install Again", and "Update All" appears.
15. Update waiting: set Settings › "Updates" to "Ask first" and wait for the agent's hourly check. The notice above the tabs appears with "Update".

**Game Feel** (needs modules installed in at least one CrossOver)

16. Tab: click the "Game Feel" tab.
17. Every Game's Settings: click "Every Game's Settings…" and take the top, then scroll for "Haptics strength" and "Trigger effects".
18. Effects popover: in that sheet, click "What Each Effect Does…".
19. Try running: connect a DualSense and click "Try for 30 Seconds" under Haptics strength. Without a pad you get "No DualSense or DualSense Edge is connected."
20. Per-game sheet with a preset: click Marvel's Spider-Man 2, F1 23, Nioh 3 or God of War. Change one option to show the blue title or dot and the "Use the Suggested" button, then scroll to "About this game".
21. Make a Report: in a per-game sheet click "Make a Report…" for the Save panel, then the `controller.yml` form in the browser. "Share These Settings…" gives the same with the settings form.
22. It Vibrates: in a per-game sheet click "It Vibrates…" for the Save panel, then the `vibration-works.yml` form, its title and fields filled in from the modules' log of the game's latest session. For the identity's field, play the game once with "Show the pad as a DualShock 4" on.
23. Export: in the Game Feel tab, click "Export…" for the Save panel.

**Report**

24. Tab: click the "Report" tab.
25. Report sheet: click a game. Capture "Looking through the game's folder…", then the findings rows.
26. Symptom picker: open "What goes wrong". Choose "The controller, its haptics or its triggers" to show the Diagnose toggle, or its "turn them on in Wine Modules first" text when there are no modules.
27. Save and open: click "Save the Report and Open an Issue…" for the Save panel, then the `game-report.yml` form.

**Settings**

28. Default: click the "Settings" tab.
29. Agent on: turn on "Run from the menu bar". The battery and Icon options become available.
30. Folders and log: expand "Folders searched (<n>)" and expand "Log" after an install.
31. When present: the "Recent" section, "New fixes ready (<n>)", and "<game>: folder gone" with "Stop Keeping It".

**Menu bar, notifications, first launch**

33. Icons: the plain raccoon; the raccoon with its dot; each of "Raccoon and gamepad", "Gamepad" and "Battery only" with a pad connected.
34. Menu: click the menu bar icon with kept games and a pad connected.
35. Notifications: the permission prompt the first time the agent starts, and a failure notification with "Report on GitHub…".
36. First launch: a notarised download's question ("downloaded from the Internet"); for an app that is not notarised, the Gatekeeper dialog, "Right click > Open" on macOS 14, and "Open Anyway" in System Settings › Privacy & Security on macOS 15 and later.

---

## README text that differs from the app

These matter for the guide. The quoted on-screen labels in the code are what users will see.

- The README calls the agent option *Run in the background, from the menu bar*; the label is "Run from the menu bar" (2101).
- The README calls the update choices *Install them automatically / Ask before installing them / Do not look for them*; the picker says "Automatic" / "Ask first" / "Off" (224-229).
- The README's icon choices are "raccoon and a gamepad, a gamepad, or nothing"; the picker says "Raccoon and gamepad" / "Gamepad" / "Battery only".
- The README says *Keep it applied*; the column is titled "Keep", and that phrase only appears in its tooltip and in the menu bar.
- The README describes an Update button "for every CrossOver app and NotProton runner". It only appears when a row that is on is behind.
- "Check Now" in the window and "Check for Updates" in the menu bar both install a newer catalog right away, whatever the update mode.
