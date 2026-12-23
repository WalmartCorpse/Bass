load helpers

# 1.4 Task 4: Boost's root half split into its own items (gaming scheduler,
# GPU clock lock, system timers) and the flags that choose them.

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  ROOT="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root"
  export BASS_PKEXEC="$BASS_REPO_DIR/tests/stubs/pkexec-direct"
  export XDG_RUNTIME_DIR=/run/user/1000
  export HOME=/home/tester
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  unset BASS_BOOST_PAUSE
  SX="$BASS_ROOT/sys/kernel/sched_ext"
  BIN="$BASS_ROOT/testbin"
  mkdir -p "$BIN"
  export PATH="$BIN:$PATH"
}
teardown() {
  local pf="$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid"
  [ -f "$pf" ] && kill "$(cat "$pf")" 2>/dev/null
  rm -rf "$FX"
  teardown_bass_env
}

SYSTEM_TIMERS="snapper-cleanup.timer snapper-timeline.timer fstrim.timer man-db.timer shadow.timer archlinux-keyring-wkd-sync.timer paccache.timer plocate-updatedb.timer pacman-filesdb-refresh.timer"

# sched_ext present, no scheduler loaded, scx_lavd installed
sched_ext_ready() {
  mkdir -p "$SX/root"
  echo disabled >"$SX/state"
  : >"$SX/root/ops"
  install -Dm755 /dev/null "$BASS_ROOT/usr/bin/scx_lavd"
}

# test-local systemd-run: logs like the stub, and the scheduler comes up
fake_scx_starts() {
  cat >"$BIN/systemd-run" <<SH
#!/usr/bin/env bash
printf 'systemd-run %s\n' "\$*" >>"$BASS_TEST_LOG"
echo enabled >"$SX/state"
echo lavd >"$SX/root/ops"
SH
  chmod +x "$BIN/systemd-run"
}

# line_of <fixed string>: line number of its first occurrence in the call log
line_of() {
  local n
  n="$(grep -nF -m1 -- "$1" "$BASS_TEST_LOG" | cut -d: -f1)"
  [ -n "$n" ] || { echo "not in the log: $1" >&2; sed 's/^/  /' "$BASS_TEST_LOG" >&2; return 1; }
  echo "$n"
}

@test "sched-on starts scx_lavd --performance as transient bass-scx and records it" {
  sched_ext_ready
  fake_scx_starts
  run "$ROOT" sched-on
  [ "$status" -eq 0 ]
  assert_called "systemd-run --unit=bass-scx --collect -p Restart=no /usr/bin/scx_lavd --performance"
  [ -f "$BASS_ROOT/run/bass/sched" ]
  # idempotent: our own scheduler already runs, so nothing new starts
  : >"$BASS_TEST_LOG"
  run "$ROOT" sched-on
  [ "$status" -eq 0 ]
  ! grep -q '^systemd-run' "$BASS_TEST_LOG" || false
  [ -f "$BASS_ROOT/run/bass/sched" ]
  run "$ROOT" sched-off
  [ "$status" -eq 0 ]
  assert_called "systemctl stop bass-scx"
  [ ! -e "$BASS_ROOT/run/bass/sched" ]
  : >"$BASS_TEST_LOG"
  run "$ROOT" sched-off
  [ "$status" -eq 0 ]
  ! grep -q '^systemctl stop' "$BASS_TEST_LOG" || false
}

@test "sched-on does nothing while another scheduler runs (state enabled before)" {
  sched_ext_ready
  echo enabled >"$SX/state"
  echo rusty >"$SX/root/ops"
  fake_scx_starts
  run "$ROOT" sched-on
  [ "$status" -eq 0 ]
  ! grep -q '^systemd-run' "$BASS_TEST_LOG" || false
  [ ! -e "$BASS_ROOT/run/bass/sched" ]
  run "$ROOT" sched-off
  [ "$status" -eq 0 ]
  ! grep -q '^systemctl stop' "$BASS_TEST_LOG" || false
  [ "$(cat "$SX/root/ops")" = rusty ]
}

@test "sched-on gives up after 3 s, stops the unit, records nothing" {
  sched_ext_ready # the plain systemd-run stub: the scheduler never comes up
  local start=$SECONDS took
  run "$ROOT" sched-on
  took=$((SECONDS - start))
  [ "$status" -eq 0 ]
  assert_called "systemd-run --unit=bass-scx --collect -p Restart=no /usr/bin/scx_lavd --performance"
  assert_called "systemctl stop bass-scx"
  [ ! -e "$BASS_ROOT/run/bass/sched" ]
  [[ "$output" == *"bass-root:"* ]]
  [ "$took" -ge 2 ] && [ "$took" -le 7 ] || { echo "took $took s" >&2; return 1; }
  # a scheduler that comes up under another name is not ours either
  : >"$BASS_TEST_LOG"
  printf '#!/usr/bin/env bash\nprintf "systemd-run %%s\\n" "$*" >>"%s"\necho enabled >"%s/state"; echo rusty >"%s/root/ops"\n' \
    "$BASS_TEST_LOG" "$SX" "$SX" >"$BIN/systemd-run"
  chmod +x "$BIN/systemd-run"
  echo disabled >"$SX/state"
  run "$ROOT" sched-on
  [ "$status" -eq 0 ]
  assert_called "systemctl stop bass-scx"
  [ ! -e "$BASS_ROOT/run/bass/sched" ]
}

@test "sched-on that times out and cannot stop lavd keeps its record, so sched-off retries" {
  sched_ext_ready # the plain systemd-run stub: the scheduler never comes up
  echo '1 stop bass-scx' >"$FX/systemctl.rc"
  run "$ROOT" sched-on
  [ "$status" -eq 0 ]
  [[ "$output" == *"the gaming scheduler did not start within 3 s; Bass will stop it with Boost off"* ]]
  [ "$(cat "$BASS_ROOT/run/bass/sched")" = bass-scx ]
  : >"$BASS_TEST_LOG"
  run "$ROOT" sched-off
  [ "$status" -eq 0 ]
  assert_called "systemctl stop bass-scx"
}

@test "sched-off keeps its record while bass-scx still runs after a failed stop, so the next Boost off retries" {
  mkdir -p "$BASS_ROOT/run/bass"
  echo bass-scx >"$BASS_ROOT/run/bass/sched"
  # the stop fails and the unit is still active (the stub's is-active: 0)
  echo '1 stop bass-scx' >"$FX/systemctl.rc"
  run "$ROOT" sched-off
  [ "$status" -eq 0 ]
  assert_called "systemctl stop bass-scx"
  assert_called "systemctl is-active -q bass-scx"
  [[ "$output" == *"could not stop the gaming scheduler; Bass tries again at the next Boost off"* ]]
  [ "$(cat "$BASS_ROOT/run/bass/sched")" = bass-scx ]
  # the stop fails but the unit is gone: the record goes
  printf '1 stop bass-scx\n3 is-active*\n' >"$FX/systemctl.rc"
  run "$ROOT" sched-off
  [ "$status" -eq 0 ]
  [[ "$output" == *"the gaming scheduler had already stopped"* ]]
  [ ! -e "$BASS_ROOT/run/bass/sched" ]
  # a stop that works: the record goes, no is-active needed
  echo bass-scx >"$BASS_ROOT/run/bass/sched"
  rm -f "$FX/systemctl.rc"
  : >"$BASS_TEST_LOG"
  run "$ROOT" sched-off
  [ "$status" -eq 0 ]
  [ ! -e "$BASS_ROOT/run/bass/sched" ]
  ! grep -q 'is-active' "$BASS_TEST_LOG" || false
}

@test "no /sys/kernel/sched_ext or no scx_lavd: note, exit 0" {
  fake_scx_starts
  run "$ROOT" sched-on
  [ "$status" -eq 0 ]
  [[ "$output" == *sched_ext* ]]
  ! grep -q '^systemd-run' "$BASS_TEST_LOG" || false
  sched_ext_ready
  rm "$BASS_ROOT/usr/bin/scx_lavd"
  run "$ROOT" sched-on
  [ "$status" -eq 0 ]
  [[ "$output" == *scx_lavd* ]]
  ! grep -q '^systemd-run' "$BASS_TEST_LOG" || false
  [ ! -e "$BASS_ROOT/run/bass/sched" ]
}

@test "gpu-lock-on locks to the max supported clock; refused lock -> note \"could not lock NVIDIA clocks\", no record" {
  printf '210\n2520\n1500\n' >"$FX/nvidia-smi"
  run "$ROOT" gpu-lock-on
  [ "$status" -eq 0 ]
  assert_called "nvidia-smi -lgc 2520,2520"
  [ -f "$BASS_ROOT/run/bass/boost-nvidia" ]
  run "$ROOT" gpu-lock-off
  [ "$status" -eq 0 ]
  assert_called "nvidia-smi -rgc"
  [ ! -e "$BASS_ROOT/run/bass/boost-nvidia" ]
  : >"$BASS_TEST_LOG"
  run "$ROOT" gpu-lock-off
  ! grep -q -- '-rgc' "$BASS_TEST_LOG" || false
  # the driver refuses the lock
  echo "1 -lgc*" >"$FX/nvidia-smi.rc"
  run "$ROOT" gpu-lock-on
  [ "$status" -eq 0 ]
  [[ "$output" == *"could not lock NVIDIA clocks"* ]]
  [ ! -e "$BASS_ROOT/run/bass/boost-nvidia" ]
  run "$ROOT" gpu-lock-off
  ! grep -q -- '-rgc' "$BASS_TEST_LOG" || false
}

@test "timers-pause stops only active allowlisted timers and records them; timers-resume starts exactly those" {
  printf '3 is-active --quiet fstrim.timer\n3 is-active --quiet man-db.timer\n' >"$FX/systemctl.rc"
  local active="snapper-cleanup.timer snapper-timeline.timer shadow.timer archlinux-keyring-wkd-sync.timer paccache.timer plocate-updatedb.timer pacman-filesdb-refresh.timer"
  run "$ROOT" timers-pause
  [ "$status" -eq 0 ]
  # it asks about exactly the allowlist (the spec's 9 timers), system-wide
  [ "$(grep '^systemctl is-active --quiet ' "$BASS_TEST_LOG" | awk '{print $4}' | sort)" = \
    "$(tr ' ' '\n' <<<"$SYSTEM_TIMERS" | sort)" ]
  [ "$(grep '^systemctl stop ' "$BASS_TEST_LOG" | awk '{print $3}' | sort)" = "$(tr ' ' '\n' <<<"$active" | sort)" ]
  ! grep -q -- '--user' "$BASS_TEST_LOG" || false
  [ "$(sort "$BASS_ROOT/run/bass/boost-paused-system")" = "$(tr ' ' '\n' <<<"$active" | sort)" ]
  # idempotent: a second pause records nothing twice
  run "$ROOT" timers-pause
  [ -z "$(sort "$BASS_ROOT/run/bass/boost-paused-system" | uniq -d)" ]
  : >"$BASS_TEST_LOG"
  run "$ROOT" timers-resume
  [ "$status" -eq 0 ]
  [ "$(grep '^systemctl start ' "$BASS_TEST_LOG" | awk '{print $3}' | sort)" = "$(tr ' ' '\n' <<<"$active" | sort)" ]
  [ ! -e "$BASS_ROOT/run/bass/boost-paused-system" ]
  : >"$BASS_TEST_LOG"
  run "$ROOT" timers-resume
  [ "$status" -eq 0 ]
  ! grep -q '^systemctl start' "$BASS_TEST_LOG" || false
}

@test "timers-resume starts only allowlisted names from the record" {
  mkdir -p "$BASS_ROOT/run/bass"
  printf 'fstrim.timer\nsshd.service\n--now\n' >"$BASS_ROOT/run/bass/boost-paused-system"
  run "$ROOT" timers-resume
  [ "$status" -eq 0 ]
  assert_called "systemctl start fstrim.timer"
  [ "$(grep -c '^systemctl start' "$BASS_TEST_LOG")" -eq 1 ]
}

@test "boost-on runs profile, timers, sched, gpu in that order; boost-off the exact reverse with profile last" {
  sched_ext_ready
  fake_scx_starts
  printf '2520\n' >"$FX/nvidia-smi"
  run "$ROOT" boost-on --sched --gpu-lock
  [ "$status" -eq 0 ]
  local p t s g
  p="$(line_of "powerprofilesctl set performance")"
  t="$(line_of "systemctl stop snapper-cleanup.timer")"
  s="$(line_of "systemd-run --unit=bass-scx")"
  g="$(line_of "nvidia-smi -lgc 2520,2520")"
  [ "$p" -lt "$t" ] && [ "$t" -lt "$s" ] && [ "$s" -lt "$g" ]
  [ "$(cat "$BASS_ROOT/run/bass/boost")" = on ]
  : >"$BASS_TEST_LOG"
  run "$ROOT" boost-off
  [ "$status" -eq 0 ]
  g="$(line_of "nvidia-smi -rgc")"
  s="$(line_of "systemctl stop bass-scx")"
  t="$(line_of "systemctl start snapper-cleanup.timer")"
  p="$(line_of "powerprofilesctl set balanced")"
  [ "$g" -lt "$s" ] && [ "$s" -lt "$t" ] && [ "$t" -lt "$p" ]
  [ "$(tail -n1 "$BASS_TEST_LOG")" = "powerprofilesctl set balanced" ]
  for f in boost boost-nvidia sched boost-paused-system; do
    [ ! -e "$BASS_ROOT/run/bass/$f" ] || { echo "left: $f" >&2; return 1; }
  done
}

@test "boost-on without flags locks nothing and starts no scheduler; an unknown flag exits 2 and changes nothing" {
  sched_ext_ready
  fake_scx_starts
  printf '2520\n' >"$FX/nvidia-smi"
  run "$ROOT" boost-on
  [ "$status" -eq 0 ]
  assert_called "powerprofilesctl set performance"
  assert_called "systemctl stop fstrim.timer"
  ! grep -q '^systemd-run\|-lgc' "$BASS_TEST_LOG" || false
  "$ROOT" boost-off
  : >"$BASS_TEST_LOG"
  run "$ROOT" boost-on --sched --shape-sideways
  [ "$status" -eq 2 ]
  [ ! -s "$BASS_TEST_LOG" ]
  [ ! -e "$BASS_ROOT/run/bass/boost" ]
}

@test "bass boost on (by hand) passes --sched --gpu-lock" {
  run "$BASS" boost on
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root boost-on --sched --gpu-lock --fans"
  "$BASS" boost off
  : >"$BASS_TEST_LOG"
  run "$BASS" boost toggle
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root boost-on --sched --gpu-lock --fans"
}

@test "bass boost on --game with no flags locks nothing and starts no scheduler" {
  sched_ext_ready
  fake_scx_starts
  printf '2520\n' >"$FX/nvidia-smi"
  run "$BASS" boost on --game
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root boost-on --game --fans"
  ! grep -q '^systemd-run\|-lgc' "$BASS_TEST_LOG" || false
  [ ! -e "$BASS_ROOT/run/bass/sched" ] && [ ! -e "$BASS_ROOT/run/bass/boost-nvidia" ]
  "$BASS" boost off
  : >"$BASS_TEST_LOG"
  run "$BASS" boost on --game --gpu-lock
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root boost-on --game --gpu-lock --fans"
  assert_called "nvidia-smi -lgc 2520,2520"
  ! grep -q '^systemd-run' "$BASS_TEST_LOG" || false
  "$BASS" boost off
  : >"$BASS_TEST_LOG"
  run "$BASS" boost on --game --sched
  assert_called "pkexec-direct /usr/lib/bass/bass-root boost-on --game --sched --fans"
  [ -f "$BASS_ROOT/run/bass/sched" ]
  run "$BASS" boost on --bogus
  [ "$status" -eq 2 ]
}

@test "a second game while Boost is on changes nothing" {
  "$BASS" boost on
  # a live `sleep` stands in for the GameMode holder: Boost is fully on
  sleep 300 3>&- &
  echo "$!" >"$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid"
  : >"$BASS_TEST_LOG"
  run "$BASS" boost on --game --sched --gpu-lock
  [ "$status" -eq 0 ]
  [ ! -s "$BASS_TEST_LOG" ] || { cat "$BASS_TEST_LOG" >&2; return 1; }
}

@test "boost-reset clears boost-paused-system" {
  mkdir -p "$BASS_ROOT/run/bass"
  echo fstrim.timer >"$BASS_ROOT/run/bass/boost-paused-system"
  run "$ROOT" boost-reset
  [ "$status" -eq 0 ]
  [ ! -e "$BASS_ROOT/run/bass/boost-paused-system" ]
  # never while Boost is on: boost-off still needs the record
  echo on >"$BASS_ROOT/run/bass/boost"
  echo fstrim.timer >"$BASS_ROOT/run/bass/boost-paused-system"
  run "$ROOT" boost-reset
  [ -f "$BASS_ROOT/run/bass/boost-paused-system" ]
}

@test "default BOOST_PAUSE includes the reminders and kde-baloo.service" {
  run "$BASS" boost on
  [ "$status" -eq 0 ]
  for u in bass-backup.timer bass-update-reminder.timer bass-clean-reminder.timer kde-baloo.service; do
    assert_called "systemctl --user stop $u"
  done
}

@test "bass boost off waits for a bass boost on that is still running (one shared lock)" {
  local rt="$BASS_ROOT/run/user/1000/bass" holder
  mkdir -p "$rt"
  bash -c 'exec 9>"$1"; flock 9; sleep 1; echo "lock released" >>"$2"' _ "$rt/boost.lock" "$BASS_TEST_LOG" 3>&- &
  holder=$!
  for _ in $(seq 40); do flock -n "$rt/boost.lock" true || break; sleep 0.05; done
  run "$BASS" boost off
  wait "$holder" || true
  [ "$status" -eq 0 ]
  [ "$(line_of "lock released")" -lt "$(line_of "pkexec-direct /usr/lib/bass/bass-root boost-off")" ]
  # and boost on waits the same way
  : >"$BASS_TEST_LOG"
  bash -c 'exec 9>"$1"; flock 9; sleep 1; echo "lock released" >>"$2"' _ "$rt/boost.lock" "$BASS_TEST_LOG" 3>&- &
  holder=$!
  for _ in $(seq 40); do flock -n "$rt/boost.lock" true || break; sleep 0.05; done
  run "$BASS" boost on 3>&-
  wait "$holder" || true
  [ "$status" -eq 0 ]
  [ "$(line_of "lock released")" -lt "$(line_of "pkexec-direct /usr/lib/bass/bass-root boost-on")" ]
}

@test "the Boost GameMode holder does not keep the shared Boost lock" {
  mkdir -p "$BASS_ROOT/bin"
  printf '#!/usr/bin/env bash\nexec "$@"\n' >"$BASS_ROOT/bin/gamemoderun"
  chmod +x "$BASS_ROOT/bin/gamemoderun"
  PATH="$BASS_ROOT/bin:$PATH" run "$BASS" boost on 3>&-
  [ "$status" -eq 0 ]
  local pf="$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid"
  for _ in $(seq 20); do [ "$(cat "/proc/$(cat "$pf")/comm" 2>/dev/null)" = sleep ] && break; sleep 0.05; done
  [ "$(cat "/proc/$(cat "$pf")/comm")" = sleep ]
  flock -n "$BASS_ROOT/run/user/1000/bass/boost.lock" true
}

@test "bass_game_boost_flags prints --game plus the game's wishes" {
  run bash -c '. "$BASS_LIB/common.sh"; . "$BASS_LIB/game.sh"
    GE_SCHED=1 GE_GPU_LOCK=1; bass_game_boost_flags
    GE_SCHED=1 GE_GPU_LOCK=0; bass_game_boost_flags
    GE_SCHED=0 GE_GPU_LOCK=1; bass_game_boost_flags
    GE_SCHED=0 GE_GPU_LOCK=0; bass_game_boost_flags'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "--game --sched --gpu-lock" ]
  [ "${lines[1]}" = "--game --sched" ]
  [ "${lines[2]}" = "--game --gpu-lock" ]
  [ "${lines[3]}" = "--game" ]
}

@test "bass-root and boost.sh pass shellcheck" {
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  shellcheck -x "$ROOT" "$BASS_LIB/boost.sh" "$BASS_LIB/game.sh"
}

# ---- Boost left on by a game after a logout or session crash (1.4 final fix) ----
# The game's teardown cannot run root boost-off from a closing session (polkit
# needs an active session), so root records who turned Boost on
# (/run/bass/boost-by) and restore-session at the next login turns a game's
# Boost off when no game runs.

@test "bass-root boost-on records who turned Boost on; boost-off removes it" {
  run "$ROOT" boost-on --game
  [ "$status" -eq 0 ]
  [ "$(cat "$BASS_ROOT/run/bass/boost-by")" = game ]
  "$ROOT" boost-off
  [ ! -e "$BASS_ROOT/run/bass/boost-by" ]
  run "$ROOT" boost-on
  [ "$status" -eq 0 ]
  [ "$(cat "$BASS_ROOT/run/bass/boost-by")" = hand ]
  "$ROOT" boost-off
  [ ! -e "$BASS_ROOT/run/bass/boost-by" ]
}

@test "a game's Boost passes --game to bass-root; Boost by hand does not" {
  run "$BASS" boost on --game --sched
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root boost-on --game --sched --fans"
  [ "$(cat "$BASS_ROOT/run/bass/boost-by")" = game ]
  "$BASS" boost off
  : >"$BASS_TEST_LOG"
  run "$BASS" boost on
  assert_called "pkexec-direct /usr/lib/bass/bass-root boost-on --sched --gpu-lock --fans"
  [ "$(cat "$BASS_ROOT/run/bass/boost-by")" = hand ]
}

@test "logout mid-game: at the next login restore-session turns the game's Boost fully off" {
  sched_ext_ready
  fake_scx_starts
  printf '2520\n' >"$FX/nvidia-smi"
  echo "0.5" >"$FX/kreadconfig6"
  run "$BASS" boost on --game --sched --gpu-lock
  [ "$status" -eq 0 ]
  for f in boost boost-by sched boost-nvidia boost-paused-system; do
    [ -e "$BASS_ROOT/run/bass/$f" ] || { echo "missing: $f" >&2; return 1; }
  done
  # logout: the session's runtime dir (game markers, .owned, holder pid) is
  # gone; the game's boost off failed (no active session), so /run/bass stays
  kill "$(cat "$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid")" 2>/dev/null || true
  rm -rf "$BASS_ROOT/run/user"
  : >"$BASS_TEST_LOG"
  run "$BASS" boost restore-session
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root boost-off"
  assert_called "nvidia-smi -rgc"
  assert_called "systemctl stop bass-scx"
  assert_called "systemctl start fstrim.timer"
  assert_called "powerprofilesctl set balanced"
  assert_called "kwriteconfig6 --file kdeglobals --group KDE --key AnimationDurationFactor 0.5"
  for f in boost boost-by sched boost-nvidia boost-paused-system; do
    [ ! -e "$BASS_ROOT/run/bass/$f" ] || { echo "left: $f" >&2; return 1; }
  done
  [ ! -e "$BASS_ROOT/var/lib/bass/boost-profile-set" ]
}

@test "restore-session leaves Boost by hand on" {
  run "$BASS" boost on
  [ "$status" -eq 0 ]
  [ "$(cat "$BASS_ROOT/run/bass/boost-by")" = hand ]
  kill "$(cat "$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid")" 2>/dev/null || true
  rm -rf "$BASS_ROOT/run/user"
  : >"$BASS_TEST_LOG"
  run "$BASS" boost restore-session
  [ "$status" -eq 0 ]
  ! grep -q 'boost-off' "$BASS_TEST_LOG" || false
  [ "$(cat "$BASS_ROOT/run/bass/boost")" = on ]
  # Boost from before 1.4's record (no boost-by at all) counts as by hand
  rm -f "$BASS_ROOT/run/bass/boost-by"
  run "$BASS" boost restore-session
  ! grep -q 'boost-off' "$BASS_TEST_LOG" || false
  [ "$(cat "$BASS_ROOT/run/bass/boost")" = on ]
}

@test "restore-session leaves a game's Boost on while that game still runs" {
  run "$BASS" boost on --game
  [ "$status" -eq 0 ]
  sleep 300 3>&- &
  local gpid=$!
  mkdir -p "$BASS_ROOT/run/user/1000/bass/game-run"
  echo "APPID=570" >"$BASS_ROOT/run/user/1000/bass/game-run/$gpid"
  : >"$BASS_TEST_LOG"
  run "$BASS" boost restore-session
  kill "$gpid" 2>/dev/null || true
  [ "$status" -eq 0 ]
  ! grep -q 'boost-off' "$BASS_TEST_LOG" || false
  [ "$(cat "$BASS_ROOT/run/bass/boost")" = on ]
}
