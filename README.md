# blood-fm1

A [Blood](https://github.com/anomalyco/blood) workspace for an M-VAVE FM-1
emulator and custom firmware, managed with
[blood-nix](https://github.com/steveyackey/blood-nix).

Plans: [emulator](docs/emulator/README.md) and
[custom firmware](docs/firmware/README.md). Project license is MIT
(`LICENSE`, `THIRD_PARTY_NOTICES.md`).

| Package | Contents |
| --- | --- |
| `emulator/` | The FM-1 emulator (`fm1`), sessions, `check`, `trace`, `fw build`, MCP |
| `firmware/` | Blood firmware programs and the pi32v2 platform files (see `firmware/README.md`) |
| `isa/` | Generated pi32v2 decode table and disassembler |
| `cpu/` | pi32v2 predecode, execute, flags, exceptions and replay tests |
| `chip/` | AC791N memory map, interrupts, timers, DMA, SPI, USB, accelerators |
| `board/` | FM-1 screen, keys, encoders, LEDs, pot, audio, flash and analog keys |
| `package/` | `.fwsc` reader, flash image, USR defaults, scrambling and CRC |
| `gen/` | Generator for the CPU tables (`gen.main -- --check/--write`) |
| `window/` | Desktop FM-1 panel with LCD, controls, live CoreAudio output, debug overlays and CoreMIDI input |
| `fw/` | Firmware hardware library: clock, IRQ, ALNK audio, ST7789 screen, panel, MIDI, USB, flash store, safe boot |
| `sound/` | Host/device sound engines: pad, keys, grain, bed, chorus, tape, reverb (pure `f32`) |
| `lofi/` | Our FM-1 firmware: playable pad/keys/grain, presets, store, safe mode, MIDI/clock, chord/hold/drone, USB |
| `sound_render/`, `lofi_render/` | Host WAV renderers using the same sound/core code as the firmware |
| `studio/` | Host sound creation studio: blood-sound lofi pack for MPC Sample + FM-1 grain loops (`docs/studio.md`) |

```sh
nix develop                 # Blood, Clang, pi32v2-LLVM and the agent skill
blood check && blood test   # all workspace packages

# Emulator
blood run emulator.main -- --help
blood run emulator.main -- fetch 386dx a22
blood run emulator.main -- check 386dx --ms 8000 --json
blood run emulator.main -- check --all --shard 0/16 --json

# Desktop panel
nix develop -c blood build window.main -o /tmp/fm1-window
/tmp/fm1-window --session demo app.fwsc     # add --audio/--no-audio, --midi/--no-midi, --overlay full

# Custom firmware: build, run, render on host
nix develop -c blood build emulator.main --release -o /tmp/fm1
/tmp/fm1 fw build lofi.main.entry --out build/lofi/fw --fwsc
blood run lofi_render.main -- --out build/lofi/ --engine pad

# Cross-emulator firmware check (our emulator + Rust fm1-live)
nix develop -c env FM1=/tmp/fm1 FM1_REF=/path/to/fm1-live sh lofi/cross_emu_check.sh

# Sound creation studio (blood-sound -> MPC WAV pack + firmware grain loops)
nix develop -c blood build studio.main -o /tmp/fm1-studio
/tmp/fm1-studio info && /tmp/fm1-studio render
/tmp/fm1-studio grain && /tmp/fm1-studio grain --check

nix build                   # ./result/bin/fm1
nix build .#firmware-lofi   # lofi .fwsc/.bin (see firmware/README.md)
nix flake check -L          # tests in the Nix sandbox
```

Hardware steps (4/6 in the firmware plan) require Steve present and are never
automated; see [docs/firmware/hardware-run.md](docs/firmware/hardware-run.md).
`flake.lock` pins the compiler; update with `nix flake update` then
`blood-upgrade` inside `nix develop`.
