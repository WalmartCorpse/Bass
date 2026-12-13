# Bass — ultrawide: performance and clarity (plan)

*2026-12-13. Owner asked: "get the most out of my ultrawide for performance, clarity, and etc".*
Monitor: MSI MAG301CR2 — 2560×1080, 200 Hz VA, FreeSync Premium (48–200 Hz),
DisplayPort 1.2 / USB-C up to 200 Hz, HDMI 2.0 up to 180 Hz. Second screen: Philips 221V8LB.

Rules kept: nothing new runs in the background; nothing modifies games; no anti-cheat checker.

## Tasks

1. **`libexec/bass-display`** (Python, stdlib): reads `kscreen-doctor -j` on stdin.
   - `status [--json]`: per screen — mode, best mode (largest size, then highest refresh),
     adaptive sync (never/always/automatic/unsupported: KWin only writes `vrrPolicy` when
     the output can do VRR), primary, scale, RGB range; plain-words issues.
     The *game screen* is the widest enabled output (aspect ≥ 2), else the primary one.
   - `plan`: `kscreen-doctor` arguments that fix mode, VRR (automatic) and primary.
   - `cap`: FPS cap for the game screen = its current refresh − 3 (≥ 30).
   Tests: bats with fixture JSON (60 Hz start, HDMI, VRR unsupported, all good).
2. **`bass display status|best|cap [--json]`** (lib/display.sh), exit 3 without a desktop.
3. **First login**: `bass-vrr-default` also applies the plan once (KDE can start a
   high-refresh monitor at 60 Hz). Later choices are never overwritten.
4. **FPS cap per game**: profile key `FPS_CAP` = off | auto | 30–1000, through MangoHud's
   limiter (`fps_limit`; `read_cfg` keeps the overlay config when the overlay is on,
   `no_display` when it is off). Deadlock default: `FPS_CAP=auto`.
   Why: with VRR, staying a few FPS under the refresh rate avoids V-Sync lag and tearing.
5. **Control Center**: Screens card (status lines + "Use best settings"); FPS cap on the
   Games page.
6. **Docs**: INSTALL.md ultrawide section — monitor menu settings, cable, in-game settings.
7. Completion, PKGBUILD install line, full `bats -r tests/bats` + `pytest -q tests/python`.

Not done (and why): changing RGB range or scale automatically (a wrong guess makes the
picture worse; status explains the fix instead); in-game FOV/ultrawide mods (modifies games).
