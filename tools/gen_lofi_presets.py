#!/usr/bin/env python3
"""Generate lofi/preset_data.blood from lofi/presets/**/*.json.

Layout:
  lofi/presets/pad/*.json    8 built-in pad presets (sorted by filename)
  lofi/presets/keys/*.json   8 built-in keys presets
  lofi/presets/grain/*.json  8 built-in grain presets
  lofi/presets/custom/*.json optional custom presets, appended after the
                             built-ins of their own engine (sorted by filename)

Each preset JSON object has:
  name        uppercase ASCII, 1..16 chars, unique across all presets
  engine      "pad" | "keys" | "grain"
  variant     int: pad 0, keys 0..2, grain 0..3 (default 0)
  dry         bool (default false)
  macros      object with exactly: tone, movement, attack, release, tape,
              space, bed; each a finite number in [0, 1]
  description optional string
  tags        optional list of strings

Usage:
  python3 tools/gen_lofi_presets.py --write   # regenerate lofi/preset_data.blood
  python3 tools/gen_lofi_presets.py --check   # verify committed file is current
  --presets DIR / --out FILE override paths (used by tests)
"""
from __future__ import annotations

import argparse
import json
import math
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_PRESETS = ROOT / "lofi" / "presets"
DEFAULT_OUT = ROOT / "lofi" / "preset_data.blood"

ENGINES = ["pad", "keys", "grain"]
MACRO_KEYS = ["tone", "movement", "attack", "release", "tape", "space", "bed"]
MAX_VARIANT = {"pad": 0, "keys": 2, "grain": 3}
NAME_CHARS = set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 -.:/")
ALLOWED_KEYS = {"name", "engine", "variant", "dry", "macros", "description", "tags"}
REQUIRED_KEYS = {"name", "engine", "macros"}


class PresetError(Exception):
    pass


def check_name(name: object, where: str) -> str:
    if not isinstance(name, str):
        raise PresetError(f"{where}: 'name' must be a string")
    if not 1 <= len(name) <= 16:
        raise PresetError(f"{where}: name {name!r} must be 1..16 characters")
    if name != name.strip():
        raise PresetError(f"{where}: name {name!r} must not have leading/trailing spaces")
    bad = sorted({c for c in name if c not in NAME_CHARS})
    if bad:
        shown = ", ".join(repr(c) for c in bad)
        raise PresetError(
            f"{where}: name {name!r} has unsupported character(s) {shown}; "
            "use uppercase A-Z, 0-9, space, and - . : /"
        )
    return name


def load_preset_file(path: Path, expected_engine: str | None = None) -> dict:
    where = str(path)
    try:
        raw = path.read_text()
    except OSError as exc:
        raise PresetError(f"{where}: cannot read: {exc}") from exc
    try:
        obj = json.loads(raw)
    except json.JSONDecodeError as exc:
        raise PresetError(f"{where}: invalid JSON: {exc}") from exc
    if not isinstance(obj, dict):
        raise PresetError(f"{where}: top level must be a JSON object")
    unknown = sorted(set(obj) - ALLOWED_KEYS)
    if unknown:
        raise PresetError(f"{where}: unknown field(s): {', '.join(unknown)}")
    missing = sorted(REQUIRED_KEYS - set(obj))
    if missing:
        raise PresetError(f"{where}: missing required field(s): {', '.join(missing)}")
    name = check_name(obj["name"], where)
    engine = obj["engine"]
    if engine not in ENGINES:
        raise PresetError(f"{where}: engine must be one of {', '.join(ENGINES)}, got {engine!r}")
    if expected_engine is not None and engine != expected_engine:
        raise PresetError(
            f"{where}: engine {engine!r} does not match directory '{expected_engine}/'"
        )
    variant = obj.get("variant", 0)
    if isinstance(variant, bool) or not isinstance(variant, int):
        raise PresetError(f"{where}: 'variant' must be an integer")
    if not 0 <= variant <= MAX_VARIANT[engine]:
        raise PresetError(
            f"{where}: variant {variant} out of range for {engine} (0..{MAX_VARIANT[engine]})"
        )
    dry = obj.get("dry", False)
    if not isinstance(dry, bool):
        raise PresetError(f"{where}: 'dry' must be true or false")
    macros = obj["macros"]
    if not isinstance(macros, dict):
        raise PresetError(f"{where}: 'macros' must be an object with keys {', '.join(MACRO_KEYS)}")
    unknown_m = sorted(set(macros) - set(MACRO_KEYS))
    missing_m = [k for k in MACRO_KEYS if k not in macros]
    if unknown_m:
        raise PresetError(f"{where}: unknown macro key(s): {', '.join(unknown_m)}")
    if missing_m:
        raise PresetError(f"{where}: missing macro key(s): {', '.join(missing_m)}")
    vals = []
    for key in MACRO_KEYS:
        val = macros[key]
        if isinstance(val, bool) or not isinstance(val, (int, float)):
            raise PresetError(f"{where}: macro '{key}' must be a number in [0, 1]")
        fv = float(val)
        if not math.isfinite(fv):
            raise PresetError(f"{where}: macro '{key}' must be finite")
        if fv < 0.0 or fv > 1.0:
            raise PresetError(f"{where}: macro '{key}' = {val} is out of range [0, 1]")
        vals.append(fv)
    description = obj.get("description", "")
    if not isinstance(description, str):
        raise PresetError(f"{where}: 'description' must be a string")
    tags = obj.get("tags", [])
    if not isinstance(tags, list) or not all(isinstance(t, str) and t for t in tags):
        raise PresetError(f"{where}: 'tags' must be a list of non-empty strings")
    return {
        "name": name,
        "engine": engine,
        "variant": variant,
        "dry": dry,
        "macros": vals,
        "description": description,
        "tags": list(tags),
        "file": where,
    }


def collect(presets_dir: Path) -> tuple[list[dict], list[dict]]:
    if not presets_dir.is_dir():
        raise PresetError(f"presets directory not found: {presets_dir}")
    builtins: list[dict] = []
    custom: list[dict] = []
    for engine in ENGINES:
        d = presets_dir / engine
        files = sorted(d.glob("*.json")) if d.is_dir() else []
        for path in files:
            builtins.append(load_preset_file(path, expected_engine=engine))
    cdir = presets_dir / "custom"
    if cdir.is_dir():
        for path in sorted(cdir.glob("*.json")):
            custom.append(load_preset_file(path))
    seen: dict[str, str] = {}
    for p in builtins + custom:
        if p["name"] in seen:
            raise PresetError(
                f"duplicate preset name {p['name']!r}: {seen[p['name']]} and {p['file']}"
            )
        seen[p["name"]] = p["file"]
    return builtins, custom


def format_f32(value: float) -> str:
    # Shortest decimal that round-trips the value, with an explicit f32 suffix.
    text = repr(float(value))
    if "." not in text and "e" not in text and "E" not in text:
        text += ".0"
    return text + "f32"


def build(presets_dir: Path) -> tuple[str, dict]:
    builtins, custom = collect(presets_dir)
    by_engine: dict[str, list[dict]] = {e: [] for e in ENGINES}
    for p in builtins + custom:
        by_engine[p["engine"]].append(p)
    counts = [len(by_engine[e]) for e in ENGINES]
    offsets = [0, counts[0], counts[0] + counts[1]]
    ordered = [p for e in ENGINES for p in by_engine[e]]
    total = len(ordered)
    max_per_engine = max(counts)

    def str_lit(s: str) -> str:
        return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'

    lines: list[str] = []
    lines.append("// Generated by tools/gen_lofi_presets.py -- do not edit by hand.")
    lines.append(
        "// Sources: lofi/presets/{pad,keys,grain}/*.json plus lofi/presets/custom/*.json."
    )
    lines.append(
        f"// Built-ins: {len(builtins)}, custom: {len(custom)}, total: {total} "
        f"({', '.join(f'{e}={len(by_engine[e])}' for e in ENGINES)})."
    )
    lines.append("namespace lofi.preset_data")
    lines.append("")
    lines.append(f"pub const ENGINE_COUNT: u32 = {len(ENGINES)}u32")
    lines.append(f"pub const BUILTIN_TOTAL: u32 = {total}u32")
    lines.append(f"pub const MAX_PER_ENGINE: u32 = {max_per_engine}u32")
    lines.append("pub const OFFSETS: [u32; 3] = [" + ", ".join(f"{o}u32" for o in offsets) + "]")
    lines.append("pub const COUNTS: [u32; 3] = [" + ", ".join(f"{c}u32" for c in counts) + "]")
    lines.append("")
    lines.append(f"pub const NAMES: [str; {total}] = [")
    for p in ordered:
        lines.append(f"    {str_lit(p['name'])},")
    lines.append("]")
    lines.append("")
    lines.append(f"pub const MACROS: [[f32; 7]; {total}] = [")
    for p in ordered:
        vals = ", ".join(format_f32(v) for v in p["macros"])
        lines.append(f"    [{vals}],")
    lines.append("]")
    lines.append("")
    lines.append(f"pub const VARIANTS: [u8; {total}] = [")
    for i in range(0, total, 16):
        chunk = ", ".join(f"{p['variant']}u8" for p in ordered[i:i + 16])
        lines.append("    " + chunk + ",")
    lines.append("]")
    lines.append("")
    lines.append(f"pub const DRY: [bool; {total}] = [")
    for i in range(0, total, 16):
        chunk = ", ".join("true" if p["dry"] else "false" for p in ordered[i:i + 16])
        lines.append("    " + chunk + ",")
    lines.append("]")
    lines.append("")
    text = "\n".join(lines)
    meta = {
        "builtin_count": len(builtins),
        "custom_count": len(custom),
        "total": total,
        "counts": dict(zip(ENGINES, counts)),
        "max_per_engine": max_per_engine,
    }
    return text, meta


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(
        description="Generate lofi/preset_data.blood from lofi/presets JSON files."
    )
    mode = ap.add_mutually_exclusive_group()
    mode.add_argument("--write", action="store_true", help="write the generated Blood table")
    mode.add_argument("--check", action="store_true", help="verify the committed table matches")
    ap.add_argument("--presets", type=Path, default=DEFAULT_PRESETS, help="preset directory")
    ap.add_argument("--out", type=Path, default=DEFAULT_OUT, help="generated .blood path")
    args = ap.parse_args(argv)
    if not args.write and not args.check:
        ap.error("choose --write or --check")
    try:
        text, meta = build(args.presets)
    except PresetError as exc:
        print(f"preset error: {exc}", file=sys.stderr)
        return 1
    if args.check:
        try:
            current = args.out.read_text()
        except OSError:
            current = None
        if current != text:
            print(
                f"{args.out} is out of date; run python3 tools/gen_lofi_presets.py --write",
                file=sys.stderr,
            )
            return 1
        print(
            f"{args.out.name} matches generator: {meta['total']} presets "
            f"({meta['builtin_count']} built-in, {meta['custom_count']} custom)"
        )
        return 0
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(text)
    print(
        f"wrote {args.out}: {meta['total']} presets "
        f"({meta['builtin_count']} built-in, {meta['custom_count']} custom; "
        f"per-engine {meta['counts']}; max per engine {meta['max_per_engine']})"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
