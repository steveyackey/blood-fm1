# Step 2b A/B test results

Run 2027-01-02 with model `opencode-go/deepseek-v4.1-flash` (DeepSeek V4.1
Flash 1214), opencode v2.7.0 CLI, the committed seeds/order, 10-minute limit
per session, isolated directories and `sandbox-exec` denying the repository
and answer key. Skills and adapter: `skills/cli/SKILL.md` (A),
`skills/mcp/SKILL.md` (B, tools `fm1_open` … `fm1_breakpoint`),
`opencode_agent.py`, `setup_arm.py`. Arm B used `codemode: false`.

## Pilot (4 runs, not counted)

Practice task `practice_wrong_offset`: **4/4 solved** (A 2/2, B 2/2), 18–39 s
and 11.7–19.8k tokens per run. The pilot validated both arms, sandboxing,
skill loading, MCP tool listing and usage parsing; no skill changes were made
after the pilot.

## Test (60 runs, 6 tasks × 2 arms × 5 repeats)

Raw data: `runs/test/`, `run_table.csv`, `runs/plan.json`. Full run outputs
and answer files are kept under `runs/test/<run_id>/`.

| Measure | A: CLI + skill | B: MCP tools |
| --- | ---: | ---: |
| Runs | 30 | 30 |
| **Solved** | **28** | **29** |
| Wrong (confident) | 2 | 1 |
| Missing / timeout | 0 | 0 |
| Total tokens (input+output, all runs) | 535,601 | 526,439 |
| Tokens per solved | 19,128.6 | 18,153.1 |
| Cached tokens (listed separately) | 3,915,520 | 5,338,368 |
| Tool calls | 326 | 450 |
| Tool error calls | 0 | 14 |
| Time per solved | 42.7 s | 44.1 s |

Per task (solved out of 5):

| Task | A | B |
| --- | ---: | ---: |
| crash_null | 3 | 4 |
| misaligned | 5 | 5 |
| overwrite | 5 | 5 |
| endless_loop | 5 | 5 |
| wrong_branch | 5 | 5 |
| no_bug | 5 | 5 |

All three failures were `crash_null` and all had the correct `fault_pc`,
`null_source_addr`, `null_source_function_entry` and `null_source_write_pc`;
they answered `deref_function_entry` as `0x02000170` (the leaf load helper)
instead of `0x020001e0` (the wrapper function that forwarded the pointer),
even though their `reason` text identified the wrapper. This is a borderline
ambiguity in the task wording; kept as-is because tuning test tasks after the
run is not allowed.

## Decision

Fixed rules from `agent-api.md` / `README.md`:

1. Rule 1: no arm solves ≥6 more runs (28 vs 29).
2. Rule 2: B uses 5.1% fewer tokens per solved task, less than the 20% needed.
3. Rule 3: tie → **A (CLI + skill) wins**.

**Chosen interface: A — `fm1` CLI plus skill.** The MCP front remains in the
tree for the step 3 repeat (which can overturn only under rule 1); the product
skill is committed at `.claude/skills/fm1/SKILL.md` from the winning A skill.

Note: arm B made 450 tool calls with 14 error calls vs A's 326/0; A's skill
also exposed extra commands naturally (snapshot etc.) though only the seven
were needed. Both arms are near-ceiling on these tasks; harder tasks would be
needed to measure smaller differences.
