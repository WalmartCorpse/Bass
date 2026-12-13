"""Bass Welcome window. Autostarts once; exits immediately if already done."""

from __future__ import annotations

import json
import subprocess
import sys

from .steps import WelcomeFlow


def detect_outputs(runner=subprocess.run) -> list[str]:
    """Best-effort 'name WxH@Hz' lines from kscreen-doctor -j. Never raises."""
    try:
        p = runner(["kscreen-doctor", "-j"], capture_output=True, text=True, timeout=10, check=False)
        data = json.loads(p.stdout)
    except (OSError, ValueError, subprocess.SubprocessError):
        return []
    lines = []
    for o in data.get("outputs", []):
        if not o.get("enabled", True):
            continue
        cur = o.get("currentModeId")
        mode = next((m for m in o.get("modes", []) if m.get("id") == cur), None)
        if mode:
            size = mode.get("size", {})
            vrr = {0: "never", 1: "always", 2: "automatic"}.get(o.get("vrrPolicy"))
            lines.append(f"{o.get('name', '?')}: {size.get('width')}x{size.get('height')} "
                         f"@ {round(mode.get('refreshRate', 0))} Hz"
                         + (f", adaptive sync: {vrr}" if vrr else ""))
        else:
            lines.append(str(o.get("name", "?")))
    return lines


def audio_line(runner=subprocess.run) -> str:
    """One line from `bass audio status --json`; best-effort, never raises."""
    try:
        p = runner(["bass", "audio", "status", "--json"], capture_output=True, text=True, timeout=15, check=False)
        d = json.loads(p.stdout)
        return f"GoXLR: {d.get('goxlr', 'not connected')} - {d.get('rate', 48000)} Hz"
    except (OSError, ValueError, subprocess.SubprocessError):
        return "GoXLR status unavailable."


TEXT = {
    "intro": "Welcome to Bass. A few quick steps and you are ready to play.",
    "display": "Check your screens look right. Bass picked sensible defaults.",
    "steam": "Steam is installed. Open it and sign in.",
    "discord": "Vesktop (Discord) is installed. Open it and sign in.",
    "goxlr": "Your GoXLR Mini mixer.",
    "backup": "Backups need a drive. You can set it up now, or later in the Control Center.",
    "ma3": "grandMA3 onPC: pick the installer .exe you downloaded from MA Lighting.",
    "done": "All set. Enjoy Bass. You can open this tour again from the Control Center.",
}


def main(argv: list[str] | None = None) -> int:
    argv = sys.argv[1:] if argv is None else argv
    flow = WelcomeFlow()
    # Autostart runs us at every login; the marker makes that a no-op. Checked
    # before Qt is imported so the check costs almost nothing.
    if "--autostart" in argv and flow.is_done:
        return 0

    from PySide6.QtWidgets import QApplication

    from .window import WelcomeWindow

    app = QApplication(sys.argv[:1])
    app.setDesktopFileName("org.bass.welcome")
    w = WelcomeWindow(flow)
    w.show()
    return app.exec()


if __name__ == "__main__":
    sys.exit(main())
