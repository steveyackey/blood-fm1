---
name: lofi-presets
description: Create, validate, audition, bake, live-load and save custom lofi presets for the FM-1 firmware and emulator. Use when asked to add or edit a lofi preset, change built-in pad/keys/grain presets, generate lofi/preset_data.blood, render a preset to WAV, send live preset SysEx over TRS/USB-MIDI, or test custom presets in fm1.
---

# Custom lofi presets (files, host tool, live SysEx)

Work from the workspace root inside the dev shell (`nix develop`). Default
built-ins must stay unchanged unless the user asks to edit them: 24 presets
(8 pad, 8 keys, 8 grain) at indices 0..7 per engine, user slots at 8..23.
Use `docs/firmware/presets.md` for full details and `fm1` skill for emulator
mechanics.

## Files and generator

- Definitions: `lofi/presets/{pad,keys,grain}/NN_name.json` (built-ins,
  sorted by filename) and `lofi/presets/custom/*.json` (appended after the
  8 defaults of their own engine, sorted by filename; non-json ignored).
- Generated: `lofi/preset_data.blood` (do not hand-edit).
- Generator: `tools/gen_lofi_presets.py` (`--write`, `--check`,
  `--presets DIR`, `--out FILE`); tests: `tools/test_gen_lofi_presets.py`.
- Wrapper/firmware data: `lofi/preset.blood` exposes `COUNT` (max per-engine
  built-in count, 8 by default), `count_of(engine)`, `name_of`,
  `macros_of`, `variant_of`, `dry_of`, `quantize_macro`/`dequantize_macro`,
  user helpers. User slots are always at indices `COUNT..COUNT+15`; per-engine
  custom presets shift `COUNT` (e.g. one custom pad -> pad 9 built-ins,
  keys/grain 8 built-ins, gap index 8 for keys/grain, user slots at 9..24).
- Schema (strict; unknown fields rejected):
  ```json
  {
    "name": "MY PAD",
    "engine": "pad",
    "variant": 0,
    "dry": false,
    "macros": {
      "tone": 0.7, "movement": 0.8, "attack": 0.1, "release": 0.7,
      "tape": 0.6, "space": 0.3, "bed": 0.0
    },
    "description": "Short note",
    "tags": ["custom", "pad"]
  }
  ```
  Name 1..16 chars uppercase `A-Z 0-9 space - . : /`, no leading/trailing
  space, unique globally. Engine `pad|keys|grain`. Variant pad 0, keys 0..2
  (EP/BELL/CHOIR), grain 0..3 (VOX/STRINGS/GLASS/AIR). Dry bool. Macros
  exactly the 7 keys, finite numbers in `[0,1]`. Description optional
  (<=512), tags optional list of non-empty strings (<=16). `variant`/`dry`
  default to 0/false if omitted; the host tool always writes all fields.

Bake a preset:
```sh
blood run lofi_render.preset.main -- new "My Pad" --engine pad \
  --macro tone=0.7,movement=0.8,attack=0.1,release=0.7,tape=0.6,space=0.3,bed=0.0 \
  --out lofi/presets/custom/my_pad.json
python3 tools/gen_lofi_presets.py --write
python3 tools/gen_lofi_presets.py --check
fm1 fw build lofi.main.entry --out build/lofi/fw --fwsc
```
(If `fm1` is not on PATH, use `nix develop -c blood build emulator.main
--release -o /tmp/fm1-lofi` once, then `/tmp/fm1-lofi`.)

## Host tool: `lofi_render.preset.main`

The default `lofi_render.main` WAV renderer is unchanged. Every command
supports `--json` (one JSON object on stdout) and global `--presets DIR`
(default `lofi/presets`); `--opt=value` equals `--opt value`. Exit codes:
0 ok, 1 invalid/not found/runtime, 2 bad usage.

```sh
T="blood run lofi_render.preset.main --"
$T list [--json]
$T show NAME|FILE [--json]
$T new NAME --engine pad|keys|grain [--variant N] [--dry] \
   [--macro name=value,...] [--description TEXT] [--tag TAG]... \
   [--out FILE] [--force] [--json]
$T validate FILE|DIR... [--json]
$T render FILE|NAME --out WAV [--script TEXT] [--seconds N] [--blocks N] \
   [--dry] [--json]
$T sysex FILE|NAME [--slot N] [--json]
```

- `new`: uppercases `NAME`, defaults macros from that engine's preset 0
  (`WARM PAD`/`WARM EP`/`CLOUD CHOIR`), default output
  `lofi/presets/custom/<slug>.json`, rejects existing file/duplicate name
  unless `--force` overwrites same path. JSON:
  `{"written":"...","preset":{...}}`.
- `validate`: checks JSON/schema/ranges/names/duplicates/engine-vs-dir;
  JSON `{"ok":true|false,"files":N,"presets":N,"errors":[{"file","message"}]}`;
  exits 1 on errors.
- `render`: applies preset engine/variant/macros/dry to `lofi.core.Core`
  (same deterministic seed/engine as firmware host parity; exact file f32
  macros). Default duration 1.5 s (`--seconds N`, or `--blocks N`), default
  script holds C4 and releases at 3/4 duration. `--script` uses
  `lofi_render` block syntax (`0:on:60;40:off:60;0:chord:1;0:ctype:1;...`).
  Writes 16-bit stereo 44.1 kHz WAV byte-deterministically. JSON:
  `{"preset","engine","variant","dry","out","blocks","frames","peak","rms","non_silent"}`.
- `sysex`: prints lowercase hex (`F0..F7`) at 48 bytes for load, 49 with
  `--slot N` (load + store request). JSON adds `preset`, `engine`,
  `variant`, `dry`, `macros`, `store`, `slot`, `bytes`, `hex`.

Typical loop:
```sh
$T validate lofi/presets/custom/x.json --json
$T render lofi/presets/custom/x.json --out build/lofi/x.wav --seconds 1.2 --json
$T sysex lofi/presets/custom/x.json --json
```

## Live SysEx protocol (no rebuild)

```text
F0 7D 4C 4F 46 49 <cmd> <engine> <variant> <flags> <name:16> <macros:21> [slot] F7
```
- `cmd` `0x01` load live (48 bytes total), `0x03` load + store request
  (49 bytes; `slot` 0..15 after macros, before `F7`).
- `flags` bit0 = dry (other bits 0). `name` 16 ASCII bytes `0x20..0x7E`
  zero padded. Macros: 7 u16 fixed-point `q=round(v*65535)` in panel order
  Tone, Movement, Attack, Release, Tape, Space, Bed; each 3 bytes low 7,
  mid 7, high 2 (`q&0x7F`, `(q>>7)&0x7F`, `(q>>14)&0x03`).
- Firmware: `Core.midi_byte` assembles F0..F7 (64-byte buffer) for both
  TRS (`fw.midi` UART1) and USB-MIDI (`fw.usb` reassembles CIN 4/5/6/7 into
  the raw MIDI ring). Malformed/truncated/oversized/non-lofi SysEx ignored;
  MIDI realtime bytes inside SysEx pass through.
- Live load updates engine (stops voices if engine changes), variant (new
  notes), macros and dry immediately. `Core.preset_name()` becomes `"LIVE"`,
  status 25 `PRESET: LIVE`; selecting another preset/engine clears it.
  RAM only; does not touch flash.
- `--slot N` sets `save_requested` + explicit slot; `lofi.main` waits for
  `Core.save_ready()` (no held/active voices), mutes ALNK, writes the full
  bank through `fw.store` (two-copy CRC flash) into slot N, commits
  `preset_index = COUNT + N`, `status=7` (SAVE: OK), `store_status=2`,
  `store_seq` incremented, live=0; saved name is `USER nn`. Panel SAVE clears
  a pending slot override. All 16 slots used still allows explicit `--slot`.
- No SysEx ACK (TRS is in-only, USB TX is API-only). Verify via diagnostics
  and audio.

## Emulator verification

Diagnostics are 53 LE u32 words at `0x01C55400` (`--len 212`): existing
words 0..47 unchanged; word 48 = live flag; words 49..52 = 16 name bytes
packed LE. Word 8 status (25=PRESET: LIVE, 7=SAVE: OK, 2=EDIT: PRESET),
9 preset index, 12..18 macros % (0..100), 19 store_status (2 saved),
20 store_seq, 21 preset count, 27 midi_bytes, 34 engine, 35 variant,
41 usb_midi_rx, 47 usb_midi_pkts.

Timing: `fm1 input` specs are guest ms from session start; `fm1 run --ms N`
runs **N more** guest ms. Track absolute time or schedule future inputs
before a single run.

```sh
cd <workspace-root>
HEX=$(blood run lofi_render.preset.main -- sysex lofi/presets/custom/my_pad.json)
SLOT=$(blood run lofi_render.preset.main -- sysex lofi/presets/custom/my_pad.json --slot 3)

# TRS load
/tmp/fm1-lofi open build/lofi/fw/fw.fwsc --session s --json
/tmp/fm1-lofi run --session s --ms 80 --json
/tmp/fm1-lofi input --session s "100:m$HEX" --json
/tmp/fm1-lofi run --session s --ms 180 --json
/tmp/fm1-lofi memory --session s --addr 0x01C55400 --len 212 --json
# expect live=1, status=25, preset=0, macros in %, engine/variant,
# live_name="MY PAD", midi_bytes>=48

# USB load + store to user slot 3 (idle)
/tmp/fm1-lofi open build/lofi/fw/fw.fwsc --session u --json
/tmp/fm1-lofi run --session u --ms 80 --json
/tmp/fm1-lofi input --session u "100:u$SLOT" --json
/tmp/fm1-lofi run --session u --ms 340 --json
/tmp/fm1-lofi memory --session u --addr 0x01C55400 --len 212 --json
# expect after idle: live=0, status=7, preset=COUNT+3, store_status=2,
# store_seq=1, preset_count+1, usb_midi_pkts=17, usb_midi_rx=49

# audible check: schedule key C4 (press/release) and capture WAV
/tmp/fm1-lofi input --session s "300:C4" "430:C4^" --json
/tmp/fm1-lofi run --session s --ms 340 --json
/tmp/fm1-lofi audio --session s --wav build/lofi/s.wav --json
```

Baked custom preset test (in a temp workspace copy so repo stays clean):
copy `sound fw lofi firmware` to `$TMP/bake`, write a minimal
`workspace.blood` with `members: ["sound","fw","lofi"]`, create the JSON in
`$TMP/bake/lofi/presets/custom/`, run
`python3 tools/gen_lofi_presets.py --write --presets $TMP/bake/lofi/presets --out $TMP/bake/lofi/preset_data.blood`,
build with `(cd $TMP/bake && fm1 fw build lofi.main.entry --out ... --fwsc)`,
then in emulator switch to that engine and press EDIT until the appended
index (e.g. keys preset 8) and check macros/engine/variant/audio.

One-command full check:
```sh
nix develop -c env FM1=/tmp/fm1-all sh lofi/emulator_preset_check.sh
# --skip-build; SKIP_BAKE=1; OUT=build/lofi
```
It runs generator tests, host list/show/new/validate/render/sysex, TRS live
load, USB live+store plus user-slot reselect, temp custom firmware build +
selection + WAVs, and size/symbol checks. Unit tests:
`blood test lofi lofi_render fw`; `blood check`; `blood lint lofi lofi_render fw`.
Preserved parity hashes: Step 5 `79fff44f...` (105 blocks), Step 7
`3bed1a69...` (226), Step 8 keys `cff751b5...` / grain `c97f160c...` (181).

## Macros and engines (quick recipe guide)

- Tone = brightness/LP (keys EP/bell brightness, grain LP); Movement =
  chorus + keys choir detune/vibrato / grain scan speed & grain size;
  Attack/Release = envelopes (pad attack 0.04..1.84 s); Tape = drive/wow/
  flutter/LP/hiss; Space = reverb; Bed = vinyl/rain/hiss/room/wind level
  (wet only; dry bypass removes it). `dry` removes chorus/tape/space/bed.
- Pad: variant 0 only. Start from WARM PAD; lower tone + raise tape for
  dark/tape, raise space/movement for washes, DRY INIT for clean MPC samples.
- Keys: 0 EP (warm tine), 1 BELL (inharmonic chimes), 2 CHOIR (formant
  "ah" with vibrato). Short attack/release = music box/tine; long = choir.
- Grain: 0 VOX, 1 STRINGS, 2 GLASS, 3 AIR. Low movement = frozen cloud; high
  movement = faster scan/shorter grains/more chorus. Long release/space for
  reverse/tape washes.

## Limits / avoid

- Do not hand-edit `lofi/preset_data.blood`; regenerate and run `--check`.
- Do not assume built-in count 8 if `custom/*.json` exist: use
  `lofi.preset.COUNT`/`count_of(engine)`; default empty custom dir keeps the
  exact original 24 and user indices 8..23.
- Live presets are not baked; `render` uses exact JSON f32 macros whereas
  SysEx/flash quantize to u16. Same-engine live load keeps sounding voices;
  engine change stops them. UI shows `LIVE`, full name only in diag words.
- Do not flash or start anything on a real FM-1 without the user.
