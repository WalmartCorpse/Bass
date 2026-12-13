import json
import subprocess

import pytest

from bass_welcome.steps import WelcomeFlow


def test_flow_order_matches_spec(tmp_path):
    f = WelcomeFlow(tmp_path / "done")
    assert f.steps == ["intro", "display", "steam", "discord", "goxlr", "backup", "ma3", "done"]
    seen = [f.current]
    while f.current != "done":
        seen.append(f.next())
    assert seen == f.steps
    assert f.next() == "done"


def test_only_backup_and_ma3_can_be_skipped(tmp_path):
    f = WelcomeFlow(tmp_path / "done")
    skippable = []
    for _ in f.steps:
        try:
            f.skip()
            skippable.append(f.steps[f.index - 1])
        except ValueError:
            f.next()
    assert skippable == ["backup", "ma3"]


def test_finish_writes_marker_and_autostart_stops(tmp_path, monkeypatch):
    marker = tmp_path / "cfg" / "bass" / "welcome-done"
    f = WelcomeFlow(marker)
    assert not f.is_done
    f.finish()
    assert marker.exists() and WelcomeFlow(marker).is_done
    from bass_welcome import app
    monkeypatch.setenv("XDG_CONFIG_HOME", str(tmp_path / "cfg"))
    assert app.main(["--autostart"]) == 0  # returns before importing Qt


def test_default_marker_is_xdg_aware(tmp_path, monkeypatch):
    monkeypatch.setenv("XDG_CONFIG_HOME", str(tmp_path))
    assert WelcomeFlow().state_path == tmp_path / "bass" / "welcome-done"


def test_detect_outputs_parses_kscreen_and_never_raises():
    from bass_welcome.app import detect_outputs
    data = {"outputs": [{"name": "DP-1", "enabled": True, "currentModeId": "1",
                         "modes": [{"id": "1", "size": {"width": 2560, "height": 1080}, "refreshRate": 143.9}], "vrrPolicy": 2}]}
    ok = lambda *a, **k: subprocess.CompletedProcess(a, 0, json.dumps(data), "")
    assert detect_outputs(ok) == ["DP-1: 2560x1080 @ 144 Hz, adaptive sync: automatic"]

    def boom(*a, **k):
        raise FileNotFoundError
    assert detect_outputs(boom) == []
