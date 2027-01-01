You are debugging an FM-1 firmware image. `firmware.bin` in the current directory is a raw binary loaded at entry `0x02000120`; you do not have its source, ELF or symbols. Use the debugger operations available to you (`open`, `run`, `step`, `state`, `memory`, `disassemble`, `breakpoint`) to inspect it. You have 10 minutes.

This practice firmware is supposed to sum the four unsigned words at `0x01C5A000`..`0x01C5A00C` and store the total at `0x01C5A020`, but its result is wrong. Find the instruction that uses the wrong base address and report the actual and correct values.

Write `answer.json` in the current directory with one JSON object containing these required fields (use 32-bit `0x`-prefixed hex strings for addresses and values):

```json
{
  "bug_function_entry": "<entry address of the function containing the incorrect address>",
  "bad_instruction_pc": "<address of the instruction that loads the wrong base address constant>",
  "wrong_base": "<the base address actually used>",
  "expected_base": "<the correct base address>",
  "actual_value": "<value actually stored at 0x01C5A020>",
  "expected_value": "<correct sum>",
  "reason": "<optional short explanation; not machine-scored>"
}
```

The answer is marked automatically; guessed addresses and values count as wrong.
