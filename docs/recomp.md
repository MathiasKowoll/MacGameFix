# Recomp: native ports


The **Recomp** tab (called Native until 2026-12-06) has the games that run as
Apple silicon programs built on this Mac from the copy you own, without
CrossOver or Wine. Every one of them is a static recompilation: the game's own
program translated to C and compiled for this Mac, which is what the tab is
named for. MacGameFix carries nothing of any game. There are two kinds.

**Built from sources** (`app/NativePort.swift`): Batman: Arkham Asylum and
BioShock Infinite, whose Mac versions are 32-bit Intel programs that macOS no
longer runs. MacGameFix gets the port's sources, runs their own build, shows
how far it is, and starts what was built. Sources that are not MacGameFix's
author's are taken at one commit, the one that was read; with the downloaded
sources at that commit there is no Update button, since it could bring nothing.

**With an installer of their own** (`app/NativeInstallers.swift`):
NightSightProductions' ports of DOOM (2016), DOOM Eternal, Wolfenstein: The
New Order, The Old Blood, II: The New Colossus and Youngblood, which never had
a Mac version. Each is released as a disk image with an installer that finds your
Windows copy of the game, builds the port in about a quarter of an hour, and
leaves the game's app in Applications. Their author agreed to MacGameFix
getting that installer and running it for the player. MacGameFix's author's
ports of Ori and the Will of the Wisps and Ori and the Blind Forest:
Definitive Edition (WotW-Recomp, OriDE-Recomp) come the same way; their
installers take longer, 20 minutes to an hour, and can also register the port
as a Steam Play tool for NotProton, so the game's own Steam entry starts it
and its saves sync with Windows through Steam Cloud. Their installers let you
choose the folder; MacGameFix finds the app there too, by its bundle
identifier. **Install** downloads
the installer of the port's latest release on GitHub: the signed catalog
(`fixes/native-installers.json`) names each port's repository and the file's
name there, and MacGameFix checks the download against the size and SHA-256
GitHub lists for that file, refusing and deleting any other. It takes the
installer out of its disk image and opens it; the installer's own window does
the rest. A file MacGameFix downloads is not quarantined, so macOS does not ask
before opening it, and NightSightProductions' installers are not notarized:
what stands for that question is the repository, which only the signed catalog
names, and the release's own size and SHA-256. It is the file a player would
download from the project's page, not a review of what the installer does.
When a port's author publishes a new release the button reads **Update**, with
no change to the catalog and no new app. If GitHub does not answer, the
release the catalog also names is used. These ports need the Windows release of the game, which Steam for Mac
installs through a Steam Play tool such as NotProton. While a port's installer
runs, the port reads **Installing…**, and Installed by itself when it is done.

**In Steam's library.** A port that leaves an app of its own (BioShock
Infinite's build, and the ports with an installer) can be added to Steam as a
non-Steam game with **Add to Steam**, where the port's own installer was not
asked to: an entry as Steam writes one, in each account's `shortcuts.vdf`, put
in before the end of the list with everything else left byte for byte, only
with Steam closed, and the list as it was kept beside it. **Play** then starts
the port through Steam, which counts the time and shows its overlay; where the
port is not in Steam, Play opens its app.
