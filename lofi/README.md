# `lofi`: FM-1 firmware (pad, keys, grain, MIDI, chord, hold, drone, bed, USB)

Steps 5, 7, 8 and 9 of the custom firmware plan
([`docs/firmware/README.md`](../docs/firmware/README.md)).
This workspace member joins `sound` and `fw` into a playable instrument: 27
note keys, seven encoders, panel buttons, main + GLO pages, three engines
(`pad`, `keys`, `grain`) with eight built-in presets each, TRS MIDI input with
clock follow, Hold/Chord/Drone modes, the Bed noise engine, MIDI-learned pad
notes, flash-stored user presets, safe boot/watchdog and safe/download screens.
All audio and control logic is single-precision `f32`, allocates nothing after
startup, and runs the same code on the host and the FM-1.

## Modules

| File | Holds |
| --- | --- |
| `preset.blood` | Eight built-in presets per engine (24 total: pad, keys, grain), variant mapping, 16 user slots (`USER 01`..`USER 16`) storing engine/variant/macros/dry, macro names, fixed ASCII name helper |
| `core.blood` | Pure `Core`: `sound.Engine` + Bed/keys/grain state, engine switch/variant, init/reset, macros, presets, note/chord/hold/drone routing, MIDI byte parser and clock follow, pad map/learn, GLO settings/tuning, save request, event queue, block render, scope/peak/diagnostics values |
| `fx.blood` | Local f32-only chorus/tape processing and tape configure over `sound` effect structs with u32 delay indices (historical workaround kept for byte-identical parity; `sound` is now f32-only too) |
| `math.blood` | Deterministic single-precision `exp2`, `note_hz` (65-entry table + interpolation; same table now lives in `sound.exp2_f32`) |
| `pcm.blood` | Sign-extended 24-bit ALNK word conversion and 16-bit WAV sample conversion shared with `lofi_render` |
| `font.blood` | 5×7 bitmap font (A–Z, 0–9, space, `- . : /`) |
| `ui.blood` | 240×240 ST7789 UI in 240×8-pixel chunks, plus safe/download screen chunks |
| `main.blood` | `lofi.main.entry` (`@export("fw_entry")`): safe boot plan/watchdog, store load/save, panel scan, ALNK0 halves, UI scheduler, diagnostics |
| `probe_store.blood`, `probe_safe.blood` | Small emulator test firmware entries (`lofi.probe_store.entry`, `lofi.probe_safe.entry`) used only by `emulator_step5_check.sh` |
| `probe_sound.blood` | Firmware probe (`lofi.probe_sound.entry`) driving `sound.Engine` directly through pad/keys/grain/bed/macros/events in 128-frame blocks as 64-frame halves; used by `sound/check_fw_symbols.sh` to prove the generic `sound` package links with no double/soft-float or allocator helpers |
| `core_tests.blood`, `font_tests.blood`, `pcm_tests.blood` | Host tests for the pure modules |
| `parity_check.sh` | Step 5 device/host parity script (105 blocks) |
| `step7_parity_check.sh` | Step 7 device/host parity script (progression + MIDI + clock + GLO repeatable) |
| `emulator_step7_check.sh` | Step 7 emulator verification: MIDI note/chord, hold, drone loop, bed, pad learn, clock, GLO, worst block |
| `emulator_step5_check.sh` | Builds lofi + probes and verifies flash-cut old/new survival, reboot load, lofi SAVE, two-failed-start safe mode, safe/download screens |
| `step8_tests.blood` | Host tests for 24 presets, engine switch buttons/API, user preset engine/variant switching, keys/grain rendering, pitch/tuning/macros/release, 12 voices, scripted determinism |
| `step8_parity_check.sh` | Step 8 device/host parity scripts for keys and grain (181 blocks each) |
| `emulator_step8_check.sh` | Step 8 emulator verification: engine/UI controls, all keys/grain variants, sonic checks, user preset save, worst blocks, sizes, RAM, ELF symbols, parity |
| `step9_tests.blood` | Step 9 host tests: USB status snapshot, front/back split-render bit identity with `render_block`, shared MIDI parser/channel/clock/panic rules |
| `emulator_step9_check.sh` | Step 9 emulator verification: composite USB enumeration/strings/endpoints, GLO USB status, USB-MIDI note on/off, TRS coexistence, long USB audio capture with 0 dropouts/overruns/underruns and exact 44/45 cadence, worst block, budgets, parity |

`lofi_render/` is a separate host-only workspace member that renders a block
script with the same `lofi.core.Core` and writes a WAV byte-compatible with
`fm1 audio --wav`.

## Controls

| Input | Action |
| --- | --- |
| Note keys (controls 14..40, F3..G5, MIDI 53..79) | Note on/off through `sound.Engine` fixed velocity (`0.85`), 12-voice pool; also leaves preset-browse mode |
| Encoders 0..6 | Macros 0..6 directly: Tone, Movement, Attack, Release, Tape, Space, Bed. One detent = `0.0625` (1/16), clamped 0..1 |
| Encoder 1 after EDIT | Preset browser (`PRESETS` encoder on the panel): steps through the current engine's 8 built-ins + matching user presets; wrap around |
| OCT- / OCT+ (controls 0/1) | Previous / next engine: `PAD` -> `KEYS` -> `GRAIN` -> `PAD`; stops voices and loads that engine's preset 0 (`ENGINE: PAD/KEYS/GRAIN`) |
| PLAY (control 12) | Panic: release all held notes (`status = PLAY: ALL OFF`) |
| EDIT (control 6) | Enter preset browse and advance to the next available preset for the current engine |
| FX (control 2) | Toggle dry bypass, reflected on screen (`DRY`/`WET`) |
| SAVE (control 9) | Request a flash save: `SAVE: WAIT` until no held/active voices, then save to the selected user slot or next free slot (`SAVE: OK`), `SAVE: FULL` if 16 slots are used, `SAVE: FAIL` on flash/JEDEC/verify error |
| HOME (control 8) | Clear status to `HOME` and leave preset browse |
| Master pot (ADC channel 4) | Read periodically and shown on screen as `POT nnn`; does not change audio |
| SEL (control 3) | Toggle Hold (latch chord across key release; new gesture replaces) |
| ENV (control 4) | Toggle Chord (one key plays scale chord) |
| LFO (control 5) | Toggle Drone (sustain + bar-locked movement loop) |
| GLO (control 7) | Toggle GLO page; encoders edit channel/tune/velocity/repeat/clock/scale/bed type |
| ARP (control 10) | Cycle chord type TRI / 7TH / 9TH |
| SEQ (control 11) | Cycle drone loop 1 / 2 / 4 / 8 bars (realigns to bar 0) |
| REC (control 13) | Arm one-shot pad-note MIDI learn (next MIDI note captures root/chord snapshot) |
| MIDI in (UART1) | Notes/CC/clock/start/stop; see docs/firmware/lofi.md for CC map and channel filter |
| USB-MIDI in (bulk OUT 0x01) | Same parser/channel filter/CC/clock/panic as TRS MIDI; bytes drained at 128-frame block boundaries. USB-MIDI OUT from the device is API-only (`Usb.send_midi_packet`) and not used by lofi |
| USB audio out (iso IN 0x82) | UAC1 24-bit stereo 44,100 Hz; same rendered 128-frame blocks as line out, 44/45 frames per 1 ms with an extra 45th frame about every 8.5 ms (44,117.6 Hz average) |
| Other buttons (OCT-/OCT+) | Ignored |

Controls are sampled by `fw.panel.Panel.scan` and applied **only at 128-frame
audio block boundaries**: key down/up compares the current key mask to the
last applied mask, `take_encoder_clicks` drains whole quadrature detents, and
buttons trigger on the down edge. This makes a scripted input timeline map to
engine block indices deterministically.

### Presets and saving

- Each engine has 8 built-in presets selected by `preset_index` 0..7:
  - pad: `WARM PAD`, `TAPE PAD`, `DRY INIT`, `DEEP SPACE`, `SOFT STRINGS`,
    `PWM MOTION`, `TAPE STORM`, `HOLLOW DRIFT` (first four unchanged);
  - keys: `WARM EP`, `TINE EP`, `WORN RHODES`, `BELL KEYS`, `GLASS BELL`,
    `MUSIC BOX`, `TAPE CHOIR`, `VOX DREAM` (variants EP/EP/EP/BELL/BELL/
    BELL/CHOIR/CHOIR);
  - grain: `CLOUD CHOIR`, `FROZEN STRINGS`, `GLASS CLOUD`, `SMEARED CHORD`,
    `TAPE ANGELS`, `GRAIN HARP`, `REVERSE BELLS`, `DUST CHOIR` (variants
    VOX/STRINGS/GLASS/VOX/AIR/STRINGS/GLASS/AIR).
- Slots 0..15 are user presets at preset indices 8..23, loaded at boot from
  `fw.store` (`0x93000`/`0x94000` alternating copies, 16 KiB gap outside app
  and stock areas). Each user preset stores seven quantised macros, dry, the
  engine (0..2) and variant (pad 0, keys 0..2, grain 0..3). Names are
  `USER 01`..`USER 16`. Per-engine browsing/counting skips user presets of
  other engines; applying one switches engine if needed.
- `fw.store` keeps header version 1 and payload magic `LPB1`/516-byte payload
  with 32-byte records: flags bits 2..3 hold engine, byte 31 (formerly
  reserved zero) holds variant. Old records decode as pad/variant 0 so
  existing banks remain readable; reserved bits, engine 3 and variant >7 are
  rejected (treated as bad/empty). `fw.store` tests cover old and new records.
- SAVE overwrites the selected user preset if one is active, otherwise fills
  the first free slot and selects it. Saving does not happen automatically at
  boot and never touches stock areas. Flash JEDEC id must be one of
  `0x856014`/`0xB36014`.
- SAVE only runs when the voice pool is idle (`held_count == 0`,
  `voice_count == 0`), because a 4 KiB erase takes ~18 ms on hardware with
  interrupts off. While waiting the status is `SAVE: WAIT`; when ready the
  firmware stops ALNK0, performs the erase/program/verify, refills both DMA
  halves with silence, and re-enables ALNK0. This makes the interruption a
  short muted gap rather than repeating a live half-buffer. `Core.save_ready`
  is tested on the host.

### Main page

- Top bar: preset name (scale 2), `ENGINE <name> <variant>` underneath, and
  `P<slot+1>/<count>` (`count` = 8 built-ins + matching user presets for the
  current engine). Single-digit layout for counts <=9, two-digit otherwise.
- Seven rows: macro name, bar 0..1, percent value.
- Scope (128 samples of the last rendered block, ±14 px), `VOX nn`, `WET`/`DRY`,
  level bar, and `POT nnn`.
- Footer status: `READY`, `PLAY: ALL OFF`, `EDIT: PRESET`, `FX: DRY ON`,
  `FX: WET ON`, `SAVE: WAIT`, `SAVE: OK`, `SAVE: FULL`, `SAVE: FAIL`, `HOME`.

The full frame is streamed as 30 chunks of 240×8 pixels (3,840 B each) from
`fw.screen.STRIP_BASE`; audio pending is checked after every chunk. A new
frame starts every 16 rendered blocks (~46 ms) and at boot. Screens are not
redrawn synchronously, so audio refills are never delayed by a whole frame.

### Safe mode and download mode

`lofi.main` decides safety before any screen/audio/store work:

- `fw.safe.begin(keys)` reads retained state at `0x01C1F000` (low RAM gap
  outside app stack/DMA), P33 reset cause and the trap mailbox; arms the 2 s
  P33 watchdog and feeds it from the main loop (`maybe_feed`, about every
  100 ms at 240 MHz).
- On a normal boot the firmware calls `fw.safe.mark_success()` after the
  first complete UI frame finishes drawing. If two starts in a row never
  reach that point, the third start enters **SAFE MODE**: screen only
  (`SAFE MODE`, `AUDIO OFF`, `STORAGE OFF`, boot count, reset cause, crash
  kind/detail, trap id/pc when known, `PLAY: RETRY`, `HOLD REC AND PLAY`).
  No audio DMA, no `Core`, no store load/save. PLAY clears the retained count
  and soft-resets to retry. Diagnostics status word is `0x100`.
- Holding REC + PLAY at power-on enters **DOWNLOAD MODE**: screen only
  (`DOWNLOAD MODE`, `AUDIO OFF`, `STORAGE OFF`), diagnostics status `0x101`;
  after drawing it writes `usb_update_mode\0` at `0x01C7FD80` (m-bootloader
  SPEC section 4.2) and requests a P33 soft reset. On hardware the boot
  ROM/bootloader should re-enumerate as the USB download device; the
  emulator has no ROM, so it restarts our firmware. PLAY also soft-resets
  from that screen.
- Crash log fields are captured from the Blood trap mailbox (`kind`, expr/fn
  ids) and the P33 reset cause; PC is recorded only through
  `fw.safe.save_crash(...)` (the CPU PC register is not readable from
  firmware), so a raw watchdog reset leaves `crash_pc=0`. Retained RAM is
  assumed to survive soft/watchdog reset as in the chip model; real hardware
  and stock bootloader RAM use still need validation.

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

For hermetic emulator Step 5 checks (`FM1=/tmp/fm1-lofi`):

```sh
nix develop -c env FM1=/tmp/fm1-lofi sh lofi/emulator_step5_check.sh
```

`FM1_FLASH_CUT=N` (set on `fm1 open`/`fm1 run`, including session runs) arms
`Chip.set_flash_cut` for the Nth erase/page-program relative to the chip's
current flash op count. The check script verifies cuts 1..5 keep the old
preset and cut 6 commits the new one, with a soft reset before reload.

For a hermetic firmware build: `nix build path:.#firmware-lofi` (installs
`lofi.elf`, `lofi.bin`, `lofi.fwsc`).

## Diagnostics map (RAM)

The firmware enables the core cycle counter (`0x1EEE344 |= 7`) and publishes
22 little-endian `u32` words at `0x01C55400` (free gap after the screen strip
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
| `0x20` | status code (normal `lofi.core.STATUS_*`; `0x100` safe mode, `0x101` download mode) |
| `0x24` | preset index (safe/download: retained boot count) |
| `0x28` | active voices at last block |
| `0x2C` | held voices at last block |
| `0x30..0x48` | seven macro percentages (0..100) |
| `0x4C` | store status (`0` none, `1` loaded bank, `2` saved, `3` failed/full) |
| `0x50` | last loaded/saved active sequence number |
| `0x54` | preset count (8 built-ins + matching used user slots) |
| `0x58..0x84` | Step 7 mode flags, chord/drone/MIDI/tune/bed/page/bar/beat |
| `0x88` | engine kind (0 pad, 1 keys, 2 grain) |
| `0x8C` | engine variant (keys 0..2, grain 0..3) |
| `0x90` | USB flags: bit0 configured, bit1 audio streaming alt 1, bit2 audio armed/prefill, bit3 audio started |
| `0x94` | USB audio frames sent by firmware (44/45 per 1 ms packet) |
| `0x98` | USB audio packets sent |
| `0x9C` | USB audio FIFO overruns (frames dropped while streaming) |
| `0xA0` | USB audio FIFO underruns (silence frames inserted) |
| `0xA4` | USB-MIDI raw bytes received from host |
| `0xA8` | USB-MIDI raw bytes sent to host |
| `0xAC` | USB audio extra 45-frame packets (slip count, about one per 8.5 ms) |
| `0xB0` | USB sample rate (44100) |
| `0xB4` | USB control requests handled |
| `0xB8` | USB audio FIFO depth in frames |
| `0xBC` | USB-MIDI IN event packets received |

Read with `fm1 memory --session S --addr 0x01C55400 --len 192 --json`
(48 words). The GLO page footer draws `USB ON/OFF A Fnnnnnn RXnnnn TXnnn
OVnn SLnn` from the same mirrored `Core.usb` status snapshot.

Retained safe state is at `0x01C1F000` (48 bytes, magic `SAFE`), separate
from the diagnostics and DMA window.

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
`firmware_config()` (`repeatable = false` by default; toggled in GLO or with
host script `B:repeat:1`), seed `20270102`, 128-frame blocks, the same macro/note
commands at block starts, and the same `lofi.pcm` 24→16-bit conversion. The
device WAV is written by `fm1 audio --wav` from the captured ALNK0 words; the
host WAV header and conversion match it byte for byte. Flash store code is
only on the boot/save/UI paths, not in `Core.render_block`.

Repeat it with:

```sh
nix develop -c env FM1=/tmp/fm1-lofi sh lofi/parity_check.sh
```

The script builds the firmware, holds C4 from boot, reads the audio enable
cycle from `0x01C55410`, schedules block events at the midpoint between their
render boundaries (`ms = (enable + (b - 1.5) * 696320) / 240000` at the
emulator's compat-240 clock, where 128 frames = 696,320 cycles), runs 300 ms,
renders the host WAV with the captured block count, and `cmp`s them.

Observed after Step 8: 105 blocks,
`79fff44f24bb39d7c128ff3435b6693f8967e363eb30f7d00dc2a96b8b41eb02` for both
`build/lofi/lofi_device_parity.wav` and
`build/lofi/lofi_host_parity.wav` (identical, unchanged from Step 5).
Step 7 parity reports 226 blocks,
`3bed1a6915a66df0e9db04b5fa28030527843c9eb695dd50562636ac7d6af8fb`
(unchanged). Step 8 parity (`step8_parity_check.sh`) reports 181 blocks for
keys (`cff751b590c1f227823c6aca08a69d982962d7170285a1bc8f6d7752b52fab1e`)
and 181 blocks for grain
(`c97f160c756b5599176ef57f5dd1b1df05d19d0ac4187030c9363058e4943e3c`).


## Budgets and measurements

Measured in the emulator (`compat-240`: one CPU instruction = one cycle; the
320 MHz budget fraction uses 128/44,117.6 s per block → 928,428 cycles at
320 MHz, 35% = 324,950). A 12-key chord (F3..E4 held) was run for 500 ms:

| Item | Measured | Budget |
| --- | ---: | ---: |
| Worst engine render per 128-frame block (12 keys + bed + drone) | 292,435 cycles (31.50% at 320 MHz) | — |
| Worst full refill (controls + render + PCM write) | 311,500 cycles (33.55% at 320 MHz) | 35% = 324,950 |
| Peak active voices | 12 | 12-slot pool |
| Audio dropouts / halves | 0 / 170 | 0 |
| Peak audio level (12 voices) | 0.6242 | ≤ 1 |
| App `.bin` | 56,612 B | 400 KB |
| `.elf` text / data / bss | 56,596 / 0 / 2,264 B | — |
| `.fwsc` package | 74,772 B | (contains app + package overhead) |
| Stack: entry frame / `Core.new` transient | 89,820 B / 86,276 B (peak ~176 KB stack plus ~24 KB fixed DMA/screen; safe state is below at `0x01C1F000`) | 400 KB including stacks/delay lines |
| Double-precision / soft-float helpers in linked program | none (`pi32v2-nm` finds no `__adddf3`, `__muldf3`, `__addsf3`, `__fixuns*`, `__floatundi*`, or `std.f32` helpers) | none |
| Allocation after startup | none (no `malloc`/`__blood_wasm_alloc` call; runtime `free`/string helper remains linked from string ABI, but no allocation path is called) | none |

`lofi.main.entry` has `@inline(never)` on `Core.new()`: without it, clang
inlines `Core.new` and keeps both `Core` and the `Engine` temporary in the
main frame. With the attribute the loop entry frame is 88,744 B and stays
above the fixed screen/audio/diag window; the temporary during `Core.new` is
only used before audio/screen initialization, and retained safe state was
moved to low RAM (`0x01C1F000`) precisely because that transient overlaps
`0x01C516AC..0x01C66558` in the fixed DMA/scratch window.

### Single-precision `sound` and the historical `lofi` workaround

**Resolved in `sound`**: the generic `sound.Engine`/effects path is now
pure single-precision and firmware-safe. Originally `Tape.configure` used
`std.f32.exp` (whose subnormal cold path calls `std.f64.exp` and pulls
`__adddf3`/`__muldf3`/`__extendsfdf2`/`__truncdfsf2`),
`note_to_hz`/`PadVoice.set_tone`/`engine_tone_alpha` used `std.f32.exp2`,
`sound.effects.read_ring` converted `f32.to_u64()`/`u64.to_f32()`
(`__fixunssfdi`/`__floatundisf`), and the chorus tap loop converted
`u64.to_f32()` (`__floatundisf`). `sound` now uses deterministic table-based
`dsp.exp2_f32`, `u32` ring indices/conversions and a `u32` chorus tap counter.
`sound/check_fw_symbols.sh` builds `lofi.probe_sound.entry` (all
engines/macros/bed/events, 3,840 frames in 64-frame halves) and the existing
`fw.demo_sound_pad.entry`, runs the probe, and verifies with `pi32v2-nm` that
both linked ELFs contain no double/soft-float helpers, no `std.f32` helpers
and no allocator/export-cleanup symbols. Probe checksums: `pad=3b86d5ce`,
`keys=cdcf3245`, `grain=7b48d47a`, `bed=11d20f34`.

**Historical local workaround kept in `lofi`**: `Core` keeps `sound.Engine`
state and uses `sound`'s `PadVoice.next`, `Chorus`/`Tape`/`Reverb`,
`VoicePool`, RNG, `PadVoice.release` and `sound.soft_limit`, but still
implements engine init/set-macro/render in `lofi.core`; `lofi.fx` uses u32
delay indices for chorus/tape; `lofi.math` uses a table-based f32 `exp2`
instead of `std.f32.exp2`; `fw.store` stores macros as u16 fixed point rather
than bitcasting f32. The local render matches `sound.Engine.render` closely
(dry and wet host tests compare it to `sound.Engine`). It is left untouched so
the existing device/host parity hashes stay byte-identical; `sound.Engine`
can now be called directly in firmware (see above).

## Verification

Commands and results from the final build (`/tmp/fm1-lofi`, `/tmp/fm1-step5`):

- **Parity**: `sh lofi/parity_check.sh` → 105 blocks, byte-identical WAVs,
  SHA-256 `79fff44f24bb39d7c128ff3435b6693f8967e363eb30f7d00dc2a96b8b41eb02`;
  `sh lofi/step7_parity_check.sh` → 226 blocks, SHA-256
  `3bed1a6915a66df0e9db04b5fa28030527843c9eb695dd50562636ac7d6af8fb`.
- **Worst block (Step 7)**: 12 keys + bed level 1 + drone + effects → peak
  voices 12, worst refill 311,500 cycles (33.55%), worst engine 292,435
  (31.50%), dropouts 0, peak 0.5161; repeatable ON worst 317,142 (34.16%).
- **Presets/flash**: `lofi SAVE` saved `USER 01`, count 5, seq 1/2; second
  save with `FM1_FLASH_CUT=6` failed verification and kept old seq 1;
  `probe_store` cuts ops 1..5 kept old preset through soft reset and reload,
  cut 6 committed new seq 2/copy B (macro0 0.75), soft reset/reload verified.
- **Safe mode**: `probe_safe` boot 1/2 reset before mark_success (boot counts
  1,2); boot 3 entered `SAFE MODE` (action 1, count 3, reset cause 0x40) with
  lit screen, frames 2, audio halves 0. `lofi.main` with retained count 2
  entered SAFE MODE (diagnostics status `0x100`, audio halves 0). REC+PLAY
  boot entered DOWNLOAD MODE (status `0x101`), wrote `usb_update_mode\0` at
  `0x01C7FD80` and soft-reset (cause 0x40), audio halves 0.
- **Host tests**: 7 new `fw` tests (CRC, flash helpers, store safety/payload/
  header+selection, safe state/decisions) and updated `lofi` tests including
  user preset browsing/targets/readiness; full workspace tests pass.
- `blood check` ok; `blood lint` 0 findings.

## Step 7 features and verification

- **Hold/Chord/Drone**: ENV toggles chord (TRI/7TH/9TH with ARP; scale
  MAJ/MIN/SUS/PNT in GLO), SEL toggles hold, LFO toggles drone; SEQ cycles
  drone bars 1/2/4/8. Hold latches notes until a new key gesture or hold off;
  drone auto-starts the last root if idle, ignores note-up, realigns to bar 0
  and locks chorus/tape/bed modulation rates and noise restarts to the loop.
- **Bed**: five seeded noise textures (VINYL/RAIN/HISS/ROOM/WIND) on the Bed
  macro, wet chain only; dry bypass excludes it. GLO encoder 6 selects type.
- **MIDI**: `fw.midi` UART1 ring polled at block boundaries; parser handles
  note on/off, running status, channel filter, CC 1/74/64/120/123, clock and
  transport, ignores SysEx. Clock follow averages 24 pulse intervals (24
  ppqn); Start resets bar/beat and pulse count.
- **GLO page**: channel (0=OMNI..16), tuning cents +-100, velocity
  FIXED/MIDI, repeatable ON/OFF, clock INT/MIDI, chord scale, bed type.
  Repeatable is off by default; toggle resets seeded phases/noise per note.
- **Pad learn**: REC arms; next MIDI note stores a 16-entry map snapshot
  (root + chord on/off/type/scale) and is consumed; mapping is RAM-only.
- **Parity**: `sh lofi/step7_parity_check.sh` renders the new scripted
  sequence (GLO repeatable via encoder, TAPE PAD bed, chord, hold, drone,
  MIDI notes, Start + clocks) byte-identically on device/host (SHA-256
  `3bed1a6915a66df0e9db04b5fa28030527843c9eb695dd50562636ac7d6af8fb`).
  `sh lofi/emulator_step7_check.sh` checks all Step 7 metrics and writes
  WAVs under `build/lofi/step7_*.wav`. Worst 12-voice + bed + drone block is
  311,500 cycles = 33.55% at 320 MHz (35% limit; repeatable-on 34.16%).
  Details, hashes and limits: [`docs/firmware/lofi.md`](../docs/firmware/lofi.md).

## Remaining work

- Real-hardware validation: flash erase/program with interrupts off and both
  chips, P33 watchdog/reset, retained RAM across reset and bootloader RAM use,
  download marker / ROM download mode, panel key polarity at boot, and screen
  timing.
- Step 7 is implemented and emulator-verified; real TRS MIDI wiring, clock
  jitter and MPC pad note numbers still need a hardware session. GLO settings
  are runtime-only (not stored in presets).
- Master pot is displayed but not applied to audio yet; keys are fixed
  velocity (no velocity/pressure).
- One main page only: EDIT/FX/ENV/LFO/GLO pages from the plan come later.
- `sound` is now f32-only and firmware-safe (no double/soft-float helpers or
  allocation; verified by `sound/check_fw_symbols.sh` and `lofi/probe_sound`).
  `lofi` still uses its local `lofi.fx`/`lofi.math` render path to keep the
  existing parity hashes byte-identical; migrating `lofi.core` to call
  `sound.Engine`/`Tape.configure` directly is optional future cleanup.
- Nothing here has run on a real FM-1; cycle estimates are from the emulator's
  compat-240 instruction count, not hardware.

## Step 8 features and verification

### Engines and baked tables

- **keys** (`sound/keys.blood`): fixed 12-voice `sound.KeysVoice` (96 B each)
  with 32-bit fixed phase accumulators and flash wavetable lookups:
  EP (warm/bright cycle crossfade + 9x tine partial), BELL (3 inharmonic
  partials 1 / 2.753 / 5.404), CHOIR (detuned 1024-point formant cycle pair +
  integer vibrato table). Tone drives the shared engine one-pole low-pass pair
  and EP/bell brightness; Movement drives choir detune/vibrato and the shared
  chorus; Attack/Release envelopes; Tape/Space/Bed shared. GLO tuning retunes
  active voices.
- **grain** (`sound/grain.blood`): fixed 12-voice `sound.GrainVoice` (76 B
  each, two 16 B grains per voice) reading flash loops (`sound.GRAIN_SAMPLES`)
  with linear interpolation and parabolic windows: forward/reverse initial
  grains, deterministic seeded respawns with jitter/direction/detune,
  Movement -> scan speed + grain size + chorus, Tone -> shared LP, Attack/
  Release envelopes, Tape/Space/Bed shared. No sample copy into RAM.
- **Baked in flash**: grain 4 x 8192 f32 = `131,072 B` (128 KiB);
  keys tables `16,640 B`; generated by `sound/gen_grain_samples.py` and
  `sound/gen_keys_waves.py` (both support `--check`; verified in the emulator
  check). Total `.rodata` additions `147,712 B`.
- **EngineKind**: `sound.EngineKind { Pad, Keys, Grain }`,
  `ENGINE_PAD/KEYS/GRAIN/COUNT`, `engine_kind_index/of/name`; shared by
  `sound.Engine`, `lofi.core`, UI diagnostics and host renderer.
- **Engine switch**: `Core.set_engine(.Keys|.Grain|.Pad)`, `set_engine_index`,
  `cycle_engine`, `set_variant`; OCT-/OCT+ buttons cycle engines, stop voices,
  clear input bits/LP and load preset 0 of the target engine. `Core.variant`
  and `Core.engine_kind` are exposed to UI/diagnostics.

### Presets and store compatibility

- 8 built-ins per engine (24 total) with per-engine `preset_index` 0..7;
  names/variants listed above. Pad 0..3 and all macros/dry flags preserved.
- User slots 0..15 are preset indices 8..23; `UserPreset`/`fw.store.Preset`
  carry `engine: u8` and `variant: u8`. Record layout stays 32 bytes/version 1:
  flags bits 2..3 = engine, byte 31 = variant (old banks = engine 0/variant 0).
  `Core.set_user_full`, `commit_saved`, main load/save and diagnostics updated;
  `fw.store` unit tests cover old/new record layouts and invalid values.
- `Step 5` save/flash check updated for new indices (USER 01 = preset index 8,
  count 9 for pad) and passes; Step 8 check saves a keys BELL preset to USER 01
  and confirms `engine=1`, `variant=1`, `store_seq=1`.

### Step 8 budgets and evidence (emulator compat-240)

| Item | Measured | Budget |
| --- | ---: | ---: |
| Worst block keys: 12 voices (BELL) + chord + bed 1 + effects | refill `286,578` cycles = **30.87%**, engine `268,385`; dropouts 0; peak `0.6272` | 35% = `324,950` |
| Worst block grain: Movement 1 + 12 voices + bed 1 + effects | refill `315,024` cycles = **33.93%**, engine `297,152`; dropouts 0; peak `0.6448` | 35% = `324,950` |
| Worst block pad (Step 7 regression) | refill `305,825` cycles = **32.94%**, dropouts 0 | 35% = `324,950` |
| App `.bin` | `214,260 B` | 400 KiB |
| `.fwsc` package | `234,516 B` | 400 KiB |
| `.elf` text / data / bss | `214,244 / 0 / 2,264 B` | — |
| Flash tables | grain `131,072 B` + keys `16,640 B` = `147,712 B` in `.rodata` (not RAM) | image <=400 KiB |
| Stack / RAM estimate | entry `92,076 B` + `Core.new` `98,356 B` = `190,432 B` stack peak + ~28 KiB fixed DMA/screen/MIDI/diag ~= `219,104 B`; bss `2,264 B`; Core.new transient overlaps fixed buffers before init; safe state low RAM `0x01C1F000` | 400 KB |
| Double/soft-float helpers | none (`pi32v2-nm` finds no `__adddf3`, `__muldf3`, `__addsf3`, `__fixuns*`, `__floatun*`, `std.f32*`, `__extendsfdf2`, `__truncdfsf2`) | none |
| Allocation after startup | none (no `malloc`/`calloc`/`realloc`/`__blood_wasm_alloc`; runtime `free`/string helper remains linked from string ABI as before) | none |

Sonic checks in `emulator_step8_check.sh` (wet, C4, 16-bit WAV from emulator):
EP peak `0.1673` / rms `0.0698` / stereo `0.069` / Goertzel C4 `0.1382` vs
E4 `0.0002` / A3 `0.0007`; BELL peak `0.1744` / rms `0.0497` / stereo `0.140`
/ C4 `0.0745`; CHOIR peak `0.0790` / rms `0.0167` / stereo `0.330` / C4
`0.0216`; grain VOX/STRINGS/GLASS/AIR peak `0.2284/0.2297/0.1816/0.0888`,
rms `0.0501/0.0393/0.0339/0.0136`, stereo `0.107/0.107/0.127/0.470`, all four
WAV hashes distinct. Worst-block WAVs saved at `build/lofi/step8_worst_keys.wav`
and `build/lofi/step8_worst_grain.wav`; note WAVs at
`build/lofi/step8_keys_{ep,bell,choir}.wav` and
`build/lofi/step8_grain_{vox,strings,glass,air}.wav`.

Host tests added: `sound/keys_grain_tests.blood` (EngineKind, keys EP/bell/
choir periodicity/distinctness, attack/tone/movement/release/repeatable seed,
12 voices, grain tables/seams/four variants/movement/tone/seed/12 voices),
`lofi/step8_tests.blood` (24 preset names/macros/variants, OCT+/OCT- engine
switch/presets/user slots, switch clears voices, keys/grain Core rendering/
pitch/tuning/macros/12 voices, deterministic scripted sequences),
`lofi_render/render_tests.blood` (engine/preset/variant script parsing and
rejection), `fw/store.blood` old/new record tests. `blood test sound lofi
lofi_render fw` -> 91 passed; full workspace `blood test` -> 356 passed;
`blood check` ok; `blood lint sound lofi lofi_render fw` -> 0 findings.

### Step 8 limitations

- Emulator-only verification; real-hardware validation of timing (especially
  128 KiB flash grain reads hitting the 32 KiB flash cache), panel timing,
  MIDI, watchdog, flash erase/program and retained RAM is still pending.
- Variant selection is preset-driven (saved with user presets); there is no
  dedicated variant encoder — switch presets or use OCT-/+ for engines.
- Grain uses short (0.37 s) periodic loops; Movement changes scan/density/
  chorus, not a pitched grain arpeggio. Grain output is mono per voice into
  the shared stereo effects chain.
- Old flash banks load as pad/variant 0; older pre-Step-8 firmware rejects
  banks containing engine/variant bits by treating them as invalid/empty.
- Step 8 does not add a sequencer, drums, per-voice layers/splits, or a
  separate sample-import path; the baked loops live in source/flash.


## Step 9: USB MIDI + USB audio (`fw.usb`, `fm1 usb`)

### Device descriptors and endpoints

`fw/usb.blood` is a hardware library module using only `fw.mmio` and fixed
RAM buffers (no allocation, integer/f32 only, const descriptor tables). It
implements a composite full-speed device:

- Device: VID `0x1209` (pid.codes), PID `0x4C4F`, bcdUSB 1.10, bcdDevice
  1.00, strings: manufacturer `FM-1`, product `FM-1 LOFI`, serial `LOFI-0001`.
- Configuration 1 (159 bytes, 3 interfaces):
  - interface 0 AudioControl (UAC1): AC header (1 streaming interface),
    input terminal USB streaming 2 ch (L/R), output terminal speaker;
  - interface 1 AudioStreaming: alt 0 idle; alt 1 (1 endpoint) with CS AS
    general (PCM), Format Type I (2 channels, 3-byte subframe, 24-bit,
    44,100 Hz), standard isochronous IN endpoint `0x82`
    (`bmAttributes=0x05` asynchronous iso data, `wMaxPacketSize=270`,
    `bInterval=1`) and CS endpoint;
  - interface 2 MIDIStreaming: MS header, embedded MIDI IN jack ID 1 and
    MIDI OUT jack ID 2, bulk OUT endpoint `0x01` (host -> device, 64 B) with
    endpoint CS, bulk IN endpoint `0x81` (device -> host, 64 B) with endpoint
    CS.

Standard requests handled: `GET_DESCRIPTOR` (device, configuration, strings
0..3 with multi-packet control IN), `SET_ADDRESS` (FADDR applied after status
stage), `SET_CONFIGURATION`, `GET_CONFIGURATION`, `GET_STATUS`,
`SET_INTERFACE`/`GET_INTERFACE` (audio alt 0/1), plus UAC1 sampling-frequency
`SET_CUR` (class OUT 3-byte data stage) and `GET_CUR`/`GET_MIN`/`GET_MAX`/
`GET_RES` returning 44,100. Unknown requests stall EP0. Bus reset
reconfigures endpoints and clears streaming state.

### Audio path and 44/45 packet slip

Line out and USB share the same rendered block: `write_half` writes the
24-bit words to the ALNK DAC buffer and, when USB audio is armed, packs the
same words into 8-byte FIFO slots (6 packed little-endian 24-bit stereo
bytes each, no extra float conversion). The FIFO holds 1,600 frames (36 ms)
at `0x01C58000`. On each 1 ms USB frame `service_audio` sends 44 or 45 frames
from the slip accumulator (`acc += 441176` in 1/10000-frame units; frames =
`acc / 10000`, remainder kept). That gives 44 frames normally and 45 about
every 8.5 ms (1,176 extra frames per 10 s = 44,117.6 Hz average). Missing
frames are replaced with silence and counted as underruns; streaming overflow
drops oldest frames and counts overruns. The host waits 15 ms after
SET_CONFIGURATION before class requests and alt 1 so the FIFO prefills ~20 ms
of audio; the FIFO level stays ~1,050 frames while streaming.

`lofi.core` splits a 128-frame block into two 64-frame ranges
(`render_block_front`/`render_block_back`, bit-identical to `render_block`
and covered by a host test) and calls `Usb.poll()` between them. That keeps
USB service intervals below 1 ms even on a 12-voice worst block, avoiding
isochronous underruns while preserving line-out/host render parity.

### USB-MIDI in

Host bulk OUT packets are unpacked by USB-MIDI CIN into a fixed 256-byte
ring; `poll_midi` drains it at the same 128-frame block boundaries as TRS
UART1 and feeds `Core.midi_byte`, so notes, CC1/74/64/120/123, clock and
GLO channel filter behave identically to TRS. `Usb.send_midi_packet` queues
one 4-byte event packet on bulk IN EP `0x81` and increments TX counts (lofi
does not transmit MIDI; available for tests/future).

### Diagnostics, UI and emulator surface

- Diagnostics: 12 new words at `0x01C55490..0x01C554BC` (48 words total, see
  the table above). `usb_flags=15` means configured + audio alt 1 + armed +
  started.
- UI: GLO footer line shows `USB ON/OFF A Fnnnnnn RXnnnn TXnnn OVnn SLnn`
  (configured, audio active, audio frames, MIDI RX/TX bytes, overruns,
  slip/extra-frame count; OV turns red if overruns or underruns are nonzero).
  Main page, controls, SAVE/safe/download screens and engine/GLO layouts are
  unchanged.
- Emulator state JSON (`fm1 state --json`) adds `usb_manufacturer`,
  `usb_serial`, `usb_midi_in_ep/out_ep/bytes`, `usb_audio_present/iface/ep/
  alt/rate/channels/bits/polls/packets/frames/bytes/underruns/errors/
  peak_l/peak_r/ring_bytes`.
- `fm1 usb [--session S] [--wav PATH] [--json]` reports the full USB host
  view: enumeration strings, endpoints, MIDI in/out packets/bytes and captured
  device->host MIDI hex (`midi_captured_hex`), UAC1 polls/packets/frames/
  bytes/underruns/errors/peaks, ring frames and optionally writes the bounded
  audio capture ring (last ~0.247 s = 10,920 stereo 24-bit frames converted
  to 16-bit stereo 44.1 kHz WAV). Host-side counters cover the whole run;
  the capture ring is bounded at 65,520 bytes (multiple of 6-byte frames).

### Step 9 verification

Commands:

```sh
nix develop -c blood build emulator.main --release -o /tmp/fm1-usb
nix develop -c /tmp/fm1-usb fw build lofi.main.entry --out build/lofi/fw --fwsc
nix develop -c env FM1=/tmp/fm1-usb sh lofi/emulator_step9_check.sh
```

The script builds lofi `.fwsc`, runs the emulator checks and (unless
`SKIP_PARITY=1`) the Step 5/7/8 parity scripts. Measured with the final build:

| Check | Result |
| --- | --- |
| Enumeration (`s9_enum`, 280 ms) | `attached=true configured=true failed=false`, VID `0x1209`, PID `0x4C4F`, manufacturer `FM-1`, product `FM-1 LOFI`, serial `LOFI-0001`; MIDI IN/OUT `0x81`/`0x01`; audio iface 1 alt 1 EP `0x82` maxp 270, 2 ch 24-bit 44,100 Hz; 112 polls, 4,941 frames (44.116 avg), 0 underruns/errors; GLO screen saved `step9_glo_usb.png` |
| USB-MIDI note C4 (`s9_usb_midi`) | host packet `[09 90 3C 64]` -> `last_note=60`, `held=1`, `voices=1`, `midi_bytes=3`, USB RX `3 B`/1 packet, host out 1 packet/4 B; USB WAV and line-out WAV both C4 dominant (line-out peak L `0.2326` / R `0.1907`, stereo `0.163`, C4 `0.0879` vs E4 `0.0002`/A3 `0.0004`); note-off `[08 80 3C 00]` -> `held=0`, RX `6 B`/2 packets, out 2 packets/8 B, 0 underruns |
| TRS MIDI coexistence (`s9_trs`) | UART1 note C4 still sets `last_note=60 held=1 voices=1 midi_bytes=3`; line-out WAV C4 dominant (peak `0.2071/0.2120`, stereo `0.187`, C4 `0.1047`); USB audio simultaneously streaming (`30,088` frames, 0 underruns/errors) |
| 10 s USB audio (`s9_usb_audio`, 10x1000 ms) | 9,832 polls / 9,832 packets, **433,764 frames** = floor(441176*9832/10000) exact, 44.1176 frames/ms average (1,156 extra frames contained in 45-frame packets; firmware slip count 1,155 with one packet queued); host underruns `0`, errors `0`, peak L `1,951,309` / R `1,689,705` (raw 24-bit); firmware diag `usb_frames=433,631`, `usb_packets=9,829`, `usb_slip=1,155`, `usb_overruns=0`, `usb_underruns=0`, `usb_flags=15`, `usb_ctrl=13`, `usb_fifo=1,057`; line-out `dropouts=0`, halves 3,445, peak `0.2326`; USB WAV last 10,920 frames: peak L `0.1774`/R `0.1831`, rms `0.0641/0.0706`, stereo `0.137`, Goertzel C4 `0.0856` vs E4 `0.0001`/A3 `0.0003`, SHA-256 `478b92e5e982aa53c58052953d4856c241f58de84a35a42d1acbba485067088b`; wall time **137 s** for 10 s guest (emulator compat-240; effective rate 44,117.575 Hz from the exact floor over 9,832 polls) |
| Worst block + USB (`s9_worst`) | grain Movement 1 + 12 voices + bed 1 + effects: `peak_voices=12`, `worst_refill=321,704` cycles = **34.65%** of 928,428 at 320 MHz (limit 324,950), `worst_engine=300,835`, USB 932 polls/packets, 0 underruns/errors/overruns; pad 12-key drone+bed worst was 315,426 cycles (33.97%) |
| Sizes / RAM / symbols | `.bin` `220,340 B`, `.fwsc` `238,612 B` (limit 400 KiB); ELF no double/soft-float or allocator symbols; stack entry `92,380 B` + `Core.new` `98,356 B` + ~28 KiB fixed = ~`219,408 B` (limit 400 KB) |
| Host/device parity | Step 5 105 blocks `79fff44f24bb39d7c128ff3435b6693f8967e363eb30f7d00dc2a96b8b41eb02`; Step 7 226 blocks `3bed1a6915a66df0e9db04b5fa28030527843c9eb695dd50562636ac7d6af8fb`; Step 8 keys 181 blocks `cff751b590c1f227823c6aca08a69d982962d7170285a1bc8f6d7752b52fab1e` and grain 181 blocks `c97f160c756b5599176ef57f5dd1b1df05d19d0ac4187030c9363058e4943e3c` — all byte-identical and unchanged |
| Tests | `fw/usb.blood` 3 tests (descriptor consistency, CIN lengths, slip cadence), `chip/usb_tests.blood` composite enumeration/audio/MIDI, `emulator/usb_tests.blood` state JSON + `fm1 usb` WAV/capture, `lofi/step9_tests.blood` 3 tests (status, split render equality, MIDI parser); existing chip/emulator/lofi/fw/sound tests and `blood check` pass; `blood lint fw lofi chip emulator` 0 findings |

Artifacts under `build/lofi/`: `step9_enum_usb.json/wav`,
`step9_enum_state.json`, `step9_glo_usb.png`, `step9_usb_midi*.json/wav`,
`step9_usb_midi_audio.wav`, `step9_trs_*`, `step9_usb_audio.json/wav`,
`step9_usb_audio_out.wav`, `step9_usb_audio_state.json`,
`step9_worst_usb.*`, `step9_syms.txt`.

### Step 9 gaps and choices

- Real Mac exposure is untested: descriptors follow USB MIDI 1.0 and UAC1
  (device class 0, 3 interfaces, no IAD, no explicit feedback endpoint,
  asynchronous iso IN with 44/45 frames). A real Mac may accept this
  directly, or may want a UAC2 descriptor/feedback endpoint/Windows-style
  MIDI jack naming; that needs a hardware/laptop session. UAC1 24-bit stereo
  44.1 kHz was chosen because it matches the plan and the MPC's 24-bit/44.1k
  recording format, with adaptive 44/45 sample slip for the 44,117.6 Hz
  clock rather than resampling (the 0.000047 Hz residual is absorbed by the
  36 ms FIFO).
- No 10-minute Mac recording was possible without hardware; the emulator
  verified 10 s with 0 dropouts/underruns/overruns (433,764 frames exact).
- The emulator models the MUSB FS register window at the byte-map level, not
  real FIFO/DMA timing: SIE register accesses consume `hz/1MHz` cycles,
  isochronous endpoint polling is one packet per 1 ms host frame, and USB
  bus reset/pull-up behavior is simplified. Endpoint TXMAXP is treated as
  8-bit in the model while the descriptor carries `wMaxPacketSize=270`;
  firmware sets the ISO TXCSR2 bit and relies on the model's 1023-byte iso
  path. Real hardware endpoint FIFO sizing/double-buffering and D+ pull-up
  timing need validation (and maybe a hardware ISR/priority split if the main
  loop cannot service USB in time at 360 MHz; the split 64-frame render keeps
  service intervals under 1 ms in the emulator).
- The emulator host delays audio alt setting 15 ms after SET_CONFIGURATION
  to let firmware prefill its FIFO. A real Mac may open the stream faster; the
  firmware primes one packet immediately on SET_INTERFACE and fills the FIFO
  from the first rendered blocks, but a real-laptop enumeration/streaming
  test could reveal startup underruns.
- USB-MIDI TX from lofi is API-only (no MIDI-out jack/monitor path yet);
  USB audio is playback only (device -> host); no USB host mode on the FM-1
  is modeled. USB capture ring is bounded (~0.25 s) and the CLI WAV is 16-bit
  (the device stream itself is 24-bit); host counters cover whole runs.
- Audio sample-rate class requests accept 44,100 (and store 48,000 without
  changing the actual engine rate); only 44,100 is advertised in the format
  descriptor. USB audio is not available in safe/download screens (main
  returns before USB init), matching audio off there.
