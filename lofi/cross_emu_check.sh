#!/bin/sh
# Cross-emulator verification: run lofi and the hardware/audio demos on both
# our Blood emulator (fm1) and the Rust reference fm1-live, and compare
# line-out PCM, LCD screens, control/MIDI behavior, diode diagnostics and USB.
#
# Run inside the dev shell (or set FM1 / FM1_REF):
#   sh lofi/cross_emu_check.sh
# Environment:
#   FM1       our emulator binary (default /tmp/fm1-all; or build -o /tmp/fm1-cross)
#   FM1_REF   reference fm1-live (default ~/.cache/blood-fm1/refs/emu/target/release/fm1-live)
#   OUT       output directory (default build/cross-emu)
#   MS        catalog script length for lofi + demos (default 8000)
#   DEMOS     space-separated demos (default screen_bars led_blink audio_tone button_tone sound_pad)
#   SKIP_BUILD=1  reuse existing firmware packages
#
# Artifacts go under $OUT/ (gitignored). The script exits nonzero on any
# unexpected mismatch. Known, asserted reference-emulator gaps are reported as
# PASS with a note: lofi watchdog feed reads the core cycle counter
# (0x1EEE218), which the reference leaves 0; lofi's watchdog feed falls back to
# feeding when the counter reads 0 so the reference no longer resets every 2 s
# (line-out PCM is compared byte-for-byte across the whole run);
# the reference records only 16-bit USB audio samples while lofi streams
# 24-bit UAC1 audio.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

FM1=${FM1:-/tmp/fm1-all}
FM1_REF=${FM1_REF:-$HOME/.cache/blood-fm1/refs/emu/target/release/fm1-live}
OUT=${OUT:-build/cross-emu}
MS=${MS:-8000}
DEMOS=${DEMOS:-"screen_bars led_blink audio_tone button_tone sound_pad"}
KEYS=${KEYS:-"2000:C4,2000:m903c64,3500:C4^,3500:m803c00,5000:PLAY"}

if [ -e "$FM1" ]; then :; elif command -v "$FM1" >/dev/null 2>&1; then :; else
    echo "our emulator not found: $FM1 (set FM1=...)" >&2
    exit 2
fi
if [ ! -x "$FM1_REF" ]; then
    echo "reference emulator not found: $FM1_REF (set FM1_REF=...)" >&2
    exit 2
fi

abs_path() {
    case "$1" in
        /*) printf '%s' "$1" ;;
        *) printf '%s/%s' "$ROOT" "$1" ;;
    esac
}

LOFI_PKG=$(abs_path build/lofi/fw/fw.fwsc)

mkdir -p "$OUT"
for d in lofi lofi_1s inputs pitch usb; do
    rm -rf "$OUT/$d"
    mkdir -p "$OUT/$d"
done
for d in $DEMOS; do
    rm -rf "$OUT/$d/refshot"
    rm -f "$OUT/$d"/our* "$OUT/$d"/ref*
done
rm -rf .fm1/cross_emu_inputs .fm1/cross_emu_pitch .fm1/cross_emu_usb

echo "== build =="
if [ "${SKIP_BUILD:-0}" != "1" ]; then
    mkdir -p build/lofi/fw
    "$FM1" fw build lofi.main.entry --out build/lofi/fw --fwsc --quiet
    for d in $DEMOS; do
        mkdir -p "$OUT/$d"
        "$FM1" fw build "fw.demo_${d}.entry" --out "$OUT/$d" --fwsc --quiet
    done
fi
[ -s build/lofi/fw/fw.bin ] && [ -s build/lofi/fw/fw.fwsc ] || {
    echo "lofi firmware missing under build/lofi/fw (run without SKIP_BUILD=1)" >&2; exit 2;
}
for d in $DEMOS; do
    [ -s "$OUT/$d/fw.fwsc" ] || {
        echo "demo firmware missing: $OUT/$d/fw.fwsc (run without SKIP_BUILD=1)" >&2; exit 2;
    }
done
{
    echo "lofi fw.bin  $(shasum -a 256 build/lofi/fw/fw.bin)"
    echo "lofi fw.fwsc $(shasum -a 256 build/lofi/fw/fw.fwsc)"
    for d in $DEMOS; do
        echo "demo $d fw.fwsc $(shasum -a 256 "$OUT/$d/fw.fwsc")"
    done
} > "$OUT/hashes.txt"
cat "$OUT/hashes.txt"

# ---------------------------------------------------------------------------
# Artifact runners.

run_our_check_bg() {
    name=$1; pkg=$2; ms=$3
    dir="$OUT/$name"
    mkdir -p "$dir"
    (
        set +e
        "$FM1" check "$pkg" --ms "$ms" --pcm "$dir/our.raw" --json \
            > "$dir/our_check.json" 2> "$dir/our_check.err"
        echo $? > "$dir/our_check.rc"
    ) &
}

run_ref_bench() {
    name=$1; pkg=$2; ms=$3; keys=$4
    dir="$OUT/$name"
    mkdir -p "$dir"
    (
        set +e
        env FM1_RESET_TRACE=1 FM1_BENCH_KEYS="$keys" \
            FM1_BENCH_WAV="$dir/ref.raw" \
            FM1_BENCH_JSON="$dir/ref_bench.json" \
            FM1_DUMPRAM="$dir/ref.ram" \
            "$FM1_REF" --fwsc "$pkg" --mhz 240 --bench "$ms" \
            > "$dir/ref_bench.log" 2> "$dir/ref_reset.log"
        echo $? > "$dir/ref_bench.rc"
    )
}

run_ref_shot() {
    name=$1; pkg=$2; ms=$3; keys=$4
    dir="$OUT/$name"
    mkdir -p "$dir/refshot/work"
    (
        set +e
        cd "$dir/refshot"
        env FM1_BENCH_KEYS="$keys" "$FM1_REF" --fwsc "$pkg" --mhz 240 \
            --shot "$ms" --lcd-only > "../ref_shot.log" 2>&1
        echo $? > "../ref_shot.rc"
    )
}

echo "== start our 8 s checks (background) =="
run_our_check_bg lofi "$LOFI_PKG" "$MS"
for d in $DEMOS; do
    run_our_check_bg "$d" "$(abs_path "$OUT/$d/fw.fwsc")" "$MS"
done
run_our_check_bg lofi_1s "$LOFI_PKG" 1000

echo "== reference catalog runs (fast) =="
run_ref_bench lofi "$LOFI_PKG" "$MS" "$KEYS"
run_ref_shot lofi "$LOFI_PKG" "$MS" "$KEYS"
run_ref_bench lofi_1s "$LOFI_PKG" 1000 "$KEYS"
run_ref_shot lofi_1s "$LOFI_PKG" 1000 "$KEYS"
for d in $DEMOS; do
    pkg=$(abs_path "$OUT/$d/fw.fwsc")
    run_ref_bench "$d" "$pkg" "$MS" "$KEYS"
    run_ref_shot "$d" "$pkg" "$MS" "$KEYS"
done

# ---------------------------------------------------------------------------
# Short checks on lofi before the reference's 2 s watchdog reset: controls,
# MIDI, engine/page switching and pitch.

echo "== short lofi input script: knobs/buttons/MIDI/engine/GLO (600 ms) =="
INPUT_KEYS="30:e0:8,30:e1:8,30:pot:700,100:ENV,110:ENV^,130:SEL,140:SEL^,200:C4,260:m904064,350:C4^,400:OCTUP,420:OCTUP^,440:GLO,450:GLO^,480:e0:4,500:GLO,510:GLO^"
S=cross_emu_inputs
rm -rf ".fm1/$S"
"$FM1" open "$LOFI_PKG" --session "$S" --json > /dev/null
"$FM1" input --session "$S" \
    "30:e0:8" "30:e1:8" "30:pot:700" \
    "100:ENV" "110:ENV^" "130:SEL" "140:SEL^" \
    "200:C4" "260:m904064" "350:C4^" \
    "400:OCTUP" "420:OCTUP^" \
    "440:GLO" "450:GLO^" "480:e0:4" "500:GLO" "510:GLO^" \
    --json > /dev/null
"$FM1" run --session "$S" --ms 600 --json > "$OUT/inputs/our_run.json"
"$FM1" audio --session "$S" --wav "$OUT/inputs/our.wav" --json > "$OUT/inputs/our_audio.json"
"$FM1" screen --session "$S" --out "$OUT/inputs/our.png" --json > "$OUT/inputs/our_screen.json"
"$FM1" memory --session "$S" --addr 0x01C55400 --len 192 --json > "$OUT/inputs/our_mem.json"
run_ref_bench inputs "$LOFI_PKG" 600 "$INPUT_KEYS"
run_ref_shot inputs "$LOFI_PKG" 600 "$INPUT_KEYS"

echo "== short lofi pitch check: C4 key (500 ms) =="
PITCH_KEYS="150:C4,350:C4^"
S=cross_emu_pitch
rm -rf ".fm1/$S"
"$FM1" open "$LOFI_PKG" --session "$S" --json > /dev/null
"$FM1" input --session "$S" "150:C4" "350:C4^" --json > /dev/null
"$FM1" run --session "$S" --ms 500 --json > "$OUT/pitch/our_run.json"
"$FM1" audio --session "$S" --wav "$OUT/pitch/our.wav" --json > "$OUT/pitch/our_audio.json"
"$FM1" memory --session "$S" --addr 0x01C55400 --len 192 --json > "$OUT/pitch/our_mem.json"
run_ref_bench pitch "$LOFI_PKG" 500 "$PITCH_KEYS"

echo "== USB: MIDI in + UAC1 audio capture (600 ms) =="
USB_KEYS="100:C4,350:C4^"
S=cross_emu_usb
rm -rf ".fm1/$S"
"$FM1" open "$LOFI_PKG" --session "$S" --json > /dev/null
"$FM1" input --session "$S" "100:C4" "350:C4^" "200:u903c64" "450:u803c00" --json > /dev/null
"$FM1" run --session "$S" --ms 600 --json > "$OUT/usb/our_run.json"
"$FM1" memory --session "$S" --addr 0x01C55400 --len 192 --json > "$OUT/usb/our_mem.json"
"$FM1" usb --session "$S" --wav "$OUT/usb/our_usb.wav" --json > "$OUT/usb/our_usb.json"
mkdir -p "$OUT/usb/refwork/work"
(
    set +e
    cd "$OUT/usb/refwork"
    env FM1_BENCH_KEYS="$USB_KEYS" FM1_USB_SEND="200:903c64;450:803c00" \
        FM1_DUMPRAM="$ROOT/$OUT/usb/ref.ram" \
        FM1_USB_WAV="$ROOT/$OUT/usb/ref_usb.raw" \
        "$FM1_REF" --fwsc "$LOFI_PKG" --mhz 240 --usb --shot 600 --lcd-only \
        > "../ref_shot.log" 2>&1
    echo $? > "../ref_shot.rc"
)

echo "== wait for our 8 s checks =="
wait

echo "== compare =="
python3 - "$OUT" "$MS" <<'PY'
import hashlib, json, math, os, struct, sys, wave

out = sys.argv[1]
ms = int(sys.argv[2])
rows = []

def add(name, ok, detail):
    rows.append((name, bool(ok), detail))

def read(path):
    with open(path, "rb") as f:
        return f.read()

def read_json(path):
    with open(path) as f:
        return json.load(f)

def sha(b):
    return hashlib.sha256(b).hexdigest()

def wav_pcm(path):
    w = wave.open(path)
    return w.readframes(w.getnframes())

def lcd_ppm_hash(path):
    # Reference writes P6 240x240 RGB888 using RGB565 bit replication;
    # invert that exact map back to RGB565 and compute the same FNV-1a hash
    # as our emulator's board.Screen.hash64.
    data = read(path)
    hdr = b"P6\n240 240\n255\n"
    if not data.startswith(hdr) or len(data) != len(hdr) + 240 * 240 * 3:
        return None
    rgb = data[len(hdr):]
    inv5 = {((v << 3) | (v >> 2)): v for v in range(32)}
    inv6 = {((v << 2) | (v >> 4)): v for v in range(64)}
    h = 0xCBF29CE484222325
    for i in range(0, len(rgb), 3):
        rv = inv5.get(rgb[i]); gv = inv6.get(rgb[i + 1]); bv = inv5.get(rgb[i + 2])
        if rv is None or gv is None or bv is None:
            return None
        px = (rv << 11) | (gv << 5) | bv
        h ^= px & 0xFF
        h = (h * 0x100000001B3) & 0xFFFFFFFFFFFFFFFF
        h ^= px >> 8
        h = (h * 0x100000001B3) & 0xFFFFFFFFFFFFFFFF
    return "0x%016x" % h

ZERO_LCD_HASH = "0x2d9ab45bcfc84b25"

def resets(path):
    outv = []
    if not os.path.exists(path):
        return outv
    for line in open(path, errors="replace"):
        s = line.strip()
        if s.startswith("chip reset at "):
            rest = s[len("chip reset at "):]
            parts = rest.split()
            try:
                t = int(parts[0])
            except Exception:
                continue
            outv.append((t, rest))
    return outv

def prefix_compare(our, ref):
    n = min(len(our), len(ref))
    first = None
    for i in range(n):
        if our[i] != ref[i]:
            first = i
            break
    if first is None:
        return n, None, our[:n] == ref[:n]
    return first, first, False

def goertzel(pcm, freq, start_frame, count_frames, sr=44100.0):
    vals = struct.unpack("<%dh" % (len(pcm) // 2), pcm)
    total = len(vals) // 2
    if start_frame >= total:
        return 0.0
    count = min(count_frames, total - start_frame)
    re = im = wsum = 0.0
    for i in range(count):
        x = vals[(start_frame + i) * 2] / 32768.0
        win = 0.5 - 0.5 * math.cos(2 * math.pi * i / max(1, count - 1))
        x *= win
        wsum += win
        a = 2 * math.pi * freq * (start_frame + i) / sr
        re += x * math.cos(a)
        im -= x * math.sin(a)
    return 2.0 * math.hypot(re, im) / max(1e-9, wsum)

def peak_abs(pcm):
    vals = struct.unpack("<%dh" % (len(pcm) // 2), pcm)
    return max((abs(v) for v in vals), default=0) / 32768.0

def check_faults(r, label):
    errs = []
    if r.get("stopped") != "limit_guest":
        errs.append("stopped=%s" % r.get("stopped"))
    if r.get("resets", 0) != 0:
        errs.append("resets=%s" % r.get("resets"))
    if r.get("unknown_accesses", 0) != 0:
        errs.append("unknown=%s" % r.get("unknown_accesses"))
    if r.get("exceptions", 0) != 0:
        errs.append("exceptions=%s" % r.get("exceptions"))
    if r.get("dropouts", 0) != 0:
        errs.append("dropouts=%s" % r.get("dropouts"))
    return errs

def diag_words_our(path):
    b = bytes.fromhex(read_json(path)["bytes"])
    return list(struct.unpack("<%dI" % (len(b) // 4), b))

def diag_words_ref(path):
    b = read(path)
    return list(struct.unpack_from("<48I", b, 0x55400))

DIAG_NAMES = [
    "blocks", "worst_refill", "worst_engine", "last_refill", "enable_cycle",
    "peak_voices", "pot", "last_note", "status", "preset", "voices", "held",
] + ["macro%d" % i for i in range(7)] + [
    "store_status", "store_seq", "preset_count", "flags", "chord_cfg",
    "drone_bars", "midi_channel", "tuning_cents", "midi_bytes", "bpm_x100",
    "drone_loops", "bed_type", "page", "bar", "beat_x100", "engine", "variant",
    "usb_flags", "usb_frames", "usb_packets", "usb_overruns", "usb_underruns",
    "usb_midi_rx", "usb_midi_tx", "usb_slip", "usb_rate", "usb_ctrl",
    "usb_fifo", "usb_midi_pkts",
]

# ---------------------------------------------------------------------------
# 1. lofi catalog 8 s: reference has known cycle-counter watchdog resets.
try:
    j = read_json(os.path.join(out, "lofi", "our_check.json"))
    r = j["results"][0]
    errs = check_faults(r, "lofi")
    scr = r["screen"]
    if not (scr.get("ok") and scr.get("nonblack_pixels", 0) > 0 and scr.get("frames", 0) > 0):
        errs.append("screen=%s" % scr.get("status"))
    our = read(os.path.join(out, "lofi", "our.raw"))
    ref = read(os.path.join(out, "lofi", "ref.raw"))
    rc = int(read(os.path.join(out, "lofi", "ref_bench.rc")).strip())
    bench = read_json(os.path.join(out, "lofi", "ref_bench.json"))
    if rc != 0:
        errs.append("ref rc=%d" % rc)
    if bench.get("starvedHalves", 0) != 0:
        errs.append("ref starved=%s" % bench.get("starvedHalves"))
    rl = resets(os.path.join(out, "lofi", "ref_reset.log"))
    ref_scr_path = os.path.join(out, "lofi", "refshot", "work", "lcd.ppm")
    ref_h = lcd_ppm_hash(ref_scr_path) if os.path.exists(ref_scr_path) else None
    pref, first, eq = prefix_compare(our, ref)
    if rl:
        if first is None:
            errs.append("no audio divergence at reference resets")
        else:
            frame = first // 4
            exp = rl[0][0] * 44117.6 / 1000.0
            if abs(frame - exp) > 2000:
                errs.append("first diff frame %d far from ref reset %d ms" % (frame, rl[0][0]))
            if any("watchdog" not in kind for _, kind in rl):
                errs.append("non-watchdog ref reset")
        if ref_h is None:
            errs.append("reference 8 s LCD missing")
        scr_note = ("8 s LCD hash %s identical" % scr.get("hash")) if ref_h == scr.get("hash") else (
            "8 s LCD differs (our %s, ref %s; expected after ref reset)" % (scr.get("hash"), ref_h))
        detail = ("our check PASS, 0 faults; ref resets %s (reference lacks cycle counter "
                  "0x1EEE218: lofi watchdog feed stays 0); PCM prefix %d B (%d frames) byte-identical, "
                  "first diff frame %d at ref reset; %s" % (
                      ",".join("%dms" % t for t, _ in rl), pref, pref // 4,
                      -1 if first is None else first // 4, scr_note))
        if our == ref:
            errs.append("PCM unexpectedly identical despite resets")
        ok = not errs
    else:
        if first is not None:
            errs.append("PCM differs at byte %d" % first)
        elif abs(len(our) - len(ref)) > 1024:
            errs.append("PCM length differs by %d" % abs(len(our) - len(ref)))
        if ref_h != scr.get("hash"):
            errs.append("8 s LCD hash our=%s ref=%s" % (scr.get("hash"), ref_h))
        detail = "PCM byte-identical (%d B), LCD hash %s" % (len(our), scr.get("hash"))
        ok = not errs
    add("lofi catalog 8s", ok, detail if ok else "; ".join(errs) + " | " + detail)
except Exception as e:
    add("lofi catalog 8s", False, "error: %r" % (e,))

# ---------------------------------------------------------------------------
# 2. lofi 1 s (before watchdog reset): exact PCM and LCD.
try:
    j = read_json(os.path.join(out, "lofi_1s", "our_check.json"))
    r = j["results"][0]
    errs = check_faults(r, "lofi_1s")
    scr = r["screen"]
    if not (r.get("status") == "pass" and scr.get("ok") and scr.get("nonblack_pixels", 0) > 0):
        errs.append("check status=%s screen=%s" % (r.get("status"), scr.get("status")))
    our = read(os.path.join(out, "lofi_1s", "our.raw"))
    ref = read(os.path.join(out, "lofi_1s", "ref.raw"))
    rc = int(read(os.path.join(out, "lofi_1s", "ref_bench.rc")).strip())
    if rc != 0:
        errs.append("ref rc=%d" % rc)
    if resets(os.path.join(out, "lofi_1s", "ref_reset.log")):
        errs.append("ref reset before 1 s")
    pref, first, eq = prefix_compare(our, ref)
    if first is not None:
        errs.append("PCM differs at byte %d" % first)
    elif abs(len(our) - len(ref)) > 1024:
        errs.append("PCM length differs by %d" % abs(len(our) - len(ref)))
    shot_rc = int(read(os.path.join(out, "lofi_1s", "ref_shot.rc")).strip())
    if shot_rc != 0:
        errs.append("ref shot rc=%d" % shot_rc)
    ref_h = lcd_ppm_hash(os.path.join(out, "lofi_1s", "refshot", "work", "lcd.ppm"))
    if ref_h != scr.get("hash"):
        errs.append("LCD our=%s ref=%s" % (scr.get("hash"), ref_h))
    ok = not errs
    add("lofi screen+audio 1s", ok,
        "PCM byte-identical (%d B), LCD %s (nonblack=%d)" % (len(our), scr.get("hash"), scr.get("nonblack_pixels"))
        if ok else "; ".join(errs))
except Exception as e:
    add("lofi screen+audio 1s", False, "error: %r" % (e,))

# ---------------------------------------------------------------------------
# 3. Short lofi input script: encoders, pot, buttons, key, UART MIDI, engine/GLO.
try:
    runj = read_json(os.path.join(out, "inputs", "our_run.json"))
    errs = []
    if runj.get("stopped") != "limit_guest":
        errs.append("our run stopped=%s" % runj.get("stopped"))
    if runj.get("exceptions"):
        errs.append("our exceptions")
    if runj.get("unknown_accesses", {}).get("count", 0) != 0:
        errs.append("our unknown")
    our = wav_pcm(os.path.join(out, "inputs", "our.wav"))
    ref = read(os.path.join(out, "inputs", "ref.raw"))
    rc = int(read(os.path.join(out, "inputs", "ref_bench.rc")).strip())
    if rc != 0:
        errs.append("ref rc=%d" % rc)
    if our != ref:
        pref, first, eq = prefix_compare(our, ref)
        errs.append("PCM differs at byte %d (len %d/%d)" % (-1 if first is None else first, len(our), len(ref)))
    our_h = read_json(os.path.join(out, "inputs", "our_screen.json"))["hash"]
    shot_rc = int(read(os.path.join(out, "inputs", "ref_shot.rc")).strip())
    if shot_rc != 0:
        errs.append("ref shot rc=%d" % shot_rc)
    ref_h = lcd_ppm_hash(os.path.join(out, "inputs", "refshot", "work", "lcd.ppm"))
    if our_h != ref_h:
        errs.append("LCD our=%s ref=%s" % (our_h, ref_h))
    uo = diag_words_our(os.path.join(out, "inputs", "our_mem.json"))
    ur = diag_words_ref(os.path.join(out, "inputs", "ref.ram"))
    skip = {"worst_refill", "worst_engine", "last_refill", "enable_cycle",
            "usb_flags", "usb_frames", "usb_packets", "usb_slip", "usb_ctrl", "usb_fifo"}
    diffs = [DIAG_NAMES[i] for i in range(len(DIAG_NAMES)) if DIAG_NAMES[i] not in skip and uo[i] != ur[i]]
    if diffs:
        errs.append("diag differs: " + ",".join(diffs))
    if len(uo) != 48 or len(ur) != 48:
        errs.append("diag word count %d/%d" % (len(uo), len(ur)))
    ok = not errs
    add("lofi controls+MIDI 600ms", ok,
        "PCM byte-identical (%d B), LCD %s, diag %d/48 words match (4 cycle-counter words + 6 USB host-stream "
        "words excluded); engine=%d page=%d channel=%d pot=%d last_note=%d midi_bytes=%d" % (
            len(our), our_h, len(DIAG_NAMES) - len(skip),
            uo[34], uo[31], uo[25], uo[6], uo[7], uo[27])
        if ok else "; ".join(errs))
except Exception as e:
    add("lofi controls+MIDI 600ms", False, "error: %r" % (e,))

# ---------------------------------------------------------------------------
# 4. Pitch: key C4 on both emulators.
try:
    runj = read_json(os.path.join(out, "pitch", "our_run.json"))
    errs = []
    if runj.get("stopped") != "limit_guest":
        errs.append("our run stopped=%s" % runj.get("stopped"))
    our = wav_pcm(os.path.join(out, "pitch", "our.wav"))
    ref = read(os.path.join(out, "pitch", "ref.raw"))
    rc = int(read(os.path.join(out, "pitch", "ref_bench.rc")).strip())
    if rc != 0:
        errs.append("ref rc=%d" % rc)
    if our != ref:
        errs.append("PCM differs (len %d/%d)" % (len(our), len(ref)))
    pk = peak_abs(our)
    c4 = goertzel(our, 261.63, 8820, 4410)   # 200-300 ms window (note held 150-350 ms)
    e4 = goertzel(our, 329.63, 8820, 4410)
    a3 = goertzel(our, 220.0, 8820, 4410)
    if pk < 0.02:
        errs.append("peak too low %.4f" % pk)
    if not (c4 > 0.002 and c4 > e4 * 1.5 and c4 > a3 * 1.5):
        errs.append("C4 not dominant C4=%.4f E4=%.4f A3=%.4f" % (c4, e4, a3))
    ok = not errs
    add("lofi C4 pitch 500ms", ok,
        "PCM byte-identical (%d B, peak %.4f); Goertzel C4=%.4f vs E4=%.4f A3=%.4f" % (
            len(our), pk, c4, e4, a3)
        if ok else "; ".join(errs))
except Exception as e:
    add("lofi C4 pitch 500ms", False, "error: %r" % (e,))

# ---------------------------------------------------------------------------
# 5. USB-MIDI + USB audio.
try:
    errs = []
    usb = read_json(os.path.join(out, "usb", "our_usb.json"))
    for k, want in [("configured", True), ("audio_alt", True), ("audio_rate", 44100),
                    ("midi_out_packets", 2), ("midi_out_bytes", 8),
                    ("audio_underruns", 0), ("audio_errors", 0)]:
        if usb.get(k) != want:
            errs.append("usb %s=%r want %r" % (k, usb.get(k), want))
    if usb.get("audio_frames", 0) <= 0:
        errs.append("no USB audio frames")
    wav_path = os.path.join(out, "usb", "our_usb.wav")
    w = wave.open(wav_path)
    nf = w.getnframes()
    w.close()
    if nf <= 0:
        errs.append("our USB WAV empty")
    our_pcm = wav_pcm(wav_path)
    pk = peak_abs(our_pcm)
    if pk < 0.005:
        errs.append("USB audio peak too low %.4f" % pk)
    c4 = goertzel(our_pcm, 261.63, 500, 3000, sr=44100.0)
    e4 = goertzel(our_pcm, 329.63, 500, 3000, sr=44100.0)
    a3 = goertzel(our_pcm, 220.0, 500, 3000, sr=44100.0)
    if not (c4 > 0.001 and c4 > e4 * 1.2 and c4 > a3 * 1.2):
        errs.append("USB audio not C4 dominant C4=%.4f E4=%.4f A3=%.4f" % (c4, e4, a3))
    shot_rc = int(read(os.path.join(out, "usb", "ref_shot.rc")).strip())
    if shot_rc != 0:
        errs.append("ref shot rc=%d" % shot_rc)
    log = open(os.path.join(out, "usb", "ref_shot.log"), errors="replace").read()
    if "usb out: 90 3c 64" not in log or "usb out: 80 3c 00" not in log:
        errs.append("ref USB-MIDI packets missing in log")
    if "2 packets out" not in log:
        errs.append("ref USB packet count not 2")
    if "3-byte samples are not decoded" not in log:
        errs.append("ref USB audio 24-bit limitation not observed")
    ref_usb = os.path.join(out, "usb", "ref_usb.raw")
    if not (os.path.exists(ref_usb) and os.path.getsize(ref_usb) == 0):
        errs.append("ref USB audio capture was not empty")
    uo = diag_words_our(os.path.join(out, "usb", "our_mem.json"))
    ur = diag_words_ref(os.path.join(out, "usb", "ref.ram"))
    skip = {"worst_refill", "worst_engine", "last_refill", "enable_cycle",
            "usb_flags", "usb_frames", "usb_packets", "usb_slip", "usb_ctrl", "usb_fifo"}
    diffs = [DIAG_NAMES[i] for i in range(len(DIAG_NAMES)) if DIAG_NAMES[i] not in skip and uo[i] != ur[i]]
    if diffs:
        errs.append("diag differs: " + ",".join(diffs))
    if uo[27] != 6 or uo[41] != 6 or uo[47] != 2:
        errs.append("USB-MIDI core diag midi_bytes=%d usb_midi_rx=%d pkts=%d" % (uo[27], uo[41], uo[47]))
    ok = not errs
    add("USB MIDI+audio 600ms", ok,
        "USB-MIDI 2 packets/8 B match; core diag %d/48 words match; our UAC1 audio %d frames, "
        "peak %.4f, C4=%.4f>E4=%.4f/A3=%.4f; reference cannot record 24-bit USB audio "
        "(logs '3-byte samples are not decoded', 0 B) — known reference gap" % (
            len(DIAG_NAMES) - len(skip), nf, pk, c4, e4, a3)
        if ok else "; ".join(errs))
except Exception as e:
    add("USB MIDI+audio 600ms", False, "error: %r" % (e,))

# ---------------------------------------------------------------------------
# 6. Demo firmware packages at the catalog script length.
expected_audio = {
    "screen_bars": ("silent", 0.0),
    "led_blink": ("silent", 0.0),
    "audio_tone": ("active", 0.10),
    "button_tone": ("active", 0.05),
    "sound_pad": ("active", 0.10),
}
expected_screen = {
    "screen_bars": "0x7764c0844a9be425",
}
demos = os.environ.get("DEMOS", "screen_bars led_blink audio_tone button_tone sound_pad").split()
for d in demos:
    try:
        base = os.path.join(out, d)
        errs = []
        j = read_json(os.path.join(base, "our_check.json"))
        r = j["results"][0]
        errs += check_faults(r, d)
        scr = r["screen"]
        reason = str(r.get("reason", ""))
        if d == "screen_bars":
            # Catalog check gate requires audio > 4 s; this demo is screen-only.
            if r.get("status") == "fail" and not reason.startswith("short audio"):
                errs.append("check reason=%s" % reason)
        else:
            # No LCD: the check gate reports screen no_spi (and/or short audio).
            if r.get("status") == "fail" and not (reason.startswith("screen ") or reason.startswith("short audio")):
                errs.append("check reason=%s" % reason)
        our = read(os.path.join(base, "our.raw"))
        ref = read(os.path.join(base, "ref.raw"))
        rc = int(read(os.path.join(base, "ref_bench.rc")).strip())
        if rc != 0:
            errs.append("ref rc=%d" % rc)
        bench = read_json(os.path.join(base, "ref_bench.json"))
        if bench.get("starvedHalves", 0) != 0:
            errs.append("ref starved=%s" % bench.get("starvedHalves"))
        rl = resets(os.path.join(base, "ref_reset.log"))
        if rl:
            errs.append("unexpected ref reset: %s" % rl)
        pref, first, eq = prefix_compare(our, ref)
        extra = abs(len(our) - len(ref))
        if first is not None:
            errs.append("PCM differs at byte %d (len %d/%d)" % (first, len(our), len(ref)))
        elif extra > 1024:
            errs.append("PCM length differs by %d B" % extra)
        mode, minpk = expected_audio.get(d, ("active", 0.01))
        our_pk = peak_abs(our)
        ref_pk = peak_abs(ref)
        if mode == "silent":
            if any(our) or any(ref):
                errs.append("expected silent audio")
        else:
            if our_pk < minpk or ref_pk < minpk:
                errs.append("audio peak too low our=%.4f ref=%.4f" % (our_pk, ref_pk))
        shot_rc = int(read(os.path.join(base, "ref_shot.rc")).strip())
        if shot_rc != 0:
            errs.append("ref shot rc=%d" % shot_rc)
        ref_h = lcd_ppm_hash(os.path.join(base, "refshot", "work", "lcd.ppm"))
        our_h = scr.get("hash")
        if ref_h != our_h:
            errs.append("LCD our=%s ref=%s" % (our_h, ref_h))
        if d == "screen_bars":
            if our_h != expected_screen["screen_bars"]:
                errs.append("screen_bars hash %s != expected %s" % (our_h, expected_screen["screen_bars"]))
            if not (scr.get("ok") and scr.get("frames", 0) >= 2 and scr.get("unique_colors", 0) >= 8):
                errs.append("screen_bars screen=%s frames=%s colors=%s" % (
                    scr.get("status"), scr.get("frames"), scr.get("unique_colors")))
        else:
            if our_h != ZERO_LCD_HASH:
                errs.append("expected zero LCD hash, got %s (%s)" % (our_h, scr.get("status")))
        ok = not errs
        if mode == "silent":
            ad = "audio silent (PCM %d B, length delta %d B)" % (len(our), extra)
        else:
            ad = "audio byte-identical (prefix %d B, length delta %d B, peak %.4f)" % (
                pref, extra, our_pk)
        sd = "LCD %s%s" % (
            our_h,
            " (8 bars, frames=%d, %d colors)" % (scr.get("frames"), scr.get("unique_colors"))
            if d == "screen_bars" else " (all black, both emulators)")
        add("demo %s %ds" % (d, ms // 1000), ok,
            "%s; %s; no faults, ref starved=0" % (ad, sd) if ok else "; ".join(errs))
    except Exception as e:
        add("demo %s %ds" % (d, ms // 1000), False, "error: %r" % (e,))

# ---------------------------------------------------------------------------
# Table
print()
width = max(len(n) for n, _, _ in rows)
failed = 0
for name, ok, detail in rows:
    if not ok:
        failed += 1
    print("%s  %-*s  %s" % ("PASS" if ok else "FAIL", width, name, detail))
print()
print("%d/%d checks passed%s" % (len(rows) - failed, len(rows),
                                  "" if failed == 0 else "; %d FAILED" % failed))
if failed:
    sys.exit(1)
PY

echo "artifacts: $OUT"
