You are debugging an FM-1 firmware image. `firmware.bin` in the current directory is a raw binary loaded at entry `0x02000120`; you do not have its source, ELF or symbols. Use the debugger operations available to you (`open`, `run`, `step`, `state`, `memory`, `disassemble`, `breakpoint`) to inspect it. You have 10 minutes.

The firmware computes a checksum into RAM and later clears a log. Final memory shows that the checksum location has been overwritten by unrelated code. Find the corrupting write, the routine it is in, and what was overwritten.

Write `answer.json` in the current directory with one JSON object containing these required fields (use 32-bit `0x`-prefixed hex strings for addresses and values):

```json
{
  "corrupted_addr": "<RAM address whose value was overwritten>",
  "expected_value": "<checksum value written by the checksum routine before it was overwritten>",
  "written_value": "<value written by the corrupting write>",
  "writer_function_entry": "<entry address of the routine containing the corrupting write>",
  "writer_call_pc": "<address of the call instruction in that routine that supplies the corrupting address and value>",
  "store_pc": "<address of the low-level store instruction that actually writes the word>",
  "reason": "<optional short explanation; not machine-scored>"
}
```

The answer is marked automatically; guessed addresses count as wrong.
