"""The shutdown countdown (bass_cc.countdown), started by `bass voice shutdown`.

Contract: exit 0 only when the 10 s ran out with the window shown and active
(then Bass shuts down); any key, a click anywhere in the window, Cancel,
closing it, the focus going to another window or the voice cancel file
($XDG_RUNTIME_DIR/bass/voice.cancel, "Bass, cancel") cancel it: exit 1.
Bad arguments, a broken window or one that never got the focus (e.g. behind
a fullscreen game): exit 2 (Bass does not shut down).
"""

from pathlib import Path

import pytest

pytest.importorskip("PySide6")

from PySide6.QtCore import QPoint, Qt
from PySide6.QtGui import QIcon
from PySide6.QtTest import QTest
from PySide6.QtWidgets import QApplication

ICONS = Path(__file__).resolve().parents[2] / "packages" / "bass-branding" / "icons"


@pytest.fixture(scope="module")
def qapp():
    return QApplication.instance() or QApplication([])


class Clock:
    def __init__(self):
        self.t = 100.0

    def __call__(self):
        return self.t


def window(qapp, seconds=10, cancel_file=None, clock=None, key="Meta+Z"):
    from bass_cc.countdown import CountdownWindow
    w = CountdownWindow(seconds=seconds, cancel_file=cancel_file, clock=clock or Clock(), key=key)
    w.show()
    assert QTest.qWaitForWindowActive(w, 2000)
    return w


def never_active(monkeypatch):
    """A window the compositor never gives the focus (e.g. behind a fullscreen game)."""
    from bass_cc import countdown
    real = countdown.CountdownWindow._activation
    monkeypatch.setattr(countdown.CountdownWindow, "_activation",
                        lambda self, active: None if active else real(self, active))
    monkeypatch.setattr(countdown, "ACTIVATE_WITHIN", 0.2)


def test_counts_down_from_10_and_says_what_happens(qapp):
    clock = Clock()
    w = window(qapp, clock=clock)
    assert w.number.text() == "10"
    assert "Shutting down" in w.title.text()
    assert "Steam" in w.detail.text()
    clock.t += 1.0
    w._tick()
    assert w.number.text() == "9"
    clock.t += 3.4
    w._tick()
    assert w.number.text() == "6"  # rounds up: 5.6 s left shows 6
    assert w.outcome is None


def test_time_up_is_the_only_way_to_shut_down(qapp):
    clock = Clock()
    w = window(qapp, clock=clock)
    clock.t += 9.9
    w._tick()
    assert w.outcome is None
    clock.t += 0.1
    w._tick()
    assert w.outcome == "timeout"
    assert w.exit_code() == 0


@pytest.mark.parametrize("key", [Qt.Key_A, Qt.Key_Space, Qt.Key_Return, Qt.Key_Escape, Qt.Key_Shift,
                                 Qt.Key_Meta, Qt.Key_F5])
def test_any_key_cancels(qapp, key):
    w = window(qapp)
    QTest.keyClick(w, key)
    assert w.outcome == "cancel"
    assert w.exit_code() == 1


def test_a_key_on_the_cancel_button_cancels(qapp):
    w = window(qapp)
    QTest.keyClick(w.cancel_button, Qt.Key_X)
    assert w.outcome == "cancel"


@pytest.mark.parametrize("where", ["window", "number", "title"])
@pytest.mark.parametrize("button", [Qt.LeftButton, Qt.RightButton, Qt.MiddleButton])
def test_a_click_anywhere_cancels(qapp, where, button):
    w = window(qapp)
    target = {"window": w, "number": w.number, "title": w.title}[where]
    QTest.mouseClick(target, button, Qt.NoModifier, QPoint(5, 5))
    assert w.outcome == "cancel"
    assert w.exit_code() == 1


def test_the_cancel_button_cancels(qapp):
    w = window(qapp)
    assert w.cancel_button.text() == "Cancel"
    w.cancel_button.click()
    assert w.outcome == "cancel"


def test_closing_the_window_cancels(qapp):
    w = window(qapp)
    w.close()
    assert w.outcome == "cancel"
    assert w.exit_code() == 1


def test_bass_cancel_file_cancels(qapp, tmp_path):
    f = tmp_path / "voice.cancel"
    clock = Clock()
    w = window(qapp, cancel_file=str(f), clock=clock)
    clock.t += 2
    w._tick()
    assert w.outcome is None
    f.write_text("")
    w._tick()
    assert w.outcome == "cancel"


def test_a_cancel_after_time_up_changes_nothing(qapp):
    clock = Clock()
    w = window(qapp, clock=clock)
    clock.t += 10
    w._tick()
    QTest.keyClick(w, Qt.Key_A)
    assert w.outcome == "timeout"


def test_window_is_on_top_not_fullscreen_and_uses_the_voice_icon(qapp):
    from bass_cc import countdown
    assert countdown.ICON == "bass-voice"
    old = QIcon.fallbackSearchPaths()
    QIcon.setFallbackSearchPaths([str(ICONS)])
    try:
        w = window(qapp)
        assert not w.windowIcon().isNull()
    finally:
        QIcon.setFallbackSearchPaths(old)
    assert w.windowFlags() & Qt.WindowStaysOnTopHint
    assert not w.isFullScreen()
    assert w.width() < 700 and w.height() < 500
    assert w.windowTitle() == "Shutting down - Bass"
    assert w.cancel_button.hasFocus() or w.cancel_button.isDefault()


def test_run_returns_0_when_the_time_runs_out(qapp):
    from bass_cc.countdown import run
    assert run(seconds=0.3) == 0


def test_run_returns_1_when_cancelled(qapp, tmp_path):
    from bass_cc.countdown import run
    assert run(seconds=5, on_show=lambda w: QTest.keyClick(w, Qt.Key_Q)) == 1
    f = tmp_path / "voice.cancel"
    assert run(seconds=5, cancel_file=str(f), on_show=lambda w: f.write_text("")) == 1


@pytest.mark.parametrize("argv", [["x", "--seconds"], ["x", "--seconds", "abc"], ["x", "--seconds", "-1"],
                                  ["x", "--bogus"], ["x", "--cancel-file"]])
def test_bad_arguments_exit_2(qapp, argv):
    from bass_cc.countdown import main
    assert main(argv) == 2


def test_main_runs_the_countdown(qapp, tmp_path):
    from bass_cc.countdown import main
    assert main(["bass-countdown", "--seconds", "0.2", "--cancel-file", str(tmp_path / "c")]) == 0


def test_a_broken_window_is_exit_2_never_0(qapp, monkeypatch):
    from bass_cc import countdown

    def boom(*a, **k):
        raise RuntimeError("no display")
    monkeypatch.setattr(countdown, "CountdownWindow", boom)
    assert countdown.main(["bass-countdown", "--seconds", "1"]) == 2


# -- fail closed: a countdown the owner may not see never shuts down ------------------------

def test_a_window_that_never_gets_the_focus_exits_2(qapp, monkeypatch):
    never_active(monkeypatch)
    from bass_cc.countdown import CountdownWindow
    w = CountdownWindow(seconds=10, clock=Clock())
    w.show()
    QTest.qWait(500)
    assert not w.activated
    assert w.outcome == "unshown"
    assert w.exit_code() == 2


def test_run_never_returns_0_without_the_focus(qapp, monkeypatch):
    never_active(monkeypatch)
    from bass_cc.countdown import run
    assert run(seconds=0.1) == 2  # time up before the focus deadline: still not 0
    assert run(seconds=5) == 2


def test_time_up_while_not_the_active_window_is_not_a_shutdown(qapp):
    from bass_cc.countdown import CountdownWindow
    clock = Clock()
    w = CountdownWindow(seconds=10, clock=clock)  # never shown
    w.activated = True
    clock.t += 10
    w._tick()
    assert w.outcome == "unshown"
    assert w.exit_code() == 2


def test_losing_the_focus_to_another_window_cancels(qapp):
    from PySide6.QtWidgets import QWidget
    w = window(qapp)
    other = QWidget()
    other.show()
    other.activateWindow()
    assert QTest.qWaitForWindowActive(other, 2000)
    assert w.outcome == "cancel"
    assert w.exit_code() == 1
    other.close()


def test_the_window_has_the_app_id_of_the_kwin_rule(qapp):
    from bass_cc import countdown
    assert countdown.APP_ID == "org.bass.voice"
    rules = (Path(__file__).resolve().parents[2] / "packages" / "bass-settings" / "kwin" / "kwinrulesrc").read_text()
    assert "wmclass=org.bass.voice\n" in rules


# -- the hint names the voice key ------------------------------------------------------------

@pytest.mark.parametrize("key,text", [
    ("Meta+Z", "Any key or click cancels, or tap Meta+Z and say \u201cBass, cancel\u201d."),
    ("Meta+Shift+V\tMeta+X", "Any key or click cancels, or tap Meta+Shift+V and say \u201cBass, cancel\u201d."),
    ("none", "Any key or click cancels."),
    ("", "Any key or click cancels."),
    (None, "Any key or click cancels."),
])
def test_hint_text(qapp, key, text):
    from bass_cc.countdown import hint_text
    assert hint_text(key) == text
    w = window(qapp, key=key)
    assert w.hint.text() == text.replace("Bass, cancel", "Bass,\u00a0cancel")


def test_main_takes_the_key(qapp, tmp_path, monkeypatch):
    from bass_cc import countdown
    seen = {}

    def fake_run(seconds, cancel_file, key=None):
        seen.update(seconds=seconds, cancel_file=cancel_file, key=key)
        return 0
    monkeypatch.setattr(countdown, "run", fake_run)
    assert countdown.main(["x", "--seconds", "10", "--cancel-file", "c", "--key", "Meta+Z"]) == 0
    assert seen == {"seconds": 10.0, "cancel_file": "c", "key": "Meta+Z"}
    assert countdown.main(["x", "--key"]) == 2


# -- no Qt at all: "couldn't show" (2), never "cancelled" (1) or a shutdown (0) ---------------

def test_pyside6_missing_exits_2_from_the_real_entry_point(tmp_path):
    import os
    import subprocess
    import sys
    fake = tmp_path / "fake" / "PySide6"
    fake.mkdir(parents=True)
    (fake / "__init__.py").write_text("raise ImportError('PySide6 is broken')\n")
    pysrc = Path(__file__).resolve().parents[2] / "packages" / "bass-controlcenter" / "pysrc"
    env = dict(os.environ, PYTHONPATH=f"{tmp_path / 'fake'}{os.pathsep}{pysrc}", QT_QPA_PLATFORM="offscreen")
    p = subprocess.run([sys.executable, "-m", "bass_cc.countdown", "--seconds", "0.2"], env=env,
                       capture_output=True, text=True, timeout=30)
    assert p.returncode == 2, p.stderr
    assert "PySide6 is broken" in p.stderr


def test_pyside6_import_failure_in_main_exits_2(qapp, monkeypatch):
    import sys
    from bass_cc import countdown
    monkeypatch.setitem(sys.modules, "PySide6.QtWidgets", None)
    assert countdown.main(["bass-countdown", "--seconds", "0.2"]) == 2


def test_the_entry_module_does_not_import_qt():
    import ast
    src = (Path(__file__).resolve().parents[2] / "packages" / "bass-controlcenter" / "pysrc" / "bass_cc"
           / "countdown.py").read_text()
    top = [n for n in ast.parse(src).body if isinstance(n, (ast.Import, ast.ImportFrom))]
    assert not [n for n in top if "PySide6" in ast.dump(n)]
