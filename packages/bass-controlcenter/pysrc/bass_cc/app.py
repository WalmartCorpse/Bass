"""Bass Control Center main window. Runs only while open; no daemon."""

from __future__ import annotations

import sys

from PySide6.QtCore import QSize, Qt
from PySide6.QtGui import QIcon
from PySide6.QtWidgets import (QApplication, QFrame, QHBoxLayout, QLabel, QListWidget, QListWidgetItem,
                               QMainWindow, QScrollArea, QStackedWidget, QVBoxLayout, QWidget)

from .bg import call_async
from .client import BassClient
from .pages.backups import BackupsPage
from .pages.extras import ExtrasPage
from .pages.games import GamesPage
from .pages.network import NetworkPage
from .pages.security import SecurityPage
from .pages.shortcuts import ShortcutsPage
from .pages.snapshots import SnapshotsPage
from .pages.sound import SoundPage
from .pages.speed import SpeedPage
from .pages.toggles import TogglesPage
from .pages.updates import UpdatesPage

PAGES = [TogglesPage, GamesPage, SoundPage, SnapshotsPage, BackupsPage, UpdatesPage, SecurityPage, NetworkPage, SpeedPage,
         ExtrasPage, ShortcutsPage]


class ControlCenter(QMainWindow):
    def __init__(self, client: BassClient | None = None):
        super().__init__()
        self.client = client or BassClient()
        self.setWindowTitle("Bass Control Center")
        self.setWindowIcon(QIcon.fromTheme("bass-controlcenter"))
        self.resize(820, 560)
        root = QWidget()
        outer = QVBoxLayout(root)
        self.banner = QLabel("")
        self.banner.setWordWrap(True)
        self.banner.setStyleSheet("background:#b00020;color:white;padding:8px;font-weight:bold")
        self.banner.hide()
        outer.addWidget(self.banner)
        row = QHBoxLayout()
        self.nav = QListWidget()
        self.nav.setMaximumWidth(200)
        self.nav.setIconSize(QSize(22, 22))
        self.stack = QStackedWidget()
        self.pages = [P(self.client) for P in PAGES]
        for p in self.pages:
            item = QListWidgetItem(QIcon.fromTheme(p.icon), p.title)
            item.setData(Qt.UserRole, p.icon)
            self.nav.addItem(item)
            # A long page (Extras) scrolls instead of squeezing its text together.
            scroll = QScrollArea()
            scroll.setWidgetResizable(True)
            scroll.setFrameShape(QFrame.NoFrame)
            scroll.setWidget(p)
            self.stack.addWidget(scroll)
        row.addWidget(self.nav)
        row.addWidget(self.stack, 1)
        outer.addLayout(row, 1)
        self.setCentralWidget(root)
        self.nav.currentRowChanged.connect(self.show_page)
        self.nav.setCurrentRow(0)
        self.check_boot()

    def show_page(self, i: int):
        if i >= 0:
            self.stack.setCurrentIndex(i)
            self.pages[i].refresh()

    def check_boot(self):
        def done(st, err):
            if st is not None and st.available and st.previous_boot_failed:
                code = f" (code {st.code})" if st.code else ""
                self.banner.setText("Your last start-up had a problem" + code
                                    + ". You can go back to a snapshot on the Snapshots page.")
                self.banner.show()
            else:
                self.banner.hide()
        call_async(self.client.boot_report, done, self)


def main() -> int:
    app = QApplication(sys.argv)
    app.setDesktopFileName("org.bass.controlcenter")
    w = ControlCenter()
    w.show()
    return app.exec()


if __name__ == "__main__":
    sys.exit(main())
