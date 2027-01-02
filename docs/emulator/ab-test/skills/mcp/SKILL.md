---
name: fm1
description: Debug FM-1 firmware with the fm1 MCP tools. Use when given an FM-1 firmware binary or package and asked to find why it crashes, loops, corrupts memory, or misbehaves. Open a session, run/step it, and inspect state, memory, disassembly and breakpoints through the MCP tools.
---

# Debugging FM-1 firmware with the `fm1` tools

The `fm1` MCP server exposes seven tools: `fm1_open`, `fm1_run`, `fm1_step`, `fm1_state`,
`fm1_memory`, `fm1_disassemble`, `fm1_breakpoint`. Every call takes a `session` string
(use `"s1"` consistently). Results are JSON text; errors explain the fix.
There is no `fm1` command on PATH in this environment — use the tools.

## Open and run

- `fm1_open`: `{"session":"s1","firmware":"firmware.bin","raw":true,"entry":"0x02000120"}`
  (`firmware` or `file`; `raw` for a flat binary; `entry` defaults to
  `0x02000000`, use `0x02000120`; `.fwsc`/`.elf` need no `raw`).
- `fm1_run`: `{"session":"s1","until":"fault","max_steps":100000}` or
  `{"session":"s1","max_steps":100000}`. `until` is `ms`, `pc=0xHEX`, `fault`,
  `write=0xHEX` or `fm1_breakpoint`; limits are `ms`/`max_ms` or `steps`/
  `max_steps` (240 MHz compat: 1 instruction = 1 cycle). Breakpoints always
  stop a run.
- Key result fields: `stopped` (`limit_guest`, `fault`, `unknown_instruction`,
  `fm1_breakpoint`, `condition`, `unimplemented`), `pc`, `cycle`, `state_hash`,
  `steps`, `unknown_accesses` (`count`, `first`), `exceptions` (`name`,
  `reason`, `culprit_pc`, `reported_pc`, `addr`), `errors`, and for a
  breakpoint hit `fm1_breakpoint` (`id`, `addr`, `kind`, `hits`, `reason`,
  `pc`).

## Inspect

- `fm1_state`: `{"session":"s1"}` — registers `r0`..`r15`, `pc`, `sp`/`ssp`/`usp`,
  `rets` (return address register), flags `n/z/c/v`, `icfg`, `ie`, `user`,
  `cycle`, breakpoints, pending exceptions and `next_disasm`. On a 32-bit
  call target, `rets` plus the caller instruction usually identifies the call
  site and caller function.
- `fm1_disassemble`: `{"session":"s1","at":"0x02000120","count":40}` (count up to
  96; default at pc) — disassemble the whole small binary to see functions
  (`call` targets, prologues/epilogues `rts`) and branch conditions.
- `fm1_memory`: `{"session":"s1","addr":"0x01c00000","len":64}` reads bytes;
  `{"session":"s1","search":"deadbeef"}` searches RAM+XIP; writes use
  `write` + `bytes` or `value` + `width` 1|2|4. Addresses outside RAM
  (`0x01c00000`..`0x01c80000`) and XIP (`0x02000000`..`0x02100000`) are
  unknown/fault accesses. Reads/searches never change `state_hash`.
- `fm1_state`, `fm1_disassemble`, `fm1_memory` reads and `fm1_breakpoint` list do not mutate
  the machine.

## Step and breakpoints

- `fm1_step`: `{"session":"s1","count":1}` executes instruction units (a parallel
  `.p` pair, `if` block or `rep` body is one unit); `{"session":"s1","over":true}`
  runs through a call/branch to the next same-pc; `{"session":"s1","out":true}`
  runs until `rets`.
- `fm1_breakpoint`: `{"session":"s1","add":"write:0x01c40000"}` (string or array;
  kinds `exec:HEX`, `write:HEX`, `read:HEX`), `{"session":"s1","list":true}`,
  `{"session":"s1","remove":"0x01c40000"}`, `{"session":"s1","clear":true}`.
  Write/read breakpoints stop after the access.
- Then `fm1_run` with `{"session":"s1","until":"breakpoint","max_steps":100000}`;
  a hit stops with `stopped:"breakpoint"` and reports the breakpoint.

## Recipes

- **Crash / bad access:** `fm1_run` with `until:"fault"` or `max_steps`; read
  `unknown_accesses.first` (`write/read ADDR = VALUE at PC`) and
  `errors`/`exceptions`. Disassemble around the faulting PC and callers to
  find which function made the access. If a delayed exception (misaligned)
  lists `culprit_pc` and `reported_pc`, the real instruction is `culprit_pc`;
  `reported_pc` is where the chip delivered it, about seven instructions
  later. Disassemble around both and check `fm1_state` registers/`rets`.
- **Memory overwrite:** run to completion/limit, read the corrupted address
  with `fm1_memory`. Re-open a fresh session or use a new session name, add
  `fm1_breakpoint` `{"add":"write:0xADDR"}`, then `fm1_run` with `until:"breakpoint"`.
  At the hit, `pc` is the store instruction (often a small helper); inspect
  `fm1_state` (`rets`, registers) and disassemble around `rets` to find the caller
  and call instruction that computed the address/value.
- **Endless loop:** `fm1_run` with `max_steps` stops with `limit_guest` at some
  PC. Disassemble around that PC and the function entry before it. Step
  through the loop and inspect `fm1_state` to see which register/flags/memory
  words stay unchanged and which conditional branch keeps taking the same
  direction. Read the polled address with `fm1_memory` to confirm its mask/value.
- **Wrong branch / wrong result:** read result/inputs with `fm1_memory`;
  disassemble the routine and compare signed vs unsigned branch opcodes and
  condition flags. Step to the branch and use `fm1_state` (`flags`, registers) to
  see which way it goes.
- **No bug:** confirm the routine completes, check result/status memory
  words, and report whether any fault/exception occurred (`fm1_run` fields
  `errors`, `exceptions`, `unknown_accesses`, `stopped`).

Always answer from evidence: disassemble, registers, memory and breakpoint
results. Guessed addresses count as wrong.
