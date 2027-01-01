You are debugging an FM-1 firmware image. `firmware.bin` in the current directory is a raw binary loaded at entry `0x02000120`; you do not have its source, ELF or symbols. Use the debugger operations available to you (`open`, `run`, `step`, `state`, `memory`, `disassemble`, `breakpoint`) to inspect it. You have 10 minutes.

The firmware is supposed to sum the four unsigned words it seeds at `0x01C59000`..`0x01C5900C` into `0x01C59010`, set the status word at `0x01C59014` to `1`, and then spin in an idle loop. Inspect it and decide whether it is correct, and report the final state it reaches.

Write `answer.json` in the current directory with one JSON object containing these required fields (use 32-bit `0x`-prefixed hex strings for values and addresses, and a JSON boolean for `has_bug`):

```json
{
  "has_bug": "<JSON boolean: true if the firmware has a bug, false if it is correct>",
  "result_value": "<final value at 0x01C59010>",
  "status_value": "<final value at 0x01C59014>",
  "terminal_pc": "<address of the instruction where the CPU spins after finishing>",
  "reason": "<optional short explanation; not machine-scored>"
}
```

Replace the `has_bug` placeholder with a bare JSON boolean (`true` or `false`, no quotes).

The answer is marked automatically; guessed values count as wrong.
