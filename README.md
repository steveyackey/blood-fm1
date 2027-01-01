# blood-fm1

A [Blood](https://github.com/anomalyco/blood) workspace for an M-VAVE FM-1
emulator and custom firmware, managed with
[blood-nix](https://github.com/steveyackey/blood-nix).

All packages are placeholders for now. The plan for the emulator is in
[docs/emulator](docs/emulator/README.md).

| Package | Contents |
| --- | --- |
| `emulator/` | The FM-1 emulator (program, the `fm1` command) |
| `firmware/` | The custom firmware (library) |
| `isa/` | Generated decode table and disassembler |
| `cpu/` | pi32v2 predecode, execute, flags and exceptions |
| `chip/` | AC791N memory map, interrupts, timers, DMA, SPI and USB |
| `board/` | FM-1 screen, keys, encoders, LEDs, pot, flash and MIDI |
| `debug/` | Pure in-memory breakpoints, trace, snapshots and rewind |
| `package/` | `.fwsc` reader, flash image, scrambling and CRC |

```sh
nix develop               # Blood compiler, Clang, WASM tools and the agent skill
blood check && blood test # every package
blood run emulator.main
blood run emulator.main -- fetch 386dx a22  # fetch + verify packages into the cache (--cache, FM1_CACHE, ~/.cache/fm1/packages)
blood run emulator.main -- run app.fwsc --steps 100 --json  # step-2 CPU run, JSON result and canonical state hash
blood run emulator.main -- run prog.bin --raw --entry 0x01C30000 --steps 10 --json
nix build                 # ./result/bin/fm1
nix run
nix flake check -L        # tests in the Nix sandbox
```

`flake.lock` pins the compiler. To update it, run `nix flake update`, then
`blood-upgrade` inside `nix develop`.
