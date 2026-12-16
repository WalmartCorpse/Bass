"""The shutdown countdown: `python3 -m bass_cc.countdown [--seconds N] [--cancel-file PATH]`.

`bass voice shutdown` ("Bass, kill frequency") shows it before anything
closes. It counts down from 10 in a small window that stays on top (it is
never fullscreen) and is easy to stop: any key, a click anywhere in it, the
Cancel button, closing it, or "Bass, cancel" (another tap of the voice key
writes the cancel file, which the window checks ten times a second).

Contract with bass voice shutdown:
  exit 0   the time ran out: Bass closes Steam, then shuts down
  exit 1   cancelled: nothing shuts down
  exit 2   bad arguments or the window could not be shown: nothing shuts
           down either (only 0 ever leads to a shutdown)
Nothing is printed on stdout; no sound (Bass never talks back).
"""

from __future__ import annotations

import math
import os
import sys
import time
from typing import Callable

from PySide6.QtCore import QEvent, QObject, Qt, QTimer
from PySide6.QtGui import QColor, QIcon, QPalette
from PySide6.QtWidgets import (
    QApplication,
    QDialog,
    QHBoxLayout,
    QLabel,
    QProgressBar,
    QPushButton,
    QVBoxLayout,
)

ICON = "bass-voice"
SECONDS = 10
POLL_MS = 100

# The Bass look (as the game-start window).
BG = "#0b0d14"
CARD = "#121420"
LINE = "#20233a"
FIELD = "#1a1d2c"
TEXT = "#e2e4f0"
FAINT = "#8c90a5"
PURPLE = "#8b5cf6"
PURPLE_HI = "#a78bfa"
CYAN = "#22d3ee"

STYLE = f"""
QDialog#countdown {{ background: {BG}; border: 1px solid {LINE}; }}
QLabel {{ color: {TEXT}; background: transparent; }}
QLabel#title {{ font-size: 22px; font-weight: 700; }}
QLabel#number {{ color: {PURPLE_HI}; font-size: 72px; font-weight: 800; }}
QLabel#detail {{ color: {TEXT}; font-size: 14px; }}
QLabel#hint {{ color: {FAINT}; font-size: 13px; }}
QProgressBar {{ background: {FIELD}; border: none; border-radius: 3px; max-height: 6px; min-height: 6px; }}
QProgressBar::chunk {{ background: {PURPLE}; border-radius: 3px; }}
QPushButton#cancel {{ background: {PURPLE}; color: white; font-size: 16px; font-weight: 700; border: 2px solid {PURPLE};
                     border-radius: 12px; padding: 10px 44px; }}
QPushButton#cancel:hover {{ background: {PURPLE_HI}; border-color: {PURPLE_HI}; }}
QPushButton#cancel:focus {{ border: 2px solid {CYAN}; }}
"""


def _dark_palette() -> QPalette:
    p = QPalette()
    for role, c in ((QPalette.Window, BG), (QPalette.Base, FIELD), (QPalette.AlternateBase, CARD),
                    (QPalette.WindowText, TEXT), (QPalette.Text, TEXT), (QPalette.ButtonText, TEXT),
                    (QPalette.Button, FIELD), (QPalette.Highlight, PURPLE), (QPalette.HighlightedText, "#ffffff")):
        p.setColor(role, QColor(c))
    return p


def _label(text: str, name: str) -> QLabel:
    lab = QLabel(text)
    lab.setObjectName(name)
    lab.setAlignment(Qt.AlignHCenter)
    return lab


class CountdownWindow(QDialog):
    def __init__(self, seconds: float = SECONDS, cancel_file: str | None = None,
                 clock: Callable[[], float] = time.monotonic, parent=None):
        super().__init__(parent)
        self.seconds = float(seconds)
        self.cancel_file = cancel_file
        self.clock = clock
        self.outcome: str | None = None  # "timeout" (shut down) or "cancel"
        self.setObjectName("countdown")
        self.setWindowTitle("Shutting down - Bass")
        self.setWindowIcon(QIcon.fromTheme(ICON))
        self.setWindowFlag(Qt.WindowStaysOnTopHint, True)
        self.setPalette(_dark_palette())
        self.setStyleSheet(STYLE)
        self.setFixedWidth(440)

        lay = QVBoxLayout(self)
        lay.setContentsMargins(28, 24, 28, 22)
        lay.setSpacing(8)
        head = QHBoxLayout()
        head.setSpacing(10)
        head.addStretch(1)
        icon = QLabel()
        pm = self.windowIcon().pixmap(32, 32)
        if not pm.isNull():
            icon.setPixmap(pm)
            head.addWidget(icon)
        self.title = _label("Shutting down", "title")
        head.addWidget(self.title)
        head.addStretch(1)
        lay.addLayout(head)
        self.number = _label("", "number")
        lay.addWidget(self.number)
        self.bar = QProgressBar()
        self.bar.setTextVisible(False)
        self.bar.setRange(0, 1000)
        lay.addWidget(self.bar)
        lay.addSpacing(6)
        self.detail = _label("Steam and your games close first.", "detail")
        lay.addWidget(self.detail)
        self.hint = _label("Any key or click cancels, or say \u201cBass, cancel\u201d.", "hint")
        self.hint.setWordWrap(True)
        lay.addWidget(self.hint)
        lay.addSpacing(8)
        row = QHBoxLayout()
        row.addStretch(1)
        self.cancel_button = QPushButton("Cancel")
        self.cancel_button.setObjectName("cancel")
        self.cancel_button.setCursor(Qt.PointingHandCursor)
        self.cancel_button.setDefault(True)
        self.cancel_button.clicked.connect(self.cancel)
        row.addWidget(self.cancel_button)
        row.addStretch(1)
        lay.addLayout(row)

        # Any key or click anywhere in the window: seen before any child
        # widget gets it (an application-wide filter while the window is up).
        app = QApplication.instance()
        if app is not None:
            app.installEventFilter(self)
        self.start = self.clock()
        self.timer = QTimer(self)
        self.timer.setInterval(POLL_MS)
        self.timer.timeout.connect(self._tick)
        self._show(self.seconds)
        self.timer.start()
        self.cancel_button.setFocus()

    # -- countdown --------------------------------------------------------------------
    def remaining(self) -> float:
        return max(0.0, self.seconds - (self.clock() - self.start))

    def _show(self, left: float):
        self.number.setText(str(math.ceil(left - 1e-9)))
        self.bar.setValue(int(1000 * left / self.seconds) if self.seconds > 0 else 0)

    def _tick(self):
        if self.outcome is not None:
            return
        if self.cancel_file and os.path.exists(self.cancel_file):
            self.cancel()
            return
        left = self.remaining()
        if left <= 0:
            self._finish("timeout")
        else:
            self._show(left)

    # -- cancel -------------------------------------------------------------------------
    def eventFilter(self, obj: QObject, ev: QEvent) -> bool:
        if self.outcome is None and ev.type() in (QEvent.KeyPress, QEvent.MouseButtonPress):
            w = obj if obj is self else getattr(obj, "window", lambda: None)()
            if w is self:
                self.cancel()
                return True
        return False

    def cancel(self):
        self._finish("cancel")

    def reject(self):  # Esc
        self.cancel()

    def closeEvent(self, ev):
        self.cancel()
        ev.accept()

    def _finish(self, how: str):
        if self.outcome is not None:
            return
        self.outcome = how
        self.timer.stop()
        app = QApplication.instance()
        if app is not None:
            app.removeEventFilter(self)
        self.hide()
        self.done(self.exit_code())

    def exit_code(self) -> int:
        return 0 if self.outcome == "timeout" else 1


def run(seconds: float = SECONDS, cancel_file: str | None = None,
        on_show: Callable[[CountdownWindow], None] | None = None) -> int:
    """Show the countdown. 0 = time ran out (shut down), 1 = cancelled."""
    w = CountdownWindow(seconds, cancel_file)
    w.show()
    w.raise_()
    w.activateWindow()
    if on_show is not None:
        QTimer.singleShot(0, lambda: on_show(w))
    w.exec()
    return w.exit_code()


def _args(argv: list[str]) -> tuple[float, str | None]:
    seconds, cancel_file = float(SECONDS), None
    it = iter(argv[1:])
    for a in it:
        if a == "--seconds":
            seconds = float(next(it))
            if not math.isfinite(seconds) or seconds < 0:
                raise ValueError("bad --seconds")
        elif a == "--cancel-file":
            cancel_file = next(it)
        else:
            raise ValueError(f"unknown argument {a}")
    return seconds, cancel_file


def main(argv: list[str] | None = None) -> int:
    argv = list(sys.argv if argv is None else argv)
    try:
        seconds, cancel_file = _args(argv)
    except (ValueError, StopIteration):
        print("usage: python3 -m bass_cc.countdown [--seconds N] [--cancel-file PATH]  (run by bass voice shutdown)",
              file=sys.stderr)
        return 2
    try:
        app = QApplication.instance() or QApplication(argv[:1])
        app.setDesktopFileName("org.bass.voice")
        app.setPalette(_dark_palette())
        return run(seconds, cancel_file)
    except Exception as e:  # no window, no shutdown
        print(f"bass countdown: {e}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
