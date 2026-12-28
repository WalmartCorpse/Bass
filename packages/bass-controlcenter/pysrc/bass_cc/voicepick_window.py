"""The window of bass_cc.voicepick (Qt; imported only when it is shown)."""

from __future__ import annotations

import os

from PySide6.QtCore import QRect, QSize, Qt, QTimer
from PySide6.QtGui import QColor, QFont, QFontMetrics, QIcon, QKeyEvent
from PySide6.QtWidgets import (QDialog, QFrame, QLabel, QListWidget, QListWidgetItem, QStyle, QStyledItemDelegate,
                               QVBoxLayout)

from .voicepick import read_rows

ACCENT = QColor("#8b5cf6")
ROW_H = 52
SHOWN = 9  # rows before it scrolls
POLL_MS = 100


class _Row(QStyledItemDelegate):
    """number, name, and where it is from in grey on the right."""

    def sizeHint(self, option, index):  # noqa: N802
        return QSize(0, ROW_H)

    def paint(self, p, option, index):
        name, detail = index.data(Qt.DisplayRole), index.data(Qt.UserRole + 1)
        r = option.rect.adjusted(6, 3, -6, -3)
        p.save()
        p.setRenderHint(p.RenderHint.Antialiasing)
        active = bool(option.state & (QStyle.State_Selected | QStyle.State_MouseOver))
        if active:
            p.setPen(Qt.NoPen)
            p.setBrush(QColor(139, 92, 246, 60))
            p.drawRoundedRect(r, 8, 8)
        num = QFont(option.font)
        num.setBold(True)
        num.setPointSizeF(option.font.pointSizeF() * 1.25)
        p.setFont(num)
        p.setPen(QColor("#b9a2fb"))
        p.drawText(QRect(r.left(), r.top(), 52, r.height()), Qt.AlignCenter, str(index.row() + 1))
        small = QFontMetrics(option.font)
        p.setFont(option.font)
        p.setPen(QColor("#a6a6b3"))
        dw = small.horizontalAdvance(detail) + 14
        p.drawText(r.adjusted(0, 0, -14, 0), Qt.AlignVCenter | Qt.AlignRight, detail)
        big = QFont(option.font)
        big.setPointSizeF(option.font.pointSizeF() * 1.2)
        p.setFont(big)
        p.setPen(QColor("#f4f4f7"))
        room = QRect(r.left() + 60, r.top(), r.width() - 60 - dw - 16, r.height())
        p.drawText(room, Qt.AlignVCenter | Qt.AlignLeft, QFontMetrics(big).elidedText(name, Qt.ElideRight, room.width()))
        p.restore()


class PickWindow(QDialog):
    def __init__(self, list_file: str, seconds: float, parent=None):
        super().__init__(parent)
        self.list_file = list_file
        self.picked: str | None = None
        self._stamp = None
        self._typed = ""
        self.setWindowTitle("Bass: which one?")
        self.setWindowIcon(QIcon.fromTheme("bass-voice"))
        self.setWindowFlag(Qt.WindowStaysOnTopHint)
        lay = QVBoxLayout(self)
        lay.setContentsMargins(18, 16, 18, 14)
        lay.setSpacing(10)
        self.title = QLabel("Which one?")
        f = self.title.font()
        f.setPointSizeF(f.pointSizeF() * 1.8)
        f.setBold(True)
        self.title.setFont(f)
        self.list = QListWidget()
        self.list.setItemDelegate(_Row(self.list))
        self.list.setMouseTracking(True)
        self.list.setFrameShape(QFrame.NoFrame)
        self.list.setFocusPolicy(Qt.NoFocus)  # keys come to the window
        self.list.setHorizontalScrollBarPolicy(Qt.ScrollBarAlwaysOff)
        self.list.setVerticalScrollMode(QListWidget.ScrollPerPixel)
        self.list.itemClicked.connect(self._pick_item)
        self.hint = QLabel()
        self.hint.setStyleSheet("color: #a6a6b3")
        for w in (self.title, self.list, self.hint):
            lay.addWidget(w)
        self.setFixedWidth(640)
        self._hint()
        self.reload()
        self._poll = QTimer(self, interval=POLL_MS, timeout=self.reload)
        self._poll.start()
        QTimer.singleShot(int(seconds * 1000), self.reject)

    def reload(self) -> None:
        try:
            st = os.stat(self.list_file)
            stamp = (st.st_mtime_ns, st.st_size, st.st_ino)
            if stamp == self._stamp:
                return
            rows = read_rows(self.list_file)
        except OSError:
            return
        self._stamp = stamp
        self._typed = ""
        self.list.clear()
        for tid, name, detail in rows:
            item = QListWidgetItem(name)
            item.setData(Qt.UserRole, tid)
            item.setData(Qt.UserRole + 1, detail)
            self.list.addItem(item)
        self.list.setFixedHeight(ROW_H * max(1, min(len(rows), SHOWN)) + 2)
        self.adjustSize()
        self._hint()

    def _hint(self) -> None:
        self.hint.setText(f"Number {self._typed}: press Enter" if self._typed else
                          "Say its name or number, or click it. Say \u201ccancel\u201d or press Esc to stop.")

    def _pick_item(self, item: QListWidgetItem) -> None:
        self.picked = item.data(Qt.UserRole)
        self.accept()

    def keyPressEvent(self, e: QKeyEvent) -> None:  # noqa: N802
        n = self.list.count()
        if e.text().isdigit() and e.text().isascii():
            typed = (self._typed + e.text()).lstrip("0")
            self._typed = typed if typed and int(typed) <= n else e.text().strip("0") if int(e.text()) <= n else ""
            if self._typed:
                self.list.setCurrentRow(int(self._typed) - 1)
            self._hint()
        elif e.key() == Qt.Key_Backspace:
            self._typed = self._typed[:-1]
            self._hint()
        elif e.key() in (Qt.Key_Up, Qt.Key_Down) and n:
            step = 1 if e.key() == Qt.Key_Down else -1
            self._typed = ""
            self.list.setCurrentRow((max(self.list.currentRow(), -1 if step > 0 else 0) + step) % n)
            self._hint()
        elif e.key() in (Qt.Key_Return, Qt.Key_Enter):
            if self.list.currentItem() is not None and self.list.currentRow() >= 0 and self.list.selectedItems():
                self._pick_item(self.list.currentItem())
        elif e.key() == Qt.Key_Escape:
            self.reject()
