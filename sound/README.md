# `sound`: pure Blood synthesis and effects

Step 1 of the custom firmware plan ([`docs/firmware/README.md`](../docs/firmware/README.md)).
`caps: []`, single-precision `f32` only (no `f64`), deterministic, no
allocation after `Engine.init`, and no hardware access. The same package runs
on the host and links cleanly into FM-1 firmware with no double/soft-float or
allocator helpers (verified by `check_fw_symbols.sh` on `pi32v2`).

## Layout

| File | Holds |
| --- | --- |
| `types.blood` | `Event`, `EventKind`, `Config`, seven macro indices, `DEFAULT_MACROS` |
| `dsp.blood` | `clamp`, finite sanitizing, deterministic table-based `exp2_f32`, `soft_sat` / `soft_limit`, cheap LFO sine, polyBLEP saw/pulse, note-to-Hz, seeded RNG and phase derivation |
| `pool.blood` | host-owned `VoicePool` (12 slots), deterministic allocation and oldest-voice stealing |
| `pad.blood` | `PadVoice`: three detuned band-limited saws, resonant TPT low-pass, slow ADSR envelope |
| `keys.blood` | `KeysVoice`: fixed-point wavetable electric piano (EP), inharmonic additive bells (BELL) and detuned formant-table tape choir (CHOIR) |
| `keys_data.blood` | Generated flash tables: 1024-point sine/choir/EP cycles and 64-step vibrato table (from `gen_keys_waves.py`) |
| `grain.blood` | `GrainVoice`: two overlapping windowed grains per note reading flash loops forward/reverse with seeded respawns |
| `grain_data.blood` | Generated flash loops: four seamless 8192-sample f32 loops VOX/STRINGS/GLASS/AIR (from `gen_grain_samples.py`) |
| `gen_grain_samples.py`, `gen_keys_waves.py` | Deterministic generators for the baked tables (`--check` verifies committed output) |
| `effects.blood` | `Chorus` (three-phase stereo), `Tape` (drive, wow, flutter, low-pass, hiss), `Reverb` (four delay lines, 64 KiB); pure-f32 table `exp2` cutoff and `u32` ring indices |
| `engine.blood` | `Engine` interface, timestamped event queue, musical position, dry bypass, output limiter |
| `bed.blood` | `Bed` noise/texture source: VINYL, RAIN, HISS, ROOM, WIND; seeded xorshift32, fixed state, wet-only |
| `check_fw_symbols.sh` | Builds `lofi.probe_sound.entry` + `fw.demo_sound_pad.entry` with `fm1 fw build`, checks linked `pi32v2` ELF symbols, and runs the probe in the emulator |

## API

```blood
let e = sound.Engine.new()
e.init(sound.Config { sample_rate: 44117.6f32, repeatable: false, seed: 0x9E3779B97F4A7C15u64 })
e.set_kind(.Keys) // or .Pad (default) / .Grain
e.set_variant(sound.KEYS_EP) // keys 0..2, grain 0..3
let _ = e.push_event(sound.Event.note_on(sample, bar, beat, 60u8))
let _ = e.push_event(sound.Event.macro(sample, bar, beat, sound.MACRO_TAPE, 0.6f32))
let _ = e.push_event(sound.Event.note_off(sample, bar, beat, 60u8))
let _ = e.set_macro(sound.MACRO_SPACE, 0.5f32)
let frames = e.render(mut left_block, mut right_block) // stereo f32 slices, equal lengths
```

- **Events**: `Event { sample: u64, bar: u32, beat: f32, kind }`. `EventKind`
  is `NoteOn { note }`, `NoteOff { note }`, `Macro { index, value }` or
  `Clock { bpm }`. Events are queued into a fixed 64-entry queue sorted stably
  by sample timestamp and applied sample-accurately inside `render`.
  `bar`/`beat` set the musical position when an event is applied; between
  events the position advances from `bpm` (default 120, 4/4), and `Clock`
  changes tempo. `push_event` returns false if the queue is full.
- **Voice pool**: `Engine.pool` is a standalone `VoicePool` with 12
  `VoiceSlot`s (`Free`, `Held`, `Release`). Allocation picks the lowest free
  slot; when all are occupied it steals the oldest voice (smallest serial,
  ties by index), increments `pool.stolen`, and returns `(slot, stolen)`.
  `note_off(note)` switches every held slot with that note to `Release` and
  voices are marked `Free` when their envelope finishes. The pool carries no
  sound state so later engines can share it.
- **Engine methods**: `new`, `init`, `note_on(note) -> slot`, `note_off(note)`
  (number released), `set_macro(index, value)`, `macro(index)`, `set_dry(bool)`,
  `push_event`, `render(left, right) -> frames`, `voice_count`, `held_count`.
  Direct `note_on`/`note_off`/`set_macro` act at the current sample time.
- **Fixed velocity**: keys have no velocity sensor; `NoteOn` carries no
  velocity and voices use `FIXED_VELOCITY = 0.85`.
- **Engine kind/variant**: `sound.EngineKind` (`Pad`, `Keys`, `Grain`) with
  `ENGINE_PAD/KEYS/GRAIN/COUNT`, `engine_kind_index/of/name`;
  `Engine.kind`/`Engine.variant` and `Engine.set_kind`/`set_variant` reset the
  voice arrays/pool on switch. `Engine.note_on`/`note_off`/`render` dispatch
  by kind; keys/grain share the same stereo effects chain and bed. Keys and
  grain pass through the shared two-pole engine tone low-pass
  (`Engine.tone_alpha`, updated by the Tone macro).
- **Macros** (0..7): `Tone` (pad filter cutoff), `Movement` (chorus depth,
  rate and mix), `Attack`, `Release`, `Tape` (drive/wow/flutter/low-pass/hiss),
  `Space` (reverb mix and decay), `Bed` (bed noise level; 0 is silent/free).
  Values clamp to `0..1`.
- **Repeatable mode**: off by default. With `repeatable: false`, oscillator
  phases and hiss come from a free-running deterministic RNG stream, so retakes
  drift. With `repeatable: true`, every `note_on` derives the three oscillator
  phases from `seed` and the note, and resets chorus/wow/flutter phases and
  hiss noise from `seed`, so the same note retake and the same event timeline
  render bit-for-bit identically.
- **Dry bypass**: `set_dry(true)` routes the pad straight to the output,
  skipping chorus, tape, reverb and bed (mono L == R, no hiss or reverb tail)
  for clean sampling into the MPC.
- **Output**: finite sanitizing, soft rational saturation, final soft limiter
  to `[-1, 1]`. No output can be NaN or exceed full scale.

## Sound design

- **`pad`**: per voice three saws at -8 / 0 / +8 cents with polyBLEP
  band-limiting, mixed through a resonant TPT state-variable low-pass
  (`Q ≈ 1.6`, cutoff from the Tone macro with gentle high-note tracking), and
  a linear slow attack / 0.9 s decay to 0.82 sustain / release envelope.
  Attack maps to 0.04–1.84 s, release to 0.08–4.58 s. Each voice costs 64 bytes
  and up to 12 run in parallel.
- **`keys`**: fixed 12-voice pool. `KEYS_EP` (0) crossfades a warm electric
  piano cycle to a bright FM-like attack cycle while a 9x sine tine partial
  decays fast (1.15 s body decay to 0.30 sustain); `KEYS_BELL` (1) sums three
  inharmonic partials (1 / 2.753 / 5.404) with separate decays and a 2.6 s
  main decay to zero; `KEYS_CHOIR` (2) reads a detuned 1024-point formant
  "ah" cycle pair with integer-table vibrato and 0.40 s decay to 0.88 sustain.
  Phases are 32-bit fixed point, table lookups avoid per-sample float->int
  conversions, and `Tone` maps to the engine low-pass (450 Hz..~15 kHz) plus
  EP/bell brightness; `Movement` sets choir detune/vibrato and the shared
  chorus; Attack maps 0.002–1.0 s (choir 0.025–1.7 s), Release 0.06–4.2 s.
  Generators build `keys_data.blood`: 1024-entry sine, 64-entry vibrato,
  formant choir and EP warm/bright cycles (16,640 B flash).
- **`grain`**: fixed 12-voice pool, two parabolic-window grains per voice
  (initial forward + reverse, then seeded deterministic respawns with
  direction/pitch/duration jitter). Reads four baked seamless f32 loops from
  flash (`GRAIN_SAMPLES`, 4 x 8192 at 22,050 Hz, root 49 cycles, 131,072 B)
  with 16.16 fixed-point positions, linear interpolation and no RAM sample
  copy. `Movement` maps to scan speed (`m² * 0.30` samples/output), grain
  length (`0.30 - 0.20 m` s) and shared chorus; `Tone` is the engine LP;
  Attack 0.006–1.5 s, Release 0.08–4.5 s. Seed comes from the engine RNG (or
  `mix64(seed ^ note ^ constant)` in repeatable mode).
- **`Chorus`**: stereo three-tap (0/120/240°) dual-LFO (slow + fast) modulated
  delay with fractional linear interpolation. Fixed 2 × 1024 `f32` delay lines
  (8 KiB). `Movement` controls mix, both depths and LFO rates.
- **`Tape`**: soft drive/saturation, correlated stereo wow (0.55 Hz) plus two
  flutter LFOs (6.1 / 10.7 Hz) on a modulated fractional delay, two cascaded
  one-pole low-pass filters per channel, and deterministic stereo hiss. Fixed
  2 × 1024 `f32` delay lines (8 KiB). `Tape` controls drive, modulation depth,
  cutoff (roughly 13.5 kHz down to 2.9 kHz) and hiss.
- **`Reverb`**: four fixed 4096-sample delay lines (64 KiB total) in a 4×4
  Hadamard feedback delay network with per-line one-pole damping, stereo input
  injection and stereo output. Line lengths 1931/2417/3163/4027 samples
  (43.8/54.8/71.7/91.3 ms at 44.1 kHz). `Space` controls wet mix and decay
  (RT60 roughly 2–4 s), output is summed with tape dry.
- **Deterministic single-precision math**: `dsp.exp2_f32` is a 65-entry
  `2^(i/64)` table with linear interpolation and exact power-of-two scaling
  (clamped to `[-16, 16]`, relative error ~1e-5). It replaces
  `std.f32.exp2`/`exp` in note/pad/engine/tape tuning and has no f64 slow
  path. Delay ring interpolation converts `delay` with `f32.to_u32()` and uses
  `u32` indices; the chorus tap loop uses a `u32` counter so no
  `f32<->u64` compiler-rt helpers (`__fixunssfdi`, `__floatundisf`) or
  double-precision helpers are linked.

## Host renderer

`sound_render/` is a small host-only program (`caps: [.Fs, .Stdio, .Env]`,
depends on `sound`) that renders the four-chord demo (Dm9 – Bbmaj7 – Gm7 –
C6/9, 4 s per chord plus a 1.2 s tail and 0.45 s fade) as 16-bit stereo PCM
WAV, wet and dry, and prints metrics.

```sh
# from the repository root, inside nix develop
blood run sound_render.main -- --out build/sound --rate 44100
blood run sound_render.main -- --out build/sound --rate 44117.6
```

WAV headers use a 32-bit integer sample rate. `--rate 44100` writes exact
44,100 Hz headers. `--rate 44117.6` runs the engine at the FM-1's 44,117.6 Hz
(24 MHz / 544) and writes header rate 44,118 (nearest integer; playback
difference is 0.001%). Outputs under `build/sound/` (gitignored):

- `build/sound/pad_four_chords_44100.wav` (wet) and
  `build/sound/pad_four_chords_44100_dry.wav` (dry)
- `build/sound/pad_four_chords_44118.wav` (wet at 44,117.6 Hz engine rate)
  and `build/sound/pad_four_chords_44118_dry.wav`

Metrics from the current render (engine metrics before WAV quantization):

| File | Frames | Duration | Peak | RMS | Stereo width (diff/rms) | Non-silent |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `pad_four_chords_44100.wav` | 758,520 | 17.2 s | 0.5217 (-5.65 dBFS) | 0.1167 (-18.66 dBFS) | 0.333 | 99.996% |
| `pad_four_chords_44100_dry.wav` | 758,520 | 17.2 s | 0.5968 (-4.48 dBFS) | 0.1261 (-17.99 dBFS) | 0.0 (mono) | 99.98% |
| `pad_four_chords_44118.wav` | 758,821 | 17.2 s | 0.5158 (-5.75 dBFS) | 0.1170 (-18.64 dBFS) | 0.332 | 99.996% |
| `pad_four_chords_44118_dry.wav` | 758,821 | 17.2 s | 0.5985 (-4.46 dBFS) | 0.1262 (-17.98 dBFS) | 0.0 (mono) | 99.98% |

## Budgets and estimates

These are estimates from the source, **not measurements on the FM-1**. No
cycle counts were measured in the emulator for step 1; step 2/4 must measure
the linked firmware.

| Resource | Estimate | Budget / note |
| --- | --- | --- |
| Reverb delay lines | 4 × 4096 × 4 B = **65,536 B (64 KiB)** | ~64 KB target, fixed arrays |
| Chorus delay lines | 2 × 1024 × 4 B = 8,192 B (8 KiB) | fixed arrays |
| Tape delay lines | 2 × 1024 × 4 B = 8,192 B (8 KiB) | fixed arrays |
| `Engine` state | **about 96 KiB** (80 KiB delay lines + voices 768 B + pool ~0.4 KiB + 64 events ~2 KiB + scalar/effect state ~1.5 KiB) | 400 KB RAM limit including stacks and delay lines; leaves >300 KB. Place `Engine` in static/BSS on device (95 KiB stack local is for host only) |
| Heap allocation after `init` | **0 bytes** | Budget: none after startup |
| Double/soft-float helpers | **0**: `sound/` non-test sources are `f32`/integer only; `exp2_f32` replaces `std.f32.exp2`/`exp`; delay indices and chorus taps are `u32`; verified in the linked `pi32v2` ELF by `check_fw_symbols.sh` | Budget: none in linked program (no `__*df*`/`__*sf*`, `std.f32` helpers or allocator symbols) |
| Worst 12-voice block, estimated | **~85–110k instructions per 64 frames** (~18–24% of a 64-frame block at 320 MHz) | 35% budget = ~162k instructions at 320 MHz (~464k cycles/64 frames), so roughly 1.5–1.9× headroom; near the ~77.5k trial target |

Breakdown of the estimate per 64 frames (12 active voices): pad voices
~65–78k (three polyBLEP saws + TPT filter + envelope per sample), chorus
~5–8k, tape ~8–11k, reverb ~6–9k, event/output ~1–2k. The pad and shared
effects are in the same order as the trial measurements in
`docs/firmware/README.md` (5,259 instr per voice + 6,126 tape + 8,243 reverb
= ~77.5k), with the extra three-phase chorus and stereo bookkeeping costing
more. Costs can be reduced later by branchless polyBLEP, SIMD for the four
reverb lines, or fewer active voices; real hardware is slower than the
emulator's one-cycle-per-instruction count, so measure in step 4 before
deciding.

## Tests

`blood test sound` / `blood test sound_render` cover:

- `dsp_tests.blood`: clamp/finite/soft limiter, `exp2_f32` reference values
  and edge cases, LFO, polyBLEP, note Hz, RNG, seed phase determinism.
- `pool_tests.blood`: allocation, free-slot reuse, deterministic oldest
  stealing, note-off release, reset.
- `effects_tests.blood`: u32 ring interpolation, tape cutoff `lp_alpha`
  reference values, chorus stereo spread/finite, tape silence/hiss/
  low-pass/drive bounds, reverb decaying stereo tail, full dry bypass with no
  tail.
- `engine_tests.blood`: sorted timestamped events and exact sample timing,
  queue capacity, macro/clock events, musical position and bar wrap,
  repeatable retake equality vs free-running drift, voice stealing through
  `note_on`, macros (clamp, tone, attack, release, effects), finite/no-NaN/
  clipping stress with 12 voices at extreme settings, four-chord progression
  render.
- `bed_tests.blood`: level-0 silence, all five kinds finite/stereo/non-silent
  with linear level, seed/kind determinism, restart repeat, dry bypass and
  wet macro response.
- `wav_tests.blood`: WAV header/PCM16 encoding and metrics.
- `keys_grain_tests.blood`: engine kind enum, EP/bell/choir pitch (C4/C5
  autocorrelation), variant distinctness, tone/attack/movement/release and
  repeatable seed retakes, 12-key bounded/finite, grain loop seam/length and
  four variant distinctness, grain movement/tone/seed/release, 12 grain
  voices, and no overflow/NaN/clipping.

## Licenses

All code here is original, written for this repo. `blood-sound` (MIT) was read
only as a design reference for parameter ranges and effect topology
(three-phase ensemble, tape wow/flutter, FDN reverb); no blood-sound code was
copied, so no additional notice is needed. polyBLEP, TPT state-variable
filters and Hadamard FDN are standard techniques. The repo's own MIT license
applies.

## Step 8 measurements (host/device)

Measured in the emulator (`compat-240`) via `lofi/emulator_step8_check.sh` on
the linked firmware (see `lofi/README.md` and `docs/firmware/lofi.md`):

- Worst 12-voice keys block (BELL + chord + bed 1 + effects): `286,578`
  cycles = **30.87%** of a 128-frame block at 320 MHz (`324,950` limit).
- Worst 12-voice grain block (Movement 1 + bed 1 + effects): `315,024` cycles
  = **33.93%** (`324,950` limit).
- Pad regression: `305,825` cycles = 32.94%.
- Firmware `.bin` `214,260 B`, `.fwsc` `234,516 B`; baked tables `147,712 B`
  live in flash `.rodata`, not RAM. ELF has no double/soft-float helpers and
  no allocator symbols; `Engine`/`Core` state + stack estimate ~219 KB < 400 KB.
- `sound.Engine` is firmware-safe: the former `std.f32.exp`/`std.f32.exp2`,
  `f32<->u64` ring conversions and `u64->f32` chorus tap conversion are gone
  (see Firmware safety below). The `lofi` firmware still uses its local
  f32-only render path (`lofi.fx`, `lofi.math`, `lofi.core`) for byte-identical
  parity; it no longer needs the workaround.

## Firmware safety (single-precision, no allocator)

Audit and replacements in `sound/`:

- `std.f32.exp` in `Tape.configure` and `std.f32.exp2` in `note_to_hz`,
  `PadVoice.set_tone` and `engine_tone_alpha` -> `dsp.exp2_f32` (table +
  linear interpolation; pure f32, deterministic, clamped `[-16, 16]`).
- `effects.read_ring` `f32.to_u64()` / `u64.to_f32()` -> `u32` conversions and
  ring indices (removes `__fixunssfdi` / `__floatundisf`).
- Chorus tap loop `u64.to_f32()` -> `u32` loop counter (removes the last
  `__floatundisf`).
- Remaining `std.f32.*` calls are `is_finite`, `max`, `min` and `floor`, which
  lower inline/no helper on `pi32v2`. Non-test `sound/*.blood` has no `f64`
  type and no allocation/`Vec`/`String` path.

Probe and linked-symbol proof (`sound/check_fw_symbols.sh`):

```sh
nix develop -c sh -c 'FM1=/tmp/fm1-sound sh sound/check_fw_symbols.sh'
```

- Builds `lofi.probe_sound.entry` (`lofi/probe_sound.blood`): `sound.Engine`
  with repeatable config, all seven macros, all bed kinds, pad/keys/three
  variants/grain/four variants, timestamped `Clock`/`NoteOn`/`NoteOff`/`Macro`
  events, dry/wet, 128-frame blocks rendered as two 64-frame halves (3,840
  frames). It writes 24-bit PCM checksums to `0x01C5F000`
  (`frames=3840`, `pad=3b86d5ce`, `keys=cdcf3245`, `grain=7b48d47a`,
  `bed=11d20f34`, `active_voices=6`).
- Also builds existing `fw.demo_sound_pad.entry` directly against
  `sound.Engine`.
- `pi32v2-nm` confirms both ELFs contain no double/soft-float helpers
  (`__adddf3`, `__muldf3`, `__subdf3`, `__divdf3`, `__addsf3`, `__mulsf3`,
  `__divsf3`, `__extendsfdf2`, `__truncdfsf2`, `__fix*`, `__float*`,
  `__*sf2`, `std.f32*`) and no allocator/export-cleanup symbols
  (`malloc`, `calloc`, `realloc`, `free`, `__blood_wasm_alloc`,
  `__blood_wasm_free`, `__blood_arena_foreign_exit`, `__blood_arena_restore`).
- `blood test sound lofi lofi_render` passes (73 tests); lofi parity hashes
  are unchanged (`79fff44f...`, `3bed1a69...`, `cff751b5...`, `c97f160c...`).

## Remaining work

- Real-hardware verification of the step 8 keys/grain timing, especially
  flash cache misses for the 128 KiB grain table; emulator cycle counts do not
  include flash cache misses yet.
- Optional cleanup: `lofi.core` still keeps its local `lofi.fx`/`lofi.math`
  render path (the historical workaround). `sound.Engine` is now firmware-safe
  and can replace it, but migrating would need re-validating the existing WAV
  parity hashes; the local path was left untouched to keep them byte-identical.
- Optional: more grain source loops / per-grain stereo panning, runtime
  variant selection UI, and hardware-verified flash sample loading.
