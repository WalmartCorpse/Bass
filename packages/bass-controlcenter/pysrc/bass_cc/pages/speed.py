from __future__ import annotations

import html

from PySide6.QtCore import Qt
from PySide6.QtWidgets import QCheckBox, QHBoxLayout, QLabel, QMessageBox, QPushButton, QVBoxLayout, QWidget

from ..bg import call_async, run_process
from .base import Page, bass_said

GREEN, GREY = "#22c55e", "#6b7280"
SHADER_NOTE = ("Shader caches take a lot of space. They rebuild while you play, "
               "so after cleaning, first runs stutter again.")
CLEAN_QUESTION = "Delete all shader caches? They rebuild while you play, so first runs stutter again."


class SpeedPage(Page):
    """While you play (bass speed status): what Bass does, nothing to set.
    BIOS speed check (bass hw check): read only, Bass never changes BIOS.
    Screens (bass display): refresh rate, adaptive sync, primary screen."""

    title = "Speed & screens"
    icon = "bass-display"

    def __init__(self, client, parent=None):
        super().__init__(client, parent)
        self._busy = False  # the screen settings or the cleanup is running
        self.lay.addWidget(QLabel("<b>While you play</b>"))
        self.play = QLabel("Checking...")
        self.play.setWordWrap(True)
        self.lay.addWidget(self.play)
        self.items: list[QLabel] = []
        self.items_lay = QVBoxLayout()
        self.lay.addLayout(self.items_lay)
        self.shader_note = QWidget()
        note = QHBoxLayout(self.shader_note)
        note.setContentsMargins(0, 0, 0, 0)
        words = QLabel(SHADER_NOTE)
        words.setWordWrap(True)
        note.addWidget(words, 1)
        self.clean_btn = QPushButton("Clean up")
        self.clean_btn.clicked.connect(self.clean_shaders)
        note.addWidget(self.clean_btn)
        self.shader_note.hide()
        self.lay.addWidget(self.shader_note)
        self.lay.addWidget(QLabel("<b>Memory</b>"))
        self.report = QLabel("Checking...")
        self.report.setWordWrap(True)
        self.report.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
        self.lay.addWidget(self.report)
        head = QLabel("<b>Screens</b>")
        self.lay.addWidget(head)
        self.screens = QLabel("Checking...")
        self.screens.setWordWrap(True)
        self.screens.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
        self.lay.addWidget(self.screens)
        self.best_btn = QPushButton("Use best screen settings (full refresh rate, adaptive sync, ultrawide primary)")
        self.best_btn.clicked.connect(self.best)
        self.lay.addWidget(self.best_btn)
        self.hud = QCheckBox("Show FPS, temperatures and ping on the second monitor while a game runs")
        self.hud_discord = QCheckBox("Put Discord below them")
        self.hud_note = QLabel("")
        self.hud_note.setWordWrap(True)
        self.hud.clicked.connect(lambda on: self._set_hud(lambda: self.client.set_hud(on)))
        self.hud_discord.clicked.connect(lambda on: self._set_hud(lambda: self.client.set_hud_discord(on)))
        for w in (self.hud, self.hud_discord, self.hud_note):
            w.hide()
            self.lay.addWidget(w)
        self.lay.addWidget(self.status)
        self.finish_layout()

    def refresh(self):
        self._play()

        def done(text, err):
            self.report.setText(f"Could not check: {err}" if err or text is None else text)
        call_async(self.client.hw_report, done, self)
        self._screens()
        self._hud()

    def _hud(self):
        def done(st, err):
            ok = st is not None and not err
            for box, v in ((self.hud, ok and st.hud), (self.hud_discord, ok and st.discord)):
                box.setVisible(ok)
                box.setChecked(bool(v))
            self.hud_discord.setEnabled(ok and st.hud)
            one = ok and st.hud and st.screens < 2
            self.hud_note.setVisible(one)
            self.hud_note.setText("Only one monitor is connected right now." if one else "")
        call_async(self.client.hud, done, self)

    def _set_hud(self, fn):
        def done(_r, err):
            self.say(f"That did not work: {err}" if err else "Saved. It applies the next time a game starts.")
            self._hud()
        call_async(fn, done, self)

    def _screens(self):
        def done(text, err):
            self.screens.setText(f"Could not check: {err}" if err or text is None else text)
        call_async(self.client.display_report, done, self)

    def _play(self):
        def done(st, err):
            if err or st is None:
                self.play.setText(f"Could not check: {err}")
                self.play.show()
                for label in self.items:
                    label.clear()
                    label.hide()
                self.shader_note.hide()
                return
            self.play.hide()
            while len(self.items) < len(st.items):
                label = QLabel("")
                label.setWordWrap(True)
                label.setTextFormat(Qt.TextFormat.RichText)
                self.items.append(label)
                self.items_lay.addWidget(label)
            for i, label in enumerate(self.items):
                label.setVisible(i < len(st.items))
            for label, item in zip(self.items, st.items):
                label.setText(f'<span style="color:{GREEN if item.on else GREY}">\u25cf</span> '
                              f'{html.escape(item.text)}')
            self.shader_note.setVisible(st.shader_note)
        call_async(self.client.speed, done, self)

    def _set_busy(self, busy: bool):
        self._busy = busy
        self.best_btn.setEnabled(not busy)
        self.clean_btn.setEnabled(not busy)

    def clean_shaders(self):
        if self._busy:
            return
        yes, no = QMessageBox.StandardButton.Yes, QMessageBox.StandardButton.No
        if QMessageBox.question(self, "Clean up shader caches", CLEAN_QUESTION, yes | no, no) != yes:
            return
        self._set_busy(True)
        self.say("Cleaning up...")

        def done(code, out):
            self._set_busy(False)
            if code == 0:
                self.say("Shader caches cleaned." if "cleaned: shaderall" in out else "There was nothing to clean.")
            else:
                self.say("That did not work: " + bass_said(out, ("bass clean", "bass"), f"exit {code}"))
            self._play()
        self._clean_proc = run_process(self.client.clean_shaders_argv(), done, self, merged=True)

    def best(self):
        if self._busy:
            return
        self._set_busy(True)

        def done(_r, err):
            self._set_busy(False)
            self.say(f"That did not work: {err}" if err else
                     "Done. Change it back any time in System Settings > Display.")
            self._screens()
        call_async(self.client.display_best, done, self)
