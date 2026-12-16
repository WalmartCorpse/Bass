

import pytest

pytest.importorskip("PySide6")

from PySide6.QtWidgets import QApplication

from bass_cc.client import (AudioStatus, BackupStatus, BassClient, BootReportStatus,
                            FanStatus, GameInfo, GameProfile, HearStatus, NetStatus, SecurityStatus,
                            Snapshot, SoundStatus, StartupApp)


class FakeClient(BassClient):
    def __init__(self, failed=False):
        self.failed = failed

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
    def games(self): return [GameInfo("1422450", "Deadlock", True), GameInfo("570", "Dota 2")]
    def game(self, appid): return GameProfile(appid, boost=appid == "1422450", ultrawide="center",
                                              fps_cap="auto" if appid == "1422450" else "off")
    def hw_report(self): return "RAM: 3600 MT/s. Good."
    def display_report(self): return "DP-1 (game screen): 2560x1080 @ 200 Hz, adaptive sync automatic, primary"
    def display_best(self): self.best_called = True
    def discord_rpc(self): return True
    def fan(self): return FanStatus(control=True, boost_link=True)
    def startup(self): return [StartupApp("steam", "Steam", False), StartupApp("goxlr", "GoXLR Utility", True)]


@pytest.fixture(scope="module")
def qapp():
    return QApplication.instance() or QApplication([])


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
    assert page.hear.isChecked() and page.show_quiet.isChecked()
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
    assert by_title["Extras"] == "bass-hear"
    for P in PAGES:
        assert P.icon, P.title
        if P.icon.startswith("bass-"):
            assert (icons / f"{P.icon}.svg").is_file(), P.icon
    from PySide6.QtCore import Qt
    w = ControlCenter(FakeClient())
    assert [w.nav.item(i).data(Qt.UserRole) for i in range(w.nav.count())] == [P.icon for P in PAGES]
