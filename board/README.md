# `board` package: M-VAVE FM-1 board model

Pure Blood package (`caps: []`, dependencies `chip`, `cpu`). The board owns the
FM-1 panel, key/encoder matrix and LED/backlight inputs, audio sink, pot and
battery values. It observes the chip through explicit event queues and drives
the chip's GPIO input latches and ADC inputs through `Board.sync`.

## Files

| File | Contents |
| --- | --- |
| `lib.blood` | Top-level `Board`, input/output wiring (`Board.sync`, `push_inputs`), convenience `BoardBus` implementing `cpu.Bus` |
| `screen.blood` | `Screen` ST7789 240×240 RGB565 model, command parser, framebuffer, hash/RGBA helpers |
| `keys.blood` | `Keys` matrix/74HC595/encoder state and `Leds` brightness accumulator |
| `audio.blood` | `Audio` bounded ring, 24-bit sample helper, ALNK0 half intake, dropout counter |
| `board_tests.blood` | Unit tests for screen, keys/encoders/LEDs, ADC wiring, audio/dropouts, copy determinism, BoardBus |

## Wiring (hardware.md / fm1-emu)

- **Screen** on SPI1: 240×240, RGB565 high byte first; D/C = PC8, CS = PC7
  (the chip tags each SPI1 byte with PC8; the board does not model CS). Commands
  handled: `0x2A` column window, `0x2B` row window (4 arg bytes each, big
  endian, end clamped to 239), `0x2C` RAMWR (pixel stream), `0x21`/`0x22`
  inversion, `0x28`/`0x29` display off/on, `0x36` MADCTL, `0x3A` pixel format,
  `0x01` software reset (clears fb, display off, inversion off, frames++).
  Other commands are stored (`cmd`) and ignored. Window writes advance through
  the window like fm1-emu's lcd.rs (invalid x0>x1/y0>y1 windows ignore pixels;
  a partial window increments `frames` after its last pixel; unchanged pixels
  do not bump `revision` or set `dirty`). Backlight is PA2 active low.
- **Keys**: 11 active-low columns from two 74HC595s (PA4 SER, PA3 SRCLK,
  PA1 RCLK, MSB first; SPI2 BUF/DMA bytes also shift MSB first), 6 rows
  PA0, PA5, PA6, PA7, PA8, PB7 pulled up (low = closed).
  `KEYMAP` row order is row 0 PA0 (encoder contacts only), 1 PA5, 2 PA6,
  3 PA7, 4 PA8, 5 PB7. Control ids: 0..13 buttons (OCT-, OCT+, FX, SEL, ENV,
  LFO, EDIT, GLO, HOME, SAVE, ARP, SEQ, PLAY, REC), 14..40 note keys F3..G5.
- **Encoders** E0..E6 contacts `(colA,rowA,colB,rowB)`:
  E0 0/0,1/0; E1 2/0,3/0; E2 8/1,9/1; E3 8/0,9/0; E4 6/0,7/0;
  E5 4/0,5/0; E6 0/5,1/5. Quadrature states 0=(0,0), 1=(1,0), 2=(1,1),
  3=(0,1); contacts make rows low when their Gray bit is 1.
- **LEDs**: PA9 (row1), PA10 (row2), PH6 (row3), PH9 (row4) light the LED
  at that row/selected column. Brightness is accumulated cycle time per id
  (0..40) by `Leds`, matching fm1-emu's led_credit/flush semantics.
- **ADC**: master pot on channel 4, battery on channel 3, analog key rows
  PA7/PA8/probe on channels 0/1/2. Board defaults: pot 900, battery 640,
  rows 1023 (open). Channels 0/1 read the pressed key's pill through the row
  pin's pull-up or driver (PA7/PA8 DIR/PU/HD0/HD from the chip's port A
  registers, `pill_reading` as in fm1-emu: default note velocity 100, buttons
  force 1, open 1023, driven low 0); unconfigured rows fall back to
  `row_analog`. `Board.sync` pushes these into `chip.set_adc_input` and the
  matrix rows into `chip.set_gpio_low` for ports A and B.

## Public API

`Board` (`Board.new()`, `Board.with_audio_capacity(cap)`; fields `screen`,
`keys`, `leds`, `audio`, `pot`, `battery`, `row_analog`, `pa_out`, `ph_out`,
`backlight_on`, `now` are public plain data):

- Inputs: `set_key(control, down) -> bool` (rejects >40), `key_down(control)`,
  `set_encoder_delta(id, clicks) -> bool` (one click = 4 transitions, positive
  = clockwise; timed at `enc_step_cycles`, default 2 ms at 240 MHz),
  `set_encoder_state(id, state) -> bool` (direct Gray phase 0..3),
  `set_encoder_step_cycles(cycles)`, `set_pot(v)`, `set_battery(v)`,
  `set_row_analog(ch, v)` (clamped 0..1023).
- Wiring/sync: `Board.sync(mut chip)` drains chip `PinEvent`s, `AudioHalf`s,
  `SpiByte`s and SPI2 bytes, advances encoders to `chip.cycles`, credits LED
  time, and pushes ADC/row levels into the chip. `Board.push_inputs(chip)`
  does only the input push. `Board.step(chip, cycles)` calls `chip.tick`
  then `sync`.
- Outputs/queries: `Board.display_lit()` (display on and backlight on),
  `Board.led_peek(now) -> [f32; 41]` / `led_take(now) -> [f32; 41]`
  (brightness fractions; also inspect `board.leds.acc`), `Board.keys.pa_in()`,
  `keys.pb_in()`, `keys.rows_low() -> u32` (packed 6-bit row mask),
  `keys.latched`, `keys.shift`, `keys.encoder_state(id)`.
- `Screen`: `feed(byte, data)`, `peek_pixel(x, y)`, `fb` (57600 `u16` words),
  `hash64()`, `revision`, `dirty`/`clear_dirty()`, `frames`, `display_on`,
  `inverted`, `to_rgba8() -> Vec<u8>`, helpers `rgb565_to_rgba`,
  `rgb565_r/g/b`. `SCREEN_W=SCREEN_H=240`.
- `Keys`: `new`, `set_key`, `key_down`, `shift_bit`, `shift_byte`, `latch`,
  `set_encoder_delta`, `set_encoder_state`, `encoder_state`, `sync_encoders`,
  `rows_low`, `pa_in`, `pb_in`, `key_at(row, col)`.
- `Leds`: `new`, `credit(pa_out, ph_out, latched, cycle)`, `peek(...)`,
  `take(...)`, `led_lines_from_pins`, public `acc`.
- `Audio`: `new`/`with_capacity(cap)`, `push_word`/`word_at`/`pop_word`,
  `sign_extend24(word)`, `accept_half(chip, addr, words, cycle)`,
  `clear_sink`, fields `ring`, `head`, `count`, `capacity`, `total_words`,
  `overwritten`, `halves`, `dropouts`, `peak`. Ring is bounded (default
  65,536 words = 32,768 stereo frames); overflow overwrites oldest words and
  increments `overwritten`.
- `BoardBus` (`BoardBus.new(move board, move chip)`, fields `board`, `chip`,
  `sync()`, `advance(cycles)`, `set_key`, `set_encoder_delta`, `set_pot`,
  `set_battery`) implements `cpu.Bus`: writes go to the chip then
  `board.sync`; reads fetch `cpu`/chip state; `advance` ticks the chip then
  syncs.

Typical integration loop: `BoardBus.advance(cycles)` per instruction/cycle
(compat: 1 cycle per instruction), with cpu `step` given the `BoardBus`;
periodically read `board.screen` / `board.audio` / `board.leds`.

## Ordering caveat

`Board.sync` handles GPIO pin events before SPI2 bytes within one call (the
chip records them in separate queues). When firmware uses SPI2 DMA to shift
the matrix and then pulses PA1 (RCLK) to latch, call `sync` after each chip
write (`BoardBus` does this), or at least between the SPI2 CNT/BUF write and
the latch pin write; otherwise the latch may see the old shift register.
Direct PA bit-banging is unaffected because every shift/latch edge is ordered
inside the pin-event list.

## Approximations / missing

- Analog key pills are modeled for channels 0/1 with a fixed default note
  velocity (100 of 127) and button force 1; per-press velocity, aftertouch
  pressure ramps and the small ADC noise dither are not modeled. Channel 2
  (probe/PA10) stays `row_analog`.
- Encoder debounce/detent filtering is left to firmware; the board supplies
  raw Gray contacts and a simple timed transition queue (one transition per
  2 ms at 240 MHz, configurable).
- LCD rotation (`MADCTL`), RGB/BGR order, inversion and `0x3A` format are stored
  but not applied to the framebuffer (matches fm1-emu: native RGB565 pixels
  as written; `to_rgba8` uses RGB565 directly). No CS pin gating or partial
  reset of a command stream.
- Audio dropout heuristic is simplified versus fm1-emu's 11-half alternating
  pattern: a repeated non-flat half at the same address with the same content
  hash counts one dropout; silence/flat repeats do not. No 16-bit conversion
  or resampling/ringback; `peak` is the raw 24-bit absolute peak. Half
  buffers may live in main RAM, SRAM2 (including the cache RAM ways) or the
  overlay window; `Audio.accept_half` reads them through `Chip.peek32`.
- SPI1 transfer completion timing is owned by `chip`; the screen consumes
  bytes synchronously in compat mode.
- MIDI/USB jacks, SD card, flash chip part/JEDEC, knob LEDs panel drawing and
  window UI are outside this package.

## Tests

`blood test board` (13 tests) covers ST7789 commands/window/clipping/hash/
dirty/RGBA, SPI1 DMA drawing and PA2 backlight, key matrix row/column scan and
encoder phases, quadrature timing, LED brightness accumulation, pot/battery/
analog channels to ADC, pressed-key ADC row pills with open/driven-low reads,
ALNK0 halves/IRQ 11/ring bound/dropout counting, an ALNK0 half buffer held in
SRAM2, `Board` state serialization round trip, copy determinism of `Board`
and `Chip`, and `BoardBus`.
