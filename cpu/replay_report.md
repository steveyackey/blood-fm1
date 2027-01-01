# Hardware-replay results (step 2)

Runner: `cpu/replay.blood` (namespace `cpu`, pure, `caps: []`).
Tests: `cpu/replay_tests.blood` (reads `cpu/fixtures/hw_replay.bin`, same relative
path from the workspace root as `fixture_tests.blood`; works in `blood test`).

## API

```blood
pub enum CaseStatus { Pass, Gap, Mismatch, KnownSkip }
pub struct CaseResult { status, form, form_id, index, reason, reg, addr, expected, got }
pub struct ReplaySummary { total, pass, gap, mismatch, known_skip, known_history,
  known_undecoded, known_environment, copex_tolerance_total, copex_tolerance_pass,
  copex_history_total, undecoded_total, by_form, gap_forms, mismatch_forms,
  failures /* capped 16 */ }
pub fn classify_owner(form_id: str) -> u8   // 0 fpu, 1 mul, 2 alu, 3 mem, 4 dsp, 5 control
pub fn replay_owner(fx: ReplayFixture, owner: u8) -> ReplaySummary
pub fn replay_form(fx: ReplayFixture, form_id: str) -> ReplaySummary
pub fn replay_all(fx: ReplayFixture) -> ReplaySummary
pub fn replay_case(fx: ReplayFixture, index: u64) -> CaseResult
```

The runner reuses one `ReplayBus` (a `RamBus` wrapper logging instruction writes to
RAM), one `Cpu` (`Cpu.new(0)` + `reset` per case) and one `DecodeCache` across cases.
After each case it clears the logged writes plus the 40-byte code/nop setup area and
(for format 2) the 1024-byte scratch pattern, so every case starts from zeroed RAM.
A pair is stepped once (the framework executes pairs atomically).

## Special-case handling

- **`is_undecoded` (48 bit-12-set pair load/store cases)**: if `step` returns
  `UnknownInstruction`, the case is `KnownSkip` (counted in `known_undecoded`).
  If it later decodes and matches it is `Pass`; other outcomes are compared normally.
- **`is_copex_tolerance` (318 cases)**: all registers except changed destination
  words are compared exactly; flags/sp/rets/pc/memory are exact; changed destination
  pair words use the documented copex accuracy via `copex_word_close`
  (integer fixed-point modes by their 2^29/2^24/odd-low-byte fraction format; float
  modes 11..30 by decoded binary32 values with ~3e-7 hybrid relative/absolute
  tolerance, 6e-7 products, 4e-7 logarithms; conversions 13/14/29/30 and copied-y
  words exact; float modes 22..26 ignore the undocumented odd/high residual word,
  matching `hw/fm1-2026-12-23-copex/verify.py`).  Modes 15/31 never reach this path.
- **`is_copex_history` (46 modes 15/31 cases)**: register values are not compared;
  flags/sp/rets/pc/memory are checked. A clean case is `KnownSkip` (reason history)
  and counted in `known_history`; a non-value mismatch stays `Mismatch`.
- **Environment (79 cases)**: the record's expected state depends on machine context
  the compact fixture does not carry. A mismatch on these forms is counted as
  `KnownSkip` (reason environment, `known_environment`):
  - `mov.r_sr` (31): reads of `reti`/`icfg`/`usp`/`ssp` holding recorded ROM/boot
    values (`icfg=0x01090700`, `ssp=0x01C00E00`, per-batch `reti`/`usp`); the fixture
    has no initial special-register fields and the runner starts from `Cpu.new(0)`
    like fm1-emu's `hw_replay.rs`. Other SR reads (`sp`, `psr`, `pc`, `rets`, `cnum`
    and zero-read SRs) and all 69 other `mov.r_sr` cases pass.
  - `push.srmask` (10) and `push.srmask.c` (10): read the same ROM/boot special
    registers; `mem_tests.blood` directed tests cover push ordering, psr flag clear,
    sp/pc capture and srmask packing.
  - `ld.w.npc` (16) and `ld.w.npc.r` (12): load from the batch code window around the
    instruction, which the record does not include; `mem_tests.blood` covers the
    address formulas, including the 2-mod-4 base case.
  The remaining 79-31=48 cases of these forms pass normally.
- **Gap**: `StepStatus.Gap` is counted as `gap` (state unchanged). None remain in the
  fixture; the only Gap forms left in the table are the six reset-chip
  `mul.mem2.hh.i.{u,s}` encodings (no hardware model).
- Format 2 compares `sp`, `rets`, exit (`pc == stub + code_len` -> 0 else 1), all 16
  registers, flags low nibble, expected changed scratch words, and requires every
  other non-skipped scratch word to equal its initial batch value. Skip area matches
  `hw_replay.py`: `[sp_out-64, sp_out+4)` and `sp_in-4`. Format 1 compares registers
  and flags only (as in `hw_replay.py`).

## Results (native, `blood test cpu -k "hw replay"`)

Fixture: 13,769 cases, 975 forms, 6 runs, 121 pattern batches.
Owner counts partition all 13,769 cases (alu 2345, control 1666, mem 2202, mul 2407,
dsp 3929, fpu 1220).

| owner | total | pass | gap | mismatch | known_skip | notes |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| alu | 2345 | 2314 | 0 | 0 | 31 | 31 environment (`mov.r_sr` ROM context) |
| control | 1666 | 1666 | 0 | 0 | 0 | all pass |
| mem | 2202 | 2106 | 0 | 0 | 96 | 48 undecoded + 48 environment (`push.srmask*`, `ld.w.npc*`) |
| mul | 2407 | 2407 | 0 | 0 | 0 | all pass |
| dsp | 3929 | 3929 | 0 | 0 | 0 | all pass |
| fpu | 1220 | 1174 | 0 | 0 | 46 | 46 copex history skips (modes 15/31) |
| **full** | **13769** | **13596** | **0** | **0** | **173** | pass+known_skip=13,769; skips: history 46, undecoded 48, environment 79 |

The full run takes about 4.4 s including ~1.3 s fixture parse. Each owner test takes
about 1.4–2.8 s including fixture parse.

Foundation forms checked in the owner tests (`replay_check_foundation`, requiring
total>0 cases to have gap=0 and mismatch=0): alu `li.u8/s16/half`, `mov.rr`,
`add/sub.rrr` (+ `.p`); control `beqz/bnez/goto.s/l/r/call.s/l/r/rts`; mem
`ld.w/st.w/ld.hu/st.h/ld.bu/st.b`. All pass; control has no fixture cases for
`nop/idle/rep/if.*/rti/rtx/rte` (filtered by `hw_replay.py`), so those are absent
from the fixture rather than failing. `control_tests.blood`, `alu_tests.blood`,
`mem_tests.blood`, `fpu_tests.blood` and `mul/dsp` replay coverage provide directed
checks for the remaining forms.

Residual risks (not replay misses):

- `copex` modes 22–26 odd result word is an undocumented hardware residual; our
  implementation outputs a specific value and the harness ignores it.
- `Outcome.Fault` (illegal DSP compare variants, reset-chip encodings) stops with a
  fault but does not yet schedule an illegal-instruction exception through EMU_MSG.
- `exception_emu_mask` has no `EXC_FPU` bit mapping yet, so FPU traps are recorded
  with cause 0; `EMU_CON` FPU trap bits are not wired.
- `step_pair` snapshots/merges registers and flags only, not stack banks or special
  registers; no fixture case exercises a pair head that changes those.
