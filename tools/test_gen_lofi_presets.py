#!/usr/bin/env python3
"""Pure tests for tools/gen_lofi_presets.py (no repo mutation)."""
from __future__ import annotations

import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("gen_lofi_presets", ROOT / "tools" / "gen_lofi_presets.py")
gen = importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(gen)

MACROS = {k: 0.5 for k in gen.MACRO_KEYS}


def write_preset(path: Path, **overrides):
    obj = {
        "name": "TEST PRESET",
        "engine": "pad",
        "variant": 0,
        "dry": False,
        "macros": dict(MACROS),
    }
    obj.update(overrides)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(obj, indent=2) + "\n")


def make_tree(base: Path):
    """Copy the 24 default presets into a temp tree."""
    for engine in gen.ENGINES:
        for src in sorted((ROOT / "lofi" / "presets" / engine).glob("*.json")):
            dst = base / engine / src.name
            dst.parent.mkdir(parents=True, exist_ok=True)
            dst.write_text(src.read_text())
    (base / "custom").mkdir(parents=True, exist_ok=True)


class GeneratorTests(unittest.TestCase):
    def test_defaults_unchanged_and_check_passes(self):
        builtins, custom = gen.collect(ROOT / "lofi" / "presets")
        self.assertEqual(len(builtins), 24)
        self.assertEqual(len(custom), 0)
        text, meta = gen.build(ROOT / "lofi" / "presets")
        self.assertEqual(meta["counts"], {"pad": 8, "keys": 8, "grain": 8})
        self.assertEqual(meta["max_per_engine"], 8)
        self.assertEqual((ROOT / "lofi" / "preset_data.blood").read_text(), text)
        names = [p["name"] for p in builtins]
        self.assertEqual(names[:4], ["WARM PAD", "TAPE PAD", "DRY INIT", "DEEP SPACE"])
        self.assertEqual(names[8:10], ["WARM EP", "TINE EP"])
        self.assertEqual(names[16:18], ["CLOUD CHOIR", "FROZEN STRINGS"])

    def test_custom_presets_merge_after_builtins(self):
        with tempfile.TemporaryDirectory() as td:
            base = Path(td) / "presets"
            make_tree(base)
            write_preset(base / "custom" / "b_extra.json", name="EXTRA PAD", engine="pad",
                         macros={**MACROS, "tone": 0.9})
            write_preset(base / "custom" / "a_keys.json", name="ICE KEYS", engine="keys",
                         variant=2, dry=True, macros={**MACROS, "space": 1.0})
            text, meta = gen.build(base)
            self.assertEqual(meta["counts"], {"pad": 9, "keys": 9, "grain": 8})
            self.assertEqual(meta["max_per_engine"], 9)
            self.assertEqual(meta["custom_count"], 2)
            self.assertIn("pub const MAX_PER_ENGINE: u32 = 9u32", text)
            self.assertIn("pub const OFFSETS: [u32; 3] = [0u32, 9u32, 18u32]", text)
            self.assertIn("pub const COUNTS: [u32; 3] = [9u32, 9u32, 8u32]", text)
            # Custom files sorted by filename and appended per engine.
            names = [line.strip().rstrip(",").strip('"') for line in text.splitlines()
                     if line.startswith('    "') and line.rstrip().endswith('",')]
            self.assertEqual(names[8], "EXTRA PAD")
            self.assertEqual(names[17], "ICE KEYS")
            # --write / --check through CLI entry.
            out = Path(td) / "out.blood"
            self.assertEqual(gen.main(["--write", "--presets", str(base), "--out", str(out)]), 0)
            self.assertEqual(out.read_text(), text)
            self.assertEqual(gen.main(["--check", "--presets", str(base), "--out", str(out)]), 0)
            out.write_text(text + "// drift\n")
            self.assertEqual(gen.main(["--check", "--presets", str(base), "--out", str(out)]), 1)

    def test_validation_rejects_bad_files(self):
        cases = [
            ("duplicate name", lambda p: write_preset(p, name="WARM PAD")),
            ("bad macro range", lambda p: write_preset(p, name="X", macros={**MACROS, "tone": 1.01})),
            ("negative macro", lambda p: write_preset(p, name="X", macros={**MACROS, "tone": -0.1})),
            ("bad variant", lambda p: write_preset(p, name="X", engine="keys", variant=3)),
            ("pad variant", lambda p: write_preset(p, name="X", engine="pad", variant=1)),
            ("bad engine", lambda p: write_preset(p, name="X", engine="drums")),
            ("lowercase name", lambda p: write_preset(p, name="warm pad")),
            ("long name", lambda p: write_preset(p, name="A" * 17)),
            ("bad name char", lambda p: write_preset(p, name="BAD!")),
            ("unknown field", lambda p: write_preset(p, name="X", extra=1)),
            ("missing macro", lambda p: write_preset(p, name="X", macros={"tone": 0.5})),
            ("bad dry", lambda p: write_preset(p, name="X", dry="yes")),
            ("engine dir mismatch", lambda p: write_preset(p, name="X", engine="keys")),
        ]
        for label, mutate in cases:
            with self.subTest(label=label), tempfile.TemporaryDirectory() as td:
                base = Path(td) / "presets"
                make_tree(base)
                if label == "engine dir mismatch":
                    write_preset(base / "pad" / "wrong.json", name="WRONG ENGINE", engine="keys")
                else:
                    mutate(base / "custom" / "bad.json")
                with self.assertRaises(gen.PresetError):
                    gen.build(base)

    def test_check_rejects_stale_output(self):
        with tempfile.TemporaryDirectory() as td:
            out = Path(td) / "out.blood"
            self.assertEqual(gen.main(["--write", "--out", str(out)]), 0)
            self.assertEqual(gen.main(["--check", "--out", str(out)]), 0)
            out.write_text("stale\n")
            self.assertEqual(gen.main(["--check", "--out", str(out)]), 1)


if __name__ == "__main__":
    unittest.main()
