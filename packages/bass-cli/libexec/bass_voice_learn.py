"""What `bass voice teach` learned about how the owner's words are heard.

The small voice model knows one American way of saying each word. With another
accent it lands on other words of the grammar, and mostly on the same ones
every time: "Portal two" is always "portal sky". Those words are what is
kept, as text, in ~/.local/share/bass/voice-learned.json ({"portal sky":
"portal two"}); the recordings are not.

They only ever stand for the name in "Bass, open <name>": nothing learned can
mean sleep, shutdown or cancel, or contain a word of those commands, and a
name that is really installed is never taken over.
"""

from __future__ import annotations

import json
import os
from pathlib import Path

import bass_voice_targets as vt

NEVER = frozenset("goodnight good night kill frequency cancel never mind".split())
MAX_WORDS = 8
MAX_KEPT = 80


def path() -> Path:
    return vt.rooted(vt._data_home() / "bass/voice-learned.json")


def safe(heard: str) -> bool:
    ws = heard.split()
    real = [w for w in ws if w != "[unk]"]
    return bool(real) and len(ws) <= MAX_WORDS and not NEVER & set(ws) and not (len(real) < 2 and "[unk]" in ws)


def load() -> dict[str, str]:
    try:
        names = json.loads(path().read_text(encoding="utf-8"))["names"]
        return {k: v for k, v in names.items() if isinstance(k, str) and isinstance(v, str) and safe(k)}
    except (OSError, ValueError, AttributeError, TypeError, KeyError):
        return {}


def save(learned: dict[str, str]) -> None:
    p = path()
    p.parent.mkdir(parents=True, exist_ok=True)
    tmp = p.with_name(f"{p.name}.{os.getpid()}")
    tmp.write_text(json.dumps({"names": learned}, indent=1) + "\n", encoding="utf-8")
    os.replace(tmp, p)


def merged(old: dict[str, str], new: dict[str, str]) -> dict[str, str]:
    """new on top; the oldest go first when there are too many."""
    both = {k: v for k, v in old.items() if k not in new} | new
    return dict(list(both.items())[-MAX_KEPT:])


def add(table: dict[str, list[str]], learned: dict[str, str]) -> dict[str, list[str]]:
    """The table with what was learned in it. Real names always win, also
    ones installed since."""
    return table | {heard: table[meant] for heard, meant in learned.items()
                    if meant in table and not vt.sure(heard, table)}


def learn(misheard: list[tuple[str, str]], table: dict[str, list[str]]) -> dict[str, str]:
    """misheard: (the words the command model heard, the name that was meant)
    of each take Bass got wrong."""
    out = {}
    for heard, meant in misheard:
        ws = heard.split()
        if len(ws) < 3 or ws[0] != "bass" or ws[1] not in vt.VERBS:
            continue
        name = " ".join(ws[2:])
        if safe(name) and meant in table and not vt.sure(name, table):
            out[name] = meant
    return out
