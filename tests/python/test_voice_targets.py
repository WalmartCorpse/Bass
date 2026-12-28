"""What "Bass, open ..." can open (bass_voice_targets) and how it is heard."""
import json
import sys
from pathlib import Path

import pytest

LIBEXEC = Path(__file__).resolve().parents[2] / "packages/bass-cli/libexec"
sys.path.insert(0, str(LIBEXEC))
import bass_voice_targets as vt  # noqa: E402

VOCAB = set("bass open play dead lock great work sky factory portal the witcher three wild hunt all mods nine ten "
            "one two four five six seven eight number minecraft cancel server twenty".split())


@pytest.fixture
def home(tmp_path, monkeypatch):
    for v in ("XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_CONFIG_HOME", "BASS_ROOT"):
        monkeypatch.delenv(v, raising=False)
    monkeypatch.setenv("BASS_ROOT", str(tmp_path))
    monkeypatch.setenv("HOME", "/home/t")
    h = tmp_path / "home/t"
    apps = h / ".local/share/Steam/steamapps"
    apps.mkdir(parents=True)
    (tmp_path / "games/steamapps").mkdir(parents=True)
    (apps / "libraryfolders.vdf").write_text('"libraryfolders"\n{\n "0"\n {\n  "path"  "/home/t/.local/share/Steam"\n }\n'
                                             ' "1"\n {\n  "path"  "/games"\n }\n}\n')

    def steam(lib, appid, name):
        (lib / f"appmanifest_{appid}.acf").write_text(f'"AppState"\n{{\n "appid" "{appid}"\n "name" "{name}"\n}}\n')

    steam(apps, 1422450, "Deadlock")
    steam(apps, 1493710, "Proton Experimental")
    steam(apps, 1628350, "Steam Linux Runtime 3.0 (sniper)")
    steam(tmp_path / "games/steamapps", 292030, "The Witcher\u00ae 3: Wild Hunt")
    for folder, name in (("gw", "The Great Work"), ("atm9", "All the Mods 9"), ("atm10", "All the Mods 10"),
                         ("sf4", "SkyFactory 4")):
        d = h / "Documents/curseforge/minecraft/Instances" / folder
        d.mkdir(parents=True)
        (d / "minecraftinstance.json").write_text(json.dumps({
            "name": name, "gameVersion": "1.20.1", "baseModLoader": {"name": "forge-47.4.0"},
            "installedAddons": [{"name": "Some Mod"}]}))
    return h


def ids(home):
    return {t.id for t in vt.targets()}


def test_finds_games_on_every_library_and_packs_but_not_steams_tools(home):
    assert ids(home) == {"steam:1422450", "steam:292030", "cf:gw", "cf:atm9", "cf:atm10", "cf:sf4"}


def test_a_new_or_renamed_pack_is_known_at_the_next_tap(home):
    assert "cf:new" not in ids(home)
    d = home / "Documents/curseforge/minecraft/Instances/new"
    d.mkdir()
    (d / "minecraftinstance.json").write_text('{"name": "Brand New"}')
    f = home / "Documents/curseforge/minecraft/Instances/gw/minecraftinstance.json"
    f.write_text('{"name": "The Greatest Work"}')
    names = {t.id: t.name for t in vt.targets()}
    assert names["cf:new"] == "Brand New" and names["cf:gw"] == "The Greatest Work"


def test_a_broken_pack_file_hides_only_itself(home):
    (home / "Documents/curseforge/minecraft/Instances/gw/minecraftinstance.json").write_text("{nope")
    (home / ".cache/bass").mkdir(parents=True, exist_ok=True)
    (home / ".cache/bass/voice-packs.json").write_text("[]")
    assert "cf:gw" not in ids(home) and "cf:atm9" in ids(home)


@pytest.mark.parametrize("said, want, option", [
    ("bass open dead lock", {"steam:1422450"}, ""),
    ("bass open dead lock vanilla", {"steam:1422450"}, "vanilla"),
    ("bass play witcher three", {"steam:292030"}, ""),
    ("bass open minecraft", {"cf:gw", "cf:atm9", "cf:atm10", "cf:sf4"}, ""),
    ("bass open all the mods", {"cf:atm9", "cf:atm10"}, ""),
    ("bass open all the mods nine", {"cf:atm9"}, ""),
    ("bass open great work", {"cf:gw"}, ""),
    ("bass open minecraft the great work", {"cf:gw"}, ""),
    ("bass open sky factory", {"cf:sf4"}, ""),
])
def test_names_said(home, said, want, option):
    found = vt.heard_open(said, vt.grammar(vt.targets(), VOCAB.__contains__))
    assert found is not None and set(found[0]) == want and found[1] == option


@pytest.mark.parametrize("said", ["open dead lock", "bass dead lock", "bass open", "bass kill frequency", "",
                                  "bass open [unk]", "bass open the"])
def test_not_an_open(home, said):
    found = vt.heard_open(said, vt.grammar(vt.targets(), VOCAB.__contains__))
    assert not found or found[0] == []


def test_the_list_takes_names_parts_and_numbers(home):
    ts = [t for t in vt.targets() if t.kind == "cf"]
    table = vt.pick_grammar(ts, VOCAB.__contains__)
    assert vt.match("two", table) == [ts[1].id] == vt.match("number two", table)
    assert set(vt.match("all the mods", table)) == {"cf:atm9", "cf:atm10"}
    assert vt.match("all the mods ten", table) == ["cf:atm10"]
    assert vt.match("great work", table) == ["cf:gw"]


def test_a_whole_name_beats_being_part_of_another():
    ts = [vt.Target("a", "Portal", "steam"), vt.Target("b", "Portal 2", "steam")]
    assert vt.search("portal", ts) == ["a"] and vt.search("Portal 2", ts) == ["b"]


def test_words_nobody_can_say_are_left_out_not_guessed():
    ts = [vt.Target("a", "Xqzt", "steam"), vt.Target("b", "Portal", "steam")]
    assert set(vt.grammar(ts, VOCAB.__contains__)) == {"portal"}


@pytest.mark.parametrize("n, text", [(9, "nine"), (42, "forty two"), (100, "one hundred"), (2077, "twenty seventy seven"),
                                     (1998, "nineteen ninety eight"), (1905, "nineteen oh five"), (4000, "four thousand")])
def test_numbers(n, text):
    assert " ".join(vt.words(str(n))) == text


def test_a_hundred_packs_stay_quick(home):
    import time
    ts = [vt.Target(f"cf:{i}", f"Ultimate Dragon Quest Adventure Pack {i}", "cf") for i in range(1, 101)]
    t0 = time.monotonic()
    table = vt.grammar(ts, lambda w: True)
    assert time.monotonic() - t0 < 1
    assert len(vt.match("minecraft", table)) == 100
    assert vt.match("number one hundred", vt.pick_grammar(ts, lambda w: True)) == ["cf:100"]


def test_half_heard_asks_instead_of_giving_up(home):
    table = vt.grammar(vt.targets(), VOCAB.__contains__)
    assert set(vt.match("all the mods play", table)) == {"cf:atm9", "cf:atm10"}
    assert vt.match("dead lock sky", table) == ["steam:1422450", "cf:sf4"]
    assert vt.match("witcher [unk] wild", table) == ["steam:292030"]
    assert vt.match("[unk]", table) == [] == vt.match("the [unk]", table)


def test_ordinals_and_years():
    assert vt.words("Vault Hunters 3rd Edition") == ["vault", "hunters", "third", "edition"]
    t = vt.Target("a", "Cyberpunk 2077", "steam")
    said = vt.phrases([t])
    assert "cyberpunk twenty seventy seven" in said and "cyberpunk two thousand seventy seven" in said
