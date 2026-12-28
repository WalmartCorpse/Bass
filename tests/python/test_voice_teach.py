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
    found = bl.understand(text, bl.add_names(TABLE, learned), learned)
    return found[0] if found else None


def test_one_taught_phrase_helps_the_others():
    got = bl.learn([("base open dead luck", "dead lock")], TABLE)
    assert got.wake == ["base"] and got.names == {"dead luck": "dead lock"}
    assert ids("base open dead luck", got) == ["steam:1422450"]
    assert ids("base play portal", got) == ["steam:400"]
    assert ids("bass open dead luck", got) == ["steam:1422450"]


def test_a_sentence_with_no_clear_verb_is_kept_whole():
    got = bl.learn([("base oh pen mine craft", "minecraft")], TABLE)
    assert got.whole and ids("base oh pen mine craft", got) == ["cf:a", "cf:b"]


@pytest.mark.parametrize("heard", ["bass kill frequency", "base open good night", "pace goodnight", "bass open cancel",
                                   "[unk] open dead", ""])
def test_nothing_near_sleep_or_shutdown_is_ever_learned(heard):
    assert not bl.learn([(heard, "dead lock")], TABLE)


def test_a_file_edited_by_hand_cannot_loosen_shutdown(home):
    bl.path().parent.mkdir(parents=True)
    bl.path().write_text(json.dumps({"wake": ["base", "kill"], "names": {"kill frequency": "portal"}, "whole": "x"}))
    assert not bl.load() or bl.load().names == {}
    rec = load("rec_t", "bass-voice-recognise")
    c = rec.Commands(learned=bl.Learned(wake=["base"]))
    c.build(lambda w: True)
    assert c.line_for("base kill frequency") == "none" and c.line_for("base goodnight") == "none"
    assert c.line_for("bass kill frequency") == "shutdown"


def test_a_real_name_is_never_taken_over():
    got = bl.learn([("bass open portal", "dead lock")], TABLE)
    assert got.names == {} and ids("bass open portal", bl.Learned(names={"portal": "dead lock"})) == ["steam:400"]


def test_saved_and_merged(home):
    a = bl.Learned(["base"], {"dead luck": "dead lock"})
    bl.save(a)
    assert bl.load() == a
    assert bl.load().merged(bl.Learned(["pace"], {"dead look": "dead lock"})).names.keys() == {"dead luck", "dead look"}
    many = bl.Learned(names={f"name {i}": "portal" for i in range(200)})
    assert len(a.merged(many).names) == bl.MAX_EACH


class FakeEar:
    """An accent: each clip is (what the open model hears). The command model
    hears it only if the grammar has it."""

    def __init__(self, rec):
        self.rec, self.known = rec, lambda w: w in "bass base open dead lock luck look portal kill frequency goodnight".split()

    def freely(self, audio):
        return audio.decode()

    def commands(self, learned):
        c = self.rec.Commands(learned=learned)
        grammar = set(c.build(self.known))
        table = c.table

        def hear(audio):
            t = audio.decode()
            ws = t.split()
            can = t in grammar or (ws[0] in ["bass", *learned.wake] and ws[1] == "open" and " ".join(ws[2:]) in table)
            return c.line_for(t if can else "[unk]")
        return hear


def test_marked_on_the_take_it_did_not_learn_from(home):
    teach = load("teach_t", "bass-voice-teach")
    rec = teach.recogniser()
    ear = FakeEar(rec)
    phrases = teach.plan(ear, [], rec.open_line)
    assert [p.show for p in phrases] == ["Bass, goodnight", "Bass, kill frequency", "Bass, open Deadlock", "Bass, open Portal"]
    say = {"Bass, goodnight": [b"bass goodnight"] * 3, "Bass, kill frequency": [b"base kill frequency"] * 3,
           "Bass, open Deadlock": [b"base open dead luck"] * 3,
           "Bass, open Portal": [b"bass open portal", b"bass open portal", b"base open portal"]}
    for p in phrases:
        p.audio = [bytes(a) for a in say[p.show]]
    learned, r = teach.study(ear, phrases, bl.Learned())
    assert (r["before"], r["after"], r["tested"]) == (1, 3, 4)
    assert [x["ok"] for x in r["rows"]] == [True, False, True, True]
    assert learned.wake == ["base"] and "frequency" not in str(learned)


def test_what_breaks_a_right_take_is_dropped(home):
    teach = load("teach_t2", "bass-voice-teach")

    class Ear:
        def commands(self, learned):
            return lambda a: "bad" if "base" in learned.wake else "good"
    p = teach.Phrase("x", "good", "portal")
    new = bl.Learned(["base"], {"dead luck": "dead lock"})
    assert teach.better(Ear(), bl.Learned(), new, [(p, b"")]) == bl.Learned([], {"dead luck": "dead lock"})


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
