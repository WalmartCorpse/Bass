load helpers

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  export BASS_PKEXEC="$BASS_REPO_DIR/tests/stubs/pkexec-direct"
  export BASS_LIBEXEC="$BASS_REPO_DIR/packages/bass-cli/libexec"
  export XDG_RUNTIME_DIR=/run/user/1000
  export HOME=/home/tester
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  HOLDER="$BASS_ROOT/run/user/1000/bass/show-holder"
}
teardown() {
  [ -f "$HOLDER" ] && kill "$(cat "$HOLDER")" 2>/dev/null
  rm -rf "$FX"
  teardown_bass_env
}

# wait_called "<line>": the holder logs from a background process; poll briefly.
wait_called() {
  local i
  for i in $(seq 1 40); do
    grep -qxF -- "$1" "$BASS_TEST_LOG" && return 0
    sleep 0.05
  done
  assert_called "$1"
}

# alive <pid>: a live (not zombie) process named systemd-inhibit. Zombies count
# as gone: with no init in a container nobody reaps the orphan.
alive() {
  [ "$(cat "/proc/$1/comm" 2>/dev/null)" = "systemd-inhibit" ] &&
    [ "$(awk '{print $3}' "/proc/$1/stat" 2>/dev/null)" != "Z" ]
}

@test "show on inhibits sleep and screen blanking and stores the holder pid" {
  run "$BASS" show on
  [ "$status" -eq 0 ]
  wait_called "systemd-inhibit --what=sleep:idle --who=Bass --why=Show Mode --mode=block kde-inhibit --power --screenSaver $BASS_LIBEXEC/bass-show-hold"
  [ -f "$HOLDER" ]
  alive "$(cat "$HOLDER")"
}

@test "show on sets performance and silences notifications" {
  run "$BASS" show on
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root show-on"
  assert_called "powerprofilesctl set performance"
  [ "$(cat "$BASS_ROOT/run/bass/show")" = "on" ]
  # notifications: the holder chain ends in the DND helper
  wait_called "systemd-inhibit --what=sleep:idle --who=Bass --why=Show Mode --mode=block kde-inhibit --power --screenSaver $BASS_LIBEXEC/bass-show-hold"
}

@test "show on twice starts only one holder" {
  run "$BASS" show on
  run "$BASS" show on
  [ "$status" -eq 0 ]
  sleep 0.3
  [ "$(grep -c '^systemd-inhibit ' "$BASS_TEST_LOG")" -eq 1 ]
}

@test "show off releases everything and is idempotent" {
  run "$BASS" show on
  pid="$(cat "$HOLDER")"
  : >"$BASS_TEST_LOG"
  run "$BASS" show off
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root show-off"
  assert_called "powerprofilesctl set balanced"
  [ ! -e "$HOLDER" ]
  [ ! -e "$BASS_ROOT/run/bass/show" ]
  sleep 0.3
  ! alive "$pid" || false
  run "$BASS" show off
  [ "$status" -eq 0 ]
}

@test "show off with no state at all exits 0" {
  run "$BASS" show off
  [ "$status" -eq 0 ]
}

@test "show off does not kill a recycled pid that is not systemd-inhibit" {
  mkdir -p "${HOLDER%/*}"
  sleep 300 3>&- &
  local p=$!
  echo "$p" >"$HOLDER"
  run "$BASS" show off
  [ "$status" -eq 0 ]
  kill -0 "$p"
  kill "$p"
}

@test "show off leaves the power profile alone while Bass Boost is on" {
  run "$BASS" show on
  mkdir -p "$BASS_ROOT/run/bass"; echo on >"$BASS_ROOT/run/bass/boost"
  : >"$BASS_TEST_LOG"
  run "$BASS" show off
  [ "$status" -eq 0 ]
  ! grep -qF "powerprofilesctl set balanced" "$BASS_TEST_LOG" || false
  [ -f "$BASS_ROOT/var/lib/bass/boost-profile-set" ]
}

@test "boost off leaves the power profile alone while Show Mode is on" {
  run "$BASS" show on
  : >"$BASS_TEST_LOG"
  run "$BASS" boost off
  [ "$status" -eq 0 ]
  ! grep -qF "powerprofilesctl set balanced" "$BASS_TEST_LOG" || false
  [ -f "$BASS_ROOT/var/lib/bass/boost-profile-set" ]
  run "$BASS" show off
  assert_called "powerprofilesctl set balanced"
  [ ! -e "$BASS_ROOT/var/lib/bass/boost-profile-set" ]
}

@test "show on fails with exit 1 and starts no holder when the privileged step fails" {
  export BASS_PKEXEC=false
  run "$BASS" show on
  [ "$status" -eq 1 ]
  [ ! -e "$HOLDER" ]
  ! grep -q '^systemd-inhibit ' "$BASS_TEST_LOG" || false
}

@test "status reports state, human and json" {
  run "$BASS" show status --json
  [ "$output" = '{"show":false,"power":"performance"}' ]
  run "$BASS" show on
  run "$BASS" show status --json
  [ "$output" = '{"show":true,"power":"performance"}' ]
  run "$BASS" show status
  [ "$output" = "Show Mode: on" ]
  run "$BASS" show off
  run "$BASS" show status
  [ "$output" = "Show Mode: off" ]
}

@test "reboot simulation: state gone means status off even with a stale holder file" {
  run "$BASS" show on
  rm -rf "$BASS_ROOT/run/bass"
  run "$BASS" show status --json
  [ "$output" = '{"show":false,"power":"performance"}' ]
}

@test "bad action exits 2" {
  run "$BASS" show frobnicate
  [ "$status" -eq 2 ]
}

@test "missing systemd-inhibit and kde tools are skipped with a note" {
  bin="$(mktemp -d)"
  for t in bash cat grep mkdir rm kill sleep id basename dirname readlink tr setsid pkill; do
    p="$(command -v "$t")" && ln -s "$p" "$bin/$t"
  done
  ln -s "$BASS_REPO_DIR/tests/stubs/pkexec-direct" "$bin/pkexec-direct"
  ln -s "$BASS_REPO_DIR/tests/stubs/powerprofilesctl" "$bin/powerprofilesctl"
  PATH="$bin" run "$BASS" show on
  [ "$status" -eq 0 ]
  [[ "$output" == *"systemd-inhibit not found"* ]]
  rm -rf "$bin"
}

@test "bass-show-hold keeps running when D-Bus is unavailable and exits on SIGTERM" {
  command -v python3 >/dev/null
  DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent python3 -I "$BASS_LIBEXEC/bass-show-hold" 3>&- &
  local p=$!
  sleep 1
  kill -0 "$p"
  kill -TERM "$p"
  rc=0
  wait "$p" || rc=$?
  [ "$rc" -eq 0 ]
}

@test "bass-show-hold and root action are shipped" {
  [ -x "$BASS_LIBEXEC/bass-show-hold" ]
  grep -q 'bass-show-hold' "$BASS_REPO_DIR/packages/bass-cli/PKGBUILD"
  grep -qE '^  show-on$' "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root"
  grep -qE '^  show-off$' "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root"
}

@test "boost-reset leaves the profile alone while Show Mode is on" {
  mkdir -p "$BASS_ROOT/var/lib/bass" "$BASS_ROOT/run/bass"
  : >"$BASS_ROOT/var/lib/bass/boost-profile-set"
  echo on >"$BASS_ROOT/run/bass/show"
  run "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root" boost-reset
  [ "$status" -eq 0 ]
  ! grep -q powerprofilesctl "$BASS_TEST_LOG" || false
}

@test "stale root state with no holder (logout, no reboot): status off, on rebuilds, off cleans" {
  mkdir -p "$BASS_ROOT/run/bass"; echo on >"$BASS_ROOT/run/bass/show"
  run "$BASS" show status --json
  [ "$output" = '{"show":false,"power":"performance"}' ]
  run "$BASS" show on
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root show-on"
  alive "$(cat "$HOLDER")"
  run "$BASS" show status --json
  [ "$output" = '{"show":true,"power":"performance"}' ]
  run "$BASS" show off
  [ ! -e "$BASS_ROOT/run/bass/show" ]
  # and off alone cleans stale root state
  echo on >"$BASS_ROOT/run/bass/show"
  : >"$BASS_TEST_LOG"
  run "$BASS" show off
  assert_called "pkexec-direct /usr/lib/bass/bass-root show-off"
  [ ! -e "$BASS_ROOT/run/bass/show" ]
}

@test "show on when already fully on makes no pkexec call" {
  run "$BASS" show on
  : >"$BASS_TEST_LOG"
  run "$BASS" show on
  [ "$status" -eq 0 ]
  ! grep -q pkexec "$BASS_TEST_LOG" || false
}

@test "show power balanced keeps the power profile (quieter fans); performance is the default" {
  run "$BASS" show power balanced
  [ "$status" -eq 0 ]
  run "$BASS" show on
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root show-on balanced"
  ! grep -q 'powerprofilesctl set performance' "$BASS_TEST_LOG" || false
  "$BASS" show off
  "$BASS" show power performance
  : >"$BASS_TEST_LOG"
  "$BASS" show on
  assert_called "pkexec-direct /usr/lib/bass/bass-root show-on"
  assert_called "powerprofilesctl set performance"
  "$BASS" show off
  run "$BASS" show power loud
  [ "$status" -eq 2 ]
}

@test "bass-root show-on refuses an unknown power setting" {
  run "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root" show-on turbo
  [ "$status" -eq 2 ]
}

@test "show status reports the Show Mode power setting" {
  run "$BASS" show status --json
  echo "$output" | jq -e '.show == false and .power == "performance"'
  "$BASS" show power balanced
  run "$BASS" show status --json
  echo "$output" | jq -e '.power == "balanced"'
}
