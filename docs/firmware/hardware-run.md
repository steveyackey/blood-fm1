# Hardware run guide: RAM app (step 4) and flash install rehearsal (step 6)

**For Steve only. Do not automate any of this.** Steps 4 and 6 require Steve
present at the unit; an agent must not flash, start, reset, or drive a real
FM-1, and must not run `m-flasher` against a unit. Everything below is a
manual checklist. The emulator part in section 2 is the only repeatable check
for agents; sections 3-6 are for a hardware session.

The plan is [docs/firmware/README.md](README.md); hardware facts are in
[../emulator/hardware.md](../emulator/hardware.md). This guide is the
prep for build order steps 4 and 6; it does not claim anything has run on a
real unit yet.

## Safety and preconditions

- **Back up first, always.** The full 1 MiB flash image holds the unit's own
  calibration and chip key. Keep two labeled copies outside the repo and never
  commit a backup, a stock firmware package, or the unit's key material.
- **Never write `0xFF000`** or the unit's factory/calibration areas. Let
  M-Flasher preserve factory data; do not use raw flash commands or scripts to
  bypass it.
- **Check the flash chip before writing anything.** M-Flasher `info` shows
  `0x856014 (old)` or `0xB36014 (new, UC25HQ80)`.
  **If the unit has the UC25HQ80 (`0xB36014`), do not install m-bootloader and
  do not write flash. Stay on RAM apps (`run-ram`) until m-bootloader is
  confirmed on that chip.** On the old `0x856014` part, proceed with m-bootloader
  only after the backups in section 1.
- **Never touch the unit while a flash write or erase is in progress.** If a
  write is interrupted, do not power-cycle: retry, or restore the original
  recovery backup M-Flasher saved before the write.
- **Stock V15 identity:** official V15 package SHA-256
  `db1642b2b6fa5c2cccb11ffd13878068bb28601678d3644049f99dc40e7edb8a`.
  Verify the package before using it:
  `shasum -a 256 official-V15.fwsc`.
- The build's RAM app is a step-4 image only. It never calls `fw.store` or
  `fw.flash`; M-Flasher `run-ram` writes no flash. Do not confuse it with the
  flash `fw.fwsc` used in step 6.
- If anything looks wrong on screen or sound (wrong pitch, flicker, no audio,
  no keys), switch off and on: step 4 leaves flash untouched and stock returns.

## 1. Preflight: backup, identity, labeled copies

Do this once per unit, before installing m-bootloader or writing anything.
Use a direct USB **data** cable, not a hub.

```sh
# From the unit running stock V15 (or the current stock firmware):
m-flasher find
m-flasher download-mode          # if needed: m-flasher download-mode --port NAME
```

If `m-flasher download-mode` does not find the unit, power-cycle the unit and
let stock boot, then run `m-flasher find` to list MIDI ports and use
`m-flasher download-mode --port NAME`. Confirm download mode with
`m-flasher find` / `m-flasher info` before continuing.

```sh
mkdir -p ~/fm1-backups/stock-read1 ~/fm1-backups/stock-read2

# Record stock identity, version, chip and unique id (do not put this in git).
m-flasher info | tee ~/fm1-backups/fm1-stock-info.txt

# Read the whole 1 MiB flash twice.
m-flasher backup ~/fm1-backups/stock-read1
m-flasher backup ~/fm1-backups/stock-read2

B1=$(ls -t ~/fm1-backups/stock-read1/*.bin | head -1)
B2=$(ls -t ~/fm1-backups/stock-read2/*.bin | head -1)
wc -c "$B1" "$B2"                 # both must be 1048576 bytes
shasum -a 256 "$B1" "$B2"         # hashes must match
cmp "$B1" "$B2" && echo "backup reads identical"
```

Make two labeled copies for this unit (for example a unit nickname/date in
`LABEL`, never a serial/key committed anywhere):

```sh
LABEL=FM1-STOCK-V15-$(date +%Y%m%d)
cp "$B1" ~/fm1-backups/${LABEL}-A.bin
cp "$B2" ~/fm1-backups/${LABEL}-B.bin
cp "${B1%.bin}.json" ~/fm1-backups/${LABEL}-A.json
cp "${B2%.bin}.json" ~/fm1-backups/${LABEL}-B.json
shasum -a 256 ~/fm1-backups/${LABEL}-A.bin ~/fm1-backups/${LABEL}-B.bin
```

Keep the `.bin` and matching `.json` together (M-Flasher checks the JSON
SHA-256 when restoring). Keep a second physical/offline copy; keep both out of
git. If `cmp` fails or the size is not 1,048,576 bytes, stop and repeat the
backup before any write.

Write down in your hardware notes (and later in
[../emulator/hardware.md](../emulator/hardware.md), by hand or a separate
change, not by an agent touching hardware):

- `m-flasher info` stock version/product code (V15, or V16 if applicable);
- flash chip: `0x856014 (old)` or `0xB36014 (new UC25HQ80)`;
- backup paths, sizes and SHA-256 of A and B;
- official V15 package SHA-256 check result.

Check the official V15 package:

```sh
shasum -a 256 /path/to/official-V15.fwsc
# must be db1642b2b6fa5c2cccb11ffd13878068bb28601678d3644049f99dc40e7edb8a
```

### Flash-chip decision gate

| `m-flasher info` chip | What is allowed now |
| --- | --- |
| `0x856014` (old) | Step 4 RAM app now; section 4-6 m-bootloader/flash only after step 4 passes |
| `0xB36014` (new, UC25HQ80) | **Do not install m-bootloader or write flash.** Do section 2 and step 4 RAM app via stock download mode only; stop before section 4 |

## 2. Build and offline-check the RAM app (repeatable)

These commands are safe to run without the unit. Build the emulator with the
`--ram-app` support and run the emulator check:

```sh
nix develop -c blood check
nix develop -c blood test emulator -k "fw"
nix develop -c blood build emulator.main --release -o /tmp/fm1-ram

nix develop -c /tmp/fm1-ram fw build lofi.main_ram.entry \
    --ram-app --out build/lofi/ram

nix develop -c env FM1=/tmp/fm1-ram sh lofi/emulator_ram_check.sh
```

Outputs from `--ram-app`:

- `build/lofi/ram/fw.ram.elf` — ELF for inspection (`pi32v2-nm`, `pi32v2-readelf`);
- `build/lofi/ram/fw.ram.bin` — flat m-bootloader RAM app (linked at
  `0x01C30000`, entry at byte 0, 8-byte `APP1` trailer at the end).

Expected current numbers (re-check the script output after any code change):
image `315916` bytes (max `0x4FD80`), body ends at `0x01C7D204`, trailer
`41 50 50 31 05 8E 01 01` (`APP1`, CRC16/XMODEM `0x8E05` little endian,
board `1` FM-1, format `1`). Entry is `0x01C30000`. ELF checks confirm no
`fw.store`/`fw.flash` symbols, no double/soft-float or allocator additions, and
the stack peak (`entry` + `Core.new`) fits the RAM stack region.

```sh
shasum -a 256 build/lofi/ram/fw.ram.bin
```

Optional offline emulator sanity check of the boot entry and raw run:

```sh
nix develop -c /tmp/fm1-ram run build/lofi/ram/fw.ram.bin \
    --raw --entry 0x01C30000 --ms 300 --json
```

Checklist before moving to hardware:

- [ ] `nix develop -c blood check` is clean.
- [ ] `lofi/emulator_ram_check.sh` passes (trailer/CRC/size, screen, keys/knob
      audio C4 dominant with 0 dropouts, SAVE unavailable overlay, built-ins
      only, MIDI/USB, safe mode, `flash_ops=0` and all-FF flash image).
- [ ] You rebuilt the image just now and recorded its SHA-256 and size.
- [ ] You have the stock backup read twice, compared, hashed, and two labeled
      copies outside the repo.

## 3. Step 4: run the RAM app on the real FM-1 (Steve present)

Do this before installing m-bootloader so the flash baseline is still stock
V15 (and because flash must stay untouched for step 4).

1. Connect the unit to the Mac with a USB data cable, directly (no hub).
2. Power the unit on into stock firmware and enter download mode without
   writing flash:

   ```sh
   m-flasher download-mode
   m-flasher find          # unit must be listed in download mode
   ```

   If `download-mode` cannot recognise the port, run `m-flasher find`, then
   `m-flasher download-mode --port NAME`. If stock will not reach download
   mode, stop; do not force anything.

3. Run the RAM app. This uploads only the app bytes to `0x01C30000` and does
   not write flash:

   ```sh
   m-flasher run-ram build/lofi/ram/fw.ram.bin --addr 0x01C30000
   ```

   M-Flasher is expected to report that the jump got no answer ("can't be
   confirmed from here") because the firmware takes over and never returns to
   the ROM. That is normal for this app; go by what the unit does.

4. Verify on the unit (write results in your notes):

   - [ ] Screen lights and draws the main page: preset name (for example
         `WARM PAD`), engine, seven macro rows, scope/level, `VOX`, `POT` and a
         footer status (`READY`). No `SAFE MODE`/`DOWNLOAD MODE` screen.
   - [ ] Note keys F3..G5 play sound; PLAY releases/panics; no obvious
         glitches/dropouts while holding a 12-key chord and moving knobs.
   - [ ] Encoders change the seven macros visibly; keys/knobs feel responsive.
   - [ ] OCT-/OCT+ switch engines; EDIT cycles among built-in presets each
         engine; FX toggles dry/wet; GLO opens; SEL/ENV/LFO modes respond.
   - [ ] Press SAVE: footer shows `SAVE: UNAVAILABLE` (red), there is no flash
         erase/audio gap, and presets remain built-ins only (no `USER 01`).
   - [ ] If testing line out to the MPC/headphones, audio is at the expected
         pitch and free of dropouts; record any pitch/screen timing difference
         (run-ram uses the ROM clock path: CPU 96 MHz / LSB 48 MHz after
         `hal_clock_b`, versus the flash build's 360 MHz / LSB 60 MHz).
   - [ ] Master pot value updates on screen (`POT nnn`).
   - [ ] Optional: TRS MIDI note plays; USB device appears (`FM-1 LOFI`) if
         connected to the Mac after startup.
   - [ ] Leave the unit on long enough to be confident it is stable (several
         minutes of playing/knob movement).

5. Leave the RAM app by switching the unit off and on (or unplug/replug).
   Stock V15 returns; nothing was written to flash.

### Flash readback after step 4 (must be identical)

Power-cycle the unit, let stock start, and enter download mode again:

```sh
m-flasher download-mode
m-flasher find
mkdir -p ~/fm1-backups/post-ram-run
m-flasher backup ~/fm1-backups/post-ram-run
P=$(ls -t ~/fm1-backups/post-ram-run/*.bin | head -1)
shasum -a 256 "$P" ~/fm1-backups/${LABEL}-A.bin
cmp "$P" ~/fm1-backups/${LABEL}-A.bin && echo "STEP 4 FLASH IDENTICAL"
```

- [ ] The post-run backup is 1,048,576 bytes, has the same SHA-256 as the
      preflight backup, and `cmp` reports no differences.
- [ ] If the RAM app failed before the screen came up, switch off/on; stock
      returns. Record what happened and do not proceed to step 6.

### Record measurements in hardware.md

Add the hardware observations to [../emulator/hardware.md](../emulator/hardware.md)
(later, by hand or a separate reviewed change; never commit unit backups):

- Unit label, stock version, flash chip JEDEC, date, operator.
- `fw.ram.bin` SHA-256 and size, trailer/CRC, upstream build command.
- Step 4 pass/fail per checklist above and any timing/pitch/screen notes.
- Cycle statistics: the emulator's worst-block/refill/engine cycles and
  dropouts for the same build; for hardware, record audible dropouts/glitches
  and subjective timing. The firmware publishes the diagnostic words at
  `0x01C55400` (including `worst_refill`, `worst_engine`, dropouts/voices), but
  M-Flasher `run-ram` cannot read them back from this app because it never
  returns and does not implement the ROM's `FD61` read callback; note that
  limitation. If a later diagnostic build/screen exposes those numbers, record
  `worst_refill`/`worst_engine` (and the CPU clock) here. Step 4's measured
  cycle count must be in `hardware.md` before relying on hardware timing.
- Explicit step 4 done criteria: **screen, keys, knobs and sound work; flash
  readback is identical; measured cycle/audio stats recorded.**

## 4. Step 6 preparation: m-bootloader + way-back rehearsal

Only for the old flash chip (`0x856014`) and only after step 4 passes. Install
m-bootloader first because it gives a way back that does not depend on our
firmware working.

Get the FM-1 build `fm1-uboot.boot` from an m-bootloader release
(<https://github.com/jvitkauskas/m-bootloader/releases>). Put the unit in
download mode (as in section 1) and install the boot area only:

```sh
m-flasher find
m-flasher bootloader --file /path/to/fm1-uboot.boot
m-flasher info | tee ~/fm1-backups/fm1-mboot-info.txt
```

M-Flasher shows the write plan and verifies the boot area. Record the new
bootloader version. Take a fresh full backup after m-bootloader is installed
for comparison later:

```sh
mkdir -p ~/fm1-backups/after-mboot
m-flasher backup ~/fm1-backups/after-mboot
```

### Rehearse the menu and download mode before flashing our firmware

1. Switch the unit off, then switch it on while holding **PLAY**.
   - [ ] m-bootloader's recovery menu appears on the panel (it shows firmware
         state/size, pending updates, flash chip, and menu items including
         `BOOT APP`, `DOWNLOAD MODE`, and `MIDI MODE`).
   - [ ] Navigate to `MIDI MODE` and confirm the MIDI-mode screen/installer
         prompt appears (do not start an install); leave it with a menu key
         (OCT-/OCT+/PLAY/REC) and confirm the menu responds.
   - [ ] Exit the menu by power-cycling or choosing `BOOT APP`; stock V15
         boots normally.
2. Switch off, then switch on while holding **REC**.
   - [ ] `m-flasher find` sees the unit in download mode; `m-flasher info`
         identifies it and shows the flash chip.
3. Rehearse the way back to stock **now**, before installing ours:

   ```sh
   # From download mode; this restores stock bootloader + firmware + data:
   m-flasher restore ~/fm1-backups/${LABEL}-A.bin
   ```

   Confirm M-Flasher verifies the backup JSON SHA-256 and completes. Power
   cycle; stock V15 must boot and behave normally. (If you ever flashed a
   custom firmware before restoring, the equivalent boot-area-only route is
   `m-flasher bootloader --stock /path/to/official-V15.fwsc`; the full restore
   above is the clean route.)

4. After the rehearsal, reinstall m-bootloader before installing ours:

   ```sh
   m-flasher download-mode     # from booted stock, or hold REC at power-on
   m-flasher find
   m-flasher bootloader --file /path/to/fm1-uboot.boot
   m-flasher info
   ```

Checklist before step 6 install:

- [ ] Old chip `0x856014` (not UC25HQ80) and backups verified twice.
- [ ] PLAY menu appears, MIDI mode appears, REC download mode works.
- [ ] Full restore from backup returned the unit to stock and stock boots.
- [ ] m-bootloader reinstalled and PLAY/REC checks repeated if desired.

## 5. Step 6: flash install (later, after rehearsal; Steve present)

The flash build is unchanged:

```sh
nix develop -c /tmp/fm1-ram fw build lofi.main.entry \
    --out build/lofi/fw --fwsc
shasum -a 256 build/lofi/fw/fw.bin build/lofi/fw/fw.fwsc
```

Outputs: `build/lofi/fw/fw.elf`, `build/lofi/fw/fw.bin`, `build/lofi/fw/fw.fwsc`
(current sizes 220,340 and 238,612 bytes before any later changes). This build
includes `fw.store` for presets (unlike the RAM app).

Our `.fwsc` has no M-VAVE update loader inside, so **never offer it to the
stock firmware updater as an ordinary update**. Per the plan, install it
through m-bootloader's **MIDI mode** (it writes the app area only, writes the
first sector last, checks a CRC; holding PLAY still works if our firmware is
broken). M-Flasher's download-mode `firmware` path keeps the bootloader and
verifies writes, but the MIDI-mode route is the one rehearsed above; use only
the route Steve has explicitly chosen and verified with a fresh backup.

During/after install, verify:

- [ ] M-Flasher/MIDI-mode progress completes without error; unit resets.
- [ ] Our lofi firmware boots: main page, keys, knobs, audio, USB/MIDI as
      before; now SAVE flashes a user preset (step 5 behavior) and survives
      power-cycle.
- [ ] Reboot once and confirm presets and settings behave as expected.
- [ ] Return to stock using one of the routes below; confirm stock boots.
- [ ] Reinstall our package once more (step 6 says installed, used, returned
      to stock, and installed again), then return to stock or leave installed
      as agreed.

### Return-to-stock routes (from the plan)

| Situation | What to do |
| --- | --- |
| Our firmware runs, or fails but PLAY works | Hold PLAY at power-on. From m-bootloader's menu use MIDI mode or go to download mode, then restore stock: `m-flasher restore ~/fm1-backups/${LABEL}-A.bin`, or install official V15 and put back the stock bootloader: `m-flasher firmware /path/to/official-V15.fwsc` then `m-flasher bootloader --stock /path/to/official-V15.fwsc`. |
| PLAY does not work | Hold REC at power-on for ROM download mode, then restore the unit's own backup with M-Flasher: `m-flasher restore ~/fm1-backups/${LABEL}-A.bin`. |
| Neither works | Connect the USB_KEY dongle to force ROM download mode from outside, then `m-flasher find` and restore the unit's own backup: `m-flasher restore ~/fm1-backups/${LABEL}-A.bin`. |

Official M-VAVE updates put the stock bootloader back. Install m-bootloader
again before returning to our firmware.

Useful recovery details:

- `m-flasher restore BACKUP.bin` checks the `.json` SHA-256 and restores only
  differing areas; a backup of another unit keeps this unit's own factory data.
  `--keep-bootloader` leaves the 16 KiB boot area alone; omit it for a full
  stock restore.
- `m-flasher restart` leaves download mode and resets the unit without
  touching flash.
- `m-flasher info` reports the current firmware/bootloader/chip identity.

## 6. Final recording and sign-off

- [ ] Stock V15 package hash verified; stock backup read twice, compared,
      hashed, two labeled copies kept outside git.
- [ ] Step 4: RAM app ran from `0x01C30000` via `run-ram`; screen/keys/knobs/
      audio verified; SAVE showed `SAVE: UNAVAILABLE`; no flash writes; flash
      readback identical to baseline; results and cycle/audio stats recorded
      in `docs/emulator/hardware.md`.
- [ ] Step 6 rehearsal: m-bootloader installed only on `0x856014`; PLAY menu,
      MIDI mode, REC download mode verified; stock restored and re-verified.
- [ ] Step 6 install (when Steve decides): package installed through the
      chosen safe route, used, returned to stock, installed again; all steps
      done by Steve at the unit, not automated.
- [ ] All copies of backups/unit data remain outside the repository.
