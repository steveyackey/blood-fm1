# `cpu` package: pi32v2 CPU core framework

Pure Blood package (`caps: []`, dependency `isa`). All architectural state is
plain data in `Cpu`; execution goes through an explicit `Bus` value.
Canonical core-state serialization and hash follow `docs/emulator/notes/cpu-spec.md` §6
v1 (`STATE_VERSION = 1`; the Machine snapshot header adds magic/version/memory).

## Files and ownership

| File | Role |
| --- | --- |
| `lib.blood` | Shared constants, `Outcome`, `StepResult`, `StepStatus`, pending-exception / unknown-access records |
| `state.blood` | `Cpu`, `BootState`, flags, SR/pair helpers, canonical `append_core` / `state_bytes` / `state_hash` |
| `exec.blood` | `Bus` trait, `DecodeCache`, fetch/decode, `step` (atomic pairs), group dispatch, exception retirement |
| `control.blood` | `groups.control`: framework block scanning/finish (`scan_block_end`, `finish_step`) + foundation control forms |
| `alu.blood` | `groups.alu`: arithmetic (non-mul/div), bitops, constants, logic, moves, shifts |
| `mem.blood` | `RamBus` (step-2 flat 512 KiB RAM + optional XIP + unknown log), alignment helpers, `groups.mem` foundation loads/stores |
| `mul.blood`, `dsp.blood`, `fpu.blood` | Group stubs (`groups.mul`, `groups.dsp`, `groups.fpu`) |
| `softfloat.blood` | Bit-exact binary32/16 float helpers (`cpu.softfloat`; integer only, never host f32) |
| `fields.blood`, `forminfo.blood` | Generated fast field/dispatch tables derived from `isa/generated_table.blood` (integer form routing) |
| `replay.blood`, `replay_tests.blood` | Hardware replay runner, fixture tests, owner classification (`replay_report.md`) |
| `state_tests.blood` | Foundation tests (state, hash, bus, step, blocks, rep, pairs, traps) |
| `fixture*.blood` | Owned by the replay-fixture agent; not part of this foundation |

## Public CPU API

Read state directly (`cpu.pc`, `cpu.regs[i]`, `cpu.sp`, `cpu.ssp`, `cpu.usp`,
`cpu.flags`, `cpu.sreg_store[i]`, `cpu.rets`, `cpu.pc`, `cpu.irq_levels`,
`cpu.pred_skips`, `cpu.rep_*`, `cpu.exceptions`, ...). Field layout matches
cpu-spec §1/§6; diagnostics (`unknown_consts`, `stuck_on`, `gap_count`) and the
transient write logs (`reg_wmask`, `flag_wmask`) are excluded from the hash.

Construct/reset: `Cpu.new(core_id)`, `cpu.reset()`, `BootState.recorded(entry)`,
`BootState.recorded_stock(entry)`, `BootState.emu_compat(entry)`,
`Cpu.boot(core_id, boot)`, `Cpu.boot_recorded(core_id, entry)`,
`Cpu.boot_emu_compat(core_id, entry)`.

Register helpers (prefer these in group code so pair write masks are recorded):

- `cpu.get_r(i)`, `cpu.write_r(i, v)`, `cpu.set_r(i, v)`
- `cpu.write_r_masked(i, v, mask)`, `write_r_low_half`, `write_r_high_half`,
  `write_r_byte(i, byte_shift, v)`
- pairs: `pair_lo_index(n) = 2n`, `pair_hi_index(n) = 2n+1`,
  `cpu.get_pair(n) -> (high, low)` = `(r(2n+1), r(2n))`,
  `cpu.get_pair64(n)`, `cpu.write_pair64(n, value)`
- special regs: `cpu.get_sr(n)` / `cpu.set_sr(n, value)` with SR numbers 0..15
  (`SR_RETI..SR_PC`). reti/rete/retx/rets mask to `RETS_MASK`; psr write sets
  flags only; icfg is effective read with active ISR priority bits and bit 9
  from `ie`, store sets `ie` from bit 9; `sp`/`ssp`/`usp` are independent;
  `cnum` reads `core_id`; uspn/sspn/icfgn/icfgs read 0; pc write falls through.
- flags: `flag_n/z/c/v()`, `write_flags(value, mask)`, `set_nz(result)`,
  `set_nzc(result, carry)`, `set_flags_value(f)`, `apply_add_flags(a,b,r)`,
  `apply_sub_flags(a,b,r)`, `clear_flags()`. Pure helpers: `flags_addc`,
  `flags_add`, `flags_sub`, `flags_nz`, `add_flags`, `sub_flags`.
- exceptions/irq: `cpu.schedule_exception(kind, addr, value, pc, delay)`,
  `pending_exceptions()`, `has_due_exception()`, `take_exception(reported_pc)`,
  `cpu.irq_ready(prio)`, `cpu.enter_irq(handler, prio)`, `cpu.return_from_irq()`,
  `cpu.set_nest_ok(open)`.
- state: `cpu.append_core(out)`, `state_bytes(cpu)`, `state_hash(cpu)` (64-char
  hex SHA-256), `cpu.clear_write_log()` (framework only).

## Bus API (`exec.blood` + `RamBus` in `mem.blood`)

```text
pub trait Bus {
    fn set_pc(mut b: Self, pc: u32)
    fn read8(mut b: Self, addr: u32) -> u8
    fn read16(mut b: Self, addr: u32) -> u16
    fn read32(mut b: Self, addr: u32) -> u32
    fn write8(mut b: Self, addr: u32, value: u8)
    fn write16(mut b: Self, addr: u32, value: u16)
    fn write32(mut b: Self, addr: u32, value: u32)
    fn fetch32(mut b: Self, addr: u32) -> u32
    fn idle(mut b: Self)
    fn raise_exception(mut b: Self, cause: u32, culprit_pc: u32, reported_pc: u32)
    fn alignment_traps(b: Self, addr: u32, width: u8) -> bool
    fn note_code_write(mut b: Self, addr: u32, width: u8)
}
```

`RamBus` is the flat step-2 implementation: `RamBus.new()` (512 KiB RAM at
`RAM_BASE`), `RamBus.with_ram_size(n)`, `RamBus.with_xip(vec)`, `put_bytes`,
`put32`, `peek32`, `peek8`. Unknown accesses are counted and kept in `unknown`
(first 64) with `write/addr/width/value/pc`; exceptions are recorded in
`raised`. RAM misaligned 16/32-bit accesses perform the aligned-down access;
XIP reads across bytes. `fetch32` zero-pads at region edges and never traps.

Memory helpers (methods on `Cpu`): `cpu.load8(bus, addr)`, `cpu.load16`,
`cpu.load32`, `cpu.store8`, `cpu.store16`, `cpu.store32`; the 16/32 helpers
schedule the delayed misalignment exception and still perform the access.
Later memory agents can use these or the raw `bus` methods directly.

## Step contract

```blood
pub fn step<B: Bus>(mut cpu: Cpu, mut bus: B, mut cache: DecodeCache) -> StepResult
```

1. Fetches six bytes at `cpu.pc`, decodes via `isa.decode_window` through a
   verified direct-mapped `DecodeCache` (cache is derived state; key includes
   the fetched six-byte window, so RAM code writes are always seen).
2. A pair (form flagged `FLAG_PAIR`, `.p` twin) is **one atomic unit**: decode
   the partner at `pc + head.length`, execute head on pre-head state, restore
   pre-head registers/flags, execute partner (only memory-group partners have
   effect; a non-load/store partner runs the head and does nothing for the
   partner), merge with head winning bit-by-bit, advance over both halves.
   `cpu.pair_pending` and `StepResult.pair_pending` stay false; a fixture runner
   should step once per unit (not once per half).
3. Dispatch uses the **base** form id (`isa.form_base(dec.form)`) and group
   code to the group module:
   - `groups.alu` — arithmetic, bitops, constants, logic, moves, shifts
   - `groups.control` — branches, cache, control, jumps, returns
   - `groups.mem` — memory, stack
   - `groups.mul`, `groups.dsp`, `groups.fpu`
4. `step` owns pc advance and retirement (`groups.control.finish_step`):
   updates `insn_count`, handles `if` then/else skips (`pred_skips`, depth ≤ 32,
   jump-out/call semantics) and `rep` body loops (counts, saturation, branch
   out to own end). `StepResult.status` is `Ok`, `Gap` (known form not yet
   implemented: no state changed, `stuck_on`/`gap_count` updated,
   `unimplemented = true`), `UnknownInstruction`, `Truncated`, or `Fault`.
   An unknown/truncated/gap/fault step never advances pc or insn_count.
5. On `Ok`, retires `insn_count`, then delivers at most one due pending
   exception via `take_exception`: sets its `emu_msg` cause, calls
   `bus.raise_exception(cause, culprit_pc, reported_pc)`, reports it in
   `StepResult.exception`. On misalignment `emu_msg` bit 0 is already set at
   the culprit; misaligned load/store schedules `due_insn = insn_count + 1 + 7`.
   Delayed exception queue order is by `due_insn`, then insertion.

## Group module contract (for later semantic agents)

Group files live in namespaces `groups.<group>` (not `cpu.<group>`) because a
local `Cpu` parameter named `cpu` would shadow the package root namespace in
Blood. Each module exposes:

```blood
pub fn exec<B: cpu.Bus>(mut st: cpu.Cpu, mut bus: B, dec: isa.Decoded) -> cpu.Outcome
```

`dec` is the decoded form (for a `.p` pair head its base id/fields are the
canonical ones; use `isa.form_id(dec.base)` and `isa.field_named(dec, 'x')`).
Read registers with `st.get_r` or `st.regs[i]`; write with `st.write_r` /
`st.write_r_masked` (full/half/byte helpers record write masks used by pair
merge; **do not assign `st.regs[i]` directly** if the form may be a pair head
with a partial write). Use flag setters; they record `flag_wmask`. Mutate other
Cpu fields (sp, sreg, rep_*, pred_skips) directly through methods.

- `Outcome.Continue` — normal fall-through; framework advances pc by consumed
  bytes and decrements/flows blocks.
- `Outcome.Idle` — `idle` ran; status Ok plus `StepResult.idle`.
- `Outcome.Branch { target }` — absolute target; framework sets pc and applies
  `if` jump-out / `rep` own-exit rules. Branch forms must compute target from
  `st.pc + dec.length + offset`; calls set `rets` (`st.set_sr(SR_RETS, next_pc)`).
- `Outcome.Gap { form: dec.base }` (u16 base form index) — **return before mutating
  any state**; the framework reports the decoded form id and stops.
- `Outcome.Fault { kind, addr }` — instruction-detected fault.

### Implemented forms (step 2)

- `groups.alu`: arithmetic (except `mul*`/`div*`/`madd*`/`msub*`), bitops,
  constants, logic, moves, shifts — every table form in these groups.
- `groups.control`: branches, jumps, returns, control, cache; framework helpers
  `scan_block_end`, `finish_step`, `push_pred_skip` (if/rep blocks).
- `groups.mem`: memory and stack groups (loads/stores, RMW, `ld.d`/`st.d`,
  `ld.w.npc*`, `push`/`pop`/`ldm`/`stm`, `testset.b`); `RamBus` and alignment
  helpers.
- `groups.mul`: multiply group, arithmetic `mul.*`/`div.*`/`madd*`/`msub*`, and
  DSP ids starting `mul`/`madd`/`msub`/`sum`/`sad4`/`add4`. The six reset-chip
  `mul.mem2.hh.i.{u,s}` encodings return `Gap` (no model); `execute_form` routes
  by form id so these cross-group forms reach `groups.mul` and `copex.*`
  reaches `groups.fpu`.
- `groups.dsp`: remaining DSP forms (saturate, pack/unpack, vector lanes,
  `addsub`/`addadd`, compare masks). The unnamed `unknown4to7` / `unknown14to15`
  compare encodings return `Outcome.Fault` (illegal).
- `groups.fpu` + `cpu.softfloat`: all FPU forms and `copex.*`; binary32/16
  operations are bit-exact integers (never host f32).

Hardware replay: `cpu/replay.blood`, tests `cpu/replay_tests.blood`, results
and residual risks in `cpu/replay_report.md` (13,596 / 13,769 cases pass; 173
known skips: 46 copex history, 48 undecoded, 79 missing-environment; 0 gaps,
0 mismatches).

### Helpers for branch/control agents

- `groups.control.scan_block_end(bus, start, units) -> u32` walks units
  (pair = one unit incl. partner bytes; nested `if` includes parts; `rep`
  header includes body bytes; depth cap 32).
- `groups.control.push_pred_skip(cpu, then_end, else_end, then_start) -> bool`.
- `groups.control.finish_step(cpu, at, fallthrough, jumped, next_pc)` is called
  by `step`; do not call it from group code.
