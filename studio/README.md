# `studio`: host sound creation studio (blood-sound → MPC pack + FM-1 grain loops)

Blood host CLI (`caps: [.Env, .Fs, .Process, .Stdio]`, `test_caps: []`) that
synthesizes an original lofi/ambient sample pack with
[blood-sound](https://github.com/anomalyco/blood-sound) and converts it with
pure-Blood host DSP (WAV parse/write, windowed-sinc resample, trim/fade,
seamless loop crossfade, 8-bit grain quantization, QA, SHA-256).

See [`docs/studio.md`](../docs/studio.md) for full workflow, recipes, metrics,
licensing and firmware integration notes. Agent instructions live in
[`.claude/skills/fm1-studio/SKILL.md`](../.claude/skills/fm1-studio/SKILL.md).

## Layout

| File | Role |
| --- | --- |
| `package.blood` | `studio` workspace member, entry `studio.main`, caps Fs/Stdio/Env/Process, pure tests |
| `main.blood` | CLI (`info`, `list`, `render`, `verify`, `loopcheck`, `grain`, `help`, `version`), arg parsing, JSON output |
| `model.blood` | Recipe/GrainRecipe types, pack constants, path/format helpers, blood-sound discovery types |
| `recipes.blood` | 29 curated `lofi_pack` recipes + 4 firmware grain recipes |
| `schedules.blood` | Original CueSheet JSON builders using blood-sound instruments/kits/FX |
| `bloodsound.blood` | Process runner (no TTY), blood-sound discovery, file helpers, SHA-256 helpers |
| `render.blood` | Raw render cache, WAV processing, manifest, `render` outcome |
| `grain.blood` | 8192-sample 22,050 Hz mono f32 loop conversion, manifest + candidate `studio_grain_data.blood` |
| `wav.blood` | Pure WAV parse/encode (PCM16/24/32, f32, PCM16/24/f32 writers) |
| `dsp.blood` | Pure DSP: levels, fades, trim, resample, loop wrap/crossfade, quantization, soft limit, QA stats |
| `tests.blood` | 8 pure tests |

## Quick start

```sh
nix develop
blood build studio.main -o /tmp/fm1-studio

/tmp/fm1-studio info --json            # blood-sound discovery/version, pack/grain paths
/tmp/fm1-studio list --json            # 29 curated recipes + 4 grain recipes
/tmp/fm1-studio render --json          # -> build/studio/lofi_pack/ (29 WAVs + manifest.json)
/tmp/fm1-studio verify --json build/studio/lofi_pack/*.wav
/tmp/fm1-studio loopcheck --json build/studio/lofi_pack/*loop*.wav build/studio/lofi_pack/*bed*.wav
/tmp/fm1-studio grain --json           # -> build/studio/firmware_loops/ (4 loops + table + manifest)
/tmp/fm1-studio grain --check --json   # deterministic regeneration check
```

Options: `render [lofi_pack] [--out DIR] [--blood-sound DIR] [--rate 44100|48000]
[--bits 16|24] [--seed N] [--only PAT] [--cache DIR] [--force] [--dry-run]
[--json]`; `verify FILE... [--loop] [--tol 0.01] [--json]`; `grain [--out DIR]
[--blood-sound DIR] [--seed N] [--only NAME] [--cache DIR] [--force]
[--dry-run] [--check] [--json]`.

Environment: `BLOOD_SOUND`, `FM1_STUDIO_OUT`, `FM1_STUDIO_GRAIN_OUT`,
`FM1_STUDIO_CACHE`. Exit codes `0` ok, `1` failure, `2` usage. Commands are
non-interactive, deterministic for fixed seeds and emit one JSON object with
`--json`.

Blood-sound discovery: `--blood-sound`, `BLOOD_SOUND`, then
`~/.cache/blood-fm1/refs/blood-sound`, `build/blood-sound`, `../blood-sound`,
`.blood-sound`, `./blood-sound`. Raw renders are cached under
`build/blood-sound/` keyed by recipe hash; final outputs and cache are
gitignored under `build/`.

## Curated pack (`lofi_pack`, 29 pieces)

19 one-shots (felt grand chord, Rhodes chord, Wurli stab, celesta bells, music
box, kalimba, folk harp, cello swell, velvet choir, muted trumpet, brass
section, 5 lofi drums, cassette clunk, heavy thud, tape whoosh), 3 seamless
beds (`rain_window`, `room_tone`, `wind_breeze`, 4 bars @ 80 BPM = 12 s) and 7
four-bar musical loops (tape strings 75 BPM, Rhodes boom-bap 90 BPM, cathedral
choir 80 BPM, glass bells 80 BPM, horns night 100 BPM, dusty drums 90 BPM,
granular cloud 75 BPM). Default format: 24-bit stereo 44.1 kHz; `--rate 48000`
and `--bits 16` supported. See `docs/studio.md` for the full recipe list,
metrics, hashes and loop frames.

## Firmware grain loops

`studio grain` renders 4 curated sources (choir, strings, bowed glass, rain),
downmixes and resamples 44.1 kHz → 22,050 Hz with a windowed-sinc resampler,
builds a seamless 8192-sample loop (1024-frame raised-cosine crossfade +
≤64-frame seam alignment), quantizes to 8-bit levels normalized to
118/127 (~0.929134), and writes under `build/studio/firmware_loops/`:

- `grain_lofi_{vox,strings,glass,air}.f32` (raw f32le) and `.wav` (f32 mono)
- `grain_manifest.json` (hashes, seam, peak/RMS, root/DFT checks)
- `studio_grain_data.blood` (candidate `sound` table, `STUDIO_GRAIN_*`)

`sound/` is not modified; `docs/studio.md` documents how to bake the loops into
`sound/grain_data.blood` and extend grain variants.

## Tests / build

```sh
nix develop -c blood test studio
nix develop -c blood check
nix develop -c blood lint studio       # 0 findings
nix build path:.#studio                # ./result/bin/fm1-studio
```

## Licensing

Studio code/recipes are MIT (see `../LICENSE`). blood-sound is MIT (Copyright
(c) 2026 Anomaly) and is invoked as an external CLI; generated audio comes
from blood-sound's synthesized instruments/kits/SFX/FX and its fitted
parametric tables (see blood-sound's `THIRD-PARTY-NOTICES.md`). Attribution is
in `../THIRD_PARTY_NOTICES.md` and `../docs/studio.md`.
