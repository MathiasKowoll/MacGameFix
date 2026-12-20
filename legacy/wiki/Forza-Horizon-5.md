# Forza Horizon 5

| | |
| --- | --- |
| Symptom | After Xbox sign-in, **Continue** stays in a blurred loading screen and returns to the menu or never ends |
| Cause | D3DMetal reports a 24-byte CBV/SRV/UAV descriptor where FH5 sizes its descriptor pool for NVIDIA's 32, among other D3D12 gaps |
| Fix | A source-built D3D12 proxy reports 32 and translates every handle to D3DMetal's 24; an Xbox UDP proxy keeps the online socket open; the prefix gets the Xbox sign-in values. The GPU identity goes in the game's Steam launch options: `NOTPROTON_ENV_D3DM_VENDOR_ID=4318 NOTPROTON_ENV_D3DM_DEVICE_ID=10118 NOTPROTON_ENV_D3DM_DEVICE_DESCRIPTION="NVIDIA GeForce RTX 4070" %command%` |
| Backend | **D3DMetal** 4, D3D12 |
| CrossOver | NotProton's CrossOver Preview 27.0.0.41428 (Preview 20261211) runner on Rosetta, Steam Play prefix; played on the 41303 runner, first made on the `crossover-27Use NotProton's runner for CrossOver Preview 27.0.0.41428 on Rosetta. This is
CrossOver Preview 20261211, the Preview that CodeWeavers offers now.
MacGameFix stopped keeping the 41303 Preview up to date on 2026-12-12, and
NotProton no longer keeps the `crossover-27.0.0.41073-fex` runner below up to
date. The fix was first made on 41073. The way MacGameFix 2.1 installs, the
Game fix row, was played on 41303 on 2026-12-06. In the second of two runs Xbox
sign-in completed and the game drove without problems. The first run stopped at
the sign-in with a nested exception, which is not explained. On 41428 the fix
installs, and the sign-in window's row is put in, but the game has not been
played there yet. The installer accepts only 41303 or 41428 on Rosetta.

28, where this fix has not been played yet.

Tested on 2026-11-10 with the native macOS Steam, NotProton's
`crossover-27.0.0.41073-fex` FEX runner, D3DMetal 4 and Steam build 688.109.
Xbox sign-in completes, **Continue** advances through **Please wait** and
**Optimizing for your PC**, and the game plays. Before the D3D12 proxy it stayed
in the blurred loading screen indefinitely. Validated that day with exactly the
layout `install-fh5-fix.sh` makes, with the game folder's own
`amd_ags_x64.dll` (no other carrier), and with the launch variables and the
WebView2 setting under "Xbox sign-in".

## Cause and fix

The embedded Xbox WebView was not waiting for another browser callback after
Continue. Network connections stayed healthy, the WebView made no new request
or script call during the old loop, and the stable waiting thread was a parked
startup thread rather than the game loop. The missing
`Windows.Internal.Security.WebAuthentication.AuthenticationManager` string
came from WebView2's SmartScreen library, not from Forza's authentication code.

The transition changed only when the GPL D3D12 proxy from the source preserved
in `Andytizer/fh5-crossover-steam-fix` v1.0.1 was placed in front of D3DMetal.
The proxy contains Highball's generic D3D12 compatibility work and FH5's
descriptor-stride translation. D3DMetal reports a 24-byte CBV/SRV/UAV
increment, while the NVIDIA-like device FH5 sizes its descriptor pool around
32 bytes. The proxy reports 32 to the game and translates the handles back to
D3DMetal's real 24-byte layout. It also supplies timestamp queries and guards
or translates the other D3D12 behaviours documented in `fixes/fh5-d3d12/`.

The successful run loaded all three layers at once:

- the source-built game-folder `d3d12.dll`;
- the private `apd12.dll` alias made from the selected runner's D3DMetal; and
- Apple's D3DMetal framework and `libd3dshared.dylib`.

The real module needs both its Windows and Unix halves. Wine also needs a
physical `apd12.dll` in the prefix's `system32` before an absolute
`C:\windows\system32\apd12.dll` load resolves the renamed builtin module. A
small loader test first proved that path and `D3D12CreateDevice`; the game run
then proved the proxy creates its D3D12 device and passes Continue.

## Xbox sign-in

The sign-in window is FH5's own WebView2 (Edge 91, in the game folder's
`webview2`). Two settings were needed on this runner before the session reached
`oauth20_desktop.srf?status=success`. Both were measured before the D3D12 proxy
existed, both were in the validated profile, and the installer writes both into
the prefix:

- WebView2 as Windows 7: `"Version"="win7"` under
  `HKCU\Software\Wine\AppDefaults\msedgewebview2.exe`. Without it a NULL
  `+0x30` read in a WebView2 window message ends the session right after login.
- `--disable-features=CalculateNativeWinOcclusion` as WebView2's extra browser
  arguments. `--disable-gpu` instead turns the login page black. Edge 91 reads
  these from `WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS` and also from the policy
  key `HKCU\Software\Policies\Microsoft\Edge\WebView2\AdditionalBrowserArguments`,
  by the host executable's name (both names are in its
  `EmbeddedBrowserWebView.dll`). The installer writes
  `"ForzaHorizon5.exe"` there, so the launch option is no longer needed.

A value found there before is kept in the prefix's `.mgf-fh5-signin` and put
back by `--restore`. By NotProton's plugins the fix's DLL also writes both
values at the game's start where they are absent, so a fix laid down before
Steam has the game needs nothing of its prefix (2026-12-08). So in a NotProton
prefix with no `.mgf-fh5-signin`, a value equal to the fix's is taken for the
DLL's: an install records it as absent and `--restore` removes it, while any
other value is left alone. In a CrossOver bottle the DLL is never loaded, and a
value equal to the fix's there is kept and put back as before. Whether either
is still needed once the account is signed in is not measured. The reference
setup used both only for a one-time sign-in through DevTools and then removed
them.

The GPU identity (`D3DM_VENDOR_ID`, `D3DM_DEVICE_ID`,
`D3DM_DEVICE_DESCRIPTION`) is a different case. D3DMetal reads it inside
`D3DMetal.framework`, with the native environment, so no registry value reaches
it and it stays a launch option. The complete Steam launch options of the
validated profile are:

```text
NOTPROTON_ENV_D3DM_VENDOR_ID=4318 NOTPROTON_ENV_D3DM_DEVICE_ID=10118 NOTPROTON_ENV_D3DM_DEVICE_DESCRIPTION="NVIDIA GeForce RTX 4070" %command%
```

In a CrossOver bottle the same three go without the `NOTPROTON_ENV_` prefix, as
the bottle's environment variables. The reference setup used them to pass the
game's GPU checks; running without them has not been tried here.

### Reported from a CrossOver bottle

tombirdQAQ installed this fix by hand in a CrossOver Preview 27.0.0.41303
bottle (Steam edition, D3DMetal), with `MGVF_BOTTLE` and `MGVF_CX`, and
reported in [pull request 132](https://github.com/MathiasKowoll/MacGameFix/pull/132)
that the blurred loading screen is gone there. Two things stood in the way of
the Xbox sign-in in that bottle. Neither has been reproduced here, where this
fix is tested on NotProton only.

- **Passkey prompt.** With an account that signs in with a passkey by default,
  Edge 91 shows its own passkey sheet. Closing it crashed the game with a NULL
  `+0x30` read in a window message. With `--disable-blink-features=WebAuth`
  among WebView2's extra browser arguments, the page offers a password or a
  code instead. The crash reads like the one the Windows 7 setting above
  avoids; whether it is the same fault is not known.
- **Keyboard.** The sign-in window took no typing and no paste. Signing in
  worked through the DevTools screencast, with `--remote-debugging-port=9222`
  in the same arguments, the one-time sign-in the reference setup's README
  describes.

The installer writes one value for those arguments,
`--disable-features=CalculateNativeWinOcclusion`, and writes it again at every
install: an argument added to it by hand lasts until the fix is installed
again. `--restore` leaves a value it did not write as it is (in a NotProton
prefix, a value equal to the fix's with no record is taken for the DLL's, above).

## Online socket

FH5 opens Xbox Live's UDP socket as dual-stack IPv6 on port 3074. Wine does not
implement `SIO_UDP_NETRESET`, and macOS rejects the IPv4 option the game applies
to that IPv6 socket. The game closes the socket after either failure.
`fh5-netfix.c` makes the first operation succeed and applies the IPv6
equivalent of the second. Its log confirmed both translations and the open
socket. This is for Horizon Life and Horizon Open; it was not the cause of the
post-login loading loop.

## Reproducible MacGameFix layout

`fixes/install-fh5-fix.sh` performs and reverses the complete installation:

1. validates that the shipped proxy's exports match the selected D3DMetal;
2. builds `apd12.dll` from that runner's own DLL by changing its PE export name;
3. places the Windows alias and a Unix-half link in the base runner and the
   existing NotProton per-game clone;
4. places the discovery copy in the prefix and the source-built proxy in the
   game folder;
5. writes native overrides for `d3d12` and `ws2_32` only under
   `ForzaHorizon5.exe`; and
6. keeps displaced files and restores them byte for byte.

No DLL from the reference release is installed. `build-fh5-d3d12.sh` and
`build-fh5-netfix.sh` rebuild the two payloads from the GPL sources, and
`check-builds.sh` compares their exports and meaningful strings with those
sources. `test-installers.sh` exercises absent, install, reinstall and restore
on a throwaway runner and prefix.

NotProton still needs the NVIDIA identity variables printed by the installer.
They were present in the successful run. Whether all three remain necessary
after the descriptor proxy is a separate test; do not remove them from the
known-working profile yet.

## Open

- Verify Horizon Life or Horizon Open, not only that the UDP socket remains
  open.
- Test whether the NVIDIA identity variables can be reduced without bringing
  back FH302 or the loading failure.
- Sign in with the WebView2 launch option removed, to prove the policy key alone.
- Reproduce the passkey prompt and the sign-in window's keyboard on NotProton,
  and try `--disable-blink-features=WebAuth` there.

## Credits

- **xvferxedd**, `fh5-d3dmetal-fix` (GPL-3.0), originally at
  `github.com/xvferxedd/fh5-d3dmetal-fix`. The repository and its author's
  account are no longer online. The descriptor translation, the D3D12 work and
  the Xbox UDP diagnosis are theirs.
- **Andytizer**,
  [fh5-crossover-steam-fix](https://github.com/Andytizer/fh5-crossover-steam-fix),
  whose v1.0.1 keeps that tree under
  [`upstream/source`](https://github.com/Andytizer/fh5-crossover-steam-fix/tree/main/upstream/source).
- **Gauthier Piarrette**, [Highball](https://github.com/gauthierpiarrette/highball):
  the `tsshim` base of the D3D12 proxy.
- **MACxus**, credited upstream for the FH5 profile with the NVIDIA identity.
- **ADM1SH**, [Forza-Horizon-5-for-mac](https://github.com/ADM1SH/Forza-Horizon-5-for-mac):
  research notes on the same build that pointed at the memory counters and the
  WebView2 fatal at `exe+92df62`.
- **tombirdQAQ**: the report from a CrossOver bottle, with the passkey and
  keyboard notes under "Xbox sign-in"
  ([pull request 132](https://github.com/MathiasKowoll/MacGameFix/pull/132)).
