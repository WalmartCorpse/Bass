"""bass-detective (packages/bass-cli/libexec): the stutter detective's watcher.

Every test runs against a fake --root tree standing in for /proc,
/sys/fs/cgroup and the systemd unit folders; nothing reads the real system.
"""

import importlib.machinery
import importlib.util
import json
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

import pytest

SCRIPT = Path(__file__).resolve().parents[2] / "packages" / "bass-cli" / "libexec" / "bass-detective"
UID = os.getuid()


def load():
    loader = importlib.machinery.SourceFileLoader("bass_detective", str(SCRIPT))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


@pytest.fixture
def d():
    return load()


def stat_line(pid, comm, ppid, utime, stime=0):
    # pid (comm) state ppid pgrp session tty tpgid flags minflt cminflt majflt cmajflt utime stime ...
    return f"{pid} ({comm}) S {ppid} {pid} {pid} 0 -1 4194560 100 0 0 0 {utime} {stime} 0 0 20 0 1 0 100 0 0\n"


def put_proc(root, pid, comm, ppid, utime, stime=0):
    p = root / "proc" / str(pid)
    p.mkdir(parents=True, exist_ok=True)
    # written in place (same inode), as the kernel's file reads: the
    # sampler keeps the file open
    with open(p / "stat", "w") as f:
        f.write(stat_line(pid, comm, ppid, utime, stime))


def put_psi(root, name, total):
    p = root / "proc" / "pressure"
    p.mkdir(parents=True, exist_ok=True)
    with open(p / name, "w") as f:
        f.write(f"some avg10=0.00 avg60=0.00 avg300=0.00 total={total}\n"
                f"full avg10=0.00 avg60=0.00 avg300=0.00 total=0\n")


def ring_lines(out):
    lines = []
    for n in ("ring.0", "ring.1"):
        f = out / n
        if f.exists():
            lines += [json.loads(x) for x in f.read_text().splitlines()]
    return lines


# -- the pieces ----------------------------------------------------------------------

def test_parse_stat_handles_spaces_and_parens_in_comm(d):
    pid, comm, ppid, ticks = d.parse_stat(stat_line(4242, "Web (Content) x", 17, 300, 45))
    assert (pid, comm, ppid, ticks) == (4242, "Web (Content) x", 17, 345)
    assert d.parse_stat("garbage") is None
    assert d.parse_stat("") is None


def test_psi_some_share_from_total_deltas(d):
    text = "some avg10=1.00 avg60=0.50 avg300=0.10 total=1250000\nfull avg10=0 avg60=0 avg300=0 total=9\n"
    assert d.psi_some_total(text) == 1250000
    assert d.psi_some_total("nothing here") is None
    # 50 ms stalled in 250 ms
    assert d.psi_share(1000000, 1050000, 250000) == pytest.approx(0.2)
    # clamped to 0..1; nothing to compare with gives 0
    assert d.psi_share(0, 900000, 250000) == 1.0
    assert d.psi_share(500, 100, 250000) == 0.0
    assert d.psi_share(None, 100, 250000) == 0.0
    assert d.psi_share(100, 200, 0) == 0.0


def test_cores_from_tick_deltas(d):
    # 50 ticks at 100 per second in 0.25 s: 2 cores
    assert d.cores(50, 0.25, 100) == pytest.approx(2.0)
    assert d.cores(0, 1.0, 100) == 0.0
    assert d.cores(-5, 1.0, 100) == 0.0
    assert d.cores(10, 0.0, 100) == 0.0


def test_game_flag_from_descendants_of_pid(d, tmp_path):
    ppids = {100: 1, 101: 100, 102: 101, 103: 102, 200: 1, 201: 200}
    assert d.descendants(ppids, 100) == {100, 101, 102, 103}
    assert d.descendants(ppids, 999) == {999}
    # through the sampler: the game's processes carry 1, the rest 0
    root = tmp_path
    put_proc(root, 100, "bass-game", 1, 0)
    put_proc(root, 101, "wine64", 100, 0)
    put_proc(root, 102, "Game.exe", 101, 0)
    put_proc(root, 200, "firefox", 1, 0)
    s = d.Sampler(root=str(root), pid=100, nv=[], vk=[], clk_tck=100, proc_every=1)
    s.sample(0.0, 1000.0)
    put_proc(root, 102, "Game.exe", 101, 75)  # 3 cores in 0.25 s
    put_proc(root, 200, "firefox", 1, 25)  # 1 core
    put_proc(root, 101, "wine64", 100, 5)
    rec = s.sample(0.25, 1000.25)
    assert rec["top"] == [["Game.exe", 3.0, 1], ["firefox", 1.0, 0], ["wine64", 0.2, 1]]


def test_fossilize_cores_summed(d, tmp_path):
    assert d.fossilize_cores([("fossilize_repla", 1.5), ("fossilize_repla", 0.75), ("steam", 3.0)]) == 2.25
    root = tmp_path
    put_proc(root, 100, "bass-game", 1, 0)
    put_proc(root, 300, "fossilize_repla", 1, 0)
    put_proc(root, 301, "fossilize_repla", 1, 0)
    put_proc(root, 400, "steam", 1, 0)
    s = d.Sampler(root=str(root), pid=100, nv=[], vk=[], clk_tck=100, proc_every=1)
    assert s.sample(0.0, 1000.0)["fz"] == 0
    put_proc(root, 300, "fossilize_repla", 1, 50)
    put_proc(root, 301, "fossilize_repla", 1, 25)
    put_proc(root, 400, "steam", 1, 25)
    assert s.sample(0.25, 1000.25)["fz"] == 3.0


def test_psi_fields_in_a_sample(d, tmp_path):
    root = tmp_path
    put_proc(root, 100, "bass-game", 1, 0)
    for n in ("cpu", "io", "memory"):
        put_psi(root, n, 1000)
    s = d.Sampler(root=str(root), pid=100, nv=[], vk=[], clk_tck=100, proc_every=1)
    first = s.sample(0.0, 1000.0)
    assert (first["cpu"], first["io"], first["mem"]) == (0.0, 0.0, 0.0)
    put_psi(root, "cpu", 1000 + 62500)  # 25% of 250 ms
    put_psi(root, "io", 1000 + 250000)  # all of it
    put_psi(root, "memory", 1000 + 25000)  # 10%
    rec = s.sample(0.25, 1000.25)
    assert (rec["cpu"], rec["io"], rec["mem"]) == (0.25, 1.0, 0.1)
    assert rec["t"] == 1000.25
    assert set(rec) == {"t", "cpu", "io", "mem", "top", "fz", "nv", "vk", "tm"}


def test_new_service_cgroup_with_a_timer_unit_is_reported_once(d, tmp_path, monkeypatch):
    root = tmp_path
    monkeypatch.setenv("HOME", "/home/tester")
    monkeypatch.delenv("XDG_CONFIG_HOME", raising=False)
    put_proc(root, 100, "bass-game", 1, 0)
    sysd = root / "sys/fs/cgroup/system.slice"
    userd = root / f"sys/fs/cgroup/user.slice/user-{UID}.slice/user@{UID}.service/background.slice"
    sysd.mkdir(parents=True)
    userd.mkdir(parents=True)
    (sysd / "sshd.service").mkdir()  # there from the start: never reported
    (root / "etc/systemd/system").mkdir(parents=True)
    (root / "usr/lib/systemd/system").mkdir(parents=True)
    (root / "home/tester/.config/systemd/user").mkdir(parents=True)
    (root / "usr/lib/systemd/system/sshd.timer").write_text("")
    s = d.Sampler(root=str(root), pid=100, nv=[], vk=[], clk_tck=100, interval=0.25)
    t = [0.0]

    def tms():
        # one second of samples: the timers are looked for on its first one
        out = []
        for _ in range(4):
            out.append(s.sample(t[0], 1000 + t[0])["tm"])
            t[0] += 0.25
        return out

    assert tms() == [[], [], [], []]
    (sysd / "updatedb.service").mkdir()
    (root / "usr/lib/systemd/system/updatedb.timer").write_text("")
    (sysd / "plain.service").mkdir()  # no timer: not reported
    (userd / "backup.service").mkdir()
    (root / "home/tester/.config/systemd/user/backup.timer").write_text("")
    assert tms() == [["backup.service", "updatedb.service"], [], [], []]
    assert tms() == [[], [], [], []]
    # gone and back: a new run, reported again
    (sysd / "updatedb.service").rmdir()
    assert tms() == [[], [], [], []]
    (sysd / "updatedb.service").mkdir()
    assert tms() == [["updatedb.service"], [], [], []]


def test_cache_growth_counted_once_per_second(d, tmp_path):
    root = tmp_path
    put_proc(root, 100, "bass-game", 1, 0)
    nv1 = root / "nv1"
    nv2 = root / "lib/shadercache/570/nvidiav1"
    vk = root / "vk"
    for p in (nv1, nv2 / "a/b", vk):
        p.mkdir(parents=True)
    (nv1 / "old.bin").write_bytes(b"x" * 1000)
    s = d.Sampler(root=str(root), pid=100, nv=[str(nv1), str(nv2), str(root / "missing")], vk=[str(vk)],
                  clk_tck=100, interval=0.25, proc_every=1)
    t = 0.0
    recs = []

    def step():
        nonlocal t
        recs.append(s.sample(t, 1000 + t))
        t += 0.25

    step()  # baseline: nothing grew yet
    (nv1 / "new.bin").write_bytes(b"x" * 100)
    (nv2 / "a/b/deep.bin").write_bytes(b"x" * 50)  # depth 3: counted
    (nv2 / "a/b/c").mkdir()
    (nv2 / "a/b/c/deeper.bin").write_bytes(b"x" * 7)  # depth 4: not counted
    (vk / "cache.bin").write_bytes(b"x" * 30)
    for _ in range(4):
        step()
    assert [r["nv"] for r in recs] == [0, 0, 0, 0, 150]
    assert [r["vk"] for r in recs] == [0, 0, 0, 0, 30]
    for _ in range(4):
        step()
    assert [r["nv"] for r in recs[5:]] == [0, 0, 0, 0]


def test_cache_scan_follows_proc_every(d, tmp_path):
    # the overhead knob also slows the cache scan (every N seconds)
    root = tmp_path
    put_proc(root, 100, "bass-game", 1, 0)
    nv = root / "nv"
    nv.mkdir()
    s = d.Sampler(root=str(root), pid=100, nv=[str(nv)], vk=[], clk_tck=100, interval=0.25, proc_every=2)
    recs = [s.sample(0.0, 1000.0)]
    (nv / "new.bin").write_bytes(b"x" * 10)
    for i in range(1, 9):
        recs.append(s.sample(i * 0.25, 1000 + i * 0.25))
    assert [r["nv"] for r in recs] == [0, 0, 0, 0, 0, 0, 0, 0, 10]


def test_process_scan_every_nth_sample_keeps_the_last_numbers(d, tmp_path):
    # 2 is the default (the overhead target): every 2nd sample
    assert d.Sampler(root=str(tmp_path), pid=100, nv=[], vk=[]).proc_every == 2
    root = tmp_path
    put_proc(root, 100, "bass-game", 1, 0)
    put_proc(root, 200, "steam", 1, 0)
    s = d.Sampler(root=str(root), pid=100, nv=[], vk=[], clk_tck=100, interval=0.25, proc_every=2)
    s.sample(0.0, 1000.0)
    put_proc(root, 200, "steam", 1, 50)
    assert s.sample(0.25, 1000.25)["top"] == []  # no scan this sample
    assert s.sample(0.5, 1000.5)["top"] == [["steam", 1.0, 0]]  # 50 ticks in 0.5 s
    assert s.sample(0.75, 1000.75)["top"] == [["steam", 1.0, 0]]  # kept until the next scan


# -- the program ----------------------------------------------------------------------

def run(args, **kw):
    return subprocess.run([sys.executable, "-I", str(SCRIPT), *args], capture_output=True, text=True,
                          timeout=30, **kw)


def fake_game(tmp_path, pid=4242):
    root = tmp_path / "root"
    put_proc(root, pid, "bass-game", 1, 0)
    for n in ("cpu", "io", "memory"):
        put_psi(root, n, 0)
    return root


def test_ring_switches_segments_and_keeps_both(tmp_path):
    root = fake_game(tmp_path)
    out = tmp_path / "session"
    r = run(["--pid", "4242", "--out", str(out), "--root", str(root), "--interval", "0.01",
             "--seg-lines", "3", "--max-samples", "7"])
    assert r.returncode == 0, r.stderr
    assert r.stderr == ""
    seg0 = [json.loads(x) for x in (out / "ring.0").read_text().splitlines()]
    seg1 = [json.loads(x) for x in (out / "ring.1").read_text().splitlines()]
    # 1-3 went to ring.0, 4-6 to ring.1, then ring.0 was emptied for the 7th
    assert len(seg1) == 3 and len(seg0) == 1
    assert seg0[0]["t"] > seg1[-1]["t"] > seg1[0]["t"]
    assert all(set(x) == {"t", "cpu", "io", "mem", "top", "fz", "nv", "vk", "tm"} for x in seg0 + seg1)


def test_exits_when_the_game_pid_is_gone(tmp_path):
    root = fake_game(tmp_path)
    out = tmp_path / "session"
    # gone from the start: exits at once, 0
    r = run(["--pid", "999", "--out", str(out), "--root", str(root), "--interval", "0.01"])
    assert r.returncode == 0, r.stderr
    # gone while it runs
    p = subprocess.Popen([sys.executable, "-I", str(SCRIPT), "--pid", "4242", "--out", str(out),
                          "--root", str(root), "--interval", "0.05"], stderr=subprocess.PIPE, text=True)
    try:
        for _ in range(100):
            if (out / "ring.0").exists() and (out / "ring.0").read_text():
                break
            time.sleep(0.05)
        (root / "proc/4242/stat").unlink()
        (root / "proc/4242").rmdir()
        assert p.wait(timeout=10) == 0
        assert p.stderr.read() == ""
    finally:
        p.kill()
        p.wait()


def test_sigterm_flushes_and_exits_0(tmp_path):
    root = fake_game(tmp_path)
    out = tmp_path / "session"
    p = subprocess.Popen([sys.executable, "-I", str(SCRIPT), "--pid", "4242", "--out", str(out),
                          "--root", str(root), "--interval", "0.02"], stderr=subprocess.PIPE, text=True)
    try:
        for _ in range(100):
            if (out / "ring.0").exists() and len((out / "ring.0").read_text().splitlines()) >= 3:
                break
            time.sleep(0.05)
        p.send_signal(signal.SIGTERM)
        assert p.wait(timeout=10) == 0
        assert p.stderr.read() == ""
    finally:
        p.kill()
        p.wait()
    text = (out / "ring.0").read_text()
    assert text.endswith("\n")
    lines = ring_lines(out)
    assert len(lines) >= 3  # every line whole JSON


def test_bad_arguments_are_a_plain_error(tmp_path):
    r = run(["--pid", "x", "--out", str(tmp_path)])
    assert r.returncode == 2
    assert "Traceback" not in r.stderr
    blocker = tmp_path / "file"
    blocker.write_text("")
    root = fake_game(tmp_path)
    r = run(["--pid", "4242", "--out", str(blocker / "session"), "--root", str(root), "--max-samples", "1"])
    assert r.returncode == 1
    assert "Traceback" not in r.stderr
    assert r.stderr.startswith("bass-detective: ")
