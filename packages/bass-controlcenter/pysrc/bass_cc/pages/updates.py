from __future__ import annotations

from PySide6.QtWidgets import QLabel, QPushButton

from ..bg import start_detached
from .base import Page


# Official repos only (Arch + CachyOS + Bass). AUR packages are rebuilt into the
# Bass repo by CI, so an update must never rebuild AUR mirrors locally.
UPDATE_CMD = ("paru", "-Syu", "--repo")


class UpdatesPage(Page):
    title = "Updates"
    icon = "system-software-update"

    def __init__(self, client, parent=None):
        super().__init__(client, parent)
        note = QLabel("Snapshots are made automatically before and after every update, "
                      "so you can always go back.")
        note.setWordWrap(True)
        btn = QPushButton("Update now")
        btn.clicked.connect(lambda: start_detached(self.client.terminal_argv(*UPDATE_CMD)))
        self.lay.addWidget(note)
        self.lay.addWidget(btn)
        self.finish_layout()
