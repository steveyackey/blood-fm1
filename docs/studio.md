# FM-1 sound creation studio (`studio`)

`studio/` is the host-side sound creation studio for the FM-1 / MPC Sample
workflow. It is a Blood workspace member (`studio.main`) that drives
[blood-sound](https://github.com/anomalyco/blood-sound) offline to synthesize
original lofi samples and loops, then runs pure-Blood host DSP to convert them
into:

1. **MPC Sample packs** — stereo 24-bit (or 16-bit) 44.1/48 kHz WAVs plus a
   deterministic `manifest.json` (`build/studio/lofi_pack/`).
2. **Firmware grain loops** — four seamless 8192-sample, 22,050 Hz mono `f32`
   loops matching the existing `sound/grain_data.blood` format, plus a
   candidate Blood table and check manifest (`build/studio/firmware_loops/`).

All audio is synthesized from our own recipes using blood-sound's instruments,
drum kits, procedural SFX and FX racks. Nothing is sampled or copied from
commercial records or firmware dumps, and studio never plays audio on the host:
it only writes WAV/JSON/Blood files.

## Prerequisites

- Blood `0.0.30` (`nix develop`, or `blood` on `PATH`).
- A [blood-sound](https://github.com/anomalyco/blood-sound) checkout with a built
  CLI (`target/sounds-ctl`) or its `scripts/sounds` bootstrap:
  - shared cache used for this repo: `~/.cache/blood-fm1/refs/blood-sound`
    (v0.5.0 for the rendered pack below);
  - override with `BLOOD_SOUND=/path/to/blood-sound` or `--blood-sound DIR`.
  - Discovery order: `--blood-sound`, `BLOOD_SOUND` (authoritative when set),
    `~/.cache/blood-fm1/refs/blood-sound`, `build/blood-sound`,
    `../blood-sound`, `.blood-sound`, `./blood-sound`.
  - Studio invokes the CLI via `env BLOOD_SOUND_ROOT=... BLOOD_SOUND_SILENT=1
    <root>/target/sounds-ctl` when present, otherwise `bash <root>/scripts/sounds`.
    It never requires a TTY and never opens an audio device.
- Build/run studio:

```sh
nix develop
blood build studio.main -o /tmp/fm1-studio   # or: blood run studio.main -- ...
nix build path:.#studio                      # Nix package ./result/bin/fm1-studio
```

## Commands

Every command is non-interactive and deterministic for fixed flags. Add
`--json` for one machine-readable JSON object on stdout (errors included);
human output and errors go to stderr/stdout as appropriate. Exit codes:
`0` success, `1` render/verify/check failure, `2` bad usage.

| Command | What it does |
| --- | --- |
| `studio info [--blood-sound DIR] [--json]` | Show studio version, blood-sound discovery/version/root/source, curated pack counts, grain format and default output paths. Works even when blood-sound is missing (`found: false`). |
| `studio list [--json]` | List all curated `lofi_pack` recipes (number, filename, kind, category, BPM/bars/root, duration, exact loop frame counts at 44.1/48 kHz, description, recipe) and the four grain recipes. No blood-sound needed. |
| `studio render [lofi_pack] [--out DIR] [--blood-sound DIR] [--rate 44100\|48000] [--bits 16\|24] [--seed N] [--only PAT] [--cache DIR] [--force] [--dry-run] [--json]` | Render raw blood-sound audio into the cache (`build/blood-sound/`) and convert to final MPC WAVs + `manifest.json` (`build/studio/lofi_pack/`). `--only` filters by number, filename/title/category substring; use `--out DIR` with `--only` for experiments so the curated pack manifest is not replaced. `--seed` adds a base offset to each recipe's fixed seed; `--dry-run` renders nothing and lists the plan. |
| `studio verify FILE... [--loop] [--tol 0.01] [--json]` | Parse each WAV and report frames/duration/rate/bits/channels/peak/RMS/DC/seam delta/wrap clicks/clipped/non-finite/adjacent-step max/SHA-256. Fails on unreadable, clipped or non-finite WAVs; `--loop` also requires the wrap seam to pass. |
| `studio loopcheck FILE... [--tol 0.01] [--json]` | Alias for `verify --loop`: seam and wrap clicks are checked and must pass (`seam_delta <= 0.01`, `wrap_clicks == 0`). |
| `studio grain [--out DIR] [--blood-sound DIR] [--seed N] [--only NAME] [--cache DIR] [--force] [--dry-run] [--check] [--json]` | Render 4 curated grain sources, resample/downmix/loop to 8192 mono f32 at 22,050 Hz, write `.f32`, f32 `.wav`, `grain_manifest.json` and candidate `studio_grain_data.blood`. `--check` regenerates in memory/cache and compares output bytes without modifying them (exit 1 and `drift` on difference). |
| `studio help [command]`, `studio version` | Usage/version. |

Environment variables (paths):

- `BLOOD_SOUND` — blood-sound checkout root (overrides cache discovery).
- `FM1_STUDIO_OUT` — default pack output directory (default `build/studio/lofi_pack`).
- `FM1_STUDIO_GRAIN_OUT` — default grain output directory (default `build/studio/firmware_loops`).
- `FM1_STUDIO_CACHE` — raw render cache directory (default `build/blood-sound`).
- Flag `--out`/`--cache`/`--blood-sound` overrides the corresponding environment variable.
  `--seed` defaults to `20270102`; each recipe's effective seed is
  `base_seed + recipe.seed_offset`.

### Machine-readable fields (`--json`)

- `info`: `ok`, `command`, `studio_version`, `blood_sound {found, version,
  root, source, has_ctl, ctl, scripts}`, `pack {id, items, one_shots, loops}`,
  `grain {items, samples, sample_rate, channels, encoding, root_cycles, root_hz,
  crossfade_frames}`, `paths`, `format`.
- `list`: `items[] {number, name, file, title, kind, category, renderer,
  seed_offset, bpm, bars, root_note, duration_s, frames_44100, frames_48000,
  description, source_recipe}`, `grain[]`.
- `render`: `ok`, `dry_run`, `pack`, `out_dir`, `manifest`, `sample_rate`,
  `bits`, `base_seed`, `blood_sound`, `items[]` with `number`, `file`, `name`,
  `title`, `kind` (`one_shot`|`loop`), `category`, `description`,
  `source_recipe`, `renderer` (`cue`|`sfx`), `seed`, `bpm`, `bars`,
  `beats_per_bar`, `root_note`, `duration_s`, `frames`, `sample_rate`, `bits`,
  `channels`, `peak_dbfs`, `rms_dbfs`, `sha256`, `loop`,
  `loop_seam {seam_delta, seam_ok, wrap_clicks}` (loops only),
  `clipped_samples`, `non_finite_samples`, `bytes`; `totals {items, bytes,
  rendered, cached, elapsed_ms, all_loop_seams_ok}`.
- `verify`/`loopcheck`: `ok`, `command`, `tol`, `failed`, `files[] {file, ok,
  error?, frames, duration_s, sample_rate, bits, channels, peak_dbfs,
  rms_dbfs, dc_offset, seam_delta, seam_ok, wrap_clicks, clipped_samples,
  non_finite_samples, adjacent_step_max, sha256}`.
- `grain`: `ok`, `dry_run`, `check`, `out_dir`, `manifest`, `blood_source`,
  `base_seed`, `items[] {name, variant, frames, sample_rate, peak_dbfs,
  rms_dbfs, seam_delta, seam_ok, root_hz, sha256_f32}`, `drift`, `elapsed_ms`.

`manifest.json` (pack) is deterministic for fixed inputs: it records schema
`fm1-studio-manifest-v1`, blood-sound version/source/root, render
rate/bits/base seed, QA policy, all items and totals; it intentionally omits
timing/cache statistics so repeated cached renders produce byte-identical
manifests (verified by `cmp`).

### Render cache and pipeline

Raw blood-sound outputs are cached as
`build/blood-sound/<name>_<rate>_<seed>_<recipe-hash>.wav` plus the exact
CueSheet JSON `<...>.json` for cue recipes. The suffix is a SHA-256 prefix of
the generated CueSheet/sfx signature, so editing a recipe automatically misses
the cache; `--force` forces raw re-rendering. Cached final WAVs are still
reprocessed in Blood each run unless all raw renders are cached.

For each item:

1. **Cue recipes** build an original JSON `CueSheet` (`studio/schedules.blood`)
   and call `sounds render-cues ... --sr RATE --json`; blood-sound synthesizes
   the instruments/kits/FX and masters to `-16 LUFS` (target, true-peak ceiling
   `-1.5 dBTP`) using its own loudness/true-peak stage. Musical loops render
   **three full passes** so the host can crossfade and align the loop seam.
2. **SFX recipes** call `sounds sfx <id> <raw.wav> --rate RATE --seed SEED
   --json` (plus `--dur D --loop` for beds). Blood-sound normalizes one-shots
   and levels loop beds to `-18 LUFS` (capped at `-2 dBTP`).
3. **Blood host DSP** (`studio/wav.blood`, `studio/dsp.blood`):
   - parse 24-bit PCM WAV and optionally resample if the raw rate differs;
   - loops: exact `loop_frames = round(rate * bars * 4 * 60 / bpm)`; for cue
     loops, a raised-cosine crossfade of the continuation (default 0.35–0.5 s,
     per recipe) is applied, with a tiny `<= 64` frame (<= 1.45 ms) start
     alignment search that minimizes the wrap step while keeping the beat-0
     attack inside the loop; for SFX loops the already-seamless generated loop
     is cut to the exact length;
   - one-shots: trim below `-65 dBFS` with 20 ms pad and 15 ms raised-cosine
     tail fade; peak-normalize drum/foley/impact/SFX one-shots to `-1.0 dBFS`;
   - encode final 16- or 24-bit PCM WAV;
   - re-parse the encoded file for QA so metrics/hash reflect the delivered
     quantized audio: peak/RMS dBFS, DC, seam delta, wrap clicks, adjacent step
     max, clipped count, non-finite count, SHA-256.
4. Append to `manifest.json` and exit non-zero if any loop seam fails (or any
   clipped/non-finite samples).

`studio` never calls `afplay`/audio output. blood-sound is invoked with
`BLOOD_SOUND_SILENT=1` captured stdout/stderr.

## Curated `lofi_pack` (29 pieces)

The pack is designed as a coherent dusty/lofi/ambient kit for MPC Sample pads:
19 one-shots (keys, bells, mallets, plucks, strings, choir, horns, drums,
foley, impact, transition), 3 seamless ambience beds, and 7 four-bar musical
loops. Recipes are in `studio/recipes.blood` + `studio/schedules.blood`; every
file is 24-bit stereo 44.1 kHz at default (use `--rate 48000` / `--bits 16`
for other formats).

Musical loops (all 4 bars, 4/4, exact frame counts):

| File | BPM | Bars | Duration | Frames @44.1k | Frames @48k | Root |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| `20_bed_rain_window.wav` | 80 | 4 | 12.000 s | 529,200 | 576,000 | noise |
| `21_bed_room_tone.wav` | 80 | 4 | 12.000 s | 529,200 | 576,000 | noise |
| `22_bed_wind_breeze.wav` | 80 | 4 | 12.000 s | 529,200 | 576,000 | noise |
| `23_loop_tape_strings_4bar_75bpm.wav` | 75 | 4 | 12.800 s | 564,480 | 614,400 | A2 |
| `24_loop_rhodes_boom_bap_4bar_90bpm.wav` | 90 | 4 | 10.667 s | 470,400 | 512,000 | D2 |
| `25_loop_cathedral_choir_4bar_80bpm.wav` | 80 | 4 | 12.000 s | 529,200 | 576,000 | A2 |
| `26_loop_glass_bells_4bar_80bpm.wav` | 80 | 4 | 12.000 s | 529,200 | 576,000 | C3 |
| `27_loop_horns_night_4bar_100bpm.wav` | 100 | 4 | 9.600 s | 423,360 | 460,800 | D3 |
| `28_loop_dusty_drums_4bar_90bpm.wav` | 90 | 4 | 10.667 s | 470,400 | 512,000 | drums |
| `29_loop_granular_cloud_4bar_75bpm.wav` | 75 | 4 | 12.800 s | 564,480 | 614,400 | A2 |

Full arrangement/recipe notes:

- **01 Felt Grand Velvet Chord** — `felt_grand`, Cmaj9 (C3 G3 B3 D4 E4), soft
  bright 0.42, 3.2 s sustain + 1.4 s fade.
- **02 Rhodes Night Chord** — `rhodes_mk1`, Dm9 (D3 A3 C4 E4 F4), master FX
  `cassette_nostalgia` (mix 0.55) for ferric saturation, wow/flutter and faint
  hiss.
- **03 Wurli Funk Stab** — `wurlitzer_200`, short G7#9 stack (G2 D3 B3 E4),
  0.55 s bark with fast release.
- **04 Celesta Glass Bells** — `celesta`, rolled C6–E6–G6–C7 arpeggio.
- **05 Music Box Lullaby** — `music_box`, C6–E6–G6–C7–G6 lullaby fragment.
- **06 Kalimba Pluck** — `kalimba`, G4–D5 pluck with tine/box noise.
- **07 Folk Harp Arpeggio** — `folk_harp`, A-add9 (A3 C4 E4 A4 B4 E5) roll.
- **08 Cello Swell** — `bowed_cello`, D3 + A3 bowed swell with rosin/vibrato.
- **09 Velvet Choir Hit** — `choir_velvet_ooh`, Cm chord, vowel place 0.35.
- **10 Muted Trumpet Phrase** — `muted_trumpet`, D4–F4–A4 melodic cell.
- **11 Brass Section Swell** — `brass_section`, C major swell.
- **12–16 Drum one-shots** — `lofi_dusty` kick, snare and closed hat;
  `boom_bap` clap; `trip_hop` rimshot; trimmed and peak-normalized to -1 dBFS.
- **17 Cassette Clunk** — SFX `cassette_clunk` mechanism foley.
- **18 Heavy Thud Impact** — SFX `heavy_thud` low body impact.
- **19 Tape Whoosh Hit** — SFX `tape_whoosh_hit` transition.
- **20–22 Bed loops** — SFX `rain_window`, `room_tone`, `wind_breeze`,
  `--dur 12 --loop`, 4 bars @ 80 BPM, seamless generated loops at -18 LUFS.
- **23 Tape Strings Dream** — `vintage_string_ensemble` +
  `warm_poly_pad` + `tape_strings`, Am9–Fmaj7–Cmaj7–Em7, master FX
  `cassette_nostalgia` 0.35, 0.4 s crossfade.
- **24 Rhodes Boom Bap** — `rhodes_mk1` stabs with `smoky_keys_bus` on a
  `upright_bass` walking root line and `lofi_dusty` drum groove, Dm9–Bbmaj7–Gm9–
  Am7, master FX `warm_tape_master` 0.7, 0.4 s crossfade.
- **25 Cathedral Choir** — `choir_cathedral` + `gran_frozen_choir`,
  Am9–Fmaj7–Cmaj7–G7sus4, master FX `cassette_nostalgia` 0.25, 0.5 s crossfade.
- **26 Glass Bell Constellation** — `wt_evolving_pad` + `celesta` eighth-note
  arpeggio with `cathedral_shimmer` 0.25, C–Am–F–G, 0.4 s crossfade.
- **27 Horns After Midnight** — `muted_trumpet` lead, `jazz_guitar` comping,
  `upright_bass` line and `jazz_brush` kit, D minor, 0.4 s crossfade.
- **28 Dusty Boom Bap Drums** — `lofi_dusty` kick/snare/hat/open-hat/rim loop
  with swung eighths, master FX `warm_tape_master` 0.7, 0.35 s crossfade.
- **29 Granular Cloud** — `gran_cloud_pad` + `dark_string_machine`,
  Am9–Fmaj7–Cmaj7–G9 drift, 0.5 s crossfade.

### Pack metrics (default 44.1 kHz, 24-bit, base seed 20270102)

Generated into `build/studio/lofi_pack/` (gitignored) with
`studio render`. One-shots use blood-sound's `-16 LUFS` master (peak-normalized
to `-1.0 dBFS` for drums/foley/impact/SFX); beds are `-18 LUFS`; cue loops are
`-16 LUFS` with true peak `<= -1.5 dBTP` (actual peaks below). Loop seam delta
is measured on the delivered 24-bit WAV; `seam_ok` is `seam_delta <= 0.01`
and no wrap click. `studio verify --loop` and blood-sound `loop-verify`
(with `--lufs -16 --lufs-tol 4 --dbtp -1.0`) pass for all loops.

| # | File | Kind | Category | Root | Duration s | Peak dBFS | RMS dBFS | Seam Δ | SHA-256 |
| ---: | --- | --- | --- | --- | ---: | ---: | ---: | ---: | --- |
| 01 | `01_felt_grand_velvet_chord.wav` | one_shot | keys | C3 | 3.132 | -1.54 | -18.38 | — | `28392ba04b1a531197f805377165c301f69759d1b0ba04ea2e1a5162c58d55fe` |
| 02 | `02_rhodes_night_chord.wav` | one_shot | keys | D3 | 2.786 | -4.05 | -18.32 | — | `4f1b268f2a23cc99486c65d4c4469b9fef090f5f661c0d36ca74fefbdbfbe6be` |
| 03 | `03_wurli_funk_stab.wav` | one_shot | keys | G2 | 0.557 | -2.33 | -16.47 | — | `8c5b9c10e2f7b67fe4f59d686edc1e6fc886ed607e1bc6c114a3a37037c5f548` |
| 04 | `04_celesta_glass_bells.wav` | one_shot | bells | C5 | 2.955 | -5.86 | -20.83 | — | `102b0d159c048774dbeac10d1f0ef7121fcccd36ae4dc20033d9236851bdb7c6` |
| 05 | `05_music_box_lullaby.wav` | one_shot | bells | C5 | 2.574 | -4.20 | -20.69 | — | `0080636244e7d2948f45ff5e0506831558ec11f9a1a76046cdfed0af3752bf64` |
| 06 | `06_kalimba_pluck.wav` | one_shot | mallets | G4 | 1.703 | -1.79 | -21.68 | — | `a23c3db212ed747c6055c56918ea8ec51f1343b7e6ccf748df0136d8a41ecdda` |
| 07 | `07_folk_harp_arp.wav` | one_shot | plucks | A3 | 3.642 | -2.96 | -19.91 | — | `57cfa1417e06c13ed72592d561e55a6c5a8adc3ffaf78187a88177c2f8a0441f` |
| 08 | `08_cello_swell.wav` | one_shot | strings | D3 | 3.385 | -8.74 | -18.58 | — | `7c6b6a9fbdbca7b3a1256655be5fc9875e931f66b7d61080bffedbe74ce60410` |
| 09 | `09_choir_velvet_ah.wav` | one_shot | choir | C3 | 3.780 | -6.13 | -19.39 | — | `b37e6489464747755aeee2bb8f0693995ba3bf557ebcc3c7d37830d49952eae7` |
| 10 | `10_muted_trumpet_phrase.wav` | one_shot | horns | D4 | 2.487 | -6.28 | -21.18 | — | `a190a4eb807a08a9e897002e9f470fc4d4bbc88ec6da931da9542de358b629e0` |
| 11 | `11_brass_section_swell.wav` | one_shot | horns | C3 | 2.771 | -4.87 | -19.39 | — | `70abd98bbd4781b6bb782c1ffffb46f74bbf661fb30e8c232e3ec4c473b9ad7f` |
| 12 | `12_drum_lofi_kick.wav` | one_shot | drums | - | 1.000 | -1.00 | -21.07 | — | `feb10a359745f1b14f331ddeeed9737351a077bf97218646869d8d7fe4be0350` |
| 13 | `13_drum_lofi_snare.wav` | one_shot | drums | - | 0.911 | -1.00 | -22.60 | — | `3a84293b3e1df5c404ae52f74b4883a362a07d17da70031159e0934a9d9d76f0` |
| 14 | `14_drum_lofi_hat.wav` | one_shot | drums | - | 0.500 | -1.00 | -24.88 | — | `a2ed19087f129d869f48ca94b66c33abe532f25b62f9282a1cc73437de20b0b5` |
| 15 | `15_drum_boom_clap.wav` | one_shot | drums | - | 0.775 | -1.00 | -26.15 | — | `76f65851e692a61e918e035bdb302fe65a3e246ff482b0484ee398b257ec9dce` |
| 16 | `16_drum_trip_rim.wav` | one_shot | drums | - | 0.800 | -1.00 | -22.81 | — | `4049728663112e1d41f48202882eee7a3939f7ae9976a33c128056ef41fe5209` |
| 17 | `17_foley_cassette_clunk.wav` | one_shot | foley | - | 1.003 | -1.00 | -31.23 | — | `12f2ab9f7ef1554c2af2cbc1797ec892d75427507e58db06adee668bb5286e2b` |
| 18 | `18_impact_heavy_thud.wav` | one_shot | impact | - | 0.497 | -1.00 | -20.20 | — | `e1fc550a29f6e335fc1ec4c89de4f3eb8e22721bfece8a6c161a79fa2c9af9f6` |
| 19 | `19_whoosh_tape_hit.wav` | one_shot | transition | - | 1.450 | -1.00 | -15.55 | — | `d7936cd61b04e67744c82e51292345c6643a5a32b7a5dd39b59369a2de7e22da` |
| 20 | `20_bed_rain_window.wav` | loop | bed | - | 12.000 | -2.05 | -21.20 | 0.00008 | `d366f2af928ff48b4c34c86bb70bfddfe24fd3c518b4d64a3911d8164b4a504e` |
| 21 | `21_bed_room_tone.wav` | loop | bed | - | 12.000 | -7.98 | -20.48 | 0.00016 | `ee21878fbdc8b68b9509cb148e7b2d905426f5c78602ed62a1cc3b352c2ad781` |
| 22 | `22_bed_wind_breeze.wav` | loop | bed | - | 12.000 | -6.40 | -20.87 | 0.00036 | `692161e8d0cbc45dfd221fb8e60c9f9ce2f791b93a631c8ca682b4bf297f244d` |
| 23 | `23_loop_tape_strings_4bar_75bpm.wav` | loop | strings | A2 | 12.800 | -4.88 | -18.52 | 0.00166 | `0ff8668c8e85c98ece3512a5370a0f8bf00874cd9792809729e8c83265fd6442` |
| 24 | `24_loop_rhodes_boom_bap_4bar_90bpm.wav` | loop | beat | D2 | 10.667 | -1.54 | -17.91 | 0.00001 | `1ac8a0a5b434da7c5491250e744a25da06a07b6851e42b38cacb437371b395a1` |
| 25 | `25_loop_cathedral_choir_4bar_80bpm.wav` | loop | choir | A2 | 12.000 | -5.14 | -18.71 | 0.00066 | `b9f712c99aef6018e060713bdd5d02c0a65d85d122e575d25ecc2025ff289edb` |
| 26 | `26_loop_glass_bells_4bar_80bpm.wav` | loop | bells | C3 | 12.000 | -5.53 | -18.42 | 0.00192 | `48ed0761a53192caa1f0c755d9e765a3e9ce825238b4bc4c4044c96d4707cafb` |
| 27 | `27_loop_horns_night_4bar_100bpm.wav` | loop | horns | D3 | 9.600 | -1.54 | -17.95 | 0.00071 | `272c9a31e35f9a18e9e1d8db5515fa887e90803a4839d95c323a13520be87c40` |
| 28 | `28_loop_dusty_drums_4bar_90bpm.wav` | loop | drums | - | 10.667 | -1.54 | -18.36 | 0.00006 | `6b5618b838272f09bd61315fda21ec62acfa301cdfc4bf3d7b20469e9567fe6e` |
| 29 | `29_loop_granular_cloud_4bar_75bpm.wav` | loop | ambient | A2 | 12.800 | -6.09 | -18.10 | 0.00034 | `01e450a4aae0562ffff9379f4361ca8d77e0eee3443f96cdda77845e8ab727bf` |

All 29 files verify clean (`studio verify --json`: 0 failed, 0 clipped,
0 non-finite). Manifest: `build/studio/lofi_pack/manifest.json`.
Reproduce:

```sh
nix develop -c blood build studio.main -o /tmp/fm1-studio
/tmp/fm1-studio render --json
/tmp/fm1-studio verify --json build/studio/lofi_pack/*.wav
/tmp/fm1-studio loopcheck --json build/studio/lofi_pack/*loop*.wav build/studio/lofi_pack/*bed*.wav
```

## MPC Sample workflow

1. Render the pack (`/tmp/fm1-studio render`). Files are numbered
   `01_...` through `29_...` so pad order is obvious; each WAV is stereo
   PCM 24-bit (or 16-bit with `--bits 16`) at 44.1 kHz (or 48 kHz with
   `--rate 48000`), with no clipping.
2. On the MPC Sample microSD card, copy WAVs into
   `MPC-Sample/Samples/<pack-name>/` (for example
   `MPC-Sample/Samples/lofi_pack/`). The MPC Sample imports 16/24-bit WAV at
   44.1, 48 or 96 kHz; studio emits 44.1/48 kHz.
3. Load each numbered WAV onto a pad. Set loop mode for `kind: "loop"` files
   and use the BPM/bars in `manifest.json` (and the filename suffix) for
   sequence-length looping. Beds (`20`–`22`) and musical loops (`23`–`29`) are
   exact bar lengths (frame counts in the table above; all chosen BPMs land on
   exact integer frames at 44.1 and 48 kHz).
4. One-shots are trimmed for pad triggering (short tail fade, no leading
   silence); drum/foley/impact samples are peak-normalized to -1 dBFS for
   consistent pad loudness. Melodic/one-shot keys/bells/strings use the
   blood-sound -16 LUFS master so they sit together in a bank.
5. Copy `manifest.json` with the pack for provenance (pad number, source
   recipe, seed, BPM/bars/root, metrics, hashes).

## Firmware grain loops

Command:

```sh
/tmp/fm1-studio grain --json
/tmp/fm1-studio grain --check --json     # deterministic check, no output writes
```

Outputs under `build/studio/firmware_loops/` (gitignored):

- `grain_lofi_vox.{f32,wav}` (variant 0), `grain_lofi_strings.{f32,wav}`
  (variant 1), `grain_lofi_glass.{f32,wav}` (variant 2),
  `grain_lofi_air.{f32,wav}` (variant 3);
- `grain_manifest.json` — format + per-loop metrics, root estimates/DFT
  amplitudes, seam check, SHA-256 of raw f32 and f32 WAV;
- `studio_grain_data.blood` — candidate Blood source with
  `STUDIO_GRAIN_SAMPLE_LEN = 8192`, `STUDIO_GRAIN_RATE = 22050`,
  `STUDIO_GRAIN_COUNT = 4`, `STUDIO_GRAIN_NAMES`,
  `STUDIO_GRAIN_ROOT_HZ` and `STUDIO_GRAIN_SAMPLES: [f32; 32768]`.

Format details (matches `sound/grain_data.blood` + `sound/grain.blood`):

- 8192 mono `f32` samples per loop at 22,050 Hz (0.3715 s); raw `.f32` is
  little-endian IEEE f32, `.wav` is float32 mono for audition/debugging.
- Loops are 8-bit-style quantized: scaled to peak `118/127` (~0.929134) and
  rounded to `1/127` steps, clamped to `[-0.93, 0.93]` (same character as the
  existing VOX/STRINGS/GLASS/AIR loops).
- Pitched variants are rendered from a sustained note at the grain engine's
  root: 49 cycles over 8192 samples = `131.89087 Hz` = MIDI `48.142094`
  (C3 +14 cents), plus octaves; the host takes a 2-pass + crossfade window
  (`1024`-frame raised-cosine crossfade, `<=64`-frame phase alignment) after
  downmixing/resampling the 44.1 kHz source to 22,050 Hz. The air variant uses
  `rain_window --loop --raw` noise (root not applicable).
- Exact generation command: `/tmp/fm1-studio grain` (default seed 20270102);
  check command: `/tmp/fm1-studio grain --check` (compares bytes of `.f32`,
  `.wav`, manifest and candidate table; exit 0 if identical).

| Variant | Loop | Source recipe | Root nominal Hz | Seam Δ | Seam ok | Peak dBFS | RMS dBFS | Root DFT amp | Octave DFT amp | SHA-256 f32 |
| ---: | --- | --- | ---: | ---: | --- | ---: | ---: | ---: | ---: | --- |
| 0 | `grain_lofi_vox` | cue:grain_vox | 131.89087 | 0.007874 | true | -0.64 | -9.28 | 0.0836 | 0.3269 | `e5226a764bd586761b804c1df32277db1478534a66bd14630e03c3de749602af` |
| 1 | `grain_lofi_strings` | cue:grain_strings | 131.89087 | 0.007874 | true | -0.64 | -11.38 | 0.1921 | 0.0775 | `de80284c97b1234aaec0c118d382795f36c885d7358b5e30cf1011ca20f48fe3` |
| 2 | `grain_lofi_glass` | cue:grain_glass | 131.89087 | 0.000000 | true | -0.64 | -8.42 | 0.1959 | 0.2996 | `afb114a2a111e563a18b55084fe0c267bc1f02f1242c780c26acaa1dc9ebf5b7` |
| 3 | `grain_lofi_air` | sfx:rain_window | 0.00000 | 0.000000 | true | -0.64 | -12.52 | 0.0000 | 0.0000 | `34cfd14b9fa95584944903c9884d6c15be17f723acd2d56144088f64a58411fe` |

### Baked integration path (follow-up; `sound/` is untouched here)

`studio` intentionally does not edit `sound/`. To make these firmware grain
variants:

1. Recommended: compare `studio_grain_data.blood` with `sound/grain_data.blood`,
   merge the 4 arrays (or replace the current 4 if you want the new pack only)
   under `sound.GRAIN_SAMPLES`, update `GRAIN_SAMPLE_COUNT`,
   `GRAIN_ROOT_HZ`/`GRAIN_ROOT_CYCLES` notes, and extend `GRAIN_VARIANT_COUNT` /
   `grain_variant_name` and preset variant mappings in `lofi/preset.blood`
   (currently 4 variants; `GrainVoice.start` masks `variant & 3u8`, so >4
   variants needs widening that mask and base indexing). Flash `.rodata` cost is
   `4 * 8192 * 4 = 131,072 B` per 4-loop pack (same as today), so adding 4 more
   variants doubles the grain table to 262,144 B — check the firmware image
   budget (`docs/firmware/README.md`: 400 KB app/package budget) and update
   `lofi/step8` / `sound/keys_grain_tests` expected counts.
2. Or create a separate `stage`/variant selection rather than replacing the
   existing table if both sets are needed.
3. For longer loops / the future firmware sample player, use the pack loops in
   `build/studio/lofi_pack/` as source material; a firmware sample manifest
   can be derived from `manifest.json` (BPM/bars/root/duration/frames are
   machine-readable). No firmware flash playback/upload path exists yet;
   `studio` is host-only.

## Tests and verification

- Pure tests (`studio/tests.blood`, `test_caps: []`): WAV parse/encode
  (PCM16/PCM24/f32), levels/fades/trim/normalize/soft limit, windowed-sinc
  resample pitch/length, seam crossfade + best-shift wrap, 8-bit quantization,
  recipe/schedule integrity (29 recipes, 4 grain recipes, deterministic cue
  JSON/cache keys, exact loop frame counts), grain cue sources, CLI arg
  parsing/errors, SHA-256/manifest formatting.
- `nix develop -c blood test studio` — 8 tests pass.
- `nix develop -c blood check` — workspace ok.
- `nix develop -c blood lint studio` — 0 findings.
- `blood build studio.main -o /tmp/fm1-studio`; `nix build path:.#studio` builds
  `result/bin/fm1-studio`.
- Full workspace `blood test` includes the studio tests; `flake.nix` adds only
  the `studio` package (`pkgCacheHash` and existing entries preserved; no new
  network deps).
- Cold full pack render at default settings takes about 14 s on this machine
  (blood-sound raw renders ~13.6 s user); cached warm run ~0.1 s; grain ~0.5 s.
  Manifest is byte-identical across cached re-renders.

## Licensing and attribution

- `studio` code, recipes and generated output tooling are original and covered
  by this repository's MIT license (`LICENSE`).
- [blood-sound](https://github.com/anomalyco/blood-sound) is MIT-licensed
  (Copyright (c) 2026 Anomaly). Studio invokes its external CLI; no blood-sound
  code is embedded or copied into `studio/`. blood-sound's license and
  `THIRD-PARTY-NOTICES.md` are included/attributed in this repo's
  `THIRD_PARTY_NOTICES.md`.
- Generated WAVs/tables come from blood-sound's synthesized instruments, drum
  kits, SFX and FX, whose parametric instrument tables were fitted from openly
  licensed recordings (CC0/CC-BY/unrestricted sources listed in blood-sound's
  `THIRD-PARTY-NOTICES.md`). If you redistribute the rendered pack or derived
  audio commercially/publicly, ship both this repo's notice file and
  blood-sound's `THIRD-PARTY-NOTICES.md` / `LICENSE` attribution. The recipes
  themselves contain no recorded audio.

## Limitations and future work

- Host-only studio CLI; no real-time DAW UI, no hardware audio input/recording,
  and no audio playback on the host (all offline, silent).
- `studio verify` reports peak/RMS/sample seam metrics, not full ITU-R BS.1770
  LUFS/true-peak; blood-sound's `qa`/`loop-verify` remain the full loudness QA
  tool and were used to check loops (results above). Cue loops/one-shots are
  mastered by blood-sound to `-16 LUFS` target; beds to `-18 LUFS`.
- Only 44.1/48 kHz and 16/24-bit are exposed for the MPC pack (MPC also reads
  96 kHz but studio does not emit it yet; add `96000` to `parse_cli` if needed).
- Firmware integration (baking new grain variants / longer sample flash
  playback and upload) is follow-up work in `sound/`/`lofi/`; this task leaves
  `sound/` unmodified.
- Loop start alignment is within <=64 frames (<1.5 ms) for the seam
  optimization; exact length/BPM is preserved.

## Agent workflow (`fm1-studio` skill)

See `.claude/skills/fm1-studio/SKILL.md` for the AI-agent workflow: discover
with `studio info --json`, list with `studio list --json`, edit
`studio/recipes.blood` / `studio/schedules.blood`, render experiments with
`--out build/studio/scratch --only PAT --json` (never overwrite the curated
pack manifest), verify with `studio verify` / `studio loopcheck`, render the
curated pack and grain tables, and check determinism with `studio grain
--check`. Commands are deterministic, non-interactive, support `--json` and
`--dry-run`, and do not depend on a TTY.
