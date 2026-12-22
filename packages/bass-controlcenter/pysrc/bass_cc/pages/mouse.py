from __future__ import annotations

from PySide6.QtCore import Qt, Signal
from PySide6.QtWidgets import QComboBox, QFrame, QHBoxLayout, QLabel, QPushButton, QSlider, QVBoxLayout, QWidget

from ..bg import call_async, run_process
from ..swipe import MIN_WIDTH, split_swipes, tilt
from .base import Page

SETUP_TEXT = "Some mice pull a little up or down when you swipe sideways. Bass can straighten that."
RELOGIN_TEXT = "Log out and back in once, then come back here."
STOPPED_TEXT = "Rotation stopped working after an update"
IGNORED_TEXT = "Your system ignored the straightening for this mouse"
NO_MOUSE_TEXT = "No mouse found. Plug it in, then open this page again."
SWIPE_TEXT = "Hold the mouse the way you play, then swipe left and right across this box 10 times."
BOX_IDLE = "Click here to start"
BOX_BUSY = "Swipe left and right. {n} of 10 wide swipes. Click when you are done."
NOTE_TEXT = ("Most shooters read the mouse directly (raw input), so the speed curve mostly changes the desktop "
             "and has little effect in CS2 or Deadlock.")
ACCEL = [("flat", "Flat (no acceleration, recommended)"), ("gentle", "Gentle"), ("classic", "Classic")]
SWIPES = 10


class SwipeBox(QFrame):
    """The only place the tilt is measured: pointer positions inside this box."""

    clicked = Signal()
    moved = Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self.setMouseTracking(True)
        self.setMinimumSize(420, 180)
        self.setStyleSheet("SwipeBox { border: 2px dashed #8b5cf6; border-radius: 8px; background: #0b0d14 }")
        lay = QVBoxLayout(self)
        self.label = QLabel(BOX_IDLE)
        self.label.setAlignment(Qt.AlignCenter)
        self.label.setWordWrap(True)
        self.label.setStyleSheet("color: #22d3ee")
        self.label.setAttribute(Qt.WA_TransparentForMouseEvents)
        lay.addWidget(self.label)
        self.clear()

    def clear(self):
        self._segments = [[]]  # a new one each time the pointer leaves the box

    def add_point(self, t: float, x: float, y: float):
        self._segments[-1].append((t, x, y))
        self.moved.emit()

    def swipes(self) -> list:
        return [s for seg in self._segments for s in split_swipes(seg)]

    def mouseMoveEvent(self, e):
        p = e.position()
        self.add_point(e.timestamp(), p.x(), p.y())

    def mousePressEvent(self, _e):
        self.clicked.emit()

    def leaveEvent(self, _e):
        self._segments.append([])


def _wide(swipes: list) -> list:
    """Short movements (settling, turning round) are not swipes."""
    return [s for s in swipes if abs(s[0]) >= MIN_WIDTH]


def _signed(rotation: int) -> int:
    return rotation - 360 if rotation > 180 else rotation


class MousePage(Page):
    """Mouse tuning (bass mouse ...): a fixed straightening angle, one of three
    speed curves, and Piper for DPI. All fixed and the same in every game."""

    title = "Mouse"
    icon = "bass-mouse"

    def __init__(self, client, parent=None):
        super().__init__(client, parent)
        self.device: str | None = None  # picked by the owner (several mice)
        self.st = None
        self.testing = False
        self._suggested = 0

        def label(text=""):
            w = QLabel(text)
            w.setWordWrap(True)
            return w

        def row(*widgets):
            r = QHBoxLayout()
            for w in widgets:
                r.addWidget(w)
            r.addStretch(1)
            return r

        self.picker = QComboBox()
        self.lay.addLayout(row(self.picker))
        self.picker.hide()
        self.state = label()
        self.lay.addWidget(self.state)

        self.controls = QWidget()
        col = QVBoxLayout(self.controls)
        col.setContentsMargins(0, 0, 0, 0)
        self.setup_btn = QPushButton("Set up straightening")
        col.addLayout(row(self.setup_btn))

        self.straighten = QWidget()
        s = QVBoxLayout(self.straighten)
        s.setContentsMargins(0, 0, 0, 0)
        s.addWidget(label("<b>Straighten my swipe</b>"))
        s.addWidget(label(SWIPE_TEXT))
        self.box = SwipeBox()
        s.addWidget(self.box)
        self.result = label()
        s.addWidget(self.result)
        self.apply_btn = QPushButton("Apply")
        self.undo_btn = QPushButton("Undo")
        s.addLayout(row(self.apply_btn, self.undo_btn))
        self.slider = QSlider(Qt.Horizontal)
        self.slider.setRange(-30, 30)
        self.slider.setTracking(False)  # applied when let go
        self.slider.setMaximumWidth(360)
        self.angle = QLabel("")
        s.addWidget(label("Or set the angle by hand:"))
        s.addLayout(row(self.slider, self.angle))
        col.addWidget(self.straighten)

        col.addWidget(label("<b>Acceleration</b>"))
        self.accel_btns = {}
        for key, text in ACCEL:
            b = QPushButton(text)
            b.setCheckable(True)
            b.clicked.connect(lambda _on, k=key: self._accel(k))
            self.accel_btns[key] = b
        col.addLayout(row(*self.accel_btns.values()))
        self.note = label(NOTE_TEXT)
        self.note.setStyleSheet("color: palette(placeholder-text)")
        col.addWidget(self.note)
        self.piper_label = label("<b>DPI and polling rate</b>")
        col.addWidget(self.piper_label)
        self.piper_btn = QPushButton("Open Piper")
        col.addLayout(row(self.piper_btn))
        self.lay.addWidget(self.controls)
        self.lay.addWidget(self.status)
        self.finish_layout()
        self.controls.hide()

        self.picker.activated.connect(self._picked)
        self.setup_btn.clicked.connect(self.prepare)
        self.box.clicked.connect(self._box_clicked)
        self.box.moved.connect(self._moved)
        self.apply_btn.clicked.connect(self._apply_suggested)
        self.undo_btn.clicked.connect(self.undo)
        self.slider.sliderMoved.connect(lambda v: self.angle.setText(f"{v}°"))
        self.slider.valueChanged.connect(self._slid)
        self.piper_btn.clicked.connect(self.piper)

    # -- reading ------------------------------------------------------------
    def refresh(self):
        """The page was opened: recover an interrupted swipe test, then read."""
        self.cancel_test()
        self.say("")
        self._load(end_first=True)

    def _load(self, end_first: bool = False):
        want = self.device
        self.box.setEnabled(False)

        def read():
            error = self.client.mouse_test_end() if end_first else ""
            st, mice = self.client.mouse_status(), []
            if st.choose:
                mice = self.client.mouse_list()
                if mice:
                    ids = [m[0] for m in mice]
                    st = self.client.mouse_status(want if want in ids else ids[0])
            return error, st, mice

        def done(res, err):
            self.box.setEnabled(True)
            if err or res is None:
                self.say(f"Could not read the mouse: {err}")
                return
            error, st, mice = res
            if error:
                self.say(error)
            self._show(st, mice)
        call_async(read, done, self)

    def _show(self, st, mice):
        self.st = st
        self.picker.clear()
        names = [n for _, n in mice]
        for sysname, name in mice:
            self.picker.addItem(f"{name} ({sysname})" if names.count(name) > 1 else name, sysname)
        self.picker.setVisible(bool(mice))
        if mice:
            self.picker.setCurrentIndex(max(self.picker.findData(st.device), 0))
        if not st.device:
            self.state.setText(NO_MOUSE_TEXT)
            self.controls.hide()
            return
        self.controls.show()

        setup = straighten = False
        if st.rotation_works is False:
            text = IGNORED_TEXT
        elif st.rotation_supported:
            text, straighten = "" if mice else st.name, True
        elif st.relogin_needed:
            text = RELOGIN_TEXT
        elif st.quirk:
            text = STOPPED_TEXT
        else:
            text, setup = SETUP_TEXT, True
        self.state.setText(text)
        self.setup_btn.setVisible(setup)
        self.straighten.setVisible(straighten)

        angle = _signed(st.rotation)
        self.slider.blockSignals(True)
        self.slider.setValue(angle)
        self.slider.blockSignals(False)
        self.angle.setText(f"{angle}°")
        self._offer(0)
        self.result.setText("")
        for key, b in self.accel_btns.items():
            b.setChecked(st.accel == key)
        self.piper_label.setVisible(st.piper)
        self.piper_btn.setVisible(st.piper)

    def _picked(self, _i):
        self.cancel_test()
        self.device = self.picker.currentData()
        self.say("")
        self._load()

    # -- actions --------------------------------------------------------------
    def _act(self, fn):
        """Run a bass mouse action; show what it says if it did not work."""
        def done(message, err):
            self.say(f"That did not work: {err}" if err else message or "")
            self._load()
        call_async(fn, done, self)

    def prepare(self):
        dev = self.st.device
        self._act(lambda: self.client.mouse_prepare(dev))

    def _accel(self, preset: str):
        dev = self.st.device
        self._act(lambda: self.client.mouse_accel(preset, dev))

    def _slid(self, value: int):
        self.angle.setText(f"{value}°")
        dev = self.st.device
        self._act(lambda: self.client.mouse_test_apply(value % 360, dev))

    def _apply_suggested(self):
        dev, deg = self.st.device, (self.st.rotation + self._suggested) % 360
        self._act(lambda: self.client.mouse_test_apply(deg, dev))

    def undo(self):
        dev = self.st.device
        self._act(lambda: self.client.mouse_undo(dev))

    def piper(self):
        self.piper_btn.setEnabled(False)

        def done(code, _out):
            self.piper_btn.setEnabled(True)
            self.say("" if code == 0 else "Piper closed with an error, or could not be opened.")
            self._load()
        self._piper_proc = run_process(self.client.mouse_piper_argv(), done, self)

    # -- swipe test -------------------------------------------------------------
    # test-begin and test-end run directly (they take a moment), so the mouse is
    # never left flat by a start that finishes after the page was left.
    def _offer(self, degrees: int):
        self._suggested = degrees
        self.apply_btn.setVisible(bool(degrees))

    def _box_clicked(self):
        if self.testing:
            self._finish_test()
            return
        try:
            error = self.client.mouse_test_begin(self.st.device)
        except Exception as e:  # noqa: BLE001 - shown, never crashes the page
            error = str(e)
        if error:
            self.say(error)
            return
        self.testing = True
        self.say("")
        self.result.setText("")
        self._offer(0)
        self.box.clear()
        self.box.label.setText(BOX_BUSY.format(n=0))
        self._enable_while_testing(False)

    def _moved(self):
        if not self.testing:
            return
        swipes = self.box.swipes()
        self.box.label.setText(BOX_BUSY.format(n=min(len(_wide(swipes)), SWIPES)))
        if len(_wide(swipes[:-1])) >= SWIPES:  # the last one is still going
            self._finish_test(swipes[:-1])

    def _finish_test(self, swipes=None):
        swipes = self.box.swipes() if swipes is None else swipes
        self.cancel_test()
        r = tilt(_wide(swipes))
        if not r.ok:
            self.result.setText(r.reason)
            return
        deg = round(r.degrees)
        self._offer(deg)
        self.result.setText(f"Your swipes tilt {abs(deg)}° {'up' if deg > 0 else 'down'}-right. Straighten them?"
                            if deg else "Your swipes are straight. Nothing to change.")

    def cancel_test(self):
        """Always ends a running test: the owner's speed curve comes back."""
        if not self.testing:
            return
        self.testing = False
        self.box.label.setText(BOX_IDLE)
        self._enable_while_testing(True)
        try:
            error = self.client.mouse_test_end()
        except Exception as e:  # noqa: BLE001
            error = str(e)
        if error:
            self.say(error)

    def _enable_while_testing(self, on: bool):
        for w in (*self.accel_btns.values(), self.slider, self.undo_btn, self.piper_btn, self.picker):
            w.setEnabled(on)

    def hideEvent(self, e):
        self.cancel_test()
        super().hideEvent(e)
