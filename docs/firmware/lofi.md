# Step 5: `lofi` pad firmware with presets and safe boot

Status: implemented and verified in the emulator. Not yet run on hardware.
Full module/API details, test list and caveats are in
[`lofi/README.md`](../../lofi/README.md) and
[`fw/README.md`](../../fw/README.md).

## What exists

- `lofi.main.entry` builds with the unchanged toolchain:
  `fm1 fw build lofi.main.entry --out build/lofi/fw --fwsc`
  (`--fwsc` produces `fw.elf`, `fw.bin`, `fw.fwsc`).
- `sound` pad engine state at 44,117.6 Hz, 128-frame ALNK0 halves,
  `fw.panel` scanning, `fw.screen` one-page UI, fixed velocity, 12 voices.
- Keys F3..G5 play notes; encoders 0..6 are Tone, Movement, Attack, Release,
  Tape, Space, Bed (1/16 per detent). EDIT enters preset browse (advancing one
  preset); encoder 1 (PRESETS) then browses built-ins + stored user presets
  instead of changing Movement; note keys/PLAY/HOME/SAVE leave browse.
  PLAY = all notes off; FX toggles dry bypass; SAVE requests a real flash
  save (`SAVE: WAIT` until no held/active voices, stopping ALNK0 around the
  ~18 ms erase so the gap is muted, then `SAVE: OK`/`FAIL`/`FULL`); HOME
  clears status; master pot is read and shown.
- **`fw.store` / `fw.flash`** (new): two alternating copies in the unused
  16 KiB gap `0x93000..0x97000` (A `0x93000`, B `0x94000`; 2 sectors reserved).
  Header magic `LFPB`, version 1, sequence, payload length, payload CRC-16
  and header CRC-16; payload `LPB1` with 16 × 32-byte preset records (name,
  7 u16 fixed-point macros, used/dry flags). Save validates the bank and
  JEDEC id (`0x856014` Puya or `0xB36014` UC25HQ80), erases the inactive
  copy, programs payload pages, verifies readback, then programs the 32-byte
  header with sequence+1 last and verifies. Power cut at ops 1..5 leaves the
  old copy valid and new invalid; op 6 (past the 5 ops) completes the new
  copy. Load validates both copies and picks the highest valid sequence,
  falling back to the older copy on corruption. Never writes app area
  `0x4000..0x93000`, stock resource/USR/calibration areas, or `0xFF000`.
- **`fw.safe`** (new, no dependency on store): P33 2 s watchdog setup/feed,
  48-byte retained state at `0x01C1F000` (low RAM gap outside app stack/DMA,
  magic `SAFE`, version, boot count, reset cause, crash kind/detail/PC,
  trap kind/expr/fn, CRC-16). Every start increments boot count and clears
  confirmation; `mark_success()` after the first complete UI frame clears it;
  after two failed starts the next start opens SAFE MODE with audio/storage
  off, screen diagnostics, PLAY=retry (clear + soft reset). Trap mailbox
  (`0x01C6FFF0`) and P33 reset cause are captured; PC needs
  `save_crash(...)` hook (CPU PC not readable). REC+PLAY at power-on gives
  DOWNLOAD MODE (audio/storage off) then writes `usb_update_mode\0` at
  `0x01C7FD80` and soft-resets per m-bootloader SPEC 4.2.
- Safe screen: `SAFE MODE`, `AUDIO OFF`, `STORAGE OFF`, boot count, reset
  cause, crash kind/detail, trap/PC when known, `PLAY: RETRY`; download
  screen: `DOWNLOAD MODE`. Diagnostics status is `0x100` (safe) or `0x101`
  (download); normal mode publishes 22 u32 words at `0x01C55400` adding store
  status/seq and preset count.
- `lofi_render` host utility renders the same pure `Core` to WAV; flash code
  is only on boot/save/UI paths, not in `render_block`.
- `lofi/emulator_step5_check.sh` builds lofi + `probe_store`/`probe_safe`
  and checks cuts 1..5 vs 6 with reboot, lofi two-save persistence, two
  failed starts → safe screen, retained-state safe screen and download combo.
  `FM1_FLASH_CUT=N` (on `fm1 run`/`open`) sets chip flash cut relative to the
  current op count.

## Verification summary

Run in the emulator (`compat-240`) with the final build:

| Check | Result |
| --- | --- |
| Scripted parity (C4/F3/E4 block script, 105 blocks) | device and host WAV both byte-identical, SHA-256 `13f1c498e7956ec0134aa170f41c4597d1d0a2c82fa515c2ef65b97854d1b0b4` |
| 12-key chord, 500 ms | peak voices 12, peak audio 0.6242, dropouts 0 / 170 halves |
| Worst block in emulator | full refill `292,914` cycles = **31.55%** of a 128-frame block at 320 MHz (35% budget = `324,950`); engine `282,890` = 30.47% |
| App size | `lofi.bin` 38,892 B; `.fwsc` 58,388 B; `.elf` text 38,876 / data 0 / bss 2,264 |
| Stack / RAM | entry frame 88,744 B, `Core.new` transient 85,676 B (~174 KB stack peak + ~24 KB fixed DMA/screen; budget 400 KB); retained safe state at `0x01C1F000` outside both |
| Double-precision / soft-float helpers | none in linked ELF (`pi32v2-nm` check) |
| Allocation after startup | none; no `malloc`/alloc call linked (runtime `free` string helper remains but no allocation path) |
| Preset store | Save → USER 01, seq 1; second save cut at flash op 6 → fail, old seq 1 kept; no-cut second save → seq 2; `probe_store` power cuts ops 1..5 → old seq 1 survives soft reset/reload, cut 6 → new seq 2 copy B survives soft reset/reload |
| Safe boot | `probe_safe` two failed starts (boot counts 1,2, soft resets) → third start SAFE MODE, screen lit, audio halves 0; lofi retained-count=2 → status `0x100`, audio halves 0 |
| Download combo | REC+PLAY at power-on → status `0x101`, marker `usb_update_mode\0` at `0x01C7FD80`, soft reset cause 0x40, audio halves 0 |
| Checks | `blood check` ok; `blood lint fw lofi lofi_render` 0 findings; full workspace `blood test` pass |

Artifacts under `build/lofi/` (gitignored): `fw/fw.{elf,bin,fwsc}`,
`lofi_device_parity.wav`, `lofi_host_parity.wav`, `lofi_worst.wav`,
`note_C4.wav`, `note_F3.wav`, `screen_boot.png`, `screen_worst.png`,
`ui_*.png`.

## Notes and limits

- Everything flash/safe is emulator-verified only: real flash erase/program
  timing (~18 ms/sector) with interrupts off, both flash chips (Puya and
  UC25HQ80), P33 watchdog/reset, retained RAM across reset and whether the
  stock bootloader/m-bootloader touches `0x01C1F000`, boot-time panel keys,
  and ROM download mode all need hardware validation. The store code accepts
  both JEDEC ids and uses the shared command set, but only the emulator's
  Puya default was exercised end-to-end.
- `sound.Engine.init/set_macro/render` and `sound.effects.read_ring` pull
  compiler-rt double/soft-float helpers on pi32v2 (`std.f32.exp` cold path,
  f32↔u64 conversions). `lofi` works around this locally with a pure-f32
  `Core` render loop, u32 chorus/tape indices, table `exp2`, and u16 fixed
  point preset macros; `sound` needs an f32-only configure/exp path and u32
  index conversions for the workaround to go away.
- `Core.new` is `@inline(never)`; the transient during `Core.new` overlaps
  the fixed DMA/scratch window before init, which is why retained safe state
  lives in low RAM at `0x01C1F000` (between m-bootloader's 0x1C02000..0x1C0A800
  and the 0x1C20000 download-loader slots) rather than in the DMA gap.
- Crash PC is not captured automatically on a raw watchdog reset (CPU PC not
  readable from firmware); trap mailbox kind/expr/fn and P33 reset cause are
  captured. No real unit has run this firmware yet.
