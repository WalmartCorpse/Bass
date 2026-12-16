from __future__ import annotations

import os
from pathlib import Path

from PySide6.QtWidgets import QPushButton

from ..bg import start_detached
from .base import Page


def mangohud_conf() -> Path:
    base = os.environ.get("XDG_CONFIG_HOME") or str(Path.home() / ".config")
    return Path(base) / "MangoHud" / "MangoHud.conf"


class ShortcutsPage(Page):
    title = "Shortcuts"
    icon = "preferences-desktop-keyboard-shortcuts"

    def __init__(self, client, parent=None):
        super().__init__(client, parent)
        items = [
            ("GoXLR Utility", ["goxlr-utility-ui"]),
            ("EasyEffects", ["easyeffects"]),
            ("ProtonUp-Qt", ["protonup-qt"]),
            ("OBS Studio", ["obs"]),
            ("CoolerControl (fans)", ["coolercontrol"]),
            ("Cameractrls (webcam)", ["cameractrlsgtk4"]),
            ("MangoHud settings (edit file)", None),
            ("Welcome tour", ["bass-welcome"]),
        ]
        for label, argv in items:
            b = QPushButton(label)
            b.clicked.connect(lambda _=False, a=argv: self.launch(a))
            self.lay.addWidget(b)
        self.lay.addWidget(self.status)
        self.finish_layout()

    def launch(self, argv):
        if argv is None:
            p = mangohud_conf()
            # Never create the file: open it if present, else its folder
            # (or the config root if MangoHud has not made one yet).
            target = p if p.exists() else p.parent if p.parent.exists() else p.parent.parent
            argv = ["xdg-open", str(target)]
        if not start_detached(argv):
            self.say(f"Could not start {argv[0]}.")
