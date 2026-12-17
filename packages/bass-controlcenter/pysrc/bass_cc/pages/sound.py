from __future__ import annotations

from PySide6.QtWidgets import QHBoxLayout, QLabel, QPushButton

from ..bg import call_async
from .base import Page

# bin/bass-game's once-per-boot notice and the game-start window send the
# owner here: "Control Center > Sound > Set up 7.1" (a test keeps them equal).
SETUP_LABEL = "Set up 7.1"

ON_TEXT = ("<b>7.1 surround is on.</b><br>Games play in 7.1 on your headphones. Competitive games "
           "(CS2, Deadlock, Apex ...) also get clearer footsteps and callouts, automatically.")
OFF_TEXT = ("<b>7.1 surround is off.</b><br>Games play in normal stereo. Set it up once: games then get "
            "7.1 on your headphones, and competitive games clearer footsteps.")
ALSO_TEXT = ("Setting it up also corrects the HD 280 PRO for everything and makes Discord voices clearer. "
             "Sound restarts for a moment. Change the sound for one game on the Games page.")


class SoundPage(Page):
    """The Bass 7.1 for games (bass audio hear on|off). One button: set it up,
    or turn it off again."""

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
        also = QLabel(ALSO_TEXT)
        also.setWordWrap(True)
        also.setStyleSheet("color: palette(placeholder-text)")
        self.lay.addWidget(also)
        self.lay.addWidget(self.status)
        self.finish_layout()
        self.setup_btn.clicked.connect(lambda: self._set(True))
        self.off_btn.clicked.connect(lambda: self._set(False))

    def _set(self, on: bool):
        self.setup_btn.setEnabled(False)
        self.off_btn.setEnabled(False)
        self.say("Setting up 7.1..." if on else "Turning 7.1 off...")

        def done(_r, err):
            self.setup_btn.setEnabled(True)
            self.off_btn.setEnabled(True)
            if err:
                self.say(f"That did not work: {err}")
            else:
                self.say("Done. If Vesktop is open, restart it (tray icon > Quit) so Discord finds your devices.")
            self.refresh()
        call_async(lambda: self.client.set_hear(on), done, self)

    def refresh(self):
        def done(h, err):
            if err or h is None:
                self.say(f"Could not read status: {err}")
                return
            if not h.available:
                self.state.setText("Sound can only be set up inside the desktop session.")
                self.setup_btn.hide()
                self.off_btn.hide()
                return
            on = h.seven_one
            self.state.setText(ON_TEXT if on else OFF_TEXT)
            self.setup_btn.setVisible(not on)
            self.off_btn.setVisible(on)
        call_async(self.client.hear, done, self)
