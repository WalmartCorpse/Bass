"""What "Bass, open ..." can open: the games, modpacks and apps on this PC.

Looked up on every tap (nothing runs in the background), so a pack installed a
minute ago is already known. CurseForge's files are megabytes each, so what
was read from one is kept in ~/.cache/bass/voice-packs.json until it changes:
  steam:<appid>   installed Steam games (every library's appmanifest_*.acf)
  cf:<folder>     CurseForge Minecraft packs (Instances/*/minecraftinstance.json)
  prism:<folder>  Prism Launcher instances (instances/*/instance.cfg)
  app:<desktop>   a short list of apps the owner uses (APPS), if installed

phrases() turns every name into things the owner may say: the whole name, the
part before a ":" or " - ", and any run of its words that says something
("great work" for "The Great Work"). A phrase that fits several things keeps
all of them: that is what makes Bass ask which one. The small voice model
does not know every word; a word it lacks is tried as known parts ("deadlock"
-> "dead lock"), and a phrase that still cannot be heard is left out (the list
on screen always has numbers to say instead).

BASS_ROOT prefixes every path (tests).
"""

from __future__ import annotations

import configparser
import json
import os
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable, Iterable

DEADLOCK = "steam:1422450"
VERBS = ("open", "play", "launch", "start")
# "Bass, open deadlock <this>" changes how it opens (Deadlock only)
OPTIONS = {"vanilla": "vanilla", "without mods": "vanilla", "no mods": "vanilla",
           "with shaders": "shaders"}
APPS = {  # desktop id: (name on screen, other names to say)
    "steam.desktop": ("Steam", ()),
    "vesktop.desktop": ("Discord", ()),
    "app.zen_browser.zen.desktop": ("Zen Browser", ("zen", "browser")),
    "spotify.desktop": ("Spotify", ("music",)),
    "spotify-launcher.desktop": ("Spotify", ("music",)),
    "grimoire.desktop": ("Grimoire", ("mod manager",)),
    "org.bass.controlcenter.desktop": ("Bass Control Center", ("control center",)),
}
# Steam entries that are not games
NOT_GAMES = re.compile(r"^(proton\b|steam linux runtime|steamworks|steamvr|wallpaper engine)", re.I)
# said alone, these pick nothing out
WEAK = frozenset("a an the of and or in on at to for with by from my your new all mod mods modded modpack pack "
                 "edition game games version remastered definitive deluxe ultimate complete".split())
MAX_SPAN = 6

ONES = ("zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen "
        "seventeen eighteen nineteen").split()
TENS = "- - twenty thirty forty fifty sixty seventy eighty ninety".split()


@dataclass
class Target:
    id: str
    name: str
    kind: str  # steam | cf | prism | app
    detail: str = ""
    aliases: tuple[str, ...] = ()
    extra: dict = field(default_factory=dict)


def rooted(p: str | Path) -> Path:
    return Path(os.environ.get("BASS_ROOT", "") + str(p))


def _home() -> Path:
    return Path(os.environ.get("HOME") or os.path.expanduser("~"))


def _data_home() -> Path:
    return Path(os.environ.get("XDG_DATA_HOME") or _home() / ".local/share")


def _read(p: Path) -> str:
    try:
        return p.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return ""


# ---- finding things ------------------------------------------------------------

def steam_root() -> Path | None:
    for r in (_home() / ".local/share/Steam", _home() / ".steam/steam", _home() / ".steam/root"):
        if (rooted(r) / "steamapps").is_dir():
            return r
    return None


def steam_libraries() -> list[Path]:
    root = steam_root()
    if root is None:
        return []
    libs = [root]
    for m in re.finditer(r'"path"\s+"((?:[^"\\]|\\.)*)"', _read(rooted(root) / "steamapps/libraryfolders.vdf")):
        libs.append(Path(m.group(1).replace("\\\\", "\\")))
    out, seen = [], set()
    for lib in libs:
        real = os.path.realpath(rooted(lib))
        if real not in seen:
            seen.add(real)
            out.append(lib)
    return out


def steam_games() -> list[Target]:
    out = {}
    for lib in steam_libraries():
        for f in sorted((rooted(lib) / "steamapps").glob("appmanifest_*.acf")):
            text = _read(f)
            appid = re.search(r'"appid"\s+"(\d+)"', text)
            name = re.search(r'"name"\s+"((?:[^"\\]|\\.)*)"', text)
            if not appid or not name or NOT_GAMES.match(name.group(1)):
                continue
            t = Target(f"steam:{appid.group(1)}", name.group(1).replace('\\"', '"'), "steam", "Steam")
            out.setdefault(t.id, t)
    return list(out.values())


def curseforge_dirs() -> list[Path]:
    """CurseForge's minecraft folder(s): the app's default places."""
    docs = _home() / "Documents"
    m = re.search(r'^XDG_DOCUMENTS_DIR="([^"]+)"', _read(rooted(_home() / ".config/user-dirs.dirs")), re.M)
    if m:
        docs = Path(m.group(1).replace("$HOME", str(_home())))
    out = []
    for d in (docs / "curseforge/minecraft", _home() / "Documents/curseforge/minecraft",
              _home() / "curseforge/minecraft"):
        if d not in out and (rooted(d) / "Instances").is_dir():
            out.append(d)
    return out


def _cf_fields(f: Path) -> list[str]:
    """[name, game version, loader id] of one minecraftinstance.json."""
    d = json.loads(_read(f))
    loader = d.get("baseModLoader") or {}
    game = str(d.get("gameVersion") or "")
    return [str(d.get("name") or f.parent.name), game, str(loader.get("name") or game)]


def curseforge_packs() -> list[Target]:
    out = []
    cache_file = rooted(Path(os.environ.get("XDG_CACHE_HOME") or _home() / ".cache") / "bass/voice-packs.json")
    try:
        old = json.loads(_read(cache_file))
        old = old if isinstance(old, dict) else {}
    except ValueError:
        old = {}
    new: dict[str, list] = {}
    for base in curseforge_dirs():
        for f in sorted((rooted(base) / "Instances").glob("*/minecraftinstance.json")):
            try:
                st = f.stat()
                stamp = [st.st_mtime_ns, st.st_size]
                hit = old.get(str(f))
                if not (isinstance(hit, list) and len(hit) == 2 and hit[0] == stamp and len(hit[1]) == 3):
                    hit = [stamp, _cf_fields(f)]
                new[str(f)] = hit
                name, game, version = map(str, hit[1])
            except (OSError, ValueError, AttributeError, TypeError):
                continue
            extra = {"dir": str(base / "Instances" / f.parent.name), "base": str(base), "version": version}
            detail = " \u00b7 ".join(x for x in (f"Minecraft {game}" if game else "Minecraft", "CurseForge"))
            out.append(Target(f"cf:{f.parent.name}", name, "cf", detail, extra=extra))
    if new != old:
        try:
            cache_file.parent.mkdir(parents=True, exist_ok=True)
            tmp = cache_file.with_name(f"{cache_file.name}.{os.getpid()}")
            tmp.write_text(json.dumps(new), encoding="utf-8")
            os.replace(tmp, cache_file)
        except OSError:
            pass
    return out


def prism_packs() -> list[Target]:
    out = []
    for f in sorted((rooted(_data_home() / "PrismLauncher/instances")).glob("*/instance.cfg")):
        cfg = configparser.RawConfigParser(strict=False)
        text = _read(f)
        try:
            cfg.read_string(text if text.lstrip().startswith("[") else "[General]\n" + text)
            name = cfg.get("General", "name", fallback=f.parent.name).strip('"')
        except configparser.Error:
            name = f.parent.name
        out.append(Target(f"prism:{f.parent.name}", name, "prism", "Minecraft \u00b7 Prism"))
    return out


def apps() -> list[Target]:
    dirs = [_data_home() / "applications", _data_home() / "flatpak/exports/share/applications",
            Path("/usr/share/applications"), Path("/var/lib/flatpak/exports/share/applications")]
    out, names = [], set()
    for desktop, (name, aliases) in APPS.items():
        if name not in names and any(rooted(d / desktop).exists() for d in dirs):
            names.add(name)
            out.append(Target(f"app:{desktop}", name, "app", "App", aliases))
    return out


def targets() -> list[Target]:
    """Everything, each source on its own: one that cannot be read hides only itself."""
    out = []
    for source in (steam_games, curseforge_packs, prism_packs, apps):
        try:
            out += source()
        except Exception:  # noqa: BLE001, S112 - never let one odd file stop voice control
            continue
    return out


# ---- turning names into speech ---------------------------------------------------

def number_words(n: int) -> str:
    if n < 20:
        return ONES[n]
    if n < 100:
        return TENS[n // 10] + ("" if n % 10 == 0 else " " + ONES[n % 10])
    if n < 1000:
        return ONES[n // 100] + " hundred" + ("" if n % 100 == 0 else " " + number_words(n % 100))
    if n < 10000:  # as people say a year or a title: 2077 = twenty seventy seven
        hi, lo = divmod(n, 100)
        if n % 1000 == 0:
            return ONES[n // 1000] + " thousand"
        if hi % 10 == 0:
            return ONES[hi // 10] + " thousand " + number_words(lo)
        return number_words(hi) + " " + ("hundred" if lo == 0 else "oh " + ONES[lo] if lo < 10 else number_words(lo))
    return " ".join(ONES[int(c)] for c in str(n))


def _year(n: int) -> str | None:
    """2077 is also said "twenty seventy seven"."""
    if 2010 <= n <= 2099:
        return "twenty " + number_words(n % 100)
    return None


ORDINALS = {str(n): w for n, w in enumerate("first second third fourth fifth sixth seventh eighth ninth tenth".split(), 1)}
ROMAN = {"ii": "two", "iii": "three", "iv": "four", "vi": "six", "vii": "seven", "viii": "eight", "ix": "nine"}


def words(name: str) -> list[str]:
    s = name.replace("\u2019", "'").replace("&", " and ").replace("+", " plus ")
    s = re.sub(r"[\u2122\u00ae\u00a9]", "", s)
    s = re.sub(r"([a-z])([A-Z])", r"\1 \2", s)      # RLCraft stays, SkyBlock -> Sky Block
    s = re.sub(r"\b[vV]?\d+(?:\.\d+)+\b", " ", s)     # version numbers are not said
    s = re.sub(r"\b(\d+)(?:st|nd|rd|th)\b", lambda m: ORDINALS.get(m.group(1), m.group(1)), s, flags=re.I)  # 3rd Edition
    s = re.sub(r"(\d+)", r" \1 ", s).lower()
    out = []
    for w in re.findall(r"[a-z']+|\d+", s):
        w = w.strip("'")
        if w.isdigit():
            out += (_year(int(w)) or number_words(int(w))).split() if len(w) < 6 else []
        elif w:
            out.append(ROMAN.get(w, w))
    return out


def names_to_say(t: Target) -> list[list[str]]:
    """The word lists worth taking phrases from: the name, the name as one
    word where it was split, and the aliases."""
    out = [words(t.name), words(t.name.lower())]
    head = re.split(r":| [-\u2013\u2014|(\[] ?", t.name)[0]
    out += [words(head)] + [words(a) for a in t.aliases]
    for y in re.findall(r"\b20[1-9]\d\b", t.name):  # 2077: also "two thousand seventy seven"
        out.insert(2, words(re.sub(rf"\b{y}\b", f"two thousand {number_words(int(y) % 100)}", t.name)))
    uniq = []
    for ws in out:
        if ws and ws not in uniq:
            uniq.append(ws)
    return uniq


def spans(ws: list[str], whole_only: bool = False) -> Iterable[str]:
    n = len(ws)
    yield " ".join(ws)
    if whole_only:
        return
    for i in range(n):
        for j in range(i + 1, min(n, i + MAX_SPAN) + 1):
            part = ws[i:j]
            series = i == 0 and len(part) >= 3
            if (part[-1] in WEAK and not series) or (len(part) == 1 and (len(part[0]) < 3 or part[0] in WEAK or part[0] in ONES)):
                continue
            weak = all(w in WEAK or w in ONES or w in TENS for w in part)
            if weak and not (i == 0 and len(part) >= 3):  # "all the mods" starts a series: ask which
                continue
            yield " ".join(part)


def phrases(ts: list[Target]) -> dict[str, list[str]]:
    """{what can be said after "open": [ids of everything it fits]}, before
    the model's vocabulary is applied."""
    out: dict[str, list[str]] = {}

    def add(phrase: str, tid: str):
        ids = out.setdefault(phrase, [])
        if tid not in ids:
            ids.append(tid)

    for t in ts:
        for k, ws in enumerate(names_to_say(t)):
            for p in spans(ws, whole_only=t.kind == "app" or k >= 4):
                add(p, t.id)
        if t.kind in ("cf", "prism"):
            for p in ("minecraft", "modded minecraft", "minecraft modded"):
                add(p, t.id)
            for ws in names_to_say(t):  # "open minecraft the great work"
                add("minecraft " + " ".join(ws), t.id)
    # A whole name beats being a part of longer ones: "portal" is Portal, not also Portal 2.
    whole: dict[str, list[str]] = {}
    for t in ts:
        for ws in names_to_say(t):
            ids = whole.setdefault(" ".join(ws), [])
            if t.id not in ids:
                ids.append(t.id)
    for p, ids in whole.items():
        out[p] = ids
    return out


def sayable(phrase: str, known: Callable[[str], bool]) -> str | None:
    """The phrase in words the model knows: unknown words as two or three known
    parts (dead lock). None if some word cannot be said."""
    out = []
    for w in phrase.split():
        if known(w):
            out.append(w)
            continue
        parts = _split(w, known)
        if parts is None:
            return None
        out += parts
    return " ".join(out)


def _split(w: str, known: Callable[[str], bool], pieces: int = 3) -> list[str] | None:
    best = None
    for i in range(3, len(w) - 2):
        if not known(w[:i]):
            continue
        rest = [w[i:]] if known(w[i:]) else (_split(w[i:], known, pieces - 1) if pieces > 2 else None)
        if rest is None:
            continue
        cand = [w[:i], *rest]
        key = (len(cand), -min(map(len, cand)))
        if best is None or key < best[0]:
            best = (key, cand)
    return best[1] if best else None


def grammar(ts: list[Target], known: Callable[[str], bool]) -> dict[str, list[str]]:
    """{phrase the model can hear: ids}."""
    out: dict[str, list[str]] = {}
    for p, ids in phrases(ts).items():
        s = sayable(p, known)
        if s:
            have = out.setdefault(s, [])
            have += [i for i in ids if i not in have]
    return out


def pick_grammar(ts: list[Target], known: Callable[[str], bool]) -> dict[str, list[str]]:
    """While the list is on screen: a name (or part of one), or its number."""
    out = {p: ids for p, ids in grammar(ts, known).items() if len(ids) < len(ts)}
    for n, t in enumerate(ts, 1):
        for p in (number_words(n), "number " + number_words(n)):
            if all(known(w) for w in p.split()):
                out[p] = [t.id]
    return out


def near(text: str, table: dict[str, list[str]]) -> list[str]:
    """Half heard ("portal sky", "cyber punk two [unk]"): the things named by
    the parts that are names. Parts that agree narrow it down; parts that do
    not are all offered, so Bass asks which one instead of giving up."""
    ws, i, parts = text.split(), 0, []
    while i < len(ws):
        j = next((j for j in range(len(ws), i, -1) if " ".join(ws[i:j]) in table), None)
        if j is None:
            i += 1
            continue
        parts.append(table[" ".join(ws[i:j])])
        i = j
    if not parts:
        return []
    both = [x for x in parts[0] if all(x in p for p in parts)]
    return both or list(dict.fromkeys(x for p in parts for x in p))


def match(text: str, table: dict[str, list[str]]) -> list[str]:
    """The ids for what was heard. Exact first; then the things whose phrases
    cover every heard word that means something; then near()."""
    return sure(text, table) or near(text, table)


def sure(text: str, table: dict[str, list[str]]) -> list[str]:
    text = " ".join(text.split())
    if text in table:
        return list(table[text])
    said = [w for w in text.split() if w not in WEAK]
    if not said or "[unk]" in said:
        return []
    have: dict[str, set[str]] = {}
    for p, ids in table.items():
        for i in ids:
            have.setdefault(i, set()).update(p.split())
    return [i for i, ws in have.items() if all(w in ws for w in said)]


def search(typed: str, ts: list[Target]) -> list[str]:
    """`bass voice open <name>`: the same matching for typed text."""
    return match(" ".join(words(typed)), phrases(ts))


def heard_open(text: str, table: dict[str, list[str]]) -> tuple[list[str], str] | None:
    """(ids, option) for "bass <verb> <name> [option]"; None if it is not that."""
    ws = text.split()
    if len(ws) < 3 or ws[0] != "bass" or ws[1] not in VERBS:
        return None
    rest, option = " ".join(ws[2:]), ""
    if rest not in table:
        for said, opt in OPTIONS.items():
            if rest.endswith(" " + said):
                rest, option = rest[: -len(said) - 1], opt
                break
    return match(rest, table), option


def main(argv: list[str]) -> int:
    """--names ID...  one "id<TAB>name<TAB>detail" line each, in that order
    --search TEXT  the ids that TEXT fits, one per line
    --list         everything, as --names prints it"""
    import sys
    ts = targets()
    by_id = {t.id: t for t in ts}
    if argv[:1] == ["--search"] and len(argv) == 2:
        print(*search(argv[1], ts), sep="\n")
        return 0
    if argv == ["--list"]:
        chosen = sorted(ts, key=lambda t: (t.kind, t.name.lower()))
    elif argv[:1] == ["--names"]:
        chosen = [by_id[i] for i in argv[1:] if i in by_id]
    else:
        print("usage: bass_voice_targets.py --names ID... | --search TEXT | --list", file=sys.stderr)
        return 2
    for t in chosen:
        print(t.id, " ".join(t.name.split()), t.detail, sep="\t")
    return 0


if __name__ == "__main__":
    import sys
    sys.exit(main(sys.argv[1:]))
