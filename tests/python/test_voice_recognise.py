"""bass-voice-recognise (packages/bass-cli/libexec): one Bass voice command.

The transcript -> command mapping and the end-of-speech detection are plain
Python and are tested here without Vosk; the Vosk path is tested with a fake
`vosk` module (the real model is not downloaded in tests: offline only).
"""

import importlib.machinery
import importlib.util
import io
import json
import math
import struct
import sys
import types
from pathlib import Path

import pytest

SCRIPT = Path(__file__).resolve().parents[2] / "packages" / "bass-cli" / "libexec" / "bass-voice-recognise"
RATE = 16000


def load():
    loader = importlib.machinery.SourceFileLoader("bass_voice_recognise", str(SCRIPT))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


@pytest.fixture
def r():
    return load()


def silence(seconds):
    return b"\0\0" * int(RATE * seconds)


def tone(seconds, dbfs=-20.0, hz=220.0):
    amp = 32767 * 10 ** (dbfs / 20) * math.sqrt(2)  # RMS at dbfs
    n = int(RATE * seconds)
    return struct.pack(f"<{n}h", *(int(max(-32768, min(32767, amp * math.sin(2 * math.pi * hz * i / RATE))))
                                   for i in range(n)))


def secs(audio: bytes) -> float:
    return len(audio) / 2 / RATE


# -- mapping ------------------------------------------------------------------------

@pytest.mark.parametrize("text,cmd", [
    ("bass goodnight", "goodnight"),
    ("bass kill frequency", "shutdown"),
    ("bass cancel", "cancel"),
    ("BASS  Goodnight ", "goodnight"),
    ("bass good night", "goodnight"),
    ("Bass  Good  Night", "goodnight"),
    ("good night", "none"),
    ("bass good", "none"),
    ("bass night", "none"),
    ("", "none"),
    ("[unk]", "none"),
    ("bass", "none"),
    ("goodnight", "none"),
    ("kill frequency", "none"),
    ("bass [unk]", "none"),
    ("[unk] bass kill frequency", "none"),
    ("bass kill frequency bass kill frequency", "none"),
    ("bass goodnight bass cancel", "none"),
])
def test_command_for(r, text, cmd):
    assert r.command_for(text) == cmd


def test_grammar_is_the_brief_plus_good_night_as_two_words(r):
    # ruling: the small English model may only know "good night" as two words
    assert r.GRAMMAR == ["bass goodnight", "bass good night", "bass kill frequency", "bass cancel", "[unk]"]
    # every grammar phrase but [unk] is a command; both spellings mean goodnight
    assert sorted(r.command_for(p) for p in r.GRAMMAR) == ["cancel", "goodnight", "goodnight", "none", "shutdown"]


def test_importing_the_script_does_not_import_vosk():
    sys.modules.pop("vosk", None)
    load()
    assert "vosk" not in sys.modules


def test_map_option_needs_no_vosk_and_no_audio(r, capsys):
    assert r.main(["--map", "bass cancel"], stdin=io.BytesIO(b"")) == 0
    assert capsys.readouterr().out == "cancel\n"


# -- end of speech --------------------------------------------------------------------

def test_stops_after_0_8_s_of_silence_once_speech_started(r):
    audio, why = r.capture(io.BytesIO(silence(0.5) + tone(1.0) + silence(3.0)))
    assert why == "silence"
    assert secs(audio) == pytest.approx(0.5 + 1.0 + 0.8, abs=0.06)


def test_stops_at_5_s_while_talking(r):
    audio, why = r.capture(io.BytesIO(tone(7.0)))
    assert why == "limit"
    assert secs(audio) == pytest.approx(5.0, abs=0.01)


def test_stops_at_5_s_when_nobody_speaks(r):
    audio, why = r.capture(io.BytesIO(silence(7.0)))
    assert why == "limit"
    assert secs(audio) == pytest.approx(5.0, abs=0.01)


def test_a_key_click_is_not_speech(r):
    # the tap on the keyboard (a few ms, loud) must not end listening early
    click = tone(0.03, dbfs=-6)
    audio, why = r.capture(io.BytesIO(click + silence(1.5) + tone(0.8) + silence(2.0)))
    assert why == "silence"
    assert secs(audio) == pytest.approx(0.03 + 1.5 + 0.8 + 0.8, abs=0.06)


def test_a_short_pause_between_words_does_not_end_listening(r):
    audio, why = r.capture(io.BytesIO(tone(0.5) + silence(0.5) + tone(0.6) + silence(2.0)))
    assert why == "silence"
    assert secs(audio) == pytest.approx(0.5 + 0.5 + 0.6 + 0.8, abs=0.06)


def test_quiet_room_noise_is_silence(r):
    audio, why = r.capture(io.BytesIO(tone(0.7, dbfs=-25) + tone(3.0, dbfs=-55)))
    assert why == "silence"
    assert secs(audio) == pytest.approx(0.7 + 0.8, abs=0.06)


def test_the_mic_going_away_ends_listening(r):
    audio, why = r.capture(io.BytesIO(tone(0.4)))
    assert why == "eof"
    assert secs(audio) == pytest.approx(0.4, abs=0.01)


def test_rms_dbfs(r):
    assert r.rms_dbfs(silence(0.1)) == -math.inf
    assert r.rms_dbfs(tone(0.1, dbfs=-20)) == pytest.approx(-20, abs=0.3)


# -- the Vosk path (fake vosk) ------------------------------------------------------------

class FakeVosk(types.ModuleType):
    def __init__(self, text, missing=()):
        super().__init__("vosk")
        self.calls = []
        fake = self

        class Model:
            def __init__(self, model_path=None, model_name=None, lang=None):
                fake.calls.append(("Model", model_path, model_name, lang))

            def vosk_model_find_word(self, w):
                return -1 if w in missing else 7

        class KaldiRecognizer:
            def __init__(self, model, rate, grammar):
                fake.calls.append(("KaldiRecognizer", rate, json.loads(grammar)))
                self.audio = b""

            def SetWords(self, on):
                pass

            def AcceptWaveform(self, data):
                self.audio += bytes(data)
                return False

            def FinalResult(self):
                fake.calls.append(("FinalResult", len(self.audio)))
                return json.dumps({"text": text})

        self.Model = Model
        self.KaldiRecognizer = KaldiRecognizer
        self.SetLogLevel = lambda level: fake.calls.append(("SetLogLevel", level))


@pytest.fixture
def model_dir(tmp_path, monkeypatch):
    for f in ("am/final.mdl", "conf/model.conf"):
        (tmp_path / f).parent.mkdir(parents=True, exist_ok=True)
        (tmp_path / f).write_bytes(b"")
    monkeypatch.setenv("BASS_VOICE_MODEL", str(tmp_path))
    return tmp_path


def run_main(r, monkeypatch, fake, audio):
    monkeypatch.setitem(sys.modules, "vosk", fake)
    out = io.StringIO()
    rc = r.main([], stdin=io.BytesIO(audio), stdout=out)
    return rc, out.getvalue()


def test_vosk_path_uses_the_installed_model_and_the_grammar(r, monkeypatch, model_dir):
    fake = FakeVosk("bass kill frequency")
    rc, out = run_main(r, monkeypatch, fake, silence(0.3) + tone(1.2) + silence(2.0))
    assert rc == 0 and out == "shutdown\n"
    # the model from disk, by path: never by name or language (those download)
    assert ("Model", str(model_dir), None, None) in fake.calls
    assert ("KaldiRecognizer", 16000, r.GRAMMAR) in fake.calls
    fed = next(c for c in fake.calls if c[0] == "FinalResult")[1]
    assert fed == pytest.approx(2 * RATE * (0.3 + 1.2 + 0.8), abs=2 * RATE * 0.06)
    assert ("SetLogLevel", -1) in fake.calls


@pytest.mark.parametrize("text,cmd", [("bass goodnight", "goodnight"), ("bass cancel", "cancel"),
                                      ("[unk]", "none"), ("", "none")])
def test_vosk_path_prints_the_command(r, monkeypatch, model_dir, text, cmd):
    rc, out = run_main(r, monkeypatch, FakeVosk(text), tone(1.0) + silence(1.0))
    assert rc == 0 and out == f"{cmd}\n"


def test_no_model_exits_3_before_listening(r, monkeypatch, tmp_path):
    monkeypatch.setenv("BASS_VOICE_MODEL", str(tmp_path / "missing"))
    monkeypatch.setitem(sys.modules, "vosk", FakeVosk("bass goodnight"))
    stdin = io.BytesIO(tone(1.0))
    out = io.StringIO()
    assert r.main([], stdin=stdin, stdout=out) == 3
    assert out.getvalue() == ""
    assert stdin.tell() == 0  # did not record


def test_no_vosk_exits_3(r, monkeypatch, model_dir):
    monkeypatch.setitem(sys.modules, "vosk", None)  # import vosk -> ImportError
    out = io.StringIO()
    assert r.main([], stdin=io.BytesIO(tone(1.0)), stdout=out) == 3
    assert out.getvalue() == ""


def test_a_broken_model_is_a_failure_not_a_command(r, monkeypatch, model_dir):
    fake = FakeVosk("bass kill frequency")

    def boom(*a, **k):
        raise Exception("Failed to create a model")
    fake.Model = boom
    rc, out = run_main(r, monkeypatch, fake, tone(1.0) + silence(1.0))
    assert rc == 1 and out == ""


def test_one_spelling_missing_from_the_model_is_not_reported(r, monkeypatch, model_dir, capsys):
    rc, out = run_main(r, monkeypatch, FakeVosk("bass good night", missing={"goodnight"}), tone(0.5) + silence(1.0))
    assert rc == 0 and out == "goodnight\n"
    assert capsys.readouterr().err == ""


@pytest.mark.parametrize("missing,command,words", [
    ({"goodnight", "good"}, "goodnight", ["goodnight", "good"]),
    ({"goodnight", "night"}, "goodnight", ["goodnight", "night"]),
    ({"frequency"}, "kill frequency", ["frequency"]),
    ({"cancel"}, "cancel", ["cancel"]),
])
def test_a_command_with_every_spelling_missing_is_reported(r, monkeypatch, model_dir, capsys,
                                                          missing, command, words):
    rc, _out = run_main(r, monkeypatch, FakeVosk("[unk]", missing=missing), tone(0.5) + silence(1.0))
    assert rc == 0
    err = capsys.readouterr().err
    assert command in err
    for w in words:
        assert w in err
    assert err.count("\n") == 1  # one line, for that command only


def test_bad_arguments(r):
    assert r.main(["--nope"], stdin=io.BytesIO(b""), stdout=io.StringIO()) == 2


# -- the mic is let go as soon as listening ends --------------------------------------

FAKE_VOSK_BLOCKING = '''
import json, os, time
def SetLogLevel(level): pass
class Model:
    def __init__(self, model_path=None, model_name=None, lang=None): pass
class KaldiRecognizer:
    def __init__(self, model, rate, grammar): pass
    def AcceptWaveform(self, data): return False
    def FinalResult(self):
        # recognition "takes" until the test says so
        release = os.environ["FAKE_VOSK_RELEASE"]
        for _ in range(200):
            if os.path.exists(release):
                break
            time.sleep(0.05)
        return json.dumps({"text": "bass good night"})
'''


def test_stdin_is_closed_before_recognition_so_parec_stops(tmp_path, model_dir):
    import os
    import subprocess
    import time
    (tmp_path / "py" / "vosk").mkdir(parents=True)
    (tmp_path / "py" / "vosk" / "__init__.py").write_text(FAKE_VOSK_BLOCKING)
    release = tmp_path / "release"
    env = dict(os.environ, PYTHONPATH=str(tmp_path / "py"), FAKE_VOSK_RELEASE=str(release),
               BASS_VOICE_MODEL=str(model_dir))
    p = subprocess.Popen([sys.executable, str(SCRIPT)], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=subprocess.PIPE, env=env)
    try:
        os.set_blocking(p.stdin.fileno(), False)
        data = tone(0.5) + silence(1.0)
        pos, broken, deadline = 0, False, time.monotonic() + 5
        while time.monotonic() < deadline:  # like parec: keep writing audio
            try:
                pos += os.write(p.stdin.fileno(), data[pos:pos + 3200] or silence(0.1))
                pos = min(pos, len(data))
            except BlockingIOError:
                time.sleep(0.01)
            except BrokenPipeError:
                broken = True
                break
        assert broken, "the recogniser kept the pipe open: parec would keep the mic"
        assert p.poll() is None  # ... while recognition is still running
        release.write_text("")
        out, err = p.communicate(timeout=10)
        assert p.returncode == 0, err
        assert out == b"goodnight\n"
    finally:
        try:
            p.stdin.close()
        except BrokenPipeError:
            pass
        if p.poll() is None:
            p.kill()
            p.wait()
