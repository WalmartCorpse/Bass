"""bass-game-start's usage path needs no Qt (CI's archlinux container has no PySide6)."""
from __future__ import annotations

import ast
import os
import subprocess
import sys
from pathlib import Path

CC = Path(__file__).resolve().parents[2] / "packages" / "bass-controlcenter"


def _launcher(tmp_path, *args):
    """Run the real launcher with a PySide6 that fails to import."""
    fake = tmp_path / "fake" / "PySide6"
    fake.mkdir(parents=True)
    (fake / "__init__.py").write_text("raise ImportError('PySide6 is broken')\n")
    env = dict(os.environ, PYTHONPATH=f"{tmp_path / 'fake'}{os.pathsep}{CC / 'pysrc'}", QT_QPA_PLATFORM="offscreen")
    return subprocess.run([sys.executable, str(CC / "bass-game-start"), *args], env=env,
                          capture_output=True, text=True, timeout=30)


def test_bad_arguments_are_usage_and_exit_2_without_pyside6(tmp_path):
    for i, args in enumerate(([], ["../x"], ["0"], ["1", "2"])):
        p = _launcher(tmp_path / str(i), *args)
        assert p.returncode == 2, p.stderr
        assert "usage" in p.stderr


def test_broken_pyside6_with_a_good_appid_exits_2_not_0(tmp_path):
    p = _launcher(tmp_path, "570")
    assert p.returncode == 2, p.stderr
    assert "PySide6 is broken" in p.stderr


def test_the_entry_module_does_not_import_qt_at_the_top():
    src = (CC / "pysrc" / "bass_cc" / "gamestart_entry.py").read_text()
    top = [n for n in ast.parse(src).body if isinstance(n, (ast.Import, ast.ImportFrom))]
    assert not [n for n in top if "PySide6" in ast.dump(n) or "gamestart" in ast.dump(n)]
