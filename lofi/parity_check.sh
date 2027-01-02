#!/bin/sh
# Build the lofi firmware, run a scripted note sequence on the emulator, render
# the same block script on the host, and compare the two WAV files byte for byte.
#
# Run inside the dev shell (fm1 and blood on PATH), or set FM1/BLOOD:
#   sh lofi/parity_check.sh
# The firmware is built into build/lofi/fw; outputs are
# build/lofi/lofi_device_parity.wav and build/lofi/lofi_host_parity.wav.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

FM1=${FM1:-fm1}
BLOOD=${BLOOD:-blood}
OUT=${OUT:-build/lofi}
SESSION=${SESSION:-lofi_parity}
RUN_MS=${RUN_MS:-300}

if [ "${SKIP_BUILD:-0}" != "1" ]; then
    "$FM1" fw build lofi.main.entry --out "$OUT/fw" --fwsc --quiet
fi

rm -rf ".fm1/$SESSION"
"$FM1" open "$OUT/fw/fw.fwsc" --session "$SESSION" --json >/dev/null
# Event at block 0 is held from boot; schedule it first so the measured audio
# enable cycle includes the same initial-voice work as the parity run.
"$FM1" input --session "$SESSION" "0:C4" --json >/dev/null
"$FM1" run --session "$SESSION" --ms 10 --json >/dev/null
"$FM1" memory --session "$SESSION" --addr 0x01C55410 --len 4 --json > "$OUT/parity_enable.json"

# Compute emulator milliseconds for block events from the enable cycle:
# block b >= 2 renders at enable + (b-1)*T; schedule inputs halfway between
# block b-1 and block b renders. T = 128 * 544 / 24 MHz * 240 MHz = 696320.
EVENTS=$(python3 - "$OUT/parity_enable.json" <<'PY'
import json, sys
raw = json.load(open(sys.argv[1]))
C = int.from_bytes(bytes(int(x, 16) for x in raw["bytes"].split()), "little")
T = 696320          # compat-240 cycles per 128-frame half
DIV = 240000        # cycles per guest ms
events = [(24, "F3"), (48, "C4^"), (56, "F3^"), (64, "E4"), (80, "E4^")]
print("C_ENABLE=%d" % C)
for block, key in events:
    ms = (C + (block - 1.5) * T) // DIV
    print("%d:%s" % (int(ms), key))
PY
)
echo "$EVENTS" | head -1
set -- $(echo "$EVENTS" | grep -v '^C_ENABLE=')
"$FM1" input --session "$SESSION" "$@" --json >/dev/null

"$FM1" run --session "$SESSION" --ms "$RUN_MS" --json >/dev/null
"$FM1" audio --session "$SESSION" --wav "$OUT/lofi_device_parity.wav" --json > "$OUT/parity_device_audio.json"
BLOCKS=$(python3 - "$OUT/parity_device_audio.json" <<'PY'
import json, sys
a = json.load(open(sys.argv[1]))
print(a["wav_frames"] // 128)
PY
)
"$BLOOD" run lofi_render.main -- --out "$OUT" --name lofi_host_parity --blocks "$BLOCKS" >/dev/null 2>&1
if cmp "$OUT/lofi_device_parity.wav" "$OUT/lofi_host_parity.wav" >/dev/null; then
    echo "parity OK: $BLOCKS blocks, byte-identical WAV"
    shasum -a 256 "$OUT/lofi_device_parity.wav" "$OUT/lofi_host_parity.wav"
else
    echo "parity FAILED: WAV files differ" >&2
    cmp -l "$OUT/lofi_device_parity.wav" "$OUT/lofi_host_parity.wav" | head -5 >&2
    exit 1
fi
