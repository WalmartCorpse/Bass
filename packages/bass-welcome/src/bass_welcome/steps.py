"""Welcome flow logic (no Qt, so it is easy to test)."""

from __future__ import annotations

import os
from pathlib import Path

STEPS = ["intro", "display", "steam", "discord", "goxlr", "backup", "ma3", "done"]
SKIPPABLE = {"backup", "ma3"}


def default_marker() -> Path:
    base = os.environ.get("XDG_CONFIG_HOME") or str(Path.home() / ".config")
    return Path(base) / "bass" / "welcome-done"


class WelcomeFlow:
    steps: list[str] = list(STEPS)

    def __init__(self, state_path: Path | None = None):
        self.state_path = Path(state_path) if state_path else default_marker()
        self.index = 0

    @property
    def current(self) -> str:
        return self.steps[self.index]

    def next(self) -> str:
        if self.index < len(self.steps) - 1:
            self.index += 1
        return self.current

    def can_skip(self) -> bool:
        return self.current in SKIPPABLE

    def skip(self) -> str:
        if not self.can_skip():
            raise ValueError(f"step '{self.current}' cannot be skipped")
        return self.next()

    def back(self) -> str:
        if self.index > 0:
            self.index -= 1
        return self.current

    @property
    def is_done(self) -> bool:
        return self.state_path.exists()

    def finish(self) -> None:
        self.state_path.parent.mkdir(parents=True, exist_ok=True)
        self.state_path.write_text("done\n")
