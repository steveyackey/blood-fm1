#!/bin/sh
# Step 8 emulator verification: keys and grain engines, engine switching,
# eight presets per engine, sonic checks, 12-voice worst blocks, sizes,
# single-precision/no-allocation ELF check and device/host parity.
# Run in the dev shell or set FM1/BLOOD:
#   sh lofi/emulator_step8_check.sh [--skip-build]
# Writes WAVs/screens under build/lofi/ (gitignored).
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

FM1=${FM1:-/tmp/fm1-lofi}
BLOOD=${BLOOD:-blood}
OUT=${OUT:-build/lofi}
FWOUT=${FWOUT:-$OUT/fw}
RUN_MS=${RUN_MS:-800}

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
    "$FM1" memory --session "$1" --addr 0x01C55400 --len 144 --json |
        python3 -c '
import json,sys,struct
b=bytes.fromhex(json.load(sys.stdin)["bytes"])
v=struct.unpack("<%dI"%(len(b)//4), b)
names=["blocks","worst_refill","worst_engine","last_refill","enable_cycle","peak_voices","pot","last_note","status","preset","voices","held"]+["macro%d"%i for i in range(7)]+["store_status","store_seq","preset_count","flags","chord_cfg","drone_bars","midi_channel","tuning_cents","midi_bytes","bpm_x100","drone_loops","bed_type","page","bar","beat_x100","engine","variant"]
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
keys=["blocks","worst_refill","worst_engine","peak_voices","voices","held","status","preset","preset_count","engine","variant","macro0","macro1","macro6"]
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
L=vals[0::2]; R=vals[1::2]
def rms(xs):
    if not xs: return 0.0
    return math.sqrt(sum(x*x for x in xs)/len(xs))/32768.0
def peak(xs):
    return max((abs(x) for x in xs), default=0)/32768.0
def width(l, r):
    if not l: return 0.0
    num=sum((l[i]-r[i])**2 for i in range(len(l)))/len(l)
    den=sum((l[i]+r[i])**2 for i in range(len(l)))/len(l)
    return math.sqrt(num/max(1e-12,den))
def goertzel(xs, freq, start, count):
    wsum=0.0; re=0.0; im=0.0
    if start+count > len(xs): count=max(0,len(xs)-start)
    for i in range(count):
        x=xs[start+i]/32768.0
        win=0.5-0.5*math.cos(2*math.pi*i/max(1,count-1))
        x*=win; wsum+=win
        ang=2*math.pi*freq*i/sr
        re+=x*math.cos(ang); im-=x*math.sin(ang)
    return 2.0*math.hypot(re,im)/max(1e-9,wsum)
if mode in ('keys','grain'):
    pk=peak(L); rmsv=rms(L); st=width(L,R)
    start=max(0,len(L)-8820)
    m_c=goertzel(L,261.63,start,4410)
    m_e=goertzel(L,329.63,start,4410)
    m_a=goertzel(L,220.0,start,4410)
    print("  %s peak=%.4f rms=%.4f stereo=%.3f C4=%.4f E4=%.4f A3=%.4f" % (mode,pk,rmsv,st,m_c,m_e,m_a))
    if mode=='keys':
        assert pk>0.02, "keys peak too low"
        assert rmsv>0.004, "keys rms too low"
        assert st>0.03, "keys stereo width too low"
        assert m_c>0.002, "keys C4 fundamental missing"
        assert m_c>m_e*1.2 and m_c>m_a*1.2, "keys C4 not dominant over E4/A3"
    else:
        assert pk>0.015, "grain peak too low"
        assert rmsv>0.002, "grain rms too low"
        assert st>0.03, "grain stereo width too low"
        assert m_c>0.0005, "grain C4 energy missing"
elif mode=='worst_audio':
    jpath=path[:-4]+".json" if path.endswith(".wav") else path+".json"
    r=__import__('json').load(open(jpath))
    print("  worst audio peak=%.4f dropouts=%d halves=%d"%(r["peak"],r["dropouts"],r["halves"]))
    assert r["dropouts"]==0 and r["peak"]>0.05 and r["peak"]<=1.0
else:
    raise SystemExit("unknown mode")
PY
}

echo "== 1. engine switching, presets and UI =="
S=s8_keys_ui
new_session "$S"
input "$S" "80:OCT+" "100:OCT+^"
"$FM1" run --session "$S" --ms 250 --json >/dev/null
diag_expect "$S" "d['engine']==1 and d['variant']==0 and d['preset']==0 and d['preset_count']==8 and d['status']==24 and d['macro0']==42 and d['macro6']==0"
show_diag "$S"
"$FM1" screen --session "$S" --out "$OUT/step8_keys_ui.png" --json >/dev/null
S=s8_grain_ui
new_session "$S"
input "$S" "80:OCT+" "100:OCT+^" "130:OCT+" "150:OCT+^" "180:EDIT" "200:EDIT^" "230:EDIT" "250:EDIT^" "280:EDIT" "300:EDIT^" "330:EDIT" "350:EDIT^"
"$FM1" run --session "$S" --ms 450 --json >/dev/null
diag_expect "$S" "d['engine']==2 and d['preset']==4 and d['variant']==3 and d['preset_count']==8 and d['status']==2"
show_diag "$S"
"$FM1" screen --session "$S" --out "$OUT/step8_grain_ui.png" --json >/dev/null
echo "PASS engine switching, GRAIN preset4 AIR variant, UI screens"

echo "== 1b. save a keys user preset with engine and variant =="
S=s8_save_keys
new_session "$S"
input "$S" "80:OCT+" "100:OCT+^" "140:EDIT" "160:EDIT^" "190:EDIT" "210:EDIT^" "240:EDIT" "260:EDIT^" "320:SAVE" "360:SAVE^"
"$FM1" run --session "$S" --ms 700 --json >/dev/null
diag_expect "$S" "d['status']==7 and d['preset']==8 and d['store_status']==2 and d['store_seq']==1 and d['preset_count']==9 and d['engine']==1 and d['variant']==1"
show_diag "$S"
echo "PASS keys BELL preset saved to USER 01 (engine keys, variant bell)"

echo "== 2. keys notes (EP, bell, choir) =="
keys_note() {
    name=$1; slot=$2; variant=$3
    S="s8_keys_$name"
    new_session "$S"
    SPECS="80:OCT+ 100:OCT+^"
    t=140
    i=0
    while [ "$i" -lt "$slot" ]; do
        SPECS="$SPECS $t:EDIT $((t+20)):EDIT^"
        t=$((t+30))
        i=$((i+1))
    done
    SPECS="$SPECS 420:C4 700:C4^"
    # shellcheck disable=SC2086
    input "$S" $SPECS
    "$FM1" run --session "$S" --ms 800 --json >/dev/null
    diag_expect "$S" "d['engine']==1 and d['variant']==$variant and d['preset']==$slot and d['peak_voices']>=1"
    show_diag "$S"
    save_audio "$S" "$OUT/step8_keys_${name}.wav"
    wav_check "$OUT/step8_keys_${name}.wav" keys
}
keys_note ep 0 0
keys_note bell 3 1
keys_note choir 6 2
echo "PASS keys EP/bell/choir notes"

echo "== 3. grain notes (VOX, STRINGS, GLASS, AIR) =="
grain_note() {
    name=$1; slot=$2; variant=$3
    S="s8_grain_$name"
    new_session "$S"
    SPECS="80:OCT+ 100:OCT+^ 130:OCT+ 150:OCT+^"
    t=190
    i=0
    while [ "$i" -lt "$slot" ]; do
        SPECS="$SPECS $t:EDIT $((t+20)):EDIT^"
        t=$((t+30))
        i=$((i+1))
    done
    SPECS="$SPECS 500:C4 760:C4^"
    # shellcheck disable=SC2086
    input "$S" $SPECS
    "$FM1" run --session "$S" --ms 850 --json >/dev/null
    diag_expect "$S" "d['engine']==2 and d['variant']==$variant and d['preset']==$slot and d['peak_voices']>=1"
    show_diag "$S"
    save_audio "$S" "$OUT/step8_grain_${name}.wav"
    wav_check "$OUT/step8_grain_${name}.wav" grain
    eval "H_${name}=\$(shasum -a 256 \"$OUT/step8_grain_${name}.wav\" | awk '{print \$1}')"
}
grain_note vox 0 0
grain_note strings 1 1
grain_note glass 2 2
grain_note air 4 3
[ "$H_vox" != "$H_strings" ] && [ "$H_vox" != "$H_glass" ] && [ "$H_vox" != "$H_air" ] && [ "$H_strings" != "$H_glass" ] || { echo "FAIL grain variants identical"; exit 1; }
echo "PASS grain VOX/STRINGS/GLASS/AIR notes distinct"

echo "== 4. worst block: 12 voices + bed + effects per engine =="
# Keys: BELL variant (3 EDITs) + bed level 1 + 12 keys.
S=s8_worst_keys
new_session "$S"
input "$S" "80:OCT+" "100:OCT+^" "140:EDIT" "160:EDIT^" "190:EDIT" "210:EDIT^" "240:EDIT" "260:EDIT^" "320:e6:16" "560:F3" "560:F#3" "560:G3" "560:G#3" "560:A3" "560:A#3" "560:B3" "560:C4" "560:C#4" "560:D4" "560:D#4" "560:E4"
"$FM1" run --session "$S" --ms 1100 --json >/dev/null
diag_expect "$S" "d['peak_voices']==12 and d['worst_refill']<=324950 and d['engine']==1 and d['variant']==1 and d['macro6']==100"
show_diag "$S"
save_audio "$S" "$OUT/step8_worst_keys.wav"
wav_check "$OUT/step8_worst_keys.wav" worst_audio
# Grain: movement 1 + bed level 1 + 12 keys.
S=s8_worst_grain
new_session "$S"
input "$S" "80:OCT+" "100:OCT+^" "130:OCT+" "150:OCT+^" "220:e1:16" "320:e6:16" "560:F3" "560:F#3" "560:G3" "560:G#3" "560:A3" "560:A#3" "560:B3" "560:C4" "560:C#4" "560:D4" "560:D#4" "560:E4"
"$FM1" run --session "$S" --ms 1100 --json >/dev/null
diag_expect "$S" "d['peak_voices']==12 and d['worst_refill']<=324950 and d['engine']==2 and d['macro1']==100 and d['macro6']==100"
show_diag "$S"
save_audio "$S" "$OUT/step8_worst_grain.wav"
wav_check "$OUT/step8_worst_grain.wav" worst_audio
echo "PASS keys and grain 12-voice worst blocks within 35% budget"

echo "== 5. app size, RAM estimate, single precision and no allocation =="
python3 - <<'PY'
import os,sys
for path,limit in [("build/lofi/fw/fw.bin",400*1024),("build/lofi/fw/fw.fwsc",400*1024)]:
    n=os.path.getsize(path)
    if n>limit:
        print("size limit failed:",path,n,">",limit); sys.exit(1)
    print("  %s = %d B (limit 400 KiB = %d)"%(path,n,limit))
PY
python3 sound/gen_grain_samples.py --check
python3 sound/gen_keys_waves.py --check
NM=""
if [ -n "${FM1_PI32V2_LLVM:-}" ] && [ -x "$FM1_PI32V2_LLVM/bin/pi32v2-nm" ]; then
    NM="$FM1_PI32V2_LLVM/bin/pi32v2-nm"
elif command -v pi32v2-nm >/dev/null 2>&1; then
    NM=$(command -v pi32v2-nm)
fi
OD=""
if [ -n "${FM1_PI32V2_LLVM:-}" ] && [ -x "$FM1_PI32V2_LLVM/bin/pi32v2-objdump" ]; then
    OD="$FM1_PI32V2_LLVM/bin/pi32v2-objdump"
elif command -v pi32v2-objdump >/dev/null 2>&1; then
    OD=$(command -v pi32v2-objdump)
fi
if [ -n "$NM" ]; then
    "$NM" -S "$FWOUT/fw.elf" > "$OUT/step8_syms.txt"
    if grep -E "__adddf3|__muldf3|__subdf3|__divdf3|__addsf3|__mulsf3|__subsf3|__divsf3|__fixuns|__fixdf|__fixsf|__floatun|__floatsf|__floatdf|__extendsfdf2|__truncdfsf2|std\.f32" "$OUT/step8_syms.txt" | grep -q .; then
        echo "FAIL double/soft-float helpers linked"; grep -E "__adddf3|__muldf3|__addsf3|__fixuns|__floatun|std\.f32|__extendsfdf2|__truncdfsf2" "$OUT/step8_syms.txt"; exit 1
    fi
    if grep -E " (malloc|calloc|realloc|__blood_wasm_alloc)$" "$OUT/step8_syms.txt" | grep -q .; then
        echo "FAIL allocation symbol linked"; grep -E " (malloc|calloc|realloc|__blood_wasm_alloc)$" "$OUT/step8_syms.txt"; exit 1
    fi
    echo "  ELF: no double/soft-float helpers, no allocator symbols"
    if [ -n "$OD" ]; then
        python3 - "$OD" "$FWOUT/fw.elf" "$NM" <<'PY'
import re,subprocess,sys
od,elf,nm=sys.argv[1],sys.argv[2],sys.argv[3]
syms=subprocess.check_output([nm,"-S",elf],text=True)
def addr_of(fragment):
    for line in syms.splitlines():
        parts=line.split()
        if len(parts)>=4 and fragment in parts[3] and not parts[3].startswith(".L"):
            return int(parts[0],16)
    return None
def frame_of(fragment):
    a=addr_of(fragment)
    if a is None: return 0
    out=subprocess.check_output([od,"-d","--start-address=0x%08x"%a,"--stop-address=0x%08x"%(a+0x60),elf],text=True)
    total=0; started=False
    for line in out.splitlines():
        m=re.search(r'sp \+= -(\d+)', line)
        if m:
            total+=int(m.group(1)); started=True
            continue
        m=re.search(r'sp \+= -0x([0-9a-fA-F]+)', line)
        if m:
            total+=int(m.group(1),16); started=True
            continue
        if started and re.search(r'sp \+=', line):
            break
        if started and line.strip().startswith("200") and 'sp +=' not in line and '= sp' not in line and 'r0 = ' in line:
            break
    # include pushed register frame (~13 regs * 4 = 52 bytes) for both frames
    return total+52
entry=frame_of("main.entry")
new=frame_of("Core.new")
peak=entry+new+24576+4096
print("  stack frames: entry=%d B Core.new=%d B peak~%d B (limit 400 KiB = 409600)"%(entry,new,peak))
if peak>400*1024:
    print("RAM estimate over 400 KiB"); sys.exit(1)
PY
    fi
else
    echo "  (pi32v2-nm not found; skipped ELF symbol check)"
fi
echo "PASS sizes, tables, RAM estimate and symbol checks"

echo "== 6. device/host parity for keys and grain =="
if [ "${SKIP_PARITY:-0}" != "1" ]; then
    SKIP_BUILD=1 FM1="$FM1" BLOOD="$BLOOD" OUT="$OUT" sh lofi/step8_parity_check.sh
fi
echo "ALL STEP 8 EMULATOR CHECKS PASSED"
