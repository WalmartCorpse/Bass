import json

import pytest

from bass_cc.client import BassClient, BassError


def fake(table):
    """table: {argv-tuple: (rc, out)}; records calls."""
    calls = []

    def run(argv):
        calls.append(argv)
        return table.get(tuple(argv), (0, ""))
    run.calls = calls
    return run


def J(o):
    return json.dumps(o)


def test_client_parses_each_status_json_into_its_dataclass():
    run = fake({
        ("bass", "boost", "status", "--json"): (0, J({"boost": True})),
        ("bass", "show", "status", "--json"): (0, J({"show": False})),
        ("bass", "snapshot", "list", "--json"): (0, J({"snapshots": [{"id": 5, "date": "d", "description": "x"}]})),
        ("bass", "backup", "status", "--json"): (0, J({"configured": True, "available": False, "last_success": "2026-01-01", "days_since": 20, "warn": True})),
        ("bass", "security", "status", "--json"): (0, J({"firewall": True, "secureboot": False, "setup_mode": True, "encryption": True, "apparmor": True})),
        ("bass", "net", "status", "--json"): (0, J({"iface": "enp5s0", "speed_mbps": 2500, "speed_ok": True, "eee": False, "dns": ["1.1.1.1"], "dot": True})),
        ("bass", "audio", "status", "--json"): (0, J({"goxlr": "connected", "rate": 48000, "buffers": "low"})),
        ("bass", "report", "status", "--json"): (0, J({"previous_boot_failed": True, "report": "/r", "code": "BASS-1"})),
    })
    c = BassClient(run)
    assert c.boost() is True and c.show() is False
    assert c.snapshots()[0].id == 5
    b = c.backup_status()
    assert b.configured and not b.available and b.days_since == 20
    s = c.security()
    assert s.firewall and s.setup_mode and not s.secureboot
    n = c.net()
    assert n.available and n.iface == "enp5s0" and n.dns == ["1.1.1.1"] and n.dot
    a = c.audio()
    assert a.goxlr_connected and a.buffers == "low"
    r = c.boot_report()
    assert r.previous_boot_failed and r.code == "BASS-1"


def test_exit_3_becomes_unavailable_not_an_exception():
    c = BassClient(lambda argv: (3, ""))
    assert c.boost() is False
    assert c.snapshots() == []
    assert c.audio().available is False
    assert c.security().available is False
    assert c.boot_report().available is False
    assert c.net().available is False
    assert c.backup_status().configured is False


def test_net_unavailable_json_shape():
    out = J({"available": False, "reason": "no wired network link"})
    n = BassClient(lambda argv: (3, out)).net()
    assert n.available is False and n.reason == "no wired network link"
    n = BassClient(lambda argv: (0, out)).net()
    assert n.available is False


def test_real_failure_raises_bass_error():
    with pytest.raises(BassError):
        BassClient(lambda argv: (1, "")).snapshots()
    with pytest.raises(BassError):
        BassClient(lambda argv: (0, "not json")).security()


def test_set_boost_and_show_call_bass():
    run = fake({})
    c = BassClient(run)
    c.set_boost(True)
    c.set_boost(False)
    c.set_show(True)
    c.set_buffers("low")
    assert run.calls == [["bass", "boost", "on"], ["bass", "boost", "off"],
                         ["bass", "show", "on"], ["bass", "audio", "buffers", "low"]]
    with pytest.raises(ValueError):
        c.set_buffers("loud; rm")


def test_restore_returns_instructions_only():
    run = fake({("bass", "snapshot", "restore", "7"): (0, "To go back...\n")})
    assert BassClient(run).restore(7).startswith("To go back")
    assert run.calls == [["bass", "snapshot", "restore", "7"]]


def test_backup_set_goes_to_konsole_not_captured():
    argv = BassClient.terminal_argv("bass", "backup", "set", "/mnt/x")
    assert argv == ["konsole", "--hold", "-e", "bass", "backup", "set", "/mnt/x"]


def test_runner_is_argv_never_shell():
    run = fake({})
    BassClient(run).set_boost(True)
    assert all(isinstance(a, list) for a in run.calls)


def test_update_command_uses_repos_only():
    pytest.importorskip("PySide6")
    from bass_cc.pages.updates import UPDATE_CMD
    assert UPDATE_CMD[:2] == ("paru", "-Syu") and "--repo" in UPDATE_CMD


def test_extras_parse_and_commands():
    run = fake({
        ("bass", "sound", "status", "--json"): (0, J({"theme": "Bass", "boot_sound": False, "custom": ["bell"]})),
        ("bass", "discord", "status", "--json"): (0, J({"rpc": True})),
        ("bass", "fan", "status", "--json"): (0, J({"control": True, "daemon": True, "driver": False, "boost_link": True})),
        ("bass", "startup", "list", "--json"): (0, J({"apps": [{"name": "steam", "label": "Steam", "on": False},
                                                              {"name": "goxlr", "label": "GoXLR Utility", "on": True}]})),
        ("bass", "clean", "check", "--json"): (0, J({"items": [{"id": "pkgcache", "bytes": 10, "detail": "x"}],
                                                    "total_bytes": 10})),
    })
    c = BassClient(run)
    s = c.sound()
    assert s.boot_sound is False and s.custom == ["bell"]
    assert c.discord_rpc() is True
    f = c.fan()
    assert f.control and not f.driver and f.boost_link
    apps = c.startup()
    assert [(a.name, a.on) for a in apps] == [("steam", False), ("goxlr", True)]
    rep = c.clean_check()
    assert rep.total_bytes == 10 and rep.items[0].id == "pkgcache"
    c.set_boot_sound(False)
    c.set_discord_rpc(True)
    c.set_fan(True)
    c.set_startup("steam", True)
    c.wallpaper_reset()
    assert ["bass", "sound", "boot", "off"] in run.calls
    assert ["bass", "discord", "on"] in run.calls
    assert ["bass", "fan", "on"] in run.calls
    assert ["bass", "startup", "on", "steam"] in run.calls
    assert ["bass", "wallpaper", "reset"] in run.calls


def test_extras_refuse_unknown_startup_app_and_report_vesktop_running():
    run = fake({("bass", "discord", "on"): (1, "")})
    c = BassClient(run)
    with pytest.raises(ValueError):
        c.set_startup("../evil", True)
    with pytest.raises(BassError):
        c.set_discord_rpc(True)


def test_cleanup_runs_interactively_in_a_terminal():
    argv = BassClient.clean_run_argv()
    assert argv[:3] == ["konsole", "--hold", "-e"] and argv[3:] == ["bass", "clean", "run"]
    assert "--yes" not in argv


def test_exit_3_extras_become_unavailable():
    run = fake({("bass", "fan", "status", "--json"): (3, ""), ("bass", "sound", "status", "--json"): (3, "")})
    c = BassClient(run)
    assert c.fan().available is False and c.sound().available is False


def test_setup_actions_report_not_available_as_failure():
    run = fake({("bass", "wallpaper", "setup"): (3, ""), ("bass", "obs", "setup"): (3, "")})
    c = BassClient(run)
    with pytest.raises(BassError):
        c.wallpaper_setup()
    with pytest.raises(BassError):
        c.obs_setup()


def test_fan_link_runs_and_reports_missing_performance_mode():
    run = fake({("bass", "fan", "link"): (3, "")})
    c = BassClient(run)
    with pytest.raises(BassError):
        c.fan_link()
    ok = fake({})
    BassClient(ok).fan_link()
    assert ["bass", "fan", "link"] in ok.calls


def test_games_and_profiles():
    run = fake({
        ("bass", "game", "list", "--json"): (0, J({"games": [{"appid": "1422450", "name": "Deadlock", "profile": True}]})),
        ("bass", "game", "show", "1422450", "--json"): (0, J({"appid": "1422450", "name": "Deadlock", "args": "", "ultrawide": "off",
                                                            "mangohud": "0", "boost": "1", "framegen": "0", "framegen_mult": "2",
                                                            "dlss": "0", "fps_cap": "auto", "proton": ""})),
    })
    c = BassClient(run)
    assert c.games()[0].name == "Deadlock"
    p = c.game("1422450")
    assert p.boost and not p.framegen and not p.dlss and p.framegen_mult == 2 and p.fps_cap == "auto"
    c.set_game("1422450", fps_cap="141")
    assert ["bass", "game", "set", "1422450", "fps_cap=141"] in run.calls
    c.set_game("1422450", boost=False, args="-dx11", ultrawide="center")
    assert ["bass", "game", "set", "1422450", "boost=0", "args=-dx11", "ultrawide=center"] in run.calls
    c.game_add("1422450")
    assert ["bass", "game", "add", "1422450"] in run.calls
    with pytest.raises(ValueError):
        c.set_game("1422450", evil=1)
    with pytest.raises(ValueError):
        c.game("../x")


def test_hear_show_power_replay_and_hw():
    run = fake({("bass", "audio", "hear", "status", "--json"): (0, J({"hear": True, "surround": True, "eq": False})),
                ("bass", "hw", "check"): (0, "RAM: ok\n"),
                ("bass", "obs", "replay", "save"): (3, "")})
    c = BassClient(run)
    h = c.hear()
    assert h.hear and h.surround and not h.eq
    c.set_hear(True)
    assert ["bass", "audio", "hear", "on"] in run.calls
    c.set_show_power("balanced")
    assert ["bass", "show", "power", "balanced"] in run.calls
    assert c.hw_report() == "RAM: ok\n"
    with pytest.raises(BassError):
        c.obs_replay("save")
    with pytest.raises(ValueError):
        c.set_show_power("turbo")


def test_display_report_and_best():
    run = fake({("bass", "display", "status"): (0, "DP-1 (game screen): 2560x1080 @ 200 Hz\n"),
                ("bass", "display", "best"): (0, "Changed\n")})
    c = BassClient(run)
    assert "200 Hz" in c.display_report()
    c.display_best()
    assert ["bass", "display", "best"] in run.calls
    c = BassClient(fake({("bass", "display", "status"): (3, ""), ("bass", "display", "best"): (3, "")}))
    assert "desktop" in c.display_report()
    with pytest.raises(BassError):
        c.display_best()
