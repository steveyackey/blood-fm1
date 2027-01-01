#!/usr/bin/env python3
"""Skeleton runner for the step 2b A/B test (agent-api.md, "A/B test").

SAFETY: without ``--execute`` this script only prints the plan and exits; it
never starts an agent or spends API budget.  The real run needs Steve's
go-ahead on cost.  Do not run ``--execute`` from this setup task.

Design:
  * 6 tasks x 2 arms x 5 repeats = 60 test runs; practice/pilot is 1 task x
    2 arms x 2 repeats = 4 runs, counted separately.
  * Order is shuffled with the committed fixed seed (ORDER_SEED below), so
    reruns of the harness produce the same order.
  * Every run gets a fresh directory and a fresh agent session directory.
  * Prompts are identical across arms.  Arm A gets an isolated copy of the
    fm1 CLI plus the CLI skill; arm B gets an isolated opencode.jsonc pointing
    at `fm1 mcp` plus the MCP skill (with tool names in place of commands) and
    no fm1 on PATH.
  * The agent must not be able to read the repository (source, answers.json,
    tests).  The work directory is created outside the repository, and this
    skeleton copies only firmware.bin, the prompt, the arm's skill and tool
    binaries into it.  Real runs MUST use a sandbox/container (or a separate
    unprivileged user with the repo unmounted/unreadable) because cwd alone
    is not isolation; see README.md "Run protocol".

Agent adapter contract:
  * ``--agent-cmd`` is a shell-free argv template string with placeholders
    {prompt_file}, {work_dir}, {run_home}, {model}, {agent}.
  * The agent is run with cwd=work_dir and a timeout (default 600 s).
  * It writes answer.json in work_dir.
  * Optional adapter metadata: if the wrapper writes work_dir/usage.json
    with input_tokens, output_tokens, cached_tokens, total_tokens, calls and
    error_calls, this script records those measures; otherwise they are 0
    and should be wired to the agent's real usage source before the paid run.
  * Optional ``--arm-setup-hook`` is a command run before each session with
    {work_dir}, {run_home}, {arm}, {fm1_bin}, {skill_file} placeholders; use
    it to install the arm's config (opencode.jsonc, skill) without changing
    the prompts.
"""

from __future__ import annotations

import argparse
import csv
import datetime as dt
import json
import os
import random
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from typing import Any

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
DEFAULT_TASKS = HERE / "tasks.json"
DEFAULT_PRACTICE = HERE / "practice" / "task.json"
DEFAULT_ANSWERS = HERE / "answers.json"
DEFAULT_PRACTICE_ANSWERS = HERE / "practice" / "answers.json"
DEFAULT_RUNS_DIR = HERE / "runs"
DEFAULT_TABLE = HERE / "run_table.csv"

# Fixed before the first paid run; committed with the scripts.
ORDER_SEED = 20270101
PILOT_SEED = ORDER_SEED + 1

DEFAULT_TIMEOUT = 600  # 10 minutes per agent session
TEST_REPEATS = 5
PILOT_REPEATS = 2

RUN_TABLE_COLUMNS = [
    "run_id", "phase", "order", "arm", "task", "repeat", "started_at",
    "duration_s", "status", "solved", "wrong", "missing",
    "input_tokens", "output_tokens", "cached_tokens", "total_tokens",
    "calls", "error_calls", "exit_code", "timeout",
    "answer_path", "log_path",
]


def load_json(path: Path) -> Any:
    with open(path, "r", encoding="utf-8") as fh:
        return json.load(fh)


def sha256_file(path: Path) -> str:
    import hashlib
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def load_task_set(args: argparse.Namespace) -> tuple[list[dict[str, Any]], list[dict[str, Any]]]:
    tasks_doc = load_json(Path(args.tasks))
    test_tasks = list(tasks_doc["tasks"])
    practice_task = load_json(Path(args.practice)) if Path(args.practice).is_file() else None
    if args.only_tasks:
        wanted = set(args.only_tasks.split(","))
        test_tasks = [t for t in test_tasks if t["id"] in wanted]
    return test_tasks, ([practice_task] if practice_task else [])


def make_plan(test_tasks: list[dict[str, Any]], practice_tasks: list[dict[str, Any]],
              arms: list[str], phase: str, test_repeats: int, pilot_repeats: int) -> list[dict[str, Any]]:
    plan: list[dict[str, Any]] = []
    if phase in ("pilot", "all"):
        pilot_entries = []
        for task in practice_tasks:
            for arm in arms:
                for rep in range(1, pilot_repeats + 1):
                    pilot_entries.append({
                        "phase": "pilot", "practice": True, "arm": arm,
                        "task": task["id"], "repeat": rep,
                    })
        random.Random(PILOT_SEED).shuffle(pilot_entries)
        plan.extend(pilot_entries)
    if phase in ("test", "all"):
        test_entries = []
        for task in test_tasks:
            for arm in arms:
                for rep in range(1, test_repeats + 1):
                    test_entries.append({
                        "phase": "test", "practice": False, "arm": arm,
                        "task": task["id"], "repeat": rep,
                    })
        random.Random(ORDER_SEED).shuffle(test_entries)
        plan.extend(test_entries)
    for i, entry in enumerate(plan, start=1):
        entry["order"] = i
        entry["run_id"] = f"{entry['phase']}-{i:03d}-{entry['arm']}-{entry['task']}-r{entry['repeat']}"
    return plan


def find_task(task_id: str, tasks: list[dict[str, Any]], practice_task: dict[str, Any] | None) -> dict[str, Any]:
    for task in tasks:
        if task["id"] == task_id:
            return task
    if practice_task is not None and practice_task["id"] == task_id:
        return practice_task
    raise KeyError(task_id)


def check_binary(task: dict[str, Any], answers_doc: dict[str, Any]) -> Path:
    binary = Path(task.get("binary_file", f"build/ab/{task['id']}/fw.bin"))
    if not binary.is_absolute():
        binary = ROOT / binary
    if not binary.is_file():
        raise SystemExit(
            f"missing binary {binary}; run docs/emulator/ab-test/build_tasks.sh (or pass --build) first"
        )
    expected = answers_doc.get("tasks", {}).get(task["id"], {}).get("firmware", {}).get("bin_sha256")
    if expected:
        actual = sha256_file(binary)
        if actual != expected:
            raise SystemExit(
                f"binary hash mismatch for {task['id']}: {binary} has {actual}, answers.json expects {expected}. "
                "Rebuild and re-verify addresses in answers.json before running sessions."
            )
    return binary


def write_run_table(table_path: Path) -> None:
    table_path.parent.mkdir(parents=True, exist_ok=True)
    if not table_path.exists():
        with open(table_path, "w", encoding="utf-8", newline="") as fh:
            csv.DictWriter(fh, fieldnames=RUN_TABLE_COLUMNS).writeheader()


def append_row(table_path: Path, row: dict[str, Any]) -> None:
    with open(table_path, "a", encoding="utf-8", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=RUN_TABLE_COLUMNS)
        writer.writerow({k: row.get(k, "") for k in RUN_TABLE_COLUMNS})


def parse_usage(work_dir: Path) -> dict[str, Any]:
    """Read optional usage.json written by the agent-wrapper adapter.

    Before the paid run, wire this to the agent's actual usage report so
    tokens include tool descriptions and the skill, with cached tokens listed
    separately (see README.md, "What is measured").
    """
    path = work_dir / "usage.json"
    if not path.is_file():
        return {
            "input_tokens": 0, "output_tokens": 0, "cached_tokens": 0,
            "total_tokens": 0, "calls": 0, "error_calls": 0,
        }
    try:
        raw = load_json(path)
    except (OSError, json.JSONDecodeError):
        raw = {}
    def num(key: str) -> int:
        try:
            return int(raw.get(key, 0) or 0)
        except (TypeError, ValueError):
            return 0
    input_tokens = num("input_tokens")
    output_tokens = num("output_tokens")
    cached_tokens = num("cached_tokens")
    total_tokens = num("total_tokens") or (input_tokens + output_tokens)
    return {
        "input_tokens": input_tokens,
        "output_tokens": output_tokens,
        "cached_tokens": cached_tokens,
        "total_tokens": total_tokens,
        "calls": num("calls"),
        "error_calls": num("error_calls"),
    }


def prepare_arm(arm: str, work_dir: Path, run_home: Path, args: argparse.Namespace,
                isolated_fm1: str) -> None:
    """Set up isolated arm inputs without touching the task prompt.

    The actual harness should copy/link the skill and tool binaries into the
    sandbox (or the sandbox image already contains them), and for arm B write
    opencode.jsonc with the local MCP server entry from agent-api.md.  A is
    CLI plus skill with fm1 on PATH and no fm1 server; B is MCP with no fm1
    on PATH and the same recipes rewritten with tool names.
    """
    (work_dir / ".claude" / "skills" / "fm1").mkdir(parents=True, exist_ok=True)
    skill_file = None
    if arm == "a":
        skill_file = Path(args.skill_a) if args.skill_a else None
    else:
        skill_file = Path(args.skill_b) if args.skill_b else None
    if skill_file and skill_file.is_file():
        shutil.copy2(skill_file, work_dir / ".claude" / "skills" / "fm1" / "SKILL.md")
    if args.arm_setup_hook:
        cmd = [
            part.format(
                work_dir=str(work_dir), run_home=str(run_home), arm=arm,
                fm1_bin=isolated_fm1,
                skill_file=str(skill_file or ""),
            )
            for part in shlex.split(args.arm_setup_hook)
        ]
        subprocess.run(cmd, check=True, cwd=str(work_dir))


def invoke_agent(prompt_file: Path, work_dir: Path, run_home: Path, args: argparse.Namespace,
                 arm: str, timeout: int, isolated_fm1: str) -> tuple[int | None, float, str, str, bool]:
    template = args.agent_cmd
    argv = [
        token.format(
            prompt_file=str(prompt_file), work_dir=str(work_dir), run_home=str(run_home),
            model=args.model or "", agent=args.agent or "", arm=arm,
        )
        for token in shlex.split(template)
    ]
    env = dict(os.environ)
    # Make the arm boundary explicit.  A sandbox should enforce this too.
    env["FM1_AB_ARM"] = arm
    if isolated_fm1:
        fm1_dir = Path(isolated_fm1).resolve().parent
        if arm == "a":
            env["PATH"] = f"{fm1_dir}:{env.get('PATH', '')}"
        else:
            # Arm B must not have fm1 on PATH; strip the copied tool dir and
            # any repo result/bin directory that might have been inherited.
            bad = {str(fm1_dir), str((ROOT / "result" / "bin").resolve())}
            parts = [p for p in env.get("PATH", "").split(os.pathsep) if p and str(Path(p).resolve()) not in bad]
            env["PATH"] = os.pathsep.join(parts)
    if args.agent_home:
        env["HOME"] = str(args.agent_home)
    started = time.monotonic()
    timed_out = False
    try:
        proc = subprocess.run(
            argv, cwd=str(work_dir), env=env, timeout=timeout,
            capture_output=True, text=True,
        )
        return proc.returncode, time.monotonic() - started, proc.stdout, proc.stderr, False
    except subprocess.TimeoutExpired as exc:
        stdout = exc.stdout.decode() if isinstance(exc.stdout, bytes) else (exc.stdout or "")
        stderr = exc.stderr.decode() if isinstance(exc.stderr, bytes) else (exc.stderr or "")
        return None, time.monotonic() - started, stdout, stderr, True


def run_one(entry: dict[str, Any], task: dict[str, Any], binary: Path,
            answers_doc: dict[str, Any], args: argparse.Namespace, table_path: Path) -> dict[str, Any]:
    sys.path.insert(0, str(HERE))
    import score  # local module

    runs_dir = Path(args.runs_dir)
    run_dir = runs_dir / entry["phase"] / entry["run_id"]
    if run_dir.exists():
        if not args.overwrite:
            raise SystemExit(f"run directory exists: {run_dir}; use --overwrite or a fresh --runs-dir")
        shutil.rmtree(run_dir)
    run_dir.mkdir(parents=True, exist_ok=True)

    work_root = Path(args.work_root)
    if work_root.resolve().is_relative_to(ROOT.resolve()):
        raise SystemExit("--work-root must be outside the repository so the agent cannot see source/answers")
    work_dir = work_root / entry["phase"] / entry["run_id"] / "work"
    run_home = work_root / entry["phase"] / entry["run_id"] / "home"
    if work_dir.exists():
        shutil.rmtree(work_dir)
    if run_home.exists():
        shutil.rmtree(run_home)
    work_dir.mkdir(parents=True, exist_ok=True)
    run_home.mkdir(parents=True, exist_ok=True)

    shutil.copy2(binary, work_dir / "firmware.bin")
    prompt_text = task["prompt"]
    prompt_file = work_dir / "prompt.md"
    prompt_file.write_text(prompt_text, encoding="utf-8")
    isolated_fm1 = ""
    if args.fm1_bin and Path(args.fm1_bin).is_file():
        tool_dir = work_dir.parent / "tools"
        tool_dir.mkdir(parents=True, exist_ok=True)
        copied = tool_dir / "fm1"
        shutil.copy2(args.fm1_bin, copied)
        copied.chmod(0o755)
        isolated_fm1 = str(copied)
    prepare_arm(entry["arm"], work_dir, run_home, args, isolated_fm1)

    started_at = dt.datetime.now(dt.timezone.utc).isoformat()
    if args.execute:
        exit_code, duration_s, stdout, stderr, timed_out = invoke_agent(
            prompt_file, work_dir, run_home, args, entry["arm"], args.timeout, isolated_fm1
        )
    else:
        exit_code, duration_s, stdout, stderr, timed_out = None, 0.0, "", "", False

    log_path = run_dir / "agent.log"
    log_path.write_text(
        f"$ argv (arm {entry['arm']})\n--- stdout ---\n{stdout}\n--- stderr ---\n{stderr}\n",
        encoding="utf-8",
    )
    answer_src = work_dir / "answer.json"
    answer_dst = run_dir / "answer.json"
    if answer_src.is_file():
        shutil.copy2(answer_src, answer_dst)
    evaluation = score.evaluate_answer_file(answer_dst, entry["task"], answers_doc)
    usage = parse_usage(work_dir)

    status = "timeout" if timed_out else evaluation["status"]
    solved = 1 if (status == "solved") else 0
    wrong = 1 if (status == "wrong") else 0
    missing = 1 if status in ("missing", "timeout") else 0
    meta = {
        "run_id": entry["run_id"],
        "phase": entry["phase"],
        "practice": bool(entry.get("practice")),
        "order": entry["order"],
        "arm": entry["arm"],
        "task": entry["task"],
        "repeat": entry["repeat"],
        "started_at": started_at,
        "duration_s": round(duration_s, 3),
        "status": status,
        "solved": bool(solved),
        "wrong": bool(wrong),
        "missing": bool(missing),
        "usage": usage,
        "exit_code": exit_code,
        "timeout": timed_out,
        "answer_path": str(answer_dst),
        "log_path": str(log_path),
        "model": args.model or "",
        "agent": args.agent or "",
    }
    (run_dir / "meta.json").write_text(json.dumps(meta, indent=2) + "\n", encoding="utf-8")
    row = dict(meta)
    row["solved"] = solved
    row["wrong"] = wrong
    row["missing"] = missing
    row.update(usage)
    append_row(table_path, row)
    print(f"{entry['order']:3d} {entry['run_id']}: {status}")
    return meta


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--execute", action="store_true", help="actually start agent sessions (spends API budget); default only prints the plan")
    parser.add_argument("--phase", choices=["pilot", "test", "all"], default="test")
    parser.add_argument("--arms", default="a,b", help="comma list: a,b")
    parser.add_argument("--only-tasks", default="", help="comma list of test task ids (pilot still uses practice task)")
    parser.add_argument("--repeats", type=int, default=TEST_REPEATS, help="test repeats per task/arm (default 5)")
    parser.add_argument("--pilot-repeats", type=int, default=PILOT_REPEATS, help="pilot repeats per arm (default 2)")
    parser.add_argument("--tasks", default=str(DEFAULT_TASKS))
    parser.add_argument("--practice", default=str(DEFAULT_PRACTICE))
    parser.add_argument("--answers", default=str(DEFAULT_ANSWERS))
    parser.add_argument("--practice-answers", default=str(DEFAULT_PRACTICE_ANSWERS))
    parser.add_argument("--runs-dir", default=str(DEFAULT_RUNS_DIR))
    parser.add_argument("--table", default="", help="run table CSV (default docs/emulator/ab-test/run_table.csv)")
    parser.add_argument("--work-root", default=str(Path(tempfile.gettempdir()) / "fm1-ab-work"))
    parser.add_argument("--build", action="store_true", help="run build_tasks.sh before verifying binaries")
    parser.add_argument("--skip-binary-check", action="store_true")
    parser.add_argument("--overwrite", action="store_true")
    parser.add_argument("--agent-cmd", default="", help="argv template for the agent; placeholders {prompt_file} {work_dir} {run_home} {model} {agent} {arm}")
    parser.add_argument("--arm-setup-hook", default="", help="optional command to install arm config/skill into work_dir")
    parser.add_argument("--fm1-bin", default=str(ROOT / "result" / "bin" / "fm1"))
    parser.add_argument("--skill-a", default="")
    parser.add_argument("--skill-b", default="")
    parser.add_argument("--agent-home", default="", help="optional HOME for the agent; in a sandbox create a fresh HOME with only auth/config")
    parser.add_argument("--model", default="")
    parser.add_argument("--agent", default="")
    parser.add_argument("--timeout", type=int, default=DEFAULT_TIMEOUT)
    args = parser.parse_args(argv)

    arms = [a.strip().lower() for a in args.arms.split(",") if a.strip()]
    if not arms or any(a not in ("a", "b") for a in arms):
        parser.error("--arms must be a comma list of a,b")

    tasks_doc = load_json(Path(args.tasks))
    practice_task = load_json(Path(args.practice)) if Path(args.practice).is_file() else None
    test_tasks, practice_tasks = load_task_set(args)
    plan = make_plan(test_tasks, practice_tasks, arms, args.phase, args.repeats, args.pilot_repeats)

    if not args.execute:
        print(f"# plan only (no sessions started): phase={args.phase}, seed={ORDER_SEED}, runs={len(plan)}")
        print(json.dumps(
            {"order_seed": ORDER_SEED, "pilot_seed": PILOT_SEED, "runs": plan},
            indent=2,
        ))
        return 0

    if not args.agent_cmd:
        raise SystemExit("--execute requires --agent-cmd (argv template for the chosen agent)")
    if args.build:
        subprocess.run(["bash", str(HERE / "build_tasks.sh")], check=True, cwd=str(ROOT))
    if args.fm1_bin and not Path(args.fm1_bin).is_file():
        raise SystemExit(f"fm1 binary not found at {args.fm1_bin}")

    answer_docs = {
        "test": load_json(Path(args.answers)),
        "pilot": load_json(Path(args.practice_answers)),
    }
    # Verify all binaries before starting any paid session.
    for entry in plan:
        task = find_task(entry["task"], test_tasks, practice_task)
        if not args.skip_binary_check:
            binary = check_binary(task, answer_docs[entry["phase"]])
        else:
            binary = ROOT / task["binary_file"]
    runs_dir = Path(args.runs_dir)
    runs_dir.mkdir(parents=True, exist_ok=True)
    (runs_dir / "plan.json").write_text(json.dumps(
        {"order_seed": ORDER_SEED, "pilot_seed": PILOT_SEED, "phase": args.phase,
         "model": args.model, "agent": args.agent, "runs": plan}, indent=2) + "\n",
        encoding="utf-8",
    )
    table_path = Path(args.table) if args.table else DEFAULT_TABLE
    write_run_table(table_path)
    for entry in plan:
        task = find_task(entry["task"], test_tasks, practice_task)
        binary = (ROOT / task["binary_file"]) if args.skip_binary_check else check_binary(task, answer_docs[entry["phase"]])
        run_one(entry, task, binary, answer_docs[entry["phase"]], args, table_path)
    return 0


if __name__ == "__main__":
    sys.exit(main())
