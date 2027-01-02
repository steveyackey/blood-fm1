# Step 7: `lofi` firmware with MIDI, chord, hold, drone, bed and GLO

Status: implemented and verified in the emulator (`compat-240`). Not yet run
on hardware. Step 5 (presets, flash store, safe boot, download mode) is
preserved. Full module/API details are in
[`lofi/README.md`](../../lofi/README.md), [`sound/README.md`](../../sound/README.md)
and [`fw/README.md`](../../fw/README.md).

## What exists

- `lofi.main.entry` builds with the unchanged toolchain into
  `build/lofi/fw/fw.{elf,bin,fwsc}`:
  `fm1 fw build lofi.main.entry --out build/lofi/fw --fwsc`.
- `sound` pad engine + `bed` engine (vinyl crackle, rain, hiss, room tone,
  wind), 12-voice pool, chorus/tape/reverb, 44,117.6 Hz, 128-frame ALNK0
  halves, single precision only, no allocation after init.
- **TRS MIDI in via `fw.midi` (UART1 RX DMA)**:
  - note on/off with running status, velocity-0 note-on = note-off;
  - channel filter set in GLO (0 = OMNI, 1..16);
  - CC 1 = Movement macro, CC 74 = Tone macro, CC 64 = sustain/hold
    (>=64 on, <64 off), CC 120/123 = all sound/notes off (panic);
  - MIDI clock `F8`, Start `FA`, Continue `FB`, Stop `FC`, Reset `FF`
    (panic); SysEx and system common are ignored;
  - MIDI bytes are drained from the UART ring at 128-frame block boundaries
    (<=2.9 ms poll quantization), then fed to the same pure parser as the host.
- **MIDI clock follow** (GLO `CLK FOL`, default MIDI/on): clock pulses update
  the tempo from a 24-interval moving average (24 ppqn); `Start` resets bar 0
  / beat 0 and the loop phase; `Stop`/`Continue` gate running state. With
  follow on, each clock pulse sets musical bar/beat from the pulse count
  (96 pulses = one 4/4 bar), so drones align to the incoming clock.
- **Chord** (ENV button): one note key or MIDI note plays a chord. Chord type
  cycles TRI / 7TH / 9TH with ARP (button control 10); scale cycles
  MAJ / MIN / SUS / PNT in GLO encoder 5. Intervals:
  MAJ `[0,4,7,11,14]`, MIN `[0,3,7,10,14]`, SUS `[0,5,7,10,14]`,
  PNT `[0,2,7,9,12]`; TRI uses the first 3 notes, 7TH the first 4, 9TH all 5.
  Notes above MIDI 127 are dropped.
- **Hold** (SEL button): latches the notes/chord you play. Releasing keys does
  not release them. A new key gesture after all physical keys are up replaces
  the latched chord; turning Hold off releases latched notes; PLAY panics.
- **Drone** (LFO button): sustained notes never end on key-up; turning Drone
  on with no sounding voices auto-starts the last root (C4 at boot). SEQ
  (button control 11) cycles the loop length 1 / 2 / 4 / 8 bars and realigns
  the loop to bar 0. Modulation is phase-locked to the bar loop: chorus
  slow/fast (1 / 12 cycles per loop), tape wow/flutter (1 / 12 / 21) and bed
  wind (1) advance at exact loop rates; noise (bed, tape hiss) restarts from
  the seed at each loop boundary; `drone_loops` counts boundaries. Sound
  stays continuous across the boundary (no envelope restart/gap).
- **Bed** (Bed macro, encoder 6): five seeded noise textures selected in GLO
  encoder 6: `VINYL`, `RAIN`, `HISS`, `ROOM`, `WIND`. Runs under any pad/chord
  voice in the wet chain before chorus/tape/reverb. Level 0 is silent and
  free (no RNG advance). Dry bypass (FX) excludes bed as well as space/tape.
  Repeatable note-on and drone loops restart bed noise from the seed.
- **Repeatable seed** (GLO encoder 3): off by default (normal retakes drift
  via the free-running RNG stream); on restarts oscillator phases, chorus,
  tape modulation/hiss and bed noise from the fixed seed for each note-on.
- **GLO page** (GLO button): 240x240 page with seven settings:
  MIDI channel (0/OMNI..16), tuning cents (-100..+100, 5 cents/detent;
  affects new and active voices), velocity mode (FIXED default, or MIDI
  velocity scaling), repeatable ON/OFF, clock follow INT/MIDI, chord scale,
  bed type. The main page footer adds compact flags (`HOLD`, `CHORD`,
  `DRONE`, `RPT`, `CLK`, `PAD`, `VEL`, channel).
- **Pad notes**: REC (button control 13) arms one-shot MIDI learn; the next
  incoming MIDI note-on is consumed and stored in a 16-entry pad map with a
  snapshot of the last played root plus current chord on/off, type and scale.
  Playing that MIDI note later triggers the stored note/chord. Unmapped notes
  pass through normally. The same input note replaces its entry; beyond 16
  entries the oldest index is recycled round-robin.
- **Dry** already bypasses space, tape, chorus, bed and reverb; velocity is
  fixed by default (`0.85` gain) unless GLO velocity follow is enabled.
- Existing controls preserved: encoders 0..6 = Tone, Movement, Attack,
  Release, Tape, Space, Bed on the main page; EDIT preset browse; SAVE flash
  save (idle-voice guard + ALNK mute); HOME; FX; PLAY panic; safe mode,
  watchdog, download combo, flash store and 16 user presets.

## Controls (Step 7 additions)

| Input | Action |
| --- | --- |
| SEL (control 3) | Toggle Hold (`HOLD: ON/OFF`) |
| ENV (control 4) | Toggle Chord (`CHORD: ON/OFF`) |
| LFO (control 5) | Toggle Drone (`DRONE: ON/OFF`) |
| GLO (control 7) | Toggle GLO page (`GLO`) |
| ARP (control 10) | Cycle chord type TRI / 7TH / 9TH |
| SEQ (control 11) | Cycle drone length 1 / 2 / 4 / 8 bars (realigns) |
| REC (control 13) | Arm/cancel pad-note MIDI learn |
| Encoder 0..6 on GLO page | Channel (0=OMNI..16), tune cents, velocity mode, repeatable, clock follow, chord scale, bed type |
| MIDI Note On/Off, channel filter | Same as keys through pad map / chord / hold / drone |
| MIDI CC 1 / 74 / 64 / 120 / 123 | Movement / Tone / Hold pedal / all-sound-off / all-notes-off |
| MIDI F8 / FA / FB / FC / FF | Clock tempo / Start (bar 0) / Continue / Stop / Reset panic |

GLO encoders step/wrap: channel wraps 0..16, tune clamps at +-100 cents,
toggles flip on any nonzero click, scale/type wrap 0..3 and bed type wraps
0..4.

## Pure `lofi.core` API added

- State: `page`, `hold`, `chord_enabled`, `chord_type`, `chord_scale`,
  `drone`, `drone_bars`, `drone_loops`, `drone_phase`, `midi_channel`,
  `tuning_cents`, `tune_ratio`, `tone_base`, `velocity_follow`,
  `clock_follow`, `bed_type`, `midi_bpm`, `pads[16]`, `pad_learn`,
  `pad_learn_count`, `last_root`, `physical`/`sounding` bitsets, per-input
  key mapping arrays, MIDI parser fields, clock delta ring (last 24 `u32`
  sample intervals), `voice_vel[12]`.
- Methods: `set_hold`, `set_chord`, `set_chord_type`, `set_chord_scale`,
  `set_drone`, `set_drone_bars`, `set_midi_channel`, `set_velocity_follow`,
  `set_clock_follow`, `set_pad_learn`, `set_repeatable`, `set_bed_type`,
  `set_tuning`, `chord_notes(root, type, scale) -> ([u8;5], count)`,
  `input_note_on(note, velocity, from_midi)`,
  `input_note_off(note, from_midi)`, `midi_byte(byte)`, `tuning_ratio`.
- `firmware_config()` now has `repeatable: false` (matching the plan's
  drift-by-default). Repeatable mode is toggled in GLO or host script.

## Sound `Bed` API

`sound/bed.blood`: `Bed.new()`, `set_kind(0..4)`, `configure(level, rate)`,
`reset(seed, repeatable)`, `restart(seed)`, `process() -> (left, right)`,
`bed_kind_name`. Fixed state only (32-bit xorshift noise state, two one-pole
filters, crackle envelopes, wind phase, cached gain); no arrays, no
allocation, no f64. `sound.Engine` carries a `Bed`, applies macro 6 to its
level, adds it in the wet path and bypasses it in dry; `Engine.note_on` in
repeatable mode resets bed from the seed as well.

## Host renderer

`lofi_render` renders the same `lofi.core.Core` to 16-bit stereo WAV. New
script events (applied at the start of a 128-frame block):

`B:hold:0|1`, `B:chord:0|1`, `B:drone:0|1`, `B:bars:1|2|4|8`, `B:bed:0..4`,
`B:repeat:0|1`, `B:scale:0..3`, `B:ctype:0..2`, `B:chan:0..16`,
`B:tune:CENTS`, `B:clk:0|1`, `B:vel:0|1`, `B:padlearn:0|1`,
`B:midi:HEX` (up to 8 raw MIDI bytes), and shortcuts `B:clock`, `B:start`,
`B:stop`. Existing note/knob/macro/button/dry/pot events are unchanged; the
default parity script is unchanged.

## Verification

Commands run with release emulator `/tmp/fm1-lofi` and the dev shell:

```sh
sh lofi/parity_check.sh             # Step 5 script still byte-identical
sh lofi/step7_parity_check.sh       # Step 7 scripted device/host parity
sh lofi/emulator_step7_check.sh     # all Step 7 emulator checks
sh lofi/emulator_step5_check.sh     # Step 5 flash/safe checks preserved
```

Results from the final build:

| Check | Result |
| --- | --- |
| Device/host parity, original script, normal mode | 105 blocks, byte-identical WAV, SHA-256 `79fff44f24bb39d7c128ff3435b6693f8967e363eb30f7d00dc2a96b8b41eb02` |
| Device/host parity, Step 7 script (TAPE PAD bed 0.25, GLO repeatable ON, chord 7th, hold, drone 2 bars, MIDI notes, MIDI Start + 13 clocks) | 226 blocks, byte-identical WAV, SHA-256 `3bed1a6915a66df0e9db04b5fa28030527843c9eb695dd50562636ac7d6af8fb` |
| TRS MIDI C4 (`100:m903c64`) | `midi_bytes=3`, `last_note=60`, `held=1`, WAV peak `0.099`, Goertzel C4 `0.0229` vs E4 `0.0001` / A3 `0.0001` |
| Chord+hold (ENV+SEL, C4 press/release) | `held=3`, `voices=3`, WAV C4 `0.0114` / E4 `0.0024` / G4 `0.0158` vs D4 `0.0001`; E4 gesture replaces latch (`last_note=64`, `held=3`) |
| Drone, 2.4 s, 1 bar loop | `drone_loops=1`, `bar=1`, `held=1`, continuous 255 WAV blocks, min block peak `0.0621`, avg `0.1157`, peak `0.205` |
| Bed level knob (encoder 6) and type (GLO encoder 6) | level 1.0 -> `macro6=100`; VINYL rms `0.0192` peak `0.1003`, SHA-256 `288a64ea...`; RAIN rms `0.0292` peak `0.1398`, SHA-256 `1d3b6e0e...` |
| Pad learn (REC, then MIDI note 36) | first note consumed (`status=18`), second triggers stored 7th chord (`held=4`, `voices>=4`), root C4 snapshot survives settings change |
| MIDI clock follow | 25 pulses -> `midi_bytes=26`, `bpm=119.54`; 96 pulses -> `midi_bytes=97`, `bpm=120.23`, `bar=1` |
| GLO page settings | `page=1`, channel 1, tune +10 cents, velocity MIDI, repeat ON, clock INT, scale MIN, bed RAIN; screen `build/lofi/step7_glo.png` |
| Worst block (12 keys + bed level 1 + drone + effects) | full refill `311,500` cycles = **33.55%** of a 128-frame block at 320 MHz (limit `324,950`); engine `292,435` = 31.5%; peak audio `0.5161`, dropouts `0` |
| Worst block with repeatable ON | full refill `317,142` cycles = 34.16% (still under 35%) |
| App size | `.bin` 56,612 B; `.fwsc` 74,772 B; `.elf` text 56,596 / data 0 / bss 2,264 B (limits 400 KB) |
| Stack / RAM | entry frame 89,820 B, `Core.new` frame 86,276 B (~176 KB peak plus ~24 KB fixed DMA/screen; budget 400 KB including delay lines) |
| Double/soft-float helpers | none in linked ELF (`pi32v2-nm` finds no `__adddf3`, `__muldf3`, `__addsf3`, `__fixuns*`, `__floatun*`, or std.f32 helpers) |
| Allocation after startup | none; no allocator call in hot/linked path |
| Lint | `blood lint sound lofi lofi_render fw` -> 0 findings |

Artifacts under `build/lofi/` (gitignored): `fw/fw.{elf,bin,fwsc}`,
`step7_midi_c4.wav`, `step7_chord_hold.wav`, `step7_drone.wav`,
`step7_bed_vinyl.wav`, `step7_bed_rain.wav`, `step7_pad_learn.wav`,
`step7_worst.wav`, `step7_device_parity.wav`, `step7_host_parity.wav`,
`lofi_device_parity.wav`, `lofi_host_parity.wav`, `step7_glo.png`, plus
per-session JSON summaries (`step7_*.json`).

### Tests

- `sound/bed_tests.blood`: silent at level 0, all five kinds finite/non-silent
  stereo with linear level scaling, seed/kind determinism, restart repeat,
  dry bypass and wet macro response.
- `lofi/core_tests.blood`: existing preset/knob/save/UI core tests updated to
  the new defaults.
- `lofi/step7_tests.blood`: chord voicing/type/scale/bounds, hold latch and
  gesture replacement, drone auto-start/sustain/bar loops/bars cycle,
  MIDI parser running status/channel filter/CC/SysEx/velocity mode, MIDI
  clock tempo/bar/Start/Stop, GLO encoders/tuning pitch, seeded bed render and
  dry bypass, pad learn snapshot, repeatable vs drifting retakes.
- `lofi_render/render_tests.blood`: Step 7 script event parsing and rejection.
- Full workspace `blood test` is green (see workspace total below).

## Notes and limits

- Everything is emulator-verified only. Real hardware validation of TRS MIDI
  wiring type, UART1 DMA, clock jitter, panel encoder timing, P33 watchdog,
  flash erase/program timing and retained RAM is still pending.
- MPC Sample pad note numbers still need to be learned on a real unit (REC
  then press the pad). The pad map is a single 16-entry in-RAM table of
  input note -> root/chord snapshot; it is not stored in presets/flash and
  does not remember per-pad tuning or channel. Unmapped notes pass through.
- A new key gesture in Hold/Drone mode replaces the latched chord; notes
  cannot be layered by adding keys across separate gestures. Hold/drone also
  count as held voices, so SAVE still waits for PLAY/keys to be released
  before flashing.
- Drone loop locking aligns modulation phases, LFO rates, noise restarts and
  bar/clock phase. Sustained oscillator phases, delay lines and reverb tails
  continue naturally, so consecutive loop periods are not sample-identical
  waveforms; the movement/noise pattern repeats and the boundary is
  continuous.
- MIDI input is polled at 128-frame block boundaries (about 2.9 ms), so note
  and clock timestamps are quantized to blocks; clock tempo averages the last
  24 pulse intervals (about one beat at 120 BPM) and is clamped 20..300 BPM.
  Song Position Pointer, clock Start offset, velocity/pressure sensing and
  pitch bend are not mapped.
- GLO settings (channel, tuning, repeatable, clock follow, scales, bed type,
  velocity mode) are global runtime settings, not part of the 16 stored user
  presets.
- `lofi.main` still uses the local f32-only `lofi.fx`/`lofi.math` render path
  (plus `sound.Bed` and `sound.PadVoice.next`) to keep the linked firmware
  free of double-precision helpers; changing `sound.Engine`/`Tape.configure`
  itself to be f32-only remains future cleanup.
