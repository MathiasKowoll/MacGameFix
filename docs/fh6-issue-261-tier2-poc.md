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

## 5. Phased Implementation & Validation Plan

To keep this change prudent, reviewable, and easy to verify at every step:

- **Phase 2A — Read-only opcode census (no execution change):**
  Capture the exact instruction histogram, max dynamic step count, and external call targets of FH6's
  decrypted guarded functions (`Func A..E` on the audio loader thread, plus `4991a1`) during one short
  capture. This bounds the exact x86-64 subset needed (e.g., whether SSE/AVX, `rep movsb`, or external
  calls even appear in `A..E`).
- **Phase 2B — Audited interpreter + differential test suite (`engine/tests/`):**
  Build the real decoder/executor for that exact instruction subset and add an automated differential
  test harness comparing every register (`RAX..R15`, `RIP`, `RSP`, `RFLAGS`, `XMM0..15`) and memory
  side-effect instruction-by-instruction against Rosetta native execution across randomized inputs and
  edge cases (flags, shifts, signed overflow, `RIP`-relative loads, bailouts, guard-page faults).
- **Phase 2C — `exception_chain` integration behind an opt-in flag:**
  Wire the interpreter into the exception dispatcher behind an explicit opt-in environment variable (off
  by default until validated), with per-thread counters (interpreted calls, bailout opcodes, max depth)
  and zero impact when disabled.
- **Phase 2D — Live FH6 A/B verification:**
  Compare live `EngineSynth` zip load times, car-switch audio latency, audio integrity (zero glitches or
  corrupted synth playback), and 100 ms Rosetta store-full frame hitches with `pacer=auto` vs `pacer=0`.
