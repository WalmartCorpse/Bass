"""The second-monitor HUD: its numbers, its screen, and the whole program."""
import json
import os
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path

import pytest

from bass_cc import hud

ROOT = Path(__file__).resolve().parents[2]
HEAD = ("os,cpu,gpu,ram,kernel,driver,cpuscheduler\nBass,x,y,z,1,2,3\nfps,frametime,cpu_load,cpu_power,gpu_load,"
        "cpu_temp,gpu_temp,gpu_core_clock,gpu_mem_clock,gpu_vram_used,gpu_power,ram_used,swap_used,process_rss,"
        "cpu_mhz,elapsed\n")


def row(at, ms):
    return f"{1000 / ms},{ms},1,2,3,4,5,6,7,8,9,1,1,1,1,{int(at * 1e9)}\n"


def out(name, w, h, prio, enabled=True):
    return {"name": name, "enabled": enabled, "priority": prio, "currentModeId": "1",
            "modes": [{"id": "1", "size": {"width": w, "height": h}, "refreshRate": 60}]}


def test_second_screen():
    wide, phil = out("DP-1", 2560, 1080, 2), out("HDMI-A-1", 1920, 1080, 1)
    assert hud.second_screen({"outputs": [wide, phil]}) == "HDMI-A-1"  # the ultrawide is the game's, primary or not
    assert hud.second_screen({"outputs": [out("A", 1920, 1080, 1), out("B", 1920, 1080, 2)]}) == "B"
    assert hud.second_screen({"outputs": [wide]}) == ""
    assert hud.second_screen({"outputs": [wide, {**phil, "enabled": False}]}) == ""
    assert hud.second_screen({}) == ""


def test_every_frame_log(tmp_path):
    f = tmp_path / "game_1.csv"
    at, text = 0.0, HEAD
    for i in range(2000):  # 200 FPS, and 2 in 100 frames take 20 ms
        ms = 20.0 if i % 50 == 0 else 5.0
        at += ms / 1000
        text += row(at, ms)
    f.write_text(text)
    log = hud.FrameLog(str(tmp_path), 0, False)
    log.poll(10.0)
    fps, low = log.fps(10.0)
    assert fps == pytest.approx(1000 / 5.3, rel=0.03) and low == pytest.approx(50)


def test_sampled_log_says_the_same_as_every_frame(tmp_path):
    # 98 frames of 5 ms and 2 of 20 ms, over and over, looked at every 20 ms
    frames, at = [], 0.0
    for i in range(12000):
        ms = 20.0 if i % 50 == 0 else 5.0
        at += ms / 1000
        frames.append((at, ms))
    text, t, i = HEAD, 0.0, 0
    while t < frames[-1][0] - 1:
        t += 0.0203
        while frames[i][0] < t:
            i += 1
        text += row(t, frames[i][1])
    (tmp_path / "g.csv").write_text(text)
    log = hud.FrameLog(str(tmp_path), 0, True)
    log.poll(1.0)
    fps, low = log.fps(1.0)
    assert fps == pytest.approx(1000 / 5.3, rel=0.12) and low == pytest.approx(50)


def test_log_grows_half_lines_stale_and_a_new_file(tmp_path):
    f = tmp_path / "launcher.csv"
    log = hud.FrameLog(str(tmp_path), time.time(), True)
    log.poll(0)
    assert log.fps(0) is None and log.trace(5) == []
    f.write_text(HEAD + row(1, 10) + "99,10,1")
    log.poll(1)
    assert log.fps(1)[0] == pytest.approx(100) and len(log.rows) == 1
    with open(f, "a") as h:
        h.write(",1,1,1,1,1,1,1,1,1,1,1,1,1100000000\n")
    log.poll(2)
    assert len(log.rows) == 2
    assert log.fps(6) is None  # nothing new for 4 s: a loading screen
    (tmp_path / "x_summary.csv").write_text("no")
    g = tmp_path / "game.csv"
    g.write_text(HEAD + row(0.5, 4))
    os.utime(g, (time.time() + 5, time.time() + 5))
    log.poll(7)
    assert log.fps(7)[0] == pytest.approx(250) and len(log.rows) == 1


def test_trace_keeps_the_worst_frame():
    log = hud.FrameLog("/nonexistent", 0, True)
    log.rows.extend([(0.0, 5.0), (5.0, 40.0), (5.01, 5.0), (10.0, 6.0)])
    t = log.trace(10)
    assert max(t) == 40.0 and t[9] == 6.0 and len(t) == 10


def test_numbers_and_colours():
    n = hud.numbers((143.4, 90.2), 61.2, 87, None, True)
    assert [x[1] for x in n] == ["143", "90", "61", "87", "\u2013"]
    assert n[2][3] == hud.TEXT and n[3][3] == hud.RED and n[4][3] == hud.FAINT
    assert [x[0] for x in hud.numbers(None, None, None, 10, False)] == ["Processor", "Graphics card", "Ping"]


def test_layout_script_on_a_pretend_kwin():
    if not shutil.which("node"):
        pytest.skip("no node")
    js = ROOT / "packages/bass-controlcenter/pysrc/bass_cc/hud_layout.js"
    r = subprocess.run(["node", str(ROOT / "tests/hud/layout.js"), str(js)], capture_output=True, text=True)
    assert r.returncode == 0, r.stderr
    s = hud.layout_script('x"; evil(); "', True)
    assert '"x\\"; evil(); \\""' in s and "@" not in s.split("(function", 1)[1]


@pytest.fixture
def world(tmp_path):
    """Programs the HUD starts, each logging how it was called."""
    b = tmp_path / "bin"
    b.mkdir()
    screens = json.dumps({"outputs": [out("DP-1", 2560, 1080, 1), out("HDMI-A-1", 1920, 1080, 2)]})
    for name, body in {"kscreen-doctor": f"echo '{screens}'",
                       "qdbus6": 'case "$*" in *loadScript*) cp "$4" "$D/loaded.js"; echo 7;; esac',
                       "ping": "while :; do echo '64 bytes from 1.1.1.1: icmp_seq=1 time=12.3 ms'; sleep 0.2; done",
                       "nvidia-smi": "while :; do echo 66; sleep 0.2; done",
                       "vesktop": ":", "systemd-run": ":"}.items():
        (b / name).write_text(f'#!/bin/bash\nD="{tmp_path}"\necho "{name} $*" >>"$D/calls"\n{body}\n')
        (b / name).chmod(0o755)
    env = {**os.environ, "PATH": f"{b}:{os.environ['PATH']}", "QT_QPA_PLATFORM": "offscreen",
           "XDG_RUNTIME_DIR": str(tmp_path), "PYTHONPATH": str(ROOT / "packages/bass-controlcenter/pysrc")}
    (tmp_path / "calls").write_text("")

    def start(*args):
        return subprocess.Popen([sys.executable, "-c", "import sys; from bass_cc.hud import main; sys.exit(main())",
                                 *args], env=env, stderr=subprocess.PIPE, text=True)
    return tmp_path, b, start


def wait(what, secs=15):
    end = time.time() + secs
    while time.time() < end:
        if what():
            return True
        time.sleep(0.05)
    return False


def test_the_whole_hud_starts_and_cleans_up_when_the_game_ends(world):
    pytest.importorskip("PySide6")
    d, _b, start = world
    game = subprocess.Popen(["sleep", "60"])
    p = start("--pid", str(game.pid), "--log", str(d), "--discord", "--name", "Deadlock")
    calls = d / "calls"
    try:
        assert wait(lambda: "systemd-run --user --quiet --collect --slice=app.slice -- vesktop" in calls.read_text())
        assert '"HDMI-A-1"' in (d / "loaded.js").read_text()
        time.sleep(0.5)
        game.kill()
        game.wait()  # a zombie would still count as alive
        assert p.wait(10) == 0, p.stderr.read()
    finally:
        game.kill()
        p.kill()
    lines = calls.read_text().splitlines()
    unload = "qdbus6 org.kde.KWin /Scripting org.kde.kwin.Scripting.unloadScript bass-hud-layout"
    assert lines.count(unload) == 2 and lines[-1] == unload
    assert list(d.glob("bass-hud-*.js")) == []
    assert not wait(lambda: False, 0.3)
    left = subprocess.run(["pgrep", "-f", str(d / "bin")], capture_output=True, text=True).stdout
    assert left == "", "ping or nvidia-smi was left running"


def test_hud_ends_on_term_and_gives_up_without_kwin_or_a_second_screen(world):
    pytest.importorskip("PySide6")
    d, b, start = world
    p = start("--pid", str(os.getpid()))
    assert wait(lambda: "ping" in (d / "calls").read_text())
    time.sleep(0.5)
    p.send_signal(signal.SIGTERM)
    assert p.wait(10) == 0
    assert "vesktop" not in (d / "calls").read_text()
    (b / "qdbus6").write_text("#!/bin/sh\n")
    p = start("--pid", str(os.getpid()))
    assert p.wait(15) == 1 and "no HUD" in p.stderr.read()
    (b / "kscreen-doctor").write_text("#!/bin/sh\necho '{}'\n")
    assert start("--pid", str(os.getpid())).wait(15) == 0
