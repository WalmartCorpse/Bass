"""bass-voice-open: Deadlock through Grimoire, the shader step, CurseForge."""
import importlib.machinery
import importlib.util
import json
import sys
from pathlib import Path

import pytest

PATH = Path(__file__).resolve().parents[2] / "packages/bass-cli/libexec/bass-voice-open"


@pytest.fixture
def vo(tmp_path, monkeypatch):
    loader = importlib.machinery.SourceFileLoader("bass_voice_open", str(PATH))
    m = importlib.util.module_from_spec(importlib.util.spec_from_loader("bass_voice_open", loader))
    loader.exec_module(m)
    monkeypatch.setattr(m, "GRIMOIRE", sys.executable)
    monkeypatch.setattr(m, "PROC", tmp_path / "proc")
    (tmp_path / "proc").mkdir()
    monkeypatch.setenv("XDG_CONFIG_HOME", str(tmp_path / "cfg"))
    monkeypatch.setattr(m.Accessibility, "_get", lambda self: False)
    monkeypatch.setattr(m.Accessibility, "_set", lambda self, on: m.log.append(f"a11y {on}"))
    m.log = []
    monkeypatch.setattr(m, "spawn", lambda cmd, env=None: m.log.append(cmd[0].split("/")[-1]) or True)
    monkeypatch.setattr(m, "open_steam", lambda a: m.log.append(f"steam {a}") or 0)
    monkeypatch.setattr(m, "skip_shaders", lambda a, s: m.log.append("skip") or 1)
    m.proc = lambda pid, *args: ((tmp_path / "proc" / str(pid)).mkdir(),
                                 (tmp_path / "proc" / str(pid) / "cmdline").write_bytes("\0".join(args).encode() + b"\0"))
    return m


def exe():
    return Path(sys.executable).name


@pytest.mark.parametrize("option, vanilla, after", [("", False, ["skip"]), ("shaders", False, []), ("vanilla", True, ["skip"])])
def test_deadlock_opens_grimoire_and_presses_its_button(vo, monkeypatch, option, vanilla, after):
    monkeypatch.setattr(vo, "press_launch", lambda v, w: vo.log.append(("press", v)) or "pressed")
    assert vo.open_deadlock(option) == 0
    assert vo.log == ["a11y True", exe(), ("press", vanilla), "a11y False", *after]


def test_no_buttons_to_see_starts_the_game_itself_unless_mods_are_held_back(vo, monkeypatch, tmp_path, capsys):
    monkeypatch.setattr(vo, "press_launch", lambda v, w: "blind")
    assert vo.open_deadlock("") == 0 and "steam 1422450" in vo.log
    (tmp_path / "cfg/grimoire").mkdir(parents=True)
    (tmp_path / "cfg/grimoire/vanilla-stash.json").write_text("{}")
    vo.log.clear()
    assert vo.open_deadlock("") == 1 and "steam 1422450" not in vo.log
    assert "Grimoire" in capsys.readouterr().out


def test_already_running_is_left_alone(vo):
    vo.proc(10, "Z:\\games\\Deadlock\\game\\bin\\win64\\deadlock.exe", "-novid")
    assert vo.open_deadlock("") == 0 and vo.log == []


def test_a_launcher_that_only_names_the_game_is_not_the_game(vo):
    vo.proc(10, "python3", "proton", "waitforexitandrun", "/x/deadlock.exe")
    assert not vo.deadlock_running()


def test_only_this_games_shader_step_is_ended(vo):
    vo.proc(20, "/s/ubuntu12_64/fossilize_replay", "/l/steamapps/shadercache/1422450/fozpipelinesv6/a.foz")
    vo.proc(21, "/s/ubuntu12_64/fossilize_replay", "/l/steamapps/shadercache/570/fozpipelinesv6/a.foz")
    vo.proc(22, "less", "/l/steamapps/shadercache/1422450/notes")
    assert vo.shader_pids("1422450") == [20]


def test_the_shader_skip_gives_up_instead_of_fighting_steam(monkeypatch):
    loader = importlib.machinery.SourceFileLoader("bvo2", str(PATH))
    m = importlib.util.module_from_spec(importlib.util.spec_from_loader("bvo2", loader))
    loader.exec_module(m)
    killed = []
    monkeypatch.setattr(m, "shader_pids", lambda a: [99999])
    monkeypatch.setattr(m.os, "kill", lambda p, s: killed.append(p))
    monkeypatch.setattr(m.time, "sleep", lambda s: None)
    m.skip_shaders("1", lambda: False)
    assert len(killed) == m.SHADER_TRIES
    assert m.skip_shaders("1", lambda: True) == 0


def test_curseforge_pack_is_marked_last_used_and_nothing_else_changes(vo, tmp_path):
    pack = tmp_path / "Instances/gw"
    pack.mkdir(parents=True)
    f = tmp_path / "launcher_profiles.json"
    data = {"profiles": {"a": {"name": "Other", "gameDir": "/x", "lastUsed": "2020"},
                         "b": {"name": "GW", "gameDir": str(pack) + "/", "lastUsed": "2019", "javaArgs": "-Xmx8G"}},
            "settings": {"k": 1}}
    f.write_text(json.dumps(data))
    assert vo.select_profile(f, str(pack), "2026-12-28T00:00:00.000Z")
    data["profiles"]["b"]["lastUsed"] = "2026-12-28T00:00:00.000Z"
    assert json.loads(f.read_text()) == data
    before = f.read_bytes()
    assert not vo.select_profile(f, str(tmp_path / "Instances/none"), "x") and f.read_bytes() == before
