# `.fwsc` packages and the 1 MiB flash image

Implementation spec for the `package` member. Facts restated from pinned references; no firmware bytes.

| Short | Pointer | Use |
| --- | --- | --- |
| emu | `refs/emu` @ `80943d6`, `crates/fm1-soc/src/fwsc.rs` | Flash image, unpack, resources, USR bank |
| emu-web | `refs/emu/web/fwsc.js` | `appFromPackage` (strict 20-block subset) |
| emu-soc | `refs/emu/crates/fm1-soc/src/lib.rs`, `machine.rs` | Boot, XIP/SFC, boot object, tests |
| bsp | `refs/bsp`, `loader/ldr_core.c`, `tools/fm1pkg.py` | Loader writes, package builder |
| wiki | `refs/wiki` @ `f10f8fd`, `docs/Firmware-Package-Format.md`, `docs/Flash-Storage.md` | Layout/production facts |

## Constants

| Name | Value | Source |
| --- | --- | --- |
| Flash | `0x100000` (1 MiB), erased `0xFF` | `spiflash.rs:22`, `fwsc.rs:534` |
| XIP | base `0x02000000`; address = `0x02000000 + flash - 0x4000` (`XIP_FLASH_OFFSET=0x4000`) | emu-soc `lib.rs:50,59` |
| RAM / boot params | `RAM_BASE=0x01C00000`; emu `BOOT_PARAMS=RAM_BASE+0x7FC00=0x01C7FC00` | `lib.rs:51`, `machine.rs:1310` |
| Boot params (recording) | `r0=0x01C7FE08`, header at `r0+24=0x01C7FE20` | isa `hw/fm1-2026-11-14-bootprobe/README.md` |
| Trim / ENC key / chip key | `0xF80A` / `0xFFFF` / known FM-1 `0x980F` | `lib.rs:1728`, `fwsc.rs:133,239` |
| CRC-16 | poly `0x1021`, init `0`, MSB-first, no reflect/xorout (XMODEM) | `fwsc.rs:23-32` |
| CRC-32 | reflected `0xEDB88320`, init/xorout `0xFFFFFFFF` (zlib) | `fwsc.rs:185-195` |
| Header block / UFW hdr / entry | `0x30` (`0x2F`+marker) / `0x40` / `0x50` | `fwsc.rs:99-146` |
| Entry types | `0` image, `100` loader, `101` resource, `102` extra region | `fwsc.rs:163,177`, wiki, bsp `ldr_core.c:70` |
| Resource magic / area | `RES1=0x31534552`, `MRS1=0x3153524D`; area `0x97000..0xE0000`; Melodee fixed `0xCB000`; sector `0x1000` | `fwsc.rs:179-183` |
| USR layouts | FM-1: voices `+0x4000`, settings `+0x10000` len 59 tail 0; SMK-37: voices `+0`, settings `+0x4000` len 163 tail 128; 128 slots × 128-byte voice | `fwsc.rs:429-436,455` |
| SMK trim | flash `0xC1000`, 0x22C bytes, `trimdat\0` at `+0x224` | `fwsc.rs:395-413` |
| Max package | `8<<20` bytes (`MAX_PACKAGE`), min `20*0x30` | `web/persistence.js:4,84`, `plugin/src/savefile.rs:11,60` |

## 1. Package layers

`file` = 20+ blocks of `0x30` (`0x2F` payload + marker) = marker-stripped stream of UFW header
(`0x40`) + entries (`0x50` each) + entry data. Entry type 0 is the flash image: flash header +
JLFS directory (from `0x20`) + app area.

**Container/identity** (`fwsc.rs:95-115`): count blocks `n` while `i < 20` or marker at
`i*0x30+0x2F` is `0x7D`; stop at first `i>=20` with another marker or EOF. Identity = markers
before the trailing `0x7D` run, char `i` = `marker(i).wrapping_sub(i+1)`. FM-1 uses 20 blocks;
SMK-37 Pro v016 uses 36 (14 chars + 22×`0x7D`). `unpack` tries `unpack_n(file,blocks)`, and if it
fails and `blocks!=20` retries with `20` (guards a data byte at block 20 reading `0x7D`).

**UFW directory** (`fwsc.rs:122-152`): require `file.len() >= blocks*0x30` and `blocks>=20`, else
`"too short for an FM-1 update package (.fwsc)"`. Concatenate each block's first `0x2F` bytes into
`hdr`; `unmask(hdr[0..0x40],0xFFFF)`; require `crc16(hdr[2..0x40])==u16le(hdr,0)` else
`"not an FM-1 update package (.fwsc)"`. Entry count `u16le(hdr,8)`. For `k<count`, `at=0x40+k*0x50`;
if `at+0x50>hdr.len()` stop silently; copy 0x50 bytes and `unmask(entry,0xFFFF)`. Entry (LE):
type `u16`+0, CRC-16 `u16`+4 (loader's type-102 CRC), offset `u32`+8, length `u32`+12, extra
`u32`+0x14 (type 101/102 flash address). `stream=hdr+file[blocks*0x30..]` (markers removed);
offsets count the stream. For 36-block headers the header reaches image offset `0x400`, so
removing its markers strips 36 bytes from the image start at `0x6C0` onward (intentional).
`entry_data` = `stream[off..off+len]` with checked add. `raw_flash_n`: first type-0 entry; none ->
`"no flash image in the package"`, bad range -> `"truncated package"`.

**ENC/CRC-16** (`fwsc.rs:16-32`): `unmask(buf,key)`: per byte `b ^= key&0xFF`; `key=(key<<1)^(key&0x8000?0x1021:0)`
mod 16 bits. `crc16`: per byte `crc^=b<<8`, 8 shifts with poly `0x1021`.

## 2. Flash image, key, directory

`head` (32 bytes, read from bytes already unmasked `0xFFFF`; `fwsc.rs:42-61`): offset `u32`+4,
size `u32`+8, flags `u8`+12, `last = u16le(+14)!=0`, name = 16 bytes at +16 up to NUL.

`unpack_n` (`fwsc.rs:310-389`):
1. `raw=raw_flash_n(file,blocks)`, `flash=raw.clone()`.
2. Walk `o=32,64,...` while `o+32<=flash.len()`: unmask `flash[o..o+32]` `0xFFFF`; read head.
   - Name `isd_config.ini` and `offset+34<=flash.len()` (`config_at`,`fwsc.rs:255`): compute
     `chip_key(blob)`; if `crc16(blob[0..32])==u16le(blob,32)` set checked key, else keep as
     unchecked fallback (checked wins anywhere; else last unchecked).
   - Name `app_dir_head` with `flags==0x81` and no area yet: `area=offset`.
   - Stop after `last!=0`; else `o+=32`.
3. Require key and area else `"no chip key or app area in the flash image"`.
4. `chip_key` (`fwsc.rs:238-253`): `sum=(sum(blob[0..16]) as u32)&0xFF`; `>=0xE0 -> 0xAA`,
   `<=0x10 -> 0x55`; bit `i` of key set when `(blob[16+i]^blob[15-i]) < sum` (unsigned bytes).
   FM-1 decodes to `0x980F`.
5. `first=32+(32-area%32)%32` (0x20 aligned, up to 0x3F unaligned: area head through end of its
   32-byte image block). Require `area+first<=flash.len()` else `"app area runs past the flash image"`.
6. Unscramble `flash[area..area+first]` base `area`; `size=head(flash,area).size`; require
   `area+size<=flash.len()` same error; if `size>first` unscramble `flash[area+first..area+size]`.
7. `dir`: heads at `area+32, area+64, ...` while `o+32<=area+size`, stop after `last`. Require a
   head named `app.bin`, else `"no app.bin in the app area"`.
8. `end`: head `PRCT` with `offset==0` -> its `size` if `> area+size` and `<= flash.len()`, else
   `area+size`. If larger: `blk=area+first+((area+size-(area+first)) & !31)`; `t=raw[..end]`;
   unscramble `t[blk..end]` base `area`; copy `t[area+size..end]` into `flash` (bytes before
   `blk` stay). This decrypts the `EXT_RESERVED` directory (V16 `USER`) after the app area.
9. `res=resources_n(file,blocks)` (section 4). Return `Unpacked`.

**Scrambling** (`unscramble`,`fwsc.rs:290-297`): per 32-byte block from `from`, key =
`key ^ (((from+i-base)>>2) as u16)`, `unmask` `min(32,len-i)` bytes. Block `k` uses `key ^ 8k`.
SFC hardware does the same (`Soc::xip_block`,`lib.rs:464-475`); self-inverse per block.

## 3. `Unpacked` contract (`fwsc.rs:63-93`)

| Field | Meaning |
| --- | --- |
| `identity` | Container identity, e.g. `FM-1_015`, `SMK-37 Pro_016` |
| `raw` | Flash image as stored (masked heads, scrambled area), not grown to 1 MiB |
| `xip` | `flash[area..]` after unmasking dir heads and unscrambling area and `end` extension; mapped at XIP `0x02000000` |
| `area` / `size` | App area flash offset (`0x4000` stock) / its head's size |
| `end` | Protected image end (`PRCT` size if valid, else `area+size`); SFC decrypts to here |
| `dir` | App-area directory heads (`app.bin`, region descriptors `PRCT`, `USR`, ...) |
| `key` | 16-bit chip key |
| `res` | Last type-101 entry as `Some((flash_offset, bytes))`, else None |

`raw` excludes markers and trailing package entries (type 100/101/102). `xip` starts at the area
head (`xip[0]` is not flash 0) and runs to `raw.len()`; bytes past `end` stay as stored.
`stock_from_package` falls back to app offset `0x120` only if absent, but `unpack` requires `app.bin`.

## 4. Type 101 resources and type 102 extra regions

**Type 101** (`resources_n`,`lay_resources`,`fwsc.rs:197-236`): only the last type-101 entry
counts. `data=entry_data(stream,e)`; require `len>=32`, `len%0x1000==0`, and
`u32le(data,28)==crc32(data[..28])` else None. Record: magic `u32`+0, payload length `u32`+4,
payload CRC-32 `u32`+8, reserved +12..28, record CRC-32 `u32`+28, payload +32. Magic: `MRS1` ->
base fixed `0xCB000` (ignore entry +0x14); `RES1` -> base `u32le(entry,0x14)`; else None. Check
`base%0x1000==0`, `0x97000<=base<0xE0000`, `data.len()<=0xE0000-base`, and
`len<=data.len()-32`. `region=data`; if `crc32(data[32..32+len])!=u32le(data,8)` fill
`region[0..32]` with `0xFF` (record erased, payload still laid). Return `Some((base,region))`.
`lay_resources`: copy whole `region` to `flash[base..]` if in bounds (silently skipped otherwise).

Loader order (`bsp/loader/ldr_core.c`): app area, then type 101, then type 102; 101/102 failures
never fail an install. Our fresh-chip image should contain the same resulting bytes.

**Type 102** (wiki; `bsp/loader/ldr_core.c:70-73,416-500`) is **not implemented in `fwsc.rs`**:
type `102`, offset +8, length +12, flash base at +0x14, entry CRC-16 at +4. Only first 4 entries
in package order; require `offset!=0`, `size!=0`, `size%0x1000==0`, `base%0x1000==0`, region fits
`[FL_APP_END,LDR_DATA_LO)` or `[0xE5000,0xFC000)` (`FL_APP_END=0x93000` stock or bigger app end;
`LDR_DATA_LO=max(FL_APP_END,0x97000)`), never the data area. Raw bytes, no commit record; loader
writes first sector last, skips unchanged sectors, keeps regions whose flash CRC-16 equals the
entry CRC-16, aborts if a sector carries saved-object marker `X0X0`. For a fresh image, lay each
valid region at `base` after 101. To match fm1-emu byte-for-byte on the catalogue omit 102 and log
when present; implement it behind a flag until a gate package needs it.

## 5. Flash build and boot state

`stock_from_package(pkg,syx)` (`lib.rs:1692-1716`):
1. `u=unpack(pkg)`.
2. `board=Board::of_identity(u.identity)`: uppercase; prefix `SMK`/`MKE`/`STARRYKEY` -> SMK-37,
   else FM-1 (`lib.rs:245-252`).
3. `flash=full_flash(u.raw,0x100000)`: clone, resize to `max(0x100000,raw.len())` with `0xFF`
   (a longer raw stays longer; the chip is 1 MiB, so decide to flag/truncate in Blood).
4. `lay_resources(flash,u.res)`.
5. SMK-37 only: `smk_trim_fill_defaults(flash)` (`fwsc.rs:395-413`): if `len>=0xC122C` and marker
   at `0xC1224..0xC122C != b"trimdat\0"`, write 16 pad curves (u16×5 at `0xC1000+0x08+10*p`:
   50,550,720,850,950), 37 key curves (at `+0xA8+10*k`: 5,640,800,920,980), pedal at `+0x21A`:
   20,850,920,980,1010, marker `trimdat\0`.
6. `usr=u.entry("USR").offset`; `layout=UsrLayout::of(board)`. If `usr`: `usr_fill_defaults`
   skips if `usr>flash.len()`, ranges exceed flash, or any voice byte != `0xFF`. Ranges: FM-1
   voices `[usr+0x4000,+128*128)`, settings `[usr+0x10000,+128*59)`; SMK-37 voices `[usr,usr+0x4000)`,
   settings `[usr+0x4000,+128*163)`, 128-byte tail after (`+0x9180..+0x9200`). Writes 8 built-in
   voices (`EMU E.PNO`, `EMU BASS`, `EMU BELL`, `EMU BRASS`, `EMU PAD`, `EMU CLAV`, `EMU MARIMB`,
   `EMU ORGAN`), fills to 128 with `INIT VOICE`, zeroes settings+tail. Blank bank gets it; a
   written one stays. Optional `syx`: 4096 bytes or 4104-byte DX7 dump (`F0 43 0n 09 20 00..F7`),
   32 voices into slots `first..first+32`, zeroes `0xFF` settings bytes there (`fwsc.rs:561-588`).
7. `app=u.entry("app.bin").offset` (fallback 0x120); `entry=XIP_BASE.wrapping_add(app)`
   (`0x02000120` V15, `0x02000140` V16 when the head says 0x140); this is `pc` and recorded `r1`.
8. Return `Stock{xip,flash,entry,board,identity,key,app_end:u.end,usr,usr_layout}`.

**Boot object** (`write_boot_info`,`lib.rs:1741-1754`; `stock_boot` 1718-1725; `machine.rs:1433-1440`):
`stock_boot` sets board, loads `flash`, `soc.xip_flash=true`, writes boot info at `BOOT_PARAMS`,
sets `r0`; with SFC on, `sfc_boot(key,app_end)` writes `0x4030C = XIP_BASE.wrapping_add(app_end
.saturating_sub(0x4000))`, `0x40308=0x07FFFFFF`, `0x40300=3` (`lib.rs:494-500`), so blocks up to
`end` decrypt. `write_boot_info(soc,at,flash)`: `head=flash[0..32]` (needs >=32 bytes),
`unmask(head,0xFFFF)`; `chip=flash_key(flash).unwrap_or(0)`; write six LE words at `at`:
`[at+24, 0x4000, 0x02000000, chip|(0xF80A<<16), 0xFFFFFFFF, 0xFFFFFFFF]`; copy the 32 unmasked
header bytes to `at+24..at+56` (56-byte block; word 0 points at chip info, words 4/5 are blank
MAC). `flash_key` (`fwsc.rs:264-288`) walks directory from 0x20, returns the first CRC-checked
`isd_config.ini` key else the last unchecked one else None. `Soc::xip` reads `xip`, and with
`xip_flash` reads past it from the flash chip through SFC CON/UNENC (`lib.rs:430-475,915-919`).

**Address discrepancy:** recording `r0=0x01C7FE08` (header `0x01C7FE20`) vs fm1-emu
`BOOT_PARAMS=0x01C7FC00` (header `0x01C7FC18`). Layout is identical and stock apps read via `r0`.
Keep the address a parameter; match the recording in Blood unless a catalogue firmware depends on
the fixed address.

## 6. Web `fwsc.js` vs Rust `fwsc.rs`

`appFromPackage` (`web/fwsc.js:85-116`) always assumes 20 blocks (flash offset adds 20 markers,
not `blocks`); requires a **CRC-checked** `isd_config.ini` (no unchecked fallback); `app_dir_head`
flags `0x81`; finds `app.bin` only with `flags==0x82`; trims trailing `0xFF` from its size and
returns just app bytes (no `PRCT`/`EXT_RESERVED`, no 101/102 resources, no `xip`/flash).
`flashFromPackage` returns the raw type-0 image. Rust accepts `app.bin` by name regardless of
flags and keeps the full size. Use Rust semantics for catalogue parity; log any difference.
`tools/fwsc_extract.mjs` wraps `appFromPackage`; `web/fwsc.test.mjs` tests Hub/catalogue fetching.

## 7. Errors and edge cases (return errors, never panic)

Exact errors: `"too short for an FM-1 update package (.fwsc)"`, `"not an FM-1 update package
(.fwsc)"`, `"no flash image in the package"`, `"truncated package"`, `"no chip key or app area in
the flash image"`, `"app area runs past the flash image"`, `"no app.bin in the app area"`.
Resource checks return None silently. Existing tests (`fwsc.rs:809-904`) cover area values
`0x2F0/0x300/0x00FFFF00/0xFFFFFFE0/F0/u32::MAX`, sizes past image, `isd_config.ini` offsets near
end, USR past flash, app offset near `u32::MAX` (entry wraps via `wrapping_add`), `checked_add`
everywhere, cuts inside header/image error (cuts in trailing data may still unpack), single-byte
flips in app code still unpack, and every flip must error or unpack safely. `container` can count
36+ blocks; the 20-block retry only happens on failure. Guard `full_flash` >1 MiB and
`write_boot_info` short flash in Blood.

## 8. Synthetic test-vector plan (no firmware bytes)

Write a small independent fixture builder (do not copy the Rust test helper) and test:
1. **Minimal FM-1 package** `FM-1_015`, 20 blocks: 0x300-byte plain image with 32-byte flash
   header; `isd_config.ini` head at 0x20 -> blob at 0x80 (32 bytes+CRC); `app_dir_head` flags
   `0x81,last=1` at 0x40 -> area 0x100 (also test 0x4000); area head size 0x100; directory
   `app.bin` offset 0x80 size 0x80, `PRCT` offset 0 size 0x280, `USR` offset 0xEA000 size
   0x12000. Scramble area with `chip_key(blob)`; wrap as one type-0 entry + 20 marker blocks.
   Assert identity, area/size/end/key, dir names, decoded `xip[0x80..0x100]`, entry
   `0x02000000+0x80` (plus custom 0x140), `raw` equals stored image.
2. **Container**: 20-block `FM-1_015`, 36-block `SMK-37 Pro_016`, a byte `0x7D` at block 20
   exercising the fallback, and `20*0x30-1` bytes -> error.
3. **Unaligned area** (e.g. 0x110): verify `first=0x30`, scrambling grid, area ending mid-block
   with `PRCT` extension decrypting from the correct block base.
4. **Key selection**: bad-CRC then good-CRC entries (checked wins); only bad (unchecked used); no
   key -> error; blobs decoding to `0x980F` and sum edges `0xE0/0x10 -> 0xAA/0x55`.
5. **Cipher**: scramble/unscramble blocks at 0/32/64 of a known pattern; block key `key^8k`;
   self-inverse on a partial final block.
6. **Type 101**: `RES1` at word 0xAB000; `MRS1` fixed 0xCB000 regardless of word; last of two
   wins; bad record CRC -> None; address 0/misaligned/out of `0x97000..0xE0000` -> None;
   non-sector length -> None; payload length > region -> None; bad payload CRC -> record `0xFF`,
   payload laid; `lay_resources` bounds check.
7. **Type 102** (if implemented): valid windows, non-sector size ignored, only first 4, region in
   data area ignored.
8. **Type 100** in stream: `raw` unchanged.
9. **Malformed matrix**: bad header CRC, truncated entry count, type-0 overflow, missing type 0,
   missing `app.bin`, area/size bounds above; cut every prefix and flip every header/image byte
   -> error or safe unpack.
10. **Flash/boot**: `full_flash` fills `0xFF`; 101 laid; blank USR gets 8 voices + `INIT VOICE`
    and zero settings while written USR stays; SMK trim defaults/marker; `write_boot_info` words
    and unmasked head, no key -> chip 0; `sfc_boot` registers for `app_end` above/below 0x4000.
11. **Catalogue smoke**: fixture 1 wrapped with a fake `tests/catalog.json` hash/byte entry.

## 9. Catalogue package sanity conditions

Catalogue = `web/firmwares.json` (528 firmware entries, 1 `byo`, plus 3 skipped IDs) intersected
with `tests/catalog.json` (527 on 2026-12-23). Every package must satisfy:
1. File exists; size `>= 20*0x30` and `<= 8 MiB`.
2. `SHA-256(file)` first 16 lowercase hex == `catalog[id].package`; mismatch is
   rebuilt/mismatch, never silently substituted (`catalog_check.py`, `fetch_firmwares.mjs`).
3. `container` gives `blocks>=20` + identity; UFW header CRC `hdr[0..2]` checks; entry table
   parses; first type-0 entry exists and range is in-stream.
4. Raw flash image `<= 1 MiB` (flag if larger); `unpack` succeeds.
5. Key came from a CRC-checked `isd_config.ini` (report separately if unchecked fallback only).
6. Exactly one first `app_dir_head` flags `0x81`; area within image; `first` and area `size`
   within image; heads/names decode after unscrambling.
7. Directory has `app.bin`; its offset/size fit the app area (Rust only checks name); `PRCT`
   offset 0 has size in `(area+size, raw.len()]` when the package relies on `EXT_RESERVED`;
   `end` in `raw`.
8. `app.bin` flags/offset used for entry (`0x82` expected by web); entry `XIP_BASE+offset`
   (stock `0x02000120`; V16 `0x02000140` known exception).
9. If type 101 exists: `resources_n` Some; record CRC-32 good; magic valid; base/size aligned in
   `0x97000..0xE0000`; payload length fits; payload CRC-32 good (else report record-erased fallback).
10. If type 102 exists: first four sector-aligned base/size in allowed windows and entry CRC-16
    good (currently unsupported/ignored in emu; list it).
11. `USR` offset within flash if present, or USR fill skipped as emu does.
12. Robustness: cuts inside header/image error; header/head/image flips error or unpack without
    panic; app-code flip still unpacks.
13. Audio stage: `catalog_check.py` runs 8 s at 240 MHz, keys
    `2000:C4,2000:m903c64,3500:C4^,3500:m803c00,5000:PLAY`, JIT == interpreter, `>=44100*4` audio
    bytes, audio hash (SHA-256 first 16 hex of first `bytes` bytes) equal when package hash matches.

Report counts and the first failing condition per package.

## 10. Licensing

* fm1-emu (`fwsc.rs`, `web/fwsc.js`, `lib.rs`) is **MIT** (© Joakim Eriksson): port facts/algorithms,
  include the MIT notice in `THIRD_PARTY_NOTICES.md`, do not paste code.
* FM-1 wiki is **CC BY-SA 4.0**: restate facts with attribution/link, do not paste text/code.
* felucca-bsp (`fm1pkg.py`, `ldr_core.c`) is **MPL-2.0**; Felucca is GPL-3.0: read for facts only;
  do not copy files/code.
