from __future__ import annotations

from datetime import datetime

from PySide6.QtWidgets import QHBoxLayout, QLabel, QPushButton

from ..bg import call_async, run_process
from .base import Page, bass_said

ROUTER_TEXT = "Another device at home can still slow your ping; only the router can fix that."


def measured_text(line: dict | None) -> str:
    if not line:
        return "Not measured yet."
    try:
        day = datetime.fromtimestamp(line["date"]).strftime("%-d %b %Y")
        return (f"Last measured {day}: {line['down_kbit'] / 1000:.0f} Mb/s down, {line['up_kbit'] / 1000:.0f} Mb/s up."
                f"\nPing: {line['idle_ms']} ms when quiet, {line['loaded_down_ms']} ms while downloading, "
                f"{line['loaded_up_ms']} ms while uploading.")
    except (KeyError, TypeError, ValueError, OSError, OverflowError):
        return "The last measurement could not be read."


class NetworkPage(Page):
    title = "Network"
    icon = "network-wired"

    def __init__(self, client, parent=None):
        super().__init__(client, parent)
        self.info = QLabel("")
        self.info.setWordWrap(True)
        self.lay.addWidget(self.info)
        self.lay.addWidget(QLabel("<b>Ping while you play</b>"))
        self.shape = QLabel("")
        self.last = QLabel("")
        router = QLabel(ROUTER_TEXT)
        for w in (self.shape, self.last):
            w.setWordWrap(True)
            self.lay.addWidget(w)
        self.measure_btn = QPushButton("Measure again")
        self.measure_btn.clicked.connect(self.measure)
        row = QHBoxLayout()
        row.addWidget(self.measure_btn)
        row.addWidget(QLabel("Takes about half a minute and uses up to about 1.25 GB of data."))
        row.addStretch(1)
        self.lay.addLayout(row)
        router.setWordWrap(True)
        self.lay.addWidget(router)
        self.lay.addWidget(self.status)
        self.finish_layout()

    def _shape(self):
        def done(st, err):
            if err or st is None:
                self.shape.setText(f"Could not check the ping stabiliser: {err}")
                self.last.setText("")
                return
            self.shape.setText(st.text)
            self.last.setText(measured_text(st.line if st.measured else None))
        call_async(self.client.net_shape, done, self)

    def measure(self):
        self.measure_btn.setEnabled(False)  # until this run ends
        self.say("Measuring...")

        def done(code, out):
            self.measure_btn.setEnabled(True)
            if code == 0:
                self.say("Measured.")
            elif code == 3:
                self.say("No wired network link.")
            else:
                self.say("That did not work: " + bass_said(out, ("bass net", "bass"), f"exit {code}"))
            self._shape()
        self._measure_proc = run_process(self.client.net_measure_argv(), done, self, merged=True)

    def refresh(self):
        self._shape()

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
