#!/usr/bin/env python3
"""Generate the original FM-1 window panel assets.

Outputs (all in this directory):
  panel.svg         idle front panel (original vector art, screen placeholder)
  panel_active.svg  powered-on mockup with sample screen art and lit LEDs
  layout.json       machine-readable geometry, hit regions, matrix mapping
  palette.json      palette / material colours

This script is original work for the blood-fm1 project (MIT). Numbers come
from public hardware facts (240x240 LCD, 27 keys F3..G5, 14 buttons, 7
encoders, MASTER pot, top-edge ports) and proportions read off the community
wiki's front photo. No photo, logo, wordmark, font or third-party graphic is
embedded or traced. Run: python3 make_assets.py
"""
import json
import math
import os

HERE = os.path.dirname(os.path.abspath(__file__))

# ---------------------------------------------------------------- design space
W, H = 1000, 620
BODY = dict(x=0, y=24, w=1000, h=590, rx=32)
GLASS = dict(x=258, y=62, w=236, h=240, rx=26)
LCD = dict(x=288, y=94, w=176, h=176)
LCD_PX = (240, 240)

# ---------------------------------------------------------------- palette
P = {
    # shell
    "body_top": "#eef1f4", "body_mid": "#dadfe5", "body_low": "#c6cdd6",
    "body_edge": "#98a2ad", "body_shadow": "#1a2230",
    "label": "#2e3641", "bevel_label": "#7c8794",
    "well_top": "#171d27", "well_bottom": "#2a3240", "well_edge": "#0f131a",
    "well_rivet": "#12161d",
    # keys
    "key_top": "#3d4758", "key_mid": "#2f3847", "key_low": "#242c39",
    "key_press_top": "#2a323f", "key_press_low": "#1b212b",
    "key_edge": "#131820", "key_legend": "#74808f",
    "key_led_off": "#465062", "key_led_on": "#fff6e6", "key_led_glow": "#ffe9c4",
    # buttons
    "btn_top": "#3a424f", "btn_mid": "#2b323d", "btn_low": "#202630",
    "btn_press_top": "#262c36", "btn_press_low": "#171c24",
    "btn_edge": "#151a21", "btn_legend": "#c6ced8",
    "btn_legend_green": "#4fbf8a", "btn_legend_red": "#e06a76",
    "btn_glow_green": "#5cffa8", "btn_glow_red": "#ff5f6f",
    "btn_glow_white": "#fff2dc",
    # knobs
    "knob_hi": "#545c68", "knob_mid": "#353b45", "knob_low": "#191c22",
    "knob_cap_hi": "#3f4652", "knob_cap_low": "#242930",
    "knob_rib": "#13161b", "knob_pointer": "#eef2f6",
    "tick": "#9aa4b0",
    # screen
    "glass_tl": "#1c2430", "glass_mid": "#0b0f15", "glass_br": "#04060a",
    "glass_edge": "#1a2029", "glass_gloss": "#ffffff",
    "lcd_off": "#05070b", "lcd_placeholder_text": "#2f3945",
    "lcd_placeholder_sub": "#232c36",
    # top edge ports
    "port_metal_hi": "#f4f6f8", "port_metal_mid": "#c2c9d2", "port_metal_low": "#8f98a3",
    "port_dark": "#14181e", "port_hole": "#080a0d", "port_ring": "#9aa3ad",
    "power_led_off": "#36423c", "power_led_on": "#57f08c",
    # interaction (ui overlays, suggested)
    "hover": "#59b8ff", "pressed_shade": "#000000",
    # sample screen art (original, for panel_active.svg only)
    "s_bg": "#0a1220", "s_panel": "#111e33", "s_panel_edge": "#22395a",
    "s_header": "#d8e6f5", "s_muted": "#6f8aa8", "s_text": "#e6f1fb",
    "s_cyan": "#66d9ff", "s_mint": "#6ef0c0", "s_amber": "#ffc266",
    "s_coral": "#ff7a8a", "s_violet": "#b9a2ff",
}

# ---------------------------------------------------------------- matrix facts
# hardware.md: rows PA5..PA8, columns 0..10; value is control number, -1 none.
MATRIX = {
    "PA5": [5, 11, 4, 10, 3, 9, 2, 8, -1, -1, -1],
    "PA6": [34, 35, 36, 37, 38, 40, 39, 13, 7, 6, 12],
    "PA7": [23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33],
    "PA8": [0, 1, 15, 14, 17, 16, 19, 18, 20, 21, 22],
}
ID_TO_MATRIX = {}
for row, cols in MATRIX.items():
    for col, cid in enumerate(cols):
        if cid >= 0:
            ID_TO_MATRIX[cid] = {"row": row, "col": col}


def mat(cid):
    return dict(ID_TO_MATRIX[cid])


# ---------------------------------------------------------------- buttons
BUTTONS = [
    # id, label lines, group, cx, cy, w, h, rx, led colour, legend printed colour
    dict(id=0, lines=["OCT\u2212"], group="oct", cx=93, cy=302, w=56, h=32, rx=7,
         led="white", printed="btn_legend", label="OCT-"),
    dict(id=1, lines=["OCT+"], group="oct", cx=175, cy=302, w=56, h=32, rx=7,
         led="white", printed="btn_legend", label="OCT+"),
]
GRID_COLS = [569.0 + 65.4 * i for i in range(6)]
GRID_ROWS = [222.0, 286.0]
GRID = [
    [("FX", 2), ("SEL", 3), ("ENV", 4), ("LFO", 5), ("EDIT", 6), ("GLO", 7)],
    [("HOME", 8), ("SAVE", 9), ("ARP", 10), ("SEQ", 11), ("PLAY\nSTOP", 12), ("REC", 13)],
]
for r, row in enumerate(GRID):
    for c, (label, cid) in enumerate(row):
        lines = label.split("\n")
        if cid == 12:
            led, printed = "green", "btn_legend_green"
        elif cid == 13:
            led, printed = "red", "btn_legend_red"
        else:
            led, printed = "white", "btn_legend"
        BUTTONS.append(dict(id=cid, lines=lines, group="grid", cx=GRID_COLS[c],
                            cy=GRID_ROWS[r], w=54, h=48, rx=8, led=led,
                            printed=printed, label=label.replace("\n", "/")))
BUTTONS.sort(key=lambda b: b["id"])

OCT_WELL = dict(x=61, y=278, w=146, h=46, rx=9)
GRID_WELL = dict(x=530, y=187, w=404, h=138, rx=14)
KBD_WELL = dict(x=37, y=363, w=929, h=217, rx=24)

# ---------------------------------------------------------------- keys
NOTE_NAMES = ["F3", "F#3", "G3", "G#3", "A3", "A#3", "B3", "C4", "C#4", "D4",
              "D#4", "E4", "F4", "F#4", "G4", "G#4", "A4", "A#4", "B4", "C5",
              "C#5", "D5", "D#5", "E5", "F5", "F#5", "G5"]
WHITE_SLOT = {}
wi = 0
for i, n in enumerate(NOTE_NAMES):
    if "#" not in n:
        WHITE_SLOT[i] = float(wi)
        wi += 1
# black keys sit on the half slot between neighbouring whites
BLACK_SLOT = {}
for i, n in enumerate(NOTE_NAMES):
    if "#" in n:
        BLACK_SLOT[i] = WHITE_SLOT[i - 1] + 0.5
assert len(WHITE_SLOT) == 16 and len(BLACK_SLOT) == 11

UPPER_LEGENDS = {0.5: "OP1", 1.5: "OP2", 2.5: "OP3", 4.5: "OP4", 5.5: "OP5",
                 7.5: "OP6", 8.5: "PIT", 9.5: "GLO", 11.5: "MONO",
                 12.5: "POLY", 14.5: None}

LOWER_Y, UPPER_Y = 522.0, 423.0
KEY_W, LOWER_H, UPPER_H, KEY_RX = 44.0, 84.0, 88.0, 21.0
X0, XSTEP = 71.0, 57.3


def slot_x(slot):
    return round(X0 + XSTEP * slot, 2)


KEYS = []
for i, name in enumerate(NOTE_NAMES):
    cid = 14 + i
    if i in WHITE_SLOT:
        row, slot = "lower", WHITE_SLOT[i]
        cy, h = LOWER_Y, LOWER_H
        legend = None
    else:
        row, slot = "upper", BLACK_SLOT[i]
        cy, h = UPPER_Y, UPPER_H
        legend = UPPER_LEGENDS[slot]
    cx = slot_x(slot)
    KEYS.append(dict(control=cid, note=i, name=name, row=row, slot=slot,
                     cx=cx, cy=cy, w=KEY_W, h=h, rx=KEY_RX,
                     rect=[round(cx - KEY_W / 2, 2), round(cy - h / 2, 2), KEY_W, h],
                     led=dict(cx=cx, cy=cy - 6.0, w=6.5, h=34.0, rx=3.25,
                              color="warm_white"),
                     legend=legend, matrix=mat(cid)))
assert len(KEYS) == 27

# ---------------------------------------------------------------- encoders / pot
ENCODERS = [
    dict(index=0, label="SELECT", cx=177, cy=108, r=24, hit_r=32,
         pointer_deg=-30, name_confirmed=False),
    dict(index=1, label="PRESETS", cx=69, cy=214, r=24, hit_r=32,
         pointer_deg=40, name_confirmed=False),
    dict(index=2, label="KNOB1", cx=564, cy=108, r=24, hit_r=32,
         pointer_deg=-15, name_confirmed=True),
    dict(index=3, label="KNOB2", cx=679, cy=108, r=24, hit_r=32,
         pointer_deg=60, name_confirmed=True),
    dict(index=4, label="KNOB3", cx=794, cy=108, r=24, hit_r=32,
         pointer_deg=-70, name_confirmed=True),
    dict(index=5, label="KNOB4", cx=909, cy=108, r=24, hit_r=32,
         pointer_deg=20, name_confirmed=True),
    dict(index=6, label="ALGORITHM", cx=177, cy=214, r=24, hit_r=32,
         pointer_deg=100, name_confirmed=False),
]
MASTER = dict(label="MASTER", cx=68, cy=108, r=27, hit_r=37, adc_bits=10,
              pointer_deg=-60, min_deg=-135, max_deg=135)

# ---------------------------------------------------------------- top edge ports
PORTS = dict(
    power_switch=dict(x=186, y=9, w=56, h=17, slider_w=24, travel=24, cx=214,
                      states=["off", "on"]),
    power_led=dict(cx=170, cy=34, r=4.2),
    usb_c=dict(cx=304, cy=17, w=40, h=12),
    midi_trs=dict(cx=456, cy=19, r=8.5),
    phones=dict(cx=532, cy=19, r=8.5),
)
BEVEL_LABELS = [("POWER", 214), ("USB-C", 304), ("MIDI", 456), ("PHONES", 532)]


# ================================================================ SVG helpers
def esc(s):
    return (s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;"))


def mix(c1, c2, t):
    t = max(0.0, min(1.0, t))
    a = [int(c1[i:i + 2], 16) for i in (1, 3, 5)]
    b = [int(c2[i:i + 2], 16) for i in (1, 3, 5)]
    return "#%02x%02x%02x" % tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))


def text(x, y, s, size=10, fill=P["label"], weight=600, anchor="middle",
         spacing=1.2, family="'Helvetica Neue', Helvetica, Arial, sans-serif",
         extra=""):
    return (f'<text x="{x}" y="{y}" font-family="{family}" font-size="{size}" '
            f'font-weight="{weight}" fill="{fill}" text-anchor="{anchor}" '
            f'letter-spacing="{spacing}" {extra}>{esc(s)}</text>')


DEFS = f"""
<defs>
  <linearGradient id="bodyGrad" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="{P['body_top']}"/>
    <stop offset="0.12" stop-color="{P['body_mid']}"/>
    <stop offset="0.78" stop-color="{P['body_low']}"/>
    <stop offset="1" stop-color="#b7c0ca"/>
  </linearGradient>
  <linearGradient id="bevelGrad" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#ffffff" stop-opacity="0.9"/>
    <stop offset="1" stop-color="#ffffff" stop-opacity="0"/>
  </linearGradient>
  <linearGradient id="wellGrad" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="{P['well_top']}"/>
    <stop offset="1" stop-color="{P['well_bottom']}"/>
  </linearGradient>
  <linearGradient id="keyGrad" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="{P['key_top']}"/>
    <stop offset="0.55" stop-color="{P['key_mid']}"/>
    <stop offset="1" stop-color="{P['key_low']}"/>
  </linearGradient>
  <linearGradient id="keyGradPressed" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="{P['key_press_top']}"/>
    <stop offset="1" stop-color="{P['key_press_low']}"/>
  </linearGradient>
  <linearGradient id="btnGrad" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="{P['btn_top']}"/>
    <stop offset="0.55" stop-color="{P['btn_mid']}"/>
    <stop offset="1" stop-color="{P['btn_low']}"/>
  </linearGradient>
  <linearGradient id="btnGradPressed" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="{P['btn_press_top']}"/>
    <stop offset="1" stop-color="{P['btn_press_low']}"/>
  </linearGradient>
  <radialGradient id="knobGrad" cx="0.34" cy="0.28" r="0.85">
    <stop offset="0" stop-color="{P['knob_hi']}"/>
    <stop offset="0.5" stop-color="{P['knob_mid']}"/>
    <stop offset="1" stop-color="{P['knob_low']}"/>
  </radialGradient>
  <radialGradient id="knobCapGrad" cx="0.38" cy="0.32" r="0.85">
    <stop offset="0" stop-color="{P['knob_cap_hi']}"/>
    <stop offset="1" stop-color="{P['knob_cap_low']}"/>
  </radialGradient>
  <linearGradient id="glassGrad" x1="0" y1="0" x2="1" y2="1">
    <stop offset="0" stop-color="{P['glass_tl']}"/>
    <stop offset="0.28" stop-color="{P['glass_mid']}"/>
    <stop offset="1" stop-color="{P['glass_br']}"/>
  </linearGradient>
  <linearGradient id="metalGrad" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="{P['port_metal_hi']}"/>
    <stop offset="0.55" stop-color="{P['port_metal_mid']}"/>
    <stop offset="1" stop-color="{P['port_metal_low']}"/>
  </linearGradient>
  <linearGradient id="jackGrad" x1="0" y1="0" x2="1" y2="1">
    <stop offset="0" stop-color="#454d59"/>
    <stop offset="1" stop-color="{P['port_dark']}"/>
  </linearGradient>
  <filter id="bodyShadow" x="-5%" y="-8%" width="110%" height="122%">
    <feDropShadow dx="0" dy="5" stdDeviation="7" flood-color="{P['body_shadow']}" flood-opacity="0.30"/>
  </filter>
  <filter id="glassShadow" x="-10%" y="-10%" width="120%" height="124%">
    <feDropShadow dx="0" dy="2" stdDeviation="2.5" flood-color="#3a4450" flood-opacity="0.45"/>
  </filter>
  <filter id="ledGlow" x="-120%" y="-40%" width="340%" height="180%">
    <feGaussianBlur stdDeviation="3.4" result="b"/>
    <feMerge><feMergeNode in="b"/><feMergeNode in="b"/><feMergeNode in="SourceGraphic"/></feMerge>
  </filter>
  <filter id="ledGlowSoft" x="-120%" y="-40%" width="340%" height="180%">
    <feGaussianBlur stdDeviation="1.8" result="b"/>
    <feMerge><feMergeNode in="b"/><feMergeNode in="SourceGraphic"/></feMerge>
  </filter>
  <filter id="btnGlow" x="-40%" y="-60%" width="180%" height="220%">
    <feGaussianBlur stdDeviation="2.4" result="b"/>
    <feMerge><feMergeNode in="b"/><feMergeNode in="b"/><feMergeNode in="SourceGraphic"/></feMerge>
  </filter>
  <filter id="powerGlow" x="-250%" y="-250%" width="600%" height="600%">
    <feGaussianBlur stdDeviation="3.6" result="b"/>
    <feMerge><feMergeNode in="b"/><feMergeNode in="b"/><feMergeNode in="SourceGraphic"/></feMerge>
  </filter>
  <clipPath id="bodyClip"><rect x="{BODY['x']}" y="{BODY['y']}" width="{BODY['w']}" height="{BODY['h']}" rx="{BODY['rx']}"/></clipPath>
  <clipPath id="glassClip"><rect x="{GLASS['x']}" y="{GLASS['y']}" width="{GLASS['w']}" height="{GLASS['h']}" rx="{GLASS['rx']}"/></clipPath>
  <clipPath id="lcdClip"><rect x="{LCD['x']}" y="{LCD['y']}" width="{LCD['w']}" height="{LCD['h']}"/></clipPath>
</defs>
"""


def ports_svg(active):
    p = PORTS
    sw = p["power_switch"]
    knob_x = sw["x"] + 4 + (sw["travel"] if active else 0)  # off left, on right
    out = ['<g id="layer-ports">']
    # power slide switch base + slider (top edge, protrudes above body)
    out.append(f'<rect x="{sw["x"]}" y="10" width="{sw["w"]}" height="17" rx="4" '
               f'fill="#5f6975" stroke="#3f4751" stroke-width="1"/>')
    out.append(f'<rect x="{sw["x"] + 4}" y="13" width="{sw["w"] - 8}" height="7" rx="3.5" fill="{P["port_hole"]}"/>')
    out.append(f'<g id="power-switch-knob">'
               f'<rect x="{knob_x}" y="7.5" width="{sw["slider_w"]}" height="17" rx="3.5" '
               f'fill="url(#metalGrad)" stroke="#6b7480" stroke-width="1"/>'
               f'<line x1="{knob_x + 8}" y1="11" x2="{knob_x + 8}" y2="21" stroke="#7c8591" stroke-width="1"/>'
               f'<line x1="{knob_x + 12}" y1="11" x2="{knob_x + 12}" y2="21" stroke="#7c8591" stroke-width="1"/>'
               f'<line x1="{knob_x + 16}" y1="11" x2="{knob_x + 16}" y2="21" stroke="#7c8591" stroke-width="1"/>'
               '</g>')
    # USB-C
    u = p["usb_c"]
    out.append(f'<rect x="{u["cx"] - u["w"] / 2}" y="{u["cy"] - u["h"] / 2}" width="{u["w"]}" height="{u["h"]}" rx="6" '
               f'fill="url(#metalGrad)" stroke="#6d7682" stroke-width="1"/>')
    out.append(f'<rect x="{u["cx"] - 15}" y="{u["cy"] - 3}" width="30" height="6" rx="3" fill="{P["port_hole"]}"/>')
    out.append(f'<rect x="{u["cx"] - 9}" y="{u["cy"] - 1}" width="18" height="2" rx="1" fill="#7d8b9a"/>')
    # 3.5 mm jacks (MIDI TRS, phones)
    for key in ("midi_trs", "phones"):
        j = p[key]
        out.append(f'<circle cx="{j["cx"]}" cy="{j["cy"]}" r="{j["r"]}" fill="url(#jackGrad)" stroke="{P["port_ring"]}" stroke-width="1.4"/>')
        out.append(f'<circle cx="{j["cx"]}" cy="{j["cy"]}" r="{j["r"] * 0.55:.2f}" fill="{P["port_hole"]}" stroke="#3b434f" stroke-width="0.8"/>')
    out.append('</g>')
    return "\n".join(out)


def body_svg(active):
    out = ['<g id="layer-body">']
    out.append(f'<rect x="{BODY["x"]}" y="{BODY["y"]}" width="{BODY["w"]}" height="{BODY["h"]}" rx="{BODY["rx"]}" '
               f'fill="url(#bodyGrad)" stroke="{P["body_edge"]}" stroke-width="1.6" filter="url(#bodyShadow)"/>')
    out.append('<g clip-path="url(#bodyClip)">')
    # top bevel
    out.append(f'<rect x="0" y="24" width="1000" height="24" fill="url(#bevelGrad)"/>')
    out.append(f'<line x1="26" y1="48.5" x2="974" y2="48.5" stroke="#ffffff" stroke-opacity="0.45" stroke-width="1"/>')
    # soft side/bottom shading
    out.append('<rect x="0" y="596" width="1000" height="18" fill="#8f99a5" opacity="0.35"/>')
    out.append('<rect x="0" y="24" width="10" height="590" fill="#ffffff" opacity="0.22"/>')
    out.append(f'<rect x="3" y="27" width="994" height="584" rx="29" fill="none" stroke="#ffffff" stroke-opacity="0.5" stroke-width="1.2"/>')
    out.append('</g>')
    # bevel labels for the top-edge ports
    for label, x in BEVEL_LABELS:
        out.append(text(x, 39.6, label, size=7.4, fill=P["bevel_label"], weight=700,
                        spacing=1.4))
    # power LED on the top bevel
    pl = PORTS["power_led"]
    if active:
        out.append(f'<g id="power-led" data-state="on">'
                   f'<circle cx="{pl["cx"]}" cy="{pl["cy"]}" r="{pl["r"] + 1.6}" fill="{P["power_led_on"]}" '
                   f'opacity="0.65" filter="url(#powerGlow)"/>'
                   f'<circle cx="{pl["cx"]}" cy="{pl["cy"]}" r="{pl["r"]}" fill="{P["power_led_on"]}" '
                   f'stroke="#1f5a38" stroke-width="0.8"/>'
                   f'<circle cx="{pl["cx"] - 1.2}" cy="{pl["cy"] - 1.3}" r="1.2" fill="#ffffff" opacity="0.75"/>'
                   '</g>')
    else:
        out.append(f'<g id="power-led" data-state="off">'
                   f'<circle cx="{pl["cx"]}" cy="{pl["cy"]}" r="{pl["r"]}" fill="{P["power_led_off"]}" '
                   f'stroke="#1c2521" stroke-width="0.9"/>'
                   f'<circle cx="{pl["cx"] - 1.2}" cy="{pl["cy"] - 1.3}" r="1.1" fill="#75827b" opacity="0.6"/>'
                   '</g>')
    out.append('</g>')
    return "\n".join(out)


def ticks_svg(cx, cy, r):
    out = []
    n = 12
    for i in range(n):
        a = math.radians(i * 30)
        x1 = cx + math.sin(a) * (r + 4.5)
        y1 = cy - math.cos(a) * (r + 4.5)
        x2 = cx + math.sin(a) * (r + 7.5)
        y2 = cy - math.cos(a) * (r + 7.5)
        out.append(f'<line x1="{x1:.2f}" y1="{y1:.2f}" x2="{x2:.2f}" y2="{y2:.2f}" '
                   f'stroke="{P["tick"]}" stroke-width="1.15" stroke-linecap="round"/>')
    return "".join(out)


def knob_svg(kind, cx, cy, r, deg, label=None):
    """Own-design ribbed encoder / pointer pot. 0 deg points up, clockwise."""
    ribs = 26 if kind == "encoder" else 30
    out = [f'<g transform="translate({cx},{cy})" filter="url(#bodyShadow)" opacity="0.9">'
           f'<circle cx="0" cy="1.5" r="{r}" fill="#6f7985"/></g>',
           f'<g transform="translate({cx},{cy})">']
    out.append(f'<circle r="{r}" fill="url(#knobGrad)" stroke="#101317" stroke-width="1.2"/>')
    # knurled ribs around the rim
    inner = r * 0.72
    outer = r * 0.985
    for i in range(ribs):
        a = 2 * math.pi * i / ribs
        x1, y1 = math.sin(a) * inner, -math.cos(a) * inner
        x2, y2 = math.sin(a) * outer, -math.cos(a) * outer
        out.append(f'<line x1="{x1:.2f}" y1="{y1:.2f}" x2="{x2:.2f}" y2="{y2:.2f}" '
                   f'stroke="{P["knob_rib"]}" stroke-width="{1.0 if kind == "encoder" else 1.15}" opacity="0.62"/>')
    out.append(f'<circle r="{r * 0.66:.2f}" fill="url(#knobCapGrad)" stroke="#12151a" stroke-width="1.0"/>')
    if kind == "encoder":
        out.append(f'<circle r="{r * 0.66 - 1.6:.2f}" fill="none" stroke="#ffffff" stroke-opacity="0.10" stroke-width="0.8"/>')
        # pointer: short white bar across the top cap edge
        out.append(f'<g transform="rotate({deg})">'
                   f'<rect x="-1.6" y="{-r * 0.94:.2f}" width="3.2" height="{r * 0.46:.2f}" rx="1.6" fill="{P["knob_pointer"]}"/>'
                   '</g>')
        out.append(f'<circle r="2.1" fill="#181b20" stroke="#0d0f12" stroke-width="0.6"/>')
    else:
        out.append(f'<circle r="{r * 0.66 - 1.8:.2f}" fill="none" stroke="#ffffff" stroke-opacity="0.10" stroke-width="1"/>')
        out.append(f'<g transform="rotate({deg})">'
                   f'<rect x="-2.0" y="{-r * 0.98:.2f}" width="4.0" height="{r * 0.62:.2f}" rx="2.0" fill="{P["knob_pointer"]}"/>'
                   f'<circle cx="0" cy="{-r * 0.78:.2f}" r="1.0" fill="#2a3038"/>'
                   '</g>')
        out.append(f'<circle r="2.6" fill="#181b20" stroke="#0d0f12" stroke-width="0.6"/>')
    out.append('</g>')
    return "".join(out)


def encoders_svg(angles):
    out = ['<g id="layer-encoders">']
    # labels
    for e in ENCODERS:
        ly = 72 if e["cy"] < 150 else 178
        out.append(text(e["cx"], ly, e["label"], size=10.5, fill=P["label"], weight=700,
                        spacing=1.5))
    out.append(text(MASTER["cx"], 72, MASTER["label"], size=10.5, fill=P["label"],
                    weight=700, spacing=1.5))
    # tick rings (own design: faint printed index ticks)
    for e in ENCODERS:
        out.append(f'<g id="ticks-enc-{e["index"]}">{ticks_svg(e["cx"], e["cy"], e["r"])}</g>')
    out.append(f'<g id="ticks-master">{ticks_svg(MASTER["cx"], MASTER["cy"], MASTER["r"])}</g>')
    # master pot
    out.append(f'<g id="master" data-control="master" data-kind="pot">'
               + knob_svg("master", MASTER["cx"], MASTER["cy"], MASTER["r"], angles["master"])
               + '</g>')
    for e in ENCODERS:
        out.append(f'<g id="enc-{e["index"]}" data-control="enc-{e["index"]}" data-kind="encoder">'
                   + knob_svg("encoder", e["cx"], e["cy"], e["r"], angles[e["index"]])
                   + '</g>')
    out.append('</g>')
    return "\n".join(out)


def button_svg(b, active_duty, pressed=False):
    cx, cy, w, h, rx = b["cx"], b["cy"], b["w"], b["h"], b["rx"]
    x, y = cx - w / 2, cy - h / 2
    dy = 1.4 if pressed else 0.0
    grad = "btnGradPressed" if pressed else "btnGrad"
    out = [f'<g id="btn-{b["id"]}" data-control="{b["id"]}" data-kind="button" data-label="{esc(b["label"])}">']
    # well shadow / base
    out.append(f'<rect x="{x + 1.5:.2f}" y="{y + 3:.2f}" width="{w}" height="{h}" rx="{rx}" fill="#0d1117" opacity="0.85"/>')
    out.append(f'<g transform="translate(0,{dy})">')
    out.append(f'<rect x="{x:.2f}" y="{y:.2f}" width="{w}" height="{h}" rx="{rx}" fill="url(#{grad})" '
               f'stroke="{P["btn_edge"]}" stroke-width="1.1"/>')
    out.append(f'<rect x="{x + 1.4:.2f}" y="{y + 1.4:.2f}" width="{w - 2.8:.2f}" height="{h - 2.8:.2f}" rx="{rx - 1.2:.2f}" '
               f'fill="none" stroke="#ffffff" stroke-opacity="{0.04 if pressed else 0.10}" stroke-width="1"/>')
    # legend
    col = P[b["printed"]]
    n = len(b["lines"])
    if n == 1:
        ty = cy + 4.0
        out.append(text(cx, ty, b["lines"][0], size=11.5 if b["group"] == "grid" else 11.0,
                        fill=col, weight=700, spacing=1.0))
    else:
        out.append(text(cx, cy - 1.5, b["lines"][0], size=9.5, fill=col, weight=700, spacing=0.8))
        out.append(text(cx, cy + 10.0, b["lines"][1], size=9.5, fill=col, weight=700, spacing=0.8))
    out.append('</g>')
    # emissive LED state: button LED backlights the legend (hardware LED is under the cap)
    if active_duty > 0:
        glow_col = {"white": P["btn_glow_white"], "green": P["btn_glow_green"],
                    "red": P["btn_glow_red"]}[b["led"]]
        out.append(f'<g id="led-btn-{b["id"]}" opacity="{active_duty:.2f}">')
        out.append(f'<rect x="{x + 2:.2f}" y="{y + 2 + dy:.2f}" width="{w - 4:.2f}" height="{h - 4:.2f}" rx="{rx - 1.5:.2f}" '
                   f'fill="{glow_col}" opacity="0.14" filter="url(#ledGlowSoft)"/>')
        out.append('<g filter="url(#btnGlow)">')
        if n == 1:
            out.append(text(cx, cy + 4.0 + dy, b["lines"][0], size=11.5 if b["group"] == "grid" else 11.0,
                            fill=glow_col, weight=700, spacing=1.0))
        else:
            out.append(text(cx, cy - 1.5 + dy, b["lines"][0], size=9.5, fill=glow_col, weight=700, spacing=0.8))
            out.append(text(cx, cy + 10.0 + dy, b["lines"][1], size=9.5, fill=glow_col, weight=700, spacing=0.8))
        out.append('</g></g>')
    out.append('</g>')
    return "".join(out)


def oct_svg(active_duty):
    out = ['<g id="layer-oct">']
    w = OCT_WELL
    out.append(f'<rect x="{w["x"]}" y="{w["y"]}" width="{w["w"]}" height="{w["h"]}" rx="{w["rx"]}" '
               f'fill="url(#wellGrad)" stroke="{P["well_edge"]}" stroke-width="1.4"/>')
    out.append(f'<rect x="{w["x"] + 1.5}" y="{w["y"] + 1.5}" width="{w["w"] - 3}" height="{w["h"] - 3}" rx="{w["rx"] - 1.5}" '
               f'fill="none" stroke="#ffffff" stroke-opacity="0.06" stroke-width="1"/>')
    for b in BUTTONS:
        if b["group"] == "oct":
            out.append(button_svg(b, active_duty.get(b["id"], 0.0),
                                  pressed=(b["id"] in active_duty.get("pressed", set()))))
    out.append('</g>')
    return "\n".join(out)


def grid_svg(active_duty):
    out = ['<g id="layer-buttons">']
    w = GRID_WELL
    out.append(f'<rect x="{w["x"]}" y="{w["y"]}" width="{w["w"]}" height="{w["h"]}" rx="{w["rx"]}" '
               f'fill="url(#wellGrad)" stroke="{P["well_edge"]}" stroke-width="1.4"/>')
    out.append(f'<rect x="{w["x"] + 1.5}" y="{w["y"] + 1.5}" width="{w["w"] - 3}" height="{w["h"] - 3}" rx="{w["rx"] - 1.5}" '
               f'fill="none" stroke="#ffffff" stroke-opacity="0.06" stroke-width="1"/>')
    for b in BUTTONS:
        if b["group"] == "grid":
            out.append(button_svg(b, active_duty.get(b["id"], 0.0),
                                  pressed=(b["id"] in active_duty.get("pressed", set()))))
    out.append('</g>')
    return "\n".join(out)


def key_svg(k, duty=0.0, pressed=False):
    cx, cy, w, h, rx = k["cx"], k["cy"], k["w"], k["h"], k["rx"]
    x, y = cx - w / 2, cy - h / 2
    dy = 1.6 if pressed else 0.0
    grad = "keyGradPressed" if pressed else "keyGrad"
    out = [f'<g id="key-{k["control"]}" data-control="{k["control"]}" data-kind="key" '
           f'data-note="{k["name"]}" data-row="{k["row"]}">']
    # key well shadow / lower side wall
    out.append(f'<rect x="{x:.2f}" y="{y + 3.2:.2f}" width="{w}" height="{h}" rx="{rx}" fill="{P["key_edge"]}"/>')
    out.append(f'<g transform="translate(0,{dy})">')
    out.append(f'<rect x="{x:.2f}" y="{y:.2f}" width="{w}" height="{h}" rx="{rx}" fill="url(#{grad})" '
               f'stroke="{P["key_edge"]}" stroke-width="1.2"/>')
    out.append(f'<rect x="{x + 1.6:.2f}" y="{y + 1.6:.2f}" width="{w - 3.2:.2f}" height="{h - 3.2:.2f}" rx="{rx - 1.6:.2f}" '
               f'fill="none" stroke="#ffffff" stroke-opacity="{0.04 if pressed else 0.10}" stroke-width="1"/>')
    # LED window slot (unlit base)
    lx, ly = k["led"]["cx"] - k["led"]["w"] / 2, k["led"]["cy"] - k["led"]["h"] / 2
    lw, lh, lrx = k["led"]["w"], k["led"]["h"], k["led"]["rx"]
    out.append(f'<rect x="{lx:.2f}" y="{ly:.2f}" width="{lw}" height="{lh}" rx="{lrx}" fill="{P["key_led_off"]}" '
               f'stroke="#171d27" stroke-width="0.9"/>')
    out.append(f'<rect x="{lx + 1.3:.2f}" y="{ly + 2:.2f}" width="1.1" height="{lh - 4:.2f}" rx="0.55" fill="#ffffff" opacity="0.10"/>')
    # molded keycap legend (upper row only; generic function names from the unit)
    if k["legend"]:
        out.append(text(cx, cy + 32.0, k["legend"], size=8.4, fill=P["key_legend"],
                        weight=700, spacing=0.6))
    out.append('</g>')
    if duty > 0:
        fill = mix(P["key_led_off"], P["key_led_on"], 0.25 + 0.75 * duty)
        out.append(f'<g id="led-{k["control"]}" opacity="{0.35 + 0.65 * duty:.2f}" transform="translate(0,{dy})">')
        out.append(f'<rect x="{lx:.2f}" y="{ly:.2f}" width="{lw}" height="{lh}" rx="{lrx}" '
                   f'fill="{P["key_led_glow"]}" opacity="{0.55 + 0.45 * duty:.2f}" filter="url(#ledGlow)"/>')
        out.append(f'<rect x="{lx:.2f}" y="{ly:.2f}" width="{lw}" height="{lh}" rx="{lrx}" fill="{fill}"/>')
        out.append(f'<rect x="{lx + 1.6:.2f}" y="{ly + 2.5:.2f}" width="1.2" height="{lh - 5:.2f}" rx="0.6" fill="#ffffff" opacity="0.7"/>')
        out.append('</g>')
    out.append('</g>')
    return "".join(out)


def keyboard_svg(duties, pressed_ids):
    out = ['<g id="layer-keyboard">']
    w = KBD_WELL
    out.append(f'<rect x="{w["x"]}" y="{w["y"]}" width="{w["w"]}" height="{w["h"]}" rx="{w["rx"]}" '
               f'fill="url(#wellGrad)" stroke="{P["well_edge"]}" stroke-width="1.4"/>')
    out.append(f'<rect x="{w["x"] + 1.6}" y="{w["y"] + 1.6}" width="{w["w"] - 3.2}" height="{w["h"] - 3.2}" rx="{w["rx"] - 1.6}" '
               f'fill="none" stroke="#ffffff" stroke-opacity="0.06" stroke-width="1"/>')
    # small moulded rivet dots in the gap between rows (own decorative detail)
    for rx_ in (326, 500, 680, 852):
        out.append(f'<circle cx="{rx_}" cy="474" r="2.3" fill="{P["well_rivet"]}"/>')
        out.append(f'<circle cx="{rx_}" cy="473.2" r="0.8" fill="#3a4454" opacity="0.7"/>')
    # lower (white-key) row first, then upper row so it sits above visually
    for k in KEYS:
        if k["row"] == "lower":
            out.append(key_svg(k, duties.get(k["control"], 0.0), k["control"] in pressed_ids))
    for k in KEYS:
        if k["row"] == "upper":
            out.append(key_svg(k, duties.get(k["control"], 0.0), k["control"] in pressed_ids))
    out.append('</g>')
    return "\n".join(out)


def sample_screen_svg():
    """Original sample UI drawn inside the 176x176 LCD rect (local 0..176)."""
    def T(x, y, s, size=5.5, fill=P["s_muted"], weight=600, anchor="start", sp=0.8):
        return (f'<text x="{x}" y="{y}" font-family="\'Helvetica Neue\', Helvetica, Arial, sans-serif" '
                f'font-size="{size}" font-weight="{weight}" fill="{fill}" text-anchor="{anchor}" '
                f'letter-spacing="{sp}">{esc(s)}</text>')
    o = ['<g id="screen-sample" clip-path="url(#lcdClip)"><g transform="translate(288,94)">']
    o.append(f'<rect width="176" height="176" fill="{P["s_bg"]}"/>')
    # header
    o.append(f'<rect width="176" height="22" fill="#0e192b"/>')
    o.append(f'<line x1="0" y1="22" x2="176" y2="22" stroke="#1c2c44" stroke-width="1"/>')
    o.append(T(8, 14.2, "FM SYNTH", 8.0, P["s_header"], 700, sp=1.2))
    o.append('<rect x="124" y="5" width="44" height="12" rx="6" fill="#123048" stroke="#2b6285" stroke-width="0.8"/>')
    o.append(T(146, 13.4, "SAMPLE UI", 5.2, "#93dcff", 700, "middle", 0.7))

    # section label
    o.append(T(8, 34, "ALGORITHM", 5.3, P["s_muted"], 700, sp=1.0))
    # operator boxes 2 cols x 3 rows
    ops = [("OP1", "sine", P["s_cyan"]), ("OP2", "sine", P["s_violet"]),
           ("OP3", "square", P["s_amber"]), ("OP4", "tri", P["s_mint"]),
           ("OP5", "saw", P["s_coral"]), ("OP6", "sine", P["s_cyan"])]
    boxes = [(8, 40), (50, 40), (8, 68), (50, 68), (8, 96), (50, 96)]
    for (label, wave, col), (bx, by) in zip(ops, boxes):
        o.append(f'<rect x="{bx}" y="{by}" width="34" height="24" rx="4" fill="{P["s_panel"]}" stroke="{P["s_panel_edge"]}" stroke-width="0.9"/>')
        o.append(T(bx + 4, by + 8.6, label, 5.0, "#9db6d2", 700, sp=0.5))
        # mini waveform (own paths) in lower half of box
        wx0, wy, ww, wh = bx + 4, by + 16.5, 26, 4.0
        if wave == "sine":
            pts = [(wx0 + ww * i / 16, wy - math.sin(i / 16 * 2 * math.pi * 1.5) * wh) for i in range(17)]
            d = "M" + " L".join(f"{px:.2f},{py:.2f}" for px, py in pts)
        elif wave == "square":
            d = f"M{wx0},{wy + wh} L{wx0 + 4},{wy + wh} L{wx0 + 4},{wy - wh} L{wx0 + 13},{wy - wh} L{wx0 + 13},{wy + wh} L{wx0 + 22},{wy + wh} L{wx0 + 22},{wy - wh} L{wx0 + ww},{wy - wh}"
        elif wave == "tri":
            d = f"M{wx0},{wy + wh} L{wx0 + 6.5},{wy - wh} L{wx0 + 13},{wy + wh} L{wx0 + 19.5},{wy - wh} L{wx0 + 26},{wy + wh}"
        else:
            d = f"M{wx0},{wy + wh} L{wx0 + 8},{wy - wh} L{wx0 + 9.5},{wy + wh} L{wx0 + 17.5},{wy - wh} L{wx0 + 19},{wy + wh} L{wx0 + 26},{wy - wh - 0.5}"
        o.append(f'<path d="{d}" fill="none" stroke="{col}" stroke-width="1.25" stroke-linejoin="round" stroke-linecap="round"/>')
    # bus from operators to mixer
    o.append('<path d="M42,52 H46 M84,52 H90 M42,80 H46 M84,80 H90 M42,108 H46 M84,108 H90 M46,52 V108 M90,52 V108 M90,80 H91" '
             'fill="none" stroke="#3d6a9c" stroke-width="1" stroke-linecap="round"/>')
    o.append('<circle cx="102" cy="80" r="11" fill="#16263f" stroke="#4b82bb" stroke-width="1.1"/>')
    o.append(T(102, 82.2, "MIX", 5.6, "#d5e8fb", 700, "middle", 0.6))
    o.append('<path d="M113,80 H121" stroke="#4b82bb" stroke-width="1.1"/>')
    o.append('<path d="M119,77.5 L122,80 L119,82.5" fill="none" stroke="#4b82bb" stroke-width="1.1" stroke-linecap="round" stroke-linejoin="round"/>')
    # patch text right column
    o.append(T(122, 40, "PATCH 03", 5.2, P["s_muted"], 700, sp=0.8))
    o.append(T(122, 51, "INIT BELL", 7.4, P["s_text"], 700, sp=0.5))
    # output box with own waveform
    o.append(f'<rect x="124" y="62" width="44" height="36" rx="5" fill="#101d31" stroke="#2c496d" stroke-width="1"/>')
    o.append(T(128, 71, "OUT L/R", 5.0, "#8fa8c4", 700, sp=0.5))
    pts = [(128 + 36 * i / 22, 84 - math.sin(i / 22 * 2 * math.pi * 1.25) * 6) for i in range(23)]
    d = "M" + " L".join(f"{px:.2f},{py:.2f}" for px, py in pts)
    o.append(f'<path d="{d}" fill="none" stroke="{P["s_cyan"]}" stroke-width="1.4" stroke-linecap="round"/>')

    # divider
    o.append('<line x1="8" y1="128" x2="168" y2="128" stroke="#1c2c44" stroke-width="1"/>')
    # master meter
    o.append(T(8, 140, "MASTER", 5.3, P["s_muted"], 700, sp=1.0))
    o.append(T(8, 154, "72", 10.5, P["s_text"], 700, sp=0.6))
    o.append('<rect x="27" y="145" width="66" height="7" rx="3.5" fill="#16243a" stroke="#223c5c" stroke-width="0.9"/>')
    o.append(f'<rect x="28" y="146" width="{64 * 0.72:.1f}" height="5" rx="2.5" fill="{P["s_cyan"]}"/>')
    o.append(f'<rect x="{28 + 64 * 0.72:.1f}" y="146" width="4" height="5" rx="1.5" fill="{P["s_amber"]}"/>')
    # step grid
    o.append(T(102, 140, "SEQUENCE", 5.3, P["s_muted"], 700, sp=1.0))
    lit_cyan = {0, 3, 5, 6, 9, 12, 14}
    lit_amber = {2, 8, 11, 15}
    for i in range(16):
        col = i % 8
        row = i // 8
        sx = 105 + col * 8.4
        sy = 148.5 + row * 8.0
        if i in lit_cyan:
            o.append(f'<circle cx="{sx:.1f}" cy="{sy:.1f}" r="2.5" fill="{P["s_cyan"]}"/>')
        elif i in lit_amber:
            o.append(f'<circle cx="{sx:.1f}" cy="{sy:.1f}" r="2.5" fill="{P["s_amber"]}"/>')
        else:
            o.append(f'<circle cx="{sx:.1f}" cy="{sy:.1f}" r="2.2" fill="none" stroke="#2b4a6e" stroke-width="0.9"/>')
    o.append(T(88, 171, "ORIGINAL SAMPLE ART \u2014 NOT FIRMWARE OUTPUT", 4.6, "#43617f", 600, "middle", 0.7))
    o.append('</g></g>')
    return "".join(o)


def screen_svg(active):
    g = GLASS
    out = ['<g id="layer-screen">']
    out.append(f'<rect x="{g["x"]}" y="{g["y"]}" width="{g["w"]}" height="{g["h"]}" rx="{g["rx"]}" '
               f'fill="url(#glassGrad)" stroke="{P["glass_edge"]}" stroke-width="2" filter="url(#glassShadow)"/>')
    out.append(f'<rect x="{g["x"] + 5}" y="{g["y"] + 5}" width="{g["w"] - 10}" height="{g["h"] - 10}" rx="{g["rx"] - 5}" '
               f'fill="none" stroke="#2c3542" stroke-width="1" opacity="0.55"/>')
    if active:
        out.append(sample_screen_svg())
    else:
        out.append(f'<g id="lcd-region" data-state="off">'
                   f'<rect x="{LCD["x"]}" y="{LCD["y"]}" width="{LCD["w"]}" height="{LCD["h"]}" fill="{P["lcd_off"]}"/>'
                   f'<g id="lcd-placeholder">'
                   + text(LCD["x"] + LCD["w"] / 2, LCD["y"] + LCD["h"] / 2 - 2, "240 \u00d7 240 LCD",
                          size=11.5, fill=P["lcd_placeholder_text"], weight=600, spacing=1.6)
                   + text(LCD["x"] + LCD["w"] / 2, LCD["y"] + LCD["h"] / 2 + 14,
                          "emulated ST7789 output goes here", size=7.2,
                          fill=P["lcd_placeholder_sub"], weight=500, spacing=0.6)
                   + '</g></g>')
        if active:
            pass
    # glass reflection (clipped to glass, above LCD)
    out.append('<g clip-path="url(#glassClip)">')
    out.append(f'<polygon points="{g["x"]},{g["y"]} {g["x"] + 150},{g["y"]} {g["x"] + 44},{g["y"] + g["h"]} {g["x"]},{g["y"] + g["h"]}" '
               f'fill="{P["glass_gloss"]}" opacity="1"/>' )
    out[-1] = out[-1].replace('opacity="1"', 'opacity="0.045"')
    out.append(f'<polygon points="{g["x"] + 176},{g["y"]} {g["x"] + 196},{g["y"]} {g["x"] + 90},{g["y"] + g["h"]} {g["x"] + 70},{g["y"] + g["h"]}" '
               f'fill="{P["glass_gloss"]}" opacity="0.028"/>')
    out.append('</g>')
    out.append('</g>')
    return "\n".join(out)


def build_svg(active):
    angles = {"master": 20, 0: 25, 1: -20, 2: 45, 3: -40, 4: 10, 5: 75, 6: -55}
    if not active:
        angles = {"master": MASTER["pointer_deg"]}
        angles.update({e["index"]: e["pointer_deg"] for e in ENCODERS})
    # active mockup: a chord with graded LED duties, one key pressed, PLAY lit
    if active:
        # F3=14 (slot 0), A3=18 (slot 2), C4=21 (slot 4), E4=25 (slot 6), G4=30 (slot 8), C5=33 (slot 11)
        key_duties = {14: 0.35, 18: 0.65, 21: 1.0, 25: 0.8, 30: 0.5, 33: 0.2}
        pressed_keys = {21}
        btn_duties = {12: 1.0, 4: 0.55, 7: 0.25, 0: 0.35, 9: 0.7}
        btn_duties["pressed"] = set()
    else:
        key_duties, pressed_keys, btn_duties = {}, set(), {}

    parts = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" width="{W}" height="{H}" '
             f'role="img" aria-labelledby="title desc">',
             '<title id="title">Original FM synth front panel (blood-fm1 window art)</title>',
             '<desc id="desc">Clean original vector illustration of a 27-key, 14-button, 7-encoder FM synthesizer '
             'front panel with 240x240 screen. No brand marks.</desc>',
             DEFS,
             ports_svg(active),
             body_svg(active),
             encoders_svg(angles),
             oct_svg(btn_duties),
             grid_svg(btn_duties),
             keyboard_svg(key_duties, pressed_keys),
             screen_svg(active),
             '</svg>']
    return "\n".join(parts)


# ================================================================ layout.json
def build_layout():
    controls = []
    for b in BUTTONS:
        controls.append(dict(
            control=b["id"], kind="button", label=b["label"], group=b["group"],
            shape="rect", x=round(b["cx"] - b["w"] / 2, 2), y=round(b["cy"] - b["h"] / 2, 2),
            w=b["w"], h=b["h"], rx=b["rx"], cx=b["cx"], cy=b["cy"],
            hit_pad=3.0, matrix=mat(b["id"]),
            led=dict(id=f"led-btn-{b['id']}", mode="legend-backlight", cx=b["cx"], cy=b["cy"],
                     w=b["w"], h=b["h"], color=b["led"]),
            svg_id=f"btn-{b['id']}",
        ))
    for k in KEYS:
        controls.append(dict(
            control=k["control"], kind="key", note=k["note"], name=k["name"],
            row=k["row"], slot=k["slot"], shape="rect",
            x=k["rect"][0], y=k["rect"][1], w=k["rect"][2], h=k["rect"][3], rx=k["rx"],
            cx=k["cx"], cy=k["cy"], hit_pad=2.0, matrix=k["matrix"],
            legend=k["legend"],
            led=dict(id=f"led-{k['control']}", mode="window", cx=k["led"]["cx"],
                     cy=k["led"]["cy"], w=k["led"]["w"], h=k["led"]["h"],
                     rx=k["led"]["rx"], color="warm_white"),
            svg_id=f"key-{k['control']}",
        ))
    controls.sort(key=lambda c: c["control"])
    assert [c["control"] for c in controls] == list(range(41))

    layout = {
        "schema": "fm1-panel-layout/1",
        "project": "blood-fm1 window (original illustration; MIT)",
        "generator": "docs/emulator/ui/make_assets.py",
        "design": {
            "width": W, "height": H, "units": "design units; 1 unit = panel body width / 1000",
            "body_aspect": round(BODY["w"] / BODY["h"], 4),
            "reference_front_photo_aspect": 1.71,
            "note": "Screen is square 176x176 units for a 240x240 LCD; all other values are scaled from the front view in the wiki teardown set (facts/proportions only).",
        },
        "body": BODY,
        "palette": "palette.json",
        "screen": {
            "glass": GLASS,
            "lcd": dict(LCD, px=list(LCD_PX), units_per_px=round(LCD["w"] / LCD_PX[0], 6),
                        px_per_unit=round(LCD_PX[0] / LCD["w"], 6)),
            "lcd_margins_in_glass": dict(left=LCD["x"] - GLASS["x"], top=LCD["y"] - GLASS["y"],
                                         right=(GLASS["x"] + GLASS["w"]) - (LCD["x"] + LCD["w"]),
                                         bottom=(GLASS["y"] + GLASS["h"]) - (LCD["y"] + LCD["h"])),
            "pixel_format": "RGB565, high byte first, 240x240, origin top-left",
            "backlight_pin": "PA2, active low",
            "render": "nearest-neighbour; draw the 240x240 framebuffer unmodified (no UI text on the LCD)",
            "placeholder_svg_id": "lcd-placeholder",
            "lcd_region_svg_id": "lcd-region",
        },
        "encoders": [dict(index=e["index"], id=f"enc-{e['index']}", label=e["label"],
                          cx=e["cx"], cy=e["cy"], r=e["r"], hit_r=e["hit_r"],
                          pointer_deg=e["pointer_deg"], label_baseline_y=72 if e["cy"] < 150 else 178,
                          no_push_switch=True, relative=True,
                          label_to_index_confirmed=e["name_confirmed"],
                          svg_id=f"enc-{e['index']}") for e in ENCODERS],
        "master": dict(id="master", label=MASTER["label"], cx=MASTER["cx"], cy=MASTER["cy"],
                       r=MASTER["r"], hit_r=MASTER["hit_r"], pointer_deg=MASTER["pointer_deg"],
                       min_deg=MASTER["min_deg"], max_deg=MASTER["max_deg"],
                       adc_channel=4, adc_bits=MASTER["adc_bits"], adc_max=1023,
                       drag="rotary; map angle within [min_deg,max_deg] linearly to 0..1023",
                       svg_id="master"),
        "buttons": [c for c in controls if c["kind"] == "button"],
        "keys": [c for c in controls if c["kind"] == "key"],
        "controls": controls,
        "control_count": 41,
        "wells": {"oct": OCT_WELL, "buttons": GRID_WELL, "keyboard": KBD_WELL},
        "aux": {
            "ports_edge": "top edge of the unit (y < body.y + 14); drawn as protruding nubs",
            "power_switch": dict(PORTS["power_switch"], shape="rect", slider_y=7.5,
                                 slider_h=17, off_slider_x=190, on_slider_x=214,
                                 hit=dict(x=182, y=4, w=64, h=40),
                                 drag="horizontal; off=left, on=right; feeds emulator power state"),
            "power_led": dict(PORTS["power_led"], states=["off", "on", "low_battery_optional"],
                              on_color=P["power_led_on"], off_color=P["power_led_off"]),
            "usb_c": dict(PORTS["usb_c"], shape="capsule", purpose="USB device / power / recovery"),
            "midi_trs": dict(PORTS["midi_trs"], shape="circle", purpose="3.5 mm TRS MIDI in (UART1)"),
            "phones": dict(PORTS["phones"], shape="circle", purpose="3.5 mm stereo headphone/line out; jack switch PB5"),
        },
        "states": {
            "press": {"key_travel": 1.6, "button_travel": 1.4,
                      "note": "translate down by travel px; switch to pressed gradient (darken ~18%); shadow narrows"},
            "hover": {"stroke_color": P["hover"], "stroke_width": 1.6, "opacity": 0.75,
                      "note": "draw on top of hovered control's hit shape; only while pointer is over it"},
            "led": {"duty_input": "emulated column duty 0..1 per control (from LED line multiplexing)",
                    "key_core_mix": "mix(led_off, led_on, 0.25 + 0.75*duty)",
                    "glow_opacity": "0.55 + 0.45*duty",
                    "glow_filter": "ledGlow (stdDeviation 3.4)",
                    "unlit_key_led_fill": P["key_led_off"],
                    "button_legend_alpha": "duty>0: 0.35 + 0.65*duty; duty==0: printed (dim) legend",
                    "colors": {"warm_white": P["key_led_on"], "button_white": P["btn_glow_white"],
                               "button_green": P["btn_glow_green"], "button_red": P["btn_glow_red"]}},
            "encoder": {"pointer_rotation": "deg clockwise from 12 o'clock; relative steps accumulate in UI only",
                        "drag_units_per_step_vertical": 14,
                        "drag_deg_per_step_circular": 22,
                        "note": "one detent = one quadrature step emitted to the matrix; UI does not track absolute position"},
            "master": {"drag": "absolute pointer angle (atan2(dx, -dy), clockwise from 12 o'clock) clamped to [-135, 135] deg, mapped linearly to ADC 0..1023",
                       "dead_zone_below_center": "ignore drags inside r < 12 units; a click inside hit_r jumps to the clicked angle"},
            "power": {"off": {"power_led": "off", "switch": "left", "screen": "black",
                              "leds": "off", "backlight": "off"},
                      "on": {"power_led": "on", "switch": "right", "screen": "emulated LCD",
                             "leds": "from emulated duty", "backlight": "PA2 low -> lit"},
                      "backlight_off_leds_on": "optional variant: screen dark, LEDs still driven"},
            "screen_backlight": {"lit": 1.0, "dim": "optional 0.35..1.0 multiplier over LCD output",
                                 "off": "draw lcd_off over the LCD rect; glass gloss stays"},
        },
        "input": {
            "control_index": "controls[control] = 0..40 (0..13 buttons, 14..40 note keys F3..G5)",
            "hit_test_scale": "multiply all design coordinates by the window scale s (px per unit); hit pad adds in units before scaling",
            "encoder_indices": "0..6; index -> label mapping for KNOB1..4 confirmed by wiki teardown; SELECT/PRESETS/ALGORITHM -> 0/1/6 is provisional",
            "keyboard": "UI-level default keymap feeds matrix(column,row) via controls[control].matrix; firmware decides meaning",
        },
        "assets": {
            "svg_idle": "panel.svg", "svg_active": "panel_active.svg",
            "png_idle": "panel.png", "png_active": "panel_active.png",
            "png_size_px": [2000, 1240], "png_px_per_unit": 2,
            "palette": "palette.json", "generator": "make_assets.py",
            "layer_order_svg": ["layer-ports", "layer-body", "layer-encoders",
                                "layer-oct", "layer-buttons", "layer-keyboard",
                                "layer-screen"],
            "ids": {
                "screen_glass": "layer-screen", "lcd_region": "lcd-region",
                "lcd_placeholder": "lcd-placeholder", "sample_art": "screen-sample",
                "power_switch": "power-switch-knob", "power_led": "power-led",
                "control_prefixes": {"button": "btn-", "key": "key-", "encoder": "enc-",
                                     "led_key": "led-", "led_button": "led-btn-"},
                "master": "master", "ticks_master": "ticks-master",
            },
        },
        "reference_uncertainty": [
            "Button ids 2..13 to printed labels: wiki says the button numbering order is each firmware's own table; row-major (FX=2 ... REC=13) is our provisional convention. Matrix (row,col) per id is exact from hardware.md.",
            "Encoder index -> panel label for E0, E1, E6 (SELECT/PRESETS/ALGORITHM) is unconfirmed; E2..E5 = KNOB1..4 is from the teardown.",
            "Top-edge port positions (power switch, USB-C, MIDI, phones) are estimated from the teardown board photos; front photos do not show the edge.",
            "Speaker is internal in the rear shell (approx 28 mm, left-hand side from the back); there is no front speaker grille.",
            "Exact panel dimensions in mm are not published; all proportions come from the 2000x1125 front photo (body ~1748x1030 px, aspect 1.70).",
            "Key travel depth is not published; 1.6/1.4 units is a visual suggestion.",
            "Moulded upper-key legends OP1..OP6, PIT, GLO, MONO, POLY are generic function words visible on the unit; no logo appears on the panel face.",
        ],
    }
    return layout


def main():
    layout = build_layout()
    with open(os.path.join(HERE, "layout.json"), "w") as f:
        json.dump(layout, f, indent=2)
        f.write("\n")
    with open(os.path.join(HERE, "palette.json"), "w") as f:
        json.dump({
            "schema": "fm1-panel-palette/1",
            "note": "Own palette for the original vector panel art; not sampled from photos or firmware UI.",
            "colors": P,
            "materials": {
                "body": "cool pearl-grey plastic, light top bevel, darker bottom edge",
                "well": "dark slate-blue recessed plastic",
                "keycaps": "graphite pill keys with translucent LED slot",
                "buttons": "graphite rounded-square caps with backlit legends",
                "knobs": "black ribbed encoder caps with white pointer, slightly larger MASTER pot",
                "screen": "near-black glass, square LCD window, subtle diagonal gloss",
            },
        }, f, indent=2)
        f.write("\n")
    with open(os.path.join(HERE, "panel.svg"), "w") as f:
        f.write(build_svg(False))
    with open(os.path.join(HERE, "panel_active.svg"), "w") as f:
        f.write(build_svg(True))
    print("wrote panel.svg, panel_active.svg, layout.json, palette.json")


if __name__ == "__main__":
    main()
