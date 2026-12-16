from __future__ import annotations

from PySide6.QtWidgets import QListWidget, QMessageBox, QPushButton

from ..bg import call_async
from .base import Page


class SnapshotsPage(Page):
    title = "Snapshots (undo button)"
    icon = "bass-snapshot"

    def __init__(self, client, parent=None):
        super().__init__(client, parent)
        self.list = QListWidget()
        self.restore_btn = QPushButton("Restore...")
        self.restore_btn.setEnabled(False)
        self.lay.addWidget(self.list)
        self.lay.addWidget(self.restore_btn)
        self.lay.addWidget(self.status)
        self.list.currentRowChanged.connect(lambda r: self.restore_btn.setEnabled(r >= 0))
        self.restore_btn.clicked.connect(self.restore)

    def refresh(self):
        def done(snaps, err):
            self.list.clear()
            if err:
                self.say(f"Could not list snapshots: {err}")
                return
            self.say("" if snaps else "No snapshots yet. They are made automatically around updates.")
            for s in snaps:
                self.list.addItem(f"#{s.id}   {s.date}   {s.description}")
                self.list.item(self.list.count() - 1).setData(0x0100, s.id)
        call_async(self.client.snapshots, done, self)

    def restore(self):
        item = self.list.currentItem()
        if item is None:
            return
        sid = item.data(0x0100)

        def done(text, err):
            QMessageBox.information(self, "Go back to a snapshot", str(err) if err else text)
        call_async(lambda: self.client.restore(sid), done, self)
