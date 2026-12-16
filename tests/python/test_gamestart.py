"""The game-start window (bass_cc.gamestart, /usr/bin/bass-game-start).

bass-game runs it on a game's first start through Bass. Contract: exit 0 =
play; stdout = one KEY=VALUE line per setting shown (applied by bass-game to
this launch); Remember also writes them with `bass game set`.
"""

import io
import json
from pathlib import Path

import pytest

pytest.importorskip("PySide6")

from PySide6.QtCore import Qt
from PySide6.QtGui import QIcon
from PySide6.QtTest import QTest
from PySide6.QtWidgets import QAbstractButton, QApplication, QComboBox, QLineEdit, QSlider, QSpinBox

from bass_cc.client import BassClient, BassError

ICONS = Path(__file__).resolve().parents[2] / "packages" / "bass-branding" / "icons"


@pytest.fixture(scope="module")
def qapp():
    return QApplication.instance() or QApplication([])


def fake(table):
    calls = []

    def run(argv):
        calls.append(argv)
        return table.get(tuple(argv), (0, ""))
    run.calls = calls
    return run


def show_json(appid, name, competitive, **kw):
    d = {"appid": appid, "name": name, "args": "", "ultrawide": "off", "mangohud": "0", "boost": "1",
         "surround": "1", "sound": "auto", "framegen": "0", "framegen_mult": "2", "dlss": "0",
         "fps_cap": "off", "proton": "", "competitive": competitive}
    d.update(kw)
    return json.dumps(d)


def client_for(appid="1422450", name="Deadlock", competitive=True, **kw):
    run = fake({("bass", "game", "show", appid, "--json"): (0, show_json(appid, name, competitive, **kw))})
    return BassClient(run), run


def sets(run):
    return [c for c in run.calls if c[:3] == ["bass", "game", "set"]]


def window(qapp, appid="1422450", name="Deadlock", competitive=True, seconds=10, **kw):
    from bass_cc.gamestart import GameStartWindow
    c, run = client_for(appid, name, competitive, **kw)
    w = GameStartWindow(c, c.game(appid), seconds=seconds)
    return w, run


def lines(text):
    return dict(ln.split("=", 1) for ln in text.splitlines() if ln)


# -- client ----------------------------------------------------------------------

def test_client_reads_sound_keys_and_competitive_and_sets_them():
    c, run = client_for("730", "Counter-Strike 2", True, surround="0", sound="full")
    p = c.game("730")
    assert p.surround is False and p.sound == "full" and p.competitive is True
    c2, _ = client_for("292030", "The Witcher 3", False)
    p2 = c2.game("292030")
    assert p2.surround is True and p2.sound == "auto" and p2.competitive is False
    c.set_game("730", surround=True, sound="competitive")
    assert ["bass", "game", "set", "730", "surround=1", "sound=competitive"] in run.calls


# -- what the window shows ------------------------------------------------------------

def _controls(w):
    """Every interactive widget in the window, by its visible text."""
    out = []
    for b in w.findChildren(QAbstractButton):
        if b.isVisibleTo(w):
            out.append(b.text())
    for cls in (QComboBox, QLineEdit, QSlider, QSpinBox):
        assert not [x for x in w.findChildren(cls) if x.isVisibleTo(w)], cls
    return sorted(out)


def test_window_shows_exactly_the_decided_controls(qapp):
    w, _ = window(qapp, "292030", "The Witcher 3", False)
    assert w.title.text() == "The Witcher 3"
    assert w.surround.text() == "7.1 surround" and w.competitive.text() == "Competitive tuning"
    assert w.mangohud.text() == "FPS overlay" and w.framegen.text() == "Frame generation"
    assert w.fps_cap.options() == [("Off", "off"), ("Auto", "auto")]
    assert w.ultrawide.options() == [("Off", "off"), ("Centered", "center"), ("Stretch", "stretch"),
                                     ("Native", "native")]
    assert w.remember.text() == "Remember for this game" and w.remember.isChecked()
    assert w.play.text() == "Play" and w.play.isDefault()
    assert _controls(w) == sorted(["7.1 surround", "Competitive tuning", "FPS overlay", "Frame generation",
                                   "Off", "Auto", "Off", "Centered", "Stretch", "Native",
                                   "Remember for this game", "Play"])
    assert w.framegen_note.isVisibleTo(w) and "anti-cheat" in w.framegen_note.text()
    assert w.sound_head.text().lower() == "sound" and w.play_head.text().lower() == "play"


def test_frame_generation_is_never_offered_for_a_competitive_game(qapp):
    w, _ = window(qapp, "1422450", "Deadlock", True)
    assert w.framegen is None and w.framegen_note is None
    assert "Frame generation" not in _controls(w)
    assert "FRAMEGEN" not in w.values()
    # even a profile that says FRAMEGEN=1 does not bring the switch back
    w2, _ = window(qapp, "1422450", "Deadlock", True, framegen="1")
    assert w2.framegen is None and "FRAMEGEN" not in w2.values()


def test_competitive_switch_is_preset_from_auto(qapp):
    assert window(qapp, "1422450", "Deadlock", True)[0].competitive.isChecked()
    assert not window(qapp, "292030", "The Witcher 3", False)[0].competitive.isChecked()
    assert window(qapp, "292030", "The Witcher 3", False, sound="competitive")[0].competitive.isChecked()
    assert not window(qapp, "730", "Counter-Strike 2", True, sound="full")[0].competitive.isChecked()
    w, _ = window(qapp, "1422450", "Deadlock", True)
    assert w.surround.isChecked()
    assert w.tag.text() == "Competitive"
    w.competitive.click()
    assert w.tag.text() == "Full sound"


def test_7_1_off_is_stereo_and_greys_out_competitive_tuning(qapp):
    w, _ = window(qapp, "1422450", "Deadlock", True, surround="0")
    assert not w.surround.isChecked() and not w.competitive.isEnabled()
    assert w.tag.text() == "Stereo"
    w.surround.click()
    assert w.competitive.isEnabled() and w.tag.text() == "Competitive"


def test_sound_value_stays_auto_unless_the_owner_flips_it(qapp):
    w, _ = window(qapp, "1422450", "Deadlock", True)
    assert w.values()["SOUND"] == "auto"
    w.competitive.click()
    assert w.values()["SOUND"] == "full"
    w.competitive.click()
    assert w.values()["SOUND"] == "auto"
    w2, _ = window(qapp, "292030", "The Witcher 3", False)
    w2.competitive.click()
    assert w2.values()["SOUND"] == "competitive"
    # an explicit choice in a Bass default profile is kept as it is
    w3, _ = window(qapp, "730", "Counter-Strike 2", True, sound="competitive")
    assert w3.values()["SOUND"] == "competitive"


def test_values_follow_the_profile_defaults(qapp):
    w, _ = window(qapp, "1422450", "Deadlock", True, fps_cap="auto")
    assert w.values() == {"SURROUND": "1", "SOUND": "auto", "MANGOHUD": "0", "FPS_CAP": "auto", "ULTRAWIDE": "off"}
    w2, _ = window(qapp, "292030", "The Witcher 3", False, mangohud="1", ultrawide="stretch")
    assert w2.values() == {"SURROUND": "1", "SOUND": "auto", "MANGOHUD": "1", "FPS_CAP": "off",
                           "ULTRAWIDE": "stretch", "FRAMEGEN": "0"}


def test_a_custom_fps_cap_from_a_bass_default_is_kept(qapp):
    w, _ = window(qapp, "292030", "The Witcher 3", False, fps_cap="141")
    assert w.fps_cap.options()[-1] == ("141", "141")
    assert w.values()["FPS_CAP"] == "141"


def test_window_uses_the_bass_game_icon(qapp):
    from bass_cc import gamestart
    assert gamestart.ICON == "bass-game"
    old = QIcon.fallbackSearchPaths()
    QIcon.setFallbackSearchPaths([str(ICONS)])
    try:
        w, _ = window(qapp)
        assert not w.windowIcon().isNull()
    finally:
        QIcon.setFallbackSearchPaths(old)
    assert w.windowTitle() == "Deadlock - Bass"


# -- countdown ------------------------------------------------------------------------

def test_countdown_is_visible_and_counts_down(qapp):
    w, _ = window(qapp, seconds=10)
    assert w.countdown.text() == "Starting in 10…"
    w._tick()
    assert w.countdown.text() == "Starting in 9…"


@pytest.mark.parametrize("touch", ["switch", "segment", "remember", "press"])
def test_touching_any_control_stops_the_countdown(qapp, touch):
    w, _ = window(qapp, "292030", "The Witcher 3", False, seconds=10)
    w.show()
    if touch == "switch":
        w.mangohud.click()
    elif touch == "segment":
        w.ultrawide.buttons()[1].click()
    elif touch == "remember":
        w.remember.click()
    else:  # a press that changes nothing yet (the owner is about to choose)
        QTest.mousePress(w.fps_cap.buttons()[0], Qt.LeftButton)
        QTest.mouseRelease(w.fps_cap.buttons()[0], Qt.LeftButton)
    assert not w.timer.isActive()
    assert "Starting" not in w.countdown.text()
    for _ in range(12):
        w._tick()
    assert w.outcome is None and w.isVisible()
    w.play.click()
    assert w.outcome == "play"


def test_timeout_plays_with_the_defaults_and_writes_nothing(qapp):
    from bass_cc.gamestart import run
    c, calls = client_for("1422450", "Deadlock", True, fps_cap="auto")
    out = io.StringIO()
    assert run("1422450", client=c, out=out, seconds=1) == 0
    assert sets(calls) == []
    assert lines(out.getvalue()) == {"SURROUND": "1", "SOUND": "auto", "MANGOHUD": "0", "FPS_CAP": "auto",
                                     "ULTRAWIDE": "off"}


# -- Play, Remember, close -----------------------------------------------------------

def test_remember_writes_the_profile_through_bass_game_set(qapp):
    w, run = window(qapp, "292030", "The Witcher 3", False)
    w.surround.click()          # 7.1 off
    w.mangohud.click()          # overlay on
    w.fps_cap.buttons()[1].click()
    w.ultrawide.buttons()[1].click()
    w.framegen.click()
    w.play.click()
    assert w.outcome == "play"
    assert sets(run) == [["bass", "game", "set", "292030", "surround=0", "sound=auto", "mangohud=1",
                          "fps_cap=auto", "ultrawide=center", "framegen=1"]]


def test_remember_on_a_competitive_game_never_writes_frame_generation(qapp):
    w, run = window(qapp)
    w.play.click()
    assert sets(run) == [["bass", "game", "set", "1422450", "surround=1", "sound=auto", "mangohud=0",
                          "fps_cap=off", "ultrawide=off"]]


def test_unticked_remember_plays_these_choices_for_this_launch_only(qapp):
    from bass_cc.gamestart import run as run_window
    c, calls = client_for("1422450", "Deadlock", True)
    out = io.StringIO()

    def choose(w):
        w.remember.click()
        w.competitive.click()
        w.mangohud.click()
        w.play.click()
    assert run_window("1422450", client=c, out=out, on_show=choose) == 0
    assert sets(calls) == []
    assert lines(out.getvalue()) == {"SURROUND": "1", "SOUND": "full", "MANGOHUD": "1", "FPS_CAP": "off",
                                     "ULTRAWIDE": "off"}


@pytest.mark.parametrize("how", ["close", "escape"])
def test_closing_the_window_plays_with_what_is_shown(qapp, how):
    w, run = window(qapp)
    w.show()
    w.mangohud.click()
    if how == "close":
        w.close()
    else:
        QTest.keyClick(w, Qt.Key_Escape)
    assert w.outcome == "play"
    assert sets(run) and "mangohud=1" in sets(run)[0]


def test_enter_plays(qapp):
    w, run = window(qapp, "292030", "The Witcher 3", False)
    w.show()
    w.ultrawide.buttons()[2].setFocus()
    QTest.keyClick(w, Qt.Key_Return)
    assert w.outcome == "play"
    assert w.values()["ULTRAWIDE"] == "off"  # Enter on a segment plays, it does not pick it


def test_a_failing_remember_still_plays(qapp):
    from bass_cc.gamestart import GameStartWindow
    c, _ = client_for()

    def boom(*a, **k):
        raise BassError("disk full")
    c.set_game = boom
    w = GameStartWindow(c, c.game("1422450"))
    w.play.click()
    assert w.outcome == "play"


def test_main_exit_codes_never_block_the_game(qapp, monkeypatch):
    from bass_cc import gamestart
    assert gamestart.main(["bass-game-start"]) == 2
    assert gamestart.main(["bass-game-start", "../x"]) == 2
    c = BassClient(fake({("bass", "game", "show", "570", "--json"): (1, "")}))
    out = io.StringIO()
    assert gamestart.run("570", client=c, out=out) == 1   # bass-game then plays with defaults
    assert out.getvalue() == ""


def test_a_long_game_name_is_shortened_with_the_full_name_as_tooltip(qapp):
    name = "Warhammer 40,000: Space Marine 2 - Ultra Definitive Edition"
    w, _ = window(qapp, "2183900", name, False)
    assert w.title.text().endswith("…") and w.title.toolTip() == name
    assert w.windowTitle() == f"{name} - Bass"
