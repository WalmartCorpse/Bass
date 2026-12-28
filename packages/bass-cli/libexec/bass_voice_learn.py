"""What `bass voice teach` learned about how the owner's words are heard.

The small voice model only knows its own word list, with one American way of
saying each word. An accent makes it hear other words ("base opened dead
luck"). Those other words are what is kept, as text, in
~/.local/share/bass/voice-learned.json; the recordings are not:

  wake   {"base"}                    heard for "bass" before a verb
  names  {"dead luck": "dead lock"}  heard for a name
  whole  {"base opened dead luck": "dead lock"}  a sentence with no clear verb

At each tap they join the grammar, so the model may land on them, and they
count as what they stand for. They only ever open things: nothing learned can
mean sleep, shutdown or cancel, and nothing learned may contain a word of
those commands.
"""

from __future__ import annotations

import json
import os
from dataclasses import dataclass, field
from pathlib import Path

import bass_voice_targets as vt

NEVER = frozenset("goodnight good night kill frequency cancel never mind".split())
MAX_WORDS = 7
MAX_EACH = 60


def path() -> Path:
    return vt.rooted(vt._data_home() / "bass/voice-learned.json")


@dataclass
class Learned:
    wake: list[str] = field(default_factory=list)
    names: dict[str, str] = field(default_factory=dict)
    whole: dict[str, str] = field(default_factory=dict)

    def __bool__(self) -> bool:
        return bool(self.wake or self.names or self.whole)

    def merged(self, other: Learned) -> Learned:
        """other's on top; the oldest go first when there are too many."""
        def cut(d):
            return dict(list(d.items())[-MAX_EACH:])
        wake = [w for w in self.wake if w not in other.wake] + other.wake
        return Learned(wake[-8:], cut({**self.names, **other.names}), cut({**self.whole, **other.whole}))

    def parts(self) -> list[Learned]:
        return ([Learned(wake=[w]) for w in self.wake] + [Learned(names={k: v}) for k, v in self.names.items()]
                + [Learned(whole={k: v}) for k, v in self.whole.items()])


def safe(text: str) -> bool:
    ws = text.split()
    return 0 < len(ws) <= MAX_WORDS and not NEVER & set(ws) and "[unk]" not in ws


def load() -> Learned:
    try:
        d = json.loads(path().read_text(encoding="utf-8"))
        out = Learned([w for w in d.get("wake", []) if isinstance(w, str) and safe(w)])
        for key in ("names", "whole"):
            getattr(out, key).update({k: v for k, v in d.get(key, {}).items()
                                      if isinstance(k, str) and isinstance(v, str) and safe(k)})
        return out
    except (OSError, ValueError, AttributeError, TypeError):
        return Learned()


def save(learned: Learned) -> None:
    p = path()
    p.parent.mkdir(parents=True, exist_ok=True)
    tmp = p.with_name(f"{p.name}.{os.getpid()}")
    tmp.write_text(json.dumps({"wake": learned.wake, "names": learned.names, "whole": learned.whole}, indent=1) + "\n",
                   encoding="utf-8")
    os.replace(tmp, p)


def add_names(table: dict[str, list[str]], learned: Learned) -> dict[str, list[str]]:
    """The table with the learned names in it. A real name always wins."""
    out = dict(table)
    for heard, meant in learned.names.items():
        if meant in table and heard not in table:
            out[heard] = table[meant]
    return out


def grammar_lines(table: dict[str, list[str]], learned: Learned) -> list[str]:
    """Extra sentences for the model. It learns which word may follow which,
    so each learned "bass" needs each verb once, not every name again."""
    some = next(iter(table), None)
    out = [w for w, meant in learned.whole.items() if meant in table]
    if some:
        out += [f"{w} {v} {some}" for w in learned.wake for v in vt.VERBS]
    return out


def understand(text: str, table: dict[str, list[str]], learned: Learned) -> tuple[list[str], str] | None:
    """vt.heard_open, with what was learned."""
    found = vt.heard_open(text, table)
    if found and found[0]:
        return found
    if learned.whole.get(text) in table:
        return list(table[learned.whole[text]]), ""
    for w in sorted(learned.wake, key=len, reverse=True):
        if text.startswith(w + " "):
            again = vt.heard_open("bass" + text[len(w):], table)
            if again and again[0]:
                return again
    return found


def learn(misheard: list[tuple[str, str]], table: dict[str, list[str]]) -> Learned:
    """misheard: (what the open model heard, the name that was meant, as in
    table) for each take Bass got wrong."""
    out = Learned()
    for heard, meant in misheard:
        ws = heard.split()
        if not safe(heard) or meant not in table:
            continue
        at = next((i for i in range(1, min(4, len(ws))) if ws[i] in vt.VERBS), None)
        if at is None:
            if len(ws) >= 2 and heard not in table:
                out.whole[heard] = meant
            continue
        wake, name = " ".join(ws[:at]), " ".join(ws[at + 1:])
        if wake != "bass" and len(wake.split()) <= 2 and wake not in out.wake:
            out.wake.append(wake)
        if (name and name not in table and len(name) >= 4 and name != meant
                and not all(w in vt.WEAK or w in vt.ONES for w in name.split())):
            out.names[name] = meant
    return out
