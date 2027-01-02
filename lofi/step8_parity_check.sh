#!/bin/sh
# Step 8 device/host parity: scripted keys and grain sequences (engine
# switches, preset changes, panel notes, MIDI notes, all three keys variants
# and all four grain samples). Builds the firmware, runs each block script on
# the emulator, renders the same script on the host and compares bytes.
#
# Run inside the dev shell or set FM1/BLOOD:
#   sh lofi/step8_parity_check.sh
# Outputs: build/lofi/step8_{keys,grain}_{device,host}_parity.wav
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

FM1=${FM1:-/tmp/fm1-lofi}
BLOOD=${BLOOD:-blood}
OUT=${OUT:-build/lofi}
RUN_MS=${RUN_MS:-520}
SEQ=${SEQ:-all}

if [ "${SKIP_BUILD:-0}" != "1" ]; then
    "$FM1" fw build lofi.main.entry --out "$OUT/fw" --fwsc --quiet
fi

run_one() {
    name=$1
    session="lofi_s8_${name}"
    rm -rf ".fm1/$session"
    "$FM1" open "$OUT/fw/fw.fwsc" --session "$session" --json >/dev/null
    "$FM1" run --session "$session" --ms 10 --json >/dev/null
    "$FM1" memory --session "$session" --addr 0x01C55410 --len 4 --json > "$OUT/s8_${name}_enable.json"
    python3 - "$OUT/s8_${name}_enable.json" "$name" > "$OUT/s8_${name}_plan.txt" <<'PY'
import json, sys
raw = json.load(open(sys.argv[1]))
name = sys.argv[2]
C = int.from_bytes(bytes(int(x, 16) for x in raw["bytes"].split()), "little")
T = 696320
DIV = 240000
def ms(b):
    return int((C + (b - 1.5) * T) // DIV)

key_names = {53: "F3", 55: "G3", 57: "A3", 60: "C4", 62: "D4", 64: "E4",
             65: "F4", 67: "G4", 69: "A4", 72: "C5", 76: "E5", 77: "F5", 79: "G5"}
buttons = {"0": "OCT-", "1": "OCT+", "3": "SEL", "4": "ENV", "5": "LFO",
           "6": "EDIT", "7": "GLO", "8": "HOME", "10": "ARP", "11": "SEQ"}
if name == "keys":
    plan = [
        (4, "button:1", ["buttondown:1"]),
        (8, "on:60", ["key:60"]),
        (24, "off:60", ["keyup:60"]),
        (28, "midi:904064", ["m:904064"]),
        (40, "midi:804000", ["m:804000"]),
        (44, "button:6", ["buttondown:6"]),
        (48, "button:6", ["buttondown:6"]),
        (52, "button:6", ["buttondown:6"]),
        (56, "on:67", ["key:67"]),
        (72, "off:67", ["keyup:67"]),
        (76, "button:6", ["buttondown:6"]),
        (80, "button:6", ["buttondown:6"]),
        (84, "button:6", ["buttondown:6"]),
        (88, "on:60", ["key:60"]),
        (108, "off:60", ["keyup:60"]),
        (112, "button:6", ["buttondown:6"]),
        (116, "midi:903e64", ["m:903e64"]),
        (134, "midi:803e00", ["m:803e00"]),
    ]
else:
    plan = [
        (4, "button:1", ["buttondown:1"]),
        (8, "button:1", ["buttondown:1"]),
        (12, "on:60", ["key:60"]),
        (32, "off:60", ["keyup:60"]),
        (36, "midi:904364", ["m:904364"]),
        (56, "midi:804300", ["m:804300"]),
        (60, "button:6", ["buttondown:6"]),
        (64, "button:6", ["buttondown:6"]),
        (68, "button:6", ["buttondown:6"]),
        (72, "button:6", ["buttondown:6"]),
        (76, "midi:903e64", ["m:903e64"]),
        (96, "midi:803e00", ["m:803e00"]),
        (100, "button:6", ["buttondown:6"]),
        (104, "button:6", ["buttondown:6"]),
        (108, "button:6", ["buttondown:6"]),
        (112, "on:65", ["key:65"]),
        (134, "off:65", ["keyup:65"]),
    ]

host = []
dev = []
for b, hev, devs in plan:
    host.append(f"{b}:{hev}")
    t = ms(b)
    for d in devs:
        kind, arg = d.split(":")
        if kind == "buttondown":
            key = buttons[arg]
            dev.append(f"{t}:{key}")
            dev.append(f"{ms(b + 1)}:{key}^")
        elif kind == "key":
            dev.append(f"{t}:{key_names[int(arg)]}")
        elif kind == "keyup":
            dev.append(f"{t}:{key_names[int(arg)]}^")
        elif kind == "m":
            dev.append(f"{t}:m{arg}")
print("HOST=" + ";".join(host))
print("DEVICE=" + " ".join(dev))
PY
    HOST_SCRIPT=$(sed -n 's/^HOST=//p' "$OUT/s8_${name}_plan.txt")
    DEVICE_SPECS=$(sed -n 's/^DEVICE=//p' "$OUT/s8_${name}_plan.txt")
    # shellcheck disable=SC2086
    "$FM1" input --session "$session" $DEVICE_SPECS --json >/dev/null
    "$FM1" run --session "$session" --ms "$RUN_MS" --json >/dev/null
    "$FM1" audio --session "$session" --wav "$OUT/step8_${name}_device_parity.wav" --json > "$OUT/step8_${name}_device_audio.json"
    BLOCKS=$(python3 - "$OUT/step8_${name}_device_audio.json" <<'PY'
import json, sys
a = json.load(open(sys.argv[1]))
print(a["wav_frames"] // 128)
PY
)
    "$BLOOD" run lofi_render.main -- --out "$OUT" --name "step8_${name}_host_parity" --blocks "$BLOCKS" --script "$HOST_SCRIPT" >/dev/null 2>&1
    if cmp "$OUT/step8_${name}_device_parity.wav" "$OUT/step8_${name}_host_parity.wav" >/dev/null; then
        echo "step8 $name parity OK: $BLOCKS blocks, byte-identical WAV"
        shasum -a 256 "$OUT/step8_${name}_device_parity.wav" "$OUT/step8_${name}_host_parity.wav"
    else
        echo "step8 $name parity FAILED: WAV files differ" >&2
        cmp -l "$OUT/step8_${name}_device_parity.wav" "$OUT/step8_${name}_host_parity.wav" | head -5 >&2
        exit 1
    fi
}

if [ "$SEQ" = "all" ] || [ "$SEQ" = "keys" ]; then
    run_one keys
fi
if [ "$SEQ" = "all" ] || [ "$SEQ" = "grain" ]; then
    run_one grain
fi
