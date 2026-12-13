from __future__ import annotations

from PySide6.QtCore import QProcess
from PySide6.QtWidgets import (QFileDialog, QHBoxLayout, QLabel, QMainWindow, QPushButton,
                               QStackedWidget, QVBoxLayout, QWidget)

from .bg import call_async
from .app import TEXT, audio_line, detect_outputs
from .steps import WelcomeFlow


def _detached(argv: list[str]) -> bool:
    return QProcess.startDetached(argv[0], argv[1:])


class WelcomeWindow(QMainWindow):
    def __init__(self, flow: WelcomeFlow, outputs=detect_outputs, audio=audio_line):
        super().__init__()
        self.flow = flow
        self._audio = audio
        self._outputs = outputs
        self.setWindowTitle("Welcome to Bass")
        self.resize(640, 420)
        root = QWidget()
        lay = QVBoxLayout(root)
        self.stack = QStackedWidget()
        self.extra: dict[str, QLabel] = {}
        for name in flow.steps:
            self.stack.addWidget(self._make_page(name))
        lay.addWidget(self.stack, 1)
        row = QHBoxLayout()
        self.back_btn = QPushButton("Back")
        self.skip_btn = QPushButton("Skip")
        self.next_btn = QPushButton("Next")
        for b in (self.back_btn, self.skip_btn, self.next_btn):
            row.addWidget(b)
        lay.addLayout(row)
        self.setCentralWidget(root)
        self.back_btn.clicked.connect(lambda: self._go(self.flow.back))
        self.skip_btn.clicked.connect(lambda: self._go(self.flow.skip))
        self.next_btn.clicked.connect(self._next)
        self._sync()

    def _button(self, lay, label, fn):
        b = QPushButton(label)
        b.clicked.connect(lambda _=False: fn())
        lay.addWidget(b)
        return b

    def _make_page(self, name: str) -> QWidget:
        w = QWidget()
        lay = QVBoxLayout(w)
        title = QLabel(f"<h2>{name.capitalize() if name != 'ma3' else 'grandMA3'}</h2>")
        text = QLabel(TEXT[name])
        text.setWordWrap(True)
        lay.addWidget(title)
        lay.addWidget(text)
        if name == "display":
            lbl = QLabel("")
            self.extra[name] = lbl
            lay.addWidget(lbl)
            self._button(lay, "Open display settings", lambda: _detached(["kcmshell6", "kcm_kscreen"]))
        elif name == "steam":
            self._button(lay, "Open Steam", lambda: _detached(["steam"]))
        elif name == "discord":
            self._button(lay, "Open Vesktop", lambda: _detached(["vesktop"]))
        elif name == "goxlr":
            lbl = QLabel("")
            self.extra[name] = lbl
            lay.addWidget(lbl)
            self._button(lay, "Open GoXLR Utility", lambda: _detached(["goxlr-utility-ui"]))
        elif name == "backup":
            self._button(lay, "Set up now...", self.setup_backup)
        elif name == "ma3":
            self._button(lay, "Choose installer...", self.setup_ma3)
        lay.addStretch(1)
        return w

    # -- step actions -----------------------------------------------------
    def setup_backup(self):
        d = QFileDialog.getExistingDirectory(self, "Choose the backup folder or drive")
        if d:
            # The command prints the backup password: Konsole only, never captured.
            _detached(["konsole", "--hold", "-e", "bass", "backup", "set", d])

    def setup_ma3(self):
        f, _ = QFileDialog.getOpenFileName(self, "grandMA3 onPC installer", "", "Installer (*.exe)")
        if f:
            _detached(["konsole", "--hold", "-e", "bass", "ma3", "install", f])

    # -- navigation -------------------------------------------------------
    def _go(self, fn):
        fn()
        self._sync()

    def _next(self):
        if self.flow.current == "done":
            self.flow.finish()
            self.close()
            return
        self._go(self.flow.next)

    def _sync(self):
        name = self.flow.current
        self.stack.setCurrentIndex(self.flow.index)
        self.back_btn.setEnabled(self.flow.index > 0)
        self.skip_btn.setVisible(self.flow.can_skip())
        self.next_btn.setText("Finish" if name == "done" else "Next")
        if name == "display":
            self._fill(name, self._outputs, lambda outs: "\n".join(outs) if outs else "Screens could not be detected here.")
        elif name == "goxlr":
            self._fill(name, self._audio, str)

    def _fill(self, name, fn, fmt):
        """Show a placeholder now; run the slow probe off the UI thread."""
        label = self.extra[name]
        label.setText("Checking...")

        def done(res, err):
            try:
                label.setText("Status unavailable." if err else fmt(res))
            except RuntimeError:  # window already closed
                pass
        call_async(fn, done, self)

    def closeEvent(self, e):
        # Closing early also ends the autostart nagging: the tour was seen.
        if not self.flow.is_done:
            self.flow.finish()
        super().closeEvent(e)
