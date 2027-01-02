# `window`: the FM-1 desktop window (Blood `ui`)

A native Blood `ui` window that looks like the close-illustration FM-1 panel
(`docs/emulator/ui/panel.png`) and displays a live emulated session from the
same `Machine` the `fm1` CLI uses.

## Run

```sh
# from the repository root (needs docs/emulator/ui/panel.png)
blood build window.main -o /tmp/fm1-window
/tmp/fm1-window --session s_led                       # resume a .fm1 session
/tmp/fm1-window --session demo firmware.fwsc          # open a .fwsc into a session
/tmp/fm1-window --raw --entry 0x02000120 --session demo fw.bin
```

Options: `--root DIR` (default `.fm1`), `--asset PATH` (panel PNG, default
`docs/emulator/ui/panel.png`, must be 2000x1240 RGBA), `--speed F` (real-time
cap multiplier, default 1.0), `--steps N` (fixed instructions per frame, no
wall-clock pacing), `--size WxH` (default 1000x620), `--frames N` +
`--screenshot PATH` (smoke test, exit after N frames), `--overlay MODE`
(start with the overlay `hidden` (default), `compact` or `full`), `--audio`
(live audio output, default on), `--no-audio` (disable audio output),
`--audio-rate N` (audio client rate in Hz, default 44100, 8000..192000),
`--no-save` (do not write the session back), `--help`.

The session lock is held for the whole run (live play); state is saved
atomically on exit and appended to the session log as `op=window`.

## Live audio

The window plays the board's emulated stereo audio through macOS CoreAudio
(default-output `AudioUnit`) on a best-effort basis; audio is on by default and
a failure to open an output device prints a warning to stderr and continues
without sound.

- **Board stream:** ALNK0 halves land in `board.Audio` as 32-bit words holding
  interleaved 24-bit signed L/R samples at 24 MHz / 544 (~44,117.647 Hz).
  Each frame after stepping, `window/audio.blood` drains complete L/R pairs
  from that ring into a reusable f32 buffer (normalized by 2^23), leaving an
  odd trailing word until its partner arrives, and pushes the frames through
  the C shim without blocking.
- **C shim (`platform/audio_mac.c`):** a 32,768-stereo-frame (~0.74 s) lock-free
  SPSC ring between the UI producer and the CoreAudio render callback. The
  callback linearly interpolates from the 44,117.647 Hz board rate to the
  requested client rate (default 44,100 Hz; `--audio-rate` selects another
  8,000..192,000 Hz client rate, and the AudioUnit converts to hardware). No
  locks, allocation, or Blood calls run on the audio thread. Entry points:
  `fm1_audio_open(rate)`, `fm1_audio_close()`, `fm1_audio_push(samples, len,
  frames)`, and `fm1_audio_{active,rate,queued,underruns,overruns,last_error}()`.
  On non-Apple hosts the shim compiles as a stub whose open returns
  unavailable.
- **Pacing and counters:** emitted samples always play at the fixed board
  sample rate, independent of the emulator's real-time ratio. At `--speed 1`
  the queue stays small; if the emulator runs faster than real time (for
  example `--speed 2` or fixed `--steps`) the ring fills and drops the newest
  frames, counted as overruns. If the emulator runs slower, or is paused/power
  off, the callback outputs silence and increments underruns once per
  starvation episode after audio has played. `queued` is the current stereo
  frame backlog in the C ring. Latency is roughly the AudioUnit buffer (about
  10 ms) plus the queued backlog.
- **Overlay:** compact and full overlays add `OUT <state> rate=<hz> q=<frames>
  ur=<underruns> ov=<overruns>` (state is `active`, `unavailable` or `off`)
  next to the existing board `AUDIO pk=... drop=... halves=... words=...`
  line. Audio is stopped and the device is disposed on exit.

### Nix / devshell note

- `blood check`, `blood lint` (0 findings), and `blood test window` (27 tests)
  pass inside `nix develop` with Nix's LLVM 22 clang;
  `blood build window.main -o /tmp/fm1-window` works there directly (no
  `BLOOD_CC` override is needed). (If another workspace member is mid-edit and
  breaks the workspace scan, `blood test window/layout_tests.blood` still
  exercises the window tests.)
- Root `package.blood` sets `entry: "emulator.main"` so the emulator remains a
  program root (`std.sys.Host` wiring in `emulator.main`) even though `window`
  depends on its library. Without it, workspace-wide `blood check` refuses
  `provide { std.sys.Host }` in `emulator.main`.
- `flake.nix` wraps `llvmPackages_22.clang-unwrapped` so Blood 0.0.30's
  external-package FFI sandbox accepts the `ui` package's C sources: clang
  resource headers and compiler-rt runtime libs live under the wrapper prefix
  (`$out/lib/clang/22`), and the nix apple-sdk's symlinked `usr/include` headers
  (cups, ncurses, libiconv) are mirrored as real files in
  `$out/include/fixups`; `SDKROOT` points at that same SDK for `nix develop`
  and flake builds/tests. Root cause: Blood only admits headers canonicalized
  under the compiler prefix (`lib/clang`, `include`) or `SDKROOT`, while Nix
  splits clang headers/libs across store outputs and symlinks some SDK headers
  outside the SDK path.
- `nix build path:.#default` (updated
  `pkgCacheHash = sha256-Unpsa7tw9RFnWZl5ysICuc188EoNPswnbmJ/mWwYH98=`) and
  `nix build path:.#window` pass, including the window tests.
  `nix flake check path:. -L` passes on this working tree. A plain
  `nix build .#window` / `nix flake check -L` needs all files, including this
  branch's new root `package.blood`, committed/tracked by git (Nix flakes only
  see tracked files); `path:.#...` includes untracked files.

## Controls

- **Mouse:** click/hold any of the 41 keys/buttons (buttons 0..13, note keys
  14..40 = F3..G5); drag encoders vertically (14 design units per detent ->
  quadrature clicks into the board encoder model); drag MASTER rotary
  (`atan2(dx, -dy)`, clamped ±135 deg -> 10-bit ADC ch 4); click the top-edge
  power switch to toggle UI power (off pauses stepping and darkens LCD/LEDs).
  Clicks on the LCD never hit a control.
- **Keyboard:** `Esc` quit, `Space` pause/resume, `A` or `F8` save session now,
  `P` power toggle; notes `Z S X D C V G B H N J M , L . ; / Q 2 W 3 E R 5 T 6 Y`.
  Note keys feed the board matrix by control id, not semantic MIDI.
- **Debug overlay / run control:** `F1` or `Tab` cycles
  hidden -> compact status -> full debug panel -> hidden; the default is hidden.
  `F5` or `Enter` pauses if running, otherwise steps one instruction/unit
  (pairs execute atomically); `F6` is a step alias (simple step-over);
  `F7` reloads the last on-disk saved session state (pause + inspect);
  `F9` toggles an `exec` breakpoint at the current PC in `session.json` (and logs
  it); `F10` clears all breakpoints. Read/write breakpoints already in the
  session metadata are applied as `Machine` watches, and exec breakpoints pause
  the run before the matching instruction. Only F-keys/Tab/Enter are claimed
  as debug keys; every note key stays on the music map.

## Display and rendering

- Base panel: `docs/emulator/ui/panel.png` decoded at runtime with the pure
  `image` package and uploaded as a `ui` texture, drawn at a letterboxed
  fit transform (`min(win_w/1000, win_h/620)`).
- LCD: 240x240 RGBA texture regenerated from `board.Screen.fb` (RGB565) only
  when `revision` or backlight/power changes, drawn at design rect
  `(288, 94, 176, 176)` with `ui`'s image sampling. Backlight off / power off
  fills `#05070b`.
- Dynamic vector overlays on stacked `v.canvas` layers (each under the
  128-triangle limit): redrawn knob caps + pointers rotated by accumulated
  UI angles (MASTER from ADC), pressed darkening, key LED slots and button
  backlight tints driven by `board.Board.led_take(now)` duty, power switch
  moved right + power LED glow, hover outline.
- Frame loop: raw `Window.poll_window` events, wall-clock paced stepping
  (`target = dt * 240e6 * speed` cycles, capped 16M) with a 12 ms frame
  deadline so input stays responsive even when the interpreter is slower than
  real time; `--steps` switches to a fixed deterministic budget. Title shows
  session, achieved real-time %, and running/paused/halted/power-off.
- Every frame calls `scene.step_host_with` and `Window.present`; resizes are
  fed through `Scene.input_with(.Resize)`.
- Debug overlays draw on top of the letterboxed panel with the `ui` text
  primitive (`View.paint_text`, `FACE_MONO`) over a semi-transparent dark
  `ui` group, entirely to the right of the LCD glass (design x >= 620), so the
  compact/full panels never cover the screen. Compact (right-top strip) shows
  state, PC, cycles/ms, real-time %, short state hash, breakpoint count,
  unknown-access count, last status and audio output state/queue/underruns/
  overruns. Full (right side) adds flags, SP/SSP/USP,
  core 1 status/fault, USB attached/configured/failed, audio peak/dropouts/
  halves/words and output state/rate/queue/underruns/overruns, LCD
  frame/revision, unknown first access, r0..r15, five
  disassembly instructions from the current PC (with ELF symbols when the
  session has them), 32 bytes around PC and 32 around SP. Lines refresh every
  frame; the canonical state hash is recomputed at ~4 Hz because it serialises
  the whole Machine. Clicks inside a visible overlay are ignored so hidden
  controls don't fire.

## Implemented vs missing

Implemented: live emulated LCD, full panel art, 41 control hit regions and
matrix feeding, encoder drag clicks, MASTER ADC, power switch/LED, LED duty
overlays, knob rotation, hover/pressed visuals, session open/load/lock/save
(with exit save), keyboard note map, debug overlays (hidden/compact/full with
`--overlay`), step/reload/save/breakpoint controls, exec breakpoint stopping
and read/write watchpoints, `--frames`/`--screenshot` smoke test, live
CoreAudio stereo audio output with resampling and queue/underrun/overrun
visibility (`--audio`, `--no-audio`, `--audio-rate`), pure tests for geometry,
hit testing, scaling, LED mapping, ADC, encoder steps, LCD extraction,
pointer/key input, note mapping, overlay key/rect logic, state formatting,
breakpoint toggling and audio sample conversion/ring draining/resampling
math.

Missing / later: MIDI input, system volume or output-device selection (uses
the macOS default output), recording/export from the window, trace/exception-log
and rewind UI, true source-level single-step/step-over across calls (F5/F6 are
single-unit steps), multi-touch chords (single pointer capture), editable
keymap file, user skin selection (asset path works), periodic checkpoint saves
(state is saved on exit, `A`/`F8`, and reloaded with `F7` from the on-disk
state), and LED glow is a simple quad tint rather than Gaussian blur.
Breakpoint edits write `session.json` immediately; watchpoint hits stop after
the accessing instruction, and F9 only toggles `exec` breakpoints (use
`fm1 breakpoint` for read/write specs).

## Testing overlays

```sh
blood build window.main -o /tmp/fm1-window
# smoke-test snapshots with no session writes:
/tmp/fm1-window --root /tmp/fm1wroot --session demo --steps 20 --frames 5 \
  --no-save --overlay full --screenshot /tmp/fm1-full.png
# interactive: F1 or Tab cycles hidden/compact/full; F5/Enter steps; F9/F10
# toggle/clear breakpoints; F7 reloads the last saved state; F8/A saves.
```

## Files

- `layout.blood`: geometry constants from `layout.json`, controls/encoders,
  `fit`, `hit_design`/`hit_window`, LED/ADC/encoder helpers, palette colors,
  overlay key/mode/rect helpers, debug text formatters and breakpoint toggle.
- `render.blood`: `WindowState`, `draw`, canvas painters and the text overlay.
- `main.blood`: CLI, session load/save, event loop, stepping, input handling,
  audio draining/pushing, overlay updates, reload and breakpoint run control.
- `audio.blood`: audio FFI service binding, sample normalization, board ring
  draining, rate parsing, resample ratio and overlay formatting helpers.
- `platform/audio_mac.c`: CoreAudio AudioUnit shim with a lock-free SPSC
  stereo ring, linear resampler and stats (portable stub on non-Apple hosts).
- `layout_tests.blood`: 20 pure/headless tests.
- `audio_tests.blood`: 7 pure audio helper/ring tests.
