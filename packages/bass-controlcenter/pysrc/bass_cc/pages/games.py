from __future__ import annotations

from PySide6.QtWidgets import (QCheckBox, QComboBox, QFormLayout, QHBoxLayout, QLabel, QLineEdit,
                               QListWidget, QListWidgetItem, QPushButton, QWidget)

from ..bg import call_async
from .base import Page

ULTRAWIDE = [("Off (game decides)", "off"), ("16:9 in the middle", "center"),
             ("Stretch 16:9 to 21:9", "stretch"), ("Force 2560x1080", "native")]


FPS_CAP = [("Off", "off"), ("Auto: refresh rate - 3 (smoothest with adaptive sync)", "auto"),
           ("60", "60"), ("120", "120"), ("141", "141"), ("165", "165")]


class GamesPage(Page):
    """Per-game Bass profiles (bass game ...). Frame generation and the DLSS
    override are off for every game until switched on here for that game."""

    title = "Games"
    icon = "bass-game"

    def __init__(self, client, parent=None):
        super().__init__(client, parent)
        self.current: str | None = None
        row = QHBoxLayout()
        self.list = QListWidget()
        self.list.setMaximumWidth(240)
        row.addWidget(self.list)
        form_w = QWidget()
        form = QFormLayout(form_w)
        self.args = QLineEdit()
        self.args.setPlaceholderText("e.g. -dx11 (DX11 is often faster on NVIDIA)")
        self.ultrawide = QComboBox()
        for label, v in ULTRAWIDE:
            self.ultrawide.addItem(label, v)
        self.boost = QCheckBox("Bass Boost while this game runs")
        self.mangohud = QCheckBox("FPS overlay (MangoHud; Shift+F2 logs for the stutter report)")
        self.framegen = QCheckBox("Frame generation (needs Lossless Scaling; single-player only)")
        self.mult = QComboBox()
        for m in (2, 3, 4):
            self.mult.addItem(f"{m}x", m)
        self.dlss = QCheckBox("Newest DLSS (override; single-player only)")
        self.fps_cap = QComboBox()
        for label, v in FPS_CAP:
            self.fps_cap.addItem(label, v)
        self.proton = QLineEdit()
        self.proton.setPlaceholderText("Steam default (e.g. GE-Proton11-18)")
        form.addRow("Launch options", self.args)
        form.addRow("Ultrawide", self.ultrawide)
        form.addRow(self.boost)
        form.addRow(self.mangohud)
        form.addRow(self.framegen)
        form.addRow("Frame multiplier", self.mult)
        form.addRow(self.dlss)
        form.addRow("FPS cap", self.fps_cap)
        form.addRow("Proton version", self.proton)
        warn = QLabel("Frame generation and the DLSS override hook into the game: keep them off in games "
                      "with online anti-cheat. Everything else here is safe in any game.")
        warn.setWordWrap(True)
        form.addRow(warn)
        self.save_btn = QPushButton("Save for this game")
        self.add_btn = QPushButton("Use these settings in Steam, incl. Proton version (Steam must be closed)")
        form.addRow(self.save_btn)
        form.addRow(self.add_btn)
        row.addWidget(form_w, 1)
        self.lay.addLayout(row)
        self.lay.addWidget(self.status)
        self.list.currentItemChanged.connect(self._pick)
        self.save_btn.setEnabled(False)
        self.add_btn.setEnabled(False)
        self.save_btn.clicked.connect(self.save)
        self.add_btn.clicked.connect(self.add)

    def refresh(self):
        def done(games, err):
            if err or games is None:
                self.say(f"Could not list games: {err}")
                return
            self.list.clear()
            for g in games:
                it = QListWidgetItem(("* " if g.profile else "") + (g.name or g.appid))
                it.setData(256, g.appid)
                self.list.addItem(it)
            if not games:
                self.say("No Steam games installed yet.")
        call_async(self.client.games, done, self)

    def _reset_form(self):
        """Bass defaults (everything off), so nothing from the previous game
        can be saved into this one."""
        self.args.clear()
        self.ultrawide.setCurrentIndex(0)
        for box in (self.boost, self.mangohud, self.framegen, self.dlss):
            box.setChecked(False)
        self.mult.setCurrentIndex(0)
        self.fps_cap.setCurrentIndex(0)
        self.proton.clear()

    def _pick(self, item, _prev=None):
        self.save_btn.setEnabled(False)
        self.add_btn.setEnabled(False)
        self._reset_form()
        if item is None:
            self.current = None
            return
        appid = item.data(256)
        self.current = appid
        self.say("Loading...")

        def done(p, err):
            if self.current != appid:
                return  # the user picked another game meanwhile
            if err or p is None:
                self.say(f"Could not read the profile: {err}")
                return
            self.args.setText(p.args)
            i = self.ultrawide.findData(p.ultrawide)
            self.ultrawide.setCurrentIndex(max(i, 0))
            self.boost.setChecked(p.boost)
            self.mangohud.setChecked(p.mangohud)
            self.framegen.setChecked(p.framegen)
            self.mult.setCurrentIndex(max(self.mult.findData(p.framegen_mult), 0))
            self.dlss.setChecked(p.dlss)
            i = self.fps_cap.findData(p.fps_cap)
            if i < 0:  # a custom number from `bass game set`: keep it
                self.fps_cap.addItem(p.fps_cap, p.fps_cap)
                i = self.fps_cap.count() - 1
            self.fps_cap.setCurrentIndex(i)
            self.proton.setText(p.proton)
            self.save_btn.setEnabled(True)
            self.add_btn.setEnabled(True)
            self.say("")
        call_async(lambda: self.client.game(appid), done, self)

    def values(self) -> dict:
        return dict(args=self.args.text().strip(), ultrawide=self.ultrawide.currentData(),
                    boost=self.boost.isChecked(), mangohud=self.mangohud.isChecked(),
                    framegen=self.framegen.isChecked(), framegen_mult=self.mult.currentData(),
                    dlss=self.dlss.isChecked(), fps_cap=self.fps_cap.currentData(),
                    proton=self.proton.text().strip())

    def save(self):
        if not self.current:
            return
        appid, vals = self.current, self.values()

        def done(_r, err):
            self.say(f"That did not work: {err}" if err else
                     "Saved. It applies the next time the game starts (a new Proton version: press the Steam button below).")
        call_async(lambda: self.client.set_game(appid, **vals), done, self)

    def add(self):
        if not self.current:
            return
        appid = self.current

        def done(_r, err):
            self.say(f"That did not work: {err}. Quit Steam (Steam > Exit) and try again." if err
                     else "Done: Steam now starts this game with your Bass settings.")
        call_async(lambda: self.client.game_add(appid), done, self)
