# Steps 5, 7, 8 and 9: `lofi` firmware with pad, keys, grain, MIDI, bed and USB

Status: implemented and verified in the emulator (`compat-240`). Not yet run
on hardware. Step 5 (presets, flash store, safe boot, download mode) and
Step 7 (MIDI, chord, hold, drone, bed, GLO) are preserved; Step 8 adds the
`keys` and `grain` engines, engine switching and eight built-in presets per
engine; Step 9 adds composite USB-MIDI + UAC1 24-bit stereo 44.1 kHz USB
audio for the Mac (and emulator capture). Full module/API details are in
[`lofi/README.md`](../../lofi/README.md), [`sound/README.md`](../../sound/README.md)
and [`fw/README.md`](../../fw/README.md). Built-in preset data is now
data-driven from `lofi/presets/**/*.json` (defaults unchanged), with a host
preset tool and live SysEx loading over TRS/USB-MIDI: see
[`presets.md`](presets.md) and `.claude/skills/lofi-presets/SKILL.md`.

## What exists

- `lofi.main.entry` builds with the unchanged toolchain into
  `build/lofi/fw/fw.{elf,bin,fwsc}`:
  `fm1 fw build lofi.main.entry --out build/lofi/fw --fwsc`.
- Three sound engines sharing the 12-voice pool, seven macros and effects
  chain: `pad` (three detuned saws + filter), `keys` (worn electric piano,
  inharmonic bells, tape choir through fixed-point wavetables/FM-like cycles)
  and `grain` (two-grain frozen clouds reading four baked loops from flash),
  plus `bed` (vinyl crackle, rain, hiss, room tone, wind), chorus/tape/reverb,
  44,117.6 Hz, 128-frame ALNK0 halves, single precision only, no allocation
  after init. Engine switching and presets are described below.
- **TRS MIDI in via `fw.midi` (UART1 RX DMA)**:
  - note on/off with running status, velocity-0 note-on = note-off;
  - channel filter set in GLO (0 = OMNI, 1..16);
  - CC 1 = Movement macro, CC 74 = Tone macro, CC 64 = sustain/hold
    (>=64 on, <64 off), CC 120/123 = all sound/notes off (panic);
  - MIDI clock `F8`, Start `FA`, Continue `FB`, Stop `FC`, Reset `FF`
    (panic); lofi live-preset SysEx is parsed by `lofi.core` (see
    [`presets.md`](presets.md)); other SysEx and system common are ignored;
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
  (plus `sound.Bed` and `sound.PadVoice.next`) to keep the existing parity
  hashes byte-identical. `sound.Engine`/`Tape.configure` itself is now
  f32-only and firmware-safe (proven by `sound/check_fw_symbols.sh` with
  `lofi.probe_sound.entry`); simplifying `lofi.core` to call it directly is
  optional future cleanup.


## Step 8: `keys`, `grain`, engine switching and presets

### Engines

- **`keys`** (`sound/keys.blood`): fixed-point table-lookup voices in
  `sound.KeysVoice` (12 fixed slots, 96 bytes each). Three variants, stored
  with the preset and user slot:
  - `EP` (0): warm electric-piano cycle crossfaded to a bright attack cycle,
    plus a 9x tine partial with fast decay and a long body sustain.
  - `BELL` (1): three additive inharmonic partials at ratios 1 / 2.753 / 5.404
    with independent decays.
  - `CHOIR` (2): two detuned readings of a 1024-point "ah" formant wavetable
    with integer-table vibrato.
  `Tone` sets the shared engine low-pass (450 Hz .. ~15 kHz) and EP/bell
  brightness, `Movement` sets choir detune/vibrato and drives the shared
  chorus, Attack/Release are envelopes, and Tape/Space/Bed are the shared
  chain. Tuning from GLO retunes active keys voices.
- **`grain`** (`sound/grain.blood`): each note runs two overlapping
  parabolic-window grains (initial forward + reverse, then deterministic
  seeded respawns with direction/pitch/duration jitter and Hann-like overlap)
  reading the flash sample table with linear interpolation. Four baked
  variants: `VOX`, `STRINGS`, `GLASS`, `AIR`. `Movement` maps to scan speed
  (`m² * 0.30` samples/output), grain length (`0.30 - 0.20 m` s) and shared
  chorus; `Tone` is the shared engine low-pass; Attack/Release are envelopes;
  Tape/Space/Bed are shared. Grains read `sound.GRAIN_SAMPLES` directly from
  flash (.rodata); nothing is copied into RAM.
- **Baked tables**: `sound/grain_data.blood` holds four seamless 8192-sample
  f32 loops at 22,050 Hz (root 49 cycles = 131.8909 Hz, 8-bit quantized
  levels): 4 x 8192 x 4 B = 131,072 B (128 KiB). `sound/keys_data.blood`
  holds the 1024-point sine/choir/EP cycles and 64-step vibrato table:
  16,640 B. Both are generated deterministically by
  `sound/gen_grain_samples.py` and `sound/gen_keys_waves.py` (run with
  `--check` to verify the committed tables).
- **Shared engine state**: `sound.Engine` now carries `keys_voices[12]`,
  `grain_voices[12]`, fixed kind/variant fields and the two one-pole tone
  filter states. `lofi.core` uses the same structs through the local f32-only
  render path (`lofi.fx`/`lofi.math`) to keep parity hashes unchanged; the
  generic `sound` path itself is now f32-only/firmware-safe too (see
  "Single-precision `sound` engine" below). `sound.EngineKind` (`Pad`, `Keys`,
  `Grain`) and helpers `engine_kind_index/of/name` are shared by host and
  device.
- **Engine switching**: OCT-/OCT+ cycle engines; switching clears the voice
  pool and input bits, resets the tone filter and loads built-in preset 0 of
  the new engine. Notes never overlap across engines.

### Controls and UI

- Main page shows `ENGINE` + engine name + variant (`EP`/`BELL`/`CHOIR`,
  `VOX`/`STRINGS`/`GLASS`/`AIR`) under the preset name. `P<slot>/<count>`
  counts 8 built-ins plus matching user presets for the current engine.
- OCT- (control 0) / OCT+ (control 1) switch engine; status shows
  `ENGINE: PAD/KEYS/GRAIN`. EDIT still opens preset browse and steps within
  the current engine. All existing note keys, encoders 0..6, FX/SEL/ENV/LFO/
  GLO/HOME/SAVE/ARP/SEQ/PLAY/REC, MIDI, pad learn, hold/chord/drone behavior
  is preserved.
- Engine diagnostics: `DIAG_ENGINE` at `0x01C55488` (0 pad, 1 keys, 2 grain)
  and `DIAG_VARIANT` at `0x01C5548C` (extended diagnostics to 36 words / 144
  bytes; existing 34-word reads remain valid).

### Presets and flash format

- 24 built-in presets: 8 per engine, selected by `preset_index` 0..7 within
  the current engine. Pad 0..3 keep their original names/macros/dry flags
  (`WARM PAD`, `TAPE PAD`, `DRY INIT`, `DEEP SPACE`) plus `SOFT STRINGS`,
  `PWM MOTION`, `TAPE STORM`, `HOLLOW DRIFT`.
- Keys: `WARM EP`, `TINE EP`, `WORN RHODES` (EP), `BELL KEYS`, `GLASS BELL`,
  `MUSIC BOX` (BELL), `TAPE CHOIR`, `VOX DREAM` (CHOIR).
- Grain: `CLOUD CHOIR` (VOX), `FROZEN STRINGS` (STRINGS), `GLASS CLOUD`
  (GLASS), `SMEARED CHORD` (VOX), `TAPE ANGELS` (AIR), `GRAIN HARP`
  (STRINGS), `REVERSE BELLS` (GLASS), `DUST CHOIR` (AIR).
- 16 user slots at preset indices 8..23 store macros, dry, engine and variant.
  Per-engine browsing/counting skips user slots belonging to other engines;
  applying a user preset from another engine switches to that engine.
- `fw.store` keeps header version 1 and payload magic `LPB1`/32-byte records:
  preset flags bits 2..3 now hold engine (0..2), byte 31 (previously
  reserved-zero) holds variant (0..7). Old records decode as engine 0 (pad),
  variant 0, so existing flash banks load unchanged; reserved bits, engine 3
  and variant >7 are rejected. Unit tests cover old and new records and
  corruption; `emulator_step5_check.sh` save/flash-cut checks still pass
  (user preset index is now 8 and built-in+user count 9 instead of 4/5).
  Step 8 check also saves a keys BELL preset to USER 01 with engine=1,
  variant=1.

### Host renderer

`lofi_render` adds script events `B:engine:pad|keys|grain` (or 0|1|2),
`B:preset:0..7` and `B:variant:0..7`; all existing events are unchanged and
the default parity script still produces the original 105-block WAV.

### Step 8 verification

Run in the dev shell with release emulator `/tmp/fm1-step8`:

```sh
nix develop -c blood build emulator.main --release -o /tmp/fm1-step8
nix develop -c env FM1=/tmp/fm1-step8 sh lofi/emulator_step8_check.sh
nix develop -c env SKIP_BUILD=1 FM1=/tmp/fm1-step8 sh lofi/emulator_step5_check.sh
nix develop -c env SKIP_BUILD=1 FM1=/tmp/fm1-step8 sh lofi/emulator_step7_check.sh
python3 sound/gen_grain_samples.py --check
python3 sound/gen_keys_waves.py --check
```

| Check | Result |
| --- | --- |
| Engines/presets/UI | OCT+ -> KEYS WARM EP (preset 0, count 8, status `ENGINE: KEYS`); OCT+ -> GRAIN, 4 EDITs -> preset 4 TAPE ANGELS variant 3 (AIR); screens `step8_keys_ui.png`, `step8_grain_ui.png` |
| Saved keys preset | BELL KEYS saved to USER 01 (`status=7`, `preset=8`, `store_status=2`, `seq=1`, `count=9`, engine=1, variant=1) |
| Keys notes (wet, C4) | EP peak `0.1673`, rms `0.0698`, stereo `0.069`, Goertzel C4 `0.1382` vs E4 `0.0002` / A3 `0.0007`; BELL peak `0.1744`, rms `0.0497`, stereo `0.140`, C4 `0.0745`; CHOIR peak `0.0790`, rms `0.0167`, stereo `0.330`, C4 `0.0216` |
| Grain notes (wet, C4) | VOX peak `0.2284`, rms `0.0501`, stereo `0.107`, C4 `0.0644`; STRINGS peak `0.2297`, rms `0.0393`, C4 `0.0980`; GLASS peak `0.1816`, rms `0.0339`, C4 `0.0480`; AIR peak `0.0888`, rms `0.0136`, stereo `0.470`; all four WAV hashes distinct |
| Worst block keys | BELL 12 voices + 12-key chord + bed 1 + effects: `worst_refill=286,578` cycles = **30.87%** of a 128-frame block at 320 MHz (limit `324,950`), engine `268,385`, dropouts 0, audio peak `0.6272` |
| Worst block grain | Movement 1 + 12 voices + bed 1 + effects: `worst_refill=315,024` cycles = **33.93%** (`324,950` limit), engine `297,152`, dropouts 0, audio peak `0.6448` |
| Worst block pad (Step 7 preserved) | Step 7 check: `worst_refill=305,825` = **32.94%**, dropouts 0, peak `0.5161` |
| App sizes | `.bin` `214,260 B`, `.fwsc` `234,516 B` (limit 400 KiB); `.elf` text `214,244` / data `0` / bss `2,264 B` |
| Samples in image | Grain 4 x 8192 f32 = `131,072 B` (128 KiB) + keys tables `16,640 B` = `147,712 B` in `.rodata` flash, not RAM |
| RAM estimate | entry frame `92,076 B` + `Core.new` transient `98,356 B` = `190,432 B` stack peak, plus ~28 KiB fixed DMA/screen/MIDI/diag = ~`219,104 B` (limit 400 KB); bss `2,264 B`; Core.new runs before audio/screen init and retained safe state is at low RAM `0x01C1F000` |
| ELF symbol check | no double/soft-float helpers (`__adddf3`, `__muldf3`, `__addsf3`, `__fixuns*`, `__floatun*`, `std.f32*`, `__extendsfdf2`, `__truncdfsf2`); no malloc/calloc/realloc/`__blood_wasm_alloc`; runtime `free`/string helper remains linked from the string ABI as in Step 7 |
| Device/host parity | original 105 blocks `79fff44f...` (unchanged); Step 7 226 blocks `3bed1a69...` (unchanged); Step 8 keys 181 blocks `cff751b5...` and grain 181 blocks `c97f160c...`, byte-identical device/host WAVs |
| Host/workspace tests | sound/lofi/lofi_render/fw: 91 tests pass; full workspace `blood test`: 356 passed, 0 failed (keys/grain sound tests, presets/engine switch/script tests, store old/new tests); `blood check` ok, `blood lint sound lofi lofi_render fw` -> 0 findings |

Artifacts under `build/lofi/` (gitignored): `step8_keys_{ep,bell,choir}.wav`,
`step8_grain_{vox,strings,glass,air}.wav`, `step8_worst_{keys,grain}.wav`,
`step8_{keys,grain}_{device,host}_parity.wav`, `step8_keys_ui.png`,
`step8_grain_ui.png`, `step8_syms.txt`, and per-session JSON summaries.

### Step 8 limitations

- Still emulator-verified only; nothing in Step 8 has run on a real FM-1.
  The 128 KiB grain table is read from flash: on hardware, cache misses
  (32 KiB flash cache, ~300 cycles/miss) will add cost beyond the emulator's
  compat-240 instruction count, so hardware profiling is needed before
  trusting the 35% margin (33.93% worst case here). Keys tables (16 KiB) fit
  in cache.
- Engine variants (EP/BELL/CHOIR, VOX/STRINGS/GLASS/AIR) are selected by
  built-in presets and saved with user presets; there is no separate runtime
  variant encoder on GLO/main (the main page shows the current variant).
- Grain loops are short (0.37 s) and periodic by construction; Movement
  controls scan speed, grain length/overlap and chorus, not per-grain
  arpeggiation/pitch sequence. Output is mono per voice into the shared
  stereo chorus/tape/reverb chain.
- Old flash banks decode as pad/variant 0 and load unchanged; older firmware
  (before Step 8) rejects payload records with non-zero engine bits/variant
  byte, which is safe (it treats the bank as empty). No new magic/version
  bump was needed.
- Step 8 presets are fixed built-ins; editing macros/variant and saving goes
  through the existing 16 user slots (engine/variant stored). Pad/keys/grain
  presets share the same seven macro knobs.

### Single-precision `sound` engine on firmware (workaround resolved)

The generic `sound` package no longer needs the local `lofi.fx`/`lofi.math`
workaround to link cleanly on `pi32v2`:

- Replaced `std.f32.exp` (`Tape.configure`) and `std.f32.exp2`
  (`note_to_hz`, `PadVoice.set_tone`, `engine_tone_alpha`) with deterministic
  table-based `sound.exp2_f32` (pure f32, clamped `[-16, 16]`, ~1e-5 relative
  error).
- `sound.effects.read_ring` now uses `u32` delay conversions and ring indices
  (removes `__fixunssfdi`/`__floatundisf`); the chorus tap loop uses a `u32`
  counter (removes `u64->f32` `__floatundisf`).
- Non-test `sound/*.blood` has no `f64` and no allocation path; remaining
  `std.f32.is_finite`/`max`/`min`/`floor` lower inline without helpers.

Evidence (`sound/check_fw_symbols.sh` with release `/tmp/fm1-sound` built from
this tree):

- `lofi/probe_sound.blood` (`lofi.probe_sound.entry`) instantiates
  `sound.Engine`, configures repeatable config, all seven macros, all bed
  kinds, pad/keys (EP/BELL/CHOIR), grain (VOX/STRINGS/GLASS/AIR), timestamped
  `Clock`/`NoteOn`/`NoteOff`/`Macro` events and dry/wet, rendering 128-frame
  blocks as two 64-frame halves. It completed 3,840 frames and wrote PCM
  checksums at `0x01C5F000`: `pad=3b86d5ce`, `keys=cdcf3245`,
  `grain=7b48d47a`, `bed=11d20f34` (`active_voices=6`).
- `pi32v2-nm` on both `lofi.probe_sound.elf` and the existing
  `fw.demo_sound_pad.elf` (which directly uses `sound.Engine`) finds no
  double/soft-float helpers (`__adddf3`, `__muldf3`, `__subdf3`, `__divdf3`,
  `__addsf3`, `__mulsf3`, `__divsf3`, `__extendsfdf2`, `__truncdfsf2`,
  `__fix*`, `__float*`, `__*sf2`, `std.f32*`) and no allocator/cleanup symbols
  (`malloc`, `calloc`, `realloc`, `free`, `__blood_wasm_alloc`,
  `__blood_wasm_free`, `__blood_arena_foreign_exit`, `__blood_arena_restore`).
- `lofi` keeps its local `lofi.fx`/`lofi.math` path unchanged; the fresh
  lofi firmware ELF still has no helper symbols and Step 5/7/8 parity hashes
  are unchanged: `79fff44f...` (105 blocks), `3bed1a69...` (226),
  `cff751b5...` / `c97f160c...` (181 each). Host `sound` tests include
  `exp2_f32` reference/edge values, u32 ring interpolation and tape cutoff
  `lp_alpha` values; `blood test sound lofi lofi_render` passes (73 tests).


## Step 9: USB MIDI + USB audio

### What exists

- **`fw/usb`** (`fw/usb.blood`, only `fw.mmio`, no allocation, const tables):
  - MUSB FS device init at `0x11800`: pull-up pinmux `0x51000` bit 6,
    CON0 ON + SIE out of reset, EP0 buffer/endpoints, EP1 bulk MIDI IN/OUT,
    EP2 isochronous IN (`TXCSR2=0x40`), SIE indexed reads/writes, SOF polling.
  - Fixed descriptors: device VID `0x1209` / PID `0x4C4F` (pid.codes
    identity, not stock `FM-1_901`), strings `FM-1` / `FM-1 LOFI` /
    `LOFI-0001`; configuration 1 (159 bytes) with interface 0 AudioControl
    (AC header, USB-streaming input terminal 2 ch L/R, speaker output),
    interface 1 AudioStreaming alt 0 idle / alt 1 with PCM format type I
    (2 ch, 3-byte subframe, 24-bit, 44,100 Hz) and asynchronous isochronous
    IN endpoint `0x82` (`wMaxPacketSize=270`, `bInterval=1`), interface 2
    MIDIStreaming with embedded jacks and bulk OUT `0x01` / bulk IN `0x81`
    (64-byte packets).
  - Standard control requests: `GET_DESCRIPTOR` (device/configuration/
    strings 0..3, multi-packet control IN), `SET_ADDRESS` (FADDR applied
    after status), `SET_CONFIGURATION`, `GET_CONFIGURATION`, `GET_STATUS`,
    `SET_INTERFACE`/`GET_INTERFACE` (audio alt 0/1); UAC1 sampling frequency
    `SET_CUR` (class OUT 3-byte data) and `GET_CUR`/`MIN`/`MAX`/`RES`
    returning 44,100; unknown requests stall EP0; USB bus reset
    reconfigures endpoints and clears streaming state.
  - USB-MIDI OUT packets unpacked by CIN into a 256-byte ring
    (`Usb.pop_midi_byte`), drained by lofi at the same 128-frame block
    boundaries as TRS MIDI and fed to `Core.midi_byte` (same channel filter,
    notes, CC1/74/64/120/123, clock/transport). `Usb.send_midi_packet` API queues one 4-byte packet on bulk IN (not used
    by lofi).
  - USB audio: `write_half` writes the same 24-bit L/R words to the ALNK0
    DMA buffer and (when armed) packs them into 8-byte FIFO slots at
    `0x01C58000` (1,600 frames = 36 ms, 6 packed little-endian 24-bit bytes
    each, no extra float conversion). `service_audio` sends 44 or 45 frames
    per 1 ms packet using a slip accumulator (`acc += 441176` in
    1/10000-frame units; frames = `acc/10000`, remainder kept): 44 frames
    normally, 45 about every 8.5 ms (1,176 extras per 10 s = 44,117.6 Hz
    average). Underruns insert silence and count frames; overruns drop oldest
    frames and count frames. Host waits 15 ms after SET_CONFIGURATION so
    ~20 ms prefills the FIFO; streaming holds ~1,050 frames buffered.
  - `Usb.status` exposes configured/streaming, sample rate, MIDI bytes,
    audio frames, extra 45-frame packets (`slip`), overruns, underruns, FIFO
    depth and control request count; `Usb.poll` only does SIE work on a SOF
    pending frame and is cheap otherwise.
- **Split render for USB service**: `lofi.core` renders a 128-frame block as
  `render_block_front` (samples 0..63) and `render_block_back` (64..127 +
  scope/peak/blocks, bit-identical to `render_block`, host-tested).
  `lofi.main` calls `Usb.poll()` between the two halves and between screen
  chunks, so a worst 12-voice block (1.3 ms at compat-240) cannot miss two
  1 ms USB host frames. Worst grain block under active USB audio has 0
  host underruns/errors and 0 FIFO overruns/underruns.
- **lofi integration**: `Usb.new()`/`init()` after TRS MIDI init (not in
  safe/download screens); `poll_midi` also drains USB-MIDI bytes; normal
  controls/SAVE/safe/GLO/hold/chord/drone/engines/parity are unchanged
  (Step 5/7/8 WAV hashes identical). Main publishes 12 new diagnostic words
  at `0x01C55490..0x01C554BC` (48 words total, read 192 bytes) and mirrors
  status into `Core.usb`; GLO footer draws `USB ON/OFF A Fnnnnnn RXnnnn TXnnn
  OVnn SLnn` (configured, streaming, audio frames, MIDI RX/TX bytes,
  overruns, slip; OV red if overruns or underruns).
- **Emulator USB host model** (`chip/usb.blood`, `chip/state.blood`):
  parses composite configs (MIDI bulk endpoints, UAC1 AC/AS alt setting,
  format type I channels/subframe/bits/rate, iso IN endpoint maxpacket);
  fetches manufacturer/product/serial strings if indices are nonzero; issues
  UAC1 SET_CUR rate 44100, GET_CUR, SET_INTERFACE alt 1 after SET_CONFIG;
  polls iso IN each 1 ms frame when streaming; captures device->host 24-bit
  PCM into a bounded 65,520-byte ring (10,920 stereo frames = 0.2476 s,
  multiple of 6 bytes), tracks polls/packets/frames/bytes, per-channel 24-bit
  peaks, underruns (empty/NAK polls) and packet errors, MIDI in/out bytes,
  and serializes all new fields/ring in snapshots. Old MIDI-only descriptors
  keep original enumeration behavior; compat mode still detaches USB.
- **CLI / session state**: `fm1 state --json` adds `usb_manufacturer`,
  `usb_serial`, `usb_midi_in_ep/out_ep/bytes`, `usb_audio_present/iface/ep/
  alt/rate/channels/bits/polls/packets/frames/bytes/underruns/errors/
  peak_l/peak_r/ring_bytes`. New `fm1 usb [--session S] [--wav PATH] [--json]`
  reports enumeration/strings/endpoints, MIDI out/in packets/bytes and
  captured device->host MIDI hex (`midi_captured_hex`), UAC1 counters/peaks/
  ring frames, and writes the ring as 16-bit stereo 44.1 kHz WAV (bounded,
  last 10,920 frames). MCP `state` returns the same extended StateOpResult.

### Step 9 verification

`lofi/emulator_step9_check.sh` (FM1=/tmp/fm1-usb) checks:

| Check | Result |
| --- | --- |
| Enumeration | `configured=true`, `failed=false`, VID `0x1209`/PID `0x4C4F`, `FM-1` / `FM-1 LOFI` / `LOFI-0001`, MIDI `0x81`/`0x01`, audio iface 1 alt 1 EP `0x82` maxp 270 2 ch 24-bit 44,100 Hz; 112 polls / 4,941 frames at 280 ms, 0 underruns/errors; `usb_flags=15`, `usb_ctrl=13`; GLO screen `step9_glo_usb.png` |
| USB-MIDI note/off from host | host packet `[09 90 3C 64]` -> `last_note=60 held=1 voices=1 midi_bytes=3`, USB RX 3 B/1 pkt, host out 1 pkt/4 B; USB ring WAV and line-out WAV C4 dominant (line-out peak L `0.2326`/R `0.1907`, stereo `0.163`, C4 `0.0879` vs E4 `0.0002`/A3 `0.0004`); note-off `[08 80 3C 00]` -> `held=0`, RX 6 B/2 pkt, out 2 pkt/8 B |
| TRS coexistence | UART1 C4 still works (`last_note=60 held=1 voices=1 midi_bytes=3`), line-out WAV C4 dominant (C4 `0.1047`, stereo `0.187`), USB audio concurrently streaming (30,088 frames, 0 underruns/errors) |
| 10 s USB audio stream | 10 x 1000 ms runs: 9,832 polls/packets, **433,764 frames** = floor(441176*9832/10000) exact, 44.1176 frames/ms, host underruns 0 errors 0, peaks L `1,951,309`/R `1,689,705` (raw 24-bit); firmware diag `usb_frames=433,631`, `usb_packets=9,829`, `usb_slip=1,155`, `usb_overruns=0`, `usb_underruns=0`, `usb_fifo=1,057`; line-out dropouts 0, halves 3,445, peak `0.2326`; USB WAV last 10,920 frames peak L `0.1774`/R `0.1831`, rms `0.0641/0.0706`, stereo `0.137`, C4 `0.0856` vs E4 `0.0001`/A3 `0.0003`, SHA-256 `478b92e5e982aa53c58052953d4856c241f58de84a35a42d1acbba485067088b`; wall time **137 s** (compat-240) |
| Worst block + USB | grain Movement 1 + 12 voices + bed + effects: `worst_refill=321,704` cycles = **34.65%** at 320 MHz (limit 324,950), `worst_engine=300,835`, 932 polls/packets, 0 underruns/errors/overruns; pad 12-key drone+bed worst 315,426 (33.97%) |
| Budgets | `.bin` 220,340 B / `.fwsc` 238,612 B (<=400 KiB); no double/soft-float (`__adddf3`, `__muldf3`, `__addsf3`, `__fixuns*`, `__floatun*`, `std.f32`, `__extendsfdf2`, `__truncdfsf2`) or allocator symbols; stack entry 92,380 B + Core.new 98,356 B + ~28 KiB fixed = ~219,408 B (<=400 KB) |
| Parity | Step 5 105 blocks `79fff44f24bb39d7c128ff3435b6693f8967e363eb30f7d00dc2a96b8b41eb02`; Step 7 226 blocks `3bed1a6915a66df0e9db04b5fa28030527843c9eb695dd50562636ac7d6af8fb`; Step 8 keys 181 blocks `cff751b590c1f227823c6aca08a69d982962d7170285a1bc8f6d7752b52fab1e`, grain 181 blocks `c97f160c756b5599176ef57f5dd1b1df05d19d0ac4187030c9363058e4943e3c` — all unchanged, byte-identical |
| Host tests | `fw/usb.blood`: descriptor consistency, MIDI CIN lengths, slip cadence (441,176 frames/10,000 ms, 1,176 extras, first extra index 9). `chip/usb_tests.blood`: composite enumeration/strings/UAC1 rate set/get/iso capture/peaks/ring/MIDI both ways. `emulator/usb_tests.blood`: state JSON fields and `fm1 usb` WAV/capture. `lofi/step9_tests.blood`: UsbStatus defaults/reset, front/back split render bit equality with scenes/MIDI, USB-MIDI bytes through channel/clock/panic parser. `blood check` ok; `blood lint fw lofi chip emulator` 0 findings |

Artifacts under `build/lofi/` (gitignored): `step9_enum_usb.json/wav`,
`step9_enum_state.json`, `step9_glo_usb.png`, `step9_usb_midi*.json/wav`,
`step9_usb_midi_audio.wav`, `step9_trs_*`, `step9_usb_audio.json/wav`,
`step9_usb_audio_out.wav`, `step9_usb_audio_state.json`, `step9_worst_usb.*`,
`step9_syms.txt`.

### Step 9 limits / remaining gaps

- Nothing has been tried on a real Mac or FM-1. Descriptor set is UAC1
  (class 0 composite, 3 interfaces, no IAD, no explicit feedback endpoint,
  asynchronous iso IN with 44/45 frames) and USB MIDI 1.0 with embedded
  jacks. Real macOS USB audio/MIDI class drivers may still require tweaks
  (e.g. IAD, endpoint feedback, string indices/language, alt-setting
  transition timing, or UAC2); that needs a laptop+unit session.
- The 10-minute Mac recording in the plan's definition of done needs real
  hardware. Emulator verification is 10 s (433,764 frames, wall 137 s, 0
  dropouts/overruns/underruns) and a 1,500 ms shorter run with parity.
- Emulator MUSB host/device model is deterministic byte-map level, not real
  FIFO/DMA timing: SIE accesses cost `hz/1MHz` cycles, endpoint TXMAXP is
  modeled 8-bit while the descriptor advertises 270, iso polling is one
  packet per 1 ms frame, and host waits 15 ms before alt-setting. Real
  hardware ISR scheduling/FIFO double-buffering and D+ pull-up timing are
  unverified; the split 64-frame render keeps USB service intervals <1 ms
  in the emulator, but a real 360/320 MHz main loop may need the USB service
  in the audio interrupt or a smaller render slice.
- The emulator audio capture ring is bounded (65,520 B = 10,920 stereo 24-bit
  frames ~0.25 s); CLI WAV converts this ring to 16-bit stereo 44.1 kHz while
  counters (frames/polls/bytes/peaks) cover the whole run. USB-MIDI TX from
  lofi is API-only; USB audio is device->host playback only; no USB host
  mode or MIDI-out jack. USB audio is off in safe/download screens and SAVE's
  muted flash erase can drain the 36 ms FIFO only if the host is streaming
  during a save (save is only armed when silent; 18 ms erase fits in ~20 ms
  prefill, hardware timing still to check).

## Custom presets and live SysEx (data-driven presets)

Built-in presets are generated from `lofi/presets/{pad,keys,grain}/*.json`
plus optional `lofi/presets/custom/*.json` (appended after the 8 defaults of
their engine) by `python3 tools/gen_lofi_presets.py --write` into
`lofi/preset_data.blood` (`--check` verifies the committed table). The default
24 presets keep their names, values, order, variants and dry flags; user slots
remain at indices `COUNT..COUNT+15` (`COUNT = MAX_PER_ENGINE`, 8 by default;
custom presets raise the base to the largest per-engine count). `lofi.preset`
now provides `count_of(engine)` and quantize helpers and reads the generated
tables.

Host tool (`lofi_render/preset.blood`, package entry unchanged for
`lofi_render.main`):

```sh
blood run lofi_render.preset.main -- list|show|new|validate|render|sysex ...
```

- `list`/`show`/`new`/`validate` manage JSON definitions with strict schema,
  range, duplicate and engine-vs-directory validation (`--json`, exit 1 on
  invalid, 2 on usage).
- `render FILE|NAME --out WAV [--seconds N] [--script ...] [--dry]` uses the
  same deterministic `lofi.core.Core`/WAV path as parity rendering.
- `sysex FILE|NAME [--slot N] [--json]` emits lowercase hex ready for
  `fm1 input ... "100:m<HEX>"` (TRS) or `"100:u<HEX>"` (USB-MIDI).

Live SysEx protocol (7-bit, `F0 7D 4C 4F 46 49 ... F7`, 48 bytes load / 49
bytes load+store): command `0x01` loads engine, variant, dry, 16-byte ASCII
name and 7 macros (u16 fixed point packed 3×7-bit) into the running Core;
command `0x03` also sets a slot override `0x00..0x0F` and requests the
existing idle-gated `fw.store` save (`SAVE: WAIT` -> `SAVE: OK`, ALNK muted,
two-copy CRC flash) into that user slot while the source stays live until
committed. `Core.midi_byte` assembles SysEx for both TRS (`fw.midi` UART1) and
USB-MIDI (`fw.usb` now handles CIN 4/5/6/7 into the same raw MIDI ring).
Malformed, truncated, oversized or non-lofi SysEx is ignored; realtime bytes
inside SysEx pass through. Live load is RAM-only, sets status 25
(`PRESET: LIVE`), shows `LIVE` on the main page, and stores the 16-byte name
in `Core.live_name`; diagnostics now publish 53 words (212 bytes) at
`0x01C55400`: word 48 = live flag, words 49..52 = packed live name, original
48 words unchanged.

Emulator verification: `lofi/emulator_preset_check.sh` (generator + Python
tests, host tool, TRS live load, USB live load + store to slot 3 and
reselect, temporary custom firmware bake with keys count 9 selected by EDIT
and WAV checks, sizes/symbols). `lofi/preset_sysex.blood` and
`lofi/preset_tests.blood` add pure encode/decode/parser/live-load/store/
malformed/limit tests; `tools/test_gen_lofi_presets.py` tests generator
merge/validation; `lofi_render/preset_model.blood` tests JSON/strict
validation/round-trip. Current default build after the feature: `.bin`
220,988 B, `.fwsc` 242,708 B, stack estimate ~219.5 KiB, no double/soft-float
or allocator symbols. `blood test lofi lofi_render fw` passes; Step 5/7/8/9
emulator checks and Step 5/7/8 parity hashes remain unchanged
(`79fff44f...`/105 blocks, `3bed1a69...`/226, `cff751b5...`/`c97f160c...`/181).
Full schema, protocol, recipes and limitations: [`presets.md`](presets.md).
