"""The "Teach Bass your voice" window: `python3 -m bass_cc.voiceteach ENGINE [name ...]`.

Started by `bass voice teach`, which keeps Discord muted (and the vacuum
quiet) while it is open. ENGINE is bass-voice-teach; it records, listens and
learns, and tells this window what to show (one JSON object per line).
Nothing is recorded before Start is pressed. Closing it ends the engine and
keeps nothing.
"""

from __future__ import annotations

import html
import json
import sys

from PySide6.QtCore import QProcess, QProcessEnvironment, Qt
from PySide6.QtGui import QIcon
from PySide6.QtWidgets import (QApplication, QDialog, QHBoxLayout, QLabel, QProgressBar, QPushButton, QVBoxLayout)

from .countdown_window import CYAN, FAINT, FIELD, PURPLE, PURPLE_HI, STYLE, TEXT, _dark_palette

INTRO = ("Bass shows a phrase. Say it the way you normally would, three times each. It takes about two minutes.\n\n"
         "Talk like you would mid-game: same mic, same spot. Discord can't hear you while this is open. "
         "Recordings are thrown away at the end; only the words Bass mixed up are kept.")
WIDTH = 620
DOTS = {"": "#3a3e5c", "now": CYAN, "ok": PURPLE, "missed": "#e0a83b"}


class TeachWindow(QDialog):
    def __init__(self, engine: list[str], parent=None):
        super().__init__(parent)
        self.setObjectName("countdown")  # the countdown's look
        self.setWindowTitle("Teach Bass your voice")
        self.setWindowIcon(QIcon.fromTheme("bass-voice"))
        self.setStyleSheet(STYLE.replace("QPushButton#cancel", "QPushButton#main") + f"""
            QLabel#say {{ color: {PURPLE_HI}; font-size: 34px; font-weight: 800; }}
            QLabel#dots {{ font-size: 30px; }}
            QLabel#rows {{ font-size: 15px; color: {TEXT}; }}
            QPushButton#other {{ background: {FIELD}; color: {TEXT}; border: none; border-radius: 12px; padding: 12px 24px; }}""")
        self.engine = engine
        self.marks: list[str] = []
        self.finished_ok = False
        self._buffer = b""
        self._error = ""
        lay = QVBoxLayout(self)
        lay.setContentsMargins(32, 26, 32, 24)
        lay.setSpacing(14)

        def label(name: str, text: str = "", align=Qt.AlignHCenter) -> QLabel:
            w = QLabel(text)
            w.setObjectName(name)
            w.setAlignment(align)
            w.setWordWrap(True)
            lay.addWidget(w)
            return w

        self.title = label("title", "Teach Bass your voice")
        self.say = label("say")
        self.dots = label("dots")
        self.rows = label("rows", align=Qt.AlignLeft)
        self.rows.setTextFormat(Qt.RichText)
        self.detail = label("detail", INTRO)
        self.bar = QProgressBar()
        self.bar.setTextVisible(False)
        lay.addWidget(self.bar)
        lay.addStretch(1)
        buttons = QHBoxLayout()
        self.other = QPushButton("Not now")
        self.other.setObjectName("other")
        self.main = QPushButton("Start")
        self.main.setObjectName("main")
        self.main.setDefault(True)
        self.other.clicked.connect(self.reject)
        self.main.clicked.connect(self.start)
        buttons.addStretch(1)
        buttons.addWidget(self.other)
        buttons.addWidget(self.main)
        buttons.addStretch(1)
        lay.addLayout(buttons)
        for w in (self.say, self.dots, self.rows, self.bar):
            w.hide()
        self.setFixedWidth(WIDTH)
        self.proc = QProcess(self)
        self.proc.setProcessEnvironment(QProcessEnvironment.systemEnvironment())
        self.proc.readyReadStandardOutput.connect(self._read)
        self.proc.readyReadStandardError.connect(self._read_error)
        self.proc.finished.connect(self._ended)
        self.proc.errorOccurred.connect(lambda _e: self._ended(1))

        self._fit()

    def _fit(self) -> None:
        """As tall as the wrapped text needs (Qt's own size hint cuts it)."""
        self.layout().activate()
        self.setFixedHeight(self.layout().totalHeightForWidth(WIDTH))

    def start(self) -> None:
        self.main.hide()
        self.other.setText("Stop")
        self.detail.setText("One moment\u2026")
        self.proc.start(self.engine[0], self.engine[1:])

    def _read_error(self) -> None:
        self._error = (self._error + bytes(self.proc.readAllStandardError()).decode("utf-8", "replace"))[-2000:]

    def _read(self) -> None:
        self._buffer += bytes(self.proc.readAllStandardOutput())
        *lines, self._buffer = self._buffer.split(b"\n")
        for line in lines:
            try:
                event = json.loads(line)
            except ValueError:
                continue
            self.on_event(event)

    def on_event(self, e: dict) -> None:
        if "plan" in e:
            self.bar.setRange(0, len(e["plan"]) * e["takes"])
            for w in (self.say, self.dots, self.bar):
                w.show()
            longest = max((p[0] for p in e["plan"]), key=len)  # one height for every phrase
            self.say.setText(f"\u201c{longest}\u201d")
            self._show_dots("")
            self._fit()
        elif "say" in e:
            if e["take"] == 1 and len(self.marks) >= 3:
                self.marks = []
            self.title.setText("Say:")
            self.say.setTextFormat(Qt.PlainText)
            self.say.setText(f"\u201c{e['say']}\u201d")
            self._show_dots("now")
            if not self.detail.text().startswith("I didn't"):
                self.detail.setText("Listening\u2026")
        elif "take_done" in e:
            if e["result"] == "silent":
                self.detail.setText("I didn't hear you. A bit louder, or closer to the mic.")
                return
            self.marks.append(e["result"])
            self.bar.setValue(self.bar.value() + 1)
            self.detail.setText("Got it." if e["result"] == "ok" else "Got it. I'll learn that one.")
            self._show_dots("")
        elif "working" in e:
            self.title.setText("Learning\u2026")
            self.say.hide()
            self.dots.hide()
            self.detail.setText("This takes a few seconds.")
            self.bar.setRange(0, 0)
        elif "done" in e:
            self.show_result(e["done"])

    def _show_dots(self, nxt: str) -> None:
        marks = (self.marks + [nxt] + ["", "", ""])[:3]
        self.dots.setText("&nbsp;".join(f"<span style='color:{DOTS[m]}'>\u25cf</span>" for m in marks))

    def show_result(self, d: dict) -> None:
        self.finished_ok = True
        for w in (self.say, self.dots, self.bar):
            w.hide()
        before, after, n = d["before"], d["after"], d["tested"]
        self.title.setText("Bass already understood you" if before == n and not d["learned"] else
                           "Bass knows your voice better now" if after > before or d["learned"] else "Not much changed")
        lines = []
        for r in d["rows"]:
            mark, color = ("\u2713", PURPLE_HI) if r["ok"] else ("\u2022", "#e0a83b")
            note = "" if r["ok"] else " \u2013 say this one slower" if r["fixed"] else " \u2013 Bass will ask which one" if r.get("asks") else " \u2013 may take two tries"
            lines.append(f"<div style='margin:3px 0'><span style='color:{color}'><b>{mark}</b></span>&nbsp; "
                         f"{html.escape(r['phrase'])}<span style='color:{FAINT}'>{note}</span></div>")
        self.rows.setText("".join(lines))
        self.rows.show()
        self.detail.setText(f"On takes it hadn't learned from: {before} of {n} right before, {after} of {n} now.")
        self.other.setText("Done")
        self._fit()

    def _ended(self, code: int, *_) -> None:
        if self.finished_ok or not self.isVisible():
            return
        for w in (self.say, self.dots, self.bar):
            w.hide()
        self.title.setText("That didn't work")
        self.detail.setText(self._error.strip().split("\n")[-1].replace("bass-voice-teach: ", "") or f"The recogniser stopped ({code}).")
        self.other.setText("Close")
        self._fit()

    def done(self, result: int) -> None:
        if self.proc.state() != QProcess.NotRunning:
            self.proc.blockSignals(True)
            self.proc.kill()
            self.proc.waitForFinished(2000)
        super().done(result)


def main(argv: list[str] | None = None) -> int:
    argv = list(sys.argv if argv is None else argv)
    if len(argv) < 2:
        print("usage: python3 -m bass_cc.voiceteach ENGINE [NAME ...]  (run by bass voice teach)", file=sys.stderr)
        return 2
    app = QApplication.instance() or QApplication(argv[:1])
    app.setDesktopFileName("org.bass.controlcenter")
    app.setPalette(_dark_palette())
    w = TeachWindow([argv[1], "run", *argv[2:]])
    w.show()
    w.exec()
    return 0


if __name__ == "__main__":
    sys.exit(main())
