"""bass-audio-delay: when it gives up a size, and that it puts things back."""
import importlib.machinery
import importlib.util
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

import pytest

PATH = Path(__file__).resolve().parents[2] / "packages/bass-cli/libexec/bass-audio-delay"


@pytest.fixture
def m():
    sys.dont_write_bytecode = True
    loader = importlib.machinery.SourceFileLoader("bass_audio_delay", str(PATH))
    mod = importlib.util.module_from_spec(importlib.util.spec_from_loader("bass_audio_delay", loader))
    loader.exec_module(mod)
    return mod


def play(j, seconds, misses):
    """Errors at the given seconds; the sizes it went through."""
    got, errors = [], 0
    for t in range(seconds):
        errors += misses(t)
        j.row(t, 42, errors)
        s = j.decide(t)
        if s is not None:
            got.append(s)
            if s == 0:
                break  # it has let go
    return got


def test_judge(m):
    assert play(m.Judge(128), 600, lambda t: 0) == []
    assert play(m.Judge(128), 600, lambda t: t == 3) == []          # while it settles
    assert play(m.Judge(128), 600, lambda t: t % 100 == 50) == []   # one now and then is a loading screen
    assert play(m.Judge(128), 600, lambda t: 1) == [256, 512, 0]
    assert play(m.Judge(128), 600, lambda t: t < 60) == [256, 512]
    assert play(m.Judge(512), 60, lambda t: 1) == [0]


def test_a_node_number_used_again_is_not_a_miss(m):
    j = m.Judge(128)
    for t, e in ((0, 0), (10, 500), (11, 0), (12, 0)):
        j.row(t, 9, e)
    assert j.missed == 500
    j.row(13, 10, 900)  # a node seen for the first time brings its old count
    assert j.missed == 500


def test_row_reads_pw_tops_lines(m):
    # the format string of pipewire's pw-top.c, filled in
    line = "%s %4.1d %6.1d %6.1d %s %s %s %s  %3.1d %16.16s %s%s" % (
        "R", 53, 256, 48000, " 38.2us", "  4.1us", " 0.01", " 0.00", 7, "S24LE 2 48000", " + ", "alsa_output.GoXLR")
    assert m.ROW.match(line).groups() == ("53", "7")
    idle = "%s %4.1d %6.1d %6.1d %s %s %s %s  %3.1d %16.16s %s%s" % (
        "S", 30, 0, 0, "   --- ", "   --- ", " --- ", " --- ", 0, "", "", "Dummy-Driver")
    assert m.ROW.match(idle).groups() == ("30", "0")
    assert not m.ROW.match("S   ID  QUANT   RATE    WAIT    BUSY   W/Q   B/Q  ERR FORMAT           NAME ")


@pytest.fixture
def pw(tmp_path):
    b = tmp_path / "bin"
    b.mkdir()
    (tmp_path / "q").write_text("0")
    (b / "pw-metadata").write_text(f"""#!/bin/bash
if [ $# -gt 2 ]; then echo "$5" >"{tmp_path}/q"; echo "$5" >>"{tmp_path}/log"; exit; fi
echo "update: id:0 key:'clock.force-quantum' value:'$(cat "{tmp_path}/q")' type:''"
""")
    (b / "pw-top").write_text("#!/bin/bash\nwhile :; do echo 'R 53 256 48000 1.0us 1.0us 0.01 0.00 0 S24LE x'; sleep 0.2; done\n")
    for f in b.iterdir():
        f.chmod(0o755)
    env = {**os.environ, "PATH": f"{b}:{os.environ['PATH']}"}
    (tmp_path / "log").write_text("")
    return tmp_path, lambda *a: subprocess.Popen([sys.executable, str(PATH), *a], env=env)


def until(fn, secs=10):
    end = time.time() + secs
    while time.time() < end and not fn():
        time.sleep(0.05)
    return fn()


def test_on_while_the_game_runs_then_back(pw):
    d, start = pw
    game = subprocess.Popen(["sleep", "60"])
    p = start("--pid", str(game.pid), "--start", "128")
    assert until(lambda: (d / "q").read_text().strip() == "128")
    game.kill()
    game.wait()
    assert p.wait(10) == 0 and (d / "q").read_text().strip() == "0"


def test_term_puts_it_back_but_never_the_owners_choice(pw):
    d, start = pw
    p = start("--pid", str(os.getpid()), "--start", "256")
    assert until(lambda: (d / "q").read_text().strip() == "256")
    (d / "q").write_text("64")  # the owner, meanwhile
    time.sleep(0.5)
    p.send_signal(signal.SIGTERM)
    assert p.wait(10) == 0 and (d / "q").read_text() == "64"
    (d / "log").write_text("")
    assert start("--pid", str(os.getpid()), "--start", "256").wait(10) == 0
    assert (d / "log").read_text() == ""
