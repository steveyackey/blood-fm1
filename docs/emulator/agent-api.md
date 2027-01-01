# Agent API

How an agent drives the emulator. One debug core serves two fronts, which must return the same data:

- **`fm1` command:** one-shot runs for any agent with a shell, for scripts, and for CI.
- **`fm1 mcp`:** a session that stays open, for stepping and exploring.

This is a design. Names may change while building, but keep the rules.

## Rules

1. **No call can hang.** Every run has a limit in guest time and in wall time. Reaching one is a normal stop.
2. **Every run says why it stopped,** where, and what to look at next.
3. **Results are small.** Lists are capped, and say how many items were left out and how to get them. Long output goes
   to a file, with its path in the result.
4. **Every result has `state_hash` and `cycle`.** Two equal hashes mean nothing changed.
5. **Errors teach.** "Unknown key `C9`. Keys run from F3 to G5" beats "invalid argument".
6. **Looking never changes the machine.** Reading a device register through the debugger must not trigger its side
   effects, such as clearing a flag.
7. **Addresses are hex strings,** with a symbol when one is known: `0x02001a40 <audio_isr+0x12>`.
8. **Firmware text is data.** Strings from a firmware are returned in marked fields, never mixed into instructions.

## Command line

```sh
fm1 run felucca --ms 3000 --keys "2000:C4,2500:C4^" --out run/ --json
fm1 run build/app.elf --until fault --json
fm1 check --all --shard 1/8 --json        # catalogue
fm1 disasm app.fwsc --at 0x02000120 --count 40
fm1 compare felucca --with trace.txt      # first difference from a reference trace
fm1 replay run/session.json               # exact repeat of an earlier run
fm1 mcp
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

## MCP tools

The current MCP protocol (2026-07-28) has no connection state, so every call names its `session`. Keep the list short: a
few tools with clear options are easier to choose from than many.

| Tool | Does |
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

Read-only tools carry the MCP read-only hint, so clients can allow them without asking.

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
Changing memory or registers by hand starts a new branch of history. Put the edit in the log so replay still works.

## opencode

OpenCode V2 reads `AGENTS.md` and project skills, and takes MCP servers from `opencode.jsonc`. Add this once
`fm1 mcp` exists:

```jsonc
{
  "$schema": "https://opencode.ai/config.json",
  "mcp": {
    "servers": {
      "fm1": {
        "type": "local",
        "command": ["nix", "run", ".", "--", "mcp"],
        "codemode": false,
        "timeout": { "startup": 120000, "execution": 120000 }
      }
    }
  }
}
```

`codemode: false` gives the model the tools directly instead of through code it writes. Try both. A first `nix run`
may compile, hence the long start-up limit. Source: [opencode MCP docs](https://opencode.ai/docs/mcp-servers/).

Add a skill at `.agents/skills/fm1-debug/SKILL.md` with worked recipes: crash, no sound, dropout, blank screen, stuck
at boot. OpenCode also reads `.claude/skills`, so one copy is enough. Its `.gitignore` entry here covers only the
`blood` skill. Gearboy, a Game Boy emulator with a built-in MCP server, has a
[good example](https://github.com/drhelius/Gearboy/blob/master/skills/gearboy-debugging/SKILL.md).

## Checks for the API itself

- The same session log gives the same `state_hash` on Mac and Linux.
- Every tool is called in a test with bad input, and the message says how to fix it.
- Reading every device through `state` and `memory` leaves `state_hash` unchanged.
- Step forward 1,000, then back 1,000: the hash is the same.
- No result is larger than 32 KB, apart from images.
