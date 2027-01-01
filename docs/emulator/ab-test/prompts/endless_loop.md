You are debugging an FM-1 firmware image. `firmware.bin` in the current directory is a raw binary loaded at entry `0x02000120`; you do not have its source, ELF or symbols. Use the debugger operations available to you (`open`, `run`, `step`, `state`, `memory`, `disassemble`, `breakpoint`) to inspect it. You have 10 minutes.

The firmware never finishes: it is stuck in an endless wait loop. Identify the loop and the condition that never changes.

Write `answer.json` in the current directory with one JSON object containing these required fields (use 32-bit `0x`-prefixed hex strings for addresses and values):

```json
{
  "loop_function_entry": "<entry address of the function containing the wait loop>",
  "loop_branch_pc": "<address of the conditional branch that repeats the wait loop>",
  "poll_addr": "<RAM address of the polled status word>",
  "poll_mask": "<bit mask the loop tests>",
  "poll_value": "<value observed at poll_addr>",
  "reason": "<optional short explanation; not machine-scored>"
}
```

The answer is marked automatically; guessed addresses count as wrong.
