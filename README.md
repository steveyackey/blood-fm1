# blood-fm1

A [Blood](https://github.com/anomalyco/blood) workspace for an M-VAVE FM-1
emulator and custom firmware, managed with
[blood-nix](https://github.com/steveyackey/blood-nix).

Both packages are placeholders for now. The plan for the emulator is in
[docs/emulator](docs/emulator/README.md).

| Package | Contents |
| --- | --- |
| `emulator/` | The FM-1 emulator (program) |
| `firmware/` | The custom firmware (library) |

```sh
nix develop               # Blood compiler, Clang, WASM tools and the agent skill
blood check && blood test # every package
blood run emulator.main
nix build                 # ./result/bin/fm1-emulator
nix run
nix flake check -L        # tests in the Nix sandbox
```

`flake.lock` pins the compiler. To update it, run `nix flake update`, then
`blood-upgrade` inside `nix develop`.
