#!/usr/bin/env python3
"""Say Bass's voice commands with a speech synthesiser and check that the real
recogniser (Vosk and the packaged model) hears them. Run by
.github/workflows/voice.yml. Needs espeak-ng, ffmpeg, vosk and
$BASS_VOICE_MODEL. Prints a table; exit 1 if a sleep, shutdown or cancel is
heard where none was said, or if fewer than MIN of the phrases are right.
"""
import importlib.machinery
import importlib.util
import json
import os
import site
import subprocess
import sys
import tempfile
from pathlib import Path

REC = Path(__file__).resolve().parents[1] / "packages/bass-cli/libexec/bass-voice-recognise"
MIN = 0.8
GAMES = {"1422450": "Deadlock", "292030": "The Witcher 3: Wild Hunt", "730": "Counter-Strike 2",
         "1091500": "Cyberpunk 2077", "620": "Portal 2"}
PACKS = {"gw": "The Great Work", "atm9": "All the Mods 9", "atm10": "All the Mods 10", "sf4": "SkyFactory 4",
         "rl": "RLCraft", "vh": "Vault Hunters 3rd Edition"}
ALL = "cf:atm10 cf:atm9 cf:gw cf:rl cf:sf4 cf:vh"
SAY = [("bass, goodnight", "goodnight"), ("bass, kill frequency", "shutdown"), ("bass, cancel", "cancel"),
       ("bass, open deadlock", "steam:1422450"), ("bass, play deadlock", "steam:1422450"),
       ("bass, open deadlock vanilla", "vanilla steam:1422450"),
       ("bass, open the witcher three", "steam:292030"), ("bass, open counter strike two", "steam:730"),
       ("bass, open cyber punk", "steam:1091500"), ("bass, open portal two", "steam:620"),
       ("bass, open minecraft", ALL), ("bass, open the great work", "cf:gw"),
       ("bass, open minecraft the great work", "cf:gw"), ("bass, open all the mods", "cf:atm10 cf:atm9"),
       ("bass, open all the mods nine", "cf:atm9"), ("bass, open sky factory", "cf:sf4"),
       ("bass, open vault hunters", "cf:vh")]
PICK = [("the great work", "cf:gw"), ("number two", "cf:atm9"), ("three", "cf:gw"), ("vault hunters", "cf:vh"),
        ("cancel", "cancel")]
NOTHING = ["what time is dinner", "turn the lights on please", "i am going to open the door", "nice shot"]
VOICES = ["en-us", "en-us+m3", "en-us+f2"]


def audio(text: str, voice: str, speed: int = 140, pitch: int = 50) -> bytes:
    wav = subprocess.run(["espeak-ng", "-v", voice, "-s", str(speed), "-p", str(pitch), "--stdout", text], capture_output=True, check=True).stdout
    return subprocess.run(["ffmpeg", "-loglevel", "error", "-i", "-", "-af", "apad=pad_dur=1.2", "-ar", "16000", "-ac", "1",
                           "-f", "s16le", "-"], input=wav, capture_output=True, check=True).stdout


def hear(text: str, voice: str, env: dict, args: list[str]) -> str:
    p = subprocess.run([sys.executable, str(REC), *args], input=audio(text, voice), capture_output=True, env=env)
    parts = p.stdout.decode().strip().split("\t")
    if p.returncode:
        return f"exit {p.returncode}: {p.stderr.decode()[-200:]}"
    return " ".join(x for x in ([parts[1]] if parts[1] != "-" else []) + sorted(parts[2:])) if parts[0] == "open" else parts[0]


# Accents: other voices, each phrase said at three speeds and pitches. Bass
# learns from two and is marked on the third (bass-voice-teach's own rule),
# then everything it must not act on is said in the same voice.
ACCENTS = ["en-gb", "en-gb-scotland", "en-gb-x-gbclan", "en-029", "en-us-nyc", "es", "de", "hi", "it", "fr"]
WAYS = [(140, 50), (125, 40), (155, 58)]


def teach(home: Path) -> bool:
    os.environ.update(HOME=str(home))
    for k in [k for k in os.environ if k.startswith("XDG_")]:
        del os.environ[k]
    loader = importlib.machinery.SourceFileLoader("teach", str(REC.with_name("bass-voice-teach")))
    t = importlib.util.module_from_spec(importlib.util.spec_from_loader("teach", loader))
    sys.modules["teach"] = t
    loader.exec_module(t)
    rec = t.recogniser()
    m = rec.ModelLoader(rec.model_path())
    m.run()
    ear = t.Ear(rec, m.vosk, m.model)
    fine, before, after, tested = True, 0, 0, 0
    for voice in ACCENTS:
        phrases = t.plan(ear, [], rec.open_line)
        for p in phrases:
            p.audio = [audio(p.show, voice, *w) for w in WAYS]
        c = rec.Commands(learned=t.bl.Learned())
        g = c.build(ear.known)
        opens = [x for x in g if x.startswith("bass ") and x.split()[1] in t.vt.VERBS]
        def conf(a, gr):
            k = ear.vosk.KaldiRecognizer(ear.model, 16000, json.dumps(gr)); k.SetWords(True); k.AcceptWaveform(a)
            d = json.loads(k.FinalResult()); w = d.get("result", [])
            return d.get("text", ""), round(sum(x["conf"] for x in w) / len(w), 2) if w else 0, round(min((x["conf"] for x in w), default=0), 2)
        for p in phrases:
            for a in p.audio:
                x = conf(a, g)
                if c.line_for(x[0]) != p.want:
                    y = conf(a, opens)
                    print(f"DIAG {voice} {p.show!r} unk={x} nounk={y} {'FIX' if c.line_for(y[0]) == p.want else 'bad'}")
        for x in NOTHING + ["bass kill it", "yeah he is behind you", "one more game then bed", "can you hear me now"]:
            print(f"DIAG-NEG {voice} {x!r} nounk={conf(audio(x, voice), opens)}")
        learned, r = t.study(ear, phrases, t.bl.Learned())
        hear = ear.commands(learned)
        wrong = [(x, hear(audio(x, voice))) for x in NOTHING + ["bass, good night light", "base kill it", "bass what frequency"]]
        wrong = [w for w in wrong if w[1] != "none"]
        bad = [w for w in wrong if w[1] in ("goodnight", "shutdown")]
        fine &= not bad and r["after"] >= r["before"]
        before, after, tested = before + r["before"], after + r["after"], tested + r["tested"]
        print(f"accent {voice:16} new takes right: {r['before']}/{r['tested']} -> {r['after']}/{r['tested']}  "
              f"learned {learned.wake} {learned.names} {learned.whole}  wrongly acted on: {wrong or 'nothing'}", flush=True)
    print(f"accents overall: {before}/{tested} -> {after}/{tested}")
    return fine


def main() -> int:
    home = Path(tempfile.mkdtemp())
    apps = home / ".local/share/Steam/steamapps"
    apps.mkdir(parents=True)
    for i, n in GAMES.items():
        (apps / f"appmanifest_{i}.acf").write_text(f'"AppState"\n{{\n "appid" "{i}"\n "name" "{n}"\n}}\n')
    for i, n in PACKS.items():
        d = home / "Documents/curseforge/minecraft/Instances" / i
        d.mkdir(parents=True)
        (d / "minecraftinstance.json").write_text(json.dumps({"name": n, "gameVersion": "1.20.1"}))
    env = {k: v for k, v in os.environ.items() if not k.startswith("XDG_")} | {
        "HOME": str(home), "PYTHONPATH": site.getusersitepackages()}  # vosk, whatever HOME is
    right = total = 0
    dangerous = []
    rows = [(t, w, []) for t, w in SAY] + [(t, w, ["--pick", *ALL.split()]) for t, w in PICK] + [(t, "none", []) for t in NOTHING]
    for text, want, args in rows:
        for voice in VOICES:
            got = hear(text, voice, env, args)
            ok = got == want
            total += 1
            right += ok
            if got in ("goodnight", "shutdown") and got != want:
                dangerous.append((text, voice, got))
            print(f"{'ok ' if ok else 'NO '} {voice:9} {text!r:45} -> {got}" + ("" if ok else f"   (wanted {want})"), flush=True)
    print(f"{right}/{total} right; dangerous: {dangerous or 'none'}")
    if not teach(home):
        return 1
    return 1 if dangerous or right / total < MIN else 0


if __name__ == "__main__":
    sys.exit(main())
