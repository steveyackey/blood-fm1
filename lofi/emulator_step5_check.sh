#!/bin/sh
# Step 5 emulator verification: flash store power-cut/fallback, lofi SAVE and
# presets, safe boot counter/safe screen, download combo. Uses FM1 (default
# /tmp/fm1-lofi) and builds lofi.main + two probe entries with the unchanged
# firmware toolchain. Run from anywhere; sessions live in a temp dir.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
FM1=${FM1:-/tmp/fm1-lofi}
BUILD=${STEP5_BUILD:-/tmp/fm1-step5}
mkdir -p "$BUILD"
cd "$ROOT"
"$FM1" fw build lofi.main.entry --out "$BUILD/lofi" --fwsc --quiet
"$FM1" fw build lofi.probe_store.entry --out "$BUILD/probe_store" --fwsc --quiet
"$FM1" fw build lofi.probe_safe.entry --out "$BUILD/probe_safe" --fwsc --quiet

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"

json_field() {
    python3 -c 'import json,sys; r=json.load(sys.stdin); print(eval(sys.argv[1],{"r":r}))' "$1"
}

u32_at() {
    "$FM1" memory --session "$1" --addr "$2" --len "$3" --json |
        python3 -c 'import json,sys,struct; b=bytes.fromhex(json.load(sys.stdin)["bytes"]); print(" ".join(str(x) for x in struct.unpack("<%dI"%(len(b)//4),b)))'
}

# ---------------------------------------------------------------------------
# 1. fw.store via probe_store: save, reboot, power cut at every op (1..5) keeps
#    the old copy; cut 6 (past the 5 ops) completes the new copy.
rm -rf .fm1/ps
"$FM1" open "$BUILD/probe_store/fw.fwsc" --session ps --json >/dev/null
"$FM1" memory --session ps --write 0x01C60000 --bytes 01000000 --json >/dev/null
"$FM1" run --session ps --ms 5 --json >/dev/null || true
"$FM1" memory --session ps --write 0x01C60000 --bytes 02000000 --json >/dev/null
"$FM1" run --session ps --ms 5 --json >/dev/null || true
OLD=$(u32_at ps 0x01C60020 48)
echo "$OLD" | grep -q '^2 .* 1 1 1 1 0 1 16384 0$' || { echo "FAIL probe_store initial load: $OLD"; exit 1; }
echo "PASS store initial save+load seq=1 copy=1 macro0=0.25"

# reboot via soft reset command 3, then load again
"$FM1" memory --session ps --write 0x01C60000 --bytes 03000000 --json >/dev/null
RST=$("$FM1" run --session ps --ms 5 --json | json_field 'r["stopped"]' || true)
[ "$RST" = "watchdog_reset" ] || { echo "FAIL probe_store soft reset: $RST"; exit 1; }
"$FM1" memory --session ps --write 0x01C60000 --bytes 02000000 --json >/dev/null
"$FM1" run --session ps --ms 5 --json >/dev/null || true
AFTER=$(u32_at ps 0x01C60020 48)
echo "$AFTER" | grep -q '^2 .* 1 1 1 1 0 1 16384 0$' || { echo "FAIL probe_store load after soft reset: $AFTER"; exit 1; }
echo "PASS store load after soft reset"

# second save (variant 1, macro0 0.75), cut each of its 5 flash ops
for cut in 1 2 3 4 5; do
    "$FM1" memory --session ps --write 0x01C60004 --value 1 --width 4 --json >/dev/null
    "$FM1" memory --session ps --write 0x01C60000 --bytes 01000000 --json >/dev/null
    FM1_FLASH_CUT=$cut "$FM1" run --session ps --ms 5 --json >/dev/null
    SAVED=$(u32_at ps 0x01C60020 16)
    echo "$SAVED" | grep -q '^1 0 ' || { echo "FAIL cut=$cut expected save failure: $SAVED"; exit 1; }
    # reboot and load: old copy A seq=1/macro0=0.25 must survive
    "$FM1" memory --session ps --write 0x01C60000 --bytes 03000000 --json >/dev/null
    "$FM1" run --session ps --ms 5 --json >/dev/null || true
    "$FM1" memory --session ps --write 0x01C60000 --bytes 02000000 --json >/dev/null
    "$FM1" run --session ps --ms 5 --json >/dev/null || true
    GOT=$(u32_at ps 0x01C60020 48)
    echo "$GOT" | grep -q '^2 .* 1 1 1 1 0 1 16384 0$' || { echo "FAIL cut=$cut old copy lost: $GOT"; exit 1; }
    echo "PASS store power cut op=$cut -> old preset survives reboot"
done

# cut 6 is past the 5 operations: new copy B seq=2/macro0=0.75 must be active
"$FM1" memory --session ps --write 0x01C60004 --value 1 --width 4 --json >/dev/null
"$FM1" memory --session ps --write 0x01C60000 --bytes 01000000 --json >/dev/null
FM1_FLASH_CUT=6 "$FM1" run --session ps --ms 5 --json >/dev/null
SAVED=$(u32_at ps 0x01C60020 16)
echo "$SAVED" | grep -q '^1 1 2 2$' || { echo "FAIL cut=6 expected new save seq=2 copy=2: $SAVED"; exit 1; }
"$FM1" memory --session ps --write 0x01C60000 --bytes 03000000 --json >/dev/null
"$FM1" run --session ps --ms 5 --json >/dev/null || true
"$FM1" memory --session ps --write 0x01C60000 --bytes 02000000 --json >/dev/null
"$FM1" run --session ps --ms 5 --json >/dev/null || true
GOT=$(u32_at ps 0x01C60020 48)
echo "$GOT" | grep -q '^2 .* 1 2 2 1 1 1 49151 1$' || { echo "FAIL cut=6 new copy not active: $GOT"; exit 1; }
echo "PASS store cut=6 -> new preset survives reboot (seq=2 copy=2)"

# ---------------------------------------------------------------------------
# 2. lofi main SAVE: idle save succeeds, second save cut fails and keeps old
rm -rf .fm1/lf
"$FM1" open "$BUILD/lofi/fw.fwsc" --session lf --json >/dev/null
"$FM1" input --session lf 120:SAVE 200:SAVE^ 320:SAVE 400:SAVE^ --json >/dev/null
FM1_FLASH_CUT=6 "$FM1" run --session lf --ms 500 --json >/dev/null
DIAG=$(u32_at lf 0x01C55400 88)
# status=9 (SAVE: FAIL), preset=8 (USER 01), store_status=3, store_seq=1, count=9
echo "$DIAG" | grep -q '^[0-9]* [0-9]* [0-9]* [0-9]* [0-9]* 0 900 0 9 8 0 0 60 60 45 60 45 48 0 3 1 9$' || { echo "FAIL lofi save/second cut: $DIAG"; exit 1; }
echo "PASS lofi SAVE -> USER 01, second save cut keeps old seq=1"

rm -rf .fm1/lfs
"$FM1" open "$BUILD/lofi/fw.fwsc" --session lfs --json >/dev/null
"$FM1" input --session lfs 120:SAVE 200:SAVE^ 320:SAVE 400:SAVE^ --json >/dev/null
"$FM1" run --session lfs --ms 500 --json >/dev/null || true
DIAG=$(u32_at lfs 0x01C55400 88)
# status=7 (SAVE: OK), preset=8, store_status=2, store_seq=2, count=9
echo "$DIAG" | grep -q '^[0-9]* [0-9]* [0-9]* [0-9]* [0-9]* 0 900 0 7 8 0 0 60 60 45 60 45 48 0 2 2 9$' || { echo "FAIL lofi two saves: $DIAG"; exit 1; }
echo "PASS lofi SAVE twice -> seq=2 USER 01 count=9"

# ---------------------------------------------------------------------------
# 3. fw.safe boot counter: two failed starts then SAFE MODE screen (audio off)
rm -rf .fm1/pf
"$FM1" open "$BUILD/probe_safe/fw.fwsc" --session pf --json >/dev/null
"$FM1" run --session pf --ms 5 --json >/dev/null || true
D1=$(u32_at pf 0x01C60080 32)
echo "$D1" | grep -q '^0 1 ' || { echo "FAIL safe boot1: $D1"; exit 1; }
"$FM1" run --session pf --ms 5 --json >/dev/null || true
D2=$(u32_at pf 0x01C60080 32)
echo "$D2" | grep -q '^0 2 64 2 64 1 1 1$' || { echo "FAIL safe boot2: $D2"; exit 1; }
"$FM1" run --session pf --ms 20 --json >/dev/null || true
D3=$(u32_at pf 0x01C60080 32)
echo "$D3" | grep -q '^1 3 64 2 64 1 1 2$' || { echo "FAIL safe boot3: $D3"; exit 1; }
SCR=$("$FM1" state --session pf --json)
echo "$SCR" | grep -q '"display_lit":true' || { echo "FAIL safe screen not lit"; exit 1; }
echo "$SCR" | grep -q '"audio_halves":0' || { echo "FAIL safe screen started audio"; exit 1; }
echo "PASS safe boot counter: two failed starts -> SAFE MODE, audio off"

# ---------------------------------------------------------------------------
# 4. lofi main enters safe screen from retained state (boot_count=2)
python3 - <<'PY' > "$WORK/state.hex"
import struct
def crc16(b):
    c=0
    for x in b:
        c ^= x<<8
        for _ in range(8):
            c = ((c<<1)^0x1021)&0xffff if c&0x8000 else (c<<1)&0xffff
    return c
head=struct.pack('<4sHHIIIIIIIII', b'SAFE', 1, 48, 2, 0, 4, 2, 4, 0, 0, 0, 0)
print((head+struct.pack('<H', crc16(head))+b'\0\0').hex(' '))
PY
rm -rf .fm1/lsafe
"$FM1" open "$BUILD/lofi/fw.fwsc" --session lsafe --json >/dev/null
"$FM1" memory --session lsafe --write 0x01C1F000 --bytes "$(cat "$WORK/state.hex")" --json >/dev/null
"$FM1" run --session lsafe --ms 150 --json >/dev/null || true
DIAG=$(u32_at lsafe 0x01C55400 88)
echo "$DIAG" | grep -q '^0 .* 256 3 0 0 ' || { echo "FAIL lofi safe mode diag: $DIAG"; exit 1; }
ST=$("$FM1" state --session lsafe --json)
echo "$ST" | grep -q '"display_lit":true' || { echo "FAIL lofi safe screen not lit"; exit 1; }
echo "$ST" | grep -q '"audio_halves":0' || { echo "FAIL lofi safe screen started audio"; exit 1; }
echo "PASS lofi SAFE MODE screen from retained state, audio off"

# ---------------------------------------------------------------------------
# 5. lofi DOWNLOAD MODE combo REC+PLAY at power-on
rm -rf .fm1/ldl
"$FM1" open "$BUILD/lofi/fw.fwsc" --session ldl --json >/dev/null
"$FM1" input --session ldl 0:REC 0:PLAY --json >/dev/null
DLRUN=$("$FM1" run --session ldl --ms 200 --json || true)
echo "$DLRUN" | grep -q '"stopped":"watchdog_reset"' || { echo "FAIL download reset: $DLRUN"; exit 1; }
echo "$DLRUN" | grep -q 'cause 0x40' || { echo "FAIL download soft reset cause: $DLRUN"; exit 1; }
DIAG=$(u32_at ldl 0x01C55400 88)
echo "$DIAG" | grep -q '^0 .* 257 0 0 0 ' || { echo "FAIL lofi download mode diag: $DIAG"; exit 1; }
MARK=$("$FM1" memory --session ldl --addr 0x01C7FD80 --len 16 --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["bytes"])')
[ "$MARK" = "75 73 62 5f 75 70 64 61 74 65 5f 6d 6f 64 65 00" ] || { echo "FAIL download marker: $MARK"; exit 1; }
ST=$("$FM1" state --session ldl --json)
echo "$ST" | grep -q '"display_lit":true' || { echo "FAIL download screen not lit"; exit 1; }
echo "$ST" | grep -q '"audio_halves":0' || { echo "FAIL download mode started audio"; exit 1; }
echo "PASS lofi DOWNLOAD MODE combo REC+PLAY -> marker + soft reset, audio off"

echo "ALL STEP 5 EMULATOR CHECKS PASSED"
