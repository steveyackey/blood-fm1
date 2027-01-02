#!/bin/sh
# Firmware safety check for the generic `sound` package.
#
# Builds `lofi.probe_sound.entry` (sound.Engine init/macros/events/pad/keys/
# grain/bed rendering in 128-frame blocks as 64-frame halves) and the existing
# `fw.demo_sound_pad.entry` with the pi32v2 firmware toolchain, verifies that
# the linked ELFs have no double/soft-float helpers, no std.f32 helpers and no
# allocator/export-exit symbols, then runs the probe in the emulator and reads
# its 24-bit PCM checksums from RAM at 0x01C5F000.
#
# Usage (inside `nix develop`):
#   FM1=/tmp/fm1-sound sh sound/check_fw_symbols.sh
#   FM1=/tmp/fm1-usb   OUT=build/sound/fw_probe sh sound/check_fw_symbols.sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

FM1=${FM1:-/tmp/fm1-sound}
OUT=${OUT:-$ROOT/build/sound/fw_probe}

if [ ! -x "$FM1" ]; then
    echo "FAIL fm1 binary not found or not executable: $FM1 (set FM1=...)" >&2
    exit 2
fi

NM=""
if [ -n "${FM1_PI32V2_LLVM:-}" ] && [ -x "$FM1_PI32V2_LLVM/bin/pi32v2-nm" ]; then
    NM="$FM1_PI32V2_LLVM/bin/pi32v2-nm"
elif command -v pi32v2-nm >/dev/null 2>&1; then
    NM=$(command -v pi32v2-nm)
fi
if [ -z "$NM" ]; then
    echo "FAIL pi32v2-nm not found (run inside nix develop)" >&2
    exit 2
fi

mkdir -p "$OUT"

# Double/soft-float arithmetic/conversion helpers and std.f32 libm bridges.
BAD_FLOAT='__adddf3|__subdf3|__muldf3|__divdf3|__negdf2|__addsf3|__subsf3|__mulsf3|__divsf3|__cmpsf2|__eqsf2|__nesf2|__lesf2|__ltsf2|__gesf2|__gtsf2|__extendsfdf2|__truncdfsf2|__fix[a-z0-9]+|__float[a-z0-9]+|__extend[a-z0-9]+|__trunc[a-z0-9]+|std\.f32'
# Allocator entry points and runtime cleanup paths that would only be linked
# if an allocation/drop path existed (real firmware entries loop forever).
BAD_ALLOC=' (malloc|calloc|realloc|free|__blood_wasm_alloc|__blood_wasm_free|__blood_arena_foreign_exit|__blood_arena_restore)$'

check_elf() {
    elf=$1
    syms=$2
    name=$3
    "$NM" -S "$elf" > "$syms"
    if grep -E "$BAD_FLOAT" "$syms" | grep -q .; then
        echo "FAIL $name links double/soft-float or std.f32 helpers:" >&2
        grep -E "$BAD_FLOAT" "$syms" | head -20 >&2
        exit 1
    fi
    if grep -E "$BAD_ALLOC" "$syms" | grep -q .; then
        echo "FAIL $name links allocator/cleanup symbols:" >&2
        grep -E "$BAD_ALLOC" "$syms" | head -20 >&2
        exit 1
    fi
    echo "  $name: no double/soft-float helpers, no std.f32 helpers, no allocator symbols"
}

echo "== build + symbol check: lofi.probe_sound.entry =="
PROBE="$OUT/probe_sound"
"$FM1" fw build lofi.probe_sound.entry --out "$PROBE" --fwsc --quiet
check_elf "$PROBE/fw.elf" "$PROBE/syms.txt" "lofi.probe_sound.elf"

echo "== build + symbol check: fw.demo_sound_pad.entry =="
DEMO="$OUT/demo_sound_pad"
"$FM1" fw build fw.demo_sound_pad.entry --out "$DEMO" --quiet
check_elf "$DEMO/fw.elf" "$DEMO/syms.txt" "fw.demo_sound_pad.elf"

echo "== run probe in emulator and read checksums =="
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
(
    cd "$WORK"
    "$FM1" open "$PROBE/fw.fwsc" --session psound --json >/dev/null
    "$FM1" run --session psound --ms 200 --json > "$OUT/run.json"
    "$FM1" memory --session psound --addr 0x01C5F000 --len 32 --json > "$OUT/mem.json"
)
python3 - "$OUT/mem.json" <<'PY'
import json, struct, sys
raw = json.load(open(sys.argv[1]))["bytes"].split()
b = bytes(int(x, 16) for x in raw)
magic, done, frames, c0, c1, c2, c3, voices = struct.unpack("<8I", b)
assert magic == 0x534E4450, "bad magic %08x" % magic
assert done == 1, "probe did not finish"
assert frames == 3840, "unexpected frame count %d" % frames
assert c0 != 0 and c1 != 0 and c2 != 0 and c3 != 0, "zero stage checksum"
print("  probe ran: frames=%d pad=%08x keys=%08x grain=%08x bed=%08x active_voices=%d"
      % (frames, c0, c1, c2, c3, voices))
PY
echo "PASS sound firmware symbols and probe"
