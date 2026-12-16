from __future__ import annotations

from PySide6.QtWidgets import QCheckBox, QComboBox, QLabel

from ..bg import call_async
from .base import Page


class TogglesPage(Page):
    title = "Toggles"
    icon = "bass-boost-on"

    def __init__(self, client, parent=None):
        super().__init__(client, parent)
        self.boost = QCheckBox("Bass Boost (gaming mode: pauses backups, frees resources)")
        self.show_mode = QCheckBox("Show Mode (stable, no surprises for live shows)")
        self.buffers = QComboBox()
        self.buffers.addItem("Low latency (128 frames)", "low")
        self.buffers.addItem("Safe (1024 frames)", "safe")
        self.goxlr = QLabel("")
        for w in (self.boost, self.show_mode, QLabel("Audio buffers"), self.buffers, self.goxlr, self.status):
            self.lay.addWidget(w)
        self.finish_layout()
        self.boost.clicked.connect(lambda on: self._set(lambda: self.client.set_boost(on), self.boost))
        self.show_mode.clicked.connect(lambda on: self._set(lambda: self.client.set_show(on), self.show_mode))
        self.buffers.activated.connect(
            lambda _i: self._set(lambda: self.client.set_buffers(self.buffers.currentData()), None))

    def _set(self, fn, box):
        def done(_r, err):
            if err:
                self.say(f"That did not work: {err}")
            else:
                self.say("")
            self.refresh()
        call_async(fn, done, self)

    def refresh(self):
        def done(res, err):
            if err or res is None:
                self.say(f"Could not read status: {err}")
                return
            b, s, a = res
            for box, v in ((self.boost, b), (self.show_mode, s)):
                box.blockSignals(True)
                box.setChecked(v)
                box.blockSignals(False)
            i = self.buffers.findData(a.buffers)
            if i >= 0:
                self.buffers.blockSignals(True)
                self.buffers.setCurrentIndex(i)
                self.buffers.blockSignals(False)
            self.goxlr.setText("GoXLR: " + ("connected" if a.goxlr_connected else "not connected")
                               + f" - {a.rate} Hz")
        call_async(lambda: (self.client.boost(), self.client.show(), self.client.audio()), done, self)
