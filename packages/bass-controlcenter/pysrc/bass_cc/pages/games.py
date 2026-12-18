from __future__ import annotations

from PySide6.QtWidgets import (QCheckBox, QComboBox, QFormLayout, QHBoxLayout, QLabel, QLineEdit,
                               QListWidget, QListWidgetItem, QPushButton, QWidget)

from ..bg import call_async, run_process
from ..client import BassClient, BassError, SteamNotSetUp, SteamOpen
from .base import Page

ULTRAWIDE = [("Off (game decides)", "off"), ("16:9 in the middle", "center"),
             ("Stretch 16:9 to 21:9", "stretch"), ("Force 2560x1080", "native")]


# SOUND: auto follows Bass's competitive list (item 0's text says which it
# picks for the game shown). Only the 7.1 has the tuning: off when 7.1 is off.
SOUND = [("Automatic", "auto"), ("Competitive: footsteps and callouts clearer", "competitive"),
         ("Full: the whole mix", "full")]
AUTO_COMP = "Automatic (competitive: this game is on Bass's list)"
AUTO_FULL = "Automatic (full sound)"


# FASTEST: auto follows Bass's shooters list (item 0 says what it means here).
FASTEST = [("Automatic", "auto"), ("On: lowest input lag, may show tearing", "1"), ("Off", "0")]
FAST_SHOOTER = "Automatic (on: this game is a shooter on Bass's list)"
FAST_OTHER = "Automatic (off for this game)"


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
        self.surround = QCheckBox("7.1 surround (off = stereo)")
        self.sound = QComboBox()
        for label, v in SOUND:
            self.sound.addItem(label, v)
        self.surround.toggled.connect(self.sound.setEnabled)
        self.boost = QCheckBox("Bass Boost while this game runs")
        self.fastest = QComboBox()
        for label, v in FASTEST:
            self.fastest.addItem(label, v)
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
        form.addRow(self.surround)
        form.addRow("Sound", self.sound)
        form.addRow(self.boost)
        form.addRow("Fastest mode", self.fastest)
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
        # Every game at once, and the game-start window (bass.conf GAME_PROMPT).
        all_row = QHBoxLayout()
        self.add_all_btn = QPushButton("Put every game through Bass")
        self.through = QLabel("")
        all_row.addWidget(self.add_all_btn)
        all_row.addWidget(self.through, 1)
        self.lay.addLayout(all_row)
        self.prompt = QCheckBox("Game-start window: the first time a game starts, ask about its sound and play options")
        self.lay.addWidget(self.prompt)
        self.lay.addWidget(self.status)
        self.add_all_btn.clicked.connect(self.add_all)
        self.prompt.clicked.connect(self.set_prompt)
        self.list.currentItemChanged.connect(self._pick)
        self.save_btn.setEnabled(False)
        self.add_btn.setEnabled(False)
        self.save_btn.clicked.connect(self.save)
        self.add_btn.clicked.connect(self.add)

    def refresh(self):
        def done(res, err):
            if err or res is None:
                self.say(f"Could not list games: {err}")
                return
            games, prompt = res
            self.prompt.setEnabled(prompt is not None)
            self.prompt.blockSignals(True)
            self.prompt.setChecked(bool(prompt))
            self.prompt.blockSignals(False)
            self.list.clear()
            for g in games:
                it = QListWidgetItem(("* " if g.profile else "") + (g.name or g.appid))
                it.setData(256, g.appid)
                self.list.addItem(it)
            n = sum(1 for g in games if not g.through_bass)
            if not games:
                self.through.setText("")
                self.say("No Steam games installed yet.")
            elif n == 0:
                self.through.setText("Every game starts through Bass.")
            else:
                self.through.setText(f"{n} game{'s' if n > 1 else ''} {'do' if n > 1 else 'does'}n't start through "
                                     "Bass yet (Steam must be closed).")
        def read():
            try:  # the switch must not cost the game list
                prompt = self.client.game_prompt()
            except BassError:
                prompt = None
            return self.client.games(), prompt
        call_async(read, done, self)

    def add_all(self):
        # A big library takes minutes: a background process (no 60 s limit),
        # the button off and a busy line meanwhile.
        self.add_all_btn.setEnabled(False)
        self.say("Adding every game... this can take a few minutes. Keep this window open.")

        def done(code, out):
            self.add_all_btn.setEnabled(True)
            try:
                self.say(BassClient.parse_game_add_all(code, out))
            except SteamOpen:
                self.say("Steam is open: Quit Steam (Steam > Exit) and try again. Steam rewrites its settings when it closes.")
            except SteamNotSetUp:
                self.say("Steam isn't set up yet: start Steam, log in once, then try again.")
            except BassError as e:
                self.say(f"That did not work: {e}")
            self.refresh()
        self._add_all_proc = run_process(self.client.game_add_all_argv(), done, self)

    def set_prompt(self, on: bool):
        def done(_r, err):
            self.say(f"That did not work: {err}" if err else
                     "The game-start window is " + ("on." if on else "off: games start with their settings."))
            self.refresh()
        call_async(lambda: self.client.set_game_prompt(on), done, self)

    def _reset_form(self):
        """Bass defaults (7.1 and Boost on, everything else off), so nothing from the previous game
        can be saved into this one."""
        self.args.clear()
        self.ultrawide.setCurrentIndex(0)
        for box in (self.mangohud, self.framegen, self.dlss):
            box.setChecked(False)
        self.boost.setChecked(True)
        self.fastest.setItemText(0, FASTEST[0][0])
        self.fastest.setCurrentIndex(0)
        self.mult.setCurrentIndex(0)
        self.fps_cap.setCurrentIndex(0)
        self.proton.clear()
        self.surround.setChecked(True)
        self.sound.setItemText(0, SOUND[0][0])
        self.sound.setCurrentIndex(0)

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
            self.surround.setChecked(p.surround)
            self.sound.setItemText(0, AUTO_COMP if p.competitive else AUTO_FULL)
            self.sound.setCurrentIndex(max(self.sound.findData(p.sound), 0))
            self.boost.setChecked(p.boost)
            self.fastest.setItemText(0, FAST_SHOOTER if p.shooter and not p.framegen else FAST_OTHER)
            self.fastest.setCurrentIndex(max(self.fastest.findData(p.fastest), 0))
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
                    surround=self.surround.isChecked(), sound=self.sound.currentData(),
                    boost=self.boost.isChecked(), fastest=self.fastest.currentData(), mangohud=self.mangohud.isChecked(),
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
