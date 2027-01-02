# Catalog shard run, 2027-01-02

Command: `/tmp/fm1-cat check --all --shard i/16 --json` for i = 0..15
(8,000 ms guest at compat-240; release build of `133352e`; 16 parallel
processes on 18 cores; wall time ~1 h 45 min). Raw per-shard JSONs were
merged into [catalog-run-2027-01-02.json](catalog-run-2027-01-02.json).

## Result

| Gate | Count |
| --- | ---: |
| Catalog entries attempted | 527 |
| Checked (package in cache) | 525 |
| Missing from cache | 2 (`pitoresq`, `vcsfm1`) |
| **Booted to guest limit without fault/gap/unknown instruction** | **525 / 525 checked** |
| **Screen complete, non-black, display on/lit** | **525 / 525 checked** |
| Audio hash match, non-silent (pinned packages) | 70 |
| Audio hash match, silent (fails gate) | 42 |
| Audio hash mismatch, non-silent (pinned) | 297 |
| Audio hash mismatch, silent (pinned) | 8 |
| Audio unchecked, non-silent (updated packages) | 95 |
| Audio unchecked, silent (updated packages) | 13 |
| Any audio dropout | 1 package (`fmlarynx`, 21) |
| **Pass (all checks)** | **165** |
| **Fail** | **360** |
| **Missing** | **2** |

Package provenance: 417 pinned-hash entries (`match`), 108 Hub-updated
(`updated`, audio hash unchecked), 2 missing. All 525 checked ran to
`limit_guest`; `gaps = 0`, unknown instructions = 0, resets = 0 reported.
The 360 failures are all audio-gate failures (hash mismatch, silent audio
when the catalog hash matched, or updated-package unchecked/silent); no
screen or CPU failures.

## Interpretation

- Every available FM-1 package in the catalog boots in the emulator on the
  step-6 Machine and draws a complete 240x240 frame. The remaining
  catalog gate difference is audio timing/hash fidelity, not boot or video.
- Most audio mismatches are the known fm1-emu timing/model differences
  documented in the audio investigation: pair instruction cycle cost
  (currently 1 cycle vs fm1-emu 2), compat boot state/boot parameters,
  missing TIMER4 polling-loop skip (`skip_idle`), and later PLAY/input
  divergence; see `check.blood` comments and the plan-review notes.
- 42 pinned packages have a currently silent audio path (match against a
  silent catalog hash, but the semantic gate expects sound where the
  script asks for it) and 13 updated packages are silent for the same
  reason; these need firmware/audio-path investigation after the timing
  fixes.
- The two missing entries (`pitoresq`, `vcsfm1`) are stale/absent from the
  catalog URLs and Hub; report them as unchecked, not failures.

Re-run after compat timing fixes and compare against this baseline; the
goal is 525/525 checked with non-silent scripted audio matching for pinned
packages (417) and documented results for updated packages (108).
