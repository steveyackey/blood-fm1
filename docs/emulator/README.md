# FM-1 emulator: build notes

Start here. These notes are for whoever builds the emulator, human or agent. They were written on 2027-01-01
from research only: no emulator code exists yet.

| File | What it holds |
| --- | --- |
| This file | Goal, decisions, architecture, build order |
| [agent-api.md](agent-api.md) | How agents drive and debug it, and the A/B test of CLI plus skill against MCP |
| [hardware.md](hardware.md) | What the chip and board do, and where each fact comes from |
| [ui-plan.md](ui-plan.md) | The FM-1 window: look, input, Blood `ui` member, debug overlays |
| [more-blood.md](more-blood.md) | What is still C, assembly or Python, a firmware build bug to fix first, and the order to fix it |

## Goal

**Run any FM-1 firmware, unmodified, and let an agent see, control and debug it.**

"Any" needs a list, so this is the one we measure against:

| Gate | Passes when |
| --- | --- |
| Catalogue | Every FM-1 package in fm1-emu's `web/firmwares.json` with a hash in `tests/catalog.json` (527 on 2026-12-23) boots, draws its screen, and makes the sound its script asks for, with no unknown instruction |
| Stock | M-VAVE V15 is in that catalogue. V16 also passes, from a copy the user supplies |
| Our own | Everything built from `firmware/` runs too, including builds that are broken on purpose |
| Agent | An agent using only the documented tools finds the cause of a planted crash, a planted audio dropout and a planted memory overwrite |

Always report the catalogue result as a count, such as "412 of 527". List each failure with its reason.
A firmware that needs Wi-Fi, Bluetooth or an SD card must still boot and play. Those devices are not modelled at first.

Not in scope: the SMK-37 (same chip, other board), plugins (VST/AU), a browser build. Keep the board separate
from the chip so they stay possible.

## Decisions

1. **Write it in Blood, and learn from fm1-emu.** [fm1-emu](https://github.com/joakimeriksson/fm1-emu) (Rust, MIT)
   already runs this catalogue. Port its knowledge with the MIT notice, and use it as the reference to compare with.
   Our reason to exist is debugging, which it lacks: its remote API has no breakpoints, memory, registers or
   snapshots, and its plan lists a GDB stub as not started.
2. **Agent control comes first, not last.** The first CPU milestone already ships `fm1 run` with JSON output. The
   agent then uses our own tools to fix the long tail of firmwares.
3. **Interpreter only. No JIT until a measurement demands one.** fm1-emu's interpreter, with predecoded blocks,
   runs its tested firmwares at 1.3 to 4.5 times real time on its author's Mac at 240 MHz (`PLAN.md`, section 5.32).
   A toy interpreter in Blood 0.0.30 ran 770 million simple steps a second on a cloud x86-64 machine. Real
   instructions cost more, so measure again at milestone 2.
4. **The emulator never depends on LLVM.** It needs Blood to build and nothing from LLVM at run time. If a JIT is
   ever needed, emit machine code directly, as fm1-emu does. See [LLVM](#llvm-stay-current).
5. **Everything is deterministic.** No wall clock, thread, or random source inside the core. Time is a cycle count.
   Every input is an event with a cycle stamp. Same package, inputs and settings give the same state hash, always.
   Snapshots, rewind and agent trust all rest on this. Enforce it with `caps: []` on the core packages, so the
   compiler refuses clock, file and network access.
6. **Never swallow the unknown.** An unknown instruction stops the run with an explanation. An unknown register
   access is recorded with its address, value and PC, and shown in every run summary.
7. **Our own debug API first, GDB later.** Stock GDB has no support for this CPU, and no evidence was found that the
   LLVM fork's LLDB does. A GDB stub would have no client today.
8. **Test the agent interface early, then pick one.** CLI plus skill and MCP are both thin layers over the same core,
   compared on the same debugging tasks at step 2b. The results decide. See [the A/B test](agent-api.md#ab-test).
9. **A session is files on disk, not a background process.** Separate commands share one machine by loading and saving
   it, which took 3 ms in a test. See [sessions](agent-api.md#sessions).

### Where this differs from the background document

The [background document](https://claude.ai/artifact/JStHnpoHXqUBA4QxKM4Gft) is a source, not the plan.

| It says | We do | Why |
| --- | --- | --- |
| Get Tide on real hardware first | Emulator first | That is the current goal |
| Check against one small firmware | Check against the whole catalogue | Success is any firmware |
| Debugger after the core, GDB protocol first | Debug API with the core, GDB last | Agents are the first users |
| Generate the decoder from `pi32v2-isa` | Same, and take the instruction behaviour from there too | It has runnable models checked on the chip, which the document does not mention |

## LLVM: stay current

LLVM appears in two places. Neither is the emulator itself.

| Where | Today | Policy |
| --- | --- | --- |
| Building Blood programs on the host | `blood-nix` uses nixpkgs' default, 21.1.8 | Move to 22.1.8 now, then 23.1.8 or later |
| Compiling FM-1 firmware | JieLi's own compiler is **LLVM 4.0.1**. The open [pi32v2-llvm](https://github.com/tidelands/pi32v2-llvm) fork is on **23.1.8** | Use only the open fork. Never require JieLi's compiler |

Tested on x86-64 Linux: Blood 0.0.30 from `blood-nix`, rebuilt with
`.override { llvmPackages = pkgs.llvmPackages_22; }` and again with `_23`, builds and runs a small program correctly.
Only that was tested, not the full `blood-nix` checks or a Mac.

- Do not use 23.1.5, which is what the pinned nixpkgs has. Blood warns that it miscompiles some loops and asks for
  23.1.8 or later.
- Override `llvmPackages` as above. Setting only `BLOOD_CC` to an unwrapped Nix Clang produced programs that crashed.
- The change belongs in `blood-nix`: let its `lib` and packages take `llvmPackages`, then update this repo's lock.
- The open fork has prebuilt releases for Apple silicon and Linux. Pin it by version, and check for a new one with
  each Blood update. LLVM 24 branches on 2027-01-12, so the fork's first 24 release will show how well it keeps up.

The emulator loads finished packages and ELF files, so the compiler that made a firmware never matters to it.

## Architecture

```text
emulator   program: the `fm1` command, session files, PNG/WAV. `fm1 mcp` for the A/B test. Later a window
   |
debug      pure in-memory: run-until, breakpoints, trace, snapshots, rewind, symbols   caps: []
   |
board      FM-1: screen, keys, encoders, LEDs, pot, flash chip, MIDI jack        caps: []
   |
chip       AC791N: memory map, interrupts, timers, DMA, SPI, USB, core 1         caps: []
   |
cpu        pi32v2: predecode, execute, flags, exceptions                         caps: []
   |
isa        generated decode table, disassembler                                  caps: []

package    .fwsc reader, flash image, scrambling, CRC (used by emulator)         caps: []
```

Each box is a workspace member. `emulator` keeps its name and entry, which `flake.nix` uses.

- **State is plain data.** One `Machine` value holds both cores, RAM, flash, every device, and the event queue.
  Copying it is a snapshot, and hashing it is the state hash. No device keeps state anywhere else. The predecode
  cache is derived state: it is not part of `Machine`, the state hash or a snapshot. The snapshot/hash encoding is
  canonical and versioned: little-endian, fixed field order, no padding. Flash is copy-on-write so a rewind ring
  does not copy 1 MiB per entry. The session files and their lock live in `emulator`; `debug` only transforms
  values.
- **Time.** One `now` in cycles. Devices ask for a wake-up at a cycle, kept in a small ordered list. `idle` and
  polling loops may skip to the next event, but only with the same result as not skipping. A stop caused by the
  wall-time limit is reported as `limit_wall` and is not covered by the determinism promise.
- **Timing profiles.** `compat`: 240 MHz, one cycle per instruction, core 0 in slices of 1,024 instructions, as
  fm1-emu does, so results can be compared. `device`: 360 or 320 MHz with measured costs and flash cache misses.
  Start with `compat`. Put the profile in every result.
- **Two cores, one thread.** Core 1 runs after each core 0 slice. When one core waits on a lock the other holds,
  switch at once. Read the header of fm1-emu's `crates/fm1-soc/src/machine.rs` before writing this.
- **Predecode.** Cache decoded instructions by address. Firmware copies code into RAM, so a write to a cached range
  must drop it.

### What Blood already has

Checked on 0.0.30 with `blood pkg search` and small test programs.

| Need | Package | Note |
| --- | --- | --- |
| MCP server | `mcp`, `mcp.stdio` | Works. A test server returned a 240 × 240 PNG with structured data, over both the 2025-11-25 and 2026-07-28 protocols |
| PNG | `image` | `png_encode` wants RGBA, four bytes a pixel |
| JSON, base64, hashes | `std` | |
| Read the instruction table | `toml` | For the generator only |
| Source lines | `binfmt` | `parse_debug_line` reads DWARF 2 to 4. Its ELF reader is 64-bit only, and the FM-1 is ELF32, so write a small ELF32 reader. Build firmware with `-gdwarf-4` |
| Property tests | `verify` | |
| Window | `ui` | Needs C code, so keep it in its own member |
| Sound output, MIDI devices | none found | Bind a system library when live play starts |

Traps that matter here: arithmetic traps on overflow unless the function has `@overflow(wrap)`. `Vec.get` clones,
so use `v[i]` or a view. There are no mutable globals. Copying 512 KiB of RAM took 11 µs in the test.

## Build order

Each step has a check. Do not start the next until it passes. Write the result in the pull request.

**0. Ground work.** Move the host to LLVM 22. Add the workspace members with `caps`. Rename the built program from
`fm1-emulator` to `fm1` in `flake.nix` and `.gitignore`. Add `fm1 fetch`, which downloads
catalogue packages into a cache outside the repo and verifies each hash.
*Check:* `blood check`, `blood test` and `nix flake check` pass. Ten packages fetch with matching hashes.

**1. Packages and disassembler.** Read `.fwsc`, build the 1 MiB flash image and the code window. Generate the decode
table from `isa/pi32v2.toml`.
*Check:* every example in the table disassembles to its listed text. Every catalogue package unpacks with good CRCs.

**2. CPU, with `fm1 run` and JSON output.** Implement instruction behaviour and exceptions. Import the chip recordings as
tests. Define the canonical `Machine` state/hash format and the result JSON contract here, so step 2b does not
retrofit them. Use bit-exact integer/softfloat operations for pi32v2 floats, not host `f32`.
*Check:* all replayable single-instruction recordings match (about 14,000 exist). Each exception is listed with a
reason. Speed is measured on the Mac.

**2b. Pick the agent interface.** Build session files and seven operations, as both an `fm1` command with a skill and an
MCP server. Run the [A/B test](agent-api.md#ab-test), then keep the winner.
*Check:* all 60 runs are recorded, and the choice follows the rules written down before the first run.

**3. First boot, with the debug core.** Interrupts, TIMER4, TIMER5, SPI1 screen, the key scan, and audio DMA.
Breakpoints, memory, registers, disassembly, trace, snapshots and screen in [agent-api.md](agent-api.md).
*Check:* Felucca boots to its home screen, plays a note from a key press, and an agent does both using
only the chosen interface. A smaller A/B repeat with screen and audio tasks confirms the choice.

**4. Single-core catalogue.** UART MIDI, the ADC, flash reads and writes, CRC unit, watchdog, resets.
*Check:* report the count. Audio hashes match `tests/catalog.json` for single-core firmwares, or the first
difference is explained.

**5. Rewind and explain.** Step back, "who last wrote this address", fault explanations, source lines from an ELF.
*Check:* the three planted bugs in the agent gate.

**6. Second core and USB.** Core 1, locks, the RTOS tick, the USB device with MIDI.
*Check:* M-VAVE V15 boots, plays and keeps both cores running for 60 seconds.

**7. The long tail.** FFT and vector engine, EQ, resampler, `copex`, then whatever the failure list says.
*Check:* the whole catalogue gate, run on a schedule in shards.

**8. Live use and real timing.** Window, sound, MIDI devices, then the `device` timing profile. The window is drawn
with Blood's `ui` package in its own member, laid out like an FM-1 with original art; see [ui-plan.md](ui-plan.md).
*Check:* real-time play on the Mac without dropouts. Instruction costs within 10% of the published measurements.

Agents debug and test without a window, so it comes last. If live play matters sooner, it can follow step 4.

## How to test

- **Instructions:** recordings from a real FM-1, in `pi32v2-isa`'s `hw/`. fm1-emu's `tools/hw_replay.py` shows which
  are replayable and how to set them up. When sources disagree, the chip recording wins.
- **Whole firmware:** fm1-emu's `tools/catalog_check.py` has the exact script: 8 seconds at 240 MHz with fixed keys and
  MIDI. `audio` is the first 16 hex digits of the SHA-256 of the first `bytes` of raw 16-bit stereo output.
- **Finding a difference:** run both emulators, compare checkpoints of cycle, PC and registers, then bisect to the first
  instruction that differs. fm1-emu writes checkpoints with `FM1_BENCH_TRACE`. Make this one command early on.
- **Do not chase hashes blindly.** An audio hash pins fm1-emu's timing choices as well as its correctness. A firmware
  that boots, draws and plays correctly passes the gate even if its hash differs, once the reason is written down.

## Licences

This is a reading of the licence files, not legal advice.

| Source | Licence | Use |
| --- | --- | --- |
| fm1-emu | MIT | Port code and the hash list. Keep the notice |
| pi32v2-isa table and docs | CC0 | Generate from it freely |
| pi32v2-isa models and tools | MIT-0 | Port freely |
| FM-1 wiki | CC BY-SA 4.0 | Link and restate facts. Do not paste text |
| felucca-bsp, fm1-base | MPL-2.0 | Read for facts. A copied file stays MPL |
| Felucca and most firmwares, `fm1-emulator`, `m-wave-fm1-browser-emulator` | GPL-3.0 | Read and run. Do not copy code |
| M-VAVE V15 | Apache-2.0, through FM1 Open | Can be fetched for tests |
| M-VAVE V16 | Proprietary | User supplies it. Never commit it |

Do not commit firmware packages of any kind. The repo is MIT-licensed (`LICENSE`,
`THIRD_PARTY_NOTICES.md`). See [plan-review.md](plan-review.md) for the review blockers, including the
still-open meaning of `firmware/`.

## Not verified

- fm1-emu was read, not built or run. Its speeds and results are its author's.
- None of the emulator design has been tried. Only the Blood checks named above were run, on x86-64 Linux.
- fm1-emu's `docs/stock-firmware.md` says two-core audio can differ between its JIT and interpreter, while its
  catalogue check requires them to match. Settle which holds before trusting two-core hashes.
- How opencode passes an image from an MCP tool to the model is not documented. Every screen result therefore also
  gives a file path. Its docs do say the read tool passes PNG files to the model.
- The sizes and limits in the A/B test are estimates. The pilot should correct them before the full run.
- The 3 ms session figure is for a plain 1.6 MB block, not a real machine state.
