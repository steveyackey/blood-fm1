#!/bin/sh
# Step 7 device/host parity: chord, hold, drone, bed preset, MIDI notes and
# MIDI clock follow in one scripted sequence. Builds the firmware, runs the
# block script on the emulator, renders the same block script on the host and
# compares the WAV files byte for byte.
#
# Run inside the dev shell or set FM1/BLOOD:
#   sh lofi/step7_parity_check.sh
# Outputs: build/lofi/step7_device_parity.wav, step7_host_parity.wav
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

FM1=${FM1:-/tmp/fm1-lofi}
BLOOD=${BLOOD:-blood}
OUT=${OUT:-build/lofi}
SESSION=${SESSION:-lofi_s7_parity}
RUN_MS=${RUN_MS:-650}

if [ "${SKIP_BUILD:-0}" != "1" ]; then
    "$FM1" fw build lofi.main.entry --out "$OUT/fw" --fwsc --quiet
fi

rm -rf ".fm1/$SESSION"
"$FM1" open "$OUT/fw/fw.fwsc" --session "$SESSION" --json >/dev/null
"$FM1" run --session "$SESSION" --ms 10 --json >/dev/null
"$FM1" memory --session "$SESSION" --addr 0x01C55410 --len 4 --json > "$OUT/s7_enable.json"

# Host block script and paired device inputs generated from one event list.
# Blocks: 4 EDIT->TAPE PAD (bed 0.25), 8 GLO, 10 encoder 3 -> repeat ON,
# 12 HOME, 16 chord on, 20 7th, 24 MIDI C4, 40 MIDI C4 off, 48 hold on,
# 52 MIDI G4, 68 MIDI G4 off (latched), 72 drone on, 76 bars 2,
# 80 MIDI D4 replaces, 88 MIDI start + 13 clocks every 7 blocks
# (24 ppqn ~123 bpm at 2.9 ms blocks).
python3 - "$OUT/s7_enable.json" <<'PY' > "$OUT/s7_plan.txt"
import json, sys
raw = json.load(open(sys.argv[1]))
C = int.from_bytes(bytes(int(x, 16) for x in raw["bytes"].split()), "little")
T = 696320
DIV = 240000
def ms(b):
    return int((C + (b - 1.5) * T) // DIV)

# (block, host script event, device input specs)
plan = [
    (4,  "button:6",  ["buttondown:6"]),              # EDIT -> TAPE PAD (bed 0.25)
    (8,  "button:7",  ["buttondown:7"]),              # GLO page
    (10, "knob:3:1",  ["e3:1"]),                      # encoder 3 -> repeatable ON
    (12, "button:8",  ["buttondown:8"]),              # HOME -> main page
    (16, "button:4",  ["buttondown:4"]),              # ENV -> chord on
    (20, "button:10", ["buttondown:10"]),             # ARP -> 7th
    (24, "midi:903c64", ["m903c64"]),                 # MIDI C4 chord
    (40, "midi:803c00", ["m803c00"]),                 # MIDI C4 off
    (48, "button:3",  ["buttondown:3"]),              # SEL -> hold on
    (52, "midi:904364", ["m904364"]),                 # MIDI G4 latched
    (68, "midi:804300", ["m804300"]),                 # MIDI G4 off (hold keeps)
    (72, "button:5",  ["buttondown:5"]),              # LFO -> drone on
    (76, "button:11", ["buttondown:11"]),             # SEQ -> bars 2
    (80, "midi:903e64", ["m903e64"]),                 # MIDI D4 replaces drone
    (88, "start",     ["mfa"]),                       # MIDI Start
]
# 13 clock pulses every 7 blocks from block 92.
for i in range(13):
    b = 92 + i * 7
    plan.append((b, "clock", ["mf8"]))

host = []
dev = []
for b, hev, devs in plan:
    host.append(f"{b}:{hev}")
    t = ms(b)
    for d in devs:
        if d.startswith("buttondown:"):
            ctl = d.split(":")[1]
            names = {"3":"SEL","4":"ENV","5":"LFO","6":"EDIT","7":"GLO","8":"HOME","10":"ARP","11":"SEQ"}
            key = names[ctl]
            dev.append(f"{t}:{key}")
            dev.append(f"{ms(b + 1)}:{key}^")
        elif d.startswith("e"):
            # Board encoder transitions take 2 ms each (4 per detent); start
            # 2 blocks early so the whole click drains at block b.
            dev.append(f"{ms(b - 2)}:{d}")
        else:
            dev.append(f"{t}:{d}")
print("HOST=" + ";".join(host))
print("DEVICE=" + " ".join(dev))
PY
HOST_SCRIPT=$(sed -n 's/^HOST=//p' "$OUT/s7_plan.txt")
DEVICE_SPECS=$(sed -n 's/^DEVICE=//p' "$OUT/s7_plan.txt")
# shellcheck disable=SC2086
"$FM1" input --session "$SESSION" $DEVICE_SPECS --json >/dev/null

"$FM1" run --session "$SESSION" --ms "$RUN_MS" --json >/dev/null
"$FM1" audio --session "$SESSION" --wav "$OUT/step7_device_parity.wav" --json > "$OUT/step7_device_audio.json"
BLOCKS=$(python3 - "$OUT/step7_device_audio.json" <<'PY'
import json, sys
a = json.load(open(sys.argv[1]))
print(a["wav_frames"] // 128)
PY
)
"$BLOOD" run lofi_render.main -- --out "$OUT" --name step7_host_parity --blocks "$BLOCKS" --script "$HOST_SCRIPT" >/dev/null 2>&1
if cmp "$OUT/step7_device_parity.wav" "$OUT/step7_host_parity.wav" >/dev/null; then
    echo "step7 parity OK: $BLOCKS blocks, byte-identical WAV"
    shasum -a 256 "$OUT/step7_device_parity.wav" "$OUT/step7_host_parity.wav"
else
    echo "step7 parity FAILED: WAV files differ" >&2
    cmp -l "$OUT/step7_device_parity.wav" "$OUT/step7_host_parity.wav" | head -5 >&2
    exit 1
fi
