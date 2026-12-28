"""bass voice teach: what is learned, and what never is."""
import importlib.machinery
import importlib.util
import json
import sys
from pathlib import Path

import pytest

LIBEXEC = Path(__file__).resolve().parents[2] / "packages/bass-cli/libexec"
sys.path.insert(0, str(LIBEXEC))
import bass_voice_learn as bl  # noqa: E402

TABLE = {"dead lock": ["steam:1422450"], "minecraft": ["cf:a", "cf:b"], "portal": ["steam:400"]}


def load(name, file):
    loader = importlib.machinery.SourceFileLoader(name, str(LIBEXEC / file))
    m = importlib.util.module_from_spec(importlib.util.spec_from_loader(name, loader))
    sys.modules[name] = m
    loader.exec_module(m)
    return m


@pytest.fixture
def home(tmp_path, monkeypatch):
    for v in ("XDG_DATA_HOME", "XDG_CACHE_HOME", "BASS_ROOT"):
        monkeypatch.delenv(v, raising=False)
    monkeypatch.setenv("HOME", str(tmp_path))
    d = tmp_path / ".local/share/Steam/steamapps"
    d.mkdir(parents=True)
    (d / "appmanifest_1422450.acf").write_text('"AppState"\n{\n "appid" "1422450"\n "name" "Deadlock"\n}\n')
    (d / "appmanifest_400.acf").write_text('"AppState"\n{\n "appid" "400"\n "name" "Portal"\n "LastPlayed" "5"\n}\n')
    return tmp_path


def ids(text, learned):
    found = bl.vt.heard_open(text, bl.add(TABLE, learned))
    return found[0] if found else None


def test_the_same_mishearing_opens_the_right_thing_next_time():
    got = bl.learn([("bass open portal luck", "dead lock"), ("bass play the craft", "minecraft")], TABLE)
    assert got == {"portal luck": "dead lock", "the craft": "minecraft"}
    assert ids("bass open portal luck", got) == ["steam:1422450"]
    assert ids("bass launch portal luck", got) == ["steam:1422450"]
    assert ids("bass open the craft", got) == ["cf:a", "cf:b"]


@pytest.mark.parametrize("heard", ["bass kill frequency", "bass open good night", "bass open cancel", "goodnight",
                                   "bass open [unk]", "bass open portal [unk]", "[unk] open portal luck", "", "bass open"])
def test_nothing_near_sleep_or_shutdown_and_nothing_vague_is_learned(heard):
    assert bl.learn([(heard, "dead lock")], TABLE) == {}


def test_a_file_edited_by_hand_cannot_loosen_shutdown(home):
    bl.path().parent.mkdir(parents=True)
    bl.path().write_text(json.dumps({"names": {"kill frequency": "portal", "the look": "portal", "x": 3}}))
    assert bl.load() == {"the look": "portal"}
    for broken in ("[]", "{", '{"names": []}'):
        bl.path().write_text(broken)
        assert bl.load() == {}
    c = load("rec_t", "bass-voice-recognise").Commands(learned={"the look": "portal"})
    c.build(lambda w: True)
    for text in ("base kill frequency", "bass kill it", "bass open kill frequency", "bass goodnight portal"):
        assert c.line_for(text) not in ("goodnight", "shutdown")
    assert c.line_for("bass kill frequency") == "shutdown"


def test_a_real_name_is_never_taken_over_even_one_installed_later():
    assert bl.learn([("bass open portal", "dead lock")], TABLE) == {}
    assert ids("bass open portal", {"portal": "dead lock"}) == ["steam:400"]
    assert bl.add(TABLE | {"sky": ["cf:s"]}, {"sky": "portal"})["sky"] == ["cf:s"]


def test_saved_and_merged(home):
    bl.save({"dead luck": "dead lock"})
    assert bl.load() == {"dead luck": "dead lock"}
    many = {f"name {i}": "portal" for i in range(200)}
    assert len(bl.merged(bl.load(), many)) == bl.MAX_KEPT


class FakeEar:
    """An accent: each clip is the words the command model lands on."""

    def __init__(self, rec):
        self.rec, self.known = rec, lambda w: w in "bass open dead lock luck portal kill frequency goodnight the".split()

    def commands(self, learned):
        c = self.rec.Commands(learned=learned)
        c.build(self.known)
        return lambda audio: (c.line_for(audio.decode()), audio.decode())


def test_marked_on_the_take_it_did_not_learn_from(home):
    teach = load("teach_t", "bass-voice-teach")
    rec = teach.recogniser()
    ear = FakeEar(rec)
    phrases = teach.plan(ear, [], rec.open_line)
    assert [p.show for p in phrases] == ["Bass, goodnight", "Bass, kill frequency", "Bass, open Deadlock", "Bass, open Portal"]
    say = {"Bass, goodnight": ["bass goodnight"] * 3, "Bass, kill frequency": ["bass kill the"] * 3,
           "Bass, open Deadlock": ["bass open the luck"] * 3,
           "Bass, open Portal": ["bass open portal", "bass open portal", "bass open luck luck"]}
    for p in phrases:
        p.audio = [bytes(a, "ascii") for a in say[p.show]]
    learned, r = teach.study(ear, phrases, {})
    assert (r["before"], r["after"], r["tested"]) == (1, 2, 4)  # Portal's third take was new to it: no credit
    assert [x["ok"] for x in r["rows"]] == [True, False, True, False]
    assert learned == {"the luck": "dead lock", "luck luck": "portal"}


def test_what_breaks_a_right_take_is_dropped(home):
    teach = load("teach_t2", "bass-voice-teach")

    class Ear:
        def commands(self, learned):
            return lambda a: ("bad" if "x y" in learned else "good", "")
    p = teach.Phrase("x", "good", "portal")
    assert teach.better(Ear(), {}, {"x y": "portal", "dead luck": "dead lock"}, [(p, b"")]) == {"dead luck": "dead lock"}


def test_the_window_follows_the_engine(home, tmp_path):
    pytest.importorskip("PySide6")
    from PySide6.QtTest import QTest
    from PySide6.QtWidgets import QApplication
    app = QApplication.instance() or QApplication([])
    from bass_cc.voiceteach import TeachWindow
    engine = tmp_path / "engine"
    engine.write_text("""#!/bin/sh
echo '{"plan": [["Bass, open <Deadlock>", "name"]], "takes": 3}'
for t in 1 2 3; do echo "{\\"say\\": \\"Bass, open <Deadlock>\\", \\"n\\": 0, \\"take\\": $t}"; echo "{\\"take_done\\": 0, \\"take\\": $t, \\"result\\": \\"missed\\"}"; done
echo '{"working": true}'
echo '{"done": {"rows": [{"phrase": "Bass, open <Deadlock>", "before": 0, "takes": 3, "ok": true, "fixed": false}], "before": 0, "after": 1, "tested": 1, "learned": 2}}'
""")
    engine.chmod(0o755)
    w = TeachWindow([str(engine), "run"])
    w.show()
    app.processEvents()
    assert w.proc.state() == w.proc.ProcessState.NotRunning  # nothing before Start
    w.main.click()
    for _ in range(50):
        QTest.qWait(50)
        if w.finished_ok:
            break
    assert w.finished_ok and "0 of 1 right before, 1 of 1 now" in w.detail.text() and "&lt;Deadlock&gt;" in w.rows.text()
    w.other.click()
    assert not w.isVisible()
