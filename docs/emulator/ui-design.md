# FM-1 window: panel design and illustration spec

Status: design for U0, 2027-01-01. Resolves open question 1 of
[ui-plan.md](ui-plan.md): **close illustration** — as faithful to the real
FM-1's layout, proportions and controls as we can make it, with our own
original artwork and no protected marks.

Source of truth for coordinates: [`ui/layout.json`](ui/layout.json)
(machine-readable) and [`ui/make_assets.py`](ui/make_assets.py) (generator
for `layout.json`, `palette.json`, `panel.svg`, `panel_active.svg`). The
rendered PNGs (`ui/panel.png`, `ui/panel_active.png`) are 2x exports of those
SVGs. Everything in `ui/` is MIT-licensed original work for this repo.

## 1. What was referenced (facts and proportions only)

| Source | What we took | What we did not take |
| --- | --- | --- |
| `docs/emulator/hardware.md` | 240x240 ST7789 / RGB565 LCD, 27 note keys F3..G5, 14 buttons, 7 relative encoders, MASTER pot on ADC ch 4 (10-bit), 41-control matrix `(row, col)` table, LEDs multiplexed with matrix columns, power switch and LED, top/side jacks | firmware code, stock UI |
| wiki `Controls.md`, `Display.md`, `Teardown.md`, `Pinout.md`, `Hardware-Overview.md` | Functional facts: 11 upper + 16 lower keys, button/encoder/LED construction, "+" jack lineup (3.5 mm MIDI TRS in, 3.5 mm headphones/line out, USB-C), slide power switch with LED2, speaker round ~28 mm in rear shell, screen glass size vs. unit | text, photos, wiki markup |
| wiki `img/teardown/front.jpg` (viewed, not copied) | Proportions and placement: body aspect, screen/glass placement, 2x2 left knob cluster, 4 right knobs, OCT pair, 6x2 button grid, 11-over-16 key rows, moulded generic legends on 10 upper keys | photo pixels, lighting, reflections, logo, printed brand text |
| wiki `img/teardown/board-front.jpg`, `board-detail.jpg`, `back-panel.jpg` (viewed, not copied) | Order and approximate placement of top-edge ports (power switch, USB-C, MIDI, phones) and that the speaker is in the rear shell (no front grille) | board traces, components, photo pixels |

No image, bitmap, logo, wordmark, font file, firmware screenshot or UI asset
from M-VAVE or the wiki was copied, traced, embedded or committed.

## 2. Design space and overall proportions

The scalable design space is **1000 x 620 design units** (viewBox
`0 0 1000 620`). One unit = panel body width / 1000. All coordinates below
are in this space; the window multiplies them by a scale `s` (pixels per
unit).

| Item | Geometry | Notes |
| --- | --- | --- |
| Top edge strip | `y = 0..24` | Room for port nubs that protrude above the body top edge |
| Body | `x=0, y=24, w=1000, h=590, rx=32` | Aspect `1000:590 = 1.695`; reference photo body ~1748 x 1030 px (1.70) |
| Body material | pearl-grey plastic, light top bevel (`y=24..48`), soft bottom shade, 1.6-unit edge stroke | Own palette, flat vector |
| Screen glass | `x=258, y=62, w=236, h=240, rx=26` | 23.6% of body width, centred at x=376, y=182 |
| LCD active rect | `x=288, y=94, w=176, h=176` | Square for 240x240 px; **0.73333 units/LCD px**; glass margins 30 left/right, 32 top/bottom |
| Keyboard well | `x=37, y=363, w=929, h=217, rx=24` | Dark slate-blue recess; 92.9% of body width |
| OCT well | `x=61, y=278, w=146, h=46, rx=9` | Two buttons, 56 x 32, centres y=302 |
| Button grid well | `x=530, y=187, w=404, h=138, rx=14` | 6 x 2 buttons, 54 x 48, rx=8 |
| Top-edge ports | power switch, power LED, USB-C, MIDI TRS, phones | See section 5 |

### Step-by-step proportion derivation (from the front reference)

Photo coordinates are 2000 x 1125 px; the body occupies about
x=128..1876, y=44..1074. Design mapping: `x_d = (x_px - 128) * 0.572`,
`y_d = (y_px - 44) * 0.573 + 24`. Steps:

1. **Body**: 1748 x 1030 px -> 1000 x 590 units; corner radius 32. Reserve
   24 units above the body top for the top-edge ports, giving 1000 x 620.
2. **Screen**: glass 575..988 px, 110..525 px -> 236 x 240 units at
   (258, 62), radius 26. LCD window inside: 176 x 176 at (288, 94), centred
   (30/32 unit margins). Do not make the LCD non-square for 240x240 pixels.
3. **Left encoders + MASTER**: 2x2 cluster. Top row baseline label y=72,
   knobs cy=108: MASTER (68,108) r=27, SELECT (177,108) r=24. Lower row label
   baseline y=178, knobs cy=214: PRESETS (69,214), ALGORITHM (177,214).
4. **Right encoders**: four in a row, cy=108, r=24, cx = 564, 679, 794, 909;
   labels KNOB1..KNOB4 baseline y=72. Faint 12-tick index ring around every
   knob (own design, radius r+4.5..r+7.5).
5. **OCT pair**: recessed well (61,278,146,46); buttons 56 x 32 at centres
   (93,302) "OCT-" and (175,302) "OCT+".
6. **Button grid**: recessed well (530,187,404,138); columns
   `cx = 569 + 65.4*i` (569, 634.4, 699.8, 765.2, 830.6, 896), rows cy=222
   and cy=286; button 54 x 48 rx=8. Row 1: FX, SEL, ENV, LFO, EDIT, GLO.
   Row 2: HOME, SAVE, ARP, SEQ, PLAY/STOP (two lines), REC.
7. **Keyboard**: well (37,363,929,217). 16 lower keys at
   `cx = 71 + 57.3*i` (i=0..15), cy=522, size 44 x 84, rx=21. 11 upper keys
   sit at the half-slots between lower keys (piano black-key pattern
   3-2-3-2-1): slots 0.5, 1.5, 2.5, 4.5, 5.5, 7.5, 8.5, 9.5, 11.5, 12.5,
   14.5 -> cx 99.65, 156.95, 214.25, 328.85, 386.15, 500.75, 558.05,
   615.35, 729.95, 787.25, 901.85; cy=423, size 44 x 88, rx=21. Every key
   has a vertical LED window 6.5 x 34 at (cx, cy - 6). Upper keys carry
   small moulded generic legends, in slot order: OP1, OP2, OP3, OP4, OP5,
   OP6, PIT, GLO, MONO, POLY, (last key blank).
8. **Top edge**: ports in the 24-unit strip above the body; bevel labels at
   y=39.6 on the body face.
9. **Speaker**: none on the front face. The ~28 mm speaker sits in the rear
   shell; no grille is drawn (a rear-view debug pane may note it).

## 3. Coordinates

### Body, screen and wells

| Element | x | y | w | h | rx |
| --- | ---: | ---: | ---: | ---: | ---: |
| Body | 0 | 24 | 1000 | 590 | 32 |
| Screen glass | 258 | 62 | 236 | 240 | 26 |
| LCD active area (240x240 px) | 288 | 94 | 176 | 176 | 0 |
| Keyboard well | 37 | 363 | 929 | 217 | 24 |
| OCT well | 61 | 278 | 146 | 46 | 9 |
| Button grid well | 530 | 187 | 404 | 138 | 14 |

LCD mapping: `u = 288 + x * 176/240`, `v = 94 + y * 176/240` for LCD pixel
`(x, y)` in 0..239. Multiply by window scale `s` for device pixels.

### Encoders and MASTER

| SVG id | Index | Label | cx | cy | r | hit r | Idle pointer (deg clockwise from 12) | Label baseline y |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `enc-0` | 0 | SELECT | 177 | 108 | 24 | 32 | -30 | 72 |
| `enc-1` | 1 | PRESETS | 69 | 214 | 24 | 32 | 40 | 178 |
| `enc-2` | 2 | KNOB1 | 564 | 108 | 24 | 32 | -15 | 72 |
| `enc-3` | 3 | KNOB2 | 679 | 108 | 24 | 32 | 60 | 72 |
| `enc-4` | 4 | KNOB3 | 794 | 108 | 24 | 32 | -70 | 72 |
| `enc-5` | 5 | KNOB4 | 909 | 108 | 24 | 32 | 20 | 72 |
| `enc-6` | 6 | ALGORITHM | 177 | 214 | 24 | 32 | 100 | 178 |
| `master` | pot | MASTER | 68 | 108 | 27 | 37 | -60 (range -135..+135) | 72 |

Encoders are relative, no push switch. `play`/`pressed` on an encoder does
nothing. E2..E5 = KNOB1..4 is confirmed by the teardown; the index order of
SELECT/PRESETS/ALGORITHM (E0/E1/E6) is provisional (see section 9).

### Buttons (controls 0..13)

| Control | Label | x | y | w | h | rx | Matrix row, col | LED colour |
| ---: | --- | ---: | ---: | ---: | ---: | ---: | --- | --- |
| 0 | OCT- | 65 | 286 | 56 | 32 | 7 | PA8, 0 | warm white |
| 1 | OCT+ | 147 | 286 | 56 | 32 | 7 | PA8, 1 | warm white |
| 2 | FX | 542 | 198 | 54 | 48 | 8 | PA5, 6 | warm white |
| 3 | SEL | 607.4 | 198 | 54 | 48 | 8 | PA5, 4 | warm white |
| 4 | ENV | 672.8 | 198 | 54 | 48 | 8 | PA5, 2 | warm white |
| 5 | LFO | 738.2 | 198 | 54 | 48 | 8 | PA5, 0 | warm white |
| 6 | EDIT | 803.6 | 198 | 54 | 48 | 8 | PA6, 9 | warm white |
| 7 | GLO | 869 | 198 | 54 | 48 | 8 | PA6, 8 | warm white |
| 8 | HOME | 542 | 262 | 54 | 48 | 8 | PA5, 7 | warm white |
| 9 | SAVE | 607.4 | 262 | 54 | 48 | 8 | PA5, 5 | warm white |
| 10 | ARP | 672.8 | 262 | 54 | 48 | 8 | PA5, 3 | warm white |
| 11 | SEQ | 738.2 | 262 | 54 | 48 | 8 | PA5, 1 | warm white |
| 12 | PLAY/STOP | 803.6 | 262 | 54 | 48 | 8 | PA6, 10 | green |
| 13 | REC | 869 | 262 | 54 | 48 | 8 | PA6, 7 | red |

Each button's LED is under its cap and backlights its legend (there is no
separate LED window on the button face). The printed legend colour is
muted when unlit (green for PLAY/STOP, red for REC, pale grey otherwise) and
becomes emissive with duty. The id-to-label order 2..13 is a provisional
row-major convention; the `(row, col)` pair for each id is exact from
`hardware.md`. See section 9.

### Note keys (controls 14..40, F3..G5)

White (lower-row) keys, cy=522, size 44 x 84, rx=21, LED at (cx, 516):

| Control | Note | Slot | cx | Matrix |
| ---: | --- | ---: | ---: | --- |
| 14 | F3 | 0 | 71 | PA8, 3 |
| 16 | G3 | 1 | 128.3 | PA8, 5 |
| 18 | A3 | 2 | 185.6 | PA8, 7 |
| 20 | B3 | 3 | 242.9 | PA8, 8 |
| 21 | C4 | 4 | 300.2 | PA8, 9 |
| 23 | D4 | 5 | 357.5 | PA7, 0 |
| 25 | E4 | 6 | 414.8 | PA7, 2 |
| 26 | F4 | 7 | 472.1 | PA7, 3 |
| 28 | G4 | 8 | 529.4 | PA7, 5 |
| 30 | A4 | 9 | 586.7 | PA7, 7 |
| 32 | B4 | 10 | 644 | PA7, 9 |
| 33 | C5 | 11 | 701.3 | PA7, 10 |
| 35 | D5 | 12 | 758.6 | PA6, 1 |
| 37 | E5 | 13 | 815.9 | PA6, 3 |
| 38 | F5 | 14 | 873.2 | PA6, 4 |
| 40 | G5 | 15 | 930.5 | PA6, 5 |

Black (upper-row) keys, cy=423, size 44 x 88, rx=21, LED at (cx, 417):

| Control | Note | Slot | cx | Legend | Matrix |
| ---: | --- | ---: | ---: | --- | --- |
| 15 | F#3 | 0.5 | 99.65 | OP1 | PA8, 2 |
| 17 | G#3 | 1.5 | 156.95 | OP2 | PA8, 4 |
| 19 | A#3 | 2.5 | 214.25 | OP3 | PA8, 6 |
| 22 | C#4 | 4.5 | 328.85 | OP4 | PA8, 10 |
| 24 | D#4 | 5.5 | 386.15 | OP5 | PA7, 1 |
| 27 | F#4 | 7.5 | 500.75 | OP6 | PA7, 4 |
| 29 | G#4 | 8.5 | 558.05 | PIT | PA7, 6 |
| 31 | A#4 | 9.5 | 615.35 | GLO | PA7, 8 |
| 34 | C#5 | 11.5 | 729.95 | MONO | PA6, 0 |
| 36 | D#5 | 12.5 | 787.25 | POLY | PA6, 2 |
| 39 | F#5 | 14.5 | 901.85 | (blank) | PA6, 6 |

Lower-row keys have no moulded legend. Key LED windows are 6.5 x 34, rx=3.25.

## 4. Top-edge ports and power

The real unit's connectors are on the **top edge**, not the front face. We
draw them as nubs protruding into the 24-unit strip above the body, plus
tiny printed labels on the top bevel.

| Element | Geometry in layout.json | Purpose / state |
| --- | --- | --- |
| Power slide switch | base x=186..242, y=10..27; slider 24 x 17, off x=190, on x=214; hit rect (182,4,64,40) | Horizontal drag/toggle; feeds emulator power state. Left = off, right = on |
| Power LED | circle centre (170,34), r=4.2 on the top bevel | Off `#36423c`, on `#57f08c` with glow; optional low-battery amber `#ffb020` |
| USB-C | capsule centre (304,17), 40 x 12 | Decoration/hit note; USB device, power, recovery |
| MIDI TRS | circle centre (456,19), r=8.5 | 3.5 mm TRS MIDI in (UART1); optional activity blink is UI-only |
| Phones | circle centre (532,19), r=8.5 | 3.5 mm stereo headphones/line out; jack switch PB5 |
| Bevel labels | y=39.6, 7.4 units, bold, `#7c8794` | POWER (214), USB-C (304), MIDI (456), PHONES (532) |

Bevel labels and port positions are estimates from the teardown board photos.
No logo or brand text appears anywhere on the panel or bevel.

## 5. Palette and materials

`ui/palette.json` holds every named colour. Key values:

| Material | Colours |
| --- | --- |
| Shell | top `#eef1f4`, mid `#dadfe5`, low `#c6cdd6`, edge `#98a2ad`; bevel highlight white 90% -> 0 |
| Printed shell labels | `#2e3641` (10.5 units, bold, letter-spacing 1.5); bevel labels `#7c8794` |
| Recess wells | top `#171d27` -> bottom `#2a3240`, edge `#0f131a`, inner highlight white 6% |
| Keycaps | `#3d4758` -> `#2f3847` -> `#242c39`, edge `#131820`; pressed `#2a323f` -> `#1b212b`; moulded legend `#74808f` |
| Key LED | unlit `#465062`; lit core `#fff6e6`; glow `#ffe9c4` |
| Buttons | `#3a424f` -> `#2b323d` -> `#202630`, edge `#151a21`; pressed `#262c36` -> `#171c24`; legend `#c6ced8`, PLAY/STOP printed `#4fbf8a` (glow `#5cffa8`), REC printed `#e06a76` (glow `#ff5f6f`), white glow `#fff2dc` |
| Knobs | radial `#545c68` -> `#353b45` -> `#191c22`; cap `#3f4652` -> `#242930`; ribs `#13161b`; pointer `#eef2f6`; index ticks `#9aa4b0` |
| Screen glass | `#1c2430` -> `#0b0f15` -> `#04060a`, edge `#1a2029`; LCD off `#05070b`; diagonal white gloss 4.5% + 2.8% |
| Ports | metal `#f4f6f8` -> `#c2c9d2` -> `#8f98a3`; jack dark `#454d59` -> `#14181e`, hole `#080a0d`, ring `#9aa3ad` |
| Interaction (UI overlay) | hover `#59b8ff` at 75%, 1.6-unit stroke; pressed shade ~18% darker |

The palette is our own. It was chosen for a clean flat-vector look close to
the real light-grey shell and dark slate wells; it was not sampled pixel by
pixel from any photo.

## 6. Visual states

Numeric parameters also live under `states` in `layout.json`.

| State | Behaviour |
| --- | --- |
| Idle | `panel.svg`: power off (switch left, power LED off), screen placeholder dark, all key/button LEDs unlit, encoders at rest angles |
| Active | `panel_active.svg`: power on (switch right, green power LED), sample LCD art, graded LED duties, one pressed key, rotated encoders; shows the intended look |
| Hover | UI overlay: stroke hovered control's hit shape with `#59b8ff`, width 1.6 units, opacity 0.75; only while the pointer is inside the hit region |
| Pressed key | Translate key content down 1.6 units, switch to pressed gradient, highlight fades to 4%; LED window follows the key |
| Pressed button | Translate content down 1.4 units, pressed gradient; legend LED follows |
| Key LED | Duty `d` in 0..1 from emulated column duty. Core colour `mix(#465062, #fff6e6, 0.25 + 0.75*d)`; glow rect `#ffe9c4`, opacity `0.55 + 0.45*d`, Gaussian blur sd 3.4, group opacity `0.35 + 0.65*d` |
| Button LED | Duty `d > 0`: emissive legend redrawn in glow colour with Gaussian blur, group opacity `0.35 + 0.65*d`, plus 14% cap tint; `d = 0`: muted printed legend only |
| LED off / power off | All LEDs unlit; if powered but brightness 0, draw unlit bases only |
| Encoder rotation | Pointer rotates clockwise from 12 o'clock by accumulated relative steps; no absolute state, no press state |
| MASTER | Pointer angle clamped to -135..+135 deg and mapped linearly to ADC 0..1023 (10-bit). Pointer is longer and thicker than encoder pointers |
| Power LED | Off dark green; on `#57f08c` with glow; optional low-battery amber |
| Screen backlight | PA2 low = lit. Backlight off: draw `#05070b` over the LCD rect, keep glass gloss (optional 0.35..1.0 dim multiplier later) |
| Screen content | Only the emulated 240x240 framebuffer, nearest-neighbour, unmodified. No UI text on the LCD. `panel_active.svg`'s "FM SYNTH" screen is our own sample artwork marked "SAMPLE UI", not firmware |

`panel_active.svg` demonstrates graded duties: keys F3 0.35, A3 0.65, C4 1.0
(pressed), E4 0.80, G4 0.50, C5 0.20; buttons PLAY/STOP 1.0, ENV 0.55, GLO
0.25, SAVE 0.70, OCT- 0.35. Encoder angles 25, -20, 45, -40, 10, 75, -55;
MASTER 20 deg.

## 7. Input mapping

- **Controls 0..40**: `layout.json.controls[control]` gives `kind`, rect
  `x,y,w,h,rx`, centre, `hit_pad`, matrix `{row, col}` (PA5..PA8, 0..10) and
  LED descriptor. Hit test = point inside rect inflated by `hit_pad` (keys
  2.0, buttons 3.0 units). Feed the matrix `(row, col)`, not a semantic
  action: the firmware's key-scan table decides meaning.
- **Keys 14..40** are notes 0..26 (F3..G5) in chromatic order with exact
  matrix positions from `hardware.md`.
- **Encoders 0..6**: circular or vertical drag. One detent = one step:
  suggest 14 units vertical travel or 22 degrees circular travel per step.
  Emit quadrature transitions (A/B contacts) via the board's encoder model;
  the UI only accumulates its own pointer angle for drawing.
- **MASTER**: drag angle relative to knob centre, clockwise from 12 o'clock,
  clamped to -135..+135 deg -> ADC `round((deg + 135) / 270 * 1023)`.
- **Power switch**: hit rect (182,4,64,40), drag horizontally or click to
  toggle; off = left, on = right.
- **Multi-touch / chords**: hit test each pointer independently so chords
  such as OCT- + OCT+ (calibration / UBOOT) work.

## 8. Assets and regeneration

| File | What it is |
| --- | --- |
| `ui/panel.svg` | Self-contained original SVG, viewBox `0 0 1000 620`, idle/off state, screen placeholder (`lcd-placeholder`) |
| `ui/panel_active.svg` | Same panel, powered-on mockup: original sample LCD art (`screen-sample`), lit LEDs, pressed C4, rotated knobs, power LED on |
| `ui/panel.png`, `ui/panel_active.png` | 2000 x 1240 RGBA exports (2 px per unit) rendered from our SVGs with headless Chrome; transparent background |
| `ui/layout.json` | Coordinates, hit regions, matrix mapping, state numbers, SVG ids, uncertainties |
| `ui/palette.json` | Named palette and material notes |
| `ui/make_assets.py` | Regenerates the JSON and SVGs from constants in one place |

Regenerate SVGs/JSON: `python3 docs/emulator/ui/make_assets.py`. Re-render
PNGs (macOS, Google Chrome):

```sh
cd docs/emulator/ui
for n in panel panel_active; do
  "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
    --headless=new --disable-gpu --hide-scrollbars \
    --default-background-color=00000000 --force-device-scale-factor=2 \
    --window-size=1000,620 --screenshot="$PWD/$n.png" "file://$PWD/$n.svg"
done
```

SVG structure: layers `layer-ports`, `layer-body`, `layer-encoders`,
`layer-oct`, `layer-buttons`, `layer-keyboard`, `layer-screen`; control ids
`btn-<control>`, `key-<control>`, `enc-<index>`, `master`; LED ids
`led-<control>` (keys) and `led-btn-<control>` (buttons); `power-led`,
`power-switch-knob`, `lcd-region`, `lcd-placeholder`, `screen-sample`.

## 9. Reference uncertainties

1. **Button id order 2..13**: the wiki says the labelled-button ids follow
   each firmware's own table. We adopt row-major (`FX=2, SEL=3, ENV=4, LFO=5,
   EDIT=6, GLO=7, HOME=8, SAVE=9, ARP=10, SEQ=11, PLAY=12, REC=13`). The
   matrix `(row, col)` for each id is exact. Consequence: if a firmware's
   table orders buttons differently, feeding the provisional matrix position
   for a label would trigger a different physical switch than the label
   suggests. Keep this mapping in one place so it can be corrected.
2. **Encoder indices E0/E1/E6**: teardown confirms E2..E5 = KNOB1..4; which
   of SELECT/PRESETS/ALGORITHM are E0, E1, E6 is unconfirmed. Encoders are
   relative, so only the visual mapping of index to knob is affected.
3. **Top-edge port positions**: estimated from board photos; the front photo
   hides the edge. Order (power switch, USB-C, MIDI, phones) is from the
   teardown; exact x offsets are ±20 units.
4. **Exact dimensions in millimetres** are not published; all proportions
   are photo-derived. The body aspect 1.695 matches the front photo (1.70).
5. **Speaker grille**: none on the front; the speaker is internal in the rear
   shell (~28 mm, behind the left side as seen from the back).
6. **Key travel** (1.6 units) and button travel (1.4 units) are visual
   suggestions, not measured.
7. **Upper-key legends** OP1..OP6, PIT, GLO, MONO, POLY are generic function
   words moulded on the real keycaps; the 11th upper key is blank. If a
   trademark concern ever arose, these can be blanked in `make_assets.py`
   without touching geometry.

## 10. No-copy / legal checklist for the art

- [x] No M-VAVE logo, wordmark, badge, icon or stylised "FM-1" appears in any
      asset. The strings "FM-1" and "M-VAVE" do not appear in the SVGs.
- [x] No product photograph, traced bitmap or sampled pixel data is embedded;
      PNGs are rasterisations of our own SVGs generated by `make_assets.py`.
- [x] Wiki photos were viewed only to read proportions and port order and are
      not committed in this repo (`ui/` contains only script-generated SVG,
      PNG, JSON).
- [x] No stock firmware UI, screenshot, icon, font file or manual artwork is
      copied. The "FM SYNTH" screen in `panel_active.svg` is original sample
      art drawn in this file's own primitives and labelled "SAMPLE UI".
- [x] Text uses a generic system font stack (Helvetica Neue / Helvetica /
      Arial), no embedded or copied font data.
- [x] Printed words are functional control names only (OCT-, OCT+, FX, SEL,
      ENV, LFO, EDIT, GLO, HOME, SAVE, ARP, SEQ, PLAY/STOP, REC, MASTER,
      SELECT, PRESETS, ALGORITHM, KNOB1..4, OP1..6, PIT, GLO, MONO, POLY),
      port labels POWER, USB-C, MIDI, PHONES, and our own screen text.
- [x] Layout and control arrangement are functional facts (not protectable
      expression); the visual rendering, shading, palette, icons, tick rings
      and sample UI are original.
- [x] Project licence is MIT; art files carry no third-party licence
      obligation. `THIRD_PARTY_NOTICES.md` needs no addition for these files.
- [x] Optional user skins stay user-supplied local files, never committed or
      shipped.

## 11. Implementation notes for the Blood `ui` window

**Rendering approach.** Prefer rebuilding the panel from `layout.json`
primitives (rounded rects, circles, lines, text) in Blood, transformed by
one scale matrix from design units to window pixels, so the panel is
resolution independent on HiDPI. `panel.svg` is the visual reference and the
fallback if the `ui` backend adds SVG/image loading; `panel.png` (2x) can be
used as a base skin where vector drawing is unavailable. Static geometry
(body, wells, labels, unlit controls) is invariant and can be cached as a
texture/display list per scale; redraw only the dynamic overlays (pressed
controls, hover stroke, LED glows, knob pointers, power LED, LCD).

**Draw order.** ports -> body/bevel/labels/power LED -> encoder ticks and
knobs -> OCT well/buttons -> button grid -> keyboard well/keys -> screen
glass -> LCD framebuffer -> glass gloss -> dynamic overlays (LED emissive,
hover, pressed). Keep the LCD inside the glass but above the dark glass
background, under the gloss.

**LCD inset.** The emulator produces a 240x240 RGB565 framebuffer. Upload or
copy it unchanged into a 240x240 texture and draw it at design rect
(288, 94, 176, 176) with nearest-neighbour sampling. At window scale `s`,
the LCD covers `176*s` device pixels; to keep LCD pixels crisp choose
`s = n * 240 / 176` (n = integer LCD pixel scale): n=1 gives a 1364 x 846
window with a 240 px LCD; n=3 gives ~4091 x 2536 device px (2045 x 1268
logical at 2x Retina) with a 720 px LCD. On resize, fit
`s_fit = min(win_w/1000, win_h/620)`, letterbox centred, and snap to the
nearest allowed `n*240/176` within a small tolerance if crisp LCD is
wanted; otherwise use `s_fit` with nearest sampling. Never smooth or tint
the LCD buffer in the panel. Backlight (PA2) gates display: when off, fill
the LCD rect with `#05070b` and skip the frame.

**Input.** Convert pointer `(px, py)` to units `((px - ox)/s, (py - oy)/s)`
where `(ox, oy)` is the letterbox origin. Hit test in this order: power
switch; encoders/MASTER (distance <= hit_r); buttons (rect inflated by
`hit_pad`); keys (rect inflated by `hit_pad`). Map each hit to its matrix
`(row, col)` and update the board's switch state / ADC / encoder model;
never map clicks directly to notes or MIDI. Support multi-pointer state so
chords work. Keyboard shortcuts and gamepad map to the same control ids.
Hit-test constants for headless tests: `controls.length == 41`, keys 14..40
chromatic F3..G5, matrix table in `layout.json`, encoder hit radius 32,
MASTER 37, body aspect 1000/590.

**LED brightness overlay.** The board model gives per-control duty in 0..1
from column multiplexing. For keys, draw the lit slot only when `d > 0`
using the mix/glow formulas in section 6; for buttons draw the emissive
legend with duty-scaled opacity and blur; power LED follows power state.
Do not animate fakes: if duty is 0, the LED is unlit. Updates can be batched
per frame from the board's LED accumulator.

**Power and screen states.** Power off darkens screen, LEDs, and power LED
and slides the switch left. Power on reverses it. Keep backlight independent
(PA2) so a powered unit with backlight off still shows LEDs.

**Milestones.**

| Milestone | Use of this design |
| --- | --- |
| U0 | This document, `layout.json`, `palette.json`, SVG/PNG mockups; Steve approves the close-illustration direction |
| U1 | Window shell: draw body, glass and LCD rect only (no controls needed); nearest-neighbour 240x240 LCD from a loaded `.fwsc`; `s` math and letterboxing implemented; compare screenshot to the glass/LCD placement here |
| U2 | Full panel skin from `layout.json`: 27 keys, 14 buttons, OCT pair, 7 encoders, MASTER, power switch; hit regions and matrix/ADC/encoder feeding; LED duty overlays; hover/pressed states; headless hit tests on all 41 controls + 8 rotary + power |
| U3 | No art change needed; optional USB/MIDI activity hints on ports must remain UI-level and never alter emulation. Audio/MIDI events stay cycle-stamped as planned |
| U4 | Debug overlays draw above the panel, leaving panel art untouched; screen capture can export the LCD only (240x240) or the composed panel; status bar sits outside or over the top strip without shifting panel geometry |
| U5 | HiDPI: snap `s` to integer LCD scale, cache static layer per scale, optional user skin file replaces art at runtime, golden-image tests against `panel.png`/`panel_active.png` at 2x, checklist in section 10 re-run before release |

**Testing hooks.** Headless: JSON schema/consistency check (41 controls,
27 keys, 14 buttons, 7 encoders, all matrix entries unique and matching
`hardware.md`), hit tests at 1x/2x/3x (including boundaries and registered
keys/buttons), LED duty -> colour/opacity mapping, MASTER angle -> ADC
endpoints, encoder step direction. Visual: golden renders of `panel.svg`
and `panel_active.svg` at 2x; compare against committed PNGs; confirm no
`<image>` element, no external URL and no brand strings in the SVGs.
