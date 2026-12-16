#!/usr/bin/env python3
"""make-splash.py [out-root] [--sheet PNG] - (re)make the Bass loading-screen art.

One look from power-on to the desktop: the Bass mark (the rings of logo/bass.svg) in
the middle of a dark screen, and under it a row of meter bars that a wave runs
through, left to right, like a meter bridge while the machine starts.

  Plymouth (boot)       plymouth/bass/{logo,glow,bar}.png, animated by bass.script
  Plasma splash         look-and-feel/org.bass.desktop/contents/splash/images/ (same
                        three images), animated by Splash.qml
  Login and lock screen login/bass-login-<W>x<H>.png (2560x1080 and 1920x1080, the
                        owner's two screens) and login/bass-login-preview.png: the Bass
                        wallpaper under a dark overlay, with the meter row frozen
                        mid-wave near the bottom, under Breeze's login box

Everything is drawn here from circles and rectangles with numpy (the Bass wallpaper
is the only input, for the login picture); nothing copied. Sizes are for a 1080-line
screen: Plymouth and the splash scale them for other screens. Same pixels on every
run (tests/bats/branding.bats checks it).

  scripts/make-splash.py                    write into packages/bass-branding
  scripts/make-splash.py OUT                write the same tree under OUT
  scripts/make-splash.py --sheet SHEET.png  also render a contact sheet: Plymouth
                                            frames at 2560x1080 and 1920x1080 (through
                                            scripts/plymouth-preview.py), the login /
                                            lock picture, and the Plasma splash
                                            (Splash.qml, offscreen with PySide6)
"""

import importlib.util
import os
import sys

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BRANDING = os.path.join(ROOT, "packages", "bass-branding")

BG = (0x0B, 0x0D, 0x14)        # the logo's background
BG_LOW = (0x12, 0x0F, 0x21)    # bottom of the boot gradient: a touch of purple
PURPLE = (0x8B, 0x5C, 0xF6)
CYAN = (0x22, 0xD3, 0xEE)

# Geometry at 1080 lines. bass.script and Splash.qml use the same numbers.
LOGO = 216           # the mark: a fifth of the screen height
GLOW = 640           # soft purple light behind the mark
BARS = 31            # meter columns
BAR_W = 8
BAR_PITCH = 14       # column to column
SEGS = 16            # segments per column
SEG_H = 5
SEG_PITCH = 7        # segment to segment
BAR_H = SEGS * SEG_PITCH - (SEG_PITCH - SEG_H)   # 110
METER_GAP = 64       # bottom of the mark to the top of the meter

LOGIN_BARS = 61      # the frozen meter on the login / lock picture
LOGIN_SIZES = [(2560, 1080), (1920, 1080)]
WALLPAPER = os.path.join(BRANDING, "wallpapers", "bass-2560x1080.png")


def lerp(a, b, t):
    t = np.asarray(t, dtype=np.float64)[..., None]
    return np.asarray(a, np.float64) * (1 - t) + np.asarray(b, np.float64) * t


def to_png(rgba, path):
    """Float RGBA (0..1, straight alpha) to an 8-bit PNG with no metadata."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    arr = np.clip(np.rint(rgba * 255.0), 0, 255).astype(np.uint8)
    Image.fromarray(arr, "RGBA" if arr.shape[2] == 4 else "RGB").save(path, optimize=False, compress_level=9)


def bayer(h, w):
    """8x8 ordered dither in -0.5..0.5 (keeps soft gradients from banding)."""
    b = np.array([[0, 32, 8, 40, 2, 34, 10, 42], [48, 16, 56, 24, 50, 18, 58, 26],
                  [12, 44, 4, 36, 14, 46, 6, 38], [60, 28, 52, 20, 62, 30, 54, 22],
                  [3, 35, 11, 43, 1, 33, 9, 41], [51, 19, 59, 27, 49, 17, 57, 25],
                  [15, 47, 7, 39, 13, 45, 5, 37], [63, 31, 55, 23, 61, 29, 53, 21]], np.float64)
    b = (b + 0.5) / 64.0 - 0.5
    return np.tile(b, (h // 8 + 1, w // 8 + 1))[:h, :w]


# ---- the mark ------------------------------------------------------------------------

# logo/bass.svg, 128 units: (radius, stroke width, opacity) of each ring, then the dot.
RINGS = [(14, 4.2, 1.00), (25, 3.7, 0.86), (36, 3.2, 0.72), (47, 2.7, 0.58), (57, 2.2, 0.44)]
DOT = 7


def mark(size):
    """The rings of logo/bass.svg on transparent, size x size px. Each ring has the
    logo's purple-to-cyan gradient, top-left to bottom-right of its own box (SVG
    objectBoundingBox), exactly as the SVG draws it."""
    k = size / 128.0
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float64)
    x, y = (xx + 0.5) / k, (yy + 0.5) / k       # pixel centres in logo units
    d = np.hypot(x - 64, y - 64)
    px = 1.0 / k                                 # one pixel in logo units
    rgb = np.zeros((size, size, 3))
    alpha = np.zeros((size, size))

    def over(cov, r, opacity):
        nonlocal rgb, alpha
        t = np.clip(((x - (64 - r)) / (2 * r) + (y - (64 - r)) / (2 * r)) / 2, 0, 1)
        col = lerp(PURPLE, CYAN, t) / 255.0
        a = cov * opacity
        out_a = a + alpha * (1 - a)
        rgb = np.where(out_a[..., None] > 0,
                       (col * a[..., None] + rgb * alpha[..., None] * (1 - a[..., None]))
                       / np.maximum(out_a, 1e-9)[..., None], 0)
        alpha = out_a

    for r, sw, op in RINGS:
        cov = np.clip((sw / 2 - np.abs(d - r)) / px + 0.5, 0, 1)
        over(cov, r, op)
    over(np.clip((DOT - d) / px + 0.5, 0, 1), DOT, 1.0)
    return np.dstack([rgb, alpha])


def glow(size):
    """Soft purple light, brightest in the middle, gone at the edge."""
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float64)
    r = np.hypot(xx + 0.5 - size / 2, yy + 0.5 - size / 2) / (size / 2)
    a = 0.30 * np.exp(-(r / 0.42) ** 2) * np.clip(1 - r, 0, 1) ** 0.5
    a = np.clip(a + bayer(size, size) / 255.0 * (a > 0.002), 0, 1)
    rgb = np.broadcast_to(np.asarray(PURPLE, np.float64) / 255.0, (size, size, 3))
    return np.dstack([rgb, a])


def seg_colour(j):
    """Colour of segment j (0 = bottom): purple at the bottom, cyan at the top."""
    return lerp(PURPLE, CYAN, (j / (SEGS - 1)) ** 1.15) / 255.0


def bar():
    """One meter column, every segment lit, BAR_W x BAR_H: rounded segments, each a
    little lighter along its top edge."""
    ss = 8
    w, h = BAR_W * ss, BAR_H * ss
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float64)
    rgb = np.zeros((h, w, 3))
    cov = np.zeros((h, w))
    rad = 1.2 * ss
    for j in range(SEGS):
        top = (BAR_H - j * SEG_PITCH - SEG_H) * ss
        bot = top + SEG_H * ss
        inside = (yy >= top) & (yy < bot)
        # rounded corners
        cx = np.clip(xx + 0.5, rad, w - rad)
        cy = np.clip(yy + 0.5, top + rad, bot - rad)
        corner = np.hypot(xx + 0.5 - cx, yy + 0.5 - cy) <= rad
        m = inside & corner
        col = seg_colour(j)
        shade = 1.0 + 0.18 * np.clip(1 - (yy - top) / (1.6 * ss), 0, 1)   # lit top edge
        c = np.clip(col[None, None, :] * shade[..., None], 0, 1)
        rgb = np.where(m[..., None], c, rgb)
        cov = np.where(m, 1.0, cov)
    # box-filter down: colour weighted by coverage
    a = cov.reshape(BAR_H, ss, BAR_W, ss).mean(axis=(1, 3))
    c = (rgb * cov[..., None]).reshape(BAR_H, ss, BAR_W, ss, 3).sum(axis=(1, 3))
    n = cov.reshape(BAR_H, ss, BAR_W, ss).sum(axis=(1, 3))
    c = c / np.maximum(n, 1e-9)[..., None]
    return np.dstack([c, a])


# ---- the meter's wave (the same formula as bass.script and Splash.qml) --------------------

def wave(i, t, n=BARS):
    """Target level 0..1 of column i (of n) at time t (s): three waves running left
    to right, a little higher in the middle."""
    x = i / (n - 1)
    tau = 2 * np.pi
    w1 = 0.5 + 0.5 * np.sin(tau * (0.23 * t - 0.85 * x))
    w2 = 0.5 + 0.5 * np.sin(tau * (0.61 * t - 1.9 * x) + 1.3)
    w3 = 0.5 + 0.5 * np.sin(tau * (1.37 * t - 3.7 * x) + 0.4)
    arch = 0.78 + 0.22 * np.sin(np.pi * x)
    return float(np.clip((0.10 + 0.52 * w1 * w1 + 0.24 * w2 + 0.12 * w3) * arch, 0, 1))


def meter(frames, n=BARS):
    """Levels and peaks of n columns after `frames` refreshes (50 a second), with the
    boot meter's ballistics: quick attack, slow fall, a peak that holds for a second."""
    level, peak, hold = [0.0] * n, [0.0] * n, [0] * n
    for f in range(1, frames + 1):
        t = f / 50
        for i in range(n):
            target = wave(i, t, n)
            if target > level[i]:
                level[i] += (target - level[i]) * 0.45
            else:
                level[i] = max(target, level[i] - 0.018)
            if level[i] >= peak[i]:
                peak[i], hold[i] = level[i], 50
            elif hold[i] > 0:
                hold[i] -= 1
            else:
                peak[i] = max(level[i], peak[i] - 0.006)
    return level, peak


# ---- login and lock screen ---------------------------------------------------------------

def cover(img, w, h):
    """Scale and centre-crop img to fill w x h (as Plasma and SDDM do)."""
    s = max(w / img.width, h / img.height)
    im = img.resize((round(img.width * s), round(img.height * s)), Image.LANCZOS)
    x, y = (im.width - w) // 2, (im.height - h) // 2
    return im.crop((x, y, x + w, y + h))


def paste(dst, src_rgba, x, y, opacity=1.0):
    """Alpha-composite float RGBA src onto float RGB dst at (x, y)."""
    h, w = src_rgba.shape[:2]
    a = src_rgba[..., 3:4] * opacity
    region = dst[y:y + h, x:x + w]
    region[:] = src_rgba[..., :3] * a + region * (1 - a)


def login(w, h, wallpaper):
    """The Bass wallpaper under a dark overlay, so Breeze's login box and the lock
    screen clock read clearly, with the boot screen's meter (twice as wide) frozen
    mid-wave near the bottom. The middle stays calm: Breeze puts the user picture
    there, inside the wallpaper's rings."""
    base = np.asarray(cover(wallpaper, w, h).convert("RGB"), np.float64) / 255.0
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float64)
    # dark overlay: #0b0d14 at 62 % in the middle, up to 86 % at the edges
    r = np.hypot((xx - w / 2) / (h * 0.9), (yy - h / 2) / (h * 0.62))
    overlay_a = np.clip(0.62 + 0.22 * r, 0.62, 0.86)[..., None]
    img = base * (1 - overlay_a) + np.asarray(BG, np.float64) / 255.0 * overlay_a
    # the meter, twice the boot meter's width, centred near the bottom edge (clear of
    # Breeze's login box in the middle and its session menu in the corner)
    b = bar()
    cols = LOGIN_BARS
    x0 = (w - ((cols - 1) * BAR_PITCH + BAR_W)) // 2
    bottom = h - round(h * 0.055)
    level, peak = meter(150, cols)

    def segment(j):
        top = BAR_H - j * SEG_PITCH - SEG_H
        return b[top:top + SEG_H], bottom - j * SEG_PITCH - SEG_H

    for i in range(cols):
        x = x0 + i * BAR_PITCH
        # quieter towards the sides, so the picture sits in the middle
        a = 0.5 * (0.25 + 0.75 * np.sin(np.pi * (i + 0.5) / cols) ** 0.5)
        paste(img, b, x, bottom - BAR_H, 0.05)
        v = level[i] * SEGS
        k = min(int(v), SEGS)
        if k:
            hgt = k * SEG_PITCH - (SEG_PITCH - SEG_H)
            paste(img, b[BAR_H - hgt:], x, bottom - hgt, a)
        if k < SEGS:
            seg, y = segment(k)
            paste(img, seg, x, y, a * (v - k))
        p = min(int(peak[i] * SEGS), SEGS - 1)
        if p > k:
            seg, y = segment(p)
            paste(img, seg, x, y, a * 0.9)
    img = np.clip(img + bayer(h, w)[..., None] / 255.0, 0, 1)
    return img


# ---- output ----------------------------------------------------------------------------

def outputs(root):
    p = os.path.join(root, "plymouth", "bass")
    s = os.path.join(root, "look-and-feel", "org.bass.desktop", "contents", "splash", "images")
    lg = os.path.join(root, "login")
    m, gl, b = mark(LOGO), glow(GLOW), bar()
    files = {}
    for d in (p, s):
        files[os.path.join(d, "logo.png")] = m
        files[os.path.join(d, "glow.png")] = gl
        files[os.path.join(d, "bar.png")] = b
    wp = Image.open(WALLPAPER)
    for w, h in LOGIN_SIZES:
        files[os.path.join(lg, f"bass-login-{w}x{h}.png")] = login(w, h, wp)
    big = files[os.path.join(lg, "bass-login-2560x1080.png")]
    prev = Image.fromarray(np.clip(np.rint(big * 255), 0, 255).astype(np.uint8)).resize((800, 338), Image.LANCZOS)
    files[os.path.join(lg, "bass-login-preview.png")] = np.asarray(prev, np.float64) / 255.0
    return files


def load_module(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def render_splash(qml, size, times):
    """Splash.qml offscreen at size, grabbed at each time (s). Needs PySide6."""
    os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
    from PySide6.QtCore import QUrl
    from PySide6.QtGui import QGuiApplication
    from PySide6.QtQuick import QQuickView, QQuickWindow, QSGRendererInterface
    QQuickWindow.setGraphicsApi(QSGRendererInterface.GraphicsApi.Software)
    app = QGuiApplication.instance() or QGuiApplication([])
    from PySide6.QtGui import QColor
    view = QQuickView()
    view.setColor(QColor(0, 0, 0, 0))   # as ksplashqml: the desktop shows through
    view.setResizeMode(QQuickView.SizeRootObjectToView)
    view.setSource(QUrl.fromLocalFile(qml))
    if view.status() != QQuickView.Ready:
        raise RuntimeError(f"Splash.qml: {[e.toString() for e in view.errors()]}")
    view.resize(*size)
    view.show()
    root = view.rootObject()
    shots = []
    for stage, t in times:
        root.setProperty("previewTime", t)
        root.setProperty("stage", stage)
        app.processEvents()
        img = view.grabWindow()
        ptr = img.convertToFormat(img.Format.Format_RGBA8888)
        arr = np.frombuffer(ptr.constBits(), np.uint8).reshape(ptr.height(), ptr.bytesPerLine() // 4, 4)
        shots.append(Image.fromarray(arr[:, :ptr.width(), :].copy(), "RGBA"))
    view.close()
    return shots


def sheet(root, path):
    from PIL import ImageDraw
    pv = load_module("plymouth_preview", os.path.join(ROOT, "scripts", "plymouth-preview.py"))
    theme = os.path.join(root, "plymouth", "bass")
    frames = [6, 30, 90, 160]
    got = {}

    def keep(f):
        got[f] = sim.render()

    sim = pv.Sim(theme, [(2560, 1080), (1920, 1080)])
    pv.run_events(sim, {}, max(frames), set(frames), keep)
    pw = pv.Sim(theme, [(2560, 1080), (1920, 1080)])
    pw_frames = {}
    pv.run_events(pw, {40: [["message", "Checking file systems"]], 60: [["password", "Passphrase", "5"]]},
                  120, {120}, lambda f: pw_frames.__setitem__(f, pw.render()))
    qml = os.path.join(root, "look-and-feel", "org.bass.desktop", "contents", "splash", "Splash.qml")
    shots = render_splash(qml, (2560, 1080), [(1, 0.15), (3, 1.0), (5, 0.9)]) + \
        render_splash(qml, (1920, 1080), [(3, 1.0)])
    # over the desktop it opens onto (the Bass wallpaper), as on screen
    splash = []
    for im in shots:
        desk = cover(Image.open(WALLPAPER), *im.size).convert("RGBA")
        splash.append(Image.alpha_composite(desk, im).convert("RGB"))
    lg = os.path.join(root, "login")
    tiles = []
    for f in frames:
        tiles.append((f"Plymouth frame {f} ({f / 50:.1f} s) 2560x1080", got[f][0]))
        tiles.append((f"Plymouth frame {f} 1920x1080 (same boot)", got[f][1]))
    tiles.append(("Plymouth: password prompt + message, 2560x1080", pw_frames[120][0]))
    tiles.append(("Plymouth: password prompt + message, 1920x1080", pw_frames[120][1]))
    for w, h in LOGIN_SIZES:
        tiles.append((f"SDDM / lock background {w}x{h}", Image.open(os.path.join(lg, f"bass-login-{w}x{h}.png"))))
    tiles.append(("SDDM at 1920x1080 (Breeze crops the 2560 image)", cover(Image.open(os.path.join(lg, "bass-login-2560x1080.png")), 1920, 1080)))
    tiles.append(("Plasma splash 2560x1080, fading in (0.15 s)", splash[0]))
    tiles.append(("Plasma splash 2560x1080 (1.0 s)", splash[1]))
    tiles.append(("Plasma splash 2560x1080, stage 5: half way through fading out to the desktop", splash[2]))
    tiles.append(("Plasma splash 1920x1080 (1.0 s)", splash[3]))
    cell_w, cell_h, pad, label = 860, 363, 16, 22
    cols = 2
    rows = (len(tiles) + cols - 1) // cols
    out = Image.new("RGB", (cols * (cell_w + pad) + pad, rows * (cell_h + label + pad) + pad), (30, 30, 36))
    d = ImageDraw.Draw(out)
    for n, (name, im) in enumerate(tiles):
        r, c = divmod(n, cols)
        x, y = pad + c * (cell_w + pad), pad + r * (cell_h + label + pad)
        sc = min(cell_w / im.width, cell_h / im.height)
        th = im.convert("RGB").resize((round(im.width * sc), round(im.height * sc)), Image.LANCZOS)
        out.paste(th, (x + (cell_w - th.width) // 2, y + label))
        d.text((x, y + 4), name, fill=(220, 220, 230))
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    out.save(path)
    return path


def main(argv):
    args = argv[1:]
    sheet_path = None
    if "--sheet" in args:
        i = args.index("--sheet")
        sheet_path = args[i + 1]
        del args[i:i + 2]
    root = args[0] if args else BRANDING
    for path, arr in outputs(root).items():
        to_png(arr, path)
    if sheet_path:
        if args:  # the sheet renders the scripts too: copy them next to the new art
            import shutil
            for rel in ("plymouth/bass/bass.script", "plymouth/bass/bass.plymouth",
                        "look-and-feel/org.bass.desktop/contents/splash/Splash.qml"):
                shutil.copyfile(os.path.join(BRANDING, rel), os.path.join(root, rel))
        print(sheet(root, sheet_path))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
