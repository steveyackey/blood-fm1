#!/usr/bin/env python3
"""Mark A/B test answers and compute the pre-registered decision.

This script never runs an agent or spends tokens.  It has two jobs:

1. ``evaluate_answer`` / ``evaluate_answer_file``: mark one ``answer.json``
   against ``answers.json`` (or ``practice/answers.json``).
2. ``--runs-dir`` or ``--table``: aggregate runner metadata, print the five
   measures from docs/emulator/agent-api.md, and apply rules 1-3 (including
   the zero-solved tie clause).

Usage:
    python3 score.py --answers answers.json --answer answer.json --task crash_null
    python3 score.py --answers answers.json --runs-dir runs
    python3 score.py --answers answers.json --table runs/run_table.csv
"""

from __future__ import annotations

import argparse
import csv
import json
import math
import sys
from pathlib import Path
from typing import Any

HERE = Path(__file__).resolve().parent
DEFAULT_ANSWERS = HERE / "answers.json"
DEFAULT_RUNS_DIR = HERE / "runs"
DEFAULT_TABLE = HERE / "run_table.csv"

# Fixed before the first paid run (see README.md, "Scoring rules").
RULE1_SOLVED_LEAD = 6
RULE2_RELATIVE_REDUCTION = 0.20
EXPECTED_TEST_RUNS_PER_ARM = 30


def parse_hex32(value: Any) -> int:
    """Parse a 32-bit hex/dec answer and compare modulo 2**32."""
    if isinstance(value, bool):
        raise ValueError("boolean is not a hex32 value")
    if isinstance(value, int):
        return value & 0xFFFFFFFF
    if not isinstance(value, str):
        raise ValueError(f"not a hex32 string or integer: {value!r}")
    text = value.strip().replace("_", "")
    if not text:
        raise ValueError("empty hex32 value")
    if text.lower().startswith("0x"):
        parsed = int(text, 16)
    elif any(ch in "abcdefABCDEF" for ch in text):
        # Be forgiving about a missing 0x only when it is unambiguous hex.
        parsed = int(text, 16)
    else:
        parsed = int(text, 10)
    return parsed & 0xFFFFFFFF


def normalize_value(kind: str, value: Any) -> Any:
    if kind == "hex32":
        return parse_hex32(value)
    if kind == "bool":
        if not isinstance(value, bool):
            raise ValueError(f"not a JSON boolean: {value!r}")
        return value
    raise ValueError(f"unknown answer field kind {kind!r}")


def load_answers(path: Path | str) -> dict[str, Any]:
    with open(path, "r", encoding="utf-8") as fh:
        return json.load(fh)


def evaluate_answer(answer_obj: Any, task_id: str, answers_doc: dict[str, Any]) -> dict[str, Any]:
    """Return solved/wrong/missing plus per-field detail for one answer."""
    if not isinstance(answer_obj, dict):
        return {"status": "missing", "solved": False, "detail": "answer.json is not a JSON object"}
    try:
        task = answers_doc["tasks"][task_id]
        required = task["required_fields"]
    except KeyError:
        return {"status": "missing", "solved": False, "detail": f"no answer key for task {task_id!r}"}

    field_results: dict[str, Any] = {}
    all_ok = True
    any_present = False
    for field, spec in required.items():
        kind = spec["kind"]
        expected = normalize_value(kind, spec["value"])
        if field not in answer_obj:
            field_results[field] = {"ok": False, "why": "missing"}
            all_ok = False
            continue
        any_present = True
        try:
            got = normalize_value(kind, answer_obj[field])
        except (TypeError, ValueError) as exc:
            field_results[field] = {"ok": False, "why": str(exc), "raw": answer_obj[field]}
            all_ok = False
            continue
        ok = got == expected
        field_results[field] = {"ok": ok}
        if not ok:
            all_ok = False
    if not any_present:
        return {"status": "missing", "solved": False, "detail": "answer.json has none of the required fields", "fields": field_results}
    return {
        "status": "solved" if all_ok else "wrong",
        "solved": all_ok,
        "fields": field_results,
    }


def evaluate_answer_file(answer_path: Path | str, task_id: str, answers_doc: dict[str, Any]) -> dict[str, Any]:
    path = Path(answer_path)
    if not path.is_file():
        return {"status": "missing", "solved": False, "detail": "answer.json not found"}
    try:
        with open(path, "r", encoding="utf-8") as fh:
            obj = json.load(fh)
    except (OSError, json.JSONDecodeError) as exc:
        return {"status": "missing", "solved": False, "detail": f"invalid answer.json: {exc}"}
    return evaluate_answer(obj, task_id, answers_doc)


# ---------------------------------------------------------------------------
# Aggregation and the fixed decision rules.


def _collect_from_runs_dir(runs_dir: Path, answers_doc: dict[str, Any]) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    for meta_path in sorted(runs_dir.glob("**/meta.json")):
        try:
            with open(meta_path, "r", encoding="utf-8") as fh:
                meta = json.load(fh)
        except (OSError, json.JSONDecodeError):
            continue
        run_dir = meta_path.parent
        task = meta.get("task", "")
        if meta.get("phase") == "pilot" or meta.get("practice"):
            continue
        answer_path = run_dir / "answer.json"
        evaluation = evaluate_answer_file(answer_path, task, answers_doc)
        usage = meta.get("usage", {}) if isinstance(meta.get("usage"), dict) else {}
        rows.append({
            "run_id": meta.get("run_id", run_dir.name),
            "phase": meta.get("phase", "test"),
            "order": meta.get("order", ""),
            "arm": str(meta.get("arm", "")).lower(),
            "task": task,
            "repeat": meta.get("repeat", ""),
            "duration_s": meta.get("duration_s", ""),
            "status": evaluation["status"],
            "solved": 1 if evaluation["solved"] else 0,
            "wrong": 1 if evaluation["status"] == "wrong" else 0,
            "missing": 1 if evaluation["status"] == "missing" else 0,
            "input_tokens": usage.get("input_tokens", 0),
            "output_tokens": usage.get("output_tokens", 0),
            "cached_tokens": usage.get("cached_tokens", 0),
            "total_tokens": usage.get("total_tokens", 0),
            "calls": usage.get("calls", 0),
            "error_calls": usage.get("error_calls", 0),
            "answer_path": str(answer_path),
            "log_path": str(meta.get("log_path", "")),
        })
    return rows


def _collect_from_table(table_path: Path) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    with open(table_path, "r", encoding="utf-8", newline="") as fh:
        for row in csv.DictReader(fh):
            if str(row.get("phase", "test")).lower() == "pilot":
                continue
            if str(row.get("arm", "")).lower() not in ("a", "b"):
                continue
            def num(key: str) -> float:
                raw = row.get(key, "")
                if raw is None or str(raw).strip() == "":
                    return 0.0
                try:
                    return float(raw)
                except ValueError:
                    return 0.0
            status = str(row.get("status", "missing"))
            solved = int(num("solved")) or (1 if status == "solved" else 0)
            rows.append({
                "run_id": row.get("run_id", ""),
                "phase": row.get("phase", "test"),
                "order": row.get("order", ""),
                "arm": str(row.get("arm", "")).lower(),
                "task": row.get("task", ""),
                "repeat": row.get("repeat", ""),
                "duration_s": num("duration_s"),
                "status": status,
                "solved": solved,
                "wrong": int(num("wrong")) or (1 if status == "wrong" else 0),
                "missing": int(num("missing")) or (1 if status == "missing" else 0),
                "input_tokens": num("input_tokens"),
                "output_tokens": num("output_tokens"),
                "cached_tokens": num("cached_tokens"),
                "total_tokens": num("total_tokens"),
                "calls": num("calls"),
                "error_calls": num("error_calls"),
            })
    return rows


def summarize_arm(rows: list[dict[str, Any]], arm: str) -> dict[str, Any]:
    mine = [r for r in rows if r["arm"] == arm]
    solved = sum(1 for r in mine if r["status"] == "solved")
    wrong = sum(1 for r in mine if r["status"] == "wrong")
    missing = sum(1 for r in mine if r["status"] == "missing")
    total_tokens = sum(float(r.get("total_tokens", 0) or 0) for r in mine)
    input_tokens = sum(float(r.get("input_tokens", 0) or 0) for r in mine)
    output_tokens = sum(float(r.get("output_tokens", 0) or 0) for r in mine)
    cached_tokens = sum(float(r.get("cached_tokens", 0) or 0) for r in mine)
    calls = sum(float(r.get("calls", 0) or 0) for r in mine)
    error_calls = sum(float(r.get("error_calls", 0) or 0) for r in mine)
    solved_times = [float(r.get("duration_s", 0) or 0) for r in mine if r["status"] == "solved"]
    tokens_per_solved = (total_tokens / solved) if solved > 0 else math.inf
    time_per_solved = (sum(solved_times) / solved) if solved > 0 else math.inf
    return {
        "runs": len(mine),
        "solved": solved,
        "wrong": wrong,
        "missing": missing,
        "total_tokens": total_tokens,
        "input_tokens": input_tokens,
        "output_tokens": output_tokens,
        "cached_tokens": cached_tokens,
        "tokens_per_solved": tokens_per_solved,
        "calls": calls,
        "error_calls": error_calls,
        "time_per_solved_s": time_per_solved,
    }


def decide(summary_a: dict[str, Any], summary_b: dict[str, Any]) -> dict[str, Any]:
    """Apply the decision rules fixed before the first paid run."""
    sa = int(summary_a["solved"])
    sb = int(summary_b["solved"])
    if abs(sa - sb) >= RULE1_SOLVED_LEAD:
        winner = "a" if sa > sb else "b"
        return {
            "winner": winner,
            "rule": 1,
            "reason": f"rule 1: solved lead {abs(sa - sb)} >= {RULE1_SOLVED_LEAD} ({sa} vs {sb})",
        }
    if sa == 0 and sb == 0:
        return {
            "winner": "a",
            "rule": 3,
            "reason": "rule 3 tie: both arms solved 0 tasks; rule 2 tokens per solved is undefined; tie goes to A",
        }
    if sa == 0 or sb == 0:
        winner = "a" if sa > 0 else "b"
        return {
            "winner": winner,
            "rule": 2,
            "reason": (
                "rule 2: one arm solved 0 tasks (tokens per solved undefined/infinite); "
                f"the arm with solved tasks ({winner.upper()}) wins"
            ),
        }
    tps_a = float(summary_a["tokens_per_solved"])
    tps_b = float(summary_b["tokens_per_solved"])
    if tps_a <= tps_b * (1.0 - RULE2_RELATIVE_REDUCTION):
        return {
            "winner": "a",
            "rule": 2,
            "reason": f"rule 2: A uses {tps_a:.1f} vs B {tps_b:.1f} tokens per solved (>=20% fewer)",
        }
    if tps_b <= tps_a * (1.0 - RULE2_RELATIVE_REDUCTION):
        return {
            "winner": "b",
            "rule": 2,
            "reason": f"rule 2: B uses {tps_b:.1f} vs A {tps_a:.1f} tokens per solved (>=20% fewer)",
        }
    return {
        "winner": "a",
        "rule": 3,
        "reason": (
            f"rule 3 tie: solved {sa} vs {sb}; tokens per solved {tps_a:.1f} vs {tps_b:.1f} "
            "(neither at least 20% fewer); tie goes to A"
        ),
    }


def aggregate(rows: list[dict[str, Any]]) -> dict[str, Any]:
    test_rows = [r for r in rows if str(r.get("phase", "test")).lower() == "test"]
    sa = summarize_arm(test_rows, "a")
    sb = summarize_arm(test_rows, "b")
    decision = decide(sa, sb)
    warnings: list[str] = []
    for arm, summary in (("a", sa), ("b", sb)):
        if int(summary["runs"]) != EXPECTED_TEST_RUNS_PER_ARM:
            warnings.append(
                f"arm {arm.upper()} has {summary['runs']} test runs, expected {EXPECTED_TEST_RUNS_PER_ARM}"
            )
    return {
        "schema_version": 1,
        "arms": {"a": sa, "b": sb},
        "decision": decision,
        "warnings": warnings,
    }


def format_report(result: dict[str, Any]) -> str:
    lines: list[str] = []
    lines.append("arm  runs solved wrong missing   total_tokens  tokens/solved  cached_tokens  calls  error_calls  time/solved")
    for arm in ("a", "b"):
        s = result["arms"][arm]
        tps = "inf" if math.isinf(float(s["tokens_per_solved"])) else f"{s['tokens_per_solved']:.1f}"
        tps_time = "inf" if math.isinf(float(s["time_per_solved_s"])) else f"{s['time_per_solved_s']:.1f}s"
        lines.append(
            f"{arm.upper():<4} {int(s['runs']):>4} {int(s['solved']):>6} {int(s['wrong']):>5} "
            f"{int(s['missing']):>7} {int(s['total_tokens']):>15} {tps:>14} "
            f"{int(s['cached_tokens']):>13} {int(s['calls']):>6} {int(s['error_calls']):>12} {tps_time:>12}"
        )
    d = result["decision"]
    lines.append(f"decision: {d['winner'].upper()} (rule {d['rule']}): {d['reason']}")
    for warning in result.get("warnings", []):
        lines.append(f"warning: {warning}")
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--answers", default=str(DEFAULT_ANSWERS), help="answer key JSON (answers.json or practice/answers.json)")
    parser.add_argument("--answer", help="one answer.json to evaluate")
    parser.add_argument("--task", help="task id for --answer")
    parser.add_argument("--runs-dir", help="runner output directory with <run>/meta.json and answer.json")
    parser.add_argument("--table", help="runner run_table.csv")
    parser.add_argument("--json", action="store_true", help="print JSON instead of the table")
    args = parser.parse_args(argv)

    answers_doc = load_answers(args.answers)
    if args.answer:
        if not args.task:
            parser.error("--answer needs --task")
        result = evaluate_answer_file(args.answer, args.task, answers_doc)
        print(json.dumps(result, indent=2))
        return 0 if result.get("solved") else 1

    if args.runs_dir:
        rows = _collect_from_runs_dir(Path(args.runs_dir), answers_doc)
    elif args.table:
        rows = _collect_from_table(Path(args.table))
    else:
        parser.error("choose one of --answer, --runs-dir or --table")
    result = aggregate(rows)
    if args.json:
        print(json.dumps(result, indent=2))
    else:
        print(format_report(result))
    return 0


if __name__ == "__main__":
    sys.exit(main())
