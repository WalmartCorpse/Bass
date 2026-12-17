"""Entry point of bass-game-start, free of Qt.

The arguments are checked BEFORE Qt is imported, so bad arguments are exit 2
with the usage line even where PySide6 is not installed. If Qt itself cannot
be imported the window cannot be shown: exit 2 as well (bass-game treats any
non-zero code as "play with the defaults").
"""
from __future__ import annotations

import sys

USAGE = "usage: bass-game-start <steam appid>  (run by bass-game)"
NO_WINDOW = 2  # bad arguments, or no Qt to show the window with


def valid_args(argv: list[str]) -> bool:
    # 0 is a non-Steam shortcut: no game to ask about (bass-game skips it too).
    return len(argv) == 2 and argv[1].isdigit() and len(argv[1]) <= 10 and int(argv[1]) != 0


def main(argv: list[str] | None = None) -> int:
    argv = list(sys.argv if argv is None else argv)
    if not valid_args(argv):
        print(USAGE, file=sys.stderr)
        return NO_WINDOW
    try:
        from . import gamestart
    except ImportError as e:
        print(f"bass-game-start: cannot load the window (is PySide6 installed?): {e}", file=sys.stderr)
        return NO_WINDOW
    return gamestart.main(argv)
