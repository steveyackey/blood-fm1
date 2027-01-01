You are debugging an FM-1 firmware image. `firmware.bin` in the current directory is a raw binary loaded at entry `0x02000120`; you do not have its source, ELF or symbols. Use the debugger operations available to you (`open`, `run`, `step`, `state`, `memory`, `disassemble`, `breakpoint`) to inspect it. You have 10 minutes.

The chip reports a misaligned 32-bit access about seven instructions after the instruction that actually caused it. Find the real (culprit) access instruction, the address that was misaligned, the late reported PC, and the function that requested the misaligned access.

Write `answer.json` in the current directory with one JSON object containing these required fields (use 32-bit `0x`-prefixed hex strings for addresses):

```json
{
  "culprit_pc": "<address of the instruction that actually performed the misaligned 32-bit load>",
  "misaligned_addr": "<the misaligned address that was accessed>",
  "reported_pc": "<the late PC reported when the misaligned exception is delivered>",
  "requester_function_entry": "<entry address of the function that computed and requested the misaligned address>",
  "reason": "<optional short explanation; not machine-scored>"
}
```

The answer is marked automatically; guessed addresses count as wrong.
