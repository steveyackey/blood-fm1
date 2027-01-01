# FM-1 hardware for the emulator

A working summary, with the source to read for each part. When sources disagree, trust them in this order:
chip recordings in `pi32v2-isa/hw/`, then fm1-emu, then the wiki.

## Sources

Revisions read on 2027-01-01. Pin what you generate from.

| Short name | Where | Best for |
| --- | --- | --- |
| isa | [tidelands/pi32v2-isa](https://github.com/tidelands/pi32v2-isa) `afcf24b` | Encodings, behaviour, chip recordings |
| emu | [joakimeriksson/fm1-emu](https://github.com/joakimeriksson/fm1-emu) `80943d6` | Devices, boot, test catalogue |
| wiki | [fm1-dev/wiki](https://github.com/fm1-dev/wiki) | Background, each fact tagged by evidence |
| bsp | [hugelton/felucca-bsp](https://github.com/hugelton/felucca-bsp) | How firmware uses each device |
| report | [fm1-emu report](https://joakimeriksson.github.io/fm1-emu/fm1-emu-report.pdf) | Emulator compared with a real unit |

## Chip

JieLi AC791N (WL82). Two pi32v2 cores, 32-bit little endian, single-precision float in hardware.

| Item | Value | Source |
| --- | --- | --- |
| CPU clock | 360 MHz from the V15 loader, 320 MHz from V16. fm1-emu assumes 240 MHz | wiki, emu |
| RAM | 512 KiB at `0x01C00000` | wiki |
| Flash | 1 MiB. Code runs in place at `0x02000000`, which is flash offset `0x4000` | wiki |
| App entry | `0x02000120` for every image the wiki knows. Read it from the package anyway (below) | wiki, emu |
| Vectors | 128 words at `0x01C7FE00`, shared by both cores | emu |
| Mask ROM | 7,056 bytes at `0x01E00000`. We have no copy. What looked like ROM calls in stock V13 turned out to be code in RAM. Stop and explain if an app does call it | isa, emu |

V15 has `app.bin` at flash `0x4120`, but V16 has it at `0x4140` (wiki). That suggests a different entry for V16, which is
not confirmed.

### State at app entry

Recorded on a real unit, `isa: hw/fm1-2026-11-14-bootprobe`:

- `r0` = `0x01C7FE08`, pointing at the boot object. `r1` = the entry. `psr` = 0. `icfg` = `0x02050500`
- Boot object: `0x01C7FE20`, `0x4000`, `0x02000000`, chip key `0x980F`, trim `0xF80A`, eight `0xFF` bytes, then the
  32-byte flash header (`emu: write_boot_info`)
- `sp`, `ssp` and `usp` start as three different values. Core 0 starts in user mode, core 1 in supervisor mode

Skip the real loader. Start the app in this state.

## Instructions

Instructions are 2, 4 or 6 bytes. The table `isa/pi32v2.toml` has 1,171 forms, 1,085 confirmed on the chip.

**Use three things from `isa` together:**

1. `isa/pi32v2.toml`: encodings and syntax. Format in `docs/TABLE-FORMAT.md`. Its text describes behaviour in prose only.
2. `tools/hwtest/semantics/*.py`: about 2,500 lines of runnable models that agree with the chip recordings.
3. `hw/`: the recordings, to turn into tests.

Control flow, pairs and blocks are in `tools/llvm/sim.py` and in emu's `crates/fm1-core/src/lib.rs`.

Rules that are easy to get wrong. Full list in emu's `docs/isa-notes.md`, "Hardware facts":

- **Flags:** `psr` bits 3 to 0 are N, Z, C, V. C set means no borrow. Which instructions write which flags is
  irregular, so follow the models.
- **Pairs:** an instruction marked `#` runs together with the next. The second reads registers from before the first.
  If both write one register, the first wins.
- **`if (...) {` blocks** count units, where a pair is one unit.
- **`rep`** runs at most 32 times. From 32 up it runs `(count & 31) + 1` times. Interrupts wait until it ends.
- **Shift by 0** in the immediate forms means 32.
- **Float:** NaN results are `0x7F800001`. Conversions clamp. Do not trust the host for NaN, rounding or min/max.
- **Divide by zero** gives 0, unless `EMU_CON` bit 2 is set.
- **Misaligned** 16-bit and 32-bit RAM access always traps, about 7 instructions late, and still moves the
  aligned-down word. fm1-emu faults here only in its strict mode. Record it in `compat` and fault in `device`.
- **Interrupts** nest only while `reti` is saved on the stack.
- **`copex`** (sine, log, exp, square root) has no bit-exact model. Compare with a tolerance. See `docs/COPEX.md`.

Open questions are listed in isa's `docs/GAPS.md`.

## Memory map

From emu's `crates/fm1-soc/src/lib.rs` unless noted. Model them in the order of the last column, which is the build step.

| Address | Device | IRQ | Step |
| --- | --- | --- | --- |
| `0x10000` | Clocks. `0x10008` bit 3 releases core 1 | | 3 |
| `0x10800` | TIMER4: free-running 24 MHz | | 3 |
| `0x10900` | TIMER5: firmware tick, usually 10 kHz, from 6 MHz | 63 | 3 |
| `0x11800` | USB device | | 6 |
| `0x11900` | Analogue and PLL. Mostly stored values | | 3 |
| `0x11C00` | SPI0: flash chip | | 4 |
| `0x11D00` | SPI1: screen | 16 | 3 |
| `0x11E00` | SPI2: stock firmware's key scan, by DMA | 37 | 6 |
| `0x12100` | UART1: MIDI in, 31,250 baud | 20 | 4 |
| `0x12E00` | ALNK0: audio out, DMA | 11 | 3 |
| `0x13100` | ADC: master pot on channel 4, battery on 3 | 24 | 4 |
| `0x13500` | CRC-16 | | 4 |
| `0x13B00` | Random numbers. Use a seeded generator: a constant 0 hangs stock firmware | | 6 |
| `0x13E08` | P33: watchdog, reset, reset cause | | 4 |
| `0x14300` | Resampler (bsp `ACCEL.md`) | 58 | 7 |
| `0x1E000` | EQ | | 7 |
| `0x20000` | Bluetooth. Store only | | 7 |
| `0x40200`, `0x40300` | Flash controller and its unscrambling | | 4 |
| `0x50000` | GPIO, `0x40` bytes a port, A to H | | 3 |
| `0x51000` | Pin mapping | | 3 |
| `0x01EE0400` | FFT and vector engine | | 7 |
| `0x01EEE000` | Core control, cycle counter, guards | | 3 |
| `0x01EEF000` | Interrupt controller, exception cause, RTOS tick (IRQ 3) | | 3 |

Interrupt enables and priorities are four bits a source: core 0 at `0x01EEF100`, core 1 at `0x01EEF300`. Software
interrupts are set at `0x01EEF1A0` and cleared at `0x01EEF1A4`. The header comment of emu's
`crates/fm1-soc/src/periph.rs` describes most device registers and is the best single page to read.

## Board

**Screen.** ST7789 type, 240 × 240, RGB565, high byte first, on SPI1. Data/command is PC8, chip select PC7. Handle
`2A`, `2B` and `2C` first. Store the rest. `compat` finishes transfers at once. A full frame takes about 82 ms at
11.2 MHz on the device (report).

**Keys and encoders.** Eleven columns, six rows. Two shift registers drive the columns: PA4 data, PA3 clock, PA1
latch, most significant bit first. A low bit selects a column. Rows PA0, PA5 to PA8 and PB7 read low when pressed.
Firmware bangs these pins itself, so model the shift register, not the scan.

| Row | Columns 0 to 10 (control number) |
| --- | --- |
| PA5 | 5, 11, 4, 10, 3, 9, 2, 8, none, none, none |
| PA6 | 34, 35, 36, 37, 38, 40, 39, 13, 7, 6, 12 |
| PA7 | 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33 |
| PA8 | 0, 1, 15, 14, 17, 16, 19, 18, 20, 21, 22 |

Encoder contacts A and B, as column/row: E0 0/PA0 and 1/PA0. E1 2/PA0 and 3/PA0. E2 8/PA5 and 9/PA5. E3 8/PA0 and
9/PA0. E4 6/PA0 and 7/PA0. E5 4/PA0 and 5/PA0. E6 0/PB7 and 1/PB7. Source: bsp `boards/fm1/fm1_input.h`.

**LEDs.** PH6, PH9, PA9 and PA10 light the selected column. Average over time to get brightness.

**Audio.** Stereo 32-bit words holding 24-bit samples, in a buffer of two halves. Each finished half raises IRQ 11.
The real rate is 24 MHz / 544, about 44,118 Hz. Count a dropout when a half plays without being refilled.

**Flash chip.** Two parts exist: `85 60 14`, and `B3 60 14` in newer units. Some firmware behaves differently on each, so
make it an option. Support power loss during an erase or write, which fm1-emu does with `FM1_FLASH_CUT`.

**Stock patches.** M-VAVE's sounds live in a flash area that updates do not carry. A blank chip leaves stock firmware
without its bank, so fm1-emu installs a small one of its own. See the top of its `crates/fm1-soc/src/fwsc.rs`.

## Packages

A `.fwsc` file holds a flash image, an update loader, and sometimes extra regions. Headers use a simple CRC-driven
XOR stream with key `0xFFFF`. The app area is scrambled in 32-byte blocks with the chip key `0x980F`. CRCs are
CRC-16 with polynomial `0x1021`, starting at 0. There is no signature.

Use the whole package, not just `app.bin`. Melodee 1.6.0 showed a setup error until its resource region (entry type
101) was loaded. Read the wiki's `Firmware-Package-Format.md` and emu's `fwsc.rs` together.

## Timing on a real unit

Cycles per instruction at 240 MHz, measured by the fm1-emu author (report, table 5). For the `device` profile.

| Class | Cycles | Class | Cycles |
| --- | --- | --- | --- |
| nop, and, add | 0.58 to 0.75 | load | 1.25 to 1.34 |
| multiply | 1.92 | store | 1.42 |
| divide | 6.75 | load feeding a load | 3.08 |
| branch, not taken | 0.85 | branch, taken | 6.50 |
| call and return | 10.2 | goto | 5.17 |

Flash cache: 32 KiB, 64-byte lines, about 300 cycles a miss at 240 MHz.

## Lessons from fm1-emu

Bugs that cost its author time, from its `PLAN.md` and report:

- Register accesses it did not know, logged from the start, drove the whole device model.
- ADC conversions that finished instantly caused 2.4 million interrupts a second in the SMK-37's firmware.
- An interrupt between an interrupt handler's register restore and its return looped forever, until nesting followed
  the `reti` rule.
- Checking time limits per block instead of per instruction changed the audio of 10 of 84 firmwares.
- Two-core firmware spent most of its time retrying locks until the waiting core handed over at once.
