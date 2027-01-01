# pi32v2 CPU, memory interface, replay and state spec (step 2)

Implementation spec for the `cpu` member, `fm1 run` and the state hash. Facts are restated from the
pinned references; no code or firmware bytes are copied. Paths are relative to
`~/.cache/blood-fm1/refs/` unless a repo path is shown.

| Short | Pointer | Use |
| --- | --- | --- |
| isa | `isa` @ `afcf24b4e16b646df32c6c36028f14056d91d513` | `isa/pi32v2.toml`, `docs/ISA.md`, `docs/GAPS.md`, `docs/COPEX.md`, `tools/hwtest/semantics/*.py` |
| emu | `emu` @ `80943d6` | `crates/fm1-core/src/lib.rs`, `pi32v2_exec*.rs`, `crates/fm1-soc/src/lib.rs`, `machine.rs`, `tools/hw_replay.py` |
| hw | `isa/hw/` | chip recordings; `hw/fm1-2026-11-14-bootprobe/README.md`, `hw/fm1-2026-11-15-excprobe/README.md` |
| wiki/bsp | `wiki`, `bsp` | background facts only (CC BY-SA 4.0 / MPL-2.0; do not copy code) |

## 1. CPU architectural state

`Cpu` is all state a single core needs between instructions. Put it in `Machine`; put the decoded cache
outside `Machine` (section 2). The fields below are the logical state and must be in the canonical
snapshot (section 6).

| Field | Width | Reset / boot | Notes |
| --- | --- | --- | --- |
| `core_id` | u8 | 0 (core 1: 1) | `cnum` reads this |
| `pc` | u32 | app entry (`r1` in recording) | halfword aligned; next PC = pc + instruction bytes |
| `r0`..`r15` | 16 x u32 | 0 except boot `r0` | `sp` is not `r15`; pairs are `(r(2n+1),r(2n))` |
| `sp`, `ssp`, `usp` | 3 x u32 | 0; boot sets them | three separate registers; see stack/mode rules |
| `flags` | u4 | 0 | psr bits 3..0 = N(8), Z(4), C(2), V(1); C=1 means **no borrow** |
| `psr` rest/storage | u32 | 0 | read is `(storage & !0xf) | flags`; writing `psr = R` sets flags only |
| `sreg_store[7]` | 7 x u32 | 0 | indexes: `icfg`=0, `reti`=1, `retx`=2, `rete`=3, `sspn`=4, `psr`=5, `sr4`=6 (`lib.rs:1798-1838`) |
| `rets` | u32 | 0 | write/pop masks to bits 26..1, `& 0x07fffffe`; hardware indicates `reti/rete/retx` are cut the same way (`ISA.md:50-53`) |
| `user` | bool | core 0 true, core 1 false | user/supervisor mode; `sp` is the active stack |
| `user_irq` | u32 | 0 | bit per IRQ depth: was interrupted code in user mode |
| `irq_levels` | Vec<u8> | empty | active ISR priorities, innermost last; deterministic order |
| `ie` | bool | false | global interrupt enable; second gate is `icfg` bit 8 |
| `icfg` effective | derived | 0 | read = `(stored & !0x2ff) | active_prio_bits | (ie?0x200:0)`; store bit 8 master gate, bit 9 = `ie`; `set_icfg` stores and sets `ie` from bit 9 (`lib.rs:1801-1837`) |
| `nest_ok` | bool | false | nesting open only while an ISR's `reti` is saved on stack; push `reti` sets it, pop `reti` clears it, IRQ entry clears it, `rti` restores `!irq_levels.is_empty()` |
| `rep_start/end/count/reg` | 3 x u32 + option | 0/none | active hardware repeat body; interrupts wait while `rep_end != 0` |
| `pred_skips` | Vec<3 x u32> | empty | active `if` then-parts: `(then_end, else_end, then_start)`, depth capped at 32 |
| in-flight pair | optional | none | held head results + write masks; either include in state or make `step` atomic (section 2) |
| `unknown_consts`, `stuck_on` | counters | 0/none | diagnostics; exclude from hash, report in errors |
| `emu_con`, `emu_msg` | u32 | `emu_con=3`, `emu_msg=0` | CPU trap controls/causes in step 2; later SFRs `0x1EEF0D0/D4` (EMU_CON bits 0/1 read 1; bit 2 integer/float div-by-zero trap; bits 16..20 FPU traps) |
| pending exceptions | queue | empty | `(due_after_insns, cause, culprit_pc, addr, width, value)`; deterministic delay 0/3/7 instructions (section 3) |

`target/` or debug state (predecode cache, profile histograms, trace/logs, unknown-access log) is
derived and is **not** in `Machine` or the hash. `insn_count` and `cycle` may be in state for debugging; the
cycle is part of the machine state, so include it in the snapshot/hash header.

**Logged boot state vs emu.** The hardware recording at app entry
(`hw/fm1-2026-11-14-bootprobe/README.md:34-52`) has `r0=0x01C7FE08` (boot object at `r0+24=0x01C7FE20`),
`r1=entry`, `psr=0`, `icfg=0x02050500`, three distinct `sp/ssp/usp`, non-zero `reti`/`rets`. fm1-emu's
`Machine::start` (`machine.rs:1386-1413`) starts `pc=entry`, `r0=BOOT_PARAMS=0x01C7FC00` (header at
`+0x18`, `fwsc-spec.md` §5), other registers/flags/icfg 0, and `user=true`; `stock_boot` writes the boot
object (`fm1-soc/lib.rs:1718-1754`). Keep the boot object address and initial register block as a
`BootState` parameter; default user-facing boots to the recording, with an emu-compat option for catalogue
hashes. Do not hard-code the address. Also note emu's `RAM_SIZE=1<<20` (`machine.rs:1304`) while the plan
and wiki say 512 KiB; make `ram_size` configurable, default 512 KiB (boot params fit in 512 KiB).

**Stack/mode switch** (`emu/docs/stock-firmware.md:53-63`, `lib.rs:219-231,562-581,2772-2786`):
- `sp` is the active stack; `usp` and `ssp` are independent registers. `ssp = R`/`usp = R` do not move
  `sp` (the old emu shortcut that moved `sp` was wrong).
- IRQ taken in user mode: save `sp` to `usp`, set `sp=ssp`, set `user=false`, mark `user_irq` bit for
  this depth, set `reti=old pc`, clear `nest_ok`, jump to handler. IRQ in supervisor mode stays on the
  same stack. IRQ entry pushes priority; IRQ is taken only at a whole-instruction boundary outside a
  pair/`if`/`rep` and when `prio > current` and `nest_ok` if nested.
- `rti`: restore mode from `user_irq` at the popped depth (no IRQ in progress → user mode); if returning
  to user mode and not already user: `ssp=sp`, `sp=usp`, `user=true`; `pc=reti`; `nest_ok` = still inside
  an outer ISR. `rtx` jumps `retx`; `rte` jumps `rete`; `rts` jumps `rets`. Hardware observes `rti/rtns`
  select `reti`, `rtx/rthw` select `retx`, `rte` selects `rete`, `rtss` selects `rets`; visible mode
  effects of the latter are unresolved (`ISA.md:200-214`, `GAPS.md:66-84`).
- `reti`/`rete`/`retx` are return registers (EPC/ERET state); there is no separate hidden EPC register.
  `uspn/sspn/icfgn/icfgs` read 0 in observed context; dedicated `sp = uspn` etc. accesses the normal
  `usp/ssp` bank (`ISA.md:54-65`). Model them as zero-reading storage unless a replay case proves
  otherwise.
- Shadow/hidden bank state beyond these is untested; record it as a risk if a firmware depends on it.

## 2. Fetch, decode, pairs, blocks and predecode

- **Window**: instructions are 2, 4 or 6 bytes, little-endian, contiguous halfwords. Fetch
  `lo=fetch32(pc)`, `hi=fetch32(pc+4)` and form `win = lo | hi<<32`; decode never uses bytes above 6.
  Decode from the `isa` table (1,171 forms in table order, `(win & mask)==match`, first match; lengths
  969/144/58); return form id + raw field values. Read at region edges zero-padded, never panic.
- **PC increment**: `next_pc = pc + len`; branch/call offsets are byte offsets from `next_pc`, already
  scaled by table field `scale`; `goto.s/l`, `goto.r`, `call.s/l/xl`, `call.r`, `callns.r` forms. Calls
  set `rets = next_pc` (masked); `callns.r` return-register selection by its low 2 field bits is
  unresolved (`GAPS.md:66-69`); `gotoss.xl` saved next PC in `rets` and used a relative offset.
- **Pairs**: forms whose syntax ends in `#` are pair heads (`.p` twins). The head and next decoded
  instruction execute together as one unit. The second reads registers as they were **before** the head;
  head writes are held with byte/half masks and committed after; when both write the same register/bits
  the **head wins** (partial half writes merge; `v3.py:pair`, `lib.rs:1623-1665`). A pair counts as one
  unit in `if` block sizes and `rep` body length; interrupts do not fire between halves. Partner is
  normally a 16-bit load/store on r0..r7; hardware says a non-load/store partner ran the head and did
  nothing for the partner (risk to reproduce if encountered).
- **`if` blocks**: opener has table `block = {then, else}` in units; on the chip second-word bits
  `(30,31)+1` = then units, bits `(28,29)` = else units (0 = no else). A unit is one instruction or one
  pair; a nested `if` counts as one unit including its parts; `rep` header includes its body bytes. The
  block end is found by walking decoded instructions (`lib.rs:3095-3145,4663-4715`). Skip then/else by
  computed byte lengths; jumps out of a then-part end the construct; calls into functions do not;
  nesting depth capped at 32. `if` comparisons do not write flags.
- **`rep`**: register form (`03 xx`: reg low 4, body bytes `2*(bits4..7+1)`) and immediate form
  (`8x xx`: count bits8..12+1); body is 2..32 bytes after the header, table `body` field. Count
  `c=0` skips body and stays 0. Otherwise `runs = c<32 ? c : (c&31)+1`, max 32; register becomes
  `c-runs` (0 below 32; low five bits 31 from 32 up); interrupts wait until the body completes.
  Hardware also reports nested-block oddities (`ISA.md:157-166`): an `if` immediately after an `if`
  opener, `rep` inside a false `if` still running once, nested `rep` counts; treat as known quirks and
  test if a firmware needs them.
- **Table branches**: `tbb [R]`: `pc = next_pc + 2*byte[next_pc+R]`; `tbh [R]`: 
  `pc = next_pc + 2*halfword[next_pc+R]` (table follows the instruction; R pre-scaled) (`lib.rs:2732-2739`).
- **Predecode cache**: direct-mapped by PC, decoded line contains form id/fields/pair flag and optional
  fast-path op; XIP lines can be trusted, RAM code lines must be invalidated on any write to RAM
  (compare instruction bytes or a code-write counter; `lib.rs:413-446,620-690`). Keep it in a separate
  `DecodeCache` passed to `step/run`, not in `Machine`; drop on snapshot load and on writes touching a
  cached range. It is derived state and excluded from hash/snapshot. Unknown word: return
  `UnknownInstruction{pc,raw}` and stop; never silently map to `nop`.

## 3. Instruction semantics

Authoritative behaviour: `isa/tools/hwtest/semantics/*.py` (~2,500 lines, checked against all hw
captures; especially `p.py` arithmetic/logic/shifts/constants/bitops, `r.py` multiply/DSP, `s.py`
float/divide, `m2.py` memory/rmw, `b2.py` branches, `v3.py` blocks/pairs/rep, `k2.py` stack/special
registers, `q.py` DSP saturating/abs, `d2.py` memory multiply). When sources disagree, replay hardware
wins. fm1-emu's `lib.rs`/`pi32v2_exec*.rs` are a second implementation, but it uses host `f32` for FPU
and is not safe for bit-exact floats.

**Flags** (psr bits 3..0; `lib.rs:8655-8681`, `isa-notes.md:524-550`):
- N = result bit 31; Z = result == 0; C = carry out / no borrow (set on `a + b`, on `a - b` when no
  borrow, i.e. `a + !b + 1` carry out); V = signed overflow `((a^r)&(b^r))>>31`.
- Add/sub/add-with-carry/sub-with-carry/brev-add write all four. Logic, 32-bit multiply, extensions
  (`.b0/.l`), bitfields (`insert/uextra/sextra`), byte-order (`rev8/rev16/revs`), `clz/cls`, `sat16`,
  `zcmp`, 32-bit rotates write N and Z and keep C/V. 32-bit shifts `<< >> <<< >>>` write N/Z/C (bit last
  shifted out, kept for count 0) and keep V. 64-bit pair shifts write only C; 64-bit pair rotates write
  none; 64-bit products/divide write none; 64-bit MAC (`madd/msub`) writes only C (carry/borrow out of
  the 64-bit add/sub). `testset.b` sets low 4 bits to old byte bits 3..0. `cc = 0/1` writes C only.
  Pushing `{psr...}` clears flags; reading psr does not. `fcmp/fmin/fmax` write compare flags (below).
  Moves, constants, loads, `abs/min/max`, FPU arithmetic write none. 32-bit divide writes N/Z only
  (Z = quotient 0, N = quotient bit 31); pair divide none. DSP lane shifts write none. When in doubt use
  the model and replay.

**Form/group checklist** (all 1,171 forms; 975 have replay cases):

| Group (forms) | Special cases / model |
| --- | --- |
| arithmetic (76) | add/sub/rsub, addc/subc, `add.brev.rr` (bit-reversed add, all flags); `div.{s,u}.{rrr,ppr}`; zero divisor returns 0 and no trap unless EMU_CON bit2 (`s.py:175-194`); `abs` saturates `0x80000000→0x7fffffff`; `min/max`; `clz`/`cls` (cls counts sign bit, cls(0)=32); `sgn/zcmp` → -1/0/1 |
| logic (35) | and/or/xor/not/bic, bit/index forms, modimm immediates; N/Z only |
| shifts (56) | immediate field 0 means 32 (64 for pair); register count = low 8 bits; counts ≥32 shift all out (`<< >>`=0, `>>>`=sign); `<<<` saturates signed; `ror/cycc` variants; `shiftr` pair rounds/saturates with modes; `lsr.rri.vb`/`asr.ppi.rnd.vh` lane forms no flags |
| multiply (58) | 32-bit mul N/Z; 32x32→64 `mul/madd/msub` pair; 16x16 and memory variants saturate to 16/32; `mul2/madd.mul2/msub.mul2` two lanes; `.b12` second-word bit12 ignored; memory multiply forms per `r.py`/`d2.py`; 6 `mem2.hh.i` reset chip (avoid/flag) |
| dsp (470) | halfword/lane adds/subs, saturating/averaging, packed multiply, vector `all/any/cmp`, saturating `abs/negs`, `sat8/vsat16/unpack4`; models `r.py`, `q.py`, `d2.py`, `fpu`/`dsp` in `pi32v2_exec/dsp.rs`. Revision-3 encodings run as older forms on this chip (`GAPS.md:111-114`) |
| memory (132) | loads/stores b/h/w/d, signed/unsigned, sp-relative, indexed/scaled (`<<3` for pair index), pre/post-increment, `npc`-relative, read-modify-write; pair accesses need only 4-byte alignment; post-inc load into own base keeps loaded value; pre-inc store of base stores pre-increment value; 64-bit store odd register read after base update; high-half stores; `ld.w.npc` base = pc+4 rounded up (4-byte at 2 mod4 base=pc+2); misaligned alignment rule below |
| stack (27) | push/pop ranges, rmasks, special-register lists; push stores lowest-numbered at lowest address (first printed highest); pop ascending assigns reverse; pop `{pc,...}` jumps; `rets` masked; push `psr` clears flags; `(c)` push same values |
| branches (167) | compare-and-branch against zero/imm/reg, `if/ifs/iff`, unsigned/signed/float, bit-test, `dbnz`, flag branches `ifeq/ifne/ifcs/ifcc/ifhi/ifls/ifge/iflt/ifgt/ifle`, `ifs2ns` tests r0 bit0, `goto`; all preserve flags; offsets from `next_pc`; float unordered ordering by sign/magnitude |
| jumps (3) | `goto.r`, `call.r`, `callns.r` (unresolved selection; emu treats as `rets=next_pc`, jump R) |
| returns (4) | `rts`→rets; `rti` mode/stack rules; `rtx`→retx; `rte`→rete; `rtss/rtns/rthw` per ISA.md observations; special-register variants |
| control (24) | `nop`/`csync`/`pfetch` no-ops; `idle` calls bus idle (wakes on IRQ); `sti/cli` set/clear `ie` (+`icfg` bit9); `sti.r/cli.r` operand previous icfg / bit9 semantics; `swi/syscall/bkpt/hbkpt/btbclr` trap vectors; `lockset/lockclr` bus lock (retry on failure); `trigger` no-op; `wfe/sevl/sevg` event ops unresolved; `rep/rep.i` above |
| cache (4) | `iflush/flush/flushinv` and `pfetch` no architectural data effect in step 2; record access if desired |
| bitops (20) | `insert/uextra/sextra` with p,l; l=0: insert changes nothing, u/sextra give 0; field clipped at bit31; signed sextra sign is field bit l-1 even past bit31; `popcnt.rr` is a nop on this chip, `popcnt.r_pair` copies low half of the low register; `rev*`, `sgn`; N/Z only |
| constants/moves (45) | li.u8/neg5/zero_hi/modimm/s16/u32/sr_u32, `li.half/byte`, `li.zero_pair`; no flags; `mov.rr/pair/half`, special-register moves, `sp=usp/ssp`, `usp/ssp=sp`, `uspn/sspn` forms; `cc.set`; `rets` mask |
| fpu (50) | see softfloat rules below; `3f e5`/`3f f5` encodings in `fm1-isa/src/fpu.rs`; ops add/sub/mul/div/fmin/fmax/madd/msub, ftoi/ftou/ftof with even/trunc/ceil/floor, itof/utof, half/full conversions, `fcmp`, `iff` compare branches/blocks |
| copex (1) | `copex.ppi` (and `.p`): CORDIC sine/log/exp/sqrt etc; no bit-exact model; compare with tolerance; modes 15/31 depend on prior hidden state, exclude/report gap (`COPEX.md`, `GAPS.md:106-110`) |

**FPU bit-exact rules** (`s.py`, `isa-notes.md:547-553`, `hw/report-s.md`):
- Do not use host `f32` for results/comparisons. Use integer/softfloat with exact rational-style
  significand arithmetic and nearest-even rounding (subnormals included; overflow to signed infinity).
- Any NaN operand/result of arithmetic (`+ - * /`, `madd/msub`) is canonical `0x7F800001` (sign and
  payload dropped); `0/0`, `inf/inf`, `inf - inf`, `0 * inf` are that NaN; division by zero of nonzero
  gives signed infinity (`1/0=0x7F800000`, `-1/0=0xFF800000`); multiply by zero rules as in `s.py`.
  `madd.f`/`msub.f` round the product to binary32 **before** adding/subtracting (not FMA).
- `fcmp`/`fmin`/`fmax` flags: less = 8, greater = 2, equal (including ±0) = 6, unordered = 3.
  `fmin/fmax`: number beats NaN; two NaNs return b; `fmin(+0,-0)=-0`, `fmax(+0,-0)=+0`; equal finite
  returns b.
- `ftoi` signed clamp `[-2^31, 2^31-1]`, `ftou` unsigned clamp `[0, 2^32-1]`; NaN/±inf map to the
  range end by input sign; rounding modes even/trunc/ceil/floor. `ftof` rounds float to whole float
  (rounding modes), NaN → sign|`0x7FC00000`, inf unchanged.
- `ftof.half` (f32→binary16 in low half, preserves upper half) and `ftof.full` (binary16 low half→f32)
  preserve NaN class/sign, drop payload: half NaN = `0x7E00`/`0x7C01` (quiet/signalling), full NaN =
  `0x7FC00000`/`0x7F800001`; infinities `0x7C00`/`0x7F800000`. `itof` signed, `utof` unsigned.
- `copex` values use the documented formulas (`COPEX.md`) within ≈2.5e-7 relative/absolute (integer
  products/logs looser); modes 15/31 are history-dependent and not deterministic from visible state.
- Divide-by-zero trap: with EMU_CON bit 2, integer and float division by zero raise exception cause
  (`EMU_MSG` 4) about 7 instructions late, result still written; without it integer result 0 and float
  per IEEE above.

**Alignment trap and exceptions** (`hw/fm1-2026-11-15-excprobe/README.md:35-45`,
`fm1-soc/lib.rs:984-992,1158-1178,1261-1356`):
- 16-bit access at odd address and 32-bit access not 4-byte aligned to RAM always trap on hardware:
  set EMU_MSG bit 0, still perform the access at the aligned-down halfword/word (mask lane), and take the
  CPU exception (IRQ1) about 7 instructions later (5–6 after pair). `fetch32` never traps and is
  halfword-aligned. Pair `d[...]` accesses require 4-byte alignment.
- `compat`: reproduce the access and record the cause/pending exception deterministically; if IRQ1 is
  enabled, deliver after the delay; if not enabled, keep the cause in `emu_msg` and continue (matching
  hardware/emu strict behavior without stopping the run). `device`: report as a fault (stop `fault`)
  with both culprit PC and reported PC. Keep a policy flag so emu-hash comparison can suppress only the
  architectural trap while still logging it.
- Illegal instructions (`iff` pair forms `00 e8..` with bits set, `btbclr` `23 00`, etc.) set EMU_MSG
  bit 1 and raise the exception, or halt as unknown if no handler; `45 00..48 00` are hardware nops.
  FPU traps from EMU_CON bits 16..20 (`s.py`/excprobe): cause about 3 instructions late (one case at the
  instruction with destination unwritten); model the recorded rules, report unresolved cases.

## 4. Memory/bus interface and decoupling

fm1-emu's CPU never touches devices: every access goes through `Bus` (`fm1-core/lib.rs:48-126`):
`read8/16/32`, `fetch32` (true contents; loads may be faulty), `write8/16/32`, `tick`, `idle`,
`hw_lock`, `spin`, `illegal`, `code_mark/code_writes`/invalidation hook. Implement the same boundary in
Blood: `cpu` defines a `Bus` value/interface passed explicitly to `fetch`/`step`; `chip` implements it
over `Machine` (RAM + flash XIP + MMIO); step 2 uses a tiny RAM stub with 512 KiB zeroed RAM and no
devices. Keep `caps: []` on `cpu`; no file/clock/network calls. A pure function or generic over a `Bus`
record is enough; if Blood cannot pass interface values generically, use one concrete `Bus` struct with
RAM/XIP slices and an optional device callback, and have `chip` wrap it without changing CPU code.

Step-2 address map (rest from `hardware.md`/`fm1-soc/lib.rs` for later steps):

| Region | Range | Behaviour in step 2 |
| --- | --- | --- |
| RAM | `0x01C00000 + 0..ram_size` (512 KiB default) | fast path LE byte/half/word; `0x01C7FC00`/boot object inside; invalidate predecode on writes to RAM code |
| XIP | `0x02000000 + xip[..]` | read-only flash window/code; `fetch32` and loads; writes recorded as unknown/flash-write fault |
| Everything else | MMIO/null | step 2: unknown access is **recorded** (address, width, read/write, value, pc) and returns a defined benign value (0) with no side effect; later `chip` replaces with devices. Never silently swallow. |

Access rules: derive `offset = addr - base` in u32 with wrapping; bounds-check `u64(offset)+width <= len`;
`fetch32(pc)` and `fetch32(pc+4)` on RAM/XIP; at the last bytes read available bytes and zero-pad, never
panic. Loads/stores to RAM in `compat` do aligned-down access on misalignment and schedule the delayed
exception; strict/device mode faults. Post-increment and pair semantics belong in CPU instruction code,
not the bus. Unknown accesses and deterministic exceptions are returned in the step outcome/result
(`errors` and `unknown_accesses`), not printed or panicked; no host UB. Unknown instruction stops with
`stopped: "unknown_instruction"` and raw bytes/PC; unsupported known form stops as emulator gap (exit 3)
with form id.

## 5. Hardware replay driver and committed fixtures

Setup from `emu/tools/hw_replay.py` and `fm1-soc/examples/hw_replay.rs` (format 2 unless noted):
- Six runs: `fm1-2026-10-24`, `-v2`, `-v3`, `-v4`, `-v5`, `fm1-2026-11-14-bit12`; read all `*.jsonl`
  sorted plus `patterns.json` and `*.patterns.json`.
- Filter: skip `id=="nop"` entirely (not a skip reason; 1,114 records); skip `block/setup` when table
  form has `block`/`body`, id `tbb/tbh`, or record has `before/after/entry/model` (1,377); format-2
  requires `batch` in merged patterns (0 missing). If `pair_b`, append second instruction bytes
  (`ld.w`/`st.w`, fields d/b/n via table). Format 1: `sp=rets=scratch=0x01C38000`, `stub=0x01C30000`,
  no scratch words. Format 2: `words=patterns[batch]`; replace word `(sp_in-4-scratch)//4` with `stub`;
  use `sp_in, rets_in, scratch, stub`.
- Counts verified on `afcf24b`: raw **16,260** → nop 1,114 excluded, block/setup 1,377 skipped → kept
  **13,769 cases / 975 forms** (v1 6,204, v2 5,025, v3 2,284, v4 36, v5 28, bit12 192). Breakdown:
  format 1 = 6,204, format 2 = 7,565, `pair_b` = 2,304; kept groups: dsp 5,647, memory 1,794, branches
  1,552, fpu 856, multiply 848, arithmetic 775, shifts 758, stack 408, logic 373, bitops 286, constants
  185, moves 173, cache 48, control 30, jumps 24, returns 12. 196 forms have no replayed case (mostly
  block/setup/control/reset forms). `copex.ppi` accounts for 364 kept cases: 318 tolerance-comparable
  (modes 0..14,16..30) and 46 history-dependent modes 15/31. `pi32v2_cases.py` is a different selection
  (adds `smk37-2026-12-10-fp-pairs`, skips `ld.w.npc`); use `hw_replay.py` rules and record skip reasons.
- Per case: code bytes at `stub`, 32 zero bytes (nops) after code; scratch words at `scratch+4k`
  (format 2 only); fresh CPU (`pc=stub`, `regs=in_values or in`, `flags=flags_in&0xf`, `sp`, `rets` masked
  `&0x07fffffe`); step once, and once more if a pair is pending. Compare `r0..r15`, `flags&0xf`, and for
  format 2 `sp`, `rets`, `exit` (`0` fall-through when pc == stub+code_len, else `1` taken), and changed
  scratch words; ignore scratch addresses in `[sp_out-64, sp_out+4)` and `sp_in-4` (runner exit push and
  return slot). Format 1 compares registers/flags only.
- **Fixture**: write a dev generator (e.g. `tools/gen_replay_fixture.py`, never a runtime dependency)
  against pinned `isa` that applies the same filter and emits a compact committed file, e.g.
  `emulator/tests/fixtures/replay-v1.bin` plus `manifest.json` (commit, counts, skips by reason, SHA-256,
  field format version). Store per case: form id/index, code bytes + length (+ pair flag), stub,
  flags in/out, 16 input regs, only **changed** output regs (bitmask+values), sp/rets in/out, exit,
  initial scratch words only for addresses near input regs/stores/known RMW targets (average 0.7 words,
  max 17; ≈80 KB total for all 13,769 with the pi32v2_cases retention rule), and changed memory words
  (avg 0.27). Discard the 1 KiB per-batch patterns and all raw jsonl. Estimated compact binary ≈1.2–1.6 MB
  (or ~3.5–4.5 MB text); mark copex tolerance/history cases and unresolved trap/control cases in the
  manifest so the gate reports "matched N, tolerance M, known gaps K with reasons". Do not commit
  firmware bytes; instruction bytes/register values from the CC0 hardware runs are test data only.
- **Test strategy**: one test iterating the whole fixture (fresh CPU/stub per case; no per-case test
  allocation overhead) so a single loop covers all cases; print first mismatch with case index, form,
  bytes, disassembly and expected/got diffs. Keep a small hermetic fixture subset if desired, but the
  committed full fixture stays in repo. Nix sandbox: source must be in the flake/repo; read fixture
  relative to the package/test source (`std.sys.Fs` only in `emulator`/a test harness allowed caps, not
  in `caps: []` core packages); no `/Users`, `~/.cache`, `refs/` or network at test time; generator is a
  dev tool, not run by Nix. Add replay counts to `fm1 check`/docs.

## 6. `fm1 run`, result JSON and canonical state v1

Minimal result schema consistent with `docs/emulator/agent-api.md` (step 2 adds `errors`):

```json
{
  "stopped": "condition|breakpoint|fault|unknown_instruction|limit_guest|limit_wall|both_cores_idle|watchdog_reset",
  "summary": "human-readable why and where",
  "core": 0,
  "pc": "0x02000120 <entry+0x0>",
  "cycle": 1234,
  "ms": 0.0051417,
  "state_hash": "<64 lowercase hex SHA-256>",
  "profile": "compat-240",
  "errors": [
    {"kind": "unknown_instruction|unimplemented|fault|misaligned|div0|illegal",
     "pc": "0x02000124", "raw": "0xc0ff...", "form": "optional id",
     "address": "0x01c00001", "width": 4, "write": false, "value": "0x...",
     "culprit_pc": "0x...", "reported_pc": "0x...", "message": "..."}
  ],
  "unknown_accesses": {"count": 0, "first": "read 0x00013b10 at 0x02001f00"},
  "next": ["explain", "state"]
}
```
`cycle` is guest cycles; `ms = cycle / 240000` for `compat-240` (profile string in every result).
`stopped`/exit codes: goal reached 0, firmware fault 1, bad usage 2, emulator gap 3
(`unknown_instruction`, `unimplemented`). `limit_wall` is non-deterministic; determinism checks compare
equal guest-time stop causes. `state_hash` is full 64-char SHA-256 (plan-review asks fixed width; the
16-char example in agent-api is illustrative, not the gate hash). `errors` is always present (possibly
empty), deterministic order; `unknown_accesses` lists first few and count.

**Canonical snapshot/state hash v1** (all integers little-endian, no padding, fixed order; `state_hash =
hex(SHA-256(canonical_bytes))`; snapshot file is these same bytes):
- Header: magic `"FM1SNAP\0"` (8 bytes), `version u8=1`, `profile u8` (0 compat-240, 1 device),
  `ram_base u32`, `xip_base u32`, `cycle u64`, `halt_code u8` (0 running, else stop/fault code),
  `halt_pc u32`.
- Memory: `ram_len u32`, `ram[ram_len]`, `xip_len u32`, `xip[xip_len]`, `flash_len u32`,
  `flash[flash_len]` (0 in minimal RAM-stub tests).
- Core 0 section, then `core1_present u8`; if 1, same section for core 1:
  `core_id u8`, `pc u32`, `regs u32[16]`, `sp,ssp,usp,rets u32`, `flags u8`, `sreg_store u32[7]`,
  `user u8`, `user_irq u32`, `ie u8`, `nest_ok u8`, `irq_levels_len u32` + `u8[]`,
  `rep_start,rep_end,rep_count u32`, `rep_reg u8` (`0xff` none), `pred_skips_len u32` + `(u32,u32,u32)[]`,
  `hold_irq u32`, `insn_count u64`, `emu_con u32`, `emu_msg u32`, `pair_pending u8` + if 1
  `u32[16]` values + `u32[16]` write masks, `exc_count u32` + each `{due_insn u32, kind u8, addr u32,
  value u32, pc u32}`.
- Exclude derived/debug data: predecode cache, histograms, traces, unknown-access log, stop summary
  text. No unordered maps; any future device sections bump `version` (v2 adds chip/board/event queue).
- In Blood: build a `Vec<u8>` in this exact order with explicit LE append helpers (use `@overflow(wrap)`
  on packing arithmetic); hash with `std.crypto.sha256(bytes)` and `std.enc.hex_32` as in
  `emulator/fetch.blood:75-80`; keep the buffer out of `Machine` (transient). Hash excludes cache so
  "1000 steps in one call vs ten" and "step forward/back" hash equal; measure hashing cost (~1.6 MB).

**First synthetic program test**: assemble with the pi32v2-isa assembler in a dev step and commit bytes
(no firmware): at XIP `0x02000120`, `r1=0`, `r2=1000`, loop `r1 = r1 + r2; r2 = r2 - 1;
r3 = r1 * r2; if (r2 != 0) goto loop`, then `r0 = 0x1234`, `nop`/`stop pc`. Assert after loop
`r1=500500`, `r2=0`, `r3=0`, expected flags/Z, exact retired count/cycles (compat), `stopped` reason,
and JSON schema/exit code. Also test: `rep` loop, `if` then/else, pair write-first-wins, one 6-byte
instruction, misaligned compat recording vs device fault, divide-by-zero with/without EMU_CON bit2,
bit-exact FPU cases from the replay fixture, snapshot round-trip hash equality, and 1000-step chunking
hash equality. **Speed plan on this Mac**: build release (no checks), run a tight deterministic loop
for 10^7 instructions through `fm1 run --until cycle=...`; measure wall time externally (core has no
clock), compute insn/s, MHz-equivalent and real-time factor (`insn/s / 240e6` for compat-240); repeat
with cold vs warm predecode and with a representative straight-line mix of ALU/load/mul/branch/FPU; time
state hashing, snapshot copy (512 KiB RAM) and a 1000-step session save/load. Report numbers in the PR.

## 7. Risks, unknowns and Blood implementation advice

- **Blood traps on overflow by default**: add `@overflow(wrap)` to every CPU/memory/encoding function
  doing wrapping arithmetic, or use explicit unsigned helpers; beware `u32 << n` with `n>=32`, shifts by
  0 meaning 32/64, and address/length checks done in `u64` to avoid wrap. No mutable globals: pass
  `Machine`, `Cpu`, `Bus` and `DecodeCache` explicitly; keep core packages `caps: []`.
- **RAM layout**: hold 512 KiB as one `[u8]`/`Vec<u8>` in `Machine` (do not copy per step; pass mutable
  slice/reference); byte access with LE lane math, halfword lane `(addr&2)*8`, word lane `(addr&3)*8`;
  avoid `Vec.get` clones (index views); snapshot copy ~11 µs/512 KiB measured in plan notes. Predecode
  cache separate and invalidated on RAM writes.
- **FPU**: emu's `fpu.rs` uses host `f32` and is not portable/bit-exact; implement integer softfloat
  from `s.py` / `report-s.md`, test all 856 FPU replay cases plus directed NaN/subnormal/clamp/rounding
  vectors; don't use host float min/max/NaN.
- **Known semantic gaps**: `callns.r` return/mode selection, `gotoss.xl`, `btbclr` buffer effect,
  `wfe/sevl/sevg` event delivery, `swi/syscall/bkpt` modes, `reti/usp` hidden state, `copex` bit-exact
  values and modes 15/31 history, nested `if`/`rep` quirks, 6 `mem2.hh.i` resets, `iff` pair/illegal
  forms, FPU trap timing (bit19 second trap). Implement what the table/models/replay prove; report the
  rest as known gaps with counts, never silently nop or claim exact match.
- **Sign/extensions and operands**: signed compare immediates sign-extend, unsigned families
  zero-extend (`isa-notes.md:312-318`); modimm 12-bit rotation uses 32-bit rotate (0→32); `li.s16/u32`
  low half first; `rlist4`/`rmask` ordering; high-half stores; `npc` addresses. Use table fields and
  models, not hand-decoded masks.
- **Boot/state ambiguity**: recording `r0=0x01C7FE08` vs emu `0x01C7FC00`; 512 KiB vs emu 1 MiB RAM;
  recording `icfg=0x02050500`/`r1=entry`/stack/return regs vs emu zeros; make boot state explicit and
  record which mode was used. Predecode cache must not leak into hash/snapshot.
- **Determinism**: no wall clock/thread/random in core; fixed field order LE, no maps; wall limit
  exempt; exceptions queued deterministically with culprit and reported PC; `unknown_accesses` and
  errors ordered by occurrence.
- **Licensing**: isa table/docs/hw CC0-1.0; semantics/models/tools MIT-0; fm1-emu MIT (keep notice, do
  not paste large code); wiki CC BY-SA 4.0 (link/restate facts, no pasted text); bsp/fm1-base MPL-2.0
  facts only; Felucca GPL-3.0 never copy. Do not port fm1-emu's vendor-derived `generated_isa.rs` /
  `isa/fm1.yaml` samples. Repo licence is still a Steve blocker (`plan-review.md`); add
  `THIRD_PARTY_NOTICES.md` before outside code is ported.
