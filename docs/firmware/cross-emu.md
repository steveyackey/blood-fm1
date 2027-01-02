# Cross-emulator verification: lofi and demos on our emulator and fm1-live

Repeatable cross-emulator check for the custom firmware on both the Blood
emulator (`fm1`) and the Rust reference emulator (`fm1-live`). Run on
2027-01-02 from `main` with `/tmp/fm1-all` (Blood release,
`compat-240`) and
`~/.cache/blood-fm1/refs/emu/target/release/fm1-live`. Nothing was flashed or
run on real hardware.

Script: [`lofi/cross_emu_check.sh`](../../lofi/cross_emu_check.sh). All
artifacts land under `build/cross-emu/` (gitignored), including
`hashes.txt`, per-package `our.raw` / `ref.raw`, check JSON, reference bench
JSON/logs, reset traces, and `refshot/work/lcd.ppm`.

```sh
# Build the emulator (or use existing /tmp/fm1-all):
nix develop -c blood build emulator.main --release -o /tmp/fm1-cross

# Builds lofi (build/lofi/fw) and the demo packages (build/cross-emu/<demo>),
# runs both emulators, compares PCM/LCD/diagnostics and exits nonzero on an
# unexpected mismatch:
nix develop -c env FM1=/tmp/fm1-cross sh lofi/cross_emu_check.sh
# or: nix develop -c env FM1=/tmp/fm1-all sh lofi/cross_emu_check.sh

# Optional environment:
#   FM1_REF=...      reference fm1-live binary
#   OUT=...          output directory (default build/cross-emu)
#   MS=8000          catalog script length for lofi + demos
#   DEMOS="screen_bars led_blink audio_tone button_tone sound_pad"
#   SKIP_BUILD=1     reuse existing packages
```

The 8 s Blood-emulator checks are the slow part (about 2.5-3 min wall each,
run in parallel; the final run took about 3 min with a background catalog run
active). Reference runs are fast (0.01-6 s each). Runtime is dominated by the
`compat-240` instruction-by-instruction Blood emulator, not by comparison.

## What the script checks

1. **Build and hashes.** Rebuilds `lofi.main.entry` into `build/lofi/fw` and
   builds five demo packages into `build/cross-emu/<demo>` with `--fwsc`;
   records SHA-256 of every `.bin`/`.fwsc` in `build/cross-emu/hashes.txt`.
2. **Catalog script at 8,000 ms on both emulators** (`lofi` + all demos):
   `2000:C4,2000:m903c64,3500:C4^,3500:m803c00,5000:PLAY`.
   - Reference: `FM1_BENCH_WAV`, `FM1_BENCH_KEYS`, `FM1_BENCH_JSON`,
     `FM1_RESET_TRACE=1`, `FM1_DUMPRAM`, plus `--shot MS --lcd-only` for the
     screen.
   - Ours: `fm1 check <pkg> --ms 8000 --pcm ... --json` (same fixed script),
     and `fm1 open/input/run/audio/screen/memory` for custom scripts.
3. **LCD comparison.** Reference `--shot MS --lcd-only` writes a 240x240 P6
   PPM using RGB565→RGB888 bit replication. Our check/session screen hash is
   `board.Screen.hash64`: FNV-1a 64-bit over RGB565 little-endian (low byte
   first for every pixel). The script inverts the reference PPM's exact
   bit-replicated RGB888 map back to RGB565 and computes the same FNV hash.
   Method verified against the known `screen_bars` hash
   `0x7764c0844a9be425`.
4. **Short lofi catalog screen+audio check (1,000 ms)** comparing full PCM and
   LCD frame hash.
5. **Controls/MIDI script (600 ms):**
   `30:e0:8,30:e1:8,30:pot:700,100:ENV,110:ENV^,130:SEL,140:SEL^,200:C4,
   260:m904064,350:C4^,400:OCTUP,420:OCTUP^,440:GLO,450:GLO^,480:e0:4,
   500:GLO,510:GLO^` — two encoders (Tone/Movement), master pot, ENV/SEL
   buttons, C4 key, TRS MIDI E4 note, key release, engine switch to `keys`,
   GLO page, encoder on GLO, GLO back to main page. Compares PCM, LCD hash
   and 48-word diagnostics read from both emulators (`FM1_DUMPRAM` vs
   `fm1 memory`).
6. **C4 pitch (500 ms):** key C4 down 150 ms, up 350 ms; exact PCM plus a
   Goertzel C4/E4/A3 check on the held-note window (200-300 ms).
7. **USB (600 ms):** C4 key 100-350 ms, USB-MIDI note-on `90 3c 64` at
   200 ms and note-off `80 3c 00` at 450 ms over `--usb`. Reference:
   `--shot 600 --usb --lcd-only` with `FM1_USB_SEND`, `FM1_USB_WAV`,
   `FM1_DUMPRAM`; ours: `fm1 input` `u903c64`/`u803c00`, `fm1 usb --wav`,
   memory diagnostics. Compares core USB-MIDI state and inspects our UAC1
   capture audio.
8. **Demo firmware behavior:** boot/run with no resets, unknown accesses,
   exceptions or dropouts; line-out PCM; LCD (screen_bars bars; all-black
   hash for no-LCD demos); checks our `fm1 check` gate reasons and reference
   `starvedHalves=0`.

Both emulators start lofi with equivalent erased flash: no saved user bank
(`store_status=0`, `preset_count=8`, built-in presets only), matching our
fresh `fm1 check`/session and reference `--fwsc` boot.

## Results from the final run

```text
PASS  lofi catalog 8s           our check PASS, 0 faults; ref resets none; PCM byte-identical (1410560 B, 352640 frames); 8 s LCD hash 0x1364e78fbefe74d9 identical
PASS  lofi screen+audio 1s      PCM byte-identical (175616 B), LCD 0x1d0ef028a8a57a55 (nonblack=57600)
PASS  lofi controls+MIDI 600ms  PCM byte-identical (104960 B), LCD 0xaa55518b41091814, diag 38/48 words match (cycle-counter + USB host-stream words excluded)
PASS  lofi C4 pitch 500ms       PCM byte-identical (87040 B, peak 0.0854); Goertzel C4=0.0174 vs E4=0.0001 A3=0.0001
PASS  USB MIDI+audio 600ms      USB-MIDI 2 packets/8 B match; core diag 38/48 words match; our UAC1 audio 10920 frames, peak 0.0746, C4=0.0099>E4=0.0001/A3=0.0002; reference cannot record 24-bit USB audio
PASS  demo screen_bars 8s       audio silent; LCD 0x7764c0844a9be425 (8 bars, frames=2, 8 colors); no faults
PASS  demo led_blink 8s         audio silent; LCD 0x2d9ab45bcfc84b25 (all black); no faults
PASS  demo audio_tone 8s        audio byte-identical (1411584 B, peak 1.0000); LCD 0x2d9ab45bcfc84b25; no faults
PASS  demo button_tone 8s       audio byte-identical (1411584 B, peak 1.0000); LCD 0x2d9ab45bcfc84b25; no faults
PASS  demo sound_pad 8s         audio byte-identical (1411072 B, peak 1.0000); LCD 0x2d9ab45bcfc84b25; no faults

10/10 checks passed
```

### Firmware hashes (fresh build from this tree)

| Package | SHA-256 |
| --- | --- |
| `lofi` `fw.bin` | `415addadc66ffc92fff0ae419f331a6123cc73f153d7d902930f194541eb33af` |
| `lofi` `fw.fwsc` | `5229ec72af92bfc90ef016dc5c16ab70b7255ace918bf53b495fa0366e68607f` |
| `fw.demo_screen_bars` `fw.fwsc` | `0db9529f2f88604a2833939d003eb01999163955397cb569e2d3806a7545b4b6` |
| `fw.demo_led_blink` `fw.fwsc` | `a5844c1bb884ed01b3c66101665ac55a7ef6727de872f25b859c62c55b1376cf` |
| `fw.demo_audio_tone` `fw.fwsc` | `2cfd7ff7def6c1064c749d867fc38cdc80dd96ffb79b92cb76832bb23e9affa3` |
| `fw.demo_button_tone` `fw.fwsc` | `8e93a5d7ad9926126758b3954ae939be7f769a50a66284eebca3372297db4d0f` |
| `fw.demo_sound_pad` `fw.fwsc` | `a3967d8c5ffb11694d46f9df3e2b32ee54d9f424f1c1612435d00bf9fa0160a0` |

### Line-out PCM details

| Run | Our PCM | Reference PCM | Comparison |
| --- | --- | --- | --- |
| `lofi` catalog 8 s | 1,410,560 B = 352,640 frames (2,755 halves), peak `0.25787`, check PASS, 0 faults, 0 resets | 352,640 frames, `2.52 s` wall, `3.17x` realtime, `761.8 M` insn/s, starved 0, no resets | Full PCM byte-identical (SHA-256 `987148b94a8a09025f06076fc50980f5ec0eaf13c9be12ddeff4babbebb2e47c`); 8 s LCD hash identical |
| `lofi` 1 s | 175,616 B (43,904 frames), peak `0.00650`, SHA-256 `d66b35997523066373ad3234ca4d4e577383d11f7177b9ccadbb0a9b2dd05d51` | 43,904 frames, `0.32 s` wall, `3.09x`, starved 0 | Full PCM byte-identical |
| `lofi` controls+MIDI 600 ms | 104,960 B (26,240 frames), peak `0.1322`, SHA-256 `4f9dbc2950bc0d398b447aecf8525dc4491f61b50fd2eceb5e2b502577195e1e` | 26,240 frames, `0.22 s` wall, `2.70x`, starved 0 | Full PCM byte-identical |
| `lofi` C4 pitch 500 ms | 87,040 B (21,760 frames), peak `0.0854`, SHA-256 `32d8f9c2f10658f66797c7f66ff59068787dfd94d9273983a7cdaf542d64d486` | 21,760 frames, `0.19 s` wall, `2.66x`, starved 0 | Full PCM byte-identical; C4 Goertzel `0.0174` vs E4 `0.0001` / A3 `0.0001` |
| `demo audio_tone` 8 s | 1,411,584 B (352,896 frames), SHA-256 `7e37bddc31fd2810e5c0b54fba486e9f147411701e1214af81be0ef99afe9cb8` | 352,896 frames, `0.38 s`, `21.3x`, starved 0 | Full PCM byte-identical |
| `demo button_tone` 8 s | 1,411,584 B, SHA-256 `8ce19001c0003b91004ef8acd9a96a7e26ee1a1cb16f3af774d4b7c79964ccef` | 352,896 frames, `3.51 s`, `2.28x`, starved 0 | Full PCM byte-identical |
| `demo sound_pad` 8 s | 1,411,072 B, SHA-256 `bb32003411207f431930b5de48edf58825923119cc32180292d07532c711aaf0` | 352,768 frames, `2.67 s`, `3.00x`, starved 0 | Full PCM byte-identical |
| `demo screen_bars` 8 s | silent, 0 B | silent, 0 frames, `0.012 s`, `685x`, starved 0 | Both silent; both report `audioFrames=0` |
| `demo led_blink` 8 s | silent, 0 B | silent, 0 frames, `5.92 s`, `1.35x`, starved 0 | Both silent |

`audio_tone`, `button_tone` and `sound_pad` show peak `0.99997` because their
negative 24-bit half (`0x00C00000`) is read as a positive `u32` and clamped to
`+32767` by both emulators' 24-bit→16-bit capture conversion; the bytes are
identical on both.

### Screen details

| Run | Our LCD hash | Reference LCD hash | Notes |
| --- | --- | --- | --- |
| `lofi` 1 s | `0x1d0ef028a8a57a55` | same | 57,600 nonblack, 8 colors, 16 frames |
| `lofi` controls+MIDI 600 ms | `0xaa55518b41091814` | same | main page after GLO page round-trip; 10 frames (GLO footer itself differs only in USB counters) |
| `lofi` catalog 8 s | `0x1364e78fbefe74d9` | same | 57,600 nonblack, 8 colors, 121 frames |
| `demo screen_bars` 8 s | `0x7764c0844a9be425` | same | 57,600 nonblack, 8 bars/8 colors, frames=2, revision=57601 |
| `demo led_blink`, `audio_tone`, `button_tone`, `sound_pad` | `0x2d9ab45bcfc84b25` | same | all-black framebuffer; no SPI screen output |

### Controls/MIDI diagnostics

48 diagnostic words were read from both emulators at 600 ms (our
`fm1 memory 0x01C55400`; reference `FM1_DUMPRAM` at the same address). 38/48
match, including all core state: `blocks=207`, `pot=700`, `last_note=64`,
`midi_bytes=3` (TRS MIDI E4), `macro0=54`, `macro1=30`,
`flags=19` (HOLD + CHORD + clock-follow), `midi_channel=2`, `page=0`
(GLO toggled on and back), `engine=1` (`keys`), `variant=0`, `preset=0`,
`preset_count=8`, `store_status=0`, `peak_voices=6`, `voices=0`, `held=0`.

The 10 excluded words are the 4 cycle-counter-derived diagnostics
(`worst_refill`, `worst_engine`, `last_refill`, `enable_cycle`) and 6
USB host-stream words (`usb_flags`, `usb_frames`, `usb_packets`, `usb_slip`,
`usb_ctrl`, `usb_fifo`) — see below. In the USB-MIDI test the full 48-word
comparison also matches the MIDI fields (`midi_bytes=6`, `usb_midi_rx=6`,
`usb_midi_pkts=2`, `usb_rate=44100`, `last_note=60`, `held=0`) while the
reference's USB audio packet counters differ slightly from ours.

### USB results

- Both enumerate VID `0x1209`, PID `0x4C4F`, product `FM-1 LOFI`, MIDI
  endpoints `0x81`/`0x01`; reference logs `2 packets out` with
  `usb out: 90 3c 64` and `usb out: 80 3c 00`, matching our
  `midi_out_packets=2`, `midi_out_bytes=8`.
- Our emulator captures the UAC1 24-bit stereo stream: 432 polls/packets,
  19,058 audio frames, 0 underruns/errors, bounded ring 10,920 frames, WAV
  peak `0.0746`, C4 `0.0099` vs E4 `0.0001` / A3 `0.0002`.
- Reference's `FM1_USB_WAV` only decodes 16-bit samples. It prints
  `usb audio: 3-byte samples are not decoded (16-bit only); nothing recorded`
  and writes 0 bytes; its log also reports 416 audio packets with 0 samples
  (0 empty, 0 underruns) while its firmware diag counted `usb_flags=15`,
  `usb_frames=20117`, `usb_packets=456`, `usb_slip=53`, `usb_ctrl=9`,
  `usb_fifo=235` (ours: `15/19058/432/50/13/1038`). This is a reference
  emulator limitation, not a firmware difference; 24-bit USB audio remains
  emulator-verified only on our side and needs a real Mac/unit test.

## Known differences and reasons

1. **Reference core cycle counter is unimplemented (reads 0).**
   `docs/emulator/hardware.md` and `chip/README.md` model `0x1EEE218/21C`
   (gated by `DBG_CON 0x1EEE344` bits 0..2), and `fw.clock`/`lofi.main` read
   `0x1EEE218`. Reference `fm1-live` returns 0 from that address. lofi's
   `fw.safe.maybe_feed(last_feed, now)` used to see `0 - 0` forever and
   never fed the P33 watchdog, so the first cross run had reference resets at
   2000/4000/6000 ms. `maybe_feed` now also feeds when the counter reads `0`
   (harmless extra feed on hardware at boot). After that fix the reference
   runs 8 s with 0 resets and 0 starved halves, and full line-out PCM is
   byte-identical to ours (1,410,560 B, 352,640 frames, SHA-256
   `987148b94a8a09025f06076fc50980f5ec0eaf13c9be12ddeff4babbebb2e47c`).
2. **Reference USB audio capture is 16-bit only.** lofi's UAC1 descriptor is
   24-bit (3-byte subframes), so reference `FM1_USB_WAV` records nothing;
   our emulator captures and validates the stream (bounded ring, last
   10,920 frames). Reference USB host enumeration/streaming counters also
   differ slightly (`usb_frames/packets/slip/ctrl/fifo`), so those six
   diagnostics are excluded from cross-emulator equality; MIDI and core
   state match. Our sessions attach/enumerate USB automatically; reference
   needs `--usb`.
3. **Demo catalog-gate statuses.** `fm1 check`'s catalog gate requires a
   complete non-blank LCD frame and at least 4 s of audio. `screen_bars` has
   no audio (`short audio: got 0 bytes (< 176400)`) and `led_blink`,
   `audio_tone`, `button_tone`, `sound_pad` have no LCD (`screen no_spi`);
   their check results are therefore `fail` for those gate reasons only,
   while `stopped=limit_guest`, `resets=0`, `unknown_accesses=0`,
   `exceptions=0`, `dropouts=0` on both emulators and all PCM/LCD hashes
   match. The script accepts only those specific gate reasons.
4. **Trailing PCM length tolerance.** Reference `--bench` may end a chunk
   (up to 100k instructions) after the exact 240 MHz cycle limit used by our
   `check`, so the script allows at most 1024 trailing bytes difference for
   catalog runs after requiring an exact prefix match. In this run every
   comparison had length delta 0 B.
5. **Screen comparison representation.** Our screen hash is RGB565 FNV-1a;
   reference PPM is RGB888 with bit replication. The script inverts that map
   and verifies the same hash; every compared frame matched.
6. **Repeatable seed.** lofi's default `repeatable=false` still uses the
   fixed boot seed `20270102`; both emulators execute the same deterministic
   RNG stream, so no repeatable mode was needed for byte-identical PCM.

## What still needs real hardware

- lofi watchdog feeding on a real P33/CPU, including the cycle-counter
  fallback when `0x1EEE218` reads 0 and the normal 2 s timeout behavior.
- UAC1 24-bit stereo USB audio on a real Mac (and reference's 16-bit-only
  capture limitation).
- Flash store/presets/safe-mode/download on real flash chips, TRS MIDI wiring
  and timing, panel encoder timing, and real cycle cost vs the 240 MHz
  `compat-240` instruction model (including the 128 KiB grain table against
  the 32 KiB flash cache).
