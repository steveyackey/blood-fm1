#!/bin/sh
# Step 7 emulator verification: TRS MIDI notes/chords, hold, drone loop,
# bed noise/level, pad-note learn, MIDI clock follow, GLO settings, budgets.
# Run in the dev shell or set FM1/BLOOD:
#   sh lofi/emulator_step7_check.sh
# Writes WAVs/screens under build/lofi/ (gitignored).
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

FM1=${FM1:-/tmp/fm1-lofi}
BLOOD=${BLOOD:-blood}
OUT=${OUT:-build/lofi}
FWOUT=${FWOUT:-$OUT/fw}
DUR=${DUR:-500}

mkdir -p "$OUT"
while [ $# -gt 0 ]; do
    case "$1" in
        --skip-build) SKIP_BUILD=1 ;;
        *) echo "unknown argument $1" >&2; exit 2 ;;
    esac
    shift
done

if [ "${SKIP_BUILD:-0}" != "1" ]; then
    "$FM1" fw build lofi.main.entry --out "$FWOUT" --fwsc --quiet
fi

diag_json() {
    "$FM1" memory --session "$1" --addr 0x01C55400 --len 136 --json |
        python3 -c '
import json,sys,struct
b=bytes.fromhex(json.load(sys.stdin)["bytes"])
v=struct.unpack("<%dI"%(len(b)//4), b)
names=["blocks","worst_refill","worst_engine","last_refill","enable_cycle","peak_voices","pot","last_note","status","preset","voices","held"]+["macro%d"%i for i in range(7)]+["store_status","store_seq","preset_count","flags","chord_cfg","drone_bars","midi_channel","tuning_cents","midi_bytes","bpm_x100","drone_loops","bed_type","page","bar","beat_x100"]
d={names[i]: (v[i] if i<len(v) else 0) for i in range(len(names))}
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

show_diag() {
    session=$1
    J=$(diag_json "$session")
    python3 - "$J" <<'PY'
import json,sys
d=json.loads(sys.argv[1])
keys=["blocks","worst_refill","worst_engine","peak_voices","voices","held","status","flags","chord_cfg","drone_bars","midi_channel","tuning_cents","midi_bytes","bpm_x100","drone_loops","bed_type","page","bar","beat_x100"]
print("  " + " ".join("%s=%s"%(k,d[k]) for k in keys))
PY
}

new_session() {
    rm -rf ".fm1/$1"
    "$FM1" open "$FWOUT/fw.fwsc" --session "$1" --json >/dev/null
}

input() {
    s=$1
    shift
    "$FM1" input --session "$s" "$@" --json >/dev/null
}

save_audio() {
    s=$1
    path=$2
    "$FM1" audio --session "$s" --wav "$path" --json > "${path%.wav}.json"
}

wav_check() {
    wav=$1
    mode=$2
    python3 - "$wav" "$mode" <<'PY'
import wave,struct,math,sys
path,mode=sys.argv[1],sys.argv[2]
w=wave.open(path)
n=w.getnframes(); sr=w.getframerate()
raw=w.readframes(n)
vals=struct.unpack('<'+'h'*(len(raw)//2), raw)
L=vals[0::2]
def rms(xs):
    if not xs: return 0.0
    return math.sqrt(sum(x*x for x in xs)/len(xs))/32768.0
def peak(xs):
    return max((abs(x) for x in xs), default=0)/32768.0
def goertzel(xs, freq, start, count):
    # DFT magnitude at freq over Hann-windowed window
    wsum=0.0; re=0.0; im=0.0
    if start+count > len(xs): count=max(0,len(xs)-start)
    for i in range(count):
        x=xs[start+i]/32768.0
        win=0.5-0.5*math.cos(2*math.pi*i/max(1,count-1))
        x*=win; wsum+=win
        ang=2*math.pi*freq*i/sr
        re+=x*math.cos(ang); im-=x*math.sin(ang)
    return 2.0*math.hypot(re,im)/max(1e-9,wsum)
if mode=='note_c4':
    start=max(0,len(L)-8820)
    mag=goertzel(L,261.63,start,4410)
    mag2=goertzel(L,329.63,start,4410)
    mag3=goertzel(L,220.0,start,4410)
    print("  C4_peak=%.3f rms=%.4f goertzel_C4=%.4f E4=%.4f A3=%.4f"%(peak(L),rms(L),mag,mag2,mag3))
    assert peak(L)>0.02, "audio peak too low"
    assert mag>0.002 and mag>mag2*1.5 and mag>mag3*1.5, "C4 frequency not dominant"
elif mode=='chord':
    start=max(0,len(L)-8820)
    m_c=goertzel(L,261.63,start,4410)
    m_e=goertzel(L,329.63,start,4410)
    m_g=goertzel(L,392.0,start,4410)
    m_d=goertzel(L,293.66,start,4410)
    print("  chord rms=%.4f C4=%.4f E4=%.4f G4=%.4f D4=%.4f"%(rms(L),m_c,m_e,m_g,m_d))
    assert peak(L)>0.02
    assert m_c>0.0015 and m_e>0.0015 and m_g>0.0015, "chord notes missing"
    assert min(m_c,m_e,m_g)>m_d*1.2, "chord not distinct from D4"
elif mode=='continuous':
    blocks=[]
    for i in range(0,len(L)-128,128):
        blocks.append(peak(L[i:i+128]))
    if not blocks: blocks=[0.0]
    m=min(blocks); avg=sum(blocks)/len(blocks)
    print("  continuous blocks=%d min_block_peak=%.5f avg_block_peak=%.5f peak=%.4f"%(len(blocks),m,avg,peak(L)))
    assert peak(L)>0.02
    assert m>0.002, "drone has a silent block"
    assert avg>0.005, "drone too quiet"
elif mode=='bed':
    print("  bed rms=%.4f peak=%.4f"%(rms(L),peak(L)))
    assert peak(L)>0.005
else:
    print("  wav frames=%d peak=%.4f rms=%.4f"%(n,peak(L),rms(L)))
PY
}

echo "== 1. TRS MIDI note C4 (UART1) =="
S=s7_midi
new_session "$S"
input "$S" "100:m903c64"
"$FM1" run --session "$S" --ms 400 --json >/dev/null
diag_expect "$S" "d['last_note']==60 and d['midi_bytes']==3 and d['held']==1 and d['voices']>=1 and d['status']==0"
show_diag "$S"
save_audio "$S" "$OUT/step7_midi_c4.wav"
wav_check "$OUT/step7_midi_c4.wav" note_c4
echo "PASS MIDI note C4"

echo "== 2. chord + hold via panel buttons (ENV/SEL) =="
S=s7_chord
new_session "$S"
input "$S" "100:ENV" "120:ENV^" "140:SEL" "160:SEL^" "200:C4" "260:C4^"
"$FM1" run --session "$S" --ms 420 --json >/dev/null
diag_expect "$S" "d['held']==3 and d['voices']>=3 and d['flags']&3==3 and d['last_note']==60 and d['chord_cfg']==0"
show_diag "$S"
save_audio "$S" "$OUT/step7_chord_hold.wav"
wav_check "$OUT/step7_chord_hold.wav" chord
# A new key gesture replaces the latched chord; releasing keys keeps it latched.
input "$S" "500:E4" "560:E4^"
"$FM1" run --session "$S" --ms 300 --json >/dev/null
diag_expect "$S" "d['held']==3 and d['last_note']==64"
show_diag "$S"
echo "PASS chord + hold and replacement"

echo "== 3. drone sustains and loops on bar boundary =="
S=s7_drone
new_session "$S"
input "$S" "80:LFO" "100:LFO^"
"$FM1" run --session "$S" --ms 2400 --json >/dev/null
diag_expect "$S" "d['flags']&4==4 and d['drone_bars']==1 and d['drone_loops']>=1 and d['held']==1 and d['voices']>=1 and d['bar']>=1"
show_diag "$S"
save_audio "$S" "$OUT/step7_drone.wav"
wav_check "$OUT/step7_drone.wav" continuous
echo "PASS drone continuous across bar boundary"

echo "== 4. bed level knob and bed types =="
S=s7_bed
new_session "$S"
input "$S" "40:e6:16"
"$FM1" run --session "$S" --ms 450 --json >/dev/null
diag_expect "$S" "d['macro6']==100 and d['bed_type']==0 and d['status']==0"
show_diag "$S"
save_audio "$S" "$OUT/step7_bed_vinyl.wav"
wav_check "$OUT/step7_bed_vinyl.wav" bed
H1=$(shasum -a 256 "$OUT/step7_bed_vinyl.wav" | awk '{print $1}')
# GLO encoder 6 cycles bed type to RAIN; encoder click starts 2 blocks early.
input "$S" "450:GLO" "470:GLO^" "490:e6:1"
"$FM1" run --session "$S" --ms 760 --json >/dev/null
diag_expect "$S" "d['bed_type']==1 and d['page']==1"
save_audio "$S" "$OUT/step7_bed_rain.wav"
wav_check "$OUT/step7_bed_rain.wav" bed
H2=$(shasum -a 256 "$OUT/step7_bed_rain.wav" | awk '{print $1}')
[ "$H1" != "$H2" ] || { echo "FAIL bed type change hash unchanged"; exit 1; }
echo "  vinyl=$H1"
echo "  rain =$H2"
echo "PASS bed level and type"

echo "== 5. pad notes / MIDI learn =="
S=s7_pad
new_session "$S"
input "$S" "80:ENV" "100:ENV^" "120:ARP" "140:ARP^" "160:C4" "180:C4^" "220:REC" "240:REC^" "300:m902464" "380:m902464"
"$FM1" run --session "$S" --ms 520 --json >/dev/null
diag_expect "$S" "d['status']==18 and d['last_note']==36 and d['held']==4 and d['voices']>=4 and d['flags']&2==2 and d['flags']&32==0 and d['chord_cfg']==1"
show_diag "$S"
save_audio "$S" "$OUT/step7_pad_learn.wav"
wav_check "$OUT/step7_pad_learn.wav" bed
echo "PASS pad note learn -> stored 7th chord"

echo "== 6. MIDI clock follow and bar timing =="
S=s7_clock
new_session "$S"
SPECS=$(python3 - <<'PY'
specs=["100:mfa"]
t=120.8333
for i in range(25):
    specs.append("%d:mf8"%round(t))
    t+=20.8333
print(" ".join(specs))
PY
)
# shellcheck disable=SC2086
input "$S" $SPECS
"$FM1" run --session "$S" --ms 700 --json >/dev/null
diag_expect "$S" "d['midi_bytes']==26 and d['bpm_x100']>=11800 and d['bpm_x100']<=12200 and d['flags']&16==16"
show_diag "$S"
# 96 clocks = one bar at 24 ppqn.
S=s7_clock_bar
new_session "$S"
SPECS=$(python3 - <<'PY'
specs=["100:mfa"]
t=120.8333
for i in range(96):
    specs.append("%d:mf8"%round(t))
    t+=20.8333
print(" ".join(specs))
PY
)
# shellcheck disable=SC2086
input "$S" $SPECS
# Split runs to stay under the emulator's per-call wall-time guard.
"$FM1" run --session "$S" --ms 1000 --json >/dev/null
"$FM1" run --session "$S" --ms 1200 --json >/dev/null
diag_expect "$S" "d['midi_bytes']==97 and d['bpm_x100']>=11800 and d['bpm_x100']<=12200 and d['bar']==1"
show_diag "$S"
echo "PASS MIDI clock tempo and bar boundary"

echo "== 7. GLO page settings =="
S=s7_glo
new_session "$S"
input "$S" "100:GLO" "140:GLO^" "180:e0:1" "220:e1:2" "260:e2:1" "300:e3:1" "340:e4:1" "380:e5:1" "420:e6:1"
"$FM1" run --session "$S" --ms 500 --json >/dev/null
diag_expect "$S" "d['page']==1 and d['midi_channel']==1 and d['tuning_cents']==10 and d['flags']&64==64 and d['flags']&8==8 and d['flags']&16==0 and d['chord_cfg']==256 and d['bed_type']==1"
show_diag "$S"
"$FM1" screen --session "$S" --out "$OUT/step7_glo.png" --json >/dev/null
echo "PASS GLO settings and screen"

echo "== 8. worst block: 12 voices + bed + drone + effects =="
S=s7_worst
new_session "$S"
input "$S" "30:e6:16" "60:LFO" "80:LFO^" "100:F3" "100:F#3" "100:G3" "100:G#3" "100:A3" "100:A#3" "100:B3" "100:C4" "100:C#4" "100:D4" "100:D#4" "100:E4"
"$FM1" run --session "$S" --ms 500 --json >/dev/null
diag_expect "$S" "d['peak_voices']==12 and d['macro6']==100 and d['flags']&4==4 and d['worst_refill']<=324950"
show_diag "$S"
save_audio "$S" "$OUT/step7_worst.wav"
python3 - "$OUT/step7_worst.json" <<'PY'
import json,sys
r=json.load(open(sys.argv[1]))
print("  worst audio peak=%.4f dropouts=%d halves=%d"%(r["peak"],r["dropouts"],r["halves"]))
assert r["dropouts"]==0 and r["peak"]>0.05
PY
echo "PASS worst block within 35% budget"

echo "== 9. repeatable GLO + host/device parity =="
if [ "${SKIP_PARITY:-0}" != "1" ]; then
    SKIP_BUILD=1 FM1="$FM1" BLOOD="$BLOOD" OUT="$OUT" sh lofi/step7_parity_check.sh
fi
echo "ALL STEP 7 EMULATOR CHECKS PASSED"
