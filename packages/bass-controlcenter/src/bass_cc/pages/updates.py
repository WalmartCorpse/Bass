from __future__ import annotations

from PySide6.QtWidgets import QLabel, QPushButton

from ..bg import start_detached
from .base import Page


class UpdatesPage(Page):
    title = "Updates"

    def __init__(self, client, parent=None):
        super().__init__(client, parent)
        note = QLabel("Snapshots are made automatically before and after every update, "
                      "so you can always go back.")
        note.setWordWrap(True)
        btn = QPushButton("Update now")
        btn.clicked.connect(lambda: start_detached(self.client.terminal_argv("paru", "-Syu")))
        self.lay.addWidget(note)
        self.lay.addWidget(btn)
        self.finish_layout()
