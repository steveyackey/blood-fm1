# Agent API

How an agent drives the emulator. There are two candidates, and an [early A/B test](#ab-test) picks one:

- **A: CLI plus skill.** The `fm1` command, and a skill in this repo that teaches an agent to use it.
- **B: MCP.** `fm1 mcp`, which offers the same operations as tools.

Both are thin layers over the same debug core and the same [sessions](#sessions), and return the same JSON. `fm1 run`
and `fm1 check` exist whichever wins, because scripts and CI need them.

This is a design. Names may change while building, but keep the rules.

## Rules

1. **No call can hang.** Every run has a limit in guest time and in wall time. Reaching one is a normal stop.
   A `limit_wall` stop is the one result not guaranteed to repeat, so determinism checks compare only equal
   guest-time stop causes.
2. **Every run says why it stopped,** where, and what to look at next.
3. **Results are small.** Lists are capped, and say how many items were left out and how to get them. Long output goes
   to a file, with its path in the result.
4. **Every result has `state_hash` and `cycle`.** Two equal hashes mean nothing changed.
5. **Errors teach.** "Unknown key `C9`. Keys run from F3 to G5" beats "invalid argument".
6. **Looking never changes the machine.** Reading a device register through the debugger must not trigger its side
   effects, such as clearing a flag.
7. **Addresses are hex strings,** with a symbol when one is known: `0x02001a40 <audio_isr+0x12>`.
8. **Firmware text is data.** Strings from a firmware are returned in marked fields, never mixed into instructions.

## Sessions

Each `fm1` command is a new process, so the machine has to live somewhere between commands. **Keep it in files, with no
background process.** A session is a directory, `.fm1/<name>/` (add `.fm1/` to `.gitignore`):

| File | Holds |
| --- | --- |
| `session.json` | Firmware and its hash, profile, options, breakpoints, emulator version |
| `state.bin` | The whole `Machine` value, with a format version |
| `log` | Every input and edit, with its cycle |
| `snapshots/` | Named snapshots and the rewind ring |
| `out/` | Screens, audio, traces |

Every command takes the lock, loads the state, does its work, writes the state atomically, and lets go. The MCP server
does the same, so either front can pick up a session the other left.

Why files and not a background process: nothing to start, leak or kill, a crash loses at most one command, agents can
work in parallel on separate sessions, and a session can be copied into a bug report. It works because the machine is
plain data and deterministic.

The cost is small. A Blood test program that locked, loaded, hashed, changed and atomically saved a 1.6 MB state took
3 ms per run, process start included, on cloud x86-64 Linux. Forty-one at once lost no update. Not included: filling the
predecode cache again after each load, and writing the rewind ring. Measure both in step 2. If commands become slow, a
background process can hold the same session later without changing the commands.

- `--session` picks a session. With exactly one session it may be left out. With several, the error lists them.
- A state from another emulator version is refused, with the `fm1 replay` command that rebuilds it from the log.
- Live play needs one long process. It takes the lock for as long as it runs, and others are told so.

## Command line

```sh
fm1 run felucca --ms 3000 --keys "2000:C4,2500:C4^" --out run/ --json
fm1 run build/app.elf --until fault --json
fm1 check --all --shard 1/8 --json        # catalogue
fm1 disasm app.fwsc --at 0x02000120 --count 40
fm1 compare felucca --with trace.txt      # first difference from a reference trace
fm1 replay run/session.json               # exact repeat of an earlier run

fm1 open felucca --session s1             # then, one command per operation below:
fm1 input C4 --session s1
fm1 run --session s1 --until sound --max-ms 500 --json
fm1 screen --session s1                   # prints the PNG's path
```

A firmware is a catalogue id, `.fwsc`, `.bin` or `.elf`. With `--out`, a run writes `result.json`, `screen.png`,
`audio.wav` and `session.json`. Exit codes: 0 reached its goal, 1 the firmware failed, 2 bad usage, 3 emulator gap.
Code 3 matters: it separates "your firmware is broken" from "we have not built that yet".

Use fm1-emu's input script format and control names, so its scripts work unchanged:

| Form | Meaning |
| --- | --- |
| `2000:C4` / `2500:C4^` | Press / release at that millisecond |
| `2000:C4@90` | Press with velocity |
| `600:e6:-12` | Turn encoder 6 by 12 clicks left |
| `2000:m903c64` | Bytes into the MIDI jack |
| `500:pot:800` | Master pot, 0 to 1023 |

Controls 0 to 13 are OCT-, OCT+, FX, SEL, ENV, LFO, EDIT, GLO, HOME, SAVE, ARP, SEQ, PLAY, REC. Controls 14 to 40 are
the keys F3 to G5. Encoders 0 to 6 are SELECT, ALGORITHM, KNOB1 to KNOB4, PRESETS.

## Operations

Each is an `fm1` command in A and a tool in B, with the same name (`who-wrote` on the command line), options and JSON.
Keep the list short: a few operations with clear options are easier to choose from than many.

| Operation | Does |
| --- | --- |
| `open` | Load a firmware. Options: profile, MHz, flash chip, saved flash, ELF for symbols. Returns `session` |
| `run` | Run until a condition (below) |
| `step` | One or more instructions, over, out. `back: true` goes backwards |
| `input` | Press, release, turn, MIDI, pot. Now, or at a later time |
| `screen` | PNG, plus file path and hash. Options: crop, scale, only if changed since a hash |
| `audio` | Peak, level, main pitch, silence, dropouts for a time range. WAV path on request |
| `state` | Registers, flags, call stack, interrupts, both cores. `device: "timer5"` gives a device's registers by name |
| `memory` | Read, write, search, or compare with a snapshot |
| `disassemble` | Around an address, with symbols and source lines |
| `breakpoint` | Set, list, remove: execute, read, write, device register, interrupt. Optional condition and hit count |
| `trace` | Record instructions, interrupts or device accesses in a range. Returns a summary and a file |
| `snapshot` | Save, restore, list, delete, compare two |
| `who_wrote` | The last instruction that changed an address, found by replaying |
| `explain` | Why the machine stopped, in plain words with evidence |
| `close` | End the session and save its log |

Screens differ between the two. The CLI prints a path, and the agent opens the PNG with its own file tool. OpenCode's
[read tool](https://opencode.ai/docs/tools/) passes PNG files to the model. MCP returns the image in the result.

For B only: the current MCP protocol (2026-07-28) has no connection state, so every call names its `session`. Read-only
tools carry the MCP read-only hint, so clients can allow them without asking.

### `run`

Input: `until` (any of `ms`, `pc`, `write`, `screen_change`, `screen_stable`, `sound`, `silence`, `dropout`,
`interrupt`, `fault`), `max_ms`, and optional `input`. Breakpoints always apply.

```json
{
  "stopped": "fault",
  "summary": "Core 0 read 0x00000004, which is unmapped, in voice_start+0x1a.",
  "core": 0,
  "pc": "0x02004c1e <voice_start+0x1a>",
  "source": "voice.c:88",
  "cycle": 734003200,
  "ms": 3058.3,
  "state_hash": "9f2c41d07be3a516",
  "profile": "compat-240",
  "screen": { "changed": true, "hash": "51aa09c2" },
  "audio": { "peak": 0.31, "dropouts": 0 },
  "unknown_accesses": { "count": 2, "first": "write 0x00013b10 = 0x1 at 0x02001f00" },
  "next": ["explain", "who_wrote address=0x01c0a3f0"]
}
```

`stopped` is one of: `condition`, `breakpoint`, `fault`, `watchdog_reset`, `limit_guest`, `limit_wall`,
`unknown_instruction`, `both_cores_idle`.

### Faults worth explaining

The chip and firmware fail in known ways, so name them rather than giving a raw cause code:

- Access to unmapped memory, or a write to the flash window
- Misaligned 16-bit or 32-bit access. The chip reports it about 7 instructions late, so show the real culprit too
- Code running outside the allowed range, a common mistake with code in RAM
- Stack past its guard
- Divide by zero, where the trap is on
- An audio half not refilled in time, with what ran instead
- Watchdog reset, with the loop it was stuck in

## Rewind

Keep a ring of snapshots, one every 10 guest milliseconds, and the input log. To go back, restore the nearest earlier
snapshot and run forward. RAM is 512 KiB, so 200 snapshots cost about 100 MB and cover two seconds. Store flash only
when it changed. Thin out older snapshots to reach further back.

`who_wrote` replays from a snapshot with a write watch on the address. If it finds nothing, try an earlier one.
When the write predates retained history, say so and give the horizon in cycles; do not report "never written".
Changing memory or registers by hand starts a new branch of history. Put the edit in the log so replay still works.

## The skill

One file, `.claude/skills/fm1/SKILL.md`, with longer recipes beside it. OpenCode [reads that
folder](https://opencode.ai/docs/skills/) as well as its own, so one copy serves it and Claude Code. Point to it from
`AGENTS.md` for agents that read neither.

- **Description:** says when to use it, since that is all an agent sees before loading it.
- **Body, under 150 lines:** the open, run, look, explain loop, the ten commands used most, the exit codes, and what to
  do on code 3. For the rest, `fm1 help <command>`, so the skill cannot drift from the program.
- **Recipes:** crash, no sound, dropout, blank screen, stuck at boot, memory overwrite.
- **A test** runs every command the skill shows. A renamed option then fails the build.

Write it with the commands, not before. A skill for commands that do not exist misleads the agent building them.
Gearboy, a Game Boy emulator, has a
[good example](https://github.com/drhelius/Gearboy/blob/master/skills/gearboy-debugging/SKILL.md) of debugging recipes.

## A/B test

**Question:** with the same emulator underneath, do agents debug better through A or B?

**When:** step 2b, as soon as the CPU runs small programs. Only seven operations are needed by then: `open`, `run`,
`step`, `state`, `memory`, `disassemble`, `breakpoint`. Little is built on either front yet, so dropping one is cheap.
Screen and audio do not exist at that point, so step 3 repeats a smaller version with them.

**What stays the same:** model, agent program, prompt, emulator build, JSON, time limit, and the debugging recipes. B gets
the same recipes as a skill, with tool names in place of commands. Otherwise the test would measure the recipes.
Both arms have a shell and file access. B has no `fm1` on its path, and A has no `fm1` server. Neither can see the
planted bug's source or the answers.

**Tasks:** six small programs, each with one known answer. Five have a planted bug.

| Task | The agent must name |
| --- | --- |
| Crash from a null pointer | The function, and where the null came from |
| Misaligned access, reported late by the chip | The real instruction, not the reported one |
| Memory overwrite by unrelated code | The instruction that wrote it |
| Endless loop | The loop, and the condition that never changes |
| Wrong result from a wrong branch | The branch |
| No bug at all | That it works. This catches invented answers |

Answers go in a small JSON file, and a script marks them. Write the tasks and answers before tuning the skill or tool
descriptions, and tune on two separate practice tasks only.

**Runs:** 6 tasks × 2 arms × 5 repeats = 60, each in a fresh agent session and a fresh directory, in random order, with
a 10-minute limit. Start with a pilot of 1 practice task × 2 arms × 2 repeats to catch a broken setup and estimate the
cost. Use the model and agent that will do the real work.

| Measure | Why |
| --- | --- |
| Tasks solved | The main result |
| Wrong answers given with confidence | Worse than giving up |
| Tokens per solved task, with failed runs counted in | Cost. Include tool descriptions and the skill. List cached tokens separately |
| Calls, and calls that returned an error | How easy it is to use correctly |
| Time per solved task | Waiting |

**Deciding,** fixed before the first run:

1. If one arm solves at least 6 more of its 30 runs, it wins.
2. Otherwise, if one arm uses at least 20% fewer tokens per solved task, it wins.
3. Otherwise it is a tie, and A wins: there is less to maintain, it works in any agent with a shell, and it is the one
   Steve leans towards.

Thirty runs per arm only show large differences, so a smaller lead in tasks solved does not count under rule 1. If nearly
every run succeeds in both arms, the tasks are too easy, so make them harder and run again.

Commit the tasks, the scripts and a table of every run under `docs/emulator/ab-test/`. Read a few failed runs from each
arm to learn what to fix in the winner. Then finish the winner, and delete the other front. The step 3 repeat can
overturn the choice only under rule 1, so keep the loser on a branch until then.

### opencode setup for B

OpenCode V2 takes MCP servers from `opencode.jsonc`. Build the binary first so no run pays for compiling:

```jsonc
{
  "$schema": "https://opencode.ai/config.json",
  "mcp": {
    "servers": {
      "fm1": {
        "type": "local",
        "command": ["./result/bin/fm1", "mcp"],
        "codemode": false,
        "timeout": { "startup": 120000, "execution": 120000 }
      }
    }
  }
}
```

`codemode: false` gives the model the tools directly instead of through code it writes, and `true` is the default. Try
both in the pilot and give B the better one. Source: [opencode MCP docs](https://opencode.ai/docs/mcp-servers/).

## Checks for the API itself

- The same session log gives the same `state_hash` on Mac and Linux.
- Every operation is called in a test with bad input, and the message says how to fix it.
- Reading every device through `state` and `memory` leaves `state_hash` unchanged.
- Running 1,000 steps in one command, or in ten commands of 100, gives the same hash.
- Two commands at once on one session run one after the other, and neither change is lost.
- Step forward 1,000, then back 1,000: the hash is the same.
- No result is larger than 32 KB, apart from images.
