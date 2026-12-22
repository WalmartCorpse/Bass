from __future__ import annotations

import html

from PySide6.QtCore import Qt
from PySide6.QtWidgets import (QCheckBox, QComboBox, QFormLayout, QGroupBox, QHBoxLayout, QLabel, QLineEdit,
                               QListWidget, QListWidgetItem, QMessageBox,
                               QPushButton, QWidget)

from ..bg import call_async, run_process
from ..client import BassClient, BassError, SteamNotSetUp, SteamOpen
from .base import Page

ULTRAWIDE = [("Off (game decides)", "off"), ("16:9 in the middle", "center"),
             ("Stretch 16:9 to 21:9", "stretch"), ("Force 2560x1080", "native")]


# SOUND: auto follows Bass's competitive list (item 0's text says which it
# picks for the game shown). Only the 7.1 has the tuning: off when 7.1 is off.
SOUND = [("Automatic", "auto"), ("Competitive: footsteps and callouts clearer", "competitive"),
         ("Full: the whole mix", "full")]
AUTO_COMP = "Automatic (competitive: this game is on Bass's list)"
AUTO_FULL = "Automatic (full sound)"


FPS_CAP = [("Off", "off"), ("Auto: refresh rate - 3 (smoothest with adaptive sync)", "auto"),
           ("60", "60"), ("120", "120"), ("141", "141"), ("165", "165")]

# The Speed group: auto | on | off. The scheduler's auto is on for every game;
# GPU clocks and tearing follow the competitive list, like Sound.
SPEED = [("Automatic", "auto"), ("On", "on"), ("Off", "off")]
AUTO_SCHED = "Automatic (on: Bass default)"
AUTO_ON = "Automatic (on: Bass default for competitive games)"
AUTO_OFF = "Automatic (off: Bass default for this game)"
AUTO_NO_BOOST = "Automatic (needs Bass Boost)"
BOOST_NOTE = "Gaming scheduler and Steady GPU clocks: needs Bass Boost, which is off for this game."
TEARING_NOTE = "Tearing isn't supported by the graphics driver yet"
PROTON_NOTE = "Proton version: {} (chosen by Bass after a crash)"
MEASURE_TEXT = "Play this game 3 times, the same map or route each time"
OVERLAY_NOTE = "Turning the FPS overlay on or off starts a new before/after comparison."
CLEAR_TEXT = "Stop measuring and delete all results"
CLEAR_QUESTION = "Stop measuring this game and delete all its results? This cannot be undone."
NOT_THROUGH_TEXT = ("This game doesn't start through Bass yet. Press 'Use these settings in Steam' first, "
                    "or nothing gets measured.")
SAVE_FIRST_TEXT = "Save first: Measure uses the saved settings."
THROUGH_ROLE = 257       # list item: Steam starts the game through Bass


def bench_html(b: dict) -> str:
    """bass bench show as a small table; "" when there is nothing to show."""
    before, after, pending = b.get("before"), b.get("after"), b.get("pending") or 0
    out = f"Still to play: {pending} run{'' if pending == 1 else 's'}" if pending else ""
    if not before and not after:
        return out

    def row(name, key, unit=""):
        cells = "".join(f"<td>{html.escape(str(g[key]) + unit) if g else '-'}</td>" for g in (before, after))
        return f"<tr><td>{name}</td>{cells}</tr>"
    return (out + '<table cellspacing="0" cellpadding="3"><tr><th></th><th align="left">Before</th>'
            '<th align="left">After</th></tr>'
            + row("Average", "avg_fps", " FPS") + row("1% low", "low_1_fps") + row("Spikes", "spikes")
            + f'<tr><td>Verdict</td><td colspan="2">{html.escape(str(b.get("text", "")))}</td></tr></table>')


class GamesPage(Page):
    """Per-game Bass profiles (bass game ...). Frame generation and the DLSS
    override are off for every game until switched on here for that game."""

    title = "Games"
    icon = "bass-game"

    def __init__(self, client, parent=None):
        super().__init__(client, parent)
        self.current: str | None = None
        self._loaded = False     # the form shows the current game's profile
        self._busy = False       # save, Steam button, Measure or delete running
        self._tearing = "unknown"
        self._competitive = False
        self._saved: dict = {}   # the form as last loaded or saved
        self._bench_read = 0     # only the newest read of the results counts

        def note(text=""):
            w = QLabel(text)
            w.setWordWrap(True)
            return w
        row = QHBoxLayout()
        self.list = QListWidget()
        self.list.setMaximumWidth(240)
        row.addWidget(self.list)
        form_w = QWidget()
        form = QFormLayout(form_w)
        self.args = QLineEdit()
        self.args.setPlaceholderText("e.g. -dx11 (DX11 is often faster on NVIDIA)")
        self.ultrawide = QComboBox()
        for label, v in ULTRAWIDE:
            self.ultrawide.addItem(label, v)
        self.surround = QCheckBox("7.1 surround (off = stereo)")
        self.sound = QComboBox()
        for label, v in SOUND:
            self.sound.addItem(label, v)
        self.surround.toggled.connect(self.sound.setEnabled)
        self.boost = QCheckBox("Bass Boost while this game runs")
        self.mangohud = QCheckBox("FPS overlay (MangoHud; Shift+F2 logs for the stutter report)")
        self.framegen = QCheckBox("Frame generation (needs Lossless Scaling; single-player only)")
        self.mult = QComboBox()
        for m in (2, 3, 4):
            self.mult.addItem(f"{m}x", m)
        self.dlss = QCheckBox("Newest DLSS (override; single-player only)")
        self.fps_cap = QComboBox()
        for label, v in FPS_CAP:
            self.fps_cap.addItem(label, v)
        self.proton = QLineEdit()
        self.proton.setPlaceholderText("Steam default (e.g. GE-Proton11-18)")
        form.addRow("Launch options", self.args)
        form.addRow("Ultrawide", self.ultrawide)
        form.addRow(self.surround)
        form.addRow("Sound", self.sound)
        form.addRow(self.boost)
        form.addRow(self.mangohud)
        form.addRow(self.framegen)
        form.addRow("Frame multiplier", self.mult)
        form.addRow(self.dlss)
        form.addRow("FPS cap", self.fps_cap)
        form.addRow("Proton version", self.proton)
        self.proton_note = note()
        self.proton_note.setTextFormat(Qt.TextFormat.PlainText)
        form.addRow(self.proton_note)
        self.speed_group = QGroupBox("Speed")
        speed = QFormLayout(self.speed_group)
        self.sched, self.gpu_lock, self.tearing = QComboBox(), QComboBox(), QComboBox()
        for name, combo in (("Gaming scheduler", self.sched), ("Steady GPU clocks", self.gpu_lock),
                            ("Allow tearing", self.tearing)):
            for label, v in SPEED:
                combo.addItem(label, v)
            speed.addRow(name, combo)
        self.boost_note = note(BOOST_NOTE)
        speed.addRow(self.boost_note)
        self.tearing_note = note(TEARING_NOTE)
        speed.addRow(self.tearing_note)
        self.ntsync = QCheckBox("Fast Windows sync (NTSync)")
        speed.addRow(self.ntsync)
        self.ntsync_note = note()
        speed.addRow(self.ntsync_note)
        form.addRow(self.speed_group)
        self.boost.toggled.connect(self._sync_speed)
        warn = QLabel("Frame generation and the DLSS override hook into the game: keep them off in games "
                      "with online anti-cheat. Everything else here is safe in any game.")
        warn.setWordWrap(True)
        form.addRow(warn)
        self.save_btn = QPushButton("Save for this game")
        self.add_btn = QPushButton("Use these settings in Steam, incl. Proton version (Steam must be closed)")
        form.addRow(self.save_btn)
        form.addRow(self.add_btn)
        self.measure_btn = QPushButton("Measure")
        self.bench_clear_btn = QPushButton(CLEAR_TEXT)
        bench_row = QHBoxLayout()
        bench_row.addWidget(self.measure_btn)
        bench_row.addWidget(self.bench_clear_btn)
        bench_row.addStretch(1)
        form.addRow(bench_row)
        self.overlay_note = note(OVERLAY_NOTE)
        form.addRow(self.overlay_note)
        self.bench_table = note()
        self.bench_table.setTextFormat(Qt.TextFormat.RichText)
        form.addRow(self.bench_table)
        row.addWidget(form_w, 1)
        self.lay.addLayout(row)
        # Every game at once, and the game-start window (bass.conf GAME_PROMPT).
        all_row = QHBoxLayout()
        self.add_all_btn = QPushButton("Put every game through Bass")
        self.through = QLabel("")
        all_row.addWidget(self.add_all_btn)
        all_row.addWidget(self.through, 1)
        self.lay.addLayout(all_row)
        self.prompt = QCheckBox("Game-start window: the first time a game starts, ask about its sound and play options")
        self.lay.addWidget(self.prompt)
        self.lay.addWidget(self.status)
        self.add_all_btn.clicked.connect(self.add_all)
        self.prompt.clicked.connect(self.set_prompt)
        self.list.currentItemChanged.connect(self._pick)
        self.save_btn.clicked.connect(self.save)
        self.add_btn.clicked.connect(self.add)
        self.measure_btn.clicked.connect(self.measure)
        self.bench_clear_btn.clicked.connect(self.bench_clear)
        self._reset_form()
        self._sync_enabled()

    def _sync_enabled(self):
        """One thing at a time, and nothing before the profile is shown."""
        ready = self._loaded and not self._busy
        for w in (self.save_btn, self.add_btn, self.measure_btn, self.bench_clear_btn):
            w.setEnabled(ready)

    def _sync_speed(self):
        """What can be chosen, and what Automatic means for the game shown."""
        boost, tearing = self.boost.isChecked(), self._tearing != "no"
        by_list = AUTO_ON if self._competitive else AUTO_OFF
        self.sched.setItemText(0, AUTO_SCHED if boost else AUTO_NO_BOOST)
        self.gpu_lock.setItemText(0, by_list if boost else AUTO_NO_BOOST)
        self.tearing.setItemText(0, by_list if tearing else SPEED[0][0])
        self.sched.setEnabled(boost)
        self.gpu_lock.setEnabled(boost)
        self.tearing.setEnabled(tearing)
        self.boost_note.setVisible(not boost)
        self.tearing_note.setVisible(not tearing)

    def refresh(self):
        def speed(st, err):
            self._tearing = "unknown" if err or st is None else st.tearing_supported
            self._sync_speed()
        call_async(self.client.speed, speed, self)

        def done(res, err):
            if err or res is None:
                self.say(f"Could not list games: {err}")
                return
            games, prompt = res
            self.prompt.setEnabled(prompt is not None)
            self.prompt.blockSignals(True)
            self.prompt.setChecked(bool(prompt))
            self.prompt.blockSignals(False)
            self.list.clear()
            for g in games:
                it = QListWidgetItem(("* " if g.profile else "") + (g.name or g.appid))
                it.setData(256, g.appid)
                it.setData(THROUGH_ROLE, g.through_bass)
                self.list.addItem(it)
            self._show_through()
            if not games:
                self.say("No Steam games installed yet.")
        def read():
            try:  # the switch must not cost the game list
                prompt = self.client.game_prompt()
            except BassError:
                prompt = None
            return self.client.games(), prompt
        call_async(read, done, self)

    def _show_through(self):
        items = [self.list.item(i) for i in range(self.list.count())]
        n = sum(1 for it in items if not it.data(THROUGH_ROLE))
        if not items:
            self.through.setText("")
        elif n == 0:
            self.through.setText("Every game starts through Bass.")
        else:
            self.through.setText(f"{n} game{'s' if n > 1 else ''} {'do' if n > 1 else 'does'}n't start through "
                                 "Bass yet (Steam must be closed).")

    def add_all(self):
        # A big library takes minutes: a background process (no 60 s limit),
        # the button off and a busy line meanwhile.
        self.add_all_btn.setEnabled(False)
        self.say("Adding every game... this can take a few minutes. Keep this window open.")

        def done(code, out):
            self.add_all_btn.setEnabled(True)
            try:
                self.say(BassClient.parse_game_add_all(code, out))
            except SteamOpen:
                self.say("Steam is open: Quit Steam (Steam > Exit) and try again. Steam rewrites its settings when it closes.")
            except SteamNotSetUp:
                self.say("Steam isn't set up yet: start Steam, log in once, then try again.")
            except BassError as e:
                self.say(f"That did not work: {e}")
            self.refresh()
        self._add_all_proc = run_process(self.client.game_add_all_argv(), done, self)

    def set_prompt(self, on: bool):
        def done(_r, err):
            self.say(f"That did not work: {err}" if err else
                     "The game-start window is " + ("on." if on else "off: games start with their settings."))
            self.refresh()
        call_async(lambda: self.client.set_game_prompt(on), done, self)

    def _reset_form(self):
        """Bass defaults (7.1 and Boost on, everything else off), so nothing from the previous game
        can be saved into this one."""
        self.args.clear()
        self.ultrawide.setCurrentIndex(0)
        for box in (self.mangohud, self.framegen, self.dlss):
            box.setChecked(False)
        self.boost.setChecked(True)
        self.mult.setCurrentIndex(0)
        self.fps_cap.setCurrentIndex(0)
        self.proton.clear()
        self.surround.setChecked(True)
        self.sound.setItemText(0, SOUND[0][0])
        self.sound.setCurrentIndex(0)
        for combo in (self.sched, self.gpu_lock, self.tearing):
            combo.setCurrentIndex(0)
        self.ntsync.setChecked(True)
        self.ntsync_note.hide()
        self.proton_note.hide()
        self._competitive = False
        self._sync_speed()
        self._show_bench({})

    def _pick(self, item, _prev=None):
        self._loaded = False
        self._sync_enabled()
        self._reset_form()
        if item is None:
            self.current = None
            return
        appid = item.data(256)
        self.current = appid
        self.say("Loading...")

        def done(p, err):
            if self.current != appid:
                return  # the user picked another game meanwhile
            if err or p is None:
                self.say(f"Could not read the profile: {err}")
                return
            self.args.setText(p.args)
            i = self.ultrawide.findData(p.ultrawide)
            self.ultrawide.setCurrentIndex(max(i, 0))
            self.surround.setChecked(p.surround)
            self.sound.setItemText(0, AUTO_COMP if p.competitive else AUTO_FULL)
            self.sound.setCurrentIndex(max(self.sound.findData(p.sound), 0))
            self.boost.setChecked(p.boost)
            self.mangohud.setChecked(p.mangohud)
            self.framegen.setChecked(p.framegen)
            self.mult.setCurrentIndex(max(self.mult.findData(p.framegen_mult), 0))
            self.dlss.setChecked(p.dlss)
            i = self.fps_cap.findData(p.fps_cap)
            if i < 0:  # a custom number from `bass game set`: keep it
                self.fps_cap.addItem(p.fps_cap, p.fps_cap)
                i = self.fps_cap.count() - 1
            self.fps_cap.setCurrentIndex(i)
            self.proton.setText(p.proton)
            self._competitive = p.competitive
            for combo, value in ((self.sched, p.sched), (self.gpu_lock, p.gpu_lock), (self.tearing, p.tearing)):
                combo.setCurrentIndex(max(combo.findData(value), 0))
            self.ntsync.setChecked(p.ntsync)
            self.ntsync_note.setText(f"NTSync: {p.ntsync_last} (last run)")
            self.ntsync_note.setVisible(bool(p.ntsync_last))
            self._show_proton(p)
            self._sync_speed()
            self._saved = self.values()
            self._loaded = True
            self._sync_enabled()
            self.say("")
        call_async(lambda: self.client.game(appid), done, self)
        self._load_bench(appid)

    def _show_proton(self, p):
        self.proton_note.setText(PROTON_NOTE.format(p.proton_run_label or p.proton_run))
        self.proton_note.setVisible(bool(p.proton_run))

    def _load_bench(self, appid):
        self._bench_read += 1
        read = self._bench_read

        def done(b, err):
            if self.current != appid or read != self._bench_read:
                return
            self._show_bench({} if err or b is None else b)
            if err:  # damaged runs must stay removable
                self.bench_table.setText("Could not read the results.")
                self.bench_table.show()
                self.bench_clear_btn.show()
        call_async(lambda: self.client.bench_show(appid), done, self)

    def _show_bench(self, b: dict):
        text = bench_html(b)
        self.bench_table.setText(text)
        self.bench_table.setVisible(bool(text))
        self.bench_clear_btn.setVisible(bool(text))

    def values(self) -> dict:
        return dict(args=self.args.text().strip(), ultrawide=self.ultrawide.currentData(),
                    surround=self.surround.isChecked(), sound=self.sound.currentData(),
                    boost=self.boost.isChecked(), mangohud=self.mangohud.isChecked(),
                    framegen=self.framegen.isChecked(), framegen_mult=self.mult.currentData(),
                    dlss=self.dlss.isChecked(), fps_cap=self.fps_cap.currentData(),
                    proton=self.proton.text().strip(), sched=self.sched.currentData(),
                    gpu_lock=self.gpu_lock.currentData(), tearing=self.tearing.currentData(),
                    ntsync=self.ntsync.isChecked())

    def _act(self, fn, done):
        """Run one bass command for the current game; ignored while another
        one is going. done(appid, result, error) runs when it ends."""
        if self._busy or not self._loaded:
            return
        appid = self.current
        self._busy = True
        self._sync_enabled()

        def finished(result, err):
            self._busy = False
            self._sync_enabled()
            done(appid, result, err)
        call_async(lambda: fn(appid), finished, self)

    def save(self):
        vals = self.values()

        def done(appid, _r, err):
            self.say(f"That did not work: {err}" if err else
                     "Saved. It applies the next time the game starts (a new Proton version: press the Steam button below).")
            if not err:
                if self.current == appid:
                    self._saved = vals
                self._reload_proton(appid)
        self._act(lambda appid: self.client.set_game(appid, **vals), done)

    def _reload_proton(self, appid):
        """A new Proton version drops Bass's own choice: show what is left."""
        def done(p, err):
            if self.current == appid and self._loaded and not err and p is not None:
                self._show_proton(p)
        call_async(lambda: self.client.game(appid), done, self)

    def add(self):
        def done(appid, _r, err):
            if not err:
                for i in range(self.list.count()):
                    if self.list.item(i).data(256) == appid:
                        self.list.item(i).setData(THROUGH_ROLE, True)
                self._show_through()
            self.say(f"That did not work: {err}. Quit Steam (Steam > Exit) and try again." if err
                     else "Done: Steam now starts this game with your Bass settings.")
        self._act(self.client.game_add, done)

    def measure(self):
        if self._busy or not self._loaded:
            return
        if not self.list.currentItem().data(THROUGH_ROLE):
            self.say(NOT_THROUGH_TEXT)
            return
        if self.values() != self._saved:
            self.say(SAVE_FIRST_TEXT)
            return
        self._bench_action(self.client.bench_arm, MEASURE_TEXT)

    def bench_clear(self):
        if self._busy or not self._loaded:
            return
        appid = self.current
        yes, no = QMessageBox.StandardButton.Yes, QMessageBox.StandardButton.No
        if QMessageBox.question(self, "Delete measurements", CLEAR_QUESTION, yes | no, no) != yes:
            return
        if self.current != appid:
            return
        self._bench_action(self.client.bench_clear, "Results deleted.")

    def _bench_action(self, fn, success: str):
        def done(appid, message, err):
            problem = str(err) if err else message
            self.say(f"That did not work: {problem}" if problem else success)
            if self.current == appid:
                self._load_bench(appid)
        self._act(fn, done)
