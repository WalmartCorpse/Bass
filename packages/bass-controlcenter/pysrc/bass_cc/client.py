"""BassClient: the only place the Control Center talks to the `bass` CLI.

Every call is an argv list (never a shell). The runner is injectable so tests
need no real system. Exit code 3 means "not available" and becomes a value
with available=False, never an exception.
"""

from __future__ import annotations

import json
import os
import subprocess
from dataclasses import dataclass, field
from typing import Callable

Runner = Callable[[list[str]], "tuple[int, str]"]

BASS = "bass"
TERMINAL = ["konsole", "--hold", "-e"]


def subprocess_runner(argv: list[str]) -> tuple[int, str]:
    """Run argv, return (exit code, stdout). Missing binary or timeout -> 3 / 1."""
    try:
        p = subprocess.run(argv, capture_output=True, text=True, timeout=60, check=False)
    except FileNotFoundError:
        return 3, ""
    except subprocess.TimeoutExpired:
        return 1, ""
    return p.returncode, p.stdout


def subprocess_error_runner(argv: list[str]) -> tuple[int, str]:
    """Like subprocess_runner, but returns stderr: for commands whose message
    the page shows."""
    try:
        p = subprocess.run(argv, capture_output=True, text=True, timeout=60, check=False)
    except FileNotFoundError:
        return 3, ""
    except subprocess.TimeoutExpired:
        return 1, ""
    return p.returncode, p.stderr


class BassError(Exception):
    """A bass command failed (exit 1/2) or printed unusable output."""


class SteamOpen(BassError):
    """bass game add --all refused (exit 4): Steam is running."""


class SteamNotSetUp(BassError):
    """bass game add --all: Steam has no user yet (exit 3)."""


@dataclass
class Snapshot:
    id: int
    date: str
    description: str


@dataclass
class BackupStatus:
    configured: bool = False
    available: bool = False
    last_success: str | None = None
    days_since: int | None = None
    warn: bool = True


@dataclass
class SecurityStatus:
    firewall: bool = False
    secureboot: bool = False
    setup_mode: bool = False
    encryption: bool = False
    apparmor: bool = False
    available: bool = True


@dataclass
class NetStatus:
    available: bool = True
    reason: str = ""
    iface: str = ""
    speed_mbps: int | None = None
    speed_ok: bool = True
    eee: bool = False
    dns: list[str] = field(default_factory=list)
    dot: bool = False


@dataclass
class AudioStatus:
    available: bool = True
    goxlr: str = "not connected"
    rate: int = 48000
    buffers: str = "safe"

    @property
    def goxlr_connected(self) -> bool:
        return self.goxlr == "connected"


@dataclass
class BootReportStatus:
    available: bool = True
    previous_boot_failed: bool = False
    report: str | None = None
    code: str | None = None


@dataclass
class Ma3Status:
    available: bool = True
    installed: bool = False
    version: str | None = None


@dataclass
class SoundStatus:
    available: bool = True
    theme: str = "Bass"
    boot_sound: bool = True
    custom: list[str] = field(default_factory=list)


@dataclass
class FanStatus:
    available: bool = True
    control: bool = False
    daemon: bool = False
    driver: bool = False
    boost_link: bool = False
    game: str = ""         # the game fan profile: ready | coolercontrol | off | failed
    game_reason: str = ""


@dataclass
class DiscordStatus:
    rpc: bool = False
    nvenc_text: str = ""


@dataclass
class HudStatus:
    """bass hud status: the second-monitor HUD."""
    hud: bool = True
    discord: bool = True
    screens: int = 0
    text: str = ""


@dataclass
class PrepareStatus:
    """bass prepare status: a game's shaders, built ahead of time."""
    state: str = "none"  # none|running|ready|stale|failed|stopped
    percent: int = 0
    text: str = ""


@dataclass
class VrStatus:
    installed: bool = False
    on: bool = False
    how: str = ""  # tailscale | usb while on
    text: str = ""


@dataclass
class OcStatus:
    """bass oc status: automatic overclocking."""
    state: str = "none"  # none|running|waiting|stopped|failed|on|off
    kept: bool = False   # there are settings to turn on or off
    summary: str = ""    # bass oc status, as people read it


@dataclass
class SpeedItem:
    id: str
    on: bool  # green dot, else grey
    text: str


@dataclass
class SpeedStatus:
    items: list[SpeedItem] = field(default_factory=list)
    shader_bytes: int = 0
    shader_note: bool = False  # so large that cleaning is worth offering
    tearing_supported: str = "unknown"  # yes | no | unknown (the graphics driver)


@dataclass
class ShapeStatus:
    """The ping stabiliser (bass net shape status)."""
    measured: bool = False
    line: dict | None = None
    text: str = ""


@dataclass
class StartupApp:
    name: str
    label: str
    on: bool


@dataclass
class CleanItem:
    id: str
    bytes: int
    detail: str
    in_total: bool = True  # False: a "start over" item, not extra space


@dataclass
class CleanReport:
    items: list[CleanItem] = field(default_factory=list)
    total_bytes: int = 0


STARTUP_APPS = ("steam", "vesktop", "easyeffects", "goxlr")

GAME_KEYS = ("args", "ultrawide", "mangohud", "boost", "surround", "sound", "framegen", "framegen_mult", "dlss",
             "fps_cap", "proton", "sched", "gpu_lock", "tearing", "ntsync", "priority", "proton_run",
             "stutter")


@dataclass
class GameInfo:
    appid: str
    name: str
    profile: bool = False
    through_bass: bool = False  # Steam starts it with bass-game %command%


@dataclass
class GameProfile:
    appid: str
    name: str = ""
    args: str = ""
    ultrawide: str = "off"
    mangohud: bool = False
    boost: bool = False
    framegen: bool = False
    framegen_mult: int = 2
    dlss: bool = False
    proton: str = ""
    fps_cap: str = "off"
    surround: bool = True     # the Bass 7.1 (SURROUND=1)
    sound: str = "auto"       # auto | competitive | full
    competitive: bool = False  # on Bass's competitive list (what auto follows)
    sched: str = "auto"       # auto | on | off (1.4)
    gpu_lock: str = "auto"
    tearing: str = "auto"
    ntsync: bool = True
    priority: bool = True
    stutter: bool = False     # watch for stutter causes (1.5)
    tuned: str = ""           # date `bass tune` last finished (written by tune only)
    proton_run: str = ""      # the Proton tool Bass found working (written by Bass)
    proton_run_label: str = ""  # its name for the owner
    winclass: str = ""        # the game's window class (written by Bass)
    ntsync_last: str = ""     # "in use" | "not in use" | "" (last run)
    effective: dict = field(default_factory=dict)  # what auto resolves to: sched, gpu_lock, tearing (bool)


@dataclass
class HearStatus:
    available: bool = True
    hear: bool = False
    surround: bool = False
    eq: bool = False
    live: bool | None = None  # the 1.3 game sinks exist in the sound server (None: unknown)

    @property
    def seven_one(self) -> bool:
        """The Bass 7.1 for games is set up (hear-better on, with surround)."""
        return self.available and self.hear and self.surround

    @property
    def waiting(self) -> bool:
        """Set up (or updated for 1.3) but not running yet: next login, or Update now."""
        return self.available and self.hear and self.live is False


@dataclass
class VoiceStatus:
    available: bool = True
    enabled: bool = False
    key: str = "none"
    model: bool = False
    vosk: bool = False
    listening: bool = False

    @property
    def ready(self) -> bool:
        """Both halves of the recogniser are installed."""
        return self.model and self.vosk


@dataclass
class MouseStatus:
    available: bool = True
    device: str | None = None
    name: str = ""
    choose: bool = False
    quirk: bool = False
    relogin_needed: bool = False
    rotation_supported: bool = False
    rotation: int = 0
    rotation_works: bool | None = None  # None: not tried in this login session
    accel: str | None = None
    piper: bool = False


MOUSE_ACCEL = ("flat", "gentle", "classic")


@dataclass
class SoundCheck:
    player: str | None = None
    events: list[dict] = field(default_factory=list)

    @property
    def played(self) -> int:
        return sum(1 for e in self.events if e.get("played") is True)

    @property
    def missing(self) -> list[str]:
        return [str(e.get("event")) for e in self.events if not e.get("file")]

    @property
    def failed(self) -> list[str]:
        """Had a file but did not play (only counts when there was a player)."""
        if not self.player:
            return []
        return [str(e.get("event")) for e in self.events if e.get("file") and e.get("played") is not True]

    @property
    def custom(self) -> list[str]:
        return [str(e.get("event")) for e in self.events if e.get("custom") is True]


def _pick(cls, data: dict, **overrides):
    names = cls.__dataclass_fields__.keys()
    kw = {k: v for k, v in data.items() if k in names}
    kw.update(overrides)
    return cls(**kw)


class BassClient:
    def __init__(self, runner: Runner = subprocess_runner, error_runner: Runner = subprocess_error_runner):
        self._run = runner
        self._run_err = error_runner

    # -- plumbing ---------------------------------------------------------
    def _json(self, *args: str) -> tuple[int, dict]:
        rc, out = self._run([BASS, *args, "--json"])
        if rc == 3:
            try:
                data = json.loads(out) if out.strip() else {}
            except ValueError:
                data = {}
            return 3, data if isinstance(data, dict) else {}
        if rc != 0:
            raise BassError(f"bass {' '.join(args)} failed (exit {rc})")
        try:
            data = json.loads(out)
        except ValueError as e:
            raise BassError(f"bass {' '.join(args)}: bad JSON") from e
        if not isinstance(data, dict):
            raise BassError(f"bass {' '.join(args)}: unexpected JSON")
        return 0, data

    def _do(self, *args: str) -> None:
        rc, _ = self._run([BASS, *args])
        if rc not in (0, 3):
            raise BassError(f"bass {' '.join(args)} failed (exit {rc})")

    def _do_strict(self, *args: str) -> None:
        """Like _do, but exit 3 (not available) is an error: for actions whose
        whole point is to set something up."""
        rc, _ = self._run([BASS, *args])
        if rc == 3:
            raise BassError(f"bass {' '.join(args)}: not available right now")
        if rc != 0:
            raise BassError(f"bass {' '.join(args)} failed (exit {rc})")

    # -- argv builders for the GUI's own QProcess runs ---------------------
    @staticmethod
    def argv(*args: str) -> list[str]:
        return [BASS, *args]

    @staticmethod
    def terminal_argv(*cmd: str) -> list[str]:
        """Run cmd in Konsole, held open. Used for anything that prints a secret
        (backup set) or needs a password / interaction."""
        return [*TERMINAL, *cmd]

    # -- toggles ----------------------------------------------------------
    def boost(self) -> bool:
        rc, d = self._json("boost", "status")
        return rc == 0 and bool(d.get("boost", False))

    def boost_key(self) -> str:
        """The Bass Boost key as set in System Settings (default Meta+Shift+B)."""
        rc, d = self._json("boost", "status")
        return str(d.get("key") or "none") if rc == 0 else "none"

    def set_boost(self, on: bool) -> None:
        self._do("boost", "on" if on else "off")

    def show(self) -> bool:
        rc, d = self._json("show", "status")
        return rc == 0 and bool(d.get("show", False))

    def set_show(self, on: bool) -> None:
        self._do("show", "on" if on else "off")

    # -- snapshots --------------------------------------------------------
    def snapshots(self) -> list[Snapshot]:
        rc, d = self._json("snapshot", "list")
        if rc == 3:
            return []
        return [Snapshot(int(s["id"]), str(s.get("date", "")), str(s.get("description", "")))
                for s in d.get("snapshots", [])]

    def restore(self, id: int) -> str:
        """Return the boot-menu instructions. Nothing is restored here."""
        rc, out = self._run([BASS, "snapshot", "restore", str(int(id))])
        if rc != 0:
            raise BassError(f"bass snapshot restore {id} failed (exit {rc})")
        return out

    # -- status pages -----------------------------------------------------
    def backup_status(self) -> BackupStatus:
        rc, d = self._json("backup", "status")
        return BackupStatus() if rc == 3 else _pick(BackupStatus, d)

    def security(self) -> SecurityStatus:
        rc, d = self._json("security", "status")
        return SecurityStatus(available=False) if rc == 3 else _pick(SecurityStatus, d)

    def net(self) -> NetStatus:
        rc, d = self._json("net", "status")
        if rc == 3 or d.get("available") is False:
            return NetStatus(available=False, reason=str(d.get("reason", "")))
        return _pick(NetStatus, d, available=True)

    def audio(self) -> AudioStatus:
        rc, d = self._json("audio", "status")
        return AudioStatus(available=False) if rc == 3 else _pick(AudioStatus, d)

    def set_buffers(self, preset: str) -> None:
        if preset not in ("low", "safe"):
            raise ValueError(preset)
        self._do("audio", "buffers", preset)

    def boot_report(self) -> BootReportStatus:
        rc, d = self._json("report", "status")
        return BootReportStatus(available=False) if rc == 3 else _pick(BootReportStatus, d)

    def disk_damaged(self) -> bool:
        """The monthly disk check (bass-disk-check) found damage."""
        try:
            with open(os.environ.get("BASS_ROOT", "") + "/var/lib/bass/disk-check", encoding="utf-8") as f:
                return f.read(16).startswith("bad ")
        except OSError:
            return False

    def ma3(self) -> Ma3Status:
        rc, d = self._json("ma3", "status")
        return Ma3Status(available=False) if rc == 3 else _pick(Ma3Status, d)

    # -- 1.1 extras --------------------------------------------------------
    def sound(self) -> SoundStatus:
        rc, d = self._json("sound", "status")
        return SoundStatus(available=False) if rc == 3 else _pick(SoundStatus, d)

    def set_boot_sound(self, on: bool) -> None:
        self._do("sound", "boot", "on" if on else "off")

    def discord(self) -> DiscordStatus:
        rc, d = self._json("discord", "status")
        return DiscordStatus(bool(d.get("rpc", False)), str(d.get("nvenc_text") or "")) if rc == 0 else DiscordStatus()

    def discord_rpc(self) -> bool:
        return self.discord().rpc

    def set_discord_rpc(self, on: bool) -> None:
        """Raises BassError while Vesktop runs (it would overwrite the setting)."""
        self._do("discord", "on" if on else "off")

    def fan(self) -> FanStatus:
        rc, d = self._json("fan", "status")
        return FanStatus(available=False) if rc == 3 else _pick(FanStatus, d)

    def set_fan(self, on: bool) -> None:
        self._do_strict("fan", "on" if on else "off")

    def fan_link(self) -> None:
        """Map CoolerControl's Quiet/Balanced/Performance Modes to the power
        profiles, so Bass Boost switches the fan curve. Needs a Performance Mode."""
        self._do_strict("fan", "link")

    def startup(self) -> list[StartupApp]:
        rc, d = self._json("startup", "list")
        if rc == 3:
            return []
        return [StartupApp(str(a["name"]), str(a.get("label", a["name"])), bool(a.get("on", False)))
                for a in d.get("apps", [])]

    def set_startup(self, name: str, on: bool) -> None:
        if name not in STARTUP_APPS:
            raise ValueError(name)
        self._do("startup", "on" if on else "off", name)

    def wallpaper_setup(self) -> None:
        self._do_strict("wallpaper", "setup")

    def wallpaper_reset(self) -> None:
        self._do("wallpaper", "reset")

    def obs_setup(self) -> None:
        self._do_strict("obs", "setup")

    def clean_check(self) -> CleanReport:
        rc, d = self._json("clean", "check")
        if rc == 3:
            return CleanReport()
        items = [CleanItem(str(i["id"]), int(i.get("bytes", 0)), str(i.get("detail", "")),
                           i.get("in_total") is not False)
                 for i in d.get("items", [])]
        return CleanReport(items, int(d.get("total_bytes", 0)))

    @staticmethod
    def clean_run_argv() -> list[str]:
        """Konsole running the interactive cleanup: it asks about every item."""
        return BassClient.terminal_argv(BASS, "clean", "run")

    # -- 1.2 ------------------------------------------------------------------
    def games(self) -> list[GameInfo]:
        rc, d = self._json("game", "list")
        if rc == 3:
            return []
        return [GameInfo(str(g["appid"]), str(g.get("name", "")), bool(g.get("profile", False)),
                         g.get("through_bass") is True)
                for g in d.get("games", [])]

    def game(self, appid: str) -> GameProfile:
        if not str(appid).isdigit():
            raise ValueError(appid)
        rc, d = self._json("game", "show", str(appid))
        on = lambda k: str(d.get(k, "0")) == "1"  # noqa: E731
        return GameProfile(str(appid), str(d.get("name", "")), str(d.get("args", "")), str(d.get("ultrawide", "off")),
                           on("mangohud"), on("boost"), on("framegen"), int(d.get("framegen_mult") or 2),
                           on("dlss"), str(d.get("proton", "")), fps_cap=str(d.get("fps_cap") or "off"),
                           surround=str(d.get("surround", "1")) != "0", sound=str(d.get("sound") or "auto"),
                           competitive=d.get("competitive") is True,
                           sched=str(d.get("sched") or "auto"), gpu_lock=str(d.get("gpu_lock") or "auto"),
                           tearing=str(d.get("tearing") or "auto"), ntsync=str(d.get("ntsync", "1")) != "0",
                           priority=str(d.get("priority", "1")) != "0", proton_run=str(d.get("proton_run") or ""),
                           winclass=str(d.get("winclass") or ""),
                           proton_run_label=str(d.get("proton_run_label") or ""), ntsync_last=str(d.get("ntsync_last") or ""),
                           effective=dict(d.get("effective") or {}),
                           stutter=on("stutter"), tuned=str(d.get("tuned") or ""))

    def set_game(self, appid: str, **values) -> None:
        if not str(appid).isdigit():
            raise ValueError(appid)
        kv = []
        for k, v in values.items():
            if k not in GAME_KEYS:
                raise ValueError(k)
            if isinstance(v, bool):
                v = "1" if v else "0"
            kv.append(f"{k}={v}")
        if kv:
            self._do_strict("game", "set", str(appid), *kv)

    def game_add(self, appid: str) -> None:
        """Put bass-game into the game's Steam launch options (Steam must be closed)."""
        if not str(appid).isdigit():
            raise ValueError(appid)
        self._do_strict("game", "add", str(appid))

    # -- 1.4 bench ------------------------------------------------------------
    def bench_show(self, appid: str) -> dict:
        """Saved runs before and after, the verdict and the runs still to play."""
        if not str(appid).isdigit():
            raise ValueError(appid)
        rc, d = self._json("bench", "show", str(appid))
        return d if rc == 0 else {}

    def bench_arm(self, appid: str) -> str:
        """Measure the next 3 plays. "" on success, else what bass said."""
        if not str(appid).isdigit():
            raise ValueError(appid)
        return self._bench_do(str(appid), "--runs", "3")

    def bench_clear(self, appid: str) -> str:
        """Drop the request and every saved run of the game."""
        if not str(appid).isdigit():
            raise ValueError(appid)
        return self._bench_do("clear", str(appid))

    def _bench_do(self, *args: str) -> str:
        return self._why("bench", *args)

    def _why(self, *args: str) -> str:
        """Run a command: "" on success, else what bass said."""
        rc, err = self._run_err([BASS, *args])
        if rc == 0:
            return ""
        lines = [ln.strip().removeprefix("bass: ") for ln in err.splitlines() if ln.strip()]
        return " ".join(lines) or f"bass {args[0]} failed (exit {rc})"

    # -- 1.5 tune and the stutter causes --------------------------------------
    def tune_start(self, appid: str) -> str:
        """Find the game's best settings over the next plays."""
        if not str(appid).isdigit():
            raise ValueError(appid)
        return self._why("tune", str(appid))

    def tune_cancel(self, appid: str) -> str:
        """Stop; settings already kept stay."""
        if not str(appid).isdigit():
            raise ValueError(appid)
        return self._why("tune", "cancel", str(appid))

    def tune_status(self) -> dict[str, dict]:
        """Running and finished tunes by app id (status always exits 0)."""
        rc, out = self._run([BASS, "tune", "status", "--json"])
        if rc != 0:
            return {}
        try:
            return {str(g["appid"]): g for g in json.loads(out)["games"]}
        except (ValueError, KeyError, TypeError) as e:
            raise BassError("bass tune status: unexpected output") from e

    def game_report(self, appid: str) -> dict:
        """The stutter report of the game's newest measured log; {} if none."""
        if not str(appid).isdigit():
            raise ValueError(appid)
        rc, d = self._json("game", "report", str(appid))
        return d if rc == 0 else {}

    @staticmethod
    def game_add_all_argv() -> list[str]:
        """`bass game add --all` can take minutes with a big library: the page
        runs it as a QProcess, not through the 60 s runner."""
        return [BASS, "game", "add", "--all"]

    @staticmethod
    def parse_game_add_all(rc: int, out: str) -> str:
        """Exit 4 = Steam is running, 3 = Steam not set up; any other failure
        (1: a file could not be changed, a missing bass, ...) is a plain BassError.
        Returns bass's one-line summary."""
        if rc == 4:
            raise SteamOpen("bass game add --all refused (exit 4)")
        if rc == 3:
            raise SteamNotSetUp("Steam is not set up yet")
        if rc != 0:
            raise BassError(f"bass game add --all failed (exit {rc})")
        lines = [ln.strip() for ln in out.splitlines() if ln.strip()]
        return lines[-1] if lines else "Done."

    def game_prompt(self) -> bool:
        """Whether the game-start window shows for games without a profile."""
        rc, out = self._run([BASS, "game", "prompt"])
        if rc != 0:
            raise BassError(f"bass game prompt failed (exit {rc})")
        return out.strip() != "off"

    def set_game_prompt(self, on: bool) -> None:
        self._do_strict("game", "prompt", "on" if on else "off")

    def hw_report(self) -> str:
        rc, out = self._run([BASS, "hw", "check"])
        if rc != 0:
            raise BassError(f"bass hw check failed (exit {rc})")
        return out

    def hear(self) -> HearStatus:
        rc, d = self._json("audio", "hear", "status")
        return HearStatus(available=False) if rc == 3 else _pick(HearStatus, d)

    def set_hear(self, on: bool) -> None:
        self._do_strict("audio", "hear", "on" if on else "off")

    def hear_migrate(self) -> None:
        """Rewrite 1.2 hear-better drop-ins for 1.3 (no sound restart; no-op when current)."""
        self._do("audio", "hear", "migrate")

    def hear_update_now(self) -> None:
        """Rewrite with the same parts and restart sound, so the 1.3 game sound runs now."""
        self._do_strict("audio", "hear", "migrate", "now")

    def show_power(self) -> str:
        rc, d = self._json("show", "status")
        return "balanced" if rc == 0 and d.get("power") == "balanced" else "performance"

    def set_show_power(self, power: str) -> None:
        if power not in ("performance", "balanced"):
            raise ValueError(power)
        self._do("show", "power", power)

    def obs_replay(self, action: str) -> None:
        if action not in ("start", "save", "stop"):
            raise ValueError(action)
        self._do_strict("obs", "replay", action)

    # -- 1.3 ------------------------------------------------------------------
    def voice(self) -> VoiceStatus:
        rc, d = self._json("voice", "status")
        return VoiceStatus(available=False) if rc == 3 else _pick(VoiceStatus, d, key=str(d.get("key") or "none"))

    def set_voice(self, on: bool) -> None:
        self._do_strict("voice", "on" if on else "off")

    @staticmethod
    def sound_check_argv() -> list[str]:
        """`bass sound check` plays every sound in turn (can take half a minute):
        the page runs it as a QProcess, not through the 60 s runner."""
        return [BASS, "sound", "check", "--json"]

    @staticmethod
    def parse_sound_check(rc: int, out: str) -> SoundCheck:
        """Exit 1 (a sound missing or not played) and 3 (no player) still print
        the JSON; anything else is an error."""
        if rc not in (0, 1, 3):
            raise BassError(f"bass sound check failed (exit {rc})")
        try:
            d = json.loads(out)
        except ValueError as e:
            raise BassError("bass sound check: bad JSON") from e
        if not isinstance(d, dict):
            raise BassError("bass sound check: unexpected JSON")
        ev = [e for e in d.get("events", []) if isinstance(e, dict)]
        return SoundCheck(d.get("player") or None, ev)

    # -- screens ----------------------------------------------------------------
    def display_report(self) -> str:
        rc, out = self._run([BASS, "display", "status"])
        if rc == 3:
            return "Screens can only be checked inside the desktop session."
        if rc != 0:
            raise BassError(f"bass display status failed (exit {rc})")
        return out

    def display_best(self) -> None:
        """Native resolution, highest refresh rate, adaptive sync, ultrawide primary."""
        self._do_strict("display", "best")

    # -- 1.4 speed and network ------------------------------------------------
    def speed(self) -> SpeedStatus:
        rc, d = self._json("speed", "status")
        if rc == 3:
            return SpeedStatus()
        items = [SpeedItem(str(i["id"]), i.get("on") is True, str(i.get("text", ""))) for i in d.get("items", [])]
        return SpeedStatus(items, int(d.get("shader_bytes") or 0), d.get("shader_note") is True,
                           str(d.get("tearing_supported") or "unknown"))

    # -- the HUD, sound delay, prepared shaders, wireless VR ------------------
    def hud(self) -> HudStatus:
        return _pick(HudStatus, self._json("hud", "status")[1])

    def set_hud(self, on: bool) -> None:
        self._do_strict("hud", "on" if on else "off")

    def set_hud_discord(self, on: bool) -> None:
        self._do_strict("hud", "discord", "on" if on else "off")

    def sound_delay_low(self) -> bool:
        return self._json("audio", "delay", "status")[1].get("delay") == "low"

    def set_sound_delay_low(self, on: bool) -> None:
        self._do_strict("audio", "delay", "low" if on else "normal")

    def prepare_status(self, appid: str) -> PrepareStatus:
        return _pick(PrepareStatus, self._json("prepare", "status", appid)[1])

    def prepare(self, appid: str, stop: bool = False) -> str:
        """Start (or stop) building the game's shaders; "" or why not."""
        return self._why("prepare", "stop" if stop else appid)

    def vr(self) -> VrStatus:
        return _pick(VrStatus, self._json("vr", "status")[1])

    def set_vr(self, on: bool, usb: bool = False) -> str:
        return self._why("vr", *(("on", "usb") if on and usb else ("on",) if on else ("off",)))

    def vr_check(self) -> str:
        """What the way to the headset is like, as people read it."""
        rc, out = self._run([BASS, "vr", "check"])
        return out.strip() if rc == 0 else self._why("vr", "check")

    def oc(self) -> OcStatus:
        _rc, d = self._json("oc", "status")
        return _pick(OcStatus, d)

    def oc_do(self, action: str) -> str:
        """start|stop|on|off; "" or why it did not work."""
        return self._why("oc", action, *(("--yes",) if action == "start" else ()))

    def net_shape(self) -> ShapeStatus:
        rc, d = self._json("net", "shape", "status")
        if rc == 3:
            return ShapeStatus()
        line = d.get("line")
        return ShapeStatus(d.get("measured") is True, line if isinstance(line, dict) else None,
                           str(d.get("text") or ""))

    @staticmethod
    def net_measure_argv() -> list[str]:
        """Measuring takes about half a minute: a QProcess, not the runner."""
        return [BASS, "net", "measure", "--force"]

    @staticmethod
    def clean_shaders_argv() -> list[str]:
        """Deleting many GB can pass the runner's 60 s: a QProcess. --yes: the
        page has already asked."""
        return [BASS, "clean", "run", "--yes", "shaderall"]

    # -- 1.4 mouse ------------------------------------------------------------
    @staticmethod
    def _dev(device: str | None) -> list[str]:
        return ["--device", device] if device else []

    def mouse_status(self, device: str | None = None) -> MouseStatus:
        rc, d = self._json("mouse", "status", *self._dev(device))
        return MouseStatus(available=False) if rc == 3 else _pick(MouseStatus, d)

    def mouse_list(self) -> list[tuple[str, str]]:
        """(sysname, name) per mouse."""
        rc, d = self._json("mouse", "list")
        return [] if rc == 3 else [(str(m["sysname"]), str(m.get("name", ""))) for m in d.get("mice", [])]

    def _say_why(self, *args: str) -> str:
        """Run a mouse command: "" on success, else what bass said."""
        rc, err = self._run_err([BASS, "mouse", *args])
        if rc == 0:
            return ""
        lines = [ln.strip().removeprefix("bass: ") for ln in err.splitlines() if ln.strip()]
        return " ".join(lines) or f"bass mouse {args[0]} failed (exit {rc})"

    def mouse_prepare(self, device: str | None) -> None:
        self._do_strict("mouse", "prepare", *self._dev(device))

    def mouse_test_begin(self, device: str | None) -> str:
        return self._say_why("test-begin", *self._dev(device))

    def mouse_test_end(self) -> str:
        return self._say_why("test-end")

    def mouse_test_apply(self, degrees: int, device: str | None) -> str:
        return self._say_why("test-apply", str(int(degrees)), *self._dev(device))

    def mouse_undo(self, device: str | None) -> str:
        return self._say_why("undo", *self._dev(device))

    def mouse_accel(self, preset: str, device: str | None) -> None:
        if preset not in MOUSE_ACCEL:
            raise ValueError(preset)
        self._do_strict("mouse", "accel", preset, *self._dev(device))

    @staticmethod
    def mouse_piper_argv() -> list[str]:
        """`bass mouse piper` lasts as long as Piper is open and stops ratbagd
        afterwards: a QProcess, not the 60 s runner. Qt kills a QProcess child
        when the Control Center closes; setsid's forked child (bass) is not
        that child, so it lives on and still stops ratbagd."""
        return ["setsid", "--fork", "--wait", BASS, "mouse", "piper"]
