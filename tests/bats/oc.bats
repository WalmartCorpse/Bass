load helpers

# bass oc (lib/oc.sh), the oc-* root actions and the units. The search itself:
# tests/python/test_oc.py.

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  ROOTTOOL="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root"
  UNITS="$BASS_REPO_DIR/packages/bass-cli/systemd"
  export BASS_PKEXEC="$BASS_REPO_DIR/tests/stubs/pkexec-direct"
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  export XDG_RUNTIME_DIR=/run/user/1000
  D="$BASS_ROOT/var/lib/bass/oc"
  W="$BASS_ROOT/etc/systemd/system"
  mkdir -p "$D" "$W/multi-user.target.wants" "$W/suspend.target.wants" "$BASS_ROOT/bin"
  # bass-oc as the root helper calls it in a test
  ln -s "$BASS_REPO_DIR/tests/stubs/systemctl" "$BASS_ROOT/bin/bass-oc"
  PATH="$BASS_ROOT/bin:$PATH"
  # not running unless a test says so
  printf '%s\n' "3 is-active --quiet bass-oc-tune.service" "3 --user is-active --quiet bass-prepare.service" >"$FX/systemctl.rc"
}
teardown() {
  rm -rf "$FX"
  teardown_bass_env
}

state() { # state <phase> <text> [parts json]
  jq -n --arg p "$1" --arg t "$2" --argjson parts "${3:-{\}}" \
    '{version:1, phase:$p, text:$t, crashes:2, watchdog:true, parts:$parts, core:{done:false},
      cpu:[range(8) | {done: (. < 3)}]}' >"$D/state.json"
}
profile() { # profile <on>
  echo '{"cpu":[-25,-20,-10,0,-25,-25,-15,-20],"gpu":{"core":150,"mem":1600},"gain":{"fps":4.8,"mem":7.1},
    "on":'"$1"',"unclean":[5,6],"note":"","made":1}' >"$D/profile.json"
}

@test "never run: says so, changes nothing" {
  rmdir "$D"
  run "$BASS" oc status
  [ "$status" -eq 0 ]
  [ "$output" = "Automatic overclocking: not done yet." ]
  run "$BASS" oc status --json
  [ "$(jq -r '.state, .percent, .kept, .summary' <<<"$output")" = "$(printf 'none\n0\nfalse\nAutomatic overclocking: not done yet.')" ]
}

@test "status while it runs, waits, is stopped, failed" {
  state cpu "CPU core 4 of 8: trying -20 (5 cores to go)"
  : >"$D/active"
  run "$BASS" oc status
  [ "$output" = "Automatic overclocking: goes on in a moment (17 % done)." ]
  : >"$FX/systemctl.rc"
  run "$BASS" oc status
  [ "$output" = "Automatic overclocking: 17 % done. CPU core 4 of 8: trying -20 (5 cores to go)." ]
  echo "3 is-active --quiet bass-oc-tune.service" >"$FX/systemctl.rc"
  rm "$D/active"
  state cpu Stopped
  run "$BASS" oc status
  [ "$output" = "Automatic overclocking: stopped at 17 %. Start goes on from there." ]
  state gpu "Stopped: too hot (CPU 95 °C, graphics card 60 °C). Check the fans and the pump, then start again"
  run "$BASS" oc status
  [[ "$output" == "Automatic overclocking did not finish. Stopped: too hot"* ]]
}

@test "status of kept settings: on, off, and a part that was not tuned" {
  state finish Done
  profile true
  run "$BASS" oc status
  [ "${lines[0]}" = "Automatic overclocking: on." ]
  [ "${lines[1]}" = "Processor: Curve Optimizer -25, -20, -10, 0, -25, -25, -15, -20 (cores 1 to 8)" ]
  [ "${lines[2]}" = "Graphics card: +150 MHz, memory +800 MHz, highest power limit" ]
  [ "${lines[3]}" = "Gained in the Bass test: graphics 4.8 %, graphics memory 7.1 %" ]
  profile false
  run "$BASS" oc status
  [ "${lines[0]}" = "Automatic overclocking: off." ]
  state finish Done '{"cpu":"no such chip","gpu":true}'
  run "$BASS" oc status
  [[ "$output" == *"Processor not tuned: no such chip."* ]]
  echo '{"cpu":[0,0,0,0,0,0,0,0],"gpu":null,"gain":{},"on":true,"note":""}' >"$D/profile.json"
  state finish Done
  run "$BASS" oc status
  [ "$output" = "Automatic overclocking: done. Stock settings were already the best." ]
}

@test "start asks first; without a terminal or --yes nothing happens" {
  run "$BASS" oc start </dev/null
  [ "$status" -eq 1 ]
  [[ "$output" == *"freeze and restart"* && "$output" == *"--yes"* ]]
  [ ! -e "$D/active" ]
  ! grep -q add-wants "$BASS_TEST_LOG" || false
}

@test "start refuses while Boost is on" {
  mkdir -p "$BASS_ROOT/run/bass"
  echo on >"$BASS_ROOT/run/bass/boost"
  run "$BASS" oc start --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"Bass Boost is on"* ]]
  [ ! -e "$D/active" ]
}

@test "start: stock first, kept settings off, then the search, linked for the next boots" {
  run "$BASS" oc start --yes
  [ "$status" -eq 0 ]
  [ -e "$D/active" ]
  run grep -E '^(bass-oc|systemctl (stop|add-wants|start))' "$BASS_TEST_LOG"
  [ "$output" = "$(printf '%s\n' "bass-oc off" "systemctl stop bass-oc.service" \
    "systemctl add-wants multi-user.target bass-oc-tune.service" "systemctl start bass-oc-tune.service")" ]
}

@test "start goes on with an unfinished search and starts a finished one over" {
  state cpu Stopped
  "$ROOTTOOL" oc-start
  [ -e "$D/state.json" ]
  state finish Done
  "$ROOTTOOL" oc-start
  [ ! -e "$D/state.json" ]
}

@test "start that cannot reach stock, or cannot start, leaves nothing armed" {
  echo "1 off" >"$FX/bass-oc.rc"
  run "$ROOTTOOL" oc-start
  [ "$status" -eq 1 ]
  [ ! -e "$D/active" ]
  rm "$FX/bass-oc.rc"
  echo "1 start bass-oc-tune.service" >"$FX/systemctl.rc"
  run "$ROOTTOOL" oc-start
  [ "$status" -eq 1 ]
  [ ! -e "$D/active" ]
}

@test "stop disarms before it stops, keeps the progress, and brings kept settings back" {
  state cpu x
  : >"$D/active"
  : >"$W/multi-user.target.wants/bass-oc-tune.service"
  run "$BASS" oc stop
  [ "$status" -eq 0 ]
  [ ! -e "$D/active" ] && [ ! -e "$W/multi-user.target.wants/bass-oc-tune.service" ] && [ -e "$D/state.json" ]
  assert_called "systemctl stop bass-oc-tune.service"
  assert_called "systemctl start bass-oc.service"
}

@test "off and on: the choice is kept, old freezes are forgotten" {
  profile true
  run "$BASS" oc off
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.on, .unclean]' "$D/profile.json")" = '[false,[]]' ]
  [ "$(stat -c %a "$D/profile.json")" = 644 ]
  assert_called "bass-oc off"
  run "$BASS" oc on
  [ "$status" -eq 0 ]
  [ "$(jq .on "$D/profile.json")" = true ]
  assert_called "systemctl start bass-oc.service"
  rm "$D/profile.json"
  run "$BASS" oc on
  [ "$status" -eq 1 ]
}

@test "reset goes to stock and leaves no file and no link" {
  profile true
  : >"$W/multi-user.target.wants/bass-oc.service"
  : >"$W/suspend.target.wants/bass-oc-resume.service"
  run "$BASS" oc reset
  [ "$status" -eq 0 ]
  assert_called "bass-oc off"
  [ ! -e "$D" ]
  [ -z "$(find "$W" -name 'bass-oc*')" ]
}

@test "the root actions take no arguments" {
  local a
  for a in start stop on off reset; do
    run "$ROOTTOOL" "oc-$a" x
    [ "$status" -eq 2 ]
  done
  [ ! -s "$BASS_TEST_LOG" ]
}

@test "bad usage exits 2" {
  run "$BASS" oc
  [ "$status" -eq 2 ]
  run "$BASS" oc start cpu
  [ "$status" -eq 2 ]
  run "$BASS" oc status --nope
  [ "$status" -eq 2 ]
}

@test "units: nothing runs without its file, and a search and kept settings never overlap" {
  grep -qx 'ConditionPathExists=/var/lib/bass/oc/active' "$UNITS/bass-oc-tune.service"
  grep -qx 'ConditionPathExists=!/var/lib/bass/oc/active' "$UNITS/bass-oc.service"
  grep -qx 'ConditionPathExists=/var/lib/bass/oc/profile.json' "$UNITS/bass-oc.service"
  grep -qx 'ConditionPathExists=/var/lib/bass/oc/session' "$UNITS/bass-oc-resume.service"
  # only the search itself may get the stop signal: a load killed by it would
  # look like a failed setting
  grep -qx 'KillMode=mixed' "$UNITS/bass-oc-tune.service"
  grep -qx 'RemainAfterExit=yes' "$UNITS/bass-oc.service"
  ! grep -h 'bass-oc' "$UNITS"/*.preset || false
}

@test "packaged: the tools, the units, numpy and the SMU driver, which nothing loads at boot" {
  local p="$BASS_REPO_DIR/packages/bass-cli/PKGBUILD" a="$BASS_REPO_DIR/packages/aur/ryzen_smu-dkms-git" f
  for f in bass-oc bass-oc-cpuload bass-oc-gpuload; do
    [ -x "$BASS_REPO_DIR/packages/bass-cli/libexec/$f" ]
    grep -qw -- "$f" "$p"
  done
  grep -q "'python-numpy'" "$p"
  grep -qxF "  'ryzen_smu-dkms-git'" "$BASS_REPO_DIR/packages/bass-meta/PKGBUILD"
  grep -qE '^_commit=[0-9a-f]{40}$' "$a/PKGBUILD"
  grep -qF "$(sha256sum "$a/dkms.conf" | cut -d' ' -f1)" "$a/PKGBUILD"
  ! grep -rn 'ryzen_smu' "$BASS_REPO_DIR/packages/bass-settings" || false
}

@test "oc.sh and bass-root pass shellcheck" {
  command -v shellcheck >/dev/null || skip "no shellcheck"
  cd "$BASS_REPO_DIR"
  shellcheck -S warning -x packages/bass-cli/lib/oc.sh packages/bass-cli/libexec/bass-root
}

@test "start refuses while VR is on or a game is being prepared" {
  mkdir -p "$BASS_ROOT/run/bass"
  echo "on usb" >"$BASS_ROOT/run/bass/vr"
  run "$BASS" oc start --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"VR is on"* ]]
  rm "$BASS_ROOT/run/bass/vr"
  echo "3 is-active --quiet bass-oc-tune.service" >"$FX/systemctl.rc"
  run "$BASS" oc start --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"preparing a game"* ]]
  [ ! -e "$D/active" ]
}
