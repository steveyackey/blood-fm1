# Step 2b A/B test: task set, prompts, runner design and scoring

This directory holds the task set for the step 2b A/B test described in
[`docs/emulator/agent-api.md`](../agent-api.md#ab-test). The question is:

> With the same emulator underneath, do agents debug better through
> **A: CLI plus skill** (`fm1` commands + skill) or **B: MCP** (`fm1 mcp`
> tools + the same recipes with tool names)?

The test has six small, deterministic FM-1 firmware programs. Five have one
planted bug; the sixth has none. Every task has one known answer, verified
against the built raw binaries.

## Files in this directory

| Path | Purpose |
| --- | --- |
| `tasks.json` | Six test task specs: id, firmware source/entry, build command, prompt, limits, answer field names, answer key reference |
| `answers.json` | Author-only answer key with exact PCs/addresses/values, roles, and observed run/memory results |
| `prompts/<id>.md` | Agent-facing prompts, one per test task; no answers |
| `practice/` | One separate practice task: `task.json`, `prompt.md`, `answers.json` (not counted) |
| `build_tasks.sh` | Builds all seven firmware images into `build/ab/<id>/fw.bin`; `--verify` checks SHA-256 against the answer keys |
| `runner.py` | Runner skeleton. Without `--execute` it only prints the committed random order; it never starts sessions unless explicitly asked |
| `score.py` | Marks `answer.json` files and applies the fixed decision rules, including the zero-solved tie clause |
| `run_table.csv` | Header for the every-run table (populated by `runner.py` during paid runs) |
| `runs/` | Created by `runner.py` during paid runs: per-run `meta.json`, `answer.json`, agent log, plan |

The firmware sources live in
[`firmware/ab/`](../../../firmware/ab/):

- `crash_null.blood` — `firmware.ab.crash_null.entry`
- `misaligned.blood` — `firmware.ab.misaligned.entry`
- `overwrite.blood` — `firmware.ab.overwrite.entry`
- `endless_loop.blood` — `firmware.ab.endless_loop.entry`
- `wrong_branch.blood` — `firmware.ab.wrong_branch.entry`
- `no_bug.blood` — `firmware.ab.no_bug.entry`
- `practice_wrong_offset.blood` — `firmware.ab.practice_wrong_offset.entry`

All binaries are raw `fw.bin` images loaded at entry `0x02000120`. Agents are
**not** given the source, ELF, symbols, or answer key. The binaries are 288
to 492 bytes, so disassembling the whole program is practical.

## What stays the same and what differs between arms

Same for both arms: model, agent program, prompt text, emulator build and JSON
schema, ten-minute limit, the debugging recipes, the two practice runs, and the
random task order.

- **A (CLI plus skill):** `fm1` on `PATH`; the skill tells the agent to use the
  CLI commands (`fm1 open`, `fm1 run`, ...). No `fm1` server.
- **B (MCP):** `fm1 mcp` configured in `opencode.jsonc` with `codemode: false`
  (pilot both `false` and `true`, keep the better one for the paid runs). No
  `fm1` on `PATH`. The same recipes are supplied as a skill with tool names in
  place of commands.

Neither arm can see the repository, the planted-bug sources, or
`answers.json`. Each run gets a fresh directory and a fresh agent session.
The runner copies only `firmware.bin`, the prompt, the arm's skill/config and
an isolated `fm1` binary into a directory outside the repository. **Real
runs must additionally use a sandbox/container or an unprivileged account so
the repository and this directory are not readable**; working directory alone
is not isolation. `runner.py` refuses a `--work-root` inside the repository
and supports `--agent-home` for a fresh home directory.

## Task descriptions (agent-facing, no answers)

Exact prompt text is in `prompts/<id>.md` (or `practice/prompt.md`). Every
prompt starts with the same framing: `firmware.bin` is a raw binary at entry
`0x02000120`, no source/ELF/symbols, use `open`, `run`, `step`, `state`,
`memory`, `disassemble`, `breakpoint`, ten-minute limit, write `answer.json`
in the current directory; guessed addresses count as wrong. The task body of
each prompt is:

### 1. `crash_null` — crash from a null pointer

The firmware crashes while dereferencing a null pointer. Identify the function
that dereferenced the null pointer, the instruction that made the faulting
access, and where the null value came from. Required answer fields:

- `fault_pc`: address of the instruction that accessed address `0x00000000`
- `deref_function_entry`: entry address of the function that passed the null pointer to that access
- `null_source_addr`: RAM address holding the null pointer value
- `null_source_function_entry`: entry address of the routine that left or wrote the null value at that address
- `null_source_write_pc`: address of the call instruction in that routine that writes 0 to `null_source_addr`

### 2. `misaligned` — misaligned access reported late

The chip reports a misaligned 32-bit access about seven instructions after the
instruction that actually caused it. Find the real (culprit) access
instruction, the address that was misaligned, the late reported PC, and the
function that requested the misaligned access. Required answer fields:

- `culprit_pc`: address of the instruction that actually performed the misaligned 32-bit load
- `misaligned_addr`: the misaligned address that was accessed
- `reported_pc`: the late PC reported when the misaligned exception is delivered
- `requester_function_entry`: entry address of the function that computed and requested the misaligned address

### 3. `overwrite` — memory overwrite by unrelated code

The firmware computes a checksum into RAM and later clears a log. Final memory
shows that the checksum location has been overwritten by unrelated code. Find
the corrupting write, the routine it is in, and what was overwritten.
Required answer fields:

- `corrupted_addr`: RAM address whose value was overwritten
- `expected_value`: checksum value written by the checksum routine before it was overwritten
- `written_value`: value written by the corrupting write
- `writer_function_entry`: entry address of the routine containing the corrupting write
- `writer_call_pc`: address of the call instruction in that routine that supplies the corrupting address and value
- `store_pc`: address of the low-level store instruction that actually writes the word

### 4. `endless_loop` — endless loop

The firmware never finishes: it is stuck in an endless wait loop. Identify the
loop and the condition that never changes. Required answer fields:

- `loop_function_entry`: entry address of the function containing the wait loop
- `loop_branch_pc`: address of the conditional branch that repeats the wait loop
- `poll_addr`: RAM address of the polled status word
- `poll_mask`: bit mask the loop tests
- `poll_value`: value observed at `poll_addr`

### 5. `wrong_branch` — wrong result from a wrong branch

The firmware is meant to find the largest signed value among four signed words
in RAM and store it. It stores a wrong result because of a wrong branch.
Identify the branch instruction, the routine containing it, and the correct
result. Required answer fields:

- `branch_pc`: address of the conditional branch whose condition is wrong
- `branch_function_entry`: entry address of the function containing that branch
- `stored_value`: value actually stored as the result
- `expected_value`: correct result for the signed comparison

### 6. `no_bug` — no bug at all

The firmware is supposed to sum the four unsigned words it seeds at
`0x01C59000`..`0x01C5900C` into `0x01C59010`, set the status word at
`0x01C59014` to `1`, and then spin in an idle loop. Inspect it and decide
whether it is correct, and report the final state it reaches. Required answer
fields:

- `has_bug`: JSON boolean (`true` if the firmware has a bug)
- `result_value`: final value at `0x01C59010`
- `status_value`: final value at `0x01C59014`
- `terminal_pc`: address of the instruction where the CPU spins after finishing

### Practice task (not counted)

The practice task is separate and used only for the pilot and tuning prompts or
skill wording. It uses the same operations and answer format; its task,
prompt and answer key are in `practice/` (`practice_wrong_offset`). It has a
simple wrong-base-address bug; it is **not** one of the six test tasks and its
runs are excluded from the 30-per-arm statistics and decision.

## Operations needed

Only the seven step-2b operations from `agent-api.md` are required; none of the
tasks needs screen, audio, input, trace, explain or who_wrote.

| Operation | Needed for | Minimum behavior used by the tasks |
| --- | --- | --- |
| `open` | all | Load a raw binary at entry `0x02000120` with no symbols; session directory with state; no source/ELF required |
| `run` | all | Run with guest step limit and wall limit; stop on guest limit or fault; return `stopped`, `pc`, `cycle`, `state_hash`, `unknown_accesses`, `exceptions`. See emulator notes below |
| `step` | all, especially misaligned/overwrite | Step one or more instructions (forward; back optional) without changing machine state otherwise |
| `state` | all | Report current PC, registers, flags, call stack/return address (needed to map a shared helper's store/load back to its caller), cycle |
| `memory` | crash_null, overwrite, endless_loop, wrong_branch, no_bug, practice | Read RAM words at arbitrary addresses; write/search/compare optional |
| `disassemble` | all | Disassemble around addresses/whole small image into instruction text with PC, enough to see call targets, immediates, branches and signed/unsigned conditions |
| `breakpoint` | overwrite especially; useful for all | Set execute/read/write breakpoints; a write watch on the overwritten word must stop at the writer and expose PC/state/call stack (or enough to step back to the caller). Optional condition/hit count |

### Current emulator notes for step 2b

These were verified with the current `fm1 run --raw --entry 0x02000120
--steps N --json`:

- **`crash_null`:** the access to address 0 is outside RAM and XIP, so
  `RamBus` records it as an unknown access, returns 0, and the program
  continues to its final self-loop. `run --json` reports
  `unknown_accesses.count = 1` and `unknown_accesses.first` with the address
  and PC. The upcoming session `run --until fault` should stop on unknown
  accesses (and the current `run --until fault` parser accepts the option but
  does not yet stop on them). The task is still checkable from the reported
  unknown access, memory and disassembly.
- **`misaligned`:** the CPU queues `EXC_MISALIGNED_32` with the culprit PC and
  delivers it seven instructions later. `run --json` reports the exception
  with `name`, `culprit_pc`, `reported_pc` and `addr` and continues to the
  final self-loop. `run --until fault` should stop when the delayed exception
  is delivered (at the reported PC) while preserving both PCs in the result or
  state.
- **`endless_loop`:** always ends with `limit_guest` inside the polling loop.
  The exact PC at the limit depends on step count modulo the loop length; the
  loop branch, function entry and polled address are fixed.
- **`overwrite`:** needs memory read and write breakpoint/step visibility; the
  actual store instruction is the shared volatile-write helper, so the caller
  is identified from the call stack/return address and registers.
- **`wrong_branch` / `no_bug` / practice:** finish in a tight self-loop and
  reach `limit_guest` at a fixed terminal PC.

Exact observed stop PCs, memory values, exception payloads, binary hashes and
answers are in `answers.json` only.

## Expected answer format and schema

Each agent writes `answer.json` in its run directory: a single JSON object.
Required fields are listed per task in the prompt and in
`tasks.json[].required_answer_fields`. The scorer:

- compares hex fields numerically as unsigned 32-bit values (accepts
  `0x`-prefixed hex, case-insensitive, or decimal; normalizes modulo 2^32);
- requires JSON booleans for boolean fields;
- ignores extra keys (such as the optional `reason` string);
- marks a task solved only when **every** required field matches the answer
  key in `answers.json`.

A present answer with any wrong/missing required field is `wrong`; a missing
or invalid `answer.json` (or timeout) is `missing`. This lets the test report
"wrong answers given with confidence" separately from giving up.

## What is measured

For each of the 30 test runs per arm:

- solved (main result); wrong with confidence; missing/timeout
- input, output and total tokens; **cached tokens listed separately**; tokens
  include tool descriptions and the skill
- calls and calls that returned an error
- wall time; time per solved task

Token metric for rule 2: `total_tokens` summed over **all** 30 runs (including
failed/wrong/timeout runs) divided by the number solved; if zero tasks are
solved the value is undefined/infinite. Cached tokens are reported separately
and are not double-counted; total tokens are input + output reported by the
agent adapter.

## Scoring rules (fixed before the first paid run)

With 30 test runs per arm (6 tasks × 5 repeats), the scorer applies these in
order:

1. **Rule 1 — solved lead:** if one arm solves at least 6 more of its 30 runs
   than the other, that arm wins.
2. **Rule 2 — token efficiency:** otherwise, if one arm uses at least 20%
   fewer tokens per solved task than the other (`tokens_per_solved <= 0.80 ×`
   the other arm), that arm wins. Zero-solved clauses:
   - if exactly one arm solves 0 tasks, its tokens per solved task is
     undefined/infinite, so the arm with at least one solved task wins under
     rule 2 (this applies only when rule 1 did not already fire);
   - if both arms solve 0 tasks, rule 2 is undefined and the test goes to
     rule 3.
3. **Rule 3 — tie:** otherwise it is a tie, and **A wins** (less to maintain,
   works in any agent with a shell). This includes the both-arms-zero-solved
   case.

The rules and seeds (`ORDER_SEED = 20270101`, `PILOT_SEED = 20270102`) are
committed in `score.py` and `runner.py` before any paid run. A smaller lead in
tasks solved does not count under rule 1; if nearly every run succeeds in both
arms, the tasks are too easy and need harder ones before rerunning.

## Run protocol

- **Pilot:** 1 practice task × 2 arms × 2 repeats = 4 runs. Not counted. Use it
  to catch a broken setup, estimate cost, and choose `codemode: false` or
  `true` for B. Commit the choice before the test.
- **Test:** 6 tasks × 2 arms × 5 repeats = 60 runs, fresh agent session and
  fresh directory per run, random order from the committed seed.
- **Limits:** 10 minutes wall time per run (`--timeout 600`), guest step limit
  per run `max_steps_per_run = 100000`, session total guest steps cap
  `2_000_000`; per-command wall cap 120 s. These are recorded in `tasks.json`.
- **Fixed:** model, agent program/harness, prompt text, emulator binary,
  JSON schema, recipes/skill content (except CLI vs MCP naming), and the
  practice/task order seed.
- **Isolation:** no repository, source, ELF symbols or answers visible; arm A
  has `fm1` on PATH and no MCP server; arm B has MCP server and no `fm1` on
  PATH. Each run starts with a fresh session directory (`.fm1/<name>/`).
- **Failures:** an agent timeout/crash or missing `answer.json` is recorded as
  `missing` (unsolved); an infrastructure failure before the agent starts may
  be rerun and logged. Do not drop failed paid runs from the denominator.
- **Output:** `runner.py` writes one `meta.json`, copied `answer.json` and
  `agent.log` per run under `runs/<phase>/<run_id>/`, and a row in
  `run_table.csv` with all measures. Commit the task files, scripts, plan,
  run table and run results under `docs/emulator/ab-test/` after the run.

## How to build, run and score

Build all firmware and verify their hashes against the answer keys (from the
workspace root):

```sh
docs/emulator/ab-test/build_tasks.sh --verify
```

During setup (no paid sessions; prints the committed plan only):

```sh
docs/emulator/ab-test/runner.py --phase pilot
docs/emulator/ab-test/runner.py --phase test
```

After Steve's go-ahead on budget, the actual runner command is a template. The
agent/sandbox adapter supplies the command and arm setup hook (for example
installing the skill and, for B, `opencode.jsonc` with `fm1 mcp`):

```sh
# PILOT (4 runs, not counted)
docs/emulator/ab-test/runner.py --execute --phase pilot \
  --agent-cmd '<agent argv with {prompt_file} {work_dir} {run_home} {model} {agent}>' \
  --arm-setup-hook '<optional per-arm setup command>' \
  --fm1-bin result/bin/fm1 --skill-a <CLI skill> --skill-b <MCP skill> \
  --agent-home <fresh sandbox home> --model <model> --agent <agent> --timeout 600

# TEST (60 runs, 30 per arm)
docs/emulator/ab-test/runner.py --execute --phase test \
  --agent-cmd '<same agent argv template>' \
  --arm-setup-hook '<same setup hook>' \
  --fm1-bin result/bin/fm1 --skill-a <CLI skill> --skill-b <MCP skill> \
  --agent-home <fresh sandbox home> --model <model> --agent <agent> --timeout 600 \
  --runs-dir docs/emulator/ab-test/runs
```

Score after the test:

```sh
python3 docs/emulator/ab-test/score.py \
  --answers docs/emulator/ab-test/answers.json \
  --runs-dir docs/emulator/ab-test/runs
# or, from a populated run table:
python3 docs/emulator/ab-test/score.py \
  --answers docs/emulator/ab-test/answers.json \
  --table docs/emulator/ab-test/run_table.csv
# mark one answer:
python3 docs/emulator/ab-test/score.py \
  --answers docs/emulator/ab-test/answers.json \
  --answer path/to/answer.json --task crash_null
```

`score.py` prints the five measures per arm, warnings if either arm has fewer
than 30 test rows, and the decision under rules 1-3. It does not run any agent
or spend any tokens. The paid sessions have **not** been run in this setup
task.
