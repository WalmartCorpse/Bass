"""Loading screens (1.3): the Plymouth theme, run by scripts/plymouth-preview.py, and
the Plasma splash (Splash.qml) loaded offscreen. Both must show the same picture."""

import importlib.util
from pathlib import Path

import numpy as np
import pytest

pytest.importorskip("PySide6")
pytest.importorskip("PIL")

ROOT = Path(__file__).resolve().parents[2]
BR = ROOT / "packages" / "bass-branding"
THEME = BR / "plymouth" / "bass"
SPLASH = BR / "look-and-feel" / "org.bass.desktop" / "contents" / "splash" / "Splash.qml"
BOTH = [(2560, 1080), (1920, 1080)]


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


pp = load("plymouth_preview", ROOT / "scripts" / "plymouth-preview.py")
ms = load("make_splash", ROOT / "scripts" / "make-splash.py")


def plymouth_frames(displays, frames, events=None):
    sim = pp.Sim(str(THEME), displays)
    got = {}
    pp.run_events(sim, events or {}, max(frames), set(frames),
                  lambda f: got.__setitem__(f, [np.asarray(i, np.int16) for i in sim.render()]))
    return sim, got


def bright(img, thresh=60):
    """Mask of pixels clearly lighter than the dark background."""
    return img.max(axis=2) > thresh


def test_plymouth_picture_is_centred_on_both_screens():
    # Plymouth shares one canvas between displays: placing from Window.GetX() pushes
    # the picture off centre on the smaller one (the 1.2 script did).
    _, got = plymouth_frames(BOTH, [100])
    for (w, h), img in zip(BOTH, got[100]):
        ys, xs = np.nonzero(bright(img))
        assert len(xs) > 1000
        assert abs((xs.min() + xs.max()) / 2 - w / 2) <= 2, (w, xs.min(), xs.max())
        # the mark sits in the middle of the screen
        logo = bright(img[h // 2 - 108:h // 2 + 108, w // 2 - 108:w // 2 + 108])
        assert logo.sum() > 3000


def test_plymouth_meter_moves_left_to_right():
    sim = pp.Sim(str(THEME), BOTH[:1])
    crest = []
    for f in range(1, 151):
        sim.refresh()
        if f in (100, 125, 150):
            lv = [sim.interp.glob["level"][str(i)] for i in range(31)]
            crest.append(int(np.argmax(lv)))
    assert crest[0] < crest[1] < crest[2], crest


def test_plymouth_redraws_only_what_changes():
    # Plymouth redraws a sprite on every SetImage and on opacity changes over 0.01:
    # the 640x640 glow and the mark change only in 1/32 steps of the meter's energy,
    # and a column's images are set only when its lit segments change.
    sim = pp.Sim(str(THEME), BOTH[:1])
    glow = next(sp for sp in sim.sprites if sp.image is not None and sp.image.im.width == 640)
    for _ in range(40):           # past the fade-in
        sim.refresh()
    sets_before = [sp.image_sets for sp in sim.sprites]
    seen, changes, last = set(), 0, glow.opacity
    for _ in range(200):
        sim.refresh()
        seen.add(glow.opacity)
        changes += abs(glow.opacity - last) > 0.01
        last = glow.opacity
    assert len(seen) <= 33
    assert changes <= 50, changes
    per_sprite = [sp.image_sets - b for sp, b in zip(sim.sprites, sets_before)]
    assert max(per_sprite) < 100, max(per_sprite)


def test_make_splash_meter_matches_the_script():
    # make-splash.py (login picture) and bass.script step the same meter
    sim = pp.Sim(str(THEME), BOTH[:1])
    for _ in range(120):
        sim.refresh()
    level, peak = ms.meter(120)
    got = [sim.interp.glob["level"][str(i)] for i in range(ms.BARS)]
    got_peak = [sim.interp.glob["peak"][str(i)] for i in range(ms.BARS)]
    assert np.allclose(got, level, atol=1e-9)
    assert np.allclose(got_peak, peak, atol=1e-9)


def test_plymouth_password_prompt_and_messages_show_and_go():
    events = {20: [["message", "Checking disk"]], 30: [["password", "Passphrase", "4"]],
              60: [["normal"]], 61: [["hide-message", "Checking disk"]]}
    _, got = plymouth_frames(BOTH[:1], [50, 100], events)
    w, h = BOTH[0]
    below = (slice(h // 2 + 290, h), slice(0, w))      # under the meter
    assert bright(got[50][0][below], 150).sum() > 200  # prompt + message text
    assert bright(got[100][0][below], 150).sum() == 0


def test_plymouth_survives_a_display_hotplug():
    sim = pp.Sim(str(THEME), [(1920, 1080)])
    for _ in range(10):
        sim.refresh()
    sim.hotplug(BOTH)
    for _ in range(40):
        sim.refresh()
    img = np.asarray(sim.render()[0], np.int16)
    xs = np.nonzero(bright(img))[1]
    assert abs((xs.min() + xs.max()) / 2 - 1280) <= 2


@pytest.fixture(scope="module")
def splash():
    from PySide6.QtQuick import QQuickWindow, QSGRendererInterface
    from PySide6.QtWidgets import QApplication
    QQuickWindow.setGraphicsApi(QSGRendererInterface.GraphicsApi.Software)
    QApplication.instance() or QApplication([])
    return lambda size, shots: ms.render_splash(str(SPLASH), size, shots)


def test_splash_qml_loads_offscreen_and_has_the_ksplash_stage_property(splash):
    from PySide6.QtCore import QUrl
    from PySide6.QtQuick import QQuickView
    view = QQuickView()
    view.setSource(QUrl.fromLocalFile(str(SPLASH)))
    assert view.status() == QQuickView.Ready, [e.toString() for e in view.errors()]
    root = view.rootObject()
    assert root.property("stage") == 0
    root.setProperty("stage", 3)
    assert root.property("leaving") is False
    root.setProperty("stage", 5)          # Plasma ready: fade out
    assert root.property("leaving") is True
    view.close()


def test_splash_is_gone_within_two_seconds():
    text = SPLASH.read_text()
    assert "interval: 1600" in text
    assert "duration: 250" in text        # 1.6 s + 0.25 s fade < 2 s


def test_splash_shows_the_boot_picture(splash):
    # Splash.qml at 1.0 s draws what bass.script draws at frame 50, on both screens
    _, got = plymouth_frames(BOTH, [50])
    for n, size in enumerate(BOTH):
        q = np.asarray(splash(size, [(3, 1.0)])[0].convert("RGB"), np.int16)
        d = np.abs(q - got[50][n])
        assert d.max() <= 12, (size, d.max())
