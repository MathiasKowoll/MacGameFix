# Credits

Whose work each part of MacGameFix stands on, in detail. The short list is in the [README](../README.md#thanks).


- **`fh5-d3dmetal-fix` by xvferxedd** (GPL-3.0), originally at
  `github.com/xvferxedd/fh5-d3dmetal-fix`, a repository that is no longer
  online: the Forza Horizon 5 descriptor translation, D3D12 compatibility work
  and Xbox UDP diagnosis from which both source-built proxies derive.
- **[fh5-crossover-steam-fix](https://github.com/Andytizer/fh5-crossover-steam-fix)
  by Andytizer**, whose v1.0.1 preserved that source
  ([`upstream/source`](https://github.com/Andytizer/fh5-crossover-steam-fix/tree/main/upstream/source)),
  so it could be built here at all.
- **[Highball](https://github.com/gauthierpiarrette/highball) by Gauthier
  Piarrette** (GPL-3.0): the `tsshim` base, FH6 recipe and D3DMetal measurements
  behind the Forza Horizon proxies.
- **MACxus**, credited by xvferxedd for the FH5 profile: the NVIDIA identity
  the launch options still carry.
- **[witcher3-crossover-fix](https://github.com/tholtman1-del/witcher3-crossover-fix)
  by tholtman1-del** (MIT): the diagnosis of The Witcher 3's black screen and
  the rule that refuses the pipeline.
- **sbhaleraoopen** ([issue 26](https://github.com/MathiasKowoll/MacGameFix/issues/26)):
  the check that kept The Witcher 3's frame generation off under Wine, and the
  bytes it is found by; **maple-quartz18** confirmed them on 5.01c.
- **[SpiderMan2Fix](https://github.com/macprotips/SpiderMan2Fix) by macprotips.**
  The Spider-Man 2 fix is theirs; this adds a carrier that needs no DLL override,
  and a barrier after the volumetric fog copy.
- **[NFSUnboundFix](https://github.com/macprotips/NFSUnboundFix) by macprotips.**
  Need for Speed Unbound's fix is theirs: the cause in the shader pre-build and
  the six changes, which the recipe carries byte for byte. It improves on the
  first fix, by Ariel O in CodeWeavers' compatibility database, spread on Reddit
  by u/ales_sandr.
- **[Ori Shader Warmer](https://github.com/macprotips/ori-shader-warmer) by macprotips.**
  Ori and the Will of the Wisps' fix is theirs: the cause, the recorded list of
  combinations and the two programs. The installer downloads their release and
  runs it for a game NotProton starts.
- **[WolfAmongUsFix](https://github.com/macprotips/WolfAmongUsFix) by macprotips**
  (public domain): The Wolf Among Us Remastered's diagnosis and the `d3d11.dll`
  it installs, shipped as published with its source.
- **[yakuza6-cx-fix](https://github.com/macprotips/yakuza6-cx-fix) by macprotips.**
  Yakuza 6: The Song of Life's diagnosis is theirs: the game asks for 8x MSAA
  textures, which Apple GPUs do not have, and closes when they are refused. They
  offered it to MacGameFix, which builds its own DLL for the same change and
  credits them as co-author of the commit.
- **The God of War fix** comes from a r/macgaming post, "God Of War 2018 White
  Dot Fix (through Crossover)", whose author found the depth test behind the
  white specks.
- **[tombirdQAQ](https://github.com/tombirdQAQ)** found that God of War writes
  a stencil reference per kind of object in that pass, and made the fix loosen
  the test only for the characters' and small objects', so the grass is no
  longer drawn as solid shapes (#82).
- **[winevideo](https://github.com/Jfishin/winevideo)'s author** found why
  NINJA GAIDEN 3's movies never start (Wine's ASF Reader blocks its audio
  behind the video) and built the patched `qasf`, `quartz` and `winegstreamer`
  its fix installs (LGPL-2.1-or-later).
- **[TLin-Y](https://github.com/TLin-Y)** reported WARRIORS OROCHI 3 Ultimate's
  black videos (#2) with the Media Foundation log that showed where they open.
- **[d9vk](https://github.com/Sikarugir-App/d9vk) by Sikarugir-App** (zlib):
  the Direct3D 9 that NINJA GAIDEN 3 runs on.
- **Hrava** wrote the ntdll patch that makes Rosetta's CPU look like the one
  Phantom Blade Zero's Denuvo checks for (engine patch `0017`), which reached us
  in a package for that game with the D3DMetal fallback (`0018`).
- **[prsloan](https://github.com/prsloan)** found why Forza Horizon 6 never
  joined an online session on a Mac (two IPv4 options that macOS refuses on the
  game's dual-stack UDP socket) and wrote the ntdll patch that answers them
  (engine patch `0026`, #73), with its probes.
- **[NotProtonNot](https://github.com/NotProtonNot)**, NotProton's creator,
  wrote the four patches that let 2XKO through its copy protection under Rosetta
  (engine patches `0032` to `0035`: writecopy page-file views, drawing into
  another process's top-level window, device paths from GetMappedFileNameW and
  a GetPointerDevice stub), and handed them to us (#117, #119).
  They also found what Red Dead Online needs to connect on a Mac (TCP connections
  without TCP options) and handed us that fix too (engine patch `0037`, #129).
  They found that FATAL FURY: City of the Wolves needs the Unreal fix with all
  three halves on, and handed us the change that adds it, and the one that adds
  Town to City, which keeps the adapter-node guard alone.
  They ported four of MacGameFix's fixes to NotProton plugins, which MacGameFix
  carries as they wrote them (`app/notproton-plugins/`).
  They found that Marvel's Midnight Suns makes Linux's `uname` system call at
  start and wrote the row and library that answer it (`mgf-linux-uname.c`).
- **[NightSightProductions](https://github.com/NightSightProductions)**
  (MIT): the Recomp-Framework behind the native ports, and the ports of DOOM
  (2016), DOOM Eternal and four Wolfenstein games whose installers the Recomp
  tab gets and opens, with their author's agreement.
- **[bioshock-infinite-recomp](https://github.com/bmbowdish/bioshock-infinite-recomp)
  by bmbowdish**: the native port of BioShock Infinite, and the change that
  added it to MacGameFix.
- **[prsloan](https://github.com/prsloan)** also made Buckshot Roulette's fix
  (#241), found the FHE21 lock-out after ray tracing is turned on in Forza
  Horizon 6 (#282) and brought the fix for its black buildings on macOS 27
  (#286), whose root cause **ineshd** found (highball-engine#35).
- **[tombirdQAQ](https://github.com/tombirdQAQ)** also made the app find
  bottles when the Bottles folder is a symlink (#132), and reported Forza
  Horizon 5's Xbox sign-in from a CrossOver bottle.
- **[Yxanu](https://github.com/Yxanu)** (Tobias Sauer) wrote the versioned JSON
  report of the games found, `--games-report-json` (#139).
- **[xAranaktu](https://github.com/xAranaktu)**: FC 27 Live Editor, the mod
  tool EA SPORTS FC 27's fix starts and does not include, and
  FIFASquadFileDownloader (MIT), whose squad unpacker `fc27-squads.pl` ports.
- **[Swofty Launcher](https://f1.swofty.net)**: the mod launcher and offline
  play F1 25's fix starts and does not include.
- **[BUKOWSKIREAL](https://github.com/BUKOWSKIREAL)** reported that an
  improvement never installed read as outdated (#50).
- **[Cuteshy](https://github.com/Cuteshy)** ([issue 363](https://github.com/MathiasKowoll/MacGameFix/issues/363))
  found why the three Utawarerumono games stop at start on CrossOver 25 and
  later (Wine's IME answers 1 where they need 0), and made the NotProton row
  that patches it, with which all three started.
- **[Deceased-prince](https://github.com/Deceased-prince)** ([issue 358](https://github.com/MathiasKowoll/MacGameFix/issues/358))
  and **[Kokonico](https://github.com/Kokonico)** ([issue 446](https://github.com/MathiasKowoll/MacGameFix/issues/446))
  reported the looping videos that freeze, and Kokonico was the first to play
  with the row that keeps them going. **[2eru](https://github.com/2eru/crossover-winegstreamer-loopfix)**
  had found the same fault in the AAC decoder on CrossOver 26.3.
- **[tlzxsun](https://github.com/tlzxsun)** ([PR 392](https://github.com/MathiasKowoll/MacGameFix/pull/392))
  found Phantom Blade Zero's precompile stalling on CrossOver Preview 41428 with the
  pipeline cache's Metal 4 half, and made its classic-only mode, the installer's
  choice of mode by runner and their tests, measured on their M5. They are merged
  into the cache's second version.
- **[eliamarinen](https://github.com/eliamarinen)** ([PR 354](https://github.com/MathiasKowoll/MacGameFix/pull/354))
  proposed a simpler Games tab. Its menu on each row, reports per row, search and
  empty list came into the app in PR 394, with eliamarinen as co-author.
- **[NsCrosu](https://github.com/NsCrosu)** ([PR 383](https://github.com/MathiasKowoll/MacGameFix/pull/383))
  found that MacGameFix's Rosetta rows did not reach games on NotProton's
  `notproton-preview-*` tools, from Buckshot Roulette's report, and made the rows
  and their test name those tools too.
- **[bxsonic](https://github.com/bxsonic)** ([PR 379](https://github.com/MathiasKowoll/MacGameFix/pull/379))
  found why Tales of Berseria closes with exit code 10 under Rosetta (its copy
  protection sets a breakpoint from another thread, which `rosetta-cpu` did not
  arm), and made the fix, its Dr6 bit and the checks for it.
- **[TxCsOffc](https://github.com/TxCsOffc)** ([dualsense-mac-bluetooth](https://github.com/TxCsOffc/dualsense-mac-bluetooth), MIT)
  found that macOS never puts a Bluetooth device named `Car Kit` to sleep, and
  that renaming a DualSense so keeps its link awake. Keep the controller's
  Bluetooth link awake, in Improvements, does the same for the DualSense and the
  DualSense Edge.
- **Everyone who opened an issue**: a report of a game that does not work, of
  one that does, of settings that felt right, is what the lists here are made
  from.
- **The Cyberpunk 2077 patch** comes from a community script published
  anonymously; its author is not known. MacGameFix writes one of its five
  words.
- Everything else, and the findings behind every fix, is in `legacy/` here and
  in the archived [MacGameVideoFix](https://github.com/MathiasKowoll/MacGameVideoFix)
  with its full history.
