"""The shutdown countdown: `python3 -m bass_cc.countdown [--seconds N] [--cancel-file PATH]`.

`bass voice shutdown` ("Bass, kill frequency") shows it before anything
closes. It counts down from 10 in a small window that stays on top (it is
never fullscreen) and is easy to stop: any key, a click anywhere in it, the
Cancel button, closing it, or "Bass, cancel" (another tap of the voice key
writes the cancel file, which the window checks ten times a second).

It fails closed: a countdown the owner may not be able to see or stop never
shuts down. The window must become the active window within 1.5 s (with a
fullscreen game in front, keys would go to the game); it must still be
active when the time runs out; and losing the focus to another window
counts as a click elsewhere, i.e. cancel. KWin keeps it above fullscreen
windows and lets it take the focus through Bass's window rule
(/etc/xdg/kwinrulesrc, app id org.bass.voice).

Contract with bass voice shutdown:
  exit 0   the time ran out with the window shown and active: Bass closes
           Steam, then shuts down
  exit 1   cancelled: nothing shuts down
  exit 2   bad arguments, Qt (PySide6) could not be loaded, or the window
           could not be shown or never got the focus: nothing shuts down
           either (only 0 ever leads to a shutdown)
Nothing is printed on stdout; no sound (Bass never talks back).
"""

from __future__ import annotations

import math
import sys
from typing import TYPE_CHECKING, Any, Callable

if TYPE_CHECKING:  # the window module needs Qt; it is imported only when used
    from .countdown_window import CountdownWindow

ICON = "bass-voice"
APP_ID = "org.bass.voice"  # the Wayland app id the KWin rule matches
SECONDS = 10
POLL_MS = 100
ACTIVATE_WITHIN = 1.5  # seconds for the window to get the focus, else exit 2

# The window lives in bass_cc.countdown_window (Qt). This module imports no Qt
# at the top, so a missing or broken PySide6 is caught in main() (exit 2).
_GUI_NAMES = ("CountdownWindow", "_dark_palette")


def _gui():
    from . import countdown_window
    return countdown_window


def __getattr__(name: str) -> Any:  # bass_cc.countdown.CountdownWindow etc., on first use
    if name in _GUI_NAMES:
        return getattr(_gui(), name)
    raise AttributeError(f"module {__name__!r} has no attribute {name!r}")


def hint_text(key: str | None) -> str:
    """How to cancel; the voice key as configured (first one), if any."""
    key = (key or "").split("\t")[0].strip()
    if not key or key.lower() == "none":
        return "Any key or click cancels."
    return f"Any key or click cancels, or tap {key} and say \u201cBass, cancel\u201d."


def run(seconds: float = SECONDS, cancel_file: str | None = None,
        on_show: Callable[[CountdownWindow], None] | None = None, key: str | None = None) -> int:
    """Show the countdown. 0 = time ran out (shut down), 1 = cancelled, 2 = never got the focus."""
    from PySide6.QtCore import QTimer
    window_class = globals().get("CountdownWindow") or _gui().CountdownWindow
    w = window_class(seconds, cancel_file, key=key)
    w.show()
    w.raise_()
    w.activateWindow()
    if on_show is not None:
        QTimer.singleShot(0, lambda: on_show(w))
    w.exec()
    return w.exit_code()


def _args(argv: list[str]) -> tuple[float, str | None, str | None]:
    seconds, cancel_file, key = float(SECONDS), None, None
    it = iter(argv[1:])
    for a in it:
        if a == "--seconds":
            seconds = float(next(it))
            if not math.isfinite(seconds) or seconds < 0:
                raise ValueError("bad --seconds")
        elif a == "--cancel-file":
            cancel_file = next(it)
        elif a == "--key":
            key = next(it)
        else:
            raise ValueError(f"unknown argument {a}")
    return seconds, cancel_file, key


def main(argv: list[str] | None = None) -> int:
    argv = list(sys.argv if argv is None else argv)
    try:
        seconds, cancel_file, key = _args(argv)
    except (ValueError, StopIteration):
        print("usage: python3 -m bass_cc.countdown [--seconds N] [--cancel-file PATH] [--key KEY]"
              "  (run by bass voice shutdown)",
              file=sys.stderr)
        return 2
    try:  # Qt is loaded here: any failure, an import one too, is "couldn't show it"
        from PySide6.QtWidgets import QApplication
        app = QApplication.instance() or QApplication(argv[:1])
        app.setDesktopFileName(APP_ID)
        app.setPalette((globals().get("_dark_palette") or _gui()._dark_palette)())
        return run(seconds, cancel_file, key=key)
    except Exception as e:  # no window, no shutdown
        print(f"bass countdown: {e}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
