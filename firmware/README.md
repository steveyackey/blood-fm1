# firmware: Blood-built FM-1 firmware

What we plan to build with it is in [docs/firmware](../docs/firmware/README.md).

Firmware here is written in **Blood** and built for the FM-1's pi32v2 CPU by
`fm1 fw build`, which is itself Blood code (`emulator/fw.blood`). Blood cannot
target pi32v2 directly yet, so the build starts from Blood's 32-bit WebAssembly
LLVM IR output and rewrites it:

```text
firmware/*.blood  --(blood build --target wasm32 --emit ir)-->  LLVM IR shards
    --(target/layout rewrite in Blood)-->  pi32v2 LLVM IR
    --(pi32v2-clang -mcpu=ac791n)-->  pi32v2 objects + generated platform IR
    --(pi32v2-clang + crt0.S + fm1.ld)-->  fw.elf / fw.bin
```

Everything except the unavoidable target pieces is Blood:

| Piece | Language | Why |
| --- | --- | --- |
| Firmware programs (`*.blood`, `mmio.blood`) | Blood | the firmware logic |
| Build driver (`emulator/fw.blood`) | Blood | runs Blood, rewrites IR, emits platform IR, links |
| `firmware/platform/crt0.S` | asm | must set stacks/copy data before any Blood code runs |
| `firmware/platform/fm1.ld` | linker script | links at `0x02000120`, RAM data/stacks, DMA/scratch window |
| Generated platform IR | LLVM IR written by `fw.blood` | volatile `fw_read8/16/32`, `fw_write8/16/32`, `fw_barrier`, fixed-RAM wasm-memory hooks, and `memcpy`/`memmove`/`memset` loops |
| pi32v2 clang/ld | upstream toolchain | pinned in `flake.nix` as `pi32v2-llvm` (23.1.8-6) |

There is no C file in `firmware/`. Blood 0.0.30 has no public volatile access,
so `fw.blood` generates the tiny volatile register shim as LLVM IR (Step 3 of
`docs/emulator/more-blood.md`).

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
`--opt 0|1|2|3|s|z` (default `2`), `--quiet`. Run from the workspace root
(platform files and `blood build` are relative to it). The build writes IR and
objects to `DIR/ir` and `DIR/obj` for inspection.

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

Blood's runtime (`rt.ll`) and reachable std shards are compiled and linked;
`--gc-sections` drops unused code. `Vec`, strings, `str` formatting, floats and
checked arithmetic work in firmware. Wrapping helpers need `@overflow(wrap)`;
other arithmetic traps on overflow. The heap starts at `__heap_start`
(`__bss_end`) and stops at the DMA/scratch window `0x01C50000`; its fixed RAM
size is 453 64 KiB pages (`0x1C5`). The linker script reserves
`0x01C50000..0x01C70000` for fixed DMA/scratch buffers (demos use 0x01C50000
for the screen framebuffer/audio buffers and 0x01C6F000 for status words), so
the heap never overlaps them.

`tests` run on the host as usual (`blood test firmware`); the code in an
`@export` function is also compiled in host checks, so avoid raw addresses
outside firmware-only helpers if the test runs them.

## Test programs

`firmware/testprogs/` holds regression firmware:

| Entry | Checks |
| --- | --- |
| `firmware.testprogs.layout.entry` | slice, `str`, `Option<u64>`, `u64` after `u8`, `f64` after `u16`, and `[AItem; 3]` written by one `@inline(never)` function and read by another at `--opt 0` and `--opt 2`; writes results at `0x01C61000` and magic `0x600DCAFE` at `0x01C61034` |
| `firmware.testprogs.runtime_vec.entry` | `Vec` growth/sum, `str` formatting `"n=..."`, and heap reuse over 20,000 alloc/free iterations; results at `0x01C60000..`, magic `0x600DCAFE` at `0x01C60200` |
| `firmware.testprogs.volatile.entry` | at `--opt 2`, two writes to one register both remain, a polling loop reads every time, and 8/16/32-bit accesses round-trip |
| `firmware.testprogs.overflow.entry` | deliberate `u32` overflow traps before the next write |
| `firmware.testprogs.bounds.entry` | deliberate slice out-of-bounds traps before the next write |
| `firmware.testprogs.oom.entry` | `Vec` exhaustion traps cleanly at the heap limit instead of touching stacks |

Traps write `__blood_last_trap` (`{ kind, expr_id, fn_id_or_pointer, len }`) at
the fixed reserved address `0x01C6FFF0` (`__blood_trap_mailbox`) and execute an
illegal instruction (`btbclr`). `fm1 run` (and session `run`/`step`) reads the
mailbox on the illegal-instruction exception, stops immediately with
`stopped: "fault"` and exit code 1, and adds optional `trap_kind`, `trap_name`,
`trap_expr_id` and `trap_fn_id` JSON fields using rt.ll's trap names
(`integer_overflow`, `bounds_check`, `arena_out_of_memory`, ...). A zero or
invalid mailbox is treated as an ordinary illegal-instruction exception.
`fm1 explain` reports `cause: "blood_trap"` with the mailbox fields. The
expr/fn values are raw Blood ids/pointers; mapping them to source file, line
and function names is not implemented yet. `fm1 check` has no special trap
treatment: a trapping package fails through the normal exception/fault gate.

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

- Fixed RAM, no threads, no C++ or hosted OS services. `malloc`/`free`,
  `memcpy`/`memmove`/`memset`, `strlen`, `memcmp` and float helpers come from
  the wasm runtime; `fw_memory_grow` always fails (-1), so allocation past the
  heap traps cleanly rather than growing memory.
- Exported functions keep Blood's reentry guard, so interrupts must enter
  Blood through a new path before interrupt handlers can be written. The
  guard is removed around our own `fw_*` register calls so polling loops keep
  full speed.
- Trap reports in `fm1 run` name the Blood trap kind and raw expr/fn ids from
  `__blood_last_trap`; source position and function-name lookup are not done
  yet.
- Output is `fw.elf`/`fw.bin` (and `fw.fwsc` with `--fwsc`, built by
  `package.wrap_app`).
- Packages have no type-101 resource region or type-102 extra region yet;
  self-contained app images work.
