# `lofi`: Step 3 playable FM-1 pad firmware

Step 3 of the custom firmware plan ([`docs/firmware/README.md`](../docs/firmware/README.md)).
This workspace member joins `sound` and `fw` into a playable pad: 27 note
keys, seven encoders for the seven macros, four+ panel buttons, and one main
screen page. All audio and control logic is single-precision `f32`, allocates
nothing after startup, and runs the same code on the host and the FM-1.

## Modules

| File | Holds |
| --- | --- |
| `preset.blood` | Four built-in presets (`WARM PAD`, `TAPE PAD`, `DRY INIT`, `DEEP SPACE`), macro names |
| `core.blood` | Pure `Core`: `sound.Engine` state, init/reset, macros, presets, notes, buttons, timestamped event queue, 128-frame block render, scope/peak/block counters, diagnostics values |
| `fx.blood` | Local f32-only chorus/tape processing and tape configure over `sound` effect structs with u32 delay indices |
| `math.blood` | Deterministic single-precision `exp2`, `note_hz` (65-entry table + interpolation) |
| `pcm.blood` | Sign-extended 24-bit ALNK word conversion and 16-bit WAV sample conversion shared with `lofi_render` |
| `font.blood` | 5×7 bitmap font (A–Z, 0–9, space, `- . : /`) |
| `ui.blood` | One-page 240×240 ST7789 UI drawn in 240×8-pixel chunks |
| `main.blood` | `lofi.main.entry` (`@export("fw_entry")`): panel scan, ALNK0 halves, UI scheduler, diagnostics |
| `core_tests.blood`, `font_tests.blood`, `pcm_tests.blood` | Host tests for the pure modules |
| `parity_check.sh` | Builds and runs the device parity script, renders the host WAV, compares bytes |

`lofi_render/` is a separate host-only workspace member that renders a block
script with the same `lofi.core.Core` and writes a WAV byte-compatible with
`fm1 audio --wav`.

## Controls

| Input | Action |
| --- | --- |
| Note keys (controls 14..40, F3..G5, MIDI 53..79) | Note on/off through `sound.Engine` fixed velocity (`0.85`), 12-voice pool |
| Encoders 0..6 | Macros 0..6 directly: Tone, Movement, Attack, Release, Tape, Space, Bed. One detent = `0.0625` (1/16), clamped 0..1 |
| PLAY (control 12) | Panic: release all held notes (`status = PLAY: ALL OFF`) |
| EDIT (control 6) | Cycle the four built-in presets (temporary Step 3 preset browser; Step 5 adds store) |
| FX (control 2) | Toggle dry bypass, reflected on screen (`DRY`/`WET`) |
| SAVE (control 9) | Stub: sets status `SAVE: STEP 5`; no flash access yet |
| HOME (control 8) | Clear status to `HOME` |
| Master pot (ADC channel 4) | Read periodically and shown on screen as `POT nnn`; does not change audio in Step 3 |
| Other buttons | Ignored |

Controls are sampled by `fw.panel.Panel.scan` and applied **only at 128-frame
audio block boundaries**: key down/up compares the current key mask to the
last applied mask, `take_encoder_clicks` drains whole quadrature detents, and
buttons trigger on the down edge. This makes a scripted input timeline map to
engine block indices deterministically.

### Main page

- Top bar: preset name (scale 2) and `P<index>/4`.
- Seven rows: macro name, bar 0..1, percent value.
- Scope (128 samples of the last rendered block, ±14 px), `VOX nn`, `WET`/`DRY`,
  level bar, and `POT nnn`.
- Footer: status text (`READY`, `PLAY: ALL OFF`, `EDIT: PRESET`, `FX: DRY ON`,
  `FX: WET ON`, `SAVE: STEP 5`, `HOME`).

The full frame is streamed as 30 chunks of 240×8 pixels (3,840 B each) from
`fw.screen.STRIP_BASE`; audio pending is checked after every chunk. A new
frame starts every 16 rendered blocks (~46 ms) and at boot. Screens are not
redrawn synchronously, so audio refills are never delayed by a whole frame.

## Firmware build and run

```sh
# Build the emulator release (or use an existing fm1 binary)
nix develop -c blood build emulator.main --release -o /tmp/fm1-lofi

# Build the firmware: elf, bin and installable .fwsc
nix develop -c /tmp/fm1-lofi fw build lofi.main.entry --out build/lofi/fw --fwsc

# Run a session with keys / encoder / pot / buttons
/tmp/fm1-lofi open build/lofi/fw/fw.fwsc --session lofi_ui --json
/tmp/fm1-lofi input --session lofi_ui "0:C4" "0:F3" "e0:4" "pot:700" --json
/tmp/fm1-lofi run --session lofi_ui --ms 200 --json
/tmp/fm1-lofi screen --session lofi_ui --out build/lofi/ui.png --json
/tmp/fm1-lofi audio --session lofi_ui --wav build/lofi/audio.wav --json
```

For a hermetic firmware build: `nix build path:.#firmware-lofi` (installs
`lofi.elf`, `lofi.bin`, `lofi.fwsc`).

## Diagnostics map (RAM)

The firmware enables the core cycle counter (`0x1EEE344 |= 7`) and publishes
19 little-endian `u32` words at `0x01C55400` (free gap after the screen strip
buffer, before the MIDI ring):

| Offset | Meaning |
| ---: | --- |
| `0x00` | rendered 128-frame blocks |
| `0x04` | worst full refill cycles (apply controls + engine render + PCM write) |
| `0x08` | worst engine render cycles |
| `0x0C` | last full refill cycles |
| `0x10` | audio enable core cycle (low 32 bits) |
| `0x14` | peak active voices |
| `0x18` | pot value (0..1023) |
| `0x1C` | last note on |
| `0x20` | status code |
| `0x24` | preset index |
| `0x28` | active voices at last block |
| `0x2C` | held voices at last block |
| `0x30..0x48` | seven macro percentages (0..100) |

Read with `fm1 memory --session S --addr 0x01C55400 --len 76 --json`.

## Host renderer and device/host parity

`lofi_render` defaults to the parity block script:

```text
0:on:60;24:on:53;48:off:60;56:off:53;64:on:64;80:off:64
```

i.e. C4 at block 0, F3 at block 24, C4 off at 48, F3 off at 56, E4 at 64,
E4 off at 80. `--script` accepts semicolon-separated block events
(`B:on:NOTE`, `B:off:NOTE`, `B:knob:INDEX:CLICKS`, `B:macro:INDEX:VALUE`,
`B:button:CONTROL`, `B:dry:0|1`, `B:pot:VALUE`), `--blocks N` sets the block
count, and `--out DIR --name NAME` selects the WAV path.

```sh
blood run lofi_render.main -- --out build/lofi --name lofi_host_parity --blocks 105
```

Both paths use `lofi.core.Core` with `sound.SAMPLE_RATE = 44117.6 Hz`,
`repeatable = true`, seed `20270102`, 128-frame blocks, the same macro/note
commands at block starts, and the same `lofi.pcm` 24→16-bit conversion. The
device WAV is written by `fm1 audio --wav` from the captured ALNK0 words; the
host WAV header and conversion match it byte for byte.

Repeat it with:

```sh
nix develop -c env FM1=/tmp/fm1-lofi sh lofi/parity_check.sh
```

The script builds the firmware, holds C4 from boot, reads the audio enable
cycle from `0x01C55410`, schedules block events at the midpoint between their
render boundaries (`ms = (enable + (b - 1.5) * 696320) / 240000` at the
emulator's compat-240 clock, where 128 frames = 696,320 cycles), runs 300 ms,
renders the host WAV with the captured block count, and `cmp`s them.

Observed: 105 blocks, `13f1c498e7956ec0134aa170f41c4597d1d0a2c82fa515c2ef65b97854d1b0b4`
for both `build/lofi/lofi_device_parity.wav` and
`build/lofi/lofi_host_parity.wav` (53,804 bytes, identical).

## Budgets and measurements

Measured in the emulator (`compat-240`: one CPU instruction = one cycle; the
320 MHz budget fraction uses 128/44,117.6 s per block → 928,428 cycles at
320 MHz, 35% = 324,950). A 12-key chord (F3..E4 held) was run for 500 ms:

| Item | Measured | Budget |
| --- | ---: | ---: |
| Worst engine render per 128-frame block | 296,291 cycles (31.9% at 320 MHz) | — |
| Worst full refill (controls + render + PCM write) | 307,904 cycles (33.16% at 320 MHz) | 35% = 324,950 |
| Peak active voices | 12 | 12-slot pool |
| Audio dropouts / halves | 0 / 170 | 0 |
| Peak audio level (12 voices) | 0.6242 | ≤ 1 |
| App `.bin` | 21,684 B | 400 KB |
| `.elf` text / data / bss | 21,668 / 0 / 548 B | — |
| `.fwsc` package | 42,004 B | (contains app + package overhead) |
| Runtime stack/RAM estimate | ~112 KB (Core 85,872 B + entry frame 87,368 B + fixed DMA/screen 21,504 B + call frames, rounded ~112 KB); startup transient `Core.new` adds ~85 KB → peak ~196 KB | 400 KB including stacks/delay lines |
| Double-precision / soft-float helpers | none (`nm` shows no `__adddf3`, `__muldf3`, `__addsf3`, `__fixuns*`, `__floatundi*`, or `std.f32` helpers) | none |
| Allocation after startup | none (no allocator/heap symbols linked; no `Vec`/`Box` in device path) | none |

`lofi.main.entry` has `@inline(never)` on `Core.new()`: without it, clang
inlines `Core.new` and keeps both the 85,872 B `Core` and the 85,328 B
`Engine` temporary in the main frame (~173 KB), whose stack overlapped the
fixed screen strip/diagnostic window at `0x01C50800..0x01C55400` and corrupted
reverb tails. With the attribute the loop frame is 87,368 B and stays above
`0x01C66A00`; the temporary during `Core.new` is only used before audio/screen
initialization.

### Single-precision workaround for `sound`

`sound` currently cannot be linked into a firmware without double-precision
helpers: `Engine.init`/`Engine.set_macro` call `Tape.configure`, and
`Engine.render`'s event path references `Engine.set_macro`; `Tape.configure`
uses `std.f32.exp`, whose subnormal cold path calls `std.f64.exp` and pulls
compiler-rt `__adddf3`/`__muldf3`/`__extendsfdf2`/`__truncdfsf2`. Also
`sound.effects.read_ring` converts `f32.to_u64()`/`u64.to_f32()`, lowering to
`__fixunssfdi`/`__floatundisf`, and `__fixunssfdi` itself pulls double helpers.

Exact need in `sound`: a pure-f32 `std.f32.exp`/`Tape.configure` path with no
f64 cold branch, and u32 delay indices/conversions in `effects.blood` (or a
single-precision `Engine` init/render path). Local workaround in `lofi`:
`Core` keeps `sound.Engine` state and uses `sound`'s `PadVoice.next`,
`Chorus`, `Tape`, `Reverb`, `VoicePool`, RNG, `PadVoice.release` and
`sound.soft_limit`, but implements engine init/set-macro/render in
`lofi.core`; `lofi.fx` uses u32 delay indices for chorus/tape; `lofi.math`
uses a table-based f32 `exp2` instead of `std.f32.exp2`. The local render
matches `sound.Engine.render` closely (dry and wet host tests compare it to
`sound.Engine`); the final linked ELF has no soft-float helper symbols.

## Verification

Commands and results from the final build (`/tmp/fm1-lofi`):

- **Parity**: `sh lofi/parity_check.sh` → 105 blocks, byte-identical WAVs,
  SHA-256 `13f1c498e7956ec0134aa170f41c4597d1d0a2c82fa515c2ef65b97854d1b0b4`.
- **Worst block**: 12-key chord at 0 ms, 500 ms run → peak voices 12,
  worst refill 307,904 cycles (33.16%), worst engine 296,291 (31.91%),
  dropouts 0, peak 0.6242; screen `hash=0x3ae57769141206c7` (lit, 8 frames).
- **Keys/notes**: dry C4 (`0:FX`, `0:C4`, 180 ms) peak 0.066, dropouts 0,
  DFT peak at 261.63 Hz; dry F3 peak 0.0506, dropouts 0, strong 174.61 Hz
  fundamental and 349.23 Hz harmonic. `lofi_parity` C4/F3/E4 script has peak
  0.0797, dropouts 0.
- **UI/controls**: encoder `e0:4` + `e5:2` changed macros `(60,60,45,60,45,48,0)`
  to `(85,60,45,60,45,61,0)`; `pot:700` showed POT 700; EDIT switched to
  preset 1 `TAPE PAD` with macros `(48,72,55,72,78,35,25)`; SAVE set status
  `SAVE: STEP 5`; FX set status `FX: DRY ON`; screen hash changed on each
  (`0xa7636238807e4fdb` initial → `0xa0b2fe5ad1f9d833` → `0x42fb6e4fc7c144c3`
  → `0x037d2933955b8244` → `0x6c13a8710fc4b5cd` → `0xde01884b682fdacf`).
  PLAY with C4+F3 held: held voices 2→0, status 1 (release tail still active),
  screen/status update. PNGs: `build/lofi/ui_*.png`, `screen_boot.png`,
  `screen_worst.png`.
- **Checks**: `blood check` ok; `blood lint lofi lofi_render` 0 findings;
  `blood test lofi lofi_render` 20 tests pass; full workspace 318 tests pass.

## Remaining work

- Step 5: real preset storage (`SAVE`/`PRESETS`), safe flash region, crash
  screen, `store`/`safe`; presets here are RAM-only built-ins.
- Step 7: MIDI in, clock, hold, chord, drone, bed engine, GLO page and
  repeatable/dry/tuning options; `fw.midi` is not wired yet, note keys are the
  only note source. Device boots in deterministic repeatable seed mode solely
  for host/device parity.
- Master pot is displayed but not applied to audio yet; keys are fixed
  velocity (no velocity/pressure).
- One main page only: EDIT/FX/ENV/LFO/GLO pages from the plan come later.
- Local `lofi.fx`/`lofi.math` workaround should be removed once `sound`
  exposes an f32-only init/render/tape-configure path and u32 delay indices.
- Nothing here has run on a real FM-1; cycle estimates are from the emulator's
  compat-240 instruction count, not hardware. Confirm on hardware that ALNK0
  ignores the sign-extension byte in the top 8 bits of each 32-bit audio word
  (the emulator and board peak use the low 24 bits only).
