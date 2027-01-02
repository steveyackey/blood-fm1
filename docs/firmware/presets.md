# Custom lofi presets: files, host tool, live SysEx and emulator workflow

Agent-oriented quick reference: [`.claude/skills/lofi-presets/SKILL.md`](../../.claude/skills/lofi-presets/SKILL.md).

This is the end-to-end workflow for authoring, validating, auditioning,
loading and saving custom `lofi` presets on the FM-1 firmware and in the
emulator. It uses the pieces already in the tree:

- a data-driven preset table generated from small JSON files;
- `lofi_render.preset.main`, a host CLI for listing, validation, creation,
  WAV auditioning and SysEx encoding;
- a 7-bit SysEx live-load protocol over TRS MIDI and USB-MIDI;
- existing flash user slots (`fw.store`, 16 slots) for saving live presets.

Default built-in presets are unchanged: the 24 shipped files still generate
the exact same names, macros, variants, dry flags and order (indices 0..7 per
engine, user slots at 8..23). The canonical preset values live in
`lofi/presets/{pad,keys,grain}/*.json`; `lofi/preset_data.blood` is generated
and checked by `tools/gen_lofi_presets.py`.

## Quick start (human or AI)

```sh
# 0. Always run from the workspace root inside the dev shell.
nix develop

# 1. Inspect the shipped presets and validate the files.
blood run lofi_render.preset.main -- list
blood run lofi_render.preset.main -- show "WARM PAD" --json
blood run lofi_render.preset.main -- validate lofi/presets --json

# 2. Create a custom preset JSON file in lofi/presets/custom/.
blood run lofi_render.preset.main -- new "My Test Pad" --engine pad \
  --variant 0 \
  --macro tone=0.7,movement=0.8,attack=0.1,release=0.7,tape=0.6,space=0.3,bed=0.0 \
  --description "Bright moving pad" --tag custom --tag pad \
  --out lofi/presets/custom/my_test_pad.json

# 3. Validate and audition it as a deterministic WAV (no firmware rebuild).
blood run lofi_render.preset.main -- validate lofi/presets/custom/my_test_pad.json
blood run lofi_render.preset.main -- render lofi/presets/custom/my_test_pad.json \
  --out build/lofi/my_test_pad.wav --seconds 1.5 --json

# 4a. Bake into the firmware as an extra built-in (rebuild needed).
python3 tools/gen_lofi_presets.py --write
python3 tools/gen_lofi_presets.py --check
blood build emulator.main --release -o /tmp/fm1-lofi   # if needed
/tmp/fm1-lofi fw build lofi.main.entry --out build/lofi/fw --fwsc

# 4b. Or load live into a running firmware/emulator without rebuilding.
HEX=$(blood run lofi_render.preset.main -- sysex lofi/presets/custom/my_test_pad.json)
/tmp/fm1-lofi open build/lofi/fw/fw.fwsc --session live --json
/tmp/fm1-lofi input --session live "100:m$HEX" --json        # TRS MIDI (UART1)
# or USB-MIDI: /tmp/fm1-lofi input --session live "100:u$HEX" --json
/tmp/fm1-lofi run --session live --ms 200 --json
/tmp/fm1-lofi memory --session live --addr 0x01C55400 --len 212 --json
```

Run the repeatable full check (generator, host tool, TRS + USB SysEx live
load, user-slot save, custom baked firmware build, emulator selection, audio
and symbol checks):

```sh
nix develop -c env FM1=/tmp/fm1-all sh lofi/emulator_preset_check.sh
# optional: --skip-build, or SKIP_BAKE=1, OUT=build/lofi
```

## Preset definition files

### Layout

```text
lofi/presets/
  pad/00_warm_pad.json ... 07_hollow_drift.json      # 8 defaults, sorted by filename
  keys/00_warm_ep.json ... 07_vox_dream.json
  grain/00_cloud_choir.json ... 07_dust_choir.json
  custom/README.md                                    # ignores non-.json files
  custom/<anything>.json                              # optional custom presets
lofi/preset_data.blood                                # generated; do not hand-edit
lofi/preset.blood                                     # wrappers + user preset helpers
tools/gen_lofi_presets.py                             # deterministic generator
tools/test_gen_lofi_presets.py                        # pure Python generator tests
```

- Built-in files in `pad/`, `keys/`, `grain/` are read in filename order;
  each directory must contain presets whose `engine` matches the directory.
- `custom/*.json` files are read in filename order and appended **after the
  8 defaults of their own engine** (not to a separate engine). The generator
  preserves one flat table with per-engine offsets.
- With an empty `custom/` directory (only `README.md`), the output is the
  original 24 presets in the original order: pad `0..7`, keys `0..7`, grain
  `0..7`. `lofi.preset.COUNT == 8`, `USER_CAP == 16`, `TOTAL_CAP == 24`.
- With custom presets, per-engine built-in counts can differ. The generated
  `MAX_PER_ENGINE` becomes `lofi.preset.COUNT` (the user-slot base), so:
  - engine `e` has `lofi.preset.count_of(e)` built-ins at indices `0..count-1`;
  - user slots are always at indices `COUNT..COUNT+15` (one shared index
    range across engines, matching the existing UI/diagnostics/preset index);
  - indices in the gap between an engine's built-in count and `COUNT` are
    unavailable and skipped by browsing.
  For example, one custom **pad** preset gives pad 9 built-ins (0..8), keys 8
  built-ins (0..7) with index 8 unavailable, and user slots starting at 9 for
  all engines. Default builds keep user slots at 8.

### JSON schema

```json
{
  "name": "WARM PAD",
  "engine": "pad",
  "variant": 0,
  "dry": false,
  "macros": {
    "tone": 0.6,
    "movement": 0.6,
    "attack": 0.45,
    "release": 0.6,
    "tape": 0.45,
    "space": 0.48,
    "bed": 0.0
  },
  "description": "Matches sound.DEFAULT_MACROS.",
  "tags": ["builtin", "pad"]
}
```

| Field | Required | Rules |
| --- | --- | --- |
| `name` | yes | 1..16 characters; uppercase `A-Z`, digits `0-9`, space, `- . : /`; no leading/trailing space; unique across all built-in + custom files. Fits the 16-byte store name and the 240 px display at scale 2. |
| `engine` | yes | `pad` (0), `keys` (1) or `grain` (2). Built-in directory files must match their directory. |
| `variant` | no (default 0) | `pad`: 0 only; `keys`: 0 EP, 1 BELL, 2 CHOIR; `grain`: 0 VOX, 1 STRINGS, 2 GLASS, 3 AIR. |
| `dry` | no (default false) | boolean: bypass chorus/tape/space/bed for a clean sample. |
| `macros` | yes | object with exactly `tone`, `movement`, `attack`, `release`, `tape`, `space`, `bed`; each a finite JSON number in `[0, 1]`. |
| `description` | no | string (max 512 characters in the host tool). |
| `tags` | no | list of non-empty strings (max 16 in the host tool). |
| anything else | — | rejected as unknown, to catch typos. |

No macro is silently clamped by the file validator: `1.2` or `-0.01` is an
error. The firmware's runtime `Core.set_macro` still clamps/sanitizes if a
script or MIDI CC sends an out-of-range value. For SysEx and flash user
slots, macros are quantized to u16 fixed point (`round(v * 65535)`, then
`q / 65535`), the same representation as `fw.store`; the error is at most
about `1.5e-5`.

## Generator

`tools/gen_lofi_presets.py` is stdlib-only Python and deterministic. It
validates every file (schema, ranges, variant/engine bounds, duplicate names,
unknown fields, name characters) and writes a Blood module with:

- `OFFSETS: [u32; 3]`, `COUNTS: [u32; 3]`, `BUILTIN_TOTAL`, `MAX_PER_ENGINE`;
- `NAMES: [str; N]`, `MACROS: [[f32; 7]; N]`, `VARIANTS: [u8; N]`,
  `DRY: [bool; N]` in generated table order (pad built-ins then pad custom,
  keys built-ins then keys custom, grain built-ins then grain custom).

```sh
python3 tools/gen_lofi_presets.py --write
python3 tools/gen_lofi_presets.py --check
python3 tools/test_gen_lofi_presets.py -v
# tests/custom trees without touching the repo:
python3 tools/gen_lofi_presets.py --write --presets /tmp/presets --out /tmp/preset_data.blood
```

`--check` exits non-zero if `lofi/preset_data.blood` is stale (CI/verification
friendly). `lofi.preset.name_of/macros_of/variant_of/dry_of` read the
generated tables with the same out-of-range fallback to preset 0; existing
tests, UI and parity hashes are unchanged on the default 24 presets.

To **bake** a custom preset into firmware:

1. Put/edit the JSON file under `lofi/presets/` (usually `custom/`).
2. `python3 tools/gen_lofi_presets.py --write` (and `--check`).
3. Rebuild: `fm1 fw build lofi.main.entry --out build/lofi/fw --fwsc`
   (or `blood build`/`nix build path:.#firmware-lofi` as usual).
4. On the emulator/device, use `OCT+`/`OCT-` to switch engine and `EDIT`
   (or the preset encoder) to select the appended built-in.

Baking adds the preset values to `.rodata` (a few dozen bytes per preset) and
does not add labels/descriptions to firmware. Rebuild size remains under the
400 KiB app and RAM budgets; `lofi/emulator_preset_check.sh` checks both and
the no-double/no-allocator symbol rules.

## Host tool: `lofi_render.preset.main`

Run from the workspace root inside `nix develop`. The default
`lofi_render.main` parity/render entry is untouched. Every command exits
`0` on success, `1` on validation/not-found/runtime errors, `2` on bad usage;
`--json` prints one JSON object/line for scripts and agents. The global
`--presets DIR` overrides the preset directory (default `lofi/presets`).
`--opt=value` is accepted the same as `--opt value`.

### `list [--json]`

Prints built-ins in generated table order (per engine, with custom presets
appended after that engine's built-ins). Human lines are
`PAD v0 WARM PAD wet builtin lofi/presets/pad/00_warm_pad.json`; JSON is
`{"presets":[...],"count":N,"builtins":B,"custom":C,"presets_dir":"..."}`.
Each entry includes `name`, `engine`, `variant`, `dry`, `macros` (object),
`description`, `tags`, `source` (`builtin`, `custom`, or `file`), and `file`.

### `show NAME|FILE [--json]`

Resolves an existing file path first, otherwise searches built-ins then
custom presets by exact name. Prints the full definition; JSON adds
`source` and `file`.

### `new NAME --engine pad|keys|grain [options]`

```sh
blood run lofi_render.preset.main -- new "My Keys" --engine keys --variant 1 \
  --macro tone=0.8,attack=0.05,release=0.7,space=0.5,bed=0.0 \
  --description "Bell keys" --tag custom --tag keys \
  --out lofi/presets/custom/my_keys.json --json
```

- `NAME` is uppercased (`My Keys` -> `MY KEYS`) and then validated with the
  same rules as the generator.
- Unspecified macros start from the engine's built-in preset 0 (`WARM PAD`,
  `WARM EP`, `CLOUD CHOIR`), so you can override only what you care about.
- `--variant N` defaults to 0; `--dry` sets the dry flag; `--description TEXT`;
  `--tag TAG` or `--tags a,b` append tags (if none given, tags default to
  `["custom", "<engine>"]`).
- Default output is `lofi/presets/custom/<slug>.json`; `--out FILE` chooses
  another path (parent directories are created). Existing output files and
  duplicate names in the preset directory are rejected unless `--force`
  overwrites the same output path. `--json` returns
  `{"written":"...","preset":{...}}`.
- The file is written in the canonical deterministic JSON format read by the
  generator (so mixing the tool and hand edits is safe).

### `validate FILE|DIR... [--json]`

Validates one or more files or directories (directories are listed
recursively for `*.json`). Checks JSON syntax, strict allowed fields,
required fields, name characters/length, engine/variant bounds, macro ranges,
description/tag types, engine-vs-directory mismatch for `pad/keys/grain`
folders, and duplicate names within the batch. Exits `1` if any error.
JSON: `{"ok":true|false,"files":N,"presets":N,"errors":[{"file":"...","message":"..."}]}`.
Invalid test example:

```sh
blood run lofi_render.preset.main -- validate lofi/presets/custom/bad.json --json
# {"ok":false,"files":1,"presets":0,"errors":[{"file":"...","message":"macro 'tone' must be a finite number in [0, 1]"}]}
```

### `render FILE|NAME --out WAV [--script TEXT] [--seconds N] [--blocks N] [--dry] [--json]`

Loads the preset directly into the same pure `lofi.core.Core` used by the
firmware and host parity renderer (deterministic config: seed 20270102,
repeatable off, 128-frame blocks, 44,117.6 Hz engine rate, 44.1 kHz 16-bit
stereo WAV header identical to `fm1 audio --wav`). Output is deterministic
byte-for-byte for the same preset/script/blocks.

- Preset engine, variant, seven macros (exact f32 from the file), and dry
  flag are applied at block 0, before script events. `--dry` forces dry.
- `--seconds N` (default 1.5) sets duration by `ceil(N * 44117.6 / 128)`
  blocks; `--blocks N` overrides. Blocks > 65536 are rejected.
- Default script holds C4 and releases at 3/4 of the duration:
  `0:on:60;<off>:off:60`.
- `--script` accepts the full `lofi_render/script.blood` syntax, e.g.
  `0:chord:1;0:on:60;40:off:60` (chord), or `0:macro:0:0.9;0:on:60`
  (override a macro after load); `0:engine:keys` would override the preset's
  engine after load.
- JSON result:
  `{"preset":"...","engine":"...","variant":N,"dry":false,"out":"...","blocks":N,"frames":N,"peak":0.19,"rms":0.05,"non_silent":N}`.

### `sysex FILE|NAME [--slot N] [--json]`

Emits the live-load SysEx message as lowercase hex (one line without
`--json`), ready for the emulator:

```sh
HEX=$(blood run lofi_render.preset.main -- sysex lofi/presets/custom/my_test_pad.json)
fm1 input --session S "100:m$HEX"   # TRS/UART MIDI bytes (F0..F7)
fm1 input --session S "100:u$HEX"   # USB-MIDI message (CIN 4..7 packetized by emulator)
```

`--slot N` (0..15) emits the load+store form (49 bytes instead of 48) that
loads the preset live and requests saving it into user slot `N` when the
firmware main loop is idle. JSON:
`{"preset":"...","engine":"...","variant":N,"dry":false,"macros":{...},"store":true|false,"slot":N|null,"bytes":48|49,"hex":"f07d..."}`.
The `hex` always includes the outer `F0`/`F7`.

## Live SysEx protocol

All bytes are 7-bit MIDI data. The lofi protocol uses the MIDI non-commercial
manufacturer ID `0x7D` plus an ASCII `LOFI` tag so other SysEx is ignored.

```text
F0 7D 4C 4F 46 49 <cmd> <engine> <variant> <flags> <name:16> <macros:21> [slot] F7
   |  |  |  |  |  |     |        |         |        |            |
   |  \-- "LOFI" ------+        |         |        |            \-- 7 x 3 bytes, low/mid/high 7-bit
   manufacturer                 |         |        \-- 16 ASCII bytes, zero padded
                                |         \-- bit0 dry; bits 1..6 must be 0
                                \-- pad 0, keys 0..2, grain 0..3
```

| Offset in full message | Bytes | Meaning |
| ---: | ---: | --- |
| 0 | 1 | `F0` |
| 1 | 5 | `7D 4C 4F 46 49` (`7D` + `"LOFI"`) |
| 6 | 1 | command: `0x01` load live, `0x03` load live + request store |
| 7 | 1 | engine (0 pad, 1 keys, 2 grain) |
| 8 | 1 | variant (validated per engine) |
| 9 | 1 | flags bit 0 = dry, other bits must be 0 |
| 10..25 | 16 | name: printable ASCII `0x20..0x7E`, zero padded, first byte non-zero |
| 26..46 | 21 | 7 macros in panel order (Tone, Movement, Attack, Release, Tape, Space, Bed); each u16 `q = round(v * 65535)` encoded as three bytes `q & 0x7F`, `(q >> 7) & 0x7F`, `(q >> 14) & 0x03` |
| 47 | 1 | load: `F7` (48-byte message); store: slot byte `0..15` |
| 48 | 1 | store only: `F7` (49-byte message) |

The parser accepts only exact lengths 48 (load) or 49 (store), rejects bad
prefix/command/engine/variant/flags/name/macro-high/slot values, ignores
truncated, oversized (>64 body bytes), or non-lofi SysEx, and lets standard
MIDI real-time bytes (`0xF8..0xFE`) pass through inside SysEx without
corrupting it. A status byte aborts an incomplete SysEx; `0xFF` also clears
SysEx and panics as before.

### Firmware receive path

- **TRS MIDI**: `fw.midi` UART1 RX DMA -> `lofi.main.poll_midi` ->
  `Core.midi_byte` at 128-frame block boundaries. `Core` now assembles SysEx
  data bytes into a fixed 64-byte buffer (no allocation) and handles it on
  `F7`.
- **USB-MIDI**: `fw.usb.Usb.service_midi_out` unpacks bulk OUT packets by
  CIN; `unpack_midi_packet` now handles SysEx CIN 4 (3 bytes
  start/continue), CIN 5 (1 byte end), CIN 6 (2 bytes), CIN 7 (3 bytes) into
  the same raw MIDI ring, which `lofi.main.poll_midi` drains into
  `Core.midi_byte`. The emulator's `fm1 input ... uHEX` packetizes SysEx
  with the same CIN rules (verified in `lofi/emulator_preset_check.sh`).

### Behaviour when loaded

`Core.load_live_preset(engine, variant, dry, macros, name)`:

- switches engine if needed (the existing engine switch stops voices and
  clears held/sounding input state); if the engine is unchanged, currently
  sounding voices keep running while macros/effects update immediately and
  the new variant applies to new notes;
- sets variant (clamped), all seven macros (via `Core.set_macro`), dry flag;
- sets `live_active = true`, stores the 16-byte name in `Core.live_name`,
  sets `preset_index = 0` for UI slot numbering, and sets status 25
  (`PRESET: LIVE`; `Core.status_text()` returns `"PRESET: LIVE"`);
- `Core.preset_name()` returns `"LIVE"` while active; selecting a normal
  preset/engine switch clears live mode. The UI main page shows `LIVE` and
  the footer `PRESET: LIVE`; the live name/macros are available in
  diagnostics.

Live load touches RAM only. It does **not** write flash, user slots, or the
baked table. No flash write happens in the MIDI parser or interrupt path.

### Saving to a user preset slot (`--slot N` / command `0x03`)

`Core.receive_sysex` loads the preset live and then calls
`Core.request_save_slot(slot)`, which sets `save_requested = true`,
`save_slot_set = true`, `save_slot = slot`, and status `SAVE: WAIT`. The
existing `lofi.main` main loop handles it safely:

- SAVE waits until `Core.save_ready()` (no held notes and no active voices);
  while waiting the status stays `SAVE: WAIT` and audio continues.
- When ready, `lofi.main` calls `fw.audio.stop()`, runs
  `handle_save_request`, which uses the explicit slot override over the
  normal `save_target()`, builds the full 16-slot bank from the current
  `Core.user` entries plus the current engine/variant/macros/dry at that
  slot, and calls `fw.store.save_bank` (erase inactive copy, program payload,
  verify CRC, header last; ~18 ms muted gap on hardware).
- On success `Core.commit_saved(slot, dry)` selects index `COUNT + slot`,
  records the user preset, clears live mode and the slot override, sets
  `SAVE: OK`, and updates `store_status=2`/`store_seq`. On failure status is
  `SAVE: FAIL`/`SAVE: FULL`; the slot override is cleared. The saved record
  name is the usual `USER nn` (16-byte store name), not the live name.
- A panel SAVE clears any pending SysEx slot override and uses the normal
  target (overwrite selected user preset, else first free, else `SAVE: FULL`).
- An explicit `--slot N` overwrites slot `N` even when all 16 slots are
  used; the normal SAVE flow still refuses to write when full unless a user
  preset is selected.

The existing two-copy flash survival tests (`lofi/emulator_step5_check.sh`),
header/payload format (`fw.store`, version 1, `LPB1`) and bank validation are
unchanged. Live-loaded presets are not named in flash (`USER 01..16`); the
live name remains in `Core.live_name` for diagnostics until another live load.

## Diagnostics additions

`lofi.main` still publishes the 48 existing little-endian `u32` diagnostic
words at `0x01C55400`; it now writes 53 words (read `--len 212`) by appending:

| Offset | Word | Meaning |
| ---: | ---: | --- |
| `0x0C0` | 48 | live preset active flag (1 = SysEx live preset loaded, 0 = normal preset/user slot) |
| `0x0C4` | 49 | live name bytes 0..3 packed little-endian |
| `0x0C8` | 50 | live name bytes 4..7 |
| `0x0CC` | 51 | live name bytes 8..11 |
| `0x0D0` | 52 | live name bytes 12..15 |

Existing diagnostic offsets and meanings are unchanged; the existing word 12
..18 (macros) are percentages `round(v * 100)` for the current macros, word
9 is the preset index, word 34/35 engine/variant, words 19/20 store
status/seq, word 21 preset count. `safe/download` screens still zero the
whole 53-word area. Reading `--len 144`/`--len 192` as older scripts do
continues to work and sees the original words.

## Emulator testing

Build the emulator and firmware once (or use an existing release binary):

```sh
nix develop -c blood build emulator.main --release -o /tmp/fm1-lofi
nix develop -c /tmp/fm1-lofi fw build lofi.main.entry --out build/lofi/fw --fwsc
```

### Live load via TRS and USB

```sh
cd /path/to/blood-fm1
HEX=$(blood run lofi_render.preset.main -- sysex lofi/presets/custom/my_test_pad.json)
SLOT_HEX=$(blood run lofi_render.preset.main -- sysex lofi/presets/custom/my_test_pad.json --slot 3)

# TRS MIDI: 48-byte SysEx load (mHEX sends raw UART MIDI bytes)
/tmp/fm1-lofi open build/lofi/fw/fw.fwsc --session trs --json
/tmp/fm1-lofi run --session trs --ms 80 --json
/tmp/fm1-lofi input --session trs "100:m$HEX" --json
/tmp/fm1-lofi run --session trs --ms 180 --json
/tmp/fm1-lofi memory --session trs --addr 0x01C55400 --len 212 --json
# live=1, status=25 (PRESET: LIVE), macros in percentages, engine/variant,
# live_name = "MY TEST PAD", midi_bytes += 48

# USB-MIDI: 49-byte load+store into user slot 3 (uHEX = one USB-MIDI message)
/tmp/fm1-lofi open build/lofi/fw/fw.fwsc --session usb --json
/tmp/fm1-lofi run --session usb --ms 80 --json
/tmp/fm1-lofi input --session usb "100:u$SLOT_HEX" --json
/tmp/fm1-lofi run --session usb --ms 340 --json
/tmp/fm1-lofi memory --session usb --addr 0x01C55400 --len 212 --json
# once idle: status=7 (SAVE: OK), preset=COUNT+3=11, store_status=2,
# store_seq=1, preset_count=9 (pad), live=0, usb_midi_pkts=17,
# usb_midi_rx=49; the sound continues from the loaded preset.
```

Note `fm1 input` timestamps are guest milliseconds from session start, while
`fm1 run --ms N` runs for `N` further guest milliseconds; schedule future
events or account for cumulative time. `lofi/emulator_preset_check.sh`
handles this with an absolute-time `advance` helper.

### Baked custom preset in the emulator

```sh
blood run lofi_render.preset.main -- new "Ice Keys" --engine keys --variant 1 \
  --macro tone=0.8,movement=0.3,attack=0.05,release=0.7,tape=0.4,space=0.5,bed=0.0 \
  --out lofi/presets/custom/ice_keys.json
python3 tools/gen_lofi_presets.py --write
/tmp/fm1-lofi fw build lofi.main.entry --out build/lofi/fw --fwsc
/tmp/fm1-lofi open build/lofi/fw/fw.fwsc --session bake --json
/tmp/fm1-lofi run --session bake --ms 80 --json
/tmp/fm1-lofi input --session bake "100:OCT+" "115:OCT+^" --json
/tmp/fm1-lofi run --session bake --ms 300 --json
# keys now has preset_count=9; press EDIT 8 times (press+release) to reach
# index 8, check engine=1 variant=1 preset=8 macros [80,30,5,70,40,50,0]
```

`lofi/emulator_preset_check.sh` does all of the above in a temp workspace
(including building a temporary custom firmware so the repo stays clean),
renders WAVs, checks peak/C4 pitch energy, verifies sizes and symbols, and
prints `ALL CUSTOM PRESET CHECKS PASSED`. Use `SKIP_BAKE=1` to skip the
temporary firmware rebuild, or `--skip-build` if the default firmware is
already built in `$OUT/fw`.

## Creative recipe guidance

The seven macros are shared by all engines:

| Macro | What it does |
| --- | --- |
| Tone | Brightness: shared engine low-pass cutoff (450 Hz..~15 kHz); keys EP/bell brightness; grain filter. High = airy/bright, low = dark/tape. |
| Movement | Modulation: chorus depth/rate (all engines); keys choir detune/vibrato; grain scan speed, grain length/overlap and density. |
| Attack | Envelope attack; pad attack is 0.04 s at 0 to 1.84 s at 1; grain/keys use it for slower swells. |
| Release | Envelope release/tail; long releases suit drones and pads, short ones suit plucks. |
| Tape | Shared tape stage: drive, wow, flutter, low-pass, hiss; high = saturated/wobbly lofi. |
| Space | Shared reverb mix; high = wide/washy, 0 = dry effects except chorus/tape. |
| Bed | Noise bed level under the engine (vinyl/rain/hiss/room/wind selected in GLO); wet-only, dry bypass removes it. |

Engine/variant tips:

- **pad** (`variant` 0 only; `keys`/`grain` variants are not used): warm
  saws with three-phase chorus. Good starting points are `DRY INIT` (all
  effects 0 except attack 0.2/release 0.5) for MPC sampling, `WARM PAD` for
  a balanced default, `TAPE PAD` for darker tape movement, `DEEP SPACE` for
  slow wide washes. For a new pad, start from WARM PAD via `new` and raise
  `movement`/`space`, lower `tone` for darkness, add 0.1–0.3 `bed` for vinyl.
- **keys** variants: `0` EP (warm electric piano, bright tine layer; Tone
  controls brightness), `1` BELL (inharmonic 1 / 2.753 / 5.404 partials;
  long release + Space = glassy bell), `2` CHOIR (detuned 1024-point "ah"
  formant cycle with vibrato; Movement adds choir movement). Use short
  Attack/Release for `MUSIC BOX`, longer Attack for `TAPE CHOIR`.
- **grain** variants: `0` VOX, `1` STRINGS, `2` GLASS, `3` AIR (four baked
  0.37 s loops in flash). Movement is the main character control: low is
  slow frozen cloud, high scans quickly with shorter grains and more
  chorus; Tone filters the cloud; high Space/Release makes `TAPE ANGELS` or
  `REVERSE BELLS` style washes; `DRY` keeps a clean grain texture.
- `dry` (or the FX button) bypasses chorus/tape/space/bed for a clean note
  to sample; wet is the full lofi chain. For saved user presets the dry flag
  is stored per preset.
- Audition with `render` (fast) using different `--script`/`--seconds` and
  compare the WAV RMS/peak/pitch; then validate, bake or live-load and
  save to a slot. Keep names short and uppercase so they display on the
  240×240 screen and fit the 16-byte store/SysEx fields.

## Tests and verification

- `tools/test_gen_lofi_presets.py`: generator defaults/check, custom merge
  ordering/offsets, validation (duplicates, macro ranges, variants, engine,
  names, unknown/missing fields, dir mismatch), stale `--check`.
- `lofi/preset_sysex.blood` test: encode/decode round-trip, load/store
  lengths (48/49), field rejection, 7-bit macro packing, limits.
- `lofi/preset_tests.blood`: 24 built-in table values/order preserved,
  quantize matches `fw.store`, SysEx live load through `Core.midi_byte`
  (TRS/USB shared parser), engine variant/macros/dry/name/status, store slot
  request/safe commit, malformed/truncated/oversized/realtime-in-SysEx
  handling.
- `lofi_render/preset_model.blood` test: JSON parse/validation/strict
  unknown fields, round-trip canonical JSON, macro assignment, name/slug/f32
  formatting.
- `lofi/emulator_preset_check.sh`: full workflow (see above).
- Existing `blood test lofi lofi_render fw`, full workspace `blood test`,
  `blood check`, `blood lint lofi lofi_render fw`, and the Step 5/7/8/9
  emulator scripts/parity checks remain expected to pass. Default audio
  parity hashes are unchanged:
  Step 5 `79fff44f...` (105 blocks), Step 7 `3bed1a69...` (226 blocks),
  Step 8 keys `cff751b5...` and grain `c97f160c...` (181 blocks each).
- Firmware size after the feature (emulator build): `.bin` ~220,988 B,
  `.fwsc` ~242,708 B (limit 400 KiB); linked ELF has no double/soft-float or
  allocator symbols; stack estimate ~219.5 KiB (limit 400 KB).

## Limits and remaining work

- Live-loaded presets are RAM-only until saved via `--slot N` or panel SAVE;
  the main UI shows `LIVE` rather than the full name (the full 16-byte live
  name is in diagnostics words 49..52). Saved user slots use the standard
  `USER nn` names.
- TRS MIDI on the FM-1 is input-only; there is no SysEx acknowledgement or
  MIDI-out response. USB-MIDI TX is API-only. Confirm loads/saves via the UI
  status, diagnostics words, and audible/audio checks.
- SysEx live load quantizes macros to u16 fixed point (same as flash user
  slots); host `render` uses the exact JSON f32 values. The difference is
  below ~1.5e-5 in macro units.
- Switching engines during live load stops voices and clears input state
  (existing engine-switch semantics); same-engine live loads keep current
  voices and apply macro/effect changes immediately, with variant changes
  applying to new notes.
- Custom presets appended to an engine shift the user-slot base to
  `MAX_PER_ENGINE` (all engines share the same user index offset). Default
  builds without `custom/*.json` keep `COUNT == 8` and the original 24
  built-ins/indices; tests or scripts that assume built-in count 8 should
  use `lofi.preset.COUNT`/`count_of(engine)` when custom files are present.
- `lofi_render/script.blood` `preset:N` still accepts 0..7 (existing test
  contract); to render an appended custom preset by name/file use
  `lofi_render.preset.main render`, or bake it and select it on the UI.
- Custom presets are only added to firmware by regenerating
  `lofi/preset_data.blood` and rebuilding. Live SysEx loading requires no
  rebuild, but live presets are not baked into the table.
- No real FM-1 hardware run yet; flash timing, TRS wiring and USB-MIDI SysEx
  reassembly on a real host still need the hardware session described in
  `docs/firmware/hardware-run.md`. Never flash or start a real unit without
  the user.
