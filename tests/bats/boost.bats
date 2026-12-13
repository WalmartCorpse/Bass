load helpers

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  export BASS_PKEXEC="$BASS_REPO_DIR/tests/stubs/pkexec-direct"
  export XDG_RUNTIME_DIR=/run/user/1000
  export HOME=/home/tester
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  unset BASS_BOOST_PAUSE
}
teardown() {
  # kill any holder a test left behind
  local pf="$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid"
  [ -f "$pf" ] && kill "$(cat "$pf")" 2>/dev/null
  rm -rf "$FX"
  teardown_bass_env
}

kde_prev() { echo "$BASS_ROOT$HOME/.local/state/bass/boost-kde-prev"; }
state_file() { echo "$BASS_ROOT/run/bass/boost"; }
paused_file() { echo "$BASS_ROOT/run/user/1000/bass/boost-paused"; }

@test "boost on sets state and calls powerprofilesctl set performance" {
  run "$BASS" boost on
  [ "$status" -eq 0 ]
  [ "$(cat "$(state_file)")" = "on" ]
  assert_called "powerprofilesctl set performance"
  assert_called "pkexec-direct /usr/lib/bass/bass-root boost-on"
}

@test "boost on starts gamemode system hold" {
  run "$BASS" boost on
  [ "$status" -eq 0 ]
  assert_called "gamemoderun sleep infinity"
  [ -f "$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid" ]
}

@test "boost on stops user units listed in BASS_BOOST_PAUSE (default bass-backup.timer)" {
  run "$BASS" boost on
  [ "$status" -eq 0 ]
  assert_called "systemctl --user stop bass-backup.timer"
  grep -qxF bass-backup.timer "$(paused_file)"
  : > "$BASS_TEST_LOG"
  BASS_BOOST_PAUSE="a.timer b.service" run "$BASS" boost on
  assert_called "systemctl --user stop a.timer"
  assert_called "systemctl --user stop b.service"
}

@test "BOOST_PAUSE in bass.conf overrides the default list" {
  mkdir -p "$BASS_ROOT$HOME/.config/bass"
  echo "BOOST_PAUSE=x.timer" >"$BASS_ROOT$HOME/.config/bass/bass.conf"
  run "$BASS" boost on
  assert_called "systemctl --user stop x.timer"
  ! grep -qF "stop bass-backup.timer" "$BASS_TEST_LOG" || false
}

@test "boost on skips units that are not active and does not record them" {
  echo "3 *is-active*" >"$FX/systemctl.rc"
  run "$BASS" boost on
  [ "$status" -eq 0 ]
  ! grep -qF "stop bass-backup.timer" "$BASS_TEST_LOG" || false
  [ ! -s "$(paused_file)" ]
}

@test "boost on twice keeps paused record and does not start a second holder" {
  # a live `sleep` stands in for the holder the first run started
  mkdir -p "$BASS_ROOT/run/user/1000/bass"
  sleep 300 3>&- &
  local hpid=$!
  echo "$hpid" >"$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid"
  run "$BASS" boost on
  echo "3 *is-active*" >"$FX/systemctl.rc"
  run "$BASS" boost on
  [ "$status" -eq 0 ]
  grep -qxF bass-backup.timer "$(paused_file)"
  [ "$(grep -cxF 'gamemoderun sleep infinity' "$BASS_TEST_LOG")" -eq 0 ]
  kill "$hpid"
  # and without a live holder the first run starts exactly one
  rm -f "$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid"
  : > "$BASS_TEST_LOG"
  run "$BASS" boost on
  [ "$(grep -cxF 'gamemoderun sleep infinity' "$BASS_TEST_LOG")" -eq 1 ]
}

@test "boost on applies KDE effect reduction and remembers previous value" {
  echo "0.5" >"$FX/kreadconfig6"
  run "$BASS" boost on
  assert_called "kwriteconfig6 --file kdeglobals --group KDE --key AnimationDurationFactor 0"
  assert_called "qdbus6 org.kde.KWin /KWin reconfigure"
}

@test "boost on locks NVIDIA graphics clocks to the maximum" {
  printf '210\n2520\n1500\n' >"$FX/nvidia-smi"
  run "$BASS" boost on
  assert_called "nvidia-smi -lgc 2520,2520"
}

@test "boost off restores balanced, restarts paused units, unlocks clocks" {
  printf '210\n2520\n' >"$FX/nvidia-smi"
  "$BASS" boost on
  : > "$BASS_TEST_LOG"
  run "$BASS" boost off
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root boost-off"
  assert_called "powerprofilesctl set balanced"
  assert_called "nvidia-smi -rgc"
  assert_called "systemctl --user start bass-backup.timer"
  assert_called "kwriteconfig6 --file kdeglobals --group KDE --key AnimationDurationFactor --delete"
  [ ! -e "$(state_file)" ]
  [ ! -e "$(paused_file)" ]
  [ ! -e "$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid" ]
}

@test "boost off restores the previous KDE animation factor" {
  echo "0.5" >"$FX/kreadconfig6"
  "$BASS" boost on
  : > "$BASS_TEST_LOG"
  run "$BASS" boost off
  assert_called "kwriteconfig6 --file kdeglobals --group KDE --key AnimationDurationFactor 0.5"
}

@test "boost off only restarts units that boost on stopped" {
  echo "3 *is-active*" >"$FX/systemctl.rc"
  "$BASS" boost on
  : > "$BASS_TEST_LOG"
  run "$BASS" boost off
  [ "$status" -eq 0 ]
  ! grep -qF "systemctl --user start" "$BASS_TEST_LOG" || false
}

@test "boost off with no state exits 0 and restores defaults" {
  run "$BASS" boost off
  [ "$status" -eq 0 ]
  assert_called "powerprofilesctl set balanced"
  ! grep -qF "systemctl --user start" "$BASS_TEST_LOG" || false
  run "$BASS" boost off
  [ "$status" -eq 0 ]
}

@test "boost off kills the gamemode holder it recorded" {
  mkdir -p "$BASS_ROOT/run/user/1000/bass"
  sleep 300 3>&- &
  local pid=$!
  echo "$pid" >"$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid"
  run "$BASS" boost off
  [ "$status" -eq 0 ]
  sleep 0.2
  ! kill -0 "$pid" 2>/dev/null || false
}

@test "boost off does not kill a recycled pid that is not a sleep holder" {
  mkdir -p "$BASS_ROOT/run/user/1000/bass"
  tail -f /dev/null & # a live process that is not a sleep holder
  local pid=$!
  echo "$pid" >"$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid"
  run "$BASS" boost off
  [ "$status" -eq 0 ]
  kill -0 "$pid" 2>/dev/null
  kill "$pid" 2>/dev/null || true
}

@test "status --json reports true when on and false after state dir wiped" {
  "$BASS" boost on
  run "$BASS" boost status --json
  [ "$output" = '{"boost":true}' ]
  rm -rf "$BASS_ROOT/run/bass"
  run "$BASS" boost status --json
  [ "$status" -eq 0 ]
  [ "$output" = '{"boost":false}' ]
}

@test "status human output" {
  run "$BASS" boost status
  [ "$status" -eq 0 ]
  [[ "$output" == *off* ]]
  "$BASS" boost on
  run "$BASS" boost status
  [[ "$output" == *on* ]]
}

@test "bass_boost_is_on is usable when boost.sh is sourced" {
  run bash -c '. "$BASS_LIB/common.sh"; . "$BASS_LIB/boost.sh"; bass_boost_is_on'
  [ "$status" -eq 1 ]
  "$BASS" boost on
  run bash -c '. "$BASS_LIB/common.sh"; . "$BASS_LIB/boost.sh"; bass_boost_is_on'
  [ "$status" -eq 0 ]
}

@test "bad action exits 2" {
  run "$BASS" boost sideways
  [ "$status" -eq 2 ]
  run "$BASS" boost
  [ "$status" -eq 2 ]
}

@test "missing tools are skipped with a note and exit 0" {
  local bin; bin="$(mktemp -d)"
  local t
  for t in "$BASS_REPO_DIR"/tests/stubs/*; do
    case "$(basename "$t")" in gamemoderun|nvidia-smi|kwriteconfig6|kreadconfig6|qdbus6|README.md|fixtures) ;; *) ln -s "$t" "$bin/" ;; esac
  done
  for t in basename bash env cat mkdir rm printf grep kill sleep dirname readlink id sort tail head setsid nohup mktemp sed; do
    ln -s "$(command -v "$t")" "$bin/" 2>/dev/null || true
  done
  PATH="$bin" run "$BASS" boost on
  [ "$status" -eq 0 ]
  [[ "$output" == *skipping* ]]
  assert_called "powerprofilesctl set performance"
  PATH="$bin" run "$BASS" boost off
  [ "$status" -eq 0 ]
  rm -rf "$bin"
}

@test "boost on fails with exit 1 and pauses nothing when the privileged step fails" {
  export BASS_PKEXEC=false
  run "$BASS" boost on
  [ "$status" -eq 1 ]
  ! grep -qF "systemctl --user stop" "$BASS_TEST_LOG" || false
}

@test "bass-root keeps the stub PATH when BASS_ROOT is set" {
  run "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root" boost-off
  [ "$status" -eq 0 ]
  assert_called "powerprofilesctl set balanced"
}

@test "KDE previous value is stored persistently, not in the runtime dir" {
  echo "0.5" >"$FX/kreadconfig6"
  "$BASS" boost on
  [ "$(cat "$(kde_prev)")" = "0.5" ]
  [ ! -e "$BASS_ROOT/run/user/1000/bass/boost-kde-prev" ]
}

@test "XDG_STATE_HOME is respected for the KDE previous value" {
  export XDG_STATE_HOME=/custom/state
  echo "0.5" >"$FX/kreadconfig6"
  "$BASS" boost on
  [ -f "$BASS_ROOT/custom/state/bass/boost-kde-prev" ]
}

@test "reboot simulation: restore-session restores the KDE value" {
  echo "0.5" >"$FX/kreadconfig6"
  "$BASS" boost on
  rm -rf "$BASS_ROOT/run"   # /run and XDG_RUNTIME_DIR are tmpfs
  : > "$BASS_TEST_LOG"
  run "$BASS" boost restore-session
  [ "$status" -eq 0 ]
  assert_called "kwriteconfig6 --file kdeglobals --group KDE --key AnimationDurationFactor 0.5"
  [ ! -e "$(kde_prev)" ]
}

@test "restore-session deletes the key when it was unset before boost" {
  "$BASS" boost on
  rm -rf "$BASS_ROOT/run"
  run "$BASS" boost restore-session
  assert_called "kwriteconfig6 --file kdeglobals --group KDE --key AnimationDurationFactor --delete"
}

@test "restore-session does nothing while boost is on or with no prev file" {
  run "$BASS" boost restore-session
  [ "$status" -eq 0 ]
  ! grep -q kwriteconfig6 "$BASS_TEST_LOG" || false
  echo "0.5" >"$FX/kreadconfig6"
  "$BASS" boost on
  : > "$BASS_TEST_LOG"
  run "$BASS" boost restore-session
  ! grep -q kwriteconfig6 "$BASS_TEST_LOG" || false
  [ -f "$(kde_prev)" ]
}

@test "boost on never records 0 as previous when a prev file exists" {
  mkdir -p "${BASS_ROOT}$HOME/.local/state/bass"
  echo "0.5" >"$(kde_prev)"
  echo "0" >"$FX/kreadconfig6"
  "$BASS" boost on
  [ "$(cat "$(kde_prev)")" = "0.5" ]
}

@test "boost-reset sets balanced only when marker exists and boost is off" {
  "$BASS" boost on
  [ -f "$BASS_ROOT/var/lib/bass/boost-profile-set" ]
  rm -rf "$BASS_ROOT/run"   # reboot: state gone, /var persists
  : > "$BASS_TEST_LOG"
  run "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root" boost-reset
  [ "$status" -eq 0 ]
  assert_called "powerprofilesctl set balanced"
  [ ! -e "$BASS_ROOT/var/lib/bass/boost-profile-set" ]
}

@test "boost-reset with no marker makes no powerprofilesctl call" {
  run "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root" boost-reset
  [ "$status" -eq 0 ]
  ! grep -q powerprofilesctl "$BASS_TEST_LOG" || false
}

@test "boost-reset leaves the profile alone while boost is on" {
  "$BASS" boost on
  : > "$BASS_TEST_LOG"
  run "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root" boost-reset
  ! grep -q powerprofilesctl "$BASS_TEST_LOG" || false
  [ -f "$BASS_ROOT/var/lib/bass/boost-profile-set" ]
}

@test "boost off removes the profile marker" {
  "$BASS" boost on
  "$BASS" boost off
  [ ! -e "$BASS_ROOT/var/lib/bass/boost-profile-set" ]
}

@test "systemd units are shipped and installed by the PKGBUILD" {
  local d="$BASS_REPO_DIR/packages/bass-cli"
  grep -q 'boost-reset' "$d/systemd/bass-boost-reset.service"
  grep -q 'After=power-profiles-daemon.service' "$d/systemd/bass-boost-reset.service"
  grep -q 'WantedBy=multi-user.target' "$d/systemd/bass-boost-reset.service"
  grep -q 'restore-session' "$d/systemd/bass-boost-restore.service"
  grep -q 'bass-boost-reset.service' "$d/PKGBUILD"
  grep -q 'bass-boost-restore.service' "$d/PKGBUILD"
}

@test "boost-reset keeps the marker when setting balanced fails" {
  "$BASS" boost on
  rm -rf "$BASS_ROOT/run"
  echo "1 set balanced" >"$FX/powerprofilesctl.rc"
  run "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root" boost-reset
  [ "$status" -eq 0 ]
  [ -f "$BASS_ROOT/var/lib/bass/boost-profile-set" ]
}

@test "preset files enable the units and PKGBUILD installs them plus the .install" {
  local d="$BASS_REPO_DIR/packages/bass-cli"
  grep -qxF 'enable bass-boost-reset.service' "$d/systemd/80-bass.preset"
  grep -qxF 'enable bass-boost-restore.service' "$d/systemd/80-bass-user.preset"
  grep -q 'system-preset/80-bass.preset' "$d/PKGBUILD"
  grep -q 'user-preset/80-bass.preset' "$d/PKGBUILD"
  grep -q "^install=bass-cli.install" "$d/PKGBUILD"
  grep -q 'systemctl preset bass-boost-reset.service' "$d/bass-cli.install"
  grep -q 'systemctl --global preset bass-boost-restore.service' "$d/bass-cli.install"
  grep -q 'post_upgrade' "$d/bass-cli.install"
}
