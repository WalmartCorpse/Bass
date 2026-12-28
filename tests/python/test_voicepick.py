"""The "Which one?" list (bass_cc.voicepick)."""
import os

import pytest

pytest.importorskip("PySide6")
from PySide6.QtCore import Qt  # noqa: E402
from PySide6.QtTest import QTest  # noqa: E402
from PySide6.QtWidgets import QApplication  # noqa: E402


@pytest.fixture(scope="module")
def qapp():
    return QApplication.instance() or QApplication([])


@pytest.fixture
def win(qapp, tmp_path):
    from bass_cc.voicepick_window import PickWindow
    f = tmp_path / "list"
    f.write_text("".join(f"cf:{i}\tPack {i}\tMinecraft 1.20.1\n" for i in range(1, 13)))
    w = PickWindow(str(f), 60)
    w.show()
    w.file = f
    return w


def test_click(win):
    win.list.itemClicked.emit(win.list.item(2))
    assert win.picked == "cf:3"


def test_type_a_two_digit_number(win):
    QTest.keyClicks(win, "12")
    QTest.keyClick(win, Qt.Key_Return)
    assert win.picked == "cf:12"


def test_a_number_that_is_not_there_starts_over(win):
    QTest.keyClicks(win, "95")  # 9, then 95 is too many: 5
    QTest.keyClick(win, Qt.Key_Return)
    assert win.picked == "cf:5"


def test_enter_without_a_choice_and_escape_pick_nothing(win):
    QTest.keyClick(win, Qt.Key_Return)
    assert win.isVisible() and win.picked is None
    QTest.keyClick(win, Qt.Key_Escape)
    assert not win.isVisible() and win.picked is None


def test_gets_shorter_while_it_is_open(win):
    new = win.file.with_suffix(".new")
    new.write_text("cf:4\tPack 4\t\ncf:9\tPack 9\t\n")
    os.replace(new, win.file)
    win.reload()
    assert win.list.count() == 2
    QTest.keyClicks(win, "2")
    QTest.keyClick(win, Qt.Key_Return)
    assert win.picked == "cf:9"


def test_bad_arguments_and_a_missing_list_do_not_look_like_a_choice(qapp, tmp_path):
    from bass_cc import voicepick
    assert voicepick.main(["x", "--list"]) == 2
