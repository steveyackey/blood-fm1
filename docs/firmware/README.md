# Custom firmware: plan

Start here to build our own FM-1 firmware. Written on 2027-01-02 from research and emulator measurements. None of
this firmware exists yet, and **nothing of ours has run on a real FM-1**.

Hardware facts are in [hardware.md](../emulator/hardware.md). How Blood becomes FM-1 code is in
[firmware/README.md](../../firmware/README.md).

## Goal

**An instrument to play and sample into an Akai MPC Sample for lofi tracks, with great pads and textures.**

- Pads and textures come first. The MPC already has plenty of drums.
- It should do "all kinds of stuff too", so it holds several sound engines behind one interface.
- Standalone beat making comes later. The design leaves room for it from the start, but the first version ships
  without a sequencer or drums.

Working name: `lofi`. Rename it freely.

## Decisions

Each is a proposal until Steve says otherwise. Steve can change any of them in one line.

1. **Blood for everything we write.** C and assembly stay where they are today: startup code and the register shim.
   The install route below avoids needing a C update loader.
2. **Our own small sound engines, in single precision.** blood-sound is the reference for how things should sound,
   not the code that runs on the device. See [the measurements](#blood-sound).
3. **Line out and MIDI cable first, USB later.** The FM-1 audio output goes to an MPC input, and MPC MIDI out goes
   to the FM-1's TRS MIDI in. That makes a complete sampling setup with no USB code.
4. **The first run on hardware is from RAM**, with flash untouched. Flash comes after that works.
5. **m-bootloader goes on before our firmware does.** It gives a way back that does not depend on our code working.
6. **One engine at a time, across up to 12 voices.** Layers and splits wait until voice cost is known on hardware.

## Do these first

Two steps in [more-blood.md](../emulator/more-blood.md) block this work:

| Step | Why it blocks |
| --- | --- |
| 1, real 32-bit IR | Slices, strings and structs can compute wrong results today with no build error. Engines are structs full of arrays |
| 2, Blood's runtime | Traps that report, and allocation at startup |

A finding for step 1: running `llvm-link` then `opt -O2` **under the wasm32 data layout first**, and only then
changing the target, turns nearly all struct accesses into plain byte offsets. What remained to rewrite by hand in
our trial was a few struct stack slots, array element addresses and `{ptr, i64, i64}` loads. blood-sound's
83 KB string machine ran correctly in the emulator this way.
[Tide](https://github.com/ahoy-jon/fm1-blood) (MIT), an FM-1 synth in Blood on a Rust shell, uses the same order.

## What it does

### Engines

| Order | Engine | Sound | How |
| --- | --- | --- | --- |
| 1 | `pad` | Warm analog pads, string machine | Detuned saws or pulses, low-pass filter, slow envelopes, three-phase chorus |
| 2 | `bed` | Vinyl crackle, rain, hiss, room tone, wind | Filtered noise and random impulses. Runs under any other engine |
| 3 | `keys` | Worn electric piano, bells, tape choir | Two or four operator FM, and short wavetables |
| 4 | `grain` | Frozen clouds, smeared chords | Grains read from short samples stored in flash |
| Later | `drums`, others | | Same interface |

Everything passes through one shared chain: **engine, chorus, tape, reverb, output**. Tape is drive, wow, flutter,
low-pass and hiss. It is what makes the result lofi, so it gets a dedicated knob.

### Controls

Every engine has the same seven knobs, so switching engines never means relearning the panel:

| Knob | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Main page | Tone | Movement | Attack | Release | Tape | Space | Bed level |

Buttons open more pages: EDIT (engine settings), ENV, LFO, FX, GLO (MIDI channel, tuning, velocity). PRESETS
browses and SAVE stores. The screen shows the preset name, the seven values, a scope and the voice count.

Keys have no velocity sensor. Start with fixed velocity. Other firmwares read velocity and pressure from
the key contacts with no added hardware. That can follow as an option, off by default.

### Made for sampling

These are what set it apart from a general synth:

- **Hold.** Latch a chord and keep both hands for the knobs and the MPC.
- **Chord.** One key plays a chord, in a chosen scale. The MPC Sample holds one sample per pad and has no keyboard
  instrument of its own, so one chord per pad is the natural way to use it. This is a main feature, not an extra.
- **Drone.** The sound never ends and its movement repeats every 1, 2, 4 or 8 bars. The MPC Sample can record for
  exactly the length of its sequence, so the loop joins cleanly with no trimming.
- **Dry.** One button bypasses space and bed, to sample a clean note and add effects on the MPC.
- **Repeatable.** Every note can restart its phases and noise from the same seed, so retakes match. Off by default,
  because drifting is the nicer sound.
- **Clock.** Wow, LFOs and drones can follow MIDI clock from the MPC.

- **Pad notes.** The MPC Sample's empty pads can send MIDI. Let each incoming note trigger a stored chord or note, and
  learn the note numbers by pressing a pad, because the manual does not list them.

## Connecting to the MPC Sample

Facts here are from Akai's [user guide](https://cdn.inmusicbrands.com/akai/sample/MPC%20Sample%20-%20User%20Guide%20-%20v1.0.pdf) (version 1.0)
and [FAQ](https://support.akaipro.com/en/support/solutions/articles/69000876967-mpc-sample-frequently-asked-questions).
Nothing has been tried on a unit.

| Route | What it needs | Status |
| --- | --- | --- |
| Sound: FM-1 headphone jack to the MPC's rear inputs | A cable from one 3.5 mm stereo plug to two 1/4" mono plugs | **First.** Records 24-bit, 44.1 kHz stereo |
| Notes and clock: MPC MIDI OUT to FM-1 MIDI in | A 3.5 mm TRS MIDI cable | **First** |
| FM-1 keys playing the MPC | The FM-1 has no MIDI out jack, so this needs USB and a computer between them | Not planned |
| USB audio into the MPC | A computer between them | Not planned for the MPC. See below |

Settings on the MPC Sample:

- SHIFT + SAMPLE: Source `Rear`, and Rec Length `Seq` for loops. Set the level with REC GAIN.
- SHIFT + PAD 8: MIDI Port `External`, Pad MIDI Out `Empty`, MIDI Sync Out `Midi Clock`.

The MPC Sample comes with a Type A MIDI adapter. We found no source for which wiring type the FM-1's jack uses. If a
plain TRS cable passes no notes, try one that swaps tip and ring.

**USB between the two is unlikely to work.** Akai describes the MPC Sample's USB-C port only as something you plug
into a computer, tablet or phone. The FM-1 is that kind of device too, and two such devices cannot talk directly.
Larger MPCs do accept USB audio interfaces, and [fm-1-control](https://github.com/benja0496-cmd/fm-1-control) (GPL, do
not copy its code) uses that on an MPC Live III, but it does not carry over. The FM-1 can act as the USB host with
other firmware, so that is worth a try much later, and not a reason to plan around.

USB is still useful for recording the FM-1 on the Mac. Its audio clock runs at 44,117.6 Hz, so USB must send an extra
frame about every 8.5 ms.

## blood-sound

[blood-sound](https://github.com/anomalyco/blood-sound) (MIT, version 0.4.0, no compatibility promise before 1.0)
is a code-first sound studio in Blood: 238 instruments, 292 sound effects and 170 audio effects, all computed.
Blood also ships a smaller `audio` package with buffers, filters and a compact synth rack.

### A side use: WAV files

This is an extra. The goal is an FM-1 that Steve plays and samples, not a sample pack. blood-sound can also render
WAV files for the MPC Sample, which imports 16 or 24-bit WAV at 44.1, 48 or 96 kHz. Copy them to a microSD
card in the MPC, in `MPC-Sample/Samples`. This was tried on Linux, and each of ten pads rendered in
about a second:

```sh
./scripts/sounds compose dark_string_machine --out pad.wav
./scripts/sounds sfx rain_window rain.wav
```

Good starting points: `vintage_string_ensemble`, `dark_string_machine`, `warm_poly_pad`, `tape_choir`,
`tape_strings`, `gran_cloud_pad`, `gran_frozen_choir`, `vec_obsidian_pad`, `pd_hollow_pad`. For beds: `rain_window`,
`rain_roof`, `room_tone`, `wind_breeze`.

### Why it does not run on the device

Measured in our emulator, in instructions for 64 frames (1.45 ms of sound). At 360 MHz, 64 frames last about
522,000 cycles. The emulator counts one cycle per instruction. Real hardware will be slower, and we do not know
by how much.

| Code | Instructions per 64 frames | Notes |
| --- | --- | --- |
| blood-sound string machine, one voice | about 86,000 | 6 voices use the whole budget |
| blood-sound ensemble chorus | 1,318,000 | 2.5 times the budget. Double precision, which this chip does in software |
| blood-sound cassette deck | 1,708,000 | 3.3 times the budget, same reason |
| blood-sound bloom reverb | did not run | Needs 918 KB. The FM-1 has 512 KB |
| **Our trial pad voice** | **5,259** | Three band-limited saws, filter, envelope |
| **Our trial tape stage** | **6,126** | Drive, wow on two taps, low-pass, hiss |
| **Our trial reverb** | **8,243** | Four delay lines in 64 KB |

Twelve trial voices with tape and reverb come to about 77,500 instructions, or 15% of the 360 MHz budget. The trial
code is simpler than blood-sound's and nobody has judged its sound. It shows that the budget is there, not that
the sound is done.

Use blood-sound on the computer in two ways:

- **As the target.** Render a preset, render our engine on the host, and compare by ear and by spectrum.
- **As source material.** Bake short loops or single-cycle waves into flash for `grain` and `keys`. Ten seconds of
  12-bit mono at 22 kHz is about 330 KB, which fits in the app area but takes more than half of it.

Code or tables copied from blood-sound need its MIT notice and its `THIRD-PARTY-NOTICES`.

## Structure

Three layers, as separate packages. Only the first touches hardware.

| Package | Holds | Rule |
| --- | --- | --- |
| `fw/` | The hardware library | The only code that uses `Mmio` |
| `sound/` | Engines, effects, voices, clock | `caps: []`, single precision, no allocation after start. Builds and runs on the host |
| `lofi/` | Presets, pages, MIDI mapping, main loop | Joins the two. A later beat maker is another package like this one |

### `fw/`: the hardware library

| Module | Does | Watch for |
| --- | --- | --- |
| `clock` | 320 or 360 MHz, whatever the loader left | Ask the hardware. V15 and V16 loaders differ |
| `irq` | Handlers and priorities | Blood's export guard traps on a nested interrupt. Solve this with more-blood.md step 2 |
| `audio` | Two-half DMA to the DAC, 24-bit samples in 32-bit words | Reserve the DMA buffer in `fm1.ld` |
| `screen` | ST7789 in strips by DMA | Newer units need M-VAVE's full panel setup. Fall back to a slower SPI clock |
| `panel` | 27 keys, 14 buttons, 7 encoders, LEDs, master pot | PA2 is both backlight and key matrix enable |
| `midi` | TRS MIDI in on UART1, clock, running status | In only |
| `store` | Presets in flash | See below |
| `usb` | MIDI, then audio | Last. [felucca-bsp](https://github.com/hugelton/felucca-bsp) has a C version under MPL-2.0, about 4,600 lines |
| `safe` | Watchdog, boot counter, crash log, way into download mode | Before anything is written to flash |

Timing, from highest to lowest priority: audio interrupt, then a 10 kHz timer for keys and encoders, then the main
loop for screen and storage. Start with 128 frames per half buffer (2.9 ms). Run the audio path from RAM.

### `sound/`: the engine interface

- An engine has `init`, `note_on`, `note_off`, `set_macro(index, value)` and `render(block)`.
- Notes, knobs and clock all arrive as **time-stamped events**. Keys, MIDI and a later sequencer are then just three
  sources of the same events. This is the one thing beat making needs from day one.
- Time is counted in samples, with a musical position beside it.
- The voice pool belongs to the host, not the engine, so engines can later share it between tracks.
- Every engine renders to WAV on the computer with the same code that runs on the device.

### `store`: saving

- Flash addresses used by stock data, calibration and the per-unit key are off limits. **Never write `0xFF000`.**
- App code can use `0x4000` to `0x93000`, which is 581,564 bytes at most. Our presets go in a region chosen so that
  stock presets survive. Settle that region before step 5 and write it in `hardware.md`.
- Keep two copies and alternate. Write the header last, with a version, a sequence number and a CRC. Treat anything
  that fails the check as empty.
- An erase takes about 18 ms with interrupts off, which is an audible gap. Save only when silent, or fade out first.
- The erase code runs from RAM. Units exist with two different flash chips. Support both.

## Budgets

The build or a test fails when one is exceeded.

| Budget | Limit |
| --- | --- |
| Worst audio block in the emulator | 35% of the block at 320 MHz, leaving room for real hardware being slower |
| Worst audio block on hardware | 70%. Above 85%, drop the oldest voice rather than glitch |
| RAM | 400 KB including stacks and delay lines |
| App | 400 KB, leaving space for samples |
| Double precision helpers in the linked program | None |
| Allocation after startup | None |

## Installing, and getting back to stock

Passing in the emulator does not prove that something is safe on a real unit.

### Before the first contact

1. **Make a full 1 MB backup** with [M-Flasher](https://github.com/jvitkauskas/m-flasher). Read it twice and check that the two files match. Keep two
   copies, labeled for that unit. It holds the unit's own calibration and key, so it never goes in git.
2. Note the stock version and the flash chip. A V16 upgrade changes the preset format, so back up before it too.
3. Keep the official V15 package at hand. SHA-256
   `db1642b2b6fa5c2cccb11ffd13878068bb28601678d3644049f99dc40e7edb8a`.

### Step one: run from RAM

[m-bootloader](https://github.com/jvitkauskas/m-bootloader) (MIT) defines a RAM app format, and M-Flasher's `run-ram`
starts one. Flash is not touched. Turning the unit off and on brings stock back.

Our build needs a second linker script for this: a flat image at `0x01C30000`, at most `0x4FD80` bytes with its
8-byte trailer, and startup code that clears `.bss` itself. Its [SPEC](https://github.com/jvitkauskas/m-bootloader/blob/main/docs/SPEC.md),
section 11.8, has the details, and [m-apps](https://github.com/jvitkauskas/m-apps) (MIT) is a working example.

A RAM app must never call `store`. Leave that module out of the build.

### Step two: install to flash

1. Put m-bootloader on with M-Flasher. It writes the boot area only.
2. **Rehearse the way back before installing ours.** Hold PLAY at power-on and check that the menu and its MIDI mode
   appear. Reinstall stock through it. Hold REC at power-on and check that download mode appears.
3. Install our package through MIDI mode. It writes the app area only, writes the first sector last, and checks a CRC.
   If our firmware is broken, holding PLAY still works, because that code runs before ours.

Reports disagree on whether m-bootloader works on units with the newer UC25HQ80 flash chip. **If that is the chip,
stay on RAM apps until it is confirmed.**

Our `.fwsc` files have no update loader inside, so stock's own updater cannot install them. Do not offer one as an
ordinary update. Without m-bootloader, our firmware would leave only download mode as a way back.

### Back to stock

| Situation | Do this |
| --- | --- |
| Our firmware runs, or fails but PLAY works | Hold PLAY at power-on, then install official V15 |
| PLAY does not work | Hold REC for download mode, then restore the unit's own backup with M-Flasher |
| Neither works | A USB_KEY dongle forces download mode from outside |

Official updates put the stock bootloader back. Install m-bootloader again before returning to ours.

### What our firmware must do itself

- Run a watchdog.
- Count starts in RAM that survives a reset. After two failed starts, open a safe screen with audio and storage off.
- Offer a button combination that enters download mode.
- Use an identity of its own. Today every build says `FM-1_901`.

## Build order

Each step ends with a check that someone else can repeat. Emulator checks go in `blood test` or a script.

| Step | Build | Done when |
| --- | --- | --- |
| 0 | more-blood.md steps 1 and 2 | Its own checks pass |
| 1 | `sound/`: events, voices, `pad`, tape, reverb, on the host | A script renders four chords to WAV. Steve listens next to blood-sound's `dark_string_machine` and likes it |
| 2 | `fw/`: audio, panel, screen, irq. Port the four demos to it | The demos give the same screen and sound checks as before |
| 3 | `lofi/`: playable pad, seven knobs, one page | `fm1` presses keys and gets the expected notes. Worst block is inside the budget. The recording matches the host render |
| 4 | **RAM app on a real FM-1**, after the backup | Screen, keys, knobs and sound work. Flash read back afterwards is identical. The measured cycle count goes in `hardware.md` |
| 5 | `safe`, `store`, presets | Emulator: cutting power at every write keeps the old or the new preset. A planted crash reaches the safe screen |
| 6 | **Flash install**, after the rehearsal | Installed, used, returned to stock, and installed again |
| 7 | TRS MIDI in, clock, hold, chord, drone, `bed` | **First real use.** Steve plays it from the MPC Sample's empty pads and samples a four-bar drone that loops cleanly |
| 8 | `keys` and `grain`, more presets | Each engine fits the budget and has eight presets worth keeping |
| 9 | USB MIDI, then USB audio, for the Mac | The Mac sees both. Ten minutes of recording has no dropouts. Optional: nothing for the MPC Sample depends on it |
| 10 | Standalone: sequencer, then drums | Gets its own plan, after step 7 shows what is fun |

Steps 1 and 2 can run side by side. Step 1 needs nothing from the FM-1, so it is the quickest way to hear whether
this is worth building.

**Steps 4 and 6 need Steve present.** An agent must not flash or start anything on a real unit by itself.

## Licenses

This repo is MIT.

| Source | License | We may |
| --- | --- | --- |
| blood-sound, m-bootloader, m-apps, Tide | MIT | Copy, with the notice |
| felucca-bsp, fm1-base | MPL-2.0 | Copy whole files. Those files stay MPL and public |
| Felucca, fm-1-control | GPL-3.0 | Read for facts. Do not copy code |
| [FM-1 community wiki](https://github.com/fm1-dev/wiki) | CC BY-SA | Link, and restate facts in our own words |
| Stock firmware | M-VAVE's | Never commit it |

## Not known yet

- Which TRS MIDI wiring the FM-1 uses, and which notes the MPC Sample's pads send. Step 7 answers both.
- Which flash chip, firmware version and panel Steve's FM-1 has. Steve has one, so the backup step can answer this
  at any time. The flash chip decides whether m-bootloader is safe to use.
- How much slower real hardware is than one cycle per instruction. Step 4 answers it.
- Whether anything here sounds good. Step 1 answers it.
- Where presets can live without touching stock data. Step 5 needs the answer.
