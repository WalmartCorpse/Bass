"""The shutdown countdown (bass_cc.countdown), started by `bass voice shutdown`.

Contract: exit 0 only when the 10 s ran out (then Bass shuts down); any key,
a click anywhere in the window, Cancel, closing it or the voice cancel file
($XDG_RUNTIME_DIR/bass/voice.cancel, "Bass, cancel") cancel it: exit 1.
Bad arguments or a broken window: exit 2 (Bass does not shut down).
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


def window(qapp, seconds=10, cancel_file=None, clock=None):
    from bass_cc.countdown import CountdownWindow
    w = CountdownWindow(seconds=seconds, cancel_file=cancel_file, clock=clock or Clock())
    w.show()
    return w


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
