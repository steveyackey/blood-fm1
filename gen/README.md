# `gen` package: CPU table generator

Pure table derivation plus a small host CLI that regenerates the CPU hot-path
tables from `isa/generated_table.blood`.

## Usage

Run from the repository root:

```sh
blood run gen.main -- --check   # compare disk files with generated output; never writes
blood run gen.main -- --write   # rewrite cpu/fields.blood and cpu/forminfo.blood
```

With no arguments `gen.main` writes both files. `--check` never writes; it exits
1 and prints the stale path and first differing line when either file differs.
The generator package caps are `.Env` (arguments), `.Fs` (read/write), and
`.Stdio` (messages); its tests have `test_caps: []`.

## Files

- `gen/isa.blood` — parsers for the numeric/string arrays in
  `isa/generated_table.blood` (`FORM_IDS`, `FORM_BASE`, `FORM_GROUP`,
  `FORM_FIELD_*`, `FIELD_*`, `GROUP_NAMES`).
- `gen/derive.blood` — pure derivation of the fast field tables (sorted field
  name slots, first-seen metadata descriptors, per-name code/register arrays)
  and forminfo tables (F_* constants, route, control kind, bc condition, float
  code, compare class, block info, memory kinds/descriptors, shift kind).
- `gen/emit.blood` — deterministic rendering of `cpu/fields.blood` and
  `cpu/forminfo.blood`, including the generator header and "Do not edit" notice.
- `gen/main.blood` — CLI, read/write, `--check` diagnostics.
- `gen/gen_tests.blood` — pure tests on a small synthetic ISA table covering
  parsing, derivations, classification rules, and exact emitted source lines.

## Derivation rules

The field tables index field names by ascending byte and metadata descriptors by
first appearance over all form fields. Each `FAST_F_<byte>` entry is
`(descriptor_index << 3) | local_field_index` (or 65535 when absent); each
`FAST_R_<byte>` entry stores the local index for field kinds whose value equals
raw (`GPR`, `GPR_LO`, `GPR_HI` with bit 16, `PAIR`, `PAIR_REGS`, `SR`, `ENUM`),
else 255.

The form tables reproduce the old string-prefix dispatch rules: group/prefix
route (FPU, multiply, DSP, memory/stack, control, ALU), control kinds,
`bc.*` conditions, `bf*`/`iff.*` float codes, compare classes (relation, signed,
AND, RR), block info (kind in low byte, payload in high byte), memory kinds and
bit-packed LDST/RMW/LDM descriptors, and shift kinds.

## Caveats

The generator derives table data and the fixed static function tail. The
`fast_field_value` GPR_HI branch order in that static tail is kept as shipped
(the drift test documents/checks both `fast_field_value` raw behavior and
`fast_reg_*` raw+8 behavior). The public drift test in `cpu/tables_tests.blood`
checks all derived tables against the `isa` public API for every form.
