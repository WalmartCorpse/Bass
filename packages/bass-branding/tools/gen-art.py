#!/usr/bin/env python3
"""Generate the Bass wallpapers, Plymouth logo and SVG icon.

All art is original and procedural: a dark background, a bass-speaker cone made
of vibrating concentric rings, and sound-wave lines running across the screen.
Nothing is random except a fixed-seed dust of tiny specks, so every run gives
the same picture.

Usage (needs Pillow and numpy):
  gen-art.py [PACKAGE_DIR]         write the art into the package directory
  gen-art.py --check PACKAGE_DIR   verify committed art has the right sizes and
                                   that rendering is deterministic (no writes)

PACKAGE_DIR defaults to the directory above this script.
"""
import math
import random
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

SIZES = [(2560, 1080), (3440, 1440), (1920, 1080)]
BG_TOP = (7, 8, 14)
BG_BOTTOM = (13, 12, 24)
VIOLET = (139, 92, 246)
CYAN = (34, 211, 238)
SS = 2  # supersampling factor for anti-aliasing


def mix(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))


def background(w, h):
    y = np.linspace(0.0, 1.0, h)[:, None, None]
    top = np.array(BG_TOP, dtype=np.float64)
    bottom = np.array(BG_BOTTOM, dtype=np.float64)
    img = top + (bottom - top) * y
    img = np.broadcast_to(img, (h, w, 3)).copy()
    # soft violet glow behind the cone, cyan tint to the right
    xs = (np.arange(w)[None, :] - w * 0.5) / (h * 0.9)
    ys = (np.arange(h)[:, None] - h * 0.5) / (h * 0.9)
    d2 = xs ** 2 + ys ** 2
    glow = np.exp(-d2 * 3.2)[:, :, None]
    img += glow * (np.array(VIOLET) * 0.16)
    xr = (np.arange(w)[None, :] - w * 0.78) / (h * 1.2)
    glow2 = np.exp(-(xr ** 2 + ys ** 2) * 4.0)[:, :, None]
    img += glow2 * (np.array(CYAN) * 0.05)
    return Image.fromarray(np.clip(img, 0, 255).astype(np.uint8), "RGB").convert("RGBA")


def ring_points(cx, cy, r, phase, wobble, lobes, n=720):
    pts = []
    for i in range(n + 1):
        th = 2 * math.pi * i / n
        rr = r * (1 + wobble * math.sin(lobes * th + phase))
        pts.append((cx + rr * math.cos(th), cy + rr * math.sin(th)))
    return pts


def cone_layer(w, h, scale, glow_blur):
    """Concentric rings (the speaker cone) on a transparent layer."""
    layer = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    dr = ImageDraw.Draw(layer)
    cx, cy = w / 2, h / 2
    unit = h * 0.46
    radii = [0.17, 0.26, 0.37, 0.5, 0.65, 0.82, 1.01, 1.22, 1.45]
    for i, rel in enumerate(radii):
        t = i / (len(radii) - 1)
        color = mix(VIOLET, CYAN, t ** 1.4)
        alpha = int(235 * (1 - t) ** 1.2 + 40)
        width = max(1, int(round(unit * (0.018 - 0.011 * t) * scale)))
        pts = ring_points(cx, cy, unit * rel, phase=i * 0.9, wobble=0.004 + 0.004 * t, lobes=5 + (i % 3))
        dr.line(pts, fill=color + (alpha,), width=width, joint="curve")
    # dust cap
    cap = unit * 0.095
    dr.ellipse([cx - cap, cy - cap, cx + cap, cy + cap], fill=mix(VIOLET, CYAN, 0.25) + (255,))
    inner = cap * 0.45
    dr.ellipse([cx - inner, cy - inner, cx + inner, cy + inner], fill=(7, 8, 14, 255))
    if glow_blur:
        layer = layer.filter(ImageFilter.GaussianBlur(glow_blur))
    return layer


def wave_layer(w, h, scale):
    """Sound-wave lines crossing the whole screen, calm at the edges."""
    layer = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    dr = ImageDraw.Draw(layer)
    cy = h / 2
    lines = 9
    for k in range(lines):
        t = k / (lines - 1)
        color = mix(CYAN, VIOLET, t)
        amp = h * (0.06 + 0.05 * math.sin(k * 1.3 + 0.4))
        freq = 2.2 + 0.55 * k
        phase = k * 0.8
        offs = (t - 0.5) * h * 0.22
        pts = []
        for xpix in range(0, w + 1, 4):
            u = xpix / w
            env = math.exp(-((u - 0.5) * 3.1) ** 2)  # loud in the middle
            ypix = cy + offs * (0.4 + env) + amp * env * math.sin(2 * math.pi * freq * u + phase)
            pts.append((xpix, ypix))
        alpha = int(70 + 45 * math.sin(k * 1.9) ** 2)
        dr.line(pts, fill=color + (alpha,), width=max(1, int(round(h * 0.0016 * scale))), joint="curve")
    return layer


def dust(w, h, seed=1337):
    layer = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    dr = ImageDraw.Draw(layer)
    rng = random.Random(seed)
    for _ in range(int(w * h / 9000)):
        x, y = rng.uniform(0, w), rng.uniform(0, h)
        r = rng.choice([1, 1, 1, 2]) * h / 1080
        a = rng.randint(25, 90)
        c = mix(VIOLET, CYAN, rng.random())
        dr.ellipse([x - r, y - r, x + r, y + r], fill=c + (a,))
    return layer


def render_wallpaper(w, h):
    W, H = w * SS, h * SS
    img = background(W, H)
    img.alpha_composite(dust(W, H))
    img.alpha_composite(wave_layer(W, H, SS).filter(ImageFilter.GaussianBlur(H * 0.004)))
    img.alpha_composite(wave_layer(W, H, SS))
    img.alpha_composite(cone_layer(W, H, SS, glow_blur=H * 0.012))
    img.alpha_composite(cone_layer(W, H, SS, glow_blur=0))
    return img.convert("RGB").resize((w, h), Image.LANCZOS)


def render_logo(px=256):
    """Transparent logo for the Plymouth theme: rings + dust cap."""
    W = px * 4
    layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    dr = ImageDraw.Draw(layer)
    c = W / 2
    for i, rel in enumerate([0.14, 0.26, 0.4, 0.56, 0.72, 0.9]):
        t = i / 5
        col = mix(VIOLET, CYAN, t) + (int(255 - 150 * t),)
        r = c * rel
        dr.ellipse([c - r, c - r, c + r, c + r], outline=col, width=int(W * (0.034 - 0.02 * t)))
    cap = c * 0.1
    dr.ellipse([c - cap, c - cap, c + cap, c + cap], fill=mix(VIOLET, CYAN, 0.25) + (255,))
    return layer.resize((px, px), Image.LANCZOS)


def logo_svg():
    parts = ['<svg xmlns="http://www.w3.org/2000/svg" width="128" height="128" viewBox="0 0 128 128">',
             '<defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1">',
             '<stop offset="0" stop-color="#8b5cf6"/><stop offset="1" stop-color="#22d3ee"/>',
             '</linearGradient></defs>',
             '<circle cx="64" cy="64" r="60" fill="#0b0d14"/>']
    for i, r in enumerate([14, 25, 36, 47, 57]):
        parts.append(f'<circle cx="64" cy="64" r="{r}" fill="none" stroke="url(#g)" '
                     f'stroke-width="{4.2 - i * 0.5:.1f}" opacity="{1 - i * 0.14:.2f}"/>')
    parts.append('<circle cx="64" cy="64" r="7" fill="url(#g)"/>')
    parts.append('</svg>')
    return "\n".join(parts) + "\n"


def outputs(pkg):
    """Map of output path -> callable returning the content."""
    out = {}
    for w, h in SIZES:
        out[pkg / "wallpapers" / f"bass-{w}x{h}.png"] = lambda w=w, h=h: render_wallpaper(w, h)
    out[pkg / "plymouth" / "bass" / "logo.png"] = render_logo
    return out


def main(argv):
    check = "--check" in argv
    args = [a for a in argv if not a.startswith("--")]
    pkg = Path(args[0]) if args else Path(__file__).resolve().parent.parent
    if check:
        for w, h in SIZES:
            p = pkg / "wallpapers" / f"bass-{w}x{h}.png"
            with Image.open(p) as im:
                if im.size != (w, h):
                    print(f"{p}: size {im.size}, expected {(w, h)}", file=sys.stderr)
                    return 1
        a = render_wallpaper(640, 270)
        b = render_wallpaper(640, 270)
        if a.tobytes() != b.tobytes():
            print("rendering is not deterministic", file=sys.stderr)
            return 1
        print("ok")
        return 0
    for path, make in outputs(pkg).items():
        path.parent.mkdir(parents=True, exist_ok=True)
        make().save(path, optimize=True)
        print("wrote", path)
    preview = render_wallpaper(1720, 720).resize((800, 335), Image.LANCZOS)
    preview.save(pkg / "wallpapers" / "bass-preview.png", optimize=True)
    (pkg / "logo").mkdir(exist_ok=True)
    (pkg / "logo" / "bass.svg").write_text(logo_svg())
    print("wrote preview and svg")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
