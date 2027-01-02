# `chip` package: AC791N (WL82) SoC model

Pure Blood package (`caps: []`, dependency `cpu`). Every device is plain data
inside one `Chip` value; `.clone()` is a complete deterministic snapshot
(RAM and XIP are deep-copied). Time is the `cycles` counter: no wall clock,
threads, random source or filesystem.

## Files

| File | Contents |
| --- | --- |
| `lib.blood` | Constants, `UnknownAccess`/`PinEvent`/`SpiByte`/`AudioHalf`/`Irq`, `Chip` fields and constructors, RAM/XIP/memory-map read/write/peek/fetch, unknown logging, `cpu.Bus` implementation, event queue drain helpers |
| `io.blood` | MMIO register dispatch (`read_io`/`peek_io`/`write_io`), GPIO, pinmux, core control/guards/cycle counter, SFC/SFCENC storage, CRC-16, random generator, reset bookkeeping |
| `timers.blood` | TIMER4/TIMER5, OS-tick block, interrupt controller (both banks), software pending, pending priority selection, watchdog deadline, `advance`/`tick` |
| `periph.blood` | SPI1 (screen stream + IRQ 16), SPI2 (key scan stream + IRQ 37), UART1 (MIDI RX DMA/timeout + IRQ 20), ALNK0 (audio halves + IRQ 11), SARADC (conversion timing + IRQ 24) |
| `flash.blood` | SPI0 flash controller, 1 MiB SPI NOR chip image, JEDEC/read/erase/program command state machine, SFCENC XIP unscrambling, power-cut injection |
| `p33.blood` | P33 byte-serial port, watchdog control, soft reset, reset cause |
| `usb.blood` | USB device controller (Mentor MUSB FS byte map at 0x11800) + deterministic host: attach/detach, 1 ms frames/SOF, bus reset, descriptor-driven enumeration (device/config/manufacturer/product/serial strings), control EP0, composite USB-MIDI bulk endpoints + UAC1 isochronous audio endpoint, class sample-rate SET_CUR/GET_CUR and SET_INTERFACE, audio capture ring/counters/peaks, packet conversion, snapshot serialization |
| `accel.blood` | Calculating hardware: FFT/vector engine (`0x01EE0400`), hardware EQ (`0x01E000` registers + `0x01E800` RAM) and sample-rate converter (`0x14300`) |
| `chip_tests.blood` | Unit tests for all of the above |
| `usb_tests.blood` | USB SOF/IRQ, enumeration, bulk MIDI both ways, sysex packets, reset retention, composite audio enumeration/class requests/iso capture/peaks/ring |
| `accel_tests.blood` | Tests for SRAM2/overlay RAM, stub windows, FFT/vector jobs, EQ impulse response and state words, resampler phase/done, complete chip-state round trip |

Device bases are the real AC791N/fm1-emu bases (`hardware.md`): the SFR window
is `0x00010000..0x00014000`, SPI0 flash at `0x00011C00` (CS = PD0 at
`0x000500C0`), GPIO `0x00050000`, pinmux `0x00051000`, SFC `0x00040200` /
SFCENC `0x00040300`. They do **not** have a `0x01C` prefix; `0x01C00000` is
RAM (so `0x01C10000` is RAM, not clocks). RAM is at `0x01C00000` (default
512 KiB, configurable; SRAM2/cache RAM at `0x01F00000` is another 256 KiB and
the overlay window at `0x04000000` 512 KiB, both plain zeroed RAM); the 1 MiB
flash chip is owned as `Chip.flash` (offset 0 is the chip's address 0; XIP
`0x02000000` shows flash offset `0x4000`).

## Public API

Constructors / setup:

- `Chip.new()` — 512 KiB zeroed RAM, 256 KiB SRAM2, 512 KiB overlay RAM,
  empty XIP image.
- `Chip.with_ram_size(ram_size)`, `Chip.with_xip(xip)`,
  `Chip.with_memory(ram_size, xip)` — the main constructor. A 1 MiB flash
  chip image (`flash`, erased to 0xFF) is owned by `Chip`; the supplied XIP
  window is copied into it at flash offset `0x4000` so controller reads and
  XIP agree.
- `Chip.with_flash_image(ram_size, xip, flash)` — load a full as-stored
  1 MiB flash image (header masked, app area scrambled) plus the installed
  XIP window (e.g. from `package.build_flash`).
- `Chip.set_hz(hz)` — CPU cycles per second, default 240 MHz (compat profile;
  device profile can set 360/320 MHz); timer/baud/audio periods follow `hz`.
- `Chip.put_bytes(addr, bytes)`, `Chip.put32(addr, value)`, `Chip.put_xip(addr, bytes)`,
  `Chip.put_flash(off, bytes)` — test/setup RAM/XIP/flash writes with no bus
  side effects (raw flash write does not update XIP).
- `Chip.set_rand_seed(seed)`, `Chip.set_adc_input(channel, value)`.
- `Chip.set_hz`, `Chip.set_gpio_low(port, bits)` (board hook: bits read low in
  the port's IN register), `Chip.gpio_out(port)`, `Chip.gpio_in(port)`.
- USB: `Chip.usb_attach()` / `Chip.usb_detach()` (cable; frames start at the
  next 1 ms boundary), `Chip.usb_attached()`, `Chip.usb_configured()`,
  `Chip.usb_failed()`, `Chip.usb_vid()`, `Chip.usb_pid()`,
  `Chip.usb_product()`. USB-MIDI host side: `Chip.usb_midi_send(msg)` queues
  a complete MIDI message on bulk OUT, `Chip.usb_midi_pending()` returns queued
  packet count, `Chip.usb_midi_take()` / `Chip.usb_midi_recv()` drain complete
  messages received on bulk IN. Offline helper `usb_midi_packets(msg)` returns
  flattened 4-byte USB-MIDI event packets.
  Composite host state is on `Chip.usb` (`manufacturer`, `serial`, `product`,
  `midi_in_ep`, `midi_out_ep`, `audio_present`, `audio_iface`, `audio_ep`,
  `audio_maxp`, `audio_channels`, `audio_subframe`, `audio_bits`,
  `audio_frame_bytes`, `audio_declared_rate`, `audio_rate`, `audio_active`,
  `audio_polls`, `audio_packets`, `audio_frames`, `audio_bytes`,
  `audio_underruns`, `audio_errors`, `audio_peak_l`, `audio_peak_r`,
  `audio_ring`, `audio_ring_head`, `midi_in_bytes`, `midi_out_bytes`).
  `usb_audio_frame` polls the isochronous IN endpoint once per 1 ms frame when
  `audio_active`; packets are captured into a bounded 65,520-byte ring
  (10,920 stereo 24-bit frames, multiple of 6 bytes), with 24-bit per-channel
  peaks and empty/NAK polls counted as underruns. The host issues UAC1
  SET_CUR sampling frequency (44100), GET_CUR (checks rate), then
  SET_INTERFACE alt 1 after SET_CONFIGURATION; old MIDI-only descriptors keep
  the original enumeration flow.
- Flash configuration: `Chip.set_flash_part(jedec)` / `Chip.flash_part()`
  with `FLASH_JEDEC_PUYA` (0x856014, default) and `FLASH_JEDEC_UC25HQ80`
  (0xB36014); `Chip.set_flash_cut(op)` / `Chip.flash_cut_reached()`;
  `Chip.set_sfc_key(key)`, `Chip.sfc_boot(key, app_end)`.
  Flash change notification: fields `flash_changed`, `flash_changed_lo/hi`
  (last changed flash range), `flash_revision`, `flash_ops`, `flash_cut`;
  `Chip.take_flash_changed() -> bool`, `Chip.clear_flash_changed()`.

Bus access:

- `Chip.read8(addr)`, `read16(addr)`, `read32(addr)`,
  `write8(addr, value)`, `write16(addr, value)`, `write32(addr, value)`,
  `fetch32(addr)`.
- `Chip.read8_at(addr, pc)`, … `write32_at(addr, value, pc)` convenience
  overloads that set `pc` first. The `cpu.Bus` path calls
  `set_pc(pc)` (implemented by the `cpu.Bus` impl; `Chip.pc` is public too).
- `Chip.peek8(addr)`, `peek16(addr)`, `peek32(addr)` — non-mutating debugger
  reads: no side effects, no unknown logging, no RNG advance, no conversion
  completion.
- Every unknown/ unmapped access is recorded in `unknown` (first 64) and
  `unknown_count` with `write`, `addr`, `width`, `value`, `pc`. XIP/flash
  window writes are never swallowed; they are recorded with the write's
  width/value. `fetch32` zero-pads at region edges and does not log.

The package implements `cpu.Bus for Chip` directly (`set_pc`, `read*`,
`write*`, `fetch32`, `idle`, `raise_exception`, `alignment_traps`,
`note_code_write`). Raw misaligned RAM 16/32-bit accesses align down;
misaligned odd addresses are left to the CPU's alignment-trap policy.
`raise_exception` stores `RaisedException`, sets `emu_msg`/`emu_cause`, and
sets `exc_pending` when IRQ 1 is enabled in the core-0 bank.

Time and events:

- `Chip.tick(cycles)` / `Chip.advance(cycles)` / `Chip.step_cycles(cycles)` —
  advance all timed devices deterministically from absolute `cycles`:
  TIMER5 periods and count, OS tick, watchdog deadline, SPI1 IRQ 16, SPI2
  IRQ 37, ADC completion, UART byte arrival/timeout, ALNK0 half completions.
- Event queues are explicit fields and have draining helpers:
  `take_spi1_bytes() -> Vec<SpiByte>` (byte + D/C flag + cycle),
  `take_spi2_bytes() -> Vec<u8>`, `take_pin_events() -> Vec<PinEvent>`
  (GPIO OUT changes only, port/value/cycle), `take_audio_events() -> Vec<AudioHalf>`
  (RAM address, word count, due cycle).

Interrupts:

- Core-0 bank `0x1EEF100..17F`, core-1 bank `0x1EEF300..37F` (nibble per
  source: bit 0 enable, bits 1..3 priority), software latch set/clear
  `0x1EEF1A0/1A4` (bit b = IRQ 120+b, clear word reads 0), pending bitmap
  registers `0x1EEF180..18F` computed from current sources, `ICFG` and IPND
  readable/writable.
- `irq_enabled(core, n)`, `irq_priority(core, n)`,
  `set_irq_config(core, n, prio, enable)`.
- `pending_irq_for(core) -> Option<Irq>`, `pending_irq()`,
  `take_irq()`, `take_pending_irq()`, `irq_pending_level()`, `irq_level()`,
  `raise_irq(n)`, `clear_irq(n)`, `source_pending(n)`.
  Selection follows fm1-emu's source order and strict `>` priority
  comparison, so ties keep the earlier source. Taking/selecting does not
  clear hardware pending flags: firmware acknowledges the device (CON bits,
  CON2, ADC CON, etc.). `raise_irq` sets an extra pending bit for tests or
  software sources.

Reset:

- P33 port at `0x13E08/0x13E0C`; `WDT_CON` (0x80) bit 4 runs, bits 0..3 give
  the 1 ms..32 s period, bit 6 feeds; `PR_PWR` (0xA0) bit 4 requests a soft
  reset. Note P33 addresses are inside the 3-byte transfer protocol
  (`P33_REG` == `0x80` register etc).
- `reset_due()`, `reset_cause` / `reset_cause()`, `request_reset(cause)`,
  `take_reset() -> Option<u8>` (applies the peripheral part of chip reset,
  increments `resets`, writes `RST_SRC` cause `P33_RST_WDT=0x04` or
  `P33_RST_SOFT=0x40`, resets SFR/core/IRQ/device registers, keeps RAM, XIP,
  cycles, ADC inputs and the UART queue). Integration must reset the CPU
  itself when `take_reset()` returns.

## Device notes / approximations (step 3)

- TIMER0..3 (`0x10400 + 0x100 n`): CON (bit 0 on, low two mode bits, bits
  4..7 prescaler index into `TMR_DIV`, bit 15 pending, write bit 14 clears
  pending), CNT (+4), PRD (+8), IRQ 4+n. They count the 24 MHz crystal through
  the selected prescaler, keep periods exact from their start cycle, and
  restart from CNT/PRD values on writes, following fm1-emu's `Periph` timer
  model (including `CNT` continuing while pending). Their pending bits are
  also mirrored into `extra_pending[0]` bits 4..7 (cleared on acknowledge) so
  the existing emulator IRQ fast-path delivers them without an emulator edit;
  `pending_irq_for` also considers them in fm1-emu's source order. Optional
  emulator refinement for exact `compat` idle-skip pacing: include
  `c.tmr[i].next` in `emulator/machine.blood`'s `compat_next_event` (and a
  timer-pending check in `irq_source_maybe_pending` if the mirror is ever
  removed).
- TIMER4 free-running 24 MHz (CON/CNT/PRD; CNT write resets base; disabled
  reads 0). TIMER5 6 MHz source, PRD counts, CON bit 15 pending, write bit 14
  clears, reads CNT from the running period; IRQ 63.
- OS tick block `0x1EEF0EC/0F0/0F4`: 10 ms period at any `hz` (as emu), IRQ 3.
- ADC: CON bit 6+4 starts conversion, channel bits 8..11, bit 5 IRQ enable,
  bit 7 done, RES at +4; the channel input is latched at start. As in
  fm1-emu's FM-1 branch, conversions finish at once by default (done bit and
  IRQ set immediately); setting nonzero `adc_delay` schedules completion at
  that many cycles instead (tests/SMK-style delayed mode). Clear with CON bit
  6 without bit 4 (`0x40`). Defaults: ch3 battery 640, ch4 master pot 900,
  others 512.
- SPI1: single BUF byte and CNT DMA from RAM/bus; bytes are tagged with the
  PC8 D/C state at transfer time. Done bit reads set immediately unless
  `spi1_timed` is true; IRQ 16, when CON bit 13 is set, arrives after
  `bytes*8/clock` time (clock = 60 MHz/(BAUD+1)); CON bit 14 clears pending,
  bit 13 off cancels it. No LCD panel state here (board owns ST7789).
- SPI2: BUF/CNT up to 64 bytes produce a byte stream for the board's 74HC595
  chain; CON bit 15 reads set immediately; IRQ 37 optionally scheduled at
  16*(BAUD+1) 48 MHz clocks per byte.
- ALNK0: CON0 enable bit 11, half indicator bit 15, half period =
  `(LEN.max(2)/2 * 544 * hz / 24 MHz)`; each finished half produces an
  `AudioHalf` event at `ADR + half*LEN*4` with `LEN` 32-bit words, sets
  pending bits (0x80 plus any channel with nonzero CON1 nibble) and IRQ 11
  when enabled. CON1/CON2/CON3/ADR/LEN semantics follow fm1-emu.
- UART1: 31,250 baud MIDI input model (10 bits/byte), bounded queue (3125),
  RX DMA ring `RXSADR/RXEADR/RXCNT`, CON0 bits for RXDMA/latch/clear/pending,
  timeout `OTCNT` in 48 MHz clocks, IRQ 20. TX count write sets TPND
  immediately. `midi_push(byte)` / `push_midi_byte(byte)` queues input.
- CRC-16: poly 0x1021, init 0, MSB first; write 0x13500 feeds low byte, write
  0x13504 seeds, read 0x13504 returns result. `crc16(bytes)` / `crc16_byte`
  exported.
- Random: xorshift64 seeded default `0x9E3779B97F4A7C15`; read 0x13B00
  advances and returns low 32, 0x13B04 high 32; writes ignored; `peek` does
  not advance; seed 0 is replaced by the default.
- P33 registers are stored in a 0x800-byte bank and the transfer sequence
  matches emu (`RST_SRC 0x12`, `WDT_CON 0x80`, `PR_PWR 0xA0`). `0x100C0` is
  mapped as plain storage (reads 0 unless written).
- Core control: defaults C1_CON=2 (core 1 held), PC windows 0x07FFFFFF;
  0x1EEE000/004 pause/resume bits and core-1 release latches; 0x1EEE218/21C
  cycle counter reads `cycles` only when DBG_CON (0x1EEE344) bits 0..2 are
  set (0 otherwise); guards/DBG words store; guard enforcement exceptions,
  PC-window checks and bus-invalid cause bits are not modeled yet. PLL0 reset
  words are set to the bootloader values `0x45400203`/`0x3F503026`.
- Extra RAM: SRAM2 at `0x01F00000` (256 KiB) includes the cache internal
  arrays the loaders invalidate and the data-cache ways usable as RAM at
  `0x01F28000` (7 × 4 KiB); the overlay window at `0x04000000` is 512 KiB of
  plain RAM. All three banks (RAM, SRAM2, overlay) are zeroed at power-on,
  read/write with the same byte/halfword/word paths as main RAM, and survive
  chip reset; `Chip.sram2` and `Chip.ovl` are public byte vectors.
- SDRAM controller `0x40400..0x405FF`, wireless control `0x14000..0x1405F`
  and the `0x15000..0x151FF` DMA window are storage-only stubs (power-on
  zeros; writes retained). These cover the SDRAM probe and tessera/Melodee
  init writes that fm1-emu logs as unknown.
- Unmodelled status/control windows match fm1-emu's benign-unknown policy:
  reads return 0 and writes are dropped. Covered: `0x10200..0x1020F`,
  `0x13400..0x134FF`, `0x13600..0x136FF`, `0x13E00..0x13E07` (the P33 bridge
  window before the modeled `0x13E08 CON`/`0x13E0C DAT` pair),
  `0x16800..0x16A1F` (second USB PHY on SMK-37; absent on the FM-1),
  `0x1EC00..0x1ECFF` (the chip-ID/eFuse window beside the EQ RAM),
  `0x30000..0x3FFFF` (WiFi MAC/BBP window; includes the `0x36000`/`0x37000`
  SKEY/RF registers used by SUM-1 and the BSP) and `0x40000..0x41FFF`
  (high-speed peripherals besides SFC/SFCENC). Returning 0 rather than an
  echoed write is deliberate: firmware polls status bits there.
- Hardware FFT/vector engine at `0x01EE0400..0x01EE040F`: CON (bit 0 starts,
  bit 7 done, bit 6 clears done, bit 3 selects vector, bits 8..15 descriptor
  count), CADR, CONST, TEST1. FFT descriptors (4 words: con, input, output,
  pad) run a mixed-radix discrete Fourier transform for arbitrary N, handle
  complex/real forward/inverse layouts and 29-bit wrapping, and report the
  fm1-emu cycle cost via the CON busy/done bits; sizes past `FFT_WORK` are
  skipped. Vector descriptors (8 words) implement add/sub, multiply/dot,
  constant multiply, complex multiply/accumulate, |x|², max/min and 32-bit
  saturation/wrapping, rounded half away from zero (`q`), with wrapping
  accumulators. 64-bit lanes use wrapping i64 rather than i128 products, and
  FFT forward/inverse are mathematically exact in f64 rather than bit-exact
  to the fixed-point ASIC (fm1-emu is also a few LSB off).
- Hardware EQ at `0x01E000` (CON0..3, DATA_IN/DATA_OUT addresses, length,
  FLT_ADR) and `0x01E800..0x01EB3F` (208-word coefficient/state RAM): runs
  up to 16 channels × 64 transposed-direct-II biquad sections in f64,
  handling s16/s32/f32 input/output formats, channel/sample strides and the
  first 20 slots in internal RAM with later slots at `FLT_ADR`. State is
  kept in words 5/6/7 (s2, s1 as f32 bits + `STATE_TAG`), so it survives
  runs and snapshot/restore without an unbounded side map; it reads the
  hardware's fixed-point state when the tag is absent. Completion sets
  CON0 bit 31 and clears the enable bit after the fm1-emu cycle cost.
- Sample-rate converter at `0x14300..0x14323` (9 words): implements the
  channel count, phase/history-offset carry, in/out rates, channel/sample
  strides, IDAT/ODAT addresses and remaining lengths, 24-halfword per-channel
  history at `FLTB_ADR`, 1..8 channels, output saturation and the `RUN_MAX`
  bound. The 24-tap interpolation filter is a Hann-windowed sinc
  approximation rather than fm1-emu's fitted `KERNEL` table (minimal real
  behavior, not bit-exact). A run starts on bit 3, clears bit 3, sets done
  bit 7 after the modeled cycle cost, and bit 6 clears done.
- Chip reset clears the FFT/EQ/SRC registers, pending/done flags and done
  times; their job/run counters and RAM (including EQ RAM and SRAM2) survive,
  matching fm1-emu's unit reset.
- SPI0 flash at `0x00011C00` (CON +0, BUF +8; CS = GPIO PD0 at `0x000500C0`,
  active low) drives a 1 MiB SPI NOR chip image, following fm1-emu's
  `spiflash.rs`: CON bit 15 = transfer pending (read-only), bit 14 = clear
  pending (write), bit 12 = direction (1 = rx), bit 3 = enable; a BUF write
  exchanges one byte. Commands: `9F` JEDEC id (3 bytes + 0xFF; default
  `85 60 14`, or `B3 60 14`), `4B` unique id (4 dummy bytes then repeating
  `"FM1-"`), `05` status 1 (bit 1 WEL, bit 0 WIP = 0), `35` status 2 (0),
  `06` WREN, `04` WRDI, `03` read, `0B` fast read (one dummy byte), `20`
  4 KiB sector erase, `D8` 64 KiB block erase, `02` page program (commits on
  CS release; bits only go 1→0, 0xFF is a no-op), `C7` chip erase (extends
  fm1-emu, commits on CS release). WEL is required for erase/program and
  clears after them (fm1-emu only required it for erase). Erase addresses
  align down to the sector/block; program/read addresses wrap modulo 1 MiB
  and page programs run linearly across pages. Erase/program complete
  immediately (status never reports busy). Only the SPI0 controller changes
  `flash`: CPU writes to XIP/0x02000000 remain logged unknown writes.
- Flash updates sync the XIP window in place (`xip`, so read/fetch/peek agree
  immediately); the full flash is `Chip.flash` (1 MiB, copied by `.clone()`;
  copy-on-write for the shared image can come later). Integration should
  call `take_flash_changed()` (or watch `flash_revision`/`flash_changed`)
  and invalidate any CPU predecode cache — `chip` does not know about the
  CPU cache. `xip_flash` (default true) makes reads past the installed XIP
  image show `flash` at `XIP_FLASH_OFFSET + offset` (XIP 0x02000000 is flash
  offset `0x4000`), zero-padding at the flash end.
- SFC `0x00040200..40` is store-only (fm1-emu does not map it). SFCENC
  `0x00040300..0F` is modeled as in fm1-emu: `0x40300` CON (bit 0 decrypt,
  bit 1 enable plain window), `0x4030C` UNENC_L, `0x40308` UNENC_H; with a
  chip key (`set_sfc_key`/`sfc_boot`, key `0x980F`) XIP blocks that show the
  chip are unscrambled in 32-byte blocks with `key ^ ((off - 0x4000) >> 2)`
  and re-decoded when SFCENC changes. `with_memory`'s XIP copy is plain
  (use `with_flash_image` for scrambled as-stored images).
- Power cut: `set_flash_cut(N)` cuts the Nth erase/program (1-based) half
  way and drops later ones, as fm1-emu's `FM1_FLASH_CUT`; deterministic and
  part of `Chip` state (`flash_ops`, `flash_cut`).
- Chip reset (`take_reset`) calls the flash controller reset: SPI0 CON/BUF
  and any in-flight command are cleared, while the flash image, JEDEC part,
  WEL, op count, change state and SFCENC settings survive (fm1-emu keeps the
  flash power).
- USB device at `0x11800..0x1183f` (fm1-emu `usb.rs` semantics): CON0
  (on/SIE reset/SOF+SIE IRQ enables/pending bits/DMA enables), CON1 SIE
  index/data port with timed done bit (`sie_cycles = hz / 1e6`, min 1),
  EP_CNT/EP0_ADR/endpoint IN/OUT buffer registers 0x11808..0x1183f, endpoint
  SIE registers (FADDR, POWER, INTRTX/RX/USB, enables, FRAME, INDEX, TXMAXP,
  CSR0/TXCSR/RXMAXP/RXCSR/COUNT). Endpoint DMA reads/writes Chip memory. D+
  pull-up is pinmux word `0x51000` bit 6; device visible when cable, pull-up
  and CON0 bit 0 are set. `Chip.advance` runs a USB frame every 1 ms
  (`usb_period = hz / 1000`): SOF pending, bus reset after 100 ms debounce +
  20 ms, enumeration from the firmware's own descriptors (device,
  configuration, strings, SET_ADDRESS at its status stage,
  SET_CONFIGURATION, string descriptors 1/2/3, MIDI bulk endpoint discovery,
  composite UAC1 audio interface/format/endpoint parsing), then one bulk OUT
  packet, one bulk IN poll and (when streaming) one isochronous IN audio poll
  per frame. IRQs: SOF 8 and SIE/control 9, selected in the shared priority
  order per core bank; acknowledged through CON0 bit 12 (SOF) and SIE register
  reads/writes. Isochronous device endpoints use TXCSR2 bit `0x40`; when the
  firmware has no ready packet the host receives an empty packet and the
  endpoint underrun flag is set. Device audio capture/state is serialized in
  the snapshot (strings, audio counters, peak values and ring bytes). Chip
  reset replaces the controller (keeping the cable plugged). USB audio is
  now modeled; real-hardware scheduling is still the remaining validation.
- Bluetooth region returns 0 except the `0x2FC44` window word. The WiFi
  window, second USB PHY and high-speed peripheral storage window are mapped
  as benign read-0/write-drop stubs (see the device notes above).
- EMU_CON (0x1EEF0D0) and EMU_MSG (0x1EEF0D4) are mirrored in `emu_con_reg`,
  `emu_msg`, `emu_cause`. Because the CPU package keeps its own `emu_con` /
  `emu_msg` fields, the emulator integration must mirror them in both
  directions at each step.

## Tests

`blood test chip` (31 tests) covers memory map/unknown log/peek, TIMER0..3
crystal periods/pending/IRQ, SRAM2 and
overlay RAM, storage/read-0 high-speed windows, FFT/vector jobs, EQ impulse
response and state words, resampler phase/done and the complete chip-state
round trip, plus TIMER4/5
counting and IRQ 63, interrupt controller enable/priority/pending/latch/OS
tick, GPIO/pinmux/pin events/core/cycle counter, SPI1/SPI2 streams and IRQ
timing, ADC pot/battery completion and IRQ 24, CRC-16 vectors, deterministic
random, P33 watchdog/feed/soft reset/cause, ALNK0 halves/IRQ 11, UART1
MIDI DMA/timeout/IRQ 20, reset retention, the flash model: JEDEC ids for
both parts, unique id, SPI0 handshake, WREN/status, page-program AND/0xFF
semantics, sector/block/chip erase, alignment and wraparound, power cuts
during erase/program, SFCENC unscramble/window reread, and flash reset
retention; and USB: SOF frame/IRQ acknowledge, descriptor enumeration with
VID/PID/product string, bulk MIDI in/out, sysex packet conversion, and
controller reset retention.
