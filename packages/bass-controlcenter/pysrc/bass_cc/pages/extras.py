from __future__ import annotations

import html

from PySide6.QtCore import Qt
from PySide6.QtWidgets import QCheckBox, QGroupBox, QHBoxLayout, QLabel, QPushButton, QVBoxLayout

from ..bg import call_async, run_process, start_detached
from ..client import BassClient, BassError
from .base import Page


def keys_text(key: str) -> str:
    """A key from kglobalshortcutsrc for a label (several are tab-separated)."""
    return html.escape(key.replace("\t", " or ")) if key and key != "none" else "off"


# bass fan status "game" -> the texts of _fan_game_text (lib/fan.sh)
FAN_GAME_TEXT = {
    "ready": "Fans: case fans ramp earlier while you play",
    "coolercontrol": "Fans: CoolerControl decides (bass fan link)",
    "off": "Fans: BIOS curve (Bass fan profile switched off)",
    "failed": "Fans: BIOS curve (fan check failed)",
}
DISCORD_TIP = "Pick your quality once in the share window; Vesktop remembers it."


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
    icon = "bass-voice"

    def __init__(self, client, parent=None):
        super().__init__(client, parent)
        # Talk to Bass (1.3): on/off, the keys, and what is missing if anything.
        vbox = QGroupBox("Talk to Bass")
        vlay = QVBoxLayout(vbox)
        self.voice = QCheckBox("Voice control")
        how = QLabel('Tap the key, then say "Bass, open" and a game, modpack or app. If more than one fits, Bass shows a '
                     'list: say which. "Bass, open Deadlock" launches it modded from Grimoire. "Bass, goodnight" to sleep, or "Bass, kill frequency" to shut down '
                     '(10 s countdown: any key or click stops it). Discord can\'t hear you while Bass listens.')
        self.voice_keys = QLabel("")
        self.voice_note = QLabel("Voice control needs two packages that come with Bass 1.3: update in Control Center "
                                 "\u203a Updates (or see docs/INSTALL.md, section 10).")
        self.voice_note.setTextInteractionFlags(Qt.TextSelectableByMouse)
        vlay.addWidget(self.voice)
        for w in (how, self.voice_keys, self.voice_note):
            w.setWordWrap(True)
            vlay.addWidget(w)
        self.voice_note.hide()
        self.teach_btn = QPushButton("Teach Bass your voice")
        self.teach_btn.setToolTip("Say a few phrases three times, so Bass learns how you say them. About two minutes.")
        self.teach_btn.clicked.connect(self.teach_voice)
        vlay.addWidget(self.teach_btn, 0, Qt.AlignLeft)
        self.lay.addWidget(vbox)

        rbox = QGroupBox("VR (Quest 2)")
        rlay = QVBoxLayout(rbox)
        self.vr_text = QLabel("")
        self.vr_text.setWordWrap(True)
        self.vr_btn = QPushButton()
        self.vr_btn.hide()
        self.vr_btn.clicked.connect(self.vr)
        rlay.addWidget(self.vr_text)
        self.vr_usb_btn = QPushButton("Turn on with the USB cable")
        self.vr_usb_btn.clicked.connect(lambda: self._set_vr(True, usb=True))
        self.vr_check_btn = QPushButton("Check the connection")
        self.vr_check_btn.clicked.connect(self.vr_check)
        rrow = QHBoxLayout()
        for b in (self.vr_btn, self.vr_usb_btn, self.vr_check_btn):
            b.hide()
            rrow.addWidget(b)
        rrow.addStretch(1)
        rlay.addLayout(rrow)
        self.vr_state = None
        self.lay.addWidget(rbox)

        self.boot_sound = QCheckBox("Boot sound (a short bass hit once after each start-up)")
        sounds = QHBoxLayout()
        self.check_sounds_btn = QPushButton("Check sounds")
        self.sounds_label = QLabel("Plays every Bass sound once, in turn.")
        self.sounds_label.setWordWrap(True)
        sounds.addWidget(self.check_sounds_btn)
        sounds.addWidget(self.sounds_label, 1)
        self.discord = QCheckBox("Discord game status in Vesktop (quit Vesktop first)")
        self.fan = QCheckBox("Fan control with CoolerControl (off = BIOS fan curves)")
        self.nvenc = QLabel("")
        self.nvenc_tip = QLabel(DISCORD_TIP)
        self.fan_game = QLabel("")
        self.fan_link = QLabel("")
        for w in (self.nvenc, self.nvenc_tip, self.fan_game):
            w.setWordWrap(True)
        self.fan_link.setWordWrap(True)
        self.show_quiet = QCheckBox("Show Mode keeps quieter (Balanced) fans")
        self.lay.addWidget(self.boot_sound)
        self.lay.addLayout(sounds)
        for w in (self.discord, self.nvenc, self.nvenc_tip, self.fan_game, self.fan, self.fan_link, self.show_quiet):
            self.lay.addWidget(w)

        self.startup_box = QGroupBox("Start at login (minimized)")
        self.startup_lay = QVBoxLayout(self.startup_box)
        self.startup: dict[str, QCheckBox] = {}
        self.lay.addWidget(self.startup_box)

        self.clean_label = QLabel("")
        self.clean_label.setWordWrap(True)
        self.start_over = QLabel("")
        self.start_over.setWordWrap(True)
        self.start_over.hide()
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
        self.lay.addWidget(self.start_over)
        self.lay.addWidget(self.status)
        self.finish_layout()

        self.boot_sound.clicked.connect(lambda on: self._run(lambda: self.client.set_boot_sound(on)))
        self.discord.clicked.connect(lambda on: self._run(lambda: self.client.set_discord_rpc(on),
                                                          fail="Quit Vesktop (tray icon > Quit) and try again."))
        self.fan.clicked.connect(lambda on: self._run(lambda: self.client.set_fan(on)))
        self.voice.clicked.connect(lambda on: self._run(lambda: self.client.set_voice(on),
                                                        f"Voice control is {'on' if on else 'off'}."))
        self.check_sounds_btn.clicked.connect(self.check_sounds)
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
        self.start_over.hide()

        def done(rep, err):
            if err or rep is None:
                self.clean_label.setText(f"Could not check: {err}")
                return
            def row(i):
                return f"{i.id}: {human(i.bytes)} ({i.detail})"
            lines = [row(i) for i in rep.items if i.in_total]
            self.clean_label.setText("\n".join(lines) + f"\nTotal: {human(rep.total_bytes)}. Nothing was deleted.")
            apart = [row(i) for i in rep.items if not i.in_total]
            self.start_over.setText("\n".join(["Start over (not part of the total):", *apart]))
            self.start_over.setVisible(bool(apart))
        call_async(self.client.clean_check, done, self)

    def check_sounds(self):
        self.check_sounds_btn.setEnabled(False)
        self.sounds_label.setText("Playing each sound in turn...")

        def done(code, out):
            self.check_sounds_btn.setEnabled(True)
            try:
                r = BassClient.parse_sound_check(code, out)
            except Exception as e:  # noqa: BLE001 - shown, never crashes the page
                self.sounds_label.setText(f"Could not check the sounds: {e}")
                return
            if not r.player:
                self.sounds_label.setText("pw-play is missing, so nothing was played.")
                return
            n = len(r.events)
            text = f"Played all {n} sounds." if r.played == n else f"Played {r.played} of {n} sounds."
            if r.missing:
                text += " Missing: " + ", ".join(r.missing) + "."
            if r.failed:
                text += " Did not play: " + ", ".join(r.failed) + "."
            if r.custom:
                text += " Your own: " + ", ".join(r.custom) + "."
            self.sounds_label.setText(text)
        self._sound_proc = run_process(self.client.sound_check_argv(), done, self)

    def _load_vr(self):
        def done(st, err):
            self.vr_state = st
            self.vr_btn.setVisible(st is not None)
            self.vr_usb_btn.setVisible(st is not None and st.installed and not st.on)
            self.vr_check_btn.setVisible(st is not None and st.on and st.how == "tailscale")
            if st is None:
                self.vr_text.setText(f"Could not check: {err}")
            elif not st.installed:
                self.vr_text.setText("Play PC VR games on the headset, with a USB cable or over Wi-Fi through "
                                     "Tailscale. Setting it up downloads about 1 GB and shows what to do in the headset.")
                self.vr_btn.setText("Set up")
            else:
                self.vr_text.setText(st.text)
                self.vr_btn.setText("Turn off" if st.on else "Turn on (Wi-Fi)")
        call_async(self.client.vr, done, self)

    def vr(self):
        st = self.vr_state
        if st is None:
            return
        if not st.installed:
            start_detached(self.client.terminal_argv("bass", "vr", "setup"))
            return
        self._set_vr(not st.on)

    def _vr_busy(self, busy: bool):
        for b in (self.vr_btn, self.vr_usb_btn, self.vr_check_btn):
            b.setEnabled(not busy)

    def _set_vr(self, on: bool, usb: bool = False):
        self._vr_busy(True)

        def done(why, err):
            self._vr_busy(False)
            self.say(f"That did not work: {err or why}" if err or why else "")
            self._load_vr()
        call_async(lambda: self.client.set_vr(on, usb), done, self)

    def vr_check(self):
        self._vr_busy(True)
        self.vr_text.setText("Checking, about 10 seconds...")

        def done(text, err):
            self._vr_busy(False)
            self.vr_text.setText(str(err or text))
        call_async(self.client.vr_check, done, self)

    def _set_startup(self, name: str, on: bool):
        self._run(lambda: self.client.set_startup(name, on))

    def teach_voice(self):
        """Its own window (bass_cc.voiceteach), opened by `bass voice teach`."""
        start_detached(self.client.argv("voice", "teach"))

    def refresh(self):
        self._load_vr()
        def done(res, err):
            if err or res is None:
                self.say(f"Could not read status: {err}")
                return
            snd, discord, fan, apps, voice, power, boost_key = res
            on = voice is not None and voice.available and voice.enabled
            self.voice.setEnabled(voice is not None)
            talk = keys_text(voice.key) if on else "off"
            if voice is None:
                talk = "could not be read"
            self.teach_btn.setEnabled(voice is not None and voice.available and voice.ready)
            self.voice_keys.setText(f"Talk to Bass: <b>{talk}</b> &nbsp;&nbsp; "
                                    f"Bass Boost on/off: <b>{keys_text(boost_key)}</b>"
                                    "<br><small>Change keys in System Settings &gt; Shortcuts.</small>")
            self.voice_note.setVisible(voice is not None and voice.available and not voice.ready)
            for box, v in ((self.boot_sound, snd.boot_sound), (self.discord, discord.rpc), (self.fan, fan.control),
                           (self.voice, on), (self.show_quiet, power == "balanced")):
                box.blockSignals(True)
                box.setChecked(bool(v))
                box.blockSignals(False)
            self.nvenc.setText(discord.nvenc_text)
            for w in (self.nvenc, self.nvenc_tip):
                w.setVisible(bool(discord.nvenc_text))
            text = FAN_GAME_TEXT.get(fan.game, "")
            if fan.game == "failed" and fan.game_reason:
                text += f" - {fan.game_reason}"
            self.fan_game.setText(text)
            self.fan_game.setVisible(bool(text))
            if fan.boost_link and fan.control:
                self.fan_link.setText("Bass Boost switches the fans to your Performance curve.")
            elif not fan.boost_link and (fan.control or fan.game == "coolercontrol"):
                self.fan_link.setText("Bass Boost does not change the fan curve yet: make Modes in CoolerControl, "
                                      "then use the button below (bass fan link).")
            else:
                self.fan_link.setText("")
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
        def read():
            def soft(fn, fallback):  # one failing status must not blank the page
                try:
                    return fn()
                except BassError:
                    return fallback
            return (self.client.sound(), self.client.discord(), self.client.fan(), self.client.startup(),
                    soft(self.client.voice, None), self.client.show_power(), soft(self.client.boost_key, "none"))
        call_async(read, done, self)
