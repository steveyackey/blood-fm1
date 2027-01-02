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
`--screenshot PATH` (smoke test, exit after N frames), `--no-save` (do not
write the session back), `--help`.

The session lock is held for the whole run (live play); state is saved
atomically on exit and appended to the session log as `op=window`.

### Nix / devshell note

- `blood check`, `blood lint` (0 findings), `blood test window` (16 tests), and
  the full `blood test` (199 tests) pass inside `nix develop` with Nix's LLVM 22
  clang; `blood build window.main -o /tmp/fm1-window` works there directly (no
  `BLOOD_CC` override is needed).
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
- **Keyboard:** `Esc` quit, `Space` pause/resume, `A` save session now, `P` power
  toggle; notes `Z S X D C V G B H N J M , L . ; / Q 2 W 3 E R 5 T 6 Y`.
  Note keys feed the board matrix by control id, not semantic MIDI.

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

## Implemented vs missing

Implemented: live emulated LCD, full panel art, 41 control hit regions and
matrix feeding, encoder drag clicks, MASTER ADC, power switch/LED, LED duty
overlays, knob rotation, hover/pressed visuals, session open/load/lock/save
(with exit save), keyboard note map, `--frames`/`--screenshot` smoke test,
pure tests for geometry, hit testing, scaling, LED mapping, ADC, encoder
steps, LCD extraction, pointer/key input and note mapping.

Missing / later: audio output, MIDI input, real-time audio pacing/dropout
counter, debug overlays (registers/disassembly/memory/trace/breakpoints/
rewind), multi-touch chords (single pointer capture), editable keymap file,
user skin selection (asset path works), periodic checkpoint saves (state is
saved on exit and on `A` only),
and LED glow is a simple quad tint rather than Gaussian blur.

## Files

- `layout.blood`: geometry constants from `layout.json`, controls/encoders,
  `fit`, `hit_design`/`hit_window`, LED/ADC/encoder helpers, palette colors.
- `render.blood`: `WindowState`, `draw` and canvas painters.
- `main.blood`: CLI, session load/save, event loop, stepping, input handling.
- `layout_tests.blood`: 16 pure/headless tests.
