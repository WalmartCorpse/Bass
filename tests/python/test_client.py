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


# -- 1.3 ------------------------------------------------------------------------
def test_games_list_says_which_games_start_through_bass():
    run = fake({("bass", "game", "list", "--json"): (0, J({"games": [
        {"appid": "570", "name": "Dota 2", "profile": False, "through_bass": True},
        {"appid": "730", "name": "Counter-Strike 2", "profile": False, "through_bass": False},
        {"appid": "440", "name": "Team Fortress 2"}]}))})
    g = BassClient(run).games()
    assert [(x.appid, x.through_bass) for x in g] == [("570", True), ("730", False), ("440", False)]


def test_game_sound_keys_are_read_and_written():
    run = fake({("bass", "game", "show", "730", "--json"): (0, J({
        "appid": "730", "name": "Counter-Strike 2", "boost": "1", "surround": "0", "sound": "full",
        "competitive": True}))})
    c = BassClient(run)
    p = c.game("730")
    assert p.boost and p.surround is False and p.sound == "full" and p.competitive is True
    c.set_game("730", surround=True, sound="competitive")
    assert ["bass", "game", "set", "730", "surround=1", "sound=competitive"] in run.calls


def test_game_add_all_runs_as_a_process_and_returns_the_summary():
    assert BassClient.game_add_all_argv() == ["bass", "game", "add", "--all"]
    out = "  Dota 2 (570)\n2 games now start through Bass (launch option: bass-game %command%).\n"
    assert BassClient.parse_game_add_all(0, out) == "2 games now start through Bass (launch option: bass-game %command%)."
    assert BassClient.parse_game_add_all(0, "") == "Done."


def test_game_start_window_on_off():
    run = fake({("bass", "game", "prompt"): (0, "off\n")})
    c = BassClient(run)
    assert c.game_prompt() is False
    assert BassClient(fake({("bass", "game", "prompt"): (0, "on\n")})).game_prompt() is True
    c.set_game_prompt(True)
    c.set_game_prompt(False)
    assert ["bass", "game", "prompt", "on"] in run.calls and ["bass", "game", "prompt", "off"] in run.calls
    with pytest.raises(BassError):
        BassClient(fake({("bass", "game", "prompt"): (1, "")})).game_prompt()


def test_voice_status_and_on_off():
    run = fake({("bass", "voice", "status", "--json"): (0, J({"enabled": True, "key": "Meta+Z", "model": True,
                                                            "vosk": False, "listening": False}))})
    c = BassClient(run)
    v = c.voice()
    assert v.available and v.enabled and v.key == "Meta+Z" and v.model and not v.vosk
    assert v.ready is False
    c.set_voice(False)
    c.set_voice(True)
    assert ["bass", "voice", "off"] in run.calls and ["bass", "voice", "on"] in run.calls
    v = BassClient(fake({("bass", "voice", "status", "--json"): (3, "")})).voice()
    assert v.available is False and v.enabled is False


def test_sound_check_runs_as_a_process_and_parses_every_exit():
    assert BassClient.sound_check_argv() == ["bass", "sound", "check", "--json"]
    out = J({"player": "pw-play", "events": [
        {"event": "bell", "file": "/usr/share/sounds/Bass/stereo/bell.oga", "custom": False, "played": True},
        {"event": "bass-voice-ok", "file": None, "custom": False, "played": False},
        {"event": "dialog-error", "file": "/home/x/.local/share/bass/sounds/stereo/dialog-error.oga",
         "custom": True, "played": True}]})
    r = BassClient.parse_sound_check(1, out)
    assert r.player == "pw-play" and r.played == 2 and r.missing == ["bass-voice-ok"]
    assert r.failed == [] and r.custom == ["dialog-error"]
    r = BassClient.parse_sound_check(3, J({"player": None, "events": []}))
    assert r.player is None and r.played == 0
    with pytest.raises(BassError):
        BassClient.parse_sound_check(2, "")
    with pytest.raises(BassError):
        BassClient.parse_sound_check(0, "not json")


def test_boost_key_comes_from_bass():
    run = fake({("bass", "boost", "status", "--json"): (0, J({"boost": False, "key": "Meta+Ctrl+B"}))})
    assert BassClient(run).boost_key() == "Meta+Ctrl+B"
    assert BassClient(fake({("bass", "boost", "status", "--json"): (0, J({"boost": False}))})).boost_key() == "none"


def test_hear_live_migrate_and_update_now():
    run = fake({("bass", "audio", "hear", "status", "--json"): (0, J({"hear": True, "surround": True, "eq": True,
                                                                     "live": False}))})
    c = BassClient(run)
    h = c.hear()
    assert h.seven_one and h.live is False and h.waiting
    c.hear_migrate()
    c.hear_update_now()
    assert ["bass", "audio", "hear", "migrate"] in run.calls
    assert ["bass", "audio", "hear", "migrate", "now"] in run.calls
    h = BassClient(fake({("bass", "audio", "hear", "status", "--json"): (0, J({"hear": True, "surround": True,
                                                                              "live": None}))})).hear()
    assert h.live is None and not h.waiting   # unknown is not "waiting"


def test_game_add_all_errors_say_what_happened():
    from bass_cc.client import SteamNotSetUp, SteamOpen
    with pytest.raises(SteamOpen):
        BassClient.parse_game_add_all(4, "")           # Steam is running
    with pytest.raises(SteamNotSetUp):
        BassClient.parse_game_add_all(3, "")
    for rc in (1, 2, 127):                              # a file could not be changed, a crash, no bass
        with pytest.raises(BassError) as e:
            BassClient.parse_game_add_all(rc, "")
        assert not isinstance(e.value, (SteamOpen, SteamNotSetUp))


def test_game_profile_reads_1_4_keys():
    run = fake({("bass", "game", "show", "730", "--json"): (0, J({
        "appid": "730", "name": "Counter-Strike 2", "sched": "auto", "gpu_lock": "off", "tearing": "on",
        "ntsync": "0", "priority": "1", "proton_run": "GE-Proton11-18", "winclass": "cs2",
        "ntsync_last": "in use", "effective": {"sched": True, "gpu_lock": False, "tearing": True}}))})
    p = BassClient(run).game("730")
    assert (p.sched, p.gpu_lock, p.tearing) == ("auto", "off", "on")
    assert p.ntsync is False and p.priority is True
    assert (p.proton_run, p.winclass, p.ntsync_last) == ("GE-Proton11-18", "cs2", "in use")
    assert p.effective == {"sched": True, "gpu_lock": False, "tearing": True}


def test_game_profile_1_4_defaults_when_keys_are_missing():
    run = fake({("bass", "game", "show", "730", "--json"): (0, J({"appid": "730"}))})
    p = BassClient(run).game("730")
    assert (p.sched, p.gpu_lock, p.tearing) == ("auto", "auto", "auto")
    assert p.ntsync is True and p.priority is True and p.effective == {}


def test_set_game_accepts_1_4_keys():
    run = fake({})
    c = BassClient(run)
    c.set_game("730", sched="off", gpu_lock="on", tearing="auto", ntsync=False, priority=True, proton_run="GE-Proton11-18")
    assert ["bass", "game", "set", "730", "sched=off", "gpu_lock=on", "tearing=auto", "ntsync=0", "priority=1",
            "proton_run=GE-Proton11-18"] in run.calls


def test_game_profile_reads_stutter_and_tuned():
    run = fake({("bass", "game", "show", "730", "--json"): (0, J({"appid": "730", "stutter": "1", "tuned": "2026-12-23"}))})
    p = BassClient(run).game("730")
    assert p.stutter is True and p.tuned == "2026-12-23"
    off = BassClient(fake({("bass", "game", "show", "730", "--json"): (0, J({"appid": "730"}))})).game("730")
    assert off.stutter is False and off.tuned == ""


def test_set_game_accepts_stutter():
    run = fake({})
    c = BassClient(run)
    c.set_game("730", stutter=True)
    assert ["bass", "game", "set", "730", "stutter=1"] in run.calls
    with pytest.raises(ValueError):    # only tune writes it
        c.set_game("730", tuned="2026-12-23")


def test_client_tune_start_cancel_status():
    calls = []
    c = BassClient(error_runner=lambda argv: calls.append(argv) or (0, ""))
    assert c.tune_start("292030") == "" and c.tune_cancel("292030") == ""
    assert calls == [["bass", "tune", "292030"], ["bass", "tune", "cancel", "292030"]]
    said = "bass: Bass is still measuring Dota 2 (1 run to go). Find best settings can start after that.\n"
    assert BassClient(error_runner=lambda argv: (1, said)).tune_start("570") == said[6:-1]
    assert BassClient(error_runner=lambda argv: (1, "")).tune_cancel("570") == "bass tune failed (exit 1)"
    running = {"appid": "570", "state": "running", "skipped_boost": 0, "text": "Testing NTSync: 1 more play."}
    done = {"appid": "730", "state": "done", "text": "Kept: NTSync off (1% low +9%)."}
    run = fake({("bass", "tune", "status", "--json"): (0, J({"games": [running, done]}))})
    assert BassClient(run).tune_status() == {"570": running, "730": done}
    for rc in (1, 2, 3):   # status itself always exits 0: anything else means no status
        assert BassClient(lambda argv: (rc, "")).tune_status() == {}
    for bad in ("../1", "cancel"):
        with pytest.raises(ValueError):
            c.tune_start(bad)
        with pytest.raises(ValueError):
            c.tune_cancel(bad)


def test_client_game_report_reads_causes():
    report = {"watched": True, "causes": [{"text": "Spike at 20:00:01 (48 ms): disk busy"}], "more": 2,
              "log": "/x.csv"}
    run = fake({("bass", "game", "report", "570", "--json"): (0, J(report))})
    assert BassClient(run).game_report("570") == report
    assert BassClient(lambda argv: (3, "")).game_report("570") == {}   # no log yet
    with pytest.raises(BassError):
        BassClient(lambda argv: (2, "")).game_report("570")
    with pytest.raises(ValueError):
        BassClient(run).game_report("/etc/passwd")
