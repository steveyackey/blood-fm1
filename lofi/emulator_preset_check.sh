#!/bin/sh
# Custom preset workflow verification:
#   - data-driven preset files + generator --check and pure Python tests
#   - lofi_render.preset.main: list/show/validate/new/render/sysex
#   - emulator live SysEx load over TRS (mHEX) and USB-MIDI (uHEX)
#   - live load + store request into a user slot (idle-gated existing store)
#   - custom preset baked into a temporary workspace firmware build and
#     selected/verified in the emulator (SKIP_BAKE=1 skips the rebuild)
#
# Run in the dev shell or set FM1/BLOOD:
#   sh lofi/emulator_preset_check.sh [--skip-build]
# Environment: FM1=/tmp/fm1-lofi BLOOD=blood OUT=build/lofi SKIP_BAKE=1
# Artifacts under $OUT (gitignored); emulator sessions live in a temp dir.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

FM1=${FM1:-/tmp/fm1-lofi}
BLOOD=${BLOOD:-blood}
OUT=${OUT:-build/lofi}
case "$OUT" in /*) ;; *) OUT="$ROOT/$OUT" ;; esac
mkdir -p "$OUT"

while [ $# -gt 0 ]; do
    case "$1" in
        --skip-build) SKIP_BUILD=1 ;;
        *) echo "unknown argument $1" >&2; exit 2 ;;
    esac
    shift
done

# Resolve FM1 relative to ROOT if needed (emulator commands run in WORK).
case "$FM1" in
    /*) ;;
    *) if [ -x "$ROOT/$FM1" ]; then FM1="$ROOT/$FM1"; else FM1=$(command -v "$FM1" || echo "$FM1"); fi ;;
esac

FW="$OUT/fw/fw.fwsc"
if [ "${SKIP_BUILD:-0}" != "1" ]; then
    "$FM1" fw build lofi.main.entry --out "$OUT/fw" --fwsc --quiet
fi
[ -s "$FW" ] || { echo "FAIL missing $FW; build first or drop --skip-build" >&2; exit 1; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/lofi_presets_XXXXXX")
trap 'rm -rf "$WORK"' EXIT

tool() {
    (cd "$ROOT" && "$BLOOD" run lofi_render.preset.main -- "$@")
}

diag_json() {
    (cd "$WORK" && "$FM1" memory --session "$1" --addr 0x01C55400 --len 212 --json) |
        python3 -c '
import json,sys,struct
b=bytes.fromhex(json.load(sys.stdin)["bytes"])
v=struct.unpack("<%dI"%(len(b)//4), b)
names=["blocks","worst_refill","worst_engine","last_refill","enable_cycle","peak_voices","pot","last_note","status","preset","voices","held"]+["macro%d"%i for i in range(7)]+["store_status","store_seq","preset_count","flags","chord_cfg","drone_bars","midi_channel","tuning_cents","midi_bytes","bpm_x100","drone_loops","bed_type","page","bar","beat_x100","engine","variant","usb_flags","usb_frames","usb_packets","usb_overruns","usb_underruns","usb_midi_rx","usb_midi_tx","usb_slip","usb_rate","usb_ctrl","usb_fifo","usb_midi_pkts","live","ln0","ln1","ln2","ln3"]
d={names[i]: (v[i] if i<len(v) else 0) for i in range(len(names))}
d["live_name"]=struct.pack("<4I",v[49],v[50],v[51],v[52]).split(b"\0",1)[0].decode("ascii","replace")
print(json.dumps(d))
'
}

diag_expect() {
    session=$1
    expr=$2
    J=$(diag_json "$session")
    python3 - "$J" "$expr" <<'PY'
import json,sys
d=json.loads(sys.argv[1])
if not eval(sys.argv[2],{"d": d}):
    print("diag check failed:", sys.argv[2])
    print(json.dumps(d, sort_keys=True))
    sys.exit(1)
PY
}

NOW=0
new_session() {
    rm -rf "$WORK/.fm1/$1"
    (cd "$WORK" && "$FM1" open "$FW" --session "$1" --json >/dev/null)
    NOW=0
}

input_specs() {
    s=$1
    shift
    (cd "$WORK" && "$FM1" input --session "$s" "$@" --json >/dev/null)
}

# advance SESSION TARGET_MS: run until absolute guest time TARGET_MS.
advance() {
    s=$1
    target=$2
    delta=$((target - NOW))
    if [ "$delta" -gt 0 ]; then
        (cd "$WORK" && "$FM1" run --session "$s" --ms "$delta" --json >/dev/null)
        NOW=$target
    fi
}

save_audio() {
    s=$1
    path=$2
    (cd "$WORK" && "$FM1" audio --session "$s" --wav "$path" --json > "${path%.wav}.json")
}

wav_check() {
    wav=$1
    label=$2
    python3 - "$wav" "$label" <<'PY'
import wave,struct,sys,math
path,label=sys.argv[1],sys.argv[2]
w=wave.open(path)
n=w.getnframes(); sr=w.getframerate(); ch=w.getnchannels()
raw=w.readframes(n)
vals=struct.unpack('<'+'h'*(len(raw)//2),raw)
L=vals[0::2]
peak=max((abs(v) for v in vals),default=0)/32768.0
rms=math.sqrt(sum(v*v for v in vals)/max(1,len(vals)))/32768.0
# C4 Goertzel over a late window for a rough pitch sanity check.
def goertzel(xs,freq,start,count):
    if start>=len(xs) or count<=0: return 0.0
    count=min(count,len(xs)-start)
    re=im=wsum=0.0
    for i in range(count):
        x=xs[start+i]/32768.0
        win=0.5-0.5*math.cos(2*math.pi*i/max(1,count-1))
        x*=win; wsum+=win
        ang=2*math.pi*freq*i/sr
        re+=x*math.cos(ang); im-=x*math.sin(ang)
    return 2.0*math.hypot(re,im)/max(1e-9,wsum)
start=max(0,len(L)-4410)
c4=goertzel(L,261.63,start,2205)
e4=goertzel(L,329.63,start,2205)
print("  %-26s frames=%d peak=%.4f rms=%.4f C4=%.4f E4=%.4f"%(label,n,peak,rms,c4,e4))
assert n>0 and ch==2 and sr==44100, (n,ch,sr)
assert peak>0.01, "audio too quiet: %s peak=%f"%(label,peak)
assert c4>e4*1.5, "C4 not dominant in %s: C4=%f E4=%f"%(label,c4,e4)
PY
}

echo "== 1. generator, built-in preset files and host validation =="
python3 tools/gen_lofi_presets.py --check
python3 tools/test_gen_lofi_presets.py >/dev/null 2>&1
tool validate "$ROOT/lofi/presets" --json > "$OUT/preset_validate_builtin.json"
python3 - "$OUT/preset_validate_builtin.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
assert d["ok"] and d["files"]==24 and d["presets"]==24, d
PY
tool list --json > "$OUT/preset_list_builtin.json"
tool show "WARM PAD" --json > "$OUT/preset_show_warm_pad.json"
python3 - "$OUT/preset_list_builtin.json" "$OUT/preset_show_warm_pad.json" <<'PY'
import json,sys
lst=json.load(open(sys.argv[1])); p=json.load(open(sys.argv[2]))
assert lst["count"]==24 and lst["builtins"]==24 and lst["custom"]==0, lst
assert lst["presets"][0]["name"]=="WARM PAD" and lst["presets"][-1]["name"]=="DUST CHOIR"
assert p["name"]=="WARM PAD" and p["engine"]=="pad" and p["source"]=="builtin"
assert abs(p["macros"]["tone"]-0.6)<1e-6 and p["macros"]["bed"]==0.0
PY
echo "PASS generator --check, 24 built-ins, list/show/validate JSON"

echo "== 2. create, validate, render and encode a custom preset =="
CUSTOM="$WORK/my_test_pad.json"
tool new "My Test Pad" --engine pad --variant 0 \
    --macro tone=0.7,movement=0.8,attack=0.1,release=0.7,tape=0.6,space=0.3,bed=0.0 \
    --description "Preset check custom pad" --tag check --out "$CUSTOM" --json > "$OUT/preset_new.json"
python3 - "$CUSTOM" "$OUT/preset_new.json" <<'PY'
import json,sys
p=json.load(open(sys.argv[1])); r=json.load(open(sys.argv[2]))
assert r["written"]==sys.argv[1] and r["preset"]["name"]=="MY TEST PAD"
assert p["name"]=="MY TEST PAD" and p["engine"]=="pad" and p["variant"]==0 and p["dry"] is False
assert abs(p["macros"]["tone"]-0.7)<1e-9 and abs(p["macros"]["movement"]-0.8)<1e-9
assert p["tags"]==["check"] and p["description"]=="Preset check custom pad"
PY
tool validate "$CUSTOM" --json | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["ok"] and d["files"]==1 and d["presets"]==1, d'
BAD="$WORK/bad.json"
python3 - "$BAD" <<'PY'
import json,sys
obj={"name":"BAD MACRO","engine":"pad","variant":0,"dry":False,
     "macros":{"tone":1.5,"movement":0.5,"attack":0.5,"release":0.5,"tape":0.5,"space":0.5,"bed":0.5}}
open(sys.argv[1],"w").write(json.dumps(obj))
PY
set +e
tool validate "$BAD" --json > "$OUT/preset_validate_bad.json"
RC=$?
set -e
[ "$RC" -eq 1 ] || { echo "FAIL bad preset validate exit=$RC (want 1)"; exit 1; }
python3 - "$OUT/preset_validate_bad.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
assert d["ok"] is False and len(d["errors"])==1 and "tone" in d["errors"][0]["message"], d
PY
echo "  invalid macro range -> exit 1 with field error"

HOST_WAV="$OUT/preset_custom_host.wav"
HOST_WAV2="$WORK/again.wav"
tool render "$CUSTOM" --out "$HOST_WAV" --seconds 0.6 --json > "$OUT/preset_custom_render.json"
tool render "$CUSTOM" --out "$HOST_WAV2" --seconds 0.6 --json >/dev/null
cmp "$HOST_WAV" "$HOST_WAV2" || { echo "FAIL host render not deterministic"; exit 1; }
python3 - "$OUT/preset_custom_render.json" <<'PY'
import json,sys
r=json.load(open(sys.argv[1]))
assert r["preset"]=="MY TEST PAD" and r["engine"]=="pad" and r["blocks"]>100
assert r["peak"]>0.01 and r["non_silent"]>1000 and r["frames"]==r["blocks"]*128, r
print("  host render: blocks=%d frames=%d peak=%s rms=%s"%(r["blocks"],r["frames"],r["peak"],r["rms"]))
PY
wav_check "$HOST_WAV" "host custom render"
echo "PASS new/validate/render (deterministic WAV)"

tool sysex "$CUSTOM" --json > "$OUT/preset_sysex_load.json"
HEX=$(python3 - "$OUT/preset_sysex_load.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
assert d["bytes"]==48 and len(d["hex"])==96 and d["store"] is False and d["slot"] is None, d
assert d["hex"].startswith("f07d4c4f4649") and d["hex"].endswith("f7")
print(d["hex"])
PY
)
echo "  sysex load message: 48 bytes"

echo "== 3. emulator live SysEx load over TRS MIDI (mHEX) =="
S=preset_trs_live
new_session "$S"
advance "$S" 80
input_specs "$S" "100:m$HEX"
advance "$S" 260
diag_expect "$S" "d['live']==1 and d['status']==25 and d['preset']==0 and d['engine']==0 and d['variant']==0 and d['preset_count']==8 and d['live_name']=='MY TEST PAD' and d['midi_bytes']==48 and [d['macro%d'%i] for i in range(7)]==[70,80,10,70,60,30,0]"
input_specs "$S" "300:C4" "430:C4^"
advance "$S" 620
save_audio "$S" "$OUT/preset_custom_live.wav"
wav_check "$OUT/preset_custom_live.wav" "emulator live-load note"
echo "PASS TRS live load: name/macros/status and audible custom preset"

echo "== 4. emulator USB-MIDI live load + store into user slot 3 =="
tool sysex "$CUSTOM" --slot 3 --json > "$OUT/preset_sysex_store.json"
HEX2=$(python3 - "$OUT/preset_sysex_store.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
assert d["bytes"]==49 and len(d["hex"])==98 and d["store"] is True and d["slot"]==3, d
print(d["hex"])
PY
)
new_session "$S"
advance "$S" 80
input_specs "$S" "100:u$HEX2"
advance "$S" 420
# USB SysEx is 49 raw bytes -> 17 USB-MIDI event packets, 49 bytes pushed.
diag_expect "$S" "d['live']==0 and d['status']==7 and d['preset']==11 and d['store_status']==2 and d['store_seq']==1 and d['preset_count']==9 and d['engine']==0 and d['variant']==0 and d['live_name']=='MY TEST PAD' and d['usb_midi_pkts']==17 and d['usb_midi_rx']==49 and [d['macro%d'%i] for i in range(7)]==[70,80,10,70,60,30,0]"
# Re-select USER 04 from the UI: pad preset 0 -> 8 EDITs (skips unused slots 8..10).
SPECS=""
T=600
SPECS="$SPECS $T:OCT+"
SPECS="$SPECS $((T+15)):OCT+^"
T=700
SPECS="$SPECS $T:OCT-"
SPECS="$SPECS $((T+15)):OCT-^"
T=800
I=0
while [ "$I" -lt 8 ]; do
    SPECS="$SPECS $T:EDIT $((T+15)):EDIT^"
    T=$((T+90))
    I=$((I+1))
done
# shellcheck disable=SC2086
input_specs "$S" $SPECS
advance "$S" "$((T+100))"
diag_expect "$S" "d['status']==2 and d['preset']==11 and d['preset_count']==9 and d['engine']==0 and d['live']==0 and [d['macro%d'%i] for i in range(7)]==[70,80,10,70,60,30,0]"
input_specs "$S" "$((T+150)):C4" "$((T+280)):C4^"
advance "$S" "$((T+450))"
save_audio "$S" "$OUT/preset_custom_user_slot.wav"
wav_check "$OUT/preset_custom_user_slot.wav" "emulator saved user slot"
echo "PASS USB live load+store -> slot 3 (preset 11), reselect and audible"

echo "== 5. bake a custom preset with the generator and select it in firmware =="
if [ "${SKIP_BAKE:-0}" = "1" ]; then
    echo "SKIP_BAKE=1: skipping temporary custom firmware build"
else
    BAKE="$WORK/bake"
    mkdir -p "$BAKE"
    cp -R "$ROOT/sound" "$ROOT/fw" "$ROOT/lofi" "$ROOT/firmware" "$BAKE/"
    printf 'Workspace {\n    members: ["sound", "fw", "lofi"]\n}\n' > "$BAKE/workspace.blood"
    rm -rf "$BAKE/lofi/presets/custom"/*.json
    tool --presets "$BAKE/lofi/presets" new "Ice Keys" --engine keys --variant 1 \
        --macro tone=0.8,movement=0.3,attack=0.05,release=0.7,tape=0.4,space=0.5,bed=0.0 \
        --out "$BAKE/lofi/presets/custom/ice_keys.json" --json > "$OUT/preset_bake_new.json"
    (cd "$ROOT" && python3 tools/gen_lofi_presets.py --write --presets "$BAKE/lofi/presets" --out "$BAKE/lofi/preset_data.blood")
    (cd "$ROOT" && python3 tools/gen_lofi_presets.py --check --presets "$BAKE/lofi/presets" --out "$BAKE/lofi/preset_data.blood")
    (cd "$BAKE" && "$FM1" fw build lofi.main.entry --out "$OUT/preset_bake_fw" --fwsc --quiet)
    BAKE_FW="$OUT/preset_bake_fw/fw.fwsc"
    S=preset_bake
    rm -rf "$WORK/.fm1/$S"
    (cd "$WORK" && "$FM1" open "$BAKE_FW" --session "$S" --json >/dev/null)
    NOW=0
    advance "$S" 80
    # Pad is unchanged (8 built-ins); switch to KEYS: 8 built-ins + 1 custom = 9.
    diag_expect "$S" "d['engine']==0 and d['preset_count']==8"
    input_specs "$S" "100:OCT+" "115:OCT+^"
    advance "$S" 180
    diag_expect "$S" "d['engine']==1 and d['preset_count']==9 and d['preset']==0 and d['variant']==0"
    # 8 EDITs from preset 0 -> custom built-in index 8 (after 1..7).
    SPECS=""
    T=250
    I=0
    while [ "$I" -lt 8 ]; do
        SPECS="$SPECS $T:EDIT $((T+15)):EDIT^"
        T=$((T+70))
        I=$((I+1))
    done
    # shellcheck disable=SC2086
    input_specs "$S" $SPECS
    advance "$S" "$((T+60))"
    diag_expect "$S" "d['engine']==1 and d['variant']==1 and d['preset']==8 and d['preset_count']==9 and d['status']==2 and [d['macro%d'%i] for i in range(7)]==[80,30,5,70,40,50,0]"
    input_specs "$S" "$((T+100)):C4" "$((T+250)):C4^"
    advance "$S" "$((T+450))"
    save_audio "$S" "$OUT/preset_bake_emulator.wav"
    wav_check "$OUT/preset_bake_emulator.wav" "emulator baked custom keys"
    tool --presets "$BAKE/lofi/presets" render "$BAKE/lofi/presets/custom/ice_keys.json" --out "$OUT/preset_bake_host.wav" --seconds 0.6 --json > "$OUT/preset_bake_render.json"
    wav_check "$OUT/preset_bake_host.wav" "host baked custom keys"
    echo "PASS generator + custom firmware build: 25 presets (keys count 9), selected + audible"
fi

echo "== 6. sizes and symbols =="
python3 - "$OUT/fw/fw.bin" "$OUT/fw/fw.fwsc" <<'PY'
import os,sys
for p in sys.argv[1:]:
    n=os.path.getsize(p)
    assert n<=400*1024, (p,n)
    print("  %s = %d B (limit 409600)"%(p,n))
PY
NM=""
if [ -n "${FM1_PI32V2_LLVM:-}" ] && [ -x "$FM1_PI32V2_LLVM/bin/pi32v2-nm" ]; then
    NM="$FM1_PI32V2_LLVM/bin/pi32v2-nm"
elif command -v pi32v2-nm >/dev/null 2>&1; then
    NM=$(command -v pi32v2-nm)
fi
if [ -n "$NM" ]; then
    "$NM" -S "$OUT/fw/fw.elf" > "$OUT/preset_syms.txt"
    if grep -E "__adddf3|__muldf3|__subdf3|__divdf3|__addsf3|__mulsf3|__subsf3|__divsf3|__fixuns|__fixdf|__fixsf|__floatun|__floatsf|__floatdf|__extendsfdf2|__truncdfsf2|std\.f32" "$OUT/preset_syms.txt" | grep -q .; then
        echo "FAIL double/soft-float helpers linked" >&2; exit 1
    fi
    if grep -E " (malloc|calloc|realloc|__blood_wasm_alloc)$" "$OUT/preset_syms.txt" | grep -q .; then
        echo "FAIL allocation symbol linked" >&2; exit 1
    fi
    echo "  ELF: no double/soft-float helpers, no allocator symbols"
else
    echo "  (pi32v2-nm not found; skipped ELF symbol check)"
fi

echo "ALL CUSTOM PRESET CHECKS PASSED"
