"""bass-voice-vacuum hold: pause while Bass listens, then go on."""
import asyncio
import importlib.machinery
import importlib.util
import io
import os
import signal
import sys
import types
from pathlib import Path

import pytest

PATH = Path(__file__).resolve().parents[2] / "packages/bass-cli/libexec/bass-voice-vacuum"


@pytest.fixture
def vv(monkeypatch):
    loader = importlib.machinery.SourceFileLoader("bass_voice_vacuum", str(PATH))
    m = importlib.util.module_from_spec(importlib.util.spec_from_loader("bass_voice_vacuum", loader))
    loader.exec_module(m)
    if importlib.util.find_spec("kasa") is None:
        monkeypatch.setitem(sys.modules, "kasa", types.SimpleNamespace(Module=types.SimpleNamespace(Clean="Clean")))
    return m


class Vacuum:
    def __init__(self, status, module):
        self.name, self.calls, self.modules, self.fail = status, [], {module: self}, 0

    @property
    def status(self):
        return types.SimpleNamespace(name=self.name)

    async def pause(self):
        self.calls.append("pause")
        self.name = "Paused"

    async def resume(self):
        if self.fail:
            self.fail -= 1
            raise OSError("wifi")
        self.calls.append("resume")
        self.name = "Cleaning"

    async def update(self):
        pass

    async def disconnect(self):
        self.calls.append("bye")


def hold(vv, status, during=None, fail=0, pid=None):
    import kasa
    v, out = Vacuum(status, kasa.Module.Clean), io.StringIO()
    v.fail = fail

    async def connect():
        return v

    async def go():
        async def end():
            await asyncio.sleep(0.3)
            if during:
                during(v)
            os.kill(os.getpid(), signal.SIGTERM)
        t = asyncio.create_task(end()) if pid is None else None
        rc = await vv.hold(pid or os.getpid(), out, connect)
        if t and not t.done():
            t.cancel()
        return rc

    return asyncio.run(go()), out.getvalue().strip(), v.calls


def test_a_cleaning_vacuum_waits_and_goes_on(vv):
    assert hold(vv, "Cleaning") == (0, "paused", ["pause", "resume", "bye"])


@pytest.mark.parametrize("status", ["Charging", "Charged", "Paused", "GoingHome", "Idle", "Error"])
def test_any_other_vacuum_is_never_touched(vv, status):
    assert hold(vv, status) == (0, "idle", ["bye"])


def test_sent_home_meanwhile_is_not_started_again(vv):
    assert hold(vv, "Cleaning", lambda v: setattr(v, "name", "GoingHome"))[2] == ["pause", "bye"]


def test_a_lost_moment_of_wifi_does_not_leave_it_standing(vv, monkeypatch):
    real = asyncio.sleep
    monkeypatch.setattr(vv.asyncio, "sleep", lambda s: real(min(s, 0.3)))
    assert hold(vv, "Cleaning", fail=2)[2] == ["pause", "resume", "bye"]


def test_a_tap_that_is_already_over_pauses_nothing(vv):
    assert hold(vv, "Cleaning", pid=2 ** 22 + 1)[2] == ["bye"]


def test_unreachable_says_so_at_once(vv):
    async def connect():
        raise OSError("no route")
    out = io.StringIO()
    assert asyncio.run(vv.hold(os.getpid(), out, connect)) == 1 and out.getvalue() == "unreachable\n"
