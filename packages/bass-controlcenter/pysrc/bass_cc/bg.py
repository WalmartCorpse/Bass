"""Run blocking callables off the UI thread; run commands with QProcess."""

from __future__ import annotations

from typing import Callable

from PySide6.QtCore import QObject, QProcess, QRunnable, QThreadPool, Signal


class _Bridge(QObject):
    done = Signal(object, object)  # result, error


class _Job(QRunnable):
    def __init__(self, fn: Callable, bridge: _Bridge):
        super().__init__()
        self.fn, self.bridge = fn, bridge

    def run(self):
        try:
            self.bridge.done.emit(self.fn(), None)
        except Exception as e:  # shown by the caller, never crashes the UI
            self.bridge.done.emit(None, e)


_keep: set = set()


def call_async(fn: Callable, callback: Callable[[object, object], None], parent: QObject | None = None):
    """Run fn() in the thread pool; callback(result, error) runs on the UI thread."""
    bridge = _Bridge(parent)
    _keep.add(bridge)

    def finish(result, error):
        _keep.discard(bridge)
        callback(result, error)

    bridge.done.connect(finish)
    QThreadPool.globalInstance().start(_Job(fn, bridge))


def start_detached(argv: list[str]) -> bool:
    """Start argv with no waiting (apps, Konsole windows)."""
    return QProcess.startDetached(argv[0], argv[1:])


def run_process(argv: list[str], on_finished: Callable[[int, str], None], parent: QObject | None = None,
                merged: bool = False) -> QProcess:
    """Run argv in the background; on_finished(exit_code, stdout). merged: stderr
    is in the output too, for commands whose message the page shows."""
    p = QProcess(parent)
    if merged:
        p.setProcessChannelMode(QProcess.MergedChannels)
    fired = []

    def once(code: int, out: str):
        if not fired:
            fired.append(1)
            on_finished(code, out)

    p.finished.connect(lambda code, _status: once(code, bytes(p.readAllStandardOutput()).decode(errors="replace")))
    p.errorOccurred.connect(lambda _e: once(127, "") if p.state() == QProcess.NotRunning else None)
    p.start(argv[0], argv[1:])
    return p
