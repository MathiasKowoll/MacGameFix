# Reporting a problem


[Open an issue](https://github.com/MathiasKowoll/MacGameFix/issues/new/choose) with the form that fits:

- **A game that does not work**, with a fix of ours or without one. In the **Report** tab, click the game and
  choose what goes wrong. MacGameFix reads the game's folder, without changing anything in it, and says what
  it is made of: its executable and the DLLs it imports, the graphics API, the engine, how it reads a
  controller, its videos by container and codec, its middleware and any anti-cheat. Follow the steps it gives
  for what goes wrong, then click **Save the Report and Open an Issue…** and attach the file to the form
  that opens. For a game played with NotProton it also says the runner the game starts with, the game's
  Steam launch options, the state of our fix as **Games** shows it, NotProton's own log lines about the game
  and the last lines of the Wine output NotProton kept for its last start. The report adds the game's own
  log when it writes one (Unreal's `Saved/Logs`, Unity's `Player.log`) and what the Wine modules saw of it.
  It names that game alone, writes your home folder as
  `~` and leaves your Mac's name out: of the CrossOver bottles whose Steam lists the game's library, it
  names only one that holds the game, and counts the others.
- **Controller, haptics or triggers.** In **Game Feel**, click the game, turn on **Diagnose this game**,
  play the moment that goes wrong, close the game, and click **Make a Report…**. It saves a file and opens
  the form; attach the file there. The report has MacGameFix's and macOS's versions, the Wine modules in
  each CrossOver, the game's settings and what the modules logged for it. It names that game alone and
  writes your home folder as `~`. Turn Diagnose off afterwards.
- **Settings that felt right.** In **Game Feel**, click the game, set it up and play it; with **Diagnose
  this game** on, the report also holds the haptics' levels and delays. Then click **Share These
  Settings…**: it saves the same report and opens the form with the game and every option it gets filled
  in; attach the file there and say how it felt. Shared settings that a report backs become the game's
  suggested settings in Game Feel.
- **A game that vibrates.** In **Game Feel**, click the game, play it with **Diagnose this game** on if you
  can, close it, and click **It Vibrates…**. It saves the same report and opens the form with the game, the
  controller, the connection and what the pad was shown to the game as (a DualShock 4 or a DualSense), as
  the Wine modules saw them in its latest session, what they saw it do, and the library it reaches the pad
  through, guessed from its folder; say what you felt and attach the file. One report is one controller on
  one connection: played on a cable and over Bluetooth, send two. Reports like this make the
  [list of games played for vibration](vibration.md).
- **A game fix does not work.** Copy the lines about the game from **Settings › Log** into the form.
- **A game fix works**, for the list of verified games. Play the moment the fix is for with the fix
  installed and close the game. In **Games**, open the game's **⋯** menu, beside its state *Installed*,
  or right-click its row, and choose **It Works…** (in the **CrossOver** tab, and in MacGameFix 2.1.0,
  select the game and click **It Works…** under the table). It saves the game's fix report and opens the
  form with the game, the versions and the fix's own log filled in, where it runs when the game's folder
  shows it (a Steam Play prefix of its own with a NotProton runner on the Mac, CrossOver bottles alone,
  or a macOS game), and the game's build when it is known. Choose the graphics backend the game ran on,
  which MacGameFix does not read, say what you played and whether it was tried without the fix, and
  attach the file. The fix's own log and the **Settings › Log** lines each go into the form when they fit
  in the link; what does not fit is in the report, and the form says so. The report is the **Report**
  tab's for the game with a section on the fix: what its installer's `--status` says, the files where it
  goes that are the catalog's by their SHA-256, the CrossOver apps or NotProton runners of the kind the
  game runs in with the D3DMetal builds each carries, this Mac's model, chip and macOS, the last 200
  lines of the log the fix writes beside its DLL (Mortal Kombat 11's, Marvel's Spider-Man 2's and God of
  War's write one), and the window's **Settings › Log** lines for the game, which it keeps only while it
  is open. It writes your home folder as `~`, leaves your Mac's name out, and names no CrossOver bottle
  but one that holds the game or that the fix went into. A game is verified from what was played, not
  from what should work.
- **A game works without its fix**, on a newer Game Porting Toolkit or CrossOver. Remove the fix first
  (**Remove Fix…** in the row's **⋯** menu or its right-click menu in **Games**, or turn its **Keep**
  off there; **Remove Selected** in the **CrossOver** tab), play the moment it was for and close the game.
  Each of them also stops keeping the game, so MacGameFix does not put the fix back while you play
  (until MacGameFix 2.1.1, **Remove Selected** did not, and the agent put the fix back at its next look). Then choose **Works Without
  the Fix…** in the same menu, now that the row says *Not installed* (in the **CrossOver** tab, and in
  MacGameFix 2.1.0, select the game and click **Works Without the Fix…** under the table). It saves the
  same report and opens the form with the game and the versions filled in, and the Game Porting Toolkit
  when the places it runs from carry one D3DMetal only. Reports like this are what mark a fix as no
  longer needed from a toolkit on.
