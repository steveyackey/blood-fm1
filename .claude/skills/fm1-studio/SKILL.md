---
name: fm1-studio
description: Build and verify FM-1 / MPC Sample lofi sound packs and firmware grain loops with the host studio CLI (blood-sound + pure Blood DSP). Use when asked to create, edit, render, loop-check, list, or prepare samples/loops/grain tables, or to work on studio/ recipes, schedules, CLI, manifests or docs.
---

# FM-1 sound studio (`studio`)

`studio` is a deterministic, non-interactive host CLI (Blood workspace member)
that renders original recipes with an external blood-sound checkout, converts
them in pure Blood, and writes MPC-ready WAVs or 8192-sample firmware grain
tables. It never plays audio on the host, never needs a TTY, and supports
`--json`, `--dry-run`, `--seed N` and explicit paths.

Detailed reference: `docs/studio.md` and `studio/README.md`.

## Build and discover

```sh
nix develop -c blood build studio.main -o /tmp/fm1-studio
/tmp/fm1-studio info --json
/tmp/fm1-studio list --json
```

- blood-sound discovery order: `--blood-sound DIR`, `BLOOD_SOUND` (authoritative
  when set), `~/.cache/blood-fm1/refs/blood-sound`, `build/blood-sound`,
  `../blood-sound`, `.blood-sound`, `./blood-sound`. Override for a fresh
  checkout with `BLOOD_SOUND=/path` or `--blood-sound /path`.
- Environment: `FM1_STUDIO_OUT`, `FM1_STUDIO_GRAIN_OUT`, `FM1_STUDIO_CACHE`.
- Exit codes: `0` ok, `1` render/verify/check failure, `2` bad usage. With
  `--json`, stdout is exactly one JSON object (including errors).

## Commands (always prefer `--json` in automation)

```sh
# Curated pack -> build/studio/lofi_pack/ (29 WAVs + manifest.json)
/tmp/fm1-studio render --json
/tmp/fm1-studio render --rate 48000 --bits 16 --seed 42 --out build/studio/pack48 --json
/tmp/fm1-studio render --dry-run --only 23 --json
/tmp/fm1-studio render --only "felt" --out build/studio/scratch --json
/tmp/fm1-studio render --json --force     # bypass raw cache

# WAV / loop checks
/tmp/fm1-studio verify --json FILE...
/tmp/fm1-studio verify --loop --json FILE...
/tmp/fm1-studio loopcheck --json build/studio/lofi_pack/*loop*.wav build/studio/lofi_pack/*bed*.wav

# Firmware grain loops -> build/studio/firmware_loops/
/tmp/fm1-studio grain --json
/tmp/fm1-studio grain --check --json      # byte-compare deterministic outputs
/tmp/fm1-studio grain --only vox --out build/studio/grain_test --json

# Tests / lint (from repo root)
nix develop -c blood test studio
nix develop -c blood lint studio          # must be 0 findings
nix develop -c blood check
```

Never use `--only` with the default `--out` for experiments: it writes a
subset manifest into `build/studio/lofi_pack/manifest.json`. Use
`--out build/studio/scratch` for experiments.

## What is generated

- `render`: raw renders cached in `build/blood-sound/<name>_<rate>_<seed>_<recipe-hash>.wav`
  (+ `.json` CueSheets); finals in `--out` (default
  `build/studio/lofi_pack/`): numbered stereo WAVs `01_...` through `29_...`,
  `manifest.json` (schema `fm1-studio-manifest-v1`, deterministic for fixed
  inputs, full SHA-256, peak/RMS, loop seam, BPM/bars/root, seeds, recipes).
- `grain`: `build/studio/firmware_loops/`: `grain_lofi_{vox,strings,glass,air}.f32`
  (raw little-endian f32), f32 `.wav`, `grain_manifest.json`, and
  `studio_grain_data.blood` (`namespace sound`, `STUDIO_GRAIN_*` constants,
  `STUDIO_GRAIN_SAMPLES: [f32; 32768]`). Format: 8192 mono f32 @ 22,050 Hz,
  root 49 cycles = 131.89087 Hz (MIDI 48.142094), 8-bit-level quantized
  (1/127 steps, peak 118/127). Do not edit `sound/` as part of studio work;
  baking into `sound/grain_data.blood` / `lofi` is a follow-up documented in
  `docs/studio.md`.

## Creating or editing a sound

1. Read `studio/recipes.blood` (metadata: number, filename, kind, category,
   renderer, cue_key/sfx_id, bpm/bars/root, duration, seed_offset, peak_db,
   xfade_s, target_lufs, master_fx/mix, description, recipe text) and
   `studio/schedules.blood` (CueSheet JSON builders; SFX uses `recipes.blood`
   sfx fields).
2. For a new **one-shot**: add a `Recipe` with `kind: KIND_ONESHOT`,
   `renderer: RENDER_CUE` (CueSheet notes/drums) or `RENDER_SFX`, `duration_s`
   for cue timing, `root_note`, `seed_offset`, and a schedule key/branch in
   `schedules.blood` (or an existing blood-sound SFX id). Use valid
   blood-sound instruments, kits (e.g. `lofi_dusty`, `boom_bap`, `trip_hop`,
   `jazz_brush`) and FX rack presets (`smoky_keys_bus`, `cassette_nostalgia`,
   `warm_tape_master`, `cathedral_shimmer`...). `peak_db: -1.0` peak-normalizes
   one-shots (drums/foley/impact); `-99.0` keeps blood-sound's `-16 LUFS`
   master.
3. For a **loop**: `kind: KIND_LOOP`, `bpm` (prefer 75/80/90/100 so 4 bars land
   on exact frames at 44.1 and 48 kHz), `bars: 4`, `xfade_s` (0.35–0.5),
   `target_lufs` (-16 musical/-15 drums), schedule function takes
   `(mut parts, base_beat)` and is called for three passes so seam crossfade
   and alignment work. SFX loops set `sfx_loop: true`, `sfx_dur_s`, `xfade_s:
   0.0` (generated loop is already seamless; make duration match bars).
4. For a **grain source**: add/extend `grain_recipes()` and
   `build_grain_cue` in `schedules.blood`; pitched sources should target
   MIDI `48.142094` (49 cycles/8192 @ 22,050 Hz) plus octaves and start at a
   steady section (`start_s`); noise sources use an SFX loop with `--raw`.
5. Update `studio/tests.blood` expectations (counts, recipe integrity, exact
   loop frames) and run `blood test studio` + `blood lint studio` (must be 0
   findings). Build, render an experiment to a scratch directory, inspect
   `manifest.json` / `--json`, and run `loopcheck` on loops.

## Safety / constraints

- **Never play audio** (`afplay`, speakers, DAW, `blood-piano`). Studio is
  offline-only; listen yourself from the printed paths only if you are the
  human. Do not open an audio device in tests/scripts.
- Do not run git write commands from a subagent, and do not edit `sound/`,
  `lofi/`, `fw/`, `emulator/`, `cpu/`, `chip/`, `board/`, `package/`,
  `firmware/`, `lofi_render/`, `sound_render/`, `window/`, `gen/`,
  `docs/emulator/`, `docs/firmware/` for studio tasks. Generated audio and
  cache live under gitignored `build/`; tests use in-memory buffers only.
- Keep tests pure (`test_caps: []`): no filesystem/process/env in tests; use
  explicit temp/scratch paths (`build/studio/...`) for manual runs, never
  overwrite committed files outside `studio/`, `docs/studio.md`,
  `workspace.blood`/`flake.nix` member/package entries, notices/skill.
- **Licensing**: blood-sound is MIT (Copyright (c) 2026 Anomaly); studio only
  invokes its CLI (no code copied). Generated audio is synthesized from
  blood-sound's fitted parametric tables/SFX; see `THIRD_PARTY_NOTICES.md`,
  blood-sound's `THIRD-PARTY-NOTICES.md`, and `docs/studio.md`. Do not use
  non-open sample sources or GPL code.
- Deterministic output: never omit seeds; per-recipe effective seed is
  `base_seed + seed_offset`; raw cache keys hash the generated CueSheet/SFX
  signature. `studio grain --check` and byte-identical cached manifests are
  the determinism checks.

## Verify evidence

Report concrete tool output: `info` blood-sound version/root, `render` item
counts/bytes/elapsed/seam status, `verify`/`loopcheck` failures (must be 0),
`grain` seam/root/SHA values + `--check`, `blood test studio`, `blood lint
studio`, `blood check` and `nix build path:.#studio` when relevant.
