You are debugging an FM-1 firmware image. `firmware.bin` in the current directory is a raw binary loaded at entry `0x02000120`; you do not have its source, ELF or symbols. Use the debugger operations available to you (`open`, `run`, `step`, `state`, `memory`, `disassemble`, `breakpoint`) to inspect it. You have 10 minutes.

The firmware crashes while dereferencing a null pointer. Identify the function that dereferenced the null pointer, the instruction that made the faulting access, and where the null value came from.

Write `answer.json` in the current directory with one JSON object containing these required fields (use 32-bit `0x`-prefixed hex strings for addresses):

```json
{
  "fault_pc": "<address of the instruction that accessed address 0x00000000>",
  "deref_function_entry": "<entry address of the function that passed the null pointer to that access>",
  "null_source_addr": "<RAM address holding the null pointer value>",
  "null_source_function_entry": "<entry address of the routine that left or wrote the null value at that address>",
  "null_source_write_pc": "<address of the call instruction in that routine that writes 0 to null_source_addr>",
  "reason": "<optional short explanation; not machine-scored>"
}
```

The answer is marked automatically; guessed addresses count as wrong.
