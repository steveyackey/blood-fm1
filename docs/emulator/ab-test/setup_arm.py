#!/usr/bin/env python3
"""Per-arm setup hook for runner.py.

Usage: setup_arm.py --work-dir DIR --arm a|b --fm1 /path/to/fm1
- Both arms: skill is copied by runner to .claude/skills/fm1/SKILL.md.
- Arm A: no MCP project config; fm1 is on PATH (runner adds the tools dir).
- Arm B: writes opencode.jsonc with the local fm1 MCP server (codemode false)
  and no fm1 on PATH (runner strips it). Also asks opencode to load the
  project-local skill directory explicitly.
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--work-dir", required=True)
    ap.add_argument("--arm", required=True, choices=["a", "b"])
    ap.add_argument("--fm1", default="")
    args = ap.parse_args()
    work = Path(args.work_dir)
    cfg = work / "opencode.jsonc"
    if args.arm == "b":
        fm1 = args.fm1 or "fm1"
        doc = {
            "$schema": "https://opencode.ai/config.json",
            "mcp": {
                "servers": {
                    "fm1": {
                        "type": "local",
                        "command": [fm1, "mcp"],
                        "codemode": False,
                        "timeout": {"startup": 120000, "execution": 120000},
                    }
                }
            },
        }
        cfg.write_text(json.dumps(doc, indent=2) + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
