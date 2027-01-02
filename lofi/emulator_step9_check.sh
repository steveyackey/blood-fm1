#!/bin/sh
# Step 9 emulator verification: FM-1 as a composite USB-MIDI + UAC1 audio
# device. Checks enumeration/product strings/endpoints, USB-MIDI notes and
# note-off (host -> device), TRS MIDI coexistence, a long USB audio capture
# with 0 dropouts/overruns/underruns and the exact 44.1176 frames/ms cadence,
# USB-audio WAV sanity, GLO USB status, worst-block budget, sizes/symbols/RAM
# and host/device parity. Run in the dev shell or set FM1/BLOOD:
#   sh lofi/emulator_step9_check.sh [--skip-build]
# Environment: FM1=/tmp/fm1-usb USB_MS=10000 SKIP_PARITY=1
# Writes JSON/WAVs/screens under build/lofi/ (gitignored).
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

FM1=${FM1:-/tmp/fm1-usb}
BLOOD=${BLOOD:-blood}
OUT=${OUT:-build/lofi}
FWOUT=${FWOUT:-$OUT/fw}
USB_MS=${USB_MS:-10000}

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
    "$FM1" memory --session "$1" --addr 0x01C55400 --len 192 --json |
        python3 -c '
import json,sys,struct
b=bytes.fromhex(json.load(sys.stdin)["bytes"])
v=struct.unpack("<%dI"%(len(b)//4), b)
names=["blocks","worst_refill","worst_engine","last_refill","enable_cycle","peak_voices","pot","last_note","status","preset","voices","held"]+["macro%d"%i for i in range(7)]+["store_status","store_seq","preset_count","flags","chord_cfg","drone_bars","midi_channel","tuning_cents","midi_bytes","bpm_x100","drone_loops","bed_type","page","bar","beat_x100","engine","variant","usb_flags","usb_frames","usb_packets","usb_overruns","usb_underruns","usb_midi_rx","usb_midi_tx","usb_slip","usb_rate","usb_ctrl","usb_fifo","usb_midi_pkts"]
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
keys=["blocks","worst_refill","worst_engine","peak_voices","voices","held","status","last_note","midi_bytes","usb_flags","usb_frames","usb_packets","usb_overruns","usb_underruns","usb_midi_rx","usb_slip","usb_rate","usb_fifo","usb_ctrl"]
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

save_usb() {
    s=$1
    path=$2
    "$FM1" usb --session "$s" --wav "$path" --json > "${path%.wav}.json"
}

wav_check() {
    wav=$1
    mode=$2
    python3 - "$wav" "$mode" <<'PY'
import wave,struct,math,sys,json,hashlib
path,mode=sys.argv[1],sys.argv[2]
w=wave.open(path)
n=w.getnframes(); sr=w.getframerate(); ch=w.getnchannels(); sw=w.getsampwidth()
raw=w.readframes(n)
vals=struct.unpack('<'+'h'*(len(raw)//2), raw)
L=vals[0::2]; R=vals[1::2]
def rms(xs):
    if not xs: return 0.0
    return math.sqrt(sum(x*x for x in xs)/len(xs))/32768.0
def peak(xs):
    return max((abs(x) for x in xs), default=0)/32768.0
def width(l,r):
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
if mode in ('note_c4','usb_audio'):
    assert sr==44100 and ch==2 and sw==2, (sr,ch,sw)
    pk=peak(L); pkr=peak(R); rl=rms(L); rr=rms(R); st=width(L,R)
    start=max(0,len(L)-8820)
    m_c=goertzel(L,261.63,start,4410)
    m_e=goertzel(L,329.63,start,4410)
    m_a=goertzel(L,220.0,start,4410)
    h=hashlib.sha256(open(path,'rb').read()).hexdigest()
    print("  %s frames=%d sr=%d peakL=%.4f peakR=%.4f rmsL=%.4f rmsR=%.4f stereo=%.3f C4=%.4f E4=%.4f A3=%.4f sha256=%s" % (mode,n,sr,pk,pkr,rl,rr,st,m_c,m_e,m_a,h))
    assert n>=4000, "WAV too short"
    assert pk>0.02 and pkr>0.02, "channel peak too low"
    assert rl>0.004 and rr>0.004, "channel rms too low"
    assert st>0.01, "stereo width too low"
    assert m_c>0.001, "C4 fundamental missing"
    assert m_c>m_e*1.5 and m_c>m_a*1.5, "C4 not dominant over E4/A3"
else:
    raise SystemExit("unknown mode")
PY
}

assert_usb_enum() {
    jf=$1
    python3 - "$jf" <<'PY'
import json,sys
r=json.load(open(sys.argv[1]))
assert r["attached"] and r["configured"] and not r["failed"], r
assert r["host"]=="configured" and r["error"]==0
assert r["vid"]==0x1209 and r["pid"]==0x4C4F, (r["vid"],r["pid"])
assert r["product"]=="FM-1 LOFI", r["product"]
assert r["manufacturer"]=="FM-1" and r["serial"]=="LOFI-0001"
assert r["midi_in_ep"]==0x81 and r["midi_out_ep"]==0x01
assert r["audio_present"] and r["audio_iface"]==1 and r["audio_ep"]==0x82
assert r["audio_maxp"]==270 and r["audio_frame_bytes"]==6
assert r["audio_alt"] and r["audio_rate"]==44100 and r["audio_declared_rate"]==44100
assert r["audio_polls"]>0 and r["audio_packets"]==r["audio_polls"], (r["audio_polls"],r["audio_packets"])
assert r["audio_frames"]>0 and r["audio_bytes"]==r["audio_frames"]*6
assert r["audio_underruns"]==0 and r["audio_errors"]==0
assert r["audio_peak_l"]>0 and r["audio_peak_r"]>0
print("  usb enum: vid=0x%04x pid=0x%04x product=%s midi=0x81/0x01 audio_ep=0x%02x rate=%d polls=%d frames=%d packet_frames=%.4f" % (
    r["vid"],r["pid"],r["product"],r["audio_ep"],r["audio_rate"],r["audio_polls"],r["audio_frames"],
    r["audio_frames"]/max(1,r["audio_polls"])))
PY
}

echo "== 1. USB enumeration, composite interfaces and GLO status =="
S=s9_enum
new_session "$S"
"$FM1" run --session "$S" --ms 280 --json >/dev/null
save_usb "$S" "$OUT/step9_enum_usb.wav"
assert_usb_enum "$OUT/step9_enum_usb.json"
diag_expect "$S" "d['usb_flags']==15 and d['usb_rate']==44100 and d['usb_ctrl']>=13 and d['usb_packets']>0 and d['usb_overruns']==0 and d['usb_underruns']==0 and d['blocks']>50"
show_diag "$S"
# GLO page renders the USB summary line (USB ON A F... RX... TX... OV... SL...).
"$FM1" state --session "$S" --json > "$OUT/step9_enum_state.json"
python3 - "$OUT/step9_enum_state.json" <<'PY'
import json,sys
r=json.load(open(sys.argv[1]))
assert r["usb_manufacturer"]=="FM-1" and r["usb_serial"]=="LOFI-0001" and r["usb_product"]=="FM-1 LOFI"
assert r["usb_midi_in_ep"]==0x81 and r["usb_midi_out_ep"]==1
assert r["usb_audio_present"] and r["usb_audio_alt"] and r["usb_audio_ep"]==0x82
assert r["usb_audio_rate"]==44100 and r["usb_audio_channels"]==2 and r["usb_audio_bits"]==24
assert r["usb_audio_frames"]>0 and r["usb_audio_underruns"]==0 and r["usb_audio_errors"]==0
print("  state JSON: manufacturer=%s product=%s serial=%s audio_present=%s alt=%s rate=%d frames=%d" % (
    r["usb_manufacturer"],r["usb_product"],r["usb_serial"],r["usb_audio_present"],r["usb_audio_alt"],
    r["usb_audio_rate"],r["usb_audio_frames"]))
PY
"$FM1" input --session "$S" "300:GLO" "320:GLO^" --json >/dev/null
"$FM1" run --session "$S" --ms 180 --json >/dev/null
diag_expect "$S" "d['page']==1 and d['usb_flags']==15"
"$FM1" screen --session "$S" --out "$OUT/step9_glo_usb.png" --json >/dev/null
[ -s "$OUT/step9_glo_usb.png" ] || { echo "FAIL GLO USB screen missing"; exit 1; }
echo "PASS USB enumeration, product strings, composite interfaces and GLO USB status"

echo "== 2. USB-MIDI note from host changes lofi sound; note-off releases =="
S=s9_usb_midi
new_session "$S"
input "$S" "300:u903c64"
"$FM1" run --session "$S" --ms 900 --json >/dev/null
diag_expect "$S" "d['last_note']==60 and d['held']==1 and d['voices']>=1 and d['status']==0 and d['midi_bytes']==3 and d['usb_midi_rx']==3 and d['usb_midi_pkts']==1 and d['usb_flags']==15 and d['usb_overruns']==0 and d['usb_underruns']==0"
show_diag "$S"
save_usb "$S" "$OUT/step9_usb_midi.wav"
save_audio "$S" "$OUT/step9_usb_midi_audio.wav"
python3 - "$OUT/step9_usb_midi.json" <<'PY'
import json,sys
r=json.load(open(sys.argv[1]))
assert r["midi_out_packets"]==1 and r["midi_out_bytes"]==4
assert r["midi_in_bytes"]==0 and r["midi_pending"]==0
print("  USB-MIDI host->device: packets=%d bytes=%d" % (r["midi_out_packets"],r["midi_out_bytes"]))
PY
wav_check "$OUT/step9_usb_midi.wav" note_c4
wav_check "$OUT/step9_usb_midi_audio.wav" note_c4
# Note off from USB: 0x80 0x3c 0x00 on channel 1.
input "$S" "950:u803c00"
"$FM1" run --session "$S" --ms 260 --json >/dev/null
diag_expect "$S" "d['last_note']==60 and d['held']==0 and d['midi_bytes']==6 and d['usb_midi_rx']==6 and d['usb_midi_pkts']==2 and d['usb_flags']==15"
save_usb "$S" "$OUT/step9_usb_midi_off.wav"
python3 - "$OUT/step9_usb_midi_off.json" <<'PY'
import json,sys
r=json.load(open(sys.argv[1]))
assert r["midi_out_packets"]==2 and r["midi_out_bytes"]==8
assert r["audio_underruns"]==0 and r["audio_errors"]==0
PY
echo "PASS USB-MIDI note on/off from host changes sound and releases (C4 dominant in USB and line-out WAVs)"

echo "== 3. TRS MIDI in still works alongside USB audio =="
S=s9_trs
new_session "$S"
input "$S" "200:m903c64"
"$FM1" run --session "$S" --ms 850 --json >/dev/null
diag_expect "$S" "d['last_note']==60 and d['held']==1 and d['voices']>=1 and d['status']==0 and d['midi_bytes']==3 and d['usb_midi_rx']==0 and d['usb_midi_pkts']==0 and d['usb_flags']==15 and d['usb_overruns']==0 and d['usb_underruns']==0"
show_diag "$S"
save_audio "$S" "$OUT/step9_trs_midi_audio.wav"
wav_check "$OUT/step9_trs_midi_audio.wav" note_c4
save_usb "$S" "$OUT/step9_trs_usb.wav"
python3 - "$OUT/step9_trs_usb.json" <<'PY'
import json,sys
r=json.load(open(sys.argv[1]))
assert r["configured"] and r["audio_alt"] and r["audio_frames"]>0
assert r["audio_underruns"]==0 and r["audio_errors"]==0
print("  TRS session USB audio still streaming: frames=%d polls=%d" % (r["audio_frames"],r["audio_polls"]))
PY
echo "PASS TRS MIDI note works and USB audio streams concurrently"

echo "== 4. Long USB audio capture (${USB_MS} ms guest) =="
S=s9_usb_audio
new_session "$S"
input "$S" "300:u903c64"
start_sec=$(date +%s)
left_ms=$USB_MS
while [ "$left_ms" -gt 0 ]; do
    chunk=1000
    if [ "$left_ms" -lt "$chunk" ]; then chunk=$left_ms; fi
    "$FM1" run --session "$S" --ms "$chunk" --json >/dev/null
    left_ms=$((left_ms - chunk))
done
end_sec=$(date +%s)
wall_s=$((end_sec - start_sec))
save_usb "$S" "$OUT/step9_usb_audio.wav"
save_audio "$S" "$OUT/step9_usb_audio_out.wav"
python3 - "$OUT/step9_usb_audio.json" "$USB_MS" "$wall_s" <<'PY'
import json,sys
r=json.load(open(sys.argv[1]))
run_ms=int(sys.argv[2]); wall_s=int(sys.argv[3])
assert r["configured"] and r["audio_alt"] and r["audio_rate"]==44100
polls=r["audio_polls"]; packets=r["audio_packets"]; frames=r["audio_frames"]
assert polls>0 and packets==polls, (polls,packets)
assert r["audio_underruns"]==0 and r["audio_errors"]==0
assert r["audio_peak_l"]>1000 and r["audio_peak_r"]>1000
expected=(441176*polls)//10000
assert frames==expected, (frames,expected)
rate=frames*1000.0/polls
assert 44117.0 <= rate <= 44118.0, rate
print("  guest_ms=%d wall_s=%d polls=%d frames=%d expected=%d effective_rate=%.4f Hz underruns=%d errors=%d peakL=%d peakR=%d ring_frames=%d wav_frames=%d" % (
    run_ms,wall_s,polls,frames,expected,rate,r["audio_underruns"],r["audio_errors"],
    r["audio_peak_l"],r["audio_peak_r"],r["audio_ring_frames"],r["wav_frames"]))
if run_ms>=2000:
    assert polls >= run_ms-1000, (polls,run_ms)
PY
diag_expect "$S" "d['last_note']==60 and d['held']==1 and d['voices']>=1 and d['status']==0 and d['usb_flags']==15 and d['usb_overruns']==0 and d['usb_underruns']==0 and d['usb_rate']==44100 and d['usb_slip']>0 and d['usb_frames']>0"
show_diag "$S"
"$FM1" state --session "$S" --json > "$OUT/step9_usb_audio_state.json"
python3 - "$OUT/step9_usb_audio_state.json" <<'PY'
import json,sys
r=json.load(open(sys.argv[1]))
assert r["audio_dropouts"]==0 and r["audio_halves"]>0 and r["audio_peak"]>0.02
print("  line-out ALNK: peak=%.4f dropouts=%d halves=%d" % (r["audio_peak"],r["audio_dropouts"],r["audio_halves"]))
PY
wav_check "$OUT/step9_usb_audio.wav" usb_audio
wav_check "$OUT/step9_usb_audio_out.wav" note_c4
echo "PASS ${USB_MS} ms USB audio capture: 0 dropouts/overruns/underruns, exact 44/45 frame cadence"

echo "== 5. worst block under active USB audio =="
S=s9_worst
new_session "$S"
input "$S" "80:OCT+" "100:OCT+^" "130:OCT+" "150:OCT+^" "220:e1:16" "320:e6:16" "560:F3" "560:F#3" "560:G3" "560:G#3" "560:A3" "560:A#3" "560:B3" "560:C4" "560:C#4" "560:D4" "560:D#4" "560:E4"
"$FM1" run --session "$S" --ms 1100 --json >/dev/null
diag_expect "$S" "d['peak_voices']==12 and d['worst_refill']<=324950 and d['engine']==2 and d['usb_flags']==15 and d['usb_overruns']==0 and d['usb_underruns']==0"
show_diag "$S"
save_usb "$S" "$OUT/step9_worst_usb.wav"
python3 - "$OUT/step9_worst_usb.json" "$OUT/step9_worst_usb.wav" <<'PY'
import json,sys
r=json.load(open(sys.argv[1]))
assert r["audio_underruns"]==0 and r["audio_errors"]==0 and r["audio_polls"]>0
print("  worst block + USB: polls=%d packets=%d underruns=%d errors=%d" % (
    r["audio_polls"],r["audio_packets"],r["audio_underruns"],r["audio_errors"]))
PY
echo "PASS worst grain block within 35% budget with USB audio active"

echo "== 6. app/RAM sizes, single precision and no allocation symbols =="
python3 - <<'PY'
import os,sys
for path,limit in [("build/lofi/fw/fw.bin",400*1024),("build/lofi/fw/fw.fwsc",400*1024)]:
    n=os.path.getsize(path)
    if n>limit:
        print("size limit failed:",path,n,">",limit); sys.exit(1)
    print("  %s = %d B (limit 400 KiB = %d)"%(path,n,limit))
PY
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
    "$NM" -S "$FWOUT/fw.elf" > "$OUT/step9_syms.txt"
    if grep -E "__adddf3|__muldf3|__subdf3|__divdf3|__addsf3|__mulsf3|__subsf3|__divsf3|__fixuns|__fixdf|__fixsf|__floatun|__floatsf|__floatdf|__extendsfdf2|__truncdfsf2|std\.f32" "$OUT/step9_syms.txt" | grep -q .; then
        echo "FAIL double/soft-float helpers linked"; grep -E "__adddf3|__muldf3|__addsf3|__fixuns|__floatun|std\.f32|__extendsfdf2|__truncdfsf2" "$OUT/step9_syms.txt"; exit 1
    fi
    if grep -E " (malloc|calloc|realloc|__blood_wasm_alloc)$" "$OUT/step9_syms.txt" | grep -q .; then
        echo "FAIL allocation symbol linked"; grep -E " (malloc|calloc|realloc|__blood_wasm_alloc)$" "$OUT/step9_syms.txt"; exit 1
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
echo "PASS sizes, RAM estimate and symbol checks"

echo "== 7. host/device parity scripts (unchanged hashes) =="
if [ "${SKIP_PARITY:-0}" != "1" ]; then
    P_OUT=$(SKIP_BUILD=1 FM1="$FM1" BLOOD="$BLOOD" OUT="$OUT" sh lofi/parity_check.sh)
    echo "$P_OUT" | grep -q "79fff44f24bb39d7c128ff3435b6693f8967e363eb30f7d00dc2a96b8b41eb02" || { echo "FAIL step5 parity hash"; echo "$P_OUT"; exit 1; }
    P7_OUT=$(SKIP_BUILD=1 FM1="$FM1" BLOOD="$BLOOD" OUT="$OUT" sh lofi/step7_parity_check.sh)
    echo "$P7_OUT" | grep -q "3bed1a6915a66df0e9db04b5fa28030527843c9eb695dd50562636ac7d6af8fb" || { echo "FAIL step7 parity hash"; echo "$P7_OUT"; exit 1; }
    P8_OUT=$(SKIP_BUILD=1 FM1="$FM1" BLOOD="$BLOOD" OUT="$OUT" sh lofi/step8_parity_check.sh)
    echo "$P8_OUT" | grep -q "cff751b590c1f227823c6aca08a69d982962d7170285a1bc8f6d7752b52fab1e" || { echo "FAIL step8 keys parity hash"; echo "$P8_OUT"; exit 1; }
    echo "$P8_OUT" | grep -q "c97f160c756b5599176ef57f5dd1b1df05d19d0ac4187030c9363058e4943e3c" || { echo "FAIL step8 grain parity hash"; echo "$P8_OUT"; exit 1; }
    echo "  step5/7/8 parity hashes unchanged and byte-identical"
fi
echo "ALL STEP 9 EMULATOR CHECKS PASSED"
