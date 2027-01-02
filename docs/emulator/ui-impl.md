# FM-1 window implementation status (U1/U2 first cut)

The first Blood `ui` window lives in the new `window/` workspace member
(`window.main`). It implements U1 (live shell) and most of U2 (close-
illustration panel + mouse/keyboard input), without audio/MIDI.

- **Runtime:** loads/opens `.fm1/<name>` sessions via the emulator package's
  public `Machine`/ops/session API (`OpError`, `OpenOptions`, `MachineState`),
  holds the session lock, steps `Machine` with wall-clock pacing and a 12 ms
  frame deadline, and saves state atomically on exit and on `A`.
- **Art:** `docs/emulator/ui/panel.svg`/`panel.png` reference art is used as
  the base `panel.png` texture (decoded by the pure `image` package); LCD is
  the live emulated `board.Screen` RGB565 framebuffer; dynamic layers are
  vector `ui.canvas` overlays using `layout.json` coordinates (knobs, pressed
  controls, LED glow from `led_take` duty, power switch/LED, hover).
- **Input:** raw host events -> `layout.hit_design` -> `Machine.key_now`,
  `Machine.encoder_now` (vertical drag = 14 units/detent), `Machine.pot_now`
  (MASTER rotary -> 10-bit ADC ch 4), power toggle. Chords/multi-touch are
  limited by single-pointer capture; keyboard covers all 27 notes plus pause,
  save request, power and quit.
- **Tests:** `window/layout_tests.blood` (16 tests) covers fit/letterbox,
  all 41 hit regions + LCD rejection, board KEYMAP agreement, upper-over-lower
  key priority, hit pads, LED/button duty mapping, MASTER ADC round trip,
  encoder step accumulation with remainder, note keymap, LCD RGBA extraction,
  and pointer/key state transitions.
- **Nix:** `flake.nix` adds `packages.window` (`fm1-window`) and the updated
  `pkgCacheHash` for the `ui`/`image` dependency lock. `nix build path:.#default`
  compiles `fm1` with that hash (when checks/lint are bypassed); `blood lint
  window`, `blood check`, `blood test window` are clean. Building `window`
  under Nix's LLVM 22 clang currently hits Blood 0.0.30's external-FFI
  include sandbox (`stdint.h ... is outside package root`); Apple clang in a
  normal shell builds and runs it (see `window/README.md`). Nix flake builds
  of the whole workspace also currently fail on unrelated lint warnings in
  `emulator/` and require `window/` to be git-tracked.
- **Missing:** audio/MIDI output, debug overlays, editable keymap, user skin
  picker, periodic checkpoints, multi-touch chords, blur-based LED glow.
