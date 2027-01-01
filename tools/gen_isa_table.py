#!/usr/bin/env python3
"""Generate the Blood `isa` decode table and example fixture from the CC0 pi32v2-isa table.

This is a development tool only: the emulator never invokes Python. It reads the pinned
`isa/pi32v2.toml` from tidelands/pi32v2-isa, verifies its commit and SHA-256, validates the
table (including every example against the exact formatter rules), and writes:

    isa/generated_table.blood      decode/format table as parallel const arrays
    isa/generated_examples.blood   all 6,153 examples for hermetic `blood test`

Usage:
    python3 tools/gen_isa_table.py [TABLE] [--out-dir isa] [--check]

TABLE defaults to $PI32V2_TABLE, else the local reference cache checkout. Python 3.11+ uses
stdlib tomllib; a small fallback parser for this table's flat TOML subset keeps older stdlib
Pythons working. The source table is CC0-1.0 (Julius Vitkauskas / tidelands/pi32v2-isa);
the codec rules restate the MIT-0 pi32v2-isa `table.py` / `codec.py` behaviour.
"""

from __future__ import annotations

import argparse
import hashlib
import os
import re
import subprocess
import sys
from pathlib import Path

REPO = "tidelands/pi32v2-isa"
COMMIT = "afcf24b4e16b646df32c6c36028f14056d91d513"
TABLE_REL = "isa/pi32v2.toml"
SHA256 = "c706796b41e9c1060c271bfe9eeb7fbe9f3c14bcf59c4a7ec362f639933f3641"
URL = f"https://github.com/{REPO}/blob/{COMMIT}/{TABLE_REL}"

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_TABLE = Path("~/.cache/blood-fm1/refs/isa") / TABLE_REL

KINDS = {
    "gpr": {4},
    "gpr_lo": {3},
    "gpr_hi": {3},
    "pair": {3},
    "pair_regs": {5},
    "sr": {4},
    "uimm": None,
    "simm": None,
    "bit": {5},
    "invbit": {5},
    "rlist4": {4},
    "rmask": {16},
    "srmask": None,
    "modimm": {12},
    "enum": None,
}
NUMERIC = ("uimm", "simm")
WORD_CHARS = re.compile(r"^[01a-z-]{16}$")
SYNTAX_TOKEN = re.compile(r"\{\{|\}\}|\{(\+?)([a-z])\}")

SR_NAMES = [
    "reti", "rete", "retx", "rets", "sr4", "psr", "cnum", "uspn",
    "sspn", "icfgn", "icfgs", "icfg", "usp", "ssp", "sp", "pc",
]

# ---------------------------------------------------------------------------
# Minimal TOML reader. Prefer tomllib (Python 3.11+); the fallback handles
# this table's flat `[[insn]]` / `[[insn.example]]` subset when run on older
# stdlib Pythons (e.g. macOS system Python 3.9).


def load_toml(text: str) -> dict:
    try:
        import tomllib  # type: ignore[import-not-found]
    except ModuleNotFoundError:
        return _load_toml_fallback(text)
    return tomllib.loads(text)


class _ValueParser:
    def __init__(self, text: str):
        self.s = text
        self.i = 0

    def ws(self) -> None:
        while self.i < len(self.s) and self.s[self.i] in " \t":
            self.i += 1

    def parse(self):
        self.ws()
        c = self.s[self.i]
        if c == '"':
            return self.string()
        if c == "[":
            return self.array()
        if c == "{":
            return self.inline_table()
        if self.s.startswith("true", self.i):
            self.i += 4
            return True
        if self.s.startswith("false", self.i):
            self.i += 5
            return False
        m = re.match(r"-?[0-9]+", self.s[self.i:])
        if m:
            self.i += m.end()
            return int(m.group(0))
        raise ValueError(f"unsupported TOML value at {self.s[self.i:]!r}")

    def string(self) -> str:
        assert self.s[self.i] == '"'
        self.i += 1
        out = []
        while self.i < len(self.s):
            c = self.s[self.i]
            self.i += 1
            if c == '"':
                return "".join(out)
            if c == "\\":
                e = self.s[self.i]
                self.i += 1
                if e == "n":
                    out.append("\n")
                elif e == "t":
                    out.append("\t")
                elif e == "r":
                    out.append("\r")
                elif e == "u":
                    out.append(chr(int(self.s[self.i:self.i + 4], 16)))
                    self.i += 4
                else:
                    out.append(e)
            else:
                out.append(c)
        raise ValueError("unterminated TOML string")

    def array(self) -> list:
        assert self.s[self.i] == "["
        self.i += 1
        out = []
        while True:
            self.ws()
            if self.s[self.i] == "]":
                self.i += 1
                return out
            out.append(self.parse())
            self.ws()
            if self.s[self.i] == ",":
                self.i += 1
            elif self.s[self.i] != "]":
                raise ValueError("malformed TOML array")

    def inline_table(self) -> dict:
        assert self.s[self.i] == "{"
        self.i += 1
        out = {}
        while True:
            self.ws()
            if self.s[self.i] == "}":
                self.i += 1
                return out
            m = re.match(r"[A-Za-z0-9_-]+", self.s[self.i:])
            if not m:
                raise ValueError("malformed TOML inline table")
            key = m.group(0)
            self.i += m.end()
            self.ws()
            if self.s[self.i] != "=":
                raise ValueError("malformed TOML inline table key")
            self.i += 1
            out[key] = self.parse()
            self.ws()
            if self.s[self.i] == ",":
                self.i += 1
            elif self.s[self.i] != "}":
                raise ValueError("malformed TOML inline table")


def _load_toml_fallback(text: str) -> dict:
    root: dict = {}
    insns: list = []
    current: dict | None = None
    example: dict | None = None
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        if line == "[[insn]]":
            current = {}
            insns.append(current)
            example = None
            continue
        if line == "[[insn.example]]":
            if current is None:
                raise ValueError("example before insn")
            example = {}
            current.setdefault("example", []).append(example)
            continue
        if "=" not in line:
            raise ValueError(f"unsupported TOML line: {line!r}")
        key, raw = line.split("=", 1)
        key = key.strip()
        value = _ValueParser(raw.strip()).parse()
        if example is not None:
            example[key] = value
        elif current is None:
            root[key] = value
        else:
            current[key] = value
    root["insn"] = insns
    return root


# ---------------------------------------------------------------------------
# Table model and exact formatter (mirrors pi32v2-isa codec.py rules).


class Field:
    def __init__(self, name: str, spec):
        if isinstance(spec, str):
            self.kind = spec
            self.letters = name
            self.scale = 1
            self.add = 0
            self.values = []
            self.invert = False
            self.decimal = False
            self.lead = ""
            self.zero_as = None
        else:
            self.kind = spec.get("kind", "")
            self.letters = spec.get("letters", name)
            self.scale = spec.get("scale", 1)
            self.add = spec.get("add", 0)
            self.values = list(spec.get("values", []))
            self.invert = spec.get("invert", False)
            self.decimal = spec.get("decimal", False)
            self.lead = spec.get("lead", "")
            self.zero_as = spec.get("zero_as")
        self.name = name


class Example:
    def __init__(self, row: dict):
        self.bytes = bytes(int(b, 16) for b in row.get("bytes", "").split())
        self.text = row.get("text", "")
        self.origin = row.get("origin", "")


class Form:
    def __init__(self, row: dict, index: int):
        self.index = index
        self.id = row.get("id", "")
        self.syntax = row.get("syntax", "")
        self.words = list(row.get("encoding", []))
        self.fields = [Field(name, spec) for name, spec in row.get("fields", {}).items()]
        self.field_by_name = {f.name: f for f in self.fields}
        self.group = row.get("group", "")
        self.status = row.get("status", "")
        self.sources = list(row.get("sources", []))
        self.asm_no_syntax = bool(row.get("asm_no_syntax", False))
        self.body = row.get("body", "")
        self.block = dict(row.get("block", {}))
        self.hw = dict(row.get("hw", {}))
        self.examples = [Example(x) for x in row.get("example", [])]
        self.encoding = "".join(self.words)
        self.nbits = 16 * len(self.words)
        # Window bit positions: little-endian halfwords, first word high-to-low.
        self.mask = 0
        self.match = 0
        for pos, ch in enumerate(self.encoding):
            bit = pos ^ 15
            if ch in "01":
                self.mask |= 1 << bit
                if ch == "1":
                    self.match |= 1 << bit
        self.canonical_name: dict[str, str] = {}

    def field_bits(self, field: Field) -> list[int]:
        return [
            i
            for letter in field.letters
            for i, ch in enumerate(self.encoding)
            if ch == letter
        ]

    def window_bits(self, field: Field) -> list[int]:
        return [pos ^ 15 for pos in self.field_bits(field)]


def _runs(regs: list[int]) -> str:
    out = []
    k = 0
    while k < len(regs):
        j = k
        while j + 1 < len(regs) and regs[j + 1] == regs[j] - 1:
            j += 1
        if j - k >= 2:
            out.append(f"r{regs[k]}-r{regs[j]}")
        else:
            out.extend(f"r{r}" for r in regs[k:j + 1])
        k = j + 1
    return ", ".join(out)


def modimm(raw: int) -> int:
    if raw >> 10 == 0:
        xy = raw & 0xFF
        return [xy, xy * 0x00010001, xy * 0x01000100, xy * 0x01010101][(raw >> 8) & 3]
    rot = raw >> 7
    byte = 0x80 | (raw & 0x7F)
    return ((byte >> rot) | (byte << (32 - rot))) & 0xFFFFFFFF


def field_value(field: Field, raw: int, width: int) -> int:
    if field.kind == "simm" and raw >= 1 << (width - 1):
        raw -= 1 << width
    if raw == 0 and field.zero_as is not None:
        return field.zero_as
    return raw * field.scale + field.add


def operand(field: Field, raw: int, width: int) -> str:
    kind = field.kind
    if kind in ("gpr", "gpr_lo"):
        return f"r{raw}"
    if kind == "gpr_hi":
        return f"r{raw + 8}"
    if kind == "pair":
        return f"r{2 * raw + 1}_r{2 * raw}"
    if kind == "pair_regs":
        return f"r{2 * (raw >> 2) + (raw >> 1 & 1)},r{2 * (raw >> 2) + (raw & 1)}"
    if kind == "sr":
        return SR_NAMES[raw]
    if kind == "bit":
        return str(1 << raw)
    if kind == "invbit":
        return str(0xFFFFFFFF ^ (1 << raw))
    if kind == "rlist4":
        hi, lo = (3, raw) if raw < 4 else (raw, 4)
        return _runs(list(range(hi, lo - 1, -1)))
    if kind == "rmask":
        regs = _runs([r for r in range(15, -1, -1) if raw >> r & 1])
        if field.lead:
            return f"{field.lead}, {regs}" if regs else field.lead
        return regs
    if kind == "modimm":
        v = modimm(raw)
        if field.invert:
            v ^= 0xFFFFFFFF
        if field.decimal:
            return str(v)
        return f"0x{v:X}"
    if kind == "enum":
        return field.values[raw]
    if kind == "srmask":
        return ", ".join(
            SR_NAMES[r] for r in range(width - 1, -1, -1) if raw >> r & 1
        )
    return str(field_value(field, raw, width))


def format_form(form: Form, values: dict[str, int]) -> str:
    def sub(m):
        if m.group(0) in ("{{", "}}"):
            return m.group(0)[0]
        plus, name = m.groups()
        field = form.field_by_name[name]
        text = operand(field, values[name], len(form.field_bits(field)))
        if plus:
            return "" if text == "0" else "+" + text
        return text

    return SYNTAX_TOKEN.sub(sub, form.syntax)


def extract_fields(form: Form, data: bytes):
    if len(data) != form.nbits // 8:
        return None
    win = int.from_bytes(data, "little")
    values = {}
    for field in form.fields:
        v = 0
        for bit in form.window_bits(field):
            v = (v << 1) | ((win >> bit) & 1)
        values[field.name] = v
    return values


# ---------------------------------------------------------------------------
# Validation (port of the consistency rules we rely on).


def _overlap(a: Form, b: Form) -> bool:
    n = min(len(a.words), len(b.words))
    common = (1 << (16 * n)) - 1
    return ((a.match ^ b.match) & a.mask & b.mask & common) == 0


def validate(forms: list[Form]) -> list[str]:
    errors = []
    ids = {}
    all_ids = {f.id for f in forms}
    for form in forms:
        where = form.id or "<no id>"
        for key, value in (
            ("id", form.id),
            ("syntax", form.syntax),
            ("encoding", form.words),
            ("status", form.status),
            ("sources", form.sources),
        ):
            if not value:
                errors.append(f"{where}: missing {key}")
        if form.id in ids:
            errors.append(f"{where}: duplicate id")
        ids[form.id] = form
        if not form.words:
            errors.append(f"{where}: no encoding words")
        for word in form.words:
            if not WORD_CHARS.match(word):
                errors.append(f"{where}: encoding word {word!r} is not 16 chars of 0, 1, -, a-z")
        used = sorted({c for c in form.encoding if c.isalpha()})
        owners = {}
        for field in form.fields:
            for letter in field.letters:
                if letter in owners:
                    errors.append(
                        f"{where}: letter {letter!r} belongs to fields {owners[letter]!r} and {field.name!r}"
                    )
                owners[letter] = field.name
                if letter not in used:
                    errors.append(f"{where}: field {field.name!r} uses letter {letter!r} not in encoding")
            if field.kind not in KINDS:
                errors.append(f"{where}: unknown kind {field.kind!r} for field {field.name!r}")
                continue
            width = len(form.field_bits(field))
            allowed = KINDS[field.kind]
            if width == 0:
                errors.append(f"{where}: field {field.name!r} has no bits")
            if width and allowed is not None and width not in allowed:
                errors.append(
                    f"{where}: field {field.name!r} is {width} bits, kind {field.kind} needs {sorted(allowed)}"
                )
            if field.kind == "simm" and width == 1:
                errors.append(f"{where}: field {field.name!r} is a 1-bit simm")
            if field.kind == "enum" and len(field.values) != 1 << width:
                errors.append(
                    f"{where}: enum field {field.name!r} is {width} bits and needs {1 << width} values"
                )
            if (field.invert or field.decimal) and field.kind != "modimm":
                errors.append(f"{where}: field {field.name!r}: invert/decimal only for modimm")
            if field.lead and field.kind != "rmask":
                errors.append(f"{where}: field {field.name!r}: lead only for rmask")
            if field.zero_as is not None and field.kind != "uimm":
                errors.append(f"{where}: field {field.name!r}: zero_as only for uimm")
            if field.kind != "enum" and field.values:
                errors.append(f"{where}: field {field.name!r}: values only for enum")
            if (field.scale != 1 or field.add) and field.kind not in NUMERIC:
                errors.append(f"{where}: field {field.name!r}: scale/add only for uimm/simm")
        for letter in sorted(set(used) - owners.keys()):
            errors.append(f"{where}: letter {letter!r} in encoding belongs to no field")
        # syntax checks
        names = [m.group(2) for m in SYNTAX_TOKEN.finditer(form.syntax) if m.group(2)]
        for name in sorted(set(names) - form.field_by_name.keys()):
            errors.append(f"{where}: syntax uses {{{name}}}, which is not a field")
        for name in sorted(form.field_by_name.keys() - set(names) - set(form.block.values())):
            errors.append(f"{where}: field {name!r} never appears in syntax")
        if SYNTAX_TOKEN.sub("", form.syntax).count("{") or SYNTAX_TOKEN.sub("", form.syntax).count("}"):
            errors.append(f"{where}: syntax has a lone brace")
        if form.block:
            if set(form.block) - {"then", "else"}:
                errors.append(f"{where}: block must be {{then, else}}")
            for fname in form.block.values():
                if fname not in form.field_by_name or form.field_by_name[fname].kind != "uimm":
                    errors.append(f"{where}: block field {fname!r} is not a uimm field")
        if form.body:
            if form.body not in form.field_by_name or form.field_by_name[form.body].kind not in NUMERIC:
                errors.append(f"{where}: body {form.body!r} is not a uimm or simm field")
        # hw metadata
        for chip, what in form.hw.items():
            if chip != "ac791n":
                errors.append(f"{where}: unknown chip {chip!r} in hw")
            if isinstance(what, dict):
                if set(what) - {"kind", "field", "mask", "values"} or not {"kind", "field", "values"} <= set(what):
                    errors.append(f"{where}: malformed hw table")
                elif what["kind"] != "unpredictable":
                    errors.append(f"{where}: unexpected scoped hw kind {what['kind']!r}")
                else:
                    if what["field"] not in form.field_by_name:
                        errors.append(f"{where}: hw field {what['field']!r} not a field")
                    if "mask" in what and (not isinstance(what["mask"], int) or what["mask"] <= 0):
                        errors.append(f"{where}: hw mask must be positive")
            elif isinstance(what, str):
                if what not in ("resets", "nop", "unpredictable") and not what.startswith("as:"):
                    errors.append(f"{where}: unknown hw kind {what!r}")
                elif what.startswith("as:") and what[3:] not in all_ids:
                    errors.append(f"{where}: hw {what!r} names no other entry")
            else:
                errors.append(f"{where}: malformed hw value")
    # overlap check
    for i, a in enumerate(forms):
        for b in forms[i + 1:]:
            if a.words and b.words and _overlap(a, b):
                errors.append(f"{a.id} and {b.id}: encodings overlap")
    if errors:
        return errors
    # examples
    for form in forms:
        for ex in form.examples:
            got = None
            for candidate in forms:
                if len(ex.bytes) < 16 * len(candidate.words) // 8:
                    # decode() in codec requires enough bytes for the candidate
                    continue
                data = ex.bytes[: candidate.nbits // 8]
                win = int.from_bytes(data, "little")
                if win & candidate.mask == candidate.match:
                    got = candidate
                    break
            if got is not form:
                errors.append(
                    f"{form.id}: example {ex.bytes.hex(' ')} decodes to {got.id if got else 'nothing'}"
                )
                continue
            if len(ex.bytes) != form.nbits // 8:
                errors.append(
                    f"{form.id}: example {ex.bytes.hex(' ')} is {len(ex.bytes)} bytes, entry {form.nbits // 8}"
                )
                continue
            values = extract_fields(form, ex.bytes)
            assert values is not None
            text = format_form(form, values)
            if text != ex.text:
                errors.append(
                    f"{form.id}: example {ex.bytes.hex(' ')} prints {text!r}, example says {ex.text!r}"
                )
    return errors


# ---------------------------------------------------------------------------
# Code generation helpers.


def blood_str(s: str) -> str:
    out = ['"']
    for c in s:
        if c == "\\":
            out.append("\\\\")
        elif c == '"':
            out.append('\\"')
        elif c == "$":
            out.append("$$")
        elif c == "\n":
            out.append("\\n")
        elif c == "\r":
            out.append("\\r")
        elif c == "\t":
            out.append("\\t")
        elif ord(c) < 32 or ord(c) > 126:
            raise ValueError(f"non-ASCII or control character in generated string: {c!r}")
        else:
            out.append(c)
    out.append('"')
    return "".join(out)


def array_lines(name: str, ctype: str, values, per_line: int = 16, fmt=str, visibility: str = "priv") -> list[str]:
    values = list(values)
    lines = [f"{visibility} const {name}: [{ctype}; {len(values)}] = ["]
    for i in range(0, len(values), per_line):
        chunk = ", ".join(fmt(v) for v in values[i:i + per_line])
        lines.append(f"    {chunk},")
    lines.append("]")
    return lines


def hex64(v: int) -> str:
    return f"0x{v:016x}"


def tokenize_syntax(form: Form, token_field_names: list[str]) -> list[tuple]:
    """Return ('lit', text) / ('field', local, plus) tokens; validate placeholders."""
    locals_by_name = {name: i for i, name in enumerate(token_field_names)}
    tokens: list[tuple] = []
    buf: list[str] = []

    def flush():
        if buf:
            tokens.append(("lit", "".join(buf)))
            buf.clear()

    pos = 0
    for m in SYNTAX_TOKEN.finditer(form.syntax):
        if m.start() > pos:
            buf.append(form.syntax[pos:m.start()])
        token = m.group(0)
        if token == "{{":
            buf.append("{")
        elif token == "}}":
            buf.append("}")
        else:
            plus = bool(m.group(1))
            name = m.group(2)
            if name not in locals_by_name:
                raise ValueError(f"{form.id}: syntax uses unknown field {name!r}")
            flush()
            tokens.append(("field", locals_by_name[name], plus))
        pos = m.end()
    if pos < len(form.syntax):
        buf.append(form.syntax[pos:])
    flush()
    return tokens


def generate_table(forms: list[Form]) -> str:
    ids = {f.id: f.index for f in forms}
    groups = sorted({f.group for f in forms})
    group_code = {name: i for i, name in enumerate(groups)}

    # Canonical field names for .p forms follow the base form by syntax slot order.
    for form in forms:
        rename: dict[str, str] = {}
        if form.id.endswith(".p"):
            base = forms[ids[form.id[:-2]]]
            slots_f = [m.group(2) for m in SYNTAX_TOKEN.finditer(form.syntax) if m.group(2)]
            slots_b = [m.group(2) for m in SYNTAX_TOKEN.finditer(base.syntax) if m.group(2)]
            if len(slots_f) != len(slots_b):
                raise ValueError(f"{form.id}: .p syntax slot count differs from base")
            for a, b in zip(slots_f, slots_b):
                if a in rename and rename[a] != b:
                    raise ValueError(f"{form.id}: inconsistent .p slot rename {a!r}")
                rename[a] = b
        for field in form.fields:
            canonical = rename.get(field.name, field.name)
            if canonical in form.canonical_name.values():
                raise ValueError(f"{form.id}: duplicate canonical field name {canonical!r}")
            form.canonical_name[field.name] = canonical

    form_len: list[int] = []
    form_mask: list[int] = []
    form_match: list[int] = []
    form_base: list[int] = []
    form_field_start: list[int] = []
    form_field_count: list[int] = []
    form_group: list[int] = []
    form_flags: list[int] = []
    form_block_then: list[int] = []
    form_block_else: list[int] = []
    form_body: list[int] = []
    form_tok_start: list[int] = []
    form_tok_count: list[int] = []
    tok_kind: list[int] = []
    tok_arg: list[int] = []
    lit_ids: dict[str, int] = {}
    lit_parts: list[str] = []
    lit_start: list[int] = []
    lit_len: list[int] = []
    form_ids: list[str] = []

    # hardware metadata
    hw_enum = {
        "": 0,
        "resets": 1,
        "nop": 2,
        "unpredictable": 3,
    }
    form_hw: list[int] = []
    form_hw_target: list[int] = []
    form_hw_field: list[int] = []
    form_hw_mask: list[int] = []
    form_hw_values: list[int] = []

    # fields
    field_name: list[int] = []
    field_kind: list[int] = []
    field_width: list[int] = []
    field_bits_start: list[int] = []
    field_bits: list[int] = []
    field_scale: list[int] = []
    field_add: list[int] = []
    field_zero_as: list[int] = []
    field_lead: list[int] = []
    field_flags: list[int] = []
    field_enum_start: list[int] = []
    enum_index: list[int] = []
    lead_names: list[str] = []

    kind_code = {
        "gpr": 0, "gpr_lo": 1, "gpr_hi": 2, "pair": 3, "pair_regs": 4,
        "sr": 5, "uimm": 6, "simm": 7, "bit": 8, "invbit": 9,
        "modimm": 10, "enum": 11, "rlist4": 12, "rmask": 13, "srmask": 14,
    }
    enum_strings = sorted(
        {value for form in forms for field in form.fields if field.kind == "enum"
         for value in field.values}
    )
    enum_string_ids = {s: i for i, s in enumerate(enum_strings)}

    for form in forms:
        form_len.append(form.nbits // 8)
        form_mask.append(form.mask)
        form_match.append(form.match)
        if form.id.endswith(".p"):
            form_base.append(ids[form.id[:-2]])
        else:
            form_base.append(form.index)
        form_field_start.append(len(field_name))
        form_field_count.append(len(form.fields))
        form_group.append(group_code[form.group])
        flags = 0
        if form.id.endswith(".p"):
            flags |= 1
        if form.asm_no_syntax:
            flags |= 2
        if form.block:
            flags |= 4
        if form.body:
            flags |= 8
        form_flags.append(flags)
        local_by_name = {f.name: i for i, f in enumerate(form.fields)}
        form_block_then.append(local_by_name.get(form.block.get("then", ""), 255))
        form_block_else.append(local_by_name.get(form.block.get("else", ""), 255))
        form_body.append(local_by_name.get(form.body, 255))
        form_ids.append(form.id)

        # tokens
        tokens = tokenize_syntax(form, [f.name for f in form.fields])
        form_tok_start.append(len(tok_kind))
        form_tok_count.append(len(tokens))
        for tok in tokens:
            if tok[0] == "lit":
                text = tok[1]
                lid = lit_ids.get(text)
                if lid is None:
                    lid = len(lit_parts)
                    lit_ids[text] = lid
                    lit_parts.append(text)
                    off = sum(len(p) for p in lit_parts[:-1])
                    lit_start.append(off)
                    lit_len.append(len(text))
                tok_kind.append(0)
                tok_arg.append(lid)
            else:
                _, local, plus = tok
                tok_kind.append(2 if plus else 1)
                tok_arg.append(local)

        # fields
        for field in form.fields:
            width = len(form.field_bits(field))
            bits = form.window_bits(field)
            field_name.append(ord(form.canonical_name[field.name]))
            field_kind.append(kind_code[field.kind])
            field_width.append(width)
            field_bits_start.append(len(field_bits))
            field_bits.extend(bits)
            field_scale.append(field.scale)
            field_add.append(field.add)
            field_zero_as.append(-1 if field.zero_as is None else int(field.zero_as))
            if field.lead:
                if field.lead not in lead_names:
                    lead_names.append(field.lead)
                field_lead.append(lead_names.index(field.lead) + 1)
            else:
                field_lead.append(0)
            fflags = 0
            if field.invert:
                fflags |= 1
            if field.decimal:
                fflags |= 2
            field_flags.append(fflags)
            if field.kind == "enum":
                field_enum_start.append(len(enum_index))
                for value in field.values:
                    enum_index.append(enum_string_ids[value])
            else:
                field_enum_start.append(65535)

        # hw
        what = form.hw.get("ac791n")
        if what is None:
            form_hw.append(0)
            form_hw_target.append(65535)
            form_hw_field.append(255)
            form_hw_mask.append(63)
            form_hw_values.append(0)
        elif isinstance(what, str):
            if what.startswith("as:"):
                target = what[3:]
                if target not in ids:
                    raise ValueError(f"{form.id}: hw target {target!r} not found")
                form_hw.append(4)
                form_hw_target.append(ids[target])
            else:
                form_hw.append(hw_enum[what])
                form_hw_target.append(65535)
            form_hw_field.append(255)
            form_hw_mask.append(63)
            form_hw_values.append(0)
        else:
            kind = what["kind"]
            form_hw.append(hw_enum.get(kind, 3))
            form_hw_target.append(65535)
            fname = what["field"]
            local = local_by_name.get(fname)
            if local is None:
                raise ValueError(f"{form.id}: hw field {fname!r} not found")
            form_hw_field.append(local)
            mask = int(what.get("mask", 63))
            form_hw_mask.append(mask)
            vals = 0
            for v in what["values"]:
                vals |= 1 << int(v)
            form_hw_values.append(vals)

    # sanity for compact index types
    assert len(lit_parts) < 65536 and max(lit_len, default=0) <= 255
    assert len(tok_kind) < 65536 and max(form_tok_count) <= 255
    assert len(field_name) < 65536
    assert len(field_bits) < 65536
    assert max(form_field_count) <= 255
    assert all(0 <= v < 65536 for v in form_field_start)
    assert all(0 <= v < 65536 for v in form_block_then + form_block_else + form_body)
    assert max(len(p) for p in lit_parts) <= 255
    assert len(enum_strings) <= 255 and max(enum_string_ids.values(), default=0) <= 255
    lit_blob = "".join(lit_parts)
    assert len(lit_blob) <= 65535

    lines = [
        "// Generated by tools/gen_isa_table.py. Do not edit.",
        f"// Source: {REPO} @ {COMMIT}",
        f"//         {TABLE_REL} sha256 {SHA256}",
        "// Source licence: CC0-1.0 (Julius Vitkauskas, tidelands/pi32v2-isa).",
        f"// {URL}",
        "",
        "namespace isa",
        "",
        f"pub const FORM_COUNT: u16 = {len(forms)}",
        "",
    ]

    def emit(name: str, ctype: str, values, per_line=16, fmt=str):
        lines.extend(array_lines(name, ctype, values, per_line=per_line, fmt=fmt))
        lines.append("")

    emit("FORM_LEN", "u8", form_len, 32)
    emit("FORM_MASK", "u64", form_mask, 8, hex64)
    emit("FORM_MATCH", "u64", form_match, 8, hex64)
    emit("FORM_BASE", "u16", form_base, 16)
    emit("FORM_FIELD_START", "u16", form_field_start, 16)
    emit("FORM_FIELD_COUNT", "u8", form_field_count, 32)
    emit("FORM_GROUP", "u8", form_group, 32)
    emit("FORM_FLAGS", "u8", form_flags, 32)
    emit("FORM_BLOCK_THEN", "u8", form_block_then, 32)
    emit("FORM_BLOCK_ELSE", "u8", form_block_else, 32)
    emit("FORM_BODY", "u8", form_body, 32)
    emit("FORM_TOK_START", "u16", form_tok_start, 16)
    emit("FORM_TOK_COUNT", "u8", form_tok_count, 32)
    emit("TOK_KIND", "u8", tok_kind, 32)
    emit("TOK_ARG", "u16", tok_arg, 16)
    emit("LIT_START", "u16", lit_start, 16)
    emit("LIT_LEN", "u8", lit_len, 32)
    lines.append(f"priv const LIT_BLOB: str = {blood_str(lit_blob)}")
    lines.append("")
    emit("FORM_IDS", "str", form_ids, 1, blood_str)
    emit("GROUP_NAMES", "str", groups, 1, blood_str)
    emit("FIELD_NAME", "u8", field_name, 32)
    emit("FIELD_KIND", "u8", field_kind, 32)
    emit("FIELD_WIDTH", "u8", field_width, 32)
    emit("FIELD_BITS_START", "u16", field_bits_start, 16)
    emit("FIELD_BITS", "u8", field_bits, 32)
    emit("FIELD_SCALE", "i16", field_scale, 32)
    emit("FIELD_ADD", "i16", field_add, 32)
    emit("FIELD_ZERO_AS", "i16", field_zero_as, 32)
    emit("FIELD_LEAD", "u8", field_lead, 32)
    emit("FIELD_FLAGS", "u8", field_flags, 32)
    emit("FIELD_ENUM_START", "u16", field_enum_start, 16)
    emit("ENUM_INDEX", "u8", enum_index, 32)
    emit("ENUM_STRINGS", "str", enum_strings, 1, blood_str)
    emit("LEAD_NAMES", "str", lead_names, 1, blood_str)
    emit("FORM_HW", "u8", form_hw, 32)
    emit("FORM_HW_TARGET", "u16", form_hw_target, 16)
    emit("FORM_HW_FIELD", "u8", form_hw_field, 32)
    emit("FORM_HW_MASK", "u8", form_hw_mask, 32)
    emit("FORM_HW_VALUES", "u64", form_hw_values, 8, hex64)
    return "\n".join(lines).rstrip() + "\n"


def generate_examples(forms: list[Form]) -> str:
    ex_form: list[int] = []
    ex_start: list[int] = []
    ex_len: list[int] = []
    ex_bytes: list[int] = []
    ex_text: list[str] = []
    for form in forms:
        for ex in form.examples:
            ex_form.append(form.index)
            ex_start.append(len(ex_bytes))
            ex_len.append(len(ex.bytes))
            ex_bytes.extend(ex.bytes)
            ex_text.append(ex.text)
    assert len(ex_bytes) < 65536 and max(ex_start, default=0) < 65536
    assert max(ex_len, default=0) <= 255
    lines = [
        "// Generated by tools/gen_isa_table.py. Do not edit.",
        f"// Source: {REPO} @ {COMMIT}",
        f"//         {TABLE_REL} sha256 {SHA256}",
        "// Source licence: CC0-1.0 (Julius Vitkauskas, tidelands/pi32v2-isa).",
        f"// {URL}",
        "// Exact disassembly examples from the table's [[insn.example]] entries.",
        "",
        "namespace isa",
        "",
        f"pub const EXAMPLE_COUNT: u16 = {len(ex_text)}",
        "",
    ]

    def emit(name: str, ctype: str, values, per_line=16, fmt=str):
        lines.extend(array_lines(name, ctype, values, per_line=per_line, fmt=fmt))
        lines.append("")

    emit("EX_FORM", "u16", ex_form, 16)
    emit("EX_START", "u16", ex_start, 16)
    emit("EX_LEN", "u8", ex_len, 32)
    emit("EX_BYTES", "u8", ex_bytes, 32)
    emit("EX_TEXT", "str", ex_text, 1, blood_str)
    return "\n".join(lines).rstrip() + "\n"


def find_repo_root(path: Path) -> Path | None:
    try:
        out = subprocess.run(
            ["git", "-C", str(path.parent), "rev-parse", "--show-toplevel"],
            capture_output=True, text=True, check=False,
        )
    except OSError:
        return None
    if out.returncode != 0:
        return None
    return Path(out.stdout.strip())


def verify_pin(table: Path, data: bytes) -> None:
    digest = hashlib.sha256(data).hexdigest()
    if digest != SHA256:
        raise SystemExit(
            f"{table}: SHA-256 {digest} does not match pinned {SHA256} ({REPO} @ {COMMIT})"
        )
    root = find_repo_root(table)
    if root is not None:
        out = subprocess.run(
            ["git", "-C", str(root), "rev-parse", "HEAD"],
            capture_output=True, text=True, check=False,
        )
        if out.returncode == 0:
            head = out.stdout.strip()
            if head != COMMIT:
                raise SystemExit(
                    f"{table}: checkout HEAD {head} does not match pinned commit {COMMIT}"
                )


def parse_forms(raw: dict) -> list[Form]:
    if raw.get("format") != 1:
        raise SystemExit(f"unsupported table format {raw.get('format')!r}, expected 1")
    rows = raw.get("insn")
    if not isinstance(rows, list):
        raise SystemExit("table has no [[insn]] entries")
    return [Form(row, i) for i, row in enumerate(rows)]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "table", nargs="?", type=Path,
        help="path to pinned isa/pi32v2.toml (default: $PI32V2_TABLE or cached reference)",
    )
    parser.add_argument("--table", dest="table_opt", type=Path)
    parser.add_argument("--out-dir", type=Path, default=ROOT / "isa")
    parser.add_argument("--check", action="store_true", help="fail if generated files are stale")
    parser.add_argument("--quiet", action="store_true")
    args = parser.parse_args()

    table = args.table_opt or args.table
    if table is None:
        env = os.environ.get("PI32V2_TABLE")
        table = Path(env).expanduser() if env else DEFAULT_TABLE.expanduser()
    else:
        table = table.expanduser()
    if not table.is_file():
        raise SystemExit(
            f"table not found: {table}\n"
            "pass TABLE or set PI32V2_TABLE (pinned checkout expected at "
            f"~/.cache/blood-fm1/refs/isa/{TABLE_REL})"
        )
    data = table.read_bytes()
    verify_pin(table, data)
    raw = load_toml(data.decode("utf-8"))
    forms = parse_forms(raw)
    errors = validate(forms)
    if errors:
        for err in errors[:50]:
            print(f"error: {err}", file=sys.stderr)
        if len(errors) > 50:
            print(f"... and {len(errors) - 50} more", file=sys.stderr)
        return 1
    outputs = {
        args.out_dir / "generated_table.blood": generate_table(forms),
        args.out_dir / "generated_examples.blood": generate_examples(forms),
    }
    stale = []
    for path, content in outputs.items():
        if args.check:
            current = path.read_text() if path.exists() else None
            if current != content:
                stale.append(path)
        else:
            path.write_text(content)
    if args.check:
        if stale:
            for path in stale:
                print(f"stale: {path}", file=sys.stderr)
            print("run: python3 tools/gen_isa_table.py --check failed", file=sys.stderr)
            return 1
        if not args.quiet:
            print(f"ok: {len(forms)} forms, {sum(len(f.examples) for f in forms)} examples up to date")
        return 0
    if not args.quiet:
        examples = sum(len(f.examples) for f in forms)
        for path, content in outputs.items():
            print(f"wrote {path} ({len(content)} bytes)")
        print(f"{len(forms)} forms, {examples} examples")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
