"""The game-start window: `bass-game-start <appid>`.

bass-game runs it on a game's first start through Bass (no profile of the
owner's yet, GAME_PROMPT=on), before the game. It shows the game's sound
(the Bass 7.1 and competitive tuning, pre-set by Bass) on top and a few play
options below, counts down from 10 and then starts the game with what it
shows. Each touch of a control restarts the countdown at 30 s (the owner is
choosing; if he walks away the game still starts).

Contract with bass-game:
  exit 0     play (Play, Enter, Esc, closing the window, the countdown)
  stdout     one KEY=VALUE line per setting shown: SURROUND SOUND MANGOHUD
             FPS_CAP ULTRAWIDE, and FRAMEGEN where the switch is shown (FRAMEGEN=1
             only when Play saved it; off is always printed). bass-game
             applies them to this launch on top of the profile.
  Remember   (ticked by default) with Play or Enter writes them with `bass game
             set`, so the window never shows again for that game. Closing the
             window, Esc and the countdown save nothing: the window asks again
             next time.
  exit != 0  bad arguments or the profile could not be read: bass-game starts
             the game with the profile as it is (any failure means play).

Ban safety: frame generation is never offered for a game on the competitive
list, and only ever comes from the saved profile: with Remember unticked the
switch is off and greyed out, and FRAMEGEN=1 is never printed unless Play
saved it.
Bass never touches GoXLR faders; nothing here does either.
"""

from __future__ import annotations

import sys
from typing import Callable, TextIO

from PySide6.QtCore import QEvent, QObject, QRectF, QSize, Qt, QTimer, Signal
from PySide6.QtGui import QColor, QFont, QFontMetrics, QIcon, QPainter, QPainterPath, QPalette, QPen
from PySide6.QtWidgets import (QAbstractButton, QApplication, QButtonGroup, QDialog, QFrame, QHBoxLayout,
                               QLabel, QPushButton, QVBoxLayout, QWidget)

from .client import BassClient, GameProfile

ICON = "bass-game"
COUNTDOWN = 10   # seconds before the game starts on its own
RESTART = 30     # after each touch of a control
WIDTH, MARGIN = 470, 22
HEAR_NOTE = "7.1 isn't set up yet: Control Center \u203a Sound \u203a Set up 7.1"

FPS_CAP = [("Off", "off"), ("Auto", "auto")]
ULTRAWIDE = [("Off", "off"), ("Centered", "center"), ("Stretch", "stretch"), ("Native", "native")]

# The Bass look (logo and icon colours, Konsole/Plasma dark background).
BG = "#0b0d14"
CARD = "#121420"
LINE = "#20233a"
FIELD = "#1a1d2c"
TEXT = "#e2e4f0"
FAINT = "#8c90a5"
PURPLE = "#8b5cf6"
PURPLE_HI = "#a78bfa"
CYAN = "#22d3ee"

STYLE = f"""
QDialog#gamestart {{ background: {BG}; }}
QLabel {{ color: {TEXT}; background: transparent; }}
QLabel#tag {{ color: {CYAN}; border: 1px solid rgba(34, 211, 238, 0.45); border-radius: 8px;
             padding: 2px 9px; font-size: 12px; font-weight: 600; }}
QFrame#card {{ background: {CARD}; border: 1px solid {LINE}; border-radius: 14px; }}
QLabel#section {{ color: {PURPLE_HI}; font-size: 11px; font-weight: 700; letter-spacing: 2px; }}
QLabel#hint, QLabel#note {{ color: {FAINT}; font-size: 12px; }}
QLabel#rowlabel {{ font-size: 13px; }}
QLabel#countdown {{ color: {FAINT}; font-size: 13px; }}
QFrame#segtrack {{ background: {FIELD}; border: 1px solid {LINE}; border-radius: 9px; }}
QPushButton#seg {{ background: transparent; color: {FAINT}; border: 1px solid transparent; border-radius: 7px;
                  padding: 4px 12px; font-size: 13px; min-height: 18px; }}
QPushButton#seg:hover {{ color: {TEXT}; }}
QPushButton#seg:checked {{ background: {PURPLE}; color: white; }}
QPushButton#seg:focus {{ border: 1px solid {CYAN}; }}
QPushButton#play {{ background: {PURPLE}; color: white; font-size: 16px; font-weight: 700; border: 2px solid {PURPLE};
                   border-radius: 12px; padding: 10px 38px; }}
QPushButton#play:hover {{ background: {PURPLE_HI}; border-color: {PURPLE_HI}; }}
QPushButton#play:focus {{ border: 2px solid {CYAN}; }}
QPushButton#play:pressed {{ background: #7c4dff; }}
"""


def _dark_palette() -> QPalette:
    p = QPalette()
    for role, c in ((QPalette.Window, BG), (QPalette.Base, FIELD), (QPalette.AlternateBase, CARD),
                    (QPalette.WindowText, TEXT), (QPalette.Text, TEXT), (QPalette.ButtonText, TEXT),
                    (QPalette.Button, FIELD), (QPalette.Highlight, PURPLE), (QPalette.HighlightedText, "#ffffff"),
                    (QPalette.ToolTipBase, CARD), (QPalette.ToolTipText, TEXT), (QPalette.PlaceholderText, FAINT)):
        p.setColor(role, QColor(c))
    return p


class _Toggle(QAbstractButton):
    """A checkable row with its own painting (no style plugin needed)."""

    def __init__(self, text: str, size: int = 13, parent=None):
        super().__init__(parent)
        self.setText(text)
        self.setCheckable(True)
        self.setCursor(Qt.PointingHandCursor)
        f = QFont(self.font())
        f.setPixelSize(size)
        self.setFont(f)

    def hitButton(self, pos):  # the whole row, label included
        return self.rect().contains(pos)

    def _colors(self):
        a = 1.0 if self.isEnabled() else 0.38
        text = QColor(TEXT)
        text.setAlphaF(a)
        return text, a


class Switch(_Toggle):
    """Label on the left, on/off switch on the right."""

    TRACK = QSize(42, 24)

    def sizeHint(self):
        fm = self.fontMetrics()
        return QSize(fm.horizontalAdvance(self.text()) + 24 + self.TRACK.width(),
                     max(fm.height(), self.TRACK.height()) + 12)

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        text, a = self._colors()
        tw, th = self.TRACK.width(), self.TRACK.height()
        track = QRectF(self.width() - tw - 3, (self.height() - th) / 2, tw, th)
        p.setPen(text)
        p.drawText(self.rect().adjusted(0, 0, -tw - 12, 0), Qt.AlignVCenter | Qt.AlignLeft, self.text())
        on = self.isChecked()
        fill = QColor(PURPLE if on else "#2a2e44")
        fill.setAlphaF(a)
        p.setPen(QPen(QColor(CYAN), 2) if self.hasFocus() else Qt.NoPen)
        p.setBrush(fill)
        p.drawRoundedRect(track, th / 2, th / 2)
        knob = QColor("#ffffff" if on else "#aeb2c6")
        knob.setAlphaF(a)
        d = th - 6
        x = track.right() - d - 3 if on else track.left() + 3
        p.setPen(Qt.NoPen)
        p.setBrush(knob)
        p.drawEllipse(QRectF(x, track.top() + 3, d, d))


class Check(_Toggle):
    """A checkbox drawn in the Bass colours: box on the left, label right."""

    BOX = 18

    def sizeHint(self):
        fm = self.fontMetrics()
        return QSize(self.BOX + 10 + fm.horizontalAdvance(self.text()) + 4, max(fm.height(), self.BOX) + 10)

    def paintEvent(self, _e):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        text, _a = self._colors()
        b = self.BOX
        box = QRectF(1, (self.height() - b) / 2, b, b)
        on = self.isChecked()
        p.setPen(QPen(QColor(CYAN if self.hasFocus() else (PURPLE if on else "#3a3e58")), 1.5))
        p.setBrush(QColor(PURPLE if on else FIELD))
        p.drawRoundedRect(box, 5, 5)
        if on:
            path = QPainterPath()
            path.moveTo(box.left() + 4.5, box.center().y() + 0.5)
            path.lineTo(box.left() + 7.5, box.bottom() - 5)
            path.lineTo(box.right() - 4, box.top() + 5)
            p.setPen(QPen(QColor("#ffffff"), 2, Qt.SolidLine, Qt.RoundCap, Qt.RoundJoin))
            p.setBrush(Qt.NoBrush)
            p.drawPath(path)
        p.setPen(text)
        p.drawText(self.rect().adjusted(b + 10, 0, 0, 0), Qt.AlignVCenter | Qt.AlignLeft, self.text())


class Segmented(QFrame):
    """One-tap choice between a few values (Off / Auto ...)."""

    changed = Signal(str)

    def __init__(self, options: list[tuple[str, str]], value: str, parent=None):
        super().__init__(parent)
        self.setObjectName("segtrack")
        opts = list(options)
        if value not in [v for _l, v in opts]:  # e.g. a fixed FPS cap from a Bass default
            opts.append((value, value))
        self._opts = opts
        lay = QHBoxLayout(self)
        lay.setContentsMargins(2, 2, 2, 2)
        lay.setSpacing(2)
        self.group = QButtonGroup(self)
        self.group.setExclusive(True)
        self._buttons: list[QPushButton] = []
        for i, (label, v) in enumerate(opts):
            b = QPushButton(label)
            b.setObjectName("seg")
            b.setCheckable(True)
            b.setAutoDefault(False)  # Enter plays; it never picks a segment
            b.setCursor(Qt.PointingHandCursor)
            b.setChecked(v == value)
            self.group.addButton(b, i)
            self._buttons.append(b)
            lay.addWidget(b)
        self.group.idClicked.connect(lambda i: self.changed.emit(self._opts[i][1]))

    def options(self) -> list[tuple[str, str]]:
        return list(self._opts)

    def buttons(self) -> list[QPushButton]:
        return list(self._buttons)

    def value(self) -> str:
        i = self.group.checkedId()
        return self._opts[i][1] if i >= 0 else self._opts[0][1]


def _label(text: str, name: str) -> QLabel:
    lab = QLabel(text)
    lab.setObjectName(name)
    return lab


def _card() -> tuple[QFrame, QVBoxLayout]:
    card = QFrame()
    card.setObjectName("card")
    lay = QVBoxLayout(card)
    lay.setContentsMargins(18, 14, 18, 14)
    lay.setSpacing(2)
    return card, lay


class GameStartWindow(QDialog):
    def __init__(self, client: BassClient, profile: GameProfile, seconds: int = COUNTDOWN,
                 hear_ready: bool = True, parent=None):
        super().__init__(parent)
        self.client, self.profile, self.appid = client, profile, profile.appid
        self.outcome: str | None = None  # "play" (Play/Enter), "close" (window/Esc) or "timeout"
        self.result: dict[str, str] = {}  # what bass-game gets for this launch
        name = profile.name or f"Game {profile.appid}"
        self.setObjectName("gamestart")
        self.setWindowTitle(f"{name} - Bass")
        self.setWindowIcon(QIcon.fromTheme(ICON))
        self.setWindowFlag(Qt.WindowStaysOnTopHint, True)
        self.setPalette(_dark_palette())
        self.setStyleSheet(STYLE)
        self.setFixedWidth(WIDTH)

        outer = QVBoxLayout(self)
        outer.setContentsMargins(MARGIN, 20, MARGIN, 18)
        outer.setSpacing(14)

        # Header: icon, game name, what Bass picked for its sound.
        head = QHBoxLayout()
        head.setSpacing(12)
        icon = QLabel()
        pm = self.windowIcon().pixmap(40, 40)
        if not pm.isNull():
            icon.setPixmap(pm)
            head.addWidget(icon)
        self.title = _label(name, "title")
        # One line next to the tag: a long name gets a smaller font, then "...".
        tf = QFont(self.font())
        tf.setPixelSize(12)
        tf.setWeight(QFont.DemiBold)
        tag_w = max(QFontMetrics(tf).horizontalAdvance(t) for t in ("Competitive", "Full sound", "Stereo")) + 22
        room = WIDTH - 2 * MARGIN - (52 if not pm.isNull() else 0) - 12 - tag_w - 4
        f = QFont(self.title.font())
        f.setWeight(QFont.Bold)
        for px in (22, 20, 18):
            f.setPixelSize(px)
            if QFontMetrics(f).horizontalAdvance(name) <= room:
                break
        self.title.setFont(f)
        short = QFontMetrics(f).elidedText(name, Qt.ElideRight, room)
        if short != name:
            self.title.setText(short)
            self.title.setToolTip(name)
        head.addWidget(self.title)
        self.tag = _label("", "tag")
        head.addWidget(self.tag, 0, Qt.AlignVCenter)
        head.addStretch(1)
        outer.addLayout(head)

        # Sound: the big part.
        card, lay = _card()
        self.sound_head = _label("SOUND", "section")
        lay.addWidget(self.sound_head)
        lay.addSpacing(4)
        self.surround = Switch("7.1 surround", 16)
        self.surround.setChecked(profile.surround)
        lay.addWidget(self.surround)
        self._comp0 = profile.sound == "competitive" or (profile.sound == "auto" and profile.competitive)
        self.competitive = Switch("Competitive tuning", 16)
        self.competitive.setChecked(self._comp0)
        lay.addWidget(self.competitive)
        self.comp_hint = _label("Footsteps and callouts clearer", "hint")
        lay.addWidget(self.comp_hint)
        # Hear-better off: the switches still count (remembered for later).
        self.hear_note: QLabel | None = None
        if not hear_ready:
            lay.addSpacing(6)
            self.hear_note = _label(HEAR_NOTE, "note")
            lay.addWidget(self.hear_note)
        outer.addWidget(card)

        # Play: compact.
        card, lay = _card()
        self.play_head = _label("PLAY", "section")
        lay.addWidget(self.play_head)
        lay.addSpacing(2)
        self.mangohud = Switch("FPS overlay", 13)
        self.mangohud.setChecked(profile.mangohud)
        lay.addWidget(self.mangohud)
        self.fps_cap = Segmented(FPS_CAP, profile.fps_cap)
        lay.addLayout(self._row("FPS cap", self.fps_cap))
        self.ultrawide = Segmented(ULTRAWIDE, profile.ultrawide)
        lay.addLayout(self._row("Ultrawide", self.ultrawide))
        self.framegen: Switch | None = None
        self.framegen_note: QLabel | None = None
        if not profile.competitive:  # ban safety: never offered for a competitive game
            self.framegen = Switch("Frame generation", 13)
            self.framegen.setChecked(profile.framegen)
            lay.addWidget(self.framegen)
            self.framegen_note = _label("Hooks into the game: only in games without online anti-cheat.", "note")
            lay.addWidget(self.framegen_note)
        outer.addWidget(card)

        # Remember, countdown, Play.
        foot = QHBoxLayout()
        foot.setSpacing(12)
        self.remember = Check("Remember for this game", 13)
        self.remember.setChecked(True)
        foot.addWidget(self.remember)
        foot.addStretch(1)
        self.countdown = _label("", "countdown")
        foot.addWidget(self.countdown)
        self.play = QPushButton("Play")
        self.play.setObjectName("play")
        self.play.setCursor(Qt.PointingHandCursor)
        self.play.setDefault(True)
        self.play.setAutoDefault(True)
        foot.addWidget(self.play)
        outer.addLayout(foot)

        self.surround.toggled.connect(self._sync)
        self.competitive.toggled.connect(self._sync)
        self._sync()
        self._framegen_on = bool(self.framegen and self.framegen.isChecked())
        self.remember.toggled.connect(self._sync_framegen)

        # Touching any control means the owner is choosing: stop the countdown.
        for sig in (self.surround.toggled, self.competitive.toggled, self.mangohud.toggled,
                    self.remember.toggled, self.fps_cap.changed, self.ultrawide.changed):
            sig.connect(self._touched)
        if self.framegen is not None:
            self.framegen.toggled.connect(self._touched)
        self._controls = [self.surround, self.competitive, self.mangohud, self.remember,
                          *self.fps_cap.buttons(), *self.ultrawide.buttons()]
        if self.framegen is not None:
            self._controls.append(self.framegen)
        for c in self._controls:
            c.installEventFilter(self)

        self.play.clicked.connect(self.play_now)
        self.remaining = seconds
        self.timer = QTimer(self)
        self.timer.setInterval(1000)
        self.timer.timeout.connect(self._tick)
        self._show_countdown()
        self.timer.start()
        self.play.setFocus()

    def _row(self, text: str, control: QWidget) -> QHBoxLayout:
        row = QHBoxLayout()
        row.setContentsMargins(0, 5, 3, 5)
        row.addWidget(_label(text, "rowlabel"))
        row.addStretch(1)
        row.addWidget(control)
        return row

    # -- state --------------------------------------------------------------------
    def _sync(self, *_):
        # 7.1 off plays stereo, which has no competitive tuning.
        self.competitive.setEnabled(self.surround.isChecked())
        self.comp_hint.setText("Footsteps and callouts clearer" if self.surround.isChecked()
                               else "Works with 7.1 surround on")
        if not self.surround.isChecked():
            self.tag.setText("Stereo")
        elif self.competitive.isChecked():
            self.tag.setText("Competitive")
        else:
            self.tag.setText("Full sound")

    def _sync_framegen(self, remember: bool):
        # Frame generation only ever through the saved profile: without
        # Remember it is off and greyed out (back as it was when re-ticked).
        if self.framegen is None:
            return
        if remember:
            self.framegen.setEnabled(True)
            self.framegen.setChecked(self._framegen_on)
        else:
            self._framegen_on = self.framegen.isChecked()
            self.framegen.setChecked(False)
            self.framegen.setEnabled(False)

    def _sound_value(self) -> str:
        on = self.competitive.isChecked()
        if on == self._comp0:
            return self.profile.sound  # untouched: auto keeps following Bass's list
        return "competitive" if on else "full"

    def values(self) -> dict[str, str]:
        """What the window shows, as profile KEY -> value (the stdout contract)."""
        b = lambda x: "1" if x.isChecked() else "0"  # noqa: E731
        v = {"SURROUND": b(self.surround), "SOUND": self._sound_value(), "MANGOHUD": b(self.mangohud),
             "FPS_CAP": self.fps_cap.value(), "ULTRAWIDE": self.ultrawide.value()}
        if self.framegen is not None:  # off without Remember (see _sync_framegen)
            v["FRAMEGEN"] = b(self.framegen)
        return v

    # -- countdown ----------------------------------------------------------------
    def _show_countdown(self):
        self.countdown.setText(f"Starting in {self.remaining}…")

    def _tick(self):
        if self.outcome is not None:
            return
        self.remaining -= 1
        if self.remaining <= 0:
            self._finish("timeout")
        else:
            self._show_countdown()

    def _touched(self, *_):
        # The owner is choosing: give him 30 s from his last touch.
        if self.outcome is None:
            self.remaining = RESTART
            self._show_countdown()
            self.timer.start()

    def eventFilter(self, obj: QObject, ev: QEvent) -> bool:
        if ev.type() in (QEvent.MouseButtonPress, QEvent.KeyPress, QEvent.Wheel):
            self._touched()
        return False

    # -- play ---------------------------------------------------------------------
    def play_now(self):
        self._finish("play")

    def reject(self):  # Esc: the game still starts, with what is shown; nothing saved
        self._finish("close")

    def closeEvent(self, ev):  # closing never cancels the game; nothing saved
        self._finish("close")
        ev.accept()

    def _finish(self, how: str):
        if self.outcome is not None:
            return
        self.outcome = how
        self.timer.stop()
        self.hide()
        vals = self.values()
        saved = False
        if how == "play" and self.remember.isChecked():
            try:
                self.client.set_game(self.appid, **{k.lower(): v for k, v in vals.items()})
                saved = True
            except Exception as e:  # the game starts anyway, with these settings
                print(f"bass-game-start: could not remember the settings: {e}", file=sys.stderr)
        if not saved and vals.get("FRAMEGEN") == "1":  # on only ever from the saved profile
            del vals["FRAMEGEN"]
        self.result = vals
        self.done(0)


def run(appid: str, client: BassClient | None = None, out: TextIO | None = None, seconds: int = COUNTDOWN,
        on_show: Callable[[GameStartWindow], None] | None = None) -> int:
    """Show the window for appid; print the chosen settings on out. 0 = play."""
    client = client or BassClient()
    out = out if out is not None else sys.stdout
    try:
        profile = client.game(appid)
    except Exception as e:
        print(f"bass-game-start: could not read the game's profile: {e}", file=sys.stderr)
        return 1
    try:  # 7.1 not set up yet? Unknown counts as set up (no line).
        st = client.hear()
        hear_ready = (st.hear and st.surround) or not st.available
    except Exception:
        hear_ready = True
    w = GameStartWindow(client, profile, seconds, hear_ready=hear_ready)
    w.show()
    w.raise_()
    w.activateWindow()
    if on_show is not None:
        QTimer.singleShot(0, lambda: on_show(w))
    w.exec()
    if w.outcome is None:
        return 1
    for k, v in w.result.items():
        out.write(f"{k}={v}\n")
    out.flush()
    return 0


def main(argv: list[str] | None = None) -> int:
    argv = list(sys.argv if argv is None else argv)
    # 0 is a non-Steam shortcut: no game to ask about (bass-game skips it too).
    if len(argv) != 2 or not argv[1].isdigit() or len(argv[1]) > 10 or int(argv[1]) == 0:
        print("usage: bass-game-start <steam appid>  (run by bass-game)", file=sys.stderr)
        return 2
    try:
        app = QApplication.instance() or QApplication(argv)
        app.setDesktopFileName("org.bass.gamestart")
        app.setPalette(_dark_palette())
        return run(argv[1])
    except Exception as e:  # bass-game plays with the profile as it is
        print(f"bass-game-start: {e}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
