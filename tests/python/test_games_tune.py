"""Control Center 1.5: Find best settings, the stutter switch and its causes."""
import pytest

pytest.importorskip("PySide6")

from PySide6.QtCore import Qt
from PySide6.QtWidgets import QMessageBox

from bass_cc.client import BassError
from test_gui_smoke import _wait, qapp  # noqa: F401
from test_speed_pages import NOT_THROUGH, SAVE_FIRST, Games, _games

APPID = "1422450"   # row 0, starts through Bass
START = ("Play this game normally the next few times. Bass changes one setting per session and keeps only "
         "what clearly helps.")
STOP_QUESTION = "Stop finding best settings? Settings Bass already kept stay."
BOOST_WAIT = ("Find best settings is waiting: Boost was already on, so Bass couldn't test fairly. Turn Boost "
              "off before you start the game.")
RUNNING = {"appid": APPID, "state": "running", "plays_left": 1, "skipped_boost": 0,
           "text": "Testing NTSync: 1 more play."}
DONE = {"appid": APPID, "state": "done", "text": "Kept: NTSync off (1% low +9%). Unchanged: FPS cap."}


class Tune(Games):
    status: dict = {}
    report: dict = {}

    def tune_status(self): return self.status

    def game_report(self, appid): return self.report if appid == APPID else {}

    def tune_start(self, appid):
        self.calls.append(("tune", appid))
        self.status = {appid: RUNNING}
        return ""

    def tune_cancel(self, appid):
        self.calls.append(("cancel", appid))
        self.status = {}
        return ""


def cause(text):
    return {"time": "20:00:01", "ms": 48, "text": text}


def answer(monkeypatch, button):
    asked = []
    monkeypatch.setattr(QMessageBox, "question", lambda *a, **k: asked.append(a) or button)
    return asked


def test_games_find_best_settings_explains_and_starts(qapp):
    w, page = _games(qapp, Tune())
    assert page.tune_btn.text() == "Find best settings" and page.tune_btn.isEnabled()
    assert not page.tune_note.isVisibleTo(page)
    page.tune_btn.click()
    assert not page.tune_btn.isEnabled() and not page.measure_btn.isEnabled()   # one at a time
    _wait(qapp, lambda: page.tune_note.isVisibleTo(page) and page.tune_btn.isEnabled())
    assert w.client.calls.count(("tune", APPID)) == 1
    assert page.status.text() == START
    assert page.tune_btn.text() == "Stop finding best settings"


def test_games_find_best_settings_says_why_it_failed(qapp):
    class Refused(Tune):
        def tune_start(self, appid): return "Bass is still measuring Deadlock (1 run to go)."
    _w, page = _games(qapp, Refused())
    page.tune_btn.click()
    _wait(qapp, lambda: "did not work" in page.status.text())
    assert page.status.text() == "That did not work: Bass is still measuring Deadlock (1 run to go)."


def test_games_find_best_settings_needs_bass_and_saved_settings(qapp):
    w, page = _games(qapp, Tune(), row=1)   # Dota 2: not through Bass
    page.tune_btn.click()
    assert page.status.text() == NOT_THROUGH
    page.list.setCurrentRow(0)
    _wait(qapp, lambda: page.tune_btn.isEnabled())
    page.stutter.click()
    page.tune_btn.click()
    assert page.status.text() == SAVE_FIRST
    assert not any(c[0] == "tune" for c in w.client.calls)


def test_cli_tune_refuses_with_the_control_centers_words():
    """`bass tune <id>` for a game that doesn't start through Bass says what
    the Games page says (the CLI has no import of the page's text)."""
    from pathlib import Path
    from bass_cc.pages.games import NOT_THROUGH_TEXT
    tune_sh = Path(__file__).resolve().parents[2] / "packages" / "bass-cli" / "lib" / "tune.sh"
    assert NOT_THROUGH_TEXT == NOT_THROUGH
    assert f'bass_die 1 "{NOT_THROUGH_TEXT} (Or: bass game add $id, with Steam closed.)"' in tune_sh.read_text()


def test_games_tune_running_shows_plays_left_and_stop(qapp):
    C = type("C", (Tune,), {"status": {APPID: RUNNING}})
    _w, page = _games(qapp, C())
    assert page.tune_note.isVisibleTo(page) and page.tune_note.text() == RUNNING["text"]
    assert page.tune_btn.text() == "Stop finding best settings"
    page.list.setCurrentRow(1)   # another game has no tune
    _wait(qapp, lambda: page.tune_btn.isEnabled())
    _wait(qapp, lambda: False, 0.1)
    assert page.tune_btn.text() == "Find best settings" and not page.tune_note.isVisibleTo(page)


@pytest.mark.parametrize("skipped,waiting", [(2, False), (3, True), (5, True)])
def test_games_tune_says_when_it_waits_for_boost(qapp, skipped, waiting):
    C = type("C", (Tune,), {"status": {APPID: {**RUNNING, "skipped_boost": skipped}}})
    _w, page = _games(qapp, C())
    assert page.tune_note.text() == RUNNING["text"] + ("\n" + BOOST_WAIT if waiting else "")


def test_games_tune_stop_asks_first_and_defaults_to_no(qapp, monkeypatch):
    C = type("C", (Tune,), {"status": {APPID: RUNNING}})
    w, page = _games(qapp, C())
    asked = answer(monkeypatch, QMessageBox.StandardButton.No)
    page.tune_btn.click()
    assert asked[0][2] == STOP_QUESTION and asked[0][-1] == QMessageBox.StandardButton.No
    assert not any(c[0] == "cancel" for c in w.client.calls)
    answer(monkeypatch, QMessageBox.StandardButton.Yes)
    page.tune_btn.click()
    _wait(qapp, lambda: page.tune_btn.text() == "Find best settings" and page.tune_btn.isEnabled())
    assert ("cancel", APPID) in w.client.calls and not page.tune_note.isVisibleTo(page)
    assert page.status.text() == "Stopped. Settings Bass already kept stay."


def test_games_tune_done_shows_the_finished_message(qapp):
    C = type("C", (Tune,), {"status": {APPID: DONE}})
    _w, page = _games(qapp, C())
    assert page.tune_note.isVisibleTo(page) and page.tune_note.text() == DONE["text"]
    assert page.tune_btn.text() == "Find best settings"


def test_games_stutter_switch_loads_and_saves(qapp):
    w, page = _games(qapp, Tune())
    assert page.stutter.text() == ("Find stutter causes (Bass watches every play of this game and says why "
                                   "it stuttered)")
    assert page.stutter.parentWidget() is page.speed_group and not page.stutter.isChecked()
    page.stutter.click()
    page.save_btn.click()
    _wait(qapp, lambda: any(c[0] == "set" for c in w.client.calls))
    assert next(c for c in w.client.calls if c[0] == "set")[2]["stutter"] is True
    C = type("C", (Tune,), {"profile": {"stutter": True}})
    _w, page = _games(qapp, C())
    assert page.stutter.isChecked() and page.values()["stutter"] is True


@pytest.mark.parametrize("report,text", [
    ({"watched": True, "causes": [cause("Spike <b>1</b>: disk busy"), cause("Spike 2: CPU busy")], "more": 3},
     "Stutter causes (last play):\nSpike <b>1</b>: disk busy\nSpike 2: CPU busy\n(and 3 more spikes)"),
    ({"watched": True, "causes": [], "more": 0},
     "Stutter causes (last play):\nNo stutters in the last recorded play."),
    ({"watched": True, "causes": [cause("Spike 1: disk busy")], "more": 0, "unchecked_before": "19:05:00"},
     "Stutter causes (last play):\nSpike 1: disk busy\n"
     "Spikes before 19:05:00 weren't checked: Bass keeps the last 2 hours of samples."),
    ({"watched": True, "causes": [], "more": 0, "unchecked_before": "19:05:00"},
     "Stutter causes (last play):\nNo stutters in the part Bass checked.\n"
     "Spikes before 19:05:00 weren't checked: Bass keeps the last 2 hours of samples."),
    ({"watched": False, "causes": [], "more": 0}, ""),
    ({}, ""),
])
def test_games_stutter_causes_view(qapp, report, text):
    C = type("C", (Tune,), {"report": report})
    _w, page = _games(qapp, C())
    assert page.causes_view.text() == text and page.causes_view.isVisibleTo(page) == bool(text)
    assert page.causes_view.textFormat() == Qt.TextFormat.PlainText   # process names are not markup


def test_games_tune_and_report_errors_stay_quiet(qapp):
    class Broken(Tune):
        def tune_status(self): raise BassError("bass tune status failed")

        def game_report(self, appid): raise BassError("bass game report failed (exit 2)")
    _w, page = _games(qapp, Broken())
    assert page.status.text() == ""
    assert not page.tune_note.isVisibleTo(page) and not page.causes_view.isVisibleTo(page)


def test_games_stale_tune_or_report_reply_is_ignored(qapp, monkeypatch):
    from bass_cc.pages import games
    _w, page = _games(qapp, Tune())
    pending = []
    monkeypatch.setattr(games, "call_async", lambda fn, done, parent=None: pending.append(done))
    old = {"watched": True, "causes": [cause("old")], "more": 0}
    new = {"watched": True, "causes": [cause("new")], "more": 0}
    for load, first, second, shown in (
            (page._load_tune, {APPID: {**DONE, "text": "old"}}, {APPID: {**DONE, "text": "new"}},
             page.tune_note),
            (page._load_report, old, new, page.causes_view)):
        pending.clear()
        load(APPID)
        load(APPID)
        pending[1](second, None)
        pending[0](first, None)   # an earlier read that answers late
        assert shown.text().endswith("new")
        pending.clear()
        load(APPID)
        page.current = "570"      # the user picked another game meanwhile
        pending[0](first, None)
        assert shown.text().endswith("new")
        page.current = APPID


def test_games_reset_form_clears_stutter_and_tune(qapp):
    C = type("C", (Tune,), {"status": {APPID: RUNNING}, "profile": {"stutter": True},
                            "report": {"watched": True, "causes": [], "more": 0}})
    _w, page = _games(qapp, C())
    page._reset_form()
    assert not page.stutter.isChecked() and page.tune_btn.text() == "Find best settings"
    assert not page.tune_note.isVisibleTo(page) and not page.causes_view.isVisibleTo(page)


def saved(client):
    return [c[2] for c in client.calls if c[0] == "set"]


def save(qapp, page):
    page.save_btn.click()
    _wait(qapp, lambda: page._loaded and not page._busy and page.save_btn.isEnabled()
          and page.status.text() not in ("", "Loading..."))
    _wait(qapp, lambda: False, 0.1)


def test_games_save_sends_only_what_the_owner_changed_and_reloads(qapp):
    C = type("C", (Tune,), {"profile": {"ntsync": True, "fps_cap": "off"}})
    w, page = _games(qapp, C())
    w.client.profile = {"ntsync": False, "fps_cap": "auto"}   # tune kept settings meanwhile
    page.args.setText("-dx11")
    save(qapp, page)
    assert saved(w.client) == [{"args": "-dx11"}]
    assert page.status.text().startswith("Saved.")
    assert not page.ntsync.isChecked() and page.fps_cap.currentData() == "auto"   # the form reloaded
    page.measure_btn.click()   # and counts as saved
    _wait(qapp, lambda: any(c[0] == "arm" for c in w.client.calls))


def test_games_untouched_save_with_a_profile_sends_nothing(qapp):
    w, page = _games(qapp, Tune())
    w.client.profile = {"ntsync": False}
    save(qapp, page)
    assert saved(w.client) == [] and page.status.text() == "Nothing to save."
    assert not page.ntsync.isChecked()


def test_games_untouched_save_without_a_profile_sends_the_whole_form(qapp):
    w, page = _games(qapp, Tune(), row=1)   # Dota 2: no profile yet
    whole = page.values()
    save(qapp, page)
    assert saved(w.client) == [whole] and page.status.text().startswith("Saved.")


def test_games_failed_save_keeps_the_edits(qapp):
    class Broken(Tune):
        def set_game(self, appid, **values): raise BassError("no room")
    _w, page = _games(qapp, Broken())
    page.args.setText("-dx11")
    save(qapp, page)
    assert page.status.text() == "That did not work: no room" and page.args.text() == "-dx11"


def test_games_deleting_results_reads_the_report_again(qapp, monkeypatch):
    C = type("C", (Tune,), {"report": {"watched": True, "causes": [], "more": 0}})
    w, page = _games(qapp, C())
    assert page.causes_view.isVisibleTo(page)
    answer(monkeypatch, QMessageBox.StandardButton.Yes)
    w.client.report = {}   # the logs went with the results
    page.bench_clear_btn.show()
    page.bench_clear_btn.click()
    _wait(qapp, lambda: not page.causes_view.isVisibleTo(page))
    assert not page.causes_view.isVisibleTo(page)
