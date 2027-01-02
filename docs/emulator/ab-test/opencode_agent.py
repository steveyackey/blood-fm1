#!/usr/bin/env python3
"""Agent adapter for the A/B runner: runs opencode in a fresh HOME/sandbox.

Invoked by runner.py via --agent-cmd, e.g.:
  python3 opencode_agent.py --prompt-file {prompt_file} --work-dir {work_dir} \
    --run-home {run_home} --model {model} --agent {agent} \
    --home-template /tmp/fm1-ab-home-template --deny /path/to/repo

It prepares a fresh isolated HOME from --home-template (which holds imported
OpenCode credentials), writes a minimal config, runs
`opencode run --standalone --model ... --format json` under macOS sandbox-exec
denying the repo path and template, parses token/tool-call usage from the
JSON event stream into work_dir/usage.json, and cleans up the HOME.
"""
from __future__ import annotations

import argparse
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
from pathlib import Path


def parse_usage(stdout: str) -> dict:
    input_tokens = 0
    output_tokens = 0
    reasoning_tokens = 0
    cached_tokens = 0
    calls = 0
    error_calls = 0
    steps = 0
    for line in stdout.splitlines():
        line = line.strip()
        if not line.startswith("{"):
            continue
        try:
            event = json.loads(line)
        except json.JSONDecodeError:
            continue
        kind = event.get("type")
        part = event.get("part") or {}
        if kind == "step_finish":
            steps += 1
            tokens = part.get("tokens") or {}
            input_tokens += int(tokens.get("input") or 0)
            output_tokens += int(tokens.get("output") or 0)
            reasoning_tokens += int(tokens.get("reasoning") or 0)
            cache = tokens.get("cache") or {}
            cached_tokens += int(cache.get("read") or 0)
        elif kind == "tool_use":
            calls += 1
            state = part.get("state") or {}
            status = state.get("status")
            if status and status != "completed":
                error_calls += 1
            if state.get("error"):
                error_calls += 1
    return {
        "input_tokens": input_tokens,
        "output_tokens": output_tokens,
        "cached_tokens": cached_tokens,
        "total_tokens": input_tokens + output_tokens,
        "calls": calls,
        "error_calls": error_calls,
        "reasoning_tokens": reasoning_tokens,
        "steps": steps,
    }


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--prompt-file", required=True)
    ap.add_argument("--work-dir", required=True)
    ap.add_argument("--run-home", required=True)
    ap.add_argument("--model", default="opencode-go/deepseek-v4.1-flash")
    ap.add_argument("--agent", default="")
    ap.add_argument("--home-template", required=True)
    ap.add_argument("--deny", action="append", default=[])
    ap.add_argument("--timeout", type=int, default=590)
    ap.add_argument("--keep-home", action="store_true")
    args = ap.parse_args()

    work_dir = Path(args.work_dir).resolve()
    run_home = Path(args.run_home).resolve()
    template = Path(args.home_template).resolve()
    prompt = Path(args.prompt_file).read_text(encoding="utf-8")

    # Seed a fresh HOME from the template (credentials + minimal config).
    if run_home.exists():
        shutil.rmtree(run_home)
    run_home.mkdir(parents=True)
    if template.is_dir():
        for entry in template.iterdir():
            dst = run_home / entry.name
            if entry.is_dir():
                shutil.copytree(entry, dst)
            else:
                shutil.copy2(entry, dst)

    # Minimal global config; project opencode.jsonc (B arm) supplies MCP.
    cfg_dir = run_home / ".config" / "opencode"
    cfg_dir.mkdir(parents=True, exist_ok=True)
    (cfg_dir / "opencode.jsonc").write_text(
        json.dumps(
            {
                "$schema": "https://opencode.ai/config.json",
                "model": args.model,
            },
            indent=2,
        )
        + "\n",
        encoding="utf-8",
    )

    # Sandbox: allow everything except reading/writing the repo, the template
    # HOME and any caller-specified secret paths.
    deny_paths = [str(template)]
    for item in args.deny:
        if item:
            deny_paths.append(str(Path(item).resolve()))
    rules = ["(version 1)", "(allow default)"]
    for p in deny_paths:
        esc = p.replace("\\", "\\\\").replace('"', '\\"')
        rules.append(f'(deny file-read* file-write* (subpath "{esc}"))')
    profile = "\n".join(rules) + "\n"
    profile_path = run_home / "sandbox.sb"
    profile_path.write_text(profile, encoding="utf-8")

    argv = [
        "sandbox-exec",
        "-f",
        str(profile_path),
        "opencode",
        "run",
        "--standalone",
        "--model",
        args.model,
        "--auto",
        "--format",
        "json",
    ]
    if args.agent:
        argv += ["--agent", args.agent]
    argv.append(prompt)

    env = {
        "HOME": str(run_home),
        "PATH": os.environ.get("PATH", "/usr/bin:/bin:/usr/sbin:/sbin"),
        "TERM": "dumb",
        "LANG": os.environ.get("LANG", "en_US.UTF-8"),
        "TMPDIR": os.environ.get("TMPDIR", "/tmp"),
        "XDG_CONFIG_HOME": str(run_home / ".config"),
        "XDG_DATA_HOME": str(run_home / ".local" / "share"),
        "XDG_STATE_HOME": str(run_home / ".local" / "state"),
        "XDG_CACHE_HOME": str(run_home / ".cache"),
    }

    stdout = ""
    stderr = ""
    code = 1
    timed_out = False
    proc = subprocess.Popen(
        argv,
        cwd=str(work_dir),
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        errors="replace",
        start_new_session=True,
    )
    try:
        stdout, stderr = proc.communicate(timeout=args.timeout)
        code = proc.returncode
    except subprocess.TimeoutExpired:
        timed_out = True
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        stdout, stderr = proc.communicate()
        code = 124
    usage = parse_usage(stdout)
    usage["timed_out"] = timed_out
    (work_dir / "usage.json").write_text(json.dumps(usage, indent=2) + "\n", encoding="utf-8")

    sys.stdout.write(stdout)
    if stderr:
        sys.stderr.write(stderr)
    if not args.keep_home:
        shutil.rmtree(run_home, ignore_errors=True)
    return code


if __name__ == "__main__":
    sys.exit(main())
