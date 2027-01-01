# FM-1 window: UI plan

Status: draft for Steve, 2027-01-01. The agent interface does not depend on this
document. This covers the optional live window planned for step 8 (and the
"live play sooner" option after step 4).

## Goal

A desktop window that looks and feels as close to a real FM-1 as we can make
it, drawn entirely in Blood using the `ui` package (FFI window backend), while
the emulator core stays deterministic and headless.

The window is a shell around the same `Machine` the CLI and agents use:

- it shows the real emulated 240 x 240 ST7789 screen;
- it takes real key, button, encoder and MASTER-pot input and feeds the same
  key-matrix / GPIO / ADC models the firmware scans;
- it lights the key/button LEDs from the emulated column multiplexing;
- it plays the emulated stereo audio and later accepts MIDI;
- debug panels (registers, disassembly, memory, trace, breakpoints, snapshots,
  screen capture, run control) are overlays that can be hidden, so the default
  view is the instrument.

## Looking like an FM-1 without infringing

The aim is a **clean-room illustration of the instrument's functional layout**,
not a copy of M-VAVE's artwork, packaging, photographs or firmware UI.

### What we reproduce (functional facts)

These are physical/functional facts about the hardware, documented in
`hardware.md`, the community wiki and board photos:

- the 240 x 240 screen and its bezel;
- **27 note keys** (F3 to G5), arranged as the 11 upper-row keys and 16 lower-row
  keys on the real unit;
- **14 buttons**, with their LED under each;
- **7 relative encoders** (E0..E6), no push switches;
- **MASTER** pot (10-bit ADC channel 4);
- the speaker grille / side jacks, USB-C, 3.5 mm MIDI and headphone jacks,
  power switch and power LED;
- the glow and dimming of LEDs from column multiplexing (brightness is a real
  emulated quantity, not a fake animation).

Positions and proportions are matched to the real front panel as closely as
photos and owner measurements allow, so muscle memory and the firmware's
button/knob discoveries transfer.

### What we do not copy (protected expression)

- No M-VAVE or FM-1 **logo**, wordmark, brand badge, packaging art, product
  photographs, manual text or stock-firmware graphics/fonts/UI assets.
- No traced bitmap of a real unit photo. The panel is drawn from scratch as
  vector/geometry code in Blood (flat-shaded plastic, keycaps, bezel, screen
  glass, knobs with own markings), using our own palette and iconography.
- "FM-1" appears at most as a plain text compatibility label (nominative use)
  in window chrome / about; no stylised logo treatment. Default title is
  generic, e.g. `FM-1 Emulator`, and a build can omit even that.
- No photos from the wiki are committed (they are CC BY-SA and show the
  product); the wiki is read for facts only, as the project rules already say.
- The repo is MIT-licensed (`LICENSE`, `THIRD_PARTY_NOTICES.md`, chosen
  2027-01-01). The window member's artwork must be our own work.

**Optional private skins:** if a user wants a photo-real panel, they can point
the window at their own local image/skin file (not committed, not shipped).
This is a user-supplied theme, not part of our distribution.

**Chosen direction (2027-01-01): close illustration.** The panel art is a
faithful, original vector redraw of the real front panel: same layout,
proportions, controls, printed functional labels, top-edge ports, screen
bezel, key/button LEDs and power switch, with our own palette, shading and
sample UI, no brand marks. The design, coordinates and assets are in
[ui-design.md](ui-design.md) and [`ui/`](ui/): `layout.json` is the
machine-readable source for hit regions and screen mapping, `panel.svg` /
`panel_active.svg` and their 2x PNGs are the visual reference.

## The panel (what the default view shows)

Window resizable with an integer scale (default e.g. 3x = 720 px screen) so
the LCD stays crisp; layout adapts to keep aspect ratio and letterboxes before
scaling.

```text
+--------------------------------------------------------------+
|  [FM-1 Emulator]                                   _ [] X   |
+--------------------------------------------------------------+
|                                                              |
|                     +------------------+                     |
|                     |  240x240 screen  |  (drawn from real   |
|                     |  (emulated LCD)  |   ST7789 output)    |
|                     +------------------+                     |
|   [button row / side buttons around the screen, 14 total]    |
|   (o) (o) (o) (o) (o) (o) (o)     [ MASTER big knob ]        |
|   E0  E1  E2  E3  E4  E5  E6                                 |
|                                                              |
|   [ upper key row: 11 keys  ][ LED glow under each ]         |
|   [ lower key row: 16 keys  ][ LED glow under each ]         |
|   [ USB-C ][ MIDI ][ phones ]          (power switch) (LED) |
+--------------------------------------------------------------+
```

Exact placement is taken from the front-panel photos and owner reports in the
wiki (11 upper keys over 16 lower keys, 14 buttons with LEDs, 7 encoders in a
row, MASTER pot with pointer, screen above). Drawing is resolution-independent;
a 1x layout test renders at 240 x 240 LCD size for pixel checks and a 2x/3x
layout for the real window.

Power switch, power LED, USB-C and the two 3.5 mm jacks (MIDI, phones) sit
on the **top edge**; the diagram above is schematic. Exact coordinates, hit
regions and SVG ids are in [`ui/layout.json`](ui/layout.json) and
[ui-design.md](ui-design.md).

Visual states:

- **Keys/buttons:** idle, hover, pressed (darker key travel), LED glow with
  intensity = emulated column duty. All 41 tactile controls are clickable;
  encoders drag circularly/vertically to emit relative steps; MASTER is a
  rotary drag producing the 10-bit ADC value.
- **Screen:** nearest-neighbour upscale of the emulated RGB565 framebuffer
  (with optional smoothing toggle later). Backlight state gates brightness.
  Nothing is drawn on the LCD by the UI itself.
- **Power:** power switch reflects emulator power state; power LED shows on,
  off, low-battery optional.
- **No simulated hardware in the art:** the strip is flat vector; we do not
  imitate PCB texture or use real photos.

### Input mapping

- **Mouse/touch:** click/drag on drawn keys/buttons (multi-touch where the
  backend supports it: chords like OCT− + OCT+ matter), drag encoders for
  quadrature steps, drag MASTER for ADC. Hover highlights only when the
  pointer is over a control.
- **Computer keyboard:** a default musical/control mapping (e.g. `Z S X D C...`
  and number/letter keys for the 27 notes, arrows for encoders, `F1..F12`
  for buttons) plus an editable keymap file. The mapping is UI-level: it feeds
  the same matrix switch states, so firmware key-scanning is what decides
  meanings.
- **Joystick/MIDI:** later, MIDI input (UART1 or USB device) drives the chip's
  MIDI model, not the UI key matrix.

## Architecture and workspace membership

Cores stay pure; only the window member has FFI/clock caps.

```text
window (new member)        caps: [FFI, Clock, Scheduler] + ui package
   ├── panel art/drawing (Blood, ui package)
   ├── input mapping (mouse/keyboard -> matrix/ADC/encoder events)
   ├── live run loop (clocked stepping, pause/step/reset, speed control)
   └── debug overlays (uses debug + session/run API)
        |
        v
emulator core / session layer (shared with fm1 CLI)
        |
   chip -> board -> cpu -> isa        (pure, caps: [])
```

- **Member name:** `window` (avoid `ui` to not collide with the `ui` package).
  Dependencies: `ui` (FFI window), `debug`, `board`, `chip`, `cpu`, `isa`,
  `package`, plus a reusable orchestration/session package extracted from
  `emulator` if needed. `ui` is added with `blood pkg add ui`; `flake.nix`
  gets the generated `package.lock`/`pkgCacheHash` and builds the window
  program alongside `fm1`.
- **Shared session layer:** live play already has a defined lock behaviour
  (`agent-api.md`: live play needs one long process holding the session lock;
  other commands are told so). The window is that long process: it loads a
  session, steps the machine under the lock, and saves/checkpoints
  atomically. CLI commands and the window never mutate the same session at
  once. To avoid depending on the `emulator` program package, the run loop,
  session files and snapshot code move into a library member (`machine` or
  `session`) used by both `emulator` and `window`; `debug` stays pure
  transformations.
- **No wall clock in the core:** UI wall time only decides how many cycles to
  run per frame (`compat` 240 MHz: cycles = instructions; `device` profile
  later) and when to redraw. Events (key down/up, encoder steps, ADC values)
  are fed to the machine stamped with the current cycle, so replaying the same
  event log reproduces the same state hash. The window periodically writes
  the session (and on pause/exit), keeping determinism.
- **`ui` package scope:** windows, canvas/image drawing, input events, frame
  scheduling, file dialogs for loading firmware. Audio output and MIDI
  devices are not in the current `ui` package; the window member will bind
  system audio (CoreAudio on macOS, ALSA/Pulse later) and MIDI later, behind
  small interfaces so headless builds and tests do not need them.
- **`ui` on macOS** is the primary target here (this Mac); other desktop
  targets follow the package's support.

## Performance and audio

Current interpreter speed is ~51 M steps/s (~0.21x real time at 240 MHz) and
step 2 speed is not final. The window therefore:

- drains the event queue and steps a budget per frame (e.g. 1/60 s worth of
  cycles) without blocking input;
- shows a speed/real-time indicator (e.g. 0.21x) and lets the user run slower
  than real time without audio, or switch to "run as fast as possible";
- only enables real-time audio when stepping can keep up (or after the speed
  work in step 8), reporting dropouts as the emulator counts them;
- keeps the LCD framebuffer dirty tracking so redraw cost is proportional to
  what changed; `ui` drawing stays on the main thread, stepping can move to a
  worker or be time-sliced on the main loop with a frame deadline.

## Debug overlays (the reason this emulator exists)

Toggle with a key or menu; default hidden so it looks like the instrument.

- **Status bar:** firmware name, profile, cycle/ms, real-time ratio, running/
  paused/halted, unknown-access count warning.
- **Panels (dockable/collapsible):** registers/flags/PC, disassembly around PC
  with breakpoints, memory hex viewer, unknown-access and exception log,
  trace/event log.
- **Run control:** run/pause, step instruction, step over `if`/`rep`/pair,
  reset, load package/raw/ELF, snapshot save/restore, rewind scrubber (step 5),
  screen capture PNG.
- All overlays call the same session/debug API as the CLI/MCP; the window is
  just another client, so any feature an agent has, a human sees.

## Milestones

These fit around the main build order; the window itself is step 8 (may start
after step 4 for live play).

| Milestone | Content | Check |
| --- | --- | --- |
| **U0. Design mockup** (now, doc/art only) | Panel geometry spec from hardware facts/photos, palette, original vector layout; legal check against the no-copy list ([ui-design.md](ui-design.md), [`ui/`](ui/)) | Steve approves the design |
| **U1. Window shell** (after shared run/session layer exists) | `window` member, `ui` dependency, shows emulated LCD from a loaded `.fwsc`, runs/pauses, speed line | Felucca home screen visible in the window; state hash equals `fm1 run` at the same cycle |
| **U2. Panel skin + input** | Drawn 27 keys / 14 buttons / 7 encoders / MASTER / LEDs / power; mouse + keyboard mapping feeds matrix/ADC/encoder model | Felucca: clicking keys plays notes (once audio model exists), OCT/chord works; LED states match board model |
| **U3. Audio + MIDI + real-time pacing** | CoreAudio output, dropout counter, MIDI in later; real-time pacing | Felucca plays a pressed key with no dropouts at full speed; events are cycle-stamped and deterministic |
| **U4. Debug overlays** | Registers/disassembly/memory/trace/exception panels, run control, snapshots, rewind, screen PNG | An agent-planted crash is found in the window using only overlays; keyboard shortcut reference in README |
| **U5. Polish** | HiDPI scaling, resizable integer scale, optional user skin file, settings persistence | Visual snapshot tests at 1x/2x; no commit includes brand assets or wiki photos |

## Testing and acceptance

- **Headless UI model tests:** input mapping (screen point/control id ->
  matrix column/row or encoder or ADC value), layout hit-testing at 1x/2x/3x,
  LED brightness mapping, keyboard keymap parsing.
- **Golden screenshots** of our own drawn panel at fixed scales (committed as
  generated small PNGs only if they contain no third-party art).
- **Live smoke test on the Mac:** open window with Felucca, step 8 seconds of
  compat time, compare final state hash with `fm1 run --ms 8000` (same inputs).
- **Audio check:** once audio exists, compare rendered PCM hash/features with
  the headless audio output; dropouts counted, not hidden.
- **Determinism:** same event log and cycle limit -> same hash; wall clock and
  UI timing never enter the hash.

## Open questions for Steve

1. ~~How close should the illustration be?~~ **Resolved 2027-01-01: close
   illustration.** Faithful to the real FM-1 layout, proportions and controls
   (own original vector art, no logos or copied graphics). See
   [ui-design.md](ui-design.md) and the assets in [`ui/`](ui/).
2. `window` member name okay?
3. Is audio real-time output required at step 8, or can the first window be
   visual + input with a slower-than-real-time indicator until speed work
   lands?
