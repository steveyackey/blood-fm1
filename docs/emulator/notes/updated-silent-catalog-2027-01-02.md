# Updated catalog packages: reference checks and r10groove speed fix (2027-01-02)

Scope: the 10 updated (rebuild) packages that were silent in the compat run
(`jekyllhyde`, `aislingfx1`, `camelgroove`, `tessera-midi`, `radiotodrone`,
`sum1`, `sidj`, `muckefm`, `infekt`, `loom`) and the wall-time timeout of
`r10groove`. Reference binary: `~/.cache/blood-fm1/refs/emu/target/release/fm1-live`
(fm1-live 0.6.1 `80943d68c`, 2026-12-23), cache packages in
`~/.cache/fm1/packages`, our build from the current tree.

Command per package (reference):

```sh
FM1_BENCH_WAV=/tmp/ref-runs/<id>.raw \
FM1_BENCH_JSON=/tmp/ref-runs/<id>.json \
FM1_BENCH_PANEL=/tmp/ref-runs/<id>.ppm \
FM1_BENCH_KEYS="2000:C4,2000:m903c64,3500:C4^,3500:m803c00,5000:PLAY" \
  fm1-live --fwsc ~/.cache/fm1/packages/<id>-<hash>.fwsc --mhz 240 --bench 8000
```

Reference LCD frame for screen comparison: same keys with `--shot 8000 --lcd-only`
(writes `work/lcd.ppm` in a temp cwd; no reference files modified). The PPM
RGB888 (bit-replicated RGB565) was converted back to RGB565 and hashed with the
same FNV-1a as `board.Screen.hash64`.

## Reference result for the 10 updated silent packages

All 9 runnable packages are **silent in the reference too** (raw all zero,
`starvedHalves: 0`), and our 8 s screen hash equals the reference LCD hash
exactly for every one of them. So the compat emulator is not dropping audio
for any of these; the updated package itself stays silent with the fixed
catalog script.

| id | our package (catalog old) | ref wall | ref peak / starved | our screen hash = ref | screen / root cause |
| --- | --- | ---: | --- | --- | --- |
| `jekyllhyde` | `ecc98b62386c093b` (`7feb73b268f2b01f`) | 0.77 s | 0 / 0 | `0x861a00def5a34e29` | Jekyll/Hyde UI, "SPLIT C4", "CH3 LOW" / "CH3 HIGH+CH4". Updated build responds only to MIDI status `0x92`/`0x93` (channels 3/4); catalog script sends `0x90` (channel 1) and physical C4. Probes: MIDI ch 3/4 note C4 gives peak 9497; channels 0/1/4..15, all physical keys N0..N26, encoders and pot give 0. |
| `aislingfx1` | `17db516f34595d3c` (`41ae37d3d478737c`) | 1.11 s | 0 / 0 | `0x9fed028a5186a9ca` | FX-1 UI says "NO COMPUTER OR SOUND CARD": expects USB-audio host/computer audio input; none is supplied. |
| `camelgroove` | `b86222d962b26757` (`bebc8841ec6baafd`) | 1.55 s | 0 / 0 | `0xa430b997df2e05fa` | Camel Groove UI (P1, 125, PLAY ON, 2 BARS). Probes: MIDI status `0x91..0x94` (channels 2–5) on C4 give peaks 5820–13121; physical keys N21/N23/N24/N26 (D5/E5/F5/G5) sound; catalog script's channel 1 (`0x90`) + C4/N7 is unmapped and silent. |
| `tessera-midi` | `4f0268c8f96c2a5c` (`6483aae14e480f3c`) | 1.22 s | 0 / 0 | `0xc0831b956c820c3d` | Modal prompt "TURN ON USB HOST? NO COMPUTER: PLAY USB GEAR [NO] [YES]" is still up at 8 s; script never confirms the selection (and USB host/MIDI gear is absent). |
| `radiotodrone` | `06f454ef42c3313d` (`159fef83d0b23038`) | 1.77 s | 0 / 0 | `0x3ef829982af40321` | "RADIO REQUIRES WI-FI / HOLD OCT- AND PRESS GLO THEN SEL FOR NETWORKS"; no Wi-Fi/network device in the model. |
| `sum1` | `ff662e0f8a550610` (`72ec15b4b3c731b7`) | 1.48 s | 0 / 0 | `0xd34bb6d3cdb9a706` | SUM-1 SID player "0 SONGS", inputs 1–4 UNPLUGGED: "NO SONGS YET. ADD THEM AT thomasj.github.io/fm1-sidj IN CHROME OR EDGE, THE FM-1 ON USB". Needs SID song upload over USB. |
| `sidj` | `bf9fb24963a2b8a0` (`913fc8e5c3a1b2e7`) | 1.67 s | 0 / 0 | `0xcc6e883d691ef8bb` | SiDJ player "0 SONGS": "NO SONGS YET. ADD THEM AT thomasj.github.io/fm1-sidj IN CHROME OR EDGE, THE FM-1 ON USB". Needs SID song upload over USB. |
| `muckefm` | `1c9fd8528bec8562` (`a5e6c6a636232b96`) | 1.87 s | 0 / 0 | `0x6b6eea80a1b44708` | Red screen "Unknown bootloader / Fune writes nothing here / M-VAVE's own bootloader only": package refuses to run (updated package/bootloader mismatch); silent in both. |
| `infekt` | `d7ace16418c3e66a` (`ddd534c3d1420aff`) | 0.94 s | 0 / 0 | `0xe070d08d7e55bd44` | Synth UI (`PLAY A001 Init Saw`, CPU 1%). Probes: physical note keys give sound only when held at least ~2.04 s (onset 2.0 s after key down; peaks 3134–3173 for a plain hold, 7451 when the script's PLAY follows at 5000 ms); MIDI DIN messages on all 16 channels give 0. Catalog script holds C4 only 1.5 s (2000→3500 ms), so silent in both. Confirmed our emulator also produces sound for a 2.5 s C4 hold (peak 7451/32768) and for Jekyll/Hyde on MIDI status `0x92` (peak 9497/32768), matching reference probe peaks. |
| `loom` | `89c9714ad39d5606` (`bbc5dba409676f64`) | n/a (halt) | n/a | `0xa68f7d3e995beea7` (ours) | Reference halts: `Decode(UnknownInstruction { raw: 0x1c21b7220016e1ff, addr: 0x0203c87a }) at pc 0x0203c854`. It is `ff e1 16 00` = `copex(r1_r0) (22)`, `pi:copex.ppi` in the full `isa/pi32v2.toml` table (our emulator implements it); the reference's `isa/fm1.yaml` has no copex entries. Our run reaches LOOM's "Steps" sequencer. With the catalog script PLAY is still held at 8 s, so the PLAY help overlay is shown ("let go to close the help"). Test with PLAY released at 6000 ms shows the sequencer grid (T1 kit kick, S1 120.0, Pattern 1, Pat Len 16, Scale 1, Direction forward) with no active step/sound yet; audio is zero in both (reference cannot run the new build). |

Summary: none of the 10 is a missing compat device/CPU feature relative to the
reference catalog script. The updated packages changed observable behavior
(MIDI channel/track mapping, 2 s key hold, empty SID song library, modal/USB/
Wi-Fi prompts, bootloader refusal, help overlay/empty pattern) or require an
external input/network/bootloader that the script (and reference) does not
provide. All screens match the reference where the reference runs.

## r10groove wall-time failure

Before fix: `r10groove` (updated `a28f49132aa8a92d`, old catalog
`489d1269e6b5fa86`) hit the 600 s wall limit at 5.406 s guest, 1.029 G steps,
screen `0x22c98a0ff42dd1f1`, peak 0.174469, 926720 audio bytes.

Cause: compat-mode reference-icache occupancy (`ref_fetched` in
`emulator/machine.blood`) was clipped to the first 512 KiB of XIP
(`ref_fetch_bit_index` used `xip_span = 0x80000`). `r10groove`'s updated app is
772 KB and executes code above `0x02080000` (e.g. PC `0x02094208`). For every
instruction there `ref_bit_test` returned false and `ref_bit_mark` was a no-op,
so `compat_ref_prefetch` repeatedly decoded the lookahead block and ran
`ref_flags_read_later` (up to 32 decodes, `isa.format`, `Vec` allocations)
on every instruction. Profile at 1.2 s guest: `compat_ref_prefetch` 419
samples, `std.find_in_slice` 226, `isa.format` 136, `isa.build_decoded` 109,
`std.rt.buf_free_bytes`/`buf_grow_val`/`memmove` ~250.

Fix: cover the whole 1 MiB XIP window (524288 bits) plus 512 KiB RAM (262144
bits), 98304-byte bitmap (`REF_FETCH_XIP_SPAN = 0x100000`, decode limit raised
to 131072); `ref_fetch_bit_index`/mark/test and snapshot round-trip updated,
test in `emulator/compat_tests.blood`. Reference's own icache
(`icache_slot`/`fetch_at`) has no 512 KiB cap, so this is reference-faithful.

After fix: 1200 ms guest 6.34 s wall (was 35.4 s). Full 8 s check passes in
117.68 s wall (limit 600 s), 1.640 G steps, 8000.0 ms guest, peak
0.174468994140625, 1,384,448 audio bytes; audio bytes are **byte-identical**
to the reference 8 s raw (same SHA-256 prefix `f2362334cf6cca28`), and screen
hash `0x5387bbbca0163fa1` equals the reference LCD hash.

Regression set (each full 8 s check with the fixed build): `386dx`, `a22`,
`chiptrack`, `sq80`, `visceratape`, `mvave-v15`, `granular1`, `emeraldym`,
`minigrain`, `mono2k`, `penumbra`, `arpattack`, `anthem`, `afterimages`,
`fmmo`, `fmlarynx` — all 16 pass with pinned audio hash matches. The first 11
and `fmlarynx` are byte-for-byte unchanged from the previous shard run.
`arpattack`, `anthem`, `afterimages` and `fmmo` previously mismatched their
pinned hashes and now **match** them (`bee2f9efe5b4b9df`, `405ed0595528c6c8`,
`e42692ac84368511`, `a56ff9e06631d684`); they also have code above the old
512 KiB XIP bitmap cap, so their lookahead prefetch/DBG_EN side effects are
now reference-faithful too. `r10groove` passes (audio unchecked, non-silent,
matching the reference raw and screen); wall times were ~1.2–1.5x the
previous shard's numbers because this regression ran alongside the rest of
the machine's load, not because of the change.
