# FM-1 hardware demo firmware

Four Blood firmware programs that exercise the FM-1 device models end to end
through `firmware.mmio`:

| Demo | Entry | Hardware exercised |
| --- | --- | --- |
| `screen_bars.blood` | `firmware.demos.screen_bars.entry` | SPI1 BUF/CNT DMA + PC8 D/C -> ST7789 240x240 RGB565, 8 color bars |
| `led_blink.blood` | `firmware.demos.led_blink.entry` | GPIO LEDs PA9/PA10/PH6/PH9, 74HC595 key columns (PA4/PA3/PA1), row inputs (PA0/PA5-8/PB7), key map, status in RAM |
| `audio_tone.blood` | `firmware.demos.audio_tone.entry` | ALNK0 stereo DMA double buffer, half-complete polling/refill, ~2.2 kHz square wave |
| `button_tone.blood` | `firmware.demos.button_tone.entry` | Key-matrix scan gating ALNK0 square-wave output (silence until a key is held) |

Each of the four hardware demos also contains small host-side unit tests for
its pure helpers.  `slice.blood` is a separate layout regression program for
the slice/struct padding fix (see `firmware/README.md`).

The linker script reserves `0x01C50000..0x01C70000` for fixed DMA/scratch
buffers; the heap stops at `0x01C50000`, so these addresses are not inside the
heap.

## Build

From the workspace root, inside `nix develop` (which provides `blood` and sets
`FM1_PI32V2_LLVM`):

```sh
fm1() { /tmp/fm1-demo "$@"; }            # after: blood build emulator.main -o /tmp/fm1-demo
fm1 fw build firmware.demos.screen_bars.entry --out /tmp/demo-screen --fwsc
fm1 fw build firmware.demos.led_blink.entry    --out /tmp/demo-led    --fwsc
fm1 fw build firmware.demos.audio_tone.entry   --out /tmp/demo-audio  --fwsc
fm1 fw build firmware.demos.button_tone.entry  --out /tmp/demo-button --fwsc
```

Or without installing `fm1`:

```sh
blood run emulator.main -- fw build firmware.demos.screen_bars.entry --out /tmp/demo-screen --fwsc
```

## Run and verify

All four are run the same way through a session:

```sh
fm1 open /tmp/demo-screen/fw.fwsc --session s_screen --json
fm1 run  --session s_screen --ms 200 --json
fm1 screen --session s_screen --out /tmp/demo-screen/bars.png --json
```

### Observed results (compat-240, 240 MHz)

- **screen_bars** (`--ms 200`): `stopped=limit_guest`, 0 unknown accesses,
  `display_on=true`, `lit=true`, `frames=2` (software reset + one full RAMWR),
  `revision=57601`, screen hash `0x7764c0844a9be425`. The 240x240 RGBA PNG has
  8 distinct vertical bars, 30 px wide each: white `(255,255,255)`, yellow
  `(255,255,0)`, cyan `(0,255,255)`, green `(0,255,0)`, magenta
  `(255,0,255)`, red `(255,0,0)`, blue `(0,0,255)`, orange `(255,165,0)`;
  pixels at `(15,0)`, `(15,120)`, `(15,239)` etc. match, and boundary
  `x=29/30` changes white -> yellow.
- **led_blink** (`--ms 100`): 0 unknown accesses; RAM `0x01C6F000` reads
  `last_key=0` and `0x01C6F004` reads `scan_count=0x837` (2103 scans). With
  `fm1 input --session s_led '0:PLAY'` + 20 ms run, `last_key=0x0d` (control
  12 + 1); release returns it to 0. With `'0:C4'`, `last_key=0x16` (control
  21 + 1). Write breakpoints on the LED ports capture the firmware driving
  PA9/PA10 and PH6/PH9:
  - `write:0x50000` hits values `0x00000200` (PA9), `0x00000400` (PA10),
    `0x00000010`/`0x00000018` (PA4 SER / PA3 SRCLK), `0x00000008` (PA3),
    `0x00000002` (PA1 RCLK).
  - `write:0x501C0` hits `0x00000040` (PH6) and `0x00000200` (PH9).
- **audio_tone** (`--ms 50`): 0 unknown accesses; `fm1 audio` reports
  `peak=0.5` (`peak_raw=4194304`), `halves=68`, `words=4352`,
  `overwritten=0`, `dropouts=0`.
- **button_tone** (`--ms 30`, no key): 0 unknown accesses; `fm1 audio` reports
  `peak=0.0`, `halves=41`, `words=2624`, `dropouts=0`; RAM `0x01C6F000` reads
  0. Then `fm1 input --session s_button '0:C4'` + `--ms 30`: RAM `0x01C6F000`
  reads `0x16` (control 21 + 1) and `fm1 audio` reports `peak=0.375`
  (`peak_raw=3145728`), `halves=82`, `words=5248`, `dropouts=0`.

Notes:

- SPI1 CON bit 13 is the IRQ enable in the chip model; the screen demo keeps
  it clear so BUF/CNT transfers complete synchronously.
- The backlight is PA2 active low; the screen demo leaves it low (lit) and
  `Board.new()` starts with the backlight on.
- `fm1 memory` can inspect RAM but not GPIO SFRs; LED pin activity is checked
  with write breakpoints (`fm1 breakpoint --add write:0x50000`), and key /
  audio state via RAM status and `fm1 audio`.  Status words are at
  `0x01C6F000` (`last_key`/key), `0x01C6F004` (scan count for `led_blink`),
  and `0x01C6F008` (delay sink) in the reserved DMA/scratch window.
