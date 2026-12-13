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
