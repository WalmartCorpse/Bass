"""The "Which one?" list: `python3 -m bass_cc.voicepick --list FILE --out FILE [--seconds N]`.

`bass voice listen` shows it when what the owner said fits several things
("Bass, open Minecraft" with many packs). Bass keeps listening meanwhile: a
name, part of one or a number picks. A click, or typing the number and Enter,
does too; Esc or closing it cancels.

--list FILE  one "id<TAB>name<TAB>detail" line per row; read again when it
             changes, so the list gets shorter as the owner narrows it down.
--out FILE   the picked id is written here.
Exit: 0 picked, 1 closed or timed out, 2 could not be shown.
Same Wayland app id as the countdown (org.bass.voice), so Bass's KWin rule
keeps it above a fullscreen game with the focus.
"""

from __future__ import annotations

import sys
from pathlib import Path

APP_ID = "org.bass.voice"
SECONDS = 60


def read_rows(path: str) -> list[tuple[str, str, str]]:
    rows = []
    for line in Path(path).read_text(encoding="utf-8").splitlines():
        parts = (line.split("\t") + ["", ""])[:3]
        if parts[0]:
            rows.append((parts[0], parts[1], parts[2]))
    return rows


def _args(argv: list[str]) -> tuple[str, str, float]:
    opts = dict(zip(argv[1::2], argv[2::2]))
    if len(argv) % 2 == 0 or set(opts) - {"--list", "--out", "--seconds"}:
        raise ValueError
    return opts["--list"], opts["--out"], float(opts.get("--seconds", SECONDS))


def main(argv: list[str] | None = None) -> int:
    argv = list(sys.argv if argv is None else argv)
    try:
        list_file, out_file, seconds = _args(argv)
    except (ValueError, KeyError):
        print("usage: python3 -m bass_cc.voicepick --list FILE --out FILE [--seconds N]"
              "  (run by bass voice listen)", file=sys.stderr)
        return 2
    try:
        from PySide6.QtWidgets import QApplication

        from .countdown_window import _dark_palette
        from .voicepick_window import PickWindow
        app = QApplication.instance() or QApplication(argv[:1])
        app.setDesktopFileName(APP_ID)
        app.setPalette(_dark_palette())
        w = PickWindow(list_file, seconds)
        w.show()
        w.raise_()
        w.activateWindow()
        w.exec()
        if w.picked is None:
            return 1
        Path(out_file).write_text(w.picked + "\n", encoding="utf-8")
        return 0
    except Exception as e:  # noqa: BLE001
        print(f"bass voicepick: {e}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
