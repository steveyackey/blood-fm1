# Final catalog shard run, 2027-01-02

Command: `/tmp/fm1-finalcat check --all --shard i/16 --json` (8,000 ms guest,
compat-240, release build after compatibility mode, TIMER0-3/SRAM2/HWDSP/
HWEQ/HWSRC, board analog rows, default USB attach, stock USR defaults, trap/
check integration, before sound/fw/lofi). 16 parallel shards on 18 cores;
wall time ~1 h 45 min. Merged machine-readable results:
[catalog-run-2027-01-02-final.json](catalog-run-2027-01-02-final.json).

## Result

| Gate | Old baseline (2027-01-02) | Final run |
| --- | ---: | ---: |
| Entries | 527 | 527 |
| Checked | 525 | 525 |
| Missing from cache | 2 | 2 (`pitoresq`, `vcsfm1`) |
| Booted to guest limit without fault/gap/unknown instruction | 525 | 525 |
| Screen complete, non-black, display on/lit | 525 | 525 |
| **Pass (all gates)** | **165** | **194** |
| Fail | 360 | 331 |
| Unknown-access packages | 78 | **0** |
| CPU exceptions | 1 | **0** |
| Chip resets | 1 | 1 (`fmarcave`, soft 0x40) |
| Audio dropout packages | 1 (`fmlarynx`, 21) | 1 (`fmlarynx`, 21) |
| Pinned audio hash match (non-silent) | 70 | 54 |
| Pinned expected-silence match (passes) | 42 (old gate failed) | 43 |
| Updated packages pass (audio unchecked, non-silent) | 95 | 97 |
| Updated packages fail (silent/no oracle) | 13 | 10 |
| Pinned audio hash mismatches (non-silent) | 297 | 319 |
| Pinned silent mismatches | 8 | 1 |

Categories:
- Pinned packages (`match`, 417): **97 pass** = 54 exact audio-hash matches + 43
  catalog-expected-silence matches (`silent_expected`); **320 fail** = 319
  non-silent audio hash mismatches + 1 silent mismatch.
- Updated packages (`updated`, 108): **97 pass** (non-silent, audio unchecked);
  **11 fail** = 10 silent/no-oracle + 1 chip reset (`fmarcave`); 2 missing.
- All 525 checked packages: `stopped=limit_guest`, complete screens, `unknown
  access = 0`, `exceptions = 0`, 0 gaps, 0 not_ready; core 1 scheduling active
  where released.

## What changed from the first run

- TIMER0-3 + SRAM2/OVL + HWDSP/HWEQ/HWSRC removed **all** unknown accesses
  (78 packages / 145M accesses -> 0) and fixed the silent-audio root cause
  (8 pinned silent mismatches -> 1; 3 expected-sound updated packages now
  non-silent).
- Stock USR defaults raised V15 audio from near-silence to peak 0.1855 (still
  hash-mismatched) and changed several package audio paths.
- Strict gate now fails unknown accesses, dropouts, resets, exceptions;
  42-43 pinned all-zero oracle cases pass as expected silence.
- Compat timing fixed 386dx/a22/chiptrack in isolation, but this binary
  (before `da7eaa7`) shows their hashes differing again (e.g. 386dx got
  `5ab8944372bfda9e` vs expected `246c37b2002a00fb`). `da7eaa7` later fixed
  both causes: compat mode now detaches the default USB cable (fm1-emu package
  boot does not plug USB) and applies fm1-emu's +-1 SARADC pill LCG noise on
  channels 0/1. After `da7eaa7`, 8 s checks of 386dx/a22/chiptrack/sq80 all
  match their pinned hashes again (pinned exact matches go from 54 to 58,
  total pass 198 + 1 pending smoke rerun of the full catalog). Network audio
  hash mismatches remain the one large gate (315 pinned non-silent after that).

## Remaining work

1. Rerun full catalog after `da7eaa7` to record the updated baseline.
2. Investigate remaining ~315 non-silent hash mismatches (timing/audio model
   fidelity; not capture/conversion/order).
3. `fmlarynx` dropouts (21) and `fmarcave` soft reset; 10 updated silent
   packages have no non-silent oracle (some need USB/BLE/alternate inputs).
4. Speed: wall median ~136 s/package, max 573 s; 16-shard run still ~1.75 h.
