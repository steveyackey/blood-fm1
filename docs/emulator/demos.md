# Blood hardware demo firmware gate

`firmware/demos/` contains four Blood firmware demos that exercise the FM-1
device models end to end through `firmware.mmio`. Their source and full
run notes are in [firmware/demos/README.md](../../firmware/demos/README.md).

| Demo | What it proves |
| --- | --- |
| `screen_bars` | SPI1 BUF/CNT + PC8 D/C -> ST7789 command parser, 240x240 RGB565 framebuffer, 8 color bars |
| `led_blink` | GPIO port A/H LED pins, 74HC595 shift/latch columns, key-matrix row scan, key map |
| `audio_tone` | ALNK0 stereo DMA halves, pending-bit poll/refill loop, zero dropouts |
| `button_tone` | Matrix scan gates ALNK0 tone; silent with no key, audible at 0.375 peak with C4 held |

Build and check (workspace root, inside `nix develop`):

```sh
blood build emulator.main -o /tmp/fm1-demo
/tmp/fm1-demo fw build firmware.demos.screen_bars.entry --out /tmp/demo-screen --fwsc
/tmp/fm1-demo fw build firmware.demos.led_blink.entry    --out /tmp/demo-led    --fwsc
/tmp/fm1-demo fw build firmware.demos.audio_tone.entry   --out /tmp/demo-audio  --fwsc
/tmp/fm1-demo fw build firmware.demos.button_tone.entry  --out /tmp/demo-button --fwsc
blood check && blood lint firmware && blood test firmware
```

Observed on `compat-240`:

- `screen_bars` (`--ms 200`): screen hash `0x7764c0844a9be425`, `frames=2`,
  `revision=57601`, `display_on=true`, `lit=true`, 8 distinct RGB565 bars in
  the PNG.
- `led_blink` (`--ms 100`): `scan_count=2103`, `last_key=0` (status words at
  `0x01C6F000`/`0x01C6F004`); `0:PLAY` sets `last_key=0x0d`, `0:C4` sets `0x16`. Write breakpoints observe PA9/PA10
  (`0x200`/`0x400` at `0x50000`) and PH6/PH9 (`0x40`/`0x200` at `0x501C0`).
  The DMA/scratch window `0x01C50000..0x01C70000` is reserved in `fm1.ld`,
  outside the heap.
- `audio_tone` (`--ms 50`): peak `0.5`, halves `68`, words `4352`,
  dropouts `0`.
- `button_tone`: no key peak `0.0` (halves `41`); after `0:C4`, peak `0.375`
  (halves `82`, words `5248`, dropouts `0`), status `0x16` at `0x01C6F000`.
