# Origin and MacGameFix adaptation

This directory is the GPL-3.0 D3D12 proxy source bundled by
[`Andytizer/fh5-crossover-steam-fix` v1.0.1](https://github.com/Andytizer/fh5-crossover-steam-fix/releases/tag/v1.0.1),
commit `8ab0b746e77cb765547f0f8f0d59411b13cab51b`. That release preserved the
source after xvferxedd's original repository, `github.com/xvferxedd/fh5-d3dmetal-fix`
(its tree at commit `ebd20dbe6572751ff94f6c7e90e5cebf7d96a0ce`, 2026-11-05),
went offline together with its author's account.

The proxy is based on Gauthier Piarrette's Highball `tsshim` and retains its
GPL-3.0 license. The repository root's `LICENSE` contains the full terms.

MacGameFix changes only the default path used to find the real D3DMetal module:
instead of the reference setup's bare `d3d12_d3dmetal.dll`, it loads
`C:\windows\system32\apd12.dll`. `install-fh5-fix.sh` constructs that private
alias from the selected NotProton/CrossOver runner's own D3DMetal module and
changes its PE export name. No D3DMetal binary is distributed by MacGameFix.

`build-fh5-d3d12.sh` builds the shipped `d3d12-fh5.dll` from these files.
`build-fh6-d3d12.sh` builds `d3d12-fh6.dll` from the same audited source with
`MGF_FH6_PROFILE=1`. That profile does not install FH5's 24-to-32-byte
descriptor-handle translation, its unwind guard or its dual-source blend
workaround. It keeps the generic `tsshim` paths and the FH6-specific
`SV_ShadingRate` and unused-blend fixes already present in this source.

`inject.h` is by NotProton's author (NotProtonNot), sent to MacGameFix on
2026-12-05 as a patch to this source. With `MGF_FH5_INJECT=1` the same files build
a DLL with no exports that NotProton's plugin host loads into the game, in place
of a `d3d12.dll` beside it: it hooks D3DMetal's `D3D12CreateDevice` and
`D3D12GetInterface` where they are, and `ws2_32.dll`'s `WSAIoctl` and
`setsockopt` for the Xbox UDP socket (the two answers `../fh5-netfix.c` gives by
standing in for the file). `build-fh5-plugin.sh` builds `fh5-plugin.dll` that way.
Without the switch the proxy's code is what it was.

MacGameFix's own addition to that build (2026-12-08): `fh5_signin_values` in
`d3d12.c` writes the two WebView2 values the Xbox sign-in page needs into the
user's registry at the game's start, where they are absent, with ntdll alone, so
a fix laid down before its game (`../notproton-game-fixes-ahead.sh`) needs nothing
of the prefix. The proxy build does not carry it: its installer writes them.
