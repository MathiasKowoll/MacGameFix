# Issue 261 — Tier 2 PoC: Userspace Interpretation of Guarded Functions Under Rosetta

This document records the architecture, proof-of-concept benchmark, measured results, safety invariants,
and phased validation plan for **Tier 2** on branch `fh6-engine-sound-261` (issue #261).

For Tier 1's Rosetta priority and lockless `SIGILL` fixes and live `run10-tier1` results, see
[`docs/fh6-issue-261-tier1-test-plan.md`](fh6-issue-261-tier1-test-plan.md).

---

## 1. Why Tier 1 Hit a Ceiling

In Forza Horizon 6's `EngineSynth` loader, five nested guarded functions (`A → B → C → D → E`,
`556 / 1470 / 1413 / 269 / 252` bytes; `B..E` packed onto one 16 KB Apple Silicon page) decrypt on entry
`#UD`, run, and re-encrypt under a fresh rolling key on exit `#UD` (~120,000 `SIGILL`s per zip).

Tier 1 (`run10-tier1`) removed Wine's `virtual_mutex` contention on `SIGILL`, pinned
`com.apple.rosetta.exceptionserver` at fixed Mach priority `63/63`, and tested `pacer=0`. Even then,
`exceptionserver` CPU per `SIGILL` scaled directly with active cores:

- **3.8–4.3 cores (loading/title):** `41–45 µs/SIGILL`
- **6.0–6.5 cores (open world, `pacer=0`):** `60–68 µs/SIGILL`
- **8.5–9.6 cores (open world, `pacer=0`):** `84–96 µs/SIGILL` → `41 s` for `G_I4TM_Asian_Street_2_Eng.zip`

The remaining cost is intrinsic to running self-modifying code (`SMC`) natively on Rosetta:

1. Every `#UD` crosses XNU → Mach exception IPC → `com.apple.rosetta.exceptionserver` → Wine `segv_handler`
   → `KiUserExceptionDispatcher` → VEH → `NtContinue`.
2. Every time Rosetta JIT-translates a freshly decrypted body, it write-protects the guest page to detect
   SMC and allocates new translation-store entries.
3. On exit, when the VEH re-encrypts the body, the store triggers an SMC write fault, invalidating the
   translation with cross-core TLB shootdowns whose cost grows with active core count — and filling
   Rosetta's translation store, which is the same root cause behind the 100–170 ms store-full stutters
   that `MGF_FH6_ROSETTA_PACER` exists to mitigate.

---

## 2. Tier 2 Design

Instead of returning to Rosetta (`NtContinue`) after the game's VEH decrypts a guarded function, execute
the decrypted function inside a **static x86-64 interpreter** compiled into our userspace exception
dispatcher:

```text
Current (Rosetta native — 10 traps + 5 JIT translations + SMC shootdowns per call):
  Caller ──#UD(A)──► Rosetta ──► VEH decrypt(A) ──► Rosetta JIT(A)
         ──#UD(B)──► Rosetta ──► VEH decrypt(B) ──► Rosetta JIT(B) ──► ... ──► VEH re-encrypt(A..E)

Tier 2 (Userspace interpreter — 1 outer trap, 0 JIT translations of A..E, 0 SMC faults):
  Caller ──#UD(A)──► Rosetta ──► VEH decrypt(A)
                                    │
                    [static C interpreter in dispatcher (translated ONCE at startup)]
                     ├─ interprets A's plaintext directly from guest memory
                     ├─ hits #UD(B) → invokes the game's REAL VEH in-process → decrypt(B)
                     ├─ interprets B..E + all nested #UDs in-process → re-encrypt(E..A)
                     └─ returns updated CONTEXT via NtContinue to caller after A's exit
```

### Non-negotiable invariants

1. **Zero game binary modifications.** No bytes of `forzahorizon6.exe` are patched or replaced.
2. **Zero protection/VEH bypass or caching.** Every entry `#UD` and exit `#UD` invokes the game's real
   VEH handler verbatim with the exact `EXCEPTION_RECORD` and `CONTEXT`. Plaintext bodies are re-encrypted
   under the game's rolling key on every exit and are never cached across calls.
3. **Fail-open bailout at any instruction.** If the interpreter encounters an unrecognized opcode, a
   non-guarded external call, a memory fault, or hits its instruction/call budget, it stops immediately
   and hands the exact `CONTEXT` back to `NtContinue` so Rosetta resumes seamlessly.
4. **No unbounded preemption.** Optional post-exit lookahead (`interp-loop`) is strictly capped (e.g., 64
   chained calls per trap, 64 lookahead instructions) so Wine APCs, thread suspension, and OS signals
   cannot be starved.

### Why this also addresses Rosetta store-full stutters

Because Rosetta never fetches instructions from the decrypted bodies, those pages never enter Rosetta's
translation store and never accumulate invalidated SMC translations. That directly attacks the translation
store exhaustion that currently requires `MGF_FH6_ROSETTA_PACER`.

---

## 3. Proof-of-Concept Benchmark

The standalone PoC lives in [`engine/tests/fh6-guarded-interp-poc/`](../engine/tests/fh6-guarded-interp-poc/):

- [`poc.c`](../engine/tests/fh6-guarded-interp-poc/poc.c) — models FH6's exact 5-function nested chain
  (`A: 556 B`, `B: 1470 B`, `C: 1413 B`, `D: 269 B`, `E: 252 B`, with `B..E` packed onto one 16 KB page
  and re-encrypted under a fresh rolling XOR key on every exit). Compares Rosetta native execution,
  single-trap nested interpretation, shared-page native neighbors (`16 KB` and `4 KB`), and bounded
  caller-loop lookahead, then runs a bit-exactness and ciphertext-at-rest cross-check.
- [`faultstat.c`](../engine/tests/fh6-guarded-interp-poc/faultstat.c) — tiny `DYLD_INSERT_LIBRARIES`
  probe recording XNU `task_events_info` deltas (`faults`, `messages_sent`, `syscalls_mach`,
  `syscalls_unix`, `csw`) for `poc.exe` only.
- [`run.sh`](../engine/tests/fh6-guarded-interp-poc/run.sh) — compiles with `-Wall -Wextra -Werror`, runs
  each mode in an isolated CrossOver 41303 Rosetta Wine process so Rosetta's translation cache and SMC
  page state never bleed across modes, and verifies bit-identical checksums.

### Reproduce

```bash
/bin/bash engine/tests/fh6-guarded-interp-poc/run.sh 2000
```

### Measured Results (M5 Pro, CrossOver Preview `27.0.0.41303` Rosetta, 2,000 calls = 20,000 `#UD`s)

Every mode ran `real_game_veh` **10,000 entries / 10,000 exits** (`veh=10000/10000`), produced
bit-identical checksums (`000106e5f62a0150` single-call, `040375bc1a6a4398` loop), and left all five
bodies re-encrypted under rotated keys.

| Mode | Median / p99 / Mean (µs/call) | Speedup vs Rosetta | VM `faults` | Mach `msg_sent` | `mach_sc` | `unix_sc` | `csw` |
|---|---|---|---|---|---|---|---|
| `rosetta` (5-fn chain, native) | 302.3 / 453.7 / 311.3 | 1.0× | 15,876 | 298,581 | 253,520 | 184,598 | 105,455 |
| `nested` (1 outer trap + interp) | **32.3 / 44.5 / 32.8** | **9.5×** | **3,153** (~0 SMC) | **22,473** (13.3×↓) | **19,419** | 22,147 | **9,240** (11.4×↓) |
| `noisy` (`interp` + native fn on same **16 KB** page, different 4 KB subpage) | **32.5 / 44.1 / 32.7** | **9.5×** | **3,183** (+30) | **22,471** | 19,422 | 22,121 | 9,229 |
| `noisy4k` (`interp` + native fn on same **4 KB** x86 subpage as `E`) | **43.8 / 60.6 / 45.0** | **6.9×** | 7,377 (+4,224) | **30,465** (9.8×↓) | 29,415 | 26,242 | **13,217** (8.0×↓) |
| `rosetta-loop` (tight caller loop, native) | avg 305.94 (611.9 ms total) | 1.0× | 15,872 | 298,559 | 253,509 | 184,501 | 105,282 |
| `loop` (`interp-loop`, cap 64 calls/trap) | **avg 9.95 (19.9 ms total)** | **30.7×** | **3,126** (~0 SMC) | **2,767** (108×↓) | **1,695** | 8,249 | **1,340** (78.6×↓) |

### Key empirical findings

1. **Zero SMC faults when bodies stay off Rosetta:** Wine process startup accounts for ~3,130 VM faults;
   `rosetta` added **~12,723 SMC write-protect faults** across 2,000 calls, whereas `nested` (`3,153`) and
   `loop` (`3,126`) added **zero**.
2. **Rosetta's SMC tracking has 4 KB x86 subpage precision:** Running an unguarded native function on the
   same **16 KB** Apple Silicon page (`0x13e00`) as `B..E` (`0x10000..0x11100`) caused **no measurable
   regression** (`32.5 vs 32.3 µs`, `+30` faults). Only when the native neighbor shared `E`'s exact
   **4 KB** x86 subpage (`0x11400`, `noisy4k`) did Rosetta re-arm SMC (~2.1 faults/call), and even then
   the interpreter stayed **6.9× faster** with **9.8× fewer Mach messages** than Rosetta native.
3. **Why live FH6 should see an even larger relative gain:** This PoC ran single-threaded on an idle CPU.
   In live FH6 (`run10-tier1`), 6–9 active cores tripled Rosetta's per-trap cost (`33 → 96 µs/SIGILL`)
   due to cross-core TLB shootdowns. Eliminating those shootdowns should amplify the speedup under real
   open-world load.

---

## 4. Risks & Limitations (What the PoC Does *Not* Prove Yet)

This PoC validates the mechanism and kernel-level payoff on a synthetic 5-function workload. It is **not**
a production interpreter. Before integrating anything into `mgf-engine.dylib`, the following real-world
risks must be retired:

| Risk | Why it matters | Required engineering control |
|---|---|---|
| **Instruction-set & flag-semantics fidelity** | Any subtle bug in `RFLAGS` (`CF`/`OF`/`AF`/`PF`/`SF`/`ZF`), 32-bit zero-extension, `RIP`-relative addressing, `MOVSX`/`MOVZX`, `CMOV`, `SHL`/`SHR`/`SAR`, or SSE/AVX/XMM state can silently corrupt decompressed audio or crash the game. | Do **not** hand-code ALU/SIMD flag math; either execute ALU/SSE primitives via tiny native host trampolines (preserving real hardware flags) or use a proven x86-64 decoder (`Zydis`/`xed`) + exhaustive differential fuzzing against Rosetta native execution. |
| **Native call-outs from inside a guarded body** | Real guarded functions in `forzahorizon6.exe` may call unguarded helper routines (e.g., `memcpy`, FMOD/zlib helpers, or Win32 APIs). Interpreting a large native helper would be slow; bailing out unconditionally loses the outer function's exit `#UD`. | Either bail out cleanly on external calls (still saving the entry side) or dispatch short unguarded leaf/helper calls via a native call-out trampoline that restores the interpreter on return — bounded and verified against SEH unwind tables. |
| **Nested faults & SEH/VEH safety** | A guarded body might legitimately touch an uncommitted stack guard page (`STATUS_GUARD_PAGE_VIOLATION`) or trigger an exception expected by SEH. | Any memory access performed by the interpreter must either be guarded (fault-recovering bailout) or hand the exact original instruction back to Rosetta before faulting so Windows SEH/stack growth behaves identically. |
| **Cross-thread concurrency on shared guarded bodies** | If two threads enter the same guarded function concurrently, the game's own VEH serializes or reference-counts decrypt/re-encrypt. | Keep all interpreter state strictly thread-local (on the exception stack) and never modify the game's VEH synchronization or memory ownership. |
| **Background protection thread (`4991a1`) sensitivity** | `4991a1` runs timing- or state-sensitive checks in the background. | Gate Tier 2 strictly behind an opt-in kill-switch and allow per-site or allowlist scoping during validation so the audio loader chain (`A..E`) can be tested independently of `4991a1`. |

---

## 5. Phase 2A Measured Census Results (Live FH6, 2026-12-05)

A read-only observer (`issue-261/phase2a/`, untracked) captured **1,306,356** live VEH transitions and
**64** decrypted guarded function bodies during FH6 startup through first car load (`pid 87992`), with
zero game bytes modified and zero execution changes:

### VEH transition mechanics
1. **Rotating trampoline ring buffer (`86.8%` of all traps, `1,133,344 / 1,306,356`):**
   - On guarded function **entry**, FH6's VEH decrypts the body and writes the displaced 1st prologue
     instruction plus `jmp entry+N` into a rotating trampoline slot (`0x14c410000..0x14c415000`), e.g.
     `movq %rbx, 0x10(%rsp)` (306k×), `movq %rbx, 0x8(%rsp)` (139k×), `movq %rbx, 0x18(%rsp)` (111k×),
     `pushq %rbx` (45k×), `movq %rsp, %rax` (5k×).
   - On guarded function **exit**, FH6's VEH re-encrypts the body and resumes at a rotating trampoline
     slot containing a single `ret` (`0xc3`, `525,116×`).
   - Every single entry/exit VEH transition leaves **all GPRs, `RSP`, and `EFlags` unchanged**
     (`gpr_changed=0`, `dRSP=0`, `eflags_xor=0`) with standard `ContextFlags=0x10001f` (no `XSTATE`).
   - Implication: Rosetta currently takes SMC faults and re-translations on **both** the guarded function
     pages **and** the rotating trampoline ring buffer. Stepping the 1-instruction trampoline in userspace
     eliminates both.
2. **Guarded tail-call pair (`12.4%` of all traps, `162,392 / 1,306,356`):**
   - One hot guarded function (`81,196×`) ends in a 2-trap guarded IAT tail-call (`#UD` → `jmpq *[IAT]` →
     returns to adjacent `#UD` → re-encrypt & return). Handling this via the native call-out trampoline
     covers **99.2%** of all `SIGILL` traffic in the game.

### Instruction-set census (13 clean matched hot functions, 1,519 static instructions)
- **Zero AVX, zero FMA, zero x87 FP, zero SSE floating-point arithmetic, zero `rep` string ops, zero
  `lock` atomics, zero `syscall`.**
- **70 distinct mnemonics**, consisting entirely of standard scalar integer x86-64 (`mov`/`movzbl`/`movslq`/
  `movabsq`/`lea`/`push`/`pop`/`cmovcc`/`sete`, `add`/`sub`/`xor`/`and`/`or`/`cmp`/`test`/`inc`/`dec`/
  `not`/`shl`/`shr`/`bt`/`imul`/`div`, `jmp`/`jcc`/`call`/`nop`, plus `31` RIP-relative memory ops) and
  **only five 128-bit XMM data-movement/zeroing ops** (`movups`, `movdqu`, `movdqa`, `movaps`, `xorps`).
- **Native call-outs are mandatory (`90` call sites: `55` direct, `35` indirect):**
  Hot guarded functions regularly call unguarded native helpers and vtable methods (`callq *%r8`,
  `callq *%r10`, `callq *disp(%reg)`). Bailing out to Rosetta on external calls would immediately expose
  the remaining guarded body to Rosetta SMC; instead, Phase 2B includes a small PE-side **native call-out
  trampoline** that runs unguarded callees natively at full speed on the real Win64 stack and returns
  control to the interpreter at the next instruction.
- **Zero `.text` patching hook point verified in stock 41303 `ntdll.dll`:**
  `KiUserExceptionDispatcher` already invokes a writable `.data` function pointer
  (`pWow64PrepareForException`, `NULL` in 64-bit processes) before `dispatch_exception`, giving
  `mgf-engine.dylib` a clean PE-side entry point with runtime self-verification of Wine's vectored handler
  list and zero modified DLLs on disk.

---

## 6. Phased Implementation & Validation Plan

To keep this change prudent, reviewable, and easy to verify at every step:

- **Phase 2A — Read-only opcode census (complete):**
  Captured and analyzed live FH6 VEH transitions and decrypted hot-path instruction histograms (Section 5).
- **Phase 2B — Audited interpreter + native call-out trampoline + differential test suite (complete):**
  Implemented [`fixes/engine/rosetta-interp/mgf-x64-interp.{h,c}`](../fixes/engine/rosetta-interp/mgf-x64-interp.c)
  and [`engine/tests/fh6-x64-interp/`](../engine/tests/fh6-x64-interp/):
  - Compiles cleanly with `-Wall -Wextra -Werror` across macOS `x86_64`, macOS `arm64`, and Windows PE `x86_64`.
  - **Suite 1 (Differential fuzzer):** `3,874 / 3,874` randomized single-instruction checks verified
    100% bit-identical to native Rosetta across all 16 GPRs, arithmetic `RFLAGS` (`0x8d5`), all 16 `XMM`
    registers, scratch memory, and stack memory (covering all 8 ALU ops across 8/16/32/64-bit, `AH..BH`
    vs REX `SIL/DIL/BPL`, shifts and `rol`/`ror` rotates by 1/`CL`/imm8, `imul`/`mul`/`div`/`idiv`,
    `movzx`/`movsx`/`movsxd`, `lea` SIB & `RIP`-relative, `bswap`, `bt`, `cmovcc`/`setcc`/`jcc` all 16
    conditions, real host-atomic `xchg`/`xadd`/`cmpxchg` + `LOCK` ALU/`inc`/`dec`, read-only `%gs:`
    TEB/TLS loads, and 128-bit/scalar XMM data moves including `pshufd`, `movss`, and `movsd`).
  - **Suite 2 & 2B (FH6 runtime model + throughput):** Realistic nested chain with rotating 32-byte
    entry/exit trampolines, indirect native helper call, 6-argument indirect vtable call (exercising
    5th/6th Win64 stack args), XMM stack copies, and a 2-trap guarded IAT tail-call (`0x07 → jmp [IAT]
    → 0x17`): **bit-identical** checksum (`c1a865ab5bd3c871`), **0 bailouts**, exact VEH counts
    (`600 / 600 / 300`), all bodies re-encrypted at rest, **`204.6 µs → 28.0 µs` (`7.3×` speedup)**.
    Suite 2B pure interpreter throughput (`120,600` steps, bit-identical `936bf456e858a495`):
    **`21.4 ns/insn`** at `-O2` (down from `30.8 ns/insn`; `-O2` measurably beat `-O3` and `-Os`
    on Rosetta I-cache).
  - **Suite 3 (Risk-mitigation & fault safety):** All 11 checks passed (`TF`/`Dr7`/`CONTEXT_XSTATE` gate,
    `PAGE_NOACCESS` & adjacent region-boundary/straddling reads (`3K`) + real `EXCEPTION_ACCESS_VIOLATION`
    delivery, div-by-zero bailout + real `#DE` delivery, misaligned `movaps` bailout, `TEB->StackLimit`
    guard-page bailout, unsupported `rdtsc` bailout, inline `#UD` rejection, protected `rsp-8` call
    bailout, and `lock xadd` + `rol` + `gs:` guarded body execution).
  - **Real FH6 static coverage check:** Audited against all `1,517` static instructions from the Phase 2A
    live hot-function dump — **0 unsupported real instructions** (only the 5 cold `int3` bytes bail out
    to Rosetta as intended).
- **Phase 2C — `fh6-d3d12` `exception_chain.h` integration + NotProton toggle (complete):**
  Wired [`mgf-x64-interp.{h,c}`](../fixes/engine/rosetta-interp/mgf-x64-interp.c) into
  [`fixes/fh6-d3d12/exception_chain.h`](../fixes/fh6-d3d12/exception_chain.h) via
  [`fixes/fh6-d3d12/guarded_interp.h`](../fixes/fh6-d3d12/guarded_interp.h) (reusing the existing
  in-memory CrossOver 41303 `ntdll.dll` VEH call-site hook with zero hook collision and zero replaced DLLs
  on disk) and added an explicit per-game NotProton `plugin-pt3` toggle row in
  [`fixes/np-plugin-fh6.conf`](../fixes/np-plugin-fh6.conf) (`[NOTPROTON_MGF_FH6_GUARDED_INTERP]`,
  `env = MGF_FH6_GUARDED_INTERP=1`, `apps = 2483190`, `tools = notproton-fex-rosetta*`) plus live toggle
  file `C:\mgf\interp.txt` and 10 s telemetry log `C:\mgf\fh6-interp-<pid>.log`. Off by default unless
  toggled on; Rosetta-only (`IsWow64Process2` guard).
  - `fixes/build-fh6-d3d12.sh`: **PASS** (0 warnings in added/modified files, all 12 D3D12 exports intact).
  - `engine/tests/fh6-exception-chain/run.sh`: **PASS** (existing 128,000-link / 249,608-total-link
    exception-chain probe unchanged, `failures=0`).
  - `fixes/test-fh6-options.py`: **PASS**.
  - **Suite 4 (`engine/tests/fh6-x64-interp/run.sh` — real stock 41303 `ntdll.dll` hook E2E):**
    `HOOK installed=1 in place`; exercises the production cold-isolation (`5` calls -> `0` interp),
    16-hit warmup (`200` calls -> `185` interp, `555` native call-outs), zero-VEH 64-bailout backoff
    (`120` calls -> frozen at `64`), and trap-saving partial-site retention (`100` calls -> `85`
    active partial runs saving `170` nested VEH traps) state machine: OFF `207.9 µs` (`gi_calls=0`) vs
    `MGF_FH6_GUARDED_INTERP=1` **`53.1 µs`** vs `NOTPROTON_MGF_FH6_GUARDED_INTERP_2483190=1`
    **`50.8 µs`** — bit-identical checksum (`78ebb21656e9a8a5`), exact VEH counts (`725/725/200`), all
    6 bodies re-encrypted at rest.
- **Phase 2D — Live FH6 hardening, optimization & verification (complete — pending prebuilt binary sign-off):**
  Hardened and optimized [`fixes/fh6-d3d12/guarded_interp.h`](../fixes/fh6-d3d12/guarded_interp.h) and
  [`fixes/engine/rosetta-interp/mgf-x64-interp.{h,c}`](../fixes/engine/rosetta-interp/mgf-x64-interp.c)
  against real-world FH6 runtime constraints:
  - **Host-stack evacuation & dynamic TLS:** `guarded_interp_try()` evacuates Wine's `KiUserExceptionDispatcher`
    frame via `NtContinue` onto a per-thread 24 KB `TlsAlloc()` stack (zero PE `.tls` directory, avoiding
    any implicit loader TLS dependency) and restores the target `CONTEXT` via `mgf_x64_resume_ctx_asm`.
  - **Tiered warmup + trap-aware adaptive backoff (zero hardcoded RVAs):** Lock-free 4,096-entry per-site
    table (`GUARDED_WARMUP_HITS = 16`, `GUARDED_BAIL_BACKOFF = 64`, fail-closed when full, read-only
    zero-syscall fast-reject for backed-off sites, `sites=N/4096` telemetry). Cold one-shot startup/init
    guarded functions stay on native Rosetta, hot audio/VFS loops activate after 16 hits with full-speed
    native call-outs, and backoff only disables sites that bail out 64 times with **zero** completions
    and **zero** saved in-process VEH traps (keeping partial trap-saving sites active).
  - **Region VM cache & hot-path optimization:** Upgraded the 8-entry 4 KB page cache to a 16-entry full
    `[mbi.BaseAddress, mbi.BaseAddress + mbi.RegionSize)` region cache with 2-compare MRU `exec`/`rw`
    fast paths plus an immutable `MEM_IMAGE` section cache for the main executable (cutting Unix syscalls
    ~2.1× per interpreted step while still invalidating non-image heap regions on every native call-out).
    Eliminated redundant `pushfq`/`popfq` on flag-independent ALU ops, replaced cascading prefix/opcode
    branches with a 256-byte `opcode_class_tbl` + `switch (op)` O(1) jump table, bounds-checked
    `tls->callout_depth`, made `last_bailout_bytes` atomic, and added `pshufd`, `movss`/`movsd`,
    `rol`/`ror`, host-atomic `xchg`/`xadd`/`cmpxchg` + `LOCK` ALU/`inc`/`dec`, and direct `%gs:` reads.
  - **Live FH6 controlled A/B/C verification (2026-12-05, High preset, `pacer=auto`, pure NotProton toggle):**
    - Session health: **`status=0`, healthy after 191 s** (plus 821 s / 13.7-min Tokyo soak), zero crashes,
      zero `FHE21`, `mem:0 div:0 veh:0 ctx:0`, `sites=848/4096` (20.7% occupancy).
    - Throughput: peaked at **542,856 Rosetta `#UD` traps saved / 10 s** and **30.8M interpreted steps / 10 s**
      (up +30% over pre-fix), cutting idle `faults/s` 2× vs broken backoff (`11,487 → 5,791/s`) and
      cutting Unix syscalls ~2.1× per step vs pre-region-cache.
    - Engine audio load times: **65** `EngineSynth` `.zip` files loaded at **median 4 s, avg 4.6 s, p90 9 s,
      max 13 s** (down from **87–123 s** baseline and **41–65 s** Tier 1 only — ~18× faster than baseline).
  - **Remaining before shipping:** Final PR review and maintainer sign-off before rebuilding and committing
    tracked prebuilt distribution binaries (`fixes/d3d12-fh6.dll`, `fixes/mgf-engine.dylib`,
    `fixes/notproton-rosetta-trap-boost.dylib`).
