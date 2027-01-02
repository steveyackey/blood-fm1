# Final catalog shard run, 2027-01-02

Command: `/tmp/fm1-final3 check --all --shard i/16 --json` (8,000 ms guest,
compat-240, release build at `e3bb34d`; `lrry` re-run solo with the 900 s wall
limit at `9135429`). All 525 cached packages from the 527-entry catalog were
checked (2 unavailable upstream). Merged machine-readable results:
[catalog-run-2027-01-02-final.json](catalog-run-2027-01-02-final.json).

## Result

| Gate | First baseline | Midpoint | Final |
| --- | ---: | ---: | ---: |
| Entries | 527 | 527 | 527 |
| Checked | 525 | 525 | 525 |
| Missing from cache | 2 | 2 | 2 (`pitoresq`, `vcsfm1`) |
| **Pass (all gates)** | 165 | 194 | **515** |
| Fail | 360 | 331 | **10** |
| Booted to guest limit without fault/gap/exception | 524 | 525 | **525** |
| Screen complete, non-blank, display on/lit | 525 | 525 | **525** |
| Pinned packages (`match`, 417) passing | 112 | 97 | **417 / 417** |
| Pinned audio hash matches | 70 | 54 (+ expected silence 43) | **417** (374 sound + 43 expected silence) |
| Pinned audio mismatches | 297 | 319 | **0** |
| Updated packages (`updated`, 108) passing | 95 | 97 | **98** |
| Updated packages silent with no oracle | 13 | 10 | **10** |
| Unknown-access packages | 78 | 0 | **0** |
| CPU exception packages | 1 | 0 | **0** |
| Chip resets (firmware soft resets, allowed/reported) | 1 | 1 | **15** (all `soft 0x40`; 0 watchdog/hard) |
| Dropout packages | 1 | 1 | **1** (`fmlarynx`, pinned hash reference-matched; 21 late dropouts, allowed when pinned match) |
| Gaps / not ready | 0 | 0 | **0** |

Categories:
- Pinned (`match`, 417): **417 pass** — 374 non-silent with exact 8 s audio hash
  match and 43 catalog-expected-silence (`silent_expected=true`).
- Updated (`updated`, 108): **98 pass** (non-silent, audio hash unchecked),
  **10 fail** (silent, no catalog hash oracle), 2 missing not counted.
- Every checked package reached `stopped=limit_guest`, had a complete
  non-blank screen, `unknown_accesses=0`, `exceptions=0`, 0 gaps/not_ready.

## Remaining failures (10 updated silent packages)

Reference `fm1-live` bench at the same 8 s script is silent for all 9 runnable
ones too, and their screen framebuffer hashes match ours; `loom` runs in ours
and halts in reference (`copex.ppi` mode 22 missing from reference ISA).
Details in [notes/updated-silent-catalog-2027-01-02.md](notes/updated-silent-catalog-2027-01-02.md):

| ID | Why silent in both | Notes |
| --- | --- | --- |
| `jekyllhyde` | updated build listens on MIDI channels 3/4 (`0x92/0x93`) only | alternate script sounds (peak 9497) |
| `aislingfx1` | FX unit expects USB-audio computer input | screen: "NO COMPUTER OR SOUND CARD" |
| `camelgroove` | responds to MIDI channels 2-5 / physical N21..N26 | script uses ch 1 + C4 |
| `tessera-midi` | awaits USB host menu selection | screen: "TURN ON USB HOST?" |
| `radiotodrone` | requires Wi-Fi network | not modeled |
| `sum1` | SID player with 0 songs; needs USB upload | |
| `sidj` | SID player with 0 songs; needs USB upload | |
| `muckefm` | refuses to run without M-VAVE bootloader | red "Unknown bootloader" screen |
| `infekt` | physical key onset needs ~2 s hold | MIDI alone silent; 2.5 s hold sounds |
| `loom` | sequencer grid with no steps/sound | reference halts on missing `copex.ppi` mode 22 |

`lrry` (updated, previously hit the 600 s wall limit at 7.49 s) now completes
8.0 s in 460 s solo (900 s limit); non-silent, 0 resets/dropouts/unknowns,
screen hash `0xbed433e60cc1c40f`, audio peak 0.1451.

## What fixed the pinned catalog

1. Compat boot (`compat-240`, fm1-emu boot params, pair 2-cycle timing, skip_idle,
   core1 slices/probing), USB detached in compat, SARADC key pill LCG noise.
2. Device models: TIMER0-3, SRAM2/OVL, HWDSP/HWEQ/HWSRC (exact HWSRC kernel),
   board analog rows, flash/USR defaults, SFCENC boot, DBG PC window and
   DBG_EN NULL-page guards, speculative fetch/flags_read_later lookahead
   side effects and full 1 MiB XIP + 512 KiB RAM `ref_fetched` bitmap.
3. Check gate: traps stop early with names; unknown accesses never pass;
   soft resets and dropouts allowed only when they are firmware/reference
   behavior (soft reset always reported; dropouts allowed only with an exact
   pinned audio match); expected silence accepted only when the catalog hash is
   silence.
4. Audio capture/fidelity: ALNK/DAC halves, USR defaults, exact 44,117.6 Hz
   timing, reference block/chunk scheduling.

## Provider drift

- 417 pinned packages match their catalog pack hash and fill all 417 audio
  oracles.
- 108 packages resolved to newer Hub builds (`updated`): their catalog audio
  hash is not checked; 98 make non-silent sound, 10 are silent because the
  updated firmware needs other inputs/devices or refuses to run.
- 2 packages (`pitoresq`, `vcsfm1`) are unavailable upstream.
- Stock `mvave-v15` (pinned `db1642b2…`) passes with exact pinned audio hash
  `b9998d5714f67111`; 60 s both-cores session check reached 60.3 s with core 1
  active, no fault/unknown/exception/error.
