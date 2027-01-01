"""Control Center 1.4: the Speed, Network and Extras pages."""
import json
import sys
import threading

import pytest

pytest.importorskip("PySide6")

from PySide6.QtWidgets import QLabel, QMessageBox, QPushButton

from bass_cc.client import (BassClient, BassError, CleanItem, CleanReport, DiscordStatus, FanStatus, GameProfile, ShapeStatus,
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


# -- Games: speed switches, Proton line, Measure ---------------------------------------

TEARING_NO = "Tearing isn't supported by the graphics driver yet"
PLAY3 = "Play this game 3 times, the same map or route each time"


def group(low, date):
    return {"date": date, "runs": 3, "avg_fps": low + 40.0, "low_1_fps": low, "low_01_fps": low - 9.0,
            "spikes": 2.5, "spread_pct": 3.0, "settings": {}}


NO_RUNS = {"appid": "1422450", "pending": 0, "before": None, "after": None, "verdict": "need_runs",
           "text": "Needs 3 runs of each to judge"}
RESULTS = {"appid": "1422450", "pending": 0, "before": group(100.0, "2026-12-01"), "after": group(112.0, "2026-12-02"),
           "verdict": "better", "text": "Better: 1% low +12% (beyond the usual \u00b14% between runs)"}


class Games(FakeClient):
    profile: dict = {}
    tearing = "yes"
    bench = NO_RUNS

    def speed(self): return SpeedStatus(tearing_supported=self.tearing)

    def game(self, appid):
        return GameProfile(appid, **{"boost": True, **self.profile})

    def set_game(self, appid, **values):
        self.calls.append(("set", appid, values))
        if "proton" in values and values["proton"] != self.profile.get("proton", ""):   # what bass game set does
            self.profile = {**self.profile, "proton": values["proton"], "proton_run": "", "proton_run_label": ""}

    def bench_show(self, appid): return self.bench

    def bench_arm(self, appid):
        self.calls.append(("arm", appid))
        self.bench = {**self.bench, "pending": 3}
        return ""

    def bench_clear(self, appid):
        self.calls.append(("clear", appid))
        self.bench = NO_RUNS
        return ""


def _games(qapp, client, row=0):
    from bass_cc.pages.games import GamesPage
    w, page = _page(qapp, client, GamesPage)
    _wait(qapp, lambda: page.list.count() == 2)
    page.list.setCurrentRow(row)
    _wait(qapp, lambda: page.save_btn.isEnabled())
    _wait(qapp, lambda: False, 0.1)
    return w, page


def test_client_bench_and_tearing_support():
    c, _ = _client({"items": [], "tearing_supported": "no"})
    assert c.speed().tearing_supported == "no"
    c, calls = _client(RESULTS)
    assert c.bench_show("570") == RESULTS
    assert calls == [["bass", "bench", "show", "570", "--json"]]
    calls = []
    c = BassClient(error_runner=lambda argv: calls.append(argv) or (0, ""))
    assert c.bench_arm("570") == "" and c.bench_clear("570") == ""
    assert calls == [["bass", "bench", "570", "--runs", "3"], ["bass", "bench", "clear", "570"]]
    c = BassClient(error_runner=lambda argv: (1, "bass: a game is saving a run right now; try again in a moment\n"))
    assert c.bench_clear("570") == "a game is saving a run right now; try again in a moment"
    with pytest.raises(ValueError):
        c.bench_arm("../1")
    c, _ = _client({"proton_run": "GE-Proton10-25", "proton_run_label": "Proton-GE"})
    assert c.game("570").proton_run_label == "Proton-GE"


def test_games_speed_group_names_what_automatic_chose(qapp):
    from PySide6.QtWidgets import QCheckBox, QGroupBox
    Comp = type("Comp", (Games,), {"profile": {"competitive": True}})
    _w, page = _games(qapp, Comp())
    assert page.speed_group.title() == "Speed" and isinstance(page.speed_group, QGroupBox)
    texts = [x.text() for x in page.speed_group.findChildren(QLabel)]
    assert all(t in texts for t in ("Gaming scheduler", "Steady GPU clocks", "Allow tearing"))
    assert isinstance(page.ntsync, QCheckBox) and page.ntsync.text() == "Fast Windows sync (NTSync)"
    for combo in (page.sched, page.gpu_lock, page.tearing):
        assert [combo.itemData(i) for i in range(3)] == ["auto", "on", "off"]
        assert [combo.itemText(1), combo.itemText(2)] == ["On", "Off"]
        assert combo.isEnabled()
    assert page.sched.itemText(0) == "Automatic (on: Bass default)"
    for combo in (page.gpu_lock, page.tearing):
        assert combo.itemText(0) == "Automatic (on: Bass default for competitive games)"
    _w, page = _games(qapp, Games())   # not on the competitive list
    assert page.sched.itemText(0) == "Automatic (on: Bass default)"
    for combo in (page.gpu_lock, page.tearing):
        assert combo.itemText(0) == "Automatic (off: Bass default for this game)"


def test_games_speed_values_load_and_save(qapp):
    Set = type("Set", (Games,), {"profile": {"sched": "off", "gpu_lock": "on", "tearing": "off", "ntsync": False}})
    w, page = _games(qapp, Set())
    assert not page.ntsync.isChecked()
    assert page.values() == page._saved
    page._saved = {}   # as if every setting had just been changed
    page.save_btn.click()
    _wait(qapp, lambda: any(c[0] == "set" for c in w.client.calls))
    v = next(c for c in w.client.calls if c[0] == "set")[2]
    assert (v["sched"], v["gpu_lock"], v["tearing"], v["ntsync"]) == ("off", "on", "off", False)
    assert "priority" not in v and "proton_run" not in v   # not on this page: left as they are


def test_games_scheduler_and_clocks_need_boost(qapp):
    Off = type("Off", (Games,), {"profile": {"boost": False, "competitive": True, "gpu_lock": "on"}})
    _w, page = _games(qapp, Off())
    assert not page.sched.isEnabled() and not page.gpu_lock.isEnabled() and page.tearing.isEnabled()
    assert page.boost_note.isVisibleTo(page) and "needs Bass Boost" in page.boost_note.text()
    assert page.sched.itemText(0) == "Automatic (needs Bass Boost)"
    assert page.values()["gpu_lock"] == "on"   # the saved choice is kept
    page.boost.click()
    assert page.sched.isEnabled() and page.gpu_lock.isEnabled() and not page.boost_note.isVisibleTo(page)
    assert page.sched.itemText(0) == "Automatic (on: Bass default)"


def test_games_tearing_off_limits_without_driver_support(qapp):
    No = type("No", (Games,), {"tearing": "no", "profile": {"competitive": True}})
    _w, page = _games(qapp, No())
    _wait(qapp, lambda: not page.tearing.isEnabled())
    assert not page.tearing.isEnabled() and page.tearing_note.isVisibleTo(page)
    assert page.tearing_note.text() == TEARING_NO and page.tearing.itemText(0) == "Automatic"
    Unknown = type("Unknown", (Games,), {"tearing": "unknown"})
    _w, page = _games(qapp, Unknown())
    assert page.tearing.isEnabled() and not page.tearing_note.isVisibleTo(page)


@pytest.mark.parametrize("last", ["in use", "not in use", ""])
def test_games_ntsync_last_run(qapp, last):
    C = type("C", (Games,), {"profile": {"ntsync_last": last}})
    _w, page = _games(qapp, C())
    assert page.ntsync_note.isVisibleTo(page) == bool(last)
    if last:
        assert page.ntsync_note.text() == f"NTSync: {last} (last run)"


def test_games_proton_line_goes_when_the_version_is_changed(qapp):
    C = type("C", (Games,), {"profile": {"proton_run": "Proton - Experimental",
                                          "proton_run_label": "Proton Experimental"}})
    w, page = _games(qapp, C())
    assert page.proton_note.isVisibleTo(page)
    assert page.proton_note.text() == "Proton version: Proton Experimental (chosen by Bass after a crash)"
    page.proton.setText("GE-Proton11-18")
    page.save_btn.click()
    _wait(qapp, lambda: not page.proton_note.isVisibleTo(page) and page.save_btn.isEnabled())
    assert not page.proton_note.isVisibleTo(page) and page.proton.text() == "GE-Proton11-18"
    assert page.status.text().startswith("Saved.")


def test_games_measure_arms_three_runs_and_can_be_deleted(qapp, monkeypatch):
    monkeypatch.setattr(QMessageBox, "question", lambda *a, **k: QMessageBox.StandardButton.Yes)
    w, page = _games(qapp, Games())
    assert page.measure_btn.text() == "Measure" and not page.bench_clear_btn.isVisibleTo(page)
    assert not page.bench_table.isVisibleTo(page)
    assert "FPS overlay" in page.overlay_note.text() and "new before/after" in page.overlay_note.text()
    page.measure_btn.click()
    assert not page.measure_btn.isEnabled() and not page.save_btn.isEnabled()   # one at a time
    page.measure_btn.click()
    _wait(qapp, lambda: page.bench_clear_btn.isVisibleTo(page) and page.measure_btn.isEnabled())
    assert w.client.calls.count(("arm", "1422450")) == 1
    assert page.status.text() == PLAY3
    assert "Still to play: 3 runs" in page.bench_table.text()
    assert page.bench_clear_btn.text() == "Stop measuring and delete all results"
    page.bench_clear_btn.click()
    _wait(qapp, lambda: not page.bench_clear_btn.isVisibleTo(page) and page.measure_btn.isEnabled())
    assert ("clear", "1422450") in w.client.calls and not page.bench_table.isVisibleTo(page)


def test_games_measure_says_why_it_failed(qapp):
    class Broken(Games):
        def bench_arm(self, appid): return "could not save the bench request"
    _w, page = _games(qapp, Broken())
    page.measure_btn.click()
    _wait(qapp, lambda: "did not work" in page.status.text())
    assert page.status.text() == "That did not work: could not save the bench request"


def test_games_results_table(qapp):
    C = type("C", (Games,), {"bench": RESULTS})
    _w, page = _games(qapp, C())
    assert page.bench_table.isVisibleTo(page) and page.bench_clear_btn.isVisibleTo(page)
    text = page.bench_table.text()
    for part in ("Before", "After", "Average", "140.0 FPS", "152.0 FPS", "1% low", "100.0", "112.0", "Spikes", "2.5",
                 "Verdict", RESULTS["text"]):
        assert part in text
    assert "Still to play" not in text and "0.1%" not in text


def test_games_reset_form_clears_the_speed_controls(qapp):
    Set = type("Set", (Games,), {"bench": RESULTS, "profile": {
        "boost": False, "sched": "off", "gpu_lock": "on", "tearing": "on", "ntsync": False, "ntsync_last": "in use",
        "proton_run": "x", "proton_run_label": "x"}})
    _w, page = _games(qapp, Set())
    page._reset_form()
    assert [c.currentData() for c in (page.sched, page.gpu_lock, page.tearing)] == ["auto"] * 3
    assert page.ntsync.isChecked() and page.sched.isEnabled()
    for w in (page.ntsync_note, page.proton_note, page.boost_note, page.bench_table, page.bench_clear_btn):
        assert not w.isVisibleTo(page)


NOT_THROUGH = ("This game doesn't start through Bass yet. Press 'Use these settings in Steam' first, "
               "or nothing gets measured.")
SAVE_FIRST = "Save first: Measure uses the saved settings."


def test_games_measure_needs_the_game_to_start_through_bass(qapp):
    class C(Games):
        def game_add(self, appid): self.calls.append(("add", appid))
    w, page = _games(qapp, C(), row=1)   # Dota 2: not through Bass
    page.measure_btn.click()
    assert page.status.text() == NOT_THROUGH and page.measure_btn.isEnabled()
    assert not any(c[0] == "arm" for c in w.client.calls)
    page.add_btn.click()
    _wait(qapp, lambda: page.measure_btn.isEnabled() and "Done" in page.status.text())
    assert "Every game" in page.through.text()
    page.list.setCurrentRow(0)
    _wait(qapp, lambda: page.save_btn.isEnabled())
    page.list.setCurrentRow(1)          # the flag stays with the game
    _wait(qapp, lambda: page.save_btn.isEnabled())
    page.measure_btn.click()
    _wait(qapp, lambda: page.status.text() == PLAY3)
    assert ("arm", "570") in w.client.calls


def test_games_measure_asks_to_save_changes_first(qapp):
    w, page = _games(qapp, Games())
    page.sched.setCurrentIndex(page.sched.findData("off"))
    page.measure_btn.click()
    assert page.status.text() == SAVE_FIRST and not any(c[0] == "arm" for c in w.client.calls)
    page.save_btn.click()
    _wait(qapp, lambda: page.measure_btn.isEnabled() and page.status.text().startswith("Saved."))
    page.measure_btn.click()
    _wait(qapp, lambda: page.status.text() == PLAY3)
    assert ("arm", "1422450") in w.client.calls


def test_games_delete_asks_first_and_defaults_to_no(qapp, monkeypatch):
    asked = []
    monkeypatch.setattr(QMessageBox, "question",
                        lambda *a, **k: asked.append(a) or QMessageBox.StandardButton.No)
    C = type("C", (Games,), {"bench": RESULTS})
    w, page = _games(qapp, C())
    page.bench_clear_btn.click()
    assert asked and asked[0][-1] == QMessageBox.StandardButton.No
    assert not any(c[0] == "clear" for c in w.client.calls) and page.bench_clear_btn.isEnabled()


def test_games_results_that_cannot_be_read_can_still_be_deleted(qapp, monkeypatch):
    monkeypatch.setattr(QMessageBox, "question", lambda *a, **k: QMessageBox.StandardButton.Yes)

    class C(Games):
        broken = True

        def bench_show(self, appid):
            if self.broken:
                raise BassError("bass bench show failed (exit 1)")
            return NO_RUNS

        def bench_clear(self, appid):
            self.broken = False
            return super().bench_clear(appid)
    w, page = _games(qapp, C())
    assert page.bench_table.text() == "Could not read the results."
    assert page.bench_clear_btn.isVisibleTo(page) and page.bench_clear_btn.isEnabled()
    page.bench_clear_btn.click()
    _wait(qapp, lambda: not page.bench_clear_btn.isVisibleTo(page))
    assert ("clear", "1422450") in w.client.calls


def test_games_proton_line_sits_under_the_version_field(qapp):
    from PySide6.QtWidgets import QFormLayout
    _w, page = _games(qapp, Games())
    form = page.proton.parentWidget().findChild(QFormLayout)
    assert form.getWidgetPosition(page.proton_note)[0] == form.getWidgetPosition(page.proton)[0] + 1


# -- the HUD, sound delay, Prepare game and wireless VR ------------------------------------

def test_client_play_extras():
    from bass_cc.client import HudStatus, PrepareStatus, VrStatus
    c, calls = _client({"hud": True, "discord": False, "screens": 2, "text": "T"})
    assert c.hud() == HudStatus(True, False, 2, "T") and calls == [["bass", "hud", "status", "--json"]]
    c, calls = _client({"state": "stale", "percent": 7, "text": "T"})
    assert c.prepare_status("570") == PrepareStatus("stale", 7, "T")
    c, _ = _client({"installed": True, "on": False, "how": "", "text": "T"})
    assert c.vr() == VrStatus(True, False, "", "T")
    c, _ = _client({"delay": "low"})
    assert c.sound_delay_low() is True
    sent = []
    c = BassClient(runner=lambda a: (sent.append(a), (0, ""))[1], error_runner=lambda a: (sent.append(a), (0, ""))[1])
    c.set_hud(False)
    c.set_hud_discord(True)
    c.set_sound_delay_low(False)
    c.prepare("570")
    c.prepare("570", True)
    c.set_vr(True)
    c.set_vr(True, usb=True)
    c.set_vr(False)
    assert [" ".join(a[1:]) for a in sent] == ["hud off", "hud discord on", "audio delay normal", "prepare 570",
                                               "prepare stop", "vr on", "vr on usb", "vr off"]


def test_speed_page_hud_switches(qapp):
    from bass_cc.client import HudStatus

    class Hud(Fast):
        st = HudStatus(True, True, 1, "T")
        sent: list = []

        def hud(self): return self.st

        def set_hud(self, on):
            self.sent.append(("hud", on))
            self.st = HudStatus(on, True, 2, "T")
    c = Hud()
    _w, page = _speed_page(qapp, c)
    _wait(qapp, lambda: page.hud.isVisibleTo(page))
    assert page.hud.isChecked() and page.hud_discord.isChecked() and "Only one monitor" in page.hud_note.text()
    page.hud.click()
    _wait(qapp, lambda: not page.hud_discord.isEnabled())
    assert c.sent == [("hud", False)] and not page.hud_note.isVisibleTo(page) and "next time" in page.status.text()


def test_extras_page_vr(qapp, monkeypatch):
    from bass_cc.client import VrStatus
    from bass_cc.pages import extras

    class Vr(FakeClient):
        st = VrStatus()
        sent: list = []
        why = ""

        def vr(self): return self.st
        def vr_check(self): return "Direct: 6 ms"

        def set_vr(self, on, usb=False):
            self.sent.append((on, usb))
            return self.why
    c = Vr()
    _w, page = _page(qapp, c, extras.ExtrasPage)

    def shown(st):
        c.st = st
        page._load_vr()
        _wait(qapp, lambda: page.vr_state is st)
        return [b.text() for b in (page.vr_btn, page.vr_usb_btn, page.vr_check_btn) if b.isVisibleTo(page)]
    assert shown(VrStatus()) == ["Set up"]
    opened = []
    monkeypatch.setattr(extras, "start_detached", opened.append)
    page.vr_btn.click()
    assert opened[0][-3:] == ["bass", "vr", "setup"] and c.sent == []
    assert shown(VrStatus(True, False, "", "VR: off")) == ["Turn on (Wi-Fi)", "Turn on with the USB cable"]
    c.why = "not signed in"
    page.vr_btn.click()
    _wait(qapp, lambda: "not signed in" in page.status.text())
    page.vr_usb_btn.click()
    _wait(qapp, lambda: len(c.sent) == 2 and page.vr_btn.isEnabled())
    assert c.sent == [(True, False), (True, True)]
    assert shown(VrStatus(True, True, "usb", "VR: on")) == ["Turn off"]
    assert shown(VrStatus(True, True, "tailscale", "connect to 100.1.2.3")) == ["Turn off", "Check the connection"]
    assert "100.1.2.3" in page.vr_text.text()
    page.vr_check_btn.click()
    _wait(qapp, lambda: page.vr_text.text() == "Direct: 6 ms")


def test_games_page_prepare(qapp):
    from bass_cc.client import GameInfo, PrepareStatus
    from bass_cc.pages.games import GamesPage

    class Prep(FakeClient):
        st = PrepareStatus("none", 0, "Not prepared.")
        sent: list = []

        def games(self): return [GameInfo("570", "Dota 2", True)]
        def game(self, appid): return GameProfile(appid, "Dota 2")
        def prepare_status(self, appid): return self.st

        def prepare(self, appid, stop=False):
            self.sent.append((appid, stop))
            self.st = PrepareStatus("stopped", 40, "Stopped.") if stop else PrepareStatus("running", 40, "Building shaders: 40 %")
            return ""
    c = Prep()
    _w, page = _page(qapp, c, GamesPage)
    _wait(qapp, lambda: page.list.count() == 1)
    page.list.setCurrentRow(0)
    _wait(qapp, lambda: page.prepare_btn.isEnabled())
    assert "stutters less" in page.prepare_note.text()
    page.prepare_btn.click()
    _wait(qapp, lambda: page.prepare_btn.text() == "Stop preparing")
    assert page.prepare_note.text() == "Building shaders: 40 %" and page.prepare_timer.isActive()
    _wait(qapp, lambda: page.prepare_btn.isEnabled())
    page.prepare_btn.click()
    _wait(qapp, lambda: page.prepare_btn.text() == "Prepare game")
    assert c.sent == [("570", False), ("570", True)] and not page.prepare_timer.isActive()


# -- automatic overclocking ---------------------------------------------------------------

def _oc_page(qapp, state, kept=False, why=""):
    from bass_cc.client import OcStatus

    class Oc(Fast):
        done: list = []

        def oc(self): return OcStatus(state, kept, "It says this.")

        def oc_do(self, action):
            self.done.append(action)
            return why
    c = Oc()
    c.done = []
    _w, page = _speed_page(qapp, c)
    _wait(qapp, lambda: page.oc_state is not None)
    return c, page


def test_client_oc():
    c, calls = _client({"state": "on", "kept": True, "summary": "S", "percent": 100})
    s = c.oc()
    assert (s.state, s.kept, s.summary) == ("on", True, "S") and calls == [["bass", "oc", "status", "--json"]]
    sent = []
    e = BassClient(error_runner=lambda a: (sent.append(a), (1, "bass: a game is running."))[1])
    assert e.oc_do("start") == "a game is running." and e.oc_do("off")
    assert sent == [["bass", "oc", "start", "--yes"], ["bass", "oc", "off"]]


@pytest.mark.parametrize("state,kept,search,switch,polls", [
    ("none", False, "Find the best speed", None, False), ("running", False, "Stop", None, True),
    ("waiting", True, "Stop", None, True), ("stopped", False, "Go on", None, False),
    ("failed", False, "Start again", None, False), ("on", True, "Start again", "Turn off", False),
    ("off", True, "Start again", "Turn on", False)])
def test_speed_page_oc_buttons(qapp, state, kept, search, switch, polls):
    _c, page = _oc_page(qapp, state, kept)
    assert page.oc.text() == "It says this." and page.oc_search.text() == search
    assert page.oc_switch.isVisibleTo(page) == (switch is not None)
    assert switch is None or page.oc_switch.text() == switch
    assert page.oc_timer.isActive() == polls


def test_speed_page_oc_starts_only_after_yes_and_says_why_not(qapp, monkeypatch):
    c, page = _oc_page(qapp, "none", why="a game is running.")
    asked = []
    answer = [QMessageBox.StandardButton.No]
    monkeypatch.setattr(QMessageBox, "question", lambda *a: (asked.append(a[2]), answer[0])[1])
    page.oc_search.click()
    assert "freeze" in asked[0] and c.done == []
    answer[0] = QMessageBox.StandardButton.Yes
    page.oc_search.click()
    _wait(qapp, lambda: "a game is running." in page.status.text())
    assert c.done == ["start"] and page.oc_search.isEnabled()


def test_speed_page_oc_stop_and_off_need_no_question(qapp):
    for state, kept, button, want in (("running", False, "oc_search", "stop"), ("on", True, "oc_switch", "off"),
                                      ("off", True, "oc_switch", "on")):
        c, page = _oc_page(qapp, state, kept)
        getattr(page, button).click()
        _wait(qapp, lambda: bool(c.done))
        assert c.done == [want]
