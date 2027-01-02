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
| `firmware/platform/crt0_ram.S` | asm | RAM-app start-up: own stacks, run-ram USB/clock handoff and `.bss` clear |
| `firmware/platform/fm1_ram.ld` | linker script | RAM app at `0x01C30000` inside the m-bootloader app slot |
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

# RAM app (m-bootloader SPEC 11.8; flash untouched):
fm1 fw build lofi.main_ram.entry --ram-app --out build/lofi/ram
# -> build/lofi/ram/fw.ram.elf and build/lofi/ram/fw.ram.bin (flat APP1 image)
fm1 run build/lofi/ram/fw.ram.bin --raw --entry 0x01C30000 --steps 1000000 --json
# on a real unit, with Steve present: m-flasher run-ram build/lofi/ram/fw.ram.bin --addr 0x01C30000
```

Or from source without installing:

```sh
blood run emulator.main -- fw build firmware.blink.entry
```

Options: `--out DIR` (default `build/fw`), `--toolchain DIR`, `--blood BIN`,
`--opt 0|1|2|3|s|z` (default `2`), `--fwsc`, `--ram-app`, `--quiet`. Run from
the workspace root (platform files and `blood build` are relative to it). The
build writes IR and objects to `DIR/ir` and `DIR/obj` for inspection.
`--ram-app` and `--fwsc` cannot be combined.

### RAM app build (`--ram-app`)

`fm1 fw build <ENTRY> --ram-app` links with `fm1_ram.ld`/`crt0_ram.S` for the
m-bootloader RAM app contract (SPEC 11.8): flat image loaded at `0x01C30000`,
entry at its first byte, at most `0x4FD80` bytes including the 8-byte trailer,
and at least 16 bytes. The build appends the trailer itself:

| Offset | Size | Value |
|---:|---:|---|
| 0 | 4 | ASCII `APP1` |
| 4 | 2 | CRC16/XMODEM of every byte before the trailer, little endian |
| 6 | 1 | board: `1` (FM-1; `0` any, `2` SMK-37 are defined by SPEC, this build targets FM-1) |
| 7 | 1 | format: `1` |

Outputs are `DIR/fw.ram.elf` (for `pi32v2-nm`/inspection) and `DIR/fw.ram.bin`
(run with `fm1 run DIR/fw.ram.bin --raw --entry 0x01C30000`, or on hardware
with M-Flasher `run-ram DIR/fw.ram.bin --addr 0x01C30000`). The flash build
still writes `DIR/fw.elf`, `DIR/fw.bin` and optional `DIR/fw.fwsc` exactly as
before.

RAM layout (`fm1_ram.ld`; image slot is `0x01C30000..0x01C7FD80`):

| Range | Use |
| --- | --- |
| `0x01C30000` | `.entry` start-up stub; ELF entry and first image byte |
| `0x01C00000..0x01C3D200` | stack grows down from `0x01C3D200` (uses the low gap below the slot; SPEC 11.8 allows that because the app never returns; lofi never returns and resets only via chip reset) |
| `0x01C3D200..0x01C50000` | `.text` code plus `.rodata.ram_mid` 4 KiB tables |
| `0x01C50000..0x01C5C100` | fixed DMA/scratch/audio/screen/MIDI/USB window (reserved; file bytes there are zero fill) |
| `0x01C5C100..0x01C7C100` | `.rodata.ram_big` large tables (grain sample table) |
| `0x01C7C100..0x01C7FD40` | small `.rodata`, `.bss`; no heap (`__heap_base/__heap_end = 0x01C50000`, any allocation fails cleanly) |
| `0x01C7FD40..0x01C7FD70` | RAM-build retained safe state (48 bytes, same `SAFE` record format as `fw.safe`) |
| `0x01C7FD70..0x01C7FD80` | RAM-build Blood trap mailbox (`.blood_trap`) |
| `0x01C7FD80` | m-bootloader retained area (untouched) |

`fw.blood` marks constant tables of at least 1 KiB (mid) and 16 KiB (big) into
those sections for RAM builds only, so the image avoids the fixed window and
still leaves room for the ~249 KiB peak stack (`entry` ~91 KiB + `Core.new`
~158 KiB). The start-up stub sets its own stacks, clears `.bss`, and on the
M-Flasher `run-ram` entry route (`r0 >= 0x01000000`) takes USB down and applies
the SPEC 10.4 `hal_clock_b` sequence (ROM 48 MHz -> CPU 96 MHz, LSB 48 MHz);
normal bootloader/MIDI-mode entry (`r0` = LSB MHz) skips that.

`lofi.main_ram.entry` (`lofi/main_ram.blood`) is the RAM-app variant of lofi:
it reuses `lofi.core`, `lofi.ui` (with `lofi.ram_ui` SAVE overlay), `fw.screen`,
`fw.panel`, `fw.audio`, `fw.midi`, `fw.usb` and `fw.safe` watchdog/safe-screen
logic, but never imports or calls `fw.store`/`fw.flash`. User preset slots stay
empty (`preset_count == 8`, built-ins only), SAVE is intercepted with status
`0xE0` and shows `SAVE: UNAVAILABLE`, and all flash operations remain zero.
Safe state in this build lives at `0x01C7FD40` and its trap mailbox at
`0x01C7FD70`; the pure `fw.safe` boot/crash logic and P33 watchdog/download
hooks are reused. Run `sh lofi/emulator_ram_check.sh` (with `FM1` set) to verify
the RAM image trailer/size, ELF budgets, screen/audio/keys/knobs, SAVE
unavailable, MIDI/USB, safe mode and zero flash writes (`state.bin` flash ops
and untouched all-FF flash).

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
and function names is not implemented yet. `fm1 check` stops on the trap mailbox
and reports the Blood trap kind/id fields; a trapping package fails the check's
exception/fault gate with the trap fields preserved (no source-line mapping).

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
  `package.wrap_app`); `--ram-app` writes `fw.ram.elf`/`fw.ram.bin` with the
  SPEC 11.8 `APP1` trailer instead.
- Packages have no type-101 resource region or type-102 extra region yet;
  self-contained app images work.
