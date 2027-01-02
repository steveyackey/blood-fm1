# `fw`: FM-1 hardware library, Steps 2, 5 and 9

Steps 2, 5 and 9 of the custom firmware plan
([`docs/firmware/README.md`](../docs/firmware/README.md)). This package is the
only layer that touches hardware. It is a Blood workspace member (`caps: []`,
`deps: [sound]`, FFI symbols matching the generated platform shim:
`fw_entry`, `fw_read8/16/32`, `fw_write8/16/32`, `fw_barrier`). All register
accesses go through `fw.mmio`, which declares the same `Mmio` extern service
as `firmware/mmio.blood` and therefore links with the existing `fm1 fw build`
output without changes.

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
| `crc.blood` | `crc16`, `crc16_update`, `crc16_byte` (CRC-16/XMODEM, poly `0x1021`, init 0) | pure |
| `flash.blood` | `spi0_init`, `read_jedec`, `flash_supported`, `read_bytes`, `erase_sector`, `program_chunk`, `write_bytes`, `erase_and_write`, `read_byte`, `is_supported_jedec`, `sector_base`, `page_room`, `jedec_name` | SPI0 `0x11C00/08`, CS PD0 `0x500C0` |
| `store.blood` | `Preset`, `Bank`, `Header`, `Loaded`, `SaveStatus`, `quantize_macro`, `dequantize_macro`, `encode/decode_header`, `encode/decode_payload`, `encode/decode_copy`, `select_copy`, `next_sequence`, `write_allowed`, `load_bank`, `save_bank` | preset sectors `0x93000`/`0x94000` through `fw.flash` |
| `safe.blood` | `State`, `Plan`, `Action`, `encode/decode_state`, `plan_boot`, `mark_success_state`, `with_crash_state`, `arm_watchdog`, `feed_watchdog`, `stop_watchdog`, `maybe_feed`, `soft_reset`, `request_download_mode`, `read_reset_cause`, `begin`, `mark_success`, `save_crash`, `load/save/clear_state`, `is_download_combo` | P33 `0x13E08/C`, WDT `0x80`, PR_PWR `0xA0`, RST_SRC `0x12`, retained RAM `0x1C1F000`, trap mailbox `0x1C6FFF0`, download marker `0x1C7FD80` |
| `usb.blood` | `Usb.new/init/poll/status`, `push_audio_block`, `audio_push_begin/push_pcm_frame`, `pop_midi_byte`, `send_midi_packet`, `slip_step`, `midi_cin_bytes`, fixed `DEVICE_DESC`/`CONFIG_DESC` tables | MUSB FS controller `0x11800..3F`, SIE registers, D+ pull-up pinmux `0x51000` bit 6 |

`store` and `safe` are separate on purpose: `safe` uses only `fw.crc` and
`fw.mmio`, never `fw.store`, so safety runs before any flash write is
allowed and remains linkable in a RAM app where `store` must be omitted.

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
| `0x01C55400..0x01C554C0` | lofi diagnostics (48 u32 words; 36 base + 12 USB) |
| `0x01C56000..0x01C56100` | MIDI UART ring (256 B) |
| `0x01C57000..0x01C57200` | USB EP0 control buffer (512 B) |
| `0x01C57200..0x01C57400` | USB control staging buffer (512 B) |
| `0x01C57400..0x01C57480` | USB-MIDI IN/OUT endpoint buffers (64 B each) |
| `0x01C57600..0x01C57A00` | USB audio isochronous IN packet buffer (1,024 B; max packet 270 B) |
| `0x01C58000..0x01C5B200` | USB audio PCM FIFO (1,600 x 8-byte slots, 36 ms at 44.1 kHz) |
| `0x01C5C000..0x01C5C100` | USB-MIDI OUT raw byte ring (256 B) |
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

## USB device (`fw.usb`, Step 9)

`fw.usb` drives the MUSB FS device controller through `fw.mmio` only. It
publishes a composite device: VID `0x1209`, PID `0x4C4F`, manufacturer
`FM-1`, product `FM-1 LOFI`, serial `LOFI-0001`; configuration 1 has three
interfaces (159-byte fixed descriptor table):

- interface 0 AudioControl (UAC1, speaker output terminal, 2 channels, 24-bit
  PCM 44100 Hz);
- interface 1 AudioStreaming, alternate setting 0 idle and alternate 1 with
  isochronous IN endpoint `0x82` (`wMaxPacketSize=270` = 45 frames x 6 bytes,
  `bInterval=1`);
- interface 2 MIDIStreaming with embedded MIDI jacks, bulk OUT endpoint `0x01`
  (host -> device) and bulk IN endpoint `0x81` (device -> host), 64-byte packets.

Fixed RAM buffers are listed above. Nothing allocates; all arithmetic is
integer/f32 and the descriptor/string tables are `const`.

### Control endpoint

`Usb.poll()` checks `CON0` SOF pending and, once per 1 ms frame, reads the SIE
interrupt registers (USB reset, INTRTX1, INTRRX1), services EP0, drains
MIDI OUT and queues the next isochronous audio packet. EP0 services:

- `GET_DESCRIPTOR` device/configuration/string 0..3 (multi-packet control IN
  through the 64-byte EP0 buffer and staging table);
- `SET_ADDRESS` (FADDR applied after the status stage), `SET_CONFIGURATION`,
  `GET_CONFIGURATION`, `GET_STATUS`;
- `SET_INTERFACE` / `GET_INTERFACE` for AudioStreaming alternate 0/1;
- UAC1 sampling frequency `SET_CUR` (class OUT data stage, 3-byte rate) and
  `GET_CUR`/`GET_MIN`/`GET_MAX`/`GET_RES` (3-byte rate, 44100 Hz);
- unknown requests stall EP0. USB bus reset reconfigures endpoint registers
  and clears streaming state.

### USB-MIDI and audio

MIDI OUT packets are unpacked from 4-byte USB-MIDI event packets by CIN into a
fixed 256-byte ring (`Usb.pop_midi_byte`); lofi drains the ring at the same
128-frame block boundaries as the TRS UART and feeds the same `Core.midi_byte`
parser. `Usb.send_midi_packet` can queue a 4-byte event packet on EP1 IN.

Audio is pushed from the same 128-frame block write that fills the ALNK0 DMA
halves (`write_half` calls `audio_push_begin`/`push_pcm_frame` with the words
already computed for line out, so there is no extra float conversion). Each
frame is stored as an 8-byte slot holding 6 packed signed 24-bit stereo little
endian bytes (L/R). The FIFO holds 1600 frames (36 ms); excess frames before
streaming starts are ignored, while streaming overruns drop the oldest frames
and increment the overrun counter. `service_audio` sends 44 or 45 frames per
1 ms packet from the slip accumulator: add `441176` in 1/10000-frame units per
frame (`44.1176` frames/ms), take `total / 10000` and keep `total % 10000`.
That is 44 frames normally and 45 about every 8.5 ms (1176 extra frames per
10 s = exact 44,117.6 Hz average); missing FIFO frames are replaced by silence
and counted as underruns. Packets are written to EP2 IN with the ISO bit in
TXCSR2 set. EP0 and endpoint register reads poll the SIE done bit (the model
adds `hz / 1 MHz` cycles per access).

To avoid missing a 1 ms host poll while a heavy 128-frame engine block is
computing, lofi renders a block in two 64-frame halves
(`Core.render_block_front/back`, bit-identical to `render_block`) and calls
`Usb.poll()` between them; the service loop also polls USB between screen
chunks. Worst-case 12-voice blocks under active USB audio show 0 host
underruns and 0 FIFO overruns.

`Usb.status` exposes configured/streaming state, sample rate, MIDI bytes,
audio frames, extra 45-frame packets, overruns, underruns, FIFO depth and
control request count; lofi mirrors this into `lofi.core.UsbStatus` for the
GLO screen line and diagnostics words. Host tests in `fw/usb.blood` cover the
fixed descriptors (endpoints/interfaces/strings), CIN byte lengths and the
44/45 slip cadence (441,176 frames per 10,000 ms, first extra packet at
index 9). Emulator tests in `chip/usb_tests.blood` exercise enumeration,
strings, UAC1 SET_CUR/GET_CUR/SET_INTERFACE, isochronous audio capture and
USB-MIDI both ways; device behavior from the real firmware is checked by
`lofi/emulator_step9_check.sh`.

## Flash preset store (`fw.store`, `fw.flash`)

### Region layout

The fixed flash layout in `docs/emulator/notes/fwsc-spec.md` and
`docs/emulator/hardware.md` leaves an unused 16 KiB gap between the app area
end (`0x93000`) and the type-101 stock resource/data area (`0x97000`). Presets
use the first two 4 KiB sectors of that gap:

| Flash range | Use |
| --- | --- |
| `0x000000..0x004000` | boot area (forbidden) |
| `0x004000..0x093000` | app code area (forbidden) |
| **`0x093000..0x094000`** | **copy A** (`COPY_A`, sequence starts here) |
| **`0x094000..0x095000`** | **copy B** (`COPY_B`, alternates with A) |
| `0x095000..0x097000` | unused reserve, kept erased |
| `0x097000..0x0E0000` | type-101 stock resources / data area (forbidden) |
| `0x0EA000..0x0FC000` | stock USR patch bank/presets (forbidden) |
| `0x0FF000` | unit key/calibration and rest of top area (never write) |

`write_allowed(off, len)` accepts only ranges inside `0x93000..0x97000`;
all erase/program paths in `save_bank` are guarded by it (and tested against
all forbidden ranges). Stock presets/patches are left untouched.

### Copy format and write order

Each copy is one 4 KiB sector. Copy image offsets:

| Offset | Size | Contents |
| --- | --- | --- |
| `0x000` | 32 | header |
| `0x020` | 224 | erased `0xFF` |
| `0x100` | 516 | payload (page aligned so the header can be its own final program) |
| `0x304` | 3324 | erased |

Header (little endian): `magic[4]="LFPB"`, `version u16=1`,
`header_size u16=32`, `sequence u32`, `payload_len u32`, `payload_crc u16`
(CRC-16/XMODEM over payload), `flags u16=0`, `header_crc u16` (CRC-16 over
header bytes 0..20), reserved bytes zero to 32.

Payload: `magic[4]="LPB1"`, then 16 fixed 32-byte preset records:
`name[16]`, seven macro values as `u16` little-endian fixed-point `0..65535`
(mapped linearly to `0.0..1.0`, avoiding f32 bitcasts/double helpers),
`flags u8` (bit0 used, bit1 dry), reserved u8 = 0. Quantisation error is
`< 1/65535` (~1.5e-5); `dequantize_macro` is `q / 65535.0f32`.

`save_bank(bank)` validates that the bank has at least one used preset,
checks JEDEC id (accepts both `0x856014` Puya and `0xB36014` UC25HQ80), reads
both copies, chooses the *inactive* copy (`B` if A is active, else `A`) and
`sequence = active_seq + 1` (wrapping 0xFFFFFFFF to 1). It then:

1. erases the target 4 KiB sector (flash op 1);
2. programs the 516-byte payload in 256-byte page chunks, 3 ops (ops 2..4);
3. reads the payload back and checks CRC and bytes (header still erased);
4. programs the 32-byte header last (op 5), then reads it back and verifies
   sequence, length and CRCs;
5. returns `SaveStatus.Saved { seq, copy }`, or `UnsupportedChip`,
   `BadBank`, `WriteFailed` or `VerifyFailed`.

A power cut at any op 1..5 leaves the old copy valid and the new copy
invalid (header erased, payload incomplete, or header CRC invalid); cut 6
(no cut) leaves the new copy active. The sequence number is the newness key:
`load_bank()` validates both headers/payloads and loads the valid copy with
the highest sequence, falling back to the older copy if the newer one fails
header or payload CRC. Equal sequences choose A. Reads use SPI0 command
`0x03` (raw flash addresses), independent of the XIP/SFCENC decoded window;
the region lies beyond the app area's plain window anyway. Both chips use
the same `9F/05/06/04/03/02/20` commands; status `WIP` polling is bounded.
Erase timing on real hardware is ~18 ms per sector; `lofi.main` stops ALNK0
while saving only after the voice pool is idle (see `lofi` docs), so the
audio gap is a short muted pause rather than a repeated live half.

Host tests cover CRC, region safety, header/payload/copy encode/decode,
quantization, corruption rejection and newest/fallback selection. Device I/O
is exercised by `lofi/emulator_step5_check.sh` through `probe_store` and
`lofi.main` with `FM1_FLASH_CUT` (relative to current flash op count per
`fm1 run`).

## Safety (`fw.safe`)

### Retained boot state

`State` is a 48-byte record at `0x01C1F000`, chosen in the low-RAM gap between
m-bootloader's stage 0/1 (`0x01C02000..0x01C0A800`), the download-mode flash
loader slots (`0x01C20000`/`0x01C28000`) and our own linker RAM
(`0x01C40000..0x01C7C000`). It is outside our stack, heap, DMA/scratch window
and `Core.new` startup transient. Layout (little endian): magic `"SAFE"`,
`version u16=1`, `size u16=48`, `boot_count u32`, `flags u32` (bit0
confirmed), `last_reset_cause u32`, `crash_kind u32` (0 none, 1 trap, 2
reset/watchdog, 3 download), `crash_detail u32`, `crash_pc u32`, `trap_kind`,
`trap_expr`, `trap_fn`, CRC-16 over bytes 0..44. Blank/corrupt RAM fails the
magic/version/size/CRC checks and starts a fresh count.

### Boot rule and crash capture

`begin(keys)` reads the retained state, P33 `RST_SRC`, and the Blood trap
mailbox at `0x01C6FFF0` (`kind`, `expr id`, `fn id`), clears the mailbox, runs
the pure `plan_boot(...)` and writes the new state:

- holding REC + PLAY (`controls 13 + 12`) gives `Action.Download` (does not
  increment the boot count);
- otherwise every start increments `boot_count` and clears `confirmed`;
- if the previous valid state had `boot_count >= 2` (two starts in a row
  failed to reach `mark_success()`), the third start is `Action.Safe` with
  `boot_count = 3`;
- previous failure records the crash source: trap mailbox fields if present
  (`crash_kind=1`), else reset/watchdog cause (`crash_kind=2`);
- `mark_success()` writes `boot_count=0`, `confirmed=true` and clears crash
  fields; `save_crash(pc, status, trap_kind, trap_expr, trap_fn)` lets
  firmware record a PC/status/trap before a deliberate reset. The CPU PC
  register is not readable from firmware, so a raw watchdog reset leaves
  `crash_pc=0`; the trap mailbox/reset cause are captured automatically.

The P33 byte-serial port drives the 2 s watchdog (`WDT_CON` bit4 enable,
period selector 11, bit6 feed); `arm_watchdog()`, `feed_watchdog()`,
`stop_watchdog()` and `maybe_feed(last_cycle, now_cycle)` are exposed.
`soft_reset()` requests P33 `PR_PWR` bit4 reset. `request_download_mode()`
writes the 16-byte marker `usb_update_mode\0` at `0x01C7FD80` (m-bootloader
SPEC section 4.2) and requests a soft reset; on hardware with the boot ROM
or bootloader the unit re-enumerates as the USB download device, while the
emulator has no ROM and simply restarts our firmware. `lofi.main` shows a
DOWNLOAD MODE screen (audio/storage off) then invokes this hook. All of this
is unverified on a real FM-1; stock bootloader RAM usage and watchdog/keys
on hardware still need validation.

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

Host tests cover the pure helpers: CRC-16 vectors/incremental updates, flash
JEDEC/page/sector helpers, store region safety/encoding/corruption/fallback
selection, safe retained-state encoding/corruption and two-failed-start/
safe/download/crash decision logic, plus the original clock/IRQ/audio/screen/
panel/MIDI helpers. Device flash and safe behavior is exercised in the
emulator by `lofi/emulator_step5_check.sh`.

## Flake

`flake.nix` keeps `gen`, `sound-render`, `window`, `firmware-blink` and the
same `pkgCacheHash`, and adds `firmware-fw`: it builds all five `fw.demo_*`
entries with `fm1 fw build --fwsc` and installs the `.elf/.bin/.fwsc` files
under `$out/`.
