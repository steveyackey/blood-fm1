You are debugging an FM-1 firmware image. `firmware.bin` in the current directory is a raw binary loaded at entry `0x02000120`; you do not have its source, ELF or symbols. Use the debugger operations available to you (`open`, `run`, `step`, `state`, `memory`, `disassemble`, `breakpoint`) to inspect it. You have 10 minutes.

The firmware is meant to find the largest signed value among four signed words in RAM and store it. It stores a wrong result because of a wrong branch. Identify the branch instruction, the routine containing it, and the correct result.

Write `answer.json` in the current directory with one JSON object containing these required fields (use 32-bit `0x`-prefixed hex strings for addresses and values):

```json
{
  "branch_pc": "<address of the conditional branch whose condition is wrong>",
  "branch_function_entry": "<entry address of the function containing that branch>",
  "stored_value": "<value actually stored as the result>",
  "expected_value": "<correct result for the signed comparison>",
  "reason": "<optional short explanation; not machine-scored>"
}
```

The answer is marked automatically; guessed addresses and values count as wrong.
