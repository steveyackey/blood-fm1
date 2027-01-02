# As much Blood as possible: what is left, and in what order

Steve wants as much of this project as possible in Blood rather than C, assembly or Python. This page says where it
falls short and the order to fix it. Steps 1-4 are built; the notes below keep the original plan and record what was
built for each step. Checked on 2027-01-02 at `133352e`, with Blood 0.0.30 and `pi32v2-llvm` 23.1.8-6, on x86-64
Linux. Trial firmware ran in our emulator, not on a real FM-1.

## Where it stands

The emulator itself is all Blood. The gaps are in the firmware build and the tools.

| Gap | Where | Verdict |
| --- | --- | --- |
| Blood's 64-bit output is relabelled as 32-bit | `rewrite_ir` in `emulator/fw.blood` | **Fixed (step 1).** Builds from wasm32 IR and pads layouts explicitly. |
| Blood's runtime is left out | `fw.blood` skips the `std`, `glue` and `rt` shards; `mmio.c` stubs the hooks | **Done (step 2).** Runtime linked; traps named from the mailbox. |
| Register access in C | `firmware/platform/mmio.c` | **Done (step 3).** Generated volatile IR replaces the C file. |
| Two generated tables have no generator | `cpu/fields.blood`, `cpu/forminfo.blood` (3,189 lines) | Can drift from `isa`. Step 4 |
| Python generators | `tools/*.py` (1,826 lines) | Port later. Step 5 |
| Python for art and A/B scoring | `docs/emulator/ui/make_assets.py`, `docs/emulator/ab-test/*.py` (1,728 lines) | Port last, or leave |
| Start-up assembly and linker script | `crt0.S` (31 lines), `fm1.ld` (23 lines) | Keep. The stack must exist before Blood can run |

Steps 1 and 2 come first because real firmware needs both. They share most of their work, so build them together.

## Step 1: start from Blood's 32-bit output

### The bug today

`fm1 fw build` takes IR made for the host and replaces its target and data layout. Blood has already written 64-bit
field offsets into that IR, so Blood and LLVM disagree about where fields are. This program should write 1110
(`0x456`) to `0x01C50004`. It builds without a warning and leaves 0 there:

```blood
namespace firmware.demos.slice

const TABLE: [u32; 4] = [11u32, 22u32, 33u32, 44u32]

struct View { items: [u32], tag: u32 }

@overflow(wrap)
fn sum(v: View) -> u32 {
    let t: u32 = v.tag
    for x in v.items { t = t + x }
    t
}

@export("fw_entry")
@overflow(wrap)
pub fn entry() -> u8 {
    provide { firmware.mmio.Mmio } {
        let n: u32 = firmware.mmio.peek32(0x01C50000u32)
        let v = View { items: TABLE[0..4], tag: 1000u32 + n }
        firmware.mmio.poke32(0x01C50004u32, sum(v))
        while true { firmware.mmio.barrier() }
    }
    0u8
}
```

The four demos avoid this only because they use plain integers. Until this is fixed, do not trust firmware that
uses slices, strings or structs containing them.

### The fix

Build the IR with `blood build <ENTRY> --target wasm32 --emit ir`, then rewrite it for pi32v2:

1. Replace the triple, and set every `"target-cpu"` to `ac791n`, whatever it was. Today only `apple-m1` is replaced;
   Linux IR says `x86-64-v3` and keeps it. Drop any `"target-features"`.
2. Remove `thread_local`, and turn `llvm.threadlocal.address` calls into the plain address, as now.
3. **Add explicit padding to struct types.** WebAssembly aligns `i64` and `double` to 8 bytes, pi32v2 to 4. Blood
   places the length of a slice, `{ ptr, i64 }`, at offset 8, but pi32v2 LLVM places it at 4. Changing only the
   data layout line does not help, because `pi32v2-clang` overwrites it with its own.

For point 3, write a general pass in Blood that rewrites each affected type with its padding, such as
`{ ptr, i32, i64 }`, and shifts the field numbers in `insertvalue`, `extractvalue`, `getelementptr` and constants.
Cover trailing padding too, since it changes the size of array elements. Other affected types seen in the output are
`{ ptr, i64, i64 }` and `{ i8, i64 }`. The pass must stop the build on a shape it does not understand.

If upstream Blood gains a pi32v2 target, or a 32-bit target with 4-byte `i64`, use it and delete this pass.

**Tried:** a throwaway script did points 1 and 2, and padded only `{ ptr, i64 }`. `slice` then wrote `0x456`. All
four demos built and ran with no exceptions or unknown accesses. `screen_bars` gave the same screen hash as today's
build, and `audio_tone` played with 0 dropouts.

### Check

- `slice` above writes `0x456`.
- A layout test covers a slice, `str`, `Option<u64>`, an `i64` after a smaller field, `f64`, and an array of structs.
  Each field is written in one function and read in another that is not inlined, at `--opt 0` and `--opt 2`.
- The four demos still give the results in `firmware/demos/README.md`. Update any count that changes only with speed.
- The same source gives the same `fw.bin` on the Mac and on Linux.

**Done:** `fm1 fw build` emits wasm32 IR, rewrites the triple/CPU/attrs and TLS calls, and pads struct types in
`emulator/fw.blood` (unknown shapes fail the build). `firmware/testprogs/layout.entry` is the layout test at
`--opt 0` and `--opt 2`; the demos and test programs build from the rewritten IR.

## Step 2: use Blood's own runtime

The WebAssembly output includes `rt.ll`, a runtime that needs no operating system or C library. It has the
allocator, `memcpy` and friends, and the overflow traps. Compile **all** the shards except `entry.ll`, and let the
linker drop what is unused.

It needs these from us:

| Name in the IR | Supply |
| --- | --- |
| `llvm.wasm.memory.size` | The end of the heap's RAM in 64 KiB pages: `0x1C7` in the trial |
| `llvm.wasm.memory.grow` | Always `-1`, because RAM is fixed |
| `__heap_base` | `__heap_start` from `fm1.ld` |

Then delete the no-op hooks and TLS storage from `mmio.c`. The runtime defines the real ones, so keeping both fails
to link.

**Tried:** with step 1's script, a firmware that pushes 1,000 values to a `Vec`, sums them and formats
`"n=${n + 12345u32}"` gave the right sum (`0x16DD84`) and text. A deliberate `u32` overflow then stopped it before
its next write. The code was about 17 KB. Today's build cannot link that program.

Watch for:

- **Slow register access.** WebAssembly output wraps every extern call in `__blood_wasm_host_enter` and `_leave`.
  `led_blink` did 106 key scans in 20 ms instead of 420. Removing those calls around the register functions brought
  it back to 420. Do that only for our own register functions.
- **Interrupts.** The same guard makes an exported function trap if it is entered while another is running. Blood
  interrupt handlers will hit this. Decide how they enter Blood before writing one.
- **Fixed RAM addresses.** The demos use `0x01C48000` and `0x01C50000` directly, and both are inside the heap's
  range. Reserve a region for DMA buffers in `fm1.ld` and move them there.
- **Trap reports.** A trap ends in an illegal instruction, after storing its kind, function id and expression id in
  `__blood_last_trap`. Have `fm1` read that and report "integer overflow" with its source position.
- **Out of memory.** Not tried. Running out must trap cleanly, not write into the stacks.

### Check

- The `Vec` and string firmware gives the right results, and freed memory is reused over a long loop.
- Overflow, out-of-bounds and out-of-memory firmware each stop with the right trap named in `fm1 run --json`.
- `led_blink` is at least as fast as today.
- `firmware/README.md` no longer tells people to avoid `std`, constants and checked arithmetic.

**Done:** `emulator/fw.blood` compiles Blood's `rt.ll` and reachable `std`/`glue` shards, supplies
`fw_memory_size`/`fw_memory_grow`/`__heap_base`, and drops the old hooks. `firmware/testprogs/runtime_vec`,
`overflow`, `bounds` and `oom` cover `Vec`/string reuse and the traps. The emulator reads Blood's trap mailbox
(`__blood_last_trap` at `0x01C6FFF0`, `{kind, expr_id, fn_id/ptr, len}`) on the illegal-instruction exception and stops
immediately with `stopped: "fault"` (exit 1) instead of continuing to the step limit. `fm1 run --json` and session
`run`/`step` add optional `trap_kind`, `trap_name`, `trap_expr_id` and `trap_fn_id` fields using rt.ll's 21 kind names:
overflow reports `integer_overflow`, bounds reports `bounds_check`, and heap exhaustion reports
`arena_out_of_memory`. A zero or invalid mailbox is ignored, so ordinary illegal instructions keep the old behavior.
`fm1 explain` reports `cause: "blood_trap"` with the mailbox evidence. `fm1 check` also stops early on a valid trap
mailbox and reports `stopped: "fault"` with the trap name/expr/fn fields in the package reason. Remaining limits:
`trap_expr_id`/`trap_fn_id` are raw Blood ids/pointers (no source file/line or function-name mapping yet).

## Step 3: remove the C file

After step 2, `mmio.c` holds only register reads, writes and the barrier. Blood 0.0.30 has volatile intrinsics, but
app code cannot use them. `std.ffi.Ptr.read` and `MutPtr.write` are available but not documented as volatile, so the
compiler may drop or reorder them. Do not use them for registers.

Instead, have `fw.blood` write these few functions as LLVM IR, for example:

```llvm
define i32 @fw_read32(i32 %a) {
  %p = inttoptr i32 %a to ptr
  %v = load volatile i32, ptr %p, align 4
  ret i32 %v
}
```

Put the two memory functions from step 2 in the same file. **Tried:** the demos ran correctly with this file in
place of `mmio.c`.

This is still not Blood source. The proper fix is a public volatile read and write in Blood's `std`. Blood does not
take outside pull requests, so that needs an issue upstream, which is Steve's call to file.

*Check:* no `.c` file is left in `firmware/`. At `--opt 2`, a loop polling a register still reads it every time, and
two writes to one register both happen.

**Done:** `firmware/platform/mmio.c` is gone. `emulator/fw.blood` generates `fw_read8/16/32`, `fw_write8/16/32` and
`fw_barrier` as volatile LLVM IR in `platform_ir()` alongside the memory hooks; `firmware/testprogs/volatile.entry`
covers the polling and two-write checks at `--opt 2`.

## Step 4: a generator for the CPU tables

`cpu/fields.blood` and `cpu/forminfo.blood` say they come from `isa/generated_table.blood`. Nothing in the repo
makes them. If the script still exists on the Mac, use it as the reference.

1. First add a test that compares them with `isa` for every form: field presence, raw value, kind and scaled value
   against `isa.field_*_named`. This catches drift straight away.
2. Then write the generator in Blood, as its own workspace member so that `cpu` and `isa` keep `caps: []`. Give it a
   `--check` mode that fails if the files on disk differ.
3. Name the generator in the header of both files, with "Do not edit".

*Check:* it reproduces both files byte for byte, or the differences are explained and the replay and speed results
do not change. `--check` fails after a one-number edit.

**Done:** the `gen` workspace member generates both files from
`isa/generated_table.blood` (parse + pure derive + deterministic emit) with
`blood run gen.main -- --check` / `--write`; `cpu/tables_tests.blood` is the
drift test. Bodies are byte-for-byte identical to the checked-in tables; only
the headers now name `gen` and say Do not edit. Known caveat preserved
byte-for-byte: static `fast_value_desc` checks `kind <= isa.KIND_PAIR` before
`KIND_GPR_HI`, so `fast_field_value` returns raw for GPR_HI while
`isa.field_at`/`fast_reg_*` return raw+8; decide separately whether to change
that contract.

## Step 5: port the Python, later

None of it runs inside the emulator, so it blocks nothing. Port a script when it next needs a real change, into the
member from step 4. Each port must reproduce the current output exactly before the Python is deleted.

1. `gen_catalogue.py` (110 lines): smallest.
2. `gen_isa_table.py` (1,037 lines): Blood has a `toml` package.
3. `gen_replay_fixture.py` (679 lines).
4. The A/B scripts and `make_assets.py`. If the A/B test is finished by then, leave its scripts as a record.
