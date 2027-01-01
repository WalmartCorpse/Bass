"""bass-prepare with a pretend fossilize_replay that writes the driver's files."""
import json
import os
import signal
import subprocess
import sys
import time
from pathlib import Path

import pytest

TOOL = Path(__file__).resolve().parents[2] / "packages/bass-cli/libexec/bass-prepare"


def foz(path, graphics, compute=0):
    path.parent.mkdir(parents=True, exist_ok=True)
    b = b"\x81FOSSILIZEDB" + b"\0\0\0\6"
    for tag, n in ((6, graphics), (7, compute), (4, 5)):
        for i in range(n):
            b += f"{tag:024x}{i:016x}".encode() + (3).to_bytes(4, "little") + bytes(12) + b"abc"
    path.write_bytes(b)


@pytest.fixture
def pc(tmp_path):
    steam, cache = tmp_path / "Steam", tmp_path / "Steam/steamapps/shadercache/570"
    foz(cache / "fozpipelinesv6/steam_pipeline_cache.foz", 2500, 40)
    foz(cache / "fozpipelinesv6/steamapprun_pipeline_cache.ab/steam_pipeline_cache.foz", 2600)  # mostly the same ones
    foz(cache / "fozpipelinesv6/replay_cache.x.foz", 9000)  # not a recording
    (steam / "ubuntu12_64").mkdir(parents=True)
    t = steam / "ubuntu12_64/fossilize_replay"
    t.write_text(f"""#!/bin/bash
echo "$*|$__GL_SHADER_DISK_CACHE_PATH|$__GL_SHADER_DISK_CACHE_APP_NAME|$LD_PRELOAD|$ENABLE_VK_LAYER_VALVE_steam_fossilize_1" >>"{tmp_path}/calls"
[ -e "{tmp_path}/slow" ] && sleep 30
case "$*" in $(cat "{tmp_path}/crash" 2>/dev/null)) kill -SEGV $$ ;; esac
d="$__GL_SHADER_DISK_CACHE_PATH/GLCache/drv/gpu"; mkdir -p "$d"
echo x >>"$d/$__GL_SHADER_DISK_CACHE_APP_NAME.bin"; echo x >>"$d/$__GL_SHADER_DISK_CACHE_APP_NAME.toc"
""")
    t.chmod(0o755)
    mod = tmp_path / "sys/module/nvidia"
    mod.mkdir(parents=True)
    (mod / "version").write_text("620.70\n")
    statefile, rd = tmp_path / "state/570.json", tmp_path / "run"
    rd.mkdir()

    class Pc:
        d, files, nv = tmp_path, cache, cache / "nvidiav1/GLCache/drv/gpu"
        args = [sys.executable, str(TOOL), "--steam", str(steam), "--cache", str(cache), "--state", str(statefile),
                "--run-dir", str(rd)]
        env = {**os.environ, "BASS_ROOT": str(tmp_path), "LD_PRELOAD": "", "ENABLE_VK_LAYER_VALVE_steam_fossilize_1": "1"}

        def go(self): return subprocess.run(self.args, env=self.env).returncode
        def check(self): return subprocess.run([*self.args, "--check"], env=self.env, capture_output=True, text=True).stdout.strip()
        def state(self): return json.loads(statefile.read_text())
        def calls(self): return (tmp_path / "calls").read_text().splitlines() if (tmp_path / "calls").exists() else []
    return Pc()


def test_builds_in_slices_under_its_own_name(pc):
    assert pc.check() == "none"
    assert pc.go() == 0
    s = pc.state()
    assert (s["state"], s["done"], s["total"], s["lost"]) == ("ready", 2600, 2600, 0)
    calls = pc.calls()
    assert len(calls) == 3
    assert "--graphics-pipeline-range 0 1000 --compute-pipeline-range 0 40" in calls[0]
    assert "--graphics-pipeline-range 2000 2147483647 --compute-pipeline-range 0 0" in calls[2]
    assert "replay_cache" not in calls[0] and calls[0].count(".foz") == 2
    # the driver is pointed at the game's folder; nothing of a game launch leaks in
    assert calls[0].split("|")[1:] == [str(pc.files / "nvidiav1"), "bass_prepared_work", "", ""]
    assert sorted(p.name for p in pc.nv.iterdir()) == ["bass_prepared.bin", "bass_prepared.toc"]
    assert pc.check() == "ready"
    assert pc.go() == 0 and len(pc.calls()) == 3  # nothing new: nothing done


def test_a_new_driver_or_new_recordings_make_it_stale(pc):
    pc.go()
    (pc.d / "sys/module/nvidia/version").write_text("630.10\n")
    assert pc.check() == "stale"
    pc.go()
    assert pc.check() == "ready"
    foz(pc.files / "fozpipelinesv6/steamapp_pipeline_cache.foz", 3000)
    assert pc.check() == "stale"


def test_one_crash_costs_one_slice_all_crashes_keep_the_old_result(pc):
    (pc.d / "crash").write_text("*range?1000?2000*")
    assert pc.go() == 0
    assert pc.state()["lost"] == 1 and "1 of 3 parts" in pc.state()["text"]
    (pc.d / "sys/module/nvidia/version").write_text("2\n")
    (pc.d / "crash").write_text("*")
    assert pc.go() == 1 and pc.state()["state"] == "failed"
    assert (pc.nv / "bass_prepared.bin").exists() and not (pc.nv / "bass_prepared_work.bin").exists()


def test_stops_for_a_game_and_on_term(pc):
    (pc.d / "slow").touch()
    p = subprocess.Popen(pc.args, env=pc.env)
    while not pc.calls():
        time.sleep(0.05)
    (pc.d / "run" / str(os.getpid())).touch()
    assert p.wait(10) == 4 and "a game started" in pc.state()["text"]
    (pc.d / "run" / str(os.getpid())).unlink()
    p = subprocess.Popen(pc.args, env=pc.env)
    while len(pc.calls()) < 2:
        time.sleep(0.05)
    p.send_signal(signal.SIGTERM)
    assert p.wait(10) == 4 and pc.state()["state"] == "stopped"
    assert subprocess.run(["pgrep", "-f", str(pc.d / "Steam/ubuntu12_64")], capture_output=True).returncode == 1


def test_nothing_recorded_or_no_steam_tool_is_said_plainly(pc):
    for f in pc.files.rglob("*.foz"):
        f.unlink()
    assert pc.go() == 3 and "Shader Pre-Caching" in pc.state()["text"]
    (pc.d / "Steam/ubuntu12_64/fossilize_replay").unlink()
    assert pc.go() == 1 and "Start Steam once" in pc.state()["text"]


def test_a_cut_off_recording_is_read_as_far_as_it_goes(pc):
    f = pc.files / "fozpipelinesv6/steam_pipeline_cache.foz"
    f.write_bytes(f.read_bytes()[:-30])
    (pc.files / "fozpipelinesv6/steamapprun_pipeline_cache.ab/steam_pipeline_cache.foz").write_bytes(b"x" * 99)
    assert pc.go() == 0 and pc.state()["total"] == 2500
