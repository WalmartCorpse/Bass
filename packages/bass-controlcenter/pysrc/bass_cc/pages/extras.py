from __future__ import annotations

from PySide6.QtWidgets import QCheckBox, QGroupBox, QLabel, QPushButton, QVBoxLayout

from ..bg import call_async, start_detached
from .base import Page


def human(n: int) -> str:
    size = float(n)
    for unit in ("B", "KiB", "MiB", "GiB"):
        if size < 1024 or unit == "GiB":
            return f"{size:.0f} {unit}" if unit == "B" else f"{size:.1f} {unit}"
        size /= 1024
    return f"{n} B"


class ExtrasPage(Page):
    """Bass 1.1+ extras. Everything here is off until switched on."""

    title = "Extras"
    icon = "bass-hear"

    def __init__(self, client, parent=None):
        super().__init__(client, parent)
        self.boot_sound = QCheckBox("Boot sound (a short bass hit once after each start-up)")
        self.discord = QCheckBox("Discord game status in Vesktop (quit Vesktop first)")
        self.fan = QCheckBox("Fan control with CoolerControl (off = BIOS fan curves)")
        self.fan_link = QLabel("")
        self.fan_link.setWordWrap(True)
        self.hear = QCheckBox("Hear better: virtual surround for games + HD 280 PRO correction")
        self.show_quiet = QCheckBox("Show Mode keeps quieter (Balanced) fans")
        for w in (self.boot_sound, self.discord, self.fan, self.fan_link, self.hear, self.show_quiet):
            self.lay.addWidget(w)

        self.startup_box = QGroupBox("Start at login (minimized)")
        self.startup_lay = QVBoxLayout(self.startup_box)
        self.startup: dict[str, QCheckBox] = {}
        self.lay.addWidget(self.startup_box)

        self.clean_label = QLabel("")
        self.clean_label.setWordWrap(True)
        buttons = [
            ("Make Bass Boost switch the fan curve (needs Modes named Quiet, Balanced, Performance)",
             lambda: self._run(self.client.fan_link, "Linked: Bass Boost now uses your Performance fan curve.",
                               fail="Make a Mode named Performance in CoolerControl first.")),
            ("Instant replay: start the 60 s buffer (OBS open)", lambda: self._run(lambda: self.client.obs_replay("start"),
                                                                                    "Replay buffer running.")),
            ("Instant replay: save the last 60 s", lambda: self._run(lambda: self.client.obs_replay("save"),
                                                                   "Replay saved.")),
            ("Set up Wallpaper Engine", lambda: self._run(self.client.wallpaper_setup,
                                                          "Wallpaper Engine is ready: pick a wallpaper in the desktop settings.")),
            ("Reset wallpaper (if the desktop keeps crashing)", lambda: self._run(self.client.wallpaper_reset,
                                                                                 "Wallpaper reset.")),
            ("Install the Bass OBS preset", lambda: self._run(self.client.obs_setup, "OBS preset installed.")),
            ("Check what can be cleaned up", self.check_clean),
            ("Clean up... (asks about each item first)", lambda: start_detached(self.client.clean_run_argv())),
        ]
        for label, fn in buttons:
            b = QPushButton(label)
            b.clicked.connect(lambda _=False, f=fn: f())
            self.lay.addWidget(b)
        self.lay.addWidget(self.clean_label)
        self.lay.addWidget(self.status)
        self.finish_layout()

        self.boot_sound.clicked.connect(lambda on: self._run(lambda: self.client.set_boot_sound(on)))
        self.discord.clicked.connect(lambda on: self._run(lambda: self.client.set_discord_rpc(on),
                                                          fail="Quit Vesktop (tray icon > Quit) and try again."))
        self.fan.clicked.connect(lambda on: self._run(lambda: self.client.set_fan(on)))
        self.hear.clicked.connect(lambda on: self._run(lambda: self.client.set_hear(on),
                                                       "Sound restarted with the new setting. If Vesktop is open, restart it "
                                                       "(tray icon > Quit) so Discord finds your devices."))
        self.show_quiet.clicked.connect(lambda on: self._run(
            lambda: self.client.set_show_power("balanced" if on else "performance")))

    def _run(self, fn, ok: str = "", fail: str = ""):
        def done(_r, err):
            if err:
                self.say(f"That did not work: {err}. {fail}".strip())
            else:
                self.say(ok)
            self.refresh()
        call_async(fn, done, self)

    def check_clean(self):
        self.clean_label.setText("Checking...")

        def done(rep, err):
            if err or rep is None:
                self.clean_label.setText(f"Could not check: {err}")
                return
            lines = [f"{i.id}: {human(i.bytes)} ({i.detail})" for i in rep.items]
            self.clean_label.setText("\n".join(lines) + f"\nTotal: {human(rep.total_bytes)}. Nothing was deleted.")
        call_async(self.client.clean_check, done, self)

    def _set_startup(self, name: str, on: bool):
        self._run(lambda: self.client.set_startup(name, on))

    def refresh(self):
        def done(res, err):
            if err or res is None:
                self.say(f"Could not read status: {err}")
                return
            snd, rpc, fan, apps, hear, power = res
            for box, v in ((self.hear, hear.hear), (self.show_quiet, power == "balanced")):
                box.blockSignals(True)
                box.setChecked(v)
                box.blockSignals(False)
            for box, v in ((self.boot_sound, snd.boot_sound), (self.discord, rpc), (self.fan, fan.control)):
                box.blockSignals(True)
                box.setChecked(bool(v))
                box.blockSignals(False)
            if not fan.control:
                self.fan_link.setText("")
            elif fan.boost_link:
                self.fan_link.setText("Bass Boost switches the fans to your Performance curve.")
            else:
                self.fan_link.setText("Bass Boost does not change the fan curve yet: make Modes in CoolerControl, "
                                      "then use the button below.")
            for a in apps:
                box = self.startup.get(a.name)
                if box is None:
                    box = QCheckBox(a.label)
                    box.clicked.connect(lambda on, n=a.name: self._set_startup(n, on))
                    self.startup[a.name] = box
                    self.startup_lay.addWidget(box)
                box.blockSignals(True)
                box.setChecked(a.on)
                box.blockSignals(False)
        call_async(lambda: (self.client.sound(), self.client.discord_rpc(), self.client.fan(), self.client.startup(),
                            self.client.hear(), self.client.show_power()), done, self)
