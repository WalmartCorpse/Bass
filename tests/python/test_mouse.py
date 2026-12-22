import math
import threading

import pytest

pytest.importorskip("PySide6")

from PySide6.QtWidgets import QApplication

from bass_cc.client import BassClient
from bass_cc.swipe import split_swipes, tilt

RETRY = "Try again, a bit more steadily"


def swipes_at(deg, n=10, width=400, both=False):
    """n swipes tilted deg up-right (screen y grows downwards)."""
    out = []
    for i in range(n):
        dx, dy = width, -width * math.tan(math.radians(deg))
        out.append((-dx, -dy) if both and i % 2 else (dx, dy))
    return out


def test_tilt_of_10_swipes_at_7_up_right_is_plus_7():
    r = tilt(swipes_at(7))
    assert r.ok and r.degrees == pytest.approx(7) and r.reason == ""


def test_right_to_left_swipes_are_flipped():
    r = tilt(swipes_at(7, both=True))
    assert r.ok and r.degrees == pytest.approx(7)
    assert tilt(swipes_at(-5, both=True)).degrees == pytest.approx(-5)


@pytest.mark.parametrize("swipes", [
    swipes_at(7, n=7),
    swipes_at(7, n=9) + [(250, -30)],
    swipes_at(-8, n=5) + swipes_at(8, n=5),
    [],
])
def test_unsteady_or_too_few_swipes_ask_to_try_again(swipes):
    r = tilt(swipes)
    assert not r.ok and r.reason == RETRY


def test_split_ends_a_swipe_on_a_direction_flip():
    pts = [(0, 0, 100), (10, 200, 90), (20, 400, 80), (30, 200, 90), (40, 0, 100)]
    assert split_swipes(pts) == [(400, -20), (-400, 20)]


def test_split_ends_a_swipe_on_150_ms_still():
    pts = [(0, 0, 0), (10, 100, 0), (159, 200, 0), (309, 300, 0)]
    assert split_swipes(pts) == [(200, 0), (100, 0)]
    # repeating the same position is not motion
    assert split_swipes([(0, 0, 0), (10, 100, 0), (100, 100, 0), (200, 200, 0)]) == [(100, 0), (100, 0)]


# -- client ----------------------------------------------------------------

class Calls:
    def __init__(self, replies=None):
        self.argv, self.replies = [], replies or {}

    def __call__(self, argv):
        self.argv.append(argv)
        return self.replies.get(argv[2], (0, ""))


def test_client_argv_and_exit_codes():
    out = Calls({"status": (0, '{"device":"event9","name":"G703","rotation":353,"rotation_works":null,"piper":true}'),
                 "list": (0, '{"mice":[{"sysname":"event9","name":"G703"}]}')})
    err = Calls({"test-end": (1, "bass: KWin could not be reached.\n"), "undo": (3, "Nothing to undo.\n")})
    c = BassClient(out, err)
    s = c.mouse_status("event9")
    assert s.device == "event9" and s.rotation == 353 and s.rotation_works is None and s.piper
    assert out.argv[-1] == ["bass", "mouse", "status", "--device", "event9", "--json"]
    assert c.mouse_list() == [("event9", "G703")]
    assert c.mouse_test_end() == "KWin could not be reached."
    assert c.mouse_undo("event9") == "Nothing to undo."
    assert c.mouse_test_begin(None) == "" and c.mouse_test_apply(353, "event9") == ""
    assert err.argv[-1] == ["bass", "mouse", "test-apply", "353", "--device", "event9"]
    with pytest.raises(ValueError):
        c.mouse_accel("turbo", None)
    argv = c.mouse_piper_argv()
    assert argv[-3:] == ["bass", "mouse", "piper"]


# -- page ------------------------------------------------------------------

from bass_cc.client import MouseStatus  # noqa: E402


class FakeMouse(BassClient):
    def __init__(self, mice=1, end_error="", **st):
        self.calls, self.mice, self.end_error = [], mice, end_error
        base = dict(device="event9", name="Logitech G703", quirk=True, rotation_supported=True, accel="flat")
        base.update(st)
        self.st = base

    def mouse_status(self, device=None):
        if self.mice == 2 and device is None:
            return MouseStatus(choose=True)
        return MouseStatus(**{**self.st, "device": device or self.st["device"]})

    def mouse_list(self):
        return [("event9", "Logitech G703"), ("event4", "Other Mouse")]

    def mouse_prepare(self, device):
        self.calls.append(("prepare", device))
        self.st.update(quirk=True, relogin_needed=True)

    def mouse_test_begin(self, device):
        self.calls.append(("begin", device))
        return ""

    def mouse_test_end(self):
        self.calls.append(("end",))
        return self.end_error

    def mouse_test_apply(self, deg, device):
        self.calls.append(("apply", deg, device))
        return ""

    def mouse_undo(self, device):
        self.calls.append(("undo", device))
        return ""

    def mouse_accel(self, preset, device):
        self.calls.append(("accel", preset, device))


@pytest.fixture(scope="module")
def qapp():
    return QApplication.instance() or QApplication([])


def settle(qapp):
    from PySide6.QtCore import QThreadPool
    for _ in range(3):
        QThreadPool.globalInstance().waitForDone(2000)
        qapp.processEvents()


def make(qapp, client):
    from bass_cc.pages.mouse import MousePage
    page = MousePage(client)
    page.refresh()
    settle(qapp)
    return page


def test_page_sits_after_sound_with_its_own_icon():
    from bass_cc.app import PAGES
    from bass_cc.pages.mouse import MousePage
    from bass_cc.pages.sound import SoundPage
    assert PAGES.index(MousePage) == PAGES.index(SoundPage) + 1
    assert MousePage.icon == "bass-mouse"


def test_opening_the_page_recovers_an_interrupted_swipe_test(qapp):
    c = FakeMouse()
    make(qapp, c)
    assert c.calls == [("end",)]
    page = make(qapp, FakeMouse(end_error="KWin could not be reached."))
    assert "KWin could not be reached." in page.status.text()


def test_not_prepared_then_log_out(qapp):
    c = FakeMouse(quirk=False, rotation_supported=False)
    page = make(qapp, c)
    assert page.setup_btn.text() == "Set up straightening" and not page.setup_btn.isHidden()
    assert page.straighten.isHidden()
    page.setup_btn.click()
    settle(qapp)
    assert ("prepare", "event9") in c.calls
    assert page.state.text() == "Log out and back in once, then come back here."
    assert page.setup_btn.isHidden() and page.straighten.isHidden()


def test_prepared_but_unsupported_says_rotation_stopped(qapp):
    page = make(qapp, FakeMouse(rotation_supported=False))
    assert page.state.text() == "Rotation stopped working after an update"
    assert page.straighten.isHidden() and page.setup_btn.isHidden()


def test_ignored_rotation_hides_the_slider(qapp):
    page = make(qapp, FakeMouse(rotation_works=False))
    assert page.state.text() == "Your system ignored the straightening for this mouse"
    assert page.straighten.isHidden() and page.setup_btn.isHidden()


def swipe(box, n, deg):
    """A move to the left edge, n swipes back and forth, then the start of one
    more (which ends the n-th)."""
    rise = 400 * math.tan(math.radians(deg))
    box.add_point(0, 200, 100)
    box.add_point(5, 0, 100)
    for i in range(1, n + 1):
        box.add_point(i * 10, 400 if i % 2 else 0, 100 - rise if i % 2 else 100)
    box.add_point((n + 1) * 10, 0 if n % 2 else 400, 100)


def start_test(qapp, page):
    page.box.clicked.emit()
    settle(qapp)
    assert page.testing


def test_swipe_test_offers_apply_and_undo(qapp):
    c = FakeMouse(rotation=355)
    page = make(qapp, c)
    assert not page.straighten.isHidden() and page.slider.value() == -5
    assert (page.slider.minimum(), page.slider.maximum()) == (-30, 30)
    c.calls.clear()
    start_test(qapp, page)
    assert c.calls == [("begin", "event9")]
    swipe(page.box, 10, 7)  # 10 swipes finish by themselves
    settle(qapp)
    assert c.calls == [("begin", "event9"), ("end",)]
    assert page.result.text() == "Your swipes tilt 7° up-right. Straighten them?"
    assert not page.apply_btn.isHidden() and not page.undo_btn.isHidden()
    page.apply_btn.click()
    settle(qapp)
    assert ("apply", 2, "event9") in c.calls  # (355 + 7) mod 360
    page.undo_btn.click()
    settle(qapp)
    assert ("undo", "event9") in c.calls


def test_the_move_to_the_edge_is_not_a_swipe(qapp):
    page = make(qapp, FakeMouse())
    start_test(qapp, page)
    page.box.add_point(0, 500, 100)
    page.box.add_point(5, 0, 300)   # wide and steep, but only getting into place
    page.box.add_point(10, 400, 300)
    assert page.box.swipes() == [(400, 0)]


def test_leaving_the_box_keeps_the_last_swipe(qapp):
    c = FakeMouse()
    page = make(qapp, c)
    start_test(qapp, page)
    for t, x in ((0, 200), (5, 0), (10, 400), (20, 0)):
        page.box.add_point(t, x, 100)
    assert len(page.box.swipes(finished=True)) == 1
    page.box.leaveEvent(None)
    assert len(page.box.swipes(finished=True)) == 2
    # the 10th swipe runs out of the box: that finishes the test
    start = make(qapp, c)
    start_test(qapp, start)
    swipe(start.box, 9, 7)
    start.box.leaveEvent(None)
    settle(qapp)
    assert not start.testing and "7° up-right" in start.result.text()


def test_a_second_click_finishes_an_unsteady_test(qapp):
    c = FakeMouse()
    page = make(qapp, c)
    c.calls.clear()
    start_test(qapp, page)
    swipe(page.box, 3, 7)
    page.box.clicked.emit()
    settle(qapp)
    assert c.calls == [("begin", "event9"), ("end",)]
    assert page.result.text() == RETRY and page.apply_btn.isHidden()


def test_leaving_the_page_ends_the_test(qapp):
    c = FakeMouse()
    page = make(qapp, c)
    page.show()
    settle(qapp)
    c.calls.clear()
    start_test(qapp, page)
    page.hide()
    settle(qapp)
    assert c.calls == [("begin", "event9"), ("end",)]
    assert not page.testing


class Slow(FakeMouse):
    """test-begin and test-apply wait until the gate opens."""

    def __init__(self, **kw):
        super().__init__(**kw)
        self.gate = threading.Event()

    def mouse_test_begin(self, device):
        self.gate.wait(5)
        return super().mouse_test_begin(device)

    def mouse_test_apply(self, deg, device):
        self.gate.wait(5)
        return super().mouse_test_apply(deg, device)


def test_a_second_apply_is_ignored_while_one_is_in_flight(qapp):
    c = Slow()
    page = make(qapp, c)
    c.calls.clear()
    page.slider.setValue(5)
    for w in (page.slider, page.apply_btn, page.undo_btn, page.box, *page.accel_btns.values()):
        assert not w.isEnabled()
    page.slider.setValue(6)
    page._apply_suggested()
    page.undo()
    page.box.clicked.emit()
    c.gate.set()
    settle(qapp)
    assert c.calls == [("apply", 5, "event9")]
    assert page.slider.isEnabled() and page.box.isEnabled()


def test_left_while_starting_ends_the_test_when_begin_returns(qapp):
    c = Slow()
    page = make(qapp, c)
    page.show()
    settle(qapp)
    c.calls.clear()
    page.box.clicked.emit()  # returns at once: the UI is not blocked
    assert not page.testing and not page.box.isEnabled()
    page.box.clicked.emit()
    page.hide()
    assert c.calls == []
    c.gate.set()
    settle(qapp)
    assert c.calls == [("begin", "event9"), ("end",)] and not page.testing


@pytest.mark.parametrize("starting", [True, False])
def test_closing_the_window_ends_the_test(qapp, starting):
    c = Slow()
    page = make(qapp, c)
    c.calls.clear()
    if not starting:
        c.gate.set()
        start_test(qapp, page)
    else:
        page.box.clicked.emit()
        threading.Timer(0.1, c.gate.set).start()
    qapp.aboutToQuit.emit()  # no event processing afterwards
    assert c.calls == [("begin", "event9"), ("end",)]


def test_a_failed_begin_is_followed_by_test_end(qapp):
    class Failing(FakeMouse):
        def mouse_test_begin(self, device):
            super().mouse_test_begin(device)
            return "a swipe test could not start"

    c = Failing()
    page = make(qapp, c)
    c.calls.clear()
    page.box.clicked.emit()
    settle(qapp)
    assert c.calls == [("begin", "event9"), ("end",)]
    assert not page.testing and "could not start" in page.status.text()


def test_piper_button_off_while_piper_runs(qapp, monkeypatch):
    import bass_cc.pages.mouse as m
    finish = []
    monkeypatch.setattr(m, "run_process", lambda argv, done, parent: finish.append(done))
    page = make(qapp, FakeMouse(piper=True))
    page.piper_btn.click()
    page.accel_btns["flat"].click()
    settle(qapp)
    assert not page.piper_btn.isEnabled()
    finish[0](0, "")
    settle(qapp)
    assert page.piper_btn.isEnabled()


def test_slider_applies_the_angle(qapp):
    c = FakeMouse()
    page = make(qapp, c)
    page.slider.setValue(-10)
    settle(qapp)
    assert ("apply", 350, "event9") in c.calls


def test_three_acceleration_buttons_flat_recommended(qapp):
    c = FakeMouse(accel="gentle")
    page = make(qapp, c)
    texts = [b.text() for b in page.accel_btns.values()]
    assert texts == ["Flat (no acceleration, recommended)", "Gentle", "Classic"]
    assert [b.isChecked() for b in page.accel_btns.values()] == [False, True, False]
    page.accel_btns["classic"].click()
    settle(qapp)
    assert ("accel", "classic", "event9") in c.calls
    assert not any(b.isChecked() for b in make(qapp, FakeMouse(accel="custom")).accel_btns.values())


def test_piper_button_only_when_supported(qapp):
    assert make(qapp, FakeMouse()).piper_btn.isHidden()
    assert not make(qapp, FakeMouse(piper=True)).piper_btn.isHidden()


def test_two_mice_get_a_picker_by_name(qapp):
    c = FakeMouse(mice=2)
    page = make(qapp, c)
    assert not page.picker.isHidden()
    assert [page.picker.itemText(i) for i in range(page.picker.count())] == ["Logitech G703", "Other Mouse"]
    page.picker.setCurrentIndex(1)
    page.picker.activated.emit(1)
    settle(qapp)
    page.accel_btns["flat"].click()
    settle(qapp)
    assert ("accel", "flat", "event4") in c.calls
    assert make(qapp, FakeMouse()).picker.isHidden()


def test_no_mouse_hides_the_controls(qapp):
    page = make(qapp, FakeMouse(device=None, name=""))
    assert "No mouse found" in page.state.text()
    assert page.controls.isHidden()


def test_raw_input_note_shown(qapp):
    page = make(qapp, FakeMouse())
    assert "raw input" in page.note.text() and not page.note.isHidden()
