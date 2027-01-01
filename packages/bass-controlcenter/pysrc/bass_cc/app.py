"""Bass Control Center main window. Runs only while open; no daemon."""

from __future__ import annotations

import sys
from collections.abc import Sequence

from PySide6.QtCore import QSize, Qt
from PySide6.QtGui import QIcon, QPainter, QPalette, QPixmap
from PySide6.QtWidgets import (QApplication, QFrame, QHBoxLayout, QLabel, QListWidget, QListWidgetItem,
                               QMainWindow, QScrollArea, QStackedWidget, QVBoxLayout, QWidget)

from .bg import call_async
from .client import BassClient
from .pages.backups import BackupsPage
from .pages.extras import ExtrasPage
from .pages.games import GamesPage
from .pages.mouse import MousePage
from .pages.network import NetworkPage
from .pages.security import SecurityPage
from .pages.shortcuts import ShortcutsPage
from .pages.snapshots import SnapshotsPage
from .pages.sound import SoundPage
from .pages.speed import SpeedPage
from .pages.toggles import TogglesPage
from .pages.updates import UpdatesPage

PAGES = [TogglesPage, GamesPage, SoundPage, MousePage, SnapshotsPage, BackupsPage, UpdatesPage, SecurityPage, NetworkPage,
         SpeedPage, ExtrasPage, ShortcutsPage]


NAV_ICON = 22


def nav_icon(name: str, palette: QPalette) -> QIcon:
    """The page-list icon. The bass-* SVGs are drawn in Bass purple, which
    vanishes on the selected row's highlight: they get Selected/Active pixmaps
    in the palette's highlighted-text colour. A name the theme lacks gets an
    empty icon of the same size, so every row's text lines up."""
    icon = QIcon.fromTheme(name)
    if icon.isNull():
        pm = QPixmap(NAV_ICON, NAV_ICON)
        pm.fill(Qt.transparent)
        return QIcon(pm)
    if not name.startswith("bass-"):
        return icon
    colour = palette.color(QPalette.HighlightedText)
    out = QIcon()
    for size in (NAV_ICON, 2 * NAV_ICON):
        src = icon.pixmap(QSize(size, size))
        tinted = QPixmap(src.size())
        tinted.setDevicePixelRatio(src.devicePixelRatio())
        tinted.fill(Qt.transparent)
        p = QPainter(tinted)
        p.drawPixmap(0, 0, src)
        p.setCompositionMode(QPainter.CompositionMode_SourceIn)
        p.fillRect(tinted.rect(), colour)
        p.end()
        out.addPixmap(src, QIcon.Normal)
        out.addPixmap(tinted, QIcon.Selected)
        out.addPixmap(tinted, QIcon.Active)
    return out


class LazyPages(Sequence):
    """The pages, each made the first time it is asked for, so the window
    opens without waiting for the eleven that are not on show."""

    def __init__(self, client: BassClient, slots: list[QScrollArea]):
        self.client, self.slots = client, slots
        self.made: dict[int, QWidget] = {}

    def __len__(self):
        return len(self.slots)

    def __getitem__(self, i):
        if i not in self.made:
            if not 0 <= i < len(self.slots):
                raise IndexError(i)
            self.made[i] = PAGES[i](self.client)
            self.slots[i].setWidget(self.made[i])
        return self.made[i]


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
        self.nav.setIconSize(QSize(NAV_ICON, NAV_ICON))
        self.stack = QStackedWidget()
        slots = []
        for p in PAGES:
            item = QListWidgetItem(nav_icon(p.icon, self.nav.palette()), p.title)
            item.setData(Qt.UserRole, p.icon)
            self.nav.addItem(item)
            # A long page (Extras) scrolls instead of squeezing its text together.
            scroll = QScrollArea()
            scroll.setWidgetResizable(True)
            scroll.setFrameShape(QFrame.NoFrame)
            slots.append(scroll)
            self.stack.addWidget(scroll)
        self.pages = LazyPages(self.client, slots)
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
            if self.client.disk_damaged():  # the more urgent of the two
                self.banner.setText("The last disk check found damaged files. Back up what matters now, then send Claude "
                                    "the output of: sudo btrfs scrub status / && sudo dmesg | grep -i btrfs")
                self.banner.setTextInteractionFlags(Qt.TextSelectableByMouse)
                self.banner.show()
            elif st is not None and st.available and st.previous_boot_failed:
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
