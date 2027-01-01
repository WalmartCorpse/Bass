"""The Bass HUD: a slim strip on the second monitor while a game runs.

FPS and 1% low (the game's MangoHud log), processor and graphics card
temperature, and ping. Discord sits below it (hud_layout.js). Started by
bass-game's hud helper (lib/game-hud.sh) with everything as arguments:

    bass-hud --pid PID [--log DIR --since T [--sampled]] [--name GAME] [--discord]

It ends when bass-game PID ends or on TERM, and never touches the game: it
only reads the log file. The FPS numbers need that log; temperatures and ping
come without it."""

from __future__ import annotations

import argparse
import glob
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from collections import deque
from pathlib import Path

APP_ID = "org.bass.hud"
HEIGHT = 72
PING_HOST = "1.1.1.1"  # as in lib/net.sh
LOW_WINDOW = 60.0      # seconds of frames the 1% low looks at
STALE = 3.0            # seconds without a new frame: loading, or paused

BG, TEXT, FAINT, LINE = "#0b0d14", "#e2e4f0", "#8c90a5", "#20233a"
PURPLE, CYAN, AMBER, RED = "#a78bfa", "#22d3ee", "#e0a83b", "#f0616d"


# -- the screens ----------------------------------------------------------------

def second_screen(data: dict) -> str:
    """The name of the screen that is not the game's, from `kscreen-doctor -j`;
    "" with one screen. The game's: the widest (an ultrawide), else the
    primary one, as in libexec/bass-display."""
    outs = []
    for o in data.get("outputs", []):
        if not o.get("enabled") or not o.get("name"):
            continue
        mode = next((m for m in o.get("modes", []) if str(m.get("id")) == str(o.get("currentModeId"))), {})
        size = mode.get("size") or {}
        w, h = int(size.get("width") or 0), int(size.get("height") or 0)
        outs.append((o["name"], w / h if h else 0.0, int(o.get("priority") or 99)))
    if len(outs) < 2:
        return ""
    wide = [o for o in outs if o[1] >= 2]
    game = max(wide, key=lambda o: (o[1], -o[2])) if wide else min(outs, key=lambda o: o[2])
    return min((o for o in outs if o is not game), key=lambda o: o[2])[0]


# -- the numbers ----------------------------------------------------------------

class FrameLog:
    """Follows the newest MangoHud log in a folder.

    sampled: the log holds the newest frame time every 20 ms (log_interval),
    not every frame. Then a sample stands for 1/frametime frames of its
    moment, so each one is weighed with that and the 1% low stays a share of
    frames, as in `bass bench`."""

    def __init__(self, folder: str, since: float, sampled: bool):
        self.folder, self.since, self.sampled = Path(folder), since, sampled
        self.f = None
        self.path = None
        self.rest = ""
        self.cols: dict[str, int] = {}
        self.rows: deque[tuple[float, float]] = deque()  # seconds into the log, frame time in ms
        self.last = 0.0
        self.low, self.low_at = 0.0, None  # worked out once a second: it sorts a whole minute of frames

    def _newest(self):
        best, when = None, self.since - 2
        for p in self.folder.glob("*.csv"):
            if p.name.endswith("_summary.csv"):
                continue
            try:
                m = p.stat().st_mtime
            except OSError:
                continue
            if m >= when:
                best, when = p, m
        return best

    def poll(self, now: float | None = None) -> None:
        now = time.monotonic() if now is None else now
        p = self._newest()
        if p and p != self.path:  # the game (or a launcher before it) began a new one
            if self.f:
                self.f.close()
            try:
                self.f = open(p, encoding="utf-8", errors="replace")
            except OSError:
                self.f = None
                return
            self.path, self.rest, self.cols = p, "", {}
            self.rows.clear()
            self.low_at = None
        if not self.f:
            return
        lines = (self.rest + self.f.read()).split("\n")
        self.rest = lines.pop()
        for line in lines:
            parts = line.split(",")
            if not self.cols:
                if parts[0] == "fps" and "frametime" in parts and "elapsed" in parts:
                    self.cols = {n: i for i, n in enumerate(parts)}
                continue
            try:
                ms, at = float(parts[self.cols["frametime"]]), float(parts[self.cols["elapsed"]]) / 1e9
            except (ValueError, IndexError):
                continue
            if ms > 0:
                self.rows.append((at, ms))
                self.last = now
        while self.rows and self.rows[-1][0] - self.rows[0][0] > LOW_WINDOW:
            self.rows.popleft()

    def fps(self, now: float | None = None) -> tuple[float, float] | None:
        """(frames per second over the last second, 1% low); None if stale."""
        now = time.monotonic() if now is None else now
        if not self.rows or now - self.last > STALE:
            return None
        end = self.rows[-1][0]
        recent = []
        for at, ms in reversed(self.rows):  # newest first: the older minute is not looked at
            if end - at > 1.0:
                break
            recent.append(ms)
        if self.sampled:
            avg = sum(1000 / ms for ms in recent) / len(recent)
        else:
            avg = 1000 * len(recent) / sum(recent)
        if self.low_at is None or not 0 <= now - self.low_at < 0.9:
            self.low, self.low_at = self._low(), now
        return avg, self.low

    def _low(self) -> float:
        """The frame rate that the slowest 1% of frames stay under."""
        frames = sorted((ms for _at, ms in self.rows), reverse=True)
        left = 0.01 * (sum(1 / ms for ms in frames) if self.sampled else len(frames))
        for ms in frames:
            left -= 1 / ms if self.sampled else 1
            if left <= 0:
                return 1000 / ms
        return 1000 / frames[-1]

    def trace(self, n: int) -> list[float]:
        """The worst frame time in each of n slices of the last 10 seconds."""
        if not self.rows:
            return []
        end, out = self.rows[-1][0], [0.0] * n
        for at, ms in reversed(self.rows):
            if at < end - 10.5:
                break
            i = int((at - (end - 10)) / 10 * n)
            if 0 <= i <= n:
                out[min(i, n - 1)] = max(out[min(i, n - 1)], ms)
        return out


_cpu_sensor: Path | None = None


def cpu_temp() -> float | None:
    global _cpu_sensor
    if _cpu_sensor:  # found before: read just that file
        try:
            return int(_cpu_sensor.read_text()) / 1000
        except (OSError, ValueError):
            _cpu_sensor = None
    for d in glob.glob("/sys/class/hwmon/hwmon*"):
        try:
            if Path(d, "name").read_text().strip() in ("k10temp", "zenpower"):
                value = int(Path(d, "temp1_input").read_text()) / 1000
                _cpu_sensor = Path(d, "temp1_input")
                return value
        except (OSError, ValueError):
            continue
    return None


class Follow:
    """A program that prints a number now and then; the newest one, and when."""

    def __init__(self, argv: list[str], pattern: str):
        self.value: float | None = None
        self.at = 0.0
        self.re = re.compile(pattern)
        self.rest = b""
        try:
            self.p = subprocess.Popen(argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                      stderr=subprocess.DEVNULL, env={**os.environ, "LC_ALL": "C"})
            os.set_blocking(self.p.stdout.fileno(), False)
        except OSError:
            self.p = None

    def poll(self, now: float | None = None) -> float | None:
        now = time.monotonic() if now is None else now
        if self.p:
            try:
                data = self.p.stdout.read()
            except (OSError, ValueError):
                data = None
            if data:
                lines = (self.rest + data).split(b"\n")
                self.rest = lines.pop()
                for line in lines:
                    m = self.re.search(line.decode(errors="replace"))
                    if m:
                        self.value, self.at = float(m.group(1)), now
        return self.value if self.value is not None and now - self.at < 8 else None

    def stop(self):
        if self.p and self.p.poll() is None:
            self.p.terminate()
            try:
                self.p.wait(2)
            except subprocess.TimeoutExpired:
                self.p.kill()


# -- KWin -------------------------------------------------------------------------

def layout_script(output: str, discord: bool) -> str:
    js = (Path(__file__).parent / "hud_layout.js").read_text()
    for key, v in (("@OUTPUT@", output), ("@DISCORD@", discord), ("@HEIGHT@", HEIGHT)):
        js = js.replace(key, json.dumps(v))
    return js


def _kwin(*args: str) -> str:
    try:
        return subprocess.run(["qdbus6", "org.kde.KWin", *args], capture_output=True, text=True, timeout=5,
                              stdin=subprocess.DEVNULL).stdout.strip()
    except (OSError, subprocess.TimeoutExpired):
        return ""


class Layout:
    """hud_layout.js, loaded while the HUD runs."""

    NAME = "bass-hud-layout"

    def __init__(self, output: str, discord: bool):
        _kwin("/Scripting", "org.kde.kwin.Scripting.unloadScript", self.NAME)  # one left by a killed HUD
        fd, self.file = tempfile.mkstemp(".js", "bass-hud-", os.environ.get("XDG_RUNTIME_DIR"))
        with os.fdopen(fd, "w") as f:
            f.write(layout_script(output, discord))
        sid = _kwin("/Scripting", "org.kde.kwin.Scripting.loadScript", self.file, self.NAME)
        self.ok = sid.isdigit()
        if self.ok:
            _kwin(f"/Scripting/Script{sid}", "org.kde.kwin.Script.run")

    def close(self):
        """Call once the window is gone and KWin had a moment to notice."""
        _kwin("/Scripting", "org.kde.kwin.Scripting.unloadScript", self.NAME)
        Path(self.file).unlink(missing_ok=True)


def open_discord() -> None:
    """Start Discord, or bring its window back from the tray. In a unit of its
    own: it must not end with the HUD."""
    if shutil.which("vesktop"):
        subprocess.run(["systemd-run", "--user", "--quiet", "--collect", "--slice=app.slice", "--", "vesktop"],
                       stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)


# -- the strip ----------------------------------------------------------------------

def level(value: float | None, warn: float, bad: float) -> str:
    if value is None:
        return FAINT
    return RED if value >= bad else AMBER if value >= warn else TEXT


def make_strip(name: str):
    """The window; Qt is imported here so the numbers can be tested without."""
    from PySide6.QtCore import QPointF, QRectF, Qt
    from PySide6.QtGui import QColor, QFont, QFontMetricsF, QPainter, QPolygonF
    from PySide6.QtWidgets import QWidget

    class Strip(QWidget):
        def __init__(self):
            super().__init__(None, Qt.FramelessWindowHint | Qt.WindowDoesNotAcceptFocus)
            self.setAttribute(Qt.WA_ShowWithoutActivating)
            self.setWindowTitle("Bass HUD")
            self.setFixedHeight(HEIGHT)
            self.resize(1920, HEIGHT)
            self.items: list[tuple[str, str, str, str]] = []  # label, value, unit, colour
            self.trace: list[float] = []

        def show_numbers(self, items, trace):
            if (items, trace) != (self.items, self.trace):
                self.items, self.trace = items, trace
                self.update()

        def paintEvent(self, _e):
            p = QPainter(self)
            p.setRenderHint(QPainter.Antialiasing)
            w, h = self.width(), self.height()
            p.fillRect(self.rect(), QColor(BG))
            p.fillRect(QRectF(0, h - 2, w, 2), QColor(LINE))
            p.fillRect(QRectF(0, 0, 4, h), QColor(PURPLE))
            big, small = QFont(self.font()), QFont(self.font())
            big.setPixelSize(32)
            big.setWeight(QFont.DemiBold)
            big.setFeature(QFont.Tag("tnum"), 1)  # numbers that do not jump about
            small.setPixelSize(15)
            fb, fs = QFontMetricsF(big), QFontMetricsF(small)
            # every number has its own fixed place, whatever it says
            x, step = 28.0, min(200.0, (w - 56) * 0.66 / max(1, len(self.items)))
            for label, value, unit, colour in self.items:
                p.setFont(small)
                p.setPen(QColor(FAINT))
                p.drawText(QPointF(x, 22), label)
                p.setFont(big)
                p.setPen(QColor(colour))
                p.drawText(QPointF(x, 56), value)
                if unit and value != "\u2013":
                    p.setFont(small)
                    p.setPen(QColor(FAINT))
                    p.drawText(QPointF(x + fb.horizontalAdvance(value) + 5, 56), unit)
                x += step
            right = QRectF(x + 8, 0, w - x - 36, h)
            if right.width() < 120:
                return
            p.setFont(small)
            title = fs.elidedText(name, Qt.ElideRight, right.width()) if name else ""
            p.setPen(QColor(FAINT))
            p.drawText(QPointF(right.right() - fs.horizontalAdvance(title), 22), title)
            if self.trace:
                # frame times of the last 10 s; flat is smooth, a peak a stutter
                top = max(25.0, max(self.trace))
                box = QRectF(right.left(), 30, right.width(), h - 42)
                n = max(1, len(self.trace) - 1)
                pts = [QPointF(box.left() + box.width() * i / n, box.bottom() - box.height() * ms / top)
                       for i, ms in enumerate(self.trace)]
                fill = QColor(CYAN)
                fill.setAlpha(40)
                p.setPen(Qt.NoPen)
                p.setBrush(fill)
                p.drawPolygon(QPolygonF([QPointF(box.left(), box.bottom()), *pts, QPointF(box.right(), box.bottom())]))
                pen = p.pen()
                pen.setStyle(Qt.SolidLine)
                pen.setColor(QColor(CYAN))
                pen.setWidthF(1.5)
                p.setPen(pen)
                p.drawPolyline(QPolygonF(pts))
    return Strip()


def numbers(fps, cpu, gpu, ping, with_fps: bool) -> list[tuple[str, str, str, str]]:
    def whole(v):
        return "\u2013" if v is None else str(round(v))
    out = []
    if with_fps:
        out += [("FPS", whole(fps and fps[0]), "", CYAN if fps else FAINT),
                ("1% low", whole(fps and fps[1]), "", TEXT if fps else FAINT)]
    return out + [("Processor", whole(cpu), "\u00b0C", level(cpu, 80, 88)),
                  ("Graphics card", whole(gpu), "\u00b0C", level(gpu, 80, 86)),
                  ("Ping", whole(ping), "ms", level(ping, 60, 120))]


def _alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        pass
    return True


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="bass-hud")
    ap.add_argument("--pid", type=int, required=True)
    ap.add_argument("--log", default="")
    ap.add_argument("--since", type=float, default=0)
    ap.add_argument("--sampled", action="store_true")
    ap.add_argument("--name", default="")
    ap.add_argument("--discord", action="store_true")
    o = ap.parse_args(argv)
    try:
        data = json.loads(subprocess.run(["kscreen-doctor", "-j"], capture_output=True, text=True, timeout=10,
                                         stdin=subprocess.DEVNULL).stdout)
    except (OSError, ValueError, subprocess.TimeoutExpired):
        data = {}
    output = second_screen(data)
    if not output:
        return 0  # one screen: nowhere to go
    try:
        from PySide6.QtCore import QTimer
        from PySide6.QtWidgets import QApplication
    except ImportError as e:
        print(f"bass-hud: {e}", file=sys.stderr)
        return 1
    app = QApplication(["bass-hud"])
    app.setDesktopFileName(APP_ID)
    layout = Layout(output, o.discord)
    if not layout.ok:
        # without KWin's help it could land on top of the game
        layout.close()
        print("bass-hud: KWin did not take the layout script; no HUD", file=sys.stderr)
        return 1
    log = FrameLog(o.log, o.since, o.sampled) if o.log else None
    ping = Follow(["ping", "-n", "-i", "2", PING_HOST], r"time=([0-9.]+)")
    gpu = Follow(["nvidia-smi", "--query-gpu=temperature.gpu", "--format=csv,noheader,nounits", "-l", "2"],
                 r"^\s*(\d+)\s*$")
    strip = make_strip(o.name)

    def tick():
        if not _alive(o.pid):
            app.quit()
            return
        fps = trace = None
        if log:
            log.poll()
            fps = log.fps()
            trace = log.trace(120) if fps else []
        strip.show_numbers(numbers(fps, cpu_temp(), gpu.poll(), ping.poll(), bool(log)), trace or [])
    tick()
    strip.show()
    if o.discord:
        open_discord()
    timer = QTimer()
    timer.timeout.connect(tick)
    timer.start(500)
    for s in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        signal.signal(s, lambda *_: app.quit())
    app.exec()
    strip.close()
    strip.deleteLater()
    for _ in range(10):  # KWin sees the window go, and puts Discord back
        app.processEvents()
        time.sleep(0.05)
    layout.close()
    ping.stop()
    gpu.stop()
    return 0
