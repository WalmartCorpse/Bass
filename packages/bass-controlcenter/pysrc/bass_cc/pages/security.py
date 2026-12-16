from __future__ import annotations

from PySide6.QtWidgets import QLabel, QPushButton

from ..bg import call_async, start_detached
from .base import Page


class SecurityPage(Page):
    title = "Security"
    icon = "security-high"

    def __init__(self, client, parent=None):
        super().__init__(client, parent)
        self.info = QLabel("")
        self.info.setWordWrap(True)
        self.sb = QPushButton("Set up Secure Boot")
        self.sb.clicked.connect(lambda: start_detached(self.client.terminal_argv("bass", "security", "secureboot-setup")))
        for w in (self.info, self.sb):
            self.lay.addWidget(w)
        self.finish_layout()

    def refresh(self):
        def done(s, err):
            if err or s is None or not s.available:
                self.info.setText("Security status is not available.")
                return
            yn = lambda v: "on" if v else "off"
            self.info.setText("\n".join([
                f"Firewall: {yn(s.firewall)}",
                f"Secure Boot: {yn(s.secureboot)}" + (" (ready to set up: setup mode)" if s.setup_mode else ""),
                f"Disk encryption: {yn(s.encryption)}",
                f"AppArmor: {yn(s.apparmor)}",
            ]))
            self.sb.setEnabled(not s.secureboot)
        call_async(self.client.security, done, self)
