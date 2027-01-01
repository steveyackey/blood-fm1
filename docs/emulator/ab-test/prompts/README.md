Prompts for the six counted tasks are `crash_null.md`, `misaligned.md`,
`overwrite.md`, `endless_loop.md`, `wrong_branch.md` and `no_bug.md`.
The practice task prompt is `../practice/prompt.md`.

The prompt text is identical for arms A (CLI plus skill) and B (MCP), as
required by `docs/emulator/agent-api.md`: only the tool/skill wiring differs.
Prompts contain no expected PCs, addresses, values or bug answers; answers are
only in `../answers.json` and `../practice/answers.json`.
