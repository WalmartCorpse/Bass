"""Control Center 1.4: the Speed, Network and Extras pages."""
import json
import sys
import threading

import pytest

pytest.importorskip("PySide6")

from PySide6.QtWidgets import QLabel, QMessageBox, QPushButton

from bass_cc.client import (BassClient, BassError, CleanItem, CleanReport, DiscordStatus, FanStatus, ShapeStatus,
                            SpeedItem, SpeedStatus)
from test_gui_smoke import FakeClient, _page, _py_exit, _wait, qapp  # noqa: F401

NVENC = ("Discord screen share can't use the graphics card on Linux yet. Bass lets the stream drop frames before "
         "your game does. Tip: 720p 30 fps (1080p 30 fps with Nitro). For real streaming use OBS (Extras).")
ROUTER = "Another device at home can still slow your ping; only the router can fix that."
TIP = "Pick your quality once in the share window; Vesktop remembers it."
LINE = {"down_kbit": 940000, "up_kbit": 45000, "idle_ms": 8, "loaded_down_ms": 46, "loaded_up_ms": 12,
        "date": 1797595200, "link_mbps": 1000}


def speed(note=False):
    return SpeedStatus([SpeedItem("sched", True, "Gaming scheduler: on while you play"),
                        SpeedItem("ping", False, "Ping stabiliser: off")], 30 << 30 if note else 5, note)


class Fast(FakeClient):
    def speed(self): return speed()


# -- client ---------------------------------------------------------------------------

def _client(payload, rc=0):
    calls = []

    def run(argv):
        calls.append(argv)
        return rc, json.dumps(payload)
    return BassClient(runner=run), calls


def test_client_reads_speed_shape_discord_fan_and_clean():
    c, calls = _client({"items": [{"id": "sched", "on": True, "text": "T"}], "tearing_supported": "no",
                        "shader_bytes": 7, "shader_note": True})
    s = c.speed()
    assert s.items == [SpeedItem("sched", True, "T")] and s.shader_note and s.shader_bytes == 7
    assert calls == [["bass", "speed", "status", "--json"]]
    c, calls = _client({"mode": "auto", "measured": True, "line": LINE, "active": False, "text": "Ping stabiliser: off"})
    n = c.net_shape()
    assert n.line == LINE and n.text == "Ping stabiliser: off"
    assert calls == [["bass", "net", "shape", "status", "--json"]]
    c, _ = _client({"rpc": True, "nvenc": False, "nvenc_text": NVENC})
    assert c.discord() == DiscordStatus(True, NVENC)
    c, _ = _client({"control": True, "game": "failed", "game_reason": "why"})
    f = c.fan()
    assert (f.game, f.game_reason) == ("failed", "why")
    c, _ = _client({"items": [{"id": "shaderall", "bytes": 3, "detail": "d", "in_total": False}], "total_bytes": 0})
    assert c.clean_check().items == [CleanItem("shaderall", 3, "d", False)]
    assert BassClient.net_measure_argv() == ["bass", "net", "measure", "--force"]
    assert BassClient.clean_shaders_argv() == ["bass", "clean", "run", "--yes", "shaderall"]


# -- Speed ----------------------------------------------------------------------------

def _speed_page(qapp, client):
    from bass_cc.pages.speed import SpeedPage
    w, page = _page(qapp, client, SpeedPage)
    _wait(qapp, lambda: bool(page.items))
    return w, page


def test_speed_page_shows_a_dot_per_item_and_no_settings(qapp):
    from PySide6.QtWidgets import QAbstractButton, QComboBox
    _w, page = _speed_page(qapp, Fast())
    assert any("While you play" in x.text() for x in page.findChildren(QLabel))
    texts = [x.text() for x in page.items]
    assert len(texts) == 2
    assert "#22c55e" in texts[0] and "Gaming scheduler: on while you play" in texts[0]
    assert "#6b7280" in texts[1] and "Ping stabiliser: off" in texts[1]
    assert page.findChildren(QComboBox) == []
    assert [b for b in page.findChildren(QAbstractButton) if b.isVisibleTo(page)] == [page.best_btn]
    assert not page.shader_note.isVisibleTo(page)
    page.refresh()
    _wait(qapp, lambda: False, 0.2)
    assert len(page.items) == 2


def test_speed_page_cleans_shaders_only_after_asking(qapp, monkeypatch):
    answer = [QMessageBox.StandardButton.No]
    asked = []
    monkeypatch.setattr(QMessageBox, "question", lambda *a, **k: asked.append(a) or answer[0])

    class Full(FakeClient):
        note = True

        def speed(self): return speed(self.note)

        def clean_shaders_argv(self):
            self.calls.append(("clean",))
            self.note = False
            return _py_exit(0, "  cleaned: shaderall")
    w, page = _speed_page(qapp, Full())
    assert page.shader_note.isVisibleTo(page) and page.clean_btn.text() == "Clean up"
    page.clean_btn.click()
    assert asked and ("clean",) not in w.client.calls
    answer[0] = QMessageBox.StandardButton.Yes
    page.clean_btn.click()
    assert not page.clean_btn.isEnabled() and not page.best_btn.isEnabled()
    _wait(qapp, lambda: not page.shader_note.isVisibleTo(page))
    assert ("clean",) in w.client.calls and page.best_btn.isEnabled()
    assert "cleaned" in page.status.text()


def test_speed_page_says_why_the_cleanup_did_not_happen(qapp, monkeypatch):
    monkeypatch.setattr(QMessageBox, "question", lambda *a, **k: QMessageBox.StandardButton.Yes)

    class Busy(FakeClient):
        def speed(self): return speed(True)

        def clean_shaders_argv(self):
            return [sys.executable, "-c",
                    "import sys; print('bass clean: a game is running; clean shader caches after it ends', "
                    "file=sys.stderr); print('  could not clean shaderall', file=sys.stderr); sys.exit(1)"]
    _w, page = _speed_page(qapp, Busy())
    page.clean_btn.click()
    _wait(qapp, lambda: "game is running" in page.status.text())
    assert "a game is running; clean shader caches after it ends" in page.status.text()
    assert page.clean_btn.isEnabled() and page.shader_note.isVisibleTo(page)


def test_speed_page_says_when_there_was_nothing_to_clean(qapp, monkeypatch):
    monkeypatch.setattr(QMessageBox, "question", lambda *a, **k: QMessageBox.StandardButton.Yes)

    class Empty(FakeClient):
        def speed(self): return speed(True)
        def clean_shaders_argv(self): return _py_exit(0, "")
    _w, page = _speed_page(qapp, Empty())
    page.clean_btn.click()
    _wait(qapp, lambda: "nothing to clean" in page.status.text())
    assert page.status.text() == "There was nothing to clean."


def test_speed_page_drops_old_lines_when_the_read_fails_or_shrinks(qapp):
    class Changing(FakeClient):
        state = speed(True)

        def speed(self):
            if self.state is None:
                raise BassError("bass speed status failed (exit 1)")
            return self.state
    w, page = _speed_page(qapp, Changing())
    w.client.state = SpeedStatus([SpeedItem("sched", True, "one")])
    page.refresh()
    _wait(qapp, lambda: not page.items[1].isVisibleTo(page))
    assert page.items[0].isVisibleTo(page) and not page.items[1].isVisibleTo(page)
    w.client.state = speed(True)
    page.refresh()
    _wait(qapp, lambda: page.items[1].isVisibleTo(page))
    assert page.shader_note.isVisibleTo(page)
    w.client.state = None
    page.refresh()
    _wait(qapp, lambda: "Could not check" in page.play.text())
    assert not any(x.isVisibleTo(page) for x in page.items) and not page.shader_note.isVisibleTo(page)


# -- Network --------------------------------------------------------------------------

class Lined(FakeClient):
    def net_shape(self):
        return ShapeStatus(measured=True, line=LINE, text="Ping stabiliser: on while you play (download)")


def _net_page(qapp, client):
    from bass_cc.pages.network import NetworkPage
    w, page = _page(qapp, client, NetworkPage)
    _wait(qapp, lambda: bool(page.shape.text()))
    return w, page


def test_network_page_shows_stabiliser_measurement_and_router_line(qapp):
    _w, page = _net_page(qapp, Lined())
    assert page.shape.text() == "Ping stabiliser: on while you play (download)"
    assert "2026" in page.last.text() and "940" in page.last.text() and "45" in page.last.text()
    assert "46 ms" in page.last.text()
    assert any("uses up to about 1.25 GB of data" in x.text() for x in page.findChildren(QLabel))
    assert any(x.text() == ROUTER for x in page.findChildren(QLabel))
    assert page.measure_btn.text() == "Measure again"


def test_network_page_without_a_measurement(qapp):
    _w, page = _net_page(qapp, FakeClient())
    assert page.last.text() == "Not measured yet."


def test_network_page_measures_in_the_background_with_the_button_off(qapp, tmp_path):
    gate = tmp_path / "gate"

    class Measuring(Lined):
        def net_measure_argv(self):
            self.calls.append(("measure",))
            return [sys.executable, "-c",
                    f"import os, time\nwhile not os.path.exists({str(gate)!r}): time.sleep(0.01)"]
    w, page = _net_page(qapp, Measuring())
    page.measure_btn.click()
    assert not page.measure_btn.isEnabled() and "Measuring" in page.status.text()
    page.refresh()
    _wait(qapp, lambda: False, 0.2)
    assert not page.measure_btn.isEnabled()
    gate.touch()
    _wait(qapp, lambda: page.measure_btn.isEnabled())
    assert page.status.text() == "Measured." and w.client.calls.count(("measure",)) == 1


@pytest.mark.parametrize("line,why", [
    ("bass: a game is running; measure the line after it ends",
     "a game is running; measure the line after it ends"),
    ("bass: a measurement is already running", "a measurement is already running"),
    ("bass net: the download test failed; nothing stored", "the download test failed; nothing stored"),
])
def test_network_page_says_why_measuring_failed(qapp, line, why):
    class Refused(Lined):
        def net_measure_argv(self):
            return [sys.executable, "-c",
                    f"import sys; print({line!r}, file=sys.stderr); sys.exit(1)"]
    _w, page = _net_page(qapp, Refused())
    page.measure_btn.click()
    _wait(qapp, lambda: "did not work" in page.status.text())
    assert page.status.text() == f"That did not work: {why}"
    assert page.measure_btn.isEnabled()


# -- Extras ---------------------------------------------------------------------------

def _extras(qapp, client):
    from bass_cc.pages.extras import ExtrasPage
    w, page = _page(qapp, client, ExtrasPage)
    _wait(qapp, lambda: bool(page.startup))
    return w, page


@pytest.mark.parametrize("game,text", [
    ("ready", "Fans: case fans ramp earlier while you play"),
    ("coolercontrol", "Fans: CoolerControl decides (bass fan link)"),
    ("off", "Fans: BIOS curve (Bass fan profile switched off)"),
    ("failed", "Fans: BIOS curve (fan check failed)"),
])
def test_extras_fan_line_follows_the_game_fan_state(qapp, game, text):
    class Fan(FakeClient):
        def fan(self): return FanStatus(game=game, game_reason="no it8688 fan chip found" if game == "failed" else "")
    _w, page = _extras(qapp, Fan())
    assert page.fan_game.text().startswith(text)
    assert ("no it8688" in page.fan_game.text()) == (game == "failed")


@pytest.mark.parametrize("control,game", [(True, "ready"), (False, "coolercontrol")])
def test_extras_suggests_fan_link_when_coolercontrol_is_not_linked(qapp, control, game):
    class Fan(FakeClient):
        def fan(self): return FanStatus(control=control, boost_link=False, game=game)
    _w, page = _extras(qapp, Fan())
    assert "bass fan link" in page.fan_link.text()


def test_extras_discord_shows_the_nvenc_answer_and_tip(qapp):
    class Discord(FakeClient):
        def discord(self): return DiscordStatus(True, NVENC)
    _w, page = _extras(qapp, Discord())
    assert page.nvenc.text() == NVENC and "OBS" in page.nvenc.text()
    assert page.nvenc_tip.text() == TIP
    lay = page.lay
    assert lay.indexOf(page.discord) < lay.indexOf(page.nvenc) == lay.indexOf(page.nvenc_tip) - 1
    assert not any("stream" in b.text().lower() for b in page.findChildren(QPushButton))


def test_extras_hides_the_discord_tip_without_the_nvenc_answer(qapp):
    _w, page = _extras(qapp, FakeClient())  # nvenc_text ""
    assert not page.nvenc.isVisibleTo(page) and not page.nvenc_tip.isVisibleTo(page)


def test_extras_cleanup_check_shows_start_over_apart_from_the_total(qapp):
    class Clean(FakeClient):
        def clean_check(self):
            return CleanReport([CleanItem("journal", 1024, "old logs"),
                                CleanItem("shaderall", 30 << 30, "all shader caches", False)], 1024)
    _w, page = _extras(qapp, Clean())
    page.check_clean()
    _wait(qapp, lambda: "Total" in page.clean_label.text())
    assert "shaderall" not in page.clean_label.text() and "Total: 1.0 KiB" in page.clean_label.text()
    assert page.start_over.text().startswith("Start over (not part of the total)")
    assert "30.0 GiB" in page.start_over.text() and page.start_over.isVisibleTo(page)


def test_every_page_still_refreshes_without_errors(qapp):
    from bass_cc.app import ControlCenter
    w = ControlCenter(FakeClient())
    for i in range(w.nav.count()):
        w.nav.setCurrentRow(i)
        _wait(qapp, lambda: False, 0.2)
        said = w.pages[i].status.text()
        assert "Could not" not in said and "did not work" not in said, w.pages[i].title
