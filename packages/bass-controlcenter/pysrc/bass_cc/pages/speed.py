from __future__ import annotations

from PySide6.QtCore import Qt
from PySide6.QtWidgets import QLabel, QPushButton

from ..bg import call_async
from .base import Page


class SpeedPage(Page):
    """BIOS speed check (bass hw check): read only, Bass never changes BIOS.
    Screens (bass display): refresh rate, adaptive sync, primary screen."""

    title = "Speed & screens"
    icon = "bass-display"

    def __init__(self, client, parent=None):
        super().__init__(client, parent)
        self.report = QLabel("Checking...")
        self.report.setWordWrap(True)
        self.report.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
        self.lay.addWidget(self.report)
        head = QLabel("<b>Screens</b>")
        self.lay.addWidget(head)
        self.screens = QLabel("Checking...")
        self.screens.setWordWrap(True)
        self.screens.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
        self.lay.addWidget(self.screens)
        self.best_btn = QPushButton("Use best screen settings (full refresh rate, adaptive sync, ultrawide primary)")
        self.best_btn.clicked.connect(self.best)
        self.lay.addWidget(self.best_btn)
        self.lay.addWidget(self.status)
        self.finish_layout()

    def refresh(self):
        def done(text, err):
            self.report.setText(f"Could not check: {err}" if err or text is None else text)
        call_async(self.client.hw_report, done, self)
        self._screens()

    def _screens(self):
        def done(text, err):
            self.screens.setText(f"Could not check: {err}" if err or text is None else text)
        call_async(self.client.display_report, done, self)

    def best(self):
        def done(_r, err):
            self.say(f"That did not work: {err}" if err else
                     "Done. Change it back any time in System Settings > Display.")
            self._screens()
        call_async(self.client.display_best, done, self)
