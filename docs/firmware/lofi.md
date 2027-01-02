# Step 3: `lofi` playable pad firmware

Status: implemented and verified in the emulator. Not yet run on hardware.
Full module/API details, test list and caveats are in
[`lofi/README.md`](../../lofi/README.md).

## What exists

- `lofi.main.entry` builds with the unchanged toolchain:
  `fm1 fw build lofi.main.entry --out build/lofi/fw --fwsc`
  (`--fwsc` produces `fw.elf`, `fw.bin`, `fw.fwsc`).
- `sound` pad engine state at 44,117.6 Hz, 128-frame ALNK0 halves,
  `fw.panel` scanning, `fw.screen` one-page UI, fixed velocity, 12 voices.
- Keys F3..G5 play notes; encoders 0..6 are Tone, Movement, Attack, Release,
  Tape, Space, Bed (1/16 per detent). PLAY = all notes off; EDIT cycles four
  built-in presets; FX toggles dry bypass; SAVE = Step 5 stub status; HOME
  clears status; master pot is read and shown but not applied to audio yet.
- UI: preset name + `P1/4`, seven macro rows with labels/bars/percent, scope,
  level bar, voice count, WET/DRY, POT, footer status. Drawn in 30 chunks of
  240×8 pixels, one frame per 16 blocks (~46 ms), audio polled between chunks.
- Diagnostics at `0x01C55400` (19 u32 words): blocks, worst full refill /
  engine cycles, enable cycle, peak voices, pot, last note, status, preset,
  voices/held, seven macro percentages.
- `lofi_render` host utility renders the same block-scripted `lofi.core.Core`
  to WAV (`--script`, `--blocks`, `--out`, `--name`), with the same PCM
  conversion as the device/emulator WAV path.
- `lofi/parity_check.sh` reproducer: builds, schedules inputs from the measured
  audio enable cycle, runs the emulator, renders the host WAV, compares bytes.

## Verification summary

Run in the emulator (`compat-240`) with the final build:

| Check | Result |
| --- | --- |
| Scripted parity (C4/F3/E4 block script, 105 blocks) | device and host WAV both 53,804 B, byte-identical, SHA-256 `13f1c498e7956ec0134aa170f41c4597d1d0a2c82fa515c2ef65b97854d1b0b4` |
| 12-key chord, 500 ms | peak voices 12, peak audio 0.6242, dropouts 0 / 170 halves |
| Worst block in emulator | full refill `307,904` cycles = **33.16%** of a 128-frame block at 320 MHz (`928,428` cycles; 35% budget = `324,950`); engine render `296,291` = 31.91% |
| Peak voices | 12 |
| App size | `lofi.bin` 21,684 B; `.fwsc` 42,004 B; `.elf` text 21,668 / data 0 / bss 548 |
| RAM estimate | ~112 KB runtime (Core 85,872 B + 87,368 B entry frame + 21.5 KB fixed DMA/screen), ~196 KB transient at `Core.new`; budget 400 KB |
| Double-precision / soft-float helpers | none in linked ELF (`nm` check) |
| Allocation after startup | none; no heap/allocator symbols linked |
| Keys / notes | dry C4 peak 0.066 dropouts 0, DFT peak 261.63 Hz; dry F3 peak 0.0506 dropouts 0, 174.61 Hz fundamental + 349.23 Hz harmonic |
| UI and controls | e0:4 / e5:2 changed macros to 85/61; pot:700 showed; EDIT → TAPE PAD preset macros; SAVE → `SAVE: STEP 5`; FX → DRY ON; PLAY released held voices; screen hashes changed every step |
| Checks | `blood check` ok; `blood lint lofi lofi_render` 0 findings; `blood test lofi lofi_render` 20 pass; full workspace 318 pass |

Artifacts under `build/lofi/` (gitignored): `fw/fw.{elf,bin,fwsc}`,
`lofi_device_parity.wav`, `lofi_host_parity.wav`, `lofi_worst.wav`,
`note_C4.wav`, `note_F3.wav`, `screen_boot.png`, `screen_worst.png`,
`ui_00_base.png` .. `ui_05_dry.png`.

## Notes and limits

- `sound.Engine.init/set_macro/render` and `sound.effects.read_ring` pull
  compiler-rt double/soft-float helpers on pi32v2 (`std.f32.exp` cold path,
  f32↔u64 conversions). `lofi` works around this locally with a pure-f32
  `Core` render loop, u32 chorus/tape indices, and a table `exp2` over the same
  `sound` structs/DSP; `sound` needs an f32-only configure/exp path and u32
  index conversions for the workaround to go away.
- `Core.new` is `@inline(never)` so the main stack frame stays ~87 KB instead
  of inlining a second ~85 KB `Engine` temporary that overlapped the fixed
  screen/diagnostic window (which corrupted reverb tails).
- Step 7 work still to do: MIDI in/clock, hold/chord/drone, `bed` engine,
  GLO page and repeatable toggle (currently forced on for deterministic
  parity), velocity/pressure option, master pot audio control, remaining
  pages; Step 5 adds preset storage and `safe`. Nothing has run on hardware.
