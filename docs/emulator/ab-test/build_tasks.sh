#!/usr/bin/env bash
# Build all A/B test firmware images into build/ab/<id>/fw.bin.
# Run from anywhere; it changes to the workspace root first.
# Usage: docs/emulator/ab-test/build_tasks.sh [--verify]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$ROOT"

build_one() {
  local id="$1"
  local entry="$2"
  local out="build/ab/$id"
  echo "== building $id ($entry) -> $out"
  nix develop -c bash -lc "blood run emulator.main -- fw build $entry --out $out"
}

build_one crash_null firmware.ab.crash_null.entry
build_one misaligned firmware.ab.misaligned.entry
build_one overwrite firmware.ab.overwrite.entry
build_one endless_loop firmware.ab.endless_loop.entry
build_one wrong_branch firmware.ab.wrong_branch.entry
build_one no_bug firmware.ab.no_bug.entry
build_one practice_wrong_offset firmware.ab.practice_wrong_offset.entry

if [[ "${1:-}" == "--verify" ]]; then
  echo "== verifying binary hashes against answers.json"
  python3 - "$ROOT" <<'PY'
import hashlib, json, pathlib, sys
root = pathlib.Path(sys.argv[1])
for key, path in [("answers.json", root / "docs/emulator/ab-test/answers.json"),
                  ("practice/answers.json", root / "docs/emulator/ab-test/practice/answers.json")]:
    doc = json.loads(path.read_text())
    for task_id, task in doc["tasks"].items():
        expected = task["firmware"]["bin_sha256"]
        binary = root / "build/ab" / task_id / "fw.bin"
        actual = hashlib.sha256(binary.read_bytes()).hexdigest()
        ok = actual == expected
        print(f"{'ok' if ok else 'MISMATCH'} {key} {task_id} {actual}")
        if not ok:
            raise SystemExit(1)
PY
fi
