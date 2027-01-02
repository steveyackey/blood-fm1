---
name: fm1
description: Debug FM-1 firmware with the fm1 emulator CLI. Use when given an FM-1 firmware binary or package and asked to find why it crashes, loops, corrupts memory, or misbehaves. Opens a session, runs/steps it, and inspects state, memory, disassembly and breakpoints.
---

# Debugging FM-1 firmware with `fm1`

`fm1` is a deterministic FM-1 (pi32v2 CPU) emulator. Work on a session under
`.fm1/<name>/` in the current directory. Every command accepts `--json` and
prints one JSON object. Use `--session s1` consistently.

Exit codes: `0` reached the goal/limit normally, `1` firmware failed or hit a
fault, `2` bad usage, `3` emulator gap (unimplemented instruction/feature).

## Open and run

```sh
fm1 open firmware.bin --raw --entry 0x02000120 --session s1 --json
fm1 run --session s1 --until fault --max-steps 100000 --json
fm1 run --session s1 --max-steps 100000 --json
```

`open` options: `--raw` for a flat binary, `--entry HEX` (raw default
`0x02000000`; use `0x02000120`), `--profile compat-240`. `.fwsc` and `.elf`
files need no `--raw`. `--session` chooses the session name.

`run` options: `--until COND` where COND is `ms`, `pc=0xHEX`, `fault`,
`write=0xHEX` or `breakpoint`; limits `--steps N`/`--max-steps N` or
`--ms N`/`--max-ms N` (240 MHz compat: 1 instruction = 1 cycle). Breakpoints
always stop a run. Key result fields: `stopped` (`limit_guest`, `fault`,
`unknown_instruction`, `breakpoint`, `condition`, `unimplemented`),
`pc`, `cycle`, `state_hash`, `steps`, `unknown_accesses` (`count`, `first`),
`exceptions` (`name`, `reason`, `culprit_pc`, `reported_pc`, `addr`),
`errors`, and for a breakpoint hit `breakpoint` (`id`, `addr`, `kind`,
`hits`, `reason`, `pc`).

## Inspect

```sh
fm1 state --session s1 --json
fm1 disassemble --session s1 --at 0x02000120 --count 40 --json
fm1 disassemble --session s1 --count 12 --json
fm1 memory --session s1 --addr 0x01c00000 --len 64 --json
fm1 memory --session s1 --search deadbeef --json
```

- `state` returns register values (`r0`..`r15`), `pc`, `sp`/`ssp`/`usp`,
  `rets` (return address register), `flags` plus `n/z/c/v`, `icfg`, `ie`,
  `user`, `insn_count`/`cycle`, breakpoints, pending exceptions and
  `next_disasm`. On a 32-bit call target, `rets` plus the caller instruction
  usually identifies the call site and caller function.
- `disassemble` needs only an address and count; disassemble the whole small
  binary to see functions (`call` targets, prologues/epilogues `rts`) and
  branch conditions. `--count` accepts up to 96.
- `memory` reads bytes; `--addr` accepts hex with `0x` (or decimal). Reading
  and searching never change `state_hash`. Addresses outside RAM
  (`0x01c00000`..`0x01c80000`) and XIP (`0x02000000`..0x02100000`) are
  unknown/fault accesses.
- `state`, `disassemble`, `memory` reads, and `breakpoint --list` do not
  mutate the machine.

## Step and breakpoints

```sh
fm1 step --session s1 --count 1 --json
fm1 step --session s1 --count 20 --json
fm1 step --session s1 --over --json
fm1 step --session s1 --back --count 10 --json
fm1 breakpoint --session s1 --add exec:0x02000120 --json
fm1 breakpoint --session s1 --add write:0x01c40000 --json
fm1 breakpoint --session s1 --add read:0x01c40000 --json
fm1 breakpoint --session s1 --list --json
fm1 run --session s1 --until breakpoint --max-steps 100000 --json
```

`step --count N` executes instruction units (a parallel `.p` pair, `if` block
or `rep` body is one unit); `--over` runs through a call/branch to the next
same-pc, `--out` runs until `rets`. `--back` rewinds using the saved rewind
ring. `breakpoint --add` takes `exec:HEX`, `write:HEX` or `read:HEX`;
write/read breakpoints stop after the access (so the drop occurs after the
write). A hit stops with `stopped:"breakpoint"` and reports the breakpoint.

## Recipes

- **Crash / bad access:** `run --until fault` or `run --max-steps N`; read
  `unknown_accesses.first` (`write/read ADDR = VALUE at PC`) and
  `errors`/`exceptions`. Disassemble around the faulting PC and around callers
  to find which function made the access. If a delayed exception (misaligned)
  lists `culprit_pc` and `reported_pc`, the real instruction is `culprit_pc`;
  `reported_pc` is where the chip delivered it, about seven instructions later.
  Disassemble around both and check registers/`rets` from `state`.
- **Memory overwrite:** run to completion/limit, read the corrupted address
  with `memory`. Open a fresh view with `snapshot --save before` or re-open,
  set `breakpoint --add write:0xADDR`, then `run --until breakpoint`. At the
  hit, `pc` is the store instruction (often a small helper); inspect
  `state` (`rets` and registers) and disassemble around `rets` to find the
  caller and call instruction that computed the address/value. Repeat from an
  earlier point (step/back or re-open) if you need to see the value before or
  after the write.
- **Endless loop:** `run --max-steps N` stops with `limit_guest` at some PC.
  Disassemble around that PC (and the function entry before it). Single-step
  through the loop with `state` to see which register/flags/memory words stay
  unchanged and which conditional branch keeps taking the same direction.
  Read the polled address with `memory` to confirm its mask/value.
- **Wrong branch / wrong result:** read the result/inputs with `memory`;
  disassemble the routine and compare signed vs unsigned branch opcodes and
  condition flags. Step to the branch and use `state` (`flags`, registers) to
  see which way it goes.
- **No bug:** confirm the expected routine completes, check result/status
  memory words, and report whether any fault/exception occurred (`run
  --json` fields `errors`, `exceptions`, `unknown_accesses`, `stopped`).
- **Before changing anything:** `memory` writes, breakpoints and stepping log
  to the session; if you need the original state, `open` a fresh session name
  or `snapshot --save NAME` / `snapshot --restore NAME`.

Always answer from evidence: disassemble, registers, memory and breakpoint
results. Guessed addresses count as wrong.
