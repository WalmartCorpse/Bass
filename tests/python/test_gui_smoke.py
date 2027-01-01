

import pytest

pytest.importorskip("PySide6")

from PySide6.QtWidgets import QApplication

from bass_cc.client import (AudioStatus, BackupStatus, BassClient, BassError, BootReportStatus, DiscordStatus,
                            ShapeStatus, SpeedStatus,
                            FanStatus, GameInfo, GameProfile, HearStatus, MouseStatus, NetStatus, SecurityStatus,
                            Snapshot, SoundStatus, StartupApp, SteamNotSetUp, SteamOpen, VoiceStatus)


class FakeClient(BassClient):
    def __init__(self, failed=False):
        self.failed = failed
        self.calls = []

    def boost(self): return False
    def show(self): return False
    def snapshots(self): return [Snapshot(1, "d", "x")]
    def backup_status(self): return BackupStatus()
    def security(self): return SecurityStatus()
    def net(self): return NetStatus(available=False)
    def audio(self): return AudioStatus()
    def boot_report(self): return BootReportStatus(previous_boot_failed=self.failed, code="BASS-1")
    def sound(self): return SoundStatus()
    def hear(self): return HearStatus(hear=True)
    def show_power(self): return "balanced"
    def games(self): return [GameInfo("1422450", "Deadlock", True, True), GameInfo("570", "Dota 2")]
    def game(self, appid): return GameProfile(appid, boost=appid == "1422450", ultrawide="center",
                                              fps_cap="auto" if appid == "1422450" else "off",
                                              competitive=True)
    def game_prompt(self): return True
    def tune_status(self): return {}
    def game_report(self, appid): return {}
    def bench_show(self, appid): return {"pending": 0, "before": None, "after": None, "text": ""}
    def set_game_prompt(self, on): self.calls.append(("prompt", on))
    def game_add_all_argv(self):
        self.calls.append(("add_all",))
        return _py_exit(0, "1 game now starts through Bass (launch option: bass-game %command%).")
    def mouse_test_end(self): return ""
    def mouse_status(self, device=None): return MouseStatus()
    def voice(self): return VoiceStatus(enabled=True, key="Meta+Z", model=True, vosk=True)
    def set_voice(self, on): self.calls.append(("voice", on))
    def set_hear(self, on): self.calls.append(("hear", on))
    def hear_migrate(self): self.calls.append(("migrate",))
    def hear_update_now(self): self.calls.append(("update_now",))
    def boost_key(self): return "Meta+Ctrl+B"
    def hw_report(self): return "RAM: 3600 MT/s. Good."
    def display_report(self): return "DP-1 (game screen): 2560x1080 @ 200 Hz, adaptive sync automatic, primary"
    def display_best(self): self.best_called = True
    def discord(self): return DiscordStatus(True, "")
    def speed(self): return SpeedStatus()
    def net_shape(self): return ShapeStatus()
    def fan(self): return FanStatus(control=True, boost_link=True)
    def startup(self): return [StartupApp("steam", "Steam", False), StartupApp("goxlr", "GoXLR Utility", True)]


@pytest.fixture(scope="module")
def qapp():
    return QApplication.instance() or QApplication([])


def _py_exit(code, out):
    """argv of a process that prints out and exits with code."""
    import sys
    return [sys.executable, "-c", f"print({out!r}); raise SystemExit({code})"]


def _wait(qapp, cond, limit=5):
    import time
    from PySide6.QtCore import QThreadPool
    t = time.time()
    while not cond() and time.time() - t < limit:
        qapp.processEvents()
        time.sleep(0.01)
    QThreadPool.globalInstance().waitForDone(2000)
    qapp.processEvents()


def test_boot_report_banner_shown_when_previous_boot_failed(qapp):
    from bass_cc.app import ControlCenter
    w = ControlCenter(FakeClient(failed=True))
    _wait(qapp, lambda: not w.banner.isHidden())
    assert not w.banner.isHidden() and "problem" in w.banner.text()
    w2 = ControlCenter(FakeClient(failed=False))
    _wait(qapp, lambda: False, 0.3)
    assert w2.banner.isHidden()


def test_every_page_refreshes_with_fake_client(qapp):
    from bass_cc.app import ControlCenter
    w = ControlCenter(FakeClient())
    for i in range(w.nav.count()):
        w.nav.setCurrentRow(i)
    from bass_cc.pages.snapshots import SnapshotsPage
    snap = next(p for p in w.pages if isinstance(p, SnapshotsPage))
    _wait(qapp, lambda: snap.list.count() == 1)
    assert snap.list.count() == 1


def test_welcome_window_walks_the_flow(qapp, tmp_path):
    from bass_welcome.steps import WelcomeFlow
    from bass_welcome.window import WelcomeWindow
    flow = WelcomeFlow(tmp_path / "done")
    w = WelcomeWindow(flow, outputs=lambda: ["DP-1: 2560x1080 @ 144 Hz"], audio=lambda: "GoXLR: x")
    seen_skip = []
    while flow.current != "done":
        seen_skip.append((flow.current, not w.skip_btn.isHidden()))
        w.next_btn.click()
    assert [n for n, s in seen_skip if s] == ["backup", "ma3"]
    w.next_btn.click()
    assert flow.is_done


def test_welcome_slow_probes_do_not_block_the_step(qapp, tmp_path):
    import threading
    from bass_welcome.steps import WelcomeFlow
    from bass_welcome.window import WelcomeWindow
    gate = threading.Event()

    def slow():
        gate.wait(5)
        return ["DP-1: 2560x1080 @ 144 Hz"]
    flow = WelcomeFlow(tmp_path / "done")
    w = WelcomeWindow(flow, outputs=slow, audio=lambda: "GoXLR: x")
    w.next_btn.click()  # display step: returns immediately
    assert w.extra["display"].text() == "Checking..."
    gate.set()
    _wait(qapp, lambda: w.extra["display"].text() != "Checking...")
    assert "DP-1" in w.extra["display"].text()


def test_extras_page_shows_state_and_startup_apps(qapp):
    from bass_cc.app import ControlCenter
    from bass_cc.pages.extras import ExtrasPage
    w = ControlCenter(FakeClient())
    i = next(n for n, p in enumerate(w.pages) if isinstance(p, ExtrasPage))
    w.nav.setCurrentRow(i)
    page = w.pages[i]
    _wait(qapp, lambda: len(page.startup) == 2)
    assert page.boot_sound.isChecked() and page.discord.isChecked() and page.fan.isChecked()
    assert "Performance curve" in page.fan_link.text()
    assert page.show_quiet.isChecked()
    assert not hasattr(page, "hear")  # 7.1 lives on the Sound page since 1.3
    assert page.startup["goxlr"].isChecked() and not page.startup["steam"].isChecked()


def test_games_page_lists_games_and_loads_a_profile(qapp):
    from bass_cc.app import ControlCenter
    from bass_cc.pages.games import GamesPage
    w = ControlCenter(FakeClient())
    i = next(n for n, p in enumerate(w.pages) if isinstance(p, GamesPage))
    w.nav.setCurrentRow(i)
    page = w.pages[i]
    _wait(qapp, lambda: page.list.count() == 2)
    assert page.list.item(0).text() == "* Deadlock"
    page.list.setCurrentRow(0)
    _wait(qapp, lambda: page.boost.isChecked())
    assert page.boost.isChecked() and page.ultrawide.currentData() == "center"
    assert not page.framegen.isChecked() and not page.dlss.isChecked()
    v = page.values()
    assert v["framegen"] is False and v["dlss"] is False and v["ultrawide"] == "center"
    assert v["fps_cap"] == "auto"


def test_speed_page_shows_the_report(qapp):
    from bass_cc.app import ControlCenter
    from bass_cc.pages.speed import SpeedPage
    w = ControlCenter(FakeClient())
    i = next(n for n, p in enumerate(w.pages) if isinstance(p, SpeedPage))
    w.nav.setCurrentRow(i)
    _wait(qapp, lambda: "3600" in w.pages[i].report.text())
    assert "Good" in w.pages[i].report.text()
    _wait(qapp, lambda: "200 Hz" in w.pages[i].screens.text())
    w.pages[i].best_btn.click()
    _wait(qapp, lambda: getattr(w.client, "best_called", False))


def test_games_page_keeps_a_custom_fps_cap(qapp):
    from bass_cc.app import ControlCenter
    from bass_cc.pages.games import GamesPage

    class Custom(FakeClient):
        def game(self, appid):
            return GameProfile(appid, fps_cap="141")
    w = ControlCenter(Custom())
    page = next(p for p in w.pages if isinstance(p, GamesPage))
    page.refresh()
    _wait(qapp, lambda: page.list.count() == 2)
    page.list.setCurrentRow(1)
    _wait(qapp, lambda: page.save_btn.isEnabled())
    assert page.values()["fps_cap"] == "141"
    page.list.setCurrentRow(0)
    _wait(qapp, lambda: page.save_btn.isEnabled() and page.current == "1422450")
    assert page.values()["fps_cap"] == "141"


def test_games_page_ignores_a_stale_profile_and_starts_from_defaults(qapp):
    import threading
    from bass_cc.app import ControlCenter
    from bass_cc.pages.games import GamesPage
    gate = threading.Event()

    class Slow(FakeClient):
        def game(self, appid):
            if appid == "1422450":
                gate.wait(5)
            return GameProfile(appid, framegen=appid == "1422450", dlss=appid == "1422450")
    w = ControlCenter(Slow())
    page = next(p for p in w.pages if isinstance(p, GamesPage))
    page.refresh()
    _wait(qapp, lambda: page.list.count() == 2)
    page.list.setCurrentRow(0)          # Deadlock: slow, framegen+dlss
    assert not page.save_btn.isEnabled()
    page.list.setCurrentRow(1)          # Dota 2 before Deadlock answered
    gate.set()
    _wait(qapp, lambda: page.save_btn.isEnabled())
    assert page.current == "570"
    assert not page.framegen.isChecked() and not page.dlss.isChecked()


def test_control_center_pages_use_bass_icons(qapp):
    """Pages for Bass things show a bass-* icon that ships in bass-branding; the rest use
    the Plasma theme (custom icons only for Bass things)."""
    from pathlib import Path
    from bass_cc.app import PAGES, ControlCenter
    icons = Path(__file__).resolve().parents[2] / "packages" / "bass-branding" / "icons"
    by_title = {P.title: P.icon for P in PAGES}
    assert by_title["Toggles"] == "bass-boost-on"
    assert by_title["Games"] == "bass-game"
    assert by_title["Snapshots (undo button)"] == "bass-snapshot"
    assert by_title["Backups"] == "bass-backup"
    assert by_title["Speed & screens"] == "bass-display"
    assert by_title["Sound"] == "bass-hear"
    assert by_title["Extras"] == "bass-voice"
    for P in PAGES:
        assert P.icon, P.title
        if P.icon.startswith("bass-"):
            assert (icons / f"{P.icon}.svg").is_file(), P.icon
    from PySide6.QtCore import Qt
    w = ControlCenter(FakeClient())
    assert [w.nav.item(i).data(Qt.UserRole) for i in range(w.nav.count())] == [P.icon for P in PAGES]


# -- 1.3 ------------------------------------------------------------------------------

def _page(qapp, client, cls):
    from bass_cc.app import ControlCenter
    w = ControlCenter(client)
    i = next(n for n, p in enumerate(w.pages) if isinstance(p, cls))
    w.nav.setCurrentRow(i)
    return w, w.pages[i]


def test_sound_page_sits_after_games():
    from bass_cc.app import PAGES
    titles = [P.title for P in PAGES]
    assert titles.index("Sound") == titles.index("Games") + 1


def test_sound_page_sets_up_7_1_when_it_is_off(qapp):
    from bass_cc.pages.sound import SoundPage

    class Off(FakeClient):
        def hear(self): return HearStatus(hear=False)
    w, page = _page(qapp, Off(), SoundPage)
    _wait(qapp, lambda: page.setup_btn.isVisibleTo(page))
    assert page.setup_btn.text() == "Set up 7.1"
    assert not page.off_btn.isVisibleTo(page)
    assert "off" in page.state.text()
    page.setup_btn.click()
    _wait(qapp, lambda: ("hear", True) in w.client.calls)
    assert ("hear", True) in w.client.calls


def test_sound_page_hear_better_without_surround_is_not_7_1(qapp):
    from bass_cc.pages.sound import SoundPage
    _w, page = _page(qapp, FakeClient(), SoundPage)  # hear on, surround off (bass audio hear on eq)
    _wait(qapp, lambda: page.setup_btn.isVisibleTo(page))
    assert not page.off_btn.isVisibleTo(page)


def test_sound_page_turns_7_1_off_when_it_is_on(qapp):
    from bass_cc.pages.sound import SoundPage

    class On(FakeClient):
        def hear(self): return HearStatus(hear=True, surround=True, eq=True)
    w, page = _page(qapp, On(), SoundPage)
    _wait(qapp, lambda: page.off_btn.isVisibleTo(page))
    assert not page.setup_btn.isVisibleTo(page)
    assert "7.1 surround is on" in page.state.text()
    page.off_btn.click()
    _wait(qapp, lambda: ("hear", False) in w.client.calls)
    assert ("hear", False) in w.client.calls


def test_bass_game_notice_points_at_the_real_button():
    """bin/bass-game's once-per-boot notice names Control Center > Sound > Set up 7.1:
    those must be a page title and a button on it."""
    import re
    from pathlib import Path
    from bass_cc.app import PAGES
    from bass_cc.gamestart import HEAR_NOTE
    from bass_cc.pages.sound import SETUP_LABEL, SoundPage
    src = (Path(__file__).resolve().parents[2] / "packages/bass-cli/bin/bass-game").read_text()
    m = re.search(r"Control Center > ([^>\"]+) > ([^\"]+)\"", src)
    assert m, "notice not found"
    assert m.group(1).strip() == SoundPage.title and SoundPage in PAGES
    assert m.group(2).strip() == SETUP_LABEL == "Set up 7.1"
    assert HEAR_NOTE.endswith(f"Control Center \u203a {SoundPage.title} \u203a {SETUP_LABEL}")


def test_games_page_shows_sound_per_game(qapp):
    from bass_cc.pages.games import GamesPage
    _w, page = _page(qapp, FakeClient(), GamesPage)
    _wait(qapp, lambda: page.list.count() == 2)
    page.list.setCurrentRow(0)
    _wait(qapp, lambda: page.save_btn.isEnabled())
    assert page.surround.isChecked() and page.sound.currentData() == "auto"
    assert "competitive" in page.sound.itemText(0).lower()   # what auto picks for this game
    v = page.values()
    assert v["surround"] is True and v["sound"] == "auto" and v["boost"] is True
    page.sound.setCurrentIndex(page.sound.findData("full"))
    assert page.values()["sound"] == "full"
    page.surround.click()   # stereo: the tuning only applies to the 7.1
    assert not page.sound.isEnabled() and page.values()["surround"] is False


def test_games_page_auto_label_follows_the_game(qapp):
    from bass_cc.pages.games import GamesPage

    class Story(FakeClient):
        def game(self, appid): return GameProfile(appid, surround=False, sound="competitive")
    _w, page = _page(qapp, Story(), GamesPage)
    _wait(qapp, lambda: page.list.count() == 2)
    page.list.setCurrentRow(1)
    _wait(qapp, lambda: page.save_btn.isEnabled())
    assert "full" in page.sound.itemText(0).lower()
    assert not page.surround.isChecked() and not page.sound.isEnabled()
    assert page.values()["sound"] == "competitive"


def test_games_page_puts_every_game_through_bass(qapp):
    from bass_cc.pages.games import GamesPage
    w, page = _page(qapp, FakeClient(), GamesPage)
    _wait(qapp, lambda: page.list.count() == 2)
    assert "1 game" in page.through.text()   # Dota 2 is not through Bass yet
    assert page.add_all_btn.text() == "Put every game through Bass"
    page.add_all_btn.click()
    assert not page.add_all_btn.isEnabled() and "Adding" in page.status.text()   # busy while it runs
    _wait(qapp, lambda: "now starts through Bass" in page.status.text())
    assert ("add_all",) in w.client.calls
    _wait(qapp, lambda: page.add_all_btn.isEnabled())


def test_games_page_add_all_says_quit_steam_only_when_steam_runs(qapp):
    from bass_cc.pages.games import GamesPage

    class Running(FakeClient):
        def game_add_all_argv(self): return _py_exit(4, "")
    _w, page = _page(qapp, Running(), GamesPage)
    page.add_all_btn.click()
    _wait(qapp, lambda: "Quit Steam" in page.status.text())

    class NoUser(FakeClient):
        def game_add_all_argv(self): return _py_exit(3, "")
    _w, page = _page(qapp, NoUser(), GamesPage)
    page.add_all_btn.click()
    _wait(qapp, lambda: "log in" in page.status.text())
    assert "Quit Steam" not in page.status.text()

    # exit 1 (a file could not be changed) and anything else is not "Steam is open"
    for code in (1, 2):
        class Broken(FakeClient):
            def game_add_all_argv(self): return _py_exit(code, "")
        _w, page = _page(qapp, Broken(), GamesPage)
        page.add_all_btn.click()
        _wait(qapp, lambda: "did not work" in page.status.text())
        assert "Quit Steam" not in page.status.text() and f"exit {code}" in page.status.text()
        assert page.add_all_btn.isEnabled()


def test_games_page_reset_form_turns_boost_back_on(qapp):
    from bass_cc.pages.games import GamesPage
    _w, page = _page(qapp, FakeClient(), GamesPage)
    page.boost.setChecked(False)
    page._reset_form()
    assert page.boost.isChecked() and page.surround.isChecked()
    assert not page.mangohud.isChecked() and not page.framegen.isChecked() and not page.dlss.isChecked()


def test_games_page_game_start_window_switch(qapp):
    from bass_cc.pages.games import GamesPage

    class Off(FakeClient):
        def game_prompt(self): return False
    w, page = _page(qapp, Off(), GamesPage)
    _wait(qapp, lambda: page.list.count() == 2)
    assert not page.prompt.isChecked()
    page.prompt.click()
    _wait(qapp, lambda: ("prompt", True) in w.client.calls)
    assert ("prompt", True) in w.client.calls


def test_extras_page_voice_and_shortcuts(qapp):
    from bass_cc.pages.extras import ExtrasPage
    w, page = _page(qapp, FakeClient(), ExtrasPage)
    _wait(qapp, lambda: page.voice.isChecked())
    assert "Meta+Z" in page.voice_keys.text() and "Meta+Ctrl+B" in page.voice_keys.text()
    assert page.voice_note.isHidden()
    page.voice.click()
    _wait(qapp, lambda: ("voice", False) in w.client.calls)
    assert ("voice", False) in w.client.calls


def test_extras_page_voice_needs_its_packages(qapp):
    from bass_cc.pages.extras import ExtrasPage

    class NoModel(FakeClient):
        def voice(self): return VoiceStatus(enabled=False, key="none", model=False, vosk=True)
    _w, page = _page(qapp, NoModel(), ExtrasPage)
    _wait(qapp, lambda: not page.voice_note.isHidden())
    assert "Updates" in page.voice_note.text() and "INSTALL.md" in page.voice_note.text()
    assert "pacman -S" not in page.voice_note.text()
    assert not page.voice.isChecked()


def test_extras_page_checks_every_sound(qapp):
    import json
    import sys
    from bass_cc.pages.extras import ExtrasPage
    out = json.dumps({"player": "pw-play", "events": [
        {"event": "bell", "file": "/usr/share/sounds/Bass/stereo/bell.oga", "custom": False, "played": True},
        {"event": "bass-voice-ok", "file": None, "custom": False, "played": False}]})

    class Check(FakeClient):
        def sound_check_argv(self): return [sys.executable, "-c", f"print({out!r}); raise SystemExit(1)"]
    _w, page = _page(qapp, Check(), ExtrasPage)
    assert page.check_sounds_btn.text() == "Check sounds"
    page.check_sounds_btn.click()
    _wait(qapp, lambda: "bass-voice-ok" in page.sounds_label.text())
    assert "1" in page.sounds_label.text() and "bass-voice-ok" in page.sounds_label.text()
    assert page.check_sounds_btn.isEnabled()


def test_games_page_lists_games_when_the_window_setting_cannot_be_read(qapp):
    from bass_cc.pages.games import GamesPage

    class Broken(FakeClient):
        def game_prompt(self): raise BassError("bass game prompt failed (exit 1)")
    _w, page = _page(qapp, Broken(), GamesPage)
    _wait(qapp, lambda: page.list.count() == 2)
    assert page.list.count() == 2 and not page.prompt.isEnabled()


def test_sound_page_updates_1_2_sound_on_load_and_offers_update_now(qapp):
    from bass_cc.pages.sound import SoundPage

    class Waiting(FakeClient):
        def hear(self): return HearStatus(hear=True, surround=True, eq=True, live=False)
    w, page = _page(qapp, Waiting(), SoundPage)
    _wait(qapp, lambda: page.update_btn.isVisibleTo(page))
    assert ("migrate",) in w.client.calls
    assert "next time you log in" in page.update_note.text()
    assert page.update_btn.text() == "Update now (restarts sound)"
    page.update_btn.click()
    _wait(qapp, lambda: ("update_now",) in w.client.calls)
    assert ("update_now",) in w.client.calls


def test_sound_page_no_7_1_update_note_for_an_eq_only_setup(qapp):
    from bass_cc.pages.sound import SoundPage

    class EqOnly(FakeClient):
        def hear(self): return HearStatus(hear=True, surround=False, eq=True, live=False)
    _w, page = _page(qapp, EqOnly(), SoundPage)
    _wait(qapp, lambda: page.setup_btn.isVisibleTo(page))
    assert not page.update_note.isVisibleTo(page) and not page.update_btn.isVisibleTo(page)


def test_sound_page_no_update_note_when_live_unknown_or_just_set_up(qapp):
    from bass_cc.pages.sound import SoundPage

    class Unknown(FakeClient):
        def hear(self): return HearStatus(hear=True, surround=True, live=None)
    _w, page = _page(qapp, Unknown(), SoundPage)
    _wait(qapp, lambda: page.off_btn.isVisibleTo(page))
    assert not page.update_btn.isVisibleTo(page)

    class Slow(FakeClient):  # the sinks are still coming up right after a restart
        def hear(self):
            done = ("hear", True) in self.calls
            return HearStatus(hear=done, surround=done, live=False if done else None)
    w, page = _page(qapp, Slow(), SoundPage)
    _wait(qapp, lambda: page.setup_btn.isVisibleTo(page))
    page.setup_btn.click()
    _wait(qapp, lambda: page.off_btn.isVisibleTo(page))
    assert not page.update_btn.isVisibleTo(page)


def test_extras_page_survives_a_failing_voice_status(qapp):
    from bass_cc.pages.extras import ExtrasPage

    class Broken(FakeClient):
        def voice(self): raise BassError("bass voice status failed (exit 1)")
    _w, page = _page(qapp, Broken(), ExtrasPage)
    _wait(qapp, lambda: page.boot_sound.isChecked())
    assert page.boot_sound.isChecked() and page.discord.isChecked()
    assert not page.voice.isEnabled()


@pytest.fixture
def bass_icon_theme(tmp_path):
    """The bass-* SVGs as an icon theme, like bass-branding installs them."""
    from pathlib import Path
    from PySide6.QtGui import QIcon
    src = Path(__file__).resolve().parents[2] / "packages" / "bass-branding" / "icons"
    apps = tmp_path / "hicolor" / "scalable" / "apps"
    apps.mkdir(parents=True)
    (tmp_path / "hicolor" / "index.theme").write_text(
        "[Icon Theme]\nName=hicolor\nDirectories=scalable/apps\n"
        "[scalable/apps]\nSize=24\nMinSize=8\nMaxSize=512\nType=Scalable\n")
    for f in src.glob("*.svg"):
        (apps / f.name).write_bytes(f.read_bytes())
    old_paths, old_name = QIcon.themeSearchPaths(), QIcon.themeName()
    QIcon.setThemeSearchPaths([str(tmp_path)])
    QIcon.setThemeName("hicolor")
    yield
    QIcon.setThemeSearchPaths(old_paths)
    QIcon.setThemeName(old_name)


def _opaque_colours(img):
    return {(img.pixelColor(x, y).red(), img.pixelColor(x, y).green(), img.pixelColor(x, y).blue())
            for x in range(img.width()) for y in range(img.height()) if img.pixelColor(x, y).alpha() > 200}


def test_sidebar_bass_icons_stay_visible_on_the_selected_row(qapp, bass_icon_theme):
    from PySide6.QtCore import QSize
    from PySide6.QtGui import QIcon, QPalette
    from bass_cc.app import ControlCenter
    w = ControlCenter(FakeClient())
    hl = w.nav.palette().color(QPalette.HighlightedText)
    icon = w.nav.item(1).icon()  # Games: bass-game
    for mode in (QIcon.Selected, QIcon.Active):
        assert _opaque_colours(icon.pixmap(QSize(22, 22), mode).toImage()) == {(hl.red(), hl.green(), hl.blue())}
    assert (0x8b, 0x5c, 0xf6) in _opaque_colours(icon.pixmap(QSize(22, 22), QIcon.Normal).toImage())


def test_sidebar_rows_line_up_without_a_theme_icon(qapp):
    from PySide6.QtCore import QSize
    from bass_cc.app import ControlCenter
    w = ControlCenter(FakeClient())
    for i in range(w.nav.count()):
        ic = w.nav.item(i).icon()
        assert not ic.isNull(), w.nav.item(i).text()
        assert ic.actualSize(QSize(22, 22)) == QSize(22, 22)


# -- 1.6-3 ----------------------------------------------------------------------------

def test_only_the_open_page_is_made_and_it_is_kept(qapp):
    from bass_cc.app import ControlCenter
    w = ControlCenter(FakeClient())
    assert list(w.pages.made) == [0]
    w.nav.setCurrentRow(3)
    first = w.pages[3]
    w.nav.setCurrentRow(0)
    w.nav.setCurrentRow(3)
    assert sorted(w.pages.made) == [0, 3] and w.pages[3] is first
    assert w.stack.currentWidget().widget() is first
    _wait(qapp, lambda: False, 0.2)


def test_banner_when_the_disk_check_found_damage(qapp, tmp_path, monkeypatch):
    from bass_cc.app import ControlCenter
    monkeypatch.setenv("BASS_ROOT", str(tmp_path))
    (tmp_path / "var/lib/bass").mkdir(parents=True)
    f = tmp_path / "var/lib/bass/disk-check"
    f.write_text("bad 1767250000\n")
    w = ControlCenter(FakeClient())
    _wait(qapp, lambda: not w.banner.isHidden())
    assert "damaged" in w.banner.text()
    f.write_text("ok 1767250000\n")
    w = ControlCenter(FakeClient())
    _wait(qapp, lambda: False, 0.3)
    assert w.banner.isHidden()
