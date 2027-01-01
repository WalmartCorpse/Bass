from __future__ import annotations

from PySide6.QtWidgets import QCheckBox, QHBoxLayout, QLabel, QPushButton

from ..bg import call_async
from ..client import BassError
from .base import Page

# bin/bass-game's once-per-boot notice and the game-start window send the
# owner here: "Control Center > Sound > Set up 7.1" (a test keeps them equal).
SETUP_LABEL = "Set up 7.1"

ON_TEXT = ("<b>7.1 surround is on.</b><br>Games play in 7.1 on your headphones. Competitive games "
           "(CS2, Deadlock, Apex ...) make their own 3D sound, so they get clean stereo with clearer "
           "footsteps and callouts instead, automatically. Set their audio to Headphones in the game.")
OFF_TEXT = ("<b>7.1 surround is off.</b><br>Games play in normal stereo. Set it up once: games then get "
            "7.1 on your headphones, and competitive games clearer footsteps.")
UPDATE_TEXT = "7.1 was updated for Bass 1.3: it switches over next time you log in."
UPDATE_LABEL = "Update now (restarts sound)"
ALSO_TEXT = ("Setting it up also corrects the HD 280 PRO for everything and makes Discord voices clearer. "
             "Sound restarts for a moment. Change the sound for one game on the Games page.")


class SoundPage(Page):
    """The Bass 7.1 for games (bass audio hear on|off). One button: set it up,
    or turn it off again. Loading the page also updates 7.1 set up under Bass
    1.2 (bass audio hear migrate: no sound restart); until the new game sound
    runs (next login) it says so and offers Update now."""

    title = "Sound"
    icon = "bass-hear"

    def __init__(self, client, parent=None):
        super().__init__(client, parent)
        self.state = QLabel("")
        self.state.setWordWrap(True)
        self.lay.addWidget(self.state)
        row = QHBoxLayout()
        self.setup_btn = QPushButton(SETUP_LABEL)
        self.setup_btn.setMinimumHeight(34)
        self.off_btn = QPushButton("Turn 7.1 off")
        self.off_btn.setMinimumHeight(34)
        for b in (self.setup_btn, self.off_btn):
            b.hide()
            row.addWidget(b)
        row.addStretch(1)
        self.lay.addLayout(row)
        self.update_note = QLabel(UPDATE_TEXT)
        self.update_note.setWordWrap(True)
        self.update_btn = QPushButton(UPDATE_LABEL)
        urow = QHBoxLayout()
        urow.addWidget(self.update_btn)
        urow.addStretch(1)
        self.lay.addWidget(self.update_note)
        self.lay.addLayout(urow)
        self.update_note.hide()
        self.update_btn.hide()
        self._restarted = False  # right after a sound restart the sinks may still be coming up
        also = QLabel(ALSO_TEXT)
        also.setWordWrap(True)
        also.setStyleSheet("color: palette(placeholder-text)")
        self.lay.addWidget(also)
        self.delay = QCheckBox("Less sound delay in games (goes back up by itself if a game crackles)")
        self.delay.hide()
        self.delay.clicked.connect(self._set_delay)
        self.lay.addWidget(self.delay)
        self.lay.addWidget(self.status)
        self.finish_layout()
        self.setup_btn.clicked.connect(lambda: self._set(True))
        self.off_btn.clicked.connect(lambda: self._set(False))
        self.update_btn.clicked.connect(self._update_now)

    def _load_delay(self):
        def done(low, err):
            self.delay.setVisible(not err)
            self.delay.setChecked(bool(low))
        call_async(self.client.sound_delay_low, done, self)

    def _set_delay(self, on: bool):
        def done(_r, err):
            self.say(f"That did not work: {err}" if err else "Saved. It applies the next time a game starts.")
            self._load_delay()
        call_async(lambda: self.client.set_sound_delay_low(on), done, self)

    def _run(self, fn, busy: str):
        for b in (self.setup_btn, self.off_btn, self.update_btn):
            b.setEnabled(False)
        self.say(busy)

        def done(_r, err):
            for b in (self.setup_btn, self.off_btn, self.update_btn):
                b.setEnabled(True)
            if err:
                self.say(f"That did not work: {err}")
            else:
                self._restarted = True
                self.say("Done. If Vesktop is open, restart it (tray icon > Quit) so Discord finds your devices.")
            self.refresh()
        call_async(fn, done, self)

    def _set(self, on: bool):
        self._run(lambda: self.client.set_hear(on), "Setting up 7.1..." if on else "Turning 7.1 off...")

    def _update_now(self):
        self._run(self.client.hear_update_now, "Updating 7.1...")

    def refresh(self):
        self._load_delay()
        def read():
            try:
                self.client.hear_migrate()
            except BassError:
                pass  # the status below still shows what is set up
            return self.client.hear()

        def done(h, err):
            restarted, self._restarted = self._restarted, False
            if err or h is None:
                self.say(f"Could not read status: {err}")
                return
            waiting = h.waiting and h.seven_one and not restarted
            self.update_note.setVisible(waiting)
            self.update_btn.setVisible(waiting)
            if not h.available:
                self.state.setText("Sound can only be set up inside the desktop session.")
                self.setup_btn.hide()
                self.off_btn.hide()
                return
            on = h.seven_one
            self.state.setText(ON_TEXT if on else OFF_TEXT)
            self.setup_btn.setVisible(not on)
            self.off_btn.setVisible(on)
        call_async(read, done, self)
