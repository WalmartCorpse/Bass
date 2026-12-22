#!/usr/bin/env python3
"""make-icons.py [out-dir] - (re)make the Bass icon family.

One family for Bass things only (the rest of the desktop keeps the Plasma theme):
24x24 viewBox, 2 px strokes, round caps and joins, outline glyphs in the logo's purple
(#8b5cf6) with the logo's cyan (#22d3ee) as the only accent (the lit bolt of Boost on).
Every glyph is drawn here from lines, arcs and circles: original, nothing copied.

Output is plain SVG text, the same bytes on every run, so the committed icons can be
checked against this script. Default out-dir: packages/bass-branding/icons.
Run from the repo root:  scripts/make-icons.py
Installed as /usr/share/icons/hicolor/scalable/apps/bass-<name>.svg (bass-branding).
"""

import math
import os
import sys

PURPLE = "#8b5cf6"
CYAN = "#22d3ee"


def path(d, **attrs):
    extra = "".join(f' {k.replace("_", "-")}="{v}"' for k, v in attrs.items())
    return f'<path d="{d}"{extra}/>'


def circle(cx, cy, r, **attrs):
    extra = "".join(f' {k.replace("_", "-")}="{v}"' for k, v in attrs.items())
    return f'<circle cx="{cx}" cy="{cy}" r="{r}"{extra}/>'


def rect(x, y, w, h, rx, **attrs):
    extra = "".join(f' {k.replace("_", "-")}="{v}"' for k, v in attrs.items())
    return f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}"{extra}/>'


def group(transform, parts):
    return f'<g transform="{transform}">' + "".join(parts) + "</g>"


def dot(cx, cy, r=1.1, colour=PURPLE):
    """A small filled accent (button, LED, centre of the wave mark)."""
    return circle(cx, cy, r, fill=colour, stroke="none")


BOLT = "M13 6.5 9.5 12.5H14L11 17.5"  # a lightning bolt, open zigzag


def boost_on():
    return [circle(12, 12, 9.5), path(BOLT, stroke=CYAN)]


def num(v):
    """Short, stable number text: at most two decimals, no trailing zeros."""
    t = f"{v:.2f}".rstrip("0").rstrip(".")
    return "0" if t == "-0" else t


def boost_off():
    # Boost on at rest: the ring broken into ten dashes (standby), the bolt dimmed.
    # No strike-through: at 24 px a strike cuts the bolt into two slashes.
    r = 9.5
    dash = 3.0
    gap = 2 * math.pi * r / 10 - dash  # ten whole dashes round the ring
    return [circle(12, 12, r, stroke_dasharray=f"{num(dash)} {num(gap)}", opacity="0.85"),
            path(BOLT, opacity="0.7")]


def show_mode():
    # a stage spotlight: the lamp on its bar, the beam opening onto a pool of light
    return [path("M6.5 2.5H17.5"), rect(9, 2.5, 6, 5, 1.5),
            path("M9.5 10.5 5.5 17M14.5 10.5 18.5 17", opacity="0.6"),
            '<ellipse cx="12" cy="18.5" rx="8" ry="2.5"/>']


def fan():
    # a case fan: three blades round a hub, in a rounded square frame
    blade = "M12 9.8C11.4 7.6 12.3 5.2 14.6 5.2 16.6 5.2 16.6 8.2 13.9 10.3"
    return [rect(2.5, 2.5, 19, 19, 4), circle(12, 12, 1.8),
            path(blade), path(blade, transform="rotate(120 12 12)"),
            path(blade, transform="rotate(240 12 12)")]


def hear():
    # headphones, a small sound wave between the cups
    return [path("M4 16V12A8 8 0 0 1 20 12V16"),
            rect(3, 14, 4, 6.5, 1.5), rect(17, 14, 4, 6.5, 1.5),
            path("M9.5 17.5Q10.75 15 12 17.5T14.5 17.5")]


def mic():
    return [rect(9, 3, 6, 11, 3), path("M5.5 11A6.5 6.5 0 0 0 18.5 11"),
            path("M12 17.5V21M8.5 21H15.5")]


def game():
    pad = ("M7.5 7H16.5A4.5 4.5 0 0 1 20.9 10.6L21.8 15.4A2.6 2.6 0 0 1 17.3 17.6L15.5 15.5H8.5"
           "L6.7 17.6A2.6 2.6 0 0 1 2.2 15.4L3.1 10.6A4.5 4.5 0 0 1 7.5 7Z")
    return [path(pad), path("M7.5 9.5V13.5M5.5 11.5H9.5"), dot(15.5, 10.5), dot(17.5, 12.8)]


def snapshot():
    # a clock with a counter-clockwise arrow round it: undo to an earlier time
    return [path("M3.5 12A8.5 8.5 0 1 0 6 6"), path("M6 2.5V6H9.5"),
            path("M12 7.5V12L15 14")]


def backup():
    return [rect(3, 14, 18, 7, 2), dot(7, 17.5), path("M11 17.5H17"),
            path("M12 11V3M8.5 6.5 12 3 15.5 6.5")]


def cleanup():
    # a broom leaning over: long handle, a bound head, bristles splayed at the bottom
    return [group("rotate(35 12 12)", [
        path("M12 2V9"), rect(8.5, 9, 7, 3, 1),
        path("M8.5 12 7 20H17L15.5 12"),
        path("M10.3 16V20M13.7 16V20")])]


def display():
    # an ultrawide (21:9) monitor on a stand
    return [rect(2, 5, 20, 9.5, 1.5), path("M12 14.5V18.5M8 19H16")]


def controlcenter():
    # three mixer faders at different levels
    out = []
    for x, y in ((6, 13), (12, 6.5), (18, 10.5)):
        out.append(path(f"M{x} 3V{y - 1.5}M{x} {y + 1.5}V21"))
        out.append(rect(x - 2.5, y - 1.5, 5, 3, 1))
    return out


def welcome():
    # the Bass mark: a sound wave spreading out in rings, as on the logo
    return [dot(12, 12, 2), circle(12, 12, 5.5, opacity="0.9"), circle(12, 12, 9.5, opacity="0.7")]


def voice():
    # a speech bubble with a sound wave in it
    return [path("M5 4H19A2 2 0 0 1 21 6V15A2 2 0 0 1 19 17H11L7 20.5V17H5A2 2 0 0 1 3 15V6A2 2 0 0 1 5 4Z"),
            path("M8 9.5V11.5M10.7 8V13M13.3 9V12M16 8.5V12.5")]


def mouse():
    # a mouse seen from above, with its wheel
    return [rect(6, 2.5, 12, 19, 6), path("M12 6.5V10.5")]


ICONS = {
    "controlcenter": controlcenter,
    "welcome": welcome,
    "boost-on": boost_on,
    "boost-off": boost_off,
    "show-mode": show_mode,
    "fan": fan,
    "hear": hear,
    "mic": mic,
    "game": game,
    "snapshot": snapshot,
    "backup": backup,
    "cleanup": cleanup,
    "display": display,
    "voice": voice,
    "mouse": mouse,
}


def svg(parts):
    head = (f'<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" '
            f'fill="none" stroke="{PURPLE}" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">')
    return head + "\n" + "".join(f"  {p}\n" for p in parts) + "</svg>\n"


def main(argv):
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out = argv[1] if len(argv) > 1 else os.path.join(root, "packages", "bass-branding", "icons")
    os.makedirs(out, exist_ok=True)
    for name, draw in ICONS.items():
        with open(os.path.join(out, f"bass-{name}.svg"), "w", encoding="utf-8", newline="\n") as f:
            f.write(svg(draw()))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
