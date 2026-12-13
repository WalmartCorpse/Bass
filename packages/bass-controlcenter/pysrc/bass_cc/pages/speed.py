from __future__ import annotations

from PySide6.QtCore import Qt
from PySide6.QtWidgets import QLabel

from ..bg import call_async
from .base import Page


class SpeedPage(Page):
    """BIOS speed check (bass hw check): read only, Bass never changes BIOS."""

    title = "Speed check"

    def __init__(self, client, parent=None):
        super().__init__(client, parent)
        self.report = QLabel("Checking...")
        self.report.setWordWrap(True)
        self.report.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
        self.lay.addWidget(self.report)
        self.lay.addWidget(self.status)
        self.finish_layout()

    def refresh(self):
        def done(text, err):
            self.report.setText(f"Could not check: {err}" if err or text is None else text)
        call_async(self.client.hw_report, done, self)
