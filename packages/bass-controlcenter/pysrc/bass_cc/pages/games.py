from __future__ import annotations

import html

from PySide6.QtCore import Qt, QTimer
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
STUTTER_TEXT = "Find stutter causes (Bass watches every play of this game and says why it stuttered)"
TUNE_TEXT = "Find best settings"
TUNE_STOP_TEXT = "Stop finding best settings"
TUNE_STARTED_TEXT = ("Play this game normally the next few times. Bass changes one setting per session and keeps "
                     "only what clearly helps.")
TUNE_STOP_QUESTION = "Stop finding best settings? Settings Bass already kept stay."
TUNE_STOPPED_TEXT = "Stopped. Settings Bass already kept stay."
TUNE_WAIT_TEXT = ("Find best settings is waiting: Boost was already on, so Bass couldn't test fairly. Turn Boost "
                  "off before you start the game.")
TUNE_WAIT_AFTER = 3      # plays skipped in a row, as when bass notifies
PREPARE_TEXT = "Prepare game"
PREPARE_STOP_TEXT = "Stop preparing"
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


def causes_text(r: dict) -> str:
    """bass game report's causes as lines; "" when the play was not watched."""
    if not r.get("watched"):
        return ""
    lines = ["Stutter causes (last play):"] + [str(c.get("text", "")) for c in r.get("causes") or []]
    before = r.get("unchecked_before")   # a long play: the oldest samples are gone
    if len(lines) == 1:
        lines.append("No stutters in the part Bass checked." if before
                     else "No stutters in the last recorded play.")
    elif r.get("more"):
        lines.append(f"(and {r['more']} more spikes)")
    if before:
        lines.append(f"Spikes before {before} weren't checked: Bass keeps the last 2 hours of samples.")
    return "\n".join(lines)


class GamesPage(Page):
    """Per-game Bass profiles (bass game ...). Frame generation and the DLSS
    override are off for every game until switched on here for that game."""

    title = "Games"
    icon = "bass-game"

    def __init__(self, client, parent=None):
        super().__init__(client, parent)
        self.current: str | None = None
        self._loaded = False     # the form shows the current game's profile
        self._busy = False       # save, Steam button, Measure, tune or delete running
        self._tearing = "unknown"
        self._competitive = False
        self._saved: dict = {}   # the form as last loaded or saved
        self._bench_read = 0     # only the newest read of the results counts
        self._tune_read = 0      # ... of the tune status
        self._report_read = 0    # ... of the stutter report
        self._tuning = False     # Find best settings runs for the game shown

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
        self.stutter = QCheckBox(STUTTER_TEXT)
        speed.addRow(self.stutter)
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
        self.tune_btn = QPushButton(TUNE_TEXT)
        self.bench_clear_btn = QPushButton(CLEAR_TEXT)
        bench_row = QHBoxLayout()
        bench_row.addWidget(self.measure_btn)
        bench_row.addWidget(self.tune_btn)
        bench_row.addWidget(self.bench_clear_btn)
        bench_row.addStretch(1)
        form.addRow(bench_row)
        self.prepare_btn = QPushButton(PREPARE_TEXT)
        self.prepare_note = note()
        prepare_row = QHBoxLayout()
        prepare_row.addWidget(self.prepare_btn)
        prepare_row.addWidget(self.prepare_note, 1)
        form.addRow(prepare_row)
        self._prepare_read, self._preparing = 0, False
        self.prepare_timer = QTimer(self)
        self.prepare_timer.setInterval(3000)
        self.prepare_timer.timeout.connect(lambda: self.current and self._load_prepare(self.current))
        self.prepare_btn.clicked.connect(self.prepare)
        self.overlay_note = note(OVERLAY_NOTE)
        form.addRow(self.overlay_note)
        self.bench_table = note()
        self.bench_table.setTextFormat(Qt.TextFormat.RichText)
        form.addRow(self.bench_table)
        self.tune_note, self.causes_view = note(), note()
        for w in (self.tune_note, self.causes_view):   # game and process names are not markup
            w.setTextFormat(Qt.TextFormat.PlainText)
            form.addRow(w)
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
        self.tune_btn.clicked.connect(self.tune)
        self._reset_form()
        self._sync_enabled()

    def _sync_enabled(self):
        """One thing at a time, and nothing before the profile is shown."""
        ready = self._loaded and not self._busy
        for w in (self.save_btn, self.add_btn, self.measure_btn, self.tune_btn, self.bench_clear_btn, self.prepare_btn):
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
        for box in (self.mangohud, self.framegen, self.dlss, self.stutter):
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
        self._show_prepare(None)
        self._show_bench({})
        self._show_tune({})
        self._show_report({})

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
            self._fill(p)
            self.say("")
        call_async(lambda: self.client.game(appid), done, self)
        self._load_bench(appid)
        self._load_tune(appid)
        self._load_report(appid)
        self._load_prepare(appid)

    def _load_prepare(self, appid):
        self._prepare_read += 1
        read = self._prepare_read

        def done(st, err):
            if self.current == appid and read == self._prepare_read:
                self._show_prepare(None if err else st)
        call_async(lambda: self.client.prepare_status(appid), done, self)

    def _show_prepare(self, st):
        self._preparing = st is not None and st.state == "running"
        self.prepare_btn.setText(PREPARE_STOP_TEXT if self._preparing else PREPARE_TEXT)
        self.prepare_note.setText("Builds the game's shaders now, so it stutters less later." if st is None or
                                  (st.state == "none" and st.text == "Not prepared.") else st.text)
        self.prepare_timer.start() if self._preparing else self.prepare_timer.stop()

    def prepare(self):
        stop = self._preparing

        def done(appid, why, err):
            self.say(f"That did not work: {err or why}" if err or why else "")
            if self.current == appid:
                self._load_prepare(appid)
        self._act(lambda appid: self.client.prepare(appid, stop), done)

    def _fill(self, p):
        """Show a profile; from here on it is what counts as saved."""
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
        self.stutter.setChecked(p.stutter)
        self._show_proton(p)
        self._sync_speed()
        self._saved = self.values()
        self._loaded = True
        self._sync_enabled()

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

    def _load_tune(self, appid):
        self._tune_read += 1
        read = self._tune_read

        def done(games, err):
            if self.current == appid and read == self._tune_read:
                self._show_tune({} if err or games is None else games.get(appid, {}))
        call_async(self.client.tune_status, done, self)

    def _show_tune(self, t: dict):
        self._tuning = t.get("state") == "running"
        self.tune_btn.setText(TUNE_STOP_TEXT if self._tuning else TUNE_TEXT)
        text = str(t.get("text", ""))
        if self._tuning and (t.get("skipped_boost") or 0) >= TUNE_WAIT_AFTER:
            text += "\n" + TUNE_WAIT_TEXT
        self.tune_note.setText(text)
        self.tune_note.setVisible(bool(text))

    def _load_report(self, appid):
        self._report_read += 1
        read = self._report_read

        def done(r, err):
            if self.current == appid and read == self._report_read:
                self._show_report({} if err or r is None else r)
        call_async(lambda: self.client.game_report(appid), done, self)

    def _show_report(self, r: dict):
        text = causes_text(r)
        self.causes_view.setText(text)
        self.causes_view.setVisible(bool(text))

    def values(self) -> dict:
        return dict(args=self.args.text().strip(), ultrawide=self.ultrawide.currentData(),
                    surround=self.surround.isChecked(), sound=self.sound.currentData(),
                    boost=self.boost.isChecked(), mangohud=self.mangohud.isChecked(),
                    framegen=self.framegen.isChecked(), framegen_mult=self.mult.currentData(),
                    dlss=self.dlss.isChecked(), fps_cap=self.fps_cap.currentData(),
                    proton=self.proton.text().strip(), sched=self.sched.currentData(),
                    gpu_lock=self.gpu_lock.currentData(), tearing=self.tearing.currentData(),
                    ntsync=self.ntsync.isChecked(), stutter=self.stutter.isChecked())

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
        """Send only what the owner changed: bass tune (or Bass itself) may
        have written other settings since the form was loaded."""
        vals = self.values()
        changed = {k: v for k, v in vals.items() if self._saved.get(k) != v}

        def write(appid):
            send = changed
            if not send:
                if any(g.appid == appid and g.profile for g in self.client.games()):
                    return False
                send = vals   # no profile yet: Save creates it
            self.client.set_game(appid, **send)
            return True

        def done(appid, wrote, err):
            if err:
                self.say(f"That did not work: {err}")
                return
            self.say("Saved. It applies the next time the game starts (a new Proton version: press the Steam button "
                     "below)." if wrote else "Nothing to save.")
            if self.current == appid:
                self._saved = vals
                self._reload_form(appid)
        self._act(write, done)

    def _reload_form(self, appid):
        """After Save: show the profile as it is now. Nothing can be pressed
        until then; if it can't be read, the form stays as it is."""
        self._loaded = False
        self._sync_enabled()

        def done(p, err):
            if self.current != appid:
                return
            if err or p is None:
                self._loaded = True
                self._sync_enabled()
            else:
                self._fill(p)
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

    def _can_measure(self) -> bool:
        """What gets measured: the saved settings of a game that starts through Bass."""
        if not self.list.currentItem().data(THROUGH_ROLE):
            self.say(NOT_THROUGH_TEXT)
            return False
        if self.values() != self._saved:
            self.say(SAVE_FIRST_TEXT)
            return False
        return True

    def measure(self):
        if self._busy or not self._loaded or not self._can_measure():
            return
        self._bench_action(self.client.bench_arm, MEASURE_TEXT)

    def tune(self):
        if self._busy or not self._loaded:
            return
        if not self._tuning:
            if self._can_measure():
                self._bench_action(self.client.tune_start, TUNE_STARTED_TEXT)
        elif self._confirm(TUNE_TEXT, TUNE_STOP_QUESTION):
            self._bench_action(self.client.tune_cancel, TUNE_STOPPED_TEXT)

    def bench_clear(self):
        if self._busy or not self._loaded:
            return
        if self._confirm("Delete measurements", CLEAR_QUESTION):
            self._bench_action(self.client.bench_clear, "Results deleted.")

    def _confirm(self, title: str, question: str) -> bool:
        """Yes/No, default No; also False if another game was picked meanwhile."""
        appid = self.current
        yes, no = QMessageBox.StandardButton.Yes, QMessageBox.StandardButton.No
        return QMessageBox.question(self, title, question, yes | no, no) == yes and self.current == appid

    def _bench_action(self, fn, success: str):
        def done(appid, message, err):
            problem = str(err) if err else message
            self.say(f"That did not work: {problem}" if problem else success)
            if self.current == appid:
                self._load_bench(appid)
                self._load_tune(appid)
                self._load_report(appid)   # deleting results removes logs
        self._act(fn, done)
