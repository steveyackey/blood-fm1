# Plan review, 2027-01-01

A review of [README.md](README.md), [agent-api.md](agent-api.md) and [hardware.md](hardware.md)
against the pinned reference sources and the current `blood-nix` / Blood 0.0.30 toolchain.
Written before any emulator code exists. The build order and decisions mostly hold; the items
below are the changes needed to keep the checks honest and to avoid rework.

## Blockers for Steve

1. **Repository licence.** Step 1 ports fm1-emu (MIT) knowledge and the catalogue, and step 2
   ports behaviour from pi32v2-isa models (MIT-0) and the MIT-licensed fm1-emu CPU. The repo
   still has no licence, and the plan itself says Steve must choose one before outside code is
   ported in. Recommended: MIT with `THIRD_PARTY_NOTICES.md` listing fm1-emu, pi32v2-isa and
   the FM-1 wiki (CC BY-SA 4.0, facts restated, no pasted text). Do not copy anything from
   Felucca/fm1-base (MPL-2.0) or Felucca itself (GPL-3.0).
2. **What `firmware/` is.** The goal says "everything built from `firmware/` runs too", and
   `firmware/` is a Blood workspace member. Blood 0.0.30 targets the host and wasm32, not
   pi32v2, and the only pi32v2 toolchain is the LLVM 23.1.8 fork. Blood cannot produce FM-1
   firmware today. Decide whether `firmware/` holds C/asm test firmwares built by the open
   pi32v2 LLVM fork (then it is not a Blood package, and `workspace.blood` should say so), or
   whether this is a separate future Blood backend (out of scope for this plan).
3. **LLVM 22 lives in blood-nix, not here.** The plan is right that the change belongs in
   `blood-nix` (its `lib` and packages need to take `llvmPackages`). The pinned rev in
   `flake.lock` (`2fda98a`) already has workspace support, but no `llvmPackages` parameter.
   Decide whether a branch/commit is pushed to `steveyackey/blood-nix` and the lock updated
   normally, or whether this repo temporarily uses `--override-input blood-nix path:../blood-nix`.
   The plan's LLVM 22 test was x86-64 Linux only; this Mac is arm64 and must be the check.
4. **A/B test budget and runner.** Step 2b needs 60 real agent sessions with a chosen model and
   agent (opencode). The plan does not say who provides the API budget, which model, or where
   the harness lives. Rule 2 (20% fewer tokens per solved task) is undefined when both arms
   solve zero tasks, and the rule for a tie after rule 2 needs a zero-task clause. Build the
   harness and tasks in step 2b; the actual run needs Steve's go-ahead on cost.

## State, determinism and the debug split

- **`Machine` must be logical state only.** "Copying it is a snapshot, and hashing it is the
  state hash" is unsafe while the predecoded instruction cache is inside it: a warm cache and a
  cold cache would hash differently even when the architectural state is identical, and the
  "1000 steps in one command or ten" check would fail. Keep the predecode cache outside
  `Machine` (derived, rebuilt lazily, dropped on writes to cached ranges), or exclude it from
  both hashing and serialization. Define the snapshot/hash encoding explicitly: little-endian,
  no padding, fixed field order, versioned. JSON encoding of maps/unordered collections is not
  safe for cross-platform hashes.
- **Rewind ring cost.** 512 KiB RAM x 200 snapshots is 100 MB, but a whole `Machine` also has
  1 MiB flash and device state (~1.6 MB), so naive copies are ~320 MB. Flash needs copy-on-write
  (or per-snapshot diffs) as the plan hints. `debug` can own snapshot *values* while file I/O
  stays in `emulator`.
- **`caps: []` on `debug` conflicts with sessions as files.** The doc puts sessions (which read
  and atomically write `.fm1/<name>/*`) in `debug`, and gives `debug` `caps: []`. Split it:
  `debug` is pure in-memory run/step/breakpoint/trace/snapshot logic; `emulator` owns all Fs,
  Clock, Process and Stdio access and the session lock/atomic writes. Keep `caps: []` on
  `isa`, `cpu`, `chip`, `board`, `package` and the pure `debug` core.
- **Wall-time limits are not deterministic.** A run stopped by `limit_wall` stops at a
  different cycle on different machines. That is acceptable for interactive safety, but the
  determinism claim and the "same hash on Mac and Linux" check must only compare runs with the
  same guest-time stop cause. Say so in every result and in the API rules.
- **Float determinism.** "Do not trust the host for NaN, rounding or min/max" should be a
  requirement, not a note: implement pi32v2 FPU semantics with bit-exact integer/softfloat
  operations (canonical NaN `0x7F800001`, clamps, directed roundings). Host `f32` differs
  between arm64 and x86-64 for NaN payloads and edge rounding. `copex` stays tolerance-based.
- **`who_wrote` needs an honest horizon.** With a 2 s ring and thinning, the last writer may
  predate retained history. Return "not found within N cycles of retained history" with the
  horizon, rather than implying no write ever happened. Define tie-break for same-cycle writes
  (instruction order within core; core 0 slice order across cores).
- **Locking primitive (checked on Blood 0.0.30).** `std.sys.Fs` has `with_lock`, `lock_path`,
  `lock_path_within`, `try_lock_path`, `write_atomic` and `write_durable`; use these in
  `emulator` for the session lock and atomic state writes rather than rolling a lock directory.
  Still test the 41-concurrent-commands claim on both OSes, including stale locks and crash
  between lock and write.
- **HTTP for `fm1 fetch`.** The `http` package needs TLS with an AWS-LC FFI provider
  (`crypto.awslc`/`tls.awslc`, heavy in Nix), or pure-Blood `tls.Unaudited` (slow/unaudited but
  the package hash verifies integrity). Invoking `curl` via `std.sys.Process` is the pragmatic
  option for a dev command; whichever is chosen, keep `fm1 fetch` out of hermetic builds/tests
  and verify package SHA-256 after download, with retries and a resumable cache.

## Catalogue and tests

- **"Makes the sound its script asks for" and "draws its screen" have no oracle.** The only
  stored catalogue data is `tests/catalog.json` (package hash, byte count, first 16 hex of
  SHA-256 of audio). fm1-emu's `firmware_shots.py` produces screenshots but not golden hashes.
  Define the gate: for audio use the catalog hash or a recorded, explained difference (as the
  plan says), plus semantic checks (non-silent, expected pitch/peak, zero dropouts); for the
  screen require a non-blank frame whose hash matches a stored golden generated from
  fm1-emu/the reference, or explicitly accept "frame produced, no SPI protocol error, one
  reference screenshot reviewed". Without this, "527/527 draw their screen" is unmeasurable.
- **`nix flake check` is offline and cannot fetch the catalogue.** Keep hermetic unit tests
  (synthetic tiny fixtures, table examples, replay vectors that fit in the repo) in the Nix
  check; put the 527-package catalogue in a separate `fm1 check --all` integration run with a
  local cache and shard support. Do not commit firmware packages. `tests/catalog.json` and the
  package URL manifest can be committed as data (MIT, with notice).
- **"Ten packages" are unspecified.** Name the ten for the step 0 check, and include at least
  one package whose host may rate-limit (retry/backoff, resumable cache).
- **Reference agreement needs a pinned procedure.** fm1-emu is read, not built. Add a step 0/2
  task to record how to build and run the pinned fm1-emu commit (Rust toolchain), or decide
  not to run it and rely on pi32v2-isa recordings. If both emulators are run, define the
  checkpoint format and bisect tool (`FM1_BENCH_TRACE` comparison) as a single command early,
  as the plan suggests.
- **Two-core audio hash conflict is a gate risk.** fm1-emu's own `docs/stock-firmware.md` says
  two-core audio can differ between JIT and interpreter while `catalog_check.py` requires them
  to match. Settle this before step 6 makes V15's hash binding; until then treat two-core hashes
  as informational.
- **Catalogue package fallback, already stale on 2027-01-01.** fm1-emu's fetcher falls back to
  newer builds when the original URL disappears, and hashes then stop matching. Checked today:
  `felucca-1.8.5.fwsc` (the catalogued hash) is HTTP 404 and the Hub now serves 1.8.6
  (`65e71cbb…`, catalogued `c4d82ec1…`); `67-0.2-beta.fwsc` is 404 and the Hub serves
  0.3-beta (`73c8660b…`, catalogued `e2279905…`); `386dx-2.0.fwsc` still matches. So the step 0
  check must name ten packages that still match today, and the catalogue gate must report
  missing/rebuilt packages as unchecked (fm1-emu's `--max-unchecked` pattern) rather than fail
  or silently accept the new build. Step 3's Felucca check should use a fetched current
  package with semantic screen/audio checks, not the 1.8.5 audio hash. Long-term reproducibility
  needs an archive/mirror of the hashed packages. A full `fm1 fetch --all` on 2027-01-01 now
  resolves **525 of 527** packages: **416** match the catalogued pinned hash, **108** are stale
  pinned URLs replaced by the Hub's current build (`updated`, actual hash recorded, catalogue
  audio hash unchecked), **1** is the embedded installer (`april`, pinned hash matches), and
  **2** (`pitoresq`, `vcsfm1`) are unavailable (404, absent from the Hub). The catalogue gate's
  real denominator is therefore "hashed packages still available" plus a Hub-fallback/archive
  plan; report the counts separately, and expect audio hashes to be checked only for the 416.

## Build-order and step notes

- **Step 0**: Renaming the Nix output to `fm1` requires `programs = [ { name = "fm1"; entry =
  "emulator.main"; } ]` (the default output name is `pname`), plus `.gitignore` and README.
  Workspace members need `workspace.blood` updates and `caps: []` in each member manifest;
  `blood-nix` rev `2fda98a` supports workspace `package.lock`/fetch but the dev shell's store
  must be checked for workspace edits. `fm1 fetch` needs HTTP; decide between a Blood `http`
  client with `crypto.awslc`/`tls.awslc` FFI (heavy for Nix builds) or invoking `curl` via
  `Process` (simple, host-dependent). The plan should state which.
- **Step 1**: The decode table generator should commit generated Blood data (or a compact
  resource) and keep the Python/toml generator as a dev tool; the emulator must not depend on
  Python at runtime. Confirm whether generated Blood source of ~1,171 forms compiles in
  reasonable time/memory, or store the table as data and parse it once. Check the ISA table's
  examples are exact disassembly strings, not syntax sketches, before making that a gate.
- **Step 2 before 2b**: `fm1 run` JSON in step 2 already needs the `state_hash`, stop reason,
  cycle and result schema; and sessions at 2b need serialization. Define the minimal canonical
  state format/hash and result JSON contract in step 2, not as a 2b retrofit.
- **Step 2 replay count**: the six `hw/` runs contain about 16,260 raw records; fm1-emu's
  `hw_replay.py` skips block/setup/format-2-without-pattern records, leaving roughly the
  stated ~14k. Import the same inclusion rules so the count is reproducible; sort by form and
  record skips by reason.
- **Step 2b A/B**: six tasks x five repeats is underpowered for a 20-point task difference;
  the plan acknowledges this. Add a zero-solved tie rule, and consider paired repeats per task
  with a fixed random order seed committed alongside the scripts. Build the harness, tasks,
  answer key and run table before tuning descriptions; keep the loser on a branch until the
  step 3 repeat.
- **Step 3**: "Felucca plays a note from a key press" needs an automated criterion (non-zero
  peak, expected fundamental/pitch from `audio`, zero dropouts, frame hash/golden). Felucca is
  GPL — fetch for tests, never commit.
- **Step 4/7**: `fm1 check --all --shard i/n` needs deterministic shard assignment (sorted IDs
  hash/mod n) and a summary file; a schedule run should not depend on a single host.
- **Step 5**: `who_wrote` replays from snapshots; for faults described as "about 7 instructions
  late", record the faulting and real culprit instructions in state/trace so the explanation can
  show both. Source lines require a small ELF32 reader (binfmt is ELF64-only) and `-gdwarf-4`.
- **Step 6**: USB/stock V15 requires the random generator seeded deterministically; two cores
  share vectors; settle the hash conflict above before the 60 s check.
- **Step 8**: LLVM is not needed by the emulator, but the `device` profile costs come from the
  report; no change.

## Smaller documentation fixes

- `README.md` still says both packages are placeholders and lists the binary as `fm1-emulator`
  in one place; update after step 0.
- `debug` in the architecture diagram should say "pure (no Fs/Clock)".
- The `run` `until` list should include a guest cycle condition if tests need exact stops;
  `until: ms` is enough for the catalogue script, but exact checkpoint comparison benefits
  from `cycle`.
- `input` with a time earlier than the current session cycle should be defined (error, or
  rewind and replay); silence is ambiguous.
- Define the exact `state_hash` width/algorithm (the example is 16 hex chars = 64 bits; state
  a collision is not acceptable for correctness gates or use a longer hash).
- `screen` crop/scale options should cap output size and always return the file path; the
  32 KB result cap needs an explicit image exception.

## Orchestration

Built in subagents, one milestone at a time, with the check for each step reviewed before the
next starts. Parallelism only within a step and only on disjoint files/members:

1. Step 0: (a) workspace members, caps, flake rename; (b) LLVM 22 change in blood-nix and Mac
   verification; (c) `fm1 fetch` + catalogue manifest; then run the step 0 checks.
2. Step 1: (a) `.fwsc` reader/flash image; (b) decode table generator + disassembler; then
   checks on all table examples and catalogue unpack.
3. Step 2: CPU semantics (port from pi32v2-isa models) in slices, replay tests, `fm1 run` JSON
   and canonical state hash.
4. Step 2b onward as written, with the blockers above resolved first.
