# `fw`: FM-1 hardware library, Step 2

Step 2 of the custom firmware plan ([`docs/firmware/README.md`](../docs/firmware/README.md)).
This package is the only layer that touches hardware. It is a Blood
workspace member (`caps: []`, `deps: [sound]`, FFI symbols matching the
generated platform shim: `fw_entry`, `fw_read8/16/32`, `fw_write8/16/32`,
`fw_barrier`). All register accesses go through `fw.mmio`, which declares the
same `Mmio` extern service as `firmware/mmio.blood` and therefore links with
the existing `fm1 fw build` output without changes.

`store` (flash presets) and `safe` (watchdog/boot counter/crash log) belong to
Step 5 and are intentionally not implemented in this step.

## Modules

| File | Public API | Hardware |
| --- | --- | --- |
| `mmio.blood` | `peek8/16/32`, `poke8/16/32`, `barrier` (`needs { Mmio }`) | volatile shim |
| `clock.blood` | `measure() -> ClockInfo`, `detect_mhz() -> u32`, `classify_mhz`, `cycles_for_us`, `us_from_cycles` | core cycle counter `0x1EEE218`, TIMER4 `0x10800..08`, PLL regs `0x119A0/A4` |
| `irq.blood` | `set_vector/get_vector/clear_vectors`, `configure/enable/disable`, `configure_audio/timer5/midi`, `pending/pending_word`, `raise_soft/clear_soft`, `timer5_setup/stop/count/pending/poll`, `audio_pending/ack/poll` | IRQ controller `0x1EEF000..`, vector table `0x1C7FE00`, TIMER5 `0x10900`, ALNK pending `0x12E08` |
| `audio.blood` | `Audio.new/at`, `Audio.frames`, `half_bytes`, `f32_to_pcm24`, `write_frame`, `Audio.fill_silence/setup/enable/stop/next_half`, `render_engine_into`, `Audio.start_engine/poll_engine` | ALNK0 `0x12E00..20` stereo 24-bit DMA |
| `screen.blood` | `swap16`, `rgb565`, `pack2`, `window_bytes`, `init(baud, full_panel)`, `init_fast`, `init_slow_fallback`, `set_window`, `begin_frame`, `send_pixels`, `dma`, `flush_full`, `backlight`, `full_panel_setup` | SPI1 `0x11D00..10` + PC8 D/C, PA2 backlight |
| `panel.blood` | `key_at`, `is_note_key`, `note_of_control`, `key_row_col`, `quadrature_step`, `pack_rows`, `read_rows`, `shift_word`, `select_column`, `drive_led_rows`, `read_adc/read_pot/read_battery`, `Panel.new/scan/set_leds/encoder_steps/take_encoder_clicks` | GPIO A/B/H, 74HC595 columns, matrix rows, LEDs, SARADC `0x13100/04` |
| `midi.blood` | `Parser.new/reset/feed`, `MidiEvent`, `Midi.new/at/init/latch_count/poll_byte/poll_event` | UART1 `0x12100..28`, RX-DMA ring at `0x1C56000` |

### Clock

`clock.measure()` asks the hardware rather than guessing from the loader:
at least 240 TIMER4 ticks (10 µs at 24 MHz) are timed against the core cycle
counter, and the ratio is snapped to 360 MHz (V15), 320 MHz (V16) or 240 MHz
(the emulator's `compat-240` profile). Unknown rates report the nearest
10 MHz. `ClockInfo` also records raw cycle/T4 counts and PLL0 words.

### Interrupts: current runtime limit

A `@export` Blood function's address is not exposed to Blood source, and the
runtime keeps one TLS arena/state block. The safe Step 2 approach is therefore
main-loop polling with CPU interrupts left disabled by `crt0.S`'s `cli`:
`fw.audio` polls ALNK0's pending bit, `fw.irq` provides TIMER5 and audio
pending/ack helpers, and `fw.midi` polls UART1's RX ring. The controller
configuration, priorities, software-pending and vector helpers are present,
and `set_vector(number, raw_handler_addr)` writes the shared vector table at
`0x01C7FE00`, but `fw` does not install a Blood handler itself. Enabling a
source whose vector is zero while interrupts are enabled would dispatch to
address 0. A future trampoline/runtime entry point (more-blood step 2
follow-up) can fill the vector table without changing this module.

### Audio

ALNK0 is set up as 24-bit stereo, two halves of 128 stereo frames = 256
32-bit words (2.90 ms) per half. Samples are signed 24-bit values in the low
24 bits of each word (`f32_to_pcm24` clamps and scales by `8388607`). The
fixed buffer starts at `0x01C50000` and is 2,048 bytes:

| Range | Use |
| --- | --- |
| `0x01C50000..0x01C50800` | audio two-half DMA buffer (2,048 B) |
| `0x01C50800..0x01C55300` | screen 240×40 strip buffer (19,200 B) |
| `0x01C56000..0x01C56100` | MIDI UART ring (256 B) |
| `0x01C6F000..` | status words used by demos (legacy locations) |
| `0x01C6FFF0..0x01C6FFFF` | Blood trap mailbox |

`render_engine_into` uses two 1 KiB stack f32 buffers and writes directly to
the finished half; it never allocates. `sound.Engine` is about 96 KiB and is
kept as a stack value in `demo_sound_pad` (top of the main stack is
`0x01C7C000`; the Engine frame sits well above the fixed buffers). No mutable
globals exist in Blood; putting the Engine in a future `fw` static slot would
need a linker-script reserved symbol. As long as the stack value is used,
keep the stack below ~`0x01C56000` free of large frames.

### Screen

`init_fast()` uses SPI1 baud 4 (~12 MHz) and the minimal ST7789 sequence used
by the existing demos (`01 11 3A 36 21 29`); it reproduces the demo hash and
frame/revision counts exactly. `init(baud, true)` / `init_slow_fallback()`
send the full M-VAVE/newer-panel register table (`B2 B7 BB C0 C2 C3 C4 C6 D0
E0 E1`) and choose baud 15 (~3.75 MHz) in the fallback. Before the full
table the driver sets an intentionally empty CASET window (`x0=256 > x1=0`);
the emulator's ST7789 model only knows command argument lengths for 2A/2B/36/
3A and would otherwise treat unknown-command argument bytes as pixels. With
the empty window the full setup changes neither pixels nor revision/frames.
Frames are streamed from the 240×40 strip buffer inside one full-screen RAMWR
stream (`begin_frame()` then `send_pixels()` per strip), so the panel sees one
complete frame.

### Panel

`Panel.scan(delay_iters)` scans all 11 columns through the two 74HC595s,
decodes 41 controls (27 note keys controls 14..40 = MIDI F3..G5, 14 buttons
controls 0..13), samples all 7 quadrature encoders (4 steps per detent,
clockwise = +1), updates `keys/pressed/released/last_key1/scans`, and drives
the four LED lines multiplexed with the active column. `chase_enabled` runs
the four-row LED chaser; otherwise `leds` is a 41-bit steady LED mask. Low
level helpers (`select_column`, `read_rows`, `drive_led_rows`, `delay`) remain
public. The master pot is SARADC channel 4 (battery channel 3), read by
`read_pot()`/`read_battery()` (`read_adc(channel)`, 10-bit result).

### MIDI

`Midi.init()` configures UART1 RX DMA into a 256-byte ring; `poll_byte()`
latches the received count through CON RDC/HRXCNT and drains the ring with no
allocation. `Parser.feed(byte)` handles running status, note on/off (velocity
0 note-on is note-off), control change, program change, 14-bit pitch bend,
system real-time bytes (`F8/FA/FB/FC/FE/FF`) without disturbing running
status or partial messages, system common clearing running status, and
ignores SysEx payload until `F7`.

## Demo firmware ports

The four existing demos were ported to `fw` entries; all build with the
unchanged `fm1 fw build`:

```sh
nix develop -c blood build emulator.main --release -o /tmp/fm1-fw
/tmp/fm1-fw fw build fw.demo_screen_bars.entry --out /tmp/fw-screen --fwsc
/tmp/fm1-fw fw build fw.demo_led_blink.entry   --out /tmp/fw-led    --fwsc
/tmp/fm1-fw fw build fw.demo_audio_tone.entry  --out /tmp/fw-audio  --fwsc
/tmp/fm1-fw fw build fw.demo_button_tone.entry --out /tmp/fw-button --fwsc
/tmp/fm1-fw fw build fw.demo_sound_pad.entry   --out /tmp/fw-pad    --fwsc
```

Run through a session:

```sh
fm1() { /tmp/fm1-fw "$@"; }
fm1 open /tmp/fw-screen/fw.fwsc --session fw_screen --json
fm1 run  --session fw_screen --ms 200 --json
fm1 screen --session fw_screen --out /tmp/fw-screen/bars.png --json
```

Observed on `compat-240` (the four demos match `docs/emulator/demos.md`
unless noted; audio half size changed from 32 to 128 frames so half/word
counts for the same duration are ~1/4):

| Demo | Result |
| --- | --- |
| `fw.demo_screen_bars` | hash `0x7764c0844a9be425`, `frames=2`, `revision=57601`, `display_on=true`, `lit=true` (same as original; strips avoid a full 115 KB framebuffer) |
| `fw.demo_led_blink` (`--ms 100`) | `last_key=0`, `scan_count=2015` (original 2103; scan code is now the shared `Panel.scan`); after `input '0:C4'` + 10 ms `last_key=0x16`; same PA/PH LED writes through `Panel` |
| `fw.demo_audio_tone` (`--ms 50`) | `peak=0.5` (`peak_raw=4194304`), `halves=17`, `words=4352`, `dropouts=0`, `overwritten=0` |
| `fw.demo_button_tone` | no key: `peak=0.0`, `halves=10`, `dropouts=0`, status `0`; after `input '0:C4'` + 30 ms: `peak=0.375` (`peak_raw=3145728`), `halves=20`, `words=5120`, `dropouts=0`, status `0x16` |
| `fw.demo_sound_pad` | `sound.Engine` 5-note chord (50/57/62/65/69) auto-started through `fw.audio`; `--ms 100` peak `0.0532`, `halves=33`, `dropouts=0`; after +900 ms total peak `0.4134`, `halves=343`, `dropouts=0` |

`demo_screen_bars` was also rebuilt temporarily with
`fw.screen.init(BAUD_SLOW, true)` (full panel setup + slow SPI); it gave the
same hash/frames/revision, confirming the empty-window guard.

Host tests cover the pure helpers: clock ratio snapping and conversions,
IRQ nibble/addressing, PCM24 conversion/clamping and window layout, screen
color/swap/window packing and strip bounds, panel key map/note mapping/row
packing/quadrature, and MIDI running status/system/common/SysEx parsing.
Runtime checks are the emulator demo sessions above.

## Flake

`flake.nix` keeps `gen`, `sound-render`, `window`, `firmware-blink` and the
same `pkgCacheHash`, and adds `firmware-fw`: it builds all five `fw.demo_*`
entries with `fm1 fw build --fwsc` and installs the `.elf/.bin/.fwsc` files
under `$out/`.
