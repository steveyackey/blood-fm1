# pi32v2 decode table and disassembler generation

Spec for the `isa` member and its generator. Facts restated from the pinned references; no vendor
corpus or firmware bytes.

| Short | Pointer | Use |
| --- | --- | --- |
| isa | `refs/isa` @ `afcf24b4e16b646df32c6c36028f14056d91d513` | `isa/pi32v2.toml`, `docs/TABLE-FORMAT.md`, `docs/ISA.md`, `docs/GAPS.md` |
| isa-code | `refs/isa/pi32v2isa/table.py`, `codec.py` | Loader, checker, exact formatter |
| emu | `refs/emu` @ `80943d6`, `tools/gen_pi32v2.py`, `tools/build_isa.py`, `tools/gen_isa.py` | Generators |
| emu-isa | `refs/emu/crates/fm1-isa/src/lib.rs`, `generated_isa.rs`, `pi32v2.rs`, `pi32v2_table.rs`, `fpu.rs` | Tables and decoders |
| emu-core | `refs/emu/crates/fm1-core/src/lib.rs`, `pi32v2_exec.rs`, `tools/hw_replay.py` | Dispatch, blocks/pairs, replay |
| isa-hw | `refs/isa/hw/`, `hw/README.md` | Chip recordings and replay inclusion |

## 1. `isa/pi32v2.toml` format

TOML, `format = 1`, one `[[insn]]` per instruction form (one encoding + one operand layout).
Entry keys (`docs/TABLE-FORMAT.md:8-35`; loader `table.py:78-101,154-182`):
`id` (unique stable), `syntax` (JieLi objdump syntax), `encoding` (one 16-char string per 16-bit
word, words in memory order, each word MSB-first in the string, stored little-endian),
`fields` (map name -> kind string or inline table), `group`, `requires`, `decode_requires`,
`absent_on`, `objdump_releases`, `hw`, `summary`, `notes`, `status` (`guessed|documented|confirmed`),
`sources` (must exist in `docs/SOURCES.md`), `asm_no_syntax`, `asm_rejects`, `asm_wrong`,
`asm_syntax`, `body`, `block`, and zero or more `[[insn.example]]` with `bytes` (hex memory
order), `text`, `origin`.

**Encoding strings**: `0`/`1` fixed bits; `-` ignored by decoder, written `0` by assembler; a
lowercase letter binds a field bit. Bits with the same letter concatenate across words in
appearance order, MSB first (`table.py:110-125`).

**Field kinds** (`TABLE-FORMAT.md:103-127`; `table.py:32-49`): `gpr` 4 bits (`r0..r15`),
`gpr_lo` 3 (`r0..r7`), `gpr_hi` 3 (`r8..r15` = raw+8), `pair` 3 (`r(2n+1)_r(2n)`), `pair_regs` 5
(pair number 3 bits then 2 selection bits), `sr` 4 (special register number), `uimm`/`simm` any
width, `bit` 5 (`1<<raw`), `invbit` 5 (`~(1<<raw)`), `modimm` 12 (byte pattern or rotate,
`codec.py:82-88`), `enum` any width with `values` of length `2^width`, `rlist4` 4, `rmask` 16,
`srmask` any. Field options: `letters` (default field name), `scale` (default 1), `add` (default
0), `values` (enum), `invert`/`decimal` (modimm), `lead` (rmask), `zero_as` (uimm), `asm_range`
(numeric).

**Syntax**: `{x}` field, `{+x}` prints `+value` or nothing when value is 0, `{{`/`}}` literals; a
block opener prints `{` and `body` names the field giving body length in bytes; an `if (...) {`
opener puts unprinted then/else unit lengths in `block = {then = "t", else = "e"}` (both uimm).
Text follows JieLi objdump, not every spelling the assembler accepts.

**Current table stats** (computed on `afcf24b`, `table.check` = 0 errors): **1,171 forms**, all
`status = confirmed`; lengths: **969** 2-byte (1 word), **144** 4-byte (2 words), **58** 6-byte
(3 words); 3,851 fields; **6,153 examples**, all with `origin = oracle:*`; 365 parallel `.p`
twins; 59 forms with `block` or `body`; 42 `asm_no_syntax`; 42 forms carry `hw` notes (18
`resets`, 1 `nop`, 1 scoped `unpredictable`, others `as:<id>`). `isa/README.md:18` gives 1,085 of
1,171 forms also confirmed on the chip. Histogram by `group`: dsp 470, branches 167, memory 132,
arithmetic 76, multiply 58, shifts 56, fpu 50, logic 35, stack 27, moves 26, control 24, bitops 20,
constants 19, returns 4, cache 4, jumps 3.

## 2. What an example guarantees

`table.check()` (`table.py:228-377`) validates the whole table, then for every example requires:
1. `codec.decode(table, bytes)` finds **this** entry (`got[0] is i`);
2. decoded byte length `2*len(words)` equals `len(example.bytes)`;
3. `codec.format(i, fields) == example.text` **byte-for-byte** (not a syntax sketch).

A `confirmed` entry additionally needs `oracle` in `sources`, at least one oracle example, and
every field observed at **>= 2 distinct raw values** across its examples (`table.py:353-360`).
Our earlier gate question is answered: examples are exact disassembly strings. On `afcf24b` all
6,153 pass, and 3,851 fields satisfy the 2-value rule. `table.check` also rejects duplicate ids,
missing required keys, malformed encoding words, letters without/owned by two fields, field width
mismatches, invalid kind/status/source ids, invalid `block`/`body`/`hw`/release/cpu metadata, and
the **encoding overlap** of any two entries (`_overlap` compares common word prefixes); it stops
before examples if structural errors exist.

`codec.format` (`codec.py:139-150`) formats fields with `operand` (`codec.py:100-136`):
`rN`; pair `r{2n+1}_r{2n}`; pair_regs `rA,rB` no space; `sr` names in order
`reti,rete,retx,rets,sr4,psr,cnum,uspn,sspn,icfgn,icfgs,icfg,usp,ssp,sp,pc`; bit/invbit decimal
(u32 complement); `rlist4`/`rmask` highest register first, runs of 3+ as `rN-rM`, rmask optional
`lead`; `modimm` uppercase `0x` hex (or decimal, or inverted); enum text; srmask names;
uimm/simm sign-extend then `raw*scale+add`, with `zero_as` replacing raw 0. `{+x}` drops `+` when
the formatted text equals `"0"`.

## 3. How fm1-emu generates and represents its tables

fm1-emu has **two** decoders. Only the second is the authoritative pi32v2-isa table.

### 3.1 Primary corpus table (`isa/fm1.yaml` -> `generated_isa.rs`)

* `tools/build_isa.py` extracts forms from five vendor-objdump corpora: normalize operands to
  `#i/#h/R` (`normlib.py`), group all samples by `(len, normalized syntax)`, take constant bit
  mask/match over the little-endian integer of the bytes, record variable bit spans, slug a name,
  merge same `(len,mask,match)` spelling families into `alt`, keep up to 512 samples for tiebreak.
  `isa/fm1.yaml` currently has **2,916 classes** (older notes saying 1,067 are stale).
* `tools/gen_isa.py` adds solver operand slots (`work/semantics_raw.json`, with fallback slot
  borrowing from previous/twin classes) and writes `crates/fm1-isa/src/generated_isa.rs`:
  **5,696,038 bytes, 174,655 lines, 2,916 `IsaEntry` values**. Each `IsaEntry`
  (`fm1-isa/src/lib.rs:19-42`) holds `name`, `syntax`, `len`, `count`, `mask: u64`,
  `match_: u64`, `group`, `alt`, `samples`, `slots`. `SlotSpec` (`lib.rs:96-156`) encodes
  operand extraction as bit-piece lists (`(lsb,msb)`) plus kinds `Imm`, `Rel`, `Adj`, `Blk`,
  `Scaled`, `Const`, `Zero32`, `Bit`, `NBit`, `Composed`, `NComposed`.
* Decode (`fm1-isa/src/lib.rs:238-319`): first the hardcoded `fpu.rs` tables (`FPU`,
  `FLAG_BRANCH`, `FALLBACK`, 124 lines), then scan `generated_isa::ISA` in stored priority order
  (longest, mask popcount, corpus count); an entry whose `samples` contain the observed bytes wins
  sibling ties; `covers()` narrows `r_mov_i_l2` to two patterns and maps other words of that mask
  to `nop`; unknown -> `UnknownInstruction`. `decode_win_cached` memoises on the low 48 bits
  (6 bytes); `decode_bytes` builds the LE window from <=6 bytes.
* `isa/fm1.yaml` and its samples derive from vendor firmware corpora; **do not port this table
  or its samples**.

### 3.2 Authoritative pi32v2 table (`pi32v2.rs` + `pi32v2_table.rs`)

* `tools/gen_pi32v2.py` pins `REV = fe3fc279acfcb759cff76d235f9fc9415daeb54e` and the TOML
  SHA-256 `f92a6aa1...` (note: the reference checkout is **`afcf24b`**, TOML SHA-256
  `c706796b...`; the generated file cannot be reproduced from `afcf24b` without updating the pin).
  It generates `crates/fm1-isa/src/pi32v2.rs`: **832,794 bytes, 7,374 lines, 1,171 `Form`s** in
  table order plus a `pub mod id` with 1,171 constants.
* Format (`gen_pi32v2.py:23-78`; `pi32v2_table.rs:41-100`):
  `Form { base: usize, entry: IsaEntry, fields: &[Field] }`; `entry` has name `"pi:{id}"`,
  `len = 2*words`, `mask`/`match_` over the LE instruction window (`bit(i) = i ^ 15` converts
  encoding-string index to window bit, so the MSB of word 0 is bit 15 and word 1 is bits 16..31),
  group, empty alt/samples/slots. `base` indexes the standalone form (`id` without `.p`); a `.p`
  form's syntax gets `" #"` appended if absent; field names are renamed to the base form's names
  by syntax slot order. `Field { name: u8, kind: Kind, bits: &[u8] (window bit positions, MSB
  first), scale, add, zero_as, invert, values }`. `Kind` covers all 15 table kinds.
* Decode: `pi32v2_table::decode(win)` is a **first-match scan in table order** (no
  priority/tiebreak; overlap checking makes this deterministic); `form_of(entry)` recovers a
  `Form` from `&IsaEntry` by pointer offset; `Field::raw/value/text` implement
  gpr/hi/pair/bit/modimm/uimm/simm/enum/masks; tests check `add4.ppr`, modimm `0x1ff ->
  0x00ff00ff`, and every form's fields exist on its base.
* Use in emu: `fm1-core`'s `decode_any` (`lib.rs:4086`) uses the corpus table/raw decoders first;
  `pi32v2_exec::decode` (`pi32v2_exec.rs:263-272`) is a last resort when the corpus decoder has no
  class or predecode found no fast op for a 4-byte syntax-route form (`lib.rs:604-615`).
  `pi32v2_exec::run` dispatches by `form.base` to hand/semantics handlers; this module is where
  pi32v2-isa's MIT-0 models are ported. `hw_replay` and `pi32v2_cases` tests also drive it.

### 3.3 Length, pairs, blocks, dispatch in fm1-core

* **Length**: `IsaEntry.len` is 2/4/6 (1/2/3 halfwords); mask is `u64` with bits above `len`
  zero. `fetch_at` (`lib.rs:620-690`) fetches 8 bytes (`fetch32(pc)`, `fetch32(pc+4)`), forms
  `win = lo | hi<<32`; the cache is direct-mapped by PC and invalidated for RAM code by comparing
  the entry's `len` bytes. Decode never looks above 6 bytes; cache key masks to 48 bits.
* **Pairs**: pair heads are `.p` forms and syntax ending in `#`. `predecode` sets
  `pair_head = syntax.trim_end().ends_with('#')`; `Line` stores it. Execution keeps
  `pair_pending`, `pair_hold`/`pair_commit` (`lib.rs:1600-1645`): the head's register writes are
  held, the second instruction reads pre-head registers, and if both write a register the head
  wins. A pair counts as **one unit** in `if` block sizes and `rep` block length. `Fast::Swap`
  (`lib.rs:1521-1540`) runs a swappable pair second-first for speed. `if`-block heads and pairs
  use the careful path (`pred_skips`, `pair_pending`).
* **if blocks**: table syntax has `{` and `block` metadata, but the core decodes the encoding
  directly in `decode_if_block` (`lib.rs:4663-4715`): 4-byte byte1 in `e8/e9/ea/ec/ed/ee`, reg
  bits 0..3, rhs family and alternate bit, bit-test family `ea`, float flag bit 23, and sizes
  `then_units = bits(30,31)+1`, `else_units = bits(28,29)` (0 = no else). `block_end`/`block_end_in`
  (`lib.rs:3095-3145`) walks instructions counting units: a pair is one unit, a nested `if`
  counts as one unit including its then/else parts, a `rep` header includes its body bytes; nesting
  depth is capped at `IF_DEPTH = 32` (a deeper header cuts the count). `Fast::IfBlk` stores byte
  offsets `then_d`/`else_d`; `pred_skips` holds `(then_end, else_end, start_pc)` for else
  skipping; the careful path stops after pairs/blocks when an interrupt is pending.
* **rep**: route 29 (`lib.rs:3580-3620`) decodes `rep_i_r` (`03 xx`: reg bits 0..3, body bytes
  `N = 2*(bits(4..7)+1)`) and `rep_i_i` (`8x xx`: count bits 8..12 +1). `rep_start = next_pc`,
  `rep_end = next_pc + N`. One `rep` runs at most 32 times: register count `c < 32 ? c :
  (c & 31) + 1`, leaves `c - count` in the register; count 0 skips the body; interrupts wait
  until `rep_end == 0` (`irq_ready`). `block_end` skips the body by its byte length.
* **Dispatch**: `fetch_at` -> `decode_any` (`lib.rs:4086`): pre-table raw hooks (`carry_op_raw`,
  `sp_mem_raw`, `sreg_move_raw`, `pre_table_raw` for DSP/pair forms), then
  `fm1_isa::decode_win_cached(win,pc)`, then a long list of `Err(_) if ...` raw fallback patterns
  (pair ops, masks, SP words, halfword memory, clz/rev/popcnt, FPU MAC, ALU4, post-inc, bit-test
  branches, rot, ...), finally `pi32v2_exec::decode`. `predecode` (`lib.rs:592-618`) picks the
  route: `alu4`/`bittest` raw decoders, `route_of`, `fast_of` (syntax-driven) or `fast_raw`, with
  the 4-byte pi32v2 fallback. Unknown instructions halt with the raw bytes and PC.

## 4. Recommended Blood representation and pipeline

**Port only the CC0 pi32v2-isa table** (1,171 forms). Do not port fm1-emu's 2,916-class corpus
table (`generated_isa.rs`, 5.7 MB, vendor-derived samples) or its slots; implement raw/encoding
decoders and semantics from the table plus pi32v2-isa's models as needed. `isa` stays `caps: []`
and is pure data + decode/format functions.

### Representation (recommended: generated Blood source)

Generate a checked-in Blood module (e.g. `isa/generated_table.blood` plus hand-written
`isa/lib.blood`) with compact immutable data:

* `FormCount = 1171`; forms in **table order**. Per form: `len: u8` (2/4/6), `mask: u64`,
  `match: u64`, `base: u16` (for `.p`; else self), `syntax_id: u16`, `fields_start: u16`,
  `fields_len: u16`, `group: u8`, optional `hw_flag: u8`/`flags` for `asm_no_syntax`, block/body.
* Flattened field arrays: `field_name: u8`, `field_kind: u8`, `field_bits_start: u16`,
  `field_bits_len: u8`, `scale: i32`, `add: i32`, `zero_as: i32` (sentinel none), `invert: u8`,
  and a flat `u8` array of ordered window-bit positions (max 16 per field). Flattened enum
  value string table for the few `enum` fields. Flattened syntax template strings (1,171 strings,
  ~20 KB) accessed by id.
* `decode(window: u64) -> Option<FormRef>` scans forms in order doing `(window & mask) == match`
  with `len` limiting; return form index + raw field values; disassembler formats with the exact
  `codec.format` rules above; CPU semantics dispatches on a generated `FormId` enum (1,171
  constants, including `base` for `.p`), matching the table id.

Why generated source over runtime `toml`: no Python/TOML dependency, no runtime parse cost,
compiler can constant-fold/inline, and the table is ~0.8 MB of Rust equivalent — much smaller
than fm1's corpus table. Risk to check in step 1: Blood 0.0.30 compile time/memory for ~1,171
literal records and ~3,851 field records; if that is slow or aggregate literals are awkward,
**fallback**: have the same generator emit a compact binary blob (or byte/base64 string) of
parallel arrays, parse it once at startup into the same arrays (no TOML parser, no files, stays
`caps: []`; no mutable globals means construct the `Table` value and pass it/attach to the
decoder state). Do not parse TOML at runtime.

### Generator pipeline

1. Pin the source in a small manifest: repo `tidelands/pi32v2-isa`, commit
   `afcf24b4e16b646df32c6c36028f14056d91d513`, file `isa/pi32v2.toml` SHA-256
   `c706796b41e9c1060c271bfe9eeb7fbe9f3c14bcf59c4a7ec362f639933f3641` (note emu pins older
   `fe3fc279`; choose one and record both in the notes).
2. Generator is a **dev tool** (Python 3.11+, stdlib `tomllib`, e.g. `tools/isa/gen_table.py`),
   never a build or runtime dependency. It reads the local pinned checkout (or downloads the
   pinned URL), verifies commit/hash, validates the table (port the `table.py` consistency rules
   or adapt its MIT-0 code with notice), and emits the checked-in Blood module (or blob),
   generated vector file, and counts manifest. Add `--check` to fail if output is stale.
3. Tests in `blood test` (hermetic, no network): decode **every one of the 6,153 examples**,
   assert exact length and exact formatted text, field kinds/formatting cases (modimm, masks,
   signed, zero_as), overlap/unknown handling, and that every form has at least one example;
   optionally the generated `hw/` replay vectors when committed as small data files (no
   firmware). Keep the generator output diffable and commit only generated table/test data, not
   the isa checkout or firmware.

## 5. Edge cases

* **Unknown encoding**: no form matches -> explicit `UnknownInstruction{raw,pc}` error that stops
  the run with bytes and address; never map to `nop` silently. fm1-emu's special `r_mov_i_l2`
  narrowing / `45 00..48 00` nop rule is a hardware finding to encode deliberately only if the
  CC0 table lacks it; do not copy the corpus mask.
* **Prefix/escape**: none; multi-word instructions are contiguous 16-bit halfwords in memory.
  `tbb`/`tbh` read a jump table starting right after the instruction (data in the code stream),
  and `if`/`rep` bodies are following code, not part of the instruction. Parallel `.p`/`#` heads
  pair with the next decoded instruction; the second is decoded normally (pair-head bits may
  change the second's meaning only per table entries).
* **Endianness/window**: bytes LE, each halfword LE; read up to 6 bytes zero-padded at region
  ends (define behavior at XIP/RAM boundary; do not fetch from unmapped memory); mask above
  `len` must be zero; branch fields print relative offsets (`scale`/`simm`), not absolute targets;
  PC passed to disassembler only for address labels.
* **Formatting**: exact `codec.format` output, uppercase `0x` for modimm, decimal for others,
  no spaces in pair_regs, `rN-rM` only for 3+ runs, `{+x}` drops zero, literal braces, no host
  locale; `-` encoding bits ignored by decode and written 0 by encode.
* **Metadata**: table includes forms absent on some CPUs and forms only 20250324.1 objdump
  prints (6 `*.mul2...b12`); the FM-1 target is AC791N `-mcpu=r3` + `fprev1`. Decode all forms;
  keep `hw` notes (resets/nop/as) to warn or stop in execution. `asm_no_syntax` forms still
  decode/disassemble. `objdump_releases`/`absent_on`/`decode_requires` are for tooling, not
  decoder filtering.
* **Fields**: `.p` fields renamed to base names; split fields (`letters`) preserve order;
  `simm` width 1 rejected; `zero_as` shift 0 -> 32; negative `scale`; `modimm` rotation must use
  32-bit rotate (watch shift-by-0/32); `enum` values 2^width; `rmask` lead; `rlist4` symmetry.

## 6. Replayable hw recordings (`tools/hw_replay.py`)

`hw_replay.py` takes six run directories in `RUNS` (line 29): `fm1-2026-10-24`,
`fm1-2026-10-24-v2`, `fm1-2026-10-24-v3`, `fm1-2026-10-24-v4`, `fm1-2026-10-24-v5`,
`fm1-2026-11-14-bit12`. Per run it reads all `*.jsonl` sorted (`results.jsonl`, `followup-*`,
`x2b12.jsonl`, ...; lines 59-90) and filters:

1. Skip records with `id == "nop"` entirely (**not** counted as skipped): **1,114** records.
2. Skip `"block/setup"` when the table entry has `block` or `body`, the id is `tbb`/`tbh`, or
   the record contains any of `before`, `after`, `entry`, `model`: **1,377** records.
3. For format-2 records (`"sp_in" in r`), require `r["batch"]` in the merged `patterns` (`patterns.json`
   plus sorted `*.patterns.json`); otherwise skip `"no pattern"` (0 in current checkout). The
   pattern's scratch words are rebuilt with the case's `stub` at index
   `(sp_in - 4 - scratch) // 4`.
4. Format 1 (no `sp_in`): no words, `sp = rets = scratch = FMT1_SP = 0x01C38000`, `stub = 0x01C30000`.
5. If `pair_b` is present, encode the second instruction (`gen.enc` + `gen.solve` for its id,
   fields `d/b/n`) and append it to the code bytes. `--only ID,...` filters forms.

**Counts** (running this filter over `refs/isa` at `afcf24b`): raw records in the six runs
**16,260**; nop excluded **1,114**; block/setup skipped **1,377** (v3 1,060, v4 164, v5 153;
others 0); no-pattern **0**; **kept 13,769 cases over 975 distinct forms**. Kept per run:
`fm1-2026-10-24` 6,204; `-v2` 5,025; `-v3` 2,284; `-v4` 36; `-v5` 28; `bit12` 192. (The README's
"about 14,000" is this 13,769; plan-review's 16,260 is raw.) `pi32v2_cases.py` has a different
set (includes `smk37-2026-12-10-fp-pairs` and skips `ld.w.npc*`), so use `hw_replay.py`'s rules
for the emulator gate and record skip reasons by category.

Comparison (`hw_replay.py:110-152`): regs 0..15, `psr` low 4 bits, `sp`, `rets`, `exit`
(fall-through vs taken), and changed scratch memory; ignore `sp_out-64 .. sp_out` and the case
return slot `sp_in-4`; each case runs on a fresh CPU/SoC.

## 7. Licensing

* `isa/pi32v2.toml`, `docs/`, `hw/` are **CC0-1.0** (table/docs) per `REUSE.toml`: generate and
  port freely, no notice needed.
* `pi32v2isa/*.py` and `tools/` are **MIT-0** (`pi32v2-isa` code): port/adapt freely.
* fm1-emu (`tools/gen_pi32v2.py`, generated table use, `fm1-core` dispatch): **MIT**; keep its
  notice for ported code/knowledge.
* Do not port fm1-emu's `generated_isa.rs`/`isa/fm1.yaml` samples: derived from vendor firmware
  and objdump corpora; use the CC0 table instead.
