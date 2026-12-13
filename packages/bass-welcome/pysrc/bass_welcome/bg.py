"""Run blocking callables off the UI thread."""

from __future__ import annotations

from typing import Callable

from PySide6.QtCore import QObject, QRunnable, QThreadPool, Signal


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
