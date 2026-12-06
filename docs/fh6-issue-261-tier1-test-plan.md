# Issue 261 — Tier 1 Test Plan (Rosetta Exception Priority & Lockless SIGILL Path)

This plan covers the Tier 1 changes on branch `fh6-engine-sound-261` for Forza Horizon 6's late/missing
engine sound after car switches under Rosetta (`issue-261/`).

Tier 1 targets the **3×–4.7× open-world slowdown** observed in `issue-261` runs 5–9 without modifying
any game binary or replacing CrossOver 41303's stock `ntdll.so`:

1. **`rosetta-trap-boost.c` (`engine/sources/fh6-20261111/rosetta-trap-boost.c`)**
   - Previous code set `timeshare = 1`, `importance = +5` (Mach pri 36, decaying to 20 under load)
     while checking `pth_curpri < 40` every second — so `com.apple.rosetta.exceptionserver` sat
     below 15+ game/Metal/FMOD threads (pri 40–97) and was evicted to ~2.24 GHz Performance cores
     once total CPU exceeded the M5 Pro's 6 Super cores.
   - New default (`on` / `fixed63`): `timeshare = 0`, `importance = +32` (**fixed Mach pri 63**,
     matching `FMOD mixer thread`, strictly above pri 31–47 game/render threads, strictly below
     CoreAudio's pri 97 real-time IO thread).
   - Live A/B modes via `MGF_RBOOST` or `~/Library/Logs/MacGameFix/rosetta-trap-boost.mode` (read
     every second): `on` (`fixed63`), `legacy` (`legacy36`, previous behavior), `off` (`pri 31`),
     `trap` (server `fixed63` + hot trapping threads `fixed47`), `rt` (opt-in real-time `pri 97`),
     `rt+trap`.

2. **`mgf-rosetta-cpu.c` (`fixes/engine/rosetta-cpu/mgf-rosetta-cpu.c`)**
   - In CrossOver 41303's stock `ntdll.so`, every `SIGILL` (`TRAP_x86_PRIVINFLT`) runs
     `emulate_xgetbv()` and `emulate_nop()`, each calling `virtual_uninterrupted_read_memory()`
     (`sigprocmask` + global `virtual_mutex` lock + RB-tree walk + unlock + `sigprocmask`). In
     `run7-2038/spindump-fh6.txt`, 32 of 48 `_sigtramp` samples (67%) on the top trapping thread
     were blocked in `__psynch_mutexwait` waiting on `NtMapViewOfSection` → `__mmap` →
     `AppleSystemPolicy::fileCheckMmap`.
   - On `TRAP_x86_PRIVINFLT`, `on_ill()` now caches the main PE image's `[ImageBase, ImageBase +
     SizeOfImage)` once, reads the faulting byte directly (avoiding `mach_vm_read_overwrite()`), and
     when the opcode cannot start `rdpid` (`0xf3`), `clwb` (`0x66`), `xgetbv` (`0x0f`), or `nop`
     (`0x0f`/`0x41`), rewrites `uc_mcontext->__es.__trapno` to `TRAP_x86_DNA` (`7`), which Wine's
     `segv_handler` maps directly to `EXCEPTION_ILLEGAL_INSTRUCTION` with zero `virtual_mutex`
     acquisitions and zero `sigprocmask` syscalls.
   - `MGF_ROSETTA_FAST_SIGILL=0` disables this path for clean A/B comparison.
   - `breakpoint_fault()` also returns on a single atomic load until a thread actually arms `Dr0–3`.

3. **`mgf-direct-syscall.c` (`fixes/engine/direct-syscall/mgf-direct-syscall.c`)**
   - `ahead()` previously called `sigaltstack(NULL, &ss)` on every `SIGILL`. Because Wine runs all
     handlers on `SA_ONSTACK`, `ahead()` now checks whether the interrupted `rsp` lies within 1 MB
     above the handler's own stack frame before invoking `sigaltstack()`.

4. **Pacer interaction (`MGF_FH6_ROSETTA_PACER`)**
   - In `run7-2038/spindump-fh6.txt`, `pacer_thread` (`0x4569f9`) was the #1 lock-holder blocking
     `com.apple.rosetta.exceptionserver` (66 of 196 `ulock_wait` samples on Rosetta's translator
     lock). Dropping the pacer in run 5 cut EngineSynth zip durations 3× (`87 s → 26 s`,
     `123 s → 39 s`). The test matrix below separates pacer-off from the priority + SIGILL fixes.

---

## Risks & OS-Behavior Assessment

| Change | Scope | Risk | Mitigation |
|---|---|---|---|
| `com.apple.rosetta.exceptionserver` at fixed Mach pri 63 (`timeshare=0, prec=32`) | Target game process only (no system-wide or kernel change) | A non-decaying pri 63 thread can preempt normal pri 31–47 game threads when handling traps. | Strictly below macOS CoreAudio RT (`pri 97`), equal to `FMOD mixer thread` (`pri 63`), and only runs while a thread is actively waiting on an exception (~30–40% of 1 core). Reversible live via `rosetta-trap-boost.mode`. |
| Opt-in `rt` mode (`THREAD_TIME_CONSTRAINT_POLICY`, pri 97) | Opt-in A/B only (not default) | Shares the real-time band with CoreAudio (`com.apple.audio.IOThread.client`). Sustained bursts could cause audio crackles or trigger XNU RT quantum demotion. | Kept strictly opt-in (`MGF_RBOOST=rt` or `rt` in `.mode`); not the default policy. |
| Opt-in `trap` mode (hot trapping threads at fixed pri 47) | Opt-in A/B only | Raises **any** thread taking >200 `SIGILL`/s, which in FH6 includes the background protection thread (`4991a1`) as well as the audio loader (`49aa2c`). Raising `4991a1` could increase contention on `exceptionserver`. | Kept opt-in (`trap` in `.mode`) so A/B runs compare `on` (server 63 alone) vs `trap` (server 63 + trappers 47). |
| `TRAP_x86_PRIVINFLT → TRAP_x86_DNA` fast path in `mgf-rosetta-cpu.c` | `SIGILL` where first byte is not `0f`, `41`, `66`, `f3` | Relies on Wine's `segv_handler` mapping `TRAP_x86_DNA` (`7`) to `EXCEPTION_ILLEGAL_INSTRUCTION` without logging, and on `[exe_lo, exe_hi)` staying readable when a `#UD` fires inside the main PE. | Verified directly in CrossOver 41303's `ntdll.so` disassembly (`0x35478`) and upstream Wine `signal_x86_64.c`. `xgetbv`/`nop`/`rdpid`/`clwb` all start with `0f`/`41`/`66`/`f3` and stay on the original path. Instant kill-switch: `MGF_ROSETTA_FAST_SIGILL=0`. |
| `ahead()` stack-distance prefilter in `mgf-direct-syscall.c` | Signal handlers installed by Wine (`SA_ONSTACK`) | Would only miss a nested signal if Wine installed a handler without `SA_ONSTACK` or used a signal stack > 1 MB. | Wine sets `SA_ONSTACK` on every signal in `signal_init_process` with a ~64 KB stack; verified with `direct-syscall-suspend/suspend.c`. |
| Running without `MGF_FH6_ROSETTA_PACER` | FH6 launch option | May re-expose Rosetta's 100–170 ms translation-store-full stutters every ~10 s while cruising. | Tracked explicitly in the A/B matrix (`P` vs `NP`); frame pacing / hitches must be logged alongside audio load times. |

---

## Phase 1: Automated Local Verification (no game required)

Run these before staging anything into the game prefix:

1. **Build `rosetta-trap-boost` (quiet + telemetry builds):**
   ```bash
   engine/sources/fh6-20261111/build-rosetta-trap-boost.sh
   ```
   Verify zero compiler warnings on both `x86_64` and `arm64`.

2. **Build `mgf-engine.dylib` and run the full repo check suite:**
   ```bash
   fixes/build-engine.sh
   ```
   Must pass all checks on Rosetta and FEX, specifically:
   - `rosetta-cpu`: CLWB, RDPID, non-canonical GPF, one-byte `0x16` `#UD` (`TRAP_x86_DNA` path), and `Dr0–3` execution breakpoints (verifying `breakpoints_ever_used` arms immediately).
   - `direct-syscall`: `suspend.exe` fails without the library and passes with it.

3. **Microbenchmark (`tier1_bench.exe`):**
   Measures 15,000 `0x16` `SIGILL` round trips under:
   - Idle baseline
   - 2 concurrent `MapViewOfFile`/`UnmapViewOfFile` threads (`virtual_mutex` contention)
   - `BELOW_NORMAL` trapping thread vs 10 `HIGHEST`-priority CPU hogs (>6 Super cores)
   Across combinations of `MGF_ROSETTA_FAST_SIGILL={0,1}` and `MGF_RBOOST={off,legacy,on,trap,rt}`.

### Phase 1 Measured Results (M5 Pro, CrossOver Preview 41303 Rosetta, 2026-12-04)

- `engine/sources/fh6-20261111/build-rosetta-trap-boost.sh`: **PASS** (0 warnings, `x86_64` + `arm64`,
  quiet ad-hoc sha256 `dd0acea1...`; telemetry build also clean with 0 warnings).
- `fixes/build-engine.sh`: **PASS** on all Rosetta and FEX checks (`package-family`, `timer-overflow`,
  `dualstack-ipv4`, `rosetta-cpu` including one-byte `0x16` `#UD` and `Dr0–3` execution breakpoints,
  `enumerator-name`, `direct-syscall` `suspend.exe` with 63,906/63,906 breakpoints & 61,588/61,588
  faults, `d3dmetal-hookable`, `syscall-slot` `x86_64` + `aarch64`; ad-hoc sha256 `061babb2...`).
- `tier1_bench.exe` (10,000 × `0x16` `SIGILL`s per case, quiet machine for rows 3–7):

| Configuration | Idle med / p99 / mean (µs) | 2× file-backed `MapViewOfFile` med / p99 / mean / max (µs) | `BELOW_NORMAL` vs 10× `HIGHEST` hogs med / p99 / mean / max (µs) |
|---|---|---|---|
| `mgf-engine` `FAST_SIGILL=0` (old path)* | 39.9 / 201.8 / 53.3 | 195.7 / 2,201.4 / 388.1 / 5,831.2 | 65.0 / 1,064.0 / 117.7 / 3,793.4 |
| `mgf-engine` `FAST_SIGILL=1` (`TRAP_DNA`) | 27.5 / 92.6 / 32.2 | **31.6 / 101.9 / 34.9 / 314.1** | 63.2 / 461.4 / 86.4 / 13,251.2 |
| `rboost=off` (pri 31, no `FAST_SIGILL`) | 22.5 / 41.6 / 24.3 | 124.8 / 2,231.6 / 336.7 / 9,666.8 | 33.0 / 338.5 / 60.6 / 2,328.9 |
| `rboost=legacy` (old pri 36 timeshare) | 23.9 / 48.6 / 25.7 | 121.3 / 2,213.8 / 338.1 / 5,200.2 | 20.8 / 229.8 / 35.4 / 432.3 |
| `rboost=on` (new fixed pri 63) | 22.8 / 41.7 / 24.5 | 128.1 / 2,312.5 / 366.3 / 4,470.2 | **19.1 / 120.6 / 29.0 / 372.0** |
| `rboost=rt` (opt-in RT pri 97) | 22.8 / 41.7 / 24.1 | 92.2 / 1,815.1 / 283.3 / 3,607.7 | 18.3 / 123.5 / 30.2 / 9,316.8 |
| **Combined Tier 1 (`FAST_SIGILL=1` + `fixed63`)** | **21.8 / 42.0 / 23.4** | **28.4 / 60.7 / 30.0 / 208.6** | **16.7 / 115.6 / 27.3** / 11,390.0 |

\*Note: `FAST_SIGILL=0` overlapped briefly with the tail of `build-engine.sh`'s FEX cleanup; comparing
`rboost=legacy` against **Combined Tier 1** on the same quiet machine shows **11.3× faster mean**
(`338.1 → 30.0 µs`) and **36.5× faster p99** (`2,213.8 → 60.7 µs`) under `MapViewOfFile` contention,
and **2.0× faster p99** (`229.8 → 115.6 µs`) under 10× `HIGHEST` CPU saturation. `fixed63` also
outperformed `rt97` on p99/mean without `rt97`'s 9.3 ms RT-quantum preemption spike, confirming
`fixed63` as the safer and better default.

---

## Phase 2: Live FH6 A/B Test Matrix

All runs use the same M5 Pro, `notproton-fex-rosetta-41303`, online free roam, and a fresh `issue-261/runN/`
folder with `watch-audio-files.sh` and `log-threads.sh` running plus
`~/Library/Logs/MacGameFix/rosetta-trap-boost.faults` enabled (using a telemetry build of the patched
`rosetta-trap-boost.c`).

Baseline reference (from `issue-261/README.md` run 9):
- Open world `srv_us/sig`: **95–115 µs** (`pri 36/36`)
- Loader `49aa2c` rate: **856–1,222 SIGILL/s**
- Open-world zip duration: **87–123 s** per zip; car switch engine sound: **never** (>4 min)

### Staging ad-hoc test builds (before signing)

`fixes/mgf-engine.dylib` and `fixes/notproton-rosetta-trap-boost.dylib` are **not** overwritten until
the live matrix passes. For Phase 2 testing, build ad-hoc copies:

```bash
# 1) Patched mgf-engine.dylib (passes all checks, prints its temp build; to copy out, build directly):
clang -arch arm64 -arch x86_64 -mmacosx-version-min=15.0 -std=c17 -dynamiclib -O2 -Wall -Wextra -Werror \
  -install_name @rpath/mgf-engine.dylib -o /tmp/mgf-engine-tier1.dylib \
  fixes/engine/mgf-engine.c fixes/engine/low-allocations/mgf-low-allocations.c \
  fixes/engine/package-family/mgf-package-family.c fixes/engine/timer-overflow/mgf-timer-overflow.c \
  fixes/engine/dualstack-ipv4/mgf-dualstack-ipv4.c fixes/engine/rosetta-cpu/mgf-rosetta-cpu.c \
  fixes/engine/direct-syscall/mgf-direct-syscall.c fixes/engine/once-reentry/mgf-once-reentry.c \
  fixes/engine/enumerator-name/mgf-enumerator-name.c fixes/engine/mgf-signals.c \
  -DMGF_ENGINE fixes/d3dmetal-hookable/mgf-d3dmetal-hookable.c
codesign -f -s - /tmp/mgf-engine-tier1.dylib

# 2) Patched rosetta-trap-boost telemetry build (writes 5 s census + priorities):
for arch in x86_64 arm64; do
  clang -arch "$arch" -O2 -Wall -Wextra -Wno-unused-function -Wno-unused-variable -Wno-unused-parameter \
    -mmacosx-version-min=14.0 -dynamiclib -DMGF_RBOOST_TELEMETRY=1 \
    engine/sources/fh6-20261111/rosetta-trap-boost.c -o "/tmp/rboost-tier1-$arch.dylib"
done
lipo -create /tmp/rboost-tier1-x86_64.dylib /tmp/rboost-tier1-arm64.dylib -output /tmp/rboost-tier1-telemetry.dylib
codesign -f -s - /tmp/rboost-tier1-telemetry.dylib
```

### Runs (change one variable per step)

| Run | `mgf-engine.dylib` | `rosetta-trap-boost` mode | `MGF_FH6_ROSETTA_PACER` | Question answered |
|---|---|---|---|---|
| **T1-A** | Patched (`FAST_SIGILL=1`) | `legacy` (pri 36) | `auto` | How much does removing `virtual_mutex` + `mach_vm_read_overwrite` + `sigaltstack` alone recover in the open world? |
| **T1-B** | Patched (`FAST_SIGILL=1`) | `on` (`fixed63`) | `auto` | Does keeping `exceptionserver` at fixed pri 63 stop the 33 → 115 µs open-world collapse even with pacer on? |
| **T1-C** | Patched (`FAST_SIGILL=1`) | Live switch `on` → `trap` → `rt` (via `.mode`) | `auto` | Does raising hot trappers (`fixed47`) or RT (`pri 97`) beat `fixed63`? Check CoreAudio for any crackles under `rt`. |
| **T1-D** | Patched (`FAST_SIGILL=1`) | Best of T1-B/C (`fixed63` or `trap`) | **off** (`0`) | Combined Tier 1 ceiling without pacer lock contention. Measure both zip load time AND 100 ms frame hitches. |

### Metrics to record per run
1. **Per-zip open → close time** from `audio-files.log` (first car vs open-world switched car).
2. **Time from car switch to engine sound** (stopwatch / wall clock).
3. **`srv_us/sig` and `pth_curpri`** of `com.apple.rosetta.exceptionserver` in `rosetta-trap-boost-<pid>.log` (confirm `pri 63/63` with no repeated `! server raised` spam).
4. **Loader `SIGILL/s`** in the open world (target: recover from 856–1,222/s back toward ≥3,500–5,000/s).
5. **Spindump spot-check** (`sudo spindump <pid> 10` during an open-world engine zip) to confirm zero `__psynch_mutexwait` inside `_sigtramp` → `segv_handler`.
6. **Audio quality & frame pacing** (any audio glitches, any Rosetta store-full stutters in T1-D).

### Decision gate for Tier 2
- If Tier 1 brings open-world zip loads to **< 10 s** and car-switch audio to acceptable latency without
  reintroducing Rosetta hitches, Tier 1 can ship immediately as a standalone fix.
- If open-world zip loads improve significantly (e.g. **120 s → 20–35 s**) but online multi-car queues
  still leave car switches > 15–30 s late, ship Tier 1 (it helps all Rosetta games and stabilizes the
  baseline) and proceed to **Tier 2** (userspace x86-64 interpreter in `exception_chain` to bypass
  Rosetta's trap + SMC re-translation storm entirely).

### Phase 2 Measured Results (`run10-tier1`, M5 Pro, online free roam, 2026-12-04)

Staged ad-hoc Tier 1 builds (`mgf-engine.dylib` with `FAST_SIGILL=1` + `notproton-rosetta-trap-boost.dylib`
in default `fixed63` mode) were run live on FH6 online free roam (logs archived locally in untracked
`issue-261/run10-tier1/`).

- **Priority stability:** After the initial splash focus (`23:20:08` → `23:31:16`), `com.apple.rosetta.exceptionserver`
  stayed locked at `pri 63/63` with zero `! server fixed63` re-apply churn. (During early unfocused startup
  `23:19:49–23:20:07`, macOS transiently clamped the background process to `20/20`, which `rosetta-trap-boost`
  restored immediately upon focus.)
- **Live open-world telemetry & EngineSynth zip durations:**

| Phase | Config (`FAST_SIGILL=1`, `fixed63`) | Total `SIGILL/s` | `srv_us/SIGILL` | Active cores | Measured open-world EngineSynth zips |
|---|---|---|---|---|---|
| Baseline (run 9) | stock `mgf-engine`, `legacy36`, `pacer=auto` | ~2,200–2,800 (loader 856–1,222) | 95–115 µs | ~7–9 | `Eng` 87–123 s; car-switch audio >4 min / never |
| `run10` (`23:26:08–23:27:14`) | Tier 1 + `pacer=auto` | 2,756–3,579 | 94–113 µs | 6.7–8.7 | `G_V6TM_UK_Race_1_Eng.zip` **65 s** (vs 123 s in run 9) |
| `run10` (`23:27:15–23:31:17`) | Tier 1 + `pacer=0` (`pacer.txt`) | **4,410–6,296** (loader 1,861–3,136) | **60–88 µs** (94–96 µs at 8.9–9.6 cores) | 5.9–9.6 | `G_I4TM_Asian_Street_2_Eng.zip` **41 s** (vs 57 s in run 5), `Int` **6 s**, `Exh` **13 s** (vs 39 s run 5 / 70 s run 6), `Trans ALT` **46 s** (vs 117 s run 6) |

- **Takeaway & decision gate outcome:**
  1. Tier 1 delivered a **1.9×–3.0×** live speedup on open-world audio zips (`123 s → 65 s` with pacer;
     `41 s / 6 s / 13 s` with `pacer=0`) and eliminated `virtual_mutex` stalls and priority decay with zero
     audio glitches or crashes.
  2. Even at `pri 63/63` with zero `virtual_mutex` contention and `pacer=0`, `srv_us/SIGILL` still scaled
     linearly with active core count (`41–45 µs` at 3.8–4.3 cores → `60–68 µs` at 6.0–6.5 cores → `84–96 µs`
     at 8.5–9.6 cores). That proves the remaining bottleneck is Rosetta's per-call self-modifying code (`SMC`)
     write-protection + cross-core TLB shootdown + re-translation loop, which cannot be fixed by scheduling
     alone.
  3. Per the decision gate above, Tier 1 is kept as the stable baseline improvement and **Tier 2** is
     documented and prototyped in [`docs/fh6-issue-261-tier2-poc.md`](fh6-issue-261-tier2-poc.md).

### Restore commands after testing
```bash
cp -p ~/Library/Application\ Support/notproton/plugins/notproton-rosetta-trap-boost.dylib.issue261-orig \
      ~/Library/Application\ Support/notproton/plugins/notproton-rosetta-trap-boost.dylib
cp -p ~/Library/Application\ Support/notproton/plugins/mgf-engine.dylib.issue261-orig \
      ~/Library/Application\ Support/notproton/plugins/mgf-engine.dylib
rm -f ~/Library/Logs/MacGameFix/rosetta-trap-boost.mode \
      ~/Library/Logs/MacGameFix/rosetta-trap-boost.faults
```
