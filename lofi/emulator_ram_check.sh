#!/bin/sh
# Step 4 emulator verification for the lofi RAM app:
#   - `fm1 fw build lofi.main_ram.entry --ram-app` output, SPEC 11.8 trailer,
#     size limit, entry 0x01C30000 and ELF symbol budgets (no fw.store,
#     no double/soft-float/allocator additions)
#   - boot the flat image at 0x01C30000 and check screen, audio, keys,
#     knobs, presets count, SAVE unavailable, MIDI/USB, safe mode,
#     zero dropouts and zero flash operations (state.bin flash_ops/changed
#     and untouched all-FF flash image)
# Run in the dev shell or set FM1/BLOOD:
#   sh lofi/emulator_ram_check.sh [--skip-build]
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

FM1=${FM1:-/tmp/fm1-ram}
BLOOD=${BLOOD:-blood}
OUT=${OUT:-build/lofi/ram}
SKIP_BUILD=0
while [ $# -gt 0 ]; do
    case "$1" in
        --skip-build) SKIP_BUILD=1 ;;
        *) echo "unknown argument $1" >&2; exit 2 ;;
    esac
    shift
done

mkdir -p "$OUT"
OUT=$(CDPATH= cd -- "$OUT" && pwd)
if [ "$SKIP_BUILD" != "1" ]; then
    "$FM1" fw build lofi.main_ram.entry --ram-app --out "$OUT" --quiet
fi

IMG="$OUT/fw.ram.bin"
ELF="$OUT/fw.ram.elf"
[ -s "$IMG" ] || { echo "FAIL missing $IMG"; exit 1; }
[ -s "$ELF" ] || { echo "FAIL missing $ELF"; exit 1; }

echo "== 1. RAM image trailer, size, entry and layout =="
python3 - "$IMG" "$ELF" <<'PY'
import sys, os, struct
img = open(sys.argv[1], 'rb').read()
assert len(img) >= 16, len(img)
assert len(img) <= 0x4FD80, len(img)
body, tr = img[:-8], img[-8:]
assert tr[:4] == b'APP1', tr[:4]
crc = 0
for b in body:
    crc ^= b << 8
    for _ in range(8):
        crc = ((crc << 1) ^ 0x1021) & 0xFFFF if crc & 0x8000 else (crc << 1) & 0xFFFF
stored = tr[4] | (tr[5] << 8)
assert stored == crc, (hex(stored), hex(crc))
assert tr[6] in (0, 1, 2) and tr[6] == 1, tr[6]
assert tr[7] == 1, tr[7]
print("  image=%d B max=0x4FD80 body=%d trailer=%s crc16=0x%04X board=%d format=%d" % (
    len(img), len(body), tr[:4].decode('ascii'), stored, tr[6], tr[7]))
print("  trailer bytes:", ' '.join('%02X' % x for x in tr))
print("  body ends at 0x%08X, trailer at 0x%08X..0x%08X (slot ends 0x01C7FD80)" % (
    0x01C30000 + len(body), 0x01C30000 + len(body), 0x01C30000 + len(img)))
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
RE=""
if [ -n "${FM1_PI32V2_LLVM:-}" ] && [ -x "$FM1_PI32V2_LLVM/bin/pi32v2-readelf" ]; then
    RE="$FM1_PI32V2_LLVM/bin/pi32v2-readelf"
elif command -v pi32v2-readelf >/dev/null 2>&1; then
    RE=$(command -v pi32v2-readelf)
fi
if [ -n "$NM" ]; then
    "$NM" -S "$ELF" > "$OUT/syms.txt"
    if grep -E "fw_fw\.store|fw_store|fw_fw\.flash|fw_flash" "$OUT/syms.txt" | grep -q .; then
        echo "FAIL RAM app links flash/store symbols"
        grep -E "fw_fw\.store|fw_store|fw_fw\.flash|fw_flash" "$OUT/syms.txt" | head
        exit 1
    fi
    if grep -E "__adddf3|__muldf3|__subdf3|__divdf3|__addsf3|__mulsf3|__subsf3|__divsf3|__fixuns|__fixdf|__fixsf|__floatun|__floatsf|__floatdf|__extendsfdf2|__truncdfsf2|std\.f32" "$OUT/syms.txt" | grep -q .; then
        echo "FAIL double/soft-float helpers linked"
        grep -E "__adddf3|__muldf3|__addsf3|__fixuns|__floatun|std\.f32|__extendsfdf2|__truncdfsf2" "$OUT/syms.txt" | head
        exit 1
    fi
    if grep -E " (malloc|calloc|realloc|__blood_wasm_alloc)$" "$OUT/syms.txt" | grep -q .; then
        echo "FAIL allocation symbol linked"
        grep -E " (malloc|calloc|realloc|__blood_wasm_alloc)$" "$OUT/syms.txt" | head
        exit 1
    fi
    echo "  ELF: no fw.store/fw.flash symbols, no double/soft-float helpers, no allocator symbols"
    if [ -n "$RE" ]; then
        "$RE" -h "$ELF" | grep -q "Entry point address:.*0x1c30000" || {
            echo "FAIL ELF entry is not 0x01C30000"; "$RE" -h "$ELF" | grep "Entry point"; exit 1; }
        "$RE" -S "$ELF" > "$OUT/sections.txt"
        python3 - "$OUT/sections.txt" <<'PY'
import re,sys
regions=[]
for line in open(sys.argv[1]):
    m=re.match(r'\s*\[\s*\d+\]\s+(\S+)\s+\S+\s+([0-9a-f]+)\s+[0-9a-f]+\s+([0-9a-f]+)\s+\S+\s+(\S*)',line)
    if not m: continue
    name,addr,size,flg=m.group(1),int(m.group(2),16),int(m.group(3),16),m.group(4)
    if 'A' in flg and size>0:
        regions.append((name,addr,addr+size))
for name,a,b in regions:
    if name in ('.entry','.text','.ram_big','.ram_mid','.rodata','.bss','.blood_trap'):
        print("  section %-10s 0x%08X..0x%08X (%d B)"%(name,a,b,b-a))
# static PROGBITS must not occupy the fixed DMA/scratch window
for name,a,b in regions:
    if name in ('.text','.ram_mid','.rodata','.ram_big'):
        assert not (a < 0x01C5C100 and b > 0x01C50000), (name,hex(a),hex(b))
assert any(n=='.ram_big' and a>=0x01C5C100 and b<=0x01C7FD80 for n,a,b in regions)
assert any(n=='.entry' and a==0x01C30000 for n,a,b in regions)
PY
    fi
    if [ -n "$OD" ]; then
        python3 - "$OD" "$ELF" "$NM" <<'PY'
import re,subprocess,sys
od,elf,nm=sys.argv[1],sys.argv[2],sys.argv[3]
syms=subprocess.check_output([nm,'-S',elf],text=True)
def sym(fragment):
    for line in syms.splitlines():
        p=line.split()
        if len(p)>=4 and fragment in p[3] and not p[3].startswith('.L'):
            return int(p[0],16)
    return None
def frame(fragment):
    a=sym(fragment)
    if a is None: return 0
    out=subprocess.check_output([od,'-d','--start-address=0x%08x'%a,'--stop-address=0x%08x'%(a+0x200),elf],text=True)
    tot=52; n=0
    for l in out.splitlines():
        m=re.search(r'sp \+= -(?:0x([0-9a-fA-F]+)|(\d+))',l)
        if m:
            tot += int(m.group(1),16) if m.group(1) else int(m.group(2)); n+=1
        elif n>0 and 'sp +=' in l:
            break
    return tot
entry=frame('lofi.main_ram.entry')
cnew=frame('lofi.core.Core.new')
stack_top=sym('__stack_top') or 0
stack_bottom=sym('__stack_bottom') or 0
print("  stack frames: entry=%d B Core.new=%d B peak=%d B; stack 0x%08X..0x%08X (%d B)"%(
    entry,cnew,entry+cnew,stack_bottom,stack_top,stack_top-stack_bottom))
if entry and cnew:
    assert entry+cnew <= stack_top-stack_bottom, "stack peak exceeds RAM stack region"
PY
    fi
else
    echo "  (pi32v2-nm not found; skipped ELF symbol/frame checks)"
fi

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"

diag_json() {
    "$FM1" memory --session "$1" --addr 0x01C55400 --len 192 --json |
        python3 -c '
import json,sys,struct
b=bytes.fromhex(json.load(sys.stdin)["bytes"])
v=struct.unpack("<%dI"%(len(b)//4), b)
names=["blocks","worst_refill","worst_engine","last_refill","enable_cycle","peak_voices","pot","last_note","status","preset","voices","held"]+["macro%d"%i for i in range(7)]+["store_status","store_seq","preset_count","flags","chord_cfg","drone_bars","midi_channel","tuning_cents","midi_bytes","bpm_x100","drone_loops","bed_type","page","bar","beat_x100","engine","variant","usb_flags","usb_frames","usb_packets","usb_overruns","usb_underruns","usb_midi_rx","usb_midi_tx","usb_slip","usb_rate","usb_ctrl","usb_fifo","usb_midi_pkts"]
print(json.dumps({names[i]: (v[i] if i<len(v) else 0) for i in range(len(names))}))
'
}
diag_expect() {
    session=$1; expr=$2
    J=$(diag_json "$session")
    python3 - "$J" "$expr" <<'PY'
import json,sys
d=json.loads(sys.argv[1])
if not eval(sys.argv[2],{"d": d}):
    print("diag check failed:", sys.argv[2]); print(json.dumps(d, sort_keys=True)); sys.exit(1)
PY
}
new_ram() {
    rm -rf ".fm1/$1"
    "$FM1" open "$IMG" --raw --entry 0x01C30000 --session "$1" --json >/dev/null
}
run_ram() {
    "$FM1" run --session "$1" --ms "$2" --json > "$OUT/$1.json"
    python3 - "$OUT/$1.json" <<'PY'
import json,sys
r=json.load(open(sys.argv[1]))
assert r["unknown_accesses"]["count"]==0, r["unknown_accesses"]
assert r["stopped"] in ("limit_guest",), r["stopped"]
assert not r["errors"], r["errors"]
PY
}
assert_no_flash() {
    python3 - "$1" <<'PY'
import sys,struct
s=sys.argv[1]
d=open(f".fm1/{s}/state.bin","rb").read()
found=False
for i in range(len(d)-4-0x100000-40):
    if d[i:i+4]==b'\x00\x00\x10\x00':
        chunk=d[i+4:i+4+0x100000]
        if chunk.count(0xff)>1000000:
            o=i+4+0x100000
            ta,tb,tc=struct.unpack_from('<III',d,o)
            if ta in (0x856014,0xB36014):
                off=i+4+0x100000+12
                off+=2
                off+=8
                off+=1
                plen=struct.unpack_from('<I',d,off)[0]
                off+=4+plen
                changed=d[off]; off+=1
                lo,hi,rev,ops,cut_at=struct.unpack_from('<IIIII',d,off)
                assert changed==0, f"{s}: flash_changed={changed}"
                assert ops==0 and rev==0, f"{s}: flash_ops={ops} rev={rev}"
                assert chunk.count(0xff)==0x100000, f"{s}: flash image changed"
                found=True
                break
assert found, f"{s}: flash image not found in state.bin"
print(f"  {s}: flash_ops=0 flash_changed=0 flash_revision=0 flash all 0xFF")
PY
}

echo "== 2. Boot RAM image: screen, audio, USB, built-ins only, no flash writes =="
S=ram_boot
new_ram "$S"
run_ram "$S" 300
diag_expect "$S" "d['blocks']>40 and d['preset_count']==8 and d['store_status']==0 and d['store_seq']==0 and d['status']==0 and d['usb_flags']==15"
"$FM1" state --session "$S" --json > "$OUT/ram_boot_state.json"
python3 - "$OUT/ram_boot_state.json" <<'PY'
import json,sys
r=json.load(open(sys.argv[1]))
assert r["display_lit"], r["display_lit"]
assert r["audio_halves"]>0 and r["audio_dropouts"]==0, (r["audio_halves"],r["audio_dropouts"])
print("  boot: display_lit=True audio_halves=%d dropouts=%d usb_configured=%s"%(r["audio_halves"],r["audio_dropouts"],r["usb_configured"]))
PY
"$FM1" screen --session "$S" --out "$OUT/ram_boot.png" --json >/dev/null
assert_no_flash "$S"
echo "PASS RAM boot, screen, audio/USB init, built-in preset count 8, no flash ops"

echo "== 3. Keys and knob play audio from the RAM app =="
S=ram_audio
new_ram "$S"
"$FM1" input --session "$S" "0:C4" "60:e0:4" --json >/dev/null
run_ram "$S" 800
diag_expect "$S" "d['last_note']==60 and d['held']==1 and d['voices']>=1 and d['macro0']==85 and d['preset_count']==8 and d['usb_flags']==15"
"$FM1" audio --session "$S" --wav "$OUT/ram_audio.wav" --json > "$OUT/ram_audio_audio.json"
python3 - "$OUT/ram_audio.wav" "$OUT/ram_audio_audio.json" <<'PY'
import json,struct,wave,math,sys
w=wave.open(sys.argv[1]); sr=w.getframerate(); n=w.getnframes()
raw=w.readframes(n); vals=struct.unpack('<'+'h'*(len(raw)//2),raw)
L=vals[0::2]; R=vals[1::2]
def goertzel(xs,freq,start,count):
    re=im=wsum=0.0
    if start+count>len(xs): count=max(0,len(xs)-start)
    for i in range(count):
        x=xs[start+i]/32768.0
        win=0.5-0.5*math.cos(2*math.pi*i/max(1,count-1))
        x*=win; wsum+=win; ang=2*math.pi*freq*i/sr
        re+=x*math.cos(ang); im-=x*math.sin(ang)
    return 2.0*math.hypot(re,im)/max(1e-9,wsum)
peak=max(abs(x) for x in L)/32768.0
start=max(0,len(L)-8820)
c4=goertzel(L,261.63,start,4410); e4=goertzel(L,329.63,start,4410); a3=goertzel(L,220.0,start,4410)
j=json.load(open(sys.argv[2]))
assert j["dropouts"]==0 and j["peak"]>0.02, j
assert peak>0.02, peak
assert c4>0.001 and c4>e4*1.5 and c4>a3*1.5, (c4,e4,a3)
print("  audio: frames=%d peakL=%.4f peak(JSON)=%.4f dropouts=%d C4=%.4f E4=%.4f A3=%.4f"%(n,peak,j["peak"],j["dropouts"],c4,e4,a3))
PY
"$FM1" state --session "$S" --json > "$OUT/ram_audio_state.json"
python3 - "$OUT/ram_audio_state.json" <<'PY'
import json,sys
r=json.load(open(sys.argv[1]))
assert r["display_lit"] and r["audio_dropouts"]==0
print("  state: display_lit=True audio_halves=%d dropouts=%d"%(r["audio_halves"],r["audio_dropouts"]))
PY
assert_no_flash "$S"
echo "PASS RAM keys/knob audio (C4 dominant, 0 dropouts) and no flash ops"

echo "== 4. SAVE shows unavailable, presets stay built-in, no flash ops =="
S=ram_save
new_ram "$S"
"$FM1" run --session "$S" --ms 120 --json >/dev/null
"$FM1" screen --session "$S" --out "$OUT/ram_save_before.png" --json >/dev/null
"$FM1" input --session "$S" "60:SAVE" "140:SAVE^" --json >/dev/null
run_ram "$S" 280
diag_expect "$S" "d['status']==224 and d['preset']==0 and d['preset_count']==8 and d['store_status']==0 and d['store_seq']==0"
"$FM1" screen --session "$S" --out "$OUT/ram_save_after.png" --json >/dev/null
if cmp -s "$OUT/ram_save_before.png" "$OUT/ram_save_after.png"; then
    echo "FAIL SAVE did not change the screen (unavailable overlay missing)"; exit 1
fi
# presets still browse among 8 built-ins only
"$FM1" input --session "$S" "600:EDIT" "650:EDIT^" --json >/dev/null
run_ram "$S" 350
diag_expect "$S" "d['status']==2 and d['preset']==1 and d['preset_count']==8"
assert_no_flash "$S"
echo "PASS SAVE -> status 224 + overlay, USER slots absent, 8 built-ins, no flash ops"

echo "== 5. TRS MIDI and USB-MIDI still feed the RAM app =="
S=ram_midi
new_ram "$S"
"$FM1" input --session "$S" "100:m903c64" --json >/dev/null
run_ram "$S" 500
diag_expect "$S" "d['last_note']==60 and d['held']==1 and d['voices']>=1 and d['midi_bytes']==3 and d['usb_flags']==15"
assert_no_flash "$S"
echo "PASS TRS MIDI note C4 works in RAM app, USB active, no flash ops"

echo "== 6. Safe mode from retained state (no store dependency) =="
S=ram_safe
new_ram "$S"
python3 - > "$OUT/ram_safe_state.hex" <<'PY'
import struct
def crc16(b):
    c=0
    for x in b:
        c^=x<<8
        for _ in range(8):
            c=((c<<1)^0x1021)&0xffff if c&0x8000 else (c<<1)&0xffff
    return c
head=struct.pack('<4sHHIIIIIIIII',b'SAFE',1,48,2,0,4,2,4,0,0,0,0)
print((head+struct.pack('<H',crc16(head))+b'\0\0').hex(' '))
PY
"$FM1" memory --session "$S" --write 0x01C7FD40 --bytes "$(cat "$OUT/ram_safe_state.hex")" --json >/dev/null
"$FM1" run --session "$S" --ms 150 --json >/dev/null
diag_expect "$S" "d['status']==256 and d['preset']==3"
"$FM1" state --session "$S" --json > "$OUT/ram_safe_state.json"
python3 - "$OUT/ram_safe_state.json" <<'PY'
import json,sys
r=json.load(open(sys.argv[1]))
assert r["display_lit"] and r["audio_halves"]==0
print("  safe: display_lit=True audio_halves=0 status=0x100 boot_count=3")
PY
assert_no_flash "$S"
echo "PASS RAM safe mode (retained state at 0x01C7FD40), audio off, no flash ops"

echo "ALL RAM APP EMULATOR CHECKS PASSED"
