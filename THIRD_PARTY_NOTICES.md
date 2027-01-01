# Third-party notices

This repository is MIT-licensed (see `LICENSE`). It derives data and behaviour
from the following sources; their notices are kept here.

## fm1-emu

- Source: https://github.com/joakimeriksson/fm1-emu (pinned `80943d6` in the build notes)
- Licence: MIT
- What was used: knowledge of the chip and board behaviour, the `.fwsc`
  package reader/flash layout, the hardware-replay selection rules and the
  catalogue manifest (`tests/catalogue.json`, from `web/firmwares.json`).

```text
MIT License

Copyright (c) 2026 Joakim Eriksson

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## pi32v2-isa

- Source: https://github.com/tidelands/pi32v2-isa (pinned `afcf24b` in the build notes)
- Licence: the instruction table (`isa/pi32v2.toml`) and the hardware
  recordings (`hw/`) are CC0-1.0; the models and tools
  (`tools/hwtest/semantics/*.py`) are MIT-0.
- What was used:
  - `isa/generated_table.blood` and `isa/generated_examples.blood` are generated
    from `isa/pi32v2.toml` (CC0-1.0, Julius Vitkauskas).
  - `cpu/fixtures/hw_replay.bin` is a compact transformation of the FM-1
    recordings in `hw/` (CC0-1.0), and `tools/gen_replay_fixture.py` restates
    the MIT-0 selection rules of `tools/hwtest/gen.py` and `fm1-emu`'s
    `tools/hw_replay.py`.
  - Instruction semantic models in `cpu/` and the replay tolerance rules
    restate behaviour from `tools/hwtest/semantics/*.py` and `docs/COPEX.md`
    (MIT-0, Copyright 2026 Julius Vitkauskas).

```text
MIT No Attribution

Copyright 2026 Julius Vitkauskas

Permission is hereby granted, free of charge, to any person obtaining a copy of this
software and associated documentation files (the "Software"), to deal in the Software
without restriction, including without limitation the rights to use, copy, modify,
merge, publish, distribute, sublicense, and/or sell copies of the Software, and to
permit persons to whom the Software is furnished to do so.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED,
INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A
PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT
HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION
OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE
SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
```

The CC0-1.0 dedication applies to `isa/pi32v2.toml` and the `hw/` recordings in
that repository.

## FM-1 community wiki

- Source: https://github.com/fm1-dev/wiki
- Licence: CC BY-SA 4.0 (text and photos).
- What was used: facts only, restated in our own words with pointers to the
  primary sources (`docs/emulator/hardware.md`, `docs/emulator/notes/`,
  `docs/emulator/ui-plan.md`). No wiki text or photos are copied into this
  repository.

## pi32v2-llvm toolchain

`firmware/platform/crt0.S` and `fm1.ld` are adapted from the MIT-0 examples
in pi32v2-isa (`examples/fm1-blink`). The build downloads the open pi32v2
LLVM toolchain release `pi32v2-23.1.8-6` from
https://github.com/tidelands/pi32v2-llvm (Apache-2.0 with LLVM exceptions;
its bundled picolibc and runtime have their own licences) via `flake.nix` as
`pi32v2-llvm`; it is a build tool and is not committed to this repository.
The IR target rewrite and volatile MMIO shim are our own.

## Not copied

Firmware packages and stock firmware are not part of this repository; they are
downloaded to a cache for tests only. No code is copied from Felucca
(GPL-3.0), felucca-bsp or fm1-base (MPL-2.0), or M-VAVE's firmware.
