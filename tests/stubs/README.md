# Test stubs

Fake system commands for bats. setup_bass_env puts this directory first in PATH.

Contract: each stub appends one line to `$BASS_TEST_LOG`: the command's
**basename** (not `$0`'s full path) followed by its arguments joined by single
spaces, e.g. `systemctl status x`. `assert_called "<cmd> <args>"` matches that
line exactly (whole line, fixed string).

If `fixtures/<name>` exists (or `$BASS_STUB_FIXTURES/<name>`), its contents are
printed on stdout. Stubs exit 0 unless an `.rc` fixture says otherwise.

Exit codes (optional): `fixtures/<name>.rc` makes the stub exit non-zero. One
rule per line, `<rc> [glob]`; the first rule whose glob matches the call's
arguments joined by spaces wins; no glob matches only a call without arguments
(some newer stubs differ, see below); no match = exit 0.
Example: `3 --user is-active*` makes `systemctl --user is-active ...` exit 3.
Point `BASS_STUB_FIXTURES` at a per-test dir to use this (it replaces the
default fixtures dir, stdout fixtures included).

`pkexec-direct` is a stand-in for pkexec (`BASS_PKEXEC=.../pkexec-direct`): it
runs the repo's `libexec/bass-root` directly so user-side and root-side halves
of a command both run under bats.

`ethtool` and `resolvectl` pick a fixture by their first argument:
`ethtool` prints `ethtool` (link info) or `ethtool.eee` (for `--show-eee`),
`resolvectl <verb>` prints `resolvectl.<verb>`; `ethtool.rc` works as above.

`pactl` picks a fixture by its first two words, skipping options (and the
argument of `-f`, `--format`, `-s`, `--server`, `-n`, `--client-name`):
`pactl -f json list sink-inputs` prints `pactl.list.sink-inputs`,
`pactl list short sinks` prints `pactl.list.short`; without such a file
`pactl.<first>`, else `pactl`. `pactl.rc` works as above.

`wine` and `winetricks` also log a second line, `wine-env WINEPREFIX=... WINEARCH=...`
(`winetricks-env ...`). `wine --version` prints `wine-9.22 (Staging)` (or the
`wine.version` fixture). `systemd-inhibit` stays alive as a process of that name
until SIGTERM and does not run its wrapped command (used by the Show Mode tests).

`pgrep` exits 0 ("found") only when its last argument is a line of the
`pgrep.running` fixture, else 1 (nothing running is the default).

`bwrap` logs its call, then runs the wrapped command (in `--chdir`) unsandboxed.

`kscreen-doctor -j` prints the screens JSON in `$KSCREEN_JSON` (default
`fixtures/kscreen-good.json`: ultrawide at 200 Hz with adaptive sync, primary).
Its `.rc` fixture is checked before printing, so a failing `-j` prints nothing.

`mangohud` logs its call, then runs the wrapped command (like `bwrap`).

`parec` logs its call, writes its PID to `parec.pid` next to `$BASS_TEST_LOG`,
prints the `parec` fixture (raw audio) if any, then stays alive like a real
recording until killed (30 s at most).

`steam -shutdown` takes the `steam` line out of the `pgrep.running` fixture
(Steam exits): at once, after 0.5 s with a `steam.lingers` fixture, or never
with `steam.stays`.

`busctl` logs and applies `.rc` rules like the plain stub. For
`get-property … <path> <iface> <prop>` it prints
`busctl.<last path element>.<prop>` when present (e.g. `busctl.event9.rotation`
holding `u 7`, or `busctl.InputDevice.devicesSysNames` holding
`as 1 "event9"`) instead of the `busctl` fixture. Its `.rc` rules match the
joined arguments (`1 *` = every call fails, as without a Plasma session).

`piper` is the plain logging stub; `piper.rc` (a rule without a glob matches
its call, which has no arguments) makes Piper fail.

`systemd-run` applies its `.rc` rules first. Then, only when `--scope` is among
its arguments, it runs the command after `--` and exits with that command's
status (bass-game starts the game this way). Any other call (the watcher and
helper units) only logs, because running those would never return.

`tc` and `ip` are plain logging stubs (with `.rc` rules); `tc` prints the `tc`
fixture for every call (shape.bats puts the NIC's `qdisc show` line there).
In the 1.4 stubs `tc`, `ip`, `curl` and `ping`, an `.rc` rule without a glob
matches **any** call (`28` = every call exits 28); the older stubs keep the
rule above (no glob matches only a call without arguments).

`curl` picks its stdout fixture by the URL's path: the last path segment
without leading underscores, so `https://speed.cloudflare.com/__down?bytes=…`
prints `curl.down` and `…/__up` prints `curl.up` (else `curl`). It never reads
stdin, and it does not interpret `-w`: write a fixture the way real curl
prints it for `bass net measure` (`<http code> <bytes/s> <bytes>`), without a
trailing newline (`printf '200 3125000 31250000'`), so a test catches output
that runs together. A measurement needs at least 1000000 bytes. `curl.rc` rules match the joined
arguments, e.g. `6 *__down*`.

`ping` counts its calls in `ping.count` next to `$BASS_TEST_LOG` and prints
`ping.<n>` for the n-th call of the test (1, 2, …), else the `ping` fixture.
`bass net measure` pings three times: idle, during the download, during the
upload.

Time and waits in `bass net`: `BASS_NOW` (unix seconds) stands in for the
clock (the measurement's `DATE` and its age), and `BASS_NET_SLEEP` replaces
every wait's length (shape.bats sets it to 0).

`bass speed status`: `BASS_SPEED_WAIT` (seconds, 1-99, default 5) is the
timeout for each outside check (fan state, shader cache size); speed.bats
sets it to 1 to prove a hanging `systemctl` or `du` is cut off.

`drm_info -j` prints the DRM devices JSON in `$DRM_INFO_JSON` (default
`fixtures/drm_info-async.json`), like `kscreen-doctor`; its `.rc` fixture is
checked first, so a failing `-j` prints nothing. Both fixtures have two
devices: `card0` (simpledrm, no connected connector) and `card1`
(nvidia-drm, connector `status` 1 = connected, the screen). In
`drm_info-async.json` card1 has `driver.caps.ATOMIC_ASYNC_PAGE_FLIP` 1 and
card0 0; `drm_info-noasync.json` swaps them, so a check that looked at the
wrong card would get the wrong answer. The key is the one Bass assumes in
`lib/game-tearing.sh` (see its comment). To test a missing `drm_info`,
tearing.bats builds a stub dir without it.
