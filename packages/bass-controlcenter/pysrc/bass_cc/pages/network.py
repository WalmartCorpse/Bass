from __future__ import annotations

from PySide6.QtWidgets import QLabel

from ..bg import call_async
from .base import Page


class NetworkPage(Page):
    title = "Network"
    icon = "network-wired"

    def __init__(self, client, parent=None):
        super().__init__(client, parent)
        self.info = QLabel("")
        self.info.setWordWrap(True)
        self.lay.addWidget(self.info)
        self.finish_layout()

    def refresh(self):
        def done(n, err):
            if err or n is None:
                self.info.setText(f"Could not read network status: {err}")
            elif not n.available:
                self.info.setText("No wired network link." + (f" ({n.reason})" if n.reason else ""))
            else:
                speed = "unknown" if n.speed_mbps is None else f"{n.speed_mbps} Mb/s"
                if n.speed_mbps is not None and not n.speed_ok:
                    speed += " - slower than 1000 Mb/s: check the cable and the router port"
                self.info.setText("\n".join([
                    f"Interface: {n.iface}",
                    f"Speed: {speed}",
                    f"Energy-efficient Ethernet: {'on' if n.eee else 'off'}",
                    f"DNS: {', '.join(n.dns) or 'none'}",
                    f"DNS over TLS: {'on' if n.dot else 'off'}",
                ]))
        call_async(self.client.net, done, self)
