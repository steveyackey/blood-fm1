# firmware: Blood-built FM-1 firmware

What we plan to build with it is in [docs/firmware](../docs/firmware/README.md).

Firmware here is written in **Blood** and built for the FM-1's pi32v2 CPU by
`fm1 fw build`, which is itself Blood code (`emulator/fw.blood`). Blood cannot
target pi32v2 directly yet, so the build uses Blood's LLVM IR output:

```text
firmware/*.blood  --(blood build --emit ir)-->  LLVM IR shards
    --(target rewrite in Blood)-->  pi32v2 LLVM IR
    --(pi32v2-clang -mcpu=ac791n)-->  pi32v2 objects + firmware/platform/mmio.c
    --(pi32v2-clang + crt0.S + fm1.ld)-->  fw.elf / fw.bin
```

Everything except the unavoidable target pieces is Blood:

| Piece | Language | Why |
| --- | --- | --- |
| Firmware programs (`*.blood`, `mmio.blood`) | Blood | the firmware logic |
| Build driver (`emulator/fw.blood`) | Blood | runs Blood, rewrites IR, runs clang/objcopy, links |
| `firmware/platform/crt0.S` | asm | must set stacks/copy data before any Blood code runs |
| `firmware/platform/fm1.ld` | linker script | links at `0x02000120`, RAM data/stacks |
| `firmware/platform/mmio.c` | C (tiny shim) | volatile MMIO access and Blood's bare-metal runtime hooks |
| pi32v2 clang/ld | upstream toolchain | pinned in `flake.nix` as `pi32v2-llvm` (23.1.8-6) |

## Building and running

Inside `nix develop` (the devshell puts `pi32v2-llvm` on the path and sets
`FM1_PI32V2_LLVM`):

```sh
fm1 fw build firmware.blink.entry             # -> build/fw/fw.elf, build/fw/fw.bin
fm1 fw build firmware.blink.entry --fwsc      # also -> build/fw/fw.fwsc (installable package)
fm1 run build/fw/fw.bin --raw --entry 0x02000120 --steps 100000 --json
fm1 run build/fw/fw.fwsc --steps 100000 --json
nix build .#firmware-blink                    # hermetic Nix package of the above
```

Or from source without installing:

```sh
blood run emulator.main -- fw build firmware.blink.entry
```

Options: `--out DIR` (default `build/fw`), `--toolchain DIR`, `--blood BIN`,
`--opt 0|1|2|3|s|z`, `--quiet`. Run from the workspace root (platform files and
`blood build` are relative to it). The build writes IR and objects to
`DIR/ir` and `DIR/obj` for inspection.

## Writing a program

A firmware module exports a standard entry symbol `fw_entry` with `@export`
and takes no arguments (`crt0.S` calls it after setting up `.data`, `.bss` and
the stacks). Hardware access goes through `firmware.mmio` (`peek8/16/32`,
`poke8/16/32`, `barrier`), which needs the `Mmio` extern service provided by
the function:

```blood
namespace firmware.blink

@overflow(wrap)
pub fn next_value(v: u32) -> u32 {
    v + 1u32
}

@export("fw_entry")
pub fn entry() -> u8 {
    provide { firmware.mmio.Mmio } {
        let v: u32 = 0u32
        while true {
            v = next_value(v)
            firmware.mmio.poke32(0x01C40000u32, v)
        }
    }
    0u8
}
```

Keep programs free of hosted `std` (the build compiles only the user shards;
`std` runtime shards are skipped). Wrap arithmetic with `@overflow(wrap)` or
provide trap hooks before relying on checked operations; float/bounds/string
runtime is not linked yet. `firmware.blink.next_value` shows a small pure
helper with a host test.

`tests` run on the host as usual (`blood test firmware`); the code in an
`@export` function is also compiled in host checks, so avoid raw addresses
outside firmware-only helpers if the test runs them.

## Adding a program

1. Add `firmware/<name>.blood` with a `namespace firmware.<name>` and
   `@export("fw_entry") pub fn entry() -> u8`.
2. Add its C symbols to `firmware/package.blood`'s `ffi.symbols` only if it
   uses new extern services (the existing `fw_*` symbols cover `mmio.blood`).
3. Build with `fm1 fw build firmware.<name>.entry` and run the `.bin` with
   `--raw --entry 0x02000120`.

The same export name across modules is fine: Blood emits only the reachable
program when an entry is selected.

## Limits (current)

- **Slices, strings and structs containing them can compute wrong results with no
  build error.** See [more-blood.md](../docs/emulator/more-blood.md) for the cause and the fix.
- Hosted `std`, heap, threads and C++ are not available on the target; the
  build compiles only Blood user shards and skips the std shards.
- If a program uses a module-level constant in an exported function, Blood
  emits a C-export context wrapper using TLS; `fw.blood`'s IR rewrite replaces
  the TLS address intrinsic with a normal global and `mmio.c` supplies the
  no-op hooks and TLS storage. Keep module constants simple for now.
- Trap paths (`__blood_trap_*`) are not linked yet; use wrapping arithmetic.
- Output is `fw.elf`/`fw.bin` (and `fw.fwsc` with `--fwsc`, built by
  `package.wrap_app`). ELF loading in `fm1 run` is a later step; use
  `fw.bin --raw` or `fw.fwsc`.
- Packages have no type-101 resource region or type-102 extra region yet;
  self-contained app images work.
