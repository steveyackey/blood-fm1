# Custom firmware status

Status of the plan in [README.md](README.md). Everything below was verified in
the emulator and/or on the host; **nothing has been run on a real FM-1**.
Steps 4 and 6 need Steve present and must not be automated; see
[hardware-run.md](hardware-run.md).

| Step | Status | Evidence |
| --- | --- | --- |
| 0. more-blood 1/2 | Done | `docs/emulator/more-blood.md`; wasm32 IR build + Blood runtime |
| 1. `sound/` host render | Done | `sound/`, `sound_render/`, four-chord WAVs in `build/sound/` |
| 2. `fw/` hardware library + demos | Done | `fw/`, five demo entries, `fw/README.md` |
| 3. `lofi/` playable pad + parity + budget | Done | `docs/firmware/lofi.md`, `lofi/README.md`; device/host WAVs byte-identical; worst block within 35% at 320 MHz |
| 4. RAM app on real FM-1 | Build ready, hardware pending | `fm1 fw build ... --ram-app`, `lofi.main_ram` (315,916 B, store/flash excluded, 0 flash ops in emulator), `lofi/emulator_ram_check.sh`, `docs/firmware/hardware-run.md` |
| 5. `safe`, `store`, presets | Done (emulator) | `fw/store.blood`, `fw/flash.blood`, `fw/safe.blood`; power-cut at every flash write, safe/download modes; `lofi/emulator_step5_check.sh` |
| 6. Flash install + return to stock | Hardware pending | Rehearsal/install/back routes in `docs/firmware/hardware-run.md` |
| 7. MIDI, clock, hold, chord, drone, `bed` | Done (emulator) | `sound/bed.blood`, `lofi/core.blood`, `lofi/emulator_step7_check.sh`, `step7_parity_check.sh` |
| 8. `keys` + `grain`, presets | Done (emulator) | `sound/keys.blood`, `sound/grain.blood`, 24 built-in presets, `lofi/emulator_step8_check.sh`; keys 30.87%, grain 33.93% worst block |
| 9. USB MIDI + USB audio | Done (emulator) | `fw/usb.blood`, composite UAC1 24-bit stereo 44.1k + USB-MIDI, 10 s capture 0 underruns, `lofi/emulator_step9_check.sh` |
| 10. Standalone sequencer/drums | Not started | Plan says it gets its own plan after step 7 is used on hardware |

## Cross-emulator verification

`lofi/cross_emu_check.sh` (see [cross-emu.md](cross-emu.md)) runs lofi and five
demo firmware packages on both our Blood emulator (`fm1`, `compat-240`) and the
Rust reference `fm1-live`. Lofi line-out PCM is byte-identical over the full
8 s run (352,640 frames), LCD frame hashes match, diagnostics match, and the
five demos match PCM/LCD. The reference still cannot record our 24-bit USB
audio (it captures 16-bit only); USB-MIDI matches. Full 8 s catalog-style runs
on both passed after lofi's watchdog feed gained a fallback when the reference
leaves the cycle counter (`0x1EEE218`) at 0.

## Budgets (emulator, `compat-240`)

- Worst audio block: pad ~34%, keys 30.87%, grain 33.93%, grain + USB 34.65% of
  a 128-frame block at 320 MHz (limit 35%; `sound/README.md`, `lofi/README.md`).
- RAM estimate ~219 KB (limit 400 KB); `lofi` `.bin` 220,340 B / `.fwsc`
  238,612 B (limit 400 KB); RAM app 315,916 B (limit `0x4FD80`).
- No double/soft-float or allocator helper symbols in linked firmware
  (`sound/check_fw_symbols.sh`, `pi32v2-nm`); generic `sound.Engine` is now
  pure `f32` and firmware-safe.
- Host/device parity hashes are recorded in `docs/firmware/lofi.md` and
  `lofi/README.md`; the original 105-block parity hash is
  `79fff44f24bb39d7c128ff3435b6693f8967e363eb30f7d00dc2a96b8b41eb02`.

## Still open

- Real-hardware validation for everything in steps 4 and 6: M-Flasher backup,
  RAM app via m-bootloader (`run-ram`, 96/48 MHz startup path), flash write
  timing/both chips, P33 watchdog/retained RAM, boot key combos, TRS MIDI
  wiring and MPC Sample pad notes, real Mac USB enumeration and 10-minute
  recording, measured cycles on hardware.
- Standalone sequencer/drums (step 10) has no plan yet.
- Optional cleanup: move `lofi` from its local pure-f32 render path to the now
  firmware-safe `sound.Engine` (would change parity hashes).
