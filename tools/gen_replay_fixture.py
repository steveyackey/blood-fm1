#!/usr/bin/env python3
"""Generate the compact hardware-replay fixture for the pi32v2 CPU test.

This is a development tool only: the emulator and `blood test` never invoke Python.
It applies the exact selection rules of fm1-emu `tools/hw_replay.py` (emu @ 80943d6)
to the CC0 hardware recordings in pi32v2-isa @ afcf24b4e16b646df32c6c36028f14056d91d513
and writes one deterministic little-endian binary:

    cpu/fixtures/hw_replay.bin

Usage:
    python3 tools/gen_replay_fixture.py [--isa DIR] [--out FILE] [--check]

DIR defaults to $PI32V2_ISA, else ~/.cache/blood-fm1/refs/isa.  The table
`isa/pi32v2.toml` is always checked against its pinned SHA-256, and when DIR is a
git checkout its HEAD must be the pinned commit.  `--check` regenerates in memory,
verifies the expected counts/size, and compares with the committed FILE.

Source licence: the pi32v2 table and hardware recordings are CC0-1.0
(Julius Vitkauskas / tidelands/pi32v2-isa).  The filter and pair-partner encoding
restate the MIT-0 `tools/hw_replay.py` / `tools/hwtest/gen.py` behaviour.

File format (version 1, all integers little-endian, offsets u32 from file start):

Header, 64 bytes:
    0..8    magic "FM1RPLY\\0"
    8..12   version u32 = 1
    12..16  reserved u32 = 0
    16..20  form_count u32          interned form ids
    20..24  run_count u32           run labels (string indices form_count..)
    24..28  string_count u32        == form_count + run_count
    28..32  batch_count u32         unique pattern batches (256 u32 words each)
    32..36  case_count u32
    36..40  string_offsets_off u32  u32[string_count + 1] offsets into the blob
    40..44  string_blob_off u32
    44..48  string_blob_len u32
    48..52  batches_off u32         batch_count * 1024 bytes (batch i = batches_off + 1024*i)
    52..56  case_offsets_off u32    u32[case_count + 1] offsets relative to cases_off
    56..60  cases_off u32
    60..64  cases_len u32

Strings: the blob holds concatenated ASCII form ids (first appearance order in
run/file/line order) followed by the six run labels.  Each string is non-empty.

Case record (variable length; `case_offsets[i..i+1]` delimit it):
    0..2    form u16                index into interned form ids
    2..3    flags u8                FLAG_* below
    3..4    run u8                  index into run labels
    4..5    code_len u8             instruction bytes including a pair partner (2..8)
    5..6    flags_io u8             low 4 bits = flags_in, high 4 bits = flags_out
    6..14   code [8]u8              code bytes, zero-padded past code_len
    if flags & FORMAT2:
        14..18  sp_in u32
        18..22  sp_out u32
        22..26  rets_in u32         raw (runner masks with 0x07fffffe)
        26..30  rets_out u32
        30..34  stub u32            code address
        34..38  scratch u32         pattern base (256 words)
        38..40  batch u16           index into the deduplicated pattern batches
        40..41  exit u8             0 fall-through, 1 taken
        fixed base = 41
    else (format 1):
        sp_in = sp_out = 0x01C38000, rets_in = rets_out = 0,
        stub = 0x01C30000, scratch = 0x01C38000, batch = 0, exit = 0;
        no scratch words and no output memory is compared.
        fixed base = 14
    fixed base .. +64:  regs_in u32[16]
    +64..+66:           changed_mask u16  (bit r set if reg r differs from regs_in)
    +66 .. +4*n:        changed values u32[n] for set bits in ascending register order
    next 1 byte:        mem_count u8       expected changed scratch words (format 2)
    next 8*mem_count:   (addr u32, value u32) pairs, sorted by addr, already filtered
                        with hw_replay's skip rule ([sp_out-64, sp_out+4), sp_in-4).

Flags:
    1 FORMAT2          record has sp_in (format 2); pattern/stack/exit/mem fields exist
    2 PAIR             code includes pair_b partner bytes
    4 COPEX_TOLERANCE  copex.ppi case with mode n&31 not 15/31 (approx compare allowed)
    8 COPEX_HISTORY    copex.ppi case with mode 15/31 (history-dependent; known gap)
    16 UNDECODED       record carried the optional "undecoded" note key

Pattern reconstruction for format 2: initial scratch memory is the batch's 256
words at `scratch + 4*k`; then word k = (sp_in - 4 - scratch) / 4 is replaced by
`stub` when 0 <= k < 256.  Code (plus 32 zero bytes after it) is placed at `stub`.
Format 1 uses zeroed memory, no scratch words.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
sys.path.insert(0, str(HERE))
from gen_isa_table import Form, field_value, load_toml  # noqa: E402

PINNED_COMMIT = "afcf24b4e16b646df32c6c36028f14056d91d513"
TABLE_SHA256 = "c706796b41e9c1060c271bfe9eeb7fbe9f3c14bcf59c4a7ec362f639933f3641"
DEFAULT_ISA = Path("~/.cache/blood-fm1/refs/isa")
DEFAULT_OUT = REPO / "cpu/fixtures/hw_replay.bin"

RUNS = [
    "fm1-2026-10-24",
    "fm1-2026-10-24-v2",
    "fm1-2026-10-24-v3",
    "fm1-2026-10-24-v4",
    "fm1-2026-10-24-v5",
    "fm1-2026-11-14-bit12",
]
FMT1_SP = 0x01C38000
FMT1_STUB = 0x01C30000
MAGIC = b"FM1RPLY\x00"
VERSION = 1
BATCH_WORDS = 256
MAX_CODE = 8

FLAG_FORMAT2 = 1
FLAG_PAIR = 2
FLAG_COPEX_TOLERANCE = 4
FLAG_COPEX_HISTORY = 8
FLAG_UNDECODED = 16

# Counts verified on afcf24b; --check enforces these.
EXPECT_RAW = 16260
EXPECT_NOP = 1114
EXPECT_BLOCK_SETUP = 1377
EXPECT_NO_PATTERN = 0
EXPECT_CASES = 13769
EXPECT_FORMS = 975
EXPECT_FMT1 = 6204
EXPECT_FMT2 = 7565
EXPECT_PAIRS = 2304
EXPECT_RUN = {
    "fm1-2026-10-24": 6204,
    "fm1-2026-10-24-v2": 5025,
    "fm1-2026-10-24-v3": 2284,
    "fm1-2026-10-24-v4": 36,
    "fm1-2026-10-24-v5": 28,
    "fm1-2026-11-14-bit12": 192,
}
EXPECT_GROUPS = {
    "dsp": 5647,
    "memory": 1794,
    "branches": 1552,
    "fpu": 856,
    "multiply": 848,
    "arithmetic": 775,
    "shifts": 758,
    "stack": 408,
    "logic": 373,
    "bitops": 286,
    "constants": 185,
    "moves": 173,
    "cache": 48,
    "control": 30,
    "jumps": 24,
    "returns": 12,
}
EXPECT_COPEX_TOL = 318
EXPECT_COPEX_HIST = 46
EXPECT_BATCHES = 121
EXPECT_MAX_BYTES = 2 * 1024 * 1024

KNOWN_KEYS = {
    "batch", "bytes", "changed", "exit", "flags_in", "hw_taken", "id", "in",
    "in_values", "mem", "mem_count", "out", "pair_b", "psr_out", "rets_in",
    "rets_out", "scratch", "sp_in", "sp_out", "stub", "text", "tgt", "values",
    "before", "after", "entry", "model", "undecoded",
}
SETUP_KEYS = ("before", "after", "entry", "model")


def patterns(d: Path) -> dict:
    out = {}
    if (d / "patterns.json").exists():
        out.update(json.loads((d / "patterns.json").read_text()))
    for extra in sorted(d.glob("*.patterns.json")):
        out.update(json.loads(extra.read_text()))
    return out


def load_table(isa: Path):
    table_path = isa / "isa/pi32v2.toml"
    raw_bytes = table_path.read_bytes()
    digest = hashlib.sha256(raw_bytes).hexdigest()
    if digest != TABLE_SHA256:
        raise SystemExit(
            "error: %s sha256 %s does not match pinned %s" % (table_path, digest, TABLE_SHA256)
        )
    if (isa / ".git").exists():
        head = subprocess.check_output(
            ["git", "-C", str(isa), "rev-parse", "HEAD"], text=True
        ).strip()
        if head != PINNED_COMMIT:
            raise SystemExit(
                "error: %s HEAD %s is not pinned commit %s" % (isa, head, PINNED_COMMIT)
            )
    else:
        print("note: %s is not a git checkout; verified the table SHA-256 only" % isa)
    raw = load_toml(raw_bytes.decode("utf-8"))
    forms = [Form(row, i) for i, row in enumerate(raw.get("insn", []))]
    by_id = {}
    for f in forms:
        if f.id in by_id:
            raise SystemExit("error: duplicate form id %r in table" % f.id)
        by_id[f.id] = f
    return forms, by_id


def solve_raw(field, width: int, want: int):
    """A raw field value that stands for `want` (restates pi32v2-isa gen.solve)."""
    if field.kind in ("uimm", "simm") and field.zero_as is None:
        q, r = divmod(want - field.add, field.scale)
        raw = q & ((1 << width) - 1)
        if r == 0 and field_value(field, raw, width) == want:
            return raw
        return None
    for raw in range(1 << min(width, 16)):
        if field_value(field, raw, width) == want:
            return raw
    return None


def encode_form(form: Form, values: dict) -> bytes:
    """Instruction bytes for raw field values (restates pi32v2-isa codec.encode)."""
    word = form.match
    for name, raw in values.items():
        field = form.field_by_name[name]
        bits = form.field_bits(field)
        if not 0 <= raw < (1 << len(bits)):
            raise SystemExit("%s: field %r value %r does not fit %d bits" % (
                form.id, name, raw, len(bits)))
        for k, pos in enumerate(bits):
            if (raw >> (len(bits) - 1 - k)) & 1:
                word |= 1 << (form.nbits - 1 - pos)
    out = bytearray()
    for k in range(len(form.words)):
        w = (word >> (16 * (len(form.words) - 1 - k))) & 0xFFFF
        out += bytes((w & 0xFF, w >> 8))
    return bytes(out)


def pair_partner_bytes(by_id: dict, pb: dict) -> bytes:
    if not isinstance(pb, dict) or set(pb.keys()) != {"id", "d", "b", "n"}:
        raise SystemExit("error: unexpected pair_b shape: %r" % (pb,))
    bi = by_id.get(pb["id"])
    if bi is None:
        raise SystemExit("error: pair_b id %r not in table" % pb["id"])
    if set(bi.field_by_name.keys()) != {"d", "b", "n"}:
        raise SystemExit("error: pair_b form %r has unexpected fields %r" % (
            pb["id"], sorted(bi.field_by_name.keys())))
    nf = bi.field_by_name["n"]
    nw = len(bi.field_bits(nf))
    nraw = solve_raw(nf, nw, pb["n"])
    if nraw is None:
        raise SystemExit("error: cannot encode pair_b %r n=%r" % (pb["id"], pb["n"]))
    return encode_form(bi, {"d": pb["d"], "b": pb["b"], "n": nraw})


def u32le(v: int) -> bytes:
    return (v & 0xFFFFFFFF).to_bytes(4, "little")


def u16le(v: int) -> bytes:
    return (v & 0xFFFF).to_bytes(2, "little")


def build(isa: Path):
    forms, by_id = load_table(isa)
    raw_count = 0
    nop_count = 0
    skip_block = 0
    skip_ttb = 0
    skip_setup = 0
    skip_block_setup = 0
    skip_no_pattern = 0
    skipped_forms = {}
    undecoded_count = 0
    in_values_count = 0
    run_counts = {run: 0 for run in RUNS}
    group_counts = {}
    copex_tol = 0
    copex_hist = 0

    cases = []
    form_ids = []
    form_index = {}
    run_index = {run: i for i, run in enumerate(RUNS)}
    batches = []
    batch_index = {}

    for run in RUNS:
        d = isa / "hw" / run
        if not d.is_dir():
            raise SystemExit("error: missing recording directory %s" % d)
        pats = patterns(d)
        for f in sorted(d.glob("*.jsonl")):
            for lineno, line in enumerate(f.read_text().splitlines(), 1):
                if not line.strip():
                    continue
                where = "%s/%s:%d" % (run, f.name, lineno)
                raw_count += 1
                r = json.loads(line)
                unknown = set(r.keys()) - KNOWN_KEYS
                if unknown:
                    raise SystemExit("error: %s: unexpected record keys %r" % (where, sorted(unknown)))
                rid = r.get("id")
                if rid == "nop":
                    nop_count += 1
                    continue
                if rid not in by_id:
                    raise SystemExit("error: %s: id %r is not in the table" % (where, rid))
                insn = by_id[rid]
                is_block = bool(insn.block or insn.body)
                is_ttb = rid in ("tbb", "tbh")
                is_setup = any(k in r for k in SETUP_KEYS)
                if is_block or is_ttb or is_setup:
                    skip_block_setup += 1
                    skip_block += 1 if is_block else 0
                    skip_ttb += 1 if is_ttb else 0
                    skip_setup += 1 if is_setup else 0
                    skipped_forms[rid] = skipped_forms.get(rid, 0) + 1
                    continue
                for need_key in ("bytes", "out", "flags_in", "psr_out"):
                    if need_key not in r:
                        raise SystemExit("error: %s: record missing %s" % (where, need_key))
                if "in" not in r and "in_values" not in r:
                    raise SystemExit("error: %s: record missing in/in_values" % where)
                code = bytes.fromhex(r["bytes"])
                if len(code) < 2 or len(code) > 6:
                    raise SystemExit("error: %s: unexpected head length %d" % (where, len(code)))
                pair = "pair_b" in r
                if pair:
                    code += pair_partner_bytes(by_id, r["pair_b"])
                if len(code) > MAX_CODE:
                    raise SystemExit("error: %s: code length %d > %d" % (where, len(code), MAX_CODE))
                v2 = "sp_in" in r
                batch = 0
                if v2:
                    if r["batch"] not in pats:
                        skip_no_pattern += 1
                        continue
                    words = pats[r["batch"]]
                    if len(words) != BATCH_WORDS:
                        raise SystemExit("error: %s: pattern %r has %d words" % (
                            where, r["batch"], len(words)))
                    for w in words:
                        if not isinstance(w, int) or not 0 <= w <= 0xFFFFFFFF:
                            raise SystemExit("error: %s: bad pattern word %r" % (where, w))
                    key = tuple(words)
                    if key not in batch_index:
                        batch_index[key] = len(batches)
                        batches.append(words)
                    batch = batch_index[key]
                elif "batch" in r and r["batch"] not in pats:
                    # format 1 never reads a pattern; hw_replay does not check batch there
                    pass

                flags = (FLAG_FORMAT2 if v2 else 0) | (FLAG_PAIR if pair else 0)
                if rid.startswith("copex.ppi"):
                    if len(code) < 4:
                        raise SystemExit("error: %s: short copex encoding" % where)
                    mode = code[2] & 31
                    if mode in (15, 31):
                        flags |= FLAG_COPEX_HISTORY
                        copex_hist += 1
                    else:
                        flags |= FLAG_COPEX_TOLERANCE
                        copex_tol += 1
                elif rid.startswith("copex"):
                    raise SystemExit("error: %s: unexpected copex id %r" % (where, rid))
                if "undecoded" in r:
                    flags |= FLAG_UNDECODED
                    undecoded_count += 1

                regs_raw = r["in_values"] if "in_values" in r else r["in"]
                if "in_values" in r:
                    in_values_count += 1
                regs_in = [(v & 0xFFFFFFFF) for v in regs_raw]
                if len(regs_in) != 16 or len(r["out"]) != 16:
                    raise SystemExit("error: %s: expected 16 registers" % where)
                regs_out = [(v & 0xFFFFFFFF) for v in r["out"]]
                changed = [(i, regs_out[i]) for i in range(16) if regs_out[i] != regs_in[i]]
                flags_in = r["flags_in"] & 0xF
                flags_out = r["psr_out"] & 0xF

                mem = []
                if v2:
                    sp_in = r["sp_in"]
                    sp_out = r["sp_out"]
                    rets_in = r["rets_in"]
                    rets_out = r["rets_out"]
                    scratch = r["scratch"]
                    stub = r["stub"]
                    exit_taken = r["exit"]
                    for name, val in (("sp_in", sp_in), ("sp_out", sp_out), ("rets_in", rets_in),
                                      ("rets_out", rets_out), ("scratch", scratch), ("stub", stub)):
                        if not isinstance(val, int) or not 0 <= val <= 0xFFFFFFFF:
                            raise SystemExit("error: %s: bad %s %r" % (where, name, val))
                    if exit_taken not in (0, 1):
                        raise SystemExit("error: %s: bad exit %r" % (where, exit_taken))
                    if rets_out & ~0x07FFFFFE:
                        raise SystemExit("error: %s: rets_out has reserved bits %#x" % (where, rets_out))
                    for need_key in ("sp_in", "sp_out", "rets_in", "rets_out", "scratch", "stub",
                                     "exit", "mem", "batch"):
                        if need_key not in r:
                            raise SystemExit("error: %s: format 2 record missing %s" % (where, need_key))
                    # hw_replay reads the `mem` dict, not mem_count: 6 records in
                    # fm1-2026-10-24-v2/-v5 have mem_count 17 or 19 but the runner's
                    # 16-word changed list only kept 16 entries.  Use mem as-is.
                    lo, hi = sp_out - 64, sp_out + 4
                    initial = list(words)
                    k = (sp_in - 4 - scratch) // 4
                    if (sp_in - 4 - scratch) % 4 != 0:
                        raise SystemExit("error: %s: return slot not word-aligned" % where)
                    if 0 <= k < len(initial):
                        initial[k] = stub
                    seen = set()
                    for kk, vv in r["mem"].items():
                        a = int(kk, 16)
                        if a in seen:
                            raise SystemExit("error: %s: duplicate mem address %#x" % (where, a))
                        seen.add(a)
                        if not 0 <= vv <= 0xFFFFFFFF:
                            raise SystemExit("error: %s: bad mem value %r" % (where, vv))
                        if a % 4 != 0 or not scratch <= a < scratch + 4 * BATCH_WORDS:
                            raise SystemExit("error: %s: mem address %#x outside scratch" % (where, a))
                        if lo <= a < hi or a == sp_in - 4:
                            continue
                        if vv == initial[(a - scratch) // 4]:
                            raise SystemExit("error: %s: mem value at %#x equals initial word" % (where, a))
                        mem.append((a, vv))
                    mem.sort()
                else:
                    sp_in = sp_out = FMT1_SP
                    rets_in = rets_out = 0
                    scratch = FMT1_SP
                    stub = FMT1_STUB
                    exit_taken = 0
                    if "mem" in r and r["mem"]:
                        raise SystemExit("error: %s: format 1 record has memory" % where)

                if rid not in form_index:
                    form_index[rid] = len(form_ids)
                    form_ids.append(rid)
                form = form_index[rid]
                if len(form_ids) > 0xFFFF or len(batches) > 0xFFFF:
                    raise SystemExit("error: too many forms or batches")

                run_counts[run] += 1
                group_counts[insn.group] = group_counts.get(insn.group, 0) + 1
                cases.append({
                    "form": form,
                    "flags": flags,
                    "run": run_index[run],
                    "code": code,
                    "flags_io": (flags_in & 0xF) | ((flags_out & 0xF) << 4),
                    "v2": v2,
                    "sp_in": sp_in,
                    "sp_out": sp_out,
                    "rets_in": rets_in,
                    "rets_out": rets_out,
                    "stub": stub,
                    "scratch": scratch,
                    "batch": batch,
                    "exit": exit_taken,
                    "regs_in": regs_in,
                    "changed": changed,
                    "mem": mem,
                })

    stats = {
        "raw": raw_count,
        "nop": nop_count,
        "block_setup": skip_block_setup,
        "skip_block": skip_block,
        "skip_ttb": skip_ttb,
        "skip_setup": skip_setup,
        "skip_no_pattern": skip_no_pattern,
        "cases": len(cases),
        "forms": len(form_ids),
        "fmt1": sum(1 for c in cases if not c["v2"]),
        "fmt2": sum(1 for c in cases if c["v2"]),
        "pairs": sum(1 for c in cases if c["flags"] & FLAG_PAIR),
        "batches": len(batches),
        "run_counts": run_counts,
        "group_counts": group_counts,
        "copex_tol": copex_tol,
        "copex_hist": copex_hist,
        "undecoded": undecoded_count,
        "in_values": in_values_count,
        "skipped_forms": skipped_forms,
    }

    # Serialize.
    strings = list(form_ids) + list(RUNS)
    if len(set(strings)) != len(strings):
        raise SystemExit("error: run label collides with a form id")
    string_count = len(strings)
    string_offsets = []
    blob = bytearray()
    for s in strings:
        try:
            raw = s.encode("ascii")
        except UnicodeEncodeError:
            raise SystemExit("error: non-ASCII string in fixture: %r" % s)
        if not raw:
            raise SystemExit("error: empty string in fixture")
        string_offsets.append(len(blob))
        blob += raw
    string_offsets.append(len(blob))

    case_blob = bytearray()
    case_offsets = []
    for c in cases:
        case_offsets.append(len(case_blob))
        rec = bytearray()
        rec += u16le(c["form"])
        rec.append(c["flags"])
        rec.append(c["run"])
        rec.append(len(c["code"]))
        rec.append(c["flags_io"])
        rec += c["code"] + b"\x00" * (MAX_CODE - len(c["code"]))
        if c["v2"]:
            rec += u32le(c["sp_in"])
            rec += u32le(c["sp_out"])
            rec += u32le(c["rets_in"])
            rec += u32le(c["rets_out"])
            rec += u32le(c["stub"])
            rec += u32le(c["scratch"])
            rec += u16le(c["batch"])
            rec.append(c["exit"])
        for v in c["regs_in"]:
            rec += u32le(v)
        mask = 0
        for r, _ in c["changed"]:
            mask |= 1 << r
        rec += u16le(mask)
        for _, v in c["changed"]:
            rec += u32le(v)
        mem = c["mem"]
        if len(mem) > 0xFF:
            raise SystemExit("error: too many changed memory words in a case")
        rec.append(len(mem))
        for a, v in mem:
            rec += u32le(a)
            rec += u32le(v)
        case_blob += rec
    case_offsets.append(len(case_blob))

    header_len = 64
    strings_off = header_len
    string_off_table_len = (string_count + 1) * 4
    string_blob_off = strings_off + string_off_table_len
    batches_off = string_blob_off + len(blob)
    case_offsets_off = batches_off + len(batches) * (BATCH_WORDS * 4)
    cases_off = case_offsets_off + len(case_offsets) * 4
    total = cases_off + len(case_blob)
    if total > 0xFFFFFFFF:
        raise SystemExit("error: fixture too large for u32 offsets")

    out = bytearray()
    out += MAGIC
    out += u32le(VERSION)
    out += u32le(0)
    out += u32le(len(form_ids))
    out += u32le(len(RUNS))
    out += u32le(string_count)
    out += u32le(len(batches))
    out += u32le(len(cases))
    out += u32le(strings_off)
    out += u32le(string_blob_off)
    out += u32le(len(blob))
    out += u32le(batches_off)
    out += u32le(case_offsets_off)
    out += u32le(cases_off)
    out += u32le(len(case_blob))
    assert len(out) == header_len
    for off in string_offsets:
        out += u32le(off)
    out += blob
    for words in batches:
        for w in words:
            out += u32le(w)
    for off in case_offsets:
        out += u32le(off)
    out += case_blob
    assert len(out) == total
    return bytes(out), stats


def check_stats(stats: dict, size: int):
    problems = []

    def want(name, got, expected):
        if got != expected:
            problems.append("%s: got %r, expected %r" % (name, got, expected))

    want("raw", stats["raw"], EXPECT_RAW)
    want("nop", stats["nop"], EXPECT_NOP)
    want("block/setup skipped", stats["block_setup"], EXPECT_BLOCK_SETUP)
    want("no pattern skipped", stats["skip_no_pattern"], EXPECT_NO_PATTERN)
    want("cases", stats["cases"], EXPECT_CASES)
    want("forms", stats["forms"], EXPECT_FORMS)
    want("format1", stats["fmt1"], EXPECT_FMT1)
    want("format2", stats["fmt2"], EXPECT_FMT2)
    want("pairs", stats["pairs"], EXPECT_PAIRS)
    want("unique batches", stats["batches"], EXPECT_BATCHES)
    want("copex tolerance", stats["copex_tol"], EXPECT_COPEX_TOL)
    want("copex history", stats["copex_hist"], EXPECT_COPEX_HIST)
    want("run counts", stats["run_counts"], EXPECT_RUN)
    want("group counts", stats["group_counts"], EXPECT_GROUPS)
    if size > EXPECT_MAX_BYTES:
        problems.append("fixture size %d exceeds target %d" % (size, EXPECT_MAX_BYTES))
    return problems


def main():
    ap = argparse.ArgumentParser(description="Generate the FM-1 hardware replay fixture.")
    ap.add_argument("--isa", type=Path,
                    default=Path(os.environ.get("PI32V2_ISA", str(DEFAULT_ISA))).expanduser(),
                    help="pi32v2-isa checkout with isa/pi32v2.toml and hw/")
    ap.add_argument("--out", type=Path, default=DEFAULT_OUT,
                    help="output fixture file (default: cpu/fixtures/hw_replay.bin)")
    ap.add_argument("--check", action="store_true",
                    help="verify expected counts/size and that --out matches the regenerated bytes")
    a = ap.parse_args()

    isa = a.isa.expanduser().resolve()
    data, stats = build(isa)
    problems = check_stats(stats, len(data))
    digest = hashlib.sha256(data).hexdigest()

    print("raw %d, nop %d, block/setup %d (table block/body %d, tbb/tbh %d, setup keys %d), no pattern %d" % (
        stats["raw"], stats["nop"], stats["block_setup"], stats["skip_block"],
        stats["skip_ttb"], stats["skip_setup"], stats["skip_no_pattern"]))
    print("kept %d cases over %d forms: format1 %d, format2 %d, pairs %d, batches %d (deduplicated)" % (
        stats["cases"], stats["forms"], stats["fmt1"], stats["fmt2"], stats["pairs"], stats["batches"]))
    print("runs: " + ", ".join("%s %d" % (run, stats["run_counts"][run]) for run in RUNS))
    print("groups: " + ", ".join("%s %d" % (k, stats["group_counts"][k])
                                 for k in sorted(stats["group_counts"], key=lambda k: (-stats["group_counts"][k], k))))
    print("copex tolerance %d, history modes %d; undecoded-note records kept %d; in_values records %d" % (
        stats["copex_tol"], stats["copex_hist"], stats["undecoded"], stats["in_values"]))
    print("size %d bytes (%.2f MiB), sha256 %s" % (len(data), len(data) / 1048576.0, digest))

    if a.check:
        out = a.out.expanduser()
        if not out.exists():
            problems.append("missing committed fixture %s" % out)
        else:
            have = out.read_bytes()
            if have != data:
                problems.append("%s differs from regenerated bytes (have %d bytes sha256 %s)" % (
                    out, len(have), hashlib.sha256(have).hexdigest()))
        if problems:
            for p in problems:
                print("check failed: " + p, file=sys.stderr)
            sys.exit(1)
        print("check ok")
        return
    if problems:
        for p in problems:
            print("error: " + p, file=sys.stderr)
        sys.exit(1)
    out = a.out.expanduser()
    out.parent.mkdir(parents=True, exist_ok=True)
    tmp = out.with_suffix(out.suffix + ".tmp")
    tmp.write_bytes(data)
    tmp.replace(out)
    print("wrote %s" % out)


if __name__ == "__main__":
    main()
