"""bass-oc: the search on a pretend PC that freezes, errs, and gets too hot."""
import importlib.machinery
import importlib.util
import json
import random
import struct
import subprocess
import sys
from pathlib import Path

import pytest

LIBEXEC = Path(__file__).resolve().parents[2] / "packages/bass-cli/libexec"


def load():
    loader = importlib.machinery.SourceFileLoader("bass_oc", str(LIBEXEC / "bass-oc"))
    m = importlib.util.module_from_spec(importlib.util.spec_from_loader("bass_oc", loader))
    loader.exec_module(m)
    return m


@pytest.fixture
def oc(monkeypatch, tmp_path):
    sys.dont_write_bytecode = True
    m = load()
    monkeypatch.setattr(m, "ROOT", str(tmp_path))
    m.calls = []
    monkeypatch.setattr(m, "sh", lambda *a, **k: (m.calls.append(a), (0, ""))[1])
    monkeypatch.setattr(m.signal, "signal", lambda *a: None)
    m.klog = []
    monkeypatch.setattr(m, "kernel_lines", lambda since=None, boot="0": list(m.klog))
    return m


class Freeze(BaseException):
    """The PC froze: nothing after this line runs, no cleanup either."""


class FakeCpu:
    def __init__(self, oc, truth):
        self.oc, self.truth, self.now = oc, truth, [0] * 8
        self.cores = {c: [c, c + 8] for c in range(8)}
        self.why = None

    def open(self):
        if self.why:
            raise self.oc.Unsupported(self.why)

    def close(self): pass
    def get(self, c): return self.now[c]

    def set(self, v):
        assert len(v) == 8 and all(-30 <= x <= 0 for x in v)
        self.now = list(v)


class FakeGpu:
    name = "NVIDIA GeForce RTX 4070"

    def __init__(self, oc):
        self.max = {"core": 1000, "mem": 6000}
        self.oc, self.core, self.mem, self.power, self.locked, self.why, self.gone = oc, 0, 0, False, False, None, False

    def open(self):
        if self.why:
            raise self.oc.Unsupported(self.why)

    def close(self): pass

    def set(self, core, mem, power):
        if self.gone:
            raise self.oc.Broken("lost")
        assert 0 <= core <= 300 and 0 <= mem <= 3000
        self.core, self.mem, self.power = core, mem, power

    def lock(self, on): self.locked = on


class FakeRig:
    """truth: how far each core, the GPU chip and the memory really go."""

    def __init__(self, oc, cpu=(30,) * 8, core=170, mem=1700, freeze=0.0, seed=1, together=0, gain=True):
        self.oc, self.cpu, self.gpu = oc, FakeCpu(oc, cpu), FakeGpu(oc)
        self.core, self.mem, self.freeze, self.rnd = core, mem, freeze, random.Random(seed)
        self.together, self.gain, self.hot, self.boost, self.runs, self.unsafe = together, gain, False, [], 0, 0
        self.stop, self.on_run = oc.threading.Event(), None

    def now(self): return 1000000.0
    def begin(self): return True
    def end(self): pass
    def wait(self, s): pass
    def make_ref(self): pass
    def boosting(self): return bool(self.boost) and self.boost.pop(0)

    def run(self, secs, cores=(), cpu_mode="heavy", threads=2, gpu="", expect=""):
        self.runs += 1
        if self.on_run:
            self.on_run(self)
        if self.hot:
            raise self.oc.Hot("CPU 95 °C, graphics card 60 °C")
        slack = self.together if len(cores) == 8 and gpu else 0
        bad = [c for c in cores if -self.cpu.now[c] > self.cpu.truth[c] - slack]
        gbad = bool(gpu) and (self.gpu.core > self.core - slack or self.gpu.mem > self.mem + 1200)
        if (bad or gbad) and self.rnd.random() < self.freeze:
            raise Freeze
        # past its limit the memory repairs errors: right, but slower
        m = self.gpu.mem if self.gpu.mem <= self.mem else 2 * self.mem - self.gpu.mem
        k = 1 if self.gain else 0
        return self.oc.Result(False, bad, gbad, 100 * (1 + k * self.gpu.core / 3000), 480 * (1 + k * m / 21000),
                              "d1" if gpu else "")


class Quick:
    burst = heavy = smt = gpu = rotate = soak = both = ab = settle = 0


def live(oc, rig, boots=60):
    """Run the tuner; every freeze is a restart: settings gone, disk kept."""
    for n in range(boots):
        try:
            return oc.tune(rig, Quick), n
        except Freeze:
            rig.cpu.now = [0] * 8
            rig.gpu.core = rig.gpu.mem = 0
            rig.gpu.locked = rig.gpu.gone = False
    raise AssertionError("never finished")


def files(oc, *names):
    d = Path(oc.ROOT + oc.DIR)
    d.mkdir(parents=True, exist_ok=True)
    for n in names:
        (d / n).write_text("{}")
    return d


@pytest.mark.parametrize("freeze", [0.0, 0.5, 1.0])
@pytest.mark.parametrize("seed", range(12))
def test_finds_the_limits_and_stays_below_them(oc, freeze, seed):
    rnd = random.Random(seed)
    truth = [rnd.randint(0, 34) for _ in range(8)]
    core, mem = rnd.randint(0, 260), rnd.randint(0, 2900)
    rig = FakeRig(oc, truth, core, mem, freeze, seed)
    files(oc, "active")
    rc, _boots = live(oc, rig)
    assert rc == 0
    p = oc.read_json("profile.json")
    for got, real in zip(p["cpu"], truth):
        assert -got <= real, "an offset past the core's limit was kept"
        assert -got >= min(real, 30) - 10 or -got == 0 or real < 10
    g = p["gpu"] or {"core": 0, "mem": 0}
    assert g["core"] <= core and g["mem"] <= mem
    assert g["core"] >= core - 45 and g["mem"] >= mem - 600 or p["gpu"] is None
    # left at stock, and nothing starts the search again
    assert rig.cpu.now == [0] * 8 and (rig.gpu.core, rig.gpu.mem) == (0, 0) and not rig.gpu.locked
    assert not (Path(oc.ROOT + oc.DIR) / "active").exists()
    assert ("systemctl", "--no-block", "start", "bass-oc.service") in oc.calls


def test_search_steps_and_margin(oc):
    d, tried = oc.Search.new(10, 5, 5, 30), []
    while (v := oc.Search.next(d)) is not None:
        tried.append(v)
        oc.Search.result(d, v, v <= 27)
    assert tried == [10, 20, 30, 25] and oc.Search.final(d) == 20
    assert oc.Search.final(oc.Search.new(10, 5, 5, 30)) == 0


def test_the_driver_limit_is_respected(oc):
    rig = FakeRig(oc, core=260, mem=2900)
    rig.gpu.max = {"core": 100, "mem": 1000}
    top = []
    rig.on_run = lambda r: top.append((r.gpu.core, r.gpu.mem))
    live(oc, rig)
    assert max(t[0] for t in top) == 100 and max(t[1] for t in top) == 1000


def test_together_is_harder_than_alone_and_eases_until_it_holds(oc):
    rig = FakeRig(oc, [22] * 8, 150, 1500, together=9)
    assert live(oc, rig)[0] == 0
    p = oc.read_json("profile.json")
    assert all(-v <= 13 for v in p["cpu"]) and p["gpu"]["core"] <= 141


def test_the_trial_is_on_disk_before_it_is_set(oc):
    seen = []

    def look(rig):
        t = oc.read_json("state.json")["testing"]
        if any(rig.cpu.now) or rig.gpu.core or rig.gpu.mem:
            seen.append(t)
    rig = FakeRig(oc)
    rig.on_run = look
    live(oc, rig)
    assert seen and all(seen)
    assert {t["kind"] for t in seen} == {"cpu", "soak", "core", "mem", "gain"}


def test_memory_that_only_repairs_errors_is_not_kept(oc):
    rig = FakeRig(oc, core=0, mem=800)  # right answers up to +2000
    live(oc, rig)
    assert oc.read_json("profile.json")["gpu"]["mem"] <= 800


def test_a_gpu_overclock_that_gains_nothing_is_dropped(oc):
    rig = FakeRig(oc, gain=False)
    live(oc, rig)
    assert oc.read_json("profile.json")["gpu"] is None


def test_too_hot_stops_and_goes_back_to_stock(oc):
    d = files(oc, "active")
    rig = FakeRig(oc)
    rig.on_run = lambda r: setattr(r, "hot", r.runs > 9)
    assert live(oc, rig)[0] == 1
    assert rig.cpu.now == [0] * 8 and not (d / "active").exists() and not (d / "profile.json").exists()
    assert "too hot" in oc.read_json("state.json")["text"]


def test_boost_pauses_it_and_the_trial_is_done_again(oc):
    rig = FakeRig(oc)
    said = []
    rig.wait = lambda s: said.append(oc.read_json("state.json")["text"])
    rig.boost = [False, True, True, False]
    hit = []

    def pause(r):
        if any(r.cpu.now) and not hit:
            hit.append(list(r.cpu.now))
            raise oc.Paused
        if hit and len(hit) == 1:
            hit.append(list(r.cpu.now))
    rig.on_run = pause
    assert live(oc, rig)[0] == 0
    assert hit[0] == hit[1] and "Paused while Bass Boost is on" in said


def test_stopping_keeps_the_progress_and_start_goes_on(oc):
    d = files(oc, "active")
    rig = FakeRig(oc)

    def stop(r):
        if r.runs == 20:
            raise oc.Stop
    rig.on_run = stop
    assert oc.tune(rig, Quick) == 0
    s = oc.read_json("state.json")
    assert s["text"] == "Stopped" and s["testing"] is None and (d / "active").exists()
    done = [x["good"] for x in s["cpu"]]
    assert any(done) and rig.cpu.now == [0] * 8
    live(oc, rig)
    assert all(a["good"] >= b for a, b in zip(oc.read_json("state.json")["cpu"], done))


def test_a_lost_gpu_restarts_the_pc_and_the_setting_counts_as_failed(oc):
    rig = FakeRig(oc, core=100)
    rig.cpu.why = "no"

    def lose(r):
        if r.gpu.core > 100:
            r.gpu.gone = True
    rig.on_run = lose
    for _ in range(9):
        oc.calls.clear()
        oc.tune(rig, Quick)
        if ("systemctl", "reboot") not in oc.calls:
            break
        rig.gpu.gone, rig.gpu.core, rig.gpu.mem = False, 0, 0
    p = oc.read_json("profile.json")
    assert p["cpu"] is None and 0 < p["gpu"]["core"] <= 100


def test_bios_curve_optimizer_is_left_alone(oc):
    rig = FakeRig(oc)
    rig.cpu.now = [-10] * 8
    rig.gpu.why = "no card"
    assert oc.tune(rig, Quick) == 1
    assert rig.cpu.now == [-10] * 8 and "BIOS" in oc.read_json("state.json")["text"]


def test_a_core_that_errs_at_stock_stops_everything(oc):
    rig = FakeRig(oc)
    real = rig.run
    rig.run = lambda *a, **k: oc.Result(cores=[7]) if a[1:] and a[1] == (0,) else real(*a, **k)
    assert oc.tune(rig, Quick) == 1
    assert "core 8 makes mistakes at stock" in oc.read_json("state.json")["text"]
    assert oc.read_json("profile.json") is None


# -- everyday use ------------------------------------------------------------------------

def kept(oc, **more):
    p = {"cpu": [-20] * 8, "gpu": {"core": 120, "mem": 1200}, "gpu_name": FakeGpu.name, "gain": {}, "made": 1,
         "on": True, "unclean": [], "note": "", **more}
    oc.write_json("profile.json", p)
    return p


def test_boot_puts_it_on_and_shutdown_marks_it_clean(oc):
    kept(oc)
    rig = FakeRig(oc)
    assert oc.boot(rig) == 0
    assert rig.cpu.now == [-20] * 8 and (rig.gpu.core, rig.gpu.mem, rig.gpu.power) == (120, 1200, True)
    assert oc.read_json("session")
    oc.down(rig)
    assert oc.read_json("session") is None
    oc.boot(FakeRig(oc))
    assert oc.read_json("profile.json")["cpu"] == [-20] * 8


def test_freezes_ease_it_then_turn_it_off(oc):
    kept(oc)
    for want in (-20, -20, -17):
        rig = FakeRig(oc)
        oc.boot(rig)  # never a clean shutdown
        assert rig.cpu.now == [want] * 8
    rig = FakeRig(oc)
    oc.boot(rig)
    assert rig.cpu.now == [0] * 8 and not oc.read_json("profile.json")["on"]
    assert oc.read_json("session") is None


def test_kernel_evidence_eases_only_the_part_and_core_it_names(oc):
    kept(oc)
    rig = FakeRig(oc)
    oc.boot(rig)
    oc.klog = ["mce: [Hardware Error]: CPU 11: Machine Check: 0 Bank 0: bea0000000000108"]
    oc.down(rig)
    p = oc.read_json("profile.json")
    assert p["cpu"] == [-20, -20, -20, -17, -20, -20, -20, -20] and p["gpu"]["core"] == 120
    oc.boot(rig)
    oc.klog = ["NVRM: Xid (PCI:0000:09:00): 109, pid=1, name=game.exe, Ch 00000020"]
    oc.down(rig)
    assert oc.read_json("profile.json")["gpu"]["core"] == 120  # one game bug is not the card
    oc.boot(rig)
    oc.klog = ["NVRM: Xid (PCI:0000:09:00): 79, GPU has fallen off the bus."]
    oc.down(rig)
    p = oc.read_json("profile.json")
    assert p["gpu"] == {"core": 105, "mem": 1000} and p["cpu"][0] == -20


def test_the_boot_menu_way_out(oc):
    kept(oc)
    Path(oc.ROOT, "proc").mkdir()
    Path(oc.ROOT, "proc/cmdline").write_text("quiet bass.oc=off splash\n")
    rig = FakeRig(oc)
    oc.boot(rig)
    assert rig.cpu.now == [0] * 8 and oc.read_json("session") is None


def test_sleep_puts_it_on_again_but_only_if_it_was_on(oc):
    kept(oc)
    rig = FakeRig(oc)
    oc.resume(rig)
    assert rig.cpu.now == [0] * 8
    oc.boot(rig)
    rig.cpu.now = [0] * 8
    oc.resume(rig)
    assert rig.cpu.now == [-20] * 8


def test_another_graphics_card_gets_nothing(oc):
    kept(oc, gpu_name="NVIDIA GeForce RTX 4090")
    rig = FakeRig(oc)
    assert oc.boot(rig) == 1
    assert (rig.gpu.core, rig.cpu.now) == (0, [0] * 8)
    assert "different" in oc.read_json("profile.json")["note"]


# -- the real parts ------------------------------------------------------------------------

def fake_smu(oc, tmp_path, cores=8, codename="12"):
    for n in range(cores * 2):
        d = tmp_path / f"sys/devices/system/cpu/cpu{n}/topology"
        d.mkdir(parents=True)
        (d / "core_id").write_text(str(n % cores))
    d = tmp_path / "sys/kernel/ryzen_smu_drv"
    d.mkdir(parents=True)
    (d / "codename").write_text(codename)
    return d


def test_smu_words_match_the_two_reference_tools(oc, tmp_path, monkeypatch):
    fake_smu(oc, tmp_path)
    cpu = oc.Cpu()
    assert cpu.cores == {c: [c, c + 8] for c in range(8)}
    cpu.open()
    sent, held = [], {}

    def smu(op, arg):
        sent.append((op, arg))
        slot = arg >> 20
        if op == 0x35:
            held[slot] = struct.unpack("<h", struct.pack("<H", arg & 0xFFFF))[0]
            return 0
        return held[slot] & 0xFFFFFFFF
    monkeypatch.setattr(cpu, "_smu", smu)
    cpu.set([0, -1, -30, 0, 0, 0, 0, -5])
    # ruv.py: ((core & 8) << 5 | core & 7) << 20 | value & 0xFFFF
    assert sent[1] == (0x35, 1 << 20 | 0xFFFF) and sent[7] == (0x35, 7 << 20 | 0xFFFB)
    assert sent[8:] == [(0x48, c << 20) for c in range(8)]
    for bad in ([-31] + [0] * 7, [1] + [0] * 7, [0] * 6):
        with pytest.raises(oc.Broken):
            cpu.set(bad)


def test_smu_mailbox_bytes_and_a_refusal(oc, tmp_path):
    d = fake_smu(oc, tmp_path)
    cpu = oc.Cpu()
    with pytest.raises(oc.Broken, match="0x35"):  # a plain file answers with the command itself
        cpu._smu(0x35, 0x10FFEC)
    assert (d / "smu_args").read_bytes() == struct.pack("<6I", 0x10FFEC, 0, 0, 0, 0, 0)
    assert (d / "mp1_smu_cmd").read_bytes() == b"\x35\0\0\0"


@pytest.mark.parametrize("cores,code", [(6, "12"), (8, "04"), (12, "12")])
def test_other_cpus_are_refused(oc, tmp_path, cores, code):
    fake_smu(oc, tmp_path, cores, code)
    with pytest.raises(oc.Unsupported):
        oc.Cpu().open()


def test_nvml_struct_is_version_1():
    import ctypes
    m = load()
    assert ctypes.sizeof(m._Offset) | 1 << 24 == 0x1000018


def rig_with(oc, tmp_path, monkeypatch, cpuload, gpuload="#!/bin/sh\nexit 3\n"):
    fake_smu(oc, tmp_path)
    lib = tmp_path / "lib"
    lib.mkdir()
    for n, body in (("bass-oc-cpuload", cpuload), ("bass-oc-gpuload", gpuload)):
        (lib / n).write_text(body)
        (lib / n).chmod(0o755)
    monkeypatch.setattr(oc, "LIB", str(lib))
    return oc.Rig()


def test_real_workers_one_failing_core_does_not_blame_the_others(oc, tmp_path, monkeypatch):
    rig = rig_with(oc, tmp_path, monkeypatch, '#!/bin/sh\n[ "$4" = 3 ] && exit 1\nexec sleep 30\n')
    r = rig.run(30, range(8), threads=1)
    assert r.cores == [3] and not r.gpu_bad


def test_real_workers_a_tool_that_does_not_run_is_never_a_pass(oc, tmp_path, monkeypatch):
    rig = rig_with(oc, tmp_path, monkeypatch, "#!/bin/sh\nexit 2\n")
    with pytest.raises(oc.Broken):
        rig.run(1, (0,))
    with pytest.raises(oc.Broken):
        rig.run(1, gpu="all")
    oc.klog = ["NVRM: Xid (PCI:0000:09:00): 79, GPU has fallen off the bus."]
    assert rig.run(1, gpu="all").gpu_bad


def test_real_workers_stop_is_not_a_failure(oc, tmp_path, monkeypatch):
    rig = rig_with(oc, tmp_path, monkeypatch, "#!/bin/sh\nexit 1\n")
    rig.stop.set()
    with pytest.raises(oc.Stop):
        rig.run(1, (0,))


def test_cpuload_passes_and_catches_a_wrong_answer(tmp_path):
    pytest.importorskip("numpy")
    tool, ref = str(LIBEXEC / "bass-oc-cpuload"), tmp_path / "ref"
    subprocess.run([tool, "--make-ref", str(ref)], check=True)
    for mode in ("heavy", "burst"):
        r = subprocess.run([tool, "--ref", str(ref), "--seconds", "1", "--mode", mode], capture_output=True, text=True)
        assert r.returncode == 0 and json.loads(r.stdout)["rounds"] > 0
    d = json.loads(ref.read_text())
    d["matrix"] = "0" * 64
    ref.write_text(json.dumps(d))
    r = subprocess.run([tool, "--ref", str(ref), "--seconds", "5"], capture_output=True, text=True)
    assert r.returncode == 1 and json.loads(r.stdout)["first"] == "matrix"
    assert subprocess.run([tool, "--ref", str(tmp_path / "none")], capture_output=True).returncode == 2


def test_gpuload_on_the_software_gpu():
    def go(*a):
        r = subprocess.run([str(LIBEXEC / "bass-oc-gpuload"), "--any-gpu", "--size", "64x36", "--mem-mib", "1",
                            "--seconds", "3", *a], capture_output=True, text=True)
        if r.returncode == 3:
            pytest.skip(r.stderr)
        return r.returncode, json.loads(r.stdout)
    rc, a = go()
    assert rc == 0 and a["fps"] > 0 and a["mem_gbs"] > 0
    assert go("--expect", a["hash"])[0] == 0
    assert go("--expect", "0" * 16)[0] == 1
