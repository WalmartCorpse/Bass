from __future__ import annotations

from PySide6.QtWidgets import QLabel, QVBoxLayout, QWidget

from ..client import BassClient


def bass_said(out: str, prefixes: tuple[str, ...], fallback: str) -> str:
    """The message of a failed bass command: its last "<prefix>: ..." line.
    Modules say "bass <module>: ", bass_die says "bass: "."""
    said = [ln.strip()[len(p) + 2:] for ln in out.splitlines() for p in prefixes if ln.strip().startswith(p + ": ")]
    return said[-1] if said else fallback


class Page(QWidget):
    title = ""
    # Icon theme name for the page list. Bass things use the bass-* icons from
    # bass-branding; plain system things keep the Plasma theme's icon.
    icon = ""

    def __init__(self, client: BassClient, parent=None):
        super().__init__(parent)
        self.client = client
        self.lay = QVBoxLayout(self)
        head = QLabel(f"<h2>{self.title}</h2>")
        self.lay.addWidget(head)
        self.status = QLabel("")
        self.status.setWordWrap(True)
        self.status.setObjectName("status")

    def refresh(self) -> None:  # overridden
        pass

    def finish_layout(self):
        self.lay.addStretch(1)

    def say(self, text: str) -> None:
        self.status.setText(text)
